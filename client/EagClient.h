#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class EuclidBaseClient;

// EAG (API gateway) calls - the routing table in front of the EAP application pools. A route is a
// path prefix, what answers beneath it, and the methods and authentication it answers for; the
// gateway resolves an application's instances (and therefore their ports) when a request arrives,
// so a route says nothing about where anything is running.
//
// What answers is either an application euclid runs, or euclid itself: a route may instead name a
// module and one action on it (see Entity::EAG::Route::moduleTarget), which is how a browser can
// reach "login" without talking to a second origin. Exactly one of the two, never both - the
// server refuses anything else.
//
// Every action here is administrator-only server-side: publishing a path decides what the outside
// world can reach, which is not a per-user setting. The pages repeat that check so a non-admin is
// told rather than shown an empty table.
class EagClient : public QObject {
    Q_OBJECT

public:
    explicit EagClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);

    // "list-routes" takes a prefix (matched against the routeId) but has no paging and returns no
    // total, like ETS's list-servers - every route comes back and the count is what arrived.
    Q_INVOKABLE void fetchRoutes(const QString &prefix = QString(),
                                 const QString &matchType = QString());
    Q_INVOKABLE void fetchRoute(const QString &routeId);

    // `methods` empty means every method, which is what the server stores for "all" - see
    // Entity::EAG::Route::methods. `authentication` is "NONE" or "EUCLID".
    //
    // Pass either `applicationId` or `moduleTarget` + `moduleAction`, leaving the other empty:
    // create-route refuses both and refuses neither, and a module route without an action would
    // have nothing to dispatch on.
    // `timeout` is the seconds the backend has to answer on this route, 0 being the gateway's own
    // default - see Entity::EAG::Route::timeout. The server refuses anything above 3600.
    // `allowedSources` are IP addresses or CIDR networks allowed to call the route; empty means
    // anywhere. The server refuses an entry that is not one, rather than dropping it.
    Q_INVOKABLE void createRoute(const QString &routeId, const QString &path, const QString &applicationId,
                                 const QString &moduleTarget = QString(), const QString &moduleAction = QString(),
                                 const QStringList &methods = QStringList(),
                                 const QString &authentication = QStringLiteral("NONE"),
                                 bool active = true, int timeout = 0,
                                 const QStringList &allowedSources = QStringList());

    // Only the fields named are changed server-side, so a caller can send one of them without
    // restating the rest. Pass "methods" as a list, "active" as a bool.
    //
    // Send "applicationId" or "moduleTarget"/"moduleAction", never both: each clears the other
    // server-side, and naming both would leave which one wins up to the order they are read in.
    Q_INVOKABLE void updateRoute(const QString &routeId, const QVariantMap &changes);

    // Taking a route out of service without deleting it, which is what `active` is for: it goes
    // back exactly as it was. Both go through update-route.
    Q_INVOKABLE void enableRoute(const QString &routeId);
    Q_INVOKABLE void disableRoute(const QString &routeId);

    Q_INVOKABLE void deleteRoute(const QString &routeId);

    // The ports the gateway answers on, what each speaks, and - for an HTTPS one - the EKM
    // certificate it terminates TLS with. "list-listeners" takes no arguments and has no paging:
    // an installation has a handful of ports at most.
    //
    // These are read-only here because they are read-only server-side: a listener comes out of
    // euclid.modules.eag.listeners and is fixed until the module restarts. Changing one is a
    // configuration change on the host, not something this page can offer.
    Q_INVOKABLE void fetchListeners();

signals:
    // Each entry: {routeId, ern, accountId, region, namespace, path, applicationId, moduleTarget,
    // moduleAction, methods, authentication, active, created, modified}. `total` is the number of
    // entries - the action has no paging.
    void routesLoaded(const QVariantList &routes, int total);
    void routesFailed(const QString &message);
    void routesReload();
    void routeLoaded(const QString &routeId, const QVariantMap &route);
    void routeCreated(const QString &routeId);
    void routeCreateFailed(const QString &message);
    // Emitted for update, enable and disable alike, carrying the route as it now stands so a
    // details page can show the change without waiting for the next listing.
    void routeUpdated(const QString &routeId, const QVariantMap &route);
    void routeUpdateFailed(const QString &message);
    void routeDeleted(const QString &routeId);
    void routeDeleteFailed(const QString &message);

    // Each entry: {namespace, port, protocol, serving, certificate, certificateConfigured,
    // certificateFound, and - when the certificate is stored - certificateErn, certificateSubject,
    // certificateIssuer, certificateSerialNumber, certificateFingerprint,
    // certificateSubjectAltNames, certificateGenerated, certificateNotBefore, certificateNotAfter,
    // certificateExpired}.
    //
    // `serving` says whether the ports are actually bound, which is not the same question as
    // whether they were configured: one whose port was taken, or whose certificate would not
    // load, is still listed - it is the one somebody is looking for - but answers nothing.
    void listenersLoaded(const QVariantList &listeners, int total, bool serving);
    void listenersFailed(const QString &message);

private:
    EuclidBaseClient *m_base;
};
