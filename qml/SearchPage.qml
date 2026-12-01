// Everything FreeBSD's repositories have: type, and the best matches come first.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: page
    spacing: 0
    onVisibleChanged: if (visible) { header.play(); field.forceActiveFocus() }

    readonly property var rows: app.parse(catalog.results, [])

    // the same as typing TEXT
    function ask(text) {
        field.text = text
        catalog.search(text)
    }
    function focusField() {
        field.forceActiveFocus()
        field.selectAll()
    }

    PageHeader {
        id: header
        title: "Search"
        code: "02"
        subtitle: "Every program, library and tool in FreeBSD's repositories. Type a name, or what you want "
                  + "it to do."
    }
    Notice {
        visible: app.noList
        Layout.topMargin: 20
        title: "The software list has not been downloaded yet"
        text: "Update the system first (open " + catalog.distroName + " Hello and choose “Update the "
              + "system”), or in a terminal: doas pkg update. Then choose Check again (or come back to "
              + "this window: it looks again by itself)."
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

    TextField {
        id: field
        visible: !app.noList
        Layout.fillWidth: true
        Layout.topMargin: 24
        Layout.rightMargin: 5
        implicitHeight: 46
        placeholderText: "Search, for example: browser, photo editor, git"
        placeholderTextColor: app.cDisabled
        color: app.cInk
        font.pixelSize: 16
        leftPadding: 16
        rightPadding: 16
        selectionColor: app.cInk
        selectedTextColor: app.cPaper
        selectByMouse: true
        onTextChanged: debounce.restart()
        onAccepted: { debounce.stop(); catalog.search(text) }
        Keys.onEscapePressed: text = ""

        background: Item {
            Rectangle {
                x: 4
                y: 4
                width: parent.width
                height: parent.height
                color: app.cWeak
            }
            Rectangle {
                anchors.fill: parent
                color: app.cPaper
                border.width: field.activeFocus ? 2 : 1
                border.color: app.cInk
            }
        }
    }
    Timer {
        id: debounce
        interval: 250
        onTriggered: catalog.search(field.text)
    }
    Label {
        visible: !app.noList
        Layout.topMargin: 14
        Layout.bottomMargin: 10
        Layout.fillWidth: true
        color: app.cSoft
        font.family: app.fMono
        font.pixelSize: 12
        elide: Text.ElideRight
        text: {
            if (catalog.query.trim() === "")
                return " "
            if (page.rows.length === 0)
                return "No match"
            return page.rows.length >= 200 ? "The first 200 matches: type more to narrow them down"
                                           : page.rows.length + (page.rows.length === 1 ? " match" : " matches")
        }
    }
    AppList {
        visible: !app.noList
        rows: page.rows
        empty: catalog.query.trim() === ""
               ? "Type above to search. The best matches come first: an exact name, then names that start with it, then the rest."
               : "Nothing found for “" + catalog.query.trim() + "”. Try fewer or other words."
    }
}
