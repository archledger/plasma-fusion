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
    // A request that is no longer the session's and could not be returned.
    readonly property bool kept: leftoverCookie !== 0

    property double deadline: 0
    property double cookie: 0
    property string owner: ""
    // The kept request and the server that issued it. Start, Resume, Pause and End return it, and
    // End alone when no session is left. It is dropped when Plasma no longer lists it or its
    // server stops. Each attempt returns it before it asks and waits for every reply, so one at
    // most is kept.
    property double leftoverCookie: 0
    property string leftoverOwner: ""
    // "start" or "resume" while the session asks for its request.
    property string acquiring: ""
    // Do Not Disturb changed meanwhile. The attempt stops once its pending reply is handled.
    property bool interrupted: false
    // The message that reports the kept request. It goes with the request.
    property string keptText: ""
    property int generation: 0
    readonly property string service: "org.freedesktop.Notifications"
    readonly property string reason: i18nc("@info notification inhibition reason", "Quiet Session")
    readonly property bool available: NotificationManager.Server.valid
    readonly property bool inhibited: NotificationManager.Server.inhibited
    readonly property bool hasSchedule: Dnd.valid(settings.notificationsInhibitedUntil)
    readonly property bool held: settings.notificationInhibitionApplications.some((name, i) =>
        name === "Plasma Fusion" && settings.notificationInhibitionReasons[i] === reason)
    readonly property string leftoverError: i18nc("@info:status", "Could not release the earlier quiet mode request. Try again.")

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
        acquiring = "";
        interrupted = false;
    }

    function forgetLeftover(): void {
        leftoverCookie = 0;
        leftoverOwner = "";
        if (!busy && message === keptText) {
            message = "";
        }
    }

    function reportKept(why: string): void {
        keptText = why === "" ? leftoverError
            : i18nc("@info:status an explanation, then that an earlier request could not be released", "%1 %2", why, leftoverError);
        message = keptText;
    }

    // Plasma's global Off revokes application requests and clears the schedule. A schedule that
    // ends, another application's request that is released, or the session's own kept request
    // being returned lowers the same flags, and none of them can be told apart here. So a pending
    // Start or Resume stops on any of them: a late grant goes back to the server that issued it,
    // nothing is requested again, and a Resume keeps its break.
    onInhibitedChanged: {
        if (!inhibited) {
            interrupt();
        }
    }
    // The schedule change can arrive after Inhibit but before its reply. In that case
    // the aggregate inhibited flag never fell, even though the user just turned it off.
    onHasScheduleChanged: {
        if (!hasSchedule) {
            interrupt();
        }
    }
    onHeldChanged: {
        if (held) {
            return;
        }
        // Revoked, by global Off for example: nothing is left to release.
        if (kept) {
            forgetLeftover();
        }
        if (active && !busy) {
            clear();
        }
    }
    onAvailableChanged: {
        if (!available) {
            // A request ends with the server that issued it.
            forgetLeftover();
            if (busy || active || paused) {
                clear();
                message = i18nc("@info:status", "Quiet Session ended because the notification service stopped.");
            }
        }
    }

    function interrupt(): void {
        if (busy && acquiring !== "") {
            interrupted = true;
        }
    }

    function start(minutes: int): void {
        const duration = Dnd.quietDuration(minutes);
        if (!busy && !active && !paused && duration >= 0) {
            begin("start", duration);
        }
    }

    function resume(): void {
        if (paused && !busy) {
            begin("resume", remainingMs);
        }
    }

    // One attempt at a time: busy holds every action until each reply of this one is handled,
    // and D-Bus answers every call, with an error once it times out.
    function begin(kind: string, duration: double): void {
        const request = ++generation;
        busy = true;
        acquiring = kind;
        interrupted = false;
        message = "";
        returnLeftover(request, () => acquire(request, duration));
    }

    // A paused session keeps its break until Plasma confirms the new request.
    function acquire(request: int, duration: double): void {
        const failed = () => halt(request, i18nc("@info:status", "Could not start a quiet session. Use Do Not Disturb instead."), true);
        if (interrupted || !available) {
            failed();
            return;
        }
        // A cookie is valid only on the server that issued it, even after a name change.
        DBus.SessionBus.asyncCall({
            service: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
            iface: "org.freedesktop.DBus", member: "GetNameOwner",
            arguments: [new DBus.string(service)], signature: "(s)"
        }, reply => {
            const address = String(reply.value?.value ?? reply.value);
            if (request !== generation || interrupted || !address.startsWith(":")) {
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
                    // The service stopped meanwhile, and its requests with it.
                    release(address, id, () => {}, () => {});
                    return;
                }
                if (interrupted || !held || !inhibited) {
                    // Interrupted, or listed without being applied. The request goes back, and a
                    // Resume stays paused, also when it cannot be returned.
                    returnGrant(request, address, id, returned =>
                        halt(request, i18nc("@info:status", "Could not confirm quiet mode. Check Do Not Disturb."), returned));
                    return;
                }
                owner = address;
                cookie = id;
                paused = false;
                acquiring = "";
                untimed = duration === 0;
                remainingMs = duration;
                deadline = untimed ? 0 : Date.now() + duration;
                busy = false;
                refresh();
            }, failed);
        }, failed);
    }

    // Ends an attempt that did not run. A Resume stays paused with its break.
    function halt(request: int, why: string, returned: bool): void {
        if (request !== generation) {
            return;
        }
        const text = !interrupted ? why
            : acquiring === "resume" ? i18nc("@info:status", "Do Not Disturb changed while the session was resuming, so it is still paused.")
            : i18nc("@info:status", "Do Not Disturb changed while the session was starting, so it did not start.");
        busy = false;
        acquiring = "";
        interrupted = false;
        if (returned) {
            message = text;
        } else {
            reportKept(text);
        }
    }

    function release(address: string, id: double, done, failed): void {
        DBus.SessionBus.asyncCall({
            service: address, path: "/org/freedesktop/Notifications", iface: service,
            member: "UnInhibit", signature: "(u)", arguments: [new DBus.uint32(id)]
        }, done, failed);
    }

    // Returns a request that is not the session's, on the server that issued it. One that cannot
    // be returned while Plasma still lists it is kept. The attempt that asked for it returned any
    // earlier one first, so nothing else is kept then. An attempt that ended meanwhile, as its
    // service stopped, keeps nothing: the request stays with that service.
    function returnGrant(request: int, address: string, id: double, done): void {
        release(address, id, () => done(true), () => {
            // Only a failed call needs a cross-check. Another client can have the same name.
            if (!held) {
                done(true);
                return;
            }
            if (request === generation && !kept) {
                leftoverOwner = address;
                leftoverCookie = id;
            }
            done(false);
        });
    }

    // Returns the kept request before anything else. If that fails, the action stops there.
    function returnLeftover(request: int, next): void {
        if (!kept) {
            next();
            return;
        }
        const address = leftoverOwner;
        const id = leftoverCookie;
        const settled = returned => {
            if (returned && leftoverCookie === id && leftoverOwner === address) {
                forgetLeftover();
            }
            if (request !== generation) {
                return;
            }
            if (!returned) {
                busy = false;
                acquiring = "";
                interrupted = false;
                reportKept("");
                return;
            }
            next();
        };
        release(address, id, () => settled(true), () => settled(!held));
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
        if (busy) {
            return;
        }
        if (active) {
            stop(false, "");
        } else if (paused || kept) {
            // End discards the break, after returning any request kept from a failure.
            const request = ++generation;
            busy = true;
            message = "";
            returnLeftover(request, () => clear());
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
            if (kept) {
                // A request kept from an earlier failure goes with the session's own. If it cannot
                // be returned, a paused session keeps its break and the request.
                const next = ++generation;
                busy = true;
                returnLeftover(next, () => {
                    busy = false;
                });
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
