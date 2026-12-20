.pragma library
/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Pure state-parsing, option validation, and CWE-78-safe command builders for the Quick Settings
    Presentation Privacy Curtain subpage (contents/ui/PresentationPage.qml). Tested offline by
    tests/presentation.test.js (node).
*/

var HELPER = "plasma-fusion-presentation";
var HELPER_DIRS = [
    "$HOME/.local/libexec/plasma-fusion",
    "/usr/local/libexec/plasma-fusion",
    "/usr/libexec/plasma-fusion",
    "/usr/lib/plasma-fusion",
    "/run/current-system/sw/libexec/plasma-fusion",
];
var DEFAULT_EXCLUDED_APPS = "keepassxc,1password,bitwarden,thunderbird,signal,element,polychromatic,org.gnome.seahorse.Application";
var MAX_EXCLUDED_APPS_LENGTH = 512;

var ALLOWED_ACTIONS = {
    "status": true,
    "enter": true,
    "exit": true,
    "retry": true,
    "toggle": true,
    "update-apps": true,
};
var SAFE_APP_TOKEN_RE = /^[A-Za-z0-9._-]+$/;
// The helper's random per-session identifier. A retry names it so a later session is left alone.
var SESSION_RE = /^[0-9a-f]{16}$/;

function defaultOptions() {
    return {
        dnd: true,
        hideIcons: true,
        excludeApps: true,
        cursorFx: true,
        virtualDesktop: false,
        virtualScreen: false,
    };
}

function defaultState() {
    return {
        active: false,
        partial: false,
        failedEnterSteps: [],
        failedSteps: [],
        canRetry: false,
        canRetryRestore: false,
        exclusionUnverified: false,
        excludedAppsKnown: false,
        reducedMotion: false,
        cursorFxSkippedReducedMotion: false,
        virtualScreenSupported: false,
        excludedApps: DEFAULT_EXCLUDED_APPS,
        session: "",
        options: defaultOptions(),
        virtualDesktopId: "",
        virtualScreen: {
            requested: false,
            supported: false,
            active: false,
            status: "idle",
            message: "",
        },
        warnings: [],
    };
}

// Strict allowlist validation for comma-separated window classes / desktop ids (CWE-78).
function validateExcludedApps(raw) {
    if (raw === null || raw === undefined) {
        return { valid: true, cleaned: "", invalidTokens: [], tooLong: false };
    }
    const text = String(raw).trim();
    if (text.length > MAX_EXCLUDED_APPS_LENGTH) {
        return { valid: false, cleaned: "", invalidTokens: [], tooLong: true };
    }
    if (text.length === 0) {
        return { valid: true, cleaned: "", invalidTokens: [], tooLong: false };
    }
    const parts = text.split(",");
    const cleaned = [];
    const invalidTokens = [];
    const seen = Object.create(null);
    for (let i = 0; i < parts.length; ++i) {
        const token = parts[i].trim();
        if (token.length === 0) {
            continue;
        }
        if (token.indexOf("..") >= 0 || !SAFE_APP_TOKEN_RE.test(token)) {
            invalidTokens.push(token);
            continue;
        }
        const key = token.toLowerCase();
        if (!seen[key]) {
            seen[key] = true;
            cleaned.push(token);
        }
    }
    return {
        valid: invalidTokens.length === 0,
        cleaned: invalidTokens.length === 0 ? cleaned.join(",") : "",
        invalidTokens: invalidTokens,
        tooLong: false,
    };
}

