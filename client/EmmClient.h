#pragma once

#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>
#include <memory>

class EuclidBaseClient;
class QNetworkReply;
class QSaveFile;

// EMM (module manager) calls: live status of the euclid-mgr-supervised
// module processes (instance counts, uptime, autoscaling capacity), and the
// JSON export/import of the modules' own database collections.
class EmmClient : public QObject {
    Q_OBJECT

public:
    explicit EmmClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);
    ~EmmClient() override;

    Q_INVOKABLE void fetchModuleStatus(const QString &moduleName);
    // The euclid version the server runs - its manager's, which every module is started with. Any
    // signed-in caller may ask; the About dialog does.
    Q_INVOKABLE void fetchServerVersion();

    // The whole module registry as euclid-mgr keeps it - the same "list-modules" call
    // fetchModuleStatus() makes, without narrowing it to one module. For a caller that wants the
    // shape of the installation rather than the detail of one module.
    Q_INVOKABLE void fetchModules();

    // The backup archives EMM has written, as "list-backups" reports them, with the backup
    // settings that same answer carries.
    //
    // Not scoped by the server: it lists every archive in the backup directory, each tagged with
    // the account and namespace whose records it holds (both empty for the installation-wide one).
    // Narrowing to a scope is the caller's to do. The directory is the EMM process's own, so on an
    // installation whose manager runs on several hosts this is the backups on EMM's host.
    Q_INVOKABLE void fetchBackups();

    // Module control. None of these act directly: each records what the module should look like,
    // and euclid-mgr's reconciler is what makes it so on its next pass - so the answer is always
    // "asked for", never "done".
    //
    // start/stop are refused for anything that is not a core euclid module: an application's or a
    // transfer server's desired state belongs to EAP and ETS, and anything recorded here would be
    // undone within seconds. EMM also refuses to stop itself, since nothing would be left to start
    // it again. restart is allowed for all of them, because it changes no desired state - but not
    // for a module that is stopped, which has nothing to restart.
    Q_INVOKABLE void startModule(const QString &name);
    Q_INVOKABLE void stopModule(const QString &name);
    Q_INVOKABLE void restartModule(const QString &name);

    // The bounds the autoscaler keeps the pool within. Pass -1 for either to leave it as it is;
    // the server needs at least one of them, refuses a floor above the ceiling, and treats a floor
    // of zero as meaningful - a module that may scale away entirely when idle.
    Q_INVOKABLE void setModuleInstances(const QString &name, int minInstances, int maxInstances);

    // Worker threads per instance, 1..256. A thread count is fixed when a process starts, so this
    // takes effect as the manager cycles the instances through it rather than immediately.
    Q_INVOKABLE void setModuleThreads(const QString &name, int threads);

    // The worker threads per instance as the server works them out ("get-threads"): set-threads
    // first, then euclid.modules.<name>.threads. -1 when neither says anything and the module runs
    // the default compiled into it, which only the module knows - source says which it was.
    Q_INVOKABLE void fetchModuleThreads(const QString &name);

    // The modules whose data can be exported and imported, in the order the UI should offer them.
    // Every module EMM has an export spec for except EMO, which is deliberately absent: it holds
    // nothing but monitoring samples, the one thing nobody wants restored on top of the live ones -
    // what to do with those is the operator's own decision, taken with mongodump rather than here.
    //
    // EKM is in the list and worth knowing about: its export carries the key material itself,
    // which is stored base64-encoded rather than encrypted. A file with ekm_key in it is as
    // sensitive as the database, and the dialog says so before writing one.
    //
    // ESS is the other one to think about before writing a file. A secret's value is stored
    // encrypted under an EKM key, so an ess export on its own is ciphertext - but exported
    // alongside ekm it is the lock and the key in the same file, which is the case the passphrase
    // is there for.
    Q_INVOKABLE static QStringList exportableModules();

    // Dumps each module's collections to one JSON file, in the shape "import" reads back.
    //
    // One request per module rather than the server's "all": a single response carrying every
    // module at once runs into the gateway's body limit, and per-module calls also give the UI
    // something honest to show progress with. Each module's collections are appended to the file
    // as its response arrives, so the whole export never has to sit in memory at once.
    //
    // includeObjects is the server's "full": the bulk child data (EQS/ENS messages, ESM objects)
    // that lives under the queues, topics and buckets. Off by default, and worth leaving off - it
    // dwarfs the definitions it hangs from.
    //
    // A passphrase, when given, seals the file: the server derives a key from it and each module's
    // data comes back encrypted, so what lands on disk is worth nothing without it. Required for
    // ekm, which the server refuses to export in the clear.
    Q_INVOKABLE void exportModules(const QStringList &modules, bool includeObjects, const QUrl &destination,
                                   const QString &passphrase);

    // Reads an export file and describes it without sending anything: what it holds, when it was
    // written, and how many documents each collection has. Returns {error} if it cannot be read.
    Q_INVOKABLE QVariantMap inspectImportFile(const QUrl &source) const;

    // Sends the collections of `modules` from `source` to the server, which upserts each document
    // by its "_id". Nothing is deleted: documents the file does not mention are left alone.
    Q_INVOKABLE void importFile(const QUrl &source, const QStringList &modules, const QString &passphrase);

    // Abandons whichever of the two is in flight. A gateway that accepts a request and then never
    // answers - one being redeployed underneath the application, say - would otherwise leave the
    // UI waiting on a transfer timeout with no way out.
    Q_INVOKABLE void cancel();

