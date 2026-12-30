import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// What EAM actually lets an admin change about an existing user: group membership, namespace
// grants, the user ID, the email address, and the password. The last three go through actions of
// their own rather than being fields on a form - each is a way in rather than a detail recorded
// about somebody, and each is refused on its own terms (an id or an address another user holds, a
// password that has to be proved). Region, home account and the admin flag are fixed at
// registration - there is no "update-user" action server-side - so those stay read-only rather
// than becoming fields that would silently do nothing.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string userId: ""
    property string userErn: ""
    property var details: ({})

    // Every group in the deployment, each flagged with whether this user is in it.
    property var groups: []
    property string groupsError: ""
    property bool groupsLoading: false
    property string groupsUpdated: "—"

    // The two halves of root.groups: the table shows the groups this user is in, the add dialog
    // offers the rest.
    readonly property var memberGroups: root.groups.filter(g => g.member)
    readonly property var otherGroups: root.groups.filter(g => !g.member)

    // Filter, page and sort for the table, all client-side: fetchGroupMemberships() answers with
    // every group at once. The same arrangement as the member table on EamUserGroupDetailsPage.
    property string groupFilter: ""
    property string groupMatchType: "contains"
    property int groupPageIndex: 0
    property int groupPageSize: 10
    property string groupSortColumn: "name"
    property bool groupSortAscending: true

    readonly property var filteredGroups: {
        const key = root.groupSortColumn
        const direction = root.groupSortAscending ? 1 : -1
        return root.memberGroups
            .filter(g => TextMatch.matchesAny([g.name, g.description, g.ern], root.groupFilter, root.groupMatchType, true))
            .sort((a, b) => String(a[key]).localeCompare(String(b[key])) * direction)
    }
    // Clamped, so removing the last group of the last page does not leave an empty page showing.
    readonly property int clampedGroupPage: Math.min(root.groupPageIndex,
        Math.max(0, Math.ceil(root.filteredGroups.length / root.groupPageSize) - 1))
    readonly property var groupPage: root.filteredGroups.slice(
        root.clampedGroupPage * root.groupPageSize,
        (root.clampedGroupPage + 1) * root.groupPageSize)

    readonly property var groupColumns: [
        {
            title: "Group",
            key: "name",
            width: 260,
            tooltip: "The group's name. What is granted to the group applies to this user too."
        },
        {
            title: "Description",
            key: "description",
            fill: true,
            tooltip: "What the group is for, or a dash if it was created without a description.",
            formatter: function (value) { return String(value).length > 0 ? value : "—" }
        },
        // Searchable but not shown, like the user ERN in the group's own member table.
        { title: "Group ERN", key: "ern", hidden: true }
    ]

    // Errors from the page's own actions (deleting the user), not from the grants tile - that one
    // reads and reports its own.
    property string grantsError: ""

    property bool deleting: false

    signal back()

    // A rename changes what this page is about: the ERN is rebuilt from the user ID, so the one it
    // was opened with names nobody afterwards. Passed up rather than assigned here because userId,
    // userErn and details are bound to properties of the window - see Main.qml - and writing to
    // them from inside would break those bindings for good.
    signal renamed(string newUserId, string newUserErn, var user)

    // The same user, with something about them rewritten - an email address, so far. Nothing is
    // keyed on it, so unlike renamed() this re-points nothing; it exists because `details` is bound
    // to a property of the window (see Main.qml) and assigning to it from here would break that
    // binding for good.
    signal updated(var user)

    function detail(key, fallback) {
        return root.details && root.details[key] !== undefined ? root.details[key] : fallback
    }

    function memberGroupCount() {
        return root.memberGroups.length
    }

    function refresh() {
        if (!root.loggedIn || root.userId.length === 0)
            return
        root.groupsError = ""
        root.groupsLoading = true
        eamClient.fetchGroupMemberships(root.userId)
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    // Opening a user goes through hidden-to-visible, so this is about the id changing underneath a
    // page already on screen - which is what a rename does. A group's membership is a list of user
    // IDs, so the memberships have to be read again under the new one.
    onUserIdChanged: {
        // The rows carry a remove button, and must not be there to press for the next user while
        // that user's own are still loading.
        root.groups = []
        root.groupPageIndex = 0
        addGroupDialog.close()
        removeGroupDialog.close()
        if (visible) refresh()
    }

    Connections {
        target: eamClient

        function onGroupMembershipsLoaded(userId, list) {
            if (userId !== root.userId) return
            root.groups = list
            root.groupsLoading = false
            root.groupsError = ""
            root.groupsUpdated = DateFormat.now()
        }
        function onGroupMembershipsFailed(message) {
            root.groupsLoading = false
            root.groupsError = message
        }
        function onGroupMembershipChanged(groupErn, userErn, member) {
            if (userErn !== root.userErn) return
            if (removeGroupDialog.groupErn === groupErn) removeGroupDialog.close()
            // Re-read rather than patch: membership is stored on the group, so the group list is
            // the authority on it and one extra call keeps this honest.
            root.refresh()
        }
        // Not re-read here: nothing changed, and a refresh clears the message. Only taken while on
        // screen, because the group details page makes the same calls.
        function onGroupMembershipFailed(message) {
            if (!root.visible) return
            root.groupsError = message
            removeGroupDialog.removing = false
        }

        // deleteUser() reports success by asking the users table to reload - there is no
        // per-user deleted signal - so only treat it as ours while a delete is in flight.
        function onUsersReload() {
            if (!root.deleting) return
            root.deleting = false
            root.back()
        }
        function onUsersFailed(message) {
            if (!root.deleting) return
            root.deleting = false
            root.grantsError = message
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
                leaf: root.userId
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.userId
                    subtitle: root.userErn
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 12

                    Button {
                        text: "Rename…"
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !root.deleting && root.userId.length > 0
                        onClicked: {
                            renameUserDialog.userId = root.userId
                            renameUserDialog.open()
                        }
                    }

                    Button {
                        text: "Change Email…"
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !root.deleting && root.userId.length > 0
                        onClicked: {
                            changeEmailDialog.userId = root.userId
                            changeEmailDialog.currentEmail = root.detail("email", "")
                            changeEmailDialog.open()
                        }
                    }

                    Button {
                        text: "Change Password…"
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !root.deleting && root.userId.length > 0
                        onClicked: {
                            changePasswordDialog.userId = root.userId
                            changePasswordDialog.open()
                        }
                    }

                    Button {
                        text: "Delete User"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        enabled: !root.deleting
                        onClicked: deleteDialog.open()
                    }
                }
            }

            StatGrid {
                id: stats
                width: parent.width

                StatCard { width: stats.cellWidth; title: "Account ID"; value: root.detail("accountId", "—"); trend: "home account"; trendUp: true; accent: "#4f8cff" }
                StatCard { width: stats.cellWidth; title: "Region"; value: root.detail("region", "—"); trend: "registered in"; trendUp: true; accent: "#c56bff" }
                StatCard {
                    width: stats.cellWidth
                    title: "Group Memberships"
                    value: String(root.memberGroupCount())
                    trend: "of " + root.groups.length + " groups"
                    trendUp: root.memberGroupCount() > 0
                    accent: "#4cd97b"
                }
                StatCard {
                    width: stats.cellWidth
                    // Counted off the tile below, which is the thing that actually read them - a
                    // user carries no grants of their own any more, they are records that name a
                    // principal.
                    title: "Roles Granted"
                    value: String(grantsTile.grants.length)
                    trend: grantsTile.grants.length > 0 ? "see Roles below" : "nothing is permitted"
                    trendUp: grantsTile.grants.length > 0
                    accent: "#ffb545"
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

                        DetailField { width: (identityCol.width - 48) / 3; label: "User ID"; value: root.userId }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Email"; value: root.detail("email", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Account ID"; value: root.detail("accountId", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Region"; value: root.detail("region", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Created"; value: DateFormat.format(root.detail("created", "")) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Modified"; value: DateFormat.format(root.detail("modified", "")) }
                    }

                    DetailField { width: identityCol.width; label: "User ERN"; value: root.userErn; copyable: true }

                    Text {
                        width: parent.width
                        text: "Region and home account are set at registration and cannot be changed here. The user ID, "
                              + "the email address and the password are changed with the buttons above - the address has "
                              + "to be one no other user holds, since sign-in accepts it in place of the user ID."
                        color: "#6b7280"
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: groupsCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: groupsCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: groupsHeading.implicitHeight

                        Text {
                            id: groupsHeading
                            text: "Group Membership"
                            color: "white"
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Button {
                            text: "+ Add"
                            highlighted: true
                            anchors.right: parent.right
                            anchors.verticalCenter: groupsHeading.verticalCenter
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            // Off when there is no group left to add them to.
                            enabled: root.otherGroups.length > 0
                            onClicked: addGroupDialog.open()
                        }
                    }

                    DataTable {
                        width: parent.width
                        columns: root.groupColumns
                        rows: root.groupPage
                        totalCount: root.filteredGroups.length
                        pageSize: root.groupPageSize
                        pageIndex: root.clampedGroupPage
                        loading: root.groupsLoading
                        error: root.groupsError
                        lastUpdatedText: root.groupsUpdated
                        searchPlaceholder: "Filter by group, description or ERN..."
                        matchType: root.groupMatchType
                        emptyText: root.groupFilter.length > 0
                                   ? "No group matches that."
                                   : (root.groups.length === 0 ? "No user groups exist yet."
                                                               : "This user is not in any group.")
                        sortKey: root.groupSortColumn
                        sortAscending: root.groupSortAscending
                        rowDeletable: true
                        rowDeleteTooltip: "Remove the user from this group"
                        onRowDeleteRequested: (group) => removeGroupDialog.openFor(group)
                        onSearchChanged: (text, matchType) => {
                            root.groupFilter = text
                            root.groupMatchType = matchType
                            root.groupPageIndex = 0
                        }
                        onRefreshRequested: root.refresh()
                        onPageChanged: (index) => { root.groupPageIndex = index }
                        onPageSizeRequested: (size) => {
                            root.groupPageSize = size
                            root.groupPageIndex = 0
                        }
                        onSortRequested: (key, ascending) => {
                            root.groupSortColumn = key
                            root.groupSortAscending = ascending
                        }
                    }
                }
            }

            // What this user may do, as euclid decides it now: role grants. The tile this replaced
            // read details.accountGrants, a field the server stopped sending when grants became
            // records of their own - so it showed an empty list whatever the user actually held.
            RoleGrants {
                id: grantsTile
                width: parent.width
                loggedIn: root.loggedIn
                principalErn: root.userErn
                principalLabel: root.userId
            }
        }
    }

    ChangePasswordDialog {
        id: changePasswordDialog
    }

    RenameUserDialog {
        id: renameUserDialog
        onRenamed: (oldUserId, newUserId, user) => root.renamed(newUserId, user.ern, user)
    }

    ChangeEmailDialog {
        id: changeEmailDialog
        onEmailUpdated: (userId, user) => root.updated(user)
    }

    // Stays open after each add, like the group page's Add Member: the group leaves the list as
    // soon as the membership comes back, so several can be added in one go.
    Dialog {
        id: addGroupDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        readonly property var candidates: root.otherGroups.filter(g =>
            TextMatch.matchesAny([g.name, g.description, g.ern], groupCandidateFilter.text, "contains", true))

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            root.groupsError = ""
            groupCandidateFilter.text = ""
            groupCandidateFilter.forceActiveFocus()
        }

        contentItem: Column {
            width: addGroupDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Add to Group"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    width: parent.width
                    text: "The groups \"" + root.userId + "\" is not in yet. Click a group to add them to it."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
            }

            TextField {
                id: groupCandidateFilter
                width: parent.width
                placeholderText: "Filter by group, description or ERN..."
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                selectByMouse: true
            }

            // The table's own error line is behind this dialog while it is open.
            Text {
                visible: root.groupsError.length > 0
                width: parent.width
                text: root.groupsError
                color: "#ff6b6b"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            Text {
                visible: addGroupDialog.candidates.length === 0
                width: parent.width
                text: root.otherGroups.length === 0 ? "This user is already in every group."
                                                    : "No group matches that."
                color: "#6b7280"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            ListView {
                id: groupCandidateList
                width: parent.width
                height: Math.min(contentHeight, 264)
                visible: addGroupDialog.candidates.length > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: addGroupDialog.candidates
                ScrollBar.vertical: ScrollBar {}

                delegate: Rectangle {
                    id: groupCandidateRow
                    required property var modelData

                    objectName: "groupCandidate:" + modelData.name
                    width: groupCandidateList.width - 12
                    height: Density.row(44)
                    radius: 8
                    color: groupCandidateArea.containsMouse ? "#2c3648" : "transparent"

                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            text: groupCandidateRow.modelData.name
                            color: "#e5e7eb"
                            font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: groupCandidateRow.modelData.description.length > 0
                                  ? groupCandidateRow.modelData.description : groupCandidateRow.modelData.ern
                            color: "#6b7280"
                            font.pixelSize: 11
                            elide: Text.ElideMiddle
                        }
                    }

                    MouseArea {
                        id: groupCandidateArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.groupsError = ""
                            eamClient.addUserToGroup(groupCandidateRow.modelData.ern, root.userErn)
                        }
                    }
                }
            }

            Button {
                text: "Done"
                anchors.right: parent.right
                highlighted: true
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                onClicked: addGroupDialog.close()
            }
        }
    }

    Dialog {
        id: removeGroupDialog
        modal: true
        anchors.centerIn: parent
        width: 420
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property string groupErn: ""
        property string groupName: ""
        property bool removing: false

        function openFor(group) {
            root.groupsError = ""
            removeGroupDialog.groupErn = group.ern
            removeGroupDialog.groupName = group.name
            removeGroupDialog.removing = false
            removeGroupDialog.open()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: removeGroupDialog.availableWidth
            spacing: Density.space(16)

            Text { text: "Remove from Group"; color: "white"; font.pixelSize: 18; font.bold: true }
            Text {
                width: parent.width
                text: "Removes \"" + root.userId + "\" from \"" + removeGroupDialog.groupName + "\". They lose "
                      + "whatever they were allowed only through this group."
                color: "#9aa1ac"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }
            Text {
                visible: root.groupsError.length > 0
                width: parent.width
                text: root.groupsError
                color: "#ff6b6b"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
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
                    onClicked: removeGroupDialog.close()
                }

                Button {
                    text: "Remove"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    enabled: !removeGroupDialog.removing
                    onClicked: {
                        root.groupsError = ""
                        removeGroupDialog.removing = true
                        eamClient.removeUserFromGroup(removeGroupDialog.groupErn, root.userErn)
                    }
                }
            }
        }
    }

    Dialog {
        id: deleteDialog
        modal: true
        anchors.centerIn: parent
        width: 380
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
                spacing: Density.space(4)
                Text { text: "Delete User"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Permanently deletes \"" + root.userId + "\", including their access keys and grants. "
                          + "Group memberships are not cleaned up server-side. This cannot be undone."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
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
                    onClicked: {
                        root.deleting = true
                        deleteDialog.close()
                        eamClient.deleteUser(root.userId)
                    }
                }
            }
        }
    }
}
