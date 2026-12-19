/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "config.h"
#include "popup.h"
#include "style.h"

#include <KColorScheme>
#include <KConfig>
#include <KConfigGroup>
#include <KSharedConfig>
#include <KWindowShadow>
#include <KWindowShadowTile>

#include <QAbstractItemView>
#include <QAction>
#include <QActionGroup>
#include <QApplication>
#include <QComboBox>
#include <QDir>
#include <QFontMetrics>
#include <QFrame>
#include <QImage>
#include <QKeyEvent>
#include <QLabel>
#include <QMainWindow>
#include <QMenu>
#include <QMenuBar>
#include <QPainter>
#include <QPalette>
#include <QPixmap>
#include <QPushButton>
#include <QScopeGuard>
#include <QSignalSpy>
#include <QSplitter>
#include <QStyle>
#include <QStyleFactory>
#include <QStyleOptionFrame>
#include <QStyleOptionMenuItem>
#include <QTemporaryDir>
#include <QTest>
#include <QToolBar>
#include <QToolTip>
#include <QWidget>
#include <QWindow>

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

QImage renderWidgetTransparent(QWidget *widget)
{
    QImage image(widget->size(), QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    widget->render(&painter, QPoint(0, 0), QRegion(), QWidget::DrawChildren);
    return image;
}

void setGlassConfig(const QString &tier)
{
    KSharedConfig::Ptr fusionRc = KSharedConfig::openConfig(QStringLiteral("plasmafusionrc"), KConfig::NoGlobals);
    KConfigGroup effects(fusionRc, QStringLiteral("Effects"));
    if (tier.isEmpty()) {
        effects.deleteEntry("Glass", KConfig::Notify);
    } else {
        effects.writeEntry("Glass", tier, KConfig::Notify);
    }
    fusionRc->sync();
}

int sampleInteriorAlpha(QWidget *widget)
{
    const QImage img = renderWidgetTransparent(widget);
    if (img.width() < 20 || img.height() < 12) {
        return -1;
    }
    // Sample inside top-left margin (x=14, y=3) inside the 6 px menu padding, away from item text.
    return img.pixelColor(14, 3).alpha();
}

QWidget *findVisibleTooltipWidget()
{
    for (QWidget *w : QApplication::topLevelWidgets()) {
        if (w && w->isVisible() && (w->inherits("QTipLabel") || w->windowType() == Qt::ToolTip)) {
            return w;
        }
    }
    return nullptr;
}

void verifyEightShadowTiles(const KWindowShadow *shadow)
{
    QVERIFY(shadow != nullptr);
    QVERIFY(shadow->window() != nullptr);
    QVERIFY(shadow->padding().left() > 0);
    QVERIFY(shadow->padding().right() > 0);
    QVERIFY(shadow->padding().top() >= 0);
    QVERIFY(shadow->padding().bottom() > shadow->padding().top());

    const KWindowShadowTile::Ptr tiles[] = {
        shadow->topLeftTile(),
        shadow->topTile(),
        shadow->topRightTile(),
        shadow->rightTile(),
        shadow->bottomRightTile(),
        shadow->bottomTile(),
        shadow->bottomLeftTile(),
        shadow->leftTile(),
    };
    for (const auto &tile : tiles) {
        QVERIFY(tile != nullptr);
        QVERIFY(!tile->image().isNull());
        QVERIFY(tile->image().width() > 0);
        QVERIFY(tile->image().height() > 0);
    }

    // Dual-layer ambient + contact corner tile must carry non-zero shadow alpha outside the cutout.
    const QImage tl = shadow->topLeftTile()->image();
    QVERIFY(tl.pixelColor(shadow->padding().left() - 2, shadow->padding().top() - 2).alpha() > 0);
}

} // namespace

class PopupBlurShadowTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase();
    void testMenu14pxRoundedAndContrastSafeItems();
    void testComboPopup14pxRoundedAndTransparentViewport();
    void testTipLabelRoundedAndNoDoubleBorder();
    void testDualLayerKWindowShadowAndBreezeBypass();
    void testLiveGlassWatcherAndHighContrastFallback();
    void testUnpolishAndDestroySafety();
    void testScopedBreezeIsolationAndFallbackWidgets();
    void testMenuColumnAlignmentLongLabelAndShortcut();
    void testHiddenPopupDoesNotCreateShadowDuringGlassChange();
    void testCustomToolTipFrameAndWidgetHandling();
    void testNullWidgetAndNonTranslucentPopupsStayOpaque();
    void testQssStyledPopupsBypassPopupHelper();
    void testMenuSectionAndShortcutMutedText();
    void testRuntimeStyleSwitchRestoresPopupAndViewportState();
    void testHiDpiBlurRegionDprEventAndIconSnap();
};

void PopupBlurShadowTest::initTestCase()
{
    QStyle *style = QStyleFactory::create(QStringLiteral("PlasmaFusion"));
    QVERIFY2(style != nullptr, "PlasmaFusion plugin must load in offscreen test");
    QApplication::setStyle(style);
    setGlassConfig(QString());
}

void PopupBlurShadowTest::testMenu14pxRoundedAndContrastSafeItems()
{
    setGlassConfig(QString());

    const struct Case {
        const char *file;
        bool highContrast;
    } cases[] = {
        {"PlasmaFusionDark.colors", false},
        {"PlasmaFusionLight.colors", false},
        {"PlasmaFusionHighContrast.colors", true},
    };

    for (const auto &c : cases) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(c.file));

        QMenu menu;
        menu.setPalette(pal);
        menu.addSection(QStringLiteral("File"));
        QAction *openAct = menu.addAction(QStringLiteral("Open\tCtrl+O"));
        menu.setDefaultAction(openAct);
        QAction *checkAct = menu.addAction(QStringLiteral("Show Hidden"));
        checkAct->setCheckable(true);
        checkAct->setChecked(true);
        QActionGroup radioGroup(&menu);
        radioGroup.setExclusive(true);
        QAction *radioAct = menu.addAction(QStringLiteral("Sorted"));
        radioAct->setCheckable(true);
        radioAct->setChecked(true);
        radioGroup.addAction(radioAct);
        QMenu *sub = menu.addMenu(QStringLiteral("Open With"));
        sub->addAction(QStringLiteral("Kate"));
        menu.addSeparator();
        QAction *disabledAct = menu.addAction(QStringLiteral("Compress"));
        disabledAct->setEnabled(false);

        menu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(menu.width() >= 60);
        QVERIFY(menu.height() >= 60);

        // 14 px rounded outer corners must be transparent across both backingstore grab() and render().
        for (const QImage &img : {renderWidgetTransparent(&menu), menu.grab().toImage()}) {
            QCOMPARE(img.pixelColor(0, 0).alpha(), 0);
            QCOMPARE(img.pixelColor(2, 2).alpha(), 0);
            QCOMPARE(img.pixelColor(3, 3).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 1, 0).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 3, 2).alpha(), 0);
            QCOMPARE(img.pixelColor(0, img.height() - 1).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 1, img.height() - 1).alpha(), 0);

            QVERIFY2(img.pixelColor(5, 5).alpha() > 0, c.file);
            QVERIFY2(img.pixelColor(14, 2).alpha() > 0, c.file);
            if (c.highContrast) {
                QCOMPARE(img.pixelColor(14, 3).alpha(), 255);
            } else {
                QVERIFY2(img.pixelColor(14, 3).alpha() > 180 && img.pixelColor(14, 3).alpha() < 255, c.file);
            }
        }

        // Active menu item gets 8 px concentric pill and contrast-safe text.
        menu.setActiveAction(openAct);
        QApplication::processEvents();
        const QRect actRect = menu.actionGeometry(openAct);
        QVERIFY(!actRect.isEmpty());
        const QImage activeImg = renderWidgetTransparent(&menu);
        // Outside 8 px corner of item pill (top-left pixel of actRect) must stay menu bg, not solid pill.
        const QColor menuMarginSample = activeImg.pixelColor(14, 3);
        const QColor pillCorner = activeImg.pixelColor(actRect.left(), actRect.top() + 1);
        const QColor pillInside = activeImg.pixelColor(actRect.left() + 10, actRect.top() + 3);
        if (c.highContrast) {
            QVERIFY(pillCorner != pillInside);
            QCOMPARE(pillInside.alpha(), 255);
        } else {
            QVERIFY2(pillCorner.rgb() == menuMarginSample.rgb(), c.file);
            QVERIFY2(pillInside != pillCorner, c.file);
        }

        // Verify PopupTokens menu text and selected pill contrast stay >= 4.5:1 across all schemes.
        QStyleOption opt;
        opt.palette = pal;
        const PlasmaFusion::PopupTokens pt = PlasmaFusion::PopupHelper::resolveTokens(&opt, &menu, nullptr, false);
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(pt.text, pt.opaqueBg) >= 4.5, c.file);
        QColor effectiveSelBg = pt.selectedBg;
        if (effectiveSelBg.alpha() < 255) {
            const qreal a = effectiveSelBg.alphaF();
            effectiveSelBg = QColor::fromRgbF(pt.opaqueBg.redF() * (1.0 - a) + effectiveSelBg.redF() * a,
                                              pt.opaqueBg.greenF() * (1.0 - a) + effectiveSelBg.greenF() * a,
                                              pt.opaqueBg.blueF() * (1.0 - a) + effectiveSelBg.blueF() * a);
        }
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(pt.selectedText, effectiveSelBg) >= 4.5, c.file);

        menu.hide();
    }

    // CE_MenuEmptyArea must be an explicit no-op and PE_FrameMenu must respect 14 px corners.
    {
        QImage emptyImg(120, 48, QImage::Format_ARGB32_Premultiplied);
        emptyImg.fill(Qt::transparent);
        {
            QPainter p(&emptyImg);
            QStyleOptionMenuItem opt;
            opt.palette = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
            opt.rect = QRect(0, 0, 120, 48);
            QApplication::style()->drawControl(QStyle::CE_MenuEmptyArea, &opt, &p, nullptr);
        }
        QCOMPARE(emptyImg.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(emptyImg.pixelColor(60, 24).alpha(), 0);

        QImage frameImg(120, 48, QImage::Format_ARGB32_Premultiplied);
        frameImg.fill(Qt::transparent);
        {
            QPainter p(&frameImg);
            QStyleOptionFrame opt;
            opt.palette = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
            opt.rect = QRect(0, 0, 120, 48);
            QApplication::style()->drawPrimitive(QStyle::PE_FrameMenu, &opt, &p, nullptr);
        }
        QCOMPARE(frameImg.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(frameImg.pixelColor(2, 2).alpha(), 0);
        QVERIFY(frameImg.pixelColor(20, 0).alpha() > 0);
    }
}

void PopupBlurShadowTest::testComboPopup14pxRoundedAndTransparentViewport()
{
    setGlassConfig(QString());

    const char *files[] = {"PlasmaFusionDark.colors", "PlasmaFusionLight.colors"};
    for (const char *file : files) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(file));

        QComboBox combo;
        combo.setPalette(pal);
        combo.addItem(QStringLiteral("Balanced"));
        combo.addItem(QStringLiteral("Performance"));
        combo.addItem(QStringLiteral("Power Saver"));
        combo.resize(180, 36);
        combo.show();
        QApplication::processEvents();

        combo.showPopup();
        QApplication::processEvents();

        QAbstractItemView *view = combo.view();
        QVERIFY(view != nullptr);
        QWidget *container = view->window();
        QVERIFY(container != nullptr);
        QVERIFY(container->inherits("QComboBoxPrivateContainer"));
        QVERIFY(container->isVisible());

        QVERIFY(!container->autoFillBackground());
        QVERIFY(!view->autoFillBackground());
        QVERIFY(view->viewport() != nullptr);
        QVERIFY(!view->viewport()->autoFillBackground());
        QCOMPARE(view->viewport()->palette().color(QPalette::Base).alpha(), 0);
        QCOMPARE(view->viewport()->palette().color(QPalette::Window).alpha(), 0);

        for (const QImage &img : {renderWidgetTransparent(container), container->grab().toImage()}) {
            QCOMPARE(img.pixelColor(0, 0).alpha(), 0);
            QCOMPARE(img.pixelColor(2, 2).alpha(), 0);
            QCOMPARE(img.pixelColor(3, 3).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 1, 0).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 3, 2).alpha(), 0);
            QCOMPARE(img.pixelColor(0, img.height() - 1).alpha(), 0);
            QCOMPARE(img.pixelColor(img.width() - 1, img.height() - 1).alpha(), 0);

            QVERIFY2(img.pixelColor(5, 5).alpha() > 0, file);
            QVERIFY2(img.pixelColor(16, 2).alpha() > 0, file);
            QVERIFY2(img.pixelColor(16, 3).alpha() < 255, file);
        }

        // Light mode combo popup must retain light polarity inside the 6 px container margin.
        if (QLatin1String(file) == QLatin1String("PlasmaFusionLight.colors")) {
            const QImage lightImg = renderWidgetTransparent(container);
            const QColor insideBg = lightImg.pixelColor(16, 3);
            QVERIFY2(insideBg.red() > 220 && insideBg.green() > 220 && insideBg.blue() > 220, qPrintable(insideBg.name()));
        }

        combo.hidePopup();
        combo.hide();
    }
}

