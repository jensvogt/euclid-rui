import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// EAG: the paths the API gateway publishes, and what answers behind each of them.
//
// A route is a path *prefix*, so one row usually covers a whole REST resource rather than a single
// operation, and the longest matching route wins. Two routes may share a path as long as their
// methods do not overlap - that is how reads and writes of the same resource can be served by
// different applications without the caller seeing a seam.
//
// What answers is either an application euclid runs or euclid itself - a route may name a module
// and one action on it instead, which is how a browser reaches "login" without a second origin to
// call. Exactly one of the two; the server refuses both and refuses neither.
//
// Administrators only, and this time the server agrees: every EAG action requires it, because
// publishing a path decides what the outside world can reach.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""

    // Everything "list-routes" returned, and the text the table filters it by.
    //
    // Filtered here, not by the server. The action does take a prefix, but it matches it against
    // the route's *path* - which always starts with "/" - while this box is a filter by route
    // name, so "trans" found nothing however many routes were called that. The action answers
    // with every route at once in any case, so the filter costs nothing here and can look at the
    // name, the path and the target application together.
    property var routes: []
    property string prefix: ""
    // The table's match type, applied to each of those fields; case is ignored.
    property string matchType: "prefix"
    readonly property var filteredRoutes: root.prefix.length === 0 ? root.routes
        : root.routes.filter(r => TextMatch.matchesAny([r.routeId, r.path, r.applicationId],
                                                       root.prefix, root.matchType, true))
    readonly property int totalCount: root.filteredRoutes.length

    // Paged here rather than by the server: "list-routes" answers with every route at once, so a
    // page is cut from the list already in hand and turning one makes no request. Clamped, so a
    // refresh or a filter that shortens the list does not leave the table on a page past its end.
    property int pageIndex: 0
    property int pageSize: 10
    readonly property int pageCount: Math.max(1, Math.ceil(root.totalCount / root.pageSize))
    readonly property int clampedPageIndex: Math.min(Math.max(0, root.pageIndex), root.pageCount - 1)
    readonly property var pagedRoutes: root.filteredRoutes.slice(root.clampedPageIndex * root.pageSize,
                                                         root.clampedPageIndex * root.pageSize + root.pageSize)
    property bool loading: false
    property string error: ""
    property string lastUpdatedText: "—"

    readonly property bool isAdmin: euclidClient.isAdmin

    // What the last action did. Kept next to the table because a route change takes effect on the
    // gateway's next request rather than visibly here.
    property string actionNote: ""

    signal back()
    signal openRouteDetails(string routeId, var details)

    // The applications a route can point at. EAG refuses a route to an application that does not
    // exist, so the dialogs offer the list rather than a free-text field that fails on save.
    property var applicationChoices: []

    // The gateway's listeners, which is where a route's port and protocol come from: a route has
    // neither of its own. EAG binds one listener per euclid.modules.eag.listeners entry and every
    // listener serves out of the same routing table, so what a route is reachable on is whichever
    // listeners carry it.
    property var listeners: []
    // Kept apart from root.error, the way the instances list is on the application details page: a
    // routing table that reads fine while the listeners cannot be asked for is still worth showing,
    // and putting this in the page's error line would make the whole page look broken.
    property string listenersError: ""

    // Which listeners carry a route, following RouteTable::matchIn: one bound to a namespace serves
    // that namespace's routes and those that name none, and one bound to nothing serves every route
    // there is. Port order, because that is how somebody has them in front of them.
    function listenersFor(row) {
        if (!row) return []
        const routeNamespace = String(row["namespace"] || "")
        return root.listeners.filter(function (listener) {
            const listenerNamespace = String(listener["namespace"] || "")
            return listenerNamespace.length === 0 || routeNamespace.length === 0
                   || listenerNamespace === routeNamespace
        }).sort((a, b) => Number(a.port) - Number(b.port))
    }

    function portText(row) {
        const matched = root.listenersFor(row)
        return matched.length === 0 ? "—" : matched.map(l => l.port).join(", ")
    }

    // One entry per distinct protocol rather than one per listener: two HTTP ports carrying the
    // same route say "HTTP" once, and a route on both an HTTP and an HTTPS port is the case worth
    // seeing spelled out.
    function protocolText(row) {
        const matched = root.listenersFor(row)
        if (matched.length === 0) return "—"
        const distinct = []
        for (const listener of matched) {
            const protocol = String(listener.protocol).toUpperCase()
            if (distinct.indexOf(protocol) < 0) distinct.push(protocol)
        }
        return distinct.join(", ")
    }

    // What a row answers with: an application pool, or one action on a euclid module.
    function targetText(row) {
        if (!row) return "—"
        if (row.moduleTarget && String(row.moduleTarget).length > 0)
            return String(row.moduleTarget).toUpperCase() + " · " + row.moduleAction
        return row.applicationId
    }

    function isModuleRoute(row) {
        return !!row && !!row.moduleTarget && String(row.moduleTarget).length > 0
    }

    function methodsText(methods) {
        return !methods || methods.length === 0 ? "ALL" : methods.join(", ")
    }

    function stateColor(row) {
        return row && row.active ? "#4cd97b" : "#9aa1ac"
    }

    readonly property var columns: {
        // Read so this rebuilds when the listeners arrive. DataTable measures its columns from what
        // the formatters return at the moment "columns" or "rows" changes, and the two below are
        // computed from the listeners rather than from the row - without this they would keep the
        // width of the "—" they were first sized from.
        root.listeners

        return [
        {
            title: "Route",
            key: "routeId",
            fill: true,
            tooltip: "The route's identifier in the gateway."
        },
        {
            title: "Path",
            key: "path",
            tooltip: "The URL path the gateway matches incoming requests against."
        },
        {
            // Derived from the listeners, so there is no field on the row to sort on - and ordering
            // routes by a port most of them share would say nothing anyway.
            title: "Port",
            tooltip: "The port this route is reachable on, worked out from the listeners rather "
                     + "than stored on the route - which is why it cannot be sorted. Red means "
                     + "configured but not bound: the route is published and still unreachable.",
            formatter: function (v, row) { return root.portText(row) },
            colorFor: function (v, row) {
                const matched = root.listenersFor(row)
                if (matched.length === 0) return "#9aa1ac"
                // Configured but not bound - the port was taken, or its certificate would not load.
                // The route is published and still unreachable, which is worth the same red the
                // listeners page gives it.
                return matched.some(l => l.serving) ? "#c4c9d1" : "#ff4f5e"
            }
        },
        {
            title: "Protocol",
            tooltip: "Whether the listeners carrying this route are TLS. Amber means at least one "
                     + "of them serves it in plain text.",
            formatter: function (v, row) { return root.protocolText(row) },
            // Same reading as the listeners page: the plain-text port is the one worth noticing.
            colorFor: function (v, row) {
                const matched = root.listenersFor(row)
                if (matched.length === 0) return "#9aa1ac"
                return matched.every(l => l.https) ? "#4cd97b" : "#ffb545"
            }
        },
        {
            // One column for both kinds: an application pool, or "EAM · login" for a route into
            // euclid itself. Which it is matters more than which field it came from.
            title: "Target",
            key: "applicationId",
            sortable: false,
            tooltip: "Where the route sends the request: an EAP application pool, or a euclid "
                     + "module such as \"EAM · login\" for a route into euclid itself. Purple is "
                     + "the latter.",
            formatter: function (v, row) { return root.targetText(row) },
            colorFor: function (v, row) { return root.isModuleRoute(row) ? "#c56bff" : "#c4c9d1" }
        },
        {
            title: "Methods",
            key: "methods",
            sortable: false,
            tooltip: "The HTTP methods the route accepts. \"ALL\" is a decision not to restrict "
                     + "them, not a narrower setting.",
            formatter: function (v) { return root.methodsText(v) },
            // "ALL" is a decision not to restrict, so it is not highlighted as though it were a
            // narrower setting than it is.
            colorFor: function (v) { return !v || v.length === 0 ? "#9aa1ac" : "#c4c9d1" }
        },
        {
            title: "Auth",
            key: "authentication",
            tooltip: "How the gateway authenticates a request to this route. EUCLID means it is "
                     + "checked against EAM; anything else is amber because the path is reachable "
                     + "without euclid credentials.",
            // A public path is the one worth noticing in a list of them.
            colorFor: function (v) { return v === "EUCLID" ? "#4cd97b" : "#ffb545" }
        },
        {
            title: "Sources",
            key: "allowedSources",
            sortable: false,
            tooltip: "The client addresses or CIDR networks allowed to call the route. \"ANY\" "
                     + "means no restriction; anybody outside a list gets 403 Forbidden.",
            formatter: function (v) {
                return !v || v.length === 0 ? "ANY"
                     : v.length === 1 ? v[0] : v[0] + " +" + (v.length - 1)
            },
            colorFor: function (v) { return !v || v.length === 0 ? "#9aa1ac" : "#4cd97b" }
        },
        {
            title: "State",
            key: "active",
            tooltip: "SERVED: the gateway is publishing this route.\n"
                     + "DISABLED: the route exists but is not published - requests to its path are "
                     + "not matched.",
            formatter: function (v) { return v ? "SERVED" : "DISABLED" },
            colorFor: function (v, row) { return root.stateColor(row) }
        },
        {
            title: "Created",
            key: "created",
            tooltip: "When the route was created.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        {
            title: "Modified",
            key: "modified",
            tooltip: "When the route was last changed.",
            formatter: function (v) { return DateFormat.format(v) }
        },
        { title: "Ern", key: "ern", hidden: true }
        ]
    }

    function refresh() {
        if (!root.loggedIn) {
            root.error = "Sign in to view routes."
            return
        }
        if (!root.isAdmin) {
            root.error = "Listing gateway routes requires administrator access."
            return
        }
        root.loading = true
        root.error = ""
        // Unfiltered - see `routes` above.
        eagClient.fetchRoutes("")
        // Where the Port and Protocol columns come from. A handful of ports at most, and they only
        // change when the module restarts, but they are read with the routes rather than once: this
        // page is open exactly when somebody is asking what is reachable.
        eagClient.fetchListeners()
        // For the dialogs' application picker; harmless while nothing is open, and it means the
        // list is already there when one is.
        eapClient.fetchApplications("")
    }

    onVisibleChanged: if (visible) refresh()
    onLoggedInChanged: if (loggedIn && visible) refresh()

    Timer {
        interval: appSettings.autoRefreshSeconds * 1000
        // Live updates are off by default: a table that reloads while it is being read
        // moves rows out from under the pointer. See AppSettings::liveListUpdates().
        running: appSettings.liveListUpdates && appSettings.autoRefreshSeconds > 0
                 && root.visible && root.loggedIn && root.isAdmin
        repeat: true
        onTriggered: root.refresh()
    }

    Connections {
        target: eagClient
        function onRoutesLoaded(list, total) {
            // Only this page's own answers: the signal is shared, and a hidden page's list would
            // otherwise take another caller's - unpaged - listing as its own page.
            if (!root.visible) return
            root.loading = false
            root.error = ""
            // Name order: "list-routes" returns them in whatever order they were written, and a
            // routing table is read by name.
            root.routes = list.slice().sort((a, b) => String(a.routeId).localeCompare(String(b.routeId)))
            root.lastUpdatedText = Qt.formatDateTime(new Date(), "hh:mm:ss")
        }
        function onRoutesFailed(message) {
            if (!root.visible) return
            root.loading = false
            root.error = message
        }
        function onRoutesReload() {
            if (root.visible) root.refresh()
        }
        function onListenersLoaded(list, total, serving) {
            root.listenersError = ""
            root.listeners = list
        }
        function onListenersFailed(message) {
            // The routing table is still on screen and still correct; only the two columns computed
            // from the listeners are empty, which is said under the table rather than over it.
            root.listeners = []
            root.listenersError = message
        }
        function onRouteCreated(routeId) {
            routeDialog.saving = false
            routeDialog.close()
            root.actionNote = "Route '" + routeId + "' created. The gateway serves it from its next request."
        }
        function onRouteCreateFailed(message) {
            routeDialog.saving = false
            routeDialog.errorText = message
        }
        function onRouteUpdated(routeId, route) {
            routeDialog.saving = false
            if (routeDialog.opened) routeDialog.close()
            root.actionNote = "Route '" + routeId + "' updated"
                              + (route && route.active === false ? " and taken out of service." : ".")
        }
        function onRouteUpdateFailed(message) {
            routeDialog.saving = false
            routeDialog.errorText = message
            root.actionNote = ""
            root.error = message
        }
        function onRouteDeleted(routeId) {
            root.actionNote = "Route '" + routeId + "' deleted. Callers of its path get a 404 from now on."
        }
        function onRouteDeleteFailed(message) {
            root.error = message
        }
    }

    Connections {
        target: eapClient
        function onApplicationsLoaded(list, total) {
            root.applicationChoices = list.map(a => a.applicationId)
        }
    }

    // Create and edit in one dialog, and the same dialog the route details page edits with: the
    // fields are the same, and only routeId is fixed once a route exists (it is what update-route
    // addresses it by). See components/RouteEditDialog.qml.
    RouteEditDialog {
        id: routeDialog
        applicationChoices: root.applicationChoices
    }

    Dialog {
        id: deleteDialog
        modal: true
        anchors.centerIn: parent
        width: 440
        padding: 28
        standardButtons: Dialog.NoButton

        property var route: null

        function openFor(row) {
            deleteDialog.route = row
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
            spacing: Density.space(16)

            Text { text: "Delete Route"; color: "white"; font.pixelSize: 18; font.bold: true }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: deleteDialog.route
                      ? "\"" + deleteDialog.route.routeId + "\" serves " + deleteDialog.route.path
                        + ". Deleting it stops the gateway answering that path at all - callers get a 404 "
                        + "rather than a refusal. The application behind it is untouched and keeps running."
                      : ""
                color: "#c4c9d1"
                font.pixelSize: 12
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "To stop serving it for a while and put it back exactly as it was, disable it instead."
                color: "#9aa1ac"
                font.pixelSize: 11
            }

            Item {
                width: parent.width
                height: 40

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Button {
                        text: "Cancel"
                        flat: true
                        Material.theme: Material.Dark
                        onClicked: deleteDialog.close()
                    }
                    Button {
                        text: "Delete"
                        highlighted: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        onClicked: {
                            eagClient.deleteRoute(deleteDialog.route.routeId)
                            deleteDialog.close()
                        }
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
                    title: "Routes (" + root.totalCount + ")"
                    subtitle: "Paths the gateway publishes, and the application answering beneath each one."
                }

                Button {
                    text: "+ Add Route"
                    highlighted: true
                    visible: root.isAdmin
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onClicked: routeDialog.openForCreate()
                }
            }

            // Shown instead of the table rather than beside it: an empty table under a permission
            // message reads like there are no routes.
            Rectangle {
                width: parent.width
                height: 120
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1
                visible: !root.isAdmin

                Text {
                    anchors.centerIn: parent
                    width: parent.width - 48
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "The gateway's routing table is only shown to administrators."
                    color: "#9aa1ac"
                    font.pixelSize: 12
                }
            }

            DataTable {
                width: parent.width
                visible: root.isAdmin
                columns: root.columns
                rows: root.pagedRoutes
                totalCount: root.totalCount
                pageSize: root.pageSize
                pageIndex: root.clampedPageIndex
                // No re-query for either: the page is cut from the list already in hand. A new size
                // starts at its first page - page four of fifty-row pages is not page four of ten.
                onPageChanged: (index) => root.pageIndex = index
                onPageSizeRequested: (size) => {
                    root.pageSize = size
                    root.pageIndex = 0
                }
                loading: root.loading
                error: root.error
                lastUpdatedText: root.lastUpdatedText
                searchPlaceholder: "Filter by route name, path or target..."
                emptyText: root.prefix.length > 0 ? "No route matches that filter." : "No routes published."
                rowsClickable: true
                onRowClicked: (row) => root.openRouteDetails(row.routeId, row)
                onSearchChanged: (text, matchType) => {
                    root.prefix = text
                    root.matchType = matchType
                    // A different list, so back to its first page.
                    root.pageIndex = 0
                    // No re-query: the filter applies to the list already in hand.
                }
                onRefreshRequested: root.refresh()

                contextMenuActions: [
                    {
                        text: "Details",
                        action: function(row) { root.openRouteDetails(row.routeId, row) }
                    },
                    {
                        text: "Edit…",
                        action: function(row) { routeDialog.openForEdit(row) }
                    },
                    {
                        text: "Enable",
                        enabled: function(row) { return !!row && !row.active },
                        action: function(row) { eagClient.enableRoute(row.routeId) }
                    },
                    {
                        text: "Disable",
                        enabled: function(row) { return !!row && row.active },
                        action: function(row) { eagClient.disableRoute(row.routeId) }
                    },
                    {
                        text: "Delete…",
                        action: function(row) { deleteDialog.openFor(row) }
                    }
                ]
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.isAdmin && root.actionNote.length > 0
                text: root.actionNote
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ffb545"
                font.pixelSize: 12
                visible: root.isAdmin && root.listenersError.length > 0
                text: "The gateway's listeners could not be read, so Port and Protocol are empty: "
                      + root.listenersError
            }
        }
    }
}
