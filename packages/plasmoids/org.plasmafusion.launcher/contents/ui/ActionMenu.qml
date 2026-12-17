/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.extras as PlasmaExtras

import "../code/context-actions.js" as ContextActions

// Context menu for tiles, recent files and search results: pin/unpin, Copy Path, hybrid-GPU
// launch fallback, and the model's own actions (jump list, "Open Containing Folder", "Edit
// Application…", "Hide Application"…).
Item {
    id: actionMenu

    property var launcher
    property var actionList: null
    property var targetModel: null
    property int targetIndex: -1
    property string favoriteId: ""

    visible: false

    readonly property PlasmaExtras.Menu menu: PlasmaExtras.Menu {
        visualParent: null
        placement: PlasmaExtras.Menu.BottomPosedLeftAlignedPopup
        // QMenu hides itself before it triggers the chosen action: clearing the list right away
        // destroyed the chosen item before it could run. Clear it afterwards.
        onStatusChanged: {
            if (status === PlasmaExtras.Menu.Closed) {
                Qt.callLater(() => {
                    if (actionMenu.menu.status === PlasmaExtras.Menu.Closed) {
                        actionMenu.actionList = null;
                    }
                });
            }
        }
    }

    Instantiator {
        active: actionMenu.actionList !== null
        model: actionMenu.actionList
        delegate: PlasmaExtras.MenuItem {
            required property var modelData

            text: modelData.text ?? ""
            icon: modelData.icon ?? null
            separator: modelData.type === "separator"
            section: modelData.type === "title"
            enabled: modelData.type !== "title" && (modelData.enabled ?? true)
            checkable: modelData.checkable ?? false
            checked: modelData.checked ?? false
            onClicked: actionMenu.trigger(modelData)
        }
        onObjectAdded: (index, object) => actionMenu.menu.addMenuItem(object)
        onObjectRemoved: (index, object) => actionMenu.menu.removeMenuItem(object)
    }

    function openFor(model, index, entry, item, x, y) {
        const favorites = launcher ? launcher.favoritesModel : null;
        const id = entry && entry.favoriteId ? String(entry.favoriteId) : "";
        const entryUrl = entry && entry.url ? String(entry.url) : "";
        const rawUrl = entryUrl !== "" ? entryUrl : id;
        const localPath = ContextActions.localPathFromUrl(rawUrl);
        const extra = (entry && entry.hasActionList && entry.actionList)
            ? ContextActions.toSequence(entry.actionList)
            : [];
        const isDocModel = !!launcher && (model === launcher.recentDocsModel
            || model === launcher.recentFoldersModel || model === launcher.placesModel);
        const appId = isDocModel ? "" : ContextActions.desktopAppId(id, rawUrl, extra);
        const actions = [];

        // Split (SPLIT.md item 2; Android: long press > Split), tablet posture: the dock opens the
        // app in that half and moves the app under the sheet to the other one.
        const splitId = launcher && launcher.tablet && entry && entry.favoriteId
            ? launcher.splitAppId(String(entry.favoriteId))
            : "";
        if (splitId !== "") {
            actions.push({ text: i18nc("@action:inmenu open the app in the left half", "Split Left"), icon: "view-split-left-right",
                           actionId: "_fusion_split_left", actionArgument: splitId });
            actions.push({ text: i18nc("@action:inmenu open the app in the right half", "Split Right"), icon: "view-split-left-right",
                           actionId: "_fusion_split_right", actionArgument: splitId });
            actions.push({ type: "separator" });
        }

        if (id.length > 0 && favorites) {
            const pinned = favorites.isFavorite(id);
            actions.push({
                text: pinned ? i18nc("@action:inmenu", "Unpin from Launcher") : i18nc("@action:inmenu", "Pin to Launcher"),
                icon: pinned ? "window-unpin" : "window-pin",
                actionId: pinned ? "_fusion_unpin" : "_fusion_pin",
            });
        }

        // "Keep in Dock" (the stock "Pin to Task Manager", which Kicker only offers for the stock
        // task managers): the Plasma Fusion dock in this panel pins or unpins the app.
        const dock = launcher && typeof launcher["dockApplet"] === "function" ? launcher["dockApplet"]() : null;
        if (dock && typeof dock["isAppPinned"] === "function" && /\.desktop$/.test(id)) {
            actions.push({
                text: i18nc("@action:inmenu", "Keep in Dock"),
                icon: "window-pin",
                actionId: "_fusion_dock",
                actionArgument: id,
                checkable: true,
                checked: dock["isAppPinned"](id),
            });
        }

        // Hybrid-GPU fallback when Kicker itself did not provide a discrete GPU launch action.
        const multiGpu = !!(launcher && launcher["hasDiscreteGpu"]);
        if (ContextActions.shouldShowDedicatedGpu(multiGpu, appId, extra)) {
            actions.push({
                text: i18nc("@action:inmenu", "Launch on Dedicated GPU"),
                icon: "video-display",
                actionId: "_fusion_dgpu",
                actionArgument: appId,
            });
        }

        // Files and folders get Copy Path; .desktop app entries are excluded via appId === "".
        if (localPath !== "" && appId === "") {
            actions.push({
                text: i18nc("@action:inmenu", "Copy Path"),
                icon: "edit-copy",
                actionId: "_fusion_copy_path",
                actionArgument: localPath,
            });
        }

        const validExtra = extra.filter(a => a && typeof a === "object");
        if (validExtra.length > 0) {
            if (actions.length > 0 && actions[actions.length - 1].type !== "separator") {
                actions.push({ type: "separator" });
            }
            for (const a of validExtra) {
                // Recent files (BACKLOG M8): "Hide" and "Clear" instead of Kicker's "Forget".
                if (a.actionId === "forget") {
                    actions.push(Object.assign({}, a, { "text": i18nc("@action:inmenu recent file", "Hide from Recent Files") }));
                } else if (a.actionId === "forgetAll") {
                    actions.push(Object.assign({}, a, { "text": i18nc("@action:inmenu recent files", "Clear Recent Files") }));
                } else {
                    actions.push(a);
                }
            }
        }

        if (actions.length === 0) {
            return;
        }

        targetModel = model;
        targetIndex = index;
        favoriteId = id;
        actionList = actions;
        menu.visualParent = item;
        menu.open(x, y);
    }

    function trigger(action) {
        const favorites = launcher ? launcher.favoritesModel : null;
        const actionId = String(action.actionId || "");

        if (actionId === "_fusion_split_left" || actionId === "_fusion_split_right") {
            launcher.requestSplit(actionId === "_fusion_split_left" ? "left" : "right", String(action.actionArgument || ""));
            return;
        }
        if (actionId === "_fusion_dock") {
            const dock = launcher.dockApplet();
            const id = String(action.actionArgument || "");
            console.info("launcher: keep in dock " + id + (dock ? "" : " (no dock)"));
            if (dock) {
                dock["setAppPinned"](id, !dock["isAppPinned"](id));
            }
            return;
        }
        if (actionId === "_fusion_copy_path") {
            if (launcher && typeof launcher["copyPath"] === "function") {
                launcher["copyPath"](String(action.actionArgument || ""));
                if (typeof launcher["close"] === "function") {
                    launcher["close"]();
                }
            }
            return;
        }
        if (actionId === "_fusion_dgpu") {
            if (launcher && typeof launcher["launchOnDiscreteGpu"] === "function") {
                launcher["launchOnDiscreteGpu"](String(action.actionArgument || ""));
                if (typeof launcher["close"] === "function") {
                    launcher["close"]();
                }
            }
            return;
        }
        if (actionId === "_fusion_pin") {
            if (favorites) {
                favorites.addFavorite(favoriteId);
            }
            return;
        }
        if (actionId === "_fusion_unpin") {
            if (favorites) {
                favorites.removeFavorite(favoriteId);
            }
            return;
        }
        if (actionId.indexOf("_kicker_favorite_") === 0) {
            const arg = action.actionArgument || {};
            if (favorites && actionId === "_kicker_favorite_remove") {
                favorites.removeFavorite(arg.favoriteId);
            } else if (favorites && actionId === "_kicker_favorite_add") {
                favorites.addFavorite(arg.favoriteId);
            }
            return;
        }
        if (targetModel && targetModel.trigger(targetIndex, actionId, action.actionArgument)) {
            launcher.close();
        }
    }
}
