#include "TransferClient.h"

#include <QCryptographicHash>
#include <QFile>
#include <QFileInfo>
#include <QHostAddress>
#include <QMetaObject>
#include <QRegularExpression>
#include <QSettings>
#include <QTcpSocket>
#include <QVariantMap>

#include <memory>

#ifdef EUCLID_RUI_HAVE_SFTP
#include <fcntl.h>
#include <libssh/libssh.h>
#include <libssh/sftp.h>
#endif

namespace {

// How long one step of the conversation may take before the session is given up on. Generous:
// a server behind a slow link is still a working server.
constexpr int kTimeoutMs = 20000;
// The size of a write, FTP or SFTP. Large enough to keep a link busy, small enough that progress
// moves in steps somebody can see.
constexpr qint64 kChunk = 64 * 1024;

// Accepted SFTP host keys, per host and port, the way an ssh client's known_hosts keeps them.
// QSettings rather than rui.json: this is a cache of answers the user gave, not configuration.
QString knownHostKey(const QString &host, const int port) {
    return QSettings().value(QStringLiteral("sftpKnownHosts/%1:%2").arg(host).arg(port)).toString();
}
void rememberHostKey(const QString &host, const int port, const QString &fingerprint) {
    QSettings().setValue(QStringLiteral("sftpKnownHosts/%1:%2").arg(host).arg(port), fingerprint);
}

}// namespace

// ── The worker ─────────────────────────────────────────────────────────────────────────────────

// Lives on TransferClient's thread. Every slot runs there and may block; results go back to the
// client as queued signals.
class TransferWorker : public QObject {
    Q_OBJECT

public:
    ~TransferWorker() override { closeSession(); }

public slots:
    void open(const QString &protocol, const QString &host, int port, const QString &user, const QString &password);
    void trust();
    void reject();
    void list(const QString &path);
    void put(const QString &localPath, const QString &remotePath);
    void remove(const QString &path, bool isDirectory);
    void close();

signals:
    void opened(const QString &home);
    void failed(const QString &message);
    void closed();
    void hostKeyUnknown(const QString &fingerprint);
    void listed(const QString &path, const QVariantList &entries);
    void listFailed(const QString &path, const QString &message);
    void progress(qint64 sent, qint64 total);
    void putDone(const QString &remotePath, qint64 bytes);
    void putFailed(const QString &message);
    void removed(const QString &path, int count);
    void removeFailed(const QString &path, const QString &message);
    void log(const QString &line);
    void idle();

private:
    // FTP
    bool ftpReply(int &code, QString &text);
    bool ftpCommand(const QString &command, int &code, QString &text, bool secret = false);
    std::unique_ptr<QTcpSocket> ftpOpenData(QString &error);
    void ftpOpen(const QString &host, int port, const QString &user, const QString &password);
    bool ftpEntries(const QString &path, QVariantList &entries, QString &error);
    void ftpList(const QString &path);
    void ftpPut(const QString &localPath, const QString &remotePath);
    bool ftpRemoveOne(const QString &path, bool isDirectory, QString &error);

#ifdef EUCLID_RUI_HAVE_SFTP
    void sftpOpen(const QString &host, int port, const QString &user, const QString &password);
    void sftpFinishLogin();
    bool sftpEntries(const QString &path, QVariantList &entries, QString &error);
    void sftpList(const QString &path);
    void sftpPut(const QString &localPath, const QString &remotePath);
    bool sftpRemoveOne(const QString &path, bool isDirectory, QString &error);
    QString sshError() const { return m_ssh ? QString::fromUtf8(ssh_get_error(m_ssh)) : QString(); }
#endif

    // A directory with everything in it, deepest first - neither ETS nor most servers remove a
    // directory that is not empty. `count` is what was removed, the directory itself included.
    bool removeTree(const QString &path, bool isDirectory, int &count, QString &error);

    void closeSession();

    QString m_protocol;
    QString m_host;
    int m_port{0};

