/*
    Plasma Fusion settings module: the Appearance page of the Plasma Fusion design.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "kcm.h"
#include "kcm_p.h"

#include <KConfig>
#include <KConfigGroup>
#include <KLocalizedString>
#include <KPluginFactory>
#include <KPluginMetaData>
#include <KSharedConfig>

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
#include <QDBusVariant>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QThread>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

using namespace Qt::StringLiterals;
using namespace PlasmaFusion;

K_PLUGIN_CLASS_WITH_JSON(PlasmaFusionKcm, "kcm_plasmafusion.json")

Q_LOGGING_CATEGORY(KCM_PLASMAFUSION, "org.plasmafusion.kcm", QtInfoMsg)

namespace
{
// The Plasma Fusion decoration's options file (the decoration's names are in kcm_p.h).
const QString s_decorationConfigGroup = u"Decoration"_s;

// KWin ElectricBorder values: the top-left corner, and no screen edge.
constexpr int s_hotCornerOn = 7;
constexpr int s_hotCornerOff = 9;

const QStringList s_buttonStyleNames = {u"RightGlyphs"_s, u"LeftCircles"_s, u"ShowOnHover"_s};

// The snap script's touchpad gestures (its contents/ui/Gestures.js): the kwinrc keys and the names
// of the actions, in GestureAction's order.
const QString s_snapScriptGroup = u"Script-plasmafusion-snap"_s;
const QStringList s_gestureActionNames =
    {u"none"_s, u"overview"_s, u"desktop"_s, u"grid"_s, u"windows"_s, u"launcher"_s, u"quicksettings"_s, u"notifications"_s, u"snaplayouts"_s};
const QStringList s_glassNames = {u"Full"_s, u"Reduced"_s, u"Solid"_s};

int buttonStyleFromName(const QString &name)
{
    return s_buttonStyleNames.indexOf(name);
}

int glassFromName(const QString &name)
{
    for (int i = 0; i < s_glassNames.size(); ++i) {
        if (s_glassNames.at(i).compare(name, Qt::CaseInsensitive) == 0) {
            return i;
        }
    }
    return PlasmaFusionKcm::GlassFull;
}

QString expectedAuroraeTheme(bool light, int buttonStyle)
{
    QString theme = light ? u"PlasmaFusionLight"_s : u"PlasmaFusionDark"_s;
    if (buttonStyle == PlasmaFusionKcm::LeftCircles) {
        theme += u"-Left"_s;
    }
    return theme;
}

// Logical PCRE patterns for KWin's wmclass regex match (KConfig escapes '\' to '\\' on disk).
const QString s_shadowCsdChromiumPattern =
    uR"((?i)^(google-chrome(-stable|-beta|-unstable|-dev|-canary)?|com\.google\.Chrome|chromium(-browser|-freeworld|-beta|-dev)?|org\.chromium\.Chromium|brave-browser(-beta|-nightly)?|com\.brave\.Browser|microsoft-edge(-stable|-beta|-dev|-canary)?|com\.microsoft\.Edge|vivaldi(-stable|-snapshot)?|com\.vivaldi\.Vivaldi|(chrome|chromium|chromium-browser|brave|msedge|vivaldi)-[a-p]{32}(-[A-Za-z0-9_.-]+)?)$)"_s;
const QString s_shadowCsdSteamPattern = uR"((?i)^(steam|steamwebhelper|com\.valvesoftware\.Steam)$)"_s;

struct ShadowCsdRuleSpec {
    const QString *uuid;
    const QString *description;
    const QString *wmclass;
};

QString shadowCsdStateDir()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + u"/plasma-fusion"_s;
}

bool probeKWinSupportsShadowStyle(const QString &kwinBinary)
{
    if (kwinBinary.isEmpty()) {
        return false;
    }
    QProcess proc;
    proc.start(kwinBinary, {u"--version"_s});
    if (!proc.waitForStarted(2000) || !proc.waitForFinished(3000)) {
        proc.kill();
        proc.waitForFinished(500);
        return false;
    }
    if (proc.exitStatus() != QProcess::NormalExit || proc.exitCode() != 0) {
        return false;
    }
    // Parse stdout only: Qt/locale warnings may be printed to stderr.
    const QString out = QString::fromLocal8Bit(proc.readAllStandardOutput());
    static const QRegularExpression versionRe(uR"((\d+)\.(\d+)(?:\.(\d+))?)"_s);
    const QRegularExpressionMatch m = versionRe.match(out);
    if (!m.hasMatch()) {
        return false;
    }
    bool okMajor = false;
    bool okMinor = false;
    const int major = m.captured(1).toInt(&okMajor);
    const int minor = m.captured(2).toInt(&okMinor);
    const int patch = m.captured(3).isEmpty() ? 0 : m.captured(3).toInt();
    if (!okMajor || !okMinor) {
        return false;
    }
    return major > 6 || (major == 6 && (minor > 7 || (minor == 7 && patch >= 90)));
}

class ShadowCsdLock
{
public:
    ShadowCsdLock() = default;
    ShadowCsdLock(const ShadowCsdLock &) = delete;
    ShadowCsdLock &operator=(const ShadowCsdLock &) = delete;
    ~ShadowCsdLock()
    {
        if (m_fd >= 0) {
            ::flock(m_fd, LOCK_UN);
            ::close(m_fd);
        }
    }

    QString lock(const QString &lockPath)
    {
        const QString dir = QFileInfo(lockPath).absolutePath();
        if (!QDir().mkpath(dir)) {
            return i18nc("@info %1 directory", "could not create %1", dir);
        }
        const QByteArray encoded = QFile::encodeName(lockPath);
        struct stat lst{};
        if (::lstat(encoded.constData(), &lst) == 0) {
            if (S_ISLNK(lst.st_mode)) {
                return i18nc("@info reason", "symbolic links are not supported");
            }
            if (!S_ISREG(lst.st_mode)) {
                return i18nc("@info reason", "the lock path is not a regular file");
            }
        }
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
        QDeadlineTimer lockDeadline(1000);
        while (::flock(fd, LOCK_EX | LOCK_NB) != 0) {
            if (errno == EINTR) {
                continue;
            }
            if (errno == EWOULDBLOCK) {
                if (lockDeadline.hasExpired()) {
                    ::close(fd);
                    return i18nc("@info reason", "window rules configuration is busy; try again");
                }
                QThread::msleep(20);
                continue;
            }
            const int err = errno;
            ::close(fd);
            return QString::fromLocal8Bit(std::strerror(err));
        }
        m_fd = fd;
        return {};
    }

private:
    int m_fd = -1;
};

QStringList parseRuleList(const QString &raw)
{
    QStringList out;
    for (const QString &part : raw.split(u',')) {
        const QString trimmed = part.trimmed();
        if (!trimmed.isEmpty() && !out.contains(trimmed)) {
            out.append(trimmed);
        }
    }
    return out;
}

bool localFileHasOrderDeleteMarker(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return false;
    }
    bool inGeneral = false;
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine()).trimmed();
        if (line.startsWith(u'[')) {
            QString hdr = line;
            while (hdr.endsWith(u']') && hdr.contains(u"[$"_s)) {
                const int idx = hdr.lastIndexOf(u"[$"_s);
                if (idx <= 0) {
                    break;
                }
                hdr = hdr.left(idx);
            }
            inGeneral = (hdr == u"[General]");
            continue;
        }
        if (!inGeneral || line.isEmpty() || line.startsWith(u'#')) {
            continue;
        }
        const int eq = line.indexOf(u'=');
        const QString key = (eq >= 0 ? line.left(eq) : line).trimmed();
        if (key.startsWith(u"Order[$"_s) && key.endsWith(u']') && key.mid(7, key.size() - 8).contains(u'd')) {
            return true;
        }
    }
    return false;
}

QStringList readInheritedKwinRulesOrder(const QString &userRulesPath, const QStringList &managedUuids, bool *hasExplicitOrder = nullptr)
{
    if (hasExplicitOrder) {
        *hasExplicitOrder = false;
    }
    if (localFileHasOrderDeleteMarker(userRulesPath)) {
        return {};
    }
    const QString configHome = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    QStringList dirs;
    if (!configHome.isEmpty()) {
        dirs.append(configHome + u"/kdedefaults"_s);
    }
    const QString xdgDirs = qEnvironmentVariable("XDG_CONFIG_DIRS");
    const QStringList rawDirs = xdgDirs.isEmpty() ? QStringList{u"/etc/xdg"_s} : xdgDirs.split(u':', Qt::SkipEmptyParts);
    for (QString d : rawDirs) {
        while (d.size() > 1 && d.endsWith(u'/')) {
            d.chop(1);
        }
        if (!d.isEmpty() && d != configHome && !dirs.contains(d)) {
            dirs.append(d);
        }
    }

    QStringList inherited;
    bool foundOrder = false;
    bool orderDeleted = false;
    QStringList fallbackRules;
    QStringList fallbackGroups;
    for (const QString &dir : dirs) {
        const QString layerPath = dir + u"/kwinrulesrc"_s;
        if (!QFileInfo::exists(layerPath)) {
            continue;
        }
        if (localFileHasOrderDeleteMarker(layerPath)) {
            orderDeleted = true;
            inherited.clear();
            break;
        }
        KConfig layer(layerPath, KConfig::SimpleConfig);
        const KConfigGroup gen(&layer, u"General"_s);
        if (gen.hasKey("Order")) {
            inherited = parseRuleList(gen.readEntry("Order", QString()));
            foundOrder = true;
            break;
        }
        if (fallbackRules.isEmpty() && gen.hasKey("rules")) {
            const QString raw = gen.readEntry("rules", QString()).trimmed();
            if (!raw.isEmpty()) {
                fallbackRules = parseRuleList(raw);
            }
        }
        QStringList layerGroups;
        for (const QString &grp : layer.groupList()) {
            if (grp != u"General" && !grp.startsWith(u'$') && !managedUuids.contains(grp)) {
                layerGroups.append(grp);
            }
        }
        std::reverse(layerGroups.begin(), layerGroups.end());
        for (const QString &grp : layerGroups) {
            if (!fallbackGroups.contains(grp)) {
                fallbackGroups.append(grp);
            }
        }
    }
    if (hasExplicitOrder) {
        *hasExplicitOrder = foundOrder || (!orderDeleted && !fallbackRules.isEmpty());
    }
    QStringList out = foundOrder ? inherited : (orderDeleted ? QStringList{} : (!fallbackRules.isEmpty() ? fallbackRules : fallbackGroups));
    for (const QString &uid : managedUuids) {
        out.removeAll(uid);
    }
    return out;
}
} // namespace

QString PlasmaFusion::jsString(const QString &value)
{
    QString out = u"\""_s;
    for (const QChar c : value) {
        switch (c.unicode()) {
        case '"':
            out += u"\\\""_s;
            break;
        case '\\':
            out += u"\\\\"_s;
            break;
        case '\n':
            out += u"\\n"_s;
            break;
        // Line and paragraph separators end a string literal for QJSEngine (Qt 6.11.2), which
        // plasmashell runs desktop scripts in.
        case 0x2028:
            out += u"\\u2028"_s;
            break;
        case 0x2029:
            out += u"\\u2029"_s;
            break;
        default:
            if (c.unicode() < 0x20) {
                out += u"\\u"_s + QString::number(c.unicode(), 16).rightJustified(4, u'0');
            } else {
                out += c;
            }
        }
    }
    return out + u'"';
}

bool PlasmaFusion::isValidDesktopLayoutName(const QString &value)
{
    return s_tilingDefaultLayouts.contains(value);
}

bool PlasmaFusion::isValidAutoFloatApps(const QString &value)
{
    if (value.size() > s_tilingAutoFloatMaxLength) {
        return false;
    }
    for (const QChar c : value) {
        const ushort u = c.unicode();
        if (u < 0x20 || u == 0x7F || u == 0x2028 || u == 0x2029) {
            return false;
        }
    }
    int count = 0;
    for (const QString &part : value.split(u',')) {
        const QString item = part.trimmed();
        if (item.isEmpty()) {
            continue;
        }
        if (item.size() > s_tilingAutoFloatMaxEntryLength || ++count > s_tilingAutoFloatMaxEntries) {
            return false;
        }
    }
    return normalizeAutoFloatApps(value).size() <= s_tilingAutoFloatMaxLength;
}

QString PlasmaFusion::normalizeAutoFloatApps(const QString &value)
{
    QStringList items;
    QSet<QString> seen;
    for (const QString &part : value.split(u',')) {
        const QString item = part.trimmed();
        if (item.isEmpty()) {
            continue;
        }
        const QString lower = item.toLower();
        if (seen.contains(lower)) {
            continue;
        }
        seen.insert(lower);
        items.append(item);
        if (items.size() >= s_tilingAutoFloatMaxEntries) {
            break;
        }
    }
    return items.join(u", "_s);
}

bool PlasmaFusionKcm::State::sameAccent(const State &other) const
{
    if (accentMode != other.accentMode) {
        return false;
    }
    if (accentMode == CustomAccent) {
        return accentColor.rgb() == other.accentColor.rgb();
    }
    return true;
}

bool PlasmaFusionKcm::State::operator==(const State &other) const
{
    return style == other.style && sameAccent(other) && buttonStyle == other.buttonStyle && fusionDecoration == other.fusionDecoration
        && magnify == other.magnify && globalMenu == other.globalMenu && hotCorner == other.hotCorner && snapTrigger == other.snapTrigger
        && keepAboveBorder == other.keepAboveBorder && shadowCsd == other.shadowCsd && activeWindowBorder == other.activeWindowBorder
        && tilingGap == other.tilingGap && tilingMasterFraction == other.tilingMasterFraction && tilingSmartGaps == other.tilingSmartGaps
        && tilingLayoutOsd == other.tilingLayoutOsd && tilingDefaultLayout == other.tilingDefaultLayout && tilingAutoFloatApps == other.tilingAutoFloatApps
        && tilingShortcutPreset == other.tilingShortcutPreset && glass == other.glass && highContrast == other.highContrast
        && reduceMotion == other.reduceMotion && everyScreen == other.everyScreen && everyDock == other.everyDock && dndBehavior == other.dndBehavior
        && lighterOnCritical == other.lighterOnCritical && fileContentIndexing == other.fileContentIndexing && iconsMode == other.iconsMode
        && lockNotifications == other.lockNotifications && lockNotificationSummaries == other.lockNotificationSummaries && tabletMode == other.tabletMode
        && tabletApps == other.tabletApps && tabletDock == other.tabletDock && edgeLeft == other.edgeLeft && edgeRight == other.edgeRight
        && magnifiedSize == other.magnifiedSize && dockSize == other.dockSize && dockPosition == other.dockPosition && groupWindows == other.groupWindows
        && solidTopBar == other.solidTopBar && topBarAutoHide == other.topBarAutoHide && alwaysShowIsland == other.alwaysShowIsland
        && systemMeters == other.systemMeters && desktopIcons == other.desktopIcons && iconSize == other.iconSize && keyboardPolicy == other.keyboardPolicy
        && quickSettingsWidth == other.quickSettingsWidth && homeIndicator == other.homeIndicator && launcherRecentFiles == other.launcherRecentFiles
        && launcherRecentApps == other.launcherRecentApps && launcherPlaces == other.launcherPlaces && gestureSwipeUp == other.gestureSwipeUp
        && gestureSwipeDown == other.gestureSwipeDown && gestureSwipeLeft == other.gestureSwipeLeft && gestureSwipeRight == other.gestureSwipeRight
        && gesturePinchIn == other.gesturePinchIn && gesturePinchOut == other.gesturePinchOut && desktopsInOneRow == other.desktopsInOneRow;
}

PlasmaFusionKcm::PlasmaFusionKcm(QObject *parent, const KPluginMetaData &metaData)
    : KQuickManagedConfigModule(parent, metaData)
{
    setButtons(Apply | Default);

    // Changes made elsewhere (the quick-settings Dark style tile, the Colors page, Plasma's
    // automatic light/dark switching, the Animations page, the power service) show up here
    // while nothing is pending.
    m_reloadTimer.setSingleShot(true);
    m_reloadTimer.setInterval(400);
    connect(&m_reloadTimer, &QTimer::timeout, this, [this] {
        updateEnvironment();
        if (busy()) {
            // Read again when the action or the fit ends (busyMayHaveChanged).
            m_reloadDeferred = true;
            return;
        }
        if (m_saving || isSaveNeeded()) {
            return;
        }
        State state = m_current;
        loadConfigState(state);
        if (reapplyingDecoration()) {
            // The Global Theme Plasma just switched to has replaced the window decoration and the
            // colour scheme; the choice is put back shortly (onConfigChanged), so keep showing it.
            state.buttonStyle = m_saved.buttonStyle;
            state.fusionDecoration = m_saved.fusionDecoration;
            state.highContrast = m_saved.highContrast;
        }
        const bool beforeFusionDeco = m_current.fusionDecoration;
        copyConfigState(state, m_current);
        copyConfigState(state, m_saved);
        if (beforeFusionDeco != m_current.fusionDecoration) {
            Q_EMIT environmentChanged();
        }
        if (state.accentMode == WallpaperAccent && state.accentColor.isValid()) {
            // Plasma stores the colour it took from the (possibly new) wallpaper.
            m_wallpaperColor = state.accentColor;
            Q_EMIT wallpaperColorChanged();
        }
        emitAll();
        settingsChanged();
    });
    m_globalsWatcher = KConfigWatcher::create(KSharedConfig::openConfig(u"kdeglobals"_s));
    connect(m_globalsWatcher.data(), &KConfigWatcher::configChanged, this, &PlasmaFusionKcm::onConfigChanged);
    m_kwinWatcher = KConfigWatcher::create(KSharedConfig::openConfig(u"kwinrc"_s));
    connect(m_kwinWatcher.data(), &KConfigWatcher::configChanged, this, &PlasmaFusionKcm::onConfigChanged);
    m_fusionWatcher = KConfigWatcher::create(KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals));
    connect(m_fusionWatcher.data(), &KConfigWatcher::configChanged, this, &PlasmaFusionKcm::onConfigChanged);

    // The dock and top-bar switches come from the Plasma shell. When it (re)starts while the page
    // is open, they are read again a moment after it takes its bus name (its panels load after).
    m_shellRetryTimer.setSingleShot(true);
    m_shellRetryTimer.setInterval(3000);
    connect(&m_shellRetryTimer, &QTimer::timeout, this, &PlasmaFusionKcm::requestShellState);
    m_shellWatcher = new QDBusServiceWatcher(u"org.kde.plasmashell"_s,
                                             QDBusConnection::sessionBus(),
                                             QDBusServiceWatcher::WatchForRegistration | QDBusServiceWatcher::WatchForUnregistration,
                                             this);
    connect(m_shellWatcher, &QDBusServiceWatcher::serviceRegistered, this, [this] {
        m_shellRetryTimer.start();
    });
    connect(m_shellWatcher, &QDBusServiceWatcher::serviceUnregistered, this, [this] {
        m_shellRetryTimer.stop();
        ++m_shellRequest; // an answer still on its way from the old shell no longer counts
        m_shellLoading = false;
        m_shellRunning = false;
        m_dockAvailable = false;
        m_topBarAvailable = false;
        m_topBarHidingAvailable = false;
        m_liveChipsAvailable = false;
        m_metersAvailable = false;
        m_quickSettingsAvailable = false;
        m_launcherAvailable = false;
        // The switches set while the launchers differed stay changes: the next read keeps them
        // while the launchers still differ.
        m_launcherMixed.clear();
        m_folderAvailable = false;
        Q_EMIT shellStateChanged();
        settingsChanged();
    });

    // KWin's tablet mode (shown next to the Tablet mode choice). One call, then its signals.
    QDBusConnection::sessionBus().connect(u"org.kde.KWin"_s,
                                          u"/org/kde/KWin"_s,
                                          u"org.kde.KWin.TabletModeManager"_s,
                                          u"tabletModeChanged"_s,
                                          this,
                                          SLOT(onTabletModeSignal(bool)));
    QDBusConnection::sessionBus().connect(u"org.kde.KWin"_s,
                                          u"/org/kde/KWin"_s,
                                          u"org.kde.KWin.TabletModeManager"_s,
                                          u"tabletModeAvailableChanged"_s,
                                          this,
                                          SLOT(onTabletModeAvailableSignal(bool)));
    // KWin's desktops, for the gestures' notes: KWin writes kwinrc [Desktops] without a change
    // notification, so a desktop added or removed while the page is open comes by its signals.
    for (const QString &signal : {u"countChanged"_s, u"rowsChanged"_s}) {
        QDBusConnection::sessionBus()
            .connect(u"org.kde.KWin"_s, u"/VirtualDesktopManager"_s, u"org.kde.KWin.VirtualDesktopManager"_s, signal, this, SLOT(onDesktopsSignal(uint)));
    }
}

PlasmaFusionKcm::~PlasmaFusionKcm()
{
    // Leaving the page (System Settings deletes the module) stops a fit still running: QProcess's
    // own destructor would SIGKILL the tool and leave its encoder running.
    stopWallpaperVideoFit();
}

template<typename T>
void PlasmaFusionKcm::setField(T State::*field, T value)
{
    if (m_current.*field == value) {
        return;
    }
    m_current.*field = value;
    Q_EMIT stateChanged();
    settingsChanged();
}

int PlasmaFusionKcm::style() const
{
    return m_current.style;
}

void PlasmaFusionKcm::setStyle(int style)
{
    if (style < LightStyle || style > FollowSunset || style == m_current.style) {
        return;
    }
    m_current.style = style;
    Q_EMIT styleChanged();
    settingsChanged();
}

int PlasmaFusionKcm::accentMode() const
{
    return m_current.accentMode;
}

QColor PlasmaFusionKcm::accentColor() const
{
    if (m_current.accentMode == WallpaperAccent && m_wallpaperColor.isValid()) {
        return m_wallpaperColor;
    }
    return m_current.accentColor;
}

QColor PlasmaFusionKcm::wallpaperColor() const
{
    return m_wallpaperColor;
}

int PlasmaFusionKcm::buttonStyle() const
{
    return m_current.buttonStyle;
}

void PlasmaFusionKcm::setButtonStyle(int style)
{
    if (style < RightGlyphs || style > ShowOnHover || style == m_current.buttonStyle) {
        return;
    }
    m_current.buttonStyle = style;
    Q_EMIT buttonStyleChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::magnify() const
{
    return m_current.magnify;
}

void PlasmaFusionKcm::setMagnify(bool magnify)
{
    if (magnify == m_current.magnify) {
        return;
    }
    m_current.magnify = magnify;
    Q_EMIT magnifyChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::globalMenu() const
{
    return m_current.globalMenu;
}

void PlasmaFusionKcm::setGlobalMenu(bool globalMenu)
{
    if (globalMenu == m_current.globalMenu) {
        return;
    }
    m_current.globalMenu = globalMenu;
    Q_EMIT globalMenuChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::hotCorner() const
{
    return m_current.hotCorner;
}

void PlasmaFusionKcm::setHotCorner(bool hotCorner)
{
    if (hotCorner == m_current.hotCorner) {
        return;
    }
    m_current.hotCorner = hotCorner;
    Q_EMIT hotCornerChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::shellLoading() const
{
    return m_shellLoading;
}

bool PlasmaFusionKcm::shellRunning() const
{
    return m_shellRunning;
}

bool PlasmaFusionKcm::dockAvailable() const
{
    return m_dockAvailable;
}

bool PlasmaFusionKcm::topBarAvailable() const
{
    return m_topBarAvailable;
}

bool PlasmaFusionKcm::topBarHidingAvailable() const
{
    return m_topBarHidingAvailable;
}

bool PlasmaFusionKcm::liveChipsAvailable() const
{
    return m_liveChipsAvailable;
}

bool PlasmaFusionKcm::metersAvailable() const
{
    return m_metersAvailable;
}

bool PlasmaFusionKcm::quickSettingsAvailable() const
{
    return m_quickSettingsAvailable;
}

bool PlasmaFusionKcm::launcherAvailable() const
{
    return m_launcherAvailable;
}

bool PlasmaFusionKcm::folderAvailable() const
{
    return m_folderAvailable;
}

bool PlasmaFusionKcm::decorationInstalled() const
{
    return m_decorationInstalled;
}

bool PlasmaFusionKcm::fusionDecoration() const
{
    return m_current.fusionDecoration;
}

void PlasmaFusionKcm::useFusionDecoration()
{
    if (!m_decorationInstalled || m_current.fusionDecoration) {
        return;
    }
    m_current.fusionDecoration = true;
    Q_EMIT buttonStyleChanged();
    Q_EMIT environmentChanged();
    settingsChanged();
}

QString PlasmaFusionKcm::errorText() const
{
    return m_errorText;
}

QString PlasmaFusionKcm::infoText() const
{
    return m_infoText;
}

int PlasmaFusionKcm::snapTrigger() const
{
    return m_current.snapTrigger;
}

void PlasmaFusionKcm::setSnapTrigger(int value)
{
    if (value == SnapHold || value == SnapHover) {
        setField(&State::snapTrigger, value);
    }
}

bool PlasmaFusionKcm::keepAboveBorder() const
{
    return m_current.keepAboveBorder;
}

void PlasmaFusionKcm::setKeepAboveBorder(bool value)
{
    setField(&State::keepAboveBorder, value);
}

bool PlasmaFusionKcm::shadowCsd() const
{
    return m_current.shadowCsd;
}

void PlasmaFusionKcm::setShadowCsd(bool value)
{
    if (value == m_current.shadowCsd) {
        return;
    }
    if (value && !shadowCsdAvailable()) {
        return;
    }
    setField(&State::shadowCsd, value);
}

bool PlasmaFusionKcm::activeWindowBorder() const
{
    return m_current.activeWindowBorder;
}

void PlasmaFusionKcm::setActiveWindowBorder(bool value)
{
    setField(&State::activeWindowBorder, value);
}

int PlasmaFusionKcm::tilingGap() const
{
    return m_current.tilingGap;
}

void PlasmaFusionKcm::setTilingGap(int value)
{
    if (value >= s_tilingGapMin && value <= s_tilingGapMax) {
        setField(&State::tilingGap, value);
    }
}

int PlasmaFusionKcm::tilingMasterFraction() const
{
    return m_current.tilingMasterFraction;
}

void PlasmaFusionKcm::setTilingMasterFraction(int value)
{
    if (value >= s_tilingMasterFractionMin && value <= s_tilingMasterFractionMax) {
        setField(&State::tilingMasterFraction, value);
    }
}

bool PlasmaFusionKcm::tilingSmartGaps() const
{
    return m_current.tilingSmartGaps;
}

void PlasmaFusionKcm::setTilingSmartGaps(bool value)
{
    setField(&State::tilingSmartGaps, value);
}

bool PlasmaFusionKcm::tilingLayoutOsd() const
{
    return m_current.tilingLayoutOsd;
}

void PlasmaFusionKcm::setTilingLayoutOsd(bool value)
{
    setField(&State::tilingLayoutOsd, value);
}

QString PlasmaFusionKcm::tilingDefaultLayout() const
{
    return m_current.tilingDefaultLayout;
}

void PlasmaFusionKcm::setTilingDefaultLayout(const QString &value)
{
    if (isValidDesktopLayoutName(value)) {
        setField(&State::tilingDefaultLayout, value);
    }
}

QString PlasmaFusionKcm::tilingAutoFloatApps() const
{
    return m_current.tilingAutoFloatApps;
}

void PlasmaFusionKcm::setTilingAutoFloatApps(const QString &value)
{
    if (isValidAutoFloatApps(value)) {
        setField(&State::tilingAutoFloatApps, value);
    }
}

int PlasmaFusionKcm::tilingShortcutPreset() const
{
    return m_current.tilingShortcutPreset;
}

void PlasmaFusionKcm::setTilingShortcutPreset(int value)
{
    if (value < TilingPresetOff || value > TilingPresetArrows) {
        return;
    }
    if (value != TilingPresetOff && !m_dynamicTilingAvailable) {
        return;
    }
    setField(&State::tilingShortcutPreset, value);
}

QString PlasmaFusionKcm::tilingShortcutNote() const
{
    return m_tilingShortcutNote;
}

int PlasmaFusionKcm::glass() const
{
    return m_current.glass;
}

void PlasmaFusionKcm::setGlass(int value)
{
    if (value >= GlassFull && value <= GlassSolid) {
        setField(&State::glass, value);
    }
}

int PlasmaFusionKcm::iconsMode() const
{
    return m_current.iconsMode;
}

void PlasmaFusionKcm::setIconsMode(int value)
{
    if (value == IconsDesigned || value == IconsFamiliar) {
        setField(&State::iconsMode, value);
    }
}

bool PlasmaFusionKcm::lockNotifications() const
{
    return m_current.lockNotifications;
}

void PlasmaFusionKcm::setLockNotifications(bool value)
{
    setField(&State::lockNotifications, value);
}

bool PlasmaFusionKcm::lockNotificationSummaries() const
{
    return m_current.lockNotificationSummaries;
}

void PlasmaFusionKcm::setLockNotificationSummaries(bool value)
{
    setField(&State::lockNotificationSummaries, value);
}

bool PlasmaFusionKcm::highContrast() const
{
    return m_current.highContrast;
}

void PlasmaFusionKcm::setHighContrast(bool value)
{
    if (value == m_current.highContrast || (value && !m_highContrastAvailable)) {
        return;
    }
    m_current.highContrast = value;
    // High contrast selects Solid glass (GAPS.md G10, EFFECTS.md 3.3); the Glass choice can
    // still be changed before Apply. Turned off again before Apply, the glass goes back too.
    if (value) {
        m_current.glass = GlassSolid;
    } else if (!m_saved.highContrast && m_current.glass == GlassSolid) {
        m_current.glass = m_saved.glass;
    }
    Q_EMIT stateChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::reduceMotion() const
{
    return m_current.reduceMotion;
}

void PlasmaFusionKcm::setReduceMotion(bool value)
{
    setField(&State::reduceMotion, value);
}

int PlasmaFusionKcm::magnifiedSize() const
{
    return m_current.magnifiedSize;
}

void PlasmaFusionKcm::setMagnifiedSize(int value)
{
    // The dock's kcfg range.
    if (value >= 48 && value <= 72) {
        setField(&State::magnifiedSize, value);
    }
}

int PlasmaFusionKcm::dockSize() const
{
    return m_current.dockSize;
}

void PlasmaFusionKcm::setDockSize(int value)
{
    if (value >= DockSmall && value <= DockLarge) {
        setField(&State::dockSize, value);
    }
}

int PlasmaFusionKcm::dockPosition() const
{
    return m_current.dockPosition;
}

void PlasmaFusionKcm::setDockPosition(int value)
{
    if (value >= DockBottom && value <= DockRight) {
        setField(&State::dockPosition, value);
    }
}

bool PlasmaFusionKcm::groupWindows() const
{
    return m_current.groupWindows;
}

void PlasmaFusionKcm::setGroupWindows(bool value)
{
    setField(&State::groupWindows, value);
}

bool PlasmaFusionKcm::solidTopBar() const
{
    return m_current.solidTopBar;
}

void PlasmaFusionKcm::setSolidTopBar(bool value)
{
    setField(&State::solidTopBar, value);
}

bool PlasmaFusionKcm::topBarAutoHide() const
{
    return m_current.topBarAutoHide;
}

void PlasmaFusionKcm::setTopBarAutoHide(bool value)
{
    setField(&State::topBarAutoHide, value);
}

bool PlasmaFusionKcm::alwaysShowIsland() const
{
    return m_current.alwaysShowIsland;
}

void PlasmaFusionKcm::setAlwaysShowIsland(bool value)
{
    setField(&State::alwaysShowIsland, value);
}

bool PlasmaFusionKcm::systemMeters() const
{
    return m_current.systemMeters;
}

void PlasmaFusionKcm::setSystemMeters(bool value)
{
    setField(&State::systemMeters, value);
}

bool PlasmaFusionKcm::everyScreen() const
{
    return m_current.everyScreen;
}

void PlasmaFusionKcm::setEveryScreen(bool value)
{
    setField(&State::everyScreen, value);
}

bool PlasmaFusionKcm::everyDock() const
{
    return m_current.everyDock;
}

void PlasmaFusionKcm::setEveryDock(bool value)
{
    setField(&State::everyDock, value);
}

bool PlasmaFusionKcm::desktopIcons() const
{
    return m_current.desktopIcons;
}

void PlasmaFusionKcm::setDesktopIcons(bool value)
{
    setField(&State::desktopIcons, value);
}

int PlasmaFusionKcm::iconSize() const
{
    return m_current.iconSize;
}

void PlasmaFusionKcm::setIconSize(int value)
{
    // Folder View's iconSize: 0 = 22 px ... 6 = 256 px.
    if (value >= 0 && value <= 6) {
        setField(&State::iconSize, value);
    }
}

int PlasmaFusionKcm::dndBehavior() const
{
    return m_current.dndBehavior;
}

void PlasmaFusionKcm::setDndBehavior(int value)
{
    if (value == DndAsk || value == DndMove) {
        setField(&State::dndBehavior, value);
    }
}

bool PlasmaFusionKcm::lighterOnCritical() const
{
    return m_current.lighterOnCritical;
}

void PlasmaFusionKcm::setLighterOnCritical(bool value)
{
    setField(&State::lighterOnCritical, value);
}

bool PlasmaFusionKcm::fileContentIndexing() const
{
    return m_current.fileContentIndexing;
}

void PlasmaFusionKcm::setFileContentIndexing(bool value)
{
    setField(&State::fileContentIndexing, value);
}

int PlasmaFusionKcm::tabletMode() const
{
    return m_current.tabletMode;
}

void PlasmaFusionKcm::setTabletMode(int value)
{
    if (value >= TabletAuto && value <= TabletOff) {
        setField(&State::tabletMode, value);
    }
}

int PlasmaFusionKcm::tabletApps() const
{
    return m_current.tabletApps;
}

void PlasmaFusionKcm::setTabletApps(int value)
{
    if (value == AppsFullScreen || value == AppsWindowed) {
        setField(&State::tabletApps, value);
    }
}

int PlasmaFusionKcm::tabletDock() const
{
    return m_current.tabletDock;
}

void PlasmaFusionKcm::setTabletDock(int value)
{
    if (value == DockHideOverApps || value == DockAlwaysShow) {
        setField(&State::tabletDock, value);
    }
}

int PlasmaFusionKcm::keyboardPolicy() const
{
    return m_current.keyboardPolicy;
}

void PlasmaFusionKcm::setKeyboardPolicy(int value)
{
    if (value >= KeyboardTablet && value <= KeyboardNever) {
        setField(&State::keyboardPolicy, value);
    }
}

int PlasmaFusionKcm::quickSettingsWidth() const
{
    return m_current.quickSettingsWidth;
}

void PlasmaFusionKcm::setQuickSettingsWidth(int value)
{
    // Quick Settings' desktop pop-up width range (sheet.js MIN_WIDTH..MAX_WIDTH). Reject
    // out-of-range values rather than clamping so settings-file import reports them.
    if (value < s_quickSettingsWidthMin || value > s_quickSettingsWidthMax || value == m_current.quickSettingsWidth) {
        return;
    }
    m_current.quickSettingsWidth = value;
    Q_EMIT quickSettingsWidthChanged();
    settingsChanged();
}

bool PlasmaFusionKcm::edgeLeft() const
{
    return m_current.edgeLeft;
}

void PlasmaFusionKcm::setEdgeLeft(bool value)
{
    setField(&State::edgeLeft, value);
}

bool PlasmaFusionKcm::edgeRight() const
{
    return m_current.edgeRight;
}

void PlasmaFusionKcm::setEdgeRight(bool value)
{
    setField(&State::edgeRight, value);
}

bool PlasmaFusionKcm::homeIndicator() const
{
    return m_current.homeIndicator;
}

void PlasmaFusionKcm::setHomeIndicator(bool value)
{
    setField(&State::homeIndicator, value);
}

bool PlasmaFusionKcm::launcherRecentFiles() const
{
    return m_current.launcherRecentFiles;
}

void PlasmaFusionKcm::setLauncherRecentFiles(bool value)
{
    setLauncherField(&State::launcherRecentFiles, u"showRecommended"_s, value);
}

bool PlasmaFusionKcm::launcherRecentApps() const
{
    return m_current.launcherRecentApps;
}

void PlasmaFusionKcm::setLauncherRecentApps(bool value)
{
    setLauncherField(&State::launcherRecentApps, u"showRecentApps"_s, value);
}

bool PlasmaFusionKcm::launcherPlaces() const
{
    return m_current.launcherPlaces;
}

void PlasmaFusionKcm::setLauncherPlaces(bool value)
{
    setLauncherField(&State::launcherPlaces, u"showPlaces"_s, value);
}

int PlasmaFusionKcm::gestureSwipeUp() const
{
    return m_current.gestureSwipeUp;
}

void PlasmaFusionKcm::setGestureSwipeUp(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gestureSwipeUp, value);
    }
}

int PlasmaFusionKcm::gestureSwipeDown() const
{
    return m_current.gestureSwipeDown;
}

void PlasmaFusionKcm::setGestureSwipeDown(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gestureSwipeDown, value);
    }
}

int PlasmaFusionKcm::gestureSwipeLeft() const
{
    return m_current.gestureSwipeLeft;
}

void PlasmaFusionKcm::setGestureSwipeLeft(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gestureSwipeLeft, value);
    }
}

int PlasmaFusionKcm::gestureSwipeRight() const
{
    return m_current.gestureSwipeRight;
}

void PlasmaFusionKcm::setGestureSwipeRight(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gestureSwipeRight, value);
    }
}

int PlasmaFusionKcm::gesturePinchIn() const
{
    return m_current.gesturePinchIn;
}

void PlasmaFusionKcm::setGesturePinchIn(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gesturePinchIn, value);
    }
}

int PlasmaFusionKcm::gesturePinchOut() const
{
    return m_current.gesturePinchOut;
}

void PlasmaFusionKcm::setGesturePinchOut(int value)
{
    if (value >= GestureNone && value <= GestureSnapLayouts) {
        setField(&State::gesturePinchOut, value);
    }
}

bool PlasmaFusionKcm::desktopsInOneRow() const
{
    return m_current.desktopsInOneRow;
}

void PlasmaFusionKcm::setDesktopsInOneRow(bool value)
{
    setField(&State::desktopsInOneRow, value);
}

// KWin lays the desktops out in its Rows rows (at most one per desktop) and as many columns as
// they need (KWin 6.7.5 VirtualDesktopManager::load and updateLayout); with "desktops in one row"
// set on the page there is one row, and turned off the rows come back as they were.
QSize PlasmaFusionKcm::desktopGrid() const
{
    const int count = std::max(1, m_desktopCount);
    int rows = m_desktopRows;
    if (m_current.desktopsInOneRow) {
        rows = 1;
    } else if (m_saved.desktopsInOneRow) {
        rows = m_previousDesktopRows;
    }
    rows = std::clamp(rows, 1, count);
    return QSize((count + rows - 1) / rows, rows);
}

bool PlasmaFusionKcm::gestureSidewaysShared() const
{
    return desktopGrid().width() > 1;
}

bool PlasmaFusionKcm::gestureUpDownShared() const
{
    return desktopGrid().height() > 1;
}

// A launcher switch. While the launchers differ on its key the switch shows it off, and setting
// it is a change of its own: Apply writes it to every launcher even when it ends where it was
// (on and back off makes them all off).
void PlasmaFusionKcm::setLauncherField(bool State::*field, const QString &key, bool value)
{
    if (m_launcherMixed.contains(key) && !m_launcherMixedSet.contains(key)) {
        m_launcherMixedSet.insert(key);
        if (m_current.*field == value) {
            settingsChanged();
            return;
        }
    }
    setField(field, value);
}

bool PlasmaFusionKcm::launcherRecentFilesMixed() const
{
    return m_launcherMixed.contains(u"showRecommended"_s);
}

bool PlasmaFusionKcm::launcherRecentAppsMixed() const
{
    return m_launcherMixed.contains(u"showRecentApps"_s);
}

bool PlasmaFusionKcm::launcherPlacesMixed() const
{
    return m_launcherMixed.contains(u"showPlaces"_s);
}

bool PlasmaFusionKcm::highContrastAvailable() const
{
    return m_highContrastAvailable;
}

bool PlasmaFusionKcm::previousDesktopAvailable() const
{
    return m_previousDesktopAvailable;
}

bool PlasmaFusionKcm::topBarScriptAvailable() const
{
    return !topBarScriptPath().isEmpty();
}

bool PlasmaFusionKcm::tabletModeAvailable() const
{
    return m_tabletModeAvailable;
}

bool PlasmaFusionKcm::tabletModeActive() const
{
    return m_tabletModeActive;
}

bool PlasmaFusionKcm::powerCritical() const
{
    return m_powerCritical;
}

bool PlasmaFusionKcm::snapScriptOn() const
{
    return m_snapScriptOn;
}

bool PlasmaFusionKcm::dynamicTilingAvailable() const
{
    return m_dynamicTilingAvailable;
}

bool PlasmaFusionKcm::shadowCsdAvailable() const
{
    return m_kwinSupportsShadowStyle && m_decorationInstalled && m_decorationSupportsShadow && m_current.fusionDecoration;
}

bool PlasmaFusionKcm::fusionLookAndFeel() const
{
    return m_saved.style != OtherStyle;
}

bool PlasmaFusionKcm::busy() const
{
    return m_busy || !m_fitProcess.isNull();
}

void PlasmaFusionKcm::setSchemeAccent()
{
    if (m_current.accentMode == SchemeAccent) {
        return;
    }
    m_current.accentMode = SchemeAccent;
    m_current.accentColor = QColor();
    Q_EMIT accentChanged();
    settingsChanged();
}

void PlasmaFusionKcm::setCustomAccent(const QColor &color)
{
    if (!color.isValid() || (m_current.accentMode == CustomAccent && m_current.accentColor.rgb() == color.rgb())) {
        return;
    }
    m_current.accentMode = CustomAccent;
    m_current.accentColor = color.toRgb();
    m_current.accentColor.setAlpha(255);
    Q_EMIT accentChanged();
    settingsChanged();
}

void PlasmaFusionKcm::setWallpaperAccent()
{
    if (m_current.accentMode != WallpaperAccent) {
        m_current.accentMode = WallpaperAccent;
        m_current.accentColor = m_wallpaperColor;
        Q_EMIT accentChanged();
        settingsChanged();
    }
    if (!m_wallpaperColor.isValid()) {
        requestWallpaperColor();
    }
}

void PlasmaFusionKcm::emitAll()
{
    Q_EMIT styleChanged();
    Q_EMIT accentChanged();
    Q_EMIT buttonStyleChanged();
    Q_EMIT magnifyChanged();
    Q_EMIT globalMenuChanged();
    Q_EMIT hotCornerChanged();
    Q_EMIT quickSettingsWidthChanged();
    Q_EMIT stateChanged();
}

void PlasmaFusionKcm::setErrorText(const QString &text)
{
    if (text == m_errorText) {
        return;
    }
    m_errorText = text;
    Q_EMIT errorTextChanged();
}

void PlasmaFusionKcm::addError(const QString &text)
{
    qCWarning(KCM_PLASMAFUSION) << text;
    setErrorText(m_errorText.isEmpty() ? text : m_errorText + u'\n' + text);
}

void PlasmaFusionKcm::setInfoText(const QString &text)
{
    if (text == m_infoText) {
        return;
    }
    m_infoText = text;
    Q_EMIT infoTextChanged();
}

void PlasmaFusionKcm::setBusy(bool busy)
{
    if (busy == m_busy) {
        return;
    }
    const bool before = this->busy();
    m_busy = busy;
    busyMayHaveChanged(before);
}

void PlasmaFusionKcm::setFitProcess(QProcess *process)
{
    const bool before = busy();
    m_fitProcess = process;
    busyMayHaveChanged(before);
}

void PlasmaFusionKcm::busyMayHaveChanged(bool before)
{
    if (busy() == before) {
        return;
    }
    Q_EMIT busyChanged();
    if (!busy() && m_reloadDeferred) {
        m_reloadDeferred = false;
        m_reloadTimer.start();
    }
    if (!busy() && !m_saving && m_shellStateDeferred) {
        m_shellStateDeferred = false;
        requestShellState();
    }
}

void PlasmaFusionKcm::updateDecorationInstalled()
{
    const KPluginMetaData meta = KPluginMetaData::findPluginById(s_decorationNamespace, s_decorationId);
    const bool installed = meta.isValid();
    bool supportsShadow = false;
    if (installed) {
        const QJsonArray styles = meta.rawData().value(s_decorationNamespace).toObject().value(u"styles"_s).toArray();
        for (const QJsonValue &entry : styles) {
            if (entry.toString().compare(u"shadow"_s, Qt::CaseInsensitive) == 0) {
                supportsShadow = true;
                break;
            }
        }
    }
    const bool installedChanged = installed != m_decorationInstalled;
    const bool shadowChanged = supportsShadow != m_decorationSupportsShadow;
    m_decorationInstalled = installed;
    m_decorationSupportsShadow = supportsShadow;
    if (installedChanged) {
        Q_EMIT decorationInstalledChanged();
    }
    if (installedChanged || shadowChanged) {
        Q_EMIT environmentChanged();
    }
}

void PlasmaFusionKcm::updateEnvironment()
{
    updateDecorationInstalled();

    const bool highContrast =
        !QStandardPaths::locate(QStandardPaths::GenericDataLocation, u"color-schemes/%1.colors"_s.arg(s_highContrastScheme)).isEmpty();
    const bool previous =
        !QStandardPaths::locate(QStandardPaths::GenericDataLocation, u"plasma/look-and-feel/%1/metadata.json"_s.arg(s_previousLookAndFeel)).isEmpty();

    // The power service (plasma-fusion-powerfx) writes the tier it applies; at "critical" it
    // holds the glass solid and the dock magnification off when LighterOnCritical is set, and
    // gives the remembered values back afterwards, or the ones chosen here meanwhile ([Power]
    // PageGlass, PageDockMagnify).
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    const KConfigGroup power(fusion, u"Power"_s);
    const bool critical = power.readEntry("Tier", QString()).compare(u"critical"_s, Qt::CaseInsensitive) == 0
        && power.readEntry("LighterOnCritical", true);

    // kwinrc for the gestures' notes.
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    // KWin loads a script when its [Plugins] <id>Enabled entry converts to true as a QVariant
    // does ("0", "false" and empty do not), and by its EnabledByDefault when the entry is missing
    // (KWin 6.7.5 Scripting::queryScriptsToLoad): false for the snap script (its metadata.json).
    const bool snapOn = QVariant(KConfigGroup(kwin, u"Plugins"_s).readEntry("plasmafusion-snapEnabled", QString())).toBool();
    const bool fullProfile = !QStandardPaths::locate(QStandardPaths::GenericDataLocation, s_fullProfileMarker).isEmpty();
    const bool dynamicTiling = fullProfile || m_kwinTilingShortcutsRegistered;

    QString kwinBinary = QStandardPaths::findExecutable(u"kwin_wayland"_s);
    if (kwinBinary.isEmpty()) {
        kwinBinary = QStandardPaths::findExecutable(u"kwin"_s);
    }
    bool kwinSupportsShadow = false;
    if (!kwinBinary.isEmpty()) {
        const QFileInfo fi(kwinBinary);
        const QString canonical = fi.canonicalFilePath();
        const qint64 mtimeMs = fi.lastModified().toMSecsSinceEpoch();
        const qint64 size = fi.size();
        if (kwinBinary == m_kwinBinaryPath && canonical == m_kwinBinaryCanonical && mtimeMs == m_kwinBinaryMtimeMs && size == m_kwinBinarySize) {
            kwinSupportsShadow = m_kwinSupportsShadowStyle;
        } else {
            kwinSupportsShadow = probeKWinSupportsShadowStyle(kwinBinary);
            m_kwinBinaryPath = kwinBinary;
            m_kwinBinaryCanonical = canonical;
            m_kwinBinaryMtimeMs = mtimeMs;
            m_kwinBinarySize = size;
        }
    } else {
        m_kwinBinaryPath.clear();
        m_kwinBinaryCanonical.clear();
        m_kwinBinaryMtimeMs = -1;
        m_kwinBinarySize = -1;
    }

    m_fullProfileMarkerPresent = fullProfile;
    if (highContrast != m_highContrastAvailable || previous != m_previousDesktopAvailable || critical != m_powerCritical || snapOn != m_snapScriptOn
        || dynamicTiling != m_dynamicTilingAvailable || kwinSupportsShadow != m_kwinSupportsShadowStyle) {
        m_highContrastAvailable = highContrast;
        m_previousDesktopAvailable = previous;
        m_powerCritical = critical;
        m_snapScriptOn = snapOn;
        m_dynamicTilingAvailable = dynamicTiling;
        m_kwinSupportsShadowStyle = kwinSupportsShadow;
        Q_EMIT environmentChanged();
    }

    // KWin's desktops (it writes Number and Rows when they change).
    const KConfigGroup desktops(kwin, u"Desktops"_s);
    const int count = desktops.readEntry("Number", 1);
    const int rows = desktops.readEntry("Rows", 2);
    const int previousRows = KConfigGroup(fusion, u"Gestures"_s).readEntry("PreviousRows", 2);
    if (count != m_desktopCount || rows != m_desktopRows || previousRows != m_previousDesktopRows) {
        m_desktopCount = count;
        m_desktopRows = rows;
        m_previousDesktopRows = previousRows;
        Q_EMIT stateChanged();
    }
}

void PlasmaFusionKcm::requestTabletState()
{
    QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.KWin"_s, u"/org/kde/KWin"_s, u"org.freedesktop.DBus.Properties"_s, u"GetAll"_s);
    message << u"org.kde.KWin.TabletModeManager"_s;
    const QDBusPendingCall call = QDBusConnection::sessionBus().asyncCall(message, s_dbusTimeout);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *watcher) {
        const QDBusPendingReply<QVariantMap> reply = *watcher;
        watcher->deleteLater();
        if (reply.isError()) {
            return;
        }
        const QVariantMap properties = reply.value();
        m_tabletModeAvailable = properties.value(u"tabletModeAvailable"_s).toBool();
        m_tabletModeActive = properties.value(u"tabletMode"_s).toBool();
        Q_EMIT environmentChanged();
    });
}

void PlasmaFusionKcm::requestTilingShortcutState()
{
    const QDBusMessage message =
        QDBusMessage::createMethodCall(u"org.kde.kglobalaccel"_s, u"/component/kwin"_s, u"org.kde.kglobalaccel.Component"_s, u"shortcutNames"_s);
    const QDBusPendingCall call = QDBusConnection::sessionBus().asyncCall(message, s_dbusTimeout);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *watcher) {
        const QDBusPendingReply<QStringList> reply = *watcher;
        watcher->deleteLater();
        const bool advertised = !reply.isError() && reply.value().contains(s_tileWorkspaceAction);
        const bool dynamicTiling = m_fullProfileMarkerPresent || advertised;
        m_kwinTilingShortcutsRegistered = advertised;
        if (dynamicTiling != m_dynamicTilingAvailable) {
            m_dynamicTilingAvailable = dynamicTiling;
            Q_EMIT environmentChanged();
        }
    });
}

void PlasmaFusionKcm::onTabletModeSignal(bool active)
{
    m_tabletModeActive = active;
    Q_EMIT environmentChanged();
}

void PlasmaFusionKcm::onTabletModeAvailableSignal(bool available)
{
    m_tabletModeAvailable = available;
    Q_EMIT environmentChanged();
}

// KWin saves the desktops before it sends countChanged, and just after rowsChanged (KWin 6.7.5
// virtualdesktops.cpp, dbusinterface.cpp setRows): the reload reads them after its 400 ms.
void PlasmaFusionKcm::onDesktopsSignal(uint value)
{
    Q_UNUSED(value);
    m_reloadTimer.start();
}

bool PlasmaFusionKcm::currentVariantIsLight() const
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();
    const QString lookAndFeel = KConfigGroup(globals, u"KDE"_s).readEntry("LookAndFeelPackage", QString());
    if (lookAndFeel == s_lightLookAndFeel) {
        return true;
    }
    if (lookAndFeel == s_darkLookAndFeel) {
        return false;
    }
    const QColor window = KConfigGroup(globals, u"Colors:Window"_s).readEntry("BackgroundNormal", QColor());
    return window.isValid() && qGray(window.rgb()) > 128;
}

void PlasmaFusionKcm::loadConfigState(State &state) const
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();

    // Style
    const KConfigGroup kde(globals, u"KDE"_s);
    const QString lookAndFeel = kde.readEntry("LookAndFeelPackage", QString());
    if (kde.readEntry("AutomaticLookAndFeel", false)) {
        const bool fusionPair = kde.readEntry("DefaultLightLookAndFeel", QString()) == s_lightLookAndFeel
            && kde.readEntry("DefaultDarkLookAndFeel", QString()) == s_darkLookAndFeel;
        state.style = fusionPair ? FollowSunset : OtherStyle;
    } else if (lookAndFeel == s_lightLookAndFeel) {
        state.style = LightStyle;
    } else if (lookAndFeel == s_darkLookAndFeel) {
        state.style = DarkStyle;
    } else {
        state.style = OtherStyle;
    }

    // Accent colour, as the Colors page reads it.
    const KConfigGroup general(globals, u"General"_s);
    const QColor accent = general.readEntry("AccentColor", QColor());
    if (general.readEntry("accentColorFromWallpaper", false)) {
        state.accentMode = WallpaperAccent;
        state.accentColor = accent;
    } else if (general.hasKey("AccentColor") && accent.isValid() && accent.alpha() > 0) {
        state.accentMode = CustomAccent;
        state.accentColor = accent;
    } else {
        state.accentMode = SchemeAccent;
        state.accentColor = QColor();
    }
    state.highContrast = general.readEntry("ColorScheme", QString()) == s_highContrastScheme;

    // Motion: the live state, so the switch follows System Settings' own Animation speed slider.
    state.reduceMotion = qFuzzyIsNull(kde.readEntry("AnimationDurationFactor", 1.0));
    state.dndBehavior = kde.readEntry("DndBehavior", QString()) == u"MoveIfSameDevice" ? DndMove : DndAsk;

    // Window buttons
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    const KConfigGroup decoration(kwin, s_kwinDecorationGroup);
    const QString library = decoration.readEntry("library", QString());
    const QString theme = decoration.readEntry("theme", QString());
    const bool noPlugin = decoration.readEntry("NoPlugin", false);
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    const KConfigGroup fusionDecoration(fusion, s_decorationConfigGroup);
    const int chosen = buttonStyleFromName(fusionDecoration.readEntry("ButtonStyle", QString()));
    state.fusionDecoration = !noPlugin && library == s_decorationId;
    if (!noPlugin && library == s_decorationId) {
        state.buttonStyle = chosen >= 0 ? chosen : RightGlyphs;
    } else if (!noPlugin && library.startsWith(u"org.kde.kwin.aurorae"_s) && theme.startsWith(s_auroraeThemePrefix + u"PlasmaFusion"_s)) {
        // The Aurorae fallback has no show-on-hover mode; the choice is kept in plasmafusionrc.
        state.buttonStyle = theme.endsWith(u"-Left"_s) ? LeftCircles : (chosen == ShowOnHover ? ShowOnHover : RightGlyphs);
    } else {
        state.buttonStyle = chosen >= 0 ? chosen : RightGlyphs;
    }
    // Hold is the default (owner decision 4); the key is written either way, because the
    // decoration 1.0-2 still reads a missing key as hover.
    state.snapTrigger = fusionDecoration.readEntry("SnapLayoutsOnHover", false) ? SnapHover : SnapHold;
    state.keepAboveBorder = fusionDecoration.readEntry("KeepAboveBorder", true);
    state.shadowCsd = fusionDecoration.readEntry(s_shadowCsdKey, false);
    state.activeWindowBorder = fusionDecoration.readEntry("ActiveWindowBorder", false);

    // Tiling tuning (kwinrc [Script-plasmafusion-placement]).
    const KConfigGroup placement(kwin, s_placementScriptGroup);
    state.tilingGap = std::clamp(placement.readEntry("StackGap", s_tilingGapDefault), s_tilingGapMin, s_tilingGapMax);
    int masterPct = s_tilingMasterFractionDefault;
    if (placement.hasKey("MasterFraction")) {
        bool okDouble = false;
        const double rawFraction = placement.readEntry("MasterFraction", QString()).trimmed().toDouble(&okDouble);
        if (okDouble && std::isfinite(rawFraction)) {
            const double clamped = std::clamp(rawFraction, s_tilingMasterFractionMin / 100.0, s_tilingMasterFractionMax / 100.0);
            masterPct = std::clamp(int(std::lround(clamped * 100.0)), s_tilingMasterFractionMin, s_tilingMasterFractionMax);
        }
    }
    state.tilingMasterFraction = masterPct;
    state.tilingSmartGaps = placement.readEntry("SmartGaps", false);
    state.tilingLayoutOsd = placement.readEntry("LayoutSwitchOsd", true);
    const QString rawDefaultLayout = placement.readEntry("DefaultWorkspaceLayout", QString()).trimmed().toLower();
    state.tilingDefaultLayout = isValidDesktopLayoutName(rawDefaultLayout) ? rawDefaultLayout : u"floating"_s;
    const QString rawAutoFloat = placement.readEntry("AutoFloatApps", QString());
    state.tilingAutoFloatApps = isValidAutoFloatApps(rawAutoFloat) ? normalizeAutoFloatApps(rawAutoFloat) : QString();

    // Hot corner (KWin's default when the key is missing is the top-left corner).
    const QList<int> borders = KConfigGroup(kwin, u"Effect-overview"_s).readEntry("BorderActivate", QList<int>{s_hotCornerOn});
    state.hotCorner = borders.contains(s_hotCornerOn);

    // Glass, top bars, battery, app icons, tiling shortcut preset (plasmafusionrc)
    state.glass = glassFromName(KConfigGroup(fusion, u"Effects"_s).readEntry("Glass", QString()));
    state.everyScreen = KConfigGroup(fusion, u"TopBar"_s).readEntry("EveryScreen", true);
    state.everyDock = KConfigGroup(fusion, u"Dock"_s).readEntry("EveryScreen", false);
    state.lighterOnCritical = KConfigGroup(fusion, u"Power"_s).readEntry("LighterOnCritical", true);
    // The app-icons service treats anything but "designs" as familiar (docs/parts/app-icons.md).
    state.iconsMode = KConfigGroup(fusion, u"Icons"_s).readEntry("AppIcons", QString()) == u"designs"_s ? IconsDesigned : IconsFamiliar;
    state.tilingShortcutPreset = tilingPresetFromName(KConfigGroup(fusion, s_shortcutsConfigGroup).readEntry(s_tilingPresetKey, QString()));

    // Lock screen notification privacy (the two lock shell keys no Plasma page shows; the lock
    // shell's own defaults are true and false, docs/parts/lockscreen.md).
    KSharedConfig::Ptr lock = KSharedConfig::openConfig(u"kscreenlockerrc"_s, KConfig::NoGlobals);
    lock->reparseConfiguration();
    const KConfigGroup lockGeneral = KConfigGroup(lock, u"Greeter"_s).group(u"LnF"_s).group(u"General"_s);
    state.lockNotifications = lockGeneral.readEntry("showNotifications", true);
    state.lockNotificationSummaries = lockGeneral.readEntry("showNotificationSummaries", false);
    // File contents in search: Baloo's own key (System Settings > File Search), on by default.
    const KSharedConfig::Ptr baloo = KSharedConfig::openConfig(u"baloofilerc"_s, KConfig::NoGlobals);
    baloo->reparseConfiguration();
    state.fileContentIndexing = !KConfigGroup(baloo, u"General"_s).readEntry("only basic indexing", false);

    // Tablet (KWin)
    const QString tabletMode = KConfigGroup(kwin, u"Input"_s).readEntry("TabletMode", QString());
    state.tabletMode = tabletMode == u"on" ? TabletOn : tabletMode == u"off" ? TabletOff : TabletAuto;
    const KConfigGroup tablet(kwin, s_tabletScriptGroup);
    state.tabletApps = tablet.readEntry("WindowMode", QString()) == u"windowed" ? AppsWindowed : AppsFullScreen;
    state.tabletDock = tablet.readEntry("DockHiding", QString()) == u"none" ? DockAlwaysShow : DockHideOverApps;
    state.edgeLeft = tablet.readEntry("EdgeLeft", false);
    state.edgeRight = tablet.readEntry("EdgeRight", false);

    // Touchpad gestures (the snap script's keys; a name it does not know is the default, as there)
    // and KWin's desktops in one row (its [Desktops] Rows, 2 when not set).
    const KConfigGroup gestures(kwin, s_snapScriptGroup);
    const auto gesture = [&gestures](const char *key, int fallback) {
        const int index = s_gestureActionNames.indexOf(gestures.readEntry(key, QString()).trimmed().toLower());
        return index >= 0 ? index : fallback;
    };
    state.gestureSwipeUp = gesture("GestureSwipeUp3", GestureOverview);
    state.gestureSwipeDown = gesture("GestureSwipeDown3", GestureShowDesktop);
    state.gestureSwipeLeft = gesture("GestureSwipeLeft3", GestureNone);
    state.gestureSwipeRight = gesture("GestureSwipeRight3", GestureNone);
    state.gesturePinchIn = gesture("GesturePinchIn4", GestureLauncher);
    state.gesturePinchOut = gesture("GesturePinchOut4", GestureShowDesktop);
    state.desktopsInOneRow = KConfigGroup(kwin, u"Desktops"_s).readEntry("Rows", 2) == 1;
}

void PlasmaFusionKcm::copyConfigState(const State &from, State &to) const
{
    to.style = from.style;
    to.accentMode = from.accentMode;
    to.accentColor = from.accentColor;
    to.buttonStyle = from.buttonStyle;
    to.fusionDecoration = from.fusionDecoration;
    to.hotCorner = from.hotCorner;
    to.snapTrigger = from.snapTrigger;
    to.keepAboveBorder = from.keepAboveBorder;
    to.shadowCsd = from.shadowCsd;
    to.activeWindowBorder = from.activeWindowBorder;
    to.tilingGap = from.tilingGap;
    to.tilingMasterFraction = from.tilingMasterFraction;
    to.tilingSmartGaps = from.tilingSmartGaps;
    to.tilingLayoutOsd = from.tilingLayoutOsd;
    to.tilingDefaultLayout = from.tilingDefaultLayout;
    to.tilingAutoFloatApps = from.tilingAutoFloatApps;
    to.tilingShortcutPreset = from.tilingShortcutPreset;
    to.glass = from.glass;
    to.highContrast = from.highContrast;
    to.reduceMotion = from.reduceMotion;
    to.everyScreen = from.everyScreen;
    to.everyDock = from.everyDock;
    to.dndBehavior = from.dndBehavior;
    to.lighterOnCritical = from.lighterOnCritical;
    to.iconsMode = from.iconsMode;
    to.lockNotifications = from.lockNotifications;
    to.lockNotificationSummaries = from.lockNotificationSummaries;
    to.fileContentIndexing = from.fileContentIndexing;
    to.tabletMode = from.tabletMode;
    to.tabletApps = from.tabletApps;
    to.tabletDock = from.tabletDock;
    to.edgeLeft = from.edgeLeft;
    to.edgeRight = from.edgeRight;
    to.gestureSwipeUp = from.gestureSwipeUp;
    to.gestureSwipeDown = from.gestureSwipeDown;
    to.gestureSwipeLeft = from.gestureSwipeLeft;
    to.gestureSwipeRight = from.gestureSwipeRight;
    to.gesturePinchIn = from.gesturePinchIn;
    to.gesturePinchOut = from.gesturePinchOut;
    to.desktopsInOneRow = from.desktopsInOneRow;
}

void PlasmaFusionKcm::load()
{
    KQuickManagedConfigModule::load();
    setErrorText(QString());
    m_tilingShortcutNote.clear();
    updateDecorationInstalled();
    updateEnvironment();

    State state = m_saved;
    loadConfigState(state);
    m_current = state;
    m_saved = state;
    m_launcherMixedSet.clear();
    m_wallpaperColor = state.accentMode == WallpaperAccent ? state.accentColor : QColor();
    Q_EMIT wallpaperColorChanged();
    Q_EMIT environmentChanged();
    emitAll();
    settingsChanged();
    requestShellState();
    requestTabletState();
    requestTilingShortcutState();
}

void PlasmaFusionKcm::requestWallpaperColor()
{
    // Plasma computes the colour from the primary screen's wallpaper; asking for it changes nothing.
    const QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/PlasmaShell"_s, u"org.kde.PlasmaShell"_s, u"color"_s);
    const QDBusPendingCall call = QDBusConnection::sessionBus().asyncCall(message, 10000);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *watcher) {
        const QDBusPendingReply<uint> reply = *watcher;
        watcher->deleteLater();
        if (reply.isError()) {
            qCWarning(KCM_PLASMAFUSION) << "Could not get the wallpaper colour:" << reply.error().message();
            return;
        }
        const QColor color = QColor::fromRgba(reply.value());
        if (!color.isValid() || color.alpha() == 0) {
            return;
        }
        m_wallpaperColor = color;
        Q_EMIT wallpaperColorChanged();
        if (m_current.accentMode == WallpaperAccent) {
            m_current.accentColor = color;
            Q_EMIT accentChanged();
        }
    });
}

bool PlasmaFusionKcm::reapplyingDecoration() const
{
    return m_reapplyDecorationUntil.remainingTime() > 0 && m_saved.style == FollowSunset;
}

void PlasmaFusionKcm::restoreDecorationIfReplaced()
{
    if (m_saving || !reapplyingDecoration()) {
        return;
    }
    updateDecorationInstalled();
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    const KConfigGroup decoration(kwin, s_kwinDecorationGroup);
    const QString library = decoration.readEntry("library", QString());
    const QString theme = decoration.readEntry("theme", QString());
    // The last applied choice: an Apply made after "Follow sunset" (still within the time above)
    // may have changed it.
    const int buttonStyle = m_saved.buttonStyle;
    const bool leftLayoutMatches = buttonStyle != LeftCircles
        || (decoration.readEntry("ButtonsOnLeft", QString()) == u"XIA"_s && decoration.readEntry("ButtonsOnRight", QString()) == u"_"_s);
    const bool matches = leftLayoutMatches
        && (m_decorationInstalled
                ? library == s_decorationId
                : (library == s_auroraeLibrary && theme == s_auroraeThemePrefix + expectedAuroraeTheme(currentVariantIsLight(), buttonStyle)));
    if (!matches) {
        qCInfo(KCM_PLASMAFUSION) << "Global Theme switched: applying the window buttons again";
        if (applyDecoration(buttonStyle, buttonStyle == LeftCircles)) {
            reconfigureKWin(false);
        }
    }
    // The Global Theme also brings its own colour scheme.
    if (m_saved.highContrast) {
        KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
        globals->reparseConfiguration();
        if (KConfigGroup(globals, u"General"_s).readEntry("ColorScheme", QString()) != s_highContrastScheme) {
            qCInfo(KCM_PLASMAFUSION) << "Global Theme switched: applying high contrast again";
            applyColorScheme(true);
        }
        setPortalHighContrast(true);
    } else {
        setPortalHighContrast(false);
    }
}

void PlasmaFusionKcm::onConfigChanged(const KConfigGroup &group, const QByteArrayList &names)
{
    const QString name = group.name();
    if (reapplyingDecoration() && !m_saving) {
        if (name == u"KDE" && names.contains("LookAndFeelPackage")) {
            // Plasma switched the Global Theme on its own (Follow sunset). It stores the new theme
            // first and then applies it, window decoration included, which takes a moment; check
            // a few times and put the chosen window buttons back once they were replaced.
            for (const int delay : {1500, 3000, 6000, 10000}) {
                QTimer::singleShot(delay, this, &PlasmaFusionKcm::restoreDecorationIfReplaced);
            }
        } else if (name == s_kwinDecorationGroup) {
            QTimer::singleShot(600, this, &PlasmaFusionKcm::restoreDecorationIfReplaced);
        }
    }
    static const QStringList watched = {
        u"KDE"_s,
        u"General"_s,
        s_kwinDecorationGroup,
        u"Effect-overview"_s,
        u"Input"_s,
        s_tabletScriptGroup,
        u"Decoration"_s,
        u"Effects"_s,
        u"Icons"_s,
        u"Power"_s,
        u"TopBar"_s,
        u"Dock"_s,
        s_snapScriptGroup,
        s_placementScriptGroup,
        u"Desktops"_s,
        u"Gestures"_s,
        u"Plugins"_s,
        s_shortcutsConfigGroup,
    };
    if (watched.contains(name)) {
        m_reloadTimer.start();
    }
}

bool PlasmaFusionKcm::isSaveNeeded() const
{
    return !(m_current == m_saved) || !m_launcherMixedSet.isEmpty();
}

// The defaults, except for what cannot be changed right now (a missing dock, top bar, quick
// settings, launcher or Folder View desktop, a stopped shell, no high-contrast scheme): those
// keep the value on the page.
PlasmaFusionKcm::State PlasmaFusionKcm::defaultState() const
{
    State defaults;
    // With the Plasma Fusion decoration installed, the default is to use it.
    defaults.fusionDecoration = m_decorationInstalled;
    if (!m_dockAvailable) {
        defaults.magnify = m_current.magnify;
        defaults.magnifiedSize = m_current.magnifiedSize;
        defaults.dockSize = m_current.dockSize;
        defaults.dockPosition = m_current.dockPosition;
        defaults.groupWindows = m_current.groupWindows;
        defaults.homeIndicator = m_current.homeIndicator;
    }
    if (!m_topBarAvailable) {
        defaults.globalMenu = m_current.globalMenu;
        defaults.solidTopBar = m_current.solidTopBar;
    }
    if (!m_topBarHidingAvailable) {
        defaults.topBarAutoHide = m_current.topBarAutoHide;
    }
    if (!m_liveChipsAvailable) {
        defaults.alwaysShowIsland = m_current.alwaysShowIsland;
    }
    if (!m_topBarAvailable || !m_metersAvailable) {
        defaults.systemMeters = m_current.systemMeters;
    }
    if (!m_quickSettingsAvailable) {
        defaults.keyboardPolicy = m_current.keyboardPolicy;
        defaults.quickSettingsWidth = m_current.quickSettingsWidth;
    }
    if (!m_launcherAvailable) {
        defaults.launcherRecentFiles = m_current.launcherRecentFiles;
        defaults.launcherRecentApps = m_current.launcherRecentApps;
        defaults.launcherPlaces = m_current.launcherPlaces;
    }
    if (!m_folderAvailable) {
        defaults.desktopIcons = m_current.desktopIcons;
        defaults.iconSize = m_current.iconSize;
    }
    if (!m_shellRunning) {
        defaults.glass = m_current.glass;
        defaults.everyScreen = m_current.everyScreen;
        defaults.everyDock = m_current.everyDock;
    }
    // Without a dock "Dock on every screen" keeps its default (off) too: going off needs no dock
    // (it removes the copies' panels), going on does, and the default never turns it on.
    return defaults;
}

bool PlasmaFusionKcm::isDefaults() const
{
    return m_current == defaultState();
}

void PlasmaFusionKcm::defaults()
{
    KQuickManagedConfigModule::defaults();
    const bool beforeFusionDeco = m_current.fusionDecoration;
    m_current = defaultState();
    if (beforeFusionDeco != m_current.fusionDecoration) {
        Q_EMIT environmentChanged();
    }
    emitAll();
    settingsChanged();
}

void PlasmaFusionKcm::save()
{
    KQuickManagedConfigModule::save();
    m_saving = true;
    setErrorText(QString());
    setInfoText(QString());
    const bool shadowCsdAvailBefore = shadowCsdAvailable();
    updateEnvironment();
    const State before = m_saved;
    const State after = m_current;

    // 1. Style. A Global Theme brings its own window decoration and colour scheme, so the window
    //    buttons and high contrast are applied again after it. Snapshot whether LeftCircles' XIA/_
    //    layout was still in effect before applyStyle() so a Global Theme reset preserves any saved
    //    custom-order backup while a prior manual reset to M/IAX invalidates it.
    bool preThemeLeftLayout = false;
    {
        KSharedConfig::Ptr kwinBefore = KSharedConfig::openConfig(u"kwinrc"_s);
        kwinBefore->reparseConfiguration();
        const KConfigGroup decoBefore(kwinBefore, s_kwinDecorationGroup);
        preThemeLeftLayout = decoBefore.readEntry("ButtonsOnLeft", u"M"_s) == u"XIA"_s && decoBefore.readEntry("ButtonsOnRight", u"IAX"_s) == u"_"_s;
    }
    bool decoration = after.buttonStyle != before.buttonStyle || after.fusionDecoration != before.fusionDecoration;
    bool styleApplied = false;
    bool themeApplied = false;
    if (after.style != before.style && after.style != OtherStyle) {
        styleApplied = applyStyle(after.style);
        themeApplied = styleApplied && after.style != FollowSunset;
        decoration = true;
    }
    // 2. Colour scheme: high contrast on top of the Global Theme's scheme, or back to it, and the
    //    gsettings key the portal's contrast is served from.
    if (after.highContrast != before.highContrast || (after.highContrast && themeApplied)) {
        applyColorScheme(after.highContrast);
        setPortalHighContrast(after.highContrast);
    } else if (styleApplied && !after.highContrast) {
        // Switching to Dark, Light, or Follow sunset clears any stale portal high-contrast flag
        // left behind by an earlier Global Theme switch that replaced the colour scheme without
        // touching gsettings.
        setPortalHighContrast(false);
    }
    // 3. Accent colour, on top of the colour scheme the style just applied.
    if (!after.sameAccent(before)) {
        applyAccent(after);
    }
    // 4. KWin: window buttons, snap layouts, hot corner, touchpad gestures (one reconfigure),
    //    desktops in one row, glass, tablet.
    bool reconfigure = false;
    if (decoration) {
        if (applyDecoration(after.buttonStyle, themeApplied && preThemeLeftLayout)) {
            reconfigure = true;
        } else {
            m_current.buttonStyle = before.buttonStyle;
            m_current.fusionDecoration = before.fusionDecoration;
        }
    }
    if (after.snapTrigger != before.snapTrigger) {
        applySnapTrigger(after.snapTrigger);
        reconfigure = true;
    }
    if (after.keepAboveBorder != before.keepAboveBorder) {
        applyKeepAboveBorder(after.keepAboveBorder);
        reconfigure = true;
    }
    if (after.shadowCsd != before.shadowCsd) {
        if (applyShadowCsd(after.shadowCsd)) {
            reconfigure = true;
        } else {
            m_current.shadowCsd = before.shadowCsd;
        }
    }
    if (after.activeWindowBorder != before.activeWindowBorder) {
        applyActiveWindowBorder(after.activeWindowBorder);
        reconfigure = true;
    }
    if (applyTilingSettings(before, after)) {
        reconfigure = true;
    }
    if (after.tilingShortcutPreset != before.tilingShortcutPreset) {
        if (!applyTilingShortcutPreset(after.tilingShortcutPreset)) {
            m_current.tilingShortcutPreset = before.tilingShortcutPreset;
        }
    }
    if (after.hotCorner != before.hotCorner) {
        applyHotCorner(after.hotCorner);
        reconfigure = true;
    }
    // The snap script reads its gesture keys when a gesture comes, from KWin's copy of kwinrc.
    if (applyGestures(before, after)) {
        reconfigure = true;
    }
    if (after.desktopsInOneRow != before.desktopsInOneRow) {
        applyDesktopRows(after.desktopsInOneRow);
    }
    if (reconfigure) {
        reconfigureKWin(after.hotCorner != before.hotCorner);
    }
    // Glass also changes the panels and widgets (step 6), so it needs the shell.
    const bool glassChanged = after.glass != before.glass && m_shellRunning;
    if (glassChanged) {
        applyGlassConfig(after.glass);
    } else if (after.glass != before.glass) {
        m_current.glass = before.glass;
    }
    // 5. Motion, file drag, battery, tablet.
    if (after.reduceMotion != before.reduceMotion) {
        applyReduceMotion(after.reduceMotion);
    }
    if (after.dndBehavior != before.dndBehavior) {
        applyDndBehavior(after.dndBehavior);
    }
    if (after.lighterOnCritical != before.lighterOnCritical) {
        applyLighterOnCritical(after.lighterOnCritical);
    }
    if (after.fileContentIndexing != before.fileContentIndexing) {
        applyFileContentIndexing(after.fileContentIndexing);
    }
    if (after.iconsMode != before.iconsMode) {
        applyIconsMode(after.iconsMode);
    }
    // 5b. Lock screen notification privacy (kscreenlockerrc).
    if (after.lockNotifications != before.lockNotifications) {
        writeLockEntry(u"showNotifications"_s, after.lockNotifications);
    }
    if (after.lockNotificationSummaries != before.lockNotificationSummaries) {
        writeLockEntry(u"showNotificationSummaries"_s, after.lockNotificationSummaries);
    }
    applyTabletConfig(before, after);

    // 6. Plasma shell. A switch whose dock, top bar or desktop went away meanwhile (the shell
    //    stopped) keeps the value last read, so the page shows what is in effect.
    if (after.magnify != before.magnify) {
        if (m_dockAvailable) {
            applyMagnify(after.magnify);
        } else {
            m_current.magnify = before.magnify;
        }
    }
    if (after.magnifiedSize != before.magnifiedSize) {
        if (m_dockAvailable) {
            applyMagnifiedSize(after.magnifiedSize);
        } else {
            m_current.magnifiedSize = before.magnifiedSize;
        }
    }
    if (after.dockSize != before.dockSize) {
        if (m_dockAvailable) {
            applyDockSize(after.dockSize);
        } else {
            m_current.dockSize = before.dockSize;
        }
    }
    if (after.dockPosition != before.dockPosition) {
        if (m_dockAvailable) {
            applyDockPosition(after.dockPosition);
        } else {
            m_current.dockPosition = before.dockPosition;
        }
    }
    if (after.topBarAutoHide != before.topBarAutoHide) {
        if (m_topBarHidingAvailable) {
            applyTopBarAutoHide(after.topBarAutoHide);
        } else {
            m_current.topBarAutoHide = before.topBarAutoHide;
        }
    }
    if (after.alwaysShowIsland != before.alwaysShowIsland) {
        if (m_liveChipsAvailable) {
            if (!applyWidgetKey(u"org.plasmafusion.livechips"_s,
                                u"alwaysShowIsland"_s,
                                after.alwaysShowIsland ? u"true"_s : u"false"_s,
                                i18nc("@info", "The Live Activity pill setting could not be changed."))) {
                m_current.alwaysShowIsland = before.alwaysShowIsland;
            }
        } else {
            m_current.alwaysShowIsland = before.alwaysShowIsland;
        }
    }
    if (after.groupWindows != before.groupWindows) {
        if (m_dockAvailable) {
            applyWidgetKey(u"org.plasmafusion.dock"_s,
                           u"groupWindows"_s,
                           after.groupWindows ? u"true"_s : u"false"_s,
                           i18nc("@info", "The dock setting could not be changed."));
        } else {
            m_current.groupWindows = before.groupWindows;
        }
    }
    if (after.homeIndicator != before.homeIndicator) {
        if (m_dockAvailable) {
            applyWidgetKey(u"org.plasmafusion.dock"_s,
                           u"homeIndicator"_s,
                           after.homeIndicator ? u"true"_s : u"false"_s,
                           i18nc("@info", "The dock setting could not be changed."));
        } else {
            m_current.homeIndicator = before.homeIndicator;
        }
    }
    // The launcher's sections: every launcher widget's key (one is hidden next to the Fusion dock).
    const struct {
        bool State::*field;
        QString key;
    } launcherKeys[] = {
        {&State::launcherRecentFiles, u"showRecommended"_s},
        {&State::launcherRecentApps, u"showRecentApps"_s},
        {&State::launcherPlaces, u"showPlaces"_s},
    };
    for (const auto &k : launcherKeys) {
        // A key the launchers differ on is written when the page set it, even to the value shown.
        if (after.*k.field == before.*k.field && !m_launcherMixedSet.contains(k.key)) {
            continue;
        }
        if (m_launcherAvailable) {
            if (applyWidgetKey(u"org.plasmafusion.launcher"_s,
                               k.key,
                               after.*k.field ? u"true"_s : u"false"_s,
                               i18nc("@info", "The launcher setting could not be changed."))) {
                m_launcherMixed.remove(k.key);
            }
        } else {
            m_current.*k.field = before.*k.field;
        }
    }
    m_launcherMixedSet.clear();
    Q_EMIT shellStateChanged(); // the launcher keys written agree now
    if (after.globalMenu != before.globalMenu) {
        if (m_topBarAvailable) {
            applyGlobalMenu(after.globalMenu);
        } else {
            m_current.globalMenu = before.globalMenu;
        }
    }
    if (after.systemMeters != before.systemMeters) {
        if (m_topBarAvailable && m_metersAvailable) {
            applySystemMeters(after.systemMeters);
        } else {
            m_current.systemMeters = before.systemMeters;
        }
    }
    const bool topBarChanged = after.solidTopBar != before.solidTopBar;
    if (topBarChanged && !m_topBarAvailable) {
        m_current.solidTopBar = before.solidTopBar;
    }
    if (glassChanged || (topBarChanged && m_topBarAvailable)) {
        // At 10 % battery the power service holds the widgets at solid; they follow the level
        // when it restores the remembered one.
        applyPanels(m_current.glass, m_current.solidTopBar, glassChanged && !m_powerCritical);
    }
    if (after.everyScreen != before.everyScreen) {
        if (m_shellRunning) {
            applyEveryScreen(after.everyScreen);
        } else {
            m_current.everyScreen = before.everyScreen;
        }
    }
    if (after.everyDock != before.everyDock) {
        // Off needs no dock (the user may have removed every one): it removes the copies' panels
        // and stores the choice. On needs a dock to copy.
        if (m_shellRunning && (m_dockAvailable || !after.everyDock)) {
            applyEveryDock(after.everyDock);
        } else {
            m_current.everyDock = before.everyDock;
        }
    }
    if (after.desktopIcons != before.desktopIcons || after.iconSize != before.iconSize) {
        if (m_folderAvailable) {
            applyDesktop(before, after);
        } else {
            m_current.desktopIcons = before.desktopIcons;
            m_current.iconSize = before.iconSize;
        }
    }
    if (after.keyboardPolicy != before.keyboardPolicy) {
        if (m_quickSettingsAvailable) {
            static const QStringList policies = {u"tablet"_s, u"touch"_s, u"never"_s};
            if (!applyQuickSettingsKey(u"keyboardPolicy"_s,
                                       jsString(policies.value(after.keyboardPolicy)),
                                       i18nc("@info", "The on-screen keyboard setting could not be changed."))) {
                m_current.keyboardPolicy = before.keyboardPolicy;
            }
        } else {
            m_current.keyboardPolicy = before.keyboardPolicy;
        }
    }
    if (after.quickSettingsWidth != before.quickSettingsWidth) {
        if (m_quickSettingsAvailable) {
            if (!applyQuickSettingsKey(u"popupWidth"_s,
                                       QString::number(after.quickSettingsWidth),
                                       i18nc("@info", "The Quick Settings pop-up width could not be changed."))) {
                m_current.quickSettingsWidth = before.quickSettingsWidth;
            }
        } else {
            m_current.quickSettingsWidth = before.quickSettingsWidth;
        }
    }

    if (after.style == FollowSunset && before.style != FollowSunset) {
        m_reapplyDecorationUntil = QDeadlineTimer(20000);
    }
    if (decoration) {
        // applyDecoration uses the Plasma Fusion decoration whenever it is installed.
        m_current.fusionDecoration = m_decorationInstalled;
    }
    m_saved = m_current;
    if (!m_errorText.isEmpty()) {
        // Something could not be applied: show what is set now rather than what was asked for
        // (a failed Global Theme leaves the other style in place, and no configuration change
        // may follow that would reload the page).
        State state = m_current;
        loadConfigState(state);
        m_current = state;
        m_saved = state;
        m_shellStateDeferred = true;
    }
    updateEnvironment();
    if (before.fusionDecoration != m_current.fusionDecoration || shadowCsdAvailBefore != shadowCsdAvailable()) {
        Q_EMIT environmentChanged();
    }
    emitAll();
    m_saving = false;
    settingsChanged();
    if (m_shellStateDeferred) {
        m_shellStateDeferred = false;
        requestShellState();
    }
}

bool PlasmaFusionKcm::runTool(const QString &program, const QStringList &arguments)
{
    const QString path = QStandardPaths::findExecutable(program);
    if (path.isEmpty()) {
        addError(i18nc("@info", "%1 was not found.", program));
        return false;
    }
    QProcess process;
    process.setProcessChannelMode(QProcess::MergedChannels);
    process.start(path, arguments);
    if (!process.waitForStarted(s_dbusTimeout) || !process.waitForFinished(s_toolTimeout)) {
        process.kill();
        process.waitForFinished(1000);
        addError(i18nc("@info", "%1 did not finish.", program));
        return false;
    }
    const QString output = QString::fromLocal8Bit(process.readAll()).trimmed();
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0) {
        addError(i18nc("@info %1 program, %2 its output", "%1 failed: %2", program, output));
        return false;
    }
    qCDebug(KCM_PLASMAFUSION) << program << arguments << output;
    return true;
}

bool PlasmaFusionKcm::fitWallpaperVideo(const QString &sourcePath)
{
    // A wallpaper never needs more pixels or frames than the screen has, and the decoder's cost
    // follows the file: the fit tool does the work, this only starts it and points the wallpaper at
    // the result. Arguments are passed as a list, never through a shell.
    // QML's url has no toLocalFile(): the file dialog hands over a file:// string.
    const QString path = sourcePath.startsWith(u"file:"_s) ? QUrl(sourcePath).toLocalFile() : sourcePath;
    if (path.isEmpty()) {
        addError(i18nc("@info", "Choose a local video file."));
        return false;
    }
    const QString tool = QStandardPaths::findExecutable(u"plasma-fusion"_s);
    if (tool.isEmpty()) {
        addError(i18nc("@info", "plasma-fusion was not found."));
        return false;
    }
    if (m_fitProcess) {
        addError(i18nc("@info", "A video is already being fitted."));
        return false;
    }
    // Encoding takes from seconds to minutes: the page keeps working (busy) and the result is
    // handled when the tool ends. Waiting here froze System Settings for the whole encode and
    // killed any encode longer than a minute.
    auto *process = new QProcess(this);
    process->setProcessChannelMode(QProcess::MergedChannels);
    auto *deadline = new QTimer(process);
    deadline->setSingleShot(true);
    auto timedOut = std::make_shared<bool>(false);
    connect(deadline, &QTimer::timeout, process, [process, timedOut] {
        *timedOut = true;
        process->terminate();
        QTimer::singleShot(s_fitStopGrace, process, [process] {
            process->kill();
        });
    });
    connect(process, &QProcess::finished, this, [this, process, timedOut] {
        finishWallpaperVideoFit(process, *timedOut);
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            addError(i18nc("@info", "plasma-fusion could not be started."));
            process->deleteLater();
            setInfoText(QString());
            if (m_fitProcess == process) {
                setFitProcess(nullptr);
            }
        }
    });
    setErrorText(QString());
    setFitProcess(process);
    setInfoText(i18nc("@info", "Fitting the video to this screen…"));
    process->start(tool, {u"wallpaper-video"_s, u"fit"_s, path});
    deadline->start(s_fitTimeout);
    return true;
}

void PlasmaFusionKcm::stopWallpaperVideoFit()
{
    QProcess *process = m_fitProcess;
    if (!process) {
        return;
    }
    m_fitProcess = nullptr;
    process->disconnect(this);
    // SIGTERM first: the tool then stops its encoder and removes the unfinished file.
    process->terminate();
    if (!process->waitForFinished(s_fitStopGrace)) {
        process->kill();
        process->waitForFinished(1000);
    }
    delete process;
}

void PlasmaFusionKcm::finishWallpaperVideoFit(QProcess *process, bool timedOut)
{
    process->deleteLater();
    if (m_fitProcess == process) {
        setFitProcess(nullptr);
    }
    setInfoText({});
    if (timedOut) {
        addError(i18nc("@info", "Fitting the video did not finish in time."));
        return;
    }
    const QString output = QString::fromLocal8Bit(process->readAll()).trimmed();
    if (process->exitStatus() != QProcess::NormalExit || process->exitCode() != 0) {
        addError(output.isEmpty() ? i18nc("@info", "The video could not be fitted.") : output);
        return;
    }
    // The tool prints "fitted: PATH", or "already fitted: PATH" when the cache already has it; both
    // are success. Taking everything after the first colon handles either.
    QString fitted;
    for (const QString &line : output.split(QLatin1Char('\n'))) {
        if (line.startsWith(u"fitted:") || line.startsWith(u"already fitted:")) {
            fitted = line.section(QLatin1Char(':'), 1).trimmed();
        }
    }
    if (fitted.isEmpty() || !QFileInfo::exists(fitted)) {
        addError(i18nc("@info", "The fit tool did not produce a file."));
        return;
    }
    // The path is data: a JavaScript string literal (jsString), never text between quotes of the
    // script. A quote in a file name broke the script, and a crafted name could add statements.
    const QString script = QStringLiteral(
                               "var ds = desktops();"
                               " for (var i = 0; i < ds.length; i++) {"
                               " var d = ds[i];"
                               " d.wallpaperPlugin = 'org.plasmafusion.ambient';"
                               " d.currentConfigGroup = ['Wallpaper', 'org.plasmafusion.ambient', 'General'];"
                               " d.writeConfig('Video', %1);"
                               " d.writeConfig('Image', '');"
                               " d.reloadConfig();"
                               " }")
                               .arg(jsString(fitted));
    QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/PlasmaShell"_s, u"org.kde.PlasmaShell"_s, u"evaluateScript"_s);
    QVariantList arguments;
    arguments << script;
    message.setArguments(arguments);
    const QDBusMessage reply = QDBusConnection::sessionBus().call(message, QDBus::Block, s_dbusTimeout);
    if (reply.type() != QDBusMessage::ReplyMessage) {
        addError(i18nc("@info", "The fitted video could not be set as the wallpaper."));
        return;
    }
    setInfoText(i18nc("@info", "The video was fitted to this screen and set as the wallpaper."));
}

bool PlasmaFusionKcm::applyStyle(int style)
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();
    KConfigGroup kde(globals, u"KDE"_s);
    // The light/dark pair Plasma switches between (automatic switching and the Dark style tile).
    kde.writeEntry("DefaultLightLookAndFeel", s_lightLookAndFeel, KConfig::Notify);
    kde.writeEntry("DefaultDarkLookAndFeel", s_darkLookAndFeel, KConfig::Notify);
    if (style == FollowSunset) {
        // Plasma's lookandfeelautoswitcher applies the theme for the time of day right away.
        kde.writeEntry("AutomaticLookAndFeel", true, KConfig::Notify);
        globals->sync();
        return true;
    }
    // Automatic switching off in the same write, so the switcher (which reacts to the pair
    // changing) does not apply a theme of its own meanwhile; plasma-apply-lookandfeel (no
    // --keep-auto) turns it off as well, like choosing a Global Theme does.
    kde.writeEntry("AutomaticLookAndFeel", false, KConfig::Notify);
    globals->sync();
    return runTool(u"plasma-apply-lookandfeel"_s, {u"--apply"_s, style == LightStyle ? s_lightLookAndFeel : s_darkLookAndFeel});
}

// High contrast on: the Plasma Fusion High Contrast scheme. Off: the scheme of the Global Theme
// in use (Plasma Fusion Light or Dark). plasma-apply-colorscheme keeps the accent colour.
bool PlasmaFusionKcm::applyColorScheme(bool highContrast)
{
    const QString scheme = highContrast ? s_highContrastScheme : (currentVariantIsLight() ? s_lightScheme : s_darkScheme);
    return runTool(u"plasma-apply-colorscheme"_s, {scheme});
}

// The XDG settings portal's contrast key is served by the GTK portal from the gsettings key
// org.gnome.desktop.a11y.interface high-contrast; xdg-desktop-portal-kde 6.7.5 does not serve
// contrast at all (its appearance keys are color-scheme, accent-color and reduced-motion), so the
// scheme alone cannot reach applications that follow the portal. Written quietly: gsettings or its
// schema can be absent, which is not an error the user needs to see (settings plan task 2,
// PLAN.md of 2026-10-05, the maintainer's records).
void PlasmaFusionKcm::setPortalHighContrast(bool value)
{
    if (QStandardPaths::findExecutable(u"gsettings"_s).isEmpty()) {
        qCDebug(KCM_PLASMAFUSION) << "gsettings not found; the portal contrast key is not written";
        return;
    }
    QProcess process;
    process.setProcessChannelMode(QProcess::MergedChannels);
    process.start(u"gsettings"_s, {u"set"_s, u"org.gnome.desktop.a11y.interface"_s, u"high-contrast"_s, value ? u"true"_s : u"false"_s});
    if (!process.waitForFinished(s_toolTimeout)) {
        process.kill();
        process.waitForFinished(1000);
    }
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0) {
        qCDebug(KCM_PLASMAFUSION) << "gsettings high-contrast not written (schema missing?)";
    }
}

bool PlasmaFusionKcm::applyAccent(const State &state)
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();
    KConfigGroup general(globals, u"General"_s);

    // The Colors page's keys; like its settings object, a value equal to the default is removed.
    QString accentArgument;
    switch (state.accentMode) {
    case CustomAccent:
        general.writeEntry("AccentColor", state.accentColor, KConfig::Notify);
        general.writeEntry("LastUsedCustomAccentColor", state.accentColor, KConfig::Notify);
        general.revertToDefault("accentColorFromWallpaper", KConfig::Notify);
        accentArgument = state.accentColor.name(QColor::HexRgb);
        break;
    case WallpaperAccent: {
        QColor color = m_wallpaperColor;
        if (!color.isValid()) {
            const QDBusMessage message =
                QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/PlasmaShell"_s, u"org.kde.PlasmaShell"_s, u"color"_s);
            const QDBusMessage reply = QDBusConnection::sessionBus().call(message, QDBus::Block, s_dbusTimeout);
            if (reply.type() == QDBusMessage::ReplyMessage && !reply.arguments().isEmpty()) {
                color = QColor::fromRgba(reply.arguments().constFirst().toUInt());
            }
        }
        general.writeEntry("accentColorFromWallpaper", true, KConfig::Notify);
        if (color.isValid() && color.alpha() > 0) {
            color.setAlpha(255);
            general.writeEntry("AccentColor", color, KConfig::Notify);
            accentArgument = color.name(QColor::HexRgb);
        }
        // Without a colour yet, Plasma applies it as soon as it has one (accentColorFromWallpaper).
        break;
    }
    case SchemeAccent:
    default:
        general.revertToDefault("AccentColor", KConfig::Notify);
        general.revertToDefault("accentColorFromWallpaper", KConfig::Notify);
        accentArgument = u"transparent"_s; // the colour scheme's own accent
        break;
    }
    globals->sync();
    if (accentArgument.isEmpty()) {
        return true;
    }
    // Writes the colour scheme into kdeglobals again with the accent (as the Colors page does on
    // Apply) and tells running applications.
    if (!runTool(u"plasma-apply-colorscheme"_s, {u"--accent-color"_s, accentArgument})) {
        return false;
    }
    // plasma-apply-colorscheme 6.7.5 announces the palette change (KGlobalSettings notifyChange,
    // PaletteChanged) before kdeglobals is written: its accent path does not sync, so the file is
    // written when the tool exits, and plasmashell can read the old accent. The tool has finished
    // now, so the change is announced again.
    QDBusMessage paletteChanged = QDBusMessage::createSignal(u"/KGlobalSettings"_s, u"org.kde.KGlobalSettings"_s, u"notifyChange"_s);
    paletteChanged.setArguments({0 /* PaletteChanged */, 0});
    QDBusConnection::sessionBus().send(paletteChanged);
    return true;
}

