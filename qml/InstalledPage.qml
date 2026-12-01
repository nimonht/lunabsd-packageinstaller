// What is installed on this computer (packages that only came along for another one are left out;
// some of the rest is part of the system: Remove says so when it is asked).
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: page
    spacing: 0
    onVisibleChanged: if (visible) header.play()

    readonly property var rows: app.parse(catalog.installed, [])

    PageHeader {
        id: header
        title: "Installed"
        code: "03"
        subtitle: "The programs installed on this computer. What was installed only because another program "
                  + "needs it is not listed; " + catalog.distroName + " Hello's Maintenance page removes what "
                  + "nothing needs any more. Some of these belong to the system and cannot be removed: Remove "
                  + "tells you which."
    }
    Notice {
        visible: !app.helperOk
        Layout.topMargin: 20
        text: app.helperHint
        buttonText: "Check again"
        onButtonClicked: catalog.reload()
    }
    Label {
        Layout.topMargin: 24
        Layout.bottomMargin: 10
        Layout.fillWidth: true
        color: app.cSoft
        font.family: app.fMono
        font.pixelSize: 12
        text: catalog.revision === 0 ? "Reading what is installed..."
              : page.rows.length + (page.rows.length === 1 ? " program" : " programs")
    }
    AppList {
        rows: page.rows
        showTag: false
        empty: catalog.revision === 0 ? ""
               : "Nothing is installed yet besides what other programs need. Find something in " + catalog.distroName + "'s picks or in Search."
    }
}
