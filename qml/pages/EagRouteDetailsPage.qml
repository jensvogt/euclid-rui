import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "../components"

// One published path: what it answers for, and what answers it.
//
// The route carries no address for the application - the gateway looks its instances up in the
// module registry when a request arrives, because the pool's ports are handed out at spawn time and
// change as it scales. So this page says which application, not where it is.
//
// A route may name a euclid module and one action on it instead of an application, which is the way
// in for something outside that needs euclid itself - a browser signing in, most of all. The two
// are mutually exclusive, so the tile below shows whichever one this route is.
Item {
    id: root
    property bool loggedIn: false
    property string namespaceName: ""
    property string routeId: ""
    property var details: ({})

    signal back()

    function detail(key, fallback) {
        return root.details && root.details[key] !== undefined ? root.details[key] : fallback
    }

    readonly property bool active: !!detail("active", false)
    readonly property string path: String(detail("path", "—"))
    // What the editor starts from, which is not the same string: the display falls back to "—" for
    // a route that has not been read yet, and that is not a path anybody should be handed to edit.
    readonly property string currentPath: String(detail("path", ""))
    readonly property string applicationId: String(detail("applicationId", "—"))
    readonly property string moduleTarget: String(detail("moduleTarget", ""))
    readonly property string moduleAction: String(detail("moduleAction", ""))
    // Which of the two kinds this is. Exactly one is ever set - see Entity::EAG::Route.
    readonly property bool moduleRoute: root.moduleTarget.length > 0
    readonly property string targetText: root.moduleRoute
        ? root.moduleTarget.toUpperCase() + " · " + root.moduleAction : root.applicationId
    readonly property string authentication: String(detail("authentication", "NONE"))
    // Seconds, or 0 for the gateway's own backend-timeout - see Entity::EAG::Route::timeout.
    readonly property int timeoutSeconds: Number(detail("timeout", 0)) || 0
    readonly property var methods: detail("methods", [])
    readonly property var allowedSources: detail("allowedSources", [])
    readonly property string allowedSourcesText: !root.allowedSources || root.allowedSources.length === 0
                                                 ? "anywhere" : root.allowedSources.join(", ")
    readonly property string methodsText: !root.methods || root.methods.length === 0 ? "ALL" : root.methods.join(", ")

    property string actionNote: ""
    property string error: ""

    // A route has no port or protocol of its own: those belong to the gateway's listeners, and what
    // this route is reachable on is whichever of them carry it. Kept apart from root.error - the
    // route reads fine whether or not the listeners can be asked for.
    property var listeners: []
    property string listenersError: ""

    // The rule RouteTable::matchIn applies: a listener bound to a namespace carries that namespace's
    // routes and those that name none, and one bound to nothing carries every route there is.
    readonly property var routeListeners: {
        const routeNamespace = String(root.detail("namespace", ""))
        return root.listeners.filter(function (listener) {
            const listenerNamespace = String(listener["namespace"] || "")
            return listenerNamespace.length === 0 || routeNamespace.length === 0
                   || listenerNamespace === routeNamespace
        }).sort((a, b) => Number(a.port) - Number(b.port))
    }

    readonly property string servedOnText: root.routeListeners.length === 0 ? "—"
        : root.routeListeners.map(l => String(l.port) + " · " + String(l.protocol).toUpperCase()).join(", ")

    // Configured but not bound: the port was taken, or an HTTPS one's certificate would not load.
    readonly property bool servedOnBoundPort: root.routeListeners.some(l => l.serving)

    // The applications the edit form may point this route at. Read here rather than carried in:
    // EAP's listing is a separate call from anything about routes, and the form cannot offer a
    // choice it has not been given.
    property var applicationChoices: []

    function refresh() {
        if (!root.loggedIn || root.routeId.length === 0)
            return
        eagClient.fetchRoute(root.routeId)
        eagClient.fetchListeners()
        eapClient.fetchApplications("")
    }

    onVisibleChanged: if (visible) refresh()
    onRouteIdChanged: if (visible) refresh()

    Connections {
        target: eagClient
        function onRouteLoaded(routeId, route) {
            if (routeId !== root.routeId) return
            root.details = route
            root.error = ""
        }
        function onRouteUpdated(routeId, route) {
            if (routeId !== root.routeId) return
            root.details = route
            // Which update this was: the enable/disable buttons and the path dialog both come back
            // through update-route, and "Route is being served again" is not what a path change
            // did. Only one of the two can be outstanding - the dialog is modal.
            if (routeDialog.saving) {
                routeDialog.saving = false
                routeDialog.close()
                root.actionNote = "Saved. Now published at " + route.path + ", "
                        + (!route.methods || route.methods.length === 0 ? "every method" : route.methods.join("/"))
                        + ". The gateway re-reads its routes every few seconds, so the change is not instant - and "
                        + "a path that is no longer served answers 404 from then on."
                return
            }
            root.actionNote = route.active ? "Route is being served again." : "Route taken out of service."
        }
        function onRouteUpdateFailed(message) {
            if (routeDialog.saving) {
                routeDialog.saving = false
                // In the dialog, where the fields it is about are: this is where the server's
                // refusal for a path and method pair another route already carries lands, and it
                // names that route.
                routeDialog.errorText = message
                return
            }
            root.error = message
        }
        function onRoutesFailed(message) {
            root.error = message
        }
        function onRouteDeleteFailed(message) {
            root.error = message
        }
        function onRouteDeleted(routeId) {
            // Nothing left to show; the list is where a deleted route's absence makes sense.
            if (routeId === root.routeId) root.back()
        }
        function onListenersLoaded(list, total, serving) {
            root.listenersError = ""
            root.listeners = list
        }
        function onListenersFailed(message) {
            root.listeners = []
            root.listenersError = message
        }
    }

    Connections {
        target: eapClient
        function onApplicationsLoaded(list, total) {
            root.applicationChoices = list.map(a => a.applicationId)
        }
        // Left as it was on purpose: an application listing this page could not read is not this
        // route's error, and the form still edits everything that does not name one.
        function onApplicationsFailed(message) {}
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
                leaf: root.routeId
            }

            Item {
                width: parent.width
                height: sectionHeader.implicitHeight

                SectionHeader {
                    id: sectionHeader
                    title: root.routeId
                    subtitle: "Published by the API gateway in the " + root.namespaceName + " namespace."
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: sectionHeader.verticalCenter
                    spacing: 8

                    Button {
                        text: root.active ? "Disable" : "Enable"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: root.active ? "#ffb545" : "#4cd97b"
                        onClicked: root.active ? eagClient.disableRoute(root.routeId)
                                               : eagClient.enableRoute(root.routeId)
                    }
                    Button {
                        text: "Delete"
                        flat: true
                        Material.theme: Material.Dark
                        Material.accent: "#ff6b6b"
                        onClicked: deleteDialog.open()
                    }
                }
            }

            Flow {
                width: parent.width
                spacing: 18

                StatCard {
                    title: "State"
                    value: root.active ? "SERVED" : "DISABLED"
                    trend: root.active ? "answering requests" : "out of service, definition kept"
                    trendUp: root.active
                    accent: root.active ? "#4cd97b" : "#9aa1ac"
                }
                StatCard {
                    title: root.moduleRoute ? "Module" : "Application"
                    value: root.moduleRoute ? root.moduleTarget.toUpperCase() : root.applicationId
                    trend: root.moduleRoute ? "action: " + root.moduleAction : "application pool"
                    trendUp: true
                    accent: root.moduleRoute ? "#c56bff" : "#4f8cff"
                }
                // No card for the methods: a route naming most of the seven runs the list past the
                // width of a card, and it is already in the routing tile below, where it has the
                // room. The cards are for what a route is, not for everything it holds.
                StatCard {
                    title: "Authentication"
                    value: root.authentication
                    // The public case is the one worth a second look, so it is the one coloured.
                    trend: root.authentication === "EUCLID" ? "checked by the gateway" : "forwarded as it arrives"
                    trendUp: root.authentication === "EUCLID"
                    accent: root.authentication === "EUCLID" ? "#4cd97b" : "#ffb545"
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

                        DetailField { width: (identityCol.width - 48) / 3; label: "Account ID"; value: root.detail("accountId", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Region"; value: root.detail("region", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Namespace"; value: root.detail("namespace", "—") }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Created"; value: DateFormat.format(root.detail("created", "")) }
                        DetailField { width: (identityCol.width - 48) / 3; label: "Modified"; value: DateFormat.format(root.detail("modified", "")) }
                    }

                    DetailField { width: identityCol.width; label: "Route name"; value: root.routeId; copyable: true }
                    DetailField { width: identityCol.width; label: "Route ERN"; value: root.detail("ern", "—"); copyable: true }
                }
            }

            Rectangle {
                width: parent.width
                height: routingCol.implicitHeight + 40
                radius: 14
                color: "#20242e"
                border.color: "#2c313c"
                border.width: 1

                Column {
                    id: routingCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    spacing: Density.space(14)

                    Item {
                        width: parent.width
                        height: routingHeader.implicitHeight

                        Text {
                            id: routingHeader
                            text: "Routing"
                            color: "white"
                            font.pixelSize: 15
                            font.bold: true
                        }

                        Button {
                            text: "Edit…"
                            flat: true
                            anchors.right: parent.right
                            anchors.verticalCenter: routingHeader.verticalCenter
                            Material.theme: Material.Dark
                            Material.accent: "#4f8cff"
                            // The route as it was last read, which is what the form fills itself
                            // in from - it takes a row, and this page's details snapshot is one.
                            onClicked: routeDialog.openForEdit(root.details)
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: "#6b7280"
                        font.pixelSize: 11
                        text: "The path is matched as a prefix, so everything beneath it is carried by this route. "
                              + "Where another route also matches, the longer path wins - which is how a narrower "
                              + "path can be carved out of this one later without either being rewritten."
                    }

                    DetailField { width: routingCol.width; label: "Path"; value: root.path; copyable: true }

                    Grid {
                        width: parent.width
                        columns: 3
                        columnSpacing: 24
                        rowSpacing: Density.space(16)

                        DetailField {
                            width: (routingCol.width - 48) / 3
                            // Named for what it actually is, rather than "Target" for both: an
                            // application pool and a module action are reached in different ways.
                            label: root.moduleRoute ? "Euclid module" : "Application"
                            value: root.targetText
                            copyable: true
                        }
                        DetailField { width: (routingCol.width - 48) / 3; label: "Methods"; value: root.methodsText }
                        DetailField { width: (routingCol.width - 48) / 3; label: "Authentication"; value: root.authentication }
                        DetailField {
                            width: (routingCol.width - 48) / 3
                            // Port and protocol together: on their own neither says where this path
                            // is answered, and a gateway with both an HTTP and an HTTPS port answers
                            // it on both.
                            label: "Served on"
                            value: root.servedOnText
                        }
                        DetailField {
                            width: (routingCol.width - 48) / 3
                            label: "Backend timeout"
                            // A zero is the gateway's default rather than "no timeout", and the two
                            // read very differently to somebody deciding whether a slow route is
                            // being cut off here or further in.
                            value: root.timeoutSeconds > 0
                                   ? root.timeoutSeconds + " s"
                                   : "gateway default"
                        }
                        DetailField {
                            width: (routingCol.width - 48) / 3
                            // Everybody else is refused with 403 by the gateway, before the
                            // request reaches the application or any authentication.
                            label: "Allowed sources"
                            value: root.allowedSourcesText
                            copyable: root.allowedSources.length > 0
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.listenersError.length === 0 && root.routeListeners.length === 0
                        text: "No listener carries this route: the gateway serves no port for its namespace, so the "
                              + "path is published and nothing can reach it."
                        color: "#e0a458"
                        font.pixelSize: 11
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.routeListeners.length > 0 && !root.servedOnBoundPort
                        text: "⚠ The port this route is served on is configured but not bound - it was taken, or an "
                              + "HTTPS one's certificate would not load. The listeners page says which."
                        color: "#e0a458"
                        font.pixelSize: 11
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.listenersError.length > 0
                        text: "The gateway's listeners could not be read, so \"Served on\" is empty: " + root.listenersError
                        color: "#ffb545"
                        font.pixelSize: 11
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.moduleRoute
                        text: "This route reaches euclid itself rather than an application: the request is forwarded "
                              + "to euclid's own gateway as \"" + root.moduleAction + "\" on the " + root.moduleTarget.toUpperCase()
                              + " module. One action per route, so nothing else that module can do is published here."
                        color: "#9aa1ac"
                        font.pixelSize: 11
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        visible: root.authentication === "NONE"
                        text: "⚠ NONE means the gateway forwards requests as they arrive. Whatever this path reaches "
                              + "is as public as the gateway is, unless the application checks credentials itself."
                        color: "#e0a458"
                        font.pixelSize: 11
                    }
                }
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#4cd97b"
                font.pixelSize: 12
                visible: root.actionNote.length > 0 && root.error.length === 0
                text: root.actionNote
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#ff6b6b"
                font.pixelSize: 12
                visible: root.error.length > 0
                text: root.error
            }
        }
    }

    // The whole route, not one field of it: the same form the route list creates and edits with,
    // so there is one set of rules about what a route may be rather than two. Note that a port is
    // not among them - see the dialog, and "Served on" above.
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
                text: "\"" + root.routeId + "\" serves " + root.path + ". Deleting it stops the gateway "
                      + "answering that path at all - callers get a 404. The application behind it keeps running. "
                      + "To stop serving it for a while and put it back exactly as it was, disable it instead."
                color: "#c4c9d1"
                font.pixelSize: 12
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
                            eagClient.deleteRoute(root.routeId)
                            deleteDialog.close()
                        }
                    }
                }
            }
        }
    }
}
