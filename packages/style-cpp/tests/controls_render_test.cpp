/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "animations.h"
#include "config.h"
#include "paint.h"
#include "style.h"

#include <KColorScheme>
#include <KConfig>
#include <KConfigGroup>
#include <KSharedConfig>

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDial>
#include <QDir>
#include <QFocusFrame>
#include <QImage>
#include <QLineEdit>
#include <QListWidget>
#include <QMdiArea>
#include <QMdiSubWindow>
#include <QPainter>
#include <QPalette>
#include <QPlainTextEdit>
#include <QProgressBar>
#include <QProxyStyle>
#include <QPushButton>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRadioButton>
#include <QSGRendererInterface>
#include <QScrollBar>
#include <QSignalSpy>
#include <QSlider>
#include <QSpinBox>
#include <QStyle>
#include <QStyleFactory>
#include <QStyleOptionComboBox>
#include <QStyleOptionFocusRect>
#include <QStyleOptionSlider>
#include <QStyleOptionSpinBox>
#include <QStyleOptionTab>
#include <QStyleOptionTitleBar>
#include <QTabBar>
#include <QTemporaryDir>
#include <QTest>
#include <QTextEdit>
#include <QToolButton>
#include <QWidget>

#include <cmath>
#include <memory>

namespace
{

QPalette loadSchemePalette(const QString &filename)
{
    const QString path = QStringLiteral(PF_COLOR_SCHEMES_DIR) + QLatin1Char('/') + filename;
    const KSharedConfig::Ptr cfg = KSharedConfig::openConfig(path, KConfig::SimpleConfig);
    return KColorScheme::createApplicationPalette(cfg);
}

bool colorsNear(const QColor &a, const QColor &b, int tolerance = 4)
{
    return std::abs(a.red() - b.red()) <= tolerance && std::abs(a.green() - b.green()) <= tolerance && std::abs(a.blue() - b.blue()) <= tolerance
        && std::abs(a.alpha() - b.alpha()) <= tolerance;
}

bool isAccentBlueDominant(const QColor &c)
{
    return c.alpha() > 200 && c.blue() >= c.green() + 15 && c.blue() >= c.red() + 40;
}

QImage renderWidgetOnBackground(QWidget *widget, const QColor &bg)
{
    QImage image(widget->size(), QImage::Format_ARGB32_Premultiplied);
    image.fill(bg);
    QPainter painter(&image);
    widget->render(&painter, QPoint(0, 0), QRegion(), QWidget::DrawChildren);
    return image;
}

void setAnimationFactorConfig(qreal factor)
{
    KSharedConfig::Ptr globalsRc = KSharedConfig::openConfig(QStringLiteral("kdeglobals"));
    KConfigGroup kde(globalsRc, QStringLiteral("KDE"));
    kde.writeEntry("AnimationDurationFactor", factor, KConfig::Notify);
    globalsRc->sync();
}

} // namespace

class ControlsRenderTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase();
    void testPushButtonAndLineEdit10pxCornersDarkAndLight();
    void testFocusHaloOutside2pxGapAndBoundedCells();
    void testAllSculptedPrimitivesAndFallback();
    void testMutedTextSecondaryHierarchy();
    void testTitleBarHeaderColorsAndMdiSubWindow();
    void testScrollBarArrowlessFullSpanAndHitTest();
    void testTextEditAndPlainTextEditRoundedFrameAndFocusHalo();
    void testQqc2QuickItemFocusRectHaloAndClipSafety();
    void testColorSchemeChangeRepaintsVisibleWidgets();
    void testReviewRegressionCases();
    void testTransitionRegistryAndMidAnimationDelete();
    void testKirigamiQqc2DesktopStyleRendersThroughPlasmaFusion();
    void testHiDpiStrokePrecisionAndCheckBoxInset();
};

void ControlsRenderTest::initTestCase()
{
    QStyle *style = QStyleFactory::create(QStringLiteral("PlasmaFusion"));
    QVERIFY2(style != nullptr, "PlasmaFusion plugin must load in offscreen test");
    QApplication::setStyle(style);
}

