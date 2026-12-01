// One package in a list: its name, one line about it, the version and size
// on the right, and the button (Install, or Remove when it is installed).
// Choosing the row opens the details.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: row
    property string pkg: ""
    property string title: ""
    property string text: ""
    property string version: ""
    property string sizeText: ""
    property bool installed: false
    property bool available: true
    property bool divider: true
    property bool showTag: true
    signal clicked()
    signal installClicked()
    signal removeClicked()

    readonly property bool hot: area.containsMouse
    // the button works when the helper is there and nothing else runs
    readonly property bool canAct: app.helperOk && !catalog.busy

    implicitHeight: Math.max(66, content.implicitHeight + 24)
    implicitWidth: 320
    activeFocusOnTab: true
    Keys.onSpacePressed: row.clicked()
    Keys.onReturnPressed: row.clicked()

    Rectangle {
        anchors.fill: parent
        color: app.cWeak
        opacity: row.hot ? 0.45 : 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
    }
    Rectangle {
        visible: row.activeFocus
        anchors.fill: parent
        anchors.margins: 1
        color: "transparent"
        border.width: 1
        border.color: app.cInk
    }
    Rectangle {
        visible: row.divider
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        height: 1
        color: app.cWeak
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { row.forceActiveFocus(); row.clicked() }
    }

    RowLayout {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        spacing: 16

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Label {
                    Layout.fillWidth: true
                    text: row.title
                    color: app.cInk
                    font.pixelSize: 16
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
                Rectangle {
                    visible: row.installed && row.showTag
                    implicitWidth: tagLabel.implicitWidth + 14
                    implicitHeight: 20
                    color: "transparent"
                    border.width: 1
                    border.color: app.cInk
                    Label {
                        id: tagLabel
                        anchors.centerIn: parent
                        text: "Installed"
                        color: app.cInk
                        font.family: app.fMono
                        font.pixelSize: 11
                        font.letterSpacing: 1
                        font.capitalization: Font.AllUppercase
                    }
                }
            }
            Label {
                visible: row.text !== ""
                Layout.fillWidth: true
                text: row.text
                color: app.cSoft
                font.pixelSize: 14
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                lineHeight: 1.1
            }
            Label {
                visible: !row.available
                text: "Not available on this system"
                color: app.cOchre
                font.pixelSize: 13
            }
        }
        ColumnLayout {
            Layout.preferredWidth: 132
            Layout.maximumWidth: 132
            spacing: 2
            Label {
                Layout.fillWidth: true
                visible: row.version !== ""
                text: row.version
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                color: app.cSoft
                font.family: app.fMono
                font.pixelSize: 12
            }
            Label {
                Layout.fillWidth: true
                visible: row.sizeText !== ""
                text: row.sizeText
                horizontalAlignment: Text.AlignRight
                color: app.cDisabled
                font.family: app.fMono
                font.pixelSize: 12
            }
        }
        LButton {
            Layout.alignment: Qt.AlignVCenter
            implicitHeight: 36
            implicitWidth: 124
            kind: row.installed ? "plain" : "primary"
            text: row.installed ? "Remove" : "Install"
            enabled: row.canAct && (row.installed || row.available)
            onClicked: row.installed ? row.removeClicked() : row.installClicked()
        }
    }
}
