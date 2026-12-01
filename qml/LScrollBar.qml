// The scroll bar: a thin ink bar, drawn only when there is more to scroll.
import QtQuick
import QtQuick.Controls

ScrollBar {
    id: bar
    implicitWidth: 8
    contentItem: Rectangle {
        implicitWidth: 6
        color: app.cInk
        opacity: bar.size < 1 ? (bar.active ? 0.8 : 0.35) : 0
    }
    background: Item {}
}