function shellQuote(value) {
    return "'" + String(value).replace(/'/g, "'\\''") + "'";
}

function buildHelperArgs(action, options) {
    const act = typeof action === "string" ? action : "";
    if (!ALLOWED_ACTIONS[act]) {
        return null;
    }
    const opts = options && typeof options === "object" ? options : {};
    const args = [act];

    if (act === "enter" || act === "toggle") {
        if (opts.dnd === false) {
            args.push("--no-dnd");
        }
        if (opts.hideIcons === false) {
            args.push("--no-hide-icons");
        }
        if (opts.excludeApps === false) {
            args.push("--no-exclude-apps");
        }
        if (opts.cursorFx === false) {
            args.push("--no-cursor-fx");
        }
        if (opts.virtualDesktop === true) {
            args.push("--virtual-desktop");
        }
        if (opts.virtualScreen === true) {
            args.push("--virtual-screen");
        }
        if (opts.excludedApps !== undefined && opts.excludedApps !== null) {
            const checked = validateExcludedApps(opts.excludedApps);
            if (!checked.valid) {
                return null;
            }
            args.push("--excluded-apps", checked.cleaned);
        }
        if (opts.dryRun === true) {
            args.push("--dry-run");
        }
    } else if (act === "retry") {
        if (opts.restore === true) {
            args.push("--restore");
        }
        if (opts.session !== undefined && opts.session !== null) {
            if (typeof opts.session !== "string" || !SESSION_RE.test(opts.session)) {
                return null;
            }
            args.push("--session", opts.session);
        }
    } else if (act === "update-apps") {
        if (opts.excludedApps === undefined || opts.excludedApps === null) {
            return null;
        }
        const checked = validateExcludedApps(opts.excludedApps);
        if (!checked.valid) {
            return null;
        }
        args.push("--excluded-apps", checked.cleaned);
        if (opts.dryRun === true) {
            args.push("--dry-run");
        }
    } else if (act === "exit") {
        if (opts.dryRun === true) {
            args.push("--dry-run");
        }
    }
    return args;
}

// Constant shell lookup script with 5 standard HELPER_DIRS; validated arguments are forwarded as
// POSIX positional parameters ("$@") so zero user input is interpolated into the sh -c script body.
function helperCommand(action, options) {
    const args = buildHelperArgs(action, options);
    if (!args) {
        return "";
    }
    const quotedArgs = [];
    for (let i = 0; i < args.length; ++i) {
        quotedArgs.push(shellQuote(args[i]));
    }
    const lookupDirs = "\"" + HELPER_DIRS[0] + "\" " + HELPER_DIRS.slice(1).join(" ");
    return "sh -c 'for d in " + lookupDirs + "; do "
        + "if [ -x \"$d/" + HELPER + "\" ]; then exec \"$d/" + HELPER + "\" \"$@\"; fi; done; "
        + "printf \"%s\\n\" \"{\\\"active\\\":false,\\\"error\\\":\\\"missing_helper\\\"}\"' "
        + HELPER + " " + quotedArgs.join(" ");
}

function statusCommand() {
    return helperCommand("status");
}

function enterCommand(options) {
    return helperCommand("enter", options);
}

function exitCommand(options) {
    return helperCommand("exit", options);
}

function toggleCommand(options) {
    return helperCommand("toggle", options);
}

function updateAppsCommand(excludedApps, options) {
    const opts = options && typeof options === "object" ? options : {};
    return helperCommand("update-apps", {
        excludedApps: excludedApps,
        dryRun: opts.dryRun === true,
    });
}

function statusKind(result) {
    if (!result) {
        return "unverified";
    }
    const st = result.state;
    if (result.error === "restore_failed" || st.failedSteps.length > 0) {
        return "restore";
    }
    if (!result.ok) {
        return "unverified";
    }
    if (st.partial || st.failedEnterSteps.length > 0
            || (st.active && st.virtualScreen.requested && st.virtualScreen.status === "unsupported")) {
        return "partial";
    }
    if (st.exclusionUnverified || st.warnings.length > 0) {
        return "unverified";
    }
    return st.active ? "active" : "off";
}

function messages(values) {
    return [...new Set(values || [])];
}

function validMessages(values) {
    return values === undefined || (Array.isArray(values)
        && values.every(value => typeof value === "string" && value.trim().length > 0));
}

function parseHelperResult(exitCode, stdout) {
    const fallback = defaultState();
    const raw = String(stdout === undefined || stdout === null ? "" : stdout).trim();
    if (raw.length === 0) {
        return {
            ok: false,
            missingHelper: false,
            error: exitCode === 0 ? "invalid_output" : "failed",
            message: "",
            state: fallback,
        };
    }
    let payload = null;
    try {
        payload = JSON.parse(raw);
    } catch (_e) {
        return {
            ok: false,
            missingHelper: false,
            error: "invalid_output",
            message: "",
            state: fallback,
        };
    }
    if (!payload || typeof payload !== "object" || Array.isArray(payload) || typeof payload.active !== "boolean"
            || (payload.partial !== undefined && typeof payload.partial !== "boolean")
            || (payload.error !== undefined && typeof payload.error !== "string")
            || !validMessages(payload.warnings) || !validMessages(payload.failedSteps)
            || !validMessages(payload.failedEnterSteps)) {
        return {
            ok: false,
            missingHelper: false,
            error: "invalid_output",
            message: "",
            state: fallback,
        };
    }
    // Failed exits also carry the state needed to finish restoring the session.
    const error = (typeof payload.error === "string" && payload.error) || (exitCode !== 0 ? "failed" : "");
    const optsIn = payload.options && typeof payload.options === "object" ? payload.options : {};
    const vsIn = payload.virtualScreen && typeof payload.virtualScreen === "object" ? payload.virtualScreen : {};
    const failedSteps = messages(payload.failedSteps);
    const failedEnterSteps = messages(payload.failedEnterSteps);
    const restoring = error === "restore_failed" || failedSteps.length > 0;
    const listKnown = typeof payload.excludedApps === "string"
        && (payload.excludedAppsKnown === undefined || payload.excludedAppsKnown === true);
    const checkExclusions = !restoring && optsIn.excludeApps !== false;
    // Without an identifier the retry cannot be bound to this session; recovery stays manual.
    const session = typeof payload.session === "string" && SESSION_RE.test(payload.session) ? payload.session : "";
    const state = {
        active: payload.active === true,
        partial: payload.partial === true,
        failedEnterSteps: failedEnterSteps,
        failedSteps: failedSteps,
        session: session,
        canRetry: payload.active && !error && !restoring && payload.canRetry === true && failedEnterSteps.length > 0
            && session !== "",
        canRetryRestore: payload.active && restoring && payload.canRetryRestore === true && session !== "",
        excludedAppsKnown: listKnown,
        exclusionUnverified: checkExclusions && (payload.excludedAppsKnown === false
            || (payload.active && (payload.kwinScriptLoaded !== true || payload.kwinScriptActive !== true
                || !listKnown || !validateExcludedApps(payload.excludedApps).cleaned))),
        reducedMotion: payload.reducedMotion === true,
        cursorFxSkippedReducedMotion: payload.cursorFxSkippedReducedMotion === true,
        virtualScreenSupported: payload.virtualScreenSupported === true,
        excludedApps: typeof payload.excludedApps === "string" ? payload.excludedApps : DEFAULT_EXCLUDED_APPS,
        options: {
            dnd: optsIn.dnd !== false,
            hideIcons: optsIn.hideIcons !== false,
            excludeApps: optsIn.excludeApps !== false,
            cursorFx: optsIn.cursorFx !== false,
            virtualDesktop: optsIn.virtualDesktop === true,
            virtualScreen: optsIn.virtualScreen === true,
        },
        virtualDesktopId: typeof payload.virtualDesktopId === "string" ? payload.virtualDesktopId : "",
        virtualScreen: {
            requested: vsIn.requested === true,
            supported: vsIn.supported === true || payload.virtualScreenSupported === true,
            active: vsIn.active === true,
            status: typeof vsIn.status === "string" ? vsIn.status : "idle",
            message: typeof vsIn.message === "string" ? vsIn.message : "",
        },
        warnings: messages(payload.warnings),
    };

    return {
        ok: !error,
        missingHelper: error === "missing_helper",
        error: error,
        message: typeof payload.message === "string" ? payload.message : "",
        state: state,
    };
}
