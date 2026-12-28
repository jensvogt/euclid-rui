#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimeZone>

// Per-(OS)-user app preferences, persisted as JSON at $HOME/.euclid/rui.json - the same dot
// directory the euclid CLI keeps its own JSON state in ($HOME/.euclid/credentials), so a machine
// has one obvious place holding everything euclid client-side. Chosen over QSettings (which this
// used to be, and which still gets read once to migrate an existing install) because a plain,
// indented JSON file in the home directory can be read, edited, diffed and copied to another
// machine, which an INI under ~/.config - or the Windows registry - cannot.
//
// Holds the auto-refresh interval every list/dashboard page polls on, and the euclid gateway this
// session talks to, and is the natural place to add further user-configurable preferences later.
class AppSettings : public QObject {
    Q_OBJECT
    Q_PROPERTY(int autoRefreshSeconds READ autoRefreshSeconds WRITE setAutoRefreshSeconds NOTIFY autoRefreshSecondsChanged)
    Q_PROPERTY(bool liveListUpdates READ liveListUpdates WRITE setLiveListUpdates NOTIFY liveListUpdatesChanged)
    Q_PROPERTY(double uiDensity READ uiDensity WRITE setUiDensity NOTIFY uiDensityChanged)
    Q_PROPERTY(QString timeZone READ timeZone WRITE setTimeZone NOTIFY timeZoneChanged)
    Q_PROPERTY(QStringList availableTimeZones READ availableTimeZones CONSTANT)
    Q_PROPERTY(QString host READ host WRITE setHost NOTIFY baseUrlChanged)
    Q_PROPERTY(int port READ port WRITE setPort NOTIFY baseUrlChanged)
    Q_PROPERTY(bool useTls READ useTls WRITE setUseTls NOTIFY baseUrlChanged)
    Q_PROPERTY(QString baseUrl READ baseUrl NOTIFY baseUrlChanged)
    Q_PROPERTY(QString authMode READ authMode WRITE setAuthMode NOTIFY credentialsChanged)
    Q_PROPERTY(QString accessKeyId READ accessKeyId WRITE setAccessKeyId NOTIFY credentialsChanged)
    Q_PROPERTY(QString secretAccessKey READ secretAccessKey WRITE setSecretAccessKey NOTIFY credentialsChanged)
    Q_PROPERTY(QString lastFileDialogFolder READ lastFileDialogFolder WRITE setLastFileDialogFolder NOTIFY lastFileDialogFolderChanged)
    Q_PROPERTY(bool sideNavCollapsed READ sideNavCollapsed WRITE setSideNavCollapsed NOTIFY sideNavCollapsedChanged)
    Q_PROPERTY(QString configFilePath READ configFilePath CONSTANT)

public:
    explicit AppSettings(QObject *parent = nullptr);

    // 0 means auto-refresh is disabled; pages should stop their refresh timers in that case.
    [[nodiscard]]
    int autoRefreshSeconds() const { return m_autoRefreshSeconds; }
    Q_INVOKABLE void setAutoRefreshSeconds(int seconds);

    // Whether the pages that show a table re-read it on their own, on the interval above. Off by
    // default, and deliberately so: a table that reloads under the reader is unusable exactly when
    // it matters most. Under any real load the counts move and the sort order with them, so rows
    // change place between looking and clicking.
    //
    // Off does not mean stale: the table's own refresh button, F5 and navigating to the page all
    // still re-read it, and so does anything the user did that changed the data.
    //
    // Scoped to those pages on purpose. A dashboard gauge that updates itself is the point of a
    // dashboard, and nothing about it moves under the pointer.
    [[nodiscard]]
    bool liveListUpdates() const { return m_liveListUpdates; }
    Q_INVOKABLE void setLiveListUpdates(bool enabled);

    // How much vertical room the interface takes: a factor on row heights and on the gaps between
    // stacked things, applied through the Density singleton. 1.0 is the layout as designed; below
    // packs more rows onto a screen, above gives them more air. Horizontal spacing is not scaled -
    // layouts do width arithmetic against it - and nor is text.
    //
    // Clamped to [kMinimumUiDensity, kMaximumUiDensity]: much below, a row is shorter than the
    // text in it.
    [[nodiscard]]
    double uiDensity() const { return m_uiDensity; }
    Q_INVOKABLE void setUiDensity(double factor);
    static constexpr double kMinimumUiDensity = 0.75;
    static constexpr double kMaximumUiDensity = 1.25;

    // The IANA id of the zone dates are shown in, e.g. "Europe/Zurich", or empty - the default - for
    // whatever this computer is set to. Display only: the server is always spoken to in UTC. QML
    // goes through the DateFormat singleton rather than reading this itself.
    //
    // A zone this computer does not know is ignored, both here and in the file.
    [[nodiscard]]
    QString timeZone() const { return m_timeZone; }
    Q_INVOKABLE void setTimeZone(const QString &timeZone);

