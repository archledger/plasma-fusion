// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.kitemmodels as KItemModels
import org.kde.plasma.private.clipboard as Private
import org.kde.plasma.workspace.dbus as DBus

import "../../code/clipboard.js" as Clip

// Klipper's clipboard history through Plasma's own QML module, the one the stock Clipboard widget
// and Klipper's pop-up use: its HistoryModel is a view of the history Klipper keeps in plasmashell
// (newest first), so the entries, their stars (Plasma 6.5) and the storage
// (~/.local/share/klipper/history3.sqlite) are the same everywhere. Without the module this file
// does not load and the clipboard button opens Klipper's own pop-up. tests/clipboard_sheet_test.py.
Item {
    id: service

    // What the search field holds; `model` lists the entries that match it (clipboard.js).
    property string query: ""
    // Only the starred entries (the stock widget's "Starred Only" tab). Klipper turns it off when
    // the last star goes.
    property alias starredOnly: history.starredOnly
    // Words an image or a file list is also found by.
    property string imageWords: ""
    property string fileWords: ""
    // Command runner for plasma-fusion-clipboard-plain (bound from Backend.qml).
    property var execService: null
    property string plainHelperCommandOverride: ""
    property int stripGeneration: 0
    readonly property var stripLife: QtObject { property bool alive: true }

    Component.onDestruction: {
        stripLife.alive = false;
        ++stripGeneration;
    }

    readonly property var model: filtered
    readonly property int count: filtered.count
    readonly property int sourceCount: history.sourceCount
    readonly property int starredCount: history.starredCount
    readonly property string currentText: history.currentText

    // Puts the entry on the clipboard (Klipper moves it to the top of the history).
    function choose(uuid: string): void {
        history.moveToTop(uuid);
    }
    // Plasma's on-screen display (used after choosing an entry, copying plain text or a snippet).
    // Nothing can paste into the window under the sheet without a new privilege
    // (docs/parts/shell-quicksettings.md, "Clipboard sheet").
    function showOsd(text: string): void {
        if (text === "") {
            return;
        }
        DBus.SessionBus.asyncCall({
            "service": "org.kde.plasmashell",
            "path": "/org/kde/osdService",
            "iface": "org.kde.osdService",
            "member": "showText",
            "arguments": [new DBus.string("edit-paste"), new DBus.string(text)],
            "signature": "(ss)"
        });
    }
    function showPasteHint(): void {
        showOsd(i18nc("@info:osd after choosing a clipboard entry", "Copied, press Ctrl+V to paste"));
    }
    // Replaces the clipboard with pure text/plain via Klipper's D-Bus interface (stripping any
    // rich HTML or other MIME payloads) and optionally shows an OSD confirmation.
    function copyText(text: string, osdHint: string): void {
        if (text === "") {
            return;
        }
        const message = osdHint || "";
        DBus.SessionBus.asyncCall({
            "service": "org.kde.klipper",
            "path": "/klipper",
            "iface": "org.kde.klipper.klipper",
            "member": "setClipboardContents",
            "arguments": [new DBus.string(text)],
            "signature": "(s)"
        }, () => {
            if (service && message !== "") {
                service.showOsd(message);
            }
        }, () => {});
    }
    // Strips formatting from the active Wayland clipboard without opening the sheet
    // (openRequest "plain"). Reads the live selection's MIME payload through
    // plasma-fusion-clipboard-plain instead of Klipper's getClipboardContents(), which returns
    // history row 0's display role (a synthetic image-dimensions label when image history is
    // enabled, or stale previous text when images are ignored).
    function stripFormatting(): void {
        const readyText = i18nc("@info:osd after stripping clipboard formatting", "Plain text ready, press Ctrl+V to paste");
        const emptyText = i18nc("@info:osd when clipboard has no text to strip", "Clipboard has no text");
        const secretText = i18nc("@info:osd when clipboard holds a password-manager secret",
                                 "Protected clipboard entry left unchanged");
        const errorText = i18nc("@info:osd when the live clipboard could not be read",
                                "Could not read the clipboard");
        if (!execService) {
            service.showOsd(errorText);
            return;
        }
        const gen = ++stripGeneration;
        const token = stripLife;
        const cmd = plainHelperCommandOverride.length > 0 ? plainHelperCommandOverride : Clip.plainClipboardCommand();
        execService.run(cmd, (exitCode, stdout) => {
            if (!token.alive || gen !== stripGeneration) {
                return;
            }
            const parsed = Clip.parsePlainClipboardResult(exitCode, stdout);
            if (parsed.action === "text") {
                service.copyText(parsed.text, readyText);
            } else if (parsed.action === "no_text") {
                service.showOsd(parsed.code === "secret" ? secretText : emptyText);
            } else {
                service.showOsd(errorText);
            }
        });
    }
    function uuidAt(row: int): string {
        if (row < 0 || row >= filtered.rowCount()) {
            return "";
        }
        return String(filtered.data(filtered.index(row, 0), history.uuidRole) || "");
    }
    // Removes the entry; a starred one asks first (Klipper's own confirmation).
    // Both confirmations are modal dialogs that run an event loop of their own, in which the
    // sheet closes and its page goes away: called from the page's button, they would destroy the
    // button while its handler runs (plasmashell aborts). So they run from here, a moment later.
    function remove(uuid: string): void {
        Qt.callLater(() => history.remove(uuid));
    }
    // Clears the history except the starred entries, after Klipper's own confirmation ("Do you
    // really want to clear and delete the entire clipboard history?").
    function clearHistory(): void {
        Qt.callLater(() => history.clearHistory());
    }
    // Klipper's actions for the entry (its "Invoke action" menu at the pointer).
    function invokeAction(uuid: string): void {
        history.invokeAction(uuid);
    }
    function setStarred(uuid: string, starred: bool): void {
        const row = rowOf(uuid);
        if (row >= 0) {
            history.setData(history.index(row, 0), starred, history.starredRole);
        }
    }
    // Replaces a text entry and puts it on the clipboard, as the stock widget's editor saves.
    function edit(uuid: string, text: string): string {
        const row = rowOf(uuid);
        if (row < 0) {
            return "";
        }
        const index = history.index(row, 0);
        history.setData(index, text, Qt.DisplayRole);
        // Klipper gives the edited entry a new id (the hash of its text).
        const newUuid = String(history.data(history.index(row, 0), history.uuidRole) || "");
        if (newUuid !== "") {
            history.moveToTop(newUuid);
        }
        return newUuid;
    }
    // Klipper's settings dialog (the stock widget's "Configure Clipboard…").
    function configure(): void {
        if (!klipper) {
            klipper = klipperComponent.createObject(service);
        }
        if (klipper) {
            klipper.configure();
        }
    }

    function rowOf(uuid: string): int {
        for (let row = 0; row < history.rowCount(); ++row) {
            if (String(history.data(history.index(row, 0), history.uuidRole)) === uuid) {
                return row;
            }
        }
        return -1;
    }

    onQueryChanged: filtered.invalidateFilter()
    onImageWordsChanged: filtered.invalidateFilter()
    onFileWordsChanged: filtered.invalidateFilter()

    Private.HistoryModel {
        id: history
        objectName: "clipboardHistory"
        readonly property int uuidRole: KItemModels.KRoleNames.role("uuid")
        readonly property int typeRole: KItemModels.KRoleNames.role("type")
        readonly property int starredRole: KItemModels.KRoleNames.role("starred")
    }

    KItemModels.KSortFilterProxyModel {
        id: filtered
        objectName: "clipboardFiltered"
        sourceModel: history
        filterRowCallback: (row, parent) => {
            if (service.query.trim() === "") {
                return true;
            }
            const index = history.index(row, 0, parent);
            let text = String(history.data(index, Qt.DisplayRole) || "");
            const type = Number(history.data(index, history.typeRole));
            if (type === Clip.IMAGE) {
                text += " " + service.imageWords;
            } else if (type === Clip.URL) {
                text = Clip.fileNames(text).join(" ") + " " + text + " " + service.fileWords;
            }
            return Clip.matches(text, service.query);
        }
    }

    // Made on first use only: it keeps Klipper itself (its D-Bus service and shortcuts) alive,
    // which the stock Clipboard widget in the tray already does.
    property QtObject klipper: null
    Component {
        id: klipperComponent
        Private.KlipperInterface {}
    }
}
