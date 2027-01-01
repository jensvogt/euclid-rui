import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Window
import "components"
import "pages"

ApplicationWindow {
    id: window
    width: 2000
    height: 1200
    minimumWidth: 960
    minimumHeight: 600
    visible: true
    title: "Euclid RUI " + appVersion

    Material.theme: Material.Dark
    Material.accent: "#4f8cff"
    Material.background: "#14161b"

    color: "#14161b"

    property bool loggedIn: false
    property string currentUser: ""
    property string currentNamespace: ""
    property string currentRoute: "dashboard"
    // EMO: the alert rule the details page shows.
    property string selectedAlertRuleId: ""

    // The plain arrow, stated rather than left unset. Where nothing under the pointer asks for a
    // cursor, Qt Quick unsets the window's, and on X11 (XWayland included) an unset cursor is the
    // root window's - loaded by the window manager at a size of its own choosing, which on a
    // multi-monitor desktop can be twice that of every other cursor. Stated here, it is loaded by
    // Qt at the size main.cpp settles, like the hand and the I-beam. Anything deeper that sets a
    // cursor of its own still wins: the deepest item under the pointer decides.
    HoverHandler {
        cursorShape: Qt.ArrowCursor
    }

    // Kept in step with the breadcrumb's idea of where the window is, and the way back: a crumb
    // asks for a route rather than setting one, because arriving somewhere is more than a string -
    // see components/Nav.qml. Routes stay here, which is where the pages and their state are.
    //
    // A Binding rather than an assignment in onCurrentRouteChanged: the route the window starts on
    // is never changed, so a handler would leave the first page's trail empty until the first
    // navigation.
    Binding {
        target: Nav
        property: "current"
        value: window.currentRoute
    }

    Connections {
        target: Nav
        function onRequested(route) {
            window.currentRoute = route
        }
    }

    // EAM
    property int eamAccountCount: -1
    property int eamNamespaceCount: -1
    property int eamUserCount: -1
    property int eamGroupCount: -1
    // Roles are not per namespace and change rarely, so this is counted off the same listing the
    // roles table reads rather than by a query of its own.
    property int eamRoleCount: -1
    property double eamServiceCount: -1
    property double eamServiceTime: -1
    property string selectedUserErn: ""
    property string selectedUserId: ""
    property var selectedUserDetails: ({})
    property string selectedRoleName: ""
    property var selectedRoleDetails: ({})
    property string selectedGroupErn: ""
    property string selectedGroupName: ""
    property var selectedGroupDetails: ({})
    property string selectedAccountId: ""
    property string selectedAccountName: ""
    property var selectedAccountDetails: ({})
    property string selectedNamespaceAccountId: ""
    property string selectedNamespaceName: ""
    property var selectedNamespaceDetails: ({})
    // Where "‹ Back" on the namespace details page returns to: it is reachable both from the
    // namespaces table and from a namespace row on the account details page.
    property string namespaceDetailsReturnRoute: "modules-eam-namespaces"

    // EQS
    property int eqsQueueCount: -1
    property int eqsTotalMessages: -1
    property double eqsServiceCount: -1
    property double eqsServiceTime: -1
    property string selectedQueueErn: ""
    property string selectedQueueName: ""
    property var selectedQueueDetails: ({})
    property string selectedMessageErn: ""
    property string selectedMessageId: ""
    property string selectedMessageQueueName: ""
    property var selectedMessageDetails: ({})
    // Message and byte volume through the queues, labelled per queue ERN server-side and summed
    // across them here. "Sent" is what went into a queue, "received" what a consumer took back
    // out - a redelivered message counts again, which is what makes the gap between the two
    // visible. -1 means "not loaded yet", as distinct from a genuine zero.
    property double eqsMessagesSent: -1
    property double eqsMessagesReceived: -1
    property double eqsBytesSent: -1
    property double eqsBytesReceived: -1

    // ESM
    property int esmBucketCount: -1
    property int esmTotalObjects: -1
    property double esmServiceCount: -1
    property double esmServiceTime: -1
    property string selectedBucketErn: ""
    property string selectedBucketName: ""
    property var selectedBucketDetails: ({})
    property string selectedObjectErn: ""
    property string selectedObjectKey: ""
    property string selectedObjectBucketName: ""
    property var selectedObjectDetails: ({})

    // ESS. Counted off the same listing the secrets table reads, so the module page needs no query
    // of its own. "Stale" is the number worth a place on a page: a secret nobody has rotated is
    // the one whose value has had the longest time to escape.
    property int essSecretCount: -1
    property int essStaleSecretCount: -1
    // How many distinct EKM keys the namespace's secrets are sealed with - usually one (the
    // namespace's own), and worth seeing when it is not.
    property int essKeyCount: -1
    property double essServiceCount: -1
    property double essServiceTime: -1
    property string selectedSecretErn: ""
    property string selectedSecretName: ""
    property var selectedSecretDetails: ({})

    // EKV. Both counts come off the same listing the tables page reads: a table's item count is
    // counted server-side when it is asked for, so the module page needs no query of its own - and
    // the total across the tables is the number that says whether anything is in there at all.
    property int ekvTableCount: -1
    property int ekvItemCount: -1
    property double ekvServiceCount: -1
    property double ekvServiceTime: -1
    property string selectedTableName: ""
    property var selectedTableDetails: ({})

    // ENS
    property int ensTopicCount: -1
    property int ensTotalMessages: -1
    property double ensServiceCount: -1
    property double ensServiceTime: -1
    property string selectedTopicErn: ""
    property string selectedTopicName: ""
    property var selectedTopicDetails: ({})
    property string selectedEnsMessageErn: ""
    property string selectedEnsMessageId: ""
    property string selectedEnsMessageTopicName: ""
    property var selectedEnsMessageDetails: ({})
    // Per-topic volume, summed across topics here. Read like the EQS pair with one difference
    // worth remembering: "received" is what was handed to a topic's subscriptions, so one publish
    // to three subscriptions counts once sent and three times received - the fan-out factor.
    property double ensMessagesSent: -1
    property double ensMessagesReceived: -1
    property double ensBytesSent: -1
    property double ensBytesReceived: -1

    // EAP. Same control-plane shape as ETS: the module owns application definitions and a desired
    // state, and euclid-mgr's reconciler runs the processes.
    property int eapApplicationCount: -1
    // The two kinds of application, apart. A JOB runs to completion and nothing restarts it; a
    // service (PROCESS, or a type this build has no word for, which runs as one) is held at its
    // instance count - so "how many are there" means something different for each.
    property int eapProcessCount: -1
    property int eapJobCount: -1
    property int eapRunningCount: -1
    property int eapInstanceCount: -1
    // The hosts euclid may place applications on. Three numbers rather than one, because the total
    // on its own is the least useful of them: a node that has stopped renewing still has a record,
    // and a drained one is live and deliberately taking nothing. "How many are there" and "how many
    // can take work" are different questions, and an operator reads the tile for the second.
    property int eapNodeCount: -1
    property int eapNodeLiveCount: -1
    property int eapNodeDrainedCount: -1
    // Live and not drained, which is Node::acceptsWork server-side. Counted rather than derived
    // from the two above: a node can be drained *and* quiet, so live minus drained is not the
    // number that can take an instance, and on a pool with one of each it is not even close.
    property int eapNodeReadyCount: -1
    property double eapServiceCount: -1
    property double eapServiceTime: -1
    property string selectedApplicationId: ""
    property var selectedApplicationDetails: ({})
    // The node details page is seeded from the row that was clicked and re-reads the listing for
    // itself afterwards: EAP has no "get-node", so a single node is read by listing them all.
    property string selectedNodeName: ""
    property var selectedNodeDetails: ({})

    // ETS. Two kinds of metric: the per-action service count/time every module records through
    // Core::Monitoring::MonitoringTimer, and the transfer counters recorded by the
    // euclid-ftp/euclid-sftp processes themselves (extern/common/include/TransferMetrics.h),
    // labelled by server. -1 means "not loaded yet", which is what distinguishes it from a
    // genuine zero.
    property int etsServerCount: -1
    property int etsRunningCount: -1
    property double etsServiceCount: -1
    // EDS
    property int edsZoneCount: -1
    property double edsServiceCount: -1
    property double edsServiceTime: -1
    property string selectedZoneName: ""
    property var selectedZoneDetails: ({})
    property double etsServiceTime: -1
    property double etsFilesSent: -1
    property double etsFilesReceived: -1
    // Bytes are counted at the protocol rather than at the bucket, so they are what the client
    // actually put on or took off the wire - for SFTP that can differ from the objects' size, a
    // partial re-read or a write into the middle of a file being the usual reasons.
    property double etsBytesSent: -1
    property double etsBytesReceived: -1
    property string selectedTransferServerId: ""
    property var selectedTransferServerDetails: ({})

    // EAG. The gateway's routing table: how many paths are published, and how many of them are
    // actually being served - a route can be taken out of service without being deleted.
    property int eagRouteCount: -1
    property int eagActiveRouteCount: -1
    property double eagServiceCount: -1
    property double eagServiceTime: -1
    property string selectedRouteId: ""
    property var selectedRouteDetails: ({})
    // The ports the gateway answers on. Configuration rather than a resource - read from
    // euclid.json at start-up - so these only change when the module restarts, but they are the
    // one place that says whether an installation is reachable over HTTPS at all.
    property int eagListenerCount: -1
    property int eagHttpsListenerCount: -1
    // Whether the ports are actually bound, which is not the same as whether any were configured.
    property bool eagServing: false

    // EMM
    property string selectedModuleName: ""
    property var selectedModuleDetails: ({})

    // EKM
    property int ekmKeyCount: -1
    property double ekmServiceCount: -1
    property double ekmServiceTime: -1
    property string selectedKeyErn: ""
    property string selectedKeyName: ""
    property var selectedKeyDetails: ({})
    // Certificates live with the keys because they are key material, even though the API gateway
    // is what serves them. "Expiring" counts the ones inside 30 days, which is the number worth
    // putting on a dashboard: a certificate nobody replaces stops a port working on a known date.
    property int ekmCertificateCount: -1
    property int ekmExpiringCertificateCount: -1
    property string selectedCertificateName: ""
    property var selectedCertificateDetails: ({})

    function initialsFor(name) {
        const parts = name.trim().split(/[\s@.]+/).filter(p => p.length > 0)
        if (parts.length === 0)
            return "?"
        if (parts.length === 1)
            return parts[0].substring(0, 2).toUpperCase()
        return (parts[0][0] + parts[1][0]).toUpperCase()
    }

    readonly property var moduleRoutes: ({
        "eam": "modules-eam", "roles": "modules-eam-roles", "eqs": "modules-eqs", "esm": "modules-esm", "ess": "modules-ess",
        "ekm": "modules-ekm", "ekv": "modules-ekv", "ens": "modules-ens", "ets": "modules-ets",
        "eds": "modules-eds", "dns": "modules-eds", "zones": "modules-eds-zones",
        // "nodes" alongside "eap" the way "roles" sits alongside "eam": a sub-page worth reaching
        // by name, because somebody looking for a worker node is not looking for the module.
        "eap": "modules-eap", "nodes": "modules-eap-nodes",
        // Like EMM below, administrators only - but listed all the same, so typing it says so
        // rather than pretending the module does not exist.
        "eag": "modules-eag",
        // Listed like the rest: the page tells a non-administrator who reaches it this way that it
        // is not for them, rather than the search box pretending the module does not exist.
        "emm": "modules-emm"
    })

    function moduleRouteFor(query) {
        const key = query.trim().toLowerCase()
        return window.moduleRoutes[key] || ""
    }

    function refreshEamSummary() {
        if (!window.loggedIn)
            return
        eamClient.fetchAccounts("", 0, 100)
        eamClient.fetchNamespaces(euclidClient.accountId, "", 0, 100)
        eamClient.fetchUsers("", 0, 100)
        // Refused for a non-administrator, which the handler above turns back into "—".
        eamClient.fetchRoles()
        eamClient.fetchUserGroups("", 0, 100)
        emoClient.fetchAverage("eam-service-count")
        emoClient.fetchAverage("eam-service-time")
    }

    function refreshEqsSummary() {
        if (!window.loggedIn)
            return
        eqsClient.fetchQueues("", 0, 100)
        emoClient.fetchAverage("eqs-service-count")
        emoClient.fetchAverage("eqs-service-time")
        // Aggregated across the "queue" label for a deployment total, then summed over today (see
        // sumToday). The row cap is a day of 5-minute buckets times room for eight queues.
        emoClient.fetchAggregatedSeries("eqs-messages-sent", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("eqs-messages-received", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("eqs-bytes-sent", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("eqs-bytes-received", 288 * 8, "RAW")
    }

    function refreshEagSummary() {
        if (!window.loggedIn)
            return
        // "list-routes" is administrator-only, so a non-admin gets the module page with dashes
        // rather than an error they can do nothing about. "list-listeners" is the same.
        if (euclidClient.isAdmin) {
            eagClient.fetchRoutes("")
            eagClient.fetchListeners()
        }
        emoClient.fetchAverage("eag-service-count")
        emoClient.fetchAverage("eag-service-time")
    }

    function refreshEsmSummary() {
        if (!window.loggedIn)
            return
        esmClient.fetchBuckets("", 0, 100)
        emoClient.fetchAverage("esm-service-count")
        emoClient.fetchAverage("esm-service-time")
    }

    function refreshEssSummary() {
        if (!window.loggedIn)
            return
        // Metadata only - list-secrets carries no values, so counting them costs nothing that a
        // secrets store should mind.
        essClient.fetchSecrets("", 0, 100)
        emoClient.fetchAverage("ess-service-count")
        emoClient.fetchAverage("ess-service-time")
    }

    function refreshEkvSummary() {
        if (!window.loggedIn)
            return
        // One page of tables, which is where both counts come from: every entry carries its own
        // item count, so there is nothing else to ask.
        ekvClient.fetchTables("", 0, 100)
        emoClient.fetchAverage("ekv-service-count")
        emoClient.fetchAverage("ekv-service-time")
    }

    function refreshEnsSummary() {
        if (!window.loggedIn)
            return
        ensClient.fetchTopics("", 0, 100)
        emoClient.fetchAverage("ens-service-count")
        emoClient.fetchAverage("ens-service-time")
        // Aggregated across the "topic" label, then summed over today (see sumToday). The row cap
        // is a day of 5-minute buckets times room for eight topics.
        emoClient.fetchAggregatedSeries("ens-messages-sent", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ens-messages-received", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ens-bytes-sent", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ens-bytes-received", 288 * 8, "RAW")
    }

    function refreshEkmSummary() {
        if (!window.loggedIn)
            return
        ekmClient.fetchKeys("", 0, 100)
        ekmClient.fetchCertificates("", 0, 100)
        emoClient.fetchAverage("ekm-service-count")
        emoClient.fetchAverage("ekm-service-time")
    }

    // Total of a RATE series over today's buckets. emo has neither a "sum" action nor a
    // today-to-date query - "average" returns a per-bucket mean over the whole retention - so the
    // buckets are fetched and added up here, the same way the analytics page bounds "Today".
    function sumToday(points) {
        const start = DateFormat.startOfToday().getTime()
        let total = 0
        for (const point of points) {
            const t = new Date(point.timestamp).getTime()
            if (!isNaN(t) && t >= start)
                total += point.value
        }
        return total
    }

    function refreshEapSummary() {
        if (!window.loggedIn)
            return
        eapClient.fetchApplications("")
        eapClient.fetchNodes()
        emoClient.fetchAverage("eap-service-count")
        emoClient.fetchAverage("eap-service-time")
    }

    Connections {
        target: eapClient
        function onApplicationsLoaded(list, total) {
            window.eapApplicationCount = total
            window.eapJobCount = list.filter(a => a.type === "JOB").length
            window.eapProcessCount = list.length - window.eapJobCount
            // Counted on `state`, not `desiredState`: the module page should say what is actually
            // up, not what was asked for.
            window.eapRunningCount = list.filter(a => a.state === "RUNNING").length
            let instances = 0
            for (const application of list) instances += application.instances
            window.eapInstanceCount = instances
        }
        function onApplicationsFailed(message) {
            window.eapApplicationCount = -1
            window.eapProcessCount = -1
            window.eapJobCount = -1
            window.eapRunningCount = -1
            window.eapInstanceCount = -1
        }
        function onNodesLoaded(list, total) {
            window.eapNodeCount = total
            // `live` as the server read it against its own lease period - see
            // EapClient::nodesLoaded. Drained nodes are counted whether or not they are live: a
            // drained node that has also gone quiet is still one somebody took out of service, and
            // folding it into the live figure would hide that.
            window.eapNodeLiveCount = list.filter(n => n.live).length
            window.eapNodeDrainedCount = list.filter(n => n.drained).length
            window.eapNodeReadyCount = list.filter(n => n.live && !n.drained).length
        }
        function onNodesFailed(message) {
            window.eapNodeCount = -1
            window.eapNodeLiveCount = -1
            window.eapNodeDrainedCount = -1
            window.eapNodeReadyCount = -1
        }
    }

    function refreshEdsSummary() {
        if (!window.loggedIn)
            return
        // One row is enough: the total is what the module page shows.
        edsClient.fetchZones("", 0, 1)
        emoClient.fetchAverage("eds-service-count")
        emoClient.fetchAverage("eds-service-time")
    }

    Connections {
        target: edsClient
        // Only the module page's own one-row request: the zones page asks with a filter, and its
        // total is the filtered one.
        function onZonesLoaded(list, total) {
            if (window.currentRoute === "modules-eds") window.edsZoneCount = total
        }
        function onZonesFailed(message) {
            window.edsZoneCount = -1
        }
        function onZoneDeleted(name, deletedRecords) {
            if (window.currentRoute === "modules-eds-zone-details" && window.selectedZoneName === name)
                window.currentRoute = "modules-eds-zones"
        }
    }

    function refreshEtsSummary() {
        if (!window.loggedIn)
            return
        etsClient.fetchServers("")
        emoClient.fetchAverage("ets-service-count")
        emoClient.fetchAverage("ets-service-time")
        // Aggregated across the "server" label, so the dashboard shows the deployment's total
        // rather than one server's. The row cap counts rows, and one bucket costs one row per
        // server, so it is a day of 5-minute buckets times room for eight transfer servers.
        emoClient.fetchAggregatedSeries("ets-files-received", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ets-files-sent", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ets-bytes-received", 288 * 8, "RAW")
        emoClient.fetchAggregatedSeries("ets-bytes-sent", 288 * 8, "RAW")
    }

    Connections {
        target: emoClient
        function onSeriesLoaded(name, labelValue, points) {
            if (name === "ets-files-received") window.etsFilesReceived = window.sumToday(points)
            else if (name === "ets-files-sent") window.etsFilesSent = window.sumToday(points)
            else if (name === "ets-bytes-received") window.etsBytesReceived = window.sumToday(points)
            else if (name === "ets-bytes-sent") window.etsBytesSent = window.sumToday(points)
            else if (name === "eqs-messages-received") window.eqsMessagesReceived = window.sumToday(points)
            else if (name === "eqs-messages-sent") window.eqsMessagesSent = window.sumToday(points)
            else if (name === "eqs-bytes-received") window.eqsBytesReceived = window.sumToday(points)
            else if (name === "eqs-bytes-sent") window.eqsBytesSent = window.sumToday(points)
            else if (name === "ens-messages-received") window.ensMessagesReceived = window.sumToday(points)
            else if (name === "ens-messages-sent") window.ensMessagesSent = window.sumToday(points)
            else if (name === "ens-bytes-received") window.ensBytesReceived = window.sumToday(points)
            else if (name === "ens-bytes-sent") window.ensBytesSent = window.sumToday(points)
        }
        function onSeriesFailed(name, labelValue, message) {
            if (name === "ets-files-received") window.etsFilesReceived = -1
            else if (name === "ets-files-sent") window.etsFilesSent = -1
            else if (name === "ets-bytes-received") window.etsBytesReceived = -1
            else if (name === "ets-bytes-sent") window.etsBytesSent = -1
            else if (name === "eqs-messages-received") window.eqsMessagesReceived = -1
            else if (name === "eqs-messages-sent") window.eqsMessagesSent = -1
            else if (name === "eqs-bytes-received") window.eqsBytesReceived = -1
            else if (name === "eqs-bytes-sent") window.eqsBytesSent = -1
            else if (name === "ens-messages-received") window.ensMessagesReceived = -1
            else if (name === "ens-messages-sent") window.ensMessagesSent = -1
            else if (name === "ens-bytes-received") window.ensBytesReceived = -1
            else if (name === "ens-bytes-sent") window.ensBytesSent = -1
        }
    }

    Connections {
        target: eagClient
        function onRoutesLoaded(list, total) {
            window.eagRouteCount = total
            // Counted on `active`: a route that exists but is out of service publishes nothing,
            // and the two numbers together are the whole state of the gateway's table.
            window.eagActiveRouteCount = list.filter(r => r.active).length
        }
        function onRoutesFailed(message) {
            window.eagRouteCount = -1
            window.eagActiveRouteCount = -1
        }
        function onListenersLoaded(list, total, serving) {
            window.eagListenerCount = total
            window.eagHttpsListenerCount = list.filter(l => l.https).length
            window.eagServing = serving
        }
        function onListenersFailed(message) {
            window.eagListenerCount = -1
            window.eagHttpsListenerCount = -1
            window.eagServing = false
        }
    }

    Connections {
        target: etsClient
        function onServersLoaded(list, total) {
            window.etsServerCount = total
            // Counted on `state`, not `desiredState`: the module page should say what is actually
            // up, not what was asked for.
            window.etsRunningCount = list.filter(s => s.state === "RUNNING").length
        }
        function onServersFailed(message) {
            window.etsServerCount = -1
            window.etsRunningCount = -1
        }
    }

    AboutDialog {
        id: aboutDialog
        currentUser: window.currentUser
        currentNamespace: window.currentNamespace
        signedIn: window.loggedIn
    }

    LoginDialog {
        id: loginDialog
        signedIn: window.loggedIn
        onLoggedIn: (username, namespaceName) => {
            // What the session was in before this dialog ran. Signing in again over a live session
            // is how an account is switched, and the two can differ by account, by namespace, by
            // user or by all three.
            const movedAccount = window.sessionAccountId !== euclidClient.accountId
            const movedNamespace = window.currentNamespace !== namespaceName

            window.loggedIn = true
            window.currentUser = username
            window.currentNamespace = namespaceName
            euclidClient.setNamespace(namespaceName)
            window.sessionAccountId = euclidClient.accountId

            // Everything on screen belongs to where the session just was. A queue, a bucket, an
            // application and every figure counted off them are scoped to an account and a
            // namespace, so none of it describes where the session now is.
            //
            // Done here rather than on accountIdChanged, which fires midway through this dialog -
            // the account is settled before the namespaces are even asked for, so refreshing then
            // would re-read the new account through the old namespace. This is the first moment
            // both halves are true.
            //
            // And nothing refetched on its own before this: a page re-reads when it becomes
            // visible, when the session signs in, or on its timer - and that timer is off by
            // default (see AppSettings::liveListUpdates), so a page already on screen when the
            // account changed went on showing the previous account's rows indefinitely.
            if (movedAccount || movedNamespace)
                window.leaveAccountScope()
        }
    }

    Connections {
        target: euclidClient
        // Pointing the client at another gateway throws the session away (a token is only good on
        // the euclid-mgr that issued it), so the window has to stop claiming someone is signed in
        // - otherwise every page would keep polling with a token that no longer exists.
        function onSessionCleared() {
            window.loggedIn = false
            window.currentUser = ""
            window.currentNamespace = ""
            window.sessionAccountId = ""
            window.leaveAccountScope()
        }
    }

    // F5 re-reads whatever is on screen, the way it does in a browser. Dispatched centrally rather
    // than by a shortcut on each page: two enabled shortcuts sharing a sequence are ambiguous to
    // Qt, and only this owns which page is current.
    //
    // A page that has anything to re-fetch exposes refresh(); the ones that only display what the
    // list they were opened from already handed them have nothing to ask for, and F5 leaves them
    // alone rather than pretending otherwise.
    // The account the live session is in, as of the last completed sign-in. Kept beside
    // euclidClient.accountId rather than read from it, because that one moves while the login
    // dialog is still open - it is set as soon as an account is picked, several steps before the
    // session those steps are building actually exists.
    property string sessionAccountId: ""

    // Leaves behind everything on screen that belonged to the account and namespace the session
    // has just moved out of.
    //
    // Going to the dashboard rather than clearing each page: every list and details page re-reads
    // when it becomes visible, so moving away is what makes the rest of them correct, and the one
    // page that stays on screen is the one this then refreshes. A details page is the reason it
    // cannot simply stay put - it is about a single queue, bucket or application of the account
    // just left, and re-reading its ERN somewhere else either fails or, worse, resolves.
    function leaveAccountScope() {
        window.currentRoute = "dashboard"
        // Explicitly, because the route may already have been "dashboard": then nothing became
        // visible, nothing fired, and the page would otherwise keep the figures it already had.
        window.refreshCurrentPage()
    }

    function refreshCurrentPage() {
        for (let i = 0; i < pageLoader.children.length; ++i) {
            const page = pageLoader.children[i]
            if (page.visible && typeof page.refresh === "function") {
                // The argument marks the refresh as one the user asked for, as opposed to the
                // periodic one each page runs on its own timer. Pages that have nothing different
                // to do about it declare refresh() without a parameter and ignore it; the dashboard
                // uses it to say out loud that it re-read, since its figures rarely change between
                // two keystrokes and it would otherwise look like the key did nothing.
                page.refresh(true)
                return
            }
        }
    }

    Shortcut {
        // Not a literal "F5": StandardKey.Refresh is F5 everywhere and additionally Ctrl+R where
        // the desktop expects it.
        sequences: [StandardKey.Refresh]
        onActivated: window.refreshCurrentPage()
    }

    Component.onCompleted: {
        x = Screen.width / 2 - width / 2
        y = Screen.height / 2 - height / 2
        if (cliUser.length > 0 && cliPassword.length > 0)
            loginDialog.autoLogin(cliUser, cliPassword, cliNamespace, cliAccount)
        else
            loginDialog.open()
    }

    onCurrentRouteChanged: {
        if (currentRoute === "modules-eam") refreshEamSummary()
        if (currentRoute === "modules-eqs") refreshEqsSummary()
        if (currentRoute === "modules-esm") refreshEsmSummary()
        if (currentRoute === "modules-ess") refreshEssSummary()
        if (currentRoute === "modules-ekv") refreshEkvSummary()
        if (currentRoute === "modules-ens") refreshEnsSummary()
        if (currentRoute === "modules-ekm") refreshEkmSummary()
        if (currentRoute === "modules-ets") refreshEtsSummary()
        if (currentRoute === "modules-eds") refreshEdsSummary()
        if (currentRoute === "modules-eag") refreshEagSummary()
        if (currentRoute === "modules-eap") refreshEapSummary()
    }
    onLoggedInChanged: {
        if (loggedIn && currentRoute === "modules-eam") refreshEamSummary()
        if (loggedIn && currentRoute === "modules-eqs") refreshEqsSummary()
        if (loggedIn && currentRoute === "modules-esm") refreshEsmSummary()
        if (loggedIn && currentRoute === "modules-ess") refreshEssSummary()
        if (loggedIn && currentRoute === "modules-ekv") refreshEkvSummary()
        if (loggedIn && currentRoute === "modules-ens") refreshEnsSummary()
        if (loggedIn && currentRoute === "modules-ekm") refreshEkmSummary()
        if (loggedIn && currentRoute === "modules-ets") refreshEtsSummary()
        if (loggedIn && currentRoute === "modules-eds") refreshEdsSummary()
        if (loggedIn && currentRoute === "modules-eag") refreshEagSummary()
        if (loggedIn && currentRoute === "modules-eap") refreshEapSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-eam" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEamSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-eqs" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEqsSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-esm" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEsmSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-ess" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEssSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-ekv" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEkvSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-eag" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEagSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-ens" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEnsSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-ekm" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEkmSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-ets" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEtsSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-eds" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEdsSummary()
    }

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        running: appSettings.autoRefreshSeconds > 0 && window.currentRoute === "modules-eap" && window.loggedIn
        repeat: true
        onTriggered: window.refreshEapSummary()
    }

    Connections {
        target: eamClient
        function onAccountsLoaded(list, total) {
            window.eamAccountCount = total
        }
        function onNamespacesLoaded(list, total) {
            window.eamNamespaceCount = total
        }
        function onUsersLoaded(list, total) {
            window.eamUserCount = total
        }
        function onUserGroupsLoaded(list, total) {
            window.eamGroupCount = total
        }
        function onRolesLoaded(list) {
            window.eamRoleCount = list.length
        }
        function onRolesFailed(message) {
            // Administrators only, so a non-administrator's dashboard says "—" rather than zero -
            // which would read as an installation with no roles at all.
            window.eamRoleCount = -1
        }
    }

    Connections {
        target: eqsClient
        function onQueuesLoaded(list, total) {
            window.eqsQueueCount = total
            let sum = 0
            for (let i = 0; i < list.length; i++)
                sum += list[i].available + list[i].delayed + list[i].invisible
            window.eqsTotalMessages = sum
        }
    }

    Connections {
        target: esmClient
        function onBucketsLoaded(list, total) {
            window.esmBucketCount = total
            let sum = 0
            for (let i = 0; i < list.length; i++)
                sum += list[i].objects
            window.esmTotalObjects = sum
        }
    }

    Connections {
        target: essClient
        function onSecretsLoaded(list, total) {
            window.essSecretCount = total
            // Ninety days, because that is the interval most rotation policies are written around;
            // a secret older than that is one nobody has got to yet.
            const horizon = Date.now() - 90 * 86400000
            window.essStaleSecretCount = list.filter(s => {
                const rotated = new Date(s.rotated)
                return !isNaN(rotated.getTime()) && rotated.getTime() < horizon
            }).length
            const keys = {}
            for (const secret of list)
                if (secret.encryptionKeyErn.length > 0) keys[secret.encryptionKeyErn] = true
            window.essKeyCount = Object.keys(keys).length
        }
        function onSecretsFailed(message) {
            window.essSecretCount = -1
            window.essStaleSecretCount = -1
            window.essKeyCount = -1
        }
    }

    Connections {
        target: ekvClient
        function onTablesLoaded(list, total) {
            window.ekvTableCount = total
            let sum = 0
            for (let i = 0; i < list.length; i++)
                sum += list[i].itemCount
            window.ekvItemCount = sum
        }
        function onTablesFailed(message) {
            window.ekvTableCount = -1
            window.ekvItemCount = -1
        }
    }

    Connections {
        target: ensClient
        function onTopicsLoaded(list, total) {
            window.ensTopicCount = total
            let sum = 0
            for (let i = 0; i < list.length; i++)
                sum += list[i].messages
            window.ensTotalMessages = sum
        }
    }

    Connections {
        target: ekmClient
        function onKeysLoaded(list, total) {
            window.ekmKeyCount = total
        }
        function onCertificatesLoaded(list, total) {
            window.ekmCertificateCount = total
            // Thirty days, because that is roughly the window in which somebody can still get a
            // replacement issued and installed without it becoming an incident.
            const horizon = Date.now() + 30 * 86400000
            window.ekmExpiringCertificateCount = list.filter(c => {
                const notAfter = new Date(c.notAfter)
                return !isNaN(notAfter.getTime()) && notAfter.getTime() < horizon
            }).length
        }
        function onCertificatesFailed(message) {
            window.ekmCertificateCount = -1
            window.ekmExpiringCertificateCount = -1
        }
    }

    Connections {
        target: emoClient
        function onAverageLoaded(name, value) {
            if(name === "esm-service-count")
                window.esmServiceCount = value
            else if(name === "esm-service-time")
                window.esmServiceTime = value
            else if(name === "ess-service-count")
                window.essServiceCount = value
            else if(name === "ess-service-time")
                window.essServiceTime = value
            else if(name === "ekv-service-count")
                window.ekvServiceCount = value
            else if(name === "ekv-service-time")
                window.ekvServiceTime = value
            else if(name === "eqs-service-count")
                window.eqsServiceCount = value
            else if(name === "eqs-service-time")
                window.eqsServiceTime = value
            else if(name === "ens-service-count")
                window.ensServiceCount = value
            else if(name === "ens-service-time")
                window.ensServiceTime = value
            else if(name === "eam-service-count")
                window.eamServiceCount = value
            else if(name === "eam-service-time")
                window.eamServiceTime = value
            else if(name === "ekm-service-count")
                window.ekmServiceCount = value
            else if(name === "ekm-service-time")
                window.ekmServiceTime = value
            else if(name === "ets-service-count")
                window.etsServiceCount = value
            else if(name === "ets-service-time")
                window.etsServiceTime = value
            else if(name === "eds-service-count")
                window.edsServiceCount = value
            else if(name === "eds-service-time")
                window.edsServiceTime = value
            else if(name === "eag-service-count")
                window.eagServiceCount = value
            else if(name === "eag-service-time")
                window.eagServiceTime = value
            else if(name === "eap-service-count")
                window.eapServiceCount = value
            else if(name === "eap-service-time")
                window.eapServiceTime = value
        }
    }

    Row {
        anchors.fill: parent

        SideNav {
            id: sideNav
            height: parent.height
            currentRoute: window.currentRoute
            onNavigate: (route) => window.currentRoute = route
            onAboutRequested: aboutDialog.open()
        }

        Column {
            width: parent.width - sideNav.width
            height: parent.height

            Rectangle {
                width: parent.width
                height: 64
                color: "#181b21"

                // Anchored at the two ends rather than laid out left to right around a spacer.
                // The spacer's width was a sum of constants - a 320 field, two 40px buttons and a
                // 150px name block - and the bar has had three buttons and a name block wider than
                // 150 ("development · localhost:5566") for a while, so the row overflowed its right
                // margin by about that much and carried the last item, the avatar, off the edge of
                // the window. Anchoring cannot drift that way: whatever is in the right-hand group
                // ends at the margin, and the gap in the middle is whatever is left over.
                TextField {
                    id: searchField
                    width: 320
                    height: 40
                    anchors.left: parent.left
                    anchors.leftMargin: 28
                    anchors.verticalCenter: parent.verticalCenter
                    placeholderText: "Search..."
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onAccepted: {
                        const route = window.moduleRouteFor(text)
                        if (route.length > 0) {
                            window.currentRoute = route
                            text = ""
                        }
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 28
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 16

                    Column {
                        visible: window.loggedIn
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        Text { text: window.currentUser; color: "#e5e7eb"; font.pixelSize: 12 }
                        // Which gateway, alongside the namespace: with a remote euclid-mgr one
                        // click away, "where am I connected" stops being obvious.
                        Text {
                            text: window.currentNamespace + " · " + appSettings.host + ":" + appSettings.port
                            color: "#9aa1ac"
                            font.pixelSize: 11
                        }
                    }

                    Rectangle {
                        width: 40
                        height: 40
                        radius: 10
                        color: "#20242e"
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            anchors.centerIn: parent
                            text: "🔔"
                            font.pixelSize: 16
                        }
                    }

                    Rectangle {
                        id: accountButton
                        width: 40
                        height: 40
                        radius: 20
                        color: accountMouse.containsMouse ? "#3a4763" : "#2c3648"
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            anchors.centerIn: parent
                            text: window.loggedIn ? window.initialsFor(window.currentUser) : "?"
                            color: "white"
                            font.pixelSize: 12
                            font.bold: true
                        }
                        MouseArea {
                            id: accountMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            // Signed out there is only one thing to offer, so the click does it
                            // rather than opening a menu of one.
                            onClicked: {
                                if (window.loggedIn) accountMenu.popup(accountButton, 0, accountButton.height + 6)
                                else loginDialog.open()
                            }
                        }

                        // Where signing out lives. On the avatar because that is where "who am I"
                        // already is - the name and namespace are right beside it - and because a
                        // sign-out sitting loose in the toolbar is a click away from every other
                        // toolbar button.
                        Menu {
                            id: accountMenu
                            Material.theme: Material.Dark

                            MenuItem {
                                // Not a control: it says whose session is about to end, which is
                                // worth confirming before the click below.
                                text: "Signed in as " + window.currentUser
                                enabled: false
                            }

                            MenuSeparator {}

                            MenuItem {
                                text: "Sign out"
                                // Straight back to the sign-in prompt, the way the window starts.
                                // Done here rather than on sessionCleared() because that also fires
                                // when the gateway address changes, and a modal appearing over the
                                // settings page mid-edit is not what that should do. Escape
                                // dismisses it for anyone who meant to leave the window signed out.
                                onTriggered: {
                                    euclidClient.logout()
                                    loginDialog.open()
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: "#2c313c"
                }
            }

            // Every page is instantiated here and shown by route, so the one on screen is the one
            // visible child - which is what F5 refreshes (see refreshCurrentPage()).
            // The breadcrumb, fixed: outside the page's scrolling area, so where you are stays on
            // screen however far down the page has scrolled. Pages report their own label into
            // Nav (see Breadcrumb.reporter); one left by another route is not used.
            Rectangle {
                id: breadcrumbBar
                width: parent.width
                height: 44
                color: "#14161b"

                Breadcrumb {
                    reporter: false
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 28
                    anchors.rightMargin: 28
                    anchors.bottom: parent.bottom
                    leaf: Nav.reportedFor === Nav.current ? Nav.leaf : ""
                    segments: Nav.reportedFor === Nav.current ? Nav.segments : []
                }
            }

            Item {
                id: pageLoader
                width: parent.width
                height: parent.height - 64 - breadcrumbBar.height

                DashboardPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "dashboard"
                    loggedIn: window.loggedIn
                }
                // The dashboard's System Load, host by host - reached by clicking that tile.
                WorkerLoadPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "dashboard-workers"
                    loggedIn: window.loggedIn
                    onOpenNodeDetails: (nodeName, details) => {
                        window.selectedNodeName = nodeName
                        window.selectedNodeDetails = details
                        window.currentRoute = "modules-eap-node-details"
                    }
                }
                AnalyticsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "analytics"
                    loggedIn: window.loggedIn
                }
                AlertsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "alerts"
                    loggedIn: window.loggedIn
                    onOpenRuleDetails: (ruleId) => {
                        window.selectedAlertRuleId = ruleId
                        window.currentRoute = "alerts-rule-details"
                    }
                }
                AlertRuleDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "alerts-rule-details"
                    loggedIn: window.loggedIn
                    ruleId: window.selectedAlertRuleId
                    onBack: window.currentRoute = "alerts"
                }
                SettingsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "settings"
                    loggedIn: window.loggedIn
                }

                // EAM
                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam"
                    moduleName: "EAM"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Accounts", value: window.eamAccountCount < 0 ? "—" : String(window.eamAccountCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-eam-accounts"
                        },
                        {
                            title: "Namespaces", value: window.eamNamespaceCount < 0 ? "—" : String(window.eamNamespaceCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-eam-namespaces"
                        },
                        {
                            title: "Users", value: window.eamUserCount < 0 ? "—" : String(window.eamUserCount),
                            trend: "live", trendUp: true, accent: "#4cd97b", route: "modules-eam-users"
                        },
                        {
                            title: "User Groups", value: window.eamGroupCount < 0 ? "—" : String(window.eamGroupCount),
                            trend: "live", trendUp: true, accent: "#ffb545", route: "modules-eam-user-groups"
                        },
                        {
                            title: "Roles", value: window.eamRoleCount < 0 ? "—" : String(window.eamRoleCount),
                            trend: "what grants hand out", trendUp: true, accent: "#c56bff",
                            route: "modules-eam-roles"
                        },
                        {
                            title: "Service Count", value: window.eamServiceCount < 0 ? "—" : window.eamServiceCount.toFixed(1),
                            trend: "-1.2% today", trendUp: false, accent: "#ffb545" },
                        {
                            title: "Service Time", value: window.eamServiceTime < 0 ? "—" : window.eamServiceTime.toFixed(1) + " ms",
                            trend: "+0.5% today", trendUp: true, accent: "#c56bff"
                        }
                    ]
                    activity: [
                        { initials: "EA", avatarColor: "#4f8cff", title: "User \"" + window.currentUser + "\" signed in", subtitle: "namespace · " + window.currentNamespace, time: "1m ago" },
                        { initials: "EA", avatarColor: "#4cd97b", title: "Namespace \"staging\" created", subtitle: "account · 000000000000", time: "34m ago" },
                        { initials: "EA", avatarColor: "#ffb545", title: "Access key rotated", subtitle: "policy · default", time: "2h ago" }
                    ]
                    onNavigate: (route) => window.currentRoute = route
                }
                EamAccountsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-accounts"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eam"
                    onOpenAccountDetails: (accountId, accountName, details) => {
                        window.selectedAccountId = accountId
                        window.selectedAccountName = accountName
                        window.selectedAccountDetails = details
                        window.currentRoute = "modules-eam-account-details"
                    }
                }
                EamAccountDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-account-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    accountId: window.selectedAccountId
                    accountName: window.selectedAccountName
                    details: window.selectedAccountDetails
                    onBack: window.currentRoute = "modules-eam-accounts"
                    onOpenNamespaceDetails: (accountId, namespaceName, details) => {
                        window.selectedNamespaceAccountId = accountId
                        window.selectedNamespaceName = namespaceName
                        window.selectedNamespaceDetails = details
                        window.namespaceDetailsReturnRoute = "modules-eam-account-details"
                        window.currentRoute = "modules-eam-namespace-details"
                    }
                }
                EamNamespacesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-namespaces"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eam"
                    onOpenNamespaceDetails: (accountId, namespaceName, details) => {
                        window.selectedNamespaceAccountId = accountId
                        window.selectedNamespaceName = namespaceName
                        window.selectedNamespaceDetails = details
                        window.namespaceDetailsReturnRoute = "modules-eam-namespaces"
                        window.currentRoute = "modules-eam-namespace-details"
                    }
                }
                EamNamespaceDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-namespace-details"
                    loggedIn: window.loggedIn
                    accountId: window.selectedNamespaceAccountId
                    namespaceName: window.selectedNamespaceName
                    details: window.selectedNamespaceDetails
                    onBack: window.currentRoute = window.namespaceDetailsReturnRoute
                }
                EamUsersPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-users"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eam"
                    onOpenUserDetails: (userErn, userId, details) => {
                        window.selectedUserErn = userErn
                        window.selectedUserId = userId
                        window.selectedUserDetails = details
                        window.currentRoute = "modules-eam-user-details"
                    }
                }
                EamUserDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-user-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    userErn: window.selectedUserErn
                    userId: window.selectedUserId
                    details: window.selectedUserDetails
                    onBack: window.currentRoute = "modules-eam-users"
                    // Stay on the user that was renamed rather than dropping back to the list: the
                    // page is looking at the same person, only under another name and another ERN.
                    // Setting these re-points the page, and the Roles tile re-reads the grants for
                    // the new ERN off the change.
                    onRenamed: (newUserId, newUserErn, user) => {
                        window.selectedUserErn = newUserErn
                        window.selectedUserId = newUserId
                        window.selectedUserDetails = user
                    }
                    // Same person under the same id and ERN, with something about them rewritten -
                    // only the details the page reads have to be replaced.
                    onUpdated: (user) => window.selectedUserDetails = user
                }
                EamUserGroupsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-user-groups"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eam"
                    onOpenGroupDetails: (groupErn, groupName, details) => {
                        window.selectedGroupErn = groupErn
                        window.selectedGroupName = groupName
                        window.selectedGroupDetails = details
                        window.currentRoute = "modules-eam-user-group-details"
                    }
                }
                EamUserGroupDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-user-group-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    groupErn: window.selectedGroupErn
                    groupName: window.selectedGroupName
                    details: window.selectedGroupDetails
                    onGroupUpdated: (details) => window.selectedGroupDetails = details
                    onBack: window.currentRoute = "modules-eam-user-groups"
                }
                EamRolesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-roles"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eam"
                    onOpenRoleDetails: (roleName, details) => {
                        window.selectedRoleName = roleName
                        window.selectedRoleDetails = details
                        window.currentRoute = "modules-eam-role-details"
                    }
                }
                EamRoleDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eam-role-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    roleName: window.selectedRoleName
                    details: window.selectedRoleDetails
                    onBack: window.currentRoute = "modules-eam-roles"
                    // Copying a built-in lands on the copy: same route, different role.
                    onOpenRole: (roleName, details) => {
                        window.selectedRoleName = roleName
                        window.selectedRoleDetails = details
                    }
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekm"
                    moduleName: "EKM"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Managed Keys", value: window.ekmKeyCount < 0 ? "—" : String(window.ekmKeyCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-ekm-keys"
                        },
                        {
                            title: "Certificates",
                            value: window.ekmCertificateCount < 0 ? "—" : String(window.ekmCertificateCount),
                            trend: "served by HTTPS listeners", trendUp: true, accent: "#4cd97b",
                            route: "modules-ekm-certificates"
                        },
                        {
                            // The number worth a place on a dashboard: a certificate nobody
                            // replaces stops a port working on a date that is already known.
                            title: "Expiring soon",
                            value: window.ekmExpiringCertificateCount < 0 ? "—" : String(window.ekmExpiringCertificateCount),
                            trend: "within 30 days",
                            trendUp: window.ekmExpiringCertificateCount === 0,
                            accent: window.ekmExpiringCertificateCount > 0 ? "#ffb545" : "#9aa1ac",
                            route: "modules-ekm-certificates"
                        },
                        {
                            title: "Service Count", value: window.ekmServiceCount < 0 ? "—" : window.ekmServiceCount.toFixed(1),
                            trend: "-1.2% today", trendUp: false, accent: "#ffb545" },
                        {
                            title: "Service Time", value: window.ekmServiceTime < 0 ? "—" : window.ekmServiceTime.toFixed(1) + " ms",
                            trend: "+0.5% today", trendUp: true, accent: "#c56bff"
                        }
                    ]
                    activity: [
                        { initials: "EK", avatarColor: "#4f8cff", title: "Key \"prod-primary\" rotated", subtitle: "namespace · " + window.currentNamespace, time: "9m ago" },
                        { initials: "EK", avatarColor: "#4cd97b", title: "New key \"backup-2026\" created", subtitle: "usage · encrypt/decrypt", time: "1h ago" },
                        { initials: "EK", avatarColor: "#ffb545", title: "Key policy updated", subtitle: "key · prod-primary", time: "5h ago" }
                    ]
                    onNavigate: (route) => {
                        window.selectedKeyErn = ""
                        window.selectedKeyName = ""
                        window.selectedCertificateName = ""
                        window.currentRoute = route
                    }
                }
                EkmKeysPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekm-keys"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ekm"
                    onOpenKeyDetails: (keyErn, keyName, details) => {
                        window.selectedKeyErn = keyErn
                        window.selectedKeyName = keyName
                        window.selectedKeyDetails = details
                        window.currentRoute = "modules-ekm-key-details"
                    }
                }
                EkmKeyDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekm-key-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    keyErn: window.selectedKeyErn
                    keyName: window.selectedKeyName
                    details: window.selectedKeyDetails
                    onBack: window.currentRoute = "modules-ekm-keys"
                }
                EkmCertificatesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekm-certificates"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ekm"
                    onOpenCertificateDetails: (name, details) => {
                        window.selectedCertificateName = name
                        window.selectedCertificateDetails = details
                        window.currentRoute = "modules-ekm-certificate-details"
                    }
                }
                EkmCertificateDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekm-certificate-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    certificateName: window.selectedCertificateName
                    details: window.selectedCertificateDetails
                    onBack: window.currentRoute = "modules-ekm-certificates"
                }

                // EAP
                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eap"
                    moduleName: "EAP"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Services", value: window.eapProcessCount < 0 ? "—" : String(window.eapProcessCount),
                            trend: "kept running", trendUp: true, accent: "#4f8cff", route: "modules-eap-applications", tab: "services"
                        },
                        {
                            title: "Jobs", value: window.eapJobCount < 0 ? "—" : String(window.eapJobCount),
                            trend: "run to completion", trendUp: true, accent: "#c56bff", route: "modules-eap-applications", tab: "jobs"
                        },
                        {
                            title: "Running", value: window.eapRunningCount < 0 ? "—" : String(window.eapRunningCount),
                            trend: window.eapApplicationCount > 0 ? "of " + window.eapApplicationCount + " defined" : "none defined",
                            trendUp: window.eapRunningCount > 0, accent: "#4cd97b", route: "modules-eap-applications"
                        },
                        {
                            title: "Instances", value: window.eapInstanceCount < 0 ? "—" : String(window.eapInstanceCount),
                            trend: "processes up", trendUp: window.eapInstanceCount > 0, accent: "#c56bff"
                        },
                        {
                            // The registered hosts, with what can actually be placed on them
                            // underneath: a count that said only "3" would read as three usable
                            // nodes on an installation where two have gone quiet.
                            title: "Worker Nodes", value: window.eapNodeCount < 0 ? "—" : String(window.eapNodeCount),
                            route: "modules-eap-nodes",
                            trend: window.eapNodeCount < 0 ? "not loaded"
                                   : window.eapNodeCount === 0 ? "none registered"
                                   : window.eapNodeLiveCount + " live"
                                     + (window.eapNodeDrainedCount > 0 ? ", " + window.eapNodeDrainedCount + " drained" : ""),
                            // Up only when something can actually be placed. A pool that is all live
                            // and all drained is not a healthy one and should not be drawn as one.
                            trendUp: window.eapNodeReadyCount > 0,
                            accent: "#ffb545"
                        },
                        {
                            title: "Service Count", value: window.eapServiceCount < 0 ? "—" : window.eapServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.eapServiceTime < 0 ? "—" : window.eapServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        }
                    ]
                    activity: [
                        { initials: "AP", avatarColor: "#4f8cff", title: "Applications reconciled", subtitle: "euclid-mgr · desired state", time: "live" },
                        { initials: "AP", avatarColor: "#4cd97b", title: "Artifacts come out of ESM buckets", subtitle: "storage · esm", time: "—" },
                        { initials: "AP", avatarColor: "#ffb545", title: "Each runs as an EAM user's access key", subtitle: "access · eam", time: "—" }
                    ]
                    onNavigate: (route, stat) => {
                        window.selectedApplicationId = ""
                        // Services and Jobs open the list on their own tab, and back on page one
                        // of it. Set before the route, so the list is on the right tab when shown.
                        if (stat && stat.tab) {
                            eapApplicationsPage.typeTab = stat.tab
                            eapApplicationsPage.pageIndex = 0
                        }
                        window.currentRoute = route
                    }
                }
                EapApplicationsPage {
                    id: eapApplicationsPage
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eap-applications"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eap"
                    onOpenApplicationDetails: (applicationId, details) => {
                        window.selectedApplicationId = applicationId
                        window.selectedApplicationDetails = details
                        window.currentRoute = "modules-eap-application-details"
                    }
                }
                EapApplicationDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eap-application-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    applicationId: window.selectedApplicationId
                    details: window.selectedApplicationDetails
                    onBack: window.currentRoute = "modules-eap-applications"
                }
                EapNodesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eap-nodes"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eap"
                    onOpenNodeDetails: (nodeName, details) => {
                        window.selectedNodeName = nodeName
                        window.selectedNodeDetails = details
                        window.currentRoute = "modules-eap-node-details"
                    }
                }
                EapNodeDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eap-node-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    nodeName: window.selectedNodeName
                    details: window.selectedNodeDetails
                    onBack: window.currentRoute = "modules-eap-nodes"
                }

                // EAG. Administrator-only like EMM, and for the same reason: what the gateway
                // publishes is how the installation is reached from outside.
                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eag"
                    moduleName: "EAG"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Routes", value: window.eagRouteCount < 0 ? "—" : String(window.eagRouteCount),
                            trend: "published paths", trendUp: true, accent: "#4f8cff", route: "modules-eag-routes"
                        },
                        {
                            title: "Served",
                            value: window.eagActiveRouteCount < 0 ? "—" : String(window.eagActiveRouteCount),
                            trend: window.eagRouteCount > 0 ? "of " + window.eagRouteCount + " defined" : "none defined",
                            trendUp: window.eagActiveRouteCount > 0, accent: "#4cd97b", route: "modules-eag-routes"
                        },
                        {
                            title: "Out of service",
                            value: window.eagRouteCount < 0 ? "—" : String(window.eagRouteCount - window.eagActiveRouteCount),
                            trend: "defined but not answering", trendUp: false, accent: "#ffb545",
                            route: "modules-eag-routes"
                        },
                        {
                            // Ports rather than routes: the routing table says what is published,
                            // and this says what anybody can actually reach it on.
                            title: "Listeners",
                            value: window.eagListenerCount < 0 ? "—" : String(window.eagListenerCount),
                            trend: window.eagListenerCount < 0 ? "ports the gateway answers on"
                                                               : (window.eagServing ? "bound and answering" : "configured, none bound"),
                            trendUp: window.eagServing,
                            accent: window.eagListenerCount > 0 && !window.eagServing ? "#ff4f5e" : "#4f8cff",
                            route: "modules-eag-listeners"
                        },
                        {
                            title: "HTTPS",
                            value: window.eagHttpsListenerCount < 0 ? "—" : String(window.eagHttpsListenerCount),
                            trend: window.eagListenerCount > 0 ? "of " + window.eagListenerCount + " listeners"
                                                               : "TLS terminated by the gateway",
                            // A gateway serving nothing over TLS is not wrong - it may sit behind
                            // something that already terminated it - so this is not coloured as a
                            // fault, only as the thing worth knowing.
                            trendUp: window.eagHttpsListenerCount > 0,
                            accent: window.eagHttpsListenerCount > 0 ? "#4cd97b" : "#ffb545",
                            route: "modules-eag-listeners"
                        },
                        {
                            title: "Service Count", value: window.eagServiceCount < 0 ? "—" : window.eagServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.eagServiceTime < 0 ? "—" : window.eagServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        }
                    ]
                    activity: [
                        { initials: "AG", avatarColor: "#4f8cff", title: "Paths are matched as prefixes, longest wins", subtitle: "routing · eag", time: "—" },
                        { initials: "AG", avatarColor: "#4cd97b", title: "Instances resolved per request from the registry", subtitle: "applications · eap", time: "live" },
                        { initials: "AG", avatarColor: "#ffb545", title: "A route may forward without authentication", subtitle: "access · route setting", time: "—" }
                    ]
                    onNavigate: (route) => {
                        window.selectedRouteId = ""
                        window.currentRoute = route
                    }
                }
                EagRoutesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eag-routes"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eag"
                    onOpenRouteDetails: (routeId, details) => {
                        window.selectedRouteId = routeId
                        window.selectedRouteDetails = details
                        window.currentRoute = "modules-eag-route-details"
                    }
                }
                EagRouteDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eag-route-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    routeId: window.selectedRouteId
                    details: window.selectedRouteDetails
                    onBack: window.currentRoute = "modules-eag-routes"
                }
                EagListenersPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eag-listeners"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eag"
                    // Certificates are EKM's, so this crosses modules: with a name it goes
                    // straight to that certificate, and without one to the list. The details page
                    // fetches by name, so nothing has to be carried across.
                    onOpenCertificates: (certificateName) => {
                        if (certificateName.length > 0) {
                            window.selectedCertificateName = certificateName
                            window.selectedCertificateDetails = ({})
                            window.currentRoute = "modules-ekm-certificate-details"
                        } else {
                            window.currentRoute = "modules-ekm-certificates"
                        }
                    }
                }

                // ETS
                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ets"
                    moduleName: "ETS"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Transfer Servers", value: window.etsServerCount < 0 ? "—" : String(window.etsServerCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-ets-servers"
                        },
                        {
                            title: "Running", value: window.etsRunningCount < 0 ? "—" : String(window.etsRunningCount),
                            trend: window.etsServerCount > 0 ? "of " + window.etsServerCount + " defined" : "none defined",
                            trendUp: window.etsRunningCount > 0, accent: "#4cd97b", route: "modules-ets-servers"
                        },
                        {
                            title: "Stopped",
                            value: window.etsServerCount < 0 ? "—" : String(window.etsServerCount - window.etsRunningCount),
                            trend: "not accepting logins", trendUp: false, accent: "#ffb545"
                        },
                        {
                            title: "Service Count", value: window.etsServiceCount < 0 ? "—" : window.etsServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.etsServiceTime < 0 ? "—" : window.etsServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Files Received",
                            value: window.etsFilesReceived < 0 ? "—" : String(Math.round(window.etsFilesReceived)),
                            trend: "uploaded today", trendUp: window.etsFilesReceived > 0, accent: "#4cd97b"
                        },
                        {
                            title: "Bytes Received",
                            value: window.etsBytesReceived < 0 ? "—" : SizeFormat.format(window.etsBytesReceived),
                            trend: "on the wire today", trendUp: window.etsBytesReceived > 0, accent: "#4cd97b"
                        },
                        {
                            title: "Files Sent",
                            value: window.etsFilesSent < 0 ? "—" : String(Math.round(window.etsFilesSent)),
                            trend: "downloaded today", trendUp: window.etsFilesSent > 0, accent: "#c56bff"
                        },
                        {
                            title: "Bytes Sent",
                            value: window.etsBytesSent < 0 ? "—" : SizeFormat.format(window.etsBytesSent),
                            trend: "on the wire today", trendUp: window.etsBytesSent > 0, accent: "#c56bff"
                        }
                    ]
                    activity: [
                        { initials: "ET", avatarColor: "#4f8cff", title: "Transfer servers reconciled", subtitle: "euclid-mgr · desired state", time: "live" },
                        { initials: "ET", avatarColor: "#4cd97b", title: "FTP and SFTP endpoints front ESM buckets", subtitle: "storage · esm", time: "—" },
                        { initials: "ET", avatarColor: "#ffb545", title: "Logins come from EAM users and groups", subtitle: "access · eam", time: "—" }
                    ]
                    onNavigate: (route) => {
                        window.selectedTransferServerId = ""
                        window.currentRoute = route
                    }
                }
                EtsServersPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ets-servers"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ets"
                    onOpenServerDetails: (serverId, details) => {
                        window.selectedTransferServerId = serverId
                        window.selectedTransferServerDetails = details
                        window.currentRoute = "modules-ets-server-details"
                    }
                }
                EtsServerDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ets-server-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    serverId: window.selectedTransferServerId
                    details: window.selectedTransferServerDetails
                    onBack: window.currentRoute = "modules-ets-servers"
                }

                // EDS
                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eds"
                    moduleName: "EDS"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Hosted Zones", value: window.edsZoneCount < 0 ? "—" : String(window.edsZoneCount),
                            trend: "in this namespace", trendUp: true, accent: "#4f8cff", route: "modules-eds-zones"
                        },
                        {
                            title: "Service Count", value: window.edsServiceCount < 0 ? "—" : window.edsServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.edsServiceTime < 0 ? "—" : window.edsServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        }
                    ]
                    activity: [
                        { initials: "ED", avatarColor: "#4f8cff", title: "Hosted zones answered authoritatively", subtitle: "DNS · UDP and TCP port 1053", time: "live" },
                        { initials: "ED", avatarColor: "#4cd97b", title: "Applications, nodes and the manager named in euclid.internal", subtitle: "rebuilt from what is running", time: "live" },
                        { initials: "ED", avatarColor: "#ffb545", title: "Other names forwarded upstream for allowed networks", subtitle: "forwarders · allow-recursion", time: "—" }
                    ]
                    onNavigate: (route) => {
                        window.selectedZoneName = ""
                        window.currentRoute = route
                    }
                }
                EdsZonesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eds-zones"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eds"
                    onOpenZoneDetails: (zoneName, details) => {
                        window.selectedZoneName = zoneName
                        window.selectedZoneDetails = details
                        window.currentRoute = "modules-eds-zone-details"
                    }
                }
                EdsZoneDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eds-zone-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    zoneName: window.selectedZoneName
                    details: window.selectedZoneDetails
                    onBack: window.currentRoute = "modules-eds-zones"
                }

                // The module registry itself. Reached from the sidebar entry that only
                // administrators see; the page repeats the check, since a route can also be typed
                // into the search box.
                EmmModulesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-emm"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "dashboard"
                    onOpenModuleDetails: (moduleName, details) => {
                        window.selectedModuleName = moduleName
                        window.selectedModuleDetails = details
                        window.currentRoute = "modules-emm-details"
                    }
                }
                EmmModuleDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-emm-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    moduleName: window.selectedModuleName
                    details: window.selectedModuleDetails
                    onBack: window.currentRoute = "modules-emm"
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eqs"
                    moduleName: "EQS"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Queues", value: window.eqsQueueCount < 0 ? "—" : String(window.eqsQueueCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-eqs-queues"
                        },
                        {
                            title: "Total Messages", value: window.eqsTotalMessages < 0 ? "—" : String(window.eqsTotalMessages),
                            trend: "live", trendUp: true, accent: "#4cd97b", route: "modules-eqs-messages"
                        },
                        {
                            title: "Service Count", value: window.eqsServiceCount < 0 ? "—" : window.eqsServiceCount.toFixed(1),
                            trend: "-1.2% today", trendUp: false, accent: "#ffb545" },
                        {
                            title: "Service Time", value: window.eqsServiceTime < 0 ? "—" : window.eqsServiceTime.toFixed(1) + " ms",
                            trend: "+0.5% today", trendUp: true, accent: "#c56bff"
                        },
                        {
                            title: "Messages Sent",
                            value: window.eqsMessagesSent < 0 ? "—" : String(Math.round(window.eqsMessagesSent)),
                            trend: "into queues today", trendUp: window.eqsMessagesSent > 0, accent: "#4f8cff"
                        },
                        {
                            title: "Bytes Sent",
                            value: window.eqsBytesSent < 0 ? "—" : SizeFormat.format(window.eqsBytesSent),
                            trend: "into queues today", trendUp: window.eqsBytesSent > 0, accent: "#4f8cff"
                        },
                        {
                            title: "Messages Received",
                            value: window.eqsMessagesReceived < 0 ? "—" : String(Math.round(window.eqsMessagesReceived)),
                            trend: "consumed today", trendUp: window.eqsMessagesReceived > 0, accent: "#4cd97b"
                        },
                        {
                            title: "Bytes Received",
                            value: window.eqsBytesReceived < 0 ? "—" : SizeFormat.format(window.eqsBytesReceived),
                            trend: "consumed today", trendUp: window.eqsBytesReceived > 0, accent: "#4cd97b"
                        }
                    ]
                    activity: [
                        { initials: "EQ", avatarColor: "#4f8cff", title: "Queue \"orders-in\" created", subtitle: "namespace · " + window.currentNamespace, time: "6m ago" },
                        { initials: "EQ", avatarColor: "#4cd97b", title: "Redrive policy updated", subtitle: "queue · orders-dlq", time: "41m ago" },
                        { initials: "EQ", avatarColor: "#ffb545", title: "Health check passed", subtitle: "liveness probe", time: "1h ago" }
                    ]
                    onNavigate: (route) => {
                        window.selectedQueueErn = ""
                        window.selectedQueueName = ""
                        window.currentRoute = route
                    }
                }

                // EQS
                EqsQueuesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eqs-queues"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-eqs"
                    onOpenQueue: (queueErn, queueName) => {
                        window.selectedQueueErn = queueErn
                        window.selectedQueueName = queueName
                        window.currentRoute = "modules-eqs-messages"
                    }
                    onOpenQueueDetails: (queueErn, queueName, details) => {
                        window.selectedQueueErn = queueErn
                        window.selectedQueueName = queueName
                        window.selectedQueueDetails = details
                        window.currentRoute = "modules-eqs-queue-details"
                    }
                }
                EqsMessagesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eqs-messages"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    queueErn: window.selectedQueueErn
                    queueName: window.selectedQueueName
                    onBack: window.currentRoute = window.selectedQueueErn.length > 0 ? "modules-eqs-queues" : "modules-eqs"
                    onOpenMessageDetails: (messageErn, messageId, queueName, details) => {
                        window.selectedMessageErn = messageErn
                        window.selectedMessageId = messageId
                        window.selectedMessageQueueName = queueName
                        window.selectedMessageDetails = details
                        window.currentRoute = "modules-eqs-message-details"
                    }
                }
                EqsMessageDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eqs-message-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    queueName: window.selectedMessageQueueName
                    messageErn: window.selectedMessageErn
                    messageId: window.selectedMessageId
                    details: window.selectedMessageDetails
                    onBack: window.currentRoute = "modules-eqs-messages"
                }
                EqsQueueDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-eqs-queue-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    queueErn: window.selectedQueueErn
                    queueName: window.selectedQueueName
                    details: window.selectedQueueDetails
                    onBack: window.currentRoute = "modules-eqs-queues"
                    onViewMessages: (queueErn, queueName) => {
                        window.selectedQueueErn = queueErn
                        window.selectedQueueName = queueName
                        window.currentRoute = "modules-eqs-messages"
                    }
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-esm"
                    moduleName: "ESM"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Buckets", value: window.esmBucketCount < 0 ? "—" : String(window.esmBucketCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-esm-buckets"
                        },
                        {
                            title: "Total Objects", value: window.esmTotalObjects < 0 ? "—" : String(window.esmTotalObjects),
                            trend: "live", trendUp: true, accent: "#4cd97b", route: "modules-esm-objects"
                        },
                        {
                            title: "Service Count", value: window.esmServiceCount < 0 ? "—" : window.esmServiceCount.toFixed(1),
                            trend: "-1.2% today", trendUp: false, accent: "#ffb545" },
                        {
                            title: "Service Time", value: window.esmServiceTime < 0 ? "—" : window.esmServiceTime.toFixed(1) + " ms",
                            trend: "+0.5% today", trendUp: true, accent: "#c56bff"
                        }
                    ]
                    activity: [
                        { initials: "ES", avatarColor: "#4f8cff", title: "Service \"eam\" restarted", subtitle: "supervisor · autoheal", time: "12m ago" },
                        { initials: "ES", avatarColor: "#4cd97b", title: "Config reloaded", subtitle: "esm.yaml", time: "2h ago" },
                        { initials: "ES", avatarColor: "#ffb545", title: "Instance registered", subtitle: "region · eu-central-1", time: "5h ago" }
                    ]
                    onNavigate: (route) => {
                        window.selectedBucketErn = ""
                        window.selectedBucketName = ""
                        window.currentRoute = route
                    }
                }

                // ESM
                EsmBucketsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-esm-buckets"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-esm"
                    onOpenBucket: (bucketErn, bucketName) => {
                        window.selectedBucketErn = bucketErn
                        window.selectedBucketName = bucketName
                        window.currentRoute = "modules-esm-objects"
                    }
                    onOpenBucketDetails: (bucketErn, bucketName, details) => {
                        window.selectedBucketErn = bucketErn
                        window.selectedBucketName = bucketName
                        window.selectedBucketDetails = details
                        window.currentRoute = "modules-esm-bucket-details"
                    }
                }

                EsmObjectsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-esm-objects"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    bucketErn: window.selectedBucketErn
                    bucketName: window.selectedBucketName
                    onBack: window.currentRoute = window.selectedBucketErn.length > 0 ? "modules-esm-buckets" : "modules-esm"
                    onOpenObjectDetails: (objectErn, objectKey, bucketName, details) => {
                        window.selectedObjectErn = objectErn
                        window.selectedObjectKey = objectKey
                        window.selectedObjectBucketName = bucketName
                        window.selectedObjectDetails = details
                        window.currentRoute = "modules-esm-object-details"
                    }
                }
                EsmObjectDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-esm-object-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    bucketName: window.selectedObjectBucketName
                    objectErn: window.selectedObjectErn
                    objectKey: window.selectedObjectKey
                    details: window.selectedObjectDetails
                    onBack: window.currentRoute = "modules-esm-objects"
                }

                EsmBucketDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-esm-bucket-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    bucketErn: window.selectedBucketErn
                    bucketName: window.selectedBucketName
                    details: window.selectedBucketDetails
                    onBack: window.currentRoute = "modules-esm-buckets"
                    onViewObjects: (bucketErn, bucketName) => {
                        window.selectedBucketErn = bucketErn
                        window.selectedBucketName = bucketName
                        window.currentRoute = "modules-esm-objects"
                    }
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ess"
                    moduleName: "ESS"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Secrets", value: window.essSecretCount < 0 ? "—" : String(window.essSecretCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-ess-secrets"
                        },
                        {
                            // The one number here that is a question rather than a fact: a value
                            // nobody has changed has had the longest time to have got out.
                            title: "Not rotated",
                            value: window.essStaleSecretCount < 0 ? "—" : String(window.essStaleSecretCount),
                            trend: "in the last 90 days",
                            trendUp: window.essStaleSecretCount === 0,
                            accent: window.essStaleSecretCount > 0 ? "#ffb545" : "#4cd97b",
                            route: "modules-ess-secrets"
                        },
                        {
                            title: "Encryption Keys", value: window.essKeyCount < 0 ? "—" : String(window.essKeyCount),
                            trend: "EKM keys in use", trendUp: window.essKeyCount > 0, accent: "#c56bff",
                            route: "modules-ekm-keys"
                        },
                        {
                            title: "Service Count", value: window.essServiceCount < 0 ? "—" : window.essServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.essServiceTime < 0 ? "—" : window.essServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        }
                    ]
                    activity: [
                        { initials: "SS", avatarColor: "#4f8cff", title: "Values are encrypted under an EKM key", subtitle: "keys · ekm", time: "—" },
                        { initials: "SS", avatarColor: "#4cd97b", title: "A value leaves euclid through get-secret alone", subtitle: "every read is logged", time: "—" },
                        { initials: "SS", avatarColor: "#ffb545", title: "An application reaches only the secrets it was granted", subtitle: "access · eam", time: "—" }
                    ]
                    onNavigate: (route) => {
                        window.selectedSecretErn = ""
                        window.selectedSecretName = ""
                        window.currentRoute = route
                    }
                }

                // ESS
                EssSecretsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ess-secrets"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ess"
                    onOpenSecretDetails: (secretErn, secretName, details) => {
                        window.selectedSecretErn = secretErn
                        window.selectedSecretName = secretName
                        window.selectedSecretDetails = details
                        window.currentRoute = "modules-ess-secret-details"
                    }
                }
                EssSecretDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ess-secret-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    secretErn: window.selectedSecretErn
                    secretName: window.selectedSecretName
                    details: window.selectedSecretDetails
                    onBack: window.currentRoute = "modules-ess-secrets"
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekv"
                    moduleName: "EKV"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Tables", value: window.ekvTableCount < 0 ? "—" : String(window.ekvTableCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-ekv-tables"
                        },
                        {
                            title: "Items", value: window.ekvItemCount < 0 ? "—" : String(window.ekvItemCount),
                            trend: "across every table", trendUp: true, accent: "#4cd97b",
                            route: "modules-ekv-tables"
                        },
                        {
                            title: "Service Count", value: window.ekvServiceCount < 0 ? "—" : window.ekvServiceCount.toFixed(1),
                            trend: "per flush period", trendUp: true, accent: "#9aa1ac"
                        },
                        {
                            title: "Service Time", value: window.ekvServiceTime < 0 ? "—" : window.ekvServiceTime.toFixed(1) + " ms",
                            trend: "per action", trendUp: true, accent: "#9aa1ac"
                        }
                    ]
                    activity: [
                        { initials: "KV", avatarColor: "#4f8cff", title: "An item is found by its partition key", subtitle: "and ordered by a sort key", time: "—" },
                        { initials: "KV", avatarColor: "#4cd97b", title: "A query reads one partition, a scan reads the table", subtitle: "the first is the cheap one", time: "—" },
                        { initials: "KV", avatarColor: "#ffb545", title: "Items are JSON, with the types kept", subtitle: "no annotations to write", time: "—" }
                    ]
                    onNavigate: (route) => {
                        window.selectedTableName = ""
                        window.selectedTableDetails = ({})
                        window.currentRoute = route
                    }
                }

                // EKV
                EkvTablesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekv-tables"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ekv"
                    onOpenTableDetails: (tableName, details) => {
                        window.selectedTableName = tableName
                        window.selectedTableDetails = details
                        window.currentRoute = "modules-ekv-table-details"
                    }
                }
                EkvTableDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ekv-table-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    tableName: window.selectedTableName
                    details: window.selectedTableDetails
                    onBack: window.currentRoute = "modules-ekv-tables"
                }

                ModulePage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ens"
                    moduleName: "ENS"
                    loggedIn: window.loggedIn
                    stats: [
                        {
                            title: "Topics", value: window.ensTopicCount < 0 ? "—" : String(window.ensTopicCount),
                            trend: "live", trendUp: true, accent: "#4f8cff", route: "modules-ens-topics"
                        },
                        {
                            title: "Total Messages", value: window.ensTotalMessages < 0 ? "—" : String(window.ensTotalMessages),
                            trend: "live", trendUp: true, accent: "#4cd97b", route: "modules-ens-messages"
                        },
                        {
                            title: "Service Count", value: window.ensServiceCount < 0 ? "—" : window.ensServiceCount.toFixed(1),
                            trend: "-1.2% today", trendUp: false, accent: "#ffb545" },
                        {
                            title: "Service Time", value: window.ensServiceTime < 0 ? "—" : window.ensServiceTime.toFixed(1) + " ms",
                            trend: "+0.5% today", trendUp: true, accent: "#c56bff"
                        },
                        {
                            title: "Messages Published",
                            value: window.ensMessagesSent < 0 ? "—" : String(Math.round(window.ensMessagesSent)),
                            trend: "into topics today", trendUp: window.ensMessagesSent > 0, accent: "#4f8cff"
                        },
                        {
                            title: "Bytes Published",
                            value: window.ensBytesSent < 0 ? "—" : SizeFormat.format(window.ensBytesSent),
                            trend: "into topics today", trendUp: window.ensBytesSent > 0, accent: "#4f8cff"
                        },
                        {
                            title: "Messages Delivered",
                            value: window.ensMessagesReceived < 0 ? "—" : String(Math.round(window.ensMessagesReceived)),
                            trend: "to subscriptions today", trendUp: window.ensMessagesReceived > 0, accent: "#4cd97b"
                        },
                        {
                            title: "Bytes Delivered",
                            value: window.ensBytesReceived < 0 ? "—" : SizeFormat.format(window.ensBytesReceived),
                            trend: "to subscriptions today", trendUp: window.ensBytesReceived > 0, accent: "#4cd97b"
                        }
                    ]
                    activity: [
                        { initials: "EN", avatarColor: "#4f8cff", title: "Topic \"deploy-events\" created", subtitle: "namespace · " + window.currentNamespace, time: "3m ago" },
                        { initials: "EN", avatarColor: "#4cd97b", title: "Subscription confirmed", subtitle: "endpoint · webhook", time: "27m ago" },
                        { initials: "EN", avatarColor: "#ffb545", title: "Retry policy applied", subtitle: "topic · alerts", time: "3h ago" }
                    ]
                    onNavigate: (route) => {
                        window.selectedTopicErn = ""
                        window.selectedTopicName = ""
                        window.currentRoute = route
                    }
                }

                // ENS
                EnsTopicsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ens-topics"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    onBack: window.currentRoute = "modules-ens"
                    onOpenTopic: (topicErn, topicName) => {
                        window.selectedTopicErn = topicErn
                        window.selectedTopicName = topicName
                        window.currentRoute = "modules-ens-messages"
                    }
                    onOpenTopicDetails: (topicErn, topicName, details) => {
                        window.selectedTopicErn = topicErn
                        window.selectedTopicName = topicName
                        window.selectedTopicDetails = details
                        window.currentRoute = "modules-ens-topic-details"
                    }
                }
                EnsMessagesPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ens-messages"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    topicErn: window.selectedTopicErn
                    topicName: window.selectedTopicName
                    onBack: window.currentRoute = window.selectedTopicErn.length > 0 ? "modules-ens-topics" : "modules-ens"
                    onOpenMessageDetails: (messageErn, messageId, topicName, details) => {
                        window.selectedEnsMessageErn = messageErn
                        window.selectedEnsMessageId = messageId
                        window.selectedEnsMessageTopicName = topicName
                        window.selectedEnsMessageDetails = details
                        window.currentRoute = "modules-ens-message-details"
                    }
                }
                EnsMessageDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ens-message-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    topicName: window.selectedEnsMessageTopicName
                    messageErn: window.selectedEnsMessageErn
                    messageId: window.selectedEnsMessageId
                    details: window.selectedEnsMessageDetails
                    onBack: window.currentRoute = "modules-ens-messages"
                }
                EnsTopicDetailsPage {
                    anchors.fill: parent
                    visible: window.currentRoute === "modules-ens-topic-details"
                    loggedIn: window.loggedIn
                    namespaceName: window.currentNamespace
                    topicErn: window.selectedTopicErn
                    topicName: window.selectedTopicName
                    details: window.selectedTopicDetails
                    onBack: window.currentRoute = "modules-ens-topics"
                    onViewMessages: (topicErn, topicName) => {
                        window.selectedTopicErn = topicErn
                        window.selectedTopicName = topicName
                        window.currentRoute = "modules-ens-messages"
                    }
                }
            }
        }
    }
}
