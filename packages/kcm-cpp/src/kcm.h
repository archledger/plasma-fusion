/*
    Plasma Fusion settings module: the Appearance page of the Plasma Fusion design, and the
    Plasma Fusion switches that have no page of their own in System Settings.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#pragma once

#include <KConfigWatcher>
#include <KQuickManagedConfigModule>

#include <QColor>
#include <QDeadlineTimer>
#include <QJsonArray>
#include <QJsonObject>
#include <QPointer>
#include <QSet>
#include <QSize>
#include <QString>
#include <QTimer>
#include <QUrl>
#include <QVariantList>

#include <optional>

class QDBusPendingCallWatcher;
class QDBusServiceWatcher;
class QProcess;

/*
    Everything on the page is read from the session when the module loads and written only when
    Apply is pressed (the two actions at the end of the page run at once, after a confirmation):

      Style           Light / Dark apply the Global Theme org.plasmafusion.light/dark.desktop
                      (plasma-apply-lookandfeel); Follow sunset sets kdeglobals [KDE]
                      DefaultLightLookAndFeel, DefaultDarkLookAndFeel, AutomaticLookAndFeel=true,
                      as tools/device/fusion-config.sh --auto does, and Plasma's own
                      lookandfeelautoswitcher module switches between them.
      Accent color    kdeglobals [General] AccentColor, LastUsedCustomAccentColor,
                      accentColorFromWallpaper (the keys the Colors page writes), then the colour
                      scheme is applied again with the accent (plasma-apply-colorscheme).
      Window buttons  ~/.config/plasmafusionrc [Decoration] ButtonStyle for the Plasma Fusion
                      decoration (org.plasmafusion.decoration); without it the Aurorae themes
                      PlasmaFusion{Dark,Light}[-Left]; kwinrc [org.kde.kdecoration2].
      Snap layouts    plasmafusionrc [Decoration] SnapLayoutsOnHover (false: hold, true: hover).
      Keep above      plasmafusionrc [Decoration] KeepAboveBorder (default true): draws a colored
                      focus highlight border around non-maximized Always-on-Top windows.
      Shadow-only CSD plasmafusionrc [Decoration] ShadowCsd (default false): opt-in Plasma 6.8
                      kwinrulesrc decorationpolicy=shadow rules for Chromium browsers and Steam.
      Active border   plasmafusionrc [Decoration] ActiveWindowBorder (default false): draws a subtle
                      2 px accent highlight border around the active non-maximized window.
      Tiling          kwinrc [Script-plasmafusion-placement] StackGap (0..48 px, default 8),
                      MasterFraction (0.25..0.75, default 0.50; exposed as 25..75 %),
                      SmartGaps (bool, default false), LayoutSwitchOsd (bool, default true),
                      DefaultWorkspaceLayout ("floating", "master-stack", "dwindle", or
                      "columns"), and AutoFloatApps (comma-separated app IDs or window classes
                      kept floating on tiled desktops), followed by KWin reconfigure.
      Dock            the org.plasmafusion.dock widgets' [General] magnify, magnifiedSize,
                      dockSize and groupWindows keys, and for the size the dock panels' height;
                      the dock panels' edge, Dock position (desktop scripting).
      Launcher        the org.plasmafusion.launcher widgets' [General] showRecommended (recent
                      files on the home view), showRecentApps and showPlaces (the Recent and
                      Places chips), by desktop scripting.
      Global menu     org.kde.plasma.appmenu right after org.plasmafusion.appname in the top bar.
      System meters   org.plasmafusion.meters right before org.plasmafusion.quicksettings in every
                      top bar (the widget is in no layout; off: every meters widget of a panel goes).
      Hot corner      kwinrc [Effect-overview] BorderActivate 7 (top-left corner) or 9 (none).
      Glass           plasmafusionrc [Effects] Glass=Full|Reduced|Solid; Solid: kwinrc [Plugins]
                      blurEnabled=false and the blur effect unloaded; Reduced: both Fusion panels
                      opaque; the dock, quick-settings, launcher and system-card widgets' glass key.
      High contrast   the Plasma Fusion High Contrast colour scheme (selects Solid glass).
      Reduce motion   kdeglobals [KDE] AnimationDurationFactor=0; the previous value is kept in
                      plasmafusionrc [Motion] PreviousAnimationDurationFactor and put back.
      Top bar         panel opacity adaptive (solid next to windows) or translucent, kept in
                      plasmafusionrc [TopBar] SolidNextToWindows for opaque (Reduced) bars;
                      [TopBar] EveryScreen with a top bar on every screen (ensure-topbars.js);
                      the live-chips widgets' [General] alwaysShowIsland (Live Activity pill);
                      the quick-settings widgets' [General] popupWidth (356–560 px in desktop
                      posture, with sharedRevision bumped across every top bar).
      Dock            plasmafusionrc [Dock] EveryScreen: a dock on every screen (ensure-topbars.js
                      adds them; off: the docks on the other screens go, s_removeExtraDocksScript).
      Desktop icons   Folder View [General] filterMode=1 with the pattern "/", which matches no
                      file name (positions are kept), and iconSize.
      File drag       kdeglobals [KDE] DndBehavior (AlwaysAsk / MoveIfSameDevice).
      Icons           plasmafusionrc [Icons] AppIcons: the apps' own familiar icons on Fusion
                      tiles (familiar, the default) or the designed tiles only (designs; the
                      app-icons service then removes the icons it drew).
      Lock & Login    kscreenlockerrc [Greeter][LnF][General] showNotifications and
                      showNotificationSummaries (the two lock shell keys no Plasma page shows;
                      the clock and media card keys stay on Screen Locking > Appearance).
      Battery         plasmafusionrc [Power] LighterOnCritical; file contents in search:
                      baloofilerc [General] "only basic indexing" (the key System Settings >
                      File Search writes), then Baloo's updateConfig over D-Bus.
      Tablet          kwinrc [Input] TabletMode, [Script-plasmafusion-tablet] WindowMode,
                      DockHiding, EdgeLeft, EdgeRight (then the "Plasma Fusion: Tablet Window
                      Mode" shortcut), the quick-settings widgets' keyboardPolicy and the docks'
                      homeIndicator.
      Actions         "Restore my previous desktop" applies org.plasmafusion.previous.desktop;
                      "Reset Fusion layout" rebuilds the panels and desktop from the Global Theme's
                      layout and gives the new widgets the global shortcuts the old ones had.
      Gestures        kwinrc [Script-plasmafusion-snap] GestureSwipeUp3, GestureSwipeDown3,
                      GestureSwipeLeft3, GestureSwipeRight3, GesturePinchIn4, GesturePinchOut4
                      (what the snap script does on each touchpad gesture), then a KWin
                      reconfigure; desktops in one row: KWin's rows (D-Bus, and kwinrc [Desktops]
                      Rows), the previous number kept in plasmafusionrc [Gestures] PreviousRows.
      Settings file   "Export my settings…" writes the applied settings above and the panels (the
                      Global Theme's export-layout.js) to one JSON file; "Import settings…" applies
                      a file's settings as Apply does and puts its panels in place of the ones there
                      are (import-layout.js), then gives the widgets their shortcuts as the layout
                      reset does (settingsfile.cpp).
*/
class PlasmaFusionKcm : public KQuickManagedConfigModule
{
    Q_OBJECT

