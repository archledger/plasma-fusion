/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCMUtils
import org.kde.plasma.plasmoid
import org.kde.plasma.private.kicker as Kicker

import "../code/launcher.js" as Launcher
import "../code/commands.js" as Commands

KCMUtils.SimpleKCM {
    id: page

    property string cfg_buttonStyle
    property alias cfg_designLabels: designLabels.checked
    property alias cfg_dimBackground: dimBackground.checked
    property alias cfg_showRecommended: showRecommended.checked
    property alias cfg_showRecentApps: showRecentApps.checked
    property alias cfg_showPlaces: showPlaces.checked
    property alias cfg_bottomOffset: bottomOffset.value
    property alias cfg_searchFiles: searchFiles.checked
    property alias cfg_searchTools: searchTools.checked
    property alias cfg_searchWindows: searchWindows.checked
    property alias cfg_searchBrowserTabs: searchBrowserTabs.checked
    property string cfg_quickKeys

    // Keys this page does not edit. The settings dialog passes every key in and writes every
    // declared one back, so they are declared (no warnings) and refreshed from the live
    // configuration just before saving (nothing written meanwhile is overwritten).
    property var cfg_favorites
    property bool cfg_favoritesPortedToKAstats
    property string cfg_favoritesClientId
    property string cfg_openRequest
    property string cfg_glass
    // Kicker's "Hide Application" list, edited by "Hidden apps" below: the apps chosen there are
    // shown again; apps hidden in the launcher while the page is open stay hidden (saveConfig()).
    property var cfg_hiddenApplications
    property var unhidden: []

    // The dialog also passes each key's default value.
    property var cfg_favoritesDefault
    property bool cfg_favoritesPortedToKAstatsDefault
    property string cfg_favoritesClientIdDefault
    property bool cfg_designLabelsDefault
    property string cfg_buttonStyleDefault
    property bool cfg_dimBackgroundDefault
    property int cfg_bottomOffsetDefault
    property bool cfg_showRecommendedDefault
    property bool cfg_showRecentAppsDefault
    property bool cfg_showPlacesDefault
    property string cfg_openRequestDefault
    property var cfg_hiddenApplicationsDefault
    property string cfg_glassDefault
    property bool cfg_searchFilesDefault
    property bool cfg_searchToolsDefault
    property bool cfg_searchWindowsDefault
    property bool cfg_searchBrowserTabsDefault
    property string cfg_quickKeysDefault

    BuiltinActionText {
        id: actionText
    }

    readonly property var quickKeyEntries: Commands.parseQuickKeys(cfg_quickKeys)
    property string quickKeyError: ""
    readonly property var quickKeyTargetOptions: {
        const opts = [];
        for (let i = 0; i < Commands.BUILTIN_ACTIONS.length; ++i) {
            const act = Commands.BUILTIN_ACTIONS[i];
            opts.push({ text: actionText.titleFor(act.id, act.title), value: "action:" + act.id });
        }
        opts.push({ text: i18nc("@item:inlistbox", "App (.desktop id)…"), value: "custom:app" });
        opts.push({ text: i18nc("@item:inlistbox", "Workspace set (id)…"), value: "custom:workspace-set" });
        opts.push({ text: i18nc("@item:inlistbox", "Search query…"), value: "custom:query" });
        return opts;
    }

    function quickKeyErrorMessage(code: string): string {
        if (code === "empty_key") {
            return i18nc("@info:status", "Enter a key alias first (for example, cc).");
        }
        if (code === "key_too_long") {
            return i18nc("@info:status", "Key alias must be at most %1 characters.", Commands.MAX_KEY_LENGTH);
        }
        if (code === "invalid_key") {
            return i18nc("@info:status", "Key alias must start with a letter or digit and use only letters, digits, '.', '_' or '-'.");
        }
        if (code === "empty_target") {
            return i18nc("@info:status", "Enter a target value for this quick key.");
        }
        if (code === "target_too_long") {
            return i18nc("@info:status", "Target value exceeds the maximum length.");
        }
        if (code === "invalid_target") {
            return i18nc("@info:status", "Target must be a built-in action, a valid .desktop id, a workspace set id, or a search query.");
        }
        if (code === "duplicate_key") {
            return i18nc("@info:status", "That key alias is already in use.");
        }
        if (code === "capacity") {
            return i18nc("@info:status", "Quick key limit reached (%1). Remove one before adding another.", Commands.MAX_QUICK_KEYS);
        }
        return i18nc("@info:status", "Could not save quick key.");
    }

    function quickKeySummary(entry: var): string {
        if (!entry || typeof entry !== "object") {
            return "";
        }
        const target = String(entry.target || "");
        if (target.indexOf("action:") === 0) {
            const act = Commands.builtinActionById(target.slice(7));
            if (act) {
                const label = String(entry.label || "");
                return (label.length > 0 && label !== act.title) ? label : actionText.titleFor(act.id, act.title);
            }
            return entry.label || target;
        }
        if (target.indexOf("app:") === 0) {
            return i18nc("@info %1 desktop id", "App: %1", target.slice(4));
        }
        if (target.indexOf("workspace-set:") === 0) {
            return i18nc("@info %1 workspace set id", "Workspace set: %1", target.slice(14));
        }
        if (target.indexOf("query:") === 0) {
            return i18nc("@info %1 search query", "Query: %1", target.slice(6));
        }
        return target;
    }

    function addQuickKeyEntry(): void {
        const selected = String(quickKeyTargetKind.currentValue || "");
        let target = selected;
        if (selected === "custom:app") {
            const rawApp = quickKeyCustomValue.text.trim();
            target = rawApp.length === 0 ? "" : (rawApp.indexOf("app:") === 0 ? rawApp : "app:" + rawApp);
        } else if (selected === "custom:workspace-set") {
            const rawSet = quickKeyCustomValue.text.trim();
            target = rawSet.length === 0 ? "" : (rawSet.indexOf("workspace-set:") === 0 ? rawSet : "workspace-set:" + rawSet);
        } else if (selected === "custom:query") {
            const rawQuery = quickKeyCustomValue.text.trim();
            target = rawQuery.length === 0 ? "" : (rawQuery.indexOf("query:") === 0 ? rawQuery : "query:" + rawQuery);
        }
        const res = Commands.upsertQuickKey(page.quickKeyEntries, {
            key: quickKeyInput.text,
            target: target,
            label: ""
        });
        if (res.error !== "") {
            page.quickKeyError = page.quickKeyErrorMessage(res.error);
            return;
        }
        page.quickKeyError = "";
        page.cfg_quickKeys = Commands.serializeQuickKeys(res.items);
        quickKeyInput.text = "";
        quickKeyCustomValue.text = "";
    }

    function removeQuickKeyEntry(key: string): void {
        page.quickKeyError = "";
        const next = Commands.removeQuickKey(page.quickKeyEntries, key);
        page.cfg_quickKeys = next.length > 0 ? Commands.serializeQuickKeys(next) : "";
    }

    function saveConfig() {
        const config = Plasmoid.configuration;
        cfg_favorites = config.favorites;
        cfg_favoritesPortedToKAstats = config.favoritesPortedToKAstats;
        cfg_favoritesClientId = config.favoritesClientId;
        cfg_openRequest = config.openRequest;
        saveHidden(config.hiddenApplications);
        // written by the settings module and the power service
        cfg_glass = config.glass;
    }

    // The hidden list to write: the live one (the launcher may have hidden apps meanwhile)
    // without the apps shown again since the last save. They are forgotten once saved, so an app
    // the launcher hides again after an Apply stays hidden at the next Apply or OK.
    function saveHidden(live: var): void {
        cfg_hiddenApplications = Launcher.withoutUnhidden(live, unhidden);
        unhidden = [];
    }

    // Shows hidden apps again (ids as Kicker stores them, "org.kde.kcalc.desktop").
    function unhide(ids: var): void {
        unhidden = unhidden.concat(ids);
        cfg_hiddenApplications = Launcher.withoutUnhidden(cfg_hiddenApplications, ids);
    }
    readonly property var hiddenIds: Launcher.withoutUnhidden(cfg_hiddenApplications, [])

    // Names and icons of the hidden apps. The menu leaves hidden apps out, so they are looked up
    // as favourites are (an app that is no longer installed keeps its id as its name).
    Kicker.SimpleFavoritesModel {
        id: hiddenInfo
        favorites: page.hiddenIds
    }
    Instantiator {
        id: hiddenInfoReader
        model: hiddenInfo
        delegate: QtObject {
            required property string favoriteId
            required property string display
            required property var decoration
        }
    }
    function appInfo(id: string): var {
        for (let i = 0; i < hiddenInfoReader.count; ++i) {
            const entry = hiddenInfoReader.objectAt(i);
            if (entry && Launcher.appId(entry.favoriteId) === id) {
                return { "name": entry.display || id, "icon": entry.decoration || "application-x-executable" };
            }
        }
        return { "name": id.replace(/\.desktop$/, ""), "icon": "application-x-executable" };
    }

    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: buttonStyle
            Kirigami.FormData.label: i18nc("@label:listbox", "Panel button:")
            textRole: "text"
            valueRole: "value"
            model: [
                { text: i18nc("@item:inlistbox", "Automatic (tile in the dock, pill in the top bar)"), value: "auto" },
                { text: i18nc("@item:inlistbox", "Logo only"), value: "icon" },
                { text: i18nc("@item:inlistbox", "Hidden (open with Meta)"), value: "hidden" },
            ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(page.cfg_buttonStyle))
            onActivated: page.cfg_buttonStyle = currentValue
        }

        QQC2.CheckBox {
            id: designLabels
            Kirigami.FormData.label: i18nc("@label", "Pinned apps:")
            text: i18nc("@option:check", "Use short names (Files, Browser, Terminal…)")
        }

        QQC2.CheckBox {
            id: showRecommended
            text: i18nc("@option:check", "Show recently used files")
        }

        QQC2.CheckBox {
            id: showRecentApps
            text: i18nc("@option:check the launcher's Recent chip", "Show the Recent chip (recently and often used apps)")
        }

        QQC2.CheckBox {
            id: showPlaces
            text: i18nc("@option:check the launcher's Places chip", "Show the Places chip (places, drives and recent folders)")
        }

        QQC2.CheckBox {
            id: searchFiles
            Kirigami.FormData.label: i18nc("@label", "Search:")
            text: i18nc("@option:check", "Files and folders")
        }

        QQC2.CheckBox {
            id: searchTools
            text: i18nc("@option:check", "Calculators and local tools")
        }

        QQC2.CheckBox {
            id: searchWindows
            text: i18nc("@option:check", "Open windows")
        }

        QQC2.CheckBox {
            id: searchBrowserTabs
            text: i18nc("@option:check", "Open browser tabs (opt-in; requires Plasma Browser Integration)")
        }

        ColumnLayout {
            id: quickKeysSection
            Kirigami.FormData.label: i18nc("@label", "Quick keys:")
            Kirigami.FormData.labelAlignment: Qt.AlignTop
            spacing: Kirigami.Units.smallSpacing

            QQC2.Label {
                visible: page.quickKeyEntries.length === 0
                Layout.maximumWidth: Kirigami.Units.gridUnit * 24
                wrapMode: Text.WordWrap
                text: i18nc("@info", "None. Add a short key (for example, cc) to trigger an action, app or search at the top of results.")
            }

            Repeater {
                model: page.quickKeyEntries
                delegate: RowLayout {
                    id: quickKeyRow
                    required property var modelData
                    spacing: Kirigami.Units.smallSpacing

                    QQC2.Label {
                        Layout.minimumWidth: Kirigami.Units.gridUnit * 4
                        font.bold: true
                        text: quickKeyRow.modelData.key
                        elide: Text.ElideRight
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: Kirigami.Units.gridUnit * 10
                        text: page.quickKeySummary(quickKeyRow.modelData)
                        elide: Text.ElideRight
                    }
                    QQC2.Button {
                        objectName: "removeQuickKey:" + quickKeyRow.modelData.key
                        text: i18nc("@action:button remove a configured quick key", "Remove")
                        icon.name: "edit-delete-remove"
                        Accessible.name: i18nc("@action:button %1 quick key", "Remove quick key %1", quickKeyRow.modelData.key)
                        onClicked: page.removeQuickKeyEntry(quickKeyRow.modelData.key)
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.TextField {
                    id: quickKeyInput
                    objectName: "quickKeyInput"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 7
                    placeholderText: i18nc("@info:placeholder", "Key (e.g. cc)")
                    Accessible.name: i18nc("@label:textbox", "Quick key alias")
                    maximumLength: Commands.MAX_KEY_LENGTH
                    onTextChanged: page.quickKeyError = ""
                    onAccepted: page.addQuickKeyEntry()
                }

                QQC2.ComboBox {
                    id: quickKeyTargetKind
                    objectName: "quickKeyTargetKind"
                    Layout.fillWidth: true
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 12
                    textRole: "text"
                    valueRole: "value"
                    model: page.quickKeyTargetOptions
                    Accessible.name: i18nc("@label:listbox", "Quick key target")
                    onActivated: page.quickKeyError = ""
                }

                QQC2.Button {
                    id: addQuickKeyButton
                    objectName: "addQuickKey"
                    text: i18nc("@action:button add a quick key", "Add")
                    icon.name: "list-add"
                    onClicked: page.addQuickKeyEntry()
                }
            }

            QQC2.TextField {
                id: quickKeyCustomValue
                objectName: "quickKeyCustomValue"
                visible: quickKeyTargetKind.currentValue === "custom:app"
                    || quickKeyTargetKind.currentValue === "custom:workspace-set"
                    || quickKeyTargetKind.currentValue === "custom:query"
                Layout.fillWidth: true
                placeholderText: quickKeyTargetKind.currentValue === "custom:app"
                    ? i18nc("@info:placeholder", "org.kde.dolphin.desktop")
                    : (quickKeyTargetKind.currentValue === "custom:workspace-set"
                        ? i18nc("@info:placeholder", "coding")
                        : i18nc("@info:placeholder", "Search query text"))
                Accessible.name: quickKeyTargetKind.currentValue === "custom:app"
                    ? i18nc("@label:textbox", "Application desktop ID")
                    : (quickKeyTargetKind.currentValue === "custom:workspace-set"
                        ? i18nc("@label:textbox", "Workspace set ID")
                        : i18nc("@label:textbox", "Search query text"))
                maximumLength: Commands.MAX_TARGET_LENGTH
                onTextChanged: page.quickKeyError = ""
                onAccepted: page.addQuickKeyEntry()
            }

            QQC2.Label {
                id: quickKeyErrorLabel
                visible: page.quickKeyError.length > 0
                Layout.fillWidth: true
                Layout.maximumWidth: Kirigami.Units.gridUnit * 24
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.negativeTextColor
                text: page.quickKeyError
            }
        }

        QQC2.CheckBox {
            id: dimBackground
            Kirigami.FormData.label: i18nc("@label", "Appearance:")
            text: i18nc("@option:check", "Dim the desktop while the launcher is open")
        }

        // Kicker's "Hide Application" (an app's menu in the launcher) has no list of its own to
        // undo it; "Unhide Applications in this Submenu" in the menus stays as well.
        ColumnLayout {
            id: hiddenApps
            Kirigami.FormData.label: i18nc("@label", "Hidden apps:")
            Kirigami.FormData.labelAlignment: Qt.AlignTop
            spacing: Kirigami.Units.smallSpacing

            QQC2.Label {
                visible: page.hiddenIds.length === 0
                Layout.maximumWidth: Kirigami.Units.gridUnit * 22
                wrapMode: Text.WordWrap
                text: i18nc("@info", "None. Right-click an app in the launcher and choose Hide Application to hide it.")
            }

            Repeater {
                model: page.hiddenIds
                delegate: RowLayout {
                    id: hiddenRow
                    required property string modelData
                    readonly property var info: {
                        // Re-read when the names arrive.
                        hiddenInfoReader.count;
                        return page.appInfo(modelData);
                    }
                    spacing: Kirigami.Units.smallSpacing

                    Kirigami.Icon {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                        source: hiddenRow.info.icon
                    }
                    QQC2.Label {
                        Layout.minimumWidth: Kirigami.Units.gridUnit * 10
                        text: hiddenRow.info.name
                        elide: Text.ElideRight
                    }
                    QQC2.Button {
                        objectName: "unhide:" + hiddenRow.modelData
                        text: i18nc("@action:button show a hidden app in the launcher again", "Show")
                        icon.name: "view-visible"
                        Accessible.name: i18nc("@action:button %1 app name", "Show %1 in the launcher", hiddenRow.info.name)
                        onClicked: page.unhide([hiddenRow.modelData])
                    }
                }
            }

            QQC2.Button {
                visible: page.hiddenIds.length > 1
                objectName: "unhideAll"
                text: i18nc("@action:button", "Show All")
                icon.name: "view-visible"
                onClicked: page.unhide(page.hiddenIds)
            }
        }

        QQC2.SpinBox {
            id: bottomOffset
            Kirigami.FormData.label: i18nc("@label:spinbox", "Distance from the bottom edge:")
            from: 0
            to: 600
            textFromValue: (value, locale) => i18nc("@item:valuesuffix pixels", "%1 px", value)
        }
    }
}
