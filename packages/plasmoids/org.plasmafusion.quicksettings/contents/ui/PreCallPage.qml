// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import "components"
import "components/Icons.js" as Icons
import "../code/precall.js" as PreCall

// Pre-Call Check and Global Mic & Camera Kill Switch subpage for Quick Settings.
// - Live microphone peak level meter binds VolumeMonitor ONLY while visible === true.
// - Camera preview NEVER auto-starts on open or hover: gated by an explicit user toggle inside a
//   Loader, and reset immediately on close or whenever the camera kill switch activates.
// - Uses Quick Settings' existing Backend.execService (zero new engine:"executable" DataSources).
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool tablet: pal.tablet
    property real pageWidth: 0
    // Logical active gate from PopupContent (false immediately on Escape/back before exit slide ends).
    property bool pageActive: true
    // Optional injections (null in normal Quick Settings usage, where Backend provides precall/execService).
    property var sourcesService: null
    property var execService: null
    property var runExec: null
    property string cameraPreviewSource: "services/PreCallCameraPreview.qml"

    // Strict privacy invariant: ALWAYS false by default; only set true by explicit user click.
    property bool cameraPreviewWanted: false
    property real selectedCameraSerial: 0

    signal back()
    signal backRequested()

    readonly property Item firstFocusItem: header.backButton
    readonly property bool touchMode: page.pal.touch || page.tablet
    readonly property bool logicalActive: page.visible && page.pageActive
    readonly property var effectiveExecService: execService !== null
        ? execService
        : (backend && backend.execService ? backend.execService : null)
    readonly property var sources: sourcesService !== null
        ? sourcesService
        : (backend && backend.precall ? backend.precall : fallbackSourcesLoader.item)

    readonly property bool micAvailable: Boolean(sources && sources.micAvailable)
    readonly property bool micMuted: Boolean(sources && sources.micMuted)
    readonly property string micName: sources ? String(sources.micName || "") : ""
    readonly property real micLevel: sources ? PreCall.normalizeMicLevel(sources.micLevel, micMuted) : 0
    readonly property bool cameraKilled: Boolean(sources && sources.cameraKilled)
    readonly property bool cameraBusy: Boolean(sources && sources.cameraBusy)
    readonly property int activeCameraLinks: sources ? Number(sources.activeCameraLinks || 0) : 0
    readonly property string cameraNote: sources ? String(sources.cameraNote || "") : ""
    readonly property string cameraError: sources ? String(sources.cameraError || "") : ""
    readonly property var cameras: sources && sources.cameras ? sources.cameras : []
    readonly property int cameraCount: cameras.length
    readonly property bool killSwitchActive: Boolean(sources && sources.killSwitchActive)
    readonly property bool killSwitchPartial: Boolean(sources && sources.killSwitchPartial)
    readonly property string killSwitchMode: sources ? String(sources.killSwitchMode || "off") : "off"
    readonly property string statusSummary: {
        if (cameraBusy) {
            return i18nc("@info:status", "Updating camera block…");
        }
        if (sources && sources.statusSummary) {
            return String(sources.statusSummary);
        }
        switch (killSwitchMode) {
        case "all":
            return i18nc("@info:status", "Mic muted · Camera blocked");
        case "mic_only":
            return i18nc("@info:status", "Mic muted · Camera available");
        case "camera_only":
            return i18nc("@info:status", "Mic active · Camera blocked");
        default:
            return i18nc("@info:status", "Mic and camera available");
        }
    }
    readonly property bool cameraPreviewActive: Boolean(
        cameraPreviewLoader.active
        && cameraPreviewLoader.item
        && cameraPreviewLoader.item.streaming === true
    )

    function syncSelectedCamera(): void {
        const prev = selectedCameraSerial;
        const next = PreCall.resolveSelectedCamera(cameras, prev);
        selectedCameraSerial = next;
        // Never keep streaming if the consented camera vanished or auto-switched to a different one.
        if (cameraPreviewWanted && (next <= 0 || (prev > 0 && next !== prev))) {
            cameraPreviewWanted = false;
        }
    }

    function syncMonitorVisibility(): void {
        if (sources && sources !== fallbackSourcesLoader.item
                && sources.monitorActive === undefined
                && typeof sources.setMonitorActive === "function") {
            sources.setMonitorActive(page.logicalActive);
        }
    }

    function toggleCameraPreview(): void {
        if (cameraKilled || selectedCameraSerial <= 0 || !logicalActive) {
            cameraPreviewWanted = false;
            return;
        }
        cameraPreviewWanted = !cameraPreviewWanted;
    }

    onCamerasChanged: syncSelectedCamera()
    onSourcesChanged: {
        syncSelectedCamera();
        syncMonitorVisibility();
    }
    onLogicalActiveChanged: {
        if (!logicalActive) {
            cameraPreviewWanted = false;
        }
        syncMonitorVisibility();
    }
    onCameraKilledChanged: {
        if (cameraKilled) {
            cameraPreviewWanted = false;
        }
    }
    Component.onCompleted: {
        syncSelectedCamera();
        syncMonitorVisibility();
    }
    Component.onDestruction: {
        cameraPreviewWanted = false;
        if (sources && sources !== fallbackSourcesLoader.item
                && sources.monitorActive === undefined
                && typeof sources.setMonitorActive === "function") {
            sources.setMonitorActive(false);
        }
    }

    width: pageWidth > 0 ? pageWidth : metrics.px(324)
    spacing: metrics.px(12)

    // Fallback Loader used only when Backend does not already own a shared PreCallSources service.
    Loader {
        id: fallbackSourcesLoader
        objectName: "precall-fallback-sources-loader"
        active: page.sourcesService === null && !(page.backend && page.backend.precall)
        source: "services/PreCallSources.qml"
        onLoaded: {
            item.execService = Qt.binding(() => page.effectiveExecService);
            item.runExec = Qt.binding(() => page.runExec);
            item.active = Qt.binding(() => page.logicalActive);
            item.monitorActive = Qt.binding(() => page.logicalActive);
        }
    }

    // Keep an externally provided PreCallSources.monitorActive strictly tied to logical page activity.
    Binding {
        target: page.sources
        property: "monitorActive"
        value: page.logicalActive
        when: page.sources !== null
            && page.sources !== fallbackSourcesLoader.item
            && page.sources.monitorActive !== undefined
    }

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Pre-call check")
        onBack: {
            page.cameraPreviewWanted = false;
            page.back();
            page.backRequested();
        }
    }

    // ------------------------------------------------------------------ Global Kill Switch card
    Rectangle {
        id: killSwitchCard
        objectName: "precall-killswitch-card"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: killSwitchColumn.implicitHeight + page.metrics.px(20)
        radius: 12
        border.width: page.metrics.hairline
        border.color: page.killSwitchActive
            ? page.pal.alpha(page.pal.danger, 0.45)
            : (page.killSwitchPartial ? page.pal.alpha(page.pal.warning, 0.4) : page.pal.borderSubtle)
        gradient: Gradient {
            GradientStop { position: 0.0; color: page.pal.cardSurfaceTop }
            GradientStop { position: 1.0; color: page.pal.cardSurfaceBottom }
        }

        ColumnLayout {
            id: killSwitchColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: page.metrics.px(10)
            spacing: page.metrics.px(8)

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
                spacing: page.metrics.px(10)

                LineIcon {
                    Layout.alignment: Qt.AlignVCenter
                    size: page.metrics.px(20)
                    path: Icons.shield
                    color: page.killSwitchActive
                        ? page.pal.danger
                        : (page.killSwitchPartial ? page.pal.warning : page.pal.accentSoft)
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: page.metrics.px(2)

                    FText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        text: i18nc("@option:check", "Mic & camera kill switch")
                        font.weight: Font.Bold
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                    }
                    FText {
                        objectName: "precall-killswitch-status"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 11.5
                        color: page.killSwitchActive
                            ? page.pal.danger
                            : (page.killSwitchPartial ? page.pal.warning : page.pal.secondary)
                        text: page.statusSummary
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                    }
                }

                FusionSwitch {
                    id: killSwitchControl
                    objectName: "precall-killswitch-switch"
                    Layout.alignment: Qt.AlignVCenter
                    pal: page.pal
                    text: i18nc("@option:check", "Global mic and camera kill switch")
                    Accessible.description: page.statusSummary
                    checked: page.killSwitchActive
                    enabled: page.sources !== null && !page.cameraBusy
                    onToggled: {
                        const next = checked;
                        checked = Qt.binding(() => page.killSwitchActive);
                        if (page.sources && typeof page.sources.setKillSwitch === "function") {
                            page.sources.setKillSwitch(next);
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: page.metrics.hairline
                color: page.pal.overlay(0.08)
            }

            // Independent PipeWire camera kill switch row.
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: Math.max(page.metrics.px(36), page.touchMode ? 44 : 0)
                spacing: page.metrics.px(10)

                LineIcon {
                    Layout.alignment: Qt.AlignVCenter
                    size: page.metrics.px(18)
                    path: page.cameraKilled ? PreCall.CAMERA_OFF_ICON : PreCall.CAMERA_ICON
                    color: page.cameraKilled ? page.pal.danger : page.pal.controlText
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: page.metrics.px(1)

                    FText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 12.5
                        font.weight: Font.DemiBold
                        text: i18nc("@option:check", "Block cameras")
                    }
                    FText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 11
                        color: page.pal.secondary
                        text: page.cameraKilled
                            ? i18nc("@info:status", "PipeWire camera nodes disabled")
                            : (page.activeCameraLinks > 0
                                ? i18ncp("@info:status", "%1 active camera link", "%1 active camera links", page.activeCameraLinks)
                                : i18nc("@info:status", "Cameras allowed"))
                    }
                }

                FusionSwitch {
                    id: cameraKillControl
                    objectName: "precall-camera-kill-switch"
                    Layout.alignment: Qt.AlignVCenter
                    pal: page.pal
                    text: i18nc("@option:check", "Block PipeWire cameras")
                    Accessible.description: page.cameraKilled
                        ? i18nc("@info:status", "PipeWire camera nodes disabled")
                        : i18nc("@info:status", "Cameras allowed")
                    checked: page.cameraKilled
                    enabled: page.sources !== null && !page.cameraBusy
                    onToggled: {
                        const next = checked;
                        checked = Qt.binding(() => page.cameraKilled);
                        if (page.sources && typeof page.sources.setCameraKilled === "function") {
                            page.sources.setCameraKilled(next);
                        }
                    }
                }
            }

            FText {
                objectName: "precall-camera-feedback"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: page.cameraError.length > 0 || page.cameraNote.length > 0
                pal: page.pal
                metrics: page.metrics
                px: 11
                color: page.cameraError.length > 0 ? page.pal.danger : page.pal.secondary
                text: page.cameraError.length > 0 ? page.cameraError : page.cameraNote
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }

    // ------------------------------------------------------------------ Microphone level card
    Rectangle {
        id: micCard
        objectName: "precall-mic-card"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: micColumn.implicitHeight + page.metrics.px(20)
        radius: 12
        border.width: page.metrics.hairline
        border.color: page.pal.borderSubtle
        gradient: Gradient {
            GradientStop { position: 0.0; color: page.pal.cardSurfaceTop }
            GradientStop { position: 1.0; color: page.pal.cardSurfaceBottom }
        }

        ColumnLayout {
            id: micColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: page.metrics.px(10)
            spacing: page.metrics.px(8)

            RowLayout {
                Layout.fillWidth: true
                spacing: page.metrics.px(8)

                LineIcon {
                    Layout.alignment: Qt.AlignVCenter
                    size: page.metrics.px(18)
                    path: page.micMuted ? (Icons.microphone + Icons.slash) : Icons.microphone
                    color: page.micMuted ? page.pal.danger : page.pal.controlText
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: page.metrics.px(1)

                    FText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 12.5
                        font.weight: Font.Bold
                        text: i18nc("@title:group", "Microphone")
                    }
                    FText {
                        objectName: "precall-mic-name"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 11.5
                        color: page.pal.secondary
                        textFormat: Text.PlainText
                        text: page.micAvailable && page.micName.length > 0
                            ? page.micName
                            : i18nc("@info:status", "No microphone detected")
                    }
                }

                TextButton {
                    id: micMuteButton
                    objectName: "precall-mic-mute-button"
                    Layout.alignment: Qt.AlignVCenter
                    pal: page.pal
                    metrics: page.metrics
                    destructive: page.micMuted
                    enabled: page.sources !== null
                    text: page.micMuted
                        ? i18nc("@action:button", "Unmute")
                        : i18nc("@action:button", "Mute")
                    Accessible.name: page.micMuted
                        ? i18nc("@action:button", "Unmute all microphones")
                        : i18nc("@action:button", "Mute all microphones")
                    onClicked: {
                        if (page.sources && typeof page.sources.toggleGlobalMicMute === "function") {
                            page.sources.toggleGlobalMicMute();
                        }
                    }
                }
            }

            // Live input level bar driven by VolumeMonitor.volume while visible.
            Rectangle {
                id: levelTrack
                objectName: "precall-mic-level-track"
                Layout.fillWidth: true
                Layout.preferredHeight: page.metrics.px(7)
                radius: height / 2
                color: page.pal.overlay(0.12)
                clip: true

                Rectangle {
                    id: levelFill
                    objectName: "precall-mic-level-fill"
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.round(parent.width * page.micLevel)
                    radius: parent.radius
                    color: page.micMuted
                        ? page.pal.overlay(0.24)
                        : (page.micLevel > 0.85 ? page.pal.danger : page.pal.accentSoft)

                    Behavior on width {
                        enabled: page.pal.motion.animate
                        NumberAnimation {
                            duration: page.pal.motion.pressScale
                            easing.type: page.pal.motion.standardEasing
                        }
                    }
                }
            }

            FText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                pal: page.pal
                metrics: page.metrics
                px: 11
                color: page.pal.secondary
                text: {
                    if (page.micMuted) {
                        return i18nc("@info", "All microphones are muted");
                    }
                    if (!page.micAvailable) {
                        return i18nc("@info", "Connect a microphone to test input level");
                    }
                    return i18nc("@info", "Live input level active while this view is open");
                }
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }

    // ------------------------------------------------------------------ Camera check & opt-in preview card
    Rectangle {
        id: cameraCard
        objectName: "precall-camera-card"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: cameraColumn.implicitHeight + page.metrics.px(20)
        radius: 12
        border.width: page.metrics.hairline
        border.color: page.pal.borderSubtle
        gradient: Gradient {
            GradientStop { position: 0.0; color: page.pal.cardSurfaceTop }
            GradientStop { position: 1.0; color: page.pal.cardSurfaceBottom }
        }

        ColumnLayout {
            id: cameraColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: page.metrics.px(10)
            spacing: page.metrics.px(8)

            RowLayout {
                Layout.fillWidth: true
                spacing: page.metrics.px(8)

                LineIcon {
                    Layout.alignment: Qt.AlignVCenter
                    size: page.metrics.px(18)
                    path: page.cameraKilled ? PreCall.CAMERA_OFF_ICON : PreCall.CAMERA_ICON
                    color: page.cameraKilled ? page.pal.danger : page.pal.controlText
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: page.metrics.px(1)

                    FText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 12.5
                        font.weight: Font.Bold
                        text: i18nc("@title:group", "Camera")
                    }
                    FText {
                        objectName: "precall-camera-status"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: page.pal
                        metrics: page.metrics
                        px: 11.5
                        color: page.cameraKilled ? page.pal.danger : page.pal.secondary
                        text: {
                            if (page.cameraKilled) {
                                return i18nc("@info:status", "Blocked by kill switch");
                            }
                            if (page.cameraCount === 0) {
                                return i18nc("@info:status", "No PipeWire camera detected");
                            }
                            if (page.cameraPreviewActive) {
                                return i18nc("@info:status", "Preview active");
                            }
                            if (cameraPreviewLoader.active) {
                                return cameraPreviewLoader.status === Loader.Error
                                    ? i18nc("@info:status", "Preview unavailable")
                                    : i18nc("@info:status", "Connecting preview…");
                            }
                            return i18ncp("@info:status", "%1 camera ready", "%1 cameras ready", page.cameraCount);
                        }
                    }
                }

                TextButton {
                    id: previewToggleButton
                    objectName: "precall-camera-preview-button"
                    Layout.alignment: Qt.AlignVCenter
                    pal: page.pal
                    metrics: page.metrics
                    primary: !page.cameraPreviewWanted
                    enabled: !page.cameraKilled && page.selectedCameraSerial > 0 && page.logicalActive
                    text: page.cameraPreviewWanted
                        ? i18nc("@action:button", "Stop preview")
                        : i18nc("@action:button", "Test camera")
                    onClicked: page.toggleCameraPreview()
                }
            }

            // Detected cameras list from MediaMonitor (PlainText device names).
            ColumnLayout {
                Layout.fillWidth: true
                visible: page.cameraCount > 0 && !page.cameraKilled
                spacing: page.metrics.px(2)

                Repeater {
                    id: cameraList
                    model: page.cameras
                    delegate: ListRow {
                        id: camRow
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        pal: page.pal
                        metrics: page.metrics
                        iconPath: PreCall.CAMERA_ICON
                        text: String(camRow.modelData.name || "")
                        status: camRow.modelData.running
                            ? i18nc("@info:status", "In use")
                            : i18nc("@info:status", "Idle")
                        selected: Number(camRow.modelData.objectSerial || 0) === page.selectedCameraSerial
                        trailingPath: selected ? Icons.check : ""
                        onClicked: {
                            const serial = Number(camRow.modelData.objectSerial || 0);
                            if (serial > 0) {
                                page.selectedCameraSerial = serial;
                            }
                        }
                    }
                }
            }

            // Explicit opt-in preview container: PipeWireSourceItem is ONLY loaded when
            // page.visible && page.cameraPreviewWanted && !page.cameraKilled && selectedCameraSerial > 0.
            Rectangle {
                id: previewFrame
                objectName: "precall-camera-preview-frame"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(page.metrics.px(140), Math.round(width * 9 / 16))
                visible: cameraPreviewLoader.active
                radius: 10
                color: "#0b0e18"
                border.width: page.metrics.hairline
                border.color: page.pal.borderSubtle
                clip: true

                Loader {
                    id: cameraPreviewLoader
                    objectName: "precall-camera-preview-loader"
                    anchors.fill: parent
                    active: PreCall.shouldLoadCameraPreview(
                        page.logicalActive,
                        page.cameraPreviewWanted,
                        page.cameraKilled,
                        page.selectedCameraSerial
                    )
                    source: page.cameraPreviewSource
                    onLoaded: {
                        if (item) {
                            item.objectSerial = Qt.binding(() => page.selectedCameraSerial);
                        }
                    }
                }

                FText {
                    anchors.centerIn: parent
                    visible: cameraPreviewLoader.status === Loader.Error
                        || (cameraPreviewLoader.item !== null && !cameraPreviewLoader.item.streaming)
                    pal: page.pal
                    metrics: page.metrics
                    px: 12
                    color: "#e8ebf4"
                    textFormat: Text.PlainText
                    text: {
                        if (cameraPreviewLoader.status === Loader.Error) {
                            return i18nc("@info:status", "Camera preview module unavailable");
                        }
                        if (cameraPreviewLoader.item && cameraPreviewLoader.item.errorText) {
                            return String(cameraPreviewLoader.item.errorText);
                        }
                        return i18nc("@info:status", "Connecting camera preview…");
                    }
                }
            }

            FText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: !cameraPreviewLoader.active
                pal: page.pal
                metrics: page.metrics
                px: 11
                color: page.pal.secondary
                text: page.cameraKilled
                    ? i18nc("@info", "Preview stays off while the camera kill switch is enabled.")
                    : i18nc("@info", "Preview never starts automatically — select Test camera to check your feed.")
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }
    }

    // Honest privacy boundary notice.
    FText {
        objectName: "precall-privacy-notice"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        pal: page.pal
        metrics: page.metrics
        px: 11
        color: page.pal.secondary
        text: i18nc(
            "@info",
            "Software kill switch disables PipeWire cameras (audio graph briefly refreshes); unsandboxed /dev/video* readers or hardware-wired UVC LEDs still require a physical shutter."
        )
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    Item {
        Layout.fillHeight: true
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        color: page.pal.overlay(0.08)
    }

    RowLayout {
        Layout.fillWidth: true
        Item {
            Layout.fillWidth: true
        }
        TextButton {
            objectName: "precall-sound-settings-button"
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            radius: height / 2
            sidePadding: page.metrics.px(14)
            fill: page.pal.overlay(0.08)
            fontSize: 12.5
            iconPath: Icons.settingsSmall
            text: i18nc("@action:button", "Sound settings")
            onClicked: {
                if (page.backend && typeof page.backend.openSettings === "function") {
                    page.backend.openSettings("kcm_pulseaudio", []);
                }
            }
        }
    }
}
