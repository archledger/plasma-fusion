#!/usr/bin/python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Plasma Fusion profile portability (export / import) and dynamic-tiling shortcut presets.

Subcommands (invoked via `plasma-fusion` or directly):
  export [FILE] [--section S ...] [--no-layout]
  import FILE [--dry-run] [--section S ...]
  tiling-shortcuts [status|check <vim|arrows>|apply <vim|arrows> [--dry-run] [--force]|clear [--all] [--dry-run]]

Implements shared JSON profile schema v2 ("format": "plasma-fusion-settings", "version": 2) with
full backward compatibility for v1 files, plus guided zero-collision presets for the 19 unbound
dynamic-tiling KWin actions.
"""
import errno
import fcntl
import hashlib
import json
import math
import os
import re
import shutil
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from urllib.parse import unquote as _url_unquote

PROFILE_FORMAT = "plasma-fusion-settings"
PROFILE_VERSION = 2
SUPPORTED_VERSIONS = (1, 2)
MAX_FILE_SIZE = 8 * 1024 * 1024  # 8 MiB hard read/write limit for portable profiles
MAX_KCONFIG_FILE_SIZE = 64 * 1024 * 1024  # 64 MiB limit for local KConfig files (replicated widgets)

DARK_LNF = "org.plasmafusion.dark.desktop"
LIGHT_LNF = "org.plasmafusion.light.desktop"
HIGH_CONTRAST_SCHEME = "PlasmaFusionHighContrast"
DARK_SCHEME = "PlasmaFusionDark"
LIGHT_SCHEME = "PlasmaFusionLight"
DECORATION_ID = "org.plasmafusion.decoration"
AURORAE_LIBRARY = "org.kde.kwin.aurorae.v2"
AURORAE_PREFIX = "__aurorae__svg__"
KWIN_DECO_GROUP = "org.kde.kdecoration2"
SNAP_SCRIPT_GROUP = "Script-plasmafusion-snap"
PLACEMENT_SCRIPT_GROUP = "Script-plasmafusion-placement"
TABLET_SCRIPT_GROUP = "Script-plasmafusion-tablet"
TABLET_SHORTCUT = "Plasma Fusion: Tablet Window Mode"
HIDE_ALL_PATTERN = "/"

# Opt-in Plasma 6.8 Style::Shadow (decorationpolicy=shadow) KWin rules.
SHADOW_CSD_UUID_CHROMIUM = "50467368-6164-4f77-8001-6368726f6d69"
SHADOW_CSD_UUID_STEAM = "50467368-6164-4f77-8002-737465616d63"
SHADOW_CSD_UUIDS = (SHADOW_CSD_UUID_CHROMIUM, SHADOW_CSD_UUID_STEAM)
SHADOW_CSD_RULES = (
    (
        SHADOW_CSD_UUID_CHROMIUM,
        "Plasma Fusion: Drop shadow for Chromium browsers",
        r"(?i)^(google-chrome(-stable|-beta|-unstable|-dev|-canary)?|com\\.google\\.Chrome"
        r"|chromium(-browser|-freeworld|-beta|-dev)?|org\\.chromium\\.Chromium"
        r"|brave-browser(-beta|-nightly)?|com\\.brave\\.Browser"
        r"|microsoft-edge(-stable|-beta|-dev|-canary)?|com\\.microsoft\\.Edge"
        r"|vivaldi(-stable|-snapshot)?|com\\.vivaldi\\.Vivaldi"
        r"|(chrome|chromium|chromium-browser|brave|msedge|vivaldi)-[a-p]{32}(-[A-Za-z0-9_.-]+)?)$",
    ),
    (
        SHADOW_CSD_UUID_STEAM,
        "Plasma Fusion: Drop shadow for Steam",
        r"(?i)^(steam|steamwebhelper|com\\.valvesoftware\\.Steam)$",
    ),
)

TILING_GAP_DEFAULT = 8
TILING_GAP_MIN = 0
TILING_GAP_MAX = 48
TILING_MASTER_FRACTION_DEFAULT = 50
TILING_MASTER_FRACTION_MIN = 25
TILING_MASTER_FRACTION_MAX = 75
TILING_DEFAULT_LAYOUTS = ("floating", "master-stack", "dwindle", "columns")
TILING_DEFAULT_LAYOUT_SET = frozenset(TILING_DEFAULT_LAYOUTS)
TILING_AUTO_FLOAT_MAX_LENGTH = 2048
TILING_AUTO_FLOAT_MAX_ENTRIES = 64
TILING_AUTO_FLOAT_MAX_ENTRY_LENGTH = 128
DESKTOP_LAYOUTS_MAX = 64
DESKTOP_LAYOUTS_STORE_MAX_BYTES = 1024 * 1024
DESKTOP_LAYOUT_ID_RE = re.compile(r"^[A-Za-z0-9{}_-]{1,64}$")

BUTTON_STYLES = ("RightGlyphs", "LeftCircles", "ShowOnHover")
GLASS_NAMES = ("Full", "Reduced", "Solid")
GLASS_WIDGETS = (
    "org.plasmafusion.dock",
    "org.plasmafusion.quicksettings",
    "org.plasmafusion.launcher",
    "org.plasmafusion.systemcard",
)
GESTURE_ACTIONS = (
    "none", "overview", "desktop", "grid", "windows",
    "launcher", "quicksettings", "notifications", "snaplayouts",
)
GESTURE_KEYS = (
    ("gestureSwipeUp", "GestureSwipeUp3", 1),
    ("gestureSwipeDown", "GestureSwipeDown3", 2),
    ("gestureSwipeLeft", "GestureSwipeLeft3", 0),
    ("gestureSwipeRight", "GestureSwipeRight3", 0),
    ("gesturePinchIn", "GesturePinchIn4", 5),
    ("gesturePinchOut", "GesturePinchOut4", 2),
)
KEYBOARD_POLICIES = ("tablet", "touch", "never")
TILING_PRESET_NAMES = ("off", "vim", "arrows")
DEFAULT_SYSTEM_CONFIG_DIRS = "/etc/xdg"

# Exact 19 unbound dynamic-tiling KWin actions and zero-collision presets (vim / arrows).
TILING_PRESET_SPECS = (
    ("Plasma Fusion: Tile Workspace", "Meta+Shift+Space", "Meta+Alt+T"),
    ("Plasma Fusion: Use Master/Stack Layout", "Meta+Shift+M", "Meta+Alt+M"),
    ("Plasma Fusion: Use Dwindle Layout", "Meta+Shift+D", "Meta+Alt+D"),
    ("Plasma Fusion: Use Columns Layout", "Meta+Shift+C", "Meta+Alt+C"),
    ("Plasma Fusion: Toggle Master Column Width", "Meta+Shift+L", "Ctrl+Meta+Alt+Right"),
    ("Plasma Fusion: Promote Window to Master", "Meta+Shift+Return", "Meta+Alt+Return"),
    ("Plasma Fusion: Tile Focus Master", "Meta+Shift+H", "Ctrl+Meta+Alt+Left"),
    ("Plasma Fusion: Tile Focus Next", "Meta+Shift+J", "Ctrl+Meta+Alt+Down"),
    ("Plasma Fusion: Tile Focus Previous", "Meta+Shift+K", "Ctrl+Meta+Alt+Up"),
    ("Plasma Fusion: Toggle Window Floating", "Meta+Shift+F", "Meta+Alt+F"),
    ("Plasma Fusion: Toggle Tile Zoom", "Meta+Shift+Z", "Meta+Alt+Z"),
    ("Plasma Fusion: Tile Focus Left", "Ctrl+Meta+H", "Meta+Alt+Shift+Left"),
    ("Plasma Fusion: Tile Focus Down", "Ctrl+Meta+J", "Meta+Alt+Shift+Down"),
    ("Plasma Fusion: Tile Focus Up", "Ctrl+Meta+K", "Meta+Alt+Shift+Up"),
    ("Plasma Fusion: Tile Focus Right", "Ctrl+Meta+L", "Meta+Alt+Shift+Right"),
    ("Plasma Fusion: Tile Swap Left", "Ctrl+Meta+Shift+H", "Ctrl+Meta+Alt+Shift+Left"),
    ("Plasma Fusion: Tile Swap Down", "Ctrl+Meta+Shift+J", "Ctrl+Meta+Alt+Shift+Down"),
    ("Plasma Fusion: Tile Swap Up", "Ctrl+Meta+Shift+K", "Ctrl+Meta+Alt+Shift+Up"),
    ("Plasma Fusion: Tile Swap Right", "Ctrl+Meta+Shift+L", "Ctrl+Meta+Alt+Shift+Right"),
)
TILING_ACTION_NAMES = tuple(spec[0] for spec in TILING_PRESET_SPECS)

# Strict allowlist of Plasma Fusion-managed global shortcuts.
# Internal IPC and probe actions (Tablet Window Mode, Refresh Layout Controls, Startup Probe *)
# are explicitly excluded.
MANAGED_SHORTCUTS = (
    ("org.plasmafusion.notifications.desktop", "_launch"),
    ("org.plasmafusion.clipboard.desktop", "_launch"),
    ("org.plasmafusion.plain-clipboard.desktop", "_launch"),
    ("org.plasmafusion.copytext.desktop", "_launch"),
    ("kwin", "Plasma Fusion: Snap Layouts"),
    ("kwin", "Plasma Fusion: Snap Left"),
    ("kwin", "Plasma Fusion: Snap Right"),
    ("kwin", "Plasma Fusion: Snap Up"),
    ("kwin", "Plasma Fusion: Snap Down"),
    ("kwin", "Plasma Fusion: Move to Screen Left"),
    ("kwin", "Plasma Fusion: Move to Screen Right"),
    ("kwin", "Plasma Fusion: Move to Screen Up"),
    ("kwin", "Plasma Fusion: Move to Screen Down"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 1"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 2"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 3"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 4"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 5"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 6"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 7"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 8"),
    ("kwin", "Plasma Fusion: Activate Dock Entry 9"),
    ("kwin", "Plasma Fusion: Split One Third"),
    ("kwin", "Plasma Fusion: Split Half"),
    ("kwin", "Plasma Fusion: Split Two Thirds"),
    ("kwin", "Plasma Fusion: Tile Workspace"),
    ("kwin", "Plasma Fusion: Use Master/Stack Layout"),
    ("kwin", "Plasma Fusion: Use Dwindle Layout"),
    ("kwin", "Plasma Fusion: Use Columns Layout"),
    ("kwin", "Plasma Fusion: Toggle Master Column Width"),
    ("kwin", "Plasma Fusion: Promote Window to Master"),
    ("kwin", "Plasma Fusion: Tile Focus Master"),
    ("kwin", "Plasma Fusion: Tile Focus Next"),
    ("kwin", "Plasma Fusion: Tile Focus Previous"),
    ("kwin", "Plasma Fusion: Toggle Window Floating"),
    ("kwin", "Plasma Fusion: Toggle Tile Zoom"),
    ("kwin", "Plasma Fusion: Tile Focus Left"),
    ("kwin", "Plasma Fusion: Tile Focus Down"),
    ("kwin", "Plasma Fusion: Tile Focus Up"),
    ("kwin", "Plasma Fusion: Tile Focus Right"),
    ("kwin", "Plasma Fusion: Tile Swap Left"),
    ("kwin", "Plasma Fusion: Tile Swap Down"),
    ("kwin", "Plasma Fusion: Tile Swap Up"),
    ("kwin", "Plasma Fusion: Tile Swap Right"),
    ("kwin", "Plasma Fusion: Toggle Scratchpad"),
    ("kwin", "Plasma Fusion: Assign Window to Scratchpad"),
    ("kwin", "Plasma Fusion: Toggle Sticky Floating Window"),
    ("kwin", "Plasma Fusion: Toggle Mic and Camera Kill Switch"),
    ("kwin", "Plasma Fusion: Toggle Presentation Mode"),
    ("kwin", "Plasma Fusion: Next Favorite Output"),
    ("kwin", "Overview"),
    ("kwin", "Walk Through Windows"),
    ("kwin", "Walk Through Windows (Reverse)"),
    ("kwin", "Walk Through Windows of Current Application"),
    ("kwin", "Walk Through Windows of Current Application (Reverse)"),
    ("kwin", "Window Maximize"),
    ("kwin", "Window Restore"),
    ("kwin", "Window Quick Tile Left"),
    ("kwin", "Window Quick Tile Right"),
    ("kwin", "Window Quick Tile Top"),
    ("kwin", "Window Quick Tile Bottom"),
    ("kwin", "Switch to Desktop 1"),
    ("kwin", "Switch to Desktop 2"),
    ("kwin", "Switch to Desktop 3"),
    ("kwin", "Switch to Desktop 4"),
    ("plasmashell", "activate application launcher"),
    ("plasmashell", "show-on-mouse-pos"),
    ("org.kde.krunner.desktop", "_launch"),
    ("org.kde.krunner.desktop", "RunClipboard"),
)
MANAGED_SHORTCUT_SET = frozenset(MANAGED_SHORTCUTS)

# Exact 17 tile IDs from packages/plasmoids/org.plasmafusion.quicksettings/contents/code/tiles.js.
QUICKSETTINGS_TILE_IDS = (
    "wifi", "bluetooth", "nightlight", "dnd", "power", "darkstyle", "keepawake", "airplane",
    "vpn", "devices", "hotspot", "chargelimit", "tabletmode", "accessibility", "osk",
    "presentation", "precall",
)
QUICKSETTINGS_TILE_SET = frozenset(QUICKSETTINGS_TILE_IDS)
QUICKSETTINGS_WIDTH_MIN = 356
QUICKSETTINGS_WIDTH_MAX = 560
QUICKSETTINGS_WIDTH_DEFAULT = 356
QUICKSETTINGS_SHARED_DEFAULTS = (
    ("showKeyboardLayout", True), ("keyboardLayoutAlways", True), ("showKdeConnect", True),
    ("showClipboard", True), ("showCopyText", True), ("showBatteryPercent", True),
    ("popupOnNewDevice", True), ("showNotifications", True), ("popupGap", 10),
    ("popupScreenMargin", 16), ("popupWidth", 356), ("startPage", "main"),
    ("keyboardPolicy", "tablet"), ("tabletNotifications", "apart"),
    ("lightLookAndFeel", LIGHT_LNF), ("darkLookAndFeel", DARK_LNF),
    ("tileOrder", ""), ("hiddenTiles", ""), ("addedTiles", ""),
    ("lockedA2dpDevices", ""), ("lastVpnConnection", ""), ("clipboardSnippets", ""),
)

# Exact limits from packages/plasmoids/org.plasmafusion.quicksettings/contents/code/snippets.js.
SNIPPET_MAX_ITEMS = 200
SNIPPET_MAX_TITLE = 120
SNIPPET_MAX_TAGS = 12
SNIPPET_MAX_TAG_LENGTH = 32
SNIPPET_MAX_BODY = 16384
SNIPPET_MAX_ID_LENGTH = 64
SNIPPET_FALLBACK_TITLE_LENGTH = 48

# Exact rules from packages/apppairs/plasma-fusion-app-pair.
APP_PAIRS_MAX = 64
APP_ID_RE = re.compile(r"^[A-Za-z0-9._-]+\.desktop$")
PAIR_FILE_RE = re.compile(r"^org\.plasmafusion\.pair-[0-9A-Za-z]{1,64}\.desktop$")

# Exact rules from packages/workspacesets/plasma-fusion-workspace-set.
WORKSPACE_SETS_MAX = 32
WORKSPACE_SET_APPS_MIN = 1
WORKSPACE_SET_APPS_MAX = 12
WORKSPACE_SET_DESKTOP_MIN = 1
WORKSPACE_SET_DESKTOP_MAX = 25
WORKSPACE_SET_NAME_MAX = 80
WORKSPACE_SET_SCREEN_MAX = 64
WORKSPACE_SET_STORE_MAX_BYTES = 1024 * 1024
WORKSPACE_SET_ID_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")
WORKSPACE_SET_CONTROL_BIDI_RE = re.compile(r"[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]")

# Layout reserved keys (matches export-layout.js and settingsfile.cpp).
LAYOUT_SKIP = frozenset({
    "debugAction", "debugPointerX", "debugHoverIndex", "splitRequest", "activateRequest",
    "openRequest", "pairRequest", "keepRequest", "pinRequest", "powerTier",
    "presentationHideIcons",
    "AppletOrder", "ItemsGeometries", "SystrayContainmentId",
})
LAYOUT_ROOT_SKIP = frozenset({"activityId", "plugin", "location", "formfactor", "lastScreen"})
LAYOUT_PANEL_MARKS = frozenset({"everyScreenCopy", "standInFor"})
LAYOUT_LOCATIONS = frozenset({"top", "bottom", "left", "right"})
LAYOUT_CHOICES = {
    "lengthMode": frozenset({"fill", "fit", "custom"}),
    "alignment": frozenset({"left", "center", "right"}),
    "hiding": frozenset({"none", "autohide", "dodgewindows", "windowsgobelow"}),
    "opacity": frozenset({"adaptive", "opaque", "translucent"}),
}

SECTION_ALIASES = {
    "settings": "settings",
    "layout": "layout",
    "shortcuts": "shortcuts",
    "app-pairs": "appPairs",
    "apppairs": "appPairs",
    "appPairs": "appPairs",
    "workspace-sets": "workspaceSets",
    "workspacesets": "workspaceSets",
    "workspaceSets": "workspaceSets",
    "desktop-layouts": "desktopLayouts",
    "desktoplayouts": "desktopLayouts",
    "desktopLayouts": "desktopLayouts",
    "quick-settings": "quickSettings",
    "quicksettings": "quickSettings",
    "quickSettings": "quickSettings",
    "snippets": "snippets",
}
ALL_SECTIONS = ("settings", "layout", "shortcuts", "appPairs", "workspaceSets", "desktopLayouts", "quickSettings", "snippets")

# Qt 6 keyboard modifiers and key codes (matching QKeySequence::PortableText).
QT_MOD_MASK = 0xFE000000
QT_KNOWN_MOD_MASK = 0x3E000000
QT_MODS_ORDER = (
    (0x10000000, "Meta"),
    (0x04000000, "Ctrl"),
    (0x08000000, "Alt"),
    (0x02000000, "Shift"),
    (0x20000000, "Num"),
)
QT_MOD_BY_NAME = {
    "meta": 0x10000000,
    "ctrl": 0x04000000,
    "control": 0x04000000,
    "alt": 0x08000000,
    "shift": 0x02000000,
    "num": 0x20000000,
}
QT_KEY_TO_NAME = {
    0x01000000: "Esc",
    0x01000001: "Tab",
    0x01000002: "Backtab",
    0x01000003: "Backspace",
    0x01000004: "Return",
    0x01000005: "Enter",
    0x01000006: "Ins",
    0x01000007: "Del",
    0x01000008: "Pause",
    0x01000009: "Print",
    0x0100000A: "SysReq",
    0x0100000B: "Clear",
    0x01000010: "Home",
    0x01000011: "End",
    0x01000012: "Left",
    0x01000013: "Up",
    0x01000014: "Right",
    0x01000015: "Down",
    0x01000016: "PgUp",
    0x01000017: "PgDown",
    0x01000024: "CapsLock",
    0x01000025: "NumLock",
    0x01000026: "ScrollLock",
    0x01000055: "Menu",
    0x01000058: "Help",
    0x01000061: "Back",
    0x01000062: "Forward",
    0x01000063: "Stop",
    0x01000064: "Refresh",
    0x01000070: "Volume Down",
    0x01000071: "Volume Mute",
    0x01000072: "Volume Up",
    0x01000080: "Media Play",
    0x01000081: "Media Stop",
    0x01000082: "Media Previous",
    0x01000083: "Media Next",
    0x01000084: "Media Record",
    0x01000085: "Media Pause",
    0x01000086: "Toggle Media Play/Pause",
    0x01000090: "Home Page",
    0x01000091: "Favorites",
    0x01000092: "Search",
    0x01000093: "Standby",
    0x01000094: "Open URL",
    0x010000A0: "Launch Mail",
    0x010000A1: "Launch Media",
    0x010000B2: "Monitor Brightness Up",
    0x010000B3: "Monitor Brightness Down",
    0x010000B4: "Keyboard Light On/Off",
    0x010000B5: "Keyboard Brightness Up",
    0x010000B6: "Keyboard Brightness Down",
    0x010000B7: "Power Off",
    0x010000B8: "Wake Up",
    0x010000B9: "Eject",
    0x010000BA: "Screensaver",
    0x010000BB: "WWW",
    0x010000CB: "Calculator",
    0x010000CF: "Copy",
    0x010000D0: "Cut",
    0x010000E2: "Paste",
    0x010000F6: "Zoom In",
    0x010000F7: "Zoom Out",
    0x01000108: "Hibernate",
    0x0100010C: "Suspend",
    0x01000123: "Undo",
    0x01000124: "Redo",
    0x01010000: "Select",
    0x01020004: "Sleep",
    0x20: "Space",
}
for _fn in range(1, 36):
    QT_KEY_TO_NAME[0x01000030 + _fn - 1] = f"F{_fn}"
for _ln in range(10):
    QT_KEY_TO_NAME[0x010000A2 + _ln] = f"Launch ({_ln})"
for _idx, _ch in enumerate("ABCDEF"):
    QT_KEY_TO_NAME[0x010000AC + _idx] = f"Launch ({_ch})"

QT_NAME_TO_KEY = {name.lower(): code for code, name in QT_KEY_TO_NAME.items()}
QT_NAME_TO_KEY.update({
    "escape": 0x01000000,
    "insert": 0x01000006,
    "delete": 0x01000007,
    "pageup": 0x01000016,
    "pagedown": 0x01000017,
    "plus": 0x2B,
})


# ---------- Paths and environment ----------

def xdg_config_home():
    v = os.environ.get("XDG_CONFIG_HOME", "")
    return v if os.path.isabs(v) else os.path.join(os.path.expanduser("~"), ".config")


def xdg_data_home():
    v = os.environ.get("XDG_DATA_HOME", "")
    return v if os.path.isabs(v) else os.path.join(os.path.expanduser("~"), ".local", "share")


def xdg_data_dirs():
    dirs = [xdg_data_home()]
    pf_share = os.environ.get("PF_SHARE", "")
    if pf_share and pf_share not in dirs:
        dirs.append(pf_share)
    for d in os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":"):
        if d and d not in dirs:
            dirs.append(d)
    return dirs


def helper_dirs():
    here = os.path.dirname(os.path.abspath(__file__))
    dirs = [
        os.path.join(os.path.expanduser("~"), ".local", "libexec", "plasma-fusion"),
    ]
    pf_share = os.environ.get("PF_SHARE", "")
    if pf_share:
        dirs.append(os.path.abspath(os.path.join(pf_share, "..", "libexec", "plasma-fusion")))
    dirs.extend([
        "/usr/local/libexec/plasma-fusion",
        "/usr/libexec/plasma-fusion",
        "/usr/lib/plasma-fusion",
        "/run/current-system/sw/libexec/plasma-fusion",
        os.path.abspath(os.path.join(here, "..", "..", "packages", "config-write")),
        os.path.abspath(os.path.join(here, "..", "..", "packages", "apppairs")),
        os.path.abspath(os.path.join(here, "..", "..", "packages", "workspacesets")),
    ])
    return dirs


def find_helper(name):
    for d in helper_dirs():
        cand = os.path.join(d, name)
        if os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    found = shutil.which(name)
    if found and os.path.isfile(found) and os.access(found, os.X_OK):
        return found
    return None


def find_layout_script(name):
    for base in xdg_data_dirs():
        for theme in (DARK_LNF, LIGHT_LNF):
            cand = os.path.join(base, "plasma", "look-and-feel", theme, "contents", "layouts", name)
            if os.path.isfile(cand):
                return cand
    here = os.path.dirname(os.path.abspath(__file__))
    cand = os.path.abspath(os.path.join(here, "..", "..", "packages", "look-and-feel", "common", "contents", "layouts", name))
    return cand if os.path.isfile(cand) else None


def has_full_profile_marker():
    for base in xdg_data_dirs():
        if os.path.isfile(os.path.join(base, "plasma-fusion", "full-profile")):
            return True
    return False


# ---------- Safe file I/O ----------

def read_regular_bounded(path, max_bytes=MAX_FILE_SIZE):
    """Read a regular non-symlink file bounded to max_bytes, refusing symlinks/FIFOs/devices."""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(path, flags)
    except OSError as exc:
        if exc.errno == errno.ELOOP:
            raise ValueError("symbolic links are not supported") from exc
        raise ValueError(exc.strerror or str(exc)) from exc
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise ValueError("not a regular file")
        chunks = []
        total = 0
        limit = max_bytes + 1
        while total < limit:
            chunk = os.read(fd, min(65536, limit - total))
            if not chunk:
                break
            chunks.append(chunk)
            total += len(chunk)
        if total > max_bytes:
            raise ValueError(f"file exceeds maximum size of {max_bytes // (1024 * 1024)} MiB")
        return b"".join(chunks)
    finally:
        os.close(fd)


def read_stdin_bounded(max_bytes=MAX_FILE_SIZE):
    buf = sys.stdin.buffer.read(max_bytes + 1)
    if len(buf) > max_bytes:
        raise ValueError(f"input exceeds maximum size of {max_bytes // (1024 * 1024)} MiB")
    return buf


def check_target_not_symlink_or_special(path):
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return
    except OSError as exc:
        raise ValueError(exc.strerror or str(exc)) from exc
    if stat.S_ISLNK(st.st_mode):
        raise ValueError("refusing to write through a symbolic link")
    if not stat.S_ISREG(st.st_mode):
        raise ValueError("target exists and is not a regular file")


def atomic_write_bytes(path, data, mode=0o600):
    check_target_not_symlink_or_special(path)
    parent = os.path.dirname(os.path.abspath(path))
    if not os.path.isdir(parent):
        raise ValueError(f"parent directory does not exist: {parent}")
    fd, tmp_path = tempfile.mkstemp(prefix=".plasma-fusion-tmp.", dir=parent)
    try:
        os.fchmod(fd, mode)
        view = memoryview(data)
        written = 0
        while written < len(data):
            n = os.write(fd, view[written:])
            if n <= 0:
                raise OSError("short write")
            written += n
        os.fsync(fd)
        os.close(fd)
        fd = -1
        check_target_not_symlink_or_special(path)
        os.replace(tmp_path, path)
    except Exception:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


# ---------- Qt key sequence parsing / formatting ----------

def _is_valid_unicode_key_cp(cp):
    return (
        0x21 <= cp <= 0xFFFF
        and not (0x7F <= cp <= 0x9F)
        and not (0xD800 <= cp <= 0xDFFF)
        and not chr(cp).isspace()
    )


def parse_key_sequence(text):
    """Parse a single-chord Qt PortableText shortcut into a Qt combined key int, or None."""
    if not isinstance(text, str):
        return None
    s = text.strip()
    if not s or any(ord(c) < 0x20 or 0x7F <= ord(c) <= 0x9F for c in s):
        return None
    # Allow single comma key ("," or "Ctrl+,") while rejecting multi-chord sequences ("Ctrl+A, B").
    if "," in s and not (s == "," or s.endswith("+,")):
        return None
    # Handle trailing literal '+' (e.g. "Meta++").
    if s.endswith("++"):
        tokens = s[:-2].split("+") + ["Plus"]
    elif s == "+":
        tokens = ["Plus"]
    else:
        tokens = s.split("+")
    if not tokens or any(not tok for tok in tokens):
        return None
    mods = 0
    for tok in tokens[:-1]:
        m = QT_MOD_BY_NAME.get(tok.lower())
        if m is None or (mods & m):
            return None
        mods |= m
    key_tok = tokens[-1]
    key_low = key_tok.lower()
    if key_low in QT_NAME_TO_KEY:
        key_code = QT_NAME_TO_KEY[key_low]
    elif len(key_tok) == 1 and _is_valid_unicode_key_cp(ord(key_tok)):
        up = key_tok.upper()
        key_code = ord(up) if len(up) == 1 else ord(key_tok)
    else:
        return None
    return mods | key_code


def format_key_sequence(code):
    """Format a Qt combined key int into canonical QKeySequence::PortableText."""
    if not isinstance(code, int) or isinstance(code, bool) or code <= 0:
        return ""
    if (code & QT_MOD_MASK) & ~QT_KNOWN_MOD_MASK:
        return ""
    parts = [name for mask, name in QT_MODS_ORDER if code & mask]
    key = code & ~QT_MOD_MASK
    if key in QT_KEY_TO_NAME:
        parts.append(QT_KEY_TO_NAME[key])
    elif _is_valid_unicode_key_cp(key):
        ch = chr(key)
        up = ch.upper()
        parts.append(up if len(up) == 1 else ch)
    else:
        return ""
    return "+".join(parts)


# ---------- D-Bus / KGlobalAccel / PlasmaShell helpers ----------

def has_session_bus():
    if os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        return True
    rt = os.environ.get("XDG_RUNTIME_DIR", "")
    return bool(rt and os.path.exists(os.path.join(rt, "bus")))


def run_busctl(args, expect_json=False, timeout=10):
    if not has_session_bus() or not shutil.which("busctl"):
        return False, ""
    cmd = ["busctl", "--user"]
    if expect_json:
        cmd.append("--json=short")
    cmd.extend(args)
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return False, ""
    if proc.returncode != 0:
        return False, proc.stderr.strip()
    if expect_json:
        try:
            return True, json.loads(proc.stdout)
        except ValueError:
            return False, proc.stdout
    return True, proc.stdout.strip()


def dbus_has_owner(name):
    ok, data = run_busctl(["call", "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner", "s", name], expect_json=True)
    return bool(ok and isinstance(data, dict) and data.get("data") == [True])


def kga_available():
    return dbus_has_owner("org.kde.kglobalaccel")


def plasmashell_available():
    return dbus_has_owner("org.kde.plasmashell")


def kwin_available():
    return dbus_has_owner("org.kde.KWin")


def kga_component_shortcut_names(component):
    if component == "kwin":
        path = "/component/kwin"
    else:
        ok, data = run_busctl(["call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel", "getComponent", "s", component], expect_json=True)
        if not ok or not isinstance(data, dict) or not data.get("data"):
            return None
        path = data["data"][0]
        if not isinstance(path, str) or not path.startswith("/"):
            return None
    ok, data = run_busctl(["call", "org.kde.kglobalaccel", path, "org.kde.kglobalaccel.Component", "shortcutNames"], expect_json=True)
    if not ok or not isinstance(data, dict) or not data.get("data"):
        return None
    names = data["data"][0]
    return list(names) if isinstance(names, list) else None


def kga_shortcut_keys(component, action, unsupported=None):
    """Return list of Qt combined int key codes for (component, action), or None on D-Bus failure."""
    ok, data = run_busctl(
        ["call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel",
         "shortcutKeys", "as", "4", component, action, "", ""],
        expect_json=True,
    )
    if not ok or not isinstance(data, dict) or not data.get("data"):
        return None
    seqs = data["data"][0]
    if not isinstance(seqs, list):
        return []
    out = []
    for item in seqs:
        # busctl json represents (ai) as [[k0, k1, k2, k3]] or [k0, k1, k2, k3] depending on version.
        codes = item[0] if (isinstance(item, list) and len(item) == 1 and isinstance(item[0], list)) else item
        if isinstance(codes, list) and codes:
            if any(isinstance(k, int) and k > 0 for k in codes[1:]):
                if unsupported is not None:
                    unsupported.append(codes)
                continue
            first = codes[0]
            if isinstance(first, int) and first > 0 and first not in out:
                out.append(first)
    return out


_LAST_KGA_WRITE_OUTCOME = "refused"


def kga_set_foreign_shortcut_keys(component, action, codes, verify=True):
    """Set global shortcut keys using 4-int zero-padded (ai) structures and confirm write."""
    global _LAST_KGA_WRITE_OUTCOME
    _LAST_KGA_WRITE_OUTCOME = "refused"
    expected = [int(c) for c in codes if isinstance(c, int) and c > 0]
    args = [
        "call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel",
        "setForeignShortcutKeys", "asa(ai)", "4", component, action, "", "", str(len(expected)),
    ]
    for code in expected:
        args.extend(["4", str(code), "0", "0", "0"])
    ok, _ = run_busctl(args, expect_json=False)
    if not ok:
        return False
    if not verify:
        _LAST_KGA_WRITE_OUTCOME = "verified"
        return True
    names = kga_component_shortcut_names(component)
    if names is None:
        _LAST_KGA_WRITE_OUTCOME = "unconfirmed"
        return False
    if action not in names:
        _LAST_KGA_WRITE_OUTCOME = "mismatch"
        return False
    unsupported = []
    after = kga_shortcut_keys(component, action, unsupported=unsupported)
    if after is None:
        _LAST_KGA_WRITE_OUTCOME = "unconfirmed"
        return False
    if not unsupported and sorted(after) == sorted(expected):
        _LAST_KGA_WRITE_OUTCOME = "verified"
        return True
    _LAST_KGA_WRITE_OUTCOME = "mismatch"
    return False


def kga_global_shortcuts_by_key(code):
    """Return list of (component, action) pairs currently holding Qt key code, or None on error."""
    ok, data = run_busctl(
        ["call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel",
         "globalShortcutsByKey", "(ai)(i)", "4", str(int(code)), "0", "0", "0", "0"],
        expect_json=True,
    )
    if not ok or not isinstance(data, dict) or not data.get("data"):
        return None
    infos = data["data"][0]
    if not isinstance(infos, list):
        return []
    out = []
    for entry in infos:
        if isinstance(entry, list) and len(entry) >= 3:
            act, comp = str(entry[0]), str(entry[2])
            if comp and act:
                out.append((comp, act))
    return out


def kga_unregister(component, action):
    ok, _ = run_busctl(
        ["call", "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel", "unregister", "ss", component, action],
        expect_json=False,
    )
    return ok


def _last_nonempty_line(text):
    """Return the last non-empty CR/LF-delimited line without splitting on U+2028/U+2029."""
    lines = [ln.strip(" \t") for ln in _split_ini_lines(str(text)) if ln.strip(" \t")]
    return lines[-1] if lines else ""


def _plasmashell_eval_gio(script, timeout=25):
    """Invoke org.kde.PlasmaShell.evaluateScript in-process over GDBus (avoids Linux MAX_ARG_STRLEN)."""
    try:
        from gi.repository import Gio, GLib
    except ImportError:
        return None
    try:
        addr = os.environ.get("DBUS_SESSION_BUS_ADDRESS")
        if addr:
            conn = Gio.DBusConnection.new_for_address_sync(
                addr,
                Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
                None,
                None,
            )
        else:
            conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        res = conn.call_sync(
            "org.kde.plasmashell",
            "/PlasmaShell",
            "org.kde.PlasmaShell",
            "evaluateScript",
            GLib.Variant("(s)", (script,)),
            GLib.VariantType("(s)"),
            Gio.DBusCallFlags.NONE,
            int(timeout * 1000),
            None,
        )
        (text,) = res.unpack()
        return True, _last_nonempty_line(text)
    except Exception as exc:
        return False, str(exc)


def _dbus_unix_socket_address():
    """Return a socket.AF_UNIX connect target for the session D-Bus, or None."""
    addr = os.environ.get("DBUS_SESSION_BUS_ADDRESS")
    if not addr:
        rt = os.environ.get("XDG_RUNTIME_DIR")
        if rt:
            cand = os.path.join(rt, "bus")
            if os.path.exists(cand):
                return cand
        return None
    for part in addr.split(";"):
        part = part.strip()
        if not part.startswith("unix:"):
            continue
        params = {}
        for item in part[5:].split(","):
            if "=" in item:
                k, v = item.split("=", 1)
                params[k] = _url_unquote(v)
        if "path" in params and params["path"]:
            return params["path"]
        if "abstract" in params and params["abstract"]:
            return "\0" + params["abstract"]
    return None


def _dbus_align(buf, n):
    rem = len(buf) % n
    if rem:
        buf.extend(b"\x00" * (n - rem))


def _dbus_pack_method_call(serial, dest, path, iface, member, string_arg=None):
    """Build a little-endian D-Bus v1 METHOD_CALL frame."""
    body = b""
    if string_arg is not None:
        sb = string_arg.encode("utf-8")
        body = struct.pack("<I", len(sb)) + sb + b"\x00"

    fields = bytearray()
    header_entries = [
        (1, b"o", path),
        (2, b"s", iface),
        (3, b"s", member),
        (6, b"s", dest),
    ]
    if string_arg is not None:
        header_entries.append((8, b"g", "s"))
    for code, sig, val in header_entries:
        _dbus_align(fields, 8)
        vb = val.encode("utf-8")
        fields.append(code)
        fields.append(len(sig))
        fields.extend(sig)
        fields.append(0)
        if sig == b"g":
            fields.append(len(vb))
            fields.extend(vb)
            fields.append(0)
        else:
            _dbus_align(fields, 4)
            fields.extend(struct.pack("<I", len(vb)))
            fields.extend(vb)
            fields.append(0)

    hdr = bytearray(struct.pack("<BBBBIII", ord("l"), 1, 0, 1, len(body), serial, len(fields)))
    hdr.extend(fields)
    _dbus_align(hdr, 8)
    hdr.extend(body)
    return bytes(hdr)


def _dbus_recv_exact(sock, n):
    chunks = []
    got = 0
    while got < n:
        chunk = sock.recv(n - got)
        if not chunk:
            raise EOFError("D-Bus connection closed unexpectedly")
        chunks.append(chunk)
        got += len(chunk)
    return b"".join(chunks)


def _dbus_read_reply(sock, expected_serial):
    """Read D-Bus frames until the reply matching expected_serial arrives."""
    while True:
        fixed = _dbus_recv_exact(sock, 16)
        endian = "<" if fixed[0] == ord("l") else ">"
        msg_type = fixed[1]
        body_len, _serial, fields_len = struct.unpack(endian + "III", fixed[4:16])
        pad = (8 - (fields_len % 8)) % 8
        rest = _dbus_recv_exact(sock, fields_len + pad + body_len)
        fields_buf = rest[:fields_len]
        body = rest[fields_len + pad:]

        reply_serial = None
        error_name = None
        pos = 0
        while pos < fields_len:
            rem = pos % 8
            if rem:
                pos += 8 - rem
            if pos >= fields_len:
                break
            code = fields_buf[pos]
            pos += 1
            sig_len = fields_buf[pos]
            pos += 1
            sig = fields_buf[pos:pos + sig_len].decode("ascii", errors="replace")
            pos += sig_len + 1
            if sig == "u":
                rem4 = pos % 4
                if rem4:
                    pos += 4 - rem4
                val = struct.unpack(endian + "I", fields_buf[pos:pos + 4])[0]
                pos += 4
                if code == 5:
                    reply_serial = val
            elif sig in ("s", "o"):
                rem4 = pos % 4
                if rem4:
                    pos += 4 - rem4
                slen = struct.unpack(endian + "I", fields_buf[pos:pos + 4])[0]
                pos += 4
                sval = fields_buf[pos:pos + slen].decode("utf-8", errors="replace")
                pos += slen + 1
                if code == 4:
                    error_name = sval
            elif sig == "g":
                glen = fields_buf[pos]
                pos += 1 + glen + 1
            else:
                break

        if reply_serial != expected_serial:
            continue
        text = ""
        if len(body) >= 4:
            slen = struct.unpack(endian + "I", body[:4])[0]
            if 4 + slen <= len(body):
                text = body[4:4 + slen].decode("utf-8", errors="replace")
        if msg_type == 2:
            return True, text
        return False, text or error_name or "D-Bus error"


def _plasmashell_eval_dbus_socket(script, timeout=25):
    """Invoke org.kde.PlasmaShell.evaluateScript directly over the session D-Bus Unix socket."""
    target = _dbus_unix_socket_address()
    if target is None:
        return None
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
            sock.settimeout(timeout)
            sock.connect(target)
            uid_hex = str(os.geteuid()).encode("ascii").hex().encode("ascii")
            sock.sendall(b"\x00AUTH EXTERNAL " + uid_hex + b"\r\n")
            line = bytearray()
            while not line.endswith(b"\r\n"):
                ch = sock.recv(1)
                if not ch:
                    return False, "D-Bus SASL handshake closed"
                line.extend(ch)
                if len(line) > 4096:
                    return False, "D-Bus SASL handshake response too long"
            if not line.startswith(b"OK "):
                return False, f"D-Bus authentication failed: {line.decode('utf-8', errors='replace').strip()}"
            sock.sendall(b"BEGIN\r\n")
            sock.sendall(_dbus_pack_method_call(
                1, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello",
            ))
            ok_hello, hello_out = _dbus_read_reply(sock, 1)
            if not ok_hello:
                return False, f"D-Bus Hello failed: {hello_out}"
            sock.sendall(_dbus_pack_method_call(
                2, "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell", "evaluateScript", script,
            ))
            ok, text = _dbus_read_reply(sock, 2)
            if not ok:
                return False, text
            return True, _last_nonempty_line(text)
    except (OSError, EOFError) as exc:
        return False, str(exc)


def plasmashell_eval(script, timeout=25):
    if not has_session_bus():
        return False, "no D-Bus session bus"
    gio_res = _plasmashell_eval_gio(script, timeout=timeout)
    if gio_res is not None:
        return gio_res
    sock_res = _plasmashell_eval_dbus_socket(script, timeout=timeout)
    if sock_res is not None:
        return sock_res
    if len(script.encode("utf-8")) > 100_000:
        return False, "script exceeds process argument limit on non-Unix session bus"
    ok, data = run_busctl(
        ["call", "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell", "evaluateScript", "s", script],
        expect_json=True,
        timeout=timeout,
    )
    if not ok or not isinstance(data, dict) or not data.get("data"):
        return False, str(data)
    return True, _last_nonempty_line(data["data"][0])


def js_json_literal(obj):
    """Serialize JSON safe to embed inside a QJSEngine script (escaping U+2028 and U+2029)."""
    raw = json.dumps(obj, separators=(",", ":"), ensure_ascii=False)
    return raw.replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")


# ---------- KConfig read / write helpers ----------

def _kconfig_unescape(text):
    """Decode KConfigIniBackend escapes (\\s, \\t, \\n, \\r, \\\\, \\xHH) once."""
    if "\\" not in text:
        return text
    out = bytearray()
    raw = text.encode("utf-8")
    i = 0
    n = len(raw)
    while i < n:
        if raw[i] == 0x5C and i + 1 < n:
            nxt = raw[i + 1]
            if nxt == ord("s"):
                out.append(0x20)
                i += 2
                continue
            if nxt == ord("t"):
                out.append(0x09)
                i += 2
                continue
            if nxt == ord("n"):
                out.append(0x0A)
                i += 2
                continue
            if nxt == ord("r"):
                out.append(0x0D)
                i += 2
                continue
            if nxt == 0x5C:
                out.append(0x5C)
                i += 2
                continue
            if nxt == ord("x") and i + 3 < n:
                hx = raw[i + 2 : i + 4]
                if all(c in b"0123456789abcdefABCDEF" for c in hx):
                    out.append(int(hx, 16))
                    i += 4
                    continue
        out.append(raw[i])
        i += 1
    return out.decode("utf-8", errors="replace")


def _kconfig_escape(text):
    """Encode a string for KConfigIniBackend on-disk storage."""
    if not text:
        return ""
    s = (
        text.replace("\\", "\\\\")
        .replace("\t", "\\t")
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )
    if s.startswith(" "):
        s = "\\s" + s[1:]
    if s.endswith(" "):
        s = s[:-1] + "\\s"
    return s


def _split_ini_lines(text):
    """Split INI text on CR/LF only, preserving U+2028/U+2029 inside values."""
    if not text:
        return []
    norm = text.replace("\r\n", "\n").replace("\r", "\n")
    if norm.endswith("\n"):
        norm = norm[:-1]
    return norm.split("\n")


def parse_kconfig_text(text):
    """Parse INI/KConfig text into {(group_header, key): value} (None for [$d] deleted entries)."""
    out = {}
    group = ""
    for raw in _split_ini_lines(text):
        line = raw.strip(" \t")
        if not line or line.startswith("#"):
            continue
        if line.startswith("["):
            while line.endswith("]") and line.rfind("[$") > 0 and line.rfind("[$") == line.rfind("["):
                line = line[: line.rfind("[$")]
            group = line[1:-1]
            continue
        if "=" not in line:
            if line.endswith("]") and "[$" in line and "d" in line[line.index("[$"):]:
                out[(group, line[: line.index("[")])] = None
            continue
        key, value = line.split("=", 1)
        key, value = key.strip(" \t"), _kconfig_unescape(value.strip(" \t"))
        if key.endswith("]") and "[" in key:
            opts = key[key.index("[") + 1: -1]
            if not opts.startswith("$"):
                continue
            key = key[: key.index("[")]
            if "d" in opts:
                out[(group, key)] = None
                continue
        out[(group, key)] = value
    return out


def read_kconfig_file(filename):
    path = os.path.join(xdg_config_home(), filename)
    try:
        data = read_regular_bounded(path, max_bytes=MAX_KCONFIG_FILE_SIZE)
    except ValueError:
        return {}
    return parse_kconfig_text(data.decode("utf-8", errors="replace"))


def _edit_ini_offline(path, group_header, key, value, delete=False):
    """Update one key in a KConfig INI file atomically when kwriteconfig6 is unavailable or value is large."""
    encoded = "" if delete else _kconfig_escape(value)
    lines = []
    if os.path.exists(path):
        raw = read_regular_bounded(path, max_bytes=MAX_KCONFIG_FILE_SIZE)
        lines = _split_ini_lines(raw.decode("utf-8", errors="replace"))
    target_header = f"[{group_header}]"
    out = []
    in_group = False
    found_group = False
    written = False
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if in_group and not written and not delete:
                out.append(f"{key}={encoded}")
                written = True
            in_group = (stripped == target_header)
            if in_group:
                found_group = True
            out.append(line)
            continue
        if in_group and "=" in stripped:
            k = stripped.split("=", 1)[0].strip()
            if k == key:
                if not delete and not written:
                    out.append(f"{key}={encoded}")
                    written = True
                continue
        out.append(line)
    if in_group and not written and not delete:
        out.append(f"{key}={encoded}")
        written = True
    if not found_group and not delete:
        if out and out[-1] != "":
            out.append("")
        out.append(target_header)
        out.append(f"{key}={encoded}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    atomic_write_bytes(path, ("\n".join(out) + ("\n" if out else "")).encode("utf-8"), mode=0o600)


def config_write(filename, groups, key, value=None, delete=False, val_type=None):
    """Write a KConfig setting via plasma-fusion-config-write (or atomically offline for large values)."""
    if isinstance(groups, str):
        groups = [groups]
    val_str = "" if value is None else str(value)
    writer = find_helper("plasma-fusion-config-write")
    # Values above 100 KiB risk hitting Linux MAX_ARG_STRLEN (128 KiB) via argv; write atomically instead.
    if writer and shutil.which("kwriteconfig6") and (delete or len(val_str.encode("utf-8")) <= 100_000):
        cmd = [writer, "--file", filename]
        for g in groups:
            cmd.extend(["--group", g])
        cmd.extend(["--key", key])
        if val_type:
            cmd.extend(["--type", val_type])
        if delete:
            cmd.append("--delete")
        else:
            cmd.extend(["--", val_str])
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(f"plasma-fusion-config-write failed: {proc.stderr.strip()}")
        return
    path = os.path.join(xdg_config_home(), filename)
    _edit_ini_offline(path, "][".join(groups), key, val_str, delete=delete)


def parse_bool(val, default):
    if val is None or val == "":
        return default
    return str(val).strip().lower() not in ("false", "0", "no", "off")


def parse_int(val, default):
    if val is None or val == "":
        return default
    try:
        return int(str(val).strip())
    except ValueError:
        return default


def parse_color_hex(val):
    if not val:
        return None
    s = str(val).strip()
    if re.fullmatch(r"#[0-9a-fA-F]{6}", s):
        return s.lower()
    parts = [p.strip() for p in s.split(",")]
    if len(parts) in (3, 4):
        try:
            nums = [int(p) for p in parts]
        except ValueError:
            return None
        if len(nums) == 4 and nums[3] == 0:
            return None
        if all(0 <= n <= 255 for n in nums[:3]):
            return f"#{nums[0]:02x}{nums[1]:02x}{nums[2]:02x}"
    return None


def hex_to_rgb_csv(hex_color):
    s = hex_color.lstrip("#")
    return f"{int(s[0:2], 16)},{int(s[2:4], 16)},{int(s[4:6], 16)}"


# ---------- Offline kglobalshortcutsrc helpers ----------

def _kconfig_split_list(text):
    """Split a KConfig serialized QStringList on unescaped commas (\\, and \\\\)."""
    items = []
    buf = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "\\" and i + 1 < n:
            buf.append(text[i + 1])
            i += 2
            continue
        if ch == ",":
            items.append("".join(buf))
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1
    items.append("".join(buf))
    return items


def _kconfig_join_list(items):
    """Serialize items to match KConfigGroup::writeEntry(QStringList)."""
    out = []
    for item in items:
        out.append(item.replace("\\", "\\\\").replace(",", "\\,"))
    return ",".join(out)


def _kglobalshortcutsrc_parse():
    cfg = read_kconfig_file("kglobalshortcutsrc")
    # Map (comp, action) -> (codes, group_header, default_part, friendly_part, is_service, unparsed)
    table = {}
    for (group, action), raw in cfg.items():
        if raw is None or not action or action == "_k_friendly_name":
            continue
        is_service = group.startswith("services][")
        comp = group[len("services]["):] if is_service else group
        if is_service:
            active_str, default_part, friendly_part = raw, "", ""
        else:
            parts = _kconfig_split_list(raw)
            active_str = parts[0] if parts else ""
            default_part = parts[1] if len(parts) > 1 else "none"
            friendly_part = ",".join(parts[2:]) if len(parts) > 2 else action
        codes = []
        unparsed = []
        if active_str and active_str != "none":
            for tok in active_str.replace("\\t", "\t").split("\t"):
                tok = tok.strip()
                if not tok or tok == "none":
                    continue
                code = parse_key_sequence(tok)
                if code is None:
                    unparsed.append(tok)
                elif code not in codes:
                    codes.append(code)
        table[(comp, action)] = (codes, group, default_part, friendly_part, is_service, unparsed)
    return table


def _kglobalshortcutsrc_set(component, action, codes, table):
    entry = table.get((component, action))
    if entry is None:
        return False
    _, group, default_part, friendly_part, is_service, _unparsed = entry
    active_str = "\t".join(format_key_sequence(c) for c in codes if format_key_sequence(c)) if codes else "none"
    if is_service:
        val = "" if not codes else active_str
        groups = ["services", component]
    else:
        val = _kconfig_join_list([active_str, default_part, friendly_part])
        groups = group.split("][")
    config_write("kglobalshortcutsrc", groups, action, val)
    table[(component, action)] = (list(codes), group, default_part, friendly_part, is_service, [])
    return True


# ---------- Guided Dynamic-Tiling Shortcut Presets ----------

def preset_index_from_name(name):
    low = (name or "").strip().lower()
    if low in TILING_PRESET_NAMES:
        return TILING_PRESET_NAMES.index(low)
    return 0


def preset_key_for_action(preset_name, action):
    if preset_name not in ("vim", "arrows"):
        return None
    col = 1 if preset_name == "vim" else 2
    for spec in TILING_PRESET_SPECS:
        if spec[0] == action:
            return parse_key_sequence(spec[col])
    return None


def preset_key_label_for_action(preset_name, action):
    if preset_name not in ("vim", "arrows"):
        return ""
    col = 1 if preset_name == "vim" else 2
    for spec in TILING_PRESET_SPECS:
        if spec[0] == action:
            return spec[col]
    return ""


def read_recorded_tiling_preset():
    fusion = read_kconfig_file("plasmafusionrc")
    raw_preset = (fusion.get(("Shortcuts", "TilingPreset")) or "").strip().lower()
    preset = raw_preset if raw_preset in TILING_PRESET_NAMES else "off"
    raw_owned = fusion.get(("Shortcuts", "TilingPresetOwned"))
    has_owned_key = ("Shortcuts", "TilingPresetOwned") in fusion and raw_owned is not None
    owned = [s.strip() for s in (raw_owned or "").split(",") if s.strip()] if has_owned_key else None
    return preset, owned


def write_recorded_tiling_preset(preset_name, owned_actions):
    config_write("plasmafusionrc", ["Shortcuts"], "TilingPreset", preset_name)
    if preset_name != "off":
        # Keep an explicit empty ownership list for an active preset; missing key means legacy state.
        config_write("plasmafusionrc", ["Shortcuts"], "TilingPresetOwned", ",".join(owned_actions))
    else:
        config_write("plasmafusionrc", ["Shortcuts"], "TilingPresetOwned", delete=True)


def _is_preset_owned(action, current_codes, prev_preset, prev_owned):
    if prev_preset not in ("vim", "arrows"):
        return False
    if prev_owned is not None and action not in prev_owned:
        return False
    prev_code = preset_key_for_action(prev_preset, action)
    return bool(prev_code and current_codes == [prev_code])


def evaluate_tiling_preset(target_preset, force=False, clear_all=False, online=None):
    """Plan a dynamic-tiling preset transition without mutating anything.

    Returns dict with keys: online, registered (set), prev_preset, prev_owned, items (list),
    conflicts (list), errors (list), new_owned (list).
    """
    if online is None:
        online = kga_available()
    prev_preset, prev_owned = read_recorded_tiling_preset()
    offline_table = None if online else _kglobalshortcutsrc_parse()

    errors = []
    if online:
        kwin_names = kga_component_shortcut_names("kwin")
        if kwin_names is None:
            errors.append("could not query KWin shortcut names from kglobalaccel")
            return {
                "online": online,
                "registered": set(),
                "prev_preset": prev_preset,
                "prev_owned": prev_owned,
                "items": [],
                "conflicts": [],
                "errors": errors,
                "new_owned": [],
            }
        registered = set(kwin_names)
    else:
        registered = {act for (comp, act) in offline_table if comp == "kwin"}

    def get_current(act):
        if online:
            unsupported = []
            codes = kga_shortcut_keys("kwin", act, unsupported=unsupported)
            return codes, bool(unsupported)
        entry = offline_table.get(("kwin", act))
        if entry is None:
            return [], False
        return list(entry[0]), bool(entry[5])

    def get_holders(code):
        if online:
            return kga_global_shortcuts_by_key(code)
        return [(c, a) for (c, a), (codes, *_rest) in offline_table.items() if code in codes]

    items = []
    conflicts = []
    new_owned = []
    for act, _vim, _arr in TILING_PRESET_SPECS:
        if act not in registered:
            items.append({"action": act, "status": "unregistered", "current": [], "target": None})
            continue
        previously_tracked = prev_preset in ("vim", "arrows") and (prev_owned is None or act in prev_owned)
        current, has_unsupported = get_current(act)
        if current is None:
            msg = f"could not read current shortcut for {act}"
            errors.append(msg)
            items.append({
                "action": act,
                "status": "error",
                "current": [],
                "target": None,
                "previously_tracked": previously_tracked,
                "error": msg,
            })
            continue
        owned_now = (not has_unsupported) and _is_preset_owned(act, current, prev_preset, prev_owned)

        if target_preset == "off":
            if not current and not has_unsupported:
                items.append({"action": act, "status": "unchanged", "current": [], "target": []})
            elif clear_all or owned_now:
                items.append({"action": act, "status": "clear", "current": current, "target": [], "owned_now": owned_now})
            else:
                items.append({"action": act, "status": "preserved", "current": current, "target": current, "has_unsupported": has_unsupported})
            continue

        target_code = preset_key_for_action(target_preset, act)
        target_label = preset_key_label_for_action(target_preset, act)
        if not has_unsupported and current == [target_code]:
            items.append({
                "action": act,
                "status": "already",
                "current": current,
                "target": [target_code],
                "label": target_label,
                "owned_now": owned_now,
            })
            if owned_now:
                new_owned.append(act)
            continue
        if (current or has_unsupported) and not owned_now and not force:
            items.append({
                "action": act,
                "status": "preserved",
                "current": current,
                "target": current,
                "label": target_label,
                "has_unsupported": has_unsupported,
            })
            continue
        if has_unsupported and not owned_now and force:
            msg = f"cannot force-replace multi-chord or unsupported shortcut for {act} (cannot be restored on rollback)"
            errors.append(msg)
            items.append({
                "action": act,
                "status": "error",
                "current": current,
                "target": None,
                "owned_now": False,
                "label": target_label,
                "has_unsupported": True,
                "error": msg,
            })
            continue

        raw_holders = get_holders(target_code)
        if raw_holders is None:
            msg = f"could not check shortcut conflicts for {act} ({target_label})"
            errors.append(msg)
            items.append({
                "action": act,
                "status": "error",
                "current": current,
                "target": None,
                "owned_now": owned_now,
                "label": target_label,
                "error": msg,
            })
            continue
        holders = [(c, a) for (c, a) in raw_holders if not (c == "kwin" and a == act)]
        if holders:
            conflict_str = ", ".join(f"{c} / {a}" for c, a in holders)
            conflicts.append({"action": act, "key": target_label, "holders": holders, "text": conflict_str})
            items.append({
                "action": act,
                "status": "conflict",
                "current": current,
                "target": [] if owned_now else current,
                "release_old": owned_now,
                "label": target_label,
                "conflict": conflict_str,
            })
            continue

        items.append({"action": act, "status": "bind", "current": current, "target": [target_code], "label": target_label, "owned_now": owned_now})
        new_owned.append(act)

    return {
        "online": online,
        "registered": registered,
        "prev_preset": prev_preset,
        "prev_owned": prev_owned,
        "items": items,
        "conflicts": conflicts,
        "errors": errors,
        "new_owned": new_owned,
    }


def apply_tiling_preset(target_preset, dry_run=False, force=False, clear_all=False, require_online=True):
    online = kga_available()
    if require_online and not online:
        raise RuntimeError("kglobalaccel is not running on the session bus; run inside a Plasma session")
    plan = evaluate_tiling_preset(target_preset, force=force, clear_all=clear_all, online=online)
    if dry_run:
        return plan

    offline_table = None if online else _kglobalshortcutsrc_parse()
    applied_owned = []
    unchanged_prev_owned = []
    mutated = []
    retained_prev_owned = []
    errors = list(plan.get("errors", []))
    prev_preset = plan["prev_preset"]

    if (not plan["items"] or target_preset != "off") and errors:
        plan["errors"] = errors
        return plan

    def _write_action(act, codes):
        global _LAST_KGA_WRITE_OUTCOME
        _LAST_KGA_WRITE_OUTCOME = "refused"
        if online:
            ok = kga_set_foreign_shortcut_keys("kwin", act, codes)
            if ok:
                return "verified"
            return _LAST_KGA_WRITE_OUTCOME if _LAST_KGA_WRITE_OUTCOME in ("unconfirmed", "mismatch") else "refused"
        return "verified" if _kglobalshortcutsrc_set("kwin", act, codes, offline_table) else "refused"

    has_confirmed_failure = False
    for item in plan["items"]:
        act = item["action"]
        st = item["status"]
        if st == "error":
            has_confirmed_failure = True
            if item.get("owned_now") or item.get("previously_tracked"):
                retained_prev_owned.append(act)
        elif st == "bind":
            res = _write_action(act, item["target"])
            if res == "verified":
                mutated.append((act, list(item["current"]), bool(item.get("owned_now")), item))
                applied_owned.append(act)
            else:
                item["status"] = "failed"
                errors.append(f"could not assign shortcut for {act}")
                if res != "unconfirmed":
                    has_confirmed_failure = True
                if res != "refused":
                    mutated.append((act, list(item["current"]), bool(item.get("owned_now")), item))
                if res == "unconfirmed":
                    applied_owned.append(act)
                if item.get("owned_now"):
                    retained_prev_owned.append(act)
        elif st == "already":
            if act in plan["new_owned"]:
                applied_owned.append(act)
            if item.get("owned_now"):
                unchanged_prev_owned.append(act)
        elif st == "clear":
            res = _write_action(act, [])
            if res != "verified":
                item["status"] = "failed"
                errors.append(f"could not clear shortcut for {act}")
                if item.get("owned_now"):
                    retained_prev_owned.append(act)
        elif st == "conflict" and item.get("release_old"):
            res = _write_action(act, [])
            if res == "verified":
                mutated.append((act, list(item["current"]), True, item))
            else:
                item["release_failed"] = True
                errors.append(f"could not release previous preset shortcut for {act}")
                if res != "unconfirmed":
                    has_confirmed_failure = True
                if res != "refused":
                    mutated.append((act, list(item["current"]), True, item))
                retained_prev_owned.append(act)

    if target_preset == "off" and retained_prev_owned:
        # Preserve retryable ownership so a subsequent clear can finish removing surviving keys.
        plan["errors"] = errors
        plan["new_owned"] = retained_prev_owned
        write_recorded_tiling_preset(prev_preset, retained_prev_owned)
    elif target_preset != "off" and prev_preset != target_preset and (retained_prev_owned or has_confirmed_failure):
        # Partially failed preset switch: roll back mutated actions so previous preset ownership stays intact.
        restored_owned = list(retained_prev_owned)
        failed_target_rollbacks = []
        for act in unchanged_prev_owned:
            if act not in restored_owned:
                restored_owned.append(act)
        for act, prev_codes, was_owned, item in reversed(mutated):
            rb = _write_action(act, prev_codes)
            if rb in ("verified", "unconfirmed"):
                if rb == "verified":
                    item["status"] = "rolled_back"
                if was_owned and act not in restored_owned:
                    restored_owned.append(act)
            if rb != "verified":
                errors.append(f"could not roll back shortcut for {act}")
                if not was_owned and not prev_codes and act not in failed_target_rollbacks:
                    failed_target_rollbacks.append(act)
        plan["errors"] = errors
        if prev_preset == "off":
            if not failed_target_rollbacks:
                plan["new_owned"] = []
                write_recorded_tiling_preset("off", [])
            else:
                plan["new_owned"] = failed_target_rollbacks
                write_recorded_tiling_preset(target_preset, failed_target_rollbacks)
        else:
            plan["new_owned"] = restored_owned
            write_recorded_tiling_preset(prev_preset, restored_owned)
    else:
        plan["errors"] = errors
        if target_preset != "off" and prev_preset == target_preset:
            for act in retained_prev_owned:
                if act not in applied_owned:
                    applied_owned.append(act)
        plan["new_owned"] = applied_owned if target_preset != "off" else []
        write_recorded_tiling_preset(target_preset, plan["new_owned"])
    return plan


# ---------- Snippets normalization (matches snippets.js) ----------

def _fnv1a_32(text):
    h = 2166136261
    for ch in text:
        h ^= ord(ch)
        h = (h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24))) & 0xFFFFFFFF
    return f"{h:08x}"


def _utf16_len(text):
    """Count UTF-16 code units (matching QString::size() and JavaScript String.length)."""
    return sum(2 if ord(ch) > 0xFFFF else 1 for ch in text)


def _sanitize_surrogates(text):
    """Replace any lone UTF-16 surrogates (U+D800..U+DFFF) with U+FFFD for valid UTF-8 JSON."""
    if not any(0xD800 <= ord(ch) <= 0xDFFF for ch in text):
        return text
    return "".join("\uFFFD" if 0xD800 <= ord(ch) <= 0xDFFF else ch for ch in text)


def _utf16_slice(text, max_units):
    """Prefix of text fitting within max_units UTF-16 code units without splitting surrogate pairs."""
    if _utf16_len(text) <= max_units:
        return text
    out = []
    units = 0
    for ch in text:
        u = 2 if ord(ch) > 0xFFFF else 1
        if units + u > max_units:
            break
        out.append(ch)
        units += u
    return "".join(out)


def _snippet_fallback_title(body):
    flat = ""
    for line in re.split(r"\r?\n", body):
        flat = re.sub(r"\s+", " ", line).strip()
        if flat:
            break
    if _utf16_len(flat) > SNIPPET_FALLBACK_TITLE_LENGTH:
        flat = _utf16_slice(flat, SNIPPET_FALLBACK_TITLE_LENGTH - 1).rstrip() + "\u2026"
    return flat


def _snippet_unique_id(base, used):
    stem = _utf16_slice(base, SNIPPET_MAX_ID_LENGTH)
    cand = stem
    suffix = 2
    while cand in used:
        tag = f"-{suffix}"
        cand = _utf16_slice(stem, max(1, SNIPPET_MAX_ID_LENGTH - len(tag))) + tag
        suffix += 1
    used.add(cand)
    return cand


def normalize_snippets_for_export(raw_json):
    """Parse stored Quick Settings clipboardSnippets JSON into normalized schema v2 list."""
    if not isinstance(raw_json, str) or not raw_json:
        return []
    try:
        parsed = json.loads(raw_json)
    except ValueError:
        return []
    if not isinstance(parsed, list):
        return []
    out = []
    used = set()
    for entry in parsed:
        if len(out) >= SNIPPET_MAX_ITEMS:
            break
        if not isinstance(entry, dict) or not isinstance(entry.get("body"), str):
            continue
        body = _sanitize_surrogates(_utf16_slice(entry["body"], SNIPPET_MAX_BODY))
        if not body.strip():
            continue
        raw_title = entry.get("title")
        title = _sanitize_surrogates(_utf16_slice(re.sub(r"\s+", " ", raw_title).strip(), SNIPPET_MAX_TITLE).strip()) if isinstance(raw_title, str) else ""
        if not title:
            title = _snippet_fallback_title(body)
        raw_tags = entry.get("tags")
        if isinstance(raw_tags, str):
            raw_tags = raw_tags.split(",")
        tags = []
        seen_tags = set()
        if isinstance(raw_tags, list):
            for t in raw_tags[:128]:
                if len(tags) >= SNIPPET_MAX_TAGS or not isinstance(t, str):
                    continue
                tag = _sanitize_surrogates(_utf16_slice(re.sub(r"\s+", " ", t).strip(), SNIPPET_MAX_TAG_LENGTH).strip())
                if not tag or tag.lower() in seen_tags:
                    continue
                seen_tags.add(tag.lower())
                tags.append(tag)
        raw_id = entry.get("id")
        clean_id = _sanitize_surrogates(_utf16_slice(raw_id.strip(), SNIPPET_MAX_ID_LENGTH)) if isinstance(raw_id, str) else ""
        base_id = clean_id if clean_id else f"s-{_fnv1a_32(title + chr(0) + body)}"
        out.append({"id": _snippet_unique_id(base_id, used), "title": title, "tags": tags, "body": body})
    return out


def validate_and_normalize_snippets(value):
    """Strictly validate imported snippets array (rejecting malformed or oversized entries)."""
    if not isinstance(value, list):
        raise ValueError("snippets must be an array")
    if len(value) > SNIPPET_MAX_ITEMS:
        raise ValueError(f"snippets exceeds maximum of {SNIPPET_MAX_ITEMS} items")
    out = []
    used = set()
    allowed_keys = {"id", "title", "tags", "body"}
    for idx, entry in enumerate(value):
        if not isinstance(entry, dict):
            raise ValueError(f"snippets[{idx}] must be an object")
        extra = set(entry.keys()) - allowed_keys
        if extra:
            raise ValueError(f"snippets[{idx}] has unsupported keys: {', '.join(sorted(extra))}")
        body = entry.get("body")
        if not isinstance(body, str) or not body.strip():
            raise ValueError(f"snippets[{idx}].body must be a non-empty string")
        if _utf16_len(body) > SNIPPET_MAX_BODY:
            raise ValueError(f"snippets[{idx}].body exceeds {SNIPPET_MAX_BODY} UTF-16 code units")
        body = _sanitize_surrogates(body)
        raw_title = entry.get("title", "")
        if not isinstance(raw_title, str):
            raise ValueError(f"snippets[{idx}].title must be a string")
        title = re.sub(r"\s+", " ", raw_title).strip()
        if _utf16_len(title) > SNIPPET_MAX_TITLE:
            raise ValueError(f"snippets[{idx}].title exceeds {SNIPPET_MAX_TITLE} UTF-16 code units")
        title = _sanitize_surrogates(title)
        if not title:
            title = _snippet_fallback_title(body)
        raw_tags = entry.get("tags", [])
        if not isinstance(raw_tags, list):
            raise ValueError(f"snippets[{idx}].tags must be an array of strings")
        if len(raw_tags) > SNIPPET_MAX_TAGS:
            raise ValueError(f"snippets[{idx}].tags exceeds {SNIPPET_MAX_TAGS} tags")
        tags = []
        seen_tags = set()
        for tidx, t in enumerate(raw_tags):
            if not isinstance(t, str):
                raise ValueError(f"snippets[{idx}].tags[{tidx}] must be a string")
            tag = re.sub(r"\s+", " ", t).strip()
            if not tag:
                raise ValueError(f"snippets[{idx}].tags[{tidx}] cannot be empty")
            if _utf16_len(tag) > SNIPPET_MAX_TAG_LENGTH:
                raise ValueError(f"snippets[{idx}].tags[{tidx}] exceeds {SNIPPET_MAX_TAG_LENGTH} UTF-16 code units")
            tag = _sanitize_surrogates(tag)
            if tag.lower() not in seen_tags:
                seen_tags.add(tag.lower())
                tags.append(tag)
        raw_id = entry.get("id", "")
        if not isinstance(raw_id, str):
            raise ValueError(f"snippets[{idx}].id must be a string")
        clean_id = raw_id.strip()
        if _utf16_len(clean_id) > SNIPPET_MAX_ID_LENGTH:
            raise ValueError(f"snippets[{idx}].id exceeds {SNIPPET_MAX_ID_LENGTH} UTF-16 code units")
        clean_id = _sanitize_surrogates(clean_id)
        base_id = clean_id if clean_id else f"s-{_fnv1a_32(title + chr(0) + body)}"
        out.append({"id": _snippet_unique_id(base_id, used), "title": title, "tags": tags, "body": body})
    return out


# ---------- App Pairs export / import ----------

def valid_app_id(value):
    return (
        isinstance(value, str)
        and bool(APP_ID_RE.fullmatch(value))
        and not value.startswith(".")
        and ".." not in value
    )


def snap_pair_share(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    val = float(value)
    if not math.isfinite(val) or val <= 0.0 or val >= 1.0:
        return None
    if val < 0.4167:
        return 0.3333
    if val > 0.5833:
        return 0.6667
    return 0.5


def _desktop_entry_key(path, key):
    try:
        data = read_regular_bounded(path, max_bytes=65536).decode("utf-8", errors="replace")
    except ValueError:
        return None
    group = ""
    for line in data.splitlines():
        if line.startswith("["):
            group = line.strip()
            continue
        if group == "[Desktop Entry]" and line.startswith(key + "="):
            return line[len(key) + 1:].strip()
    return None


def _lookup_app_name(app_id):
    for base in xdg_data_dirs():
        cand = os.path.join(base, "applications", app_id)
        if os.path.isfile(cand):
            try:
                with open(cand, "rb") as f:
                    data = f.read(65536).decode("utf-8", errors="replace")
            except OSError:
                continue
            group = ""
            for line in data.splitlines():
                if line.startswith("["):
                    group = line.strip()
                    continue
                if group == "[Desktop Entry]" and line.startswith("Name="):
                    name = " ".join(line[5:].strip().splitlines()).strip()
                    if name:
                        return name
    return app_id[:-len(".desktop")]


def export_app_pairs():
    apps_dir = os.path.join(xdg_data_home(), "applications")
    if not os.path.isdir(apps_dir):
        return []
    pairs = []
    for name in sorted(os.listdir(apps_dir)):
        if not PAIR_FILE_RE.fullmatch(name):
            continue
        full = os.path.join(apps_dir, name)
        if os.path.islink(full):
            continue
        left = _desktop_entry_key(full, "X-PlasmaFusion-PairLeft")
        right = _desktop_entry_key(full, "X-PlasmaFusion-PairRight")
        raw_share = _desktop_entry_key(full, "X-PlasmaFusion-PairShare")
        if not valid_app_id(left) or not valid_app_id(right) or left == right:
            continue
        try:
            share = snap_pair_share(float(raw_share if raw_share is not None else "0.5"))
        except ValueError:
            share = 0.5
        if share is None:
            continue
        if len(pairs) >= APP_PAIRS_MAX:
            raise ValueError(f"more than {APP_PAIRS_MAX} saved app pairs found; remove unused app pairs before exporting")
        pairs.append({"id": name, "left": left, "right": right, "share": share})
    return pairs


def validate_app_pairs(value):
    if not isinstance(value, list):
        raise ValueError("appPairs must be an array")
    if len(value) > APP_PAIRS_MAX:
        raise ValueError(f"appPairs exceeds maximum of {APP_PAIRS_MAX} entries")
    allowed = {"id", "left", "right", "share"}
    out = []
    seen_idless = set()
    seen_ids = set()
    for idx, item in enumerate(value):
        if not isinstance(item, dict):
            raise ValueError(f"appPairs[{idx}] must be an object")
        extra = set(item.keys()) - allowed
        if extra:
            raise ValueError(f"appPairs[{idx}] has unsupported keys: {', '.join(sorted(extra))}")
        pair_id = item.get("id")
        if "id" in item:
            if not isinstance(pair_id, str) or not PAIR_FILE_RE.fullmatch(pair_id):
                raise ValueError(f"appPairs[{idx}].id is not a valid Plasma Fusion app-pair desktop id")
            if pair_id in seen_ids:
                raise ValueError(f"appPairs[{idx}].id duplicates {pair_id}")
            seen_ids.add(pair_id)
        left = item.get("left")
        right = item.get("right")
        if not valid_app_id(left) or not valid_app_id(right):
            raise ValueError(f"appPairs[{idx}] has invalid desktop file id")
        if left == right:
            raise ValueError(f"appPairs[{idx}] lists the same app twice: {left}")
        share = snap_pair_share(item.get("share"))
        if share is None:
            raise ValueError(f"appPairs[{idx}].share must be a number between 0 and 1")
        if pair_id:
            out.append({"id": pair_id, "left": left, "right": right, "share": share})
        elif (left, right) not in seen_idless:
            seen_idless.add((left, right))
            out.append({"left": left, "right": right, "share": share})
    return out


def _safe_exec_helper_path(path):
    if not path or not os.path.isabs(path):
        return False
    return not any(ch in path for ch in ('"', "`", "$", "\\", "%", "\n", "\r"))


def import_app_pairs(pairs, dry_run=False):
    notes = []
    id_remap = {}
    helper = find_helper("plasma-fusion-app-pair")
    if not helper or not _safe_exec_helper_path(helper):
        if pairs:
            notes.append("plasma-fusion-app-pair helper not found; app pairs were skipped")
        return 0, notes, id_remap
    helper_abs = os.path.abspath(helper)
    apps_dir = os.path.join(xdg_data_home(), "applications")
    existing_by_pair = {}
    existing_pair_by_name = {}
    if os.path.isdir(apps_dir):
        for name in sorted(os.listdir(apps_dir)):
            if not PAIR_FILE_RE.fullmatch(name):
                continue
            full = os.path.join(apps_dir, name)
            if os.path.islink(full):
                continue
            left = _desktop_entry_key(full, "X-PlasmaFusion-PairLeft")
            right = _desktop_entry_key(full, "X-PlasmaFusion-PairRight")
            if left and right:
                existing_pair_by_name[name] = (left, right)
                existing_by_pair.setdefault((left, right), []).append(name)

    reserved_exact = {
        p["id"]
        for p in pairs
        if p.get("id") and existing_pair_by_name.get(p["id"]) == (p["left"], p["right"])
    }
    used_dests = set()

    def unused_existing_for_pair(left_id, right_id):
        for cand_name in existing_by_pair.get((left_id, right_id), ()):
            if cand_name not in used_dests and cand_name not in reserved_exact:
                return cand_name
        return None

    written = 0
    for pair in pairs:
        source_id = pair.get("id", "")
        left, right, share = pair["left"], pair["right"], pair["share"]
        share_str = "0.5" if share == 0.5 else f"{share:.4f}"
        dest_name = None
        if source_id and PAIR_FILE_RE.fullmatch(source_id):
            cand_path = os.path.join(apps_dir, source_id)
            if existing_pair_by_name.get(source_id) == (left, right) and source_id not in used_dests:
                dest_name = source_id
            else:
                reusable = unused_existing_for_pair(left, right)
                if reusable:
                    dest_name = reusable
                elif source_id not in existing_pair_by_name and source_id not in used_dests and not os.path.lexists(cand_path):
                    dest_name = source_id
        if not dest_name:
            dest_name = unused_existing_for_pair(left, right)
        if not dest_name:
            digest = hashlib.sha256(f"{left}\0{right}".encode("utf-8")).hexdigest()[:12]
            cand = f"org.plasmafusion.pair-{digest}.desktop"
            suffix = 2
            while cand in existing_pair_by_name or cand in used_dests or os.path.lexists(os.path.join(apps_dir, cand)):
                cand = f"org.plasmafusion.pair-{digest}{suffix}.desktop"
                suffix += 1
            dest_name = cand
        dest = os.path.join(apps_dir, dest_name)
        if dry_run:
            used_dests.add(dest_name)
            existing_pair_by_name[dest_name] = (left, right)
            if source_id and source_id != dest_name:
                id_remap[source_id] = dest_name
            written += 1
            continue
        os.makedirs(apps_dir, exist_ok=True)
        content = (
            "[Desktop Entry]\n"
            "Type=Application\n"
            f"Name={_lookup_app_name(left)} \u00b7 {_lookup_app_name(right)}\n"
            "Comment=App pair: opens both apps side by side\n"
            "Icon=view-split-left-right\n"
            f'Exec="{helper_abs}" open %k\n'
            "NoDisplay=true\n"
            "StartupNotify=false\n"
            f"X-PlasmaFusion-PairLeft={left}\n"
            f"X-PlasmaFusion-PairRight={right}\n"
            f"X-PlasmaFusion-PairShare={share_str}\n"
        )
        atomic_write_bytes(dest, content.encode("utf-8"), mode=0o644)
        used_dests.add(dest_name)
        existing_pair_by_name[dest_name] = (left, right)
        if source_id and source_id != dest_name:
            id_remap[source_id] = dest_name
        written += 1

    if written > 0 and not dry_run and shutil.which("kbuildsycoca6"):
        subprocess.run(["kbuildsycoca6"], capture_output=True, check=False)
    return written, notes, id_remap


# ---------- Workspace Sets export / import ----------

def _ws_store_path():
    return os.path.join(xdg_config_home(), "plasmafusion-workspacesets.json")


def _ws_store_lock_path():
    return os.path.join(xdg_config_home(), "plasmafusion-workspacesets.lock")


@contextmanager
def _ws_store_lock():
    lock_path = _ws_store_lock_path()
    os.makedirs(os.path.dirname(lock_path), exist_ok=True)
    check_target_not_symlink_or_special(lock_path)
    flags = os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(lock_path, flags, 0o600)
    except OSError as exc:
        if exc.errno == errno.ELOOP:
            raise ValueError(f"refusing symbolic link: {lock_path}") from exc
        raise ValueError(f"cannot open workspace sets lock {lock_path}: {exc}") from exc
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise ValueError(f"refusing non-regular workspace sets lock: {lock_path}")
        fcntl.flock(fd, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


def _sanitize_ws_text(raw, max_len, field_label, allow_empty=False):
    if not isinstance(raw, str):
        raise ValueError(f"{field_label} must be a string")
    cleaned = WORKSPACE_SET_CONTROL_BIDI_RE.sub("", raw).strip()
    try:
        cleaned.encode("utf-8")
    except UnicodeEncodeError as exc:
        raise ValueError(f"{field_label} contains invalid Unicode characters") from exc
    if not allow_empty and not cleaned:
        raise ValueError(f"{field_label} cannot be empty")
    if len(cleaned) > max_len:
        raise ValueError(f"{field_label} exceeds {max_len} characters")
    return cleaned


def _validate_ws_fraction(val, label, lo, hi, inclusive_hi=True):
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        raise ValueError(f"{label} must be a finite number")
    try:
        num = float(val)
    except OverflowError as exc:
        # A JSON integer too large for a double is out of range, as a number beyond the limit is.
        raise ValueError(f"{label} is out of range") from exc
    if not math.isfinite(num) or num < lo or (num > hi if inclusive_hi else num >= hi):
        raise ValueError(f"{label} is out of range")
    return num


def validate_workspace_sets(value):
    if not isinstance(value, list):
        raise ValueError("workspaceSets must be an array")
    if len(value) > WORKSPACE_SETS_MAX:
        raise ValueError(f"workspaceSets exceeds maximum of {WORKSPACE_SETS_MAX} entries")
    allowed_set = {"id", "name", "desktopEntry", "apps"}
    allowed_app = {"desktopId", "desktop", "screen", "x", "y", "width", "height"}
    out = []
    seen_ids = set()
    for idx, item in enumerate(value):
        if not isinstance(item, dict):
            raise ValueError(f"workspaceSets[{idx}] must be an object")
        extra = set(item.keys()) - allowed_set
        if extra:
            raise ValueError(f"workspaceSets[{idx}] has unsupported keys: {', '.join(sorted(extra))}")
        set_id = item.get("id")
        if not isinstance(set_id, str) or not WORKSPACE_SET_ID_RE.fullmatch(set_id):
            raise ValueError(f"workspaceSets[{idx}].id is not a valid workspace set id")
        if set_id in seen_ids:
            raise ValueError(f"workspaceSets[{idx}].id duplicates {set_id}")
        seen_ids.add(set_id)
        name = _sanitize_ws_text(item.get("name"), WORKSPACE_SET_NAME_MAX, f"workspaceSets[{idx}].name", allow_empty=False)
        desktop_entry = item.get("desktopEntry", False)
        if not isinstance(desktop_entry, bool):
            raise ValueError(f"workspaceSets[{idx}].desktopEntry must be a boolean")
        raw_apps = item.get("apps")
        if not isinstance(raw_apps, list) or not (WORKSPACE_SET_APPS_MIN <= len(raw_apps) <= WORKSPACE_SET_APPS_MAX):
            raise ValueError(
                f"workspaceSets[{idx}].apps must contain between {WORKSPACE_SET_APPS_MIN} and {WORKSPACE_SET_APPS_MAX} entries"
            )
        apps = []
        for aidx, app in enumerate(raw_apps):
            if not isinstance(app, dict):
                raise ValueError(f"workspaceSets[{idx}].apps[{aidx}] must be an object")
            extra_app = set(app.keys()) - allowed_app
            if extra_app:
                raise ValueError(f"workspaceSets[{idx}].apps[{aidx}] has unsupported keys: {', '.join(sorted(extra_app))}")
            desktop_id = app.get("desktopId")
            if not valid_app_id(desktop_id):
                raise ValueError(f"workspaceSets[{idx}].apps[{aidx}].desktopId is invalid")
            desk = app.get("desktop")
            if not _is_whole_int(desk) or not (WORKSPACE_SET_DESKTOP_MIN <= desk <= WORKSPACE_SET_DESKTOP_MAX):
                raise ValueError(
                    f"workspaceSets[{idx}].apps[{aidx}].desktop must be an integer between "
                    f"{WORKSPACE_SET_DESKTOP_MIN} and {WORKSPACE_SET_DESKTOP_MAX}"
                )
            raw_screen = app.get("screen", "")
            screen = _sanitize_ws_text(raw_screen, WORKSPACE_SET_SCREEN_MAX, f"workspaceSets[{idx}].apps[{aidx}].screen", allow_empty=True)
            x = _validate_ws_fraction(app.get("x"), f"workspaceSets[{idx}].apps[{aidx}].x", 0.0, 1.0, inclusive_hi=False)
            y = _validate_ws_fraction(app.get("y"), f"workspaceSets[{idx}].apps[{aidx}].y", 0.0, 1.0, inclusive_hi=False)
            w = _validate_ws_fraction(app.get("width"), f"workspaceSets[{idx}].apps[{aidx}].width", 0.05, 1.0, inclusive_hi=True)
            h = _validate_ws_fraction(app.get("height"), f"workspaceSets[{idx}].apps[{aidx}].height", 0.05, 1.0, inclusive_hi=True)
            if x + w > 1.001 or y + h > 1.001:
                raise ValueError(f"workspaceSets[{idx}].apps[{aidx}] geometry exceeds screen bounds")
            apps.append({
                "desktopId": desktop_id,
                "desktop": int(desk),
                "screen": screen,
                "x": x,
                "y": y,
                "width": w,
                "height": h,
            })
        out.append({"id": set_id, "name": name, "desktopEntry": desktop_entry, "apps": apps})
    return out


def export_workspace_sets():
    path = _ws_store_path()
    try:
        os.lstat(path)
    except FileNotFoundError:
        return []
    raw_bytes = read_regular_bounded(path, max_bytes=WORKSPACE_SET_STORE_MAX_BYTES)
    try:
        doc = json.loads(raw_bytes.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as exc:
        raise ValueError(f"invalid workspace sets JSON in {path}: {exc}") from exc
    if not isinstance(doc, dict) or not _is_whole_int(doc.get("version")) or doc.get("version") != 1:
        raise ValueError(f"unsupported workspace sets store format in {path}")
    return validate_workspace_sets(doc.get("sets"))


def _merge_workspace_sets_payload(path, normalized):
    check_target_not_symlink_or_special(path)
    existing = []
    if os.path.lexists(path):
        existing = export_workspace_sets()
    merged = list(existing)
    by_id = {s["id"]: i for i, s in enumerate(merged)}
    for item in normalized:
        sid = item["id"]
        if sid in by_id:
            merged[by_id[sid]] = item
        else:
            if len(merged) >= WORKSPACE_SETS_MAX:
                raise ValueError(f"merged workspace sets exceed maximum of {WORKSPACE_SETS_MAX} entries")
            by_id[sid] = len(merged)
            merged.append(item)
    payload = (json.dumps({"version": 1, "sets": merged}, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    if len(payload) > WORKSPACE_SET_STORE_MAX_BYTES:
        raise ValueError("workspace sets store exceeds maximum size of 1 MiB")
    return payload


def import_workspace_sets(sets_in, dry_run=False):
    notes = []
    normalized = validate_workspace_sets(sets_in)
    if not normalized:
        return 0, notes
    path = _ws_store_path()
    if dry_run:
        _merge_workspace_sets_payload(path, normalized)
        return len(normalized), notes

    sycoca_dirty = False
    skipped_desktop_entries = False
    with _ws_store_lock():
        payload = _merge_workspace_sets_payload(path, normalized)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        atomic_write_bytes(path, payload, mode=0o600)

        helper = find_helper("plasma-fusion-workspace-set")
        helper_ok = bool(helper and _safe_exec_helper_path(helper))
        apps_dir = os.path.join(xdg_data_home(), "applications")
        for item in normalized:
            dest = os.path.join(apps_dir, f"org.plasmafusion.workspaceset-{item['id']}.desktop")
            if item["desktopEntry"]:
                if not helper_ok:
                    skipped_desktop_entries = True
                    continue
                os.makedirs(apps_dir, exist_ok=True)
                count = len(item["apps"])
                app_word = "app" if count == 1 else "apps"
                escaped_name = item["name"].replace("\\", "\\\\")
                content = (
                    "[Desktop Entry]\n"
                    "Type=Application\n"
                    f"Name={escaped_name}\n"
                    f"Comment=Workspace set: opens {count} {app_word} in their saved layout\n"
                    "Icon=preferences-desktop-virtualdesktops\n"
                    f'Exec="{os.path.abspath(helper)}" open {item["id"]}\n'
                    "StartupNotify=false\n"
                    "NoDisplay=false\n"
                    f"X-PlasmaFusion-WorkspaceSet={item['id']}\n"
                )
                atomic_write_bytes(dest, content.encode("utf-8"), mode=0o644)
                sycoca_dirty = True
            else:
                try:
                    st = os.lstat(dest)
                    if not stat.S_ISLNK(st.st_mode) and stat.S_ISREG(st.st_mode):
                        os.unlink(dest)
                        sycoca_dirty = True
                except FileNotFoundError:
                    pass
    if skipped_desktop_entries:
        notes.append("plasma-fusion-workspace-set helper not found; workspace set desktop entries were skipped")
    if sycoca_dirty and shutil.which("kbuildsycoca6"):
        subprocess.run(["kbuildsycoca6"], capture_output=True, check=False)
    return len(normalized), notes


def is_valid_auto_float_apps(value):
    if not isinstance(value, str) or len(value) > TILING_AUTO_FLOAT_MAX_LENGTH:
        return False
    for ch in value:
        code = ord(ch)
        if code < 0x20 or code == 0x7F or code in (0x2028, 0x2029):
            return False
    count = 0
    for part in value.split(","):
        item = part.strip()
        if not item:
            continue
        if len(item) > TILING_AUTO_FLOAT_MAX_ENTRY_LENGTH:
            return False
        count += 1
        if count > TILING_AUTO_FLOAT_MAX_ENTRIES:
            return False
    return len(normalize_auto_float_apps(value)) <= TILING_AUTO_FLOAT_MAX_LENGTH


def normalize_auto_float_apps(value):
    items = []
    seen = set()
    for part in value.split(","):
        item = part.strip()
        if not item:
            continue
        low = item.lower()
        if low in seen:
            continue
        seen.add(low)
        items.append(item)
        if len(items) >= TILING_AUTO_FLOAT_MAX_ENTRIES:
            break
    return ", ".join(items)


def _desktop_layouts_path():
    return os.path.join(xdg_config_home(), "plasmafusion-layouts.ini")


def validate_desktop_layouts(value):
    if not isinstance(value, dict):
        raise ValueError("desktopLayouts must be an object")
    if len(value) > DESKTOP_LAYOUTS_MAX:
        raise ValueError(f"too many desktop layouts (max {DESKTOP_LAYOUTS_MAX})")
    normalized = {}
    for desk_id, mode in value.items():
        if not isinstance(desk_id, str) or not DESKTOP_LAYOUT_ID_RE.fullmatch(desk_id):
            raise ValueError(f"desktopLayouts entry has invalid desktop id: {desk_id!r}")
        if not isinstance(mode, str) or mode not in TILING_DEFAULT_LAYOUT_SET:
            raise ValueError(f"desktopLayouts[{desk_id!r}] has invalid layout mode: {mode!r}")
        normalized[desk_id] = mode
    return normalized


def export_desktop_layouts():
    path = _desktop_layouts_path()
    try:
        os.lstat(path)
    except FileNotFoundError:
        return {}
    raw = read_regular_bounded(path, max_bytes=DESKTOP_LAYOUTS_STORE_MAX_BYTES)
    try:
        text = raw.decode("utf-8", errors="replace")
    except ValueError as exc:
        raise ValueError(f"desktop layouts file is not valid UTF-8: {exc}") from exc
    out = {}
    current_group = ""
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(("#", ";")):
            continue
        if line.startswith("[") and line.endswith("]"):
            current_group = line[1:-1].strip()
            continue
        if current_group != "DesktopLayouts":
            continue
        if "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        mode = val.strip().lower()
        if DESKTOP_LAYOUT_ID_RE.fullmatch(key) and mode in TILING_DEFAULT_LAYOUT_SET:
            if key not in out and len(out) >= DESKTOP_LAYOUTS_MAX:
                continue
            out[key] = mode
    return out


def import_desktop_layouts(layouts_in, dry_run=False):
    normalized = validate_desktop_layouts(layouts_in)
    if not normalized:
        return 0, []
    notes = []
    path = _desktop_layouts_path()
    check_target_not_symlink_or_special(path)
    existing = export_desktop_layouts()
    merged = dict(existing)
    for desk_id, mode in normalized.items():
        if desk_id not in merged and len(merged) >= DESKTOP_LAYOUTS_MAX:
            raise ValueError(f"merging desktopLayouts would exceed maximum of {DESKTOP_LAYOUTS_MAX} entries")
        merged[desk_id] = mode
    if dry_run:
        return len(normalized), notes
    lines = ["[DesktopLayouts]"]
    for desk_id in sorted(merged):
        lines.append(f"{desk_id}={merged[desk_id]}")
    content = ("\n".join(lines) + "\n").encode("utf-8")
    atomic_write_bytes(path, content, mode=0o600)
    if kwin_available():
        run_busctl(["call", "org.kde.KWin", "/KWin", "org.kde.KWin", "reconfigure"])
    return len(normalized), notes


def remap_layout_app_pair_ids(layout, id_remap):
    """Return a copy of layout with dock launcher references updated per id_remap."""
    if not id_remap or not isinstance(layout, dict):
        return layout
    cloned = json.loads(json.dumps(layout))

    def remap_token(token):
        nl = token.rfind("\n")
        if nl > 0 and token[nl - 1] == "]":
            prefix = token[:nl + 1]
            body = token[nl + 1:]
        else:
            prefix = ""
            body = token
        if body.startswith("applications:"):
            old_id = body[len("applications:"):]
            if old_id in id_remap:
                return prefix + "applications:" + id_remap[old_id]
        return token

    for panel in cloned.get("panels") or []:
        for widget in panel.get("widgets") or []:
            if widget.get("type") != "org.plasmafusion.dock":
                continue
            for grp in widget.get("config") or []:
                keys = grp.get("keys")
                if not isinstance(keys, dict):
                    continue
                if isinstance(keys.get("launchers"), str):
                    keys["launchers"] = ",".join(remap_token(tok) for tok in keys["launchers"].split(","))
                if isinstance(keys.get("keepRequest"), str) and ":" in keys["keepRequest"]:
                    nonce, rest = keys["keepRequest"].split(":", 1)
                    keys["keepRequest"] = f"{nonce}:{remap_token(rest)}"
    return cloned


# ---------- Quick Settings & Snippets export / import ----------

_QS_READ_SCRIPT = r"""
var best = null, bestRev = -1, bestOnScreen = false;
var ps = panels();
function toList(v) {
    if (v === undefined || v === null || v === "") return [];
    if (Array.isArray(v)) return v.map(String).filter(function (s) { return s !== ""; });
    return String(v).split(",").map(function (s) { return s.trim(); }).filter(function (s) { return s !== ""; });
}
for (var i = 0; i < ps.length; ++i) {
    var onScreen = ps[i].screen >= 0 && ps[i].screen < screenCount;
    var ws = ps[i].widgets("org.plasmafusion.quicksettings");
    for (var j = 0; j < ws.length; ++j) {
        ws[j].currentConfigGroup = ["General"];
        var rev = Math.max(0, Number(ws[j].readConfig("sharedRevision", 0)) || 0);
        if (!best || rev > bestRev || (rev === bestRev && onScreen && !bestOnScreen)) {
            best = ws[j];
            bestRev = rev;
            bestOnScreen = onScreen;
        }
    }
}
if (!best) {
    print(JSON.stringify({ found: false }));
} else {
    best.currentConfigGroup = ["General"];
    var width = Number(best.readConfig("popupWidth", 356));
    print(JSON.stringify({
        found: true,
        tileOrder: toList(best.readConfig("tileOrder", "")),
        hiddenTiles: toList(best.readConfig("hiddenTiles", "")),
        addedTiles: toList(best.readConfig("addedTiles", "")),
        popupWidth: isFinite(width) && width > 0 ? Math.round(width) : 356,
        clipboardSnippets: String(best.readConfig("clipboardSnippets", "")),
        lastVpnConnection: String(best.readConfig("lastVpnConnection", "")),
        lockedA2dpDevices: String(best.readConfig("lockedA2dpDevices", "")),
        airplaneRestore: String(best.readConfig("airplaneRestore", ""))
    }));
}
"""


def _filter_tiles(raw_list):
    out = []
    for item in raw_list:
        s = str(item).strip()
        if s in QUICKSETTINGS_TILE_SET and s not in out:
            out.append(s)
    return out


def _read_appletsrc_quicksettings():
    """Find all org.plasmafusion.quicksettings widgets in plasma-org.kde.plasma.desktop-appletsrc."""
    cfg = read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
    applets = []
    for (group, key), val in cfg.items():
        if key == "plugin" and val == "org.plasmafusion.quicksettings":
            m = re.fullmatch(r"Containments\]\[(\d+)\]\[Applets\]\[(\d+)", group)
            if m:
                cid, aid = m.group(1), m.group(2)
                gen = f"Containments][{cid}][Applets][{aid}][Configuration][General"
                rev = parse_int(cfg.get((gen, "sharedRevision")), 0)
                applets.append((rev, int(cid), int(aid), gen))
    applets.sort(key=lambda t: (-t[0], t[1], t[2]))
    return cfg, applets


def export_quick_settings_and_snippets(online=None):
    """Return (quickSettings dict or None, snippets list or None).

    Raises RuntimeError if online plasmashell snapshot fails or returns invalid JSON.
    """
    if online is None:
        online = plasmashell_available()
    if online:
        ok, out = plasmashell_eval(_QS_READ_SCRIPT)
        if not ok:
            raise RuntimeError(f"Quick Settings and clipboard snippets could not be read ({out})")
        try:
            data = json.loads(out)
        except ValueError as exc:
            raise RuntimeError("Quick Settings and clipboard snippets snapshot returned invalid JSON") from exc
        if not isinstance(data, dict) or not isinstance(data.get("found"), bool):
            raise RuntimeError("Quick Settings and clipboard snippets snapshot returned an unexpected response")
        if not data["found"]:
            return None, None
        width = data.get("popupWidth", QUICKSETTINGS_WIDTH_DEFAULT)
        if not isinstance(width, int) or width < QUICKSETTINGS_WIDTH_MIN or width > QUICKSETTINGS_WIDTH_MAX:
            raw_w = int(width) if isinstance(width, (int, float)) else QUICKSETTINGS_WIDTH_DEFAULT
            width = max(QUICKSETTINGS_WIDTH_MIN, min(QUICKSETTINGS_WIDTH_MAX, raw_w))
        qs = {
            "tileOrder": _filter_tiles(data.get("tileOrder", [])),
            "hiddenTiles": _filter_tiles(data.get("hiddenTiles", [])),
            "addedTiles": _filter_tiles(data.get("addedTiles", [])),
            "popupWidth": width,
        }
        snippets = normalize_snippets_for_export(data.get("clipboardSnippets", ""))
        return qs, snippets

    cfg, applets = _read_appletsrc_quicksettings()
    if not applets:
        return None, None
    _, _, _, gen = applets[0]
    raw_order = cfg.get((gen, "tileOrder"), "") or ""
    raw_hidden = cfg.get((gen, "hiddenTiles"), "") or ""
    raw_added = cfg.get((gen, "addedTiles"), "") or ""
    raw_width = parse_int(cfg.get((gen, "popupWidth")), QUICKSETTINGS_WIDTH_DEFAULT)
    width = max(QUICKSETTINGS_WIDTH_MIN, min(QUICKSETTINGS_WIDTH_MAX, raw_width))
    qs = {
        "tileOrder": _filter_tiles(raw_order.split(",")),
        "hiddenTiles": _filter_tiles(raw_hidden.split(",")),
        "addedTiles": _filter_tiles(raw_added.split(",")),
        "popupWidth": width,
    }
    snippets = normalize_snippets_for_export(cfg.get((gen, "clipboardSnippets"), "") or "")
    return qs, snippets


def validate_quick_settings(value):
    if not isinstance(value, dict):
        raise ValueError("quickSettings must be an object")
    allowed = {"tileOrder", "hiddenTiles", "addedTiles", "popupWidth"}
    extra = set(value.keys()) - allowed
    if extra:
        raise ValueError(f"quickSettings has unsupported keys: {', '.join(sorted(extra))}")
    out = {}
    for list_key in ("tileOrder", "hiddenTiles", "addedTiles"):
        if list_key not in value:
            continue
        arr = value[list_key]
        if not isinstance(arr, list):
            raise ValueError(f"quickSettings.{list_key} must be an array")
        if len(arr) > len(QUICKSETTINGS_TILE_IDS):
            raise ValueError(f"quickSettings.{list_key} has too many entries")
        clean = []
        for idx, item in enumerate(arr):
            if not isinstance(item, str) or item not in QUICKSETTINGS_TILE_SET:
                raise ValueError(f"quickSettings.{list_key}[{idx}] is not a known tile id: {item!r}")
            if item not in clean:
                clean.append(item)
        out[list_key] = clean
    if "popupWidth" in value:
        w = value["popupWidth"]
        if isinstance(w, bool) or not isinstance(w, int) or w < QUICKSETTINGS_WIDTH_MIN or w > QUICKSETTINGS_WIDTH_MAX:
            raise ValueError(f"quickSettings.popupWidth must be an integer in {QUICKSETTINGS_WIDTH_MIN}..{QUICKSETTINGS_WIDTH_MAX}")
        out["popupWidth"] = w
    return out


def _build_qs_apply_script(updates):
    """Build evaluateScript JS to write shared keys across all quicksettings widgets with monotonic sharedRevision."""
    defaults_js = js_json_literal([[k, v] for k, v in QUICKSETTINGS_SHARED_DEFAULTS])
    updates_js = js_json_literal(updates)
    return (
        f"var UPDATES = {updates_js};\n"
        f"var SHARED_DEFAULTS = {defaults_js};\n"
        r"""
