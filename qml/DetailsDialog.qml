// One package, in a card over the page: what it is, its size, its website,
// and Install or Remove. Opens when app.detailsName names a package.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: dlg
    visible: app.detailsName !== ""

    // asked again after every reload: installed or not may have changed
    readonly property var info: app.detailsName !== "" && catalog.revision >= 0
                                ? app.parse(catalog.details(app.detailsName), ({})) : ({})
    readonly property bool canAct: app.helperOk && !catalog.busy
    // a metaport (a few hundred bytes of its own) has no size to show
    // only a web page is opened from here (the list's WWW field is free text: no file:, ssh: ...)
    readonly property bool webLink: /^https?:\/\/[^\s]+$/i.test(dlg.info.www || "")
    readonly property bool hasSize: dlg.info.available === true && (dlg.info.sizeText || "") !== ""

    function close() { app.detailsName = "" }

    Shortcut {
        sequence: "Esc"
        enabled: dlg.visible
        onActivated: dlg.close()
    }

    // the page dims; a click beside the card closes it
    Rectangle {
        anchors.fill: parent
        color: app.cInk
        opacity: 0.6
    }
    MouseArea {
        anchors.fill: parent
        onClicked: dlg.close()
    }

    Panel {
        id: card
        anchors.centerIn: parent
        width: Math.min(700, parent.width - 80)
        title: dlg.info.name || ""
        tag: dlg.info.category || ""
        padding: 24

        ColumnLayout {
            width: parent.width
            spacing: 14

            Label {
                Layout.fillWidth: true
                text: dlg.info.comment || (dlg.info.available === false ? "Not in the software list of this computer." : "")
                color: app.cInk
                font.pixelSize: 18
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
            Flickable {
                id: flick
                visible: (dlg.info.description || "") !== ""
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(desc.implicitHeight, 170)
                contentWidth: width
                contentHeight: desc.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: LScrollBar {}
                Label {
                    id: desc
                    width: flick.width - 16
                    text: dlg.info.description || ""
                    color: app.cSoft
                    font.pixelSize: 14
                    wrapMode: Text.Wrap
                    lineHeight: 1.15
                }
            }
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: app.cWeak
            }
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 20
                rowSpacing: 6

                Label { text: "Status"; color: app.cSoft; font.family: app.fMono; font.pixelSize: 12; font.capitalization: Font.AllUppercase; font.letterSpacing: 1 }
                Label {
                    Layout.fillWidth: true
                    text: dlg.info.installed ? "Installed, version " + dlg.info.installedVersion
                                               + (dlg.info.automatic ? " (came along with another program)" : "")
                          : (dlg.info.available ? "Not installed" : "Not available on this system")
                    color: dlg.info.available || dlg.info.installed ? app.cInk : app.cOchre
                    wrapMode: Text.Wrap
                }
                Label { visible: dlg.info.available === true; text: "Version"; color: app.cSoft; font.family: app.fMono; font.pixelSize: 12; font.capitalization: Font.AllUppercase; font.letterSpacing: 1 }
                Label { visible: dlg.info.available === true; Layout.fillWidth: true; text: dlg.info.version || ""; color: app.cInk; font.family: app.fMono; font.pixelSize: 13 }
                Label { visible: dlg.hasSize; text: "Size"; color: app.cSoft; font.family: app.fMono; font.pixelSize: 12; font.capitalization: Font.AllUppercase; font.letterSpacing: 1 }
                Label { visible: dlg.hasSize; Layout.fillWidth: true; text: (dlg.info.sizeText || "") + ", the program itself (what it needs comes on top)"; color: app.cInk; wrapMode: Text.Wrap }
                Label { visible: (dlg.info.www || "") !== ""; text: "Website"; color: app.cSoft; font.family: app.fMono; font.pixelSize: 12; font.capitalization: Font.AllUppercase; font.letterSpacing: 1 }
                Label {
                    visible: (dlg.info.www || "") !== ""
                    Layout.fillWidth: true
                    text: dlg.info.www || ""
                    color: app.cInk
                    font.underline: dlg.webLink
                    elide: Text.ElideMiddle
                    MouseArea {
                        anchors.fill: parent
                        enabled: dlg.webLink
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Qt.openUrlExternally(dlg.info.www)
                    }
                }
            }
            Label {
                visible: !app.helperOk
                Layout.fillWidth: true
                text: app.helperHint
                color: app.cOchre
                font.pixelSize: 13
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: 14
                Item { Layout.fillWidth: true }
                LButton {
                    text: "Close"
                    onClicked: dlg.close()
                }
                LButton {
                    visible: dlg.info.installed === true
                    text: "Remove"
                    enabled: dlg.canAct
                    onClicked: app.askRemove(dlg.info.name)
                }
                LButton {
                    visible: dlg.info.installed !== true
                    kind: "primary"
                    text: "Install"
                    enabled: dlg.canAct && dlg.info.available === true
                    onClicked: app.install(dlg.info.name)
                }
            }
        }
    }
    // (the card swallows clicks; the dim area around it closes)
    MouseArea {
        anchors.fill: card
    }
}
