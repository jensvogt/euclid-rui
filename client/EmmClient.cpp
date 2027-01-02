#include "EmmClient.h"
#include "EuclidBaseClient.h"

#include <QDateTime>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QSaveFile>

namespace {
    // An export or import is one request that dumps or writes whole collections, so it gets far
    // longer than the default 15 seconds meant for calls that answer a page at a time. Not longer
    // still: this is an inactivity timeout, and what it really bounds is how long a gateway that
    // has stopped answering looks like one that is merely busy.
    constexpr int kTransferTimeoutMs = 2 * 60 * 1000;

    // Which module owns which collection, mirroring moduleExportSpecs() in the server's
    // EmmServer.cpp. Only used to describe an import file - the server does its own mapping, and
    // rejects any collection it does not recognise.
    QString moduleForCollection(const QString &collection) {
        static const QHash<QString, QString> owners{
                {QStringLiteral("eqs_queue"), QStringLiteral("eqs")},
                {QStringLiteral("eqs_message"), QStringLiteral("eqs")},
                {QStringLiteral("ens_topic"), QStringLiteral("ens")},
                {QStringLiteral("ens_subscription"), QStringLiteral("ens")},
                {QStringLiteral("ens_message"), QStringLiteral("ens")},
                {QStringLiteral("esm_bucket"), QStringLiteral("esm")},
                {QStringLiteral("esm_subscription"), QStringLiteral("esm")},
                {QStringLiteral("esm_object"), QStringLiteral("esm")},
                {QStringLiteral("ess_secret"), QStringLiteral("ess")},
                {QStringLiteral("eam_user"), QStringLiteral("eam")},
                {QStringLiteral("eam_usergroup"), QStringLiteral("eam")},
                {QStringLiteral("eam_account"), QStringLiteral("eam")},
                {QStringLiteral("eam_namespace"), QStringLiteral("eam")},
                {QStringLiteral("emm_module"), QStringLiteral("emm")},
                {QStringLiteral("emo_data"), QStringLiteral("emo")},
                {QStringLiteral("eap_application"), QStringLiteral("eap")},
                {QStringLiteral("ets_server"), QStringLiteral("ets")},
                {QStringLiteral("ekm_key"), QStringLiteral("ekm")},
        };
        return owners.value(collection);
    }
}// namespace

EmmClient::EmmClient(EuclidBaseClient *baseClient, QObject *parent) : QObject(parent), m_base(baseClient) {}

EmmClient::~EmmClient() = default;

QStringList EmmClient::exportableModules() {
    return {QStringLiteral("eam"), QStringLiteral("eap"), QStringLiteral("ekm"), QStringLiteral("emm"),
            QStringLiteral("ens"), QStringLiteral("eqs"), QStringLiteral("esm"), QStringLiteral("ess"),
            QStringLiteral("ets")};
}

void EmmClient::fetchServerVersion() {
    m_base->post("emm", "get-server-version", QJsonObject(), true,
         [this](const QJsonObject &response) { emit serverVersionLoaded(response.value("version").toString()); },
         [this](const QString &message) { emit serverVersionFailed(message); });
}

void EmmClient::fetchModuleStatus(const QString &moduleName) {
    // Only administrators may ask EMM anything, and no role changes that. EMO answers the part of
    // it this needs, under the same field names, to whoever may read metrics. Administrators still
    // ask EMM, which also works against a server that predates EMO's action.
    const bool admin = m_base->isAdmin();
    m_base->post(admin ? "emm" : "emo", admin ? "list-modules" : "list-module-status", QJsonObject{}, true,
         [this, moduleName](const QJsonObject &response) {
             for (const QJsonArray modules = response.value("modules").toArray(); const auto &moduleValue : modules) {
                 const QJsonObject module = moduleValue.toObject();
                 if (module.value("name").toString().compare(moduleName, Qt::CaseInsensitive) != 0)
                     continue;

                 int runningInstances = 0;
                 QDateTime earliestStart;
                 for (const QJsonArray instances = module.value("instances").toArray(); const auto &instanceValue : instances) {
                     const QJsonObject instance = instanceValue.toObject();
                     if (instance.value("state").toString() != "RUNNING")
                         continue;
                     ++runningInstances;
                     // The process's start, not the slot's creation, which outlives every restart.
                     // "created" only for a server that predates "started".
                     QString startText = instance.value("started").toString();
                     if (startText.isEmpty())
                         startText = instance.value("created").toString();
                     if (const QDateTime started = QDateTime::fromString(startText, Qt::ISODateWithMs); started.isValid() && (!earliestStart.isValid() || started < earliestStart))
                         earliestStart = started;
                 }

                 const qint64 uptimeSeconds = earliestStart.isValid()
                     ? earliestStart.secsTo(QDateTime::currentDateTimeUtc())
                     : 0;
                 // The ceiling in force: a limit set through set-instances wins over the configured
                 // one on the record, which the manager rewrites from its configuration.
                 const int desiredMax = module.value("desiredMaxInstances").toInt(-1);
                 const int maxInstances = desiredMax >= 0 ? desiredMax : module.value("maxInstances").toInt(1);
                 emit moduleStatusLoaded(moduleName, uptimeSeconds, runningInstances, maxInstances);
                 return;
             }
             emit moduleStatusFailed(moduleName, "Module \"" + moduleName + "\" was not found.");
         },
         [this, moduleName](const QString &message) {
             emit moduleStatusFailed(moduleName, message);
         });
}

