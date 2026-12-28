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
    // The topic as Main.qml hands it over, bound to whichever topic is open. Never assigned here:
    // writing to it breaks that binding for good, and every topic opened afterwards showed the one
    // that was last changed - its retention, its state, its tags, its delete-after-delivery.
    property var details: ({})

    // What this page has changed and the server has confirmed, applied over `details` - there is no
    // single-topic read to fetch the topic again after a change. Dropped whenever another topic is
    // opened, or the same one is handed over afresh, so it never outlives the topic it belongs to.
    property var localChanges: ({})
    onDetailsChanged: root.localChanges = ({})

    signal back()
    signal viewMessages(string topicErn, string topicName)

    // Erns look like ern:ens:{region}:{accountId}:{namespace}:topic:{name}
    function ernPart(index) {
        const parts = root.topicErn.split(":")
        return index < parts.length ? parts[index] : "—"
    }

    function detail(key, fallback) {
        if (root.localChanges[key] !== undefined) return root.localChanges[key]
        return root.details && root.details[key] !== undefined ? root.details[key] : fallback
    }

    // Records one confirmed change. Reassigned rather than mutated in place, so the "var" property's
    // change notification fires and everything reading detail() re-evaluates.
    function patchLocally(key, value) {
        const changes = Object.assign({}, root.localChanges)
        changes[key] = value
        root.localChanges = changes
    }

    function tagList() {
        const tags = detail("tags", {})
        return tags ? Object.keys(tags) : []
    }

    // No "get single topic" action exists server-side to re-fetch after a mutation, so the
    // now-confirmed change is recorded locally instead - see localChanges.
    function addTagLocally(key, value) {
        const tags = Object.assign({}, detail("tags", {}))
        tags[key] = value
        root.patchLocally("tags", tags)
    }

    function removeTagLocally(key) {
        const tags = Object.assign({}, detail("tags", {}))
        delete tags[key]
        root.patchLocally("tags", tags)
    }

    readonly property int messages: Number(detail("messages", 0))

    // What the last Stop or Start did. Kept because the state alone does not say it: a start
    // delivers the whole backlog, and how many messages that was is not something the page can
    // re-derive afterwards.
    property string deliveryNote: ""

    // Anything that is not "STOPPED" reads as running, including a snapshot from a server old
    // enough not to carry the field: that way round the page offers "Stop delivery", which the
    // server can answer, rather than "Start" on a topic that was never stopped.
    readonly property bool stopped: String(root.detail("status", "RUNNING")) === "STOPPED"

    // No "get single topic" read is wired up here, so the confirmed change is applied to the local
    // snapshot instead - the same thing addTagLocally does above, and for the same reason.
    function setStatusLocally(status) {
        root.patchLocally("status", status)
    }

    function setDetailLocally(key, value) {
        root.patchLocally(key, value)
    }

    // ── Configuration ────────────────────────────────────────────────────────

    readonly property int maxMessageLength: Number(detail("maxMessageLength", 0))
    readonly property int retentionPeriod: Number(detail("retentionPeriod", 0))
    // Whether a message is deleted once every subscription has it, instead of being kept for the
    // retention period. Off unless somebody turned it on, which is how every topic behaves.
    readonly property bool deleteAfterDelivery: detail("deleteAfterDelivery", false) === true

    // The two values that are not durations. Zero is the absence of a period rather than a period
    // of none: the topic follows euclid.modules.ens.retention-period, and moves with it whenever
    // the installation's is changed.
    readonly property bool retentionForever: root.retentionPeriod === -1
    readonly property bool retentionDefault: root.retentionPeriod === 0

    // Seconds as somebody would say them, largest whole unit first. Not a precise breakdown: a
    // retention of "7 d" is what an operator set and what they want to read back, and "7 d 0 h" is
    // the same thing said worse.
    function durationText(seconds) {
        const value = Number(seconds)
        if (!isFinite(value) || value <= 0) return "—"
        if (value % 86400 === 0) return (value / 86400) + " d"
        if (value % 3600 === 0) return (value / 3600) + " h"
        if (value % 60 === 0) return (value / 60) + " min"
        return value + " s"
    }

    function retentionText() {
        if (root.retentionForever) return "Forever"
        if (root.retentionDefault) return "Installation default"
        return root.durationText(root.retentionPeriod)
    }

    property var subscriptions: []
    property bool subscriptionsLoading: false
    property string subscriptionsError: ""
    property string subscriptionsUpdated: "—"

    // Paged, sorted and filtered here: "list-subscriptions" answers with all of a topic's at once.
    property string subscriptionFilter: ""
    property string subscriptionMatchType: "contains"
    property string subscriptionSortKey: "created"
    property bool subscriptionSortAscending: false
    property int subscriptionPageSize: 10
    property int subscriptionPageIndex: 0
    // ERNs of the subscriptions whose state change has not been answered yet.
    property var pendingStatusErns: []

    readonly property var filteredSubscriptions: {
        const key = root.subscriptionSortKey
        const direction = root.subscriptionSortAscending ? 1 : -1
        return root.subscriptions
            .filter(s => TextMatch.matches(s.targetErn, root.subscriptionFilter, root.subscriptionMatchType, true))
            .sort((a, b) => String(a[key]).localeCompare(String(b[key])) * direction)
    }
    // Clamped rather than corrected, so a list that shrank never shows a page past its end.
    readonly property int clampedSubscriptionPage: Math.min(root.subscriptionPageIndex,
        Math.max(0, Math.ceil(root.filteredSubscriptions.length / root.subscriptionPageSize) - 1))
    readonly property var subscriptionPage: root.filteredSubscriptions.slice(
        root.clampedSubscriptionPage * root.subscriptionPageSize,
        (root.clampedSubscriptionPage + 1) * root.subscriptionPageSize)

    readonly property var subscriptionColumns: [
        {
            title: "Protocol",
            key: "type",
            width: 80,
            tooltip: "SQS delivers into an EQS queue, ESM stores objects in a bucket, EMAIL mails an address."
        },
        {
            title: "Target",
            key: "targetErn",
            fill: true,
            elide: Text.ElideMiddle,
            tooltip: "The queue or bucket delivered into, or the address mailed."
        },
        {
            title: "State",
            key: "status",
            width: 130,
            cell: subscriptionStateCell,
            tooltip: "Whether messages are delivered to this subscription. What is published while it is "
                     + "INACTIVE is not delivered later."
        },
        {
            title: "Filter",
            key: "filter",
            width: 100,
            sortable: false,
            cell: subscriptionFilterCell,
            tooltip: "Which messages are delivered, by their attributes. The number is how many "
                     + "attributes the filter names; without one, everything is delivered."
        },
        {
            title: "Created",
            key: "created",
            tooltip: "When the subscription was made.",
            formatter: function (v) { return DateFormat.format(v) }
        }
    ]

    function setSubscriptionActive(ern, active) {
        root.subscriptionsError = ""
        root.pendingStatusErns = root.pendingStatusErns.concat([ern])
        ensClient.setSubscriptionStatus(ern, active ? "ACTIVE" : "INACTIVE")
    }

    // Puts the server's answer in place of the row it is about.
    function replaceSubscription(ern, subscription) {
        root.subscriptions = root.subscriptions.map(s => s.ern === ern ? subscription : s)
    }

    // What F5 calls (see Main.qml's refreshCurrentPage()).
    function refresh() {
        root.refreshSubscriptions()
    }

    function refreshSubscriptions() {
        if (!root.loggedIn || root.topicErn.length === 0)
            return
        subscriptionsLoading = true
        subscriptionsError = ""
        ensClient.fetchSubscriptions(root.topicErn)
    }

    onVisibleChanged: if (visible) refreshSubscriptions()
    onTopicErnChanged: {
        // Another topic's confirmed changes are not this one's - see localChanges.
        root.localChanges = ({})
        // The note describes the topic that was on screen when it was written, and nothing can
        // re-derive it for the next one.
        root.deliveryNote = ""
        // Nor are its subscriptions: these rows carry controls, and must not be there to press
        // under the next topic's name while its own are still loading.
        root.subscriptions = []
        root.subscriptionsError = ""
        root.subscriptionPageIndex = 0
        root.pendingStatusErns = []
        subscriptionFilterDialog.close()
        deleteSubscriptionDialog.close()
        if (visible) refreshSubscriptions()
    }

    Connections {
        target: ensClient
        function onSubscriptionsLoaded(topicErn, list, total) {
            if (topicErn !== root.topicErn) return
            root.subscriptions = list
            root.subscriptionsLoading = false
            root.subscriptionsError = ""
            root.subscriptionsUpdated = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onSubscriptionsFailed(topicErn, message) {
            if (topicErn !== root.topicErn) return
            root.subscriptionsLoading = false
            root.subscriptionsError = message
        }
        function onSubscriptionCreated(topicErn) {
            if (topicErn !== root.topicErn) return
            addSubscriptionDialog.subscribing = false
            addSubscriptionDialog.close()
            root.refreshSubscriptions()
        }
        function onSubscriptionCreateFailed(message) {
            addSubscriptionDialog.subscribing = false
            addSubscriptionDialog.errorText = message
        }
        function onSubscriptionStatusChanged(ern, subscription) {
            root.pendingStatusErns = root.pendingStatusErns.filter(e => e !== ern)
            root.replaceSubscription(ern, subscription)
        }
        function onSubscriptionStatusFailed(ern, message) {
            // Another topic's, answered after this one was opened.
            if (root.pendingStatusErns.indexOf(ern) < 0) return
            root.pendingStatusErns = root.pendingStatusErns.filter(e => e !== ern)
            root.subscriptionsError = message
        }
        function onSubscriptionFilterChanged(ern, subscription) {
            root.replaceSubscription(ern, subscription)
            if (subscriptionFilterDialog.subscriptionErn === ern) subscriptionFilterDialog.close()
        }
        function onSubscriptionFilterFailed(ern, message) {
            if (subscriptionFilterDialog.subscriptionErn !== ern) return
            subscriptionFilterDialog.saving = false
            subscriptionFilterDialog.errorText = message
        }
        function onSubscriptionDeleted(ern) {
            root.subscriptions = root.subscriptions.filter(s => s.ern !== ern)
            if (deleteSubscriptionDialog.subscriptionErn === ern) deleteSubscriptionDialog.close()
        }
        function onSubscriptionDeleteFailed(ern, message) {
            if (deleteSubscriptionDialog.subscriptionErn !== ern) return
            deleteSubscriptionDialog.deleting = false
            deleteSubscriptionDialog.errorText = message
        }
        function onTopicDeliveryChanged(topicErn, status, released) {
            if (topicErn !== root.topicErn) return
            root.setStatusLocally(status)
            if (status === "STOPPED") {
                root.deliveryNote = "Delivery stopped. Publishing still works - each message is held until this "
                                    + "topic is started again, and nothing already delivered comes back."
                return
            }
            root.deliveryNote = released > 0
                ? "Delivery started: " + released + " held message(s) went out to the subscriptions below, "
                  + "oldest first."
                : "Delivery started. Nothing was held, so nothing went out."
        }
        function onTopicDeliveryFailed(message) {
            root.deliveryNote = message
        }
        function onTopicRetentionChanged(topicErn, retentionPeriod) {
            if (topicErn !== root.topicErn) return
            root.setDetailLocally("retentionPeriod", retentionPeriod)
            configurationDialog.settled()
        }
        function onTopicMaxMessageLengthChanged(topicErn, maxMessageLength) {
            if (topicErn !== root.topicErn) return
            root.setDetailLocally("maxMessageLength", maxMessageLength)
            configurationDialog.settled()
        }
        function onTopicDeleteAfterDeliveryChanged(topicErn, deleteAfterDelivery) {
            if (topicErn !== root.topicErn) return
            root.setDetailLocally("deleteAfterDelivery", deleteAfterDelivery)
            configurationDialog.settled()
        }
        function onTopicConfigurationFailed(message) {
            // Left open with the message on it: one of the two may have gone through, and the
            // dialog is where the values that did not can be tried again.
            configurationDialog.pending = 0
            configurationDialog.errorText = message
        }
        function onTopicTagAdded(topicErn, key, value) {
            if (topicErn !== root.topicErn) return
            addTagDialog.saving = false
            addTagDialog.close()
            root.addTagLocally(key, value)
        }
        function onTopicTagAddFailed(message) {
            addTagDialog.saving = false
            addTagDialog.errorText = message
        }
        function onTopicTagDeleted(topicErn, key) {
            if (topicErn !== root.topicErn) return
            root.removeTagLocally(key)
        }
    }

    Component {
        id: subscriptionStateCell
        Row {
            id: stateRow
            readonly property var subscription: parent ? parent.row : null
            readonly property bool active: !!subscription && subscription.status === "ACTIVE"
            spacing: 8
            enabled: !!subscription && root.pendingStatusErns.indexOf(subscription.ern) < 0
            opacity: enabled ? 1.0 : 0.5
            ToggleSwitch {
                id: stateSwitch
                objectName: "subscriptionState"
                anchors.verticalCenter: parent.verticalCenter
                checked: stateRow.active
                onColor: "#4cd97b"
                onToggled: (wanted) => {
                    // The press moved the switch and broke its binding. Bound again, it shows the
                    // state the server has: it moves when the change is confirmed, and stays put
                    // when it is refused.
                    stateSwitch.checked = Qt.binding(() => stateRow.active)
                    root.setSubscriptionActive(stateRow.subscription.ern, wanted)
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: stateRow.subscription ? stateRow.subscription.status : ""
                color: stateRow.active ? "#4cd97b" : "#ffb545"
                font.pixelSize: 12
            }
        }
    }

    Component {
        id: subscriptionFilterCell
        Button {
            readonly property var subscription: parent ? parent.row : null
            readonly property int conditions: subscription ? Object.keys(subscription.filter || {}).length : 0
            text: conditions > 0 ? "Filter (" + conditions + ")" : "Filter"
            width: 96
            height: 36
            font.pixelSize: 12
            leftPadding: 8
            rightPadding: 8
            highlighted: conditions > 0
            Material.theme: Material.Dark
            Material.accent: "#4f8cff"
            onClicked: subscriptionFilterDialog.openFor(subscription)
        }
    }

    SubscriptionFilterDialog {
        id: subscriptionFilterDialog
        onSaveRequested: (ern, filter) => ensClient.setSubscriptionFilter(ern, filter)
    }

    Dialog {
        id: deleteSubscriptionDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 24
        standardButtons: Dialog.NoButton
        property string subscriptionErn: ""
        property string targetErn: ""
        property bool deleting: false
        property string errorText: ""

        function openFor(subscription) {
            deleteSubscriptionDialog.subscriptionErn = subscription.ern
            deleteSubscriptionDialog.targetErn = subscription.targetErn
            deleteSubscriptionDialog.errorText = ""
            deleteSubscriptionDialog.deleting = false
            deleteSubscriptionDialog.open()
        }

        background: Rectangle {
            radius: 14
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deleteSubscriptionDialog.availableWidth
            spacing: Density.space(14)

            Text { text: "Delete Subscription"; color: "white"; font.pixelSize: 16; font.bold: true }
            Text {
                width: parent.width
                wrapMode: Text.WrapAnywhere
                textFormat: Text.PlainText
                color: "#c4c9d1"
                font.pixelSize: 13
                text: deleteSubscriptionDialog.targetErn
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: "Messages published to this topic are no longer delivered there, and the subscription's "
                      + "filter is lost. To pause delivery instead, switch its state to INACTIVE."
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ff6b6b"
                font.pixelSize: 12
                visible: text.length > 0
                text: deleteSubscriptionDialog.errorText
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
                    onClicked: deleteSubscriptionDialog.close()
                }
                BusyIndicator {
                    running: deleteSubscriptionDialog.deleting
                    visible: running
                    width: 22
                    height: 22
                    anchors.right: confirmDeleteSubscriptionButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }
                Button {
                    id: confirmDeleteSubscriptionButton
                    text: "Delete"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    enabled: !deleteSubscriptionDialog.deleting
                    onClicked: {
                        deleteSubscriptionDialog.errorText = ""
                        deleteSubscriptionDialog.deleting = true
                        ensClient.unsubscribe(deleteSubscriptionDialog.subscriptionErn)
                    }
                }
            }
        }
    }

    Dialog {
        id: addSubscriptionDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool subscribing: false
        property string errorText: ""
        property var availableQueues: []
        property var availableBuckets: []
        property bool bucketsLoading: false
        // "SQS" delivers into an EQS queue, "ESM" stores each message as an object in a bucket,
        // "EMAIL" mails each message to an address - the server's three subscription types. For
        // EMAIL the address is what goes in targetErn.
        property string protocol: "SQS"
        readonly property string emailAddress: emailField.text.trim()
        // Only the shape: whether the installation sends mail at all, and to which domains, is
        // the server's to say, and it does so in the error it answers with.
        readonly property bool emailValid: /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(emailAddress)
        readonly property bool canSubscribe: !subscribing
            && (protocol === "EMAIL"
                ? emailValid
                : protocol === "ESM"
                ? bucketCombo.currentIndex >= 0 && bucketCombo.currentIndex < availableBuckets.length
                : queueCombo.currentIndex >= 0 && queueCombo.currentIndex < availableQueues.length)

        function submit() {
            if (!addSubscriptionDialog.canSubscribe) return
            addSubscriptionDialog.errorText = ""
            addSubscriptionDialog.subscribing = true
            if (addSubscriptionDialog.protocol === "EMAIL") {
                ensClient.subscribe(root.topicErn, "EMAIL", addSubscriptionDialog.emailAddress)
            } else if (addSubscriptionDialog.protocol === "ESM") {
                const bucket = addSubscriptionDialog.availableBuckets[bucketCombo.currentIndex]
                ensClient.subscribe(root.topicErn, "ESM", bucket.ern)
            } else {
                const queue = addSubscriptionDialog.availableQueues[queueCombo.currentIndex]
                ensClient.subscribe(root.topicErn, "SQS", queue.ern)
            }
        }

        // Asked for when the bucket choice is made rather than when the dialog opens, so that
        // somebody who may not list buckets is not shown that error while subscribing a queue.
        function loadBuckets() {
            addSubscriptionDialog.errorText = ""
            addSubscriptionDialog.bucketsLoading = true
            esmClient.fetchBuckets("", 0, 100)
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            addSubscriptionDialog.errorText = ""
            addSubscriptionDialog.subscribing = false
            addSubscriptionDialog.availableQueues = []
            addSubscriptionDialog.availableBuckets = []
            addSubscriptionDialog.bucketsLoading = false
            addSubscriptionDialog.protocol = "SQS"
            emailField.text = ""
            queueCombo.currentIndex = -1
            bucketCombo.currentIndex = -1
            eqsClient.fetchQueues("", 0, 100)
        }

        Connections {
            target: eqsClient
            function onQueuesLoaded(list, total) {
                if (!addSubscriptionDialog.visible) return
                addSubscriptionDialog.availableQueues = list
            }
            function onQueuesFailed(message) {
                if (!addSubscriptionDialog.visible) return
                addSubscriptionDialog.errorText = message
            }
        }

        Connections {
            target: esmClient
            function onBucketsLoaded(list, total) {
                // Only the answer to this dialog's own request - see EsmBucketsPage.
                if (!addSubscriptionDialog.visible || !addSubscriptionDialog.bucketsLoading) return
                addSubscriptionDialog.bucketsLoading = false
                addSubscriptionDialog.availableBuckets = list
            }
            function onBucketsFailed(message) {
                if (!addSubscriptionDialog.visible || !addSubscriptionDialog.bucketsLoading) return
                addSubscriptionDialog.bucketsLoading = false
                if (addSubscriptionDialog.protocol === "ESM") addSubscriptionDialog.errorText = message
            }
        }

        contentItem: Column {
            width: addSubscriptionDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Add Subscription"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Deliver the messages published to this topic into an EQS queue, store each one "
                          + "as an object in an ESM bucket, or mail it to an email address."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Deliver to"; color: "#9aa1ac"; font.pixelSize: 12 }
                Row {
                    spacing: 16
                    RadioButton {
                        text: "EQS queue"
                        checked: addSubscriptionDialog.protocol === "SQS"
                        font.pixelSize: 12
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onToggled: if (checked) addSubscriptionDialog.protocol = "SQS"
                    }
                    RadioButton {
                        text: "ESM bucket"
                        checked: addSubscriptionDialog.protocol === "ESM"
                        font.pixelSize: 12
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onToggled: if (checked) {
                            addSubscriptionDialog.protocol = "ESM"
                            addSubscriptionDialog.loadBuckets()
                        }
                    }
                    RadioButton {
                        text: "Email"
                        checked: addSubscriptionDialog.protocol === "EMAIL"
                        font.pixelSize: 12
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onToggled: if (checked) {
                            addSubscriptionDialog.protocol = "EMAIL"
                            emailField.forceActiveFocus()
                        }
                    }
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                visible: addSubscriptionDialog.protocol === "EMAIL"
                Text { text: "Email address"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: emailField
                    width: parent.width
                    placeholderText: "ops@example.com"
                    inputMethodHints: Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase
                    selectByMouse: true
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onAccepted: addSubscriptionDialog.submit()
                }
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: addSubscriptionDialog.emailAddress.length > 0 && !addSubscriptionDialog.emailValid
                           ? "#ffb545" : "#6b7280"
                    font.pixelSize: 11
                    text: addSubscriptionDialog.emailAddress.length > 0 && !addSubscriptionDialog.emailValid
                          ? "That does not look like an email address."
                          : "Each message is mailed to this address. The installation decides whether mail is "
                            + "sent at all and to which domains."
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text {
                    visible: addSubscriptionDialog.protocol === "SQS"
                    text: "Queue"; color: "#9aa1ac"; font.pixelSize: 12
                }
                ComboBox {
                    id: queueCombo
                    visible: addSubscriptionDialog.protocol === "SQS"
                    width: parent.width
                    implicitHeight: 36
                    model: addSubscriptionDialog.availableQueues
                    textRole: "name"
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }
                Text {
                    visible: addSubscriptionDialog.protocol === "SQS" && addSubscriptionDialog.availableQueues.length === 0
                    text: "No queues found in this namespace."
                    color: "#6b7280"
                    font.pixelSize: 12
                }
                Text {
                    visible: addSubscriptionDialog.protocol === "ESM"
                    text: "Bucket"; color: "#9aa1ac"; font.pixelSize: 12
                }
                ComboBox {
                    id: bucketCombo
                    visible: addSubscriptionDialog.protocol === "ESM"
                    width: parent.width
                    implicitHeight: 36
                    model: addSubscriptionDialog.availableBuckets
                    textRole: "name"
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }
                Text {
                    visible: addSubscriptionDialog.protocol === "ESM"
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    text: addSubscriptionDialog.bucketsLoading
                          ? "Loading buckets…"
                          : addSubscriptionDialog.availableBuckets.length === 0
                          ? (addSubscriptionDialog.errorText.length > 0 ? "" : "No buckets found in this namespace.")
                          : "Each message is stored under <topic>/<yyyy>/<mm>/<dd>/<message id>. This needs "
                            + "permission to put objects into the bucket."
                    textFormat: Text.PlainText
                }
                Text {
                    text: addSubscriptionDialog.errorText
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
                    onClicked: addSubscriptionDialog.close()
                }

                BusyIndicator {
                    running: addSubscriptionDialog.subscribing
                    visible: addSubscriptionDialog.subscribing
                    width: 22
                    height: 22
                    anchors.right: subscribeButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: subscribeButton
                    text: "Subscribe"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: addSubscriptionDialog.canSubscribe
                    onClicked: addSubscriptionDialog.submit()
                }
            }
        }
    }

    Dialog {
        id: addTagDialog
        modal: true
        anchors.centerIn: parent
        width: 380
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool saving: false
        property string errorText: ""

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            tagKeyField.text = ""
            tagValueField.text = ""
            addTagDialog.errorText = ""
            addTagDialog.saving = false
            tagKeyField.forceActiveFocus()
        }

        contentItem: Column {
            width: addTagDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Add Tag"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Set a key/value tag on this topic."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Key"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: tagKeyField
                    width: parent.width
                    placeholderText: "e.g. environment"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: tagValueField.forceActiveFocus()
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Value"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: tagValueField
                    width: parent.width
                    placeholderText: "e.g. production"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (saveTagButton.enabled) saveTagButton.clicked()
                }
                Text {
                    text: addTagDialog.errorText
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
                    onClicked: addTagDialog.close()
                }

                BusyIndicator {
                    running: addTagDialog.saving
                    visible: addTagDialog.saving
                    width: 22
                    height: 22
                    anchors.right: saveTagButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: saveTagButton
                    text: "Add"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !addTagDialog.saving && tagKeyField.text.trim().length > 0
                    onClicked: {
                        addTagDialog.errorText = ""
                        addTagDialog.saving = true
                        ensClient.addTopicTag(root.topicErn, tagKeyField.text.trim(), tagValueField.text)
                    }
                }
            }
        }
    }

    // Both settings in one dialog, because they are one decision about what this topic accepts and
    // how long it holds it - and because each is a call of its own, which the user should not have
    // to make twice.
    Dialog {
        id: configurationDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property string errorText: ""
        // How many of the three calls are still outstanding. Only what actually changed is sent, so
        // this is 0 to 3, and the dialog closes when the last one has answered.
        property int pending: 0
        readonly property bool saving: configurationDialog.pending > 0

        // Seconds per unit, in the order the combo lists them.
        readonly property var retentionUnits: [
            { label: "seconds", seconds: 1 },
            { label: "minutes", seconds: 60 },
            { label: "hours", seconds: 3600 },
            { label: "days", seconds: 86400 }
        ]
        readonly property var lengthUnits: [
            { label: "bytes", bytes: 1 },
            { label: "KB", bytes: 1024 },
            { label: "MB", bytes: 1024 * 1024 }
        ]

        readonly property int retentionMode: retentionModeCombo.currentIndex
        readonly property bool retentionIsCustom: configurationDialog.retentionMode === 2

        function retentionSeconds() {
            if (configurationDialog.retentionMode === 0) return 0
            if (configurationDialog.retentionMode === 1) return -1
            const unit = configurationDialog.retentionUnits[retentionUnitCombo.currentIndex]
            return Math.round(Number(retentionValueField.text) * unit.seconds)
        }

        function maxLengthBytes() {
            const unit = configurationDialog.lengthUnits[lengthUnitCombo.currentIndex]
            return Math.round(Number(lengthValueField.text) * unit.bytes)
        }

        // One of the outstanding calls has answered. The dialog closes on the last of them, so a
        // save that changed both settings does not disappear while half of it is still in flight.
        function settled() {
            if (configurationDialog.pending > 0) configurationDialog.pending--
            if (configurationDialog.pending === 0 && configurationDialog.errorText.length === 0)
                configurationDialog.close()
        }

        readonly property bool valid: {
            if (Number(lengthValueField.text) <= 0) return false
            if (!configurationDialog.retentionIsCustom) return true
            return Number(retentionValueField.text) > 0
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        // Opened on the values as they are, in the largest unit they divide into evenly - somebody
        // who set seven days should be shown seven days, not 604800 seconds.
        onOpened: {
            configurationDialog.errorText = ""
            configurationDialog.pending = 0

            let lengthUnit = 0
            let lengthValue = root.maxMessageLength
            if (lengthValue > 0 && lengthValue % (1024 * 1024) === 0) {
                lengthUnit = 2
                lengthValue = lengthValue / (1024 * 1024)
            } else if (lengthValue > 0 && lengthValue % 1024 === 0) {
                lengthUnit = 1
                lengthValue = lengthValue / 1024
            }
            lengthUnitCombo.currentIndex = lengthUnit
            lengthValueField.text = String(lengthValue)

            retentionModeCombo.currentIndex = root.retentionDefault ? 0 : (root.retentionForever ? 1 : 2)

            let retentionUnit = 0
            let retentionValue = root.retentionPeriod > 0 ? root.retentionPeriod : 0
            if (retentionValue > 0 && retentionValue % 86400 === 0) {
                retentionUnit = 3
                retentionValue = retentionValue / 86400
            } else if (retentionValue > 0 && retentionValue % 3600 === 0) {
                retentionUnit = 2
                retentionValue = retentionValue / 3600
            } else if (retentionValue > 0 && retentionValue % 60 === 0) {
                retentionUnit = 1
                retentionValue = retentionValue / 60
            }
            retentionUnitCombo.currentIndex = retentionUnit
            retentionValueField.text = retentionValue > 0 ? String(retentionValue) : ""

            deleteAfterDeliveryBox.checked = root.deleteAfterDelivery
        }

        contentItem: Column {
            width: configurationDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Topic Configuration"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "What this topic accepts, and how long it keeps it. All three apply to messages published "
                          + "from now on - nothing already stored is re-checked or re-stamped."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                id: lengthColumn
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Max message length"; color: "#9aa1ac"; font.pixelSize: 12 }

                Row {
                    width: parent.width
                    spacing: 8

                    TextField {
                        id: lengthValueField
                        width: lengthColumn.width - 132
                        validator: DoubleValidator { bottom: 0; decimals: 3; notation: DoubleValidator.StandardNotation }
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                    ComboBox {
                        id: lengthUnitCombo
                        width: 124
                        model: configurationDialog.lengthUnits.map(u => u.label)
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                    }
                }

                Text {
                    text: configurationDialog.maxLengthBytes() > 0
                          ? "A publish larger than " + SizeFormat.format(configurationDialog.maxLengthBytes()) + " is refused."
                          : "Has to be more than nothing: a topic that accepts no message is what stopping it says, "
                            + "and stopping is reversible."
                    color: configurationDialog.maxLengthBytes() > 0 ? "#6b7280" : "#ffb545"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                id: retentionColumn
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Retention"; color: "#9aa1ac"; font.pixelSize: 12 }

                ComboBox {
                    id: retentionModeCombo
                    width: retentionColumn.width
                    model: ["Follow the installation default", "Keep forever", "Keep for"]
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }

                Row {
                    width: parent.width
                    spacing: 8
                    visible: configurationDialog.retentionIsCustom

                    TextField {
                        id: retentionValueField
                        width: retentionColumn.width - 132
                        validator: DoubleValidator { bottom: 0; decimals: 3; notation: DoubleValidator.StandardNotation }
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                    ComboBox {
                        id: retentionUnitCombo
                        width: 124
                        model: configurationDialog.retentionUnits.map(u => u.label)
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    text: configurationDialog.retentionMode === 0
                          ? "The topic carries no period of its own and follows euclid.modules.ens.retention-period, "
                            + "moving with it whenever the installation's setting changes."
                          : (configurationDialog.retentionMode === 1
                             ? "Messages are stored with no expiry at all, so nothing ever comes along to remove them."
                             : "Each message is stamped with this as it arrives and removed once it is reached.")
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(2)

                CheckBox {
                    id: deleteAfterDeliveryBox
                    text: "Delete messages once every subscriber has them"
                    leftPadding: 0
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: deleteAfterDeliveryBox.checked ? "#ffb545" : "#6b7280"
                    font.pixelSize: 11
                    // The cost said where it is chosen: the topic's copy is what resend-messages
                    // works from, and it is gone the moment the subscriptions have theirs.
                    text: deleteAfterDeliveryBox.checked
                          ? "Each message is deleted as soon as it has been handed to every subscription, so it "
                            + "cannot be resent afterwards. A message on a topic with no subscription is kept for "
                            + "the retention period."
                          : "Messages are kept for the retention period after they have been delivered, so they "
                            + "can still be resent."
                }
            }

            Text {
                text: configurationDialog.errorText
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
                    onClicked: configurationDialog.close()
                }

                BusyIndicator {
                    running: configurationDialog.saving
                    visible: configurationDialog.saving
                    width: 22
                    height: 22
                    anchors.right: saveConfigurationButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: saveConfigurationButton
                    text: "Save"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !configurationDialog.saving && configurationDialog.valid
                    onClicked: {
                        configurationDialog.errorText = ""

                        // Only what moved. They are two actions server-side, and sending one that
                        // changes nothing would write a modification date for a change nobody made.
                        const wantedLength = configurationDialog.maxLengthBytes()
                        const wantedRetention = configurationDialog.retentionSeconds()
                        const wantedDelete = deleteAfterDeliveryBox.checked
                        const lengthChanged = wantedLength !== root.maxMessageLength
                        const retentionChanged = wantedRetention !== root.retentionPeriod
                        const deleteChanged = wantedDelete !== root.deleteAfterDelivery

                        if (!lengthChanged && !retentionChanged && !deleteChanged) {
                            configurationDialog.close()
                            return
                        }

                        configurationDialog.pending = (lengthChanged ? 1 : 0) + (retentionChanged ? 1 : 0) + (deleteChanged ? 1 : 0)
                        if (lengthChanged) ensClient.setTopicMaxMessageLength(root.topicErn, wantedLength)
                        if (retentionChanged) ensClient.setTopicRetention(root.topicErn, wantedRetention)
                        if (deleteChanged) ensClient.setTopicDeleteAfterDelivery(root.topicErn, wantedDelete)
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
                leaf: root.topicName
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.topicName
                    subtitle: root.topicErn
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 8

                    // One button rather than the row menu's pair: here there is one topic and its
                    // state is on the page, so what the button would do is never in question.
                    Button {
                        text: root.stopped ? "Start delivery" : "Stop delivery"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: root.stopped ? "#4cd97b" : "#ffb545"
                        onClicked: {
                            root.deliveryNote = ""
                            if (root.stopped) ensClient.startTopic(root.topicErn)
                            else ensClient.stopTopic(root.topicErn)
                        }
                    }

                    Button {
                        text: "- Purge"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        enabled: root.messages > 0
                        onClicked: ensClient.purgeTopic(root.topicErn)
                    }

                    Button {
                        text: "View Messages"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: root.viewMessages(root.topicErn, root.topicName)
                    }
                }
            }

            Flow {
                width: parent.width
                spacing: 18

                StatCard { title: "Messages"; value: String(root.messages); trend: "published"; trendUp: true; accent: "#4cd97b" }
                StatCard { title: "Size"; value: SizeFormat.format(root.detail("size", 0)); trend: "on disk"; trendUp: true; accent: "#c56bff" }
                StatCard {
                    // Not visible in either card beside it: a stopped topic goes on accepting
                    // publishes, and its message count goes on climbing while nothing is delivered.
                    title: "State"
                    value: root.stopped ? "STOPPED" : "RUNNING"
                    trend: root.stopped ? "publishes are held" : "delivering to subscriptions"
                    trendUp: !root.stopped
                    accent: root.stopped ? "#ffb545" : "#4cd97b"
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                visible: root.deliveryNote.length > 0
                text: root.deliveryNote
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

                        DetailField { width: (identityCol.width - 48) / 3; label: "Owner"; value: root.detail("owner", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Region"; value: root.ernPart(2) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Account ID"; value: root.ernPart(3) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Namespace"; value: root.ernPart(4) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Created"; value: DateFormat.format(root.detail("created", "")) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Modified"; value: DateFormat.format(root.detail("modified", "")) }
                    }

                    // The name above the ERN it is the tail of: it is what every client API and
                    // every command line asks for, so it is the one worth copying most often.
                    DetailField { width: identityCol.width; label: "Topic name"; value: root.topicName; copyable: true }
                    DetailField { width: identityCol.width; label: "Topic ERN"; value: root.topicErn; copyable: true }
                }
            }

            Rectangle {
                width: parent.width
                height: configCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: configCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: configHeader.implicitHeight

                        Text {
                            id: configHeader
                            text: "Configuration"
                            color: "white"
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Button {
                            text: "Edit…"
                            flat: true
                            anchors.right: parent.right
                            anchors.verticalCenter: configHeader.verticalCenter
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            onClicked: configurationDialog.open()
                        }
                    }

                    Grid {
                        width: parent.width
                        columns: 3
                        columnSpacing: 24
                        rowSpacing: Density.space(16)

                        DetailField {
                            width: (configCol.width - 48) / 3
                            label: "Max Message Length"
                            value: SizeFormat.format(root.maxMessageLength)
                        }
                        DetailField {
                            width: (configCol.width - 48) / 3
                            label: "Retention"
                            value: root.retentionText()
                        }
                        DetailField {
                            width: (configCol.width - 48) / 3
                            label: "After Delivery"
                            value: root.deleteAfterDelivery ? "Deleted" : "Kept for retention"
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#6b7280"
                        font.pixelSize: 11
                        // Said here because neither value's effect is visible on this page: nothing
                        // about the topic changes when they do, and what they govern happens to
                        // messages that have not been published yet.
                        text: root.retentionDefault
                              ? "This topic has no retention of its own and follows the installation's setting, "
                                + "moving with it whenever that changes. All three settings apply to messages published "
                                + "from now on."
                              : "All three settings apply to messages published from now on. Retention is stamped on each "
                                + "message as it arrives, so changing it does not reach back to what is already stored."
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: subscriptionsCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: subscriptionsCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: subsHeaderRow.implicitHeight

                        Row {
                            id: subsHeaderRow
                            spacing: 10
                            Text { text: "Subscriptions"; color: "white"; font.pixelSize: 15; font.bold: true }
                        }

                        Button {
                            text: "+ Add"
                            highlighted: true
                            anchors.right: parent.right
                            anchors.verticalCenter: subsHeaderRow.verticalCenter
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            onClicked: addSubscriptionDialog.open()
                        }
                    }

                    DataTable {
                        width: parent.width
                        columns: root.subscriptionColumns
                        rows: root.subscriptionPage
                        totalCount: root.filteredSubscriptions.length
                        pageSize: root.subscriptionPageSize
                        pageIndex: root.clampedSubscriptionPage
                        loading: root.subscriptionsLoading
                        error: root.subscriptionsError
                        lastUpdatedText: root.subscriptionsUpdated
                        rowDeletable: true
                        rowDeleteTooltip: "Delete this subscription"
                        onRowDeleteRequested: (subscription) => deleteSubscriptionDialog.openFor(subscription)
                        searchPlaceholder: "Filter by target..."
                        matchType: root.subscriptionMatchType
                        emptyText: root.subscriptionFilter.length > 0
                                   ? "No subscription matches that."
                                   : "No subscriptions for this topic."
                        sortKey: root.subscriptionSortKey
                        sortAscending: root.subscriptionSortAscending
                        onSearchChanged: (text, matchType) => {
                            root.subscriptionFilter = text
                            root.subscriptionMatchType = matchType
                            root.subscriptionPageIndex = 0
                        }
                        onRefreshRequested: root.refreshSubscriptions()
                        onPageChanged: (index) => { root.subscriptionPageIndex = index }
                        onPageSizeRequested: (size) => {
                            root.subscriptionPageSize = size
                            root.subscriptionPageIndex = 0
                        }
                        onSortRequested: (key, ascending) => {
                            root.subscriptionSortKey = key
                            root.subscriptionSortAscending = ascending
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: tagsCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: tagsCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: tagsHeaderRow.implicitHeight

                        Row {
                            id: tagsHeaderRow
                            Text { text: "Tags"; color: "white"; font.pixelSize: 15; font.bold: true }
                        }

                        Button {
                            text: "+ Add"
                            highlighted: true
                            anchors.right: parent.right
                            anchors.verticalCenter: tagsHeaderRow.verticalCenter
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            onClicked: addTagDialog.open()
                        }
                    }

                    Text {
                        visible: root.tagList().length === 0
                        text: "No tags set for this topic."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    Flow {
                        width: parent.width
                        spacing: 8
                        visible: root.tagList().length > 0

                        Repeater {
                            model: root.tagList()
                            delegate: Rectangle {
                                radius: 8
                                color: "#2c3648"
                                height: Density.row(26)
                                width: chipRow.implicitWidth + 20

                                Row {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: 6

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData + ": " + root.detail("tags", {})[modelData]
                                        color: "#c4c9d1"
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "×"
                                        color: removeArea.containsMouse ? "#ff6b6b" : "#9aa1ac"
                                        font.pixelSize: 13
                                        font.bold: true

                                        MouseArea {
                                            id: removeArea
                                            anchors.fill: parent
                                            anchors.margins: -4
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ensClient.deleteTopicTag(root.topicErn, modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
