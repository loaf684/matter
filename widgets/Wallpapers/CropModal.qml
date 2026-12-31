pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Yasb
import Yasb.Common

// Interactive Crop & Save Copy overlay supporting Gallery, Wallhaven, Danbooru, and Pawchive.
// Provides aspect-ratio presets, interactive drag/corner-resize framing, subject-bbox smart
// framing (via subject-cutout.py), optional max-width downscale, and lossless/high-quality save.
Rectangle {
    id: modal

    required property var wallpapers
    property var mediaCtrl: null

    property bool open: false
    property string sourcePath: ""
    property string sourceUrl: ""
    property string sourceReferer: ""
    property string suggestedName: ""
    property string baseStem: ""
    property string outExt: "png"
    property var subjectBbox: null
    property bool downloadingSource: false
    property bool analyzingSubject: false
    property bool savingCrop: false
    property string errorText: ""

    // Normalized crop box in image UV space [0..1]
    property real cropX: 0.0
    property real cropY: 0.0
    property real cropW: 1.0
    property real cropH: 1.0
    property string aspectId: "display" // "display" | "16:9" | "16:10" | "21:9" | "32:9" | "4:3" | "9:16" | "1:1" | "free"
    property int maxOutWidth: 0         // 0 = native, 3840, 2560, 1920
    property bool applyAfterSave: false

    signal closeRequested()
    signal cropSaved(string savedPath, bool applied)

    readonly property real displayAspect: {
        const scr = wallpapers.Screen
        return (scr && scr.width > 0 && scr.height > 0) ? (scr.width / scr.height) : (16.0 / 9.0)
    }

    readonly property var aspectOptions: [
        { id: "display", label: qsTr("Display"), ratio: displayAspect },
        { id: "16:9", label: "16:9", ratio: 16.0 / 9.0 },
        { id: "16:10", label: "16:10", ratio: 16.0 / 10.0 },
        { id: "21:9", label: "21:9", ratio: 21.0 / 9.0 },
        { id: "32:9", label: "32:9", ratio: 32.0 / 9.0 },
        { id: "4:3", label: "4:3", ratio: 4.0 / 3.0 },
        { id: "9:16", label: "9:16", ratio: 9.0 / 16.0 },
        { id: "1:1", label: "1:1", ratio: 1.0 },
        { id: "free", label: qsTr("Free"), ratio: 0.0 }
    ]

    readonly property real lockedAspect: {
        for (let i = 0; i < aspectOptions.length; i++) {
            if (aspectOptions[i].id === aspectId)
                return aspectOptions[i].ratio
        }
        return 0.0
    }

    readonly property int imgNatW: cropPreviewImg.implicitWidth > 0 ? cropPreviewImg.implicitWidth : 0
    readonly property int imgNatH: cropPreviewImg.implicitHeight > 0 ? cropPreviewImg.implicitHeight : 0
    readonly property int outPixW: {
        if (imgNatW <= 0) return 0
        const rawW = Math.max(16, Math.round(cropW * imgNatW))
        return (maxOutWidth > 0 && rawW > maxOutWidth) ? maxOutWidth : rawW
    }
    readonly property int outPixH: {
        if (imgNatH <= 0 || imgNatW <= 0) return 0
        const rawW = Math.max(16, Math.round(cropW * imgNatW))
        const rawH = Math.max(16, Math.round(cropH * imgNatH))
        if (maxOutWidth > 0 && rawW > maxOutWidth)
            return Math.max(16, Math.round(rawH * (maxOutWidth / rawW)))
        return rawH
    }

    visible: open
    radius: Math.max(0, wallpapers.settings.popupRadius - 1)
    color: Qt.alpha("#070910", 0.96)
    z: 35

    function sanitizeStem(name: string): string {
        const cleaned = String(name || "wallpaper")
            .replace(/\.[^.\\\/]+$/, "")
            .replace(/[<>:"\/\\|?*\x00-\x1f]/g, "_")
            .replace(/\s+/g, " ")
            .trim()
        return cleaned !== "" ? cleaned : "wallpaper"
    }

    function extFromName(name: string): string {
        const m = String(name || "").toLowerCase().match(/\.(png|jpe?g|webp|bmp)$/)
        if (!m) return "png"
        return m[1] === "jpeg" ? "jpg" : m[1]
    }

    function openLocal(localPath: string, title: string, existingBbox: var) {
        const clean = wallpapers.cleanDirPath(localPath || "")
        if (clean === "" || !FileStore.exists(clean)) {
            wallpapers.showToast(qsTr("Source image file not found"))
            return
        }
        errorText = ""
        downloadingSource = false
        analyzingSubject = false
        savingCrop = false
        sourceUrl = ""
        sourceReferer = ""
        sourcePath = clean
        suggestedName = title || clean.slice(clean.lastIndexOf("\\") + 1)
        baseStem = sanitizeStem(suggestedName)
        outExt = extFromName(clean)
        const cached = existingBbox || (wallpapers.lookupSubjectCache(clean, "")?.bbox) || null
        subjectBbox = cached
        aspectId = "display"
        maxOutWidth = 0
        open = true
        Qt.callLater(() => {
            if (imgNatW > 0 && imgNatH > 0)
                fitAspectCentered(lockedAspect, subjectBbox)
            else
                resetCropFull()
        })
    }

    function openRemote(rawUrl: string, filename: string, referer: string) {
        const u = String(rawUrl || "").trim()
        if (u === "")
            return
        errorText = ""
        sourcePath = ""
        sourceUrl = u
        sourceReferer = referer || ""
        suggestedName = filename || "wallpaper.jpg"
        baseStem = sanitizeStem(suggestedName)
        outExt = extFromName(suggestedName)
        subjectBbox = null
        aspectId = "display"
        maxOutWidth = 0
        downloadingSource = true
        analyzingSubject = false
        savingCrop = false
        open = true

        const tmpDir = wallpapers.dataStore.file("crop_temp")
        const safeFn = sanitizeStem(suggestedName) + "_" + String(Date.now()).slice(-6) + "." + outExt
        const tmpDest = tmpDir + "\\" + safeFn
        cropDownloadProc.targetDest = tmpDest
        if (mediaCtrl && mediaCtrl.bridgePath && FileStore.exists(mediaCtrl.bridgePath) && sourceReferer !== "") {
            const args = [mediaCtrl.bridgePath, "download", "--url", u, "--dest", tmpDest, "--referer", sourceReferer]
            if (mediaCtrl.dbProxy && mediaCtrl.dbProxy !== "" && u.indexOf("donmai.us") >= 0)
                args.push("--proxy", mediaCtrl.dbProxy)
            cropDownloadProc.useBridgeJson = true
            cropDownloadProc.command = args
        } else {
            cropDownloadProc.useBridgeJson = false
            const args = ["curl.exe", "-fsSL", "--create-dirs", "-o", tmpDest]
            if (sourceReferer !== "") {
                args.push("-H")
                args.push("Referer: " + sourceReferer)
            }
            args.push(u)
            cropDownloadProc.command = args
        }
        cropDownloadProc.run()
    }

    function close() {
        open = false
        downloadingSource = false
        analyzingSubject = false
        savingCrop = false
        errorText = ""
        closeRequested()
    }

    function resetCropFull() {
        cropX = 0.0
        cropY = 0.0
        cropW = 1.0
        cropH = 1.0
    }

    function fitAspectCentered(targetRatio: real, focusBbox: var) {
        if (targetRatio <= 0 || imgNatW <= 0 || imgNatH <= 0) {
            resetCropFull()
            return
        }
        const imgRatio = imgNatW / imgNatH
        let w = 1.0
        let h = 1.0
        if (imgRatio > targetRatio) {
            w = Math.max(0.08, Math.min(1.0, targetRatio / imgRatio))
            h = 1.0
        } else {
            w = 1.0
            h = Math.max(0.08, Math.min(1.0, imgRatio / targetRatio))
        }
        let cx = 0.5
        let cy = 0.5
        if (focusBbox && typeof focusBbox.cx === "number" && typeof focusBbox.cy === "number") {
            cx = focusBbox.cx
            // Slight headroom bias so portraits/characters don't get top-clipped
            cy = Math.max(0.0, focusBbox.cy - Math.min(0.06, (focusBbox.h || 0.4) * 0.08))
            // If subject is smaller than crop, optionally tighten slightly while preserving margin
            const bw = Number(focusBbox.w || 0)
            const bh = Number(focusBbox.h || 0)
            if (bw > 0.06 && bh > 0.06) {
                const needW = Math.min(1.0, bw * 1.45)
                const needH = Math.min(1.0, bh * 1.38)
                if (w > needW && h > needH && Math.max(needW / w, needH / h) < 0.92) {
                    const sc = Math.max(0.45, Math.max(needW / w, needH / h))
                    w *= sc
                    h *= sc
                }
            }
        }
        cropW = Math.max(0.08, Math.min(1.0, w))
        cropH = Math.max(0.08, Math.min(1.0, h))
        cropX = Math.max(0.0, Math.min(1.0 - cropW, cx - cropW * 0.5))
        cropY = Math.max(0.0, Math.min(1.0 - cropH, cy - cropH * 0.5))
    }

    function requestSubjectFraming() {
        if (sourcePath === "" || !FileStore.exists(sourcePath))
            return
        if (subjectBbox && typeof subjectBbox.cx === "number") {
            fitAspectCentered(lockedAspect > 0 ? lockedAspect : displayAspect, subjectBbox)
            wallpapers.showToast(qsTr("Framed around detected subject"))
            return
        }
        const cached = wallpapers.lookupSubjectCache(sourcePath, "")
        if (cached && cached.bbox) {
            subjectBbox = cached.bbox
            fitAspectCentered(lockedAspect > 0 ? lockedAspect : displayAspect, subjectBbox)
            wallpapers.showToast(qsTr("Framed around detected subject"))
            return
        }
        analyzingSubject = true
        const doneFn = (d) => {
            analyzingSubject = false
            if (d && d.ok && d.bbox) {
                subjectBbox = d.bbox
                fitAspectCentered(lockedAspect > 0 ? lockedAspect : displayAspect, subjectBbox)
                wallpapers.showToast(qsTr("Framed around detected subject"))
            } else {
                wallpapers.showToast(qsTr("No clear subject detected — centered frame"))
                fitAspectCentered(lockedAspect > 0 ? lockedAspect : displayAspect, null)
            }
        }
        if (wallpapers.subjectWorkerPort > 0 && wallpapers.subjectWorkerToken !== "") {
            wallpapers.postSubjectWorkerPrepare(sourcePath, "subject-scan", false, suggestedName, "", "", false, false, doneFn, () => {
                analyzingSubject = false
                wallpapers.showToast(qsTr("Subject analysis unavailable"))
            })
            return
        }
        const script = wallpapers.widgetFile("subject-cutout.py")
        if (script === "") {
            analyzingSubject = false
            return
        }
        cropSubjectProc.command = ["python", "-B", script, "--prepare", sourcePath, "--mode", "subject-scan", "--no-download"]
        cropSubjectProc.run()
    }

    function commitSave(applyNow: bool) {
        if (savingCrop || downloadingSource || sourcePath === "" || !FileStore.exists(sourcePath))
            return
        const cleanStem = sanitizeStem(stemField.text || baseStem)
        const dimSuffix = (outPixW > 0 && outPixH > 0) ? `_${outPixW}x${outPixH}` : "_crop"
        const saveDir = wallpapers.cleanDirPath(wallpapers.effectiveSaveFolder)
        let dst = `${saveDir}\\${cleanStem}${dimSuffix}.${outExt}`
        if (FileStore.exists(dst))
            dst = `${saveDir}\\${cleanStem}${dimSuffix}_${String(Date.now()).slice(-4)}.${outExt}`

        savingCrop = true
        applyAfterSave = applyNow
        errorText = ""

        const payload = {
            src: sourcePath,
            dst: dst,
            x: cropX,
            y: cropY,
            w: cropW,
            h: cropH,
            maxWidth: maxOutWidth
        }

        const finishSave = (res) => {
            savingCrop = false
            if (res && res.ok && res.path) {
                wallpapers.savedRev++
                wallpapers.refreshLocalMtimes()
                wallpapers.showToast(qsTr("Saved cropped copy (%1×%2)").arg(res.width || outPixW).arg(res.height || outPixH))
                const savedP = String(res.path)
                const shouldApply = applyAfterSave
                close()
                cropSaved(savedP, shouldApply)
                if (shouldApply)
                    wallpapers.applyLocalStaticFile(savedP, wallpapers.pickerTargetMonitor, cleanStem, "")
            } else {
                errorText = (res && res.error) ? String(res.error) : qsTr("Failed to save cropped copy")
            }
        }

        if (wallpapers.subjectWorkerPort > 0 && wallpapers.subjectWorkerToken !== "") {
            const xhr = new XMLHttpRequest()
            xhr.open("POST", "http://127.0.0.1:" + wallpapers.subjectWorkerPort + "/crop?t=" + encodeURIComponent(wallpapers.subjectWorkerToken))
            xhr.setRequestHeader("Content-Type", "application/json")
            xhr.onreadystatechange = function() {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return
                if (xhr.status === 200) {
                    try {
                        finishSave(JSON.parse(xhr.responseText || "{}"))
                        return
                    } catch (e) {}
                }
                // Fallback to CLI
                const script = wallpapers.widgetFile("subject-cutout.py")
                cropExecProc.command = ["python", "-B", script, "--crop", JSON.stringify(payload)]
                cropExecProc.run()
            }
            xhr.send(JSON.stringify(payload))
            return
        }

        const script = wallpapers.widgetFile("subject-cutout.py")
        if (script === "") {
            savingCrop = false
            errorText = qsTr("subject-cutout.py not found")
            return
        }
        cropExecProc.command = ["python", "-B", script, "--crop", JSON.stringify(payload)]
        cropExecProc.run()
    }

    Process {
        id: cropDownloadProc
        property string targetDest: ""
        property bool useBridgeJson: false
        timeout: 30000
        onFailed: {
            modal.downloadingSource = false
            modal.errorText = qsTr("Could not download image for cropping")
        }
        onFinished: {
            modal.downloadingSource = false
            let finalPath = targetDest
            if (useBridgeJson && output) {
                try {
                    const parsed = JSON.parse(output)
                    if (parsed && parsed.ok && parsed.path)
                        finalPath = String(parsed.path)
                } catch (e) {}
            }
            if (finalPath !== "" && FileStore.exists(finalPath)) {
                modal.sourcePath = finalPath
                modal.outExt = modal.extFromName(finalPath)
            } else {
                modal.errorText = qsTr("Failed to download source image")
            }
        }
    }

    Process {
        id: cropSubjectProc
        format: "json"
        timeout: 20000
        onFailed: {
            modal.analyzingSubject = false
            modal.wallpapers.showToast(qsTr("Subject analysis timed out"))
        }
        onFinished: {
            modal.analyzingSubject = false
            const d = cropSubjectProc.data
            if (d && d.ok && d.bbox) {
                modal.subjectBbox = d.bbox
                modal.fitAspectCentered(modal.lockedAspect > 0 ? modal.lockedAspect : modal.displayAspect, d.bbox)
                modal.wallpapers.showToast(qsTr("Framed around detected subject"))
            } else {
                modal.wallpapers.showToast(qsTr("No clear subject detected — centered frame"))
                modal.fitAspectCentered(modal.lockedAspect > 0 ? modal.lockedAspect : modal.displayAspect, null)
            }
        }
    }

    Process {
        id: cropExecProc
        format: "json"
        timeout: 25000
        onFailed: {
            modal.savingCrop = false
            modal.errorText = qsTr("Crop command failed")
        }
        onFinished: {
            modal.savingCrop = false
            const res = cropExecProc.data
            if (res && res.ok && res.path) {
                modal.wallpapers.savedRev++
                modal.wallpapers.refreshLocalMtimes()
                modal.wallpapers.showToast(qsTr("Saved cropped copy (%1×%2)").arg(res.width || modal.outPixW).arg(res.height || modal.outPixH))
                const savedP = String(res.path)
                const shouldApply = modal.applyAfterSave
                const cleanStem = modal.sanitizeStem(stemField.text || modal.baseStem)
                modal.close()
                modal.cropSaved(savedP, shouldApply)
                if (shouldApply)
                    modal.wallpapers.applyLocalStaticFile(savedP, modal.wallpapers.pickerTargetMonitor, cleanStem, "")
            } else {
                modal.errorText = (res && res.error) ? String(res.error) : qsTr("Failed to save cropped copy")
            }
        }
    }

    // Consume backdrop clicks
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: {}
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        // ── HEADER ──
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Text {
                text: modal.wallpapers.theme.icons.wallpaper
                color: modal.wallpapers.settings.accentColor
                font.family: modal.wallpapers.theme.iconFontFamily
                font.pixelSize: 16 + modal.wallpapers.theme.iconSizeAdjust
            }

            Text {
                text: qsTr("Crop & Save Copy")
                color: "#FFFFFF"
                font: modal.wallpapers.settings.popupTitleFont
            }

            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: modal.imgNatW > 0
                    ? qsTr("Source %1×%2  →  Output %3×%4 px").arg(modal.imgNatW).arg(modal.imgNatH).arg(modal.outPixW).arg(modal.outPixH)
                    : (modal.downloadingSource ? qsTr("Downloading full-resolution source…") : qsTr("Loading image…"))
                color: Qt.alpha("#FFFFFF", 0.65)
                font: modal.wallpapers.settings.popupMicroFont
            }

            Rectangle {
                height: 28; width: cropCloseTxt.implicitWidth + 18; radius: 7
                color: cropCloseH.containsMouse ? Qt.alpha("#FF6464", 0.28) : Qt.alpha("#FFFFFF", 0.08)
                border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                Text { id: cropCloseTxt; anchors.centerIn: parent; text: qsTr("× Close"); color: "#FFFFFF"; font: modal.wallpapers.settings.popupMicroFont }
                MouseArea { id: cropCloseH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: modal.close() }
            }
        }

        // ── ASPECT PRESETS + SUBJECT FRAMING BAR ──
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Row {
                spacing: 5
                Repeater {
                    model: modal.aspectOptions
                    delegate: Rectangle {
                        id: arChip
                        required property var modelData
                        readonly property bool on: modal.aspectId === modelData.id
                        height: 26; width: arChipTxt.implicitWidth + 14; radius: 7
                        color: on ? modal.wallpapers.settings.accentColor
                            : arChipH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : Qt.alpha("#FFFFFF", 0.06)
                        border.width: on ? 0 : 1; border.color: Qt.alpha("#FFFFFF", 0.14)
                        Text {
                            id: arChipTxt; anchors.centerIn: parent
                            text: arChip.modelData.label
                            color: arChip.on ? modal.wallpapers.settings.textOnAccentColor : "#FFFFFF"
                            font: modal.wallpapers.settings.popupMicroFont
                        }
                        MouseArea {
                            id: arChipH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                modal.aspectId = arChip.modelData.id
                                if (arChip.modelData.ratio > 0)
                                    modal.fitAspectCentered(arChip.modelData.ratio, modal.subjectBbox)
                            }
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Frame Subject button (uses subject bbox!)
            Rectangle {
                height: 26; width: subFrameTxt.implicitWidth + 18; radius: 7
                opacity: modal.analyzingSubject ? 0.6 : 1.0
                color: subFrameH.containsMouse ? Qt.alpha(modal.wallpapers.settings.accentColor, 0.32) : Qt.alpha(modal.wallpapers.settings.accentColor, 0.18)
                border.width: 1; border.color: Qt.alpha(modal.wallpapers.settings.accentColor, 0.60)
                Text {
                    id: subFrameTxt; anchors.centerIn: parent
                    text: modal.analyzingSubject ? qsTr("Detecting Subject…") : qsTr("✦ Frame Subject")
                    color: "#FFFFFF"
                    font: modal.wallpapers.settings.popupMicroFont
                }
                MouseArea {
                    id: subFrameH; anchors.fill: parent; enabled: !modal.analyzingSubject && modal.sourcePath !== ""
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: modal.requestSubjectFraming()
                }
            }

            Rectangle {
                height: 26; width: rstTxt.implicitWidth + 14; radius: 7
                color: rstH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : Qt.alpha("#FFFFFF", 0.06)
                border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.14)
                Text { id: rstTxt; anchors.centerIn: parent; text: qsTr("Reset"); color: "#FFFFFF"; font: modal.wallpapers.settings.popupMicroFont }
                MouseArea {
                    id: rstH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (modal.lockedAspect > 0)
                            modal.fitAspectCentered(modal.lockedAspect, null)
                        else
                            modal.resetCropFull()
                    }
                }
            }
        }

        // ── INTERACTIVE CROP STAGE ──
        Rectangle {
            id: cropStage
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 10
            color: Qt.alpha("#000000", 0.55)
            border.width: 1
            border.color: Qt.alpha("#FFFFFF", 0.14)
            clip: true

            readonly property real pad: 18
            readonly property real availW: Math.max(40, width - pad * 2)
            readonly property real availH: Math.max(40, height - pad * 2)
            readonly property real fitScale: (modal.imgNatW > 0 && modal.imgNatH > 0)
                ? Math.min(availW / modal.imgNatW, availH / modal.imgNatH) : 1.0
            readonly property real imgDrawW: modal.imgNatW > 0 ? Math.round(modal.imgNatW * fitScale) : 0
            readonly property real imgDrawH: modal.imgNatH > 0 ? Math.round(modal.imgNatH * fitScale) : 0
            readonly property real imgDrawX: Math.round((width - imgDrawW) * 0.5)
            readonly property real imgDrawY: Math.round((height - imgDrawH) * 0.5)

            Image {
                id: cropPreviewImg
                x: cropStage.imgDrawX
                y: cropStage.imgDrawY
                width: cropStage.imgDrawW
                height: cropStage.imgDrawH
                visible: modal.open && modal.sourcePath !== ""
                source: visible ? modal.wallpapers.pathToFileUrl(modal.sourcePath) : ""
                fillMode: Image.Stretch
                smooth: true
                asynchronous: true
                cache: false
                onStatusChanged: {
                    if (status === Image.Ready && implicitWidth > 0 && implicitHeight > 0)
                        modal.fitAspectCentered(modal.lockedAspect, modal.subjectBbox)
                }
            }

            // Interactive Crop Overlay bound strictly to the drawn image rectangle
            Item {
                id: imgCanvas
                visible: cropPreviewImg.status === Image.Ready && cropStage.imgDrawW > 20 && cropStage.imgDrawH > 20
                x: cropStage.imgDrawX
                y: cropStage.imgDrawY
                width: cropStage.imgDrawW
                height: cropStage.imgDrawH

                readonly property real bx: modal.cropX * width
                readonly property real by: modal.cropY * height
                readonly property real bw: modal.cropW * width
                readonly property real bh: modal.cropH * height

                // Subject bbox subtle guide (when detected)
                Rectangle {
                    visible: modal.subjectBbox !== null && typeof modal.subjectBbox.x === "number"
                    x: visible ? modal.subjectBbox.x * imgCanvas.width : 0
                    y: visible ? modal.subjectBbox.y * imgCanvas.height : 0
                    width: visible ? modal.subjectBbox.w * imgCanvas.width : 0
                    height: visible ? modal.subjectBbox.h * imgCanvas.height : 0
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.alpha("#38BDF8", 0.55)
                }

                // 4-sided dimmed scrim outside the active crop rectangle
                Rectangle { x: 0; y: 0; width: imgCanvas.width; height: Math.max(0, imgCanvas.by); color: Qt.alpha("#000000", 0.62) }
                Rectangle { x: 0; y: imgCanvas.by + imgCanvas.bh; width: imgCanvas.width; height: Math.max(0, imgCanvas.height - (imgCanvas.by + imgCanvas.bh)); color: Qt.alpha("#000000", 0.62) }
                Rectangle { x: 0; y: imgCanvas.by; width: Math.max(0, imgCanvas.bx); height: imgCanvas.bh; color: Qt.alpha("#000000", 0.62) }
                Rectangle { x: imgCanvas.bx + imgCanvas.bw; y: imgCanvas.by; width: Math.max(0, imgCanvas.width - (imgCanvas.bx + imgCanvas.bw)); height: imgCanvas.bh; color: Qt.alpha("#000000", 0.62) }

                // Active crop rectangle (drag inside to move)
                Rectangle {
                    id: cropBox
                    x: imgCanvas.bx
                    y: imgCanvas.by
                    width: imgCanvas.bw
                    height: imgCanvas.bh
                    color: "transparent"
                    border.width: 2
                    border.color: modal.wallpapers.settings.accentColor

                    // Rule-of-thirds interior gridlines
                    Rectangle { x: parent.width / 3; y: 0; width: 1; height: parent.height; color: Qt.alpha("#FFFFFF", 0.25) }
                    Rectangle { x: (parent.width * 2) / 3; y: 0; width: 1; height: parent.height; color: Qt.alpha("#FFFFFF", 0.25) }
                    Rectangle { x: 0; y: parent.height / 3; width: parent.width; height: 1; color: Qt.alpha("#FFFFFF", 0.25) }
                    Rectangle { x: 0; y: (parent.height * 2) / 3; width: parent.width; height: 1; color: Qt.alpha("#FFFFFF", 0.25) }

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: 10
                        cursorShape: Qt.SizeAllCursor
                        property real startMouseX: 0
                        property real startMouseY: 0
                        property real startCropX: 0
                        property real startCropY: 0
                        onPressed: mouse => {
                            const pt = mapToItem(imgCanvas, mouse.x, mouse.y)
                            startMouseX = pt.x
                            startMouseY = pt.y
                            startCropX = modal.cropX
                            startCropY = modal.cropY
                        }
                        onPositionChanged: mouse => {
                            if (!pressed || imgCanvas.width <= 0 || imgCanvas.height <= 0)
                                return
                            const pt = mapToItem(imgCanvas, mouse.x, mouse.y)
                            const dx = (pt.x - startMouseX) / imgCanvas.width
                            const dy = (pt.y - startMouseY) / imgCanvas.height
                            modal.cropX = Math.max(0.0, Math.min(1.0 - modal.cropW, startCropX + dx))
                            modal.cropY = Math.max(0.0, Math.min(1.0 - modal.cropH, startCropY + dy))
                        }
                    }

                    // 4 Draggable Corner Resize Handles
                    Repeater {
                        model: [
                            { id: "tl", ax: 0, ay: 0 },
                            { id: "tr", ax: 1, ay: 0 },
                            { id: "bl", ax: 0, ay: 1 },
                            { id: "br", ax: 1, ay: 1 }
                        ]
                        delegate: Rectangle {
                            id: handle
                            required property var modelData
                            width: 14; height: 14; radius: 7
                            x: modelData.ax === 0 ? -7 : (cropBox.width - 7)
                            y: modelData.ay === 0 ? -7 : (cropBox.height - 7)
                            color: "#FFFFFF"
                            border.width: 2
                            border.color: modal.wallpapers.settings.accentColor
                            z: 5

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -5
                                cursorShape: (handle.modelData.id === "tl" || handle.modelData.id === "br") ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                                property real sx: 0
                                property real sy: 0
                                property real ox: 0
                                property real oy: 0
                                property real ow: 0
                                property real oh: 0
                                onPressed: mouse => {
                                    const pt = mapToItem(imgCanvas, mouse.x, mouse.y)
                                    sx = pt.x; sy = pt.y
                                    ox = modal.cropX; oy = modal.cropY; ow = modal.cropW; oh = modal.cropH
                                }
                                onPositionChanged: mouse => {
                                    if (!pressed || imgCanvas.width <= 0 || imgCanvas.height <= 0)
                                        return
                                    const pt = mapToItem(imgCanvas, mouse.x, mouse.y)
                                    const dx = (pt.x - sx) / imgCanvas.width
                                    const dy = (pt.y - sy) / imgCanvas.height
                                    const minS = 0.08
                                    let nx = ox, ny = oy, nw = ow, nh = oh
                                    const hid = handle.modelData.id

                                    if (modal.lockedAspect > 0 && modal.imgNatW > 0 && modal.imgNatH > 0) {
                                        const uvRatio = modal.lockedAspect / (modal.imgNatW / modal.imgNatH)
                                        // Drive from horizontal delta (or vertical if larger)
                                        let candW = (hid === "tl" || hid === "bl") ? (ow - dx) : (ow + dx)
                                        let candH = candW / Math.max(0.05, uvRatio)
                                        const maxW = (hid === "tl" || hid === "bl") ? (ox + ow) : (1.0 - ox)
                                        const maxH = (hid === "tl" || hid === "tr") ? (oy + oh) : (1.0 - oy)
                                        const maxWByH = maxH * uvRatio
                                        const limW = Math.min(maxW, maxWByH)
                                        const minW = Math.max(minS, minS * uvRatio)
                                        nw = Math.max(minW, Math.min(limW, candW))
                                        nh = nw / Math.max(0.05, uvRatio)
                                        nx = (hid === "tl" || hid === "bl") ? (ox + ow - nw) : ox
                                        ny = (hid === "tl" || hid === "tr") ? (oy + oh - nh) : oy
                                    } else {
                                        if (hid === "tl" || hid === "bl") {
                                            const right = ox + ow
                                            nx = Math.max(0.0, Math.min(right - minS, ox + dx))
                                            nw = right - nx
                                        } else {
                                            nw = Math.max(minS, Math.min(1.0 - ox, ow + dx))
                                        }
                                        if (hid === "tl" || hid === "tr") {
                                            const bottom = oy + oh
                                            ny = Math.max(0.0, Math.min(bottom - minS, oy + dy))
                                            nh = bottom - ny
                                        } else {
                                            nh = Math.max(minS, Math.min(1.0 - oy, oh + dy))
                                        }
                                    }
                                    modal.cropX = Math.max(0.0, Math.min(1.0 - nw, nx))
                                    modal.cropY = Math.max(0.0, Math.min(1.0 - nh, ny))
                                    modal.cropW = Math.max(minS, Math.min(1.0 - modal.cropX, nw))
                                    modal.cropH = Math.max(minS, Math.min(1.0 - modal.cropY, nh))
                                }
                            }
                        }
                    }
                }
            }

            // Loading / Error overlay inside stage
            Text {
                anchors.centerIn: parent
                visible: modal.downloadingSource || modal.errorText !== ""
                text: modal.errorText !== "" ? modal.errorText : qsTr("Preparing high-resolution source…")
                color: modal.errorText !== "" ? "#FF6464" : "#FFFFFF"
                font: modal.wallpapers.settings.popupSmallFont
            }
        }

        // ── FOOTER: FILENAME, MAX WIDTH, SAVE BUTTONS ──
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text { text: qsTr("Filename"); color: Qt.alpha("#FFFFFF", 0.65); font: modal.wallpapers.settings.popupMicroFont }

            Rectangle {
                Layout.preferredWidth: 220
                Layout.preferredHeight: 30
                radius: 7
                color: Qt.alpha("#FFFFFF", 0.08)
                border.width: 1
                border.color: stemField.activeFocus ? modal.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.16)
                TextInput {
                    id: stemField
                    anchors.fill: parent
                    anchors.leftMargin: 8; anchors.rightMargin: 8
                    verticalAlignment: Text.AlignVCenter
                    color: "#FFFFFF"
                    font: modal.wallpapers.settings.popupSmallFont
                    text: modal.baseStem
                    selectByMouse: true
                    clip: true
                }
            }

            Text { text: qsTr("Max width:"); color: Qt.alpha("#FFFFFF", 0.65); font: modal.wallpapers.settings.popupMicroFont }

            Row {
                spacing: 4
                Repeater {
                    model: [
                        { w: 0, label: qsTr("Native") },
                        { w: 3840, label: "4K" },
                        { w: 2560, label: "1440p" },
                        { w: 1920, label: "1080p" }
                    ]
                    delegate: Rectangle {
                        id: mwOpt
                        required property var modelData
                        readonly property bool on: modal.maxOutWidth === modelData.w
                        height: 26; width: mwTxt.implicitWidth + 14; radius: 6
                        color: on ? Qt.alpha(modal.wallpapers.settings.accentColor, 0.30) : Qt.alpha("#FFFFFF", 0.06)
                        border.width: 1; border.color: on ? modal.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.14)
                        Text { id: mwTxt; anchors.centerIn: parent; text: mwOpt.modelData.label; color: "#FFFFFF"; font: modal.wallpapers.settings.popupMicroFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: modal.maxOutWidth = mwOpt.modelData.w }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                height: 30; width: svOnlyTxt.implicitWidth + 20; radius: 8
                opacity: (modal.savingCrop || modal.downloadingSource || modal.sourcePath === "") ? 0.5 : 1.0
                color: svOnlyH.containsMouse ? Qt.alpha("#FFFFFF", 0.16) : Qt.alpha("#FFFFFF", 0.09)
                border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.20)
                Text { id: svOnlyTxt; anchors.centerIn: parent; text: modal.savingCrop ? qsTr("Saving…") : qsTr("Save Copy"); color: "#FFFFFF"; font: modal.wallpapers.settings.popupSmallFont }
                MouseArea {
                    id: svOnlyH; anchors.fill: parent
                    enabled: !modal.savingCrop && !modal.downloadingSource && modal.sourcePath !== ""
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: modal.commitSave(false)
                }
            }

            Rectangle {
                height: 30; width: svSetTxt.implicitWidth + 22; radius: 8
                opacity: (modal.savingCrop || modal.downloadingSource || modal.sourcePath === "") ? 0.5 : 1.0
                color: svSetH.containsMouse ? Qt.lighter(modal.wallpapers.settings.accentColor, 1.08) : modal.wallpapers.settings.accentColor
                Text { id: svSetTxt; anchors.centerIn: parent; text: modal.savingCrop ? qsTr("Saving…") : qsTr("Save & Set"); color: modal.wallpapers.settings.textOnAccentColor; font: modal.wallpapers.settings.popupSmallFont }
                MouseArea {
                    id: svSetH; anchors.fill: parent
                    enabled: !modal.savingCrop && !modal.downloadingSource && modal.sourcePath !== ""
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: modal.commitSave(true)
                }
            }
        }
    }
}
