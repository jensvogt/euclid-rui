#include "AppSettings.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QSettings>
#include <QUrl>
#include <algorithm>
#include <cmath>

namespace {
constexpr int kDefaultAutoRefreshSeconds = 10;
// Off: a table that reloads under the reader is worse than one that is a few seconds old. See
// AppSettings::liveListUpdates().
constexpr bool kDefaultLiveListUpdates = false;
constexpr double kDefaultUiDensity = 1.0;
constexpr auto kDefaultHost = "localhost";
constexpr int kDefaultPort = 5566;
constexpr bool kDefaultUseTls = true;

// JSON keys. The gateway settings are nested because they are only meaningful together.
constexpr auto kAutoRefreshSecondsKey = "autoRefreshSeconds";
constexpr auto kLiveListUpdatesKey = "liveListUpdates";
constexpr auto kUiDensityKey = "uiDensity";
constexpr auto kTimeZoneKey = "timeZone";
constexpr auto kGatewayKey = "gateway";
constexpr auto kHostKey = "host";
constexpr auto kPortKey = "port";
constexpr auto kUseTlsKey = "useTls";

// RFC 9421 rather than the bearer token. Both authenticate the same caller; what differs is how
// long they last. A token is minted for an hour and cannot be presented after that, so a window
// left open over lunch comes back refused - whereas an access key does not expire, and login hands
// one back precisely so a client can sign with it. The token remains the fallback for a session
// that has no key yet, which is every session up to the moment login answers.
constexpr auto kDefaultAuthMode = "rfc9421";
constexpr auto kAuthModeKey = "authMode";
constexpr auto kAccessKeyIdKey = "accessKeyId";
constexpr auto kSecretAccessKeyKey = "secretAccessKey";
constexpr auto kLastFileDialogFolderKey = "lastFileDialogFolder";
constexpr auto kSideNavCollapsedKey = "sideNavCollapsed";

bool isValidPort(const int port) { return port > 0 && port <= 65535; }

bool isKnownAuthMode(const QString &mode) {
    return mode == QLatin1String("bearer") || mode == QLatin1String("rfc9421");
}
}

QString AppSettings::configFilePath() {
    return QDir::homePath() + QStringLiteral("/.euclid/rui.json");
}

AppSettings::AppSettings(QObject *parent)
    : QObject(parent),
      // Defaults first; load() overwrites whatever the file actually specifies. Reading QSettings
      // for the starting values migrates an install from back when this class was QSettings-based
      // - once rui.json exists it wins, and the old INI/registry entry is simply left behind.
      m_autoRefreshSeconds(QSettings().value(kAutoRefreshSecondsKey, kDefaultAutoRefreshSeconds).toInt()),
      m_liveListUpdates(kDefaultLiveListUpdates),
      m_uiDensity(kDefaultUiDensity),
      m_host(kDefaultHost),
      m_port(kDefaultPort),
      m_useTls(kDefaultUseTls),
      m_authMode(kDefaultAuthMode),
      // Never empty, so every file dialog can bind to it without a fallback of its own.
      m_lastFileDialogFolder(QUrl::fromLocalFile(QDir::homePath()).toString()) {

    load();

    // Sanity-check whatever came out of the file or the old settings: it can be nonsense if the
    // JSON was hand-edited, and starting up pointing at an address no request can reach would
    // leave no way to fix it from the UI.
    m_autoRefreshSeconds = std::max(0, m_autoRefreshSeconds);
    if (m_host.isEmpty())
        m_host = kDefaultHost;
    if (!isValidPort(m_port))
        m_port = kDefaultPort;
    // An unknown mode would leave every request unauthenticated in a way that looks like a server
    // problem, so fall back rather than trust the file.
    // A profile written when SigV4 was still offered keeps signing, with the scheme that
    // replaced it: both prove the same request with the same access key, so this is a change of
    // spelling rather than of what the setting meant. Falling back to kDefaultAuthMode instead
    // would silently stop signing and start sending a bearer token, which is the one outcome
    // nobody chose.
    if (m_authMode == QLatin1String("sigv4"))
        m_authMode = QStringLiteral("rfc9421");
    if (!isKnownAuthMode(m_authMode))
        m_authMode = kDefaultAuthMode;

    // Write the file out on first run, so it exists to be found and edited before anything in the
    // UI has been changed.
    if (!QFile::exists(configFilePath()))
        save();
}

