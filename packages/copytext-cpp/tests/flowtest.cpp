// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "overlay.h"

#include "fakekwin.h"
#include "ocrlang.h"
#include "pin.h"

#include <QDBusConnection>
#include <QDBusPendingCall>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScreen>
#include <QTemporaryDir>
#include <QTest>

#include <array>
#include <csignal>
#include <cstdint>
#include <vector>

using namespace Qt::StringLiterals;

class FakeKlipper : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.klipper.klipper")
public:
    QStringList copied;
public Q_SLOTS:
    void setClipboardContents(const QString &s)
    {
        copied.append(s);
    }
};

class FakeOsd : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.osdService")
public:
    QList<QPair<QString, QString>> shown;
public Q_SLOTS:
    void showText(const QString &icon, const QString &text)
    {
        shown.append({icon, text});
    }
};

namespace
{

uint8_t gfMul(uint8_t a, uint8_t b)
{
    uint8_t res = 0;
    for (int i = 0; i < 8; ++i) {
        if (b & 1U) {
            res ^= a;
        }
        const bool carry = (a & 0x80U) != 0;
        a <<= 1U;
        if (carry) {
            a ^= 0x1dU;
        }
        b >>= 1U;
    }
    return res;
}

QImage makeFlowQrImage(const QByteArray &payload, int modulePx, int quietModules)
{
    std::vector<bool> bits;
    auto pushBits = [&bits](uint32_t value, int count) {
        for (int i = count - 1; i >= 0; --i) {
            bits.push_back(((value >> i) & 1U) != 0);
        }
    };
    pushBits(0b0100U, 4);
    pushBits(static_cast<uint32_t>(payload.size()), 8);
    for (char ch : payload) {
        pushBits(static_cast<uint8_t>(ch), 8);
    }
    const int termBits = std::min(4, 19 * 8 - static_cast<int>(bits.size()));
    pushBits(0, termBits);
    while (bits.size() % 8 != 0) {
        bits.push_back(false);
    }
    std::vector<uint8_t> codewords;
    for (size_t i = 0; i < bits.size(); i += 8) {
        uint8_t byte = 0;
        for (int b = 0; b < 8; ++b) {
            byte = static_cast<uint8_t>((byte << 1U) | (bits[i + b] ? 1U : 0U));
        }
        codewords.push_back(byte);
    }
    const std::array<uint8_t, 2> pads{0xecU, 0x11U};
    for (size_t idx = 0; codewords.size() < 19; ++idx) {
        codewords.push_back(pads[idx % 2]);
    }
    std::array<uint8_t, 8> gen{1, 0, 0, 0, 0, 0, 0, 0};
    uint8_t alphaPow = 1;
    for (int i = 0; i < 7; ++i) {
        for (int j = i + 1; j >= 1; --j) {
            gen[j] = static_cast<uint8_t>(gen[j] ^ gfMul(gen[j - 1], alphaPow));
        }
        alphaPow = gfMul(alphaPow, 2);
    }
    std::array<uint8_t, 7> rem{};
    for (uint8_t cw : codewords) {
        const uint8_t factor = static_cast<uint8_t>(cw ^ rem[0]);
        for (int j = 0; j < 6; ++j) {
            rem[j] = static_cast<uint8_t>(rem[j + 1] ^ gfMul(gen[j + 1], factor));
        }
        rem[6] = gfMul(gen[7], factor);
    }
    for (uint8_t ec : rem) {
        codewords.push_back(ec);
    }
    constexpr int kSize = 21;
    std::array<std::array<bool, kSize>, kSize> dark{};
    std::array<std::array<bool, kSize>, kSize> reserved{};
    auto setFn = [&](int r, int c, bool d) {
        if (r >= 0 && r < kSize && c >= 0 && c < kSize) {
            dark[r][c] = d;
            reserved[r][c] = true;
        }
    };
    auto drawFinder = [&](int top, int left) {
        for (int r = -1; r <= 7; ++r) {
            for (int c = -1; c <= 7; ++c) {
                const bool in = (r >= 0 && r <= 6 && c >= 0 && c <= 6);
                setFn(top + r, left + c, in && (r == 0 || r == 6 || c == 0 || c == 6 || (r >= 2 && r <= 4 && c >= 2 && c <= 4)));
            }
        }
    };
    drawFinder(0, 0);
    drawFinder(0, 14);
    drawFinder(14, 0);
    for (int i = 8; i <= 12; ++i) {
        setFn(6, i, (i % 2) == 0);
        setFn(i, 6, (i % 2) == 0);
    }
    setFn(13, 8, true);
    for (int i = 0; i <= 8; ++i) {
        if (i != 6) {
            reserved[8][i] = true;
            reserved[i][8] = true;
        }
    }
    for (int i = 13; i < kSize; ++i) {
        reserved[8][i] = true;
    }
    for (int i = 14; i < kSize; ++i) {
        reserved[i][8] = true;
    }
    int bitIndex = 0;
    bool upward = true;
    for (int right = kSize - 1; right >= 1; right -= 2) {
        if (right == 6) {
            right = 5;
        }
        for (int step = 0; step < kSize; ++step) {
            const int r = upward ? (kSize - 1 - step) : step;
            for (int dx = 0; dx < 2; ++dx) {
                const int c = right - dx;
                if (reserved[r][c]) {
                    continue;
                }
                bool bit = false;
                if (bitIndex < static_cast<int>(codewords.size()) * 8) {
                    const uint8_t cw = codewords[bitIndex / 8];
                    bit = ((cw >> (7 - (bitIndex % 8))) & 1U) != 0;
                    ++bitIndex;
                }
                if (((r + c) % 2) == 0) {
                    bit = !bit;
                }
                dark[r][c] = bit;
            }
        }
        upward = !upward;
    }
    constexpr uint16_t kFmt = 0x77c4U;
    const std::array<std::pair<int, int>, 15> c1{
        {{0, 8}, {1, 8}, {2, 8}, {3, 8}, {4, 8}, {5, 8}, {7, 8}, {8, 8}, {8, 7}, {8, 5}, {8, 4}, {8, 3}, {8, 2}, {8, 1}, {8, 0}}};
    const std::array<std::pair<int, int>, 15> c2{
        {{8, 20}, {8, 19}, {8, 18}, {8, 17}, {8, 16}, {8, 15}, {8, 14}, {8, 13}, {14, 8}, {15, 8}, {16, 8}, {17, 8}, {18, 8}, {19, 8}, {20, 8}}};
    for (int i = 0; i < 15; ++i) {
        const bool b = ((kFmt >> i) & 1U) != 0;
        dark[c1[i].first][c1[i].second] = b;
        dark[c2[i].first][c2[i].second] = b;
    }
    const int dim = (kSize + 2 * quietModules) * modulePx;
    QImage img(dim, dim, QImage::Format_ARGB32);
    img.fill(Qt::white);
    for (int r = 0; r < kSize; ++r) {
        for (int c = 0; c < kSize; ++c) {
            if (!dark[r][c]) {
                continue;
            }
            for (int dy = 0; dy < modulePx; ++dy) {
                for (int dx = 0; dx < modulePx; ++dx) {
                    img.setPixelColor((quietModules + c) * modulePx + dx, (quietModules + r) * modulePx + dy, Qt::black);
                }
            }
        }
    }
    return img;
}
}

