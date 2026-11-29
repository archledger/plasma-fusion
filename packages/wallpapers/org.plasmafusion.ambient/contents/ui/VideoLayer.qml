/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    A silent, looping video over the wallpaper's scene. Loaded through a Loader from AmbientScene.qml
    precisely so that a missing Qt Multimedia module cannot take the whole wallpaper down: this file
    is its own compilation unit, and a failed import leaves the Loader in Error with the scene still
    on screen.

    Rules that are not negotiable here:
      - no audio: the player has no AudioOutput and its active audio track is -1, and subtitles are
        off, so a video with sound stays silent;
      - no autoplay: `running` is set by the wallpaper's gates (session unlocked, animations allowed,
        mains power);
      - a file that cannot be decoded reports `failed` and stops drawing, so the scene underneath
        shows instead of a black rectangle.
*/
import QtQuick
import QtMultimedia

Item {
    id: layer

    property url source
    property bool running: false

    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool usable: player.hasVideo
    // The clip's own pixel size, once a frame has arrived: what the decoder is actually working on,
    // which is what decides the cost - not the screen's size.
    readonly property int sourceWidth: Math.round(output.contentRect.width)
    readonly property int sourceHeight: Math.round(output.contentRect.height)
    signal frameSizeChanged

    signal failed(string reason)

    // Ask for playback only when it is both allowed and actually possible. Calling play() before the
    // new media has loaded is dropped by Qt, which is why switching clips used to leave a dead
    // wallpaper until plasmashell restarted: the request was made once, too early, and never again.
    function syncPlayback(): void {
        if (running && !failed_ && String(source) !== ""
                && (player.mediaStatus === MediaPlayer.LoadedMedia
                    || player.mediaStatus === MediaPlayer.BufferedMedia
                    || player.mediaStatus === MediaPlayer.BufferingMedia)) {
            if (player.playbackState !== MediaPlayer.PlayingState) {
                player.play();
            }
        } else if (!running && player.playbackState === MediaPlayer.PlayingState) {
            player.pause();
        }
    }
    onRunningChanged: syncPlayback()
    onSourceChanged: {
        failed_ = false;
        // A new file is a new load: stop the old picture, then ask again once it is ready.
        if (player.playbackState !== MediaPlayer.StoppedState && String(source) === "") {
            player.stop();
        }
        syncPlayback();
    }

    property bool failed_: false
    function fail(reason): void {
        if (!failed_) {
            failed_ = true;
            layer.failed(reason);
        }
    }

    MediaPlayer {
        id: player
        source: layer.source
        videoOutput: output
        loops: MediaPlayer.Infinite
        autoPlay: false
        // Silence: no audio output exists, and the track is disabled even if the file has sound.
        activeAudioTrack: -1
        activeSubtitleTrack: -1
        onErrorOccurred: (error, message) => layer.fail("error " + error + ": " + message)
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.InvalidMedia) {
                layer.fail("invalid media");
            }
            // The moment the new file is ready, honour whatever the gates say.
            layer.syncPlayback();
        }
    }

    VideoOutput {
        id: output
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
        // Only draw once there is a picture: until then the scene underneath is what is shown.
        visible: layer.playing && layer.usable
        onContentRectChanged: layer.frameSizeChanged()
    }
}