void AppSettings::load() {

    QFile file(configFilePath());
    if (!file.exists())
        return;
    if (!file.open(QIODevice::ReadOnly)) {
        qWarning("AppSettings: cannot read %s: %s", qUtf8Printable(configFilePath()), qUtf8Printable(file.errorString()));
        return;
    }

    QJsonParseError error{};
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &error);
    if (error.error != QJsonParseError::NoError || !document.isObject()) {
        // Keep the defaults and leave the file alone rather than overwriting what the user was in
        // the middle of hand-editing - the next setter call will rewrite it anyway.
        qWarning("AppSettings: ignoring malformed %s: %s", qUtf8Printable(configFilePath()), qUtf8Printable(error.errorString()));
        return;
    }

    const QJsonObject root = document.object();
    if (const QJsonValue value = root.value(kAutoRefreshSecondsKey); value.isDouble())
        m_autoRefreshSeconds = value.toInt();
    if (const QJsonValue value = root.value(kLiveListUpdatesKey); value.isBool())
        m_liveListUpdates = value.toBool();
    // Clamped on the way in as well as through the setter: a hand-edited 0.2 would otherwise
    // leave rows shorter than their text, with no way to see the slider to put it back.
    if (const QJsonValue value = root.value(kUiDensityKey); value.isDouble())
        m_uiDensity = std::clamp(value.toDouble(), kMinimumUiDensity, kMaximumUiDensity);

    // One this computer does not know - a file copied from another machine, or a typing error -
    // leaves the system's zone in place.
    if (const QByteArray zone = root.value(kTimeZoneKey).toString().toUtf8(); !zone.isEmpty() && QTimeZone::isTimeZoneIdAvailable(zone))
        m_timeZone = QString::fromUtf8(zone);

    if (const QJsonValue value = root.value(kAuthModeKey); value.isString())
        m_authMode = value.toString();
    if (const QJsonValue value = root.value(kAccessKeyIdKey); value.isString())
        m_accessKeyId = value.toString();
    if (const QJsonValue value = root.value(kSecretAccessKeyKey); value.isString())
        m_secretAccessKey = value.toString();
    if (const QJsonValue value = root.value(kLastFileDialogFolderKey); value.isString() && !value.toString().isEmpty())
        m_lastFileDialogFolder = value.toString();
    if (const QJsonValue value = root.value(kSideNavCollapsedKey); value.isBool())
        m_sideNavCollapsed = value.toBool();

    const QJsonObject gateway = root.value(kGatewayKey).toObject();
    if (const QJsonValue value = gateway.value(kHostKey); value.isString())
        m_host = value.toString().trimmed();
    if (const QJsonValue value = gateway.value(kPortKey); value.isDouble())
        m_port = value.toInt();
    if (const QJsonValue value = gateway.value(kUseTlsKey); value.isBool())
        m_useTls = value.toBool();
}

void AppSettings::save() const {

    const QString path = configFilePath();
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        qWarning("AppSettings: cannot create directory for %s", qUtf8Printable(path));
        return;
    }

    QJsonObject gateway;
    gateway[kHostKey] = m_host;
    gateway[kPortKey] = m_port;
    gateway[kUseTlsKey] = m_useTls;

    QJsonObject root;
    root[kAutoRefreshSecondsKey] = m_autoRefreshSeconds;
    root[kLiveListUpdatesKey] = m_liveListUpdates;
    root[kUiDensityKey] = m_uiDensity;
    root[kTimeZoneKey] = m_timeZone;
    root[kAuthModeKey] = m_authMode;
    root[kAccessKeyIdKey] = m_accessKeyId;
    root[kSecretAccessKeyKey] = m_secretAccessKey;
    root[kLastFileDialogFolderKey] = m_lastFileDialogFolder;
    root[kSideNavCollapsedKey] = m_sideNavCollapsed;
    root[kGatewayKey] = gateway;

    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        qWarning("AppSettings: cannot write %s: %s", qUtf8Printable(path), qUtf8Printable(file.errorString()));
        return;
    }
    // Indented, not compact: the whole point of putting this in the home directory rather than in
    // ~/.config is that it can be opened and edited by hand.
    file.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
    file.close();
    // The file holds a secret access key once signature auth is configured, so it is owner-only -
    // the same footing the euclid CLI puts $HOME/.euclid/credentials on.
    file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
}

void AppSettings::setAuthMode(const QString &authMode) {
    if (!isKnownAuthMode(authMode) || authMode == m_authMode)
        return;
    m_authMode = authMode;
    save();
    emit credentialsChanged();
}

