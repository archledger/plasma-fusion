// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// A media loop is not a UI animation: MediaPlayer.Infinite must not be reported as an infinite
// animation loop (the wallpaper's silent video relies on it). No line here carries an "expect:"
// marker, so motion-lint must report nothing.
import QtQuick
import QtMultimedia

Item {
    MediaPlayer {
        source: "clip.webm"
        loops: MediaPlayer.Infinite
        autoPlay: false
    }
}