void PopupBlurShadowTest::testTipLabelRoundedAndNoDoubleBorder()
{
    setGlassConfig(QString());

    QWidget host;
    host.setPalette(loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors")));
    host.resize(120, 60);
    host.show();
    QApplication::processEvents();

    QToolTip::showText(QPoint(80, 80), QStringLiteral("Pin to dock"), &host);
    QApplication::processEvents();

    QWidget *tip = findVisibleTooltipWidget();
    QVERIFY2(tip != nullptr, "Expected visible QTipLabel popup");

    for (const QImage &img : {renderWidgetTransparent(tip), tip->grab().toImage()}) {
        QCOMPARE(img.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(img.pixelColor(1, 1).alpha(), 0);
        QCOMPARE(img.pixelColor(img.width() - 1, 0).alpha(), 0);
        QCOMPARE(img.pixelColor(0, img.height() - 1).alpha(), 0);
        QCOMPARE(img.pixelColor(img.width() - 1, img.height() - 1).alpha(), 0);
        QVERIFY(img.pixelColor(img.width() / 2, img.height() / 2).alpha() > 0);
    }

    // CE_ShapedFrame on a tooltip label must be suppressed so borders never double-alpha.
    QImage shapedImg(tip->size(), QImage::Format_ARGB32_Premultiplied);
    shapedImg.fill(Qt::transparent);
    {
        QPainter p(&shapedImg);
        QStyleOptionFrame opt;
        opt.initFrom(tip);
        QApplication::style()->drawControl(QStyle::CE_ShapedFrame, &opt, &p, tip);
    }
    QCOMPARE(shapedImg.pixelColor(tip->width() / 2, 0).alpha(), 0);
    QCOMPARE(shapedImg.pixelColor(0, tip->height() / 2).alpha(), 0);

    QToolTip::hideText();
    if (tip) {
        tip->hide();
        tip->close();
    }
    QTest::qWait(350);
    QApplication::processEvents();
}

void PopupBlurShadowTest::testDualLayerKWindowShadowAndBreezeBypass()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    const QPalette lightPal = loadSchemePalette(QStringLiteral("PlasmaFusionLight.colors"));

    // Verify real loaded plasmafusionstyle.so plugin attaches single PlasmaFusion KWindowShadow.
    {
        QCOMPARE(QString::fromLatin1(QApplication::style()->metaObject()->className()), QStringLiteral("PlasmaFusion::Style"));
        QMenu pluginMenu;
        pluginMenu.setPalette(darkPal);
        pluginMenu.addAction(QStringLiteral("Plugin Item"));
        pluginMenu.popup(QPoint(50, 50));
        QApplication::processEvents();
        QWindow *win = pluginMenu.windowHandle();
        QVERIFY(win != nullptr);
        const QList<KWindowShadow *> shadows = win->findChildren<KWindowShadow *>();
        QCOMPARE(shadows.size(), 1);
        QCOMPARE(shadows.first()->objectName(), QStringLiteral("PlasmaFusionPopupShadow"));
        verifyEightShadowTiles(shadows.first());
        pluginMenu.hide();
    }

    // Switch application style to direct PlasmaFusion::Style instance so PopupHelper C++ state
    // (shadowFor, blurEnabled, blurRegion, cachedTileSetCount) can be inspected without DSO RTTI split.
    auto *pfStyle = new PlasmaFusion::Style();
    QApplication::setStyle(pfStyle);
    QVERIFY(pfStyle->popups() != nullptr);

    // 1. QMenu single KWindowShadow (our PopupHelper shadow, Breeze ShadowHelper bypassed)
    {
        QMenu menu;
        menu.setPalette(darkPal);
        menu.addAction(QStringLiteral("Open"));
        menu.addAction(QStringLiteral("Rename"));
        menu.popup(QPoint(50, 50));
        QApplication::processEvents();

        QWindow *win = menu.windowHandle();
        QVERIFY(win != nullptr);
        const QList<KWindowShadow *> shadows = win->findChildren<KWindowShadow *>();
        QCOMPARE(shadows.size(), 1);
        QCOMPARE(shadows.first(), pfStyle->popups()->shadowFor(&menu));
        QCOMPARE(shadows.first()->objectName(), QStringLiteral("PlasmaFusionPopupShadow"));
        verifyEightShadowTiles(shadows.first());

        // Second Dark QMenu reuses cached Dark 14 px tiles; Light QMenu adds Light 14 px tiles.
        const int cacheBeforeSecondDark = pfStyle->popups()->cachedTileSetCount();
        QMenu menu2;
        menu2.setPalette(darkPal);
        menu2.addAction(QStringLiteral("Second Dark"));
        menu2.popup(QPoint(70, 70));
        QApplication::processEvents();
        QCOMPARE(pfStyle->popups()->cachedTileSetCount(), cacheBeforeSecondDark);
        QCOMPARE(pfStyle->popups()->shadowFor(&menu2)->topLeftTile(), shadows.first()->topLeftTile());

        QMenu lightMenu;
        lightMenu.setPalette(lightPal);
        lightMenu.addAction(QStringLiteral("Light"));
        lightMenu.popup(QPoint(90, 90));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->shadowFor(&lightMenu) != nullptr);
        QVERIFY(pfStyle->popups()->shadowFor(&lightMenu)->topLeftTile() != shadows.first()->topLeftTile());

        lightMenu.hide();
        menu2.hide();
        menu.hide();
    }

    // 2. QComboBoxPrivateContainer single KWindowShadow
    {
        QComboBox combo;
        combo.setPalette(darkPal);
        combo.addItem(QStringLiteral("One"));
        combo.addItem(QStringLiteral("Two"));
        combo.resize(160, 36);
        combo.show();
        combo.showPopup();
        QApplication::processEvents();

        QWidget *container = combo.view()->window();
        QVERIFY(container != nullptr);
        QWindow *win = container->windowHandle();
        QVERIFY(win != nullptr);
        const QList<KWindowShadow *> shadows = win->findChildren<KWindowShadow *>();
        QCOMPARE(shadows.size(), 1);
        QCOMPARE(shadows.first(), pfStyle->popups()->shadowFor(container));
        QCOMPARE(shadows.first()->objectName(), QStringLiteral("PlasmaFusionPopupShadow"));
        verifyEightShadowTiles(shadows.first());
        combo.hidePopup();
    }

    // 3. QTipLabel single KWindowShadow
    {
        QWidget host;
        host.setPalette(darkPal);
        host.resize(120, 60);
        host.show();
        QApplication::processEvents();
        QToolTip::showText(QPoint(50, 50), QStringLiteral("Tooltip shadow"), &host);
        QApplication::processEvents();

        QWidget *tip = findVisibleTooltipWidget();
        QVERIFY(tip != nullptr);
        QWindow *win = tip->windowHandle();
        QVERIFY(win != nullptr);
        const QList<KWindowShadow *> shadows = win->findChildren<KWindowShadow *>();
        QCOMPARE(shadows.size(), 1);
        QCOMPARE(shadows.first(), pfStyle->popups()->shadowFor(tip));
        QCOMPARE(shadows.first()->objectName(), QStringLiteral("PlasmaFusionPopupShadow"));
        verifyEightShadowTiles(shadows.first());
        QToolTip::hideText();
        tip->hide();
        tip->close();
        QTest::qWait(350);
        QApplication::processEvents();
    }
}

