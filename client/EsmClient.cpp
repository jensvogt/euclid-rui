#include "EsmClient.h"
#include "EuclidBaseClient.h"

#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QVariantMap>

namespace {
// Matches the euclid CLI's DEFAULT_PART_SIZE (euclid/cli/include/euclid/cli/esm/EsmCli.h): files at
// or above this size go through create-upload/upload-part/complete-upload, split into parts of
// this same size; smaller files go through "put-object" in a single request.
constexpr qint64 kMultipartThreshold = 5 * 1024 * 1024;
}

EsmClient::EsmClient(EuclidBaseClient *baseClient, QObject *parent) : QObject(parent), m_base(baseClient) {}

void EsmClient::fetchBuckets(const QString &prefix, const int pageIndex, const int pageSize, const QString &sortColumn, const QString &sortDirection, const bool includeInternal, const QString &matchType) {
    QJsonObject body;
    body["prefix"] = prefix;
    EuclidBaseClient::addMatchType(body, matchType);
    body["pageSize"] = pageSize;
    body["pageIndex"] = pageIndex;
    body["sortColumn"] = sortColumn;
    body["sortDirection"] = sortDirection;
    body["includeInternal"] = includeInternal;

    m_base->post("esm", "list-buckets", body, true,
         [this](const QJsonObject &response) {
             QVariantList buckets;
             for (const QJsonArray array = response.value("buckets").toArray(); const auto &value : array) {
                 const QJsonObject bucket = value.toObject();
                 QVariantMap entry;
                 entry["name"] = bucket.value("name").toString();
                 entry["ern"] = bucket.value("ern").toString();
                 entry["owner"] = bucket.value("owner").toString();
                 // 64-bit deliberately. QJsonValue::toInt() does not truncate a number that will
                 // not fit an int, it abandons it and returns its default - so a 30 GB bucket came
                 // through as 0 and rendered as "0 B", a wrong answer that reads like an empty
                 // bucket. Both of these pass 2^31 in an installation of any size.
                 entry["size"] = bucket.value("size").toInteger();
                 entry["objects"] = bucket.value("objects").toInteger();
                 // Directory markers, kept apart from the objects count: a zero-byte key ending
                 // in "/" that holds an empty directory open for a transfer client. Counting them
                 // as objects made a transfer bucket read "5 objects, 0 B" for one file.
                 entry["directories"] = bucket.value("directories").toInteger();
                 entry["tags"] = bucket.value("tags").toObject().toVariantMap();
                 // "LOW", "MEDIUM", "HIGH", or empty for a bucket that states none - which is not
                 // the same as MEDIUM, and is why this stays a string rather than being defaulted.
                 entry["priority"] = bucket.value("priority").toString();
                 entry["encrypted"] = bucket.value("encrypted").toBool();
                 // Whether the bucket's events are being held - see Entity::ESM::Bucket::stopped.
                 // The objects are untouched either way: a stopped bucket is read and written as
                 // before, it is only what it announces that waits.
                 entry["stopped"] = bucket.value("stopped").toBool();
                 // Whether an upload over an existing key keeps the object it replaces as a
                 // non-current version - see setBucketVersioning().
                 entry["versioning"] = bucket.value("versioning").toBool();
                 // The most non-current versions a key keeps; 0 keeps them all.
                 entry["maxVersions"] = bucket.value("maxVersions").toInteger();
                 // Only ever true in a listing an administrator asked to include them in, so a row
                 // can be marked as euclid's own rather than sitting unexplained among the user's.
                 entry["internal"] = bucket.value("internal").toBool();
                 entry["encryptionKeyErn"] = bucket.value("encryptionKeyErn").toString();
                 entry["created"] = bucket.value("created").toString();
                 entry["modified"] = bucket.value("modified").toString();
                 buckets << entry;
             }
             emit bucketsLoaded(buckets, response.value("total").toInt());
         },
         [this](const QString &message) {
             emit bucketsFailed(message);
         });
}

void EsmClient::createBucket(const QString &name, const QString &priority) {
    QJsonObject body;
    body["name"] = name;
    // Only when there is one. create-bucket refuses a priority it does not recognise rather than
    // ignoring it, and an empty string is not one of the three it knows - a bucket that states
    // none simply says nothing here.
    if (!priority.isEmpty())
        body["priority"] = priority;

    m_base->post("esm", "create-bucket", body, true,
         [this, name](const QJsonObject &response) {
             emit bucketCreated(name);
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketCreateFailed(message);
         });
}

void EsmClient::purgeBucket(const QString &bucketErn, const bool async, const bool notify) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["prefix"] = "";
    body["async"] = async;
    // Only when silence was asked for. The server reads an absent "notify" as true, so this says
    // nothing about the normal case - the same way the CLI's --no-notify sends it.
    if (!notify)
        body["notify"] = false;

    m_base->post("esm", "purge-bucket", body, true,
         [this, bucketErn, async](const QJsonObject &response) {
             // "objects" comes back only from the background variant, where it is how many the
             // bucket held when the purge was accepted; the synchronous one reports what it
             // actually removed as "count".
             const int objects = async ? response.value("objects").toInt()
                                       : response.value("count").toInt();
             emit bucketPurged(bucketErn, async, objects);
             emit objectsReload(bucketErn);
             // No bucketsReload() on purpose, unlike every other mutation here. The bucket listing
             // is sorted by object count by default, so re-reading it moves the bucket that was
             // just emptied to the bottom of the sort - or off the page - while the operator is
             // still looking at the row they started the purge from. The page applies the purge to
             // that row instead; see EsmBucketsPage's emptyBucketLocally().
         },
         [this](const QString &message) {
             emit bucketsFailed(message);
         });
}