var ps = panels(), ws = [], next = Date.now(), best = null, bestRev = -1, bestOnScreen = false;
for (var i = 0; i < ps.length; ++i) {
    var onScreen = ps[i].screen >= 0 && ps[i].screen < screenCount;
    var list = ps[i].widgets("org.plasmafusion.quicksettings");
    for (var j = 0; j < list.length; ++j) {
        list[j].currentConfigGroup = ["General"];
        var rev = Math.max(0, Number(list[j].readConfig("sharedRevision", 0)) || 0);
        if (rev >= next) next = rev + 1;
        if (!best || rev > bestRev || (rev === bestRev && onScreen && !bestOnScreen)) {
            best = list[j];
            bestRev = rev;
            bestOnScreen = onScreen;
        }
        ws.push(list[j]);
    }
}
var bestValues = [];
if (best) {
    best.currentConfigGroup = ["General"];
    for (var s = 0; s < SHARED_DEFAULTS.length; ++s) {
        var sk = SHARED_DEFAULTS[s][0];
        bestValues.push(Object.prototype.hasOwnProperty.call(UPDATES, sk) ? null : best.readConfig(sk, SHARED_DEFAULTS[s][1]));
    }
}
for (var k = 0; k < ws.length; ++k) {
    ws[k].currentConfigGroup = ["General"];
    if (ws[k] !== best) {
        for (var s = 0; s < SHARED_DEFAULTS.length; ++s) {
            var sk = SHARED_DEFAULTS[s][0];
            if (Object.prototype.hasOwnProperty.call(UPDATES, sk)) continue;
            var cur = ws[k].readConfig(sk, SHARED_DEFAULTS[s][1]);
            if (String(cur) !== String(bestValues[s])) ws[k].writeConfig(sk, bestValues[s]);
        }
    }
    for (var uk in UPDATES) {
        if (Object.prototype.hasOwnProperty.call(UPDATES, uk)) ws[k].writeConfig(uk, UPDATES[uk]);
    }
    ws[k].writeConfig("sharedRevision", next);
}
print(ws.length);
"""
    )


def _qs_default_str(val):
    if isinstance(val, bool):
        return "true" if val else "false"
    return str(val)


def _write_appletsrc_quicksettings(updates):
    """Sync all non-updated shared keys (including defaults) from the newest QS widget, then stamp sharedRevision."""
    cfg, applets = _read_appletsrc_quicksettings()
    if not applets:
        return 0
    max_rev = max(rev for rev, _, _, _ in applets)
    next_rev = max(int(time.time() * 1000), max_rev + 1)
    best_gen = applets[0][3]
    for _rev, cid, aid, gen in applets:
        groups = ["Containments", str(cid), "Applets", str(aid), "Configuration", "General"]
        if gen != best_gen:
            for sk, default_val in QUICKSETTINGS_SHARED_DEFAULTS:
                if sk in updates:
                    continue
                def_str = _qs_default_str(default_val)
                best_val = cfg[(best_gen, sk)] if ((best_gen, sk) in cfg and cfg[(best_gen, sk)] is not None) else def_str
                cur_val = cfg[(gen, sk)] if ((gen, sk) in cfg and cfg[(gen, sk)] is not None) else def_str
                if cur_val != best_val:
                    config_write(
                        "plasma-org.kde.plasma.desktop-appletsrc",
                        groups,
                        sk,
                        best_val,
                        val_type="bool" if isinstance(default_val, bool) else None,
                    )
        for uk, uv in updates.items():
            config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, uk, str(uv))
        config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "sharedRevision", str(next_rev))
    return len(applets)


def import_quick_settings_and_snippets(qs_data=None, snippets_data=None, dry_run=False, online=None):
    updates = {}
    if qs_data is not None:
        if "tileOrder" in qs_data:
            updates["tileOrder"] = ",".join(qs_data["tileOrder"])
        if "hiddenTiles" in qs_data:
            updates["hiddenTiles"] = ",".join(qs_data["hiddenTiles"])
        if "addedTiles" in qs_data:
            updates["addedTiles"] = ",".join(qs_data["addedTiles"])
        if "popupWidth" in qs_data:
            updates["popupWidth"] = qs_data["popupWidth"]
    if snippets_data is not None:
        updates["clipboardSnippets"] = json.dumps(snippets_data, separators=(",", ":"), ensure_ascii=False)
    if not updates:
        return 0, []
    if online is None:
        online = plasmashell_available()
    if dry_run:
        return 1, []
    if online:
        ok, out = plasmashell_eval(_build_qs_apply_script(updates))
        if not ok:
            return 0, [f"could not update Quick Settings widgets: {out}"]
        count = parse_int(out, 0)
        return count, ([] if count > 0 else ["no Quick Settings widget found in running panels"])

    count = _write_appletsrc_quicksettings(updates)
    if count == 0:
        return 0, ["no Quick Settings widget found in plasma-org.kde.plasma.desktop-appletsrc"]
    return count, []


# ---------- Shortcuts section export / import ----------

MAX_SHORTCUT_BINDINGS = 32


def export_shortcuts(online=None, warnings=None, private=False):
    """The managed shortcuts; `warnings` collects what was left out.

    With `private` (a copy to share, a preview) a warning repeats no stored text.
    """
    if online is None:
        online = kga_available()
    out = []
    if online:
        comp_names_cache = {}
        for comp, action in MANAGED_SHORTCUTS:
            if comp not in comp_names_cache:
                comp_names_cache[comp] = kga_component_shortcut_names(comp)
                if comp_names_cache[comp] is None and warnings is not None:
                    warnings.append(f"could not read {comp} shortcuts; section may be incomplete")
            names = comp_names_cache[comp]
            if names is None or action not in names:
                continue
            unsupported = []
            codes = kga_shortcut_keys(comp, action, unsupported=unsupported)
            if codes is None:
                if warnings is not None:
                    warnings.append(f"could not read shortcut {comp} / {action}; omitted from export")
                continue
            if unsupported:
                if warnings is not None:
                    warnings.append(f"omitted {comp} / {action}: multi-chord shortcut cannot be represented")
                continue
            if len(codes) > MAX_SHORTCUT_BINDINGS:
                if warnings is not None:
                    warnings.append(f"omitted {comp} / {action}: exceeds {MAX_SHORTCUT_BINDINGS} bindings")
                continue
            keys = []
            lossless = True
            for c in codes:
                formatted = format_key_sequence(c)
                if not formatted or parse_key_sequence(formatted) != c:
                    lossless = False
                    break
                keys.append(formatted)
            if not lossless:
                if warnings is not None:
                    warnings.append(f"omitted {comp} / {action}: binding uses an unsupported Qt key code")
                continue
            out.append({"component": comp, "action": action, "keys": keys})
        return out

    table = _kglobalshortcutsrc_parse()
    for comp, action in MANAGED_SHORTCUTS:
        entry = table.get((comp, action))
        if entry is None:
            continue
        codes = entry[0]
        unparsed = entry[5]
        if unparsed:
            if warnings is not None:
                # The stored text can be anything, a path too.
                detail = "" if private else f" ({', '.join(unparsed)})"
                warnings.append(f"omitted {comp} / {action}: unsupported key sequence{detail}")
            continue
        if len(codes) > MAX_SHORTCUT_BINDINGS:
            if warnings is not None:
                warnings.append(f"omitted {comp} / {action}: exceeds {MAX_SHORTCUT_BINDINGS} bindings")
            continue
        keys = []
        lossless = True
        for c in codes:
            formatted = format_key_sequence(c)
            if not formatted or parse_key_sequence(formatted) != c:
                lossless = False
                break
            keys.append(formatted)
        if not lossless:
            if warnings is not None:
                warnings.append(f"omitted {comp} / {action}: binding uses an unsupported Qt key code")
            continue
        out.append({"component": comp, "action": action, "keys": keys})
    return out


def validate_shortcuts(value):
    if not isinstance(value, list):
        raise ValueError("shortcuts must be an array")
    if len(value) > len(MANAGED_SHORTCUTS):
        raise ValueError("shortcuts exceeds allowlisted count")
    allowed_keys = {"component", "action", "keys"}
    seen = set()
    out = []
    for idx, item in enumerate(value):
        if not isinstance(item, dict):
            raise ValueError(f"shortcuts[{idx}] must be an object")
        extra = set(item.keys()) - allowed_keys
        if extra:
            raise ValueError(f"shortcuts[{idx}] has unsupported keys: {', '.join(sorted(extra))}")
        comp = item.get("component")
        action = item.get("action")
        raw_keys = item.get("keys")
        if not isinstance(comp, str) or not isinstance(action, str):
            raise ValueError(f"shortcuts[{idx}] component and action must be strings")
        if (comp, action) not in MANAGED_SHORTCUT_SET:
            raise ValueError(f"shortcuts[{idx}] ({comp} / {action}) is not an allowlisted Plasma Fusion shortcut")
        if (comp, action) in seen:
            raise ValueError(f"shortcuts[{idx}] duplicates {comp} / {action}")
        seen.add((comp, action))
        if not isinstance(raw_keys, list) or len(raw_keys) > MAX_SHORTCUT_BINDINGS:
            raise ValueError(f"shortcuts[{idx}].keys must be an array of at most {MAX_SHORTCUT_BINDINGS} key sequences")
        codes = []
        canon_keys = []
        for kidx, ktext in enumerate(raw_keys):
            code = parse_key_sequence(ktext)
            if code is None:
                raise ValueError(f"shortcuts[{idx}].keys[{kidx}] is not a valid key sequence: {ktext!r}")
            if code not in codes:
                codes.append(code)
                canon_keys.append(format_key_sequence(code))
        out.append({"component": comp, "action": action, "keys": canon_keys, "codes": codes})
    return out


def import_shortcuts(entries, dry_run=False, online=None, adopted_preset=None):
    if online is None:
        online = kga_available()
    notes = []
    applied = 0
    if not entries:
        return 0, notes

    offline_table = None if online else _kglobalshortcutsrc_parse()
    comp_names_cache = {}

    def is_registered(comp, action):
        if online:
            if comp not in comp_names_cache:
                comp_names_cache[comp] = kga_component_shortcut_names(comp)
            names = comp_names_cache[comp]
            return names is not None and action in names
        return (comp, action) in offline_table

    def get_current(comp, action):
        if online:
            unsupported = []
            codes = kga_shortcut_keys(comp, action, unsupported=unsupported)
            if codes is None:
                return None, False
            return codes, bool(unsupported)
        entry = offline_table.get((comp, action))
        if not entry:
            return [], False
        return list(entry[0]), bool(entry[5])

    def get_holders(code):
        if online:
            return kga_global_shortcuts_by_key(code)
        return [(c, a) for (c, a), (codes, *_rest) in offline_table.items() if code in codes]

    def set_keys(comp, action, codes):
        if dry_run:
            return True
        if online:
            return kga_set_foreign_shortcut_keys(comp, action, codes)
        return _kglobalshortcutsrc_set(comp, action, codes, offline_table)

    # Preflight conflicts to a fixed point before mutating any binding, so an entry blocked by an
    # external holder (or transitively blocked by another conflicted entry) keeps its existing keys.
    registered_entries = []
    for item in entries:
        comp, action, target = item["component"], item["action"], item["codes"]
        if not is_registered(comp, action):
            notes.append(f"skipped unregistered shortcut {comp} / {action}")
            continue
        cur, cur_has_unsupported = get_current(comp, action)
        if cur is None:
            notes.append(f"skipped {comp} / {action}: could not read current binding")
            continue
        if cur_has_unsupported and target:
            notes.append(f"skipped {comp} / {action}: multi-chord binding kept as-is")
            continue
        registered_entries.append((comp, action, cur, cur_has_unsupported, target))

    accepted = []
    holders_by_code = {}
    failed_holder_codes = set()
    for comp, action, cur, cur_has_unsupported, target in registered_entries:
        needs_change = cur_has_unsupported or sorted(cur) != sorted(target)
        accepted.append(needs_change)
        if needs_change:
            for code in target:
                if code not in holders_by_code and code not in failed_holder_codes:
                    hlist = get_holders(code)
                    if hlist is None:
                        failed_holder_codes.add(code)
                    else:
                        holders_by_code[code] = hlist

    def _run_phase_a(acc, conf):
        while True:
            releasing = {}
            for idx, (comp, action, cur, _cur_unsup, target) in enumerate(registered_entries):
                if not acc[idx]:
                    continue
                for old_code in cur:
                    if old_code not in target:
                        releasing.setdefault(old_code, set()).add((comp, action))
            phase_a_changed = False
            for idx, (comp, action, cur, _cur_unsup, target) in enumerate(registered_entries):
                if not acc[idx] or not target:
                    continue
                conflict = None
                for code in target:
                    if code in failed_holder_codes:
                        conflict = f"could not check conflicts for {format_key_sequence(code)}"
                        break
                    for hc, ha in holders_by_code.get(code, []):
                        if (hc, ha) == (comp, action):
                            continue
                        if (hc, ha) in releasing.get(code, set()):
                            continue
                        conflict = f"{format_key_sequence(code)} held by {hc} / {ha}"
                        break
                    if conflict:
                        break
                if conflict:
                    acc[idx] = False
                    conf[idx] = conflict
                    phase_a_changed = True
            if not phase_a_changed:
                break

    conflict_by_idx = {}
    _run_phase_a(accepted, conflict_by_idx)
    while True:
        # Phase B: resolve duplicate target claims among entries surviving Phase A.
        # If rejecting a later claimant causes the earlier claimant to fail Phase A
        # (because it depended on keys the later entry would release), reject the
        # earlier claimant instead so the viable competing entry is reconsidered.
        claimed_by_idx = {}
        winner_idx = None
        loser_idx = None
        claim_conflict = None
        for idx, (comp, action, _cur, _cur_unsup, target) in enumerate(registered_entries):
            if not accepted[idx] or not target:
                continue
            for code in target:
                if code in claimed_by_idx:
                    winner_idx = claimed_by_idx[code]
                    loser_idx = idx
                    wc, wa = registered_entries[winner_idx][0], registered_entries[winner_idx][1]
                    claim_conflict = f"{format_key_sequence(code)} also targeted by {wc} / {wa}"
                    break
            if loser_idx is not None:
                break
            for code in target:
                claimed_by_idx[code] = idx
        if loser_idx is None:
            break
        try_acc = list(accepted)
        try_conf = dict(conflict_by_idx)
        try_acc[loser_idx] = False
        try_conf[loser_idx] = claim_conflict
        _run_phase_a(try_acc, try_conf)
        if try_acc[winner_idx]:
            accepted = try_acc
            conflict_by_idx = try_conf
        else:
            accepted[winner_idx] = False
            lc, la = registered_entries[loser_idx][0], registered_entries[loser_idx][1]
            conflict_by_idx[winner_idx] = try_conf.get(winner_idx, f"conflicts with {lc} / {la}")
            _run_phase_a(accepted, conflict_by_idx)

    for idx, (comp, action, _cur, _cur_unsup, _target) in enumerate(registered_entries):
        if idx in conflict_by_idx:
            notes.append(f"skipped {comp} / {action}: {conflict_by_idx[idx]}")

    adopted_preset_actions = []

    def _record_adopted(comp, action, target):
        if not dry_run and adopted_preset in ("vim", "arrows") and comp == "kwin" and len(target) == 1:
            preset_code = preset_key_for_action(adopted_preset, action)
            if preset_code and target[0] == preset_code and action not in adopted_preset_actions:
                adopted_preset_actions.append(action)

    # Pass 1: release keys from accepted entries whose new binding removes currently held keys,
    # or explicitly unbinds an action currently holding unsupported/multi-chord keys.
    released_in_pass1 = [False] * len(registered_entries)
    pass1_kept = [list(e[2]) for e in registered_entries]
    for idx, (comp, action, cur, cur_has_unsupported, target) in enumerate(registered_entries):
        if not accepted[idx]:
            continue
        drops_any = any(c not in target for c in cur)
        if drops_any or (cur_has_unsupported and not target):
            kept = [c for c in cur if c in target]
            if (cur_has_unsupported and not target) or kept != cur:
                if set_keys(comp, action, kept):
                    released_in_pass1[idx] = True
                    pass1_kept[idx] = kept
                    if sorted(kept) == sorted(target):
                        applied += 1
                        accepted[idx] = False
                        _record_adopted(comp, action, target)
                else:
                    accepted[idx] = False
                    notes.append(f"failed to update shortcut {comp} / {action}")
                    if not dry_run and not cur_has_unsupported and not set_keys(comp, action, cur):
                        notes.append(f"failed to restore previous shortcut for {comp} / {action}")

    # Pass 2: apply target keys for accepted entries, rolling back any dependent earlier Pass 2
    # transfers before restoring original keys so failed transfers never leave duplicate owners.
    applied_in_pass2 = [False] * len(registered_entries)

    def _rollback_dependent_group(fail_idx, restore_fail_self):
        nonlocal applied
        if dry_run or not restore_fail_self:
            return
        group = {fail_idx}
        needed_keys = set(registered_entries[fail_idx][2])
        expanded = True
        while expanded:
            expanded = False
            for j, (_jc, _ja, jcur, _ju, jtarget) in enumerate(registered_entries):
                if not applied_in_pass2[j] or j in group:
                    continue
                if any(code in needed_keys for code in jtarget):
                    group.add(j)
                    needed_keys.update(jcur)
                    expanded = True
        stuck_keys = set()
        released_members = set()
        for j in sorted(group):
            if not applied_in_pass2[j]:
                continue
            jc, ja, jcur, _ju, jtarget = registered_entries[j]
            release_to = pass1_kept[j] if released_in_pass1[j] else jcur
            if set_keys(jc, ja, release_to):
                applied_in_pass2[j] = False
                applied = max(0, applied - 1)
                if jc == "kwin" and ja in adopted_preset_actions:
                    adopted_preset_actions.remove(ja)
                notes.append(f"rolled back dependent shortcut {jc} / {ja}")
                released_members.add(j)
            else:
                notes.append(f"failed to roll back dependent shortcut {jc} / {ja}")
                stuck_keys.update(jtarget)
        for m in sorted(group):
            if m != fail_idx and (not released_in_pass1[m] or m not in released_members):
                continue
            mc, ma, mcur, _mu, _mtarget = registered_entries[m]
            if any(code in stuck_keys for code in mcur) or not set_keys(mc, ma, mcur):
                notes.append(f"failed to restore previous shortcut for {mc} / {ma}")

    for idx, (comp, action, cur, cur_has_unsupported, target) in enumerate(registered_entries):
        if not accepted[idx] or not target:
            continue
        cur_now, cur_now_unsup = (cur, cur_has_unsupported) if dry_run else get_current(comp, action)
        if cur_now is not None and not cur_now_unsup and sorted(cur_now) == sorted(target):
            continue
        if not dry_run:
            conflict = None
            for code in target:
                live_holders = get_holders(code)
                if live_holders is None:
                    conflict = f"could not check conflicts for {format_key_sequence(code)}"
                    break
                for hc, ha in live_holders:
                    if (hc, ha) != (comp, action):
                        conflict = f"{format_key_sequence(code)} held by {hc} / {ha}"
                        break
                if conflict:
                    break
            if conflict:
                notes.append(f"skipped {comp} / {action}: {conflict}")
                _rollback_dependent_group(idx, released_in_pass1[idx])
                continue
        if set_keys(comp, action, target):
            applied += 1
            applied_in_pass2[idx] = True
            _record_adopted(comp, action, target)
        else:
            notes.append(f"failed to set shortcut {comp} / {action}")
            _rollback_dependent_group(idx, True)

    if not dry_run and adopted_preset_actions:
        rec_preset, rec_owned = read_recorded_tiling_preset()
        if rec_preset == adopted_preset:
            owned_list = list(rec_owned) if rec_owned is not None else []
            changed_owned = False
            for act in adopted_preset_actions:
                if act not in owned_list:
                    owned_list.append(act)
                    changed_owned = True
            if changed_owned:
                try:
                    write_recorded_tiling_preset(rec_preset, owned_list)
                except OSError as exc:
                    notes.append(f"could not save imported tiling preset ownership ({exc})")
    return applied, notes


# ---------- Layout validation & export / import ----------

def _is_whole_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def _valid_layout_config(config):
    if config is None:
        return True
    if not isinstance(config, list):
        return False
    for group in config:
        if not isinstance(group, dict):
            return False
        gpath = group.get("group")
        keys = group.get("keys")
        if not isinstance(gpath, list) or not isinstance(keys, dict):
            return False
        if any(not isinstance(name, str) or not name for name in gpath):
            return False
        if any(not isinstance(val, str) for val in keys.values()):
            return False
    return True


def _layout_has_reserved_keys(config, is_panel):
    if not isinstance(config, list):
        return False
    for group in config:
        gpath = group.get("group", [])
        if "Applets" in gpath:
            return True
        for key in group.get("keys", {}):
            if (
                key in LAYOUT_SKIP
                or (not gpath and key in LAYOUT_ROOT_SKIP)
                or (is_panel and gpath == ["PlasmaFusion"] and key in LAYOUT_PANEL_MARKS)
            ):
                return True
    return False


NON_PORTABLE_QS_LAYOUT_KEYS = frozenset({
    "lastVpnConnection", "lockedA2dpDevices", "airplaneRestore", "clipboardSnippets",
})


def extract_legacy_snippets_from_layout(layout):
    """Extract and validate legacy clipboardSnippets from a v1 layout before stripping.

    Returns a normalized snippet list (including [] for an explicit valid empty array),
    or None if no valid JSON array was present.
    """
    if not isinstance(layout, dict):
        return None
    best_raw = ""
    best_rev = -1
    for panel in layout.get("panels") or []:
        for widget in panel.get("widgets") or []:
            if widget.get("type") != "org.plasmafusion.quicksettings":
                continue
            for grp in widget.get("config") or []:
                keys = grp.get("keys")
                if not isinstance(keys, dict):
                    continue
                raw = keys.get("clipboardSnippets")
                if not isinstance(raw, str) or not raw:
                    continue
                rev = max(0, parse_int(keys.get("sharedRevision"), 0))
                if not best_raw or rev > best_rev:
                    best_rev = rev
                    best_raw = raw
    if not best_raw:
        return None
    try:
        parsed = json.loads(best_raw)
    except ValueError:
        return None
    if not isinstance(parsed, list):
        return None
    return normalize_snippets_for_export(best_raw)


def _write_qs_backup_file(snapshot):
    state_base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    state_dir = os.path.join(state_base, "plasma-fusion")
    os.makedirs(state_dir, exist_ok=True)
    if os.path.islink(state_dir) or not os.path.isdir(state_dir):
        raise ValueError(f"backup directory is not a regular directory: {state_dir}")
    stamp = time.strftime("%Y%m%d-%H%M%S", time.gmtime())
    payload = (json.dumps(snapshot, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    fd, backup_path = tempfile.mkstemp(prefix=f"quicksettings-backup-{stamp}-", suffix=".json", dir=state_dir)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "wb") as f:
            fd = -1
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
    except Exception:
        if fd >= 0:
            os.close(fd)
        try:
            os.unlink(backup_path)
        except OSError:
            pass
        raise
    return backup_path


def strip_non_portable_qs_from_layout(layout):
    """Return a copy of layout with non-portable Quick Settings keys stripped from widget config."""
    if not isinstance(layout, dict):
        return layout
    cloned = json.loads(json.dumps(layout))
    for panel in cloned.get("panels") or []:
        for widget in panel.get("widgets") or []:
            if widget.get("type") != "org.plasmafusion.quicksettings":
                continue
            new_cfg = []
            for grp in widget.get("config") or []:
                keys = grp.get("keys")
                if not isinstance(keys, dict):
                    new_cfg.append(grp)
                    continue
                filtered = {k: v for k, v in keys.items() if k not in NON_PORTABLE_QS_LAYOUT_KEYS}
                if filtered:
                    grp["keys"] = filtered
                    new_cfg.append(grp)
            widget["config"] = new_cfg
    return cloned


# A sharing export leaves the Workspace Sets out, and with them every panel setting that names
# one: a set's ID is a slug of its name by default, so a pin or Quick Key left behind would still
# show the name. These widget keys hold KConfig lists of launcher URLs or desktop IDs; an entry
# that names a set is dropped and the other entries are kept as they are.
WORKSPACE_SET_LIST_KEYS = {
    "org.plasmafusion.dock": frozenset({"launchers", "launcherFallbacks"}),
    "org.plasmafusion.launcher": frozenset({"favorites", "hiddenApplications"}),
}
# These hold a JSON array: the launcher's Quick Keys, {key, target, label} each.
WORKSPACE_SET_JSON_KEYS = {
    "org.plasmafusion.launcher": frozenset({"quickKeys"}),
}
# How a setting names a set: its desktop entry (org.plasmafusion.workspaceset-ID.desktop) or a
# Quick Key target (workspace-set:ID).
WORKSPACE_SET_MARKERS = ("org.plasmafusion.workspaceset-", "workspace-set:")
# A refusal names a widget type and setting only when these rules know them: the ones above, and
# the stock Icon widget's link, the usual way to put a set's desktop entry on a panel. Any other
# name is text from the panels, which can hold personal details or a set's name: a widget of
# another type is pointed at by its place instead (_widget_place).
WORKSPACE_SET_NAMED_KEYS = {
    "org.kde.plasma.icon": frozenset({"url"}),
}
_LONE_SURROGATE = re.compile("[\ud800-\udfff]")


def _names_workspace_set(text):
    # Also without backslashes, so a KConfig escape cannot hide a reference.
    folded = text.casefold()
    unescaped = folded.replace("\\", "")
    return any(marker in folded or marker in unescaped for marker in WORKSPACE_SET_MARKERS)


def _split_kconfig_list(raw):
    """Split KConfig list text at the commas no backslash escapes, keeping the escapes.

    Follows KConfigGroupPrivate::deserializeList (KF 6.33), so joining kept items with commas
    gives back their original text.
    """
    items = []
    current = []
    escaped = False
    for ch in raw:
        if escaped:
            escaped = False
        elif ch == "\\":
            escaped = True
        elif ch == ",":
            items.append("".join(current))
            current = []
            continue
        current.append(ch)
    items.append("".join(current))
    return items


def _drop_set_list_entries(raw):
    items = _split_kconfig_list(raw)
    kept = [item for item in items if not _names_workspace_set(item)]
    if len(kept) == len(items):
        return raw, 0
    return ",".join(kept), len(items) - len(kept)


def _widget_place(panel, index):
    """Where a widget is, said without its type: its place on its panel (export-layout.js lists a
    panel's widgets in their order on it), the panel's edge and its screen, both counted from 1.
    None for an edge or screen export-layout.js never gives, which is text from the panels too."""
    screen, location = panel.get("screen"), panel.get("location")
    if location not in LAYOUT_LOCATIONS or not _is_whole_int(screen) or screen < 0:
        return None
    return f"widget {index + 1} on the {location} panel of screen {screen + 1}"


def _sharing_setting_name(wtype, key, place=None):
    tables = (WORKSPACE_SET_LIST_KEYS, WORKSPACE_SET_JSON_KEYS, WORKSPACE_SET_NAMED_KEYS)
    if not any(wtype in table for table in tables):
        return f"a setting of {place}" if place else "a widget's setting"
    if any(key in table.get(wtype, ()) for table in tables):
        return f"the {wtype} widget's {key} setting"
    return f"a setting of the {wtype} widget"


# Python's json takes what Qt's JSON parser (the settings module's copy for sharing) refuses: NaN
# and Infinity, numbers beyond a double's range, too large or a non-zero one that rounds to 0, and
# nesting deeper than QT_JSON_NESTING_LIMIT. CPython 3.12 and later read up to that limit, counting
# the parser's nesting against a limit of its own, far above it. An earlier interpreter counts the
# nesting against sys.getrecursionlimit() (1000), raises RecursionError near Qt's limit and so
# fails closed: the copy is refused, never shared with a Workspace Set's reference kept.
def _refuse_json_constant(name):
    raise ValueError(f"{name} is not a JSON number")


def _json_float_in_range(text):
    value = float(text)
    mantissa = re.split("[eE]", text)[0]
    if not math.isfinite(value) or (value == 0 and any(digit in mantissa for digit in "123456789")):
        raise ValueError("number out of range")
    return value


def _json_int_in_range(text):
    value = int(text)
    try:
        float(value)
    except OverflowError:
        raise ValueError("number out of range") from None
    return value


# Qt's JSON parser reads at most this many arrays and objects inside one another.
QT_JSON_NESTING_LIMIT = 1024


def _json_nesting(value):
    deepest, stack = 0, [(value, 1)]
    while stack:
        item, depth = stack.pop()
        if isinstance(item, (list, dict)):
            deepest = max(deepest, depth)
            stack.extend((child, depth + 1) for child in (item.values() if isinstance(item, dict) else item))
    return deepest


def _drop_set_quick_keys(raw, where):
    # Blank as Qt's trimmed() sees it: Python's strip() also takes U+001C to U+001F.
    if not raw.strip() and not any("\x1c" <= ch <= "\x1f" for ch in raw):
        return raw, 0
    try:
        entries = json.loads(raw, parse_constant=_refuse_json_constant, parse_float=_json_float_in_range,
                             parse_int=_json_int_in_range)
    except (ValueError, RecursionError):
        entries = None
    if not isinstance(entries, list) or _json_nesting(entries) > QT_JSON_NESTING_LIMIT:
        raise ValueError(f"{where} cannot be read, so the Workspace Sets it opens cannot be removed")
    kept = [entry for entry in entries if not _names_workspace_set(json.dumps(entry, ensure_ascii=False))]
    if len(kept) == len(entries):
        return raw, 0
    # As the launcher writes them (JSON.stringify), a lone surrogate as its escape.
    text = json.dumps(kept, ensure_ascii=False, separators=(",", ":"))
    return _LONE_SURROGATE.sub(lambda m: f"\\u{ord(m.group()):04x}", text), len(entries) - len(kept)


def filter_workspace_set_references(layout):
    """Return (a copy of layout without its Workspace Set references, how many were removed).

    Raises ValueError when a setting names a set in a form that cannot be removed safely: another
    key, or Quick Keys the settings module cannot read either. The message names the widget type
    and key only when these rules know them, another widget by its place (_sharing_setting_name),
    and never the value.
    """
    cloned = json.loads(json.dumps(layout))
    removed = 0
    for panel in cloned.get("panels") or []:
        for grp in panel.get("config") or []:
            for value in (grp.get("keys") or {}).values():
                if _names_workspace_set(value):
                    raise ValueError("a panel setting names a Workspace Set")
        for index, widget in enumerate(panel.get("widgets") or []):
            wtype = widget.get("type") if isinstance(widget.get("type"), str) else ""
            list_keys = WORKSPACE_SET_LIST_KEYS.get(wtype, frozenset())
            json_keys = WORKSPACE_SET_JSON_KEYS.get(wtype, frozenset())
            for grp in widget.get("config") or []:
                keys = grp.get("keys") or {}
                for key, value in keys.items():
                    where = _sharing_setting_name(wtype, key, _widget_place(panel, index))
                    if key in json_keys:
                        kept, dropped = _drop_set_quick_keys(value, where)
                    elif key in list_keys:
                        kept, dropped = _drop_set_list_entries(value)
                    elif _names_workspace_set(value):
                        raise ValueError(f"{where} names a Workspace Set in a form that cannot be removed safely")
                    else:
                        continue
                    keys[key] = kept
                    removed += dropped
    # Anything else that still names a set, such as a widget's shortcut text.
    if _names_workspace_set(json.dumps(cloned, ensure_ascii=False)):
        raise ValueError("the panel layout names a Workspace Set outside the widget settings")
    return cloned, removed


def validate_layout(layout):
    if not isinstance(layout, dict):
        raise ValueError("layout must be an object")
    if layout.get("version") != 1 or isinstance(layout.get("version"), bool):
        raise ValueError("layout panels are of another version")
    panels = layout.get("panels")
    if not isinstance(panels, list) or not panels:
        raise ValueError("layout has no panels")
    for idx, panel in enumerate(panels):
        if not isinstance(panel, dict):
            raise ValueError(f"layout.panels[{idx}] must be an object")
        loc = panel.get("location")
        complete = (
            _is_whole_int(panel.get("screen"))
            and isinstance(loc, str)
            and loc in LAYOUT_LOCATIONS
            and _is_whole_int(panel.get("height"))
            and panel.get("height", 0) > 0
            and isinstance(panel.get("floating"), bool)
            and isinstance(panel.get("floatingApplets"), bool)
            and isinstance(panel.get("widgets"), list)
            and _valid_layout_config(panel.get("config"))
        )
        for choice_key, allowed in LAYOUT_CHOICES.items():
            choice_val = panel.get(choice_key)
            complete = complete and isinstance(choice_val, str) and choice_val in allowed
        if panel.get("lengthMode") == "custom":
            for length_key in ("offset", "length", "minimumLength", "maximumLength"):
                complete = complete and _is_whole_int(panel.get(length_key))
        for w in panel.get("widgets", []) if isinstance(panel.get("widgets"), list) else []:
            complete = (
                complete
                and isinstance(w, dict)
                and isinstance(w.get("type"), str)
                and bool(w.get("type"))
                and ("shortcut" not in w or isinstance(w.get("shortcut"), str))
                and _valid_layout_config(w.get("config"))
            )
        if not complete:
            raise ValueError(f"layout.panels[{idx}] is incomplete or has invalid field types")
        if _layout_has_reserved_keys(panel.get("config"), True):
            raise ValueError(f"layout.panels[{idx}] contains reserved keys")
        for w in panel.get("widgets", []):
            if _layout_has_reserved_keys(w.get("config"), False):
                raise ValueError(f"layout.panels[{idx}] widget contains reserved keys")
    return layout


def export_layout(online=None):
    if online is None:
        online = plasmashell_available()
    if not online:
        return None, "Plasma desktop is not running"
    script_path = find_layout_script("export-layout.js")
    if not script_path:
        return None, "Global Theme export-layout.js is not installed"
    try:
        with open(script_path, "rb") as f:
            script = f.read(MAX_FILE_SIZE).decode("utf-8")
    except OSError as exc:
        return None, f"cannot read export-layout.js: {exc}"
    ok, out = plasmashell_eval(script)
    if not ok:
        return None, f"panels could not be read: {out}"
    try:
        layout = json.loads(out)
    except ValueError as exc:
        return None, f"invalid layout JSON from plasmashell: {exc}"
    validate_layout(layout)
    return strip_non_portable_qs_from_layout(layout), None


_WIDGETS_SCRIPT = r"""
var out = { panels: 0, widgets: [], ids: [] };
function collect(c) {
    out.ids.push(c.id);
    var ws = c.widgets();
    for (var j = 0; j < ws.length; ++j) {
        out.ids.push(ws[j].id);
        out.widgets.push({ type: String(ws[j].type), id: ws[j].id, key: String(ws[j].globalShortcut || "") });
    }
}
var ps = panels();
out.panels = ps.length;
for (var i = 0; i < ps.length; ++i) collect(ps[i]);
var ds = desktops();
for (var i = 0; i < ds.length; ++i) collect(ds[i]);
print(JSON.stringify(out));
"""


def _set_widget_shortcut(widget_id, key_text):
    script = (
        f"var id = {int(widget_id)}, key = {js_json_literal(key_text)}, found = false, now = '';\n"
        r"""
var cs = [panels(), desktops()];
for (var k = 0; k < cs.length && !found; ++k) {
    for (var i = 0; i < cs[k].length && !found; ++i) {
        var w = cs[k][i].widgetById(id);
        if (w) {
            w.globalShortcut = key;
            now = String(w.globalShortcut || "");
            found = true;
        }
    }
}
print(JSON.stringify({ found: found, key: now }));
"""
    )
    ok, out = plasmashell_eval(script)
    if not ok:
        return False
    try:
        res = json.loads(out)
    except ValueError:
        return False
    if not isinstance(res, dict) or not res.get("found"):
        return False
    want_code = parse_key_sequence(key_text)
    got_code = parse_key_sequence(str(res.get("key") or ""))
    return want_code is not None and got_code == want_code


def _apply_widget_shortcuts(assigns):
    """Assign imported panel widget shortcuts after conflict checks against live KGlobalAccel holders."""
    notes = []
    if not assigns or not kga_available():
        return notes
    for assign in assigns:
        if not isinstance(assign, dict):
            continue
        wid = assign.get("id")
        ktext = assign.get("key") or ""
        code = parse_key_sequence(ktext)
        if not wid or not code:
            continue
        holders = kga_global_shortcuts_by_key(code)
        if holders is None:
            notes.append(f"widget shortcut {ktext} for {assign.get('type', wid)} skipped: could not check conflicts")
            continue
        conflict = False
        for hc, ha in holders:
            if hc == "plasmashell" and ha == f"activate widget {wid}":
                continue
            conflict = True
            notes.append(f"widget shortcut {ktext} for {assign.get('type', wid)} held by {hc} / {ha}")
            break
        if not conflict and not _set_widget_shortcut(wid, ktext):
            notes.append(f"widget shortcut {ktext} for {assign.get('type', wid)} could not be assigned")
    return notes


def import_layout(layout, dry_run=False, online=None, preserve_local_snippets=True, pending_widget_keys=None):
    if online is None:
        online = plasmashell_available()
    if not online:
        return False, ["Plasma desktop is not running; panel layout was skipped"]
    script_path = find_layout_script("import-layout.js")
    if not script_path:
        return False, ["Global Theme import-layout.js is not installed; panel layout was skipped"]
    if dry_run:
        return True, []
    ok_before, before_out = plasmashell_eval(_WIDGETS_SCRIPT)
    try:
        before = json.loads(before_out) if ok_before else {}
    except ValueError:
        before = {}
    # Preserve device-local Quick Settings state (VPN/Bluetooth/airplane, plus snippets on layout-only import).
    # Abort before removing panels if the snapshot call fails or returns invalid JSON.
    preserved_qs = {}
    ok_qs, qs_out = plasmashell_eval(_QS_READ_SCRIPT)
    if not ok_qs:
        return False, [f"could not snapshot local Quick Settings state before replacing layout ({qs_out}); panels left unchanged"]
    try:
        qs_snap = json.loads(qs_out)
    except ValueError:
        return False, ["could not parse local Quick Settings state before replacing layout; panels left unchanged"]
    if not isinstance(qs_snap, dict) or not isinstance(qs_snap.get("found"), bool):
        return False, ["unexpected Quick Settings snapshot response before replacing layout; panels left unchanged"]
    if qs_snap.get("found"):
        for local_key in ("lastVpnConnection", "lockedA2dpDevices", "airplaneRestore"):
            val = qs_snap.get(local_key)
            if isinstance(val, str) and val:
                preserved_qs[local_key] = val
        if preserve_local_snippets:
            sn_val = qs_snap.get("clipboardSnippets")
            if isinstance(sn_val, str) and sn_val:
                preserved_qs["clipboardSnippets"] = sn_val
    qs_backup_path = None
    if preserved_qs:
        try:
            qs_backup_path = _write_qs_backup_file(preserved_qs)
        except (ValueError, OSError) as exc:
            return False, [f"could not back up local Quick Settings state before replacing layout ({exc}); panels left unchanged"]
    try:
        with open(script_path, "rb") as f:
            import_script = f.read(MAX_FILE_SIZE).decode("utf-8")
    except OSError as exc:
        return False, [f"cannot read import-layout.js: {exc}"]
    sanitized_layout = strip_non_portable_qs_from_layout(layout)
    layout_line = f"var LAYOUT = {js_json_literal(sanitized_layout)};\n"
    ok, rem_out = plasmashell_eval(layout_line + 'var PHASE = "remove";\n' + import_script)
    try:
        removed = json.loads(rem_out) if ok else {}
    except ValueError:
        removed = {}
    if not ok or not isinstance(removed.get("removed"), (int, float)):
        return False, [f"panels could not be removed: {removed.get('error', rem_out)}"]
    time.sleep(0.5)
    ok, add_out = plasmashell_eval(layout_line + 'var PHASE = "add";\n' + import_script)
    try:
        answer = json.loads(add_out) if ok else {}
    except ValueError:
        answer = {}
    if not ok or not isinstance(answer.get("panels"), (int, float)):
        extra = f" (local Quick Settings backup kept at {qs_backup_path})" if qs_backup_path else ""
        return False, [f"panels could not be added: {answer.get('error', add_out)}{extra}"]
    notes = []
    if preserved_qs:
        ok_rest, rest_out = plasmashell_eval(_build_qs_apply_script(preserved_qs))
        rest_cnt = parse_int(rest_out, 0) if ok_rest else 0
        if ok_rest and rest_cnt > 0:
            # Plasma persists applet writeConfig() asynchronously without reporting disk flush
            # failures back through evaluateScript, so keep the per-import recovery copy.
            if qs_backup_path:
                notes.append(f"recovery backup of previous Quick Settings state/snippets kept at {qs_backup_path}")
        else:
            notes.append(f"local Quick Settings state/snippets could not be restored to new panels; backup kept at {qs_backup_path}")
    not_installed = answer.get("notInstalled") or []
    if not_installed:
        notes.append("widgets not installed were left out: " + ", ".join(str(x) for x in not_installed))
    left_out = int(answer.get("leftOut", 0) or 0)
    if left_out > 0:
        notes.append(f"{left_out} panel(s) for disconnected screens were left out")
    # Release shortcuts held by removed panel widgets ONLY when the post-import inventory succeeded.
    ok_after, after_out = plasmashell_eval(_WIDGETS_SCRIPT)
    after = None
    if ok_after:
        try:
            parsed_after = json.loads(after_out)
            if isinstance(parsed_after, dict) and isinstance(parsed_after.get("ids"), list):
                after = parsed_after
        except ValueError:
            after = None
    if kga_available():
        if after is not None:
            live_ids = set(after["ids"])
            for w in before.get("widgets") or []:
                wid = w.get("id")
                if w.get("key") and wid not in live_ids:
                    kga_unregister("plasmashell", f"activate widget {wid}")
        elif before.get("widgets"):
            notes.append("post-import widget inventory failed; skipped stale widget shortcut cleanup")
    assigns = answer.get("keys") or []
    if pending_widget_keys is not None:
        pending_widget_keys.extend(assigns)
    else:
        notes.extend(_apply_widget_shortcuts(assigns))
    # Match KCM finishResetLayout(imported=true): apply glass/panel opacity from plasmafusionrc,
    # reconcile multi-screen docks/top bars via ensure-topbars.js, and restart powerfx when a
    # non-full power tier is active so freshly created widgets receive the active policy.
    fusion_cfg = read_kconfig_file("plasmafusionrc")
    graw = (fusion_cfg.get(("Effects", "Glass")) or "Full").strip().lower()
    eff_glass = next((i for i, n in enumerate(GLASS_NAMES) if n.lower() == graw), 0)
    eff_solid = parse_bool(fusion_cfg.get(("TopBar", "SolidNextToWindows")), True)
    every_screen = parse_bool(fusion_cfg.get(("TopBar", "EveryScreen")), True)
    every_dock = parse_bool(fusion_cfg.get(("Dock", "EveryScreen")), False)
    power_critical = (
        (fusion_cfg.get(("Power", "Tier")) or "").strip().lower() == "critical"
        and parse_bool(fusion_cfg.get(("Power", "LighterOnCritical")), True)
    )
    if eff_glass != 0 or not eff_solid:
        top_op = "opaque" if eff_glass == 1 else ("adaptive" if eff_solid else "translucent")
        dock_op = "opaque" if eff_glass == 1 else "translucent"
        wglass = ("full", "reduced", "solid")[eff_glass] if (eff_glass != 0 and not power_critical) else None
        plasmashell_eval(
            _PANELS_OPACITY_SCRIPT % (
                js_json_literal(top_op),
                js_json_literal(dock_op),
                "null" if wglass is None else js_json_literal(wglass),
                js_json_literal(list(GLASS_WIDGETS)),
            )
        )
    if every_dock or every_screen:
        ensure_path = find_layout_script("ensure-topbars.js")
        if not ensure_path:
            if every_dock:
                notes.append("extra docks could not be added back: ensure-topbars.js is not installed")
        else:
            try:
                with open(ensure_path, "rb") as f:
                    ensure_script = f.read(MAX_FILE_SIZE).decode("utf-8")
            except OSError as exc:
                notes.append(f"ensure-topbars.js could not be read: {exc}")
            else:
                ok_en, out_en = plasmashell_eval(ensure_script)
                if not ok_en:
                    notes.append(f"multi-screen panels could not be reconciled: {out_en}")
                elif every_dock:
                    sk_idx = out_en.find("docks: skipped")
                    if sk_idx >= 0:
                        notes.append(f"extra docks could not be added yet: {out_en[sk_idx + 15:].strip()}")
                    nm = re.search(r"not made (\d+)", out_en)
                    if nm:
                        notes.append(f"docks could not be created for {nm.group(1)} screen(s)")
    _reapply_power_tier(restart=True)
    return True, notes


# ---------- Settings section export / import (48 KCM settings + tilingShortcutPreset) ----------

_READ_SHELL_SETTINGS_SCRIPT = r"""
function bool(v, d) {
    if (v === undefined || v === null || v === "") return d;
    return !(v === false || v === "false");
}
var state = {
    docks: 0, magnify: true, magnifiedSize: 62, dockSize: 1, dockPosition: "bottom",
    groupWindows: true, homeIndicator: true,
    topBars: 0, menu: false, topOpacity: "", topHiding: "none", hidingBars: 0, meters: false,
    liveChips: 0, alwaysShowIsland: false,
    quickSettings: 0, keyboardPolicy: "tablet", popupWidth: 356,
    launchers: 0, recentFiles: true, recentApps: true, places: true,
    folders: 0, filterMode: 0, filterPattern: "*", iconSize: 3
};
var mainTopBar = false, chosenTopBar = false, hidingMain = false, hidingChosen = false, qsRev = -1, qsOn = false;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var p = ps[i];
    var docks = p.widgets("org.plasmafusion.dock");
    for (var j = 0; j < docks.length; ++j) {
        docks[j].currentConfigGroup = ["General"];
        if (state.docks === 0) {
            state.magnify = bool(docks[j].readConfig("magnify", true), true);
            state.magnifiedSize = Number(docks[j].readConfig("magnifiedSize", 62)) || 62;
            state.dockSize = Number(docks[j].readConfig("dockSize", 1));
            p.currentConfigGroup = ["PlasmaFusion"];
            var ta = p.readConfig("tabletApplied", false) === true || p.readConfig("tabletApplied", "") === "true";
            state.dockPosition = ta ? String(p.readConfig("laptopLocation", "bottom")) : String(p.location);
            p.currentConfigGroup = [];
            state.groupWindows = bool(docks[j].readConfig("groupWindows", true), true);
            state.homeIndicator = bool(docks[j].readConfig("homeIndicator", true), true);
        }
        ++state.docks;
    }
    var launchers = p.widgets("org.plasmafusion.launcher");
    for (var j = 0; j < launchers.length; ++j) {
        launchers[j].currentConfigGroup = ["General"];
        state.recentFiles = state.recentFiles && bool(launchers[j].readConfig("showRecommended", true), true);
        state.recentApps = state.recentApps && bool(launchers[j].readConfig("showRecentApps", true), true);
        state.places = state.places && bool(launchers[j].readConfig("showPlaces", true), true);
        ++state.launchers;
    }
    var qs = p.widgets("org.plasmafusion.quicksettings");
    var qsOnScreen = p.screen >= 0 && p.screen < screenCount;
    for (var j = 0; j < qs.length; ++j) {
        qs[j].currentConfigGroup = ["General"];
        var rev = Math.max(0, Number(qs[j].readConfig("sharedRevision", 0)) || 0);
        if (state.quickSettings === 0 || rev > qsRev || (rev === qsRev && qsOnScreen && !qsOn)) {
            qsRev = rev; qsOn = qsOnScreen;
            state.keyboardPolicy = String(qs[j].readConfig("keyboardPolicy", "tablet"));
            var w = Number(qs[j].readConfig("popupWidth", 356));
            state.popupWidth = isFinite(w) && w > 0 ? Math.round(w) : 356;
        }
        ++state.quickSettings;
    }
    var lc = p.widgets("org.plasmafusion.livechips");
    for (var j = 0; j < lc.length; ++j) {
        lc[j].currentConfigGroup = ["General"];
        if (state.liveChips === 0) {
            state.alwaysShowIsland = bool(lc[j].readConfig("alwaysShowIsland", false), false);
        }
        ++state.liveChips;
    }
    if (p.widgets("org.plasmafusion.appname").length > 0) {
        var onScreen = p.screen >= 0 && p.screen < screenCount;
        if (onScreen && (!chosenTopBar || (!mainTopBar && qs.length > 0))) {
            state.menu = p.widgets("org.kde.plasma.appmenu").length > 0;
            state.meters = p.widgets("org.plasmafusion.meters").length > 0;
            state.topOpacity = String(p.opacity);
            mainTopBar = qs.length > 0;
            chosenTopBar = true;
        }
        ++state.topBars;
    }
    if (p.widgets("org.plasmafusion.appname").length > 0 || p.widgets("org.plasmafusion.clockpill").length > 0 || qs.length > 0) {
        if (p.screen >= 0 && p.screen < screenCount && (!hidingChosen || (!hidingMain && qs.length > 0))) {
            p.currentConfigGroup = ["PlasmaFusion"];
            var tt = p.readConfig("tabletApplied", false) === true || p.readConfig("tabletApplied", "") === "true";
            state.topHiding = tt ? String(p.readConfig("laptopHiding", "none")) : String(p.hiding);
            p.currentConfigGroup = [];
            hidingMain = qs.length > 0;
            hidingChosen = true;
        }
        if (p.screen >= 0 && p.screen < screenCount) ++state.hidingBars;
    }
}
var ds = desktops();
for (var i = 0; i < ds.length; ++i) {
    if (ds[i].type !== "org.kde.plasma.folder" && ds[i].type !== "org.plasmafusion.desktop") continue;
    ds[i].currentConfigGroup = ["General"];
    if (state.folders === 0) {
        state.filterMode = Number(ds[i].readConfig("filterMode", 0));
        state.filterPattern = String(ds[i].readConfig("filterPattern", "*"));
        state.iconSize = Number(ds[i].readConfig("iconSize", 3));
    }
    ++state.folders;
}
print(JSON.stringify(state));
"""


def _read_offline_shell_settings():
    """Read widget-backed settings from plasma-org.kde.plasma.desktop-appletsrc and plasmashellrc when offline."""
    cfg = read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
    ps_cfg = read_kconfig_file("plasmashellrc")
    state = {
        "magnify": True, "magnifiedSize": 62, "dockSize": 1, "dockPosition": 0,
        "groupWindows": True, "homeIndicator": True, "globalMenu": True, "systemMeters": False,
        "alwaysShowIsland": False,
        "launcherRecentFiles": True, "launcherRecentApps": True, "launcherPlaces": True,
        "desktopIcons": True, "iconSize": 3, "keyboardPolicy": 0, "quickSettingsWidth": 356,
    }
    found_dock = found_folder = found_livechips = False
    found_launcher = False
    qs_rev = -1
    qs_containments = set()
    top_containments = set()
    hiding_containments = set()
    menu_containments = set()
    meters_containments = set()
    for (group, key), val in cfg.items():
        if key != "plugin":
            continue
        cm = re.fullmatch(r"Containments\]\[(\d+)", group)
        if cm and val in ("org.kde.plasma.folder", "org.plasmafusion.desktop") and not found_folder:
            cid = cm.group(1)
            gen = f"Containments][{cid}][General"
            fm = parse_int(cfg.get((gen, "filterMode")), 0)
            fp = cfg.get((gen, "filterPattern"), "*")
            state["desktopIcons"] = not (fm == 1 and fp == HIDE_ALL_PATTERN)
            state["iconSize"] = parse_int(cfg.get((gen, "iconSize")), 3)
            found_folder = True
            continue
        am = re.fullmatch(r"Containments\]\[(\d+)\]\[Applets\]\[(\d+)", group)
        if not am:
            continue
        cid, aid = am.group(1), am.group(2)
        gen = f"Containments][{cid}][Applets][{aid}][Configuration][General"
        if val == "org.plasmafusion.dock" and not found_dock:
            state["magnify"] = parse_bool(cfg.get((gen, "magnify")), True)
            state["magnifiedSize"] = parse_int(cfg.get((gen, "magnifiedSize")), 62)
            ds = parse_int(cfg.get((gen, "dockSize")), 1)
            state["dockSize"] = ds if 0 <= ds <= 2 else 1
            state["groupWindows"] = parse_bool(cfg.get((gen, "groupWindows")), True)
            state["homeIndicator"] = parse_bool(cfg.get((gen, "homeIndicator")), True)
            pf_grp = f"Containments][{cid}][PlasmaFusion"
            if parse_bool(cfg.get((pf_grp, "tabletApplied")), False):
                dpos = (cfg.get((pf_grp, "laptopLocation")) or "bottom").strip().lower()
                state["dockPosition"] = 1 if dpos == "left" else (2 if dpos == "right" else 0)
            else:
                loc = parse_int(cfg.get((f"Containments][{cid}", "location")), 4)
                # Plasma containment location enum: 5=LeftEdge, 6=RightEdge, 4=BottomEdge
                state["dockPosition"] = 1 if loc == 5 else (2 if loc == 6 else 0)
            found_dock = True
        elif val == "org.plasmafusion.launcher":
            rf = parse_bool(cfg.get((gen, "showRecommended")), True)
            ra = parse_bool(cfg.get((gen, "showRecentApps")), True)
            pl = parse_bool(cfg.get((gen, "showPlaces")), True)
            if not found_launcher:
                state["launcherRecentFiles"], state["launcherRecentApps"], state["launcherPlaces"] = rf, ra, pl
                found_launcher = True
            else:
                state["launcherRecentFiles"] = state["launcherRecentFiles"] and rf
                state["launcherRecentApps"] = state["launcherRecentApps"] and ra
                state["launcherPlaces"] = state["launcherPlaces"] and pl
        elif val == "org.plasmafusion.quicksettings":
            qs_containments.add(cid)
            hiding_containments.add(cid)
            rev = parse_int(cfg.get((gen, "sharedRevision")), 0)
            if rev >= qs_rev:
                qs_rev = rev
                kp = (cfg.get((gen, "keyboardPolicy")) or "tablet").strip()
                state["keyboardPolicy"] = KEYBOARD_POLICIES.index(kp) if kp in KEYBOARD_POLICIES else 0
                pw = parse_int(cfg.get((gen, "popupWidth")), QUICKSETTINGS_WIDTH_DEFAULT)
                state["quickSettingsWidth"] = max(QUICKSETTINGS_WIDTH_MIN, min(QUICKSETTINGS_WIDTH_MAX, pw))
        elif val == "org.plasmafusion.appname":
            top_containments.add(cid)
            hiding_containments.add(cid)
        elif val == "org.plasmafusion.clockpill":
            hiding_containments.add(cid)
        elif val == "org.kde.plasma.appmenu":
            menu_containments.add(cid)
        elif val == "org.plasmafusion.meters":
            meters_containments.add(cid)
        elif val == "org.plasmafusion.livechips" and not found_livechips:
            state["alwaysShowIsland"] = parse_bool(cfg.get((gen, "alwaysShowIsland")), False)
            found_livechips = True
    if top_containments:
        state["globalMenu"] = bool(top_containments & menu_containments)
        state["systemMeters"] = bool(top_containments & meters_containments)
        ordered_top = sorted(top_containments, key=lambda c: (0 if c in qs_containments else 1, int(c)))
        top_op = ps_cfg.get((f"PlasmaViews][Panel {ordered_top[0]}", "panelOpacity"))
        if top_op in ("0", "2"):
            state["solidTopBar"] = (top_op == "0")
    if hiding_containments:
        ordered_hiding = sorted(hiding_containments, key=lambda c: (0 if c in qs_containments else 1, int(c)))
        hcid = ordered_hiding[0]
        pf_grp = f"Containments][{hcid}][PlasmaFusion"
        if parse_bool(cfg.get((pf_grp, "tabletApplied")), False):
            lh = (cfg.get((pf_grp, "laptopHiding")) or "none").strip().lower()
            state["topBarAutoHide"] = (lh == "autohide")
        else:
            pvis = ps_cfg.get((f"PlasmaViews][Panel {hcid}", "panelVisibility"))
            if pvis is not None:
                state["topBarAutoHide"] = (pvis.strip() == "1")
    return state


def _read_kconfig_inherited(filename, group, key, default):
    dirs = []
    kd = os.path.join(xdg_config_home(), "kdedefaults")
    raw_dirs = os.environ.get("XDG_CONFIG_DIRS", "")
    for d in (raw_dirs or DEFAULT_SYSTEM_CONFIG_DIRS).split(":"):
        if d and os.path.isabs(d) and d not in dirs:
            dirs.append(d)
    if not dirs:
        for d in DEFAULT_SYSTEM_CONFIG_DIRS.split(":"):
            if d and os.path.isabs(d) and d not in dirs:
                dirs.append(d)
    if kd not in dirs:
        dirs.insert(0, kd)
    for d in dirs:
        path = os.path.join(d, filename)
        try:
            data = read_regular_bounded(path, max_bytes=MAX_KCONFIG_FILE_SIZE)
        except ValueError:
            continue
        parsed = parse_kconfig_text(data.decode("utf-8", errors="replace"))
        if (group, key) in parsed:
            return parsed[(group, key)]
    return default


def _read_kconfig_effective(filename, group, key, default, user_cfg=None):
    cfg = read_kconfig_file(filename) if user_cfg is None else user_cfg
    if (group, key) in cfg:
        return cfg[(group, key)]
    return _read_kconfig_inherited(filename, group, key, default)


def _effective_kwin_deco_is_fusion(user_cfg=None):
    cfg = read_kconfig_file("kwinrc") if user_cfg is None else user_cfg
    lib = (_read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, "library", "", user_cfg=cfg) or "").strip()
    no_plugin = parse_bool(_read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, "NoPlugin", "false", user_cfg=cfg), False)
    return (not no_plugin) and (lib == DECORATION_ID)


def export_settings(online=None):
    """Export all 49 KCM settings + tilingShortcutPreset matching settingsfile.cpp."""
    if online is None:
        online = plasmashell_available()
    kde = read_kconfig_file("kdeglobals")
    kwin = read_kconfig_file("kwinrc")
    fusion = read_kconfig_file("plasmafusionrc")
    lock = read_kconfig_file("kscreenlockerrc")
    baloo = read_kconfig_file("baloofilerc")

    settings = {}
    # Style
    lnf = kde.get(("KDE", "LookAndFeelPackage")) or ""
    if parse_bool(kde.get(("KDE", "AutomaticLookAndFeel")), False):
        if kde.get(("KDE", "DefaultLightLookAndFeel")) == LIGHT_LNF and kde.get(("KDE", "DefaultDarkLookAndFeel")) == DARK_LNF:
            settings["style"] = 2
    elif lnf == LIGHT_LNF:
        settings["style"] = 0
    elif lnf == DARK_LNF:
        settings["style"] = 1

    # Accent
    accent_hex = parse_color_hex(kde.get(("General", "AccentColor")))
    if parse_bool(kde.get(("General", "accentColorFromWallpaper")), False):
        settings["accentMode"] = 2
    elif accent_hex:
        settings["accentMode"] = 1
        settings["accentColor"] = accent_hex
    else:
        settings["accentMode"] = 0

    settings["highContrast"] = (kde.get(("General", "ColorScheme")) == HIGH_CONTRAST_SCHEME)
    anim_raw = kde.get(("KDE", "AnimationDurationFactor"))
    try:
        settings["reduceMotion"] = (float(anim_raw) == 0.0) if anim_raw not in (None, "") else False
    except ValueError:
        settings["reduceMotion"] = False
    settings["dndBehavior"] = 1 if kde.get(("KDE", "DndBehavior")) == "MoveIfSameDevice" else 0

    # Window buttons & decoration
    deco_lib = (_read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, "library", "", user_cfg=kwin) or "").strip()
    deco_theme = (_read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, "theme", "", user_cfg=kwin) or "").strip()
    deco_no_plugin = parse_bool(_read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, "NoPlugin", "false", user_cfg=kwin), False)
    chosen_btn = fusion.get(("Decoration", "ButtonStyle")) or ""
    chosen_idx = BUTTON_STYLES.index(chosen_btn) if chosen_btn in BUTTON_STYLES else -1
    settings["fusionDecoration"] = (not deco_no_plugin) and (deco_lib == DECORATION_ID)
    if (not deco_no_plugin) and deco_lib == DECORATION_ID:
        settings["buttonStyle"] = chosen_idx if chosen_idx >= 0 else 0
    elif (not deco_no_plugin) and deco_lib.startswith("org.kde.kwin.aurorae") and deco_theme.startswith(AURORAE_PREFIX + "PlasmaFusion"):
        settings["buttonStyle"] = 1 if deco_theme.endswith("-Left") else (2 if chosen_idx == 2 else 0)
    else:
        settings["buttonStyle"] = chosen_idx if chosen_idx >= 0 else 0
    deco_obj = {}
    for dk in ("library", "theme", "ButtonsOnLeft", "ButtonsOnRight"):
        val = _read_kconfig_effective("kwinrc", KWIN_DECO_GROUP, dk, None, user_cfg=kwin)
        if val is not None:
            deco_obj[dk] = val
    settings["decoration"] = deco_obj

    settings["snapTrigger"] = 1 if parse_bool(fusion.get(("Decoration", "SnapLayoutsOnHover")), False) else 0
    settings["keepAboveBorder"] = parse_bool(fusion.get(("Decoration", "KeepAboveBorder")), True)
    settings["shadowCsd"] = parse_bool(fusion.get(("Decoration", "ShadowCsd")), False)
    settings["activeWindowBorder"] = parse_bool(fusion.get(("Decoration", "ActiveWindowBorder")), False)
    settings["tilingGap"] = max(
        TILING_GAP_MIN,
        min(TILING_GAP_MAX, parse_int(kwin.get((PLACEMENT_SCRIPT_GROUP, "StackGap")), TILING_GAP_DEFAULT)),
    )
    raw_mf = kwin.get((PLACEMENT_SCRIPT_GROUP, "MasterFraction"))
    master_pct = TILING_MASTER_FRACTION_DEFAULT
    if raw_mf not in (None, ""):
        try:
            mf_val = float(raw_mf)
        except ValueError:
            mf_val = None
        if mf_val is not None and math.isfinite(mf_val):
            clamped_mf = max(TILING_MASTER_FRACTION_MIN / 100.0, min(TILING_MASTER_FRACTION_MAX / 100.0, mf_val))
            master_pct = max(
                TILING_MASTER_FRACTION_MIN,
                min(TILING_MASTER_FRACTION_MAX, int(math.floor(clamped_mf * 100.0 + 0.5))),
            )
    settings["tilingMasterFraction"] = master_pct
    settings["tilingSmartGaps"] = parse_bool(kwin.get((PLACEMENT_SCRIPT_GROUP, "SmartGaps")), False)
    settings["tilingLayoutOsd"] = parse_bool(kwin.get((PLACEMENT_SCRIPT_GROUP, "LayoutSwitchOsd")), True)
    raw_def_layout = (kwin.get((PLACEMENT_SCRIPT_GROUP, "DefaultWorkspaceLayout")) or "").strip().lower()
    settings["tilingDefaultLayout"] = raw_def_layout if raw_def_layout in TILING_DEFAULT_LAYOUT_SET else "floating"
    raw_auto_float = kwin.get((PLACEMENT_SCRIPT_GROUP, "AutoFloatApps")) or ""
    settings["tilingAutoFloatApps"] = normalize_auto_float_apps(raw_auto_float) if is_valid_auto_float_apps(raw_auto_float) else ""
    borders_raw = kwin.get(("Effect-overview", "BorderActivate"))
    if borders_raw in (None, ""):
        settings["hotCorner"] = True
    else:
        borders = [parse_int(p, -1) for p in borders_raw.split(",")]
        settings["hotCorner"] = 7 in borders

    glass_raw = (fusion.get(("Effects", "Glass")) or "Full").strip().lower()
    settings["glass"] = next((i for i, n in enumerate(GLASS_NAMES) if n.lower() == glass_raw), 0)
    settings["everyScreen"] = parse_bool(fusion.get(("TopBar", "EveryScreen")), True)
    settings["everyDock"] = parse_bool(fusion.get(("Dock", "EveryScreen")), False)
    settings["solidTopBar"] = parse_bool(fusion.get(("TopBar", "SolidNextToWindows")), True)
    settings["topBarAutoHide"] = parse_bool(fusion.get(("TopBar", "AutoHide")), False)
    settings["lighterOnCritical"] = parse_bool(fusion.get(("Power", "LighterOnCritical")), True)
    settings["iconsMode"] = 0 if fusion.get(("Icons", "AppIcons")) == "designs" else 1
    settings["tilingShortcutPreset"] = preset_index_from_name(fusion.get(("Shortcuts", "TilingPreset")) or "off")

    # Lock screen & Baloo
    settings["lockNotifications"] = parse_bool(lock.get(("Greeter][LnF][General", "showNotifications")), True)
    settings["lockNotificationSummaries"] = parse_bool(lock.get(("Greeter][LnF][General", "showNotificationSummaries")), False)
    settings["fileContentIndexing"] = not parse_bool(baloo.get(("General", "only basic indexing")), False)

    # Tablet
    tmode = kwin.get(("Input", "TabletMode")) or ""
    settings["tabletMode"] = 1 if tmode == "on" else (2 if tmode == "off" else 0)
    settings["tabletApps"] = 1 if kwin.get((TABLET_SCRIPT_GROUP, "WindowMode")) == "windowed" else 0
    settings["tabletDock"] = 1 if kwin.get((TABLET_SCRIPT_GROUP, "DockHiding")) == "none" else 0
    settings["edgeLeft"] = parse_bool(kwin.get((TABLET_SCRIPT_GROUP, "EdgeLeft")), False)
    settings["edgeRight"] = parse_bool(kwin.get((TABLET_SCRIPT_GROUP, "EdgeRight")), False)

    # Gestures & desktops
    for prop_name, kwin_key, fallback in GESTURE_KEYS:
        val = (kwin.get((SNAP_SCRIPT_GROUP, kwin_key)) or "").strip().lower()
        settings[prop_name] = GESTURE_ACTIONS.index(val) if val in GESTURE_ACTIONS else fallback
    settings["desktopsInOneRow"] = parse_int(kwin.get(("Desktops", "Rows")), 2) == 1

    # Shell-backed keys (online via evaluateScript, else offline via appletsrc)
    shell_state = None
    if online:
        ok, out = plasmashell_eval(_READ_SHELL_SETTINGS_SCRIPT)
        if ok:
            try:
                shell_state = json.loads(out)
            except ValueError:
                shell_state = None
    if shell_state is not None:
        settings["magnify"] = bool(shell_state.get("magnify", True))
        settings["magnifiedSize"] = parse_int(shell_state.get("magnifiedSize"), 62)
        ds = parse_int(shell_state.get("dockSize"), 1)
        settings["dockSize"] = ds if 0 <= ds <= 2 else 1
        dpos = shell_state.get("dockPosition", "bottom")
        settings["dockPosition"] = 1 if dpos == "left" else (2 if dpos == "right" else 0)
        settings["groupWindows"] = bool(shell_state.get("groupWindows", True))
        settings["homeIndicator"] = bool(shell_state.get("homeIndicator", True))
        if shell_state.get("topBars", 0) > 0:
            settings["globalMenu"] = bool(shell_state.get("menu", True))
            settings["systemMeters"] = bool(shell_state.get("meters", False))
            op = shell_state.get("topOpacity", "")
            if op in ("adaptive", "translucent"):
                settings["solidTopBar"] = (op == "adaptive")
        else:
            settings["globalMenu"] = True
            settings["systemMeters"] = False
        if shell_state.get("hidingBars", 0) > 0:
            settings["topBarAutoHide"] = (shell_state.get("topHiding") == "autohide")
        settings["alwaysShowIsland"] = bool(shell_state.get("alwaysShowIsland", False)) if shell_state.get("liveChips", 0) > 0 else False
        kp = shell_state.get("keyboardPolicy", "tablet")
        settings["keyboardPolicy"] = KEYBOARD_POLICIES.index(kp) if kp in KEYBOARD_POLICIES else 0
        pw = parse_int(shell_state.get("popupWidth"), QUICKSETTINGS_WIDTH_DEFAULT)
        settings["quickSettingsWidth"] = max(QUICKSETTINGS_WIDTH_MIN, min(QUICKSETTINGS_WIDTH_MAX, pw))
        settings["launcherRecentFiles"] = bool(shell_state.get("recentFiles", True))
        settings["launcherRecentApps"] = bool(shell_state.get("recentApps", True))
        settings["launcherPlaces"] = bool(shell_state.get("places", True))
        hidden = shell_state.get("filterMode") == 1 and shell_state.get("filterPattern") == HIDE_ALL_PATTERN
        settings["desktopIcons"] = not hidden
        settings["iconSize"] = parse_int(shell_state.get("iconSize"), 3)
    else:
        settings.update(_read_offline_shell_settings())
    # When the power service holds dock magnification off at the critical battery tier,
    # export the user's saved preference ([Power] UserDockMagnify) just like KCM does.
    power_critical = (
        (fusion.get(("Power", "Tier")) or "").strip().lower() == "critical"
        and parse_bool(fusion.get(("Power", "LighterOnCritical")), True)
    )
    if power_critical and ("Power", "UserDockMagnify") in fusion:
        settings["magnify"] = parse_bool(fusion.get(("Power", "UserDockMagnify")), settings["magnify"])
    return settings


_INT_RANGES = {
    "style": (0, 2),
    "buttonStyle": (0, 2),
    "snapTrigger": (0, 1),
    "glass": (0, 2),
    "iconsMode": (0, 1),
    "magnifiedSize": (48, 72),
    "dockSize": (0, 2),
    "dockPosition": (0, 2),
    "iconSize": (0, 6),
    "dndBehavior": (0, 1),
    "tabletMode": (0, 2),
    "tabletApps": (0, 1),
    "tabletDock": (0, 1),
    "keyboardPolicy": (0, 2),
    "quickSettingsWidth": (QUICKSETTINGS_WIDTH_MIN, QUICKSETTINGS_WIDTH_MAX),
    "gestureSwipeUp": (0, 8),
    "gestureSwipeDown": (0, 8),
    "gestureSwipeLeft": (0, 8),
    "gestureSwipeRight": (0, 8),
    "gesturePinchIn": (0, 8),
    "gesturePinchOut": (0, 8),
    "tilingGap": (TILING_GAP_MIN, TILING_GAP_MAX),
    "tilingMasterFraction": (TILING_MASTER_FRACTION_MIN, TILING_MASTER_FRACTION_MAX),
    "tilingShortcutPreset": (0, 2),
}
_BOOL_SETTINGS = frozenset({
    "magnify", "globalMenu", "hotCorner", "keepAboveBorder", "shadowCsd", "activeWindowBorder", "tilingSmartGaps",
    "tilingLayoutOsd", "highContrast", "lockNotifications",
    "lockNotificationSummaries", "reduceMotion", "groupWindows", "solidTopBar",
    "topBarAutoHide", "alwaysShowIsland", "systemMeters", "everyScreen", "everyDock", "desktopIcons",
    "lighterOnCritical", "fileContentIndexing", "edgeLeft", "edgeRight",
    "homeIndicator", "launcherRecentFiles", "launcherRecentApps", "launcherPlaces",
    "desktopsInOneRow", "fusionDecoration",
})


def _kdecoration3_plugin_installed(plugin_id):
    if not plugin_id or "/" in plugin_id or ".." in plugin_id:
        return False
    dirs = [d for d in os.environ.get("QT_PLUGIN_PATH", "").split(":") if d]
    dirs.extend([
        "/usr/lib64/qt6/plugins",
        "/usr/lib/qt6/plugins",
        "/usr/lib/x86_64-linux-gnu/qt6/plugins",
        "/usr/lib/aarch64-linux-gnu/qt6/plugins",
        "/run/current-system/sw/lib/qt-6/plugins",
    ])
    return any(os.path.isfile(os.path.join(d, "org.kde.kdecoration3", f"{plugin_id}.so")) for d in dirs)


def _cpp_decoration_installed():
    return _kdecoration3_plugin_installed(DECORATION_ID)


def _shadow_csd_state_dir():
    v = os.environ.get("XDG_STATE_HOME", "")
    base = v if os.path.isabs(v) else os.path.join(os.path.expanduser("~"), ".local", "state")
    return os.path.join(base, "plasma-fusion")


def _shadow_csd_plugin_path():
    dirs = [d for d in os.environ.get("QT_PLUGIN_PATH", "").split(":") if d]
    dirs.extend([
        "/usr/lib64/qt6/plugins",
        "/usr/lib/qt6/plugins",
        "/usr/lib/x86_64-linux-gnu/qt6/plugins",
        "/usr/lib/aarch64-linux-gnu/qt6/plugins",
        "/run/current-system/sw/lib/qt-6/plugins",
    ])
    for d in dirs:
        cand = os.path.join(d, "org.kde.kdecoration3", f"{DECORATION_ID}.so")
        if os.path.isfile(cand):
            return cand
    return None


def _shadow_csd_kwin_ok():
    kwin_bin = shutil.which("kwin_wayland") or shutil.which("kwin")
    if not kwin_bin:
        return False
    try:
        proc = subprocess.run([kwin_bin, "--version"], capture_output=True, text=True, timeout=3, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return False
    if proc.returncode != 0:
        return False
    m = re.search(r"(\d+)\.(\d+)(?:\.(\d+))?", proc.stdout or "")
    if not m:
        return False
    major, minor, patch = int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)
    return major > 6 or (major == 6 and (minor > 7 or (minor == 7 and patch >= 90)))


def _decode_cbor(data, pos):
    if pos >= len(data):
        raise ValueError("truncated CBOR")
    ib = data[pos]
    pos += 1
    major, ai = ib >> 5, ib & 0x1F

    def read_len(info, p):
        if info < 24:
            return info, p
        if info == 24:
            return data[p], p + 1
        if info == 25:
            return int.from_bytes(data[p:p + 2], "big"), p + 2
        if info == 26:
            return int.from_bytes(data[p:p + 4], "big"), p + 4
        if info == 27:
            return int.from_bytes(data[p:p + 8], "big"), p + 8
        raise ValueError("unsupported CBOR additional info")

    if major == 0:
        return read_len(ai, pos)
    if major == 1:
        v, pos = read_len(ai, pos)
        return -1 - v, pos
    if major == 2:
        n, pos = read_len(ai, pos)
        return data[pos:pos + n], pos + n
    if major == 3:
        n, pos = read_len(ai, pos)
        return data[pos:pos + n].decode("utf-8", errors="replace"), pos + n
    if major == 4:
        if ai == 31:
            arr = []
            while data[pos] != 0xFF:
                v, pos = _decode_cbor(data, pos)
                arr.append(v)
            return arr, pos + 1
        n, pos = read_len(ai, pos)
        arr = []
        for _ in range(n):
            v, pos = _decode_cbor(data, pos)
            arr.append(v)
        return arr, pos
    if major == 5:
        if ai == 31:
            mp = {}
            while data[pos] != 0xFF:
                k, pos = _decode_cbor(data, pos)
                v, pos = _decode_cbor(data, pos)
                mp[k] = v
            return mp, pos + 1
        n, pos = read_len(ai, pos)
        mp = {}
        for _ in range(n):
            k, pos = _decode_cbor(data, pos)
            v, pos = _decode_cbor(data, pos)
            mp[k] = v
        return mp, pos
    if major == 6:
        _tag, pos = read_len(ai, pos)
        return _decode_cbor(data, pos)
    if major == 7:
        if ai == 20:
            return False, pos
        if ai == 21:
            return True, pos
        if ai in (22, 23):
            return None, pos
        if ai == 25:
            return 0.0, pos + 2
        if ai == 26:
            return 0.0, pos + 4
        if ai == 27:
            return 0.0, pos + 8
        return None, pos
    raise ValueError("invalid CBOR major")


def _metadata_has_shadow(meta):
    if not isinstance(meta, dict):
        return False
    kd = meta.get("org.kde.kdecoration3")
    if not isinstance(kd, dict):
        return False
    styles = kd.get("styles")
    if not isinstance(styles, list):
        return False
    return any(isinstance(s, str) and s.lower() == "shadow" for s in styles)


def _shadow_csd_plugin_has_shadow(so_path):
    if not so_path or not os.path.isfile(so_path):
        return False
    qpi = shutil.which("qtplugininfo6")
    if qpi:
        try:
            proc = subprocess.run([qpi, "--full-json", so_path], capture_output=True, text=True, timeout=5, check=False)
            if proc.returncode == 0:
                doc = json.loads(proc.stdout)
                if isinstance(doc, dict):
                    return _metadata_has_shadow(doc.get("MetaData"))
        except (OSError, subprocess.TimeoutExpired, ValueError):
            pass
    try:
        with open(so_path, "rb") as f:
            blob = f.read(16 * 1024 * 1024)
    except OSError:
        return False
    # Qt 6.9+ ELF note (.note.qt.metadata): name "qt-project!\x00", type 0x74510001, 4-byte header + CBOR.
    note_tag = b"qt-project!\x00"
    start = 0
    while True:
        idx = blob.find(note_tag, start)
        if idx < 0:
            break
        start = idx + 1
        if idx < 12:
            continue
        namesz, descsz, ntype = struct.unpack_from("<III", blob, idx - 12)
        if namesz == 12 and ntype == 0x74510001 and descsz > 4:
            desc_off = idx + ((namesz + 3) & ~3)
            desc = blob[desc_off:desc_off + descsz]
            if len(desc) > 4:
                try:
                    top, _ = _decode_cbor(desc, 4)
                    if isinstance(top, dict):
                        meta = top.get(4) if 4 in top else top.get("MetaData")
                        if _metadata_has_shadow(meta):
                            return True
                except Exception:
                    pass
    # Legacy Qt 6.0-6.8 QTMETADATA ! header + CBOR.
    legacy_tag = b"QTMETADATA !"
    start = 0
    while True:
        idx = blob.find(legacy_tag, start)
        if idx < 0:
            break
        start = idx + 1
        cbor_off = idx + 16
        if cbor_off < len(blob):
            try:
                top, _ = _decode_cbor(blob, cbor_off)
                if isinstance(top, dict):
                    meta = top.get(4) if 4 in top else top.get("MetaData")
                    if _metadata_has_shadow(meta):
                        return True
            except Exception:
                pass
    return False


def _shadow_csd_capable(fusion_deco_active):
    if not fusion_deco_active:
        return False
    if not _shadow_csd_kwin_ok():
        return False
    so_path = _shadow_csd_plugin_path()
    return bool(so_path and _shadow_csd_plugin_has_shadow(so_path))


@contextmanager
def _shadow_csd_lock():
    state_dir = _shadow_csd_state_dir()
    os.makedirs(state_dir, exist_ok=True)
    lock_path = os.path.join(state_dir, "shadow-csd-rules.lock")
    check_target_not_symlink_or_special(lock_path)
    flags = os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)
    fd = os.open(lock_path, flags, 0o600)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise ValueError("shadow-csd lock path is not a regular file")
        fcntl.flock(fd, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


def _shadow_csd_edit_kwinrulesrc_unlocked(enable):
    """Apply or strip Plasma Fusion's 2 Style::Shadow rules in kwinrulesrc (caller holds flock).

    Never writes [General] count= and never creates [General] rules= when absent.
    Always appends managed UUIDs to the END of Order= (and legacy non-empty rules= if present).
    """
    rules_path = os.path.join(xdg_config_home(), "kwinrulesrc")
    state_dir = _shadow_csd_state_dir()
    state_file = os.path.join(state_dir, "shadow-csd-rules")
    managed_set = set(SHADOW_CSD_UUIDS)

    def strip_header_flags(hdr):
        g = hdr.strip()
        while re.search(r"\[\$[a-zA-Z]*\]$", g):
            g = re.sub(r"\[\$[a-zA-Z]*\]$", "", g)
        return g[1:-1] if (g.startswith("[") and g.endswith("]")) else ""

    def split_csv(val):
        seen = []
        for item in val.split(","):
            tok = item.strip()
            if tok and tok not in seen:
                seen.append(tok)
        return seen

    def read_inherited_order():
        cfg_home = xdg_config_home()
        dirs = [os.path.join(cfg_home, "kdedefaults")]
        raw_xdg = os.environ.get("XDG_CONFIG_DIRS", "") or DEFAULT_SYSTEM_CONFIG_DIRS
        for d in raw_xdg.split(":"):
            d = d.rstrip("/") or ("/" if d.startswith("/") else "")
            if d and os.path.isabs(d) and d != cfg_home and d not in dirs:
                dirs.append(d)
        fallback_rules = []
        fallback_groups = []
        for d in dirs:
            layer = os.path.join(d, "kwinrulesrc")
            if not os.path.isfile(layer):
                continue
            try:
                raw = read_regular_bounded(layer, max_bytes=MAX_KCONFIG_FILE_SIZE).decode("utf-8", errors="replace")
            except (OSError, ValueError):
                continue
            cur_sec = ""
            layer_order = None
            layer_deleted = False
            for ln in _split_ini_lines(raw):
                st = ln.strip()
                if st.startswith("["):
                    cur_sec = strip_header_flags(st)
                    if (
                        cur_sec
                        and cur_sec != "General"
                        and not cur_sec.startswith("$")
                        and cur_sec not in managed_set
                        and cur_sec not in fallback_groups
                    ):
                        fallback_groups.append(cur_sec)
                    continue
                if cur_sec != "General" or not st or st.startswith("#"):
                    continue
                k = ln.split("=", 1)[0].strip() if "=" in ln else st
                basek = re.sub(r"\[\$[a-zA-Z]*\]$", "", k)
                if re.search(r"\[\$[a-zA-Z]*d[a-zA-Z]*\]$", k):
                    if basek == "Order":
                        layer_deleted = True
                        layer_order = None
                    continue
                if "=" not in ln:
                    continue
                _, rv = ln.split("=", 1)
                if basek == "Order":
                    layer_order = split_csv(rv)
                    layer_deleted = False
                elif basek == "rules" and rv.strip() and not fallback_rules:
                    fallback_rules = split_csv(rv)
            if layer_deleted:
                return (False, [])
            if layer_order is not None:
                return (True, layer_order)
        if fallback_rules:
            return (True, fallback_rules)
        return (False, fallback_groups)

    check_target_not_symlink_or_special(rules_path)
    check_target_not_symlink_or_special(state_file)
    existing_mode = 0o600
    raw_text = ""
    if os.path.exists(rules_path):
        existing_mode = stat.S_IMODE(os.stat(rules_path).st_mode)
        raw_text = read_regular_bounded(rules_path, max_bytes=MAX_KCONFIG_FILE_SIZE).decode("utf-8", errors="replace")

    if not enable and not raw_text:
        try:
            os.unlink(state_file)
        except FileNotFoundError:
            pass
        return

    preamble = []
    sections = []  # list of [name, [lines...]]
    for line in _split_ini_lines(raw_text):
        st = line.strip()
        if st.startswith("["):
            sections.append([strip_header_flags(st), [line]])
        elif not sections:
            preamble.append(line)
        else:
            sections[-1][1].append(line)

    while preamble and not preamble[-1].strip():
        preamble.pop()
    for sec in sections:
        while len(sec[1]) > 1 and not sec[1][-1].strip():
            sec[1].pop()

    kept_sections = [s for s in sections if s[0] not in managed_set]
    gen_idx = next((i for i, s in enumerate(kept_sections) if s[0] == "General"), None)
    non_gen_names = [s[0] for s in kept_sections if s[0] != "General" and not s[0].startswith("$")]

    if not enable:
        has_managed = len(kept_sections) != len(sections)
        if not has_managed and gen_idx is not None:
            for ln in kept_sections[gen_idx][1][1:]:
                st = ln.strip()
                if st and not st.startswith("#") and "=" in ln:
                    rk, rv = ln.split("=", 1)
                    k = rk.strip()
                    basek = re.sub(r"\[\$[a-zA-Z]*\]$", "", k)
                    if not re.search(r"\[\$[a-zA-Z]*d[a-zA-Z]*\]$", k) and basek in ("Order", "rules"):
                        if any(tok in managed_set for tok in split_csv(rv)):
                            has_managed = True
                            break
        if not has_managed:
            try:
                os.unlink(state_file)
            except FileNotFoundError:
                pass
            return

    if enable:
        new_blocks = []
        for uid, desc, wmclass in SHADOW_CSD_RULES:
            new_blocks.append([
                uid,
                [
                    f"[{uid}]",
                    f"Description={desc}",
                    "Enabled=true",
                    "decorationpolicy=shadow",
                    "decorationpolicyrule=2",
                    "hastransientparent=false",
                    "hastransientparentmatch=1",
                    "types=1",
                    f"wmclass={wmclass}",
                    "wmclasscomplete=false",
                    "wmclassmatch=3",
                ],
            ])
        if gen_idx is None:
            inh_explicit, inherited = read_inherited_order()
            seed = inherited if inh_explicit else (inherited + [x for x in non_gen_names if x not in inherited])
            order_items = [x for x in seed if x not in managed_set] + list(SHADOW_CSD_UUIDS)
            out_sections = kept_sections + new_blocks + [["General", ["[General]", "Order=" + ",".join(order_items)]]]
        else:
            gen_lines = kept_sections[gen_idx][1]
            saw_order = False
            order_deleted = False
            legacy_rules_val = ""
            for ln in gen_lines[1:]:
                st = ln.strip()
                if not st or st.startswith("#"):
                    continue
                k = ln.split("=", 1)[0].strip() if "=" in ln else st
                basek = re.sub(r"\[\$[a-zA-Z]*\]$", "", k)
                if re.search(r"\[\$[a-zA-Z]*d[a-zA-Z]*\]$", k):
                    if basek == "Order":
                        order_deleted = True
                        saw_order = False
                    continue
                if "=" not in ln:
                    continue
                _, rv = ln.split("=", 1)
                if basek == "Order":
                    saw_order = True
                    order_deleted = False
                elif basek == "rules" and rv.strip():
                    legacy_rules_val = rv.strip()
            new_gen = [gen_lines[0]]
            for ln in gen_lines[1:]:
                st = ln.strip()
                if st and not st.startswith("#") and "=" in ln:
                    rk, rv = ln.split("=", 1)
                    k = rk.strip()
                    basek = re.sub(r"\[\$[a-zA-Z]*\]$", "", k)
                    if not re.search(r"\[\$[a-zA-Z]*d[a-zA-Z]*\]$", k):
                        if basek == "Order":
                            items = [x for x in split_csv(rv) if x not in managed_set] + list(SHADOW_CSD_UUIDS)
                            new_gen.append(f"{rk}={','.join(items)}")
                            continue
                        if basek == "rules" and rv.strip():
                            items = [x for x in split_csv(rv) if x not in managed_set] + list(SHADOW_CSD_UUIDS)
                            new_gen.append(f"{rk}={','.join(items)}")
                            continue
                new_gen.append(ln)
            if not saw_order:
                if legacy_rules_val:
                    seed = split_csv(legacy_rules_val)
                else:
                    inh_explicit, inherited = (False, []) if order_deleted else read_inherited_order()
                    seed = inherited if inh_explicit else (inherited + [x for x in non_gen_names if x not in inherited])
                items = [x for x in seed if x not in managed_set] + list(SHADOW_CSD_UUIDS)
                new_gen.append("Order=" + ",".join(items))
            out_sections = kept_sections[:gen_idx] + new_blocks + [["General", new_gen]] + kept_sections[gen_idx + 1:]
    else:
        out_sections = []
        for name, lines in kept_sections:
            if name != "General":
                out_sections.append([name, lines])
                continue
            new_gen = [lines[0]]
            has_hdr_flags = bool(re.search(r"\[\$[a-zA-Z]*\]", lines[0]))
            body_nonblank = False
            for ln in lines[1:]:
                st = ln.strip()
                if st and not st.startswith("#") and "=" in ln:
                    rk, rv = ln.split("=", 1)
                    k = rk.strip()
                    basek = re.sub(r"\[\$[a-zA-Z]*\]$", "", k)
                    if not re.search(r"\[\$[a-zA-Z]*d[a-zA-Z]*\]$", k) and basek in ("Order", "rules"):
                        raw_items = split_csv(rv)
                        if not any(x in managed_set for x in raw_items):
                            new_gen.append(ln)
                            body_nonblank = True
                            continue
                        items = [x for x in raw_items if x not in managed_set]
                        if not items:
                            if basek == "Order" and (non_gen_names or read_inherited_order()[1]):
                                new_gen.append(f"{rk}=")
                                body_nonblank = True
                            continue
                        new_gen.append(f"{rk}={','.join(items)}")
                        body_nonblank = True
                        continue
                new_gen.append(ln)
                if st:
                    body_nonblank = True
            while len(new_gen) > 1 and not new_gen[-1].strip():
                new_gen.pop()
            if body_nonblank or has_hdr_flags:
                out_sections.append([name, new_gen])

    has_pre = any(ln.strip() for ln in preamble)
    if not enable and not out_sections and not has_pre:
        try:
            os.unlink(rules_path)
        except FileNotFoundError:
            pass
    else:
        blocks = []
        if has_pre:
            blocks.append("\n".join(preamble))
        for _name, lines in out_sections:
            blocks.append("\n".join(lines))
        os.makedirs(os.path.dirname(rules_path), exist_ok=True)
        atomic_write_bytes(rules_path, ("\n\n".join(blocks) + "\n").encode("utf-8"), mode=existing_mode)

    if enable:
        atomic_write_bytes(state_file, ("\n".join(SHADOW_CSD_UUIDS) + "\n").encode("utf-8"), mode=0o600)
    else:
        try:
            os.unlink(state_file)
        except FileNotFoundError:
            pass


def _shadow_csd_edit_kwinrulesrc(enable):
    with _shadow_csd_lock():
        _shadow_csd_edit_kwinrulesrc_unlocked(enable)


def _shadow_csd_apply(enable):
    rules_path = os.path.join(xdg_config_home(), "kwinrulesrc")
    state_file = os.path.join(_shadow_csd_state_dir(), "shadow-csd-rules")

    def snapshot_file(path):
        check_target_not_symlink_or_special(path)
        if not os.path.exists(path):
            return (False, b"", 0o600)
        mode = stat.S_IMODE(os.stat(path).st_mode)
        data = read_regular_bounded(path, max_bytes=MAX_KCONFIG_FILE_SIZE)
        return (True, data, mode)

    def restore_file(path, snap):
        existed, data, mode = snap
        try:
            if not existed:
                try:
                    os.unlink(path)
                except FileNotFoundError:
                    pass
            else:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                atomic_write_bytes(path, data, mode=mode)
        except (OSError, ValueError):
            pass

    with _shadow_csd_lock():
        rules_snap = snapshot_file(rules_path)
        state_snap = snapshot_file(state_file)
        try:
            _shadow_csd_edit_kwinrulesrc_unlocked(enable)
            config_write("plasmafusionrc", ["Decoration"], "ShadowCsd", "true" if enable else "false", val_type="bool")
        except Exception:
            restore_file(rules_path, rules_snap)
            restore_file(state_file, state_snap)
            raise


def _aurorae_theme_installed(theme):
    if not theme or "/" in theme or ".." in theme or theme.startswith("."):
        return False
    return any(os.path.isfile(os.path.join(d, "aurorae", "themes", theme, "metadata.desktop")) for d in xdg_data_dirs())


def _external_decoration_installed(library, theme):
    if library.startswith("org.kde.kwin.aurorae") and theme.startswith(AURORAE_PREFIX):
        name = theme[len(AURORAE_PREFIX):]
        if not name or "/" in name or ".." in name or name.startswith("."):
            return False
        return any(os.path.isdir(os.path.join(d, "aurorae", "themes", name)) for d in xdg_data_dirs())
    return _kdecoration3_plugin_installed(library)


def _appletsrc_has_extra_docks(cfg=None):
    """Return True if persisted appletsrc has generated everyScreenCopy dock copies
    or original docks with onlyCurrentScreenBefore awaiting live-session restoration."""
    if cfg is None:
        cfg = read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
    for (group, key), val in cfg.items():
        if key == "everyScreenCopy" and parse_bool(val, False):
            if (
                re.fullmatch(r"Containments\]\[\d+\]\[PlasmaFusion", group)
                or re.fullmatch(r"Containments\]\[\d+\]\[Applets\]\[\d+\](?:\]\[Configuration)?\]\[PlasmaFusion", group)
            ):
                return True
        if key == "onlyCurrentScreenBefore" and (val or "").strip() != "":
            if re.fullmatch(r"Containments\]\[\d+\]\[Applets\]\[\d+\](?:\]\[Configuration)?\]\[PlasmaFusion", group):
                return True
    return False


def _appletsrc_has_extra_topbars(cfg=None):
    """Return True if persisted appletsrc has Plasma Fusion top bars on more than one screen."""
    if cfg is None:
        cfg = read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
    bar_cids = set()
    bar_screens = set()
    for (group, key), val in cfg.items():
        if key == "plugin" and val == "org.plasmafusion.appname":
            am = re.fullmatch(r"Containments\]\[(\d+)\]\[Applets\]\[\d+", group)
            if am:
                cid = am.group(1)
                bar_cids.add(cid)
                bar_screens.add((cfg.get((f"Containments][{cid}", "lastScreen")) or "").strip() or cid)
    return len(bar_cids) > 1 and len(bar_screens) > 1


def import_settings_section(settings, dry_run=False, online=None):
    """Apply KCM settings section (online via config-write + D-Bus, or offline to KConfig files)."""
    if not isinstance(settings, dict):
        raise ValueError("settings must be an object")
    if online is None:
        online = plasmashell_available()
    notes = []
    not_taken = 0
    valid = {}
    for key, (lo, hi) in _INT_RANGES.items():
        if key not in settings:
            continue
        val = settings[key]
        if _is_whole_int(val) and lo <= val <= hi:
            valid[key] = val
        else:
            not_taken += 1
    for key in _BOOL_SETTINGS:
        if key not in settings:
            continue
        val = settings[key]
        if isinstance(val, bool):
            valid[key] = val
        else:
            not_taken += 1
    if "tilingDefaultLayout" in settings:
        val = settings["tilingDefaultLayout"]
        if isinstance(val, str) and val in TILING_DEFAULT_LAYOUT_SET:
            valid["tilingDefaultLayout"] = val
        else:
            not_taken += 1
    if "tilingAutoFloatApps" in settings:
        val = settings["tilingAutoFloatApps"]
        if isinstance(val, str) and is_valid_auto_float_apps(val):
            valid["tilingAutoFloatApps"] = normalize_auto_float_apps(val)
        else:
            not_taken += 1
    if "accentMode" in settings:
        am = settings["accentMode"]
        ac = settings.get("accentColor")
        if _is_whole_int(am) and am in (0, 2):
            valid["accentMode"] = am
        elif _is_whole_int(am) and am == 1 and isinstance(ac, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", ac):
            valid["accentMode"] = 1
            valid["accentColor"] = ac.lower()
        else:
            not_taken += 1

    if dry_run:
        skipped_dry = 0
        if not online:
            for live_key in ("globalMenu", "systemMeters"):
                if live_key in valid:
                    skipped_dry += 1
                    notes.append(f"{live_key} requires a running Plasma desktop and would be skipped offline")
            if valid.get("everyScreen") is False and _appletsrc_has_extra_topbars():
                skipped_dry += 1
                notes.append("everyScreen=false requires a running Plasma desktop to remove existing extra top bars; would be skipped offline")
            if valid.get("everyDock") is False and _appletsrc_has_extra_docks():
                skipped_dry += 1
                notes.append(
                    "everyDock=false requires a running Plasma desktop to remove generated extra docks "
                    "and restore dock screen filtering; would be skipped offline"
                )
        if valid.get("shadowCsd") is True:
            if valid.get("fusionDecoration") is True:
                target_fusion = _cpp_decoration_installed()
            elif valid.get("fusionDecoration") is False:
                target_fusion = False
            else:
                target_fusion = _effective_kwin_deco_is_fusion()
            if not _shadow_csd_capable(target_fusion):
                skipped_dry += 1
                notes.append("shadowCsd requires Plasma 6.8 and the Plasma Fusion window decoration; would be skipped")
        return max(0, len(valid) - skipped_dry), not_taken, notes

    def _revert_kwin_deco_key(key):
        # Remove the user override from ~/.config/kwinrc without writing a KConfig [$d] deletion
        # marker so inheritance from kdedefaults/kwinrc or KWin's built-in default is preserved.
        path = os.path.join(xdg_config_home(), "kwinrc")
        _edit_ini_offline(path, KWIN_DECO_GROUP, key, "", delete=True)
        if online:
            raw_key = key.encode("utf-8")
            run_busctl([
                "--", "emit", "/kwinrc", "org.kde.kconfig.notify", "ConfigChanged",
                "a{saay}", "1", KWIN_DECO_GROUP, "1", str(len(raw_key)),
                *(str(b) for b in raw_key),
            ])

    prev_globals = read_kconfig_file("kdeglobals")
    prev_auto = parse_bool(prev_globals.get(("KDE", "AutomaticLookAndFeel")), False)
    prev_lnf = (prev_globals.get(("KDE", "LookAndFeelPackage")) or "").strip()
    prev_hc = (prev_globals.get(("General", "ColorScheme")) or "").strip() == HIGH_CONTRAST_SCHEME
    pre_kwin_cfg = read_kconfig_file("kwinrc")
    pre_left = (
        pre_kwin_cfg[(KWIN_DECO_GROUP, "ButtonsOnLeft")]
        if (KWIN_DECO_GROUP, "ButtonsOnLeft") in pre_kwin_cfg
        else _read_kconfig_inherited("kwinrc", KWIN_DECO_GROUP, "ButtonsOnLeft", "M")
    )
    pre_right = (
        pre_kwin_cfg[(KWIN_DECO_GROUP, "ButtonsOnRight")]
        if (KWIN_DECO_GROUP, "ButtonsOnRight") in pre_kwin_cfg
        else _read_kconfig_inherited("kwinrc", KWIN_DECO_GROUP, "ButtonsOnRight", "IAX")
    )
    pre_theme_left_layout = pre_left == "XIA" and pre_right == "_"

    skipped_count = 0
    kwin_reconfig = False
    overview_reconfig = False
    style_changed = False
    theme_applied = False
    if "style" in valid:
        config_write("kdeglobals", ["KDE"], "DefaultLightLookAndFeel", LIGHT_LNF)
        config_write("kdeglobals", ["KDE"], "DefaultDarkLookAndFeel", DARK_LNF)
        if valid["style"] == 2:
            config_write("kdeglobals", ["KDE"], "AutomaticLookAndFeel", "true", val_type="bool")
        else:
            lnf = LIGHT_LNF if valid["style"] == 0 else DARK_LNF
            config_write("kdeglobals", ["KDE"], "AutomaticLookAndFeel", "false", val_type="bool")
            style_changed = prev_auto or prev_lnf != lnf
            if online:
                if style_changed:
                    tool = shutil.which("plasma-apply-lookandfeel")
                    if not tool:
                        notes.append(f"plasma-apply-lookandfeel was not found; Global Theme {lnf} was not applied")
                        skipped_count += 1
                    else:
                        try:
                            proc = subprocess.run([tool, "--apply", lnf], capture_output=True, text=True, timeout=30, check=False)
                        except (OSError, subprocess.TimeoutExpired) as exc:
                            notes.append(f"plasma-apply-lookandfeel --apply {lnf} failed: {exc}")
                            skipped_count += 1
                        else:
                            if proc.returncode != 0:
                                detail = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
                                notes.append(f"plasma-apply-lookandfeel --apply {lnf} failed: {detail}")
                                skipped_count += 1
                            else:
                                theme_applied = True
            else:
                config_write("kdeglobals", ["KDE"], "LookAndFeelPackage", lnf)
                if style_changed:
                    notes.append(
                        f"offline import recorded Global Theme {lnf}; apply it in a Plasma session with plasma-apply-lookandfeel --apply {lnf}"
                    )
    if "highContrast" in valid:
        want_hc = bool(valid["highContrast"])
        need_scheme = (want_hc != prev_hc) or (want_hc and style_changed) or (not online and style_changed)
        if need_scheme:
            cur_lnf = (read_kconfig_file("kdeglobals").get(("KDE", "LookAndFeelPackage")) or "").strip()
            is_light = cur_lnf == LIGHT_LNF
            scheme = HIGH_CONTRAST_SCHEME if want_hc else (LIGHT_SCHEME if is_light else DARK_SCHEME)
            cs_tool = shutil.which("plasma-apply-colorscheme") if online else None
            if cs_tool:
                try:
                    proc = subprocess.run([cs_tool, scheme], capture_output=True, text=True, timeout=30, check=False)
                except (OSError, subprocess.TimeoutExpired) as exc:
                    notes.append(f"plasma-apply-colorscheme {scheme} failed: {exc}")
                    skipped_count += 1
                else:
                    if proc.returncode != 0:
                        detail = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
                        notes.append(f"plasma-apply-colorscheme {scheme} failed: {detail}")
                        skipped_count += 1
                    elif shutil.which("gsettings"):
                        subprocess.run(
                            ["gsettings", "set", "org.gnome.desktop.a11y.interface", "high-contrast", "true" if want_hc else "false"],
                            capture_output=True,
                            timeout=10,
                            check=False,
                        )
            else:
                config_write("kdeglobals", ["General"], "ColorScheme", scheme)
        elif online and style_changed and not want_hc and shutil.which("gsettings"):
            subprocess.run(
                ["gsettings", "set", "org.gnome.desktop.a11y.interface", "high-contrast", "false"],
                capture_output=True,
                timeout=10,
                check=False,
            )
    if "accentMode" in valid:
        am = valid["accentMode"]
        accent_arg = ""
        if am == 0:
            config_write("kdeglobals", ["General"], "AccentColor", delete=True)
            config_write("kdeglobals", ["General"], "accentColorFromWallpaper", delete=True)
            accent_arg = "transparent"
        elif am == 1:
            rgb = hex_to_rgb_csv(valid["accentColor"])
            config_write("kdeglobals", ["General"], "AccentColor", rgb)
            config_write("kdeglobals", ["General"], "LastUsedCustomAccentColor", rgb)
            config_write("kdeglobals", ["General"], "accentColorFromWallpaper", delete=True)
            accent_arg = valid["accentColor"]
        elif am == 2:
            config_write("kdeglobals", ["General"], "accentColorFromWallpaper", "true", val_type="bool")
            if online:
                ok_col, col_data = run_busctl(
                    ["call", "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell", "color"],
                    expect_json=True,
                )
                if ok_col and isinstance(col_data, dict) and col_data.get("data"):
                    argb = col_data["data"][0]
                    if isinstance(argb, int) and ((argb >> 24) & 0xFF) > 0:
                        r_c, g_c, b_c = (argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF
                        config_write("kdeglobals", ["General"], "AccentColor", f"{r_c},{g_c},{b_c}")
                        accent_arg = f"#{r_c:02x}{g_c:02x}{b_c:02x}"
        if online and accent_arg and shutil.which("plasma-apply-colorscheme"):
            try:
                proc = subprocess.run(
                    ["plasma-apply-colorscheme", "--accent-color", accent_arg],
                    capture_output=True,
                    text=True,
                    timeout=30,
                    check=False,
                )
            except (OSError, subprocess.TimeoutExpired) as exc:
                notes.append(f"plasma-apply-colorscheme --accent-color {accent_arg} failed: {exc}")
            else:
                if proc.returncode == 0:
                    run_busctl(["emit", "/KGlobalSettings", "org.kde.KGlobalSettings", "notifyChange", "ii", "0", "0"])
                else:
                    detail = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
                    notes.append(f"plasma-apply-colorscheme --accent-color {accent_arg} failed: {detail}")
    def _sync_decoration_button_layout(left_mode, prev_was_left, cpp_installed, preserve_left_backup=False, write_style=None):
        # Match kcm-cpp applyDecoration: sync kwinrc ButtonsOnLeft/ButtonsOnRight even when
        # org.plasmafusion.decoration is installed so kde-gtk-config updates CSD apps, while
        # saving user key presence and restoring any customized non-default or inherited order
        # cleanly across LeftCircles toggles.
        kwin_cfg = read_kconfig_file("kwinrc")
        has_user_left = (KWIN_DECO_GROUP, "ButtonsOnLeft") in kwin_cfg
        has_user_right = (KWIN_DECO_GROUP, "ButtonsOnRight") in kwin_cfg
        user_left = kwin_cfg[(KWIN_DECO_GROUP, "ButtonsOnLeft")] if has_user_left else None
        user_right = kwin_cfg[(KWIN_DECO_GROUP, "ButtonsOnRight")] if has_user_right else None
        eff_left = user_left if has_user_left else _read_kconfig_inherited("kwinrc", KWIN_DECO_GROUP, "ButtonsOnLeft", "M")
        eff_right = user_right if has_user_right else _read_kconfig_inherited("kwinrc", KWIN_DECO_GROUP, "ButtonsOnRight", "IAX")
        left_written = eff_left == "XIA" and eff_right == "_"
        fusion_cfg = read_kconfig_file("plasmafusionrc")
        has_prev_left = ("Decoration", "PreviousButtonsOnLeft") in fusion_cfg
        has_prev_right = ("Decoration", "PreviousButtonsOnRight") in fusion_cfg
        has_prev_saved = parse_bool(fusion_cfg.get(("Decoration", "PreviousButtonsSaved")), False)
        has_prev = has_prev_left or has_prev_right or has_prev_saved
        partial_left_layout = prev_was_left and not left_written and (eff_left == "XIA" or eff_right == "_")
        if left_mode:
            if not left_written and not preserve_left_backup and not partial_left_layout:
                has_custom = eff_left != "M" or eff_right != "IAX"
                if has_custom:
                    if has_user_left:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnLeft", user_left)
                    else:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnLeft", delete=True)
                    if has_user_right:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnRight", user_right)
                    else:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnRight", delete=True)
                    if not has_user_left and not has_user_right:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsSaved", "true", val_type="bool")
                    else:
                        config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsSaved", delete=True)
                elif has_prev:
                    config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnLeft", delete=True)
                    config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnRight", delete=True)
                    config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsSaved", delete=True)
            if write_style is not None:
                config_write("plasmafusionrc", ["Decoration"], "ButtonStyle", write_style)
            config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnLeft", "XIA")
            config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnRight", "_")
        else:
            if (not cpp_installed) or left_written or partial_left_layout or preserve_left_backup:
                if has_prev:
                    if has_prev_left:
                        config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnLeft", fusion_cfg[("Decoration", "PreviousButtonsOnLeft")])
                    else:
                        _revert_kwin_deco_key("ButtonsOnLeft")
                    if has_prev_right:
                        config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnRight", fusion_cfg[("Decoration", "PreviousButtonsOnRight")])
                    else:
                        _revert_kwin_deco_key("ButtonsOnRight")
                else:
                    config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnLeft", "M")
                    config_write("kwinrc", [KWIN_DECO_GROUP], "ButtonsOnRight", "IAX")
            if has_prev:
                config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnLeft", delete=True)
                config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsOnRight", delete=True)
                config_write("plasmafusionrc", ["Decoration"], "PreviousButtonsSaved", delete=True)
            if write_style is not None:
                config_write("plasmafusionrc", ["Decoration"], "ButtonStyle", write_style)

    prev_btn_style = (read_kconfig_file("plasmafusionrc").get(("Decoration", "ButtonStyle")) or "").strip()
    prev_was_left = prev_btn_style == "LeftCircles"
    preserve_left_backup = theme_applied and pre_theme_left_layout
    target_btn_style = BUTTON_STYLES[valid["buttonStyle"]] if "buttonStyle" in valid else None
    button_style_written = False
    if valid.get("fusionDecoration") is True:
        cur_lnf = (read_kconfig_file("kdeglobals").get(("KDE", "LookAndFeelPackage")) or "").strip()
        is_light = cur_lnf == LIGHT_LNF
        bstyle = valid.get("buttonStyle")
        if bstyle is None:
            bstyle = BUTTON_STYLES.index(prev_btn_style) if prev_btn_style in BUTTON_STYLES else 0
        left = bstyle == 1
        if _cpp_decoration_installed():
            config_write("kwinrc", [KWIN_DECO_GROUP], "library", DECORATION_ID)
            config_write("kwinrc", [KWIN_DECO_GROUP], "theme", "")
            config_write("kwinrc", [KWIN_DECO_GROUP], "NoPlugin", "false", val_type="bool")
            _sync_decoration_button_layout(
                left,
                prev_was_left,
                True,
                preserve_left_backup=preserve_left_backup,
                write_style=target_btn_style,
            )
            button_style_written = target_btn_style is not None
            kwin_reconfig = True
        else:
            theme = f"PlasmaFusion{'Light' if is_light else 'Dark'}{'-Left' if left else ''}"
            if _aurorae_theme_installed(theme):
                config_write("kwinrc", [KWIN_DECO_GROUP], "library", "org.kde.kwin.aurorae.v2")
                config_write("kwinrc", [KWIN_DECO_GROUP], "theme", f"__aurorae__svg__{theme}")
                config_write("kwinrc", [KWIN_DECO_GROUP], "NoPlugin", "false", val_type="bool")
                _sync_decoration_button_layout(
                    left,
                    prev_was_left,
                    False,
                    preserve_left_backup=preserve_left_backup,
                    write_style=target_btn_style,
                )
                button_style_written = target_btn_style is not None
                kwin_reconfig = True
            else:
                skipped_count += 1
                notes.append("Plasma Fusion window decoration is not installed on this computer")
    elif valid.get("fusionDecoration") is False:
        deco = settings.get("decoration")
        if isinstance(deco, dict):
            lib = deco.get("library", "")
            theme = deco.get("theme", "")
            if isinstance(lib, str) and lib and lib != DECORATION_ID and all(isinstance(v, str) for v in deco.values()):
                if not _external_decoration_installed(lib, theme):
                    skipped_count += 1
                    notes.append(f"window decoration {theme or lib} is not installed on this computer")
                else:
                    for dk in ("library", "theme", "ButtonsOnLeft", "ButtonsOnRight"):
                        if dk in deco:
                            config_write("kwinrc", [KWIN_DECO_GROUP], dk, deco[dk])
                        else:
                            config_write("kwinrc", [KWIN_DECO_GROUP], dk, delete=True)
                    config_write("kwinrc", [KWIN_DECO_GROUP], "NoPlugin", "false", val_type="bool")
                    kwin_reconfig = True
            else:
                skipped_count += 1
                notes.append("fusionDecoration=false had no valid external decoration specification and was skipped")
        else:
            skipped_count += 1
            notes.append("fusionDecoration=false had no decoration object and was skipped")
    elif "buttonStyle" in valid:
        cur_lib = (read_kconfig_file("kwinrc").get((KWIN_DECO_GROUP, "library")) or "").strip()
        if cur_lib == DECORATION_ID:
            _sync_decoration_button_layout(
                valid["buttonStyle"] == 1,
                prev_was_left,
                True,
                preserve_left_backup=preserve_left_backup,
                write_style=target_btn_style,
            )
            button_style_written = True
            kwin_reconfig = True
    if target_btn_style is not None and not button_style_written:
        config_write("plasmafusionrc", ["Decoration"], "ButtonStyle", target_btn_style)
        kwin_reconfig = True
    if "snapTrigger" in valid:
        config_write("plasmafusionrc", ["Decoration"], "SnapLayoutsOnHover", "true" if valid["snapTrigger"] == 1 else "false", val_type="bool")
        kwin_reconfig = True
    if "keepAboveBorder" in valid:
        config_write("plasmafusionrc", ["Decoration"], "KeepAboveBorder", "true" if valid["keepAboveBorder"] else "false", val_type="bool")
        kwin_reconfig = True
    if "shadowCsd" in valid:
        if valid["shadowCsd"]:
            if valid.get("fusionDecoration") is False or not _shadow_csd_capable(_effective_kwin_deco_is_fusion()):
                skipped_count += 1
                notes.append("shadowCsd requires Plasma 6.8 and the Plasma Fusion window decoration; skipped")
            else:
                try:
                    _shadow_csd_apply(True)
                    kwin_reconfig = True
                except (OSError, ValueError, RuntimeError) as exc:
                    skipped_count += 1
                    notes.append(f"shadowCsd could not be applied ({exc}); skipped")
        else:
            try:
                _shadow_csd_apply(False)
                kwin_reconfig = True
            except (OSError, ValueError, RuntimeError) as exc:
                skipped_count += 1
                notes.append(f"shadowCsd could not be disabled ({exc}); skipped")
    if "activeWindowBorder" in valid:
        config_write("plasmafusionrc", ["Decoration"], "ActiveWindowBorder", "true" if valid["activeWindowBorder"] else "false", val_type="bool")
        kwin_reconfig = True
    if "tilingGap" in valid:
        config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "StackGap", str(valid["tilingGap"]))
        kwin_reconfig = True
    if "tilingMasterFraction" in valid:
        config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "MasterFraction", f"{valid['tilingMasterFraction'] / 100.0:.2f}")
        kwin_reconfig = True
    if "tilingSmartGaps" in valid:
        config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "SmartGaps", "true" if valid["tilingSmartGaps"] else "false", val_type="bool")
        kwin_reconfig = True
    if "tilingLayoutOsd" in valid:
        config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "LayoutSwitchOsd", "true" if valid["tilingLayoutOsd"] else "false", val_type="bool")
        kwin_reconfig = True
    if "tilingDefaultLayout" in valid:
        config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "DefaultWorkspaceLayout", valid["tilingDefaultLayout"])
        kwin_reconfig = True
    if "tilingAutoFloatApps" in valid:
        if valid["tilingAutoFloatApps"]:
            config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "AutoFloatApps", valid["tilingAutoFloatApps"])
        else:
            config_write("kwinrc", [PLACEMENT_SCRIPT_GROUP], "AutoFloatApps", delete=True)
        kwin_reconfig = True
    if "hotCorner" in valid:
        # Preserve other screen edges set for Overview (matches KCM applyHotCorner).
        borders_raw = read_kconfig_file("kwinrc").get(("Effect-overview", "BorderActivate"))
        if borders_raw in (None, ""):
            borders = [7]
        else:
            borders = []
            for tok in borders_raw.split(","):
                tok = tok.strip()
                if not tok:
                    continue
                try:
                    borders.append(int(tok))
                except ValueError:
                    pass
        borders = [b for b in borders if b not in (7, 9)]
        if valid["hotCorner"]:
            borders.insert(0, 7)
        if not borders:
            borders = [9]
        config_write("kwinrc", ["Effect-overview"], "BorderActivate", ",".join(str(b) for b in borders))
        kwin_reconfig = True
        overview_reconfig = True
    fusion_before = read_kconfig_file("plasmafusionrc")
    power_critical = (
        (fusion_before.get(("Power", "Tier")) or "").strip().lower() == "critical"
        and parse_bool(fusion_before.get(("Power", "LighterOnCritical")), True)
    )
    if "glass" in valid:
        config_write("plasmafusionrc", ["Effects"], "Glass", GLASS_NAMES[valid["glass"]])
        if power_critical:
            config_write("plasmafusionrc", ["Power"], "PageGlass", GLASS_NAMES[valid["glass"]])
        else:
            config_write("plasmafusionrc", ["Power"], "PageGlass", delete=True)
            if valid["glass"] == 2:
                config_write("kwinrc", ["Plugins"], "blurEnabled", "false", val_type="bool")
            else:
                config_write("kwinrc", ["Plugins"], "blurEnabled", delete=True)
            if kwin_available():
                method = "unloadEffect" if valid["glass"] == 2 else "loadEffect"
                run_busctl(["call", "org.kde.KWin", "/Effects", "org.kde.kwin.Effects", method, "s", "blur"])
    if "reduceMotion" in valid:
        anim_raw = read_kconfig_file("kdeglobals").get(("KDE", "AnimationDurationFactor"))
        cur_factor = None
        if anim_raw not in (None, ""):
            try:
                cur_factor = float(anim_raw)
            except ValueError:
                cur_factor = None
        if valid["reduceMotion"]:
            if cur_factor is not None and cur_factor > 0.0:
                config_write("plasmafusionrc", ["Motion"], "PreviousAnimationDurationFactor", str(anim_raw).strip())
            elif cur_factor is None:
                config_write("plasmafusionrc", ["Motion"], "PreviousAnimationDurationFactor", delete=True)
            config_write("kdeglobals", ["KDE"], "AnimationDurationFactor", "0")
        else:
            if cur_factor is not None and cur_factor > 0.0:
                # Preserve custom nonzero animation speed when already not reduced.
                config_write("plasmafusionrc", ["Motion"], "PreviousAnimationDurationFactor", delete=True)
            else:
                prev_raw = read_kconfig_file("plasmafusionrc").get(("Motion", "PreviousAnimationDurationFactor"))
                prev_factor = None
                if prev_raw not in (None, ""):
                    try:
                        prev_factor = float(prev_raw)
                    except ValueError:
                        prev_factor = None
                if prev_factor is not None and prev_factor > 0.0:
                    config_write("kdeglobals", ["KDE"], "AnimationDurationFactor", str(prev_raw).strip())
                else:
                    config_write("kdeglobals", ["KDE"], "AnimationDurationFactor", delete=True)
                config_write("plasmafusionrc", ["Motion"], "PreviousAnimationDurationFactor", delete=True)
    if "dndBehavior" in valid:
        if valid["dndBehavior"] == 1:
            config_write("kdeglobals", ["KDE"], "DndBehavior", "MoveIfSameDevice")
        else:
            config_write("kdeglobals", ["KDE"], "DndBehavior", delete=True)
    if "everyScreen" in valid:
        if not online and not valid["everyScreen"] and _appletsrc_has_extra_topbars():
            skipped_count += 1
            notes.append("everyScreen=false requires a running Plasma desktop to remove existing extra top bars; skipped offline")
        else:
            config_write("plasmafusionrc", ["TopBar"], "EveryScreen", "true" if valid["everyScreen"] else "false", val_type="bool")
    if "everyDock" in valid:
        if not online and not valid["everyDock"] and _appletsrc_has_extra_docks():
            skipped_count += 1
            notes.append(
                "everyDock=false requires a running Plasma desktop to remove generated extra docks "
                "and restore dock screen filtering; skipped offline"
            )
        else:
            config_write("plasmafusionrc", ["Dock"], "EveryScreen", "true" if valid["everyDock"] else "false", val_type="bool")
    if "solidTopBar" in valid:
        config_write("plasmafusionrc", ["TopBar"], "SolidNextToWindows", "true" if valid["solidTopBar"] else "false", val_type="bool")
    if "topBarAutoHide" in valid:
        config_write("plasmafusionrc", ["TopBar"], "AutoHide", "true" if valid["topBarAutoHide"] else "false", val_type="bool")
    if "lighterOnCritical" in valid:
        config_write("plasmafusionrc", ["Power"], "LighterOnCritical", "true" if valid["lighterOnCritical"] else "false", val_type="bool")
    if "iconsMode" in valid:
        config_write("plasmafusionrc", ["Icons"], "AppIcons", "designs" if valid["iconsMode"] == 0 else "familiar")
    if "lockNotifications" in valid:
        config_write("kscreenlockerrc", ["Greeter", "LnF", "General"], "showNotifications", "true" if valid["lockNotifications"] else "false", val_type="bool")
    if "lockNotificationSummaries" in valid:
        val_str = "true" if valid["lockNotificationSummaries"] else "false"
        config_write("kscreenlockerrc", ["Greeter", "LnF", "General"], "showNotificationSummaries", val_str, val_type="bool")
    if "fileContentIndexing" in valid:
        config_write("baloofilerc", ["General"], "only basic indexing", "false" if valid["fileContentIndexing"] else "true", val_type="bool")
        if dbus_has_owner("org.kde.baloo"):
            run_busctl(["call", "org.kde.baloo", "/", "org.kde.baloo.main", "updateConfig"])
    if "tabletMode" in valid:
        if valid["tabletMode"] == 0:
            config_write("kwinrc", ["Input"], "TabletMode", delete=True)
        else:
            config_write("kwinrc", ["Input"], "TabletMode", "on" if valid["tabletMode"] == 1 else "off")
    tablet_script_changed = False
    if "tabletApps" in valid:
        config_write("kwinrc", [TABLET_SCRIPT_GROUP], "WindowMode", "windowed" if valid["tabletApps"] == 1 else "fullscreen")
        tablet_script_changed = True
    if "tabletDock" in valid:
        config_write("kwinrc", [TABLET_SCRIPT_GROUP], "DockHiding", "none" if valid["tabletDock"] == 1 else "dodgewindows")
        tablet_script_changed = True
    if "edgeLeft" in valid:
        config_write("kwinrc", [TABLET_SCRIPT_GROUP], "EdgeLeft", "true" if valid["edgeLeft"] else "false", val_type="bool")
        tablet_script_changed = True
    if "edgeRight" in valid:
        config_write("kwinrc", [TABLET_SCRIPT_GROUP], "EdgeRight", "true" if valid["edgeRight"] else "false", val_type="bool")
        tablet_script_changed = True
    if tablet_script_changed and kga_available():
        run_busctl([
            "call", "org.kde.kglobalaccel", "/component/kwin",
            "org.kde.kglobalaccel.Component", "invokeShortcut", "s", TABLET_SHORTCUT,
        ])
    for prop_name, kwin_key, _fallback in GESTURE_KEYS:
        if prop_name in valid:
            config_write("kwinrc", [SNAP_SCRIPT_GROUP], kwin_key, GESTURE_ACTIONS[valid[prop_name]])
            kwin_reconfig = True
    if "desktopsInOneRow" in valid:
        rows_now = parse_int(read_kconfig_file("kwinrc").get(("Desktops", "Rows")), 2)
        if valid["desktopsInOneRow"]:
            if rows_now != 1:
                config_write("plasmafusionrc", ["Gestures"], "PreviousRows", str(rows_now))
            rows = 1
        elif rows_now >= 2:
            # Already multi-row (e.g. 3+ rows): preserve existing grid instead of resetting to 2.
            rows = rows_now
            config_write("plasmafusionrc", ["Gestures"], "PreviousRows", delete=True)
        else:
            prev_rows = parse_int(read_kconfig_file("plasmafusionrc").get(("Gestures", "PreviousRows")), 2)
            rows = max(2, prev_rows)
            config_write("plasmafusionrc", ["Gestures"], "PreviousRows", delete=True)
        config_write("kwinrc", ["Desktops"], "Rows", str(rows))
        if kwin_available():
            run_busctl(["set-property", "org.kde.KWin", "/VirtualDesktopManager", "org.kde.KWin.VirtualDesktopManager", "rows", "u", str(rows)])
    if "tilingShortcutPreset" in valid:
        preset_name = TILING_PRESET_NAMES[valid["tilingShortcutPreset"]]
        plan = apply_tiling_preset(preset_name, dry_run=False, force=False, require_online=False)
        for conf in plan["conflicts"]:
            notes.append(f"tiling shortcut conflict: {conf['action']} ({conf['key']} held by {conf['text']})")
        for err in plan.get("errors", []):
            notes.append(f"tiling shortcut error: {err}")

    # Apply shell-backed widget keys (dock, launcher, desktop icons, quick settings, top bar widgets).
    shell_skipped, shell_notes = _apply_shell_settings_from_profile(valid, online=online, power_critical=power_critical)
    skipped_count += shell_skipped
    notes.extend(shell_notes)

    if kwin_reconfig and kwin_available():
        run_busctl(["call", "org.kde.KWin", "/KWin", "org.kde.KWin", "reconfigure"])
        if overview_reconfig:
            run_busctl(["call", "org.kde.KWin", "/Effects", "org.kde.kwin.Effects", "reconfigureEffect", "s", "overview"])
    return max(0, len(valid) - skipped_count), not_taken, notes


_GLOBAL_MENU_SCRIPT = r"""
var want = %s;
var changed = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var names = ps[i].widgets("org.plasmafusion.appname");
    if (names.length === 0) continue;
    var menus = ps[i].widgets("org.kde.plasma.appmenu");
    if (want && menus.length === 0) {
        var g = names[0].geometry;
        var menu = g ? ps[i].addWidget("org.kde.plasma.appmenu", Math.max(0, g.x + g.width + 2), 1, -1, -1)
                     : ps[i].addWidget("org.kde.plasma.appmenu");
        if (menu) ++changed;
    } else if (!want) {
        for (var j = 0; j < menus.length; ++j) {
            menus[j].remove();
            ++changed;
        }
    }
}
print(changed);
"""

_PLACE_MENU_SCRIPT = r"""
var placed = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var names = ps[i].widgets("org.plasmafusion.appname");
    var menus = ps[i].widgets("org.kde.plasma.appmenu");
    if (names.length === 0 || menus.length === 0) continue;
    var at = names[0].index + 1;
    if (menus[0].index !== at) menus[0].index = at;
    ++placed;
}
print(placed);
"""

_METERS_SCRIPT = r"""
var want = %s;
var result = { added: [], present: 0, failed: 0 };
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var meters = ps[i].widgets("org.plasmafusion.meters");
    if (!want) {
        for (var j = 0; j < meters.length; ++j) meters[j].remove();
        continue;
    }
    if (ps[i].widgets("org.plasmafusion.appname").length === 0) continue;
    if (meters.length > 0) {
        ++result.present;
        continue;
    }
    var qs = ps[i].widgets("org.plasmafusion.quicksettings");
    if (qs.length === 0) continue;
    var g = qs[0].geometry;
    var added = g ? ps[i].addWidget("org.plasmafusion.meters", Math.max(0, g.x - 2), 1, -1, -1)
                  : ps[i].addWidget("org.plasmafusion.meters");
    if (added && !(added instanceof Error)) {
        result.added.push(added.id);
    } else {
        ++result.failed;
    }
}
print(JSON.stringify(result));
"""

_PLACE_METERS_SCRIPT = r"""
var ids = %s;
var placed = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var qs = ps[i].widgets("org.plasmafusion.quicksettings");
    var meters = ps[i].widgets("org.plasmafusion.meters");
    for (var j = 0; j < meters.length && qs.length > 0; ++j) {
        if (ids.indexOf(meters[j].id) === -1) continue;
        var at = meters[j].index < qs[0].index ? qs[0].index - 1 : qs[0].index;
        if (meters[j].index !== at) meters[j].index = at;
        ++placed;
    }
}
print(placed);
"""

_PANELS_OPACITY_SCRIPT = r"""
var topOpacity = %s, dockOpacity = %s, glass = %s, glassTypes = %s;
var result = { panels: 0, widgets: 0 };
function glassFor(c) {
    if (glass === null) return;
    var ws = c.widgets();
    for (var j = 0; j < ws.length; ++j) {
        if (glassTypes.indexOf(String(ws[j].type)) < 0) continue;
        ws[j].currentConfigGroup = ["General"];
        ws[j].writeConfig("glass", glass);
        ++result.widgets;
    }
}
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var p = ps[i];
    var top = p.widgets("org.plasmafusion.appname").length > 0
        || p.widgets("org.plasmafusion.clockpill").length > 0
        || p.widgets("org.plasmafusion.quicksettings").length > 0;
    var dock = p.widgets("org.plasmafusion.dock").length > 0;
    var want = top ? topOpacity : (dock ? dockOpacity : "");
    if (want !== "" && p.screen >= 0 && p.screen < screenCount && String(p.opacity) !== want) {
        p.opacity = want;
        ++result.panels;
    }
    glassFor(p);
}
var ds = desktops();
for (var i = 0; i < ds.length; ++i) glassFor(ds[i]);
print(JSON.stringify(result));
"""

_TOPBAR_HIDING_SCRIPT = r"""
var HIDING = %s, count = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var p = ps[i];
    if (p.widgets("org.plasmafusion.appname").length === 0
        && p.widgets("org.plasmafusion.clockpill").length === 0
        && p.widgets("org.plasmafusion.quicksettings").length === 0) {
        continue;
    }
    if (!(p.screen >= 0 && p.screen < screenCount)) continue;
    p.currentConfigGroup = ["PlasmaFusion"];
    var tablet = p.readConfig("tabletApplied", false) === true || p.readConfig("tabletApplied", "") === "true";
    if (tablet) p.writeConfig("laptopHiding", HIDING);
    p.currentConfigGroup = [];
    if (!tablet && String(p.hiding) !== HIDING) p.hiding = HIDING;
    ++count;
}
print(count);
"""

_DOCK_SIZE_SCRIPT = r"""
var SIZE = %d, PLATES = [60, 72, 78], count = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var p = ps[i];
    var docks = p.widgets("org.plasmafusion.dock");
    if (docks.length === 0) continue;
    var before = 1;
    for (var j = 0; j < docks.length; ++j) {
        docks[j].currentConfigGroup = ["General"];
        before = Number(docks[j].readConfig("dockSize", 1));
        docks[j].writeConfig("dockSize", SIZE);
        docks[j].currentConfigGroup = [];
        ++count;
    }
    var plate = PLATES[before] || 72;
    p.currentConfigGroup = ["PlasmaFusion"];
    var tablet = p.readConfig("tabletApplied", false) === true || p.readConfig("tabletApplied", "") === "true";
    if (tablet) {
        var saved = Number(p.readConfig("laptopHeight", plate));
        p.writeConfig("laptopHeight", PLATES[SIZE] + (saved === plate + 16 ? 16 : 0));
    }
    p.currentConfigGroup = [];
    if (!tablet && p.screen >= 0 && p.screen < screenCount) {
        p.height = PLATES[SIZE] + (p.height === plate + 16 ? 16 : 0);
    }
}
print(count);
"""

_REMOVE_EXTRA_TOPBARS_SCRIPT = r"""
var tops = [], main = null, removed = 0;
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var p = ps[i];
    if (p.widgets("org.plasmafusion.appname").length === 0
        && p.widgets("org.plasmafusion.clockpill").length === 0) {
        continue;
    }
    tops.push(p);
    if (p.widgets("org.plasmafusion.quicksettings").length > 0 && p.screen >= 0
            && (main === null || p.screen < main.screen)) {
        main = p;
    }
}
if (main === null) {
    for (var i = 0; i < tops.length; ++i) {
        if (main === null || tops[i].screen < main.screen) main = tops[i];
    }
}
var mainQs = main !== null ? main.widgets("org.plasmafusion.quicksettings") : [];
for (var i = tops.length - 1; main !== null && i >= 0; --i) {
    if (tops[i].id !== main.id && tops[i].screen !== main.screen) {
        var qs = tops[i].widgets("org.plasmafusion.quicksettings");
        for (var j = 0; j < qs.length; ++j) {
            var key = String(qs[j].globalShortcut || "");
            if (key !== "" && mainQs.length > 0 && String(mainQs[0].globalShortcut || "") === "") {
                qs[j].globalShortcut = "";
                mainQs[0].globalShortcut = key;
            }
        }
        tops[i].remove();
        ++removed;
    }
}
print(removed);
"""

_REMOVE_EXTRA_DOCKS_SCRIPT = r"""
function mark(w, key) {
    w.currentConfigGroup = ["PlasmaFusion"];
    var value = String(w.readConfig(key, ""));
    w.currentConfigGroup = [];
    return value;
}
function isCopy(p, docks) {
    var copy = mark(p, "everyScreenCopy") === "true";
    for (var j = 0; j < docks.length; ++j) copy = copy || mark(docks[j], "everyScreenCopy") === "true";
    return copy;
}
function shown(p) { return p.screen >= 0 && p.screen < screenCount; }
var removed = 0, keep = null, original = false, away = [];
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var docks = ps[i].widgets("org.plasmafusion.dock");
    if (docks.length === 0) continue;
    if (!isCopy(ps[i], docks)) {
        original = original || shown(ps[i]);
        if (!shown(ps[i])) away.push(ps[i].id);
    } else if (shown(ps[i]) && (keep === null || ps[i].screen < keep.screen)) {
        keep = ps[i];
    }
}
if (original) keep = null;
for (var i = ps.length - 1; i >= 0; --i) {
    var docks = ps[i].widgets("org.plasmafusion.dock");
    var copy = isCopy(ps[i], docks);
    if (keep !== null && ps[i].id === keep.id) {
        ps[i].currentConfigGroup = ["PlasmaFusion"];
        ps[i].writeConfig("everyScreenCopy", "");
        ps[i].writeConfig("standInFor", away.join(","));
        ps[i].currentConfigGroup = [];
        for (var j = 0; j < docks.length; ++j) {
            docks[j].currentConfigGroup = ["PlasmaFusion"];
            docks[j].writeConfig("everyScreenCopy", "");
            docks[j].currentConfigGroup = ["General"];
            docks[j].writeConfig("showOnlyCurrentScreen", false);
            docks[j].currentConfigGroup = [];
        }
        continue;
    }
    if (copy) {
        ps[i].remove();
        ++removed;
        continue;
    }
    for (var j = 0; j < docks.length; ++j) {
        var before = mark(docks[j], "onlyCurrentScreenBefore");
        if (before !== "") {
            docks[j].currentConfigGroup = ["PlasmaFusion"];
            docks[j].writeConfig("onlyCurrentScreenBefore", "");
            docks[j].currentConfigGroup = ["General"];
            docks[j].writeConfig("showOnlyCurrentScreen", before === "true");
            docks[j].currentConfigGroup = [];
        }
    }
}
print(removed);
"""


def _reapply_power_tier(restart=False):
    tier = (read_kconfig_file("plasmafusionrc").get(("Power", "Tier")) or "").strip()
    if not tier or tier.lower() == "full":
        return
    if shutil.which("systemctl"):
        verb = "try-restart" if restart else "try-reload-or-restart"
        subprocess.run(
            ["systemctl", "--user", verb, "plasma-fusion-powerfx.service"],
            capture_output=True,
            timeout=10,
            check=False,
        )


def _apply_shell_settings_from_profile(valid, online=False, power_critical=False):
    notes = []
    skipped = 0
    dock_keys = {}
    if "magnify" in valid:
        mag_str = "true" if valid["magnify"] else "false"
        if power_critical:
            config_write("plasmafusionrc", ["Power"], "UserDockMagnify", mag_str, val_type="bool")
            config_write("plasmafusionrc", ["Power"], "PageDockMagnify", mag_str, val_type="bool")
        else:
            config_write("plasmafusionrc", ["Power"], "PageDockMagnify", delete=True)
            dock_keys["magnify"] = valid["magnify"]
    for k in ("magnifiedSize", "groupWindows", "homeIndicator"):
        if k in valid:
            dock_keys[k] = valid[k]
    has_dock_size = "dockSize" in valid
    if has_dock_size and not online:
        dock_keys["dockSize"] = valid["dockSize"]
    launcher_map = (
        ("launcherRecentFiles", "showRecommended"),
        ("launcherRecentApps", "showRecentApps"),
        ("launcherPlaces", "showPlaces"),
    )
    launcher_keys = {wkey: valid[pkey] for pkey, wkey in launcher_map if pkey in valid}
    qs_updates = {}
    if "keyboardPolicy" in valid:
        qs_updates["keyboardPolicy"] = KEYBOARD_POLICIES[valid["keyboardPolicy"]]
    if "quickSettingsWidth" in valid:
        qs_updates["popupWidth"] = valid["quickSettingsWidth"]
    has_desktop = "desktopIcons" in valid or "iconSize" in valid
    has_dock_pos = "dockPosition" in valid
    has_global_menu = "globalMenu" in valid
    has_system_meters = "systemMeters" in valid
    has_panels = "solidTopBar" in valid or "glass" in valid
    has_topbar_hiding = "topBarAutoHide" in valid
    has_livechips = "alwaysShowIsland" in valid
    has_every_screen = "everyScreen" in valid
    has_every_dock = "everyDock" in valid
    if not (
        dock_keys or has_dock_size or launcher_keys or qs_updates or has_desktop
        or has_dock_pos or has_global_menu or has_system_meters or has_panels
        or has_topbar_hiding or has_livechips or has_every_screen or has_every_dock
    ):
        return 0, notes

    if online:
        reconciled_added = False
        if has_every_screen and not valid["everyScreen"]:
            ok_rm, out_rm = plasmashell_eval(_REMOVE_EXTRA_TOPBARS_SCRIPT)
            if not ok_rm:
                skipped += 1
                notes.append(f"extra top bars could not be removed: {out_rm}")
        if has_every_dock and not valid["everyDock"]:
            ok_rm, out_rm = plasmashell_eval(_REMOVE_EXTRA_DOCKS_SCRIPT)
            if not ok_rm:
                config_write("plasmafusionrc", ["Dock"], "EveryScreen", "true", val_type="bool")
                skipped += 1
                notes.append(f"extra docks could not be removed: {out_rm}")
        want_add_bars = has_every_screen and bool(valid["everyScreen"])
        want_add_docks = has_every_dock and bool(valid["everyDock"])
        if want_add_bars or want_add_docks:
            ensure_path = find_layout_script("ensure-topbars.js")
            if ensure_path:
                try:
                    with open(ensure_path, "rb") as f:
                        ensure_script = f.read(MAX_FILE_SIZE).decode("utf-8")
                except OSError as exc:
                    notes.append(f"ensure-topbars.js could not be read: {exc}")
                else:
                    ok_en, out_en = plasmashell_eval(ensure_script)
                    if not ok_en:
                        notes.append(f"multi-screen panels could not be added: {out_en}")
                    else:
                        reconciled_added = True
                        if want_add_docks:
                            sk_idx = out_en.find("docks: skipped")
                            if sk_idx >= 0:
                                notes.append(f"extra docks could not be added yet: {out_en[sk_idx + 15:].strip()}")
                            nm = re.search(r"not made (\d+)", out_en)
                            if nm:
                                notes.append(f"docks could not be created for {nm.group(1)} screen(s)")
        if has_panels or reconciled_added:
            fusion_cfg = read_kconfig_file("plasmafusionrc")
            if "glass" in valid:
                eff_glass = valid["glass"]
            else:
                graw = (fusion_cfg.get(("Effects", "Glass")) or "Full").strip().lower()
                eff_glass = next((i for i, n in enumerate(GLASS_NAMES) if n.lower() == graw), 0)
            if "solidTopBar" in valid:
                eff_solid = bool(valid["solidTopBar"])
            else:
                eff_solid = parse_bool(fusion_cfg.get(("TopBar", "SolidNextToWindows")), True)
            top_op = "opaque" if eff_glass == 1 else ("adaptive" if eff_solid else "translucent")
            dock_op = "opaque" if eff_glass == 1 else "translucent"
            widget_glass = ("full", "reduced", "solid")[eff_glass] if (("glass" in valid or reconciled_added) and not power_critical) else None
            ok_pan, out_pan = plasmashell_eval(
                _PANELS_OPACITY_SCRIPT % (
                    js_json_literal(top_op),
                    js_json_literal(dock_op),
                    "null" if widget_glass is None else js_json_literal(widget_glass),
                    js_json_literal(list(GLASS_WIDGETS)),
                )
            )
            if not ok_pan:
                notes.append(f"panel opacity/glass could not be applied to running panels: {out_pan}")
            if reconciled_added:
                _reapply_power_tier()
        if has_topbar_hiding:
            hiding = "autohide" if valid["topBarAutoHide"] else "none"
            ok_hd, out_hd = plasmashell_eval(_TOPBAR_HIDING_SCRIPT % js_json_literal(hiding))
            if not ok_hd:
                notes.append(f"topBarAutoHide could not be applied to running panels: {out_hd}")
        if has_livechips:
            val_js = "true" if valid["alwaysShowIsland"] else "false"
            script = (
                f"var val = {val_js};\n"
                r"""