signals:
    void serverVersionLoaded(const QString &version);
    void serverVersionFailed(const QString &message);
    void moduleStatusLoaded(const QString &moduleName, qint64 uptimeSeconds, int runningInstances, int maxInstances);
    void moduleThreadsLoaded(const QString &moduleName, int threads, const QString &source);
    void moduleThreadsFailed(const QString &moduleName, const QString &message);
    void moduleStatusFailed(const QString &moduleName, const QString &message);
    // Each entry: {name, active, autoRestart, minInstances, maxInstances, runningInstances,
    // created, modified}. "active" is whether the module is enabled in the registry - whether
    // euclid-mgr should be running it at all - which is a different question from whether any
    // instance of it currently is. `total` is just the number of entries.
    void modulesLoaded(const QVariantList &modules, int total);
    void modulesFailed(const QString &message);
    // `action` is the euclid action that was accepted ("start-module", "set-instances", ...), so
    // one handler can report on all of them. Accepted, not carried out: the manager acts on its
    // next reconcile.
    void moduleActionDone(const QString &name, const QString &action);
    void moduleActionFailed(const QString &name, const QString &action, const QString &message);

    // Each entry: {name, path, accountId, namespace, startedAt, modified, size, complete}.
    // "complete" is false for an archive that is being written, or one whose write was killed -
    // the payload is there and the zip is not, so it is not something a restore can use.
    // `settings` is {directory, enabled, schedule, keep, full, encrypted}: without it, a count of
    // zero cannot be told from backups never having been switched on.
    void backupsLoaded(const QVariantList &backups, const QVariantMap &settings);
    void backupsFailed(const QString &message);

    // Emitted as each module's data is written, so a five-module export has five steps.
    void exportProgress(const QString &moduleName, int completed, int total);
    // collections is [{collection, documents}], one entry per collection written.
    void exportFinished(const QString &path, const QVariantList &collections, qint64 bytes);
    void exportFailed(const QString &message);

    // imported is [{collection, imported, failed}], skipped is [{collection, reason}] - both as
    // the server reported them.
    void importFinished(const QVariantList &imported, const QVariantList &skipped);
    void importFailed(const QString &message);

private:
    // The one shape every control action above has: a JSON body naming the module, and an answer
    // that only matters for whether it was accepted.
    void postModuleAction(const QString &action, const QString &name, const QJsonObject &body);

    // One export at a time, carried between the per-module replies.
    struct ExportJob {
        QStringList pending;
        QStringList requested;
        int total = 0;
        bool full = false;
        QString passphrase;
        // Chosen by the server for the first module and reused for the rest, so one key opens
        // every frame in the file.
        QString salt;
        std::unique_ptr<QSaveFile> file;
        QVariantList collections;
        bool wroteHeader = false;
        bool wroteFrame = false;
    };

    // Writes the file's envelope. Takes the first module's response, which for a sealed archive is
    // where the key parameters come from.
    void writeHeader(const QJsonObject &response);
    void requestNextModule();
    void failExport(const QString &message);

    EuclidBaseClient *m_base;
    std::unique_ptr<ExportJob> m_export;
    // The request currently out, so it can be aborted. Held weakly: replies delete themselves.
    QPointer<QNetworkReply> m_reply;
};