void PopupBlurShadowTest::testLiveGlassWatcherAndHighContrastFallback()
{
    setGlassConfig(QString());

    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    const QPalette hcPal = loadSchemePalette(QStringLiteral("PlasmaFusionHighContrast.colors"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);

    QMenu menu;
    menu.setPalette(darkPal);
    menu.addAction(QStringLiteral("Copy"));
    menu.addAction(QStringLiteral("Paste"));
    menu.popup(QPoint(60, 60));
    QApplication::processEvents();

    QComboBox combo;
    combo.setPalette(darkPal);
    combo.addItem(QStringLiteral("Balanced"));
    combo.addItem(QStringLiteral("Performance"));
    combo.resize(160, 36);
    combo.show();
    combo.showPopup();
    QApplication::processEvents();
    QWidget *comboContainer = combo.view()->window();
    QVERIFY(comboContainer != nullptr);

    QStyle *appStyle = QApplication::style();
    QTRY_COMPARE_WITH_TIMEOUT(appStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);
    QTRY_VERIFY_WITH_TIMEOUT(sampleInteriorAlpha(&menu) < 255 && sampleInteriorAlpha(&menu) > 180, 3000);
    QVERIFY(pfStyle->popups()->isBlurEnabled(&menu));
    QVERIFY(pfStyle->popups()->isBlurEnabled(comboContainer));
    const QRegion fullBlurRegion = pfStyle->popups()->blurRegion(&menu);
    QVERIFY(!fullBlurRegion.isEmpty());
    QVERIFY(!fullBlurRegion.contains(QPoint(0, 0)));
    QVERIFY(!fullBlurRegion.contains(QPoint(2, 2)));
    QVERIFY(fullBlurRegion.contains(QPoint(menu.width() / 2, menu.height() / 2)));

    // Full glass must render a subtle top specular rim brighter than interior fill.
    {
        const QImage fullImg = renderWidgetTransparent(&menu);
        const QColor rimPixel = fullImg.pixelColor(fullImg.width() / 2, 1);
        const QColor fillPixel = fullImg.pixelColor(fullImg.width() / 2, 3);
        QVERIFY(rimPixel.red() > fillPixel.red() || rimPixel.green() > fillPixel.green() || rimPixel.blue() > fillPixel.blue());
    }

    // Live switch Full -> Solid via plasmafusionrc + KConfigWatcher
    setGlassConfig(QStringLiteral("Solid"));
    QTRY_COMPARE_WITH_TIMEOUT(appStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Solid), 3000);
    QTRY_COMPARE_WITH_TIMEOUT(sampleInteriorAlpha(&menu), 255, 3000);
    QVERIFY(!pfStyle->popups()->isBlurEnabled(&menu));
    QVERIFY(pfStyle->popups()->blurRegion(&menu).isEmpty());
    QVERIFY(!pfStyle->popups()->isBlurEnabled(comboContainer));
    QCOMPARE(sampleInteriorAlpha(comboContainer), 255);
    {
        const QImage solidImg = renderWidgetTransparent(&menu);
        const QColor rimPixel = solidImg.pixelColor(solidImg.width() / 2, 1);
        const QColor fillPixel = solidImg.pixelColor(solidImg.width() / 2, 3);
        QCOMPARE(rimPixel, fillPixel);
    }

    // Live switch Solid -> Reduced -> Full
    setGlassConfig(QStringLiteral("Reduced"));
    QTRY_COMPARE_WITH_TIMEOUT(appStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Reduced), 3000);
    QTRY_VERIFY_WITH_TIMEOUT(sampleInteriorAlpha(&menu) < 255 && sampleInteriorAlpha(&menu) > 180, 3000);
    QVERIFY(pfStyle->popups()->isBlurEnabled(&menu));
    QVERIFY(pfStyle->popups()->isBlurEnabled(comboContainer));

    setGlassConfig(QString());
    QTRY_COMPARE_WITH_TIMEOUT(appStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);
    QTRY_VERIFY_WITH_TIMEOUT(sampleInteriorAlpha(&menu) < 255 && sampleInteriorAlpha(&menu) > 180, 3000);
    QVERIFY(pfStyle->popups()->isBlurEnabled(&menu));
    QVERIFY(pfStyle->popups()->isBlurEnabled(comboContainer));

    // HighContrast palette stays strictly opaque with blur disabled and zero decorative specular rim even at Glass=Full.
    menu.setPalette(hcPal);
    combo.setPalette(hcPal);
    QApplication::processEvents();
    QVERIFY(!pfStyle->popups()->isBlurEnabled(&menu));
    QVERIFY(!pfStyle->popups()->isBlurEnabled(comboContainer));
    QCOMPARE(sampleInteriorAlpha(&menu), 255);
    {
        const QImage hcImg = renderWidgetTransparent(&menu);
        QCOMPARE(hcImg.pixelColor(hcImg.width() / 2, 3), QColor(0, 0, 0));
        QCOMPARE(hcImg.pixelColor(hcImg.width() / 2, 1), QColor(0, 0, 0));
    }

    combo.hidePopup();
    combo.hide();
    menu.hide();
}

void PopupBlurShadowTest::testUnpolishAndDestroySafety()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);

    auto menu = std::make_unique<QMenu>();
    menu->setPalette(darkPal);
    menu->addAction(QStringLiteral("Item A"));
    menu->popup(QPoint(40, 40));
    QApplication::processEvents();

    QWindow *menuWin = menu->windowHandle();
    QVERIFY(menuWin != nullptr);
    QVERIFY(pfStyle->popups()->isRegistered(menu.get()));
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().size(), 1);
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().first(), pfStyle->popups()->shadowFor(menu.get()));

    QApplication::style()->unpolish(menu.get());
    QApplication::processEvents();
    QVERIFY(!pfStyle->popups()->isRegistered(menu.get()));
    QVERIFY(pfStyle->popups()->shadowFor(menu.get()) == nullptr);
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().size(), 0);
    QVERIFY(!menu->testAttribute(Qt::WA_TranslucentBackground));
    QVERIFY(!menu->testAttribute(Qt::WA_NoSystemBackground));

    QApplication::style()->polish(menu.get());
    QApplication::processEvents();
    QVERIFY(pfStyle->popups()->isRegistered(menu.get()));
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().size(), 1);
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().first(), pfStyle->popups()->shadowFor(menu.get()));

    // Destroy QMenu and QComboBox while open: must clean up shadows/filters without UAF or leaks.
    menu.reset();

    auto combo = std::make_unique<QComboBox>();
    combo->setPalette(darkPal);
    combo->addItem(QStringLiteral("Alpha"));
    combo->addItem(QStringLiteral("Beta"));
    combo->show();
    combo->showPopup();
    QApplication::processEvents();
    combo.reset();

    QTest::qWait(20);
}