void ControlsRenderTest::testPushButtonAndLineEdit10pxCornersDarkAndLight()
{
    const struct SchemeCase {
        const char *file;
        QColor containerBg;
        bool dark;
    } cases[] = {
        {"PlasmaFusionDark.colors", QColor(23, 28, 51), true},
        {"PlasmaFusionLight.colors", QColor(246, 247, 250), false},
    };

    for (const auto &c : cases) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(c.file));

        // Primary default push button (140 x 36)
        QPushButton primary(QStringLiteral("Save changes"));
        primary.setPalette(pal);
        primary.setDefault(true);
        primary.resize(140, 36);
        primary.ensurePolished();

        const QImage primaryImg = renderWidgetOnBackground(&primary, c.containerBg);
        // 10 px corner: (2, 2) is distance sqrt(8.5^2 + 8.5^2) > 10 from (10.5, 10.5) so must be container bg,
        // whereas Breeze's 4 px corner fills (2, 2).
        QVERIFY2(colorsNear(primaryImg.pixelColor(1, 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(primaryImg.pixelColor(2, 2), c.containerBg), c.file);
        QVERIFY2(!colorsNear(primaryImg.pixelColor(5, 5), c.containerBg, 10), c.file);
        QVERIFY2(!colorsNear(primaryImg.pixelColor(14, 2), c.containerBg, 10), c.file);

        // Primary Sapphire vertical gradient: top interior brighter than bottom interior, blue dominant.
        const QColor topFill = primaryImg.pixelColor(20, 4);
        const QColor botFill = primaryImg.pixelColor(20, 31);
        QVERIFY2(isAccentBlueDominant(topFill), qPrintable(topFill.name()));
        QVERIFY2(isAccentBlueDominant(botFill), qPrintable(botFill.name()));
        QVERIFY2(topFill.red() > botFill.red() || topFill.green() > botFill.green() || topFill.blue() > botFill.blue(),
                 "Primary button must apply top-to-bottom vertical luminance shading");

        // Pressed primary button: suppressed specular rim + inner top depression shadow.
        const QColor unpressedRim = primaryImg.pixelColor(20, 1);
        primary.setDown(true);
        const QImage pressedImg = renderWidgetOnBackground(&primary, c.containerBg);
        const QColor pressedTop = pressedImg.pixelColor(20, 1);
        QVERIFY2(pressedTop.blue() < unpressedRim.blue(), "Pressed button must suppress top rim and darken");

        // Secondary button (140 x 36)
        QPushButton secondary(QStringLiteral("Cancel"));
        secondary.setPalette(pal);
        secondary.resize(140, 36);
        secondary.ensurePolished();
        const QImage secImg = renderWidgetOnBackground(&secondary, c.containerBg);
        QVERIFY2(colorsNear(secImg.pixelColor(2, 2), c.containerBg), c.file);
        QVERIFY2(!colorsNear(secImg.pixelColor(5, 5), c.containerBg, 4), c.file);

        // LineEdit (180 x 36)
        QLineEdit edit(QStringLiteral("Untitled"));
        edit.setPalette(pal);
        edit.resize(180, 36);
        edit.ensurePolished();
        const QImage editImg = renderWidgetOnBackground(&edit, c.containerBg);
        QVERIFY2(colorsNear(editImg.pixelColor(1, 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(editImg.pixelColor(2, 2), c.containerBg), c.file);
        QVERIFY2(!colorsNear(editImg.pixelColor(5, 5), c.containerBg, 4), c.file);
        QVERIFY2(!colorsNear(editImg.pixelColor(16, 2), c.containerBg, 4), c.file);
    }
}

void ControlsRenderTest::testFocusHaloOutside2pxGapAndBoundedCells()
{
    const struct SchemeCase {
        const char *file;
        QColor containerBg;
    } cases[] = {
        {"PlasmaFusionDark.colors", QColor(23, 28, 51)},
        {"PlasmaFusionLight.colors", QColor(246, 247, 250)},
    };

    for (const auto &c : cases) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(c.file));
        QWidget container;
        container.setPalette(pal);
        container.setAutoFillBackground(true);
        QPalette contPal = pal;
        contPal.setColor(QPalette::Window, c.containerBg);
        container.setPalette(contPal);
        container.resize(240, 150);

        auto *btn = new QPushButton(QStringLiteral("Focus"), &container);
        btn->setPalette(contPal);
        btn->setGeometry(20, 20, 140, 36);

        auto *edit = new QLineEdit(QStringLiteral("Search"), &container);
        edit->setPalette(contPal);
        edit->setGeometry(20, 80, 160, 36);

        container.show();
        btn->setFocus(Qt::TabFocusReason);
        QApplication::processEvents();

        const QImage btnFocused = renderWidgetOnBackground(&container, c.containerBg);
        const int btnTop = btn->y();
        // 2 px gap right outside widget border (btnTop - 1, btnTop - 2) must remain container bg.
        QVERIFY2(colorsNear(btnFocused.pixelColor(90, btnTop - 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(btnFocused.pixelColor(90, btnTop - 2), c.containerBg), c.file);
        // 2 px focus halo outside the 2 px gap (btnTop - 3, btnTop - 4) must show accent blue.
        QVERIFY2(isAccentBlueDominant(btnFocused.pixelColor(90, btnTop - 3)), qPrintable(btnFocused.pixelColor(90, btnTop - 3).name()));
        QVERIFY2(isAccentBlueDominant(btnFocused.pixelColor(90, btnTop - 4)), qPrintable(btnFocused.pixelColor(90, btnTop - 4).name()));

        edit->setFocus(Qt::TabFocusReason);
        QApplication::processEvents();
        const QImage editFocused = renderWidgetOnBackground(&container, c.containerBg);
        const int editTop = edit->y();
        QVERIFY2(colorsNear(editFocused.pixelColor(100, editTop - 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(editFocused.pixelColor(100, editTop - 2), c.containerBg), c.file);
        QVERIFY2(isAccentBlueDominant(editFocused.pixelColor(100, editTop - 3)), qPrintable(editFocused.pixelColor(100, editTop - 3).name()));
        QVERIFY2(isAccentBlueDominant(editFocused.pixelColor(100, editTop - 4)), qPrintable(editFocused.pixelColor(100, editTop - 4).name()));

        // Re-focus (focus -> blur -> re-focus): sibling QFocusFrame must animate back to full halo
        // via companion invalidation without requiring any manual widget/window repaint.
        QTest::qWait(140);
        QFocusFrame *focusFrame = container.findChild<QFocusFrame *>();
        QVERIFY(focusFrame != nullptr);
        btn->setFocus(Qt::TabFocusReason);
        QApplication::processEvents();
        QVERIFY(focusFrame->isVisible());

        struct PaintCounter : public QObject {
            int count = 0;
            bool eventFilter(QObject *, QEvent *ev) override
            {
                if (ev->type() == QEvent::Paint) {
                    ++count;
                }
                return false;
            }
        } paintCounter;
        focusFrame->installEventFilter(&paintCounter);
        QTest::qWait(150);
        focusFrame->removeEventFilter(&paintCounter);
        QVERIFY2(paintCounter.count >= 2,
                 qPrintable(QStringLiteral("Expected >= 2 companion QFocusFrame repaints on re-focus, got %1").arg(paintCounter.count)));

        const QImage frameImg = focusFrame->grab().toImage();
        const int fx = frameImg.width() / 2;
        QVERIFY2(isAccentBlueDominant(frameImg.pixelColor(fx, 0)), qPrintable(frameImg.pixelColor(fx, 0).name(QColor::HexArgb)));
        QVERIFY2(isAccentBlueDominant(frameImg.pixelColor(fx, 1)), qPrintable(frameImg.pixelColor(fx, 1).name(QColor::HexArgb)));
        QVERIFY2(colorsNear(frameImg.pixelColor(fx, 2), c.containerBg), qPrintable(frameImg.pixelColor(fx, 2).name()));
        QVERIFY2(colorsNear(frameImg.pixelColor(fx, 3), c.containerBg), qPrintable(frameImg.pixelColor(fx, 3).name()));
    }

    // List/table cell PE_FrameFocusRect must stay strictly bounded inside opt.rect (zero bleed).
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    QListWidget list;
    list.setPalette(darkPal);
    list.addItem(QStringLiteral("Wallpapers"));
    list.addItem(QStringLiteral("Q3-roadmap.odt"));
    list.setCurrentRow(1);
    list.resize(200, 80);

    QImage cellCanvas(160, 48, QImage::Format_ARGB32_Premultiplied);
    cellCanvas.fill(Qt::transparent);
    {
        QPainter p(&cellCanvas);
        QStyleOptionFocusRect focusOpt;
        focusOpt.palette = darkPal;
        focusOpt.rect = QRect(12, 12, 136, 24);
        focusOpt.state = QStyle::State_Enabled | QStyle::State_HasFocus | QStyle::State_KeyboardFocusChange;
        QApplication::style()->drawPrimitive(QStyle::PE_FrameFocusRect, &focusOpt, &p, &list);
    }
    // Zero overflow outside cell rect (12, 12, 136, 24)
    QCOMPARE(cellCanvas.pixelColor(80, 10).alpha(), 0);
    QCOMPARE(cellCanvas.pixelColor(80, 37).alpha(), 0);
    QCOMPARE(cellCanvas.pixelColor(10, 24).alpha(), 0);
    QCOMPARE(cellCanvas.pixelColor(149, 24).alpha(), 0);
    // Focus stroke rendered cleanly inside cell bounds
    QVERIFY(isAccentBlueDominant(cellCanvas.pixelColor(80, 13)));
}

void ControlsRenderTest::testAllSculptedPrimitivesAndFallback()
{
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    const QPalette lightPal = loadSchemePalette(QStringLiteral("PlasmaFusionLight.colors"));
    const QPalette hcPal = loadSchemePalette(QStringLiteral("PlasmaFusionHighContrast.colors"));

    // 6 px Checkbox
    {
        QCheckBox cb(QStringLiteral("Checked"));
        cb.setPalette(darkPal);
        cb.setChecked(true);
        cb.resize(120, 24);
        QImage indImg(20, 20, QImage::Format_ARGB32_Premultiplied);
        indImg.fill(Qt::transparent);
        {
            QPainter p(&indImg);
            QStyleOptionButton opt;
            opt.initFrom(&cb);
            opt.rect = QRect(0, 0, 20, 20);
            opt.state |= QStyle::State_On;
            QApplication::style()->drawPrimitive(QStyle::PE_IndicatorCheckBox, &opt, &p, &cb);
        }
        // 6 px corner: (1, 1) outside circle of radius 6 centered at (6.5, 6.5) -> alpha 0; (3, 3) inside
        QCOMPARE(indImg.pixelColor(1, 1).alpha(), 0);
        QVERIFY(isAccentBlueDominant(indImg.pixelColor(3, 3)));
    }

    // Circular RadioButton
    {
        QRadioButton rb(QStringLiteral("Selected"));
        rb.setPalette(lightPal);
        rb.setChecked(true);
        QImage radImg(20, 20, QImage::Format_ARGB32_Premultiplied);
        radImg.fill(Qt::transparent);
        {
            QPainter p(&radImg);
            QStyleOptionButton opt;
            opt.initFrom(&rb);
            opt.rect = QRect(0, 0, 20, 20);
            opt.state |= QStyle::State_On;
            QApplication::style()->drawPrimitive(QStyle::PE_IndicatorRadioButton, &opt, &p, &rb);
        }
        QCOMPARE(radImg.pixelColor(1, 1).alpha(), 0);
        QVERIFY(isAccentBlueDominant(radImg.pixelColor(4, 10)));
        QVERIFY(colorsNear(radImg.pixelColor(10, 10), Qt::white, 10));
    }

    // 6 px Capsule Slider & ProgressBar
    {
        QSlider slider(Qt::Horizontal);
        slider.setPalette(darkPal);
        slider.setRange(0, 100);
        slider.setValue(60);
        slider.resize(200, 24);
        const QImage slImg = renderWidgetOnBackground(&slider, QColor(23, 28, 51));
        QVERIFY(isAccentBlueDominant(slImg.pixelColor(20, 12)));
        QVERIFY(colorsNear(slImg.pixelColor(20, 4), QColor(23, 28, 51)));

        QProgressBar bar;
        bar.setPalette(lightPal);
        bar.setTextVisible(false);
        bar.setValue(64);
        bar.resize(200, 10);
        const QImage barImg = renderWidgetOnBackground(&bar, QColor(246, 247, 250));
        QVERIFY(isAccentBlueDominant(barImg.pixelColor(20, 5)));
        QVERIFY(!isAccentBlueDominant(barImg.pixelColor(180, 5)));
    }

    // ComboBox & SpinBox 10 px corners
    {
        QComboBox combo;
        combo.setPalette(darkPal);
        combo.addItem(QStringLiteral("Balanced"));
        combo.resize(160, 36);
        const QImage comboImg = renderWidgetOnBackground(&combo, QColor(23, 28, 51));
        QVERIFY(colorsNear(comboImg.pixelColor(2, 2), QColor(23, 28, 51)));
        QVERIFY(!colorsNear(comboImg.pixelColor(5, 5), QColor(23, 28, 51), 4));

        QSpinBox spin;
        spin.setPalette(lightPal);
        spin.setValue(12);
        spin.resize(120, 36);
        const QImage spinImg = renderWidgetOnBackground(&spin, QColor(246, 247, 250));
        QVERIFY(colorsNear(spinImg.pixelColor(2, 2), QColor(246, 247, 250)));
        QVERIFY(!colorsNear(spinImg.pixelColor(5, 5), QColor(246, 247, 250), 4));
    }

    // Hairline Tabs
    {
        QTabBar tabs;
        tabs.setPalette(darkPal);
        tabs.addTab(QStringLiteral("General"));
        tabs.addTab(QStringLiteral("Display"));
        tabs.setCurrentIndex(0);
        tabs.resize(220, 36);
        const QImage tabImg = renderWidgetOnBackground(&tabs, QColor(23, 28, 51));
        const QRect t0 = tabs.tabRect(0);
        const QRect t1 = tabs.tabRect(1);
        QVERIFY(isAccentBlueDominant(tabImg.pixelColor(t0.center().x(), t0.bottom() - 1)));
        QVERIFY(!isAccentBlueDominant(tabImg.pixelColor(t1.center().x(), t1.bottom() - 1)));
    }

    // 8 px Soft Tinted List Row + Light contrast check
    {
        QListWidget list;
        list.setPalette(lightPal);
        list.addItem(QStringLiteral("Wallpapers"));
        list.addItem(QStringLiteral("Q3-roadmap.odt"));
        list.setCurrentRow(1);
        list.resize(200, 72);
        const QImage rowImg = renderWidgetOnBackground(&list, Qt::white);
        const QRect itemRect = list.visualItemRect(list.item(1));
        // Soft tinted row stays light in Light mode (luminance high, not solid dark blue #2f6fdf).
        const QColor fillPixel = rowImg.pixelColor(itemRect.left() + 6, itemRect.top() + 6);
        QVERIFY2(fillPixel.red() > 200 && fillPixel.blue() > 230, qPrintable(fillPixel.name()));
    }

    // 4 -> 6 px Capsule ScrollBar
    {
        QScrollBar scroll(Qt::Vertical);
        scroll.setPalette(darkPal);
        scroll.setRange(0, 100);
        scroll.setPageStep(40);
        scroll.resize(16, 120);

        auto countThumbWidth = [&](bool hovered) {
            QImage img(16, 120, QImage::Format_ARGB32_Premultiplied);
            img.fill(Qt::transparent);
            QPainter p(&img);
            QStyleOptionSlider opt;
            opt.initFrom(&scroll);
            opt.rect = QRect(0, 0, 16, 120);
            opt.orientation = Qt::Vertical;
            opt.minimum = 0;
            opt.maximum = 100;
            opt.pageStep = 40;
            opt.sliderPosition = 20;
            opt.subControls = QStyle::SC_ScrollBarSlider;
            if (hovered) {
                opt.activeSubControls = QStyle::SC_ScrollBarSlider;
                opt.state |= QStyle::State_MouseOver;
            }
            QApplication::style()->drawComplexControl(QStyle::CC_ScrollBar, &opt, &p, nullptr);
            int maxWidth = 0;
            for (int y = 0; y < 120; ++y) {
                int rowCount = 0;
                for (int x = 0; x < 16; ++x) {
                    if (img.pixelColor(x, y).alpha() > 20) {
                        ++rowCount;
                    }
                }
                maxWidth = std::max(maxWidth, rowCount);
            }
            return maxWidth;
        };

        const int restW = countThumbWidth(false);
        const int hoverW = countThumbWidth(true);
        QVERIFY2(restW >= 3 && restW <= 5, qPrintable(QString::number(restW)));
        QVERIFY2(hoverW >= 5 && hoverW <= 7 && hoverW > restW, qPrintable(QStringLiteral("rest=%1 hover=%2").arg(restW).arg(hoverW)));
    }

    // HighContrast opaque focus + solid selection + QToolButton + base style fallback (QDial + Fusion fallback)
    {
        QToolButton tool;
        tool.setPalette(darkPal);
        tool.setText(QStringLiteral("Tool"));
        tool.setAutoRaise(true);
        tool.setCheckable(true);
        tool.setChecked(true);
        tool.resize(64, 32);
        const QImage toolImg = renderWidgetOnBackground(&tool, QColor(23, 28, 51));
        QVERIFY(colorsNear(toolImg.pixelColor(2, 2), QColor(23, 28, 51)));
        QVERIFY(isAccentBlueDominant(toolImg.pixelColor(10, 5)));

        QListWidget hcList;
        hcList.setPalette(hcPal);
        hcList.addItem(QStringLiteral("High Contrast Item"));
        hcList.setCurrentRow(0);
        hcList.resize(200, 44);
        const QImage hcRowImg = renderWidgetOnBackground(&hcList, Qt::black);
        const QRect hcRect = hcList.visualItemRect(hcList.item(0));
        QVERIFY(isAccentBlueDominant(hcRowImg.pixelColor(hcRect.left() + 6, hcRect.top() + 6)));

        QDial dial;
        dial.setPalette(hcPal);
        dial.setValue(40);
        dial.resize(64, 64);
        const QImage dialImg = renderWidgetOnBackground(&dial, Qt::black);
        bool sawNonBlack = false;
        for (int y = 0; y < 64 && !sawNonBlack; ++y) {
            for (int x = 0; x < 64; ++x) {
                if (dialImg.pixelColor(x, y) != QColor(Qt::black)) {
                    sawNonBlack = true;
                    break;
                }
            }
        }
        QVERIFY(sawNonBlack);

        // Fusion fallback style still renders 10 px Plasma Fusion buttons and 20 px indicators.
        PlasmaFusion::Style fusionFallback(QStringLiteral("Fusion"));
        QCOMPARE(fusionFallback.baseStyleName(), QStringLiteral("Fusion"));
        QCOMPARE(fusionFallback.pixelMetric(QStyle::PM_IndicatorWidth), 20);
        QCOMPARE(fusionFallback.pixelMetric(QStyle::PM_FocusFrameHMargin), 4);
        QImage fallbackBtn(120, 36, QImage::Format_ARGB32_Premultiplied);
        fallbackBtn.fill(QColor(23, 28, 51));
        {
            QPainter p(&fallbackBtn);
            QStyleOptionButton opt;
            opt.palette = darkPal;
            opt.rect = QRect(0, 0, 120, 36);
            opt.state = QStyle::State_Enabled;
            opt.features = QStyleOptionButton::DefaultButton;
            fusionFallback.drawControl(QStyle::CE_PushButton, &opt, &p, nullptr);
        }
        QVERIFY(colorsNear(fallbackBtn.pixelColor(2, 2), QColor(23, 28, 51)));
        QVERIFY(isAccentBlueDominant(fallbackBtn.pixelColor(12, 12)));
    }
}

void ControlsRenderTest::testMutedTextSecondaryHierarchy()
{
    const struct SchemeCase {
        const char *file;
        QColor expectedText;
        QColor expectedMuted;
        bool dark;
    } cases[] = {
        {"PlasmaFusionDark.colors", QColor(232, 235, 244), QColor(163, 171, 194), true},
        {"PlasmaFusionLight.colors", QColor(20, 24, 39), QColor(77, 84, 106), false},
        {"PlasmaFusionHighContrast.colors", QColor(255, 255, 255), QColor(214, 218, 230), true},
    };

    auto peakTextLuminance = [](const QImage &img, const QRect &rect, bool dark) {
        int extreme = dark ? 0 : 255;
        const QRect clipped = rect.intersected(img.rect());
        for (int y = clipped.top(); y <= clipped.bottom(); ++y) {
            for (int x = clipped.left(); x <= clipped.right(); ++x) {
                const int lum = qGray(img.pixelColor(x, y).rgb());
                extreme = dark ? std::max(extreme, lum) : std::min(extreme, lum);
            }
        }
        return extreme;
    };

    for (const auto &c : cases) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(c.file));
        QStyleOption opt;
        opt.palette = pal;
        const PlasmaFusion::ControlTokens tokens = PlasmaFusion::resolveControlTokens(&opt, nullptr);
        QCOMPARE(tokens.text, c.expectedText);
        QCOMPARE(tokens.mutedText, c.expectedMuted);
        QVERIFY2(tokens.mutedText != tokens.text, c.file);
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(tokens.mutedText, tokens.windowBg) >= 4.5, c.file);

        // Unselected tab label must render visibly muted relative to selected tab label.
        QTabBar tabs;
        tabs.setPalette(pal);
        tabs.addTab(QStringLiteral("MMMM"));
        tabs.addTab(QStringLiteral("MMMM"));
        tabs.setCurrentIndex(0);
        tabs.resize(220, 36);
        const QImage tabImg = renderWidgetOnBackground(&tabs, tokens.windowBg);
        const QRect selRect = tabs.tabRect(0).adjusted(2, 2, -2, -6);
        const QRect unselRect = tabs.tabRect(1).adjusted(2, 2, -2, -6);
        const int selPeak = peakTextLuminance(tabImg, selRect, c.dark);
        const int unselPeak = peakTextLuminance(tabImg, unselRect, c.dark);
        if (c.dark) {
            QVERIFY2(unselPeak < selPeak - 15, qPrintable(QStringLiteral("%1: sel=%2 unsel=%3").arg(c.file).arg(selPeak).arg(unselPeak)));
        } else {
            QVERIFY2(unselPeak > selPeak + 15, qPrintable(QStringLiteral("%1: sel=%2 unsel=%3").arg(c.file).arg(selPeak).arg(unselPeak)));
        }

        // Progress bar text must render in mutedText rather than full foreground brightness.
        QProgressBar bar;
        bar.setPalette(pal);
        bar.setRange(0, 100);
        bar.setValue(50);
        bar.setTextVisible(true);
        bar.resize(200, 24);
        const QImage barImg = renderWidgetOnBackground(&bar, tokens.windowBg);
        const QRect labelArea(140, 0, 60, 24);
        const int barPeak = peakTextLuminance(barImg, labelArea, c.dark);
        const int expectedMutedGray = qGray(c.expectedMuted.rgb());
        const int expectedFullGray = qGray(c.expectedText.rgb());
        QVERIFY2(std::abs(barPeak - expectedMutedGray) < std::abs(barPeak - expectedFullGray),
                 qPrintable(QStringLiteral("%1: barPeak=%2 muted=%3 full=%4").arg(c.file).arg(barPeak).arg(expectedMutedGray).arg(expectedFullGray)));
    }

    // Custom app palette whose Inactive WindowText and PlaceholderText both equal Active WindowText
    // must still fall back to a contrast-safe muted secondary color distinct from full text.
    QPalette customPal;
    customPal.setColor(QPalette::All, QPalette::Window, QColor(36, 24, 52));
    customPal.setColor(QPalette::All, QPalette::Base, QColor(42, 28, 60));
    customPal.setColor(QPalette::All, QPalette::Button, QColor(54, 38, 76));
    customPal.setColor(QPalette::All, QPalette::WindowText, QColor(244, 238, 252));
    customPal.setColor(QPalette::All, QPalette::Text, QColor(244, 238, 252));
    customPal.setColor(QPalette::All, QPalette::PlaceholderText, QColor(244, 238, 252));
    customPal.setColor(QPalette::All, QPalette::Highlight, QColor(142, 92, 224));
    QStyleOption customOpt;
    customOpt.palette = customPal;
    const PlasmaFusion::ControlTokens customTokens = PlasmaFusion::resolveControlTokens(&customOpt, nullptr);
    QVERIFY(customTokens.mutedText != customTokens.text);
    QCOMPARE(customTokens.mutedText.alpha(), 255);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(customTokens.mutedText, customTokens.windowBg) >= 4.5);
}

