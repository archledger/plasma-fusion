// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Templates as T
import org.kde.plasma.extras as PlasmaExtras

import "components"
import "components/Icons.js" as Icons
import "../code/clipboard.js" as Clip
import "../code/snippets.js" as Snippets

// The clipboard sheet (the clipboard button, Meta+V): Klipper's history, newest first, from
// Plasma's own clipboard model (services/Clipboard.qml), plus local reusable snippets stored in
// the widget's configuration (contents/code/snippets.js). Search (every word, as plain text),
// All / Starred (when starred entries exist) / Snippets tabs (opening on All so Meta+V then Enter
// chooses what was copied last), text, images and copied files, star, plain-text copy, save as
// snippet, edit, QR code, Klipper's actions, remove, and Clear all with Klipper's confirmation
// (starred entries stay). Choosing a history entry or snippet puts it on the clipboard and closes
// the sheet; the on-screen hint says to paste with Ctrl+V (there is no paste on choosing:
// docs/parts/shell-quicksettings.md, "Clipboard sheet"). Alt+1..Alt+9 quick-picks rows 1..9 in
// either tab while holding Alt displays 1..9 badges.
//
// Keyboard: the list has the focus with the newest entry current; Up and Down move, Enter or Space
// chooses, Delete removes, Menu or Right opens the entry's actions (Left and Right move between
// them, Enter presses one, Left on the first closes them), Alt+1..9 quick-picks, typing goes to
// the search field (Down goes back to the list), Escape closes the editor, the snippet editor, the
// QR code or the actions, then clears the search, then leaves the sheet.
//
// While Presentation may be on (Backend.clipboardProtected, docs/parts/shell-quicksettings.md,
// "Presentation Privacy Curtain") an explanation and Reveal once stand in for all of it. None of
// the content is made then, so nothing of it is drawn, named for assistive technology or reached
// by keys; Reveal once has the focus, and the sheet's own Back and Escape still work. A reveal is
// this page's alone and ends with the opening (PopupContent.qml: when the sheet closes or leaves,
// before the page fades out) or the protection period (Backend.clipboardProtection). An unsaved
// edit stays with the page, covered, for the next reveal.
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    // The sheet's height on this screen (PopupContent): the list gets what the rest leaves, so the
    // sheet itself does not scroll around the list.
    property real maxHeight: 100000
    readonly property real chromeHeight: header.implicitHeight + search.Layout.preferredHeight
        + (tabs.visible ? tabs.implicitHeight + spacing : 0) + 1 + footer.implicitHeight + 4 * spacing
    readonly property real listMaxHeight: Math.max(metrics.px(120), Math.min(metrics.px(pal.tablet ? 460 : 400), maxHeight - chromeHeight))

    signal back()

    // The clipboard service (null until it is loaded).
    readonly property var service: backend.clipboard.service
    readonly property int count: service ? service.count : 0
    readonly property string snippetsJson: page.backend && typeof page.backend.clipboardSnippets === "string"
        ? page.backend.clipboardSnippets : ""
    readonly property var snippets: Snippets.parse(snippetsJson)
    readonly property var filteredSnippets: Snippets.filter(snippets, search.text)
    // "all", "starred", or "snippets". Always resets to "all" on open.
    property string activeTab: "all"
    readonly property var tabModel: {
        const items = [{ id: "all", label: i18nc("@title:tab clipboard history", "All") }];
        if (page.service !== null && page.service.starredCount > 0) {
            items.push({ id: "starred", label: i18nc("@title:tab clipboard history", "Starred") });
        }
        items.push({ id: "snippets", label: i18nc("@title:tab clipboard snippets", "Snippets") });
        return items;
    }
    readonly property int activeCount: activeTab === "snippets" ? filteredSnippets.length : count
    readonly property Item activeList: activeTab === "snippets" ? snippetsList : list
    readonly property alias list: list
    readonly property alias searchField: search
    readonly property Item firstFocusItem: page.covered ? revealButton
        : (mode !== "list" ? modeFocus : (activeCount > 0 ? activeList : search))
    // "list", "edit" (history text editor), "snippetEdit" (snippet editor), or "qr" (QR code).
    property string mode: "list"
    property string modeUuid: ""
    property string modeText: ""
    // What the editor shows, so an unsaved edit outlives the editor while the page is covered.
    property string modeDraft: ""
    property Item modeFocus: null
    property string snippetEditId: ""
    property string snippetEditTitle: ""
    property string snippetEditTags: ""
    property string snippetEditBody: ""
    property string snippetEditError: ""
    // The entry or snippet whose actions are open, and the action the arrow keys are on.
    property string expandedUuid: ""
    property string expandedSnippetId: ""
    property int actionIndex: 0
    // The current row was reached from the keyboard (its focus ring shows); a pointer on a row
    // makes it current without the ring.
    property bool keyboardMode: false
    // True while Alt is held in list mode so 1..9 quick-pick badges show on rows 1..9.
    property bool altHeld: false
    // The cover while Presentation may be on. Backend.clipboardProtected is one state for every
    // bar. A reveal belongs to this page, to one opening (shown: PopupContent.qml calls reset()
    // when the sheet opens and conceal() when it closes or leaves, before the page fades) and to
    // one protection period (Backend.clipboardProtection).
    property bool shown: true
    // The protection period this page was revealed in; -1 while covered.
    property int revealPeriod: -1
    readonly property bool covered: !!page.backend.clipboardProtected
        && page.revealPeriod !== page.backend.clipboardProtection

    spacing: metrics.px(10)

    onVisibleChanged: {
        if (!visible) {
            altHeld = false;
        }
    }
    onModeChanged: {
        if (mode !== "list") {
            altHeld = false;
        }
    }
    onCoveredChanged: {
        if (!covered) {
            // The cover's button went with the cover, so a focus still on it goes to what the
            // sheet shows: after the opening check says Off or a session ends (Reveal once asks
            // for the same focus itself). A Back button that has the focus was reached on purpose:
            // it keeps it. A turn later, when what the sheet shows is enabled again.
            if (shown) {
                Qt.callLater(refocusAfterLoad);
            }
            return;
        }
        modeFocus = null;
        search.text = "";
        // A hidden list or field that kept the focus would still get keys: the cover's button has it.
        if (shown) {
            revealButton.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    onTabModelChanged: Qt.callLater(syncTabBar)
    Connections {
        target: page.Window.window
        function onActiveChanged() {
            if (!page.Window.window || !page.Window.window.active) {
                page.altHeld = false;
            }
        }
    }
    Connections {
        target: page.service
        function onStarredCountChanged() {
            if (page.activeTab === "starred" && (!page.service || page.service.starredCount === 0)) {
                page.selectTab("all");
            } else {
                Qt.callLater(page.syncTabBar);
            }
        }
        function onStarredOnlyChanged() {
            if (page.activeTab !== "snippets" && page.service) {
                const want = page.service.starredOnly ? "starred" : "all";
                if (page.activeTab !== want) {
                    page.activeTab = want;
                    Qt.callLater(page.syncTabBar);
                }
            }
        }
    }

    Binding {
        target: page.service
        property: "query"
        value: search.text
        when: page.service !== null
    }
    Binding {
        target: page.service
        property: "imageWords"
        value: i18nc("@info:search words that find copied images", "image picture")
        when: page.service !== null
    }
    Binding {
        target: page.service
        property: "fileWords"
        value: i18nc("@info:search words that find copied files", "file")
        when: page.service !== null
    }

    function syncTabBar(): void {
        const idx = tabModel.findIndex(t => t.id === activeTab);
        const wanted = idx >= 0 ? idx : 0;
        if (tabs.currentIndex !== wanted) {
            tabs.currentIndex = wanted;
        }
    }
    function selectTab(tabId: string): void {
        const target = (tabId === "starred" && (!page.service || page.service.starredCount === 0)) ? "all" : tabId;
        if (activeTab !== target) {
            activeTab = target;
            expandedUuid = "";
            expandedSnippetId = "";
            actionIndex = 0;
        }
        if (page.service) {
            const wantStarred = target === "starred";
            if (page.service.starredOnly !== wantStarred) {
                page.service.starredOnly = wantStarred;
            }
        }
        if (target === "snippets") {
            if (snippetsList.count > 0) {
                snippetsList.currentIndex = 0;
            }
        } else if (list.count > 0) {
            list.currentIndex = 0;
        }
        syncTabBar();
    }

    function uuidAt(row: int): string {
        const item = list.itemAtIndex(row) as ClipboardEntry;
        if (item) {
            return String(item.model.uuid);
        }
        return page.service && typeof page.service.uuidAt === "function" ? page.service.uuidAt(row) : "";
    }
    function choose(row: int): void {
        const uuid = uuidAt(row);
        if (uuid !== "") {
            page.backend.clipboard.choose(uuid);
        }
    }
    function copyPlainText(row: int): void {
        const item = list.itemAtIndex(row) as ClipboardEntry;
        if (item && item.display !== "") {
            page.expandedUuid = "";
            page.backend.clipboard.copyPlainText(item.display, "");
        }
    }
    function saveEntryAsSnippet(row: int): void {
        const item = list.itemAtIndex(row) as ClipboardEntry;
        if (!item || item.display.trim() === "") {
            return;
        }
        page.expandedUuid = "";
        page.openSnippetEditor("", "", "", item.display);
    }
    function remove(row: int): void {
        const uuid = uuidAt(row);
        if (uuid !== "") {
            page.service.remove(uuid);
        }
    }
    function toggleStar(row: int): void {
        const item = list.itemAtIndex(row) as ClipboardEntry;
        if (item) {
            page.service.setStarred(String(item.model.uuid), !item.starred);
        }
    }
    function openMode(name: string, row: int): void {
        const item = list.itemAtIndex(row) as ClipboardEntry;
        if (!item) {
            return;
        }
        modeUuid = String(item.model.uuid);
        modeText = item.display;
        modeDraft = item.display;
        expandedUuid = "";
        expandedSnippetId = "";
        altHeld = false;
        // The list hides: it gives up the focus first, and the editor or the QR code takes it once
        // loaded (their Loaders, below).
        page.forceActiveFocus(Qt.TabFocusReason);
        mode = name;
    }
    function openSnippetQr(body: string): void {
        if (body === "") {
            return;
        }
        modeUuid = "";
        modeText = Snippets.expand(body, new Date());
        expandedUuid = "";
        expandedSnippetId = "";
        altHeld = false;
        page.forceActiveFocus(Qt.TabFocusReason);
        mode = "qr";
    }
    function openSnippetEditor(id: string, title: string, tags: string, body: string): void {
        snippetEditId = id;
        snippetEditTitle = title;
        snippetEditTags = tags;
        snippetEditBody = body;
        snippetEditError = "";
        expandedUuid = "";
        expandedSnippetId = "";
        altHeld = false;
        page.forceActiveFocus(Qt.TabFocusReason);
        mode = "snippetEdit";
    }
    function commitSnippets(items): void {
        const json = Snippets.serialize(items);
        if (page.backend && typeof page.backend.clipboardSnippetsRequested === "function") {
            page.backend.clipboardSnippetsRequested(json);
        }
    }
    function saveSnippet(title: string, tagsText: string, body: string): void {
        snippetEditError = "";
        const result = Snippets.upsert(page.snippets, {
            id: page.snippetEditId,
            title: title,
            tags: Snippets.parseTags(tagsText),
            body: body
        }, Date.now());
        if (result.id === "") {
            if (result.error === "capacity") {
                snippetEditError = i18nc("@info:status",
                                         "Snippet limit reached (%1). Remove a snippet before saving a new one.",
                                         Snippets.MAX_ITEMS);
            } else if (result.error === "body_too_long") {
                snippetEditError = i18nc("@info:status",
                                         "Snippet text exceeds the %1-character limit.",
                                         Snippets.MAX_BODY);
            }
            return;
        }
        commitSnippets(result.items);
        selectTab("snippets");
        closeMode();
    }
    function chooseSnippet(row: int): void {
        if (row < 0 || row >= filteredSnippets.length) {
            return;
        }
        const entry = filteredSnippets[row];
        if (!entry || typeof entry.body !== "string") {
            return;
        }
        const expanded = Snippets.expand(entry.body, new Date());
        if (expanded !== "") {
            page.backend.clipboard.copySnippet(expanded);
        }
    }
    function removeSnippet(id: string): void {
        if (id === "") {
            return;
        }
        if (expandedSnippetId === id) {
            expandedSnippetId = "";
        }
        commitSnippets(Snippets.remove(page.snippets, id));
    }
    function removeSnippetAt(row: int): void {
        if (row < 0 || row >= filteredSnippets.length) {
            return;
        }
        const entry = filteredSnippets[row];
        if (entry && typeof entry.id === "string") {
            removeSnippet(entry.id);
        }
    }
    function toggleSnippetExpand(row: int): void {
        if (row < 0 || row >= filteredSnippets.length) {
            return;
        }
        const id = String(filteredSnippets[row].id || "");
        actionIndex = 0;
        snippetsList.currentIndex = row;
        expandedSnippetId = expandedSnippetId === id ? "" : id;
    }
    function closeMode(): void {
        mode = "list";
        modeUuid = "";
        modeText = "";
        modeDraft = "";
        modeFocus = null;
        snippetEditId = "";
        snippetEditTitle = "";
        snippetEditTags = "";
        snippetEditBody = "";
        snippetEditError = "";
        altHeld = false;
        // After the editor or the QR code is gone (it had the focus).
        Qt.callLater(() => refocus());
    }
    function focusList(): void {
        if (activeTab === "snippets") {
            if (snippetsList.count === 0) {
                return;
            }
            if (snippetsList.currentIndex < 0 || snippetsList.currentIndex >= snippetsList.count) {
                snippetsList.currentIndex = 0;
            }
            snippetsList.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        if (list.count === 0) {
            return;
        }
        if (list.currentIndex < 0 || list.currentIndex >= list.count) {
            list.currentIndex = 0;
        }
        list.forceActiveFocus(Qt.TabFocusReason);
    }
    function handleQuickPick(event): bool {
        if (page.mode !== "list" || page.covered) {
            return false;
        }
        const idx = Clip.quickPickIndex(event.key, event.modifiers, page.activeCount,
                                        Qt.AltModifier, Qt.ControlModifier | Qt.MetaModifier);
        if (idx < 0) {
            return false;
        }
        page.altHeld = false;
        if (page.activeTab === "snippets") {
            page.chooseSnippet(idx);
        } else {
            page.choose(idx);
        }
        return true;
    }
    // Back to the state a fresh page had, for the kept instance: the sheet keeps this page
    // instantiated between opens (PopupContent, survey 4 2026-10-12), so every open resets here.
    function reset(): void {
        mode = "list";
        modeUuid = "";
        modeText = "";
        modeDraft = "";
        modeFocus = null;
        snippetEditId = "";
        snippetEditTitle = "";
        snippetEditTags = "";
        snippetEditBody = "";
        snippetEditError = "";
        expandedUuid = "";
        expandedSnippetId = "";
        actionIndex = 0;
        keyboardMode = false;
        altHeld = false;
        // Every opening starts covered.
        shown = true;
        revealPeriod = -1;
        selectTab("all");
        search.text = "";
        search.cursorPosition = 0;
        if (list.count > 0) {
            list.currentIndex = 0;
            list.positionViewAtBeginning();
        }
        if (snippetsList.count > 0) {
            snippetsList.currentIndex = 0;
            snippetsList.positionViewAtBeginning();
        }
    }
    // Reveal once: the content shows until this opening ends or another protection period begins.
    // A sheet that is leaving takes none, also not from its fading view.
    function revealOnce(): void {
        if (!covered || !shown) {
            return;
        }
        revealPeriod = page.backend.clipboardProtection;
        // The list, or the editor or QR code that was open, takes the focus back once it is back.
        Qt.callLater(() => refocus());
    }
    // Gives the focus to what the page shows first, once the items of this turn exist. A sheet
    // that left in the meantime leaves the focus to the page that follows it.
    function refocus(): void {
        if (shown && page.firstFocusItem) {
            page.firstFocusItem.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    // Ending Presentation can also reload an editor or QR code. Check at delivery time so a
    // queued loader callback cannot take the keyboard away from Back.
    function refocusAfterLoad(): void {
        if (!header.backButton.activeFocus) {
            refocus();
        }
    }
    // Ends the reveal: the sheet is closing or leaving this page (PopupContent.qml).
    function conceal(): void {
        shown = false;
        revealPeriod = -1;
    }
    // Covered content takes no keys, also from a hidden list or field that kept the focus.
    function drops(event): bool {
        if (!covered) {
            return false;
        }
        event.accepted = false;
        return true;
    }
    // Typing on the list goes to the search field.
    function typeToSearch(text: string): void {
        search.text += text;
        search.forceActiveFocus(Qt.TabFocusReason);
        search.cursorPosition = search.text.length;
    }

    Keys.onPressed: event => {
        if (page.drops(event)) {
            return;
        }
        if (event.key === Qt.Key_Alt) {
            if (page.mode === "list") {
                page.altHeld = true;
            }
            event.accepted = false;
            return;
        }
        if (page.handleQuickPick(event)) {
            event.accepted = true;
            return;
        }
        event.accepted = false;
    }
    Keys.onReleased: event => {
        if (event.key === Qt.Key_Alt) {
            page.altHeld = false;
        }
        event.accepted = false;
    }
    // Escape: the editor, snippet editor or QR code back to the list, then an open action row,
    // then the search; otherwise the sheet's own Escape (PopupContent: back or close). Covered,
    // it is the sheet's own at once: the sheet leaves, and the unsaved edit stays as it is.
    Keys.onEscapePressed: event => {
        if (page.drops(event)) {
            return;
        }
        if (mode !== "list") {
            closeMode();
        } else if (expandedUuid !== "" || expandedSnippetId !== "") {
            expandedUuid = "";
            expandedSnippetId = "";
            focusList();
        } else if (search.text !== "") {
            search.text = "";
            focusList();
        } else {
            event.accepted = false;
            return;
        }
        event.accepted = true;
    }

    component SnippetRow: ColumnLayout {
        id: snippetRow

        required property var modelData
        required property int index
        required property FusionPalette pal
        required property FusionMetrics metrics
        property bool current: false
        property bool keyboardFocus: false
        property bool expanded: false
        property int actionIndex: 0
        property int quickIndex: -1
        property bool showQuickIndex: false

        signal chosen()
        signal hovered()
        signal expandToggled()
        signal editRequested()
        signal qrRequested()
        signal removeRequested()

        readonly property string snippetId: String(modelData.id || "")
        readonly property string snippetTitle: String(modelData.title || "")
        readonly property var snippetTags: Snippets.parseTags(modelData.tags)
        readonly property string snippetBody: String(modelData.body || "")
        readonly property string snippetPreview: Clip.preview(snippetBody, 160)
        readonly property bool showButtons: current || snippetButton.hovered || pal.touch || expanded
        readonly property var actionButtons: [snippetEditAction, snippetQrAction, snippetRemoveAction]
        function pressAction(i: int): void {
            if (i >= 0 && i < actionButtons.length) {
                actionButtons[i].clicked();
            }
        }

        width: ListView.view ? ListView.view.width : implicitWidth
        spacing: metrics.px(4)
        onHeightChanged: {
            if (expanded && ListView.view) {
                const view = ListView.view;
                const row = index;
                Qt.callLater(() => view.positionViewAtIndex(row, ListView.Contain));
            }
        }

        T.AbstractButton {
            id: snippetButton
            objectName: "snippetEntry"
            Layout.fillWidth: true
            implicitHeight: Math.max(snippetRow.metrics.px(snippetRow.pal.touch ? 56 : 52),
                                     snippetContent.implicitHeight + snippetRow.metrics.px(12))
            focusPolicy: Qt.NoFocus
            hoverEnabled: true
            text: snippetRow.snippetTitle
            Accessible.role: Accessible.ListItem
            Accessible.name: snippetRow.snippetTitle
            Accessible.description: snippetRow.snippetTags.length > 0
                ? snippetRow.snippetTags.join(", ") : snippetRow.snippetPreview
            Accessible.selected: snippetRow.current
            Accessible.onPressAction: snippetRow.chosen()
            onClicked: snippetRow.chosen()
            onHoveredChanged: if (hovered) snippetRow.hovered()
            onPressAndHold: snippetRow.expandToggled()

            background: Rectangle {
                radius: 10
                color: snippetButton.down ? snippetRow.pal.overlay(0.1)
                     : (snippetRow.current || snippetButton.hovered ? snippetRow.pal.overlay(0.06) : "transparent")
                FocusRing {
                    anchors.margins: -2
                    baseRadius: 10
                    ringColor: snippetRow.pal.focus
                    shown: snippetRow.current && snippetRow.keyboardFocus && !snippetRow.expanded
                }
            }

            contentItem: RowLayout {
                id: snippetContent
                spacing: snippetRow.metrics.px(10)

                Rectangle {
                    id: snippetBadge
                    objectName: "snippetQuickBadge"
                    visible: snippetRow.showQuickIndex && snippetRow.quickIndex >= 1 && snippetRow.quickIndex <= 9
                    Layout.leftMargin: snippetRow.metrics.px(8)
                    Layout.preferredWidth: snippetRow.metrics.px(20)
                    Layout.preferredHeight: snippetRow.metrics.px(20)
                    Layout.alignment: Qt.AlignVCenter
                    radius: snippetRow.metrics.px(6)
                    color: snippetRow.pal.primaryBottom
                    FText {
                        anchors.centerIn: parent
                        pal: snippetRow.pal
                        metrics: snippetRow.metrics
                        px: 11
                        font.weight: Font.Bold
                        font.features: ({ "tnum": 1 })
                        color: snippetRow.pal.accentText
                        text: String(snippetRow.quickIndex)
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: snippetBadge.visible ? 0 : snippetRow.metrics.px(12)
                    spacing: snippetRow.metrics.px(2)

                    FText {
                        Layout.fillWidth: true
                        pal: snippetRow.pal
                        metrics: snippetRow.metrics
                        font.weight: Font.DemiBold
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        color: snippetRow.pal.text
                        text: snippetRow.snippetTitle
                    }
                    Flow {
                        id: snippetTagsFlow
                        objectName: "snippetTagsFlow"
                        Layout.fillWidth: true
                        visible: snippetRow.snippetTags.length > 0
                        spacing: snippetRow.metrics.px(4)
                        Repeater {
                            model: snippetRow.snippetTags.slice(0, 4)
                            Rectangle {
                                id: tagPill
                                required property string modelData
                                radius: snippetRow.metrics.px(5)
                                color: snippetRow.pal.overlay(0.08)
                                implicitWidth: Math.min(tagLabel.implicitWidth + snippetRow.metrics.px(10),
                                                        Math.max(snippetRow.metrics.px(32), snippetTagsFlow.width))
                                implicitHeight: tagLabel.implicitHeight + snippetRow.metrics.px(2)
                                FText {
                                    id: tagLabel
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, Math.max(0, tagPill.width - snippetRow.metrics.px(10)))
                                    elide: Text.ElideRight
                                    pal: snippetRow.pal
                                    metrics: snippetRow.metrics
                                    px: 10.5
                                    color: snippetRow.pal.secondary
                                    text: tagPill.modelData
                                }
                            }
                        }
                    }
                    FText {
                        Layout.fillWidth: true
                        pal: snippetRow.pal
                        metrics: snippetRow.metrics
                        px: 11.5
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        color: snippetRow.pal.secondary
                        text: snippetRow.snippetPreview
                    }
                }

                IconButton {
                    objectName: "snippetMore"
                    Layout.rightMargin: snippetRow.metrics.px(4)
                    pal: snippetRow.pal
                    size: snippetRow.metrics.px(30)
                    iconSize: snippetRow.metrics.px(16)
                    focusPolicy: Qt.NoFocus
                    fill: snippetRow.expanded ? snippetRow.pal.overlay(0.1) : "transparent"
                    opacity: snippetRow.showButtons ? 1 : 0
                    enabled: opacity > 0
                    iconPath: Icons.more
                    text: i18nc("@action:button clipboard snippet", "More actions")
                    toolTip: snippetRow.pal.touch ? "" : text
                    onClicked: snippetRow.expandToggled()
                }
            }
        }

        Flow {
            id: snippetActions
            Layout.fillWidth: true
            Layout.leftMargin: snippetRow.metrics.px(8)
            Layout.bottomMargin: snippetRow.metrics.px(4)
            visible: snippetRow.expanded
            spacing: snippetRow.metrics.px(6)
            readonly property real buttonHeight: snippetRow.pal.touch ? 44 : snippetRow.metrics.px(30)

            TextButton {
                id: snippetEditAction
                objectName: "snippetEdit"
                pal: snippetRow.pal
                metrics: snippetRow.metrics
                implicitHeight: snippetActions.buttonHeight
                focusPolicy: Qt.NoFocus
                highlighted: snippetRow.keyboardFocus && snippetRow.actionButtons[snippetRow.actionIndex] === snippetEditAction
                iconPath: Icons.pen
                text: i18nc("@action:button clipboard snippet", "Edit")
                onClicked: snippetRow.editRequested()
            }
            TextButton {
                id: snippetQrAction
                objectName: "snippetQr"
                pal: snippetRow.pal
                metrics: snippetRow.metrics
                implicitHeight: snippetActions.buttonHeight
                focusPolicy: Qt.NoFocus
                highlighted: snippetRow.keyboardFocus && snippetRow.actionButtons[snippetRow.actionIndex] === snippetQrAction
                iconPath: Icons.qrCode
                text: i18nc("@action:button clipboard snippet", "QR code")
                onClicked: snippetRow.qrRequested()
            }
            TextButton {
                id: snippetRemoveAction
                objectName: "snippetRemove"
                pal: snippetRow.pal
                metrics: snippetRow.metrics
                implicitHeight: snippetActions.buttonHeight
                focusPolicy: Qt.NoFocus
                highlighted: snippetRow.keyboardFocus && snippetRow.actionButtons[snippetRow.actionIndex] === snippetRemoveAction
                iconPath: Icons.trash
                textColor: snippetRow.pal.danger
                text: i18nc("@action:button clipboard snippet", "Remove")
                onClicked: snippetRow.removeRequested()
            }
        }
    }

    // ---------------------------------------------------------------- header
    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        // Covered, the sheet is the sheet of the list, whatever it held before.
        title: page.covered ? i18nc("@title", "Clipboard")
             : page.mode === "edit" ? i18nc("@title", "Edit entry")
             : page.mode === "snippetEdit" ? (page.snippetEditId !== "" ? i18nc("@title", "Edit snippet") : i18nc("@title", "New snippet"))
             : page.mode === "qr" ? i18nc("@title", "QR code")
             : i18nc("@title", "Clipboard")
        onBack: page.mode !== "list" && !page.covered ? page.closeMode() : page.back()

        IconButton {
            objectName: "clipboardCopyText"
            visible: page.mode === "list" && !page.covered
            enabled: !page.covered
            pal: page.pal
            size: 32
            iconSize: 16
            fill: page.pal.overlay(0.08)
            iconPath: Icons.copyText
            text: i18nc("@action:button", "Copy text from the screen")
            onClicked: page.backend.session.copyText()
        }
        IconButton {
            objectName: "clipboardEmoji"
            visible: page.mode === "list" && !page.covered
            enabled: !page.covered
            pal: page.pal
            size: 32
            iconSize: 16
            fill: page.pal.overlay(0.08)
            iconPath: Icons.smile
            text: i18nc("@action:button opens Plasma's emoji selector", "Emoji")
            onClicked: page.backend.clipboard.openEmoji()
        }
        TextButton {
            objectName: "snippetNew"
            visible: page.mode === "list" && !page.covered && page.activeTab === "snippets"
            enabled: !page.covered
            pal: page.pal
            metrics: page.metrics
            radius: height / 2
            primary: true
            // 44 px targets in touch mode (ADAPTIVE 5.3).
            implicitHeight: page.pal.touch ? 44 : page.metrics.px(26)
            fontSize: 12
            iconPath: Icons.plus
            text: i18nc("@action:button clipboard snippets", "New")
            Accessible.name: i18nc("@action:button", "New snippet")
            onClicked: page.openSnippetEditor("", "", "", "")
        }
        TextButton {
            objectName: "clipboardClear"
            visible: page.mode === "list" && !page.covered && page.activeTab !== "snippets"
                && page.service !== null && page.service.sourceCount > page.service.starredCount
            enabled: !page.covered
            pal: page.pal
            metrics: page.metrics
            radius: height / 2
            fill: page.pal.clearAllFill
            textColor: page.pal.controlText
            // 44 px targets in touch mode (ADAPTIVE 5.3), as the Notification Centre's Clear all.
            implicitHeight: page.pal.touch ? 44 : page.metrics.px(26)
            fontSize: 12
            text: i18nc("@action:button clipboard history", "Clear all")
            Accessible.name: i18nc("@action:button", "Clear clipboard history")
            onClicked: page.service.clearHistory()
        }
    }

    // ---------------------------------------------------------------- list
    PlasmaExtras.SearchField {
        id: search
        objectName: "clipboardSearch"
        Layout.fillWidth: true
        Layout.preferredHeight: page.pal.touch ? Math.max(44, implicitHeight) : implicitHeight
        visible: page.mode === "list" && !page.covered
        enabled: !page.covered
        placeholderText: page.activeTab === "snippets"
            ? i18nc("@info:placeholder", "Search snippets")
            : i18nc("@info:placeholder", "Search the clipboard")
        Accessible.name: page.activeTab === "snippets"
            ? i18nc("@label:textbox", "Search snippets")
            : i18nc("@label:textbox", "Search the clipboard")
        Keys.onPressed: event => {
            if (page.drops(event)) {
                return;
            }
            if (event.key === Qt.Key_Alt) {
                page.altHeld = true;
                event.accepted = false;
                return;
            }
            if (page.handleQuickPick(event)) {
                event.accepted = true;
                return;
            }
            event.accepted = false;
        }
        Keys.onReleased: event => {
            if (event.key === Qt.Key_Alt) {
                page.altHeld = false;
            }
            event.accepted = false;
        }
        Keys.onDownPressed: event => {
            if (page.drops(event)) {
                return;
            }
            page.keyboardMode = true;
            page.focusList();
            event.accepted = true;
        }
        Keys.onReturnPressed: event => {
            if (page.drops(event)) {
                return;
            }
            if (page.activeTab === "snippets") {
                page.chooseSnippet(Math.max(0, snippetsList.currentIndex));
            } else {
                page.choose(Math.max(0, list.currentIndex));
            }
            event.accepted = true;
        }
        Keys.onEnterPressed: event => Keys.returnPressed(event)
        onTextChanged: {
            list.currentIndex = 0;
            snippetsList.currentIndex = 0;
        }
    }

    // All / Starred (when starred entries exist) / Snippets tabs.
    Component {
        id: starredTabComponent
        QQC2.TabButton {
            objectName: "clipboardTab-starred"
            text: i18nc("@title:tab clipboard history", "Starred")
            Accessible.role: Accessible.PageTab
            Accessible.name: text
            onClicked: page.selectTab("starred")
        }
    }
    QQC2.TabBar {
        id: tabs
        objectName: "clipboardTabs"
        Layout.fillWidth: true
        visible: page.mode === "list" && !page.covered
        enabled: !page.covered
        // The Starred tab says that something is starred, so it is not there while covered.
        readonly property bool hasStarred: page.service !== null && !page.covered && page.service.starredCount > 0
        property var starredTabItem: null
        // The bar gives its buttons its content height: 44 px tabs in touch mode.
        contentHeight: page.pal.touch ? 44 : Math.max(allTab.implicitHeight, snippetsTab.implicitHeight)
        function syncStarredTab(): void {
            if (hasStarred && !starredTabItem) {
                const btn = starredTabComponent.createObject(tabs.contentItem);
                if (btn) {
                    starredTabItem = btn;
                    insertItem(1, btn);
                }
            } else if (!hasStarred && starredTabItem) {
                const old = takeItem(1);
                starredTabItem = null;
                if (old) {
                    old.destroy();
                }
            }
            page.syncTabBar();
        }
        onHasStarredChanged: syncStarredTab()
        Component.onCompleted: syncStarredTab()
        Component.onDestruction: {
            if (starredTabItem) {
                starredTabItem.destroy();
                starredTabItem = null;
            }
        }
        onCurrentIndexChanged: {
            if (!tabs.activeFocus || page.covered) {
                return;
            }
            const entry = page.tabModel[currentIndex];
            if (entry && entry.id !== page.activeTab) {
                page.selectTab(entry.id);
            }
        }
        QQC2.TabButton {
            id: allTab
            objectName: "clipboardTab-all"
            text: i18nc("@title:tab clipboard history", "All")
            Accessible.role: Accessible.PageTab
            Accessible.name: text
            onClicked: page.selectTab("all")
        }
        QQC2.TabButton {
            id: snippetsTab
            objectName: "clipboardTab-snippets"
            text: i18nc("@title:tab clipboard snippets", "Snippets")
            Accessible.role: Accessible.PageTab
            Accessible.name: text
            onClicked: page.selectTab("snippets")
        }
    }

    ListView {
        id: list
        objectName: "clipboardList"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.min(contentHeight, page.listMaxHeight)
        Layout.minimumHeight: count > 0 ? Math.min(contentHeight, page.metrics.px(120)) : 0
        visible: page.mode === "list" && page.activeTab !== "snippets" && count > 0
        enabled: !page.covered
        clip: true
        spacing: page.metrics.px(2)
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        keyNavigationEnabled: false
        activeFocusOnTab: true
        currentIndex: 0
        // Covered, there are no rows: nothing of the history is made, so nothing of it is drawn
        // or named for assistive technology.
        model: page.service && !page.covered ? page.service.model : null
        Accessible.role: Accessible.List
        Accessible.name: i18nc("@label", "Clipboard history")

        onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
        onCountChanged: {
            if (count > 0 && (currentIndex < 0 || currentIndex >= count)) {
                currentIndex = currentIndex < 0 ? 0 : count - 1;
            }
            if (count === 0 && activeFocus && !page.covered) {
                search.forceActiveFocus(Qt.TabFocusReason);
            }
        }

        Keys.onReleased: event => {
            if (event.key === Qt.Key_Alt) {
                page.altHeld = false;
            }
            event.accepted = false;
        }
        Keys.onPressed: event => {
            if (page.drops(event)) {
                return;
            }
            if (event.key === Qt.Key_Alt) {
                page.altHeld = true;
                event.accepted = false;
                return;
            }
            if (page.handleQuickPick(event)) {
                event.accepted = true;
                return;
            }
            page.keyboardMode = true;
            const current = list.itemAtIndex(list.currentIndex) as ClipboardEntry;
            switch (event.key) {
            case Qt.Key_Up:
            case Qt.Key_Down: {
                page.expandedUuid = "";
                const next = Clip.step(list.currentIndex, event.key === Qt.Key_Up ? -1 : 1, list.count);
                if (next < 0) {
                    search.forceActiveFocus(Qt.TabFocusReason);
                } else {
                    list.currentIndex = next;
                }
                event.accepted = true;
                return;
            }
            case Qt.Key_Home:
            case Qt.Key_End:
                list.currentIndex = event.key === Qt.Key_Home ? 0 : list.count - 1;
                event.accepted = true;
                return;
            case Qt.Key_PageUp:
            case Qt.Key_PageDown: {
                const rows = Math.max(1, Math.floor(list.height / page.metrics.px(52)));
                list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex + (event.key === Qt.Key_PageUp ? -rows : rows)));
                event.accepted = true;
                return;
            }
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (current && current.expanded) {
                    current.pressAction(page.actionIndex);
                } else {
                    page.choose(list.currentIndex);
                }
                event.accepted = true;
                return;
            case Qt.Key_Delete:
                page.remove(list.currentIndex);
                event.accepted = true;
                return;
            case Qt.Key_Menu:
            case Qt.Key_Right:
                if (current && current.expanded) {
                    page.actionIndex = Math.min(page.actionIndex + 1, current.actionButtons.length - 1);
                } else if (current) {
                    page.expandedUuid = String(current.model.uuid);
                    page.actionIndex = 0;
                }
                event.accepted = true;
                return;
            case Qt.Key_Left:
                if (current && current.expanded) {
                    if (page.actionIndex > 0) {
                        page.actionIndex -= 1;
                    } else {
                        page.expandedUuid = "";
                    }
                    event.accepted = true;
                    return;
                }
                break;
            case Qt.Key_Space:
                // A list item's own key, as on the notification cards and the stock widget's rows:
                // it presses the action the arrows are on, or chooses the entry (it went to the
                // search field as a typed space).
                if (current && current.expanded) {
                    current.pressAction(page.actionIndex);
                } else {
                    page.choose(list.currentIndex);
                }
                event.accepted = true;
                return;
            case Qt.Key_Backspace:
                search.text = search.text.slice(0, -1);
                search.forceActiveFocus(Qt.TabFocusReason);
                event.accepted = true;
                return;
            case Qt.Key_F:
                if (event.modifiers & Qt.ControlModifier) {
                    search.forceActiveFocus(Qt.TabFocusReason);
                    search.selectAll();
                    event.accepted = true;
                    return;
                }
                break;
            }
            if (!(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) && Clip.typesText(event.text)) {
                page.typeToSearch(event.text);
                event.accepted = true;
                return;
            }
            // Tab, Escape and the rest go on (Keys accepts the event before this handler runs).
            event.accepted = false;
        }

        delegate: ClipboardEntry {
            id: entryItem
            pal: page.pal
            metrics: page.metrics
            current: entryItem.ListView.isCurrentItem
            keyboardFocus: list.activeFocus && page.keyboardMode
            expanded: page.expandedUuid !== "" && page.expandedUuid === String(entryItem.model.uuid)
            actionIndex: page.actionIndex
            quickIndex: entryItem.index < 9 ? entryItem.index + 1 : -1
            showQuickIndex: page.altHeld
            onHovered: {
                page.keyboardMode = false;
                list.currentIndex = entryItem.index;
            }
            onChosen: page.choose(entryItem.index)
            onStarToggled: page.toggleStar(entryItem.index)
            onExpandToggled: {
                page.actionIndex = 0;
                list.currentIndex = entryItem.index;
                page.expandedUuid = entryItem.expanded ? "" : String(entryItem.model.uuid);
            }
            onPlainTextRequested: page.copyPlainText(entryItem.index)
            onSaveSnippetRequested: page.saveEntryAsSnippet(entryItem.index)
            onEditRequested: page.openMode("edit", entryItem.index)
            onQrRequested: page.openMode("qr", entryItem.index)
            onActionsRequested: {
                page.service.invokeAction(String(entryItem.model.uuid));
                page.backend.closeRequested();
            }
            onRemoveRequested: page.remove(entryItem.index)
        }
    }

    ListView {
        id: snippetsList
        objectName: "snippetsList"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: Math.min(contentHeight, page.listMaxHeight)
        Layout.minimumHeight: count > 0 ? Math.min(contentHeight, page.metrics.px(120)) : 0
        visible: page.mode === "list" && page.activeTab === "snippets" && count > 0
        enabled: !page.covered
        clip: true
        spacing: page.metrics.px(2)
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        keyNavigationEnabled: false
        activeFocusOnTab: true
        currentIndex: 0
        model: page.covered ? undefined : page.filteredSnippets
        Accessible.role: Accessible.List
        Accessible.name: i18nc("@label", "Snippets")

        onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
        onCountChanged: {
            if (count > 0 && (currentIndex < 0 || currentIndex >= count)) {
                currentIndex = currentIndex < 0 ? 0 : count - 1;
            }
            if (count === 0 && activeFocus && !page.covered) {
                search.forceActiveFocus(Qt.TabFocusReason);
            }
        }

        Keys.onReleased: event => {
            if (event.key === Qt.Key_Alt) {
                page.altHeld = false;
            }
            event.accepted = false;
        }
        Keys.onPressed: event => {
            if (page.drops(event)) {
                return;
            }
            if (event.key === Qt.Key_Alt) {
                page.altHeld = true;
                event.accepted = false;
                return;
            }
            if (page.handleQuickPick(event)) {
                event.accepted = true;
                return;
            }
            page.keyboardMode = true;
            const current = snippetsList.itemAtIndex(snippetsList.currentIndex) as SnippetRow;
            switch (event.key) {
            case Qt.Key_Up:
            case Qt.Key_Down: {
                page.expandedSnippetId = "";
                const next = Clip.step(snippetsList.currentIndex, event.key === Qt.Key_Up ? -1 : 1, snippetsList.count);
                if (next < 0) {
                    search.forceActiveFocus(Qt.TabFocusReason);
                } else {
                    snippetsList.currentIndex = next;
                }
                event.accepted = true;
                return;
            }
            case Qt.Key_Home:
            case Qt.Key_End:
                snippetsList.currentIndex = event.key === Qt.Key_Home ? 0 : snippetsList.count - 1;
                event.accepted = true;
                return;
            case Qt.Key_PageUp:
            case Qt.Key_PageDown: {
                const rows = Math.max(1, Math.floor(snippetsList.height / page.metrics.px(56)));
                snippetsList.currentIndex = Math.max(0, Math.min(snippetsList.count - 1,
                    snippetsList.currentIndex + (event.key === Qt.Key_PageUp ? -rows : rows)));
                event.accepted = true;
                return;
            }
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_Space:
                if (current && current.expanded) {
                    current.pressAction(page.actionIndex);
                } else {
                    page.chooseSnippet(snippetsList.currentIndex);
                }
                event.accepted = true;
                return;
            case Qt.Key_Delete:
                page.removeSnippetAt(snippetsList.currentIndex);
                event.accepted = true;
                return;
            case Qt.Key_Menu:
            case Qt.Key_Right:
                if (current && current.expanded) {
                    page.actionIndex = Math.min(page.actionIndex + 1, current.actionButtons.length - 1);
                } else if (current) {
                    page.expandedSnippetId = current.snippetId;
                    page.actionIndex = 0;
                }
                event.accepted = true;
                return;
            case Qt.Key_Left:
                if (current && current.expanded) {
                    if (page.actionIndex > 0) {
                        page.actionIndex -= 1;
                    } else {
                        page.expandedSnippetId = "";
                    }
                    event.accepted = true;
                    return;
                }
                break;
            case Qt.Key_Backspace:
                search.text = search.text.slice(0, -1);
                search.forceActiveFocus(Qt.TabFocusReason);
                event.accepted = true;
                return;
            case Qt.Key_F:
                if (event.modifiers & Qt.ControlModifier) {
                    search.forceActiveFocus(Qt.TabFocusReason);
                    search.selectAll();
                    event.accepted = true;
                    return;
                }
                break;
            }
            if (!(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) && Clip.typesText(event.text)) {
                page.typeToSearch(event.text);
                event.accepted = true;
                return;
            }
            event.accepted = false;
        }

        delegate: SnippetRow {
            id: snippetItem
            pal: page.pal
            metrics: page.metrics
            current: snippetItem.ListView.isCurrentItem
            keyboardFocus: snippetsList.activeFocus && page.keyboardMode
            expanded: page.expandedSnippetId !== "" && page.expandedSnippetId === snippetItem.snippetId
            actionIndex: page.actionIndex
            quickIndex: snippetItem.index < 9 ? snippetItem.index + 1 : -1
            showQuickIndex: page.altHeld
            onHovered: {
                page.keyboardMode = false;
                snippetsList.currentIndex = snippetItem.index;
            }
            onChosen: page.chooseSnippet(snippetItem.index)
            onExpandToggled: page.toggleSnippetExpand(snippetItem.index)
            onEditRequested: page.openSnippetEditor(snippetItem.snippetId, snippetItem.snippetTitle,
                                                    Snippets.tagsText(snippetItem.snippetTags), snippetItem.snippetBody)
            onQrRequested: page.openSnippetQr(snippetItem.snippetBody)
            onRemoveRequested: page.removeSnippet(snippetItem.snippetId)
        }
    }

    FText {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: page.metrics.px(64)
        visible: page.mode === "list" && !page.covered && !list.visible && !snippetsList.visible
        pal: page.pal
        metrics: page.metrics
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: page.pal.secondary
        text: page.activeTab === "snippets"
            ? (search.text !== "" ? i18nc("@info snippet search", "No matching snippets")
                                  : i18nc("@info", "No snippets yet. Use New or Save snippet from history."))
            : (!page.service ? "" : search.text !== "" ? i18nc("@info clipboard search", "No matches")
               : page.service.starredOnly ? i18nc("@info", "No starred entries")
               : i18nc("@info", "Clipboard is empty"))
    }

    // ---------------------------------------------------------------- editor
    // Covered, the editor is not made: the draft stays with the page (modeDraft) for the reveal.
    Loader {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: page.metrics.px(200)
        active: page.mode === "edit" && !page.covered
        visible: active
        onLoaded: {
            page.modeFocus = item.textArea;
            Qt.callLater(page.refocusAfterLoad);
        }
        sourceComponent: ColumnLayout {
            id: editView
            readonly property Item textArea: editor
            spacing: page.metrics.px(8)
            function save(): void {
                if (editor.text !== page.modeText) {
                    page.service.edit(page.modeUuid, editor.text);
                }
                page.closeMode();
            }
            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                QQC2.TextArea {
                    id: editor
                    objectName: "clipboardEditor"
                    text: page.modeDraft
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    Accessible.name: i18nc("@label:textbox", "Entry text")
                    Component.onCompleted: cursorPosition = text.length
                    onTextEdited: page.modeDraft = text
                    // Enter saves as in the stock widget's editor; Shift+Enter starts a new line.
                    Keys.onPressed: event => {
                        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                            editView.save();
                            event.accepted = true;
                        } else {
                            event.accepted = false;
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: page.metrics.px(8)
                Item {
                    Layout.fillWidth: true
                }
                TextButton {
                    pal: page.pal
                    metrics: page.metrics
                    implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
                    sidePadding: page.metrics.px(14)
                    text: i18nc("@action:button", "Cancel")
                    onClicked: page.closeMode()
                }
                TextButton {
                    objectName: "clipboardSave"
                    pal: page.pal
                    metrics: page.metrics
                    primary: true
                    implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
                    sidePadding: page.metrics.px(14)
                    text: i18nc("@action:button save the edited clipboard entry", "Save")
                    onClicked: editView.save()
                }
            }
        }
    }

    // ---------------------------------------------------------------- snippet editor
    // The fields write each edit back to the page, so an unsaved snippet outlives a cover.
    Loader {
        id: snippetEditLoader
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: page.metrics.px(290)
        active: page.mode === "snippetEdit" && !page.covered
        visible: active
        onLoaded: {
            page.modeFocus = item.titleField;
            Qt.callLater(page.refocusAfterLoad);
        }
        sourceComponent: ColumnLayout {
            id: snippetForm
            readonly property Item titleField: snippetTitleField
            readonly property bool bodyTooLong: snippetBodyField.text.length > Snippets.MAX_BODY
            readonly property bool isEditingExisting: page.snippetEditId !== ""
                && page.snippets.some(s => s && s.id === page.snippetEditId)
            readonly property bool atCapacity: !isEditingExisting && page.snippets.length >= Snippets.MAX_ITEMS
            readonly property string validationError: atCapacity
                ? i18nc("@info:status",
                        "Snippet limit reached (%1). Remove a snippet before saving a new one.",
                        Snippets.MAX_ITEMS)
                : (bodyTooLong
                    ? i18nc("@info:status",
                            "Snippet text exceeds the %1-character limit.",
                            Snippets.MAX_BODY)
                    : page.snippetEditError)
            spacing: page.metrics.px(8)
            function save(): void {
                if (snippetBodyField.text.trim() === "") {
                    return;
                }
                page.saveSnippet(snippetTitleField.text, snippetTagsField.text, snippetBodyField.text);
            }
            QQC2.TextField {
                id: snippetTitleField
                objectName: "snippetTitle"
                Layout.fillWidth: true
                Layout.preferredHeight: page.pal.touch ? Math.max(44, implicitHeight) : implicitHeight
                text: page.snippetEditTitle
                maximumLength: Snippets.MAX_TITLE
                placeholderText: i18nc("@info:placeholder", "Title (optional)")
                Accessible.name: i18nc("@label:textbox", "Snippet title")
                onTextEdited: page.snippetEditTitle = text
                Keys.onReturnPressed: event => {
                    snippetTagsField.forceActiveFocus(Qt.TabFocusReason);
                    event.accepted = true;
                }
                Keys.onEnterPressed: event => Keys.returnPressed(event)
            }
            QQC2.TextField {
                id: snippetTagsField
                objectName: "snippetTags"
                Layout.fillWidth: true
                Layout.preferredHeight: page.pal.touch ? Math.max(44, implicitHeight) : implicitHeight
                text: page.snippetEditTags
                placeholderText: i18nc("@info:placeholder", "Tags (comma-separated, optional)")
                Accessible.name: i18nc("@label:textbox", "Snippet tags")
                onTextEdited: page.snippetEditTags = text
                Keys.onReturnPressed: event => {
                    snippetBodyField.forceActiveFocus(Qt.TabFocusReason);
                    event.accepted = true;
                }
                Keys.onEnterPressed: event => Keys.returnPressed(event)
            }
            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: page.metrics.px(110)
                QQC2.TextArea {
                    id: snippetBodyField
                    objectName: "snippetBody"
                    text: page.snippetEditBody
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    placeholderText: i18nc("@info:placeholder", "Snippet text")
                    Accessible.name: i18nc("@label:textbox", "Snippet text")
                    Component.onCompleted: cursorPosition = text.length
                    onTextChanged: page.snippetEditError = ""
                    onTextEdited: page.snippetEditBody = text
                    // Ctrl+Enter saves; plain Enter starts a new line for multi-line snippets.
                    Keys.onPressed: event => {
                        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                && (event.modifiers & Qt.ControlModifier)) {
                            snippetForm.save();
                            event.accepted = true;
                        } else {
                            event.accepted = false;
                        }
                    }
                }
            }
            FText {
                Layout.fillWidth: true
                pal: page.pal
                metrics: page.metrics
                px: 11.5
                wrapMode: Text.WordWrap
                color: page.pal.secondary
                text: i18nc("@info:hint", "Tokens: {{date}}, {{time}}, {{datetime}}")
            }
            FText {
                objectName: "snippetError"
                Layout.fillWidth: true
                visible: snippetForm.validationError !== ""
                pal: page.pal
                metrics: page.metrics
                px: 11.5
                wrapMode: Text.WordWrap
                color: page.pal.danger
                text: snippetForm.validationError
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: page.metrics.px(8)
                Item {
                    Layout.fillWidth: true
                }
                TextButton {
                    objectName: "snippetCancel"
                    pal: page.pal
                    metrics: page.metrics
                    implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
                    sidePadding: page.metrics.px(14)
                    text: i18nc("@action:button", "Cancel")
                    onClicked: page.closeMode()
                }
                TextButton {
                    objectName: "snippetSave"
                    pal: page.pal
                    metrics: page.metrics
                    primary: true
                    enabled: snippetBodyField.text.trim().length > 0 && !snippetForm.bodyTooLong && !snippetForm.atCapacity
                    implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
                    sidePadding: page.metrics.px(14)
                    text: i18nc("@action:button save snippet", "Save")
                    onClicked: snippetForm.save()
                }
            }
        }
    }

    // ---------------------------------------------------------------- QR code
    // ClipboardQrView.qml needs Prison's QML module; without it the Loader fails and a note says so.
    Loader {
        id: qrLoader
        objectName: "clipboardQrLoader"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: page.metrics.px(280)
        active: page.mode === "qr" && !page.covered
        visible: active
        source: "ClipboardQrView.qml"
        // Without the module there is no QR view to focus: the page shows its back button first.
        onStatusChanged: {
            if (status === Loader.Error) {
                page.modeFocus = header.backButton;
                Qt.callLater(page.refocusAfterLoad);
            }
        }
        onLoaded: {
            item.pal = Qt.binding(() => page.pal);
            item.metrics = Qt.binding(() => page.metrics);
            item.text = Qt.binding(() => page.modeText);
            page.modeFocus = item;
            Qt.callLater(page.refocusAfterLoad);
        }
        FText {
            anchors.fill: parent
            visible: qrLoader.status === Loader.Error
            pal: page.pal
            metrics: page.metrics
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: page.pal.secondary
            text: i18nc("@info", "QR codes need KDE Frameworks' Prison, which is not installed")
        }
    }

    // ---------------------------------------------------------------- cover
    // What the sheet shows while covered, in place of everything above it. It names itself for
    // assistive technology, as the Presentation page's notices do.
    ColumnLayout {
        objectName: "clipboardCover"
        Layout.fillWidth: true
        visible: page.covered
        enabled: page.covered
        spacing: page.metrics.px(10)

        FText {
            objectName: "clipboardCoverTitle"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            font.weight: Font.Bold
            text: i18nc("@info", "Clipboard history and snippets are hidden while Presentation is on or may be on.")
            Accessible.role: Accessible.StaticText
            Accessible.name: text
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        FText {
            objectName: "clipboardCoverNote"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            px: 11.5
            color: page.pal.secondary
            text: i18nc("@info", "Reveal once shows them until this sheet closes or a new Presentation session starts. Other apps and clipboard tools are not covered.")
            Accessible.role: Accessible.StaticText
            Accessible.name: text
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        RowLayout {
            Layout.fillWidth: true
            Item {
                Layout.fillWidth: true
            }
            TextButton {
                id: revealButton
                objectName: "clipboardReveal"
                Layout.minimumWidth: 0
                Layout.maximumWidth: page.width
                pal: page.pal
                metrics: page.metrics
                primary: true
                radius: height / 2
                // 44 px targets in touch mode (ADAPTIVE 5.3), as the editor's Save.
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
                sidePadding: page.metrics.px(14)
                text: i18nc("@action:button", "Reveal once")
                onClicked: page.revealOnce()
            }
        }
    }

    // ---------------------------------------------------------------- footer
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        visible: page.mode === "list" && !page.covered
        color: page.pal.overlay(0.08)
    }
    RowLayout {
        id: footer
        Layout.fillWidth: true
        visible: page.mode === "list" && !page.covered
        spacing: page.metrics.px(8)
        Item {
            Layout.fillWidth: true
        }
        TextButton {
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            // Disabled on the button itself: a disabled parent does not keep an item from taking
            // the focus (Qt 6.12.1).
            enabled: !page.covered
            implicitHeight: page.pal.touch ? 44 : page.metrics.px(32)
            radius: height / 2
            sidePadding: page.metrics.px(14)
            fill: page.pal.overlay(0.08)
            fontSize: 12.5
            iconPath: Icons.settingsSmall
            text: i18nc("@action:button", "Clipboard settings")
            onClicked: {
                page.backend.closeRequested();
                page.service.configure();
            }
        }
    }
}
