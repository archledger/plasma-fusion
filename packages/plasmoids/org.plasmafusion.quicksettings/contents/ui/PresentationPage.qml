// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import "components"
import "../code/presentation.js" as Presentation

// Presentation Privacy Curtain drill-down: one-click master toggle plus per-subsystem controls
// (Strict DND, zero-position-loss desktop icon hiding, app-class screencast exclusion, temporary
// Presentation virtual desktop, virtual sharing screen availability, and Reduced-Motion-aware
// cursor spotlight & click ripples). Uses the injected execService or runExec callback (zero local
// executable DataSource).
ColumnLayout {
    id: page

    property var backend: null
    property var execService: null
    property var runExec: null
    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool tablet: pal.tablet
    property real pageWidth: 0

    signal back()
    signal backRequested()
    signal presentationStateChanged(bool active)

    readonly property Item firstFocusItem: header.backButton
    readonly property bool touchMode: page.pal.touch || page.tablet
    readonly property var effectiveExec: page.execService
        ? page.execService
        : (page.backend && page.backend.execService ? page.backend.execService : null)
    readonly property bool canExecute: typeof page.runExec === "function"
        || (page.effectiveExec !== null && page.effectiveExec !== undefined
            && typeof page.effectiveExec.run === "function")

    property bool ready: false
    property bool busy: false
    property bool active: false
    property bool missingHelper: false
    property bool reducedMotion: page.pal.motion.reduced
    property bool cursorFxSkippedReducedMotion: false
    property bool virtualScreenSupported: false
    property bool optDnd: true
    property bool optHideIcons: true
    property bool optExcludeApps: true
    property bool optCursorFx: true
    property bool optVirtualDesktop: false
    property bool optVirtualScreen: false
    property string excludedAppsText: Presentation.DEFAULT_EXCLUDED_APPS
    property string validationError: ""
    property string errorMessage: ""
    property string infoMessage: ""

    property int _requestGen: 0
    property bool _userEditedApps: false

    // Independent lifetime token checked by async exec callbacks after page destruction.
    QtObject {
        id: life
        property bool alive: true
    }

    width: pageWidth > 0 ? pageWidth : metrics.px(324)
    spacing: metrics.px(12)

    component SwitchRow: RowLayout {
        id: row

        required property FusionPalette pal
        required property FusionMetrics metrics
        required property string title
        required property string subtitle
        required property bool checked
        property bool switchEnabled: true
        property string switchObjectName: ""
        property string badgeText: ""
        property string badgeObjectName: ""

        signal toggled(bool on)

        spacing: metrics.px(10)

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            spacing: row.metrics.px(2)

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: row.metrics.px(6)

                FText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    pal: row.pal
                    metrics: row.metrics
                    text: row.title
                    font.weight: Font.Bold
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                }

                Rectangle {
                    objectName: row.badgeObjectName
                    visible: row.badgeText.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: badgeLabel.implicitWidth + row.metrics.px(12)
                    implicitHeight: badgeLabel.implicitHeight + row.metrics.px(4)
                    radius: height / 2
                    color: row.pal.overlay(0.12)

                    FText {
                        id: badgeLabel
                        anchors.centerIn: parent
                        pal: row.pal
                        metrics: row.metrics
                        px: 10.5
                        font.weight: Font.DemiBold
                        color: row.pal.secondary
                        text: row.badgeText
                        elide: Text.ElideNone
                    }
                }
            }

            FText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                pal: row.pal
                metrics: row.metrics
                px: 11.5
                color: row.pal.secondary
                text: row.subtitle
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }

        FusionSwitch {
            objectName: row.switchObjectName
            Layout.alignment: Qt.AlignVCenter
            pal: row.pal
            text: row.title
            Accessible.description: row.badgeText.length > 0
                ? row.subtitle + " (" + row.badgeText + ")"
                : row.subtitle
            checked: row.checked
            enabled: row.switchEnabled
            onToggled: {
                const next = checked;
                checked = Qt.binding(() => row.checked);
                row.toggled(next);
            }
        }
    }

    function _runCommand(command: string, handler): bool {
        if (!life.alive || !command || !canExecute) {
            return false;
        }
        const token = life;
        const gen = ++_requestGen;
        const wrapped = (exitCode, stdout) => {
            if (!token || !token.alive || gen !== page._requestGen) {
                return;
            }
            handler(exitCode, stdout);
        };
        if (typeof runExec === "function") {
            runExec(command, wrapped);
            return true;
        }
        if (effectiveExec && typeof effectiveExec.run === "function") {
            effectiveExec.run(command, wrapped);
            return true;
        }
        return false;
    }

    function _applyResult(exitCode: int, stdout: string, isStatus: bool, clearEditedApps: bool): void {
        busy = false;
        const parsed = Presentation.parseHelperResult(exitCode, stdout);
        if (!parsed.ok) {
            ready = true;
            missingHelper = parsed.missingHelper;
            if (parsed.missingHelper) {
                errorMessage = i18nc("@info:status", "The presentation privacy helper is not installed.");
            } else if (parsed.error === "invalid_excluded_apps") {
                errorMessage = i18nc("@info:status", "Excluded apps contain invalid characters.");
            } else {
                errorMessage = parsed.message.length > 0
                    ? parsed.message
                    : i18nc("@info:status", "Could not update Presentation Privacy Curtain.");
            }
            return;
        }

        const st = parsed.state;
        const prevActive = active;
        ready = true;
        missingHelper = false;
        errorMessage = "";
        active = st.active;
        reducedMotion = st.reducedMotion || page.pal.motion.reduced;
        cursorFxSkippedReducedMotion = st.cursorFxSkippedReducedMotion;
        virtualScreenSupported = st.virtualScreenSupported;

        if (!isStatus || st.active) {
            optDnd = st.options.dnd;
            optHideIcons = st.options.hideIcons;
            optExcludeApps = st.options.excludeApps;
            optCursorFx = st.options.cursorFx;
            optVirtualDesktop = st.options.virtualDesktop;
            optVirtualScreen = st.options.virtualScreen;
        }
        if (clearEditedApps) {
            _userEditedApps = false;
        }
        if (!_userEditedApps) {
            excludedAppsText = st.excludedApps;
        }
        if (st.virtualScreen && st.virtualScreen.requested && st.virtualScreen.message.length > 0) {
            infoMessage = st.virtualScreen.message;
        } else if (st.warnings.length > 0) {
            infoMessage = st.warnings[0];
        } else {
            infoMessage = "";
        }
        if (prevActive !== active) {
            presentationStateChanged(active);
        }
    }

    function refreshStatus(): void {
        if (!canExecute) {
            return;
        }
        busy = true;
        const cmd = Presentation.statusCommand();
        if (!_runCommand(cmd, (code, out) => page._applyResult(code, out, true, false))) {
            busy = false;
        }
    }

    function _currentOptions(): var {
        return {
            dnd: optDnd,
            hideIcons: optHideIcons,
            excludeApps: optExcludeApps,
            cursorFx: optCursorFx,
            virtualDesktop: optVirtualDesktop,
            virtualScreen: optVirtualScreen && virtualScreenSupported,
            excludedApps: excludedAppsText,
        };
    }

    function setCurtainActive(enable: bool): void {
        if (busy || !canExecute) {
            return;
        }
        if (enable) {
            const check = Presentation.validateExcludedApps(excludedAppsText);
            if (!check.valid) {
                validationError = check.tooLong
                    ? i18nc("@info:status", "Excluded apps list exceeds %1 characters.", Presentation.MAX_EXCLUDED_APPS_LENGTH)
                    : i18nc("@info:status", "Use comma-separated app names with letters, digits, dots, underscores, or hyphens only.");
                return;
            }
            validationError = "";
            const cmd = Presentation.enterCommand(_currentOptions());
            if (cmd === "") {
                return;
            }
            busy = true;
            if (!_runCommand(cmd, (code, out) => page._applyResult(code, out, false, true))) {
                busy = false;
            }
            return;
        }

        validationError = "";
        const exitCmd = Presentation.exitCommand();
        if (exitCmd === "") {
            return;
        }
        busy = true;
        if (!_runCommand(exitCmd, (code, out) => page._applyResult(code, out, false, false))) {
            busy = false;
        }
    }

    function applyExcludedApps(): void {
        const check = Presentation.validateExcludedApps(excludedAppsText);
        if (!check.valid) {
            validationError = check.tooLong
                ? i18nc("@info:status", "Excluded apps list exceeds %1 characters.", Presentation.MAX_EXCLUDED_APPS_LENGTH)
                : i18nc("@info:status", "Use comma-separated app names with letters, digits, dots, underscores, or hyphens only.");
            return;
        }
        validationError = "";
        excludedAppsText = check.cleaned;
        if (active && canExecute && !busy) {
            // Use update-apps (never enter) so applying app edits cannot re-enter Presentation
            // if a global shortcut exited it right beforehand.
            const cmd = Presentation.updateAppsCommand(check.cleaned);
            if (cmd !== "") {
                busy = true;
                if (!_runCommand(cmd, (code, out) => page._applyResult(code, out, false, true))) {
                    busy = false;
                }
            }
        } else if (!active) {
            _userEditedApps = false;
        }
    }

    Connections {
        target: page.backend && page.backend.presentation ? page.backend.presentation : null
        function onActiveChanged() {
            if (!page.busy && page.canExecute && page.backend && page.backend.presentation
                    && page.active !== page.backend.presentation.active) {
                page.refreshStatus();
            }
        }
    }

    onCanExecuteChanged: {
        if (canExecute && !ready && !busy) {
            Qt.callLater(refreshStatus);
        }
    }

    Component.onCompleted: {
        if (canExecute) {
            Qt.callLater(refreshStatus);
        }
    }

    Component.onDestruction: {
        life.alive = false;
        ++_requestGen;
    }

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Presentation")
        onBack: {
            page.back();
            page.backRequested();
        }
    }

    // Master one-click Presentation Privacy Curtain card.
    Rectangle {
        objectName: "presentation-master-card"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: masterRow.implicitHeight + page.metrics.px(20)
        radius: page.metrics.px(12)
        color: page.active ? page.pal.activeCard : page.pal.overlay(0.06)
        border.width: page.metrics.hairline
        border.color: page.active ? page.pal.alpha(page.pal.accent, 0.35) : page.pal.borderSubtle

        Behavior on color {
            enabled: page.pal.motion.animate
            ColorAnimation { duration: page.pal.motion.toggle }
        }

        SwitchRow {
            id: masterRow
            objectName: "presentation-master-row"
            anchors.fill: parent
            anchors.margins: page.metrics.px(10)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Presentation Privacy Curtain")
            subtitle: {
                if (!page.active) {
                    return i18nc("@info", "Silence alerts, hide desktop icons, and exclude sensitive apps");
                }
                if (page.infoMessage.length > 0) {
                    return i18nc("@info:status", "Presentation active — check notice below");
                }
                if (page.optDnd && page.optExcludeApps) {
                    return i18nc("@info:status", "Active — alerts silenced and sensitive content shielded");
                }
                return i18nc("@info:status", "Presentation active");
            }
            checked: page.active
            switchEnabled: page.canExecute && !page.busy && !page.missingHelper
            switchObjectName: "presentation-master-switch"
            onToggled: on => page.setCurtainActive(on)
        }
    }

    // Individual subsystem toggles (applied on Enter; disabled while busy or while active so the
    // curtain restores cleanly to its captured snapshot).
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: page.metrics.px(8)

        SwitchRow {
            objectName: "presentation-dnd-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Strict Do Not Disturb")
            subtitle: i18nc("@info", "Silence regular and critical notification banners")
            checked: page.optDnd
            switchEnabled: !page.busy && !page.active
            switchObjectName: "presentation-dnd-switch"
            onToggled: on => { page.optDnd = on; }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            objectName: "presentation-hide-icons-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Hide desktop icons")
            subtitle: i18nc("@info", "Hide icons without losing their layout positions")
            checked: page.optHideIcons
            switchEnabled: !page.busy && !page.active
            switchObjectName: "presentation-hide-icons-switch"
            onToggled: on => { page.optHideIcons = on; }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            objectName: "presentation-exclude-apps-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Exclude sensitive apps")
            subtitle: i18nc("@info", "Hide listed apps from screencasts and screenshots")
            checked: page.optExcludeApps
            switchEnabled: !page.busy && !page.active
            switchObjectName: "presentation-exclude-apps-switch"
            onToggled: on => { page.optExcludeApps = on; }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            objectName: "presentation-virtual-desktop-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Clean Presentation desktop")
            subtitle: i18nc("@info", "Switch to a temporary empty Presentation desktop")
            checked: page.optVirtualDesktop
            switchEnabled: !page.busy && !page.active
            switchObjectName: "presentation-virtual-desktop-switch"
            onToggled: on => { page.optVirtualDesktop = on; }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            objectName: "presentation-virtual-screen-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Virtual sharing screen")
            subtitle: page.virtualScreenSupported
                ? i18nc("@info", "Use a portal virtual monitor when sharing your screen")
                : i18nc("@info", "Virtual monitor portal is unavailable on this session")
            checked: page.optVirtualScreen && page.virtualScreenSupported
            switchEnabled: page.virtualScreenSupported && !page.busy && !page.active
            switchObjectName: "presentation-virtual-screen-switch"
            onToggled: on => { page.optVirtualScreen = on; }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            objectName: "presentation-cursor-fx-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Cursor spotlight & click ripples")
            subtitle: (page.reducedMotion || page.cursorFxSkippedReducedMotion)
                ? i18nc("@info", "Automatically skipped while Reduce motion is enabled")
                : i18nc("@info", "Highlight the pointer and clicks while presenting")
            checked: page.optCursorFx && !(page.reducedMotion || page.cursorFxSkippedReducedMotion)
            switchEnabled: !page.busy && !page.active && !(page.reducedMotion || page.cursorFxSkippedReducedMotion)
            switchObjectName: "presentation-cursor-fx-switch"
            badgeText: (page.reducedMotion || page.cursorFxSkippedReducedMotion)
                ? i18nc("@info:status", "Skipped (Reduced Motion)")
                : ""
            badgeObjectName: "presentation-reduced-motion-badge"
            onToggled: on => { page.optCursorFx = on; }
        }
    }

    // Configurable excluded apps list.
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: page.metrics.px(6)
        visible: page.optExcludeApps

        FText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            px: 12
            font.weight: Font.Bold
            text: i18nc("@label:textbox", "Excluded apps (comma-separated)")
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: page.metrics.px(6)

            QQC2.TextField {
                id: excludedAppsField
                objectName: "presentation-excluded-apps-field"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: page.touchMode ? Math.max(44, implicitHeight) : implicitHeight
                text: page.excludedAppsText
                maximumLength: Presentation.MAX_EXCLUDED_APPS_LENGTH
                placeholderText: i18nc("@info:placeholder", "keepassxc,1password,bitwarden,signal")
                Accessible.name: i18nc("@label:textbox", "Excluded apps")
                enabled: !page.busy
                onTextEdited: {
                    page._userEditedApps = true;
                    page.excludedAppsText = text;
                    page.validationError = "";
                }
                onAccepted: page.applyExcludedApps()
            }

            TextButton {
                objectName: "presentation-apply-apps-button"
                visible: page.active && page._userEditedApps
                Layout.alignment: Qt.AlignVCenter
                pal: page.pal
                metrics: page.metrics
                targetHeight: page.touchMode ? 44 : page.metrics.px(32)
                sidePadding: page.metrics.px(12)
                fill: page.pal.overlay(0.10)
                fontSize: 12
                text: i18nc("@action:button", "Apply")
                enabled: !page.busy && page.canExecute
                onClicked: page.applyExcludedApps()
            }
        }

        FText {
            objectName: "presentation-validation-error"
            visible: page.validationError.length > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            pal: page.pal
            metrics: page.metrics
            px: 11.5
            color: page.pal.danger
            text: page.validationError
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
    }

    FText {
        objectName: "presentation-error-banner"
        visible: page.errorMessage.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        px: 11.5
        color: page.pal.danger
        text: page.errorMessage
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    FText {
        objectName: "presentation-info-banner"
        visible: page.infoMessage.length > 0 && page.errorMessage.length === 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        px: 11.5
        color: page.pal.secondary
        text: page.infoMessage
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        color: page.pal.overlay(0.08)
    }

    // Honest capture scope note for stock KWin 6.8.4 vs full-profile KWin v6.8.4-pf2.
    FText {
        objectName: "presentation-capture-note"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        px: 11
        color: page.pal.secondary
        text: i18nc("@info", "Full-screen, region, and screenshot captures exclude listed apps on stock KWin 6.8.4; direct per-window PipeWire capture redaction requires full-profile KWin v6.8.4-pf2.")
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
}
