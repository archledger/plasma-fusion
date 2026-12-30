// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.clock

import "components"
import "components/Icons.js" as Icons
import "../code/tiles.js" as Tiles

// Main page of the pop-up (Quick Settings board): battery chip and header
// buttons, volume and brightness sliders, the tiles and the media card. In tablet posture
// (TABLET 4.6) the header is 44 px, a tablet row (rotation lock, keyboard, full-screen apps, pen)
// follows it, the sliders are 44 px bars and a Tablet mode tile joins the tiles; phone and
// clipboard get rows here when the top bar has no room for them.
// Text, the rows and chips that hold it and the gaps between them follow the user's text size
// (`metrics`); the round icon buttons, sliders and the album art keep their board sizes.
// The pencil (in the header; in the tablet row in tablet posture, where the header has no room)
// switches the tiles into edit mode: move, remove and add back tiles (section "Editable tiles" in
// docs/parts/shell-quicksettings.md).
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics

    signal openPage(string name, Item opener)

    readonly property Item firstFocusItem: editButton.visible ? editButton : screenshotButton
    readonly property alias wifiDetails: wifiTile.detailsButton
    readonly property alias bluetoothDetails: bluetoothTile.detailsButton
    readonly property alias audioDetails: audioChevron
    readonly property Item quietReturnTarget: dndTile.visible ? dndTile.detailsButton : firstFocusItem
    readonly property var quiet: backend.quietSession ?? null
    readonly property bool hasQuietSession: !!quiet && (quiet.active || quiet.paused)
    // A request kept from a failure stays reachable until it is returned.
    readonly property bool quietKept: !!quiet && !hasQuietSession && !!quiet.kept

    readonly property bool tablet: pal.tablet
    // The header's buttons keep their 34 px in laptop posture also after a touch (Kirigami's
    // transient touch input makes every IconButton a 44 px target): the battery chip and six
    // 44 px buttons do not fit the laptop card's 329 px, so the card widened, the Power button
    // lay outside it and the right column of tiles was cut. Tablet posture draws them at 44 px
    // in its wider card, with the pencil in the tablet row.
    readonly property real headerHitSize: tablet ? 44 : 0
    readonly property var tabletPolicy: backend.tabletPolicy
    // The Do Not Disturb durations are shown (the tile's chevron), as of dndChoicesNow (ms): the time
    // they open at, moved on with the wall clock's minutes while they stay open, so "this evening"
    // goes at 20:00 and "Monday" follows the day. They close with the sheet and on another page.
    property bool dndChoicesOpen: false
    property double dndChoicesNow: Date.now()
    onDndChoicesOpenChanged: dndChoicesNow = Date.now()
    Loader {
        // Out of the column's layout (it holds no item).
        visible: false
        active: page.dndChoicesOpen
        sourceComponent: Clock {
            onDateTimeChanged: page.dndChoicesNow = Date.now()
        }
    }
    property bool chargeChoicesOpen: false
    property bool tabletModeChoicesOpen: false

    spacing: metrics.px(14)

    // Escape ends edit mode before it goes back or closes the sheet.
    Keys.onEscapePressed: event => {
        if (editing) {
            setEditing(false, true);
        } else {
            event.accepted = false;
        }
    }

    // ---------------------------------------------------------------- header row
    ColumnLayout {
        id: headerSection
        Layout.fillWidth: true
        spacing: page.metrics.px(4)

        RowLayout {
            id: headerRow
            Layout.fillWidth: true
            Layout.preferredHeight: page.tablet ? Math.max(44, page.metrics.px(34)) : Math.max(34, page.metrics.px(34))
            spacing: 0

            Rectangle {
                id: batteryChip
                objectName: "batteryChip"
                readonly property string wattsText: typeof page.backend.battery.wattsText === "string"
                    ? page.backend.battery.wattsText : ""
                TextMetrics {
                    id: batteryPercentMetrics
                    font: batteryPercentLabel.font
                    text: batteryPercentLabel.text
                }
                TextMetrics {
                    id: batteryWattsMetrics
                    font: batteryWattsLabel.font
                    text: batteryChip.wattsText
                }
                readonly property real baseChipWidth: page.metrics.px(18) + page.metrics.px(6)
                    + Math.ceil(batteryPercentMetrics.advanceWidth) + page.metrics.px(18) + 2
                readonly property real expandedChipWidth: baseChipWidth + page.metrics.px(6)
                    + Math.ceil(batteryWattsMetrics.advanceWidth) + 2
                readonly property bool showInlineWatts: wattsText !== ""
                    && (headerRow.width - headerButtons.implicitWidth - (page.tablet ? 12 : 4)) >= expandedChipWidth + 4
                visible: page.backend.battery.present
                Layout.preferredHeight: page.tablet ? Math.max(44, page.metrics.px(34)) : page.metrics.px(34)
                Layout.preferredWidth: chipRow.implicitWidth + page.metrics.px(18)
                radius: height / 2
                border.width: page.metrics.hairline
                border.color: page.pal.borderSubtle
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: chipHover.hovered ? page.pal.buttonHoverTop : page.pal.buttonRestTop
                        Behavior on color {
                            enabled: page.pal.motion.animate
                            ColorAnimation { duration: page.pal.motion.hover }
                        }
                    }
                    GradientStop {
                        position: 1.0
                        color: chipHover.hovered ? page.pal.buttonHoverBottom : page.pal.buttonRestBottom
                        Behavior on color {
                            enabled: page.pal.motion.animate
                            ColorAnimation { duration: page.pal.motion.hover }
                        }
                    }
                }
                FusionSpecularRim {
                    objectName: "battery-chip-rim"
                    anchors.fill: parent
                    radius: parent.radius
                    inset: parent.border.width
                    color: page.pal.rimColor(page.pal.controlRimAlpha)
                }
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button %1 battery charge", "Battery %1%, power settings", page.backend.battery.percent)
                Accessible.description: batteryTelemetryCaption.fullLine
                Accessible.onPressAction: page.backend.battery.openSettings()

                Row {
                    id: chipRow
                    anchors.centerIn: parent
                    spacing: page.metrics.px(6)
                    BatteryGlyph {
                        anchors.verticalCenter: parent.verticalCenter
                        pal: page.pal
                        size: page.metrics.px(18)
                        percent: page.backend.battery.percent
                        charging: page.backend.battery.charging
                    }
                    FText {
                        id: batteryPercentLabel
                        anchors.verticalCenter: parent.verticalCenter
                        pal: page.pal
                        metrics: page.metrics
                        text: i18nc("@info battery charge", "%1%", page.backend.battery.percent)
                        font.weight: Font.ExtraBold
                        font.features: { "tnum": 1 }
                    }
                    FText {
                        id: batteryWattsLabel
                        objectName: "battery-chip-watts"
                        visible: batteryChip.showInlineWatts
                        anchors.verticalCenter: parent.verticalCenter
                        pal: page.pal
                        metrics: page.metrics
                        text: batteryChip.wattsText
                        color: page.pal.secondary
                        px: 11.5
                        font.weight: Font.Bold
                        font.features: { "tnum": 1 }
                    }
                }
                HoverHandler {
                    id: chipHover
                }
                TapHandler {
                    onTapped: page.backend.battery.openSettings()
                }
                PlasmaCore.ToolTipArea {
                    objectName: "battery-chip-tooltip"
                    anchors.fill: parent
                    location: PlasmaCore.Types.Floating
                    textFormat: Text.PlainText
                    mainText: i18nc("@info:tooltip", "Battery %1%", page.backend.battery.percent)
                    subText: {
                        const b = page.backend.battery;
                        const lines = [];
                        if (b.charging) {
                            lines.push(i18nc("@info:tooltip", "Charging"));
                        } else if (b.full) {
                            lines.push(i18nc("@info:tooltip", "Fully charged"));
                        } else if (b.pluggedIn) {
                            lines.push(i18nc("@info:tooltip", "Plugged in, not charging"));
                        } else if (b.remainingMsec > 0) {
                            const minutes = Math.round(b.remainingMsec / 60000);
                            lines.push(i18nc("@info:tooltip %1 hours %2 minutes", "About %1 h %2 min left",
                                             Math.floor(minutes / 60), minutes % 60));
                        }
                        const telemetry = batteryTelemetryCaption.fullLine.trim();
                        if (telemetry !== "") {
                            lines.push(telemetry);
                        }
                        return lines.join("\n");
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.minimumWidth: batteryChip.visible ? (page.tablet ? 12 : 4) : 0
            }

            Row {
                id: headerButtons
                spacing: page.tablet ? 12 : 5

                IconButton {
                    id: editButton
                    objectName: "editTilesButton"
                    visible: !tabletRow.visible
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.editTiles
                    toggleOn: page.editing
                    text: i18nc("@action:button", "Edit the tiles")
                    Accessible.role: Accessible.CheckBox
                    Accessible.checkable: true
                    Accessible.checked: toggleOn
                    onClicked: page.setEditing(!page.editing, false)
                }
                IconButton {
                    id: screenshotButton
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.screenshot
                    text: i18nc("@action:button", "Take a screenshot")
                    onClicked: page.backend.session.screenshot()
                }
                IconButton {
                    objectName: "copyTextButton"
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.copyText
                    text: i18nc("@action:button", "Copy text from the screen")
                    onClicked: page.backend.session.copyText()
                }
                IconButton {
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.settings
                    text: i18nc("@action:button", "System Settings")
                    onClicked: page.backend.session.openSystemSettings()
                }
                IconButton {
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.lock
                    text: i18nc("@action:button", "Lock the screen")
                    enabled: page.backend.session.canLock
                    onClicked: page.backend.session.lock()
                }
                IconButton {
                    pal: page.pal
                    size: page.tablet ? 44 : 34
                    hitSize: page.headerHitSize
                    iconPath: Icons.power
                    text: i18nc("@action:button", "Shut down, restart or log out…")
                    onClicked: page.backend.session.leave()
                }
            }
        }

        FText {
            id: batteryTelemetryCaption
            objectName: "battery-telemetry-line"
            readonly property string fullLine: typeof page.backend.battery.telemetryLine === "string"
                ? page.backend.battery.telemetryLine : ""
            readonly property string secondaryLine: typeof page.backend.battery.healthAndCyclesLine === "string"
                ? page.backend.battery.healthAndCyclesLine : ""
            readonly property string shownText: batteryChip.showInlineWatts ? secondaryLine : fullLine
            Layout.fillWidth: true
            Layout.leftMargin: page.metrics.px(4)
            visible: page.backend.battery.present && shownText !== ""
            pal: page.pal
            metrics: page.metrics
            text: shownText
            color: page.pal.secondary
            px: 11.5
            elide: Text.ElideRight
            font.features: { "tnum": 1 }
        }
    }

    // ---------------------------------------------------------------- tablet row
    // 44 px round toggles, 12 apart (TABLET 4.6; gesture lock TABLET2 G1); the label shows on a long press.
    Row {
        id: tabletRow
        Layout.fillWidth: true
        visible: page.tablet && page.tabletPolicy !== null
        spacing: 12

        IconButton {
            id: rotationToggle
            objectName: "tabletRow-rotation"
            pal: page.pal
            size: 44
            iconPath: Icons.rotate
            toggleOn: page.tabletPolicy ? page.tabletPolicy.rotationLocked : false
            text: toggleOn ? i18nc("@action:button", "Rotation locked") : i18nc("@action:button", "Rotation lock")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: toggleOn
            onClicked: page.tabletPolicy.setRotationLocked(!toggleOn)

            // The lock badge while locked (owner decision T17).
            Rectangle {
                visible: rotationToggle.toggleOn
                x: parent.width - width - 2
                y: 2
                width: 16
                height: 16
                radius: 8
                color: page.pal.accentText
                LineIcon {
                    anchors.centerIn: parent
                    size: 11
                    path: Icons.lock
                    color: page.pal.accent
                }
            }
        }
        IconButton {
            objectName: "tabletRow-keyboard"
            visible: page.tabletPolicy ? page.tabletPolicy.oskCanToggle : false
            pal: page.pal
            size: 44
            iconPath: Icons.keyboard
            toggleOn: page.tabletPolicy ? page.tabletPolicy.oskVisible : false
            text: toggleOn ? i18nc("@action:button", "Hide the keyboard") : i18nc("@action:button", "Show the keyboard")
            onClicked: page.tabletPolicy.toggleOsk()
        }
        IconButton {
            objectName: "tabletRow-fullscreen"
            pal: page.pal
            size: 44
            iconPath: Icons.fullscreen
            toggleOn: page.tabletPolicy ? page.tabletPolicy.windowMode === "fullscreen" : true
            text: i18nc("@action:button", "Full-screen apps")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: toggleOn
            onClicked: page.tabletPolicy.setWindowMode(toggleOn ? "windowed" : "fullscreen")
        }
        IconButton {
            id: gestureToggle
            objectName: "tabletRow-gestures"
            pal: page.pal
            size: 44
            iconPath: Icons.swipeUp
            toggleOn: page.tabletPolicy ? page.tabletPolicy.gestureLocked : false
            text: toggleOn ? i18nc("@action:button", "Gestures locked: swipe twice") : i18nc("@action:button", "Gesture lock")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: toggleOn
            onClicked: page.tabletPolicy.setGestureLocked(!toggleOn)

            Rectangle {
                visible: gestureToggle.toggleOn
                x: parent.width - width - 2
                y: 2
                width: 16
                height: 16
                radius: 8
                color: page.pal.accentText
                LineIcon {
                    anchors.centerIn: parent
                    size: 11
                    path: Icons.lock
                    color: page.pal.accent
                }
            }
        }
        IconButton {
            objectName: "tabletRow-pen"
            visible: page.backend.penPresent
            pal: page.pal
            size: 44
            iconPath: Icons.pen
            text: i18nc("@action:button", "Pen menu")
            onClicked: page.backend.penRequested()
        }
        IconButton {
            id: tabletEditButton
            objectName: "tabletRow-edit"
            pal: page.pal
            size: 44
            iconPath: Icons.editTiles
            toggleOn: page.editing
            text: i18nc("@action:button", "Edit the tiles")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: toggleOn
            onClicked: page.setEditing(!page.editing, false)
        }
    }

    // ---------------------------------------------------------------- sliders
    ColumnLayout {
        Layout.fillWidth: true
        spacing: page.tablet ? 12 : 10
        visible: page.backend.audio.available || page.backend.audio.inputAvailable || page.backend.display.brightnessAvailable
                 || page.backend.display.keyboardAvailable

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: page.pal.touch ? 44 : 28
            spacing: 12
            visible: page.backend.audio.available

            IconButton {
                id: muteButton
                pal: page.pal
                size: 28
                fill: "transparent"
                hoverFill: "transparent"
                pressFill: "transparent"
                iconSize: 18
                iconPath: ""
                text: page.backend.audio.muted ? i18nc("@action:button", "Unmute") : i18nc("@action:button", "Mute")
                onClicked: page.backend.audio.toggleMute()
                Layout.preferredWidth: page.pal.touch ? 44 : 18
                Layout.preferredHeight: page.pal.touch ? 44 : 28

                VolumeGlyph {
                    anchors.centerIn: parent
                    pal: page.pal
                    size: 18
                    baseColor: page.pal.controlText
                    volume: page.backend.audio.volume
                    muted: page.backend.audio.muted
                }
            }
            FusionSlider {
                id: volumeSlider
                Layout.fillWidth: true
                pal: page.pal
                dimmed: page.backend.audio.muted
                Accessible.name: i18nc("@label:slider", "Volume")
                to: page.backend.audio.maximum
                value: Math.min(to, page.backend.audio.volume)
                // A wheel or key step goes from the real volume, which can be beyond the slider's end
                // (raised elsewhere above the limit): 140 % steps down to 135 %, and a run of quick
                // steps keeps counting from it rather than from the slider's clamped value.
                onMoved: page.backend.audio.setVolume(lastStep !== 0 ? page.backend.audio.volume + lastStep : value)
                onDraggingChanged: {
                    if (!dragging) {
                        value = Qt.binding(() => Math.min(to, page.backend.audio.volume));
                    }
                }
                PlasmaCore.ToolTipArea {
                    anchors.fill: parent
                    location: PlasmaCore.Types.Floating
                    mainText: page.backend.audio.deviceName
                    subText: page.backend.audio.muted ? i18nc("@info:tooltip", "Muted")
                                                      : i18nc("@info:tooltip", "%1%", Math.round(page.backend.audio.volume * 100))
                }
            }
            IconButton {
                id: audioChevron
                pal: page.pal
                size: page.pal.touch ? 32 : 28
                iconSize: 14
                iconPath: Icons.chevronRight
                text: i18nc("@action:button", "Choose audio output")
                onClicked: {
                    page.backend.audioPage = "output";
                    page.openPage("audio", audioChevron);
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: page.pal.touch ? 44 : 28
            spacing: 12
            visible: page.backend.audio.inputAvailable
            IconButton {
                pal: page.pal
                size: 28
                fill: "transparent"
                iconSize: 18
                iconPath: page.backend.audio.inputMuted ? Icons.microphone + Icons.slash : Icons.microphone
                text: page.backend.audio.inputMuted ? i18nc("@action:button", "Unmute microphone")
                                                    : i18nc("@action:button", "Mute microphone")
                Layout.preferredWidth: page.pal.touch ? 44 : 18
                Layout.preferredHeight: page.pal.touch ? 44 : 28
                onClicked: page.backend.audio.toggleInputMute()
            }
            FusionSlider {
                Layout.fillWidth: true
                pal: page.pal
                dimmed: page.backend.audio.inputMuted
                Accessible.name: i18nc("@label:slider", "Microphone volume")
                to: page.backend.audio.maximum
                value: page.backend.audio.inputVolume
                onMoved: page.backend.audio.setInputVolume(lastStep !== 0 ? page.backend.audio.inputVolume + lastStep : value)
                onDraggingChanged: if (!dragging) { value = Qt.binding(() => page.backend.audio.inputVolume); }
            }
            IconButton {
                id: inputChevron
                pal: page.pal
                size: page.pal.touch ? 32 : 28
                iconSize: 14
                iconPath: Icons.chevronRight
                text: i18nc("@action:button", "Choose microphone and application audio")
                onClicked: {
                    page.backend.audioPage = "input";
                    page.openPage("audio", inputChevron);
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: page.pal.touch ? 44 : 28
            spacing: 12
            visible: page.backend.display.brightnessAvailable

            Item {
                Layout.preferredWidth: page.pal.touch ? 44 : 18
                Layout.preferredHeight: 28
                LineIcon {
                    anchors.centerIn: parent
                    size: 18
                    path: Icons.brightness
                    color: page.pal.controlText
                }
            }
            FusionSlider {
                id: brightnessSlider
                Layout.fillWidth: true
                pal: page.pal
                from: 0.01
                Accessible.name: i18nc("@label:slider", "Screen brightness")
                value: page.backend.display.brightness
                onMoved: page.backend.display.setBrightness(value)
                onDraggingChanged: {
                    if (!dragging) {
                        value = Qt.binding(() => page.backend.display.brightness);
                    }
                }
            }
            IconButton {
                id: brightnessChevron
                visible: page.backend.display.more
                pal: page.pal
                size: page.pal.touch ? 32 : 28
                iconSize: 14
                iconPath: Icons.chevronRight
                text: i18nc("@action:button", "More brightness controls")
                onClicked: page.openPage("display", brightnessChevron)
            }
            Item {
                visible: !brightnessChevron.visible
                Layout.preferredWidth: audioChevron.implicitWidth
                Layout.preferredHeight: 28
            }
        }

        // A keyboard light and no display to dim (a desktop whose monitor has no DDC/CI): the
        // keyboard backlight's slider takes the brightness row's place.
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: page.pal.touch ? 44 : 28
            spacing: 12
            visible: !page.backend.display.brightnessAvailable && page.backend.display.keyboardAvailable

            Item {
                Layout.preferredWidth: page.pal.touch ? 44 : 18
                Layout.preferredHeight: 28
                LineIcon {
                    anchors.centerIn: parent
                    size: 18
                    path: Icons.keyboard
                    color: page.pal.controlText
                }
            }
            FusionSlider {
                id: keyboardRowSlider
                Layout.fillWidth: true
                pal: page.pal
                from: 0
                to: Math.max(1, page.backend.display.keyboardMax)
                stepSize: 1
                snapMode: T.Slider.SnapAlways
                Accessible.name: i18nc("@label:slider", "Keyboard backlight")
                value: page.backend.display.keyboardValue
                onMoved: page.backend.display.setKeyboardBrightness(Math.round(value))
                onDraggingChanged: {
                    if (!dragging) {
                        value = Qt.binding(() => page.backend.display.keyboardValue);
                    }
                }
            }
            Item {
                Layout.preferredWidth: audioChevron.implicitWidth
                Layout.preferredHeight: 28
            }
        }
    }

    // ---------------------------------------------------------------- tiles
    // The order, hidden tiles and added opt-in tiles come from the widget's settings
    // (contents/code/tiles.js, the same in every quick settings widget); the tiles shown only when
    // they apply keep their conditions here: a hidden tile never shows, a shown one only while its
    // condition holds.
    property var tileConditions: ({
        "airplane": !!page.backend.net.airplaneAvailable,
        "vpn": page.backend.net.vpnCount > 0 || Boolean(page.backend.tailscale && page.backend.tailscale.available),
        "devices": page.backend.devices.count > 0,
        "hotspot": !!page.backend.net.wifiDevice,
        "chargelimit": !!page.backend.charge.present,
        "tabletmode": !!page.tabletPolicy,
        "accessibility": true,
        "osk": Boolean(page.backend.osk && page.backend.osk.available),
        "presentation": true,
        "precall": true
    })
    // Default-hidden opt-in tiles: always Accessibility and On-screen keyboard, plus Tablet mode on
    // non-convertibles while TabletMode is still "auto" (always addable in Edit Mode).
    readonly property var defaultHiddenTiles: {
        const list = Tiles.DEFAULT_HIDDEN.slice();
        if (!page.backend.tabletAvailable && (!page.tabletPolicy || page.tabletPolicy.tabletModeSetting === "auto")) {
            list.push("tabletmode");
        }
        return list;
    }
    readonly property var tileOrder: Tiles.merge(page.backend.tileOrder)
    readonly property var hiddenTiles: Tiles.known(page.backend.hiddenTiles)
    readonly property var addedTiles: Tiles.known(page.backend.addedTiles)
    readonly property var shownTiles: Tiles.shown(tileOrder, hiddenTiles, tileConditions, addedTiles, defaultHiddenTiles)
    // Opening an unrelated sheet should not launch the hidden tile's status helper.
    readonly property bool precallShown: backend.popupOpen && backend.page === "main" && shownTiles.includes("precall")
    onPrecallShownChanged: {
        if (precallShown && backend.precall) {
            backend.precall.refreshCameraStatus();
        }
    }
    // The edit mode's tray: hidden and default-hidden tiles that could show now.
    readonly property var trayTiles: Tiles.addable(tileOrder, hiddenTiles, tileConditions, addedTiles, defaultHiddenTiles)

    // ---- Edit mode. Every change is written at once (Done only leaves the mode), so closing the
    // sheet keeps it and the other screens' widgets follow; the mode ends when the sheet closes or
    // another page opens.
    property bool editing: false
    // While a tile is dragged: the shown tiles as they would be if it were let go now. A tile that
    // comes or goes meanwhile (a USB stick, the Wi-Fi radio) joins it at its place or leaves it.
    property var dragOrder: null
    onShownTilesChanged: {
        if (dragOrder) {
            dragOrder = Tiles.rebase(dragOrder, shownTiles);
        }
    }
    function setEditing(on: bool, fromKeyboard: bool): void {
        const keyboard = fromKeyboard || editButton.visualFocus || tabletEditButton.visualFocus || editDone.visualFocus;
        editing = on;
        dragOrder = null;
        dndChoicesOpen = false;
        chargeChoicesOpen = false;
        tabletModeChoicesOpen = false;
        if (!on) {
            // Back on the pencil, which stays where Done goes away.
            (tabletRow.visible ? tabletEditButton : editButton).forceActiveFocus(keyboard ? Qt.TabFocusReason : Qt.OtherFocusReason);
        }
    }
    Connections {
        target: page.backend
        function onPopupOpenChanged() {
            if (!page.backend.popupOpen) {
                page.editing = false;
                page.dndChoicesOpen = false;
                page.chargeChoicesOpen = false;
                page.tabletModeChoicesOpen = false;
            }
        }
        function onPageChanged() {
            if (page.backend.page !== "main") {
                page.editing = false;
                page.dndChoicesOpen = false;
                page.chargeChoicesOpen = false;
                page.tabletModeChoicesOpen = false;
            }
        }
    }
    // The order, hidden tiles and added opt-in tiles go to the widget's settings (main.qml). A hide
    // or an add back keeps the stored order as it is (empty stays the default order, which later
    // releases extend).
    function writeTiles(order: var, hidden: var, added: var): void {
        page.backend.tileLayoutRequested(Tiles.list(order), Tiles.list(hidden), Tiles.list(added));
    }
    function arrangeShown(next: var): void {
        if (!Tiles.same(next, shownTiles)) {
            writeTiles(Tiles.arrange(tileOrder, shownTiles, next), hiddenTiles, addedTiles);
        }
    }
    function hideTile(id: string): void {
        const at = shownTiles.indexOf(id);
        const hadFocus = tileById(id) !== null && tileById(id).editButton.activeFocus;
        const next = Tiles.setTileVisibility(hiddenTiles, addedTiles, id, false, defaultHiddenTiles);
        writeTiles(page.backend.tileOrder, next.hidden, next.added);
        if (hadFocus) {
            // The focus stays in the grid: the tile now in its place, else the one before, else the
            // tray's first tile.
            Qt.callLater(() => {
                const nextId = page.shownTiles[Math.min(at, page.shownTiles.length - 1)];
                const target = nextId ? page.tileById(nextId).editButton : (trayButtons.itemAt(0) ?? editDone);
                target.forceActiveFocus(Qt.TabFocusReason);
            });
        }
    }
    function showTile(id: string, fromKeyboard: bool): void {
        const next = Tiles.setTileVisibility(hiddenTiles, addedTiles, id, true, defaultHiddenTiles);
        writeTiles(page.backend.tileOrder, next.hidden, next.added);
        if (fromKeyboard) {
            Qt.callLater(() => {
                const tile = page.tileById(id);
                if (tile && tile.visible) {
                    tile.editButton.forceActiveFocus(Qt.TabFocusReason);
                }
            });
        }
    }
    function resetTiles(): void {
        writeTiles([], [], []);
    }
    function tileById(id: string): var {
        for (const child of tileGrid.children) {
            if (child.tileId === id) {
                return child;
            }
        }
        return null;
    }
    // A tile's keys in edit mode: Ctrl with an arrow key moves it a place (Left, Right) or a row
    // (Up, Down), with Home or End to the start or the end; without Ctrl they move the focus;
    // Delete or Backspace removes it. Left and Right follow a right-to-left layout.
    function tileKey(id: string, event: var): void {
        const at = shownTiles.indexOf(id);
        const mirrored = page.LayoutMirroring.enabled || Qt.application.layoutDirection === Qt.RightToLeft;
        let step = 0;
        switch (event.key) {
        case Qt.Key_Left:
            step = mirrored ? 1 : -1;
            break;
        case Qt.Key_Right:
            step = mirrored ? -1 : 1;
            break;
        case Qt.Key_Up:
            step = -tileGrid.columns;
            break;
        case Qt.Key_Down:
            step = tileGrid.columns;
            break;
        case Qt.Key_Home:
            step = -at;
            break;
        case Qt.Key_End:
            step = shownTiles.length - 1 - at;
            break;
        case Qt.Key_Delete:
        case Qt.Key_Backspace:
            hideTile(id);
            event.accepted = true;
            return;
        default:
            event.accepted = false;
            return;
        }
        event.accepted = true;
        if (at === -1 || step === 0) {
            return;
        }
        if (event.modifiers & Qt.ControlModifier) {
            arrangeShown(Tiles.moveBy(shownTiles, id, step));
        } else {
            const next = shownTiles[Math.max(0, Math.min(shownTiles.length - 1, at + step))];
            page.tileById(next).editButton.forceActiveFocus(Qt.TabFocusReason);
        }
    }

    // What the tiles ask of the page (Tile.qml): their cells, the edit mode and its actions.
    readonly property QtObject arrangement: QtObject {
        readonly property var slots: page.dragOrder ?? page.shownTiles
        readonly property bool editing: page.editing
        function hide(id: string): void {
            page.hideTile(id);
        }
        function keyPressed(id: string, event: var): void {
            page.tileKey(id, event);
        }
        function describe(id: string): string {
            return i18nc("@info:accessibility %1 place of the tile, %2 number of tiles",
                         "Place %1 of %2. Drag the tile or press Ctrl with an arrow key to move it, Delete to remove it.",
                         page.shownTiles.indexOf(id) + 1, page.shownTiles.length);
        }
        function dragStarted(id: string): void {
            page.dragOrder = page.shownTiles.slice();
        }
        // The dragged tile's centre in the grid (x, y) puts it in the cell under it.
        function dragMoved(id: string, x: real, y: real): void {
            const tile = page.tileById(id);
            if (!page.dragOrder || !tile) {
                return;
            }
            const slot = Tiles.slotAt(x, y, page.dragOrder.length, tileGrid.columns, tile.width, tile.height,
                                      tileGrid.columnSpacing, tileGrid.rowSpacing);
            if (slot >= 0 && page.dragOrder.indexOf(id) !== slot) {
                page.dragOrder = Tiles.moveTo(page.dragOrder, id, slot);
            }
        }
        function dragFinished(id: string): void {
            const next = page.dragOrder;
            page.dragOrder = null;
            if (next) {
                page.arrangeShown(next);
            }
        }
    }

    // The tiles' place among their siblings follows the order, so Tab, the arrow keys' neighbours
    // and screen readers go through them as they are shown (the grid places them by their cells).
    function restackTiles(): void {
        if (dragOrder) {
            return;
        }
        const focused = Array.from(tileGrid.children).find(c => c.tileId !== undefined && (c.editButton.activeFocus || c.mainButton.activeFocus
                                                                         || c.detailsButton.activeFocus)) ?? null;
        const focusItem = focused ? [focused.editButton, focused.mainButton, focused.detailsButton].find(i => i.activeFocus) : null;
        const reason = focusItem && focusItem.visualFocus ? Qt.TabFocusReason : Qt.OtherFocusReason;
        const tiles = tileOrder.map(id => tileById(id)).filter(t => t !== null);
        const inOrder = Array.from(tileGrid.children).filter(c => c.tileId !== undefined);
        if (tiles.every((t, i) => inOrder[i] === t)) {
            return;
        }
        for (const tile of tiles) {
            tile.parent = restackHolder;
            tile.parent = tileGrid;
        }
        if (focusItem) {
            // Back in the grid the item takes the focus again by itself, without the keyboard's
            // reason (no ring): it is handed over again with it.
            tileGrid.forceActiveFocus(reason);
            focusItem.forceActiveFocus(reason);
        }
    }
    onTileOrderChanged: Qt.callLater(restackTiles)
    onDragOrderChanged: Qt.callLater(restackTiles)
    Component.onCompleted: Qt.callLater(restackTiles)
    Item {
        id: restackHolder
        visible: false
        Layout.preferredWidth: 0
        Layout.preferredHeight: 0
    }

    GridLayout {
        id: tileGrid
        objectName: "tileGrid"
        Layout.fillWidth: true
        columns: 2
        rowSpacing: page.tablet ? 12 : page.metrics.px(10)
        columnSpacing: page.tablet ? 12 : page.metrics.px(10)
        uniformCellWidths: true

        Tile {
            id: wifiTile
            objectName: "tile-wifi"
            tileId: "wifi"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Wi‑Fi")
            subtitle: page.backend.net.subtitle
            iconPath: Icons.wifi
            checked: page.backend.net.checked
            available: page.backend.net.available && page.backend.net.wifiDevice
            // Without a Wi-Fi radio the page still has the VPN connections and, with a modem, the
            // airplane mode switch.
            hasDetails: page.backend.net.available
                        && (page.backend.net.wifiDevice || page.backend.net.vpnCount > 0 || page.backend.net.airplaneAvailable)
            detailsText: page.backend.net.wifiDevice ? i18nc("@action:button", "Show Wi‑Fi networks")
                       : page.backend.net.vpnCount > 0 ? i18nc("@action:button", "Show VPN connections")
                       : i18nc("@action:button", "Show network options")
            onToggled: {
                if (available) {
                    page.backend.net.toggle();
                } else {
                    page.backend.net.openSettings();
                }
            }
            onDetailsRequested: page.openPage("wifi", wifiTile.detailsButton)
        }
        Tile {
            id: bluetoothTile
            objectName: "tile-bluetooth"
            tileId: "bluetooth"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Bluetooth")
            subtitle: page.backend.bt.subtitle
            iconPath: Icons.bluetooth
            checked: page.backend.bt.checked
            available: page.backend.bt.available
            hasDetails: page.backend.bt.available
            detailsText: i18nc("@action:button", "Show Bluetooth devices")
            onToggled: {
                if (available) {
                    page.backend.bt.toggle();
                } else {
                    page.backend.bt.openSettings();
                }
            }
            onDetailsRequested: page.openPage("bluetooth", bluetoothTile.detailsButton)
        }
        Tile {
            objectName: "tile-nightlight"
            tileId: "nightlight"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Night light")
            subtitle: page.backend.night.subtitle
            iconPath: Icons.moon
            checked: page.backend.night.checked
            available: page.backend.night.available
            toolTip: page.backend.night.enabled ? i18nc("@info:tooltip", "Click to pause or resume Night Light")
                                                : i18nc("@info:tooltip", "Click to turn on Night Light")
            onToggled: page.backend.night.toggle()
        }
        Tile {
            id: dndTile
            objectName: "tile-dnd"
            tileId: "dnd"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Do not disturb")
            subtitle: page.backend.dnd.subtitle
            iconPath: Icons.bellOff
            checked: page.backend.dnd.active
            available: page.backend.dnd.available
            hasDetails: page.backend.dnd.available
            detailsText: i18nc("@action:button", "Do not disturb for a while")
            toolTip: page.backend.dnd.description
            onToggled: page.backend.dnd.toggle()
            onDetailsRequested: {
                page.chargeChoicesOpen = false;
                page.tabletModeChoicesOpen = false;
                page.dndChoicesOpen = !page.dndChoicesOpen;
                // From the keyboard, focus goes to the first choice (the choices open below the
                // whole grid, out of sight of the chevron's tab order).
                if (page.dndChoicesOpen && detailsButton.visualFocus) {
                    Qt.callLater(() => {
                        const first = dndChoiceButtons.itemAt(0);
                        if (first) {
                            first.forceActiveFocus(Qt.TabFocusReason);
                        }
                    });
                }
            }
        }
        // Power mode (P7): the body switches between Balanced and the last other profile, the
        // chevron opens the chooser (as the Wi-Fi and Bluetooth tiles: body acts, chevron lists).
        Tile {
            id: powerTile
            objectName: "tile-power"
            tileId: "power"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Power mode")
            subtitle: page.backend.profile.subtitle
            iconPath: Icons.gauge
            checked: page.backend.profile.checked
            available: page.backend.profile.available
            hasDetails: page.backend.profile.available
            detailsText: i18nc("@action:button", "Choose a power mode")
            toolTip: {
                const target = page.backend.profile.toggleTarget;
                const action = target === "" ? ""
                    : i18nc("@info:tooltip %1 power profile name", "Click to switch to %1", page.backend.profile.profileName(target));
                return [action, page.backend.profile.note].filter(t => t !== "").join("\n");
            }
            note: page.backend.profile.note
            onToggled: page.backend.profile.toggle()
            onDetailsRequested: page.openPage("profiles", powerTile.detailsButton)
        }
        Tile {
            objectName: "tile-darkstyle"
            tileId: "darkstyle"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Dark style")
            subtitle: page.backend.darkStyle.subtitle
            iconPath: Icons.contrast
            iconFillPath: Icons.contrastFill
            checked: page.backend.darkStyle.checked
            onToggled: page.backend.darkStyle.toggle()
        }
        Tile {
            objectName: "tile-keepawake"
            tileId: "keepawake"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Keep awake")
            subtitle: page.backend.keepAwake.subtitle
            iconPath: Icons.coffee
            checked: page.backend.keepAwake.active
            available: page.backend.keepAwake.available
            // Unavailable it cannot be pressed; in edit mode it can still be moved or removed.
            enabled: available || page.editing
            hasDetails: page.backend.keepAwake.available
            detailsText: i18nc("@action:button", "Keep awake options")
            toolTip: checked ? i18nc("@info:tooltip", "Click to resume automatic sleep and screen locking")
                             : i18nc("@info:tooltip", "Manually block sleep and screen locking")
            onToggled: page.backend.keepAwake.toggle()
            onDetailsRequested: page.openPage("power", keepAwakeTile.detailsButton)
            id: keepAwakeTile
        }
        // Airplane mode: fills row 4 beside Keep awake whenever a Wi-Fi or mobile radio exists;
        // delegates to Backend.net.setAirplaneMode() so radio state survives restarts and BlueZ
        // adapters restore cleanly.
        Tile {
            id: airplaneTile
            objectName: "tile-airplane"
            tileId: "airplane"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Airplane mode")
            subtitle: page.backend.net.airplaneSubtitle !== undefined
                ? page.backend.net.airplaneSubtitle
                : (page.backend.net.airplane ? i18nc("@info:status Airplane mode", "On")
                                             : i18nc("@info:status Airplane mode", "Off"))
            iconPath: Icons.airplane
            checked: page.backend.net.airplane
            available: page.backend.net.airplaneAvailable && !Boolean(page.backend.net.airplaneSwitching)
            enabled: available || page.editing
            toolTip: checked ? i18nc("@info:tooltip", "Click to turn radios back on")
                             : i18nc("@info:tooltip", "Turns off Wi‑Fi and Bluetooth")
            onToggled: page.backend.net.setAirplaneMode(!page.backend.net.airplane)
        }
        // VPN, WireGuard & Tailscale exit node: body quick-toggles the active or last-used NM VPN
        // (or clears an active Tailscale exit node); chevron opens the interactive VPN drawer.
        Tile {
            id: vpnTile
            objectName: "tile-vpn"
            tileId: "vpn"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "VPN")
            subtitle: {
                if (page.backend.net.vpnActive) {
                    return page.backend.net.vpnName || i18nc("@info:status VPN", "Connected");
                }
                if (page.backend.tailscale && page.backend.tailscale.activeExitNodeName) {
                    return page.backend.tailscale.activeExitNodeName;
                }
                return i18nc("@info:status VPN", "Off");
            }
            iconPath: Icons.shield
            checked: Boolean(page.backend.net.vpnActive)
                || Boolean(page.backend.tailscale && page.backend.tailscale.activeExitNodeId !== "")
            available: page.backend.net.vpnCount > 0 || Boolean(page.backend.tailscale && page.backend.tailscale.available)
            hasDetails: true
            detailsText: i18nc("@action:button", "Show VPN and Tailscale options")
            toolTip: checked ? i18nc("@info:tooltip", "Click to disconnect VPN")
                             : i18nc("@info:tooltip", "Click to connect last VPN or open VPN options")
            onToggled: {
                if (typeof page.backend.net.disconnectActiveVpn === "function") {
                    if (page.backend.net.disconnectActiveVpn()) {
                        return;
                    }
                } else if (page.backend.net.vpnActive && typeof page.backend.net.quickToggleVpn === "function") {
                    if (page.backend.net.quickToggleVpn()) {
                        return;
                    }
                }
                if (page.backend.tailscale && page.backend.tailscale.activeExitNodeId !== "") {
                    page.backend.tailscale.selectExitNode("");
                    return;
                }
                if (page.backend.net.vpnCount > 0 && typeof page.backend.net.quickToggleVpn === "function") {
                    if (page.backend.net.quickToggleVpn()) {
                        return;
                    }
                }
                page.openPage("vpn", vpnTile.mainButton);
            }
            onDetailsRequested: page.openPage("vpn", vpnTile.detailsButton)
        }
        // Disks & Devices (stock tray item): shown while a removable device is connected; accent
        // while one of them is mounted. The body and the chevron open the device list.
        Tile {
            id: devicesTile
            objectName: "tile-devices"
            tileId: "devices"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Disks & Devices")
            subtitle: page.backend.devices.subtitle
            iconPath: Icons.usbDrive
            checked: page.backend.devices.anyMounted
            hasDetails: true
            detailsText: i18nc("@action:button", "Show Disks & Devices")
            onToggled: page.openPage("devices", devicesTile.mainButton)
            onDetailsRequested: page.openPage("devices", devicesTile.detailsButton)
        }
        Tile {
            id: hotspotTile
            objectName: "tile-hotspot"
            tileId: "hotspot"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Wi‑Fi hotspot")
            subtitle: page.backend.net.hotspotSubtitle
            iconPath: Icons.wifi
            checked: page.backend.net.hotspotActive
            available: page.backend.net.hotspotReady
            hasDetails: true
            detailsText: i18nc("@action:button", "Hotspot and Wi‑Fi settings")
            toolTip: page.backend.net.hotspotHint
            // plasma-nm always has a password (it generates one); the Wi-Fi page shows it, and
            // the reason when the radio can't run a hotspot.
            onToggled: {
                if (available) {
                    page.backend.net.toggleHotspot();
                } else {
                    page.openPage("wifi", hotspotTile.mainButton);
                }
            }
            onDetailsRequested: page.openPage("wifi", hotspotTile.detailsButton)
        }
        // Battery charge limit (research D-desktop "Add"): a click turns the limit (80 % or the last
        // one picked) on or off; the chevron offers 80 %, 90 %, "Charge to 100 % once" (while
        // plugged in) and no limit. Shown where the system helper is installed and the battery has
        // a stop threshold (services/ChargeLimit.qml).
        Tile {
            objectName: "tile-chargelimit"
            tileId: "chargelimit"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Charge limit")
            subtitle: page.backend.charge.subtitle
            iconPath: Icons.batteryOutline
            checked: page.backend.charge.limited || page.backend.charge.fullOnce
            available: !page.backend.charge.busy && !page.backend.charge.managed
            hasDetails: !page.backend.charge.managed
            detailsText: i18nc("@action:button", "Charge limit choices")
            toolTip: page.backend.charge.managed
                     ? i18nc("@info:tooltip", "TLP sets the charge limit on this computer (/etc/tlp.conf, /etc/tlp.d)")
                     : i18nc("@info:tooltip", "Click to limit charging to keep the battery healthy")
            onToggled: page.backend.charge.toggle()
            onDetailsRequested: {
                page.dndChoicesOpen = false;
                page.tabletModeChoicesOpen = false;
                page.chargeChoicesOpen = !page.chargeChoicesOpen;
            }
        }
        // Tablet mode Auto / On / Off (TABLET 3.2): automatic on convertibles or when overridden,
        // and always addable in Edit Mode on desktops/laptops. Body cycles; chevron offers direct
        // Auto / On / Off choices.
        Tile {
            id: tabletModeTile
            objectName: "tile-tabletmode"
            tileId: "tabletmode"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Tablet mode")
            subtitle: {
                switch (page.tabletPolicy ? page.tabletPolicy.tabletModeSetting : "auto") {
                case "on":
                    return i18nc("@info:status tablet mode", "On");
                case "off":
                    return i18nc("@info:status tablet mode", "Off");
                default:
                    return i18nc("@info:status tablet mode follows the hinge", "Automatic");
                }
            }
            iconPath: Icons.tablet
            checked: page.tabletPolicy ? page.tabletPolicy.tabletModeSetting === "on" : false
            hasDetails: page.tabletPolicy !== null
            detailsText: i18nc("@action:button", "Tablet mode options")
            toolTip: i18nc("@info:tooltip", "Click to switch between Automatic, On and Off")
            onToggled: {
                if (page.tabletPolicy) {
                    page.tabletPolicy.cycleTabletMode();
                }
            }
            onDetailsRequested: {
                page.dndChoicesOpen = false;
                page.chargeChoicesOpen = false;
                page.tabletModeChoicesOpen = !page.tabletModeChoicesOpen;
                if (page.tabletModeChoicesOpen && detailsButton.visualFocus) {
                    Qt.callLater(() => {
                        const first = tabletModeChoiceButtons.itemAt(0);
                        if (first) {
                            first.forceActiveFocus(Qt.TabFocusReason);
                        }
                    });
                }
            }
        }
        // Accessibility & Bedside grayscale (opt-in via Edit Mode): body toggles Bedside grayscale
        // when KWin supports it (else opens the drawer); chevron opens all four accessibility
        // switches.
        Tile {
            id: accessibilityTile
            objectName: "tile-accessibility"
            tileId: "accessibility"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Accessibility")
            subtitle: page.backend.accessibility ? page.backend.accessibility.subtitle
                                                 : i18nc("@info:status Accessibility", "Off")
            iconPath: Icons.accessibility
            checked: Boolean(page.backend.accessibility && page.backend.accessibility.anyActive)
            hasDetails: true
            detailsText: i18nc("@action:button", "Show accessibility options")
            toolTip: Boolean(page.backend.accessibility && page.backend.accessibility.grayscaleSupported)
                ? i18nc("@info:tooltip", "Click to toggle Bedside grayscale, or use chevron for accessibility options")
                : i18nc("@info:tooltip", "Open accessibility options")
            onToggled: {
                if (page.backend.accessibility && page.backend.accessibility.grayscaleSupported) {
                    page.backend.accessibility.toggleGrayscale();
                } else {
                    page.openPage("accessibility", accessibilityTile.mainButton);
                }
            }
            onDetailsRequested: page.openPage("accessibility", accessibilityTile.detailsButton)
        }
        // Manual on-demand On-screen keyboard toggle (opt-in via Edit Mode): brings up
        // plasma-keyboard on demand even in laptop posture without popping KWin's mode OSD.
        Tile {
            id: oskTile
            objectName: "tile-osk"
            tileId: "osk"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "On-screen keyboard")
            subtitle: page.backend.osk ? page.backend.osk.subtitle
                                       : i18nc("@info:status On-screen keyboard", "Off")
            iconPath: Icons.keyboard
            checked: Boolean(page.backend.osk && page.backend.osk.visible)
            available: Boolean(page.backend.osk && page.backend.osk.available)
            enabled: available || page.editing
            toolTip: checked ? i18nc("@info:tooltip", "Hide the on-screen keyboard")
                             : i18nc("@info:tooltip", "Show the on-screen keyboard")
            onToggled: {
                if (page.backend.osk) {
                    page.backend.osk.toggle();
                }
            }
        }
        // Presentation Privacy Curtain (opt-in via Edit Mode): body toggles Presentation mode
        // directly; chevron opens the per-subsystem curtain controls.
        Tile {
            id: presentationTile
            objectName: "tile-presentation"
            tileId: "presentation"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Presentation")
            subtitle: page.backend.presentation ? page.backend.presentation.subtitle
                                                : i18nc("@info:status Presentation", "Unverified")
            subForeground: foreground
            iconPath: Icons.presentation
            checked: Boolean(page.backend.presentation && page.backend.presentation.active)
            available: !page.backend.presentation || !page.backend.presentation.busy
            hasDetails: true
            detailsText: i18nc("@action:button", "Show presentation privacy options")
            toolTip: (page.backend.presentation && page.backend.presentation.needsAttention)
                ? i18nc("@info:tooltip", "Open Presentation details to check your settings")
                : (checked
                    ? i18nc("@info:tooltip", "Click to exit Presentation Privacy Curtain")
                    : i18nc("@info:tooltip", "Click to silence alerts, hide desktop icons, and exclude sensitive apps"))
            onToggled: {
                if (!page.backend.presentation || !page.backend.presentation.available
                        || !page.backend.presentation.toggle(false)) {
                    page.openPage("presentation", presentationTile.mainButton);
                }
            }
            onDetailsRequested: page.openPage("presentation", presentationTile.detailsButton)
        }
        // Pre-Call Check & Global Mic/Camera Kill Switch (opt-in via Edit Mode): body toggles
        // the global mic + camera kill switch; chevron opens the Pre-Call Check popover.
        Tile {
            id: precallTile
            objectName: "tile-precall"
            tileId: "precall"
            arrangement: page.arrangement
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@title tile", "Pre-call check")
            subtitle: {
                const p = page.backend.precall;
                if (!p) {
                    return i18nc("@info:status Pre-call check", "Ready");
                }
                if (p.cameraBusy) {
                    return i18nc("@info:status Pre-call check", "Updating…");
                }
                if (p.killSwitchActive) {
                    return i18nc("@info:status Pre-call check", "Mic & cam off");
                }
                if (p.killSwitchMode === "mic_only") {
                    return i18nc("@info:status Pre-call check", "Mic muted");
                }
                if (p.killSwitchMode === "camera_only") {
                    return i18nc("@info:status Pre-call check", "Camera blocked");
                }
                return i18nc("@info:status Pre-call check", "Ready");
            }
            iconPath: (page.backend.precall && (page.backend.precall.killSwitchActive || page.backend.precall.cameraKilled))
                ? Icons.cameraOff : Icons.camera
            checked: Boolean(page.backend.precall && page.backend.precall.killSwitchActive)
            available: !page.backend.precall || !page.backend.precall.cameraBusy
            hasDetails: true
            detailsText: i18nc("@action:button", "Open pre-call mic and camera check")
            toolTip: (page.backend.precall && page.backend.precall.killSwitchActive)
                ? i18nc("@info:tooltip", "Click to re-enable microphone and camera, or use chevron for pre-call check")
                : i18nc("@info:tooltip", "Click to mute all microphones and block PipeWire cameras, or use chevron for pre-call check")
            onToggled: {
                if (typeof page.backend.toggleKillSwitch !== "function" || !page.backend.toggleKillSwitch()) {
                    page.openPage("precall", precallTile.mainButton);
                }
            }
            onDetailsRequested: page.openPage("precall", precallTile.detailsButton)
        }
    }

    // ---------------------------------------------------------------- edit mode
    // Below the grid: how to move a tile, the tray of hidden tiles to add back, Reset and Done.
    ColumnLayout {
        id: editPanel
        objectName: "tileEditPanel"
        Layout.fillWidth: true
        visible: page.editing
        spacing: page.metrics.px(10)

        FText {
            Layout.fillWidth: true
            pal: page.pal
            metrics: page.metrics
            px: 12
            color: page.pal.secondary
            wrapMode: Text.Wrap
            text: page.pal.touch ? i18nc("@info", "Drag a tile to move it. Tap − to remove it.")
                                 : i18nc("@info", "Drag a tile to move it, or press Ctrl with an arrow key. Click − or press Delete to remove it.")
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: trayColumn.implicitHeight + 2 * page.metrics.px(12)
            radius: page.tablet ? 18 : 16
            color: page.pal.overlay(0.05)
            border.width: page.metrics.hairline
            border.color: page.pal.overlay(0.1)

            ColumnLayout {
                id: trayColumn
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    margins: page.metrics.px(12)
                }
                spacing: page.metrics.px(8)

                FText {
                    Layout.fillWidth: true
                    pal: page.pal
                    metrics: page.metrics
                    px: 12
                    font.weight: Font.ExtraBold
                    text: i18nc("@title:group tiles taken out of quick settings", "Hidden tiles")
                }
                FText {
                    Layout.fillWidth: true
                    visible: trayButtons.count === 0
                    pal: page.pal
                    metrics: page.metrics
                    px: 12
                    color: page.pal.secondary
                    wrapMode: Text.Wrap
                    text: i18nc("@info", "Removed tiles wait here to be added back.")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: trayButtons.count > 0
                    spacing: page.metrics.px(8)
                    Repeater {
                        id: trayButtons
                        model: page.editing ? page.trayTiles : []
                        delegate: TextButton {
                            required property string modelData
                            objectName: "add-" + modelData
                            pal: page.pal
                            metrics: page.metrics
                            radius: height / 2
                            implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                            fontSize: 12.5
                            iconPath: Icons.plus
                            text: page.tileById(modelData)?.title ?? modelData
                            Accessible.name: i18nc("@action:button %1 tile name", "Add %1", text)
                            onClicked: page.showTile(modelData, visualFocus)
                        }
                    }
                }
            }
        }

        GridLayout {
            id: editFooter
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            readonly property bool stacked: editReset.implicitWidth + editDone.implicitWidth + 2 * columnSpacing > page.width
            columns: stacked ? 2 : 3
            columnSpacing: page.metrics.px(8)
            rowSpacing: page.metrics.px(6)
            TextButton {
                id: editReset
                objectName: "editReset"
                Layout.row: 0
                Layout.column: 0
                Layout.columnSpan: editFooter.stacked ? 2 : 1
                Layout.minimumWidth: 0
                Layout.maximumWidth: page.width
                pal: page.pal
                metrics: page.metrics
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                fontSize: 12.5
                enabled: !Tiles.isDefault(page.backend.tileOrder, page.backend.hiddenTiles, page.backend.addedTiles)
                text: i18nc("@action:button the tiles' order and set", "Reset to defaults")
                onClicked: page.resetTiles()
            }
            Item {
                Layout.row: editFooter.stacked ? 1 : 0
                Layout.column: editFooter.stacked ? 0 : 1
                Layout.fillWidth: true
            }
            TextButton {
                id: editDone
                objectName: "editDone"
                Layout.row: editFooter.stacked ? 1 : 0
                Layout.column: editFooter.stacked ? 1 : 2
                Layout.alignment: Qt.AlignRight
                Layout.minimumWidth: 0
                Layout.maximumWidth: page.width
                pal: page.pal
                metrics: page.metrics
                primary: true
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                sidePadding: page.metrics.px(18)
                fontSize: 12.5
                text: i18nc("@action:button leave the tiles' edit mode", "Done")
                onClicked: page.setEditing(false, visualFocus)
            }
        }
    }

    // Do Not Disturb for a while (G18), with the stock applet's choices (contents/code/dnd.js) and,
    // while it is on, its state in one line ("Until 18:00 · While Firefox is active").
    Flow {
        id: dndChoices
        Layout.fillWidth: true
        visible: page.dndChoicesOpen && page.backend.dnd.available && !page.editing
        spacing: page.metrics.px(8)

        FText {
            width: parent.width
            visible: text !== ""
            pal: page.pal
            metrics: page.metrics
            text: page.backend.dnd.description
            color: page.pal.secondary
            px: 12
            wrapMode: Text.Wrap
        }
        Repeater {
            id: dndChoiceButtons
            // "This evening" and "Monday" depend on the time.
            model: page.dndChoicesOpen ? page.backend.dnd.choices(new Date(page.dndChoicesNow)) : []
            delegate: TextButton {
                required property var modelData
                required property int index
                objectName: "dnd-" + modelData.id
                pal: page.pal
                metrics: page.metrics
                radius: height / 2
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                fontSize: 12.5
                text: {
                    switch (modelData.id) {
                    case "hour":
                        return i18nc("@action:button do not disturb", "For 1 hour");
                    case "hours4":
                        return i18nc("@action:button do not disturb", "For 4 hours");
                    case "evening":
                        return i18nc("@action:button do not disturb", "Until this evening");
                    case "morning":
                        return i18nc("@action:button do not disturb", "Until tomorrow morning");
                    case "monday":
                        return i18nc("@action:button do not disturb", "Until Monday");
                    default:
                        return page.backend.dnd.active ? i18nc("@action:button do not disturb", "Turn off")
                                                       : i18nc("@action:button do not disturb", "Until turned off");
                    }
                }
                onClicked: {
                    if (modelData.id === "off") {
                        page.backend.dnd.toggle();
                    } else {
                        page.backend.dnd.choose(modelData.id);
                    }
                    page.dndChoicesOpen = false;
                    if (visualFocus) {
                        dndTile.detailsButton.forceActiveFocus(Qt.TabFocusReason);
                    }
                }
            }
        }
    }

    ListRow {
        id: quietEntry
        objectName: "open-quiet-session"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !page.editing && (page.hasQuietSession || page.quietKept || (page.dndChoicesOpen && page.backend.dnd.available))
        pal: page.pal
        metrics: page.metrics
        iconPath: Icons.bellOff
        trailingPath: Icons.chevronRight
        text: page.hasQuietSession || page.quietKept ? i18nc("@action:button", "Quiet Session")
                                                     : i18nc("@action:button", "Start Quiet Session…")
        status: page.quietKept ? i18nc("@info:status quiet session", "Release needed")
            : !page.hasQuietSession ? "" : page.quiet.paused ? i18nc("@info:status", "Paused")
            : page.quiet.untimed ? i18nc("@info:status", "On")
            : i18nc("@info:status", "%1 min left", Math.ceil(page.quiet.remainingMs / 60000))
        onClicked: page.openPage("quiet-session", quietEntry)
    }

    // Charge limit choices.
    Flow {
        Layout.fillWidth: true
        visible: page.chargeChoicesOpen && page.backend.charge.present && !page.backend.charge.managed && !page.editing
        spacing: page.metrics.px(8)

        Repeater {
            model: {
                const items = [
                    { "id": "80", "text": i18nc("@action:button charge limit", "Stop at 80 %") },
                    { "id": "90", "text": i18nc("@action:button charge limit", "Stop at 90 %") }
                ];
                if (page.backend.charge.limited && page.backend.battery.pluggedIn) {
                    items.push({ "id": "once", "text": i18nc("@action:button charge limit", "Charge to 100 % once") });
                }
                items.push({ "id": "off", "text": i18nc("@action:button charge limit", "No limit") });
                items.push({ "id": "settings", "text": i18nc("@action:button", "Battery settings…") });
                return items;
            }
            delegate: TextButton {
                required property var modelData
                objectName: "charge-" + modelData.id
                pal: page.pal
                metrics: page.metrics
                radius: height / 2
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                fontSize: 12.5
                text: modelData.text
                onClicked: {
                    switch (modelData.id) {
                    case "80":
                    case "90":
                        page.backend.charge.setLimit(Number(modelData.id));
                        break;
                    case "once":
                        page.backend.charge.fullChargeOnce();
                        break;
                    case "off":
                        page.backend.charge.setLimit(100);
                        break;
                    default:
                        page.backend.charge.openSettings();
                        break;
                    }
                    page.chargeChoicesOpen = false;
                }
            }
        }
    }

    // Tablet mode choices (Automatic / On / Off).
    Flow {
        id: tabletModeChoices
        objectName: "tabletModeChoices"
        Layout.fillWidth: true
        visible: page.tabletModeChoicesOpen && page.tabletPolicy !== null && !page.editing
        spacing: page.metrics.px(8)

        Repeater {
            id: tabletModeChoiceButtons
            model: [
                { "id": "auto", "text": i18nc("@action:button tablet mode", "Automatic") },
                { "id": "on", "text": i18nc("@action:button tablet mode", "Force tablet mode") },
                { "id": "off", "text": i18nc("@action:button tablet mode", "Force desktop mode") }
            ]
            delegate: TextButton {
                required property var modelData
                objectName: "tabletmode-" + modelData.id
                pal: page.pal
                metrics: page.metrics
                radius: height / 2
                primary: page.tabletPolicy !== null && page.tabletPolicy.tabletModeSetting === modelData.id
                implicitHeight: page.pal.touch ? 44 : page.metrics.px(30)
                fontSize: 12.5
                text: modelData.text
                onClicked: {
                    if (page.tabletPolicy) {
                        page.tabletPolicy.setTabletMode(modelData.id);
                    }
                    page.tabletModeChoicesOpen = false;
                    if (visualFocus) {
                        tabletModeTile.detailsButton.forceActiveFocus(Qt.TabFocusReason);
                    }
                }
            }
        }
    }

    // Phone and clipboard, when the top bar has no room for their buttons (52 px rows).
    ColumnLayout {
        Layout.fillWidth: true
        visible: page.backend.barCompact && (page.backend.phone.shown || page.backend.showClipboard)
        spacing: page.metrics.px(4)

        ListRow {
            id: clipboardRow
            objectName: "sheet-clipboard"
            Layout.fillWidth: true
            implicitHeight: page.metrics.px(52)
            visible: page.backend.showClipboard
            pal: page.pal
            metrics: page.metrics
            iconPath: Icons.clipboard
            text: i18nc("@action:button", "Clipboard")
            trailingPath: Icons.chevronRight
            onClicked: page.backend.clipboard.available ? page.openPage("clipboard", clipboardRow) : page.backend.clipboard.legacyPopup()
        }
        ListRow {
            objectName: "sheet-phone"
            Layout.fillWidth: true
            implicitHeight: page.metrics.px(52)
            visible: page.backend.phone.shown
            pal: page.pal
            metrics: page.metrics
            iconPath: Icons.phone
            text: page.backend.phone.deviceName || i18nc("@action:button", "Phone")
            status: i18nc("@info:status", "Connected")
            trailingPath: Icons.chevronRight
            onClicked: page.backend.phone.open()
        }
    }

    // ---------------------------------------------------------------- media card
    Rectangle {
        id: mediaCard
        Layout.fillWidth: true
        Layout.preferredHeight: mediaColumn.implicitHeight + page.metrics.px(12)
        visible: page.backend.media.available
        radius: 16
        border.width: page.metrics.hairline
        border.color: page.pal.borderSubtle
        gradient: Gradient {
            GradientStop { position: 0.0; color: page.pal.cardSurfaceTop }
            GradientStop { position: 1.0; color: page.pal.cardSurfaceBottom }
        }

        FusionSpecularRim {
            objectName: "media-card-rim"
            anchors.fill: parent
            radius: parent.radius
            inset: parent.border.width
            color: page.pal.rimColor(page.pal.surfaceRimAlpha)
        }

        // The position once when the sheet opens and when playback starts or stops (a player paused
        // while the sheet was closed), then every second while it plays (MPRIS reports it on request).
        Connections {
            target: page.backend
            function onPopupOpenChanged() {
                if (page.backend.popupOpen && page.backend.media.canSeek) {
                    page.backend.media.updatePosition();
                }
            }
        }
        Connections {
            target: page.backend.media
            // Also another player or track while paused (Next, Previous, the player row): the
            // position shown is the one asked for last.
            function onPlayingChanged() { mediaCard.refreshPosition(); }
            function onCurrentIndexChanged() { mediaCard.refreshPosition(); }
            function onTitleChanged() { mediaCard.refreshPosition(); }
            function onLengthChanged() { mediaCard.refreshPosition(); }
        }
        function refreshPosition(): void {
            if (page.backend.popupOpen && page.backend.media.canSeek) {
                page.backend.media.updatePosition();
            }
        }
        Timer {
            interval: 1000
            repeat: true
            triggeredOnStart: true
            running: page.backend.popupOpen && page.visible && page.backend.media.available && page.backend.media.canSeek
                     && page.backend.media.playing
            onTriggered: page.backend.media.updatePosition()
        }
        function clock(us: double): string {
            const total = Math.max(0, Math.floor(us / 1000000));
            const h = Math.floor(total / 3600);
            const m = Math.floor(total / 60) % 60;
            const sec = String(total % 60).padStart(2, "0");
            return h > 0 ? h + ":" + String(m).padStart(2, "0") + ":" + sec : m + ":" + sec;
        }

        ColumnLayout {
            id: mediaColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: page.metrics.px(4)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(page.tablet ? 60 : 52, mediaText.implicitHeight + page.metrics.px(8))
            spacing: page.metrics.px(12)

            Item {
                Layout.preferredWidth: 44
                Layout.preferredHeight: 44

                Kirigami.ShadowedImage {
                    id: albumArt
                    anchors.fill: parent
                    visible: status === Image.Ready
                    source: page.backend.media.artUrl
                    sourceSize.width: Math.ceil((width > 0 ? width : 44) * page.metrics.dpr)
                    sourceSize.height: Math.ceil((height > 0 ? height : 44) * page.metrics.dpr)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    radius: 10
                }
                Kirigami.Icon {
                    anchors.fill: parent
                    visible: !albumArt.visible
                    source: page.backend.media.iconName || "emblem-music-symbolic"
                    fallback: "emblem-music-symbolic"
                }
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "Show the player")
                Accessible.onPressAction: page.backend.media.raise()
                TapHandler {
                    enabled: page.backend.media.canRaise
                    onTapped: page.backend.media.raise()
                }
            }

            ColumnLayout {
                id: mediaText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: page.metrics.px(2)
                FText {
                    Layout.fillWidth: true
                    pal: page.pal
                    metrics: page.metrics
                    text: page.backend.media.title
                    font.weight: Font.ExtraBold
                }
                FText {
                    Layout.fillWidth: true
                    pal: page.pal
                    metrics: page.metrics
                    text: page.backend.media.subtitle
                    visible: text.length > 0
                    color: page.pal.secondary
                    px: 11.5
                }
            }

            IconButton {
                pal: page.pal
                size: 32
                iconSize: 16
                fill: "transparent"
                iconPath: Icons.previous
                enabled: page.backend.media.canPrevious
                text: i18nc("@action:button", "Previous track")
                onClicked: page.backend.media.previous()
            }
            IconButton {
                pal: page.pal
                size: 36
                iconSize: 16
                fill: page.pal.playFill
                hoverFill: Qt.lighter(page.pal.playFill, page.pal.dark ? 1.08 : 1.6)
                pressFill: Qt.darker(page.pal.playFill, 1.1)
                iconColor: page.pal.playGlyph
                iconFillPath: page.backend.media.playing ? Icons.pauseFill : Icons.play
                enabled: page.backend.media.canPlayPause
                text: page.backend.media.playing ? i18nc("@action:button", "Pause") : i18nc("@action:button", "Play")
                onClicked: page.backend.media.playPause()
            }
            IconButton {
                pal: page.pal
                size: 32
                iconSize: 16
                fill: "transparent"
                iconPath: Icons.next
                enabled: page.backend.media.canNext
                text: i18nc("@action:button", "Next track")
                onClicked: page.backend.media.next()
            }
        }

        // Seek (the stock Media Player widget's slider), when the player can.
        RowLayout {
            Layout.fillWidth: true
            visible: page.backend.media.canSeek && page.backend.media.length > 0
            spacing: page.metrics.px(8)
            FText {
                pal: page.pal
                metrics: page.metrics
                px: 11
                color: page.pal.secondary
                font.features: { "tnum": 1 }
                text: mediaCard.clock(seekSlider.dragging ? seekSlider.value * page.backend.media.length : page.backend.media.position)
            }
            FusionSlider {
                id: seekSlider
                Layout.fillWidth: true
                pal: page.pal
                stepSize: 0.001
                Accessible.name: i18nc("@label:slider", "Track position")
                value: page.backend.media.length > 0 ? page.backend.media.position / page.backend.media.length : 0
                // The player seeks once the slider is let go (a click or a drag) or the wheel or keys
                // pause (FusionSlider's `dragging`): always on the track playing at that moment. (A
                // queued seek, as the stock widget's 100 ms one, could land on the next track:
                // libkmpris 6.7 neither signals a track change with the same title and length nor
                // shows the track id.)
                function seekNow(): void {
                    page.backend.media.seek(Math.round(value * page.backend.media.length));
                }
                // The player and track the slider was taken on: let go on another one (the track
                // ended, the automatic choice moved), the drag is dropped.
                property var takenOn: null
                onDraggingChanged: {
                    const media = page.backend.media;
                    if (dragging) {
                        takenOn = { player: media.player, title: media.title, length: media.length };
                        return;
                    }
                    if (takenOn && takenOn.player === media.player && takenOn.title === media.title && takenOn.length === media.length) {
                        seekNow();
                    }
                    takenOn = null;
                    value = Qt.binding(() => page.backend.media.length > 0 ? page.backend.media.position / page.backend.media.length : 0);
                }
            }
            FText {
                pal: page.pal
                metrics: page.metrics
                px: 11
                color: page.pal.secondary
                font.features: { "tnum": 1 }
                text: mediaCard.clock(page.backend.media.length)
            }
        }

        // The players, when there is more than one (the first entry chooses automatically): centred
        // while they fit, wrapping to more lines within the card when they do not.
        Flow {
            id: playerFlow
            readonly property real chipsWidth: playerChips.count * 28 + Math.max(0, playerChips.count - 1) * spacing
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(mediaColumn.width, chipsWidth)
            visible: playerChips.count > 2
            spacing: page.metrics.px(6)
            Repeater {
                id: playerChips
                model: page.backend.media.playersModel
                delegate: IconButton {
                    id: chip
                    required property string iconName
                    required property bool isMultiplexer
                    required property string identity
                    required property int index
                    pal: page.pal
                    size: 28
                    iconSize: 16
                    fill: index === page.backend.media.currentIndex ? page.pal.overlay(0.14) : "transparent"
                    iconPath: ""
                    text: isMultiplexer ? i18nc("@action:button", "Choose player automatically") : identity
                    onClicked: page.backend.media.choosePlayer(index)
                    Kirigami.Icon {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        source: chip.iconName || "emblem-music-symbolic"
                        fallback: "emblem-music-symbolic"
                    }
                }
            }
        }
        }
    }
}