void ControlsRenderTest::testTitleBarHeaderColorsAndMdiSubWindow()
{
    const KSharedConfig::Ptr globalsRc = KSharedConfig::openConfig(QStringLiteral("kdeglobals"));

    auto installSchemeIntoGlobals = [&](const QString &filename) {
        const QString path = QStringLiteral(PF_COLOR_SCHEMES_DIR) + QLatin1Char('/') + filename;
        const KSharedConfig::Ptr srcCfg = KSharedConfig::openConfig(path, KConfig::SimpleConfig);
        const QStringList groups = {
            QStringLiteral("ColorEffects:Disabled"),
            QStringLiteral("ColorEffects:Inactive"),
            QStringLiteral("Colors:Button"),
            QStringLiteral("Colors:Header"),
            QStringLiteral("Colors:Selection"),
            QStringLiteral("Colors:View"),
            QStringLiteral("Colors:Window"),
            QStringLiteral("General"),
            QStringLiteral("WM"),
        };
        for (const QString &groupName : groups) {
            globalsRc->deleteGroup(groupName, KConfig::Notify);
            const KConfigGroup src(srcCfg, groupName);
            KConfigGroup dst(globalsRc, groupName);
            const QMap<QString, QString> entries = src.entryMap();
            for (auto it = entries.cbegin(); it != entries.cend(); ++it) {
                dst.writeEntry(it.key(), it.value(), KConfig::Notify);
            }
        }
        const KConfigGroup srcHdrInactive = KConfigGroup(srcCfg, QStringLiteral("Colors:Header")).group(QStringLiteral("Inactive"));
        KConfigGroup dstHdrInactive = KConfigGroup(globalsRc, QStringLiteral("Colors:Header")).group(QStringLiteral("Inactive"));
        const QMap<QString, QString> inactiveEntries = srcHdrInactive.entryMap();
        for (auto it = inactiveEntries.cbegin(); it != inactiveEntries.cend(); ++it) {
            dstHdrInactive.writeEntry(it.key(), it.value(), KConfig::Notify);
        }
        globalsRc->sync();
    };

    auto clearGlobals = [&]() {
        const QStringList groups = {
            QStringLiteral("ColorEffects:Disabled"),
            QStringLiteral("ColorEffects:Inactive"),
            QStringLiteral("Colors:Button"),
            QStringLiteral("Colors:Header"),
            QStringLiteral("Colors:Selection"),
            QStringLiteral("Colors:View"),
            QStringLiteral("Colors:Window"),
            QStringLiteral("General"),
            QStringLiteral("WM"),
        };
        for (const QString &groupName : groups) {
            globalsRc->deleteGroup(groupName, KConfig::Notify);
        }
        globalsRc->sync();
    };

    // Exercise both default base (Breeze when available) and Fusion fallback to prove CC_TitleBar
    // never falls back to Breeze Window color or Fusion's blue gradient.
    PlasmaFusion::Style fusionFallback(QStringLiteral("Fusion"));

    const struct HeaderCase {
        const char *file;
        QColor activeHeader;
        QColor inactiveHeader;
    } cases[] = {
        {"PlasmaFusionDark.colors", QColor(34, 40, 64), QColor(31, 37, 54)},
        {"PlasmaFusionLight.colors", QColor(236, 239, 246), QColor(241, 243, 248)},
        {"PlasmaFusionHighContrast.colors", QColor(12, 14, 22), QColor(0, 0, 0)},
    };

    auto renderChromeHeader = [](QStyle *style, const QPalette &pal, bool active, const QRect &optRect) {
        QImage img(32, 32, QImage::Format_ARGB32_Premultiplied);
        img.fill(Qt::magenta);
        QPainter p(&img);
        QStyleOptionTitleBar opt;
        opt.palette = pal;
        opt.rect = optRect;
        opt.titleBarState = active ? int(QStyle::State_Active) : 0;
        style->drawComplexControl(QStyle::CC_TitleBar, &opt, &p, nullptr);
        return img;
    };

    for (const auto &c : cases) {
        installSchemeIntoGlobals(QString::fromLatin1(c.file));
        fusionFallback.config()->reload();
        const QPalette pal = KColorScheme::createApplicationPalette(globalsRc);
        // Wait for the loaded plugin's KConfigWatcher to receive the kdeglobals notification.
        QTRY_COMPARE_WITH_TIMEOUT(renderChromeHeader(QApplication::style(), pal, true, QRect(0, 0, 32, 32)).pixelColor(16, 16), c.activeHeader, 3000);

        for (QStyle *st : {QApplication::style(), static_cast<QStyle *>(&fusionFallback)}) {
            // Both Chromium's expanded border rect (-5,-5,42,42) and exact (0,0,32,32) must match [Colors:Header].
            for (const QRect &r : {QRect(0, 0, 32, 32), QRect(-5, -5, 42, 42)}) {
                const QImage activeImg = renderChromeHeader(st, pal, true, r);
                QCOMPARE(activeImg.pixelColor(16, 16), c.activeHeader);
                QCOMPARE(activeImg.pixelColor(2, 2), c.activeHeader);
                QCOMPARE(activeImg.pixelColor(29, 29), c.activeHeader);

                const QImage inactiveImg = renderChromeHeader(st, pal, false, r);
                QCOMPARE(inactiveImg.pixelColor(16, 16), c.inactiveHeader);
                QCOMPARE(inactiveImg.pixelColor(2, 2), c.inactiveHeader);
                QCOMPARE(inactiveImg.pixelColor(29, 29), c.inactiveHeader);
            }
        }
    }

    // Custom app palette that does not match kdeglobals must fall back cleanly to the custom palette
    // (never leaking kdeglobals' HighContrast black/dark header into a custom light/colored palette).
    QPalette customPal;
    customPal.setColor(QPalette::All, QPalette::Window, QColor(44, 24, 62));
    customPal.setColor(QPalette::All, QPalette::Button, QColor(68, 40, 92));
    customPal.setColor(QPalette::All, QPalette::WindowText, QColor(242, 234, 252));
    customPal.setColor(QPalette::All, QPalette::Highlight, QColor(156, 98, 230));
    const QImage customActive = renderChromeHeader(&fusionFallback, customPal, true, QRect(0, 0, 32, 32));
    const QImage customInactive = renderChromeHeader(&fusionFallback, customPal, false, QRect(0, 0, 32, 32));
    const QColor actPx = customActive.pixelColor(16, 16);
    const QColor inactPx = customInactive.pixelColor(16, 16);
    QCOMPARE(actPx.alpha(), 255);
    QCOMPARE(inactPx.alpha(), 255);
    QVERIFY(actPx != QColor(12, 14, 22));
    QVERIFY(inactPx != QColor(0, 0, 0));
    QVERIFY(actPx != inactPx);
    // Custom plum stays within Window..Button channel bounds.
    QVERIFY(actPx.red() >= 44 && actPx.red() <= 68 && actPx.blue() >= 62 && actPx.blue() <= 92);

    // Real QMdiSubWindow must render cleanly with active header background, title text, and buttons.
    installSchemeIntoGlobals(QStringLiteral("PlasmaFusionDark.colors"));
    fusionFallback.config()->reload();
    const QPalette darkPal = KColorScheme::createApplicationPalette(globalsRc);
    QMdiArea mdi;
    mdi.setStyle(&fusionFallback);
    mdi.setPalette(darkPal);
    mdi.resize(320, 200);
    QMdiSubWindow *sub = mdi.addSubWindow(new QWidget());
    sub->setStyle(&fusionFallback);
    sub->setPalette(darkPal);
    sub->setWindowTitle(QStringLiteral("Document"));
    sub->resize(260, 140);
    mdi.show();
    sub->show();
    mdi.setActiveSubWindow(sub);
    QApplication::processEvents();
    const QImage subImg = renderWidgetOnBackground(sub, QColor(27, 32, 49));
    QVERIFY(!subImg.isNull());
    // Sample inside MDI titlebar strip (away from text/buttons) -> Dark active Header #222840.
    bool sawHeaderColor = false;
    bool sawTitleGlyph = false;
    for (int y = 4; y < 22 && y < subImg.height(); ++y) {
        for (int x = 10; x < subImg.width() - 10; ++x) {
            const QColor px = subImg.pixelColor(x, y);
            if (colorsNear(px, QColor(34, 40, 64), 2)) {
                sawHeaderColor = true;
            }
            if (qGray(px.rgb()) > 150) {
                sawTitleGlyph = true;
            }
        }
    }
    QVERIFY2(sawHeaderColor, "QMdiSubWindow titlebar must paint Plasma Fusion active Header background");
    QVERIFY2(sawTitleGlyph, "QMdiSubWindow titlebar must render visible title text/buttons");
    mdi.hide();

    clearGlobals();
}

