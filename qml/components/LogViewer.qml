import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// An application's live log - the details page's Logs panel, and the same view in a window of its
// own once detached. Self-contained: it holds what it shows and follows through LogStreamClient,
// so a detached window keeps following while the page it came from is left.
//
// Each view holds a watch of its own on LogStreamClient's one connection - the panel and any number
// of detached windows follow side by side. A view can hand its watch to another without
// reconnecting - adoptFrom() / release() - which is how detaching works.
Item {
    id: root

    property string applicationId: ""
    // The pool the details page shows: [{instanceId, host, state, ...}] - the picker's list before
    // Follow is pressed. A detached window gets a copy, and keeps it when the page moves on.
    property var instances: []
    property bool loggedIn: false
    // In a window of its own: the list fills the height there is, the title names the application,
    // and there is no Detach button.
    property bool detached: false

    signal detachRequested()

    // ── State ──
    property bool following: false
    // This view's watch on LogStreamClient, while following.
    property string watchId: ""
    // The gateway has accepted the watch - "live" - as opposed to still subscribing.
    property bool acknowledged: false
    property var entries: []
    property var targets: []
    property string instance: ""
    property int backlog: 200
    property string filter: ""
    property bool autoScroll: true
    // Why the last watch was refused, until the next Follow.
    property string failure: ""
    // What the view keeps. Enough to scroll back through a burst; the server keeps the rest.
    readonly property int maxEntries: 5000

    function start() {
        if (root.watchId.length > 0) logStreamClient.stop(root.watchId)
        root.entries = []
        root.clearSelection()
        root.targets = []
        root.acknowledged = false
        root.failure = ""
        root.watchId = logStreamClient.watch(root.applicationId, root.instance, root.backlog)
        root.following = true
    }
    function stop() {
        if (root.watchId.length > 0) logStreamClient.stop(root.watchId)
        root.watchId = ""
        root.following = false
        root.acknowledged = false
    }
    // Gives the watch up without ending it - the view adopting it carries on with it.
    function release() {
        root.watchId = ""
        root.following = false
        root.acknowledged = false
    }
    // Takes over another view: what it shows, how it is set, and its stream, mid-flight.
    function adoptFrom(other) {
        root.applicationId = other.applicationId
        root.instances = other.instances.slice()
        root.entries = other.entries.slice()
        root.targets = other.targets.slice()
        root.instance = other.instance
        root.backlog = other.backlog
        root.filter = other.filter
        filterField.text = other.filter
        root.autoScroll = other.autoScroll
        root.watchId = other.watchId
        root.acknowledged = other.acknowledged
        root.following = other.following
    }
    function reset() {
        root.stop()
        root.entries = []
        root.clearSelection()
        root.targets = []
        root.instance = ""
    }

    // ── Row selection ──
    // By line, not by position: every line gets a sequence number when it arrives (`seq`), and the
    // selection is a set of those - so it stays on the same lines while new ones arrive, old ones
    // are trimmed off the top, or the filter hides some. Click selects one, Ctrl+click toggles,
    // Shift+click or a drag selects a range; Ctrl+A, Ctrl+C and Escape on the list.
    property int nextSeq: 1
    property var selection: ({})
    property int selectionCount: 0
    property int anchorSeq: -1

    function isSelected(seq) { return root.selection[seq] === true }
    function clearSelection() {
        root.selection = ({})
        root.selectionCount = 0
        root.anchorSeq = -1
    }
    function setSelection(map) {
        root.selection = map
        root.selectionCount = Object.keys(map).length
    }
    function selectRange(fromIndex, toIndex, additive) {
        const lo = Math.max(0, Math.min(fromIndex, toIndex))
        const hi = Math.min(root.visibleEntries.length - 1, Math.max(fromIndex, toIndex))
        const map = additive ? Object.assign({}, root.selection) : {}
        for (let i = lo; i <= hi; ++i) map[root.visibleEntries[i].seq] = true
        root.setSelection(map)
    }
    function indexOfSeq(seq) { return root.visibleEntries.findIndex(e => e.seq === seq) }
    function clickRow(index, modifiers) {
        const seq = root.visibleEntries[index].seq
        if ((modifiers & Qt.ShiftModifier) && root.anchorSeq >= 0 && root.indexOfSeq(root.anchorSeq) >= 0) {
            root.selectRange(root.indexOfSeq(root.anchorSeq), index, (modifiers & Qt.ControlModifier) !== 0)
            return
        }
        if (modifiers & Qt.ControlModifier) {
            const map = Object.assign({}, root.selection)
            if (map[seq]) delete map[seq]
            else map[seq] = true
            root.setSelection(map)
        } else {
            const only = {}
            only[seq] = true
            root.setSelection(only)
        }
        root.anchorSeq = seq
    }
    function selectAllVisible() { root.selectRange(0, root.visibleEntries.length - 1, false) }
    function lineText(e) {
        return (e.timestamp || "") + " " + root.levelTag(e.level) + " " + root.shortInstance(e.instanceId) + " " + e.message
    }
    // The selected lines in the order they appear, or - nothing selected - everything visible.
    function copyLines() {
        const lines = root.selectionCount > 0 ? root.visibleEntries.filter(e => root.selection[e.seq])
                                              : root.visibleEntries
        if (lines.length === 0) return
        clipboard.text = lines.map(root.lineText).join("\n")
        clipboard.selectAll()
        clipboard.copy()
    }

    readonly property var visibleEntries: root.filter.length === 0 ? root.entries
        : root.entries.filter(e => TextMatch.matches(e.message, root.filter, "contains", true))

    function levelColor(level) {
        const l = String(level || "").toLowerCase()
        if (l === "error" || l === "fatal" || l === "critical") return "#ff6b6b"
        if (l === "warning" || l === "warn") return "#ffb545"
        if (l === "debug" || l === "trace") return "#6b7280"
        return "#c4c9d1"
    }
    // The level as a fixed-width tag, so the messages after it line up whatever the level - the
    // colour says it at a glance, the word says it in a copy pasted elsewhere.
    function levelTag(level) {
        const l = String(level || "").toLowerCase()
        const word = l === "warning" ? "WARN" : l === "critical" ? "FATAL" : (l.length > 0 ? l.toUpperCase() : "-")
        return (word + "     ").substring(0, 5)
    }
    // What tells one instance from another: an id is "<runtime name>-<uuid>", so its first eight
    // characters are the runtime name every instance shares. The uuid's first block differs; an id
    // of another shape is shown up to its last twenty characters.
    function shortInstance(id) {
        if (!id) return ""
        const uuid = String(id).match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
        if (uuid) return uuid[0].substring(0, 8)
        return id.length > 20 ? id.substring(id.length - 20) : id
    }
    // The picker's instances: the pool - there before Follow is pressed - joined with what the
    // gateway reported for the watch, which adds reachability and any instance the pool has not
    // listed yet.
    readonly property var instanceChoices: {
        const byId = {}
        const list = []
        for (const i of root.instances) {
            if (!i || !i.instanceId) continue
            const entry = { instanceId: i.instanceId, host: i.host || "", state: i.state || "", available: true }
            byId[i.instanceId] = entry
            list.push(entry)
        }
        for (const t of root.targets) {
            const known = byId[t.instanceId]
            if (known) {
                known.available = t.available !== false
                if (!known.host && t.host) known.host = t.host
                continue
            }
            list.push({ instanceId: t.instanceId, host: t.host || (t.node ? "" : "manager"), state: "",
                        available: t.available !== false })
        }
        return list
    }

    Connections {
        target: logStreamClient
        enabled: root.following && root.watchId.length > 0
        // Also after a reconnect, when the watch is subscribed again and its backlog sent again:
        // the view starts over from it rather than showing the lines twice.
        function onWatching(watchId, applicationId, targets) {
            if (watchId !== root.watchId) return
            root.targets = targets
            root.entries = []
        root.clearSelection()
            root.acknowledged = true
        }
        function onLogsReceived(watchId, applicationId, instanceId, node, host, backlog, entries) {
            if (watchId !== root.watchId) return
            const tagged = entries.map(e => Object.assign({ instanceId: instanceId, node: node, host: host,
                                                            seq: root.nextSeq++ }, e))
            const all = root.entries.concat(tagged)
            root.entries = all.length > root.maxEntries ? all.slice(all.length - root.maxEntries) : all
        }
        function onWatchFailed(watchId, message) {
            if (watchId !== root.watchId) return
            root.watchId = ""
            root.following = false
            root.acknowledged = false
            root.failure = message
        }
    }

    implicitHeight: col.implicitHeight

    Column {
        id: col
        anchors.fill: parent
        spacing: Density.space(12)

        // Tall enough for the controls on the right, the title centred against them.
        Item {
            id: header
            width: parent.width
            height: Math.max(titleRow.implicitHeight, controlsRow.implicitHeight)

            Row {
                id: titleRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Text {
                    text: root.detached ? "Logs - " + root.applicationId : "Logs"
                    color: "white"
                    font.pixelSize: 15
                    font.bold: true
                }
                Rectangle {
                    width: 8; height: 8; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.following
                    color: root.acknowledged && logStreamClient.state === "live" ? "#4cd97b" : "#ffb545"
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.following || root.failure.length > 0
                    font.pixelSize: 12
                    // An instance whose worker is not connected sends nothing - said, so its silence
                    // is not read as a quiet application.
                    readonly property int unavailable: root.targets.filter(t => t.available === false).length
                    color: root.failure.length > 0 ? "#ff6b6b"
                           : (unavailable > 0 && root.acknowledged ? "#ffb545" : "#9aa1ac")
                    text: root.failure.length > 0
                          ? "refused - " + root.failure
                          : root.acknowledged && logStreamClient.state === "live"
                            ? "live · " + root.targets.length + " instance(s)"
                              + (unavailable > 0 ? " · " + unavailable + " not reachable (worker not connected)" : "")
                            : logStreamClient.state === "live" ? "subscribing..."
                              : logStreamClient.state + (logStreamClient.lastError.length > 0 ? " - " + logStreamClient.lastError : "")
                }
            }

            Row {
                id: controlsRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                ComboBox {
                    id: instanceCombo
                    // Wide enough for the instance and its host; the list grows to its longest
                    // entry, right-aligned so a wider one stays inside the window.
                    width: 300
                    height: 36
                    anchors.verticalCenter: parent.verticalCenter
                    popup.width: Math.max(width, popupWidthHint.width + 48)
                    popup.x: width - popup.width
                    model: ["All instances"].concat(root.instanceChoices.map(c => root.shortInstance(c.instanceId)
                                                                     + (c.host ? "  ·  " + c.host : "")
                                                                     + (c.state && c.state !== "RUNNING" ? "  ·  " + c.state : "")
                                                                     + (c.available === false ? "  (not reachable)" : "")))
                    currentIndex: root.instance === "" ? 0
                                  : Math.max(0, root.instanceChoices.findIndex(c => c.instanceId === root.instance) + 1)
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    TextMetrics {
                        id: popupWidthHint
                        font: instanceCombo.font
                        text: instanceCombo.model.reduce((a, b) => String(b).length > String(a).length ? b : a, "")
                    }
                    onActivated: (index) => {
                        root.instance = index === 0 ? "" : root.instanceChoices[index - 1].instanceId
                        if (root.following) root.start()
                    }
                }
                ComboBox {
                    width: 120
                    height: 36
                    anchors.verticalCenter: parent.verticalCenter
                    model: ["100 lines", "200 lines", "500 lines", "2000 lines"]
                    currentIndex: Math.max(0, [100, 200, 500, 2000].indexOf(root.backlog))
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onActivated: (index) => {
                        root.backlog = [100, 200, 500, 2000][index]
                        if (root.following) root.start()
                    }
                    ToolTip.visible: hovered
                    ToolTip.delay: 500
                    ToolTip.text: "History shown when following starts, per instance"
                }
                Button {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.following ? "Stop" : "Follow"
                    highlighted: !root.following
                    flat: root.following
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: root.loggedIn && root.applicationId.length > 0
                    onClicked: root.following ? root.stop() : root.start()
                }
                Button {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !root.detached
                    text: "⧉"
                    flat: true
                    font.pixelSize: 16
                    Material.theme: Material.Dark
                    onClicked: root.detachRequested()
                    ToolTip.visible: hovered
                    ToolTip.delay: 400
                    ToolTip.text: "Detach - move this log into a window of its own, which keeps following while you move "
                                  + "around. Detach as many as you like."
                }
            }
        }

        Row {
            id: filterRow
            width: parent.width
            height: 36
            spacing: 8
            visible: root.detached || root.entries.length > 0 || root.following

            TextField {
                id: filterField
                width: parent.width - 3 * 8 - autoScrollCheck.width - copyButton.width - clearButton.width
                height: parent.height
                placeholderText: "Filter lines..."
                Material.accent: "#4f8cff"
                selectByMouse: true
                onTextChanged: root.filter = text
            }
            CheckBox {
                id: autoScrollCheck
                height: parent.height
                anchors.verticalCenter: filterField.verticalCenter
                text: "Follow tail"
                checked: root.autoScroll
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                onToggled: {
                    root.autoScroll = checked
                    // Ticking it jumps to the newest line straight away, rather than waiting for
                    // the next one to arrive.
                    if (checked) Qt.callLater(list.positionViewAtEnd)
                }
            }
            Button {
                id: copyButton
                height: parent.height
                anchors.verticalCenter: filterField.verticalCenter
                // The selection when there is one, else everything the filter leaves.
                text: root.selectionCount > 0 ? "Copy " + root.selectionCount : "Copy"
                flat: true
                Material.theme: Material.Dark
                enabled: root.visibleEntries.length > 0
                onClicked: root.copyLines()
            }
            Button {
                id: clearButton
                height: parent.height
                anchors.verticalCenter: filterField.verticalCenter
                text: "Clear"
                flat: true
                Material.theme: Material.Dark
                enabled: root.entries.length > 0
                onClicked: {
                    root.entries = []
                    root.clearSelection()
                }
            }
        }

        TextEdit { id: clipboard; visible: false }

        Rectangle {
            width: parent.width
            // In a window: whatever height is left. On the page: a fixed block, so the page below
            // stays where it was.
            height: root.detached
                    ? Math.max(120, root.height - header.height - filterRow.height - footnote.height - 3 * col.spacing)
                    : 360
            radius: 8
            color: "#14161b"
            border.color: "#2c313c"
            border.width: 1
            visible: root.detached || root.entries.length > 0 || root.following

            ListView {
                id: list
                anchors.fill: parent
                anchors.margins: 8
                clip: true
                model: root.visibleEntries
                boundsBehavior: Flickable.StopAtBounds
                // A drag over the rows selects them rather than scrolling the list - the rows' own
                // MouseArea keeps its press (preventStealing); the wheel and scroll bar scroll.
                activeFocusOnTab: true
                Keys.onPressed: (event) => {
                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_A) {
                        root.selectAllVisible()
                        event.accepted = true
                    } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C) {
                        root.copyLines()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Escape && root.selectionCount > 0) {
                        root.clearSelection()
                        event.accepted = true
                    }
                }
                ScrollBar.vertical: ScrollBar {}
                // Scrolling up stops the view chasing new lines; back at the bottom, it follows.
                onMovementEnded: root.autoScroll = atYEnd
                onCountChanged: if (root.autoScroll) Qt.callLater(list.positionViewAtEnd)

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool selected: root.isSelected(modelData.seq)
                    width: list.width - 12
                    height: lineText.implicitHeight + 2
                    color: row.selected ? "#2c3648" : "transparent"

                    Text {
                        id: lineText
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        wrapMode: Text.WrapAnywhere
                        font.family: "monospace"
                        font.pixelSize: 12
                        textFormat: Text.PlainText
                        color: root.levelColor(row.modelData.level)
                        text: (row.modelData.timestamp ? DateFormat.format(row.modelData.timestamp) + "  " : "")
                              + root.levelTag(row.modelData.level) + " "
                              + (root.targets.length > 1 || root.instance === "" && row.modelData.instanceId
                                 ? "[" + root.shortInstance(row.modelData.instanceId) + "] " : "")
                              + (row.modelData.stream === "stderr" ? "! " : "")
                              + row.modelData.message
                    }

                    // Click, Ctrl/Shift+click, and a drag across rows - see clickRow(). The press
                    // stays with this row while dragging; the row under the pointer is found by
                    // mapping into the list, so a drag selects from here to wherever it is.
                    MouseArea {
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: (mouse) => {
                            list.forceActiveFocus()
                            root.clickRow(row.index, mouse.modifiers)
                        }
                        onPositionChanged: (mouse) => {
                            if (!pressed) return
                            const p = mapToItem(list.contentItem, mouse.x, mouse.y)
                            const at = list.indexAt(10, p.y)
                            if (at >= 0 && root.anchorSeq >= 0) {
                                root.autoScroll = false
                                root.selectRange(root.indexOfSeq(root.anchorSeq), at, (mouse.modifiers & Qt.ControlModifier) !== 0)
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: list.count === 0
                    color: "#6b7280"
                    font.pixelSize: 12
                    text: !root.following ? "Press Follow to see this application's output."
                          : root.filter.length > 0 && root.entries.length > 0 ? "No line matches the filter."
                          : root.acknowledged ? "No output yet - waiting for lines." : "Connecting..."
                }
            }
        }

        Text {
            id: footnote
            width: parent.width
            wrapMode: Text.WordWrap
            color: "#6b7280"
            font.pixelSize: 11
            text: "Live from wherever the instances run - the manager's own host or a worker node - relayed by the "
                  + "gateway. The view keeps the last " + root.maxEntries + " lines; stderr lines are marked with \"!\". "
                  + "The instances are the ones running when Follow was pressed - after a restart or scale-up, press "
                  + "Stop and Follow to include new ones."
        }
    }
}