namespace {
// One "rules" entry, in both directions. The server replaces a bucket's rules wholesale, so a
// client that edits one of them sends all of them back - which is why these two live together.
QVariantMap lifecycleRuleToMap(const QJsonObject &rule) {
    QVariantMap entry;
    entry["id"] = rule.value("id").toString();
    // Empty means the whole bucket. Where several rules match a key the longest prefix wins, so a
    // general rule and a stricter one carved out of it for a folder can sit side by side.
    entry["prefix"] = rule.value("prefix").toString();
    entry["archiveAfterDays"] = rule.value("archiveAfterDays").toInteger();
    entry["restoreDays"] = rule.value("restoreDays").toInteger();
    // Absent reads as enabled, the same way the server reads it.
    entry["enabled"] = !rule.contains("enabled") || rule.value("enabled").toBool();
    return entry;
}

QJsonArray lifecycleRulesToJson(const QVariantList &rules) {
    QJsonArray out;
    for (const auto &value: rules) {
        const QVariantMap rule = value.toMap();
        QJsonObject entry;
        entry["id"] = rule.value("id").toString();
        entry["prefix"] = rule.value("prefix").toString();
        entry["archiveAfterDays"] = static_cast<qint64>(rule.value("archiveAfterDays").toLongLong());
        entry["restoreDays"] = static_cast<qint64>(rule.value("restoreDays").toLongLong());
        entry["enabled"] = rule.value("enabled", true).toBool();
        out.append(entry);
    }
    return out;
}

QVariantList lifecycleRulesFromResponse(const QJsonObject &response) {
    QVariantList rules;
    for (const QJsonArray array = response.value("rules").toArray(); const auto &value: array) {
        rules << lifecycleRuleToMap(value.toObject());
    }
    return rules;
}
}// namespace

void EsmClient::setObjectArchived(const QString &objectErn, const bool archived, const int days) {
    QJsonObject body;
    // By ERN alone: the server takes either that or bucketErn plus key, and the ERN is what every
    // listing already carries.
    body["ern"] = objectErn;
    // Only when overriding. Zero means "the grace period the covering rule states", which is the
    // right answer whenever a rule covers the key - and the installation's default when none does.
    if (!archived && days > 0) body["days"] = days;

    m_base->post("esm", archived ? "archive-object" : "restore-object", body, true,
         [this, objectErn](const QJsonObject &response) {
             // Both calls answer with the object's lifecycle as it now stands, which is also what
             // makes them idempotent: asking for a state an object is already in is answered, not
             // refused, and this reports that state either way.
             emit objectLifecycleChanged(objectErn, response.value("lifecycleState").toString(),
                                         response.value("restoredUntil").toString());
         },
         [this](const QString &message) {
             emit objectLifecycleFailed(message);
         });
}

void EsmClient::fetchBucketLifecycle(const QString &bucketErn) {
    QJsonObject body;
    body["ern"] = bucketErn;

    m_base->post("esm", "get-bucket-lifecycle", body, true,
         [this, bucketErn](const QJsonObject &response) {
             emit bucketLifecycleLoaded(bucketErn, lifecycleRulesFromResponse(response));
         },
         [this, bucketErn](const QString &message) {
             emit bucketLifecycleFailed(bucketErn, message);
         });
}

void EsmClient::setBucketLifecycle(const QString &bucketErn, const QVariantList &rules) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["rules"] = lifecycleRulesToJson(rules);

    // "delete-bucket-lifecycle" rather than an empty list, because the two are different requests
    // to the server even though they leave the same bucket behind: set with no rules is refused
    // as a missing argument, which is the right answer to a caller that forgot them.
    const bool clearing = rules.isEmpty();
    m_base->post("esm", clearing ? "delete-bucket-lifecycle" : "set-bucket-lifecycle",
         clearing ? QJsonObject{{"ern", bucketErn}} : body, true,
         [this, bucketErn](const QJsonObject &response) {
             // What the server stored, not what was sent: the rules come back normalised, and
             // reading them back is what keeps the page honest about what is actually in force.
             emit bucketLifecycleChanged(bucketErn, lifecycleRulesFromResponse(response));
         },
         [this, bucketErn](const QString &message) {
             emit bucketLifecycleFailed(bucketErn, message);
         });
}

void EsmClient::setBucketStopped(const QString &bucketErn, const bool stopped) {
    QJsonObject body;
    body["ern"] = bucketErn;

    m_base->post("esm", stopped ? "stop-bucket" : "start-bucket", body, true,
         [this, bucketErn, stopped](const QJsonObject &response) {
             // What the server recorded rather than what was asked for, as the queue calls do -
             // they agree today, and reading it back is what keeps that from being an assumption.
             // The count is the point of the answer: how many events are being held now, or how
             // many were just let go.
             emit bucketStoppedChanged(bucketErn, response.value("stopped").toBool(),
                                       stopped ? response.value("held").toInt()
                                               : response.value("released").toInt());
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketStoppedFailed(message);
         });
}