void ControlsRenderTest::testScrollBarArrowlessFullSpanAndHitTest()
{
    // Enable scrollbar arrow buttons in breezerc to prove PlasmaFusion overrides Breeze/Fusion
    // arrow geometry and never leaves clickable dead zones at scrollbar ends.
    const KSharedConfig::Ptr breezeRc = KSharedConfig::openConfig(QStringLiteral("breezerc"), KConfig::NoGlobals);
    KConfigGroup breezeStyle(breezeRc, QStringLiteral("Style"));
    breezeStyle.writeEntry("ScrollBarAddLineButtons", 1);
    breezeStyle.writeEntry("ScrollBarSubLineButtons", 1);
    breezeRc->sync();

    PlasmaFusion::Style defaultStyle;
    PlasmaFusion::Style fusionStyle(QStringLiteral("Fusion"));

    for (QStyle *st : {static_cast<QStyle *>(&defaultStyle), static_cast<QStyle *>(&fusionStyle)}) {
        QCOMPARE(st->pixelMetric(QStyle::PM_ScrollBarExtent, nullptr, nullptr), 12);

        // Vertical scrollbar
        {
            QScrollBar sb(Qt::Vertical);
            sb.setRange(0, 100);
            sb.setPageStep(25);
            sb.resize(12, 120);

            auto makeOpt = [&](int pos) {
                QStyleOptionSlider opt;
                opt.initFrom(&sb);
                opt.rect = QRect(0, 0, 12, 120);
                opt.orientation = Qt::Vertical;
                opt.minimum = 0;
                opt.maximum = 100;
                opt.pageStep = 25;
                opt.sliderPosition = pos;
                opt.sliderValue = pos;
                opt.subControls = QStyle::SC_All;
                return opt;
            };

            const QStyleOptionSlider topOpt = makeOpt(0);
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &topOpt, QStyle::SC_ScrollBarAddLine, &sb).isEmpty());
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &topOpt, QStyle::SC_ScrollBarSubLine, &sb).isEmpty());
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &topOpt, QStyle::SC_ScrollBarGroove, &sb), topOpt.rect);
            const QRect topSlider = st->subControlRect(QStyle::CC_ScrollBar, &topOpt, QStyle::SC_ScrollBarSlider, &sb);
            QCOMPARE(topSlider.top(), 0);
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &topOpt, QStyle::SC_ScrollBarSubPage, &sb).isEmpty());
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &topOpt, QPoint(6, 1), &sb), QStyle::SC_ScrollBarSlider);

            const QStyleOptionSlider botOpt = makeOpt(100);
            const QRect botSlider = st->subControlRect(QStyle::CC_ScrollBar, &botOpt, QStyle::SC_ScrollBarSlider, &sb);
            QCOMPARE(botSlider.bottom(), 119);
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &botOpt, QStyle::SC_ScrollBarAddPage, &sb).isEmpty());
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &botOpt, QPoint(6, 118), &sb), QStyle::SC_ScrollBarSlider);

            const QStyleOptionSlider midOpt = makeOpt(50);
            const QRect subPage = st->subControlRect(QStyle::CC_ScrollBar, &midOpt, QStyle::SC_ScrollBarSubPage, &sb);
            const QRect midSlider = st->subControlRect(QStyle::CC_ScrollBar, &midOpt, QStyle::SC_ScrollBarSlider, &sb);
            const QRect addPage = st->subControlRect(QStyle::CC_ScrollBar, &midOpt, QStyle::SC_ScrollBarAddPage, &sb);
            QCOMPARE(subPage.top(), 0);
            QCOMPARE(subPage.height() + midSlider.height() + addPage.height(), 120);
            QCOMPARE(addPage.bottom(), 119);
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &midOpt, QPoint(6, 1), &sb), QStyle::SC_ScrollBarSubPage);
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &midOpt, QPoint(6, 118), &sb), QStyle::SC_ScrollBarAddPage);

            // QScrollBar::initStyleOption() leaves subControls == SC_None during mouse hit-testing.
            QStyleOptionSlider initOpt = midOpt;
            initOpt.subControls = QStyle::SC_None;
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &initOpt, midSlider.center(), &sb), QStyle::SC_ScrollBarSlider);
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &initOpt, QPoint(6, 1), &sb), QStyle::SC_ScrollBarSubPage);
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &initOpt, QPoint(6, 118), &sb), QStyle::SC_ScrollBarAddPage);
        }

        // Real QScrollBar mouse interaction: page-step clicks and thumb drag must work with default initStyleOption().
        {
            QScrollBar liveSb(Qt::Vertical);
            liveSb.setStyle(st);
            liveSb.setRange(0, 100);
            liveSb.setPageStep(25);
            liveSb.setValue(0);
            liveSb.resize(12, 120);
            liveSb.show();
            QApplication::processEvents();

            // Click near bottom of track (add-page region, outside thumb) -> value advances by pageStep.
            QTest::mouseClick(&liveSb, Qt::LeftButton, Qt::NoModifier, QPoint(6, 110));
            QApplication::processEvents();
            QVERIFY2(liveSb.value() > 0, qPrintable(QStringLiteral("Expected add-page click to advance value, got %1").arg(liveSb.value())));

            // Click near top of track (sub-page region) -> value decreases back toward 0.
            liveSb.setValue(80);
            QApplication::processEvents();
            QTest::mouseClick(&liveSb, Qt::LeftButton, Qt::NoModifier, QPoint(6, 4));
            QApplication::processEvents();
            QVERIFY2(liveSb.value() < 80, qPrintable(QStringLiteral("Expected sub-page click to decrease value, got %1").arg(liveSb.value())));

            // Press on thumb at top (value=0) and drag downward -> value increases continuously.
            liveSb.setValue(0);
            QApplication::processEvents();
            QTest::mousePress(&liveSb, Qt::LeftButton, Qt::NoModifier, QPoint(6, 10));
            QTest::mouseMove(&liveSb, QPoint(6, 70));
            QTest::mouseRelease(&liveSb, Qt::LeftButton, Qt::NoModifier, QPoint(6, 70));
            QApplication::processEvents();
            QVERIFY2(liveSb.value() >= 40, qPrintable(QStringLiteral("Expected thumb drag to move value >= 40, got %1").arg(liveSb.value())));
            liveSb.hide();
        }

        // Horizontal scrollbar (LTR and RTL)
        {
            QScrollBar hsb(Qt::Horizontal);
            hsb.setRange(0, 100);
            hsb.setPageStep(25);
            hsb.resize(120, 12);

            QStyleOptionSlider opt;
            opt.initFrom(&hsb);
            opt.rect = QRect(0, 0, 120, 12);
            opt.orientation = Qt::Horizontal;
            opt.minimum = 0;
            opt.maximum = 100;
            opt.pageStep = 25;
            opt.sliderPosition = 0;
            opt.sliderValue = 0;
            opt.subControls = QStyle::SC_All;

            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarAddLine, &hsb).isEmpty());
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSubLine, &hsb).isEmpty());
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarGroove, &hsb), opt.rect);
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &hsb).left(), 0);

            opt.direction = Qt::RightToLeft;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &hsb).right(), 119);
            opt.sliderPosition = 100;
            opt.sliderValue = 100;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &hsb).left(), 0);
        }

        // Long horizontal scrollbar track (4,122 px, range 0..524287, pageStep 1 -> 4,096 px travel)
        // must not wrap 32-bit slider arithmetic at maximum value, and must preserve upsideDown and RTL.
        {
            QScrollBar longSb(Qt::Horizontal);
            longSb.setRange(0, 524287);
            longSb.setPageStep(1);
            longSb.resize(4122, 12);

            QStyleOptionSlider opt;
            opt.initFrom(&longSb);
            opt.rect = QRect(0, 0, 4122, 12);
            opt.orientation = Qt::Horizontal;
            opt.direction = Qt::LeftToRight;
            opt.minimum = 0;
            opt.maximum = 524287;
            opt.pageStep = 1;
            opt.subControls = QStyle::SC_All;

            opt.sliderPosition = 0;
            opt.sliderValue = 0;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb).left(), 0);

            opt.sliderPosition = 524287;
            opt.sliderValue = 524287;
            const QRect maxSlider = st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb);
            QCOMPARE(maxSlider.right(), 4121);
            QVERIFY(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarAddPage, &longSb).isEmpty());
            QCOMPARE(st->hitTestComplexControl(QStyle::CC_ScrollBar, &opt, QPoint(4120, 6), &longSb), QStyle::SC_ScrollBarSlider);

            opt.sliderPosition = 262144;
            opt.sliderValue = 262144;
            const QRect midSlider = st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb);
            QVERIFY2(midSlider.left() > 1900 && midSlider.left() < 2200, qPrintable(QStringLiteral("Unexpected midSlider.left() = %1").arg(midSlider.left())));

            opt.upsideDown = true;
            opt.sliderPosition = 0;
            opt.sliderValue = 0;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb).right(), 4121);
            opt.sliderPosition = 524287;
            opt.sliderValue = 524287;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb).left(), 0);

            opt.upsideDown = false;
            opt.direction = Qt::RightToLeft;
            opt.sliderPosition = 0;
            opt.sliderValue = 0;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb).right(), 4121);
            opt.sliderPosition = 524287;
            opt.sliderValue = 524287;
            QCOMPARE(st->subControlRect(QStyle::CC_ScrollBar, &opt, QStyle::SC_ScrollBarSlider, &longSb).left(), 0);
        }
    }

    breezeRc->deleteGroup(QStringLiteral("Style"));
    breezeRc->sync();
}