void EmmClient::fetchModules() {
    m_base->post("emm", "list-modules", QJsonObject{}, true,
         [this](const QJsonObject &response) {
             QVariantList modules;
             for (const QJsonArray array = response.value("modules").toArray(); const auto &value : array) {
                 const QJsonObject module = value.toObject();

                 // The instances are carried through as well as counted: a list only needs the
                 // count, but the details page shows the processes themselves - which pid, in what
                 // state, restarted how often - and they arrive in this same answer.
                 int runningInstances = 0;
                 QVariantList instanceList;
                 for (const QJsonArray instances = module.value("instances").toArray(); const auto &instanceValue : instances) {
                     const QJsonObject instance = instanceValue.toObject();
                     if (instance.value("state").toString() == QLatin1String("RUNNING"))
                         ++runningInstances;

                     QVariantMap entry;
                     entry["instanceId"] = instance.value("instanceId").toString();
                     entry["pid"] = instance.value("pid").toInt();
                     // Which machine that pid is on, as the worker running it reported. Empty is
                     // the manager's own host rather than "unknown" - that is what every instance
                     // on an installation with no workers carries, and what every record written
                     // before the field existed carries too. A pid without it says little: the
                     // installation path is the same everywhere and pids collide across machines.
                     entry["host"] = instance.value("host").toString();
                     entry["state"] = instance.value("state").toString();
                     entry["socketPath"] = instance.value("socketPath").toString();
                     // The port this instance was given for an HTTP listener of its own, 0 for a
                     // module that has none. For an application pool it is where that instance is
                     // actually reachable - the thing the API gateway routes to.
                     entry["httpPort"] = instance.value("httpPort").toInt();
                     entry["restartCount"] = instance.value("restartCount").toInt();
                     // The three an instance says about itself, which the manager never writes and
                     // cannot observe: how loaded it is, how much work is waiting, and when it last
                     // said so. -1 means it has never reported - a different thing from reporting
                     // nothing, and the difference between "idle" and "not instrumented".
                     entry["utilisation"] = instance.value("utilisation").toDouble(-1.0);
                     entry["backlog"] = instance.value("backlog").toInteger(-1);
                     entry["loadReportedAt"] = instance.value("loadReportedAt").toString();
                     // Work no request is waiting on - an async purge, say. The autoscaler passes
                     // over an instance reporting any, so it explains a pool that will not shrink.
                     entry["backgroundTasks"] = instance.value("backgroundTasks").toInt();
                     // When the running process started - not "created", which is when the slot
                     // was first made and survives every restart. Empty when nothing runs.
                     entry["started"] = instance.value("started").toString();
                     entry["created"] = instance.value("created").toString();
                     entry["modified"] = instance.value("modified").toString();
                     instanceList << entry;
                 }

                 QVariantMap entry;
                 entry["name"] = module.value("name").toString();
                 entry["active"] = module.value("active").toBool();
                 // What the control actions accept for this module. Defaulted for a server that
                 // predates them: a module is assumed controllable and running rather than having
                 // its menu greyed out on a field that was never sent.
                 entry["core"] = module.value("core").toBool(true);
                 entry["desiredStopped"] = module.value("desiredStopped").toBool(false);
                 // What the module is meant to be doing - RUNNING or STOPPED - and why not running:
                 // "inactive", "stopped" or "database-backend" (EMD where the documents are in
                 // MongoDB). Its instances are judged against this, not against "active". Worked out
                 // the server's way for a server that does not send it yet, minus the EMD rule,
                 // which needs the server's configuration.
                 const bool meantToRun = entry["active"].toBool() && !entry["desiredStopped"].toBool();
                 entry["desiredState"] = module.value("desiredState").toString(meantToRun ? QStringLiteral("RUNNING") : QStringLiteral("STOPPED"));
                 entry["desiredStateReason"] = module.value("desiredStateReason").toString(
                         entry["active"].toBool() ? (meantToRun ? QString() : QStringLiteral("stopped")) : QStringLiteral("inactive"));
                 entry["autoRestart"] = module.value("autoRestart").toBool();
                 // The limits in force - the server's own rule: one set through set-instances (the
                 // "desired" fields) wins, because minInstances/maxInstances on the record are
                 // rewritten from the manager's configuration and never become the runtime value.
                 // Reading the record's pair showed a limit that had been set and applied as unset.
                 // The configured pair is kept beside them for whoever wants to say where a limit
                 // came from.
                 const int configuredMin = module.value("minInstances").toInt();
                 const int configuredMax = module.value("maxInstances").toInt(1);
                 const int desiredMin = module.value("desiredMinInstances").toInt(-1);
                 const int desiredMax = module.value("desiredMaxInstances").toInt(-1);
                 entry["minInstances"] = desiredMin >= 0 ? desiredMin : configuredMin;
                 entry["maxInstances"] = desiredMax >= 0 ? desiredMax : configuredMax;
                 entry["configuredMinInstances"] = configuredMin;
                 entry["configuredMaxInstances"] = configuredMax;
                 // Still passed on: -1 when nothing was set at runtime, which is how a view tells a
                 // configured limit from one somebody set.
                 entry["desiredMinInstances"] = desiredMin;
                 entry["desiredMaxInstances"] = desiredMax;
                 entry["desiredThreads"] = module.value("desiredThreads").toInt(-1);
                 entry["runningInstances"] = runningInstances;
                 entry["instances"] = instanceList;

                 // What the manager runs and where it listens - only interesting one module at a
                 // time, which is what the details page is.
                 entry["executable"] = module.value("executable").toString();
                 entry["socketPath"] = module.value("socketPath").toString();
                 entry["maxRestarts"] = module.value("maxRestarts").toInt(-1);
                 // Null for a module that has never started, which is why it is read as a string
                 // rather than defaulted to an epoch date nobody meant.
                 entry["lastStartTime"] = module.value("lastStartTime").toString();
                 entry["created"] = module.value("created").toString();
                 entry["modified"] = module.value("modified").toString();
                 modules << entry;
             }
             emit modulesLoaded(modules, static_cast<int>(modules.size()));
         },
         [this](const QString &message) {
             emit modulesFailed(message);
         });
}

