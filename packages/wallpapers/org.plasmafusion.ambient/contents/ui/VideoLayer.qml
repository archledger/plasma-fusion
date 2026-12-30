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
        mains power, desktop not covered);
      - when a gate stops it, the video is paused, not hidden: the paused frame stays on screen (the
        first frame if it never ran), so Reduce Motion, battery power or a covering window show a
        still of the user's video, never the packaged scene. A paused player decodes nothing more;
      - a file that cannot be decoded reports `failed` and stops drawing, so the scene underneath
        shows instead of a black rectangle.
*/
import QtQuick
import QtMultimedia

Item {
    id: layer

    property url source
    property bool running: false
    property alias playbackRate: player.playbackRate

    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool usable: player.hasVideo
    // A frame is on screen: playing, or paused on a frame. What the scene underneath steps aside for.
    readonly property bool shown: usable && !failed_
                                  && (player.playbackState === MediaPlayer.PlayingState
                                      || player.playbackState === MediaPlayer.PausedState)
    signal failed(string reason)

    // Ask for playback only when it is both allowed and actually possible. Calling play() before the
    // new media has loaded is dropped by Qt, which is why switching clips used to leave a dead
    // wallpaper until plasmashell restarted: the request was made once, too early, and never again.
    // When it is not allowed, pause instead: from the stopped state that presents the first frame
    // and holds it (Qt 6.11 FFmpeg backend, checked on the ThinkPad), from playing it holds the
    // current one. Either way the user's video stays the wallpaper, still.
    function syncPlayback(): void {
        const loaded = !failed_ && String(source) !== ""
                && (player.mediaStatus === MediaPlayer.LoadedMedia
                    || player.mediaStatus === MediaPlayer.BufferedMedia
                    || player.mediaStatus === MediaPlayer.BufferingMedia);
        if (!loaded) {
            return;
        }
        if (running) {
            if (player.playbackState !== MediaPlayer.PlayingState) {
                player.play();
            }
        } else if (player.playbackState !== MediaPlayer.PausedState) {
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
        // Only draw once there is a frame: until then the scene underneath is what is shown.
        visible: layer.shown
    }
}
