#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offscreen QML test for zero-position-loss desktop icon hiding in org.plasmafusion.desktop.

Verifies both contents/config/main.xml and the live QML bindings of contents/ui/main.qml:
  - presentationHideIcons entry exists in General with Bool type and default false.
  - Enabling presentationHideIcons sets iconsHidden=true, opacity->0, visible->false,
    enabled=false, folderDrops=false, eventManagerToFilter=null, clears selection, cancels
    inline rename, and blocks focus/launcher drops.
  - folderViewLayer.active NEVER flips to false and Plasmoid.configuration.positions stays
    100% untouched across hide and restore cycles.
  - Non-containment Folder View widgets are unaffected by presentationHideIcons.

Run:
    TMPDIR=/var/tmp QT_QPA_PLATFORM=offscreen python3 packages/plasmoids/org.plasmafusion.desktop/tests/presentation_hide_test.py
"""

from pathlib import Path
import shutil
import sys
import tempfile
import xml.etree.ElementTree as ET

from PySide6.QtCore import Property, QCoreApplication, QEvent, QMetaObject, QObject, QUrl, Q_ARG, Signal, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine, QmlAttached, qmlRegisterUncreatableType
from PySide6.QtQuick import QQuickItem  # noqa: F401
from PySide6.QtTest import QTest

REPO = Path(__file__).resolve().parents[4]
DESKTOP_PKG = REPO / "packages" / "plasmoids" / "org.plasmafusion.desktop"
COMMON_DIR = REPO / "packages" / "common"


class MockConfiguration(QObject):
    presentationHideIconsChanged = Signal()
    useCustomIconChanged = Signal()
    iconChanged = Signal()
    positionsChanged = Signal()
    urlChanged = Signal()
    labelModeChanged = Signal()
    viewModeChanged = Signal()
    tabletCardsArrangedChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._presentation_hide_icons = False
        self._use_custom_icon = False
        self._icon = "folder-symbolic"
        self._positions = ["0,0,notes.txt", "1,0,slides.odp"]
        self._url = "desktop:/"
        self._label_mode = 1
        self._view_mode = 0
        self._tablet_cards_arranged = []

    @Property(bool, notify=presentationHideIconsChanged)
    def presentationHideIcons(self):
        return self._presentation_hide_icons

    @presentationHideIcons.setter
    def presentationHideIcons(self, value):
        val = bool(value)
        if self._presentation_hide_icons != val:
            self._presentation_hide_icons = val
            self.presentationHideIconsChanged.emit()

    @Property(bool, notify=useCustomIconChanged)
    def useCustomIcon(self):
        return self._use_custom_icon

    @Property(str, notify=iconChanged)
    def icon(self):
        return self._icon

    @Property("QVariantList", notify=positionsChanged)
    def positions(self):
        return list(self._positions)

    @positions.setter
    def positions(self, value):
        self._positions = list(value)
        self.positionsChanged.emit()

    @Property(str, notify=urlChanged)
    def url(self):
        return self._url

    @url.setter
    def url(self, value):
        self._url = str(value)
        self.urlChanged.emit()

    @Property(int, notify=labelModeChanged)
    def labelMode(self):
        return self._label_mode

    @Property(int, notify=viewModeChanged)
    def viewMode(self):
        return self._view_mode

    @Property("QVariantList", notify=tabletCardsArrangedChanged)
    def tabletCardsArranged(self):
        return list(self._tablet_cards_arranged)


class MockCorona(QObject):
    editModeChanged = Signal()
    screenUiReadyChanged = Signal(int, bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self._edit_mode = False

    @Property(bool, notify=editModeChanged)
    def editMode(self):
        return self._edit_mode

    @editMode.setter
    def editMode(self, value):
        val = bool(value)
        if self._edit_mode != val:
            self._edit_mode = val
            self.editModeChanged.emit()

    @Slot(int, result=bool)
    def isScreenUiReady(self, _screen):
        return True


class MockContainment(QObject):
    configureRequested = Signal("QVariant")

    def __init__(self, parent=None):
        super().__init__(parent)
        self._corona = MockCorona(self)

    @Property(int, constant=True)
    def id(self):
        return 1

    @Property(QObject, constant=True)
    def corona(self):
        return self._corona


class PlasmoidState(QObject):
    """Shared state backing every attached Plasmoid object in the test engine."""

    isContainmentChanged = Signal()
    iconChanged = Signal()
    appletsChanged = Signal()
    appletAdded = Signal()
    appletRemoved = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._is_containment = True
        self._icon = "folder-symbolic"
        self.configuration = MockConfiguration(self)
        self.containment = MockContainment(self)

    @property
    def is_containment(self):
        return self._is_containment

    @is_containment.setter
    def is_containment(self, value):
        val = bool(value)
        if self._is_containment != val:
            self._is_containment = val
            self.isContainmentChanged.emit()


_SHARED_PLASMOID_STATE = None


class PlasmoidAttached(QObject):
    isContainmentChanged = Signal()
    iconChanged = Signal()
    appletsChanged = Signal()
    appletAdded = Signal()
    appletRemoved = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._state = _SHARED_PLASMOID_STATE
        self._state.isContainmentChanged.connect(self.isContainmentChanged)
        self._state.iconChanged.connect(self.iconChanged)
        self._state.appletsChanged.connect(self.appletsChanged)
        self._state.appletAdded.connect(self.appletAdded)
        self._state.appletRemoved.connect(self.appletRemoved)

    @Property(str, constant=True)
    def pluginName(self):
        return "org.plasmafusion.desktop"

    @Property(bool, notify=isContainmentChanged)
    def isContainment(self):
        return self._state.is_containment

    @Property(int, constant=True)
    def location(self):
        return 0

    @Property(int, constant=True)
    def formFactor(self):
        return 0

    @Property(bool, constant=True)
    def immutable(self):
        return False

    @Property(str, notify=iconChanged)
    def icon(self):
        return self._state._icon

    @icon.setter
    def icon(self, value):
        self._state._icon = str(value)
        self._state.iconChanged.emit()

    @Property("QVariantList", notify=appletsChanged)
    def applets(self):
        return []

    @Property(QObject, constant=True)
    def configuration(self):
        return self._state.configuration

    @Property(QObject, constant=True)
    def containment(self):
        return self._state.containment

    @Slot(str, QObject)
    def setInternalAction(self, _name, _action):
        pass


@QmlAttached(PlasmoidAttached)
class PlasmoidType(QObject):
    def qmlAttachedProperties(_cls, obj):
        return PlasmoidAttached(obj)


class I18n(QObject):
    """Minimal KLocalizedContext stand-in."""

    @Slot(str, result=str)
    def i18n(self, text):
        return text

    @Slot(str, str, result=str)
    def i18nc(self, _ctx, text):
        return text


def check_kcfg_schema():
    xml_path = DESKTOP_PKG / "contents" / "config" / "main.xml"
    tree = ET.parse(xml_path)
    root = tree.getroot()
    ns = {"k": "http://www.kde.org/standards/kcfg/1.0"}
    general = root.find("k:group[@name='General']", ns)
    assert general is not None, "General group missing in main.xml"
    entry = general.find("k:entry[@name='presentationHideIcons']", ns)
    assert entry is not None, "presentationHideIcons entry missing in main.xml"
    assert entry.attrib.get("type") == "Bool", f"expected type='Bool', got {entry.attrib.get('type')!r}"
    default_el = entry.find("k:default", ns)
    assert default_el is not None and (default_el.text or "").strip() == "false", (
        f"expected default 'false', got {None if default_el is None else default_el.text!r}"
    )


def write_text(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def build_sandbox(tmp_root):
    """Stage real desktop main.qml + code/ + Motion.qml alongside lightweight QML module stubs."""
    ui_dir = tmp_root / "ui"
    ui_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(DESKTOP_PKG / "contents" / "ui" / "main.qml", ui_dir / "main.qml")
    shutil.copytree(DESKTOP_PKG / "contents" / "ui" / "code", ui_dir / "code")
    shutil.copy2(COMMON_DIR / "Motion.qml", ui_dir / "Motion.qml")

    # Sibling components instantiated by main.qml.
    write_text(ui_dir / "FusionTablet.qml", """