void EmmClient::fetchBackups() {
    m_base->post("emm", "list-backups", QJsonObject{}, true,
         [this](const QJsonObject &response) {
             QVariantList backups;
             for (const QJsonArray array = response.value("backups").toArray(); const auto &value : array) {
                 const QJsonObject backup = value.toObject();

                 QVariantMap entry;
                 entry["name"] = backup.value("name").toString();
                 entry["path"] = backup.value("path").toString();
                 // The scope the file holds, taken from the directory it sits in: both empty for
                 // the installation-wide archive, the namespace empty for an account's own.
                 entry["accountId"] = backup.value("accountId").toString();
                 entry["namespace"] = backup.value("namespace").toString();
                 entry["startedAt"] = backup.value("startedAt").toString();
                 entry["modified"] = backup.value("modified").toString();
                 entry["size"] = backup.value("size").toInteger();
                 entry["complete"] = backup.value("complete").toBool();
                 backups << entry;
             }

             QVariantMap settings;
             settings["directory"] = response.value("directory").toString();
             // Defaulted to what the server defaults to, so a count of zero from an installation
             // that never configured backups still reads as "on, and nothing written yet".
             settings["enabled"] = response.value("enabled").toBool(true);
             settings["schedule"] = response.value("schedule").toString();
             settings["keep"] = response.value("keep").toInt();
             settings["full"] = response.value("full").toBool();
             settings["encrypted"] = response.value("encrypted").toBool();

             emit backupsLoaded(backups, settings);
         },
         [this](const QString &message) {
             emit backupsFailed(message);
         });
}

void EmmClient::postModuleAction(const QString &action, const QString &name, const QJsonObject &body) {
    m_base->post("emm", action, body, true,
         [this, name, action](const QJsonObject &response) {
             emit moduleActionDone(name, action);
         },
         [this, name, action](const QString &message) {
             emit moduleActionFailed(name, action, message);
         });
}

