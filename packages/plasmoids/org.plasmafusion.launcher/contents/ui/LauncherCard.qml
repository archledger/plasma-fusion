/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.extras as PlasmaExtras

import "../code/launcher.js" as Launcher
import "../code/commands.js" as Commands

// The launcher card in board coordinates: (0, 0) is the top-left corner of the 680 px wide
// window, including the Plasma style frame (1 px edge + 24 px padding = 25 px inset). Rows,
// fields, chips and gaps next to text follow the user's text size (`metrics`); the inset is
// the style frame's and stays.
FocusScope {
    id: card

    property var launcher
    property FusionColors pal
    property FusionMetrics metrics
    property real cornerRadius: 22

    Motion {
        id: fallbackMotion
    }
    readonly property Motion activeMotion: pal ? pal.motion : fallbackMotion
    property real revealOffset: 0
    property real revealOpacity: 1
    property real viewSlideOffset: 0
    property real viewSlideFrom: 8
    property bool _suppressViewSlide: false
    property int _lastChipIndex: 0

    opacity: revealOpacity
    transform: Translate {
        y: card.revealOffset
    }

    function playReveal(): void {
        if (activeMotion.animate) {
            revealOffset = 8;
            revealOpacity = 0;
            revealAnim.restart();
        } else {
            revealAnim.stop();
            revealOffset = 0;
            revealOpacity = 1;
        }
    }

    function triggerViewSlide(direction: int): void {
        if (_suppressViewSlide) {
            return;
        }
        if (activeMotion.animate) {
            viewSlideFrom = 8 * direction;
            viewSlideOffset = viewSlideFrom;
            viewSlideAnim.restart();
        } else {
            viewSlideAnim.stop();
            viewSlideOffset = 0;
        }
    }

    ParallelAnimation {
        id: revealAnim
        NumberAnimation {
            target: card
            property: "revealOffset"
            from: 8
            to: 0
            duration: card.activeMotion.toggle
            easing.type: card.activeMotion.bezierEasing
            easing.bezierCurve: card.activeMotion.emphasizedCurve
        }
        NumberAnimation {
            target: card
            property: "revealOpacity"
            from: 0
            to: 1
            duration: card.activeMotion.toggle
            easing.type: card.activeMotion.bezierEasing
            easing.bezierCurve: card.activeMotion.emphasizedCurve
        }
    }

    NumberAnimation {
        id: viewSlideAnim
        target: card
        property: "viewSlideOffset"
        from: card.viewSlideFrom
        to: 0
        duration: card.activeMotion.toggle
        easing.type: card.activeMotion.bezierEasing
        easing.bezierCurve: card.activeMotion.standardCurve
    }

    readonly property int inset: 25
    readonly property int innerWidth: width - 2 * inset

    // home | history (recently and often used apps) | places | category | apps | recent (files)
    property string view: "home"
    property int chipIndex: 0
    onViewChanged: triggerViewSlide(view === "home" ? -1 : 1)
    onSearchingChanged: triggerViewSlide(searching ? 1 : -1)
    // The chosen chip's key. The launcher rebuilds its chips when the menu changes (hiding or
    // removing the last app of a category takes that category's chip away), so the index is found
    // again by key; a category that is gone gives way to "All", the home view.
    property string chipKey: "all"
    property string searchScope: "all"
    readonly property var searchScopes: Commands.SEARCH_SCOPES
    readonly property bool searching: search.text.length > 0
    BuiltinActionText {
        id: actionText
    }
    readonly property var commandMatches: searching
        ? Commands.matchCommands(
            search.text, searchScope, launcher ? launcher.parsedQuickKeys : [],
            actionText.localizedMap, launcher ? launcher.workspaceSets : [])
        : []
    // Enter was pressed before the first search results arrived: launch the top one when they do.
    property bool launchWhenReady: false
    readonly property var chips: launcher ? launcher.chips : []
    onChipsChanged: {
        const index = chips.findIndex(c => c.key === chipKey);
        if (index >= 0) {
            chipIndex = index;
        } else {
            selectChip(0);
        }
    }
    readonly property var categoryModel: launcher && view === "category" && chipIndex > 0 && chipIndex < chips.length
        && chips[chipIndex].row >= 0 ? launcher.rootModel.modelForRow(chips[chipIndex].row) : null
    readonly property var allAppsModel: launcher && view === "apps" ? launcher.allAppsModel() : null

    // Board rows (px, before the text scale): chips 30, header 26, gaps 16, app tiles 84 with a
    // 4 px gap, recent-file rows 52 with a 6 px gap.
    // The category chips grow to the touch minimum in touch mode (ADAPTIVE 5.3); the header's
    // spacing follows them.
    readonly property real chipHeight: Math.max(metrics.px(30), metrics.touch ? 44 : 0)
    readonly property real sectionGap: metrics.px(16)
    readonly property real headerHeight: metrics.px(26)
    readonly property real headerY: chipHeight + sectionGap
    readonly property real gridY: headerY + headerHeight + sectionGap
    readonly property real tileHeight: metrics.px(84)
    readonly property real docHeight: metrics.px(52)
    // App grid columns: six on the board (680 px card: a 634 px grid of 105.67 px cells); fewer
    // when a large text size meets a narrow screen. The epsilon keeps 6 at exactly 680 px.
    readonly property int columns: Math.max(4, Math.min(7, Math.floor((width - 46) / (634 / 6 * metrics.ts) + 1e-6)))

    // Vertical budget of the home view (board: 3 pinned rows and 2 recent rows in a 700 px card:
    // 88 above the grid, 88 per row, 168 for the "Recommended" block).
    readonly property real bodyHeight: body.height
    readonly property real rowPitch: tileHeight + 4
    readonly property real recommendedHeight: 2 * sectionGap + headerHeight + 2 * docHeight + 6
    readonly property bool recommendedFits: launcher && launcher.showRecommended && bodyHeight >= gridY + 2 * rowPitch + recommendedHeight
    // Up to 5 pinned rows in portrait (ADAPTIVE 5.6: a 960 px card), 3 otherwise.
    readonly property int maxPinnedRows: metrics.portrait ? 5 : 3
    readonly property int pinnedRows: Math.max(1, Math.min(maxPinnedRows, Math.floor((bodyHeight - gridY - (recommendedFits ? recommendedHeight : 0) + 4) / rowPitch)))

    function scopeLabel(id: string): string {
        if (id === "apps") {
            return i18nc("@title:tab search scope", "Apps");
        }
        if (id === "files") {
            return i18nc("@title:tab search scope", "Files");
        }
        if (id === "actions") {
            return i18nc("@title:tab search scope", "Actions");
        }
        if (id === "windows") {
            return i18nc("@title:tab search scope", "Windows");
        }
        return i18nc("@title:tab search scope", "All");
    }

    function selectSearchScope(index: int): void {
        if (index < 0 || index >= searchScopes.length) {
            return;
        }
        const nextScope = searchScopes[index].id;
        searchScope = nextScope;
        launchWhenReady = false;
        results.resetPointer();
        if (launcher && launcher.searchScope !== undefined) {
            launcher.searchScope = nextScope;
        }
    }

    function setSearchQuery(text: string): void {
        if (searchScope === "actions") {
            selectSearchScope(0);
        }
        search.text = text;
        search.input.cursorPosition = text.length;
        search.input.forceActiveFocus(Qt.OtherFocusReason);
    }

    function reset() {
        _suppressViewSlide = true;
        search.clear();
        searchScope = "all";
        if (launcher && launcher.searchScope !== undefined) {
            launcher.searchScope = "all";
        }
        launchWhenReady = false;
        view = "home";
        chipIndex = 0;
        _lastChipIndex = 0;
        chipKey = "all";
        viewSlideAnim.stop();
        viewSlideOffset = 0;
        for (const g of [pinnedGrid, docGrid, mainGrid, recentGrid, recentAppsGrid, frequentGrid, placesGrid, foldersGrid]) {
            g.currentIndex = -1;
            g.keyboardNavigation = false;
            g.resetPointer();
            g.positionViewAtBeginning();
        }
        results.keyboardNavigation = false;
        results.resetPointer();
        search.input.forceActiveFocus(Qt.OtherFocusReason);
        _suppressViewSlide = false;
    }

    function openMode(mode: string, argument: string) {
        _suppressViewSlide = true;
        reset();
        _suppressViewSlide = true;
        if (mode === "apps" || mode === "recent") {
            view = mode;
        } else if (mode === "history" || mode === "places") {
            selectChip(chips.findIndex(c => c.view === mode));
        } else if (mode === "category") {
            const index = chips.findIndex(c => c.key === argument);
            if (index > 0) {
                selectChip(index);
            }
        } else if (mode === "search" && argument.length > 0) {
            search.text = argument;
            search.input.cursorPosition = argument.length;
        }
        _suppressViewSlide = false;
    }

    function selectChip(index: int) {
        if (index < 0 || index >= chips.length) {
            return;
        }
        const wasSuppressed = _suppressViewSlide;
        const prevIndex = _lastChipIndex;
        const prevView = view;
        const nextView = chips[index].view || "category";
        const dir = (nextView === "home" && prevView !== "home") || index < prevIndex ? -1 : 1;
        _lastChipIndex = index;
        chipIndex = index;
        chipKey = chips[index].key;
        _suppressViewSlide = true;
        view = nextView;
        _suppressViewSlide = wasSuppressed;
        if (nextView !== prevView || index !== prevIndex) {
            triggerViewSlide(dir);
        }
        for (const g of [mainGrid, recentAppsGrid, frequentGrid, placesGrid, foldersGrid]) {
            g.currentIndex = -1;
            g.positionViewAtBeginning();
        }
    }

    function openMoreCategories() {
        moreMenu.openRelative();
    }

    function goHome() {
        selectChip(0);
    }

    // Text typed while a list or grid has focus goes to the search field; "\b" is Backspace.
    function typeIntoSearch(text: string) {
        search.input.forceActiveFocus(Qt.OtherFocusReason);
        if (text === "\b") {
            const at = search.input.cursorPosition;
            if (search.input.selectedText.length > 0) {
                search.input.remove(search.input.selectionStart, search.input.selectionEnd);
            } else if (at > 0) {
                search.input.remove(at - 1, at);
            }
            return;
        }
        search.input.insert(search.input.cursorPosition, text);
    }

    // The first grid below the chips in the current view.
    function primaryGrid() {
        if (view === "home") {
            return pinnedGrid;
        }
        if (view === "recent") {
            return recentGrid;
        }
        if (view === "history") {
            return recentAppsGrid.count > 0 || frequentGrid.count === 0 ? recentAppsGrid : frequentGrid;
        }
        if (view === "places") {
            return placesGrid.count > 0 || foldersGrid.count === 0 ? placesGrid : foldersGrid;
        }
        return mainGrid;
    }

    // The last grid above the footer in the current view (Up and Shift+Tab from the footer).
    function lastGrid() {
        if (view === "home" && docGrid.visible && docGrid.count > 0) {
            return docGrid;
        }
        if (view === "history" && frequentGrid.visible) {
            return frequentGrid;
        }
        if (view === "places" && foldersGrid.visible) {
            return foldersGrid;
        }
        return primaryGrid();
    }

    // Testing: the pinned tiles' centres in screen coordinates (window origin ox, oy).
    function pinnedCentres(ox: real, oy: real): string {
        const out = [];
        for (let i = 0; i < Math.min(pinnedGrid.count, 12); ++i) {
            const item = pinnedGrid.itemAtIndex(i);
            if (item) {
                const c = item.mapToItem(null, item.width / 2, item.height / 2);
                out.push(i + " " + Math.round(ox + c.x) + "," + Math.round(oy + c.y));
            }
        }
        return out.join("; ");
    }

    function focusSearch() {
        search.input.forceActiveFocus(Qt.BacktabFocusReason);
    }

    function focusFooter() {
        footer.firstButton.forceActiveFocus(Qt.TabFocusReason);
    }

    // Down and Tab from the chips: the view's first row (the next grid when the first has none),
    // or the footer when the view has nothing to focus (Recent with the activity history off or
    // no app used yet, an empty category), so the keys do not stop on the chips.
    function focusFromChips(): void {
        if (!primaryGrid().focusFirst() && !lastGrid().focusFirst()) {
            focusFooter();
        }
    }

    Keys.onEscapePressed: handleEscape()

    function handleEscape() {
        if (searching) {
            search.clear();
            search.input.forceActiveFocus(Qt.OtherFocusReason);
        } else if (view !== "home") {
            goHome();
            search.input.forceActiveFocus(Qt.OtherFocusReason);
        } else if (launcher) {
            launcher.close();
        }
    }

    SearchBox {
        id: search
        x: card.inset
        y: card.inset
        width: card.innerWidth
        height: card.metrics.px(50)
        focus: true
        pal: card.pal
        metrics: card.metrics

        onTextChanged: {
            card.launchWhenReady = false;
            // New results under a resting pointer must not look hovered.
            results.resetPointer();
            if (text.length === 0 && card.searchScope !== "all") {
                card.selectSearchScope(0);
            }
            if (card.launcher) {
                card.launcher.searchText = text;
            }
        }
        onSelectScope: index => {
            if (card.searching) {
                card.selectSearchScope(index);
            }
        }
        onNavigateDown: {
            if (card.searching) {
                results.focusFromSearch();
            } else if (!card.primaryGrid().focusFirst() && !card.lastGrid().focusFirst()) {
                // Nothing to focus in the view (focusFromChips()): the chips below the field.
                chipRow.forceActiveFocus(Qt.TabFocusReason);
            }
        }
        onAccepted: {
            if (card.searching) {
                if (results.totalCount > 0) {
                    results.launchCurrent();
                } else {
                    card.launchWhenReady = true;
                }
            }
            // With an empty field Enter does nothing: the grids launch with Enter themselves
            // once the keyboard is in them, and a hovered tile is not a choice.
        }
        onEscapePressed: card.handleEscape()
        onNavigateTab: backwards => {
            if (backwards) {
                card.focusFooterLast();
            } else if (card.searching) {
                scopeChipRow.forceActiveFocus(Qt.TabFocusReason);
            } else {
                chipRow.forceActiveFocus(Qt.TabFocusReason);
            }
        }
    }

    function focusFooterLast() {
        footer.lastButton.forceActiveFocus(Qt.BacktabFocusReason);
    }

    // A tile dragged out of the card: the launcher gets out of the way (BACKLOG M3). Below the
    // grids, so that the pinned grid's own drop area (reordering) gets the drags over it; moving
    // between the two is not leaving (the launcher waits a moment, see dragLeftCard()).
    DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onEntered: {
            if (card.launcher) {
                card.launcher.dragInsideCard();
            }
        }
        onExited: {
            if (card.launcher) {
                card.launcher.dragLeftCard();
            }
        }
        onDropped: drop => drop.accept(Qt.IgnoreAction)
    }

    Item {
        id: body
        x: card.inset
        y: search.y + search.height + card.sectionGap
        width: card.innerWidth
        height: footer.y - card.sectionGap - y

        // Category chips. Chips that do not fit move into a round "more" chip with a menu.
        FocusScope {
            id: chipRow
            objectName: "launcherChips"
            width: parent.width
            height: card.chipHeight
            visible: !card.searching
            activeFocusOnTab: true
            Accessible.role: Accessible.PageTabList
            Accessible.name: i18nc("@label", "Categories")

            readonly property real chipGap: card.metrics.px(8)
            readonly property int fitCount: {
                const n = chipRepeater.count;
                let total = 0;
                for (let i = 0; i < n; ++i) {
                    const item = chipRepeater.itemAt(i);
                    total += (item ? item.implicitWidth : 0) + (i > 0 ? chipGap : 0);
                }
                if (total <= width) {
                    return n;
                }
                let used = 0;
                let k = 0;
                for (let i = 0; i < n; ++i) {
                    const item = chipRepeater.itemAt(i);
                    const w = (item ? item.implicitWidth : 0) + (i > 0 ? chipGap : 0);
                    if (used + w + chipGap + card.chipHeight > width) {
                        break;
                    }
                    used += w;
                    k++;
                }
                return Math.max(1, k);
            }
            readonly property bool overflowing: fitCount < chipRepeater.count

            Row {
                spacing: chipRow.chipGap

                Repeater {
                    id: chipRepeater
                    model: card.chips

                    delegate: Chip {
                        required property int index
                        required property var modelData
                        visible: index < chipRow.fitCount
                        pal: card.pal
                        metrics: card.metrics
                        text: modelData.label
                        selected: index === card.chipIndex
                        showFocus: selected && chipRow.activeFocus
                        onClicked: card.selectChip(index)
                    }
                }

                Chip {
                    id: moreChip
                    visible: chipRow.overflowing
                    implicitWidth: card.chipHeight
                    pal: card.pal
                    metrics: card.metrics
                    text: ""
                    selected: card.chipIndex >= chipRow.fitCount
                    showFocus: selected && chipRow.activeFocus
                    Accessible.name: i18nc("@action:button", "More categories")
                    onClicked: card.openMoreCategories()

                    Glyph {
                        anchors.centerIn: parent
                        name: "more"
                        size: card.metrics.px(16)
                        strokeWidth: 3.8
                        color: moreChip.selected ? "#ffffff" : card.pal.textSecondary
                    }
                }
            }

            Keys.onLeftPressed: card.selectChip(Math.max(0, card.chipIndex - 1))
            Keys.onRightPressed: card.selectChip(Math.min(card.chips.length - 1, card.chipIndex + 1))
            Keys.onUpPressed: card.focusSearch()
            Keys.onDownPressed: card.focusFromChips()
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    if (card.chipIndex >= chipRow.fitCount) {
                        card.openMoreCategories();
                    } else {
                        card.primaryGrid().focusFirst();
                    }
                    event.accepted = true;
                } else if (event.key === Qt.Key_Backspace) {
                    card.typeIntoSearch("\b");
                    event.accepted = true;
                } else if (Launcher.isPrintable(event.text) && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                    card.typeIntoSearch(event.text);
                    event.accepted = true;
                }
            }
            Keys.onTabPressed: {
                if (card.view === "category" || card.view === "history" || card.view === "places") {
                    card.focusFromChips();
                } else {
                    topHeader.button.forceActiveFocus(Qt.TabFocusReason);
                }
            }
            Keys.onBacktabPressed: card.focusSearch()
        }

        PlasmaExtras.Menu {
            id: moreMenu
            visualParent: moreChip
            placement: PlasmaExtras.Menu.BottomPosedLeftAlignedPopup
        }

        Instantiator {
            model: chipRow.overflowing ? card.chips.slice(chipRow.fitCount) : []
            delegate: PlasmaExtras.MenuItem {
                required property int index
                required property var modelData
                text: modelData.label
                // One choice: mark the current category instead of showing checkboxes.
                icon: card.chipIndex === chipRow.fitCount + index ? "checkmark" : ""
                onClicked: card.selectChip(chipRow.fitCount + index)
            }
            onObjectAdded: (index, object) => moreMenu.addMenuItem(object)
            onObjectRemoved: (index, object) => moreMenu.removeMenuItem(object)
        }

        // Search scope filter chips (All | Apps | Files | Actions | Windows; Ctrl+1..Ctrl+5).
        FocusScope {
            id: scopeChipRow
            objectName: "searchScopeChips"
            width: parent.width
            height: card.chipHeight
            visible: card.searching
            activeFocusOnTab: true
            Accessible.role: Accessible.PageTabList
            Accessible.name: i18nc("@label", "Search scope")

            readonly property int currentScopeIndex: Math.max(0, card.searchScopes.findIndex(s => s.id === card.searchScope))

            Row {
                spacing: card.metrics.px(8)

                Repeater {
                    model: card.searchScopes

                    delegate: Chip {
                        required property int index
                        required property var modelData
                        pal: card.pal
                        metrics: card.metrics
                        text: card.scopeLabel(modelData.id)
                        selected: modelData.id === card.searchScope
                        showFocus: selected && scopeChipRow.activeFocus
                        onClicked: card.selectSearchScope(index)
                    }
                }
            }

            Keys.onLeftPressed: card.selectSearchScope(Math.max(0, currentScopeIndex - 1))
            Keys.onRightPressed: card.selectSearchScope(Math.min(card.searchScopes.length - 1, currentScopeIndex + 1))
            Keys.onUpPressed: card.focusSearch()
            Keys.onBacktabPressed: card.focusSearch()
            Keys.onDownPressed: {
                if (results.totalCount > 0 || results.handoffShown) {
                    results.focusFromSearch();
                } else {
                    card.focusFooter();
                }
            }
            Keys.onTabPressed: {
                if (results.totalCount > 0 || results.handoffShown) {
                    results.focusFromSearch();
                } else {
                    card.focusFooter();
                }
            }
            Keys.onPressed: event => {
                const scopeIndex = Commands.scopeIndexForKey(event.key, event.modifiers, Qt.ControlModifier, Qt.AltModifier | Qt.MetaModifier);
                if (scopeIndex >= 0) {
                    card.selectSearchScope(scopeIndex);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    if (results.totalCount > 0) {
                        results.launchCurrent();
                    } else {
                        card.launchWhenReady = true;
                    }
                    event.accepted = true;
                } else if (event.key === Qt.Key_Backspace) {
                    card.typeIntoSearch("\b");
                    event.accepted = true;
                } else if (Launcher.isPrintable(event.text) && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                    card.typeIntoSearch(event.text);
                    event.accepted = true;
                }
            }
        }

        Item {
            id: viewPane
            anchors.fill: parent
            transform: Translate {
                x: card.viewSlideOffset
            }

            // "Pinned" / "All apps" / "Recommended" header of the view.
            SectionHeader {
            id: topHeader
            y: card.headerY
            width: parent.width
            visible: !card.searching
            pal: card.pal
            metrics: card.metrics
            title: card.view === "category" && card.chipIndex < card.chips.length ? card.chips[card.chipIndex].label
                 : card.view === "history" ? i18nc("@title apps by last use", "Recently used")
                 : card.view === "places" ? i18nc("@title the file manager's places and drives", "Places")
                 : card.view === "apps" ? i18nc("@title", "All apps")
                 : card.view === "recent" ? i18nc("@title", "Recommended")
                 : i18nc("@title", "Pinned")
            buttonText: card.view === "home" ? i18nc("@action:button", "All apps")
                      : ["category", "history", "places"].indexOf(card.view) >= 0 ? "" : i18nc("@action:button", "Back")
            buttonBack: card.view !== "home"
            onButtonClicked: {
                if (card.view === "home") {
                    card.view = "apps";
                    mainGrid.currentIndex = -1;
                    mainGrid.positionViewAtBeginning();
                } else {
                    card.goHome();
                }
            }
            onNavTab: card.primaryGrid().focusFirst()
            onNavBacktab: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
            onNavDown: card.primaryGrid().focusFirst()
            onNavUp: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
        }

        // Home: pinned apps (6 columns, up to 3 rows).
        AppGrid {
            id: pinnedGrid
            reorderable: true
            y: card.gridY
            columns: card.columns
            width: parent.width + gap
            height: card.pinnedRows * cellHeight
            visible: !card.searching && card.view === "home"
            interactive: count > card.pinnedRows * columns
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            designLabels: card.launcher ? card.launcher.designLabels : false
            model: card.launcher ? card.launcher.favoritesModel : null
            onExitTop: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
            onExitBottom: {
                if (docGrid.visible && docGrid.count > 0) {
                    docGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: {
                if (recHeader.visible) {
                    recHeader.button.forceActiveFocus(Qt.TabFocusReason);
                } else {
                    card.focusFooter();
                }
            }
            Keys.onBacktabPressed: topHeader.button.forceActiveFocus(Qt.BacktabFocusReason)

            FusionText {
                anchors.centerIn: parent
                width: parent.width - 40
                visible: parent.count === 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: i18nc("@info", "Pin apps here with right-click → Pin to Launcher")
                color: card.pal.muted
                metrics: card.metrics
                px: 13
            }
        }

        SectionHeader {
            id: recHeader
            y: pinnedGrid.y + pinnedGrid.height - pinnedGrid.gap + card.sectionGap
            width: parent.width
            visible: !card.searching && card.view === "home" && card.recommendedFits
            pal: card.pal
            metrics: card.metrics
            title: i18nc("@title", "Recommended")
            buttonText: i18nc("@action:button", "More")
            onButtonClicked: {
                card.view = "recent";
                recentGrid.currentIndex = -1;
                recentGrid.positionViewAtBeginning();
            }
            onNavTab: {
                if (docGrid.count > 0) {
                    docGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            onNavDown: navTab()
            onNavBacktab: pinnedGrid.focusFirst()
            onNavUp: pinnedGrid.focusFirst()
        }

        // Home: four most recent files.
        DocGrid {
            id: docGrid
            y: recHeader.y + card.headerHeight + card.sectionGap
            width: parent.width + gap
            height: 2 * cellHeight
            visible: recHeader.visible
            interactive: false
            limit: 4
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: card.launcher ? card.launcher.recentDocsModel : null
            onExitTop: {
                pinnedGrid.keyboardNavigation = true;
                pinnedGrid.currentIndex = Math.max(0, pinnedGrid.count - 1);
                pinnedGrid.forceActiveFocus(Qt.BacktabFocusReason);
            }
            onExitBottom: card.focusFooter()
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: recHeader.button.forceActiveFocus(Qt.BacktabFocusReason)

            FusionText {
                anchors.fill: parent
                anchors.rightMargin: parent.gap
                visible: parent.count === 0
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: i18nc("@info", "Files you open will show up here")
                color: card.pal.muted
                metrics: card.metrics
                px: 13
            }
        }

        // "Recent": one row of the apps used last, then the most used ones (Kicker's "Recent
        // Applications" and "Often Used"). Both lists come from the activity history; the first
        // row shows as many apps as there are columns.
        AppGrid {
            id: recentAppsGrid
            y: card.gridY
            columns: card.columns
            width: parent.width + gap
            height: cellHeight
            visible: !card.searching && card.view === "history"
            interactive: false
            limit: columns
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: visible && card.launcher ? card.launcher.recentAppsModel : null
            onExitTop: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
            onExitBottom: {
                if (frequentGrid.visible) {
                    frequentGrid.keyboardNavigation = true;
                    frequentGrid.currentIndex = Math.min(Math.max(0, currentIndex), frequentGrid.count - 1);
                    frequentGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: {
                if (frequentGrid.visible) {
                    frequentGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            Keys.onBacktabPressed: chipRow.forceActiveFocus(Qt.BacktabFocusReason)

            FusionText {
                anchors.centerIn: parent
                width: parent.width - 40
                visible: parent.count === 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: i18nc("@info", "Apps you open will show up here")
                color: card.pal.muted
                metrics: card.metrics
                px: 13
            }
        }

        SectionHeader {
            id: frequentHeader
            y: recentAppsGrid.y + recentAppsGrid.height - recentAppsGrid.gap + card.sectionGap
            width: parent.width
            visible: frequentGrid.visible
            pal: card.pal
            metrics: card.metrics
            title: i18nc("@title apps by how often they are used", "Often used")
        }

        AppGrid {
            id: frequentGrid
            y: frequentHeader.y + card.headerHeight + card.sectionGap
            columns: card.columns
            width: parent.width + gap
            height: Math.max(0, parent.height - y)
            visible: !card.searching && card.view === "history" && count > 0
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: card.view === "history" && card.launcher ? card.launcher.frequentAppsModel : null
            onExitTop: {
                if (recentAppsGrid.count > 0) {
                    recentAppsGrid.keyboardNavigation = true;
                    recentAppsGrid.currentIndex = Math.min(currentIndex % columns, recentAppsGrid.navCount - 1);
                    recentAppsGrid.focusFirst();
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
            onExitBottom: card.focusFooter()
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: {
                if (recentAppsGrid.count > 0) {
                    recentAppsGrid.focusFirst();
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
        }

        // "Places": the file manager's places and removable drives (Kickoff's Computer list; a drive
        // that is not mounted is mounted and opened), up to four rows above the folders used last,
        // the whole height while there are none.
        DocGrid {
            id: placesGrid
            readonly property int rows: Math.max(1, Math.ceil(count / columns))
            y: card.gridY
            width: parent.width + gap
            height: foldersGrid.visible ? Math.min(4, rows) * cellHeight : Math.max(cellHeight, Math.min(rows * cellHeight, parent.height - y))
            visible: !card.searching && card.view === "places"
            interactive: rows * cellHeight > height + 1
            itemKind: "place"
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: visible && card.launcher ? card.launcher.placesModel : null
            onExitTop: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
            onExitBottom: {
                if (foldersGrid.visible) {
                    foldersGrid.keyboardNavigation = true;
                    foldersGrid.currentIndex = Math.min(Math.max(0, currentIndex % columns), foldersGrid.count - 1);
                    foldersGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: {
                if (foldersGrid.visible) {
                    foldersGrid.focusFirst();
                } else {
                    card.focusFooter();
                }
            }
            Keys.onBacktabPressed: chipRow.forceActiveFocus(Qt.BacktabFocusReason)
        }

        SectionHeader {
            id: foldersHeader
            y: placesGrid.y + placesGrid.height - placesGrid.gap + card.sectionGap
            width: parent.width
            visible: foldersGrid.visible
            pal: card.pal
            metrics: card.metrics
            title: i18nc("@title folders by last use", "Recent folders")
        }

        DocGrid {
            id: foldersGrid
            y: foldersHeader.y + card.headerHeight + card.sectionGap
            width: parent.width + gap
            height: Math.max(0, parent.height - y)
            visible: !card.searching && card.view === "places" && count > 0
            itemKind: "folder"
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: card.view === "places" && card.launcher ? card.launcher.recentFoldersModel : null
            onExitTop: {
                if (placesGrid.count > 0) {
                    placesGrid.keyboardNavigation = true;
                    const last = (Math.min(4, placesGrid.rows) - 1) * columns + currentIndex % columns;
                    placesGrid.currentIndex = Math.min(last, placesGrid.count - 1);
                    placesGrid.focusFirst();
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
            onExitBottom: card.focusFooter()
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: {
                if (placesGrid.count > 0) {
                    placesGrid.focusFirst();
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
        }

        // Category and "All apps" views.
        AppGrid {
            id: mainGrid
            y: card.gridY
            columns: card.columns
            width: parent.width + gap
            height: parent.height - y
            visible: !card.searching && (card.view === "category" || card.view === "apps")
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: card.view === "category" ? card.categoryModel : card.allAppsModel
            onExitTop: {
                if (card.view === "apps") {
                    topHeader.button.forceActiveFocus(Qt.BacktabFocusReason);
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
            onExitBottom: card.focusFooter()
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: {
                if (card.view === "apps") {
                    topHeader.button.forceActiveFocus(Qt.BacktabFocusReason);
                } else {
                    chipRow.forceActiveFocus(Qt.BacktabFocusReason);
                }
            }
        }

        // "More": every recent file.
        DocGrid {
            id: recentGrid
            y: card.gridY
            width: parent.width + gap
            height: parent.height - y
            visible: !card.searching && card.view === "recent"
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            model: visible && card.launcher ? card.launcher.recentDocsModel : null
            onExitTop: topHeader.button.forceActiveFocus(Qt.BacktabFocusReason)
            onExitBottom: card.focusFooter()
            onTyped: text => card.typeIntoSearch(text)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: topHeader.button.forceActiveFocus(Qt.BacktabFocusReason)
        }

        // Search results.
        ResultsList {
            id: results
            objectName: "searchResults"
            y: card.chipHeight + card.metrics.px(10)
            width: parent.width + 10
            height: Math.max(0, parent.height - y)
            visible: card.searching
            pal: card.pal
            metrics: card.metrics
            launcher: card.launcher
            commandMatches: card.commandMatches
            localizedActions: actionText.localizedMap
            model: card.launcher && card.launcher.runnerModel.count > 0 ? card.launcher.runnerModel.modelForRow(0) : null
            onCountChanged: {
                if (card.launcher && typeof card.launcher["noteResults"] === "function") {
                    card.launcher["noteResults"](count);
                }
                if (!activeFocus && commandCount === 0) {
                    currentIndex = count > 0 ? 0 : -1;
                }
                if (card.launchWhenReady && totalCount > 0) {
                    card.launchWhenReady = false;
                    launchCurrent();
                }
            }
            onCommandCountChanged: {
                if (card.launchWhenReady && totalCount > 0) {
                    card.launchWhenReady = false;
                    launchCurrent();
                }
            }
            onExitTop: card.focusSearch()
            onTyped: text => card.typeIntoSearch(text)
            onSelectScope: index => card.selectSearchScope(index)
            Keys.onTabPressed: card.focusFooter()
            Keys.onBacktabPressed: scopeChipRow.forceActiveFocus(Qt.BacktabFocusReason)
        }
        }
    }

    Footer {
        id: footer
        objectName: "launcherFooter"
        x: 1
        width: card.width - 2
        height: card.metrics.px(62)
        y: card.height - 1 - height
        pal: card.pal
        metrics: card.metrics
        launcher: card.launcher
        cornerRadius: Math.max(0, card.cornerRadius - 1)
        onExitTop: {
            if (card.searching) {
                results.forceActiveFocus(Qt.BacktabFocusReason);
            } else if (!card.lastGrid().focusFirst() && !card.primaryGrid().focusFirst()) {
                // Nothing to focus in the view (focusFromChips()): back to the chips.
                chipRow.forceActiveFocus(Qt.BacktabFocusReason);
            }
        }
        onBacktabFromFirst: exitTop()
        onTabFromLast: card.focusSearch()
    }
}
