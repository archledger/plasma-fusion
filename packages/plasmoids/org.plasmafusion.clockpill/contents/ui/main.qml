/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCMUtils
import org.kde.taskmanager as TaskManager
import org.kde.plasma.clock
import org.kde.plasma.workspace.dbus as DBus

import "../code/formats.js" as Formats

// Centre of the Plasma Fusion top bar (Main / MainLight boards): one pill, 24 px tall, radius
// 12, rgba(255,255,255,.08) (light: rgba(20,24,39,.08)), padding 0 12, gap 12, holding the
// workspace dots, the workspace layout control (LayoutControl.qml, no board), the date (Manrope
// 13 px 700) and the time (Space Grotesk 13 px 600).
// A click on the date or time opens a calendar pop-up that floats below the bar like the
// quick-settings pop-up. Scrolling over the pill switches workspaces.
//
// The widget has no fullRepresentation: the pill is shown directly in the panel and the
// calendar is an own AppletPopup (gap below the bar, all corners rounded).
PlasmoidItem {
    id: root

    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property bool inPanel: [PlasmaCore.Types.TopEdge, PlasmaCore.Types.RightEdge,
        PlasmaCore.Types.BottomEdge, PlasmaCore.Types.LeftEdge].indexOf(Plasmoid.location) !== -1

    readonly property bool dark: {
        const c = Kirigami.Theme.backgroundColor;
        return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) < 0.5;
    }
    readonly property color textColor: Kirigami.Theme.textColor
    readonly property color ink: dark ? "#ffffff" : Kirigami.Theme.textColor
    readonly property color focusColor: accent.focusRing
    function tint(alpha: real): color {
        return Qt.rgba(ink.r, ink.g, ink.b, alpha);
    }

    property bool popupOpen: false
    property bool openOnPress: false

    FusionTablet {
        id: tabletState
    }
    Motion {
        id: motion
    }
    // The user's accent (decision 3): the open pill and the focus ring.
    FusionAccent {
        id: accent
    }
    // Text scale and pixel grid of the panel window (docs/parts/shell-topbar.md, "Text scale").
    FusionMetrics {
        id: m
        area: Plasmoid.containment ? Plasmoid.containment.availableScreenRect : Qt.rect(0, 0, 1440, 900)
        tablet: tabletState.tablet
    }
    // The top bar's width budget (ADAPTIVE 5.1, WidthBudget.qml): step 4 the short date, step 5
    // the time only, step 7 no workspace dots. Tablet posture never shows the dots (TABLET 4.3).
    property int budgetLevel: 0
    readonly property int compactLevel: budgetLevel >= 5 ? 2 : budgetLevel >= 4 ? 1 : 0
    readonly property bool hideDots: budgetLevel >= 7 || tabletState.tablet
    readonly property real pillWidth: pill.width - layoutControl.width + layoutControl.targetWidth
    readonly property Item pillItem: pill
    // Board padding and gap of the pill (12; 16 in tablet posture), scaled with the text.
    readonly property real pillPadding: m.px(tabletState.tablet ? 16 : 12)
    // Date and time: 13 px (700 and 600); 14 px 800 in tablet posture (TABLET 4.3).
    readonly property real textPx: tabletState.tablet ? 14 : 13

    // The width the pill gives up at a budget step, against step 0 (WidthBudget.qml).
    readonly property string fullDateText: Qt.locale().toString(clock.dateTime, root.dateFormat)
    readonly property string shortDateText: Qt.locale().toString(clock.dateTime,
        Formats.numericDateFormat(Qt.locale().dateFormat(Locale.ShortFormat)))
    TextMetrics {
        id: fullDateMetrics
        font: dateLabel.font
        text: root.fullDateText
    }
    TextMetrics {
        id: shortDateMetrics
        font: dateLabel.font
        text: root.shortDateText
    }
    // The dots' width, last seen while they were shown (hidden, they measure 0).
    property real dotsSeen: 0
    function budgetSaving(level: int): real {
        if (vertical) {
            return 0;
        }
        let saving = 0;
        if (Plasmoid.configuration.showDate) {
            // Not "short": Qt 6.10's QML parser still reserves it (the pill failed to load on Debian testing).
            const fullWidth = Math.ceil(fullDateMetrics.advanceWidth), shortWidth = Math.ceil(shortDateMetrics.advanceWidth);
            saving += level >= 5 ? fullWidth + pillPadding : level >= 4 ? fullWidth - shortWidth : 0;
        }
        if (level >= 7 && !tabletState.tablet && Plasmoid.configuration.showWorkspaces && desktopCount > 1) {
            saving += dotsSeen + pillPadding - 2 * dots.cellPadding;
        }
        return saving + layoutSaving(level);
    }

    // ---- Formats
    readonly property string timeFormat: Formats.timeFormat(Qt.locale().timeFormat(Locale.ShortFormat),
                                                            Plasmoid.configuration.use24hFormat,
                                                            Qt.locale().name,
                                                            Plasmoid.configuration.showSeconds)
    readonly property string dateFormat: Plasmoid.configuration.dateFormat === "custom"
        && Plasmoid.configuration.customDateFormat !== ""
        ? Plasmoid.configuration.customDateFormat
        : Formats.shortDateFormat(Qt.locale(), Qt.locale().dateFormat(Locale.LongFormat))

    // ---- Workspaces (current one per screen when workspaces are per output)
    property var currentDesktop: ""
    readonly property int desktopCount: desktopInfo.numberOfDesktops
    readonly property int currentIndex: desktopInfo.desktopIds.indexOf(currentDesktop)
    readonly property bool showDots: Plasmoid.configuration.showWorkspaces && desktopCount > 1 && !hideDots

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    Plasmoid.constraintHints: Plasmoid.CanFillArea
    Plasmoid.status: popupOpen || layoutMenuShown ? PlasmaCore.Types.RequiresAttentionStatus : PlasmaCore.Types.ActiveStatus
    activationTogglesExpanded: false
    hideOnWindowDeactivate: true
    toolTipMainText: ""
    toolTipSubText: ""

    // Centring: two expanding spacers put this widget near the middle of the bar, but they
    // work from the neighbours' size hints, and the stock global menu is wider than its hint
    // (the pill moved 8 px right whenever an application menu was shown). So the widget asks
    // for `centerSlack` px on both sides of the pill and places the pill itself on the middle
    // of the panel inside that room.
    readonly property bool centerInPanel: Plasmoid.configuration.centerInPanel
        && Plasmoid.formFactor === PlasmaCore.Types.Horizontal
    readonly property int centerSlack: centerInPanel ? 48 : 0

    Layout.minimumWidth: vertical ? -1 : pill.width
    Layout.preferredWidth: vertical ? -1 : pill.width + 2 * centerSlack
    Layout.maximumWidth: vertical ? Infinity : pill.width + 2 * centerSlack
    Layout.minimumHeight: vertical ? pill.height : -1
    Layout.preferredHeight: vertical ? pill.height : -1
    Layout.maximumHeight: vertical ? pill.height : Infinity

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18nc("@action:inmenu", "Adjust Date and Time…")
            icon.name: "preferences-system-time"
            onTriggered: KCMUtils.KCMLauncher.openSystemSettings("kcm_clock")
        },
        PlasmaCore.Action {
            text: i18nc("@action:inmenu", "Configure Virtual Desktops…")
            icon.name: "preferences-desktop-virtual"
            onTriggered: KCMUtils.KCMLauncher.openSystemSettings("kcm_kwin_virtualdesktops")
        }
    ]

    // The quick settings widget in the same bar opens its Notification Centre (TABLET2 S1); false
    // when it is not there or keeps notifications with the quick settings.
    function openNotificationCentre(): bool {
        const layout = root.layoutCell ? root.layoutCell.parent : null;
        if (!layout) {
            return false;
        }
        for (const child of layout.children) {
            // qmllint disable missing-property
            const applet = child.applet;
            if (applet?.plasmoid?.pluginName === "org.plasmafusion.quicksettings" && typeof applet.openNotificationCentre === "function") {
                return applet.openNotificationCentre();
            }
            // qmllint enable missing-property
        }
        return false;
    }

    // The item the panel's layout positions (the applet container), watched for moves.
    property Item layoutCell: null
    function findLayoutCell(): Item {
        let candidate = root;
        while (candidate.parent) {
            if (candidate.parent instanceof GridLayout) {
                return candidate;
            }
            candidate = candidate.parent;
        }
        return null;
    }

    // Puts the pill on the middle of the panel window (the screen's middle for a full-width
    // bar), clamped to this widget's own area. Assigns pill.x only, which never feeds back
    // into any size hint.
    function placePill() {
        let x = (width - pill.width) / 2;
        if (centerInPanel && root.Window.window) {
            const origin = root.mapToItem(null, 0, 0);
            x = root.Window.window.width / 2 - origin.x - pill.width / 2;
        }
        pill.x = Math.round(Math.max(0, Math.min(width - pill.width, x)));
        if (layoutMenuShown) {
            placeLayoutMenuAnchor();
        }
    }

    onWidthChanged: placePill()
    onCenterInPanelChanged: placePill()
    Connections {
        target: root.layoutCell
        function onXChanged() {
            root.placePill();
        }
    }
    Connections {
        target: root.Window.window
        function onWidthChanged() {
            root.placePill();
        }
    }

    // The calendar is not built at login (BACKLOG S2): it starts building in the background as
    // soon as the pointer enters the pill or anything presses it, so it is ready by the click;
    // the time from the first open request to its first frame is logged once.
    property bool calendarWanted: false
    property real openStarted: 0
    function prepareCalendar(): void {
        calendarWanted = true;
    }
    function setPopupOpen(open: bool) {
        if (open && openStarted === 0) {
            openStarted = Date.now();
        }
        calendarWanted = calendarWanted || open;
        popupOpen = open;
    }
    property bool calendarShown: false

    function refreshDesktop() {
        const screen = Plasmoid.containment ? Plasmoid.containment.screenGeometry : null;
        currentDesktop = screen && screen.width > 0
            ? desktopInfo.currentDesktopByScreenGeometry(screen)
            : desktopInfo.currentDesktop;
    }

    function switchToDesktop(index: int) {
        if (index < 0 || index >= desktopCount || index === currentIndex) {
            return;
        }
        // KWin numbers workspaces from 1 in their order, the order of desktopIds.
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/KWin",
            "iface": "org.kde.KWin",
            "member": "setCurrentDesktop",
            "arguments": [new DBus.int32(index + 1)]
        }, () => {}, () => {});
    }

    function stepDesktop(step: int) {
        if (desktopCount < 2) {
            return;
        }
        let target = currentIndex + step;
        if (target < 0 || target >= desktopCount) {
            if (!desktopInfo.navigationWrappingAround) {
                return;
            }
            target = (target + desktopCount) % desktopCount;
        }
        switchToDesktop(target);
    }

    function showOverview() {
        DBus.SessionBus.asyncCall({
            "service": "org.kde.kglobalaccel",
            "path": "/component/kwin",
            "iface": "org.kde.kglobalaccel.Component",
            "member": "invokeShortcut",
            "arguments": ["Overview"]
        }, () => {}, () => {});
    }

    TaskManager.VirtualDesktopInfo {
        id: desktopInfo
        onCurrentDesktopChanged: root.refreshDesktop()
        onCurrentDesktopForScreenChanged: root.refreshDesktop()
        onDesktopIdsChanged: root.refreshDesktop()
    }

    Connections {
        target: Plasmoid.containment
        function onScreenGeometryChanged() {
            root.refreshDesktop();
        }
    }

    Component.onCompleted: {
        refreshDesktop();
        attachTimer.start();
    }
    onParentChanged: attachTimer.restart()

    // The shell puts the widget into its panel cell after creating it; look for the cell once
    // the item is in place (and again a few times while it is not).
    Timer {
        id: attachTimer
        property int attempts: 0
        interval: 250
        onTriggered: {
            root.layoutCell = root.findLayoutCell();
            root.placePill();
            if (!root.layoutCell && ++attempts < 20) {
                restart();
            }
        }
    }

    Clock {
        id: clock
        // No time zone: follows the system time zone.
        trackSeconds: Plasmoid.configuration.showSeconds
    }

    // BEGIN layout state
    // The bar's workspace layout state (LayoutState.qml; docs/parts/shell-topbar.md, "Workspace
    // layout state"), which the pill's layout control shows. It asks for this bar's output while the
    // control may show - the user's setting on, and the bar's own layout one that shows it, a
    // horizontal panel outside tablet posture (the specification's scope; a clock on the desktop is
    // not the top bar) - and otherwise stays idle: no request and no wake. Desktop scripting reads
    // the saved configuration, not this property map, so each request is saved before the component
    // wakes the provider.
    readonly property bool layoutAllowed: inPanel && !vertical && !tabletState.tablet
    readonly property bool layoutWanted: Plasmoid.configuration.showLayoutControl && layoutAllowed
    LayoutState {
        id: layoutState
        outputName: root.layoutWanted ? Screen.name : ""
        response: Plasmoid.configuration.layoutResponse
        // A bar with no output name to ask for asks nothing either, and its saved request is
        // withdrawn as below.
        onOutputNameChanged: Qt.callLater(root.withdrawLayoutRequest)
        onRequested: text => {
            Plasmoid.configuration.layoutRequest = text;
            Plasmoid.configuration.writeConfig();
        }
        // Said once for each request with no answer taken by its deadline: no placement script,
        // stock KWin, a Kiosk policy that refuses the shell's scripting, or an answer whose check
        // failed. A late answer still counts.
        onOutcomeChanged: {
            if (layoutState.outcome === "unconfirmed") {
                console.info("clockpill: no layout answer was taken in time; the mode is unknown until one is");
            }
        }
    }
    // The layout menu's pop-up shows while the action is open and the control shows (S11): a
    // hidden control cannot be pressed, so the menu goes with it.
    readonly property bool layoutMenuShown: layoutState.actionOpen && layoutControl.visible
    // The control hid: the menu goes at once, with no sync, as nothing can press a hidden control.
    Connections {
        target: layoutControl
        function onVisibleChanged(): void {
            if (!layoutControl.visible) {
                layoutState.close(false);
            }
        }
    }
    // The pop-up hid itself: the action ends at once, so that a set's refusal arriving within the
    // sync sees the close first (T25), and the sync keeps the press-then-click toggle from opening
    // the menu again on the click after the press that closed it.
    function layoutMenuHidden(): void {
        layoutState.close(false);
        layoutMenuSync.restart();
    }
    Timer {
        id: layoutMenuSync
        interval: 150
    }
    // The control's menuOpen: the action open, or closed a moment ago.
    readonly property bool layoutMenuRecent: layoutState.actionOpen || layoutMenuSync.running
    // The way the menu was opened, for its focus reason.
    property string layoutMenuBy: "pointer"
    function openLayoutMenu(by: string): void {
        layoutMenuBy = by;
        if (layoutMenuStarted === 0) {
            layoutMenuStarted = Date.now();
        }
        layoutState.open();
    }
    // The time from the first open request to its first frame, logged once (D20), as the
    // calendar's.
    property real layoutMenuStarted: 0
    property bool layoutMenuShownOnce: false
    // The one announcer (D10): the control's notice, and the reason announced once, worded for the
    // menu while it is open and for the pill otherwise.
    Connections {
        target: layoutState
        function onActionOutcome(reason, mode): void {
            layoutControl.notify(reason, mode);
            if (reason !== "") {
                root.announceLayout(layoutControl.outcomeText(reason, mode, root.layoutMenuShown));
            }
        }
    }
    // While the control may not show, or the bar has no output name to ask for, its saved request
    // is withdrawn - at start, when the user hides it, when the bar's layout does or when the
    // output name is outside the protocol's bounds - and the provider woken. An empty field is
    // no request, so the provider forgets the widget at that read, and no frame or save keeps
    // following a bar that shows nothing. On a change the withdrawal waits for whatever made it:
    // the settings dialog's Apply writes the setting first and then the page's copy of the request,
    // and saves.
    Connections {
        target: Plasmoid.configuration
        function onShowLayoutControlChanged(): void {
            Qt.callLater(root.withdrawLayoutRequest);
        }
        Component.onCompleted: root.withdrawLayoutRequest()
    }
    onLayoutAllowedChanged: Qt.callLater(root.withdrawLayoutRequest)
    function withdrawLayoutRequest(): void {
        if (!layoutState.hasEligibleOutput() && Plasmoid.configuration.layoutRequest !== "") {
            Plasmoid.configuration.layoutRequest = "";
            Plasmoid.configuration.writeConfig();
            layoutState.wake();
        }
    }
    // The control's place in the width budget (WidthBudget.qml): its label goes at step 4, with the
    // short date, and the control at step 7, with the workspace dots, giving up its width and one
    // pill padding. A control that shows no mode takes no room. At step 7 the state keeps asking:
    // the budget counts the control's room only while it shows a mode, so idling the state there
    // would free that room, let the budget step back and show the control again, in a loop. A bar
    // that narrow keeps receiving frames.
    readonly property int layoutLevel: budgetLevel >= 7 ? 2 : budgetLevel >= 4 ? 1 : 0
    function layoutSaving(level: int): real {
        if (!layoutControl.available) {
            return 0;
        }
        return level >= 7 ? layoutControl.fullWidth + pillPadding
             : level >= 4 ? layoutControl.fullWidth - layoutControl.compactWidth : 0;
    }
    // The testing hook "dump-layout:TAG" (runDebugAction) logs the layout state and the action's
    // public fields. The action's read state is internal to LayoutState, so it is not here.
    function dumpLayout(tag: string): void {
        console.info("clockpill: layout dump " + tag + " " + JSON.stringify({
            output: layoutState.outputName, outcome: layoutState.outcome, mode: layoutState.mode,
            epoch: layoutState.epoch, revision: layoutState.revision, refusal: layoutState.refusal,
            state: layoutState.actionState, choice: layoutState.actionChoice,
            pending: layoutState.actionPending, reason: layoutState.actionReason,
            available: layoutState.actionsAvailable
        }));
    }
    // The testing hook "dump-layout-menu:TAG" logs the menu's rows' positions in the scene.
    function dumpLayoutMenu(tag: string): void {
        const menu = layoutMenuLoader.item;
        const rows = menu ? menu.rowItems : [];
        console.info("clockpill: layout menu dump " + tag + " " + JSON.stringify({
            shown: root.layoutMenuShown,
            status: menu ? menu.status : "",
            statusAbove: menu ? menu.statusAbove : false,
            rows: rows.map(row => {
                const at = row.mapToItem(null, 0, 0);
                return { mode: row.mode, x: Math.round(at.x), y: Math.round(at.y),
                         width: Math.round(row.width), height: Math.round(row.height),
                         enabled: row.enabled, focused: row.activeFocus };
            })
        }));
    }
    // END layout state

    // The one announcer (D10): the menu while it is open, the pill otherwise, as the pill is
    // always shown and the control is hidden whenever the mode is unknown.
    function announceLayout(text: string): void {
        if (text === "") {
            return;
        }
        if (root.layoutMenuShown && layoutMenuLoader.item) {
            layoutMenuLoader.item.Accessible.announce(text);
        } else {
            pill.Accessible.announce(text);
        }
    }

    // Testing hooks (config key debugAction, cleared after use): "dump-bar:TAG", "menu-refresh"
    // (rebuild the global menu's cached full view now), "dump-calendar:TAG", "dump-layout:TAG",
    // "dump-pill:TAG".
    readonly property string debugAction: Plasmoid.configuration.debugAction
    onDebugActionChanged: Qt.callLater(runDebugAction)
    function runDebugAction(): void {
        const action = Plasmoid.configuration.debugAction;
        if (!action) {
            return;
        }
        Plasmoid.configuration.debugAction = "";
        const parts = action.split(":");
        if (parts[0] === "dump-bar" && widthBudget.item) {
            (widthBudget.item as WidthBudget).dump(parts.slice(1).join(":"));
        } else if (parts[0] === "menu-refresh" && widthBudget.item) {
            console.info("clockpill: debug: full view rebuilt " + (widthBudget.item as WidthBudget).refreshFullView());
        } else if (parts[0] === "dump-layout") {
            root.dumpLayout(parts.slice(1).join(":"));
        } else if (parts[0] === "dump-layout-menu") {
            root.dumpLayoutMenu(parts.slice(1).join(":"));
        } else if (parts[0] === "dump-pill") {
            root.dumpPill(parts.slice(1).join(":"));
        } else if (parts[0] === "dump-calendar") {
            const view = calendarLoader.item as CalendarView;
            if (view) {
                const targets = [];
                root.calendarTargets(view, targets);
                console.info("clockpill: calendar dump " + parts.slice(1).join(":") + " " + JSON.stringify({
                    selected: Qt.formatDate(view.selectedDate, "yyyy-MM-dd"), events: view.events.length,
                    configured: view.backend ? view.backend.configured : false,
                    error: view.backend ? view.backend.error : "", time: root.timeText,
                    zones: Plasmoid.configuration.selectedTimeZones, targets: targets
                }));
            }
        }
    }
    // Where the pill's parts sit in it, and the layout control's measures.
    function dumpPill(tag: string): void {
        const at = item => item.visible ? Math.round(item.mapToItem(pill, 0, 0).x) + "+" + Math.round(item.width) : "hidden";
        console.info("clockpill: pill dump " + tag + " " + JSON.stringify({
            step: budgetLevel, pill: Math.round(pill.width), dots: at(dots), control: at(layoutControl),
            date: at(dateTip), level: layoutControl.level, mode: layoutControl.mode, calendar: popupOpen,
            textScale: m.ts, glyph: layoutControl.glyphSize, gap: layoutControl.gap,
            labelPx: layoutControl.metrics.font(layoutControl.px), labelWidth: layoutControl.labelWidth
        }));
    }
    function calendarTargets(item: Item, targets: var): void {
        if (!item || !item.visible || item.opacity === 0) {
            return;
        }
        if (typeof item.clicked === "function" && item.enabled && item.width > 0 && item.height > 0) {
            const point = item.mapToItem(null, item.width / 2, item.height / 2);
            if (point.y >= 0 && point.y <= popup.height) {
                targets.push({ name: item.Accessible.name, x: Math.round(popup.x + point.x),
                               y: Math.round(popup.y + point.y), width: item.width, height: item.height });
            }
        }
        for (const child of item.children) {
            calendarTargets(child, targets);
        }
    }

    // The top bar's width budget (horizontal panels only).
    Loader {
        id: widthBudget
        active: root.inPanel && !root.vertical
        sourceComponent: WidthBudget {
            clock: root
            metrics: m
            tablet: tabletState.tablet
            cell: root.layoutCell
            active: Plasmoid.configuration.widthBudget
            menuPolicy: Plasmoid.configuration.menuPolicy === "overlap" ? "overlap" : "centre"
            menuSearch: Plasmoid.configuration.menuSearch
            menuCompacted: Plasmoid.configuration.menuCompacted
            onMenuCompactedWritten: compacted => Plasmoid.configuration.menuCompacted = compacted
        }
    }

    // The time never changes the pill's width (BACKLOG M8): its box is as wide as the widest of
    // this time, 10:58 and 22:58 in the same format (two-digit hours, AM and PM), with every digit
    // the widest one.
    readonly property string timeText: Qt.locale().toString(clock.dateTime, root.timeFormat).replace(/\u202f/g, "\u2009")
    FontMetrics {
        id: timeMetrics
        font: timeLabel.font
    }
    readonly property real timeBoxWidth: {
        let widest = "0";
        for (const d of "0123456789") {
            if (timeMetrics.advanceWidth(d) > timeMetrics.advanceWidth(widest)) {
                widest = d;
            }
        }
        const format = t => Qt.locale().toString(t, root.timeFormat).replace(/\u202f/g, "\u2009");
        let width = 0;
        for (const sample of [timeText, format(new Date(2000, 0, 1, 10, 58)), format(new Date(2000, 0, 1, 22, 58))]) {
            width = Math.max(width, timeMetrics.advanceWidth(sample.replace(/[0-9]/g, widest)));
        }
        return Math.ceil(width);
    }

    Connections {
        target: Plasmoid
        function onActivated() {
            root.setPopupOpen(!root.popupOpen);
        }
    }

    // After the pop-up closed itself (focus moved elsewhere), follow its state a little later,
    // so that a click on the date that caused the close does not reopen it.
    Timer {
        id: closeSync
        interval: 150
        onTriggered: {
            if (!popup.visible) {
                root.popupOpen = false;
            }
        }
    }

    // ---- The pill
    Item {
        id: pill

        anchors.verticalCenter: parent.verticalCenter
        width: row.implicitWidth
        // 24 px on the board (32 in tablet posture, TABLET T5), scaled with the text, never taller
        // than the panel row.
        readonly property real boardHeight: m.px(tabletState.tablet ? 32 : 24)
        height: root.vertical ? boardHeight : Math.min(boardHeight, Math.max(1, root.height))
        onWidthChanged: root.placePill()

        // Wheel over any part of the pill switches workspaces (one step per notch), except a page
        // scroll that is still turning as the pointer passes over the pill (FusionWheelGuard).
        FusionWheelGuard {
            id: wheelGuard
        }
        WheelHandler {
            id: wheel
            property real accumulated: 0
            enabled: Plasmoid.configuration.wheelSwitchesWorkspaces && root.desktopCount > 1
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                if (!wheelGuard.accept(Date.now())) {
                    accumulated = 0;
                    return;
                }
                const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : -event.angleDelta.x;
                if (delta * accumulated < 0) {
                    accumulated = 0;
                }
                accumulated += delta;
                while (accumulated >= 120) {
                    accumulated -= 120;
                    root.stepDesktop(-1);
                }
                while (accumulated <= -120) {
                    accumulated += 120;
                    root.stepDesktop(1);
                }
            }
        }

        Rectangle {
            id: background
            anchors.fill: parent
            radius: height / 2
            antialiasing: true
            color: root.popupOpen ? accent.soft(0.35)
                 : root.tint(dateArea.pressed ? 0.16 : dateArea.containsMouse ? 0.12 : 0.08)
            border.width: root.popupOpen ? m.hairline : 0
            border.color: Qt.rgba(accent.focusRing.r, accent.focusRing.g, accent.focusRing.b, 0.5)
            Behavior on color {
                enabled: motion.animate
                ColorAnimation { duration: motion.hover }
            }

            FusionSpecularRim {
                objectName: "clockPillRim"
                anchors.fill: parent
                radius: parent.radius
                inset: parent.border.width
                color: root.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.85)
                visible: !dateArea.pressed
            }
        }

        Row {
            id: row
            anchors.verticalCenter: parent.verticalCenter
            LayoutMirroring.enabled: Application.layoutDirection === Qt.RightToLeft
            LayoutMirroring.childrenInherit: true

            // Padding 12; the dot cells carry 2 px of it themselves.
            Item {
                width: root.showDots ? root.pillPadding - dots.cellPadding : 0
                height: m.hairline
            }

            WorkspaceDots {
                id: dots
                visible: root.showDots
                touch: m.touch
                motion: motion
                width: visible ? implicitWidth : 0
                onImplicitWidthChanged: if (visible && implicitWidth > 0) root.dotsSeen = implicitWidth
                anchors.verticalCenter: parent.verticalCenter
                cellHeight: pill.height
                count: root.desktopCount
                currentIndex: root.currentIndex
                names: desktopInfo.desktopNames
                activeColor: root.textColor
                inkColor: root.ink
                focusColor: root.focusColor
                location: Plasmoid.location
                onSwitchRequested: index => root.switchToDesktop(index)
                onOverviewRequested: root.showOverview()
            }

            // The workspace layout control (LayoutControl.qml): after the dots, or first with one
            // workspace (the specification's item 1), one pill padding from its neighbours; the dot
            // cells carry 2 px of it.
            Item {
                width: layoutControl.visible ? root.pillPadding - (root.showDots ? dots.cellPadding : 0) : 0
                height: m.hairline
            }

            LayoutControl {
                id: layoutControl
                anchors.verticalCenter: parent.verticalCenter
                mode: layoutState.mode
                level: root.layoutLevel
                desktopLayouts: layoutState.desktopLayouts
                transientTiled: layoutState.transientTiled
                metrics: m
                motion: motion
                color: root.textColor
                location: Plasmoid.location
                cellHeight: pill.height
                // The gate (D19): interactive only while the layout actions are available, so a
                // provider that refuses them leaves P4's read-only control.
                interactive: layoutState.actionsAvailable
                menuOpen: root.layoutMenuRecent
                pending: layoutState.actionPending && !layoutState.actionOpen
                accent: accent
                onWidthChanged: if (root.layoutMenuShown) root.placeLayoutMenuAnchor()
                onXChanged: if (root.layoutMenuShown) root.placeLayoutMenuAnchor()
                onMenuRequested: by => root.openLayoutMenu(by)
                onMenuDismissed: layoutState.close(true)
            }

            // Date and time: one button that opens the calendar. It reaches the pill's edge so
            // the whole right part is clickable. The tooltip area is the outer item: a
            // hover-enabled item on top of a MouseArea would take the hover from it.
            PlasmaCore.ToolTipArea {
                id: dateTip

                readonly property real leading: root.showDots && !layoutControl.visible
                    ? root.pillPadding - dots.cellPadding : root.pillPadding

                anchors.verticalCenter: parent.verticalCenter
                width: leading + timeRow.implicitWidth + root.pillPadding
                height: pill.height
                active: !root.popupOpen
                location: Plasmoid.location
                mainText: Qt.formatDate(clock.dateTime, Qt.locale(), Locale.LongFormat)
                subText: clock.isSystemTimeZone ? "" : clock.timeZoneName

                MouseArea {
                    id: dateArea
                    // The whole bar's height is the hit area (the drawn pill stays 24 or 32).
                    anchors.fill: parent
                    anchors.topMargin: root.vertical ? 0 : -Math.max(0, (root.height - pill.height) / 2)
                    anchors.bottomMargin: anchors.topMargin
                    hoverEnabled: true
                    activeFocusOnTab: true
                    acceptedButtons: Qt.LeftButton

                    Accessible.role: Accessible.ButtonDropDown
                    Accessible.name: dateLabel.visible ? dateLabel.text + ", " + timeLabel.text : timeLabel.text
                    Accessible.description: i18nc("@info:whatsthis", "Show the calendar")
                    Accessible.onPressAction: root.setPopupOpen(!root.popupOpen)

                    onContainsMouseChanged: if (containsMouse) root.prepareCalendar()
                    onPressed: {
                        root.prepareCalendar();
                        root.openOnPress = !root.popupOpen;
                    }
                    onClicked: root.setPopupOpen(root.openOnPress)
                    Keys.onPressed: event => {
                        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_Select].indexOf(event.key) !== -1) {
                            root.setPopupOpen(!root.popupOpen);
                            event.accepted = true;
                        }
                    }

                    Row {
                        id: timeRow
                        x: dateTip.leading
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: root.pillPadding

                        FusionText {
                            id: dateLabel
                            anchors.verticalCenter: parent.verticalCenter
                            visible: Plasmoid.configuration.showDate && root.compactLevel < 2
                            metrics: m
                            px: root.textPx
                            weight: tabletState.tablet ? 800 : 700
                            color: root.textColor
                            text: root.compactLevel >= 1 ? root.shortDateText : root.fullDateText
                            font.features: { "tnum": 1 }
                        }

                        FusionText {
                            id: timeLabel
                            anchors.verticalCenter: parent.verticalCenter
                            width: root.timeBoxWidth
                            horizontalAlignment: Text.AlignHCenter
                            font.features: { "tnum": 1 }
                            metrics: m
                            display: true
                            px: root.textPx
                            weight: tabletState.tablet ? 800 : 600
                            color: root.textColor
                            // CLDR puts a narrow no-break space before AM/PM ("2:49 PM"); Space
                            // Grotesk has no glyph for it, and a fallback font for one character
                            // would change the line's height. Its thin space looks the same.
                            text: root.timeText
                        }
                    }
                }
            }
        }

        // Touch: a pull-down of 24 px opens the calendar (TABLET 4.1 and 4.7). A layer above the
        // pill's mouse areas, so it sees the touch first; it holds only a passive grab until the
        // finger has moved 24 px, so taps still reach the pill.
        Item {
            anchors.fill: parent
            anchors.topMargin: root.vertical ? 0 : -Math.max(0, (root.height - pill.height) / 2)
            anchors.bottomMargin: anchors.topMargin
            z: 10
            DragHandler {
                acceptedDevices: PointerDevice.TouchScreen
                target: null
                xAxis.enabled: false
                dragThreshold: 24
                onActiveChanged: {
                    // (translation is still 0 when `active` turns true: use the press position)
                    const dy = centroid.position.y - centroid.pressPosition.y;
                    if (active) {
                        console.info("clockpill: pull-down gesture, dy " + Math.round(dy));
                        root.prepareCalendar();
                    }
                    if (active && dy > 0 && !root.popupOpen) {
                        // Tablet posture: the Notification Centre (TABLET2 S1, the quick settings
                        // widget in the same bar decides); else the calendar. A tap still opens it.
                        if (tabletState.tablet && root.openNotificationCentre()) {
                            console.info("clockpill: pull-down opens the notification centre");
                            return;
                        }
                        console.info("clockpill: pull-down opens the calendar");
                        root.setPopupOpen(true);
                    }
                }
            }
        }

        // Keyboard focus on the date and time: ring around the whole pill.
        Rectangle {
            visible: dateArea.activeFocus
            anchors.fill: parent
            anchors.margins: -4
            radius: height / 2
            color: "transparent"
            border.width: 2
            border.color: root.focusColor
        }
    }

    // ---- Calendar pop-up
    PlasmaCore.AppletPopup {
        id: popup

        visualParent: pill
        popupDirection: {
            switch (Plasmoid.location) {
            case PlasmaCore.Types.BottomEdge:
                return Qt.TopEdge;
            case PlasmaCore.Types.LeftEdge:
                return Qt.RightEdge;
            case PlasmaCore.Types.RightEdge:
                return Qt.LeftEdge;
            default:
                return Qt.BottomEdge;
            }
        }
        margin: Plasmoid.configuration.popupGap
        floating: !root.inPanel
        removeBorderStrategy: PlasmaCore.AppletPopup.Never
        hideOnWindowDeactivate: true
        visible: root.popupOpen && calendarLoader.status === Loader.Ready

        onVisibleChanged: {
            const calendar = calendarLoader.item as CalendarView;
            if (visible && calendar) {
                calendar.showToday();
                popup.requestActivate();
                calendar.forceActiveFocus();
            } else if (!visible) {
                closeSync.restart();
            }
        }

        mainItem: Loader {
            id: calendarLoader
            active: root.calendarWanted
            asynchronous: true
            focus: true
            onLoaded: {
                const calendar = item as CalendarView;
                calendar.showToday();
                calendar.forceActiveFocus();
            }
            sourceComponent: CalendarView {
                now: clock.dateTime
                open: root.popupOpen
                enabledPlugins: Plasmoid.configuration.enabledCalendarPlugins
                selectedTimeZones: Plasmoid.configuration.selectedTimeZones
                showSeconds: Plasmoid.configuration.showSeconds
                worldTimeFormat: root.timeFormat
                firstDayOfWeek: Plasmoid.configuration.firstDayOfWeek
                touch: m.touch
                motion: motion
                dark: {
                    // The pop-up may use another colour set than the panel.
                    const c = Kirigami.Theme.backgroundColor;
                    return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) < 0.5;
                }
                focus: true
                onCloseRequested: root.setPopupOpen(false)
                onSetupRequested: {
                    root.setPopupOpen(false);
                    Plasmoid.internalAction("configure").trigger();
                }
            }
        }
        Connections {
            target: popup
            enabled: root.openStarted > 0
            function onFrameSwapped() {
                if (!popup.visible) {
                    return;
                }
                console.info("clockpill: calendar " + (root.calendarShown ? "open" : "first open") + ", first frame after "
                             + (Date.now() - root.openStarted) + " ms");
                root.openStarted = 0;
                root.calendarShown = true;
            }
        }
    }

    // ---- Layout menu pop-up
    // Invisible anchor placed over layoutControl and clamped horizontally to the screen edges so
    // the layout menu opens directly beneath the control without overflowing offscreen.
    Item {
        id: layoutMenuAnchor
        width: Math.max(1, layoutControl.width)
        height: Math.max(1, layoutControl.height)
    }
    function layoutMenuAnchorRect(controlLeft: real, controlWidth: real, menuOuterWidth: real,
                                  screenLeft: real, screenWidth: real, rootGlobalX: real,
                                  edgeMargin: real): var {
        if (screenWidth <= 0 || menuOuterWidth <= 0) {
            return { x: controlLeft, width: controlWidth };
        }
        const desiredGlobalLeft = rootGlobalX + controlLeft + controlWidth / 2 - menuOuterWidth / 2;
        const minLeft = screenLeft + edgeMargin;
        const maxLeft = Math.max(minLeft, screenLeft + screenWidth - edgeMargin - menuOuterWidth);
        const clampedGlobalLeft = Math.max(minLeft, Math.min(maxLeft, desiredGlobalLeft));
        return { x: Math.round(clampedGlobalLeft - rootGlobalX), width: menuOuterWidth };
    }
    function placeLayoutMenuAnchor(): void {
        const controlPos = layoutControl.mapToItem(root, 0, 0);
        const horizontal = Plasmoid.location !== PlasmaCore.Types.LeftEdge
            && Plasmoid.location !== PlasmaCore.Types.RightEdge;
        const screen = Plasmoid.containment ? Plasmoid.containment.screenGeometry : null;
        const menu = layoutMenuLoader.item as Item;
        const menuWidth = menu ? menu.implicitWidth : m.px(m.touch ? 250 : 236);
        const framePad = layoutMenuPopup.leftPadding + layoutMenuPopup.rightPadding;
        const outerWidth = layoutMenuPopup.width > 0 ? layoutMenuPopup.width : menuWidth + framePad;
        const edgeMargin = Math.max(Plasmoid.configuration.popupGap, m.px(8));
        const placed = horizontal && screen && screen.width > 0
            ? layoutMenuAnchorRect(controlPos.x, layoutControl.width, outerWidth,
                                   screen.x, screen.width, root.mapToGlobal(0, 0).x, edgeMargin)
            : { x: controlPos.x, width: layoutControl.width };
        layoutMenuAnchor.x = placed.x;
        layoutMenuAnchor.y = controlPos.y;
        layoutMenuAnchor.width = Math.max(1, placed.width);
        layoutMenuAnchor.height = Math.max(1, layoutControl.height);
    }
    onLayoutMenuShownChanged: {
        if (layoutMenuShown) {
            placeLayoutMenuAnchor();
        }
    }

    // The menu the layout control opens (P6): an applet pop-up of its own, as the provider accepts
    // a prepare only while a focused shell applet pop-up holds the focus, and a Qt menu would be a
    // pop-up surface that never does.
    PlasmaCore.AppletPopup {
        id: layoutMenuPopup

        visualParent: layoutMenuAnchor
        popupDirection: {
            switch (Plasmoid.location) {
            case PlasmaCore.Types.BottomEdge:
                return Qt.TopEdge;
            case PlasmaCore.Types.LeftEdge:
                return Qt.RightEdge;
            case PlasmaCore.Types.RightEdge:
                return Qt.LeftEdge;
            default:
                return Qt.BottomEdge;
            }
        }
        margin: Plasmoid.configuration.popupGap
        floating: !root.inPanel
        removeBorderStrategy: PlasmaCore.AppletPopup.Never
        hideOnWindowDeactivate: true
        visible: root.layoutMenuShown && layoutMenuLoader.status === Loader.Ready

        onVisibleChanged: {
            if (visible) {
                root.placeLayoutMenuAnchor();
                requestActivate();
                const menu = layoutMenuLoader.item;
                if (menu) {
                    menu.focusConfirmed(root.layoutMenuBy !== "pointer");
                }
            } else {
                root.layoutMenuHidden();
            }
        }
        // The popup's activation resets the row's focus reason to the window's, so a keyboard
        // opening would lose its ring; the reason is applied again once the popup is active (D12).
        onActiveChanged: {
            if (active) {
                const menu = layoutMenuLoader.item;
                if (menu) {
                    menu.focusConfirmed(root.layoutMenuBy !== "pointer");
                }
            }
        }

        mainItem: Loader {
            id: layoutMenuLoader
            active: root.layoutMenuShown
            asynchronous: false
            focus: true
            onLoaded: root.placeLayoutMenuAnchor()
            sourceComponent: LayoutMenu {
                mode: layoutState.mode
                desktopLayouts: layoutState.desktopLayouts
                tiledBlocked: layoutState.tiledBlocked
                choice: layoutState.actionChoice
                pending: layoutState.actionPending
                status: layoutControl.outcomeText(layoutState.actionReason, layoutState.actionChoice, true)
                touch: m.touch
                location: Plasmoid.location
                onInputReported: layoutState.input()
                onChosen: mode => layoutState.choose(mode)
                onCloseRequested: layoutState.close(true)
            }
        }
        Connections {
            target: layoutMenuPopup
            enabled: root.layoutMenuStarted > 0
            function onFrameSwapped() {
                if (!layoutMenuPopup.visible) {
                    return;
                }
                console.info("clockpill: layout menu " + (root.layoutMenuShownOnce ? "open" : "first open")
                             + ", first frame after " + (Date.now() - root.layoutMenuStarted) + " ms");
                root.layoutMenuStarted = 0;
                root.layoutMenuShownOnce = true;
            }
        }
    }
}
