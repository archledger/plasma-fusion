// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.workspace.dbus as DBus

import "../components/FusionConfigWrite.js" as ConfigWrite

// Tablet posture policies of quick settings (TABLET 3.3 and 4.6):
//
// - Keyboard policy (`keyboardPolicy`): KWin's `[Wayland] InputMethod` per posture. "tablet" (the
//   default): the Plasma keyboard in tablet posture, none on the laptop (the process stops);
//   "touch": always (KWin shows it on a touch or pen tap); "never": none. Written (with
//   plasma-fusion-config-write, so KWin is told) only when the value differs;
//   `VirtualKeyboardMode` is never written (it pops an OSD each time, F13).
// - The on-screen keyboard's state from KWin (org.kde.kwin.VirtualKeyboard on /VirtualKeyboard):
//   `oskAvailable`, `oskVisible`; `toggleOsk()` shows it now or hides it.
// - Gesture lock (TABLET2 G1): plasmafusionrc [Tablet] GestureLock; the navigation effect then holds
//   back a swipe from the bottom edge unless it follows a held-back one within 1.5 s.
// - Rotation lock (F14, T19): lock = the current rotation kept and auto-rotation never; unlock =
//   auto-rotation in tablet mode and the normal rotation. Leaving tablet mode while locked turns
//   the screen back to normal and keeps the lock. State in plasmafusionrc [Tablet] RotationLocked.
// - Posture settings (TABLET2 P0, N1), written in tablet posture only where the user has no value,
//   recorded in plasmafusionrc [Tablet] PostureWritten and removed again in laptop posture unless
//   the user changed them meanwhile:
//   - Power button: a press turns the screen off and locks it first, as on a phone or tablet:
//     PowerDevil's own defaults for touch devices (powerdevilrc [<profile>][SuspendAndShutdown]
//     PowerButtonAction 128 "toggle screen on/off", [<profile>][Display] LockBeforeTurnOffDisplay
//     true); the laptop keeps Plasma's logout prompt.
//   - Touch edge: kwinrc [ScreenEdges] TouchTarget 20 (KWin's 8 px is 1.6 mm; iOS ~19, GNOME 20,
//     Android 26 px). KWin keeps every touch that starts in the zone, so in laptop posture, where an
//     auto-hidden dock also reserves the bottom edge, its 8 px stay.
// - Tablet mode setting (3.2): kwinrc [Input] TabletMode auto / on / off.
// - Full-screen apps (4.2, 4.9): the tablet script's global WindowMode, fullscreen / windowed,
//   written and applied through its shortcut.
//
// Everything runs inside the session (kscreen-doctor needs the session's display).
Item {
    id: policy

    property bool tablet: false
    // KWin has told the posture (FusionTablet.fromKWin): nothing is written before.
    property bool postureKnown: true
    property string keyboardPolicy: "tablet"
    // Name of the screen quick settings sits on (the rotation lock's fallback output).
    property string screenName: ""
    // Only one quick settings widget (the leader, main.qml) writes the posture's settings by itself;
    // what the user changes here is written by the widget they use. Taking over writes them again
    // (both writes are idempotent).
    property bool leader: true
    onLeaderChanged: {
        if (leader) {
            Qt.callLater(applyKeyboard);
            Qt.callLater(applyPostureSettings);
        }
    }

    // plasma-keyboard's desktop file as KWin names it: the first in the system data directories
    // (XDG_DATA_DIRS; /usr/share on Fedora, the system profile on NixOS), found at start.
    property string oskDesktop: "/usr/share/applications/org.kde.plasma.keyboard.desktop"
    property bool oskInstalled: false
    property bool oskManualOverride: false
    property bool oskPendingActivate: false
    property bool _oskDesktopProbed: false
    property bool _oskDbusProbed: false
    property bool _oskForceActivateSent: false
    readonly property bool oskReady: _oskDesktopProbed && _oskDbusProbed
    readonly property bool oskCanToggle: oskAvailable || oskInstalled
    readonly property var life: QtObject { property bool alive: true }
    Component.onDestruction: life.alive = false
    readonly property string findOskScript: "IFS=:; for d in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do "
        + "f=$d/applications/org.kde.plasma.keyboard.desktop; "
        + "case $d in /*) [ -f \"$f\" ] && { echo \"$f\"; exit 0; } ;; esac; done"

    // ---- Commands
    function quote(value: string): string {
        return "'" + value.replace(/'/g, "'\\''") + "'";
    }
    // Each call runs and gets its own answer, also when the same command is already running (the
    // start-up reads WindowMode and TabletMode twice): Exec.qml.
    function run(command: string, handler) {
        commands.run(command, handler);
    }
    Exec {
        id: commands
    }

    // ---- Keyboard policy
    property bool inputMethodKnown: false
    property string inputMethod: ""
    property bool _inputMethodWriting: false
    property bool _inputMethodDirty: false
    property string _desiredInputMethod: ""
    property bool _inputMethodRefreshAfter: false

    function writeInputMethod(want: string, refreshAfter: bool): void {
        inputMethod = want;
        _desiredInputMethod = want;
        _inputMethodRefreshAfter = _inputMethodRefreshAfter || refreshAfter;
        if (_inputMethodWriting) {
            _inputMethodDirty = true;
            return;
        }
        _flushInputMethodWrite();
    }

    function _flushInputMethodWrite(): void {
        if (!life.alive || !policy) {
            _inputMethodWriting = false;
            _inputMethodDirty = false;
            _inputMethodRefreshAfter = false;
            return;
        }
        const want = _desiredInputMethod;
        const shouldRefresh = _inputMethodRefreshAfter;
        _inputMethodWriting = true;
        _inputMethodDirty = false;
        _inputMethodRefreshAfter = false;
        const token = life;
        run(ConfigWrite.command(["--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod", want]), () => {
            if (!token.alive || !policy) {
                return;
            }
            policy._inputMethodWriting = false;
            if (policy._inputMethodDirty) {
                policy._flushInputMethodWrite();
                return;
            }
            if (shouldRefresh) {
                policy.refreshOsk();
            }
        });
    }

    function wantedInputMethod(): string {
        switch (keyboardPolicy) {
        case "never":
            return "";
        case "touch":
            return oskDesktop;
        default:
            return tablet ? oskDesktop : "";
        }
    }
    function applyKeyboard() {
        if (!leader || !inputMethodKnown || !postureKnown || oskManualOverride) {
            return;
        }
        const want = wantedInputMethod();
        if (want === inputMethod) {
            return;
        }
        console.info("quicksettings: keyboard policy " + keyboardPolicy + ", " + (tablet ? "tablet" : "laptop")
                     + ": InputMethod " + (want === "" ? "off" : "plasma-keyboard"));
        writeInputMethod(want, false);
    }
    onKeyboardPolicyChanged: {
        if (oskManualOverride || oskPendingActivate) {
            restoreKeyboardPolicy();
        } else {
            oskActivateTimer.stop();
            oskRestoreTimer.stop();
        }
        Qt.callLater(applyKeyboard);
    }
    onPostureKnownChanged: {
        Qt.callLater(applyKeyboard);
        Qt.callLater(applyPostureSettings);
    }

    // ---- Posture settings (power button, touch edge)
    // One shell run per posture change, under a lock: a quick fold and unfold cannot interleave two
    // runs' reads and writes (private session pb1: fold, unfold, fold 1 s apart).
    readonly property string postureScript: [
        "exec 9>\"${XDG_RUNTIME_DIR:-/tmp}/plasma-fusion-posture.lock\" && flock 9",
        "f=powerdevilrc; r=plasmafusionrc",
        "rec=$(kreadconfig6 --file $r --group Tablet --key PostureWritten)",
        "if [ \"$1\" = tablet ]; then",
        "  for p in AC Battery LowBattery; do",
        "    if [ -z \"$(kreadconfig6 --file $f --group $p --group SuspendAndShutdown --key PowerButtonAction)\" ]; then",
        "      kwriteconfig6 --file $f --group $p --group SuspendAndShutdown --key PowerButtonAction 128; rec=\"$rec $p/button\"; fi",
        "    if [ -z \"$(kreadconfig6 --file $f --group $p --group Display --key LockBeforeTurnOffDisplay)\" ]; then",
        "      kwriteconfig6 --file $f --group $p --group Display --key LockBeforeTurnOffDisplay true; rec=\"$rec $p/lock\"; fi",
        "  done",
        "  if [ -z \"$(kreadconfig6 --file kwinrc --group ScreenEdges --key TouchTarget)\" ]; then",
        "    " + ConfigWrite.command(["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "20"])
            + "; rec=\"$rec edge\"; fi",
        "  kwriteconfig6 --file $r --group Tablet --key PostureWritten \"$(echo $rec)\"",
        "else",
        "  for e in $rec; do p=${e%/*}",
        "    case $e in",
        "    */button) [ \"$(kreadconfig6 --file $f --group $p --group SuspendAndShutdown --key PowerButtonAction)\" = 128 ] &&",
        "      kwriteconfig6 --file $f --group $p --group SuspendAndShutdown --key PowerButtonAction --delete ;;",
        "    */lock) [ \"$(kreadconfig6 --file $f --group $p --group Display --key LockBeforeTurnOffDisplay)\" = true ] &&",
        "      kwriteconfig6 --file $f --group $p --group Display --key LockBeforeTurnOffDisplay --delete ;;",
        "    edge) [ \"$(kreadconfig6 --file kwinrc --group ScreenEdges --key TouchTarget)\" = 20 ] &&",
        "      " + ConfigWrite.command(["--file", "kwinrc", "--group", "ScreenEdges", "--key", "TouchTarget", "--delete"])
            + " ;;",
        "    esac",
        "  done",
        "  [ -z \"$rec\" ] || kwriteconfig6 --file $r --group Tablet --key PostureWritten --delete",
        "fi",
        "echo \"$1: $(echo $rec)\""
    ].join("\n")
    property string postureApplied: ""
    function applyPostureSettings() {
        if (!leader || !postureKnown) {
            return;
        }
        const want = tablet ? "tablet" : "laptop";
        if (want === postureApplied) {
            return;
        }
        postureApplied = want;
        run("bash -c " + quote(postureScript) + " posture-settings " + want, (code, out) => {
            console.info("quicksettings: posture settings " + out.trim() + " (exit " + code + ")");
            // PowerDevil reads its profiles again (it may not run in a test session).
            DBus.SessionBus.asyncCall({
                "service": "org.kde.Solid.PowerManagement",
                "path": "/org/kde/Solid/PowerManagement",
                "iface": "org.kde.Solid.PowerManagement",
                "member": "refreshStatus",
                "arguments": []
            }, () => {}, () => {});
        });
        applyOverview(want === "tablet");
    }

    // KWin's Overview (TABLET2 G1, decision 8): its three-finger touchscreen swipe is built in, a
    // second app switcher next to the navigation effect's, so in tablet posture it is unloaded while
    // the navigation effect runs, and loaded again on the laptop (unless kwinrc turns it off).
    function kwinEffects(member: string, name: string, done) {
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/Effects",
            "iface": "org.kde.kwin.Effects",
            "member": member,
            "arguments": [new DBus.string(name)],
            "signature": "(s)"
        }, reply => {
            if (policy && done) {
                done(reply.value === true);
            }
        }, () => {});
    }
    function applyOverview(tabletPosture: bool) {
        if (tabletPosture) {
            kwinEffects("isEffectLoaded", "plasmafusion_navigation", loaded => {
                if (loaded) {
                    console.info("quicksettings: tablet posture: KWin Overview unloaded (the navigation effect switches apps)");
                    kwinEffects("unloadEffect", "overview", null);
                }
            });
        } else {
            run("kreadconfig6 --file kwinrc --group Plugins --key overviewEnabled", (code, out) => {
                if (out.trim() !== "false") {
                    kwinEffects("loadEffect", "overview", null);
                }
            });
        }
    }

    // ---- On-screen keyboard state (KWin)
    // Plasma's D-Bus module calls a reply handler whenever the reply comes (plasma-workspace 6.7.5
    // DBusConnection::asyncCall), also after this widget is gone: a panel removed while the call
    // was out, as an import does right after its Apply changed the keyboard policy and KWin
    // announced the keyboard. Its ids are null then, so the handlers check `policy` first.
    property bool oskAvailable: false
    property bool oskVisible: false
    property bool oskActive: false
    function refreshOsk() {
        const token = life;
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/VirtualKeyboard",
            "iface": "org.freedesktop.DBus.Properties",
            "member": "GetAll",
            "arguments": [new DBus.string("org.kde.kwin.VirtualKeyboard")],
            "signature": "(s)"
        }, reply => {
            if (!token.alive || !policy) {
                return;
            }
            policy._oskDbusProbed = true;
            const props = reply.value;
            if (props) {
                const wasVisible = policy.oskVisible;
                policy.oskAvailable = props.available === true;
                policy.oskVisible = props.visible === true;
                policy.oskActive = props.active === true;
                if (policy.oskPendingActivate && policy.oskVisible) {
                    policy.oskPendingActivate = false;
                    policy._oskForceActivateSent = false;
                    oskActivateTimer.stop();
                } else if (policy.oskPendingActivate && policy.oskAvailable && !policy._oskForceActivateSent) {
                    policy._oskForceActivateSent = true;
                    oskActivateTimer.restart();
                    policy.forceActivateOsk();
                } else if (policy.oskManualOverride && !policy.oskPendingActivate && wasVisible && !policy.oskVisible) {
                    oskRestoreTimer.restart();
                }
            }
        }, () => {
            if (token.alive && policy) {
                policy._oskDbusProbed = true;
            }
        });
    }
    Timer {
        id: oskActivateTimer
        interval: 4000
        onTriggered: {
            if (policy.oskPendingActivate) {
                policy.restoreKeyboardPolicy();
            }
        }
    }
    Timer {
        id: oskRestoreTimer
        interval: 450
        onTriggered: {
            if (policy.oskManualOverride && !policy.oskVisible && !policy.oskPendingActivate) {
                policy.restoreKeyboardPolicy();
            }
        }
    }
    function restoreKeyboardPolicy(): void {
        const hadOverride = oskManualOverride || oskPendingActivate;
        oskManualOverride = false;
        oskPendingActivate = false;
        _oskForceActivateSent = false;
        oskActivateTimer.stop();
        oskRestoreTimer.stop();
        if (leader && inputMethodKnown && postureKnown) {
            applyKeyboard();
        } else if (hadOverride && postureKnown) {
            const want = wantedInputMethod();
            if (want !== inputMethod) {
                writeInputMethod(want, false);
            }
        }
    }
    function forceActivateOsk(): void {
        const token = life;
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/VirtualKeyboard",
            "iface": "org.kde.kwin.VirtualKeyboard",
            "member": "forceActivate",
            "arguments": []
        }, () => {
            if (token.alive && policy) {
                policy.refreshOsk();
            }
        }, () => {
            if (token.alive && policy && (policy.oskPendingActivate || policy.oskManualOverride)) {
                policy.restoreKeyboardPolicy();
            }
        });
    }
    DBus.SignalWatcher {
        busType: DBus.BusType.Session
        service: "org.kde.KWin"
        path: "/VirtualKeyboard"
        iface: "org.kde.kwin.VirtualKeyboard"
        function dbusavailableChanged() {
            policy.refreshOsk();
        }
        function dbusvisibleChanged() {
            policy.refreshOsk();
        }
        function dbusactiveChanged() {
            policy.refreshOsk();
        }
        function dbusenabledChanged() {
            policy.refreshOsk();
        }
        // KWin's other signals on this interface; without a handler the watcher logs a warning for
        // each (about a thousand a day in tablet use, field log 2026-10-02).
        function dbusactiveClientSupportsTextInputChanged() {
        }
        function dbusmodeChanged() {
        }
    }
    function setOskProperty(name: string, value: bool) {
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/VirtualKeyboard",
            "iface": "org.freedesktop.DBus.Properties",
            "member": "Set",
            // (a plain boolean in the variant: a DBus.bool inside one cannot be marshalled)
            "arguments": [new DBus.string("org.kde.kwin.VirtualKeyboard"), new DBus.string(name), new DBus.variant(value)],
            "signature": "(ssv)"
        }, () => {
            if (policy) {
                policy.refreshOsk();
            }
        }, error => console.warn("quicksettings: on-screen keyboard " + name + " not set: " + error));
    }
    // Shows the keyboard now (also without a text field), or hides it (TABLET 4.3).
    // In laptop posture with keyboardPolicy="tablet" or "never", plasma-keyboard is stopped
    // (oskAvailable === false): temporarily enable kwinrc [Wayland] InputMethod for this manual
    // session (never touching VirtualKeyboardMode, which pops an OSD) and restore once dismissed.
    function toggleOsk() {
        if (oskVisible) {
            oskPendingActivate = false;
            _oskForceActivateSent = false;
            oskActivateTimer.stop();
            setOskProperty("active", false);
            if (oskManualOverride) {
                oskRestoreTimer.restart();
            }
            return;
        }
        if (oskPendingActivate) {
            restoreKeyboardPolicy();
            return;
        }
        if (oskAvailable) {
            oskRestoreTimer.stop();
            forceActivateOsk();
            return;
        }
        if (!oskInstalled || oskDesktop === "") {
            return;
        }
        oskRestoreTimer.stop();
        oskManualOverride = true;
        oskPendingActivate = true;
        _oskForceActivateSent = false;
        oskActivateTimer.restart();
        writeInputMethod(oskDesktop, true);
    }

    // ---- Gesture lock (TABLET2 G1): plasmafusionrc [Tablet] GestureLock, which the navigation
    // effect follows live: a swipe from the bottom edge then needs a second swipe within 1.5 s.
    property bool gestureLocked: false
    function setGestureLocked(lock: bool) {
        gestureLocked = lock;
        console.info("quicksettings: gesture lock " + (lock ? "on" : "off"));
        run(ConfigWrite.command(["--file", "plasmafusionrc", "--group", "Tablet", "--key", "GestureLock", lock ? "true" : "false"]));
    }

    // ---- Rotation lock
    property bool rotationLocked: false
    // The built-in output and its rotation, from kscreen-doctor -j.
    function withOutput(callback) {
        run("kscreen-doctor -j", (code, out) => {
            let name = "", rotation = 1, policyValue = -1;
            try {
                const outputs = JSON.parse(out).outputs || [];
                const enabled = outputs.filter(o => o.enabled !== false);
                const internal = enabled.find(o => /^(eDP|LVDS|DSI)/.test(String(o.name)))
                    || enabled.find(o => String(o.name) === policy.screenName) || enabled[0];
                if (internal) {
                    name = String(internal.name);
                    rotation = Number(internal.rotation) || 1;
                    policyValue = internal.autoRotatePolicy !== undefined ? Number(internal.autoRotatePolicy) : -1;
                }
            } catch (e) {
                console.info("quicksettings: kscreen-doctor -j unreadable (exit " + code + ")");
            }
            callback(name, rotation, policyValue);
        });
    }
    function rotationName(value: int): string {
        switch (value) {
        case 2:
            return "left";
        case 4:
            return "inverted";
        case 8:
            return "right";
        default:
            return "normal";
        }
    }
    function setRotationLocked(lock: bool) {
        withOutput((name, rotation) => {
            if (name === "") {
                return;
            }
            const o = "output." + name;
            const command = lock
                ? "kscreen-doctor " + quote(o + ".rotation." + rotationName(rotation)) + " " + quote(o + ".autoRotatePolicy.never")
                : "kscreen-doctor " + quote(o + ".autoRotatePolicy.inTabletMode") + " " + quote(o + ".rotation.normal");
            console.info("quicksettings: rotation " + (lock ? "locked at " + rotationName(rotation) : "unlocked") + " on " + name);
            run(command, (code, out) => {
                if (code !== 0) {
                    console.info("quicksettings: kscreen-doctor exit " + code + " for the rotation " + (lock ? "lock" : "unlock"));
                }
            });
            policy.rotationLocked = lock;
            run("kwriteconfig6 --file plasmafusionrc --group Tablet --key RotationLocked " + (lock ? "true" : "false"));
        });
    }
    // Leaving tablet mode while locked: back to the normal rotation, lock kept (so the laptop is
    // landscape and the next tablet session starts in landscape).
    onTabletChanged: {
        if (tablet && (oskManualOverride || oskPendingActivate)) {
            restoreKeyboardPolicy();
        }
        Qt.callLater(applyKeyboard);
        Qt.callLater(applyPostureSettings);
        if (leader && !tablet) {
            // The lock may have been set from another screen's quick settings: KWin's policy for
            // the output says (0 never = locked), else this widget's own state.
            withOutput((name, rotation, policyValue) => {
                const locked = policyValue >= 0 ? policyValue === 0 : policy.rotationLocked;
                if (locked && name !== "" && rotation !== 1) {
                    console.info("quicksettings: tablet mode ended with the rotation locked: " + name + " back to normal");
                    run("kscreen-doctor " + quote("output." + name + ".rotation.normal"), () => {});
                }
            });
        }
    }
    // The lock as KWin has it (autoRotatePolicy 0 never, 1 in tablet mode, 2 always), checked
    // when the sheet opens in tablet mode; outputs without the capability do not report it.
    function checkRotationLock() {
        withOutput((name, rotation, policyValue) => {
            if (policyValue >= 0) {
                policy.rotationLocked = policyValue === 0;
            }
        });
    }

    // ---- Tablet mode setting
    property string tabletModeSetting: "auto"
    function setTabletMode(value: string) {
        tabletModeSetting = value;
        console.info("quicksettings: tablet mode setting " + value);
        run(ConfigWrite.command(["--file", "kwinrc", "--group", "Input", "--key", "TabletMode", value]));
    }
    function cycleTabletMode() {
        const order = ["auto", "on", "off"];
        setTabletMode(order[(order.indexOf(tabletModeSetting) + 1) % order.length]);
    }

    // ---- Full-screen apps (the tablet script's WindowMode)
    property string windowMode: "fullscreen"
    function setWindowMode(mode: string) {
        windowMode = mode;
        console.info("quicksettings: full-screen apps " + (mode === "fullscreen" ? "on" : "off"));
        run(ConfigWrite.command(["--file", "kwinrc", "--group", "Script-plasmafusion-tablet", "--key", "WindowMode", mode]), () => {
            DBus.SessionBus.asyncCall({
                "service": "org.kde.kglobalaccel",
                "path": "/component/kwin",
                "iface": "org.kde.kglobalaccel.Component",
                "member": "invokeShortcut",
                "arguments": [new DBus.string("Plasma Fusion: Tablet Window Mode")],
                "signature": "(s)"
            }, () => {}, () => {});
        });
    }

    // The settings other tools may have changed (System Settings, kwriteconfig6), read again
    // whenever the sheet opens.
    function refresh() {
        run("kreadconfig6 --file kwinrc --group Script-plasmafusion-tablet --key WindowMode --default fullscreen", (code, out) => {
            policy.windowMode = out.trim() === "windowed" ? "windowed" : "fullscreen";
        });
        run("kreadconfig6 --file kwinrc --group Input --key TabletMode --default auto", (code, out) => {
            const value = out.trim();
            policy.tabletModeSetting = ["on", "off"].indexOf(value) >= 0 ? value : "auto";
        });
        refreshOsk();
    }

    Component.onCompleted: {
        run("kreadconfig6 --file kwinrc --group Script-plasmafusion-tablet --key WindowMode --default fullscreen", (code, out) => {
            policy.windowMode = out.trim() === "windowed" ? "windowed" : "fullscreen";
        });
        run("sh -c " + quote(findOskScript), (found, path) => {
            if (!policy) {
                return;
            }
            const trimmed = path.trim();
            policy.oskInstalled = trimmed !== "";
            if (trimmed !== "") {
                policy.oskDesktop = trimmed;
            }
            policy._oskDesktopProbed = true;
            run("kreadconfig6 --file kwinrc --group Wayland --key InputMethod", (code, out) => {
                if (!policy) {
                    return;
                }
                if (!policy.oskManualOverride && !policy._inputMethodWriting && !policy._inputMethodDirty) {
                    policy.inputMethod = out.trim();
                }
                policy.inputMethodKnown = true;
                policy.applyKeyboard();
            });
        });
        run("kreadconfig6 --file kwinrc --group Input --key TabletMode --default auto", (code, out) => {
            const value = out.trim();
            policy.tabletModeSetting = ["on", "off"].indexOf(value) >= 0 ? value : "auto";
        });
        run("kreadconfig6 --file plasmafusionrc --group Tablet --key RotationLocked --default false", (code, out) => {
            policy.rotationLocked = out.trim() === "true";
        });
        run("kreadconfig6 --file plasmafusionrc --group Tablet --key GestureLock --default false", (code, out) => {
            policy.gestureLocked = out.trim() === "true";
        });
        refreshOsk();
    }
}
