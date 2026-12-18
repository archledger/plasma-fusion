/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kwin
import "Presentation.js" as Presentation

// Plasma Fusion Presentation Privacy Curtain (app-class screencast exclusion):
// Sets Window.excludeFromCapture = true on matching sensitive windows while Active is enabled in
// kwinrc [Script-plasmafusion-presentation], tracking ownership ONLY for windows whose
// excludeFromCapture was false before this script changed it so manually excluded windows are
// never un-excluded on deactivation or script unload.
Item {
    id: root

    // Set true on line 1 of Component.onDestruction. KWin destroys a declarative script's QML
    // context (and KWin context object) first during unload; reading KWin.readConfig from
    // teardown or re-entered signal handlers crashes the compositor.
    property bool going: false
    // internalId -> true: windows whose excludeFromCapture this script flipped from false to true.
    property var owned: ({})
    // internalId -> { w, onIdentity }: live windows whose late identity changes are watched.
    property var watched: ({})
    // Bound signal callbacks so Component.onDestruction disconnects every handler explicitly.
    property var _onWindowAdded: null
    property var _onWindowRemoved: null
    property var _onConfigChanged: null

    function setting(key, fallback) {
        if (going) {
            return fallback;
        }
        const value = KWin.readConfig(key, fallback);
        if (typeof fallback === "boolean") {
            return value === true || value === "true";
        }
        return value === undefined || value === null ? fallback : String(value);
    }

    function isActive() {
        return setting("Active", false);
    }

    function excludedApps() {
        return setting("ExcludedApps", Presentation.DEFAULT_EXCLUDED_APPS);
    }

    function windowView(w) {
        if (!Presentation.alive(w)) {
            return null;
        }
        return {
            id: String(w.internalId),
            alive: true,
            resourceClass: String(w.resourceClass || ""),
            desktopFileName: String(w.desktopFileName || ""),
            excludeFromCapture: w.excludeFromCapture,
        };
    }

    function watchWindow(w) {
        if (going || !Presentation.alive(w)) {
            return;
        }
        const id = String(w.internalId);
        if (id === "" || watched[id]) {
            return;
        }
        const onIdentity = function () {
            root.reconcileWindow(w);
        };
        let hooked = false;
        try {
            if (w.desktopFileNameChanged) {
                w.desktopFileNameChanged.connect(onIdentity);
                hooked = true;
            }
        } catch (_e) {}
        try {
            if (w.windowClassChanged) {
                w.windowClassChanged.connect(onIdentity);
                hooked = true;
            }
        } catch (_e) {}
        if (hooked) {
            watched[id] = { w: w, onIdentity: onIdentity };
        }
    }

    function unwatchById(id) {
        const entry = watched[id];
        if (!entry) {
            return;
        }
        delete watched[id];
        const w = entry.w;
        if (Presentation.alive(w)) {
            try {
                if (w.desktopFileNameChanged) {
                    w.desktopFileNameChanged.disconnect(entry.onIdentity);
                }
            } catch (_e) {}
            try {
                if (w.windowClassChanged) {
                    w.windowClassChanged.disconnect(entry.onIdentity);
                }
            } catch (_e) {}
        }
    }

    function unwatchAll() {
        const keys = Object.keys(watched);
        for (let i = 0; i < keys.length; ++i) {
            unwatchById(keys[i]);
        }
        watched = {};
    }

    function handleWindow(w) {
        if (going || !Presentation.alive(w)) {
            return;
        }
        const active = isActive();
        if (!active) {
            return;
        }
        watchWindow(w);
        const view = windowView(w);
        if (!view) {
            return;
        }
        const decision = Presentation.planWindowAdded(view, owned, active, excludedApps());
        if (decision.exclude && Presentation.alive(w) && w.excludeFromCapture === false) {
            w.excludeFromCapture = true;
            owned[view.id] = true;
        }
    }

    function reconcileWindow(w) {
        if (going || !Presentation.alive(w)) {
            return;
        }
        const view = windowView(w);
        if (!view || view.id === "") {
            return;
        }
        const decision = Presentation.planWindowReconcile(view, owned, isActive(), excludedApps());
        if (decision.exclude && Presentation.alive(w) && w.excludeFromCapture === false) {
            w.excludeFromCapture = true;
        } else if (decision.restore && Presentation.alive(w)) {
            w.excludeFromCapture = false;
        }
        if (decision.own) {
            owned[view.id] = true;
        } else {
            delete owned[view.id];
        }
    }

    function syncAll() {
        if (going) {
            return;
        }
        const active = isActive();
        const list = excludedApps();
        const windows = Workspace.windows || [];
        const byId = {};
        const views = [];
        for (let i = 0; i < windows.length; ++i) {
            const w = windows[i];
            if (!Presentation.alive(w)) {
                continue;
            }
            const view = windowView(w);
            if (!view || view.id === "") {
                continue;
            }
            byId[view.id] = w;
            views.push(view);
            if (active) {
                watchWindow(w);
            }
        }
        const plan = Presentation.planSync(views, owned, active, list);
        for (let i = 0; i < plan.exclude.length; ++i) {
            const w = byId[plan.exclude[i]];
            if (Presentation.alive(w) && w.excludeFromCapture === false) {
                w.excludeFromCapture = true;
            }
        }
        for (let i = 0; i < plan.restore.length; ++i) {
            const w = byId[plan.restore[i]];
            if (Presentation.alive(w)) {
                w.excludeFromCapture = false;
            }
        }
        owned = plan.nextOwned;
        if (!active) {
            unwatchAll();
        }
    }

    function restoreOwned() {
        const prevOwned = owned;
        owned = {};
        const windows = Workspace.windows || [];
        for (let i = 0; i < windows.length; ++i) {
            const w = windows[i];
            if (!Presentation.alive(w)) {
                continue;
            }
            const id = String(w.internalId);
            if (prevOwned[id] === true) {
                w.excludeFromCapture = false;
            }
        }
    }

    function disconnectSignals() {
        try {
            if (_onWindowAdded && Workspace.windowAdded) {
                Workspace.windowAdded.disconnect(_onWindowAdded);
            }
        } catch (_e) {}
        try {
            if (_onWindowRemoved && Workspace.windowRemoved) {
                Workspace.windowRemoved.disconnect(_onWindowRemoved);
            }
        } catch (_e) {}
        try {
            if (_onConfigChanged && Options.configChanged) {
                Options.configChanged.disconnect(_onConfigChanged);
            }
        } catch (_e) {}
        _onWindowAdded = null;
        _onWindowRemoved = null;
        _onConfigChanged = null;
        unwatchAll();
    }

    Component.onCompleted: {
        _onWindowAdded = function (w) {
            if (root.going) {
                return;
            }
            root.handleWindow(w);
        };
        _onWindowRemoved = function (w) {
            if (root.going || !w) {
                return;
            }
            const id = String(w.internalId || "");
            if (id !== "") {
                root.unwatchById(id);
                delete root.owned[id];
            }
        };
        _onConfigChanged = function () {
            if (root.going) {
                return;
            }
            root.syncAll();
        };
        try {
            Workspace.windowAdded.connect(_onWindowAdded);
        } catch (_e) {}
        try {
            Workspace.windowRemoved.connect(_onWindowRemoved);
        } catch (_e) {}
        try {
            Options.configChanged.connect(_onConfigChanged);
        } catch (_e) {}
        syncAll();
    }

    Component.onDestruction: {
        going = true;
        disconnectSignals();
        restoreOwned();
    }
}