// Two screens of known names and sizes (Qt's offscreen platform reads them from a file): DP-1 at
// scale 2, HDMI-1 at scale 1 beside it.
static const char s_screens[] = R"({"synchronousWindowSystemEvents": false, "windowFrameMargins": false, "screens": [
    {"name": "DP-1", "x": 0, "y": 0, "width": 120, "height": 100, "logicalDpi": 96, "logicalBaseDpi": 96, "dpr": 1},
    {"name": "HDMI-1", "x": 120, "y": 0, "width": 100, "height": 80, "logicalDpi": 96, "logicalBaseDpi": 96, "dpr": 1}]})";

// A screen's native picture: every pixel says where it is (red x, green y; under 256 on both
// screens) and on which screen (blue).
static QImage nativePicture(QSize size, qreal scale, int screen)
{
    QImage image(size * scale, QImage::Format_ARGB32);
    for (int y = 0; y < image.height(); ++y) {
        for (int x = 0; x < image.width(); ++x) {
            image.setPixel(x, y, qRgb(x, y, screen));
        }
    }
    image.setDevicePixelRatio(scale);
    return image;
}

// The overlay on a private bus (dbus-run-session) with a stand-in for KWin's ScreenShot2, its QML
// offscreen on two screens, and a stand-in for plasma-fusion-copytext next to this test, where the
// overlay looks for it (flow/plasma-fusion-copytext: what it was given, in $FLOW_OUT): Start() on
// the bus shows one window per screen; a box drawn on one goes to the helper as that screen's native
// pixels, in a private directory in the runtime directory that is gone once the helper is done; a
// second Start() while the box is chosen, or while the helper reads it, does nothing; Esc and a
// click end it with no helper; KWin's refusal runs the helper's own way
// (PLASMA_FUSION_COPYTEXT_NO_OVERLAY), and a picture that comes after a refusal is dropped; so does
// a capture that makes no window (the QML giving no window), which is not said shown, and the next
// Start() asks KWin again.
class FlowTest : public QObject
{
    Q_OBJECT

