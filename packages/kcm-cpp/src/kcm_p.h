/*
    Plasma Fusion settings module: helpers shared by kcm.cpp and shell.cpp.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#pragma once

#include <QDBusArgument>
#include <QDBusMessage>
#include <QList>
#include <QLoggingCategory>
#include <QMetaType>
#include <QString>
#include <QStringList>

Q_DECLARE_LOGGING_CATEGORY(KCM_PLASMAFUSION)

namespace PlasmaFusion
{
using namespace Qt::StringLiterals;

inline const QString s_darkLookAndFeel = u"org.plasmafusion.dark.desktop"_s;
inline const QString s_lightLookAndFeel = u"org.plasmafusion.light.desktop"_s;
inline const QString s_previousLookAndFeel = u"org.plasmafusion.previous.desktop"_s;

// Colour schemes of the two Global Themes and the high-contrast scheme (style part).
inline const QString s_darkScheme = u"PlasmaFusionDark"_s;
inline const QString s_lightScheme = u"PlasmaFusionLight"_s;
inline const QString s_highContrastScheme = u"PlasmaFusionHighContrast"_s;

// ~/.config/plasmafusionrc (shared with the decoration, the power service and the layout).
inline const QString s_fusionConfig = u"plasmafusionrc"_s;

// The Plasma Fusion window decoration (KDecoration3 plugin); the fallback without it, the Aurorae
// themes of the phase 1 decoration part; KWin's group for the decoration in use (kwinrc).
inline const QString s_decorationNamespace = u"org.kde.kdecoration3"_s;
inline const QString s_decorationId = u"org.plasmafusion.decoration"_s;
inline const QString s_auroraeLibrary = u"org.kde.kwin.aurorae.v2"_s;
inline const QString s_auroraeThemePrefix = u"__aurorae__svg__"_s;
inline const QString s_kwinDecorationGroup = u"org.kde.kdecoration2"_s;

// Opt-in Plasma 6.8 Style::Shadow (decorationpolicy=shadow) rules for Chromium browsers & Steam.
inline const QString s_shadowCsdKey = u"ShadowCsd"_s;
inline const QString s_shadowCsdChromiumUuid = u"50467368-6164-4f77-8001-6368726f6d69"_s;
inline const QString s_shadowCsdSteamUuid = u"50467368-6164-4f77-8002-737465616d63"_s;

// The KWin script of the tablet lane and its shortcut (TABLET.md 4.2).
inline const QString s_tabletScriptGroup = u"Script-plasmafusion-tablet"_s;
inline const QString s_tabletShortcut = u"Plasma Fusion: Tablet Window Mode"_s;

// The placement/tiling KWin script (kwinrc [Script-plasmafusion-placement]).
inline const QString s_placementScriptGroup = u"Script-plasmafusion-placement"_s;
inline constexpr int s_tilingGapDefault = 8;
inline constexpr int s_tilingGapMin = 0;
inline constexpr int s_tilingGapMax = 48;
inline constexpr int s_tilingMasterFractionDefault = 50;
inline constexpr int s_tilingMasterFractionMin = 25;
inline constexpr int s_tilingMasterFractionMax = 75;
inline constexpr int s_tilingAutoFloatMaxLength = 2048;
inline constexpr int s_tilingAutoFloatMaxEntries = 64;
inline constexpr int s_tilingAutoFloatMaxEntryLength = 128;
inline const QStringList s_tilingDefaultLayouts = {u"floating"_s, u"master-stack"_s, u"dwindle"_s, u"columns"_s};

// Widgets whose [General] glass key follows the Glass level (EFFECTS.md 2).
inline const QStringList s_glassWidgets = {
    u"org.plasmafusion.dock"_s,
    u"org.plasmafusion.quicksettings"_s,
    u"org.plasmafusion.launcher"_s,
    u"org.plasmafusion.systemcard"_s,
};

// Folder View hides every item with filterMode 1 ("show files matching") and this pattern:
// QRegularExpression::fromWildcard anchors it, and no file name can be "/".
inline const QString s_hideAllPattern = u"/"_s;

// Quick Settings desktop pop-up width (org.plasmafusion.quicksettings contents/code/sheet.js).
inline constexpr int s_quickSettingsWidthDefault = 356;
inline constexpr int s_quickSettingsWidthMin = 356;
inline constexpr int s_quickSettingsWidthMax = 560;

// Guided dynamic-tiling shortcut presets (plasmafusionrc [Shortcuts] and full-profile marker).
inline const QString s_shortcutsConfigGroup = u"Shortcuts"_s;
inline const QString s_tilingPresetKey = u"TilingPreset"_s;
inline const QString s_tilingPresetOwnedKey = u"TilingPresetOwned"_s;
inline const QString s_fullProfileMarker = u"plasma-fusion/full-profile"_s;
inline const QString s_tileWorkspaceAction = u"Plasma Fusion: Tile Workspace"_s;
inline const QStringList s_tilingPresetNames = {u"off"_s, u"vim"_s, u"arrows"_s};

struct KgaKeySequence {
    QList<int> keys;
};

struct KgaMatchType {
    int value = 0;
};

struct TilingActionSpec {
    QString action;
    QString vimKey;
    QString arrowsKey;
};

struct ShortcutActionSpec {
    QString component;
    QString action;
};

struct ShortcutHolder {
    QString component;
    QString action;
};

QDBusArgument &operator<<(QDBusArgument &arg, const KgaKeySequence &seq);
const QDBusArgument &operator>>(const QDBusArgument &arg, KgaKeySequence &seq);
QDBusArgument &operator<<(QDBusArgument &arg, const KgaMatchType &match);
const QDBusArgument &operator>>(const QDBusArgument &arg, KgaMatchType &match);

const QList<TilingActionSpec> &tilingPresetSpecs();
const QList<ShortcutActionSpec> &managedShortcuts();
const QStringList &quickSettingsTileIds();
int tilingPresetFromName(const QString &name);
QString tilingPresetKeyForAction(int preset, const QString &action);
bool isValidDesktopLayoutName(const QString &value);
bool isValidAutoFloatApps(const QString &value);
QString normalizeAutoFloatApps(const QString &value);
int parseSingleShortcutKey(const QString &text);
QString formatSingleShortcutKey(int combinedKey);

bool kgaAvailable();
QStringList kgaComponentShortcutNames(const QString &component, bool *ok = nullptr);
QList<int> kgaShortcutKeys(const QString &component, const QString &action, bool *ok = nullptr, bool *hasUnsupported = nullptr);
bool kgaSetForeignShortcutKeys(const QString &component, const QString &action, const QList<int> &keys);
bool kgaUnregisterShortcut(const QString &component, const QString &action);
QList<ShortcutHolder> kgaGlobalShortcutsByKey(int combinedKey, bool *ok = nullptr);

// D-Bus calls to services that answer at once (KWin's tablet state, kglobalaccel, the shell's
// wallpaper colour).
inline constexpr int s_dbusTimeout = 5000;
// evaluateScript, Qt's default timeout. Right after a plasmashell (re)start a script that adds
// panels or widgets took longer than 5 s in the test VMs, and the change was still made: with 5 s
// the page reported an error for it. The page waits without freezing (evaluateShellScript).
inline constexpr int s_shellTimeout = 25000;
inline constexpr int s_toolTimeout = 60000;
// A video fit (wallpaper-video fit) encodes the whole clip in software: minutes for a long or 4K one
// on a laptop. It runs without blocking the page, so the limit only catches a fit that hangs.
inline constexpr int s_fitTimeout = 30 * 60 * 1000;
// After SIGTERM the fit tool stops its encoder and removes the unfinished file; then SIGKILL.
inline constexpr int s_fitStopGrace = 3000;

inline QDBusMessage shellScriptMessage(const QString &script)
{
    QDBusMessage message =
        QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/PlasmaShell"_s, u"org.kde.PlasmaShell"_s, u"evaluateScript"_s);
    message << script;
    return message;
}

// evaluateScript returns everything the script printed; the result is the last line.
inline QString lastLine(const QString &output)
{
    const QStringList lines = output.trimmed().split(u'\n', Qt::SkipEmptyParts);
    return lines.isEmpty() ? QString() : lines.constLast().trimmed();
}

// A string as a JavaScript literal (for values put into a shell script).
QString jsString(const QString &value);
} // namespace PlasmaFusion

Q_DECLARE_METATYPE(PlasmaFusion::KgaKeySequence)
Q_DECLARE_METATYPE(QList<PlasmaFusion::KgaKeySequence>)
Q_DECLARE_METATYPE(PlasmaFusion::KgaMatchType)