bool PlasmaFusionKcm::applyDecoration(int buttonStyle, bool preserveLeftBackup)
{
    updateDecorationInstalled();
    const bool left = buttonStyle == LeftCircles;

    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup decoration(kwin, s_kwinDecorationGroup);
    if (m_decorationInstalled) {
        decoration.writeEntry("library", s_decorationId, KConfig::Notify);
        decoration.writeEntry("theme", QString(), KConfig::Notify);
    } else {
        const QString theme = expectedAuroraeTheme(currentVariantIsLight(), buttonStyle);
        if (QStandardPaths::locate(QStandardPaths::GenericDataLocation, u"aurorae/themes/%1/metadata.desktop"_s.arg(theme)).isEmpty()) {
            addError(i18nc("@info", "The window decoration theme %1 is not installed.", theme));
            return false;
        }
        decoration.writeEntry("library", s_auroraeLibrary, KConfig::Notify);
        decoration.writeEntry("theme", QString(s_auroraeThemePrefix + theme), KConfig::Notify);
    }
    decoration.writeEntry("NoPlugin", false, KConfig::Notify);

    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup fusionDecoration(fusion, s_decorationConfigGroup);
    const bool wasLeft = fusionDecoration.readEntry("ButtonStyle", QString()) == s_buttonStyleNames.value(LeftCircles);
    const bool hasPrevLeft = fusionDecoration.hasKey("PreviousButtonsOnLeft");
    const bool hasPrevRight = fusionDecoration.hasKey("PreviousButtonsOnRight");
    const bool hasPrevSaved = fusionDecoration.readEntry("PreviousButtonsSaved", false);
    const bool hasPrevious = hasPrevLeft || hasPrevRight || hasPrevSaved;

    // Button order. Both the Aurorae -Left themes and kde-gtk-config (which syncs
    // gtk-decoration-layout for Chrome, Electron, Firefox, and GTK 3/4 CSD windows from kwinrc)
    // require ButtonsOnLeft=XIA and ButtonsOnRight=_ for LeftCircles. The compiled decoration
    // ignores ButtonsOnLeft/ButtonsOnRight in LeftCircles mode, so syncing them keeps CSD apps
    // and KWin scripts aligned without changing SSD rendering. Save explicit user overrides
    // (preserving absent/inherited keys via revertToDefault on restore) before switching to
    // LeftCircles so switching away restores custom or inherited orders cleanly.
    const KConfig kwinUser(u"kwinrc"_s, KConfig::SimpleConfig);
    const KConfigGroup userDecoration(&kwinUser, s_kwinDecorationGroup);
    const bool userHasLeft = userDecoration.hasKey("ButtonsOnLeft");
    const bool userHasRight = userDecoration.hasKey("ButtonsOnRight");
    const QString userLeft = userHasLeft ? userDecoration.readEntry("ButtonsOnLeft", QString()) : QString();
    const QString userRight = userHasRight ? userDecoration.readEntry("ButtonsOnRight", QString()) : QString();
    const QString effLeft = decoration.hasKey("ButtonsOnLeft") ? decoration.readEntry("ButtonsOnLeft", QString()) : u"M"_s;
    const QString effRight = decoration.hasKey("ButtonsOnRight") ? decoration.readEntry("ButtonsOnRight", QString()) : u"IAX"_s;
    const bool leftLayoutWritten = effLeft == u"XIA" && effRight == u"_";
    const bool partialLeftLayout = wasLeft && !leftLayoutWritten && (effLeft == u"XIA" || effRight == u"_");
    if (left) {
        if (!leftLayoutWritten && !preserveLeftBackup && !partialLeftLayout) {
            const bool hasCustomOrder = effLeft != u"M" || effRight != u"IAX";
            bool backupDirty = false;
            if (hasCustomOrder) {
                if (userHasLeft) {
                    fusionDecoration.writeEntry("PreviousButtonsOnLeft", userLeft);
                } else {
                    fusionDecoration.deleteEntry("PreviousButtonsOnLeft");
                }
                if (userHasRight) {
                    fusionDecoration.writeEntry("PreviousButtonsOnRight", userRight);
                } else {
                    fusionDecoration.deleteEntry("PreviousButtonsOnRight");
                }
                if (!userHasLeft && !userHasRight) {
                    fusionDecoration.writeEntry("PreviousButtonsSaved", true);
                } else {
                    fusionDecoration.deleteEntry("PreviousButtonsSaved");
                }
                backupDirty = true;
            } else if (hasPrevious) {
                fusionDecoration.deleteEntry("PreviousButtonsOnLeft");
                fusionDecoration.deleteEntry("PreviousButtonsOnRight");
                fusionDecoration.deleteEntry("PreviousButtonsSaved");
                backupDirty = true;
            }
            if (backupDirty && !fusion->sync()) {
                kwin->markAsClean();
                addError(i18nc("@info", "The window button layout backup could not be saved."));
                return false;
            }
        }
        decoration.writeEntry("ButtonsOnLeft", u"XIA"_s, KConfig::Notify);
        decoration.writeEntry("ButtonsOnRight", u"_"_s, KConfig::Notify);
        if (!kwin->sync()) {
            addError(i18nc("@info", "The window button layout could not be saved."));
            return false;
        }
    } else {
        if (!m_decorationInstalled || leftLayoutWritten || partialLeftLayout || preserveLeftBackup) {
            if (hasPrevious) {
                if (hasPrevLeft) {
                    decoration.writeEntry("ButtonsOnLeft", fusionDecoration.readEntry("PreviousButtonsOnLeft", QString()), KConfig::Notify);
                } else {
                    decoration.revertToDefault("ButtonsOnLeft", KConfig::Notify);
                }
                if (hasPrevRight) {
                    decoration.writeEntry("ButtonsOnRight", fusionDecoration.readEntry("PreviousButtonsOnRight", QString()), KConfig::Notify);
                } else {
                    decoration.revertToDefault("ButtonsOnRight", KConfig::Notify);
                }
            } else {
                decoration.writeEntry("ButtonsOnLeft", u"M"_s, KConfig::Notify);
                decoration.writeEntry("ButtonsOnRight", u"IAX"_s, KConfig::Notify);
            }
        }
        if (!kwin->sync()) {
            addError(i18nc("@info", "The window button layout could not be saved."));
            return false;
        }
        if (hasPrevious) {
            fusionDecoration.deleteEntry("PreviousButtonsOnLeft");
            fusionDecoration.deleteEntry("PreviousButtonsOnRight");
            fusionDecoration.deleteEntry("PreviousButtonsSaved");
        }
    }

    // The decoration reads this when KWin reconfigures.
    fusionDecoration.writeEntry("ButtonStyle", s_buttonStyleNames.value(buttonStyle), KConfig::Notify);
    if (!fusion->sync()) {
        addError(i18nc("@info", "The window button style could not be saved."));
        return false;
    }
    return true;
}

