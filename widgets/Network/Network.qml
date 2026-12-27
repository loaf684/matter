import Yasb.Widgets

// YASB's Network with its settings; change any value here
Network {
    visible: theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Network") : true

    settings {
        // Label placeholders: {name}, {signal}, {ip}; {signal} and {ip} are empty without a value. An empty label shows
        // only the icon.
        label: ""
        alternateLabel: "{name}"
        // How often to read the signal bars of Wi-Fi without location access and of mobile, in ms (500 to 60000). With
        // location access, Windows reports each change of the exact Wi-Fi signal.
        signalInterval: 1000
        // Hide the widget while the internet goes through a cable
        hideIfEthernet: false
        iconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        // Wi-Fi and mobile signal glyphs, weakest first; the strongest forms a faint background.
        wifiIcons: [theme.icons.wifi0, theme.icons.wifi1, theme.icons.wifi2, theme.icons.wifi3]
        mobileIcons: [theme.icons.mobile0, theme.icons.mobile1, theme.icons.mobile2, theme.icons.mobile3, theme.icons.mobile4]
        ethernetIcon: theme.icons.ethernet
        // Other connections, such as a VPN adapter
        otherIcon: theme.icons.globe
        disconnectedIcon: theme.icons.wifiOff
        // Shown small over the icon while the connection has no internet
        noInternetIcon: theme.icons.alert
        // Windows' caution colors, so the badge stands out from the icon
        noInternetColor: theme.colors.warning
        popupWidth: 344
        // Where the popup lines up with the widget: left, center or right; top, center or bottom on a vertical bar
        popupAlignment: "center"
        // Scroll the network list when it exceeds this height.
        maxListHeight: 320
        errorColor: theme.colors.critical
        // Text for each Wi-Fi error code
        errorTexts: ({
                accessDenied: "Location services are turned off",
                scanFailed: "Could not search for networks",
                radioDenied: "Could not turn Wi-Fi on or off",
                connectFailed: "Could not connect",
                invalidCredential: "Wrong password",
                networkNotAvailable: "Network not available",
                timeout: "The connection timed out",
                accessRevoked: "Access to Wi-Fi was revoked",
                unsupportedAuthenticationProtocol: "This network's security is not supported"
            })
        // Text on the bar takes the theme's colour, and labels the bar's font; parts set in font replace the bar's
        textColor: theme.colors.text
        // Glyphs take the theme's icon font, each part unless the widget file sets it
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        // The popup: the theme's, unless set here
        popupColor: theme.popup.background
        popupBorderColor: theme.popup.border
        popupTextColor: theme.colors.text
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
        // The Wi-Fi heading
        popupStrongFont.family: theme.popup.font.family
        popupStrongFont.pixelSize: 13
        popupStrongFont.weight: 750
        popupStrongFont.variableAxes: theme.popup.font.variableAxes
        popupIcons {
            refresh: theme.icons.refresh
            wifi: theme.icons.wifi3
            // Wi-Fi networks in the list, with and without a password, weakest signal first
            secured: [theme.icons.wifi0, theme.icons.wifi1, theme.icons.wifi2, theme.icons.wifi3]
            unsecured: [theme.icons.wifi0, theme.icons.wifi1, theme.icons.wifi2, theme.icons.wifi3]
        }
        popupIconFont.family: theme.iconFontFamily
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        // The Wi-Fi glyph beside it, and the refresh glyph
        wifiIconSize: 20 + theme.iconSizeAdjust
        popupIconSize: 14 + theme.iconSizeAdjust
        popupOpenDuration: theme.popup.openDuration
        popupCloseDuration: theme.popup.closeDuration
        // The right-click menu on a network: the theme's, unless set here
        menuWidth: 200
        menuColor: theme.menu.background
        menuBorderColor: theme.menu.border
        menuTextColor: theme.colors.text
        menuRadius: theme.menu.radius
        menuFont: theme.menu.font
        // Milliseconds the right-click menu takes to fade in
        menuOpenDuration: theme.menu.openDuration
        // The icons in the text fields' right-click menu
        menuIconSize: 16
        popupSecondaryBackgroundColor: theme.colors.backgroundSecondary
        popupDividerColor: theme.colors.divider
        popupSecondaryTextColor: theme.colors.textSecondary
        popupTertiaryTextColor: theme.colors.textTertiary
        popupHoverColor: theme.colors.hover
        popupCardColor: theme.colors.card
        popupCardBorderColor: theme.colors.cardBorder
    }
}
