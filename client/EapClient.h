#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QList>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

class EuclidBaseClient;

// EAP (application) calls - the control plane for applications euclid runs. Like ETS next door,
// EAP runs nothing itself: it owns the definitions (which artifact in which bucket, which runtime,
// which EAM user it runs as, how far it may scale) and start/stop only write a desired state that
// euclid-mgr's reconciler turns into processes. So every application carries both `state` (what is
// actually running) and `desiredState` (what was asked for), and `instances` for how many are up.
// Every action here is admin-only server-side.
class EapClient : public QObject {
    Q_OBJECT

public:
    explicit EapClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);

    // "list-applications" takes a prefix but has no paging and returns no total, same as ETS.
    Q_INVOKABLE void fetchApplications(const QString &prefix = QString(),
                                       const QString &matchType = QString());

    // `bucket` is an ESM bucket *name* and `artifact` an object key inside it; both are resolved
    // server-side at creation, so a typo is reported now rather than surfacing later as an
    // application that never starts. Created STOPPED whatever else is passed.
    //
    // `userId` is optional, and leaving it empty is the normal case: EAP then creates a technical
    // principal of its own ("app-<applicationId>") with its own access key and a grant for the
    // application's account and namespace, and deletes it again with the application - so an
    // application never has to borrow a person's credentials. Naming a user instead makes the
    // application act as that user, who must already exist and already have an access key.
    //
    // `buckets` and `queues` are *names*, resolved to ERNs server-side and stored as the
    // application's resource list. Leaving both empty means unrestricted within its own account;
    // naming any restricts it to those, which is what ESM and EQS then enforce.
    // `type` is "PROCESS" or "JOB", or empty to let the server apply its own default - which is
    // PROCESS, the behaviour everything deployed before the field existed has. The server refuses
    // any other word rather than reading it as UNKNOWN and running it as a process anyway.
    //
    // `schedule` is a cron expression for a JOB that runs on one, and empty for a job started on
    // demand. Only valid on a JOB: a PROCESS is held at its instance count for as long as it is
    // RUNNING, so a schedule on one would be stored, listed, and never fire - which is why the
    // server refuses that pair rather than keeping it.
    //
    // `version` is which build this is, and the server needs it to be answerable from the
    // definition alone: it reads one out of the artifact key where the key carries an x.y.z
    // ("orders-1.4.0.jar"), and refuses the create outright where it cannot - a native executable
    // called "image-processing" carries nothing to read, and a redeploy later has nothing to
    // compare against if the first build was never recorded. Sent only when given, so a key that
    // names its own version still answers for itself.
    Q_INVOKABLE void createApplication(const QString &applicationId, const QString &runtime, const QString &bucket,
                                       const QString &artifact, const QString &version = QString(),
                                       const QString &userId = QString(),
                                       const QString &type = QString(), const QString &schedule = QString(),
                                       const QStringList &buckets = QStringList(), const QStringList &queues = QStringList(),
                                       const QString &command = QString(), const QStringList &arguments = QStringList(),
                                       const QVariantMap &environment = QVariantMap(),
                                       int minInstances = 1, int maxInstances = 1, int readyTimeoutMs = 30000,
                                       int memoryLimitMb = 0, double cpuLimit = 0.0);

    // The hosts euclid places applications on - registered by a `euclid-wrk` announcing itself
    // rather than created by anybody, so this is a census of what has turned up and not a list
    // somebody maintains. Not the manager's own host, and not where euclid's modules run: those
    // stay with the manager.
    //
    // Takes nothing. The server answers with the nodes of the caller's account, and the two flags
    // on each are the ones worth reading together: `live` is whether the node has renewed inside
    // the lease period, and `drained` whether it has been taken out of placement while still
    // running what it has. A node can be live and drained at once, which is what draining is for.
    Q_INVOKABLE void fetchNodes();

    // One node by name, for a details page. Answers with the node at the top level rather than
    // under a field, and 404s for a name that is not registered.
    Q_INVOKABLE void fetchNode(const QString &node);

    // Removes a node's *registration*, which is not a way to take a node out of service and must
    // not be offered as one. The leases are left alone and a worker that is still running simply
    // finds itself unregistered on its next renewal and registers again - so deleting a live node
    // achieves nothing except briefly losing its record. Draining it and then stopping the worker
    // is how a node is retired.
    //
    // What it is for: freeing a node name so a different principal can claim it. The first
    // registration of a name binds it, and that binding is what stops one worker inheriting
    // another's instance assignments and application credentials - so giving the name away is a
    // deliberate act, and administrators only, unlike every other node action here.
    Q_INVOKABLE void deleteNode(const QString &node);

    // Takes a node out of placement, or puts it back. Not a stop, and this is the whole point of
    // it: a drained node goes on running what it already has and goes on renewing its leases, and
    // its instances leave only as they are replaced. A node that downed tools on being drained
    // would make draining an outage, which is the opposite of what it is for.
    //
    // By node name, which is what the worker registered as.
    Q_INVOKABLE void setNodeDrained(const QString &node, bool drained);

    // Only the fields named are changed server-side, so this sends just those.
    Q_INVOKABLE void updateApplication(const QString &applicationId, const QVariantMap &changes);

    // A JOB's runs, newest first: one row per process - when it started and ended, how long it
    // took, how it ended (COMPLETED, CRASHED, OOM_KILLED, STOPPED, LOST, or RUNNING still), and
    // where it ran. Rows expire on the server after a while.
    Q_INVOKABLE void fetchJobRuns(const QString &applicationId, int pageIndex = 0, int pageSize = 25);
    // Deletes every recorded run of the job - the history only; the job and its schedule stay.
    Q_INVOKABLE void clearJobHistory(const QString &applicationId);
    // One run out of the history, by the runId list-job-runs gave it. The server refuses a run that
    // is still going: its end would otherwise have nowhere to be recorded.
    Q_INVOKABLE void deleteJobRun(const QString &applicationId, const QString &runId);

    Q_INVOKABLE void deleteApplication(const QString &applicationId);

    // Deploys a build that is already in the application's bucket: it repoints the definition at
    // `artifact` and stamps it with `version`, and that stamp is the deployment - the manager reads
    // the changed definition as a new revision and restarts the running instances onto it within a
    // few seconds. Upload the artifact first (EsmClient::uploadObject), since EAP refuses a build
    // it cannot find.
    //
    // Refused server-side unless the artifact's bytes differ from the deployed ones: a build that
    // is byte for byte the one already running is a restart that changes nothing, and a deployment
    // nobody could account for afterwards.
    //
    // force overrides that refusal, for when redeploying the same bytes is the point - an artifact
    // that was deleted and is being put back, or a host that lost its copy of the build. The server
    // logs the reason it was told to ignore, so a pool that restarted onto the same build is still
    // answerable for afterwards.
    Q_INVOKABLE void redeployApplication(const QString &applicationId, const QString &artifact, const QString &version,
                                         bool force = false);

    // The autoscaler's bounds, and the call to change them. Either may be left as it stands by
    // passing -1, which is what lets a ceiling be raised without naming the floor it has to clear.
    //
    // Not updateApplication(), which takes the same two fields and corrects them without saying
    // so: it clamps a floor to at least 1 and lifts a ceiling to meet the floor, so a request
    // nobody could have meant came back as a success carrying numbers nobody asked for.
    // scale-application refuses those instead and says why - a floor of 0 is stop-application's
    // job, and a floor above the ceiling is a mistake worth hearing about rather than a pool
    // silently scaled to something else.
    //
    // Administrators only, unlike the reads on this client.
    Q_INVOKABLE void scaleApplication(const QString &applicationId, int minInstances = -1, int maxInstances = -1);

    // How much memory (MiB) and CPU (cores) one instance may use - "set-application-limits". Per
    // instance, not per pool; 0 removes a limit and -1 leaves it as it is, as scaleApplication()
    // leaves a bound. Enforced by each worker as the instance cgroup's memory.max and cpu.max.
    //
    // Restarts nothing: instances started from now on get the new limits, running ones keep the
    // ones they started under until restartApplication() - a JVM sized its heap from the limit it
    // started with. updateApplication() with the same fields restarts the pool instead.
    //
    // Refused with 409 when the account's nodes could not keep the promise a memory limit makes
    // (admission): one instance larger than any node offers, or minInstances of them on top of what
    // the account's other running applications commit. Administrators only.
    Q_INVOKABLE void setApplicationLimits(const QString &applicationId, int memoryLimitMb = -1, double cpuLimit = -1.0);

    // Merges declaration files into the single document that is stored beside the artifact.
    //
    // `sources` is either the files themselves or one folder, in which case every *.json in it is
    // read - the two ways the CLI's "eap deploy-infrastructure --dir" is reached from a dialog. How
    // a declaration is split across files is the author's business, so they are merged by section
    // and kind rather than by filename, and two files naming the same resource is refused rather
    // than resolved: whichever a merge preferred, the other author would have been overruled
    // without being told.
    //
    // Structure only. Whether "readwrite" is an access level queues have, and whether a "uses"
    // entry names something that exists, are the server's to answer - it re-reads this document
    // when it applies it, and mirroring its permission table here would be a copy that drifts.
    //
    // `applicationId` empty merges without stamping the document or checking whose it is, which is
    // what a dialog needs to show a selection before the application has been named; the stamped
    // document is asked for again with the name, once there is one.
    //
    // Returns {error, document, fileNames, creates, uses}: `error` empty means `document` is the
    // JSON to store and `fileNames` the files it was made of - a folder expanded into them - and
    // non-empty means nothing was merged and it says why, naming the file.
    //
    // `useOnly` turns ownership into access: every `creates` entry becomes a `uses` entry with every
    // access level its kind has, noting the application that owns it, and the files' own
    // applicationId is dropped. For an application sharing another's resources - the same service
    // as a cron job under another profile, say - which may not own them too: EAP refuses a second
    // owner. Routes are left out (one application publishes a route), and counted as skippedRoutes.
    Q_INVOKABLE QVariantMap mergeDeclaration(const QList<QUrl> &sources, const QString &applicationId,
                                             bool useOnly = false) const;

    // Applies the declaration stored beside the application's artifact - the object called
    // "<applicationId>.euclid.json" in the application's own bucket, which names the queues and
    // topics the application owns and the resources somebody else owns that it has to reach.
    //
    // A full reconcile, not an addition: what the declaration names is created, what this
    // application owned and no longer declares is *deleted* - with a queue's messages and a
    // bucket's objects - and its access grants are replaced with exactly the ones the file asks
    // for. That is why it answers with what it did rather than simply succeeding.
    //
    // Create, update and redeploy apply it in passing; this is the way to apply it on its own,
    // after the declaration has been uploaded. Nothing about the running processes changes, and
    // the definition is deliberately not stamped - the manager would read that as a new revision
    // and restart the pool for a change that does not concern it.
    //
    // The RUI's half of the CLI's "eap deploy-infrastructure", which merges a folder of
    // declaration files, uploads the result and then calls this. Uploading is ESM's job here too
    // (EsmClient::uploadObject), so what is left is this.
    //
    // Administrators only.
    Q_INVOKABLE void applyInfrastructure(const QString &applicationId);

    // Asks EAP what applying this merged declaration would do, without storing or changing anything
    // - "eap apply --dry-run". The dialog calls it before it uploads, so a declaration EAP will not
    // accept - an unknown kind, a setting out of range, a "uses" entry naming something that does
    // not exist - is refused while nothing has been stored, in EAP's own words, rather than stored
    // beside the artifact and refused on every deploy after. Answers infrastructurePlanned or
    // infrastructurePlanFailed. Needs an EAP that knows plan-infrastructure; an older one refuses it
    // as unknown, which is also a failure here rather than an apply.
    Q_INVOKABLE void planInfrastructure(const QString &applicationId, const QString &document);

    // ── Egress rate limiting ─────────────────────────────────────────────────
    // How fast one application may call one outside site - the token bucket and the slots it is
    // held to, and what it is allowed.
    //
    // Per application and per site: two applications calling the same site each have their own
    // bucket, so the downloader that must go gently does not slow down the one that need not. Per
    // *application* rather than per instance, because a limit each instance kept would be
    // multiplied by the autoscaler exactly when there is the most to fetch - the site on the other
    // end counts requests per source, not per process.
    //
    // A site appears once the application has asked for a permit to call it. The site "*" is the
    // application's own default for every site it has no limit of its own for, and carries no
    // state - nobody acquires a permit for it. What a site is held to, in order: its own limit,
    // then the application's "*", then the installation's euclid.modules.eap.egress.default.
    //
    // `applicationId` empty lists every application's sites that the caller's account and
    // namespace can see; naming one lists that application's.
    //
    // Administrators only, like everything else that decides what euclid runs and how.
    Q_INVOKABLE void fetchEgressSites(const QString &applicationId = QString());

    // Sets what one application may do to one site, or to all of its sites with "*". Each limit is
    // left as it stands when passed below zero, which is how one of the three is changed without
    // restating the others - and why the sentinel is negative: zero is a value with a meaning of
    // its own, "no limit", for the rate and for the concurrency alike.
    //
    // `burst` is raised to 1 server-side if asked for less: a bucket that cannot hold one token
    // never grants a request.
    Q_INVOKABLE void setEgressLimit(const QString &applicationId, const QString &site,
                                    double requestsPerSecond = -1, double burst = -1, int concurrent = -1);

    // Takes one of an application's sites back to what it would be held to without a limit of its
    // own - the application's "*", or the installation's default. Not "no limits", and not a
    // reset: the tokens, the slots in flight and any block the site asked for all stay, since
    // forgetting the slots would let the site be overrun the moment this is called.
    //
    // Refused with 404 if that application has no limit of its own for the site.
    Q_INVOKABLE void deleteEgressLimit(const QString &applicationId, const QString &site);

    // Forgets one of an application's sites outright: its limit, its tokens, the slots it holds and
    // when it was last called. deleteEgressLimit()'s bigger sibling - that one takes back a
    // decision and leaves the site listed, this one leaves nothing.
    //
    // Not a ban, and worth saying so where a user can read it: a site is listed because the
    // application asked for a permit to call it, so one it still calls is listed again on its next
    // request, held to whatever it inherits. What goes for good is only the state - which is why
    // anything in flight for that site loses its slots the moment this is called.
    //
    // Refused with 404 if that application has no state for the site at all.
    Q_INVOKABLE void deleteEgressSite(const QString &applicationId, const QString &site);

    // Both only write desiredState; the reconciler is what acts on it.
    Q_INVOKABLE void startApplication(const QString &applicationId);
    Q_INVOKABLE void stopApplication(const QString &applicationId);

    // Takes the instances down and lets the manager bring them back, without changing anything
    // about the definition: no new artifact, no new version, and desiredState is left as it is.
    // What it writes is the stamp the reconciler reads as a new revision - the same mechanism a
    // redeploy uses, minus the build - so the pool goes and comes back within a pass or two.
    //
    // Refused for an application that is not desired RUNNING: there is nothing to restart, and the
    // only way to honour it would be to start what somebody stopped. The server says so rather than
    // quietly doing nothing, because "restarted" and "still stopped" are acted on differently.
    //
    // Administrators only.
    Q_INVOKABLE void restartApplication(const QString &applicationId);