var ps = panels();
var updated = 0;
for (var i = 0; i < ps.length; ++i) {
    var ws = ps[i].widgets("org.plasmafusion.livechips");
    for (var j = 0; j < ws.length; ++j) {
        ws[j].currentConfigGroup = ["General"];
        ws[j].writeConfig("alwaysShowIsland", val);
        updated += 1;
    }
}
print(updated);
"""
            )
            ok_lc, out_lc = plasmashell_eval(script)
            if not ok_lc:
                skipped += 1
                notes.append(f"alwaysShowIsland could not be applied to running panels: {out_lc}")
            elif parse_int(out_lc, 0) < 1:
                skipped += 1
                notes.append("alwaysShowIsland skipped: no Live Chips widget on running panels")
        if has_global_menu:
            want_menu = bool(valid["globalMenu"])
            ok, out = plasmashell_eval(_GLOBAL_MENU_SCRIPT % ("true" if want_menu else "false"))
            if not ok:
                skipped += 1
                notes.append(f"globalMenu could not be applied: {out}")
            elif want_menu:
                time.sleep(0.3)
                ok_p, out_p = plasmashell_eval(_PLACE_MENU_SCRIPT)
                if not ok_p or parse_int(out_p, 0) < 1:
                    notes.append("globalMenu could not be placed after the application name")
        if has_system_meters:
            want_meters = bool(valid["systemMeters"])
            ok, out = plasmashell_eval(_METERS_SCRIPT % ("true" if want_meters else "false"))
            if not ok:
                skipped += 1
                notes.append(f"systemMeters could not be applied: {out}")
            elif want_meters:
                try:
                    res = json.loads(out)
                except ValueError:
                    res = {}
                added = [int(x) for x in res.get("added", []) if isinstance(x, int)]
                present = parse_int(res.get("present"), 0)
                failed = parse_int(res.get("failed"), 0)
                if failed > 0:
                    skipped += 1
                    notes.append("systemMeters could not be added to the top bar")
                elif not added and present == 0:
                    skipped += 1
                    notes.append("systemMeters skipped: top bar has no Quick Settings widget")
                elif added:
                    _reapply_power_tier()
                    placed_ok = False
                    for _attempt in range(10):
                        time.sleep(0.3)
                        ok_p, out_p = plasmashell_eval(_PLACE_METERS_SCRIPT % js_json_literal(added))
                        if ok_p and parse_int(out_p, 0) >= len(added):
                            placed_ok = True
                            break
                    if not placed_ok:
                        notes.append("systemMeters could not be placed before Quick Settings")
        if has_dock_size:
            ok_ds, out_ds = plasmashell_eval(_DOCK_SIZE_SCRIPT % int(valid["dockSize"]))
            if not ok_ds:
                notes.append(f"dockSize could not be applied to running docks: {out_ds}")
        if dock_keys:
            script = (
                f"var U = {js_json_literal(dock_keys)};\n"
                r"""
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var ds = ps[i].widgets("org.plasmafusion.dock");
    for (var j = 0; j < ds.length; ++j) {
        ds[j].currentConfigGroup = ["General"];
        for (var k in U) {
            if (Object.prototype.hasOwnProperty.call(U, k)) ds[j].writeConfig(k, U[k]);
        }
    }
}
print(1);
"""
            )
            plasmashell_eval(script)
        if has_dock_pos:
            where = "left" if valid["dockPosition"] == 1 else ("right" if valid["dockPosition"] == 2 else "bottom")
            script = (
                f"var WHERE = {js_json_literal(where)};\n"
                r"""
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    if (ps[i].widgets("org.plasmafusion.dock").length === 0) continue;
    ps[i].currentConfigGroup = ["PlasmaFusion"];
    var ta = ps[i].readConfig("tabletApplied", false) === true || ps[i].readConfig("tabletApplied", "") === "true";
    if (ta) ps[i].writeConfig("laptopLocation", WHERE);
    ps[i].currentConfigGroup = [];
    if (!ta && String(ps[i].location) !== WHERE) ps[i].location = WHERE;
}
print(1);
"""
            )
            plasmashell_eval(script)
        if launcher_keys:
            script = (
                f"var U = {js_json_literal(launcher_keys)};\n"
                r"""