    FakeKWin m_kwin;
    FakeKlipper m_klipper;
    FakeOsd m_osd;
    Overlay m_overlay;
    QString m_out = qEnvironmentVariable("FLOW_OUT");

    static QList<QQuickWindow *> overlays()
    {
        QList<QQuickWindow *> shown;
        const auto windows = QGuiApplication::topLevelWindows();
        for (QWindow *window : windows) {
            auto *quick = qobject_cast<QQuickWindow *>(window);
            if (quick && quick->isVisible() && !quick->property("screenName").toString().isEmpty()) {
                shown.append(quick);
            }
        }
        return shown;
    }
    static QQuickWindow *overlayOn(const QString &screenName)
    {
        const auto shown = overlays();
        for (QQuickWindow *window : shown) {
            if (window->property("screenName").toString() == screenName) {
                return window;
            }
        }
        return nullptr;
    }
    QStringList runs() const
    {
        QFile file(m_out + u"/runs"_s);
        if (!file.open(QIODevice::ReadOnly)) {
            return {};
        }
        return QString::fromUtf8(file.readAll()).split(u'\n', Qt::SkipEmptyParts);
    }
    // What the overlay says (its qInfo and qWarning lines), passed on to QTest's own handler.
    static inline QStringList s_said;
    static inline QtMessageHandler s_previous = nullptr;
    static void listen(QtMsgType type, const QMessageLogContext &context, const QString &message)
    {
        s_said.append(message);
        s_previous(type, context, message);
    }
    static QStringList privateDirs()
    {
        return QDir(qEnvironmentVariable("XDG_RUNTIME_DIR")).entryList({u"plasma-fusion-copytext-overlay.*"_s}, QDir::Dirs);
    }
    static void drag(QQuickWindow *window, QPoint from, QPoint to)
    {
        QTest::mousePress(window, Qt::LeftButton, {}, from);
        QTest::mouseMove(window, (from + to) / 2);
        QTest::mouseMove(window, to);
        QTest::mouseRelease(window, Qt::LeftButton, {}, to);
    }
    // The picture the helper was given (--image, a file in a private directory in the runtime
    // directory; not the helper's own way), once it has run.
    void handedOver(QImage &area)
    {
        QTRY_COMPARE_WITH_TIMEOUT(runs().size(), 1, 5000);
        const QString run = runs().constFirst();
        const QRegularExpression expected(
            u"^--image %1/plasma-fusion-copytext-overlay\\.[^/]+/region\\.png\\|$"_s.arg(QRegularExpression::escape(qEnvironmentVariable("XDG_RUNTIME_DIR"))));
        QVERIFY2(expected.match(run).hasMatch(), qPrintable(run));
        // The directory is the user's alone.
        QFile mode(m_out + u"/mode"_s);
        QVERIFY(mode.open(QIODevice::ReadOnly));
        QCOMPARE(mode.readAll().trimmed(), QByteArray("700"));
        area = QImage(m_out + u"/region.png"_s);
    }

private Q_SLOTS:
    void initTestCase()
    {
        // A stand-in that reads too little must not end the test.
        std::signal(SIGPIPE, SIG_IGN);
        s_previous = qInstallMessageHandler(listen);
        QVERIFY(!m_out.isEmpty());
        QCOMPARE(QGuiApplication::screens().size(), 2);
        m_kwin.pictures.insert(u"DP-1"_s, nativePicture({120, 100}, 2, 0x10));
        m_kwin.pictures.insert(u"HDMI-1"_s, nativePicture({100, 80}, 1, 0x20));
        QDBusConnection bus = QDBusConnection::sessionBus();
        QVERIFY2(bus.isConnected(), "no session bus (run under dbus-run-session)");
        QVERIFY(bus.registerService(u"org.kde.KWin.ScreenShot2"_s));
        QVERIFY(bus.registerObject(u"/org/kde/KWin/ScreenShot2"_s, &m_kwin, QDBusConnection::ExportAllSlots));
        // As the program does (main.cpp), for the helper's call.
        QVERIFY(bus.registerService(u"org.plasmafusion.CopyTextOverlay"_s));
        QVERIFY(bus.registerObject(u"/"_s, &m_overlay, QDBusConnection::ExportScriptableSlots));
        QVERIFY(bus.registerService(u"org.kde.klipper"_s));
        QVERIFY(bus.registerObject(u"/klipper"_s, &m_klipper, QDBusConnection::ExportAllSlots));
        QVERIFY(bus.registerService(u"org.kde.plasmashell"_s));
        QVERIFY(bus.registerObject(u"/org/kde/osdService"_s, &m_osd, QDBusConnection::ExportAllSlots));
    }
    void init()
    {
        QFile::remove(m_out + u"/runs"_s);
        QFile::remove(m_out + u"/region.png"_s);
        QFile::remove(m_out + u"/mode"_s);
        QFile::remove(m_out + u"/hold"_s);
        QFile::remove(qEnvironmentVariable("XDG_CONFIG_HOME") + u"/spectaclerc"_s);
        m_kwin.pictures.insert(u"DP-1"_s, nativePicture({120, 100}, 2, 0x10));
        m_kwin.pictures.insert(u"HDMI-1"_s, nativePicture({100, 80}, 1, 0x20));
        m_kwin.asked.clear();
        m_kwin.refuseAll = false;
        m_kwin.refused = QStringList{u"refused"_s};
        m_klipper.copied.clear();
        m_osd.shown.clear();
        m_overlay.ocrLanguageStore()->setTesseractProgram({});
    }
    void cleanup()
    {
        // A failed case may leave its selection open or its helper reading: end both, so that the
        // next case starts as the program would.
        const auto left = overlays();
        for (QQuickWindow *window : left) {
            QMetaObject::invokeMethod(window, "cancelled");
        }
        m_overlay.pinManager()->closeAllPins();
        QFile::remove(m_out + u"/hold"_s);
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QTRY_VERIFY_WITH_TIMEOUT(privateDirs().isEmpty(), 15000);
    }

