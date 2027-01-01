// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models

import "components"

// The rows of the sheet's notification history (NotificationEntry, PopupContent.qml): a Column, not
// a ListView with transitions. ListView ignores a size change of its first row while that row's add
// or displaced transition is scheduled or running (qquicklistview.cpp,
// QQuickListViewPrivate::itemGeometryChanged, Qt 6.11 and 6.12) and places the rows again only at
// the next change of the model. A new notification arrives on top and settles its height just after
// it is placed (its text wraps at the row's width), so the rows under it stayed where they were and
// were drawn over its bottom - a group's header over a card, a grouped card over the one before
// (owner report 2026-10-15). A positioner places its rows again after every size change, and its
// add and move transitions animate the same way. The sheet's list is as tall as its content and the
// sheet's Flickable scrolls it. (The tablet Notification Centre scrolls a long history itself, so
// it keeps a virtualised ListView, without view transitions.)
//
// A Column makes every row it lists, so it lists the history's first `rowLimit` rows, and "Show N
// More Notifications" under them makes the rows of up to rowLimit more notifications each time,
// until the sheet closes (notif.moreRows). With every row made, 150 notifications (owner report
// 2026-12-09, Konsole's on Arch Linux) took 1.2 s to make and each palette change 120 ms, so the
// sheet's tiles answered late. The rows made are the history's first ones, the "shown" group of the
// DelegateModel; a row's index is still its row in the history (the DelegateModel's), which the
// rows' calls use. A row that arrives or goes is made or dropped just after the change (the group
// is set again then), and the rows already made stay; a group's move to the top remakes every row
// (the history model's own way), now only the rows made.
Column {
    id: list

    required property var notif
    required property FusionPalette pal
    required property FusionMetrics metrics
    required property Motion motion
    property double now: Date.now()
    // The card menu (a long press, a right click, the Menu key on a card).
    property bool menus: false
    // The history's rows, made or not.
    readonly property int count: rowModel.items.count
    readonly property int rowLimit: 25
    // Unlisted notifications on the next page, excluding group headers.
    property int notListed: 0

    signal done()
    signal menuRequested(Item card, point at)
    // A control of this row has keyboard focus (the sheet scrolls it into view).
    signal entryFocused(Item entry)

    function updateShown() {
        const all = rowModel.items.count;
        let made = Math.min(all, list.rowLimit + list.notif.moreRows);
        // No app's group header as the last row, without its notifications under it.
        if (made < all && made > 0 && list.notif.isGroupRow(made - 1)) {
            --made;
        }
        // A row in use stays when rows arriving above it push it past the limit: keyboard focus
        // in it, or a reply being written.
        for (let i = 0; i < rows.count; ++i) {
            const row = rows.itemAt(i);
            if (row && row.index >= made && row.inUse) {
                made = row.index + 1;
            }
        }
        // A kept group header comes with its first notification: the list does not end on one.
        if (made < all && made > 0 && list.notif.isGroupRow(made - 1)) {
            ++made;
        }
        if (made > 0) {
            rowModel.items.addGroups(0, made, ["shown"]);
        }
        if (made < all) {
            rowModel.items.removeGroups(made, all - made, ["shown"]);
        }
        list.notListed = list.notif.notificationsFrom(made, list.rowLimit);
    }

    // Up to rowLimit more notifications, the button's N (group headers come with them, uncounted).
    // From the keyboard, focus goes to the first new row: the button may go, and the reader goes on
    // from there.
    function showMore() {
        const first = rows.count;
        const fromKeyboard = moreButton.activeFocus;
        const end = list.notif.rowAfterNotifications(first, list.rowLimit);
        list.notif.moreRows = Math.max(list.notif.moreRows, end - list.rowLimit);
        const row = fromKeyboard ? rows.itemAt(first) : null;
        const target = row ? row.nextItemInFocusChain(true) : null;
        if (target) {
            target.forceActiveFocus(Qt.TabFocusReason);
        }
    }

    DelegateModel {
        id: rowModel
        model: list.notif.available ? list.notif.model : null
        groups: DelegateModelGroup {
            name: "shown"
            includeByDefault: false
        }
        filterOnGroup: "shown"
        delegate: NotificationEntry {
            id: entryRow
            readonly property bool inUse: focusInside || !!card?.hasDraft
            onInUseChanged: {
                // Finish the key or send handler before dropping a displaced row.
                if (!inUse && rows.count > list.rowLimit + list.notif.moreRows) {
                    Qt.callLater(list.updateShown);
                }
            }
            width: list.width
            pal: list.pal
            metrics: list.metrics
            notif: list.notif
            now: list.now
            menus: list.menus
            onDone: list.done()
            onMenuRequested: (card, at) => list.menuRequested(card, at)
            onFocusInsideChanged: {
                if (focusInside) {
                    list.entryFocused(entryRow);
                }
            }
        }
    }
    Connections {
        target: rowModel.items
        function onChanged() {
            Qt.callLater(list.updateShown);
        }
        function onCountChanged() {
            Qt.callLater(list.updateShown);
        }
    }
    Connections {
        target: list.notif
        function onMoreRowsChanged() {
            list.updateShown();
        }
    }
    // The rows there when the list is made appear as they are (`populate`).
    Component.onCompleted: updateShown()

    Repeater {
        id: rows
        model: rowModel
    }

    TextButton {
        id: moreButton
        objectName: "moreNotifications"
        anchors.horizontalCenter: parent.horizontalCenter
        visible: list.notListed > 0
        pal: list.pal
        metrics: list.metrics
        implicitHeight: list.pal.touch ? 44 : list.metrics.px(28)
        radius: height / 2
        fontSize: 12.5
        text: i18ncp("@action:button the sheet lists the history's newest notifications first",
                     "Show %1 More Notification", "Show %1 More Notifications",
                     list.notListed)
        // The sheet scrolls it into view as it does a row (the last control of the sheet).
        onActiveFocusChanged: {
            if (activeFocus) {
                list.entryFocused(moreButton);
            }
        }
        onClicked: list.showMore()
    }

    populate: Transition {}
    add: Transition {
        enabled: list.motion.animate
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: list.motion.toggle }
    }
    // Rows moved by a row that arrives, goes or changes its height.
    move: Transition {
        enabled: list.motion.animate
        NumberAnimation { property: "y"; duration: list.motion.toggle; easing.type: list.motion.standardEasing }
    }
}