void ControlsRenderTest::testTextEditAndPlainTextEditRoundedFrameAndFocusHalo()
{
    const struct SchemeCase {
        const char *file;
        QColor containerBg;
    } cases[] = {
        {"PlasmaFusionDark.colors", QColor(23, 28, 51)},
        {"PlasmaFusionLight.colors", QColor(246, 247, 250)},
    };

    for (const auto &c : cases) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(c.file));
        QPalette contPal = pal;
        contPal.setColor(QPalette::Window, c.containerBg);

        QWidget container;
        container.setPalette(contPal);
        container.setAutoFillBackground(true);
        container.resize(260, 220);

        auto *textEdit = new QTextEdit(&container);
        textEdit->setPalette(contPal);
        textEdit->setPlainText(QStringLiteral("Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6\nLine 7\nLine 8"));
        textEdit->selectAll();
        textEdit->setGeometry(20, 20, 200, 76);

        auto *plainEdit = new QPlainTextEdit(&container);
        plainEdit->setPalette(contPal);
        plainEdit->setPlainText(QStringLiteral("Plain 1\nPlain 2\nPlain 3\nPlain 4\nPlain 5\nPlain 6\nPlain 7\nPlain 8"));
        plainEdit->selectAll();
        plainEdit->setGeometry(20, 120, 200, 76);

        container.show();
        QApplication::processEvents();

        // 10 px rounded corners on both QTextEdit and QPlainTextEdit even with active selection
        // and vertical scrollbar: all four outer corners stay containerBg with zero viewport bleed.
        for (QWidget *ed : {static_cast<QWidget *>(textEdit), static_cast<QWidget *>(plainEdit)}) {
            const QImage edImg = renderWidgetOnBackground(ed, c.containerBg);
            const int w = edImg.width();
            const int h = edImg.height();
            QVERIFY2(colorsNear(edImg.pixelColor(1, 1), c.containerBg), c.file);
            QVERIFY2(colorsNear(edImg.pixelColor(2, 2), c.containerBg), c.file);
            QVERIFY2(colorsNear(edImg.pixelColor(w - 2, 1), c.containerBg), c.file);
            QVERIFY2(colorsNear(edImg.pixelColor(w - 3, 2), c.containerBg), c.file);
            QVERIFY2(colorsNear(edImg.pixelColor(1, h - 2), c.containerBg), c.file);
            QVERIFY2(colorsNear(edImg.pixelColor(w - 2, h - 2), c.containerBg), c.file);
            QVERIFY2(!colorsNear(edImg.pixelColor(5, 5), c.containerBg, 4), c.file);
            QVERIFY2(!colorsNear(edImg.pixelColor(16, 2), c.containerBg, 4), c.file);
        }

        // Focusing QTextEdit attaches QFocusFrame with 2 px gap + 2 px accent halo outside the widget.
        textEdit->setFocus(Qt::TabFocusReason);
        QApplication::processEvents();
        const QImage textFocused = renderWidgetOnBackground(&container, c.containerBg);
        const int teTop = textEdit->y();
        QVERIFY2(colorsNear(textFocused.pixelColor(110, teTop - 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(textFocused.pixelColor(110, teTop - 2), c.containerBg), c.file);
        QVERIFY2(isAccentBlueDominant(textFocused.pixelColor(110, teTop - 3)), qPrintable(textFocused.pixelColor(110, teTop - 3).name()));
        QVERIFY2(isAccentBlueDominant(textFocused.pixelColor(110, teTop - 4)), qPrintable(textFocused.pixelColor(110, teTop - 4).name()));

        // Focusing QPlainTextEdit transfers QFocusFrame cleanly with the same 2 px offset halo.
        plainEdit->setFocus(Qt::TabFocusReason);
        QApplication::processEvents();
        const QImage plainFocused = renderWidgetOnBackground(&container, c.containerBg);
        const int peTop = plainEdit->y();
        QVERIFY2(colorsNear(plainFocused.pixelColor(110, peTop - 1), c.containerBg), c.file);
        QVERIFY2(colorsNear(plainFocused.pixelColor(110, peTop - 2), c.containerBg), c.file);
        QVERIFY2(isAccentBlueDominant(plainFocused.pixelColor(110, peTop - 3)), qPrintable(plainFocused.pixelColor(110, peTop - 3).name()));
        QVERIFY2(isAccentBlueDominant(plainFocused.pixelColor(110, peTop - 4)), qPrintable(plainFocused.pixelColor(110, peTop - 4).name()));

        container.hide();
    }

    // NoFrame QPlainTextEdit must keep 0 px frame width and remain borderless.
    QPlainTextEdit frameless;
    frameless.setFrameShape(QFrame::NoFrame);
    QCOMPARE(frameless.frameWidth(), 0);

    // Ancestor QWidget QSS makes CE_ShapedFrame delegate to the base style; PM_DefaultFrameWidth
    // must use the same eligibility predicate instead of keeping the custom 5 px metric.
    {
        auto *proxyStyle = qobject_cast<QProxyStyle *>(QApplication::style());
        QVERIFY(proxyStyle != nullptr);
        QVERIFY(proxyStyle->baseStyle() != nullptr);

        QWidget themedParent;
        themedParent.setStyleSheet(QStringLiteral("QWidget { color: #eeeeee; }"));
        auto *childText = new QTextEdit(&themedParent);
        auto *childPlain = new QPlainTextEdit(&themedParent);
        const int baseFrameWidth = proxyStyle->baseStyle()->pixelMetric(QStyle::PM_DefaultFrameWidth, nullptr, childText);
        QVERIFY(baseFrameWidth != 5);
        QCOMPARE(proxyStyle->pixelMetric(QStyle::PM_DefaultFrameWidth, nullptr, childText), baseFrameWidth);
        QCOMPARE(proxyStyle->pixelMetric(QStyle::PM_DefaultFrameWidth, nullptr, childPlain), baseFrameWidth);

        QWidget unrelatedParent;
        unrelatedParent.setStyleSheet(QStringLiteral("QPushButton { color: #ff0000; }"));
        auto *fusionText = new QTextEdit(&unrelatedParent);
        QCOMPARE(proxyStyle->pixelMetric(QStyle::PM_DefaultFrameWidth, nullptr, fusionText), 5);
    }
}