void PopupBlurShadowTest::testScopedBreezeIsolationAndFallbackWidgets()
{
    setGlassConfig(QString());
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);
    QVERIFY(pfStyle->baseStyle() != nullptr);

    // Attach a probe child filter onto baseStyle and install it on qApp; PopupHelper must NOT
    // strip m_baseStyle->findChildren<QObject *>() from QCoreApplication::instance() globally.
    struct AppSpyFilter : public QObject {
        int seenCount = 0;
        explicit AppSpyFilter(QObject *parent)
            : QObject(parent)
        {
        }
        bool eventFilter(QObject *, QEvent *) override
        {
            ++seenCount;
            return false;
        }
    };
    auto childSpy = std::make_unique<AppSpyFilter>(pfStyle->baseStyle());
    qApp->installEventFilter(childSpy.get());

    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    const QPalette lightPal = loadSchemePalette(QStringLiteral("PlasmaFusionLight.colors"));

    QMenu menu;
    menu.setPalette(darkPal);
    menu.setTearOffEnabled(true);
    menu.addAction(QStringLiteral("Open"));
    menu.popup(QPoint(50, 50));
    QApplication::processEvents();
    QVERIFY(pfStyle->popups()->isRegistered(&menu));

    // Tear-off menu (QTornOffMenu, Qt::Tool) must NOT be treated as a managed floating popup.
    menu.showTearOffMenu(QPoint(120, 120));
    QApplication::processEvents();
    QWidget *tornOff = nullptr;
    for (QWidget *w : QApplication::topLevelWidgets()) {
        if (w && w->inherits("QTornOffMenu")) {
            tornOff = w;
            break;
        }
    }
    if (tornOff) {
        QVERIFY(!PlasmaFusion::PopupHelper::isManagedPopup(tornOff));
        QVERIFY(!pfStyle->popups()->isRegistered(tornOff));
        tornOff->close();
    }

    QComboBox combo;
    combo.setPalette(darkPal);
    combo.addItem(QStringLiteral("First"));
    combo.addItem(QStringLiteral("Second"));
    combo.show();
    combo.showPopup();
    QApplication::processEvents();
    QWidget *comboContainer = combo.view()->window();
    QVERIFY(comboContainer != nullptr);
    const QImage comboImg = renderWidgetTransparent(comboContainer);
    QCOMPARE(comboImg.pixelColor(0, 0).alpha(), 0);
    QCOMPARE(comboImg.pixelColor(2, 2).alpha(), 0);
    QCOMPARE(comboImg.pixelColor(3, 3).alpha(), 0);

    combo.hidePopup();
    combo.hide();
    menu.hide();

    // Child filter installed on qApp must remain active after popups were opened and closed.
    const int spyBefore = childSpy->seenCount;

    QMainWindow mw;
    QMenuBar *menuBar = mw.menuBar();
    menuBar->addMenu(QStringLiteral("&File"));
    QToolBar *toolBar = mw.addToolBar(QStringLiteral("Main"));
    toolBar->addAction(QStringLiteral("&Action"));
    auto *splitter = new QSplitter(&mw);
    auto *leftPane = new QWidget(splitter);
    auto *rightPane = new QWidget(splitter);
    auto *btn = new QPushButton(QStringLiteral("&Apply"), leftPane);
    Q_UNUSED(rightPane);
    mw.setCentralWidget(splitter);
    mw.resize(420, 280);
    mw.show();
    QApplication::processEvents();

    QVERIFY(childSpy->seenCount > spyBefore);
    QVERIFY(menuBar->isVisible() && menuBar->height() > 0);
    QVERIFY(toolBar->isVisible() && toolBar->height() > 0);
    QVERIFY(splitter->handle(1) != nullptr && splitter->handle(1)->width() > 0);

    if (pfStyle->baseStyleName() == QLatin1String("Breeze")) {
        QVERIFY(menuBar->property("breeze_has_toolsarea_palette").toBool());
        bool hasSplitterProxy = false;
        for (QObject *child : mw.children()) {
            if (child && QByteArrayView(child->metaObject()->className()).contains("SplitterProxy")) {
                hasSplitterProxy = true;
                break;
            }
        }
        QVERIFY(hasSplitterProxy);
    }

    // SH_UnderlineShortcut must keep matching baseStyle() even after Alt key events.
    QStyleOptionButton btnOpt;
    btnOpt.initFrom(btn);
    QCOMPARE(pfStyle->styleHint(QStyle::SH_UnderlineShortcut, &btnOpt, btn), pfStyle->baseStyle()->styleHint(QStyle::SH_UnderlineShortcut, &btnOpt, btn));
    QKeyEvent altPress(QEvent::KeyPress, Qt::Key_Alt, Qt::AltModifier);
    QApplication::sendEvent(&mw, &altPress);
    QCOMPARE(pfStyle->styleHint(QStyle::SH_UnderlineShortcut, &btnOpt, btn), pfStyle->baseStyle()->styleHint(QStyle::SH_UnderlineShortcut, &btnOpt, btn));
    QKeyEvent altRelease(QEvent::KeyRelease, Qt::Key_Alt, Qt::NoModifier);
    QApplication::sendEvent(&mw, &altRelease);

    // ApplicationPaletteChange must continue updating fallback widgets cleanly.
    const QPalette originalAppPalette = QApplication::palette();
    QApplication::setPalette(darkPal);
    QApplication::processEvents();
    const QImage mwDark = mw.grab().toImage();
    QCOMPARE(mw.palette().color(QPalette::Window), darkPal.color(QPalette::Window));

    QApplication::setPalette(lightPal);
    QApplication::processEvents();
    const QImage mwLight = mw.grab().toImage();
    QCOMPARE(mw.palette().color(QPalette::Window), lightPal.color(QPalette::Window));
    QVERIFY(mwDark != mwLight);

    QApplication::setPalette(originalAppPalette);
    QApplication::processEvents();
}

void PopupBlurShadowTest::testMenuColumnAlignmentLongLabelAndShortcut()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));

    QMenu menu;
    menu.setPalette(darkPal);

    // Pixel-sized font on section separator must scale cleanly without negative pointSizeF warnings.
    QAction *secAct = menu.addSection(QStringLiteral("Workspace Operations"));
    QFont secFont = menu.font();
    secFont.setPixelSize(16);
    secAct->setFont(secFont);

    QImage iconImg(16, 16, QImage::Format_ARGB32_Premultiplied);
    iconImg.fill(QColor(80, 140, 240));
    const QIcon sampleIcon(QPixmap::fromImage(iconImg));

    QAction *exportAct = menu.addAction(sampleIcon, QStringLiteral("Export Workspace Archive\tF2"));
    exportAct->setCheckable(true);
    exportAct->setChecked(true);
    QAction *quitAct = menu.addAction(QStringLiteral("Quit\tCtrl+Shift+Alt+Q"));

    menu.popup(QPoint(60, 60));
    QApplication::processEvents();

    const QRect exportRect = menu.actionGeometry(exportAct);
    const QRect quitRect = menu.actionGeometry(quitAct);
    QVERIFY(!exportRect.isEmpty());
    QVERIFY(!quitRect.isEmpty());
    QCOMPARE(exportRect.width(), quitRect.width());

    const QFontMetrics fm(menu.font());
    const int iconExtent = QApplication::style()->pixelMetric(QStyle::PM_SmallIconSize, nullptr, &menu);
    const int labelW = fm.size(Qt::TextShowMnemonic, QStringLiteral("Export Workspace Archive")).width();
    const int wideShortcutW = fm.horizontalAdvance(QStringLiteral("Ctrl+Shift+Alt+Q"));
    // Left pad (10) + check col (20) + icon col (iconExtent + 6) + label + gap (12) + shared shortcut col + arrow (16) + right pad (10)
    const int minRequiredW = 10 + 20 + (iconExtent + 6) + labelW + 12 + wideShortcutW + 16 + 10;
    QVERIFY2(exportRect.width() >= minRequiredW,
             qPrintable(QStringLiteral("exportRect.width()=%1 < minRequiredW=%2").arg(exportRect.width()).arg(minRequiredW)));

    // Direct CT_MenuItem sizeFromContents must honor reservedShortcutWidth and PM_SmallIconSize floor.
    QStyleOptionMenuItem opt;
    opt.initFrom(&menu);
    opt.menuItemType = QStyleOptionMenuItem::Normal;
    opt.menuHasCheckableItems = false;
    opt.maxIconWidth = 10;
    opt.reservedShortcutWidth = wideShortcutW + 30;
    opt.text = QStringLiteral("Export Workspace Archive\tF2");
    const QSize itemSize = QApplication::style()->sizeFromContents(QStyle::CT_MenuItem, &opt, QSize(10, 10), &menu);
    const int minDirectW = 10 + (iconExtent + 6) + labelW + 12 + opt.reservedShortcutWidth + 16 + 10;
    QVERIFY2(itemSize.width() >= minDirectW, qPrintable(QStringLiteral("itemSize.width()=%1 < minDirectW=%2").arg(itemSize.width()).arg(minDirectW)));

    menu.hide();
}

void PopupBlurShadowTest::testHiddenPopupDoesNotCreateShadowDuringGlassChange()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);
    const bool hasCompositorShadow = !QGuiApplication::platformName().startsWith(QLatin1String("offscreen"));

    QMenu menu;
    menu.setPalette(darkPal);
    menu.addAction(QStringLiteral("Hidden Shadow Check"));
    menu.ensurePolished();
    const int creationsPreShow = pfStyle->popups()->shadowCreationCount();
    menu.resize(180, 48);
    QApplication::processEvents();
    QVERIFY(!menu.isVisible());
    QCOMPARE(pfStyle->popups()->shadowCreationCount(), creationsPreShow);
    QVERIFY(!pfStyle->popups()->isShadowActive(&menu));

    menu.popup(QPoint(50, 50));
    QApplication::processEvents();
    QVERIFY(pfStyle->popups()->shadowFor(&menu) != nullptr);
    QVERIFY(pfStyle->popups()->isShadowActive(&menu));
    if (hasCompositorShadow) {
        QVERIFY(pfStyle->popups()->shadowFor(&menu)->isCreated());
    }

    menu.hide();
    if (menu.windowHandle()) {
        menu.windowHandle()->destroy();
    }
    QApplication::processEvents();
    QVERIFY(!menu.isVisible());
    QVERIFY(!pfStyle->popups()->isShadowActive(&menu));
    if (KWindowShadow *shadow = pfStyle->popups()->shadowFor(&menu)) {
        QVERIFY(!shadow->isCreated());
    }

    QComboBox combo;
    combo.setPalette(darkPal);
    combo.addItem(QStringLiteral("One"));
    combo.addItem(QStringLiteral("Two"));
    combo.show();
    combo.showPopup();
    QApplication::processEvents();
    QWidget *comboContainer = combo.view()->window();
    QVERIFY(comboContainer != nullptr);
    QVERIFY(pfStyle->popups()->shadowFor(comboContainer) != nullptr);
    QVERIFY(pfStyle->popups()->isShadowActive(comboContainer));
    if (hasCompositorShadow) {
        QVERIFY(pfStyle->popups()->shadowFor(comboContainer)->isCreated());
    }

    combo.hidePopup();
    if (comboContainer->windowHandle()) {
        comboContainer->windowHandle()->destroy();
    }
    QApplication::processEvents();
    QVERIFY(!comboContainer->isVisible());
    QVERIFY(!pfStyle->popups()->isShadowActive(comboContainer));
    if (KWindowShadow *comboShadow = pfStyle->popups()->shadowFor(comboContainer)) {
        QVERIFY(!comboShadow->isCreated());
    }

    // Toggle Glass Full -> Solid -> Full while both popups are hidden: shadows must NOT recreate.
    const int creationsWhileHidden = pfStyle->popups()->shadowCreationCount();
    setGlassConfig(QStringLiteral("Solid"));
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Solid), 3000);
    QCOMPARE(pfStyle->popups()->shadowCreationCount(), creationsWhileHidden);
    QVERIFY(!pfStyle->popups()->isShadowActive(&menu));
    QVERIFY(!pfStyle->popups()->isShadowActive(comboContainer));
    if (KWindowShadow *shadow = pfStyle->popups()->shadowFor(&menu)) {
        QVERIFY(!shadow->isCreated());
    }
    if (KWindowShadow *comboShadow = pfStyle->popups()->shadowFor(comboContainer)) {
        QVERIFY(!comboShadow->isCreated());
    }

    setGlassConfig(QString());
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);
    QCOMPARE(pfStyle->popups()->shadowCreationCount(), creationsWhileHidden);
    QVERIFY(!pfStyle->popups()->isShadowActive(&menu));
    QVERIFY(!pfStyle->popups()->isShadowActive(comboContainer));
    if (KWindowShadow *shadow = pfStyle->popups()->shadowFor(&menu)) {
        QVERIFY(!shadow->isCreated());
    }
    if (KWindowShadow *comboShadow = pfStyle->popups()->shadowFor(comboContainer)) {
        QVERIFY(!comboShadow->isCreated());
    }

    // Re-showing popups recreates KWindowShadow cleanly.
    menu.popup(QPoint(50, 50));
    combo.showPopup();
    QApplication::processEvents();
    QVERIFY(pfStyle->popups()->shadowFor(&menu) != nullptr);
    QVERIFY(pfStyle->popups()->isShadowActive(&menu));
    QVERIFY(pfStyle->popups()->shadowFor(comboContainer) != nullptr);
    QVERIFY(pfStyle->popups()->isShadowActive(comboContainer));
    QVERIFY(pfStyle->popups()->shadowCreationCount() >= creationsWhileHidden + 2);
    if (hasCompositorShadow) {
        QVERIFY(pfStyle->popups()->shadowFor(&menu)->isCreated());
        QVERIFY(pfStyle->popups()->shadowFor(comboContainer)->isCreated());
    }

    combo.hidePopup();
    combo.hide();
    menu.hide();
}

