import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs
import "../components"

Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string bucketErn: ""
    property string bucketName: ""

    // Filter text. Sent to the server as a key prefix - which is how list-objects matches it, an
    // anchored match over every object in the bucket - and matched again by the tree as a
    // case-insensitive substring of what came back, so a deeper path still narrows what is drawn.
    property string prefix: ""

    // ── The folder being looked at ───────────────────────────────────────────
    // A key's first segment is read as a directory: "DEMODLI/Catedral.jpg" sits in "DEMODLI/".
    // ESM has no notion of one - list-objects takes a prefix and nothing else - so the levels are
    // worked out here, and only the level on screen is read from the server.
    //
    // Empty is the bucket's root. Otherwise it always ends in "/", so it can be concatenated with
    // a name without deciding each time whether a separator is needed.
    property string directory: ""

    readonly property var directorySegments: root.directory.length === 0
        ? [] : root.directory.split("/").filter(part => part.length > 0)

    // What the server is asked for: this folder, narrowed by whatever is typed in the filter. The
    // filter is matched from the start of the key *within* the folder, which is what makes it
    // usable - "Cat" in "DEMODLI/" asks for "DEMODLI/Cat".
    readonly property string queryPrefix: root.directory + root.prefix

    // The level asked for with a delimiter. Always the folder itself: the server refuses a prefix
    // that does not end in "/" there, because that names a level rather than a partial key - and
    // what is typed in the filter is a partial key.
    readonly property string queryLevel: root.directory

    // Which of the two listings this page is showing. Nothing typed is a level: the folders in it
    // and the objects directly in it. Anything typed is a search under the folder instead, which
    // is the prefix listing - it reaches the whole subtree, and a match deep inside is what
    // somebody typing a name is looking for.
    readonly property bool searching: root.prefix.length > 0

    function enterDirectory(name) {
        root.directory = root.directory + name + "/"
        // The filter belongs to the folder it was typed in: carrying it down would hide most of
        // what was just opened, for a reason two clicks back.
        root.prefix = ""
        filterField.text = ""
        root.refresh()
    }

    function leaveToDepth(depth) {
        root.directory = depth <= 0 ? "" : root.directorySegments.slice(0, depth).join("/") + "/"
        root.prefix = ""
        filterField.text = ""
        root.refresh()
    }

    // How many keys one step of the walk reads. Measured against this installation: a page of
    // 1,000 objects takes about four seconds to come back and one of 200 under two, because what
    // costs is the payload - every key arrives as a whole object document and the walk only wants
    // the names. Smaller pages also put the first folders on screen sooner, since the level fills
    // in as the walk goes rather than when it ends.
    readonly property int pageSize: 200

    // ── Reading one level ────────────────────────────────────────────────────
    // One request. ESM keeps each object's parent path as a field and indexes it, so a level is
    // asked for directly - "list-objects" with a delimiter answers with the objects whose parent
    // is exactly this folder and, separately, the directories one step below it.
    //
    // This page used to walk the level instead: read a page of keys, work out where one folder's
    // block ended, count it, skip over it, repeat. That was the only thing the API could answer
    // before the delimiter existed, and on a bucket of 200,000 keys it cost a deep skip the
    // database had to walk. Nothing of it is left here.
    property var levelDirectories: []

    // ── One level of the folder ──────────────────────────────────────────────
    // What the tree draws: the directories the server named, then the objects that sit directly
    // here. Both are handed over as objects, the directories as keys ending in "/" - what ESM
    // itself calls a directory marker - and "displayKey" is the name with the path above it
    // stripped off, so the tree draws one flat level rather than nesting the path inside itself.
    readonly property var folderEntries: {
        const out = []
        for (const path of root.levelDirectories) {
            out.push({
                key: path,
                displayKey: String(path).substring(root.directory.length),
                bucketErn: root.bucketErn,
                isFolder: true,
                fileCount: 0,
                size: 0
            })
        }
        for (const object of root.allObjects) {
            out.push(Object.assign({}, object, {
                displayKey: String(object.key).substring(root.directory.length),
                isFolder: false
            }))
        }
        return out
    }

    readonly property int folderDirectoryCount: root.levelDirectories.length
    readonly property int folderFileCount: root.allObjects.length

    // Typing is not a query. Each keystroke restarts this, and the listing is asked for once the field has settled.
    Timer {
        id: filterDebounce
        interval: 350
        onTriggered: root.refresh()
    }

    property var allObjects: []
    property int totalCount: 0
    property var bucketLookup: ({})
    // {name, ern, ...} for every bucket in the namespace - what the copy dialog offers as targets.
    // A copy names its target by ERN, so a name on its own is not enough to send.
    property var bucketChoices: []
    property var pendingBucketErns: []
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    // Above this many objects a purge is worth handing to the server's background worker: a
    // synchronous purge removes them one request at a time and a bucket of any real size outlasts
    // the request's own transfer timeout. Same number the bucket list uses.
    readonly property int asyncPurgeThreshold: 1000
    // What the last purge or touch did. Kept on the page because neither shows up in the tree
    // below when the answer arrives: a background purge is still running, and a touch changes
    // nothing a listing displays at all.
    property string actionNote: ""

    // The priority this bucket states for its notifications, or empty for one that states none.
    // Read out of the bucket list the page already holds rather than asked for on its own: there
    // is no "get bucket" action, and the listing carries it.
    readonly property string bucketPriority: {
        if (root.bucketErn.length === 0) return ""
        const bucket = root.bucketChoices.find(b => b.ern === root.bucketErn)
        return bucket ? String(bucket.priority || "") : ""
    }

    signal back()
    signal openObjectDetails(string objectErn, string objectKey, string bucketName, var details)

    // In the single-bucket view every row belongs to root.bucketName; in the aggregate "all
    // buckets" view rows can belong to any bucket, so look the name up by the row's own bucketErn.
    function bucketNameFor(row) {
        if (root.bucketErn.length > 0)
            return root.bucketName
        return root.bucketLookup[row.bucketErn] || "—"
    }

    function statusColor(status) {
        if (status === "COMPLETED") return "#4cd97b"
        if (status === "UPLOADING" || status === "UPLOADED") return "#ffb545"
        if (status === "CREATED") return "#4f8cff"
        return "#9aa1ac"
    }

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view objects."
            return
        }
        allObjects = []
        totalCount = 0
        bucketLookup = {}
        pendingBucketErns = []
        error = ""
        loading = true
        // One level at a time, and only the level on screen: the folders in it are named and
        // stepped over, and what is inside one is not read until it is opened.
        if (root.bucketErn.length > 0)
            if (root.searching)
                esmClient.fetchObjects(root.bucketErn, root.queryPrefix, 0, root.pageSize, "key", "asc", true)
            else
                esmClient.fetchObjectLevel(root.bucketErn, root.queryLevel, 0, root.pageSize, "asc", true)
        else
            esmClient.fetchBuckets("", 0, 100)
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()
    onBucketErnChanged: if (visible) refresh()

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default: a table that reloads while it is being read
        // moves rows out from under the pointer. See AppSettings::liveListUpdates().
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0 && root.visible && root.loggedIn
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: esmClient
        function onBucketsLoaded(list, total) {
            // Captured before the guard below: in single-bucket mode that returns early, and the
            // copy dialog needs the bucket list precisely in that mode.
            root.bucketChoices = list
            if (!root.loading || root.bucketErn.length > 0)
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
            root.bucketLookup = lookup
            root.pendingBucketErns = erns
            for (let i = 0; i < list.length; i++)
                esmClient.fetchObjects(list[i].ern, root.prefix, 0, root.pageSize, "key", "asc", true)
        }
        function onBucketsFailed(message) {
            if (!root.loading || root.bucketErn.length > 0)
                return
            root.loading = false
            root.error = message
        }
        function onObjectsLoaded(ern, list, total) {
            if (!root.loading)
                return
            // The aggregate view collects every bucket's listing; a search inside one bucket is
            // the one answer it asked for.
            if (root.bucketErn.length === 0)
                root.allObjects = root.allObjects.concat(list)
            else
                root.allObjects = list
            // Set before the single-bucket branch returns - it used to be assigned only on the
            // aggregate path below, so a single bucket always reported a total of 0.
            root.totalCount = root.bucketErn.length > 0 ? total : root.totalCount + total
            if (root.bucketErn.length > 0) {
                if (ern !== root.bucketErn) return
                return
            }
            root.pendingBucketErns = root.pendingBucketErns.filter(function (e) { return e !== ern })
            if (root.pendingBucketErns.length === 0) {
                root.loading = false
                root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
            }
        }
        function onObjectsLevelLoaded(ern, level, objects, directories, total) {
            // Only this page's bucket, and only the level it is showing: a level that arrives
            // after the page has been pointed somewhere else describes a folder nobody is in.
            if (ern !== root.bucketErn || level !== root.queryLevel) return
            root.loading = false
            root.error = ""
            root.allObjects = objects
            root.levelDirectories = directories
            root.totalCount = total
            root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onObjectsFailed(ern, message) {
            if (!root.loading)
                return
            root.error = message
            if (root.bucketErn.length > 0) {
                if (ern === root.bucketErn)
                    root.loading = false
                return
            }
            root.pendingBucketErns = root.pendingBucketErns.filter(function (e) { return e !== ern })
            if (root.pendingBucketErns.length === 0)
                root.loading = false
        }

        function onBucketPurged(bucketErn, async, objects) {
            if (bucketErn !== root.bucketErn) return
            root.actionNote = async
                ? "Purging " + objects + " object(s) in the background. The bucket empties over the next few refreshes."
                : "Purged " + objects + " object(s)."
        }
        // The listing carries each object's lifecycle state, so the row's badge is only right
        // again once it has been re-read - the server is the one that knows whether the archive
        // actually took the bytes.
        function onObjectLifecycleChanged(objectErn, lifecycleState, restoredUntil) {
            if (!root.visible) return
            root.actionNote = lifecycleState === "ARCHIVED"
                    ? "Archived. The object is listed and sized as before; its bytes are in the archive until it is restored."
                    : "Restored" + (restoredUntil.length > 0 ? ", online until " + DateFormat.format(restoredUntil) : "")
                      + ". It is archived again if it goes unused for that long."
            root.refresh()
        }
        function onObjectLifecycleFailed(message) {
            if (!root.visible) return
            root.error = message
        }

        function onObjectsTouched(bucketErn, prefix, async, objects) {
            // Only while this page is on screen: the bucket list can start a touch too, and its
            // note belongs there rather than waiting here to be found on the next visit.
            if (!root.visible) return
            // The key is a prefix even when it is a whole key, so a key another key starts with
            // selects both. Reporting the count the server actually announced rather than "1" is
            // what makes that visible instead of surprising.
            root.actionNote = objects === 1
                    ? "Announced \"" + prefix + "\". Nothing about it was modified."
                    : "Announced " + objects + " object(s) under \"" + prefix + "\". Nothing about them was modified."
        }

        // Named for the bucket it is about, and only that bucket's page re-reads. Two things were
        // wrong with refreshing on any of them: a purge started from the bucket list reloaded this
        // page while it was not even on screen - and in the aggregate view that means a listing of
        // every bucket followed by an object fetch per bucket, for something the user is not
        // looking at. Worse, that listing arrived at the bucket page as though it had asked for
        // it, and replaced the page it was showing.
        function onObjectsReload(bucketErn) {
            if (!root.visible) return
            if (root.bucketErn.length > 0 && bucketErn !== root.bucketErn) return
            refresh()
        }

        function onObjectUploaded(ern, key) {
            addObjectDialog.uploading = false
            addObjectDialog.close()
        }

        function onObjectRenamed(ern, key) {
            transferDialog.busy = false
            transferDialog.close()
        }
        function onObjectCopied(ern, key) {
            transferDialog.busy = false
            transferDialog.close()
        }
        function onObjectMoved(ern, key) {
            transferDialog.busy = false
            transferDialog.close()
        }
        // Reported in the dialog rather than in the page's error line: the dialog is what the user
        // is looking at, and a target key that is already taken is something to correct there and
        // try again, not a reason to close it.
        function onObjectTransferFailed(message) {
            transferDialog.busy = false
            transferDialog.errorText = message
        }
        function onObjectUploadFailed(message) {
            addObjectDialog.uploading = false
            addObjectDialog.errorText = message
        }
        function onUploadProgress(ern, key, bytesSent, bytesTotal) {
            addObjectDialog.bytesSent = bytesSent
            addObjectDialog.bytesTotal = bytesTotal
        }
    }

    function baseName(fileUrl) {
        const path = fileUrl.toString()
        const idx = path.lastIndexOf("/")
        return idx >= 0 ? path.substring(idx + 1) : path
    }

    // Same conversation the bucket list has before a purge, and for the same reason: a background
    // purge answers immediately and keeps deleting, so the bucket is not empty when the dialog
    // closes and its counts fall over the following refreshes.
    Dialog {
        id: purgeDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // What the server says the bucket holds, which is what decides whether waiting for the
        // purge is a reasonable thing to offer.
        readonly property int objectCount: root.totalCount
        readonly property bool large: purgeDialog.objectCount > root.asyncPurgeThreshold

        // Announcing is what a purge has always done, so silence is asked for each time rather
        // than remembered - see the buckets page, which offers the same choice.
        onOpened: notifyCheck.checked = true

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: purgeDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Purge Bucket"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: root.bucketName + "  ·  " + purgeDialog.objectCount + " objects"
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
                text: "⚠  Every object in this bucket is deleted, and there is no undo."
                      + (purgeDialog.large ? " Objects are removed one at a time, so "
                                             + purgeDialog.objectCount + " of them take a while." : "")
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#6b7280"
                font.pixelSize: 11
                visible: purgeDialog.large
                text: "Deleting in the background hands the work to the server and answers straight away: the bucket "
                      + "is not empty when this dialog closes, and its counts fall over the following refreshes. "
                      + "Waiting for it keeps this window on the request until every object is gone, which for a "
                      + "bucket this size can outlast the request's own timeout."
            }

            // The CLI's --no-notify, put the way round it is actually decided: announcing is what
            // a purge does, and this is the box that stops it.
            Column {
                width: parent.width
                spacing: Density.space(6)

                CheckBox {
                    id: notifyCheck
                    text: "Announce each removed object to subscribers"
                    checked: true
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: notifyCheck.checked ? "#6b7280" : "#e0a458"
                    font.pixelSize: 11
                    text: notifyCheck.checked
                          ? "One esm.object.deleted event per object, which is what a subscriber keeping an index "
                            + "of keys needs - \"the bucket was purged\" does not say which ones went. For "
                            + purgeDialog.objectCount + " objects that is " + purgeDialog.objectCount
                            + " deliveries, and they are not free at either end."
                          : "⚠  The objects are removed in silence. Right for test data; wrong wherever something "
                            + "keeps its own record of this bucket, which then goes quietly stale - there is no "
                            + "later event to reconcile it, and touching the bucket re-announces only what is "
                            + "still there, never what was removed."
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
                    onClicked: purgeDialog.close()
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    // Only worth choosing between when the bucket is big enough for the wait to
                    // matter; below that the single button does what "wait for it" would.
                    Button {
                        text: purgeDialog.large ? "Wait for it" : "Purge"
                        flat: purgeDialog.large
                        highlighted: !purgeDialog.large
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        onClicked: {
                            root.actionNote = ""
                            esmClient.purgeBucket(root.bucketErn, false, notifyCheck.checked)
                            purgeDialog.close()
                        }
                    }
                    Button {
                        text: "Delete in background"
                        visible: purgeDialog.large
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: {
                            root.actionNote = ""
                            esmClient.purgeBucket(root.bucketErn, true, notifyCheck.checked)
                            purgeDialog.close()
                        }
                    }
                }
            }
        }
    }
    FileDialog {
        id: fileDialog
        title: "Select a file to upload"
        // Opens where the last file dialog was left, and records where this one ends up - see
        // AppSettings::lastFileDialogFolder. The binding is what a freshly created dialog starts
        // from; navigating inside it replaces the value, which onAccepted then stores.
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            addObjectDialog.selectedFileUrl = selectedFile
            addObjectDialog.open()
        }
    }

    Dialog {
        id: addObjectDialog
        modal: true
        anchors.centerIn: parent
        width: 480
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property url selectedFileUrl: ""
        property bool uploading: false
        property string errorText: ""
        property real bytesSent: 0
        property real bytesTotal: 0

        // What this one object's notifications are sent at. The first entry hands the decision back
        // to the bucket, which is the normal case and the default - the other three are this object
        // saying something narrower than the bucket does, which is why they outrank it.
        readonly property var options: ["Bucket default", "LOW", "MEDIUM", "HIGH"]
        readonly property string wantedPriority: priorityCombo.currentIndex <= 0 ? "" : priorityCombo.currentText

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            keyField.text = root.baseName(selectedFileUrl)
            errorText = ""
            uploading = false
            bytesSent = 0
            bytesTotal = 0
            priorityCombo.currentIndex = 0
            // The bucket's own priority, to name it on the first entry. In single-bucket mode
            // nothing has fetched the bucket list yet - the same reason the transfer dialog
            // refreshes it on the way in - and the label fills itself in when the answer arrives.
            if (root.bucketPriority.length === 0)
                esmClient.fetchBuckets("", 0, 100)
            keyField.forceActiveFocus()
        }

        contentItem: Column {
            width: addObjectDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Upload Object"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Upload the selected file to the \"" + root.bucketName + "\" bucket."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: 1
                Text { text: "File"; color: "#6b7280"; font.pixelSize: 10 }
                Text {
                    text: addObjectDialog.selectedFileUrl.toString().replace("file://", "")
                    color: "#c4c9d1"
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Object key"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: keyField
                    width: parent.width
                    placeholderText: "e.g. images/logo.png"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (uploadButton.enabled) uploadButton.clicked()
                }
                Text {
                    text: addObjectDialog.errorText
                    color: "#ff6b6b"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                    visible: text.length > 0
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Notification priority"; color: "#9aa1ac"; font.pixelSize: 12 }
                ComboBox {
                    id: priorityCombo
                    width: parent.width
                    model: addObjectDialog.options
                    // The bucket's setting is named on the closed box rather than built into the
                    // model, so choosing to leave it alone does not mean guessing what is being
                    // left alone - and the bucket list arriving mid-dialog cannot rebuild the
                    // model under a selection that has already been made.
                    displayText: currentIndex <= 0
                                 ? (root.bucketPriority.length > 0
                                    ? "Bucket default (" + root.bucketPriority + ")"
                                    : "Bucket default (none set)")
                                 : currentText
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    text: priorityCombo.currentIndex <= 0
                          ? (root.bucketPriority.length > 0
                             ? "Notifications about this object are sent at the bucket's priority, "
                               + root.bucketPriority + "."
                             : "The bucket states no priority, so notifications about this object take the "
                               + "default of the queue they are delivered to.")
                          : "This object's own priority, which outranks the bucket's - a bucket speaks for "
                            + "everything in it, this speaks for one object. It travels with the notifications "
                            + "a subscription produces; the object itself is stored no differently."
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                visible: addObjectDialog.uploading && addObjectDialog.bytesTotal > 0

                ProgressBar {
                    width: parent.width
                    from: 0
                    to: addObjectDialog.bytesTotal
                    value: addObjectDialog.bytesSent
                    Material.accent: "#4f8cff"
                }
                Text {
                    text: SizeFormat.format(addObjectDialog.bytesSent) + " of " + SizeFormat.format(addObjectDialog.bytesTotal)
                        + " (" + Math.round(100 * addObjectDialog.bytesSent / addObjectDialog.bytesTotal) + "%)"
                    color: "#9aa1ac"
                    font.pixelSize: 11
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
                    onClicked: addObjectDialog.close()
                }

                BusyIndicator {
                    running: addObjectDialog.uploading
                    visible: addObjectDialog.uploading
                    width: 22
                    height: 22
                    anchors.right: uploadButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: uploadButton
                    text: "Upload"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !addObjectDialog.uploading && keyField.text.trim().length > 0
                    onClicked: {
                        addObjectDialog.errorText = ""
                        addObjectDialog.uploading = true
                        esmClient.uploadObject(root.bucketErn, keyField.text.trim(),
                                               addObjectDialog.selectedFileUrl, addObjectDialog.wantedPriority)
                    }
                }
            }
        }
    }

    // Rename and copy in one dialog: they ask for the same thing - a key the object should end up
    // under - and differ only in whether the original stays. Two dialogs would be the same fields
    // twice.
    Dialog {
        id: transferDialog
        modal: true
        anchors.centerIn: parent
        width: 480
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // "rename", "copy" or "move".
        property string mode: "rename"
        property var object: null
        property bool busy: false
        property string errorText: ""

        readonly property bool renaming: mode === "rename"
        readonly property bool moving: mode === "move"
        // Rename is the only one that cannot leave its bucket, so it is the only one without a
        // target bucket to choose.
        readonly property bool crossesBuckets: !renaming
        readonly property string sourceKey: object ? object.key : ""
        // A key ending in "/" is a directory marker, and acting on it acts on that one zero-byte
        // object - not on everything filed under it.
        readonly property bool directoryMarker: sourceKey.length > 0 && sourceKey.charAt(sourceKey.length - 1) === "/"

        function openFor(requestedMode, object) {
            transferDialog.mode = requestedMode
            transferDialog.object = object
            // In single-bucket mode nothing has fetched the bucket list yet, and the target combo
            // needs it; harmless to refresh it either way.
            if (requestedMode !== "rename")
                esmClient.fetchBuckets("", 0, 100)
            transferDialog.open()
        }

        // The bucket the copy lands in, resolved back to the ERN the server wants. Falls back to
        // the source bucket, which is what a copy meant only to rename a key needs.
        readonly property string targetBucketErn: {
            const chosen = root.bucketChoices.find(b => b.name === targetBucketCombo.currentText)
            return chosen ? chosen.ern : (transferDialog.object ? transferDialog.object.bucketErn : "")
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            errorText = ""
            busy = false
            targetKeyField.text = transferDialog.sourceKey
            // Preselect the bucket the object is in, so a copy that only changes the key needs no
            // thought about the target - set imperatively, since a ComboBox clobbers a binding on
            // currentIndex while it populates.
            const sourceName = root.bucketNameFor(transferDialog.object || ({}))
            targetBucketCombo.currentIndex = Math.max(0, targetBucketCombo.model.indexOf(sourceName))
            targetKeyField.forceActiveFocus()
            // Selecting the file name only - the part that is usually being changed - so typing
            // replaces it without wiping the path that leads to it.
            const slash = transferDialog.sourceKey.lastIndexOf("/", transferDialog.sourceKey.length - 2)
            targetKeyField.select(slash + 1, transferDialog.sourceKey.length)
        }

        contentItem: Column {
            width: transferDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text {
                    text: transferDialog.renaming ? "Rename Object"
                          : transferDialog.moving ? "Move Object" : "Copy Object"
                    color: "white"
                    font.pixelSize: 18
                    font.bold: true
                }
                Text {
                    text: transferDialog.renaming
                        ? "The object keeps its content, checksum and attributes; only the key changes."
                        : transferDialog.moving
                          ? "The object itself moves: nothing is left behind at the old key, and its ERN changes with it."
                          : "The copy gets its own bytes, so the two objects can be changed or deleted independently."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: 1
                Text { text: "Current key"; color: "#6b7280"; font.pixelSize: 10 }
                Text {
                    text: transferDialog.sourceKey
                    color: "#c4c9d1"
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                    width: parent.width
                }
            }

            Column {
                id: targetBucketColumn
                width: parent.width
                spacing: Density.space(6)
                // Renaming stays inside the bucket by definition - "rename-object" has no target
                // bucket - so this is a copy-only choice.
                visible: transferDialog.crossesBuckets

                Text { text: "Target bucket"; color: "#9aa1ac"; font.pixelSize: 12 }
                ComboBox {
                    id: targetBucketCombo
                    width: targetBucketColumn.width
                    model: root.bucketChoices.map(b => b.name)
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                }
                Text {
                    text: root.bucketChoices.length === 0
                          ? "Loading buckets…"
                          : transferDialog.moving
                            ? "The object can be moved to any bucket of this account."
                            : "The copy can land in any bucket of this account."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text {
                    text: transferDialog.renaming ? "New key" : "Target key"
                    color: "#9aa1ac"
                    font.pixelSize: 12
                }
                TextField {
                    id: targetKeyField
                    width: parent.width
                    placeholderText: "e.g. reports/2026/q3.csv"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (confirmButton.enabled) confirmButton.clicked()
                }
                Text {
                    // A key is a path only by convention, so a rename can move an object between
                    // what the tree shows as folders. Worth saying, since that is not what a
                    // rename does in a file system.
                    text: "A \"/\" in the key is what makes a folder here, so this can move the object to another one."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                    visible: !transferDialog.directoryMarker
                }
                Text {
                    text: "This is a directory marker. Only the marker itself is affected - the objects filed under it keep their keys."
                    color: "#ffb545"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                    visible: transferDialog.directoryMarker
                }
                Text {
                    text: transferDialog.errorText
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
                    onClicked: transferDialog.close()
                }

                BusyIndicator {
                    running: transferDialog.busy
                    visible: transferDialog.busy
                    width: 22
                    height: 22
                    anchors.right: confirmButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: confirmButton
                    text: transferDialog.renaming ? "Rename" : transferDialog.moving ? "Move" : "Copy"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    // The server refuses a target that is already taken, and the source key is
                    // always taken - so this one case is worth catching before the round trip.
                    // The server refuses a target identical to the source - which once a bucket is
                    // in play means same bucket *and* same key, since a different bucket makes the
                    // same key a perfectly good target.
                    enabled: !transferDialog.busy
                             && targetKeyField.text.trim().length > 0
                             && (targetKeyField.text.trim() !== transferDialog.sourceKey
                                 || (transferDialog.crossesBuckets && transferDialog.object
                                     && transferDialog.targetBucketErn !== transferDialog.object.bucketErn))
                    onClicked: {
                        const target = targetKeyField.text.trim()
                        transferDialog.errorText = ""
                        transferDialog.busy = true
                        if (transferDialog.renaming)
                            esmClient.renameObject(transferDialog.object.bucketErn, transferDialog.sourceKey, target)
                        else if (transferDialog.moving)
                            esmClient.moveObject(transferDialog.object.bucketErn, transferDialog.sourceKey,
                                                 transferDialog.targetBucketErn, target)
                        else
                            esmClient.copyObject(transferDialog.object.bucketErn, transferDialog.sourceKey,
                                                 transferDialog.targetBucketErn, target)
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
                leaf: root.bucketErn.length > 0 ? "Objects · " + root.bucketName : "Objects"
            }

            Item {
                width: parent.width
                height: objectsSectionHeader.implicitHeight

                SectionHeader {
                    id: objectsSectionHeader
                    title: root.bucketErn.length > 0 ? "Objects · " + root.bucketName + " (" + root.totalCount + ")": "Objects (" + root.totalCount + ")"
                    subtitle: root.bucketErn.length > 0
                        ? "Objects currently in the \"" + root.bucketName + "\" bucket."
                        : "Objects across all buckets in the " + root.namespaceName + " namespace."
                }

                Row {
                    id: headerButtonsRow
                    anchors.right: parent.right
                    anchors.verticalCenter: objectsSectionHeader.verticalCenter
                    spacing: 8
                    visible: root.bucketErn.length > 0

                    Button {
                        text: "- Purge"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        // Always asked, unlike the bucket list's menu entry: this button sits in
                        // the header of the bucket being looked at, which is a much easier thing
                        // to hit by accident than a menu entry on a named row.
                        onClicked: purgeDialog.open()
                    }

                    Button {
                        text: "+ Add Object"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: fileDialog.open()
                    }
                }
            }

            // What the last purge did, said here because a background one is still running when the
            // answer arrives and the tree below will not look any emptier yet.
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.actionNote.length > 0
                text: root.actionNote
            }

            Rectangle {
                width: parent.width
                height: treeCol.implicitHeight + 32
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: treeCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 16
                    spacing: Density.space(12)

                    // Where in the bucket this level is, and the way back up. Its own strip rather
                    // than the page's breadcrumb: that one says where the page is in the
                    // application, and this says where the listing is inside one bucket - they
                    // move for different reasons and at different rates.
                    Flow {
                        width: parent.width
                        spacing: 6
                        visible: root.bucketErn.length > 0

                        Text {
                            text: root.bucketName
                            color: root.directorySegments.length > 0
                                   ? (bucketRootArea.containsMouse ? "#4f8cff" : "#9aa1ac") : "#e5e7eb"
                            font.pixelSize: 12
                            font.bold: root.directorySegments.length === 0

                            MouseArea {
                                id: bucketRootArea
                                anchors.fill: parent
                                anchors.margins: -4
                                enabled: root.directorySegments.length > 0
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.leaveToDepth(0)
                            }
                        }

                        Repeater {
                            model: root.directorySegments

                            Row {
                                id: segmentRow
                                required property string modelData
                                required property int index
                                spacing: 6
                                // The last one is where you are: stated, not offered, the same way
                                // the page's own breadcrumb ends.
                                readonly property bool last: segmentRow.index === root.directorySegments.length - 1

                                Text { text: "/"; color: "#4a5160"; font.pixelSize: 12 }
                                Text {
                                    text: segmentRow.modelData
                                    color: segmentRow.last ? "#e5e7eb"
                                           : (segmentArea.containsMouse ? "#4f8cff" : "#9aa1ac")
                                    font.pixelSize: 12
                                    font.bold: segmentRow.last

                                    MouseArea {
                                        id: segmentArea
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        enabled: !segmentRow.last
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.leaveToDepth(segmentRow.index + 1)
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        width: parent.width
                        height: 36

                        TextField {
                            id: filterField
                            width: Math.min(320, parent.width - 260)
                            height: 40
                            anchors.verticalCenter: parent.verticalCenter
                            placeholderText: "Filter this folder by the start of a name..."
                            Material.accent: "#4f8cff"
                            selectByMouse: true
                            rightPadding: clearFilter.width + 14
                            onTextChanged: {
                                root.prefix = text
                                filterDebounce.restart()
                            }

                            // Emptying the field is all this needs to do: the filter is bound to the
                            // text above, so the listing follows on its own.
                            ClearButton {
                                id: clearFilter
                                field: filterField
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Text {
                                text: root.loading
                                      ? "Reading…"
                                      : (root.bucketErn.length > 0 && !root.searching
                                         ? root.folderDirectoryCount + " folder(s), " + root.folderFileCount
                                           + " of " + root.totalCount + " object(s) here · updated "
                                           + root.lastUpdatedText
                                         : root.allObjects.length + " of " + root.totalCount
                                           + " match(es) · updated " + root.lastUpdatedText)
                                color: "#6b7280"
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            // Only the aggregate view has a tree to fold: one folder's level has
                            // nothing nested inside it to open.
                            Button {
                                text: "Expand all"
                                flat: true
                                visible: root.bucketErn.length === 0 || root.searching
                                Material.theme: Material.Dark
                                onClicked: objectTree.expandAll()
                            }
                            Button {
                                text: "Collapse all"
                                flat: true
                                visible: root.bucketErn.length === 0 || root.searching
                                Material.theme: Material.Dark
                                onClicked: objectTree.collapseAll()
                            }
                            Button {
                                text: "⟳"
                                flat: true
                                font.pixelSize: 16
                                implicitWidth: 32
                                Material.theme: Material.Dark
                                onClicked: root.refresh()
                            }
                        }
                    }

                    Text {
                        visible: root.error.length > 0
                        width: parent.width
                        text: root.error
                        color: "#ff6b6b"
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        visible: !root.loading && root.error.length === 0 && objectTree.visibleRows.length === 0
                        // Said as what was actually asked: the filter is matched from the start of
                        // the key, so "Catedral" finds nothing in a bucket that files it under
                        // "DEMODLI/Catedral..." - and that reads as a missing object rather than as
                        // the wrong question unless it is spelled out.
                        text: root.prefix.length > 0
                              ? "Nothing here begins with \"" + root.prefix + "\"."
                              : (root.directory.length > 0 ? "This folder is empty." : "No objects found.")
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    ObjectTree {
                        id: objectTree
                        width: parent.width
                        // One level of the folder on screen, not the whole bucket: the keys under
                        // it are grouped into directories and files above, and a directory is not
                        // read until it is opened. The aggregate view across every bucket keeps
                        // the old whole-tree behaviour, where there is no one folder to be in.
                        // A level navigates; a search is a tree of what was found, which is where
                        // folding is worth having again.
                        lazy: root.bucketErn.length > 0 && !root.searching
                        objects: (root.bucketErn.length > 0 && !root.searching) ? root.folderEntries : root.allObjects
                        // Already applied by the server for this folder; left off the tree so it
                        // does not sieve a second time by substring and hide a folder whose own
                        // name does not contain what was typed.
                        // Already applied by the server in both listings, so the tree is not asked
                        // to sieve a second time - that would hide a folder whose own name does
                        // not contain what was typed, along with everything found inside it.
                        filter: ""
                        onOpenDirectory: (name) => root.enterDirectory(name)
                        onOpenObject: (object) => root.openObjectDetails(object.ern, object.key, root.bucketNameFor(object), object)
                        onDeleteObject: (object) => esmClient.deleteObject(object.bucketErn, object.ern)
                        onRenameObject: (object) => transferDialog.openFor("rename", object)
                        onCopyObject: (object) => transferDialog.openFor("copy", object)
                        onMoveObject: (object) => transferDialog.openFor("move", object)
                        // Straight through, no dialog: the key selects the one object, nothing
                        // about it is modified, and there is no count worth warning about. The
                        // bucket-wide touch is the one that asks first, on the bucket list.
                        onTouchObject: (object) => {
                            root.actionNote = ""
                            esmClient.touchObjects(object.bucketErn, object.key, false)
                        }
                        // No confirmation on either: archiving is undone by restoring, and the
                        // object itself - its key, size, attributes and history - is untouched in
                        // both directions. What changes is whether the bytes are online.
                        onArchiveObject: (object) => {
                            root.actionNote = ""
                            esmClient.setObjectArchived(object.ern, true)
                        }
                        onRestoreObject: (object) => {
                            root.actionNote = ""
                            esmClient.setObjectArchived(object.ern, false)
                        }
                    }

                    // Only when a folder was too large to read all of. A level is grouped from the
                    // keys under it, so a folder read only in part may be missing whole
                    // subfolders - which looks exactly like a folder that does not have them.
                    // Only the objects of this level are paged; the directories all come back at
                    // once, so what is said here is about the files in the folder and not about
                    // anything hidden below it.
                    Text {
                        visible: root.totalCount > root.allObjects.length
                        width: parent.width
                        text: "Showing " + root.allObjects.length + " of " + root.totalCount
                              + " objects in this folder. Type the start of a name to narrow it."
                        color: "#ffb545"
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
