#pragma once

#include <QObject>
#include <QString>
#include <QVariantList>
#include <functional>

class EuclidBaseClient;

// EMO (monitoring) calls: queries metrics recorded by other modules, e.g. per-module CPU usage.
class EmoClient : public QObject {
    Q_OBJECT

public:
    explicit EmoClient(EuclidBaseClient *baseClient, QObject *parent = nullptr);

    // Fetches the most recent "euclid-cpu-usage" reading for the given module (e.g. "eqs").
    Q_INVOKABLE void fetchCpuUsage(const QString &moduleName);

    // Fetches the most recent "euclid-memory-usage-percent" reading for the given module.
    Q_INVOKABLE void fetchMemoryUsage(const QString &moduleName);

    Q_INVOKABLE void fetchAverage(const QString &metricName);

    // The most recent sample of a metric for every label it carries, in one request rather than one
    // per label. For a metric labelled by instance - "application-utilisation" and
    // "application-backlog" are - that is "what is each instance saying right now", which is a
    // question with as many answers as there are instances and no action of its own to ask it.
    //
    // The server answers newest-first, so the first row seen for a label is its latest; `limit`
    // bounds how far back that search goes, and a limit too small for the number of labels simply
    // leaves the quiet ones out.
    Q_INVOKABLE void fetchLatestByLabel(const QString &metricName, int limit = 500);
    // The same for a metric with more than one label, where the newest sample of each *combination*
    // is what is wanted. fetchLatestByLabel() goes by the one label the server flattens out, which is
    // the first in alphabetical order: for a worker's load, labelled account, host and namespace,
    // that is the account - and every worker of it would be folded into one.
    Q_INVOKABLE void fetchLatestBySeries(const QString &metricName, int limit = 500);

    // Fetches up to `limit` historical samples for a metric name, oldest first, ready to plot
    // left-to-right. labelName/labelValue optionally filter to one label (e.g. labelName="method",
    // labelValue="GET"); leave both empty for a metric recorded without labels at all. Passing a
    // labelName with an empty labelValue does NOT make sense server-side (the "list" action
    // either filters on both or neither) - always pass both or neither.
    //
    // `resolution` picks which of emo's three storage tiers to read, i.e. how wide one point is:
    //   "RAW"  - one emo flush period (euclid.monitoring.average-period, 5 minutes by default),
    //            kept ~7 days
    //   "HOUR" - hourly buckets rolled up from RAW, kept ~90 days
    //   "DAY"  - daily buckets (UTC-aligned) rolled up from HOUR, kept ~5 years
    // Asking for a span longer than a tier's retention just returns the rows that still exist, so
    // callers should pick the tier that matches the span they want to show.
    Q_INVOKABLE void fetchSeries(const QString &metricName, const QString &labelName, const QString &labelValue,
                                 int limit = 50, const QString &resolution = QStringLiteral("RAW"));

    // Like fetchSeries(), but for a metric whose labels are too many (or too unpredictable) to plot
    // one line each - e.g. "eqs-service-time", labelled with all 22 EQS actions. Fetches every
    // label at once and folds the rows sharing a bucket into a single point, using the same rule
    // emo's own rollups use: a RATE ("...-service-count") is the total over its labels, a GAUGE
    // ("...-service-time") their sample-weighted mean. Result arrives on seriesLoaded() with an
    // empty labelValue.
    //
    // `limit` counts rows, not buckets, and one bucket costs one row *per label* - so it has to be
    // the number of buckets wanted times the number of labels expected. The server cuts
    // newest-first, so a cap that is too low shortens the history rather than corrupting it.
    Q_INVOKABLE void fetchAggregatedSeries(const QString &metricName, int limit = 500,
                                           const QString &resolution = QStringLiteral("RAW"));

    // Where every series an alert rule judges stands now - EMO's "list-alerts", one entry per rule
    // and series. Administrators only, server-side. `state` narrows to one of OK, WARNING,
    // CRITICAL or NO_DATA (empty for all); `activeOnly` drops the series that are OK.
    Q_INVOKABLE void fetchAlerts(const QString &state = QString(), bool activeOnly = false);

    // What a rule has actually done - EMO's "list-alert-history", newest first. Where fetchAlerts()
    // says where every series stands now, this is the record of it changing: one entry per state
    // change, with the figure and the line that decided it.
    //
    // Filtered by rule and by time only. A rule judging several series writes transitions for all
    // of them into one history, and the server offers no way to ask for just one - so a caller that
    // wants a single series has to match the labels itself.
    //
    // Kept for euclid.modules.emo.alert.history-retention days, 90 as shipped, so an old alert can
    // run out of history while the rule that raised it is still there.
    //
    // An empty `ruleId` asks for every rule at once, which is how a count across a whole listing is
    // got in one request rather than one per row. `from` is an ISO 8601 instant and bounds the
    // window; empty leaves it unbounded, which is what a single rule's dialog wants.
    //
    // `limit` cuts newest-first server-side, so a window busier than the limit comes back
    // shortened rather than wrong - a caller counting over it is undercounting and should say so.
    Q_INVOKABLE void fetchAlertHistory(const QString &ruleId, int limit = 200, const QString &from = QString());

