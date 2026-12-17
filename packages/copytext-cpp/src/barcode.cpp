// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "barcode.h"

#include <KLocalizedString>

#include <QRegularExpression>
#include <QStringDecoder>

#ifdef PF_HAVE_ZXING
#include <ZXing/ReadBarcode.h>
#else
#include <QProcess>
#include <QStandardPaths>
#include <QTemporaryDir>
#endif

using namespace Qt::StringLiterals;

namespace
{
bool isBidiControl(char32_t cp)
{
    return cp == 0x061C || cp == 0x200E || cp == 0x200F || (cp >= 0x202A && cp <= 0x202E) || (cp >= 0x2066 && cp <= 0x2069);
}

#ifndef PF_HAVE_ZXING
BarcodeResult decodeWithZbar(const QImage &image)
{
    const QString runtimeDir = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    const QString templatePath = runtimeDir.isEmpty() ? u"plasma-fusion-barcode.XXXXXX"_s : runtimeDir + u"/plasma-fusion-barcode.XXXXXX"_s;
    QTemporaryDir dir(templatePath);
    if (!dir.isValid()) {
        return {};
    }
    const QString filePath = dir.filePath(u"region.png"_s);
    if (!image.save(filePath, "PNG")) {
        return {};
    }
    QProcess proc;
    proc.start(u"zbarimg"_s, {u"--quiet"_s, u"--oneshot"_s, u"--raw"_s, filePath});
    if (!proc.waitForStarted(1500)) {
        return {};
    }
    if (!proc.waitForFinished(4000)) {
        proc.kill();
        proc.waitForFinished(1000);
        return {};
    }
    if (proc.exitStatus() != QProcess::NormalExit || proc.exitCode() != 0) {
        return {};
    }
    // --oneshot --raw emits the exact payload bytes of the first symbol without a trailing newline.
    const QByteArray raw = proc.readAllStandardOutput();
    if (raw.isEmpty()) {
        return {};
    }
    return classifyBarcodePayload(raw, u"Barcode"_s, false);
}
#endif
}

QString sanitizeBarcodePreview(const QString &text, int maxChars)
{
    // Strip ANSI CSI sequences (\x1b[...final) and short ESC sequences before character filtering.
    static const QRegularExpression ansiRe(u"\x1b\\[[0-9;?]*[ -/]*[@-~]|\x1b[@-Z\\\\-_]"_s);
    QString cleaned = text;
    cleaned.remove(ansiRe);

    QString out;
    out.reserve(cleaned.size());
    bool lastWasSpace = true;
    const QList<uint> ucs4 = cleaned.toUcs4();
    for (uint rawCp : ucs4) {
        const char32_t cp = static_cast<char32_t>(rawCp);
        if (cp == U'\r' || cp == U'\n' || cp == U'\t' || cp == U' ') {
            if (!lastWasSpace) {
                out.append(u' ');
                lastWasSpace = true;
            }
            continue;
        }
        // Drop C0 controls, DEL, C1 controls, and Unicode BiDi override/isolate controls.
        if (cp < 0x20 || cp == 0x7F || (cp >= 0x80 && cp <= 0x9F) || isBidiControl(cp)) {
            continue;
        }
        if (cp <= 0xFFFF) {
            out.append(QChar(static_cast<char16_t>(cp)));
        } else {
            out.append(QChar::fromUcs4(cp));
        }
        lastWasSpace = false;
    }
    out = out.trimmed();
    if (maxChars > 1 && out.size() > maxChars) {
        out = out.left(maxChars - 1) + u'\u2026';
    }
    return out;
}

bool isHttpUrl(const QString &text)
{
    const QString trimmed = text.trimmed();
    return trimmed.startsWith(u"http://"_s, Qt::CaseInsensitive) || trimmed.startsWith(u"https://"_s, Qt::CaseInsensitive);
}

BarcodeResult classifyBarcodePayload(const QByteArray &rawBytes, const QString &format, bool hintBinary)
{
    BarcodeResult result;
    result.found = true;
    result.format = format.isEmpty() ? u"Barcode"_s : format;
    result.byteLength = rawBytes.size();

    if (hintBinary || rawBytes.contains('\0')) {
        result.isBinary = true;
        return result;
    }

    QStringDecoder utf8(QStringDecoder::Utf8, QStringConverter::Flag::Stateless);
    const QString decoded = utf8.decode(rawBytes);
    if (utf8.hasError()) {
        result.isBinary = true;
        return result;
    }

    result.text = decoded;
    result.isUrl = isHttpUrl(decoded);
    result.previewText = sanitizeBarcodePreview(decoded);
    return result;
}

QString formatBarcodeOsdMessage(const BarcodeResult &result)
{
    if (!result.found) {
        return i18nc("@info OSD message when no QR code or barcode is found", "No QR code or barcode found");
    }
    if (result.isBinary) {
        return i18nc("@info OSD message for binary barcode payload", "%1 binary data (%2 bytes, not copied)", result.format, result.byteLength);
    }
    if (result.isUrl) {
        if (result.previewText.isEmpty()) {
            return i18nc("@info OSD message when a barcode URL is copied", "%1 copied (URL not opened)", result.format);
        }
        return i18nc("@info OSD message when a barcode URL is copied", "%1 copied (URL not opened): %2", result.format, result.previewText);
    }
    if (result.previewText.isEmpty()) {
        return i18nc("@info OSD message when barcode text is copied", "%1 copied", result.format);
    }
    return i18nc("@info OSD message when barcode text is copied", "%1 copied: %2", result.format, result.previewText);
}

BarcodeResult decodeBarcode(const QImage &image)
{
    if (image.isNull() || image.width() < 8 || image.height() < 8) {
        return {};
    }

#ifdef PF_HAVE_ZXING
    const QImage gray = (image.format() == QImage::Format_Grayscale8) ? image : image.convertToFormat(QImage::Format_Grayscale8);
    if (gray.isNull()) {
        return {};
    }
    try {
        const ZXing::ImageView view(gray.constBits(), gray.width(), gray.height(), ZXing::ImageFormat::Lum, static_cast<int>(gray.bytesPerLine()));
        ZXing::ReaderOptions opts;
        opts.setTryHarder(true);
        opts.setTryRotate(true);
        opts.setTryInvert(true);
        opts.setTextMode(ZXing::TextMode::Plain);
        // Use auto so both ZXing 2.2.x (Results/Result) and 3.2.x (Barcodes/Barcode) compile identically.
        const auto barcodes = ZXing::ReadBarcodes(view, opts);
        for (const auto &barcode : barcodes) {
            if (!barcode.isValid()) {
                continue;
            }
            const QString format = QString::fromStdString(ZXing::ToString(barcode.format()));
            const auto &rawVec = barcode.bytes();
            const QByteArray rawBytes(reinterpret_cast<const char *>(rawVec.data()), static_cast<qsizetype>(rawVec.size()));
            const bool hintBinary = (barcode.contentType() == ZXing::ContentType::Binary);
            if (hintBinary || rawBytes.contains('\0')) {
                return classifyBarcodePayload(rawBytes, format, true);
            }
            // Prefer ZXing's ECI-transcoded UTF-8 text for non-binary symbols while still passing
            // through our strict UTF-8 / URL / BiDi safety classifier.
            const std::string textUtf8 = barcode.text();
            return classifyBarcodePayload(QByteArray(textUtf8.data(), static_cast<qsizetype>(textUtf8.size())), format, false);
        }
    } catch (...) {
        return {};
    }
    return {};
#else
    return decodeWithZbar(image);
#endif
}
