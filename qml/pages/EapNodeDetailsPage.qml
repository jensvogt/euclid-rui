import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// One worker node. Everything here is the worker's own account of itself, replaced on every
// registration - euclid collects none of it, because the worker is the only thing that can read
// the machine it runs on.
//
// The one exception is `drained`, which is the only field an operator writes, and the only action
// this page offers.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string nodeName: ""
    // The row this page was opened from, which is what it paints with until "get-node" answers.
    property var details: ({})

    // What the server is asked for this node by: its id, since a worker of another namespace may have
    // the same name. Read from what the page was opened with and not from the answer, so it stays
    // the same while the page is on this node - the answers below are matched against it.
    readonly property string nodeRef: root.details && root.details.id ? root.details.id : root.nodeName

    // The same node as of the last refresh, or null before one has answered. Kept apart from
    // `details` rather than assigned over it: `details` is bound to a window property in Main.qml,
    // and writing to it from here would break that binding for good.
    property var loaded: null

    readonly property var node: root.loaded !== null ? root.loaded : root.details

    property string error: ""
    property string actionNote: ""
    property bool draining: false
    property bool deleting: false

    signal back()

    function detail(key, fallback) {
        return root.node && root.node[key] !== undefined ? root.node[key] : fallback
    }

    readonly property bool live: root.detail("live", false) === true
    readonly property bool drained: root.detail("drained", false) === true
    // Node::acceptsWork server-side. The two flags are independent, so this is the only honest way
    // to ask whether anything can be placed here.
    readonly property bool acceptsWork: root.live && !root.drained

    // What this node is actually running, each {applicationId, runtimeName, namespace, runtime,
    // instances, running}. Only "get-node" carries it, so it is empty until this page's own read
    // lands - the entry the list handed over on the way in has nothing in it.
    readonly property var applications: root.detail("applications", [])

    // The one-minute load average the node last reported, and what it means on this particular
    // machine. Divided by the core count because one per CPU is the saturation point whatever the
    // hardware - the same comparison EAP publishes as "system-load-per-core" and the one worth
    // alerting on. Negative when there is no core count to divide by, which reads as "cannot say"
    // rather than as an idle machine.
    readonly property real loadAverage: Number(root.detail("loadAverage", 0))
    readonly property int loadCpuCount: Number(root.detail("cpuCount", 0))
    readonly property real loadPerCpu: root.loadCpuCount > 0 ? root.loadAverage / root.loadCpuCount : -1

    // Two decimals, the way uptime(1) and /proc/loadavg report it - this is a figure that is
    // compared against 1, so the fraction is the whole of what it says.
    function loadText() {
        if (root.loadAverage < 0) return "—"
        return root.loadAverage.toFixed(2)
    }

    function loadTrend() {
        // Not "idle": the manager stores zero both for a machine with nothing to do and for a
        // heartbeat that carried no reading at all, so this cannot promise which one it is.
        if (root.loadAverage <= 0) return "idle, or not reported"
        if (root.loadPerCpu < 0) return "one-minute average"
        if (root.loadPerCpu >= 1) return root.loadPerCpu.toFixed(2) + " per CPU · saturated"
        return root.loadPerCpu.toFixed(2) + " per CPU"
    }

    function loadColor() {
        if (root.loadAverage <= 0 || root.loadPerCpu < 0) return "#9aa1ac"
        if (root.loadPerCpu >= 1) return "#ff6b6b"
        if (root.loadPerCpu >= 0.7) return "#ffb545"
        return "#4cd97b"
    }

    function nodeState() {
        if (!root.node || root.node.name === undefined) return "—"
        // Quiet first: a drained node that has also stopped renewing is a problem rather than a
        // decision, and reading it as DRAINED would make it look intended.
        if (!root.live) return "QUIET"
        if (root.drained) return "DRAINED"
        return "READY"
    }

    function nodeStateColor() {
        const state = root.nodeState()
        if (state === "READY") return "#4cd97b"
        if (state === "DRAINED") return "#ffb545"
        if (state === "QUIET") return "#ff6b6b"
        return "#9aa1ac"
    }

    // "all" for a node that serves every namespace of its account, and a dash for a server too old to
    // say, as in the table this page is opened from.
    function namespaceText() {
        if (String(root.detail("region", "")).length === 0) return "—"
        return String(root.detail("namespace", "")).length > 0 ? root.detail("namespace", "") : "all"
    }

    // "linux-x86_64". Either half may be missing - a worker older than the fields reports neither -
    // and then only the other is shown, since "linux-" reads as truncated rather than absent.
    function platformText() {
        const os = String(root.detail("os", "")).trim()
        const arch = String(root.detail("arch", "")).trim()
        if (os.length === 0 && arch.length === 0) return "—"
        if (os.length === 0) return arch
        if (arch.length === 0) return os
        return os + "-" + arch
    }

    // What placement matches an application's nodeLabels against, which is not the "labels" field
    // alone: the master adds the os and arch the worker reported, over any configured label of the
    // same name (Controller::placementLabels). Shown merged so that "os=windows" on an application
    // can be checked against what is on this page.
    readonly property var placementLabels: {
        const merged = Object.assign({}, root.detail("labels", null) || {})
        for (const key of root.reportedKeys) merged[key] = String(root.detail(key, ""))
        return merged
    }

    // The keys the worker reported rather than an operator configured.
    readonly property var reportedKeys: ["os", "arch"].filter(k => String(root.detail(k, "")).trim().length > 0)

    readonly property var labelKeys: Object.keys(root.placementLabels).sort()

    // Configured labels placement does not use, because the reported value of the same name wins.
    // Almost always a configuration copied from another host, and worth saying so.
    readonly property var overriddenLabels: {
        const configured = root.detail("labels", null) || {}
        return root.reportedKeys
            .filter(k => configured[k] !== undefined && configured[k] !== root.placementLabels[k])
            .map(k => k + "=" + configured[k])
    }

    function refresh() {
        if (!root.loggedIn || root.nodeName.length === 0)
            return
        root.error = ""
        eapClient.fetchNode(root.nodeRef)
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    // Another node: what was read about the last one is not about this. Opening a node goes through
    // hidden-to-visible, so the refresh is for one changing underneath a page already on screen.
    onNodeRefChanged: {
        root.loaded = null
        if (visible) refresh()
    }

    Connections {
        target: eapClient

        function onNodeLoaded(node, details) {
            if (node !== root.nodeRef) return
            root.loaded = details
            root.error = ""
        }
        function onNodeLoadFailed(node, message) {
            if (node !== root.nodeRef) return
            // The server's own wording, which for a name that is not registered says so plainly.
            // Not cleared from the screen: the last reading is still what this page was opened
            // with, and the message above it says it is no longer current.
            root.error = message
        }
        function onNodeDeleted(node) {
            if (node !== root.nodeRef) return
            root.deleting = false
            root.back()
        }
        function onNodeDeleteFailed(message) {
            root.deleting = false
            root.error = message
        }
        function onNodeDrainChanged(node, drained) {
            if (node !== root.nodeRef) return
            root.draining = false
            // Said in full, because "drained" is narrower than it reads: what stops is placement.
            root.actionNote = drained
                ? "Drained: nothing new is placed here. What this node already runs keeps running and its "
                  + "leases keep renewing - instances leave only as they are replaced."
                : "Back in service: instances can be placed here again."
            root.refresh()
        }
        function onNodeDrainFailed(message) {
            root.draining = false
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
                leaf: root.nodeName
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.nodeName
                    subtitle: "Registered by " + root.detail("principal", "—")
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 12

                    Button {
                        text: root.drained ? "Put Back In Service" : "Drain"
                        highlighted: true
                        Material.theme: Material.Dark
                        // Draining is the cautious direction and undraining the restorative one, so
                        // only the first is coloured as a change worth thinking about.
                        Material.accent: root.drained ? "#4cd97b" : "#ffb545"
                        enabled: !root.draining && !root.deleting && root.nodeName.length > 0
                        onClicked: {
                            root.actionNote = ""
                            root.draining = true
                            eapClient.setNodeDrained(root.nodeRef, !root.drained)
                        }
                    }

                    Button {
                        text: "Delete Registration"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        enabled: !root.deleting && root.nodeName.length > 0
                        onClicked: deleteDialog.open()
                    }
                }
            }

            Text {
                width: parent.width
                visible: root.error.length > 0
                text: root.error
                color: "#ff6b6b"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            StatGrid {
                id: stats
                width: parent.width

                StatCard {
                    width: stats.cellWidth
                    title: "State"
                    value: root.nodeState()
                    trend: root.acceptsWork ? "takes new instances" : "nothing is placed here"
                    trendUp: root.acceptsWork
                    accent: root.nodeStateColor()
                }
                StatCard {
                    width: stats.cellWidth
                    title: "CPUs"
                    value: String(root.detail("cpuCount", 0))
                    // What placement actually uses it for, rather than "cores" - the figure only
                    // matters as the divisor.
                    trend: "load is divided by this"
                    trendUp: true
                    accent: "#4f8cff"
                }
                StatCard {
                    width: stats.cellWidth
                    title: "Memory"
                    // The machine's memory in use against what is installed - "64 GiB / 128 GiB" -
                    // with what applications are offered below it, which is what memory limits are
                    // admitted against and is less than the total by the worker's reserve.
                    value: Number(root.detail("memoryTotalMb", 0)) > 0
                           ? ResourceLimits.machineMemoryText(root.detail("memoryUsedMb", 0), root.detail("memoryTotalMb", 0))
                           : (Number(root.detail("memoryMb", 0)) > 0 ? ResourceLimits.memoryText(root.detail("memoryMb", 0)) : "—")
                    trend: {
                        const offered = Number(root.detail("memoryMb", 0))
                        const percent = ResourceLimits.machineMemoryPercent(root.detail("memoryUsedMb", 0), root.detail("memoryTotalMb", 0))
                        const parts = []
                        if (percent >= 0) parts.push(percent + "% in use")
                        if (offered > 0) parts.push(ResourceLimits.memoryText(offered) + " offered to applications")
                        return parts.length > 0 ? parts.join(" · ") : "not reported by this worker"
                    }
                    trendUp: {
                        const percent = ResourceLimits.machineMemoryPercent(root.detail("memoryUsedMb", 0), root.detail("memoryTotalMb", 0))
                        return percent >= 0 ? percent < 90 : Number(root.detail("memoryMb", 0)) > 0
                    }
                    accent: "#c56bff"
                }
                StatCard {
                    width: stats.cellWidth
                    title: "Load"
                    value: root.loadText()
                    // Per CPU rather than the raw figure repeated: 4.0 is a busy machine on two
                    // cores and a half-idle one on sixteen, and the card has already said the raw
                    // number above.
                    trend: root.loadTrend()
                    // Below saturation is the healthy direction; at or above it is not.
                    trendUp: root.loadPerCpu >= 0 && root.loadPerCpu < 1
                    accent: root.loadColor()
                }
                StatCard {
                    width: stats.cellWidth
                    title: "OS / Arch"
                    value: root.platformText()
                    trend: "what the worker was built for"
                    trendUp: root.platformText() !== "—"
                    accent: "#c56bff"
                }
                StatCard {
                    width: stats.cellWidth
                    title: "Last Seen"
                    value: DateFormat.format(root.detail("lastSeen", ""))
                    // The whole diagnosis when the state reads QUIET: a node that has gone is a
                    // node whose last renewal is old.
                    trend: root.live ? "renewing" : "has not renewed inside the lease"
                    trendUp: root.live
                    accent: root.live ? "#4cd97b" : "#ff6b6b"
                }
            }

            Rectangle {
                width: parent.width
                height: identityCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: identityCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Text { text: "Identity"; color: "white"; font.pixelSize: 15; font.bold: true }

                    Grid {
                        width: parent.width
                        columns: 3
                        columnSpacing: 24
                        rowSpacing: Density.space(16)

                        DetailField { width: (identityCol.width - 48) / 3; label: "Node"; value: root.nodeName; copyable: true }
                        // What it serves: only applications of these are placed here.
                        DetailField { width: (identityCol.width - 48) / 3; label: "Region"; value: root.detail("region", "") || "—" }
                        DetailField {
                            width: (identityCol.width - 48) / 3
                            label: "Account"
                            value: root.detail("accountId", "") || "—"
                            copyable: String(root.detail("accountId", "")).length > 0
                        }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Namespace"; value: root.namespaceText() }
                        DetailField {
                            width: (identityCol.width - 48) / 3
                            label: "IP address"
                            // Empty means the worker did not report one - it predates the field, or
                            // could not tell - which is not the same as a node with no address, so
                            // it reads as unknown rather than as a blank line.
                            value: String(root.detail("address", "")).length > 0
                                   ? root.detail("address", "") : "—"
                            // The one thing anyone does with it is paste it into ssh.
                            copyable: String(root.detail("address", "")).length > 0
                        }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Operating system"; value: root.detail("os", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Architecture"; value: root.detail("arch", "—") }
                        DetailField {
                            width: (identityCol.width - 48) / 3
                            label: "euclid version"
                            value: root.detail("version", "—")
                        }
                        DetailField { width: (identityCol.width - 48) / 3; label: "CPUs"; value: String(root.detail("cpuCount", 0)) }
                        DetailField {
                            width: (identityCol.width - 48) / 3
                            label: "Memory for applications"
                            value: Number(root.detail("memoryMb", 0)) > 0 ? ResourceLimits.memoryText(root.detail("memoryMb", 0)) : "— (not reported)"
                        }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Last seen"; value: DateFormat.format(root.detail("lastSeen", "")) }
                    }

                    // Its own row, and worth its own line: the name belongs to whoever registered
                    // it first, so this is also what says a second worker cannot take the name over
                    // and inherit the instances running under it.
                    DetailField { width: identityCol.width; label: "Registered by"; value: root.detail("principal", "—"); copyable: true }

                    Text {
                        width: parent.width
                        text: "Everything above is the worker's own account of itself, replaced on every registration. "
                              + "A worker that restarts re-registers under the same name and picks up the instances it "
                              + "already had, which is what makes a restart cheap rather than a re-placement."
                        color: "#6b7280"
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: applicationsCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: applicationsCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Text {
                        text: "Applications (" + root.applications.length + ")"
                        color: "white"
                        font.pixelSize: 15
                        font.bold: true
                    }

                    Text {
                        width: parent.width
                        text: "What this node is holding slots for, read off the placements themselves rather than off "
                              + "what each application is allowed to run on. A slot is this node's whether or not the "
                              + "process in it is up, which is why both numbers are given."
                        color: "#6b7280"
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        visible: root.applications.length === 0
                        // Not a fault, and not the same as a node that cannot take work: a live node
                        // simply has nothing placed on it yet, and a drained one has had its slots
                        // leave as they were replaced.
                        text: root.acceptsWork
                              ? "Nothing is placed here yet."
                              : "Nothing is placed here. " + root.nodeState().charAt(0) + root.nodeState().slice(1).toLowerCase()
                                + " nodes are not given new instances."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    Repeater {
                        model: root.applications

                        delegate: Item {
                            id: placement
                            required property var modelData

                            width: parent.width
                            height: Math.max(placementName.implicitHeight, placementCount.implicitHeight)

                            Column {
                                id: placementName
                                anchors.left: parent.left
                                anchors.right: placementCount.left
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Density.space(2)

                                Text {
                                    width: parent.width
                                    text: placement.modelData.applicationId
                                    color: "white"
                                    font.pixelSize: 13
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    // The pool name first: on this machine the data directory, the
                                    // log channel and the processes are all called that, not what
                                    // the application is defined as.
                                    text: placement.modelData.runtimeName
                                          + (String(placement.modelData["namespace"]).length > 0
                                             ? "  ·  " + placement.modelData["namespace"] : "")
                                          + "  ·  " + placement.modelData.runtime
                                    color: "#6b7280"
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                id: placementCount
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: placement.modelData.running + " / " + placement.modelData.instances + " running"
                                // Amber rather than red for a slot that is not serving: it may be
                                // starting, and the application's own page is where the instance
                                // states that say which are.
                                color: Number(placement.modelData.running) === Number(placement.modelData.instances)
                                       ? "#4cd97b" : "#ffb545"
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: labelsCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: labelsCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Text { text: "Labels"; color: "white"; font.pixelSize: 15; font.bold: true }

                    Text {
                        width: parent.width
                        text: "What an application's placement constraints are matched against: a node says what it is "
                              + "and an application says what it needs. Free-form on purpose - euclid has no opinion "
                              + "about what \"gpu\" means. The highlighted os and arch are reported by the worker "
                              + "itself rather than configured, and win over a configured label of the same name."
                        color: "#6b7280"
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        visible: root.labelKeys.length === 0
                        // Not a fault: a node with no labels is matched by any placement that names
                        // none, which is most of them.
                        text: "No labels. Only applications that name no placement constraints are put here."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    Flow {
                        width: parent.width
                        spacing: 8

                        Repeater {
                            model: root.labelKeys

                            delegate: Rectangle {
                                id: labelChip
                                required property string modelData
                                // Accented the way the OS / Arch card is, since that is where the value comes from.
                                readonly property bool reported: root.reportedKeys.indexOf(modelData) >= 0

                                radius: 8
                                color: reported ? "#33274a" : "#2c3648"
                                border.color: reported ? "#c56bff" : "transparent"
                                border.width: reported ? 1 : 0
                                height: Density.row(26)
                                width: labelChipText.implicitWidth + 20

                                Text {
                                    id: labelChipText
                                    anchors.centerIn: parent
                                    text: labelChip.modelData + "=" + root.placementLabels[labelChip.modelData]
                                    color: "#c4c9d1"
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        visible: root.overriddenLabels.length > 0
                        text: "⚠  Configured " + root.overriddenLabels.join(", ") + " is ignored: placement uses what "
                              + "the worker reported. Remove it from euclid.worker.labels on this node."
                        color: "#ffb545"
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                    }
                }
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
                text: "QUIET means the worker has not renewed inside the lease period - which does not by itself mean "
                      + "its processes have stopped, so euclid does not re-place them on that alone. The applications "
                      + "above are what the manager has placed here; a QUIET node may still be running every one of "
                      + "them."
            }
        }
    }

    // Worth a confirmation less for the damage it does than for the damage it does not: an operator
    // reaching for "delete" on a node they want gone is reaching for the wrong thing, and the
    // dialog is the only place that can say so before it is clicked.
    Dialog {
        id: deleteDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deleteDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(8)

                Text { text: "Delete Registration"; color: "white"; font.pixelSize: 18; font.bold: true }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    text: "Removes the record of \"" + root.nodeName + "\", freeing the name for another principal to "
                          + "register under. The name is bound to whoever claimed it first, and that binding is what "
                          + "stops one worker inheriting another's instances and credentials - so giving it away is a "
                          + "deliberate act."
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#ffb545"
                    font.pixelSize: 12
                    // Only while the worker is still there, because that is when this does not do
                    // what it looks like it does.
                    visible: root.live
                    text: "⚠  This node is still renewing. Deleting the registration does not stop it: the leases are "
                          + "left alone and the worker registers again on its next renewal. To retire a node, drain "
                          + "it and then stop the worker."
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
                    onClicked: deleteDialog.close()
                }

                Button {
                    text: "Delete"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    enabled: !root.deleting
                    onClicked: {
                        root.deleting = true
                        deleteDialog.close()
                        eapClient.deleteNode(root.nodeRef)
                    }
                }
            }
        }
    }
}