void ControlsRenderTest::testQqc2QuickItemFocusRectHaloAndClipSafety()
{
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    QQuickItem quickStub;

    // 1. Padded QQuickItem canvas (paintMargins >= 4, painter translated by (6, 6)):
    // PE_FrameFocusRect must expand 2 px outside option->rect (halo at -3..-4) without clipping.
    {
        QImage padded(152, 48, QImage::Format_ARGB32_Premultiplied);
        padded.fill(Qt::transparent);
        {
            QPainter p(&padded);
            p.translate(6, 6);
            QStyleOptionFocusRect opt;
            opt.palette = darkPal;
            opt.styleObject = &quickStub;
            opt.rect = QRect(0, 0, 140, 36);
            opt.state = QStyle::State_Enabled | QStyle::State_HasFocus | QStyle::State_KeyboardFocusChange;
            QApplication::style()->drawPrimitive(QStyle::PE_FrameFocusRect, &opt, &p, nullptr);
        }
        // 2 px gap outside rect at y=4,5 (relative -2,-1) stays transparent; halo at y=2,3 (relative -4,-3) is accent blue.
        QCOMPARE(padded.pixelColor(76, 5).alpha(), 0);
        QCOMPARE(padded.pixelColor(76, 4).alpha(), 0);
        QVERIFY2(isAccentBlueDominant(padded.pixelColor(76, 3)), qPrintable(padded.pixelColor(76, 3).name(QColor::HexArgb)));
        QVERIFY2(isAccentBlueDominant(padded.pixelColor(76, 2)), qPrintable(padded.pixelColor(76, 2).name(QColor::HexArgb)));
    }

    // 2. Tight QQuickItem canvas (paintMargins == 0, QImage == option->rect):
    // PE_FrameFocusRect must NOT expand outside (which would clip) and must paint a crisp rounded ring inside.
    {
        QImage tight(140, 36, QImage::Format_ARGB32_Premultiplied);
        tight.fill(Qt::transparent);
        {
            QPainter p(&tight);
            QStyleOptionFocusRect opt;
            opt.palette = darkPal;
            opt.styleObject = &quickStub;
            opt.rect = QRect(0, 0, 140, 36);
            opt.state = QStyle::State_Enabled | QStyle::State_HasFocus | QStyle::State_KeyboardFocusChange;
            QApplication::style()->drawPrimitive(QStyle::PE_FrameFocusRect, &opt, &p, nullptr);
        }
        // Crisp unclipped 2 px stroke along top/bottom/left/right inner edges, with rounded corners transparent at (0,0)/(1,1).
        QCOMPARE(tight.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(tight.pixelColor(1, 1).alpha(), 0);
        QVERIFY2(isAccentBlueDominant(tight.pixelColor(70, 1)), qPrintable(tight.pixelColor(70, 1).name(QColor::HexArgb)));
        QVERIFY2(isAccentBlueDominant(tight.pixelColor(70, 34)), qPrintable(tight.pixelColor(70, 34).name(QColor::HexArgb)));
        QVERIFY2(isAccentBlueDominant(tight.pixelColor(1, 18)), qPrintable(tight.pixelColor(1, 18).name(QColor::HexArgb)));
        QVERIFY2(isAccentBlueDominant(tight.pixelColor(138, 18)), qPrintable(tight.pixelColor(138, 18).name(QColor::HexArgb)));
    }

    // 3. Live QQC2 Controls.Button with activeFocus under org.kde.desktop must render a crisp unclipped focus ring.
    {
        const QPalette savedPalette = QApplication::palette();
        QApplication::setPalette(darkPal);
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
        QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));

        QQmlEngine engine;
        QQmlComponent component(&engine);
        component.setData(R"(
            import QtQuick
            import QtQuick.Controls as Controls

            Window {
                width: 240
                height: 120
                visible: true
                color: "#171c33"

                Controls.Button {
                    id: btn
                    x: 50
                    y: 42
                    width: 140
                    height: 36
                    text: "Apply"
                    focus: true
                }
            }
        )",
                          QUrl());
        QVERIFY2(!component.isError(), qPrintable(component.errorString()));
        std::unique_ptr<QQuickWindow> window(qobject_cast<QQuickWindow *>(component.create()));
        QVERIFY(window != nullptr);
        window->requestActivate();
        QApplication::processEvents();
        QTest::qWait(30);

        const QImage frame = window->grabWindow();
        QVERIFY(!frame.isNull());
        // Verify a blue focus ring pixel appears cleanly either around (y=38..40) or along the edge (y=42..46) of the secondary button.
        bool sawFocusBlue = false;
        for (int y = 37; y <= 46; ++y) {
            if (isAccentBlueDominant(frame.pixelColor(120, y))) {
                sawFocusBlue = true;
                break;
            }
        }
        QVERIFY2(sawFocusBlue, "Focused QQC2 Controls.Button must render an unclipped accent focus ring");
        QApplication::setPalette(savedPalette);
    }
}

void ControlsRenderTest::testColorSchemeChangeRepaintsVisibleWidgets()
{
    const KSharedConfig::Ptr globalsRc = KSharedConfig::openConfig(QStringLiteral("kdeglobals"));
    const QString darkPath = QStringLiteral(PF_COLOR_SCHEMES_DIR "/PlasmaFusionDark.colors");
    const KSharedConfig::Ptr darkCfg = KSharedConfig::openConfig(darkPath, KConfig::SimpleConfig);

    const QStringList groups = {
        QStringLiteral("ColorEffects:Disabled"),
        QStringLiteral("ColorEffects:Inactive"),
        QStringLiteral("Colors:Button"),
        QStringLiteral("Colors:Header"),
        QStringLiteral("Colors:Selection"),
        QStringLiteral("Colors:View"),
        QStringLiteral("Colors:Window"),
        QStringLiteral("General"),
        QStringLiteral("WM"),
    };
    for (const QString &groupName : groups) {
        globalsRc->deleteGroup(groupName, KConfig::Notify);
        const KConfigGroup src(darkCfg, groupName);
        KConfigGroup dst(globalsRc, groupName);
        const QMap<QString, QString> entries = src.entryMap();
        for (auto it = entries.cbegin(); it != entries.cend(); ++it) {
            dst.writeEntry(it.key(), it.value(), KConfig::Notify);
        }
    }
    const KConfigGroup srcHdrInactive = KConfigGroup(darkCfg, QStringLiteral("Colors:Header")).group(QStringLiteral("Inactive"));
    KConfigGroup dstHdrInactive = KConfigGroup(globalsRc, QStringLiteral("Colors:Header")).group(QStringLiteral("Inactive"));
    const QMap<QString, QString> inactiveEntries = srcHdrInactive.entryMap();
    for (auto it = inactiveEntries.cbegin(); it != inactiveEntries.cend(); ++it) {
        dstHdrInactive.writeEntry(it.key(), it.value(), KConfig::Notify);
    }
    globalsRc->sync();

    const QPalette darkPal = KColorScheme::createApplicationPalette(globalsRc);

    QMdiArea mdi;
    mdi.setPalette(darkPal);
    mdi.resize(300, 180);
    QMdiSubWindow *sub = mdi.addSubWindow(new QWidget());
    sub->setPalette(darkPal);
    sub->setWindowTitle(QStringLiteral("Header Live Update"));
    sub->resize(240, 120);
    mdi.show();
    sub->show();
    mdi.setActiveSubWindow(sub);

    QWidget hiddenWidget;
    hiddenWidget.setPalette(darkPal);
    hiddenWidget.resize(120, 40);

    // Wait for initial kdeglobals notification and settle initial show paints before counting.
    QTest::qWait(80);
    QApplication::processEvents();

    struct PaintCounter : public QObject {
        int count = 0;
        bool eventFilter(QObject *, QEvent *ev) override
        {
            if (ev->type() == QEvent::Paint) {
                ++count;
            }
            return false;
        }
    };

    PaintCounter visibleCounter;
    PaintCounter hiddenCounter;
    sub->installEventFilter(&visibleCounter);
    hiddenWidget.installEventFilter(&hiddenCounter);

    // Change only [Colors:Header] BackgroundNormal without firing ApplicationPaletteChange:
    // Style must repaint already-visible widgets using cached scheme tokens while leaving hidden widgets alone.
    const QColor updatedHeader(74, 46, 108);
    KConfigGroup headerGroup(globalsRc, QStringLiteral("Colors:Header"));
    headerGroup.writeEntry("BackgroundNormal", QStringLiteral("74,46,108"), KConfig::Notify);
    QVERIFY(globalsRc->sync());

    QTRY_VERIFY_WITH_TIMEOUT(visibleCounter.count >= 1, 3000);
    QCOMPARE(hiddenCounter.count, 0);

    const QImage updatedImg = renderWidgetOnBackground(sub, QColor(27, 32, 49));
    bool sawUpdatedHeader = false;
    for (int y = 4; y < 22 && y < updatedImg.height() && !sawUpdatedHeader; ++y) {
        for (int x = 10; x < updatedImg.width() - 10; ++x) {
            if (colorsNear(updatedImg.pixelColor(x, y), updatedHeader, 2)) {
                sawUpdatedHeader = true;
                break;
            }
        }
    }
    QVERIFY2(sawUpdatedHeader, "Visible QMdiSubWindow must repaint with updated [Colors:Header] BackgroundNormal");

    sub->removeEventFilter(&visibleCounter);
    hiddenWidget.removeEventFilter(&hiddenCounter);
    mdi.hide();

    for (const QString &groupName : groups) {
        globalsRc->deleteGroup(groupName, KConfig::Notify);
    }
    globalsRc->sync();
}