void EmmClient::startModule(const QString &name) {
    postModuleAction(QStringLiteral("start-module"), name, QJsonObject{{"name", name}});
}

void EmmClient::stopModule(const QString &name) {
    postModuleAction(QStringLiteral("stop-module"), name, QJsonObject{{"name", name}});
}

void EmmClient::restartModule(const QString &name) {
    postModuleAction(QStringLiteral("restart-module"), name, QJsonObject{{"name", name}});
}

void EmmClient::setModuleInstances(const QString &name, const int minInstances, const int maxInstances) {
    QJsonObject body;
    body["name"] = name;
    // Omitted rather than sent as -1: absent is what tells the server to leave that bound alone,
    // and a negative one is an error.
    if (minInstances >= 0)
        body["minInstances"] = minInstances;
    if (maxInstances >= 0)
        body["maxInstances"] = maxInstances;

    postModuleAction(QStringLiteral("set-instances"), name, body);
}

void EmmClient::setModuleThreads(const QString &name, const int threads) {
    QJsonObject body;
    body["name"] = name;
    body["threads"] = threads;

    postModuleAction(QStringLiteral("set-threads"), name, body);
}

void EmmClient::fetchModuleThreads(const QString &name) {
    m_base->post("emm", "get-threads", QJsonObject{{"name", name}}, true,
         [this, name](const QJsonObject &response) {
             // null, not a number, when the module's built-in default applies.
             const auto threads = response.value("threads");
             emit moduleThreadsLoaded(name, threads.isDouble() ? threads.toInt() : -1, response.value("source").toString());
         },
         [this, name](const QString &message) { emit moduleThreadsFailed(name, message); });
}

void EmmClient::exportModules(const QStringList &modules, const bool includeObjects, const QUrl &destination,
                              const QString &passphrase) {
    if (m_export) {
        emit exportFailed(QStringLiteral("An export is already running."));
        return;
    }
    if (modules.isEmpty()) {
        emit exportFailed(QStringLiteral("Select at least one module to export."));
        return;
    }

    const QString path = destination.isLocalFile() ? destination.toLocalFile() : destination.toString();
    auto file = std::make_unique<QSaveFile>(path);
    if (!file->open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        emit exportFailed(QStringLiteral("Cannot write %1: %2").arg(path, file->errorString()));
        return;
    }

    m_export = std::make_unique<ExportJob>();
    m_export->pending = modules;
    m_export->requested = modules;
    m_export->total = static_cast<int>(modules.size());
    m_export->full = includeObjects;
    m_export->passphrase = passphrase;
    m_export->file = std::move(file);

    // A plain file gets its envelope now and the collections streamed into it. A sealed one cannot:
    // its header carries the salt and iteration count the server chose, which only the first
    // response knows - so writeHeader() runs once that arrives.
    if (passphrase.isEmpty())
        writeHeader({});

    requestNextModule();
}

void EmmClient::writeHeader(const QJsonObject &response) {
    QJsonArray moduleNames;
    for (const QString &module: m_export->requested)
        moduleNames.append(module);

    // The same envelope the server's own export produces, so an unencrypted file written here is
    // one "import" reads without knowing the difference. A sealed file adds the parameters needed
    // to derive the key again, and swaps the collections for the frames that hold them.
    QJsonObject envelope;
    envelope["modules"] = moduleNames;
    envelope["full"] = m_export->full;
    envelope["exportedAt"] = response.contains("exportedAt")
                                     ? response.value("exportedAt").toString()
                                     : QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
    if (!m_export->passphrase.isEmpty()) {
        m_export->salt = response.value("salt").toString();
        envelope["encrypted"] = true;
        envelope["kdf"] = response.value("kdf");
        envelope["iterations"] = response.value("iterations");
        envelope["cipher"] = response.value("cipher");
        envelope["salt"] = m_export->salt;
    }

    // Serialized as an object and then opened up again, rather than assembled by hand: the values
    // in it are the server's, and quoting them correctly is not this function's business. What
    // follows the brace is written frame by frame as the modules answer.
    QByteArray header = QJsonDocument(envelope).toJson(QJsonDocument::Compact);
    header.chop(1);
    header += m_export->passphrase.isEmpty() ? ",\"collections\":{" : ",\"frames\":[";

    m_export->file->write(header);
    m_export->wroteHeader = true;
}