    Q_PROPERTY(int style READ style WRITE setStyle NOTIFY styleChanged)
    Q_PROPERTY(int accentMode READ accentMode NOTIFY accentChanged)
    Q_PROPERTY(QColor accentColor READ accentColor NOTIFY accentChanged)
    Q_PROPERTY(QColor wallpaperColor READ wallpaperColor NOTIFY wallpaperColorChanged)
    Q_PROPERTY(int buttonStyle READ buttonStyle WRITE setButtonStyle NOTIFY buttonStyleChanged)
    Q_PROPERTY(bool magnify READ magnify WRITE setMagnify NOTIFY magnifyChanged)
    Q_PROPERTY(bool globalMenu READ globalMenu WRITE setGlobalMenu NOTIFY globalMenuChanged)
    Q_PROPERTY(bool hotCorner READ hotCorner WRITE setHotCorner NOTIFY hotCornerChanged)
    Q_PROPERTY(bool shellLoading READ shellLoading NOTIFY shellStateChanged)
    // The Plasma shell answered the last layout query (false: not running or not answering).
    Q_PROPERTY(bool shellRunning READ shellRunning NOTIFY shellStateChanged)
    Q_PROPERTY(bool dockAvailable READ dockAvailable NOTIFY shellStateChanged)
    Q_PROPERTY(bool topBarAvailable READ topBarAvailable NOTIFY shellStateChanged)
    // A Fusion top bar the auto-hide applies to: the app name, the clock pill or quick settings.
    Q_PROPERTY(bool topBarHidingAvailable READ topBarHidingAvailable NOTIFY shellStateChanged)
    Q_PROPERTY(bool liveChipsAvailable READ liveChipsAvailable NOTIFY shellStateChanged)
    Q_PROPERTY(bool quickSettingsAvailable READ quickSettingsAvailable NOTIFY shellStateChanged)
    // A Plasma Fusion launcher widget is in a panel (it is hidden next to the Fusion dock).
    Q_PROPERTY(bool launcherAvailable READ launcherAvailable NOTIFY shellStateChanged)
    // The system meters widget is installed (the shell's knownWidgetTypes).
    Q_PROPERTY(bool metersAvailable READ metersAvailable NOTIFY shellStateChanged)
    // The desktop is a Folder View (the only desktop type that shows icons).
    Q_PROPERTY(bool folderAvailable READ folderAvailable NOTIFY shellStateChanged)
    Q_PROPERTY(bool decorationInstalled READ decorationInstalled NOTIFY decorationInstalledChanged)
    // The Plasma Fusion decoration is (or will be, after Apply) KWin's window decoration.
    Q_PROPERTY(bool fusionDecoration READ fusionDecoration NOTIFY buttonStyleChanged)
    Q_PROPERTY(QString errorText READ errorText NOTIFY errorTextChanged)
    Q_PROPERTY(QString infoText READ infoText NOTIFY infoTextChanged)