var ps = panels();
for (var i = 0; i < ps.length; ++i) {
    var ls = ps[i].widgets("org.plasmafusion.launcher");
    for (var j = 0; j < ls.length; ++j) {
        ls[j].currentConfigGroup = ["General"];
        for (var k in U) {
            if (Object.prototype.hasOwnProperty.call(U, k)) ls[j].writeConfig(k, U[k]);
        }
    }
}
print(1);
"""
            )
            plasmashell_eval(script)
        if has_desktop:
            icons_js = "null" if "desktopIcons" not in valid else ("true" if valid["desktopIcons"] else "false")
            size_js = "null" if "iconSize" not in valid else str(valid["iconSize"])
            script = (
                f"var icons = {icons_js}, size = {size_js}, hideAll = {js_json_literal(HIDE_ALL_PATTERN)};\n"
                r"""
var ds = desktops();
for (var i = 0; i < ds.length; ++i) {
    if (ds[i].type !== "org.kde.plasma.folder" && ds[i].type !== "org.plasmafusion.desktop") continue;
    ds[i].currentConfigGroup = ["General"];
    if (icons === false) {
        ds[i].writeConfig("filterPattern", hideAll);
        ds[i].writeConfig("filterMode", 1);
    } else if (icons === true && Number(ds[i].readConfig("filterMode", 0)) === 1 && String(ds[i].readConfig("filterPattern", "*")) === hideAll) {
        ds[i].writeConfig("filterMode", 0);
        ds[i].writeConfig("filterPattern", "*");
    }
    if (size !== null) ds[i].writeConfig("iconSize", size);
}
print(1);
"""
            )
            plasmashell_eval(script)
        if qs_updates:
            plasmashell_eval(_build_qs_apply_script(qs_updates))
        return skipped, notes

    if has_global_menu:
        skipped += 1
        notes.append("globalMenu requires a running Plasma desktop and was skipped offline")
    if has_system_meters:
        skipped += 1
        notes.append("systemMeters requires a running Plasma desktop and was skipped offline")

    # Offline: update plasma-org.kde.plasma.desktop-appletsrc and plasmashellrc directly if widgets exist.
    cfg = read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
    if not cfg:
        return skipped, notes
    ps_cfg = read_kconfig_file("plasmashellrc") if (has_dock_size or has_topbar_hiding or has_panels) else {}
    eff_reduced = False
    solid_top = True
    if has_panels:
        fusion = read_kconfig_file("plasmafusionrc")
        glass_name = (fusion.get(("Effects", "Glass")) or "Full").strip().lower()
        eff_reduced = (glass_name == "reduced")
        solid_top = parse_bool(fusion.get(("TopBar", "SolidNextToWindows")), True)
    resized_dock_panels = set()
    updated_topbar_panels = set()
    updated_opacity_panels = set()
    matched_livechips = 0
    for (group, key), val in list(cfg.items()):
        if key != "plugin":
            continue
        cm = re.fullmatch(r"Containments\]\[(\d+)", group)
        if cm and has_desktop and val in ("org.kde.plasma.folder", "org.plasmafusion.desktop"):
            cid = cm.group(1)
            groups = ["Containments", cid, "General"]
            if "desktopIcons" in valid:
                if not valid["desktopIcons"]:
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "filterPattern", HIDE_ALL_PATTERN)
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "filterMode", "1")
                else:
                    cur_fm = parse_int(cfg.get((f"Containments][{cid}][General", "filterMode")), 0)
                    cur_fp = cfg.get((f"Containments][{cid}][General", "filterPattern"), "*")
                    if cur_fm == 1 and cur_fp == HIDE_ALL_PATTERN:
                        config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "filterMode", "0")
                        config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "filterPattern", "*")
            if "iconSize" in valid:
                config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, "iconSize", str(valid["iconSize"]))
            continue
        am = re.fullmatch(r"Containments\]\[(\d+)\]\[Applets\]\[(\d+)", group)
        if not am:
            continue
        cid, aid = am.group(1), am.group(2)
        groups = ["Containments", cid, "Applets", aid, "Configuration", "General"]
        if val == "org.plasmafusion.dock":
            old_ds = parse_int(cfg.get((f"Containments][{cid}][Applets][{aid}][Configuration][General", "dockSize")), 1)
            for dk, dv in dock_keys.items():
                val_str = ("true" if dv else "false") if isinstance(dv, bool) else str(dv)
                config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, dk, val_str, val_type="bool" if isinstance(dv, bool) else None)
            pf_grp = f"Containments][{cid}][PlasmaFusion"
            ta = parse_bool(cfg.get((pf_grp, "tabletApplied")), False)
            if has_dock_size and cid not in resized_dock_panels:
                resized_dock_panels.add(cid)
                plates = (60, 72, 78)
                old_plate = plates[old_ds] if 0 <= old_ds <= 2 else 72
                if ta:
                    saved_h = parse_int(cfg.get((pf_grp, "laptopHeight")), old_plate)
                    new_h = plates[valid["dockSize"]] + (16 if saved_h == old_plate + 16 else 0)
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", ["Containments", cid, "PlasmaFusion"], "laptopHeight", str(new_h))
                else:
                    pv_prefix = f"PlasmaViews][Panel {cid}]["
                    defaults_grp = f"{pv_prefix}Defaults"
                    updated_defaults = False
                    had_headroom = False
                    for (pg, pk), pv in ps_cfg.items():
                        if pk != "thickness" or not pg.startswith(pv_prefix):
                            continue
                        cur_h = parse_int(pv, old_plate)
                        extra = 16 if cur_h == old_plate + 16 else 0
                        if extra:
                            had_headroom = True
                        config_write("plasmashellrc", pg.split("]["), "thickness", str(plates[valid["dockSize"]] + extra))
                        if pg == defaults_grp:
                            updated_defaults = True
                    if not updated_defaults:
                        new_h = plates[valid["dockSize"]] + (16 if had_headroom else 0)
                        config_write("plasmashellrc", ["PlasmaViews", f"Panel {cid}", "Defaults"], "thickness", str(new_h))
            if has_dock_pos:
                if ta:
                    where = "left" if valid["dockPosition"] == 1 else ("right" if valid["dockPosition"] == 2 else "bottom")
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", ["Containments", cid, "PlasmaFusion"], "laptopLocation", where)
                else:
                    loc_num = 5 if valid["dockPosition"] == 1 else (6 if valid["dockPosition"] == 2 else 4)
                    ff_num = 3 if loc_num in (5, 6) else 2
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", ["Containments", cid], "location", str(loc_num))
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", ["Containments", cid], "formfactor", str(ff_num))
            if "glass" in valid and cid not in updated_opacity_panels:
                updated_opacity_panels.add(cid)
                config_write("plasmashellrc", ["PlasmaViews", f"Panel {cid}"], "panelOpacity", "1" if eff_reduced else "2")
        elif val in ("org.plasmafusion.appname", "org.plasmafusion.clockpill", "org.plasmafusion.quicksettings"):
            pf_grp = f"Containments][{cid}][PlasmaFusion"
            if has_topbar_hiding:
                if parse_bool(cfg.get((pf_grp, "tabletApplied")), False):
                    hiding = "autohide" if valid["topBarAutoHide"] else "none"
                    config_write("plasma-org.kde.plasma.desktop-appletsrc", ["Containments", cid, "PlasmaFusion"], "laptopHiding", hiding)
                elif cid not in updated_topbar_panels:
                    updated_topbar_panels.add(cid)
                    config_write("plasmashellrc", ["PlasmaViews", f"Panel {cid}"], "panelVisibility", "1" if valid["topBarAutoHide"] else "0")
            if has_panels and val == "org.plasmafusion.appname" and cid not in updated_opacity_panels:
                updated_opacity_panels.add(cid)
                op_val = "1" if eff_reduced else ("0" if solid_top else "2")
                config_write("plasmashellrc", ["PlasmaViews", f"Panel {cid}"], "panelOpacity", op_val)
        elif val == "org.plasmafusion.launcher":
            for lk, lv in launcher_keys.items():
                config_write("plasma-org.kde.plasma.desktop-appletsrc", groups, lk, "true" if lv else "false", val_type="bool")
        elif val == "org.plasmafusion.livechips" and has_livechips:
            matched_livechips += 1
            config_write(
                "plasma-org.kde.plasma.desktop-appletsrc",
                groups,
                "alwaysShowIsland",
                "true" if valid["alwaysShowIsland"] else "false",
                val_type="bool",
            )
    if has_livechips and matched_livechips == 0:
        skipped += 1
        notes.append("alwaysShowIsland skipped: no Live Chips widget in panel configuration")
    if qs_updates:
        _write_appletsrc_quicksettings(qs_updates)
    return skipped, notes


# ---------- Profile document validation ----------

def parse_and_validate_profile(raw_bytes):
    if len(raw_bytes) > MAX_FILE_SIZE:
        raise ValueError(f"profile exceeds maximum size of {MAX_FILE_SIZE // (1024 * 1024)} MiB")
    try:
        doc = json.loads(raw_bytes.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as exc:
        raise ValueError(f"not valid UTF-8 JSON: {exc}") from exc
    if not isinstance(doc, dict) or doc.get("format") != PROFILE_FORMAT:
        raise ValueError("not a Plasma Fusion settings file")
    version = doc.get("version")
    if not _is_whole_int(version) or version not in SUPPORTED_VERSIONS:
        raise ValueError(f"unsupported profile version: {version!r}")

    known_present = [sec for sec in ALL_SECTIONS if sec in doc]
    if version == 1:
        if "settings" not in doc or "layout" not in doc:
            raise ValueError("version 1 profile requires both settings and layout")
    elif not known_present:
        raise ValueError("profile contains no recognized sections")

    validated = {"format": PROFILE_FORMAT, "version": version}
    if "settings" in doc:
        if not isinstance(doc["settings"], dict):
            raise ValueError("settings must be an object")
        validated["settings"] = doc["settings"]
    if "layout" in doc:
        validated["layout"] = validate_layout(doc["layout"])
    if "shortcuts" in doc:
        validated["shortcuts"] = validate_shortcuts(doc["shortcuts"])
    if "appPairs" in doc:
        validated["appPairs"] = validate_app_pairs(doc["appPairs"])
    if "workspaceSets" in doc:
        validated["workspaceSets"] = validate_workspace_sets(doc["workspaceSets"])
    if "desktopLayouts" in doc:
        validated["desktopLayouts"] = validate_desktop_layouts(doc["desktopLayouts"])
    if "quickSettings" in doc:
        validated["quickSettings"] = validate_quick_settings(doc["quickSettings"])
    if "snippets" in doc:
        validated["snippets"] = validate_and_normalize_snippets(doc["snippets"])
    return validated


# ---------- CLI commands ----------

def parse_sections_arg(raw_list):
    if not raw_list:
        return None
    chosen = []
    for raw in raw_list:
        for part in raw.split(","):
            key = part.strip()
            if not key:
                continue
            canon = SECTION_ALIASES.get(key) or SECTION_ALIASES.get(key.lower())
            if not canon:
                raise ValueError(
                    f"unknown section '{key}' (valid: settings, layout, shortcuts, app-pairs, workspace-sets, desktop-layouts, quick-settings, snippets)"
                )
            if canon not in chosen:
                chosen.append(canon)
    if not chosen:
        raise ValueError("--section requires a section name")
    return chosen


def export_usage():
    return (
        "  plasma-fusion export [FILE] [--section S ...] [--no-layout] [--for-sharing\n"
        "                       [--include-snippets] [--include-workspace-sets]] [--dry-run]\n"
        "\n"
        "  Export a Plasma Fusion v2 JSON profile (settings, panel layout, allowlisted\n"
        "  shortcuts, App Pairs, Workspace Sets, per-workspace Desktop Layouts, Quick Settings\n"
        "  tile layout/width, and clipboard snippets).\n"
        "  Writes JSON to stdout when FILE is omitted or '-', otherwise writes FILE\n"
        "  atomically with mode 0600 (refusing symlinks and files over 8 MiB).\n"
        "\n"
        "  Options:\n"
        "    --section S   export only the named section (repeatable: settings, layout,\n"
        "                  shortcuts, app-pairs, workspace-sets, desktop-layouts,\n"
        "                  quick-settings, snippets)\n"
        "    --no-layout   omit the panel layout (works offline without plasmashell)\n"
        "    --for-sharing leave out clipboard snippets and Workspace Sets, with the\n"
        "                  Quick Keys, pins and fallbacks that open a set; other widget\n"
        "                  settings stay in the panel layout and can contain personal\n"
        "                  details\n"
        "    --include-snippets\n"
        "                  with --for-sharing, keep the clipboard snippets; with\n"
        "                  --section, name snippets too\n"
        "    --include-workspace-sets\n"
        "                  with --for-sharing, keep the Workspace Sets and what opens\n"
        "                  them; with --section, name workspace-sets too\n"
        "    --dry-run     list each section and how much it holds, and write nothing\n"
        "    -h, --help    show this help and exit\n"
        "\n"
        "  The list and the messages of --dry-run and --for-sharing show no snippet text,\n"
        "  set names or file paths.\n"
    )


# What --for-sharing leaves out, and the option that keeps each.
SHARING_INCLUDE_OPTIONS = {"snippets": "--include-snippets", "workspaceSets": "--include-workspace-sets"}
# The --section spelling the help documents, for the messages and the preview of export.
SECTION_CLI_NAMES = {
    "settings": "settings", "layout": "layout", "shortcuts": "shortcuts", "appPairs": "app-pairs",
    "workspaceSets": "workspace-sets", "desktopLayouts": "desktop-layouts",
    "quickSettings": "quick-settings", "snippets": "snippets",
}
# export_layout's reasons that hold no path or plasmashell output, for a private failure message.
EXPORT_LAYOUT_PLAIN_REASONS = ("Plasma desktop is not running", "Global Theme export-layout.js is not installed")


def _section_entries(section, count):
    unit = {
        "settings": "value", "shortcuts": "shortcut", "appPairs": "pair", "workspaceSets": "set",
        "desktopLayouts": "desktop", "snippets": "snippet",
    }[section]
    return f"{count} {unit}(s)"


def _export_section_size(section, value):
    if section == "layout":
        panels = value.get("panels") or []
        widgets = sum(len(panel.get("widgets") or []) for panel in panels)
        return f"{len(panels)} panel(s), {widgets} widget(s)"
    if section == "quickSettings":
        # An empty tileOrder is the release's default order of every tile (the widget's tiles.js),
        # not a widget without tiles.
        tiles = len(value.get("tileOrder") or [])
        return f"custom order of {tiles} tile(s)" if tiles else "default tile order"
    return _section_entries(section, len(value))


def _print_export_preview(doc, left_out, references_removed):
    """The --dry-run summary: counts only, never the text, names or paths a section holds.

    left_out maps a section --for-sharing left out to how many entries it had, or None when
    they could not be read.
    """
    for section in ALL_SECTIONS:
        name = SECTION_CLI_NAMES[section]
        if section in left_out:
            count = left_out[section]
            entries = "" if count is None else _section_entries(section, count) + " "
            print(f"[dry-run] {name}: {entries}left out for sharing (add with {SHARING_INCLUDE_OPTIONS[section]})")
        elif section in doc:
            line = f"[dry-run] {name}: {_export_section_size(section, doc[section])} would export"
            if section == "layout" and references_removed:
                line += f" ({references_removed} Workspace Set reference(s) removed)"
            print(line)
    print("[dry-run] nothing was written")


def import_usage():
    return (
        "  plasma-fusion import FILE [--dry-run] [--section S ...]\n"
        "\n"
        "  Import a Plasma Fusion JSON profile (schema v1 or v2; use '-' for stdin).\n"
        "  Validates the whole profile before mutating any state (refuses symlinks,\n"
        "  non-regular files, files over 8 MiB, non-allowlisted shortcuts, and Exec injection).\n"
        "\n"
        "  Options:\n"
        "    --dry-run     validate and preview changes without writing anything\n"
        "    --section S   import only the named section (repeatable: settings, layout,\n"
        "                  shortcuts, app-pairs, workspace-sets, desktop-layouts,\n"
        "                  quick-settings, snippets)\n"
        "    -h, --help    show this help and exit\n"
    )


def tiling_usage():
    return (
        "  plasma-fusion tiling-shortcuts [ACTION]\n"
        "\n"
        "  Manage guided zero-collision shortcut presets for the 19 dynamic-tiling KWin actions.\n"
        "  Never steals keys held by other actions and preserves user-customized bindings.\n"
        "\n"
        "  Actions:\n"
        "    status                       show recorded preset and current bindings (default)\n"
        "    check <vim|arrows>           check conflicts for a preset (exit 0 clean, 1 conflict)\n"
        "    apply <vim|arrows> [--dry-run] [--force]\n"
        "                                 apply a preset (--force overwrites custom tiling keys)\n"
        "    clear [--all] [--dry-run]    clear preset-owned keys (--all clears all 19 actions)\n"
        "    -h, --help                   show this help and exit\n"
    )


def cmd_export(argv):
    dest = None
    raw_sections = []
    no_layout = False
    want_help = False
    dry_run = False
    for_sharing = False
    included = set()
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("-h", "--help"):
            want_help = True
        elif arg == "--no-layout":
            no_layout = True
        elif arg == "--dry-run":
            dry_run = True
        elif arg == "--for-sharing":
            for_sharing = True
        elif arg == "--include-snippets":
            included.add("snippets")
        elif arg == "--include-workspace-sets":
            included.add("workspaceSets")
        elif arg == "--section":
            if i + 1 >= len(argv):
                print("plasma-fusion export: --section needs a value", file=sys.stderr)
                return 2
            raw_sections.append(argv[i + 1])
            i += 1
        elif arg.startswith("--section="):
            raw_sections.append(arg.split("=", 1)[1])
        elif arg.startswith("-") and arg != "-":
            print(f"plasma-fusion export: unknown option '{arg}' (see plasma-fusion export --help)", file=sys.stderr)
            return 2
        else:
            if dest is not None:
                print(f"plasma-fusion export: unexpected argument '{arg}'", file=sys.stderr)
                return 2
            dest = arg
        i += 1
    if want_help:
        sys.stdout.write(export_usage())
        return 0

    try:
        sections = parse_sections_arg(raw_sections)
    except ValueError as exc:
        print(f"plasma-fusion export: {exc}", file=sys.stderr)
        return 2
    if sections is not None and no_layout and "layout" in sections:
        print("plasma-fusion export: --section layout cannot be combined with --no-layout", file=sys.stderr)
        return 2
    if not for_sharing:
        for section in sorted(included):
            print(f"plasma-fusion export: {SHARING_INCLUDE_OPTIONS[section]} only applies with --for-sharing "
                  "(a full export already includes it)", file=sys.stderr)
            return 2
    withheld = {"snippets", "workspaceSets"} - included if for_sharing else set()
    for section in sorted(withheld & set(sections or [])):
        print(f"plasma-fusion export: --for-sharing leaves {SECTION_CLI_NAMES[section]} out; "
              f"add {SHARING_INCLUDE_OPTIONS[section]} to export it", file=sys.stderr)
        return 2
    if sections is not None:
        for section in sorted(included - set(sections)):
            print(f"plasma-fusion export: {SHARING_INCLUDE_OPTIONS[section]} needs --section "
                  f"{SECTION_CLI_NAMES[section]} when --section chooses what to export", file=sys.stderr)
            return 2
    # A preview or a copy to share may be shown to others: its messages leave out the details a
    # failure can carry (file paths, set IDs and names, plasmashell output).
    private = for_sharing or dry_run

    def fail(detail, private_text):
        print(f"plasma-fusion export: {private_text if private else detail}", file=sys.stderr)
        return 1

    def layout_reason(reason):
        return reason if not private or reason in EXPORT_LAYOUT_PLAIN_REASONS else "the panels could not be read"

    # Besides an invalid file, a section's reader can fail with an OSError (a directory it may not
    # search) or a RecursionError (JSON nested past what Python reads through). Each ends the way
    # an invalid file does: a copy that leaves the section out goes on without it, any other export
    # names the section.
    read_failed = (ValueError, OSError, RecursionError)

    def read_detail(exc, name):
        # A reader's ValueError or RuntimeError names the file and the problem. Anything else does
        # not, and a RecursionError is a RuntimeError too.
        plain = isinstance(exc, ValueError) or (isinstance(exc, RuntimeError) and not isinstance(exc, RecursionError))
        return str(exc) if plain else f"cannot read the {name} section: {exc}"

    explicit_sections = sections is not None
    selected = list(sections) if explicit_sections else list(ALL_SECTIONS)
    if no_layout and "layout" in selected:
        selected.remove("layout")

    shell_up = plasmashell_available()
    kga_up = kga_available()
    doc = {"format": PROFILE_FORMAT, "version": PROFILE_VERSION}
    export_warnings = []

    if "settings" in selected:
        doc["settings"] = export_settings(online=shell_up)
    if "layout" in selected:
        try:
            layout, reason = export_layout(online=shell_up)
        except ValueError as exc:
            return fail(str(exc), "cannot export layout: the panels could not be read")
        if layout is not None:
            doc["layout"] = layout
        elif shell_up or explicit_sections:
            return fail(f"cannot export layout: {reason}", f"cannot export layout: {layout_reason(reason)}")
        else:
            export_warnings.append(f"panel layout omitted: {layout_reason(reason)}")
    if "shortcuts" in selected:
        doc["shortcuts"] = export_shortcuts(online=kga_up, warnings=export_warnings, private=private)
    if "appPairs" in selected:
        try:
            doc["appPairs"] = export_app_pairs()
        except read_failed as exc:
            return fail(read_detail(exc, "app-pairs"), "cannot export app-pairs: the saved App Pairs could not be read")
    unreadable = set()
    if "workspaceSets" in selected:
        try:
            doc["workspaceSets"] = export_workspace_sets()
        except read_failed as exc:
            if "workspaceSets" not in withheld:
                return fail(read_detail(exc, "workspace-sets"),
                            "cannot export workspace-sets: the saved Workspace Sets could not be read")
            # Left out of this copy anyway, so what is written does not depend on them.
            unreadable.add("workspaceSets")
            export_warnings.append("the saved Workspace Sets could not be read, so they are not counted")
    if "desktopLayouts" in selected:
        try:
            doc["desktopLayouts"] = export_desktop_layouts()
        except read_failed as exc:
            return fail(read_detail(exc, "desktop-layouts"),
                        "cannot export desktop-layouts: the saved desktop layouts could not be read")
    if "quickSettings" in selected or "snippets" in selected:
        try:
            qs, snippets = export_quick_settings_and_snippets(online=shell_up)
        except (RuntimeError, OSError) as exc:
            name = SECTION_CLI_NAMES["quickSettings" if "quickSettings" in selected else "snippets"]
            return fail(read_detail(exc, name), f"cannot export {name}: Quick Settings could not be read")
        if "quickSettings" in selected:
            if qs is not None:
                doc["quickSettings"] = qs
            elif explicit_sections:
                print("plasma-fusion export: cannot export quick-settings: no Quick Settings widget found", file=sys.stderr)
                return 1
        if "snippets" in selected:
            if snippets is not None:
                doc["snippets"] = snippets
            elif explicit_sections:
                print("plasma-fusion export: cannot export snippets: no Quick Settings widget found", file=sys.stderr)
                return 1
            else:
                export_warnings.append("no Quick Settings widget found; quickSettings and snippets were omitted")

    # Sharing filters the export built above, so the counts and the size check below describe
    # exactly what is written.
    left_out = {section: len(doc.pop(section)) for section in withheld if section in doc}
    left_out.update({section: None for section in unreadable})
    references_removed = 0
    if "workspaceSets" in withheld and "layout" in doc:
        try:
            doc["layout"], references_removed = filter_workspace_set_references(doc["layout"])
        except ValueError as exc:
            print(f"plasma-fusion export: cannot export for sharing: {exc}; remove it from the panel "
                  "or add --include-workspace-sets", file=sys.stderr)
            return 1
    if "workspaceSets" in withheld:
        # A set named elsewhere, such as an App Pair opening one, has no safe entry to drop.
        for section in ALL_SECTIONS:
            if section in doc and _names_workspace_set(json.dumps(doc[section], ensure_ascii=False)):
                print(f"plasma-fusion export: cannot export for sharing: the {SECTION_CLI_NAMES[section]} section "
                      "names a Workspace Set; remove that reference or add --include-workspace-sets", file=sys.stderr)
                return 1
    if for_sharing and "layout" in doc:
        export_warnings.append("widget settings in the panel layout are copied as they are and can contain "
                               "personal details, such as pinned files, folders or Quick Key labels; "
                               "read the file before sharing it")

    for warn in export_warnings:
        print(f"plasma-fusion export: warning: {warn}", file=sys.stderr)

    payload = (json.dumps(doc, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    if len(payload) > MAX_FILE_SIZE:
        mib = len(payload) / (1024 * 1024)
        print(f"plasma-fusion export: profile would be {mib:.1f} MiB, exceeding 8 MiB limit", file=sys.stderr)
        return 1

    if dry_run:
        _print_export_preview(doc, left_out, references_removed)
        return 0
    if dest is None or dest == "-":
        sys.stdout.buffer.write(payload)
        sys.stdout.buffer.flush()
    else:
        try:
            atomic_write_bytes(dest, payload, mode=0o600)
        except (ValueError, OSError) as exc:
            reason = f": {exc.strerror}" if isinstance(exc, OSError) and exc.strerror else ""
            return fail(f"cannot write '{dest}': {exc}", f"cannot write the file{reason}")
        if for_sharing:
            print(f"Exported Plasma Fusion profile (v{PROFILE_VERSION}) for sharing")
        else:
            print(f"Exported Plasma Fusion profile (v{PROFILE_VERSION}) to {dest}")
    return 0


def cmd_import(argv):
    src = None
    dry_run = False
    raw_sections = []
    want_help = False
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("-h", "--help"):
            want_help = True
        elif arg == "--dry-run":
            dry_run = True
        elif arg == "--section":
            if i + 1 >= len(argv):
                print("plasma-fusion import: --section needs a value", file=sys.stderr)
                return 2
            raw_sections.append(argv[i + 1])
            i += 1
        elif arg.startswith("--section="):
            raw_sections.append(arg.split("=", 1)[1])
        elif arg.startswith("-") and arg != "-":
            print(f"plasma-fusion import: unknown option '{arg}' (see plasma-fusion import --help)", file=sys.stderr)
            return 2
        else:
            if src is not None:
                print(f"plasma-fusion import: unexpected argument '{arg}'", file=sys.stderr)
                return 2
            src = arg
        i += 1
    if want_help:
        sys.stdout.write(import_usage())
        return 0

    if src is None:
        print("plasma-fusion import: missing FILE (see plasma-fusion import --help)", file=sys.stderr)
        return 2
    try:
        sections = parse_sections_arg(raw_sections)
    except ValueError as exc:
        print(f"plasma-fusion import: {exc}", file=sys.stderr)
        return 2

    try:
        raw_bytes = read_stdin_bounded() if src == "-" else read_regular_bounded(src)
        doc = parse_and_validate_profile(raw_bytes)
    except ValueError as exc:
        print(f"plasma-fusion import: cannot import '{src}': {exc}", file=sys.stderr)
        return 1

    explicit_sections = sections is not None
    if explicit_sections:
        missing = [s for s in sections if s not in doc]
        if missing:
            print(f"plasma-fusion import: requested section(s) not present in '{src}': {', '.join(missing)}", file=sys.stderr)
            return 1
    selected = list(sections) if explicit_sections else [s for s in ALL_SECTIONS if s in doc]
    shell_up = plasmashell_available()
    kga_up = kga_available()
    all_notes = []
    prefix = "[dry-run] " if dry_run else ""

    # Apply in safe dependency order: settings -> appPairs -> layout (with remapped pair IDs) -> quickSettings & snippets -> shortcuts.
    if "settings" in selected and "settings" in doc:
        applied, not_taken, notes = import_settings_section(doc["settings"], dry_run=dry_run, online=shell_up)
        all_notes.extend(notes)
        print(f"{prefix}settings: {applied} value(s) {'validated' if dry_run else 'applied'}" + (f" ({not_taken} ignored)" if not_taken else ""))

    pair_id_remap = {}
    if "appPairs" in selected and "appPairs" in doc:
        count, notes, pair_id_remap = import_app_pairs(doc["appPairs"], dry_run=dry_run)
        all_notes.extend(notes)
        print(f"{prefix}appPairs: {count} pair(s) {'would write' if dry_run else 'written'}")

    if "workspaceSets" in selected and "workspaceSets" in doc:
        try:
            ws_count, ws_notes = import_workspace_sets(doc["workspaceSets"], dry_run=dry_run)
        except ValueError as exc:
            print(f"plasma-fusion import: cannot import workspaceSets: {exc}", file=sys.stderr)
            return 1
        all_notes.extend(ws_notes)
        print(f"{prefix}workspaceSets: {ws_count} set(s) {'would write' if dry_run else 'written'}")

    if "desktopLayouts" in selected and "desktopLayouts" in doc:
        try:
            dl_count, dl_notes = import_desktop_layouts(doc["desktopLayouts"], dry_run=dry_run)
        except ValueError as exc:
            print(f"plasma-fusion import: cannot import desktopLayouts: {exc}", file=sys.stderr)
            return 1
        all_notes.extend(dl_notes)
        print(f"{prefix}desktopLayouts: {dl_count} layout(s) {'would write' if dry_run else 'written'}")

    will_import_shortcuts = "shortcuts" in selected and "shortcuts" in doc
    pending_widget_keys = []
    exit_code = 0
    legacy_sn = None
    if "layout" in selected and "layout" in doc:
        layout_doc = remap_layout_app_pair_ids(doc["layout"], pair_id_remap) if pair_id_remap else doc["layout"]
        # Always preserve local snippets across layout replacement until a confirmed snippets write replaces them.
        ok, notes = import_layout(
            layout_doc,
            dry_run=dry_run,
            online=shell_up,
            preserve_local_snippets=True,
            pending_widget_keys=pending_widget_keys if will_import_shortcuts else None,
        )
        all_notes.extend(notes)
        if not ok and explicit_sections:
            for note in notes:
                print(f"plasma-fusion import: {note}", file=sys.stderr)
            return 1
        if ok and doc.get("version") == 1 and "snippets" not in doc:
            legacy_sn = extract_legacy_snippets_from_layout(doc["layout"])
        print(f"{prefix}layout: {'would replace panels' if dry_run else ('applied' if ok else 'skipped')}")

    qs_in = doc.get("quickSettings") if "quickSettings" in selected and "quickSettings" in doc else None
    sn_in = doc.get("snippets") if "snippets" in selected and "snippets" in doc else legacy_sn
    if qs_in is not None or sn_in is not None:
        count, notes = import_quick_settings_and_snippets(qs_in, sn_in, dry_run=dry_run, online=shell_up)
        all_notes.extend(notes)
        if not dry_run and count == 0 and (qs_in or sn_in is not None):
            if explicit_sections:
                for note in notes:
                    print(f"plasma-fusion import: {note}", file=sys.stderr)
                exit_code = 1
            if qs_in is not None:
                print(f"{prefix}quickSettings: skipped (0 widget(s) updated)")
            if sn_in is not None:
                print(f"{prefix}snippets: skipped (0 widget(s) updated)")
        else:
            if qs_in is not None:
                print(f"{prefix}quickSettings: {'would update' if dry_run else f'updated {count} widget(s)'}")
            if sn_in is not None:
                print(f"{prefix}snippets: {len(sn_in)} snippet(s) {'validated' if dry_run else 'applied'}")

    if will_import_shortcuts:
        adopted_preset = None
        if "settings" in selected and "settings" in doc:
            raw_preset = doc["settings"].get("tilingShortcutPreset")
            if _is_whole_int(raw_preset) and 1 <= raw_preset <= 2:
                adopted_preset = TILING_PRESET_NAMES[raw_preset]
        count, notes = import_shortcuts(doc["shortcuts"], dry_run=dry_run, online=kga_up, adopted_preset=adopted_preset)
        all_notes.extend(notes)
        print(f"{prefix}shortcuts: {count} binding(s) {'would update' if dry_run else 'updated'}")

    if pending_widget_keys and not dry_run:
        all_notes.extend(_apply_widget_shortcuts(pending_widget_keys))

    for note in all_notes:
        print(f"  note: {note}")
    return exit_code


def cmd_tiling_shortcuts(argv):
    if not argv:
        action = "status"
        rest = []
    else:
        action = argv[0]
        rest = argv[1:]

    if action in ("-h", "--help"):
        if rest:
            print(f"plasma-fusion tiling-shortcuts: unexpected argument '{rest[0]}'", file=sys.stderr)
            return 2
        sys.stdout.write(tiling_usage())
        return 0

    if action == "status":
        if rest:
            if rest == ["-h"] or rest == ["--help"]:
                sys.stdout.write(tiling_usage())
                return 0
            print(f"plasma-fusion tiling-shortcuts status: unknown option '{rest[0]}'", file=sys.stderr)
            return 2
        online = kga_available()
        prev_preset, prev_owned = read_recorded_tiling_preset()
        full_marker = has_full_profile_marker()
        offline_table = None if online else _kglobalshortcutsrc_parse()
        registered = set(kga_component_shortcut_names("kwin") or []) if online else {a for (c, a) in offline_table if c == "kwin"}
        print(f"Dynamic tiling shortcut preset: {prev_preset}")
        print(f"Source: {'kglobalaccel (live session)' if online else 'offline (kglobalshortcutsrc)'}")
        print(f"Full-profile marker: {'present' if full_marker else 'absent'}")
        for act, _v, _a in TILING_PRESET_SPECS:
            if act not in registered:
                print(f"  [unregistered] {act}")
                continue
            unsupported = []
            if online:
                codes = kga_shortcut_keys("kwin", act, unsupported=unsupported)
                if codes is None:
                    print(f"  [error  ] {act} = (query failed)")
                    continue
            else:
                entry = offline_table[("kwin", act)]
                codes, unsupported = list(entry[0]), list(entry[5])
            parts = [format_key_sequence(c) for c in codes if format_key_sequence(c)]
            if unsupported:
                parts.append("<multi-chord/custom>")
            label = ", ".join(parts) or "none"
            if not unsupported and _is_preset_owned(act, codes, prev_preset, prev_owned):
                tag = "preset"
            elif codes or unsupported:
                tag = "custom"
            else:
                tag = "unbound"
            print(f"  [{tag:7s}] {act} = {label}")
        return 0

    if action == "check":
        want_help = False
        preset = None
        for arg in rest:
            if arg in ("-h", "--help"):
                want_help = True
            elif arg in ("vim", "arrows") and preset is None:
                preset = arg
            else:
                print(f"plasma-fusion tiling-shortcuts check: unknown argument '{arg}'", file=sys.stderr)
                return 2
        if want_help:
            sys.stdout.write(tiling_usage())
            return 0
        if preset is None:
            print("plasma-fusion tiling-shortcuts check: specify 'vim' or 'arrows'", file=sys.stderr)
            return 2
        plan = evaluate_tiling_preset(preset, force=False)
        print(f"Check preset '{preset}' ({'live session' if plan['online'] else 'offline'}):")
        for item in plan["items"]:
            st = item["status"]
            act = item["action"]
            if st == "unregistered":
                print(f"  [skip]     {act} (not registered in KWin)")
            elif st == "already":
                print(f"  [already]  {act} = {item['label']}")
            elif st == "bind":
                print(f"  [ok]       {act} -> {item['label']}")
            elif st == "preserved":
                cur = ", ".join(format_key_sequence(c) for c in item["current"]) or ("<custom>" if item.get("has_unsupported") else "")
                print(f"  [keep]     {act} = {cur} (user binding preserved)")
            elif st == "conflict":
                print(f"  [conflict] {act} -> {item['label']} held by {item['conflict']}")
            elif st == "error":
                print(f"  [error]    {act}: {item.get('error', 'query failed')}")
        for err in plan.get("errors", []):
            if not plan["items"]:
                print(f"  [error]    {err}", file=sys.stderr)
        return 1 if (plan["conflicts"] or plan.get("errors")) else 0

    if action == "apply":
        want_help = False
        preset = None
        dry_run = False
        force = False
        for arg in rest:
            if arg in ("-h", "--help"):
                want_help = True
            elif arg == "--dry-run":
                dry_run = True
            elif arg == "--force":
                force = True
            elif arg in ("vim", "arrows") and preset is None:
                preset = arg
            else:
                print(f"plasma-fusion tiling-shortcuts apply: unknown argument '{arg}'", file=sys.stderr)
                return 2
        if want_help:
            sys.stdout.write(tiling_usage())
            return 0
        if preset is None:
            print("plasma-fusion tiling-shortcuts apply: specify 'vim' or 'arrows'", file=sys.stderr)
            return 2
        try:
            plan = apply_tiling_preset(preset, dry_run=dry_run, force=force, require_online=True)
        except RuntimeError as exc:
            print(f"plasma-fusion tiling-shortcuts apply: {exc}", file=sys.stderr)
            return 1
        prefix = "[dry-run] " if dry_run else ""
        print(f"{prefix}Applied dynamic-tiling preset '{preset}':")
        for item in plan["items"]:
            st = item["status"]
            act = item["action"]
            if st == "bind":
                print(f"  [bound]    {act} -> {item['label']}")
            elif st == "already":
                print(f"  [already]  {act} = {item['label']}")
            elif st == "preserved":
                cur = ", ".join(format_key_sequence(c) for c in item["current"]) or ("<custom>" if item.get("has_unsupported") else "")
                print(f"  [kept]     {act} = {cur} (user binding preserved)")
            elif st == "conflict":
                print(f"  [conflict] {act} -> {item['label']} held by {item['conflict']}")
            elif st == "unregistered":
                print(f"  [skipped]  {act} (not registered)")
            elif st == "rolled_back":
                print(f"  [reverted] {act} (rolled back after switch error)")
            elif st in ("failed", "error"):
                print(f"  [failed]   {act}: {item.get('error', 'update failed')}")
        for err in plan.get("errors", []):
            print(f"plasma-fusion tiling-shortcuts apply: {err}", file=sys.stderr)
        return 1 if plan.get("errors") else 0

    if action == "clear":
        want_help = False
        clear_all = False
        dry_run = False
        for arg in rest:
            if arg in ("-h", "--help"):
                want_help = True
            elif arg == "--all":
                clear_all = True
            elif arg == "--dry-run":
                dry_run = True
            else:
                print(f"plasma-fusion tiling-shortcuts clear: unknown option '{arg}'", file=sys.stderr)
                return 2
        if want_help:
            sys.stdout.write(tiling_usage())
            return 0
        try:
            plan = apply_tiling_preset("off", dry_run=dry_run, clear_all=clear_all, require_online=True)
        except RuntimeError as exc:
            print(f"plasma-fusion tiling-shortcuts clear: {exc}", file=sys.stderr)
            return 1
        prefix = "[dry-run] " if dry_run else ""
        print(f"{prefix}Cleared dynamic-tiling preset ({'all actions' if clear_all else 'preset-owned bindings only'}):")
        for item in plan["items"]:
            st = item["status"]
            act = item["action"]
            if st == "clear":
                old = ", ".join(format_key_sequence(c) for c in item["current"])
                print(f"  [cleared]  {act} (was {old})")
            elif st == "preserved":
                cur = ", ".join(format_key_sequence(c) for c in item["current"]) or ("<custom>" if item.get("has_unsupported") else "")
                print(f"  [kept]     {act} = {cur} (user binding preserved)")
            elif st == "unregistered":
                print(f"  [skipped]  {act} (not registered)")
            elif st == "unchanged":
                print(f"  [unbound]  {act}")
            elif st in ("failed", "error"):
                print(f"  [failed]   {act}: {item.get('error', 'update failed')}")
        for err in plan.get("errors", []):
            print(f"plasma-fusion tiling-shortcuts clear: {err}", file=sys.stderr)
        return 1 if plan.get("errors") else 0

    print(f"plasma-fusion tiling-shortcuts: unknown action '{action}' (see plasma-fusion tiling-shortcuts --help)", file=sys.stderr)
    return 2


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    if not args or args[0] in ("-h", "--help"):
        sys.stdout.write(export_usage() + "\n" + import_usage() + "\n" + tiling_usage())
        return 0
    sub, rest = args[0], args[1:]
    if sub == "export":
        return cmd_export(rest)
    if sub == "import":
        return cmd_import(rest)
    if sub == "tiling-shortcuts":
        return cmd_tiling_shortcuts(rest)
    print(f"profile-io.py: unknown subcommand '{sub}'", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