void ControlsRenderTest::testReviewRegressionCases()
{
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    const QPalette lightPal = loadSchemePalette(QStringLiteral("PlasmaFusionLight.colors"));

    // 1. Multi-part widgets (QTabBar and checkable QListWidget) must not collide in TransitionRegistry
    {
        PlasmaFusion::Style style;
        QTabBar tabs;
        tabs.setStyle(&style);
        tabs.setPalette(darkPal);
        tabs.addTab(QStringLiteral("General"));
        tabs.addTab(QStringLiteral("Display"));
        tabs.addTab(QStringLiteral("Shortcuts"));
        tabs.resize(260, 34);

        QImage tabCanvas(260, 34, QImage::Format_ARGB32_Premultiplied);
        QPainter p(&tabCanvas);
        for (int i = 0; i < tabs.count(); ++i) {
            QStyleOptionTab opt;
            opt.initFrom(&tabs);
            opt.rect = tabs.tabRect(i);
            opt.text = tabs.tabText(i);
            if (i == 0) {
                opt.state |= QStyle::State_MouseOver;
            } else {
                opt.state &= ~QStyle::State_MouseOver;
            }
            if (i == 1) {
                opt.state |= QStyle::State_Selected;
            }
            style.drawControl(QStyle::CE_TabBarTab, &opt, &p, &tabs);
        }
        QVERIFY(!style.transitions()->hasActiveAnimation(&tabs));

        QListWidget list;
        list.setStyle(&style);
        list.viewport()->setStyle(&style);
        list.setPalette(darkPal);
        auto *item0 = new QListWidgetItem(QStringLiteral("Checked"), &list);
        item0->setFlags(item0->flags() | Qt::ItemIsUserCheckable);
        item0->setCheckState(Qt::Checked);
        auto *item1 = new QListWidgetItem(QStringLiteral("Unchecked"), &list);
        item1->setFlags(item1->flags() | Qt::ItemIsUserCheckable);
        item1->setCheckState(Qt::Unchecked);
        list.resize(200, 72);
        renderWidgetOnBackground(&list, QColor(31, 37, 64));
        QVERIFY(!style.transitions()->hasActiveAnimation(&list));
        QVERIFY(!style.transitions()->hasActiveAnimation(list.viewport()));
    }

    // 2. Active PlasmaFusionHighContrast in kdeglobals must use [Colors:Button] HoverColor (#8ab8ff), not Selection's #0b1f4d
    {
        const QString hcPath = QStringLiteral(PF_COLOR_SCHEMES_DIR "/PlasmaFusionHighContrast.colors");
        const KSharedConfig::Ptr hcCfg = KSharedConfig::openConfig(hcPath, KConfig::SimpleConfig);
        const KSharedConfig::Ptr globalsRc = KSharedConfig::openConfig(QStringLiteral("kdeglobals"));
        const QStringList copiedGroups = {QStringLiteral("Colors:Button"), QStringLiteral("Colors:Selection"), QStringLiteral("Colors:Window")};
        for (const QString &groupName : copiedGroups) {
            const KConfigGroup src(hcCfg, groupName);
            KConfigGroup dst(globalsRc, groupName);
            const QMap<QString, QString> entries = src.entryMap();
            for (auto it = entries.cbegin(); it != entries.cend(); ++it) {
                dst.writeEntry(it.key(), it.value());
            }
        }
        globalsRc->sync();

        const QPalette activeHcPal = KColorScheme::createApplicationPalette(globalsRc);
        QStyleOption opt;
        opt.palette = activeHcPal;
        const PlasmaFusion::ControlTokens tokens = PlasmaFusion::resolveControlTokens(&opt, nullptr);

        for (const QString &groupName : copiedGroups) {
            globalsRc->deleteGroup(groupName);
        }
        globalsRc->sync();

        QCOMPARE(tokens.windowBg, QColor(0, 0, 0));
        QVERIFY(tokens.highContrast);
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(tokens.hoverAccent, tokens.windowBg) >= 4.5, qPrintable(tokens.hoverAccent.name()));
        QCOMPARE(tokens.hoverAccent, QColor(138, 184, 255));
    }

    // 3. Open non-editable QComboBox (State_On) must keep elevated light/button surface with high-contrast text, never primary Sapphire fill
    {
        QImage comboCanvas(160, 36, QImage::Format_ARGB32_Premultiplied);
        comboCanvas.fill(QColor(246, 247, 250));
        QPainter p(&comboCanvas);
        QStyleOptionComboBox cbOpt;
        cbOpt.palette = lightPal;
        cbOpt.rect = QRect(0, 0, 160, 36);
        cbOpt.state = QStyle::State_Enabled | QStyle::State_On | QStyle::State_Sunken;
        cbOpt.editable = false;
        cbOpt.frame = true;
        cbOpt.currentText = QStringLiteral("Balanced");
        QApplication::style()->drawComplexControl(QStyle::CC_ComboBox, &cbOpt, &p, nullptr);
        QApplication::style()->drawControl(QStyle::CE_ComboBoxLabel, &cbOpt, &p, nullptr);

        const QColor interior = comboCanvas.pixelColor(130, 18);
        QVERIFY2(interior.red() > 200 && interior.green() > 200 && interior.blue() > 200,
                 qPrintable(QStringLiteral("Open Light QComboBox must stay light, got ") + interior.name()));
    }

    // 4. CC_SpinBox with side-by-side buttons must draw vertical divider between buttons, not horizontal line across chevrons
    {
        class SideBySideSpinStyle : public PlasmaFusion::Style
        {
        public:
            QRect subControlRect(ComplexControl cc, const QStyleOptionComplex *opt, SubControl sc, const QWidget *w) const override
            {
                if (cc == CC_SpinBox) {
                    if (sc == SC_SpinBoxEditField) {
                        return QRect(2, 2, 72, 32);
                    }
                    if (sc == SC_SpinBoxDown) {
                        return QRect(74, 2, 22, 32);
                    }
                    if (sc == SC_SpinBoxUp) {
                        return QRect(96, 2, 22, 32);
                    }
                }
                return PlasmaFusion::Style::subControlRect(cc, opt, sc, w);
            }
        };

        SideBySideSpinStyle sideStyle;
        QImage spinCanvas(120, 36, QImage::Format_ARGB32_Premultiplied);
        spinCanvas.fill(QColor(246, 247, 250));
        QPainter p(&spinCanvas);
        QStyleOptionSpinBox sbOpt;
        sbOpt.palette = lightPal;
        sbOpt.rect = QRect(0, 0, 120, 36);
        sbOpt.state = QStyle::State_Enabled;
        sbOpt.frame = true;
        sbOpt.subControls = QStyle::SC_SpinBoxFrame | QStyle::SC_SpinBoxEditField | QStyle::SC_SpinBoxUp | QStyle::SC_SpinBoxDown;
        sbOpt.stepEnabled = QAbstractSpinBox::StepUpEnabled | QAbstractSpinBox::StepDownEnabled;
        sideStyle.drawComplexControl(QStyle::CC_SpinBox, &sbOpt, &p, nullptr);

        // At x=96 (boundary between Down [74..96) and Up [96..118)), vertical separator line must exist near top (y=6)
        QVERIFY2(!colorsNear(spinCanvas.pixelColor(96, 6), QColor(255, 255, 255), 10), qPrintable(spinCanvas.pixelColor(96, 6).name()));
        // Along right edge (x=115, y=18), no horizontal separator may cut across the side-by-side button area
        QVERIFY2(colorsNear(spinCanvas.pixelColor(115, 18), QColor(255, 255, 255), 6), qPrintable(spinCanvas.pixelColor(115, 18).name()));
    }

    // 5. Embedded QLineEdit inside QSpinBox under Fusion fallback must not paint square corners over 10 px rounded frame
    {
        PlasmaFusion::Style fusionStyle(QStringLiteral("Fusion"));
        QSpinBox spin;
        spin.setStyle(&fusionStyle);
        if (QLineEdit *innerEdit = spin.findChild<QLineEdit *>()) {
            innerEdit->setStyle(&fusionStyle);
        }
        spin.setPalette(darkPal);
        spin.setValue(12);
        spin.resize(120, 36);
        const QImage spinImg = renderWidgetOnBackground(&spin, QColor(23, 28, 51));
        QVERIFY2(colorsNear(spinImg.pixelColor(1, 1), QColor(23, 28, 51)), qPrintable(spinImg.pixelColor(1, 1).name()));
        QVERIFY2(colorsNear(spinImg.pixelColor(2, 2), QColor(23, 28, 51)), qPrintable(spinImg.pixelColor(2, 2).name()));
    }
}

void ControlsRenderTest::testTransitionRegistryAndMidAnimationDelete()
{
    setAnimationFactorConfig(1.0);
    PlasmaFusion::StyleConfig config;
    config.reload();
    QCOMPARE(config.animationFactor(), 1.0);

    // Cubic-Bezier (0.22, 1.0, 0.36, 1.0): brisk launch, strictly bounded in [0, 1]
    const QEasingCurve curve = PlasmaFusion::TransitionRegistry::standardEasing();
    QVERIFY(curve.valueForProgress(0.25) > 0.70);
    QVERIFY(curve.valueForProgress(0.50) <= 1.0);
    QCOMPARE(PlasmaFusion::TransitionRegistry::baseDuration(PlasmaFusion::TransitionKind::Hover), 100);
    QCOMPARE(PlasmaFusion::TransitionRegistry::baseDuration(PlasmaFusion::TransitionKind::Focus), 100);
    QCOMPARE(PlasmaFusion::TransitionRegistry::baseDuration(PlasmaFusion::TransitionKind::Toggle), 150);
    QCOMPARE(PlasmaFusion::TransitionRegistry::baseDuration(PlasmaFusion::TransitionKind::Scrollbar), 150);

    PlasmaFusion::TransitionRegistry registry(&config);

    // Factor = 1.0: mid-way progress 0 < p < 1
    auto btn = std::make_unique<QPushButton>(QStringLiteral("Animated"));
    btn->resize(120, 36);
    QCOMPARE(registry.setTarget(btn.get(), PlasmaFusion::TransitionKind::Toggle, true), 0.0);
    QVERIFY(registry.hasActiveAnimation(btn.get()));
    QCOMPARE(registry.trackedWidgetCount(), 1);

    bool sawMidway = false;
    for (int step = 0; step < 10; ++step) {
        QTest::qWait(15);
        const qreal p = registry.currentValue(btn.get(), PlasmaFusion::TransitionKind::Toggle, -1.0);
        if (p > 0.0 && p < 1.0) {
            sawMidway = true;
            break;
        }
    }
    QVERIFY2(sawMidway, "Expected 0 < p < 1 mid-animation at AnimationDurationFactor=1");

    // Delete mid-animation QPushButton: must immediately disconnect & clean up with zero ASan/UBSan issues
    btn.reset();
    QCOMPARE(registry.trackedWidgetCount(), 0);
    QVERIFY(!registry.hasActiveAnimation());
    QTest::qWait(80);

    // Style-integrated widget paint Hover transition + mid-animation delete
    {
        PlasmaFusion::Style style;
        QVERIFY(style.transitions() != nullptr);

        auto hoverBtn = std::make_unique<QPushButton>(QStringLiteral("HoverMe"));
        hoverBtn->resize(120, 36);
        QImage scratch(120, 36, QImage::Format_ARGB32_Premultiplied);
        QStyleOptionButton opt;
        opt.initFrom(hoverBtn.get());
        opt.rect = QRect(0, 0, 120, 36);
        {
            QPainter p(&scratch);
            style.drawControl(QStyle::CE_PushButton, &opt, &p, hoverBtn.get());
        }
        QCOMPARE(style.transitions()->currentValue(hoverBtn.get(), PlasmaFusion::TransitionKind::Hover, -1.0), 0.0);

        opt.state |= QStyle::State_MouseOver;
        {
            QPainter p(&scratch);
            style.drawControl(QStyle::CE_PushButton, &opt, &p, hoverBtn.get());
        }
        QVERIFY(style.transitions()->hasActiveAnimation(hoverBtn.get()));
        bool sawHoverMidway = false;
        for (int step = 0; step < 10; ++step) {
            QTest::qWait(10);
            const qreal p = style.transitions()->currentValue(hoverBtn.get(), PlasmaFusion::TransitionKind::Hover, -1.0);
            if (p > 0.0 && p < 1.0) {
                sawHoverMidway = true;
                break;
            }
        }
        QVERIFY2(sawHoverMidway, "Expected 0 < p < 1 during QPushButton hover transition");
        hoverBtn.reset();
        QVERIFY(!style.transitions()->hasActiveAnimation());
        QTest::qWait(40);
    }

    // Factor = 0.0: instant snap to 1.0
    QSignalSpy animSpy(&config, &PlasmaFusion::StyleConfig::animationFactorChanged);
    setAnimationFactorConfig(0.0);
    QTRY_COMPARE_WITH_TIMEOUT(animSpy.count(), 1, 3000);
    QCOMPARE(config.animationFactor(), 0.0);

    auto instantBtn = std::make_unique<QPushButton>(QStringLiteral("Instant"));
    const qreal instantP = registry.setTarget(instantBtn.get(), PlasmaFusion::TransitionKind::Hover, true);
    QCOMPARE(instantP, 1.0);
    QVERIFY(!registry.hasActiveAnimation(instantBtn.get()));
    instantBtn.reset();

    setAnimationFactorConfig(1.0);
}

