// A page in the band on the left: a number and a name; the current one is
// paper on ink. check: true makes it an on/off switch ("Show at start").
import QtQuick
import QtQuick.Controls

Item {
    id: n
    property string text: ""
    property int number: 0
    property bool current: false
    property bool check: false
    signal clicked()

    readonly property bool hot: area.containsMouse
    implicitHeight: 40
    activeFocusOnTab: true
    Keys.onSpacePressed: n.clicked()
    Keys.onReturnPressed: n.clicked()

    Rectangle {
        anchors.fill: parent
        color: app.cPaper
        opacity: n.current && !n.check ? 1 : (n.hot ? 0.12 : 0)
    }
    Rectangle {
        visible: n.activeFocus
        anchors.fill: parent
        color: "transparent"
        border.width: 1
        border.color: app.cPaper
    }
    Rectangle {
        // the switch's square: filled when on
        visible: n.check
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 12
        height: 12
        color: n.current ? app.cPaper : "transparent"
        border.width: 1
        border.color: app.cPaper
    }
    Label {
        visible: !n.check
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        text: (n.number < 10 ? "0" : "") + n.number
        color: n.current ? app.cInk : app.cWeak
        font.family: app.fMono
        font.pixelSize: 11
    }
    Label {
        x: 40
        anchors.verticalCenter: parent.verticalCenter
        text: n.text
        color: n.current && !n.check ? app.cInk : app.cPaper
        font.pixelSize: 13
        font.weight: Font.Medium
        font.letterSpacing: 2
        font.capitalization: Font.AllUppercase
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: n.clicked()
    }
}
