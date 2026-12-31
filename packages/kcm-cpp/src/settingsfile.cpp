/*
    Plasma Fusion settings module: the settings file ("Export my settings…" and "Import
    settings…" at the end of the page).

    A settings file is one JSON object (schema v2, backward-compatible with v1):
      {
        "format": "plasma-fusion-settings",
        "version": 2,
        "settings": {...},
        "layout": {...},          // optional in v2 (required in v1)
        "shortcuts": [...],       // allowlisted Plasma Fusion-managed global shortcuts
        "appPairs": [...],        // {left, right, share} pairs backed by pair-*.desktop files
        "workspaceSets": [...],   // named multi-app workspace sets (plasmafusion-workspacesets.json)
        "desktopLayouts": {...},  // per-workspace layout modes (plasmafusion-layouts.ini [DesktopLayouts])
        "quickSettings": {...},   // tileOrder, hiddenTiles, addedTiles, popupWidth
        "snippets": [...]         // Quick Settings clipboard snippets (never Klipper history)
      }
    "settings" holds the page's settings by their property names (kcm.h): numbers for the choices
    (the enums there), true/false for the switches, and the accent (accentMode, with accentColor
    "#rrggbb" for a fixed colour), fusionDecoration and decoration (the kwinrc
    [org.kde.kdecoration2] keys library, theme, ButtonsOnLeft and ButtonsOnRight: put back when
    the file was made with another decoration than Plasma Fusion's); a setting the file does not
    name stays as it is. "layout" is what the Global Theme's export-layout.js prints, and
    import-layout.js puts it in place (both explain it).

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "kcm.h"
#include "kcm_p.h"

#include <KConfigGroup>
#include <KLocalizedString>
#include <KPluginMetaData>
#include <KSharedConfig>

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QEventLoop>
#include <QFile>
#include <QFileDevice>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QTemporaryFile>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <limits>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>

using namespace Qt::StringLiterals;
using namespace PlasmaFusion;

namespace
{
const QString s_format = u"plasma-fusion-settings"_s;
constexpr int s_version = 2;
// A settings file is some KiB (every widget's configuration included); a larger file is not one.
constexpr qint64 s_maxFileSize = 8 * 1024 * 1024;

// Limits matching packages/plasmoids/org.plasmafusion.quicksettings/contents/code/snippets.js.
constexpr int s_snippetMaxItems = 200;
constexpr int s_snippetMaxTitle = 120;
constexpr int s_snippetMaxTags = 12;
constexpr int s_snippetMaxTagLength = 32;
constexpr int s_snippetMaxBody = 16384;
constexpr int s_snippetMaxIdLength = 64;
constexpr int s_snippetFallbackTitleLength = 48;

// Limits matching packages/apppairs/plasma-fusion-app-pair, workspacesets, and shortcut schema.
constexpr int s_appPairsMax = 64;
constexpr int s_maxShortcutBindings = 32;
constexpr int s_workspaceSetsMax = 32;
constexpr int s_workspaceSetAppsMin = 1;
constexpr int s_workspaceSetAppsMax = 12;
constexpr int s_workspaceSetDesktopMin = 1;
constexpr int s_workspaceSetDesktopMax = 25;
constexpr int s_workspaceSetNameMax = 80;
constexpr int s_workspaceSetScreenMax = 64;
constexpr qint64 s_workspaceSetStoreMaxBytes = 1024 * 1024;
constexpr int s_desktopLayoutsMax = 64;
constexpr qint64 s_desktopLayoutsStoreMaxBytes = 1024 * 1024;

const QString s_readQuickSettingsScript =
    uR"JS(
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
)JS"_s;

// %1: compact JSON object of updates (U+2028/U+2029 escaped). Updates every quicksettings widget
// across all panels while synchronizing the other shared keys from the newest widget and bumping
// sharedRevision monotonically above Date.now() and every existing revision.
const QString s_writeQuickSettingsBatchScript =
    uR"JS(
var UPDATES = %1;
var SHARED_DEFAULTS = [
    ["showKeyboardLayout", true], ["keyboardLayoutAlways", true], ["showKdeConnect", true],
    ["showClipboard", true], ["showCopyText", true], ["showBatteryPercent", true],
    ["popupOnNewDevice", true], ["showNotifications", true], ["popupGap", 10],
    ["popupScreenMargin", 16], ["popupWidth", 356], ["startPage", "main"],
    ["keyboardPolicy", "tablet"], ["tabletNotifications", "apart"],
    ["lightLookAndFeel", "org.plasmafusion.light.desktop"],
    ["darkLookAndFeel", "org.plasmafusion.dark.desktop"],
    ["tileOrder", ""], ["hiddenTiles", ""], ["addedTiles", ""],
    ["lockedA2dpDevices", ""], ["lastVpnConnection", ""], ["clipboardSnippets", ""]
];
var ps = panels();
var ws = [];
var next = Date.now();
var best = null;
var bestRev = -1;
var bestOnScreen = false;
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
)JS"_s;

QString localPath(const QString &location)
{
    const QUrl url = QUrl::fromUserInput(location, QString(), QUrl::AssumeLocalFile);
    return url.isLocalFile() ? url.toLocalFile() : QString();
}

// Escape U+2028/U+2029 so compact JSON is safe to embed inside QJSEngine scripts.
QString jsJsonLiteral(const QJsonDocument &doc)
{
    QString json = QString::fromUtf8(doc.toJson(QJsonDocument::Compact));
    json.replace(QChar(0x2028), u"\\u2028"_s).replace(QChar(0x2029), u"\\u2029"_s);
    return json;
}

// Waits MS without taking user input, as evaluateShellScript waits for the shell.
void waitWithoutInput(int ms)
{
    QEventLoop loop;
    QTimer::singleShot(ms, &loop, &QEventLoop::quit);
    loop.exec(QEventLoop::ExcludeUserInputEvents);
}

// A whole number that fits an int.
bool wholeNumber(const QJsonValue &value, int *number)
{
    const double d = value.toDouble();
    if (!value.isDouble() || std::floor(d) != d || d < std::numeric_limits<int>::min() || d > std::numeric_limits<int>::max()) {
        return false;
    }
    *number = int(d);
    return true;
}
bool wholeNumber(const QJsonValue &value)
{
    int number = 0;
    return wholeNumber(value, &number);
}

// Read a regular non-symlink file bounded to maxBytes. Refuses symlinks, FIFOs, devices and dirs.
QString readRegularFileBounded(const QString &path, qint64 maxBytes, QByteArray *out, bool *tooLarge = nullptr)
{
    if (tooLarge) {
        *tooLarge = false;
    }
    if (path.isEmpty()) {
        return i18nc("@info reason", "it is not a local file");
    }
    const QByteArray encoded = QFile::encodeName(path);
    const int fd = ::open(encoded.constData(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        const int err = errno;
        if (err == ELOOP) {
            return i18nc("@info reason", "symbolic links are not supported");
        }
        return QString::fromLocal8Bit(std::strerror(err));
    }
    struct stat st{};
    if (::fstat(fd, &st) != 0) {
        const int err = errno;
        ::close(fd);
        return QString::fromLocal8Bit(std::strerror(err));
    }
    if (!S_ISREG(st.st_mode)) {
        ::close(fd);
        return i18nc("@info reason", "it is not a regular file");
    }
    QByteArray data;
    const qint64 limit = maxBytes + 1;
    char buf[65536];
    while (data.size() < limit) {
        const qint64 want = std::min<qint64>(sizeof(buf), limit - data.size());
        const ssize_t got = ::read(fd, buf, size_t(want));
        if (got < 0) {
            if (errno == EINTR) {
                continue;
            }
            const int err = errno;
            ::close(fd);
            return QString::fromLocal8Bit(std::strerror(err));
        }
        if (got == 0) {
            break;
        }
        data.append(buf, qsizetype(got));
    }
    ::close(fd);
    if (data.size() > maxBytes) {
        if (tooLarge) {
            *tooLarge = true;
        }
        return i18nc("@info reason", "it is not a Plasma Fusion settings file");
    }
    *out = std::move(data);
    return {};
}

// Refuse writing through a symlink or onto a non-regular file (FIFO, socket, device, directory).
QString checkWritableTarget(const QString &path)
{
    const QByteArray encoded = QFile::encodeName(path);
    struct stat st{};
    if (::lstat(encoded.constData(), &st) != 0) {
        if (errno == ENOENT) {
            return {};
        }
        return QString::fromLocal8Bit(std::strerror(errno));
    }
    if (S_ISLNK(st.st_mode)) {
        return i18nc("@info reason", "symbolic links are not supported");
    }
    if (!S_ISREG(st.st_mode)) {
        return i18nc("@info reason", "it is not a regular file");
    }
    return {};
}

// Whether CONFIG (valid, of a panel when PANEL is set) holds a key export-layout.js leaves out.
bool reservedKeys(const QJsonValue &config, bool panel)
{
    static const QStringList skip = {u"debugAction"_s,
                                     u"debugPointerX"_s,
                                     u"debugHoverIndex"_s,
                                     u"splitRequest"_s,
                                     u"activateRequest"_s,
                                     u"openRequest"_s,
                                     u"pairRequest"_s,
                                     u"keepRequest"_s,
                                     u"pinRequest"_s,
                                     u"powerTier"_s,
                                     u"presentationHideIcons"_s,
                                     u"AppletOrder"_s,
                                     u"ItemsGeometries"_s,
                                     u"SystrayContainmentId"_s};
    static const QStringList rootSkip = {u"activityId"_s, u"plugin"_s, u"location"_s, u"formfactor"_s, u"lastScreen"_s};
    static const QStringList panelMarks = {u"everyScreenCopy"_s, u"standInFor"_s};
    for (const QJsonValue &value : config.toArray()) {
        const QJsonObject group = value.toObject();
        QStringList path;
        for (const QJsonValue &name : group.value(u"group"_s).toArray()) {
            path << name.toString();
        }
        if (path.contains(u"Applets"_s)) {
            return true;
        }
        const QJsonObject keys = group.value(u"keys"_s).toObject();
        for (auto it = keys.constBegin(); it != keys.constEnd(); ++it) {
            if (skip.contains(it.key()) || (path.isEmpty() && rootSkip.contains(it.key()))
                || (panel && path == QStringList{u"PlasmaFusion"_s} && panelMarks.contains(it.key()))) {
                return true;
            }
        }
    }
    return false;
}

// A list of configuration groups (export-layout.js's GROUP), or none.
bool validConfig(const QJsonValue &config)
{
    if (config.isUndefined()) {
        return true;
    }
    if (!config.isArray()) {
        return false;
    }
    for (const QJsonValue &value : config.toArray()) {
        const QJsonObject group = value.toObject();
        if (!value.isObject() || !group.value(u"group"_s).isArray() || !group.value(u"keys"_s).isObject()) {
            return false;
        }
        for (const QJsonValue &name : group.value(u"group"_s).toArray()) {
            if (!name.isString() || name.toString().isEmpty()) {
                return false;
            }
        }
        for (const QJsonValue &text : group.value(u"keys"_s).toObject()) {
            if (!text.isString()) {
                return false;
            }
        }
    }
    return true;
}

// Why LAYOUT is not a layout import-layout.js takes, or "" when it is one.
QString layoutProblem(const QJsonObject &layout)
{
    int version = 0;
    if (!wholeNumber(layout.value(u"version"_s), &version) || version != 1) {
        return i18nc("@info reason", "its panels are of another version");
    }
    const QJsonValue panels = layout.value(u"panels"_s);
    if (!panels.isArray() || panels.toArray().isEmpty()) {
        return i18nc("@info reason", "it has no panels");
    }
    static const QStringList locations = {u"top"_s, u"bottom"_s, u"left"_s, u"right"_s};
    static const QHash<QString, QStringList> choices = {
        {u"lengthMode"_s, {u"fill"_s, u"fit"_s, u"custom"_s}},
        {u"alignment"_s, {u"left"_s, u"center"_s, u"right"_s}},
        {u"hiding"_s, {u"none"_s, u"autohide"_s, u"dodgewindows"_s, u"windowsgobelow"_s}},
        {u"opacity"_s, {u"adaptive"_s, u"opaque"_s, u"translucent"_s}},
    };
    for (const QJsonValue &value : panels.toArray()) {
        const QJsonObject panel = value.toObject();
        bool complete = value.isObject() && wholeNumber(panel.value(u"screen"_s)) && locations.contains(panel.value(u"location"_s).toString())
            && wholeNumber(panel.value(u"height"_s)) && panel.value(u"height"_s).toInt() > 0 && panel.value(u"floating"_s).isBool()
            && panel.value(u"floatingApplets"_s).isBool() && panel.value(u"widgets"_s).isArray() && validConfig(panel.value(u"config"_s));
        for (auto it = choices.cbegin(); it != choices.cend(); ++it) {
            complete = complete && it.value().contains(panel.value(it.key()).toString());
        }
        if (panel.value(u"lengthMode"_s).toString() == u"custom") {
            for (const QString &length : {u"offset"_s, u"length"_s, u"minimumLength"_s, u"maximumLength"_s}) {
                complete = complete && wholeNumber(panel.value(length));
            }
        }
        for (const QJsonValue &entry : panel.value(u"widgets"_s).toArray()) {
            const QJsonObject widget = entry.toObject();
            complete = complete && entry.isObject() && !widget.value(u"type"_s).toString().isEmpty()
                && (widget.value(u"shortcut"_s).isUndefined() || widget.value(u"shortcut"_s).isString()) && validConfig(widget.value(u"config"_s));
        }
        if (!complete) {
            return i18nc("@info reason", "a panel in it is not complete");
        }
        bool reserved = reservedKeys(panel.value(u"config"_s), true);
        for (const QJsonValue &entry : panel.value(u"widgets"_s).toArray()) {
            reserved = reserved || reservedKeys(entry.toObject().value(u"config"_s), false);
        }
        if (reserved) {
            return i18nc("@info reason", "a panel in it holds settings a settings file does not carry");
        }
    }
    return {};
}

// ---------- Allowlisted shortcuts validation / export / import ----------

bool isManagedShortcut(const QString &component, const QString &action)
{
    for (const ShortcutActionSpec &spec : managedShortcuts()) {
        if (spec.component == component && spec.action == action) {
            return true;
        }
    }
    return false;
}

QString shortcutsProblem(const QJsonValue &value)
{
    if (!value.isArray()) {
        return i18nc("@info reason", "its shortcuts list is invalid");
    }
    const QJsonArray arr = value.toArray();
    if (arr.size() > managedShortcuts().size()) {
        return i18nc("@info reason", "it contains too many shortcuts");
    }
    QSet<QString> seen;
    for (const QJsonValue &entryVal : arr) {
        if (!entryVal.isObject()) {
            return i18nc("@info reason", "a shortcut entry is invalid");
        }
        const QJsonObject entry = entryVal.toObject();
        for (auto it = entry.constBegin(); it != entry.constEnd(); ++it) {
            if (it.key() != u"component"_s && it.key() != u"action"_s && it.key() != u"keys"_s) {
                return i18nc("@info reason", "a shortcut entry has unsupported keys");
            }
        }
        if (!entry.value(u"component"_s).isString() || !entry.value(u"action"_s).isString() || !entry.value(u"keys"_s).isArray()) {
            return i18nc("@info reason", "a shortcut entry is incomplete");
        }
        const QString comp = entry.value(u"component"_s).toString();
        const QString act = entry.value(u"action"_s).toString();
        if (!isManagedShortcut(comp, act)) {
            return i18nc("@info reason", "it includes a shortcut that Plasma Fusion does not manage");
        }
        const QString id = comp + u'\0' + act;
        if (seen.contains(id)) {
            return i18nc("@info reason", "it lists the same shortcut twice");
        }
        seen.insert(id);
        const QJsonArray keys = entry.value(u"keys"_s).toArray();
        if (keys.size() > s_maxShortcutBindings) {
            return i18nc("@info reason", "a shortcut entry has too many key bindings");
        }
        for (const QJsonValue &kv : keys) {
            if (!kv.isString() || parseSingleShortcutKey(kv.toString()) <= 0) {
                return i18nc("@info reason", "a shortcut entry contains an invalid key sequence");
            }
        }
    }
    return {};
}

QJsonArray exportShortcutsSection(bool *incomplete = nullptr)
{
    if (incomplete) {
        *incomplete = false;
    }
    QJsonArray out;
    if (!kgaAvailable()) {
        if (incomplete) {
            *incomplete = true;
        }
        return out;
    }
    QHash<QString, QSet<QString>> compNamesCache;
    QSet<QString> failedComponents;
    for (const ShortcutActionSpec &spec : managedShortcuts()) {
        if (failedComponents.contains(spec.component)) {
            continue;
        }
        if (!compNamesCache.contains(spec.component)) {
            bool namesOk = false;
            const QStringList names = kgaComponentShortcutNames(spec.component, &namesOk);
            if (!namesOk) {
                failedComponents.insert(spec.component);
                if (incomplete) {
                    *incomplete = true;
                }
                continue;
            }
            compNamesCache.insert(spec.component, QSet<QString>(names.cbegin(), names.cend()));
        }
        if (!compNamesCache.value(spec.component).contains(spec.action)) {
            continue;
        }
        bool ok = false;
        bool hasUnsupported = false;
        const QList<int> codes = kgaShortcutKeys(spec.component, spec.action, &ok, &hasUnsupported);
        if (!ok) {
            if (incomplete) {
                *incomplete = true;
            }
            continue;
        }
        if (hasUnsupported || codes.size() > s_maxShortcutBindings) {
            continue;
        }
        QJsonArray keyList;
        bool lossless = true;
        for (const int code : codes) {
            const QString label = formatSingleShortcutKey(code);
            if (label.isEmpty() || parseSingleShortcutKey(label) != code) {
                lossless = false;
                break;
            }
            keyList.append(label);
        }
        if (!lossless) {
            continue;
        }
        out.append(QJsonObject{
            {u"component"_s, spec.component},
            {u"action"_s, spec.action},
            {u"keys"_s, keyList},
        });
    }
    return out;
}

void importShortcutsSection(const QJsonArray &shortcuts, QStringList *notes, int adoptedPreset = 0)
{
    if (shortcuts.isEmpty()) {
        return;
    }
    if (!kgaAvailable()) {
        notes->append(i18nc("@info", "Global shortcuts service is not running, so shortcuts were skipped."));
        return;
    }
    struct ParsedEntry {
        QString component;
        QString action;
        QList<int> current;
        bool currentHasUnsupported = false;
        QList<int> target;
    };
    QHash<QString, QSet<QString>> compNamesCache;
    QSet<QString> failedComponents;
    QList<ParsedEntry> entries;
    QStringList failedActions;
    QStringList skippedMultiChord;
    QStringList rollbackFailedActions;
    int skippedUnregistered = 0;

    for (const QJsonValue &entryVal : shortcuts) {
        const QJsonObject entry = entryVal.toObject();
        const QString comp = entry.value(u"component"_s).toString();
        const QString act = entry.value(u"action"_s).toString();
        if (!isManagedShortcut(comp, act)) {
            continue;
        }
        if (!compNamesCache.contains(comp) && !failedComponents.contains(comp)) {
            bool namesOk = false;
            const QStringList names = kgaComponentShortcutNames(comp, &namesOk);
            if (namesOk) {
                compNamesCache.insert(comp, QSet<QString>(names.cbegin(), names.cend()));
            } else {
                failedComponents.insert(comp);
            }
        }
        if (failedComponents.contains(comp)) {
            failedActions.append(comp + u" / "_s + act);
            continue;
        }
        if (!compNamesCache.value(comp).contains(act)) {
            ++skippedUnregistered;
            continue;
        }
        QList<int> target;
        for (const QJsonValue &kv : entry.value(u"keys"_s).toArray()) {
            const int code = parseSingleShortcutKey(kv.toString());
            if (code > 0 && !target.contains(code)) {
                target.append(code);
            }
        }
        bool curOk = false;
        bool curHasUnsupported = false;
        const QList<int> current = kgaShortcutKeys(comp, act, &curOk, &curHasUnsupported);
        if (!curOk) {
            failedActions.append(comp + u" / "_s + act);
            continue;
        }
        if (curHasUnsupported && !target.isEmpty()) {
            // Multi-chord bindings cannot be restored losslessly on rollback; preserve them on replacement.
            skippedMultiChord.append(comp + u" / "_s + act);
            continue;
        }
        entries.append(ParsedEntry{comp, act, current, curHasUnsupported, target});
    }

    const auto sortedCopy = [](QList<int> list) {
        std::sort(list.begin(), list.end());
        return list;
    };
    const auto writeAndVerify = [&sortedCopy](const QString &comp, const QString &act, const QList<int> &expected) {
        if (!kgaSetForeignShortcutKeys(comp, act, expected)) {
            return false;
        }
        bool readOk = false;
        bool hasMulti = false;
        const QList<int> after = kgaShortcutKeys(comp, act, &readOk, &hasMulti);
        return readOk && !hasMulti && sortedCopy(after) == sortedCopy(expected);
    };

    // Preflight conflicts to a fixed point before mutating any binding, so an entry blocked by an
    // external holder (or a transitive dependency on a blocked entry) never loses its existing key.
    QList<bool> accepted(entries.size(), false);
    QHash<int, QList<ShortcutHolder>> holdersByCode;
    QSet<int> failedHolderLookups;
    for (qsizetype i = 0; i < entries.size(); ++i) {
        if (!entries.at(i).currentHasUnsupported && sortedCopy(entries.at(i).current) == sortedCopy(entries.at(i).target)) {
            continue;
        }
        accepted[i] = true;
        for (const int code : entries.at(i).target) {
            if (!holdersByCode.contains(code) && !failedHolderLookups.contains(code)) {
                bool hOk = false;
                const QList<ShortcutHolder> holders = kgaGlobalShortcutsByKey(code, &hOk);
                if (hOk) {
                    holdersByCode.insert(code, holders);
                } else {
                    failedHolderLookups.insert(code);
                }
            }
        }
    }

    const auto runPhaseA = [&](QList<bool> &acc, QHash<qsizetype, QString> &conf, QSet<qsizetype> &failIdx) {
        while (true) {
            QHash<int, QSet<QString>> releasedBy;
            for (qsizetype i = 0; i < entries.size(); ++i) {
                if (!acc.at(i)) {
                    continue;
                }
                const ParsedEntry &e = entries.at(i);
                const QString ownerKey = e.component + u'\0' + e.action;
                for (const int oldCode : e.current) {
                    if (!e.target.contains(oldCode)) {
                        releasedBy[oldCode].insert(ownerKey);
                    }
                }
            }
            bool phaseAChanged = false;
            for (qsizetype i = 0; i < entries.size(); ++i) {
                if (!acc.at(i) || entries.at(i).target.isEmpty()) {
                    continue;
                }
                const ParsedEntry &e = entries.at(i);
                bool lookupFailed = false;
                QString conflict;
                for (const int code : e.target) {
                    if (failedHolderLookups.contains(code)) {
                        lookupFailed = true;
                        break;
                    }
                    const QSet<QString> released = releasedBy.value(code);
                    for (const ShortcutHolder &h : holdersByCode.value(code)) {
                        if (h.component == e.component && h.action == e.action) {
                            continue;
                        }
                        if (released.contains(h.component + u'\0' + h.action)) {
                            continue;
                        }
                        conflict =
                            i18nc("@item %1 shortcut key, %2 component, %3 action", "%1 (%2 / %3)", formatSingleShortcutKey(code), h.component, h.action);
                        break;
                    }
                    if (!conflict.isEmpty()) {
                        break;
                    }
                }
                if (lookupFailed) {
                    acc[i] = false;
                    failIdx.insert(i);
                    phaseAChanged = true;
                } else if (!conflict.isEmpty()) {
                    acc[i] = false;
                    conf.insert(i, conflict);
                    phaseAChanged = true;
                }
            }
            if (!phaseAChanged) {
                break;
            }
        }
    };

    QHash<qsizetype, QString> conflictByIndex;
    QSet<qsizetype> failedLookupIdx;
    runPhaseA(accepted, conflictByIndex, failedLookupIdx);
    while (true) {
        // Phase B: resolve duplicate target claims among entries surviving Phase A.
        // If rejecting a later claimant causes the earlier claimant to fail Phase A
        // (because the earlier claimant depended on keys the later one would release),
        // reject the earlier claimant instead so the viable competing entry is reconsidered.
        QHash<int, qsizetype> claimedByIdx;
        qsizetype winnerIdx = -1;
        qsizetype loserIdx = -1;
        QString claimConflict;
        for (qsizetype i = 0; i < entries.size(); ++i) {
            if (!accepted.at(i) || entries.at(i).target.isEmpty()) {
                continue;
            }
            const ParsedEntry &e = entries.at(i);
            for (const int code : e.target) {
                if (claimedByIdx.contains(code)) {
                    winnerIdx = claimedByIdx.value(code);
                    loserIdx = i;
                    const ParsedEntry &w = entries.at(winnerIdx);
                    claimConflict =
                        i18nc("@item %1 shortcut key, %2 component, %3 action", "%1 (%2 / %3)", formatSingleShortcutKey(code), w.component, w.action);
                    break;
                }
            }
            if (loserIdx >= 0) {
                break;
            }
            for (const int code : e.target) {
                claimedByIdx.insert(code, i);
            }
        }
        if (loserIdx < 0) {
            break;
        }
        QList<bool> tryDropLoser = accepted;
        QHash<qsizetype, QString> tryConflicts = conflictByIndex;
        QSet<qsizetype> tryFailed = failedLookupIdx;
        tryDropLoser[loserIdx] = false;
        tryConflicts.insert(loserIdx, claimConflict);
        runPhaseA(tryDropLoser, tryConflicts, tryFailed);
        if (tryDropLoser.at(winnerIdx)) {
            accepted = std::move(tryDropLoser);
            conflictByIndex = std::move(tryConflicts);
            failedLookupIdx = std::move(tryFailed);
        } else {
            accepted[winnerIdx] = false;
            if (tryFailed.contains(winnerIdx)) {
                failedLookupIdx.insert(winnerIdx);
            } else if (tryConflicts.contains(winnerIdx)) {
                conflictByIndex.insert(winnerIdx, tryConflicts.value(winnerIdx));
            } else {
                const ParsedEntry &l = entries.at(loserIdx);
                conflictByIndex.insert(winnerIdx, i18nc("@item %1 component, %2 action", "conflicts with %1 / %2", l.component, l.action));
            }
            runPhaseA(accepted, conflictByIndex, failedLookupIdx);
        }
    }

    QStringList conflictNotes;
    for (qsizetype i = 0; i < entries.size(); ++i) {
        if (failedLookupIdx.contains(i)) {
            failedActions.append(entries.at(i).component + u" / "_s + entries.at(i).action);
        } else if (conflictByIndex.contains(i)) {
            conflictNotes.append(conflictByIndex.value(i));
        }
    }

    QStringList adoptedPresetActions;
    const auto recordAdoptedIfPresetMatch = [&](const ParsedEntry &e) {
        if (adoptedPreset > 0 && e.component == u"kwin"_s && e.target.size() == 1) {
            const int presetCode = parseSingleShortcutKey(tilingPresetKeyForAction(adoptedPreset, e.action));
            if (presetCode > 0 && e.target.constFirst() == presetCode && !adoptedPresetActions.contains(e.action)) {
                adoptedPresetActions.append(e.action);
            }
        }
    };

    // Pass 1: release keys dropped by accepted entries so intra-profile transfers succeed.
    QList<bool> releasedInPass1(entries.size(), false);
    QList<QList<int>> pass1Kept(entries.size());
    for (qsizetype i = 0; i < entries.size(); ++i) {
        pass1Kept[i] = entries.at(i).current;
        if (!accepted.at(i)) {
            continue;
        }
        const ParsedEntry &e = entries.at(i);
        bool dropsAny = false;
        QList<int> kept;
        for (const int code : e.current) {
            if (e.target.contains(code)) {
                kept.append(code);
            } else {
                dropsAny = true;
            }
        }
        if ((e.currentHasUnsupported && e.target.isEmpty()) || (dropsAny && kept != e.current)) {
            if (writeAndVerify(e.component, e.action, kept)) {
                releasedInPass1[i] = true;
                pass1Kept[i] = kept;
                if (sortedCopy(kept) == sortedCopy(e.target)) {
                    accepted[i] = false;
                    recordAdoptedIfPresetMatch(e);
                }
            } else {
                accepted[i] = false;
                failedActions.append(e.component + u" / "_s + e.action);
                if (!e.currentHasUnsupported && !writeAndVerify(e.component, e.action, e.current)) {
                    rollbackFailedActions.append(e.component + u" / "_s + e.action);
                }
            }
        }
    }

    // Pass 2: bind target keys for accepted entries, rolling back any dependent earlier Pass 2
    // transfers before restoring original keys so failed transfers never leave duplicate owners.
    QList<bool> appliedInPass2(entries.size(), false);
    const auto rollbackDependentGroup = [&](qsizetype failIdx, bool restoreFailSelf) {
        if (!restoreFailSelf) {
            return;
        }
        QSet<qsizetype> group;
        group.insert(failIdx);
        QSet<int> neededKeys;
        for (const int code : entries.at(failIdx).current) {
            neededKeys.insert(code);
        }
        bool expanded = true;
        while (expanded) {
            expanded = false;
            for (qsizetype j = 0; j < entries.size(); ++j) {
                if (!appliedInPass2.at(j) || group.contains(j)) {
                    continue;
                }
                bool sharesKey = false;
                for (const int code : entries.at(j).target) {
                    if (neededKeys.contains(code)) {
                        sharesKey = true;
                        break;
                    }
                }
                if (sharesKey) {
                    group.insert(j);
                    for (const int oldCode : entries.at(j).current) {
                        neededKeys.insert(oldCode);
                    }
                    expanded = true;
                }
            }
        }
        // Phase R1: release keys acquired in Pass 2 by dependent entries before restoring original owners.
        QSet<int> stuckKeys;
        QSet<qsizetype> releasedGroupMembers;
        for (qsizetype j = 0; j < entries.size(); ++j) {
            if (!group.contains(j) || !appliedInPass2.at(j)) {
                continue;
            }
            const ParsedEntry &dep = entries.at(j);
            const QList<int> releaseTo = releasedInPass1.at(j) ? pass1Kept.at(j) : dep.current;
            if (writeAndVerify(dep.component, dep.action, releaseTo)) {
                appliedInPass2[j] = false;
                if (dep.component == u"kwin"_s) {
                    adoptedPresetActions.removeAll(dep.action);
                }
                const QString depLabel = dep.component + u" / "_s + dep.action;
                if (!failedActions.contains(depLabel)) {
                    failedActions.append(depLabel);
                }
                releasedGroupMembers.insert(j);
            } else {
                const QString depLabel = dep.component + u" / "_s + dep.action;
                if (!rollbackFailedActions.contains(depLabel)) {
                    rollbackFailedActions.append(depLabel);
                }
                for (const int code : dep.target) {
                    stuckKeys.insert(code);
                }
            }
        }
        // Phase R2: restore original bindings for failIdx and any dependent member that released keys in Pass 1.
        for (qsizetype m = 0; m < entries.size(); ++m) {
            if (!group.contains(m)) {
                continue;
            }
            if (m != failIdx && (!releasedInPass1.at(m) || !releasedGroupMembers.contains(m))) {
                continue;
            }
            const ParsedEntry &orig = entries.at(m);
            bool blockedByStuck = false;
            for (const int code : orig.current) {
                if (stuckKeys.contains(code)) {
                    blockedByStuck = true;
                    break;
                }
            }
            const QString origLabel = orig.component + u" / "_s + orig.action;
            if (blockedByStuck || !writeAndVerify(orig.component, orig.action, orig.current)) {
                if (!rollbackFailedActions.contains(origLabel)) {
                    rollbackFailedActions.append(origLabel);
                }
            }
        }
    };

    for (qsizetype i = 0; i < entries.size(); ++i) {
        if (!accepted.at(i)) {
            continue;
        }
        const ParsedEntry &e = entries.at(i);
        if (e.target.isEmpty()) {
            continue;
        }
        bool curOk = false;
        bool curHasMulti = false;
        const QList<int> currentNow = kgaShortcutKeys(e.component, e.action, &curOk, &curHasMulti);
        if (curOk && !curHasMulti && sortedCopy(currentNow) == sortedCopy(e.target)) {
            continue;
        }
        bool lookupFailed = false;
        QString conflict;
        for (const int code : e.target) {
            bool hOk = false;
            const QList<ShortcutHolder> holders = kgaGlobalShortcutsByKey(code, &hOk);
            if (!hOk) {
                lookupFailed = true;
                break;
            }
            for (const ShortcutHolder &h : holders) {
                if (h.component == e.component && h.action == e.action) {
                    continue;
                }
                conflict = i18nc("@item %1 shortcut key, %2 component, %3 action", "%1 (%2 / %3)", formatSingleShortcutKey(code), h.component, h.action);
                break;
            }
            if (!conflict.isEmpty()) {
                break;
            }
        }
        if (lookupFailed) {
            failedActions.append(e.component + u" / "_s + e.action);
            rollbackDependentGroup(i, releasedInPass1.at(i));
            continue;
        }
        if (!conflict.isEmpty()) {
            conflictNotes.append(conflict);
            rollbackDependentGroup(i, releasedInPass1.at(i));
            continue;
        }
        if (!writeAndVerify(e.component, e.action, e.target)) {
            failedActions.append(e.component + u" / "_s + e.action);
            // Restore original binding (including empty ones) and undo any dependent earlier transfer.
            rollbackDependentGroup(i, true);
        } else {
            appliedInPass2[i] = true;
            recordAdoptedIfPresetMatch(e);
        }
    }

    if (!adoptedPresetActions.isEmpty()) {
        KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
        fusion->reparseConfiguration();
        KConfigGroup shortcutsGroup(fusion, s_shortcutsConfigGroup);
        if (tilingPresetFromName(shortcutsGroup.readEntry(s_tilingPresetKey, QString())) == adoptedPreset) {
            QStringList owned = shortcutsGroup.readEntry(s_tilingPresetOwnedKey, QStringList());
            bool added = false;
            for (const QString &act : adoptedPresetActions) {
                if (!owned.contains(act)) {
                    owned.append(act);
                    added = true;
                }
            }
            if (added) {
                shortcutsGroup.writeEntry(s_tilingPresetOwnedKey, owned, KConfig::Notify);
                if (!fusion->sync()) {
                    notes->append(i18nc("@info",
                                        "Imported tiling preset shortcut ownership could not be saved; switching the tiling preset to Off may leave imported "
                                        "shortcuts active."));
                }
            }
        }
    }

    if (!conflictNotes.isEmpty()) {
        notes->append(i18nc("@info %1 list of shortcut conflicts", "Some shortcuts were skipped due to conflicts: %1.", conflictNotes.join(u"; "_s)));
    }
    if (!skippedMultiChord.isEmpty()) {
        notes->append(i18nc("@info %1 list of actions", "Some shortcuts use multi-chord bindings and were kept as-is: %1.", skippedMultiChord.join(u"; "_s)));
    }
    if (!failedActions.isEmpty()) {
        notes->append(i18nc("@info %1 list of actions", "Some shortcuts could not be updated: %1.", failedActions.join(u"; "_s)));
    }
    if (!rollbackFailedActions.isEmpty()) {
        notes->append(
            i18nc("@info %1 list of actions", "Previous bindings could not be restored after shortcut errors: %1.", rollbackFailedActions.join(u"; "_s)));
    }
    if (skippedUnregistered > 0) {
        notes->append(i18ncp("@info",
                             "1 shortcut in the file is not registered on this computer and was skipped.",
                             "%1 shortcuts in the file are not registered on this computer and were skipped.",
                             skippedUnregistered));
    }
}

// ---------- App Pairs validation / export / import ----------

bool validAppId(const QString &value)
{
    static const QRegularExpression appIdRe(u"^[A-Za-z0-9._-]+\\.desktop$"_s);
    return !value.isEmpty() && !value.startsWith(u'.') && !value.contains(u".."_s) && appIdRe.match(value).hasMatch();
}

bool snapPairShare(const QJsonValue &val, double *snapped)
{
    if (!val.isDouble()) {
        return false;
    }
    const double d = val.toDouble();
    if (!std::isfinite(d) || d <= 0.0 || d >= 1.0) {
        return false;
    }
    if (d < 0.4167) {
        *snapped = 0.3333;
    } else if (d > 0.5833) {
        *snapped = 0.6667;
    } else {
        *snapped = 0.5;
    }
    return true;
}

QString desktopEntryKey(const QString &path, const QString &key)
{
    QByteArray raw;
    if (!readRegularFileBounded(path, 65536, &raw).isEmpty()) {
        return {};
    }
    const QString text = QString::fromUtf8(raw);
    QString group;
    const QString prefix = key + u'=';
    for (const QString &line : text.split(u'\n')) {
        const QString trimmed = line.trimmed();
        if (trimmed.startsWith(u'[')) {
            group = trimmed;
            continue;
        }
        if (group == u"[Desktop Entry]"_s && trimmed.startsWith(prefix)) {
            return trimmed.mid(prefix.size()).trimmed();
        }
    }
    return {};
}

QString lookupAppName(const QString &appId)
{
    for (const QString &dir : QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation)) {
        const QString cand = dir + u'/' + appId;
        QFile f(cand);
        if (!QFileInfo(cand).isFile() || !f.open(QIODevice::ReadOnly)) {
            continue;
        }
        const QString text = QString::fromUtf8(f.read(65536));
        QString group;
        for (const QString &line : text.split(u'\n')) {
            const QString trimmed = line.trimmed();
            if (trimmed.startsWith(u'[')) {
                group = trimmed;
                continue;
            }
            if (group == u"[Desktop Entry]"_s && trimmed.startsWith(u"Name="_s)) {
                QString name = trimmed.mid(5).trimmed();
                name.replace(u'\r', u' ').replace(u'\n', u' ');
                name = name.trimmed();
                if (!name.isEmpty()) {
                    return name;
                }
            }
        }
    }
    return appId.chopped(8); // strip ".desktop"
}

QString resolveAppPairHelper()
{
    const QStringList candidates = {
        QDir::homePath() + u"/.local/libexec/plasma-fusion/plasma-fusion-app-pair"_s,
        u"/usr/local/libexec/plasma-fusion/plasma-fusion-app-pair"_s,
        u"/usr/libexec/plasma-fusion/plasma-fusion-app-pair"_s,
        u"/usr/lib/plasma-fusion/plasma-fusion-app-pair"_s,
        u"/run/current-system/sw/libexec/plasma-fusion/plasma-fusion-app-pair"_s,
        QStandardPaths::findExecutable(u"plasma-fusion-app-pair"_s),
    };
    for (const QString &cand : candidates) {
        if (cand.isEmpty() || !QDir::isAbsolutePath(cand)) {
            continue;
        }
        const QFileInfo info(cand);
        if (!info.isFile() || !info.isExecutable()) {
            continue;
        }
        const QString abs = info.absoluteFilePath();
        bool safe = true;
        for (const QChar c : abs) {
            if (c == u'"' || c == u'`' || c == u'$' || c == u'\\' || c == u'%' || c == u'\n' || c == u'\r') {
                safe = false;
                break;
            }
        }
        if (safe) {
            return abs;
        }
    }
    return {};
}

bool validPairDesktopId(const QString &value)
{
    static const QRegularExpression pairFileRe(u"^org\\.plasmafusion\\.pair-[0-9A-Za-z]{1,64}\\.desktop$"_s);
    return pairFileRe.match(value).hasMatch();
}

QJsonArray exportAppPairsSection(bool *tooMany = nullptr)
{
    if (tooMany) {
        *tooMany = false;
    }
    QJsonArray out;
    const QString appsDirPath = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + u"/applications"_s;
    const QDir appsDir(appsDirPath);
    if (!appsDir.exists()) {
        return out;
    }
    const QStringList entries = appsDir.entryList(QDir::Files | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &name : entries) {
        if (!validPairDesktopId(name)) {
            continue;
        }
        const QString full = appsDir.filePath(name);
        if (QFileInfo(full).isSymLink()) {
            continue;
        }
        const QString left = desktopEntryKey(full, u"X-PlasmaFusion-PairLeft"_s);
        const QString right = desktopEntryKey(full, u"X-PlasmaFusion-PairRight"_s);
        if (!validAppId(left) || !validAppId(right) || left == right) {
            continue;
        }
        bool okDouble = false;
        const QString rawShare = desktopEntryKey(full, u"X-PlasmaFusion-PairShare"_s);
        const double parsed = rawShare.isEmpty() ? 0.5 : rawShare.toDouble(&okDouble);
        double share = 0.5;
        if (!snapPairShare(QJsonValue(okDouble || rawShare.isEmpty() ? parsed : 0.5), &share)) {
            continue;
        }
        if (out.size() >= s_appPairsMax) {
            if (tooMany) {
                *tooMany = true;
            }
            break;
        }
        out.append(QJsonObject{{u"id"_s, name}, {u"left"_s, left}, {u"right"_s, right}, {u"share"_s, share}});
    }
    return out;
}

QString appPairsProblem(const QJsonValue &value)
{
    if (!value.isArray()) {
        return i18nc("@info reason", "its app pairs list is invalid");
    }
    const QJsonArray arr = value.toArray();
    if (arr.size() > s_appPairsMax) {
        return i18nc("@info reason", "it contains too many app pairs");
    }
    QSet<QString> seenIds;
    for (const QJsonValue &entryVal : arr) {
        if (!entryVal.isObject()) {
            return i18nc("@info reason", "an app pair entry is invalid");
        }
        const QJsonObject entry = entryVal.toObject();
        for (auto it = entry.constBegin(); it != entry.constEnd(); ++it) {
            if (it.key() != u"id"_s && it.key() != u"left"_s && it.key() != u"right"_s && it.key() != u"share"_s) {
                return i18nc("@info reason", "an app pair entry has unsupported keys");
            }
        }
        if (entry.contains(u"id"_s)) {
            const QJsonValue idVal = entry.value(u"id"_s);
            const QString id = idVal.toString();
            if (!idVal.isString() || !validPairDesktopId(id) || seenIds.contains(id)) {
                return i18nc("@info reason", "an app pair entry has an invalid or duplicate desktop id");
            }
            seenIds.insert(id);
        }
        const QString left = entry.value(u"left"_s).toString();
        const QString right = entry.value(u"right"_s).toString();
        double share = 0.5;
        if (!entry.value(u"left"_s).isString() || !entry.value(u"right"_s).isString() || !validAppId(left) || !validAppId(right) || left == right
            || !snapPairShare(entry.value(u"share"_s), &share)) {
            return i18nc("@info reason", "an app pair entry is incomplete or invalid");
        }
    }
    return {};
}

QHash<QString, QString> importAppPairsSection(const QJsonArray &pairs, QStringList *notes, int *writtenOut = nullptr)
{
    if (writtenOut) {
        *writtenOut = 0;
    }
    QHash<QString, QString> idRemap;
    if (pairs.isEmpty()) {
        return idRemap;
    }
    const QString helper = resolveAppPairHelper();
    if (helper.isEmpty()) {
        notes->append(i18nc("@info", "The app-pair helper is not installed on this computer, so app pairs were skipped."));
        return idRemap;
    }
    const QString appsDirPath = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + u"/applications"_s;
    if (!QDir().mkpath(appsDirPath) || !QFileInfo(appsDirPath).isDir()) {
        notes->append(i18nc("@info %1 directory", "App pairs could not be written: could not create %1.", appsDirPath));
        return idRemap;
    }
    const QDir appsDir(appsDirPath);

    QHash<QString, QStringList> existingByPair;
    QHash<QString, QString> existingPairByName;
    for (const QString &name : appsDir.entryList(QDir::Files | QDir::NoDotAndDotDot, QDir::Name)) {
        if (!validPairDesktopId(name)) {
            continue;
        }
        const QString full = appsDir.filePath(name);
        if (QFileInfo(full).isSymLink()) {
            continue;
        }
        const QString left = desktopEntryKey(full, u"X-PlasmaFusion-PairLeft"_s);
        const QString right = desktopEntryKey(full, u"X-PlasmaFusion-PairRight"_s);
        if (!left.isEmpty() && !right.isEmpty()) {
            const QString key = left + u'\0' + right;
            existingPairByName.insert(name, key);
            existingByPair[key].append(name);
        }
    }

    QSet<QString> reservedExact;
    for (const QJsonValue &entryVal : pairs) {
        const QJsonObject entry = entryVal.toObject();
        const QString sourceId = entry.value(u"id"_s).toString();
        const QString left = entry.value(u"left"_s).toString();
        const QString right = entry.value(u"right"_s).toString();
        if (!sourceId.isEmpty() && existingPairByName.value(sourceId) == left + u'\0' + right) {
            reservedExact.insert(sourceId);
        }
    }

    QSet<QString> usedDests;
    const auto unusedExistingForPair = [&existingByPair, &usedDests, &reservedExact](const QString &pairKey) -> QString {
        const QStringList candidates = existingByPair.value(pairKey);
        for (const QString &cand : candidates) {
            if (!usedDests.contains(cand) && !reservedExact.contains(cand)) {
                return cand;
            }
        }
        return {};
    };

    QSet<QString> seenIdless;
    int written = 0;
    int failed = 0;
    for (const QJsonValue &entryVal : pairs) {
        const QJsonObject entry = entryVal.toObject();
        const QString sourceId = entry.value(u"id"_s).toString();
        const QString left = entry.value(u"left"_s).toString();
        const QString right = entry.value(u"right"_s).toString();
        double share = 0.5;
        if (!validAppId(left) || !validAppId(right) || left == right || !snapPairShare(entry.value(u"share"_s), &share)) {
            continue;
        }
        const QString pairKey = left + u'\0' + right;
        if (sourceId.isEmpty()) {
            if (seenIdless.contains(pairKey)) {
                continue;
            }
            seenIdless.insert(pairKey);
        }

        QString destName;
        if (!sourceId.isEmpty() && validPairDesktopId(sourceId)) {
            const QString cand = appsDir.filePath(sourceId);
            if (existingPairByName.value(sourceId) == pairKey && !usedDests.contains(sourceId)) {
                destName = sourceId;
            } else {
                const QString reusable = unusedExistingForPair(pairKey);
                if (!reusable.isEmpty()) {
                    destName = reusable;
                } else if (!existingPairByName.contains(sourceId) && !usedDests.contains(sourceId) && !QFileInfo::exists(cand)
                           && !QFileInfo(cand).isSymLink()) {
                    destName = sourceId;
                }
            }
        }
        if (destName.isEmpty()) {
            destName = unusedExistingForPair(pairKey);
        }
        if (destName.isEmpty()) {
            const QString digest = QString::fromLatin1(QCryptographicHash::hash((left + u'\0' + right).toUtf8(), QCryptographicHash::Sha256).toHex().left(12));
            QString cand = u"org.plasmafusion.pair-"_s + digest + u".desktop"_s;
            int suffix = 2;
            while (existingPairByName.contains(cand) || usedDests.contains(cand) || QFileInfo::exists(appsDir.filePath(cand))
                   || QFileInfo(appsDir.filePath(cand)).isSymLink()) {
                cand = u"org.plasmafusion.pair-"_s + digest + QString::number(suffix++) + u".desktop"_s;
            }
            destName = cand;
        }
        const QString dest = appsDir.filePath(destName);
        if (!checkWritableTarget(dest).isEmpty()) {
            ++failed;
            continue;
        }
        const QString shareStr = qFuzzyCompare(share, 0.5) ? u"0.5"_s : QString::number(share, 'f', 4);
        const QString content =
            u"[Desktop Entry]\n"
            "Type=Application\n"
            "Name=%1 \u00b7 %2\n"
            "Comment=App pair: opens both apps side by side\n"
            "Icon=view-split-left-right\n"
            "Exec=\"%3\" open %k\n"
            "NoDisplay=true\n"
            "StartupNotify=false\n"
            "X-PlasmaFusion-PairLeft=%4\n"
            "X-PlasmaFusion-PairRight=%5\n"
            "X-PlasmaFusion-PairShare=%6\n"_s.arg(lookupAppName(left), lookupAppName(right), helper, left, right, shareStr);
        QSaveFile out(dest);
        if (out.open(QIODevice::WriteOnly) && out.write(content.toUtf8()) >= 0 && checkWritableTarget(dest).isEmpty() && out.commit()) {
            ++written;
            usedDests.insert(destName);
            existingPairByName.insert(destName, pairKey);
            if (!sourceId.isEmpty() && sourceId != destName) {
                idRemap.insert(sourceId, destName);
            }
        } else {
            out.cancelWriting();
            ++failed;
        }
    }
    if (failed > 0) {
        notes->append(i18ncp("@info", "1 app pair could not be written.", "%1 app pairs could not be written.", failed));
    }
    if (writtenOut) {
        *writtenOut = written;
    }
    if (written > 0) {
        const QString sycoca = QStandardPaths::findExecutable(u"kbuildsycoca6"_s);
        if (!sycoca.isEmpty()) {
            QProcess::startDetached(sycoca, {});
        }
    }
    return idRemap;
}

// ---------- Named Workspace Sets validation / export / import ----------

QString workspaceSetStorePath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + u"/plasmafusion-workspacesets.json"_s;
}

QString workspaceSetStoreLockPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + u"/plasmafusion-workspacesets.lock"_s;
}

class WorkspaceSetStoreLock
{
public:
    WorkspaceSetStoreLock() = default;
    WorkspaceSetStoreLock(const WorkspaceSetStoreLock &) = delete;
    WorkspaceSetStoreLock &operator=(const WorkspaceSetStoreLock &) = delete;
    ~WorkspaceSetStoreLock()
    {
        if (m_fd >= 0) {
            ::flock(m_fd, LOCK_UN);
            ::close(m_fd);
        }
    }

    QString lock(const QString &lockPath)
    {
        const QString lockDir = QFileInfo(lockPath).absolutePath();
        if (!QDir().mkpath(lockDir)) {
            return i18nc("@info %1 directory", "could not create %1", lockDir);
        }
        const QString targetProblem = checkWritableTarget(lockPath);
        if (!targetProblem.isEmpty()) {
            return targetProblem;
        }
        const QByteArray encoded = QFile::encodeName(lockPath);
        const int fd = ::open(encoded.constData(), O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) {
            if (errno == ELOOP) {
                return i18nc("@info reason", "symbolic links are not supported");
            }
            return QString::fromLocal8Bit(std::strerror(errno));
        }
        struct stat st{};
        if (::fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
            ::close(fd);
            return i18nc("@info reason", "the lock path is not a regular file");
        }
        while (::flock(fd, LOCK_EX | LOCK_NB) != 0) {
            if (errno == EINTR) {
                continue;
            }
            const int err = errno;
            ::close(fd);
            if (err == EWOULDBLOCK) {
                return i18nc("@info reason", "the workspace sets file is busy; try again");
            }
            return QString::fromLocal8Bit(std::strerror(err));
        }
        m_fd = fd;
        return {};
    }

private:
    int m_fd = -1;
};

qsizetype unicodeCodepointCount(const QString &text)
{
    return text.toUcs4().size();
}

bool validWorkspaceSetId(const QString &value)
{
    static const QRegularExpression wsIdRe(u"^[a-z0-9][a-z0-9._-]{0,63}$"_s);
    return wsIdRe.match(value).hasMatch();
}

QString stripWorkspaceSetControlAndBidi(const QString &raw)
{
    QString out;
    out.reserve(raw.size());
    for (const QChar ch : raw) {
        const ushort u = ch.unicode();
        if (u <= 0x1F || (u >= 0x7F && u <= 0x9F) || u == 0x061C || u == 0x200E || u == 0x200F || (u >= 0x202A && u <= 0x202E)
            || (u >= 0x2066 && u <= 0x2069)) {
            continue;
        }
        out.append(ch);
    }
    return out.trimmed();
}

QString resolveWorkspaceSetHelper()
{
    const QStringList candidates = {
        QDir::homePath() + u"/.local/libexec/plasma-fusion/plasma-fusion-workspace-set"_s,
        u"/usr/local/libexec/plasma-fusion/plasma-fusion-workspace-set"_s,
        u"/usr/libexec/plasma-fusion/plasma-fusion-workspace-set"_s,
        u"/usr/lib/plasma-fusion/plasma-fusion-workspace-set"_s,
        u"/run/current-system/sw/libexec/plasma-fusion/plasma-fusion-workspace-set"_s,
        QStandardPaths::findExecutable(u"plasma-fusion-workspace-set"_s),
    };
    for (const QString &cand : candidates) {
        if (cand.isEmpty() || !QDir::isAbsolutePath(cand)) {
            continue;
        }
        const QFileInfo info(cand);
        if (!info.isFile() || !info.isExecutable()) {
            continue;
        }
        const QString abs = info.absoluteFilePath();
        bool safe = true;
        for (const QChar c : abs) {
            if (c == u'"' || c == u'`' || c == u'$' || c == u'\\' || c == u'%' || c == u'\n' || c == u'\r') {
                safe = false;
                break;
            }
        }
        if (safe) {
            return abs;
        }
    }
    return {};
}

bool validWsFraction(const QJsonValue &val, double lo, double hi, bool inclusiveHi, double *out)
{
    if (!val.isDouble()) {
        return false;
    }
    const double d = val.toDouble();
    if (!std::isfinite(d) || d < lo || (inclusiveHi ? d > hi : d >= hi)) {
        return false;
    }
    *out = d;
    return true;
}

QString workspaceSetsProblem(const QJsonValue &value, QJsonArray *normalizedOut = nullptr)
{
    if (!value.isArray()) {
        return i18nc("@info reason", "its workspace sets list is invalid");
    }
    const QJsonArray arr = value.toArray();
    if (arr.size() > s_workspaceSetsMax) {
        return i18nc("@info reason", "it contains too many workspace sets");
    }
    QJsonArray normalized;
    QSet<QString> seenIds;
    for (const QJsonValue &setVal : arr) {
        if (!setVal.isObject()) {
            return i18nc("@info reason", "a workspace set entry is invalid");
        }
        const QJsonObject entry = setVal.toObject();
        for (auto it = entry.constBegin(); it != entry.constEnd(); ++it) {
            if (it.key() != u"id"_s && it.key() != u"name"_s && it.key() != u"desktopEntry"_s && it.key() != u"apps"_s) {
                return i18nc("@info reason", "a workspace set entry has unsupported keys");
            }
        }
        if (!entry.value(u"id"_s).isString() || !entry.value(u"name"_s).isString() || !entry.value(u"apps"_s).isArray()) {
            return i18nc("@info reason", "a workspace set entry is incomplete or invalid");
        }
        const QString setId = entry.value(u"id"_s).toString();
        if (!validWorkspaceSetId(setId) || seenIds.contains(setId)) {
            return i18nc("@info reason", "a workspace set entry has an invalid or duplicate id");
        }
        seenIds.insert(setId);
        const QString name = stripWorkspaceSetControlAndBidi(entry.value(u"name"_s).toString());
        if (name.isEmpty() || unicodeCodepointCount(name) > s_workspaceSetNameMax) {
            return i18nc("@info reason", "a workspace set name is empty or too long");
        }
        bool desktopEntry = false;
        if (entry.contains(u"desktopEntry"_s)) {
            if (!entry.value(u"desktopEntry"_s).isBool()) {
                return i18nc("@info reason", "a workspace set desktopEntry flag is invalid");
            }
            desktopEntry = entry.value(u"desktopEntry"_s).toBool();
        }
        const QJsonArray rawApps = entry.value(u"apps"_s).toArray();
        if (rawApps.size() < s_workspaceSetAppsMin || rawApps.size() > s_workspaceSetAppsMax) {
            return i18nc("@info reason", "a workspace set has an invalid number of apps");
        }
        QJsonArray appsOut;
        for (const QJsonValue &appVal : rawApps) {
            if (!appVal.isObject()) {
                return i18nc("@info reason", "a workspace set app entry is invalid");
            }
            const QJsonObject app = appVal.toObject();
            for (auto it = app.constBegin(); it != app.constEnd(); ++it) {
                if (it.key() != u"desktopId"_s && it.key() != u"desktop"_s && it.key() != u"screen"_s && it.key() != u"x"_s && it.key() != u"y"_s
                    && it.key() != u"width"_s && it.key() != u"height"_s) {
                    return i18nc("@info reason", "a workspace set app entry has unsupported keys");
                }
            }
            const QString desktopId = app.value(u"desktopId"_s).toString();
            if (!app.value(u"desktopId"_s).isString() || !validAppId(desktopId)) {
                return i18nc("@info reason", "a workspace set app entry has an invalid desktop id");
            }
            int desktop = 0;
            if (!wholeNumber(app.value(u"desktop"_s), &desktop) || desktop < s_workspaceSetDesktopMin || desktop > s_workspaceSetDesktopMax) {
                return i18nc("@info reason", "a workspace set app entry has an invalid desktop number");
            }
            QString screen;
            if (app.contains(u"screen"_s)) {
                if (!app.value(u"screen"_s).isString()) {
                    return i18nc("@info reason", "a workspace set app entry has an invalid screen");
                }
                screen = stripWorkspaceSetControlAndBidi(app.value(u"screen"_s).toString());
                if (unicodeCodepointCount(screen) > s_workspaceSetScreenMax) {
                    return i18nc("@info reason", "a workspace set app entry screen name is too long");
                }
            }
            double x = 0.0;
            double y = 0.0;
            double width = 0.0;
            double height = 0.0;
            if (!validWsFraction(app.value(u"x"_s), 0.0, 1.0, false, &x) || !validWsFraction(app.value(u"y"_s), 0.0, 1.0, false, &y)
                || !validWsFraction(app.value(u"width"_s), 0.05, 1.0, true, &width) || !validWsFraction(app.value(u"height"_s), 0.05, 1.0, true, &height)
                || (x + width > 1.001) || (y + height > 1.001)) {
                return i18nc("@info reason", "a workspace set app entry has invalid geometry");
            }
            appsOut.append(QJsonObject{
                {u"desktopId"_s, desktopId},
                {u"desktop"_s, desktop},
                {u"screen"_s, screen},
                {u"x"_s, x},
                {u"y"_s, y},
                {u"width"_s, width},
                {u"height"_s, height},
            });
        }
        normalized.append(QJsonObject{
            {u"id"_s, setId},
            {u"name"_s, name},
            {u"desktopEntry"_s, desktopEntry},
            {u"apps"_s, appsOut},
        });
    }
    if (normalizedOut) {
        *normalizedOut = normalized;
    }
    return {};
}

QJsonArray exportWorkspaceSetsSection(QString *errorOut = nullptr)
{
    if (errorOut) {
        errorOut->clear();
    }
    const QString path = workspaceSetStorePath();
    struct stat st{};
    if (::lstat(QFile::encodeName(path).constData(), &st) != 0) {
        if (errno == ENOENT) {
            return {};
        }
        if (errorOut) {
            *errorOut = QString::fromLocal8Bit(std::strerror(errno));
        }
        return {};
    }
    QByteArray raw;
    const QString readErr = readRegularFileBounded(path, s_workspaceSetStoreMaxBytes, &raw);
    if (!readErr.isEmpty()) {
        if (errorOut) {
            *errorOut = readErr;
        }
        return {};
    }
    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(raw, &err);
    int version = 0;
    if (err.error != QJsonParseError::NoError || !doc.isObject() || !wholeNumber(doc.object().value(u"version"_s), &version) || version != 1) {
        if (errorOut) {
            *errorOut = i18nc("@info reason", "the workspace sets file is not valid");
        }
        return {};
    }
    QJsonArray normalized;
    const QString prob = workspaceSetsProblem(doc.object().value(u"sets"_s), &normalized);
    if (!prob.isEmpty()) {
        if (errorOut) {
            *errorOut = prob;
        }
        return {};
    }
    return normalized;
}

void importWorkspaceSetsSection(const QJsonArray &setsIn, QStringList *notes, int *writtenOut = nullptr)
{
    if (writtenOut) {
        *writtenOut = 0;
    }
    QJsonArray normalized;
    if (!workspaceSetsProblem(setsIn, &normalized).isEmpty() || normalized.isEmpty()) {
        return;
    }
    const QString storePath = workspaceSetStorePath();
    bool sycocaDirty = false;
    bool skippedDesktopEntries = false;
    QStringList failedDesktopEntries;
    {
        WorkspaceSetStoreLock storeLock;
        const QString lockErr = storeLock.lock(workspaceSetStoreLockPath());
        if (!lockErr.isEmpty()) {
            notes->append(i18nc("@info %1 reason", "Workspace sets could not be locked: %1.", lockErr));
            return;
        }
        const QString targetProblem = checkWritableTarget(storePath);
        if (!targetProblem.isEmpty()) {
            notes->append(i18nc("@info %1 reason", "Workspace sets could not be written: %1.", targetProblem));
            return;
        }
        QString existingErr;
        const QJsonArray existing = exportWorkspaceSetsSection(&existingErr);
        if (!existingErr.isEmpty()) {
            notes->append(i18nc("@info %1 reason", "Workspace sets could not be read before merging: %1.", existingErr));
            return;
        }

        QList<QJsonObject> merged;
        QHash<QString, int> indexById;
        for (const QJsonValue &val : existing) {
            const QJsonObject obj = val.toObject();
            indexById.insert(obj.value(u"id"_s).toString(), merged.size());
            merged.append(obj);
        }
        for (const QJsonValue &val : normalized) {
            const QJsonObject obj = val.toObject();
            const QString id = obj.value(u"id"_s).toString();
            if (indexById.contains(id)) {
                merged[indexById.value(id)] = obj;
            } else {
                if (merged.size() >= s_workspaceSetsMax) {
                    notes->append(i18nc("@info %1 limit", "Workspace sets could not be merged: more than %1 workspace sets would result.", s_workspaceSetsMax));
                    return;
                }
                indexById.insert(id, merged.size());
                merged.append(obj);
            }
        }

        QJsonArray mergedArr;
        for (const QJsonObject &obj : merged) {
            mergedArr.append(obj);
        }
        const QJsonObject storeObj{{u"version"_s, 1}, {u"sets"_s, mergedArr}};
        const QByteArray bytes = QJsonDocument(storeObj).toJson(QJsonDocument::Indented);
        if (bytes.size() > s_workspaceSetStoreMaxBytes) {
            notes->append(i18nc("@info", "Workspace sets could not be written: the store exceeds 1 MiB."));
            return;
        }
        const QString storeDir = QFileInfo(storePath).absolutePath();
        if (!QDir().mkpath(storeDir)) {
            notes->append(i18nc("@info %1 directory", "Workspace sets could not be written: could not create %1.", storeDir));
            return;
        }
        QSaveFile out(storePath);
        constexpr QFileDevice::Permissions ownerMask = QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadUser | QFileDevice::WriteUser;
        if (!out.open(QIODevice::WriteOnly) || !out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) || (out.permissions() & ~ownerMask) != 0
            || !checkWritableTarget(storePath).isEmpty() || out.write(bytes) < 0 || !out.commit()) {
            out.cancelWriting();
            notes->append(i18nc("@info %1 reason", "Workspace sets could not be written: %1.", out.errorString()));
            return;
        }
        if (writtenOut) {
            *writtenOut = normalized.size();
        }

        const QString helper = resolveWorkspaceSetHelper();
        const QString appsDirPath = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + u"/applications"_s;
        for (const QJsonValue &val : normalized) {
            const QJsonObject obj = val.toObject();
            const QString id = obj.value(u"id"_s).toString();
            const QString name = obj.value(u"name"_s).toString();
            const bool wantDesktop = obj.value(u"desktopEntry"_s).toBool();
            const QString dest = appsDirPath + u"/org.plasmafusion.workspaceset-"_s + id + u".desktop"_s;
            if (wantDesktop) {
                if (helper.isEmpty()) {
                    skippedDesktopEntries = true;
                    continue;
                }
                if (!QDir().mkpath(appsDirPath) || !checkWritableTarget(dest).isEmpty()) {
                    failedDesktopEntries.append(id);
                    continue;
                }
                const int appCount = obj.value(u"apps"_s).toArray().size();
                const QString appWord = appCount == 1 ? u"app"_s : u"apps"_s;
                QString escapedName = name;
                escapedName.replace(u'\\', u"\\\\"_s);
                const QString content =
                    u"[Desktop Entry]\n"
                    "Type=Application\n"
                    "Name=%1\n"
                    "Comment=Workspace set: opens %2 %3 in their saved layout\n"
                    "Icon=preferences-desktop-virtualdesktops\n"
                    "Exec=\"%4\" open %5\n"
                    "StartupNotify=false\n"
                    "NoDisplay=false\n"
                    "X-PlasmaFusion-WorkspaceSet=%5\n"_s.arg(escapedName, QString::number(appCount), appWord, helper, id);
                QSaveFile deOut(dest);
                if (deOut.open(QIODevice::WriteOnly) && deOut.write(content.toUtf8()) >= 0 && checkWritableTarget(dest).isEmpty() && deOut.commit()) {
                    sycocaDirty = true;
                } else {
                    deOut.cancelWriting();
                    failedDesktopEntries.append(id);
                }
            } else {
                struct stat destSt{};
                if (::lstat(QFile::encodeName(dest).constData(), &destSt) == 0) {
                    if (S_ISREG(destSt.st_mode) && QFile::remove(dest)) {
                        sycocaDirty = true;
                    } else {
                        failedDesktopEntries.append(id);
                    }
                }
            }
        }
    }
    if (skippedDesktopEntries) {
        notes->append(i18nc("@info", "The workspace-set helper is not installed on this computer, so workspace set desktop entries were skipped."));
    }
    if (!failedDesktopEntries.isEmpty()) {
        notes->append(i18nc("@info %1 comma-separated workspace set ids",
                            "Workspace set desktop entries could not be updated for: %1.",
                            failedDesktopEntries.join(u", "_s)));
    }
    if (sycocaDirty) {
        const QString sycoca = QStandardPaths::findExecutable(u"kbuildsycoca6"_s);
        if (!sycoca.isEmpty()) {
            QProcess::startDetached(sycoca, {});
        }
    }
}

// ---------- Per-Workspace Desktop Layouts validation / export / import ----------

QString desktopLayoutsPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + u"/plasmafusion-layouts.ini"_s;
}

bool validDesktopLayoutId(const QString &value)
{
    static const QRegularExpression idRe(u"^[A-Za-z0-9{}_-]{1,64}$"_s);
    return idRe.match(value).hasMatch();
}

QString desktopLayoutsProblem(const QJsonValue &value, QJsonObject *normalizedOut = nullptr)
{
    if (!value.isObject()) {
        return i18nc("@info reason", "its desktop layouts section is invalid");
    }
    const QJsonObject obj = value.toObject();
    if (obj.size() > s_desktopLayoutsMax) {
        return i18nc("@info reason", "it contains too many desktop layouts");
    }
    QJsonObject normalized;
    for (auto it = obj.constBegin(); it != obj.constEnd(); ++it) {
        if (!validDesktopLayoutId(it.key())) {
            return i18nc("@info reason", "a desktop layout entry has an invalid desktop id");
        }
        if (!it.value().isString() || !isValidDesktopLayoutName(it.value().toString())) {
            return i18nc("@info reason", "a desktop layout entry has an invalid layout mode");
        }
        normalized.insert(it.key(), it.value().toString());
    }
    if (normalizedOut) {
        *normalizedOut = normalized;
    }
    return {};
}

QJsonObject exportDesktopLayoutsSection(QString *errorOut = nullptr)
{
    if (errorOut) {
        errorOut->clear();
    }
    const QString path = desktopLayoutsPath();
    struct stat st{};
    if (::lstat(QFile::encodeName(path).constData(), &st) != 0) {
        if (errno == ENOENT) {
            return {};
        }
        if (errorOut) {
            *errorOut = QString::fromLocal8Bit(std::strerror(errno));
        }
        return {};
    }
    QByteArray raw;
    const QString readErr = readRegularFileBounded(path, s_desktopLayoutsStoreMaxBytes, &raw);
    if (!readErr.isEmpty()) {
        if (errorOut) {
            *errorOut = readErr;
        }
        return {};
    }
    const QString text = QString::fromUtf8(raw);
    QJsonObject out;
    QString currentGroup;
    for (const QString &rawLine : text.split(u'\n')) {
        const QString line = rawLine.trimmed();
        if (line.isEmpty() || line.startsWith(u'#') || line.startsWith(u';')) {
            continue;
        }
        if (line.startsWith(u'[') && line.endsWith(u']')) {
            currentGroup = line.mid(1, line.size() - 2).trimmed();
            continue;
        }
        if (currentGroup != u"DesktopLayouts"_s) {
            continue;
        }
        const qsizetype eq = line.indexOf(u'=');
        if (eq <= 0) {
            continue;
        }
        const QString key = line.left(eq).trimmed();
        const QString mode = line.mid(eq + 1).trimmed().toLower();
        if (validDesktopLayoutId(key) && isValidDesktopLayoutName(mode)) {
            if (!out.contains(key) && out.size() >= s_desktopLayoutsMax) {
                continue;
            }
            out.insert(key, mode);
        }
    }
    return out;
}

void importDesktopLayoutsSection(const QJsonObject &layoutsIn, QStringList *notes, int *writtenOut = nullptr)
{
    if (writtenOut) {
        *writtenOut = 0;
    }
    QJsonObject normalized;
    if (!desktopLayoutsProblem(layoutsIn, &normalized).isEmpty() || normalized.isEmpty()) {
        return;
    }
    const QString path = desktopLayoutsPath();
    const QString targetProblem = checkWritableTarget(path);
    if (!targetProblem.isEmpty()) {
        notes->append(i18nc("@info %1 reason", "Desktop layouts could not be written: %1.", targetProblem));
        return;
    }
    QString existingErr;
    QJsonObject merged = exportDesktopLayoutsSection(&existingErr);
    if (!existingErr.isEmpty()) {
        notes->append(i18nc("@info %1 reason", "Desktop layouts could not be read before merging: %1.", existingErr));
        return;
    }
    for (auto it = normalized.constBegin(); it != normalized.constEnd(); ++it) {
        if (!merged.contains(it.key()) && merged.size() >= s_desktopLayoutsMax) {
            notes->append(i18nc("@info %1 limit", "Desktop layouts could not be merged: more than %1 desktop layouts would result.", s_desktopLayoutsMax));
            return;
        }
        merged.insert(it.key(), it.value());
    }
    QStringList keys = merged.keys();
    std::sort(keys.begin(), keys.end());
    QString content = u"[DesktopLayouts]\n"_s;
    for (const QString &key : keys) {
        content += key + u'=' + merged.value(key).toString() + u'\n';
    }
    const QString dirPath = QFileInfo(path).absolutePath();
    if (!QDir().mkpath(dirPath)) {
        notes->append(i18nc("@info %1 directory", "Desktop layouts could not be written: could not create %1.", dirPath));
        return;
    }
    QSaveFile out(path);
    constexpr QFileDevice::Permissions ownerMask = QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadUser | QFileDevice::WriteUser;
    if (!out.open(QIODevice::WriteOnly) || !out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) || (out.permissions() & ~ownerMask) != 0
        || !checkWritableTarget(path).isEmpty() || out.write(content.toUtf8()) < 0 || !out.commit()) {
        out.cancelWriting();
        notes->append(i18nc("@info %1 reason", "Desktop layouts could not be written: %1.", out.errorString()));
        return;
    }
    if (writtenOut) {
        *writtenOut = normalized.size();
    }
}

QJsonArray normalizeSnippetsForExport(const QString &rawJson);

QJsonArray extractLegacySnippetsFromLayout(const QJsonObject &layout, bool *foundValid = nullptr)
{
    if (foundValid) {
        *foundValid = false;
    }
    QString bestRaw;
    int bestRev = -1;
    const QJsonArray panels = layout.value(u"panels"_s).toArray();
    for (const QJsonValue &panelVal : panels) {
        const QJsonArray widgets = panelVal.toObject().value(u"widgets"_s).toArray();
        for (const QJsonValue &widgetVal : widgets) {
            const QJsonObject widget = widgetVal.toObject();
            if (widget.value(u"type"_s).toString() != u"org.plasmafusion.quicksettings"_s) {
                continue;
            }
            for (const QJsonValue &cfgVal : widget.value(u"config"_s).toArray()) {
                const QJsonObject grp = cfgVal.toObject();
                const QJsonObject keys = grp.value(u"keys"_s).toObject();
                const QString raw = keys.value(u"clipboardSnippets"_s).toString();
                if (raw.isEmpty()) {
                    continue;
                }
                bool okRev = false;
                const int rev = keys.value(u"sharedRevision"_s).toString().toInt(&okRev);
                const int rank = okRev ? std::max(0, rev) : 0;
                if (bestRaw.isEmpty() || rank > bestRev) {
                    bestRev = rank;
                    bestRaw = raw;
                }
            }
        }
    }
    if (bestRaw.isEmpty()) {
        return {};
    }
    const QJsonDocument parsed = QJsonDocument::fromJson(bestRaw.toUtf8());
    if (!parsed.isArray()) {
        return {};
    }
    if (foundValid) {
        *foundValid = true;
    }
    return normalizeSnippetsForExport(bestRaw);
}

bool writeQuickSettingsBackupFile(const QJsonObject &snapshot, QString *pathOut)
{
    const QString stateDir = QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + u"/plasma-fusion"_s;
    if (!QDir().mkpath(stateDir)) {
        return false;
    }
    const QFileInfo dirInfo(stateDir);
    if (dirInfo.isSymLink() || !dirInfo.isDir()) {
        return false;
    }
    const QString stamp = QDateTime::currentDateTimeUtc().toString(u"yyyyMMdd-HHmmss"_s);
    QTemporaryFile out(stateDir + u"/quicksettings-backup-"_s + stamp + u"-XXXXXX.json"_s);
    out.setAutoRemove(false);
    if (!out.open()) {
        return false;
    }
    const QString backupPath = out.fileName();
    constexpr QFileDevice::Permissions ownerMask = QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadUser | QFileDevice::WriteUser;
    if (!out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) || (out.permissions() & ~ownerMask) != 0) {
        out.close();
        QFile::remove(backupPath);
        return false;
    }
    const QByteArray bytes = QJsonDocument(snapshot).toJson(QJsonDocument::Indented);
    if (out.write(bytes) != bytes.size() || !out.flush()) {
        out.close();
        QFile::remove(backupPath);
        return false;
    }
    out.close();
    if (pathOut) {
        *pathOut = backupPath;
    }
    return true;
}

void stripNonPortableQuickSettingsFromLayout(QJsonObject *layout)
{
    if (!layout) {
        return;
    }
    static const QSet<QString> nonPortableKeys = {
        u"lastVpnConnection"_s,
        u"lockedA2dpDevices"_s,
        u"airplaneRestore"_s,
        u"clipboardSnippets"_s,
    };
    QJsonArray panels = layout->value(u"panels"_s).toArray();
    for (qsizetype pi = 0; pi < panels.size(); ++pi) {
        QJsonObject panel = panels.at(pi).toObject();
        QJsonArray widgets = panel.value(u"widgets"_s).toArray();
        bool panelChanged = false;
        for (qsizetype wi = 0; wi < widgets.size(); ++wi) {
            QJsonObject widget = widgets.at(wi).toObject();
            if (widget.value(u"type"_s).toString() != u"org.plasmafusion.quicksettings"_s) {
                continue;
            }
            QJsonArray configs = widget.value(u"config"_s).toArray();
            QJsonArray filteredConfigs;
            bool widgetChanged = false;
            for (qsizetype ci = 0; ci < configs.size(); ++ci) {
                QJsonObject grp = configs.at(ci).toObject();
                QJsonObject keys = grp.value(u"keys"_s).toObject();
                bool grpChanged = false;
                for (const QString &bad : nonPortableKeys) {
                    if (keys.contains(bad)) {
                        keys.remove(bad);
                        grpChanged = true;
                    }
                }
                if (grpChanged) {
                    widgetChanged = true;
                    if (!keys.isEmpty()) {
                        grp.insert(u"keys"_s, keys);
                        filteredConfigs.append(grp);
                    }
                } else {
                    filteredConfigs.append(grp);
                }
            }
            if (widgetChanged) {
                widget.insert(u"config"_s, filteredConfigs);
                widgets[wi] = widget;
                panelChanged = true;
            }
        }
        if (panelChanged) {
            panel.insert(u"widgets"_s, widgets);
            panels[pi] = panel;
        }
    }
    layout->insert(u"panels"_s, panels);
}

// A copy for sharing leaves the Workspace Sets out, and with them every panel setting that names
// one: a set's ID is a slug of its name by default, so a pin or Quick Key left behind would still
// show the name. The rules are those of plasma-fusion export --for-sharing
// (tools/device/profile-io.py, filter_workspace_set_references); kcmctl-settingsfile compares the
// two copies.

// Widget keys holding KConfig lists of launcher URLs or desktop IDs: an entry that names a set is
// dropped and the others keep their text.
bool workspaceSetListKey(const QString &type, const QString &key)
{
    return (type == u"org.plasmafusion.dock"_s && (key == u"launchers"_s || key == u"launcherFallbacks"_s))
        || (type == u"org.plasmafusion.launcher"_s && (key == u"favorites"_s || key == u"hiddenApplications"_s));
}

// The launcher's Quick Keys: a JSON array of {key, target, label}.
bool workspaceSetJsonKey(const QString &type, const QString &key)
{
    return type == u"org.plasmafusion.launcher"_s && key == u"quickKeys"_s;
}

// Why a setting of a widget of a type these rules do not know stops the copy, said by where the
// widget is: its place on PANEL (export-layout.js lists a panel's widgets in their order on it,
// INDEX from 0), the panel's edge and its screen, both counted from 1. Without a place, for an
// edge or screen export-layout.js never gives (text from the panels too), a widget setting.
QString unknownWidgetWorkspaceSetProblem(const QJsonObject &panel, qsizetype index)
{
    int screen = 0;
    const QString location = panel.value(u"location"_s).toString();
    if (wholeNumber(panel.value(u"screen"_s), &screen) && screen >= 0 && screen < std::numeric_limits<int>::max() && index < std::numeric_limits<int>::max()) {
        const int place = int(index) + 1;
        if (location == u"top") {
            return i18nc("@info %1 the widget's place on its panel, %2 screen number",
                         "A setting of widget %1 on the top panel of screen %2 opens a Workspace Set in a way that cannot be removed safely.",
                         place,
                         screen + 1);
        }
        if (location == u"bottom") {
            return i18nc("@info %1 the widget's place on its panel, %2 screen number",
                         "A setting of widget %1 on the bottom panel of screen %2 opens a Workspace Set in a way that cannot be removed safely.",
                         place,
                         screen + 1);
        }
        if (location == u"left") {
            return i18nc("@info %1 the widget's place on its panel, %2 screen number",
                         "A setting of widget %1 on the left panel of screen %2 opens a Workspace Set in a way that cannot be removed safely.",
                         place,
                         screen + 1);
        }
        if (location == u"right") {
            return i18nc("@info %1 the widget's place on its panel, %2 screen number",
                         "A setting of widget %1 on the right panel of screen %2 opens a Workspace Set in a way that cannot be removed safely.",
                         place,
                         screen + 1);
        }
    }
    return i18nc("@info", "A widget setting opens a Workspace Set in a way that cannot be removed safely.");
}

// Why a widget setting that opens a set in another way stops the copy. It names the widget type
// and setting only when these rules know them (the ones above, and the stock Icon widget's link,
// the usual way to put a set's desktop entry on a panel): any other name is text from the panels,
// which can hold personal details or a set's name, so another widget is named by its place on
// PANEL (INDEX).
QString unremovableWorkspaceSetProblem(const QString &type, const QString &key, const QJsonObject &panel, qsizetype index)
{
    const QString icon = u"org.kde.plasma.icon"_s;
    if (workspaceSetListKey(type, key) || workspaceSetJsonKey(type, key) || (type == icon && key == u"url"_s)) {
        return i18nc("@info %1 widget type, %2 setting name",
                     "The %1 widget's %2 setting opens a Workspace Set in a way that cannot be removed safely.",
                     type,
                     key);
    }
    if (type == u"org.plasmafusion.dock"_s || type == u"org.plasmafusion.launcher"_s || type == icon) {
        return i18nc("@info %1 widget type", "A setting of the %1 widget opens a Workspace Set in a way that cannot be removed safely.", type);
    }
    return unknownWidgetWorkspaceSetProblem(panel, index);
}

// A set's desktop entry (org.plasmafusion.workspaceset-ID.desktop) or a Quick Key target
// (workspace-set:ID), in any letter case, and also without backslashes so that a KConfig escape
// cannot hide one.
bool namesWorkspaceSet(const QString &text)
{
    static const QStringList markers = {u"org.plasmafusion.workspaceset-"_s, u"workspace-set:"_s};
    const QString folded = text.toCaseFolded();
    const QString unescaped = QString(folded).remove(u'\\');
    return std::any_of(markers.cbegin(), markers.cend(), [&](const QString &marker) {
        return folded.contains(marker) || unescaped.contains(marker);
    });
}

QString compactJson(const QJsonValue &value)
{
    if (value.isObject()) {
        return QString::fromUtf8(QJsonDocument(value.toObject()).toJson(QJsonDocument::Compact));
    }
    if (value.isArray()) {
        return QString::fromUtf8(QJsonDocument(value.toArray()).toJson(QJsonDocument::Compact));
    }
    return value.toString();
}

// KConfig list text split at the commas no backslash escapes, keeping the escapes, as KF 6.33's
// KConfigGroupPrivate::deserializeList splits it: kept items joined with commas give their text.
QStringList splitKConfigList(const QString &raw)
{
    QStringList items;
    QString current;
    bool escaped = false;
    for (const QChar ch : raw) {
        if (escaped) {
            escaped = false;
        } else if (ch == u'\\') {
            escaped = true;
        } else if (ch == u',') {
            items.append(current);
            current.clear();
            continue;
        }
        current.append(ch);
    }
    items.append(current);
    return items;
}

// RAW without its entries that name a set (counted in REMOVED); RAW itself when none does.
QString dropWorkspaceSetEntries(const QString &raw, int *removed)
{
    const QStringList items = splitKConfigList(raw);
    QStringList kept;
    for (const QString &item : items) {
        if (!namesWorkspaceSet(item)) {
            kept.append(item);
        }
    }
    if (kept.size() == items.size()) {
        return raw;
    }
    *removed += int(items.size() - kept.size());
    return kept.join(u',');
}

// The Quick Keys without those that name a set (counted in REMOVED), written as the launcher
// writes them (JSON.stringify, compact); false when RAW is not a JSON array.
bool dropWorkspaceSetQuickKeys(QString *raw, int *removed)
{
    if (raw->trimmed().isEmpty()) {
        return true;
    }
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(raw->toUtf8(), &error);
    if (error.error != QJsonParseError::NoError || !doc.isArray()) {
        return false;
    }
    const QJsonArray entries = doc.array();
    QJsonArray kept;
    for (const QJsonValue &entry : entries) {
        if (!namesWorkspaceSet(compactJson(entry))) {
            kept.append(entry);
        }
    }
    if (kept.size() < entries.size()) {
        *removed += int(entries.size() - kept.size());
        *raw = QString::fromUtf8(QJsonDocument(kept).toJson(QJsonDocument::Compact));
    }
    return true;
}

// LAYOUT (export-layout.js's, valid) without its Workspace Set references; REMOVED counts the
// entries dropped. The reason when a setting names a set in a form that cannot be removed safely,
// never naming the value (unremovableWorkspaceSetProblem); LAYOUT is then left half filtered.
QString filterWorkspaceSetReferences(QJsonObject *layout, int *removed)
{
    *removed = 0;
    QJsonArray panels = layout->value(u"panels"_s).toArray();
    for (qsizetype pi = 0; pi < panels.size(); ++pi) {
        QJsonObject panel = panels.at(pi).toObject();
        for (const QJsonValue &group : panel.value(u"config"_s).toArray()) {
            const QJsonObject keys = group.toObject().value(u"keys"_s).toObject();
            for (auto it = keys.constBegin(); it != keys.constEnd(); ++it) {
                if (namesWorkspaceSet(it.value().toString())) {
                    return i18nc("@info", "A panel setting opens a Workspace Set.");
                }
            }
        }
        QJsonArray widgets = panel.value(u"widgets"_s).toArray();
        for (qsizetype wi = 0; wi < widgets.size(); ++wi) {
            QJsonObject widget = widgets.at(wi).toObject();
            const QString type = widget.value(u"type"_s).toString();
            QJsonArray groups = widget.value(u"config"_s).toArray();
            for (qsizetype gi = 0; gi < groups.size(); ++gi) {
                QJsonObject group = groups.at(gi).toObject();
                QJsonObject keys = group.value(u"keys"_s).toObject();
                for (auto it = keys.begin(); it != keys.end(); ++it) {
                    QString value = it.value().toString();
                    if (workspaceSetJsonKey(type, it.key())) {
                        if (!dropWorkspaceSetQuickKeys(&value, removed)) {
                            return i18nc("@info %1 widget type, %2 setting name",
                                         "The %1 widget's %2 setting cannot be read, so the Workspace Sets it opens cannot be removed.",
                                         type,
                                         it.key());
                        }
                    } else if (workspaceSetListKey(type, it.key())) {
                        value = dropWorkspaceSetEntries(value, removed);
                    } else if (namesWorkspaceSet(value)) {
                        return unremovableWorkspaceSetProblem(type, it.key(), panel, wi);
                    } else {
                        continue;
                    }
                    it.value() = value;
                }
                group.insert(u"keys"_s, keys);
                groups[gi] = group;
            }
            if (widget.contains(u"config"_s)) {
                widget.insert(u"config"_s, groups);
            }
            widgets[wi] = widget;
        }
        panel.insert(u"widgets"_s, widgets);
        panels[pi] = panel;
    }
    layout->insert(u"panels"_s, panels);
    // Anything else that still names a set, such as a widget's shortcut text.
    if (namesWorkspaceSet(compactJson(*layout))) {
        return i18nc("@info", "The panels name a Workspace Set outside the widget settings.");
    }
    return {};
}

// A failure's reason, or "" when it names PATH, its folder or its file name (a copy for sharing
// names no file): QSaveFile puts the path in some of its reasons.
QString reasonWithoutPath(const QString &reason, const QString &path)
{
    const QFileInfo info(path);
    for (const QString &part : {path, info.absolutePath(), info.fileName()}) {
        if (!part.isEmpty() && reason.contains(part)) {
            return {};
        }
    }
    return reason;
}

void remapLayoutAppPairIds(QJsonObject *layout, const QHash<QString, QString> &idRemap)
{
    if (!layout || idRemap.isEmpty()) {
        return;
    }
    const auto remapToken = [&idRemap](const QString &token) -> QString {
        QString activityPrefix;
        QString body = token;
        const qsizetype nl = token.lastIndexOf(u'\n');
        if (nl > 0 && token.at(nl - 1) == u']') {
            activityPrefix = token.left(nl + 1);
            body = token.mid(nl + 1);
        }
        constexpr QLatin1StringView prefix("applications:");
        if (body.startsWith(prefix)) {
            const QString id = body.mid(prefix.size());
            const auto it = idRemap.constFind(id);
            if (it != idRemap.constEnd()) {
                return activityPrefix + QString(prefix) + it.value();
            }
        }
        return token;
    };
    QJsonArray panels = layout->value(u"panels"_s).toArray();
    for (qsizetype pi = 0; pi < panels.size(); ++pi) {
        QJsonObject panel = panels.at(pi).toObject();
        QJsonArray widgets = panel.value(u"widgets"_s).toArray();
        bool panelChanged = false;
        for (qsizetype wi = 0; wi < widgets.size(); ++wi) {
            QJsonObject widget = widgets.at(wi).toObject();
            if (widget.value(u"type"_s).toString() != u"org.plasmafusion.dock"_s) {
                continue;
            }
            QJsonArray configs = widget.value(u"config"_s).toArray();
            bool widgetChanged = false;
            for (qsizetype ci = 0; ci < configs.size(); ++ci) {
                QJsonObject grp = configs.at(ci).toObject();
                QJsonObject keys = grp.value(u"keys"_s).toObject();
                bool grpChanged = false;
                if (keys.contains(u"launchers"_s) && keys.value(u"launchers"_s).isString()) {
                    const QString raw = keys.value(u"launchers"_s).toString();
                    QStringList parts = raw.split(u',');
                    bool any = false;
                    for (QString &part : parts) {
                        const QString mapped = remapToken(part);
                        if (mapped != part) {
                            part = mapped;
                            any = true;
                        }
                    }
                    if (any) {
                        keys.insert(u"launchers"_s, parts.join(u','));
                        grpChanged = true;
                    }
                }
                if (keys.contains(u"keepRequest"_s) && keys.value(u"keepRequest"_s).isString()) {
                    const QString raw = keys.value(u"keepRequest"_s).toString();
                    const qsizetype sep = raw.indexOf(u':');
                    if (sep > 0) {
                        const QString mapped = remapToken(raw.mid(sep + 1));
                        if (mapped != raw.mid(sep + 1)) {
                            keys.insert(u"keepRequest"_s, QString(raw.left(sep + 1) + mapped));
                            grpChanged = true;
                        }
                    }
                }
                if (grpChanged) {
                    grp.insert(u"keys"_s, keys);
                    configs[ci] = grp;
                    widgetChanged = true;
                }
            }
            if (widgetChanged) {
                widget.insert(u"config"_s, configs);
                widgets[wi] = widget;
                panelChanged = true;
            }
        }
        if (panelChanged) {
            panel.insert(u"widgets"_s, widgets);
            panels[pi] = panel;
        }
    }
    layout->insert(u"panels"_s, panels);
}

// ---------- Quick Settings & Snippets normalization / validation ----------

QString fnv1a32Hex(const QString &text)
{
    quint32 h = 2166136261u;
    for (const QChar c : text) {
        h ^= quint32(c.unicode());
        h = quint32(h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24)));
    }
    return QString::number(h, 16).rightJustified(8, u'0');
}

QString collapseSpaces(const QString &s)
{
    static const QRegularExpression wsRe(u"\\s+"_s);
    return QString(s).replace(wsRe, u" "_s).trimmed();
}

QString snippetFallbackTitle(const QString &body)
{
    QString flat;
    for (const QString &line : body.split(QRegularExpression(u"\\r?\\n"_s))) {
        flat = collapseSpaces(line);
        if (!flat.isEmpty()) {
            break;
        }
    }
    if (flat.size() > s_snippetFallbackTitleLength) {
        flat = flat.left(s_snippetFallbackTitleLength - 1).trimmed() + QChar(0x2026);
    }
    return flat;
}

QString snippetUniqueId(const QString &base, QSet<QString> &used)
{
    const QString stem = base.left(s_snippetMaxIdLength);
    QString cand = stem;
    int suffix = 2;
    while (used.contains(cand)) {
        const QString tag = u'-' + QString::number(suffix++);
        const qsizetype keep = std::max<qsizetype>(1, s_snippetMaxIdLength - tag.size());
        cand = stem.left(keep) + tag;
    }
    used.insert(cand);
    return cand;
}

QJsonArray normalizeSnippetsForExport(const QString &rawJson)
{
    QJsonArray out;
    if (rawJson.isEmpty()) {
        return out;
    }
    const QJsonDocument doc = QJsonDocument::fromJson(rawJson.toUtf8());
    if (!doc.isArray()) {
        return out;
    }
    QSet<QString> usedIds;
    for (const QJsonValue &entryVal : doc.array()) {
        if (out.size() >= s_snippetMaxItems) {
            break;
        }
        if (!entryVal.isObject()) {
            continue;
        }
        const QJsonObject entry = entryVal.toObject();
        if (!entry.value(u"body"_s).isString()) {
            continue;
        }
        const QString body = entry.value(u"body"_s).toString().left(s_snippetMaxBody);
        if (body.trimmed().isEmpty()) {
            continue;
        }
        QString title = entry.value(u"title"_s).isString() ? collapseSpaces(entry.value(u"title"_s).toString()).left(s_snippetMaxTitle).trimmed() : QString();
        if (title.isEmpty()) {
            title = snippetFallbackTitle(body);
        }
        QJsonArray tagsOut;
        QSet<QString> seenTags;
        const QJsonValue rawTags = entry.value(u"tags"_s);
        QStringList tagStrings;
        if (rawTags.isArray()) {
            const QJsonArray ta = rawTags.toArray();
            for (qsizetype i = 0; i < std::min<qsizetype>(ta.size(), 128); ++i) {
                if (ta.at(i).isString()) {
                    tagStrings.append(ta.at(i).toString());
                }
            }
        } else if (rawTags.isString()) {
            tagStrings = rawTags.toString().split(u',');
        }
        for (const QString &t : tagStrings) {
            if (tagsOut.size() >= s_snippetMaxTags) {
                break;
            }
            const QString tag = collapseSpaces(t).left(s_snippetMaxTagLength).trimmed();
            const QString lower = tag.toLower();
            if (tag.isEmpty() || seenTags.contains(lower)) {
                continue;
            }
            seenTags.insert(lower);
            tagsOut.append(tag);
        }
        const QString cleanId = entry.value(u"id"_s).isString() ? entry.value(u"id"_s).toString().trimmed().left(s_snippetMaxIdLength) : QString();
        const QString baseId = cleanId.isEmpty() ? (u"s-"_s + fnv1a32Hex(title + QChar(0) + body)) : cleanId;
        out.append(QJsonObject{
            {u"id"_s, snippetUniqueId(baseId, usedIds)},
            {u"title"_s, title},
            {u"tags"_s, tagsOut},
            {u"body"_s, body},
        });
    }
    return out;
}

QString snippetsProblem(const QJsonValue &value, QJsonArray *normalizedOut = nullptr)
{
    if (!value.isArray()) {
        return i18nc("@info reason", "its snippets list is invalid");
    }
    const QJsonArray arr = value.toArray();
    if (arr.size() > s_snippetMaxItems) {
        return i18nc("@info reason", "it contains too many snippets");
    }
    QJsonArray out;
    QSet<QString> usedIds;
    for (const QJsonValue &entryVal : arr) {
        if (!entryVal.isObject()) {
            return i18nc("@info reason", "a snippet entry is invalid");
        }
        const QJsonObject entry = entryVal.toObject();
        for (auto it = entry.constBegin(); it != entry.constEnd(); ++it) {
            if (it.key() != u"id"_s && it.key() != u"title"_s && it.key() != u"tags"_s && it.key() != u"body"_s) {
                return i18nc("@info reason", "a snippet entry has unsupported keys");
            }
        }
        if (!entry.value(u"body"_s).isString()) {
            return i18nc("@info reason", "a snippet is missing its body");
        }
        const QString body = entry.value(u"body"_s).toString();
        if (body.trimmed().isEmpty() || body.size() > s_snippetMaxBody) {
            return i18nc("@info reason", "a snippet body is empty or too long");
        }
        const QJsonValue titleVal = entry.value(u"title"_s);
        if (!titleVal.isUndefined() && !titleVal.isString()) {
            return i18nc("@info reason", "a snippet title is invalid");
        }
        QString title = titleVal.isString() ? collapseSpaces(titleVal.toString()) : QString();
        if (title.size() > s_snippetMaxTitle) {
            return i18nc("@info reason", "a snippet title is too long");
        }
        if (title.isEmpty()) {
            title = snippetFallbackTitle(body);
        }
        const QJsonValue tagsVal = entry.value(u"tags"_s);
        QJsonArray tagsOut;
        if (!tagsVal.isUndefined()) {
            if (!tagsVal.isArray()) {
                return i18nc("@info reason", "a snippet's tags are invalid");
            }
            const QJsonArray ta = tagsVal.toArray();
            if (ta.size() > s_snippetMaxTags) {
                return i18nc("@info reason", "a snippet has too many tags");
            }
            QSet<QString> seenTags;
            for (const QJsonValue &tv : ta) {
                if (!tv.isString()) {
                    return i18nc("@info reason", "a snippet tag is invalid");
                }
                const QString tag = collapseSpaces(tv.toString());
                if (tag.isEmpty() || tag.size() > s_snippetMaxTagLength) {
                    return i18nc("@info reason", "a snippet tag is empty or too long");
                }
                const QString lower = tag.toLower();
                if (!seenTags.contains(lower)) {
                    seenTags.insert(lower);
                    tagsOut.append(tag);
                }
            }
        }
        const QJsonValue idVal = entry.value(u"id"_s);
        if (!idVal.isUndefined() && !idVal.isString()) {
            return i18nc("@info reason", "a snippet id is invalid");
        }
        const QString cleanId = idVal.isString() ? idVal.toString().trimmed() : QString();
        if (cleanId.size() > s_snippetMaxIdLength) {
            return i18nc("@info reason", "a snippet id is too long");
        }
        const QString baseId = cleanId.isEmpty() ? (u"s-"_s + fnv1a32Hex(title + QChar(0) + body)) : cleanId;
        out.append(QJsonObject{
            {u"id"_s, snippetUniqueId(baseId, usedIds)},
            {u"title"_s, title},
            {u"tags"_s, tagsOut},
            {u"body"_s, body},
        });
    }
    if (normalizedOut) {
        *normalizedOut = out;
    }
    return {};
}

QString quickSettingsProblem(const QJsonValue &value)
{
    if (!value.isObject()) {
        return i18nc("@info reason", "its Quick Settings section is invalid");
    }
    const QJsonObject obj = value.toObject();
    const QStringList &validTiles = quickSettingsTileIds();
    for (auto it = obj.constBegin(); it != obj.constEnd(); ++it) {
        const QString key = it.key();
        if (key == u"tileOrder"_s || key == u"hiddenTiles"_s || key == u"addedTiles"_s) {
            if (!it.value().isArray()) {
                return i18nc("@info reason", "its Quick Settings tile list is invalid");
            }
            const QJsonArray arr = it.value().toArray();
            if (arr.size() > validTiles.size()) {
                return i18nc("@info reason", "its Quick Settings tile list has too many entries");
            }
            for (const QJsonValue &tileVal : arr) {
                if (!tileVal.isString() || !validTiles.contains(tileVal.toString())) {
                    return i18nc("@info reason", "its Quick Settings section names an unknown tile");
                }
            }
        } else if (key == u"popupWidth"_s) {
            int width = 0;
            if (!wholeNumber(it.value(), &width) || width < s_quickSettingsWidthMin || width > s_quickSettingsWidthMax) {
                return i18nc("@info reason", "its Quick Settings pop-up width is out of range");
            }
        } else {
            return i18nc("@info reason", "its Quick Settings section holds settings a settings file does not carry");
        }
    }
    return {};
}

QJsonArray filterTileList(const QJsonArray &raw)
{
    const QStringList &validTiles = quickSettingsTileIds();
    QJsonArray out;
    QSet<QString> seen;
    for (const QJsonValue &v : raw) {
        const QString s = v.toString().trimmed();
        if (validTiles.contains(s) && !seen.contains(s)) {
            seen.insert(s);
            out.append(s);
        }
    }
    return out;
}

// The settings file at PATH in *FILE, or why it is not one.
QString readSettingsFile(const QString &path, QJsonObject *file)
{
    QByteArray data;
    const QString readError = readRegularFileBounded(path, s_maxFileSize, &data);
    if (!readError.isEmpty()) {
        return readError;
    }
    QJsonParseError error;
    const QJsonDocument document = QJsonDocument::fromJson(data, &error);
    *file = document.object();
    if (error.error != QJsonParseError::NoError || !document.isObject() || file->value(u"format"_s).toString() != s_format) {
        return i18nc("@info reason", "it is not a Plasma Fusion settings file");
    }
    int version = 0;
    if (!wholeNumber(file->value(u"version"_s), &version) || (version != 1 && version != s_version)) {
        return i18nc("@info reason", "it is of another version of Plasma Fusion");
    }
    if (version == 1) {
        if (!file->value(u"settings"_s).isObject() || !file->value(u"layout"_s).isObject()) {
            return i18nc("@info reason", "it is not complete");
        }
    } else {
        const bool anyKnown = file->contains(u"settings"_s) || file->contains(u"layout"_s) || file->contains(u"shortcuts"_s) || file->contains(u"appPairs"_s)
            || file->contains(u"workspaceSets"_s) || file->contains(u"desktopLayouts"_s) || file->contains(u"quickSettings"_s) || file->contains(u"snippets"_s);
        if (!anyKnown) {
            return i18nc("@info reason", "it is not complete");
        }
    }
    if (file->contains(u"settings"_s) && !file->value(u"settings"_s).isObject()) {
        return i18nc("@info reason", "it is not complete");
    }
    if (file->contains(u"layout"_s)) {
        if (!file->value(u"layout"_s).isObject()) {
            return i18nc("@info reason", "it is not complete");
        }
        const QString problem = layoutProblem(file->value(u"layout"_s).toObject());
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"shortcuts"_s)) {
        const QString problem = shortcutsProblem(file->value(u"shortcuts"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"appPairs"_s)) {
        const QString problem = appPairsProblem(file->value(u"appPairs"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"workspaceSets"_s)) {
        const QString problem = workspaceSetsProblem(file->value(u"workspaceSets"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"desktopLayouts"_s)) {
        const QString problem = desktopLayoutsProblem(file->value(u"desktopLayouts"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"quickSettings"_s)) {
        const QString problem = quickSettingsProblem(file->value(u"quickSettings"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    if (file->contains(u"snippets"_s)) {
        const QString problem = snippetsProblem(file->value(u"snippets"_s));
        if (!problem.isEmpty()) {
            return problem;
        }
    }
    return {};
}

} // namespace

const QList<PlasmaFusionKcm::FileSetting> &PlasmaFusionKcm::fileSettings()
{
    // High contrast comes before the glass: it selects Solid glass, which the glass of the file
    // then sets (as on the page, where the glass can be changed after it).
    static const QList<FileSetting> settings = {
        {"style", &State::style, nullptr},
        {"buttonStyle", &State::buttonStyle, nullptr},
        {"magnify", nullptr, &State::magnify},
        {"globalMenu", nullptr, &State::globalMenu},
        {"hotCorner", nullptr, &State::hotCorner},
        {"snapTrigger", &State::snapTrigger, nullptr},
        {"keepAboveBorder", nullptr, &State::keepAboveBorder},
        {"shadowCsd", nullptr, &State::shadowCsd},
        {"activeWindowBorder", nullptr, &State::activeWindowBorder},
        {"tilingGap", &State::tilingGap, nullptr},
        {"tilingMasterFraction", &State::tilingMasterFraction, nullptr},
        {"tilingSmartGaps", nullptr, &State::tilingSmartGaps},
        {"tilingLayoutOsd", nullptr, &State::tilingLayoutOsd},
        {"tilingDefaultLayout", nullptr, nullptr, &State::tilingDefaultLayout},
        {"tilingAutoFloatApps", nullptr, nullptr, &State::tilingAutoFloatApps},
        {"tilingShortcutPreset", &State::tilingShortcutPreset, nullptr},
        {"highContrast", nullptr, &State::highContrast},
        {"glass", &State::glass, nullptr},
        {"iconsMode", &State::iconsMode, nullptr},
        {"lockNotifications", nullptr, &State::lockNotifications},
        {"lockNotificationSummaries", nullptr, &State::lockNotificationSummaries},
        {"reduceMotion", nullptr, &State::reduceMotion},
        {"magnifiedSize", &State::magnifiedSize, nullptr},
        {"dockSize", &State::dockSize, nullptr},
        {"dockPosition", &State::dockPosition, nullptr},
        {"groupWindows", nullptr, &State::groupWindows},
        {"solidTopBar", nullptr, &State::solidTopBar},
        {"topBarAutoHide", nullptr, &State::topBarAutoHide},
        {"alwaysShowIsland", nullptr, &State::alwaysShowIsland},
        {"systemMeters", nullptr, &State::systemMeters},
        {"everyScreen", nullptr, &State::everyScreen},
        {"everyDock", nullptr, &State::everyDock},
        {"desktopIcons", nullptr, &State::desktopIcons},
        {"iconSize", &State::iconSize, nullptr},
        {"dndBehavior", &State::dndBehavior, nullptr},
        {"lighterOnCritical", nullptr, &State::lighterOnCritical},
        {"fileContentIndexing", nullptr, &State::fileContentIndexing},
        {"tabletMode", &State::tabletMode, nullptr},
        {"tabletApps", &State::tabletApps, nullptr},
        {"tabletDock", &State::tabletDock, nullptr},
        {"keyboardPolicy", &State::keyboardPolicy, nullptr},
        {"quickSettingsWidth", &State::quickSettingsWidth, nullptr},
        {"edgeLeft", nullptr, &State::edgeLeft},
        {"edgeRight", nullptr, &State::edgeRight},
        {"homeIndicator", nullptr, &State::homeIndicator},
        {"launcherRecentFiles", nullptr, &State::launcherRecentFiles},
        {"launcherRecentApps", nullptr, &State::launcherRecentApps},
        {"launcherPlaces", nullptr, &State::launcherPlaces},
        {"gestureSwipeUp", &State::gestureSwipeUp, nullptr},
        {"gestureSwipeDown", &State::gestureSwipeDown, nullptr},
        {"gestureSwipeLeft", &State::gestureSwipeLeft, nullptr},
        {"gestureSwipeRight", &State::gestureSwipeRight, nullptr},
        {"gesturePinchIn", &State::gesturePinchIn, nullptr},
        {"gesturePinchOut", &State::gesturePinchOut, nullptr},
        {"desktopsInOneRow", nullptr, &State::desktopsInOneRow},
    };
    return settings;
}

QJsonObject PlasmaFusionKcm::settingsToFile(const State &state) const
{
    QJsonObject settings;
    for (const FileSetting &setting : fileSettings()) {
        const QString name = QString::fromLatin1(setting.name);
        if (setting.number) {
            settings.insert(name, state.*setting.number);
        } else if (setting.flag) {
            settings.insert(name, state.*setting.flag);
        } else if (setting.text) {
            settings.insert(name, state.*setting.text);
        }
    }
    // Another Global Theme than Plasma Fusion's is no style of the page.
    if (state.style == OtherStyle) {
        settings.remove(u"style"_s);
    }
    settings.insert(u"accentMode"_s, state.accentMode);
    if (state.accentMode == CustomAccent && state.accentColor.isValid()) {
        settings.insert(u"accentColor"_s, state.accentColor.name());
    }
    settings.insert(u"fusionDecoration"_s, state.fusionDecoration);
    // The decoration KWin uses, for a file made with another one than Plasma Fusion's.
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    const KConfigGroup group(kwin, s_kwinDecorationGroup);
    QJsonObject decoration;
    for (const char *key : {"library", "theme", "ButtonsOnLeft", "ButtonsOnRight"}) {
        if (group.hasKey(key)) {
            decoration.insert(QString::fromLatin1(key), group.readEntry(key, QString()));
        }
    }
    settings.insert(u"decoration"_s, decoration);
    return settings;
}

int PlasmaFusionKcm::settingsFromFile(const QJsonObject &settings, QStringList *notes)
{
    int notTaken = 0;

    // Handle fusionDecoration first so shadowCsdAvailable() reflects whether this import selects
    // the Plasma Fusion decoration (and so shadowCsd: true stays off when the file switches away).
    const QJsonValue fusionDecoration = settings.value(u"fusionDecoration"_s);
    if (fusionDecoration.toBool()) {
        if (m_decorationInstalled) {
            useFusionDecoration();
        } else {
            notes->append(i18nc("@info", "The Plasma Fusion window decoration is not installed on this computer."));
        }
    } else if (!fusionDecoration.isUndefined() && !fusionDecoration.isBool()) {
        ++notTaken;
    }

    for (const FileSetting &setting : fileSettings()) {
        if (setting.flag == &State::shadowCsd) {
            continue;
        }
        const QJsonValue value = settings.value(QString::fromLatin1(setting.name));
        if (value.isUndefined()) {
            continue;
        }
        if (setting.flag && value.isBool()) {
            if (value.toBool() && setting.flag == &State::highContrast && !m_highContrastAvailable) {
                notes->append(i18nc("@info", "High contrast is not installed on this computer, so it is off."));
                continue;
            }
            // The setters take what the page can show (as when it is set there).
            setProperty(setting.name, value.toBool());
            notTaken += m_current.*setting.flag == value.toBool() ? 0 : 1;
            continue;
        }
        int number = 0;
        if (setting.number && wholeNumber(value, &number)) {
            if (setting.number == &State::tilingShortcutPreset && number != TilingPresetOff && number >= TilingPresetOff && number <= TilingPresetArrows) {
                if (!m_dynamicTilingAvailable) {
                    bool kgaOk = false;
                    const QStringList kwinNames = kgaComponentShortcutNames(u"kwin"_s, &kgaOk);
                    if (kgaOk && kwinNames.contains(s_tileWorkspaceAction)) {
                        m_kwinTilingShortcutsRegistered = true;
                        m_dynamicTilingAvailable = true;
                        Q_EMIT environmentChanged();
                    }
                }
                if (!m_dynamicTilingAvailable) {
                    notes->append(i18nc("@info", "Dynamic tiling is not available on this computer, so tiling shortcuts stay off."));
                    continue;
                }
            }
            setProperty(setting.name, number);
            notTaken += m_current.*setting.number == number ? 0 : 1;
            continue;
        }
        if (setting.text && value.isString()) {
            const QString raw = value.toString();
            if (setting.text == &State::tilingAutoFloatApps) {
                if (!isValidAutoFloatApps(raw)) {
                    ++notTaken;
                    continue;
                }
                const QString normalized = normalizeAutoFloatApps(raw);
                setProperty(setting.name, normalized);
                notTaken += m_current.*setting.text == normalized ? 0 : 1;
                continue;
            }
            setProperty(setting.name, raw);
            notTaken += m_current.*setting.text == raw ? 0 : 1;
            continue;
        }
        ++notTaken;
    }

    // Resolve shadowCsd after style and buttonStyle so imports that switch back to the Fusion
    // decoration implicitly via buttonStyle/style can enable shadowCsd in the same save().
    const QJsonValue shadowCsdValue = settings.value(u"shadowCsd"_s);
    if (!shadowCsdValue.isUndefined()) {
        if (!shadowCsdValue.isBool()) {
            ++notTaken;
        } else if (shadowCsdValue.toBool()) {
            const bool fileDisablesFusionDeco = fusionDecoration == QJsonValue(false);
            const bool decorationWillApply =
                m_current.buttonStyle != m_saved.buttonStyle || (m_current.style != m_saved.style && m_current.style != OtherStyle);
            if (!fileDisablesFusionDeco && decorationWillApply && m_decorationInstalled && !m_current.fusionDecoration) {
                useFusionDecoration();
            }
            if (fileDisablesFusionDeco || !shadowCsdAvailable()) {
                notes->append(
                    i18nc("@info", "Drop shadows for Chromium and Steam require Plasma 6.8 and the Plasma Fusion window decoration, so they stay off."));
            } else {
                setProperty("shadowCsd", true);
                notTaken += m_current.shadowCsd ? 0 : 1;
            }
        } else {
            setProperty("shadowCsd", false);
            notTaken += !m_current.shadowCsd ? 0 : 1;
        }
    }

    const QJsonValue accent = settings.value(u"accentMode"_s);
    int mode = -1;
    if (!accent.isUndefined() && wholeNumber(accent, &mode)) {
        const QColor color = QColor::fromString(settings.value(u"accentColor"_s).toString());
        if (mode == SchemeAccent) {
            setSchemeAccent();
        } else if (mode == WallpaperAccent) {
            setWallpaperAccent();
        } else if (mode == CustomAccent && color.isValid()) {
            setCustomAccent(color);
        } else {
            ++notTaken;
        }
    } else if (!accent.isUndefined()) {
        ++notTaken;
    }
    return notTaken;
}

int PlasmaFusionKcm::applyFileDecoration(const QJsonObject &settings, QStringList *notes)
{
    if (settings.value(u"fusionDecoration"_s) != QJsonValue(false)) {
        return 0;
    }
    const QJsonObject decoration = settings.value(u"decoration"_s).toObject();
    const QString library = decoration.value(u"library"_s).toString();
    const QString theme = decoration.value(u"theme"_s).toString();
    bool valid = !library.isEmpty() && library != s_decorationId;
    for (auto it = decoration.constBegin(); it != decoration.constEnd(); ++it) {
        valid = valid && it.value().isString();
    }
    if (!valid) {
        return 1;
    }
    const bool installed = library.startsWith(u"org.kde.kwin.aurorae"_s) && theme.startsWith(s_auroraeThemePrefix)
        ? !QStandardPaths::locate(QStandardPaths::GenericDataLocation,
                                  u"aurorae/themes/"_s + theme.mid(s_auroraeThemePrefix.size()),
                                  QStandardPaths::LocateDirectory)
               .isEmpty()
        : KPluginMetaData::findPluginById(s_decorationNamespace, library).isValid();
    if (!installed) {
        notes->append(
            i18nc("@info %1 decoration", "The window decoration of the file (%1) is not installed on this computer.", theme.isEmpty() ? library : theme));
        return 0;
    }
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup group(kwin, s_kwinDecorationGroup);
    for (const char *key : {"library", "theme", "ButtonsOnLeft", "ButtonsOnRight"}) {
        const QJsonValue value = decoration.value(QString::fromLatin1(key));
        if (value.isString()) {
            group.writeEntry(key, value.toString(), KConfig::Notify);
        } else {
            group.deleteEntry(key, KConfig::Notify);
        }
    }
    group.writeEntry("NoPlugin", false, KConfig::Notify);
    kwin->sync();
    reconfigureKWin(false);
    m_reapplyDecorationUntil = QDeadlineTimer();
    m_current.fusionDecoration = false;
    m_saved.fusionDecoration = false;
    Q_EMIT buttonStyleChanged();
    Q_EMIT environmentChanged();
    return 0;
}

void PlasmaFusionKcm::keepPanelChoices(const QJsonObject &settings)
{
    const struct {
        const char *name;
        bool State::*field;
        const char *group;
        const char *key;
    } choices[] = {
        {"everyDock", &State::everyDock, "Dock", "EveryScreen"},
        {"solidTopBar", &State::solidTopBar, "TopBar", "SolidNextToWindows"},
        {"topBarAutoHide", &State::topBarAutoHide, "TopBar", "AutoHide"},
    };
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    bool changed = false;
    for (const auto &choice : choices) {
        const QJsonValue value = settings.value(QString::fromLatin1(choice.name));
        if (!value.isBool() || m_saved.*choice.field == value.toBool()) {
            continue;
        }
        KConfigGroup(fusion, QString::fromLatin1(choice.group)).writeEntry(choice.key, value.toBool(), KConfig::Notify);
        m_current.*choice.field = value.toBool();
        m_saved.*choice.field = value.toBool();
        changed = true;
    }
    if (changed) {
        fusion->sync();
        Q_EMIT stateChanged();
    }
}

bool PlasmaFusionKcm::readQuickSettingsAndSnippets(QJsonObject *quickSettings, QJsonArray *snippets, bool *found)
{
    if (found) {
        *found = false;
    }
    bool ok = false;
    const QString result = evaluateShellScript(s_readQuickSettingsScript, &ok);
    const QJsonDocument doc = QJsonDocument::fromJson(result.toUtf8());
    if (!ok || !doc.isObject() || !doc.object().value(u"found"_s).isBool()) {
        return false;
    }
    const QJsonObject obj = doc.object();
    if (!obj.value(u"found"_s).toBool()) {
        return true;
    }
    if (found) {
        *found = true;
    }
    const int rawWidth = obj.value(u"popupWidth"_s).toInt(s_quickSettingsWidthDefault);
    const int width = std::clamp(rawWidth, s_quickSettingsWidthMin, s_quickSettingsWidthMax);
    *quickSettings = QJsonObject{
        {u"tileOrder"_s, filterTileList(obj.value(u"tileOrder"_s).toArray())},
        {u"hiddenTiles"_s, filterTileList(obj.value(u"hiddenTiles"_s).toArray())},
        {u"addedTiles"_s, filterTileList(obj.value(u"addedTiles"_s).toArray())},
        {u"popupWidth"_s, width},
    };
    *snippets = normalizeSnippetsForExport(obj.value(u"clipboardSnippets"_s).toString());
    return true;
}

void PlasmaFusionKcm::applyQuickSettingsAndSnippets(const QJsonObject *quickSettings, const QJsonArray *snippets, QStringList *notes)
{
    QJsonObject updates;
    if (quickSettings) {
        const auto joinTiles = [](const QJsonArray &arr) {
            QStringList items;
            QSet<QString> seen;
            for (const QJsonValue &v : arr) {
                const QString s = v.toString();
                if (!seen.contains(s)) {
                    seen.insert(s);
                    items.append(s);
                }
            }
            return items.join(u',');
        };
        if (quickSettings->contains(u"tileOrder"_s)) {
            updates.insert(u"tileOrder"_s, joinTiles(quickSettings->value(u"tileOrder"_s).toArray()));
        }
        if (quickSettings->contains(u"hiddenTiles"_s)) {
            updates.insert(u"hiddenTiles"_s, joinTiles(quickSettings->value(u"hiddenTiles"_s).toArray()));
        }
        if (quickSettings->contains(u"addedTiles"_s)) {
            updates.insert(u"addedTiles"_s, joinTiles(quickSettings->value(u"addedTiles"_s).toArray()));
        }
        if (quickSettings->contains(u"popupWidth"_s)) {
            updates.insert(u"popupWidth"_s, quickSettings->value(u"popupWidth"_s).toInt(s_quickSettingsWidthDefault));
        }
    }
    if (snippets) {
        QJsonArray normalized;
        snippetsProblem(*snippets, &normalized);
        updates.insert(u"clipboardSnippets"_s, QString::fromUtf8(QJsonDocument(normalized).toJson(QJsonDocument::Compact)));
    }
    if (updates.isEmpty()) {
        return;
    }
    if (!m_shellRunning) {
        notes->append(i18nc("@info", "Quick Settings layout and snippets were skipped because the Plasma desktop is not running."));
        return;
    }
    bool ok = false;
    const QString script = s_writeQuickSettingsBatchScript.arg(jsJsonLiteral(QJsonDocument(updates)));
    const QString result = evaluateShellScript(script, &ok);
    if (!ok) {
        notes->append(i18nc("@info %1 reason", "Quick Settings layout could not be updated: %1", result));
        return;
    }
    bool countOk = false;
    const int updated = result.trimmed().toInt(&countOk);
    if (!countOk) {
        notes->append(i18nc("@info %1 output", "Quick Settings layout update returned an unexpected response: %1", result));
    } else if (updated == 0) {
        notes->append(i18nc("@info", "No Quick Settings widget was found in the running panels, so Quick Settings and snippets were skipped."));
    }
}

bool PlasmaFusionKcm::settingsFileAvailable() const
{
    return !layoutScriptPath(u"export-layout.js"_s).isEmpty() && !layoutScriptPath(u"import-layout.js"_s).isEmpty();
}

bool PlasmaFusionKcm::readExport(ExportRead *read, bool forSharing)
{
    QFile script(layoutScriptPath(u"export-layout.js"_s));
    if (script.fileName().isEmpty() || !script.open(QIODevice::ReadOnly)) {
        addError(i18nc("@info", "The settings cannot be exported: the Global Theme's export-layout.js is not installed."));
        return false;
    }
    bool ok = false;
    const QString result = evaluateShellScript(QString::fromUtf8(script.readAll()), &ok);
    QJsonObject layout = QJsonDocument::fromJson(result.toUtf8()).object();
    if (!ok) {
        // The shell's output can hold anything the panels hold.
        addError(forSharing ? i18nc("@info", "The panels could not be read.") : i18nc("@info", "The panels could not be read: %1", result));
        return false;
    }
    if (layout.value(u"version"_s).toInt() == 1 && layout.value(u"panels"_s).toArray().isEmpty()) {
        addError(i18nc("@info", "The settings were not exported: no panel is on a connected screen."));
        return false;
    }
    const QString problem = layoutProblem(layout);
    if (!problem.isEmpty()) {
        addError(forSharing ? i18nc("@info", "The panels could not be read.") : i18nc("@info %1 reason", "The panels could not be read: %1.", problem));
        return false;
    }
    stripNonPortableQuickSettingsFromLayout(&layout);

    // What is applied (m_saved), as the panels are, plus schema v2 portable sections.
    bool tooManyAppPairs = false;
    const QJsonArray appPairs = exportAppPairsSection(&tooManyAppPairs);
    if (tooManyAppPairs) {
        addError(i18nc("@info %1 limit",
                       "The settings were not exported: more than %1 saved app pairs were found. Remove unused app pairs and try again.",
                       s_appPairsMax));
        return false;
    }
    QString workspaceSetsError;
    const QJsonArray workspaceSets = exportWorkspaceSetsSection(&workspaceSetsError);
    if (!workspaceSetsError.isEmpty() && !forSharing) {
        addError(i18nc("@info %1 reason", "The settings were not exported: workspace sets could not be read: %1.", workspaceSetsError));
        return false;
    }
    QString desktopLayoutsError;
    const QJsonObject desktopLayouts = exportDesktopLayoutsSection(&desktopLayoutsError);
    if (!desktopLayoutsError.isEmpty()) {
        addError(forSharing ? i18nc("@info", "The settings were not exported: desktop layouts could not be read.")
                            : i18nc("@info %1 reason", "The settings were not exported: desktop layouts could not be read: %1.", desktopLayoutsError));
        return false;
    }
    bool shortcutsIncomplete = false;
    QJsonObject root{
        {u"format"_s, s_format},
        {u"version"_s, s_version},
        {u"settings"_s, settingsToFile(m_saved)},
        {u"layout"_s, layout},
        {u"shortcuts"_s, exportShortcutsSection(&shortcutsIncomplete)},
        {u"appPairs"_s, appPairs},
        {u"desktopLayouts"_s, desktopLayouts},
    };
    // A copy for sharing can leave out Workspace Sets that cannot be read: they are not counted.
    if (workspaceSetsError.isEmpty()) {
        root.insert(u"workspaceSets"_s, workspaceSets);
    }
    QJsonObject quickSettings;
    QJsonArray snippets;
    bool qsFound = false;
    if (!readQuickSettingsAndSnippets(&quickSettings, &snippets, &qsFound)) {
        addError(i18nc("@info", "Quick Settings and clipboard snippets could not be read, so the settings were not exported."));
        return false;
    }
    if (qsFound) {
        root.insert(u"quickSettings"_s, quickSettings);
        root.insert(u"snippets"_s, snippets);
    }

    read->document = root;
    read->panelsAway = 0;
    for (const QJsonValue &reason : layout.value(u"left"_s).toArray()) {
        read->panelsAway += reason.toString() == u"screen" ? 1 : 0;
    }
    read->quickSettingsFound = qsFound;
    read->shortcutsIncomplete = shortcutsIncomplete;
    read->workspaceSetsUnreadable = !workspaceSetsError.isEmpty();
    return true;
}

bool PlasmaFusionKcm::writeSettingsFile(const QString &path, const QByteArray &bytes, bool forSharing)
{
    const auto fail = [&](const QString &reason) {
        if (!forSharing) {
            addError(i18nc("@info %1 file, %2 reason", "%1 could not be written: %2", path, reason));
            return false;
        }
        const QString plain = reasonWithoutPath(reason, path);
        addError(plain.isEmpty() ? i18nc("@info", "The copy for sharing could not be written.")
                                 : i18nc("@info %1 reason", "The copy for sharing could not be written: %1", plain));
        return false;
    };
    QSaveFile out(path);
    if (!out.open(QIODevice::WriteOnly)) {
        return fail(out.errorString());
    }
    constexpr QFileDevice::Permissions ownerMask = QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadUser | QFileDevice::WriteUser;
    if (!out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) || (out.permissions() & ~ownerMask) != 0) {
        const QString reason = out.errorString().isEmpty() ? i18nc("@info reason", "owner-only permissions could not be set") : out.errorString();
        out.cancelWriting();
        return fail(reason);
    }
    const QString commitCheck = checkWritableTarget(path);
    if (!commitCheck.isEmpty()) {
        out.cancelWriting();
        return fail(commitCheck);
    }
    if (out.write(bytes) < 0 || !out.commit()) {
        return fail(out.errorString());
    }
    return true;
}

QString PlasmaFusionKcm::exportNotes(const ExportRead &read)
{
    QString notes;
    if (read.panelsAway > 0) {
        notes += u' '
            + i18ncp("@info",
                     "A panel of a screen that is not connected is not in the file.",
                     "%1 panels of screens that are not connected are not in the file.",
                     read.panelsAway);
    }
    if (!read.quickSettingsFound) {
        notes += u' ' + i18nc("@info", "No Quick Settings widget was found, so its tile layout and snippets were left out.");
    }
    if (read.shortcutsIncomplete) {
        notes += u' ' + i18nc("@info", "Some global shortcuts could not be read and were left out.");
    }
    return notes;
}

bool PlasmaFusionKcm::exportSettings(const QString &location)
{
    if (busy()) {
        return false;
    }
    setErrorText(QString());
    setInfoText(QString());
    if (!m_shellRunning) {
        addError(i18nc("@info", "The settings cannot be exported while the Plasma desktop is not running."));
        return false;
    }
    const QString path = localPath(location);
    if (path.isEmpty()) {
        addError(i18nc("@info", "The settings can only be saved in a local file."));
        return false;
    }
    const QString targetProblem = checkWritableTarget(path);
    if (!targetProblem.isEmpty()) {
        addError(i18nc("@info %1 file, %2 reason", "%1 could not be written: %2", path, targetProblem));
        return false;
    }
    ExportRead read;
    if (!readExport(&read, false)) {
        return false;
    }

    // No file an import refuses (readSettingsFile takes at most s_maxFileSize).
    const QByteArray bytes = QJsonDocument(read.document).toJson(QJsonDocument::Indented);
    if (bytes.size() > s_maxFileSize) {
        addError(i18nc("@info %1 size, %2 limit, in MiB",
                       "The settings were not exported: the file would be %1 MiB, more than the %2 MiB an import takes.",
                       QString::number(double(bytes.size()) / (1024 * 1024), 'f', 1),
                       QString::number(s_maxFileSize / (1024 * 1024))));
        return false;
    }
    if (!writeSettingsFile(path, bytes, false)) {
        return false;
    }
    setInfoText(i18nc("@info %1 file", "Your settings are saved in %1.", path) + exportNotes(read));
    return true;
}

namespace
{
// The sections of a settings file, in the order and with the names of plasma-fusion export
// (tools/device/profile-io.py: ALL_SECTIONS, SECTION_CLI_NAMES).
struct SharingSection {
    QString key;
    QString name;
};

const QList<SharingSection> &sharingSectionList()
{
    static const QList<SharingSection> sections = {
        {u"settings"_s, u"settings"_s},
        {u"layout"_s, u"layout"_s},
        {u"shortcuts"_s, u"shortcuts"_s},
        {u"appPairs"_s, u"app-pairs"_s},
        {u"workspaceSets"_s, u"workspace-sets"_s},
        {u"desktopLayouts"_s, u"desktop-layouts"_s},
        {u"quickSettings"_s, u"quick-settings"_s},
        {u"snippets"_s, u"snippets"_s},
    };
    return sections;
}

QString sharingSectionLabel(const QString &key)
{
    if (key == u"settings") {
        return i18nc("@label section of the settings file", "Settings");
    }
    if (key == u"layout") {
        return i18nc("@label section of the settings file", "Panels");
    }
    if (key == u"shortcuts") {
        return i18nc("@label section of the settings file", "Shortcuts");
    }
    if (key == u"appPairs") {
        return i18nc("@label section of the settings file", "App Pairs");
    }
    if (key == u"workspaceSets") {
        return i18nc("@label section of the settings file", "Workspace Sets");
    }
    if (key == u"desktopLayouts") {
        return i18nc("@label section of the settings file", "Desktop layouts");
    }
    if (key == u"quickSettings") {
        return i18nc("@label section of the settings file", "Quick Settings");
    }
    return i18nc("@label section of the settings file", "Clipboard snippets");
}

// How many entries a section of the file holds, said as a count (never what they are).
QString sharingSectionCount(const QString &key, int count)
{
    if (key == u"settings") {
        return i18ncp("@info count", "%1 setting", "%1 settings", count);
    }
    if (key == u"shortcuts") {
        return i18ncp("@info count", "%1 shortcut", "%1 shortcuts", count);
    }
    if (key == u"appPairs") {
        return i18ncp("@info count", "%1 pair", "%1 pairs", count);
    }
    if (key == u"workspaceSets") {
        return i18ncp("@info count", "%1 set", "%1 sets", count);
    }
    if (key == u"desktopLayouts") {
        return i18ncp("@info count", "%1 desktop", "%1 desktops", count);
    }
    if (key == u"quickSettings") {
        // An empty tile order is the release's default order of every tile (the Quick Settings
        // widget's tiles.js), not a widget without tiles.
        if (count == 0) {
            return i18nc("@info", "Default tile order");
        }
        return i18ncp("@info count", "Custom order of %1 tile", "Custom order of %1 tiles", count);
    }
    return i18ncp("@info count", "%1 snippet", "%1 snippets", count);
}

// How many entries a section the copy leaves out holds (only the snippets and the Workspace Sets
// can be left out).
QString sharingSectionLeftOut(const QString &key, int count)
{
    if (key == u"workspaceSets") {
        return i18ncp("@info count", "Left out (%1 set)", "Left out (%1 sets)", count);
    }
    return i18ncp("@info count", "Left out (%1 snippet)", "Left out (%1 snippets)", count);
}
} // namespace

void PlasmaFusionKcm::updateSharingCopy()
{
    SharingPreview &preview = *m_sharing;
    const QJsonObject &read = preview.read.document;
    const bool setsReadable = !preview.read.workspaceSetsUnreadable;
    const bool withSnippets = m_sharingIncludeSnippets && read.contains(u"snippets"_s);
    const bool withSets = m_sharingIncludeWorkspaceSets && setsReadable;
    QJsonObject doc = read;
    if (!withSnippets) {
        doc.remove(u"snippets"_s);
    }
    if (!withSets) {
        doc.remove(u"workspaceSets"_s);
    }

    QString problem;
    int removed = 0;
    if (m_sharingIncludeWorkspaceSets && !setsReadable) {
        problem = i18nc("@info", "The Workspace Sets could not be read, so they cannot be included.");
    } else if (!withSets) {
        const QString remedy = i18nc("@info", "Remove that from the panel, or include the Workspace Sets.");
        QJsonObject layout = doc.value(u"layout"_s).toObject();
        const QString reason = filterWorkspaceSetReferences(&layout, &removed);
        if (!reason.isEmpty()) {
            problem = reason + u' ' + remedy;
            removed = 0;
        } else {
            doc.insert(u"layout"_s, layout);
            // A set named elsewhere, such as an App Pair that opens one, has no entry to drop.
            for (const SharingSection &section : sharingSectionList()) {
                if (doc.contains(section.key) && namesWorkspaceSet(compactJson(doc.value(section.key)))) {
                    problem = i18nc("@info %1 section of the settings file",
                                    "Something in %1 opens a Workspace Set. Remove that reference, or include the Workspace Sets.",
                                    sharingSectionLabel(section.key));
                    break;
                }
            }
        }
    }
    QByteArray bytes;
    if (problem.isEmpty()) {
        // The limit applies to the copy chosen: one without the Workspace Sets can be far smaller.
        bytes = QJsonDocument(doc).toJson(QJsonDocument::Indented);
        if (bytes.size() > s_maxFileSize) {
            problem = i18nc("@info %1 size, %2 limit, in MiB",
                            "The copy would be %1 MiB, more than the %2 MiB an import takes.",
                            QString::number(double(bytes.size()) / (1024 * 1024), 'f', 1),
                            QString::number(s_maxFileSize / (1024 * 1024)));
            bytes.clear();
        }
    }

    QVariantList rows;
    for (const SharingSection &section : sharingSectionList()) {
        const bool unreadable = section.key == u"workspaceSets" && !setsReadable;
        if (!read.contains(section.key) && !unreadable) {
            continue;
        }
        const QJsonValue value = read.value(section.key);
        const bool included = doc.contains(section.key);
        QVariantMap row{
            {u"section"_s, section.name},
            {u"label"_s, sharingSectionLabel(section.key)},
            {u"included"_s, included},
            {u"optional"_s, section.key == u"snippets" || section.key == u"workspaceSets"},
            {u"readable"_s, !unreadable},
        };
        QString summary;
        if (section.key == u"layout") {
            const QJsonArray panels = value.toObject().value(u"panels"_s).toArray();
            int widgets = 0;
            for (const QJsonValue &panel : panels) {
                widgets += int(panel.toObject().value(u"widgets"_s).toArray().size());
            }
            row.insert(u"panels"_s, int(panels.size()));
            row.insert(u"widgets"_s, widgets);
            row.insert(u"referencesRemoved"_s, removed);
            // The translator joins the counts: a list separator differs between languages.
            const QString panelCount = i18ncp("@info count", "%1 panel", "%1 panels", int(panels.size()));
            const QString widgetCount = i18ncp("@info count", "%1 widget", "%1 widgets", widgets);
            if (removed > 0) {
                summary = i18nc("@info %1 count of panels, %2 count of widgets, %3 count of Workspace Set references removed",
                                "%1, %2, %3",
                                panelCount,
                                widgetCount,
                                i18ncp("@info count", "%1 Workspace Set reference removed", "%1 Workspace Set references removed", removed));
            } else {
                summary = i18nc("@info %1 count of panels, %2 count of widgets", "%1, %2", panelCount, widgetCount);
            }
        } else if (!unreadable) {
            const int count = section.key == u"quickSettings" ? int(value.toObject().value(u"tileOrder"_s).toArray().size())
                : value.isObject()                            ? int(value.toObject().size())
                                                              : int(value.toArray().size());
            row.insert(u"count"_s, count);
            summary = included ? sharingSectionCount(section.key, count) : sharingSectionLeftOut(section.key, count);
        } else {
            summary = i18nc("@info", "Left out (could not be read)");
        }
        row.insert(u"summary"_s, summary);
        rows.append(row);
    }

    preview.sections = rows;
    preview.copy = bytes;
    preview.problem = problem;
}

void PlasmaFusionKcm::discardSharingPreview()
{
    m_sharing.reset();
    m_sharingIncludeSnippets = false;
    m_sharingIncludeWorkspaceSets = false;
    Q_EMIT sharingChanged();
}

bool PlasmaFusionKcm::previewSharingExport()
{
    discardSharingPreview();
    if (busy()) {
        return false;
    }
    setErrorText(QString());
    setInfoText(QString());
    if (!m_shellRunning) {
        addError(i18nc("@info", "The settings cannot be exported while the Plasma desktop is not running."));
        return false;
    }
    ExportRead read;
    if (!readExport(&read, true)) {
        return false;
    }
    m_sharing.emplace();
    m_sharing->read = std::move(read);
    updateSharingCopy();
    Q_EMIT sharingChanged();
    return true;
}

bool PlasmaFusionKcm::exportForSharing(const QString &location)
{
    // One copy per preview, saved or not: nothing read stays in memory after this.
    const std::optional<SharingPreview> held = std::exchange(m_sharing, std::nullopt);
    discardSharingPreview();
    if (busy()) {
        return false;
    }
    setErrorText(QString());
    setInfoText(QString());
    if (!held) {
        addError(i18nc("@info", "The copy for sharing was not saved: preview it first."));
        return false;
    }
    const SharingPreview &preview = *held;
    if (!preview.problem.isEmpty()) {
        addError(i18nc("@info %1 reason", "The copy for sharing was not saved. %1", preview.problem));
        return false;
    }
    const QString path = localPath(location);
    if (path.isEmpty()) {
        addError(i18nc("@info", "The settings can only be saved in a local file."));
        return false;
    }
    const QString targetProblem = checkWritableTarget(path);
    if (!targetProblem.isEmpty()) {
        addError(i18nc("@info %1 reason", "The copy for sharing could not be written: %1", targetProblem));
        return false;
    }
    if (!writeSettingsFile(path, preview.copy, true)) {
        return false;
    }
    setInfoText(
        i18nc("@info", "The copy for sharing is saved.") + exportNotes(preview.read) + u' '
        + i18nc("@info", "Widget settings, such as pinned files and folders or Quick Key labels, are copied as they are: read the file before sharing it."));
    return true;
}

void PlasmaFusionKcm::cancelSharingExport()
{
    discardSharingPreview();
}

QVariantList PlasmaFusionKcm::sharingSections() const
{
    return m_sharing ? m_sharing->sections : QVariantList();
}

bool PlasmaFusionKcm::sharingIncludeSnippets() const
{
    return m_sharingIncludeSnippets;
}

void PlasmaFusionKcm::setSharingIncludeSnippets(bool include)
{
    if (m_sharingIncludeSnippets == include) {
        return;
    }
    m_sharingIncludeSnippets = include;
    if (m_sharing) {
        updateSharingCopy();
    }
    Q_EMIT sharingChanged();
}

bool PlasmaFusionKcm::sharingIncludeWorkspaceSets() const
{
    return m_sharingIncludeWorkspaceSets;
}

void PlasmaFusionKcm::setSharingIncludeWorkspaceSets(bool include)
{
    if (m_sharingIncludeWorkspaceSets == include) {
        return;
    }
    m_sharingIncludeWorkspaceSets = include;
    if (m_sharing) {
        updateSharingCopy();
    }
    Q_EMIT sharingChanged();
}

QString PlasmaFusionKcm::sharingProblem() const
{
    return m_sharing ? m_sharing->problem : QString();
}

void PlasmaFusionKcm::importSettings(const QString &location)
{
    if (busy()) {
        return;
    }
    setErrorText(QString());
    setInfoText(QString());
    const QString path = localPath(location);
    const QString name = path.isEmpty() ? location : QFileInfo(path).fileName();
    QJsonObject file;
    const QString problem = readSettingsFile(path, &file);
    if (!problem.isEmpty()) {
        addError(i18nc("@info %1 file, %2 reason", "%1 cannot be imported: %2.", name, problem));
        return;
    }

    const bool hasLayout = file.contains(u"layout"_s);
    const bool hasSettings = file.contains(u"settings"_s);
    const bool hasQuickSettings = file.contains(u"quickSettings"_s);
    const bool hasSnippets = file.contains(u"snippets"_s);
    const bool hasShortcuts = file.contains(u"shortcuts"_s);
    const bool hasAppPairs = file.contains(u"appPairs"_s);
    const bool hasWorkspaceSets = file.contains(u"workspaceSets"_s);
    const bool hasDesktopLayouts = file.contains(u"desktopLayouts"_s);

    QString importScript;
    if (hasLayout) {
        if (!m_shellRunning) {
            addError(i18nc("@info", "The settings cannot be imported while the Plasma desktop is not running."));
            return;
        }
        QFile script(layoutScriptPath(u"import-layout.js"_s));
        if (script.fileName().isEmpty() || !script.open(QIODevice::ReadOnly)) {
            addError(i18nc("@info", "The settings cannot be imported: the Global Theme's import-layout.js is not installed."));
            return;
        }
        importScript = QString::fromUtf8(script.readAll());
    }
    setBusy(true);

    // 1. Settings (as if set on the page, then applied against the saved state so unrelated pending
    // UI edits are never silently committed).
    QStringList notes;
    int notTaken = 0;
    if (hasSettings) {
        const QJsonObject settings = file.value(u"settings"_s).toObject();
        if (!(m_current == m_saved) || !m_launcherMixedSet.isEmpty()) {
            m_current = m_saved;
            m_launcherMixedSet.clear();
            Q_EMIT stateChanged();
            setNeedsSave(false);
        }
        notTaken = settingsFromFile(settings, &notes);
        save();
        notTaken += applyFileDecoration(settings, &notes);
        keepPanelChoices(settings);
    }

    // 2. App Pairs (before panel rebuild so dock launchers resolve their desktop IDs immediately
    // and any ID remap can update dock pins in the imported layout).
    QHash<QString, QString> pairIdRemap;
    int appPairsWritten = 0;
    QStringList appPairNotes;
    if (hasAppPairs) {
        pairIdRemap = importAppPairsSection(file.value(u"appPairs"_s).toArray(), &appPairNotes, &appPairsWritten);
        notes << appPairNotes;
    }
    int workspaceSetsWritten = 0;
    QStringList workspaceSetNotes;
    if (hasWorkspaceSets) {
        importWorkspaceSetsSection(file.value(u"workspaceSets"_s).toArray(), &workspaceSetNotes, &workspaceSetsWritten);
        notes << workspaceSetNotes;
    }
    int desktopLayoutsWritten = 0;
    QStringList desktopLayoutNotes;
    if (hasDesktopLayouts) {
        importDesktopLayoutsSection(file.value(u"desktopLayouts"_s).toObject(), &desktopLayoutNotes, &desktopLayoutsWritten);
        notes << desktopLayoutNotes;
        if (desktopLayoutsWritten > 0) {
            reconfigureKWin(false);
        }
    }

    // 3. Panels (when layout is present).
    QString qsBackupPath;
    const auto partialFailureSuffix = [&]() -> QString {
        QStringList skipped;
        if (hasQuickSettings) {
            skipped << i18nc("@item section name", "Quick Settings");
        }
        if (hasSnippets) {
            skipped << i18nc("@item section name", "snippets");
        }
        if (hasShortcuts) {
            skipped << i18nc("@item section name", "shortcuts");
        }
        QStringList parts;
        if (hasSettings) {
            parts << i18nc("@info", "Settings from the file were already applied.");
        }
        if (appPairsWritten > 0) {
            parts << i18ncp("@info", "1 app pair was written.", "%1 app pairs were written.", appPairsWritten);
        }
        parts << appPairNotes;
        if (workspaceSetsWritten > 0) {
            parts << i18ncp("@info", "1 workspace set was written.", "%1 workspace sets were written.", workspaceSetsWritten);
        }
        parts << workspaceSetNotes;
        if (desktopLayoutsWritten > 0) {
            parts << i18ncp("@info", "1 desktop layout was written.", "%1 desktop layouts were written.", desktopLayoutsWritten);
        }
        parts << desktopLayoutNotes;
        if (!qsBackupPath.isEmpty()) {
            parts << i18nc("@info %1 file path", "A backup of local Quick Settings state and snippets was kept at %1.", qsBackupPath);
        }
        if (!skipped.isEmpty()) {
            parts << i18nc("@info %1 comma-separated section names", "Remaining sections were skipped: %1.", skipped.join(u", "_s));
        }
        return parts.isEmpty() ? QString() : (u' ' + parts.join(u' '));
    };

    QJsonValue ids;
    QJsonValue widgetsBefore;
    QJsonObject answer;
    QJsonObject preservedLocalQs;
    QJsonArray legacySnippets;
    bool hasLegacySnippets = false;
    if (hasLayout) {
        bool ok = false;
        const QJsonObject now = widgetShortcuts(&ok);
        if (!ok) {
            addError(i18nc("@info", "The Plasma desktop did not answer.") + partialFailureSuffix());
            setBusy(false);
            return;
        }
        // Snapshot local device-specific Quick Settings keys before panel replacement so layout-only
        // imports never lose VPN/Bluetooth/airplane state or local snippets. Abort before panel
        // removal if the snapshot call fails or returns invalid JSON.
        bool qsSnapOk = false;
        const QString qsSnapStr = evaluateShellScript(s_readQuickSettingsScript, &qsSnapOk);
        const QJsonDocument qsSnapDoc = QJsonDocument::fromJson(qsSnapStr.toUtf8());
        if (!qsSnapOk || !qsSnapDoc.isObject() || !qsSnapDoc.object().value(u"found"_s).isBool()) {
            addError(i18nc("@info", "Quick Settings could not be read before replacing the panels, so the panels were left unchanged.")
                     + partialFailureSuffix());
            setBusy(false);
            return;
        }
        const QJsonObject qsSnap = qsSnapDoc.object();
        if (qsSnap.value(u"found"_s).toBool()) {
            for (const QString &localKey : {u"lastVpnConnection"_s, u"lockedA2dpDevices"_s, u"airplaneRestore"_s, u"clipboardSnippets"_s}) {
                const QString val = qsSnap.value(localKey).toString();
                if (!val.isEmpty()) {
                    preservedLocalQs.insert(localKey, val);
                }
            }
        }
        if (!preservedLocalQs.isEmpty() && !writeQuickSettingsBackupFile(preservedLocalQs, &qsBackupPath)) {
            addError(i18nc("@info", "Local Quick Settings state could not be backed up before replacing the panels, so the panels were left unchanged.")
                     + partialFailureSuffix());
            setBusy(false);
            return;
        }

        QJsonObject layout = file.value(u"layout"_s).toObject();
        if (file.value(u"version"_s).toInt() == 1 && !hasSnippets) {
            legacySnippets = extractLegacySnippetsFromLayout(layout, &hasLegacySnippets);
        }
        stripNonPortableQuickSettingsFromLayout(&layout);
        if (!pairIdRemap.isEmpty()) {
            remapLayoutAppPairIds(&layout, pairIdRemap);
        }
        ids = now.value(u"ids"_s);
        widgetsBefore = now.value(u"widgets"_s);

        const QString layoutLine = u"var LAYOUT = "_s + jsJsonLiteral(QJsonDocument(layout)) + u";\n"_s;
        const QString result = evaluateShellScript(layoutLine + u"var PHASE = \"remove\";\n"_s + importScript, &ok);
        const QJsonObject removed = QJsonDocument::fromJson(result.toUtf8()).object();
        if (!ok || !removed.value(u"removed"_s).isDouble()) {
            addError(i18nc("@info %1 reason", "The panels could not be imported: %1", ok ? removed.value(u"error"_s).toString(result) : result)
                     + partialFailureSuffix());
            setBusy(false);
            requestShellState();
            return;
        }
        waitWithoutInput(500);
        const QString added = evaluateShellScript(layoutLine + u"var PHASE = \"add\";\n"_s + importScript, &ok);
        answer = QJsonDocument::fromJson(added.toUtf8()).object();
        if (!ok || !answer.value(u"panels"_s).isDouble()) {
            addError(i18nc("@info %1 reason",
                           "The panels of the file could not be added: %1. Reset Fusion layout brings Plasma Fusion's panels back.",
                           ok ? answer.value(u"error"_s).toString(added) : added)
                     + partialFailureSuffix());
            setBusy(false);
            requestShellState();
            return;
        }
        waitWithoutInput(1000);
        if (!preservedLocalQs.isEmpty()) {
            bool restoreOk = false;
            const QString restoreOut = evaluateShellScript(s_writeQuickSettingsBatchScript.arg(jsJsonLiteral(QJsonDocument(preservedLocalQs))), &restoreOk);
            bool numOk = false;
            const int updatedWidgets = restoreOut.trimmed().toInt(&numOk);
            if (restoreOk && numOk && updatedWidgets > 0) {
                // Plasma persists applet writeConfig() asynchronously without reporting disk flush
                // errors back through evaluateScript, so retain the per-import recovery copy.
                if (!qsBackupPath.isEmpty()) {
                    notes.append(i18nc("@info %1 file path", "A recovery backup of previous Quick Settings state and snippets was kept at %1.", qsBackupPath));
                }
            } else {
                notes.append(i18nc("@info %1 file path",
                                   "Local Quick Settings state and snippets could not be restored to the new panels; a backup was kept at %1.",
                                   qsBackupPath));
            }
        }
        // Release shortcuts held by removed panel widgets before preflighting imported global
        // shortcuts, so a key freed by removing a destination widget is immediately available.
        if (hasShortcuts) {
            bool afterOk = false;
            const QJsonObject afterWidgets = widgetShortcuts(&afterOk);
            if (afterOk) {
                QSet<int> liveIds;
                for (const QJsonValue &idVal : afterWidgets.value(u"ids"_s).toArray()) {
                    liveIds.insert(idVal.toInt());
                }
                for (const QJsonValue &value : widgetsBefore.toArray()) {
                    const QJsonObject widget = value.toObject();
                    const int id = widget.value(u"id"_s).toInt();
                    if (widget.value(u"key"_s).toString().isEmpty() || liveIds.contains(id)) {
                        continue;
                    }
                    kgaUnregisterShortcut(u"plasmashell"_s, QString(u"activate widget "_s + QString::number(id)));
                }
            }
        }
    }

    // 4. Quick Settings tile layout/width & clipboard snippets (after panel rebuild so layout never clobbers them).
    const bool applySnippets = hasSnippets || hasLegacySnippets;
    if (hasQuickSettings || applySnippets) {
        const QJsonObject qsObj = hasQuickSettings ? file.value(u"quickSettings"_s).toObject() : QJsonObject();
        const QJsonArray snArr = hasSnippets ? file.value(u"snippets"_s).toArray() : legacySnippets;
        applyQuickSettingsAndSnippets(hasQuickSettings ? &qsObj : nullptr, applySnippets ? &snArr : nullptr, &notes);
    }

    // 5. Allowlisted global shortcuts (preflighted two-pass conflict-safe import).
    if (hasShortcuts) {
        int adoptedPreset = 0;
        if (hasSettings) {
            const QJsonValue pv = file.value(u"settings"_s).toObject().value(u"tilingShortcutPreset"_s);
            if (pv.isDouble()) {
                const int pInt = pv.toInt(0);
                if (double(pInt) == pv.toDouble() && pInt >= 1 && pInt <= 2) {
                    adoptedPreset = pInt;
                }
            }
        }
        importShortcutsSection(file.value(u"shortcuts"_s).toArray(), &notes, adoptedPreset);
    }

    QStringList outcome{i18nc("@info %1 file name", "The settings of %1 are in place.", name)};
    if (hasLayout) {
        QStringList notInstalled;
        for (const QJsonValue &type : answer.value(u"notInstalled"_s).toArray()) {
            notInstalled << type.toString();
        }
        if (!notInstalled.isEmpty()) {
            outcome << i18nc("@info %1 list of widget ids", "Widgets that are not installed here were left out: %1.", notInstalled.join(u", "_s));
        }
        const int leftOut = answer.value(u"leftOut"_s).toInt();
        if (leftOut > 0) {
            outcome << i18ncp("@info",
                              "A panel was left out: its screen is not connected, and the first screen has a panel at that edge.",
                              "%1 panels were left out: their screens are not connected, and the first screen has panels at those edges.",
                              leftOut);
        }
    }
    if (notTaken > 0) {
        outcome << i18ncp("@info",
                          "One setting in the file has a value this version does not take; it stays as it was.",
                          "%1 settings in the file have values this version does not take; they stay as they were.",
                          notTaken);
    }
    outcome << notes;

    if (hasLayout) {
        finishResetLayout(QJsonObject{{u"ids"_s, ids}, {u"widgets"_s, widgetsBefore}, {u"assign"_s, answer.value(u"keys"_s).toArray()}},
                          true,
                          outcome.join(u' '));
    } else {
        setInfoText(outcome.join(u' '));
        setBusy(false);
        if (m_shellRunning) {
            requestShellState();
        }
    }
}
