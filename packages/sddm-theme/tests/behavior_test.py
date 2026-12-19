#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Drive the shipped QML with Qt key events and SDDM-shaped stand-ins, never a daemon.

QT_QPA_PLATFORM=offscreen python3 packages/sddm-theme/tests/behavior_test.py
Requires PySide6. No authentication, power action, live session or user data is accessed.
"""

import os
from pathlib import Path
import subprocess
import sys
import tempfile

os.environ["QT_QPA_PLATFORM"] = "offscreen"
# The theme's cross-screen lock is a QSettings file; keep every test run's state isolated.
os.environ["XDG_CONFIG_HOME"] = tempfile.mkdtemp(prefix="pf-sddm-config-")

from PySide6.QtCore import (  # noqa: E402
    QAbstractListModel, QDate, QLocale, QMetaObject, QModelIndex, QObject, QPoint, Property, Qt,
    QUrl, Signal, Slot,
)
from PySide6.QtGui import (  # noqa: E402
    QAccessible, QAccessibleActionInterface, QColor, QFontDatabase, QGuiApplication, QImage,
    QInputMethod, QInputMethodEvent,
)
from PySide6.QtQml import QQmlExpression, qmlContext  # noqa: E402
from PySide6.QtQuick import QQuickView, QSGRendererInterface  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

HERE = Path(__file__).resolve().parent.parent
checks = 0
failures = 0


def check(ok, message):
    global checks, failures
    checks += 1
    failures += not ok
    print(("PASS " if ok else "FAIL ") + message)


class Model(QAbstractListModel):
    roles = {Qt.UserRole + i: role.encode() for i, role in enumerate(
        ("name", "realName", "icon", "homeDir", "exec", "comment", "needsPassword"))}

    def __init__(self, rows):
        super().__init__()
        self.rows = rows
        self.last_index = 0

    def reset_rows(self, rows, during_reset=None):
        self.beginResetModel()
        self.rows = rows
        if during_reset:
            during_reset()
        self.endResetModel()

    def rename_row(self, row, name):
        self.rows[row]["name"] = name
        role = next(role for role, value in self.roles.items() if value == b"name")
        self.dataChanged.emit(self.index(row, 0), self.index(row, 0), [role])

    def roleNames(self):
        return self.roles

    def rowCount(self, parent=QModelIndex()):
        return 0 if parent.isValid() else len(self.rows)

    def data(self, index, role):
        if not index.isValid() or not 0 <= index.row() < len(self.rows):
            return None
        return self.rows[index.row()].get(self.roles[role].decode(), "") if role in self.roles else None

    count = Property(int, lambda self: len(self.rows), constant=True)
    lastIndex = Property(int, lambda self: self.last_index, constant=True)


class Layout(QObject):
    def __init__(self, name):
        super().__init__()
        self.name = name

    shortName = Property(str, lambda self: self.name, constant=True)
    longName = Property(str, lambda self: self.name, constant=True)


class Keyboard(QObject):
    changed = Signal()

    def __init__(self):
        super().__init__()
        self.choices = [Layout("<b>EN</b>"), Layout("FR")]
        self.current = 0
        self.caps = False

    def set_current(self, value):
        self.current = value
        self.changed.emit()

    layouts = Property("QVariantList", lambda self: self.choices, constant=True)
    currentLayout = Property(int, lambda self: self.current, set_current, notify=changed)
    capsLock = Property(bool, lambda self: self.caps, notify=changed)


class Proxy(QObject):
    loginFailed = Signal()
    loginSucceeded = Signal()
    informationMessage = Signal(str)
    hostName = Property(str, lambda self: "test-host", constant=True)
    canSuspend = Property(bool, lambda self: True, constant=True)
    canReboot = Property(bool, lambda self: True, constant=True)
    canPowerOff = Property(bool, lambda self: True, constant=True)

    def __init__(self):
        super().__init__()
        self.actions = []
        self.logins = []

    @Slot()
    def suspend(self):
        self.actions.append("sleep")

    @Slot()
    def reboot(self):
        self.actions.append("restart")

    @Slot()
    def powerOff(self):
        self.actions.append("power")

    @Slot(str, str, int)
    def login(self, user, password, session):
        self.logins.append((user, password, session))


class Config(QObject):
    def __init__(self, background):
        super().__init__()
        self.image = background

    background = Property(str, lambda self: self.image, constant=True)


class Screen(QObject):
    changed = Signal()

    def __init__(self, primary):
        super().__init__()
        self.value = primary

    def set_primary(self, value):
        self.value = value
        self.changed.emit()

    primary = Property(int, lambda self: self.value, notify=changed)


def walk(item):
    yield item
    for child in item.childItems():
        yield from walk(child)


def accessible(item):
    context = qmlContext(item)
    # Flickable's native contentItem has no QML context. Do not pass null to QQmlExpression;
    # its QML-authored descendants still carry the accessible names the test searches for.
    if context is None:
        return ""
    value, _ = QQmlExpression(context, item, "Accessible.name").evaluate()
    return value or ""


def find(root, name):
    return next(item for item in walk(root) if accessible(item) == name)


def plain_labels(root, text):
    labels = [item for item in walk(root)
              if item.property("text") == text and item.metaObject().indexOfProperty("textFormat") >= 0]
    return bool(labels) and all(QQmlExpression(qmlContext(item), item,
                                              "textFormat === Text.PlainText").evaluate()[0]
                                for item in labels)


def rendered_text(root, text):
    return next(item for item in walk(root)
                if item.property("text") == text and item.metaObject().indexOfProperty("lineCount") >= 0)


def visible_initial(root, letter):
    return any(item.property("text") == letter and item.isVisible()
               and item.metaObject().indexOfProperty("textFormat") >= 0 for item in walk(root))


def press(view, item, key, modifier=Qt.NoModifier):
    item.forceActiveFocus()
    QTest.keyClick(view, key, modifier)
    QTest.qWait(10)


def activate(item):
    """Invoke the accessibility Press action, not a key or pointer shortcut."""
    interface = QAccessible.queryAccessibleInterface(item)
    actions = interface.actionInterface() if interface is not None else None
    press_name = QAccessibleActionInterface.pressAction()
    available = actions is not None and press_name in actions.actionNames()
    check(available, f"assistive press is available for {accessible(item) or 'control'}")
    if not available:
        return
    actions.doAction(press_name)
    QTest.qWait(10)


def reachable(view, start, target):
    start.forceActiveFocus()
    for _ in range(50):
        QTest.keyClick(view, Qt.Key_Tab)
        if view.activeFocusItem() == target:
            return True
    return False


def main():
    app = QGuiApplication(sys.argv)
    # The greeter draws in the theme's own fonts, which the packages install for every user
    # (/usr/share/fonts/plasma-fusion). A build host has other fonts, so the measurements below
    # (the power labels' widths) load the same static files tools/build.d/10-foundation.sh installs;
    # without them Fedora's build measured Noto Sans, and Debian's and Ubuntu's DejaVu Sans, whose
    # wider "Shut down" made its button 60 px.
    font_files = sorted((HERE.parent.parent / "fonts").glob("*/static/*.ttf"))
    font_ids = [QFontDatabase.addApplicationFont(str(f)) for f in font_files]
    check(bool(font_files) and min(font_ids) >= 0
          and {"Manrope", "Space Grotesk"} <= set(QFontDatabase.families()),
          f"the theme's fonts load ({len(font_files)} files: Manrope, Space Grotesk)")
    with tempfile.TemporaryDirectory(prefix="sddm-behavior-") as tmp:
        image = QImage(32, 32, QImage.Format_RGB32)
        image.fill(QColor("#aabbcc"))
        avatar = str(Path(tmp) / "avatar.png")
        image.save(avatar)
        missing_avatar = str(Path(tmp) / "missing-avatar.png")
        invalid_avatar = str(Path(tmp) / "invalid-avatar.png")
        Path(invalid_avatar).write_bytes(b"not an image")
        broken_urls = [QUrl.fromLocalFile(p).toString() for p in (missing_avatar, invalid_avatar)]
        subprocess.run(["bash", str(HERE / "build.sh"), tmp, avatar], check=True)
        # Stand-ins for QtQuick.VirtualKeyboard, first on the import path, so the result does not
        # depend on whether the real module is installed: one with InputPanel (a 300 px keyboard
        # that reports `active`), one without it (as a greeter without the module).
        stubs = {}
        for kind, types in (("keyboard", "InputPanel 1.0 InputPanel.qml\n"), ("nokeyboard", "")):
            module = Path(tmp) / kind / "QtQuick/VirtualKeyboard"
            module.mkdir(parents=True)
            (module / "qmldir").write_text("module QtQuick.VirtualKeyboard\n" + types)
            (module / "InputPanel.qml").write_text(
                "import QtQuick 2.15\nItem { property bool active: false; height: 300 }\n")
            stubs[kind] = str(Path(tmp) / kind)
        account_name = "<b>Account</b> " * 10
        users = Model([{"name": f"user{i}", "realName": account_name if i == 0 else f"Person {i}",
                        "icon": avatar, "needsPassword": i != 6} for i in range(20)])
        users.rows[4]["icon"] = missing_avatar
        users.rows[5]["icon"] = invalid_avatar
        users.rows[7]["realName"] = "Twin"
        users.rows[8]["realName"] = "Twin"
        session_name = "<b>Odd session</b> " + "Z" * 300
        sessions = Model([{"name": name} for name in ("Plasma", "Plasma X11", "Other session")]
                         + [{"name": f"Additional {i}"} for i in range(12)]
                         + [{"name": session_name}])
        sessions.last_index = 1
        keyboard = Keyboard()
        proxy = Proxy()
        config = Config(avatar)
        screen = Screen(0)
        view = QQuickView()
        context = view.rootContext()
        for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                          ("userModel", users), ("sessionModel", sessions),
                          ("screenModel", screen), ("primaryScreen", True)):
            context.setContextProperty(name, obj)
        warnings = []
        image_errors = []

        def note_warnings(errors):
            for error in errors:
                message = error.toString()
                # These two owned bad-file fixtures intentionally produce Image.Error. Keep every
                # other QML warning fatal, and verify the expected errors actually occurred below.
                if (any(url in message for url in broken_urls) and "QML Image:" in message
                        and ("Cannot open:" in message or "Error decoding:" in message)):
                    image_errors.append(message)
                else:
                    warnings.append(message)

        view.engine().warnings.connect(note_warnings)
        view.engine().addImportPath(stubs["keyboard"])
        view.setResizeMode(QQuickView.SizeRootObjectToView)
        view.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
        check(view.status() == QQuickView.Ready, "the actual staged Main.qml loads")
        if view.status() != QQuickView.Ready:
            print("\n".join(e.toString() for e in view.errors()))
            return 1
        view.resize(1440, 900)
        view.show()
        QTest.qWait(100)
        root = view.rootObject()
        # Qt 6.11.2 deliberately suppresses Accessible.name on passwordEdit items. Use the
        # stable object name, while asserting the protected state and static description below.
        password = root.findChild(QObject, "passwordInput")
        check(password is not None, "the protected password input is available to the harness")
        if password is None:
            return 1
        reveal = find(root, "Show password")
        card = next(item for item in walk(root) if item.property("promptName") is not None)
        check(root.property("loginName") == "user0", "SDDM's last user populates the login card")
        check(len(image_errors) >= 2, "the missing and invalid avatar fixtures reached the image error path")
        check(visible_initial(find(root, "Person 4"), "P"), "a missing tile avatar falls back to its initial")
        check(visible_initial(find(root, "Person 5"), "P"), "an invalid tile avatar falls back to its initial")
        check(password.hasActiveFocus() and
              any(item.property("text") == "Password" and item.isVisible() for item in walk(root)),
              "the initially focused password field has a visible prompt")
        check(QQmlExpression(qmlContext(password), password,
                             "verticalAlignment === TextInput.AlignVCenter").evaluate()[0] is True,
              "the password field centers text and dots vertically")
        switcher = next(item for item in walk(root) if item.property("choiceCount") is not None)
        person0 = find(root, account_name)
        check(QQmlExpression(qmlContext(person0), person0, "Accessible.selected").evaluate()[0],
              "the remembered account is exposed as selected to assistive technology")
        not_selected = find(root, "Person 1")
        check(not QQmlExpression(qmlContext(not_selected), not_selected,
                                "Accessible.selected").evaluate()[0],
              "other accounts are exposed as not selected")
        other_tile = find(root, "Other user")
        check(not QQmlExpression(qmlContext(other_tile), other_tile,
                                "Accessible.selected").evaluate()[0],
              "Other user is not selected when the remembered account is chosen")

        # Clicking userTile and otherTile via their child MouseArea must switch users with zero
        # ReferenceError warnings (the child MouseArea must qualify userTile / otherTile).
        warnings_before_clicks = len(warnings)
        person1_pos = not_selected.mapToScene(not_selected.boundingRect().center()).toPoint()
        QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, person1_pos)
        QTest.qWait(20)
        check(root.property("loginName") == "user1" and not card.property("promptName"),
              "clicking a user tile selects that account")

        max_scroll = max(0, switcher.property("contentWidth") - switcher.width())
        switcher.setProperty("contentX", max_scroll)
        QTest.qWait(20)
        switcher_rect = switcher.mapRectToScene(switcher.boundingRect())
        other_center = other_tile.mapToScene(other_tile.boundingRect().center())
        check(switcher_rect.contains(other_center),
              "scrolling the user strip brings Other user into view")
        QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, other_center.toPoint())
        QTest.qWait(20)
        check(card.property("promptName") is True and root.property("loginName") == "",
              "clicking Other user switches to the username prompt")
        check(not any("ReferenceError" in w for w in warnings[warnings_before_clicks:]),
              "clicking user tiles emits no ReferenceError")

        switcher.setProperty("contentX", 0)
        QTest.qWait(20)
        person0_pos = person0.mapToScene(person0.boundingRect().center()).toPoint()
        QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, person0_pos)
        QTest.qWait(20)
        check(root.property("loginName") == "user0" and not card.property("promptName"),
              "clicking the first user tile restores the initial account")

        no_password = root.findChild(QObject, "noPasswordLabel")
        passwordless = find(root, "Person 6")
        press(view, passwordless, Qt.Key_Space)
        QTest.qWait(30)
        check(not password.isVisible() and no_password.isVisible(),
              "an account without a password hides the password field")
        check(view.activeFocusItem() == find(root, "Sign in"),
              "a passwordless account focuses its sign-in control")
        check(QQmlExpression(qmlContext(passwordless), passwordless,
                            "Accessible.selected").evaluate()[0],
              "the passwordless account becomes the assistive selection")
        proxy.logins.clear()
        activate(find(root, "Sign in"))
        check(proxy.logins == [("user6", "", 1)],
              "passwordless sign-in submits an empty password")
        proxy.loginFailed.emit()
        QTest.qWait(10)
        check(not root.property("authenticating"),
              "a failed passwordless attempt releases the pending state")
        press(view, person0, Qt.Key_Space)
        QTest.qWait(30)
        check(password.isVisible() and not no_password.isVisible(),
              "a password account restores the password field")
        password_row = root.findChild(QObject, "passwordRow")
        password_row_pos = password_row.mapToScene(QPoint(30, 6)).toPoint()
        QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, password_row_pos)
        check(password.hasActiveFocus(),
              "a click near the top of the password pill focuses the field")
        twin1 = next((item for item in walk(root) if accessible(item) == "Twin (user7)"), None)
        twin2 = next((item for item in walk(root) if accessible(item) == "Twin (user8)"), None)
        check(twin1 is not None and twin2 is not None,
              "accounts sharing a real name expose their login names")
        check(any(item.property("text") == "user7" and item.isVisible() for item in walk(root)),
              "the visible caption shows the distinguishing login name")
        if twin1 is not None:
            press(view, twin1, Qt.Key_Space)
            disambiguated = card.property("personName") == "Twin (user7)"
        else:
            disambiguated = False
        check(disambiguated, "the card shows the disambiguated account identity")
        press(view, person0, Qt.Key_Space)
        check(plain_labels(root, account_name), "account names and captions render markup literally")
        check(plain_labels(root, "<b>EN</b>"), "keyboard layout labels render markup literally")
        proxy.informationMessage.emit("<b>Notice</b>")
        QTest.qWait(50)
        check(plain_labels(root, "<b>Notice</b>"), "daemon information renders markup literally")
        before_message = card.height()
        long_message = "Read all of these authentication instructions before continuing. " * 80
        proxy.informationMessage.emit(long_message)
        QTest.qWait(50)
        message = rendered_text(root, long_message)
        check(message.property("lineCount") > 1 and not message.property("truncated"),
              "long authentication instructions wrap without losing their ending")
        check(card.height() > before_message, "the card grows to show wrapped authentication text")
        message_view = next((item for item in walk(root) if accessible(item) == "Authentication message"), None)
        check(message_view is not None and message_view.property("contentHeight") > message_view.height(),
              "overlong authentication instructions have a bounded scrolling view")
        paged = False
        short_fit = False
        caps_fit = False
        other_caps_fit = False
        if message_view is not None:
            check(reachable(view, password, message_view), "Tab reaches overflowing authentication instructions")
            press(view, message_view, Qt.Key_PageDown)
            paged = message_view.property("contentY") > 0
            view.resize(1440, 480)
            QTest.qWait(50)
            picker = next(item for item in walk(root) if accessible(item).startswith("Session:"))
            footer_top = min(picker.mapToScene(picker.boundingRect().topLeft()).y(),
                             find(root, "Sleep").mapToScene(find(root, "Sleep").boundingRect().topLeft()).y())
            short_fit = (card.y() + card.height() <= switcher.y()
                         and switcher.y() + switcher.height() <= footer_top)
            keyboard.caps = True
            keyboard.changed.emit()
            QTest.qWait(50)
            caps_fit = (card.y() + card.height() <= switcher.y()
                        and switcher.y() + switcher.height() <= footer_top)
            press(view, find(root, "Other user"), Qt.Key_Return)
            # Selection clears the old account's feedback. This is a new message for Other user.
            proxy.informationMessage.emit(long_message)
            QTest.qWait(50)
            other_caps_fit = (card.y() + card.height() <= switcher.y()
                              and switcher.y() + switcher.height() <= footer_top)
            keyboard.caps = False
            keyboard.changed.emit()
            message_view.forceActiveFocus()
            pages = int(message_view.property("contentHeight") / max(1, message_view.height())) + 2
            for _ in range(pages):
                QTest.keyClick(view, Qt.Key_PageDown)
            check(message_view.property("contentY") >= message_view.property("contentHeight") - message_view.height() - 1,
                  "keyboard paging can reach the end of all authentication instructions")
            view.resize(1440, 900)
            QTest.qWait(50)
        else:
            check(False, "Tab reaches overflowing authentication instructions")
            check(False, "keyboard paging can reach the end of all authentication instructions")
        check(paged, "Page Down scrolls authentication instructions")
        check(short_fit, "long instructions keep the form, accounts and footer separate on a short screen")
        check(caps_fit, "caps-lock warnings and long instructions fit together on a short screen")
        check(other_caps_fit, "Other user, caps-lock warning and long instructions remain usable together")
        unbroken_message = "X" * 200
        proxy.informationMessage.emit(unbroken_message)
        QTest.qWait(50)
        message = rendered_text(root, unbroken_message)
        check(message.property("lineCount") > 1 and message.property("contentWidth") <= message.width(),
              "long unbroken authentication text also remains within the message row")
        proxy.informationMessage.emit("")
        check(switcher.width() <= root.width() - 64 and switcher.x() >= 32,
              "many accounts and a long name stay in a viewport inside the screen margins")

        layout = find(root, "Keyboard layout")
        check(reachable(view, password, layout), "Tab reaches the keyboard-layout control")
        press(view, layout, Qt.Key_Space)
        check(keyboard.current == 1, "Space changes the keyboard layout")
        layout_name = QQmlExpression(qmlContext(layout), layout, "Accessible.description").evaluate()[0]
        check(layout_name == "FR", "the keyboard control announces the selected layout")
        keyboard.set_current(1)
        press(view, layout, Qt.Key_Return)
        check(keyboard.current == 0, "Return cycles the keyboard layout")

        for label, action in (("Sleep", "sleep"), ("Restart", "restart"), ("Shut down", "power")):
            button = find(root, label)
            check(reachable(view, password, button), f"Tab reaches {label}")
            for key in (Qt.Key_Return, Qt.Key_Space):
                proxy.actions.clear()
                press(view, button, key)
                check(proxy.actions == [action], f"{label} dispatches exactly once by {key.name}")

        third = find(root, "Person 2")
        second = find(root, "Person 1")
        press(view, third, Qt.Key_Left)
        check(view.activeFocusItem() == second, "Left from a Tab-focused third account focuses the second")
        press(view, second, Qt.Key_Return)
        check(root.property("loginName") == "user1", "Return chooses the focused account")
        password.setProperty("text", "test-input")
        reveal.setProperty("pressed", True)
        press(view, third, Qt.Key_Space)
        check(root.property("loginName") == "user2" and password.property("text") == "",
              "account changes clear the previous password")
        check(not reveal.property("pressed"), "account changes reset password visibility")
        proxy.informationMessage.emit("Feedback for the previous account")
        press(view, find(root, "Person 4"), Qt.Key_Space)
        check(card.property("message") == "", "listed-account changes discard prior authentication feedback")
        check(root.property("loginName") == "user4" and visible_initial(card, "P"),
              "a missing login-card avatar falls back to its initial")
        press(view, find(root, "Person 5"), Qt.Key_Space)
        check(root.property("loginName") == "user5" and visible_initial(card, "P"),
              "an invalid login-card avatar falls back to its initial")
        press(view, third, Qt.Key_Space)
        # The photo is cut to the disc by Qt's effects, which the software scene graph (this
        # offscreen run) cannot draw: there it is withheld and the initial stays, never a square
        # photo. avatar_test.py checks the drawn photo on OpenGL.
        if view.rendererInterface().graphicsApi() == QSGRendererInterface.GraphicsApi.Software:
            check(visible_initial(card, "P"),
                  "a loaded login-card photo keeps the initial where no effect can cut it to a circle")
        else:
            check(not visible_initial(card, "P"), "a loaded login-card photo replaces the initial")
        other = find(root, "Other user")
        press(view, other, Qt.Key_Left)
        last = find(root, "Person 19")
        check(view.activeFocusItem() == last, "Left from Other user focuses the last account")
        left = last.mapToScene(last.boundingRect().topLeft()).x()
        check(left >= 32 and left + last.width() <= root.width() - 32,
              "keyboard focus scrolls the last account fully into the viewport")
        viewport = next(item for item in walk(switcher) if item.property("contentX") is not None)
        before = viewport.property("contentX")
        start = viewport.mapToScene(viewport.boundingRect().center()).toPoint()
        QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, start)
        QTest.qWait(30)
        # First cross the drag threshold, then move after Flickable takes the pointer grab.
        QTest.mouseMove(view, start + QPoint(30, 0), 30)
        QTest.qWait(30)
        QTest.mouseMove(view, start + QPoint(230, 0), 30)
        QTest.qWait(30)
        QTest.mouseMove(view, start + QPoint(330, 0), 30)
        QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, start + QPoint(330, 0))
        QMetaObject.invokeMethod(viewport, "cancelFlick")
        check(viewport.property("contentX") < before, "a pointer drag scrolls hidden accounts into view")
        proxy.informationMessage.emit("Feedback before Other user")
        press(view, other, Qt.Key_Return)
        check(card.property("message") == "", "Other-user selection discards prior authentication feedback")
        username = find(root, "Username")
        check(username.isVisible() and view.activeFocusItem() == username,
              "Other user exposes and focuses the username input")
        check(any(item.property("text") == "Username" and item.isVisible() for item in walk(root)),
              "Other user has a visible Username prompt")
        username.setProperty("text", "previous-name")
        press(view, find(root, "Person 2"), Qt.Key_Space)
        press(view, other, Qt.Key_Return)
        check(username.property("text") == "",
              "leaving Other user clears its remembered username")
        check(reachable(view, password, username),
              "Tab reaches the visible username field again")
        check(reachable(view, layout, password),
              "Tab returns from the layout control to the password field")
        username_hint = QQmlExpression(qmlContext(username), username,
                                       "inputMethodHints & Qt.ImhNoAutoUppercase").evaluate()[0]
        check(bool(username_hint), "the username field prevents automatic IME capitalization")
        check(not bool(QQmlExpression(qmlContext(reveal), reveal,
                                     "Accessible.checkable && Accessible.checked").evaluate()[0]),
              "the reveal toggle reports its unchecked state")
        password.setProperty("text", "test-input")
        proxy.logins.clear()
        press(view, password, Qt.Key_Return)
        check(not proxy.logins and card.property("message") == "Enter a username"
              and view.activeFocusItem() == username,
              "an empty Other-user name is reported and refocused")
        check(password.property("text") == "", "an empty-name submit clears the stale password")

        view.resize(1440, 480)
        QTest.qWait(20)
        check(card.y() + card.height() + 16 <= switcher.y(),
              "the account strip does not cover the login fields on a short screen")
        picker = next(item for item in walk(root) if accessible(item).startswith("Session:"))
        footer_top = min(picker.mapToScene(picker.boundingRect().topLeft()).y(),
                         find(root, "Sleep").mapToScene(find(root, "Sleep").boundingRect().topLeft()).y())
        check(switcher.y() + switcher.height() + 16 <= footer_top,
              "the account strip stays above the footer controls on a short screen")
        session = picker.parentItem()
        check(session.property("index") == 1 and session.property("selectedName") == "Plasma X11",
              "initial selection still honors the remembered session")
        option = find(root, "Other session")
        check(reachable(view, password, picker), "Tab reaches the session picker")
        press(view, picker, Qt.Key_Return)
        check(option.isVisible(), "Return opens the session menu")
        selected_choice = find(root, "Plasma X11")
        alternate_choice = find(root, "Plasma")
        check(QQmlExpression(qmlContext(selected_choice), selected_choice,
                            "Accessible.selected").evaluate()[0],
              "the active session is exposed as selected")
        check(not QQmlExpression(qmlContext(alternate_choice), alternate_choice,
                                "Accessible.selected").evaluate()[0],
              "alternative sessions are exposed as not selected")
        menu = next(item for item in walk(root) if item.property("open") is not None)
        check(menu.mapToScene(menu.boundingRect().topLeft()).y() >= 32,
              "an overfull session menu stays below the top screen margin")
        check(plain_labels(root, session_name), "session choices render markup literally")
        check(find(root, "Plasma").mapToScene(find(root, "Plasma").boundingRect().topLeft()).x() >= 0,
              "the open session menu is not clipped off the screen's left edge")
        if not option.isVisible():
            # Still exercise the delegate independently when the old pill ignores Return.
            pos = picker.mapToScene(picker.boundingRect().center()).toPoint()
            QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, pos)
        press(view, find(root, "Plasma"), Qt.Key_Down)
        check(view.activeFocusItem() == find(root, "Plasma X11"), "Down moves between session choices")
        final_session = find(root, session_name)
        press(view, final_session, Qt.Key_Down)
        first = find(root, "Plasma")
        check(view.activeFocusItem() == first and first.mapToScene(first.boundingRect().topLeft()).y() >= 32,
              "wrapped session focus scrolls the first choice fully onto the screen")
        press(view, final_session, Qt.Key_Up)
        scroller = next((item for item in walk(menu) if item.property("contentY") is not None), None)
        moved = False
        if scroller is not None:
            before = scroller.property("contentY")
            start = scroller.mapToScene(scroller.boundingRect().center()).toPoint()
            QTest.mousePress(view, Qt.LeftButton, Qt.NoModifier, start)
            for delta in (20, 60, 100):
                QTest.mouseMove(view, start + QPoint(0, delta), 30)
                QTest.qWait(30)
            QTest.mouseRelease(view, Qt.LeftButton, Qt.NoModifier, start + QPoint(0, 100))
            QMetaObject.invokeMethod(scroller, "cancelFlick")
            moved = scroller.property("contentY") < before
        check(moved, "a pointer drag reaches the overfull session list")
        press(view, final_session, Qt.Key_Space)
        QTest.qWait(50)
        check(session.property("index") == 15 and plain_labels(root, session_name),
              "the selected session pill renders its name literally")
        check(picker.width() <= 240, "a long selected session name stays inside a bounded pill")
        press(view, picker, Qt.Key_Return)
        press(view, option, Qt.Key_Space)
        check(session.property("index") == 2 and not option.isVisible(),
              "Space chooses a session and closes the menu")
        check(view.activeFocusItem() == picker, "choosing a session returns focus to the pill")
        press(view, picker, Qt.Key_Space)
        QTest.keyClick(view, Qt.Key_Escape)
        check(not option.isVisible() and view.activeFocusItem() == picker,
              "Escape closes the session menu and restores focus")

        username.setProperty("text", "unlisted")
        password.setProperty("text", "test-input")
        reveal.setProperty("pressed", True)
        proxy.logins.clear()
        press(view, password, Qt.Key_Return)
        check(proxy.logins == [("unlisted", "test-input", 2)],
              "login submits the typed username and selected session to the stand-in only")
        check(password.property("text") == "" and not reveal.property("pressed"),
              "submission immediately clears and re-masks the credential")
        check(root.property("authenticating"), "authentication remains pending until a result")
        QMetaObject.invokeMethod(card, "submit")
        check(len(proxy.logins) == 1, "a pending request cannot be submitted twice")
        press(view, find(root, "Person 4"), Qt.Key_Space)
        check(card.property("promptName") and username.property("text") == "unlisted",
              "account selection is blocked while authentication is pending")
        press(view, picker, Qt.Key_Return)
        check(not option.isVisible(), "the session chooser is blocked while authentication is pending")
        press(view, picker, Qt.Key_Down)
        check(not option.isVisible(), "session arrow keys are blocked while authentication is pending")
        reveal.setProperty("pressed", True)
        proxy.loginFailed.emit()
        QTest.qWait(10)
        check(not root.property("authenticating"), "a failed result releases the pending state")
        check(password.property("text") == "", "failed login clears the password")
        check(not reveal.property("pressed"), "failed login resets password visibility")
        check(view.activeFocusItem() == password,
              "a failed Other-user login returns focus to the password field")
        check(any(item.property("text") == "Login failed" and item.isVisible() for item in walk(root)),
              "an undiagnosed failure shows a generic login message")

        check(reachable(view, password, reveal), "Tab reaches password visibility")
        press(view, reveal, Qt.Key_Space)
        check(reveal.property("pressed"), "Space operates password visibility")
        check(QQmlExpression(qmlContext(reveal), reveal,
                            "Accessible.checkable && Accessible.checked").evaluate()[0],
              "the reveal toggle reports its checked state")
        password.forceActiveFocus()
        hints = QInputMethod.queryFocusObject(Qt.ImHints, None)
        hints = getattr(hints, "value", hints)
        required_hints = (Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText | Qt.ImhSensitiveData).value
        check(hints is not None and hints & required_hints == required_hints,
              "revealed password input still requests sensitive, nonpredictive IME handling")
        check(QQmlExpression(qmlContext(password), password,
                            'Accessible.passwordEdit && Accessible.description === qsTr("Password")').evaluate()[0],
              "revealed input retains protected semantics and a non-secret description")
        # Qt's normal echo mode retains deleted input for undo. Never use a real secret here.
        reveal.setProperty("pressed", True)
        password.setProperty("text", "")
        password.forceActiveFocus()
        for letter in "test-input":
            QTest.keyClick(view, letter)
        QTest.keyClick(view, Qt.Key_A, Qt.ControlModifier)
        QTest.keyClick(view, Qt.Key_Backspace)
        QTest.keyClick(view, Qt.Key_Z, Qt.ControlModifier)
        check(password.property("text") == "", "Undo cannot recover deleted password input")
        reveal.setProperty("pressed", False)
        password.forceActiveFocus()
        QGuiApplication.sendEvent(password, QInputMethodEvent("preedit-test", []))
        check(password.property("preeditText") == "preedit-test", "the IME fixture has active composition")
        proxy.loginFailed.emit()
        QTest.qWait(10)
        check(password.property("preeditText") == "" and not password.property("inputMethodComposing"),
              "clearing a password also resets uncommitted IME input")
        view.resize(480, 900)
        QTest.qWait(20)
        check(switcher.width() <= 416 and switcher.x() >= 32,
              "the account viewport follows a narrow screen")
        check(card.y() == 210 and switcher.y() == 600,
              "normal-height layouts keep the Login board's vertical positions")
        press(view, picker, Qt.Key_Return)
        press(view, final_session, Qt.Key_Space)
        QTest.qWait(50)
        power_row = find(root, "Sleep").parentItem().parentItem()
        power_left = power_row.mapToScene(power_row.boundingRect().topLeft()).x()
        check(picker.mapToScene(picker.boundingRect().topRight()).x() + 16 <= power_left,
              "a long session pill keeps a gap before the narrow-screen power controls")
        press(view, picker, Qt.Key_Return)
        power_top = power_row.mapToScene(power_row.boundingRect().topLeft()).y()
        check(menu.mapToScene(menu.boundingRect().bottomRight()).y() + 8 <= power_top,
              "the open session menu stays above every footer control")
        press(view, final_session, Qt.Key_Escape)
        proxy.logins.clear()

        def login_during_reset():
            # Exercise both the immediate signal handler and a later event-loop turn.
            for _ in range(2):
                password.setProperty("text", "test-input")
                press(view, password, Qt.Key_Return)
            check(not proxy.logins, "login is blocked while the session model is resetting")

        sessions.reset_rows([{"name": "Replacement"}], login_during_reset)
        QTest.qWait(50)
        check(session.property("index") == 0 and session.property("selectedName") == "Replacement",
              "a session reset replaces the old index and label coherently")
        sessions.rename_row(0, "Renamed session")
        QTest.qWait(50)
        check(session.property("selectedName") == "Renamed session", "selected session names follow model data changes")
        sessions.reset_rows([])
        QTest.qWait(50)
        proxy.logins.clear()
        password.setProperty("text", "test-input")
        press(view, password, Qt.Key_Return)
        check(session.property("index") == -1 and not proxy.logins, "an empty session model never sends an invalid index")
        check(any(item.property("text") == "No sessions available" and item.isVisible() for item in walk(root)),
              "an empty session model gives an actionable message")
        sessions.reset_rows([{"name": "Recovered"}, {"name": "Alternative"}])
        QTest.qWait(50)
        check(session.property("index") == 0 and session.property("selectedName") == "Recovered",
              "session selection recovers when entries reappear")
        proxy.logins.clear()
        password.setProperty("text", "test-input")
        press(view, password, Qt.Key_Return)
        check(proxy.logins == [("unlisted", "test-input", 0)], "recovered logins use the displayed session index")
        sessions.reset_rows([{"name": "Replacement after submit"}])
        QTest.qWait(20)
        check(session.property("index") == 0 and session.property("selectedName") == "Recovered",
              "a pending login keeps the submitted session across a model reset")
        proxy.loginFailed.emit()
        QTest.qWait(30)
        check(session.property("index") == 0
              and session.property("selectedName") == "Replacement after submit",
              "the displayed session resyncs after the pending login resolves")
        sessions.reset_rows([{"name": "Recovered"}, {"name": "Alternative"}])
        QTest.qWait(50)

        # Screen readers activate Accessible.Button items through pressAction, which is separate
        # from their key and pointer handlers. Exercise every custom control in the theme.
        keyboard.set_current(0)
        activate(layout)
        check(keyboard.current == 1, "assistive press changes the keyboard layout")
        activate(reveal)
        check(reveal.property("pressed"), "assistive press reveals the password")
        activate(reveal)
        check(not reveal.property("pressed"), "assistive press hides the password again")
        activate(find(root, "Person 2"))
        check(root.property("loginName") == "user2", "assistive press selects a listed account")
        activate(find(root, "Other user"))
        check(card.property("promptName") and view.activeFocusItem() == find(root, "Username"),
              "assistive press selects Other user")
        username.setProperty("text", "unlisted")
        password.setProperty("text", "test-input")
        proxy.logins.clear()
        activate(find(root, "Sign in"))
        check(proxy.logins == [("unlisted", "test-input", 0)],
              "assistive press submits the sign-in fields")
        proxy.loginFailed.emit()
        QTest.qWait(10)
        activate(picker)
        recovered_choice = find(root, "Recovered")
        check(recovered_choice.isVisible(), "assistive press opens the session menu")
        activate(recovered_choice)
        check(session.property("index") == 0 and not recovered_choice.isVisible(),
              "assistive press chooses a session")
        for label, action in (("Sleep", "sleep"), ("Restart", "restart"), ("Shut down", "power")):
            proxy.actions.clear()
            activate(find(root, label))
            check(proxy.actions == [action], f"assistive press triggers {label.lower()} once")
        check(not warnings, "theme behavior emits no unexpected QML warnings")
        for warning in warnings:
            print("QML", warning)

        # primaryScreen is only a snapshot. Moving primary while the greeter runs must hand
        # interactive input to the new primary rather than disabling every screen.
        password.setProperty("text", "leaving-secret")
        username.setProperty("text", "leaving-name")
        reveal.setProperty("pressed", True)
        screen.set_primary(-1)
        QMetaObject.invokeMethod(root, "refreshPrimary")
        check(not card.property("allowInput"), "input is disabled when this view is no longer primary")
        check(password.property("text") == "" and username.property("text") == ""
              and not reveal.property("pressed"),
              "losing primary clears and re-masks the credentials")
        QTest.qWait(1100)
        check(not card.property("allowInput"), "the primary poll keeps a non-primary view disabled")
        screen.set_primary(0)
        QMetaObject.invokeMethod(root, "refreshPrimary")
        check(card.property("allowInput"), "input returns when this view becomes primary again")

        # Qt's virtual keyboard: SDDM's default input method. A focused field alone must not open
        # it over the screen; the board's accessibility button does, and the card moves above it.
        def expr(item, text):
            return QQmlExpression(qmlContext(item), item, text).evaluate()[0]

        on_screen = find(root, "On-screen keyboard")
        panel = expr(root, "inputPanel.item")
        check(panel is not None and not on_screen.isVisible(),
              "the button waits until Qt's input method asks for a keyboard (another input method never does)")
        if panel is not None:
            normal_y = card.property("y")
            panel.setProperty("requested", True)  # a text field has focus: Qt's input method asks
            QTest.qWait(10)
            check(on_screen.isVisible(), "with Qt's virtual keyboard as the input method the button shows")
            check(not panel.property("visible") and card.property("y") == normal_y,
                  "a focused field alone does not open the keyboard over the screen")
            activate(on_screen)
            panel_y = expr(root, "inputPanel.y")
            check(panel.property("visible") and panel_y == 900 - 300,
                  "the button opens the keyboard along the bottom")
            # (the card is in Other user's prompt here, so its empty username field takes the keys)
            check(card.property("y") + card.property("height") <= panel_y
                  and (password.hasActiveFocus() or username.hasActiveFocus()),
                  "the card moves above the keyboard and its credential field keeps the keys")
            check(expr(on_screen, "Accessible.checked"), "the button reports its on state")
            panel.setProperty("requested", False)  # focus left the text fields
            QTest.qWait(10)
            check(not panel.property("visible") and not expr(on_screen, "Accessible.checked")
                  and on_screen.isVisible(),
                  "when the keyboard goes, the button is off again (and still offered)")
            panel.setProperty("requested", True)
            QTest.qWait(10)
            check(not panel.property("visible"), "a later focus does not reopen it without the button")
            activate(on_screen)
            check(panel.property("visible"), "the button opens it again")
            # The real order by keyboard: the focus reaches the button first, which hides the
            # keyboard (the field lost the focus, so the input method stops asking) ...
            on_screen.forceActiveFocus()
            panel.setProperty("requested", False)
            QTest.qWait(10)
            check(expr(on_screen, "Accessible.checked"),
                  "focus on the button keeps the keyboard switched on (its press is to close it)")
            # ... and passing on to another control switches it off
            find(root, "Keyboard layout").forceActiveFocus()
            QTest.qWait(10)
            panel.setProperty("requested", True)
            QTest.qWait(10)
            check(not expr(on_screen, "Accessible.checked") and not panel.property("visible"),
                  "focus passing over the button to another control switches it off")
            activate(on_screen)
            check(panel.property("visible"), "the button opens it once more")
            on_screen.forceActiveFocus()
            panel.setProperty("requested", False)
            QTest.qWait(10)
            QTest.keyClick(view, Qt.Key_Space)
            QTest.qWait(10)
            panel.setProperty("requested", True)  # the press gave the field the focus back
            QTest.qWait(10)
            check(not panel.property("visible") and card.property("y") == normal_y
                  and not expr(on_screen, "Accessible.checked"),
                  "Space on the focused button closes it, the card returns and it stays closed")
            panel.setProperty("requested", False)
        view.close()
        view.setSource(QUrl())
        app.processEvents()

        # A greeter without QtQuick.VirtualKeyboard (its module lacks InputPanel here): no panel,
        # no button, and no warning at the greeter's start.
        view_nk = QQuickView()
        nk_warnings = []
        view_nk.engine().warnings.connect(lambda errors: nk_warnings.extend(e.toString() for e in errors))
        view_nk.engine().addImportPath(stubs["nokeyboard"])
        for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                          ("userModel", users), ("sessionModel", sessions),
                          ("screenModel", Screen(0)), ("primaryScreen", True)):
            view_nk.rootContext().setContextProperty(name, obj)
        view_nk.setResizeMode(QQuickView.SizeRootObjectToView)
        view_nk.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
        check(view_nk.status() == QQuickView.Ready, "the theme loads without the virtual keyboard module")
        if view_nk.status() == QQuickView.Ready:
            view_nk.resize(1440, 900)
            view_nk.show()
            QTest.qWait(100)
            root_nk = view_nk.rootObject()
            check(not find(root_nk, "On-screen keyboard").isVisible()
                  and QQmlExpression(qmlContext(root_nk), root_nk, "inputPanel.item").evaluate()[0] is None,
                  "without the module there is no keyboard and no button")
            check(not [w for w in nk_warnings if "Image" not in w],
                  "a missing virtual keyboard module prints no warning")
            view_nk.close()
            view_nk.setSource(QUrl())
            app.processEvents()

        # With no listed accounts, Main's fallback must select Other user through the normal
        # path so the prompted username and the tile's visual/assistive state agree.
        empty_users = Model([])
        screen2 = Screen(0)
        view2 = QQuickView()
        context2 = view2.rootContext()
        for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                          ("userModel", empty_users), ("sessionModel", sessions),
                          ("screenModel", screen2), ("primaryScreen", True)):
            context2.setContextProperty(name, obj)
        view2.setResizeMode(QQuickView.SizeRootObjectToView)
        view2.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
        check(view2.status() == QQuickView.Ready, "the empty-user-model theme loads")
        if view2.status() == QQuickView.Ready:
            view2.resize(1440, 900)
            view2.show()
            QTest.qWait(100)
            root2 = view2.rootObject()
            card2 = next(item for item in walk(root2) if item.property("promptName") is not None)
            other2 = find(root2, "Other user")
            check(card2.property("promptName")
                  and QQmlExpression(qmlContext(other2), other2, "Accessible.selected").evaluate()[0],
                  "an empty user model selects Other user consistently")
            view2.close()
            view2.setSource(QUrl())
            app.processEvents()

        # A secondary screen has its own QML engine. It must not start a competing login.
        view3 = QQuickView()
        view3.engine().addImportPath(stubs["keyboard"])
        context3 = view3.rootContext()
        screen3 = Screen(-1)
        for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                          ("userModel", empty_users), ("sessionModel", sessions),
                          ("screenModel", screen3), ("primaryScreen", False)):
            context3.setContextProperty(name, obj)
        view3.setResizeMode(QQuickView.SizeRootObjectToView)
        view3.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
        check(view3.status() == QQuickView.Ready, "the secondary-screen theme loads")
        if view3.status() == QQuickView.Ready:
            view3.resize(1440, 900)
            view3.show()
            QTest.qWait(100)
            root3 = view3.rootObject()
            card3 = next(item for item in walk(root3) if item.property("promptName") is not None)
            check(not card3.property("allowInput"), "a secondary screen is marked non-interactive")
            # Qt's virtual keyboard allows one InputPanel per application: only the primary view
            check(QQmlExpression(qmlContext(root3), root3, "inputPanel.item").evaluate()[0] is None,
                  "a secondary screen's view creates no keyboard panel")
            check(card3.property("promptName"),
                  "an empty model initializes Other user on a secondary screen")
            keyboard.set_current(0)
            activate(find(root3, "Keyboard layout"))
            check(keyboard.current == 0, "the layout control is inert on a secondary screen")
            proxy.logins.clear()
            QMetaObject.invokeMethod(card3, "submit")
            check(not proxy.logins, "a secondary screen cannot submit a login")
            screen3.set_primary(0)
            QMetaObject.invokeMethod(root3, "refreshPrimary")
            check(card3.property("allowInput"),
                  "a new primary view is re-enabled for input")
            check(QQmlExpression(qmlContext(root3), root3, "inputPanel.item").evaluate()[0] is not None,
                  "a view that becomes primary creates the keyboard panel")
            check(card3.property("promptName"),
                  "the handoff keeps the initialized Other-user prompt")
            view3.close()
            view3.setSource(QUrl())
            app.processEvents()

        def open_shared_theme(screen_obj, primary):
            view = QQuickView()
            ctx = view.rootContext()
            for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                              ("userModel", users), ("sessionModel", sessions),
                              ("screenModel", screen_obj), ("primaryScreen", primary)):
                ctx.setContextProperty(name, obj)
            view.setResizeMode(QQuickView.SizeRootObjectToView)
            view.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
            if view.status() == QQuickView.Ready:
                view.resize(1440, 900)
                view.show()
                QTest.qWait(100)
            return view

        # Separate engines share a QSettings file, so a pending login on one screen blocks a
        # handoff to another screen until SDDM returns a result.
        screen_a = Screen(0)
        screen_b = Screen(-1)
        view_a = open_shared_theme(screen_a, True)
        view_b = open_shared_theme(screen_b, False)
        check(view_a.status() == QQuickView.Ready and view_b.status() == QQuickView.Ready,
              "the cross-screen lock fixtures load")
        if view_a.status() == QQuickView.Ready and view_b.status() == QQuickView.Ready:
            root_a = view_a.rootObject()
            root_b = view_b.rootObject()
            QQmlExpression(qmlContext(root_a), root_a, "clearAuthLock()").evaluate()
            proxy.logins.clear()
            QQmlExpression(qmlContext(root_a), root_a, 'login("", "first-input")').evaluate()
            check(proxy.logins == [("user0", "first-input", 1)],
                  "the primary view submits the shared request")
            QTest.qWait(1100)
            check(root_b.property("authenticating"),
                  "another screen sees the pending lock")
            # The submitting screen is removed while PAM continues. A surviving screen must keep
            # the shared request alive past the five-second stale window.
            view_a.close()
            view_a.setSource(QUrl())
            app.processEvents()
            QTest.qWait(5500)
            check(root_b.property("authenticating"),
                  "a surviving screen renews the lock after the owner view is removed")
            screen_b.set_primary(0)
            QMetaObject.invokeMethod(root_b, "refreshPrimary")
            check(root_b.property("interactive"), "the promoted view accepts input")
            QQmlExpression(qmlContext(root_b), root_b, 'login("", "second-input")').evaluate()
            check(len(proxy.logins) == 1,
                  "the promoted view cannot submit while the shared lock is held")
            proxy.loginFailed.emit()
            QTest.qWait(50)
            check(not root_b.property("authenticating"),
                  "the shared result unlocks the surviving screen")
            QQmlExpression(qmlContext(root_b), root_b, 'login("", "second-input")').evaluate()
            check(len(proxy.logins) == 2, "the promoted view can submit after the result")
            proxy.loginFailed.emit()
            QTest.qWait(50)
            view_b.close()
            view_b.setSource(QUrl())
            app.processEvents()

        # SDDM gives each greeter a random --socket name; separate seats must not share a lock.
        screen_c = Screen(0)
        screen_d = Screen(0)
        view_c = open_shared_theme(screen_c, True)
        view_d = open_shared_theme(screen_d, True)
        check(view_c.status() == QQuickView.Ready and view_d.status() == QQuickView.Ready,
              "the seat-scope fixtures load")
        if view_c.status() == QQuickView.Ready and view_d.status() == QQuickView.Ready:
            root_c = view_c.rootObject()
            root_d = view_d.rootObject()
            root_c.setProperty("greeterKey", "seat-c")
            root_d.setProperty("greeterKey", "seat-d")
            QTest.qWait(50)
            QQmlExpression(qmlContext(root_c), root_c, "clearAuthLock()").evaluate()
            QQmlExpression(qmlContext(root_d), root_d, "clearAuthLock()").evaluate()
            proxy.logins.clear()
            QQmlExpression(qmlContext(root_c), root_c, 'login("", "seat-input")').evaluate()
            QTest.qWait(1100)
            check(not root_d.property("authenticating"),
                  "another seat does not inherit the pending lock")
            acquired = QQmlExpression(qmlContext(root_d), root_d, "acquireAuthLock()").evaluate()
            check(acquired[0], "another seat can acquire its own lock")
            QQmlExpression(qmlContext(root_d), root_d, "clearAuthLock()").evaluate()
            root_d.setProperty("greeterKey", "seat-c")
            QTest.qWait(1100)
            check(root_d.property("authenticating"),
                  "the same greeter category sees the pending lock")
            proxy.loginFailed.emit()
            QTest.qWait(50)
            check(not root_d.property("authenticating"),
                  "the shared result clears the scoped lock")
            view_c.close()
            view_c.setSource(QUrl())
            view_d.close()
            view_d.setSource(QUrl())
            app.processEvents()
        # Locale-aware date formatting across locales and in a non-English default locale (de_DE).
        orig_locale = QLocale()
        try:
            QLocale.setDefault(QLocale("de_DE"))
            view_de = QQuickView()
            view_de.engine().addImportPath(stubs["nokeyboard"])
            for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                              ("userModel", empty_users), ("sessionModel", sessions),
                              ("screenModel", Screen(0)), ("primaryScreen", True)):
                view_de.rootContext().setContextProperty(name, obj)
            view_de.setResizeMode(QQuickView.SizeRootObjectToView)
            view_de.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
            check(view_de.status() == QQuickView.Ready, "the German-locale theme loads")
            if view_de.status() == QQuickView.Ready:
                view_de.resize(1440, 900)
                view_de.show()
                QTest.qWait(50)
                root_de = view_de.rootObject()
                date_item = root_de.findChild(QObject, "dateText")
                expected_de = QLocale("de_DE").toString(QDate.currentDate(), "dddd, d. MMMM")
                actual_de = date_item.property("text") if date_item is not None else ""
                check(date_item is not None and actual_de == expected_de,
                      f"date header uses localized Qt.locale() formatting in de_DE (got {actual_de!r})")
                for loc_name, want_fmt in (
                    ("en_GB", "dddd, d MMMM"),
                    ("en_US", "dddd, MMMM d"),
                    ("de_DE", "dddd, d. MMMM"),
                    ("es_ES", "dddd, d 'de' MMMM"),
                    ("ja_JP", "M月d日dddd"),
                    ("hu_HU", "MMMM d., dddd"),
                    ("lt_LT", "MMMM d 'd'., dddd"),
                    ("lv_LV", "dddd, d. MMMM"),
                    ("kk_KZ", "d MMMM, dddd"),
                    ("mn_MN", "MMMM'ын' d, dddd 'гараг'"),
                ):
                    got = QQmlExpression(
                        qmlContext(root_de), root_de,
                        f'dateFormatWithoutYear(Qt.locale("{loc_name}"))'
                    ).evaluate()[0]
                    check(got == want_fmt, f"dateFormatWithoutYear({loc_name}) == {want_fmt!r} (got {got!r})")
                view_de.close()
                view_de.setSource(QUrl())
                app.processEvents()
        finally:
            QLocale.setDefault(orig_locale)
        # The power buttons (PowerBar.qml): every label clear of its neighbours and inside the screen,
        # in English and with the German catalog (#272, whose "Neu starten" and "Herunterfahren" ran
        # into each other on the greeter); English keeps the board's 52 px buttons. The gap asserted is
    # the documented 6 px less half a pixel of sub-pixel layout. The shutdown glyph
        # is the board's 270 degree arc (from the top left round the bottom to the top right) and stem:
        # its left side is drawn. A frame grab of the offscreen view, white strokes on the red button.
        from PySide6.QtCore import QTranslator  # noqa: E402 (only this section uses it)

        def power_view(translator=None):
            if translator is not None:
                app.installTranslator(translator)
            pv = QQuickView()
            pv.engine().addImportPath(stubs["keyboard"])
            for name, obj in (("sddm", proxy), ("keyboard", keyboard), ("config", config),
                              ("userModel", users), ("sessionModel", sessions),
                              ("screenModel", Screen(0)), ("primaryScreen", True)):
                pv.rootContext().setContextProperty(name, obj)
            pv.setResizeMode(QQuickView.SizeRootObjectToView)
            pv.setSource(QUrl.fromLocalFile(str(Path(tmp) / "plasmafusion/Main.qml")))
            pv.resize(1440, 900)
            pv.show()
            QTest.qWait(150)
            return pv

        def power_report(pv, labels):
            root = pv.rootObject()
            texts = [rendered_text(root, label) for label in labels]
            rects = [t.mapRectToScene(t.boundingRect()) for t in texts]
            rects.sort(key=lambda r: r.left())
            gaps = [b.left() - a.right() for a, b in zip(rects, rects[1:])]
            buttons = [find(root, label).parentItem() for label in labels]
            return gaps, max(r.right() for r in rects), [b.width() for b in buttons], root

        english = ("Sleep", "Restart", "Shut down")
        pv = power_view()
        gaps, right, widths, proot = power_report(pv, english)
        check(min(gaps) >= 5.5 and right <= pv.width() and widths == [52, 52, 52],
              f"English power labels stand apart (gaps {[round(g) for g in gaps]}) inside the screen "
              f"(right {right:.0f} of {pv.width()}) on the board's 52 px buttons ({widths})")
        shut = find(proot, "Shut down")
        canvas = shut.childItems()[0]
        centre = canvas.mapToScene(canvas.boundingRect().center())
        frame = pv.grabWindow()
        cx, cy = round(centre.x()), round(centre.y())
        left_side = sum(1 for x in range(cx - 7, cx - 3) for y in range(cy - 2, cy + 5)
                        if min(QColor(frame.pixel(x, y)).red(), QColor(frame.pixel(x, y)).green(),
                               QColor(frame.pixel(x, y)).blue()) > 200)
        check(left_side >= 3, f"the shutdown glyph's arc reaches round its left side ({left_side} white pixels there)")
        pv.close()
        pv.setSource(QUrl())
        app.processEvents()

        german_qm = Path(tmp) / "plasmafusion/translations/de.qm"
        translator = QTranslator()
        loaded = translator.load(str(german_qm))
        check(loaded, f"the German catalog loads ({german_qm.name})")
        if loaded:
            pv = power_view(translator)
            gaps, right, widths, _ = power_report(pv, ("Standby", "Neu starten", "Herunterfahren"))
            check(min(gaps) >= 5.5 and right <= pv.width(),
                  f"German power labels stand apart (gaps {[round(g) for g in gaps]}) inside the screen "
                  f"(right {right:.0f} of {pv.width()}; buttons {[round(w) for w in widths]})")
            pv.close()
            pv.setSource(QUrl())
            app.removeTranslator(translator)
            app.processEvents()

        # HiDPI (1.5x fractional scale): CircularImage binds sourceSize to ceil(width*dpr) x
        # ceil(height*dpr), hairlines snap to device pixels (1 dpx at 1.5x = 2/3 logical px,
        # 2 dpx at 1.75x = 8/7 logical px), and Canvas icons trigger requestPaint() on DPR change.
        hidpi_probe = r'''
import math, os, sys
from pathlib import Path
from PySide6.QtCore import QAbstractListModel, QModelIndex, QObject, Property, Qt, QUrl, Signal
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlExpression, qmlContext
from PySide6.QtQuick import QQuickView
from PySide6.QtTest import QTest

theme = Path(sys.argv[1])
app = QGuiApplication(sys.argv[:1])

class Model(QAbstractListModel):
    roles = {Qt.UserRole + i: r.encode() for i, r in enumerate(("name", "realName", "icon", "needsPassword"))}
    def __init__(self, rows):
        super().__init__()
        self.rows = rows
    def roleNames(self): return self.roles
    def rowCount(self, p=QModelIndex()): return 0 if p.isValid() else len(self.rows)
    def data(self, idx, role): return self.rows[idx.row()].get(self.roles[role].decode(), "") if idx.isValid() and role in self.roles else None
    count = Property(int, lambda self: len(self.rows), constant=True)
    lastIndex = Property(int, lambda self: 0, constant=True)

class Proxy(QObject):
    loginFailed = Signal()
    loginSucceeded = Signal()
    informationMessage = Signal(str)
    canPowerOff = Property(bool, lambda self: True, constant=True)
    canReboot = Property(bool, lambda self: True, constant=True)
    canSuspend = Property(bool, lambda self: True, constant=True)
    hostName = Property(str, lambda self: "hidpi", constant=True)

class Layout(QObject):
    shortName = Property(str, lambda self: "EN", constant=True)
    longName = Property(str, lambda self: "English", constant=True)

class Keyboard(QObject):
    def __init__(self):
        super().__init__()
        self._layouts = [Layout()]
    capsLock = Property(bool, lambda self: True, constant=True)
    currentLayout = Property(int, lambda self: 0, constant=True)
    layouts = Property(list, lambda self: self._layouts, constant=True)

class Config(QObject):
    background = Property(str, lambda self: "", constant=True)

class ScreenModel(QObject):
    primary = Property(int, lambda self: 0, constant=True)

def qeval(item, expr):
    val, undef = QQmlExpression(qmlContext(item), item, expr).evaluate()
    assert not undef, f"undefined expression {expr!r} on {item}"
    return val

v = QQuickView()
ctx_objs = [
    ("sddm", Proxy()),
    ("keyboard", Keyboard()),
    ("config", Config()),
    ("userModel", Model([{"name": "alice", "realName": "Alice", "icon": "", "needsPassword": True}])),
    ("sessionModel", Model([{"name": "Plasma"}])),
    ("screenModel", ScreenModel()),
    ("primaryScreen", True),
]
for k, o in ctx_objs:
    v.rootContext().setContextProperty(k, o)
v.setResizeMode(QQuickView.SizeRootObjectToView)
v.setSource(QUrl.fromLocalFile(str(theme / "Main.qml")))
assert v.status() == QQuickView.Ready, [e.toString() for e in v.errors()]
v.resize(1440, 900)
v.show()
QTest.qWait(150)

root = v.rootObject()
dpr = float(root.property("dpr"))
assert math.isclose(dpr, 1.5, rel_tol=1e-3), f"expected dpr 1.5, got {dpr}"
want_hairline = 1.0 / 1.5

def walk(item):
    yield item
    for ch in item.childItems():
        yield from walk(ch)

items = list(walk(root))
# CircularImage: sourceSize == ceil(w*1.5) x ceil(h*1.5) and hairline ring
circ = [it for it in items if it.metaObject().className().startswith("CircularImage")]
assert circ, "no CircularImage found"
photo = next(ch for ch in circ[0].childItems() if ch.metaObject().className().startswith("QQuickImage"))
ss = photo.property("sourceSize")
exp_w, exp_h = math.ceil(photo.width() * dpr), math.ceil(photo.height() * dpr)
assert ss.width() == exp_w and ss.height() == exp_h, f"sourceSize {ss} != {exp_w}x{exp_h}"
ring = next(ch for ch in circ[0].childItems() if ch.metaObject().className().startswith("QQuickRectangle"))
ring_bw = float(qeval(ring, "border.width"))
assert math.isclose(ring_bw, want_hairline, abs_tol=1e-4), f"CircularImage ring border {ring_bw} != {want_hairline}"

# LoginCard unfocused passwordRow border uses hairline
pw_row = root.findChild(QObject, "passwordRow")
assert pw_row is not None
pw_input = root.findChild(QObject, "passwordInput")
pw_input.setFocus(False)
QTest.qWait(50)
pw_bw = float(qeval(pw_row, "border.width"))
assert math.isclose(pw_bw, want_hairline, abs_tol=1e-4), f"passwordRow hairline {pw_bw} != {want_hairline}"

# PowerBar button border uses hairline
power_rect = next(it for it in items if it.property("width") == 44 and it.property("height") == 44
                  and it.metaObject().className().startswith("QQuickRectangle"))
pb_bw = float(qeval(power_rect, "border.width"))
assert math.isclose(pb_bw, want_hairline, abs_tol=1e-4), f"PowerBar hairline {pb_bw} != {want_hairline}"

# Every Canvas icon exposes reactive dpr and repaints on DPR change
canvases = [it for it in items if it.metaObject().className().startswith("QQuickCanvasItem")]
assert len(canvases) >= 5, f"expected >=5 Canvas icons (Main + LoginCard + 3 PowerBar), got {len(canvases)}"
for cv in canvases:
    assert math.isclose(float(cv.property("dpr")), 1.5, rel_tol=1e-3), f"Canvas dpr {cv.property('dpr')} != 1.5"
    paints = []
    cv.painted.connect(lambda p=paints: p.append(1))
    cv.setProperty("dpr", 2.0)
    QTest.qWait(40)
    if cv.isVisible():
        assert len(paints) >= 1, f"visible Canvas did not repaint on DPR change ({cv})"

v.close()
v.setSource(QUrl())
app.processEvents()
print("HIDPI_OK")
'''
        hidpi_env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_SCALE_FACTOR="1.5")
        hidpi_run = subprocess.run(
            [sys.executable, "-c", hidpi_probe, str(Path(tmp) / "plasmafusion")],
            env=hidpi_env, capture_output=True, text=True,
        )
        check(hidpi_run.returncode == 0 and "HIDPI_OK" in hidpi_run.stdout,
              "HiDPI 1.5x: CircularImage sourceSize, DPR-snapped hairlines, and Canvas DPR repaints"
              + ("" if hidpi_run.returncode == 0 else f" ({hidpi_run.stderr.strip()})"))
    print(f"SDDM behavior: {checks - failures}/{checks} passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
