// Top bar, Apple-style frosted glass. The macOS magnification hover lives only in
// the centre Taskbar widget (its own icons), not in these slots.
// Horizontal bars (top/bottom) only.
//
//   bars:
//     main-bar:
//       layout: macbar
//       widgets:
//         left: [Clock, Weather, Wallpapers]
//         center: [Taskbar]
//         right: [Lyrics, Systray, Bluetooth, Network, ControlPanel, BatteryIcon, Notifications]
import QtQuick
import Yasb.Bar

BarBase {
    id: bar

    // Apple-style frosted glass: opacity controlled live from Universal Settings
    color: Qt.rgba(0.03, 0.03, 0.05, bar.theme && bar.theme.barOpacity !== undefined ? bar.theme.barOpacity : 0.28)
    radius: 0
    padding: 12
    spacing: 10

    // A hairline along the side away from the screen edge
    Rectangle {
        parent: bar.background
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: bar.edge === "bottom" ? parent.top : undefined
        anchors.bottom: bar.edge === "bottom" ? undefined : parent.bottom
        height: 1
        color: bar.theme.colors.border
    }

    WidgetSlot {
        name: "left"
        alignment: "left"
        height: parent.height
    }

    WidgetSlot {
        name: "center"
        alignment: "center"
        anchors.horizontalCenter: parent.horizontalCenter
        height: parent.height
    }

    WidgetSlot {
        name: "right"
        alignment: "right"
        anchors.right: parent.right
        height: parent.height
    }
}