    std::unique_ptr<QTcpSocket> m_control;

#ifdef EUCLID_RUI_HAVE_SFTP
    ssh_session m_ssh{nullptr};
    sftp_session m_sftp{nullptr};
    QString m_pendingUser;
    QString m_pendingPassword;
    QString m_pendingFingerprint;
#endif
};

void TransferWorker::open(const QString &protocol, const QString &host, const int port, const QString &user, const QString &password) {
    closeSession();
    m_protocol = protocol.toUpper();
    m_host = host;
    m_port = port;
    if (m_protocol == QLatin1String("SFTP")) {
#ifdef EUCLID_RUI_HAVE_SFTP
        sftpOpen(host, port, user, password);
#else
        emit failed(tr("This build of the RUI has no SFTP client."));
        emit idle();
#endif
        return;
    }
    ftpOpen(host, port, user, password);
}

void TransferWorker::trust() {
#ifdef EUCLID_RUI_HAVE_SFTP
    if (!m_ssh || m_pendingFingerprint.isEmpty()) return;
    rememberHostKey(m_host, m_port, m_pendingFingerprint);
    emit log(tr("Host key accepted and remembered for %1:%2.").arg(m_host).arg(m_port));
    sftpFinishLogin();
#endif
}

void TransferWorker::reject() {
#ifdef EUCLID_RUI_HAVE_SFTP
    emit log(tr("Host key rejected."));
    closeSession();
    emit failed(tr("Not connected: the host key was not accepted."));
    emit idle();
#endif
}

void TransferWorker::list(const QString &path) {
    if (m_protocol == QLatin1String("SFTP")) {
#ifdef EUCLID_RUI_HAVE_SFTP
        sftpList(path);
#endif
    } else {
        ftpList(path);
    }
    emit idle();
}

void TransferWorker::put(const QString &localPath, const QString &remotePath) {
    if (m_protocol == QLatin1String("SFTP")) {
#ifdef EUCLID_RUI_HAVE_SFTP
        sftpPut(localPath, remotePath);
#endif
    } else {
        ftpPut(localPath, remotePath);
    }
    emit idle();
}

void TransferWorker::remove(const QString &path, const bool isDirectory) {
    if (path.isEmpty() || path == QLatin1String("/")) {
        emit removeFailed(path, tr("Refusing to remove the root directory."));
        emit idle();
        return;
    }
    int count = 0;
    QString error;
    if (removeTree(path, isDirectory, count, error)) emit removed(path, count);
    else emit removeFailed(path, count > 0 ? tr("%1 (after removing %2 item(s))").arg(error).arg(count) : error);
    emit idle();
}

bool TransferWorker::removeTree(const QString &path, const bool isDirectory, int &count, QString &error) {
    const bool sftp = m_protocol == QLatin1String("SFTP");
    if (isDirectory) {
        QVariantList entries;
        bool ok = false;
#ifdef EUCLID_RUI_HAVE_SFTP
        if (sftp) ok = sftpEntries(path, entries, error);
#endif
        if (!sftp) ok = ftpEntries(path, entries, error);
        if (!ok) return false;
        for (const QVariant &value: entries) {
            const QVariantMap entry = value.toMap();
            const QString child = (path.endsWith(QLatin1Char('/')) ? path : path + QLatin1Char('/')) + entry.value("name").toString();
            if (!removeTree(child, entry.value("isDirectory").toBool(), count, error)) return false;
        }
    }
    bool ok = false;
#ifdef EUCLID_RUI_HAVE_SFTP
    if (sftp) ok = sftpRemoveOne(path, isDirectory, error);
#endif
    if (!sftp) ok = ftpRemoveOne(path, isDirectory, error);
    if (ok) ++count;
    return ok;
}

