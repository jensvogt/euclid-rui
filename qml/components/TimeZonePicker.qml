import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// Picks an IANA time zone. Looks like a combo box, but opens a list with a search field above it:
// there are several hundred zones, too many to scroll through.
ComboBox {
    id: root

    // The chosen zone's id, or empty for the computer's own.
    property string timeZone: ""
    property var timeZones: []

    signal timeZonePicked(string timeZone)

    readonly property string systemLabel: "System default"

    // The empty id stands for the system's zone, and is offered whatever is searched for as long as
    // its label matches too.
    readonly property var matches: {
        // "new york" finds America/New_York.
        const needle = searchField.text.trim().toLowerCase().replace(/ /g, "_")
        const found = root.timeZones.filter(z => z.toLowerCase().indexOf(needle) >= 0)
        return root.systemLabel.toLowerCase().replace(/ /g, "_").indexOf(needle) >= 0 ? [""].concat(found) : found
    }

    function openList() {
        searchField.text = ""
        list.open()
    }

    function pick(zone) {
        list.close()
        root.timeZonePicked(zone)
    }

    displayText: root.timeZone.length > 0 ? root.timeZone : root.systemLabel
    Material.theme: Material.Dark
    Material.accent: "#4f8cff"

    // The combo box's own popup is never used: everything that would open it opens the list.
    Keys.onPressed: (event) => {
        if ([Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Down, Qt.Key_Up].indexOf(event.key) < 0) return
        root.openList()
        event.accepted = true
    }
    MouseArea {
        anchors.fill: parent
        onClicked: root.openList()
    }

    Popup {
        id: list
        y: root.height
        width: root.width
        height: 340
        margins: 8
        padding: 10
        focus: true
        Material.theme: Material.Dark
        Material.accent: "#4f8cff"
        background: Rectangle {
            radius: 8
            color: "#1b1e25"
            border.color: "#2c313c"
            border.width: 1
        }
        onOpened: {
            searchField.forceActiveFocus()
            zoneList.currentIndex = Math.max(0, root.matches.indexOf(root.timeZone))
            zoneList.positionViewAtIndex(zoneList.currentIndex, ListView.Center)
        }

        contentItem: Item {
            TextField {
                id: searchField
                objectName: "timeZoneSearch"
                anchors.left: parent.left
                anchors.right: parent.right
                height: 40
                placeholderText: activeFocus ? "" : "Search"
                rightPadding: clearSearch.width + 14
                onTextEdited: zoneList.currentIndex = 0
                Keys.onDownPressed: zoneList.incrementCurrentIndex()
                Keys.onUpPressed: zoneList.decrementCurrentIndex()
                onAccepted: {
                    if (zoneList.currentIndex >= 0 && zoneList.currentIndex < root.matches.length)
                        root.pick(root.matches[zoneList.currentIndex])
                }
                ClearButton {
                    id: clearSearch
                    field: searchField
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            ListView {
                id: zoneList
                anchors.top: searchField.bottom
                anchors.topMargin: 8
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.matches
                ScrollBar.vertical: ScrollBar {}

                delegate: Rectangle {
                    id: zoneRow
                    required property int index
                    required property string modelData
                    objectName: "timeZone:" + modelData
                    width: zoneList.width
                    height: 32
                    radius: 6
                    color: zoneArea.containsMouse || zoneList.currentIndex === index ? "#262b35" : "transparent"
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: zoneRow.modelData.length > 0 ? zoneRow.modelData : root.systemLabel
                        color: zoneRow.modelData === root.timeZone ? "#4f8cff" : "#c4c9d1"
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: zoneArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pick(zoneRow.modelData)
                    }
                }
            }

            Text {
                anchors.centerIn: zoneList
                visible: root.matches.length === 0
                text: "No time zone matches that."
                color: "#9aa1ac"
                font.pixelSize: 12
            }
        }
    }
}