import QtQuick
QtObject {
    property bool tablet: false
}
""")
    write_text(ui_dir / "FusionMetrics.qml", """
import QtQuick
QtObject {
    property rect area: Qt.rect(0, 0, 1440, 900)
}
""")
    write_text(ui_dir / "FolderViewDropArea.qml", """
import QtQuick
Item {
    property bool preventStealing: false
    signal dragEnter(var event)
    signal dragMove(var event)
    signal dragLeave(var event)
    signal drop(var event)
    function handleDragMove(v, p) {}
    function handleDragEnd(v) {}
}
""")
    write_text(ui_dir / "FolderView.qml", """
import QtQuick
import org.kde.private.desktopcontainment.folder as Folder
Item {
    id: fv
    property var view: innerGrid
    property Folder.FolderModel model: Folder.FolderModel {}
    property int status: 0
    property real cellWidth: 64
    property real cellHeight: 64
    property int linkCount: 0
    signal pressed()
    Item { id: innerGrid; objectName: "innerGridView" }
    function linkHere(url) { linkCount += 1; }
    function drop(r, e, p) {}
}
""")
    write_text(ui_dir / "FolderViewLayer.qml", """
import QtQuick
import org.kde.private.desktopcontainment.folder as Folder
FocusScope {
    id: layer
    property bool isPopup: false
    property bool useListViewMode: false
    property FolderView view: fv
    property alias model: fv.model
    property int labelHeight: 20
    property int cancelRenameCount: 0
    property int forceFocusCount: 0
    FolderView { id: fv }
    function cancelRename() { cancelRenameCount += 1; }
    function forceActiveFocus() { forceFocusCount += 1; }
}
""")
    write_text(ui_dir / "CompactRepresentation.qml", """