void EsmClient::touchObjects(const QString &bucketErn, const QString &prefix, const bool async) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["prefix"] = prefix;
    body["async"] = async;

    m_base->post("esm", "touch-object", body, true,
         [this, bucketErn, prefix, async](const QJsonObject &response) {
             // The same field for both variants, unlike purge-bucket: the synchronous one reports
             // what it announced, the background one how many there were when it was accepted.
             emit objectsTouched(bucketErn, prefix, async, response.value("objects").toInt());
             // No reload on purpose. A touch changes nothing a listing shows - not the objects,
             // not their timestamps, not the bucket's counts - so re-reading would only make the
             // table flicker for no reason.
         },
         [this](const QString &message) {
             emit bucketsFailed(message);
         });
}

void EsmClient::renameBucket(const QString &bucketErn, const QString &newName) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["newName"] = newName;

    m_base->post("esm", "rename-bucket", body, true,
         [this](const QJsonObject &response) {
             emit bucketRenamed(response.value("name").toString(), response.value("ern").toString(),
                                response.value("objects").toInt(), response.value("subscriptions").toInt());
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketRenameFailed(message);
         });
}

void EsmClient::deleteBucket(const QString &bucketErn) {
    QJsonObject body;
    body["ern"] = bucketErn;

    m_base->post("esm", "delete-bucket", body, true,
         [this](const QJsonObject &response) {
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketsFailed(message);
         });
}

void EsmClient::setBucketVersioning(const QString &bucketErn, const bool enabled) {
    QJsonObject body;
    body["ern"] = bucketErn;
    // Always sent: the server requires it rather than defaulting, since either answer is a change
    // somebody may not have meant.
    body["enabled"] = enabled;

    m_base->post("esm", "set-bucket-versioning", body, true,
         [this, bucketErn](const QJsonObject &response) {
             // What the server stored rather than what was asked for, as the other bucket calls do.
             emit bucketVersioningChanged(bucketErn, response.value("versioning").toBool(),
                                          static_cast<int>(response.value("maxVersions").toInteger()));
             // No bucketsReload(), as with the priority: nothing a listing shows has changed.
         },
         [this](const QString &message) {
             emit bucketVersioningFailed(message);
         });
}

void EsmClient::setBucketMaxVersions(const QString &bucketErn, const int maxVersions) {
    QJsonObject body;
    body["ern"] = bucketErn;
    // Only the limit. Leaving "enabled" out is what the server reads as "leave versioning as it
    // is", so changing how many versions are kept never turns versioning on or off with it.
    body["maxVersions"] = maxVersions;

    m_base->post("esm", "set-bucket-versioning", body, true,
         [this, bucketErn](const QJsonObject &response) {
             emit bucketVersioningChanged(bucketErn, response.value("versioning").toBool(),
                                          static_cast<int>(response.value("maxVersions").toInteger()));
         },
         [this](const QString &message) {
             emit bucketVersioningFailed(message);
         });
}

void EsmClient::setBucketPriority(const QString &bucketErn, const QString &priority) {
    QJsonObject body;
    body["ern"] = bucketErn;
    // Sent even when empty, which is what clears it: an absent priority would be read as "no
    // change" and there would be no way back to a bucket that states nothing.
    body["priority"] = priority;

    m_base->post("esm", "set-bucket-priority", body, true,
         [this, bucketErn](const QJsonObject &response) {
             // What the server stored rather than what was asked for: it uppercases, so a bucket
             // set to "high" reads back "HIGH" and matches what a queue or a message would say.
             emit bucketPriorityChanged(bucketErn, response.value("name").toString(),
                                        response.value("priority").toString());
             // No bucketsReload(): the priority is the only thing this changed and the page it was
             // changed from writes it into the row, so a re-read would re-sort the listing under
             // whoever is reading it for nothing. Same reasoning as purgeBucket().
         },
         [this](const QString &message) {
             emit bucketPriorityFailed(message);
         });
}

void EsmClient::addBucketTag(const QString &bucketErn, const QString &key, const QString &value) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["key"] = key;
    body["value"] = value;

    m_base->post("esm", "add-bucket-tag", body, true,
         [this, bucketErn, key, value](const QJsonObject &response) {
             emit bucketTagAdded(bucketErn, key, value);
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketTagAddFailed(message);
         });
}

void EsmClient::deleteBucketTag(const QString &bucketErn, const QString &key) {
    QJsonObject body;
    body["ern"] = bucketErn;
    body["key"] = key;

    m_base->post("esm", "delete-bucket-tag", body, true,
         [this, bucketErn, key](const QJsonObject &response) {
             emit bucketTagDeleted(bucketErn, key);
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketTagDeleteFailed(message);
         });
}

void EsmClient::enableBucketEncryption(const QString &bucketErn, const QString &keyId) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["keyId"] = keyId;

    m_base->post("esm", "enable-encryption", body, true,
         [this, bucketErn](const QJsonObject &response) {
             emit bucketEncryptionEnabled(bucketErn, response.value("keyErn").toString(), response.value("keyId").toString(),
                                          response.value("algorithm").toString(), response.value("keyCreated").toBool(),
                                          response.value("existingObjects").toInt());
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketEncryptionFailed(message);
         });
}