void PlasmaFusionKcm::applySnapTrigger(int trigger)
{
    // Read by the decoration when KWin reconfigures (fusionconfig.cpp).
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, s_decorationConfigGroup).writeEntry("SnapLayoutsOnHover", trigger == SnapHover, KConfig::Notify);
    fusion->sync();
}

void PlasmaFusionKcm::applyKeepAboveBorder(bool on)
{
    // Read by the decoration when KWin reconfigures (fusionconfig.cpp).
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, s_decorationConfigGroup).writeEntry("KeepAboveBorder", on, KConfig::Notify);
    fusion->sync();
}

bool PlasmaFusionKcm::applyShadowCsd(bool on)
{
    if (on) {
        updateEnvironment();
        KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
        kwin->reparseConfiguration();
        const KConfigGroup decorationGroup(kwin, s_kwinDecorationGroup);
        const QString library = decorationGroup.readEntry("library", QString());
        const bool noPlugin = decorationGroup.readEntry("NoPlugin", false);
        if (!m_kwinSupportsShadowStyle || !m_decorationInstalled || !m_decorationSupportsShadow || noPlugin || library != s_decorationId) {
            addError(i18nc("@info", "Drop shadows for Chromium and Steam require Plasma 6.8 and the Plasma Fusion window decoration."));
            return false;
        }
    }

    const QString stateDir = shadowCsdStateDir();
    ShadowCsdLock lock;
    const QString lockErr = lock.lock(stateDir + u"/shadow-csd-rules.lock"_s);
    if (!lockErr.isEmpty()) {
        addError(i18nc("@info %1 reason", "Could not lock window rules configuration: %1", lockErr));
        return false;
    }

    // Refuse before touching kwinrulesrc if ShadowCsd is locked to a conflicting value by policy,
    // while still allowing repair when an immutable preference already matches the requested state.
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup fusionDeco(fusion, s_decorationConfigGroup);
    if (fusionDeco.isEntryImmutable(s_shadowCsdKey) && fusionDeco.readEntry(s_shadowCsdKey, false) != on) {
        addError(i18nc("@info", "Could not save the drop shadow preference."));
        return false;
    }

    const QString rulesPath = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + u"/kwinrulesrc"_s;
    const QString stateFilePath = stateDir + u"/shadow-csd-rules"_s;
    const QStringList managedUuids = {s_shadowCsdChromiumUuid, s_shadowCsdSteamUuid};

    struct FileSnapshot {
        bool ok = false;
        bool existed = false;
        QByteArray data;
        QFileDevice::Permissions perms{};
    };
    const auto captureSnapshot = [](const QString &path) -> FileSnapshot {
        FileSnapshot snap;
        const QFileInfo fi(path);
        if (fi.isSymLink()) {
            return snap;
        }
        if (!fi.exists()) {
            snap.ok = true;
            return snap;
        }
        if (!fi.isFile()) {
            return snap;
        }
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly)) {
            return snap;
        }
        snap.existed = true;
        snap.perms = fi.permissions();
        snap.data = f.readAll();
        snap.ok = (f.error() == QFileDevice::NoError);
        return snap;
    };
    const auto restoreSnapshot = [](const QString &path, const FileSnapshot &snap) -> bool {
        if (!snap.existed) {
            if (!QFileInfo::exists(path) && !QFileInfo(path).isSymLink()) {
                return true;
            }
            return QFile::remove(path);
        }
        QSaveFile out(path);
        if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            return false;
        }
        if (out.write(snap.data) != snap.data.size()) {
            out.cancelWriting();
            return false;
        }
        out.setPermissions(snap.perms);
        return out.commit();
    };

    const FileSnapshot rulesSnap = captureSnapshot(rulesPath);
    if (!rulesSnap.ok) {
        addError(i18nc("@info", "Could not update the KWin rules file."));
        return false;
    }
    const FileSnapshot stateSnap = captureSnapshot(stateFilePath);
    if (!stateSnap.ok) {
        addError(i18nc("@info", "Could not update the KWin rules file."));
        return false;
    }

    if (on) {
        const QString descChromium = u"Plasma Fusion: Drop shadow for Chromium browsers"_s;
        const QString descSteam = u"Plasma Fusion: Drop shadow for Steam"_s;
        const ShadowCsdRuleSpec specs[] = {
            {&s_shadowCsdChromiumUuid, &descChromium, &s_shadowCsdChromiumPattern},
            {&s_shadowCsdSteamUuid, &descSteam, &s_shadowCsdSteamPattern},
        };

        // SimpleConfig edits only the user's kwinrulesrc without global cascade or [$d] tombstones.
        KConfig kwinRules(u"kwinrulesrc"_s, KConfig::SimpleConfig);
        KConfigGroup general(&kwinRules, u"General"_s);
        const bool hasOrder = general.hasKey("Order");
        const bool hasRules = general.hasKey("rules");
        const QString rawRules = hasRules ? general.readEntry("rules", QString()).trimmed() : QString();

        QStringList orderList;
        if (hasOrder) {
            orderList = parseRuleList(general.readEntry("Order", QString()));
        } else if (!rawRules.isEmpty()) {
            orderList = parseRuleList(rawRules);
        } else {
            bool inheritedExplicit = false;
            orderList = readInheritedKwinRulesOrder(rulesPath, managedUuids, &inheritedExplicit);
            if (!inheritedExplicit) {
                QStringList localGroups;
                for (const QString &grp : kwinRules.groupList()) {
                    if (grp != u"General" && !grp.startsWith(u'$') && !managedUuids.contains(grp)) {
                        localGroups.append(grp);
                    }
                }
                std::reverse(localGroups.begin(), localGroups.end());
                for (const QString &grp : localGroups) {
                    if (!orderList.contains(grp)) {
                        orderList.append(grp);
                    }
                }
            }
        }
        for (const QString &uid : managedUuids) {
            orderList.removeAll(uid);
        }
        // Always append managed rules to the END so user window rules always take precedence.
        orderList.append(managedUuids);
        general.writeEntry("Order", orderList.join(u','));

        // Never create [General] rules= when absent (in KWin 6.8 writing rules= triggers a
        // destructive migration). If a legacy non-empty rules= key already exists, append ours
        // to the end so KWin's one-time migration preserves both user rules and ours.
        if (hasRules && !rawRules.isEmpty()) {
            QStringList rulesList = parseRuleList(rawRules);
            for (const QString &uid : managedUuids) {
                rulesList.removeAll(uid);
            }
            rulesList.append(managedUuids);
            general.writeEntry("rules", rulesList.join(u','));
        }

        for (const ShadowCsdRuleSpec &spec : specs) {
            kwinRules.deleteGroup(*spec.uuid);
            KConfigGroup rule(&kwinRules, *spec.uuid);
            rule.writeEntry("Description", *spec.description);
            rule.writeEntry("Enabled", true);
            rule.writeEntry("decorationpolicy", u"shadow"_s);
            rule.writeEntry("decorationpolicyrule", 2);
            rule.writeEntry("hastransientparent", false);
            rule.writeEntry("hastransientparentmatch", 1);
            rule.writeEntry("types", 1);
            rule.writeEntry("wmclass", *spec.wmclass);
            rule.writeEntry("wmclasscomplete", false);
            rule.writeEntry("wmclassmatch", 3);
        }

        if (!kwinRules.sync()) {
            kwinRules.markAsClean();
            addError(i18nc("@info", "Could not save the KWin shadow rules."));
            return false;
        }

        bool stateCommitted = false;
        QSaveFile stateFile(stateFilePath);
        if (stateFile.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            const QByteArray body = (s_shadowCsdChromiumUuid + u'\n' + s_shadowCsdSteamUuid + u'\n').toUtf8();
            if (stateFile.write(body) == body.size()) {
                stateCommitted = stateFile.commit();
            } else {
                stateFile.cancelWriting();
            }
        }
        if (!stateCommitted) {
            const bool rulesRestored = restoreSnapshot(rulesPath, rulesSnap);
            if (!rulesRestored) {
                addError(i18nc("@info", "Could not save the KWin shadow rules, and could not restore the previous KWin rules."));
            } else {
                addError(i18nc("@info", "Could not save the KWin shadow rules."));
            }
            return false;
        }
    } else {
        if (rulesSnap.existed) {
            KConfig kwinRules(u"kwinrulesrc"_s, KConfig::SimpleConfig);
            for (const QString &uid : managedUuids) {
                kwinRules.deleteGroup(uid);
            }
            if (kwinRules.hasGroup(u"General"_s)) {
                KConfigGroup general(&kwinRules, u"General"_s);
                if (general.hasKey("Order")) {
                    const QStringList rawOrder = parseRuleList(general.readEntry("Order", QString()));
                    QStringList orderList = rawOrder;
                    for (const QString &uid : managedUuids) {
                        orderList.removeAll(uid);
                    }
                    if (orderList.isEmpty()) {
                        bool hasRemainingLocalGroups = false;
                        for (const QString &grp : kwinRules.groupList()) {
                            if (grp != u"General" && !grp.startsWith(u'$')) {
                                hasRemainingLocalGroups = true;
                                break;
                            }
                        }
                        if (rawOrder.isEmpty() || hasRemainingLocalGroups || !readInheritedKwinRulesOrder(rulesPath, managedUuids).isEmpty()) {
                            general.writeEntry("Order", QString());
                        } else {
                            general.deleteEntry("Order");
                        }
                    } else {
                        general.writeEntry("Order", orderList.join(u','));
                    }
                }
                if (general.hasKey("rules")) {
                    QStringList rulesList = parseRuleList(general.readEntry("rules", QString()));
                    for (const QString &uid : managedUuids) {
                        rulesList.removeAll(uid);
                    }
                    if (rulesList.isEmpty()) {
                        general.deleteEntry("rules");
                    } else {
                        general.writeEntry("rules", rulesList.join(u','));
                    }
                }
                if (general.keyList().isEmpty()) {
                    kwinRules.deleteGroup(u"General"_s);
                }
            }
            if (kwinRules.groupList().isEmpty()) {
                kwinRules.markAsClean();
                if (!QFile::remove(rulesPath) && QFileInfo::exists(rulesPath)) {
                    addError(i18nc("@info", "Could not remove the emptied KWin rules file."));
                    return false;
                }
            } else if (!kwinRules.sync()) {
                kwinRules.markAsClean();
                addError(i18nc("@info", "Could not update the KWin rules file."));
                return false;
            }
        }
        if (stateSnap.existed && !QFile::remove(stateFilePath) && QFileInfo::exists(stateFilePath)) {
            const bool rulesRestored = restoreSnapshot(rulesPath, rulesSnap);
            if (!rulesRestored) {
                addError(i18nc("@info", "Could not update the KWin rules file, and could not restore the previous KWin rules."));
            } else {
                addError(i18nc("@info", "Could not update the KWin rules file."));
            }
            return false;
        }
    }

    fusion->reparseConfiguration();
    KConfigGroup fusionGroup(fusion, s_decorationConfigGroup);
    fusionGroup.writeEntry(s_shadowCsdKey, on, KConfig::Notify);
    const bool synced = fusion->sync();
    if (!synced) {
        fusion->markAsClean();
    }
    fusion->reparseConfiguration();
    const bool effective = KConfigGroup(fusion, s_decorationConfigGroup).readEntry(s_shadowCsdKey, false);
    if (!synced || effective != on) {
        const bool rulesRestored = restoreSnapshot(rulesPath, rulesSnap);
        const bool stateRestored = restoreSnapshot(stateFilePath, stateSnap);
        if (!rulesRestored || !stateRestored) {
            addError(i18nc("@info", "Could not save the drop shadow preference, and could not restore the previous KWin rules."));
        } else {
            addError(i18nc("@info", "Could not save the drop shadow preference."));
        }
        return false;
    }
    return true;
}