    // Every alert rule - EMO's "list-alert-rules". Needed beside fetchAlerts() because a disabled
    // rule has no series in that listing at all, and this is the only place it still shows.
    Q_INVOKABLE void fetchAlertRules();

    // Switches a rule on or off - "update-alert-rule" with only "enabled" set, so nothing else about
    // the rule changes. Disabling retires every series the rule judges server-side (each non-OK one
    // is announced as cleared); enabling starts judging again at the next period.
    Q_INVOKABLE void setAlertRuleEnabled(const QString &ruleId, bool enabled);

    // Changes a rule - "update-alert-rule" with whichever fields `changes` carries (name, labels,
    // statistic, comparison, warning, critical, forPeriods, clearPeriods, noDataAfterPeriods,
    // enabled, description); the rest stay as they are. A threshold set to null removes it.
    // Pointing the rule at another metric or other labels retires the series it judged.
    Q_INVOKABLE void updateAlertRule(const QString &ruleId, const QVariantMap &changes);

    // Creates a rule - "create-alert-rule" with the whole of it (ruleId, name, labels, statistic,
    // comparison, warning and/or critical, forPeriods, clearPeriods, noDataAfterPeriods, enabled,
    // description). Filed under the session's account and namespace.
    Q_INVOKABLE void createAlertRule(const QVariantMap &rule);

    // Every metric with a row in the last 24 hours - EMO's "list-metrics": what a rule can be
    // written on, and the label names it can select on.
    Q_INVOKABLE void fetchMetrics();

signals:
    void cpuUsageLoaded(const QString &moduleName, double percent);
    void cpuUsageFailed(const QString &moduleName, const QString &message);
    void memoryUsageLoaded(const QString &moduleName, double percent);
    void memoryUsageFailed(const QString &moduleName, const QString &message);
    void averageLoaded(const QString &moduleName, double value);
    void averageFailed(const QString &moduleName, const QString &value);
    // Each point is a QVariantMap{"timestamp": ISO8601 string, "value": double}. labelValue
    // echoes back whatever was passed to fetchSeries (empty if none), so callers issuing several
    // fetchSeries() calls for the same metricName under different labels (e.g. one per HTTP
    // method) can tell the responses apart.
    void seriesLoaded(const QString &metricName, const QString &labelValue, const QVariantList &points);
    void seriesFailed(const QString &metricName, const QString &labelValue, const QString &message);
    // {labelValue: {value, timestamp}} - the newest sample per label, and nothing older.
    void latestByLabelLoaded(const QString &metricName, const QVariantMap &latest);
    void latestByLabelFailed(const QString &metricName, const QString &message);
    // {series: {value, maxValue, timestamp, labels}}. The key is made of every label, so it is the
    // same for the same labels whatever the metric; what they say is read from `labels`.
    void latestBySeriesLoaded(const QString &metricName, const QVariantMap &latest);
    void latestBySeriesFailed(const QString &metricName, const QString &message);
    // The server's items as they came: ruleId, name, labels, state, severity, since, value,
    // lastSeen, statistic, comparison, warning, critical, description, namespace.
    void alertsLoaded(const QVariantList &alerts);
    void alertsFailed(const QString &message);

    // Each entry: {ruleId, name, labels, previous, state, severity, value, threshold, statistic,
    // reason, timestamp, accountId, namespace}. The ruleId comes back with them so a dialog can
    // tell its own answer from one belonging to another - these reach every listener.
    void alertHistoryLoaded(const QString &ruleId, const QVariantList &transitions);
    void alertHistoryFailed(const QString &ruleId, const QString &message);
    // ruleId, name, labels, resolution, statistic, comparison, warning, critical, forPeriods,
    // clearPeriods, noDataAfterPeriods, enabled, description, accountId, namespace, created, modified.
    void alertRulesLoaded(const QVariantList &rules);
    void alertRulesFailed(const QString &message);
    void alertRuleEnabledChanged(const QString &ruleId, bool enabled);
    void alertRuleEnabledFailed(const QString &ruleId, const QString &message);
    // The rule as the server stored it, in the shape alertRulesLoaded() gives each one.
    void alertRuleUpdated(const QString &ruleId, const QVariantMap &rule);
    void alertRuleUpdateFailed(const QString &ruleId, const QString &message);
    void alertRuleCreated(const QString &ruleId, const QVariantMap &rule);
    void alertRuleCreateFailed(const QString &ruleId, const QString &message);
    // [{name, type, series, labelNames, lastSeen}], sorted by name.
    void metricsLoaded(const QVariantList &metrics);
    void metricsFailed(const QString &message);

private:
    void fetchLatestMetric(const QString &metricName, const QString &moduleName,
                            const std::function<void(double)> &onValue, const std::function<void(const QString &)> &onError) const;

    void fetchLatestMetric(const QString &metricName, const std::function<void(double)> &onValue, const std::function<void(const QString &)> &onError) const;

    void fetchLatestAvgMetric(const QString &metricName, const std::function<void(double)> &onValue, const std::function<void(const QString &)> &onError) const;

    EuclidBaseClient *m_base;
};