void EsmClient::disableBucketEncryption(const QString &bucketErn) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;

    m_base->post("esm", "disable-encryption", body, true,
         [this, bucketErn](const QJsonObject &response) {
             emit bucketEncryptionDisabled(bucketErn, response.value("previousKeyErn").toString(),
                                           response.value("previousKeyId").toString(),
                                           response.value("encryptedObjects").toInt());
             emit bucketsReload();
         },
         [this](const QString &message) {
             emit bucketEncryptionFailed(message);
         });
}

void EsmClient::fetchObjects(const QString &bucketErn, const QString &prefix, const int pageIndex, const int pageSize, const QString &sortColumn, const QString &sortDirection, const bool includeDirectories) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["prefix"] = prefix;
    body["pageSize"] = pageSize;
    body["pageIndex"] = pageIndex;
    body["sortColumn"] = sortColumn;
    body["sortDirection"] = sortDirection;
    body["includeDirectories"] = includeDirectories;

    m_base->post("esm", "list-objects", body, true,
         [this, bucketErn](const QJsonObject &response) {
             QVariantList objects;
             for (const QJsonArray array = response.value("objects").toArray(); const auto &value : array) {
                 const QJsonObject object = value.toObject();
                 QVariantMap entry;
                 const QString key = object.value("key").toString();
                 entry["key"] = key;
                 // Derived, not sent: the wire format has no directory flag, the trailing "/" in
                 // the key IS the flag (Entity::ESM::IsDirectoryKey server-side).
                 entry["isDirectory"] = key.endsWith(QLatin1Char('/'));
                 entry["ern"] = object.value("ern").toString();
                 entry["bucketErn"] = object.value("bucketErn").toString();
                 entry["size"] = object.value("size").toInteger();
                 entry["status"] = object.value("status").toString();
                 // "STANDARD" or "ARCHIVED" - see Entity::ESM::LifecycleState. Absent reads as
                 // STANDARD, which is what every object stored before lifecycle states existed is.
                 entry["lifecycleState"] = object.value("lifecycleState").toString(QStringLiteral("STANDARD"));
                 entry["contentType"] = object.value("contentType").toString();
                 entry["md5Sum"] = object.value("md5Sum").toString();
                 // Set only in a bucket with versioning on, and empty for an object stored there
                 // before versioning was - see Entity::ESM::Object::versionId.
                 entry["versionId"] = object.value("versionId").toString();
                 // {name: {type, value}} - user-defined attributes, typed server-side by
                 // Dto::COM::Variant rather than being plain strings.
                 entry["attributes"] = object.value("attributes").toObject().toVariantMap();
                 entry["created"] = object.value("created").toString();
                 entry["modified"] = object.value("modified").toString();
                 objects << entry;
             }
             emit objectsLoaded(bucketErn, objects, response.value("total").toInt());
         },
         [this, bucketErn](const QString &message) {
             emit objectsFailed(bucketErn, message);
         });
}

void EsmClient::fetchObjectLevel(const QString &bucketErn, const QString &level, const int pageIndex,
                                 const int pageSize, const QString &sortDirection, const bool includeDirectories) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    // The level is the prefix; the delimiter is what turns "everything beneath this" into "what is
    // in this". Only "/" is accepted server-side, which is the separator a key's parent is cut at.
    body["prefix"] = level;
    body["delimiter"] = QStringLiteral("/");
    body["pageSize"] = pageSize;
    body["pageIndex"] = pageIndex;
    // No sortColumn: a level is read from the index on (bucketErn, parent, key), so it comes back
    // in key order and any other column would throw that away. The direction is still the
    // caller's.
    body["sortDirection"] = sortDirection;
    body["includeDirectories"] = includeDirectories;

    m_base->post("esm", "list-objects", body, true,
         [this, bucketErn, level](const QJsonObject &response) {
             QVariantList objects;
             for (const QJsonArray array = response.value("objects").toArray(); const auto &value : array) {
                 const QJsonObject object = value.toObject();
                 QVariantMap entry;
                 const QString key = object.value("key").toString();
                 entry["key"] = key;
                 // Derived, not sent: the wire format has no directory flag, the trailing "/" in
                 // the key IS the flag (Entity::ESM::IsDirectoryKey server-side).
                 entry["isDirectory"] = key.endsWith(QLatin1Char('/'));
                 entry["ern"] = object.value("ern").toString();
                 entry["bucketErn"] = object.value("bucketErn").toString();
                 entry["size"] = object.value("size").toInteger();
                 entry["status"] = object.value("status").toString();
                 // "STANDARD" or "ARCHIVED" - see Entity::ESM::LifecycleState. Absent reads as
                 // STANDARD, which is what every object stored before lifecycle states existed is.
                 entry["lifecycleState"] = object.value("lifecycleState").toString(QStringLiteral("STANDARD"));
                 entry["contentType"] = object.value("contentType").toString();
                 entry["md5Sum"] = object.value("md5Sum").toString();
                 // Set only in a bucket with versioning on, and empty for an object stored there
                 // before versioning was - see Entity::ESM::Object::versionId.
                 entry["versionId"] = object.value("versionId").toString();
                 // {name: {type, value}} - user-defined attributes, typed server-side by
                 // Dto::COM::Variant rather than being plain strings.
                 entry["attributes"] = object.value("attributes").toObject().toVariantMap();
                 entry["created"] = object.value("created").toString();
                 entry["modified"] = object.value("modified").toString();
                 objects << entry;
             }
             QStringList directories;
             for (const QJsonArray array = response.value("commonPrefixes").toArray(); const auto &value: array)
                 directories << value.toString();

             emit objectsLevelLoaded(bucketErn, level, objects, directories, response.value("total").toInt());
         },
         [this, bucketErn](const QString &message) {
             emit objectsFailed(bucketErn, message);
         });
}