void PlasmaFusionKcm::applyActiveWindowBorder(bool on)
{
    // Read by the decoration when KWin reconfigures (fusionconfig.cpp).
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, s_decorationConfigGroup).writeEntry("ActiveWindowBorder", on, KConfig::Notify);
    fusion->sync();
}

bool PlasmaFusionKcm::applyTilingSettings(const State &before, const State &after)
{
    const QString normBefore = normalizeAutoFloatApps(before.tilingAutoFloatApps);
    const QString normAfter = normalizeAutoFloatApps(after.tilingAutoFloatApps);
    if (m_current.tilingAutoFloatApps != normAfter) {
        m_current.tilingAutoFloatApps = normAfter;
    }
    const bool gapChanged = after.tilingGap != before.tilingGap;
    const bool masterChanged = after.tilingMasterFraction != before.tilingMasterFraction;
    const bool smartGapsChanged = after.tilingSmartGaps != before.tilingSmartGaps;
    const bool layoutOsdChanged = after.tilingLayoutOsd != before.tilingLayoutOsd;
    const bool layoutChanged = after.tilingDefaultLayout != before.tilingDefaultLayout;
    const bool autoFloatChanged = normAfter != normBefore;
    if (!gapChanged && !masterChanged && !smartGapsChanged && !layoutOsdChanged && !layoutChanged && !autoFloatChanged) {
        return false;
    }
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup placement(kwin, s_placementScriptGroup);
    if (gapChanged) {
        placement.writeEntry("StackGap", after.tilingGap, KConfig::Notify);
    }
    if (masterChanged) {
        placement.writeEntry("MasterFraction", QString::number(after.tilingMasterFraction / 100.0, 'f', 2), KConfig::Notify);
    }
    if (smartGapsChanged) {
        placement.writeEntry("SmartGaps", after.tilingSmartGaps, KConfig::Notify);
    }
    if (layoutOsdChanged) {
        placement.writeEntry("LayoutSwitchOsd", after.tilingLayoutOsd, KConfig::Notify);
    }
    if (layoutChanged) {
        placement.writeEntry("DefaultWorkspaceLayout", after.tilingDefaultLayout, KConfig::Notify);
    }
    if (autoFloatChanged) {
        if (normAfter.isEmpty()) {
            placement.deleteEntry("AutoFloatApps", KConfig::Notify);
        } else {
            placement.writeEntry("AutoFloatApps", normAfter, KConfig::Notify);
        }
    }
    kwin->sync();
    return true;
}