import QtQuick
Item {
    property var folderView: null
}
""")
    write_text(ui_dir / "HomeLayer.qml", """
import QtQuick
Item {
    property var plasmoidItem: null
    property var metrics: null
    property var motion: null
    property rect widgetRect: Qt.rect(0, 0, 0, 0)
    property var containmentMask: null
    property int currentPage: 0
    property bool editing: false
    property bool picking: false
}
""")

    # Stubs import tree so main.qml runs completely offscreen without plasmashell.
    stubs = tmp_root / "stubs"

    # org.kde.plasma.plasmoid (Plasmoid attached type registered in Python; ContainmentItem here)
    p_dir = stubs / "org" / "kde" / "plasma" / "plasmoid"
    write_text(p_dir / "qmldir", "module org.kde.plasma.plasmoid\nContainmentItem 1.0 ContainmentItem.qml\n")
    write_text(p_dir / "ContainmentItem.qml", """
import QtQuick
Item {
    id: ci
    property int switchWidth: 0
    property int switchHeight: 0
    property Component compactRepresentation: null
    property Component fullRepresentation: null
    property bool preloadFullRepresentation: false
    property string toolTipSubText: ""
    property rect availableScreenRect: Qt.rect(0, 0, 1440, 900)
    property rect screenGeometry: Qt.rect(0, 0, 1440, 900)
    property int screen: 0
    property var wallpaper: null
    property Item compactRepresentationItem: null
    property Item fullRepresentationItem: null
    signal externalData(string mimetype, var data)
    function processMimeData(m, x, y) {}
    function containmentItemAt(x, y) { return null; }
    Component.onCompleted: {
        if (fullRepresentation) {
            fullRepresentationItem = fullRepresentation.createObject(ci);
        }
    }
}
""")

    # org.kde.plasma.core
    c_dir = stubs / "org" / "kde" / "plasma" / "core"
    write_text(c_dir / "qmldir", "module org.kde.plasma.core\nsingleton Types 1.0 Types.qml\nAction 1.0 Action.qml\n")
    write_text(c_dir / "Types.qml", """