void EsmClient::fetchObjectSize(const QString &bucketErn, const QString &key) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["prefix"] = key;
    // Room for the neighbours a prefix drags in - the checksum and signature files written beside
    // an artifact - without reading a page of a bucket to find one object.
    body["pageSize"] = 20;
    body["pageIndex"] = 0;
    body["sortColumn"] = QStringLiteral("key");
    body["sortDirection"] = QStringLiteral("asc");
    // The exact key is wanted, and a directory marker is a zero-byte object whose key ends in "/" -
    // it can never be the one asked for, so there is no reason to ask for them.
    body["includeDirectories"] = false;

    m_base->post("esm", "list-objects", body, true,
         [this, bucketErn, key](const QJsonObject &response) {
             for (const QJsonArray array = response.value("objects").toArray(); const auto &value : array) {
                 const QJsonObject object = value.toObject();
                 if (object.value("key").toString() != key)
                     continue;
                 emit objectSizeLoaded(bucketErn, key, object.value("size").toInteger());
                 return;
             }
             emit objectSizeFailed(bucketErn, key, tr("No object '%1' in this bucket").arg(key));
         },
         [this, bucketErn, key](const QString &message) {
             emit objectSizeFailed(bucketErn, key, message);
         });
}

void EsmClient::deleteObject(const QString &bucketErn, const QString &objectErn) {
    QJsonObject body;
    body["ern"] = objectErn;

    m_base->post("esm", "delete-object", body, true,
         [this, bucketErn](const QJsonObject &response) {
             emit objectsReload(bucketErn);
         },
         [this](const QString &message) {
             emit objectsFailed(QString(), message);
         });
}

void EsmClient::deleteObjectVersion(const QString &bucketErn, const QString &objectErn, const QString &versionId) {
    QJsonObject body;
    body["ern"] = objectErn;
    body["versionId"] = versionId;

    m_base->post("esm", "delete-object", body, true,
         [this, bucketErn, objectErn, versionId](const QJsonObject &response) {
             emit objectVersionDeleted(objectErn, versionId, response.value("currentVersionId").toString());
             emit objectsReload(bucketErn);
         },
         [this, objectErn, versionId](const QString &message) {
             emit objectVersionDeleteFailed(objectErn, versionId, message);
         });
}

void EsmClient::requestObject(const QString &bucketErn, const QString &key, const int maxBytes,
                              const std::function<void(const QByteArray &)> &onBytes) {
    QVariantMap headers;
    headers["x-euclid-bucket-ern"] = bucketErn;
    headers["x-euclid-key"] = key;
    // The server compares the object's size against this and refuses anything at or above it, so
    // the cutoff belongs to whoever is going to render the answer.
    headers["x-euclid-part-size"] = QString::number(maxBytes);

    m_base->postForBytes("esm", "get-object", headers, onBytes,
         [this, bucketErn, key](const QString &message) {
             emit objectContentFailed(bucketErn, key, message);
         });
}

void EsmClient::fetchObjectContent(const QString &bucketErn, const QString &key, const int maxBytes) {
    requestObject(bucketErn, key, maxBytes,
         [this, bucketErn, key](const QByteArray &data) {
             emit objectContentLoaded(bucketErn, key, QString::fromUtf8(data));
         });
}

void EsmClient::fetchObjectContentBase64(const QString &bucketErn, const QString &key, const int maxBytes) {
    requestObject(bucketErn, key, maxBytes,
         [this, bucketErn, key](const QByteArray &data) {
             // Latin-1 because base64 is ASCII by construction: this only widens each character,
             // it does not interpret anything.
             emit objectContentBase64Loaded(bucketErn, key, QString::fromLatin1(data.toBase64()));
         });
}

void EsmClient::downloadObject(const QString &bucketErn, const QString &key, const QUrl &fileUrl,
                               const QString &versionId) {
    const QString path = fileUrl.isLocalFile() ? fileUrl.toLocalFile() : fileUrl.toString();

    // Created and truncated before anything is asked of the server: the parts are appended as they
    // arrive, so whatever the file held before must be gone first - and a path that cannot be
    // written is worth finding out about now rather than one round trip into the download.
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        emit objectDownloadFailed(QStringLiteral("Could not open %1 for writing: %2").arg(path, file.errorString()));
        return;
    }
    file.close();

    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["key"] = key;
    // Left out for the current object: an empty versionId is not "the current one" to every
    // reader, and absent always is.
    if (!versionId.isEmpty())
        body["versionId"] = versionId;

    m_base->post("esm", "create-download", body, true,
         [this, bucketErn, key, path](const QJsonObject &response) {
             const QString downloadId = response.value("downloadId").toString();
             // Through double: an object's size is a JSON number that outgrows an int long before
             // it outgrows what this can download.
             const auto fileSize = static_cast<qint64>(response.value("size").toDouble());
             // An empty object has no parts to ask for - the empty file just created is already
             // all of it - but the download session still has to be closed.
             if (fileSize <= 0) {
                 completeDownload(bucketErn, key, path, downloadId);
                 return;
             }
             downloadNextPart(bucketErn, key, path, downloadId, fileSize, 1, 0);
         },
         [this](const QString &message) {
             emit objectDownloadFailed(message);
         });
}

