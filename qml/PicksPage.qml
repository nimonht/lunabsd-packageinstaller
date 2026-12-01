// LunaBSD's picks: the programs most people want, by kind (data/apps.toml).
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: page
    spacing: 0
    onVisibleChanged: if (visible) header.play()

    // The categories and their picks (what is shown) are read again only when the
    // list itself changes; what changes with every reading (available, installed,
    // version, size) goes through `live`, so the page keeps its place after an install.
    property string shape: ""
    property var cats: []
    property var live: ({})
    function refresh() {
        var c = app.parse(catalog.featured, [])
        var key = JSON.stringify(c.map(function (cat) {
            return [cat.title, cat.apps.map(function (a) { return [a.pkg, a.title, a.text] })]
        }))
        if (key !== page.shape) {
            page.shape = key
            page.cats = c
        }
        var m = {}
        c.forEach(function (cat) { cat.apps.forEach(function (a) { m[a.pkg] = a }) })
        page.live = m
    }
    Component.onCompleted: page.refresh()
    Connections {
        target: catalog
        function onFeaturedChanged() { page.refresh() }
    }

    PageHeader {
        id: header
        title: catalog.distroName + "'s picks"
        code: "01"
        subtitle: "Programs for everyday things, picked by the " + catalog.distroName
                  + " team. Choose Install: it asks for your password, and the progress shows at the bottom."
    }
    Notice {
        visible: app.noList
        Layout.topMargin: 20
        title: "The software list has not been downloaded yet"
        text: "This computer does not know yet what it can install. Update the system first (open "
              + catalog.distroName + " Hello and choose “Update the system”), or in a terminal: "
              + "doas pkg update. Then choose Check again (or come back to this window: it looks again by itself)."
        buttonText: "Check again"
        onButtonClicked: catalog.reload()
    }
    Notice {
        visible: !app.helperOk
        Layout.topMargin: 12
        text: app.helperHint
        buttonText: "Check again"
        onButtonClicked: catalog.reload()
    }
    Label {
        visible: catalog.revision === 0
        Layout.topMargin: 24
        text: "Reading the software list..."
        color: app.cSoft
    }
    Flickable {
        id: flick
        visible: catalog.revision > 0 && !app.noList
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.topMargin: 24
        contentWidth: width
        contentHeight: column.implicitHeight + 12
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: LScrollBar {}

        ColumnLayout {
            id: column
            width: flick.width - 14
            spacing: 22
            Repeater {
                model: page.cats
                delegate: Panel {
                    id: catPanel
                    required property var modelData
                    Layout.fillWidth: true
                    title: modelData.title
                    tag: modelData.apps.length + (modelData.apps.length === 1 ? " program" : " programs")
                    padding: 6
                    ColumnLayout {
                        width: parent.width
                        spacing: 0
                        Repeater {
                            model: modelData.apps
                            delegate: AppRow {
                                required property var modelData
                                required property int index
                                readonly property var now: page.live[modelData.pkg] || modelData
                                Layout.fillWidth: true
                                pkg: modelData.pkg
                                title: modelData.title
                                text: modelData.text
                                version: now.version
                                sizeText: now.sizeText
                                installed: now.installed
                                available: now.available
                                divider: index < catPanel.modelData.apps.length - 1
                                onClicked: app.openDetails(modelData.pkg)
                                onInstallClicked: app.install(modelData.pkg)
                                onRemoveClicked: app.askRemove(modelData.pkg)
                            }
                        }
                    }
                }
            }
        }
    }
}
