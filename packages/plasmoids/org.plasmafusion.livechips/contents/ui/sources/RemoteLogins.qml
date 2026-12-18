// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.workspace.dbus as DBus

import "../../code/chips.js" as Chips

// Who is signed in to this computer from elsewhere: systemd-logind's sessions (any user) with
// Remote=yes, sshd's and Tailscale SSH's among them, not those closing (Chips.remoteLogins). Read
// again when logind adds or removes a session, and every minute while one is shown (logind does
// not announce a session's move to "closing"). Offers Disconnect via `loginctl terminate-session`
// only after strict session ID validation, letting Polkit prompt natively.
Item {
    id: logins

    // Debug output for tests: QT_LOGGING_RULES="org.plasmafusion.livechips.debug=true".
    LoggingCategory {
        id: log
        name: "org.plasmafusion.livechips"
        defaultLogLevel: LoggingCategory.Warning
    }

    // [{ id, user, host, service, tty, type, leader, uid, ssh, since (ms), canDisconnect }], oldest first.
    property var sessions: []
    readonly property bool inUse: sessions.length > 0

    property int serial: 0

    QtObject {
        id: life
        property bool alive: true
    }

    // Plasma's workspace.dbus wraps typed D-Bus values (int32/uint32/uint64/string) in a gadget with .value.
    function unwrap(value): var {
        return value !== null && value !== undefined && typeof value === "object" && value.value !== undefined ? value.value : value;
    }
    function str(value): string {
        const v = unwrap(value);
        return v === undefined || v === null ? "" : String(v);
    }
    function num(value, fallback): real {
        const v = unwrap(value);
        if (v === undefined || v === null || v === "") {
            return fallback;
        }
        const n = Number(v);
        return isFinite(n) ? n : fallback;
    }

    function reload(): void {
        if (!life.alive) {
            return;
        }
        const run = ++serial;
        const current = life;
        DBus.SystemBus.asyncCall({
            "service": "org.freedesktop.login1",
            "path": "/org/freedesktop/login1",
            "iface": "org.freedesktop.login1.Manager",
            "member": "ListSessions",
            "signature": "()"
        }, reply => {
            if (!current || !current.alive) {
                return;
            }
            // a(susso): id, uid, user, seat, object path.
            const list = (reply && reply.value) ? reply.value : [];
            const found = [];
            let left = list.length;
            if (left === 0) {
                logins.publish(run, found);
                return;
            }
            for (const s of list) {
                const path = logins.str(s[4]);
                DBus.SystemBus.asyncCall({
                    "service": "org.freedesktop.login1",
                    "path": path,
                    "iface": "org.freedesktop.DBus.Properties",
                    "member": "GetAll",
                    "arguments": [new DBus.string("org.freedesktop.login1.Session")],
                    "signature": "(s)"
                }, props => {
                    if (!current || !current.alive) {
                        return;
                    }
                    const p = (props && props.value) ? props.value : {};
                    const userStruct = logins.unwrap(p.User);
                    const uidFallback = (userStruct && userStruct.length > 0) ? logins.num(userStruct[0], -1) : -1;
                    found.push({
                        id: logins.str(s[0]),
                        uid: logins.num(s[1], uidFallback),
                        user: logins.str(p.Name || s[2]),
                        remote: logins.unwrap(p.Remote) === true,
                        remoteHost: logins.str(p.RemoteHost),
                        service: logins.str(p.Service),
                        state: logins.str(p.State),
                        tty: logins.str(p.TTY),
                        type: logins.str(p.Type),
                        leader: logins.num(p.Leader, 0),
                        since: logins.num(p.Timestamp, 0)
                    });
                    if (--left === 0) {
                        logins.publish(run, found);
                    }
                }, () => {
                    if (!current || !current.alive) {
                        return;
                    }
                    if (--left === 0) {
                        logins.publish(run, found);
                    }
                });
            }
        }, reply => {
            if (!current || !current.alive) {
                return;
            }
            console.debug(log, "livechips: no systemd-logind (" + logins.str(reply && reply.error && reply.error.message) + ")");
        });
    }

    function publish(run: int, found: var): void {
        if (run !== serial) {
            return;
        }
        const next = Chips.remoteLogins(found);
        if (JSON.stringify(next) !== JSON.stringify(sessions)) {
            sessions = next;
            console.debug(log, "livechips: remote logins " + JSON.stringify(next));
        }
    }

    property string pendingDisconnectId: ""

    Timer {
        id: confirmTimer
        interval: 5000
        repeat: false
        onTriggered: logins.pendingDisconnectId = ""
    }

    function cancelDisconnect(): void {
        pendingDisconnectId = "";
        confirmTimer.stop();
    }

    // Two-step confirmation gate shared by both the panel and Dynamic Island: the first click arms
    // confirmation (5 s timeout), and only a second click for the same validated session ID runs
    // `loginctl terminate-session -- <id>`.
    function requestDisconnect(id: string): bool {
        if (!Chips.isValidSessionId(id)) {
            console.warn(log, "livechips: refusing to terminate invalid session id: " + JSON.stringify(str(id)));
            cancelDisconnect();
            return false;
        }
        if (pendingDisconnectId !== id) {
            pendingDisconnectId = id;
            confirmTimer.restart();
            return false;
        }
        cancelDisconnect();
        return disconnectSession(id);
    }

    function disconnectSession(id: string): bool {
        if (!Chips.isValidSessionId(id)) {
            console.warn(log, "livechips: refusing to terminate invalid session id: " + JSON.stringify(str(id)));
            return false;
        }
        console.debug(log, "livechips: terminate remote session " + id);
        const current = life;
        exec.run("loginctl terminate-session -- " + id, (code, out) => {
            if (!current || !current.alive) {
                return;
            }
            if (code !== 0) {
                console.warn(log, "livechips: loginctl terminate-session failed (" + code + ") for " + id);
            }
            logins.reload();
        });
        return true;
    }

    Exec {
        id: exec
    }

    DBus.SignalWatcher {
        busType: DBus.BusType.System
        service: "org.freedesktop.login1"
        path: "/org/freedesktop/login1"
        iface: "org.freedesktop.login1.Manager"
        function dbusSessionNew(id, path) { logins.reload(); }
        function dbusSessionRemoved(id, path) { logins.reload(); }
    }
    Timer {
        interval: 60000
        repeat: true
        running: logins.inUse
        onTriggered: logins.reload()
    }
    Component.onCompleted: reload()
    Component.onDestruction: {
        life.alive = false;
        ++serial;
    }
}
