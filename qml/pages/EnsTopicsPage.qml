import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""

    property string prefix: ""

    // How the server matches `prefix` - the table's match type, sent with every query.

    property string matchType: "prefix"
    property int pageIndex: 0
    property int pageSize: 10
    property string sortColumn: "messages"
    property bool sortAscending: false

    property var topics: []
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    // What the last Stop or Start did. Kept next to the table because nothing in the table itself
    // changes: a topic's rows say how many messages it holds, and stopping delivery does not move
    // one - it only stops them being fanned out.
    property string actionNote: ""

    readonly property var columns: {
        let cols = [
            {
                title: "Name",
                key: "name",
                fill: true,
                tooltip: "The topic's name, unique within the namespace."
            },
            {
                title: "Messages",
                key: "messages",
                tooltip: "Messages the topic is holding right now. Retention removes them as they "
                         + "age, so this falls on its own - see \"Send\" for what has gone through."
            },
            // Totals since the topic was created or last purged, beside the current count, and the
            // pair is the point: "Messages" falls when retention removes what it held, so a topic
            // that has published steadily for a fortnight and one that has never published at all
            // can both read as zero there. "Send" does not fall with retention, and says which of
            // the two it is. A purge starts both over.
            {
                title: "Send",
                key: "send",
                tooltip: "Messages published to the topic since it was created or last purged. "
                         + "Unlike \"Messages\" this does not fall when retention removes them, so "
                         + "it tells a topic that has never published from one that has been "
                         + "emptied by age."
            },
            // Above zero means somebody has had to replay this topic - a subscriber that was down,
            // or one added after the fact - which is worth seeing next to what it has delivered.
            {
                title: "Resend",
                key: "resend",
                tooltip: "Messages delivered a second time by a resend, for a subscriber that was "
                         + "down or one added after the fact. Above zero means somebody has had to "
                         + "replay this topic. Counted since creation or the last purge."
            },
            {
                title: "Size",
                key: "size",
                tooltip: "Approximate space the topic's messages take up on disk.",
                formatter: function (v) { return SizeFormat.format(v) }
            },
            {
                // A stopped topic is invisible in every other column: it goes on accepting
                // publishes and its message count goes on climbing, the messages just sit there
                // held instead of being fanned out.
                title: "State",
                key: "status",
                tooltip: "RUNNING: publishes are fanned out to the topic's subscriptions.\n"
                         + "STOPPED: publishes are still accepted and the message count keeps "
                         + "climbing, but nothing is delivered.",
                formatter: function (v) { return root.isStopped({ status: v }) ? "STOPPED" : "RUNNING" },
                colorFor: function (v) { return root.isStopped({ status: v }) ? "#ffb545" : "#4cd97b" }
            },
            {
                title: "Created",
                key: "created",
                tooltip: "When the topic was created.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            {
                title: "Modified",
                key: "modified",
                tooltip: "When the server last changed the topic.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            { title: "Ern", key: "ern", hidden: true }
        ]
        return cols
    }

    signal back()
    signal openTopic(string topicErn, string topicName)
    signal openTopicDetails(string topicErn, string topicName, var details)

    // A topic that is holding what is published to it instead of delivering it. Anything that is not
    // "STOPPED" reads as running, including a listing from a server old enough not to send the field
    // at all - which is the safe way round: it offers "Stop delivery", which the server can answer,
    // rather than "Start" on a topic that was never stopped.
    function isStopped(row) {
        return !!row && String(row.status) === "STOPPED"
    }

    // The topic's name if it is on this page, and the tail of the ERN otherwise - which is the name
    // anyway, since that is what an ERN ends with.
    function topicNameForErn(ern) {
        const row = root.topics.find(t => t.ern === ern)
        if (row) return row.name
        const parts = String(ern).split(":")
        return parts.length > 0 ? parts[parts.length - 1] : ern
    }

    // Writes a finished purge into the row it was started from, rather than re-reading the page.
    // A re-read re-sorts, and the default sort is by message count: the topic that was just
    // emptied drops to the bottom of the listing - or off the page entirely, with everything
    // below it moving up - while the operator is still looking at the row they purged. The
    // counts are known exactly here, so the row is corrected where it stands and the ordering
    // only changes at the next refresh, when the operator asked for a new reading anyway.
    // Reassigned rather than mutated, so the "var" property's change notification fires.
    function emptyTopicLocally(topicErn) {
        root.topics = root.topics.map(function (topic) {
            // What the topic holds, and nothing else: "Send" and "Resend" are lifetime totals that
            // a purge does not touch - that they outlive the messages is the whole reason they are
            // in the table. "Modified" is left to the next refresh: the server stamps it with its
            // own clock, and guessing at that here would put a time in the column that nothing
            // agrees with.
            return topic.ern === topicErn
                    ? Object.assign({}, topic, { messages: 0, size: 0 })
                    : topic
        })
    }

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view topics."
            return
        }
        loading = true
        error = ""
        ensClient.fetchTopics(root.prefix, root.pageIndex, root.pageSize,
            root.sortColumn, root.sortAscending ? "asc" : "desc", root.matchType)
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()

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
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            root.topics = list
            root.totalCount = total
            root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onTopicsFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }

        function onTopicPurged(topicErn, async, messages) {
            const name = root.topicNameForErn(topicErn)
            // Applied whether or not this page is the one on screen: the row is in the list either
            // way, and a purge started from the message list must not leave a stale count behind
            // it. Only for a synchronous purge - a background one has not finished, so its counts
            // are still falling and zeroing them here would claim more than the server has done.
            if (!async) root.emptyTopicLocally(topicErn)
            if (!root.visible) return
            root.actionNote = async
                ? "Purging " + messages + " message(s) from '" + name + "' in the background. Its counts fall as the "
                  + "server works through them; refresh to see where they stand."
                // A synchronous purge answers with no count of its own - it has already finished,
                // and what it removed is simply everything the topic held. Nothing is taken back
                // from the subscribers that were already delivered to.
                : "Purged '" + name + "'. The topic holds nothing now; what it had already delivered is untouched."
        }

        function onTopicsReload() {
            if (root.visible) root.refresh()
        }

        function onTopicCreated(name) {
            createTopicDialog.creating = false
            createTopicDialog.close()
        }
        function onTopicCreateFailed(message) {
            createTopicDialog.creating = false
            createTopicDialog.errorText = message
        }
        function onTopicDeliveryChanged(topicErn, status, released) {
            const name = root.topicNameForErn(topicErn)
            if (status === "STOPPED") {
                root.actionNote = "Delivery stopped for '" + name + "'. Publishing still works - each message is "
                                  + "held until the topic is started again, and nothing already delivered comes back."
                return
            }
            root.actionNote = released > 0
                ? "Delivery started for '" + name + "': " + released + " held message(s) went out to its "
                  + "subscriptions, oldest first."
                : "Delivery started for '" + name + "'. Nothing was held, so nothing went out."
        }
        function onTopicDeliveryFailed(message) {
            root.error = message
        }
        // Only the answer to this page's own resend: the message list republishes single messages
        // through the same call and reports those itself.
        function onMessagesResent(topicErn, resent, held) {
            if (!resendDialog.pending) return
            resendDialog.pending = false
            const name = root.topicNameForErn(topicErn)
            root.actionNote = "Resent " + resent + " message(s) from '" + name + "' to every subscription."
                              + (held > 0
                                 ? " " + held + " were left: they were published while the topic was stopped and "
                                   + "have never been delivered - starting the topic is what releases those."
                                 : "")
        }
        function onMessagesResendFailed(message) {
            if (!resendDialog.pending) return
            resendDialog.pending = false
            root.error = message
        }
    }

    Dialog {
        id: resendDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property string topicErn: ""
        property string topicName: ""
        property int messages: 0
        property bool pending: false

        function openFor(row) {
            resendDialog.topicErn = row.ern
            resendDialog.topicName = row.name
            resendDialog.messages = Number(row.messages)
            resendDialog.open()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: resendDialog.availableWidth
            spacing: Density.space(18)

            Text { text: "Resend Messages"; color: "white"; font.pixelSize: 18; font.bold: true }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: "Hands the " + resendDialog.messages + " message(s) in \"" + resendDialog.topicName
                      + "\" to its subscriptions again, oldest first. Nothing is removed and nothing is "
                      + "republished - the topic keeps exactly what it holds."
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 12
                // The part that cannot be undone, and the part a dialog exists to say: the effect
                // is somebody else's queue, and every subscriber gets everything - including the
                // ones that were never missing anything.
                text: "⚠ Every subscription receives all of them, including any that already did. A consumer "
                      + "that is not prepared for a message it has seen before will process it twice, and "
                      + "nothing here can take that back."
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
                    onClicked: resendDialog.close()
                }

                Button {
                    text: "Resend"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ffb545"
                    onClicked: {
                        root.actionNote = ""
                        root.error = ""
                        resendDialog.pending = true
                        ensClient.resendMessages(resendDialog.topicErn)
                        resendDialog.close()
                    }
                }
            }
        }
    }

    Dialog {
        id: createTopicDialog
        modal: true
        anchors.centerIn: parent
        width: 380
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool creating: false
        property string errorText: ""

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            nameField.text = ""
            createTopicDialog.errorText = ""
            createTopicDialog.creating = false
            nameField.forceActiveFocus()
        }

        contentItem: Column {
            width: createTopicDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Create Topic"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Enter a name for the new topic."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Topic name"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: nameField
                    width: parent.width
                    placeholderText: "e.g. order-events"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (createButton.enabled) createButton.clicked()
                }
                Text {
                    text: createTopicDialog.errorText
                    color: "#ff6b6b"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                    visible: text.length > 0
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
                    onClicked: createTopicDialog.close()
                }

                BusyIndicator {
                    running: createTopicDialog.creating
                    visible: createTopicDialog.creating
                    width: 22
                    height: 22
                    anchors.right: createButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: createButton
                    text: "Create"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !createTopicDialog.creating && nameField.text.trim().length > 0
                    onClicked: {
                        createTopicDialog.errorText = ""
                        createTopicDialog.creating = true
                        ensClient.createTopic(nameField.text.trim())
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

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: "Topics"
                    subtitle: "All topics in the " + root.namespaceName + " namespace."
                }

                Button {
                    text: "+ Add Topic"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: createTopicDialog.open()
                }
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.topics
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by topic name prefix..."
                emptyText: "No topics found in this namespace."
                rowsClickable: true
                sortKey: root.sortColumn
                sortAscending: root.sortAscending

                onSearchChanged: (text, matchType) => {
                    root.prefix = text
                    root.matchType = matchType
                    root.pageIndex = 0
                    root.refresh()
                }
                onRefreshRequested: root.refresh()
                onPageChanged: (index) => {
                    root.pageIndex = index
                    root.refresh()
                }
                // Back to the first page: page four of fifty-row pages is not page four of
                // ten-row pages, and the query has to be made again at the new size anyway.
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                    root.refresh()
                }
                onRowClicked: (row) => root.openTopic(row.ern, row.name)
                onSortRequested: (key, ascending) => {
                    root.sortColumn = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                    root.refresh()
                }

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) {
                            root.openTopicDetails(row.ern, row.name, row)
                        }
                    },
                    {
                        text: "Purge",
                        enabled: function(row) {
                            return !!row && Number(row.messages) > 0
                        },
                        action: function(row) {
                            root.actionNote = ""
                            ensClient.purgeTopic(row.ern)
                        }
                    },
                    {
                        // Asked about rather than done, unlike everything else in this menu: a
                        // resend is the one entry whose effect lands outside euclid. Every
                        // subscriber receives the whole topic again, and no dialog anywhere can
                        // take that back.
                        text: "Resend messages…",
                        enabled: function(row) {
                            return !!row && Number(row.messages) > 0 && !root.isStopped(row)
                        },
                        action: function(row) { resendDialog.openFor(row) }
                    },
                    {
                        // Two entries rather than one that changes its meaning with the row under
                        // the cursor: each is greyed out when the topic is already in that state,
                        // which also says which state it is in before anything is clicked.
                        text: "Stop delivery",
                        enabled: function(row) { return !root.isStopped(row) },
                        action: function(row) {
                            root.actionNote = ""
                            ensClient.stopTopic(row.ern)
                        }
                    },
                    {
                        text: "Start delivery",
                        enabled: function(row) { return root.isStopped(row) },
                        action: function(row) {
                            root.actionNote = ""
                            ensClient.startTopic(row.ern)
                        }
                    },
                    {
                        text: "Delete",
                        action: function(row) {
                            ensClient.deleteTopic(row.ern)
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
