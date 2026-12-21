import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string bucketErn: ""
    property string bucketName: ""
    property var details: ({})

    signal back()
    signal viewObjects(string bucketErn, string bucketName)

    // What gets archived and when - see Entity::ESM::LifecycleRule. Not part of a bucket listing,
    // so the page asks for them when it is pointed at a bucket.
    property var lifecycleRules: []
    property bool lifecycleLoading: false
    property string lifecycleError: ""
    property string lifecycleNote: ""

    // Euclid's own buckets are read straight off the disk by the modules that use them, which know
    // nothing of an archive - the server refuses rules on those, so they are not offered here.
    readonly property bool lifecycleAllowed: !root.detail("internal", false)

    function loadLifecycle() {
        if (!root.loggedIn || root.bucketErn.length === 0 || !root.lifecycleAllowed)
            return
        root.lifecycleLoading = true
        root.lifecycleError = ""
        esmClient.fetchBucketLifecycle(root.bucketErn)
    }

    // The whole set goes back every time, because that is what the server stores: there is no
    // "add one rule" action, and sending a subset would drop the rest.
    function saveLifecycle(rules) {
        root.lifecycleNote = ""
        root.lifecycleError = ""
        root.lifecycleLoading = true
        esmClient.setBucketLifecycle(root.bucketErn, rules)
    }

    function removeLifecycleRule(id) {
        root.saveLifecycle(root.lifecycleRules.filter(rule => rule.id !== id))
    }

    function toggleLifecycleRule(id, enabled) {
        root.saveLifecycle(root.lifecycleRules.map(function (rule) {
            return rule.id === id ? Object.assign({}, rule, { enabled: enabled }) : rule
        }))
    }

    // An edit replaces the rule of that id; a new one is appended. Same path either way, so the
    // dialog does not have to know which it is doing.
    function applyLifecycleRule(rule) {
        const rest = root.lifecycleRules.filter(existing => existing.id !== rule.id)
        root.saveLifecycle(rest.concat([rule]))
    }

    // Erns look like ern:esm:{region}:{accountId}:{namespace}:bucket:{name}
    function ernPart(index) {
        const parts = root.bucketErn.split(":")
        return index < parts.length ? parts[index] : "—"
    }

    function detail(key, fallback) {
        return root.details && root.details[key] !== undefined ? root.details[key] : fallback
    }

    function tagList() {
        const tags = detail("tags", {})
        return tags ? Object.keys(tags) : []
    }

    // No "get single bucket" action exists server-side to re-fetch after a mutation, so apply the
    // now-confirmed change to the local details snapshot instead (reassigned, not mutated in
    // place, so the "var" property change notification actually fires).
    function addTagLocally(key, value) {
        const tags = Object.assign({}, detail("tags", {}))
        tags[key] = value
        root.details = Object.assign({}, root.details, { tags: tags })
    }

    function removeTagLocally(key) {
        const tags = Object.assign({}, detail("tags", {}))
        delete tags[key]
        root.details = Object.assign({}, root.details, { tags: tags })
    }

    // Same reason as the tag helpers above: nothing re-reads the bucket, so the confirmed setting
    // is written into the local snapshot.
    function setEncryptionLocally(keyErn) {
        root.details = Object.assign({}, root.details, { encrypted: keyErn.length > 0, encryptionKeyErn: keyErn })
    }

    // Whether the *next* object written here is encrypted. Says nothing about what the bucket
    // already holds, which is the whole point of the warnings below.
    readonly property bool encrypted: !!detail("encrypted", false)
    readonly property string encryptionKeyErn: detail("encryptionKeyErn", "")
    // What the last enable/disable reported, kept on screen because it is the number an operator
    // has to act on and nothing else will tell them again.
    property string encryptionNote: ""

    // The priority this bucket's notifications are sent at: "LOW", "MEDIUM", "HIGH", or empty for
    // a bucket that states none. Empty is not MEDIUM - it leaves the priority to the queue the
    // notification is delivered to, which is how every bucket behaved before this existed.
    readonly property string priority: detail("priority", "")
    // "None" first, because clearing is a real choice and the only way back to the queue's own
    // default. The combo's index is this list's, and index 0 sends an empty priority.
    readonly property var priorityOptions: ["None", "LOW", "MEDIUM", "HIGH"]
    property string priorityNote: ""
    property string priorityError: ""

    // Nothing re-reads the bucket after this call either - see addTagLocally() above.
    function setPriorityLocally(priority) {
        root.details = Object.assign({}, root.details, { priority: priority })
    }

    // Whether an upload over an existing key keeps the object it replaces as a non-current version.
    readonly property bool versioning: !!detail("versioning", false)
    // The most non-current versions a key keeps; 0 keeps them all.
    readonly property int maxVersions: Number(detail("maxVersions", 0))
    property bool versioningSaving: false
    property string versioningNote: ""
    property string versioningError: ""

    // Nothing re-reads the bucket after this call either - see addTagLocally() above.
    function setVersioningLocally(versioning, maxVersions) {
        root.details = Object.assign({}, root.details, { versioning: versioning, maxVersions: maxVersions })
    }

    // One instance of this page serves every bucket, so a note about the last one must not follow
    // the user to the next.
    onBucketErnChanged: {
        maxVersionsSpin.value = Qt.binding(function () { return root.maxVersions })
        root.versioningNote = ""
        root.versioningError = ""
        root.versioningSaving = false
        root.encryptionNote = ""
        root.priorityNote = ""
        root.priorityError = ""
        root.purgeNote = ""
        root.lifecycleRules = []
        root.lifecycleError = ""
        root.lifecycleNote = ""
        root.loadLifecycle()
    }

    onVisibleChanged: if (visible) root.loadLifecycle()
    onLoggedInChanged: if (loggedIn && visible) root.loadLifecycle()

    Connections {
        target: esmClient
        function onBucketEncryptionEnabled(bucketErn, keyErn, keyId, algorithm, keyCreated, existingObjects) {
            if (bucketErn !== root.bucketErn) return
            encryptionDialog.saving = false
            encryptionDialog.close()
            root.setEncryptionLocally(keyErn)
            root.encryptionNote = "Encrypting under " + (keyCreated ? "new " : "") + algorithm + " key " + keyId + ". "
                    + (existingObjects > 0
                       ? existingObjects + " object(s) already in this bucket are still stored unencrypted - copy or re-upload them to encrypt them."
                       : "The bucket was empty, so everything it holds from now on is encrypted.")
        }
        function onBucketEncryptionDisabled(bucketErn, previousKeyErn, previousKeyId, encryptedObjects) {
            if (bucketErn !== root.bucketErn) return
            encryptionDialog.saving = false
            encryptionDialog.close()
            root.setEncryptionLocally("")
            root.encryptionNote = encryptedObjects > 0
                    ? encryptedObjects + " object(s) are still stored encrypted and are still read back through their key"
                      + (previousKeyId.length > 0 ? " (" + previousKeyId + ")" : "")
                      + " - do not delete it in EKM while they exist."
                    : "Nothing in this bucket is stored encrypted any more."
        }
        function onBucketEncryptionFailed(message) {
            encryptionDialog.saving = false
            encryptionDialog.errorText = message
        }
        function onBucketLifecycleLoaded(bucketErn, rules) {
            if (bucketErn !== root.bucketErn) return
            root.lifecycleLoading = false
            root.lifecycleRules = rules
            root.lifecycleError = ""
        }
        function onBucketLifecycleChanged(bucketErn, rules) {
            if (bucketErn !== root.bucketErn) return
            root.lifecycleLoading = false
            root.lifecycleRules = rules
            root.lifecycleError = ""
            lifecycleRuleDialog.saving = false
            lifecycleRuleDialog.close()
            root.lifecycleNote = rules.length === 0
                    ? "Lifecycle rules removed. Objects already archived stay archived."
                    : rules.length + " rule(s) in force. They decide what gets archived from here on; "
                      + "nothing already archived is brought back."
        }
        function onBucketLifecycleFailed(bucketErn, message) {
            if (bucketErn !== root.bucketErn) return
            root.lifecycleLoading = false
            lifecycleRuleDialog.saving = false
            if (lifecycleRuleDialog.opened) lifecycleRuleDialog.errorText = message
            else root.lifecycleError = message
        }

        function onBucketPriorityChanged(bucketErn, name, priority) {
            if (bucketErn !== root.bucketErn) return
            root.setPriorityLocally(priority)
            root.priorityError = ""
            root.priorityNote = priority.length > 0
                    ? "Notifications from this bucket are sent at " + priority + " priority. Objects that name "
                      + "their own keep it, and nothing already delivered changes."
                    : "This bucket no longer states a priority. Its notifications take the default of the queue "
                      + "they are delivered to."
        }
        function onBucketVersioningChanged(bucketErn, versioning, maxVersions) {
            if (bucketErn !== root.bucketErn) return
            root.versioningSaving = false
            const limitChanged = maxVersions !== root.maxVersions
            const switched = versioning !== root.versioning
            root.setVersioningLocally(versioning, maxVersions)
            root.versioningError = ""
            if (switched) {
                root.versioningNote = versioning
                        ? "Versioning is on. The next upload over an existing key keeps the object it replaces."
                        : "Versioning is off. Versions kept so far stay until they are deleted."
            } else if (limitChanged) {
                root.versioningNote = maxVersions > 0
                        ? "Each key keeps at most " + maxVersions + " previous version(s). Older ones are deleted the next "
                          + "time that key is overwritten - not now."
                        : "Each key keeps every previous version."
            }
        }
        function onBucketVersioningFailed(message) {
            // The box is bound to what is stored, so it is already showing the setting the bucket
            // still has - this says why the change did not happen.
            root.versioningSaving = false
            root.versioningNote = ""
            root.versioningError = message
        }
        function onBucketPriorityFailed(message) {
            // The combo is bound to what is stored, so it has already snapped back to the setting
            // the bucket still has - this says why it did.
            root.priorityNote = ""
            root.priorityError = message
        }
        function onBucketTagAdded(bucketErn, key, value) {
            if (bucketErn !== root.bucketErn) return
            addTagDialog.saving = false
            addTagDialog.close()
            root.addTagLocally(key, value)
        }
        function onBucketTagAddFailed(message) {
            addTagDialog.saving = false
            addTagDialog.errorText = message
        }
        function onBucketTagDeleted(bucketErn, key) {
            if (bucketErn !== root.bucketErn) return
            root.removeTagLocally(key)
        }
        function onBucketPurged(bucketErn, async, objects) {
            if (bucketErn !== root.bucketErn) return
            root.purgeNote = async
                    ? "Purging " + objects + " object(s) in the background. The counts above fall as it works through them."
                    : "Purged " + objects + " object(s)."
        }
    }

    readonly property int objects: Number(detail("objects", 0))
    // Directory markers - zero-byte keys ending in "/" that hold an empty directory open for a
    // transfer client. Not objects, and shown as their own figure rather than added to the one
    // above: on a transfer bucket they are most of what is there, and counting them as objects is
    // what made one read "5 objects, 0 B" for a single empty receipt file.
    readonly property int directories: Number(detail("directories", 0))

    // See EsmBucketsPage: past this many objects a synchronous purge outlasts its own request.
    readonly property int asyncPurgeThreshold: 1000
    // What the last purge did; a background one is still running when the answer arrives.
    property string purgeNote: ""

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
                leaf: root.bucketName
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.bucketName
                    subtitle: root.bucketErn
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 8

                    Button {
                        text: "- Purge"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        enabled: root.objects > 0
                        onClicked: {
                            // Same rule as the buckets table: a bucket of any size goes to the
                            // server's background purge rather than being waited for, and that is
                            // asked rather than assumed.
                            if (root.objects > root.asyncPurgeThreshold) purgeDialog.open()
                            else esmClient.purgeBucket(root.bucketErn, false)
                        }
                    }

                    Button {
                        text: "View Objects"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: root.viewObjects(root.bucketErn, root.bucketName)
                    }
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.purgeNote.length > 0
                text: root.purgeNote
            }

            Flow {
                width: parent.width
                spacing: 18

                StatCard { title: "Objects"; value: String(root.objects); trend: "in bucket"; trendUp: true; accent: "#4cd97b" }
                StatCard { title: "Directories"; value: String(root.directories); trend: "markers"; trendUp: true; accent: "#4ca6d9" }
                StatCard { title: "Size"; value: SizeFormat.format(root.detail("size", 0)); trend: "on disk"; trendUp: true; accent: "#c56bff" }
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
                    DetailField { width: identityCol.width; label: "Bucket name"; value: root.bucketName; copyable: true }
                    DetailField { width: identityCol.width; label: "Bucket ERN"; value: root.bucketErn; copyable: true }
                }
            }

            Rectangle {
                width: parent.width
                height: encryptionCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: encryptionCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Text { text: "Encryption at Rest"; color: "white"; font.pixelSize: 15; font.bold: true }

                    CheckBox {
                        id: encryptionCheck
                        text: "Encrypt objects written to this bucket"
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        checked: root.encrypted
                        // The box never flips on its own: the click asks, the server answers, and
                        // the binding above is what shows the bucket's actual setting meanwhile.
                        onClicked: {
                            checked = Qt.binding(function () { return root.encrypted })
                            encryptionDialog.openFor(!root.encrypted)
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#9aa1ac"
                        font.pixelSize: 12
                        text: root.encrypted
                              ? "Objects written from here on are encrypted with the bucket's EKM key before they reach the disk and decrypted on the way back out. Uploads and downloads are unchanged."
                              : "Objects written from here on are stored in the clear. Objects written while encryption was on stay encrypted and keep working."
                    }

                    DetailField {
                        width: encryptionCol.width
                        visible: root.encryptionKeyErn.length > 0
                        label: "Encryption key ERN"
                        value: root.encryptionKeyErn
                        copyable: true
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#e0a458"
                        font.pixelSize: 12
                        visible: root.encryptionNote.length > 0
                        text: root.encryptionNote
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: versioningCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: versioningCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Row {
                        spacing: 10
                        Text { text: "Versioning"; color: "white"; font.pixelSize: 15; font.bold: true }
                        BusyIndicator {
                            running: root.versioningSaving
                            visible: root.versioningSaving
                            width: 20
                            height: 20
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    CheckBox {
                        id: versioningCheck
                        text: "Keep previous versions of overwritten objects"
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !root.versioningSaving && root.loggedIn
                        checked: root.versioning
                        // As with encryption: the click asks, the server answers, and until then
                        // the box goes on showing what the bucket is actually set to.
                        onClicked: {
                            checked = Qt.binding(function () { return root.versioning })
                            root.versioningNote = ""
                            root.versioningError = ""
                            root.versioningSaving = true
                            esmClient.setBucketVersioning(root.bucketErn, !root.versioning)
                        }
                    }

                    // The limit. Only while versioning is on: off, no version is kept for it to
                    // limit. Disabling the row takes the spin box and its Apply/Reset with it,
                    // and the dimming says why the labels beside them are not to be acted on.
                    Row {
                        spacing: 12
                        enabled: root.versioning
                        opacity: enabled ? 1.0 : 0.45

                        // An edit left unapplied when versioning goes off is dropped, so it is not
                        // waiting there, unexplained, when versioning comes back on.
                        onEnabledChanged: if (!enabled) maxVersionsSpin.value = Qt.binding(function () { return root.maxVersions })

                        Text {
                            text: "Keep at most"
                            color: "#c4c9d1"
                            font.pixelSize: 13
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        SpinBox {
                            id: maxVersionsSpin
                            from: 0
                            to: 10000
                            editable: true
                            width: 170
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            enabled: !root.versioningSaving && root.loggedIn
                            // Bound to what is stored until the user changes it; Apply sends it,
                            // Reset (and a bucket change) brings the binding back.
                            value: root.maxVersions
                            textFromValue: (v, locale) => v === 0 ? "Unlimited" : Number(v).toLocaleString(locale, "f", 0)
                            valueFromText: (text, locale) => {
                                const t = text.trim().toLowerCase()
                                if (t.length === 0 || t === "unlimited" || t === "∞") return 0
                                const n = Number.fromLocaleString(locale, text)
                                return isNaN(n) ? 0 : Math.max(0, Math.round(n))
                            }
                            // Digits, or a word starting with "u" on the way to "Unlimited".
                            validator: RegularExpressionValidator { regularExpression: /^(\d{0,5}|[Uu][A-Za-z]*)$/ }
                        }

                        Text {
                            text: "previous version(s) per key"
                            color: "#c4c9d1"
                            font.pixelSize: 13
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Button {
                            id: applyMaxVersions
                            text: "Apply"
                            highlighted: true
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            visible: maxVersionsSpin.value !== root.maxVersions
                            enabled: !root.versioningSaving && root.loggedIn
                            anchors.verticalCenter: parent.verticalCenter
                            onClicked: {
                                const wanted = maxVersionsSpin.value
                                maxVersionsSpin.value = Qt.binding(function () { return root.maxVersions })
                                root.versioningNote = ""
                                root.versioningError = ""
                                root.versioningSaving = true
                                esmClient.setBucketMaxVersions(root.bucketErn, wanted)
                            }
                        }

                        Button {
                            text: "Reset"
                            flat: true
                            Material.theme: Material.Dark
                            visible: applyMaxVersions.visible
                            enabled: !root.versioningSaving
                            anchors.verticalCenter: parent.verticalCenter
                            onClicked: maxVersionsSpin.value = Qt.binding(function () { return root.maxVersions })
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#9aa1ac"
                        font.pixelSize: 12
                        text: (root.maxVersions > 0
                               ? "Each key keeps its " + root.maxVersions + " most recent previous version(s); the oldest beyond that is deleted when the key is next overwritten. "
                               : "Each key keeps every previous version. ")
                              + "Lowering the limit deletes nothing until a key gains its next version."
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#9aa1ac"
                        font.pixelSize: 12
                        text: root.versioning
                              ? "An upload over an existing key keeps the object it replaces as a non-current version, so it can still be read or restored. Re-uploading identical bytes is ignored. Every kept version takes disk space until it is deleted."
                              : "An upload over an existing key replaces the object, and the old bytes are gone. Versions kept while versioning was on stay until they are deleted."
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#e0a458"
                        font.pixelSize: 12
                        visible: root.versioningNote.length > 0
                        text: root.versioningNote
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#ff6b6b"
                        font.pixelSize: 12
                        visible: root.versioningError.length > 0
                        text: root.versioningError
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: priorityCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: priorityCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Text { text: "Notification Priority"; color: "white"; font.pixelSize: 15; font.bold: true }

                    ComboBox {
                        id: priorityCombo
                        width: 220
                        model: root.priorityOptions
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        // Bound to what is stored, so it shows the bucket's actual setting and
                        // snaps back if the server refuses. A value from a newer server that this
                        // list does not have leaves it on "None" - the line below still says what
                        // the bucket is actually set to.
                        currentIndex: Math.max(0, root.priorityOptions.indexOf(root.priority))
                        // Only a user's choice, never the binding above reasserting itself.
                        onActivated: (index) => {
                            // Picking replaced the binding; this puts it back, the same way the
                            // encryption checkbox does - the request is what changes the setting,
                            // and until it is answered the box goes on showing what is stored.
                            currentIndex = Qt.binding(function () {
                                return Math.max(0, root.priorityOptions.indexOf(root.priority))
                            })
                            root.priorityNote = ""
                            root.priorityError = ""
                            esmClient.setBucketPriority(root.bucketErn,
                                                        index <= 0 ? "" : root.priorityOptions[index])
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#9aa1ac"
                        font.pixelSize: 12
                        text: root.priority.length > 0
                              ? "Notifications about objects in this bucket are sent at " + root.priority
                                + " priority. The bucket itself is stored and served no differently - the priority "
                                + "travels with the messages a subscription of this bucket produces, and the queue "
                                + "they are delivered to is where it decides anything. An object that names its own "
                                + "priority keeps it."
                              : "This bucket states no priority, so each notification takes the default of the queue "
                                + "it is delivered to. That is not the same as MEDIUM: nothing here overrides the "
                                + "queue's own setting."
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#e0a458"
                        font.pixelSize: 12
                        visible: root.priorityNote.length > 0
                        text: root.priorityNote
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#ff6b6b"
                        font.pixelSize: 12
                        visible: root.priorityError.length > 0
                        text: root.priorityError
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
                        text: "No tags set for this bucket."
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
                                            onClicked: esmClient.deleteBucketTag(root.bucketErn, modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // What gets archived and when. Archiving moves an object out of the online store; the
            // rules never bring anything back, which is restore-object's job - so a rule that is
            // wrong costs a restore, not a loss.
            Rectangle {
                width: parent.width
                height: lifecycleCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: lifecycleCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: lifecycleHeader.implicitHeight

                        Text {
                            id: lifecycleHeader
                            text: "Lifecycle"
                            color: "white"
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: lifecycleHeader.verticalCenter
                            spacing: 10

                            BusyIndicator {
                                running: root.lifecycleLoading
                                visible: root.lifecycleLoading
                                width: 18; height: 18
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Button {
                                text: "Remove all"
                                flat: true
                                visible: root.lifecycleRules.length > 0
                                Material.theme: Material.Dark
                                Material.accent: "#ff6b6b"
                                enabled: !root.lifecycleLoading
                                onClicked: root.saveLifecycle([])
                            }

                            Button {
                                text: "+ Add Rule"
                                highlighted: true
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: root.lifecycleAllowed && !root.lifecycleLoading
                                onClicked: lifecycleRuleDialog.openForCreate()
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#6b7280"
                        font.pixelSize: 11
                        text: "An object is archived once it has gone unused for the given number of days. Where "
                              + "several rules match a key the longest prefix wins, so a rule for the whole bucket "
                              + "and a stricter one for a folder can sit side by side."
                    }

                    Text {
                        visible: !root.lifecycleAllowed
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "This is one of euclid's own buckets. Its objects are read straight off the disk by the "
                              + "modules that use them, which know nothing of an archive, so it cannot have rules."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    Text {
                        visible: root.lifecycleError.length > 0
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: root.lifecycleError
                        color: "#ff6b6b"
                        font.pixelSize: 12
                    }

                    Text {
                        visible: root.lifecycleAllowed && root.lifecycleRules.length === 0
                                 && root.lifecycleError.length === 0 && !root.lifecycleLoading
                        text: "No rules. Nothing in this bucket is archived."
                        color: "#6b7280"
                        font.pixelSize: 12
                    }

                    Repeater {
                        model: root.lifecycleRules

                        delegate: Rectangle {
                            id: ruleRow
                            required property var modelData

                            width: lifecycleCol.width
                            height: ruleCol.implicitHeight + 20
                            radius: 10
                            color: "#1b1e25"
                            border.color: "#2c313c"
                            border.width: 1
                            opacity: ruleRow.modelData.enabled ? 1 : 0.55

                            Column {
                                id: ruleCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 12
                                spacing: Density.space(3)

                                Row {
                                    spacing: 8
                                    Text {
                                        text: ruleRow.modelData.id
                                        color: "#e5e7eb"
                                        font.pixelSize: 13
                                        font.bold: true
                                    }
                                    Text {
                                        visible: !ruleRow.modelData.enabled
                                        text: "disabled"
                                        color: "#ffb545"
                                        font.pixelSize: 11
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }

                                Text {
                                    text: (String(ruleRow.modelData.prefix).length > 0
                                           ? "Keys under \"" + ruleRow.modelData.prefix + "\""
                                           : "Every key in the bucket")
                                          + "  ·  archive after " + ruleRow.modelData.archiveAfterDays + " day(s) unused"
                                          + "  ·  a restored object stays online " + ruleRow.modelData.restoreDays + " day(s)"
                                    color: "#9aa1ac"
                                    font.pixelSize: 11
                                    width: ruleCol.width - 200
                                    elide: Text.ElideRight
                                }
                            }

                            Row {
                                anchors.right: parent.right
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Button {
                                    text: ruleRow.modelData.enabled ? "Disable" : "Enable"
                                    flat: true
                                    Material.theme: Material.Dark
                                    enabled: !root.lifecycleLoading
                                    onClicked: root.toggleLifecycleRule(ruleRow.modelData.id, !ruleRow.modelData.enabled)
                                }
                                Button {
                                    text: "Edit…"
                                    flat: true
                                    Material.theme: Material.Dark
                                    Material.accent: "#4f8cff"
                                    enabled: !root.lifecycleLoading
                                    onClicked: lifecycleRuleDialog.openForEdit(ruleRow.modelData)
                                }
                                Button {
                                    text: "Remove"
                                    flat: true
                                    Material.theme: Material.Dark
                                    Material.accent: "#ff6b6b"
                                    enabled: !root.lifecycleLoading
                                    onClicked: root.removeLifecycleRule(ruleRow.modelData.id)
                                }
                            }
                        }
                    }

                    Text {
                        visible: root.lifecycleNote.length > 0
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: root.lifecycleNote
                        color: "#4cd97b"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    // One dialog for adding and for editing: the rule is replaced by id either way, so the only
    // difference is whether the id can still be typed.
    Dialog {
        id: lifecycleRuleDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool editing: false
        property bool saving: false
        property string errorText: ""

        // The bounds the server holds rules to, checked here so a number is refused while it is
        // being typed rather than after a round trip.
        readonly property int maxDays: 36500
        readonly property int archiveDays: parseInt(archiveField.text.trim(), 10)
        readonly property int restoreDays: parseInt(restoreField.text.trim(), 10)

        readonly property string problem: {
            if (idField.text.trim().length === 0) return "A rule needs an id."
            if (!lifecycleRuleDialog.editing
                && root.lifecycleRules.some(rule => rule.id === idField.text.trim()))
                return "This bucket already has a rule called \"" + idField.text.trim() + "\"."
            if (isNaN(lifecycleRuleDialog.archiveDays) || lifecycleRuleDialog.archiveDays < 1
                || lifecycleRuleDialog.archiveDays > lifecycleRuleDialog.maxDays)
                return "Archive after: a whole number of days from 1 to " + lifecycleRuleDialog.maxDays + "."
            if (isNaN(lifecycleRuleDialog.restoreDays) || lifecycleRuleDialog.restoreDays < 1
                || lifecycleRuleDialog.restoreDays > lifecycleRuleDialog.maxDays)
                return "Restored for: a whole number of days from 1 to " + lifecycleRuleDialog.maxDays + "."
            return ""
        }

        function openForCreate() {
            lifecycleRuleDialog.editing = false
            lifecycleRuleDialog.saving = false
            lifecycleRuleDialog.errorText = ""
            idField.text = ""
            prefixField.text = ""
            archiveField.text = "90"
            restoreField.text = "7"
            enabledSwitch.checked = true
            lifecycleRuleDialog.open()
            idField.forceActiveFocus()
        }

        function openForEdit(rule) {
            lifecycleRuleDialog.editing = true
            lifecycleRuleDialog.saving = false
            lifecycleRuleDialog.errorText = ""
            idField.text = rule.id
            prefixField.text = rule.prefix
            archiveField.text = String(rule.archiveAfterDays)
            restoreField.text = String(rule.restoreDays)
            enabledSwitch.checked = rule.enabled !== false
            lifecycleRuleDialog.open()
        }

        function submit() {
            if (lifecycleRuleDialog.problem.length > 0 || lifecycleRuleDialog.saving)
                return
            lifecycleRuleDialog.saving = true
            lifecycleRuleDialog.errorText = ""
            root.applyLifecycleRule({
                id: idField.text.trim(),
                prefix: prefixField.text.trim(),
                archiveAfterDays: lifecycleRuleDialog.archiveDays,
                restoreDays: lifecycleRuleDialog.restoreDays,
                enabled: enabledSwitch.checked
            })
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: lifecycleRuleDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text {
                    text: lifecycleRuleDialog.editing ? "Edit Lifecycle Rule" : "New Lifecycle Rule"
                    color: "white"
                    font.pixelSize: 18
                    font.bold: true
                }
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: "On " + root.bucketName + ". Saving writes the whole set of rules back, which is how the "
                          + "server stores them."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Rule id"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: idField
                    width: parent.width
                    placeholderText: "e.g. archive-old-previews"
                    // The id is what the rule is managed under, so it cannot move once it exists -
                    // editing one under a new name would write a second rule beside it.
                    enabled: !lifecycleRuleDialog.editing
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Key prefix"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: prefixField
                    width: parent.width
                    placeholderText: "empty for the whole bucket, e.g. previews/"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                }
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: "Where several rules match a key, the one with the longest prefix wins."
                    color: "#6b7280"
                    font.pixelSize: 11
                }
            }

            Row {
                width: parent.width
                spacing: 16

                Column {
                    width: (parent.width - 16) / 2
                    spacing: Density.space(6)
                    Text { text: "Archive after (days unused)"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: archiveField
                        width: parent.width
                        placeholderText: "90"
                        inputMethodHints: Qt.ImhDigitsOnly
                        validator: IntValidator { bottom: 1; top: lifecycleRuleDialog.maxDays }
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                }

                Column {
                    width: (parent.width - 16) / 2
                    spacing: Density.space(6)
                    Text { text: "Restored stays online (days)"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: restoreField
                        width: parent.width
                        placeholderText: "7"
                        inputMethodHints: Qt.ImhDigitsOnly
                        validator: IntValidator { bottom: 1; top: lifecycleRuleDialog.maxDays }
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                    }
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "A restored object that goes unused for that long is archived again; one that is used "
                      + "counts from its last use, like any other."
                color: "#6b7280"
                font.pixelSize: 11
            }

            Row {
                spacing: 8
                ToggleSwitch {
                    id: enabledSwitch
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: enabledSwitch.checked ? "In force" : "Kept, but not applied"
                    color: enabledSwitch.checked ? "#4cd97b" : "#9aa1ac"
                    font.pixelSize: 12
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                visible: lifecycleRuleDialog.errorText.length > 0
                text: lifecycleRuleDialog.errorText
                color: "#ff6b6b"
                font.pixelSize: 12
            }

            Item {
                width: parent.width
                height: 40

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 190
                    wrapMode: Text.WordWrap
                    text: lifecycleRuleDialog.problem
                    color: "#ffb545"
                    font.pixelSize: 11
                    visible: lifecycleRuleDialog.problem.length > 0
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Button {
                        text: "Cancel"
                        flat: true
                        Material.theme: Material.Dark
                        enabled: !lifecycleRuleDialog.saving
                        onClicked: lifecycleRuleDialog.close()
                    }
                    Button {
                        text: lifecycleRuleDialog.saving ? "Saving…" : (lifecycleRuleDialog.editing ? "Save" : "Add")
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !lifecycleRuleDialog.saving && lifecycleRuleDialog.problem.length === 0
                        onClicked: lifecycleRuleDialog.submit()
                    }
                }
            }
        }
    }

    Dialog {
        id: purgeDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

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
                    text: root.bucketName + "  ·  " + root.objects + " objects"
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
                text: "⚠  Every object in this bucket is deleted, and there is no undo. Objects are removed one at "
                      + "a time, so " + root.objects + " of them take a while."
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#6b7280"
                font.pixelSize: 11
                text: "Deleting in the background hands the work to the server and answers straight away: the bucket "
                      + "is not empty when this dialog closes, and the counts above fall over the following "
                      + "refreshes. Waiting for it keeps this window on the request until every object is gone, "
                      + "which for a bucket this size can outlast the request's own timeout."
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
                            + root.objects + " objects that is " + root.objects + " deliveries, and they are not "
                            + "free at either end."
                          : "\u26a0  The objects are removed in silence. Right for test data; wrong wherever something "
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

                    Button {
                        text: "Wait for it"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        onClicked: {
                            esmClient.purgeBucket(root.bucketErn, false, notifyCheck.checked)
                            purgeDialog.close()
                        }
                    }
                    Button {
                        text: "Delete in background"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: {
                            esmClient.purgeBucket(root.bucketErn, true, notifyCheck.checked)
                            purgeDialog.close()
                        }
                    }
                }
            }
        }
    }

    Dialog {
        id: encryptionDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // Which way the checkbox was asking to go, captured when it was clicked rather than read
        // back from the bucket, so the dialog says the same thing for as long as it is open.
        property bool enabling: true
        property bool saving: false
        property string errorText: ""

        function openFor(enable) {
            encryptionDialog.enabling = enable
            encryptionDialog.open()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            encryptionDialog.errorText = ""
            encryptionDialog.saving = false
            keyIdField.text = ""
        }

        contentItem: Column {
            width: encryptionDialog.availableWidth
            spacing: Density.space(20)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text {
                    text: encryptionDialog.enabling ? "Enable Encryption at Rest" : "Disable Encryption at Rest"
                    color: "white"
                    font.pixelSize: 18
                    font.bold: true
                }
                Text {
                    text: "Bucket " + root.bucketName
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                    width: parent.width
                }
            }

            // The consequences, and they are the same in both directions: this decides what happens
            // to the *next* object written, the ones already stored are never touched, and the key
            // outlives the setting.
            Column {
                width: parent.width
                spacing: Density.space(10)

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#e0a458"
                    font.pixelSize: 12
                    text: encryptionDialog.enabling
                          ? (root.objects > 0
                             ? "⚠  This applies to new uploads and puts only. The " + root.objects
                               + " object(s) already in this bucket are left exactly as they were stored - still unencrypted on disk. Copy or re-upload them if they have to be encrypted too."
                             : "⚠  This applies to new uploads and puts only. Objects already in the bucket are never re-encrypted; it holds none right now.")
                          : "⚠  This applies to new uploads and puts only. Objects already stored encrypted are NOT decrypted and NOT rewritten - each one still names its key and is still read back through it, so downloads keep working."
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#e0a458"
                    font.pixelSize: 12
                    text: encryptionDialog.enabling
                          ? "⚠  The bucket's EKM key is what its objects depend on. Deleting that key with \"ekm delete-key\" is what makes every object encrypted under it unrecoverable - there is no other copy."
                          : "⚠  The bucket's EKM key is left untouched: not revoked, not scheduled for deletion. Retire it only once nothing in this bucket is stored encrypted any more."
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    visible: encryptionDialog.enabling && root.encrypted
                    text: "This bucket is already encrypting. Naming another key rotates it: new objects go under the new key, existing ones keep the key they name."
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                visible: encryptionDialog.enabling

                Text { text: "EKM key (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: keyIdField
                    width: parent.width
                    placeholderText: "Key ID or ERN - leave empty to create a new key"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (confirmEncryptionButton.enabled) confirmEncryptionButton.clicked()
                }
                Text {
                    text: "Without a key, a fresh AES-256 key is created for this bucket and shows up in EKM like any other."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Text {
                text: encryptionDialog.errorText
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
                    onClicked: encryptionDialog.close()
                }

                BusyIndicator {
                    running: encryptionDialog.saving
                    visible: encryptionDialog.saving
                    width: 22
                    height: 22
                    anchors.right: confirmEncryptionButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: confirmEncryptionButton
                    text: encryptionDialog.enabling ? "Enable Encryption" : "Disable Encryption"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: encryptionDialog.enabling ? "#4f8cff" : "#ff6b6b"
                    enabled: !encryptionDialog.saving
                    onClicked: {
                        encryptionDialog.errorText = ""
                        encryptionDialog.saving = true
                        if (encryptionDialog.enabling)
                            esmClient.enableBucketEncryption(root.bucketErn, keyIdField.text.trim())
                        else
                            esmClient.disableBucketEncryption(root.bucketErn)
                    }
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
                    text: "Set a key/value tag on this bucket."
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
                        esmClient.addBucketTag(root.bucketErn, tagKeyField.text.trim(), tagValueField.text)
                    }
                }
            }
        }
    }
}