void TransferWorker::close() {
    const bool wasOpen = m_control ||
#ifdef EUCLID_RUI_HAVE_SFTP
                         m_ssh ||
#endif
                         false;
    if (m_control && m_control->state() == QAbstractSocket::ConnectedState) {
        int code = 0;
        QString text;
        ftpCommand(QStringLiteral("QUIT"), code, text);
    }
    closeSession();
    if (wasOpen) emit closed();
    emit idle();
}

void TransferWorker::closeSession() {
    if (m_control) {
        m_control->abort();
        m_control.reset();
    }
#ifdef EUCLID_RUI_HAVE_SFTP
    if (m_sftp) {
        sftp_free(m_sftp);
        m_sftp = nullptr;
    }
    if (m_ssh) {
        ssh_disconnect(m_ssh);
        ssh_free(m_ssh);
        m_ssh = nullptr;
    }
    m_pendingPassword.clear();
    m_pendingUser.clear();
    m_pendingFingerprint.clear();
#endif
}

// ── FTP ────────────────────────────────────────────────────────────────────────────────────────

// One reply, multi-line ones included ("123-..." up to "123 ...").
bool TransferWorker::ftpReply(int &code, QString &text) {
    QString first;
    while (true) {
        while (!m_control->canReadLine()) {
            if (!m_control->waitForReadyRead(kTimeoutMs)) {
                text = tr("No answer from the server: %1").arg(m_control->errorString());
                return false;
            }
        }
        const QString line = QString::fromUtf8(m_control->readLine()).trimmed();
        emit log(QStringLiteral("< ") + line);
        if (first.isEmpty()) {
            first = line;
            if (line.size() < 4 || line[3] == QLatin1Char(' ')) break;
            continue;
        }
        if (line.startsWith(first.left(3) + QLatin1Char(' '))) break;
    }
    code = first.left(3).toInt();
    text = first.mid(4);
    return true;
}

bool TransferWorker::ftpCommand(const QString &command, int &code, QString &text, const bool secret) {
    emit log(QStringLiteral("> ") + (secret ? command.section(QLatin1Char(' '), 0, 0) + QStringLiteral(" ********") : command));
    m_control->write((command + QStringLiteral("\r\n")).toUtf8());
    if (!m_control->waitForBytesWritten(kTimeoutMs)) {
        text = m_control->errorString();
        return false;
    }
    return ftpReply(code, text);
}

// A passive data connection: EPSV first (port only, the control connection's host), PASV if the
// server will not. The address PASV names is used unless it is one nobody can reach from here -
// 0.0.0.0, or an address of the server's own network behind a NAT - in which case the control
// connection's host is, which is what every FTP client does about a server that advertises badly.
std::unique_ptr<QTcpSocket> TransferWorker::ftpOpenData(QString &error) {
    int code = 0;
    QString text;
    QString dataHost = m_host;
    int dataPort = 0;

    if (ftpCommand(QStringLiteral("EPSV"), code, text) && code == 229) {
        const auto match = QRegularExpression(QStringLiteral("\\(\\|\\|\\|(\\d+)\\|\\)")).match(text);
        if (match.hasMatch()) dataPort = match.captured(1).toInt();
    }
    if (dataPort == 0) {
        if (!ftpCommand(QStringLiteral("PASV"), code, text) || code != 227) {
            error = tr("The server refused passive mode: %1").arg(text);
            return nullptr;
        }
        const auto match = QRegularExpression(QStringLiteral("(\\d+),(\\d+),(\\d+),(\\d+),(\\d+),(\\d+)")).match(text);
        if (!match.hasMatch()) {
            error = tr("Unreadable passive-mode answer: %1").arg(text);
            return nullptr;
        }
        const QString advertised = QStringList{match.captured(1), match.captured(2), match.captured(3), match.captured(4)}
                                           .join(QLatin1Char('.'));
        dataPort = match.captured(5).toInt() * 256 + match.captured(6).toInt();
        const QHostAddress address(advertised);
        const QHostAddress control = m_control->peerAddress();
        if (!address.isNull() && address != QHostAddress::AnyIPv4 && !(address.isPrivateUse() && !control.isPrivateUse()))
            dataHost = advertised;
    }

    auto data = std::make_unique<QTcpSocket>();
    data->connectToHost(dataHost, static_cast<quint16>(dataPort));
    if (!data->waitForConnected(kTimeoutMs)) {
        error = tr("Could not open the data connection to %1:%2 - %3. Is the passive port range reachable?")
                        .arg(dataHost).arg(dataPort).arg(data->errorString());
        return nullptr;
    }
    return data;
}