pragma Singleton
import QtQuick
QtObject {
    enum Location { Floating = 0, Vertical = 3 }
    enum BackgroundHints { StandardBackground = 1 }
}
""")
    write_text(c_dir / "Action.qml", """
import QtQuick.Controls
Action {}
""")

    # org.kde.ksvg
    ksvg_dir = stubs / "org" / "kde" / "ksvg"
    write_text(ksvg_dir / "qmldir", "module org.kde.ksvg\nFrameSvgItem 1.0 FrameSvgItem.qml\nSvg 1.0 Svg.qml\n")
    write_text(ksvg_dir / "FrameSvgItem.qml", """
import QtQuick
Item {
    property string imagePath: ""
    property string prefix: ""
}
""")
    write_text(ksvg_dir / "Svg.qml", """
import QtQuick
QtObject {
    property string imagePath: ""
    function elementSize(name) { return Qt.size(4, 4); }
}
""")

    # org.kde.kirigami
    kiri_dir = stubs / "org" / "kde" / "kirigami"
    write_text(kiri_dir / "qmldir", (
        "module org.kde.kirigami\n"
        "singleton Units 1.0 Units.qml\n"
        "singleton Theme 1.0 Theme.qml\n"
        "singleton ColorUtils 1.0 ColorUtils.qml\n"
    ))
    write_text(kiri_dir / "Units.qml", """
pragma Singleton
import QtQuick
QtObject {
    property int longDuration: 20
    property int shortDuration: 10
    property int veryShortDuration: 5
    property int veryLongDuration: 40
    property int gridUnit: 18
    property int smallSpacing: 4
    property var iconSizes: QtObject { property int small: 16 }
}
""")
    write_text(kiri_dir / "Theme.qml", """
pragma Singleton
import QtQuick
QtObject {
    property color backgroundColor: "#141827"
}
""")
    write_text(kiri_dir / "ColorUtils.qml", """
pragma Singleton
import QtQuick
QtObject {
    enum Brightness { Dark = 0, Light = 1 }
    function brightnessForColor(c) { return 0; }
}
""")

    # org.kde.private.desktopcontainment.folder
    f_dir = stubs / "org" / "kde" / "private" / "desktopcontainment" / "folder"
    write_text(f_dir / "qmldir", "module org.kde.private.desktopcontainment.folder\nFolderModel 1.0 FolderModel.qml\n")
    write_text(f_dir / "FolderModel.qml", """
import QtQuick
QtObject {
    enum Status { Ready = 0, Listing = 1 }
    property string iconName: "folder"
    property int clearSelectionCount: 0
    function clearSelection() { clearSelectionCount += 1; }
}
""")

    # org.kde.plasma.private.containmentlayoutmanager
    clm_dir = stubs / "org" / "kde" / "plasma" / "private" / "containmentlayoutmanager"
    write_text(clm_dir / "qmldir", (
        "module org.kde.plasma.private.containmentlayoutmanager\n"
        "AppletsLayout 1.0 AppletsLayout.qml\n"
        "BasicAppletContainer 1.0 BasicAppletContainer.qml\n"
        "ItemContainer 1.0 ItemContainer.qml\n"
        "PlaceHolder 1.0 PlaceHolder.qml\n"
    ))
    write_text(clm_dir / "AppletsLayout.qml", """
