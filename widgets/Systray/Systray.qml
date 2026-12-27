import Yasb.Widgets

// YASB's Systray with its settings; change any value here
Systray {
    visible: theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Systray") : true

    settings {
        // Use labelCollapsed/labelExpanded so the chevron stays full bar-icon size
        // while keeping the app tray icons crisp at 16x16.
        labelCollapsed: theme.icons.chevronDown
        labelExpanded: theme.icons.chevronUp
        font.family: theme.iconFontFamily
        font.weight: theme.bar.iconFont.weight
        font.pixelSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        // Button side relative to pinned icons: left or right (top or bottom on a vertical bar).
        labelPosition: "left"
        iconSize: 16
        // Modifier used to pin or unpin an icon: ctrl, alt, or shift.
        pinModifier: "alt"
        iconsPerRow: 5
        // Where the popup lines up with the button: left, center or right; top, center or bottom on a vertical bar
        popupAlignment: "center"
        // Windows' own battery, volume and network icons
        showBattery: false
        showVolume: false
        showNetwork: false
        // Process names without .exe, matched case-insensitively (for example, ["discord"]).
        hideIcons: []
        tooltip: true
        // Use the Explorer hook instead of the legacy tray window; the first widget sets this for all bars.
        useHook: true
        hoveredColor: theme.colors.hover
        // Text on the bar takes the theme's colour, and labels the bar's font; parts set in font replace the bar's
        textColor: theme.colors.text
        // Glyphs take the theme's icon font, each part unless the widget file sets it
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        // The popup: the theme's, unless set here
        popupColor: theme.popup.background
        popupBorderColor: theme.popup.border
        popupRadius: theme.popup.radius
        popupGap: theme.popup.gap
        // Text in the popup: the theme's font family, in this widget's sizes
        popupFont.family: theme.popup.font.family
        popupFont.pixelSize: 13
        popupFont.weight: theme.popup.font.weight
        popupFont.variableAxes: theme.popup.font.variableAxes
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
        popupSmallFont.weight: theme.popup.font.weight
        popupSmallFont.variableAxes: theme.popup.font.variableAxes
        popupOpenDuration: theme.popup.openDuration
        popupCloseDuration: theme.popup.closeDuration
        // The right-click menu: the theme's, unless set here
        menuColor: theme.menu.background
        menuBorderColor: theme.menu.border
        menuTextColor: theme.colors.text
        menuRadius: theme.menu.radius
        menuFont: theme.menu.font
        // Milliseconds the right-click menu takes to fade in
        menuOpenDuration: theme.menu.openDuration
        popupTextColor: theme.colors.text
        popupTertiaryTextColor: theme.colors.textTertiary
    }
}