void EmmClient::requestNextModule() {
    if (!m_export)
        return;

    if (m_export->pending.isEmpty()) {
        m_export->file->write(m_export->passphrase.isEmpty() ? "}}" : "]}");
        const QString path = m_export->file->fileName();
        if (!m_export->file->commit()) {
            failExport(QStringLiteral("Cannot finish writing %1.").arg(path));
            return;
        }
        const QVariantList collections = m_export->collections;
        const qint64 bytes = QFile(path).size();
        m_export.reset();
        emit exportFinished(path, collections, bytes);
        return;
    }

    const QString module = m_export->pending.takeFirst();
    QJsonObject body;
    body["modules"] = QJsonArray{module};
    body["full"] = m_export->full;
    if (!m_export->passphrase.isEmpty()) {
        body["passphrase"] = m_export->passphrase;
        // Every frame in one file has to open with the same key, so the salt the first response
        // came back with is handed to the rest.
        if (!m_export->salt.isEmpty())
            body["salt"] = m_export->salt;
    }

    m_reply = m_base->post("emm", "export", body, true,
         [this, module](const QJsonObject &response) {
             if (!m_export)
                 return;

             if (!m_export->wroteHeader)
                 writeHeader(response);

             if (m_export->passphrase.isEmpty()) {
                 const QJsonObject collections = response.value("collections").toObject();
                 for (auto it = collections.constBegin(); it != collections.constEnd(); ++it) {
                     const QJsonArray documents = it.value().toArray();
                     // The key needs no escaping: collection names come from the server's own fixed
                     // list (eqs_queue, esm_object, ...), not from anything a user names.
                     QByteArray entry = m_export->wroteFrame ? ",\"" : "\"";
                     entry += it.key().toUtf8();
                     entry += "\":";
                     entry += QJsonDocument(documents).toJson(QJsonDocument::Compact);
                     m_export->file->write(entry);
                     m_export->wroteFrame = true;
                     m_export->collections.append(QVariantMap{{"collection", it.key()},
                                                              {"documents", documents.size()}});
                 }
             } else {
                 // One sealed frame per module, base64 as the server encoded it. What is inside is
                 // not this client's business - it has no key and no way to derive one.
                 QByteArray entry = m_export->wroteFrame ? ",\"" : "\"";
                 entry += response.value("data").toString().toUtf8();
                 entry += "\"";
                 m_export->file->write(entry);
                 m_export->wroteFrame = true;
                 // Counted per module rather than per collection: the counts are inside the frame.
                 m_export->collections.append(QVariantMap{{"collection", module}, {"documents", -1}});
             }

             emit exportProgress(module, m_export->total - static_cast<int>(m_export->pending.size()), m_export->total);
             requestNextModule();
         },
         [this, module](const QString &message) {
             failExport(QStringLiteral("%1: %2").arg(module, message));
         },
         kTransferTimeoutMs);
}

void EmmClient::cancel() {
    // Aborting makes the reply finish with OperationCanceledError, so the request's own error path
    // reports it - one route out, whether the gateway answered, timed out, or was given up on.
    if (m_reply)
        m_reply->abort();
}

void EmmClient::failExport(const QString &message) {
    if (m_export) {
        // Nothing half-written is left behind: QSaveFile only replaces the target on commit().
        m_export->file->cancelWriting();
        m_export.reset();
    }
    emit exportFailed(message);
}