void TransferWorker::ftpOpen(const QString &host, const int port, const QString &user, const QString &password) {
    emit log(tr("Connecting to %1:%2 (FTP)...").arg(host).arg(port));
    m_control = std::make_unique<QTcpSocket>();
    m_control->connectToHost(host, static_cast<quint16>(port));
    int code = 0;
    QString text;
    if (!m_control->waitForConnected(kTimeoutMs)) {
        const QString message = tr("Could not connect to %1:%2 - %3").arg(host).arg(port).arg(m_control->errorString());
        closeSession();
        emit failed(message);
        emit idle();
        return;
    }
    if (!ftpReply(code, text) || code != 220) {
        closeSession();
        emit failed(tr("Unexpected greeting: %1").arg(text));
        emit idle();
        return;
    }
    if (!ftpCommand(QStringLiteral("USER ") + user, code, text) || (code != 331 && code != 230)) {
        closeSession();
        emit failed(tr("Login refused: %1").arg(text));
        emit idle();
        return;
    }
    if (code == 331 && (!ftpCommand(QStringLiteral("PASS ") + password, code, text, true) || code != 230)) {
        closeSession();
        emit failed(tr("Login refused: %1").arg(text));
        emit idle();
        return;
    }
    // Binary, so a file arrives byte for byte - ASCII mode would rewrite its line endings.
    ftpCommand(QStringLiteral("TYPE I"), code, text);
    QString home = QStringLiteral("/");
    if (ftpCommand(QStringLiteral("PWD"), code, text) && code == 257) {
        const auto match = QRegularExpression(QStringLiteral("\"(.*)\"")).match(text);
        if (match.hasMatch()) home = match.captured(1);
    }
    emit opened(home);
    emit idle();
}

bool TransferWorker::ftpEntries(const QString &path, QVariantList &entries, QString &error) {
    if (!m_control) {
        error = tr("Not connected.");
        return false;
    }
    auto data = ftpOpenData(error);
    if (!data) return false;
    int code = 0;
    QString text;
    if (!ftpCommand(QStringLiteral("LIST ") + path, code, text) || (code != 150 && code != 125)) {
        error = text;
        return false;
    }
    QByteArray listing;
    while (data->state() == QAbstractSocket::ConnectedState || data->bytesAvailable() > 0) {
        if (data->bytesAvailable() == 0 && !data->waitForReadyRead(kTimeoutMs)) break;
        listing += data->readAll();
    }
    data->close();
    ftpReply(code, text);// 226

    // "drw-r--r-- 1 ftp ftp       1234 Jan  1 00:00 name with spaces" - Unix ls -l, which is
    // what ETS writes. The name is everything after the eighth field.
    for (const QByteArray &raw: listing.split('\n')) {
        const QString line = QString::fromUtf8(raw).trimmed();
        if (line.isEmpty()) continue;
        const auto match = QRegularExpression(QStringLiteral("^([\\-dl])\\S*\\s+\\S+\\s+\\S+\\s+\\S+\\s+(\\d+)\\s+\\S+\\s+\\S+\\s+\\S+\\s+(.+)$"))
                                   .match(line);
        if (!match.hasMatch()) continue;
        const QString name = match.captured(3);
        if (name == QLatin1String(".") || name == QLatin1String("..")) continue;
        entries << QVariantMap{{QStringLiteral("name"), name},
                               {QStringLiteral("isDirectory"), match.captured(1) == QLatin1String("d")},
                               {QStringLiteral("size"), match.captured(2).toLongLong()}};
    }
    return true;
}