    // The switches below all notify through stateChanged.
    Q_PROPERTY(int snapTrigger READ snapTrigger WRITE setSnapTrigger NOTIFY stateChanged)
    Q_PROPERTY(bool keepAboveBorder READ keepAboveBorder WRITE setKeepAboveBorder NOTIFY stateChanged)
    Q_PROPERTY(bool shadowCsd READ shadowCsd WRITE setShadowCsd NOTIFY stateChanged)
    Q_PROPERTY(bool activeWindowBorder READ activeWindowBorder WRITE setActiveWindowBorder NOTIFY stateChanged)
    Q_PROPERTY(int tilingGap READ tilingGap WRITE setTilingGap NOTIFY stateChanged)
    Q_PROPERTY(int tilingMasterFraction READ tilingMasterFraction WRITE setTilingMasterFraction NOTIFY stateChanged)
    Q_PROPERTY(bool tilingSmartGaps READ tilingSmartGaps WRITE setTilingSmartGaps NOTIFY stateChanged)
    Q_PROPERTY(bool tilingLayoutOsd READ tilingLayoutOsd WRITE setTilingLayoutOsd NOTIFY stateChanged)
    Q_PROPERTY(QString tilingDefaultLayout READ tilingDefaultLayout WRITE setTilingDefaultLayout NOTIFY stateChanged)
    Q_PROPERTY(QString tilingAutoFloatApps READ tilingAutoFloatApps WRITE setTilingAutoFloatApps NOTIFY stateChanged)
    Q_PROPERTY(int tilingShortcutPreset READ tilingShortcutPreset WRITE setTilingShortcutPreset NOTIFY stateChanged)
    Q_PROPERTY(QString tilingShortcutNote READ tilingShortcutNote NOTIFY stateChanged)
    Q_PROPERTY(int glass READ glass WRITE setGlass NOTIFY stateChanged)
    Q_PROPERTY(int iconsMode READ iconsMode WRITE setIconsMode NOTIFY stateChanged)
    Q_PROPERTY(bool lockNotifications READ lockNotifications WRITE setLockNotifications NOTIFY stateChanged)
    Q_PROPERTY(bool lockNotificationSummaries READ lockNotificationSummaries WRITE setLockNotificationSummaries NOTIFY stateChanged)
    Q_PROPERTY(bool highContrast READ highContrast WRITE setHighContrast NOTIFY stateChanged)
    Q_PROPERTY(bool reduceMotion READ reduceMotion WRITE setReduceMotion NOTIFY stateChanged)
    Q_PROPERTY(int magnifiedSize READ magnifiedSize WRITE setMagnifiedSize NOTIFY stateChanged)
    Q_PROPERTY(int dockSize READ dockSize WRITE setDockSize NOTIFY stateChanged)
    Q_PROPERTY(int dockPosition READ dockPosition WRITE setDockPosition NOTIFY stateChanged)
    Q_PROPERTY(bool groupWindows READ groupWindows WRITE setGroupWindows NOTIFY stateChanged)
    Q_PROPERTY(bool solidTopBar READ solidTopBar WRITE setSolidTopBar NOTIFY stateChanged)
    Q_PROPERTY(bool topBarAutoHide READ topBarAutoHide WRITE setTopBarAutoHide NOTIFY stateChanged)
    Q_PROPERTY(bool alwaysShowIsland READ alwaysShowIsland WRITE setAlwaysShowIsland NOTIFY stateChanged)
    Q_PROPERTY(bool systemMeters READ systemMeters WRITE setSystemMeters NOTIFY stateChanged)
    Q_PROPERTY(bool everyScreen READ everyScreen WRITE setEveryScreen NOTIFY stateChanged)
    Q_PROPERTY(bool everyDock READ everyDock WRITE setEveryDock NOTIFY stateChanged)
    Q_PROPERTY(bool desktopIcons READ desktopIcons WRITE setDesktopIcons NOTIFY stateChanged)
    Q_PROPERTY(int iconSize READ iconSize WRITE setIconSize NOTIFY stateChanged)
    Q_PROPERTY(int dndBehavior READ dndBehavior WRITE setDndBehavior NOTIFY stateChanged)
    Q_PROPERTY(bool lighterOnCritical READ lighterOnCritical WRITE setLighterOnCritical NOTIFY stateChanged)
    Q_PROPERTY(bool fileContentIndexing READ fileContentIndexing WRITE setFileContentIndexing NOTIFY stateChanged)
    Q_PROPERTY(int tabletMode READ tabletMode WRITE setTabletMode NOTIFY stateChanged)
    Q_PROPERTY(int tabletApps READ tabletApps WRITE setTabletApps NOTIFY stateChanged)
    Q_PROPERTY(int tabletDock READ tabletDock WRITE setTabletDock NOTIFY stateChanged)
    Q_PROPERTY(int keyboardPolicy READ keyboardPolicy WRITE setKeyboardPolicy NOTIFY stateChanged)
    Q_PROPERTY(int quickSettingsWidth READ quickSettingsWidth WRITE setQuickSettingsWidth NOTIFY quickSettingsWidthChanged)
    Q_PROPERTY(bool edgeLeft READ edgeLeft WRITE setEdgeLeft NOTIFY stateChanged)
    Q_PROPERTY(bool edgeRight READ edgeRight WRITE setEdgeRight NOTIFY stateChanged)
    Q_PROPERTY(bool homeIndicator READ homeIndicator WRITE setHomeIndicator NOTIFY stateChanged)
    Q_PROPERTY(bool launcherRecentFiles READ launcherRecentFiles WRITE setLauncherRecentFiles NOTIFY stateChanged)
    Q_PROPERTY(bool launcherRecentApps READ launcherRecentApps WRITE setLauncherRecentApps NOTIFY stateChanged)
    Q_PROPERTY(bool launcherPlaces READ launcherPlaces WRITE setLauncherPlaces NOTIFY stateChanged)
    // What each touchpad gesture does (GestureAction), and KWin's desktops kept in one row.
    Q_PROPERTY(int gestureSwipeUp READ gestureSwipeUp WRITE setGestureSwipeUp NOTIFY stateChanged)
    Q_PROPERTY(int gestureSwipeDown READ gestureSwipeDown WRITE setGestureSwipeDown NOTIFY stateChanged)
    Q_PROPERTY(int gestureSwipeLeft READ gestureSwipeLeft WRITE setGestureSwipeLeft NOTIFY stateChanged)
    Q_PROPERTY(int gestureSwipeRight READ gestureSwipeRight WRITE setGestureSwipeRight NOTIFY stateChanged)
    Q_PROPERTY(int gesturePinchIn READ gesturePinchIn WRITE setGesturePinchIn NOTIFY stateChanged)
    Q_PROPERTY(int gesturePinchOut READ gesturePinchOut WRITE setGesturePinchOut NOTIFY stateChanged)
    Q_PROPERTY(bool desktopsInOneRow READ desktopsInOneRow WRITE setDesktopsInOneRow NOTIFY stateChanged)
    // KWin also uses three fingers left and right (more than one column of desktops) / up and down
    // (more than one row), as the desktops are with the page's choice: both happen then.
    Q_PROPERTY(bool gestureSidewaysShared READ gestureSidewaysShared NOTIFY stateChanged)
    Q_PROPERTY(bool gestureUpDownShared READ gestureUpDownShared NOTIFY stateChanged)
    // A section the launcher widgets do not agree on (some show it, some do not; the switch shows
    // it off). Setting its switch then is a change even when it ends where it was, and Apply
    // writes it to every launcher.
    Q_PROPERTY(bool launcherRecentFilesMixed READ launcherRecentFilesMixed NOTIFY shellStateChanged)
    Q_PROPERTY(bool launcherRecentAppsMixed READ launcherRecentAppsMixed NOTIFY shellStateChanged)
    Q_PROPERTY(bool launcherPlacesMixed READ launcherPlacesMixed NOTIFY shellStateChanged)