bool PlasmaFusionKcm::applyTilingShortcutPreset(int preset)
{
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup shortcutsGroup(fusion, s_shortcutsConfigGroup);
    const int prevPreset = tilingPresetFromName(shortcutsGroup.readEntry(s_tilingPresetKey, QString()));
    const bool hasOwnedKey = shortcutsGroup.hasKey(s_tilingPresetOwnedKey);
    const QStringList prevOwned = shortcutsGroup.readEntry(s_tilingPresetOwnedKey, QStringList());

    bool kgaOk = false;
    const QStringList kwinNames = kgaComponentShortcutNames(u"kwin"_s, &kgaOk);
    if (!kgaOk) {
        addError(i18nc("@info", "Global shortcuts service is not running; dynamic tiling shortcuts could not be changed."));
        m_tilingShortcutNote = i18nc("@info", "Global shortcuts service is not running.");
        return false;
    }

    const QSet<QString> registered(kwinNames.cbegin(), kwinNames.cend());
    m_kwinTilingShortcutsRegistered = registered.contains(s_tileWorkspaceAction);

    QStringList newOwned;
    struct MutatedAction {
        QString action;
        QList<int> previous;
        bool ownedBefore = false;
    };
    QList<MutatedAction> mutated;
    QStringList unchangedPrevOwned;
    QStringList retainedPrevOwned;
    QStringList conflicts;
    int preservedCustom = 0;
    int skippedUnregistered = 0;
    bool hadFailure = false;
    bool hasConfirmedFailure = false;

    enum class WriteOutcome {
        Verified,
        Refused,
        Mismatch,
        Unconfirmed
    };
    const auto verifyWrite = [](const QString &action, const QList<int> &expected) -> WriteOutcome {
        if (!kgaSetForeignShortcutKeys(u"kwin"_s, action, expected)) {
            return WriteOutcome::Refused;
        }
        bool verifyOk = false;
        bool hasMulti = false;
        const QList<int> after = kgaShortcutKeys(u"kwin"_s, action, &verifyOk, &hasMulti);
        if (!verifyOk) {
            return WriteOutcome::Unconfirmed;
        }
        return (!hasMulti && after == expected) ? WriteOutcome::Verified : WriteOutcome::Mismatch;
    };

    for (const TilingActionSpec &spec : tilingPresetSpecs()) {
        if (!registered.contains(spec.action)) {
            ++skippedUnregistered;
            continue;
        }
        bool readOk = false;
        bool hasMultiChord = false;
        const QList<int> current = kgaShortcutKeys(u"kwin"_s, spec.action, &readOk, &hasMultiChord);
        const bool previouslyTracked = prevPreset != TilingPresetOff && (!hasOwnedKey || prevOwned.contains(spec.action));
        if (!readOk) {
            addError(i18nc("@info %1 action", "Could not read current shortcut for %1.", spec.action));
            hadFailure = true;
            hasConfirmedFailure = true;
            if (previouslyTracked) {
                retainedPrevOwned.append(spec.action);
            }
            continue;
        }
        const int prevCode = prevPreset != TilingPresetOff ? parseSingleShortcutKey(tilingPresetKeyForAction(prevPreset, spec.action)) : 0;
        const bool ownedNow = !hasMultiChord && previouslyTracked && prevCode > 0 && current.size() == 1 && current.constFirst() == prevCode;

        if (preset == TilingPresetOff) {
            if (current.isEmpty() && !hasMultiChord) {
                continue;
            }
            if (ownedNow) {
                if (verifyWrite(spec.action, {}) != WriteOutcome::Verified) {
                    addError(i18nc("@info %1 action", "Could not clear shortcut for %1.", spec.action));
                    hadFailure = true;
                    retainedPrevOwned.append(spec.action);
                }
            } else {
                ++preservedCustom;
            }
            continue;
        }

        const QString targetLabel = tilingPresetKeyForAction(preset, spec.action);
        const int targetCode = parseSingleShortcutKey(targetLabel);
        if (targetCode <= 0) {
            continue;
        }
        if (!hasMultiChord && current.size() == 1 && current.constFirst() == targetCode) {
            if (ownedNow) {
                newOwned.append(spec.action);
                unchangedPrevOwned.append(spec.action);
            }
            continue;
        }
        if ((!current.isEmpty() || hasMultiChord) && !ownedNow) {
            // Non-intrusive contract: never overwrite a user-customized (including multi-chord) shortcut.
            ++preservedCustom;
            continue;
        }

        bool holdersOk = false;
        const QList<ShortcutHolder> holders = kgaGlobalShortcutsByKey(targetCode, &holdersOk);
        if (!holdersOk) {
            addError(i18nc("@info %1 action", "Could not check shortcut conflicts for %1.", spec.action));
            hadFailure = true;
            hasConfirmedFailure = true;
            if (ownedNow) {
                retainedPrevOwned.append(spec.action);
            }
            continue;
        }
        QStringList externalHolders;
        for (const ShortcutHolder &h : holders) {
            if (h.component == u"kwin"_s && h.action == spec.action) {
                continue;
            }
            externalHolders.append(h.component + u" / "_s + h.action);
        }
        if (!externalHolders.isEmpty()) {
            conflicts.append(i18nc("@item %1 shortcut key, %2 conflicting component and action", "%1 (%2)", targetLabel, externalHolders.join(u", "_s)));
            if (ownedNow) {
                // Switching presets: release the old preset binding so stale keys do not stay bound.
                const WriteOutcome relOut = verifyWrite(spec.action, {});
                if (relOut == WriteOutcome::Verified) {
                    mutated.append(MutatedAction{spec.action, current, true});
                } else {
                    addError(i18nc("@info %1 action", "Could not release previous preset shortcut for %1.", spec.action));
                    hadFailure = true;
                    if (relOut != WriteOutcome::Unconfirmed) {
                        hasConfirmedFailure = true;
                    }
                    if (relOut != WriteOutcome::Refused) {
                        mutated.append(MutatedAction{spec.action, current, true});
                    }
                    retainedPrevOwned.append(spec.action);
                }
            }
            continue;
        }

        const WriteOutcome bindOut = verifyWrite(spec.action, {targetCode});
        if (bindOut == WriteOutcome::Verified) {
            mutated.append(MutatedAction{spec.action, current, ownedNow});
            newOwned.append(spec.action);
        } else {
            addError(i18nc("@info %1 action", "Could not assign shortcut for %1.", spec.action));
            hadFailure = true;
            if (bindOut != WriteOutcome::Unconfirmed) {
                hasConfirmedFailure = true;
            }
            if (bindOut != WriteOutcome::Refused) {
                mutated.append(MutatedAction{spec.action, current, ownedNow});
            }
            if (bindOut == WriteOutcome::Unconfirmed) {
                newOwned.append(spec.action);
            }
            if (ownedNow) {
                retainedPrevOwned.append(spec.action);
            }
        }
    }

    if (preset == TilingPresetOff && !retainedPrevOwned.isEmpty()) {
        // Keep the previous preset and surviving owned actions so a later retry can clear them.
        shortcutsGroup.writeEntry(s_tilingPresetKey, s_tilingPresetNames.value(prevPreset, u"off"_s), KConfig::Notify);
        shortcutsGroup.writeEntry(s_tilingPresetOwnedKey, retainedPrevOwned, KConfig::Notify);
    } else if (preset != TilingPresetOff && prevPreset != preset && (!retainedPrevOwned.isEmpty() || hasConfirmedFailure)) {
        // Partially failed preset switch: roll back mutated actions so previous preset ownership stays consistent.
        QStringList restoredOwned = retainedPrevOwned;
        QStringList failedTargetRollbacks;
        for (const QString &act : unchangedPrevOwned) {
            if (!restoredOwned.contains(act)) {
                restoredOwned.append(act);
            }
        }
        for (int i = mutated.size() - 1; i >= 0; --i) {
            const MutatedAction &m = mutated.at(i);
            const WriteOutcome rbOut = verifyWrite(m.action, m.previous);
            if (rbOut == WriteOutcome::Verified || rbOut == WriteOutcome::Unconfirmed) {
                if (m.ownedBefore && !restoredOwned.contains(m.action)) {
                    restoredOwned.append(m.action);
                }
            }
            if (rbOut != WriteOutcome::Verified) {
                addError(i18nc("@info %1 action", "Could not roll back shortcut for %1.", m.action));
                if (!m.ownedBefore && m.previous.isEmpty() && !failedTargetRollbacks.contains(m.action)) {
                    failedTargetRollbacks.append(m.action);
                }
            }
        }
        if (prevPreset == TilingPresetOff) {
            if (failedTargetRollbacks.isEmpty()) {
                shortcutsGroup.writeEntry(s_tilingPresetKey, s_tilingPresetNames.value(TilingPresetOff, u"off"_s), KConfig::Notify);
                shortcutsGroup.deleteEntry(s_tilingPresetOwnedKey, KConfig::Notify);
            } else {
                // Keep newly bound actions that failed rollback recoverable by switching back to Off.
                shortcutsGroup.writeEntry(s_tilingPresetKey, s_tilingPresetNames.value(preset, u"off"_s), KConfig::Notify);
                shortcutsGroup.writeEntry(s_tilingPresetOwnedKey, failedTargetRollbacks, KConfig::Notify);
            }
        } else {
            shortcutsGroup.writeEntry(s_tilingPresetKey, s_tilingPresetNames.value(prevPreset, u"off"_s), KConfig::Notify);
            shortcutsGroup.writeEntry(s_tilingPresetOwnedKey, restoredOwned, KConfig::Notify);
        }
    } else {
        shortcutsGroup.writeEntry(s_tilingPresetKey, s_tilingPresetNames.value(preset, u"off"_s), KConfig::Notify);
        if (preset != TilingPresetOff) {
            if (prevPreset == preset) {
                for (const QString &act : retainedPrevOwned) {
                    if (!newOwned.contains(act)) {
                        newOwned.append(act);
                    }
                }
            }
            // Keep an explicit empty list for an active preset whose matching keys were all
            // pre-existing user bindings; a missing key is reserved for legacy state.
            shortcutsGroup.writeEntry(s_tilingPresetOwnedKey, newOwned, KConfig::Notify);
        } else {
            shortcutsGroup.deleteEntry(s_tilingPresetOwnedKey, KConfig::Notify);
        }
    }
    if (!fusion->sync()) {
        addError(i18nc("@info", "Could not save the tiling shortcut preset setting."));
        hadFailure = true;
    }

    QStringList noteParts;
    if (!conflicts.isEmpty()) {
        noteParts.append(i18nc("@info %1 list of shortcut conflicts", "Skipped due to conflicts: %1.", conflicts.join(u"; "_s)));
    }
    if (preservedCustom > 0) {
        noteParts.append(i18ncp("@info", "Kept 1 custom binding.", "Kept %1 custom bindings.", preservedCustom));
    }
    if (skippedUnregistered > 0 && preset != TilingPresetOff) {
        noteParts.append(
            i18ncp("@info", "Skipped 1 action not registered in this KWin.", "Skipped %1 actions not registered in this KWin.", skippedUnregistered));
    }
    m_tilingShortcutNote = noteParts.join(u' ');
    return !hadFailure;
}

