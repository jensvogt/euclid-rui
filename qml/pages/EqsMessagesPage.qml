import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string queueErn: ""
    property string queueName: ""

    property string prefix: ""
    property int pageIndex: 0
    property int pageSize: 10
    property string sortKey: "created"
    property bool sortAscending: true

    property var allMessages: []
    property int totalMessages: 0
    // How much of each queue the merged view takes. It has to bound it somehow - every queue is
    // fetched in full before anything can be sorted across them - and this is what it has always
    // taken.
    readonly property int mergedFetchLimit: 200
    property var queueLookup: ({})
    property var pendingQueueErns: []
    property bool loading: false
    property string error: ""
    // What the last purge did. Kept on the page because a background purge is not finished when it
    // is acknowledged: the list below goes on shrinking for as long as it takes.
    property string actionNote: ""
    property string lastUpdatedText: "—"

    // One queue is paged by the server: the page on screen is the page that was asked for. The
    // "all queues" view cannot be - it merges one list per queue, and no single query spans them -
    // so there the window still fetches a bounded block per queue and slices it itself.
    readonly property bool singleQueue: root.queueErn.length > 0

    // How the filter text matches a message ID - the table's match type, applied here because the
    // messages are filtered in the client.
    property string matchType: "prefix"

    readonly property var filteredMessages: prefix.length === 0
        ? allMessages
        : allMessages.filter(function (m) { return TextMatch.matches(m.messageId, prefix, root.matchType, true) })

    readonly property var sortedMessages: {
        let arr = filteredMessages.slice()
        const key = root.sortKey
        const dir = root.sortAscending ? 1 : -1
        arr.sort(function (a, b) {
            const av = key === "size" ? root.byteLength(a.body) : a[key]
            const bv = key === "size" ? root.byteLength(b.body) : b[key]
            if (av === bv) return 0
            return (av < bv ? -1 : 1) * dir
        })
        return arr
    }
    // Already one page's worth when the server did the paging, so it is only sliced in the merged
    // view. The prefix filter still applies either way, and in the paged view it can only match
    // what this page holds - "list-messages" takes no prefix, so there is nothing to ask for.
    readonly property var pageRows: root.singleQueue
        ? root.filteredMessages
        : root.sortedMessages.slice(pageIndex * pageSize, (pageIndex + 1) * pageSize)

    // Only in the merged view: each queue is asked for a bounded block there, so a busy queue holds
    // far more than the table can page through, and the header count and the table's own footer
    // would otherwise look like two answers to the same question. The paged view needs no such
    // note - it shows one page of a total it states.
    readonly property string loadedNote: !root.singleQueue && root.totalMessages > root.allMessages.length
        ? " Loaded " + root.allMessages.length + " of them." : ""

    readonly property var columns: {
        let cols = [
            {
                title: "Message ID",
                key: "messageId",
                fill: true,
                tooltip: "The message's own identifier, assigned when it was sent."
            },
            {
                title: "Content Type",
                key: "contentType",
                tooltip: "What the sender said the body is, carried through untouched."
            },
            {
                title: "Status",
                key: "status",
                tooltip: "AVAILABLE: can be received now.\n"
                         + "INVISIBLE: received by a consumer and not yet deleted. It comes back on "
                         + "its own when the visibility timeout runs out.\n"
                         + "DELAYED: sent with a delay that has not passed yet.",
                colorFor: function (v) { return root.statusColor(v) }
            },
            {
                title: "Priority",
                key: "priority",
                tooltip: "The order the queue hands messages out in: HIGH before MEDIUM before LOW. "
                         + "Set per message when it is sent, falling back to the queue's default.",
                colorFor: function (v) { return root.priorityColor(v) }
            },
            {
                title: "Size",
                key: "size",
                tooltip: "The size of the message body.",
                formatter: function (v) { return SizeFormat.format(v) }
            },
            {
                title: "Created",
                key: "created",
                tooltip: "When the message was sent to the queue.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            {
                title: "Modified",
                key: "modified",
                tooltip: "When the message last changed - a receive that made it invisible counts.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            { title: "QueueErn", key: "queueErn", hidden: true },
            { title: "MessageErn", key: "ern", hidden: true }
        ]
        return cols
    }

    signal back()
    signal openMessageDetails(string messageErn, string messageId, string queueName, var details)

    // In the single-queue view every row belongs to root.queueName; in the aggregate "all
    // queues" view rows can belong to any queue, so look the name up by the row's own queueErn.
    function queueNameFor(row) {
        if (root.queueErn.length > 0)
            return root.queueName
        return root.queueLookup[row.queueErn] || "—"
    }

    function statusColor(status) {
        if (status === "AVAILABLE") return "#4cd97b"
        if (status === "DELAYED") return "#ffb545"
        if (status === "INVISIBLE") return "#4f8cff"
        return "#9aa1ac"
    }

    function priorityColor(status) {
        if (status === "HIGH") return "#d94c4c"
        if (status === "MEDIUM") return "#ffb545"
        if (status === "LOW") return "#4f8cff"
        return "#9aa1ac"
    }

    function byteLength(str) {
        if (!str)
            return 0
        let bytes = 0
        for (let i = 0; i < str.length; i++) {
            const code = str.charCodeAt(i)
            if (code <= 0x7f) bytes += 1
            else if (code <= 0x7ff) bytes += 2
            else if (code >= 0xd800 && code <= 0xdbff) { bytes += 4; i++ }
            else bytes += 3
        }
        return bytes
    }

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view messages."
            return
        }
        allMessages = []
        // Recounted from the answers below, so a previous visit's number is not still on screen
        // while this one loads.
        totalMessages = 0
        queueLookup = {}
        pendingQueueErns = []
        error = ""
        loading = true
        if (root.singleQueue) {
            // What this refresh is waiting for. One queue rather than a list of them, but the same
            // bookkeeping: it is what tells an answer meant for this refresh from one that is not.
            root.pendingQueueErns = [root.queueErn]
            eqsClient.fetchMessages(root.queueErn, root.pageIndex, root.pageSize,
                                    root.sortKey, root.sortAscending ? "asc" : "desc")
        } else {
            eqsClient.fetchQueues("", 0, 100)
        }
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    // Page one of the queue just opened, not whatever page the previous view was on.
    onQueueErnChanged: {
        root.pageIndex = 0
        if (visible) refresh()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default: a table that reloads while it is being read
        // moves rows out from under the pointer. See AppSettings::liveListUpdates().
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0
                 && root.visible && root.loggedIn
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: eqsClient
        function onQueuesLoaded(list, total) {
            if (!root.loading || root.queueErn.length > 0)
                return
            if (list.length === 0) {
                root.loading = false
                root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
                return
            }
            let lookup = {}
            let erns = []
            for (let i = 0; i < list.length; i++) {
                lookup[list[i].ern] = list[i].name
                erns.push(list[i].ern)
            }
            root.queueLookup = lookup
            root.pendingQueueErns = erns
            for (let i = 0; i < list.length; i++)
                eqsClient.fetchMessages(list[i].ern, 0, root.mergedFetchLimit)
        }
        function onQueuesFailed(message) {
            if (!root.loading || root.queueErn.length > 0)
                return
            root.loading = false
            root.error = message
        }
        function onQueuePurged(queueErn, async, messages) {
            if (queueErn !== root.queueErn) return
            root.actionNote = async
                ? "Purging " + messages + " message(s) in the background. The queue empties as it goes, and "
                  + "anything sent meanwhile stays."
                : "Queue purged."
        }
        // An answer is taken only if this refresh asked for it and has not already had it.
        //
        // "messagesLoaded" is a signal on the client, not a reply to a caller: every page that
        // listens sees every answer, including the ones a previous visit to this page asked for. The
        // merged view alone fires one request per queue - thirty of them, 200 rows each - and those
        // land long after the user has opened a single queue. Appending whatever arrived, which is
        // what this used to do, put another queue's messages under this queue's heading, in arrival
        // order, and inflated the total the pager counts pages from: the symptoms being a list that
        // is suddenly longer than a page, sorted by nothing in particular.
        //
        // Dropping the ern from the pending list as it is consumed also settles the other half of
        // it: two refreshes in flight at once - a purge answers immediately and re-reads, and the
        // auto-refresh timer does not stop to ask - produce two answers for the same queue, and only
        // the first is now taken.
        function onMessagesLoaded(ern, list, total) {
            if (!root.loading || root.pendingQueueErns.indexOf(ern) < 0)
                return
            root.pendingQueueErns = root.pendingQueueErns.filter(function (e) { return e !== ern })

            root.allMessages = root.allMessages.concat(list)
            // What the queue holds, which is not what was loaded: the merged view asks each queue
            // for its first 200, while "total" is the server's own count of the whole queue. The
            // header says how many there are; the table's own footer says how many are in hand.
            root.totalMessages += total

            if (root.pendingQueueErns.length === 0) {
                root.loading = false
                root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
            }
        }
        function onMessagesFailed(ern, message) {
            if (!root.loading || root.pendingQueueErns.indexOf(ern) < 0)
                return
            root.pendingQueueErns = root.pendingQueueErns.filter(function (e) { return e !== ern })
            root.error = message
            if (root.pendingQueueErns.length === 0)
                root.loading = false
        }

        function onMessagesReload() {
            // Hidden, this page has nothing to show a re-read to - and with no queue open its refresh
            // lists the queues unpaged, an answer the queue list page would take for its own.
            if (root.visible) refresh()
        }

        function onMessageSent(ern) {
            addMessageDialog.sending = false
            addMessageDialog.close()
        }
        function onMessageSendFailed(message) {
            addMessageDialog.sending = false
            addMessageDialog.errorText = message
        }
    }

    Dialog {
        id: addMessageDialog
        modal: true
        anchors.centerIn: parent
        width: 800
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool sending: false
        property string errorText: ""
        property var attributeRows: [{ key: "", value: "" }]
        property string selectedMessagePriority: "MEDIUM"

        function addAttributeRow() {
            let rows = attributeRows.slice()
            rows.push({ key: "", value: "" })
            attributeRows = rows
        }
        function removeAttributeRow(index) {
            let rows = attributeRows.slice()
            rows.splice(index, 1)
            if (rows.length === 0)
                rows.push({ key: "", value: "" })
            attributeRows = rows
        }
        function updateAttributeRow(index, field, value) {
            let rows = attributeRows.slice()
            rows[index] = Object.assign({}, rows[index])
            rows[index][field] = value
            attributeRows = rows
        }
        function buildAttributes() {
            let map = {}
            for (let i = 0; i < attributeRows.length; i++) {
                const k = attributeRows[i].key.trim()
                if (k.length > 0)
                    map[k] = attributeRows[i].value
            }
            return map
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            bodyField.text = ""
            errorText = ""
            sending = false
            attributeRows = [{ key: "", value: "" }]
            messagePriorityCombo.currentIndex = 1
            Qt.callLater(function () { tabBar.currentIndex = 0 })
            bodyField.forceActiveFocus()
        }

        contentItem: Column {
            id: dialogContent
            width: addMessageDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Add Message"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Send a new message to this queue."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Rectangle {
                width: parent.width
                height: 120
                radius: 10
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: Density.space(8)

                    // Queue details
                    Column {
                        width: parent.width
                        spacing: 1

                        Text { text: "Queue"; color: "#6b7280"; font.pixelSize: 10 }
                        Text { text: root.queueName; color: "#c4c9d1"; font.pixelSize: 12 }
                        Text {
                            text: root.queueErn
                            color: "#6b7280"
                            font.pixelSize: 10
                            elide: Text.ElideMiddle
                            width: parent.width
                        }
                    }

                    // Added ComboBox
                    Column {
                        width: parent.width
                        spacing: Density.space(4)

                        Text { text: "Message Type"; color: "#9aa1ac"; font.pixelSize: 11 }

                        ComboBox {
                            id: messagePriorityCombo
                            width: parent.width
                            implicitHeight: 36
                            model: ["HIGH", "MEDIUM", "LOW"]
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"

                            onCurrentTextChanged: {
                                addMessageDialog.selectedMessagePriority = currentText
                            }
                        }
                    }
                }
            }

            TabBar {
                id: tabBar
                width: parent.width
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"

                TabButton { text: "Body" }
                TabButton { text: "Attributes" }
            }

            Item {
                width: parent.width
                height: 180

                Column {
                    id: bodyTab
                    width: parent.width
                    visible: tabBar.currentIndex === 0
                    spacing: Density.space(6)

                    Text { text: "Message body"; color: "#9aa1ac"; font.pixelSize: 12 }
                    ScrollView {
                        width: parent.width
                        height: 150
                        clip: true

                        TextArea {
                            id: bodyField
                            width: parent.width
                            placeholderText: "Enter the message body..."
                            wrapMode: TextArea.Wrap
                            Material.accent: "#4f8cff"
                            background: Rectangle {
                                radius: 6
                                color: "#20242e"
                                border.color: "#2c313c"
                                border.width: 1
                            }
                        }
                    }
                }

                Column {
                    id: attributesTab
                    width: parent.width
                    visible: tabBar.currentIndex === 1
                    spacing: Density.space(10)

                    ScrollView {
                        width: parent.width
                        height: 150
                        clip: true

                        Column {
                            width: attributesTab.width
                            spacing: Density.space(8)

                            Repeater {
                                model: addMessageDialog.attributeRows.length
                                delegate: Row {
                                    id: attrRow
                                    property int rowIndex: index
                                    width: attributesTab.width
                                    spacing: 8

                                    TextField {
                                        width: (parent.width - 8 - 8 - 36) / 2
                                        placeholderText: "Key"
                                        text: addMessageDialog.attributeRows[attrRow.rowIndex].key
                                        Material.accent: "#4f8cff"
                                        onTextEdited: addMessageDialog.updateAttributeRow(attrRow.rowIndex, "key", text)
                                    }
                                    TextField {
                                        width: (parent.width - 8 - 8 - 36) / 2
                                        placeholderText: "Value"
                                        text: addMessageDialog.attributeRows[attrRow.rowIndex].value
                                        Material.accent: "#4f8cff"
                                        onTextEdited: addMessageDialog.updateAttributeRow(attrRow.rowIndex, "value", text)
                                    }
                                    Button {
                                        text: "×"
                                        flat: true
                                        width: 36
                                        Material.theme: Material.Dark
                                        onClicked: addMessageDialog.removeAttributeRow(attrRow.rowIndex)
                                    }
                                }
                            }
                        }
                    }

                    Button {
                        text: "+ Add attribute"
                        flat: true
                        Material.theme: Material.Dark
                        onClicked: addMessageDialog.addAttributeRow()
                    }
                }
            }

            Text {
                text: addMessageDialog.errorText
                color: "#ff6b6b"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
                width: parent.width
                visible: text.length > 0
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
                    onClicked: addMessageDialog.close()
                }

                BusyIndicator {
                    running: addMessageDialog.sending
                    visible: addMessageDialog.sending
                    width: 22
                    height: 22
                    anchors.right: sendButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: sendButton
                    text: "Send"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !addMessageDialog.sending && bodyField.text.trim().length > 0
                    onClicked: {
                        addMessageDialog.errorText = ""
                        addMessageDialog.sending = true
                        eqsClient.sendMessage(root.queueErn, bodyField.text, addMessageDialog.selectedMessagePriority,
                            addMessageDialog.buildAttributes())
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
                leaf: root.queueErn.length > 0 ? "Messages · " + root.queueName : "Messages"
            }

            Item {
                width: parent.width
                height: messagesSectionHeader.implicitHeight

                SectionHeader {
                    id: messagesSectionHeader
                    title: root.queueErn.length > 0 ? "Messages · " + root.queueName + " (" + root.totalMessages + ")" : "Messages (" + root.totalMessages + ")"
                    subtitle: (root.queueErn.length > 0
                        ? "Messages currently in the \"" + root.queueName + "\" queue."
                        : "Messages across all queues in the " + root.namespaceName + " namespace.")
                        + root.loadedNote
                }

                Row {
                    id: headerButtonsRow
                    anchors.right: parent.right
                    anchors.verticalCenter: messagesSectionHeader.verticalCenter
                    spacing: 8
                    visible: root.queueErn.length > 0

                    Button {
                        text: "- Purge"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        // Asked for in the background: a queue with a real backlog takes longer to
                        // empty than the gateway waits, so doing it inline would report a failure
                        // for a purge that is running perfectly well. The note below says what was
                        // accepted, and the table catches up as the count falls.
                        onClicked: {
                            root.actionNote = ""
                            eqsClient.purgeQueue(root.queueErn, true)
                        }
                    }

                    Button {
                        text: "+ Add Message"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: addMessageDialog.open()
                    }
                }
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.pageRows
                // What there is to page through: the server's count of the queue when it is doing
                // the paging, and what was actually merged when this window is.
                totalCount: root.singleQueue ? root.totalMessages : root.filteredMessages.length
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: root.singleQueue ? "Filter this page by message id prefix..."
                                                    : "Filter by message id prefix..."
                emptyText: "No messages found."
                // The row drills into the message, like every other table here; the context menu
                // keeps the same entry for anyone who goes looking for it there.
                rowsClickable: true
                onRowClicked: (row) => root.openMessageDetails(row.ern, row.messageId, root.queueNameFor(row), row)
                sortKey: root.sortKey
                sortAscending: root.sortAscending

                onSearchChanged: (text, matchType) => {
                    root.prefix = text
                    root.matchType = matchType
                    root.pageIndex = 0
                }
                onRefreshRequested: root.refresh()
                // Each of these re-queries when the server is doing the paging, and only moves the
                // window when this page is.
                onPageChanged: (index) => {
                    root.pageIndex = index
                    if (root.singleQueue) root.refresh()
                }
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                    if (root.singleQueue) root.refresh()
                }
                onSortRequested: (key, ascending) => {
                    root.sortKey = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                    if (root.singleQueue) root.refresh()
                }

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) {
                            root.openMessageDetails(row.ern, row.messageId, root.queueNameFor(row), row)
                        }
                    },
                    {
                        text: "Delete",
                        action: function(row) {
                            eqsClient.deleteSqsMessage(row.queueErn, row.messageId)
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
        }
    }
}
