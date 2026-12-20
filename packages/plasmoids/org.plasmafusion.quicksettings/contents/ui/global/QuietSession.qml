// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma Singleton

import QtQuick
import org.kde.notificationmanager as NotificationManager
import org.kde.plasma.clock
import org.kde.plasma.workspace.dbus as DBus
import "../../code/dnd.js" as Dnd

Item {
    id: session

    readonly property bool active: cookie !== 0
    property bool paused: false
    property bool busy: false
    property bool untimed: false
    property double remainingMs: 0
    property string message: ""

    property double deadline: 0
    property double cookie: 0
    property string owner: ""
    property int generation: 0
    readonly property string service: "org.freedesktop.Notifications"
    readonly property string reason: i18nc("@info notification inhibition reason", "Quiet Session")
    readonly property bool available: NotificationManager.Server.valid
    readonly property bool inhibited: NotificationManager.Server.inhibited
    readonly property bool hasSchedule: Dnd.valid(settings.notificationsInhibitedUntil)
    readonly property bool held: settings.notificationInhibitionApplications.some((name, i) =>
        name === "Plasma Fusion" && settings.notificationInhibitionReasons[i] === reason)

    NotificationManager.Settings { id: settings }

    function clear(): void {
        ++generation;
        tick.stop();
        cookie = 0;
        owner = "";
        deadline = 0;
        remainingMs = 0;
        busy = false;
        paused = false;
        untimed = false;
        message = "";
    }

    // Plasma's global Off revokes application requests too. Never reacquire after cancellation.
    onInhibitedChanged: {
        if (!inhibited && busy && !active) {
            clear();
        }
    }
    // The schedule change can arrive after Inhibit but before its reply. In that case
    // the aggregate inhibited flag never fell, even though the user just turned it off.
    onHasScheduleChanged: {
        if (!hasSchedule && busy && !active) {
            clear();
        }
    }
    onHeldChanged: {
        if (active && !busy && !held) {
            clear();
        }
    }
    onAvailableChanged: {
        if (!available && (busy || active || paused)) {
            clear();
            message = i18nc("@info:status", "Quiet Session ended because the notification service stopped.");
        }
    }

    function start(minutes: int): void {
        const duration = Dnd.quietDuration(minutes);
        if (!busy && !active && !paused && duration >= 0) {
            acquire(duration);
        }
    }

    function resume(): void {
        if (paused && !busy) {
            acquire(remainingMs);
        }
    }

    function acquire(duration: double): void {
        const request = ++generation;
        busy = true;
        message = "";
        const failed = () => {
            if (request === generation) {
                busy = false;
                message = i18nc("@info:status", "Could not start a quiet session. Use Do Not Disturb instead.");
            }
        };
        if (!available) {
            failed();
            return;
        }
        // A cookie is valid only on the server that issued it, even after a name change.
        DBus.SessionBus.asyncCall({
            service: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
            iface: "org.freedesktop.DBus", member: "GetNameOwner",
            arguments: [new DBus.string(service)], signature: "(s)"
        }, reply => {
            if (request !== generation) {
                return;
            }
            const address = String(reply.value?.value ?? reply.value);
            if (!address.startsWith(":")) {
                failed();
                return;
            }
            DBus.SessionBus.asyncCall({
                service: address, path: "/org/freedesktop/Notifications", iface: service,
                member: "Inhibit", signature: "(ssa{sv})",
                arguments: [new DBus.string("Plasma Fusion"), new DBus.string(reason), new DBus.dict({})]
            }, result => {
                const id = Number(result.value?.value ?? result.value);
                if (!Number.isInteger(id) || id <= 0 || id > 0xffffffff) {
                    failed();
                    return;
                }
                if (request !== generation) {
                    release(address, id, () => {}, () => {});
                    return;
                }
                owner = address;
                cookie = id;
                const resuming = paused;
                paused = false;
                if (!held || !inhibited) {
                    stop(resuming, i18nc("@info:status", "Could not confirm quiet mode. Check Do Not Disturb."));
                    return;
                }
                untimed = duration === 0;
                remainingMs = duration;
                deadline = untimed ? 0 : Date.now() + duration;
                busy = false;
                refresh();
            }, failed);
        }, failed);
    }

    function release(address: string, id: double, done, failed): void {
        DBus.SessionBus.asyncCall({
            service: address, path: "/org/freedesktop/Notifications", iface: service,
            member: "UnInhibit", signature: "(u)", arguments: [new DBus.uint32(id)]
        }, done, failed);
    }

    function pause(): void {
        if (active && !busy) {
            refresh();
            if (active && !busy) {
                stop(true, "");
            }
        }
    }

    function end(): void {
        if (!busy && paused) {
            clear();
        } else if (!busy && active) {
            stop(false, "");
        }
    }

    function stop(freeze: bool, explanation: string): void {
        tick.stop();
        busy = true;
        const request = ++generation;
        const finished = released => {
            if (request !== generation) {
                return;
            }
            // Only a failed call needs a cross-check. Another client can have the same name.
            if (!released && held) {
                busy = false;
                message = i18nc("@info:status", "Could not release quiet mode. Try End again.");
                return;
            }
            const left = remainingMs;
            const indefinite = untimed;
            clear();
            message = explanation;
            if (freeze) {
                paused = true;
                remainingMs = left;
                untimed = indefinite;
            }
        };
        release(owner, cookie, () => finished(true), () => finished(false));
    }

    function refresh(): void {
        if (!active || busy || untimed) {
            return;
        }
        const now = Date.now();
        remainingMs = Dnd.quietRemaining(deadline, now, remainingMs);
        // After the wall clock moves back, subsequent ticks must keep counting down.
        deadline = now + remainingMs;
        if (remainingMs <= 0) {
            end();
        } else {
            tick.interval = remainingMs % 60000 || 60000;
            tick.restart();
        }
    }
    Timer { id: tick; onTriggered: session.refresh() }
    Loader {
        active: session.active && !session.untimed
        sourceComponent: Clock {
            onDateTimeChanged: Qt.callLater(session.refresh)
        }
    }
}