void TransferWorker::ftpList(const QString &path) {
    QVariantList entries;
    QString error;
    if (ftpEntries(path, entries, error)) emit listed(path, entries);
    else emit listFailed(path, error);
}

bool TransferWorker::ftpRemoveOne(const QString &path, const bool isDirectory, QString &error) {
    if (!m_control) {
        error = tr("Not connected.");
        return false;
    }
    int code = 0;
    QString text;
    if (!ftpCommand((isDirectory ? QStringLiteral("RMD ") : QStringLiteral("DELE ")) + path, code, text) || code != 250) {
        error = tr("Could not remove %1: %2").arg(path, text);
        return false;
    }
    return true;
}

void TransferWorker::ftpPut(const QString &localPath, const QString &remotePath) {
    QFile file(localPath);
    if (!file.open(QIODevice::ReadOnly)) {
        emit putFailed(tr("Cannot read %1: %2").arg(localPath, file.errorString()));
        return;
    }
    if (!m_control) {
        emit putFailed(tr("Not connected."));
        return;
    }
    QString error;
    auto data = ftpOpenData(error);
    if (!data) {
        emit putFailed(error);
        return;
    }
    int code = 0;
    QString text;
    if (!ftpCommand(QStringLiteral("STOR ") + remotePath, code, text) || (code != 150 && code != 125)) {
        emit putFailed(tr("Upload refused: %1").arg(text));
        return;
    }
    const qint64 total = file.size();
    qint64 sent = 0;
    emit progress(0, total);
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(kChunk);
        data->write(chunk);
        while (data->bytesToWrite() > 0) {
            if (!data->waitForBytesWritten(kTimeoutMs)) {
                emit putFailed(tr("The data connection stalled: %1").arg(data->errorString()));
                return;
            }
        }
        sent += chunk.size();
        emit progress(sent, total);
    }
    // Closing the data connection is how FTP says the file is complete.
    data->disconnectFromHost();
    if (data->state() != QAbstractSocket::UnconnectedState) data->waitForDisconnected(kTimeoutMs);
    if (!ftpReply(code, text) || code != 226) {
        emit putFailed(tr("The server did not confirm the upload: %1").arg(text));
        return;
    }
    emit putDone(remotePath, sent);
}

// ── SFTP ───────────────────────────────────────────────────────────────────────────────────────

#ifdef EUCLID_RUI_HAVE_SFTP

