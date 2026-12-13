#include "LogStreamClient.h"
#include "EuclidBaseClient.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkRequest>
#include <QSslConfiguration>
#include <QSslSocket>
#include <QUrl>
#include <QVariantMap>
#include <algorithm>

namespace {
// Reconnect back-off: 1 s doubling to 30 s. Long enough not to hammer a gateway that is down,
// short enough that a restart is caught within half a minute.
constexpr int kReconnectMinMs = 1000;
constexpr int kReconnectMaxMs = 30000;
}

LogStreamClient::LogStreamClient(EuclidBaseClient *baseClient, QObject *parent)
    : QObject(parent), m_base(baseClient) {
    m_reconnectTimer.setSingleShot(true);
    connect(&m_reconnectTimer, &QTimer::timeout, this, &LogStreamClient::open);
    connect(&m_socket, &QWebSocket::connected, this, &LogStreamClient::onConnected);
    connect(&m_socket, &QWebSocket::disconnected, this, &LogStreamClient::onDisconnected);
    connect(&m_socket, &QWebSocket::textMessageReceived, this, &LogStreamClient::onTextMessage);
    connect(&m_socket, &QWebSocket::errorOccurred, this, &LogStreamClient::onError);
}

void LogStreamClient::watch(const QString &applicationId, const QString &instanceId, const int lines) {
    // A new watch replaces the old: the old subscription is let go first, so its lines stop
    // arriving under the new one's heading.
    if (!m_subscription.isEmpty() && m_socket.state() == QAbstractSocket::ConnectedState)
        sendJson({{"type", "logs-unsubscribe"}, {"subscription", m_subscription}});
    m_subscription.clear();
    m_pendingId.clear();

    m_applicationId = applicationId;
    m_instanceId = instanceId;
    m_lines = std::clamp(lines, 0, 2000);
    m_reconnectAttempt = 0;

    if (m_socket.state() == QAbstractSocket::ConnectedState) {
        sendSubscribe();
        return;
    }
    if (m_socket.state() == QAbstractSocket::UnconnectedState)
        open();
    // Connecting: onConnected() sends the subscribe.
}

void LogStreamClient::stop() {
    if (!m_subscription.isEmpty() && m_socket.state() == QAbstractSocket::ConnectedState)
        sendJson({{"type", "logs-unsubscribe"}, {"subscription", m_subscription}});
    m_applicationId.clear();
    m_instanceId.clear();
    m_subscription.clear();
    m_pendingId.clear();
    m_reconnectTimer.stop();
    // Nothing else uses this connection: closed rather than kept idle against the gateway.
    if (m_socket.state() != QAbstractSocket::UnconnectedState)
        m_socket.close();
    setState(QStringLiteral("idle"));
}

void LogStreamClient::open() {
    if (m_applicationId.isEmpty()) return;

    // The gateway upgrades any request on its usual port; http(s) becomes ws(s), the rest stays.
    QUrl url(m_base->baseUrl());
    url.setScheme(url.scheme() == QLatin1String("https") ? QStringLiteral("wss") : QStringLiteral("ws"));
    if (url.path().isEmpty()) url.setPath(QStringLiteral("/"));

    QNetworkRequest request(url);
    m_base->authorizeWebSocket(request);

    // Trusted exactly as the action calls are (EuclidBaseClient::post): the local gateway runs
    // with a self-signed certificate, and a socket that refused what every other request accepts
    // would show the logs as unreachable for a server that is answering everything else.
    QSslConfiguration sslConfig = m_socket.sslConfiguration();
    sslConfig.setPeerVerifyMode(QSslSocket::VerifyNone);
    m_socket.setSslConfiguration(sslConfig);

    setState(m_reconnectAttempt > 0 ? QStringLiteral("reconnecting") : QStringLiteral("connecting"));
    m_socket.open(request);
}

void LogStreamClient::onConnected() {
    m_reconnectAttempt = 0;
    if (m_applicationId.isEmpty()) {
        m_socket.close();
        return;
    }
    sendSubscribe();
}