void EsmClient::downloadNextPart(const QString &bucketErn, const QString &key, const QString &path,
                                 const QString &downloadId, const qint64 fileSize, const long partNumber, const qint64 bytesReceived) {
    QVariantMap headers;
    headers["x-euclid-download-id"] = downloadId;
    headers["x-euclid-part-number"] = QString::number(partNumber);
    headers["x-euclid-part-size"] = QString::number(kMultipartThreshold);

    m_base->postForBytes("esm", "download-part", headers,
         [this, bucketErn, key, path, downloadId, fileSize, partNumber, bytesReceived](const QByteArray &data) {
             // Nothing else would end the recursion if the server kept answering with nothing, and
             // an object that never finishes arriving is a failure however politely it is reported.
             if (data.isEmpty()) {
                 emit objectDownloadFailed(QStringLiteral("Download stopped: part %1 came back empty").arg(partNumber));
                 return;
             }

             QFile file(path);
             if (!file.open(QIODevice::WriteOnly | QIODevice::Append)) {
                 emit objectDownloadFailed(QStringLiteral("Could not write to %1: %2").arg(path, file.errorString()));
                 return;
             }
             file.write(data);
             file.close();

             const qint64 received = bytesReceived + data.size();
             emit downloadProgress(bucketErn, key, received, fileSize);

             if (received >= fileSize) {
                 completeDownload(bucketErn, key, path, downloadId);
                 return;
             }
             downloadNextPart(bucketErn, key, path, downloadId, fileSize, partNumber + 1, received);
         },
         [this](const QString &message) {
             emit objectDownloadFailed(message);
         });
}

void EsmClient::completeDownload(const QString &bucketErn, const QString &key, const QString &path, const QString &downloadId) {
    QJsonObject body;
    body["downloadId"] = downloadId;

    // complete-download only drops the server's scratch directory for the session. The object is
    // already on disk by now, so failing to close the session is not a failed download - reporting
    // it as one would send the user looking for a file that is sitting right where they asked.
    m_base->post("esm", "complete-download", body, true,
         [this, bucketErn, key, path](const QJsonObject &response) {
             emit objectDownloaded(bucketErn, key, path);
         },
         [this, bucketErn, key, path](const QString &message) {
             emit objectDownloaded(bucketErn, key, path);
         });
}

void EsmClient::renameObject(const QString &bucketErn, const QString &key, const QString &newKey) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["key"] = key;
    body["newKey"] = newKey;

    m_base->post("esm", "rename-object", body, true,
         [this, bucketErn, newKey](const QJsonObject &response) {
             emit objectRenamed(bucketErn, newKey);
             emit objectsReload(bucketErn);
         },
         [this](const QString &message) {
             emit objectTransferFailed(message);
         });
}

void EsmClient::copyObject(const QString &sourceBucketErn, const QString &sourceKey,
                           const QString &targetBucketErn, const QString &targetKey) {
    QJsonObject body;
    body["sourceBucketErn"] = sourceBucketErn;
    body["sourceKey"] = sourceKey;
    body["targetBucketErn"] = targetBucketErn;
    body["targetKey"] = targetKey;

    m_base->post("esm", "copy-object", body, true,
         [this, sourceBucketErn, targetBucketErn, targetKey](const QJsonObject &response) {
             emit objectCopied(targetBucketErn, targetKey);
             // The target listing gained an object; the source is what the user is most likely
             // looking at, so reload it too when the copy crossed buckets.
             emit objectsReload(targetBucketErn);
             if (sourceBucketErn != targetBucketErn)
                 emit objectsReload(sourceBucketErn);
         },
         [this](const QString &message) {
             emit objectTransferFailed(message);
         });
}

void EsmClient::moveObject(const QString &sourceBucketErn, const QString &sourceKey,
                           const QString &targetBucketErn, const QString &targetKey) {
    QJsonObject body;
    body["sourceBucketErn"] = sourceBucketErn;
    body["sourceKey"] = sourceKey;
    body["targetBucketErn"] = targetBucketErn;
    body["targetKey"] = targetKey;

    m_base->post("esm", "move-object", body, true,
         [this, sourceBucketErn, targetBucketErn, targetKey](const QJsonObject &response) {
             emit objectMoved(targetBucketErn, targetKey);
             // Unlike a copy, both listings always changed: the object left one and arrived in the
             // other, so the source is reloaded even when it is the same bucket.
             emit objectsReload(targetBucketErn);
             if (sourceBucketErn != targetBucketErn)
                 emit objectsReload(sourceBucketErn);
         },
         [this](const QString &message) {
             emit objectTransferFailed(message);
         });
}

