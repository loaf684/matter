pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Themes

Item {
    id: taskbar

    component PreviewIcons: QtObject {
        property string close
    }

    component Settings: QtObject {
        required property Theme theme

        // One button per app holding all its windows, or one per window
        property bool grouping: theme.taskbarGrouping !== undefined ? theme.taskbarGrouping : true
        // The number of windows on a grouped button, from two
        property bool showCount: true
        // The running-window indicator along each button's edge
        property bool showIndicator: true
        // Window titles beside the icons: never, focused (the window in front) or always
        property string titles: "never"
        property int titleMaxWidth: 64
        property bool tooltip: true
        // What a middle click on a button does: launch (a new window of the app), close (its window) or none
        property string middleClick: "launch"
        property bool animation: true
        property int animationDuration: 200
        // Icon size
        property int iconSize: theme.taskbarIconSize !== undefined ? theme.taskbarIconSize : 21
        // macOS Dock magnification: icons grow as the pointer nears them, neighbours by falloff
        property bool magnification: theme.taskbarMagnification !== undefined ? theme.taskbarMagnification : true
        // The hovered icon's size is this many times iconSize; the next ones in less
        property real magnificationFactor: theme.taskbarMagnificationFactor !== undefined ? theme.taskbarMagnificationFactor : 1.30
        // Falloff width in pixels along the bar: smooth wave across immediate neighbours
        property real magnificationRange: 38
        // Only windows on the bar's own screen
        property bool onlyThisScreen: false
        // Leaves out cloaked windows, such as those on other virtual desktops
        property bool onlyVisible: false
        // Leaves out windows that cannot be minimized, such as some dialogs
        property bool strictFiltering: false
        // Windows to leave out, by their exact class, process or title, such as ["Notepad.exe"]
        property list<string> ignoreClasses: []
        property list<string> ignoreProcesses: []
        property list<string> ignoreTitles: []
        // Live previews of a button's windows while the pointer rests on it, after previewDelay milliseconds
        property bool preview: theme.taskbarPreview !== undefined ? theme.taskbarPreview : true
        property int previewDelay: 400
        property int previewWidth: 240
        // Fades every other window while the pointer rests on a preview, showing that one on the desktop
        property bool peek: theme.taskbarPeek !== undefined ? theme.taskbarPeek : true
        // Hides the widget while there is nothing pinned or open
        property bool hideWhenEmpty: true
        property int spacing: 4
        // Space before and after a button's icon and title, or above and below its icon on a vertical bar
        property int buttonPadding: 7
        // Space between a button and the bar's top and bottom edges, or its sides on a vertical bar; the button's
        // height is the bar's less this at both edges
        property int buttonMargin: 2
        property int buttonRadius: 7

        // The look: the theme's, unless set here
        // Titles take the bar's font; parts set in font replace the bar's
        property color textColor: theme.colors.text
        // A button under the pointer, pressed, and of the window in front
        property color hoverColor: theme.colors.hover
        property color pressedColor: theme.colors.pressed
        property color selectedColor: theme.colors.selected
        property font font
        // The indicator of the window in front, and of a window asking for attention, which also tints its button
        property color indicatorColor: theme.colors.accent
        property color attentionColor: theme.colors.critical
        // The badge with the number of windows on a grouped button
        property color countColor: theme.colors.border
        property color countTextColor: Qt.alpha(theme.colors.text, 0.85)
        property font countFont
        countFont.pixelSize: 9
        // The right-click menu
        property int menuWidth: 260
        property font menuFont: theme.menu.font
        // Glyphs in the right-click menu take the theme's active icon pack
        property font menuIconFont
        menuIconFont.family: theme.iconFontFamily
        menuIconFont.weight: theme.bar.iconFont.weight
        menuIconFont.variableAxes: theme.bar.iconFont.variableAxes
        // Emoji shown in place of a menu entry's glyph
        property font emojiFont
        emojiFont.family: "Segoe UI Emoji"
        // More opaque than the theme menu: this menu has no backdrop blur behind it
        property color menuColor: Qt.alpha(theme.menu.background, 0.88)
        property color menuBorderColor: theme.menu.border
        property color menuTextColor: theme.colors.text
        property real menuRadius: theme.menu.radius
        // Milliseconds the right-click menu takes to fade in
        property int menuOpenDuration: theme.menu.openDuration
        // The window previews; previewIconFont draws a preview's close glyph, which turns previewCloseTextColor on
        // previewCloseColor while pointed at
        property color previewColor: theme.popup.background
        property color previewBorderColor: theme.popup.border
        property color previewTextColor: theme.colors.text
        property color previewSecondaryTextColor: theme.colors.textSecondary
        property color previewHoverColor: theme.colors.hover
        property color previewPressedColor: theme.colors.pressed
        property real previewRadius: theme.popup.radius
        property font previewFont
        previewFont.family: theme.bar.font.family
        previewFont.pixelSize: 12
        previewFont.weight: theme.popup.font.weight
        previewFont.variableAxes: theme.popup.font.variableAxes
        readonly property PreviewIcons previewIcons: PreviewIcons {
            close: theme.icons.close
        }
        property font previewIconFont
        previewIconFont.family: theme.iconFontFamily
        previewIconFont.weight: theme.popup.iconFont.weight
        previewIconFont.variableAxes: theme.popup.iconFont.variableAxes
        previewIconFont.pixelSize: 11 + theme.iconSizeAdjust
        property color previewCloseColor: "#C42B1C"
        property color previewCloseTextColor: "#ffffff"
        property int previewOpenDuration: theme.popup.openDuration
        property int previewCloseDuration: theme.popup.closeDuration
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: taskbar.theme
    }

    readonly property string edge: bar.edge
    readonly property bool vertical: bar.vertical

    // The buttons in order, each {key, app, windows}: a whole app when grouping, else a window, or a pinned app
    // with no window open. Pinned apps come first; the others follow in the order they were dragged to, then as they
    // opened
    readonly property var buttons: {
        const pinned = []
        const others = []
        for (const app of apps.apps) {
            const into = app.pinned ? pinned : others
            if (settings.grouping || app.windows.length === 0)
                into.push({ key: app.id, app: app, windows: app.windows })
            else
                for (const window of app.windows)
                    into.push({ key: `window:${window.hwnd}`, app: app, windows: [window] })
        }
        const rank = button => {
            const index = order.indexOf(button.key)
            return index === -1 ? order.length + others.indexOf(button) : index
        }
        return pinned.concat(others.slice().sort((a, b) => rank(a) - rank(b)))
    }
    readonly property var buttonsByKey: {
        const byKey = {}
        for (const button of buttons)
            byKey[button.key] = button
        return byKey
    }
    // The buttons of apps that are not pinned, by key, in the order they were dragged to on this taskbar
    property var order: []
    // Animations wait for the first buttons, so the bar does not animate every window at start
    property bool ready: false
    // The button being dragged to a new place, by key; the buttons follow the pointer until it is dropped
    property string draggedKey: ""

    // The pointer's place along the bar, for magnification; far away while it is off the taskbar.
    // A HoverHandler only watches, so it never takes the buttons' taps or drags.
    property real pointerAlong: -10000
    readonly property bool magnifying: settings.magnification && pointerAlong > -5000 && draggedKey === ""
    // Keep icon growth, button slots and strip width locked to the same duration so neighbours
    // glide smoothly out of the way in step with the magnified icon
    readonly property int layoutDuration: magnifying ? 85 : Math.min(150, settings.animationDuration)

    HoverHandler {
        onHoveredChanged: if (!hovered)
            taskbar.pointerAlong = -10000
        onPointChanged: taskbar.pointerAlong = taskbar.vertical ? point.position.y : point.position.x
    }

    // The buttons' keys in their place on the bar, and each button's length along it once its own animations end.
    // Every button is placed from these rather than from the others' current sizes, so a button that grows or
    // shrinks while others move can never leave them overlapping
    property var placed: []
    property var lengths: ({})
    // Where each button starts along the bar, by key, and the length of them all
    readonly property var layout: {
        const at = {}
        let offset = 0
        for (const key of placed) {
            at[key] = offset
            const length = lengths[key] ?? 0
            // A button shrinking away takes its gap with it
            offset += length > 0 ? length + settings.spacing : 0
        }
        return { offsets: at, extent: Math.max(0, offset - settings.spacing) }
    }
    readonly property var offsets: layout.offsets
    readonly property real extent: layout.extent
    // Each button's length without magnification, and where it starts before magnification moves buttons
    // apart. Magnification is measured from these fixed places, never from the moving ones, so a growing
    // button cannot chase its own tail.
    property var baseLengths: ({})
    readonly property var staticOffsets: {
        const at = {}
        let offset = 0
        for (const key of placed) {
            at[key] = offset
            const length = baseLengths[key] ?? 0
            offset += length > 0 ? length + settings.spacing : 0
        }
        return at
    }

    function setBaseLength(key: string, length: real) {
        if (baseLengths[key] === length)
            return
        const changed = Object.assign({}, baseLengths)
        changed[key] = length
        baseLengths = changed
    }
    // The widget's own length on the bar follows its buttons as they animate, so the bar moves what is beside it, or
    // centres it, smoothly rather than at once
    property real shownExtent: extent
    Behavior on shownExtent {
        enabled: taskbar.settings.animation && taskbar.ready
        NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
    }
    // The buttons of closed apps, by key, kept while they shrink and fade away, until when in milliseconds
    property var leaving: ({})

    function setLength(key: string, length: real) {
        if (Math.abs((lengths[key] ?? -1) - length) < 0.25)
            return
        const changed = Object.assign({}, lengths)
        changed[key] = length
        lengths = changed
    }

    // Keeps a list model's entries, each {key}, in step with these keys, moving and inserting rather than resetting,
    // so what shows each entry stays
    function syncModel(model: ListModel, keys: var) {
        const wanted = new Set(keys)
        for (let i = model.count - 1; i >= 0; i--) {
            if (!wanted.has(model.get(i).key))
                model.remove(i)
        }
        for (let i = 0; i < keys.length; i++) {
            const found = modelIndex(model, keys[i], i)
            if (found === -1)
                model.insert(i, { key: keys[i] })
            else if (found !== i)
                model.move(found, i, 1)
        }
    }

    function modelIndex(model: ListModel, key: string, from: int): int {
        for (let i = from; i < model.count; i++) {
            if (model.get(i).key === key)
                return i
        }
        return -1
    }

    function modelKeys(model: ListModel): var {
        const keys = []
        for (let i = 0; i < model.count; i++)
            keys.push(model.get(i).key)
        return keys
    }

    function sync() {
        if (draggedKey !== "")
            return
        // From the buttons themselves: buttonsByKey can still hold the old ones when this runs
        const live = buttons.map(button => button.key)
        const liveSet = new Set(live)
        const now = Date.now()
        const stillLeaving = {}
        for (const key of Object.keys(leaving)) {
            if (!liveSet.has(key) && leaving[key] > now)
                stillLeaving[key] = leaving[key]
        }
        // A closed app's button stays in its place, after the button before it, while it shrinks away
        const current = modelKeys(buttonModel)
        const after = {}
        current.forEach((key, i) => {
            if (liveSet.has(key))
                return
            if (!(key in stillLeaving)) {
                if (!(key in leaving) && settings.animation && ready)
                    stillLeaving[key] = now + settings.animationDuration
                else
                    return
            }
            let before = ""
            for (let j = i - 1; j >= 0; j--) {
                if (liveSet.has(current[j])) {
                    before = current[j]
                    break
                }
            }
            after[key] = before
        })
        leaving = stillLeaving
        const keys = []
        const placeLeaving = before => {
            for (const key of Object.keys(after)) {
                if (after[key] === before)
                    keys.push(key)
            }
        }
        placeLeaving("")
        for (const key of live) {
            keys.push(key)
            placeLeaving(key)
        }
        syncModel(buttonModel, keys)
        placed = keys
        const soonest = Math.min(...Object.values(stillLeaving))
        if (Number.isFinite(soonest)) {
            leaveTimer.interval = Math.max(25, soonest - now)
            leaveTimer.restart()
        }
        const kept = {}
        const keptBase = {}
        for (const key of keys) {
            if (key in lengths)
                kept[key] = lengths[key]
            if (key in baseLengths)
                keptBase[key] = baseLengths[key]
        }
        lengths = kept
        baseLengths = keptBase
    }

    // The button at a point along the bar, by key; a button shrinking away is never one
    function keyAt(x: real, y: real): string {
        const along = vertical ? y : x
        for (const key of placed) {
            const start = offsets[key]
            const length = lengths[key] ?? 0
            if (length > 0 && along >= start && along < start + length + settings.spacing)
                return key
        }
        return ""
    }

    // Moves the dragged button to the place of the one under the pointer
    function dragTo(x: real, y: real) {
        const over = keyAt(x, y)
        const from = modelIndex(buttonModel, draggedKey, 0)
        const to = modelIndex(buttonModel, over, 0)
        if (over !== "" && from !== -1 && to !== -1 && to !== from) {
            buttonModel.move(from, to, 1)
            placed = modelKeys(buttonModel)
        }
    }

    // Keeps the place the dragged button was dropped at: a pinned app moves among the pinned ones, another app dropped
    // before the last pinned one is pinned there, and one dropped after them keeps its place on this taskbar
    function drop() {
        const entry = buttonsByKey[draggedKey]
        if (!entry)
            return
        const keys = modelKeys(buttonModel)
        const index = keys.indexOf(draggedKey)
        let lastPinned = -1
        const pinnedBefore = new Set()
        keys.forEach((key, i) => {
            const other = buttonsByKey[key]
            if (key === draggedKey || !other?.app.pinned || other.app.id === entry.app.id)
                return
            lastPinned = i
            if (i < index)
                pinnedBefore.add(other.app.id)
        })
        if (entry.app.pinned)
            apps.move(entry.app.id, pinnedBefore.size)
        else if (index < lastPinned && !entry.app.id.startsWith("window:"))
            apps.pin(entry.app.id, pinnedBefore.size)
        else
            order = keys.filter(key => !(buttonsByKey[key]?.app.pinned ?? true))
    }

    function endDrag() {
        draggedKey = ""
        sync()
    }

    onButtonsChanged: sync()
    Component.onCompleted: {
        sync()
        ready = true
    }
    Component.onDestruction: {
        menu?.close()
        previewPopup.dismiss()
    }

    // A hidden widget takes no room on the bar, as its slot keeps the size it asks for
    readonly property bool shown: (theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Taskbar") : true)
        && (!settings.hideWhenEmpty || buttons.length > 0)

    implicitWidth: !shown ? 0 : vertical ? bar.width : shownExtent
    implicitHeight: !shown ? 0 : vertical ? shownExtent : settings.iconSize + 12

    // Takes away the buttons of closed apps once they have shrunk
    Timer {
        id: leaveTimer

        onTriggered: taskbar.sync()
    }
    visible: shown

    function mergeIgnoreList(configured: var, internalItems: var): var {
        const out = []
        if (configured && configured.length) {
            for (let i = 0; i < configured.length; i++) {
                const v = String(configured[i] || "")
                if (v !== "" && out.indexOf(v) < 0)
                    out.push(v)
            }
        }
        for (let j = 0; j < internalItems.length; j++) {
            const iv = internalItems[j]
            if (out.indexOf(iv) < 0)
                out.push(iv)
        }
        return out
    }

    TaskbarApps {
        id: apps

        screenName: taskbar.settings.onlyThisScreen ? taskbar.bar.screenName : ""
        onlyVisible: taskbar.settings.onlyVisible
        strictFiltering: taskbar.settings.strictFiltering
        ignoreClasses: taskbar.mergeIgnoreList(taskbar.settings.ignoreClasses, ["WPEOverlappedWallpaper", "WPEUIFadeWindow"])
        ignoreProcesses: taskbar.settings.ignoreProcesses
        ignoreTitles: taskbar.mergeIgnoreList(taskbar.settings.ignoreTitles, ["MatterLivePreview", "MatterSnapPreview"])
    }

    // Runs the End task script; one at a time, as the menu can only start one
    Process {
        id: endTaskProc

        timeout: 20000
        onFailed: console.warn("end task", endTaskProc.error)
    }

    ListModel {
        id: buttonModel
    }

    // The right-click menu: what the app offers, then the app itself, pinning and closing; each entry {type, text,
    // icon, iconText, glyph, iconSize, action, target, arguments}, type item, label (shown, not chosen) or separator
    function menuEntries(button: Item): var {
        const app = button.app
        const offered = apps.jumpList(app.id)
        const entries = []
        const ic = taskbar.theme.icons
        const glyphs = {
            window: ic.newWindow, private: ic.privateWindow, profile: ic.profile, folder: ic.folder, explorer: ic.folder
        }
        const bin = offered.items.find(item => item.kind === "recycleBin")
        if (bin) {
            if (bin.items > 0) {
                entries.push({ type: "label", text: qsTr("%n item(s), %1", "", bin.items)
                    .arg(Qt.locale().formattedDataSize(bin.bytes)) })
                entries.push({ type: "item", glyph: ic.trash, text: qsTr("Empty Recycle Bin"), action: "emptyBin" })
            }
        } else {
            const folders = offered.items.filter(item => item.kind === "folder")
            if (folders.length > 0)
                entries.push({ type: "label", text: qsTr("Pinned") })
            for (const item of folders.concat(offered.items.filter(item => item.kind !== "folder")))
                entries.push({ type: "item", text: item.text, action: "launch", target: item.target,
                    arguments: item.arguments, glyph: glyphs[item.kind], icon: item.icon, iconText: item.iconText })
        }
        if (entries.length > 0)
            entries.push({ type: "separator" })
        // Apps found only by their window cannot be started again or pinned
        const known = !app.id.startsWith("window:")
        if (known)
            entries.push({ type: "item", icon: button.icon, text: offered.name || button.window?.title || app.name,
                action: "launch", target: app.id, arguments: "" })
        if (app.pinned)
            entries.push({ type: "item", glyph: ic.unpin, text: qsTr("Unpin from taskbar"), action: "unpin" })
        else if (known)
            entries.push({ type: "item", glyph: ic.pin, text: qsTr("Pin to taskbar"), action: "pin" })
        if (button.running) {
            entries.push({ type: "separator" })
            entries.push({ type: "item", glyph: ic.close, iconSize: 12 + taskbar.theme.iconSizeAdjust, action: "close",
                text: button.windows.length > 1 ? qsTr("Close all %1 windows").arg(button.windows.length)
                    : qsTr("Close window") })
            entries.push({ type: "item", glyph: ic.endTask, iconSize: 12 + taskbar.theme.iconSizeAdjust, action: "endTask",
                text: qsTr("End task") })
        }
        return entries
    }

    function runEntry(entry: var, button: var) {
        switch (entry.action) {
        case "launch":
            apps.launch(entry.target, entry.arguments)
            break
        case "emptyBin":
            apps.emptyRecycleBin()
            break
        case "pin":
            apps.pin(button.app.id)
            break
        case "unpin":
            apps.unpin(button.app.id)
            break
        case "close":
            for (const window of button.windows)
                apps.close(window.hwnd)
            break
        case "endTask":
            endTask(button)
            break
        }
    }

    // Force-ends the process behind the button's windows, like the Windows taskbar's
    // End task: each window handle resolves to its owning process, duplicates removed
    function endTask(button: var) {
        const hwnds = button.windows.map(window => window.hwnd).filter(hwnd => hwnd > 0)
        if (hwnds.length === 0 || endTaskProc.running)
            return
        const script = "Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;"
            + "public static class YasbEndTask{[DllImport(\"user32.dll\")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);"
            + "public static uint PidOf(IntPtr h){uint p;GetWindowThreadProcessId(h,out p);return p;}}' -ErrorAction SilentlyContinue; "
            + "@(" + hwnds.join(",") + ") | ForEach-Object { [YasbEndTask]::PidOf([IntPtr]$_) }"
            + " | Sort-Object -Unique | Where-Object { $_ -gt 0 }"
            + " | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue }"
        endTaskProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-Command", script]
        endTaskProc.run()
    }

    function openMenu(button: Item) {
        menu?.close()
        const start = button.mapToGlobal(0, 0)
        const screen = taskbar.Screen
        menu = menuComponent.createObject(null, {
            entries: menuEntries(button),
            button: { app: button.app, windows: button.windows },
            anchor: Qt.rect(start.x, start.y, button.width, button.height),
            // This screen; desktopAvailableHeight would be the height of all screens together
            area: Qt.rect(screen.virtualX, screen.virtualY, screen.width, screen.height)
        })
    }

    // The menu that is open, if one is
    property Window menu: null

    Component {
        id: menuComponent

        // The menu sits in a window of its own, as the bar's other menus do: Qt keeps popup windows inside the work
        // area and under the bar's always-on-top window
        Window {
            id: menuHost

            required property var entries
            // The app and windows the menu is about, kept as they were when it opened
            required property var button
            required property rect anchor
            required property rect area
            readonly property int gap: 6
            readonly property int iconSize: 16

            flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
            color: "transparent"
            width: menu.width
            height: menu.implicitHeight
            // Beside the button, away from the bar's edge, and inside the screen
            x: {
                const wanted = taskbar.edge === "left" ? anchor.x + anchor.width + gap
                    : taskbar.edge === "right" ? anchor.x - width - gap : anchor.x + (anchor.width - width) / 2
                return Math.round(Math.max(area.x, Math.min(wanted, area.x + area.width - width)))
            }
            y: {
                const wanted = taskbar.edge === "bottom" ? anchor.y - height - gap
                    : taskbar.edge === "top" ? anchor.y + anchor.height + gap : anchor.y
                return Math.round(Math.max(area.y, Math.min(wanted, area.y + area.height - height)))
            }

            Component.onCompleted: {
                for (const entry of entries) {
                    // Made with the menu as their parent: without one, JavaScript's garbage collector can delete
                    // them while the menu is open, leaving an empty menu a pixel or two tall
                    const item = entry.type === "separator" ? separatorComponent.createObject(menu.contentItem)
                        : itemComponent.createObject(menu.contentItem, { entry: entry })
                    menu.addItem(item)
                }
                // Measured before the window shows, so it doesn't open at the old size and then shrink
                menu.contentItem.forceLayout?.()
                show()
                requestActivate()
                menu.open()
            }
            onActiveChanged: {
                if (!active)
                    close()
            }
            onVisibleChanged: {
                if (!visible) {
                    if (taskbar.menu === menuHost)
                        taskbar.menu = null
                    destroy()
                }
            }

            Component {
                id: itemComponent

                MenuItem {
                    id: menuItem

                    required property var entry
                    readonly property int iconSize: entry.iconSize ?? menuHost.iconSize

                    text: entry.text
                    enabled: entry.type === "item"

                    contentItem: RowLayout {
                        spacing: 8
                        layoutDirection: menuItem.mirrored ? Qt.RightToLeft : Qt.LeftToRight

                        Item {
                            visible: menuItem.enabled
                            Layout.preferredWidth: menuHost.iconSize
                            Layout.preferredHeight: menuHost.iconSize

                            Image {
                                id: image

                                anchors.centerIn: parent
                                width: menuItem.iconSize
                                height: menuItem.iconSize
                                // An icon from the icon service asks again with the latest revision, so one still
                                // loading when the menu opened shows as soon as it is ready
                                source: (menuItem.entry.icon ?? "").startsWith("image://icon/")
                                    ? menuItem.entry.icon.replace(/\/\d+$/, "/" + apps.iconRevision)
                                    : (menuItem.entry.icon ?? "")
                                sourceSize: Qt.size(menuItem.iconSize, menuItem.iconSize)
                                asynchronous: menuItem.entry.icon?.startsWith("file:") ?? false
                                fillMode: Image.PreserveAspectFit
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: image.status !== Image.Ready
                                text: menuItem.entry.iconText ?? menuItem.entry.glyph ?? ""
                                textFormat: Text.PlainText
                                font.family: menuItem.entry.iconText ? taskbar.settings.emojiFont.family : taskbar.settings.menuIconFont.family
                                font.weight: menuItem.entry.iconText ? taskbar.settings.emojiFont.weight : taskbar.settings.menuIconFont.weight
                                font.variableAxes: menuItem.entry.iconText ? taskbar.settings.emojiFont.variableAxes : taskbar.settings.menuIconFont.variableAxes
                                font.pixelSize: menuItem.iconSize
                                color: menuItem.palette.text
                                Accessible.ignored: true
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: menuItem.text
                            textFormat: Text.PlainText
                            font: menuItem.font
                            color: menuItem.palette.text
                            elide: Text.ElideRight
                            Accessible.ignored: true
                        }
                    }

                    // A native action can process window events while the menu is closing.
                    onTriggered: Qt.callLater(taskbar.runEntry, entry, menuHost.button)
                }
            }

            Component {
                id: separatorComponent

                MenuSeparator {}
            }

            // Looks like the bar's own right-click menu
            Menu {
                id: menu

                font: taskbar.settings.menuFont
                topInset: 0
                leftInset: 0
                rightInset: 0
                bottomInset: 0
                popupType: Popup.Item
                // Fades in when it opens, in place of the style's growing from a third of its height
                enter: Transition {
                    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: taskbar.settings.menuOpenDuration; easing.type: Easing.OutCubic }
                }
                // The items take their text colour from this
                // Active and inactive only, so disabled controls keep the style's dimmed colours
                palette.active.text: taskbar.settings.menuTextColor
                palette.active.windowText: taskbar.settings.menuTextColor
                palette.active.buttonText: taskbar.settings.menuTextColor
                palette.inactive.text: taskbar.settings.menuTextColor
                palette.inactive.windowText: taskbar.settings.menuTextColor
                palette.inactive.buttonText: taskbar.settings.menuTextColor
                onClosed: menuHost.close()

                background: Rectangle {
                    implicitWidth: taskbar.settings.menuWidth
                    radius: taskbar.settings.menuRadius
                    color: taskbar.settings.menuColor
                    border.color: taskbar.settings.menuBorderColor
                }
            }
        }
    }

    TaskbarPreview {
        id: previewPopup

        host: taskbar
        backend: apps
        buttonsByKey: taskbar.buttonsByKey
        syncModel: taskbar.syncModel
        allowed: taskbar.settings.preview && taskbar.draggedKey === "" && taskbar.menu === null
        peek: taskbar.settings.peek
        previewDelay: taskbar.settings.previewDelay
        previewWidth: taskbar.settings.previewWidth
        animation: taskbar.settings.animation
        animationDuration: taskbar.settings.animationDuration
        edge: taskbar.edge
        vertical: taskbar.vertical
        hoveredRunning: (previewPopup.hovered as AppButton)?.running ?? false
        pendingRunning: (previewPopup.previewPending as AppButton)?.running ?? false
        pendingKey: (previewPopup.previewPending as AppButton)?.key ?? ""
        tint: taskbar.settings.previewColor
        borderColor: taskbar.settings.previewBorderColor
        textColor: taskbar.settings.previewTextColor
        secondaryTextColor: taskbar.settings.previewSecondaryTextColor
        hoverColor: taskbar.settings.previewHoverColor
        pressedColor: taskbar.settings.previewPressedColor
        radius: taskbar.settings.previewRadius
        titleFont: taskbar.settings.previewFont
        iconFont: taskbar.settings.previewIconFont
        closeIcon: taskbar.settings.previewIcons.close
        closeColor: taskbar.settings.previewCloseColor
        closeTextColor: taskbar.settings.previewCloseTextColor
        attentionColor: taskbar.settings.attentionColor
        openDuration: taskbar.settings.previewOpenDuration
        closeDuration: taskbar.settings.previewCloseDuration
    }

    // Takes this taskbar's own buttons to new places, and brings a window to the front while a file is held over its
    // button, so the file can be dropped in it
    DropArea {
        id: dropArea

        // The button a file is held over, by key
        property string fileOver: ""

        anchors.fill: strip
        onPositionChanged: drag => {
            const key = taskbar.keyAt(drag.x, drag.y)
            if (key !== fileOver) {
                fileOver = key
                fileTimer.restart()
            }
        }
        onExited: {
            fileOver = ""
            fileTimer.stop()
        }
        onDropped: drop => {
            fileOver = ""
            fileTimer.stop()
            drop.accepted = false
        }

        Timer {
            id: fileTimer

            interval: 600
            onTriggered: {
                const windows = taskbar.buttonsByKey[dropArea.fileOver]?.windows ?? []
                const window = windows.find(window => window.active) ?? windows[0]
                if (window)
                    apps.focus(window.hwnd)
            }
        }
    }

    // The buttons, each placed along the bar from the lengths of those before it
    Item {
        id: strip

        objectName: "buttons"
        // The buttons shown, without those shrinking away
        readonly property int count: taskbar.buttons.length

        width: taskbar.vertical ? taskbar.width : taskbar.extent
        height: taskbar.vertical ? taskbar.extent : taskbar.height

        Repeater {
            model: buttonModel

            component AppButton: Item {
                id: button

                required property string key
                readonly property var current: taskbar.buttonsByKey[key] ?? null
                // What it last showed, kept while it shrinks away once its app has closed
                property var kept: null
                readonly property var entry: current ?? kept
                readonly property bool leaving: key in taskbar.leaving
                readonly property var app: entry?.app ?? null
                readonly property var windows: entry?.windows ?? []
                readonly property bool running: windows.length > 0
                readonly property var activeWindow: windows.find(window => window.active) ?? null
                readonly property bool active: activeWindow !== null && !activeWindow.minimized
                readonly property bool flashing: windows.some(window => window.flashing)
                readonly property bool minimized: running && windows.every(window => window.minimized)
                // The window a title or click is about: the one in front, else the first
                readonly property var window: activeWindow ?? windows[0] ?? null
                readonly property bool titled: !taskbar.vertical && running
                    && (taskbar.settings.titles === "always" || (taskbar.settings.titles === "focused" && active))
                readonly property string icon: app?.pinned || !window ? (app?.icon ?? "") : window.icon
                // The button's length at rest, before magnification
                readonly property real baseLength: leaving ? 0 : taskbar.settings.iconSize + 2 * taskbar.settings.buttonPadding
                    + (titled ? title.width + 6 : 0)
                // This icon's magnification from the pointer's distance to its fixed place, 1 when away or off
                readonly property real magnification: {
                    if (!taskbar.magnifying)
                        return 1
                    const basePos = taskbar.staticOffsets[key]
                    if (basePos === undefined)
                        return 1
                    const center = basePos + taskbar.settings.buttonPadding + taskbar.settings.iconSize / 2
                    const d = taskbar.pointerAlong - center
                    const range = taskbar.settings.magnificationRange
                    if (Math.abs(d) > range * 3.5)
                        return 1
                    return 1 + (taskbar.settings.magnificationFactor - 1) * Math.exp(-(d * d) / (2 * range * range))
                }
                // Magnification grows the button by the icon's growth, so neighbours move apart as in the Dock
                readonly property real length: leaving ? 0 : baseLength
                    + (taskbar.settings.magnification ? taskbar.settings.iconSize * (magnification - 1) : 0)
                // Fades and grows in when it comes after the bar first filled
                property real shown: 1
                // The first place it is given is taken at once; moves after that animate
                property bool placedOnce: false

                // Activates the window, cycles through a group's windows in turn, or starts a pinned app
                function click() {
                    if (!running) {
                        apps.launch(app.id)
                        return
                    }
                    if (windows.length === 1) {
                        apps.activate(windows[0].hwnd)
                        return
                    }
                    const index = windows.findIndex(window => window.active)
                    apps.activate(windows[(index + 1) % windows.length].hwnd)
                }

                // Moves animate once the button has its first place
                function place() {
                    placedOnce = true
                }

                onCurrentChanged: {
                    if (current)
                        kept = current
                }
                onLeavingChanged: {
                    if (leaving) {
                        appear.stop()
                        fade.start()
                    } else {
                        fade.stop()
                        shown = 1
                    }
                }
                onLengthChanged: taskbar.setLength(key, length)
                onBaseLengthChanged: taskbar.setBaseLength(key, baseLength)
                Component.onCompleted: {
                    kept = current
                    taskbar.setLength(key, length)
                    taskbar.setBaseLength(key, baseLength)
                    if (taskbar.settings.animation && taskbar.ready) {
                        shown = 0
                        appear.start()
                    }
                    // Qt drops the call if the button is destroyed first, as when the bar closes
                    Qt.callLater(button.place)
                }

                // Where it starts along the bar and how long it is there, animated; x, y, width and height follow
                // them on either kind of bar. It grows and shrinks as a whole when its title opens or shuts, in step
                // with the buttons after it
                property real along: taskbar.offsets[key] ?? 0
                property real size: length
                x: taskbar.vertical ? 0 : along
                y: taskbar.vertical ? along : 0
                width: taskbar.vertical ? strip.width : size
                height: taskbar.vertical ? size : strip.height
                enabled: !leaving
                // A magnified icon may cross into its neighbours, as in the macOS Dock
                clip: !taskbar.settings.magnification
                z: taskbar.settings.magnification ? Math.round(magnification * 10) : 0
                Accessible.role: Accessible.Button
                Accessible.name: window?.title ?? app?.name ?? ""
                Accessible.onPressAction: click()
                // The dragged button stays faint in the place it would be dropped
                opacity: (taskbar.draggedKey === key ? 0.3 : 1) * shown
                scale: 0.5 + shown / 2

                Behavior on along {
                    enabled: taskbar.settings.animation && button.placedOnce
                    NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
                }
                Behavior on size {
                    enabled: taskbar.settings.animation && button.placedOnce
                    NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
                }

                NumberAnimation {
                    id: fade

                    target: button
                    property: "shown"
                    to: 0
                    duration: taskbar.settings.animationDuration
                    easing.type: Easing.OutCubic
                }

                NumberAnimation {
                    id: appear

                    target: button
                    property: "shown"
                    to: 1
                    duration: taskbar.settings.animationDuration
                    easing.type: Easing.OutCubic
                }

                // Dragging is tracked by hand below (DragHandler): the automatic OLE
                // drag is cancelled by the platform moments after entering the
                // drop area on this bar, so the buttons follow the pointer directly
                property bool dragging: false

                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: taskbar.vertical ? 0 : taskbar.settings.buttonMargin
                    anchors.bottomMargin: taskbar.vertical ? 0 : taskbar.settings.buttonMargin
                    anchors.leftMargin: taskbar.vertical ? taskbar.settings.buttonMargin : 0
                    anchors.rightMargin: taskbar.vertical ? taskbar.settings.buttonMargin : 0
                    radius: taskbar.settings.buttonRadius
                    color: button.flashing ? "transparent"
                        : tap.pressed ? taskbar.settings.pressedColor
                        : button.active ? taskbar.settings.selectedColor
                        : hover.hovered && taskbar.draggedKey === "" && !taskbar.settings.magnification ? taskbar.settings.hoverColor : "transparent"

                    Behavior on color {
                        enabled: taskbar.settings.animation
                        ColorAnimation { duration: 120 }
                    }

                    Rectangle {
                        id: attentionHighlight

                        anchors.fill: parent
                        radius: taskbar.settings.buttonRadius
                        visible: button.flashing
                        color: Qt.alpha(taskbar.settings.attentionColor, 0.28)

                        SequentialAnimation on opacity {
                            running: button.flashing && !button.leaving
                                && taskbar.settings.animation && taskbar.settings.animationDuration > 0
                            NumberAnimation { from: 0; to: 1; duration: 500; easing.type: Easing.InOutSine }
                            SequentialAnimation {
                                loops: 5
                                PauseAnimation { duration: 500 }
                                NumberAnimation { from: 1; to: 0; duration: 800; easing.type: Easing.InOutSine }
                                PauseAnimation { duration: 200 }
                                NumberAnimation { from: 0; to: 1; duration: 200; easing.type: Easing.InOutSine }
                            }
                            onStopped: attentionHighlight.opacity = 1
                        }
                    }
                }

                // Centered inside the slot when untitled; gently lifts away from the bar's screen edge
                // during magnification (macOS Dock physics) so the edge indicator stays unobstructed
                Image {
                    id: appIcon

                    readonly property real edgeLift: taskbar.settings.magnification ? (button.magnification - 1) * 4.5 : 0

                    x: taskbar.vertical || !button.titled ? (parent.width - width) / 2 : taskbar.settings.buttonPadding
                    y: (parent.height - height) / 2
                        + (taskbar.edge === "top" ? edgeLift : taskbar.edge === "bottom" ? -edgeLift : 0)
                    source: button.icon
                    width: taskbar.settings.iconSize * button.magnification
                    height: taskbar.settings.iconSize * button.magnification
                    scale: tap.pressed ? 0.88 : 1.0
                    // Load once at the magnified size, so growing stays sharp
                    sourceSize: Qt.size(Math.ceil(taskbar.settings.iconSize * (taskbar.settings.magnification ? taskbar.settings.magnificationFactor : 1) * 2),
                                        Math.ceil(taskbar.settings.iconSize * (taskbar.settings.magnification ? taskbar.settings.magnificationFactor : 1) * 2))

                    Behavior on width {
                        NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
                    }
                    Behavior on height {
                        NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
                    }
                    Behavior on y {
                        NumberAnimation { duration: taskbar.layoutDuration; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
                        NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                    }
                }

                Label {
                    id: title

                    objectName: "title"
                    x: taskbar.settings.buttonPadding + appIcon.width + 6
                    y: (parent.height - height) / 2
                    visible: !taskbar.vertical && taskbar.settings.titles !== "never"
                    width: Math.min(implicitWidth, taskbar.settings.titleMaxWidth)
                    text: button.window?.title ?? ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: taskbar.settings.textColor
                    font: taskbar.settings.font
                    opacity: button.titled ? (button.minimized ? 0.6 : 1) : 0

                    Behavior on opacity {
                        enabled: taskbar.settings.animation && button.placedOnce
                        NumberAnimation { duration: taskbar.settings.animationDuration; easing.type: Easing.OutCubic }
                    }
                }

                // The pill along the button's edge: short while open, wide and Matugen-accented
                // for the active window. Anchored cleanly at the edge so magnification never squishes it.
                Rectangle {
                    objectName: "indicator"
                    readonly property real length: button.active || button.flashing ? 16 : 6

                    visible: taskbar.settings.showIndicator && button.running
                    x: taskbar.edge === "left" ? 1
                        : taskbar.edge === "right" ? parent.width - width - 1
                        : (parent.width - width) / 2
                    y: taskbar.vertical ? (parent.height - height) / 2
                        : taskbar.edge === "top" ? 1
                        : parent.height - height - 1
                    width: taskbar.vertical ? 2.5 : length
                    height: taskbar.vertical ? length : 2.5
                    radius: 1.25
                    color: button.flashing ? taskbar.settings.attentionColor : button.active ? taskbar.settings.indicatorColor
                        : Qt.alpha(taskbar.settings.textColor, button.minimized ? 0.32 : 0.52)

                    Behavior on width {
                        enabled: taskbar.settings.animation
                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                    }
                    Behavior on height {
                        enabled: taskbar.settings.animation
                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                    }
                    Behavior on color {
                        enabled: taskbar.settings.animation
                        ColorAnimation { duration: 200; easing.type: Easing.OutCubic }
                    }
                }

                // The number of windows a grouped button holds
                Rectangle {
                    objectName: "count"
                    visible: taskbar.settings.grouping && taskbar.settings.showCount && button.windows.length > 1
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 3
                    width: Math.max(height, countText.implicitWidth + 4)
                    height: 11
                    radius: 5.5
                    color: taskbar.settings.countColor

                    Text {
                        id: countText

                        anchors.centerIn: parent
                        text: String(button.windows.length)
                        textFormat: Text.PlainText
                        color: taskbar.settings.countTextColor
                        font: taskbar.settings.countFont
                    }
                }

                HoverHandler {
                    id: hover

                    onHoveredChanged: previewPopup.hoverButton(button, hovered)
                }

                TapHandler {
                    id: tap

                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                    onTapped: (point, mouseButton) => {
                        previewPopup.pressButton(button)
                        if (mouseButton === Qt.LeftButton)
                            button.click()
                        else if (mouseButton === Qt.RightButton)
                            taskbar.openMenu(button)
                        else if (taskbar.settings.middleClick === "launch" && button.app && !button.app.id.startsWith("window:"))
                            apps.launch(button.app.id)
                        else if (taskbar.settings.middleClick === "close" && button.window)
                            apps.close(button.window.hwnd)
                    }
                }

                DragHandler {
                    id: dragHandler

                    target: null
                    acceptedButtons: Qt.LeftButton
                    onTranslationChanged: {
                        if (!button.dragging) {
                            const along = taskbar.vertical ? translation.y : translation.x
                            if (Math.abs(along) < 8)
                                return
                            button.dragging = true
                            previewPopup.dismiss()
                            taskbar.draggedKey = button.key
                        }
                        const p = strip.mapFromItem(button, centroid.position.x, centroid.position.y)
                        taskbar.dragTo(p.x, p.y)
                    }
                    onActiveChanged: {
                        if (active || !button.dragging)
                            return
                        button.dragging = false
                        taskbar.drop()
                        taskbar.endDrag()
                    }
                    onCanceled: {
                        if (!button.dragging)
                            return
                        button.dragging = false
                        taskbar.endDrag()
                    }
                }

                ToolTip {
                    popupType: Popup.Window
                    visible: taskbar.settings.tooltip && hover.hovered && taskbar.draggedKey === "" && taskbar.menu === null
                        && !(taskbar.settings.preview && button.running)
                    delay: 500
                    text: button.running ? button.windows.map(window => window.title).join("\n")
                        : (button.app?.name ?? "")
                    // Away from the bar's edge
                    y: taskbar.edge === "bottom" ? -implicitHeight - 6 : button.height + 6
                }
            }

            delegate: AppButton {}
        }
    }
}
