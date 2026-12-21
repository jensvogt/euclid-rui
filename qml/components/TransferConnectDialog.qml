import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs

// An FTP or SFTP session to one ETS transfer server, the way a customer's client would open it:
// log in as an EAM user, look around the home directory, put a file. For checking a server end to
// end - the login, the home directory template, the bucket behind it - without leaving the RUI.
//
// The session is TransferClient's (client/TransferClient.h); this is only its face. Closing the
// dialog ends the session.
Dialog {
    id: root
    modal: true
    anchors.centerIn: parent
    width: Math.min(720, parent ? parent.width - 80 : 720)
    padding: 28
    topPadding: Density.space(24)
    bottomPadding: Density.space(24)
    standardButtons: Dialog.NoButton

    // The server's row from the transfer server list.
    property var server: null

    readonly property string protocol: server ? String(server.protocol).toUpperCase() : ""
    readonly property bool isSftp: root.protocol === "SFTP"
    readonly property bool unsupported: root.isSftp && !transferClient.sftpAvailable

    property string currentPath: "/"
    property var entries: []
    property string errorText: ""
    property string note: ""
    property string pendingFingerprint: ""
    property real uploadSent: -1
    property real uploadTotal: 0
    property string logText: ""

    // Files waiting to go up, one at a time - from a drop or a multi-selection in the file dialog.
    // Each is {url, name, remotePath}, the target fixed when it was queued, so changing directory
    // while a batch runs does not send the rest somewhere else.
    property var uploadQueue: []
    property int batchTotal: 0
    property int batchDone: 0
    property var batchFailures: []
    property bool dropHover: false

    function enqueue(urls) {
        const added = []
        for (let i = 0; i < urls.length; i++) {
            const url = String(urls[i])
            // Local files only: a link dragged from a browser has nothing here to read.
            if (!url.startsWith("file:")) continue
            const trimmed = url.endsWith("/") ? url.slice(0, -1) : url
            const name = decodeURIComponent(trimmed.substring(trimmed.lastIndexOf("/") + 1))
            if (name.length === 0) continue
            added.push({ url: urls[i], name: name, remotePath: root.joinPath(root.currentPath, name) })
        }
        if (added.length === 0) return
        const idle = root.uploadQueue.length === 0 && root.uploadSent < 0
        if (idle) {
            root.batchTotal = 0
            root.batchDone = 0
            root.batchFailures = []
            root.errorText = ""
            root.note = ""
        }
        root.uploadQueue = root.uploadQueue.concat(added)
        root.batchTotal += added.length
        if (idle) root.startNextUpload()
    }

    function startNextUpload() {
        if (root.uploadQueue.length === 0) {
            root.uploadSent = -1
            root.note = root.batchTotal === 1 && root.batchFailures.length === 0
                        ? root.note
                        : "Uploaded " + (root.batchTotal - root.batchFailures.length) + " of " + root.batchTotal + " file(s)."
            if (root.batchFailures.length > 0) root.errorText = root.batchFailures.join("\n")
            root.list(root.currentPath)
            return
        }
        const next = root.uploadQueue[0]
        root.uploadQueue = root.uploadQueue.slice(1)
        root.uploadingName = next.name
        root.uploadSent = 0
        root.uploadTotal = 0
        transferClient.upload(next.url, next.remotePath)
    }
    property string uploadingName: ""

    // What this session uploaded into which path, and how many bytes went: {remotePath: bytes}.
    // ETS confirms an upload ("226 Transfer complete") once it has the bytes, and stores a large
    // file into the bucket after that - so a listing taken straight away can show it at 0 B. The
    // listing is compared against this, and read again until it agrees.
    property var sentSizes: ({})
    property int settleTries: 0
    property string storingNote: ""
    readonly property int maxSettleTries: 20

    Timer {
        id: settleTimer
        interval: 3000
        onTriggered: if (transferClient.connected) transferClient.listDirectory(root.currentPath)
    }

    // Where to reach it. The server's own address unless it listens on every interface - then the
    // host this RUI talks to euclid on, which is where the transfer server runs.
    function defaultHost(server) {
        const a = server ? String(server.address || "") : ""
        return a.length === 0 || a === "0.0.0.0" || a === "::" ? appSettings.host : a
    }

    function openFor(server) {
        root.server = server
        hostField.text = root.defaultHost(server)
        portField.text = String(server.port)
        userField.text = euclidClient.userId || ""
        passwordField.text = ""
        root.currentPath = "/"
        root.entries = []
        root.errorText = ""
        root.note = ""
        root.pendingFingerprint = ""
        root.uploadSent = -1
        root.uploadQueue = []
        root.sentSizes = ({})
        root.settleTries = 0
        root.storingNote = ""
        settleTimer.stop()
        root.batchTotal = 0
        root.batchDone = 0
        root.batchFailures = []
        root.logText = ""
        root.open()
        if (userField.text.length > 0) passwordField.forceActiveFocus()
        else userField.forceActiveFocus()
    }

    function joinPath(dir, name) {
        return dir.endsWith("/") ? dir + name : dir + "/" + name
    }
    function parentPath(dir) {
        if (dir === "/" || dir.length === 0) return "/"
        const trimmed = dir.endsWith("/") ? dir.slice(0, -1) : dir
        const i = trimmed.lastIndexOf("/")
        return i <= 0 ? "/" : trimmed.substring(0, i)
    }
    function list(path) {
        root.errorText = ""
        root.currentPath = path
        transferClient.listDirectory(path)
    }
    function formatSize(bytes) {
        return SizeFormat.format(bytes)
    }

    onClosed: {
        // A batch still queued goes with the session.
        root.uploadQueue = []
        root.dropHover = false
        settleTimer.stop()
        if (transferClient.connected) transferClient.disconnectFromServer()
        passwordField.text = ""
    }

    Connections {
        target: transferClient
        enabled: root.visible
        function onSessionOpened(home) {
            root.note = "Connected as " + userField.text + "."
            passwordField.text = ""
            root.list(home)
        }
        function onSessionFailed(message) {
            root.pendingFingerprint = ""
            root.errorText = message
        }
        function onSessionClosed() {
            root.entries = []
            root.note = "Disconnected."
        }
        function onHostKeyUnknown(fingerprint) {
            root.pendingFingerprint = fingerprint
        }
        function onDirectoryListed(path, entries) {
            // Anything uploaded here this session that the server lists short is still being
            // stored; look again shortly rather than leave it reading 0 B.
            const pending = entries.filter(e => !e.isDirectory
                                                && root.sentSizes[root.joinPath(path, e.name)] !== undefined
                                                && e.size < root.sentSizes[root.joinPath(path, e.name)])
            if (pending.length > 0 && root.settleTries < root.maxSettleTries) {
                root.settleTries += 1
                root.storingNote = pending.length + " file(s) still being stored by the server - refreshing…"
                settleTimer.restart()
            } else {
                root.settleTries = 0
                root.storingNote = pending.length > 0
                        ? pending.length + " file(s) still list smaller than what was sent - refresh later with ↻."
                        : ""
            }
            root.currentPath = path
            root.entries = entries.slice().sort((a, b) => a.isDirectory !== b.isDirectory
                                                ? (a.isDirectory ? -1 : 1)
                                                : String(a.name).localeCompare(String(b.name)))
        }
        function onListFailed(path, message) {
            root.errorText = message
        }
        function onUploadProgress(sent, total) {
            root.uploadSent = sent
            root.uploadTotal = total
        }
        function onUploaded(remotePath, bytes) {
            const sizes = Object.assign({}, root.sentSizes)
            sizes[remotePath] = bytes
            root.sentSizes = sizes
            root.batchDone += 1
            root.note = "Uploaded " + remotePath + " (" + root.formatSize(bytes) + ")."
            root.startNextUpload()
        }
        // One failure does not stop the batch: the rest are still worth sending, and the failures
        // are listed together once it is done.
        function onUploadFailed(message) {
            root.batchDone += 1
            root.batchFailures = root.batchFailures.concat([root.uploadingName + ": " + message])
            root.startNextUpload()
        }
        function onRemoved(path, count) {
            deleteDialog.close()
            root.errorText = ""
            root.note = "Deleted " + path + (count > 1 ? " and " + (count - 1) + " item(s) in it." : ".")
            root.list(root.currentPath)
        }
        function onRemoveFailed(path, message) {
            deleteDialog.close()
            root.errorText = message
            // Part of a folder may be gone already; show what is left.
            root.list(root.currentPath)
        }
        function onLogLine(line) {
            // The last 200 lines are plenty to see what went wrong, and keep the area from growing
            // without end over a long session.
            const lines = (root.logText.length > 0 ? root.logText.split("\n") : []).concat([line])
            root.logText = lines.slice(-200).join("\n")
        }
    }

    // Asked, not done from the click: a folder goes with everything in it, and nothing on the
    // server keeps a copy.
    Dialog {
        id: deleteDialog
        modal: true
        anchors.centerIn: parent
        width: 400
        padding: 24
        standardButtons: Dialog.NoButton

        property var entry: null
        readonly property string path: entry ? root.joinPath(root.currentPath, entry.name) : ""

        function openFor(entry) {
            deleteDialog.entry = entry
            deleteDialog.open()
        }

        background: Rectangle {
            radius: 14
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deleteDialog.availableWidth
            spacing: Density.space(14)

            Text {
                text: deleteDialog.entry && deleteDialog.entry.isDirectory ? "Delete Folder" : "Delete File"
                color: "white"
                font.pixelSize: 16
                font.bold: true
            }
            Text {
                width: parent.width
                wrapMode: Text.WrapAnywhere
                color: "#c4c9d1"
                font.pixelSize: 13
                text: !deleteDialog.entry ? ""
                      : deleteDialog.entry.isDirectory
                        ? "Delete " + deleteDialog.path + " and everything in it? The files are removed from the bucket; this cannot be undone."
                        : "Delete " + deleteDialog.path + " (" + root.formatSize(deleteDialog.entry.size) + ")? It is removed from the bucket; this cannot be undone."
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
                BusyIndicator {
                    running: transferClient.busy && deleteDialog.visible
                    visible: running
                    width: 22
                    height: 22
                    anchors.right: confirmDeleteButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }
                Button {
                    id: confirmDeleteButton
                    text: "Delete"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#ff6b6b"
                    enabled: !transferClient.busy && deleteDialog.entry !== null
                    onClicked: {
                        root.note = ""
                        root.errorText = ""
                        transferClient.remove(deleteDialog.path, deleteDialog.entry.isDirectory)
                    }
                }
            }
        }
    }

    FileDialog {
        id: uploadFileDialog
        title: "Select files to upload"
        fileMode: FileDialog.OpenFiles
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            root.enqueue(selectedFiles)
        }
    }

    background: Rectangle {
        radius: 16
        color: "#1b1e25"
        border.color: "#2c313c"
        border.width: 1
    }

    contentItem: Column {
        width: root.availableWidth
        spacing: Density.space(16)

        Column {
            width: parent.width
            spacing: Density.space(4)
            Text {
                text: "Connect - " + (root.server ? root.server.serverId : "")
                color: "white"
                font.pixelSize: 18
                font.bold: true
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: root.unsupported
                      ? "This build of the RUI has no SFTP client. Use an SFTP client of your own with the details below."
                      : root.protocol + " session, logging in as an EAM user the server admits. "
                        + (root.server && root.server.state !== "RUNNING"
                           ? "The server is not RUNNING - a connection will most likely be refused."
                           : "Files land in the server's bucket under the user's home directory.")
            }
        }

        // Where and who - editable until connected.
        Row {
            width: parent.width
            spacing: 12
            enabled: !transferClient.connected && !transferClient.busy && root.pendingFingerprint.length === 0

            Column {
                width: parent.width - 12 * 3 - portColumn.width - userColumn.width - passwordColumn.width
                spacing: Density.space(6)
                Text { text: "Host"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: hostField
                    width: parent.width
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
            }
            Column {
                id: portColumn
                width: 90
                spacing: Density.space(6)
                Text { text: "Port"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: portField
                    width: parent.width
                    inputMethodHints: Qt.ImhDigitsOnly
                    validator: IntValidator { bottom: 1; top: 65535 }
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
            }
            Column {
                id: userColumn
                width: 150
                spacing: Density.space(6)
                Text { text: "User"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: userField
                    width: parent.width
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
            }
            Column {
                id: passwordColumn
                width: 150
                spacing: Density.space(6)
                Text { text: "Password"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: passwordField
                    width: parent.width
                    echoMode: TextInput.Password
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (connectButton.enabled) connectButton.clicked()
                }
            }
        }

        // First contact with an SFTP host: its key, and the user's decision about it.
        Rectangle {
            width: parent.width
            height: hostKeyColumn.implicitHeight + 28
            radius: 10
            color: "#2a2416"
            border.color: "#e0a458"
            border.width: 1
            visible: root.pendingFingerprint.length > 0

            Column {
                id: hostKeyColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14
                spacing: Density.space(10)

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#e6e8ec"
                    font.pixelSize: 12
                    text: "This is the first connection to " + hostField.text + ":" + portField.text
                          + ". Check that the key below is the transfer server's before trusting it - once trusted, "
                            + "a different key from this host and port is refused."
                }
                TextEdit {
                    readOnly: true
                    selectByMouse: true
                    font.family: "monospace"
                    font.pixelSize: 12
                    color: "#e0a458"
                    text: root.pendingFingerprint
                }
                Row {
                    spacing: 10
                    Button {
                        text: "Trust and connect"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: {
                            root.pendingFingerprint = ""
                            transferClient.trustHostKey()
                        }
                    }
                    Button {
                        text: "Cancel"
                        flat: true
                        Material.theme: Material.Dark
                        onClicked: {
                            root.pendingFingerprint = ""
                            transferClient.rejectHostKey()
                        }
                    }
                }
            }
        }

        // The remote side, once connected.
        Column {
            width: parent.width
            spacing: Density.space(8)
            visible: transferClient.connected

            Row {
                width: parent.width
                spacing: 10

                Button {
                    text: "↑"
                    flat: true
                    width: 40
                    enabled: !transferClient.busy && root.currentPath !== "/"
                    Material.theme: Material.Dark
                    onClicked: root.list(root.parentPath(root.currentPath))
                    ToolTip.visible: hovered
                    ToolTip.text: "Parent directory"
                }
                Button {
                    text: "↻"
                    flat: true
                    width: 40
                    enabled: !transferClient.busy
                    Material.theme: Material.Dark
                    onClicked: {
                        root.settleTries = 0
                        root.list(root.currentPath)
                    }
                    ToolTip.visible: hovered
                    ToolTip.text: "Refresh"
                }
                Text {
                    width: parent.width - 40 - 10 - 40 - 10 - 10 - uploadButton.width
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.currentPath
                    color: "white"
                    font.family: "monospace"
                    font.pixelSize: 13
                    elide: Text.ElideMiddle
                }
                Button {
                    id: uploadButton
                    text: "Upload files…"
                    highlighted: true
                    enabled: !transferClient.busy
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: uploadFileDialog.open()
                }
            }

            // The listing is also where files are dropped: anything dragged in from a file manager
            // goes up into the directory shown, one file after another.
            Rectangle {
                width: parent.width
                height: 220
                radius: 10
                color: root.dropHover ? "#1c2333" : "#181b21"
                border.color: root.dropHover ? "#4f8cff" : "#2c313c"
                border.width: root.dropHover ? 2 : 1

                DropArea {
                    anchors.fill: parent
                    keys: ["text/uri-list"]
                    onEntered: (drag) => {
                        root.dropHover = drag.hasUrls
                        drag.accepted = drag.hasUrls
                    }
                    onExited: root.dropHover = false
                    onDropped: (drop) => {
                        root.dropHover = false
                        if (!drop.hasUrls) return
                        drop.acceptProposedAction()
                        root.enqueue(drop.urls)
                    }
                }

                Text {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: Density.space(8)
                    z: 2
                    visible: root.dropHover
                    text: "Drop to upload into " + root.currentPath
                    color: "#4f8cff"
                    font.pixelSize: 12
                    font.bold: true
                }

                ListView {
                    id: entryList
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    model: root.entries
                    ScrollBar.vertical: ScrollBar {}

                    delegate: Rectangle {
                        required property var modelData
                        width: entryList.width
                        height: Density.row(30)
                        radius: 6
                        color: entryMouse.containsMouse ? "#22262f" : "transparent"

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.right: sizeText.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: (modelData.isDirectory ? "📁  " : "📄  ") + modelData.name
                            color: modelData.isDirectory ? "#c4c9d1" : "#9aa1ac"
                            font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                        Text {
                            id: sizeText
                            anchors.right: deleteIcon.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.isDirectory ? "" : root.formatSize(modelData.size)
                            color: "#6b7280"
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: entryMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: modelData.isDirectory ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: if (modelData.isDirectory && !transferClient.busy)
                                           root.list(root.joinPath(root.currentPath, modelData.name))
                        }

                        // Delete. Faint until the row is under the pointer, so a long listing is
                        // not a column of bins; its own area sits above the row's, so a click here
                        // deletes and does not open the folder.
                        Rectangle {
                            id: deleteIcon
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 24
                            radius: 6
                            color: deleteMouse.containsMouse ? "#3a2226" : "transparent"
                            opacity: entryMouse.containsMouse || deleteMouse.containsMouse ? 1.0 : 0.35

                            Text {
                                anchors.centerIn: parent
                                text: "🗑"
                                font.pixelSize: 13
                                color: deleteMouse.containsMouse ? "#ff6b6b" : "#9aa1ac"
                            }
                            MouseArea {
                                id: deleteMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                enabled: !transferClient.busy
                                onClicked: deleteDialog.openFor(modelData)
                            }
                            ToolTip.visible: deleteMouse.containsMouse
                            ToolTip.text: modelData.isDirectory ? "Delete folder" : "Delete file"
                            ToolTip.delay: 500
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: root.entries.length === 0
                        text: transferClient.busy ? "Loading…" : "Empty directory - drop files here to upload them"
                        color: "#6b7280"
                        font.pixelSize: 12
                    }
                }
            }

            ProgressBar {
                width: parent.width
                visible: root.uploadSent >= 0
                from: 0
                to: Math.max(1, root.uploadTotal)
                value: root.uploadSent
                Material.accent: "#4f8cff"
            }
            Text {
                visible: root.uploadSent >= 0
                text: "Uploading " + root.uploadingName
                      + (root.batchTotal > 1 ? " (" + (root.batchDone + 1) + " of " + root.batchTotal + ")" : "")
                      + " - " + root.formatSize(Math.max(0, root.uploadSent)) + " of " + root.formatSize(root.uploadTotal)
                color: "#9aa1ac"
                font.pixelSize: 12
            }
        }

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            color: "#4cd97b"
            font.pixelSize: 12
            visible: root.note.length > 0
            text: root.note
        }
        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            color: "#e0a458"
            font.pixelSize: 12
            visible: root.storingNote.length > 0
            text: root.storingNote
        }
        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            color: "#ff6b6b"
            font.pixelSize: 12
            visible: root.errorText.length > 0
            text: root.errorText
        }

        // The conversation, for when something goes wrong and the error alone does not say why.
        Column {
            width: parent.width
            spacing: Density.space(6)
            visible: root.logText.length > 0

            Text {
                text: (logArea.visible ? "▾" : "▸") + "  Session log"
                color: "#9aa1ac"
                font.pixelSize: 12
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: logArea.visible = !logArea.visible
                }
            }
            ScrollView {
                id: logArea
                visible: false
                width: parent.width
                height: 120
                TextArea {
                    readOnly: true
                    selectByMouse: true
                    font.family: "monospace"
                    font.pixelSize: 11
                    color: "#9aa1ac"
                    text: root.logText
                    wrapMode: TextEdit.WrapAnywhere
                    background: Rectangle { color: "#181b21"; radius: 6 }
                }
            }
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
                onClicked: root.close()
            }

            BusyIndicator {
                running: transferClient.busy
                visible: transferClient.busy
                width: 22
                height: 22
                anchors.right: connectButton.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }

            Button {
                id: connectButton
                text: transferClient.connected ? "Disconnect" : "Connect"
                highlighted: !transferClient.connected
                flat: transferClient.connected
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                enabled: !root.unsupported && !transferClient.busy && root.pendingFingerprint.length === 0
                         && (transferClient.connected
                             || (hostField.text.trim().length > 0 && portField.acceptableInput
                                 && userField.text.trim().length > 0 && passwordField.text.length > 0))
                onClicked: {
                    if (transferClient.connected) {
                        transferClient.disconnectFromServer()
                        return
                    }
                    root.errorText = ""
                    root.note = ""
                    root.logText = ""
                    transferClient.connectTo(root.protocol, hostField.text.trim(), parseInt(portField.text, 10),
                                             userField.text.trim(), passwordField.text)
                }
            }
        }
    }
}
