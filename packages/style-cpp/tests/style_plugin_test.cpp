/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "config.h"
#include "style.h"

#include <KConfig>
#include <KConfigGroup>
#include <KSharedConfig>

#include <QApplication>
#include <QByteArrayView>
#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QLibraryInfo>
#include <QPalette>
#include <QProcess>
#include <QProxyStyle>
#include <QSignalSpy>
#include <QStyle>
#include <QStyleFactory>
#include <QStyleOption>
#include <QStyleOptionButton>
#include <QTemporaryDir>
#include <QTest>
#include <QWidget>

#include <memory>

class StylePluginTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase();
    void testPluginDiscoveryAndBaseStyle();
    void testBaseStyleFallbackWithoutBreeze();
    void testStyleConfigGlassAndAnimationWatcher();
    void testDarkLightPolarityFromPalette();
    void testAccentGradientStopsContrast();
};

void StylePluginTest::initTestCase()
{
    const QString pluginPath = QStringLiteral(PF_BUILD_PLUGIN_DIR "/styles/plasmafusionstyle.so");
    QVERIFY2(QFileInfo::exists(pluginPath), qPrintable(QStringLiteral("Missing built plugin: ") + pluginPath));
}

void StylePluginTest::testPluginDiscoveryAndBaseStyle()
{
    const QStringList keys = QStyleFactory::keys();
    QVERIFY2(keys.contains(QStringLiteral("PlasmaFusion"), Qt::CaseInsensitive), qPrintable(keys.join(QLatin1String(", "))));

    std::unique_ptr<QStyle> style(QStyleFactory::create(QStringLiteral("PlasmaFusion")));
    QVERIFY(style != nullptr);
    QCOMPARE(QString::fromLatin1(style->metaObject()->className()), QStringLiteral("PlasmaFusion::Style"));

    auto *proxy = qobject_cast<QProxyStyle *>(style.get());
    QVERIFY(proxy != nullptr);
    QVERIFY(proxy->baseStyle() != nullptr);

    const bool hasBreeze = keys.contains(QStringLiteral("Breeze"), Qt::CaseInsensitive);
    const QString expectedBase = hasBreeze ? QStringLiteral("Breeze") : QStringLiteral("Fusion");
    QCOMPARE(style->property("baseStyleName").toString(), expectedBase);
    QCOMPARE(proxy->baseStyle()->objectName().toLower(), expectedBase.toLower());
}

void StylePluginTest::testBaseStyleFallbackWithoutBreeze()
{
    PlasmaFusion::Style missingBase(QStringLiteral("NonExistentBaseStyleKey"));
    QVERIFY(missingBase.baseStyle() != nullptr);
    QCOMPARE(missingBase.baseStyleName(), QStringLiteral("Fusion"));
    QCOMPARE(missingBase.baseStyle()->objectName().toLower(), QStringLiteral("fusion"));

    PlasmaFusion::Style selfGuard(QStringLiteral("PlasmaFusion"));
    QVERIFY(selfGuard.baseStyle() != nullptr);
    QCOMPARE(selfGuard.baseStyleName(), QStringLiteral("Fusion"));

    // Verify the compiled plasmafusionstyle.so plugin itself falls back to Fusion when Breeze is
    // excluded from Qt's plugin library paths.
    QProcess probe;
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("QT_QPA_PLATFORM"), QStringLiteral("offscreen"));
    env.insert(QStringLiteral("QT_QPA_PLATFORM_PLUGIN_PATH"), QLibraryInfo::path(QLibraryInfo::PluginsPath) + QStringLiteral("/platforms"));
    env.insert(QStringLiteral("QT_PLUGIN_PATH"), QStringLiteral(PF_BUILD_PLUGIN_DIR));
    probe.setProcessEnvironment(env);
    probe.start(QCoreApplication::applicationFilePath(), {QStringLiteral("--probe-plugin-fallback")});
    QVERIFY2(probe.waitForFinished(15000), "Plugin fallback probe timed out");
    QCOMPARE(probe.exitStatus(), QProcess::NormalExit);
    QVERIFY2(probe.exitCode() == 0, probe.readAllStandardError().constData());
}

