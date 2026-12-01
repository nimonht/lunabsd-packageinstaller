// The question before removing: what else would go (a program that needs
// the one removed goes with it), or why it cannot be removed. Opens when
// app.removeName names a package; app.plan is planRemove's answer.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: dlg
    visible: app.removeName !== ""

    readonly property var plan: app.plan
    readonly property string error: plan.error || ""
    readonly property var blocked: plan.protected || []
    readonly property var others: (plan.names || []).filter(function (n) { return n !== app.removeName })
    // "ok": the question; "error": it could not be asked; "protected": the system needs it
    readonly property string mode: error !== "" ? "error" : (blocked.length > 0 ? "protected" : "ok")

    function close() { app.removeName = "" }

    Shortcut {
        sequence: "Esc"
        enabled: dlg.visible
        onActivated: dlg.close()
    }

    Rectangle {
        anchors.fill: parent
        color: app.cInk
        opacity: 0.6
    }
    // (no click beside the card: removing is answered with a button)
    MouseArea {
        anchors.fill: parent
    }

    Panel {
        id: card
        anchors.centerIn: parent
        width: Math.min(620, parent.width - 80)
        title: "Remove"
        tag: app.removeName
        accent: dlg.mode === "ok" ? app.cInk : app.cSignal
        padding: 24

        ColumnLayout {
            width: parent.width
            spacing: 14

            // it could not be asked
            Label {
                visible: dlg.mode === "error"
                Layout.fillWidth: true
                text: "Could not find out what removing " + app.removeName + " would take along."
                color: app.cInk
                font.pixelSize: 17
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
            Label {
                visible: dlg.mode === "error"
                Layout.fillWidth: true
                text: dlg.error
                color: app.cSignal
                wrapMode: Text.Wrap
                lineHeight: 1.15
            }

            // the system needs it
            Label {
                visible: dlg.mode === "protected"
                Layout.fillWidth: true
                text: dlg.blocked.indexOf(app.removeName) >= 0
                      ? app.removeName + " cannot be removed: " + catalog.distroName + " needs it."
                      : app.removeName + " cannot be removed: the system needs " + dlg.blocked.join(", ") + "."
                color: app.cInk
                font.pixelSize: 17
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
            Label {
                visible: dlg.mode === "protected"
                Layout.fillWidth: true
                text: dlg.blocked.indexOf(app.removeName) >= 0
                      ? "It is part of what keeps the computer working, so it stays."
                      : "Removing " + app.removeName + " would take " + (dlg.blocked.length === 1 ? "it" : "them")
                        + " along, and the computer would stop working properly. It stays."
                color: app.cSoft
                wrapMode: Text.Wrap
                lineHeight: 1.15
            }

            // the question
            Label {
                visible: dlg.mode === "ok"
                Layout.fillWidth: true
                text: dlg.others.length === 0
                      ? "Remove " + app.removeName + " from this computer?"
                      : "Removing " + app.removeName + " also removes:"
                color: app.cInk
                font.pixelSize: 17
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
            Flickable {
                id: flick
                visible: dlg.mode === "ok" && dlg.others.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(list.implicitHeight + 16, 190)
                contentWidth: width
                contentHeight: list.implicitHeight + 16
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: LScrollBar {}
                Rectangle {
                    anchors.fill: parent
                    anchors.rightMargin: 12
                    color: app.cBg
                }
                Label {
                    id: list
                    x: 12
                    y: 8
                    width: flick.width - 12 - 24
                    text: dlg.others.join(",  ")
                    color: app.cInk
                    font.family: app.fMono
                    font.pixelSize: 13
                    wrapMode: Text.Wrap
                    lineHeight: 1.3
                }
            }
            Label {
                visible: dlg.mode === "ok"
                Layout.fillWidth: true
                text: (dlg.others.length === 0 ? "" : "They need " + app.removeName + " to work. ")
                      + "Your own files are not touched."
                color: app.cSoft
                wrapMode: Text.Wrap
                lineHeight: 1.15
            }
            Label {
                visible: dlg.mode === "ok" && !app.helperOk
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
                    text: dlg.mode === "ok" ? "Cancel" : "Close"
                    onClicked: dlg.close()
                }
                LButton {
                    visible: dlg.mode === "ok"
                    kind: "danger"
                    text: "Remove"
                    enabled: app.helperOk && !catalog.busy
                    onClicked: app.doRemove()
                }
            }
        }
    }
}