void PopupBlurShadowTest::testCustomToolTipFrameAndWidgetHandling()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);

    // 1. Custom QFrame(nullptr, Qt::ToolTip) with StyledPanel must paint an 8 px rounded surface and border.
    QFrame styledTip(nullptr, Qt::ToolTip);
    styledTip.setPalette(darkPal);
    styledTip.setFrameShape(QFrame::StyledPanel);
    styledTip.setFrameShadow(QFrame::Plain);
    styledTip.resize(160, 48);
    styledTip.show();
    QApplication::processEvents();

    QVERIFY(pfStyle->popups()->isRegistered(&styledTip));
    QVERIFY(pfStyle->popups()->shadowFor(&styledTip) != nullptr);
    for (const QImage &img : {renderWidgetTransparent(&styledTip), styledTip.grab().toImage()}) {
        QCOMPARE(img.pixelColor(0, 0).alpha(), 0);
        QCOMPARE(img.pixelColor(1, 1).alpha(), 0);
        QCOMPARE(img.pixelColor(img.width() - 1, 0).alpha(), 0);
        QCOMPARE(img.pixelColor(0, img.height() - 1).alpha(), 0);
        QVERIFY(img.pixelColor(img.width() / 2, img.height() / 2).alpha() > 0);
        QVERIFY(img.pixelColor(img.width() / 2, 0).alpha() > 0);
    }
    styledTip.hide();

    // 2. Frameless QFrame(nullptr, Qt::ToolTip) (NoFrame) must not be made blank/transparent.
    QFrame plainTip(nullptr, Qt::ToolTip);
    plainTip.setPalette(darkPal);
    plainTip.setFrameShape(QFrame::NoFrame);
    plainTip.resize(160, 48);
    plainTip.show();
    QApplication::processEvents();
    QVERIFY(!plainTip.testAttribute(Qt::WA_TranslucentBackground));
    QCOMPARE(plainTip.grab().toImage().pixelColor(80, 24).alpha(), 255);
    plainTip.hide();
}

void PopupBlurShadowTest::testNullWidgetAndNonTranslucentPopupsStayOpaque()
{
    setGlassConfig(QString());
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);

    const char *files[] = {"PlasmaFusionDark.colors", "PlasmaFusionLight.colors"};
    for (const char *file : files) {
        const QPalette pal = loadSchemePalette(QString::fromLatin1(file));
        QStyleOption opt;
        opt.palette = pal;

        // widget == nullptr (Chrome libqt6_shim.so, LibreOffice kf6/qt6, QQC2): must stay opaque 1.0
        // with blur disabled even when Glass=Full.
        const PlasmaFusion::PopupTokens nullMenuTokens = PlasmaFusion::PopupHelper::resolveTokens(&opt, nullptr, pfStyle->config(), false);
        QVERIFY2(nullMenuTokens.solid, file);
        QVERIFY2(!nullMenuTokens.shouldBlur, file);
        QCOMPARE(nullMenuTokens.background.alpha(), 255);

        const PlasmaFusion::PopupTokens nullTipTokens = PlasmaFusion::PopupHelper::resolveTokens(&opt, nullptr, pfStyle->config(), true);
        QVERIFY2(nullTipTokens.solid, file);
        QVERIFY2(!nullTipTokens.shouldBlur, file);
        QCOMPARE(nullTipTokens.background.alpha(), 255);

        // Painted PE_PanelMenu and PE_PanelTipLabel with widget == nullptr must have alpha == 255 inside.
        QImage menuImg(120, 48, QImage::Format_ARGB32_Premultiplied);
        menuImg.fill(Qt::transparent);
        {
            QPainter p(&menuImg);
            QStyleOptionFrame panelOpt;
            panelOpt.palette = pal;
            panelOpt.rect = QRect(0, 0, 120, 48);
            pfStyle->drawPrimitive(QStyle::PE_PanelMenu, &panelOpt, &p, nullptr);
        }
        QCOMPARE(menuImg.pixelColor(60, 24).alpha(), 255);

        QImage tipImg(120, 36, QImage::Format_ARGB32_Premultiplied);
        tipImg.fill(Qt::transparent);
        {
            QPainter p(&tipImg);
            QStyleOptionFrame tipOpt;
            tipOpt.palette = pal;
            tipOpt.rect = QRect(0, 0, 120, 36);
            pfStyle->drawPrimitive(QStyle::PE_PanelTipLabel, &tipOpt, &p, nullptr);
        }
        QCOMPARE(tipImg.pixelColor(60, 18).alpha(), 255);

        // Non-translucent QWidget (WA_TranslucentBackground == false) must also resolve opaque.
        QWidget opaqueWidget;
        opaqueWidget.setPalette(pal);
        QVERIFY(!opaqueWidget.testAttribute(Qt::WA_TranslucentBackground));
        const PlasmaFusion::PopupTokens opaqueTokens = PlasmaFusion::PopupHelper::resolveTokens(&opt, &opaqueWidget, pfStyle->config(), false);
        QVERIFY(opaqueTokens.solid);
        QVERIFY(!opaqueTokens.shouldBlur);
        QCOMPARE(opaqueTokens.background.alpha(), 255);
    }
}