void StylePluginTest::testStyleConfigGlassAndAnimationWatcher()
{
    KSharedConfig::Ptr fusionRc = KSharedConfig::openConfig(QStringLiteral("plasmafusionrc"), KConfig::NoGlobals);
    KConfigGroup effects(fusionRc, QStringLiteral("Effects"));
    effects.deleteEntry("Glass", KConfig::Notify);
    fusionRc->sync();

    KSharedConfig::Ptr globalsRc = KSharedConfig::openConfig(QStringLiteral("kdeglobals"));
    KConfigGroup kde(globalsRc, QStringLiteral("KDE"));
    kde.deleteEntry("AnimationDurationFactor", KConfig::Notify);
    globalsRc->sync();

    PlasmaFusion::StyleConfig config;
    QCOMPARE(config.glass(), PlasmaFusion::StyleConfig::GlassTier::Full);
    QVERIFY(!config.isSolidGlass());
    QCOMPARE(config.animationFactor(), 1.0);
    QVERIFY(!config.reducedMotion());
    QCOMPARE(config.scaledDuration(150), 150);

    std::unique_ptr<QStyle> pluginStyle(QStyleFactory::create(QStringLiteral("PlasmaFusion")));
    QVERIFY(pluginStyle != nullptr);
    QCOMPARE(pluginStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Full));
    QCOMPARE(pluginStyle->property("animationFactor").toReal(), 1.0);

    QSignalSpy glassSpy(&config, &PlasmaFusion::StyleConfig::glassChanged);
    QSignalSpy animSpy(&config, &PlasmaFusion::StyleConfig::animationFactorChanged);

    effects.writeEntry("Glass", QStringLiteral("Solid"), KConfig::Notify);
    QVERIFY(fusionRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(glassSpy.count(), 1, 3000);
    QCOMPARE(config.glass(), PlasmaFusion::StyleConfig::GlassTier::Solid);
    QVERIFY(config.isSolidGlass());
    QTRY_COMPARE_WITH_TIMEOUT(pluginStyle->property("glassTier").toInt(), int(PlasmaFusion::StyleConfig::GlassTier::Solid), 3000);

    effects.writeEntry("Glass", QStringLiteral("Reduced"), KConfig::Notify);
    QVERIFY(fusionRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(glassSpy.count(), 2, 3000);
    QCOMPARE(config.glass(), PlasmaFusion::StyleConfig::GlassTier::Reduced);
    QVERIFY(!config.isSolidGlass());

    effects.deleteEntry("Glass", KConfig::Notify);
    QVERIFY(fusionRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(glassSpy.count(), 3, 3000);
    QCOMPARE(config.glass(), PlasmaFusion::StyleConfig::GlassTier::Full);

    kde.writeEntry("AnimationDurationFactor", 0.0, KConfig::Notify);
    QVERIFY(globalsRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(animSpy.count(), 1, 3000);
    QCOMPARE(config.animationFactor(), 0.0);
    QVERIFY(config.reducedMotion());
    QCOMPARE(config.scaledDuration(150), 0);
    QTRY_COMPARE_WITH_TIMEOUT(pluginStyle->property("animationFactor").toReal(), 0.0, 3000);

    kde.writeEntry("AnimationDurationFactor", 0.5, KConfig::Notify);
    QVERIFY(globalsRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(animSpy.count(), 2, 3000);
    QCOMPARE(config.animationFactor(), 0.5);
    QVERIFY(!config.reducedMotion());
    QCOMPARE(config.scaledDuration(150), 75);

    kde.deleteEntry("AnimationDurationFactor", KConfig::Notify);
    QVERIFY(globalsRc->sync());
    QTRY_COMPARE_WITH_TIMEOUT(animSpy.count(), 3, 3000);
    QCOMPARE(config.animationFactor(), 1.0);

    QCOMPARE(PlasmaFusion::StyleConfig::parseGlass(QStringLiteral("solid")), PlasmaFusion::StyleConfig::GlassTier::Solid);
    QCOMPARE(PlasmaFusion::StyleConfig::parseGlass(QStringLiteral("Reduced")), PlasmaFusion::StyleConfig::GlassTier::Reduced);
    QCOMPARE(PlasmaFusion::StyleConfig::parseGlass(QStringLiteral("unknown")), PlasmaFusion::StyleConfig::GlassTier::Full);
}

void StylePluginTest::testDarkLightPolarityFromPalette()
{
    QStyleOption darkOption;
    darkOption.palette.setColor(QPalette::Window, QColor(27, 32, 49));
    QVERIFY(PlasmaFusion::StyleConfig::isDarkOption(&darkOption));

    QStyleOption highContrastOption;
    highContrastOption.palette.setColor(QPalette::Window, QColor(0, 0, 0));
    QVERIFY(PlasmaFusion::StyleConfig::isDarkOption(&highContrastOption));

    QStyleOption lightOption;
    lightOption.palette.setColor(QPalette::Window, QColor(255, 255, 255));
    QVERIFY(!PlasmaFusion::StyleConfig::isDarkOption(&lightOption));

    QWidget widget;
    QPalette darkPal = widget.palette();
    darkPal.setColor(QPalette::Window, QColor(34, 40, 64));
    widget.setPalette(darkPal);
    QStyleOptionButton opt;
    opt.initFrom(&widget);
    QVERIFY(PlasmaFusion::StyleConfig::isDarkOption(&opt));

    QPalette lightPal = widget.palette();
    lightPal.setColor(QPalette::Window, QColor(245, 246, 250));
    widget.setPalette(lightPal);
    opt.initFrom(&widget);
    QVERIFY(!PlasmaFusion::StyleConfig::isDarkOption(&opt));

    // Null option safely falls back to application palette without crashing.
    const QPalette originalAppPalette = qApp->palette();
    QPalette appLight = originalAppPalette;
    appLight.setColor(QPalette::Window, QColor(255, 255, 255));
    qApp->setPalette(appLight);
    QVERIFY(!PlasmaFusion::StyleConfig::isDarkOption(nullptr));
    qApp->setPalette(originalAppPalette);
}

void StylePluginTest::testAccentGradientStopsContrast()
{
    // Default Plasma Fusion Sapphire (#2f6fdf) on white text
    const auto sapphire = PlasmaFusion::StyleConfig::accentGradientStops(QColor(47, 111, 223), Qt::white);
    QCOMPARE(sapphire.top, QColor(50, 113, 223));
    QCOMPARE(sapphire.bottom, QColor(40, 100, 204));
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(sapphire.top, Qt::white) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(sapphire.bottom, Qt::white) >= 4.5);

    // Default destructive red (#c93a42) on white text
    const auto destructive = PlasmaFusion::StyleConfig::accentGradientStops(QColor(201, 58, 66), Qt::white);
    QCOMPARE(destructive.top, QColor(211, 66, 74));
    QCOMPARE(destructive.bottom, QColor(186, 48, 56));
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(destructive.top, Qt::white) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(destructive.bottom, Qt::white) >= 4.5);

    // Low-contrast bright custom accents must be clamped so both stops stay >= 4.5:1 against white.
    const QList<QColor> brightAccents = {
        QColor(91, 157, 255),
        QColor(138, 184, 255),
        QColor(255, 210, 63),
        QColor(64, 224, 208),
        QColor(255, 255, 255),
    };
    for (const QColor &accent : brightAccents) {
        const auto stops = PlasmaFusion::StyleConfig::accentGradientStops(accent, Qt::white);
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(stops.top, Qt::white) >= 4.5, qPrintable(accent.name()));
        QVERIFY2(PlasmaFusion::StyleConfig::contrastRatio(stops.bottom, Qt::white) >= 4.5, qPrintable(accent.name()));
    }

    // HighContrast selection (#8ab8ff) with black text and dark accent on black text must also stay >= 4.5:1.
    const auto hc = PlasmaFusion::StyleConfig::accentGradientStops(QColor(138, 184, 255), Qt::black);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(hc.top, Qt::black) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(hc.bottom, Qt::black) >= 4.5);

    const auto darkOnBlack = PlasmaFusion::StyleConfig::accentGradientStops(QColor(17, 34, 68), Qt::black);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(darkOnBlack.top, Qt::black) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(darkOnBlack.bottom, Qt::black) >= 4.5);

    // Light accent (l > 0.85) over mid-gray fg where both poles pass: must keep both stops on the
    // light side without clamping bounds inversion (std::clamp UB) or flipping bottom to near-black.
    const QColor midGrayLightSide(118, 118, 118);
    const auto whiteOnMidGray = PlasmaFusion::StyleConfig::accentGradientStops(Qt::white, midGrayLightSide);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(whiteOnMidGray.top, midGrayLightSide) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(whiteOnMidGray.bottom, midGrayLightSide) >= 4.5);
    QVERIFY(PlasmaFusion::StyleConfig::relativeLuminance(whiteOnMidGray.top) > PlasmaFusion::StyleConfig::relativeLuminance(midGrayLightSide));
    QVERIFY(PlasmaFusion::StyleConfig::relativeLuminance(whiteOnMidGray.bottom) > PlasmaFusion::StyleConfig::relativeLuminance(midGrayLightSide));

    // Dark accent (l < 0.05) over mid-gray fg at minContrast 3.0: must keep both stops on the dark
    // side without clamping bounds inversion (std::clamp UB).
    const QColor midGrayDarkSide(112, 112, 112);
    const auto blackOnMidGray = PlasmaFusion::StyleConfig::accentGradientStops(Qt::black, midGrayDarkSide, 3.0);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(blackOnMidGray.top, midGrayDarkSide) >= 3.0);
    QVERIFY(PlasmaFusion::StyleConfig::contrastRatio(blackOnMidGray.bottom, midGrayDarkSide) >= 3.0);
    QVERIFY(PlasmaFusion::StyleConfig::relativeLuminance(blackOnMidGray.top) < PlasmaFusion::StyleConfig::relativeLuminance(midGrayDarkSide));
    QVERIFY(PlasmaFusion::StyleConfig::relativeLuminance(blackOnMidGray.bottom) < PlasmaFusion::StyleConfig::relativeLuminance(midGrayDarkSide));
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

    if (argc >= 2 && QByteArrayView(argv[1]) == "--probe-plugin-fallback") {
        QCoreApplication::setLibraryPaths({QStringLiteral(PF_BUILD_PLUGIN_DIR)});
        QApplication app(argc, argv);
        const QStringList keys = QStyleFactory::keys();
        if (keys.contains(QStringLiteral("Breeze"), Qt::CaseInsensitive)) {
            qWarning("Expected Breeze to be excluded from isolated libraryPaths, got: %s", qPrintable(keys.join(QLatin1String(", "))));
            return 2;
        }
        std::unique_ptr<QStyle> style(QStyleFactory::create(QStringLiteral("PlasmaFusion")));
        if (!style) {
            qWarning("QStyleFactory::create(\"PlasmaFusion\") returned nullptr");
            return 3;
        }
        auto *proxy = qobject_cast<QProxyStyle *>(style.get());
        if (!proxy || !proxy->baseStyle()) {
            qWarning("PlasmaFusion style has no baseStyle()");
            return 4;
        }
        if (style->property("baseStyleName").toString() != QLatin1String("Fusion")
            || proxy->baseStyle()->objectName().compare(QLatin1String("fusion"), Qt::CaseInsensitive) != 0) {
            qWarning("Expected Fusion fallback, got baseStyleName=%s objectName=%s",
                     qPrintable(style->property("baseStyleName").toString()),
                     qPrintable(proxy->baseStyle()->objectName()));
            return 5;
        }
        return 0;
    }

    QApplication app(argc, argv);
    StylePluginTest tc;
    return QTest::qExec(&tc, argc, argv);
}

#include "style_plugin_test.moc"
