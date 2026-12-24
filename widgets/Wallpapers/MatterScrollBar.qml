pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

// Unified frosted-glass vertical scrollbar used across all Wallpapers, Booru, Pawchive,
// Settings, and Lightbox views. Always visible when content overflows, maintains a generous
// minimum handle size (never shrinks to a tiny dot), widens on hover, and lights up with
// the live Matugen accent while dragging.
ScrollBar {
    id: sb

    property color thumbColor: "#FFFFFF"
    property color accentColor: "#5EA0FF"

    policy: ScrollBar.AsNeeded
    interactive: true
    hoverEnabled: true
    minimumSize: 0.10
    implicitWidth: 12
    padding: 2
    topPadding: 4
    bottomPadding: 4
    visible: size < 0.999

    background: Rectangle {
        implicitWidth: 12
        radius: 6
        color: Qt.alpha(sb.thumbColor, sb.pressed ? 0.11 : sb.hovered ? 0.08 : 0.03)

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
    }

    contentItem: Item {
        implicitWidth: 8
        implicitHeight: 40

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: (sb.pressed || sb.hovered) ? 8 : 6
            radius: width / 2
            color: sb.pressed
                ? sb.accentColor
                : Qt.alpha(sb.thumbColor, sb.hovered ? 0.58 : 0.34)

            Behavior on width {
                NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
            }
            Behavior on color {
                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
            }
        }
    }
}
