import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

Item {
    id: root
    property bool loggedIn: false

    // The machine's load, both figures read the same way: emo samples "system-cpu-usage" and
    // "system-memory-usage-percent" from /proc, labelled by host. Not the per-module
    // "euclid-cpu-usage"/"euclid-memory-usage-percent", which answer what one process holds - the
    // memory gauge used to read one of those and showed a module's own 0.02% as the machine's.
    property real cpuPercent: -1
    property real memoryPercent: -1

    // The run queue per CPU: emo divides the kernel's one-minute load average by the machine's
    // core count ("system-load-per-core"), which is the form of the figure that means the same
    // thing on every host - 1 is saturation whatever the hardware, where a raw load of 8 is a
    // third of a 24-core machine and four times a two-core one. Not a percentage and not bounded
    // by 1 either: a machine with work queued behind every core reads well above it, and that is
    // the reading worth seeing, so the number is shown as it is and only the arc stops at full.
    //
    // Beside CPU usage rather than instead of it, because they disagree in the way that matters:
    // a host can sit at 100% CPU with nothing waiting (busy, keeping up) or below it with a long
    // run queue behind slow disks (not keeping up). Neither figure says that on its own.
    property real loadPerCore: -1

    // What a Windows-hosted euclid records instead, and why this gauge reads two metrics rather
    // than one. Windows keeps no 1-, 5- and 15-minute run-queue averages, so emo does not record a
    // "system-load-average" there at all - it reads "\System\Processor Queue Length" through PDH
    // and records "system-processor-queue-per-core" under a deliberately different name, so that
    // nothing reading a load average is handed an instantaneous count averaged over nothing. See
    // EmoServer::collectSystemLoad().
    //
    // The same quantity in the same units - threads waiting per processor - on a different scale:
    // the guidance for Windows is that a sustained two per processor is a CPU bottleneck, where a
    // Linux load average saturates at one.
    property real queuePerCore: -1

    // Which of the two the host euclid runs on has figures for. Exactly one answers: emo records
    // one or the other depending on the platform it was built for, and asking for the absent one
    // comes back "No data available yet" - so neither the page nor the client has to know, or
    // guess, which operating system is at the other end.
    readonly property bool loadIsQueue: root.loadPerCore < 0 && root.queuePerCore >= 0
    readonly property real loadValue: root.loadPerCore >= 0 ? root.loadPerCore : root.queuePerCore
    // Where the arc fills and the colours turn. Not cosmetic: on Windows a reading of 1.2 is a
    // machine with headroom, and drawn against the Linux scale it would be reported as saturated.
    readonly property real loadSaturation: root.loadIsQueue ? 2 : 1
    // Named for what it is on each platform, because the two are not interchangeable enough to
    // share a label - somebody comparing this against a load average they read elsewhere has to be
    // able to tell that the Windows figure is not one.
    readonly property string loadLabel: root.loadIsQueue ? "Queue / CPU" : "Load / core"

    // The module registry: what euclid-mgr is meant to be running, and what actually is.
    property var modules: []
    property string modulesError: ""
    // Distinguishes "not asked yet" from "asked, and the registry is empty" - the second is a
    // real answer and should not read as though it were still loading.
    property bool modulesFetched: false

    // Modules, not everything euclid-mgr runs: transfer servers and application pools live in the
    // same registry but are ETS's and EAP's own, and counting them here would make this figure
    // grow with how much is deployed rather than with how the installation is put together.
    readonly property var coreModules: root.modules.filter(m => m.core)
    // The modules meant to be running - the server's desired state, not "active": a module switched
    // off, one somebody stopped, and EMD where the documents are in MongoDB are all meant to be down,
    // so they count towards neither figure.
    readonly property var wantedModules: root.coreModules.filter(m => m.desiredState === "RUNNING")
    readonly property int enabledModules: root.wantedModules.length
    // Meant to run and with at least one instance up. The two numbers disagree exactly when something
    // euclid-mgr should be running is not running, which is the whole point of showing them.
    readonly property int runningModules: root.wantedModules.filter(m => m.runningInstances > 0).length
    readonly property bool modulesKnown: root.modulesFetched && root.modulesError.length === 0

    // "gateway-service-count" is recorded once per request in the gateway's router, labelled by
    // HTTP method - the closest thing emo exposes to overall traffic across every module. The
    // aggregated fetch folds those labels into one point per bucket (a RATE sums over its labels),
    // which is the total request count this chart wants.
    //
    // DAY resolution, because the bars are days. One bucket costs one row per label, so the cap is
    // buckets * labels: far more than the seven days drawn, since the oldest bucket of a response
    // that hit the cap is dropped server-side as incomplete.
    // What euclid's MongoDB occupies, every collection of it together. One label - the database
    // name - so there is nothing to fold, and it arrives in bytes for SizeFormat to render.
    property real databaseSize: -1
    // How many collections that database holds, and how many documents across them. Both single
    // labelled gauges like the size above, and all three move at emo's bucket cadence.
    property real databaseCollections: -1
    property real databaseObjects: -1
    // The three sizes MongoDB reports separately, and they measure different things: data size is
    // the documents uncompressed, storage size what their collections actually occupy after
    // compression, index size what the indexes add on top. Storage below data is compression
    // working, not an error.
    property real databaseDataSize: -1
    property real databaseIndexSize: -1
    property real databaseStorageSize: -1

    readonly property string trafficMetric: "gateway-service-count"
    readonly property int trafficRowLimit: 96
    property var trafficPoints: []
    property string trafficError: ""

    // The last seven days as bars, oldest first. Built from calendar days rather than from whatever
    // buckets came back: a day with no traffic has no bucket at all, and without the day slots its
    // neighbours would slide over to fill the gap and be labelled as days they are not.
    readonly property var weekBars: {
        const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        // emo's DAY buckets are UTC-aligned, so days are keyed and labelled in UTC - keying in
        // local time would file a bucket under the neighbouring bar for anyone not on UTC.
        const byDay = ({})
        for (const point of root.trafficPoints) {
            const stamp = new Date(point.timestamp)
            if (isNaN(stamp.getTime())) continue
            const key = stamp.toISOString().substring(0, 10)
            byDay[key] = (byDay[key] || 0) + Number(point.value)
        }

        const bars = []
        const now = new Date()
        for (let back = 6; back >= 0; --back) {
            const day = new Date(now.getTime() - back * 86400000)
            bars.push({
                label: names[day.getUTCDay()],
                value: byDay[day.toISOString().substring(0, 10)] || 0,
                today: back === 0
            })
        }
        return bars
    }

    // Bars are drawn as a fraction of the busiest day, so a quiet week still fills the chart.
    readonly property real trafficMax: {
        let max = 0
        for (const bar of root.weekBars) max = Math.max(max, bar.value)
        return max
    }
    readonly property real trafficTotal: {
        let total = 0
        for (const bar of root.weekBars) total += bar.value
        return total
    }

    // ── Recent activity ──────────────────────────────────────────────────────
    // The audit trail, read as the page's activity feed. EAD records one entry per command that
    // changed something and one per command that was refused or failed, which is as close as this
    // installation gets to "what has been happening here".
    //
    // An administrator sees everybody's, because for them the installation itself is the subject;
    // everyone else sees their own, which is what they are in a position to account for. The
    // narrowing is done by naming the user in the request: EAD confines a read to the caller's
    // account on its own, but not to the caller, so asking for nobody in particular asks for the
    // whole account.
    readonly property bool activityForEveryone: euclidClient.isAdmin
    readonly property int activityLimit: 5
    property var activityEvents: []
    property string activityError: ""
    // Distinguishes "not asked yet" from "asked, and the trail is empty", the same way
    // modulesFetched does above.
    property bool activityFetched: false

    function activityInitials(userId) {
        const name = String(userId || "").trim()
        if (name.length === 0) return "??"
        // "jens.vogt", "jens_vogt", "jens-vogt" and "jens vogt" are one name in two parts. An email
        // address is cut down to its local part first - the domain is the same for everybody here,
        // so initials taken from it would be the same for everybody too.
        const parts = name.split("@")[0].split(/[.\-_ ]+/).filter(part => part.length > 0)
        if (parts.length >= 2) return String(parts[0].charAt(0) + parts[1].charAt(0)).toUpperCase()
        return name.substring(0, 2).toUpperCase()
    }

    // The colour carries the outcome, because that is the one thing a feed of commands cannot say
    // in its text without repeating itself: a refusal looks exactly like a command nobody made.
    function activityColor(status) {
        if (status >= 500) return "#ff6b6b"
        if (status >= 400) return "#ffb545"
        return "#4cd97b"
    }

    function activityStatusText(status) {
        if (status >= 200 && status < 300) return ""
        return status === 403 ? "refused (403)" : "failed (" + status + ")"
    }

    // Ages rather than timestamps, which is what a feed is read for - "18m ago" answers "is this
    // still going on", and the exact second does not. Coarsens as it goes back, so an old entry
    // says "3d" rather than "4,317m".
    function activityAge(isoString) {
        const when = new Date(isoString)
        if (isNaN(when.getTime())) return ""
        const seconds = Math.max(0, (Date.now() - when.getTime()) / 1000)
        if (seconds < 60) return "just now"
        const minutes = Math.floor(seconds / 60)
        if (minutes < 60) return minutes + "m ago"
        const hours = Math.floor(minutes / 60)
        if (hours < 24) return hours + "h ago"
        return Math.floor(hours / 24) + "d ago"
    }

    // Set while a refresh the user asked for is outstanding. Everything on this page comes from
    // emo, which answers out of five-minute buckets, and the page re-reads itself every
    // autoRefreshSeconds regardless - so F5 nearly always brings back the numbers already on
    // screen. Without an acknowledgement, that reads as though the key did nothing.
    property bool refreshing: false

    // Answers arrive in a few milliseconds against a local gateway, far too fast to see. The hold
    // keeps the acknowledgement on screen long enough to read; it is not a timeout, and a refresh
    // that fails outright still clears it rather than hanging on "Refreshing".
    Timer {
        id: refreshingHold
        interval: 900
        onTriggered: root.refreshing = false
    }

    function refresh(manual) {
        if (!root.loggedIn)
            return
        if (manual) {
            root.refreshing = true
            refreshingHold.restart()
        }
        emoClient.fetchAverage("system-cpu-usage")
        emoClient.fetchAverage("system-memory-usage-percent")
        // Both, every refresh: whichever the host does not have comes back as a failure and leaves
        // its figure at -1. One wasted request against a metric that does not exist is cheaper than
        // teaching the client to ask what the server was built for.
        emoClient.fetchAverage("system-load-per-core")
        emoClient.fetchAverage("system-processor-queue-per-core")
        emoClient.fetchAverage("database-total-size")
        emoClient.fetchAverage("database-collections")
        emoClient.fetchAverage("database-objects")
        emoClient.fetchAverage("database-data-size")
        emoClient.fetchAverage("database-index-size")
        emoClient.fetchAverage("database-storage-size")
        emoClient.fetchAggregatedSeries(root.trafficMetric, root.trafficRowLimit, "DAY")
        // Administrators only, and not something a role can grant - so for anybody else every
        // refresh would be one more refusal in their own activity feed.
        if (euclidClient.isAdmin) emmClient.fetchModules()
        // An empty userId is not a filter on nobody, it is no filter at all - which is what an
        // administrator is asking for.
        eadClient.fetchEvents(root.activityForEveryone ? "" : euclidClient.userId,
                              "", "", 0, root.activityLimit)
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && root.visible && root.loggedIn
        repeat: true
        onTriggered: root.refresh()
    }

    // When something last arrived, which is not the same as when it was last asked for: a refresh
    // whose every request failed leaves this showing the older time it is still displaying data
    // from, which is the useful thing to know.
    property string lastUpdatedText: "—"

    function markUpdated() {
        root.lastUpdatedText = DateFormat.now()
    }

    Connections {
        target: emoClient
        function onAverageLoaded(name, value) {
            if (name === "system-cpu-usage") root.cpuPercent = value
            else if (name === "system-memory-usage-percent") root.memoryPercent = value
            else if (name === "system-load-per-core") root.loadPerCore = value
            else if (name === "system-processor-queue-per-core") root.queuePerCore = value
            else if (name === "database-total-size") root.databaseSize = value
            else if (name === "database-collections") root.databaseCollections = value
            else if (name === "database-objects") root.databaseObjects = value
            else if (name === "database-data-size") root.databaseDataSize = value
            else if (name === "database-index-size") root.databaseIndexSize = value
            else if (name === "database-storage-size") root.databaseStorageSize = value
            else return
            root.markUpdated()
        }
        function onAverageFailed(name, message) {
            if (name === "system-cpu-usage") root.cpuPercent = -1
            // Also the answer on a host emo cannot read a core count from: it records nothing at
            // all rather than a per-core figure it would have to guess the divisor for, so this
            // reads as "—" instead of as a load of zero.
            //
            // And the ordinary answer for whichever of these two the platform does not keep - on
            // Linux there is no processor-queue counter and on Windows no load average, so one of
            // them fails on every refresh and is meant to.
            else if (name === "system-load-per-core") root.loadPerCore = -1
            else if (name === "system-processor-queue-per-core") root.queuePerCore = -1
            else if (name === "system-memory-usage-percent") root.memoryPercent = -1
            else if (name === "database-total-size") root.databaseSize = -1
            else if (name === "database-collections") root.databaseCollections = -1
            else if (name === "database-objects") root.databaseObjects = -1
            else if (name === "database-data-size") root.databaseDataSize = -1
            else if (name === "database-index-size") root.databaseIndexSize = -1
            else if (name === "database-storage-size") root.databaseStorageSize = -1
        }
        // The analytics page asks for this metric too, but per method - an aggregated response is
        // the one with no label, which is what this page asked for and what it draws.
        function onSeriesLoaded(name, labelValue, points) {
            if (name !== root.trafficMetric || labelValue.length > 0) return
            root.trafficPoints = points
            root.trafficError = ""
            root.markUpdated()
        }
        function onSeriesFailed(name, labelValue, message) {
            if (name !== root.trafficMetric || labelValue.length > 0) return
            root.trafficPoints = []
            root.trafficError = message
        }
    }

    Connections {
        target: emmClient
        function onModulesLoaded(list, total) {
            root.modules = list
            root.modulesError = ""
            root.modulesFetched = true
            root.markUpdated()
        }
        function onModulesFailed(message) {
            root.modules = []
            root.modulesError = message
            root.modulesFetched = true
        }
    }

    Connections {
        target: eadClient
        function onEventsLoaded(events, total) {
            root.activityEvents = events
            root.activityError = ""
            root.activityFetched = true
            root.markUpdated()
        }
        function onEventsFailed(message) {
            root.activityEvents = []
            root.activityError = message
            root.activityFetched = true
        }
    }

    ScrollView {
        id: scrollView
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        // Stops above the stamp rather than filling the page: an overlay in the corner would sit on
        // top of whatever the content ends with once it is scrolled to the bottom.
        anchors.bottom: lastUpdatedLabel.top
        anchors.margins: 28
        anchors.bottomMargin: Density.space(8)
        contentWidth: availableWidth
        clip: true

        Column {
            width: scrollView.availableWidth
            spacing: Density.space(28)

            // One segment, and it is this page: the trail every other page ends up pointing at has
            // to start somewhere, and that somewhere says so rather than being the one page with
            // nothing above its heading.
            Breadcrumb {
                width: parent.width
            }

            SectionHeader {
                title: "Dashboard"
                subtitle: "Welcome back, here's what's happening today."
            }

            // A Grid rather than a Flow so the cards fill the row exactly: Flow lays children out
            // at their own width and leaves whatever is left over as a ragged gap on the right,
            // while this divides the row between however many fit and stretches each to its share.
            Grid {
                id: statGrid
                width: parent.width
                spacing: 18

                // Kept explicit: a Grid cannot ask how many children it has in a binding that
                // re-evaluates, so adding or removing a card above means changing this too.
                readonly property int cardCount: euclidClient.isAdmin ? 7 : 6
                // Below this a card is too narrow for its value, so the row wraps instead.
                readonly property int minCardWidth: 200

                columns: Math.max(1, Math.min(statGrid.cardCount,
                                              Math.floor((statGrid.width + statGrid.spacing) / (statGrid.minCardWidth + statGrid.spacing))))
                readonly property real cellWidth: (statGrid.width - statGrid.spacing * (statGrid.columns - 1)) / statGrid.columns

                StatCard {
                    width: statGrid.cellWidth
                    // See refresh(): only an administrator can be told.
                    visible: euclidClient.isAdmin
                    title: "Active Modules"
                    value: root.modulesKnown ? String(root.runningModules) : "—"
                    // The denominator is what makes the number mean anything: 6 is good news out
                    // of 6 and bad news out of 9.
                    trend: !root.modulesKnown
                           ? (root.modulesError.length > 0 ? "unavailable" : "loading…")
                           : (root.enabledModules === 0
                              ? "no modules enabled"
                              : (root.runningModules === root.enabledModules
                                 ? "all " + root.enabledModules + " running"
                                 : (root.enabledModules - root.runningModules) + " of " + root.enabledModules + " not running"))
                    trendUp: root.modulesKnown && root.runningModules === root.enabledModules
                    accent: "#4f8cff"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Database Size"
                    value: root.databaseSize >= 0 ? SizeFormat.format(root.databaseSize) : "—"
                    trend: "on disk"
                    trendUp: true
                    accent: "#4cd97b"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Data Size"
                    value: root.databaseDataSize >= 0 ? SizeFormat.format(root.databaseDataSize) : "—"
                    trend: "uncompressed"
                    trendUp: true
                    accent: "#4cd97b"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Index Size"
                    value: root.databaseIndexSize >= 0 ? SizeFormat.format(root.databaseIndexSize) : "—"
                    trend: "indexes"
                    trendUp: true
                    accent: "#4cd97b"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Storage Size"
                    value: root.databaseStorageSize >= 0 ? SizeFormat.format(root.databaseStorageSize) : "—"
                    trend: "allocated"
                    trendUp: true
                    accent: "#4cd97b"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Collections"
                    value: root.databaseCollections >= 0 ? String(root.databaseCollections) : "—"
                    trend: "in the database"
                    trendUp: true
                    accent: "#ffb545"
                }
                StatCard {
                    width: statGrid.cellWidth
                    title: "Documents"
                    // Grouped rather than raw: 1486668 says less at a glance than 1,486,668.
                    value: root.databaseObjects >= 0 ? root.databaseObjects.toLocaleString(Qt.locale(), "f", 0) : "—"
                    trend: "across all collections"
                    trendUp: true
                    accent: "#c56bff"
                }
            }

            Row {
                width: parent.width
                spacing: 18

                Rectangle {
                    id: systemLoadTile
                    width: parent.width * 0.42
                    height: 280
                    radius: 14
                    color: "#20242e"
                    // The gauges are every host folded into one; a click opens them host by host.
                    border.color: systemLoadMouse.containsMouse ? "#4f8cff" : "#2c313c"
                    Behavior on border.color { ColorAnimation { duration: 120 } }
                    border.width: 1

                    MouseArea {
                        id: systemLoadMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Nav.go("dashboard-workers")
                    }

                    Column {
                        anchors.centerIn: parent
                        spacing: Density.space(18)

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "System Load  ›"
                            color: systemLoadMouse.containsMouse ? "#4f8cff" : "#9aa1ac"
                            font.pixelSize: 13
                        }

                        Row {
                            id: systemLoadGauges
                            spacing: 24

                            // Sized to the tile rather than left at the gauge's own 160: this tile
                            // is a fraction of the window's width, and three gauges at their
                            // natural size overflow it on a narrow one - where two used to fit.
                            // Everything inside a Gauge scales with its width, so they only get
                            // smaller. The floor is where the labels stop being readable; below
                            // that the tile is narrower than the dashboard is usable at anyway.
                            readonly property real gaugeSize: Math.max(96, Math.min(160,
                                (systemLoadTile.width - 40 - systemLoadGauges.spacing * 2) / 3))

                            Gauge {
                                width: systemLoadGauges.gaugeSize
                                height: width
                                value: Math.min(1, Math.max(0, root.cpuPercent) / 100)
                                valueText: root.cpuPercent >= 0 ? Math.round(root.cpuPercent) + "%" : "—"
                                label: "CPU"
                                progressColor: "#4f8cff"
                            }
                            Gauge {
                                width: systemLoadGauges.gaugeSize
                                height: width
                                // The arc fills at saturation - one core's worth of queued work per
                                // core, or two per processor on Windows - and goes no further,
                                // while the figure below it carries on: past that point the
                                // question is no longer how full the machine is but how far over,
                                // and an arc cannot say that.
                                value: Math.min(1, Math.max(0, root.loadValue) / root.loadSaturation)
                                // Two decimals, unlike the percentages either side: the whole range
                                // that matters here sits between 0 and a small handful, and rounded
                                // to whole numbers an idle machine and a half-loaded one both read
                                // 0.
                                valueText: root.loadValue >= 0
                                           ? root.loadValue.toLocaleString(Qt.locale(), "f", 2)
                                           : "—"
                                label: root.loadLabel
                                // Amber from the point where the machine has no headroom left and
                                // red once work is waiting for a core rather than running on one -
                                // the two readings an operator is meant to act on, and neither is
                                // visible in a number that is drawn the same colour at 0.2 and 2.0.
                                // Both taken off the scale in play, so they mean the same thing on
                                // either platform rather than the same number.
                                progressColor: root.loadValue >= root.loadSaturation ? "#ff6b6b"
                                             : (root.loadValue >= root.loadSaturation * 0.8 ? "#ffb545" : "#4f8cff")
                            }
                            Gauge {
                                width: systemLoadGauges.gaugeSize
                                height: width
                                value: Math.min(1, Math.max(0, root.memoryPercent) / 100)
                                valueText: root.memoryPercent >= 0 ? Math.round(root.memoryPercent) + "%" : "—"
                                label: "Memory"
                                progressColor: "#4cd97b"
                            }
                        }
                    }
                }

                Rectangle {
                    width: parent.width * 0.58 - 18
                    height: 280
                    radius: 14
                    color: "#20242e"
                    border.color: "#2c313c"
                    border.width: 1

                    Column {
                        anchors.fill: parent
                        anchors.margins: 20
                        spacing: Density.space(14)

                        Column {
                            width: parent.width
                            spacing: Density.space(2)

                            Text {
                                text: "Weekly Traffic"
                                color: "white"
                                font.pixelSize: 15
                                font.bold: true
                            }
                            Text {
                                text: root.trafficError.length > 0
                                      ? root.trafficError
                                      : (root.trafficTotal > 0
                                         ? Math.round(root.trafficTotal) + " gateway requests · last 7 days"
                                         : "No gateway requests recorded in the last 7 days.")
                                color: root.trafficError.length > 0 ? "#ff6b6b" : "#6b7280"
                                font.pixelSize: 11
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }

                        Row {
                            id: barRow
                            width: parent.width
                            height: 170
                            spacing: 18

                            readonly property int barHeight: 140

                            Repeater {
                                model: root.weekBars
                                delegate: Column {
                                    id: barColumn
                                    required property var modelData

                                    spacing: Density.space(8)
                                    width: (barRow.width - barRow.spacing * 6) / 7

                                    Item {
                                        width: parent.width
                                        height: barRow.barHeight

                                        Rectangle {
                                            anchors.bottom: parent.bottom
                                            width: parent.width
                                            radius: 6
                                            // Today is the bar being filled in as the day goes on,
                                            // so it is the one worth picking out.
                                            color: barColumn.modelData.today ? "#4f8cff" : "#2c3648"
                                            // A binding rather than a one-shot assignment: the
                                            // chart is refetched on a timer, and a day with no
                                            // traffic still needs a visible foot to sit on.
                                            height: root.trafficMax > 0
                                                    ? Math.max(2, barRow.barHeight * barColumn.modelData.value / root.trafficMax)
                                                    : 2
                                            Behavior on height { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
                                        }
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: barColumn.modelData.label
                                        color: barColumn.modelData.today ? "#c4c9d1" : "#9aa1ac"
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                // Sized to what it holds rather than fixed: the feed is anything from no rows to
                // activityLimit of them, and one height either clips the full case or leaves a hole
                // under the empty one.
                height: Math.max(200, activityContent.implicitHeight + 40)
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: activityContent
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Row {
                        width: parent.width
                        spacing: 8

                        Text {
                            text: "Recent Activity"
                            color: "white"
                            font.pixelSize: 15
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        // Said rather than left to be worked out: the same tile shows two different
                        // things depending on who is looking at it, and a feed of one person's own
                        // commands is indistinguishable from a very quiet installation.
                        Text {
                            text: root.activityForEveryone ? "· everyone" : "· yours"
                            color: "#6b7280"
                            font.pixelSize: 12
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Density.space(4)

                        Repeater {
                            model: root.activityEvents
                            // A row rather than the ActivityRow itself: the entry opens in full
                            // when it is clicked, and that needs something behind the text to take
                            // the click and to show, by lighting up, that there is one to make.
                            delegate: Rectangle {
                                id: activityItem
                                required property var modelData

                                width: parent.width
                                height: Density.row(56)
                                radius: 8
                                color: activityArea.containsMouse ? "#262b36" : "transparent"

                                ActivityRow {
                                    id: activityRow
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: 8
                                    width: parent.width - 16
                                    initials: root.activityInitials(activityItem.modelData.userId)
                                    avatarColor: root.activityColor(activityItem.modelData.status)
                                    // Who, only when it could be anybody: in the personal view
                                    // every row is the same person, and repeating the name crowds
                                    // out the part that differs.
                                    title: (root.activityForEveryone ? activityItem.modelData.userId + " · " : "")
                                           + activityItem.modelData.module + " " + activityItem.modelData.command
                                    subtitle: {
                                        const parts = []
                                        // Bracket access: "namespace" is a reserved word in enough
                                        // JavaScript dialects to be worth not writing as a member.
                                        const ns = activityItem.modelData["namespace"]
                                        if (ns && ns.length > 0) parts.push(ns)
                                        const outcome = root.activityStatusText(activityItem.modelData.status)
                                        if (outcome.length > 0) parts.push(outcome)
                                        return parts.join(" · ")
                                    }
                                    time: root.activityAge(activityItem.modelData.created)
                                }

                                MouseArea {
                                    id: activityArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: auditDialog.showEvent(activityItem.modelData)
                                }
                            }
                        }
                    }

                    // EAD is a module an installation can be running without, and the answer then
                    // is a 404 from the gateway rather than an empty trail. Said plainly and in
                    // grey: nothing on this page is broken by it.
                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.activityError.length > 0
                        text: "The audit trail could not be read: " + root.activityError
                        color: "#9aa1ac"
                        font.pixelSize: 12
                    }

                    Text {
                        visible: root.activityFetched && root.activityError.length === 0
                                 && root.activityEvents.length === 0
                        text: root.activityForEveryone
                              ? "Nothing recorded in this account yet."
                              : "Nothing recorded for " + euclidClient.userId + " yet."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    // Fixed in the corner rather than at the end of the content: it says how current the page is,
    // which is worth reading without scrolling to the bottom to find it.
    Text {
        id: lastUpdatedLabel
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.leftMargin: 28
        anchors.bottomMargin: Density.space(12)
        text: root.refreshing ? "Refreshing…" : "Last update " + root.lastUpdatedText
        color: root.refreshing ? "#4f8cff" : "#6b7280"
        font.pixelSize: 11
    }

    // One entry in full. The feed says module, command and roughly when; everything else that makes
    // an entry worth keeping - who, where, what it was called with, and what it was answered with -
    // is only here.
    Dialog {
        id: auditDialog
        modal: true
        anchors.centerIn: parent
        width: 720
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property var event: ({})

        function showEvent(entry) {
            auditDialog.event = entry
            auditDialog.open()
        }

        function field(name) {
            const value = auditDialog.event ? auditDialog.event[name] : undefined
            return value === undefined || value === null ? "" : String(value)
        }

        readonly property int status: auditDialog.event && auditDialog.event.status !== undefined
                                      ? Number(auditDialog.event.status) : 0
        readonly property string parameters: auditDialog.field("parameters")
        // Declared as JSON only when it looks like JSON. Every euclid action carries one, but an
        // entry recorded for a request that never got that far carries whatever arrived - and a
        // body announced as JSON that then fails to parse is reported by the viewer as malformed,
        // which would be this page's mistake rather than the record's.
        readonly property string parametersType: {
            const text = auditDialog.parameters.trim()
            return text.startsWith("{") || text.startsWith("[") ? "application/json" : "text/plain"
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: auditDialog.availableWidth
            spacing: Density.space(18)

            Row {
                width: parent.width
                spacing: 10

                Rectangle {
                    width: 34
                    height: 34
                    radius: 17
                    color: root.activityColor(auditDialog.status)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        anchors.centerIn: parent
                        text: root.activityInitials(auditDialog.field("userId"))
                        color: "white"
                        font.pixelSize: 12
                        font.bold: true
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Density.space(2)

                    Text {
                        text: auditDialog.field("module") + " " + auditDialog.field("command")
                        color: "white"
                        font.pixelSize: 15
                        font.bold: true
                    }
                    Text {
                        text: {
                            const outcome = root.activityStatusText(auditDialog.status)
                            return outcome.length > 0 ? outcome : "succeeded (" + auditDialog.status + ")"
                        }
                        color: root.activityColor(auditDialog.status)
                        font.pixelSize: 12
                    }
                }
            }

            Grid {
                width: parent.width
                columns: 2
                columnSpacing: 24
                rowSpacing: Density.space(14)

                // Copyable, both of them: a user id and a namespace are what somebody narrows the
                // next search by, and retyping either from a dialog is how a typo gets made.
                DetailField {
                    width: (parent.width - 24) / 2
                    label: "User"
                    value: auditDialog.field("userId")
                    copyable: true
                }
                DetailField {
                    width: (parent.width - 24) / 2
                    label: "When"
                    value: DateFormat.format(auditDialog.field("created"))
                }
                DetailField {
                    width: (parent.width - 24) / 2
                    label: "Account"
                    value: auditDialog.field("accountId")
                }
                DetailField {
                    width: (parent.width - 24) / 2
                    label: "Namespace"
                    // An action that names no namespace is recorded with none, which is a fact
                    // about the command rather than a gap in the record.
                    value: auditDialog.field("namespace").length > 0 ? auditDialog.field("namespace") : "—"
                    copyable: auditDialog.field("namespace").length > 0
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)

                Text {
                    text: "Parameters"
                    color: "#6b7280"
                    font.pixelSize: 10
                }

                EditableText {
                    width: parent.width
                    height: 220
                    readOnly: true
                    contentType: auditDialog.parametersType
                    content: auditDialog.parameters
                    // A request body is as often one long line as it is indented JSON, and this is
                    // a fixed-width panel rather than something to scroll sideways in.
                    wrapMode: TextArea.Wrap
                    showHeader: false
                    emptyText: "(no parameters recorded)"
                }
            }

            Item {
                width: parent.width
                height: 34

                Button {
                    text: "Close"
                    flat: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    onClicked: auditDialog.close()
                }
            }
        }
    }
}