void ControlsRenderTest::testKirigamiQqc2DesktopStyleRendersThroughPlasmaFusion()
{
    const QPalette savedPalette = QApplication::palette();
    QApplication::setPalette(loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors")));

    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));
    QCOMPARE(QString::fromLatin1(QApplication::style()->metaObject()->className()), QStringLiteral("PlasmaFusion::Style"));

    QQmlEngine engine;
    QQmlComponent component(&engine);
    component.setData(R"(
        import QtQuick
        import QtQuick.Controls as Controls
        import org.kde.kirigami as Kirigami

        Window {
            width: 320
            height: 200
            visible: true
            color: "#171c33"

            Column {
                anchors.centerIn: parent
                spacing: 12
                Controls.Button {
                    id: button
                    width: 140
                    height: 36
                    text: "Save changes"
                    Accessible.defaultButton: true
                }
                Controls.TextField {
                    id: field
                    width: 200
                    height: 36
                    placeholderText: "Folder name"
                }
            }
        }
    )",
                      QUrl());
    QVERIFY2(!component.isError(), qPrintable(component.errorString()));

    std::unique_ptr<QQuickWindow> window(qobject_cast<QQuickWindow *>(component.create()));
    QVERIFY(window != nullptr);
    QApplication::processEvents();
    QTest::qWait(20);

    const QImage frame = window->grabWindow();
    QVERIFY(!frame.isNull());

    // Column centered in 320x200: size 200x84 -> origin=(60, 58), Button=(60, 58, 140, 36), Field=(60, 106, 200, 36).
    const QColor windowBg(23, 28, 51);
    // Button 10 px rounded corners: (62, 60) is outside radius 10, (66, 64) is inside blue primary fill
    QVERIFY2(colorsNear(frame.pixelColor(62, 60), windowBg, 6), qPrintable(frame.pixelColor(62, 60).name()));
    QVERIFY2(isAccentBlueDominant(frame.pixelColor(66, 64)), qPrintable(frame.pixelColor(66, 64).name()));
    // TextField 10 px rounded corners: (62, 108) is outside radius 10, (66, 112) is inside field surface
    QVERIFY2(colorsNear(frame.pixelColor(62, 108), windowBg, 6), qPrintable(frame.pixelColor(62, 108).name()));
    QVERIFY2(!colorsNear(frame.pixelColor(66, 112), windowBg, 6), qPrintable(frame.pixelColor(66, 112).name()));

    QApplication::setPalette(savedPalette);
}

void ControlsRenderTest::testHiDpiStrokePrecisionAndCheckBoxInset()
{
    // 0. Verify dpx() and hairline() match FusionMetrics / decoration-cpp across DPR ladder.
    QCOMPARE(PlasmaFusion::dpx(nullptr), 1.0);
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(1.0), 1.0));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(1.25), 1.0 / 1.25));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(1.5), 1.0 / 1.5));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(1.75), 2.0 / 1.75));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(2.0), 1.0));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(2.5), 2.0 / 2.5));
    QVERIFY(qFuzzyCompare(PlasmaFusion::hairline(3.0), 1.0));
    {
        QImage img15(30, 30, QImage::Format_ARGB32_Premultiplied);
        img15.setDevicePixelRatio(1.5);
        QPainter p15(&img15);
        QVERIFY(qFuzzyCompare(PlasmaFusion::dpx(&p15), 1.0 / 1.5));
    }

    const QPalette hcPal = loadSchemePalette(QStringLiteral("PlasmaFusionHighContrast.colors"));

    // 1. PE_IndicatorCheckBox unchecked at 2.0x: 1.5 logical px border = 3 physical pixels flush
    // against the outer edge [0..2], with row/col 3 showing pure interior fill (no 0.25 px double-inset).
    {
        QImage img(40, 40, QImage::Format_ARGB32_Premultiplied);
        img.setDevicePixelRatio(2.0);
        img.fill(Qt::transparent);
        {
            QPainter p(&img);
            QStyleOptionButton opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 20, 20);
            opt.state = QStyle::State_Enabled | QStyle::State_Off;
            QApplication::style()->drawPrimitive(QStyle::PE_IndicatorCheckBox, &opt, &p, nullptr);
        }
        // Sample middle of left edge (y=20 dpx): x=0,1,2 are border (opaque blue/white), x=3 is pure interior fill.
        const QColor p0 = img.pixelColor(0, 20);
        const QColor p1 = img.pixelColor(1, 20);
        const QColor p2 = img.pixelColor(2, 20);
        const QColor p3 = img.pixelColor(3, 20);
        const QColor center = img.pixelColor(20, 20);
        QVERIFY2(p0.alpha() >= 245, qPrintable(QStringLiteral("CheckBox outer border dpx 0 must be full coverage, got %1").arg(p0.name(QColor::HexArgb))));
        QVERIFY2(colorsNear(p0, p1, 4) && colorsNear(p1, p2, 4),
                 qPrintable(QStringLiteral("CheckBox 3-dpx border must be uniform across dpx 0..2: %1 %2 %3")
                                .arg(p0.name(QColor::HexArgb), p1.name(QColor::HexArgb), p2.name(QColor::HexArgb))));
        QVERIFY2(colorsNear(p3, center, 4),
                 qPrintable(QStringLiteral("CheckBox dpx 3 must be pure fill (%1), got %2").arg(center.name(QColor::HexArgb), p3.name(QColor::HexArgb))));
    }

    // 2. Unfocused PE_FrameLineEdit at 1.5x (1-dpx odd hairline) and 2.0x (2-dpx even hairline):
    // top border along middle straight span must occupy exact physical pixel rows with zero blur spill.
    {
        QImage img15(150, 54, QImage::Format_ARGB32_Premultiplied);
        img15.setDevicePixelRatio(1.5);
        img15.fill(Qt::transparent);
        {
            QPainter p(&img15);
            QStyleOptionFrame opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 36);
            opt.state = QStyle::State_Enabled;
            QApplication::style()->drawPrimitive(QStyle::PE_FrameLineEdit, &opt, &p, nullptr);
        }
        QVERIFY2(img15.pixelColor(75, 0).alpha() >= 150, qPrintable(img15.pixelColor(75, 0).name(QColor::HexArgb)));
        QCOMPARE(img15.pixelColor(75, 1).alpha(), 0);
        QVERIFY2(img15.pixelColor(75, 53).alpha() >= 150, qPrintable(img15.pixelColor(75, 53).name(QColor::HexArgb)));
        QCOMPARE(img15.pixelColor(75, 52).alpha(), 0);

        QImage img20(200, 72, QImage::Format_ARGB32_Premultiplied);
        img20.setDevicePixelRatio(2.0);
        img20.fill(Qt::transparent);
        {
            QPainter p(&img20);
            QStyleOptionFrame opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 36);
            opt.state = QStyle::State_Enabled;
            QApplication::style()->drawPrimitive(QStyle::PE_FrameLineEdit, &opt, &p, nullptr);
        }
        QCOMPARE(img20.pixelColor(100, 0), img20.pixelColor(100, 1));
        QVERIFY2(img20.pixelColor(100, 0).alpha() >= 150, qPrintable(img20.pixelColor(100, 0).name(QColor::HexArgb)));
        QCOMPARE(img20.pixelColor(100, 2).alpha(), 0);
    }

    // 3. Sculpted PE_PanelButtonCommand at 1.5x: crisp 1-dpx top border at y=0, pure fill at y=1.
    {
        QImage btn15(150, 54, QImage::Format_ARGB32_Premultiplied);
        btn15.setDevicePixelRatio(1.5);
        btn15.fill(Qt::transparent);
        {
            QPainter p(&btn15);
            QStyleOptionButton opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 36);
            opt.state = QStyle::State_Enabled;
            QApplication::style()->drawPrimitive(QStyle::PE_PanelButtonCommand, &opt, &p, nullptr);
        }
        const QColor fill = btn15.pixelColor(75, 10);
        QVERIFY2(!colorsNear(btn15.pixelColor(75, 0), fill, 10), qPrintable(btn15.pixelColor(75, 0).name(QColor::HexArgb)));
        QVERIFY2(colorsNear(btn15.pixelColor(75, 1), fill, 3),
                 qPrintable(QStringLiteral("Button 1.5x dpx row 1 must be pure fill (%1), got %2").arg(fill.name(), btn15.pixelColor(75, 1).name())));
    }

    // 4. Fractional device-offset translation (translate(1, 1) at 1.5x => dx = dy = 1.5 dpx):
    // painter-aware device-space snapping must keep 1-dpx borders and stroke centers on a single
    // physical pixel row/column instead of bleeding across two device pixels.
    {
        QImage img15(160, 64, QImage::Format_ARGB32_Premultiplied);
        img15.setDevicePixelRatio(1.5);
        img15.fill(Qt::transparent);
        {
            QPainter p(&img15);
            p.translate(1.0, 1.0);
            const qreal hl = PlasmaFusion::hairline(1.5);
            const qreal snappedX = PlasmaFusion::snapStrokeCenter(&p, 1.0 / 3.0, hl, Qt::Horizontal);
            const qreal deviceX = snappedX * p.deviceTransform().m11() + p.deviceTransform().dx();
            QVERIFY2(qFuzzyCompare(deviceX, 2.5),
                     qPrintable(QStringLiteral("snapStrokeCenter at translate(1,1)@1.5x must land at device 2.5, got %1").arg(deviceX)));

            QStyleOptionFrame opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 36);
            opt.state = QStyle::State_Enabled;
            QApplication::style()->drawPrimitive(QStyle::PE_FrameLineEdit, &opt, &p, nullptr);
        }
        // Top border snaps from device y=1.5 -> [2..3), bottom border from 55.5 -> [55..56).
        // Allow <= 4/255 for Qt 6.11's 26.6 fixed-point rounded-rect stroker ULP quantization
        // (an unsnapped half-pixel stroke splits ~50/50 with adjacent alpha >= 80).
        QVERIFY2(img15.pixelColor(75, 1).alpha() <= 4, qPrintable(img15.pixelColor(75, 1).name(QColor::HexArgb)));
        QVERIFY2(img15.pixelColor(75, 2).alpha() >= 150, qPrintable(img15.pixelColor(75, 2).name(QColor::HexArgb)));
        QVERIFY2(img15.pixelColor(75, 3).alpha() <= 4, qPrintable(img15.pixelColor(75, 3).name(QColor::HexArgb)));
        QVERIFY2(img15.pixelColor(75, 54).alpha() <= 4, qPrintable(img15.pixelColor(75, 54).name(QColor::HexArgb)));
        QVERIFY2(img15.pixelColor(75, 55).alpha() >= 150, qPrintable(img15.pixelColor(75, 55).name(QColor::HexArgb)));
        QVERIFY2(img15.pixelColor(75, 56).alpha() <= 4, qPrintable(img15.pixelColor(75, 56).name(QColor::HexArgb)));
    }
}

int main(int argc, char *argv[])
{
    QTemporaryDir tempConfig;
    if (!tempConfig.isValid()) {
        return 1;
    }
    const QDir tempDir(tempConfig.path());
    if (!tempDir.mkdir(QStringLiteral("config")) || !tempDir.mkdir(QStringLiteral("xdg-system"))) {
        return 1;
    }
    qputenv("XDG_CONFIG_HOME", tempDir.filePath(QStringLiteral("config")).toUtf8());
    qputenv("XDG_CONFIG_DIRS", tempDir.filePath(QStringLiteral("xdg-system")).toUtf8());
    qunsetenv("KDE_COLOR_SCHEME_PATH");
    qputenv("QT_QUICK_CONTROLS_STYLE", "org.kde.desktop");

    QApplication app(argc, argv);
    ControlsRenderTest tc;
    return QTest::qExec(&tc, argc, argv);
}

#include "controls_render_test.moc"