    // What the session offers (read-only).
    Q_PROPERTY(bool highContrastAvailable READ highContrastAvailable NOTIFY environmentChanged)
    Q_PROPERTY(bool previousDesktopAvailable READ previousDesktopAvailable NOTIFY environmentChanged)
    Q_PROPERTY(bool topBarScriptAvailable READ topBarScriptAvailable NOTIFY environmentChanged)
    // The Global Theme's export-layout.js and import-layout.js are installed (the settings file).
    Q_PROPERTY(bool settingsFileAvailable READ settingsFileAvailable NOTIFY environmentChanged)
    // KWin's TabletModeManager: a hinge or tablet switch exists / the effective mode now.
    Q_PROPERTY(bool tabletModeAvailable READ tabletModeAvailable NOTIFY environmentChanged)
    Q_PROPERTY(bool tabletModeActive READ tabletModeActive NOTIFY environmentChanged)
    // The power service holds the glass solid and magnification off (10 % battery or less).
    Q_PROPERTY(bool powerCritical READ powerCritical NOTIFY environmentChanged)
    // KWin loads the snap script, which does the touchpad gestures (kwinrc [Plugins]).
    Q_PROPERTY(bool snapScriptOn READ snapScriptOn NOTIFY environmentChanged)
    // Dynamic tiling is available (full-profile marker present or KWin advertises Tile Workspace).
    Q_PROPERTY(bool dynamicTilingAvailable READ dynamicTilingAvailable NOTIFY environmentChanged)
    // Plasma 6.8+ (KWin >= 6.7.90), Fusion decoration active, and its plugin advertises "shadow".
    Q_PROPERTY(bool shadowCsdAvailable READ shadowCsdAvailable NOTIFY environmentChanged)
    // A Global Theme of Plasma Fusion is in use (the layout reset needs one).
    Q_PROPERTY(bool fusionLookAndFeel READ fusionLookAndFeel NOTIFY styleChanged)
    // An action (restore, layout reset) is running.
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)

    // Export for sharing (settingsfile.cpp): the sections of the copy previewSharingExport read,
    // in the order and with the names of plasma-fusion export --dry-run, one map each: section,
    // label, summary (counts only), included, optional (the two choices below), readable, and the
    // numbers ("count", or "panels", "widgets" and "referencesRemoved" for the layout; none for a
    // section that could not be read). Empty while no preview is held.
    Q_PROPERTY(QVariantList sharingSections READ sharingSections NOTIFY sharingChanged)
    // Keep the clipboard snippets / the Workspace Sets and what opens them in the copy (both
    // unchecked at each preview).
    Q_PROPERTY(bool sharingIncludeSnippets READ sharingIncludeSnippets WRITE setSharingIncludeSnippets NOTIFY sharingChanged)
    Q_PROPERTY(bool sharingIncludeWorkspaceSets READ sharingIncludeWorkspaceSets WRITE setSharingIncludeWorkspaceSets NOTIFY sharingChanged)
    // Why the copy cannot be made with these choices ("" when it can): it names a section, a
    // widget type and key these rules know, or another widget's place on the panels; never a
    // value.
    Q_PROPERTY(QString sharingProblem READ sharingProblem NOTIFY sharingChanged)

