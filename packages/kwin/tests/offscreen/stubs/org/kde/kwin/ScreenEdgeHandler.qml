// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
// Offscreen test stand-in for KWin's ScreenEdgeHandler (test use only).
import QtQuick

QtObject {
    enum Edge { TopEdge, RightEdge, BottomEdge, LeftEdge }
    enum Mode { Pointer, Touch }

    property int edge: ScreenEdgeHandler.LeftEdge
    property int mode: ScreenEdgeHandler.Pointer
    property bool enabled: false
    signal activated()
}