void PopupBlurShadowTest::testQssStyledPopupsBypassPopupHelper()
{
    setGlassConfig(QString());
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));

    // 1. Widget-level QSS on QMenu must keep PopupHelper off (no WA_TranslucentBackground, blur, or KWindowShadow).
    {
        QMenu qssMenu;
        qssMenu.setPalette(darkPal);
        qssMenu.setStyleSheet(QStringLiteral("QMenu { background-color: #262626; border: 1px solid #444; border-radius: 4px; }"));
        qssMenu.addAction(QStringLiteral("Scene 1"));
        qssMenu.addAction(QStringLiteral("Scene 2"));
        qssMenu.popup(QPoint(50, 50));
        QApplication::processEvents();

        QVERIFY(!pfStyle->popups()->isRegistered(&qssMenu));
        QVERIFY(!qssMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(!pfStyle->popups()->isBlurEnabled(&qssMenu));
        QVERIFY(pfStyle->popups()->shadowFor(&qssMenu) == nullptr);
        if (QWindow *win = qssMenu.windowHandle()) {
            QCOMPARE(win->findChildren<KWindowShadow *>().size(), 0);
        }
        qssMenu.hide();
    }

    // 2. Widget-level QSS on QComboBox must leave container and viewport completely untouched.
    {
        QComboBox qssCombo;
        qssCombo.setPalette(darkPal);
        qssCombo.setStyleSheet(QStringLiteral("QComboBox { background-color: #262626; } QComboBox QAbstractItemView { background-color: #202020; }"));
        qssCombo.addItem(QStringLiteral("NVENC"));
        qssCombo.addItem(QStringLiteral("x264"));
        qssCombo.resize(180, 36);
        qssCombo.show();
        qssCombo.showPopup();
        QApplication::processEvents();

        QAbstractItemView *view = qssCombo.view();
        QVERIFY(view != nullptr);
        QWidget *container = view->window();
        QVERIFY(container != nullptr);
        QVERIFY(!pfStyle->popups()->isRegistered(container));
        QVERIFY(!pfStyle->popups()->hasSavedState(container));
        QVERIFY(!container->testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(!pfStyle->popups()->isBlurEnabled(container));
        QVERIFY(pfStyle->popups()->shadowFor(container) == nullptr);
        QVERIFY(view->viewport() != nullptr);
        QVERIFY(!pfStyle->popups()->hasSavedState(view));
        QVERIFY(!pfStyle->popups()->hasSavedState(view->viewport()));
        QVERIFY(!view->viewport()->testAttribute(Qt::WA_NoSystemBackground));
        QCOMPARE(view->viewport()->palette().color(QPalette::Base).alpha(), 255);
        QCOMPARE(view->viewport()->palette().color(QPalette::Window).alpha(), 255);
        QCOMPARE(container->grab().toImage().pixelColor(0, 0).alpha(), 255);
        if (QWindow *win = container->windowHandle()) {
            QCOMPARE(win->findChildren<KWindowShadow *>().size(), 0);
        }
        qssCombo.hidePopup();
        qssCombo.hide();
    }

    // 3. Application-wide QSS (like OBS Studio Yami / themed qBittorrent / KeePassXC) targeting
    // QWidget/QMenu/QComboBox must protect popups, while unrelated qApp QSS (e.g. QStatusBar)
    // must keep normal KDE popup translucency/blur/shadow intact.
    {
        const auto resetAppSheet = qScopeGuard([]() {
            qApp->setStyleSheet(QString());
            QApplication::processEvents();
        });
        qApp->setStyleSheet(QStringLiteral("QWidget { color: #eee; } QMenu { background: #1e1e1e; } QComboBox { background: #1e1e1e; }"));
        QApplication::processEvents();

        QMenu appQssMenu;
        appQssMenu.setPalette(darkPal);
        appQssMenu.addAction(QStringLiteral("Settings"));
        appQssMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&appQssMenu));
        QVERIFY(!appQssMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&appQssMenu) == nullptr);
        appQssMenu.hide();

        QComboBox appQssCombo;
        appQssCombo.setPalette(darkPal);
        appQssCombo.addItem(QStringLiteral("One"));
        appQssCombo.addItem(QStringLiteral("Two"));
        appQssCombo.show();
        appQssCombo.showPopup();
        QApplication::processEvents();
        QWidget *appComboContainer = appQssCombo.view()->window();
        QVERIFY(!pfStyle->popups()->isRegistered(appComboContainer));
        QVERIFY(!pfStyle->popups()->hasSavedState(appComboContainer));
        QVERIFY(!pfStyle->popups()->hasSavedState(appQssCombo.view()->viewport()));
        QVERIFY(!appComboContainer->testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(appQssCombo.view()->viewport()->autoFillBackground());
        QCOMPARE(appQssCombo.view()->viewport()->palette().color(QPalette::Base).alpha(), 255);
        appQssCombo.hidePopup();
        appQssCombo.hide();

        // Unrelated app stylesheet (QStatusBar only) must NOT disable Plasma Fusion popups.
        qApp->setStyleSheet(QStringLiteral("/* QMenu comment must be ignored */ QStatusBar::item { border: 0px; }"));
        QApplication::processEvents();

        QMenu normalMenu;
        normalMenu.setPalette(darkPal);
        normalMenu.addAction(QStringLiteral("Open"));
        normalMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&normalMenu));
        QVERIFY(normalMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&normalMenu) != nullptr);
        normalMenu.hide();

        // Object-name-qualified QSS (QMenu#special / QComboBox#special) must bypass only matching widgets
        // while keeping unrelated popups managed by PopupHelper.
        qApp->setStyleSheet(
            QStringLiteral("QMenu#special { background: red; } QMenu#special::item { color: white; } "
                           "QPushButton#normal { color: blue; } QComboBox#specialCombo { background: red; }"));
        QApplication::processEvents();

        QMenu specialMenu;
        specialMenu.setObjectName(QStringLiteral("special"));
        specialMenu.setPalette(darkPal);
        specialMenu.addAction(QStringLiteral("Custom"));
        specialMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&specialMenu));
        QVERIFY(!specialMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&specialMenu) == nullptr);
        specialMenu.hide();

        QMenu unaffectedMenu;
        unaffectedMenu.setObjectName(QStringLiteral("normal"));
        unaffectedMenu.setPalette(darkPal);
        unaffectedMenu.addAction(QStringLiteral("Standard"));
        unaffectedMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&unaffectedMenu));
        QVERIFY(unaffectedMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&unaffectedMenu) != nullptr);
        unaffectedMenu.hide();

        QComboBox specialCombo;
        specialCombo.setObjectName(QStringLiteral("specialCombo"));
        specialCombo.setPalette(darkPal);
        specialCombo.addItem(QStringLiteral("A"));
        specialCombo.show();
        specialCombo.showPopup();
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(specialCombo.view()->window()));
        specialCombo.hidePopup();
        specialCombo.hide();

        QComboBox unaffectedCombo;
        unaffectedCombo.setObjectName(QStringLiteral("normalCombo"));
        unaffectedCombo.setPalette(darkPal);
        unaffectedCombo.addItem(QStringLiteral("A"));
        unaffectedCombo.show();
        unaffectedCombo.showPopup();
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(unaffectedCombo.view()->window()));
        unaffectedCombo.hidePopup();
        unaffectedCombo.hide();

        // Attribute-qualified QSS (QMenu[customPopup="true"], ~=, |=, and QComboBox[customCombo="true"])
        // must bypass only widgets whose properties satisfy every attribute restriction.
        qApp->setStyleSheet(
            QStringLiteral("QMenu[customPopup=\"true\"] { background: red; } "
                           "QMenu[tags~=\"themed\"] { background: red; } "
                           "QMenu[regionTag|=\"en\"] { background: red; } "
                           "QComboBox[customCombo=\"true\"] { background: red; }"));
        QApplication::processEvents();

        QMenu matchingAttrMenu;
        matchingAttrMenu.setProperty("customPopup", true);
        matchingAttrMenu.setPalette(darkPal);
        matchingAttrMenu.addAction(QStringLiteral("Matched"));
        matchingAttrMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&matchingAttrMenu));
        QVERIFY(!matchingAttrMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&matchingAttrMenu) == nullptr);
        matchingAttrMenu.hide();

        QMenu matchingWordAttrMenu;
        matchingWordAttrMenu.setProperty("tags", QStringLiteral("compact themed"));
        matchingWordAttrMenu.setPalette(darkPal);
        matchingWordAttrMenu.addAction(QStringLiteral("Tagged"));
        matchingWordAttrMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&matchingWordAttrMenu));
        matchingWordAttrMenu.hide();

        QMenu matchingDashAttrMenu;
        matchingDashAttrMenu.setProperty("regionTag", QStringLiteral("en-US"));
        matchingDashAttrMenu.setPalette(darkPal);
        matchingDashAttrMenu.addAction(QStringLiteral("Locale"));
        matchingDashAttrMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&matchingDashAttrMenu));
        matchingDashAttrMenu.hide();

        QMenu unaffectedAttrMenu;
        unaffectedAttrMenu.setPalette(darkPal);
        unaffectedAttrMenu.addAction(QStringLiteral("Default"));
        unaffectedAttrMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&unaffectedAttrMenu));
        QVERIFY(unaffectedAttrMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&unaffectedAttrMenu) != nullptr);
        unaffectedAttrMenu.hide();

        QMenu falseAttrMenu;
        falseAttrMenu.setProperty("customPopup", false);
        falseAttrMenu.setProperty("tags", QStringLiteral("compact plain"));
        falseAttrMenu.setProperty("regionTag", QStringLiteral("fr-FR"));
        falseAttrMenu.setPalette(darkPal);
        falseAttrMenu.addAction(QStringLiteral("FalseProp"));
        falseAttrMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&falseAttrMenu));
        QVERIFY(falseAttrMenu.testAttribute(Qt::WA_TranslucentBackground));
        falseAttrMenu.hide();

        QComboBox matchingAttrCombo;
        matchingAttrCombo.setProperty("customCombo", true);
        matchingAttrCombo.setPalette(darkPal);
        matchingAttrCombo.addItem(QStringLiteral("A"));
        matchingAttrCombo.show();
        matchingAttrCombo.showPopup();
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(matchingAttrCombo.view()->window()));
        matchingAttrCombo.hidePopup();
        matchingAttrCombo.hide();

        QComboBox unaffectedAttrCombo;
        unaffectedAttrCombo.setPalette(darkPal);
        unaffectedAttrCombo.addItem(QStringLiteral("A"));
        unaffectedAttrCombo.show();
        unaffectedAttrCombo.showPopup();
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(unaffectedAttrCombo.view()->window()));
        unaffectedAttrCombo.hidePopup();
        unaffectedAttrCombo.hide();

        // Ancestor/parent combinators (descendant whitespace and direct child '>') must match
        // the popup's parent hierarchy before bypassing PopupHelper.
        qApp->setStyleSheet(
            QStringLiteral("QWidget#specialHost QMenu { background: red; } "
                           "QWidget#directHost > QMenu { background: red; }"));
        QApplication::processEvents();

        QWidget specialHost;
        specialHost.setObjectName(QStringLiteral("specialHost"));
        QWidget specialChild(&specialHost);
        QMenu hostedMenu(&specialChild);
        hostedMenu.setPalette(darkPal);
        hostedMenu.addAction(QStringLiteral("Hosted"));
        hostedMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&hostedMenu));
        QVERIFY(!hostedMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&hostedMenu) == nullptr);
        hostedMenu.hide();

        QWidget directHost;
        directHost.setObjectName(QStringLiteral("directHost"));
        QMenu directMenu(&directHost);
        directMenu.setPalette(darkPal);
        directMenu.addAction(QStringLiteral("Direct"));
        directMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&directMenu));
        directMenu.hide();

        QWidget directWrapper(&directHost);
        QMenu grandchildMenu(&directWrapper);
        grandchildMenu.setPalette(darkPal);
        grandchildMenu.addAction(QStringLiteral("Grandchild"));
        grandchildMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&grandchildMenu));
        QVERIFY(grandchildMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&grandchildMenu) != nullptr);
        grandchildMenu.hide();

        QWidget otherHost;
        otherHost.setObjectName(QStringLiteral("otherHost"));
        QMenu outsideMenu(&otherHost);
        outsideMenu.setPalette(darkPal);
        outsideMenu.addAction(QStringLiteral("Outside"));
        outsideMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&outsideMenu));
        QVERIFY(outsideMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&outsideMenu) != nullptr);
        outsideMenu.hide();

        QMenu unparentedMenu;
        unparentedMenu.setPalette(darkPal);
        unparentedMenu.addAction(QStringLiteral("Unparented"));
        unparentedMenu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&unparentedMenu));
        QVERIFY(unparentedMenu.testAttribute(Qt::WA_TranslucentBackground));
        unparentedMenu.hide();

        qApp->setStyleSheet(QString());
        QApplication::processEvents();
    }

    // 4. Applying QSS at runtime to an already-registered QMenu must cleanly unregister and restore it.
    {
        QMenu runtimeQssMenu;
        runtimeQssMenu.setPalette(darkPal);
        runtimeQssMenu.addAction(QStringLiteral("Runtime QSS"));
        runtimeQssMenu.popup(QPoint(70, 70));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&runtimeQssMenu));
        QVERIFY(runtimeQssMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&runtimeQssMenu) != nullptr);

        runtimeQssMenu.setStyleSheet(QStringLiteral("QMenu { background-color: #262626; }"));
        QApplication::processEvents();
        QVERIFY(!pfStyle->popups()->isRegistered(&runtimeQssMenu));
        QVERIFY(!runtimeQssMenu.testAttribute(Qt::WA_TranslucentBackground));
        QVERIFY(pfStyle->popups()->shadowFor(&runtimeQssMenu) == nullptr);
        runtimeQssMenu.hide();
    }
}

