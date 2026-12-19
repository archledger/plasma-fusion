// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "barcode.h"
#include "colorpicker.h"
#include "ocrlang.h"
#include "pin.h"
#include "qrfixture.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QQuickItem>
#include <QQuickWindow>
#include <QScreen>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>

#include <cmath>

using namespace Qt::StringLiterals;

class FeaturesTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void oklchAndColorFormatting()
    {
        // Red (#ff0000): L=62.8%, C=0.258, H=29.2
        const OklchColor red = srgbToOklch(QColor(255, 0, 0));
        QVERIFY(std::abs(red.l - 0.627955) < 1e-3);
        QVERIFY(std::abs(red.c - 0.257683) < 1e-3);
        QVERIFY(std::abs(red.h - 29.234) < 0.1);
        QCOMPARE(formatColor(QColor(255, 0, 0), ColorFormat::Oklch), u"oklch(62.8% 0.258 29.2)"_s);
        QCOMPARE(formatColor(QColor(255, 0, 0), ColorFormat::Hex), u"#ff0000"_s);
        QCOMPARE(formatColor(QColor(255, 0, 0), ColorFormat::Rgb), u"rgb(255, 0, 0)"_s);

        // Green (#00ff00): L~86.6%, C~0.295, H~142.5
        const OklchColor green = srgbToOklch(QColor(0, 255, 0));
        QVERIFY(std::abs(green.l - 0.86644) < 1e-3);
        QVERIFY(std::abs(green.c - 0.29483) < 1e-3);
        QVERIFY(std::abs(green.h - 142.495) < 0.15);
        QCOMPARE(formatColor(QColor(0, 255, 0), ColorFormat::Oklch), u"oklch(86.6% 0.295 142.5)"_s);

        // Blue (#0000ff): L~45.2%, C~0.313, H~264.1
        const OklchColor blue = srgbToOklch(QColor(0, 0, 255));
        QVERIFY(std::abs(blue.l - 0.45201) < 1e-3);
        QVERIFY(std::abs(blue.c - 0.31321) < 1e-3);
        QVERIFY(std::abs(blue.h - 264.052) < 0.15);
        QCOMPARE(formatColor(QColor(0, 0, 255), ColorFormat::Oklch), u"oklch(45.2% 0.313 264.1)"_s);

        // Achromatic colors must clamp C=0, H=0 with zero hue noise.
        for (const QColor &gray : {QColor(0, 0, 0), QColor(128, 128, 128), QColor(255, 255, 255)}) {
            const OklchColor ok = srgbToOklch(gray);
            QCOMPARE(ok.c, 0.0);
            QCOMPARE(ok.h, 0.0);
        }
        QCOMPARE(formatColor(QColor(255, 255, 255), ColorFormat::Oklch), u"oklch(100.0% 0 0)"_s);
        QCOMPARE(formatColor(QColor(0, 0, 0), ColorFormat::Oklch), u"oklch(0.0% 0 0)"_s);
        QCOMPARE(formatColor(QColor(128, 128, 128), ColorFormat::Oklch), u"oklch(60.0% 0 0)"_s);

        // Format cycling
        QCOMPARE(nextColorFormat(ColorFormat::Oklch), ColorFormat::Hex);
        QCOMPARE(nextColorFormat(ColorFormat::Hex), ColorFormat::Rgb);
        QCOMPARE(nextColorFormat(ColorFormat::Rgb), ColorFormat::Oklch);
    }

    void pixelSamplingAndLoupe()
    {
        // Build 35x20 image where pixel (x, y) encodes (x*7, y*11, 42).
        QImage img(35, 20, QImage::Format_RGB32);
        for (int y = 0; y < img.height(); ++y) {
            for (int x = 0; x < img.width(); ++x) {
                img.setPixelColor(x, y, QColor(x * 7, y * 11, 42));
            }
        }

        // DPR 1.0
        img.setDevicePixelRatio(1.0);
        QCOMPARE(samplePixel(img, QPointF(10.2, 5.9)), QColor(70, 55, 42));
        // Edge clamping (negative and past end)
        QCOMPARE(samplePixel(img, QPointF(-10.0, -5.0)), QColor(0, 0, 42));
        QCOMPARE(samplePixel(img, QPointF(999.0, 999.0)), QColor(34 * 7, 19 * 11, 42));

        // DPR 1.75: logical (10, 6) -> native floor(17.5)=17, floor(10.5)=10
        img.setDevicePixelRatio(1.75);
        QCOMPARE(nativePixelForLogical(img, QPointF(10.0, 6.0)), QPoint(17, 10));
        QCOMPARE(samplePixel(img, QPointF(10.0, 6.0)), QColor(17 * 7, 10 * 11, 42));

        // DPR 2.0: logical (12.4, 7.6) -> native (24, 15)
        img.setDevicePixelRatio(2.0);
        QCOMPARE(nativePixelForLogical(img, QPointF(12.4, 7.6)), QPoint(24, 15));
        QCOMPARE(samplePixel(img, QPointF(12.4, 7.6)), QColor(24 * 7, 15 * 11, 42));

        // 15x15 loupe patch centered on (0, 0) keeps center at (7, 7) with dark edge padding.
        const QImage cornerPatch = extractLoupePatch(img, QPoint(0, 0), 15);
        QCOMPARE(cornerPatch.size(), QSize(15, 15));
        QCOMPARE(cornerPatch.pixelColor(7, 7), QColor(0, 0, 42));
        QCOMPARE(cornerPatch.pixelColor(8, 7), QColor(7, 0, 42));
        QCOMPARE(cornerPatch.pixelColor(0, 0), QColor(0x10, 0x12, 0x18));

        // Exact native/window ratio mapping on fractional HiDPI outputs (2880x1800 @ 1.75x -> 1646x1029).
        QImage hidpi(2880, 1800, QImage::Format_RGB32);
        hidpi.setDevicePixelRatio(1.75);
        hidpi.fill(Qt::black);
        hidpi.setPixelColor(1399, 1798, QColor(0x12, 0x34, 0x56));
        const QSizeF win175(1646.0, 1029.0);
        // floor(1028 * 1800 / 1029) = 1798 (multiplying by 1.75 drifted to 1799).
        QCOMPARE(nativePixelForLogical(hidpi, QPointF(800.0, 1028.0), win175), QPoint(1399, 1798));
        QCOMPARE(samplePixel(hidpi, QPointF(800.0, 1028.0), win175), QColor(0x12, 0x34, 0x56));
        // Round-trip via logicalPosForNativePixel lands back on the exact same native pixel.
        const QPointF roundTrip = logicalPosForNativePixel(hidpi, QPoint(1399, 1798), win175);
        QCOMPARE(nativePixelForLogical(hidpi, roundTrip, win175), QPoint(1399, 1798));

        // 3840x2160 @ 1.75x -> logical window 2194x1234: right edge reaches native pixel 3839.
        QImage uhd(3840, 2160, QImage::Format_RGB32);
        uhd.setDevicePixelRatio(1.75);
        QCOMPARE(nativePixelForLogical(uhd, QPointF(2193.5, 1233.5), QSizeF(2194.0, 1234.0)), QPoint(3839, 2159));
    }

    void barcodeDecodingAndSafety()
    {
        // Control, ANSI CSI, and BiDi stripping in preview sanitization.
        const QString malicious = u"Hi\x1b[31m\u202Eevil\u2066\x07\nworld"_s;
        QCOMPARE(sanitizeBarcodePreview(malicious), u"Hievil world"_s);
        QCOMPARE(sanitizeBarcodePreview(QString(100, u'a'), 20).size(), 20);
        QVERIFY(sanitizeBarcodePreview(QString(100, u'a'), 20).endsWith(u'\u2026'));

        // Binary payload guard: NUL bytes, invalid UTF-8, and trailing incomplete UTF-8 sequences
        // never populate clipboard text, while complete multibyte UTF-8 decodes cleanly.
        const QByteArray nulBytes("abc\0def", 7);
        const BarcodeResult nulRes = classifyBarcodePayload(nulBytes, u"QRCode"_s, false);
        QVERIFY(nulRes.found);
        QVERIFY(nulRes.isBinary);
        QVERIFY(nulRes.text.isEmpty());
        QCOMPARE(nulRes.byteLength, 7);
        QVERIFY(formatBarcodeOsdMessage(nulRes).contains(u"7 bytes"_s));

        const QByteArray badUtf8("\xff\xfe\x80\x81", 4);
        const BarcodeResult badRes = classifyBarcodePayload(badUtf8, u"DataMatrix"_s, false);
        QVERIFY(badRes.found);
        QVERIFY(badRes.isBinary);
        QVERIFY(badRes.text.isEmpty());
        QCOMPARE(badRes.byteLength, 4);
        QVERIFY(formatBarcodeOsdMessage(badRes).contains(u"DataMatrix"_s));

        const QByteArray truncatedUtf8("\x41\xc3", 2);
        const BarcodeResult truncRes = classifyBarcodePayload(truncatedUtf8, u"QRCode"_s, false);
        QVERIFY(truncRes.found);
        QVERIFY(truncRes.isBinary);
        QVERIFY(truncRes.text.isEmpty());
        QCOMPARE(truncRes.byteLength, 2);

        const QByteArray validUtf8("\x41\xc3\xa9", 3);
        const BarcodeResult validRes = classifyBarcodePayload(validUtf8, u"QRCode"_s, false);
        QVERIFY(validRes.found);
        QVERIFY(!validRes.isBinary);
        QCOMPARE(validRes.text, u"A\u00e9"_s);

        // Blank image -> not found.
        QImage blank(120, 120, QImage::Format_RGB32);
        blank.fill(Qt::white);
        const BarcodeResult emptyRes = decodeBarcode(blank);
        QVERIFY(!emptyRes.found);
        QCOMPARE(formatBarcodeOsdMessage(emptyRes), u"No QR code or barcode found"_s);

#ifndef PF_HAVE_ZXING
        if (QStandardPaths::findExecutable(u"zbarimg"_s).isEmpty()) {
            QSKIP("Built without ZXing and zbarimg is not in PATH");
        }
#endif

        // Deterministic synthesized Version 1 QR code: plain text.
        const QImage textQr = copytexttest::makeVersion1QrImage("Plasma Fusion");
        const BarcodeResult textRes = decodeBarcode(textQr);
        QVERIFY2(textRes.found, "Expected synthesized QR code to decode");
        QVERIFY(!textRes.isBinary);
        QVERIFY(!textRes.isUrl);
        QCOMPARE(textRes.text, u"Plasma Fusion"_s);
        QVERIFY(textRes.format.contains(u"QR"_s, Qt::CaseInsensitive) || textRes.format == u"Barcode"_s);
        QVERIFY(formatBarcodeOsdMessage(textRes).contains(u"Plasma Fusion"_s));

        // Deterministic synthesized Version 1 QR code: URL (must NEVER auto-open, OSD warns).
        const QImage urlQr = copytexttest::makeVersion1QrImage("https://kde.org");
        const BarcodeResult urlRes = decodeBarcode(urlQr);
        QVERIFY2(urlRes.found, "Expected synthesized URL QR code to decode");
        QVERIFY(!urlRes.isBinary);
        QVERIFY(urlRes.isUrl);
        QCOMPARE(urlRes.text, u"https://kde.org"_s);
        const QString urlOsd = formatBarcodeOsdMessage(urlRes);
        QVERIFY2(urlOsd.contains(u"(URL not opened)"_s), qPrintable(urlOsd));
        QVERIFY(urlOsd.contains(u"https://kde.org"_s));
    }

    void pinManagerCapsBoundsAndAtomicSave()
    {
        PinManager manager;
        QSignalSpy osdSpy(&manager, &PinManager::osdMessage);

        // 1. Max 8 pins cap: pinning 10 evicts oldest (ids 1 and 2).
        QImage small(40, 30, QImage::Format_ARGB32);
        small.fill(QColor(0x5b, 0x9d, 0xff));
        QList<int> createdIds;
        for (int i = 0; i < 10; ++i) {
            const int id = manager.pin(small, QRectF(10 + i * 5, 10 + i * 5, 40, 30), nullptr);
            QVERIFY(id > 0);
            createdIds.append(id);
        }
        QCOMPARE(manager.pinCount(), PinManager::kMaxPins);
        QCOMPARE(manager.pinIds(), createdIds.mid(2));

        // 2. Drag delta accumulation and screen bounds clamping.
        const int activeId = createdIds.last();
        const QMargins startMargins = manager.pinMargins(activeId);
        // Sub-pixel deltas accumulate without moving until crossing 1 px.
        manager.movePin(activeId, 0.4, 0.0);
        QCOMPARE(manager.pinMargins(activeId).left(), startMargins.left());
        manager.movePin(activeId, 0.4, 0.0);
        QCOMPARE(manager.pinMargins(activeId).left(), startMargins.left());
        manager.movePin(activeId, 0.4, 0.0);
        QCOMPARE(manager.pinMargins(activeId).left(), startMargins.left() + 1);
        manager.resetDragAccum(activeId);
        // Clamp to 0 on negative overflow and to screen edge on huge positive overflow.
        manager.movePin(activeId, -99999, -99999);
        QCOMPARE(manager.pinMargins(activeId), QMargins(0, 0, 0, 0));
        manager.movePin(activeId, 99999, 99999);
        QVERIFY(manager.pinMargins(activeId).left() >= 0);
        QVERIFY(manager.pinMargins(activeId).top() >= 0);

        // Shrinking screen geometry immediately clamps existing pins within the smaller screen,
        // and resetZoom/movePin keep the pin bounded inside the shrunk dimensions.
        if (QScreen *primary = QGuiApplication::primaryScreen()) {
            const int shrinkId = manager.pin(small, QRectF(500, 300, 200, 150), primary);
            QVERIFY(shrinkId > 0);
            manager.updateScreenGeometry(primary, QRect(0, 0, 160, 120));
            QVERIFY(manager.pinSize(shrinkId).width() <= 160);
            QVERIFY(manager.pinSize(shrinkId).height() <= 120);
            QVERIFY(manager.pinMargins(shrinkId).left() + manager.pinSize(shrinkId).width() <= 160);
            QVERIFY(manager.pinMargins(shrinkId).top() + manager.pinSize(shrinkId).height() <= 120);
            manager.resetZoom(shrinkId);
            QVERIFY(manager.pinSize(shrinkId).width() <= 160);
            QVERIFY(manager.pinSize(shrinkId).height() <= 120);
            manager.movePin(shrinkId, 500, 500);
            QVERIFY(manager.pinMargins(shrinkId).left() + manager.pinSize(shrinkId).width() <= 160);
            QVERIFY(manager.pinMargins(shrinkId).top() + manager.pinSize(shrinkId).height() <= 120);
            manager.closePin(shrinkId);
        }

        // 3. Zoom clamping 0.25x .. 4.0x and resetZoom.
        manager.zoomPin(activeId, 0.01);
        QVERIFY(manager.pinZoom(activeId) >= PinManager::kMinZoom - 1e-6);
        manager.zoomPin(activeId, 100.0);
        QVERIFY(manager.pinZoom(activeId) <= PinManager::kMaxZoom + 1e-6);
        manager.resetZoom(activeId);
        QCOMPARE(manager.pinZoom(activeId), 1.0);

        // 4. Opacity clamping 0.30 .. 1.00 (step 0.10) and wrap on cycleOpacity.
        manager.adjustOpacity(activeId, -5.0);
        QCOMPARE(manager.pinOpacity(activeId), PinManager::kMinOpacity);
        manager.cycleOpacity(activeId);
        QCOMPARE(manager.pinOpacity(activeId), PinManager::kMaxOpacity);
        manager.adjustOpacity(activeId, -0.10);
        QVERIFY(std::abs(manager.pinOpacity(activeId) - 0.90) < 1e-6);
        manager.adjustOpacity(activeId, 5.0);
        QCOMPARE(manager.pinOpacity(activeId), PinManager::kMaxOpacity);

        // 5. Atomic PNG save with collision-safe suffixes.
        QTemporaryDir saveDir;
        QVERIFY(saveDir.isValid());
        const QDateTime fixedTime(QDate(2026, 12, 17), QTime(8, 30, 45));
        const QString p0 = savePinImageAtomic(small, saveDir.path(), fixedTime);
        const QString p1 = savePinImageAtomic(small, saveDir.path(), fixedTime);
        const QString p2 = savePinImageAtomic(small, saveDir.path(), fixedTime);
        QVERIFY(p0.endsWith(u"/plasma-fusion-pin-20261217-083045.png"_s));
        QVERIFY(p1.endsWith(u"/plasma-fusion-pin-20261217-083045-1.png"_s));
        QVERIFY(p2.endsWith(u"/plasma-fusion-pin-20261217-083045-2.png"_s));
        QVERIFY(QFileInfo::exists(p0) && QFileInfo::exists(p1) && QFileInfo::exists(p2));
        QCOMPARE(QImage(p0).size(), QSize(40, 30));

        // savePin emits "Screenshot saved" OSD.
        osdSpy.clear();
        const QString savedViaSlot = manager.savePin(activeId, saveDir.path());
        QVERIFY(!savedViaSlot.isEmpty());
        QVERIFY(QFileInfo::exists(savedViaSlot));
        QCOMPARE(osdSpy.size(), 1);
        QCOMPARE(osdSpy.at(0).at(1).toString(), u"Screenshot saved"_s);

        // 6. 96 MiB total memory cap & oversized single crop refusal.
        manager.closeAllPins();
        QCOMPARE(manager.pinCount(), 0);
        QCOMPARE(manager.totalBytes(), 0);

        // ~36 MiB each (3000 x 3000 ARGB32 = 36,000,000 bytes): 3 would exceed 96 MiB, so 3rd evicts 1st.
        QImage big(3000, 3000, QImage::Format_ARGB32);
        big.fill(Qt::black);
        const int b1 = manager.pin(big, QRectF(0, 0, 100, 100), nullptr);
        const int b2 = manager.pin(big, QRectF(10, 10, 100, 100), nullptr);
        QVERIFY(b1 > 0 && b2 > 0);
        QCOMPARE(manager.pinCount(), 2);
        const int b3 = manager.pin(big, QRectF(20, 20, 100, 100), nullptr);
        QVERIFY(b3 > 0);
        QCOMPARE(manager.pinCount(), 2);
        QCOMPARE(manager.pinIds(), (QList<int>{b2, b3}));
        QVERIFY(manager.totalBytes() <= PinManager::kMaxTotalBytes);

        // Oversized single crop > 96 MiB (5200 x 5000 ARGB32 = 104,000,000 bytes) is refused with OSD.
        osdSpy.clear();
        QImage huge(5200, 5000, QImage::Format_ARGB32);
        huge.fill(Qt::black);
        QCOMPARE(manager.pin(huge, QRectF(0, 0, 100, 100), nullptr), -1);
        QCOMPARE(osdSpy.size(), 1);
        QCOMPARE(osdSpy.at(0).at(1).toString(), u"Screenshot too large to pin"_s);
        manager.closeAllPins();
    }

    void ocrLanguageStoreAndSpectacleRc()
    {
        // Parsing tesseract --list-langs output (including script/<Name> models).
        const QByteArray sampleOut = "List of available languages in \"/usr/share/tessdata/\" (6):\n\neng\nosd\ndeu\nfra\neng\nscript/Latin\nspa\n";
        QCOMPARE(parseTesseractLanguages(sampleOut), (QStringList{u"eng"_s, u"deu"_s, u"fra"_s, u"script/Latin"_s, u"spa"_s}));

        // Spec validation (accepts script/<Name>, rejects traversal/leading slash/empty/osd/>4).
        QVERIFY(isValidOcrLangSpec(u"eng"_s));
        QVERIFY(isValidOcrLangSpec(u"deu+eng+fra+chi_sim"_s));
        QVERIFY(isValidOcrLangSpec(u"eng+script/Latin"_s));
        QVERIFY(!isValidOcrLangSpec(u""_s));
        QVERIFY(!isValidOcrLangSpec(u"osd"_s));
        QVERIFY(!isValidOcrLangSpec(u"a+b+c+d+e"_s)); // >4
        QVERIFY(!isValidOcrLangSpec(u"eng;id"_s));
        QVERIFY(!isValidOcrLangSpec(u"eng deu"_s));
        QVERIFY(!isValidOcrLangSpec(u"../eng"_s));
        QVERIFY(!isValidOcrLangSpec(u"script/../eng"_s));
        QVERIFY(!isValidOcrLangSpec(u"/eng"_s));
        QVERIFY(!isValidOcrLangSpec(u"eng/"_s));

        // Isolated XDG_CONFIG_HOME round-trip with spectaclerc.
        QTemporaryDir cfgDir;
        QVERIFY(cfgDir.isValid());
        const QByteArray prevCfg = qgetenv("XDG_CONFIG_HOME");
        qputenv("XDG_CONFIG_HOME", cfgDir.path().toLocal8Bit());
        auto restoreCfg = qScopeGuard([prevCfg] {
            if (prevCfg.isNull()) {
                qunsetenv("XDG_CONFIG_HOME");
            } else {
                qputenv("XDG_CONFIG_HOME", prevCfg);
            }
        });

        OcrLanguageStore store;
        store.loadAvailableLanguages({u"eng"_s, u"deu"_s, u"fra"_s, u"ita"_s, u"spa"_s});
        QCOMPARE(store.selectedLanguages(), QStringList{u"eng"_s});
        QVERIFY(!store.hasExplicitSelection());

        // Cannot deselect the last remaining language.
        QVERIFY(!store.toggleLanguage(u"eng"_s));
        QCOMPARE(store.selectedLanguages(), QStringList{u"eng"_s});

        // Toggle up to 4 languages; 5th is rejected.
        QVERIFY(store.toggleLanguage(u"deu"_s));
        QVERIFY(store.toggleLanguage(u"fra"_s));
        QVERIFY(store.toggleLanguage(u"ita"_s));
        QVERIFY(!store.toggleLanguage(u"spa"_s)); // capped at 4
        QCOMPARE(store.selectedLanguages(), (QStringList{u"eng"_s, u"deu"_s, u"fra"_s, u"ita"_s}));
        QCOMPARE(store.langSpec(), u"eng+deu+fra+ita"_s);
        QVERIFY(store.hasExplicitSelection());

        // Deselect eng -> 3 remain, persisted to spectaclerc.
        QVERIFY(store.toggleLanguage(u"eng"_s));
        QCOMPARE(store.selectedLanguages(), (QStringList{u"deu"_s, u"fra"_s, u"ita"_s}));
        QCOMPARE(OcrLanguageStore::readConfigLanguages(), (QStringList{u"deu"_s, u"fra"_s, u"ita"_s}));

        // Async refresh against a tiny fake tesseract script reloads spectaclerc selection.
        QTemporaryDir binDir;
        QVERIFY(binDir.isValid());
        const QString fakeTess = binDir.filePath(u"fake-tesseract.sh"_s);
        QFile f(fakeTess);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("#!/bin/sh\nprintf 'List of available languages (4):\\neng\\ndeu\\nfra\\nosd\\n'\n");
        f.close();
        QVERIFY(QFile::setPermissions(fakeTess, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));

        OcrLanguageStore reloaded;
        reloaded.setTesseractProgram(fakeTess);
        QSignalSpy changedSpy(&reloaded, &OcrLanguageStore::changed);
        reloaded.refresh();
        QVERIFY(changedSpy.wait(5000));
        QCOMPARE(reloaded.availableLanguages(), (QStringList{u"eng"_s, u"deu"_s, u"fra"_s}));
        // ita is not in fake tesseract's installed list, so intersection keeps deu+fra.
        QCOMPARE(reloaded.selectedLanguages(), (QStringList{u"deu"_s, u"fra"_s}));
        QCOMPARE(reloaded.langSpec(), u"deu+fra"_s);
        QVERIFY(reloaded.hasExplicitSelection());

        // 4-language limit applies AFTER intersecting with installed languages (not before).
        QVERIFY(OcrLanguageStore::writeConfigLanguages({u"eng"_s, u"ita"_s, u"spa"_s, u"por"_s, u"deu"_s, u"script/Latin"_s}));
        OcrLanguageStore fiveCfg;
        fiveCfg.loadAvailableLanguages({u"eng"_s, u"deu"_s, u"script/Latin"_s});
        QCOMPARE(fiveCfg.selectedLanguages(), (QStringList{u"eng"_s, u"deu"_s, u"script/Latin"_s}));
        QCOMPARE(fiveCfg.langSpec(), u"eng+deu+script/Latin"_s);

        // While an async refresh is pending, cached spectaclerc overrides are not forwarded until
        // refresh completes (unless the user explicitly changes selection during the refresh).
        const QString slowTess = binDir.filePath(u"slow-tesseract.sh"_s);
        QFile sf(slowTess);
        QVERIFY(sf.open(QIODevice::WriteOnly));
        sf.write("#!/bin/sh\nsleep 0.3\nprintf 'List of available languages (3):\\neng\\ndeu\\nfra\\n'\n");
        sf.close();
        QVERIFY(QFile::setPermissions(slowTess, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));
        fiveCfg.setTesseractProgram(slowTess);
        QSignalSpy slowSpy(&fiveCfg, &OcrLanguageStore::changed);
        fiveCfg.refresh();
        QVERIFY(!fiveCfg.hasExplicitSelection());
        QVERIFY(slowSpy.wait(5000));
        QVERIFY(fiveCfg.hasExplicitSelection());

        // Save failure leaves in-memory selection unchanged and emits saveFailed().
        // Point XDG_CONFIG_HOME at an existing regular file so KConfig gets ENOTDIR even when tests run as root.
        const QString notADir = cfgDir.filePath(u"not-a-dir"_s);
        QFile blocker(notADir);
        QVERIFY(blocker.open(QIODevice::WriteOnly));
        blocker.write("block");
        blocker.close();
        qputenv("XDG_CONFIG_HOME", notADir.toLocal8Bit());
        OcrLanguageStore roStore;
        roStore.loadAvailableLanguages({u"eng"_s, u"deu"_s});
        QCOMPARE(roStore.selectedLanguages(), QStringList{u"eng"_s});
        QSignalSpy failSpy(&roStore, &OcrLanguageStore::saveFailed);
        QVERIFY(!roStore.setSelectedLanguages({u"deu"_s}));
        QCOMPARE(failSpy.size(), 1);
        QCOMPARE(roStore.selectedLanguages(), QStringList{u"eng"_s});
    }

    void pinWindowOneToOnePixelsWithoutInsetBlur()
    {
        // Build a 60x40 image with alternating 1 px pure red/blue vertical stripes.
        QImage stripes(60, 40, QImage::Format_ARGB32);
        for (int y = 0; y < stripes.height(); ++y) {
            for (int x = 0; x < stripes.width(); ++x) {
                stripes.setPixelColor(x, y, (x % 2 == 0) ? QColor(255, 0, 0) : QColor(0, 0, 255));
            }
        }
        stripes.setDevicePixelRatio(1.0);

        PinManager manager;
        const int id = manager.pin(stripes, QRectF(20, 20, 60, 40), nullptr);
        QVERIFY(id > 0);
        QQuickWindow *win = manager.windowForPin(id);
        QVERIFY(win);
        QVERIFY(QTest::qWaitForWindowExposed(win));

        // 100% zoom must map exact 1:1 physical pixels without shrinking by 1 px inset margins.
        const QImage grab = win->grabWindow();
        QCOMPARE(grab.size(), QSize(60, 40));
        int blended = 0;
        for (int y = 10; y < 30; ++y) {
            for (int x = 10; x < 50; ++x) {
                const QColor c = grab.pixelColor(x, y);
                const bool pureRed = c.red() >= 250 && c.green() <= 5 && c.blue() <= 5;
                const bool pureBlue = c.blue() >= 250 && c.green() <= 5 && c.red() <= 5;
                if (!pureRed && !pureBlue) {
                    ++blended;
                }
            }
        }
        QVERIFY2(blended == 0, qPrintable(u"PinWindow 100% zoom resampled interior 1:1 stripes (blended=%1/800)"_s.arg(blended)));

        const QVariant hairlineVar = win->property("hairline");
        QVERIFY2(hairlineVar.isValid() && hairlineVar.toReal() > 0.0, "PinWindow must expose DPR-snapped hairline property");
    }
};

QTEST_MAIN(FeaturesTest)
#include "featurestest.moc"
