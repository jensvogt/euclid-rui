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
    property string sortColumn: "userId"
    property bool sortAscending: true

    property var users: []
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    readonly property var columns: {
        let cols = [
            {
                title: "User ID",
                key: "userId",
                fill: true,
                tooltip: "What the user signs in as, and what names them in a grant. Fixed at "
                         + "registration - there is no action that renames a user."
            },
            {
                title: "Email",
                key: "email",
                tooltip: "The address on the user record. It can be signed in with instead of the "
                         + "user ID, which is why a login form takes either."
            },
            {
                title: "Account ID",
                key: "accountId",
                tooltip: "The user's home account, set at registration. Grants can reach into other "
                         + "accounts; this is the one they belong to."
            },
            {
                title: "Region",
                key: "region",
                tooltip: "The region the user was registered in. Part of the credential scope every "
                         + "signed request is checked against."
            },
            {
                title: "Created",
                key: "created",
                tooltip: "When the user was registered.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            {
                title: "Modified",
                key: "modified",
                tooltip: "When the server last changed the user - a password change counts.",
                formatter: function (v) { return DateFormat.format(v) }
            },
            { title: "Ern", key: "ern", hidden: true }
        ]
        return cols
    }

    signal back()
    signal openUserDetails(string userErn, string userId, var details)

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view users."
            return
        }
        loading = true
        error = ""
        eamClient.fetchUsers(root.prefix, root.pageIndex, root.pageSize,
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
        function onUsersLoaded(list, total) {
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            root.users = list
            root.totalCount = total
            root.lastUpdatedText = DateFormat.now()
        }
        function onUsersFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }
        function onUsersReload() {
            if (root.visible) root.refresh()
        }
        function onUserCreated(userId) {
            createUserDialog.creating = false
            createUserDialog.close()
        }
        function onUserCreateFailed(message) {
            createUserDialog.creating = false
            createUserDialog.errorText = message
        }
    }

    // Not reset between openings beyond what the dialog does itself: the row menu sets userId
    // before every open(), so it always describes the row it was opened from.
    ChangePasswordDialog {
        id: changePasswordDialog
    }

    // Nothing to do with the result here: the rename emits usersReload(), which this page already
    // acts on, so the row comes back under its new id by itself. The details page is the one that
    // has to take the new ERN, because it is showing that one user.
    RenameUserDialog {
        id: renameUserDialog
    }

    Dialog {
        id: createUserDialog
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
            userIdField.text = ""
            passwordField.text = ""
            emailField.text = ""
            accountIdField.text = euclidClient.accountId
            regionField.text = euclidClient.region
            adminCheck.checked = false
            createUserDialog.errorText = ""
            createUserDialog.creating = false
            userIdField.forceActiveFocus()
        }

        contentItem: Column {
            width: createUserDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Create User"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Admin only. The very first user ever registered always becomes an administrator."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "User ID"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: userIdField
                    width: parent.width
                    placeholderText: "e.g. jane.doe"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: passwordField.forceActiveFocus()
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Password"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: passwordField
                    width: parent.width
                    echoMode: TextInput.Password
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: emailField.forceActiveFocus()
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Email"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: emailField
                    width: parent.width
                    placeholderText: "e.g. jane.doe@example.com"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: accountIdField.forceActiveFocus()
                }
                // "If", because nothing says beforehand whether this installation does.
                Text {
                    width: parent.width
                    text: "If this installation verifies email addresses, the user is emailed a code and asked for "
                          + "it the first time they sign in."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }
            }

            Row {
                width: parent.width
                spacing: 12

                Column {
                    width: (parent.width - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Account ID"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: accountIdField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                }

                Column {
                    width: (parent.width - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Region"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: regionField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                }
            }

            CheckBox {
                id: adminCheck
                text: "Grant administrator access"
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
            }

            Text {
                text: createUserDialog.errorText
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
                    onClicked: createUserDialog.close()
                }

                BusyIndicator {
                    running: createUserDialog.creating
                    visible: createUserDialog.creating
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
                    enabled: !createUserDialog.creating && userIdField.text.trim().length > 0
                             && passwordField.text.length > 0 && accountIdField.text.trim().length > 0
                             && regionField.text.trim().length > 0
                    onClicked: {
                        createUserDialog.errorText = ""
                        createUserDialog.creating = true
                        eamClient.createUser(userIdField.text.trim(), passwordField.text, emailField.text.trim(),
                            accountIdField.text.trim(), regionField.text.trim(), adminCheck.checked)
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
                    title: "Users (" + root.totalCount + ")"
                    subtitle: "All users in this deployment."
                }

                Button {
                    text: "+ Add User"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: createUserDialog.open()
                }
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.users
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by user ID prefix..."
                emptyText: "No users found."
                rowsClickable: true
                onRowClicked: (row) => root.openUserDetails(row.ern, row.userId, row)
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
                            root.openUserDetails(row.ern, row.userId, row)
                        }
                    },
                    {
                        text: "Rename…",
                        action: function(row) {
                            renameUserDialog.userId = row.userId
                            renameUserDialog.open()
                        }
                    },
                    {
                        text: "Change Password…",
                        action: function(row) {
                            changePasswordDialog.userId = row.userId
                            changePasswordDialog.open()
                        }
                    },
                    {
                        text: "Delete",
                        action: function(row) {
                            eamClient.deleteUser(row.userId)
                        }
                    }
                ]
            }
        }
    }
}
