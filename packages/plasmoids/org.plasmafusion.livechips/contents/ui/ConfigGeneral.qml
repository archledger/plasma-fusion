// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasmoid

KCM.SimpleKCM {
    id: page

    property alias cfg_alwaysShowIsland: alwaysShowIsland.checked
    property bool cfg_alwaysShowIslandDefault

    // Hidden keys managed by the tablet KWin script and test harnesses. Plasma's settings dialog
    // writes every declared cfg_ property back on Apply, so refresh them from live configuration
    // right before saving so concurrent updates are never overwritten.
    property bool cfg_barHidden
    property bool cfg_barHiddenDefault
    property string cfg_noticeRequest
    property string cfg_noticeRequestDefault
    property string cfg_islandRequest
    property string cfg_islandRequestDefault

    function saveConfig(): void {
        const config = Plasmoid.configuration;
        cfg_barHidden = config.barHidden;
        cfg_noticeRequest = config.noticeRequest;
        cfg_islandRequest = config.islandRequest;
    }

    Kirigami.FormLayout {
        QQC2.CheckBox {
            id: alwaysShowIsland
            Kirigami.FormData.label: i18nc("@title:group", "Live Activity pill:")
            text: i18nc("@option:check", "Always show the Live Activity pill")
        }

        QQC2.Label {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            wrapMode: Text.WordWrap
            font: Kirigami.Theme.smallFont
            text: i18nc("@info", "Show the floating Live Activity pill centered below the top bar whenever privacy indicators, screen recordings, Keep awake, music, or paired-phone battery are active. While the top bar is visible, volume and brightness notices stay in Plasma's own pop-up.")
        }
    }
}
