#include "EnsClient.h"
#include "EuclidBaseClient.h"
#include "VariantAttributes.h"

#include <QJsonArray>
#include <QJsonObject>

namespace {

    QVariantMap subscriptionToMap(const QJsonObject &subscription) {
        QVariantMap entry;
        entry["ern"] = subscription.value("ern").toString();
        entry["sourceErn"] = subscription.value("sourceErn").toString();
        entry["type"] = subscription.value("type").toString();
        entry["targetErn"] = subscription.value("targetErn").toString();
        // A server older than the status sends none, and delivers to every subscription.
        entry["status"] = subscription.value("status").toString() == QLatin1String("INACTIVE")
                              ? QStringLiteral("INACTIVE") : QStringLiteral("ACTIVE");
        entry["filter"] = subscription.value("filter").toObject().toVariantMap();
        entry["created"] = subscription.value("created").toString();
        entry["modified"] = subscription.value("modified").toString();
        return entry;
    }

}// namespace

EnsClient::EnsClient(EuclidBaseClient *baseClient, QObject *parent) : QObject(parent), m_base(baseClient) {}

void EnsClient::fetchTopics(const QString &prefix, const int pageIndex, const int pageSize, const QString &sortColumn, const QString &sortDirection, const QString &matchType) {
    QJsonObject body;
    body["prefix"] = prefix;
    EuclidBaseClient::addMatchType(body, matchType);
    body["pageSize"] = pageSize;
    body["pageIndex"] = pageIndex;
    body["sortColumn"] = sortColumn;
    body["sortDirection"] = sortDirection;

    m_base->post("ens", "list-topics", body, true,
         [this](const QJsonObject &response) {
             QVariantList topics;
             for (const QJsonArray array = response.value("topics").toArray(); const auto &value : array) {
                 const QJsonObject topic = value.toObject();
                 QVariantMap entry;
                 entry["name"] = topic.value("name").toString();
                 entry["ern"] = topic.value("ern").toString();
                 entry["owner"] = topic.value("owner").toString();
                 // 64-bit like the EQS and ESM totals: toInt() answers 0 rather than a truncated
                 // number once a byte count or a message count passes 2^31.
                 entry["size"] = topic.value("size").toInteger();
                 entry["messages"] = topic.value("messages").toInteger();
                 // Totals since the topic was created or last purged, not current counts: unlike
                 // "messages" these do not fall when retention removes what it held, which is what
                 // makes them worth a column of their own. A purge resets them to zero.
                 entry["send"] = topic.value("send").toInteger();
                 entry["resend"] = topic.value("resend").toInteger();
                 entry["maxMessageLength"] = topic.value("maxMessageLength").toInteger();
                 // How long a published message is kept, in seconds. Two values are not durations:
                 // 0 means the topic follows euclid.modules.ens.retention-period rather than
                 // carrying a period of its own, and -1 means it keeps everything forever.
                 entry["retentionPeriod"] = topic.value("retentionPeriod").toInteger();
                 // Whether a message is deleted once every subscription has it, rather than kept for
                 // the retention period. Absent from a server older than the setting, which reads as
                 // false - and false is what every topic on such a server does.
                 entry["deleteAfterDelivery"] = topic.value("deleteAfterDelivery").toBool();
                 // "RUNNING" or "STOPPED". A stopped topic is invisible in every other field - it
                 // goes on accepting publishes and its message count goes on climbing - so this is
                 // the only one that says why the subscriptions have gone quiet.
                 entry["status"] = topic.value("status").toString();
                 entry["tags"] = topic.value("tags").toObject().toVariantMap();
                 entry["created"] = topic.value("created").toString();
                 entry["modified"] = topic.value("modified").toString();
                 topics << entry;
             }
             emit topicsLoaded(topics, response.value("total").toInt());
         },
         [this](const QString &message) {
             emit topicsFailed(message);
         });
}

void EnsClient::createTopic(const QString &name, const int maxMessageLength) {
    QJsonObject body;
    body["name"] = name;
    body["maxMessageLength"] = maxMessageLength;

    m_base->post("ens", "create-topic", body, true,
         [this, name](const QJsonObject &response) {
             emit topicCreated(name);
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicCreateFailed(message);
         });
}

void EnsClient::purgeTopic(const QString &topicErn, const bool async) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["async"] = async;

    m_base->post("ens", "purge-topic", body, true,
         [this, topicErn, async](const QJsonObject &response) {
             emit topicPurged(topicErn, response.value("async").toBool(async),
                              response.value("messages").toInt());
             emit messagesReload(topicErn);
             // No topicsReload() on purpose, unlike every other mutation here. The topic listing is
             // sorted by message count by default, so re-reading it moves the topic that was just
             // emptied to the bottom of the sort - or off the page - while the operator is still
             // looking at the row they started the purge from. The page applies the purge to that
             // row instead; see EnsTopicsPage's emptyTopicLocally(). The same trade EQS's
             // purgeQueue makes.
         },
         [this](const QString &message) {
             emit topicsFailed(message);
         });
}