namespace {
// {"type": ..., "value": ...} - the JSON shape Dto::COM::Variant reads. The value has to carry the
// JSON type its "type" field names: a "long" holding a string makes the server throw rather than
// answer, so callers validate before getting here.
QJsonObject variantValue(const QString &type, const QVariant &value) {
    QJsonValue encoded;
    if (type == QLatin1String("int") || type == QLatin1String("long"))
        encoded = QJsonValue(value.toLongLong());
    else if (type == QLatin1String("double") || type == QLatin1String("float"))
        encoded = QJsonValue(value.toDouble());
    else if (type == QLatin1String("bool"))
        encoded = QJsonValue(value.toBool());
    else
        encoded = QJsonValue(value.toString());
    return QJsonObject{{"type", type}, {"value", encoded}};
}

// The "x-euclid-system-attributes" header carrying an object's priority, or empty when there is
// none to carry - an upload that says nothing leaves the bucket's own setting to stand, and an
// empty attribute would be a statement rather than the absence of one.
//
// The same {"type", "value"} Variant shape the user's attributes use, since the server reads both
// headers through one parser. "priority" is the name EQS resolves against - see kPriorityAttribute.
QString priorityAttributeHeader(const QString &priority) {
    if (priority.isEmpty())
        return {};
    const QJsonObject attributes{{"priority", variantValue(QStringLiteral("string"), priority)}};
    return QString::fromUtf8(QJsonDocument(attributes).toJson(QJsonDocument::Compact));
}
}

void EsmClient::fetchObjectAttributes(const QString &objectErn) {
    QJsonObject body;
    body["ern"] = objectErn;

    m_base->post("esm", "list-object-attributes", body, true,
         [this, objectErn](const QJsonObject &response) {
             emit objectAttributesLoaded(objectErn, response.value("attributes").toObject().toVariantMap());
         },
         [this](const QString &message) {
             emit objectAttributesFailed(message);
         });
}

void EsmClient::fetchObjectVersions(const QString &bucketErn, const QString &key) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["key"] = key;

    m_base->post("esm", "list-object-versions", body, true,
         [this, bucketErn, key](const QJsonObject &response) {
             QVariantList versions;
             for (const QJsonArray array = response.value("versions").toArray(); const auto &value : array) {
                 const QJsonObject version = value.toObject();
                 QVariantMap entry;
                 entry["versionId"] = version.value("versionId").toString();
                 entry["latest"] = version.value("latest").toBool();
                 entry["size"] = version.value("size").toInteger();
                 entry["md5Sum"] = version.value("md5Sum").toString();
                 entry["contentType"] = version.value("contentType").toString();
                 entry["status"] = version.value("status").toString();
                 entry["lifecycleState"] = version.value("lifecycleState").toString(QStringLiteral("STANDARD"));
                 entry["owner"] = version.value("owner").toString();
                 entry["modified"] = version.value("modified").toString();
                 versions << entry;
             }
             emit objectVersionsLoaded(bucketErn, key, versions, response.value("versioning").toBool(),
                                       response.value("maxVersions").toInt());
         },
         [this, bucketErn, key](const QString &message) {
             emit objectVersionsFailed(bucketErn, key, message);
         });
}

void EsmClient::addObjectAttribute(const QString &objectErn, const QString &name, const QString &type, const QVariant &value) {
    QJsonObject body;
    body["ern"] = objectErn;
    body["name"] = name;
    body["value"] = variantValue(type, value);

    m_base->post("esm", "add-object-attribute", body, true,
         [this, objectErn, name](const QJsonObject &response) {
             emit objectAttributeChanged(objectErn, name);
         },
         [this](const QString &message) {
             emit objectAttributesFailed(message);
         });
}

void EsmClient::setObjectAttribute(const QString &objectErn, const QString &name, const QString &type, const QVariant &value) {
    QJsonObject body;
    body["ern"] = objectErn;
    body["name"] = name;
    body["value"] = variantValue(type, value);

    m_base->post("esm", "set-object-attribute", body, true,
         [this, objectErn, name](const QJsonObject &response) {
             emit objectAttributeChanged(objectErn, name);
         },
         [this](const QString &message) {
             emit objectAttributesFailed(message);
         });
}

void EsmClient::deleteObjectAttribute(const QString &objectErn, const QString &name) {
    QJsonObject body;
    body["ern"] = objectErn;
    body["name"] = name;

    m_base->post("esm", "delete-object-attribute", body, true,
         [this, objectErn, name](const QJsonObject &response) {
             emit objectAttributeChanged(objectErn, name);
         },
         [this](const QString &message) {
             emit objectAttributesFailed(message);
         });
}

void EsmClient::uploadObject(const QString &bucketErn, const QString &key, const QUrl &fileUrl,
                             const QString &priority) {
    const QString path = fileUrl.isLocalFile() ? fileUrl.toLocalFile() : fileUrl.toString();
    const qint64 fileSize = QFileInfo(path).size();

    if (fileSize < kMultipartThreshold) {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) {
            emit objectUploadFailed("Could not open file: " + path);
            return;
        }
        uploadSinglePart(bucketErn, key, file.readAll(), priority);
        return;
    }

    beginMultipartUpload(bucketErn, key, path, fileSize, priority);
}

