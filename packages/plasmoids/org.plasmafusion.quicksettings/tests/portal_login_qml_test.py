#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen QML test for services/PortalLogin.qml + services/Exec.qml.

Verifies zero automatic probes, single-flight busy state, defense-in-depth URL validation,
validated launch handoff, stale-result cancellation on PORTAL -> FULL / disconnect / page close,
online -> explicit recheck without browser launch, and error recovery.

QT_QPA_PLATFORM=offscreen dbus-run-session --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
    python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_login_qml_test.py
"""

import json
import os
from pathlib import Path
import sys
import tempfile
import time

os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import (  # noqa: E402
    QCoreApplication,
    QEvent,
    QObject,
    QUrl,
    Slot,
    qInstallMessageHandler,
)
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402


SERVICES = Path(__file__).resolve().parent.parent / "contents/ui/services"
checks = 0


class Context(QObject):
    @Slot(str, str, result=str)
    def i18nc(self, context, text):
        return text


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message, flush=True)


def wait_for(predicate, message, seconds=5.0):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(20)
        if predicate():
            return
    raise AssertionError(message)


def js_list(obj, prop):
    val = obj.property(prop)
    return list(val.toVariant() if hasattr(val, "toVariant") else val or [])


HARNESS = b"""
import QtQuick

Item {
    id: root
    property bool captivePortal: false
    property bool listVisible: false
    property string connectionContext: "wifi|EnterpriseGuest|/ac/1"
    property var openedUrls: []
    property bool openerResult: true
    property int recheckCalls: 0
    property var pendingRecheckDone: null
    property bool recheckAutoFinish: true
    property bool recheckStartResult: true
    property string customCommand: ""
    property int watchdogMs: 12000
    property var execOutputs: []
    property var ephemeralLogin: null

    Exec {
        id: execBackend
        onFinished: (command, exitCode, stdout) => {
            root.execOutputs = root.execOutputs.concat([stdout]);
        }
    }

    QtObject {
        id: fakeNetwork
        function recheckPortal(done): bool {
            root.recheckCalls += 1;
            if (!root.recheckStartResult) {
                return false;
            }
            if (root.recheckAutoFinish) {
                done(true);
            } else {
                root.pendingRecheckDone = done;
            }
            return true;
        }
    }

    Component {
        id: ephemeralLoginFactory
        PortalLogin {
            captivePortal: true
            listVisible: true
            connectionContext: root.connectionContext
            execService: execBackend
            networkService: fakeNetwork
            urlOpener: url => {
                root.openedUrls = root.openedUrls.concat([url]);
                return true;
            }
        }
    }

    PortalLogin {
        id: login
        captivePortal: root.captivePortal
        listVisible: root.listVisible
        connectionContext: root.connectionContext
        execService: execBackend
        networkService: fakeNetwork
        helperCommandOverride: root.customCommand
        watchdogTimeoutMs: root.watchdogMs
        urlOpener: url => {
            root.openedUrls = root.openedUrls.concat([url]);
            return root.openerResult;
        }
    }

    readonly property bool busy: login.busy
    readonly property bool rechecking: login.rechecking
    readonly property bool launched: login.launched
    readonly property string errorMessage: login.errorMessage

    function triggerOpen(): bool { return login.openPortal(); }
    function triggerRecheck(): bool { return login.recheck(); }
    function finishRecheck(ok): void {
        if (root.pendingRecheckDone) {
            const cb = root.pendingRecheckDone;
            root.pendingRecheckDone = null;
            cb(ok);
        }
    }
    function startEphemeralOpen(): bool {
        root.ephemeralLogin = ephemeralLoginFactory.createObject(root);
        return root.ephemeralLogin ? root.ephemeralLogin.openPortal() : false;
    }
    function destroyEphemeral(): void {
        if (root.ephemeralLogin) {
            root.ephemeralLogin.destroy();
            root.ephemeralLogin = null;
        }
    }
}
"""


def write_fake_helper(home_dir, log_file, response_file):
    helper = Path(home_dir) / ".local/libexec/plasma-fusion/plasma-fusion-portal-login"
    helper.parent.mkdir(parents=True, exist_ok=True)
    helper.write_text(
        f"#!{sys.executable}\n"
        "import json, pathlib, sys, time\n"
        f"log = pathlib.Path({str(log_file)!r})\n"
        f"resp = json.loads(pathlib.Path({str(response_file)!r}).read_text())\n"
        "with log.open('a') as f:\n"
        "    f.write(' '.join(sys.argv[1:]) + '\\n')\n"
        "if resp.get('delay'):\n"
        "    time.sleep(resp['delay'])\n"
        "if 'raw' in resp:\n"
        "    sys.stdout.write(resp['raw'])\n"
        "else:\n"
        "    sys.stdout.write(json.dumps(resp['payload']) + '\\n')\n"
        "sys.exit(resp.get('exit', 0))\n",
        encoding="utf-8",
    )
    helper.chmod(0o755)
    return helper


def main():
    with tempfile.TemporaryDirectory(prefix="pf-portal-login-qml-") as home:
        os.environ["HOME"] = home
        log_file = Path(home) / "invocations.log"
        response_file = Path(home) / "response.json"
        write_fake_helper(home, log_file, response_file)

        def set_response(payload=None, *, delay=0.0, exit_code=0, raw=None):
            data = {"delay": delay, "exit": exit_code}
            if raw is not None:
                data["raw"] = raw
            else:
                data["payload"] = payload
            response_file.write_text(json.dumps(data), encoding="utf-8")

        def invocations():
            if not log_file.exists():
                return []
            return [line for line in log_file.read_text(encoding="utf-8").splitlines() if line]

        def wait_for_exec_output(needle, message, seconds=5.0):
            wait_for(lambda: any(needle in out for out in js_list(root, "execOutputs")), message, seconds=seconds)

        app = QGuiApplication(sys.argv[:1])
        engine = QQmlEngine()
        context = Context()
        engine.rootContext().setContextObject(context)
        component = QQmlComponent(engine)
        component.setData(HARNESS, QUrl.fromLocalFile(str(SERVICES / "PortalLoginHarness.qml")))
        root = component.create()
        check(root is not None, "PortalLogin harness loads (%s)" % "; ".join(e.toString() for e in component.errors()))

        # 1. Opening and toggling captivePortal passively makes zero helper calls.
        root.setProperty("listVisible", True)
        root.setProperty("captivePortal", True)
        QTest.qWait(100)
        check(invocations() == [] and js_list(root, "openedUrls") == [] and root.property("busy") is False,
              "showing a captive portal makes zero automatic helper or browser calls")

        # 2. Single-flight busy state + validated HTTPS launch handoff.
        set_response(
            {"status": "open", "url": "https://na.network-auth.com/splash/grant?x=1", "source": "http-redirect"},
            delay=0.25,
        )
        check(root.triggerOpen() is True, "first Sign in gesture starts resolution")
        check(root.property("busy") is True, "busy state is set while resolving")
        check(root.triggerOpen() is False, "double-click while busy is ignored (single-flight)")
        wait_for(lambda: root.property("busy") is False, "resolution completed")
        check(invocations() == ["resolve"], "helper ran exactly once with constant 'resolve' argument")
        check(js_list(root, "openedUrls") == ["https://na.network-auth.com/splash/grant?x=1"],
              "validated HTTPS sign-in URL handed to browser opener")
        check(root.property("launched") is True and root.property("errorMessage") == "",
              "launched state set with no error")

        # 3. Stale-result cancellation on PORTAL -> FULL mid-flight.
        root.setProperty("openedUrls", [])
        set_response({"status": "open", "url": "https://late.example/splash"}, delay=0.25)
        check(root.triggerOpen() is True, "start resolution before PORTAL -> FULL transition")
        QTest.qWait(50)
        root.setProperty("captivePortal", False)
        check(root.property("busy") is False, "clearing captivePortal immediately cancels busy state")
        wait_for_exec_output("https://late.example/splash",
                             "late helper reply after PORTAL -> FULL arrived")
        check(js_list(root, "openedUrls") == [],
              "late helper result after PORTAL -> FULL does NOT open a browser")

        # 4. Stale-result cancellation on disconnect / network switch mid-flight.
        root.setProperty("captivePortal", True)
        set_response({"status": "open", "url": "https://stale-net.example/splash"}, delay=0.25)
        check(root.triggerOpen() is True, "start resolution before network switch")
        QTest.qWait(50)
        root.setProperty("connectionContext", "wifi|OtherWifi|/ac/2")
        check(root.property("busy") is False, "network switch immediately cancels busy state")
        wait_for_exec_output("https://stale-net.example/splash",
                             "late helper reply after network switch arrived")
        check(js_list(root, "openedUrls") == [],
              "late helper result after network switch does NOT open a browser")

        # 5. Stale-result cancellation on page close mid-flight.
        set_response({"status": "open", "url": "https://closed-page.example/splash"}, delay=0.25)
        check(root.triggerOpen() is True, "start resolution before page close")
        QTest.qWait(50)
        root.setProperty("listVisible", False)
        check(root.property("busy") is False, "closing page immediately cancels busy state")
        wait_for_exec_output("https://closed-page.example/splash",
                             "late helper reply after page close arrived")
        check(js_list(root, "openedUrls") == [],
              "late helper result after page close does NOT open a browser")

        # 6. Helper reporting 'online' opens no browser and triggers one explicit recheck.
        root.setProperty("listVisible", True)
        root.setProperty("recheckCalls", 0)
        set_response({"status": "online", "source": "http-probe"})
        check(root.triggerOpen() is True, "start resolution when network is already online")
        wait_for(lambda: root.property("busy") is False, "online resolution completed")
        check(js_list(root, "openedUrls") == [] and root.property("recheckCalls") == 1,
              "online helper result opens nothing and requests one explicit NM connectivity check")

        # 7. Defense-in-depth rejects malicious/HSTS URLs even if returned by helper.
        for bad_url in ("javascript:alert(1)", "file:///etc/passwd", "http://fedoraproject.org/static/hotspot.txt"):
            set_response({"status": "open", "url": bad_url})
            check(root.triggerOpen() is True, f"trigger open for malicious url test ({bad_url})")
            wait_for(lambda: root.property("busy") is False, "malicious url attempt finished")
            check(js_list(root, "openedUrls") == [] and len(root.property("errorMessage")) > 0,
                  f"QML validator rejected {bad_url} and showed inline error")

        # 8. Timeout/error/missing_helper/opener failure set inline message and allow clean retry.
        set_response({"status": "error", "code": "timeout"})
        check(root.triggerOpen() is True, "trigger timeout case")
        wait_for(lambda: root.property("busy") is False, "timeout case finished")
        check("Timed out" in root.property("errorMessage"), "timeout error message shown")
        set_response({"status": "error", "code": "missing_helper"})
        check(root.triggerOpen() is True, "trigger missing helper case")
        wait_for(lambda: root.property("busy") is False, "missing helper case finished")
        check("not installed" in root.property("errorMessage"), "missing helper message shown")
        root.setProperty("openerResult", False)
        set_response({"status": "open", "url": "https://browser-fail.example/login"})
        check(root.triggerOpen() is True, "trigger browser launch failure case")
        wait_for(lambda: root.property("busy") is False, "browser launch failure finished")
        check("Could not open your browser" in root.property("errorMessage")
              and root.property("launched") is False,
              "browser launch failure reports inline error without marking launched")
        root.setProperty("openerResult", True)
        root.setProperty("openedUrls", [])
        set_response({"status": "open", "url": "https://recovered.example/login"})
        check(root.triggerOpen() is True, "retry after error is allowed")
        wait_for(lambda: root.property("busy") is False, "retry finished")
        check(js_list(root, "openedUrls") == ["https://recovered.example/login"]
              and root.property("launched") is True
              and root.property("errorMessage") == "",
              "retry after error succeeds and clears error message")

        # A failing retry after a previous launch clears stale launched state.
        set_response({"status": "error", "code": "network"})
        check(root.triggerOpen() is True and root.property("launched") is False,
              "starting a new Sign in clears previous launched state immediately")
        wait_for(lambda: root.property("busy") is False, "failing retry finished")
        check(root.property("launched") is False
              and "Could not reach" in root.property("errorMessage"),
              "failed retry keeps launched false alongside the inline error")

        # 9. Explicit Recheck button single-flight guard and failure feedback.
        root.setProperty("recheckAutoFinish", False)
        root.setProperty("recheckStartResult", True)
        root.setProperty("recheckCalls", 0)
        invocations_before = len(invocations())
        check(root.triggerRecheck() is True and root.property("rechecking") is True,
              "explicit recheck starts and sets rechecking=true")
        check(root.triggerRecheck() is False and root.property("recheckCalls") == 1,
              "second recheck while in-flight is ignored")
        check(root.triggerOpen() is False and len(invocations()) == invocations_before,
              "Sign in is refused while a Recheck is already in flight")
        root.finishRecheck(True)
        check(root.property("rechecking") is False and root.property("errorMessage") == "",
              "successful recheck clears rechecking with no error")

        check(root.triggerRecheck() is True and root.property("rechecking") is True,
              "start recheck before D-Bus failure")
        root.finishRecheck(False)
        check(root.property("rechecking") is False
              and "Could not recheck" in root.property("errorMessage"),
              "failed recheck surfaces an inline error message")

        root.setProperty("recheckStartResult", False)
        check(root.triggerRecheck() is False
              and root.property("rechecking") is False
              and "Could not recheck" in root.property("errorMessage"),
              "refused recheck dispatch reports inline error")
        root.setProperty("recheckStartResult", True)

        # Deliberate cancellation during an in-flight recheck stays silent.
        check(root.triggerRecheck() is True and root.property("rechecking") is True,
              "start recheck before deliberate cancellation")
        root.setProperty("listVisible", False)
        root.finishRecheck(False)
        check(root.property("rechecking") is False and root.property("errorMessage") == "",
              "deliberate cancellation of an in-flight recheck stays silent")
        root.setProperty("listVisible", True)

        # 10. Watchdog clears stuck helper and discards late reply.
        root.setProperty("openedUrls", [])
        root.setProperty("watchdogMs", 120)
        set_response({"status": "open", "url": "https://too-late.example/login"}, delay=0.35)
        check(root.triggerOpen() is True and root.property("busy") is True,
              "watchdog test starts slow helper resolution")
        wait_for(lambda: root.property("busy") is False, "watchdog cleared busy state")
        check("Timed out" in root.property("errorMessage") and js_list(root, "openedUrls") == [],
              "watchdog reports timeout error without launching a browser")
        wait_for_exec_output("https://too-late.example/login",
                             "late helper reply after watchdog timeout arrived")
        check(js_list(root, "openedUrls") == [],
              "late helper reply arriving after watchdog timeout is discarded")
        root.setProperty("watchdogMs", 12000)

        # 11. Destroying only PortalLogin while Exec stays alive delivers the late reply with zero QML errors.
        diagnostics = []

        def on_qt_message(_mode, _ctx, message):
            diagnostics.append(message)

        prev_handler = qInstallMessageHandler(on_qt_message)
        try:
            root.setProperty("openedUrls", [])
            set_response({"status": "open", "url": "https://after-destroy.example/login"}, delay=0.2)
            check(root.startEphemeralOpen() is True, "ephemeral PortalLogin started helper resolution")
            QTest.qWait(30)
            root.destroyEphemeral()
            QCoreApplication.sendPostedEvents(None, QEvent.DeferredDelete)
            wait_for_exec_output("https://after-destroy.example/login",
                                 "Exec delivered late helper reply after PortalLogin destruction")
            QTest.qWait(30)
            js_errors = [m for m in diagnostics if "TypeError" in m or "ReferenceError" in m]
            check(js_errors == [] and js_list(root, "openedUrls") == [],
                  f"late callback after destroying only PortalLogin raises no JS error ({js_errors})")
        finally:
            qInstallMessageHandler(prev_handler)

        root.deleteLater()
        QCoreApplication.sendPostedEvents(root, QEvent.DeferredDelete)
        del engine, app
    print(f"Portal login QML service: {checks} checks, 0 failures", flush=True)


if __name__ == "__main__":
    main()