void EnsClient::stopTopic(const QString &topicErn) {
    QJsonObject body;
    body["ern"] = topicErn;

    m_base->post("ens", "stop-topic", body, true,
         [this, topicErn](const QJsonObject &response) {
             emit topicDeliveryChanged(topicErn, response.value("status").toString(),
                                       response.value("released").toInt());
             // What published from here on is held rather than delivered, which is a message state
             // the messages list shows - so it is worth re-reading even though nothing moved yet.
             emit messagesReload(topicErn);
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicDeliveryFailed(message);
         });
}

void EnsClient::startTopic(const QString &topicErn) {
    QJsonObject body;
    body["ern"] = topicErn;

    // Two minutes rather than the usual fifteen seconds: the server delivers the held backlog
    // inside this request, a page of 500 at a time, and a fortnight of traffic through a fan-out
    // is not something that finishes in fifteen. Timing out here would report a failure for work
    // that is still running and will finish - and a start that was interrupted has delivered a
    // prefix of the backlog, so running it again picks up where it stopped rather than resending.
    m_base->post("ens", "start-topic", body, true,
         [this, topicErn](const QJsonObject &response) {
             emit topicDeliveryChanged(topicErn, response.value("status").toString(),
                                       response.value("released").toInt());
             emit messagesReload(topicErn);
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicDeliveryFailed(message);
         },
         120000);
}

void EnsClient::resendMessages(const QString &topicErn, const QString &messageId) {
    QJsonObject body;
    body["ern"] = topicErn;
    // Omitted rather than sent empty: an absent messageId is what asks for the whole topic, and an
    // empty string would be a message id that matches nothing.
    if (!messageId.isEmpty())
        body["messageId"] = messageId;

    // Two minutes rather than the usual fifteen seconds, for the reason startTopic takes them: the
    // server fans the whole topic out inside this request, a page of 500 at a time.
    m_base->post("ens", "resend-messages", body, true,
         [this, topicErn](const QJsonObject &response) {
             emit messagesResent(topicErn, response.value("resent").toInt(), response.value("held").toInt());
             // Nothing about the topic changed - the messages are still in it - but a subscription
             // that is a queue has just been given them, so what is on screen elsewhere has.
             emit messagesReload(topicErn);
         },
         [this](const QString &message) {
             emit messagesResendFailed(message);
         },
         120000);
}

void EnsClient::setTopicRetention(const QString &topicErn, const qint64 retentionPeriod) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["retentionPeriod"] = retentionPeriod;

    m_base->post("ens", "set-topic-retention", body, true,
         [this, topicErn](const QJsonObject &response) {
             // The period the server recorded, read back rather than assumed - it is the value the
             // page then shows, and the two should not be able to disagree.
             emit topicRetentionChanged(topicErn, response.value("retentionPeriod").toInteger());
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicConfigurationFailed(message);
         });
}

void EnsClient::setTopicDeleteAfterDelivery(const QString &topicErn, const bool deleteAfterDelivery) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["deleteAfterDelivery"] = deleteAfterDelivery;

    m_base->post("ens", "set-topic-delete-after-delivery", body, true,
         [this, topicErn](const QJsonObject &response) {
             // Read back from the answer, as the retention is: the page shows what the server
             // recorded rather than what was asked for.
             emit topicDeleteAfterDeliveryChanged(topicErn, response.value("deleteAfterDelivery").toBool());
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicConfigurationFailed(message);
         });
}

void EnsClient::setTopicMaxMessageLength(const QString &topicErn, const qint64 maxMessageLength) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["maxMessageLength"] = maxMessageLength;

    m_base->post("ens", "set-topic-max-message-length", body, true,
         [this, topicErn](const QJsonObject &response) {
             emit topicMaxMessageLengthChanged(topicErn, response.value("maxMessageLength").toInteger());
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicConfigurationFailed(message);
         });
}

void EnsClient::deleteTopic(const QString &topicErn) {
    QJsonObject body;
    body["ern"] = topicErn;

    m_base->post("ens", "delete-topic", body, true,
         [this](const QJsonObject &response) {
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicsFailed(message);
         });
}

void EnsClient::addTopicTag(const QString &topicErn, const QString &key, const QString &value) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["key"] = key;
    body["value"] = value;

    m_base->post("ens", "add-topic-tag", body, true,
         [this, topicErn, key, value](const QJsonObject &response) {
             emit topicTagAdded(topicErn, key, value);
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicTagAddFailed(message);
         });
}

void EnsClient::deleteTopicTag(const QString &topicErn, const QString &key) {
    QJsonObject body;
    body["ern"] = topicErn;
    body["key"] = key;

    m_base->post("ens", "delete-topic-tag", body, true,
         [this, topicErn, key](const QJsonObject &response) {
             emit topicTagDeleted(topicErn, key);
             emit topicsReload();
         },
         [this](const QString &message) {
             emit topicTagDeleteFailed(message);
         });
}

