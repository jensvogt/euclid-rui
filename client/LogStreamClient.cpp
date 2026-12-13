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

QString LogStreamClient::watch(const QString &applicationId, const QString &instanceId, const int lines) {
    const QString watchId = QStringLiteral("w%1").arg(m_nextWatch++);
    Watch watch;
    watch.applicationId = applicationId;
    watch.instanceId = instanceId;
    watch.lines = std::clamp(lines, 0, 2000);
    m_watches.insert(watchId, watch);

    if (m_socket.state() == QAbstractSocket::ConnectedState) {
        subscribe(watchId);
    } else if (m_socket.state() == QAbstractSocket::UnconnectedState && !m_reconnectTimer.isActive()) {
        m_reconnectAttempt = 0;
        open();
    }
    // Connecting, or waiting to reconnect: onConnected() subscribes every watch.
    return watchId;
}

void LogStreamClient::stop(const QString &watchId) {
    const auto it = m_watches.constFind(watchId);
    if (it == m_watches.constEnd()) return;
    if (!it->subscription.isEmpty() && m_socket.state() == QAbstractSocket::ConnectedState)
        sendJson({{"type", "logs-unsubscribe"}, {"subscription", it->subscription}});
    m_watches.erase(it);
    closeIfIdle();
}

void LogStreamClient::closeIfIdle() {
    // Nothing else uses this connection: closed with its last watch rather than kept idle.
    if (!m_watches.isEmpty()) return;
    m_reconnectTimer.stop();
    if (m_socket.state() != QAbstractSocket::UnconnectedState)
        m_socket.close();
    setState(QStringLiteral("idle"));
}

void LogStreamClient::open() {
    if (m_watches.isEmpty()) return;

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
    if (m_watches.isEmpty()) {
        m_socket.close();
        return;
    }
    setState(QStringLiteral("live"));
    for (auto it = m_watches.keyBegin(); it != m_watches.keyEnd(); ++it)
        subscribe(*it);
}

void LogStreamClient::subscribe(const QString &watchId) {
    auto it = m_watches.find(watchId);
    if (it == m_watches.end()) return;
    it->pendingId = QStringLiteral("logs-%1").arg(m_nextFrame++);
    it->subscription.clear();
    QJsonObject frame{{"type", "logs-subscribe"},
                      {"id", it->pendingId},
                      {"applicationId", it->applicationId},
                      {"lines", it->lines}};
    if (!it->instanceId.isEmpty()) frame["instanceId"] = it->instanceId;
    sendJson(frame);
}

void LogStreamClient::sendJson(const QJsonObject &frame) {
    m_socket.sendTextMessage(QString::fromUtf8(QJsonDocument(frame).toJson(QJsonDocument::Compact)));
}

QString LogStreamClient::watchForSubscription(const QString &subscription) const {
    if (subscription.isEmpty()) return {};
    for (auto it = m_watches.constBegin(); it != m_watches.constEnd(); ++it)
        if (it->subscription == subscription) return it.key();
    return {};
}

QString LogStreamClient::watchForPending(const QString &pendingId) const {
    if (pendingId.isEmpty()) return {};
    for (auto it = m_watches.constBegin(); it != m_watches.constEnd(); ++it)
        if (it->pendingId == pendingId) return it.key();
    return {};
}

void LogStreamClient::onTextMessage(const QString &text) {
    const QJsonObject frame = QJsonDocument::fromJson(text.toUtf8()).object();
    const QString type = frame.value("type").toString();

    if (type == QLatin1String("logs-ack")) {
        const QString watchId = watchForPending(frame.value("id").toString());
        if (watchId.isEmpty()) {
            // The watch was stopped while its subscribe was in flight: let the subscription go.
            const QString orphan = frame.value("subscription").toString();
            if (!orphan.isEmpty()) sendJson({{"type", "logs-unsubscribe"}, {"subscription", orphan}});
            return;
        }
        Watch &watch = m_watches[watchId];
        watch.subscription = frame.value("subscription").toString();
        watch.pendingId.clear();
        setState(QStringLiteral("live"));
        emit watching(watchId, watch.applicationId, frame.value("targets").toArray().toVariantList());
        return;
    }

    if (type == QLatin1String("log")) {
        // Lines of a subscription let go of already, still in flight, match no watch and are dropped.
        const QString watchId = watchForSubscription(frame.value("subscription").toString());
        if (watchId.isEmpty()) return;
        emit logsReceived(watchId, frame.value("applicationId").toString(m_watches.value(watchId).applicationId),
                          frame.value("instanceId").toString(), frame.value("node").toString(),
                          frame.value("host").toString(), frame.value("backlog").toBool(),
                          frame.value("entries").toArray().toVariantList());
        return;
    }

    if (type == QLatin1String("error")) {
        // An error naming a subscribe in flight is that watch refused; it is dropped, and its view
        // told. Any other error is about some other frame.
        const QString watchId = watchForPending(frame.value("id").toString());
        if (watchId.isEmpty()) return;
        const QString message = frame.value("message").toString(QStringLiteral("refused by the gateway"));
        m_watches.remove(watchId);
        emit watchFailed(watchId, message);
        closeIfIdle();
        return;
    }

    if (type == QLatin1String("lag")) {
        // The gateway dropped frames this connection was too slow to take - every watch on it may
        // have a gap now, so each view is told.
        const QVariantList note{QVariantMap{{"level", "warning"},
                                            {"message", QStringLiteral("[%1 frame(s) dropped - the view was too slow to keep up]")
                                                                .arg(frame.value("dropped").toInt())}}};
        for (auto it = m_watches.constBegin(); it != m_watches.constEnd(); ++it)
            emit logsReceived(it.key(), it->applicationId, QString(), QString(), QString(), false, note);
    }
}

void LogStreamClient::onDisconnected() {
    for (auto &watch: m_watches) {
        watch.subscription.clear();
        watch.pendingId.clear();
    }
    if (m_watches.isEmpty()) {
        setState(QStringLiteral("idle"));
        return;
    }
    scheduleReconnect();
}

void LogStreamClient::onError(QAbstractSocket::SocketError) {
    m_lastError = m_socket.errorString();
    // disconnected() follows for a connection that was up; a handshake that failed never had one,
    // so the retry is arranged here for that case.
    if (m_socket.state() == QAbstractSocket::UnconnectedState && !m_watches.isEmpty())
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
