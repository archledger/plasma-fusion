// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include <KLocalizedQmlContext>

#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTest>

using namespace Qt::StringLiterals;

// The picture under the veil: one known colour.
static const QColor s_picture(0xf4, 0xf5, 0xf7);

class Picture : public QQuickImageProvider
{
public:
    Picture()
        : QQuickImageProvider(QQuickImageProvider::Image)
    {
    }
    QImage requestImage(const QString &, QSize *size, const QSize &) override
    {
        QImage image(1440, 900, QImage::Format_RGB32);
        image.fill(s_picture);
        if (size) {
            *size = image.size();
        }
        return image;
    }
};

// The overlay's QML offscreen against the CopyText board: the hint 46 px from the top, centred,
// 32 px high, gone once the drag starts; the veil (rgba 8 11 22 0.45) outside the box, the picture
// inside, the accent edge (#5b9dff) 2 px around it; a drag chooses its box, Esc, a click and a box
// under 4 px cancel.
class OverlayTest : public QObject
{
    Q_OBJECT

    QQmlEngine m_engine;
    std::unique_ptr<QQuickWindow> m_window;

    static QQuickItem *findVisualItem(QQuickItem *root, const QString &name)
    {
        if (!root) {
            return nullptr;
        }
        if (root->objectName() == name) {
            return root;
        }
        const auto children = root->childItems();
        for (QQuickItem *child : children) {
            if (QQuickItem *found = findVisualItem(child, name)) {
                return found;
            }
        }
        return nullptr;
    }
    QQuickItem *item(const char *name) const
    {
        const QString target = QString::fromLatin1(name);
        if (QQuickItem *found = m_window->findChild<QQuickItem *>(target)) {
            return found;
        }
        return findVisualItem(m_window->contentItem(), target);
    }
    QColor at(int x, int y) const
    {
        return m_window->grabWindow().pixelColor(x, y);
    }
    static bool near(const QColor &a, const QColor &b)
    {
        return qAbs(a.red() - b.red()) <= 3 && qAbs(a.green() - b.green()) <= 3 && qAbs(a.blue() - b.blue()) <= 3;
    }

private Q_SLOTS:
    void initTestCase()
    {
        KLocalization::setupLocalizedContext(&m_engine);
        m_engine.addImageProvider(u"capture"_s, new Picture);
    }
    void init()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(OVERLAY_QML)));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QObject *object = component.createWithInitialProperties({{u"screenName"_s, u"DP-1"_s}, {u"picture"_s, QUrl(u"image://capture/DP-1/1"_s)}});
        m_window.reset(qobject_cast<QQuickWindow *>(object));
        QVERIFY(m_window);
        m_window->resize(1440, 900);
        m_window->show();
        m_window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(m_window.get()));
    }
    void cleanup()
    {
        m_window.reset();
    }

    void hint()
    {
        QQuickItem *hint = item("hint");
        QVERIFY(hint);
        QVERIFY(hint->isVisible());
        QCOMPARE(hint->y(), 46.0);
        QCOMPARE(hint->height(), 32.0);
        QVERIFY2(qAbs(hint->x() + hint->width() / 2 - 720.0) <= 0.5,
                 qPrintable(u"hint x %1 width %2 window %3"_s.arg(hint->x()).arg(hint->width()).arg(m_window->width())));
        QVERIFY(!item("edge")->isVisible());
    }
    void veil()
    {
        // The veil over the picture everywhere while no box is drawn.
        const QColor veiled = at(700, 600);
        const QColor expected(qRound(0.55 * s_picture.red() + 0.45 * 8),
                              qRound(0.55 * s_picture.green() + 0.45 * 11),
                              qRound(0.55 * s_picture.blue() + 0.45 * 22));
        QVERIFY2(near(veiled, expected), qPrintable(veiled.name() + u" not "_s + expected.name()));
    }
    void dragChooses()
    {
        QSignalSpy chosen(m_window.get(), SIGNAL(chosen(QString, QRectF)));
        QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(100, 120));
        QTest::mouseMove(m_window.get(), QPoint(250, 160));
        QTest::mouseMove(m_window.get(), QPoint(400, 220));
        // Drawing: the hint goes, the box is clear, its edge accent.
        QVERIFY(!item("hint")->isVisible());
        QVERIFY(item("edge")->isVisible());
        QVERIFY2(near(at(250, 170), s_picture), qPrintable(at(250, 170).name()));
        QVERIFY2(near(at(99, 170), QColor(0x5b, 0x9d, 0xff)), qPrintable(at(99, 170).name()));
        QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, QPoint(400, 220));
        QCOMPARE(chosen.size(), 1);
        QCOMPARE(chosen.at(0).at(0).toString(), u"DP-1"_s);
        QCOMPARE(chosen.at(0).at(1).toRectF(), QRectF(100, 120, 300, 100));
    }
    void dragUpwardsChooses()
    {
        QSignalSpy chosen(m_window.get(), SIGNAL(chosen(QString, QRectF)));
        QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(400, 220));
        QTest::mouseMove(m_window.get(), QPoint(100, 120));
        QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, QPoint(100, 120));
        QCOMPARE(chosen.size(), 1);
        QCOMPARE(chosen.at(0).at(1).toRectF(), QRectF(100, 120, 300, 100));
    }
    void cancels_data()
    {
        QTest::addColumn<QString>("how");
        QTest::newRow("Esc") << u"esc"_s;
        QTest::newRow("a click") << u"click"_s;
        QTest::newRow("a box under 4 px") << u"tiny"_s;
    }
    void cancels()
    {
        QFETCH(QString, how);
        QSignalSpy chosen(m_window.get(), SIGNAL(chosen(QString, QRectF)));
        QSignalSpy cancelled(m_window.get(), SIGNAL(cancelled()));
        if (how == u"esc"_s) {
            QTest::keyClick(m_window.get(), Qt::Key_Escape);
        } else {
            QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(300, 300));
            if (how == u"tiny"_s) {
                QTest::mouseMove(m_window.get(), QPoint(302, 340));
            }
            QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, how == u"tiny"_s ? QPoint(302, 340) : QPoint(300, 300));
        }
        QCOMPARE(cancelled.size(), 1);
        QCOMPARE(chosen.size(), 0);
    }
    void modeSwitching()
    {
        QSignalSpy modeSpy(m_window.get(), SIGNAL(modeChangedByUser(QString)));
        QQuickItem *toolbar = item("modeToolbar");
        QVERIFY(toolbar);
        QVERIFY(toolbar->isVisible());
        QCOMPARE(m_window->property("mode").toString(), u"ocr"_s);

        // Digit shortcuts switch modes cleanly: 2=pin, 3=color, 4=qr, 1=ocr.
        QTest::keyClick(m_window.get(), Qt::Key_2);
        QCOMPARE(m_window->property("mode").toString(), u"pin"_s);
        QCOMPARE(modeSpy.size(), 1);
        QCOMPARE(modeSpy.last().at(0).toString(), u"pin"_s);

        // Color mode removes the dark veil so screen colors stay true.
        QTest::keyClick(m_window.get(), Qt::Key_3);
        QCOMPARE(m_window->property("mode").toString(), u"color"_s);
        QVERIFY2(near(at(700, 600), s_picture), qPrintable(at(700, 600).name()));
        QVERIFY(item("colorFormatButton")->isVisible());

        QTest::keyClick(m_window.get(), Qt::Key_4);
        QCOMPARE(m_window->property("mode").toString(), u"qr"_s);

        QTest::keyClick(m_window.get(), Qt::Key_1);
        QCOMPARE(m_window->property("mode").toString(), u"ocr"_s);

        // Toolbar hides while drawing a box.
        QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(100, 140));
        QTest::mouseMove(m_window.get(), QPoint(240, 220));
        QVERIFY(!toolbar->isVisible());
        QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, QPoint(240, 220));
    }
    void colorPickerLoupeAndKeys()
    {
        QSignalSpy fmtSpy(m_window.get(), SIGNAL(colorFormatCycleRequested()));
        QSignalSpy nudgeSpy(m_window.get(), SIGNAL(colorNudgeRequested(QString, int, int)));
        QSignalSpy pickSpy(m_window.get(), SIGNAL(colorPicked(QString, int, int)));

        QTest::keyClick(m_window.get(), Qt::Key_3);
        QCOMPARE(m_window->property("mode").toString(), u"color"_s);
        QQuickItem *loupe = item("colorLoupe");
        QVERIFY(loupe);
        QVERIFY(loupe->isVisible());

        // Move mouse updates sampled native coordinates.
        QTest::mouseMove(m_window.get(), QPoint(200, 150));
        QCOMPARE(m_window->property("sampleNativeX").toInt(), 200);
        QCOMPARE(m_window->property("sampleNativeY").toInt(), 150);

        // Tab cycles OKLCH -> HEX -> RGB -> OKLCH.
        QCOMPARE(m_window->property("colorFormat").toString(), u"oklch"_s);
        QTest::keyClick(m_window.get(), Qt::Key_Tab);
        QCOMPARE(m_window->property("colorFormat").toString(), u"hex"_s);
        QTest::keyClick(m_window.get(), Qt::Key_Tab);
        QCOMPARE(m_window->property("colorFormat").toString(), u"rgb"_s);
        QTest::keyClick(m_window.get(), Qt::Key_Tab);
        QCOMPARE(m_window->property("colorFormat").toString(), u"oklch"_s);
        QCOMPARE(fmtSpy.size(), 3);

        // Arrow nudges +/-1 px; Shift+Arrow nudges +/-10 px.
        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QCOMPARE(m_window->property("sampleNativeX").toInt(), 201);
        QTest::keyClick(m_window.get(), Qt::Key_Down, Qt::ShiftModifier);
        QCOMPARE(m_window->property("sampleNativeY").toInt(), 160);
        QCOMPARE(nudgeSpy.size(), 2);

        // Return emits colorPicked for the current native pixel.
        QTest::keyClick(m_window.get(), Qt::Key_Return);
        QCOMPARE(pickSpy.size(), 1);
        QCOMPARE(pickSpy.at(0).at(0).toString(), u"DP-1"_s);
        QCOMPARE(pickSpy.at(0).at(1).toInt(), 201);
        QCOMPARE(pickSpy.at(0).at(2).toInt(), 160);
    }
    void ocrLanguageSelector()
    {
        QSignalSpy langSpy(m_window.get(), SIGNAL(languageToggled(QString)));
        m_window->setProperty("availableLanguages", QVariant::fromValue(QStringList{u"eng"_s, u"deu"_s, u"fra"_s}));
        m_window->setProperty("selectedLanguages", QVariant::fromValue(QStringList{u"eng"_s}));

        QQuickItem *langBtn = item("ocrLangButton");
        QQuickItem *langMenu = item("ocrLangMenu");
        QVERIFY(langBtn && langMenu);
        QVERIFY(langBtn->isVisible());
        QVERIFY(!langMenu->isVisible());
        // Wait for Row layout polish after availableLanguages makes ocrLangButton visible.
        QTRY_VERIFY(langBtn->x() > 0 && langBtn->width() > 0);

        // Click OCR language pill -> dropdown opens.
        const QPoint btnCenter = langBtn->mapToScene(QPointF(langBtn->width() / 2.0, langBtn->height() / 2.0)).toPoint();
        QTest::mouseClick(m_window.get(), Qt::LeftButton, {}, btnCenter);
        QVERIFY(langMenu->isVisible());

        // Click "deu" chip -> emits languageToggled("deu") and adds to selectedLanguages.
        QQuickItem *deuChip = item("langChip_deu");
        QVERIFY(deuChip);
        QTRY_VERIFY(deuChip->width() > 0 && deuChip->height() > 0);
        const QPoint chipCenter = deuChip->mapToScene(QPointF(deuChip->width() / 2.0, deuChip->height() / 2.0)).toPoint();
        QTest::mouseClick(m_window.get(), Qt::LeftButton, {}, chipCenter);
        QCOMPARE(langSpy.size(), 1);
        QCOMPARE(langSpy.at(0).at(0).toString(), u"deu"_s);
        QCOMPARE(m_window->property("selectedLanguages").toStringList(), (QStringList{u"eng"_s, u"deu"_s}));

        // Switching to Pin mode hides language button and closes menu.
        QTest::keyClick(m_window.get(), Qt::Key_2);
        QVERIFY(!langBtn->isVisible());
        QVERIFY(!langMenu->isVisible());
    }
    void modeSwitchDiscardsInFlightPointerGesture()
    {
        QSignalSpy chosen(m_window.get(), SIGNAL(chosen(QString, QRectF)));
        QSignalSpy picked(m_window.get(), SIGNAL(colorPicked(QString, int, int)));
        QSignalSpy cancelled(m_window.get(), SIGNAL(cancelled()));

        // Press in Color mode -> switch to Pin with '2' -> move -> release must NOT pin from (0,0).
        QTest::keyClick(m_window.get(), Qt::Key_3);
        QCOMPARE(m_window->property("mode").toString(), u"color"_s);
        QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(300, 300));
        QTest::keyClick(m_window.get(), Qt::Key_2);
        QCOMPARE(m_window->property("mode").toString(), u"pin"_s);
        QTest::mouseMove(m_window.get(), QPoint(340, 340));
        QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, QPoint(340, 340));
        QCOMPARE(chosen.size(), 0);
        QCOMPARE(picked.size(), 0);
        QCOMPARE(cancelled.size(), 0);

        // Press in Pin mode -> switch to Color with '3' -> release must NOT pick a color.
        QTest::mousePress(m_window.get(), Qt::LeftButton, {}, QPoint(200, 200));
        QTest::keyClick(m_window.get(), Qt::Key_3);
        QCOMPARE(m_window->property("mode").toString(), u"color"_s);
        QTest::mouseRelease(m_window.get(), Qt::LeftButton, {}, QPoint(220, 220));
        QCOMPARE(chosen.size(), 0);
        QCOMPARE(picked.size(), 0);
    }
    void ocrLanguageKeyboardAndScrollBounds()
    {
        QSignalSpy langSpy(m_window.get(), SIGNAL(languageToggled(QString)));
        QStringList manyLangs;
        for (int i = 0; i < 100; ++i) {
            manyLangs.append(u"lang%1"_s.arg(i, 3, 10, QLatin1Char('0')));
        }
        m_window->resize(640, 320);
        m_window->setProperty("availableLanguages", QVariant::fromValue(manyLangs));
        m_window->setProperty("selectedLanguages", QVariant::fromValue(QStringList{u"lang000"_s}));

        // Keyboard shortcut 'L' opens the OCR language selector and focuses the first chip.
        QTest::keyClick(m_window.get(), Qt::Key_L);
        QQuickItem *langMenu = item("ocrLangMenu");
        QQuickItem *langFlick = item("langChipFlick");
        QVERIFY(langMenu && langFlick);
        QTRY_VERIFY(langMenu->isVisible());
        QVERIFY2(langMenu->y() + langMenu->height() <= 320.0,
                 qPrintable(u"menu overflows 320px screen: y=%1 h=%2"_s.arg(langMenu->y()).arg(langMenu->height())));
        QVERIFY2(langFlick->property("contentHeight").toReal() > langFlick->height(),
                 qPrintable(u"expected scrollable chip list: contentH=%1 h=%2"_s.arg(langFlick->property("contentHeight").toReal()).arg(langFlick->height())));

        // Move focus to the second chip via Tab and toggle with Space (no pointer needed).
        QTRY_VERIFY(item("langChip_lang000")->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Tab);
        QTRY_VERIFY(item("langChip_lang001")->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QCOMPARE(langSpy.size(), 1);
        QCOMPARE(langSpy.at(0).at(0).toString(), u"lang001"_s);
        QCOMPARE(m_window->property("selectedLanguages").toStringList(), (QStringList{u"lang000"_s, u"lang001"_s}));
    }
    void hiDpiFractionalMappingAndHairline()
    {
        // 2880x1800 @ 1.75x -> logical window 1646x1029 (1646 * 1.75 = 2880.5 != 2880,
        // 1029 * 1.75 = 1800.75 != 1800). Overlay.qml maps coordinates using native/window ratios.
        m_window->resize(1646, 1029);
        m_window->setProperty("captureDpr", 1.75);
        m_window->setProperty("nativeWidth", 2880);
        m_window->setProperty("nativeHeight", 1800);
        QTest::keyClick(m_window.get(), Qt::Key_3);
        QCOMPARE(m_window->property("mode").toString(), u"color"_s);

        // Logical y=1028 -> floor(1028 * 1800 / 1029) = 1798 (multiplying by 1.75 gave 1799!).
        QMetaObject::invokeMethod(m_window.get(), "sampleAt", Q_ARG(QVariant, 800.0), Q_ARG(QVariant, 1028.0));
        QCOMPARE(m_window->property("sampleNativeY").toInt(), 1798);
        QCOMPARE(m_window->property("sampleNativeX").toInt(), int(std::floor(800.0 * 2880.0 / 1646.0)));

        // DPR-snapped hairline property must exist and drive 1 px borders.
        const QVariant hairlineVar = m_window->property("hairline");
        QVERIFY2(hairlineVar.isValid() && hairlineVar.toReal() > 0.0, "Overlay must expose DPR-snapped hairline property");
        const qreal dpr = m_window->devicePixelRatio() > 0.0 ? m_window->devicePixelRatio() : 1.0;
        const qreal expectedHairline = std::max(1.0, std::floor(dpr + 0.25)) / dpr;
        QVERIFY(std::abs(hairlineVar.toReal() - expectedHairline) < 1e-6);
    }
};

QTEST_MAIN(OverlayTest)
#include "overlaytest.moc"
