pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

// Zero-FBO hardware-antialiased rounded image using QtQuick.Shapes CurveRenderer.
// Supports both "crop" (PreserveAspectCrop) and "fit" (PreserveAspectFit, sized cleanly
// to the natural aspect ratio with rounded corners and zero edge smearing).
Item {
    id: root

    property url source: ""
    property string fitMode: "crop" // "crop" | "fit"
    property real radius: 8
    property int maxDecodeSize: 0
    property bool asynchronous: true
    property bool cache: true

    readonly property int status: pic.status
    readonly property real dpr: Screen.devicePixelRatio || 1
    readonly property real imgW: Math.max(1, pic.implicitWidth)
    readonly property real imgH: Math.max(1, pic.implicitHeight)
    readonly property bool ready: pic.status === Image.Ready && pic.implicitWidth > 0 && pic.implicitHeight > 0 && width > 1 && height > 1

    readonly property real aspect: imgW / imgH
    readonly property real drawW: fitMode === "fit" ? Math.min(width, height * aspect) : width
    readonly property real drawH: fitMode === "fit" ? Math.min(height, width / aspect) : height
    readonly property real imgScale: fitMode === "fit"
        ? (drawW * dpr / imgW)
        : Math.max(drawW * dpr / imgW, drawH * dpr / imgH)
    readonly property real offsetX: fitMode === "fit" ? 0 : (drawW - (imgW / dpr) * imgScale) / 2
    readonly property real offsetY: fitMode === "fit" ? 0 : (drawH - (imgH / dpr) * imgScale) / 2
    readonly property real effRadius: Math.max(0, Math.min(radius, drawW / 2, drawH / 2))

    Image {
        id: pic
        anchors.fill: parent
        visible: false
        source: root.source
        sourceSize: root.maxDecodeSize > 0 ? Qt.size(root.maxDecodeSize, root.maxDecodeSize) : undefined
        asynchronous: root.asynchronous
        cache: root.cache
        smooth: true
    }

    Shape {
        x: root.fitMode === "fit" ? Math.round((root.width - root.drawW) / 2) : 0
        y: root.fitMode === "fit" ? Math.round((root.height - root.drawH) / 2) : 0
        width: root.drawW
        height: root.drawH
        visible: root.ready
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: "transparent"
            fillItem: pic
            fillTransform: Qt.matrix4x4(
                root.imgScale, 0, 0, root.offsetX,
                0, root.imgScale, 0, root.offsetY,
                0, 0, 1, 0,
                0, 0, 0, 1
            )

            PathRectangle {
                width: root.drawW
                height: root.drawH
                radius: root.effRadius
            }
        }
    }
}
