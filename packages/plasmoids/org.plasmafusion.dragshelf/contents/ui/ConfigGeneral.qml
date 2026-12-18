// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page

    property alias cfg_maxItems: maxItems.value
    property alias cfg_autoClearOnDragOut: autoClearOnDragOut.checked
    property alias cfg_openOnDrop: openOnDrop.checked
    property string cfg_pocketEdge

    // The configuration dialog passes every key's default value as cfg_<key>Default.
    property int cfg_maxItemsDefault
    property bool cfg_autoClearOnDragOutDefault
    property bool cfg_openOnDropDefault
    property string cfg_pocketEdgeDefault

    Kirigami.FormLayout {
        RowLayout {
            Kirigami.FormData.label: i18nc("@label:spinbox", "Maximum staged items:")
            QQC2.SpinBox {
                id: maxItems
                objectName: "maxItemsSpinBox"
                Accessible.name: i18nc("@label:spinbox", "Maximum staged items")
                from: 1
                to: 64
            }
            QQC2.Label {
                text: i18nc("@label unit of the spin box", "files")
            }
        }

        QQC2.ComboBox {
            id: pocketEdge
            Kirigami.FormData.label: i18nc("@label:listbox", "Pocket position:")
            Accessible.name: i18nc("@label:listbox", "Pocket position")
            textRole: "label"
            valueRole: "value"
            model: [
                { "label": i18nc("@item:inlistbox pocket screen edge", "Right edge"), "value": "right" },
                { "label": i18nc("@item:inlistbox pocket screen edge", "Left edge"), "value": "left" },
                { "label": i18nc("@item:inlistbox pocket screen edge", "Center"), "value": "center" }
            ]
            currentIndex: Math.max(0, model.findIndex(entry => entry.value === page.cfg_pocketEdge))
            onActivated: page.cfg_pocketEdge = currentValue
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        QQC2.CheckBox {
            id: openOnDrop
            Kirigami.FormData.label: i18nc("@title:group", "Behavior:")
            text: i18nc("@option:check", "Open shelf pocket automatically when files are dropped")
        }

        QQC2.CheckBox {
            id: autoClearOnDragOut
            text: i18nc("@option:check", "Clear items automatically after dragging them out")
        }
    }
}
