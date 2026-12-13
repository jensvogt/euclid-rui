#pragma once

#include <QAbstractSocket>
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
// - carrying "logs-subscribe" / "logs-unsubscribe" frames out and "log" frames back. Where an
// instance runs is the gateway's business: the manager's own instances it reads in-process, a
// worker node's it relays from that node's own outbound connection. Nothing here talks to a worker.
//
// One application (optionally one instance) is watched at a time, which is what the details page
// shows. watch() replaces whatever was watched before; stop() ends it, and the socket is closed
// once nothing is watched. A dropped connection is reopened with back-off and the watch sent again,
// so a page left open across a gateway restart picks up where it was.
class LogStreamClient : public QObject {
    Q_OBJECT
    // "idle", "connecting", "live", "reconnecting" or "error".
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY stateChanged)

public:
    explicit LogStreamClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);

    [[nodiscard]] QString state() const { return m_state; }
    [[nodiscard]] QString lastError() const { return m_lastError; }

    // Starts following `applicationId` - every instance, or only `instanceId` - with the last
    // `lines` lines of each as a backlog first.
    Q_INVOKABLE void watch(const QString &applicationId, const QString &instanceId = QString(), int lines = 200);
    Q_INVOKABLE void stop();

signals:
    void stateChanged();
    // The instances the gateway found for the watch: [{instanceId, node, host}].
    void watching(const QString &applicationId, const QVariantList &targets);
    // A batch of lines from one instance. `backlog` true for the history sent when the watch
    // began, false for lines as they are written. Entries: {timestamp, level, stream, message}.
    void logsReceived(const QString &applicationId, const QString &instanceId, const QString &node,
                      const QString &host, bool backlog, const QVariantList &entries);
    void watchFailed(const QString &applicationId, const QString &message);

private:
    void setState(const QString &state, const QString &error = QString());
    void open();
    void sendSubscribe();
    void sendJson(const QJsonObject &frame);
    void onConnected();
    void onDisconnected();
    void onTextMessage(const QString &text);
    void onError(QAbstractSocket::SocketError error);
    void scheduleReconnect();

    EuclidBaseClient *m_base;
    QWebSocket m_socket;
    QTimer m_reconnectTimer;
    int m_reconnectAttempt{0};

    QString m_state{QStringLiteral("idle")};
    QString m_lastError;

    // What is being watched; empty applicationId means nothing.
    QString m_applicationId;
    QString m_instanceId;
    int m_lines{200};
    // The client id of the subscribe frame in flight, and the subscription the gateway answered
    // it with - what unsubscribe names, and what tells this watch's frames from a previous one's.
    QString m_pendingId;
    QString m_subscription;
    int m_nextId{1};
};