void PlasmaFusionKcm::applyHotCorner(bool on)
{
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup overview(kwin, u"Effect-overview"_s);
    // Only the top-left corner changes; other screen edges set for Overview (Screen Edges page)
    // are kept. With no edge left the value is 9 (none), as tools/device/fusion-config.sh writes.
    QList<int> borders = overview.readEntry("BorderActivate", QList<int>{s_hotCornerOn});
    borders.removeAll(s_hotCornerOn);
    borders.removeAll(s_hotCornerOff);
    if (on) {
        borders.prepend(s_hotCornerOn);
    }
    if (borders.isEmpty()) {
        borders.append(s_hotCornerOff);
    }
    overview.writeEntry("BorderActivate", borders, KConfig::Notify);
    kwin->sync();
}

void PlasmaFusionKcm::reconfigureKWin(bool overviewEffect)
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    bus.asyncCall(QDBusMessage::createMethodCall(u"org.kde.KWin"_s, u"/KWin"_s, u"org.kde.KWin"_s, u"reconfigure"_s));
    if (overviewEffect) {
        QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.KWin"_s, u"/Effects"_s, u"org.kde.kwin.Effects"_s, u"reconfigureEffect"_s);
        message << u"overview"_s;
        bus.asyncCall(message);
    }
}

