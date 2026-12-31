import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// The hosts euclid places applications on. Not a list anybody maintains: a `euclid-wrk` registers
// itself, renews, and eventually goes quiet, so this is a census of what has turned up rather than
// a declaration of what should exist. There is no "add node" here for that reason, and no delete -
// a node leaves by being switched off, and its record is what the master has to go on in between.
//
// Not where euclid's own modules run, either. EQS, ESM, EAM and the rest stay on the manager's
// host; a worker node holds cached artifacts and log files and nothing durable.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""

    property var nodes: []
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    // Sorted and paged here rather than by the server: "list-nodes" takes no page and no order, and
    // answers with every node at once.
    property int pageIndex: 0
    property int pageSize: 10
    property string sortKey: "name"
    property bool sortAscending: true

    // What a column is ordered by, which is what it shows rather than the field it is keyed on:
    // "State" is keyed on one of the two flags it reads, and "Memory" shows a share of a machine.
    // Undefined for a cell that shows a dash.
    function sortValue(row, key) {
        let value = row[key]
        if (key === "live") value = root.nodeState(row)
        else if (key === "namespace") value = root.namespaceText(row)
        else if (key === "os") value = root.platformText(row)
        else if (key === "labels") value = root.labelText(row)
        else if (key === "memoryTotalMb") {
            const percent = ResourceLimits.machineMemoryPercent(row.memoryUsedMb, value)
            return percent < 0 ? undefined : percent
        } else if (key === "memoryMb") return Number(value) > 0 ? Number(value) : undefined
        return value === null || value === "" || value === "—" ? undefined : value
    }

    readonly property var sortedNodes: {
        const key = root.sortKey
        const direction = root.sortAscending ? 1 : -1
        return root.nodes.slice().sort(function (a, b) {
            const av = root.sortValue(a, key)
            const bv = root.sortValue(b, key)
            // Nothing to compare goes last whichever way the column runs: a worker too old to
            // report a figure is not the one with the least of it.
            if ((av === undefined) !== (bv === undefined)) return av === undefined ? 1 : -1
            let c = 0
            if (typeof av === "number" && typeof bv === "number") c = av - bv
            else if (av !== undefined) c = String(av).localeCompare(String(bv))
            if (c !== 0) return c * direction
            // A fixed order among equals, so a refresh does not shuffle them between pages. The id
            // as well, because workers of different namespaces may share a name.
            return String(a.name).localeCompare(String(b.name)) || String(a.id).localeCompare(String(b.id))
        })
    }

    readonly property int pageCount: Math.max(1, Math.ceil(root.nodes.length / root.pageSize))
    // The page asked for may be gone after a refresh with fewer nodes.
    readonly property int clampedPageIndex: Math.min(Math.max(0, root.pageIndex), root.pageCount - 1)
    readonly property var pagedNodes: root.sortedNodes.slice(root.clampedPageIndex * root.pageSize,
                                                             (root.clampedPageIndex + 1) * root.pageSize)

    // What the last drain or undrain did, kept beside the table: the row it was done to says
    // "drained" either way, and nothing on it says the change was the one just asked for.
    property string actionNote: ""

    signal back()
    signal openNodeDetails(string nodeName, var details)

    // Whether a node is placeable, which is Node::acceptsWork server-side: live and not drained.
    // The two flags are independent - a node can be drained and also have gone quiet - so this is
    // the only honest way to ask the question.
    function acceptsWork(row) {
        return !!row && row.live === true && row.drained !== true
    }

    // One word for the two flags together, because an operator reads a state and not a pair of
    // booleans. Quiet is listed ahead of drained deliberately: a drained node that has also stopped
    // renewing is a problem, not a decision, and should not read as though somebody meant it.
    function nodeState(row) {
        if (!row) return "—"
        if (row.live !== true) return "QUIET"
        if (row.drained === true) return "DRAINED"
        return "READY"
    }

    function nodeStateColor(row) {
        const state = root.nodeState(row)
        if (state === "READY") return "#4cd97b"
        if (state === "DRAINED") return "#ffb545"
        if (state === "QUIET") return "#ff6b6b"
        return "#9aa1ac"
    }

    // The namespace a node serves. "all" rather than a blank for one that serves every namespace of
    // its account; a dash for a server too old to say, which never confined a node to one.
    function namespaceText(row) {
        if (!row || String(row.region || "").length === 0) return "—"
        return String(row["namespace"] || "").length > 0 ? row["namespace"] : "all"
    }

    // The host as one word: "linux-x86_64", "windows-x86_64". The two halves are reported together
    // by the worker and neither is enough alone - a Raspberry Pi and a PC are both "linux", and a
    // native artifact runs on one operating system and one architecture.
    //
    // Either half may be missing, and then only the other is shown: a worker older than these
    // fields reports neither, and writing "linux-" for one that reported only an OS would read as a
    // truncated value rather than an absent one.
    function platformText(row) {
        if (!row) return "—"
        const os = String(row.os === undefined ? "" : row.os).trim()
        const arch = String(row.arch === undefined ? "" : row.arch).trim()
        if (os.length === 0 && arch.length === 0) return "—"
        if (os.length === 0) return arch
        if (arch.length === 0) return os
        return os + "-" + arch
    }

    // The labels placement matches an application's nodeLabels against, as "key=value" pairs: the
    // ones the worker was configured with, plus the os and arch it reported, which win over a
    // configured label of the same name (Controller::placementLabels on the master). Merged here
    // because the server returns them apart, and "os=windows" on an application has to be
    // checkable against this column.
    function labelText(row) {
        if (!row) return "—"
        const labels = Object.assign({}, row.labels || {})
        for (const key of ["os", "arch"]) {
            const reported = String(row[key] === undefined ? "" : row[key]).trim()
            if (reported.length > 0) labels[key] = reported
        }
        const keys = Object.keys(labels)
        if (keys.length === 0) return "—"
        return keys.sort().map(k => k + "=" + labels[k]).join(", ")
    }

    readonly property var columns: [
        {
            title: "Node",
            key: "name",
            fill: true,
            tooltip: "The name the worker registered under. It belongs to whoever claimed it first, "
                     + "so a second worker cannot take it over. Workers of different namespaces may "
                     + "share one."
        },
        {
            title: "Region",
            key: "region",
            tooltip: "The region the worker serves.",
            formatter: function (v) { return v ? v : "—" },
            colorFor: function (v) { return v ? "#c4c9d1" : "#6b7280" }
        },
        {
            title: "Account",
            key: "accountId",
            tooltip: "The account the worker serves. Only its applications are placed here.",
            formatter: function (v) { return v ? v : "—" },
            colorFor: function (v) { return v ? "#c4c9d1" : "#6b7280" }
        },
        {
            title: "Namespace",
            key: "namespace",
            tooltip: "The namespace the worker serves: only its applications are placed here.\n"
                     + "\"all\" is a worker that serves every namespace of its account.",
            formatter: function (v, row) { return root.namespaceText(row) },
            colorFor: function (v) { return v ? "#c4c9d1" : "#6b7280" }
        },
        {
            // Not a column somebody can act on, but the one that answers "why can nothing be placed
            // here" when the state says QUIET - a node that has gone is a node whose last renewal
            // is old, and the age is the whole diagnosis.
            title: "State",
            key: "live",
            tooltip: "READY: renewing its lease, and work can be placed here.\n"
                     + "DRAINED: still renewing, but nothing new is placed on it.\n"
                     + "QUIET: has not renewed inside the lease. See \"Last seen\" for how long.",
            formatter: function (v, row) { return root.nodeState(row) },
            colorFor: function (v, row) { return root.nodeStateColor(row) }
        },
        {
            title: "Last seen",
            key: "lastSeen",
            tooltip: "When the worker last renewed its lease. A node that has gone is a node whose "
                     + "last renewal is old, so this is the whole diagnosis behind QUIET.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        {
            title: "CPUs",
            key: "cpuCount",
            tooltip: "How many CPUs the worker reported. Placement divides the node's load average "
                     + "by this to compare machines of different sizes."
        },
        {
            // The machine's memory in use against what is installed, as of the last renewal.
            // Not what admission measures against - that is the next column.
            title: "Memory",
            key: "memoryTotalMb",
            tooltip: "The machine's memory in use against what is installed, as of the node's last "
                     + "renewal. The page cache does not count as used. A dash is a worker too old "
                     + "to say. Sorts by the share in use.",
            formatter: function (v, row) { return ResourceLimits.machineMemoryText(row.memoryUsedMb, v) },
            colorFor: function (v, row) {
                const percent = ResourceLimits.machineMemoryPercent(row.memoryUsedMb, v)
                if (percent < 0) return Number(v) > 0 ? "#c4c9d1" : "#6b7280"
                return percent >= 90 ? "#ff5c5c" : percent >= 75 ? "#ffb020" : "#c4c9d1"
            }
        },
        {
            // What the node offers applications - its memory less what the worker keeps back -
            // and what admission measures memory limits against. "—" for a worker too old to say,
            // which admission does not refuse on.
            title: "For apps",
            key: "memoryMb",
            tooltip: "What the node offers applications - its memory less what the worker keeps "
                     + "back - and what admission measures memory limits against. A dash is a "
                     + "worker too old to say, which admission does not refuse on.",
            formatter: function (v) { return Number(v) > 0 ? ResourceLimits.memoryText(v) : "—" },
            colorFor: function (v) { return Number(v) > 0 ? "#c4c9d1" : "#6b7280" }
        },
        {
            // Beside the version, because the three together are what says which build is running
            // where - and an artifact built for one platform does not run on another, which is the
            // thing a placement rule is usually working around.
            title: "OS / Arch",
            key: "os",
            tooltip: "What the worker's binary was built for, reported by the worker itself - so "
                     + "unlike a label it cannot disagree with the machine. An artifact built for "
                     + "one platform does not run on another, which is what placement rules are "
                     + "usually working around.",
            formatter: function (v, row) { return root.platformText(row) },
            // Dimmed when neither half was reported, the way the Labels column is: nothing is
            // wrong with the node, its worker is simply older than the fields.
            colorFor: function (v, row) { return root.platformText(row) === "—" ? "#6b7280" : "#c4c9d1" }
        },
        {
            title: "Version",
            key: "version",
            tooltip: "The euclid version the worker is running."
        },
        {
            title: "Labels",
            key: "labels",
            tooltip: "Key/value tags set on the worker. An application is placed here only if the "
                     + "node carries every label its placement rule names; an application with no "
                     + "rule goes anywhere.",
            formatter: function (v, row) { return root.labelText(row) },
            colorFor: function (v, row) { return root.labelText(row) === "—" ? "#6b7280" : "#c4c9d1" }
        },
        // The EAM principal the worker registered as. The node name belongs to whoever claimed it
        // first, and this is who that was - so it is also what says a second worker cannot take the
        // name over and inherit the instances running under it.
        {
            title: "Registered by",
            key: "principal",
            tooltip: "The EAM principal the worker registered as, and the only one allowed to renew "
                     + "the lease - which is what stops a second worker taking the name over and "
                     + "inheriting the instances running under it."
        }
    ]

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view worker nodes."
            return
        }
        loading = true
        error = ""
        eapClient.fetchNodes()
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default: a table that reloads while it is being read moves rows
        // out from under the pointer. See AppSettings::liveListUpdates().
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0
                 && root.visible && root.loggedIn
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: eapClient
        function onNodesLoaded(list, total) {
            root.loading = false
            root.error = ""
            root.nodes = list
            root.totalCount = total
            root.lastUpdatedText = DateFormat.now()
        }
        function onNodesFailed(message) {
            root.loading = false
            root.error = message
        }
        function onNodeDrainChanged(node, drained) {
            // Said in full, because "drained" is narrower than it reads: what stops is placement,
            // and everything the node is already running stays where it is.
            root.actionNote = drained
                ? "Node '" + node + "' drained: nothing new is placed on it. What it already runs keeps "
                  + "running and its leases keep renewing - instances leave only as they are replaced."
                : "Node '" + node + "' is back in service: it can be placed on again."
            root.refresh()
        }
        function onNodeDrainFailed(message) {
            root.error = message
        }
        function onNodeDeleted(node) {
            root.actionNote = "Registration for '" + node + "' deleted. The name is free for another principal to "
                            + "register under."
            root.refresh()
        }
        function onNodeDeleteFailed(message) {
            root.error = message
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
                width: parent.width
                title: "Worker Nodes (" + root.totalCount + ")"
                // The count that matters stated outright, since the title's is the registered one
                // and those are not the same number the moment a node goes quiet.
                subtitle: root.totalCount === 0
                          ? "No workers have registered. Applications run on the manager's host."
                          : root.nodes.filter(n => root.acceptsWork(n)).length
                            + " of " + root.totalCount + " can take work."
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.pagedNodes
                totalCount: root.nodes.length
                pageSize: root.pageSize
                pageIndex: root.clampedPageIndex
                sortKey: root.sortKey
                sortAscending: root.sortAscending
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                // No search box: the server takes no prefix for this listing, and a filter that
                // only hid rows already on screen would look like the others and not behave like
                // them.
                searchable: false
                emptyText: "No worker nodes are registered."
                rowsClickable: true
                onRowClicked: (row) => root.openNodeDetails(row.name, row)
                onRefreshRequested: root.refresh()
                onSortRequested: (key, ascending) => {
                    root.sortKey = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                }
                onPageChanged: (index) => root.pageIndex = index
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                }

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) {
                            root.openNodeDetails(row.name, row)
                        }
                    },
                    {
                        // Two entries rather than one that changes meaning with the row under the
                        // cursor: each is greyed out when the node is already in that state, which
                        // also says which state it is in before anything is clicked.
                        text: "Drain",
                        enabled: function(row) { return !!row && row.drained !== true },
                        action: function(row) {
                            root.actionNote = ""
                            eapClient.setNodeDrained(row.id, true)
                        }
                    },
                    {
                        text: "Put back in service",
                        enabled: function(row) { return !!row && row.drained === true },
                        action: function(row) {
                            root.actionNote = ""
                            eapClient.setNodeDrained(row.id, false)
                        }
                    },
                    {
                        // Only for a node nothing is coming from. Deleting a live registration is
                        // not a way to retire a node - the worker registers again on its next
                        // renewal - so the one case where it does what it looks like it does is a
                        // node that has already gone. The details page explains the rest.
                        text: "Delete registration",
                        enabled: function(row) { return !!row && row.live !== true },
                        action: function(row) {
                            root.actionNote = ""
                            eapClient.deleteNode(row.id)
                        }
                    }
                ]
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.actionNote.length > 0
                text: root.actionNote
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#6b7280"
                font.pixelSize: 11
                text: "READY takes new instances. DRAINED keeps what it has and accepts nothing new. QUIET means "
                      + "the worker has not renewed inside the lease period - which does not by itself mean its "
                      + "processes have stopped, so euclid does not re-place them on that alone."
            }
        }
    }
}
