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
    readonly property bool ready: exec !== null && _supportProbed && _loadedProbed && _configProbed
    readonly property bool initialized: exec !== null && _supportProbed && _loadedProbed && (_configProbed || _configProbeFailed)

    // Internal cached state from the latest D-Bus and config probes.
    property bool _effectLoaded: false
    property string _kwinMode: ""
    property string _kwinIntensity: ""
    property bool _supportProbed: false
    property bool _loadedProbed: false
    property bool _configProbed: false
    property bool _configProbeFailed: false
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

    // Fail the whole probe on any non-zero kreadconfig6 exit while preserving empty values for
    // absent optional keys (kreadconfig6 exits 0 with empty stdout when a key is not set).
    readonly property string probeCommand: "sh -c '"
        + "r() { k=$1; shift; v=$(kreadconfig6 \"$@\") || exit $?; printf \"%s=%s\\n\" \"$k\" \"$v\"; }; "
        + "r mode --file kwinrc --group Effect-colorblindnesscorrection --key Mode --default 0; "
        + "r intensity --file kwinrc --group Effect-colorblindnesscorrection --key Intensity --default 1; "
        + "r prevLoaded --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessLoaded; "
        + "r prevMode --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessMode; "
        + "r prevIntensity --file plasmafusionrc --group Accessibility --key PreviousColorBlindnessIntensity; "
        + "r colorScheme --file kdeglobals --group General --key ColorScheme; "
        + "r prevColorScheme --file plasmafusionrc --group Accessibility --key PreviousColorScheme; "
        + "r lookAndFeel --file kdeglobals --group KDE --key LookAndFeelPackage; "
        + "r animFactor --file kdeglobals --group KDE --key AnimationDurationFactor; "
        + "r prevAnimFactor --file plasmafusionrc --group Motion --key PreviousAnimationDurationFactor; "
        + "r font --file kdeglobals --group General --key font; "
        + "r menuFont --file kdeglobals --group General --key menuFont; "
        + "r toolBarFont --file kdeglobals --group General --key toolBarFont; "
        + "r prevFont --file plasmafusionrc --group Accessibility --key PreviousFont; "
        + "r prevMenuFont --file plasmafusionrc --group Accessibility --key PreviousMenuFont; "
        + "r prevToolBarFont --file plasmafusionrc --group Accessibility --key PreviousToolBarFont'"

    // Notify running non-sandboxed KDE applications (KFontSettingsData) to reload kdeglobals fonts.
    readonly property string refreshFontsCommand:
        "(busctl --user emit /KDEPlatformTheme org.kde.KDEPlatformTheme refreshFonts >/dev/null 2>&1 "
        + "|| dbus-send --session --type=signal /KDEPlatformTheme org.kde.KDEPlatformTheme.refreshFonts >/dev/null 2>&1 "
        + "|| gdbus emit --session --object-path /KDEPlatformTheme --signal org.kde.KDEPlatformTheme.refreshFonts >/dev/null 2>&1 "
        + "|| true)"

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
        _configProbeFailed = false;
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
            service._supportProbed = true;
        });
        kwinEffectCall("isEffectLoaded", (ok, val) => {
            if (gen !== service._refreshGen) {
                return;
            }
            service._effectLoaded = ok && val === true;
            service._loadedProbed = true;
            service._syncGrayscaleActive();
        });
        run(probeCommand, (code, out) => {
            if (gen !== service._refreshGen) {
                return;
            }
            if (code !== 0) {
                service._configProbeFailed = true;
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
        if (exec && !initialized) {
            refresh();
        }
    }

    Component.onCompleted: refresh()

    function toggleGrayscale(): void {
        _applyGrayscale(true, false);
    }

    function setGrayscale(on: bool): void {
        _applyGrayscale(false, on);
    }

    function _applyGrayscale(isToggle: bool, explicitOn: bool): void {
        if (!life.alive || busy || (!isToggle && explicitOn && !grayscaleSupported) || !exec) {
            return;
        }
        busy = true;
        kwinEffectCall("isEffectLoaded", (dbusOk, loadedVal) => {
            if (!dbusOk) {
                service.busy = false;
                return;
            }
            const liveLoaded = loadedVal === true;
            const started = service.run(service.probeCommand, (probeCode, out) => {
                if (probeCode !== 0) {
                    service.busy = false;
                    return;
                }
                const probe = A11y.parseProbeOutput(out);
                const cur = A11y.parseKWinGrayscaleState(liveLoaded, probe.mode, probe.intensity);
                const targetOn = isToggle ? !cur.grayscaleActive : explicitOn;
                if (targetOn && !service.grayscaleSupported) {
                    ++service._refreshGen;
                    service._effectLoaded = liveLoaded;
                    service._kwinMode = probe.mode;
                    service._kwinIntensity = probe.intensity;
                    service.grayscaleActive = cur.grayscaleActive;
                    service.busy = false;
                    return;
                }
                const plan = A11y.planGrayscaleToggle(
                    targetOn,
                    { loaded: liveLoaded, mode: cur.mode, intensity: cur.intensity },
                    probe.savedGrayscale
                );
                // Save PreviousColorBlindness* before writing kwinrc on enable; on disable keep
                // the saved filter intact until live KWin restoration is verified.
                const preWrites = targetOn
                    ? plan.stateWrites.concat(plan.kwinWrites)
                    : plan.kwinWrites;
                const cmds = [];
                for (let i = 0; i < preWrites.length; ++i) {
                    cmds.push(ConfigWrite.command(preWrites[i]));
                }
                const writeStarted = service.run(cmds.join(" && "), writeCode => {
                    if (writeCode !== 0) {
                        service.busy = false;
                        service.refresh();
                        return;
                    }
                    service.runDbusChain(plan.dbusCalls, 0, chainOk => {
                        if (!chainOk) {
                            service.busy = false;
                            service.refresh();
                            return;
                        }
                        service.kwinEffectCall("isEffectLoaded", (verifyOk, verifyLoaded) => {
                            const loadedNow = verifyOk && verifyLoaded === true;
                            if (!verifyOk || loadedNow !== plan.pluginEnabled) {
                                service.busy = false;
                                service.refresh();
                                return;
                            }
                            const finish = () => {
                                ++service._refreshGen;
                                service._effectLoaded = loadedNow;
                                service._kwinMode = plan.targetMode >= 0 ? String(plan.targetMode) : service._kwinMode;
                                service._kwinIntensity = A11y.formatIntensity(plan.targetIntensity);
                                service.grayscaleActive = targetOn;
                                service.busy = false;
                                console.info("quicksettings: bedside grayscale " + (targetOn ? "on" : "off"));
                            };
                            if (!targetOn && plan.clearSaved && plan.stateWrites.length > 0) {
                                const clearCmds = [];
                                for (let j = 0; j < plan.stateWrites.length; ++j) {
                                    clearCmds.push(ConfigWrite.command(plan.stateWrites[j]));
                                }
                                const clearStarted = service.run(clearCmds.join(" && "), clearCode => {
                                    if (clearCode === 0) {
                                        finish();
                                    } else {
                                        service.busy = false;
                                        service.refresh();
                                    }
                                });
                                if (!clearStarted) {
                                    service.busy = false;
                                }
                            } else {
                                finish();
                            }
                        });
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
            const cmds = [];
            if (plan.savePrevious) {
                cmds.push(ConfigWrite.command([
                    "--file", "plasmafusionrc", "--group", "Accessibility",
                    "--key", "PreviousColorScheme", plan.savePrevious
                ]));
            }
            cmds.push("plasma-apply-colorscheme " + service.quote(plan.targetScheme));
            if (plan.clearPrevious) {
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
                    ++service._refreshGen;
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
                    ++service._refreshGen;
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
                ++service._refreshGen;
                service.largeTextActive = true;
                service.busy = false;
                return;
            }
            if (!on && !currentlyActive && probe.savedFonts.font === "") {
                ++service._refreshGen;
                service.largeTextActive = false;
                service.busy = false;
                return;
            }
            const plan = A11y.planLargeTextToggle(on, probe.currentFonts, probe.savedFonts);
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
            const deleteKeys = plan.deleteKeys || [];
            let wroteFonts = false;
            for (let i = 0; i < fontKeys.length; ++i) {
                const k = fontKeys[i];
                if (deleteKeys.indexOf(k) >= 0) {
                    cmds.push(ConfigWrite.command([
                        "--file", "kdeglobals", "--group", "General",
                        "--key", k, "--delete"
                    ]));
                    wroteFonts = true;
                } else if (plan.write[k]) {
                    cmds.push(ConfigWrite.command([
                        "--file", "kdeglobals", "--group", "General",
                        "--key", k, plan.write[k]
                    ]));
                    wroteFonts = true;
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
            if (wroteFonts) {
                cmds.push(service.refreshFontsCommand);
            }
            const writeStarted = service.run(cmds.join(" && "), writeCode => {
                service.busy = false;
                if (writeCode === 0) {
                    ++service._refreshGen;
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