void EsmClient::saveObjectContent(const QString &bucketErn, const QString &key, const QString &text,
                                  const QVariantMap &attributes) {
    QVariantMap headers;
    headers["x-euclid-bucket-ern"] = bucketErn;
    headers["x-euclid-key"] = key;

    // Sent back with the content, because "put-object" writes a whole object rather than patching
    // one: an upload that names no attributes stores none, so leaving these out would silently
    // delete every attribute the object had.
    //
    // Re-encoded through variantValue() rather than passed on as they arrived: an attribute's
    // value comes back from the server as a QVariant that has been through JSON once already, and
    // the server refuses a value whose JSON type does not match the "type" beside it.
    if (!attributes.isEmpty()) {
        QJsonObject encoded;
        for (auto it = attributes.constBegin(); it != attributes.constEnd(); ++it) {
            const QVariantMap attribute = it.value().toMap();
            encoded[it.key()] = variantValue(attribute.value("type").toString(), attribute.value("value"));
        }
        headers["x-euclid-attributes"] = QString::fromUtf8(QJsonDocument(encoded).toJson(QJsonDocument::Compact));
    }

    // Straight to "put-object" rather than through uploadSinglePart(): this needs signals of its
    // own so a details page can match the answer to the object it is showing, and an edited text
    // document is nowhere near the multipart threshold anyway.
    m_base->postRaw("esm", "put-object", headers, text.toUtf8(),
         [this, bucketErn, key](const QJsonObject &response) {
             emit objectContentSaved(bucketErn, key, response.toVariantMap());
             emit objectsReload(bucketErn);
         },
         [this, bucketErn, key](const QString &message) {
             emit objectContentSaveFailed(bucketErn, key, message);
         });
}

void EsmClient::uploadSinglePart(const QString &bucketErn, const QString &key, const QByteArray &data,
                                 const QString &priority) {
    QVariantMap headers;
    headers["x-euclid-bucket-ern"] = bucketErn;
    headers["x-euclid-key"] = key;
    const QString systemAttributes = priorityAttributeHeader(priority);
    if (!systemAttributes.isEmpty())
        headers["x-euclid-system-attributes"] = systemAttributes;

    m_base->postRaw("esm", "put-object", headers, data,
         [this, bucketErn, key](const QJsonObject &response) {
             emit objectUploaded(bucketErn, key);
             emit objectsReload(bucketErn);
         },
         [this](const QString &message) {
             emit objectUploadFailed(message);
         });
}

void EsmClient::beginMultipartUpload(const QString &bucketErn, const QString &key, const QString &path,
                                     const qint64 fileSize, const QString &priority) {
    QJsonObject body;
    body["bucketErn"] = bucketErn;
    body["key"] = key;

    m_base->post("esm", "create-upload", body, true,
         [this, bucketErn, key, path, fileSize, priority](const QJsonObject &response) {
             uploadNextPart(bucketErn, key, path, fileSize, response.value("uploadId").toString(), 1, 0, priority);
         },
         [this](const QString &message) {
             emit objectUploadFailed(message);
         });
}

void EsmClient::uploadNextPart(const QString &bucketErn, const QString &key, const QString &path, const qint64 fileSize,
                                const QString &uploadId, const long partNumber, const qint64 bytesSent,
                                const QString &priority) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || !file.seek(bytesSent)) {
        emit objectUploadFailed("Could not read file to upload part " + QString::number(partNumber));
        return;
    }
    const QByteArray chunk = file.read(kMultipartThreshold);
    file.close();

    if (chunk.isEmpty()) {
        completeMultipartUpload(bucketErn, key, uploadId, priority);
        return;
    }

    QVariantMap headers;
    headers["x-euclid-upload-id"] = uploadId;
    headers["x-euclid-part-number"] = QString::number(partNumber);

    const qint64 newBytesSent = bytesSent + chunk.size();
    m_base->postRaw("esm", "upload-part", headers, chunk,
         [this, bucketErn, key, path, fileSize, uploadId, partNumber, newBytesSent, priority](const QJsonObject &response) {
             emit uploadProgress(bucketErn, key, newBytesSent, fileSize);
             uploadNextPart(bucketErn, key, path, fileSize, uploadId, partNumber + 1, newBytesSent, priority);
         },
         [this](const QString &message) {
             emit objectUploadFailed(message);
         });
}

void EsmClient::completeMultipartUpload(const QString &bucketErn, const QString &key, const QString &uploadId,
                                        const QString &priority) {
    QJsonObject body;
    body["uploadId"] = uploadId;

    // On the completion rather than on the parts: a part is bytes, and there is no object to say
    // anything about until they have been assembled here.
    QVariantMap headers;
    const QString systemAttributes = priorityAttributeHeader(priority);
    if (!systemAttributes.isEmpty())
        headers["x-euclid-system-attributes"] = systemAttributes;

    // complete-upload returns as soon as every part is in, but assembly/hashing/content-type
    // detection for a large file runs afterwards in a detached thread server-side (see
    // EsmServer::handleCompleteUpload) - the object can still be at status UPLOADED with no size/
    // content type in the reload right below. The page's own auto-refresh timer (AppSettings.
    // autoRefreshSeconds) picks up the COMPLETED row on its next tick, so there's no need to chase
    // it with extra delayed reloads here.
    m_base->post("esm", "complete-upload", body, true,
         [this, bucketErn, key](const QJsonObject &response) {
             emit objectUploaded(bucketErn, key);
             emit objectsReload(bucketErn);
         },
         [this](const QString &message) {
             emit objectUploadFailed(message);
         },
         0, headers);
}