void PopupBlurShadowTest::testMenuSectionAndShortcutMutedText()
{
    setGlassConfig(QStringLiteral("Solid"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Solid), 3000);

    const struct Case {
        const char *file;
        bool dark;
    } cases[] = {
        {"PlasmaFusionDark.colors", true},
        {"PlasmaFusionLight.colors", false},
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
        const PlasmaFusion::PopupTokens pt = PlasmaFusion::PopupHelper::resolveTokens(&opt, nullptr, pfStyle->config(), false);
        QVERIFY2(pt.mutedText != pt.text, c.file);
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(pt.mutedText, pt.opaqueBg) >= 4.5, c.file);

        // Render menu section header and unselected item with shortcut on opaque menu bg.
        QImage secImg(220, 32, QImage::Format_ARGB32_Premultiplied);
        secImg.fill(pt.opaqueBg);
        {
            QPainter p(&secImg);
            QStyleOptionMenuItem secOpt;
            secOpt.palette = pal;
            secOpt.rect = QRect(0, 0, 220, 32);
            secOpt.state = QStyle::State_Enabled;
            secOpt.menuItemType = QStyleOptionMenuItem::Separator;
            secOpt.text = QStringLiteral("MMMMMM");
            pfStyle->drawControl(QStyle::CE_MenuItem, &secOpt, &p, nullptr);
        }

        QImage itemImg(260, 32, QImage::Format_ARGB32_Premultiplied);
        itemImg.fill(pt.opaqueBg);
        {
            QPainter p(&itemImg);
            QStyleOptionMenuItem itemOpt;
            itemOpt.palette = pal;
            itemOpt.rect = QRect(0, 0, 260, 32);
            itemOpt.state = QStyle::State_Enabled;
            itemOpt.menuItemType = QStyleOptionMenuItem::Normal;
            itemOpt.text = QStringLiteral("MMMM\tMMMM");
            pfStyle->drawControl(QStyle::CE_MenuItem, &itemOpt, &p, nullptr);
        }

        const int labelPeak = peakTextLuminance(itemImg, QRect(0, 0, 110, 32), c.dark);
        const int shortcutPeak = peakTextLuminance(itemImg, QRect(140, 0, 110, 32), c.dark);
        const int sectionPeak = peakTextLuminance(secImg, QRect(0, 0, 140, 32), c.dark);
        if (c.dark) {
            QVERIFY2(shortcutPeak < labelPeak - 15, qPrintable(QStringLiteral("%1: label=%2 sc=%3").arg(c.file).arg(labelPeak).arg(shortcutPeak)));
            QVERIFY2(sectionPeak < labelPeak - 15, qPrintable(QStringLiteral("%1: label=%2 sec=%3").arg(c.file).arg(labelPeak).arg(sectionPeak)));
        } else {
            QVERIFY2(shortcutPeak > labelPeak + 15, qPrintable(QStringLiteral("%1: label=%2 sc=%3").arg(c.file).arg(labelPeak).arg(shortcutPeak)));
            QVERIFY2(sectionPeak > labelPeak + 15, qPrintable(QStringLiteral("%1: label=%2 sec=%3").arg(c.file).arg(labelPeak).arg(sectionPeak)));
        }
    }

    setGlassConfig(QString());
    QTRY_COMPARE_WITH_TIMEOUT(pfStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full), 3000);
}

void PopupBlurShadowTest::testRuntimeStyleSwitchRestoresPopupAndViewportState()
{
    setGlassConfig(QString());
    const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
    auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
    QVERIFY(pfStyle != nullptr);

    QMenu menu;
    menu.setPalette(darkPal);
    menu.addAction(QStringLiteral("Open"));
    menu.popup(QPoint(50, 50));
    QApplication::processEvents();
    QWindow *menuWin = menu.windowHandle();
    QVERIFY(menuWin != nullptr);

    QComboBox combo;
    combo.setPalette(darkPal);
    combo.addItem(QStringLiteral("One"));
    combo.addItem(QStringLiteral("Two"));
    combo.show();
    combo.showPopup();
    QApplication::processEvents();

    QAbstractItemView *comboView = combo.view();
    QVERIFY(comboView != nullptr);
    QWidget *comboContainer = comboView->window();
    QWidget *viewport = comboView->viewport();
    QVERIFY(comboContainer != nullptr && viewport != nullptr);
    QWindow *comboWin = comboContainer->windowHandle();
    QVERIFY(comboWin != nullptr);

    QVERIFY(menu.testAttribute(Qt::WA_TranslucentBackground));
    QVERIFY(comboContainer->testAttribute(Qt::WA_TranslucentBackground));
    QVERIFY(!viewport->autoFillBackground());
    QCOMPARE(viewport->palette().color(QPalette::Base).alpha(), 0);
    QCOMPARE(viewport->palette().color(QPalette::Window).alpha(), 0);

    // Switch live application style to Fusion; verify complete attribute, palette, blur, and shadow revert.
    QApplication::setStyle(QStringLiteral("Fusion"));
    QApplication::processEvents();

    QVERIFY(!menu.testAttribute(Qt::WA_TranslucentBackground));
    QVERIFY(!menu.testAttribute(Qt::WA_NoSystemBackground));
    QVERIFY(!comboContainer->testAttribute(Qt::WA_TranslucentBackground));
    QVERIFY(!comboContainer->testAttribute(Qt::WA_NoSystemBackground));
    QVERIFY(viewport->autoFillBackground());
    QVERIFY(!viewport->testAttribute(Qt::WA_NoSystemBackground));
    QVERIFY(!viewport->testAttribute(Qt::WA_SetPalette));
    QCOMPARE(viewport->palette().color(QPalette::Base).alpha(), 255);
    QCOMPARE(viewport->palette().color(QPalette::Window).alpha(), 255);
    QCOMPARE(menuWin->findChildren<KWindowShadow *>().size(), 0);
    QCOMPARE(comboWin->findChildren<KWindowShadow *>().size(), 0);
    QCOMPARE(menu.grab().toImage().pixelColor(0, 0).alpha(), 255);

    combo.hidePopup();
    combo.showPopup();
    QApplication::processEvents();
    QCOMPARE(comboContainer->grab().toImage().pixelColor(0, 0).alpha(), 255);
    combo.hidePopup();
    menu.hide();

    // Also verify PlasmaFusion -> Breeze switch when Breeze plugin is installed.
    if (QStyleFactory::keys().contains(QStringLiteral("Breeze"), Qt::CaseInsensitive)) {
        auto *pfAgain = new PlasmaFusion::Style();
        QApplication::setStyle(pfAgain);
        QApplication::processEvents();

        menu.popup(QPoint(50, 50));
        combo.showPopup();
        QApplication::processEvents();
        QVERIFY(pfAgain->popups()->isRegistered(&menu));
        QVERIFY(pfAgain->popups()->isRegistered(comboContainer));

        // Unpolish comboView directly before container to ensure order-independent cleanup.
        pfAgain->unpolish(comboView);
        QVERIFY(viewport->autoFillBackground());
        QVERIFY(!viewport->testAttribute(Qt::WA_SetPalette));
        QCOMPARE(viewport->palette().color(QPalette::Base).alpha(), 255);

        QApplication::setStyle(QStringLiteral("Breeze"));
        QApplication::processEvents();
        QVERIFY(menuWin->findChild<KWindowShadow *>(QStringLiteral("PlasmaFusionPopupShadow")) == nullptr);
        QVERIFY(comboWin->findChild<KWindowShadow *>(QStringLiteral("PlasmaFusionPopupShadow")) == nullptr);
        QVERIFY(!viewport->testAttribute(Qt::WA_SetPalette));
        QCOMPARE(viewport->palette().color(QPalette::Base).alpha(), 255);
        QCOMPARE(viewport->palette().color(QPalette::Window).alpha(), 255);

        combo.hidePopup();
        menu.hide();
        menu.popup(QPoint(50, 50));
        combo.showPopup();
        QApplication::processEvents();
        QVERIFY(!menu.grab().isNull());
        QVERIFY(!comboContainer->grab().isNull());
        combo.hidePopup();
        menu.hide();
    }

    combo.hide();
    QApplication::setStyle(new PlasmaFusion::Style());
    QApplication::processEvents();
}

