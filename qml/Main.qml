// LunaBSD's software installer: a window with a band on the left (the
// pages) and the page on the right; at the bottom, what runs now or how the
// last action went. The look is Hello's and the installer's: the same
// colours, type and components (LButton, Panel, PageHeader, MenuRow read
// them from `app`).
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lunabsd.packageinstaller

ApplicationWindow {
    id: app
    width: 1060
    height: 700
    minimumWidth: 900
    minimumHeight: 600
    visible: true
    title: catalog.distroName + " Software"
    color: cBg
    font.family: fSans
    font.pixelSize: 15

    readonly property color cBg: "#D1CDB7"        // parchment
    readonly property color cGrid: "#CAC5AE"
    readonly property color cPaper: "#DCD8C0"     // raised surfaces; text on ink
    readonly property color cWeak: "#BAB5A1"      // shadows, washes
    readonly property color cDisabled: "#8F8A76"
    readonly property color cSoft: "#58544A"      // secondary text
    readonly property color cInk: "#454138"       // text, bands, rules
    readonly property color cSignal: "#8A3322"    // errors
    readonly property color cOchre: "#5E4A1C"     // limitations
    readonly property string fSans: "IBM Plex Sans"
    readonly property string fMono: "IBM Plex Mono"

    property int page: 0
    readonly property var pages: [catalog.distroName + "'s picks", "Search", "Installed"]
    property string notice: ""     // how the last action went
    property bool noticeBad: false
    property string detailsName: "" // the package whose details are open
    property string removeName: ""  // the package being asked about
    property var plan: ({ names: [], protected: [], error: "" })
    property bool closeAsked: false // the window was closed while an action runs (the first time is refused)
    property double readAt: 0       // when the list was last read (ms)

    // changes are asked of root only through the helper
    readonly property bool helperOk: catalog.revision >= 0 && catalog.helperAvailable()
    // read the list once and found nothing: the repositories' list is not downloaded
    readonly property bool noList: catalog.revision > 0 && !catalog.loading && catalog.total === 0
    readonly property string helperHint: "Installing and removing needs " + catalog.distroName
                                         + "'s helper. In a terminal: doas pkg install lunabsd-helper"

    function parse(text, fallback) {
        try {
            return JSON.parse(text)
        } catch (e) {
            return fallback
        }
    }

    function openDetails(name) {
        app.removeName = ""
        app.detailsName = name
    }
    function install(name) {
        app.detailsName = ""
        app.notice = ""
        catalog.install(name)
    }
    // what removing NAME takes along comes first (as the user, no password)
    function askRemove(name) {
        showRemove(name, app.parse(catalog.planRemove(name), { names: [], protected: [],
                                                                  error: "The answer could not be read." }))
    }
    function showRemove(name, plan) {
        app.detailsName = ""
        app.plan = plan
        app.removeName = name
    }
    function doRemove() {
        // the dialog offers Remove only when the plan is clear; the same rule again here
        if (app.plan.error !== "" || app.plan.protected.length > 0 || app.plan.names.length === 0)
            return
        var names = app.plan.names
        app.removeName = ""
        app.notice = ""
        catalog.remove(JSON.stringify(names))
    }

    // Back from a terminal (where the user ran doas pkg update, or installed something): read the
    // list again, so the notices and the pages follow without a restart. Not while an action runs,
    // not twice within two seconds, not while screenshots are made.
    onActiveChanged: {
        if (active && catalog.shots === "" && !catalog.busy && !catalog.loading && catalog.revision > 0
                && Date.now() - app.readAt > 2000)
            catalog.reload()
    }
    // Closing the window while an install or remove runs would cut it off halfway: the first
    // try is refused with a line in the bottom strip, a second one within 8 seconds goes through.
    onClosing: (close) => {
        if (catalog.busy && !app.closeAsked) {
            close.accepted = false
            app.closeAsked = true
            closeTimer.restart()
        }
    }
    Timer {
        id: closeTimer
        interval: 8000
        onTriggered: app.closeAsked = false
    }

    Catalog {
        id: catalog
        onRevisionChanged: app.readAt = Date.now()
        onBusyChanged: app.closeAsked = false
        onActionFinished: (code, message) => {
            app.notice = message
            app.noticeBad = code !== 0
        }
        Component.onCompleted: reload()
    }

    // the parchment as an item of its own: the window's colour is not part of a grab
    Rectangle {
        id: frame
        anchors.fill: parent
        color: app.cBg

        RowLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.fillHeight: true
                Layout.preferredWidth: 250
                color: app.cInk

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 26
                    spacing: 4

                    Label {
                        text: catalog.distroName
                        color: app.cPaper
                        font.pixelSize: 28
                        font.weight: Font.Light
                        font.letterSpacing: 5
                        font.capitalization: Font.AllUppercase
                    }
                    Label {
                        text: "Software"
                        color: app.cWeak
                        font.family: app.fMono
                        font.pixelSize: 12
                        font.letterSpacing: 2
                        Layout.bottomMargin: 30
                    }
                    Repeater {
                        model: app.pages
                        delegate: NavItem {
                            required property int index
                            required property string modelData
                            Layout.fillWidth: true
                            text: modelData
                            number: index + 1
                            current: app.page === index
                            onClicked: app.page = index
                        }
                    }
                    Item { Layout.fillHeight: true }
                    Label {
                        Layout.fillWidth: true
                        visible: catalog.total > 0
                        text: catalog.total + " packages to choose from"
                        color: app.cWeak
                        font.family: app.fMono
                        font.pixelSize: 11
                        wrapMode: Text.Wrap
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                StackLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: 44
                    currentIndex: app.page
                    PicksPage { id: picksPage }
                    SearchPage { id: searchPage }
                    InstalledPage { id: installedPage }
                }

                // what runs now (ink, with progress), or how the last action went
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 52
                    visible: catalog.busy || app.notice !== ""
                    color: catalog.busy ? app.cInk : (app.noticeBad ? app.cSignal : app.cPaper)

                    Rectangle {
                        visible: catalog.busy
                        anchors.bottom: parent.bottom
                        height: 3
                        color: app.cPaper
                        width: catalog.progress >= 0 ? parent.width * catalog.progress : parent.width * 0.25
                        x: catalog.progress >= 0 ? 0 : sweep.pos
                        Behavior on width { NumberAnimation { duration: 150 } }
                    }
                    Item {
                        id: sweep
                        property real pos: 0
                        NumberAnimation on pos {
                            running: catalog.busy && catalog.progress < 0
                            loops: Animation.Infinite
                            from: 0
                            to: (app.width - 250) * 0.75
                            duration: 1400
                        }
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 44
                        anchors.rightMargin: 20
                        Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: catalog.busy ? (app.closeAsked
                                                  ? "Still working. Closing now would stop it halfway: close the window again to quit anyway."
                                                  : catalog.status)
                                               : app.notice
                            color: catalog.busy || app.noticeBad ? app.cPaper : app.cInk
                        }
                        LButton {
                            visible: !catalog.busy
                            text: "OK"
                            onClicked: app.notice = ""
                        }
                    }
                }
            }
        }

        DetailsDialog {
            anchors.fill: parent
            z: 10
        }
        RemoveDialog {
            anchors.fill: parent
            z: 11
        }
    }

    Shortcut {
        sequence: "Ctrl+F"
        onActivated: {
            app.page = 1
            searchPage.focusField()
        }
    }

    // --screenshots DIR (CI): every page, the details and the questions
    // before removing, as DIR/N-name.png, then quit. (The window's own
    // content item has no QML engine: grab the frame.)
    readonly property var shotNames: ["picks", "search", "installed", "details", "remove",
                                      "remove-also", "remove-protected", "remove-error"]
    property int shot: 0
    property bool shooting: false

    function firstPick() {
        var cats = app.parse(catalog.featured, [])
        for (var i = 0; i < cats.length; i++)
            for (var j = 0; j < cats[i].apps.length; j++)
                if (cats[i].apps[j].available)
                    return cats[i].apps[j].pkg
        return "pkg"
    }
    // an installed package that can go (and takes something along, when one does)
    function firstRemovable() {
        var rows = app.parse(catalog.installed, []), best = ""
        for (var i = 0; i < rows.length; i++) {
            var p = app.parse(catalog.planRemove(rows[i].name), { names: [], protected: [], error: "x" })
            if (p.error !== "" || p.protected.length > 0)
                continue
            if (p.names.length > 1)
                return rows[i].name
            if (best === "")
                best = rows[i].name
        }
        return best !== "" ? best : (rows.length > 0 ? rows[0].name : "pkg")
    }
    function prepareShot(i) {
        app.detailsName = ""
        app.removeName = ""
        app.page = i < 3 ? i : 0
        if (i === 1)
            searchPage.ask("browser")
        else if (i === 3)
            app.openDetails(app.firstPick())
        else if (i === 4)
            app.askRemove(app.firstRemovable())
        else if (i === 5)
            app.showRemove("qt6-base", { names: ["qt6-base", "kate", "okular", "dolphin", "gwenview", "konsole",
                                                 "ark", "spectacle", "kcalc", "plasma6-systemsettings"],
                                         protected: [], error: "" })
        else if (i === 6)
            app.showRemove("plasma6-kwin", { names: ["kscreen", "plasma6-kwin"],
                                             protected: ["plasma6-plasma", "plasma6-plasma-desktop"], error: "" })
        else if (i === 7)
            app.showRemove("vlc", { names: [], protected: [],
                                    error: "This needs " + catalog.distroName + "'s helper, which is not installed. "
                                           + "In a terminal: doas pkg install lunabsd-helper" })
        shotTimer.restart()
    }
    Timer {
        id: shotTimer
        interval: 900
        onTriggered: frame.grabToImage(function (img) {
            var file = catalog.shots + "/" + (app.shot + 1) + "-" + app.shotNames[app.shot] + ".png"
            if (!img.saveToFile(file)) {
                console.error("could not save " + file)
                Qt.exit(1)
                return
            }
            app.shot++
            if (app.shot < app.shotNames.length)
                app.prepareShot(app.shot)
            else
                Qt.quit()
        })
    }
    Connections {
        target: catalog
        function onLoadingChanged() {
            if (!catalog.loading && catalog.revision >= 1 && catalog.shots !== "" && !app.shooting) {
                app.shooting = true
                app.prepareShot(0)
            }
        }
    }
}