import QtQuick
Item {
    enum EditModeCondition { Locked = 0, AfterPressAndHold = 1 }
    property bool relayoutLock: false
    property string configKey: ""
    property string fallbackConfigKey: ""
    property var containment: null
    property var containmentItem: null
    property int editModeCondition: 0
    property bool editMode: false
    property real minimumItemWidth: 32
    property real minimumItemHeight: 32
    property real cellWidth: 16
    property real cellHeight: 16
    property real defaultItemWidth: 96
    property real defaultItemHeight: 96
    property var eventManagerToFilter: null
    property Component appletContainerComponent: null
    property Item placeHolder: null
    function showPlaceHolderAt(r) {}
    function hidePlaceHolder() {}
    function releaseSpace(c) {}
    function positionItem(c) {}
    function save() {}
}
""")
    write_text(clm_dir / "BasicAppletContainer.qml", """
import QtQuick
Item {
    property int editModeCondition: 0
    property string configOverlaySource: ""
    property bool editMode: false
    property var applet: null
    signal userDrag(point newPosition, point dragCenter)
    function cancelEdit() {}
}
""")
    write_text(clm_dir / "ItemContainer.qml", """
import QtQuick
Item {
    enum EditModeCondition { Locked = 0, AfterPressAndHold = 1 }
}
""")
    write_text(clm_dir / "PlaceHolder.qml", "import QtQuick\nItem {}\n")

    return ui_dir, stubs


def main():
    check_kcfg_schema()

    messages = []

    def handler(mode, ctx, msg):
        messages.append(msg)
        print(msg, file=sys.stderr)

    global _SHARED_PLASMOID_STATE
    qInstallMessageHandler(handler)
    app = QGuiApplication(sys.argv[:1])
    _SHARED_PLASMOID_STATE = PlasmoidState()
    qmlRegisterUncreatableType(PlasmoidType, "org.kde.plasma.plasmoid", 2, 0, "Plasmoid", "Attached only")

    with tempfile.TemporaryDirectory(dir="/var/tmp", prefix="v012-3c-desktop-") as tmp:
        ui_dir, stubs = build_sandbox(Path(tmp))

        harness_path = Path(tmp) / "harness.qml"
        main_url = QUrl.fromLocalFile(str(ui_dir / "main.qml")).toString()
        write_text(harness_path, f"""
import QtQuick
import org.kde.plasma.plasmoid