void EnsClient::fetchMessages(const QString &topicErn, const int pageIndex, const int pageSize, const QString &sortColumn, const QString &sortDirection) {
    QJsonObject body;
    body["topicErn"] = topicErn;
    body["pageSize"] = pageSize;
    body["pageIndex"] = pageIndex;
    body["sortColumn"] = sortColumn;
    body["sortDirection"] = sortDirection;

    m_base->post("ens", "list-messages", body, true,
         [this, topicErn](const QJsonObject &response) {
             QVariantList messages;
             for (const QJsonArray array = response.value("messages").toArray(); const auto &value : array) {
                 const QJsonObject message = value.toObject();
                 QVariantMap entry;
                 entry["messageId"] = message.value("messageId").toString();
                 entry["ern"] = message.value("ern").toString();
                 entry["topicErn"] = message.value("topicErn").toString();
                 entry["status"] = message.value("status").toString();
                 entry["body"] = message.value("body").toString();
                 entry["contentType"] = message.value("contentType").toString();
                 // What the publisher attached. Only theirs: ENS stores euclid's own attributes on
                 // the message too - Entity::ENS::Message::systemAttributes - but EnsMapper::toDto
                 // does not copy them and the DTO has no field for them, so "list-messages" never
                 // sends them and there is nothing here to read. The details page says so rather
                 // than showing an empty list that would read as "this message has none".
                 entry["attributes"] = attributesToList(message.value("attributes").toObject());
                 entry["lastReceived"] = message.value("lastReceived").toString();
                 entry["created"] = message.value("created").toString();
                 entry["modified"] = message.value("modified").toString();
                 messages << entry;
             }
             emit messagesLoaded(topicErn, messages, response.value("total").toInt());
         },
         [this, topicErn](const QString &message) {
             emit messagesFailed(topicErn, message);
         });
}

void EnsClient::publishMessage(const QString &topicErn, const QString &body, const QVariantMap &attributes) {
    QJsonObject attrs;
    for (auto it = attributes.constBegin(); it != attributes.constEnd(); ++it) {
        QJsonObject typed;
        typed["type"] = "string";
        typed["value"] = it.value().toString();
        attrs[it.key()] = typed;
    }

    QJsonObject requestBody;
    // The wire field is "ern", not "topicErn", despite the C++ member name on the server's
    // PublishMessageRequest DTO - same quirk as EQS's send-message.
    requestBody["ern"] = topicErn;
    requestBody["body"] = body;
    requestBody["attributes"] = attrs;

    m_base->post("ens", "publish-message", requestBody, true,
         [this, topicErn](const QJsonObject &response) {
             emit messagePublished(topicErn);
             emit messagesReload(topicErn);
         },
         [this](const QString &message) {
             emit messagePublishFailed(message);
         });
}

void EnsClient::fetchSubscriptions(const QString &topicErn) {
    QJsonObject body;
    body["topicErn"] = topicErn;

    m_base->post("ens", "list-subscriptions", body, true,
         [this, topicErn](const QJsonObject &response) {
             QVariantList subscriptions;
             for (const QJsonArray array = response.value("subscriptions").toArray(); const auto &value : array) {
                 subscriptions << subscriptionToMap(value.toObject());
             }
             emit subscriptionsLoaded(topicErn, subscriptions, response.value("total").toInt());
         },
         [this, topicErn](const QString &message) {
             emit subscriptionsFailed(topicErn, message);
         });
}

void EnsClient::subscribe(const QString &topicErn, const QString &type, const QString &targetErn) {
    QJsonObject body;
    body["sourceErn"] = topicErn;
    body["type"] = type;
    body["targetErn"] = targetErn;

    m_base->post("ens", "subscribe", body, true,
         [this, topicErn](const QJsonObject &response) {
             emit subscriptionCreated(topicErn);
         },
         [this](const QString &message) {
             emit subscriptionCreateFailed(message);
         });
}

void EnsClient::unsubscribe(const QString &subscriptionErn) {
    QJsonObject body;
    body["ern"] = subscriptionErn;

    m_base->post("ens", "unsubscribe", body, true,
         [this, subscriptionErn](const QJsonObject &) {
             emit subscriptionDeleted(subscriptionErn);
         },
         [this, subscriptionErn](const QString &message) {
             emit subscriptionDeleteFailed(subscriptionErn, message);
         });
}

void EnsClient::setSubscriptionStatus(const QString &subscriptionErn, const QString &status) {
    QJsonObject body;
    body["ern"] = subscriptionErn;
    body["status"] = status;

    m_base->post("ens", "set-subscription-status", body, true,
         [this, subscriptionErn](const QJsonObject &response) {
             emit subscriptionStatusChanged(subscriptionErn, subscriptionToMap(response));
         },
         [this, subscriptionErn](const QString &message) {
             emit subscriptionStatusFailed(subscriptionErn, message);
         });
}

void EnsClient::setSubscriptionFilter(const QString &subscriptionErn, const QVariantMap &filter) {
    QJsonObject body;
    body["ern"] = subscriptionErn;
    body["filter"] = QJsonObject::fromVariantMap(filter);

    m_base->post("ens", "set-subscription-filter", body, true,
         [this, subscriptionErn](const QJsonObject &response) {
             emit subscriptionFilterChanged(subscriptionErn, subscriptionToMap(response));
         },
         [this, subscriptionErn](const QString &message) {
             emit subscriptionFilterFailed(subscriptionErn, message);
         });
}
