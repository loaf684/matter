import Yasb.Widgets

// YASB's Notifications with its settings; change any value here
Notifications {
    settings {
        hideEmpty: false
        popupWidth: 364
        // The popup grows with its notifications up to this height
        popupHeight: 544
        // The bell on the bar, drawn in iconFont and the text colour, and the one while Do Not Disturb is on
        icon: theme.icons.bell
        doNotDisturbIcon: theme.icons.bellOff
        iconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        // Text on the bar takes the theme's colour, and labels the bar's font; parts set in font replace the bar's
        textColor: theme.colors.text
        // Glyphs take the theme's icon font, each part unless the widget file sets it
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        // The dot on the bar while there are notifications
        badgeColor: theme.colors.critical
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
        popupIcons {
            doNotDisturb: theme.icons.bellOff
            clearAll: theme.icons.trash
            // The X on each app's group and on each notification
            dismiss: theme.icons.close
            empty: theme.icons.bell
            open: theme.icons.externalLink
        }
        popupIconFont.family: theme.iconFontFamily
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        // The glyph when there are no notifications, and the arrow of the settings link
        emptyIconSize: 28 + theme.iconSizeAdjust
        footerIconSize: 11 + theme.iconSizeAdjust
        // Each app's name over its notifications; each notification's title, age and attribution
        appNameFont.family: theme.popup.font.family
        appNameFont.pixelSize: 12
        appNameFont.weight: 750
        appNameFont.variableAxes: theme.popup.font.variableAxes
        notificationTitleFont.family: theme.popup.font.family
        notificationTitleFont.pixelSize: 13
        notificationTitleFont.weight: 750
        notificationTitleFont.variableAxes: theme.popup.font.variableAxes
        timeFont.family: theme.popup.font.family
        timeFont.pixelSize: 11
        timeFont.weight: theme.popup.font.weight
        timeFont.variableAxes: theme.popup.font.variableAxes
        attributionFont.family: theme.popup.font.family
        attributionFont.pixelSize: 11
        attributionFont.weight: theme.popup.font.weight
        attributionFont.variableAxes: theme.popup.font.variableAxes
        popupOpenDuration: theme.popup.openDuration
        popupCloseDuration: theme.popup.closeDuration
        popupSecondaryTextColor: theme.colors.textSecondary
        popupTextColor: theme.colors.text
        popupSecondaryBackgroundColor: theme.colors.backgroundSecondary
        popupDividerColor: theme.colors.divider
        popupHoverColor: theme.colors.hover
        popupSelectedColor: theme.colors.selected
        popupCardColor: theme.colors.card
        popupCardBorderColor: theme.colors.cardBorder
    }
}
