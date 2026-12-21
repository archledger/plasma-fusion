// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Dialogs

// Loaded only on demand so a missing dialogs module leaves drag and drop available.
Item {
    id: picker
    signal finished(var urls)

    function open(folder: bool): bool {
        const dialog = folder ? folders : files;
        dialog.open();
        return dialog.visible;
    }

    function uri(url: url): string {
        // QUrl displays spaces literally. The URI-list parser trims surrounding whitespace.
        return String(url).replace(/\s/g, ch => encodeURIComponent(ch));
    }

    FileDialog {
        id: files
        objectName: "shelfFilesDialog"
        parentWindow: picker.Window.window
        modality: Qt.WindowModal
        title: i18nc("@title:window", "Add files to Drag Shelf")
        acceptLabel: i18nc("@action:button", "Add")
        fileMode: FileDialog.OpenFiles
        onAccepted: picker.finished(Array.from(selectedFiles, url => picker.uri(url)))
        onRejected: picker.finished([])
    }
    FolderDialog {
        id: folders
        objectName: "shelfFolderDialog"
        parentWindow: picker.Window.window
        modality: Qt.WindowModal
        title: i18nc("@title:window", "Add a folder to Drag Shelf")
        acceptLabel: i18nc("@action:button", "Add")
        onAccepted: picker.finished([picker.uri(selectedFolder)])
        onRejected: picker.finished([])
    }
}
