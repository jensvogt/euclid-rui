#pragma once

#include <QObject>
#include <QString>
#include <QThread>
#include <QUrl>
#include <QVariantList>

class TransferWorker;

// A file-transfer session against an ETS transfer server - FTP or SFTP - for the "Connect" dialog
// on the transfer server list: log in, list a directory, upload a file.
//
// ETS has no HTTP way to put a file through one of its servers; the point of this is to do what a
// customer's FTP or SFTP client does, from here, so a server can be checked end to end - the
// login (EAM user and password), the home directory, the bucket behind it. One session at a time.
//
// The blocking work - sockets for FTP, libssh for SFTP - runs on a thread of its own, so the
// window stays responsive while a large file goes up. Everything here is asynchronous: calls
// return at once and the outcome arrives as a signal.
class TransferClient : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    // Whether this build carries an SFTP client at all - see CMakeLists.txt (libssh).
    Q_PROPERTY(bool sftpAvailable READ sftpAvailable CONSTANT)

public:
    explicit TransferClient(QObject *parent = nullptr);
    ~TransferClient() override;

    [[nodiscard]] bool busy() const { return m_busy; }
    [[nodiscard]] bool connected() const { return m_connected; }
    [[nodiscard]] static bool sftpAvailable();

    // `protocol` "FTP" or "SFTP". For SFTP a host key not seen before is not accepted on its own:
    // hostKeyUnknown() asks, and trustHostKey()/rejectHostKey() answers.
    Q_INVOKABLE void connectTo(const QString &protocol, const QString &host, int port,
                               const QString &user, const QString &password);
    Q_INVOKABLE void trustHostKey();
    Q_INVOKABLE void rejectHostKey();
    Q_INVOKABLE void listDirectory(const QString &path);
    // `remotePath` is the full path of the file to write; an existing file is replaced.
    Q_INVOKABLE void upload(const QUrl &localFile, const QString &remotePath);
    // A file, or a directory with everything in it. Neither ETS nor most servers remove a
    // directory that is not empty, so its contents go first, deepest first.
    Q_INVOKABLE void remove(const QString &path, bool isDirectory);
    Q_INVOKABLE void disconnectFromServer();

signals:
    void busyChanged();
    void connectedChanged();

    // `home` is where the session starts - the server's working directory after login.
    void sessionOpened(const QString &home);
    void sessionFailed(const QString &message);
    void sessionClosed();
    // SFTP only: first contact with this host and port. `fingerprint` is SHA256:base64.
    void hostKeyUnknown(const QString &fingerprint);

    // Entries: {name, isDirectory, size}.
    void directoryListed(const QString &path, const QVariantList &entries);
    void listFailed(const QString &path, const QString &message);

    void uploadProgress(qint64 sent, qint64 total);
    void uploaded(const QString &remotePath, qint64 bytes);
    void uploadFailed(const QString &message);

    // `count` is how many files and directories went, the one asked for included.
    void removed(const QString &path, int count);
    void removeFailed(const QString &path, const QString &message);

    // One line of what is going on - the FTP conversation, the SFTP steps - for the dialog's log.
    void logLine(const QString &line);

private:
    void setBusy(bool busy);
    void setConnected(bool connected);

    QThread m_thread;
    TransferWorker *m_worker{nullptr};
    bool m_busy{false};
    bool m_connected{false};
};
