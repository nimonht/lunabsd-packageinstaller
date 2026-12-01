// A long list of packages (search results, what is installed) on a paper
// panel that takes the space left; AppRow for each, and a line when empty.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Panel {
    id: list
    property var rows: []
    property string empty: ""
    property bool showTag: true

    Layout.fillWidth: true
    Layout.fillHeight: true
    padding: 6

    // The model follows `rows`, but when only what a row says changed (installed
    // after an install) the rows are updated in place: the list keeps its place.
    ListModel { id: rowsModel }
    function sync() {
        var rows = list.rows, same = rowsModel.count === rows.length
        for (var i = 0; same && i < rows.length; i++)
            same = rowsModel.get(i).rName === rows[i].name
        if (!same)
            rowsModel.clear()
        for (i = 0; i < rows.length; i++) {
            var r = rows[i]
            var row = {
                rName: r.name,
                rVersion: r.version || "",
                rComment: r.comment || "",
                rSize: r.sizeText || "",
                rInstalled: r.installed === undefined ? true : r.installed
            }
            if (!same)
                rowsModel.append(row)
            else
                for (var k in row)
                    if (rowsModel.get(i)[k] !== row[k])
                        rowsModel.setProperty(i, k, row[k])
        }
    }
    onRowsChanged: list.sync()
    Component.onCompleted: list.sync()

    ListView {
        id: view
        anchors.fill: parent
        clip: true
        model: rowsModel
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: LScrollBar {}
        delegate: AppRow {
            required property int index
            required property string rName
            required property string rVersion
            required property string rComment
            required property string rSize
            required property bool rInstalled
            width: ListView.view.width - 12
            pkg: rName
            title: rName
            text: rComment
            version: rVersion
            sizeText: rSize
            installed: rInstalled
            showTag: list.showTag
            divider: index < rowsModel.count - 1
            onClicked: app.openDetails(rName)
            onInstallClicked: app.install(rName)
            onRemoveClicked: app.askRemove(rName)
        }
    }
    Label {
        visible: list.rows.length === 0 && list.empty !== ""
        anchors.centerIn: parent
        width: parent.width - 60
        horizontalAlignment: Text.AlignHCenter
        text: list.empty
        color: app.cSoft
        wrapMode: Text.Wrap
        lineHeight: 1.2
    }
}
