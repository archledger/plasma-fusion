// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtMultimedia
import org.kde.kirigami as Kirigami

// A video or a song, playing at once (Qt Multimedia): the video, or the song's cover (its KIO
// thumbnail) or icon, with play/pause, position, and an audio track selector when several tracks
// are embedded.
Item {
    id: viewer
    objectName: "mediaViewer"

    // QuickLookItem (quicklook.h).
    required property var item
    property bool playerReady: false
    property bool backendUnavailable: false
    property string backendErrorString: ""
    property int selectedAudioTrackIndex: -1
    readonly property int selectedAudioTrack: selectedAudioTrackIndex
    property var audioTrackLabels: []
    property bool trackSwitchRejected: false
    property real pendingSeekTarget: -1
    property real pendingSeekTimeMs: 0
    property real phase1MinPosition: -1
    property var trackCheckResult: ({})

    readonly property bool failed: backendUnavailable || player.error !== MediaPlayer.NoError || player.mediaStatus === MediaPlayer.InvalidMedia
    readonly property bool ready: failed || (player.duration > 0 && player.mediaStatus !== MediaPlayer.LoadingMedia && player.mediaStatus !== MediaPlayer.NoMedia)
    readonly property bool trackSelectionUnavailable: !failed && (trackSwitchRejected
        || (player.hasAudio && audioTrackLabels.length === 0
            && player.mediaStatus !== MediaPlayer.LoadingMedia
            && player.mediaStatus !== MediaPlayer.NoMedia))
    readonly property string effectiveErrorString: backendUnavailable ? backendErrorString : player.errorString
    readonly property string openWithName: viewer.item && viewer.item.openWithName ? viewer.item.openWithName : ""
    readonly property bool narrowControls: width < Kirigami.Units.gridUnit * 38
    readonly property int controlMinHeight: (Kirigami.Settings.tabletMode || Kirigami.Settings.hasTransientTouchInput)
        ? Math.max(44, Math.round(Kirigami.Units.gridUnit * 2.5))
        : Kirigami.Units.gridUnit * 2
    // Release media shortcut ownership once the popup begins its exit transition.
    readonly property bool trackMenuOpen: !failed && trackSelector.popup.visible
        && !(trackSelector.popup.exit && trackSelector.popup.exit.running)
    readonly property bool mediaOwnsSpace: !failed && (playPauseButton.activeFocus || trackSelector.activeFocus || trackMenuOpen)
    readonly property bool mediaOwnsEscape: trackMenuOpen
    readonly property bool mediaOwnsActivate: trackMenuOpen
    readonly property bool mediaOwnsHorizontalArrows: !failed && (positionSlider.activeFocus || trackMenuOpen)
    readonly property bool mediaOwnsVerticalArrows: !failed && (trackSelector.activeFocus || trackMenuOpen)
    // Avoid binding player.position here so ordinary playback allocates nothing per tick;
    // --test-report snapshots transient playback fields on demand via captureReport().
    readonly property var report: ({
        status: failed ? "error" : "ready",
        duration: player.duration,
        hasVideo: player.hasVideo,
        hasAudio: player.hasAudio,
        error: effectiveErrorString,
        backendUnavailable: backendUnavailable,
        audioTrackCount: audioTrackLabels.length,
        audioTrackLabels: audioTrackLabels,
        selectedAudioTrack: selectedAudioTrack,
        trackSelectorVisible: trackSelector.visible,
        trackSelectionUnavailable: trackSelectionUnavailable
    })
    readonly property string extra: !failed && player.duration > 0 ? timeText(player.duration) : ""

    function playbackStateText(): string {
        if (player.playbackState === MediaPlayer.PlayingState) {
            return "playing";
        }
        if (player.playbackState === MediaPlayer.PausedState) {
            return "paused";
        }
        return "stopped";
    }

    function captureReport(): var {
        return {
            status: failed ? "error" : "ready",
            duration: player.duration,
            position: player.position,
            playbackState: playbackStateText(),
            hasVideo: player.hasVideo,
            hasAudio: player.hasAudio,
            error: effectiveErrorString,
            backendUnavailable: backendUnavailable,
            audioTrackCount: audioTrackLabels.length,
            audioTrackLabels: audioTrackLabels,
            selectedAudioTrack: selectedAudioTrack,
            actualAudioTrack: player.activeAudioTrack,
            comboIndex: trackSelector.currentIndex,
            trackSelectorVisible: trackSelector.visible,
            trackSelectionUnavailable: trackSelectionUnavailable,
            playingMinPositionAfter: phase1MinPosition,
            trackCheck: trackCheckResult
        };
    }

    function timeText(ms: real): string {
        const seconds = Math.max(0, Math.floor((ms || 0) / 1000));
        const minutes = Math.floor(seconds / 60);
        const hours = Math.floor(minutes / 60);
        const two = n => (n < 10 ? "0" : "") + n;
        return hours > 0 ? hours + ":" + two(minutes % 60) + ":" + two(seconds % 60) : minutes + ":" + two(seconds % 60);
    }

    function sanitizeTrackText(raw: string): string {
        if (!raw) {
            return "";
        }
        // Strip ANSI escapes, control bytes, and BiDi overrides from untrusted file metadata.
        const cleaned = raw
            .replace(/\u001b\[[0-9;?]*[ -/]*[@-~]/g, "")
            .replace(/\u001b\][^\u0007\u001b]*(?:\u0007|\u001b\\)/g, "")
            .replace(/[\r\n\t]+/g, " ")
            .replace(/[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, "")
            .replace(/\s+/g, " ")
            .trim();
        // Slice by Unicode code points (for..of uses Symbol.iterator; Array.from splits surrogates
        // in QJSEngine) so supplementary glyphs are never cut mid-surrogate.
        let count = 0;
        let end = 0;
        let cutEnd = 0;
        for (const ch of cleaned) {
            ++count;
            end += ch.length;
            if (count === 79) {
                cutEnd = end;
            }
            if (count > 80) {
                return cleaned.slice(0, cutEnd).trim() + "…";
            }
        }
        return cleaned;
    }

    function validLanguageName(md): string {
        if (!md) {
            return "";
        }
        const langVal = md.value(MediaMetaData.Language);
        // FFmpeg maps undetermined tags ("und") to Locale.AnyLanguage, whose stringValue is "Default".
        if (typeof langVal !== "number" || langVal === Locale.AnyLanguage || langVal === Locale.C) {
            return "";
        }
        return sanitizeTrackText(md.stringValue(MediaMetaData.Language));
    }

    function formatAudioTrackLabel(md, index: int): string {
        if (!md) {
            return i18nc("@item:inlistbox %1 track number", "Track %1", index + 1);
        }
        const title = sanitizeTrackText(md.stringValue(MediaMetaData.Title))
            || sanitizeTrackText(md.stringValue(MediaMetaData.Description));
        if (title.length > 0) {
            return i18nc("@item:inlistbox %1 track number, %2 embedded track name", "%1 · %2", index + 1, title);
        }
        const language = validLanguageName(md);
        if (language.length > 0) {
            return i18nc("@item:inlistbox %1 track number, %2 language name", "Track %1 (%2)", index + 1, language);
        }
        return i18nc("@item:inlistbox %1 track number", "Track %1", index + 1);
    }

    function sameTrackLabels(a, b): bool {
        if (!a || !b || a.length !== b.length) {
            return false;
        }
        for (let i = 0; i < a.length; ++i) {
            if (a[i] !== b[i]) {
                return false;
            }
        }
        return true;
    }

    function closeTrackMenu(): void {
        if (trackSelector.popup && trackSelector.popup.visible) {
            trackSelector.popup.close();
        }
    }

    function syncAudioTracks(): void {
        if (backendUnavailable || failed) {
            closeTrackMenu();
            if (audioTrackLabels.length > 0) {
                audioTrackLabels = [];
            }
            selectedAudioTrackIndex = -1;
            if (trackSelector.currentIndex !== -1) {
                trackSelector.currentIndex = -1;
            }
            return;
        }
        const tracks = player.audioTracks;
        const labels = [];
        if (tracks) {
            for (let i = 0; i < tracks.length; ++i) {
                labels.push(formatAudioTrackLabel(tracks[i], i));
            }
        }
        if (!sameTrackLabels(audioTrackLabels, labels)) {
            closeTrackMenu();
            audioTrackLabels = labels;
        }
        const active = player.activeAudioTrack;
        selectedAudioTrackIndex = (active >= 0 && active < labels.length) ? active : -1;
        if (trackSelector.currentIndex !== selectedAudioTrackIndex) {
            trackSelector.currentIndex = selectedAudioTrackIndex;
        }
    }

    function seekTo(target: real): void {
        if (backendUnavailable || failed || !player.seekable) {
            return;
        }
        const clamped = Math.max(0, Math.min(player.duration, Math.round(target)));
        pendingSeekTarget = clamped;
        pendingSeekTimeMs = Date.now();
        player.position = clamped;
    }

    function selectAudioTrack(index: int): void {
        if (backendUnavailable || failed) {
            return;
        }
        const tracks = player.audioTracks;
        const count = tracks ? tracks.length : 0;
        if (index < 0 || index >= count) {
            if (trackSelector.currentIndex !== selectedAudioTrackIndex) {
                trackSelector.currentIndex = selectedAudioTrackIndex;
            }
            return;
        }
        if (player.activeAudioTrack === index) {
            selectedAudioTrackIndex = index;
            if (trackSelector.currentIndex !== index) {
                trackSelector.currentIndex = index;
            }
            return;
        }
        const elapsedSinceSeek = pendingSeekTarget >= 0 ? (Date.now() - pendingSeekTimeMs) : -1;
        const preserveSeekTarget = (elapsedSinceSeek >= 0 && elapsedSinceSeek <= 150)
            ? pendingSeekTarget
            : -1;
        pendingSeekTarget = -1;
        // Qt's Linux FFmpeg and GStreamer backends update activeAudioTrack synchronously without
        // emitting activeTracksChanged, so read back the real index immediately.
        player.activeAudioTrack = index;
        if (backendUnavailable || failed) {
            syncAudioTracks();
            return;
        }
        const actual = player.activeAudioTrack;
        if (actual !== index) {
            trackSwitchRejected = true;
            selectedAudioTrackIndex = (actual >= 0 && actual < count) ? actual : -1;
            if (trackSelector.currentIndex !== selectedAudioTrackIndex) {
                trackSelector.currentIndex = selectedAudioTrackIndex;
            }
            return;
        }
        if (preserveSeekTarget >= 0 && player.seekable) {
            // Qt's GStreamer backend seeks back to GstPlay's pre-seek position when a track switches
            // before an async seek settles; re-apply only a just-requested user seek.
            const target = player.playbackState === MediaPlayer.PlayingState
                ? Math.min(player.duration, Math.round(preserveSeekTarget + elapsedSinceSeek))
                : preserveSeekTarget;
            player.position = target;
        }
        trackSwitchRejected = false;
        selectedAudioTrackIndex = actual;
        if (trackSelector.currentIndex !== actual) {
            trackSelector.currentIndex = actual;
        }
    }

    function loadCurrentItem(): void {
        closeTrackMenu();
        if (trackSelector.activeFocus) {
            trackSelector.focus = false;
        }
        if (audioTrackLabels.length > 0) {
            audioTrackLabels = [];
        }
        selectedAudioTrackIndex = -1;
        trackSwitchRejected = false;
        pendingSeekTarget = -1;
        pendingSeekTimeMs = 0;
        phase1MinPosition = -1;
        trackCheckResult = ({});
        if (trackSelector.currentIndex !== -1) {
            trackSelector.currentIndex = -1;
        }
        if (backendUnavailable) {
            return;
        }
        if (!viewer.item || !viewer.item.url || viewer.item.url.toString().length === 0) {
            player.stop();
            player.source = "";
            return;
        }
        player.stop();
        player.source = viewer.item.url;
        if (player.mediaStatus === MediaPlayer.NoMedia && player.error === MediaPlayer.NoError) {
            backendUnavailable = true;
            if (backendErrorString.length === 0) {
                backendErrorString = i18nc("@info", "Multimedia playback backend is unavailable.");
            }
            return;
        }
        syncAudioTracks();
        player.play();
    }

    function testPhase1Ready(): bool {
        if (failed || audioTrackLabels.length < 2 || player.playbackState !== MediaPlayer.PlayingState) {
            return true;
        }
        const pos = player.position;
        if (phase1MinPosition < 0 || pos < phase1MinPosition) {
            phase1MinPosition = pos;
        }
        const before = trackCheckResult.playingPositionBefore;
        return typeof before !== "number" || pos >= before + 200;
    }

    // Tests (--test-report phase 0): switch tracks while playing; phase 1 observes the async result.
    function testAction(): void {
        if (failed || audioTrackLabels.length < 2) {
            return;
        }
        const initialTrack = selectedAudioTrack;
        // Seek past the 1200 ms bounded wait window so playback from 0 ms can never catch up if lost.
        const playTarget = Math.min(1800, Math.floor(player.duration * 0.6));
        if (player.seekable && playTarget > 0) {
            seekTo(playTarget);
        }
        const playingPositionBefore = player.position;
        const playingStateBefore = playbackStateText();
        selectAudioTrack(1);
        phase1MinPosition = player.position;
        trackCheckResult = {
            initialTrack: initialTrack,
            playingPositionBefore: playingPositionBefore,
            playingStateBefore: playingStateBefore
        };
    }

    // Tests (--test-report phase 1 -> 2): pause, seek, switch to the silent track, and reject an
    // invalid index; phase 2 observes the async result 500 ms later.
    function testFollowUp(): bool {
        if (failed || audioTrackLabels.length < 2) {
            return false;
        }
        player.pause();
        const pauseTarget = Math.min(1200, Math.floor(player.duration * 0.4));
        if (player.seekable && pauseTarget > 0) {
            seekTo(pauseTarget);
        }
        const pausedPositionBefore = player.position;
        const pausedStateBefore = playbackStateText();
        const nextIndex = audioTrackLabels.length > 2 ? 2 : 0;
        selectAudioTrack(nextIndex);
        selectAudioTrack(99);
        trackCheckResult = {
            initialTrack: trackCheckResult.initialTrack,
            playingPositionBefore: trackCheckResult.playingPositionBefore,
            playingStateBefore: trackCheckResult.playingStateBefore,
            pausedPositionBefore: pausedPositionBefore,
            pausedStateBefore: pausedStateBefore,
            invalidTrackKept: selectedAudioTrack
        };
        return true;
    }

    onItemChanged: {
        if (playerReady) {
            loadCurrentItem();
        }
    }
    Component.onDestruction: player.stop()

    MediaPlayer {
        id: player
        audioOutput: AudioOutput {}
        videoOutput: video
        Component.onCompleted: {
            viewer.playerReady = true;
            // Read constructor availability before assigning source: QMediaPlayer::setSource()
            // clears ResourceError back to NoError before returning on a null backend.
            if (error !== MediaPlayer.NoError) {
                viewer.backendUnavailable = true;
                viewer.backendErrorString = errorString;
                return;
            }
            viewer.loadCurrentItem();
        }
        onTracksChanged: viewer.syncAudioTracks()
        onActiveTracksChanged: viewer.syncAudioTracks()
        onMediaStatusChanged: viewer.syncAudioTracks()
        onPlaybackStateChanged: viewer.pendingSeekTarget = -1
        onErrorChanged: viewer.syncAudioTracks()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            VideoOutput {
                id: video
                anchors.fill: parent
                visible: player.hasVideo && !viewer.failed
            }
            // A song: its cover, else the file's icon.
            Image {
                anchors.centerIn: parent
                width: Math.min(parent.width, parent.height) * 0.6
                height: width
                visible: !viewer.failed && !player.hasVideo && status === Image.Ready
                source: viewer.item ? viewer.item.thumbnail : ""
                fillMode: Image.PreserveAspectFit
            }
            Kirigami.Icon {
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.enormous
                height: width
                visible: !viewer.failed && !player.hasVideo && (!viewer.item || viewer.item.thumbnail.toString().length === 0)
                source: viewer.item ? viewer.item.iconName : ""
            }
            Kirigami.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - Kirigami.Units.gridUnit * 4
                visible: viewer.failed
                icon.name: "dialog-warning"
                text: i18nc("@info", "This file cannot be played here")
                explanation: {
                    const openHint = viewer.openWithName.length > 0
                        ? i18nc("@info %1 application name", "Use Open with %1 in the toolbar to play it externally.", viewer.openWithName)
                        : i18nc("@info", "Use Open in the toolbar to play it externally.");
                    return viewer.effectiveErrorString.length > 0
                        ? viewer.effectiveErrorString + "\n" + openHint
                        : openHint;
                }
            }
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: viewer.trackSelectionUnavailable
            type: Kirigami.MessageType.Information
            position: Kirigami.InlineMessage.Position.Footer
            text: viewer.openWithName.length > 0
                ? i18nc("@info %1 application name", "Audio track selection is unavailable here. Use Open with %1 to choose tracks.", viewer.openWithName)
                : i18nc("@info", "Audio track selection is unavailable here. Use Open to choose tracks in another player.")
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            columns: viewer.narrowControls ? 1 : 2
            columnSpacing: Kirigami.Units.mediumSpacing
            rowSpacing: Kirigami.Units.smallSpacing
            enabled: !viewer.failed

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.ToolButton {
                    id: playPauseButton
                    objectName: "playPauseButton"
                    icon.name: player.playbackState === MediaPlayer.PlayingState ? "media-playback-pause" : "media-playback-start"
                    text: player.playbackState === MediaPlayer.PlayingState ? i18nc("@action:button", "Pause") : i18nc("@action:button", "Play")
                    display: QQC2.AbstractButton.IconOnly
                    QQC2.ToolTip.text: text
                    QQC2.ToolTip.visible: hovered
                    Layout.minimumWidth: viewer.controlMinHeight
                    Layout.minimumHeight: viewer.controlMinHeight
                    onClicked: player.playbackState === MediaPlayer.PlayingState ? player.pause() : player.play()
                }
                QQC2.Slider {
                    id: positionSlider
                    objectName: "positionSlider"
                    Layout.fillWidth: true
                    Layout.minimumHeight: viewer.controlMinHeight
                    from: 0
                    to: Math.max(1, player.duration)
                    value: player.position
                    enabled: player.seekable
                    Accessible.name: i18nc("@label the playing position", "Position")
                    onMoved: viewer.seekTo(value)
                    // Slider stepSize 0 steps by 0.1 ms (truncates to 0), while non-zero draws ticks in org.kde.desktop.
                    // Update player.position via seekTo() so the declarative value binding stays intact.
                    Keys.onLeftPressed: (event) => {
                        if (player.seekable) {
                            const step = Math.max(250, Math.min(5000, Math.round(player.duration / 10)));
                            viewer.seekTo(mirrored ? player.position + step : player.position - step);
                        }
                        event.accepted = true;
                    }
                    Keys.onRightPressed: (event) => {
                        if (player.seekable) {
                            const step = Math.max(250, Math.min(5000, Math.round(player.duration / 10)));
                            viewer.seekTo(mirrored ? player.position - step : player.position + step);
                        }
                        event.accepted = true;
                    }
                }
                QQC2.Label {
                    text: viewer.timeText(player.position) + " / " + viewer.timeText(player.duration)
                    textFormat: Text.PlainText
                    font.features: {"tnum": 1}
                }
            }

            RowLayout {
                visible: !viewer.failed && viewer.audioTrackLabels.length > 1
                Layout.fillWidth: viewer.narrowControls
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    id: trackSelectorLabel
                    objectName: "audioTrackLabel"
                    text: i18nc("@label:listbox", "Audio track")
                    textFormat: Text.PlainText
                }
                QQC2.ComboBox {
                    id: trackSelector
                    objectName: "audioTrackSelector"
                    Layout.fillWidth: viewer.narrowControls
                    Layout.minimumHeight: viewer.controlMinHeight
                    Layout.minimumWidth: viewer.narrowControls ? Kirigami.Units.gridUnit * 6 : Kirigami.Units.gridUnit * 10
                    Layout.maximumWidth: viewer.narrowControls
                        ? viewer.width
                        : Math.min(Kirigami.Units.gridUnit * 18, Math.max(Kirigami.Units.gridUnit * 10, viewer.width * 0.4))
                    model: viewer.audioTrackLabels
                    wheelEnabled: false
                    Accessible.name: trackSelectorLabel.text
                    QQC2.ToolTip.text: i18nc("@info:tooltip", "Audio track")
                    QQC2.ToolTip.visible: hovered && !popup.visible
                    // Keep active focus on the ComboBox when its popup opens via touch or pointer so
                    // keyboard Escape, Enter, and arrows always reach QQuickComboBox directly.
                    Connections {
                        target: trackSelector.popup
                        function onVisibleChanged() {
                            if (trackSelector.popup.visible && !trackSelector.activeFocus && trackSelector.visible && trackSelector.enabled) {
                                trackSelector.forceActiveFocus();
                            }
                        }
                    }
                    // Plain-text delegate avoids org.kde.desktop MenuItem's rich-text and mnemonic parsing.
                    delegate: QQC2.ItemDelegate {
                        id: trackOption
                        required property var modelData
                        required property int index

                        width: ListView.view ? ListView.view.width : implicitWidth
                        implicitHeight: Math.max(implicitContentHeight + topPadding + bottomPadding, viewer.controlMinHeight)
                        highlighted: trackSelector.highlightedIndex === index
                        contentItem: QQC2.Label {
                            text: trackOption.modelData
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            verticalAlignment: Text.AlignVCenter
                            color: trackOption.highlighted || trackOption.down
                                ? Kirigami.Theme.highlightedTextColor
                                : Kirigami.Theme.textColor
                        }
                        Accessible.name: trackOption.modelData
                    }
                    onActivated: (index) => viewer.selectAudioTrack(index)
                }
            }
        }
    }
}