public:
    // Values of the properties above (QML compares plain integers).
    enum Style { OtherStyle = -1, LightStyle = 0, DarkStyle = 1, FollowSunset = 2 };
    Q_ENUM(Style)
    enum AccentMode { SchemeAccent = 0, CustomAccent = 1, WallpaperAccent = 2 };
    Q_ENUM(AccentMode)
    enum ButtonStyle { RightGlyphs = 0, LeftCircles = 1, ShowOnHover = 2 };
    Q_ENUM(ButtonStyle)
    enum SnapTrigger { SnapHold = 0, SnapHover = 1 };
    Q_ENUM(SnapTrigger)
    enum TilingShortcutPreset {
        TilingPresetOff = 0,
        TilingPresetVim = 1,
        TilingPresetArrows = 2
    };
    Q_ENUM(TilingShortcutPreset)
    enum Glass { GlassFull = 0, GlassReduced = 1, GlassSolid = 2 };
    Q_ENUM(Glass)
    enum DndBehavior { DndAsk = 0, DndMove = 1 };
    Q_ENUM(DndBehavior)
    enum TabletMode { TabletAuto = 0, TabletOn = 1, TabletOff = 2 };
    Q_ENUM(TabletMode)
    enum TabletApps { AppsFullScreen = 0, AppsWindowed = 1 };
    Q_ENUM(TabletApps)
    enum TabletDock { DockHideOverApps = 0, DockAlwaysShow = 1 };
    Q_ENUM(TabletDock)
    enum KeyboardPolicy { KeyboardTablet = 0, KeyboardTouch = 1, KeyboardNever = 2 };
    Q_ENUM(KeyboardPolicy)
    // The dock's dockSize key (its contents/code/metrics.js, board DockSize.dc.html).
    enum DockSize {
        DockSmall = 0,
        DockMedium = 1,
        DockLarge = 2
    };
    Q_ENUM(DockSize)
    // The dock panels' edge (board DockPosition.dc.html).
    enum DockPosition {
        DockBottom = 0,
        DockLeft = 1,
        DockRight = 2
    };
    Q_ENUM(DockPosition)
    enum IconsMode {
        IconsDesigned = 0,
        IconsFamiliar = 1
    };
    Q_ENUM(IconsMode)
    // In the snap script's order (Gestures.js ACTIONS).
    enum GestureAction {
        GestureNone = 0,
        GestureOverview,
        GestureShowDesktop,
        GestureGrid,
        GestureAllWindows,
        GestureLauncher,
        GestureQuickSettings,
        GestureNotifications,
        GestureSnapLayouts
    };
    Q_ENUM(GestureAction)

    explicit PlasmaFusionKcm(QObject *parent, const KPluginMetaData &metaData);
    ~PlasmaFusionKcm() override;

    int style() const;
    void setStyle(int style);
    int accentMode() const;
    QColor accentColor() const;
    QColor wallpaperColor() const;
    int buttonStyle() const;
    void setButtonStyle(int style);
    bool magnify() const;
    void setMagnify(bool magnify);
    bool globalMenu() const;
    void setGlobalMenu(bool globalMenu);
    bool hotCorner() const;
    void setHotCorner(bool hotCorner);
    bool shellLoading() const;
    bool shellRunning() const;
    bool dockAvailable() const;
    bool topBarAvailable() const;
    bool topBarHidingAvailable() const;
    bool liveChipsAvailable() const;
    bool metersAvailable() const;
    bool quickSettingsAvailable() const;
    bool launcherAvailable() const;
    bool folderAvailable() const;
    bool decorationInstalled() const;
    bool fusionDecoration() const;
    QString errorText() const;
    QString infoText() const;

    int snapTrigger() const;
    void setSnapTrigger(int value);
    bool keepAboveBorder() const;
    void setKeepAboveBorder(bool value);
    bool shadowCsd() const;
    void setShadowCsd(bool value);
    bool activeWindowBorder() const;
    void setActiveWindowBorder(bool value);
    int tilingGap() const;
    void setTilingGap(int value);
    int tilingMasterFraction() const;
    void setTilingMasterFraction(int value);
    bool tilingSmartGaps() const;
    void setTilingSmartGaps(bool value);
    bool tilingLayoutOsd() const;
    void setTilingLayoutOsd(bool value);
    QString tilingDefaultLayout() const;
    void setTilingDefaultLayout(const QString &value);
    QString tilingAutoFloatApps() const;
    void setTilingAutoFloatApps(const QString &value);
    int tilingShortcutPreset() const;
    void setTilingShortcutPreset(int value);
    QString tilingShortcutNote() const;
    int glass() const;
    void setGlass(int value);
    int iconsMode() const;
    void setIconsMode(int value);
    bool lockNotifications() const;
    void setLockNotifications(bool value);
    bool lockNotificationSummaries() const;
    void setLockNotificationSummaries(bool value);
    bool highContrast() const;
    void setHighContrast(bool value);
    bool reduceMotion() const;
    void setReduceMotion(bool value);
    int magnifiedSize() const;
    void setMagnifiedSize(int value);
    int dockSize() const;
    void setDockSize(int value);
    int dockPosition() const;
    void setDockPosition(int value);
    bool groupWindows() const;
    void setGroupWindows(bool value);
    bool solidTopBar() const;
    void setSolidTopBar(bool value);
    bool topBarAutoHide() const;
    void setTopBarAutoHide(bool value);
    bool alwaysShowIsland() const;
    void setAlwaysShowIsland(bool value);
    bool systemMeters() const;
    void setSystemMeters(bool value);
    bool everyScreen() const;
    void setEveryScreen(bool value);
    bool everyDock() const;
    void setEveryDock(bool value);
    bool desktopIcons() const;
    void setDesktopIcons(bool value);
    int iconSize() const;
    void setIconSize(int value);
    int dndBehavior() const;
    void setDndBehavior(int value);
    bool lighterOnCritical() const;
    void setLighterOnCritical(bool value);
    bool fileContentIndexing() const;
    void setFileContentIndexing(bool value);
    int tabletMode() const;
    void setTabletMode(int value);
    int tabletApps() const;
    void setTabletApps(int value);
    int tabletDock() const;
    void setTabletDock(int value);
    int keyboardPolicy() const;
    void setKeyboardPolicy(int value);
    int quickSettingsWidth() const;
    void setQuickSettingsWidth(int value);
    bool edgeLeft() const;
    void setEdgeLeft(bool value);
    bool edgeRight() const;
    void setEdgeRight(bool value);
    bool homeIndicator() const;
    void setHomeIndicator(bool value);
    bool launcherRecentFiles() const;
    void setLauncherRecentFiles(bool value);
    bool launcherRecentApps() const;
    void setLauncherRecentApps(bool value);
    bool launcherPlaces() const;
    void setLauncherPlaces(bool value);
    int gestureSwipeUp() const;
    void setGestureSwipeUp(int value);
    int gestureSwipeDown() const;
    void setGestureSwipeDown(int value);
    int gestureSwipeLeft() const;
    void setGestureSwipeLeft(int value);
    int gestureSwipeRight() const;
    void setGestureSwipeRight(int value);
    int gesturePinchIn() const;
    void setGesturePinchIn(int value);
    int gesturePinchOut() const;
    void setGesturePinchOut(int value);
    bool desktopsInOneRow() const;
    void setDesktopsInOneRow(bool value);
    bool gestureSidewaysShared() const;
    bool gestureUpDownShared() const;
    bool launcherRecentFilesMixed() const;
    bool launcherRecentAppsMixed() const;
    bool launcherPlacesMixed() const;

    bool highContrastAvailable() const;
    bool previousDesktopAvailable() const;
    bool topBarScriptAvailable() const;
    bool settingsFileAvailable() const;
    bool tabletModeAvailable() const;
    bool tabletModeActive() const;
    bool powerCritical() const;
    bool snapScriptOn() const;
    bool dynamicTilingAvailable() const;
    bool shadowCsdAvailable() const;
    bool fusionLookAndFeel() const;
    bool busy() const;

    // Switch to the Plasma Fusion window decoration (when it is installed but another one is used).
    Q_INVOKABLE void useFusionDecoration();

    // The accent colour of the colour scheme (the Blue swatch: #2f6fdf in both Plasma Fusion schemes).
    Q_INVOKABLE void setSchemeAccent();
    // A fixed accent colour (the other swatches).
    Q_INVOKABLE void setCustomAccent(const QColor &color);
    // The accent colour Plasma takes from the wallpaper.
    Q_INVOKABLE void setWallpaperAccent();

    // Actions (the page asks for a confirmation first). Both run at once, not on Apply; a change
    // still pending on the page is kept.
    Q_INVOKABLE void restorePreviousDesktop();
    Q_INVOKABLE void resetLayout();
    // System Settings > Screen Locking (kcm_screenlocker): the clock and media card keys.
    Q_INVOKABLE void openScreenLockerSettings();
    // Fits a video to this screen with "plasma-fusion wallpaper-video fit" and sets it as the ambient
    // wallpaper's video. The fit runs in the background with the page busy (encoding takes from
    // seconds to minutes); it is stopped when the page goes. Returns whether it started; the result
    // comes through the usual error and info lines.
    Q_INVOKABLE bool fitWallpaperVideo(const QString &sourcePath);

    // The settings file (a file URL or a path). Export writes the applied settings (a change not
    // applied yet is not in it) and the panels; false, with the error shown, when it could not.
    // Import (the page asks first) applies the file's settings and puts its panels in place, at
    // once; a file that is not a settings file of this version changes nothing.
    Q_INVOKABLE bool exportSettings(const QString &location);
    Q_INVOKABLE void importSettings(const QString &location);

    // Export for sharing, in two steps. previewSharingExport reads what exportSettings reads, once,
    // and holds it in memory (no file is written) until exportForSharing writes the copy the
    // preview shows (sharingSections) or cancelSharingExport drops it; either way nothing is held
    // afterwards. The copy leaves out the clipboard snippets and the Workspace Sets, with the
    // Quick Keys, pins and fallbacks that open a set, unless chosen. Their messages hold no file
    // path, snippet text, set name or shell output. False, with the error shown, when the preview
    // could not be read or the copy not written.
    Q_INVOKABLE bool previewSharingExport();
    Q_INVOKABLE bool exportForSharing(const QString &location);
    Q_INVOKABLE void cancelSharingExport();

    QVariantList sharingSections() const;
    bool sharingIncludeSnippets() const;
    void setSharingIncludeSnippets(bool include);
    bool sharingIncludeWorkspaceSets() const;
    void setSharingIncludeWorkspaceSets(bool include);
    QString sharingProblem() const;

