// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "barcode.h"
#include "colorpicker.h"
#include "ocrlang.h"
#include "pin.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

using namespace Qt::StringLiterals;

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
            a ^= 0x1dU; // x^8 + x^4 + x^3 + x^2 + 1 (0x11d)
        }
        b >>= 1U;
    }
    return res;
}

// Deterministic ISO/IEC 18004 Version 1-L (21x21, byte mode, up to 17 bytes) QR image generator
// for offline tests without binary fixtures.
QImage makeVersion1QrImage(const QByteArray &payload, int modulePx = 6, int quietModules = 4)
{
    Q_ASSERT(payload.size() <= 17);
    // 1. Build 19 data codewords (mode 0100, 8-bit count, bytes, terminator, pad 0xEC/0x11).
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
    const int maxDataBits = 19 * 8;
    const int termBits = std::min(4, maxDataBits - static_cast<int>(bits.size()));
    pushBits(0, termBits);
    while (bits.size() % 8 != 0) {
        bits.push_back(false);
    }
    std::vector<uint8_t> codewords;
    codewords.reserve(26);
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

    // 2. Compute 7 Reed-Solomon EC codewords over GF(256).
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

    // 3. Lay out 21x21 module matrix (function patterns + data + mask 0 + format bits).
    constexpr int kSize = 21;
    std::array<std::array<bool, kSize>, kSize> dark{};
    std::array<std::array<bool, kSize>, kSize> reserved{};

    auto setFunction = [&](int r, int c, bool isDark) {
        if (r >= 0 && r < kSize && c >= 0 && c < kSize) {
            dark[r][c] = isDark;
            reserved[r][c] = true;
        }
    };
    auto drawFinder = [&](int top, int left) {
        for (int r = -1; r <= 7; ++r) {
            for (int c = -1; c <= 7; ++c) {
                const bool inBorder = (r >= 0 && r <= 6 && c >= 0 && c <= 6);
                const bool isDark = inBorder && (r == 0 || r == 6 || c == 0 || c == 6 || (r >= 2 && r <= 4 && c >= 2 && c <= 4));
                setFunction(top + r, left + c, isDark);
            }
        }
    };
    drawFinder(0, 0);
    drawFinder(0, 14);
    drawFinder(14, 0);

    for (int i = 8; i <= 12; ++i) {
        setFunction(6, i, (i % 2) == 0);
        setFunction(i, 6, (i % 2) == 0);
    }
    setFunction(13, 8, true); // always-dark module

    // Reserve format information cells.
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

    // Place 26*8 = 208 bits zig-zag upward/downward with mask 0: (r + c) % 2 == 0.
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

    // Write format info for ECC Level L (01) + Mask 0 (000) -> 0x77c4.
    constexpr uint16_t kFormatBits = 0x77c4U;
    auto fmtBit = [](int idx) {
        return ((kFormatBits >> idx) & 1U) != 0;
    };
    const std::array<std::pair<int, int>, 15> copy1{{
        {0, 8},
        {1, 8},
        {2, 8},
        {3, 8},
        {4, 8},
        {5, 8},
        {7, 8},
        {8, 8},
        {8, 7},
        {8, 5},
        {8, 4},
        {8, 3},
        {8, 2},
        {8, 1},
        {8, 0},
    }};
    const std::array<std::pair<int, int>, 15> copy2{{
        {8, 20},
        {8, 19},
        {8, 18},
        {8, 17},
        {8, 16},
        {8, 15},
        {8, 14},
        {8, 13},
        {14, 8},
        {15, 8},
        {16, 8},
        {17, 8},
        {18, 8},
        {19, 8},
        {20, 8},
    }};
    for (int i = 0; i < 15; ++i) {
        dark[copy1[i].first][copy1[i].second] = fmtBit(i);
        dark[copy2[i].first][copy2[i].second] = fmtBit(i);
    }

    // 4. Render onto crisp white background with quiet zone.
    const int dim = (kSize + 2 * quietModules) * modulePx;
    QImage img(dim, dim, QImage::Format_RGB32);
    img.fill(Qt::white);
    for (int r = 0; r < kSize; ++r) {
        for (int c = 0; c < kSize; ++c) {
            if (!dark[r][c]) {
                continue;
            }
            const int x0 = (quietModules + c) * modulePx;
            const int y0 = (quietModules + r) * modulePx;
            for (int dy = 0; dy < modulePx; ++dy) {
                auto *row = reinterpret_cast<QRgb *>(img.scanLine(y0 + dy));
                for (int dx = 0; dx < modulePx; ++dx) {
                    row[x0 + dx] = qRgb(0, 0, 0);
                }
            }
        }
    }
    return img;
}
}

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
    }

    void barcodeDecodingAndSafety()
    {
        // Blank image -> not found.
        QImage blank(120, 120, QImage::Format_RGB32);
        blank.fill(Qt::white);
        const BarcodeResult emptyRes = decodeBarcode(blank);
        QVERIFY(!emptyRes.found);
        QCOMPARE(formatBarcodeOsdMessage(emptyRes), u"No QR code or barcode found"_s);

        // Deterministic synthesized Version 1 QR code: plain text.
        const QImage textQr = makeVersion1QrImage("Plasma Fusion");
        const BarcodeResult textRes = decodeBarcode(textQr);
        QVERIFY2(textRes.found, "Expected synthesized QR code to decode");
        QVERIFY(!textRes.isBinary);
        QVERIFY(!textRes.isUrl);
        QCOMPARE(textRes.text, u"Plasma Fusion"_s);
        QVERIFY(textRes.format.contains(u"QR"_s, Qt::CaseInsensitive) || textRes.format == u"Barcode"_s);
        QVERIFY(formatBarcodeOsdMessage(textRes).contains(u"Plasma Fusion"_s));

        // Deterministic synthesized Version 1 QR code: URL (must NEVER auto-open, OSD warns).
        const QImage urlQr = makeVersion1QrImage("https://kde.org");
        const BarcodeResult urlRes = decodeBarcode(urlQr);
        QVERIFY2(urlRes.found, "Expected synthesized URL QR code to decode");
        QVERIFY(!urlRes.isBinary);
        QVERIFY(urlRes.isUrl);
        QCOMPARE(urlRes.text, u"https://kde.org"_s);
        const QString urlOsd = formatBarcodeOsdMessage(urlRes);
        QVERIFY2(urlOsd.contains(u"(URL not opened)"_s), qPrintable(urlOsd));
        QVERIFY(urlOsd.contains(u"https://kde.org"_s));

        // Control, ANSI CSI, and BiDi stripping in preview sanitization.
        const QString malicious = u"Hi\x1b[31m\u202Eevil\u2066\x07\nworld"_s;
        QCOMPARE(sanitizeBarcodePreview(malicious), u"Hievil world"_s);
        QCOMPARE(sanitizeBarcodePreview(QString(100, u'a'), 20).size(), 20);
        QVERIFY(sanitizeBarcodePreview(QString(100, u'a'), 20).endsWith(u'\u2026'));

        // Binary payload guard: NUL bytes and invalid UTF-8 never populate clipboard text.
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
        // Parsing tesseract --list-langs output.
        const QByteArray sampleOut = "List of available languages in \"/usr/share/tessdata/\" (5):\n\neng\nosd\ndeu\nfra\neng\nspa\n";
        QCOMPARE(parseTesseractLanguages(sampleOut), (QStringList{u"eng"_s, u"deu"_s, u"fra"_s, u"spa"_s}));

        // Spec validation.
        QVERIFY(isValidOcrLangSpec(u"eng"_s));
        QVERIFY(isValidOcrLangSpec(u"deu+eng+fra+chi_sim"_s));
        QVERIFY(!isValidOcrLangSpec(u""_s));
        QVERIFY(!isValidOcrLangSpec(u"osd"_s));
        QVERIFY(!isValidOcrLangSpec(u"a+b+c+d+e"_s)); // >4
        QVERIFY(!isValidOcrLangSpec(u"eng;id"_s));
        QVERIFY(!isValidOcrLangSpec(u"eng deu"_s));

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
    }
};

QTEST_MAIN(FeaturesTest)
#include "featurestest.moc"
