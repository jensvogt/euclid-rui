import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string topicErn: ""
    property string topicName: ""

    property string prefix: ""
    property int pageIndex: 0
    property int pageSize: 10
    property string sortKey: "created"
    property bool sortAscending: false

    property var allMessages: []
    // What the server says the topic holds, which is not what was fetched - see totalCount on the
    // table below.
    property int totalMessages: 0
    // How much of each topic the merged view takes. It has to bound it somehow: every topic is
    // fetched in full before anything can be sorted across them.
    readonly property int mergedFetchLimit: 200
    property var topicLookup: ({})
    property var pendingTopicErns: []
    property bool loading: false
    property string error: ""
    // What the last purge did. Kept on the page because a background purge is not finished when it
    // is acknowledged: the list below goes on shrinking for as long as it takes.
    property string actionNote: ""
    property string lastUpdatedText: "—"

    // One topic is paged by the server: the page on screen is the page that was asked for. The
    // "all topics" view cannot be - it merges one list per topic, and no single query spans them -
    // so there the window still fetches a bounded block per topic and slices it itself.
    readonly property bool singleTopic: root.topicErn.length > 0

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
    readonly property var pageRows: root.singleTopic
        ? root.filteredMessages
        : root.sortedMessages.slice(pageIndex * pageSize, (pageIndex + 1) * pageSize)

    readonly property var columns: {
        let cols = [
            {
                title: "Message ID",
                key: "messageId",
                fill: true,
                tooltip: "The message's own identifier, assigned when it was published."
            },
            {
                title: "Content Type",
                key: "contentType",
                tooltip: "What the publisher said the body is, carried through untouched."
            },
            {
                title: "Status",
                key: "status",
                tooltip: "PUBLISHED: fanned out to the topic's subscriptions. A dash is a message "
                         + "the server records no status for.",
                formatter: function (v) { return v && v.length > 0 ? v : "—" },
                colorFor: function (v) { return root.statusColor(v) }
            },
            {
                title: "Size",
                key: "size",
                // Measured from the body in hand rather than read off the record: ENS reports no
                // per-message size, so this is the only figure there is.
                tooltip: "The size of the message body, measured from the body itself - ENS records "
                         + "no size of its own for a message.",
                formatter: function (v, row) { return SizeFormat.format(root.byteLength(row.body)) }
            },
            {
                title: "Created",
                key: "created",
                tooltip: "When the message was published to the topic.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            {
                title: "Modified",
                key: "modified",
                // The epoch is how "never modified" is stored, and formatting it gives 1970.
                tooltip: "When the message last changed. A dash means it never has - the record "
                         + "carries the epoch, which would otherwise read as 1970.",
                formatter: function (v) { return v && v.indexOf("1970-01-01") === 0 ? "—" : DateFormat.format(v) }
            },
            { title: "TopicErn", key: "topicErn", hidden: true },
            { title: "MessageErn", key: "ern", hidden: true }
        ]
        return cols
    }

    signal back()
    signal openMessageDetails(string messageErn, string messageId, string topicName, var details)

    function statusColor(status) {
        if (status === "PUBLISHED") return "#4cd97b"
        return "#9aa1ac"
    }

    // In the single-topic view every row belongs to root.topicName; in the aggregate "all
    // topics" view rows can belong to any topic, so look the name up by the row's own topicErn.
    function topicNameFor(row) {
        if (root.topicErn.length > 0)
            return root.topicName
        return root.topicLookup[row.topicErn] || "—"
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
        totalMessages = 0
        topicLookup = {}
        pendingTopicErns = []
        error = ""
        loading = true
        if (root.singleTopic) {
            // What this refresh is waiting for - the same bookkeeping the merged branch does, and
            // what tells an answer meant for this refresh from one that is not.
            root.pendingTopicErns = [root.topicErn]
            ensClient.fetchMessages(root.topicErn, root.pageIndex, root.pageSize,
                                    root.sortKey, root.sortAscending ? "asc" : "desc")
        } else {
            ensClient.fetchTopics("", 0, 100)
        }
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    // Page one of the topic just opened, not whatever page the previous view was on.
    onTopicErnChanged: {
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
        target: ensClient
        function onTopicsLoaded(list, total) {
            if (!root.loading || root.topicErn.length > 0)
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
            root.topicLookup = lookup
            root.pendingTopicErns = erns
            for (let i = 0; i < list.length; i++)
                ensClient.fetchMessages(list[i].ern, 0, root.mergedFetchLimit)
        }
        function onTopicsFailed(message) {
            if (!root.loading || root.topicErn.length > 0)
                return
            root.loading = false
            root.error = message
        }
        // An answer is taken only if this refresh asked for it and has not already had it. See the
        // same handler in EqsMessagesPage: "messagesLoaded" is a signal on the client rather than a
        // reply to a caller, so a merged view's thirty outstanding requests - or simply a second
        // refresh started before the first came back - would otherwise be concatenated into
        // whatever is on screen.
        function onMessagesLoaded(ern, list, total) {
            if (!root.loading || root.pendingTopicErns.indexOf(ern) < 0)
                return
            root.pendingTopicErns = root.pendingTopicErns.filter(function (e) { return e !== ern })

            root.allMessages = root.allMessages.concat(list)
            // The topic's own count, summed across topics in the merged view.
            root.totalMessages += total

            if (root.pendingTopicErns.length === 0) {
                root.loading = false
                root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
            }
        }
        function onMessagesFailed(ern, message) {
            if (!root.loading || root.pendingTopicErns.indexOf(ern) < 0)
                return
            root.pendingTopicErns = root.pendingTopicErns.filter(function (e) { return e !== ern })
            root.error = message
            if (root.pendingTopicErns.length === 0)
                root.loading = false
        }

        function onMessagesReload() {
            // Hidden, this page has nothing to show a re-read to - and with no queue open its refresh
            // lists the queues unpaged, an answer the queue list page would take for its own.
            if (root.visible) refresh()
        }

        function onTopicPurged(topicErn, async, messages) {
            if (topicErn !== root.topicErn) return
            root.actionNote = async
                ? "Purging " + messages + " message(s) in the background. The topic empties as it goes, and "
                  + "anything published meanwhile stays."
                : "Topic purged."
        }

        // Only the answer to this page's own republish: the topic list asks the same call for a
        // whole topic and reports it there.
        function onMessagesResent(topicErn, resent, held) {
            if (!republishDialog.pending) return
            republishDialog.pending = false
            root.actionNote = resent > 0
                ? "Message " + republishDialog.messageId + " republished to every subscription of '"
                  + republishDialog.topicName + "'."
                : "Message " + republishDialog.messageId + " was not republished: it was published while the "
                  + "topic was stopped and has never been delivered - starting the topic releases it."
        }
        function onMessagesResendFailed(message) {
            if (!republishDialog.pending) return
            republishDialog.pending = false
            root.error = message
        }

        function onMessagePublished(ern) {
            addMessageDialog.sending = false
            addMessageDialog.close()
        }
        function onMessagePublishFailed(message) {
            addMessageDialog.sending = false
            addMessageDialog.errorText = message
        }
    }

    Dialog {
        id: republishDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property string topicErn: ""
        property string topicName: ""
        property string messageId: ""
        // Set while this page's request is out, so the answer is told apart from a topic resend.
        property bool pending: false

        function openFor(row) {
            republishDialog.topicErn = row.topicErn && row.topicErn.length > 0 ? row.topicErn : root.topicErn
            republishDialog.topicName = root.topicNameFor(row)
            republishDialog.messageId = row.messageId
            republishDialog.open()
        }

        function confirm() {
            root.actionNote = ""
            root.error = ""
            republishDialog.pending = true
            ensClient.resendMessages(republishDialog.topicErn, republishDialog.messageId)
            republishDialog.close()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: republishContent.forceActiveFocus()

        contentItem: Column {
            id: republishContent
            width: republishDialog.availableWidth
            spacing: Density.space(18)
            focus: true
            Keys.onReturnPressed: republishDialog.confirm()
            Keys.onEnterPressed: republishDialog.confirm()

            Text { text: "Republish Message"; color: "white"; font.pixelSize: 18; font.bold: true }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: "Hands message " + republishDialog.messageId + " in \"" + republishDialog.topicName
                      + "\" to every subscription of the topic again. The message itself is unchanged - "
                      + "no new message is published."
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 12
                text: "⚠ Every subscriber receives it, including those that already processed it. A consumer "
                      + "that is not prepared for a message it has seen before will process it twice."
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
                    onClicked: republishDialog.close()
                }

                Button {
                    text: "Republish"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ffb545"
                    onClicked: republishDialog.confirm()
                }
            }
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
                Text { text: "Publish Message"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Publish a new message to this topic."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Rectangle {
                width: parent.width
                height: 68
                radius: 10
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 1

                    Text { text: "Topic"; color: "#6b7280"; font.pixelSize: 10 }
                    Text { text: root.topicName; color: "#c4c9d1"; font.pixelSize: 12 }
                    Text {
                        text: root.topicErn
                        color: "#6b7280"
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                        width: parent.width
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
                    text: "Publish"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !addMessageDialog.sending && bodyField.text.trim().length > 0
                    onClicked: {
                        addMessageDialog.errorText = ""
                        addMessageDialog.sending = true
                        ensClient.publishMessage(root.topicErn, bodyField.text, addMessageDialog.buildAttributes())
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
                leaf: root.topicErn.length > 0 ? "Messages · " + root.topicName : "Messages"
            }

            Item {
                width: parent.width
                height: messagesSectionHeader.implicitHeight

                SectionHeader {
                    id: messagesSectionHeader
                    title: root.topicErn.length > 0 ? "Messages · " + root.topicName : "Messages"
                    subtitle: root.topicErn.length > 0
                        ? "Messages published to the \"" + root.topicName + "\" topic."
                        : "Messages across all topics in the " + root.namespaceName + " namespace."
                }

                Row {
                    id: headerButtonsRow
                    anchors.right: parent.right
                    anchors.verticalCenter: messagesSectionHeader.verticalCenter
                    spacing: 8
                    visible: root.topicErn.length > 0

                    Button {
                        text: "- Purge"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        // Asked for in the background: a topic holding a retention period's worth
                        // of messages takes longer to empty than the gateway waits, so doing it
                        // inline would report a failure for a purge that is running perfectly well.
                        // The note below says what was accepted, and the table catches up as the
                        // count falls.
                        onClicked: {
                            root.actionNote = ""
                            ensClient.purgeTopic(root.topicErn, true)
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
                // What there is to page through: the server's count of the topic when it is doing
                // the paging, and what was actually merged when this window is.
                totalCount: root.singleTopic ? root.totalMessages : root.filteredMessages.length
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: root.singleTopic ? "Filter this page by message id prefix..."
                                                    : "Filter by message id prefix..."
                emptyText: "No messages found."
                // The row drills into the message, like every other table here; the context menu
                // keeps the same entry for anyone who goes looking for it there.
                rowsClickable: true
                onRowClicked: (row) => root.openMessageDetails(row.ern, row.messageId, root.topicNameFor(row), row)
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
                    if (root.singleTopic) root.refresh()
                }
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                    if (root.singleTopic) root.refresh()
                }
                onSortRequested: (key, ascending) => {
                    root.sortKey = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                    if (root.singleTopic) root.refresh()
                }

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) {
                            root.openMessageDetails(row.ern, row.messageId, root.topicNameFor(row), row)
                        }
                    },
                    {
                        // A message published while its topic was stopped has never gone out, and
                        // the server will not resend it - starting the topic is what releases it.
                        text: "Republish…",
                        enabled: function(row) { return !!row && row.status !== "HELD" },
                        action: function(row) { republishDialog.openFor(row) }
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
