// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.plasma.workspace.dbus as DBus

import "../components/FusionConfigWrite.js" as ConfigWrite
import "../../code/accessibility.js" as A11y

// Accessibility & Bedside Grayscale service for Quick Settings:
// - Bedside grayscale via KWin's colorblindnesscorrection effect (Mode=3 Monochrome, Intensity=1.0),
//   preserving any active Protanopia/Deuteranopia/Tritanopia filter when toggled off.
// - High contrast via PlasmaFusionHighContrast + best-effort GTK portal contrast sync.
// - Reduce motion via kdeglobals [KDE] AnimationDurationFactor (restoring previous factor).
// - Large text via +3 pt scaling of kdeglobals [General] font, menuFont and toolBarFont.
//
// Zero passive polling: probes once at completion (or when exec attaches) and whenever `active`
// becomes true. All watched KConfig writes go through FusionConfigWrite.js so KConfigWatcher
// notifications are reliably delivered.
Item {
    id: service

    property var exec: null
    // Bound to popupOpen && page === "accessibility" by the owner.
    property bool active: false

    property bool grayscaleSupported: false
    property bool grayscaleActive: false
    property bool highContrastActive: false
    property bool reduceMotionActive: false
    property bool largeTextActive: false
    property bool busy: false

    readonly property bool anyActive: grayscaleActive || highContrastActive || reduceMotionActive || largeTextActive

    // Internal cached state from the latest D-Bus and config probes.
    property bool _effectLoaded: false
    property string _kwinMode: ""
    property string _kwinIntensity: ""
    property bool _configProbed: false
    property int _refreshGen: 0

    // Independent lifetime token checked in every async D-Bus and exec callback.
    QtObject {
        id: life
        property bool alive: true
    }

    Component.onDestruction: {
        life.alive = false;
        ++_refreshGen;
    }

    readonly property string probeCommand: [
        "printf 'mode=%s\\n' \"$(kreadconfig6 --file kwinrc --group Effect-colorblindnesscorrection --key Mode --default 0)\"",
        "printf 'intensity=%s\\n' \"$(kreadconfig6 --file kwinrc --group Effect-colorblindnesscorrection --key Intensity --default 1)\"",
        "printf 'prevLoaded=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessLoaded)\"",
        "printf 'prevMode=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessMode)\"",
        "printf 'prevIntensity=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessIntensity)\"",
        "printf 'colorScheme=%s\\n' \"$(kreadconfig6 --file kdeglobals --group General --key ColorScheme)\"",
        "printf 'prevColorScheme=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousColorScheme)\"",
        "printf 'lookAndFeel=%s\\n' \"$(kreadconfig6 --file kdeglobals --group KDE --key LookAndFeelPackage)\"",
        "printf 'animFactor=%s\\n' \"$(kreadconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor)\"",
        "printf 'prevAnimFactor=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Motion --key PreviousAnimationDurationFactor)\"",
        "printf 'font=%s\\n' \"$(kreadconfig6 --file kdeglobals --group General --key font)\"",
        "printf 'menuFont=%s\\n' \"$(kreadconfig6 --file kdeglobals --group General --key menuFont)\"",
        "printf 'toolBarFont=%s\\n' \"$(kreadconfig6 --file kdeglobals --group General --key toolBarFont)\"",
        "printf 'prevFont=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousFont)\"",
        "printf 'prevMenuFont=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousMenuFont)\"",
        "printf 'prevToolBarFont=%s\\n' \"$(kreadconfig6 --file plasmafusionrc --group Accessibility --key PreviousToolBarFont)\""
    ].join("; ")

    function quote(value: string): string {
        return "'" + String(value).replace(/'/g, "'\\''") + "'";
    }

    function run(command: string, handler): bool {
        if (!exec || typeof exec.run !== "function") {
            return false;
        }
        const token = life;
        exec.run(command, (code, out) => {
            if (!token || !token.alive) {
                return;
            }
            if (handler) {
                handler(code, out);
            }
        });
        return true;
    }

    function kwinEffectCall(member: string, done): void {
        const token = life;
        DBus.SessionBus.asyncCall({
            "service": "org.kde.KWin",
            "path": "/Effects",
            "iface": "org.kde.kwin.Effects",
            "member": member,
            "arguments": [new DBus.string(A11y.COLORBLIND_EFFECT)],
            "signature": "(s)"
        }, reply => {
            if (!token || !token.alive) {
                return;
            }
            if (done) {
                done(true, reply ? reply.value : undefined);
            }
        }, () => {
            if (!token || !token.alive) {
                return;
            }
            if (done) {
                done(false, undefined);
            }
        });
    }

    function runDbusChain(calls, index: int, done): void {
        if (!calls || index >= calls.length) {
            if (done) {
                done(true);
            }
            return;
        }
        kwinEffectCall(String(calls[index]), ok => {
            if (!ok) {
                if (done) {
                    done(false);
                }
                return;
            }
            service.runDbusChain(calls, index + 1, done);
        });
    }

    function _syncGrayscaleActive(): void {
        const parsed = A11y.parseKWinGrayscaleState(_effectLoaded, _kwinMode, _kwinIntensity);
        grayscaleActive = parsed.grayscaleActive;
    }

    function _applyProbe(probe): void {
        _kwinMode = probe.mode;
        _kwinIntensity = probe.intensity;
        _syncGrayscaleActive();
        highContrastActive = probe.colorScheme === A11y.HIGH_CONTRAST_SCHEME;
        reduceMotionActive = A11y.isReduceMotionActive(probe.animFactor);
        largeTextActive = A11y.isLargeTextActive(probe.currentFonts.font, probe.savedFonts.font);
        _configProbed = true;
    }

    function refresh(): void {
        if (!life.alive) {
            return;
        }
        const gen = ++_refreshGen;
        kwinEffectCall("isEffectSupported", (ok, val) => {
            if (gen !== service._refreshGen) {
                return;
            }
            service.grayscaleSupported = ok && val === true;
        });
        kwinEffectCall("isEffectLoaded", (ok, val) => {
            if (gen !== service._refreshGen) {
                return;
            }
            service._effectLoaded = ok && val === true;
            service._syncGrayscaleActive();
        });
        run(probeCommand, (code, out) => {
            if (gen !== service._refreshGen || code !== 0) {
                return;
            }
            service._applyProbe(A11y.parseProbeOutput(out));
        });
    }

    onActiveChanged: {
        if (active) {
            refresh();
        }
    }

    onExecChanged: {
        if (exec && !_configProbed) {
            refresh();
        }
    }

    Component.onCompleted: refresh()

    function toggleGrayscale(): void {
        setGrayscale(!grayscaleActive);
    }

    function setGrayscale(on: bool): void {
        if (!life.alive || busy || (on && !grayscaleSupported) || !exec) {
            return;
        }
        busy = true;
        kwinEffectCall("isEffectLoaded", (dbusOk, loadedVal) => {
            const liveLoaded = dbusOk && loadedVal === true;
            const started = service.run(service.probeCommand, (probeCode, out) => {
                if (probeCode !== 0) {
                    service.busy = false;
                    return;
                }
                const probe = A11y.parseProbeOutput(out);
                const cur = A11y.parseKWinGrayscaleState(liveLoaded, probe.mode, probe.intensity);
                const plan = A11y.planGrayscaleToggle(
                    on,
                    { loaded: liveLoaded, mode: cur.mode, intensity: cur.intensity },
                    probe.savedGrayscale
                );
                const writes = on
                    ? plan.stateWrites.concat(plan.kwinWrites)
                    : plan.kwinWrites.concat(plan.stateWrites);
                const cmds = [];
                for (let i = 0; i < writes.length; ++i) {
                    cmds.push(ConfigWrite.command(writes[i]));
                }
                const writeStarted = service.run(cmds.join(" && "), writeCode => {
                    if (writeCode !== 0) {
                        service.busy = false;
                        service.refresh();
                        return;
                    }
                    service.runDbusChain(plan.dbusCalls, 0, chainOk => {
                        service.busy = false;
                        if (chainOk) {
                            service._effectLoaded = plan.pluginEnabled;
                            service._kwinMode = plan.targetMode >= 0 ? String(plan.targetMode) : service._kwinMode;
                            service.grayscaleActive = on;
                            console.info("quicksettings: bedside grayscale " + (on ? "on" : "off"));
                        } else {
                            service.refresh();
                        }
                    });
                });
                if (!writeStarted) {
                    service.busy = false;
                }
            });
            if (!started) {
                service.busy = false;
            }
        });
    }

    function toggleHighContrast(): void {
        setHighContrast(!highContrastActive);
    }

    function setHighContrast(on: bool): void {
        if (!life.alive || busy || !exec) {
            return;
        }
        busy = true;
        const started = run(probeCommand, (probeCode, out) => {
            if (probeCode !== 0) {
                service.busy = false;
                return;
            }
            const probe = A11y.parseProbeOutput(out);
            const darkLnf = A11y.isDarkLookAndFeel(probe.lookAndFeel);
            const plan = A11y.planHighContrastToggle(on, probe.colorScheme, probe.prevColorScheme, darkLnf);
            const cmds = ["plasma-apply-colorscheme " + service.quote(plan.targetScheme)];
            if (plan.savePrevious) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousColorScheme", plan.savePrevious
                ]));
            } else if (plan.clearPrevious) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousColorScheme", "--delete"
                ]));
            }
            // Best-effort sync of the GTK portal's high-contrast key (matching kcm-cpp).
            cmds.push("(command -v gsettings >/dev/null 2>&1 && gsettings set org.gnome.desktop.a11y.interface high-contrast "
                      + plan.gsettingsValue + " >/dev/null 2>&1 || true)");
            const writeStarted = service.run(cmds.join(" && "), writeCode => {
                service.busy = false;
                if (writeCode === 0) {
                    service.highContrastActive = on;
                    console.info("quicksettings: high contrast " + (on ? "on" : "off"));
                } else {
                    service.refresh();
                }
            });
            if (!writeStarted) {
                service.busy = false;
            }
        });
        if (!started) {
            busy = false;
        }
    }

    function toggleReduceMotion(): void {
        setReduceMotion(!reduceMotionActive);
    }

    function setReduceMotion(on: bool): void {
        if (!life.alive || busy || !exec) {
            return;
        }
        busy = true;
        const started = run(probeCommand, (probeCode, out) => {
            if (probeCode !== 0) {
                service.busy = false;
                return;
            }
            const probe = A11y.parseProbeOutput(out);
            const plan = A11y.planReduceMotionToggle(on, probe.animFactor, probe.prevAnimFactor);
            const cmds = [];
            if (plan.savePrevious) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Motion",
                    "--key", "PreviousAnimationDurationFactor", plan.savePrevious
                ]));
            }
            if (plan.deleteFactor) {
                cmds.push(ConfigWrite.command([
                    "--file", "kdeglobals", "--group", "KDE",
                    "--key", "AnimationDurationFactor", "--delete"
                ]));
            } else {
                cmds.push(ConfigWrite.command([
                    "--file", "kdeglobals", "--group", "KDE",
                    "--key", "AnimationDurationFactor", plan.factor
                ]));
            }
            if (plan.clearPrevious) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Motion",
                    "--key", "PreviousAnimationDurationFactor", "--delete"
                ]));
            }
            const writeStarted = service.run(cmds.join(" && "), writeCode => {
                service.busy = false;
                if (writeCode === 0) {
                    service.reduceMotionActive = on;
                    console.info("quicksettings: reduce motion " + (on ? "on" : "off"));
                } else {
                    service.refresh();
                }
            });
            if (!writeStarted) {
                service.busy = false;
            }
        });
        if (!started) {
            busy = false;
        }
    }

    function toggleLargeText(): void {
        setLargeText(!largeTextActive);
    }

    function setLargeText(on: bool): void {
        if (!life.alive || busy || !exec) {
            return;
        }
        busy = true;
        const started = run(probeCommand, (probeCode, out) => {
            if (probeCode !== 0) {
                service.busy = false;
                return;
            }
            const probe = A11y.parseProbeOutput(out);
            const currentlyActive = A11y.isLargeTextActive(probe.currentFonts.font, probe.savedFonts.font);
            if (on && currentlyActive) {
                service.largeTextActive = true;
                service.busy = false;
                return;
            }
            if (!on && !currentlyActive && probe.savedFonts.font === "") {
                service.largeTextActive = false;
                service.busy = false;
                return;
            }
            const curFonts = (on && probe.currentFonts.font === "")
                ? { font: A11y.DEFAULT_UI_FONT, menuFont: probe.currentFonts.menuFont, toolBarFont: probe.currentFonts.toolBarFont }
                : probe.currentFonts;
            const plan = A11y.planLargeTextToggle(on, curFonts, probe.savedFonts);
            if (plan.action === "noop") {
                service.busy = false;
                return;
            }
            const cmds = [];
            if (plan.save) {
                if (plan.save.font) {
                    cmds.push(ConfigWrite.command([
                        "--file", "plasmafusionrc", "--group", "Accessibility",
                        "--key", "PreviousFont", plan.save.font
                    ]));
                }
                if (plan.save.menuFont) {
                    cmds.push(ConfigWrite.command([
                        "--file", "plasmafusionrc", "--group", "Accessibility",
                        "--key", "PreviousMenuFont", plan.save.menuFont
                    ]));
                }
                if (plan.save.toolBarFont) {
                    cmds.push(ConfigWrite.command([
                        "--file", "plasmafusionrc", "--group", "Accessibility",
                        "--key", "PreviousToolBarFont", plan.save.toolBarFont
                    ]));
                }
            }
            const fontKeys = ["font", "menuFont", "toolBarFont"];
            for (let i = 0; i < fontKeys.length; ++i) {
                const k = fontKeys[i];
                if (plan.write[k]) {
                    cmds.push(ConfigWrite.command([
                        "--file", "kdeglobals", "--group", "General",
                        "--key", k, plan.write[k]
                    ]));
                }
            }
            if (plan.clearSaved) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousFont", "--delete"
                ]));
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousMenuFont", "--delete"
                ]));
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousToolBarFont", "--delete"
                ]));
            }
            if (cmds.length === 0) {
                service.busy = false;
                return;
            }
            const writeStarted = service.run(cmds.join(" && "), writeCode => {
                service.busy = false;
                if (writeCode === 0) {
                    service.largeTextActive = on;
                    console.info("quicksettings: large text " + (on ? "on" : "off"));
                } else {
                    service.refresh();
                }
            });
            if (!writeStarted) {
                service.busy = false;
            }
        });
        if (!started) {
            busy = false;
        }
    }
}
