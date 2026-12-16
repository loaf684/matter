import Yasb.Widgets

// YASB's Network with its settings; change any value here
Network {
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
        iconSize: theme.bar.iconFont.pixelSize
        // Wi-Fi and mobile signal glyphs, weakest first; the strongest forms a faint background.
        wifiIcons: ["\ue5f9", "\ue5f8", "\ue5f7", "\ue1ae"]
        mobileIcons: ["\ue263", "\ue261", "\ue262", "\ue260", "\ue25f"]
        ethernetIcon: "\ue125"
        // Other connections, such as a VPN adapter
        otherIcon: "\ue0e8"
        disconnectedIcon: "\ue1af"
        // Shown small over the icon while the connection has no internet
        noInternetIcon: "\ue08d"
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
        iconFont.family: "lucide"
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
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 600
        // The Wi-Fi heading
        popupStrongFont.family: theme.popup.font.family
        popupStrongFont.pixelSize: 13
        popupStrongFont.weight: 600
        popupIcons {
            refresh: "\ue145"
            wifi: "\ue1ae"
            // Wi-Fi networks in the list, with and without a password, weakest signal first
            secured: ["\ue10b", "\ue10b", "\ue10b", "\ue10b"]
            unsecured: ["\ue5f9", "\ue5f8", "\ue5f7", "\ue1ae"]
        }
        popupIconFont.family: "lucide"
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        // The Wi-Fi glyph beside it, and the refresh glyph
        wifiIconSize: 20
        popupIconSize: 14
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