    void handsOverTheBox()
    {
        // The helper's call: busctl --user call org.plasmafusion.CopyTextOverlay / org.plasmafusion.CopyTextOverlay Start
        const QDBusMessage start =
            QDBusMessage::createMethodCall(u"org.plasmafusion.CopyTextOverlay"_s, u"/"_s, u"org.plasmafusion.CopyTextOverlay"_s, u"Start"_s);
        QDBusConnection::sessionBus().asyncCall(start);
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_kwin.asked, (QStringList{u"DP-1"_s, u"HDMI-1"_s}));
        for (QScreen *screen : QGuiApplication::screens()) {
            QQuickWindow *window = overlayOn(screen->name());
            QVERIFY2(window, qPrintable(screen->name()));
            QCOMPARE(window->screen(), screen);
            QCOMPARE(window->geometry(), screen->geometry());
        }
        QQuickWindow *window = overlayOn(u"DP-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {10, 20}, {60, 45});
        // Every window closes; the box (10, 20) 50 x 25 at scale 2 is 100 x 50 native pixels at (20, 40).
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QImage area;
        handedOver(area);
        if (QTest::currentTestFailed()) {
            return;
        }
        QCOMPARE(area.size(), QSize(100, 50));
        QCOMPARE(QColor(area.pixel(0, 0)), QColor(20, 40, 0x10));
        QCOMPARE(QColor(area.pixel(99, 49)), QColor(119, 89, 0x10));
        // The private directory goes once the helper is done with it.
        QTRY_VERIFY_WITH_TIMEOUT(privateDirs().isEmpty(), 5000);
    }
    void otherScreen()
    {
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QQuickWindow *window = overlayOn(u"HDMI-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {55, 35}, {5, 5});
        QImage area;
        handedOver(area);
        if (QTest::currentTestFailed()) {
            return;
        }
        QCOMPARE(area.size(), QSize(50, 30));
        QCOMPARE(QColor(area.pixel(0, 0)), QColor(5, 5, 0x20));
        QCOMPARE(QColor(area.pixel(49, 29)), QColor(54, 34, 0x20));
        QTRY_VERIFY_WITH_TIMEOUT(privateDirs().isEmpty(), 5000);
    }
    void cancels_data()
    {
        QTest::addColumn<bool>("esc");
        QTest::newRow("Esc") << true;
        QTest::newRow("a click") << false;
    }
    void cancels()
    {
        QFETCH(bool, esc);
        m_overlay.Start();
        // A second press while the box is chosen: nothing more asked of KWin, no more windows.
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_kwin.asked.size(), 2);
        QQuickWindow *window = overlayOn(u"DP-1"_s);
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        if (esc) {
            QTest::keyClick(window, Qt::Key_Escape);
        } else {
            QTest::mouseClick(window, Qt::LeftButton, {}, {30, 30});
        }
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QTest::qWait(500);
        QCOMPARE(runs(), QStringList());
        QCOMPARE(privateDirs(), QStringList());
    }
    void waitsForTheHelper()
    {
        // The helper still reads the first area (Tesseract): a press meanwhile shows nothing, as
        // the helper would drop a second area (its lock).
        QFile hold(m_out + u"/hold"_s);
        QVERIFY(hold.open(QIODevice::WriteOnly));
        hold.close();
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QQuickWindow *window = overlayOn(u"DP-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {10, 20}, {60, 45});
        QTRY_VERIFY_WITH_TIMEOUT(QFile::exists(m_out + u"/region.png"_s), 5000);
        m_overlay.Start();
        QTest::qWait(500);
        QVERIFY(overlays().isEmpty());
        QCOMPARE(m_kwin.asked.size(), 2);
        QCOMPARE(runs(), QStringList());
        // Done: the next press shows the selection again.
        QFile::remove(hold.fileName());
        QTRY_COMPARE_WITH_TIMEOUT(runs().size(), 1, 15000);
        QTRY_VERIFY_WITH_TIMEOUT(privateDirs().isEmpty(), 5000);
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_kwin.asked.size(), 4);
        window = overlayOn(u"DP-1"_s);
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        QTest::keyClick(window, Qt::Key_Escape);
    }
    void partlyRefused()
    {
        // KWin refuses one screen and gives the other: the helper's own way once, no window, and
        // the picture that comes after the refusal is not kept until the next press.
        m_kwin.refused = QStringList{u"DP-1"_s};
        QTest::ignoreMessage(QtInfoMsg, "copytext-overlay: a picture of HDMI-1 after the end, dropped");
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(runs(), QStringList{u"|1"_s}, 5000);
        QTest::qWait(500);
        QCOMPARE(runs(), QStringList{u"|1"_s});
        QVERIFY(overlays().isEmpty());
    }
    void refusedFallsBack()
    {
        m_kwin.refuseAll = true;
        m_overlay.Start();
        // Once, with no picture and no window: the helper's own way, Spectacle's selection.
        QTRY_COMPARE_WITH_TIMEOUT(runs(), QStringList{u"|1"_s}, 5000);
        QTest::qWait(500);
        QCOMPARE(runs(), QStringList{u"|1"_s});
        QVERIFY(overlays().isEmpty());
    }
    void noWindowFallsBack_data()
    {
        QTest::addColumn<QByteArray>("qml");
        // An object that is not a window, and a window that cannot be made (a property it needs
        // that the overlay does not give).
        QTest::newRow("not a window") << QByteArray("import QtQuick\nItem {}\n");
        QTest::newRow("no object") << QByteArray("import QtQuick\nWindow { required property int missing }\n");
    }
    void noWindowFallsBack()
    {
        QFETCH(QByteArray, qml);
        // An overlay of its own with that QML (the bus's keeps its own for the other cases).
        Overlay overlay;
        auto *component = overlay.findChild<QQmlComponent *>();
        QVERIFY(component);
        component->setData(qml, QUrl());
        QVERIFY2(component->isReady(), qPrintable(component->errorString()));
        s_said.clear();
        overlay.Start();
        // The helper's own way once, no window, and the overlay not said shown.
        QTRY_COMPARE_WITH_TIMEOUT(runs(), QStringList{u"|1"_s}, 5000);
        QVERIFY(overlays().isEmpty());
        // Not stuck: the next press asks KWin again, and goes the helper's way again.
        overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(runs(), (QStringList{u"|1"_s, u"|1"_s}), 5000);
        QTest::qWait(500);
        QCOMPARE(runs(), (QStringList{u"|1"_s, u"|1"_s}));
        QCOMPARE(m_kwin.asked.size(), 4);
        QVERIFY(overlays().isEmpty());
        QVERIFY2(s_said.contains(u"copytext-overlay: no overlay window, Spectacle's selection instead"_s), qPrintable(s_said.join(u'\n')));
        QVERIFY2(s_said.filter(u"copytext-overlay: shown in"_s).isEmpty(), qPrintable(s_said.join(u'\n')));
    }
    void pinModeCreatesFloatingWindow()
    {
        QDBusMessage start =
            QDBusMessage::createMethodCall(u"org.plasmafusion.CopyTextOverlay"_s, u"/"_s, u"org.plasmafusion.CopyTextOverlay"_s, u"StartMode"_s);
        start.setArguments({u"pin"_s});
        QDBusConnection::sessionBus().asyncCall(start);
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_overlay.mode(), u"pin"_s);