Item {{
    id: host
    width: 1440
    height: 900
    property int activeChangeCount: 0
    readonly property Item desktop: desktopLoader.item
    readonly property Item fvl: desktopLoader.item ? desktopLoader.item.folderViewLayer : null
    readonly property Item appletsLayout: desktopLoader.item ? desktopLoader.item.appletsLayout : null
    readonly property Item layerItem: fvl ? fvl.item : null
    readonly property QtObject fvModel: fvl ? fvl.model : null
    readonly property Item fvView: fvl ? fvl.view : null

    Loader {{
        id: desktopLoader
        anchors.fill: parent
        source: "{main_url}"
    }}

    Connections {{
        target: host.fvl
        function onActiveChanged() {{
            host.activeChangeCount += 1;
        }}
    }}
}}
""")

        engine = QQmlEngine()
        engine.addImportPath(str(stubs))
        i18n = I18n()
        engine.rootContext().setContextObject(i18n)

        comp = QQmlComponent(engine, QUrl.fromLocalFile(str(harness_path)))
        if comp.status() != QQmlComponent.Ready:
            raise AssertionError("harness failed to load: " + "; ".join(e.toString() for e in comp.errors()))
        host = comp.create()
        assert host is not None, "harness create() returned None"

        QTest.qWait(40)

        desktop = host.property("desktop")
        assert desktop is not None, "desktopLoader failed to load main.qml"
        config = _SHARED_PLASMOID_STATE.configuration
        fvl = host.property("fvl")
        applets_layout = host.property("appletsLayout")
        layer_item = host.property("layerItem")
        fv_model = host.property("fvModel")
        fv_view = host.property("fvView")
        expected_positions = ["0,0,notes.txt", "1,0,slides.odp"]

        def get_positions():
            return list(config.positions)

        # 1. Initial visible state.
        assert desktop.property("iconsHidden") is False, "iconsHidden should start false"
        assert fvl.property("active") is True, "folderViewLayer.active must start true"
        assert fvl.property("opacity") == 1.0, f"expected initial opacity 1.0, got {fvl.property('opacity')}"
        assert fvl.property("visible") is True, "folderViewLayer must start visible"
        assert fvl.property("enabled") is True, "folderViewLayer must start enabled"
        assert desktop.property("folderDrops") is True, "folderDrops must start true"
        assert applets_layout.property("eventManagerToFilter") is not None, "eventManagerToFilter must be bound initially"
        assert get_positions() == expected_positions

        # 2. Hide icons via presentationHideIcons = true.
        config.presentationHideIcons = True
        app.processEvents()

        assert desktop.property("iconsHidden") is True, "iconsHidden must become true"
        assert fvl.property("active") is True, "folderViewLayer.active MUST stay true (zero position loss)"
        assert host.property("activeChangeCount") == 0, "folderViewLayer.active must never toggle"
        assert get_positions() == expected_positions, "positions must stay untouched when hiding"
        assert fvl.property("enabled") is False, "folderViewLayer must disable input immediately"
        assert desktop.property("folderDrops") is False, "folderDrops must be false while hidden"
        assert applets_layout.property("eventManagerToFilter") is None, "eventManagerToFilter must be null while hidden"
        assert fv_model.property("clearSelectionCount") >= 1, "hiding icons must call model.clearSelection()"
        assert layer_item.property("cancelRenameCount") >= 1, "hiding icons must call layer.cancelRename()"

        # Wait past short animation (longDuration=20ms in stub -> toggle=15ms).
        QTest.qWait(80)
        assert fvl.property("opacity") == 0.0, f"expected opacity 0.0 after hide, got {fvl.property('opacity')}"
        assert fvl.property("visible") is False, "folderViewLayer.visible must be false at opacity 0"

        # Focus and launcher drops must be blocked while hidden.
        before_focus = layer_item.property("forceFocusCount")
        desktop.setProperty("focus", False)
        desktop.setProperty("focus", True)
        app.processEvents()
        assert layer_item.property("forceFocusCount") == before_focus, "onFocusChanged must not focus hidden FolderViewLayer"

        QMetaObject.invokeMethod(desktop, "addLauncher", Q_ARG("QVariant", "file:///tmp/demo.desktop"))
        assert fv_view.property("linkCount") == 0, "addLauncher must not link while hidden"

        # 3. Restore icons via presentationHideIcons = false.
        config.presentationHideIcons = False
        app.processEvents()

        assert desktop.property("iconsHidden") is False, "iconsHidden must return false"
        assert fvl.property("active") is True, "folderViewLayer.active must remain true after restore"
        assert host.property("activeChangeCount") == 0, "folderViewLayer.active must never have changed"
        assert get_positions() == expected_positions, "positions must remain 100% untouched after restore"
        assert fvl.property("enabled") is True, "folderViewLayer must re-enable input on restore"
        assert desktop.property("folderDrops") is True, "folderDrops must restore to true"
        assert applets_layout.property("eventManagerToFilter") is not None, "eventManagerToFilter must restore"

        QTest.qWait(80)
        assert fvl.property("opacity") == 1.0, f"expected opacity 1.0 after restore, got {fvl.property('opacity')}"
        assert fvl.property("visible") is True, "folderViewLayer must be visible after restore"

        # 4. Non-containment Folder View widget ignores presentationHideIcons.
        _SHARED_PLASMOID_STATE.is_containment = False
        config.presentationHideIcons = True
        app.processEvents()
        assert desktop.property("iconsHidden") is False, "non-containment Folder View widget must not hide icons"

        # Ensure zero JS TypeError/ReferenceError warnings occurred.
        bad = [m for m in messages if "TypeError" in m or "ReferenceError" in m]
        assert not bad, f"unexpected QML runtime errors: {bad}"

        host.deleteLater()
        QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
        app.processEvents()

    print("presentation_hide_test.py: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
