// A few plain lines on paper, with a bar down the left edge: what is
// missing (the software list, the helper) and what to do about it.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: n
    property string title: ""
    property string text: ""
    property color accent: app.cOchre
    // an optional button below the text (the pages use "Check again": read the list again)
    property string buttonText: ""
    signal buttonClicked()

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + 28
    implicitWidth: 320

    Rectangle {
        anchors.fill: parent
        color: app.cPaper
    }
    Rectangle {
        width: 5
        height: parent.height
        color: n.accent
    }
    ColumnLayout {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 24
        anchors.rightMargin: 18
        spacing: 4
        Label {
            visible: n.title !== ""
            Layout.fillWidth: true
            text: n.title
            color: n.accent
            font.pixelSize: 15
            font.weight: Font.Medium
            wrapMode: Text.Wrap
        }
        Label {
            visible: n.text !== ""
            Layout.fillWidth: true
            text: n.text
            color: app.cInk
            font.pixelSize: 14
            wrapMode: Text.Wrap
            lineHeight: 1.15
        }
        LButton {
            visible: n.buttonText !== ""
            Layout.topMargin: 8
            text: n.buttonText
            enabled: !catalog.loading
            onClicked: n.buttonClicked()
        }
    }
}
