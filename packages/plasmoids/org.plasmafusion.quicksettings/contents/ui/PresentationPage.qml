// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import "components"
import "../code/presentation.js" as Presentation
import "global"

ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool tablet: pal.tablet
    property real pageWidth: 0

    signal back()
    signal backRequested()

    readonly property Item firstFocusItem: header.backButton
    readonly property bool touchMode: page.pal.touch || page.tablet
    readonly property var controller: backend.presentation
    readonly property var result: controller.result
    readonly property var report: result ? result.state : Presentation.defaultState()
    readonly property bool busy: controller.busy || controller.refreshing
    readonly property bool active: controller.active
    readonly property bool canExecute: controller.available && !!result
    readonly property bool restoring: controller.kind === "restore"
    property bool reducedMotion: page.pal.motion.reduced
    property bool cursorFxSkippedReducedMotion: false
    property bool virtualScreenSupported: false
    property bool optDnd: true
    property bool optHideIcons: true
    property bool optExcludeApps: true
    property bool optCursorFx: true
    property bool optVirtualDesktop: false
    property bool optVirtualScreen: false
    property string excludedAppsText: ""
    property string validationError: ""
    property bool _userEditedApps: false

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

    function syncOptions(): void {
        if (!result || (!result.ok && !restoring)) {
            return;
        }
        const st = report;
        reducedMotion = st.reducedMotion || page.pal.motion.reduced;
        cursorFxSkippedReducedMotion = st.cursorFxSkippedReducedMotion;
        virtualScreenSupported = st.virtualScreenSupported;

        if (st.active) {
            optDnd = st.options.dnd;
            optHideIcons = st.options.hideIcons;
            optExcludeApps = st.options.excludeApps;
            optCursorFx = st.options.cursorFx;
            optVirtualDesktop = st.options.virtualDesktop;
            optVirtualScreen = st.options.virtualScreen;
        }
        if (st.excludedAppsKnown && st.excludedApps === excludedAppsText) {
            _userEditedApps = false;
        }
        if (st.excludedAppsKnown && !_userEditedApps) {
            excludedAppsText = st.excludedApps;
        }
    }

    function impactText(): string {
        if (!result) {
            return "";
        }
        const lines = [];
        if (restoring) {
            lines.push(i18nc("@info:status", "Privacy settings may already be off."));
            const steps = report.failedSteps;
            if (steps.includes("dnd_restore")) {
                lines.push(i18nc("@info:status", "Do Not Disturb could not be restored."));
            }
            if (steps.includes("desktop_show_icons")) {
                lines.push(i18nc("@info:status", "Desktop icons may still be hidden."));
            }
            if (steps.some(step => step.startsWith("kwin_exclude_apps_"))) {
                lines.push(i18nc("@info:status", "App exclusions could not be restored."));
            }
            if (steps.some(step => step.startsWith("virtual_desktop_"))) {
                lines.push(i18nc("@info:status", "Your previous desktop layout could not be restored."));
            }
            if (steps.some(step => step.startsWith("cursor_fx_"))) {
                lines.push(i18nc("@info:status", "Pointer effects could not be restored."));
            }
            if (lines.length === 1) {
                lines.push(i18nc("@info:status", "Some settings could not be restored."));
            }
            if (!report.canRetryRestore) {
                lines.push(i18nc("@info:status", "Turn Presentation off again to finish restoring your settings."));
            }
            if (!result.ok && result.error !== "restore_failed") {
                lines.push(result.message || i18nc("@info:status", "Could not check Presentation settings."));
            }
        } else if (result.missingHelper) {
            lines.push(i18nc("@info:status", "The presentation privacy helper is not installed."));
        } else if (!result.ok) {
            lines.push(result.message || i18nc("@info:status", "Could not check Presentation settings."));
        } else {
            const steps = report.failedEnterSteps;
            if (steps.includes("dnd")) {
                lines.push(i18nc("@info:status", "Notifications may still appear."));
            }
            if (steps.includes("hideIcons")) {
                lines.push(i18nc("@info:status", "Desktop icons may still be visible."));
            }
            if (report.exclusionUnverified && !report.excludedAppsKnown) {
                lines.push(i18nc("@info:status", "Check the list of excluded apps before sharing."));
            } else if (report.exclusionUnverified || steps.includes("excludeApps")) {
                lines.push(i18nc("@info:status", "Excluded apps may still appear. Check the shared view before presenting."));
            }
            if (steps.includes("virtualDesktop")) {
                lines.push(i18nc("@info:status", "Could not switch to a clean desktop."));
            }
            if (!lines.length && controller.kind === "partial" && !report.warnings.length) {
                lines.push(i18nc("@info:status", "Some Presentation settings did not take effect."));
            }
            if (steps.length && !report.canRetry) {
                // The helper offers no retry without a session identifier or its retry marker, which
                // an exit removes first, so these steps may be settings the user was turning off.
                lines.push(i18nc("@info:status", "Turn Presentation off to restore your settings."));
            }
        }
        return lines.join("\n");
    }

    function _currentOptions(): var {
        return {
            dnd: optDnd,
            hideIcons: optHideIcons,
            excludeApps: optExcludeApps,
            cursorFx: optCursorFx,
            virtualDesktop: optVirtualDesktop,
            virtualScreen: optVirtualScreen && virtualScreenSupported,
            // An unreadable or stale list must never replace the saved one on entry.
            excludedApps: _userEditedApps ? excludedAppsText : undefined,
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
            controller.run(cmd, false, false, true);
            return;
        }

        validationError = "";
        controller.run(Presentation.exitCommand(), false, false, false);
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
                controller.run(cmd, false, false, false);
            }
        }
    }

    onReportChanged: syncOptions()
    Component.onCompleted: {
        syncOptions();
        controller.refresh();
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
            subtitle: page.controller.kind === "off" && !page.busy
                ? i18nc("@info", "Silence alerts, hide desktop icons, and exclude sensitive apps")
                : page.controller.subtitle
            checked: page.active
            switchEnabled: page.canExecute && !page.busy
            switchObjectName: "presentation-master-switch"
            onToggled: on => page.setCurtainActive(on)
        }
    }

    component Notice: FText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        visible: text.length > 0
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Notice {
        objectName: "presentation-impact"
        text: page.impactText()
        font.weight: Font.DemiBold
    }

    Notice {
        objectName: "presentation-warnings"
        text: page.report.warnings.join("\n")
        px: 11.5
        color: page.pal.body
    }

    TextButton {
        objectName: "presentation-retry"
        Layout.maximumWidth: page.width
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        visible: page.report.canRetry || page.report.canRetryRestore
            || (!!page.result && page.controller.kind === "unverified")
        enabled: !page.busy && !!page.controller.execService
        text: page.report.canRetryRestore ? i18nc("@action:button", "Retry restore")
            : page.report.canRetry ? i18nc("@action:button", "Retry failed settings")
            : i18nc("@action:button", "Check again")
        onClicked: {
            if (page.report.canRetry || page.report.canRetryRestore) {
                const cmd = Presentation.helperCommand("retry", {
                    restore: page.report.canRetryRestore,
                    session: page.report.session,
                });
                page.controller.run(cmd, false, false, false);
            } else {
                page.controller.refresh();
            }
        }
    }

    Notice {
        objectName: "presentation-info-banner"
        px: 11.5
        color: page.pal.secondary
        text: page.report.virtualScreen.requested && !page.restoring ? page.report.virtualScreen.message : ""
    }

    // Individual subsystem toggles (applied on Enter; disabled while busy or while active so the
    // curtain restores cleanly to its captured snapshot).
    ColumnLayout {
        visible: !page.restoring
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

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        // A preference of this computer (Instances.hideClipboardPreviews), not of the session: it
        // changes only while Presentation is off, as the bars last heard from the helper.
        SwitchRow {
            objectName: "presentation-hide-clipboard-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Hide clipboard previews")
            subtitle: i18nc("@info", "Cover the clipboard sheet until you reveal it once. Remembered on this computer")
            checked: Instances.hideClipboardPreviews
            // Without the helper no answer can come, so there is nothing to wait for.
            switchEnabled: !page.busy
                && (Instances.presentationOffConfirmed || !controller.available)
            switchObjectName: "presentation-hide-clipboard-switch"
            onToggled: on => Instances.setHideClipboardPreviews(on)
        }
    }

    // Configurable excluded apps list.
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: page.metrics.px(6)
        visible: page.optExcludeApps && !page.restoring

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
                enabled: !page.busy && page.report.excludedAppsKnown
                onTextEdited: {
                    page._userEditedApps = true;
                    page.excludedAppsText = text;
                    page.validationError = "";
                }
                onAccepted: page.applyExcludedApps()
            }

            TextButton {
                objectName: "presentation-apply-apps-button"
                visible: page.active && page._userEditedApps && !page.restoring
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
        text: i18nc("@info", "Check the shared view. On stock KWin 6.8.4, working exclusions cover full screens, regions and screenshots. Excluding a directly shared PipeWire window requires Full KWin v6.8.4-pf2.")
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
}