signals:
    // Each run: {instanceId, node, host, pid, state, startedAt, endedAt (absent while running),
    // elapsedMs, exit}.
    void jobRunsLoaded(const QString &applicationId, const QVariantList &runs, int total);
    void jobRunsFailed(const QString &applicationId, const QString &message);
    void jobHistoryCleared(const QString &applicationId, int removed);
    void jobHistoryClearFailed(const QString &applicationId, const QString &message);
    void jobRunDeleted(const QString &applicationId, const QString &runId);
    void jobRunDeleteFailed(const QString &applicationId, const QString &runId, const QString &message);
    // Each entry: {applicationId, ern, accountId, region, runtime, bucketErn, artifactKey, command,
    // arguments, environment, resources, userId, minInstances, maxInstances, readyTimeoutMs,
    // state, desiredState, instances, created, modified}. `total` is just the number of entries.
    void applicationsLoaded(const QVariantList &applications, int total);
    void applicationsFailed(const QString &message);
    // Each entry: {id, name, region, accountId, namespace, principal, labels, cpuCount, version, os,
    // arch, drained, live, lastSeen}. `id` is what fetchNode(), setNodeDrained() and deleteNode()
    // are given - the name alone may be several nodes'. An empty `namespace` beside a region is a
    // node that serves every namespace of its account.
    // `os` and `arch` are what the worker's binary was built for, reported on registration; both
    // are empty for a node whose worker predates the fields. `live` is
    // the server's reading against its own lease period rather than something computed from
    // lastSeen here - the client does not know what period the installation runs with, and
    // guessing one would make a node look dead on a deployment that simply renews slowly.
    void nodesLoaded(const QVariantList &nodes, int total);
    void nodesFailed(const QString &message);
    // Confirmed by the server, carrying the state it stored - so a page can say which way it went
    // rather than assuming the click took.
    void nodeDrainChanged(const QString &node, bool drained);
    void nodeDrainFailed(const QString &message);
    // One node, shaped like a nodesLoaded() entry and with one field more: "applications", each
    // {applicationId, runtimeName, namespace, runtime, instances, running} - what this node is
    // actually running, which only get-node answers. Carries the name it was asked for, so a page
    // showing one node is not confused by an answer about another.
    void nodeLoaded(const QString &node, const QVariantMap &details);
    void nodeLoadFailed(const QString &node, const QString &message);
    void nodeDeleted(const QString &node);
    void nodeDeleteFailed(const QString &message);
    void applicationsReload();
    void applicationCreated(const QString &applicationId);
    void applicationCreateFailed(const QString &message);
    // Emitted for start/stop/update once the server confirms; carries the new desiredState so a
    // details page can show the intent without waiting for the next list.
    void applicationStateChanged(const QString &applicationId, const QString &desiredState);
    void applicationStateFailed(const QString &message);
    // The definition now names this artifact and this version, and the manager has been given a new
    // revision to restart onto.
    void applicationRedeployed(const QString &applicationId, const QString &artifact, const QString &version);
    void applicationRedeployFailed(const QString &message);
    // The restart was recorded. `instances` is what was running when it was asked for and not what
    // came back: nothing has happened yet when this arrives - the manager acts on its next pass.
    void applicationRestarted(const QString &applicationId, int instances);
    // Carries the server's wording, which for the one refusal it has names the application and what
    // to do instead ("start-application"), so it is worth passing on as it stands.
    void applicationRestartFailed(const QString &message);
    // What applying the declaration did. `declared` is false for an application that has no
    // declaration stored at all, which is not an error - most do not - and the four lists are then
    // empty. They are ERNs: what was created, what was deleted because the file no longer names
    // it, and the resources access was granted on and revoked from.
    void infrastructureApplied(const QString &applicationId, bool declared, const QStringList &created,
                               const QStringList &deleted, const QStringList &granted, const QStringList &revoked);
    // A declaration that could not be read or could not be applied: malformed JSON, an access level
    // that is not one of the known ones, a "uses" entry naming something that does not exist, or a
    // file that declares a different application than the one it is stored under.
    void infrastructureApplyFailed(const QString &message);
    // What applying would do, by ERN: created, adopted, updated, deleted, kept, granted, revoked.
    void infrastructurePlanned(const QString &applicationId, const QVariantMap &plan);
    // EAP's reason the declaration cannot be applied.
    void infrastructurePlanFailed(const QString &message);
    // Every site an application has asked a permit for, and what the installation falls back to
    // for one with no limit anywhere above it. Each entry: {applicationId, site, requestsPerSecond,
    // burst, concurrent, limitsSet, allSites, tokens, inFlight, blockedUntil, lastUsed}.
    //
    // The "*" entry - allSites true - is the application's own default and has no state: its
    // tokens, inFlight and blockedUntil are absent on the wire and zero here, because nothing
    // acquires a permit for it.
    void egressSitesLoaded(const QVariantList &sites, const QVariantMap &defaultLimits);
    void egressSitesFailed(const QString &message);
    // A limit was written: the listing is stale, since a site's row carries what it is held to.
    void egressSitesReload();
    // The limits that application's site is held to now, after a set or a clear.
    void egressLimitChanged(const QString &applicationId, const QString &site, const QVariantMap &limits);
    void egressLimitFailed(const QString &message);
    // The site is gone from the listing, not merely back to what it inherits. Separate from
    // egressLimitChanged() because there are no limits to report afterwards - there is no row.
    void egressSiteDeleted(const QString &applicationId, const QString &site);

    // The bounds as the server stored them, which is both of them even when only one was sent.
    void applicationScaled(const QString &applicationId, int minInstances, int maxInstances);
    // Carries the server's own wording: it is the side that decides what a bound may be, and it
    // names the way out - stopping the application rather than scaling it to nothing.
    void applicationScaleFailed(const QString &message);
    // The limits as stored, read back from the definition the server answered with.
    // `cpuLimitKnown` is false when the answer carries no cpuLimit at all: a server built before CPU
    // limits, which takes the request, stores the memory limit and drops the CPU one without a word.
    void applicationLimitsSet(const QString &applicationId, int memoryLimitMb, double cpuLimit, bool cpuLimitKnown);
    void applicationLimitsFailed(const QString &message);

private:
    // Turns the "infrastructure" block of an answer into infrastructureApplied/
    // infrastructureApplyFailed. Shared because two actions carry it: apply-infrastructure, which
    // is about nothing else, and create-application, which applies the declaration in passing.
    void reportInfrastructure(const QString &applicationId, const QJsonObject &infrastructure);

    EuclidBaseClient *m_base;
};
