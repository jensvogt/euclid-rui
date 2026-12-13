#pragma once

#include <QAbstractSocket>
#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QWebSocket>

class EuclidBaseClient;

// Live application logs, over the gateway's WebSocket.
//
// One connection to the gateway - the same endpoint and credentials as every action call, upgraded
// - carrying any number of watches: "logs-subscribe" / "logs-unsubscribe" frames out, "log" frames
// back, each tagged with the subscription it belongs to. Where an instance runs is the gateway's
// business: the manager's own instances it reads in-process, a worker node's it relays from that
// node's own outbound connection. Nothing here talks to a worker.
//
// Each log view - the details page's panel, every detached window - holds a watch of its own,
// named by the handle watch() returns; signals carry that handle so a view takes only its own
// lines. The socket opens with the first watch and closes with the last. A dropped connection is
// reopened with back-off and every watch subscribed again; watching() is emitted again then, and a
// view starts over from the backlog that follows rather than showing it twice.
class LogStreamClient : public QObject {
    Q_OBJECT
    // The connection: "idle", "connecting", "live", "reconnecting" or "error".
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY stateChanged)

public:
    explicit LogStreamClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);

    [[nodiscard]] QString state() const { return m_state; }
    [[nodiscard]] QString lastError() const { return m_lastError; }

    // Starts following `applicationId` - every instance, or only `instanceId` - with the last
    // `lines` lines of each as a backlog first. Returns the watch's handle.
    Q_INVOKABLE QString watch(const QString &applicationId, const QString &instanceId = QString(), int lines = 200);
    // Ends one watch. The socket is closed once none is left.
    Q_INVOKABLE void stop(const QString &watchId);

signals:
    void stateChanged();
    // The gateway accepted the watch - again after a reconnect. Targets: [{instanceId, node, host,
    // available}].
    void watching(const QString &watchId, const QString &applicationId, const QVariantList &targets);
    // A batch of lines from one instance. `backlog` true for the history sent when the watch
    // began, false for lines as they are written. Entries: {timestamp, level, stream, message}.
    void logsReceived(const QString &watchId, const QString &applicationId, const QString &instanceId,
                      const QString &node, const QString &host, bool backlog, const QVariantList &entries);
    void watchFailed(const QString &watchId, const QString &message);

private:
    struct Watch {
        QString applicationId;
        QString instanceId;
        int lines{200};
        // The id of the subscribe frame in flight, and the subscription the gateway answered it
        // with - what unsubscribe names, and what a "log" frame is matched by.
        QString pendingId;
        QString subscription;
    };

    void setState(const QString &state, const QString &error = QString());
    void closeIfIdle();
    void open();
    void subscribe(const QString &watchId);
    void sendJson(const QJsonObject &frame);
    void onConnected();
    void onDisconnected();
    void onTextMessage(const QString &text);
    void onError(QAbstractSocket::SocketError error);
    void scheduleReconnect();
    [[nodiscard]] QString watchForSubscription(const QString &subscription) const;
    [[nodiscard]] QString watchForPending(const QString &pendingId) const;

    EuclidBaseClient *m_base;
    QWebSocket m_socket;
    QTimer m_reconnectTimer;
    int m_reconnectAttempt{0};

    QString m_state{QStringLiteral("idle")};
    QString m_lastError;

    QHash<QString, Watch> m_watches;
    int m_nextWatch{1};
    int m_nextFrame{1};
};
