// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.private.volume
import org.kde.pipewire.monitor as PipeWireMonitor

import "../../code/precall.js" as PreCall

// Pre-Call Check and Global Mic & Camera Kill Switch service. Isolated under services/ so
// optional org.kde.plasma.private.volume and org.kde.pipewire.monitor modules degrade cleanly
// when absent. Runs zero engine:"executable" DataSources of its own: callers inject Backend's
// existing execService (or a runExec callback).
Item {
    id: sources

    // Required execution bridge from Backend.execService (or a (command, handler) callback).
    property var execService: null
    property var runExec: null
    // Bound to true ONLY while PreCallPage is visible; controls live VolumeMonitor attachment.
    property bool active: false
    property bool monitorActive: active
    // Optional test overrides (null / empty / negative in production).
    property string helperCommandOverride: ""
    property int watchdogTimeoutMs: 20000
    property bool allowGlobalService: true
    property var sourcesOverride: null
    property var camerasOverride: null
    property real micLevelOverride: -1

    // Camera kill switch state populated by plasma-fusion-camera-kill.
    property bool cameraKilled: false
    property bool cameraBusy: false
    property bool statusLoaded: false
    property bool helperAvailable: true
    property int activeCameraLinks: 0
    property string cameraNote: ""
    property string cameraError: ""

    readonly property bool hasRunner: typeof runExec === "function"
        || (execService !== null && execService !== undefined && typeof execService.run === "function")

    // Internal snapshots and lifecycle guards.
    property var _liveSources: []
    property var _liveCameras: []
    property var _rememberedUnmutedSources: []
    property int _overrideRev: 0
    property int _cameraGen: 0
    property bool _ready: false
    property bool _initialProbeStarted: false
    property bool _statusRefreshing: false
    property bool _cameraTimedOut: false
    property var _sharedListener: null

    QtObject {
        id: life
        property bool alive: true
    }

    // Plasma 6.8 exposes GlobalConfig.globalMuteSources + GlobalService.globalMuteSources();
    // Plasma 6.7 omits them, in which case we iterate SourceModel directly so ALSA micmute LED
    // sync still works everywhere.
    readonly property bool globalMuteApiAvailable: allowGlobalService
        && volumeConfig["globalMuteSources"] !== undefined
        && typeof GlobalService !== "undefined"
        && GlobalService !== null
        && typeof GlobalService.globalMuteSources === "function"

    readonly property var livePreferredSource: (PreferredDevice.source && PreCall.isRealInputSource(PreferredDevice.source))
        ? PreferredDevice.source
        : null

    readonly property var micSources: {
        const rev = _overrideRev;
        if (rev >= 0 && sourcesOverride !== null) {
            const copy = [];
            for (let i = 0; i < sourcesOverride.length; ++i) {
                const e = sourcesOverride[i];
                copy.push(e ? ({
                    name: String(e.name || ""),
                    description: String(e.description || e.name || ""),
                    muted: Boolean(e.muted),
                    isDefault: Boolean(e.isDefault)
                }) : e);
            }
            return copy;
        }
        return _liveSources;
    }

    readonly property bool micAvailable: {
        if (sourcesOverride !== null) {
            return micSources.length > 0;
        }
        return livePreferredSource !== null || micSources.length > 0;
    }

    readonly property string micName: {
        if (sourcesOverride !== null) {
            for (let i = 0; i < micSources.length; ++i) {
                if (micSources[i] && micSources[i].isDefault) {
                    return String(micSources[i].description || micSources[i].name || "");
                }
            }
            return micSources.length > 0 ? String(micSources[0].description || micSources[0].name || "") : "";
        }
        if (livePreferredSource) {
            return String(livePreferredSource.description || livePreferredSource.name || "");
        }
        return micSources.length > 0 ? String(micSources[0].description || micSources[0].name || "") : "";
    }

    readonly property string preferredSourceName: {
        if (sourcesOverride !== null) {
            for (let i = 0; i < micSources.length; ++i) {
                if (micSources[i] && micSources[i].isDefault) {
                    return String(micSources[i].name || "");
                }
            }
            return micSources.length > 0 ? String(micSources[0].name || "") : "";
        }
        return livePreferredSource ? String(livePreferredSource.name || "") : "";
    }

    // True when at least one real microphone can be muted OR Plasma 6.8's globalMuteSources
    // API can persist global mic mute even while no microphone is connected.
    readonly property bool micControllable: sourcesOverride !== null
        ? micSources.length > 0
        : (micAvailable || globalMuteApiAvailable)

    // Honest live state: when real mics exist, claim muted only when every real mic is muted.
    readonly property bool micMuted: {
        const rev = _overrideRev;
        const list = micSources;
        if (rev >= 0 && list.length > 0) {
            return PreCall.allSourcesMuted(list);
        }
        if (sourcesOverride !== null) {
            return false;
        }
        return globalMuteApiAvailable ? Boolean(volumeConfig["globalMuteSources"]) : false;
    }

    readonly property bool volumeMonitorAvailable: micMonitor.available
    readonly property bool volumeMonitorBound: micMonitor.target !== null
    readonly property bool monitorEligible: monitorActive && !micMuted && micAvailable
    readonly property real _rawMicLevel: micLevelOverride >= 0
        ? (monitorActive ? micLevelOverride : 0)
        : (monitorActive ? micMonitor.volume : 0)
    readonly property real micLevel: PreCall.normalizeMicLevel(_rawMicLevel, micMuted)

    readonly property bool cameraDetectionAvailable: camerasOverride !== null ? true : cameraMonitor.detectionAvailable
    readonly property var cameras: camerasOverride !== null ? camerasOverride : _liveCameras
    readonly property int cameraCount: cameras.length
    readonly property int cameraRunningCount: {
        let count = 0;
        for (let i = 0; i < cameras.length; ++i) {
            if (cameras[i] && cameras[i].running) {
                count += 1;
            }
        }
        return count;
    }

    readonly property var killSwitchInfo: PreCall.killSwitchState(micMuted, cameraKilled, micControllable)
    readonly property bool killSwitchActive: killSwitchInfo.active
    readonly property bool killSwitchPartial: killSwitchInfo.partial
    readonly property string killSwitchMode: killSwitchInfo.mode
    readonly property string statusSummary: {
        switch (killSwitchMode) {
        case "all":
            return micControllable
                ? i18nc("@info:status", "Mic muted · Camera blocked")
                : i18nc("@info:status", "Camera blocked");
        case "mic_only":
            return i18nc("@info:status", "Mic muted · Camera available");
        case "camera_only":
            return i18nc("@info:status", "Mic active · Camera blocked");
        default:
            return micControllable
                ? i18nc("@info:status", "Mic and camera available")
                : i18nc("@info:status", "Camera available");
        }
    }
    readonly property var rememberedUnmutedSources: _rememberedUnmutedSources

    function setMonitorActive(on: bool): void {
        monitorActive = Boolean(on);
    }

    function _nodeStateName(stateVal: int): string {
        switch (stateVal) {
        case PipeWireMonitor.NodeState.Running:
            return "running";
        case PipeWireMonitor.NodeState.Idle:
            return "idle";
        case PipeWireMonitor.NodeState.Suspended:
            return "suspended";
        case PipeWireMonitor.NodeState.Creating:
            return "creating";
        default:
            return "error";
        }
    }

    function refreshSources(): void {
        if (!life.alive) {
            return;
        }
        const list = [];
        for (let i = 0; i < sourceRows.count; ++i) {
            const row = sourceRows.objectAt(i);
            if (!row || !row.pulseObject || !PreCall.isRealInputSource(row.pulseObject)) {
                continue;
            }
            list.push({
                name: String(row.pulseObject.name || ""),
                description: String(row.pulseObject.description || row.pulseObject.name || ""),
                muted: Boolean(row.pulseObject.muted),
                isDefault: Boolean(row.pulseObject.default)
            });
        }
        _liveSources = list;
    }

    function refreshCameras(): void {
        if (!life.alive) {
            return;
        }
        const list = [];
        for (let i = 0; i < cameraRows.count; ++i) {
            const row = cameraRows.objectAt(i);
            if (!row) {
                continue;
            }
            const serial = Number(row.objectSerial || 0);
            list.push({
                name: row.name.length > 0 ? row.name : i18nc("@info", "Camera"),
                state: _nodeStateName(row.nodeState),
                running: row.running,
                objectSerial: serial
            });
        }
        _liveCameras = list;
    }

    function _runCommand(command: string, handler): bool {
        if (!life.alive || command.length === 0) {
            return false;
        }
        const token = life;
        const wrapped = (exitCode, stdout) => {
            if (!token || !token.alive) {
                return;
            }
            if (handler) {
                handler(exitCode, stdout);
            }
        };
        if (typeof runExec === "function") {
            runExec(command, wrapped);
            return true;
        }
        if (execService && typeof execService.run === "function") {
            execService.run(command, wrapped);
            return true;
        }
        return false;
    }

    function _errorMessageForCode(code: string, fallbackMessage: string): string {
        switch (code) {
        case "missing_helper":
            return i18nc("@info:status", "Camera kill switch helper is not installed.");
        case "symlink_refused":
            return i18nc("@info:status", "Refused to modify a symlinked WirePlumber configuration path.");
        case "unmanaged_file":
            return i18nc("@info:status", "Existing camera kill switch config is unmanaged; left untouched.");
        case "restart_failed":
            return i18nc("@info:status", "WirePlumber could not be restarted; camera state unchanged.");
        case "timeout":
            return i18nc("@info:status", "Timed out updating the camera kill switch.");
        default:
            return fallbackMessage.length > 0
                ? fallbackMessage
                : i18nc("@info:status", "Could not update the camera kill switch.");
        }
    }

    function _applySharedState(shared): void {
        if (!life.alive || !shared || helperCommandOverride.length > 0 || cameraBusy) {
            return;
        }
        helperAvailable = shared.helperAvailable;
        cameraKilled = shared.cameraKilled;
        activeCameraLinks = shared.activeCameraLinks;
        cameraNote = shared.cameraNote;
        if (shared.loaded && !statusLoaded) {
            statusLoaded = true;
        }
    }

    function _publishSharedState(): void {
        if (helperCommandOverride.length > 0) {
            return;
        }
        PreCall.publishCameraState({
            loaded: statusLoaded,
            helperAvailable: helperAvailable,
            cameraKilled: cameraKilled,
            activeCameraLinks: activeCameraLinks,
            cameraNote: cameraNote
        });
    }

    function _maybeInitialProbe(): void {
        if (!_ready || _initialProbeStarted || !life.alive) {
            return;
        }
        if (!hasRunner) {
            return;
        }
        _initialProbeStarted = true;
        refreshCameraStatus();
    }

    function refreshCameraStatus(): bool {
        if (!life.alive || cameraBusy || _statusRefreshing) {
            return false;
        }
        const cmd = helperCommandOverride.length > 0 ? helperCommandOverride : PreCall.statusCommand();
        const gen = ++_cameraGen;
        _statusRefreshing = true;
        const started = _runCommand(cmd, (exitCode, stdout) => {
            if (gen !== sources._cameraGen) {
                return;
            }
            sources._statusRefreshing = false;
            const parsed = PreCall.parseHelperResult(exitCode, stdout);
            if (parsed.ok) {
                sources.helperAvailable = true;
                sources.cameraKilled = parsed.cameraKilled;
                sources.activeCameraLinks = parsed.activeCameraLinks;
                sources.cameraError = "";
                sources.statusLoaded = true;
                sources._publishSharedState();
            } else {
                if (parsed.code === "missing_helper") {
                    sources.helperAvailable = false;
                }
                sources.cameraError = sources._errorMessageForCode(parsed.code, parsed.message);
            }
        });
        if (!started) {
            _statusRefreshing = false;
        }
        return started;
    }

    function _dispatchCameraKill(killed: bool): bool {
        const cmd = helperCommandOverride.length > 0
            ? helperCommandOverride
            : (killed ? PreCall.enableCommand() : PreCall.disableCommand());
        const gen = ++_cameraGen;
        _statusRefreshing = false;
        _cameraTimedOut = false;
        cameraBusy = true;
        cameraError = "";
        cameraWatchdog.restart();
        const started = _runCommand(cmd, (exitCode, stdout) => {
            if (gen !== sources._cameraGen) {
                // Reconcile if a timed-out helper settled after a newer operation ran.
                if (sources._cameraTimedOut && !sources.cameraBusy) {
                    sources._cameraTimedOut = false;
                    Qt.callLater(sources.refreshCameraStatus);
                }
                return;
            }
            cameraWatchdog.stop();
            sources._cameraTimedOut = false;
            const parsed = PreCall.parseHelperResult(exitCode, stdout);
            if (parsed.ok) {
                sources.helperAvailable = true;
                sources.cameraKilled = parsed.cameraKilled;
                sources.activeCameraLinks = parsed.activeCameraLinks;
                sources.cameraNote = parsed.note;
                sources.cameraError = "";
                sources.statusLoaded = true;
                sources._publishSharedState();
            } else {
                if (parsed.code === "missing_helper") {
                    sources.helperAvailable = false;
                }
                sources.cameraError = sources._errorMessageForCode(parsed.code, parsed.message);
            }
            // Publish updated cameraKilled/cameraError before clearing cameraBusy so synchronous
            // onCameraBusyChanged drains (e.g. queued kill-switch toggles) read the completed state.
            sources.cameraBusy = false;
        });
        if (!started) {
            cameraWatchdog.stop();
            cameraError = i18nc("@info:status", "Camera kill switch runner is unavailable.");
            cameraBusy = false;
            return false;
        }
        return true;
    }

    function setCameraKilled(killed: bool): bool {
        if (!life.alive || cameraBusy) {
            return false;
        }
        return _dispatchCameraKill(killed);
    }

    function toggleCameraKill(): bool {
        return setCameraKilled(!cameraKilled);
    }

    function setGlobalMicMuted(muted: bool): void {
        if (!life.alive) {
            return;
        }
        const wantMuted = Boolean(muted);
        if (sourcesOverride !== null) {
            const plan = PreCall.planGlobalMicMute(
                sourcesOverride,
                wantMuted,
                _rememberedUnmutedSources,
                preferredSourceName
            );
            const byName = {};
            for (let i = 0; i < plan.updates.length; ++i) {
                byName[plan.updates[i].name] = plan.updates[i].muted;
            }
            for (let j = 0; j < sourcesOverride.length; ++j) {
                const entry = sourcesOverride[j];
                if (entry && Object.prototype.hasOwnProperty.call(byName, String(entry.name || ""))) {
                    entry.muted = byName[String(entry.name)];
                }
            }
            _rememberedUnmutedSources = plan.remembered;
            _overrideRev += 1;
            return;
        }

        const plan = PreCall.planGlobalMicMute(
            _liveSources,
            wantMuted,
            _rememberedUnmutedSources,
            preferredSourceName
        );
        // Primary (Plasma 6.8): keep Plasma's global mic mute shortcut, OSD, and hotplug-mute
        // guard synchronized whenever GlobalConfig.globalMuteSources differs from the target.
        if (globalMuteApiAvailable && Boolean(volumeConfig["globalMuteSources"]) !== wantMuted) {
            GlobalService.globalMuteSources();
            _rememberedUnmutedSources = wantMuted ? plan.remembered : [];
            if (wantMuted) {
                for (let i = 0; i < sourceRows.count; ++i) {
                    const row = sourceRows.objectAt(i);
                    if (row && row.pulseObject && PreCall.isRealInputSource(row.pulseObject) && !row.pulseObject.muted) {
                        row.pulseObject.muted = true;
                    }
                }
            }
            Qt.callLater(refreshSources);
            return;
        }

        // Fallback (Plasma 6.7 or already-matching GlobalConfig): apply directly across every
        // real PulseObject in SourceModel so PipeWire-Pulse -> WirePlumber -> ALSA Capture Switch
        // updates the hardware micmute LED reliably.
        const updatesByName = {};
        for (let k = 0; k < plan.updates.length; ++k) {
            updatesByName[plan.updates[k].name] = plan.updates[k].muted;
        }
        for (let m = 0; m < sourceRows.count; ++m) {
            const row = sourceRows.objectAt(m);
            if (!row || !row.pulseObject || !PreCall.isRealInputSource(row.pulseObject)) {
                continue;
            }
            const name = String(row.pulseObject.name || "");
            if (Object.prototype.hasOwnProperty.call(updatesByName, name)) {
                row.pulseObject.muted = updatesByName[name];
            }
        }
        _rememberedUnmutedSources = plan.remembered;
        Qt.callLater(refreshSources);
    }

    function toggleGlobalMicMute(): void {
        setGlobalMicMuted(!micMuted);
    }

    function setKillSwitch(on: bool): bool {
        if (!life.alive || cameraBusy) {
            return false;
        }
        if (!hasRunner) {
            cameraError = i18nc("@info:status", "Camera kill switch runner is unavailable.");
            return false;
        }
        const want = Boolean(on);
        setGlobalMicMuted(want);
        return setCameraKilled(want);
    }

    function toggleKillSwitch(): bool {
        return setKillSwitch(PreCall.nextKillSwitchTarget(micMuted, cameraKilled, micControllable));
    }

    // Authoritative global toggle: probes live on-disk camera kill-switch status first so
    // multi-bar widgets and external CLI invocations never toggle against stale cached state.
    function refreshAndToggleKillSwitch(): bool {
        if (!life.alive || cameraBusy) {
            return false;
        }
        if (!hasRunner) {
            cameraError = i18nc("@info:status", "Camera kill switch runner is unavailable.");
            return false;
        }
        const statusCmd = helperCommandOverride.length > 0 ? helperCommandOverride : PreCall.statusCommand();
        const gen = ++_cameraGen;
        _statusRefreshing = false;
        _cameraTimedOut = false;
        cameraBusy = true;
        cameraError = "";
        cameraWatchdog.restart();
        const started = _runCommand(statusCmd, (exitCode, stdout) => {
            if (gen !== sources._cameraGen) {
                return;
            }
            const parsed = PreCall.parseHelperResult(exitCode, stdout);
            if (!parsed.ok) {
                cameraWatchdog.stop();
                sources._cameraTimedOut = false;
                if (parsed.code === "missing_helper") {
                    sources.helperAvailable = false;
                }
                sources.cameraError = sources._errorMessageForCode(parsed.code, parsed.message);
                sources.cameraBusy = false;
                return;
            }
            sources.helperAvailable = true;
            sources.cameraKilled = parsed.cameraKilled;
            sources.activeCameraLinks = parsed.activeCameraLinks;
            sources.statusLoaded = true;
            sources._publishSharedState();
            const want = PreCall.nextKillSwitchTarget(sources.micMuted, parsed.cameraKilled, sources.micControllable);
            sources.setGlobalMicMuted(want);
            sources._dispatchCameraKill(want);
        });
        if (!started) {
            cameraWatchdog.stop();
            cameraError = i18nc("@info:status", "Camera kill switch runner is unavailable.");
            cameraBusy = false;
            return false;
        }
        return true;
    }

    onExecServiceChanged: _maybeInitialProbe()
    onRunExecChanged: _maybeInitialProbe()
    onMonitorActiveChanged: {
        if (monitorActive && _ready) {
            refreshCameraStatus();
        }
    }

    Component.onCompleted: {
        refreshSources();
        refreshCameras();
        if (helperCommandOverride.length === 0) {
            _sharedListener = shared => sources._applySharedState(shared);
            PreCall.subscribeCameraState(_sharedListener);
            const existing = PreCall.getSharedCameraState();
            if (existing) {
                _applySharedState(existing);
            }
        }
        // Defer initial exec probe past sibling Component.onCompleted so Exec.qml's
        // P5Support.DataSource has already applied its connectedSources: [] binding.
        Qt.callLater(() => {
            if (!life.alive) {
                return;
            }
            sources._ready = true;
            sources._maybeInitialProbe();
        });
    }

    Component.onDestruction: {
        cameraWatchdog.stop();
        if (_sharedListener) {
            PreCall.unsubscribeCameraState(_sharedListener);
            _sharedListener = null;
        }
        life.alive = false;
        ++_cameraGen;
    }

    Timer {
        id: cameraWatchdog
        interval: Math.max(50, sources.watchdogTimeoutMs)
        repeat: false
        onTriggered: {
            if (!life.alive || !sources.cameraBusy) {
                return;
            }
            // Keep _cameraGen intact so the still-running helper reconciles cameraKilled
            // when it finishes instead of discarding authoritative state.
            sources._cameraTimedOut = true;
            sources.cameraError = sources._errorMessageForCode("timeout", "");
            sources.cameraBusy = false;
        }
    }

    GlobalConfig {
        id: volumeConfig
    }

    VolumeMonitor {
        id: micMonitor
        objectName: "precall-volume-monitor"
        // Bind ONLY while PreCallPage is visible and the microphone is live; reset to null
        // immediately on close or mute so no background PipeWire peak stream remains open.
        target: sources.monitorActive && !sources.micMuted && sources.livePreferredSource !== null
            ? sources.livePreferredSource
            : null
    }

    PulseObjectFilterModel {
        id: filteredSources
        filterOutInactiveDevices: true
        sourceModel: SourceModel {}
    }

    Instantiator {
        id: sourceRows
        model: filteredSources
        delegate: QtObject {
            required property var model
            readonly property var pulseObject: model.PulseObject
            readonly property bool muted: Boolean(model.Muted)
            readonly property string name: String(model.Name || "")
            readonly property string description: String(model.Description || "")
            onMutedChanged: Qt.callLater(sources.refreshSources)
            onNameChanged: Qt.callLater(sources.refreshSources)
            onDescriptionChanged: Qt.callLater(sources.refreshSources)
        }
        onObjectAdded: Qt.callLater(sources.refreshSources)
        onObjectRemoved: Qt.callLater(sources.refreshSources)
    }

    PipeWireMonitor.MediaMonitor {
        id: cameraMonitor
        role: PipeWireMonitor.MediaRole.Camera
    }

    Instantiator {
        id: cameraRows
        model: cameraMonitor
        delegate: QtObject {
            required property var model
            required property string display
            readonly property string name: String(display || "")
            readonly property int nodeState: Number(model.state)
            readonly property bool running: model.state === PipeWireMonitor.NodeState.Running
            readonly property real objectSerial: Number(model.objectSerial || 0)
            onNameChanged: Qt.callLater(sources.refreshCameras)
            onNodeStateChanged: Qt.callLater(sources.refreshCameras)
            onObjectSerialChanged: Qt.callLater(sources.refreshCameras)
        }
        onObjectAdded: Qt.callLater(sources.refreshCameras)
        onObjectRemoved: Qt.callLater(sources.refreshCameras)
    }
}
