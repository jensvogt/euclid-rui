import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// Edits one ENS subscription's filter: message attribute names, each with the regular expression
// its value has to match. The dialog only asks - saveRequested() - and the owner reports back by
// closing it or setting errorText.
//
// Whether a pattern compiles is left to the server: it uses Boost's Perl syntax, which accepts
// things JavaScript's RegExp refuses, so checking here would turn away filters that work.
Dialog {
    id: root
    modal: true
    anchors.centerIn: parent
    width: 560
    padding: 28
    topPadding: Density.space(24)
    bottomPadding: Density.space(24)
    standardButtons: Dialog.NoButton

    property string subscriptionErn: ""
    property string targetErn: ""
    property bool saving: false
    property string errorText: ""

    // The server's own limit, see CheckSubscriptionFilter().
    readonly property int maxConditions: 20

    signal saveRequested(string subscriptionErn, var filter)

    function openFor(subscription) {
        root.subscriptionErn = subscription.ern
        root.targetErn = subscription.targetErn
        root.saving = false
        root.errorText = ""
        conditions.clear()
        const filter = subscription.filter || {}
        for (const name of Object.keys(filter).sort())
            conditions.append({ name: name, pattern: filter[name] })
        if (conditions.count === 0) conditions.append({ name: "", pattern: "" })
        root.open()
    }

    function save() {
        if (root.saving) return
        const filter = {}
        for (let i = 0; i < conditions.count; i++) {
            const name = conditions.get(i).name.trim()
            const pattern = conditions.get(i).pattern
            // A row nobody filled in is not a condition.
            if (name.length === 0 && pattern.length === 0) continue
            if (name.length === 0) {
                root.errorText = "The pattern \"" + pattern + "\" has no attribute name."
                return
            }
            // One pattern per attribute is all the server keeps; the second would replace the first.
            if (Object.prototype.hasOwnProperty.call(filter, name)) {
                root.errorText = "The attribute \"" + name + "\" is listed twice."
                return
            }
            filter[name] = pattern
        }
        root.errorText = ""
        root.saving = true
        root.saveRequested(root.subscriptionErn, filter)
    }

    background: Rectangle {
        radius: 16
        color: "#1b1e25"
        border.color: "#2c313c"
        border.width: 1
    }

    ListModel { id: conditions }

    contentItem: Column {
        width: root.availableWidth
        spacing: Density.space(16)

        Column {
            width: parent.width
            spacing: Density.space(4)
            Text { text: "Subscription Filter"; color: "white"; font.pixelSize: 18; font.bold: true }
            Text {
                width: parent.width
                text: root.targetErn
                textFormat: Text.PlainText
                color: "#c4c9d1"
                font.pixelSize: 12
                elide: Text.ElideMiddle
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#9aa1ac"
                font.pixelSize: 12
                text: "A message is delivered only if it has every attribute listed here and each whole "
                      + "value matches its regular expression: \"shop\" does not match \"workshop\", "
                      + "\".*shop\" does. With no attributes listed, every message is delivered."
            }
        }

        Row {
            width: parent.width
            spacing: 10
            visible: conditions.count > 0
            Text { width: (parent.width - 56) * 0.4; text: "Attribute"; color: "#6b7280"; font.pixelSize: 11; font.bold: true }
            Text { width: (parent.width - 56) * 0.6; text: "Regular expression"; color: "#6b7280"; font.pixelSize: 11; font.bold: true }
        }

        ListView {
            id: conditionList
            width: parent.width
            height: Math.min(contentHeight, 240)
            visible: conditions.count > 0
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            // Every row is kept alive: there are at most twenty, and one scrolled away should not
            // lose the cursor somebody left in it.
            cacheBuffer: 2000
            spacing: Density.space(8)
            model: conditions
            ScrollBar.vertical: ScrollBar {}

            // The hints go once a field is in use: Material would float them over its top edge, where
            // the list clips them.
            delegate: Row {
                id: conditionRow
                required property int index
                required property string name
                required property string pattern
                width: conditionList.width
                spacing: 10

                TextField {
                    objectName: "filterName" + conditionRow.index
                    width: (parent.width - 56) * 0.4
                    height: 40
                    placeholderText: text.length === 0 && !activeFocus ? "e.g. region" : ""
                    text: conditionRow.name
                    selectByMouse: true
                    enabled: !root.saving
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onTextEdited: conditions.setProperty(conditionRow.index, "name", text)
                    onAccepted: root.save()
                }
                TextField {
                    objectName: "filterPattern" + conditionRow.index
                    width: (parent.width - 56) * 0.6
                    height: 40
                    placeholderText: text.length === 0 && !activeFocus ? "e.g. eu-.*" : ""
                    text: conditionRow.pattern
                    selectByMouse: true
                    maximumLength: 1024
                    enabled: !root.saving
                    Material.theme: Material.Dark
                    Material.accent: "#4f8cff"
                    onTextEdited: conditions.setProperty(conditionRow.index, "pattern", text)
                    onAccepted: root.save()
                }
                Button {
                    text: "✕"
                    flat: true
                    width: 36
                    height: 40
                    enabled: !root.saving
                    Material.theme: Material.Dark
                    ToolTip.visible: hovered
                    ToolTip.delay: 500
                    ToolTip.text: "Remove this attribute"
                    onClicked: conditions.remove(conditionRow.index)
                }
            }
        }

        Button {
            text: "+ Add attribute"
            flat: true
            enabled: !root.saving && conditions.count < root.maxConditions
            Material.theme: Material.Dark
            onClicked: {
                conditions.append({ name: "", pattern: "" })
                conditionList.positionViewAtEnd()
            }
        }

        Text {
            width: parent.width
            text: root.errorText
            textFormat: Text.PlainText
            visible: text.length > 0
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
                onClicked: root.close()
            }

            BusyIndicator {
                running: root.saving
                visible: root.saving
                width: 22
                height: 22
                anchors.right: saveButton.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
            }

            Button {
                id: saveButton
                text: "Save"
                highlighted: true
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                Material.theme: Material.Dark
                Material.accent: "#4f8cff"
                enabled: !root.saving
                onClicked: root.save()
            }
        }
    }
}
