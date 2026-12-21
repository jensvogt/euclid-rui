import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// One EKV table, and its items.
//
// The two ways to read a table are the two the store offers, and they are not interchangeable: a
// scan walks every item in no particular order, a query reads one partition in sort-key order and
// is the one that is cheap. So this page does both and says which it is doing, rather than hiding
// the difference behind a single "search" that would sometimes be a table walk.
//
// An item is arbitrary JSON, so it is shown and edited as JSON. There is no partial update in EKV -
// a put replaces whatever was under the key - which is why the editor holds the whole item and
// saving it is a write of all of it.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string tableName: ""
    property var details: ({})

    property string error: ""
    property string actionNote: ""

    function detail(key, fallback) {
        return root.details && root.details[key] !== undefined ? root.details[key] : fallback
    }

    readonly property string partitionKey: String(detail("partitionKey", ""))
    readonly property string partitionKeyType: String(detail("partitionKeyType", "string"))
    readonly property string sortKey: String(detail("sortKey", ""))
    readonly property string sortKeyType: String(detail("sortKeyType", "string"))
    readonly property bool hasSortKey: root.sortKey.length > 0
    readonly property int itemCount: Number(detail("itemCount", 0))

    signal back()

    // ── Items ────────────────────────────────────────────────────────────────

    // "scan" or "query". Which one is running decides what the table below is showing and what the
    // count under it means, so it is state rather than a button that fires and forgets.
    property string readMode: "scan"
    property var items: []
    property int returnedCount: 0
    property int scanTotal: 0
    // How many items the partition holds that matched, as the server counted them. -1 is "not
    // counted": a query that has not run yet, and a server from before EKV counted one.
    property int queryTotal: -1
    property bool itemsLoading: false
    // A request that comes back quickly should not flash a spinner: a 60ms flicker reads as a
    // glitch, not as progress. So itemsLoading is the truth about the request and itemsBusy is
    // what the screen shows, and the two part company for the first half second - which is about
    // where a wait stops feeling instant. A sort over a large table is the one that gets there,
    // since it is the server that orders the rows and it has to walk them to do it.
    property bool itemsBusy: false
    // What the wait is for. A sort is worth naming because the rows are already on screen: with
    // no word for it the table just sits there looking unchanged.
    property string itemsBusyNote: "Loading…"
    property string itemsError: ""
    property string itemsUpdatedText: "—"

    property int itemPageIndex: 0
    // Ten rather than the twenty-five other listings start at: an item is a whole document, shown
    // with its key columns and a summary of its attributes, so a page of them is a lot more to
    // read than a page of queues. The size field above the table raises it per session.
    property int itemPageSize: 10

    // The query, as it was last run - not as it is typed. A page that re-read itself from the
    // fields would change what it is showing while somebody is still editing them.
    property string queryPartitionValue: ""
    property string querySortOperator: ""
    property string querySortValue: ""
    property string querySortUpper: ""
    property bool queryForward: true

    // What the scan is ordered by: "pk", "sk" or "modified", and empty for the store's own key
    // order. Sorted by the server, because a page is one page of a scan - reordering the rows in
    // hand would sort this page and call the table sorted.
    //
    // A query has an order of its own: it walks one partition in sort-key order, forwards or
    // back, so there the sort key's header flips that direction instead and the other columns do
    // not offer what the query cannot honour.
    // What a scan is narrowed to. The question a query cannot answer: a query is bounded by one
    // partition, and "what changed since Friday" or "which ones are OPEN" names none.
    property string scanModifiedFrom: ""
    property string scanModifiedTo: ""
    property string scanAttributeName: ""
    property string scanAttributeOperator: ""
    property string scanAttributeValue: ""
    property string scanAttributeUpper: ""
    property string scanAttributeType: "string"

    readonly property bool scanNarrowed: root.scanModifiedFrom.length > 0 || root.scanModifiedTo.length > 0
                                         || (root.scanAttributeName.length > 0 && root.scanAttributeOperator.length > 0)

    // Half an attribute condition is not one, and the server refuses it rather than quietly
    // dropping it - so the button says so before the round trip.
    readonly property bool scanFilterValid: root.scanAttributeOperator.length === 0
            || (root.scanAttributeName.length > 0
                && root.keyTextValid(root.scanAttributeValue, root.scanAttributeType)
                && (root.scanAttributeOperator !== "between"
                    || root.keyTextValid(root.scanAttributeUpper, root.scanAttributeType))
                && (root.scanAttributeOperator !== "begins-with" || root.scanAttributeType === "string"))

    property string itemSortColumn: ""
    property bool itemSortAscending: true

    // The operators the server takes, in the order they read: everything, then the comparisons,
    // then the two that are neither.
    readonly property var sortOperators: ["(whole partition)", "eq", "lt", "le", "gt", "ge", "between", "begins-with"]

    // A key value as EKV wants it typed. The table says which type its key is, so a number key is
    // sent as a JSON number rather than as the text somebody typed - which is the distinction the
    // store checks the key against.
    function typedKeyValue(text, type) {
        return type === "number" ? Number(text) : String(text)
    }

    function keyTextValid(text, type) {
        if (String(text).length === 0) return false
        return type !== "number" || !isNaN(Number(text))
    }

    // The key of one row, built from what the table is keyed on. Everything else in the row is an
    // attribute, and sending it would be a caller who thinks the table is keyed on something it is
    // not - which EKV refuses rather than answering with the wrong item.
    function keyFor(row) {
        const key = ({})
        key[root.partitionKey] = row[root.partitionKey]
        if (root.hasSortKey) key[root.sortKey] = row[root.sortKey]
        return key
    }

    // EKV's own timestamps, and the JSON this page attaches - none of them are attributes, so none
    // of them belong in a count or a preview of what an item holds.
    readonly property var reservedNames: ["_created", "_modified", "_json"]

    function attributeNames(item) {
        if (!item) return []
        return Object.keys(item).filter(name =>
            root.reservedNames.indexOf(name) < 0 && name !== root.partitionKey
            && (!root.hasSortKey || name !== root.sortKey)).sort()
    }

    // A value in a cell. An attribute may be an object or a list, and String() on one of those is
    // "[object Object]", which says nothing at all.
    function cellText(value) {
        if (value === undefined || value === null) return "—"
        if (typeof value === "object") return JSON.stringify(value)
        return String(value)
    }

    // What an item holds, past its key: the first few attributes, named. A count would be the same
    // number for every row and tell nobody which item they are looking at.
    function attributeSummary(item) {
        const names = root.attributeNames(item)
        if (names.length === 0) return "—"
        const shown = names.slice(0, 3).map(name => name + ": " + root.cellText(item[name]))
        return shown.join(" · ") + (names.length > 3 ? " · +" + (names.length - 3) + " more" : "")
    }

    readonly property var itemColumns: {
        // Rebuilt when the key schema arrives: the columns of an item table are the table's own key
        // attributes, which are not known until "get-table" has answered.
        const columns = [{
            title: root.partitionKey.length > 0 ? root.partitionKey : "Partition key",
            key: root.partitionKey,
            // Only a scan can be reordered; a query's order is the partition's own.
            sortable: root.readMode === "scan",
            tooltip: "This table's partition key. Sortable only while scanning - a query returns "
                     + "one partition, whose order is the partition's own.",
            formatter: function (v) { return root.cellText(v) }
        }]
        if (root.hasSortKey) {
            columns.push({
                title: root.sortKey,
                key: root.sortKey,
                // In a query this is the direction the partition is walked in, which is a real
                // choice the store offers - so the header stays live and flips it.
                sortable: true,
                tooltip: "This table's sort key, which orders items inside a partition. In a query "
                         + "this header flips the direction the partition is walked in.",
                formatter: function (v) { return root.cellText(v) }
            })
        }
        columns.push({
            title: "Attributes",
            key: "_json",
            fill: true,
            sortable: false,
            tooltip: "Everything on the item besides its keys, summarised. Open a row to see the "
                     + "whole item.",
            formatter: function (v, row) { return root.attributeSummary(row) },
            colorFor: function (v, row) { return root.attributeNames(row).length === 0 ? "#6b7280" : "#c4c9d1" }
        })
        columns.push({
            title: "Modified",
            key: "_modified",
            sortable: root.readMode === "scan",
            tooltip: "When the item was last written. Sortable only while scanning, for the same "
                     + "reason the partition key is.",
            formatter: function (v) { return DateFormat.format(v) }
        })
        return columns
    }

    // What the table is told it holds. A scan knows, and a query now does too: EKV counts the
    // index entries over the range the query just walked, which is one partition rather than the
    // whole table, and reports it as "total".
    //
    // The old guess is kept for the case where it does not arrive - an installation whose EKV
    // module predates the count. It reports a full page as one row more than it has, which makes
    // "Next" available and claims nothing else; a total of zero in its place would take the Next
    // button away and strand the reader on page one.
    readonly property int itemTotalCount: {
        if (root.readMode === "scan") return root.scanTotal
        if (root.queryTotal >= 0) return root.queryTotal
        return root.itemPageIndex * root.itemPageSize + root.returnedCount
               + (root.returnedCount === root.itemPageSize ? 1 : 0)
    }

    // Which column header shows the arrow. The server is told "pk"/"sk"/"modified"; the table
    // knows its columns by the table's own attribute names, so the two are translated here rather
    // than leaking either vocabulary into the other.
    readonly property string itemSortKeyShown: {
        if (root.readMode === "query") return root.hasSortKey ? root.sortKey : ""
        if (root.itemSortColumn === "pk") return root.partitionKey
        if (root.itemSortColumn === "sk") return root.sortKey
        if (root.itemSortColumn === "modified") return "_modified"
        return ""
    }
    readonly property bool itemSortAscendingShown: root.readMode === "query" ? root.queryForward
                                                                             : root.itemSortAscending

    Timer {
        id: itemsBusyTimer
        interval: 500
        onTriggered: root.itemsBusy = root.itemsLoading
    }

    onItemsLoadingChanged: {
        if (root.itemsLoading) {
            itemsBusyTimer.restart()
        } else {
            // Down at once, however long it was up: the answer is here, and a spinner that
            // lingers past it is lying about the state of the table.
            itemsBusyTimer.stop()
            root.itemsBusy = false
        }
    }

    function sortItemsBy(columnKey, ascending) {
        // A query is walked forwards or back through one partition; nothing else about its order
        // is ours to choose, so only the sort key's header does anything here.
        if (root.readMode === "query") {
            if (!root.hasSortKey || columnKey !== root.sortKey) return
            root.queryForward = ascending
        } else {
            root.itemSortColumn = columnKey === root.partitionKey ? "pk"
                                : (root.hasSortKey && columnKey === root.sortKey) ? "sk"
                                : columnKey === "_modified" ? "modified" : ""
            root.itemSortAscending = ascending
        }
        // Back to the first page: a page index means something different under a new order, and
        // staying on page four of the old one lands somewhere arbitrary in the new.
        root.itemPageIndex = 0
        root.loadItems("Sorting…")
    }

    // A date on its own means the whole day, which is what somebody typing one means: the start
    // of it where it is the lower bound, the end where it is the upper. The server takes ISO-8601
    // and would otherwise read a bare date as midnight and exclude everything after it.
    function isoBound(text, endOfDay) {
        const value = String(text).trim()
        if (value.length === 0) return ""
        if (value.indexOf("T") >= 0) return value
        return value + (endOfDay ? "T23:59:59Z" : "T00:00:00Z")
    }

    function scanNarrowing() {
        const narrow = {
            modifiedFrom: root.isoBound(root.scanModifiedFrom, false),
            modifiedTo: root.isoBound(root.scanModifiedTo, true)
        }
        if (root.scanAttributeName.length > 0 && root.scanAttributeOperator.length > 0) {
            narrow.attributeName = root.scanAttributeName
            narrow.attributeOperator = root.scanAttributeOperator
            narrow.attributeValue = root.typedKeyValue(root.scanAttributeValue, root.scanAttributeType)
            narrow.attributeUpper = root.scanAttributeOperator === "between"
                    ? root.typedKeyValue(root.scanAttributeUpper, root.scanAttributeType) : ""
        }
        return narrow
    }

    function applyScanNarrowing() {
        root.readMode = "scan"
        root.itemPageIndex = 0
        root.loadItems()
    }

    function clearScanNarrowing() {
        root.scanModifiedFrom = ""
        root.scanModifiedTo = ""
        root.scanAttributeName = ""
        root.scanAttributeOperator = ""
        root.scanAttributeValue = ""
        root.scanAttributeUpper = ""
        root.scanAttributeType = "string"
        root.itemPageIndex = 0
        root.loadItems()
    }

    function loadItems(note) {
        if (!root.loggedIn || root.tableName.length === 0)
            return
        root.itemsBusyNote = note !== undefined ? note : "Loading…"
        root.itemsLoading = true
        root.itemsError = ""
        if (root.readMode === "query") {
            ekvClient.queryItems(root.tableName,
                root.typedKeyValue(root.queryPartitionValue, root.partitionKeyType),
                root.querySortOperator,
                root.querySortOperator.length > 0 ? root.typedKeyValue(root.querySortValue, root.sortKeyType) : "",
                root.querySortOperator === "between" ? root.typedKeyValue(root.querySortUpper, root.sortKeyType) : "",
                root.queryForward, root.itemPageIndex, root.itemPageSize)
        } else {
            ekvClient.scanItems(root.tableName, root.itemPageIndex, root.itemPageSize,
                                root.itemSortColumn, root.itemSortAscending ? "asc" : "desc",
                                root.scanNarrowing())
        }
    }

    function refresh() {
        if (!root.loggedIn || root.tableName.length === 0)
            return
        root.error = ""
        // The count is the only thing about a table that moves, and it is counted rather than kept -
        // so the table is re-read here rather than carried over from the row that was clicked.
        ekvClient.fetchTable(root.tableName)
        root.loadItems()
    }

    onVisibleChanged: if (visible) refresh()
    onTableNameChanged: {
        // A different table is a different key schema, so nothing about the last one survives.
        root.readMode = "scan"
        root.items = []
        root.itemPageIndex = 0
        root.itemSortColumn = ""
        root.itemSortAscending = true
        root.scanModifiedFrom = ""
        root.scanModifiedTo = ""
        root.scanAttributeName = ""
        root.scanAttributeOperator = ""
        root.scanAttributeValue = ""
        root.scanAttributeUpper = ""
        root.queryPartitionValue = ""
        root.querySortOperator = ""
        root.querySortValue = ""
        root.querySortUpper = ""
        root.queryTotal = -1
        root.actionNote = ""
        if (visible) refresh()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default, same as every list here: a table that reloads while it
        // is being read moves rows out from under the pointer.
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0
                 && root.visible && root.loggedIn
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: ekvClient

        function onTableLoaded(name, table) {
            if (name !== root.tableName) return
            root.details = table
            root.error = ""
        }
        function onTableFailed(name, message) {
            if (name !== root.tableName) return
            root.error = message
        }
        function onItemsLoaded(table, list, count, total) {
            if (table !== root.tableName) return
            root.itemsLoading = false
            root.itemsError = ""
            root.items = list
            root.returnedCount = count
            // Each mode keeps its own: the scan total is what the stat card above shows, and it
            // is left alone while a query is on screen rather than blinking to the partition's
            // count and back.
            if (root.readMode === "query") root.queryTotal = total
            else if (total >= 0) root.scanTotal = total
            root.itemsUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onItemsFailed(table, message) {
            if (table !== root.tableName) return
            root.itemsLoading = false
            root.itemsError = message
        }
        function onItemsReload(table) {
            if (table !== root.tableName) return
            root.refresh()
        }
        function onItemPut(table, item) {
            if (table !== root.tableName) return
            itemDialog.saving = false
            itemDialog.close()
            root.actionNote = "Item written."
        }
        function onItemPutFailed(message) {
            itemDialog.saving = false
            itemDialog.errorText = message
        }
        function onItemDeleted(table, deleted) {
            if (table !== root.tableName) return
            root.actionNote = deleted ? "Item deleted." : "Nothing was deleted: no item is stored under that key."
        }
        function onItemDeleteFailed(message) {
            root.itemsError = message
        }
        function onTableDeleted(name, deletedItems) {
            // Nothing left to show; the list is where a deleted table's absence makes sense.
            if (name === root.tableName) root.back()
        }
        function onTableDeleteFailed(message) {
            root.error = message
        }
    }

    // One dialog for reading, writing and adding: an item is its JSON either way, and the only
    // difference is whether there was one to begin with.
    Dialog {
        id: itemDialog
        modal: true
        anchors.centerIn: parent
        width: 620
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool saving: false
        property string errorText: ""
        // Set when an existing item is open; empty when a new one is being written. Only decides
        // what the dialog says and whether Delete is offered - the write is a put either way.
        property var editingItem: null

        readonly property bool isNew: itemDialog.editingItem === null

        function openFor(item) {
            itemDialog.editingItem = item
            itemDialog.errorText = ""
            itemDialog.saving = false
            itemDialog.open()
            // A skeleton rather than an empty box for a new item: the key attributes are not
            // optional, and nobody should have to go and look up what this table is keyed on.
            if (item) {
                itemEditor.text = String(item._json)
            } else {
                const skeleton = ({})
                skeleton[root.partitionKey] = root.partitionKeyType === "number" ? 0 : ""
                if (root.hasSortKey)
                    skeleton[root.sortKey] = root.sortKeyType === "number" ? 0 : ""
                itemEditor.text = JSON.stringify(skeleton, null, 2)
            }
            itemEditor.forceActiveFocus()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: itemDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text {
                    text: itemDialog.isNew ? "Add Item" : "Item"
                    color: "white"
                    font.pixelSize: 18
                    font.bold: true
                }
                Text {
                    text: "There is no partial update: a write replaces whatever is stored under this key, so what "
                          + "is saved is the whole item. \"_created\" and \"_modified\" are EKV's own and are "
                          + "ignored on the way back in."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Rectangle {
                width: parent.width
                height: 300
                radius: 8
                color: "#14161b"
                border.color: "#2c313c"
                border.width: 1
                clip: true

                ScrollView {
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true

                    TextArea {
                        id: itemEditor
                        selectByMouse: true
                        wrapMode: TextArea.NoWrap
                        color: "#c4c9d1"
                        font.family: "monospace"
                        font.pixelSize: 12
                        Material.accent: "#4f8cff"
                        // The panel behind it already draws the frame.
                        background: null
                    }
                }
            }

            Text {
                text: itemDialog.errorText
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
                    text: "Close"
                    flat: true
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    onClicked: itemDialog.close()
                }

                Button {
                    text: "Delete"
                    flat: true
                    anchors.left: parent.left
                    anchors.leftMargin: 88
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !itemDialog.isNew
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    onClicked: {
                        root.actionNote = ""
                        ekvClient.deleteItem(root.tableName, root.keyFor(itemDialog.editingItem))
                        itemDialog.close()
                    }
                }

                BusyIndicator {
                    running: itemDialog.saving
                    visible: itemDialog.saving
                    width: 22
                    height: 22
                    anchors.right: saveItemButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: saveItemButton
                    text: "Save"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !itemDialog.saving && itemEditor.text.trim().length > 0
                    onClicked: {
                        itemDialog.errorText = ""
                        itemDialog.saving = true
                        root.actionNote = ""
                        ekvClient.putItem(root.tableName, itemEditor.text)
                    }
                }
            }
        }
    }

    Dialog {
        id: deleteTableDialog
        modal: true
        anchors.centerIn: parent
        width: 420
        padding: 28
        standardButtons: Dialog.NoButton

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deleteTableDialog.availableWidth
            spacing: Density.space(18)

            Text { text: "Delete Table"; color: "white"; font.pixelSize: 18; font.bold: true }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: "\"" + root.tableName + "\" and the " + root.itemCount + " item(s) in it. There is no undo "
                      + "and no copy: anything reading these items by key starts failing the next time it asks."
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
                    onClicked: deleteTableDialog.close()
                }

                Button {
                    text: "Delete"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    onClicked: {
                        ekvClient.deleteTable(root.tableName)
                        deleteTableDialog.close()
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
                leaf: root.tableName
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.tableName
                    subtitle: root.detail("ern", "")
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 10

                    Button {
                        text: "+ Add Item"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: root.partitionKey.length > 0
                        onClicked: itemDialog.openFor(null)
                    }
                    Button {
                        text: "Delete"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        onClicked: deleteTableDialog.open()
                    }
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ff6b6b"
                font.pixelSize: 12
                visible: root.error.length > 0
                text: root.error
            }

            Flow {
                width: parent.width
                spacing: 18

                StatCard {
                    title: "Items"
                    value: String(root.itemCount)
                    trend: "counted, not kept"
                    trendUp: true
                    accent: "#4f8cff"
                }
                StatCard {
                    title: "Partition key"
                    value: root.partitionKey.length > 0 ? root.partitionKey : "—"
                    trend: root.partitionKeyType
                    trendUp: true
                    accent: "#c56bff"
                }
                StatCard {
                    title: "Sort key"
                    value: root.hasSortKey ? root.sortKey : "none"
                    // A table without one is not lacking anything: its partition key identifies an
                    // item on its own, and a write to that key replaces what was there.
                    trend: root.hasSortKey ? root.sortKeyType : "one item per partition key"
                    trendUp: true
                    accent: root.hasSortKey ? "#4cd97b" : "#9aa1ac"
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

                        DetailField { width: (identityCol.width - 48) / 3; label: "Table"; value: root.tableName; copyable: true }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Created"; value: DateFormat.format(root.detail("created", "")) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Modified"; value: DateFormat.format(root.detail("modified", "")) }
                    }

                    DetailField { width: identityCol.width; label: "Table ERN"; value: root.detail("ern", "—"); copyable: true }
                }
            }

            // ── Items ────────────────────────────────────────────────────────
            Column {
                width: parent.width
                spacing: Density.space(14)

                Row {
                    spacing: 10
                    Text {
                        text: root.readMode === "scan" ? "Items" : "Query results"
                        color: "white"
                        font.pixelSize: 15
                        font.bold: true
                    }
                    BusyIndicator {
                        running: root.itemsBusy
                        visible: root.itemsBusy
                        width: 18
                        height: 18
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    text: root.readMode === "scan"
                          ? "A scan reads every item in the table, a page at a time and in no particular order. It is "
                            + "the way in when the partition is not known, and it is the expensive one."
                          : "A query reads one partition, in sort-key order. It is the cheap read, and the one an "
                            + "application should be making."
                }

                Rectangle {
                    width: parent.width
                    height: queryCol.implicitHeight + 32
                    radius: 14
                    color: "#20242e"
                    border.color: "#2c313c"
                    border.width: 1

                    Column {
                        id: queryCol
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 16
                        spacing: Density.space(12)

                        Row {
                            spacing: 10

                            Button {
                                text: "Scan"
                                flat: root.readMode !== "scan"
                                highlighted: root.readMode === "scan"
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                onClicked: {
                                    root.readMode = "scan"
                                    root.itemPageIndex = 0
                                    root.loadItems()
                                }
                            }
                            Button {
                                text: "Query"
                                flat: root.readMode !== "query"
                                highlighted: root.readMode === "query"
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                onClicked: {
                                    root.readMode = "query"
                                    root.itemPageIndex = 0
                                    // Not run yet: a query needs a partition, and the fields below
                                    // are where it is named.
                                    root.items = []
                                    root.returnedCount = 0
                                    root.queryTotal = -1
                                }
                            }
                        }

                        // Narrowing a scan, which is the other question: a query is bounded by
                        // one partition, so "what changed since Friday" and "which ones are OPEN"
                        // have nowhere to go there. The database does the narrowing - the table is
                        // read either way, and what changes is how much of it comes back.
                        Flow {
                            id: scanFilterRow
                            width: parent.width
                            spacing: 10
                            visible: root.readMode === "scan"

                            Column {
                                spacing: Density.space(4)
                                Text { text: "Modified from"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    width: 150
                                    text: root.scanModifiedFrom
                                    placeholderText: "2026-10-01"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    onTextEdited: root.scanModifiedFrom = text
                                    Keys.onReturnPressed: root.applyScanNarrowing()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                Text { text: "to"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    width: 150
                                    text: root.scanModifiedTo
                                    placeholderText: "2026-10-31"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    onTextEdited: root.scanModifiedTo = text
                                    Keys.onReturnPressed: root.applyScanNarrowing()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                Text { text: "Attribute"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    width: 150
                                    text: root.scanAttributeName
                                    // Any attribute, not only a key one: reaching a key is what
                                    // the query beside this is for.
                                    placeholderText: "e.g. status"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    onTextEdited: root.scanAttributeName = text
                                    Keys.onReturnPressed: root.applyScanNarrowing()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                Text { text: "is"; color: "#9aa1ac"; font.pixelSize: 11 }
                                ComboBox {
                                    width: 130
                                    model: ["", "eq", "lt", "le", "gt", "ge", "between", "begins-with"]
                                    currentIndex: Math.max(0, model.indexOf(root.scanAttributeOperator))
                                    Material.theme: Material.Dark
                                    Material.accent: "#4f8cff"
                                    onActivated: root.scanAttributeOperator = textAt(index)
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                Text { text: "value"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    width: 150
                                    text: root.scanAttributeValue
                                    enabled: root.scanAttributeOperator.length > 0
                                    placeholderText: root.scanAttributeType === "number" ? "a number" : "a value"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    onTextEdited: root.scanAttributeValue = text
                                    Keys.onReturnPressed: root.applyScanNarrowing()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                visible: root.scanAttributeOperator === "between"
                                Text { text: "and"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    width: 150
                                    text: root.scanAttributeUpper
                                    placeholderText: "upper bound"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    onTextEdited: root.scanAttributeUpper = text
                                    Keys.onReturnPressed: root.applyScanNarrowing()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                // Typed, because the store compares a number as a number - the
                                // same reason a sort key declares a type. An attribute carries no
                                // declared type, so this is the only place it can be said.
                                Text { text: "as"; color: "#9aa1ac"; font.pixelSize: 11 }
                                ComboBox {
                                    width: 110
                                    model: ["string", "number"]
                                    currentIndex: Math.max(0, model.indexOf(root.scanAttributeType))
                                    Material.theme: Material.Dark
                                    Material.accent: "#4f8cff"
                                    onActivated: root.scanAttributeType = textAt(index)
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                Text { text: " "; color: "#9aa1ac"; font.pixelSize: 11 }
                                Row {
                                    spacing: 8
                                    Button {
                                        text: "Apply"
                                        highlighted: true
                                        Material.theme: Material.Dark
                                        Material.accent: "#4f8cff"
                                        enabled: !root.itemsLoading && root.scanFilterValid
                                        onClicked: root.applyScanNarrowing()
                                    }
                                    Button {
                                        text: "Clear"
                                        flat: true
                                        visible: root.scanNarrowed
                                        Material.theme: Material.Dark
                                        onClicked: root.clearScanNarrowing()
                                    }
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: "#e0a458"
                            font.pixelSize: 11
                            visible: root.readMode === "scan" && root.scanAttributeOperator === "begins-with"
                                     && root.scanAttributeType !== "string"
                            text: "⚠ \"begins-with\" only applies to a string: a prefix of a number is not a thing."
                        }

                        Row {
                            width: parent.width
                            spacing: 10
                            visible: root.readMode === "query"

                            Column {
                                spacing: Density.space(4)
                                Text {
                                    text: root.partitionKey.length > 0 ? root.partitionKey : "Partition key"
                                    color: "#9aa1ac"
                                    font.pixelSize: 11
                                }
                                TextField {
                                    id: partitionValueField
                                    width: 180
                                    placeholderText: root.partitionKeyType === "number" ? "a number" : "a value"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    Keys.onReturnPressed: if (runQueryButton.enabled) runQueryButton.clicked()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                visible: root.hasSortKey
                                Text { text: "Sort condition"; color: "#9aa1ac"; font.pixelSize: 11 }
                                ComboBox {
                                    id: sortOperatorCombo
                                    width: 170
                                    model: root.sortOperators
                                    Material.theme: Material.Dark
                                    Material.accent: "#4f8cff"
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                visible: root.hasSortKey && sortOperatorCombo.currentIndex > 0
                                Text { text: root.sortKey; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    id: sortValueField
                                    width: 150
                                    placeholderText: root.sortKeyType === "number" ? "a number" : "a value"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    Keys.onReturnPressed: if (runQueryButton.enabled) runQueryButton.clicked()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                visible: root.hasSortKey && sortOperatorCombo.currentText === "between"
                                Text { text: "and"; color: "#9aa1ac"; font.pixelSize: 11 }
                                TextField {
                                    id: sortUpperField
                                    width: 150
                                    placeholderText: root.sortKeyType === "number" ? "a number" : "a value"
                                    Material.accent: "#4f8cff"
                                    selectByMouse: true
                                    Keys.onReturnPressed: if (runQueryButton.enabled) runQueryButton.clicked()
                                }
                            }

                            Column {
                                spacing: Density.space(4)
                                visible: root.hasSortKey
                                Text { text: "Order"; color: "#9aa1ac"; font.pixelSize: 11 }
                                ComboBox {
                                    id: forwardCombo
                                    width: 140
                                    model: ["ascending", "descending"]
                                    Material.theme: Material.Dark
                                    Material.accent: "#4f8cff"
                                }
                            }

                            Button {
                                id: runQueryButton
                                text: "Run"
                                highlighted: true
                                anchors.bottom: parent.bottom
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: !root.itemsLoading
                                         && root.keyTextValid(partitionValueField.text, root.partitionKeyType)
                                         && (sortOperatorCombo.currentIndex === 0
                                             || root.keyTextValid(sortValueField.text, root.sortKeyType))
                                         && (sortOperatorCombo.currentText !== "between"
                                             || root.keyTextValid(sortUpperField.text, root.sortKeyType))
                                onClicked: {
                                    // Copied into the page's own state first: what is on screen is
                                    // the query that ran, not the one being typed.
                                    root.queryPartitionValue = partitionValueField.text
                                    root.querySortOperator = sortOperatorCombo.currentIndex === 0
                                                             ? "" : sortOperatorCombo.currentText
                                    root.querySortValue = sortValueField.text
                                    root.querySortUpper = sortUpperField.text
                                    root.queryForward = forwardCombo.currentIndex === 0
                                    root.itemPageIndex = 0
                                    root.loadItems()
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: "#6b7280"
                            font.pixelSize: 11
                            visible: root.readMode === "query" && !root.hasSortKey
                            text: "This table has no sort key, so a partition holds one item and a query answers with "
                                  + "it alone. There is nothing to narrow by."
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: "#e0a458"
                            font.pixelSize: 11
                            visible: root.readMode === "query" && sortOperatorCombo.currentText === "begins-with"
                                     && root.sortKeyType !== "string"
                            text: "⚠ \"begins-with\" only applies to a string sort key: a prefix of a number is not a "
                                  + "thing, and the store refuses it rather than answering with nonsense."
                        }
                    }
                }

                DataTable {
                    id: itemTable
                    width: parent.width
                    columns: root.itemColumns
                    rows: root.items
                    totalCount: root.itemTotalCount
                    pageSize: root.itemPageSize
                    pageIndex: root.itemPageIndex
                    loading: root.itemsBusy
                    error: root.itemsError
                    lastUpdatedText: root.itemsUpdatedText
                    // The store has no search over items: a scan takes a page, a query takes a
                    // partition, and neither takes a substring. The two buttons above are the
                    // filter, so a search box here would be one that does nothing.
                    searchable: false
                    emptyText: root.readMode === "query"
                               ? "No item in that partition matches."
                               : "No items in this table."
                    rowsClickable: true

                    sortKey: root.itemSortKeyShown
                    sortAscending: root.itemSortAscendingShown
                    onSortRequested: (key, ascending) => root.sortItemsBy(key, ascending)

                    onRowClicked: (row) => itemDialog.openFor(row)
                    onRefreshRequested: root.refresh()
                    onPageChanged: (index) => {
                        root.itemPageIndex = index
                        root.loadItems()
                    }
                    onPageSizeRequested: (size) => {
                        root.itemPageSize = size
                        root.itemPageIndex = 0
                        root.loadItems()
                    }

                    contextMenuActions: [
                        {
                            text: "Open…",
                            action: function(row) { itemDialog.openFor(row) }
                        },
                        {
                            text: "Delete",
                            action: function(row) {
                                root.actionNote = ""
                                ekvClient.deleteItem(root.tableName, root.keyFor(row))
                            }
                        }
                    ]

                    // Over the rows, not instead of them: the rows that are up are the previous
                    // answer, and veiling them says "this is being replaced" where blanking them
                    // would throw away the only thing there is to look at while waiting.
                    Rectangle {
                        anchors.fill: parent
                        color: "#b312151b"
                        visible: opacity > 0
                        opacity: root.itemsBusy ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                        // Nothing underneath should be clickable through the veil - a sort landing
                        // on a row the user clicked in the meantime is not what they asked for.
                        MouseArea { anchors.fill: parent; enabled: root.itemsBusy }

                        Column {
                            anchors.centerIn: parent
                            spacing: Density.space(10)
                            BusyIndicator {
                                running: root.itemsBusy
                                width: 48
                                height: 48
                                anchors.horizontalCenter: parent.horizontalCenter
                                Material.accent: "#4f8cff"
                            }
                            Text {
                                text: root.itemsBusyNote
                                color: "#9aa1ac"
                                font.pixelSize: 12
                                anchors.horizontalCenter: parent.horizontalCenter
                            }
                        }
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    visible: root.readMode === "query"
                             && (root.queryTotal > 0 || root.returnedCount > 0)
                    // The partition's own count when the server sent one, and what came back when
                    // it did not - never a page count inferred from a full page, which would be a
                    // guess printed as a fact.
                    text: root.queryTotal >= 0
                          ? "Found " + root.queryTotal + " item(s) in this partition."
                          : "Found " + root.returnedCount + " item(s) in this partition."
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
}
