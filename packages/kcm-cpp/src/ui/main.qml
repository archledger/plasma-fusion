/*
    Plasma Fusion settings module: the "Appearance" page of the Main / MainLight boards.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs as QtDialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: root
    objectName: "settingsRoot"

    property int currentSection: 0
    property var sectionPositions: [null, null, null, null, null]
    property int sectionEpoch: 0
    property bool sectionRestorePending: false
    readonly property var sectionLabels: [
        i18nc("@title:tab", "Appearance"),
        i18nc("@title:tab", "Desktop"),
        i18nc("@title:tab", "Windows & Input"),
        i18nc("@title:tab", "Power & Session"),
        i18nc("@title:tab", "Backup & Reset")
    ]

    function selectSection(index: int): void {
        if (index < 0 || index >= sectionLabels.length || index === currentSection) return;
        const positions = sectionPositions.slice();
        if (!sectionRestorePending) positions[currentSection] = flickable.contentY;
        sectionPositions = positions;
        sectionRestorePending = true;
        currentSection = index;
        sectionNavigation.focusCurrent();
        const epoch = ++sectionEpoch;
        // Layouts settle after visibility changes; discard an older rapid navigation request.
        Qt.callLater(() => {
            if (epoch !== root.sectionEpoch) return;
            // Read the new group's height, not the preceding group's deferred layout.
            page.ensurePolished();
            const view = root.flickable;
            const minimum = view.originY - view.topMargin;
            const maximum = Math.max(minimum, view.originY + view.contentHeight - view.height + view.bottomMargin);
            const saved = root.sectionPositions[index];
            view.contentY = Math.max(minimum, Math.min(saved === null ? minimum : saved, maximum));
            root.sectionRestorePending = false;
        });
    }

    // Board content area: padding 20 px 24 px, sections 18 px apart.
    topPadding: 20
    bottomPadding: 20
    leftPadding: 24
    rightPadding: 24

    // Errors of the last Apply or action, and the result of an action. The close button hides a
    // message by setting visible = false, which would break a binding, so visibility follows the
    // text through a handler: a new message shows again after the previous one was closed.
    header: ColumnLayout {
        spacing: 0

        SectionNavigation {
            id: sectionNavigation
            objectName: "sectionNavigation"
            Layout.fillWidth: true
            Layout.leftMargin: root.leftPadding
            Layout.rightMargin: root.rightPadding
            Layout.topMargin: Kirigami.Units.smallSpacing
            Layout.bottomMargin: Kirigami.Units.smallSpacing
            labels: root.sectionLabels
            accessibleName: i18nc("@info:accessible", "Settings section")
            currentIndex: root.currentSection
            onSelectionRequested: index => root.selectSection(index)
        }

        QQC2.Label {
            objectName: "pendingSettingsNote"
            Layout.fillWidth: true
            Layout.leftMargin: root.leftPadding
            Layout.rightMargin: root.rightPadding
            Layout.bottomMargin: Kirigami.Units.smallSpacing
            visible: kcm.needsSave
            text: i18nc("@info", "Unapplied changes are kept when switching sections.")
            wrapMode: Text.WordWrap
        }

        Kirigami.InlineMessage {
            id: errorMessage
            objectName: "settingsError"
            Layout.fillWidth: true
            position: Kirigami.InlineMessage.Position.Header
            type: Kirigami.MessageType.Error
            text: kcm.errorText
            showCloseButton: true
            visible: false
            Component.onCompleted: visible = kcm.errorText !== ""
        }
        Kirigami.InlineMessage {
            id: infoMessage
            objectName: "settingsInfo"
            Layout.fillWidth: true
            position: Kirigami.InlineMessage.Position.Header
            type: Kirigami.MessageType.Positive
            text: kcm.infoText
            showCloseButton: true
            visible: false
            Component.onCompleted: visible = kcm.infoText !== ""
        }
        Connections {
            target: kcm
            function onErrorTextChanged() {
                errorMessage.visible = kcm.errorText !== "";
            }
            function onInfoTextChanged() {
                infoMessage.visible = kcm.infoText !== "";
            }
        }
    }

    // kcm.style, kcm.accentMode and kcm.buttonStyle values (PlasmaFusionKcm enums).
    readonly property int styleLight: 0
    readonly property int styleDark: 1
    readonly property int styleSunset: 2
    readonly property int accentScheme: 0
    readonly property int accentCustom: 1
    readonly property int accentWallpaper: 2
    readonly property int glassFull: 0
    readonly property int glassReduced: 1
    readonly property int glassSolid: 2
    readonly property var tilingDefaultLayouts: ["floating", "master-stack", "dwindle", "columns"]

    // A launcher section the launcher widgets differ on (its switch shows it off).
    readonly property string launcherMixedNote: i18nc("@info", "Some launchers show this and some do not. Setting it here sets it for all of them.")

    // What a touchpad gesture can do, in the module's GestureAction order (the snap script's
    // Gestures.js ACTIONS).
    readonly property var gestureActions: [
        i18nc("@item:inlistbox a gesture does nothing", "Nothing"),
        i18nc("@item:inlistbox", "Overview"),
        i18nc("@item:inlistbox", "Show desktop"),
        i18nc("@item:inlistbox", "Grid of desktops"),
        i18nc("@item:inlistbox present all windows", "All windows"),
        i18nc("@item:inlistbox", "Launcher"),
        i18nc("@item:inlistbox", "Quick settings"),
        i18nc("@item:inlistbox", "Notifications"),
        i18nc("@item:inlistbox", "Snap layouts")
    ]

    // The same note for every control that goes through the Plasma shell.
    function shellNote(available, missingText) {
        if (kcm.shellLoading || available) {
            return "";
        }
        return kcm.shellRunning ? missingText : i18nc("@info", "The Plasma desktop is not running. The setting is read when it starts.");
    }

    // The page's content item always gets the full width; the board's column is 420 px, so the
    // controls stop growing at 560 px in a wide System Settings window, where the column stands in
    // the middle of the page as System Settings' own pages stand (Kirigami.FormLayout centres its
    // form), on a whole pixel. On the board the window is no wider than the column.
    // In a narrow window the cards and swatches wrap and the segmented control shrinks to its
    // text, so nothing needs horizontal scrolling down to that width.
    Item {
        implicitHeight: page.implicitHeight
        implicitWidth: buttonsControl.minimumWidth

        ColumnLayout {
            id: page
            objectName: "pageColumn"
            spacing: 18
            width: Math.min(parent.width, 560)
            x: Math.round((parent.width - width) / 2)

            FusionPalette {
                id: fusionPalette
            }

            // ---------- Style ----------
            ColumnLayout {
                visible: root.currentSection === 0
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Style")
                    pal: fusionPalette
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 12
                    Accessible.role: Accessible.Grouping
                    Accessible.name: i18nc("@title:group", "Style")

                    StyleCard {
                        pal: fusionPalette
                        variant: 0
                        text: i18nc("@option:radio Plasma Fusion Light", "Light")
                        selected: kcm.style === root.styleLight
                        onClicked: kcm.style = root.styleLight
                    }
                    StyleCard {
                        pal: fusionPalette
                        variant: 1
                        text: i18nc("@option:radio Plasma Fusion Dark", "Dark")
                        selected: kcm.style === root.styleDark
                        onClicked: kcm.style = root.styleDark
                    }
                    StyleCard {
                        pal: fusionPalette
                        variant: 2
                        text: i18nc("@option:radio switch between light and dark with the time of day", "Follow sunset")
                        selected: kcm.style === root.styleSunset
                        onClicked: kcm.style = root.styleSunset
                        QQC2.ToolTip.text: i18nc("@info:tooltip", "Light during the day, dark after sunset")
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                }
            }

            // ---------- Accent color ----------
            ColumnLayout {
                visible: root.currentSection === 0
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Accent color")
                    pal: fusionPalette
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 10
                    Accessible.role: Accessible.Grouping
                    Accessible.name: i18nc("@title:group", "Accent color")

                    // Board swatches. Blue is the colour schemes' own accent (#2f6fdf); the others
                    // are written as the accent color.
                    Repeater {
                        model: [
                            { name: i18nc("@option:radio accent color", "Blue"), color: "#5b9dff", scheme: true },
                            { name: i18nc("@option:radio accent color", "Teal"), color: "#3cc4b0", scheme: false },
                            { name: i18nc("@option:radio accent color", "Green"), color: "#3aa65b", scheme: false },
                            { name: i18nc("@option:radio accent color", "Amber"), color: "#f2a65a", scheme: false },
                            { name: i18nc("@option:radio accent color", "Orange"), color: "#e8743b", scheme: false },
                            { name: i18nc("@option:radio accent color", "Pink"), color: "#d6457a", scheme: false },
                            { name: i18nc("@option:radio accent color", "Violet"), color: "#9b7bf0", scheme: false }
                        ]
                        delegate: Swatch {
                            required property var modelData
                            pal: fusionPalette
                            color: modelData.color
                            text: modelData.name
                            selected: modelData.scheme
                                ? kcm.accentMode === root.accentScheme
                                : (kcm.accentMode === root.accentCustom && Qt.colorEqual(kcm.accentColor, modelData.color))
                            onClicked: {
                                if (modelData.scheme) {
                                    kcm.setSchemeAccent();
                                } else {
                                    kcm.setCustomAccent(modelData.color);
                                }
                            }
                        }
                    }
                    WallpaperPill {
                        pal: fusionPalette
                        text: i18nc("@option:radio take the accent color from the wallpaper", "From wallpaper")
                        selected: kcm.accentMode === root.accentWallpaper
                        wallpaperColor: kcm.accentMode === root.accentWallpaper ? kcm.accentColor : "transparent"
                        onClicked: kcm.setWallpaperAccent()
                    }
                }
            }

            // ---------- Window buttons ----------
            ColumnLayout {
                visible: root.currentSection === 2
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group title bar buttons", "Window buttons")
                    pal: fusionPalette
                }
                Segmented {
                    id: buttonsControl
                    Layout.fillWidth: true
                    pal: fusionPalette
                    accessibleName: i18nc("@title:group title bar buttons", "Window buttons")
                    model: [
                        i18nc("@option:radio buttons on the right with symbols", "Right · glyphs"),
                        i18nc("@option:radio small round buttons on the left", "Left · circles"),
                        i18nc("@option:radio buttons appear when the pointer is on the title bar", "Show on hover")
                    ]
                    currentIndex: kcm.buttonStyle
                    onActivated: index => kcm.buttonStyle = index
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: kcm.decorationInstalled && !kcm.fusionDecoration
                    spacing: 10
                    QQC2.Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.family: fusionPalette.family
                        font.pointSize: 8.625 // 11.5 px (pixelSize is an integer)
                        color: fusionPalette.section
                        text: i18nc("@info", "Windows use another title bar. The Plasma Fusion window decoration is installed.")
                    }
                    QQC2.Button {
                        text: i18nc("@action:button use the Plasma Fusion window decoration", "Use It")
                        onClicked: kcm.useFusionDecoration()
                    }
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    visible: kcm.buttonStyle === 2 && !kcm.decorationInstalled
                    wrapMode: Text.WordWrap
                    font.family: fusionPalette.family
                    font.pointSize: 8.625 // 11.5 px (pixelSize is an integer)
                    color: fusionPalette.section
                    text: i18nc("@info", "The buttons stay visible until the Plasma Fusion window decoration is installed.")
                }
            }

            // ---------- Toggles ----------
            ColumnLayout {
                visible: root.currentSection === 1
                enabled: visible
                spacing: 0
                Layout.fillWidth: true

                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check", "Magnify dock icons on hover")
                    checked: kcm.magnify
                    enabled: kcm.dockAvailable && !kcm.shellLoading
                    note: kcm.dockAvailable && kcm.powerCritical
                        ? i18nc("@info", "Paused while the battery is at 10 % or less.")
                        : root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                    onToggleRequested: kcm.magnify = !kcm.magnify
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check", "Global menu in the top bar")
                    checked: kcm.globalMenu
                    enabled: kcm.topBarAvailable && !kcm.shellLoading
                    note: root.shellNote(kcm.topBarAvailable, i18nc("@info", "The Plasma Fusion top bar is not on this desktop."))
                    onToggleRequested: kcm.globalMenu = !kcm.globalMenu
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check processor, memory and network meters", "System meters in the top bar")
                    checked: kcm.systemMeters
                    enabled: kcm.topBarAvailable && kcm.metersAvailable && !kcm.shellLoading
                    note: kcm.topBarAvailable && !kcm.metersAvailable && kcm.shellRunning
                        ? i18nc("@info", "The Plasma Fusion system meters widget is not installed.")
                        : root.shellNote(kcm.topBarAvailable, i18nc("@info", "The Plasma Fusion top bar is not on this desktop."))
                    onToggleRequested: kcm.systemMeters = !kcm.systemMeters
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    last: true
                    text: i18nc("@option:check the top-left screen corner opens Overview", "Hot corner opens Overview")
                    checked: kcm.hotCorner
                    onToggleRequested: kcm.hotCorner = !kcm.hotCorner
                }
            }

            // ---------- Below the board: the rest of the Plasma Fusion switches ----------

            // ---------- Windows ----------
            ColumnLayout {
                visible: root.currentSection === 2
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Windows")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label snap layout picker on the maximize button", "Snap layouts on maximize")
                        model: [
                            i18nc("@option:radio press and hold the maximize button", "Hold"),
                            i18nc("@option:radio rest the pointer on the maximize button", "Hover")
                        ]
                        currentIndex: kcm.snapTrigger
                        onActivated: index => kcm.snapTrigger = index
                        note: (kcm.snapTrigger === 0
                               ? i18nc("@info", "Hold the maximize button for half a second, or press Meta+Z. A click always maximizes.")
                               : i18nc("@info", "Resting the pointer on maximize opens the picker. While it is open, a click on maximize only closes it."))
                            + (kcm.fusionDecoration ? "" : " " + i18nc("@info", "Needs the Plasma Fusion title bars."))
                    }
                    ToggleRow {
                        objectName: "keepAboveBorderRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Highlight Always-on-Top windows")
                        checked: kcm.keepAboveBorder
                        onToggleRequested: kcm.keepAboveBorder = !kcm.keepAboveBorder
                        note: i18nc("@info", "Draws a colored focus border around non-maximized windows pinned Always on Top with Plasma Fusion window borders.")
                            + (kcm.fusionDecoration ? "" : " " + i18nc("@info", "Needs the Plasma Fusion title bars."))
                    }
                    ToggleRow {
                        objectName: "shadowCsdRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check", "Drop shadows for Chromium and Steam")
                        checked: kcm.shadowCsd
                        enabled: kcm.shadowCsdAvailable || kcm.shadowCsd
                        onToggleRequested: kcm.shadowCsd = !kcm.shadowCsd
                        note: !kcm.shadowCsdAvailable && !kcm.shadowCsd
                            ? i18nc("@info", "Needs Plasma 6.8 and the Plasma Fusion title bars.")
                            : !kcm.shadowCsdAvailable && kcm.shadowCsd
                                ? i18nc("@info", "Needs Plasma 6.8 and the Plasma Fusion title bars. Turn off to remove the managed shadow rules.")
                                : i18nc("@info", "Adds Plasma Fusion drop shadows to Chromium-family browsers and Steam without a title bar (Plasma 6.8). Overrides Chrome's system title bar option while on; reopen windows to remove the shadow after turning this off.")
                    }
                }
            }

            // ---------- Tiling ----------
            ColumnLayout {
                visible: root.currentSection === 2
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Tiling")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ChoiceRow {
                        objectName: "tilingDefaultLayoutRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label default layout mode for new workspaces", "Default workspace layout")
                        model: [
                            i18nc("@option:radio workspace layout mode", "Floating"),
                            i18nc("@option:radio workspace layout mode", "Master/Stack"),
                            i18nc("@option:radio workspace layout mode", "Dwindle"),
                            i18nc("@option:radio workspace layout mode", "Columns")
                        ]
                        currentIndex: Math.max(0, root.tilingDefaultLayouts.indexOf(kcm.tilingDefaultLayout))
                        onActivated: index => {
                            if (index >= 0 && index < root.tilingDefaultLayouts.length) {
                                kcm.tilingDefaultLayout = root.tilingDefaultLayouts[index];
                            }
                        }
                        note: i18nc("@info", "Used for new workspaces that have not chosen a per-workspace layout yet.")
                    }
                    SpinRow {
                        objectName: "tilingGapRow"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: fusionPalette
                        title: i18nc("@label:spinbox", "Inner gap")
                        subtitle: i18nc("@info", "Space between tiled windows (0–48 px)")
                        from: 0
                        to: 48
                        stepSize: 1
                        value: kcm.tilingGap
                        suffix: i18nc("@label unit", " px")
                        touchFriendly: kcm.tabletModeActive
                        onValueModified: newValue => kcm.tilingGap = newValue
                    }
                    SpinRow {
                        objectName: "tilingMasterFractionRow"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: fusionPalette
                        title: i18nc("@label:spinbox", "Master width")
                        subtitle: i18nc("@info", "Width share of the master column in Master/Stack (25–75%)")
                        from: 25
                        to: 75
                        stepSize: 5
                        value: kcm.tilingMasterFraction
                        suffix: i18nc("@label unit", "%")
                        touchFriendly: kcm.tabletModeActive
                        onValueModified: newValue => kcm.tilingMasterFraction = newValue
                    }
                    ToggleRow {
                        objectName: "tilingSmartGapsRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Smart gaps")
                        checked: kcm.tilingSmartGaps
                        onToggleRequested: kcm.tilingSmartGaps = !kcm.tilingSmartGaps
                        note: i18nc("@info", "Removes gaps when only one tiled window is on a workspace.")
                    }
                    ToggleRow {
                        objectName: "tilingLayoutOsdRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Layout switch on-screen display")
                        checked: kcm.tilingLayoutOsd
                        onToggleRequested: kcm.tilingLayoutOsd = !kcm.tilingLayoutOsd
                        note: i18nc("@info", "Briefly shows the active layout mode when switching workspace layouts.")
                    }
                    ToggleRow {
                        objectName: "activeWindowBorderRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Active window accent border")
                        checked: kcm.activeWindowBorder
                        onToggleRequested: kcm.activeWindowBorder = !kcm.activeWindowBorder
                        note: i18nc("@info", "Draws a subtle 2 px accent border around the active non-maximized window with Plasma Fusion window borders.")
                            + (kcm.fusionDecoration ? "" : " " + i18nc("@info", "Needs the Plasma Fusion title bars."))
                    }
                    TextRow {
                        objectName: "tilingAutoFloatAppsRow"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: fusionPalette
                        title: i18nc("@label:textbox", "Auto-float apps")
                        subtitle: i18nc("@info", "Comma-separated app IDs or window classes kept floating on tiled workspaces.")
                        placeholderText: i18nc("@info:placeholder", "e.g. kcalc, org.kde.spectacle")
                        text: kcm.tilingAutoFloatApps
                        touchFriendly: kcm.tabletModeActive
                        onTextModified: newText => kcm.tilingAutoFloatApps = newText
                    }
                    ChoiceRow {
                        objectName: "tilingShortcutPresetRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@label guided shortcut preset for dynamic tiling", "Dynamic tiling shortcuts")
                        model: [
                            i18nc("@option:radio leave dynamic tiling shortcuts manual or unbound", "Off (manual)"),
                            i18nc("@option:radio vim-style Meta+Shift dynamic tiling shortcuts", "Vim-style"),
                            i18nc("@option:radio arrow-style Meta+Alt dynamic tiling shortcuts", "Arrow-style")
                        ]
                        currentIndex: kcm.tilingShortcutPreset
                        enabled: kcm.dynamicTilingAvailable || kcm.tilingShortcutPreset !== 0
                        onActivated: index => kcm.tilingShortcutPreset = index
                        note: {
                            if (!kcm.dynamicTilingAvailable && kcm.tilingShortcutPreset === 0) {
                                return i18nc("@info", "Needs the full profile (KWin dynamic tiling).");
                            }
                            const base = kcm.tilingShortcutPreset === 1
                                ? i18nc("@info", "Meta+Shift+Space tiles, F floats, Z zooms, M/D/C switch layouts, H/J/K/L cycle/width, Return promotes; Ctrl+Meta+H/J/K/L focus and +Shift swap. Custom bindings stay untouched.")
                                : kcm.tilingShortcutPreset === 2
                                    ? i18nc("@info", "Meta+Alt+T tiles, F floats, Z zooms, M/D/C switch layouts, Return promotes; Ctrl+Meta+Alt+Arrows cycle/width, Meta+Alt+Shift+Arrows focus and +Ctrl swap. Custom bindings stay untouched.")
                                    : i18nc("@info", "Leaves the 19 dynamic tiling actions unbound or set in System Settings > Keyboard > Shortcuts.");
                            return kcm.tilingShortcutNote !== "" ? base + " " + kcm.tilingShortcutNote : base;
                        }
                    }
                }
            }

            // ---------- Glass and motion ----------
            ColumnLayout {
                visible: root.currentSection === 0
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Video wallpaper")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    // The wallpaper cannot do this itself: QML cannot start a process, and it cannot
                    // even read a clip's resolution. The KCM can, and points the wallpaper at the
                    // fitted copy it gets back.
                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Fit a video to this screen")
                        description: i18nc("@info", "Scales and re-encodes a clip to this screen's pixels, silently, at its own frame rate up to 60 fps, then sets it as the wallpaper's video on every desktop. The original is not changed.")
                        buttonText: i18nc("@action:button", "Choose Video…")
                        buttonIcon: "document-open"
                        last: true
                        // One fit at a time; the busy indicator shows while it encodes.
                        enabled: !kcm.busy
                        onTriggered: videoPicker.open()
                    }
                }

                SectionTitle {
                    text: i18nc("@title:group transparency and animations", "Glass and motion")
                    pal: fusionPalette
                }
                Segmented {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    accessibleName: i18nc("@title:group transparency level", "Glass")
                    model: [
                        i18nc("@option:radio frosted glass everywhere", "Full"),
                        i18nc("@option:radio solid bars, glass pop-ups", "Reduced"),
                        i18nc("@option:radio no transparency", "Solid")
                    ]
                    currentIndex: kcm.glass
                    enabled: kcm.shellRunning && !kcm.shellLoading
                    onActivated: index => kcm.glass = index
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    font.family: fusionPalette.family
                    font.pointSize: 8.625 * fusionPalette.m.ts // 11.5 px
                    color: fusionPalette.section
                    text: {
                        const notes = [
                            i18nc("@info", "Frosted glass on the bars and pop-ups; the top bar can turn solid next to windows."),
                            i18nc("@info", "The top bar and the dock are solid; pop-ups keep their glass."),
                            i18nc("@info", "No transparency anywhere.")
                        ];
                        let text = notes[kcm.glass] || "";
                        if (kcm.powerCritical) {
                            text += " " + i18nc("@info", "While the battery is at 10 % or less, the glass stays solid.");
                        }
                        const shell = root.shellNote(kcm.shellRunning, "");
                        return shell !== "" ? shell : text;
                    }
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "High contrast colors")
                        checked: kcm.highContrast
                        enabled: kcm.highContrastAvailable || kcm.highContrast
                        note: !kcm.highContrastAvailable && !kcm.highContrast
                            ? i18nc("@info", "The Plasma Fusion High Contrast colors are not installed.")
                            : kcm.highContrast && kcm.glass !== root.glassSolid
                                ? i18nc("@info", "Solid glass keeps text easiest to read with high contrast.")
                                : kcm.highContrast && kcm.style === root.styleSunset
                                    ? i18nc("@info", "Follow sunset switches back to the normal colors at dawn and dusk.")
                                    : ""
                        onToggleRequested: kcm.highContrast = !kcm.highContrast
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check", "Reduce motion")
                        checked: kcm.reduceMotion
                        note: i18nc("@info", "Windows and pop-ups appear at once. Dock magnification stays, without the zoom animation.")
                        onToggleRequested: kcm.reduceMotion = !kcm.reduceMotion
                    }
                }
            }

            // ---------- Dock and top bar ----------
            ColumnLayout {
                visible: root.currentSection === 1
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Dock and top bar")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    // Board DockPosition.dc.html: the dock at the bottom or on a side.
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label the screen edge the dock is on", "Dock position")
                        model: [i18nc("@option:radio dock position", "Bottom"), i18nc("@option:radio dock position", "Left"),
                            i18nc("@option:radio dock position", "Right")]
                        currentIndex: kcm.dockPosition
                        enabled: kcm.dockAvailable && !kcm.shellLoading
                        note: kcm.dockAvailable ? i18nc("@info", "In tablet mode the dock is at the bottom.")
                            : root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onActivated: index => kcm.dockPosition = index
                    }
                    // Board DockSize.dc.html: the dock's three sizes, its window grouping and the
                    // magnified size as a step over the icons (+8 / +14 px: 56 / 62 at Medium).
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label size of the dock", "Dock size")
                        model: [i18nc("@option:radio dock size", "Small"), i18nc("@option:radio dock size", "Medium"),
                            i18nc("@option:radio dock size", "Large")]
                        currentIndex: kcm.dockSize
                        enabled: kcm.dockAvailable && !kcm.shellLoading
                        note: root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onActivated: index => kcm.dockSize = index
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Group an app's windows")
                        checked: kcm.groupWindows
                        enabled: kcm.dockAvailable && !kcm.shellLoading
                        note: kcm.dockAvailable ? i18nc("@info", "Off: one icon for each window.")
                            : root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onToggleRequested: kcm.groupWindows = !kcm.groupWindows
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label size of the dock icon under the pointer", "Magnified icon size")
                        model: [i18nc("@option:radio icon growth in pixels", "+8 px"), i18nc("@option:radio icon growth in pixels", "+14 px")]
                        currentIndex: [56, 62].indexOf(kcm.magnifiedSize)
                        enabled: kcm.dockAvailable && !kcm.shellLoading && kcm.magnify
                        note: kcm.dockAvailable && !kcm.magnify ? i18nc("@info", "Magnification is off.")
                            : root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onActivated: index => kcm.magnifiedSize = [56, 62][index]
                    }
                    // Board Island.dc.html: the bar slides away; while it is hidden the island at the top
                    // of the screen shows what uses the camera, the microphone or the screen.
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Hide the top bar automatically")
                        checked: kcm.topBarAutoHide
                        enabled: kcm.topBarHidingAvailable && !kcm.shellLoading
                        note: kcm.topBarHidingAvailable
                            ? i18nc("@info", "Move the pointer to the top of the screen to show it. While it is hidden, the island shows what uses the camera, the microphone or the screen.")
                            : root.shellNote(kcm.topBarHidingAvailable, i18nc("@info", "The Plasma Fusion top bar is not on this desktop."))
                        onToggleRequested: kcm.topBarAutoHide = !kcm.topBarAutoHide
                    }
                    ToggleRow {
                        objectName: "alwaysShowIslandRow"
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Always show the Live Activity pill")
                        checked: kcm.alwaysShowIsland
                        enabled: kcm.liveChipsAvailable && !kcm.shellLoading
                        note: kcm.liveChipsAvailable
                            ? i18nc("@info", "Keep the floating island below the top bar whenever privacy indicators, screen recordings, Keep awake, music, or paired-phone battery are active.")
                            : root.shellNote(kcm.liveChipsAvailable, i18nc("@info", "Plasma Fusion live chips are not in a panel."))
                        onToggleRequested: kcm.alwaysShowIsland = !kcm.alwaysShowIsland
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Solid top bar next to windows")
                        checked: kcm.glass === root.glassReduced || kcm.solidTopBar
                        enabled: kcm.topBarAvailable && !kcm.shellLoading && kcm.glass !== root.glassReduced
                        note: kcm.topBarAvailable && kcm.glass === root.glassReduced
                            ? i18nc("@info", "With Reduced glass the top bar is always solid.")
                            : root.shellNote(kcm.topBarAvailable, i18nc("@info", "The Plasma Fusion top bar is not on this desktop."))
                        onToggleRequested: kcm.solidTopBar = !kcm.solidTopBar
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Top bar on every screen")
                        checked: kcm.everyScreen
                        enabled: kcm.shellRunning && !kcm.shellLoading
                        note: kcm.shellRunning && !kcm.topBarScriptAvailable
                            ? i18nc("@info", "Other screens get their bar with the next Plasma Fusion layout update; the choice is kept.")
                            : root.shellNote(kcm.shellRunning, "")
                        onToggleRequested: kcm.everyScreen = !kcm.everyScreen
                    }
                    SpinRow {
                        objectName: "quickSettingsWidthRow"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        pal: fusionPalette
                        title: i18nc("@label:spinbox", "Quick Settings pop-up width")
                        subtitle: kcm.quickSettingsAvailable
                            ? i18nc("@info", "Width in desktop posture (356–560 px; applies to every top bar)")
                            : root.shellNote(kcm.quickSettingsAvailable, i18nc("@info", "Plasma Fusion quick settings are not in a panel."))
                        from: 356
                        to: 560
                        stepSize: 4
                        value: kcm.quickSettingsWidth
                        suffix: i18nc("@label unit", " px")
                        touchFriendly: kcm.tabletModeActive
                        enabled: kcm.quickSettingsAvailable && !kcm.shellLoading
                        onValueModified: newValue => kcm.quickSettingsWidth = newValue
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check", "Dock on every screen")
                        checked: kcm.everyDock
                        // While on it can go off without a dock left (that removes the copies).
                        enabled: (kcm.dockAvailable || kcm.everyDock) && kcm.shellRunning && !kcm.shellLoading
                        note: kcm.shellRunning && kcm.dockAvailable && !kcm.topBarScriptAvailable
                            ? i18nc("@info", "Other screens get their dock with the next Plasma Fusion layout update; the choice is kept.")
                            : root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onToggleRequested: kcm.everyDock = !kcm.everyDock
                    }
                }
            }

            // ---------- Launcher ----------
            // What the launcher shows besides the pinned apps (every launcher widget's keys; the
            // same switches are in the launcher's own settings).
            ColumnLayout {
                visible: root.currentSection === 1
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group the Plasma Fusion launcher", "Launcher")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check the launcher's home view", "Recent files under the pinned apps")
                        checked: kcm.launcherRecentFiles
                        enabled: kcm.launcherAvailable && !kcm.shellLoading
                        note: kcm.launcherRecentFilesMixed ? root.launcherMixedNote
                            : root.shellNote(kcm.launcherAvailable, i18nc("@info", "The Plasma Fusion launcher is not in a panel."))
                        onToggleRequested: kcm.launcherRecentFiles = !kcm.launcherRecentFiles
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check the launcher's Recent chip", "Recently used apps (the Recent chip)")
                        checked: kcm.launcherRecentApps
                        enabled: kcm.launcherAvailable && !kcm.shellLoading
                        note: kcm.launcherRecentAppsMixed ? root.launcherMixedNote : ""
                        onToggleRequested: kcm.launcherRecentApps = !kcm.launcherRecentApps
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check the launcher's Places chip", "Places and drives (the Places chip)")
                        checked: kcm.launcherPlaces
                        enabled: kcm.launcherAvailable && !kcm.shellLoading
                        note: kcm.launcherPlacesMixed ? root.launcherMixedNote : ""
                        onToggleRequested: kcm.launcherPlaces = !kcm.launcherPlaces
                    }
                }
            }

            // ---------- Desktop ----------
            ColumnLayout {
                visible: root.currentSection === 1
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Desktop")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check files of the Desktop folder on the desktop", "Icons on the desktop")
                        checked: kcm.desktopIcons
                        enabled: kcm.folderAvailable && !kcm.shellLoading
                        note: root.shellNote(kcm.folderAvailable, i18nc("@info", "This desktop shows no icons (it is not a Folder View desktop)."))
                        onToggleRequested: kcm.desktopIcons = !kcm.desktopIcons
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Icon size")
                        // Folder View's iconSize 1, 2, 3: 32, 48 and 64 px.
                        model: [
                            i18nc("@option:radio desktop icon size", "Small"),
                            i18nc("@option:radio desktop icon size", "Medium"),
                            i18nc("@option:radio desktop icon size", "Large")
                        ]
                        currentIndex: [1, 2, 3].indexOf(kcm.iconSize)
                        enabled: kcm.folderAvailable && !kcm.shellLoading && kcm.desktopIcons
                        onActivated: index => kcm.iconSize = [1, 2, 3][index]
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@label", "When I drag files between folders")
                        model: [
                            i18nc("@option:radio show the Move / Copy / Link menu", "Ask"),
                            i18nc("@option:radio move without asking", "Move")
                        ]
                        currentIndex: kcm.dndBehavior
                        note: kcm.dndBehavior === 1
                            ? i18nc("@info", "Files move without a menu when they stay on the same drive; other drops still ask.")
                            : ""
                        onActivated: index => kcm.dndBehavior = index
                    }
                }
            }

            // ---------- Icons ----------
            ColumnLayout {
                visible: root.currentSection === 0
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Icons")
                    pal: fusionPalette
                }
                ChoiceRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    last: true
                    text: i18nc("@label", "Application icons")
                    // plasmafusionrc [Icons] AppIcons: designs 0, familiar 1 (the default).
                    model: [
                        i18nc("@option:radio the designed Plasma Fusion tiles", "Designed tiles"),
                        i18nc("@option:radio the apps' own icons on Plasma Fusion tiles", "Real app icons")
                    ]
                    currentIndex: kcm.iconsMode
                    note: kcm.iconsMode === 0
                        ? i18nc("@info", "Only the designed Plasma Fusion tiles are shown; the icon service removes the apps' own icons it drew earlier.")
                        : i18nc("@info", "Every installed app's own icon is drawn on a Plasma Fusion tile and kept up to date as apps change.")
                    onActivated: index => kcm.iconsMode = index
                }
            }

            // ---------- Lock & Login ----------
            ColumnLayout {
                visible: root.currentSection === 3
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Lock & Login")
                    pal: fusionPalette
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check", "Notification cards on the lock screen")
                    checked: kcm.lockNotifications
                    note: i18nc("@info", "When off, the lock screen shows no notifications at all.")
                    onToggleRequested: kcm.lockNotifications = !kcm.lockNotifications
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check", "Show the newest notification's title (never bodies or actions)")
                    checked: kcm.lockNotificationSummaries
                    note: i18nc("@info", "The title appears on the notification's card while the screen is locked.")
                    onToggleRequested: kcm.lockNotificationSummaries = !kcm.lockNotificationSummaries
                }
                ActionRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    last: true
                    text: i18nc("@label", "Clock and media card")
                    description: i18nc("@info", "The lock screen's clock and media card stay in System Settings > Screen Locking > Appearance.")
                    buttonText: i18nc("@action:button", "Open…")
                    buttonIcon: "configure"
                    enabled: !kcm.busy
                    onTriggered: kcm.openScreenLockerSettings()
                }
            }

            // ---------- Battery ----------
            ColumnLayout {
                visible: root.currentSection === 3
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Battery")
                    pal: fusionPalette
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    text: i18nc("@option:check", "Lighter at 10 % battery")
                    checked: kcm.lighterOnCritical
                    note: i18nc("@info", "Solid glass and no dock magnification until the battery recovers.")
                    onToggleRequested: kcm.lighterOnCritical = !kcm.lighterOnCritical
                }
                ToggleRow {
                    Layout.fillWidth: true
                    pal: fusionPalette
                    last: true
                    text: i18nc("@option:check", "Search inside file contents")
                    checked: kcm.fileContentIndexing
                    note: i18nc("@info", "Lets search find words inside documents. Indexing already pauses on battery; turn it off to save power while charging. File names stay searchable.")
                    onToggleRequested: kcm.fileContentIndexing = !kcm.fileContentIndexing
                }
            }

            // ---------- Tablet ----------
            ColumnLayout {
                visible: root.currentSection === 2
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group laptop folded into a tablet", "Tablet")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Tablet mode")
                        model: [
                            i18nc("@option:radio tablet mode follows the hinge", "Automatic"),
                            i18nc("@option:radio tablet mode", "Always"),
                            i18nc("@option:radio tablet mode", "Never")
                        ]
                        currentIndex: kcm.tabletMode
                        note: kcm.tabletModeActive ? i18nc("@info", "Now in tablet mode.")
                            : kcm.tabletModeAvailable ? i18nc("@info", "Now in laptop mode.")
                            : i18nc("@info", "This computer reports no tablet posture; Automatic keeps laptop mode.")
                        onActivated: index => kcm.tabletMode = index
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Apps in tablet mode")
                        model: [
                            i18nc("@option:radio apps fill the screen without title bars", "Full screen"),
                            i18nc("@option:radio apps keep their window frames", "Windowed")
                        ]
                        currentIndex: kcm.tabletApps
                        onActivated: index => kcm.tabletApps = index
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Dock in tablet mode")
                        model: [
                            i18nc("@option:radio the dock hides while an app is open", "Hide over apps"),
                            i18nc("@option:radio", "Always show")
                        ]
                        currentIndex: kcm.tabletDock
                        note: kcm.tabletDock === 0 ? i18nc("@info", "Swipe up from the bottom edge to bring it back.") : ""
                        onActivated: index => kcm.tabletDock = index
                    }
                    ChoiceRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "On-screen keyboard")
                        model: [
                            i18nc("@option:radio on-screen keyboard", "Tablet mode"),
                            i18nc("@option:radio on-screen keyboard after a touch", "On touch"),
                            i18nc("@option:radio on-screen keyboard", "Never")
                        ]
                        currentIndex: kcm.keyboardPolicy
                        enabled: kcm.quickSettingsAvailable && !kcm.shellLoading
                        note: root.shellNote(kcm.quickSettingsAvailable, i18nc("@info", "Plasma Fusion quick settings are not in a panel."))
                        onActivated: index => kcm.keyboardPolicy = index
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Swipe from the left edge opens the launcher")
                        checked: kcm.edgeLeft
                        onToggleRequested: kcm.edgeLeft = !kcm.edgeLeft
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@option:check", "Swipe from the right edge opens quick settings")
                        checked: kcm.edgeRight
                        onToggleRequested: kcm.edgeRight = !kcm.edgeRight
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check line at the bottom over full-screen apps", "Home indicator")
                        checked: kcm.homeIndicator
                        enabled: kcm.dockAvailable && !kcm.shellLoading
                        note: root.shellNote(kcm.dockAvailable, i18nc("@info", "The Plasma Fusion dock is not in a panel."))
                        onToggleRequested: kcm.homeIndicator = !kcm.homeIndicator
                    }
                }
            }

            // ---------- Touchpad gestures (board Gestures.dc.html) ----------
            ColumnLayout {
                visible: root.currentSection === 2
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                SectionTitle {
                    text: i18nc("@title:group", "Touchpad gestures")
                    pal: fusionPalette
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Swipe up with three fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gestureSwipeUp
                        onActivated: index => kcm.gestureSwipeUp = index
                    }
                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Swipe down with three fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gestureSwipeDown
                        note: kcm.gestureUpDownShared
                            ? i18nc("@info", "With more than one row of desktops, KWin also switches desktops with three fingers up and down: both happen.")
                            : ""
                        onActivated: index => kcm.gestureSwipeDown = index
                    }
                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Swipe left with three fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gestureSwipeLeft
                        onActivated: index => kcm.gestureSwipeLeft = index
                    }
                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Swipe right with three fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gestureSwipeRight
                        note: kcm.gestureSidewaysShared
                            ? i18nc("@info", "With more than one column of desktops, KWin also switches desktops with three fingers left and right: both happen.")
                            : ""
                        onActivated: index => kcm.gestureSwipeRight = index
                    }
                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Pinch in with four fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gesturePinchIn
                        onActivated: index => kcm.gesturePinchIn = index
                    }
                    DropDownRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label touchpad gesture", "Spread out with four fingers")
                        model: root.gestureActions
                        currentIndex: kcm.gesturePinchOut
                        onActivated: index => kcm.gesturePinchOut = index
                    }
                    ToggleRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@option:check virtual desktops", "Keep desktops in one row")
                        note: i18nc("@info", "Three fingers up and down then stay yours with several desktops; left and right switch them.")
                        checked: kcm.desktopsInOneRow
                        onToggleRequested: kcm.desktopsInOneRow = !kcm.desktopsInOneRow
                    }
                }
                // The snap script does the gestures; KWin's Scripts page turns it off.
                Text {
                    objectName: "snapScriptOffNote"
                    Layout.fillWidth: true
                    visible: !kcm.snapScriptOn
                    wrapMode: Text.WordWrap
                    text: i18nc("@info", "These gestures do nothing while the Plasma Fusion Snap Layouts script is off: it is in Window Management > KWin Scripts.")
                    font.family: fusionPalette.family
                    font.pointSize: 8.625 * fusionPalette.m.ts // 11.5 px
                    color: fusionPalette.section
                }
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: i18nc("@info", "Four-finger swipes are KWin's own: up opens Overview, down the grid of desktops, left and right switch desktops.")
                    font.family: fusionPalette.family
                    font.pointSize: 8.625 * fusionPalette.m.ts // 11.5 px
                    color: fusionPalette.section
                }
            }

            // ---------- Start over ----------
            ColumnLayout {
                visible: root.currentSection === 4
                enabled: visible
                spacing: 10
                Layout.fillWidth: true

                RowLayout {
                    Layout.fillWidth: true
                    SectionTitle {
                        text: i18nc("@title:group", "Start over")
                        pal: fusionPalette
                    }
                    Item {
                        Layout.fillWidth: true
                    }
                    QQC2.BusyIndicator {
                        visible: kcm.busy
                        running: kcm.busy
                        Layout.preferredHeight: fusionPalette.m.px(16)
                        Layout.preferredWidth: fusionPalette.m.px(16)
                    }
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: true

                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Export my settings")
                        description: !kcm.shellRunning ? i18nc("@info", "The Plasma desktop is not running.")
                            : !kcm.settingsFileAvailable ? i18nc("@info", "The Plasma Fusion Global Theme is not installed.")
                            : kcm.needsSave ? i18nc("@info", "Changes not applied yet are not saved in the file.")
                            : i18nc("@info", "Save this page's settings and your top bar, dock and widgets in a file, for another computer or for later.")
                        buttonText: i18nc("@action:button", "Export…")
                        buttonIcon: "document-export"
                        enabled: kcm.shellRunning && kcm.settingsFileAvailable && !kcm.busy
                        onTriggered: exportFileDialog.open()
                    }
                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Export for sharing")
                        description: !kcm.shellRunning ? i18nc("@info", "The Plasma desktop is not running.")
                            : !kcm.settingsFileAvailable ? i18nc("@info", "The Plasma Fusion Global Theme is not installed.")
                            : kcm.needsSave ? i18nc("@info", "Changes not applied yet are not saved in the file.")
                            : i18nc("@info", "A copy to give to someone else, without your clipboard snippets and Workspace Sets unless you add them. See what goes in before you save it.")
                        buttonText: i18nc("@action:button", "Preview…")
                        buttonIcon: "document-share"
                        enabled: kcm.shellRunning && kcm.settingsFileAvailable && !kcm.busy
                        onTriggered: {
                            // A new preview is not choosing a file, even when the last one's Save
                            // Copy… was cut short before that preview had closed.
                            sharingDialog.choosingFile = false;
                            if (kcm.previewSharingExport()) {
                                sharingDialog.open();
                            }
                        }
                    }
                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Import settings")
                        description: !kcm.shellRunning ? i18nc("@info", "The Plasma desktop is not running.")
                            : !kcm.settingsFileAvailable ? i18nc("@info", "The Plasma Fusion Global Theme is not installed.")
                            : i18nc("@info", "Use the settings, top bar, dock and widgets saved in a settings file.")
                        buttonText: i18nc("@action:button", "Import…")
                        buttonIcon: "document-import"
                        enabled: kcm.shellRunning && kcm.settingsFileAvailable && !kcm.busy
                        onTriggered: importFileDialog.open()
                    }
                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        text: i18nc("@label", "Restore my previous desktop")
                        description: kcm.previousDesktopAvailable
                            ? i18nc("@info", "The look you had before Plasma Fusion. Panels and desktop widgets stay as they are.")
                            : i18nc("@info", "No look from before Plasma Fusion was saved on this computer.")
                        buttonText: i18nc("@action:button", "Restore…")
                        buttonIcon: "edit-undo"
                        enabled: kcm.previousDesktopAvailable && !kcm.busy
                        onTriggered: restoreDialog.open()
                    }
                    ActionRow {
                        Layout.fillWidth: true
                        pal: fusionPalette
                        last: true
                        text: i18nc("@label", "Reset Fusion layout")
                        description: !kcm.shellRunning ? i18nc("@info", "The Plasma desktop is not running.")
                            : !kcm.fusionLookAndFeel ? i18nc("@info", "Choose Light, Dark or Follow sunset first.")
                            : i18nc("@info", "Rebuild the top bar, dock and desktop cards as Plasma Fusion sets them up.")
                        buttonText: i18nc("@action:button", "Reset…")
                        buttonIcon: "view-refresh"
                        enabled: kcm.shellRunning && kcm.fusionLookAndFeel && !kcm.busy
                        onTriggered: resetDialog.open()
                    }
                }
            }
        }
    }

    Kirigami.PromptDialog {
        id: restoreDialog
        title: i18nc("@title:window", "Restore Your Previous Desktop?")
        subtitle: i18nc("@info",
                        "The colors, icons, fonts, cursor, Plasma style and window decoration you had before Plasma Fusion come back. "
                        + "Panels and desktop widgets stay as they are; to restore panels, desktop widgets, shortcuts and workspaces too, "
                        + "run plasma-fusion restore in a terminal. Plasma Fusion's lock screen, title bars and window tools switch off "
                        + "at your next login. Choosing Light or Dark here brings Plasma Fusion back.")
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: i18nc("@action:button", "Restore")
                icon.name: "edit-undo"
                onTriggered: {
                    restoreDialog.close();
                    kcm.restorePreviousDesktop();
                }
            }
        ]
    }

    // The settings file (kcm.h): a file in Documents by default; an import names the file it
    // will use before it asks.
    QtDialogs.FileDialog {
        id: exportFileDialog
        title: i18nc("@title:window", "Export Your Settings")
        fileMode: QtDialogs.FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [i18nc("@item:inlistbox file type", "Plasma Fusion settings (*.json)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        selectedFile: currentFolder + "/plasma-fusion-settings.json"
        onAccepted: kcm.exportSettings(selectedFile.toString())
    }

    // Export for sharing (kcm.h): what the module read once, as counts, and the two choices. The
    // copy is saved only through the file picker; closing the preview any other way, or cancelling
    // the picker, drops what was read.
    Kirigami.Dialog {
        id: sharingDialog
        objectName: "sharingDialog"
        property bool choosingFile: false
        readonly property var setsRow: kcm.sharingSections.find(row => row.section === "workspace-sets") ?? null
        readonly property var snippetsRow: kcm.sharingSections.find(row => row.section === "snippets") ?? null
        title: i18nc("@title:window", "Export for Sharing")
        // Wide enough for the counts, narrow enough that the notes wrap into short lines.
        preferredWidth: Kirigami.Units.gridUnit * 26
        maximumWidth: Kirigami.Units.gridUnit * 30
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: i18nc("@action:button", "Save Copy…")
                icon.name: "document-save"
                enabled: kcm.sharingSections.length > 0 && kcm.sharingProblem === ""
                onTriggered: {
                    sharingDialog.choosingFile = true;
                    sharingDialog.close();
                    sharingFileDialog.open();
                }
            }
        ]
        // The keyboard starts at the first choice; Tab then reaches Save Copy… and Cancel.
        onOpened: {
            const first = [includeSnippetsBox, includeSetsBox].find(box => box.visible && box.enabled);
            if (first) {
                first.forceActiveFocus(Qt.TabFocusReason);
            }
        }
        onClosed: {
            if (!choosingFile) {
                kcm.cancelSharingExport();
            }
            choosingFile = false;
        }

        ColumnLayout {
            spacing: Kirigami.Units.largeSpacing

            QQC2.Label {
                objectName: "sharingIntro"
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                // The module sends nothing itself, but a folder that syncs or is on the network can.
                text: i18nc("@info", "The copy holds these settings, read just now. Save Copy… writes it to a local file, which a synced or network folder can share.")
            }
            // Two columns of labels, so that the counts line up. A screen reader walks the items in
            // the order they were made, every section name and then every count, so each row is
            // read once through its section's label and the count's label is left out.
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: Kirigami.Units.largeSpacing * 2
                rowSpacing: Kirigami.Units.smallSpacing

                Repeater {
                    model: kcm.sharingSections
                    QQC2.Label {
                        required property var modelData
                        required property int index
                        objectName: "sharingSectionLabel"
                        Layout.row: index
                        Layout.column: 0
                        Layout.alignment: Qt.AlignTop
                        text: modelData.label
                        Accessible.name: i18nc("@info:accessible %1 section of the settings file, %2 what the copy holds of it", "%1: %2",
                                               modelData.label, modelData.summary)
                    }
                }
                Repeater {
                    model: kcm.sharingSections
                    QQC2.Label {
                        required property var modelData
                        required property int index
                        objectName: "sharingSectionSummary"
                        Layout.row: index
                        Layout.column: 1
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: modelData.summary
                        Accessible.ignored: true
                    }
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                QQC2.CheckBox {
                    id: includeSnippetsBox
                    objectName: "sharingIncludeSnippets"
                    Layout.fillWidth: true
                    visible: sharingDialog.snippetsRow !== null
                    text: i18nc("@option:check", "Include my clipboard snippets")
                    checked: kcm.sharingIncludeSnippets
                    onToggled: kcm.sharingIncludeSnippets = checked
                }
                QQC2.CheckBox {
                    id: includeSetsBox
                    objectName: "sharingIncludeWorkspaceSets"
                    Layout.fillWidth: true
                    enabled: sharingDialog.setsRow !== null && sharingDialog.setsRow.readable
                    text: i18nc("@option:check", "Include my Workspace Sets")
                    checked: kcm.sharingIncludeWorkspaceSets
                    onToggled: kcm.sharingIncludeWorkspaceSets = checked
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.gridUnit + Kirigami.Units.smallSpacing
                    wrapMode: Text.WordWrap
                    text: i18nc("@info", "Without them, the pins, Quick Keys and fallbacks that open a set are left out too.")
                }
            }
            Kirigami.InlineMessage {
                objectName: "sharingProblem"
                Layout.fillWidth: true
                type: Kirigami.MessageType.Error
                visible: kcm.sharingProblem !== ""
                text: kcm.sharingProblem
            }
            QQC2.Label {
                objectName: "sharingWarning"
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: i18nc("@info", "Other widget settings go in as they are and can hold personal details, such as pinned files and folders or Quick Key labels. Read the file before you share it.")
            }
        }
    }

    QtDialogs.FileDialog {
        id: sharingFileDialog
        objectName: "sharingFileDialog"
        title: i18nc("@title:window", "Save the Copy for Sharing")
        fileMode: QtDialogs.FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [i18nc("@item:inlistbox file type", "Plasma Fusion settings (*.json)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        selectedFile: currentFolder + "/plasma-fusion-settings-for-sharing.json"
        onAccepted: kcm.exportForSharing(selectedFile.toString())
        onRejected: kcm.cancelSharingExport()
    }

    QtDialogs.FileDialog {
        id: importFileDialog
        title: i18nc("@title:window", "Import Settings")
        fileMode: QtDialogs.FileDialog.OpenFile
        nameFilters: [i18nc("@item:inlistbox file type", "Plasma Fusion settings (*.json)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            importDialog.file = selectedFile;
            importDialog.open();
        }
    }

    Kirigami.PromptDialog {
        id: importDialog
        property url file
        title: i18nc("@title:window", "Import These Settings?")
        subtitle: i18nc("@info %1 file name",
                        "The settings on this page, the top bar, the dock and their widgets from %1 take the place of yours. Desktop "
                        + "widgets and the files on your desktop stay as they are. Panels of screens this computer does not have, and "
                        + "widgets that are not installed here, are left out.",
                        decodeURIComponent(file.toString().split("/").pop()))
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: i18nc("@action:button", "Import")
                icon.name: "document-import"
                onTriggered: {
                    importDialog.close();
                    kcm.importSettings(importDialog.file.toString());
                }
            }
        ]
    }

    Kirigami.PromptDialog {
        id: resetDialog
        title: i18nc("@title:window", "Reset the Plasma Fusion Layout?")
        subtitle: i18nc("@info",
                        "The top bar, dock and desktop cards are rebuilt as Plasma Fusion sets them up. Pinned apps, widget settings and "
                        + "desktop icon positions go back to their defaults; your files stay where they are. The widgets keep their keyboard "
                        + "shortcuts.")
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: i18nc("@action:button", "Reset Layout")
                icon.name: "view-refresh"
                onTriggered: {
                    resetDialog.close();
                    kcm.resetLayout();
                }
            }
        ]
    }

    // Fitting a video is the one thing the wallpaper's own settings page cannot do (QML cannot start
    // a process), so it lives here, next to the other actions.
    QtDialogs.FileDialog {
        id: videoPicker
        title: i18nc("@title:window", "Choose a video")
        nameFilters: [i18nc("@item:inlistbox", "Videos") + " (*.mp4 *.webm *.mkv *.mov *.avi)"]
        onAccepted: kcm.fitWallpaperVideo(String(selectedFile))
    }
}
