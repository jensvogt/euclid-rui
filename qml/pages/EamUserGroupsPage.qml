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
    property string sortColumn: "name"
    property bool sortAscending: true

    property var groups: []
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    readonly property var columns: {
        let cols = [
            {
                title: "Name",
                key: "name",
                fill: true,
                tooltip: "The group's name, unique within its account. A grant made to the group "
                         + "reaches every member."
            },
            {
                title: "Account ID",
                key: "accountId",
                tooltip: "The account the group belongs to."
            },
            {
                title: "Region",
                key: "region",
                tooltip: "The region the group was created in."
            },
            {
                title: "Description",
                key: "description",
                tooltip: "Free text set when the group was created."
            },
            {
                title: "Members",
                key: "userIds",
                tooltip: "How many users are in the group. Open the group to add or remove them.",
                formatter: function (v) { return v ? v.length : 0 }
            },
            {
                title: "Created",
                key: "created",
                tooltip: "When the group was created.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            {
                title: "Modified",
                key: "modified",
                tooltip: "When the server last changed the group - adding or removing a member counts.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            { title: "Ern", key: "ern", hidden: true }
        ]
        return cols
    }

    signal back()
    signal openGroupDetails(string groupErn, string groupName, var details)

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view user groups."
            return
        }
        loading = true
        error = ""
        eamClient.fetchUserGroups(root.prefix, root.pageIndex, root.pageSize,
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
        target: eamClient
        function onUserGroupsLoaded(list, total) {
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            root.groups = list
            root.totalCount = total
            root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onUserGroupsFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }
        function onUserGroupsReload() {
            if (root.visible) root.refresh()
        }
        function onUserGroupCreated(name) {
            createGroupDialog.creating = false
            createGroupDialog.close()
        }
        function onUserGroupCreateFailed(message) {
            createGroupDialog.creating = false
            createGroupDialog.errorText = message
        }
    }

    Dialog {
        id: createGroupDialog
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
            descriptionField.text = ""
            createGroupDialog.errorText = ""
            createGroupDialog.creating = false
            nameField.forceActiveFocus()
        }

        contentItem: Column {
            width: createGroupDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Create User Group"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Admin only. Group names are unique across the deployment. Starts empty - members are added separately."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Name"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: nameField
                    width: parent.width
                    placeholderText: "e.g. platform-admins"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: descriptionField.forceActiveFocus()
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Description (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: descriptionField
                    width: parent.width
                    placeholderText: "e.g. Platform team administrators"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (createButton.enabled) createButton.clicked()
                }
                Text {
                    text: createGroupDialog.errorText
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
                    onClicked: createGroupDialog.close()
                }

                BusyIndicator {
                    running: createGroupDialog.creating
                    visible: createGroupDialog.creating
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
                    enabled: !createGroupDialog.creating && nameField.text.trim().length > 0
                    onClicked: {
                        createGroupDialog.errorText = ""
                        createGroupDialog.creating = true
                        eamClient.createUserGroup(nameField.text.trim(), descriptionField.text.trim())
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
                    title: "User Groups (" + root.totalCount + ")"
                    subtitle: "All user groups in this deployment."
                }

                Button {
                    text: "+ Add Group"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: createGroupDialog.open()
                }
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.groups
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by group name prefix..."
                emptyText: "No user groups found."
                rowsClickable: true
                onRowClicked: (row) => root.openGroupDetails(row.ern, row.name, row)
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
                            root.openGroupDetails(row.ern, row.name, row)
                        }
                    },
                    {
                        text: "Delete",
                        action: function(row) {
                            eamClient.deleteUserGroup(row.name)
                        }
                    }
                ]
            }
        }
    }
}
