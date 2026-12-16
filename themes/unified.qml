import QtQuick
import Yasb.Themes

// One look for the whole bar: deep blue-charcoal surfaces, white text scale,
// a single blue accent, 12px corners on popups and menus.
// Text: Google Sans Flex. Icons: Lucide (see the widgets' settings).
Theme {
    colors {
        text: dark ? "#FFFFFF" : Qt.alpha("#000000", 0.894)
        textSecondary: dark ? Qt.alpha("#FFFFFF", 0.77) : Qt.alpha("#000000", 0.62)
        textTertiary: dark ? Qt.alpha("#FFFFFF", 0.53) : Qt.alpha("#000000", 0.447)
        textDisabled: dark ? Qt.alpha("#FFFFFF", 0.36) : Qt.alpha("#000000", 0.36)
        textOnAccent: "#FFFFFF"
        background: dark ? "#171923" : "#F3F3F3"
        backgroundSecondary: dark ? Qt.alpha("#FFFFFF", 0.05) : Qt.alpha("#000000", 0.024)
        card: dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#FFFFFF", 0.7)
        cardBorder: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        border: dark ? Qt.alpha("#FFFFFF", 0.14) : "#D9D9D9"
        divider: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        hover: dark ? Qt.alpha("#FFFFFF", 0.10) : Qt.alpha("#000000", 0.035)
        pressed: dark ? Qt.alpha("#FFFFFF", 0.14) : Qt.alpha("#000000", 0.024)
        selected: dark ? Qt.alpha("#FFFFFF", 0.13) : Qt.alpha("#000000", 0.035)
        control: dark ? Qt.alpha("#FFFFFF", 0.07) : Qt.alpha("#FFFFFF", 0.7)
        controlHover: dark ? Qt.alpha("#FFFFFF", 0.11) : Qt.alpha("#F9F9F9", 0.5)
        controlPressed: dark ? Qt.alpha("#FFFFFF", 0.15) : Qt.alpha("#F9F9F9", 0.3)
        controlBorder: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        smoke: Qt.alpha("#000000", 0.3)
        accent: "#5EA0FF"
        success: dark ? "#6CCB5F" : "#0F7B0F"
        warning: dark ? "#FCE100" : "#9D5D00"
        critical: dark ? "#FF6464" : "#C42B1C"
    }

    bar {
        background: Qt.alpha(colors.background, 0.78)
        border: colors.border
        font.family: "Google Sans Flex"
        font.pixelSize: 13
        iconFont.family: "Segoe Fluent Icons"
        iconFont.pixelSize: 16
    }

    popup {
        background: Qt.rgba(0.03, 0.03, 0.05, 0.28)
        border: colors.border
        radius: 12
        gap: 10
        openDuration: 180
        closeDuration: 140
        font.family: "Google Sans Flex"
        iconFont.family: "Segoe Fluent Icons"
    }

    menu {
        background: Qt.rgba(0.03, 0.03, 0.05, 0.28)
        border: colors.border
        radius: 12
        font.family: "Google Sans Flex"
        font.pixelSize: 13
        openDuration: 150
    }
}
