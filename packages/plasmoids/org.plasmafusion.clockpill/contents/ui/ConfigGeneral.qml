/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasmoid

import "../code/formats.js" as Formats

KCM.SimpleKCM {
    id: page

    property alias cfg_showWorkspaces: showWorkspaces.checked
    property alias cfg_wheelSwitchesWorkspaces: wheelSwitches.checked
    property alias cfg_showLayoutControl: showLayoutControl.checked
    property alias cfg_showDate: showDate.checked
    property string cfg_dateFormat
    property alias cfg_customDateFormat: customDateFormat.text
    property int cfg_use24hFormat
    property alias cfg_showSeconds: showSeconds.checked
    property int cfg_firstDayOfWeek
    property alias cfg_popupGap: popupGap.value
    property alias cfg_centerInPanel: centerInPanel.checked
    property alias cfg_menuSearch: menuSearch.checked
    // Every key of main.xml needs a cfg_ property on every page, and its default a
    // cfg_<key>Default, or the settings dialog warns ("Setting initial properties failed").
    // Keys this page does not edit (the other pages' and the widget's own). The dialog writes
    // every declared key back on Apply, so they are refreshed from the live configuration just
    // before saving (nothing written meanwhile is lost).
    property var cfg_selectedTimeZones: ["Local"]
    property var cfg_enabledCalendarPlugins: []
    property bool cfg_widthBudget: true
    property string cfg_menuPolicy: "centre"
    property bool cfg_menuCompacted: false
    property string cfg_debugAction: ""
    property string cfg_layoutRequest: ""
    property string cfg_layoutResponse: ""

    // The configuration dialog also hands every key's default value to the page.
    property bool cfg_showWorkspacesDefault
    property bool cfg_wheelSwitchesWorkspacesDefault
    property bool cfg_showLayoutControlDefault
    property bool cfg_showDateDefault
    property string cfg_dateFormatDefault
    property string cfg_customDateFormatDefault
    property int cfg_use24hFormatDefault
    property bool cfg_showSecondsDefault
    property int cfg_firstDayOfWeekDefault
    property int cfg_popupGapDefault
    property bool cfg_centerInPanelDefault
    property bool cfg_menuSearchDefault
    property var cfg_selectedTimeZonesDefault: ["Local"]
    property var cfg_enabledCalendarPluginsDefault: []
    property bool cfg_widthBudgetDefault
    property string cfg_menuPolicyDefault
    property bool cfg_menuCompactedDefault
    property string cfg_debugActionDefault
    property string cfg_layoutRequestDefault
    property string cfg_layoutResponseDefault

    function saveConfig() {
        const config = Plasmoid.configuration;
        // edited on the Time zones and Calendar pages
        cfg_selectedTimeZones = config.selectedTimeZones;
        cfg_enabledCalendarPlugins = config.enabledCalendarPlugins;
        // no control in the dialog; the width budget writes menuCompacted itself
        cfg_widthBudget = config.widthBudget;
        cfg_menuPolicy = config.menuPolicy;
        cfg_menuCompacted = config.menuCompacted;
        // requests written through desktop scripting
        cfg_debugAction = config.debugAction;
        // the layout request the clock writes itself, and the answer the placement script writes
        // through desktop scripting ("Workspace layout state" in docs/parts/shell-topbar.md)
        cfg_layoutRequest = config.layoutRequest;
        cfg_layoutResponse = config.layoutResponse;
    }

    readonly property date sample: new Date()

    Kirigami.FormLayout {
        QQC2.CheckBox {
            id: showWorkspaces
            Kirigami.FormData.label: i18nc("@title:group", "Workspaces:")
            text: i18nc("@option:check", "Show the workspace dots")
        }

        QQC2.CheckBox {
            id: wheelSwitches
            text: i18nc("@option:check", "Scroll over the pill to switch workspaces")
        }

        QQC2.CheckBox {
            id: showLayoutControl
            text: i18nc("@option:check", "Show the dynamic tiling control")
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18nc("@info:tooltip", "Floating, Master/Stack, Dwindle, or Columns for the current workspace, shown only where workspace layouts are available. Tiling shortcuts work either way.")
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        QQC2.CheckBox {
            id: showDate
            Kirigami.FormData.label: i18nc("@title:group", "Date:")
            text: i18nc("@option:check", "Show the date")
        }

        QQC2.ComboBox {
            id: dateFormat
            Accessible.name: i18nc("@label:listbox", "Date format")
            enabled: showDate.checked
            textRole: "label"
            valueRole: "value"
            model: [
                {
                    "label": i18nc("@item:inlistbox %1 is an example date", "Automatic (%1)",
                                   Qt.locale().toString(page.sample, Formats.shortDateFormat(Qt.locale(), Qt.locale().dateFormat(Locale.LongFormat)))),
                    "value": "auto"
                },
                { "label": i18nc("@item:inlistbox", "Custom"), "value": "custom" }
            ]
            // From the model itself: indexOfValue() is -1 until the model is read, which left the
            // combo on its first entry.
            currentIndex: Math.max(0, model.findIndex(entry => entry.value === page.cfg_dateFormat))
            onActivated: page.cfg_dateFormat = currentValue
        }

        RowLayout {
            visible: dateFormat.currentValue === "custom"
            enabled: showDate.checked
            QQC2.TextField {
                id: customDateFormat
                Accessible.name: i18nc("@label:textbox", "Custom date format")
                Layout.preferredWidth: Kirigami.Units.gridUnit * 10
            }
            QQC2.Label {
                text: Qt.locale().toString(page.sample, customDateFormat.text)
                opacity: 0.7
            }
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        QQC2.ComboBox {
            id: hourFormat
            Kirigami.FormData.label: i18nc("@label:listbox", "Time:")
            textRole: "label"
            valueRole: "value"
            model: [
                { "label": i18nc("@item:inlistbox", "Use region settings"), "value": 1 },
                { "label": i18nc("@item:inlistbox", "12-hour"), "value": 0 },
                { "label": i18nc("@item:inlistbox", "24-hour"), "value": 2 }
            ]
            // From the model itself: indexOfValue() is -1 until the model is read, which left the
            // combo on its first entry.
            currentIndex: Math.max(0, model.findIndex(entry => entry.value === page.cfg_use24hFormat))
            onActivated: page.cfg_use24hFormat = currentValue
        }

        QQC2.Button {
            text: i18nc("@action:button", "Change Region Settings…")
            icon.name: "preferences-desktop-locale"
            onClicked: KCM.KCMLauncher.openSystemSettings("kcm_regionandlang")
        }
        QQC2.CheckBox {
            id: showSeconds
            text: i18nc("@option:check", "Show seconds")
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        QQC2.ComboBox {
            id: firstDay
            Kirigami.FormData.label: i18nc("@label:listbox", "First day of week:")
            textRole: "label"
            valueRole: "value"
            model: [{ "label": i18nc("@item:inlistbox", "Use region settings"), "value": -1 }].concat(
                [0, 1, 2, 3, 4, 5, 6].map(day => ({ "label": Qt.locale().dayName(day), "value": day })))
            // From the model itself: indexOfValue() is -1 until the model is read, which left the
            // combo on its first entry.
            currentIndex: Math.max(0, model.findIndex(entry => entry.value === page.cfg_firstDayOfWeek))
            onActivated: page.cfg_firstDayOfWeek = currentValue
        }

        QQC2.CheckBox {
            id: centerInPanel
            Kirigami.FormData.label: i18nc("@title:group", "Position:")
            text: i18nc("@option:check", "Keep the pill on the middle of the panel")
        }

        QQC2.CheckBox {
            id: menuSearch
            Kirigami.FormData.label: i18nc("@title:group", "Global menu:")
            text: i18nc("@option:check", "Show the Search entry")
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18nc("@info:tooltip", "Off by default: Plasma's global menu can crash the shell when you type in its Search after the app changes its menus (KDE bug 526561). Shown anyway where plasma-workspace carries the fix.")
        }

        RowLayout {
            Kirigami.FormData.label: i18nc("@label:spinbox", "Calendar gap:")
            QQC2.SpinBox {
                id: popupGap
                Accessible.name: i18nc("@label:spinbox", "Calendar gap")
                from: 0
                to: 40
            }
            QQC2.Label {
                text: i18nc("@label unit of the spin box", "px below the top bar")
            }
        }
    }
}
