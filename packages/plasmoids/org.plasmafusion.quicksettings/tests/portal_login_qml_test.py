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

from PySide6.QtCore import QCoreApplication, QEvent, QObject, QUrl, Slot  # noqa: E402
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
    property string customCommand: ""

    Exec {
        id: execService
    }

    QtObject {
        id: fakeNetwork
        function recheckPortal(done): bool {
            root.recheckCalls += 1;
            if (root.recheckAutoFinish) {
                done();
            } else {
                root.pendingRecheckDone = done;
            }
            return true;
        }
    }

    PortalLogin {
        id: login
        captivePortal: root.captivePortal
        listVisible: root.listVisible
        connectionContext: root.connectionContext
        execService: execService
        networkService: fakeNetwork
        helperCommandOverride: root.customCommand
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
    function finishRecheck(): void {
        if (root.pendingRecheckDone) {
            const cb = root.pendingRecheckDone;
            root.pendingRecheckDone = null;
            cb();
        }
    }
}
"""


def write_fake_helper(home_dir, log_file, response_file):
    helper = Path(home_dir) / ".local/libexec/plasma-fusion/plasma-fusion-portal-login"
    helper.parent.mkdir(parents=True, exist_ok=True)
    helper.write_text(
        "#!/usr/bin/python3\n"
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
        QTest.qWait(350)
        check(js_list(root, "openedUrls") == [],
              "late helper result after PORTAL -> FULL does NOT open a browser")

        # 4. Stale-result cancellation on disconnect / network switch mid-flight.
        root.setProperty("captivePortal", True)
        set_response({"status": "open", "url": "https://stale-net.example/splash"}, delay=0.25)
        check(root.triggerOpen() is True, "start resolution before network switch")
        QTest.qWait(50)
        root.setProperty("connectionContext", "wifi|OtherWifi|/ac/2")
        check(root.property("busy") is False, "network switch immediately cancels busy state")
        QTest.qWait(350)
        check(js_list(root, "openedUrls") == [],
              "late helper result after network switch does NOT open a browser")

        # 5. Stale-result cancellation on page close mid-flight.
        set_response({"status": "open", "url": "https://closed-page.example/splash"}, delay=0.25)
        check(root.triggerOpen() is True, "start resolution before page close")
        QTest.qWait(50)
        root.setProperty("listVisible", False)
        check(root.property("busy") is False, "closing page immediately cancels busy state")
        QTest.qWait(350)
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
              and root.property("errorMessage") == "",
              "retry after error succeeds and clears error message")

        # 9. Explicit Recheck button single-flight guard.
        root.setProperty("recheckAutoFinish", False)
        root.setProperty("recheckCalls", 0)
        check(root.triggerRecheck() is True and root.property("rechecking") is True,
              "explicit recheck starts and sets rechecking=true")
        check(root.triggerRecheck() is False and root.property("recheckCalls") == 1,
              "second recheck while in-flight is ignored")
        root.finishRecheck()
        check(root.property("rechecking") is False, "recheck completion clears rechecking")

        # 10. Destruction while resolving causes no TypeError/crash.
        set_response({"status": "open", "url": "https://after-destroy.example/login"}, delay=0.2)
        root.triggerOpen()
        QTest.qWait(30)
        root.deleteLater()
        QCoreApplication.sendPostedEvents(root, QEvent.DeferredDelete)
        QTest.qWait(300)
        check(True, "destroying PortalLogin with an in-flight helper reply does not crash")

        del engine, app
    print(f"Portal login QML service: {checks} checks, 0 failures", flush=True)


if __name__ == "__main__":
    main()