// plasmafusionrc [Effects] Glass and KWin's blur (EFFECTS.md 2, 3.3). The panels and widgets
// follow in applyPanels.
void PlasmaFusionKcm::applyGlassConfig(int glass)
{
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, u"Effects"_s).writeEntry("Glass", s_glassNames.value(glass), KConfig::Notify);
    KConfigGroup power(fusion, u"Power"_s);
    if (m_powerCritical) {
        // The power service keeps the glass solid and blur off until the battery recovers; then it
        // gives the widgets and blur the level chosen here ([Power] PageGlass) instead of the ones
        // it remembered.
        power.writeEntry("PageGlass", s_glassNames.value(glass), KConfig::Notify);
        fusion->sync();
        return;
    }
    power.deleteEntry("PageGlass", KConfig::Notify);
    fusion->sync();

    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup plugins(kwin, u"Plugins"_s);
    if (glass == GlassSolid) {
        plugins.writeEntry("blurEnabled", false, KConfig::Notify);
    } else {
        plugins.deleteEntry("blurEnabled", KConfig::Notify);
    }
    kwin->sync();
    // The key alone takes effect at KWin's next start; the running KWin loads or unloads now.
    QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.KWin"_s,
                                                          u"/Effects"_s,
                                                          u"org.kde.kwin.Effects"_s,
                                                          glass == GlassSolid ? u"unloadEffect"_s : u"loadEffect"_s);
    message << u"blur"_s;
    QDBusConnection::sessionBus().asyncCall(message);
}

