/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

// Localized titles and descriptions for the built-in launcher Quick Actions in commands.js.
// Literal i18nc() calls keep every string extractable into plasma_applet_org.plasmafusion.launcher
// while commands.js stays pure .pragma library JS testable under Node without Qt.
QtObject {
    id: actionText

    readonly property var localizedMap: ({
        "toggle-nightlight": {
            "title": i18nc("@action:button launcher quick action", "Toggle Night Light"),
            "description": i18nc("@info launcher quick action description", "Warm or restore screen colour"),
        },
        "toggle-darkstyle": {
            "title": i18nc("@action:button launcher quick action", "Toggle Dark Mode"),
            "description": i18nc("@info launcher quick action description", "Switch between Dark and Light theme"),
        },
        "toggle-dnd": {
            "title": i18nc("@action:button launcher quick action", "Toggle Do Not Disturb"),
            "description": i18nc("@info launcher quick action description", "Pause or resume desktop notifications"),
        },
        "toggle-keepawake": {
            "title": i18nc("@action:button launcher quick action", "Toggle Keep Awake"),
            "description": i18nc("@info launcher quick action description", "Prevent screen sleep and locking"),
        },
        "next-favorite-output": {
            "title": i18nc("@action:button launcher quick action", "Next Favorite Output"),
            "description": i18nc("@info launcher quick action description", "Switch to the next connected audio output you starred"),
        },
        "open-clipboard": {
            "title": i18nc("@action:button launcher quick action", "Open Clipboard & Snippets"),
            "description": i18nc("@info launcher quick action description", "Search clipboard history and saved snippets"),
        },
        "plain-clipboard": {
            "title": i18nc("@action:button launcher quick action", "Copy as Plain Text"),
            "description": i18nc("@info launcher quick action description", "Strip formatting from the current clipboard text"),
        },
        "copy-screen-text": {
            "title": i18nc("@action:button launcher quick action", "Copy Text from Screen"),
            "description": i18nc("@info launcher quick action description", "Select a screen area to copy text with OCR"),
        },
        "region-screenshot": {
            "title": i18nc("@action:button launcher quick action", "Take Region Screenshot"),
            "description": i18nc("@info launcher quick action description", "Capture a rectangular area of the screen"),
        },
        "open-quicksettings": {
            "title": i18nc("@action:button launcher quick action", "Open Quick Settings"),
            "description": i18nc("@info launcher quick action description", "Wi-Fi, Bluetooth, audio, power and display controls"),
        },
        "open-presentation": {
            "title": i18nc("@action:button launcher quick action", "Open Presentation"),
            "description": i18nc("@info launcher quick action description", "Check privacy settings before sharing your screen"),
        },
        "open-notifications": {
            "title": i18nc("@action:button launcher quick action", "Open Notifications"),
            "description": i18nc("@info launcher quick action description", "Show Notification Centre"),
        },
        "open-fusion-settings": {
            "title": i18nc("@action:button launcher quick action", "Plasma Fusion Settings"),
            "description": i18nc("@info launcher quick action description", "Appearance, shell, power, tablet and restore"),
        },
        "lock-screen": {
            "title": i18nc("@action:button launcher quick action", "Lock Screen"),
            "description": i18nc("@info launcher quick action description", "Lock this session immediately"),
        },
    })

    function titleFor(actionId: string, fallback: string): string {
        const key = String(actionId || "");
        if (Object.prototype.hasOwnProperty.call(localizedMap, key)) {
            return localizedMap[key].title;
        }
        return String(fallback || "");
    }

    function descriptionFor(actionId: string, fallback: string): string {
        const key = String(actionId || "");
        if (Object.prototype.hasOwnProperty.call(localizedMap, key)) {
            return localizedMap[key].description;
        }
        return String(fallback || "");
    }
}