public Q_SLOTS:
    void load() override;
    void save() override;
    void defaults() override;

Q_SIGNALS:
    void styleChanged();
    void accentChanged();
    void wallpaperColorChanged();
    void buttonStyleChanged();
    void magnifyChanged();
    void globalMenuChanged();
    void hotCornerChanged();
    void shellStateChanged();
    void decorationInstalledChanged();
    void errorTextChanged();
    void infoTextChanged();
    void stateChanged();
    void quickSettingsWidthChanged();
    void environmentChanged();
    void busyChanged();
    void sharingChanged();

private Q_SLOTS:
    // KWin's TabletModeManager signals (connected by name).
    void onTabletModeSignal(bool active);
    void onTabletModeAvailableSignal(bool available);
    // KWin's VirtualDesktopManager countChanged and rowsChanged: the gestures' notes.
    void onDesktopsSignal(uint value);

private:
    struct State {
        // Appearance (the board)
        int style = DarkStyle;
        int accentMode = SchemeAccent;
        QColor accentColor;
        int buttonStyle = RightGlyphs;
        bool fusionDecoration = false;
        bool magnify = true;
        bool globalMenu = true;
        bool hotCorner = false;
        // Configuration files
        int snapTrigger = SnapHold;
        bool keepAboveBorder = true;
        bool shadowCsd = false;
        bool activeWindowBorder = false;
        int tilingGap = 8;
        int tilingMasterFraction = 50;
        bool tilingSmartGaps = false;
        bool tilingLayoutOsd = true;
        QString tilingDefaultLayout = QStringLiteral("floating");
        QString tilingAutoFloatApps;
        int tilingShortcutPreset = TilingPresetOff;
        int glass = GlassFull;
        bool highContrast = false;
        bool reduceMotion = false;
        bool everyScreen = true;
        // Off by default: one dock, on the main screen.
        bool everyDock = false;
        int dndBehavior = DndAsk;
        bool lighterOnCritical = true;
        bool fileContentIndexing = true;
        int iconsMode = IconsFamiliar;
        bool lockNotifications = true;
        bool lockNotificationSummaries = false;
        int tabletMode = TabletAuto;
        int tabletApps = AppsFullScreen;
        int tabletDock = DockHideOverApps;
        bool edgeLeft = false;
        bool edgeRight = false;
        // Plasma shell (widgets and panels)
        int magnifiedSize = 62;
        int dockSize = DockMedium;
        int dockPosition = DockBottom;
        bool groupWindows = true;
        bool solidTopBar = true;
        // The top bars hide until the pointer touches the top of the screen (board Island.dc.html).
        bool topBarAutoHide = false;
        // Opt-in Live Activity pill centered below the visible top bar (org.plasmafusion.livechips).
        bool alwaysShowIsland = false;
        // Off by default: the meters are in no layout.
        bool systemMeters = false;
        bool desktopIcons = true;
        int iconSize = 2;
        int keyboardPolicy = KeyboardTablet;
        int quickSettingsWidth = 356;
        bool homeIndicator = true;
        bool launcherRecentFiles = true;
        bool launcherRecentApps = true;
        bool launcherPlaces = true;
        // Touchpad gestures (the owner's defaults, 2026-10-16) and KWin's desktops in one row, as
        // the setup puts them (tools/device/fusion-config.sh).
        int gestureSwipeUp = GestureOverview;
        int gestureSwipeDown = GestureShowDesktop;
        int gestureSwipeLeft = GestureNone;
        int gestureSwipeRight = GestureNone;
        int gesturePinchIn = GestureLauncher;
        int gesturePinchOut = GestureShowDesktop;
        bool desktopsInOneRow = true;

        bool sameAccent(const State &other) const;
        bool operator==(const State &other) const;
    };

    bool isSaveNeeded() const override;
    bool isDefaults() const override;
    State defaultState() const;

    template<typename T>
    void setField(T State::*field, T value);
    void setLauncherField(bool State::*field, const QString &key, bool value);

    void loadConfigState(State &state) const;
    void copyConfigState(const State &from, State &to) const;
    void requestShellState();
    void shellStateArrived(QDBusPendingCallWatcher *watcher);
    void requestWallpaperColor();
    void requestTabletState();
    void requestTilingShortcutState();
    void updateEnvironment();
    void emitAll();
    void setErrorText(const QString &text);
    void addError(const QString &text);
    void setInfoText(const QString &text);
    void setBusy(bool busy);
    void setFitProcess(QProcess *process);
    void busyMayHaveChanged(bool before);
    void onConfigChanged(const KConfigGroup &group, const QByteArrayList &names);

    bool applyStyle(int style);
    bool applyColorScheme(bool highContrast);
    void setPortalHighContrast(bool value);
    bool applyAccent(const State &state);
    bool applyDecoration(int buttonStyle, bool preserveLeftBackup = false);
    void applySnapTrigger(int trigger);
    void applyKeepAboveBorder(bool on);
    bool applyShadowCsd(bool on);
    void applyActiveWindowBorder(bool on);
    bool applyTilingSettings(const State &before, const State &after);
    bool applyTilingShortcutPreset(int preset);
    void applyHotCorner(bool on);
    void reconfigureKWin(bool overviewEffect);
    void applyGlassConfig(int glass);
    void applyIconsMode(int mode);
    void writeLockEntry(const QString &key, bool value);
    void applyReduceMotion(bool on);
    void applyDndBehavior(int behavior);
    void applyLighterOnCritical(bool on);
    void applyFileContentIndexing(bool on);
    void applyTabletConfig(const State &before, const State &after);
    // The gestures' kwinrc keys; true when one changed (KWin is then reconfigured).
    bool applyGestures(const State &before, const State &after);
    void applyDesktopRows(bool oneRow);
    // KWin's desktop grid as the desktops are and the page has them (columns, rows).
    QSize desktopGrid() const;
    bool applyMagnify(bool on);
    bool applyMagnifiedSize(int size);
    // The docks' dockSize and their panels' height for it (the size's plate, 16 px more with the
    // headroom frame; in tablet posture the height the tablet script gives back).
    bool applyDockSize(int size);
    // The dock panels' edge; in tablet posture the edge the tablet script gives back.
    bool applyDockPosition(int position);
    bool applyGlobalMenu(bool on);
    bool applySystemMeters(bool on);
    // Moves the meters widgets `ids` just added before quick settings, asking again (from the
    // event loop) until the shell lists them; `request` is m_metersPlacement when it started.
    void placeSystemMeters(const QList<int> &ids, int attempt, int request);
    bool applyPanels(int glass, bool solidTopBar, bool widgetGlass);
    // The top bars' hiding ("autohide" or "none"); in tablet posture the hiding the tablet script
    // gives back.
    bool applyTopBarAutoHide(bool on);
    bool applyEveryScreen(bool on);
    bool applyEveryDock(bool on);
    bool runDockScript(bool *ran);
    void reapplyPowerTier();
    bool applyDesktop(const State &before, const State &after);
    bool applyWidgetKey(const QString &plugin, const QString &key, const QString &jsValue, const QString &what);
    bool applyQuickSettingsKey(const QString &key, const QString &jsValue, const QString &what);
    QString evaluateShellScript(const QString &script, bool *ok);
    bool runTool(const QString &program, const QStringList &arguments);
    bool currentVariantIsLight() const;
    void updateDecorationInstalled();
    QString topBarScriptPath() const;
    // A script of the Global Theme's layout part (contents/layouts/NAME), or "" when not installed.
    QString layoutScriptPath(const QString &name) const;

    // Global shortcuts of widgets (Reset Fusion layout, Import settings).
    QJsonObject widgetShortcuts(bool *ok);
    QString giveWidgetShortcut(int widgetId, const QString &key, const QList<int> &liveWidgetIds, int newMin);
    // After the panels were rebuilt: the shortcuts, glass, top bars and docks, power tier.
    // OUTCOME is the result shown, the shortcuts given follow it. IMPORTED: the panels are a
    // settings file's; the keys of the widgets it removed (BEFORE's "widgets": the widgets there
    // were) are released, each widget made gets the key the file gives it (BEFORE's "assign": id,
    // type and key of every widget import-layout.js made with one), and the screens the file did
    // not have get their top bars too. Otherwise each widget type gets the key it had (BEFORE's
    // "widgets"), else Plasma Fusion's.
    void finishResetLayout(const QJsonObject &before, bool imported, const QString &outcome);
    void pollResetLayout(const QJsonObject &before, int attempt);

    // The settings a settings file holds: the property (above) and its field, a number, flag or text.
    struct FileSetting {
        const char *name;
        int State::*number;
        bool State::*flag;
        QString State::*text = nullptr;
    };
    static const QList<FileSetting> &fileSettings();
    QJsonObject settingsToFile(const State &state) const;
    // The file's settings put on the page (as if set there); the number of values not taken.
    int settingsFromFile(const QJsonObject &settings, QStringList *notes);
    // After Apply: the window decoration of a file made with another one than Plasma Fusion's,
    // when it is installed here; 1 when the file's decoration is not one this version takes.
    int applyFileDecoration(const QJsonObject &settings, QStringList *notes);
    // After Apply: the file's "Dock on every screen" and top-bar opacity choice, which Apply
    // leaves as they were while there is no dock or top bar (the file's panels bring them).
    void keepPanelChoices(const QJsonObject &settings);
    // Schema v2 portable sections (shortcuts, Quick Settings tile layout/width, clipboard snippets).
    bool readQuickSettingsAndSnippets(QJsonObject *quickSettings, QJsonArray *snippets, bool *found);
    void applyQuickSettingsAndSnippets(const QJsonObject *quickSettings, const QJsonArray *snippets, QStringList *notes);

    // What an export holds: the settings file's sections as read, and what its message tells.
    struct ExportRead {
        QJsonObject document;
        int panelsAway = 0;
        bool quickSettingsFound = false;
        bool shortcutsIncomplete = false;
        // Only for sharing, which can leave them out: the Workspace Sets could not be read.
        bool workspaceSetsUnreadable = false;
    };
    // Reads it; false with the error shown. FOR_SHARING keeps paths and shell output out of the
    // errors and lets Workspace Sets that cannot be read through (not in the document).
    bool readExport(ExportRead *read, bool forSharing);
    // Writes BYTES to PATH atomically, owner-only, refusing links and other non-regular files;
    // false with the error shown (without PATH when FOR_SHARING).
    bool writeSettingsFile(const QString &path, const QByteArray &bytes, bool forSharing);
    // The extra notes of a written export (left-out panels, no Quick Settings, shortcuts).
    static QString exportNotes(const ExportRead &read);
    // The held preview's copy for the current choices: sections, bytes or the problem.
    void updateSharingCopy();
    // Drops the held preview and unchecks both choices.
    void discardSharingPreview();

    // The held sharing preview (previewSharingExport), never written anywhere but the copy.
    struct SharingPreview {
        ExportRead read;
        QVariantList sections;
        QByteArray copy;
        QString problem;
    };
    std::optional<SharingPreview> m_sharing;
    bool m_sharingIncludeSnippets = false;
    bool m_sharingIncludeWorkspaceSets = false;

    State m_current;
    State m_saved;
    QColor m_wallpaperColor;
    bool m_shellLoading = false;
    bool m_shellRunning = true;
    bool m_dockAvailable = false;
    bool m_topBarAvailable = false;
    bool m_topBarHidingAvailable = false;
    bool m_liveChipsAvailable = false;
    bool m_metersAvailable = false;
    bool m_quickSettingsAvailable = false;
    bool m_launcherAvailable = false;
    // The launcher keys (showRecommended, showRecentApps, showPlaces) the launchers differ on, and
    // those of them the page set since (written to every launcher on Apply).
    QSet<QString> m_launcherMixed;
    QSet<QString> m_launcherMixedSet;
    bool m_folderAvailable = false;
    bool m_decorationInstalled = false;
    bool m_decorationSupportsShadow = false;
    bool m_kwinSupportsShadowStyle = false;
    QString m_kwinBinaryPath;
    QString m_kwinBinaryCanonical;
    qint64 m_kwinBinaryMtimeMs = -1;
    qint64 m_kwinBinarySize = -1;
    bool m_highContrastAvailable = false;
    bool m_previousDesktopAvailable = false;
    bool m_tabletModeAvailable = false;
    bool m_tabletModeActive = false;
    bool m_powerCritical = false;
    bool m_snapScriptOn = false;
    bool m_fullProfileMarkerPresent = false;
    bool m_kwinTilingShortcutsRegistered = false;
    bool m_dynamicTilingAvailable = false;
    QString m_tilingShortcutNote;
    // kwinrc [Desktops] Number and Rows (KWin's default 2), and the rows the user had before
    // "desktops in one row" (plasmafusionrc [Gestures] PreviousRows).
    int m_desktopCount = 1;
    int m_desktopRows = 2;
    int m_previousDesktopRows = 2;
    // An action or a wait for the shell holds the page busy (setBusy); busy() is that or a running
    // fit. The fit keeps its own share: a wait that puts back the busy it found must not undo the
    // end of a fit that finished meanwhile.
    bool m_busy = false;
    bool m_saving = false;
    // The running "wallpaper-video fit", if any (fitWallpaperVideo); set through setFitProcess.
    QPointer<QProcess> m_fitProcess;
    void finishWallpaperVideoFit(QProcess *process, bool timedOut);
    void stopWallpaperVideoFit();
    QString m_errorText;
    QString m_infoText;
    int m_shellRequest = 0;
    // A shell state answer that came while the page was applying or busy; read again after.
    bool m_shellStateDeferred = false;
    int m_metersPlacement = 0;
    // The dock and top-bar switches are read again when the Plasma shell (re)starts.
    QDBusServiceWatcher *m_shellWatcher = nullptr;
    QTimer m_shellRetryTimer;

    KConfigWatcher::Ptr m_globalsWatcher;
    KConfigWatcher::Ptr m_kwinWatcher;
    KConfigWatcher::Ptr m_fusionWatcher;
    QTimer m_reloadTimer;
    // A reload that came while the page was busy; made when it is no longer busy.
    bool m_reloadDeferred = false;
    // After "Follow sunset" is applied, Plasma switches the Global Theme on its own, which puts
    // the Global Theme's window decoration back; the applied window-button choice (m_saved, also
    // when it is applied again meanwhile) is put back when that happens within this time.
    QDeadlineTimer m_reapplyDecorationUntil;
    bool reapplyingDecoration() const;
    void restoreDecorationIfReplaced();
};
