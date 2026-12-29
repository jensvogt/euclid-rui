import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// EMM: the module registry euclid-mgr works from. Every other module in this UI is one row of this
// table - what it is, whether it is meant to be running, and how many instances of it are.
//
// Modules only: the manager also runs transfer servers and application pools out of the same
// registry, but those are ETS's and EAP's, not modules, and are controlled from their own pages.
//
// Administrators only. A module list says how the installation itself is put together, which is an
// operator's business rather than a user's - though the restriction is this window's, not the
// server's: "list-modules" asks for a session and nothing more, so this hides the page rather than
// protecting the data behind it.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""

    // Everything "list-modules" returned, and the prefix the table is filtering it by. The filter
    // is applied here rather than by the server: the action takes no prefix, and the whole registry
    // is a dozen rows that already arrived.
    property var allModules: []
    property string prefix: ""
    property string matchType: "prefix"
    readonly property var modules: {
        const wanted = root.prefix.trim()
        if (wanted.length === 0) return root.allModules
        return root.allModules.filter(m => TextMatch.matches(m.name, wanted, root.matchType, true))
    }
    readonly property int totalCount: root.modules.length

    // Sorted here for the same reason it is filtered and paged here: the whole registry is in hand
    // and "list-modules" has no sort of its own. Name order by default, which is how a registry is
    // read. State sorts by what the column shows (RUNNING, STOPPED, OOM_KILLED...) rather than the
    // raw flag behind it, and Instances by how many are running. Ties fall back to the name, so
    // equal rows keep one order from refresh to refresh.
    property string sortKey: "name"
    property bool sortAscending: true
    function sortValue(row, key) {
        if (key === "active") return root.stateText(row)
        if (key === "autoRestart") return row.autoRestart ? 1 : 0
        return row[key]
    }
    readonly property var sortedModules: {
        const key = root.sortKey
        const dir = root.sortAscending ? 1 : -1
        return root.modules.slice().sort(function (a, b) {
            const av = root.sortValue(a, key), bv = root.sortValue(b, key)
            let c = 0
            if (typeof av === "number" && typeof bv === "number") c = av - bv
            else c = String(av === undefined || av === null ? "" : av).localeCompare(
                         String(bv === undefined || bv === null ? "" : bv), undefined, { sensitivity: "base", numeric: true })
            if (c === 0 && key !== "name") c = String(a.name).localeCompare(String(b.name))
            return c * dir
        })
    }

    // Cut from the list already in hand: "list-modules" answers with the whole registry in one
    // response, so turning a page is not a re-query and the pager counts what arrived rather than
    // a total the server reported.
    property int pageIndex: 0
    property int pageSize: 10
    readonly property int pageCount: Math.max(1, Math.ceil(root.totalCount / root.pageSize))
    // Clamped rather than left where it was: filtering, or a refresh on a registry that lost a
    // module, can shorten the list under a page that is now past its end - and an empty slice
    // reads as "no modules" rather than as a page that is no longer there.
    readonly property int clampedPageIndex: Math.min(Math.max(0, root.pageIndex), root.pageCount - 1)
    readonly property var pagedModules: root.sortedModules.slice(
        root.clampedPageIndex * root.pageSize,
        root.clampedPageIndex * root.pageSize + root.pageSize)

    // Instances up across the installation, which is the number somebody opening this page is
    // here to check: the table says it per module, and nothing said it for the whole.
    //
    // Counted over everything that came back rather than over the filtered rows - typing a prefix
    // into the search box narrows what is being read, not what is running, and a card that fell to
    // zero because of a filter would be reporting an outage that is not happening.
    readonly property int runningInstanceCount: {
        let up = 0
        for (let i = 0; i < root.allModules.length; ++i)
            up += Number(root.allModules[i].runningInstances) || 0
        return up
    }
    readonly property int runningModuleCount: {
        let up = 0
        for (let i = 0; i < root.allModules.length; ++i)
            if (Number(root.allModules[i].runningInstances) > 0) ++up
        return up
    }
    // Zero instances running is a real answer, and an alarming one, so it has to be tellable from
    // not having asked yet - both would otherwise print "0".
    property bool statsKnown: false

    // Every archive EMM has written, across every scope. The server does not narrow them: it hands
    // back the whole backup directory with each file tagged with the account and namespace it
    // holds, and picking out the scope on screen is this page's job.
    property var allBackups: []
    property bool backupsKnown: false
    property bool backupsEnabled: true

    // The archives that would bring this namespace back. EMM writes one file per scope - one for
    // the installation, one for each account's own records, one for each namespace - so the
    // account's archive is a different file from this one and does not stand in for it. An
    // incomplete archive is one being written or one whose write was killed: the zip is not there,
    // so it is not something a restore can use and it is not counted as one.
    function backupsInScope() {
        const account = euclidClient.accountId
        return root.allBackups.filter(b => String(b.accountId) === String(account)
                                           && String(b["namespace"]) === String(root.namespaceName)
                                           && b.complete)
    }
    readonly property int namespaceBackupCount: root.backupsInScope().length
    // Lexicographic because these are ISO-8601 in UTC, where that is chronological order.
    readonly property string newestBackupAt: {
        const mine = root.backupsInScope()
        let newest = ""
        for (let i = 0; i < mine.length; ++i)
            if (String(mine[i].startedAt) > newest) newest = String(mine[i].startedAt)
        return newest
    }

    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    readonly property bool isAdmin: euclidClient.isAdmin

    signal back()
    signal openModuleDetails(string moduleName, var details)

    // Enabled and up, enabled and down, or switched off in the registry. A module nobody asked to
    // run is not a problem, so it reads grey rather than red.
    // An application pool whose instances the kernel's OOM killer ended, with none left running.
    // Told apart from STOPPED because the remedy differs: a higher memory limit, not a restart.
    function oomKilled(row) {
        return !!row && row.runningInstances === 0 && (row.instances || []).some(i => i.state === "OOM_KILLED")
    }

    // Judged against what the module is meant to be doing (desiredState from the server), so a
    // module that is down on purpose - switched off, stopped, or EMD where the documents are in
    // MongoDB - reads grey, and red is kept for one that is not in the state it should be in.
    function stateColor(row) {
        if (!row) return "#9aa1ac"
        const running = row.runningInstances > 0
        if (row.desiredState === "STOPPED") return running ? "#ffb545" : "#9aa1ac"
        return running ? "#4cd97b" : "#ff6b6b"
    }

    function stateText(row) {
        if (!row || !row.active) return "DISABLED"
        if (root.oomKilled(row)) return "OOM_KILLED"
        if (row.runningInstances > 0) return "RUNNING"
        if (row.desiredStateReason === "database-backend") return "NOT USED"
        return "STOPPED"
    }

    // Every column sorts - in the client, see sortedModules above.
    readonly property var columns: [
        {
            title: "Module",
            key: "name",
            fill: true,
            tooltip: "The module's name. An EAP application appears here under its runtime name "
                     + "rather than its application ID, because that is what the manager runs it as."
        },
        {
            title: "State",
            key: "active",
            tooltip: "What the module's process pool is doing, as the manager sees it. Red when it "
                     + "should be running and is not, amber when it runs but should not, grey when it "
                     + "is down on purpose (NOT USED: EMD while the documents are in MongoDB).",
            formatter: function (v, row) { return root.stateText(row) },
            colorFor: function (v, row) { return root.stateColor(row) }
        },
        {
            title: "Instances",
            key: "runningInstances",
            tooltip: "Instances running, against the ceiling the autoscaler may grow to. The floor "
                     + "is on the module's details page.",
            // Running against the ceiling the autoscaler may grow to, written the way the EAP
            // applications table writes it. The floor is on the details page, where the pending
            // "1 → 3" of a scaling change belongs with it.
            formatter: function (v, row) {
                return row ? Number(v) + " / " + Number(row.maxInstances) : String(v)
            }
        },
        {
            title: "Auto-restart",
            key: "autoRestart",
            tooltip: "Whether the manager starts the module again when its process exits. \"No\" "
                     + "means a crash leaves it stopped until somebody starts it.",
            formatter: function (v) { return v ? "Yes" : "No" }
        },
        {
            title: "Created",
            key: "created",
            tooltip: "When the module was registered with the manager.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        {
            title: "Modified",
            key: "modified",
            tooltip: "When the module's definition last changed.",
            formatter: function (v) { return DateFormat.format(v) }
        }
    ]

    // What the last control action did, kept next to the table: every one of them is a request the
    // manager acts on a tick later, so there is nothing to see in the row itself yet.
    property string actionNote: ""

    // The bound to count from is the one asked for if a change is still pending, and the one in
    // force otherwise - otherwise two scale-ups in a row both compute from the same starting point.
    function pendingMin(row) {
        return row.desiredMinInstances >= 0 ? row.desiredMinInstances : row.minInstances
    }

    function pendingMax(row) {
        return row.desiredMaxInstances >= 0 ? row.desiredMaxInstances : row.maxInstances
    }

    function refresh() {
        if (!root.loggedIn) {
            root.error = "Sign in to view modules."
            return
        }
        if (!root.isAdmin) {
            root.error = "Listing modules requires administrator access."
            return
        }
        root.loading = true
        root.error = ""
        // "list-modules" returns every module at once - there is no paging and no prefix filter.
        emmClient.fetchModules()
        emmClient.fetchBackups()
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    // The backup count is a count for one namespace, so switching namespace asks again rather than
    // leaving the previous one's number on screen under the new name.
    onNamespaceNameChanged: if (visible && loggedIn) refresh()

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default: a table that reloads while it is being read
        // moves rows out from under the pointer. See AppSettings::liveListUpdates().
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0
                 && root.visible && root.loggedIn && root.isAdmin
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: emmClient
        function onModulesLoaded(list, total) {
            // The dashboard asks for this list too, and gets its own copy of the answer; this page
            // only takes the one it asked for.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            // Only the installation's own modules, the ones declared in euclid.json. Transfer
            // servers and application pools are entries in the same registry - the manager runs
            // them the same way - but they are not modules, and their desired state belongs to ETS
            // and EAP, which is where they are started, stopped and scaled. Listing them here would
            // offer control that EMM refuses.
            //
            // Name order, since the registry comes back in whatever order it was written in.
            root.allModules = list.filter(m => m.core)
                                  .sort((a, b) => String(a.name).localeCompare(String(b.name)))
            root.statsKnown = true
            root.lastUpdatedText = DateFormat.now()
        }
        function onBackupsLoaded(list, settings) {
            if (!root.visible) return
            root.allBackups = list
            root.backupsEnabled = settings.enabled
            root.backupsKnown = true
        }
        function onBackupsFailed(message) {
            if (!root.visible) return
            // Not put in root.error: that one is the module table's, and a backup directory this
            // EMM cannot read says nothing about the registry the table is showing.
            root.allBackups = []
            root.backupsKnown = false
        }
        function onModulesFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }
        function onModuleActionDone(name, action) {
            if (!root.visible) return
            root.actionNote = name + ": " + root.actionPhrase(action) + " - the manager acts on its next pass."
            // Re-read rather than patch: what changed is a desired value, and the row shows both
            // that and what is actually running.
            root.refresh()
        }
        function onModuleActionFailed(name, action, message) {
            if (!root.visible) return
            root.actionNote = ""
            root.error = name + ": " + message
        }
    }

    function actionPhrase(action) {
        if (action === "start-module") return "start requested"
        if (action === "stop-module") return "stop requested"
        if (action === "restart-module") return "restart requested"
        if (action === "set-instances") return "instance limits changed"
        if (action === "set-threads") return "worker threads changed"
        return action
    }

    Dialog {
        id: scaleDialog
        modal: true
        anchors.centerIn: parent
        width: 420
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property var module: null
        readonly property string moduleName: module ? module.name : ""
        readonly property int currentMin: module ? root.pendingMin(module) : 0
        readonly property int currentMax: module ? root.pendingMax(module) : 1
        readonly property int runningInstances: module ? Number(module.runningInstances) : 0

        readonly property int wantedMin: parseInt(minField.text, 10)
        readonly property int wantedMax: parseInt(maxField.text, 10)
        readonly property bool valid: !isNaN(wantedMin) && !isNaN(wantedMax)
                                      && wantedMin >= 0 && wantedMax >= 1 && wantedMin <= wantedMax

        // Refused by the server rather than silently corrected, so it is said here first.
        readonly property string problem: {
            if (isNaN(scaleDialog.wantedMin) || isNaN(scaleDialog.wantedMax)) return ""
            if (scaleDialog.wantedMax < 1) return "The ceiling has to be at least 1."
            if (scaleDialog.wantedMin > scaleDialog.wantedMax)
                return "The floor (" + scaleDialog.wantedMin + ") cannot be above the ceiling (" + scaleDialog.wantedMax + ")."
            return ""
        }

        // Opens on the bounds the module has, not on a proposal one either side of them. A dialog
        // that started at the floor plus one read as though the module were already there, and
        // scaling the other way meant correcting the field back to where it began. These are the
        // numbers in force - or the ones asked for, while a change is still pending - and both
        // fields are editable in either direction from there.
        function openFor(row) {
            scaleDialog.module = row
            scaleDialog.open()
            minField.text = String(scaleDialog.currentMin)
            maxField.text = String(scaleDialog.currentMax)
            minField.forceActiveFocus()
            minField.selectAll()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: scaleDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Scale Module"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: scaleDialog.moduleName + "  ·  " + scaleDialog.runningInstances + " running, currently "
                          + scaleDialog.currentMin + "–" + scaleDialog.currentMax
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    width: parent.width
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#6b7280"
                font.pixelSize: 11
                text: "The floor is what the manager keeps running; the ceiling is as far as the autoscaler may "
                      + "go under load. Raising the floor starts instances now, raising the ceiling only permits "
                      + "them. Neither happens here - the manager acts on its next pass."
            }

            Row {
                width: parent.width
                spacing: 12

                Column {
                    width: (scaleDialog.availableWidth - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Min instances"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: minField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                        validator: IntValidator { bottom: 0; top: 999 }
                        Keys.onReturnPressed: maxField.forceActiveFocus()
                    }
                }

                Column {
                    width: (scaleDialog.availableWidth - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Max instances"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: maxField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                        validator: IntValidator { bottom: 1; top: 999 }
                        Keys.onReturnPressed: if (applyScaleButton.enabled) applyScaleButton.clicked()
                    }
                }
            }

            // A floor of zero is accepted by EMM and honoured by the autoscaler, and it is a trap:
            // nothing brings the module back. Allowed here because typing it is a decision rather
            // than a slip, but not without saying what it costs.
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ffb545"
                font.pixelSize: 12
                visible: scaleDialog.wantedMin === 0
                text: "⚠  A floor of 0 lets the pool drain to nothing when idle, and nothing starts it again: "
                      + "the gateway answers 503 for a module with no instances rather than waking one, and the "
                      + "autoscaler needs a running instance to observe before it will add more. The module stays "
                      + "off the air until somebody scales it up again."
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ff6b6b"
                font.pixelSize: 12
                visible: scaleDialog.problem.length > 0
                text: scaleDialog.problem
            }

            Item {
                width: parent.width
                height: 40

                Button {
                    text: "Cancel"
                    flat: true
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    onClicked: scaleDialog.close()
                }

                Button {
                    id: applyScaleButton
                    text: "Apply"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: scaleDialog.valid
                             && (scaleDialog.wantedMin !== scaleDialog.currentMin
                                 || scaleDialog.wantedMax !== scaleDialog.currentMax)
                    onClicked: {
                        emmClient.setModuleInstances(scaleDialog.moduleName, scaleDialog.wantedMin, scaleDialog.wantedMax)
                        scaleDialog.close()
                    }
                }
            }
        }
    }

    Dialog {
        id: threadsDialog
        modal: true
        anchors.centerIn: parent
        width: 380
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property var module: null
        readonly property string moduleName: module ? module.name : ""
        // What the module will be running with once the manager has cycled it, which is what the
        // field should open on rather than whatever it was started with.
        readonly property int currentThreads: module
            ? (module.desiredThreads >= 0 ? module.desiredThreads : 0) : 0

        function openFor(row) {
            threadsDialog.module = row
            threadsDialog.open()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            threadsField.text = threadsDialog.currentThreads > 0 ? String(threadsDialog.currentThreads) : ""
            threadsField.forceActiveFocus()
            threadsField.selectAll()
        }

        contentItem: Column {
            width: threadsDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Set Worker Threads"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: threadsDialog.moduleName
                    color: "#9aa1ac"
                    font.pixelSize: 12
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Threads per instance (1–256)"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: threadsField
                    width: parent.width
                    placeholderText: "e.g. 8"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    validator: IntValidator { bottom: 1; top: 256 }
                    Keys.onReturnPressed: if (saveThreadsButton.enabled) saveThreadsButton.clicked()
                }
                Text {
                    text: "A thread count is fixed when a process starts, so the manager cycles the running "
                          + "instances through it one at a time rather than applying it in place."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Item {
                width: parent.width
                height: 40

                Button {
                    text: "Cancel"
                    flat: true
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    onClicked: threadsDialog.close()
                }

                Button {
                    id: saveThreadsButton
                    text: "Set"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: threadsField.acceptableInput
                    onClicked: {
                        emmClient.setModuleThreads(threadsDialog.moduleName, parseInt(threadsField.text, 10))
                        threadsDialog.close()
                    }
                }
            }
        }
    }

    ScrollView {
        anchors.fill: parent
        anchors.margins: 28
        contentWidth: availableWidth
        clip: true

        Column {
            width: parent.width
            spacing: Density.space(20)

            Breadcrumb {
                width: parent.width
            }

            SectionHeader {
                title: "Modules (" + root.totalCount + ")"
                subtitle: "The installation's own modules: what is defined, and what is up. "
                          + "Transfer servers and applications are run the same way but are not modules - "
                          + "they are controlled from the ETS and EAP pages."
            }

            // The stat row every other module dashboard opens with. EMM's landing page is this
            // registry rather than a ModulePage, so it had none - and the one number worth reading
            // before the table is how much of the installation is actually up.
            Flow {
                width: parent.width
                spacing: 18
                visible: root.isAdmin

                StatCard {
                    title: "Running Instances"
                    value: root.statsKnown ? String(root.runningInstanceCount) : "—"
                    trend: !root.statsKnown
                           ? "live"
                           : (root.allModules.length === 0
                              ? "no modules registered"
                              : root.runningModuleCount + " of " + root.allModules.length + " modules up")
                    trendUp: root.runningInstanceCount > 0
                    accent: "#4cd97b"
                }

                StatCard {
                    title: "Backups"
                    value: root.backupsKnown ? String(root.namespaceBackupCount) : "—"
                    trend: {
                        if (!root.backupsKnown) return "live"
                        if (!root.backupsEnabled) return "backups are switched off"
                        if (root.namespaceBackupCount === 0) return "none for this namespace"
                        return "newest " + DateFormat.format(root.newestBackupAt)
                    }
                    trendUp: root.backupsEnabled && root.namespaceBackupCount > 0
                    accent: "#c56bff"
                }
            }

            // Shown instead of the table rather than beside it: an empty table under a permission
            // message reads like there are no modules.
            Rectangle {
                width: parent.width
                height: 120
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1
                visible: !root.isAdmin

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 48
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "The module registry is only shown to administrators."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                }
            }

            DataTable {
                width: parent.width
                visible: root.isAdmin
                columns: root.columns
                rows: root.pagedModules
                // The whole filtered registry, which is what the pager counts in: the rows above
                // are one page of it, and both come from the same answer.
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.clampedPageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by module name..."
                sortKey: root.sortKey
                sortAscending: root.sortAscending
                // A new order starts at its first page: page two of one order is not of another.
                onSortRequested: (key, ascending) => {
                    root.sortKey = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                }
                emptyText: root.prefix.length > 0 ? "No module matches that name." : "No modules registered."
                // Back to the first page: page three of the unfiltered registry is not page three
                // of what the filter leaves, and staying there lands somewhere arbitrary in it.
                onSearchChanged: (text, matchType) => {
                    root.prefix = text
                    root.matchType = matchType
                    root.pageIndex = 0
                }
                onRefreshRequested: root.refresh()

                // No re-query for either: the page is cut from the list already in hand.
                onPageChanged: (index) => root.pageIndex = index
                // A different size starts at the first page - page four of fifty-row pages is not
                // page four of ten-row ones.
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                }

                // What EMM will accept for the row decides what is offered: start and stop only
                // for a core euclid module, restart only for one that is not stopped. Saying so as
                // a greyed-out item beats being refused after the click.
                rowsClickable: true
                onRowClicked: (row) => root.openModuleDetails(row.name, row)

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) { root.openModuleDetails(row.name, row) }
                    },
                    {
                        text: "Start",
                        enabled: function(row) { return !!row && row.core && row.desiredStopped },
                        action: function(row) { emmClient.startModule(row.name) }
                    },
                    {
                        text: "Stop",
                        // EMM refuses to stop itself: there would be nothing left to start it again.
                        enabled: function(row) { return !!row && row.core && !row.desiredStopped && row.name !== "emm" },
                        action: function(row) { emmClient.stopModule(row.name) }
                    },
                    {
                        text: "Restart",
                        // Allowed for applications and transfer servers too - it changes no desired
                        // state, so nothing of EAP's or ETS's is contradicted by it.
                        enabled: function(row) { return !!row && !row.desiredStopped },
                        action: function(row) { emmClient.restartModule(row.name) }
                    },
                    {
                        // One entry rather than an up and a down. They opened the same dialog on
                        // different proposals; now that it opens on the module's own bounds, both
                        // directions are the same two editable fields and the split only made the
                        // menu say there were two operations.
                        text: "Scale…",
                        enabled: function(row) { return !!row && !row.desiredStopped },
                        action: function(row) { scaleDialog.openFor(row) }
                    },
                    {
                        text: "Set threads…",
                        action: function(row) { threadsDialog.openFor(row) }
                    }
                ]
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.isAdmin && root.actionNote.length > 0
                text: root.actionNote
            }
        }
    }
}
