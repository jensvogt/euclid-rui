import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs
import "../components"

// EAP applications: artifacts out of an ESM bucket that euclid-mgr runs as processes. Every row
// shows what is running (`state`, `instances`) next to what was asked for (`desiredState`) - start
// and stop only write the latter, and the reconciler is what makes them agree.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""

    property string prefix: ""

    // How the server matches `prefix` - the table's match type, sent with every query.

    property string matchType: "prefix"
    property var applications: []

    // ── Paging ───────────────────────────────────────────────────────────────
    // Done here rather than by the server: "list-applications" answers with every application in
    // the namespace at once - it takes a prefix and nothing else - so the page is cut from a list
    // that has already arrived. That is the whole of it: no request is made to turn a page, and
    // the figures below describe the list, not a query.
    //
    // If an installation ever holds enough applications for the response itself to be the problem,
    // the fix is pageSize/pageIndex on the action, and this becomes a re-query like every other
    // table here.
    property int pageIndex: 0
    property int pageSize: 10

    // Sorted here for the same reason it is paged here: the whole list is in hand. Numbers compare
    // as numbers and text without regard to case; ties fall back to the application ID, so equal
    // rows keep a stable order from one refresh to the next.
    property string sortKey: "applicationId"
    property bool sortAscending: true

    // Services and jobs apart, one tab each. A JOB runs to completion and nothing restarts it; a
    // service - PROCESS, or a type this build has no word for, which runs as one - is held at its
    // instance count. Read differently, so listed apart: a finished job is not a stopped service.
    // Kept across visits, so coming back from a job's page lands on the jobs again.
    property string typeTab: "services"
    readonly property var services: root.applications.filter(a => a.type !== "JOB")
    readonly property var jobs: root.applications.filter(a => a.type === "JOB")
    readonly property var tabApplications: root.typeTab === "jobs" ? root.jobs : root.services

    readonly property var sortedApplications: {
        const key = root.sortKey
        const dir = root.sortAscending ? 1 : -1
        return root.tabApplications.slice().sort(function (a, b) {
            const av = a[key], bv = b[key]
            let c = 0
            if (typeof av === "number" && typeof bv === "number") c = av - bv
            else c = String(av === undefined || av === null ? "" : av).localeCompare(
                         String(bv === undefined || bv === null ? "" : bv), undefined, { sensitivity: "base", numeric: true })
            if (c === 0 && key !== "applicationId")
                c = String(a.applicationId).localeCompare(String(b.applicationId))
            return c * dir
        })
    }

    readonly property int pageCount: Math.max(1, Math.ceil(root.tabApplications.length / root.pageSize))
    // Clamped rather than left where it was: filtering or a refresh can shorten the list under a
    // page that is now past its end, and that would read as "no applications" rather than as a
    // page that is no longer there.
    readonly property int clampedPageIndex: Math.min(Math.max(0, root.pageIndex), root.pageCount - 1)
    readonly property var pagedApplications: root.sortedApplications.slice(
        root.clampedPageIndex * root.pageSize,
        root.clampedPageIndex * root.pageSize + root.pageSize)
    property int totalCount: 0
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    // What applying an application's declaration did, kept next to the table because none of it is
    // visible in the rows: the queues and topics a declaration creates or deletes are EQS's and
    // ENS's, and the access it grants is a role on the application's principal.
    property string actionNote: ""
    property string actionWarning: ""

    // Shared by the State and Desired columns, which is why STOPPED is not red: asked for, it is
    // an ordinary thing to want. CRASHED is the one that has to stand out - it only ever arrives in
    // the State column, and it is the reason that column is worth scanning.
    function stateColor(state) {
        if (state === "RUNNING") return "#4cd97b"
        if (state === "CRASHED") return "#ff6b6b"
        // Killed by the kernel for using more memory than its limit allows. Red like CRASHED, but
        // a different fault: restarting will not fix it, a higher memory limit will.
        if (state === "OOM_KILLED") return "#ff6b6b"
        if (state === "STARTING" || state === "STOPPING") return "#ffb545"
        if (state === "STOPPED") return "#ffb545"
        return "#9aa1ac"
    }

    // The table's columns for the tab on screen - see allColumns. No Type column: the tab is the
    // type. A job has no Desired column - it is started by its schedule or by hand and finishes,
    // so "asked to be RUNNING" says little - and gets Next start instead, which is what a job's row
    // is read for.
    readonly property var columns: root.allColumns.filter(function (column) {
        if (column.jobsOnly) return root.typeTab === "jobs"
        if (column.key === "desiredState") return root.typeTab !== "jobs"
        return true
    })

    readonly property var allColumns: [
        {
            title: "Application ID",
            key: "applicationId",
            fill: true,
            tooltip: "What the application is defined as. Unique within its namespace only, which "
                     + "is why anything outside EAP uses the runtime name instead."
        },
        {
            // What the manager runs each of these as, and the name to look for anywhere outside
            // EAP: the module row in the EMM list, the data directory, the socket, the log channel
            // and the technical principal are all called this. An applicationId is unique only
            // within a namespace and none of those are, so EAP issues this once - the id plus a
            // random suffix - and holds it for the application's life.
            title: "Runtime name",
            key: "runtimeName",
            tooltip: "What the manager runs this as, and the name to look for anywhere outside "
                     + "EAP: the EMM module row, the data directory, the socket, the log channel "
                     + "and the technical principal are all called this. Dimmed when it is just "
                     + "the application ID - an application deployed before runtime names existed.",
            // Dimmed where it adds nothing: an application deployed before runtime names existed
            // runs under its bare id, and this column simply repeats the first one for it.
            colorFor: function (v, row) {
                return row && String(v) === String(row.applicationId) ? "#6b7280" : "#c4c9d1"
            }
        },
        {
            title: "Runtime",
            key: "runtime",
            tooltip: "What the artifact is handed to. JAVA is whichever java the host calls java; "
                     + "JAVA21 and JAVA25 ask for that version specifically."
        },
        {
            title: "Version",
            key: "version",
            tooltip: "The deployed build's version. EAP refuses a redeploy unless this moves on "
                     + "and the artifact's checksum with it."
        },
        {
            title: "State",
            key: "state",
            tooltip: "What the pool is actually doing. A crash reads as its own state rather than "
                     + "as STOPPED, which would look like somebody stopped it on purpose.",
            colorFor: function (v) { return root.stateColor(v) }
        },
        {
            title: "Desired",
            key: "desiredState",
            tooltip: "What the application has been asked to do. Start and stop write only this; "
                     + "the reconciler is what makes \"State\" catch up. The two disagreeing is the "
                     + "manager saying it could not get there.",
            colorFor: function (v) { return root.stateColor(v) }
        },
        {
            // When the scheduler next starts the job: the server's own reading of its cron
            // expression, in the zone chosen in the settings here. A job without a schedule runs only when started.
            title: "Next start",
            key: "nextRunAt",
            jobsOnly: true,
            tooltip: "When the job's schedule next starts it, in the time zone set in the settings. The schedule itself is "
                     + "evaluated in UTC. \"On demand\" is a job with no schedule: it runs only when "
                     + "somebody starts it.",
            formatter: function (v) { return v && String(v).length > 0 ? DateFormat.format(v) : "On demand" },
            colorFor: function (v) { return v && String(v).length > 0 ? "#c4c9d1" : "#6b7280" }
        },
        // Running against the ceiling the pool may grow to, which is the pair that says whether
        // there is headroom left. The floor is on the details page: it matters when scaling, not
        // when reading down a list.
        {
            title: "Instances",
            key: "instances",
            tooltip: "Instances running, against the ceiling the pool may grow to - the pair that "
                     + "says whether there is headroom left. The floor is on the details page.",
            formatter: function (v, row) {
                return row ? Number(v) + " / " + Number(row.maxInstances) : String(v)
            }
        },
        {
            // Per instance: memory ceiling and CPU quota, enforced by the worker as the instance's
            // cgroup. Dimmed when there is none - which is allowed, but is also an application that
            // could take the whole host and that admission does not account for.
            title: "Limits",
            key: "memoryLimitMb",
            tooltip: "Per instance: the memory ceiling and CPU quota the worker enforces as the "
                     + "instance's cgroup. A dash is allowed, but it is also an application that "
                     + "could take the whole host and that admission does not account for.",
            formatter: function (v, row) { return row ? ResourceLimits.summary(row.memoryLimitMb, row.cpuLimit) : "—" },
            colorFor: function (v, row) {
                return row && (Number(row.memoryLimitMb) > 0 || Number(row.cpuLimit) > 0) ? "#c4c9d1" : "#6b7280"
            }
        },
        {
            title: "Created",
            key: "created",
            tooltip: "When the application was first deployed.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        // Moves on every change EAP stamps - a redeploy, a scaling change, a start or a stop - so
        // it is the column that says when an application was last touched, which "Created" cannot.
        {
            title: "Modified",
            key: "modified",
            tooltip: "When the application was last touched - a redeploy, a scaling change, a "
                     + "start or a stop all move it.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        { title: "Ern", key: "ern", hidden: true }
    ]

    signal back()
    signal openApplicationDetails(string applicationId, var details)

    // Applications are always deployed out of euclid's own "apps" bucket, which is internal: it is
    // plumbing, not storage anybody put there, and it is hidden from an ordinary bucket listing.
    // So the dialog neither asks for it nor names it - it deploys there and says nothing.
    readonly property string applicationsBucket: "apps"

    // EAP names the bucket by *name* when creating an application, but an upload needs its ERN.
    // Only ever set from a listing that actually carries the bucket - other pages list buckets
    // through the same signal, and an ordinary listing leaves the internal ones out, which must
    // not read as "the bucket is gone".
    property string applicationsBucketErn: ""

    Connections {
        target: esmClient
        function onBucketsLoaded(list, total) {
            const apps = list.find(b => b.name === root.applicationsBucket)
            if (apps)
                root.applicationsBucketErn = apps.ern
        }
        // The artifact is uploaded first and the application created (or redeployed) once it is
        // actually in the bucket - EAP refuses an artifact it cannot find, so the order matters.
        // Both dialogs upload through the same client and the same signals, so each handler routes
        // by whichever one is waiting; only one can be open at a time.
        function onObjectUploaded(bucketErn, key) {
            if (createApplicationDialog.uploading) {
                createApplicationDialog.uploading = false
                createApplicationDialog.pendingFile = ""
                // The declaration goes in before the application is created, since that is what
                // reads it - so the create waits for a second upload when one was picked.
                if (createApplicationDialog.hasDeclaration)
                    createApplicationDialog.uploadDeclaration()
                else
                    createApplicationDialog.submit()
            } else if (redeployDialog.uploading) {
                redeployDialog.uploading = false
                redeployDialog.submit()
            }
        }
        // The declaration is put through put-object as text rather than uploaded from disk - it is
        // the merged document, which exists only here - so it answers through these two instead.
        // They carry the bucket and key, so this only reacts to its own object.
        function onObjectContentSaved(bucketErn, key, object) {
            // Storing the document is only half of it: put-object wrote a file into the bucket and
            // nothing has read it yet, so the apply is what makes it mean anything.
            if (deployInfrastructureDialog.uploading && key === deployInfrastructureDialog.declarationKey) {
                deployInfrastructureDialog.uploading = false
                deployInfrastructureDialog.applying = true
                eapClient.applyInfrastructure(deployInfrastructureDialog.applicationId)
                return
            }
            if (!createApplicationDialog.uploadingDeclaration || key !== createApplicationDialog.declarationKey) return
            createApplicationDialog.uploadingDeclaration = false
            createApplicationDialog.submit()
        }
        function onObjectContentSaveFailed(bucketErn, key, message) {
            // Nothing was applied because nothing was stored, and the application is exactly as it
            // was - so this is a retry, with the files still picked.
            if (deployInfrastructureDialog.uploading && key === deployInfrastructureDialog.declarationKey) {
                deployInfrastructureDialog.uploading = false
                deployInfrastructureDialog.errorText = "The declaration was not uploaded, so nothing was applied: " + message
                return
            }
            if (!createApplicationDialog.uploadingDeclaration || key !== createApplicationDialog.declarationKey) return
            createApplicationDialog.uploadingDeclaration = false
            createApplicationDialog.creating = false
            // Stopped here rather than created without it: an application whose declaration never
            // arrived comes up owning none of the queues it asked for, and the way that reads
            // afterwards is "the declaration did nothing". An artifact that was uploaded is in the
            // bucket already, so pressing Create again only retries this half.
            createApplicationDialog.errorText = "The declaration was not uploaded, so the application was "
                    + "not created: " + message
        }
        function onObjectUploadFailed(message) {
            if (createApplicationDialog.uploading) {
                createApplicationDialog.uploading = false
                createApplicationDialog.creating = false
                createApplicationDialog.errorText = message
            } else if (redeployDialog.uploading) {
                redeployDialog.uploading = false
                redeployDialog.deploying = false
                // Nothing was stamped, so the application is still running what it was running.
                redeployDialog.errorText = "The build was not uploaded, so the application is unchanged: " + message
            }
        }
        function onUploadProgress(bucketErn, key, bytesSent, bytesTotal) {
            // Not for the declaration: it is a few kilobytes of JSON, and a progress line for it
            // would only flash.
            if (createApplicationDialog.uploading) {
                createApplicationDialog.bytesSent = bytesSent
                createApplicationDialog.bytesTotal = bytesTotal
            } else if (redeployDialog.uploading) {
                redeployDialog.bytesSent = bytesSent
                redeployDialog.bytesTotal = bytesTotal
            }
        }
    }

    // A declaration is usually several files: one naming what the application owns, another what it
    // reaches. They are merged by section and kind before being uploaded.
    //
    // Each pick is added to the selection rather than replacing it, which is what makes picking
    // several possible at all: this build falls back to Qt's own file dialog, which selects one
    // file however "OpenFiles" is set - the mode is still asked for, so a platform dialog that can
    // do better hands over everything at once and the same code takes it.
    FileDialog {
        id: declarationFileDialog
        title: "Add a declaration file"
        fileMode: FileDialog.OpenFiles
        nameFilters: ["Declaration files (*.json)", "All files (*)"]
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            createApplicationDialog.addDeclarationSources(selectedFiles.length > 0 ? selectedFiles : [selectedFile])
        }
    }

    // The other way in, and the one the CLI takes: a folder, read as every *.json in it. It
    // replaces the selection rather than adding to it - a folder is a complete statement about
    // which files belong together, and a leftover file beside it would not be part of it.
    FolderDialog {
        id: declarationFolderDialog
        title: "Select the application's declaration folder"
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = selectedFolder
            createApplicationDialog.setDeclarationSources([selectedFolder])
        }
    }

    FileDialog {
        id: artifactFileDialog
        title: "Select the application artifact"
        // Opens where the last file dialog was left, and records where this one ends up - see
        // AppSettings::lastFileDialogFolder. The binding is what a freshly created dialog starts
        // from; navigating inside it replaces the value, which onAccepted then stores.
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            createApplicationDialog.pendingFile = selectedFile
            // The key defaults to the file's own name, which is what an operator would type anyway.
            const path = selectedFile.toString()
            artifactField.text = path.substring(path.lastIndexOf("/") + 1)
        }
    }

    function refresh() {
        if (!root.loggedIn) {
            error = "Sign in to view applications."
            return
        }
        loading = true
        error = ""
        // "list-applications" has no paging server-side, so there is nothing to page through here.
        eapClient.fetchApplications(root.prefix, root.matchType)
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
        target: eapClient
        function onApplicationsLoaded(list, total) {
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            root.applications = list
            root.totalCount = total
            root.lastUpdatedText = DateFormat.now()
        }
        function onApplicationsFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }
        function onApplicationsReload() {
            if (root.visible) root.refresh()
        }
        function onApplicationCreated(applicationId) {
            createApplicationDialog.creating = false
            root.actionNote = ""
            root.actionWarning = ""
            createApplicationDialog.close()
        }
        function onApplicationCreateFailed(message) {
            createApplicationDialog.creating = false
            createApplicationDialog.errorText = message
        }
        // Creating an application applies whatever declaration is beside its artifact, so this
        // arrives with the create rather than on its own. Reported next to the table because the
        // dialog is closing by then and none of it shows up in the row: a declaration creates
        // queues and topics, which belong to EQS and ENS, and grants that live on the principal.
        function onInfrastructureApplied(applicationId, declared, created, deleted, granted, revoked) {
            // The deploy dialog is held open until the server answers, so the report that closes it
            // is this one. The note below is then written the same way it is for a create.
            const fromDeployDialog = deployInfrastructureDialog.applying
            if (fromDeployDialog) {
                deployInfrastructureDialog.applying = false
                deployInfrastructureDialog.close()
            }
            // An apply started from the details page answers here too, and its report belongs
            // there - this note is for the one this page's dialogs caused.
            if (!root.visible) return
            if (!declared) {
                // Nothing to say for a create: most applications have no declaration at all. After
                // a deploy it is worth reading - the document was just uploaded, so EAP finding
                // none means it went somewhere this application does not read.
                if (fromDeployDialog) {
                    root.actionNote = ""
                    root.actionWarning = "EAP found no declaration for '" + applicationId + "' to apply."
                }
                return
            }
            const parts = []
            if (created.length > 0) parts.push("created " + created.length)
            if (deleted.length > 0) parts.push("deleted " + deleted.length)
            if (granted.length > 0) parts.push("granted access to " + granted.length)
            if (revoked.length > 0) parts.push("revoked access to " + revoked.length)
            root.actionWarning = ""
            root.actionNote = parts.length > 0
                    ? "Declaration for '" + applicationId + "' applied: " + parts.join(", ") + " resource(s)."
                    : "Declaration for '" + applicationId + "' applied; everything it asks for was already there."
        }
        // Not an error the create failed on: EAP applies the declaration as a side effect of
        // deploying and will not stop a release over a JSON typo, so the application exists and
        // owns nothing. Said plainly, because the alternative is finding out from the first thing
        // that cannot reach its queue.
        // EAP accepted the merged folder, so it is stored - and the apply follows the upload.
        function onInfrastructurePlanned(applicationId, plan) {
            if (!deployInfrastructureDialog.planning || applicationId !== deployInfrastructureDialog.applicationId) return
            deployInfrastructureDialog.planning = false
            deployInfrastructureDialog.uploading = true
            esmClient.saveObjectContent(deployInfrastructureDialog.bucketErn,
                                        deployInfrastructureDialog.declarationKey, deployInfrastructureDialog.checkedDocument)
        }
        // EAP's reason, in its words, while the files are still picked: nothing was stored.
        function onInfrastructurePlanFailed(message) {
            if (!deployInfrastructureDialog.planning) return
            deployInfrastructureDialog.planning = false
            deployInfrastructureDialog.errorText = message
        }
        function onInfrastructureApplyFailed(message) {
            // Into the dialog while it is up: the files this is about are still on screen there, and
            // a "uses" entry naming something that does not exist is fixed by picking different
            // ones and sending them again. Nothing was applied, so the application is unchanged.
            if (deployInfrastructureDialog.applying) {
                deployInfrastructureDialog.applying = false
                deployInfrastructureDialog.errorText = message
                return
            }
            if (!root.visible) return
            root.actionNote = ""
            root.actionWarning = "The application was created, but its declaration was not applied, so it owns "
                    + "nothing it declared and has none of the access it asked for: " + message
        }
        function onApplicationStateFailed(message) {
            root.error = message
        }
        // Next to the table rather than in the row: nothing in the row moves yet, because what a
        // restart writes is a stamp the manager has not read at the point this arrives.
        function onApplicationRestarted(applicationId, instances) {
            root.actionWarning = ""
            root.actionNote = instances > 0
                    ? "Restarting '" + applicationId + "': " + instances + " instance(s) go down and come back on the "
                      + "manager's next pass."
                    // Asked for while nothing was up, which is the ordinary way out of a crash loop:
                    // the stamp is what the manager reads, and it starts the pool from there.
                    : "Restart requested for '" + applicationId + "'; it had no running instance, so the manager "
                      + "starts it on its next pass."
        }
        function onApplicationRestartFailed(message) {
            root.actionNote = ""
            root.error = message
        }
        function onApplicationScaled(applicationId, minInstances, maxInstances) {
            if (applicationId !== scaleDialog.applicationId) return
            scaleDialog.scaling = false
            scaleDialog.close()
        }
        function onApplicationScaleFailed(message) {
            scaleDialog.scaling = false
            // In the dialog while it is up, since that is where the numbers it is about are. The
            // page's own error line is for a refusal that arrives after it was closed - which is
            // not the way this one is used, but is the way the page reports everything else.
            if (scaleDialog.opened) scaleDialog.errorText = message
            else root.error = message
        }
        function onApplicationRedeployed(applicationId, artifact, version) {
            redeployDialog.deploying = false
            redeployDialog.close()
        }
        function onApplicationRedeployFailed(message) {
            redeployDialog.deploying = false
            // The build is in the bucket at this point but the definition was not stamped, so say
            // so - the application is still running the old one, and retrying is safe.
            redeployDialog.errorText = message
        }
    }

    FileDialog {
        id: redeployFileDialog
        title: "Select the new build"
        // Opens where the last file dialog was left, and records where this one ends up - see
        // AppSettings::lastFileDialogFolder. The binding is what a freshly created dialog starts
        // from; navigating inside it replaces the value, which onAccepted then stores.
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            redeployDialog.takeFile(selectedFile)
        }
    }

    // "eap redeploy-application" as a dialog: upload the new build into the application's own
    // bucket under the key it already uses, then stamp the definition with the new version - which
    // is what the manager reads as a new revision and restarts the pool onto.
    Dialog {
        id: redeployDialog
        modal: true
        anchors.centerIn: parent
        width: 460
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // The row the menu was opened on; it already carries everything needed, so no definition
        // has to be re-read to fill this in.
        property var application: null
        property url pendingFile: ""
        property string fileName: ""
        property bool uploading: false
        property bool deploying: false
        property real bytesSent: 0
        property real bytesTotal: 0
        property string errorText: ""

        readonly property string applicationId: application ? application.applicationId : ""
        readonly property string bucketErn: application ? application.bucketErn : ""
        // An application defined before versions existed carries no version at all, which is a
        // normal state and not an empty string to be printed back as "undefined".
        readonly property string deployedVersion: application && application.version ? String(application.version) : ""
        readonly property string deployedArtifact: application && application.artifactKey ? String(application.artifactKey) : ""

        // Same rule the server and the CLI use: the first x.y.z anywhere in the name.
        function versionFromName(name) {
            const match = /(\d+)\.(\d+)\.(\d+)/.exec(name)
            return match ? match[0] : ""
        }

        function openFor(row) {
            redeployDialog.application = row
            // Off every time: forcing is a decision about one deployment, not a setting the dialog
            // remembers on somebody's behalf.
            redeployForce.checked = false
            redeployDialog.errorText = ""
            redeployDialog.open()
        }

        function takeFile(fileUrl) {
            redeployDialog.pendingFile = fileUrl
            const path = fileUrl.toString()
            redeployDialog.fileName = path.substring(path.lastIndexOf("/") + 1)
            // What this build calls itself, read out of its own file name ("orders-1.4.0.jar" is
            // 1.4.0), else out of the key it is being uploaded under - the same two places and the
            // same order the CLI looks in, since a build staged as "orders" and deployed as
            // "orders-1.4.0.jar" carries its version in the key alone. Left editable, and left
            // empty for a native build that carries one in neither: that one is typed.
            let derived = redeployDialog.versionFromName(redeployDialog.fileName)
            if (derived.length === 0) derived = redeployDialog.versionFromName(redeployArtifactField.text.trim())
            if (derived.length > 0) redeployVersionField.text = derived
        }

        // Everything after the build is in the bucket.
        function submit() {
            eapClient.redeployApplication(redeployDialog.applicationId,
                                          redeployArtifactField.text.trim(),
                                          redeployVersionField.text.trim(),
                                          redeployForce.checked)
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        onOpened: {
            redeployDialog.pendingFile = ""
            redeployDialog.fileName = ""
            redeployDialog.uploading = false
            redeployDialog.deploying = false
            redeployDialog.bytesSent = 0
            redeployDialog.bytesTotal = 0
            redeployDialog.errorText = ""
            // The key the application already uses: a redeploy under the same name is the common
            // case, and deploying under another one repoints the application at it.
            redeployArtifactField.text = redeployDialog.deployedArtifact
            redeployVersionField.text = ""
        }

        contentItem: Column {
            width: redeployDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Redeploy Application"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: redeployDialog.applicationId
                          + (redeployDialog.deployedVersion.length > 0
                             ? "  ·  running " + redeployDialog.deployedVersion : "  ·  no version deployed yet")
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
                text: "⚠  The running instances are restarted onto this build within a few seconds - an artifact is "
                      + "decided when a process starts. A stopped application stays stopped and comes up on the new build."
            }

            Column {
                id: buildColumn
                width: parent.width
                spacing: Density.space(6)
                Text { text: "New build"; color: "#9aa1ac"; font.pixelSize: 12 }

                Row {
                    width: parent.width
                    spacing: 8

                    TextField {
                        width: buildColumn.width - chooseBuildButton.width - 8
                        text: redeployDialog.fileName
                        placeholderText: "the jar, script or executable to deploy"
                        readOnly: true
                        Material.accent: "#4f8cff"
                    }
                    Button {
                        id: chooseBuildButton
                        text: "Choose…"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !redeployDialog.deploying
                        onClicked: redeployFileDialog.open()
                    }
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Artifact key"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: redeployArtifactField
                    width: parent.width
                    placeholderText: "object key within the application's bucket"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: redeployVersionField.forceActiveFocus()
                }
                Text {
                    text: "Uploaded into the application's own bucket under this key. Change it to deploy under a "
                          + "versioned name; the application is repointed at it."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Version"; color: "#9aa1ac"; font.pixelSize: 12 }
                TextField {
                    id: redeployVersionField
                    width: parent.width
                    placeholderText: "e.g. 1.4.0"
                    Material.accent: "#4f8cff"
                    selectByMouse: true
                    Keys.onReturnPressed: if (redeployButton.enabled) redeployButton.clicked()
                }
                Text {
                    // The same version can be deployed again - a rebuilt snapshot keeps its number.
                    // What EAP refuses is a build that is byte for byte the one already running,
                    // and only the server can see that, after the upload.
                    text: "Read out of the build's file name, or the artifact key, where either has one; a native "
                          + "build whose name carries no version needs one typed here. Deploying the same version "
                          + "again is fine; a build identical to the one already deployed is refused, since nothing "
                          + "would change."
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                visible: redeployDialog.uploading || redeployDialog.deploying
                text: redeployDialog.uploading
                      ? (redeployDialog.bytesTotal > 0
                         ? "Uploading… " + SizeFormat.format(redeployDialog.bytesSent) + " of " + SizeFormat.format(redeployDialog.bytesTotal)
                         : "Uploading…")
                      : "Deploying…"
            }

            CheckBox {
                id: redeployForce
                text: "Deploy even if the build is unchanged"
                font.pixelSize: 12
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
            }

            Text {
                // What it is for, said where the decision is made rather than in a manual: the
                // refusal it overrides reads as "nothing would change", and the cases where that is
                // untrue are not obvious from it.
                text: "For putting a deleted artifact back, or restarting a pool whose host lost its copy - "
                      + "the bytes are the same, and deploying them again is the point."
                color: "#6b7280"
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                width: parent.width
            }

            Text {
                text: redeployDialog.errorText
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
                    onClicked: redeployDialog.close()
                }

                BusyIndicator {
                    running: redeployDialog.deploying
                    visible: redeployDialog.deploying
                    width: 22
                    height: 22
                    anchors.right: redeployButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: redeployButton
                    text: "Redeploy"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !redeployDialog.deploying
                             && redeployDialog.pendingFile.toString().length > 0
                             && redeployArtifactField.text.trim().length > 0
                             && redeployVersionField.text.trim().length > 0
                             && redeployDialog.bucketErn.length > 0
                    onClicked: {
                        redeployDialog.errorText = ""
                        redeployDialog.bytesSent = 0
                        redeployDialog.bytesTotal = 0
                        redeployDialog.deploying = true
                        // The build has to be in the bucket before the definition can name it: EAP
                        // refuses an artifact it cannot find.
                        redeployDialog.uploading = true
                        esmClient.uploadObject(redeployDialog.bucketErn, redeployArtifactField.text.trim(),
                                               redeployDialog.pendingFile)
                    }
                }
            }
        }
    }

    // The deploy dialog's own pickers. The create dialog's two cannot be shared: a FileDialog keeps
    // the folder it was last left in as its own state, and the two are used from different places
    // in a session - a create starts from wherever the artifact lives, a deploy from wherever the
    // declaration does.
    FileDialog {
        id: deployDeclarationFileDialog
        title: "Add a declaration file"
        fileMode: FileDialog.OpenFiles
        nameFilters: ["Declaration files (*.json)", "All files (*)"]
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = currentFolder
            deployInfrastructureDialog.addSources(selectedFiles.length > 0 ? selectedFiles : [selectedFile])
        }
    }

    // A folder replaces the selection rather than adding to it, same as the create dialog: a folder
    // is a complete statement about which files belong together, and a file left over beside it
    // would not be part of it.
    FolderDialog {
        id: deployDeclarationFolderDialog
        title: "Select the application's declaration folder"
        currentFolder: appSettings.lastFileDialogFolder
        onAccepted: {
            appSettings.lastFileDialogFolder = selectedFolder
            deployInfrastructureDialog.setSources([selectedFolder])
        }
    }

    // "eap deploy-infrastructure" as a dialog: merge the declaration files, store the result beside
    // the artifact under the key EAP reads it by, then apply it.
    //
    // The one way to apply a declaration without deploying a build. Create and redeploy both apply
    // whatever is in the bucket in passing, which makes a declaration written after the application
    // was created - or one whose "uses" entries only exist now - something that otherwise needs a
    // redeploy of a build that has not changed, restarting a pool for a change that does not
    // concern it. This applies it and leaves the running processes alone.
    Dialog {
        id: deployInfrastructureDialog
        modal: true
        anchors.centerIn: parent
        width: 520
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // The row the menu was opened on. It carries the bucket the declaration goes into, so
        // nothing has to be looked up to upload - same as the redeploy dialog above.
        property var application: null
        property var sources: []
        property var fileNames: []
        property string summary: ""
        // Three steps, reported apart: EAP checks the merged folder, ESM stores it, EAP applies it.
        // A failure in the first two leaves nothing behind; one in the third leaves it stored.
        property bool planning: false
        property bool uploading: false
        property bool applying: false
        property string errorText: ""
        // The merged document between the check and the upload: what was checked is what is stored.
        property string checkedDocument: ""

        readonly property string applicationId: application ? application.applicationId : ""
        readonly property string bucketErn: application ? application.bucketErn : ""
        readonly property string declarationKey: applicationId.length > 0 ? applicationId + ".euclid.json" : ""
        readonly property bool busy: planning || uploading || applying
        readonly property bool hasSources: sources.length > 0

        function openFor(row) {
            deployInfrastructureDialog.application = row
            deployInfrastructureDialog.setSources([])
            deployInfrastructureDialog.errorText = ""
            deployInfrastructureDialog.open()
        }

        function addSources(picked) {
            let next = deployInfrastructureDialog.sources.slice()
            for (const source of picked) {
                // The same file twice is the operator clicking again, not a declaration naming
                // something twice - so it is ignored rather than refused by the merge.
                if (next.indexOf(source) < 0) next.push(source)
            }
            deployInfrastructureDialog.setSources(next)
        }

        // Merged as soon as anything is picked, and with the application id - which is known here,
        // unlike in the create dialog where it is still being typed. So a file declaring a
        // different application is refused while the selection is on screen, before anything has
        // been uploaded and while the picker is still the obvious thing to correct it with.
        function setSources(picked) {
            deployInfrastructureDialog.errorText = ""
            deployInfrastructureDialog.sources = picked
            deployInfrastructureDialog.fileNames = []
            deployInfrastructureDialog.summary = ""
            if (picked.length === 0) return

            const merged = eapClient.mergeDeclaration(picked, deployInfrastructureDialog.applicationId)
            if (merged.error.length > 0) {
                deployInfrastructureDialog.sources = []
                deployInfrastructureDialog.errorText = merged.error
                return
            }
            deployInfrastructureDialog.fileNames = merged.fileNames
            deployInfrastructureDialog.summary = merged.fileNames.length + " file(s)  ·  owns "
                    + merged.creates + ", uses " + merged.uses
        }

        // Merged again on the way out rather than kept from the picking: the files on disk are the
        // statement of record, and re-reading them means what is uploaded is what they say now.
        function submit() {
            const merged = eapClient.mergeDeclaration(deployInfrastructureDialog.sources,
                                                      deployInfrastructureDialog.applicationId)
            if (merged.error.length > 0) {
                deployInfrastructureDialog.errorText = merged.error
                return
            }
            deployInfrastructureDialog.errorText = ""
            // Checked by EAP before it is stored: the rules of what a declaration may say are EAP's,
            // and a document it refuses must not end up beside the artifact, to be refused again on
            // every deploy. The upload follows in onInfrastructurePlanned.
            deployInfrastructureDialog.checkedDocument = merged.document
            deployInfrastructureDialog.planning = true
            eapClient.planInfrastructure(deployInfrastructureDialog.applicationId, merged.document)
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: deployInfrastructureDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Deploy infrastructure"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Admin only. Stores the declaration beside the artifact and applies it. Nothing about "
                          + "the running processes changes - the definition is not stamped, so the pool is not "
                          + "restarted."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Application"; color: "#9aa1ac"; font.pixelSize: 12 }
                Text {
                    width: parent.width
                    text: deployInfrastructureDialog.applicationId
                    color: "white"
                    font.pixelSize: 15
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: deployInfrastructureDialog.declarationKey.length > 0
                          ? "Uploaded as " + deployInfrastructureDialog.declarationKey + " in the application's own bucket."
                          : ""
                    color: "#6b7280"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }
            }

            Column {
                width: parent.width
                spacing: Density.space(6)
                Text { text: "Declaration"; color: "#9aa1ac"; font.pixelSize: 12 }

                Row {
                    width: parent.width
                    spacing: 8

                    Button {
                        text: "+ Add file…"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !deployInfrastructureDialog.busy
                        onClicked: deployDeclarationFileDialog.open()
                    }

                    Button {
                        text: "Folder…"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: !deployInfrastructureDialog.busy
                        onClicked: deployDeclarationFolderDialog.open()
                    }

                    Button {
                        text: "Clear"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        visible: deployInfrastructureDialog.hasSources
                        enabled: !deployInfrastructureDialog.busy
                        onClicked: deployInfrastructureDialog.setSources([])
                    }
                }

                // The files themselves, one per line, and a folder expanded into the ones it
                // actually contributed - which is the only way to see what a folder brought in
                // before it is uploaded.
                Column {
                    width: parent.width
                    spacing: Density.space(2)
                    visible: deployInfrastructureDialog.fileNames.length > 0

                    Repeater {
                        model: deployInfrastructureDialog.fileNames
                        Text {
                            width: parent.width
                            text: "• " + modelData
                            color: "#c4c9d1"
                            font.pixelSize: 12
                            elide: Text.ElideMiddle
                        }
                    }

                    Text {
                        width: parent.width
                        text: deployInfrastructureDialog.summary
                        color: "#6b7280"
                        font.pixelSize: 11
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    color: "#6b7280"
                    font.pixelSize: 11
                    text: "JSON files naming the queues and topics this application owns, and the resources "
                          + "somebody else owns that it has to reach. Add them one at a time, or pick the folder "
                          + "they live in - a folder is every *.json in it, the way the CLI reads one."
                }
            }

            // Said before it is pressed rather than reported afterwards: the delete half is the one
            // step here that cannot be undone, and it is not what "deploy" sounds like it does.
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 11
                visible: deployInfrastructureDialog.hasSources
                text: "A full reconcile, not an addition: what the file names is created, what this application "
                      + "owned and no longer declares is deleted - with a queue's messages and a bucket's objects "
                      + "- and its access grants are replaced with exactly the ones the file asks for."
            }

            Text {
                width: parent.width
                text: deployInfrastructureDialog.errorText
                color: "#ff6b6b"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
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
                    onClicked: deployInfrastructureDialog.close()
                }

                BusyIndicator {
                    running: deployInfrastructureDialog.busy
                    visible: deployInfrastructureDialog.busy
                    width: 22
                    height: 22
                    anchors.right: deployInfrastructureButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: deployInfrastructureButton
                    text: "Deploy"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: !deployInfrastructureDialog.busy
                             && deployInfrastructureDialog.hasSources
                             && deployInfrastructureDialog.bucketErn.length > 0
                    onClicked: deployInfrastructureDialog.submit()
                }
            }
        }
    }

    Dialog {
        id: scaleDialog
        modal: true
        anchors.centerIn: parent
        width: 420
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        // The row the menu was opened on, which carries the bounds already - nothing is re-read.
        property var application: null
        // Held open until the server answers, like the create and redeploy dialogs above: EAP
        // refuses a bound it will not write rather than correcting it quietly, and the refusal
        // belongs beside the fields it is about.
        property bool scaling: false
        property string errorText: ""
        readonly property string applicationId: application ? application.applicationId : ""
        readonly property int currentMin: application ? Number(application.minInstances) : 1
        readonly property int currentMax: application ? Number(application.maxInstances) : 1
        readonly property int runningInstances: application ? Number(application.instances) : 0

        readonly property int wantedMin: parseInt(scaleMinField.text, 10)
        readonly property int wantedMax: parseInt(scaleMaxField.text, 10)
        readonly property bool valid: !isNaN(wantedMin) && !isNaN(wantedMax)
                                      && wantedMin >= 1 && wantedMax >= 1 && wantedMin <= wantedMax

        // Refused by the server rather than silently corrected, so it is said here first.
        readonly property string problem: {
            if (isNaN(scaleDialog.wantedMin) || isNaN(scaleDialog.wantedMax)) return ""
            if (scaleDialog.wantedMin < 1) return "An application's floor is at least 1 - stop it to take it off the air."
            if (scaleDialog.wantedMax < 1) return "The ceiling has to be at least 1."
            if (scaleDialog.wantedMin > scaleDialog.wantedMax)
                return "The floor (" + scaleDialog.wantedMin + ") cannot be above the ceiling (" + scaleDialog.wantedMax + ")."
            return ""
        }

        // Opens on the bounds the application has, not on a proposal. A dialog that started one
        // above the floor answered a question nobody asked: it read as though the application were
        // already at 2-8 when it is at 1-8, and scaling down meant correcting the field back to
        // where it started. The numbers on screen are the ones in the definition, and Apply stays
        // disabled until they are changed.
        function openFor(row) {
            scaleDialog.application = row
            scaleDialog.scaling = false
            scaleDialog.errorText = ""
            scaleDialog.open()
            scaleMinField.text = String(scaleDialog.currentMin)
            scaleMaxField.text = String(scaleDialog.currentMax)
            scaleMinField.forceActiveFocus()
            scaleMinField.selectAll()
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        contentItem: Column {
            width: scaleDialog.availableWidth
            spacing: Density.space(18)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Scale Application"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: scaleDialog.applicationId + "  ·  " + scaleDialog.runningInstances + " running, currently "
                          + scaleDialog.currentMin + "–" + scaleDialog.currentMax
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    width: parent.width
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#6b7280"
                font.pixelSize: 11
                text: "The floor is what the manager keeps running; the ceiling is as far as the autoscaler may "
                      + "go under load. Raising the floor starts instances now, raising the ceiling only permits "
                      + "them. Neither happens here - the manager acts on its next pass, and a new instance is "
                      + "handed work once it reports ready."
            }

            Row {
                width: parent.width
                spacing: 12

                Column {
                    width: (scaleDialog.availableWidth - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Min instances"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: scaleMinField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                        // Bottom of 1, unlike a module's 0: EAP clamps the floor to one, so a pool
                        // cannot be drained to nothing here. Stopping the application is what takes
                        // it off the air, and that is undone by starting it rather than by
                        // remembering which number to put back.
                        validator: IntValidator { bottom: 1; top: 999 }
                        Keys.onReturnPressed: scaleMaxField.forceActiveFocus()
                    }
                }

                Column {
                    width: (scaleDialog.availableWidth - 12) / 2
                    spacing: Density.space(6)
                    Text { text: "Max instances"; color: "#9aa1ac"; font.pixelSize: 12 }
                    TextField {
                        id: scaleMaxField
                        width: parent.width
                        Material.accent: "#4f8cff"
                        selectByMouse: true
                        validator: IntValidator { bottom: 1; top: 999 }
                        Keys.onReturnPressed: if (applyScaleButton.enabled) applyScaleButton.clicked()
                    }
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ff6b6b"
                font.pixelSize: 12
                // What this page worked out, or - once it has been sent - what EAP answered. The
                // server's wording wins: it is the side that decides, and the two only ever
                // disagree about a case this dialog did not think of.
                visible: scaleDialog.problem.length > 0 || scaleDialog.errorText.length > 0
                text: scaleDialog.errorText.length > 0 ? scaleDialog.errorText : scaleDialog.problem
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
                    onClicked: scaleDialog.close()
                }

                Button {
                    id: applyScaleButton
                    text: scaleDialog.scaling ? "Scaling…" : "Apply"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    enabled: scaleDialog.valid && !scaleDialog.scaling
                             && (scaleDialog.wantedMin !== scaleDialog.currentMin
                                 || scaleDialog.wantedMax !== scaleDialog.currentMax)
                    onClicked: {
                        // "scale-application", not update-application carrying the same two
                        // fields: that one clamps a bound it does not like and reports success,
                        // this one refuses and says what is wrong with it.
                        //
                        // Through EAP either way rather than EMM's set-instances: the
                        // application's own definition is what the manager reconciles the pool
                        // against, so a bound written onto the module row alone would be undone on
                        // its next pass.
                        scaleDialog.scaling = true
                        scaleDialog.errorText = ""
                        eapClient.scaleApplication(scaleDialog.applicationId,
                                                   scaleDialog.wantedMin, scaleDialog.wantedMax)
                    }
                }
            }
        }
    }

    Dialog {
        id: createApplicationDialog
        modal: true
        anchors.centerIn: parent
        // Two columns of fields and the gap between them. Wide rather than tall: everything here
        // is filled in once, in one go, and a dialog that has to be scrolled hides the half of it
        // somebody has not thought about yet.
        width: 880
        padding: 28
        topPadding: Density.space(24)
        bottomPadding: Density.space(24)
        standardButtons: Dialog.NoButton

        property bool creating: false
        property string errorText: ""
        // Set when an artifact was picked from disk: it is uploaded on Create, and the application
        // is created afterwards. Empty means the artifact is already in the bucket.
        property url pendingFile: ""
        property bool uploading: false
        property real bytesSent: 0
        property real bytesTotal: 0

        // The application's declaration: the queues and topics it owns and the resources somebody
        // else owns that it has to reach. Optional, and uploaded beside the artifact under the key
        // EAP reads it by - create-application applies whatever is there as part of deploying, so
        // it has to be in the bucket before the application is created rather than after.
        //
        // Merged on picking rather than on Create, so a file that is not JSON or two files claiming
        // the same queue are said while the selection is on screen and before anything is uploaded.
        // What was picked - files, or one folder - and what merging them said. The files are kept
        // rather than the merged document: the document has to carry the application's id, and the
        // id is still being typed while these are being picked.
        property var declarationSources: []
        property var declarationFileNames: []
        property string declarationSummary: ""
        property bool uploadingDeclaration: false
        // Use only: what the files own, this application only uses - every access level an owner
        // has, granted on the objects another application owns, and nothing created, changed or
        // deleted. For the same service again as a cron job under another profile, say. EAP refuses
        // a second owner; see EapClient::mergeDeclaration().
        property bool declarationUseOnly: false

        readonly property string declarationKey: applicationIdField.text.trim().length > 0
                                                 ? applicationIdField.text.trim() + ".euclid.json" : ""
        readonly property bool hasDeclaration: createApplicationDialog.declarationSources.length > 0

        // Asked by the schedule field, its label and its explanation, so it is read off the combo
        // once rather than three times.
        readonly property bool isJob: typeCombo.currentText === "JOB"

        // Per-instance limits, optional. Checked here by the server's own rules so a typo is said
        // before an artifact is uploaded rather than after; admission (do the nodes have room?)
        // is the server's alone and comes back as the create's error.
        readonly property int wantedMemoryMb: ResourceLimits.parseMemory(memoryLimitField.text)
        readonly property real wantedCpu: ResourceLimits.parseCpu(cpuLimitField.text)
        readonly property string limitsProblem: {
            const memory = ResourceLimits.memoryProblem(createApplicationDialog.wantedMemoryMb)
            return memory.length > 0 ? memory : ResourceLimits.cpuProblem(createApplicationDialog.wantedCpu)
        }

        // Set as soon as somebody types in the version field, and what stops the derivation below
        // from overwriting what they typed when the artifact key is then edited.
        property bool versionEdited: false

        // Same rule the server and the CLI use: the first x.y.z anywhere in the name.
        function versionFromName(name) {
            const match = /(\d+)\.(\d+)\.(\d+)/.exec(name)
            return match ? match[0] : ""
        }

        // The version the artifact key carries, kept in step with it while nobody has typed one of
        // their own - so "orders-1.4.0.jar" fills the field in and a native build called
        // "image-processing" leaves it empty, which is the case that has to be filled in by hand.
        // Cleared rather than left behind when the key stops carrying one: a version derived from a
        // key that is no longer there belongs to no build.
        // An artifact already deployed for another application - the same build again, as a cron
        // JOB under another profile, say. Its key, its version exactly as that application has it
        // (rather than read back out of the name), and the runtime it starts under. Nothing is
        // uploaded: the bytes are in the bucket already.
        function useExistingArtifact(application) {
            createApplicationDialog.pendingFile = ""
            createApplicationDialog.versionEdited = false
            artifactField.text = application.artifactKey
            if (application.version && String(application.version).length > 0) {
                versionField.text = application.version
                createApplicationDialog.versionEdited = true
            }
            const runtimeIndex = runtimeCombo.model.indexOf(application.runtime)
            if (runtimeIndex >= 0) runtimeCombo.currentIndex = runtimeIndex
            createApplicationDialog.errorText = ""
        }

        function deriveVersion() {
            if (createApplicationDialog.versionEdited) return
            versionField.text = createApplicationDialog.versionFromName(artifactField.text.trim())
        }

        function addDeclarationSources(picked) {
            let sources = createApplicationDialog.declarationSources.slice()
            for (const source of picked) {
                // The same file twice is the operator clicking again, not a declaration naming
                // something twice - so it is ignored rather than refused by the merge.
                if (sources.indexOf(source) < 0) sources.push(source)
            }
            createApplicationDialog.setDeclarationSources(sources)
        }

        // Merged as soon as anything is picked, and without the application id: what it produces is
        // shown, and the document that gets uploaded is merged again with the id once there is one
        // to stamp it with. A file that is not JSON, or two of them claiming the same queue, is
        // said here - while the selection is on screen and before anything has been uploaded.
        function setDeclarationSources(sources) {
            createApplicationDialog.errorText = ""
            createApplicationDialog.declarationSources = sources
            createApplicationDialog.declarationFileNames = []
            createApplicationDialog.declarationSummary = ""
            if (sources.length === 0) return

            const merged = eapClient.mergeDeclaration(sources, "", createApplicationDialog.declarationUseOnly)
            if (merged.error.length > 0) {
                createApplicationDialog.declarationSources = []
                createApplicationDialog.errorText = merged.error
                return
            }
            createApplicationDialog.declarationFileNames = merged.fileNames
            createApplicationDialog.declarationSummary = merged.fileNames.length + " file(s)  ·  owns "
                    + merged.creates + ", uses " + merged.uses
                    + (merged.skippedRoutes > 0 ? "  ·  " + merged.skippedRoutes + " route(s) left out" : "")
        }

        // Straight after the artifact, and before the application exists: the declaration is read
        // from the bucket by create-application itself. Merged again here, with the id this time,
        // so the document carries the application it belongs to - and so a selection that names a
        // different application is refused before anything is uploaded rather than by the server.
        // Written as text through put-object, which is what the merged document is.
        function uploadDeclaration() {
            const merged = eapClient.mergeDeclaration(createApplicationDialog.declarationSources,
                                                      applicationIdField.text.trim(),
                                                      createApplicationDialog.declarationUseOnly)
            if (merged.error.length > 0) {
                createApplicationDialog.creating = false
                createApplicationDialog.errorText = merged.error
                return
            }
            createApplicationDialog.uploadingDeclaration = true
            esmClient.saveObjectContent(root.applicationsBucketErn, createApplicationDialog.declarationKey,
                                        merged.document)
        }

        // Everything after the artifact exists in the bucket.
        function submit() {
            // No buckets or queues named here: an application is deployed unrestricted within its
            // own account, and what it may reach is to become a role on its principal rather than
            // a list carried by the definition. createApplication() still takes the two lists, so
            // nothing server-side changed and the CLI can still set them.
            // The schedule only when the type is one that can hold it: the field is cleared
            // when the type changes, and this is the other half of that - the server refuses a
            // schedule on a PROCESS, and being refused for a field nobody could see would be a
            // puzzle.
            eapClient.createApplication(applicationIdField.text.trim(), runtimeCombo.currentText,
                root.applicationsBucket, artifactField.text.trim(), versionField.text.trim(),
                userField.text.trim(),
                typeCombo.currentText,
                createApplicationDialog.isJob ? scheduleField.text.trim() : "",
                [], [], "", [], ({}), 1, 1, 30000,
                createApplicationDialog.wantedMemoryMb, createApplicationDialog.wantedCpu)
        }

        background: Rectangle {
            radius: 16
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }

        // ComboBox's currentIndex is set imperatively on open, same as every other dialog here -
        // its own model-populate logic clobbers a binding.
        onOpened: {
            // Only the deployment bucket, and only for its ERN - which an upload needs and the
            // dialog cannot ask the user for. "includeInternal" is what makes it answerable at
            // all; the server honours it for administrators, who are the only ones who may create
            // an application anyway.
            esmClient.fetchBuckets(root.applicationsBucket, 0, 10, "name", "asc", true)
            applicationIdField.text = ""
            runtimeCombo.currentIndex = 0
            artifactField.text = ""
            versionField.text = ""
            createApplicationDialog.versionEdited = false
            createApplicationDialog.pendingFile = ""
            createApplicationDialog.uploading = false
            createApplicationDialog.declarationSources = []
            createApplicationDialog.declarationFileNames = []
            createApplicationDialog.declarationSummary = ""
            createApplicationDialog.uploadingDeclaration = false
            createApplicationDialog.declarationUseOnly = false
            createApplicationDialog.bytesSent = 0
            createApplicationDialog.bytesTotal = 0
            // PROCESS first in the model, and the default the server applies to a create that
            // names no type - so an operator who ignores both fields gets what they always got.
            typeCombo.currentIndex = 0
            scheduleField.text = ""
            // Empty on purpose: the default is a dedicated technical principal, not the operator.
            userField.text = ""
            memoryLimitField.text = ""
            cpuLimitField.text = ""
            createApplicationDialog.errorText = ""
            createApplicationDialog.creating = false
            applicationIdField.forceActiveFocus()
        }

        contentItem: Column {
            width: createApplicationDialog.availableWidth
            spacing: Density.space(16)

            Column {
                width: parent.width
                spacing: Density.space(4)
                Text { text: "Add Application"; color: "white"; font.pixelSize: 18; font.bold: true }
                Text {
                    text: "Admin only. Created stopped - start it afterwards. The artifact is either one "
                          + "deployed before or uploaded from here as part of creating the application."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }

            // Two columns rather than one tall one. What the application *is* goes on the left -
            // its name, what starts it, whether it stays up - and what it is made of on the right:
            // the artifact and the declaration, which are both files in the same bucket and are
            // read together when the thing is created.
            Row {
                id: formRow
                width: parent.width
                spacing: 24

                readonly property real columnWidth: (width - spacing) / 2

                Column {
                    id: leftColumn
                    width: formRow.columnWidth
                    spacing: Density.space(16)

                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Application ID"; color: "#9aa1ac"; font.pixelSize: 12 }
                        TextField {
                            id: applicationIdField
                            width: parent.width
                            placeholderText: "e.g. inbox"
                            Material.accent: "#4f8cff"
                            selectByMouse: true
                            Keys.onReturnPressed: artifactField.forceActiveFocus()
                        }
                    }

                    Column {
                        id: runtimeColumn
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Runtime"; color: "#9aa1ac"; font.pixelSize: 12 }
                        ComboBox {
                            id: runtimeCombo
                            width: runtimeColumn.width
                            // Java is the only versioned one, and deliberately: a host runs several
                            // JDKs and a jar built for 25 does not start under 21 at all, so the
                            // version is asked for by name rather than left to whichever java the
                            // manager finds first. JAVA still means exactly that, and is what
                            // everything deployed before the versioned ones runs under.
                            model: [ "JAVA", "JAVA21", "JAVA25", "PYTHON", "NODEJS", "BINARY", "RUST" ]
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                        }
                    }

                    Column {
                        id: typeColumn
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Type"; color: "#9aa1ac"; font.pixelSize: 12 }
                        ComboBox {
                            id: typeCombo
                            width: typeColumn.width
                            // The two the server accepts. UNKNOWN is what it calls a word it does
                            // not recognise, not something to ask for - and it refuses the create
                            // rather than storing one.
                            model: [ "PROCESS", "JOB" ]
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            // A schedule left behind on a process would be sent with the create and
                            // refused by the server - and before that, read as a job that is going
                            // to run nightly. Dropped when the type stops being one.
                            //
                            // onActivated rather than onCurrentTextChanged: the latter also fires
                            // while the combo is being built, when the field below it does not
                            // exist yet. This one is a person choosing something.
                            onActivated: if (!createApplicationDialog.isJob) scheduleField.text = ""
                        }
                        Text {
                            width: parent.width
                            text: createApplicationDialog.isJob
                                  ? "Runs to completion: exit 0 is success, and nothing restarts it."
                                  : "Started and kept up: an exit is a fault, and the pool is held at its instance count."
                            color: "#6b7280"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text {
                            text: "Schedule (optional)"
                            // Dimmed with the field it labels, so the pair reads as one thing that
                            // is not available rather than a field that happens to be grey.
                            color: createApplicationDialog.isJob ? "#9aa1ac" : "#4a515c"
                            font.pixelSize: 12
                        }
                        TextField {
                            id: scheduleField
                            width: parent.width
                            // Only a job has something to schedule, which is also what the server
                            // says: a schedule on a process would be stored, listed, and never
                            // fire, so it refuses the pair outright.
                            enabled: createApplicationDialog.isJob
                            placeholderText: createApplicationDialog.isJob ? "e.g. 0 3 * * *  or  @daily"
                                                                           : "jobs only"
                            Material.accent: "#4f8cff"
                            selectByMouse: true
                            Keys.onReturnPressed: if (createApplicationButton.enabled) createApplicationButton.clicked()
                        }
                        Text {
                            width: parent.width
                            text: createApplicationDialog.isJob
                                  ? "Five cron fields, or an @daily-style name. Left empty, the job runs only when "
                                    + "it is started. EAP parses this before storing it, so an expression it cannot "
                                    + "read is refused here rather than silently never firing."
                                  : "A schedule belongs to a job. A process is kept running, so there is nothing to "
                                    + "start on a timer."
                            color: "#6b7280"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Runs as (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }
                        TextField {
                            id: userField
                            width: parent.width
                            placeholderText: "leave empty for a dedicated principal"
                            Material.accent: "#4f8cff"
                            selectByMouse: true
                            Keys.onReturnPressed: if (createApplicationButton.enabled) createApplicationButton.clicked()
                        }
                        Text {
                            // Not spelled out any more: the principal is named after the name EAP
                            // issues the application to run under, which is the id plus a random
                            // suffix and is not known until the application exists. The details
                            // page shows both afterwards.
                            text: userField.text.trim().length === 0
                                  ? "EAP creates a principal of its own for this application, with its own access key, "
                                    + "and deletes it with the application - so no person's credentials are involved."
                                  : "The application acts as this user, who must already exist and already have an "
                                    + "access key."
                            color: "#6b7280"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                            width: parent.width
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Limits per instance (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }
                        Row {
                            width: parent.width
                            spacing: 12
                            TextField {
                                id: memoryLimitField
                                width: (parent.width - 12) / 2
                                placeholderText: "memory, e.g. 512M or 2G"
                                Material.accent: "#4f8cff"
                                selectByMouse: true
                            }
                            TextField {
                                id: cpuLimitField
                                width: (parent.width - 12) / 2
                                placeholderText: "CPU cores, e.g. 1.5"
                                Material.accent: "#4f8cff"
                                selectByMouse: true
                            }
                        }
                        Text {
                            width: parent.width
                            text: createApplicationDialog.limitsProblem.length > 0
                                  ? createApplicationDialog.limitsProblem
                                  : "Empty for none. Over its memory limit an instance is killed (OOM_KILLED); over its "
                                    + "CPU limit it is throttled, never killed."
                                    + (ResourceLimits.isJavaRuntime(runtimeCombo.currentText)
                                       && createApplicationDialog.wantedMemoryMb > 0
                                       ? " The JVM gets -XX:MaxRAMPercentage=" + ResourceLimits.javaMaxRamPercent
                                         + " unless its environment sets a heap size." : "")
                            color: createApplicationDialog.limitsProblem.length > 0 ? "#ffb545" : "#6b7280"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                Column {
                    id: rightColumn
                    width: formRow.columnWidth
                    spacing: Density.space(16)

                    Column {
                        id: artifactColumn
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Artifact"; color: "#9aa1ac"; font.pixelSize: 12 }

                        Row {
                            width: parent.width
                            spacing: 8

                            TextField {
                                id: artifactField
                                width: artifactColumn.width - uploadButton.width - existingArtifactButton.width - 16
                                placeholderText: "object key, e.g. euclid-inbox-app.jar"
                                Material.accent: "#4f8cff"
                                selectByMouse: true
                                Keys.onReturnPressed: versionField.forceActiveFocus()
                                // onTextChanged rather than onTextEdited: the key is also set from
                                // the file picker, and a file picked for its name should fill the
                                // version in exactly as typing that name would.
                                onTextChanged: createApplicationDialog.deriveVersion()
                            }
                            Button {
                                id: uploadButton
                                text: "Upload…"
                                flat: true
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: !createApplicationDialog.creating
                                onClicked: artifactFileDialog.open()
                            }
                            Button {
                                id: existingArtifactButton
                                text: "Existing…"
                                flat: true
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: !createApplicationDialog.creating && root.applications.length > 0
                                onClicked: existingArtifactMenu.popup(existingArtifactButton, 0, existingArtifactButton.height)
                                ToolTip.visible: hovered
                                ToolTip.delay: 500
                                ToolTip.text: "Use the artifact of an application deployed already - its key, version "
                                              + "and runtime. Nothing is uploaded."
                            }
                        }

                        // The deployed applications, each with the build it runs. By application
                        // rather than by key, because that is how somebody looking for "the golden
                        // record jar" thinks of it - two applications on one build are two lines.
                        Menu {
                            id: existingArtifactMenu
                            width: Math.min(620, createApplicationDialog.width - 40)
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"

                            Repeater {
                                // Only builds in the bucket this dialog deploys from: the new
                                // application names its artifact by key in "apps", so a key from
                                // another bucket would not be found.
                                model: root.applications.filter(a => a.artifactKey && a.artifactKey.length > 0
                                                                     && (root.applicationsBucketErn.length === 0
                                                                         || a.bucketErn === root.applicationsBucketErn))
                                                        .slice().sort((a, b) => String(a.applicationId).localeCompare(String(b.applicationId)))
                                MenuItem {
                                    required property var modelData
                                    width: existingArtifactMenu.width
                                    contentItem: Column {
                                        spacing: Density.space(2)
                                        Text {
                                            text: modelData.applicationId + (modelData.type === "JOB" ? "  ·  job" : "")
                                            color: "white"
                                            font.pixelSize: 13
                                            elide: Text.ElideRight
                                            width: existingArtifactMenu.width - 32
                                        }
                                        Text {
                                            text: modelData.artifactKey
                                                  + (modelData.version ? "  ·  " + modelData.version : "")
                                                  + "  ·  " + modelData.runtime
                                            color: "#9aa1ac"
                                            font.pixelSize: 11
                                            font.family: "monospace"
                                            elide: Text.ElideMiddle
                                            width: existingArtifactMenu.width - 32
                                        }
                                    }
                                    onTriggered: createApplicationDialog.useExistingArtifact(modelData)
                                }
                            }
                        }

                        Text {
                            // Two ways in: name an artifact that was deployed before, or pick a
                            // file and let this upload it under that key first.
                            text: createApplicationDialog.pendingFile.toString().length > 0
                                  ? "Will be uploaded under this key when you press Create."
                                  : "An artifact deployed here before, or pick a file to upload."
                            color: createApplicationDialog.pendingFile.toString().length > 0 ? "#4f8cff" : "#6b7280"
                            font.pixelSize: 11
                            wrapMode: Text.WordWrap
                            width: parent.width
                        }
                        Text {
                            visible: createApplicationDialog.uploading && createApplicationDialog.bytesTotal > 0
                            text: "Uploading " + SizeFormat.format(createApplicationDialog.bytesSent) + " of "
                                  + SizeFormat.format(createApplicationDialog.bytesTotal) + "…"
                            color: "#9aa1ac"
                            font.pixelSize: 11
                        }
                    }

                    // Beside the artifact rather than on the left with the name, because it is
                    // about the build and not about the application: which bytes these are, which
                    // is what a redeploy later is measured against.
                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Version"; color: "#9aa1ac"; font.pixelSize: 12 }
                        TextField {
                            id: versionField
                            width: parent.width
                            placeholderText: "e.g. 1.4.0"
                            Material.accent: "#4f8cff"
                            selectByMouse: true
                            // Typing here takes the field over: the artifact key no longer fills
                            // it in, so a key edited afterwards cannot quietly replace a version
                            // somebody chose. onTextEdited fires for a person and not for the
                            // derivation, which is the whole distinction being drawn.
                            onTextEdited: createApplicationDialog.versionEdited = true
                            Keys.onReturnPressed: if (createApplicationButton.enabled) createApplicationButton.clicked()
                        }
                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: "#6b7280"
                            font.pixelSize: 11
                            // Said where it is needed, because the reason is not obvious from the
                            // field: EAP refuses a create it cannot date, and a native build's name
                            // carries nothing to read - "image-processing" is not "orders-1.4.0.jar".
                            text: "Read out of the artifact key where it carries one "
                                  + "(\"orders-1.4.0.jar\" is 1.4.0). A build whose name has no version - a native "
                                  + "executable, usually - needs one typed here: EAP stores it on the definition, and "
                                  + "a redeploy is measured against it."
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Density.space(6)
                        Text { text: "Declaration (optional)"; color: "#9aa1ac"; font.pixelSize: 12 }

                        Row {
                            width: parent.width
                            spacing: 8

                            Button {
                                text: "+ Add file…"
                                flat: true
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: !createApplicationDialog.creating
                                onClicked: declarationFileDialog.open()
                            }

                            Button {
                                text: "Folder…"
                                flat: true
                                Material.theme: Material.Dark
                                Material.accent: "#4f8cff"
                                enabled: !createApplicationDialog.creating
                                onClicked: declarationFolderDialog.open()
                            }

                            Button {
                                text: "Clear"
                                flat: true
                                Material.theme: Material.Dark
                                Material.accent: "#ff6b6b"
                                visible: createApplicationDialog.hasDeclaration
                                enabled: !createApplicationDialog.creating
                                onClicked: createApplicationDialog.setDeclarationSources([])
                            }
                        }

                        // The files themselves, one per line, and a folder expanded into the ones
                        // it actually contributed - which is the only way to see what a folder
                        // brought in before it is uploaded.
                        Column {
                            width: parent.width
                            spacing: Density.space(2)
                            visible: createApplicationDialog.declarationFileNames.length > 0

                            Repeater {
                                model: createApplicationDialog.declarationFileNames
                                Text {
                                    width: parent.width
                                    text: "• " + modelData
                                    color: "#c4c9d1"
                                    font.pixelSize: 12
                                    elide: Text.ElideMiddle
                                }
                            }

                            Text {
                                width: parent.width
                                text: createApplicationDialog.declarationSummary
                                color: "#6b7280"
                                font.pixelSize: 11
                            }
                        }

                        CheckBox {
                            id: useOnlyCheck
                            text: "Use only - don't own"
                            visible: createApplicationDialog.hasDeclaration
                            checked: createApplicationDialog.declarationUseOnly
                            enabled: !createApplicationDialog.creating
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            // Merged again at once, so the counts beside the files say what will
                            // actually be applied.
                            onToggled: {
                                createApplicationDialog.declarationUseOnly = checked
                                createApplicationDialog.setDeclarationSources(createApplicationDialog.declarationSources)
                            }
                            ToolTip.visible: hovered
                            ToolTip.delay: 500
                            ToolTip.text: "For files written for another application - the same service as a cron job, "
                                          + "say. Everything they create becomes something this application uses, with "
                                          + "every access an owner has, and their applicationId is dropped. Nothing is "
                                          + "created, changed or deleted on this application's account: the owner's "
                                          + "declaration still decides what exists. Routes are left out."
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: createApplicationDialog.hasDeclaration ? "#4f8cff" : "#6b7280"
                            font.pixelSize: 11
                            // What it is for, and - once files are picked - where the merged
                            // document goes and when it is read. Creating applies it, so this is
                            // not a file that sits there until somebody asks: what it names exists
                            // by the time the application does.
                            text: createApplicationDialog.hasDeclaration
                                  ? "Merged and uploaded as " + (createApplicationDialog.declarationKey.length > 0
                                                                 ? createApplicationDialog.declarationKey
                                                                 : "<application-id>.euclid.json")
                                    + " beside the artifact, and applied as part of creating the application: what it "
                                    + "declares the application owns is created, and access to what somebody else "
                                    + "owns is granted."
                                  : "JSON files naming the queues and topics this application owns, and the resources "
                                    + "somebody else owns that it has to reach. Add them one at a time, or pick the "
                                    + "folder they live in - a folder is every *.json in it, the way the CLI reads "
                                    + "one. They can also be deployed later from the application's own page."
                        }
                    }
                }
            }

            // Full width under both columns: a refusal is about the create rather than about one
            // of the fields, and the server's wording is long enough to need the room.
            Text {
                text: createApplicationDialog.errorText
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
                    onClicked: createApplicationDialog.close()
                }

                BusyIndicator {
                    running: createApplicationDialog.creating
                    visible: createApplicationDialog.creating
                    width: 22
                    height: 22
                    anchors.right: createApplicationButton.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                    id: createApplicationButton
                    text: "Create"
                    highlighted: true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    // The version is required here rather than left to the server, which refuses a
                    // create it cannot read one from - and would refuse it *after* the artifact had
                    // been uploaded, leaving a build in the bucket and no application to run it.
                    enabled: !createApplicationDialog.creating && applicationIdField.text.trim().length > 0
                             && artifactField.text.trim().length > 0
                             && versionField.text.trim().length > 0
                             && createApplicationDialog.limitsProblem.length === 0
                    onClicked: {
                        createApplicationDialog.errorText = ""
                        createApplicationDialog.creating = true
                        const hasArtifactFile = createApplicationDialog.pendingFile.toString().length > 0
                        const hasDeclaration = createApplicationDialog.hasDeclaration
                        if (hasArtifactFile || hasDeclaration) {
                            // Naming an artifact that is already there needs no ERN, so uploading is
                            // the only path that can be held up by not knowing it - say which bucket
                            // in that case, because it is the one time an operator has to go and
                            // look at the installation itself. The declaration goes to the same
                            // bucket and is held up by the same thing.
                            if (root.applicationsBucketErn.length === 0) {
                                createApplicationDialog.creating = false
                                createApplicationDialog.errorText = "Cannot upload: euclid's \"" + root.applicationsBucket
                                        + "\" bucket was not found. Create the application from an artifact already "
                                        + "deployed, or have an administrator check the installation."
                                return
                            }
                        }
                        if (hasArtifactFile) {
                            createApplicationDialog.uploading = true
                            esmClient.uploadObject(root.applicationsBucketErn,
                                                   artifactField.text.trim(), createApplicationDialog.pendingFile)
                        } else if (hasDeclaration) {
                            createApplicationDialog.uploadDeclaration()
                        } else {
                            createApplicationDialog.submit()
                        }
                    }
                }
            }
        }
    }

    // Reads every declaration when it is opened rather than with the table: it is one request to ESM
    // per application, and none of it is in the rows - the table is EAP's answer, and what an
    // application is wired to is a file in a bucket.
    ApplicationGraphDialog {
        id: applicationGraphDialog
        applications: root.applications
        // It closes itself first, so this is a navigation rather than a page opening behind a modal
        // dialog. The row is the one the table already has - the details page is opened from it
        // exactly the way a click on the row opens it.
        onApplicationActivated: applicationId => {
            const row = root.applications.find(application => application.applicationId === applicationId)
            if (row) root.openApplicationDetails(applicationId, row)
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
                    title: "Applications (" + root.totalCount + ")"
                    subtitle: "Artifacts euclid runs as processes."
                }

                Row {
                    spacing: 8
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter

                    // The table says what each application is; this says what they are to each
                    // other, which no column can - a queue one of them writes and another reads is
                    // two rows here and one line there.
                    Button {
                        text: "Graph…"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        enabled: root.applications.length > 0
                        onClicked: applicationGraphDialog.open()
                    }

                    Button {
                        text: "+ Add Application"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#4f8cff"
                        onClicked: createApplicationDialog.open()
                    }
                }
            }

            TabBar {
                id: typeTabs
                width: Math.min(parent.width, 360)
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                background: Item {}
                currentIndex: root.typeTab === "jobs" ? 1 : 0
                // A tab's own list starts at its first page: page three of the services says
                // nothing about the jobs.
                onCurrentIndexChanged: {
                    const tab = currentIndex === 1 ? "jobs" : "services"
                    if (tab === root.typeTab) return
                    root.typeTab = tab
                    root.pageIndex = 0
                }

                TabButton {
                    text: "Services (" + root.services.length + ")"
                    width: implicitWidth + 24
                }
                TabButton {
                    text: "Jobs (" + root.jobs.length + ")"
                    width: implicitWidth + 24
                }
            }

            DataTable {
                width: parent.width
                columns: root.columns
                rows: root.pagedApplications
                // This tab's list, which is what the pager counts in: the rows above are one page
                // of it, and both come from the same answer.
                totalCount: root.tabApplications.length
                pageSize: root.pageSize
                pageIndex: root.clampedPageIndex
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by application ID prefix..."
                emptyText: root.prefix.length > 0
                           ? (root.typeTab === "jobs" ? "No job matches that filter." : "No service matches that filter.")
                           : (root.typeTab === "jobs" ? "No jobs defined." : "No services defined.")
                rowsClickable: true
                onRowClicked: (row) => root.openApplicationDetails(row.applicationId, row)

                sortKey: root.sortKey
                sortAscending: root.sortAscending
                // A new order starts at its first page: page three of one order is not of another.
                onSortRequested: (key, ascending) => {
                    root.sortKey = key
                    root.sortAscending = ascending
                    root.pageIndex = 0
                }

                // No re-query: the page is cut from the list already in hand.
                onPageChanged: (index) => root.pageIndex = index
                // Back to the first page, which is where a different size starts - page four of
                // fifty-row pages is not page four of ten-row ones.
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                }
                onSearchChanged: (text, matchType) => {
                    root.prefix = text
                    root.matchType = matchType
                    // The filter is the server's, so this is a different list - and page four of
                    // the old one says nothing about the new one.
                    root.pageIndex = 0
                    root.refresh()
                }
                onRefreshRequested: root.refresh()

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) {
                            root.openApplicationDetails(row.applicationId, row)
                        }
                    },
                    {
                        text: "Start",
                        enabled: function(row) {
                            return !!row && row.desiredState !== "RUNNING"
                        },
                        action: function(row) {
                            eapClient.startApplication(row.applicationId)
                        }
                    },
                    {
                        text: "Stop",
                        enabled: function(row) {
                            return !!row && row.desiredState === "RUNNING"
                        },
                        action: function(row) {
                            eapClient.stopApplication(row.applicationId)
                        }
                    },
                    {
                        // Not a stop followed by a start: the definition is stamped and the manager
                        // takes the pool down and brings it back on its next pass - the mechanism a
                        // redeploy uses, without a new build. desiredState is left alone, so an
                        // application that does not come back still reads as one that should be up.
                        text: "Restart",
                        // Same rule the server applies: there is nothing to restart on an
                        // application nobody asked to run, and honouring it would mean starting
                        // what somebody stopped.
                        enabled: function(row) {
                            return !!row && row.desiredState === "RUNNING"
                        },
                        action: function(row) {
                            eapClient.restartApplication(row.applicationId)
                        }
                    },
                    {
                        // Both directions, which is what the dialog does: it opens on the
                        // application's own bounds and either of them can be moved either way.
                        text: "Scale…",
                        // Only while it is meant to be running: a bound written onto a stopped
                        // application is a number the manager will not act on until it is started,
                        // which reads as a scaling that did nothing.
                        enabled: function(row) {
                            return !!row && row.desiredState === "RUNNING"
                        },
                        action: function(row) {
                            scaleDialog.openFor(row)
                        }
                    },
                    {
                        text: "Redeploy…",
                        action: function(row) {
                            redeployDialog.openFor(row)
                        }
                    },
                    {
                        // The declaration on its own, for a file written after the application was
                        // created or one whose "uses" entries have only just come to exist. The
                        // alternative is a redeploy of a build that has not changed.
                        text: "Deploy infrastructure…",
                        action: function(row) {
                            deployInfrastructureDialog.openFor(row)
                        }
                    },
                    {
                        text: "Delete",
                        action: function(row) {
                            eapClient.deleteApplication(row.applicationId)
                        }
                    }
                ]
            }

            // What the last declaration did. Nothing above shows it: the queues and topics a
            // declaration creates or deletes belong to EQS and ENS, and the access it grants is a
            // role on the application's own principal.
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.actionNote.length > 0
                text: root.actionNote
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#e0a458"
                font.pixelSize: 12
                visible: root.actionWarning.length > 0
                text: root.actionWarning
            }
        }
    }
}