    // Every zone id this computer knows, sorted.
    [[nodiscard]]
    static QStringList availableTimeZones();

    // A moment, in milliseconds since the epoch, written in timeZone(). A double because that is
    // what a JavaScript Date hands over.
    [[nodiscard]]
    Q_INVOKABLE QString formatInTimeZone(double msecsSinceEpoch, const QString &format) const;

    // When today - or with `week`, this week's Monday - began in timeZone(), in milliseconds since
    // the epoch.
    [[nodiscard]]
    Q_INVOKABLE double startOfDayInTimeZone(bool week) const;

    // Host and port of the euclid-mgr gateway - "localhost:5566" for a local backend, anything
    // reachable for a remote one. Empty hosts and out-of-range ports are ignored rather than
    // stored, since an unusable gateway address would leave no way back in through the UI.
    [[nodiscard]]
    QString host() const { return m_host; }
    Q_INVOKABLE void setHost(const QString &host);

    [[nodiscard]]
    int port() const { return m_port; }
    Q_INVOKABLE void setPort(int port);

    // The gateway only speaks TLS when euclid.gateway.tls.enabled is set server-side (it defaults
    // to off there), so which scheme to use is a property of the deployment being connected to,
    // not something the client can assume. Defaults to https, matching the dev backend.
    [[nodiscard]]
    bool useTls() const { return m_useTls; }
    Q_INVOKABLE void setUseTls(bool useTls);

    // "<scheme>://<host>:<port>/" - what EuclidBaseClient posts every request to.
    [[nodiscard]]
    QString baseUrl() const;

    // How requests authenticate once signed in: "bearer" (the JWT the password login returns),
    // "sigv4" (AWS Signature Version 4) or "rfc9421" (HTTP Message Signatures). The gateway
    // accepts all three - see Core::HttpActionServer::Authenticate - but the two signature modes
    // need an EAM access key, since they authenticate every request by key rather than by token.
    [[nodiscard]]
    QString authMode() const { return m_authMode; }
    Q_INVOKABLE void setAuthMode(const QString &authMode);

    [[nodiscard]]
    QString accessKeyId() const { return m_accessKeyId; }
    Q_INVOKABLE void setAccessKeyId(const QString &accessKeyId);

    // Stored in the config file in the clear, like the euclid CLI stores its own in
    // $HOME/.euclid/credentials; the file is written owner-readable only. Anything stronger needs
    // a keychain per platform, which is a bigger decision than this setting.
    [[nodiscard]]
    QString secretAccessKey() const { return m_secretAccessKey; }
    Q_INVOKABLE void setSecretAccessKey(const QString &secretAccessKey);

    // Where the last file dialog was when it was accepted, as a "file://" URL, so the next one
    // opens there instead of wherever the platform would start. One value for all of them rather
    // than one each: picking a file and then saving something beside it is the normal sequence,
    // and it is the same directory both times.
    //
    // Defaults to the user's home directory, so the property is never empty and the dialogs can
    // bind to it unconditionally.
    [[nodiscard]]
    QString lastFileDialogFolder() const { return m_lastFileDialogFolder; }
    Q_INVOKABLE void setLastFileDialogFolder(const QString &folder);

    // Whether the side navigation is folded down to its icons. Remembered, so a window that was
    // left narrow opens narrow.
    [[nodiscard]]
    bool sideNavCollapsed() const { return m_sideNavCollapsed; }
    void setSideNavCollapsed(bool collapsed);

    // Absolute path of the JSON file above, e.g. "/home/alice/.euclid/rui.json". Shown in the
    // settings page so the file this writes is findable without guessing.
    [[nodiscard]]
    static QString configFilePath();

signals:
    void autoRefreshSecondsChanged();
    void lastFileDialogFolderChanged();
    void sideNavCollapsedChanged();
    void liveListUpdatesChanged();
    void uiDensityChanged();
    void timeZoneChanged();
    // One signal for host/port/useTls: they only matter as the URL they compose into, and every
    // consumer cares about that rather than the individual parts.
    void baseUrlChanged();
    // One signal for the three above: they are only meaningful together, as "how to authenticate".
    void credentialsChanged();

private:
    // timeZone() as Qt's own type, the system's zone when none is chosen.
    [[nodiscard]]
    QTimeZone displayZone() const;

    // Reads configFilePath() into the members, leaving anything absent or unusable at its default.
    void load();

    // Writes every current value back out. Called from each setter - the file is a few hundred
    // bytes and settings change at human speed, so there is nothing to gain from batching.
    void save() const;

    int m_autoRefreshSeconds;
    bool m_liveListUpdates;
    double m_uiDensity;
    QString m_timeZone;
    QString m_host;
    int m_port;
    bool m_useTls;
    QString m_authMode;
    QString m_accessKeyId;
    QString m_secretAccessKey;
    QString m_lastFileDialogFolder;
    bool m_sideNavCollapsed = false;
};
