import Yasb.Widgets

// YASB's Volume with its settings; change any value here
Volume {
    settings {
        // Label placeholders: {level}, the volume as 30%, or mutedText while muted and noDeviceText without an output
        // device; {device}, the output device's name. Empty shows only the icon
        label: ""
        mutedText: "mute"
        noDeviceText: "No Device"
        // Percentage points per wheel step
        scrollStep: 2
        invertWheel: false
        // Windows' default sound when a slider is let go, to hear the new level
        beepOnRelease: true
        popupWidth: 324
        // The speaker on the bar: the first of icons at 0%, the rest spread over 1 to 100% from quietest to loudest, the
        // last also drawn faint behind; mutedIcon while muted
        icons: [theme.icons.volume0, theme.icons.volume1, theme.icons.volume2]
        mutedIcon: theme.icons.volumeMuted
        iconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        // Volumes of the apps playing, under the master slider; appsExpanded opens them with the popup
        showApps: true
        appsExpanded: false
        // Text on the bar takes the theme's colour, and labels the bar's font; parts set in font replace the bar's
        textColor: theme.colors.text
        // The faint full-volume waves behind the speaker's lit ones
        iconTrackColor: theme.colors.textDisabled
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
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        // Popup icons; device is the speaker on each output device
        popupIcons {
            check: theme.icons.check
            open: theme.icons.externalLink
            expand: theme.icons.chevronDown
            collapse: theme.icons.chevronUp
            device: theme.icons.speaker
        }
        popupIconFont.family: theme.iconFontFamily
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        // Each device's glyph, the mark on the device in use, and the arrow of the settings link
        deviceIconSize: 14 + theme.iconSizeAdjust
        checkIconSize: 12 + theme.iconSizeAdjust
        footerIconSize: 11 + theme.iconSizeAdjust
        popupOpenDuration: theme.popup.openDuration
        popupCloseDuration: theme.popup.closeDuration
        popupTextColor: theme.colors.text
        popupSecondaryBackgroundColor: theme.colors.backgroundSecondary
        popupDividerColor: theme.colors.divider
        popupSecondaryTextColor: theme.colors.textSecondary
        popupTertiaryTextColor: theme.colors.textTertiary
        popupHoverColor: theme.colors.hover
        popupSelectedColor: theme.colors.selected
        popupCardColor: theme.colors.card
        popupCardBorderColor: theme.colors.cardBorder
        // Text and accent in the popup
        accentColor: theme.colors.accent
    }
}
