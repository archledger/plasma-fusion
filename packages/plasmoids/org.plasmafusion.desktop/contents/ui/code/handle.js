/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    When a desktop card puts its edit handle (drag, configure, remove) back: Plasma closes it 500 ms
    after a hover ends even in edit mode (ItemContainer::hoverLeaveEvent, plasma-workspace 6.8.3)
    and when the card loses focus (BasicAppletContainer), and a card added during edit mode never
    sees edit mode start. Not while the card is leaving for another containment: the move closes
    the handle (cancelEdit) so that the drag image is taken without it, and the grab happens at the
    next frame, after a handle put back from Qt.callLater. Tested by tests/handle.test.js (node).
*/
.pragma library

function keepHandle(itemEditMode, layoutEditMode, coronaEditMode, leaving) {
    return !itemEditMode && layoutEditMode && coronaEditMode && !leaving;
}