void AppSettings::setAccessKeyId(const QString &accessKeyId) {
    const QString trimmed = accessKeyId.trimmed();
    if (trimmed == m_accessKeyId)
        return;
    m_accessKeyId = trimmed;
    save();
    emit credentialsChanged();
}

void AppSettings::setSecretAccessKey(const QString &secretAccessKey) {
    const QString trimmed = secretAccessKey.trimmed();
    if (trimmed == m_secretAccessKey)
        return;
    m_secretAccessKey = trimmed;
    save();
    emit credentialsChanged();
}

void AppSettings::setAutoRefreshSeconds(const int seconds) {
    const int clamped = std::max(0, seconds);
    if (m_autoRefreshSeconds == clamped)
        return;
    m_autoRefreshSeconds = clamped;
    save();
    emit autoRefreshSecondsChanged();
}

void AppSettings::setLiveListUpdates(const bool enabled) {
    if (m_liveListUpdates == enabled)
        return;
    m_liveListUpdates = enabled;
    save();
    emit liveListUpdatesChanged();
}

void AppSettings::setUiDensity(const double factor) {
    // Rounded to whole per cent, which is what the slider shows: a drag otherwise writes the file
    // for every pixel of movement with values nobody can tell apart.
    const double clamped = std::round(std::clamp(factor, kMinimumUiDensity, kMaximumUiDensity) * 100.0) / 100.0;
    if (qFuzzyCompare(m_uiDensity, clamped))
        return;
    m_uiDensity = clamped;
    save();
    emit uiDensityChanged();
}

void AppSettings::setTimeZone(const QString &timeZone) {
    if (timeZone == m_timeZone)
        return;
    if (!timeZone.isEmpty() && !QTimeZone::isTimeZoneIdAvailable(timeZone.toUtf8()))
        return;
    m_timeZone = timeZone;
    save();
    emit timeZoneChanged();
}

QStringList AppSettings::availableTimeZones() {
    QStringList zones;
    for (const QByteArray &id : QTimeZone::availableTimeZoneIds())
        zones << QString::fromUtf8(id);
    zones.sort();
    zones.removeDuplicates();
    return zones;
}

QTimeZone AppSettings::displayZone() const {
    return m_timeZone.isEmpty() ? QTimeZone::systemTimeZone() : QTimeZone(m_timeZone.toUtf8());
}

QString AppSettings::formatInTimeZone(const double msecsSinceEpoch, const QString &format) const {
    return QDateTime::fromMSecsSinceEpoch(static_cast<qint64>(msecsSinceEpoch), displayZone()).toString(format);
}

double AppSettings::startOfDayInTimeZone(const bool week) const {
    const QTimeZone zone = displayZone();
    QDate day = QDateTime::currentDateTimeUtc().toTimeZone(zone).date();
    if (week)
        day = day.addDays(1 - day.dayOfWeek());
    // startOfDay() rather than midnight: where the clocks go forward at midnight, there is none.
    return static_cast<double>(day.startOfDay(zone).toMSecsSinceEpoch());
}

void AppSettings::setLastFileDialogFolder(const QString &folder) {
    // An empty value would leave the next dialog with nothing to open at, so it is ignored rather
    // than stored - the previous folder is a better answer than none.
    if (folder.isEmpty() || folder == m_lastFileDialogFolder)
        return;
    m_lastFileDialogFolder = folder;
    save();
    emit lastFileDialogFolderChanged();
}

void AppSettings::setSideNavCollapsed(const bool collapsed) {
    if (collapsed == m_sideNavCollapsed)
        return;
    m_sideNavCollapsed = collapsed;
    save();
    emit sideNavCollapsedChanged();
}

void AppSettings::setHost(const QString &host) {
    const QString trimmed = host.trimmed();
    if (trimmed.isEmpty() || trimmed == m_host)
        return;
    m_host = trimmed;
    save();
    emit baseUrlChanged();
}

void AppSettings::setPort(const int port) {
    if (!isValidPort(port) || port == m_port)
        return;
    m_port = port;
    save();
    emit baseUrlChanged();
}

void AppSettings::setUseTls(const bool useTls) {
    if (useTls == m_useTls)
        return;
    m_useTls = useTls;
    save();
    emit baseUrlChanged();
}

QString AppSettings::baseUrl() const {
    return QStringLiteral("%1://%2:%3/").arg(m_useTls ? QStringLiteral("https") : QStringLiteral("http"), m_host, QString::number(m_port));
}
