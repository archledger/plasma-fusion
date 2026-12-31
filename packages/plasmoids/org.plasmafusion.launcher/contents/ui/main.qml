/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as P5Support
import org.kde.plasma.private.kicker as Kicker
import org.kde.plasma.private.sessions as Sessions
import org.kde.plasma.workspace.dbus as DBus
import org.kde.kcmutils as KCMUtils
import org.kde.kirigami as Kirigami

import "../code/launcher.js" as Launcher
import "../code/commands.js" as Commands
import "../code/context-actions.js" as ContextActions

PlasmoidItem {
    id: root

    // The panel shows the button inline; the menu is a separate window (LauncherWindow)
    // so that it can be centred on the screen instead of anchored to the applet.
    preferredRepresentation: fullRepresentation
    compactRepresentation: null
    fullRepresentation: LauncherButton {
        launcher: root
    }
    switchWidth: 0
    switchHeight: 0
    hideOnWindowDeactivate: true
    activationTogglesExpanded: true

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    Plasmoid.icon: "start-here-kde-symbolic"
    toolTipMainText: i18nc("@info:tooltip", "Start")
    toolTipSubText: i18nc("@info:tooltip", "Apps, recent files and search")

    // Kicker's models read the applet's settings through `appletInterface.configuration`: its
    // "Hide Application" and "Unhide Applications in this Submenu" actions and the hidden apps
    // themselves (hiddenApplications). A PlasmoidItem has no such property in Plasma 6, so without
    // it the menus offered neither action and the list had no effect.
    readonly property QtObject configuration: Plasmoid.configuration
    readonly property bool designLabels: Plasmoid.configuration.designLabels
    readonly property bool showRecommended: Plasmoid.configuration.showRecommended
    // The "Recent" and "Places" chips (Launcher.shownFixedChips()); the chips are built again when
    // either changes.
    readonly property bool showRecentApps: Plasmoid.configuration.showRecentApps
    readonly property bool showPlaces: Plasmoid.configuration.showPlaces
    onShowRecentAppsChanged: rebuildChips()
    onShowPlacesChanged: rebuildChips()
    readonly property bool menuOpen: launcherWindow.visible || sheetWindow.visible
    // Tablet posture: the full-screen sheet instead of the card (TABLET 4.5).
    readonly property bool tablet: tabletState.tablet
    FusionTablet {
        id: tabletState
    }
    Motion {
        id: motion
    }
    // A dock on the left or right that holds this launcher in its panel tells it on which edge
    // it is and where its plate is (global coordinates): the card then opens beside it (board
    // DockPosition.dc.html, Launcher.besideDock()). At the bottom the edge is "bottom".
    property string dockEdge: ""
    property rect dockRect: Qt.rect(0, 0, 0, 0)
    property string searchText: ""
    property string searchScope: "all"
    property var workspaceSets: []
    readonly property bool showSearchFiles: Plasmoid.configuration.searchFiles
    readonly property bool showSearchTools: Plasmoid.configuration.searchTools
    readonly property bool showSearchWindows: Plasmoid.configuration.searchWindows
    readonly property bool showSearchBrowserTabs: Plasmoid.configuration.searchBrowserTabs
    readonly property var parsedQuickKeys: Commands.parseQuickKeys(Plasmoid.configuration.quickKeys)
    readonly property var activeSearchRunners: Commands.runnersForScope(searchScope, {
        files: showSearchFiles,
        tools: showSearchTools,
        windows: showSearchWindows,
        browserTabs: showSearchBrowserTabs,
    })
    property bool hasDiscreteGpu: false
    property bool hasSwitcheroo: false
    property var chips: fixedChips()
    property double lastClosed: 0
    property int seedAttempts: 0

    // BEGIN models (the same ones Kickoff and Kicker use)
    readonly property Kicker.RootModel rootModel: Kicker.RootModel {
        autoPopulate: false
        appletInterface: root
        appNameFormat: 0
        flat: true
        sorted: true
        showSeparators: false
        showRootSeparator: false
        showTopLevelItems: true
        showAllApps: true
        showAllAppsCategorized: false
        showRecentApps: false
        showRecentDocs: false
        showRecentFolders: false
        showPowerSession: false
        showFavoritesPlaceholder: false
        highlightNewlyInstalledApps: false

        onRefreshed: root.modelsRefreshed()

        Component.onCompleted: {
            (favoritesModel as Kicker.KAStatsFavoritesModel).initForClient(Plasmoid.configuration.favoritesClientId);
        }
    }

    readonly property Kicker.KAStatsFavoritesModel favoritesModel: rootModel.favoritesModel as Kicker.KAStatsFavoritesModel

    readonly property Kicker.RunnerModel runnerModel: Kicker.RunnerModel {
        appletInterface: root
        mergeResults: true
        // Local runners filtered by scope and user search preferences (no web/network runners;
        // browser tabs are opt-in via searchBrowserTabs).
        runners: root.activeSearchRunners
        favoritesModel: root.favoritesModel
        query: root.searchText
        // RunnerModel::setRunners() updates allowed runners without restarting the active query,
        // and ResultsModel::setQueryString() ignores an unchanged query string unless cleared.
        onRunnersChanged: {
            if (root.searchText.length > 0) {
                clear();
                query = "";
                query = Qt.binding(() => root.searchText);
            }
        }
    }

    readonly property Kicker.RecentUsageModel recentDocsModel: Kicker.RecentUsageModel {
        favoritesModel: root.favoritesModel
        shownItems: Kicker.RecentUsageModel.OnlyDocs
        ordering: Kicker.RecentUsageModel.Recent
    }

    // The lists of the "Recent" and "Places" chips (UsageModels.qml).
    readonly property UsageModels usage: UsageModels {
        favoritesModel: root.favoritesModel
        appletInterface: root
    }
    readonly property var recentAppsModel: usage.recentApps
    readonly property var frequentAppsModel: usage.frequentApps
    readonly property var placesModel: usage.places
    readonly property var recentFoldersModel: usage.recentFolders
    // END models

    function allAppsModel() {
        const model = rootModel.count > 0 ? rootModel.modelForRow(0) : null;
        return model && model.description === "KICKER_ALL_MODEL" ? model : null;
    }

    // The chips before the categories: "All" (the home view), "Recent" (recently and often used
    // apps) and "Places" (places, drives and recent folders), the last two unless turned off.
    // `view` is the card's view for the chip; categories have "category" and their row.
    function fixedChips(): var {
        return Launcher.shownFixedChips([
            { key: "all", label: i18nc("@title:tab all applications", "All"), row: -1, view: "home" },
            { key: "recentapps", label: i18nc("@title:tab recently and often used apps", "Recent"), row: -1, view: "history" },
            { key: "places", label: i18nc("@title:tab the file manager's places, drives and recent folders", "Places"),
              row: -1, view: "places" },
        ], showRecentApps, showPlaces);
    }

    // Category chips: "All" plus the XDG menu categories that have apps, in the board's order,
    // one chip per category kind.
    Instantiator {
        id: categoryReader
        model: root.rootModel
        delegate: QtObject {
            required property int index
            required property var decoration
            required property bool hasChildren
        }
    }

    // Starts an installed app by its desktop file id ("org.kde.kcalc.desktop") the way a tap in the
    // sheet does (in plasmashell, so it needs no session manager). The dock's split uses it for apps
    // the dock does not have. The index is built for the call only.
    Instantiator {
        id: appIndex
        active: false
        model: root.allAppsModel()
        delegate: QtObject {
            required property string favoriteId
            required property int index
            required property string display
            required property var decoration
        }
    }
    // An app's desktop file id for a split ("" for anything else).
    function splitAppId(favoriteId: string): string {
        const id = Launcher.appId(favoriteId);
        return /^[A-Za-z0-9._-]+\.desktop$/.test(id) ? id : "";
    }
    // The dock in this panel splits the screen; the sheet closes first, so that the app under it is
    // active again and takes the other half.
    function requestSplit(side: string, appId: string): void {
        if (appId === "") {
            return;
        }
        console.info("launcher: split request: " + appId + " to the " + side);
        closeSheet();
        splitAfterClose.side = side;
        splitAfterClose.appId = appId;
        splitAfterClose.restart();
    }
    // The Plasma Fusion dock in this widget's panel (the layout puts the launcher there), or null.
    function dockApplet(): var {
        const layout = root.parent ? root.parent.parent : null;
        for (const child of layout ? layout.children : []) {
            const applet = child ? child["applet"] : null;
            if (applet && applet["plasmoid"] && applet["plasmoid"].pluginName === "org.plasmafusion.dock") {
                return applet;
            }
        }
        return null;
    }
    Timer {
        id: splitAfterClose
        property string side: ""
        property string appId: ""
        interval: 250
        onTriggered: {
            const dock = root.dockApplet();
            if (dock && typeof dock["startSplitForApp"] === "function") {
                dock["startSplitForApp"](appId, side);
                return;
            }
            console.warn("launcher: split request: no Plasma Fusion dock in this panel");
        }
    }
    function launchApp(appId: string): bool {
        const model = allAppsModel();
        if (!model || appId === "") {
            return false;
        }
        appIndex.active = true;
        let row = -1;
        for (let i = 0; i < appIndex.count; ++i) {
            const entry = appIndex.objectAt(i);
            if (entry && Launcher.appId(entry.favoriteId) === appId) {
                row = entry.index;
                break;
            }
        }
        appIndex.active = false;
        return row >= 0 && model.trigger(row, "", null);
    }
    // Names and icons of installed apps by desktop file id, for the review window; an app that is
    // not installed keeps its id (without ".desktop") and an icon of that name.
    function appInfos(appIds: var): var {
        const out = {};
        for (const appId of appIds) {
            const stem = String(appId).replace(/\.desktop$/, "");
            out[appId] = { "name": stem, "icon": stem };
        }
        if (!allAppsModel()) {
            return out;
        }
        appIndex.active = true;
        for (let i = 0; i < appIndex.count; ++i) {
            const entry = appIndex.objectAt(i);
            const appId = entry ? Launcher.appId(entry.favoriteId) : "";
            if (appId !== "" && Object.prototype.hasOwnProperty.call(out, appId)) {
                out[appId] = { "name": entry.display || out[appId].name, "icon": entry.decoration || out[appId].icon };
            }
        }
        appIndex.active = false;
        return out;
    }

    function rebuildChips() {
        const found = [];
        const seen = {};
        for (let i = 0; i < categoryReader.count; ++i) {
            const entry = categoryReader.objectAt(i);
            if (!entry || !entry.hasChildren || i === 0) {
                continue;
            }
            const label = rootModel.labelForRow(i);
            const key = Launcher.categoryKey(String(entry.decoration || ""), label);
            if (!key || key === "other" || seen[key]) {
                continue;
            }
            const model = rootModel.modelForRow(i);
            if (!model || model.count === 0) {
                continue;
            }
            seen[key] = true;
            found.push({ key: key, label: label, row: i, view: "category", rank: Launcher.categoryRank(key) });
        }
        found.sort((a, b) => a.rank - b.rank || a.label.localeCompare(b.label));
        chips = fixedChips().concat(found);
    }

    // Default pins: one installed app per slot of the configured list, written once (first run)
    // to the KActivities store. Pins are shared with every launcher (Kickoff too); apps that were
    // already pinned stay, after the design's set.
    Instantiator {
        id: installedReader
        active: !Plasmoid.configuration.favoritesPortedToKAstats
        model: root.allAppsModel()
        delegate: QtObject {
            required property string favoriteId
        }
    }

    // The current pins, to put the design's set first without duplicating existing ones.
    Instantiator {
        id: pinnedReader
        active: !Plasmoid.configuration.favoritesPortedToKAstats
        model: root.favoritesModel
        delegate: QtObject {
            required property string favoriteId
        }
    }

    function seedFavorites() {
        if (Plasmoid.configuration.favoritesPortedToKAstats || !favoritesModel) {
            return;
        }
        // Keyed by the plain desktop id (Launcher.appId), valued with the id in the model's own
        // form, which is the form to pin with (Plasma 6.7 and 6.8 differ).
        const installed = {};
        for (let i = 0; i < installedReader.count; ++i) {
            const entry = installedReader.objectAt(i);
            if (entry && entry.favoriteId) {
                installed[Launcher.appId(entry.favoriteId)] = String(entry.favoriteId);
            }
        }
        if (Object.keys(installed).length === 0) {
            // The app list is not ready yet.
            if (++seedAttempts < 15) {
                seedRetry.restart();
            }
            return;
        }
        // The current pins (read before the flag below deactivates the readers). A pinned app
        // counts as installed even when the menu does not list it.
        // current: the pins as the model names them; currentKeys: the same as plain desktop ids.
        const current = [];
        for (let i = 0; i < pinnedReader.count; ++i) {
            const entry = pinnedReader.objectAt(i);
            current.push(entry ? String(entry.favoriteId) : "");
        }
        const currentKeys = current.map(id => Launcher.appId(id));
        const pinnedAs = id => {
            const row = currentKeys.indexOf(Launcher.appId(id));
            return row >= 0 ? current[row] : (installed[Launcher.appId(id)] || id);
        };
        const ids = [];
        const duplicates = [];
        for (const slot of Launcher.pinnedSlots(Plasmoid.configuration.favorites)) {
            const pick = slot.find(id => id.indexOf("preferred://") === 0 || installed[Launcher.appId(id)]
                                         || currentKeys.indexOf(Launcher.appId(id)) >= 0);
            if (pick) {
                ids.push(pinnedAs(pick));
                // Another app for the same slot would show a second tile for the same role
                // (Fedora pins Kontact next to KMail, GNOME Files next to Dolphin).
                duplicates.push(...slot.filter(id => Launcher.appId(id) !== Launcher.appId(pick)
                                                     && currentKeys.indexOf(Launcher.appId(id)) >= 0).map(pinnedAs));
            }
        }
        Plasmoid.configuration.favoritesPortedToKAstats = true;

        // Not portOldFavorites(): it replaces the given list with the distribution's
        // kicker-extra-favoritesrc when that sets IgnoreDefaults (Fedora does), so the design's
        // set would never be pinned. Insert or move each pin to its place instead; pins that
        // existed before stay after the design's set.
        let place = 0;
        for (const id of ids) {
            const row = current.indexOf(id);
            if (row < 0 && !favoritesModel.isFavorite(id)) {
                favoritesModel.addFavorite(id, place);
                if (!favoritesModel.isFavorite(id)) {
                    continue; // not a valid entry here
                }
                current.splice(place, 0, id);
            } else if (row >= 0 && row !== place) {
                favoritesModel.moveRow(row, place);
                current.splice(place, 0, current.splice(row, 1)[0]);
            } else if (row < 0) {
                continue; // pinned under another id form; leave it where it is
            }
            ++place;
        }
        for (const id of duplicates) {
            if (favoritesModel.isFavorite(id)) {
                favoritesModel.removeFavorite(id);
            }
        }
    }

    Timer {
        id: seedRetry
        interval: 2000
        onTriggered: root.seedFavorites()
    }

    function modelsRefreshed() {
        Qt.callLater(rebuildChips);
        Qt.callLater(seedFavorites);
    }

    // BEGIN open and close
    function screenArea() {
        const screen = root.screenGeometry;
        const avail = root.availableScreenRect;
        return {
            x: screen.x,
            y: screen.y,
            width: screen.width,
            height: screen.height,
            availTop: screen.y + avail.y,
            availBottom: screen.y + avail.y + avail.height,
            availLeft: screen.x + avail.x,
            availWidth: avail.width,
            availHeight: avail.height,
        };
    }

    // Card: 680 px wide, centred on the screen (beside a dock on the left or right: see below);
    // its bottom edge sits `bottomOffset` px above the screen bottom (board: 16 px dock gap +
    // 74 px dock + 18 px) or, when a bottom panel reserves
    // more room, 4 px above that panel's reserved area (a floating panel's reserved area already
    // includes its floating gap, 16 px in the Plasma Fusion style). Width and height limits
    // follow the user's text size (at most the screen width less 32 px), rounded to whole
    // device pixels of the window's screen.
    //
    // Height (ADAPTIVE 5.6): clamp(0.78 H, 420, 700) scaled with the text, or 960 in portrait (five
    // pinned rows), never more than the room between the top bar and the dock. `area` is another
    // screen's (the active one, openOn()); there is no dock there. An on-screen keyboard pushes the
    // card up (Qt's keyboard rectangle; without one while KWin shows its keyboard, the lower 40 %).
    function placeWindows(area) {
        const s = area || screenArea();
        const m = launcherWindow.metrics;
        const offset = area ? 24 : Plasmoid.configuration.bottomOffset;
        let bottom = Math.min(s.y + s.height - offset, s.availBottom - 4);
        // qmllint disable missing-property
        const keyboard = Qt.inputMethod.keyboardRectangle;
        let keyboardBottom = Infinity;
        if (keyboard.height > 0) {
            keyboardBottom = s.y + keyboard.y - 8;
        } else if (Qt.inputMethod.visible) {
            keyboardBottom = s.y + Math.round(s.height * 0.6) - 8;
        }
        bottom = Math.min(bottom, keyboardBottom);
        // qmllint enable missing-property
        const top = s.availTop + 8;
        const portrait = s.height > s.width;
        const wanted = portrait ? m.px(960) : Math.max(m.px(420), Math.min(m.px(700), 0.78 * s.height));
        const height = Math.max(Math.min(m.px(420), bottom - top), Math.min(wanted, bottom - top));
        const left = area ? s.availLeft : s.x;
        const width = area ? s.availWidth : s.width;
        launcherWindow.cardWidth = m.windowSize(Math.max(1, Math.min(m.px(680), width - 32)));
        launcherWindow.cardHeight = m.windowSize(height);
        launcherWindow.x = Math.round(left + (width - launcherWindow.cardWidth) / 2);
        launcherWindow.y = Math.round(Math.max(top, bottom - height));
        // Beside a dock on the left or right (on its own screen): centred on the dock, kept under
        // the top bar, above an on-screen keyboard and 8 px from the screen's edges, narrower when
        // the room beside the dock is less than its width (at least 420 px, else centred).
        const side = Launcher.sideArea(s, keyboardBottom);
        const sideHeight = m.windowSize(Math.min(wanted, side.bottom - side.top));
        const beside = area ? null : Launcher.besideDock(root.dockEdge, root.dockRect, side,
            { width: launcherWindow.cardWidth, height: sideHeight, minWidth: m.px(420) });
        if (beside) {
            launcherWindow.cardWidth = m.windowSize(beside.width);
            launcherWindow.cardHeight = sideHeight;
            launcherWindow.x = beside.x;
            launcherWindow.y = beside.y;
        }
    }
    Connections {
        target: Qt.inputMethod
        function onKeyboardRectangleChanged() {
            if (launcherWindow.visible) {
                root.placeWindows(root.lastOpenArea);
            }
        }
    }

    // The card is built on idle; an open request before that waits for it.
    property var pendingOpen: null
    // The screen the card last opened on (null: the applet's own), where a review opens.
    property string lastOpenOutput: ""
    readonly property var lastOpenArea: otherScreenArea(lastOpenOutput)
    onLastOpenAreaChanged: {
        if (launcherWindow.visible) {
            placeWindows(lastOpenArea);
        }
    }
    // On the applet's screen lastOpenArea stays null, including after another output vanishes.
    function repositionOwnCard(): void {
        if (launcherWindow?.visible && !lastOpenArea) {
            placeWindows(null);
        }
    }
    onScreenGeometryChanged: repositionOwnCard()
    onAvailableScreenRectChanged: repositionOwnCard()
    property int openingSerial: 0
    property real openStarted: 0
    property bool firstShown: false
    function cancelOpening() {
        ++openingSerial;
        pendingOpen = null;
        pendingSheet = null;
    }
    function prepareCard() {
        launcherWindow.cardWanted = true;
    }
    Timer {
        // 4 s after start (3-5 s, BACKLOG S2).
        interval: 4000
        running: !launcherWindow.cardWanted
        onTriggered: root.prepareCard()
    }
    Connections {
        target: launcherWindow
        function onCardReady() {
            if (root.pendingOpen) {
                const request = root.pendingOpen;
                root.pendingOpen = null;
                root.open(request.mode, request.argument);
            }
        }
    }

    // Opens on the active screen (M18): with several screens KWin names it first.
    function open(mode, argument) {
        if (tablet) {
            openSheet(mode, argument, true);
            return;
        }
        cancelOpening();
        const serial = openingSerial;
        if (openStarted === 0) {
            openStarted = Date.now();
        }
        if (!launcherWindow.card) {
            pendingOpen = { "mode": mode, "argument": argument };
            prepareCard();
            return;
        }
        // qmllint disable missing-property
        const screens = Qt.application.screens;
        // qmllint enable missing-property
        if (screens.length > 1) {
            const show = output => {
                if (serial === root.openingSerial) {
                    root.openOn(mode, argument, output);
                }
            };
            DBus.SessionBus.asyncCall({
                "service": "org.kde.KWin",
                "path": "/KWin",
                "iface": "org.kde.KWin",
                "member": "activeOutputName",
                "arguments": []
            }, reply => show(String(reply.value || "")), () => show(""));
            return;
        }
        openOn(mode, argument, "");
    }
    function otherScreenArea(output: string): var {
        if (!output) {
            return null;
        }
        const own = root.screenGeometry;
        // qmllint disable missing-property
        for (const screen of Qt.application.screens) {
            if (screen.name === output && (screen.virtualX !== own.x || screen.virtualY !== own.y)) {
                const work = root.freeScreenArea({output: screen.name}, true);
                return {
                    output: screen.name, x: screen.virtualX, y: screen.virtualY, width: screen.width, height: screen.height,
                    availTop: work.y, availBottom: work.y + work.height,
                    availLeft: work.x, availWidth: work.width, availHeight: work.height
                };
            }
        }
        // qmllint enable missing-property
        return null;
    }
    function openOn(mode, argument, output) {
        refreshWorkspaceSets();
        if (output) {
            workAreas.refresh();
        }
        lastOpenOutput = output || "";
        placeWindows(lastOpenArea);
        launcherWindow.card.openMode(mode || "home", argument || "");
        if (Plasmoid.configuration.dimBackground) {
            const light = !launcherWindow.card.pal.dark;
            backdrop.dimColor = light ? Qt.rgba(221 / 255, 230 / 255, 244 / 255, 0.35) : Qt.rgba(6 / 255, 8 / 255, 18 / 255, 0.4);
            backdrop.visible = true;
        }
        launcherWindow.visible = true;
        launcherWindow.requestActivate();
        launcherWindow.card.forceActiveFocus();
        syncExpanded();
    }

    function close() {
        cancelOpening();
        openStarted = 0;
        if (sheetWindow.visible) {
            closeSheet();
        }
        launcherWindow.visible = false;
        syncExpanded();
    }

    function toggle() {
        if (menuOpen) {
            close();
        } else {
            open("home");
        }
    }

    // True while the menu is open or was closed a moment ago (a click on the panel button can
    // deactivate and close the menu before the click itself arrives).
    function recentlyOpen() {
        return menuOpen || (Date.now() - lastClosed) < 300;
    }

    // BEGIN tablet sheet
    // The sheet is built in the background when tablet posture starts, or on its first use.
    property var pendingSheet: null
    Timer {
        interval: 3000
        running: root.tablet && !sheetWindow.sheetWanted
        onTriggered: sheetWindow.sheetWanted = true
    }
    property real sheetStarted: 0
    property int sheetFrames: 0
    function openSheet(mode, argument, animated) {
        cancelOpening();
        if (!sheetWindow.sheet) {
            pendingSheet = { "mode": mode, "argument": argument, "animated": animated };
            sheetWindow.sheetWanted = true;
            return;
        }
        refreshWorkspaceSets();
        sheetWindow.screenNumber = Plasmoid.containment ? Plasmoid.containment.screen : 0;
        const sheet = sheetWindow.sheet;
        sheetAnimation.stop();
        if (!sheetWindow.visible) {
            sheet.reset();
            sheet.progress = 0;
        }
        sheetStarted = Date.now();
        sheetFrames = 0;
        sheetWindow.visible = true;
        sheetWindow.requestActivate();
        sheet.forceActiveFocus();
        if (mode === "search") {
            sheet.focusSearch(argument || "");
        }
        if (animated) {
            sheetAnimation.closing = false;
            // popupIn (200 ms), not surface (250): with the window's first frame the open stays
            // under the 300 ms budget (TABLET 4.5 acceptance).
            sheetAnimation.to = 1;
            sheetAnimation.duration = motion.popupIn;
            sheetAnimation.easing.type = Easing.OutCubic;
            sheetAnimation.start();
        }
        syncExpanded();
    }
    function closeSheet() {
        pendingSheet = null;
        if (!sheetWindow.visible || !sheetWindow.sheet) {
            sheetWindow.visible = false;
            syncExpanded();
            return;
        }
        sheetAnimation.stop();
        sheetAnimation.closing = true;
        sheetAnimation.to = 0;
        sheetAnimation.duration = motion.popupOut;
        sheetAnimation.easing.type = Easing.InCubic;
        sheetAnimation.start();
    }
    NumberAnimation {
        id: sheetAnimation
        property bool closing: false
        target: sheetWindow.sheet
        property: "progress"
        duration: motion.popupIn
        onFinished: {
            if (closing) {
                sheetWindow.visible = false;
            } else if (root.sheetStarted > 0) {
                console.info("launcher: sheet open settled after " + (Date.now() - root.sheetStarted) + " ms, " + root.sheetFrames + " frames");
                root.sheetStarted = 0;
            }
        }
    }
    // The dock's swipe (DOCK-2): the sheet follows the finger, then opens or goes back.
    function beginReveal() {
        openSheet("home", "", false);
    }
    function updateReveal(progress: real) {
        if (sheetWindow.sheet && sheetWindow.visible && !sheetAnimation.running) {
            sheetWindow.sheet.progress = Math.max(0, Math.min(1, progress));
        }
    }
    function endReveal(commit: bool) {
        if (!sheetWindow.sheet) {
            // Not built yet: a committed swipe opens it when it is ready.
            if (!commit) {
                pendingSheet = null;
            } else if (pendingSheet) {
                pendingSheet.animated = true;
            }
            return;
        }
        if (commit) {
            console.info("launcher: sheet opened by the dock swipe");
            sheetAnimation.closing = false;
            sheetAnimation.to = 1;
            sheetAnimation.duration = motion.popupIn;
            sheetAnimation.easing.type = Easing.OutCubic;
            sheetAnimation.start();
        } else {
            closeSheet();
        }
    }

    SheetWindow {
        id: sheetWindow
        launcher: root
        area: root.freeScreenArea(null, false)
        glass: Plasmoid.configuration.glass
        visible: false
        property bool wasActive: false
        onSheetReady: {
            if (root.pendingSheet) {
                const request = root.pendingSheet;
                root.pendingSheet = null;
                root.openSheet(request.mode, request.argument, request.animated);
            }
        }
        onCloseRequested: root.close()
        onFrameSwapped: {
            // The "frames" testing hook counts only an open's frames, never the open window's idle
            // repaints (the search field's cursor blinks about twice a second) and never the close
            // animation (closeSheet starts this same animation with closing set; review 4253399263).
            if (root.sheetStarted > 0 && !sheetAnimation.closing) {
                root.framesDrawn++;
            }
            root.sheetFrames++;
        }
        // Another window took the focus (an app started, the dock, a click on the top bar).
        onActiveChanged: {
            if (active) {
                wasActive = true;
            } else if (visible && wasActive) {
                root.closeSheet();
            }
        }
        onVisibleChanged: {
            if (!visible) {
                wasActive = false;
                root.lastClosed = Date.now();
                root.searchText = "";
                root.syncExpanded();
            }
        }
    }
    // Leaving tablet posture closes the sheet.
    onTabletChanged: {
        cancelOpening();
        openStarted = 0;
        if (!tablet && sheetWindow.visible) {
            closeSheet();
        }
        syncExpanded();
    }
    // END tablet sheet

    // `expanded` mirrors the menu state, so that the shell (Meta key, applet shortcut) and other
    // widgets (the dock's Start button) can open and close the menu by toggling it. The shell sets
    // it once by itself when the inline button is first shown; that one is not a request.
    property bool autoExpandPending: false
    property bool syncingExpanded: false

    function syncExpanded() {
        syncingExpanded = true;
        // The windows themselves, not `menuOpen`: inside a visibleChanged handler that binding
        // has not caught up yet, and the state would stay one toggle behind.
        root.expanded = launcherWindow.visible || sheetWindow.visible;
        syncingExpanded = false;
    }

    onExpandedChanged: {
        if (syncingExpanded) {
            return;
        }
        if (autoExpandPending && root.expanded) {
            autoExpandPending = false;
            Qt.callLater(syncExpanded);
            return;
        }
        if (root.expanded && !menuOpen) {
            open("home");
        } else if (!root.expanded) {
            close();
        }
    }

    LauncherWindow {
        id: launcherWindow
        launcher: root
        visible: false
        onVisibleChanged: {
            if (!visible) {
                root.lastClosed = Date.now();
                root.openStarted = 0;
                backdrop.visible = false;
                root.searchText = "";
                root.syncExpanded();
            }
        }
        // The time from the open request to the card's first frame. The plan's 50 ms budget was not
        // met and stands as documented (docs/parts/shell-launcher.md: open-to-settled under 300 ms);
        // the ThinkPad measures 75-91 ms to the first frame, stable (survey 4, 2026-10-12).
        onFrameSwapped: {
            if (root.openStarted > 0 || Date.now() < root.settleUntil) {
                root.framesDrawn++;
            }
            if (root.openStarted > 0 && visible) {
                console.info("launcher: " + (root.firstShown ? "open" : "first open") + ", first frame after "
                             + (Date.now() - root.openStarted) + " ms");
                root.openStarted = 0;
                root.settleUntil = Date.now() + 300; // the open's remaining frames, not idle repaints
                root.firstShown = true;
            }
        }
    }

    // Testing: the launcher's animation frames since the last "frames" request (openRequest): a
    // frame swap of either window while an open is in flight (see onFrameSwapped).
    property int framesDrawn: 0
    property real settleUntil: 0
    function reportFrames() {
        const card = launcherWindow.card;
        const sheet = sheetWindow.sheet;
        if (sheetWindow.visible && sheet) {
            console.info("launcher: frames " + framesDrawn + ", sheet open, " + sheet.columns + " x " + sheet.rows + ", pages " + sheet.pageCount
                         + ", grid " + Math.round(sheet.gridWidth) + "x" + Math.round(sheet.gridHeight) + " at y " + Math.round(sheet.gridY)
                         + ", screen " + Math.round(sheet.width) + "x" + Math.round(sheet.height) + ", search focus "
                         + (sheetWindow.activeFocusItem && sheetWindow.activeFocusItem.objectName === "sheetSearch")
                         + ", page " + sheet.currentPage + ", progress " + sheet.progress.toFixed(2));
            framesDrawn = 0;
            return;
        }
        console.info("launcher: frames " + framesDrawn + ", open " + launcherWindow.visible + ", card "
                     + launcherWindow.x + "," + launcherWindow.y + " " + launcherWindow.cardWidth + "x" + launcherWindow.cardHeight
                     + ", pinned rows " + (card ? card.pinnedRows : -1) + ", columns " + (card ? card.columns : -1)
                     + ", screen " + root.screenGeometry.width + "x" + root.screenGeometry.height
                     + ", pinned " + (card && launcherWindow.visible ? card.pinnedCentres(launcherWindow.x, launcherWindow.y) : "-")
                     + ", chips " + root.chips.map(c => c.key).join("+"));
        framesDrawn = 0;
    }

    // A tile dragged out of the card (BACKLOG M3): the launcher closes once the pointer leaves the
    // card, and at the latest when the drag ends.
    property bool dragging: false
    function dragStarted() {
        dragging = true;
    }
    // A drop area of the card lost the drag: unless another one took it in the same event (the
    // pointer only moved between the pinned grid and the rest of the card), it left the card.
    // Qt.callLater, not a Timer: QML timers run on the animation driver, which does not tick
    // during the drag's own event loop.
    property bool dragInCard: false
    function dragLeftCard() {
        dragInCard = false;
        Qt.callLater(checkDragLeft);
    }
    function dragInsideCard() {
        dragInCard = true;
    }
    function checkDragLeft() {
        if (!dragInCard && dragging && launcherWindow.visible) {
            console.info("launcher: drag left the card, closing");
            close();
        }
    }
    function dragEnded() {
        if (dragging) {
            dragging = false;
            console.info("launcher: drag ended");
            close();
        }
    }

    // The search's last row: the same query in the full KRunner, which has every search plugin
    // (the launcher leaves out the web and network ones, decision 6). KRunner starts on demand
    // (D-Bus activation); Alt+F2 opens it empty.
    function searchInKRunner(query: string): void {
        console.info("launcher: search in KRunner: \"" + query + "\"");
        close();
        DBus.SessionBus.asyncCall({
            "service": "org.kde.krunner",
            "path": "/App",
            "iface": "org.kde.krunner.App",
            "member": "query",
            "arguments": [query],
            "signature": "(s)"
        });
    }

    // Search timing: the query's first results (the budget is 100 ms).
    property real searchStarted: 0
    onSearchTextChanged: {
        searchStarted = searchText.length > 0 ? Date.now() : 0;
        if (searchText.length === 0 && searchScope !== "all") {
            searchScope = "all";
        }
    }
    function noteResults(count: int) {
        if (searchStarted > 0 && count > 0) {
            console.info("launcher: first results for \"" + searchText + "\" after " + (Date.now() - searchStarted) + " ms");
            searchStarted = 0;
        }
    }

    // ---- Command palette dispatch, Copy Path, and hybrid-GPU fallback
    Sessions.SessionManagement {
        id: sessionManagement
    }

    readonly property string copyTextFallbackCommand: "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" /usr/local/libexec/plasma-fusion "
        + "/usr/libexec/plasma-fusion /usr/lib/plasma-fusion /run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/plasma-fusion-copytext\" ]; then exec \"$d/plasma-fusion-copytext\"; fi; done; "
        + "exec spectacle --region' >/dev/null 2>&1 &"

    property var execPending: ({})
    function runExec(command: string, handler): void {
        if (!command || command.length === 0) {
            return;
        }
        // Plasma keeps retired names as QML keys. Avoid both pending calls (even those
        // without a handler) and sources that can still replay their previous result.
        const prefix = command + " #";
        let slot = 1;
        while ((prefix + slot) in execPending || execSource.sources.indexOf(prefix + slot) >= 0) {
            ++slot;
        }
        const name = prefix + slot;
        execPending[name] = handler || null;
        execSource.connectSource(name);
    }
    P5Support.DataSource {
        id: execSource
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const cb = root.execPending[sourceName];
            delete root.execPending[sourceName];
            disconnectSource(sourceName);
            if (typeof cb === "function") {
                cb(Number(data["exit code"]), String(data["stdout"] || ""));
            }
        }
    }

    function detectDiscreteGpu(): void {
        DBus.SystemBus.asyncCall({
            "service": "net.hadess.SwitcherooControl",
            "path": "/net/hadess/SwitcherooControl",
            "iface": "org.freedesktop.DBus.Properties",
            "member": "Get",
            "arguments": [new DBus.string("net.hadess.SwitcherooControl"), new DBus.string("HasDualGpu")],
            "signature": "(ss)"
        }, reply => {
            root.hasSwitcheroo = true;
            root.hasDiscreteGpu = reply && reply.value === true;
        }, () => {
            root.hasSwitcheroo = false;
            root.runExec("sh -c 'set -- /dev/dri/renderD*; [ \"$#\" -ge 2 ] && [ -e \"$1\" ] && echo 1 || echo 0'",
                (code, out) => {
                    root.hasDiscreteGpu = code === 0 && out.trim() === "1";
                });
        });
    }

    function showOsd(icon: string, text: string): void {
        if (!text || text.length === 0) {
            return;
        }
        DBus.SessionBus.asyncCall({
            "service": "org.kde.plasmashell",
            "path": "/org/kde/osdService",
            "iface": "org.kde.osdService",
            "member": "showText",
            "arguments": [new DBus.string(icon || "dialog-information"), new DBus.string(text)],
            "signature": "(ss)"
        }, () => {}, () => {});
    }

    function copyPath(path: string): void {
        const clean = String(path || "");
        if (clean.length === 0 || /[\u0000-\u001f\u007f]/.test(clean)) {
            return;
        }
        DBus.SessionBus.asyncCall({
            "service": "org.kde.klipper",
            "path": "/klipper",
            "iface": "org.kde.klipper.klipper",
            "member": "setClipboardContents",
            "arguments": [new DBus.string(clean)],
            "signature": "(s)"
        }, () => {
            root.showOsd("edit-copy", i18nc("@info:osd after copying a file path", "Path copied"));
        }, () => {
            console.warn("launcher: failed to copy path via Klipper");
        });
    }

    function refreshWorkspaceSets(): void {
        runExec(Commands.workspaceSetListCommand(), (code, out) => {
            if (code === 0) {
                root.workspaceSets = Commands.parseWorkspaceSets(out);
            }
        });
    }

    function launchOnDiscreteGpu(appId: string): void {
        const cmd = ContextActions.dedicatedGpuCommand(String(appId || ""), root.hasSwitcheroo);
        if (cmd.length === 0) {
            return;
        }
        runExec(cmd, null);
    }

    function sendQuickSettingsRequest(mode: string): void {
        const safeMode = String(mode || "").replace(/[^a-z0-9-]/g, "");
        if (safeMode.length === 0) {
            return;
        }
        const payload = safeMode + ":" + Date.now();
        const script = "panels().forEach(function (p) { p.widgets(\"org.plasmafusion.quicksettings\").forEach(function (w) {"
            + " w.currentConfigGroup = [\"General\"]; w.writeConfig(\"openRequest\", " + JSON.stringify(payload) + "); }); });";
        DBus.SessionBus.asyncCall({
            "service": "org.kde.plasmashell",
            "path": "/PlasmaShell",
            "iface": "org.kde.PlasmaShell",
            "member": "evaluateScript",
            "arguments": [new DBus.string(script)],
            "signature": "(s)"
        }, () => {}, () => {});
    }

    Timer {
        id: deferredActionTimer
        property string kind: ""
        property string value: ""
        onTriggered: {
            const k = kind;
            const v = value;
            kind = "";
            value = "";
            if (k === "qs") {
                root.sendQuickSettingsRequest(v);
            } else if (k === "shortcut") {
                const comp = v.replace(/[^A-Za-z0-9]/g, "_");
                DBus.SessionBus.asyncCall({
                    "service": "org.kde.kglobalaccel",
                    "path": "/component/" + comp,
                    "iface": "org.kde.kglobalaccel.Component",
                    "member": "invokeShortcut",
                    "arguments": [new DBus.string("_launch")],
                    "signature": "(s)"
                }, () => {}, () => {
                    if (v === "org.plasmafusion.copytext.desktop") {
                        root.runExec(root.copyTextFallbackCommand, null);
                    }
                });
            } else if (k === "spectacle-region") {
                DBus.SessionBus.asyncCall({
                    "service": "org.kde.kglobalaccel",
                    "path": "/component/org_kde_spectacle_desktop",
                    "iface": "org.kde.kglobalaccel.Component",
                    "member": "invokeShortcut",
                    "arguments": [new DBus.string("RectangularRegionScreenShot")],
                    "signature": "(s)"
                }, () => {}, () => {
                    root.runExec("spectacle --region >/dev/null 2>&1 &", null);
                });
            } else if (k === "workspace-review") {
                root.startWorkspaceReview(v);
            }
        }
    }

    function runCommand(cmd): void {
        if (!cmd || !cmd.dispatch) {
            return;
        }
        const kind = String(cmd.dispatch.kind || "");
        const value = String(cmd.dispatch.value || "");
        if (kind === "query") {
            if (sheetWindow.visible && sheetWindow.sheet && typeof sheetWindow.sheet["setSearchQuery"] === "function") {
                sheetWindow.sheet["setSearchQuery"](value);
            } else if (launcherWindow.card && typeof launcherWindow.card["setSearchQuery"] === "function") {
                launcherWindow.card["setSearchQuery"](value);
            } else {
                searchText = value;
            }
            return;
        }
        close();
        if (kind === "qs") {
            if (["sheet", "notifications", "clipboard", "presentation", "next-favorite-output"].includes(value)) {
                deferredActionTimer.kind = "qs";
                deferredActionTimer.value = value;
                deferredActionTimer.interval = 80;
                deferredActionTimer.restart();
            } else {
                sendQuickSettingsRequest(value);
            }
        } else if (kind === "shortcut" || kind === "spectacle-region") {
            deferredActionTimer.kind = kind;
            deferredActionTimer.value = value;
            deferredActionTimer.interval = 250;
            deferredActionTimer.restart();
        } else if (kind === "settings") {
            KCMUtils.KCMLauncher.openSystemSettings(value);
        } else if (kind === "lock") {
            sessionManagement.lock();
        } else if (kind === "app") {
            if (ContextActions.isSafeDesktopId(value) && !launchApp(value)) {
                runExec("kstart --application " + value.slice(0, -8), null);
            }
        } else if (kind === "workspace-set") {
            const wsCmd = Commands.workspaceSetCommand(value);
            if (wsCmd.length > 0) {
                runExec(wsCmd, (code, out) => root.showWorkspaceSetResult(code, out));
            }
        } else if (kind === "workspace-review" && Commands.workspaceReviewCommand(value).length > 0) {
            // After the launcher has gone, so that the review window takes the focus from it.
            deferredActionTimer.kind = kind;
            deferredActionTimer.value = value;
            deferredActionTimer.interval = 120;
            deferredActionTimer.restart();
        }
    }

    // Review and Retry of a saved set (WorkspaceReview.qml): its own window, on the screen the
    // launcher was on. Closing the launcher, the sheet or the tablet posture leaves it open.
    function startWorkspaceReview(id: string): void {
        let name = id;
        for (const ws of Commands.parseWorkspaceSets(root.workspaceSets)) {
            if (ws.id === id) {
                name = ws.name;
                break;
            }
        }
        workspaceReviewOn = tablet ? null : lastOpenArea;
        workspaceReviewLoader.active = true;
        const review = workspaceReviewLoader.item;
        if (!review) {
            return;
        }
        // Track panel changes and the selected output's live geometry, even when
        // no screen is added or removed and the applet is on a different screen.
        review.area = Qt.binding(() => root.freeScreenArea(root.workspaceReviewOn, false));
        review.start(id, name);
    }

    // The other screen the shown review opened on (lastOpenArea then), or null for the applet's.
    property var workspaceReviewOn: null

    // ShellCorona's work areas are global rectangles returned by methods, not properties.
    Connections {
        id: workAreas
        target: Plasmoid.containment?.corona ?? null
        property int revision: 0
        property int screenCount: 0
        // numScreens has no notify signal. Read it outside the backdrop's binding.
        function refresh() {
            screenCount = target?.numScreens ?? 0;
            ++revision;
        }
        function onScreenAdded() { refresh(); }
        function onScreenRemoved() { refresh(); }
        function onAvailableScreenRectChanged() { ++revision; }
    }

    // Plasma's screen IDs need not follow Qt's screen order.
    function otherWorkArea(s: rect): var {
        const shell = workAreas.target;
        if (!shell || typeof shell.screenGeometry !== "function" || typeof shell.availableScreenRect !== "function") {
            return null;
        }
        const revision = workAreas.revision;
        for (let id = 0; id < workAreas.screenCount; ++id) {
            const g = shell.screenGeometry(id);
            if (g.x === s.x && g.y === s.y && g.width === s.width && g.height === s.height) {
                const area = shell.availableScreenRect(id);
                if (area && area.width > 0 && area.height > 0 && area.x >= s.x && area.y >= s.y
                        && area.x + area.width <= s.x + s.width && area.y + area.height <= s.y + s.height) {
                    return area;
                }
            }
        }
        return null;
    }

    // KWin places normal dialogs below the panel even if they request the full output height.
    function freeScreenArea(on: var, dimmer: bool): rect {
        const own = root.screenGeometry;
        const avail = root.availableScreenRect;
        let s = Qt.rect(own.x, own.y, own.width, own.height);
        if (on) {
            // qmllint disable missing-property
            for (const screen of Qt.application.screens) {
                if (screen.name === on.output) {
                    s = Qt.rect(screen.virtualX, screen.virtualY, screen.width, screen.height);
                    const work = root.otherWorkArea(s);
                    if (work) {
                        return work;
                    }
                    // While outputs are changing, avoid copying the primary dock to the dimmer.
                    if (dimmer) {
                        const bar = Math.max(0, avail.y);
                        return Qt.rect(s.x, s.y + bar, s.width, Math.max(0, s.height - bar));
                    }
                    break;
                }
            }
            // qmllint enable missing-property
        }
        if (avail.width <= 0 || avail.height <= 0) {
            return s;
        }
        const left = Math.max(0, avail.x);
        const top = Math.max(0, avail.y);
        const right = Math.max(0, own.width - avail.x - avail.width);
        const bottom = Math.max(0, own.height - avail.y - avail.height);
        return Qt.rect(s.x + left, s.y + top, Math.max(0, s.width - left - right), Math.max(0, s.height - top - bottom));
    }

    function showWorkspaceSetResult(code: int, out: string): void {
        const result = Commands.parseWorkspaceSetResult(code, out);
        if (!result && code !== 0) {
            root.showOsd("dialog-error", i18nc("@info:osd workspace set open failed", "Could not open workspace set"));
            return;
        }
        let placement = "";
        if (!result || !result.acknowledged) {
            placement = i18nc("@info:osd workspace set", "Layout unconfirmed");
        } else if (result.missingScreen) {
            placement = i18nc("@info:osd workspace set", "Saved display missing");
        }
        if (!result || !result.failed.length) {
            if (placement) {
                root.showOsd("dialog-warning", placement);
            }
            return;
        }
        // Plasma broadcasts OSD text and shared screens show it. App IDs stay in open --json.
        const count = i18ncp("@info:osd failed workspace apps", "%1 app failed", "%1 apps failed", result.failed.length);
        root.showOsd("dialog-warning", placement ? count + " · " + placement : count);
    }

    BackdropWindow {
        id: backdrop
        area: root.freeScreenArea(root.lastOpenArea, true)
        visible: false
        onClicked: root.close()
    }

    // Built the first time a review is asked for, then kept.
    Loader {
        id: workspaceReviewLoader
        active: false
        sourceComponent: WorkspaceReview {
            launcher: root
            tablet: root.tablet
        }
    }

    // The app-open zoom from the tablet sheet's tiles (TABLET2 M1).
    FusionLaunchZoom {
        id: launchZoom
        dark: {
            const c = Kirigami.Theme.backgroundColor;
            return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) < 0.5;
        }
    }
    function playLaunchZoom(item, source, name) {
        launchZoom.play(item, source, name);
    }

    ActionMenu {
        id: actionMenu
        launcher: root
    }

    function openActionMenu(model, index, entry, item, x, y) {
        actionMenu.openFor(model, index, entry, item, x, y);
    }
    // END open and close

    // Relative age text for recent files: "Just now", "12 min ago", "3 hours ago", "Yesterday",
    // "2 days ago", then the date.
    function formatAge(date) {
        const now = new Date();
        const minutes = Math.floor((now.getTime() - date.getTime()) / 60000);
        if (minutes < 1) {
            return i18nc("@info recent file age", "Just now");
        }
        if (minutes < 60) {
            return i18ncp("@info recent file age", "%1 min ago", "%1 min ago", minutes);
        }
        const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        const days = Math.ceil((startOfToday.getTime() - date.getTime()) / 86400000);
        if (date.getTime() >= startOfToday.getTime()) {
            return i18ncp("@info recent file age", "%1 hour ago", "%1 hours ago", Math.floor(minutes / 60));
        }
        if (days <= 1) {
            return i18nc("@info recent file age", "Yesterday");
        }
        if (days < 7) {
            // The board's style: "2 days ago".
            return i18ncp("@info recent file age", "%1 day ago", "%1 days ago", days);
        }
        return date.toLocaleDateString(Qt.locale(), date.getFullYear() === now.getFullYear() ? "d MMM" : "d MMM yyyy");
    }

    // Other shell parts can open the launcher in a given state:
    //  - from QML, with the applet item: open("home" | "search" | "apps" | "recent" | "history" |
    //    "places", query) or toggle()
    //  - with desktop scripting, by writing openRequest = "<mode>:<nonce>[:<argument>]", where the
    //    argument is the search text for "search" and the category key (e.g. "graphics") for "category".
    Connections {
        target: Plasmoid.configuration
        function onOpenRequestChanged() {
            const parts = String(Plasmoid.configuration.openRequest || "").split(":");
            const mode = parts[0];
            const argument = parts.slice(2).join(":");
            if (["home", "search", "apps", "recent", "history", "places", "category"].indexOf(mode) >= 0) {
                root.open(mode, argument);
            } else if (mode === "frames") {
                root.reportFrames();
            } else if (mode === "configure") {
                // The settings dialog: next to the Fusion dock the launcher has no button of its
                // own to right-click (buttonStyle hidden).
                const configure = Plasmoid.internalAction("configure");
                if (configure) {
                    configure.trigger();
                }
            }
        }
        function onHiddenApplicationsChanged() {
            root.rootModel.refresh();
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18nc("@action:inmenu", "Edit Applications…")
            icon.name: "kmenuedit"
            visible: Plasmoid.immutability !== PlasmaCore.Types.SystemImmutable
            onTriggered: processRunner.runMenuEditor()
        }
    ]

    Kicker.ProcessRunner {
        id: processRunner
    }

    Component.onCompleted: {
        rootModel.refresh();
        detectDiscreteGpu();
    }
}