void PopupBlurShadowTest::testHiDpiBlurRegionDprEventAndIconSnap()
{
    // 1. Mathematical & scaled-pixel verification of PopupHelper::roundedBlurRegion:
    // EVERY corner of EVERY strip in the region must stay inside radius r at every DPR (1.0x..2.5x).
    const struct RegionCase {
        int w;
        int h;
        int r;
    } regionCases[] = {
        {120, 80, 14},
        {160, 48, 8},
        {28, 28, 14},
        {200, 140, 14},
    };
    const qreal dprs[] = {1.0, 1.25, 1.5, 1.75, 2.0, 2.5};
    for (const auto &rc : regionCases) {
        const QRect bounds(0, 0, rc.w, rc.h);
        const QRegion region = PlasmaFusion::PopupHelper::roundedBlurRegion(bounds, rc.r);
        QVERIFY(!region.isEmpty());
        for (const QRect &strip : region) {
            QVERIFY(bounds.contains(strip));
            const QPointF corners[4] = {
                QPointF(strip.x(), strip.y()),
                QPointF(strip.x() + strip.width(), strip.y()),
                QPointF(strip.x(), strip.y() + strip.height()),
                QPointF(strip.x() + strip.width(), strip.y() + strip.height()),
            };
            for (const QPointF &pt : corners) {
                const bool leftQuad = pt.x() < rc.r;
                const bool rightQuad = pt.x() > rc.w - rc.r;
                const bool topQuad = pt.y() < rc.r;
                const bool botQuad = pt.y() > rc.h - rc.r;
                if ((leftQuad || rightQuad) && (topQuad || botQuad)) {
                    const qreal cx = leftQuad ? rc.r : (rc.w - rc.r);
                    const qreal cy = topQuad ? rc.r : (rc.h - rc.r);
                    const qreal dist = std::hypot(pt.x() - cx, pt.y() - cy);
                    QVERIFY2(dist <= qreal(rc.r) + 1e-9,
                             qPrintable(QStringLiteral("Blur strip (%1,%2 %3x%4) corner (%5,%6) protrudes outside r=%7: dist=%8")
                                            .arg(strip.x())
                                            .arg(strip.y())
                                            .arg(strip.width())
                                            .arg(strip.height())
                                            .arg(pt.x())
                                            .arg(pt.y())
                                            .arg(rc.r)
                                            .arg(dist)));
                }
            }
            for (const qreal dpr : dprs) {
                const qreal sx0 = strip.x() * dpr;
                const qreal sy0 = strip.y() * dpr;
                const qreal sx1 = (strip.x() + strip.width()) * dpr;
                const qreal sy1 = (strip.y() + strip.height()) * dpr;
                const qreal sr = rc.r * dpr;
                const qreal sw = rc.w * dpr;
                const qreal sh = rc.h * dpr;
                const QPointF scaledCorners[4] = {{sx0, sy0}, {sx1, sy0}, {sx0, sy1}, {sx1, sy1}};
                for (const QPointF &pt : scaledCorners) {
                    const bool lq = pt.x() < sr;
                    const bool rq = pt.x() > sw - sr;
                    const bool tq = pt.y() < sr;
                    const bool bq = pt.y() > sh - sr;
                    if ((lq || rq) && (tq || bq)) {
                        const qreal cx = lq ? sr : (sw - sr);
                        const qreal cy = tq ? sr : (sh - sr);
                        const qreal dist = std::hypot(pt.x() - cx, pt.y() - cy);
                        QVERIFY2(dist <= sr + 1e-6,
                                 qPrintable(QStringLiteral("Scaled blur corner protrudes at DPR %1: dist=%2 > %3").arg(dpr).arg(dist).arg(sr)));
                    }
                }
            }
        }
    }

    // 2. QEvent::DevicePixelRatioChange on a registered popup refreshes blur region and schedules a repaint.
    {
        setGlassConfig(QString());
        const QPalette darkPal = loadSchemePalette(QStringLiteral("PlasmaFusionDark.colors"));
        auto *pfStyle = qobject_cast<PlasmaFusion::Style *>(QApplication::style());
        if (!pfStyle) {
            pfStyle = new PlasmaFusion::Style();
            QApplication::setStyle(pfStyle);
        }
        QVERIFY(pfStyle != nullptr);

        QMenu menu;
        menu.setPalette(darkPal);
        menu.addAction(QStringLiteral("HiDPI Popup"));
        menu.popup(QPoint(60, 60));
        QApplication::processEvents();
        QVERIFY(pfStyle->popups()->isRegistered(&menu));
        QVERIFY(pfStyle->popups()->isBlurEnabled(&menu));

        struct PaintWatcher : public QObject {
            int paintCount = 0;
            bool eventFilter(QObject *, QEvent *ev) override
            {
                if (ev->type() == QEvent::Paint) {
                    ++paintCount;
                }
                return false;
            }
        } watcher;
        menu.installEventFilter(&watcher);
        QEvent dprEvent(QEvent::DevicePixelRatioChange);
        QApplication::sendEvent(&menu, &dprEvent);
        QApplication::processEvents();
        QVERIFY2(watcher.paintCount >= 1, "DevicePixelRatioChange on a registered popup must trigger repaint");
        QVERIFY(!pfStyle->popups()->blurRegion(&menu).isEmpty());
        menu.removeEventFilter(&watcher);
        menu.hide();
    }

    // 3. Menu icon origin snapping at 1.5x: crisp 1-physical-pixel alternating red/blue stripes
    // inside a native-DPR icon must blit 1:1 without half-pixel purple blending.
    {
        const QPalette hcPal = loadSchemePalette(QStringLiteral("PlasmaFusionHighContrast.colors"));
        const int iconExtent = QApplication::style()->pixelMetric(QStyle::PM_SmallIconSize, nullptr, nullptr);
        const int physExtent = int(std::lround(iconExtent * 1.5));
        QImage iconImg(physExtent, physExtent, QImage::Format_ARGB32_Premultiplied);
        iconImg.setDevicePixelRatio(1.5);
        for (int y = 0; y < physExtent; ++y) {
            for (int x = 0; x < physExtent; ++x) {
                iconImg.setPixelColor(x, y, (x % 2 == 0) ? QColor(255, 0, 0) : QColor(0, 0, 255));
            }
        }
        const QIcon stripedIcon(QPixmap::fromImage(iconImg));
        const QPixmap probePix = stripedIcon.pixmap(QSize(iconExtent, iconExtent), 1.5);

        QImage canvas(300, 48, QImage::Format_ARGB32_Premultiplied);
        canvas.setDevicePixelRatio(1.5);
        canvas.fill(Qt::black);
        {
            QPainter p(&canvas);
            p.setRenderHint(QPainter::SmoothPixmapTransform, true);
            QStyleOptionMenuItem opt;
            opt.palette = hcPal;
            // Odd logical x=1 shifts iconRect left to an odd logical pixel (n * 1.5 = k + 0.5 dpx without snapping).
            opt.rect = QRect(1, 0, 200, 32);
            opt.state = QStyle::State_Enabled;
            opt.menuItemType = QStyleOptionMenuItem::Normal;
            opt.checkType = QStyleOptionMenuItem::NotCheckable;
            opt.menuHasCheckableItems = false;
            opt.icon = stripedIcon;
            opt.maxIconWidth = iconExtent;
            opt.text = QStringLiteral("Icon Item");
            QApplication::style()->drawControl(QStyle::CE_MenuItem, &opt, &p, nullptr);
        }

        int pureRedCount = 0;
        int pureBlueCount = 0;
        int blendedCount = 0;
        for (int x = 0; x < 120; ++x) {
            const QColor c = canvas.pixelColor(x, 24);
            if (c.red() >= 250 && c.blue() <= 5 && c.green() <= 5) {
                ++pureRedCount;
            } else if (c.blue() >= 250 && c.red() <= 5 && c.green() <= 5) {
                ++pureBlueCount;
            } else if (c.red() > 20 && c.blue() > 20 && c.green() <= 20) {
                ++blendedCount;
            }
        }
        QVERIFY2(pureRedCount == physExtent / 2 && pureBlueCount == physExtent / 2 && blendedCount == 0,
                 qPrintable(QStringLiteral("Menu icon at 1.5x resampled: extent=%1 phys=%2 probe=%3x%4@%5 pureRed=%6 pureBlue=%7 blended=%8")
                                .arg(iconExtent)
                                .arg(physExtent)
                                .arg(probePix.width())
                                .arg(probePix.height())
                                .arg(probePix.devicePixelRatio())
                                .arg(pureRedCount)
                                .arg(pureBlueCount)
                                .arg(blendedCount)));
    }

    // 4. Popup border (PE_FrameMenu) & separator hairline at 1.5x: crisp single physical pixel row.
    {
        const QPalette hcPal = loadSchemePalette(QStringLiteral("PlasmaFusionHighContrast.colors"));
        QImage frameImg(150, 60, QImage::Format_ARGB32_Premultiplied);
        frameImg.setDevicePixelRatio(1.5);
        frameImg.fill(Qt::transparent);
        {
            QPainter p(&frameImg);
            QStyleOptionFrame opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 40);
            QApplication::style()->drawPrimitive(QStyle::PE_FrameMenu, &opt, &p, nullptr);
        }
        QVERIFY2(frameImg.pixelColor(75, 0).alpha() >= 240, qPrintable(frameImg.pixelColor(75, 0).name(QColor::HexArgb)));
        QCOMPARE(frameImg.pixelColor(75, 1).alpha(), 0);

        QImage sepImg(150, 15, QImage::Format_ARGB32_Premultiplied);
        sepImg.setDevicePixelRatio(1.5);
        sepImg.fill(Qt::transparent);
        {
            QPainter p(&sepImg);
            QStyleOptionMenuItem opt;
            opt.palette = hcPal;
            opt.rect = QRect(0, 0, 100, 10);
            opt.menuItemType = QStyleOptionMenuItem::Separator;
            QApplication::style()->drawControl(QStyle::CE_MenuItem, &opt, &p, nullptr);
        }
        int nonZeroRows = 0;
        for (int y = 0; y < 15; ++y) {
            if (sepImg.pixelColor(75, y).alpha() > 0) {
                ++nonZeroRows;
            }
        }
        QCOMPARE(nonZeroRows, 1);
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

    QApplication app(argc, argv);
    PopupBlurShadowTest tc;
    return QTest::qExec(&tc, argc, argv);
}

#include "popup_blur_shadow_test.moc"