void TransferWorker::sftpOpen(const QString &host, const int port, const QString &user, const QString &password) {
    emit log(tr("Connecting to %1:%2 (SFTP)...").arg(host).arg(port));
    m_ssh = ssh_new();
    if (!m_ssh) {
        emit failed(tr("Could not start an SSH session."));
        emit idle();
        return;
    }
    const QByteArray hostBytes = host.toUtf8();
    const QByteArray userBytes = user.toUtf8();
    const unsigned int sshPort = static_cast<unsigned int>(port);
    const long timeout = kTimeoutMs / 1000;
    ssh_options_set(m_ssh, SSH_OPTIONS_HOST, hostBytes.constData());
    ssh_options_set(m_ssh, SSH_OPTIONS_PORT, &sshPort);
    ssh_options_set(m_ssh, SSH_OPTIONS_USER, userBytes.constData());
    ssh_options_set(m_ssh, SSH_OPTIONS_TIMEOUT, &timeout);
    // Nothing from ~/.ssh: this session checks its host key against what the user accepted here,
    // and logs in with the password it was given - not with whatever keys an agent offers.
    const int no = 0;
    ssh_options_set(m_ssh, SSH_OPTIONS_PROCESS_CONFIG, &no);

    if (ssh_connect(m_ssh) != SSH_OK) {
        const QString message = tr("Could not connect to %1:%2 - %3").arg(host).arg(port).arg(sshError());
        closeSession();
        emit failed(message);
        emit idle();
        return;
    }

    ssh_key key = nullptr;
    if (ssh_get_server_publickey(m_ssh, &key) != SSH_OK) {
        const QString message = tr("The server sent no host key: %1").arg(sshError());
        closeSession();
        emit failed(message);
        emit idle();
        return;
    }
    unsigned char *hash = nullptr;
    size_t hashLength = 0;
    ssh_get_publickey_hash(key, SSH_PUBLICKEY_HASH_SHA256, &hash, &hashLength);
    ssh_key_free(key);
    const QString fingerprint = QStringLiteral("SHA256:")
            + QString::fromLatin1(QByteArray(reinterpret_cast<const char *>(hash), static_cast<qsizetype>(hashLength))
                                          .toBase64(QByteArray::OmitTrailingEquals));
    ssh_clean_pubkey_hash(&hash);
    emit log(tr("Host key %1").arg(fingerprint));

    m_pendingUser = user;
    m_pendingPassword = password;
    m_pendingFingerprint = fingerprint;

    const QString known = knownHostKey(host, port);
    if (known.isEmpty()) {
        // First contact: the user decides. The session waits, connected, for trust() or reject().
        emit hostKeyUnknown(fingerprint);
        emit idle();
        return;
    }
    if (known != fingerprint) {
        closeSession();
        emit failed(tr("The host key of %1:%2 has CHANGED - it was %3 and is now %4. Either the server was "
                       "given a new key, or something is in between. Not connected.")
                            .arg(host).arg(port).arg(known, fingerprint));
        emit idle();
        return;
    }
    sftpFinishLogin();
}

void TransferWorker::sftpFinishLogin() {
    const QByteArray password = m_pendingPassword.toUtf8();
    m_pendingPassword.clear();
    m_pendingFingerprint.clear();
    if (ssh_userauth_password(m_ssh, nullptr, password.constData()) != SSH_AUTH_SUCCESS) {
        const QString message = tr("Login refused: %1").arg(sshError());
        closeSession();
        emit failed(message);
        emit idle();
        return;
    }
    emit log(tr("Logged in as %1.").arg(m_pendingUser));
    m_sftp = sftp_new(m_ssh);
    if (!m_sftp || sftp_init(m_sftp) != SSH_OK) {
        const QString message = tr("The server refused the SFTP subsystem: %1").arg(sshError());
        closeSession();
        emit failed(message);
        emit idle();
        return;
    }
    QString home = QStringLiteral("/");
    if (char *path = sftp_canonicalize_path(m_sftp, ".")) {
        home = QString::fromUtf8(path);
        ssh_string_free_char(path);
    }
    emit opened(home);
    emit idle();
}

bool TransferWorker::sftpEntries(const QString &path, QVariantList &entries, QString &error) {
    if (!m_sftp) {
        error = tr("Not connected.");
        return false;
    }
    const QByteArray pathBytes = path.toUtf8();
    sftp_dir dir = sftp_opendir(m_sftp, pathBytes.constData());
    if (!dir) {
        error = tr("Cannot open %1: %2").arg(path, sshError());
        return false;
    }
    while (sftp_attributes attributes = sftp_readdir(m_sftp, dir)) {
        const QString name = QString::fromUtf8(attributes->name);
        if (name != QLatin1String(".") && name != QLatin1String("..")) {
            entries << QVariantMap{{QStringLiteral("name"), name},
                                   {QStringLiteral("isDirectory"), attributes->type == SSH_FILEXFER_TYPE_DIRECTORY},
                                   {QStringLiteral("size"), static_cast<qlonglong>(attributes->size)}};
        }
        sftp_attributes_free(attributes);
    }
    sftp_closedir(dir);
    return true;
}

void TransferWorker::sftpList(const QString &path) {
    QVariantList entries;
    QString error;
    if (sftpEntries(path, entries, error)) emit listed(path, entries);
    else emit listFailed(path, error);
}