QVariantMap EmmClient::inspectImportFile(const QUrl &source) const {
    const QString path = source.isLocalFile() ? source.toLocalFile() : source.toString();
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {{"error", QStringLiteral("Cannot read %1: %2").arg(path, file.errorString())}};

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError)
        return {{"error", QStringLiteral("Not a JSON file: %1").arg(parseError.errorString())}};
    if (!document.isObject())
        return {{"error", QStringLiteral("Not a euclid export.")}};

    const QJsonObject root = document.object();
    const bool encrypted = root.value("encrypted").toBool();

    QVariantMap summary{{"path", path},
                        {"encrypted", encrypted},
                        {"exportedAt", root.value("exportedAt").toString()},
                        {"full", root.value("full").toBool()}};

    // A sealed file describes itself from its envelope and no further: which modules, when, and
    // how the key was derived. The counts are inside the frames, and stay there - this client has
    // no key, and the file is only opened where the passphrase is checked, on the server.
    if (encrypted) {
        if (!root.value("frames").isArray())
            return {{"error", QStringLiteral("Not a euclid export: sealed but with no frames.")}};

        QStringList modules;
        for (const QJsonValue &value: root.value("modules").toArray())
            modules.append(value.toString());
        modules.sort();

        summary.insert("modules", modules);
        summary.insert("frames", root.value("frames").toArray().size());
        summary.insert("documents", -1);
        summary.insert("collections", QVariantList{});
        return summary;
    }

    if (!root.contains("collections"))
        return {{"error", QStringLiteral("Not a euclid export: no \"collections\" object.")}};

    const QJsonObject collections = root.value("collections").toObject();
    QVariantList entries;
    QStringList modules;
    int documents = 0;
    for (auto it = collections.constBegin(); it != collections.constEnd(); ++it) {
        const QString module = moduleForCollection(it.key());
        const int count = it.value().toArray().size();
        documents += count;
        entries.append(QVariantMap{{"collection", it.key()},
                                   {"module", module.isEmpty() ? QStringLiteral("unknown") : module},
                                   {"documents", count},
                                   // EMO is never written from here and never restored from here;
                                   // an unrecognised collection is one the server would refuse.
                                   {"supported", !module.isEmpty() && exportableModules().contains(module)}});
        if (!module.isEmpty() && !modules.contains(module))
            modules.append(module);
    }
    modules.sort();

    summary.insert("documents", documents);
    summary.insert("modules", modules);
    summary.insert("collections", entries);
    return summary;
}

void EmmClient::importFile(const QUrl &source, const QStringList &modules, const QString &passphrase) {
    if (modules.isEmpty()) {
        emit importFailed(QStringLiteral("Select at least one module to import."));
        return;
    }

    const QString path = source.isLocalFile() ? source.toLocalFile() : source.toString();
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        emit importFailed(QStringLiteral("Cannot read %1: %2").arg(path, file.errorString()));
        return;
    }

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError) {
        emit importFailed(QStringLiteral("Not a JSON file: %1").arg(parseError.errorString()));
        return;
    }
    const QJsonObject root = document.object();

    QJsonArray moduleNames;
    for (const QString &module: modules)
        moduleNames.append(module);

    QJsonObject body;
    if (root.value("encrypted").toBool()) {
        if (passphrase.isEmpty()) {
            emit importFailed(QStringLiteral("This export is sealed - it needs the passphrase it was written with."));
            return;
        }
        // Sent as it lies on disk, with the key parameters it was sealed under. Opening it is the
        // server's job: it holds the passphrase only for the length of the call, and this client
        // has no way to read a frame even if it wanted to.
        body["encrypted"] = true;
        body["kdf"] = root.value("kdf");
        body["iterations"] = root.value("iterations");
        body["cipher"] = root.value("cipher");
        body["salt"] = root.value("salt");
        body["frames"] = root.value("frames");
        body["passphrase"] = passphrase;
        body["modules"] = moduleNames;
    } else {
        // Sent already filtered rather than leaving it all to the server's own "modules" filter:
        // what the user deselected is then not on the wire at all. The filter goes along with it
        // anyway, so anything this does not recognise - a collection from a newer euclid - is
        // still refused by the server rather than written on the strength of its name.
        const QJsonObject collections = root.value("collections").toObject();
        QJsonObject selected;
        for (auto it = collections.constBegin(); it != collections.constEnd(); ++it) {
            if (modules.contains(moduleForCollection(it.key())))
                selected[it.key()] = it.value();
        }
        if (selected.isEmpty()) {
            emit importFailed(QStringLiteral("The file holds nothing for the selected modules."));
            return;
        }
        body["collections"] = selected;
        body["modules"] = moduleNames;
    }

    m_reply = m_base->postRaw("emm", "import", {}, QJsonDocument(body).toJson(QJsonDocument::Compact),
         [this](const QJsonObject &response) {
             QVariantList imported;
             const QJsonObject results = response.value("imported").toObject();
             for (auto it = results.constBegin(); it != results.constEnd(); ++it) {
                 const QJsonObject result = it.value().toObject();
                 imported.append(QVariantMap{{"collection", it.key()},
                                             {"imported", result.value("imported").toInt()},
                                             {"failed", result.value("failed").toInt()}});
             }

             QVariantList skipped;
             for (const QJsonArray array = response.value("skipped").toArray(); const auto &value : array) {
                 const QJsonObject entry = value.toObject();
                 skipped.append(QVariantMap{{"collection", entry.value("collection").toString()},
                                            {"reason", entry.value("reason").toString()}});
             }
             emit importFinished(imported, skipped);
         },
         [this](const QString &message) {
             emit importFailed(message);
         },
         kTransferTimeoutMs);
}