void LogStreamClient::sendSubscribe() {
    m_pendingId = QStringLiteral("logs-%1").arg(m_nextId++);
    QJsonObject frame{{"type", "logs-subscribe"},
                      {"id", m_pendingId},
                      {"applicationId", m_applicationId},
                      {"lines", m_lines}};
    if (!m_instanceId.isEmpty()) frame["instanceId"] = m_instanceId;
    sendJson(frame);
}

void LogStreamClient::sendJson(const QJsonObject &frame) {
    m_socket.sendTextMessage(QString::fromUtf8(QJsonDocument(frame).toJson(QJsonDocument::Compact)));
}

void LogStreamClient::onTextMessage(const QString &text) {
    const QJsonObject frame = QJsonDocument::fromJson(text.toUtf8()).object();
    const QString type = frame.value("type").toString();

    if (type == QLatin1String("logs-ack")) {
        if (frame.value("id").toString() != m_pendingId) return;
        m_subscription = frame.value("subscription").toString();
        m_pendingId.clear();
        setState(QStringLiteral("live"));
        emit watching(m_applicationId, frame.value("targets").toArray().toVariantList());
        return;
    }

    if (type == QLatin1String("log")) {
        // Lines of a subscription let go of already, still in flight: not this watch's.
        if (m_subscription.isEmpty() || frame.value("subscription").toString() != m_subscription) return;
        emit logsReceived(frame.value("applicationId").toString(m_applicationId),
                          frame.value("instanceId").toString(), frame.value("node").toString(),
                          frame.value("host").toString(), frame.value("backlog").toBool(),
                          frame.value("entries").toArray().toVariantList());
        return;
    }

    if (type == QLatin1String("error")) {
        // An error naming the subscribe in flight is the watch refused; any other is about some
        // other frame and only worth the state line.
        const QString message = frame.value("message").toString(QStringLiteral("refused by the gateway"));
        if (!m_pendingId.isEmpty() && frame.value("id").toString() == m_pendingId) {
            m_pendingId.clear();
            setState(QStringLiteral("error"), message);
            emit watchFailed(m_applicationId, message);
        }
        return;
    }

    if (type == QLatin1String("lag")) {
        // The gateway dropped frames this client was too slow to take; said rather than hidden,
        // since the view now has a gap in it.
        emit logsReceived(m_applicationId, QString(), QString(), QString(), false,
                          QVariantList{QVariantMap{{"level", "warning"},
                                                   {"message", QStringLiteral("[%1 frame(s) dropped - the view was too slow to keep up]")
                                                                       .arg(frame.value("dropped").toInt())}}});
    }
}

void LogStreamClient::onDisconnected() {
    m_subscription.clear();
    m_pendingId.clear();
    if (m_applicationId.isEmpty()) {
        setState(QStringLiteral("idle"));
        return;
    }
    scheduleReconnect();
}

void LogStreamClient::onError(QAbstractSocket::SocketError) {
    m_lastError = m_socket.errorString();
    // disconnected() follows for a connection that was up; a handshake that failed never had one,
    // so the retry is arranged here for that case.
    if (m_socket.state() == QAbstractSocket::UnconnectedState && !m_applicationId.isEmpty())
        scheduleReconnect();
}

void LogStreamClient::scheduleReconnect() {
    if (m_reconnectTimer.isActive()) return;
    const int delay = std::min(kReconnectMaxMs, kReconnectMinMs << std::min(m_reconnectAttempt, 5));
    ++m_reconnectAttempt;
    setState(QStringLiteral("reconnecting"),
             m_lastError.isEmpty() ? QStringLiteral("connection to the gateway lost") : m_lastError);
    m_reconnectTimer.start(delay);
}

void LogStreamClient::setState(const QString &state, const QString &error) {
    if (state == m_state && error == m_lastError) return;
    m_state = state;
    if (!error.isEmpty() || state == QLatin1String("live") || state == QLatin1String("idle")) m_lastError = error;
    emit stateChanged();
}
