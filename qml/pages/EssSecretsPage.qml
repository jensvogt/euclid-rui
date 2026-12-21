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

    property var secrets: []
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    // What the last copy did, kept on screen above the table.
    property string copyNote: ""
    property string lastUpdatedText: "—"

    // The key name out of "ern:ekm:{region}:{accountId}:key:{name}". The whole ERN is too wide for
    // a column and its interesting part is the last segment; the details page shows it in full.
    function keyName(keyErn) {
        if (!keyErn || keyErn.length === 0) return "—"
        const parts = String(keyErn).split(":")
        return parts[parts.length - 1]
    }

    readonly property var columns: [
        {
            title: "Name",
            key: "name",
            fill: true,
            tooltip: "The secret's name, unique within the namespace. This is what an application "
                     + "asks for; the value itself is never shown in a listing."
        },
        {
            title: "Description",
            key: "description",
            tooltip: "Free text about what the secret is for. Safe to read - it is stored "
                     + "alongside the value, not inside it."
        },
        {
            title: "Version",
            key: "version",
            tooltip: "How many times the value has been written. Rotating a secret stores a new "
                     + "version rather than overwriting the old one."
        },
        {
            title: "Rotated",
            key: "rotated",
            tooltip: "When the value was last replaced. This is the date that matters for a "
                     + "rotation policy, not \"Modified\".",
            formatter: function (v) { return DateFormat.format(v) }
        },
        {
            title: "Key",
            key: "encryptionKeyErn",
            tooltip: "The EKM key the value is encrypted under. Disabling or deleting that key "
                     + "makes this secret unreadable.",
            formatter: function (v) { return root.keyName(v) }
        },
        {
            title: "Created",
            key: "created",
            tooltip: "When the secret was created.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        {
            title: "Modified",
            key: "modified",
            tooltip: "When the server last changed the secret - a description change counts, so "
                     + "this can be newer than \"Rotated\".",
            formatter: function (v) { return DateFormat.format(v) }
        },
        { title: "Ern", key: "ern", hidden: true }
    ]

    signal back()
    signal openSecretDetails(string secretErn, string secretName, var details)

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view secrets."
            return
        }
        loading = true
        error = ""
        essClient.fetchSecrets(root.prefix, root.pageIndex, root.pageSize,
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
        target: essClient
        function onSecretCopied(sourceName, newName, tagsFailed) {
            copyDialog.copying = false
            copyDialog.close()
            root.copyNote = "Copied " + sourceName + " to " + newName + "."
                    + (tagsFailed > 0 ? " " + tagsFailed + " tag(s) could not be copied - add them on the new secret's page." : "")
        }
        function onSecretCopyFailed(sourceName, message) {
            copyDialog.copying = false
            copyDialog.errorText = message
        }
        function onSecretRenamed(oldName, newName) {
            copyDialog.copying = false
            copyDialog.close()
            root.copyNote = "Renamed " + oldName + " to " + newName + "."
        }
        function onSecretRenameFailed(oldName, message, copied) {
            copyDialog.copying = false
            if (copied) {
                // Two secrets now; the dialog has nothing left to retry, so the note says so.
                copyDialog.close()
                root.copyNote = message
            } else {
                copyDialog.errorText = message
            }
        }
        function onSecretsLoaded(list, total) {
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            root.secrets = list
            root.totalCount = total
            root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onSecretsFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }

        function onSecretsReload() {
            if (root.visible) root.refresh()
        }

        function onSecretCreated(name, secret) {
            createSecretDialog.creating = false
            createSecretDialog.close()
        }
        function onSecretCreateFailed(message) {
            createSecretDialog.creating = false
            createSecretDialog.errorText = message
        }
        function onSecretDeleteFailed(message) {
            root.error = message
        }
    }

    Dialog {
        id: createSecretDialog
        modal: true
        anchors.centerIn: parent
        width: 460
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
            valueField.text = ""
            keyErnField.text = ""
            // Masked again on every open: the last secret typed here should not be readable
            // because the box was left switched to plain text.
            valueField.echoMode = TextInput.Password
            createSecretDialog.errorText = ""
            createSecretDialog.creating = false
            nameField.forceActiveFocus()
        }
        // The value only ever lives in the field, so closing the dialog is what disposes of it -
        // including when it was closed by clicking away rather than by cancelling.
        onClosed: valueField.text = ""

        contentItem: Column {
            width: createSecretDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Create Secret"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Stored encrypted under an EKM key and readable afterwards only through \"Reveal\"."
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
                    placeholderText: "e.g. payroll-db-password"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: valueField.forceActiveFocus()
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)

                Item {
                    width: parent.width
                    height: valueLabel.implicitHeight

                    Text { id: valueLabel; text: "Value"; color: "#9aa1ac"; font.pixelSize: 12 }

                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: valueLabel.verticalCenter
                        text: valueField.echoMode === TextInput.Password ? "Show" : "Hide"
                        color: showValueArea.containsMouse ? "#4f8cff" : "#6b7280"
                        font.pixelSize: 11

                        MouseArea {
                            id: showValueArea
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: valueField.echoMode = valueField.echoMode === TextInput.Password
                                                             ? TextInput.Normal : TextInput.Password
                        }
                    }
                }

                TextField {
                    id: valueField
                    width: parent.width
                    // Masked by default: this is typed in front of whoever is in the room, and the
                    // "Show" above is there for the times that is not a problem.
                    echoMode: TextInput.Password
                    placeholderText: "The password, token or connection string"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
                Text {
                    text: "An empty value is refused: it is almost always a paste that did not happen."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Description"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: descriptionField
                    width: parent.width
                    placeholderText: "What it is for - readable by anyone who may list secrets"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Encryption key ERN (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: keyErnField
                    width: parent.width
                    placeholderText: "ern:ekm:…  ·  empty uses the namespace's own secrets key"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (createButton.enabled) createButton.clicked()
                }
                Text {
                    text: createSecretDialog.errorText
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
                    onClicked: createSecretDialog.close()
                }

                BusyIndicator {
                    running: createSecretDialog.creating
                    visible: createSecretDialog.creating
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
                    enabled: !createSecretDialog.creating && nameField.text.trim().length > 0
                             && valueField.text.length > 0
                    onClicked: {
                        createSecretDialog.errorText = ""
                        createSecretDialog.creating = true
                        essClient.createSecret(nameField.text.trim(), valueField.text,
                                               descriptionField.text.trim(), keyErnField.text.trim())
                    }
                }
            }
        }
    }

    // A copy is a new secret with the source's value, description, key and tags. The value is read
    // to make it - which the server records like any reveal - and goes straight into the new one.
    Dialog {
        id: copyDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property var source: null
        // Rename is a copy followed by deleting the source - see EssClient::renameSecret().
        property bool renaming: false
        property bool copying: false
        property string errorText: ""

        function openFor(row, rename) {
            copyDialog.renaming = !!rename
            copyDialog.source = row
            copyNameField.text = rename ? row.name : row.name + "-copy"
            copyDescriptionField.text = row.description || ""
            copyDialog.errorText = ""
            copyDialog.copying = false
            copyDialog.open()
            copyNameField.forceActiveFocus()
            copyNameField.selectAll()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: copyDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text {
                    text: copyDialog.renaming ? "Rename Secret" : "Copy Secret"
                    color: "white"
                    font.pixelSize: 18
                    font.bold: true
                }
                Text {
                    text: !copyDialog.source ? ""
                          : copyDialog.renaming
                            ? "ESS cannot rename in place, so " + copyDialog.source.name + " is copied to the new name - "
                              + "value, key, description and tags - and then deleted. Its ERN changes with the name, so "
                              + "grants written against the old ERN stop matching, and the version count starts again. "
                              + "Reading the value is logged server-side like a reveal."
                            : "A new secret with the value, encryption key and tags of " + copyDialog.source.name
                              + ". Copying reads the value, which is logged server-side like a reveal."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "New name"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: copyNameField
                    width: parent.width
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: {
                        if (copyDialog.renaming) { if (copyButton.enabled) copyButton.clicked() }
                        else copyDescriptionField.forceActiveFocus()
                    }
                }
                // The description column, which holds the error otherwise, is hidden for a rename.
                Text {
                    text: copyDialog.errorText
                    color: "#ff6b6b"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                    visible: copyDialog.renaming && text.length > 0
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                // A rename keeps the description as it is.
                visible: !copyDialog.renaming
                Text { text: "Description"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: copyDescriptionField
                    width: parent.width
                    placeholderText: "the source's description"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (copyButton.enabled) copyButton.clicked()
                }
                Text {
                    text: copyDialog.errorText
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
                    onClicked: copyDialog.close()
                }

                BusyIndicator {
                    running: copyDialog.copying
                    visible: copyDialog.copying
                    width: 22
                    height: 22
                    anchors.right: copyButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: copyButton
                    text: copyDialog.renaming ? "Rename" : "Copy"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !copyDialog.copying && copyDialog.source !== null
                             && copyNameField.text.trim().length > 0
                             && copyNameField.text.trim() !== copyDialog.source.name
                    onClicked: {
                        copyDialog.errorText = ""
                        copyDialog.copying = true
                        if (copyDialog.renaming)
                            essClient.renameSecret(copyDialog.source.name, copyNameField.text.trim())
                        else
                            essClient.copySecret(copyDialog.source.name, copyNameField.text.trim(),
                                                 copyDescriptionField.text.trim())
                    }
                }
            }
        }
    }

    Dialog {
        id: deleteDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property var secret: null
        readonly property string secretName: secret ? String(secret.name) : ""

        function openFor(row) {
            deleteDialog.secret = row
            deleteDialog.open()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deleteDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Delete Secret"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: deleteDialog.secretName
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    width: parent.width
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 12
                // Asked for, unlike the other list actions here, because there is nothing to undo
                // with and no copy anywhere: the stored value is the only one euclid has.
                text: "⚠  The value is gone with it, and euclid holds no other copy. Anything reading this "
                      + "secret by name starts failing the next time it asks."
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
                        essClient.deleteSecret(deleteDialog.secretName)
                        deleteDialog.close()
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
                    title: "Secrets"
                    subtitle: "All stored secrets in the " + root.namespaceName + " namespace. Values are not listed."
                }

                Button {
                    text: "+ Add Secret"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: createSecretDialog.open()
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 12
                visible: root.copyNote.length > 0
                text: root.copyNote
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.secrets
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.pageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by name prefix..."
                emptyText: "No secrets found in this namespace."
                rowsClickable: true
                sortKey: root.sortColumn
                sortAscending: root.sortAscending

                onRowClicked: (row) => root.openSecretDetails(row.ern, row.name, row)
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
                            root.openSecretDetails(row.ern, row.name, row)
                        }
                    },
                    {
                        text: "Copy…",
                        action: function(row) {
                            root.copyNote = ""
                            copyDialog.openFor(row, false)
                        }
                    },
                    {
                        text: "Rename…",
                        action: function(row) {
                            root.copyNote = ""
                            copyDialog.openFor(row, true)
                        }
                    },
                    {
                        // Revealing, rotating and re-keying all live on the details page: each of
                        // them is a decision, and a context menu is where they would be clicked by
                        // accident.
                        text: "Delete",
                        action: function(row) {
                            deleteDialog.openFor(row)
                        }
                    }
                ]
            }
        }
    }
}