bool TransferWorker::sftpRemoveOne(const QString &path, const bool isDirectory, QString &error) {
    if (!m_sftp) {
        error = tr("Not connected.");
        return false;
    }
    const QByteArray bytes = path.toUtf8();
    const int rc = isDirectory ? sftp_rmdir(m_sftp, bytes.constData()) : sftp_unlink(m_sftp, bytes.constData());
    if (rc != SSH_OK) {
        const QString reason = sshError();
        error = tr("Could not remove %1: %2").arg(path, reason.isEmpty() ? tr("refused by the server") : reason);
        return false;
    }
    emit log(tr("Removed %1").arg(path));
    return true;
}

void TransferWorker::sftpPut(const QString &localPath, const QString &remotePath) {
    QFile file(localPath);
    if (!file.open(QIODevice::ReadOnly)) {
        emit putFailed(tr("Cannot read %1: %2").arg(localPath, file.errorString()));
        return;
    }
    if (!m_sftp) {
        emit putFailed(tr("Not connected."));
        return;
    }
    const QByteArray remote = remotePath.toUtf8();
    sftp_file handle = sftp_open(m_sftp, remote.constData(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (!handle) {
        emit putFailed(tr("Upload refused: %1").arg(sshError()));
        return;
    }
    const qint64 total = file.size();
    qint64 sent = 0;
    emit progress(0, total);
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(kChunk);
        // A write may take less than it was given: libssh caps one at the server's maximum write
        // length - 32 KiB unless the server advertises more (limits@openssh.com), which ETS does
        // not - and returns how much it took. Only a negative answer is an error; anything short is
        // the rest still to go.
        qint64 offset = 0;
        while (offset < chunk.size()) {
            const ssize_t written = sftp_write(handle, chunk.constData() + offset, static_cast<size_t>(chunk.size() - offset));
            if (written <= 0) {
                const QString reason = sshError();
                const QString message = tr("Write failed after %1 bytes: %2")
                                                .arg(sent + offset)
                                                .arg(reason.isEmpty() ? tr("the server refused the write") : reason);
                sftp_close(handle);
                emit putFailed(message);
                return;
            }
            offset += written;
            emit progress(sent + offset, total);
        }
        sent += chunk.size();
    }
    if (sftp_close(handle) != SSH_OK) {
        emit putFailed(tr("The server did not confirm the upload: %1").arg(sshError()));
        return;
    }
    emit putDone(remotePath, sent);
}

#endif// EUCLID_RUI_HAVE_SFTP

// ── The client ─────────────────────────────────────────────────────────────────────────────────

TransferClient::TransferClient(QObject *parent) : QObject(parent), m_worker(new TransferWorker) {
#ifdef EUCLID_RUI_HAVE_SFTP
    // libssh is linked statically here, and a statically linked libssh does not start itself:
    // "If libssh is statically linked, it is necessary to explicitly call ssh_init() before
    // calling any other provided API" (src/init.c). Without it ssh_connect() refuses every
    // session with "Library not initialized." before a packet is sent.
    //
    // Only Windows ever saw that. libssh does start itself when it can - libssh_constructor() is
    // tagged __attribute__((constructor)), which GCC and Clang honour even in a static library -
    // but MSVC has no such attribute, so its own config.h leaves HAVE_CONSTRUCTOR_ATTRIBUTE
    // undefined and the constructor is never called. The Linux and macOS builds have been
    // initialising themselves all along, which is why this only ever failed in the Windows
    // installer.
    //
    // Here rather than at the first connection: ssh_init() is global to the process and this runs
    // on the main thread before the worker thread is started, so there is no moment where two
    // threads could both be initialising. It is reference counted, so a second TransferClient
    // costs nothing but a counter.
    if (ssh_init() != SSH_OK)
        qWarning("TransferClient: ssh_init() failed; SFTP sessions will not open");
#endif

    m_worker->moveToThread(&m_thread);
    connect(&m_thread, &QThread::finished, m_worker, &QObject::deleteLater);

    connect(m_worker, &TransferWorker::opened, this, [this](const QString &home) {
        setConnected(true);
        emit sessionOpened(home);
    });
    connect(m_worker, &TransferWorker::failed, this, [this](const QString &message) {
        setConnected(false);
        emit sessionFailed(message);
    });
    connect(m_worker, &TransferWorker::closed, this, [this]() {
        setConnected(false);
        emit sessionClosed();
    });
    connect(m_worker, &TransferWorker::hostKeyUnknown, this, &TransferClient::hostKeyUnknown);
    connect(m_worker, &TransferWorker::listed, this, &TransferClient::directoryListed);
    connect(m_worker, &TransferWorker::listFailed, this, &TransferClient::listFailed);
    connect(m_worker, &TransferWorker::progress, this, &TransferClient::uploadProgress);
    connect(m_worker, &TransferWorker::putDone, this, &TransferClient::uploaded);
    connect(m_worker, &TransferWorker::putFailed, this, &TransferClient::uploadFailed);
    connect(m_worker, &TransferWorker::removed, this, &TransferClient::removed);
    connect(m_worker, &TransferWorker::removeFailed, this, &TransferClient::removeFailed);
    connect(m_worker, &TransferWorker::log, this, &TransferClient::logLine);
    connect(m_worker, &TransferWorker::idle, this, [this]() { setBusy(false); });

    m_thread.start();
}

TransferClient::~TransferClient() {
    QMetaObject::invokeMethod(m_worker, &TransferWorker::close, Qt::BlockingQueuedConnection);
    m_thread.quit();
    m_thread.wait();

#ifdef EUCLID_RUI_HAVE_SFTP
    // The other half of ssh_init(), which a static libssh also asks for by hand. After the thread
    // has been joined, so nothing is still inside the library when its resources go.
    ssh_finalize();
#endif
}

bool TransferClient::sftpAvailable() {
#ifdef EUCLID_RUI_HAVE_SFTP
    return true;
#else
    return false;
#endif
}

void TransferClient::connectTo(const QString &protocol, const QString &host, const int port, const QString &user, const QString &password) {
    setBusy(true);
    QMetaObject::invokeMethod(m_worker, [w = m_worker, protocol, host, port, user, password]() {
        w->open(protocol, host, port, user, password);
    }, Qt::QueuedConnection);
}

void TransferClient::trustHostKey() {
    setBusy(true);
    QMetaObject::invokeMethod(m_worker, &TransferWorker::trust, Qt::QueuedConnection);
}

void TransferClient::rejectHostKey() {
    QMetaObject::invokeMethod(m_worker, &TransferWorker::reject, Qt::QueuedConnection);
}

void TransferClient::listDirectory(const QString &path) {
    setBusy(true);
    QMetaObject::invokeMethod(m_worker, [w = m_worker, path]() { w->list(path); }, Qt::QueuedConnection);
}

void TransferClient::upload(const QUrl &localFile, const QString &remotePath) {
    setBusy(true);
    const QString local = localFile.isLocalFile() ? localFile.toLocalFile() : localFile.toString();
    QMetaObject::invokeMethod(m_worker, [w = m_worker, local, remotePath]() { w->put(local, remotePath); },
                              Qt::QueuedConnection);
}

void TransferClient::remove(const QString &path, const bool isDirectory) {
    setBusy(true);
    QMetaObject::invokeMethod(m_worker, [w = m_worker, path, isDirectory]() { w->remove(path, isDirectory); },
                              Qt::QueuedConnection);
}

void TransferClient::disconnectFromServer() {
    QMetaObject::invokeMethod(m_worker, &TransferWorker::close, Qt::QueuedConnection);
}

void TransferClient::setBusy(const bool busy) {
    if (busy == m_busy) return;
    m_busy = busy;
    emit busyChanged();
}

void TransferClient::setConnected(const bool connected) {
    if (connected == m_connected) return;
    m_connected = connected;
    emit connectedChanged();
}

#include "TransferClient.moc"