        QQuickWindow *window = overlayOn(u"DP-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {10, 15}, {60, 55});

        // Overlay closes immediately while pinned window stays open.
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QCOMPARE(m_overlay.pinManager()->pinCount(), 1);
        const int pinId = m_overlay.pinManager()->pinIds().constFirst();
        QCOMPARE(m_overlay.pinManager()->pinMargins(pinId), QMargins(10, 15, 0, 0));
        QCOMPARE(m_overlay.pinManager()->pinSize(pinId), QSize(50, 40));

        // Subsequent Start() works immediately even while the pin remains open!
        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_overlay.pinManager()->pinCount(), 1);
        QMetaObject::invokeMethod(overlayOn(u"DP-1"_s), "cancelled");
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
    }
    void colorModePicksAndCopiesViaKlipper()
    {
        // Fill DP-1 with pure red so the sampled OKLCH and HEX values are exact and deterministic.
        QImage redPic(240, 200, QImage::Format_ARGB32);
        redPic.fill(QColor(255, 0, 0));
        redPic.setDevicePixelRatio(2.0);
        m_kwin.pictures.insert(u"DP-1"_s, redPic);

        QDBusMessage start =
            QDBusMessage::createMethodCall(u"org.plasmafusion.CopyTextOverlay"_s, u"/"_s, u"org.plasmafusion.CopyTextOverlay"_s, u"StartMode"_s);
        start.setArguments({u"color"_s});
        QDBusConnection::sessionBus().asyncCall(start);
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_overlay.mode(), u"color"_s);

        QQuickWindow *window = overlayOn(u"DP-1"_s);
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        QTest::mouseClick(window, Qt::LeftButton, {}, {25, 25});
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QTRY_COMPARE_WITH_TIMEOUT(m_klipper.copied.size(), 1, 5000);
        QCOMPARE(m_klipper.copied.constFirst(), u"oklch(62.8% 0.258 29.2)"_s);
        QTRY_COMPARE_WITH_TIMEOUT(m_osd.shown.size(), 1, 5000);
        QCOMPARE(m_osd.shown.constFirst().first, u"color-picker"_s);
        QCOMPARE(m_osd.shown.constFirst().second, u"oklch(62.8% 0.258 29.2)"_s);
    }
    void qrModeDecodesAndCopiesSafely()
    {
        // Place a deterministic Version-1 QR code encoding "https://kde.org" onto DP-1 (240x200 native).
        QImage dp1(240, 200, QImage::Format_ARGB32);
        dp1.fill(Qt::white);
        const QImage qr = makeFlowQrImage("https://kde.org", 6, 4); // 174x174
        for (int y = 0; y < qr.height(); ++y) {
            for (int x = 0; x < qr.width(); ++x) {
                dp1.setPixel(10 + x, 10 + y, qr.pixel(x, y));
            }
        }
        dp1.setDevicePixelRatio(2.0);
        m_kwin.pictures.insert(u"DP-1"_s, dp1);

        QDBusMessage start =
            QDBusMessage::createMethodCall(u"org.plasmafusion.CopyTextOverlay"_s, u"/"_s, u"org.plasmafusion.CopyTextOverlay"_s, u"StartMode"_s);
        start.setArguments({u"qr"_s});
        QDBusConnection::sessionBus().asyncCall(start);
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QCOMPARE(m_overlay.mode(), u"qr"_s);

        QQuickWindow *window = overlayOn(u"DP-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {2, 2}, {100, 96});
        QTRY_VERIFY_WITH_TIMEOUT(overlays().isEmpty(), 5000);
        QTRY_COMPARE_WITH_TIMEOUT(m_klipper.copied.size(), 1, 5000);
        QCOMPARE(m_klipper.copied.constFirst(), u"https://kde.org"_s);
        QTRY_COMPARE_WITH_TIMEOUT(m_osd.shown.size(), 1, 5000);
        QVERIFY2(m_osd.shown.constFirst().second.contains(u"(URL not opened)"_s), qPrintable(m_osd.shown.constFirst().second));
    }
    void forwardsExplicitOcrLanguage()
    {
        QTemporaryDir fakeBin;
        QVERIFY(fakeBin.isValid());
        const QString fakeTess = fakeBin.filePath(u"fake-tess.sh"_s);
        QFile f(fakeTess);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("#!/bin/sh\nprintf 'List of available languages (4):\\neng\\ndeu\\nfra\\nosd\\n'\n");
        f.close();
        QVERIFY(QFile::setPermissions(fakeTess, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));

        m_overlay.ocrLanguageStore()->setTesseractProgram(fakeTess);
        m_overlay.ocrLanguageStore()->loadAvailableLanguages({u"eng"_s, u"deu"_s, u"fra"_s});
        QVERIFY(m_overlay.ocrLanguageStore()->setSelectedLanguages({u"deu"_s, u"eng"_s}));

        m_overlay.Start();
        QTRY_COMPARE_WITH_TIMEOUT(overlays().size(), 2, 5000);
        QQuickWindow *window = overlayOn(u"DP-1"_s);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        drag(window, {10, 20}, {60, 45});

        QTRY_COMPARE_WITH_TIMEOUT(runs().size(), 1, 5000);
        const QString run = runs().constFirst();
        const QRegularExpression expected(u"^--image %1/plasma-fusion-copytext-overlay\\.[^/]+/region\\.png --lang deu\\+eng\\|$"_s.arg(
            QRegularExpression::escape(qEnvironmentVariable("XDG_RUNTIME_DIR"))));
        QVERIFY2(expected.match(run).hasMatch(), qPrintable(run));
        QTRY_VERIFY_WITH_TIMEOUT(privateDirs().isEmpty(), 5000);
    }
};

int main(int argc, char **argv)
{
    QTemporaryDir config;
    QTemporaryDir xdgConfig;
    QTemporaryDir runtime; // the runtime directory (0700, as Qt wants it)
    QTemporaryDir out;
    if (!config.isValid() || !xdgConfig.isValid() || !runtime.isValid() || !out.isValid()) {
        return 1;
    }
    QFile screens(config.filePath(u"screens.json"_s));
    if (!screens.open(QIODevice::WriteOnly) || screens.write(s_screens) < 0) {
        return 1;
    }
    screens.close();
    const QByteArray platform = "offscreen:configfile=" + screens.fileName().toLocal8Bit();
    qputenv("QT_QPA_PLATFORM", platform);
    qputenv("XDG_CONFIG_HOME", xdgConfig.path().toLocal8Bit());
    qputenv("XDG_RUNTIME_DIR", runtime.path().toLocal8Bit());
    qputenv("FLOW_OUT", out.path().toLocal8Bit());
    QGuiApplication app(argc, argv);
    FlowTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "flowtest.moc"
