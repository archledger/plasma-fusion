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
#include <QImage>
#include <QMenu>
#include <QPainter>
#include <QPalette>
#include <QSignalSpy>
#include <QStyle>
#include <QStyleFactory>
#include <QStyleOptionFrame>
#include <QStyleOptionMenuItem>
#include <QTemporaryDir>
#include <QTest>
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