// Reduce motion is Plasma's own "Instant" animation speed (EFFECTS.md 7): factor 0, with the
// previous factor kept to put back (absent = 1.0, so the key is removed again).
// plasmafusionrc [Icons] AppIcons: the apps' own familiar icons on Fusion tiles (the default) or
// the designed tiles only (docs/parts/app-icons.md; the app-icons service reads the same key and
// treats anything but "designs" as familiar).
void PlasmaFusionKcm::applyIconsMode(int mode)
{
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, u"Icons"_s).writeEntry("AppIcons", mode == IconsDesigned ? u"designs"_s : u"familiar"_s, KConfig::Notify);
    fusion->sync();
}

// The lock screen reads these nested-group notification keys on the next lock.
void PlasmaFusionKcm::writeLockEntry(const QString &key, bool value)
{
    KSharedConfig::Ptr lock = KSharedConfig::openConfig(u"kscreenlockerrc"_s, KConfig::NoGlobals);
    lock->reparseConfiguration();
    KConfigGroup(lock, u"Greeter"_s).group(u"LnF"_s).group(u"General"_s).writeEntry(key, value, KConfig::Notify);
    lock->sync();
}

// System Settings > Screen Locking (kcm_screenlocker) holds the clock and media card keys.
void PlasmaFusionKcm::openScreenLockerSettings()
{
    const QString kcmshell = QStandardPaths::findExecutable(u"kcmshell6"_s);
    if (kcmshell.isEmpty()) {
        qCDebug(KCM_PLASMAFUSION) << "kcmshell6 not found; the Screen Locking page is not opened";
        return;
    }
    QProcess::startDetached(kcmshell, {u"screenlocker"_s});
}

void PlasmaFusionKcm::applyReduceMotion(bool on)
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();
    KConfigGroup kde(globals, u"KDE"_s);
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup motion(fusion, u"Motion"_s);
    if (on) {
        const double factor = kde.readEntry("AnimationDurationFactor", 1.0);
        if (kde.hasKey("AnimationDurationFactor") && !qFuzzyIsNull(factor)) {
            motion.writeEntry("PreviousAnimationDurationFactor", factor);
        } else {
            motion.deleteEntry("PreviousAnimationDurationFactor");
        }
        fusion->sync();
        kde.writeEntry("AnimationDurationFactor", 0.0, KConfig::Notify);
    } else {
        const double previous = motion.readEntry("PreviousAnimationDurationFactor", 0.0);
        if (motion.hasKey("PreviousAnimationDurationFactor") && previous > 0) {
            kde.writeEntry("AnimationDurationFactor", previous, KConfig::Notify);
        } else {
            kde.deleteEntry("AnimationDurationFactor", KConfig::Notify);
        }
        motion.deleteEntry("PreviousAnimationDurationFactor");
        fusion->sync();
    }
    globals->sync();
}

// Dragging files between folders (BACKLOG S7): the General Behavior page's key; Ask is the
// default, so it is removed.
void PlasmaFusionKcm::applyDndBehavior(int behavior)
{
    KSharedConfig::Ptr globals = KSharedConfig::openConfig(u"kdeglobals"_s);
    globals->reparseConfiguration();
    KConfigGroup kde(globals, u"KDE"_s);
    if (behavior == DndMove) {
        kde.writeEntry("DndBehavior", u"MoveIfSameDevice"_s, KConfig::Notify);
    } else {
        kde.revertToDefault("DndBehavior", KConfig::Notify);
    }
    globals->sync();
}

void PlasmaFusionKcm::applyLighterOnCritical(bool on)
{
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup(fusion, u"Power"_s).writeEntry("LighterOnCritical", on, KConfig::Notify);
    fusion->sync();
}

// Baloo's own key, then its file indexer reads its configuration again: what System Settings >
// File Search does (Baloo::IndexerConfig::refresh). Baloo pauses content indexing on battery by
// itself, so this mostly saves power while charging; file names stay searchable either way.
void PlasmaFusionKcm::applyFileContentIndexing(bool on)
{
    KSharedConfig::Ptr baloo = KSharedConfig::openConfig(u"baloofilerc"_s, KConfig::NoGlobals);
    baloo->reparseConfiguration();
    KConfigGroup(baloo, u"General"_s).writeEntry("only basic indexing", !on);
    baloo->sync();
    QDBusConnection::sessionBus().asyncCall(
        QDBusMessage::createMethodCall(u"org.kde.baloo"_s, u"/"_s, u"org.kde.baloo.main"_s, u"updateConfig"_s));
}

// TABLET.md 3.2 and 4.15: kwinrc with a notification (KWin's KConfigWatcher reparses it), then the
// tablet script's shortcut, which reads its keys again and applies them.
bool PlasmaFusionKcm::applyGestures(const State &before, const State &after)
{
    const struct {
        int State::*field;
        const char *key;
    } gestures[] = {
        {&State::gestureSwipeUp, "GestureSwipeUp3"},
        {&State::gestureSwipeDown, "GestureSwipeDown3"},
        {&State::gestureSwipeLeft, "GestureSwipeLeft3"},
        {&State::gestureSwipeRight, "GestureSwipeRight3"},
        {&State::gesturePinchIn, "GesturePinchIn4"},
        {&State::gesturePinchOut, "GesturePinchOut4"},
    };
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup group(kwin, s_snapScriptGroup);
    bool changed = false;
    for (const auto &gesture : gestures) {
        if (after.*gesture.field != before.*gesture.field) {
            group.writeEntry(gesture.key, s_gestureActionNames.value(after.*gesture.field), KConfig::Notify);
            changed = true;
        }
    }
    if (changed) {
        kwin->sync();
    }
    return changed;
}

// KWin's desktops in one row, or the rows they had before: its VirtualDesktopManager rows over
// D-Bus, which lays them out now and saves (a value above the desktop count is refused there, as
// is one equal to the rows there are), and kwinrc [Desktops] Rows, which it reads when it starts
// (KWin 6.7.5 dbusinterface.cpp setRows, virtualdesktops.cpp load and save).
void PlasmaFusionKcm::applyDesktopRows(bool oneRow)
{
    KSharedConfig::Ptr fusion = KSharedConfig::openConfig(s_fusionConfig, KConfig::NoGlobals);
    fusion->reparseConfiguration();
    KConfigGroup kept(fusion, u"Gestures"_s);
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    KConfigGroup desktops(kwin, u"Desktops"_s);
    const int rowsNow = desktops.readEntry("Rows", 2);
    int rows = 1;
    if (oneRow) {
        if (rowsNow != 1) {
            kept.writeEntry("PreviousRows", rowsNow, KConfig::Notify);
        }
    } else {
        rows = std::max(2, kept.readEntry("PreviousRows", 2));
        kept.deleteEntry("PreviousRows", KConfig::Notify);
    }
    fusion->sync();
    desktops.writeEntry("Rows", rows, KConfig::Notify);
    kwin->sync();

    QDBusMessage message = QDBusMessage::createMethodCall(u"org.kde.KWin"_s, u"/VirtualDesktopManager"_s, u"org.freedesktop.DBus.Properties"_s, u"Set"_s);
    message << u"org.kde.KWin.VirtualDesktopManager"_s << u"rows"_s << QVariant::fromValue(QDBusVariant(QVariant::fromValue(uint(rows))));
    QDBusConnection::sessionBus().asyncCall(message, s_dbusTimeout);
    updateEnvironment();
}

void PlasmaFusionKcm::applyTabletConfig(const State &before, const State &after)
{
    const bool mode = after.tabletMode != before.tabletMode;
    const bool script = after.tabletApps != before.tabletApps || after.tabletDock != before.tabletDock || after.edgeLeft != before.edgeLeft
        || after.edgeRight != before.edgeRight;
    if (!mode && !script) {
        return;
    }
    KSharedConfig::Ptr kwin = KSharedConfig::openConfig(u"kwinrc"_s);
    kwin->reparseConfiguration();
    if (mode) {
        KConfigGroup input(kwin, u"Input"_s);
        if (after.tabletMode == TabletAuto) {
            input.deleteEntry("TabletMode", KConfig::Notify);
        } else {
            input.writeEntry("TabletMode", after.tabletMode == TabletOn ? u"on"_s : u"off"_s, KConfig::Notify);
        }
    }
    KConfigGroup tablet(kwin, s_tabletScriptGroup);
    if (after.tabletApps != before.tabletApps) {
        tablet.writeEntry("WindowMode", after.tabletApps == AppsWindowed ? u"windowed"_s : u"fullscreen"_s, KConfig::Notify);
    }
    if (after.tabletDock != before.tabletDock) {
        tablet.writeEntry("DockHiding", after.tabletDock == DockAlwaysShow ? u"none"_s : u"dodgewindows"_s, KConfig::Notify);
    }
    if (after.edgeLeft != before.edgeLeft) {
        tablet.writeEntry("EdgeLeft", after.edgeLeft, KConfig::Notify);
    }
    if (after.edgeRight != before.edgeRight) {
        tablet.writeEntry("EdgeRight", after.edgeRight, KConfig::Notify);
    }
    kwin->sync();
    if (script) {
        // Registered by the plasmafusion-tablet KWin script; nothing happens without it.
        QDBusMessage message =
            QDBusMessage::createMethodCall(u"org.kde.kglobalaccel"_s, u"/component/kwin"_s, u"org.kde.kglobalaccel.Component"_s, u"invokeShortcut"_s);
        message << s_tabletShortcut;
        QDBusConnection::sessionBus().asyncCall(message);
    }
}

#include "kcm.moc"
