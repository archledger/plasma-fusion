// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "textdecode.h"

#include <QFile>
#include <QStringDecoder>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>

namespace
{
enum class OpenRegularStatus {
    Ok,
    NotRegular,
    Failed,
};

OpenRegularStatus openRegularFileReadOnly(const QString &path, QFile &file)
{
    const QByteArray encodedPath = QFile::encodeName(path);
    const int fd = ::open(encodedPath.constData(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        return OpenRegularStatus::Failed;
    }
    struct stat st{};
    if (::fstat(fd, &st) != 0) {
        ::close(fd);
        return OpenRegularStatus::Failed;
    }
    if (!S_ISREG(st.st_mode)) {
        ::close(fd);
        return OpenRegularStatus::NotRegular;
    }
    const int flags = ::fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)::fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
    }
    if (!file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
        ::close(fd);
        return OpenRegularStatus::Failed;
    }
    return OpenRegularStatus::Ok;
}

unsigned char byteAt(QByteArrayView data, qsizetype index)
{
    return static_cast<unsigned char>(data.at(index));
}

QStringDecoder::Encoding toQtEncoding(TextEncoding encoding)
{
    switch (encoding) {
    case TextEncoding::Utf8:
        return QStringDecoder::Utf8;
    case TextEncoding::Utf16LE:
        return QStringDecoder::Utf16LE;
    case TextEncoding::Utf16BE:
        return QStringDecoder::Utf16BE;
    case TextEncoding::Utf32LE:
        return QStringDecoder::Utf32LE;
    case TextEncoding::Utf32BE:
        return QStringDecoder::Utf32BE;
    }
    return QStringDecoder::Utf8;
}
}

TextBomInfo detectTextBom(QByteArrayView data)
{
    // Check 4-byte UTF-32 BOMs before 2-byte UTF-16LE (FF FE 00 00 shares FF FE prefix).
    if (data.size() >= 4) {
        if (byteAt(data, 0) == 0xFF && byteAt(data, 1) == 0xFE && byteAt(data, 2) == 0x00 && byteAt(data, 3) == 0x00) {
            return {TextEncoding::Utf32LE, 4};
        }
        if (byteAt(data, 0) == 0x00 && byteAt(data, 1) == 0x00 && byteAt(data, 2) == 0xFE && byteAt(data, 3) == 0xFF) {
            return {TextEncoding::Utf32BE, 4};
        }
    }
    if (data.size() >= 3 && byteAt(data, 0) == 0xEF && byteAt(data, 1) == 0xBB && byteAt(data, 2) == 0xBF) {
        return {TextEncoding::Utf8, 3};
    }
    if (data.size() >= 2) {
        if (byteAt(data, 0) == 0xFF && byteAt(data, 1) == 0xFE) {
            return {TextEncoding::Utf16LE, 2};
        }
        if (byteAt(data, 0) == 0xFE && byteAt(data, 1) == 0xFF) {
            return {TextEncoding::Utf16BE, 2};
        }
    }
    return {TextEncoding::Utf8, 0};
}

bool looksBinaryBytes(QByteArrayView sample)
{
    const QByteArrayView probe = sample.first(std::min(sample.size(), BinaryProbeBytes));
    const TextBomInfo bom = detectTextBom(probe);
    const QByteArrayView body = probe.sliced(bom.bomLength);

    switch (bom.encoding) {
    case TextEncoding::Utf8:
        return body.contains('\0');
    case TextEncoding::Utf16LE:
    case TextEncoding::Utf16BE:
        for (qsizetype i = 0; i + 1 < body.size(); i += 2) {
            if (body.at(i) == '\0' && body.at(i + 1) == '\0') {
                return true;
            }
        }
        return false;
    case TextEncoding::Utf32LE:
    case TextEncoding::Utf32BE:
        for (qsizetype i = 0; i + 3 < body.size(); i += 4) {
            if (body.at(i) == '\0' && body.at(i + 1) == '\0' && body.at(i + 2) == '\0' && body.at(i + 3) == '\0') {
                return true;
            }
        }
        return false;
    }
    return false;
}

bool looksBinaryFile(const QString &path)
{
    QFile file;
    const OpenRegularStatus status = openRegularFileReadOnly(path, file);
    if (status == OpenRegularStatus::NotRegular) {
        return true;
    }
    if (status != OpenRegularStatus::Ok) {
        return false;
    }
    const QByteArray sample = file.read(BinaryProbeBytes);
    return looksBinaryBytes(sample);
}

bool hasUnicodeTextBomFile(const QString &path)
{
    QFile file;
    if (openRegularFileReadOnly(path, file) != OpenRegularStatus::Ok) {
        return false;
    }
    const QByteArray header = file.read(4);
    return detectTextBom(header).bomLength > 0;
}

QString decodeTextBytes(const QByteArray &raw, bool truncated, bool trimToLineBreak)
{
    const TextBomInfo bom = detectTextBom(raw);
    QByteArray payload = raw.mid(bom.bomLength);

    QString text;
    if (bom.encoding == TextEncoding::Utf8) {
        if (truncated && trimToLineBreak) {
            // End at a line break, not inside a line or multi-byte sequence.
            const qsizetype lineEnd = payload.lastIndexOf('\n');
            if (lineEnd > 0) {
                payload.truncate(lineEnd + 1);
            }
        }
        // Stateful: a character the byte limit cut on a single long line stays buffered in the
        // decoder state and is omitted cleanly without triggering an error or Latin-1 fallback.
        QStringDecoder utf8(QStringDecoder::Utf8);
        text = utf8.decode(payload);
        if (utf8.hasError()) {
            text = QString::fromLatin1(payload);
        }
    } else {
        QStringDecoder decoder(toQtEncoding(bom.encoding));
        text = decoder.decode(payload);
        if (truncated && trimToLineBreak) {
            const qsizetype lineEnd = text.lastIndexOf(QLatin1Char('\n'));
            if (lineEnd > 0) {
                text.truncate(lineEnd + 1);
            }
        }
    }

    if (text.startsWith(QChar(0xFEFF))) {
        text.remove(0, 1);
    }
    // Guard downstream rich-text, QML, and CSV consumers against stray NUL bytes past the initial
    // 8 KiB probe window.
    text.remove(QChar(0));
    return text;
}

DecodedText readAndDecodeTextFile(const QString &path, qint64 maxBytes, bool trimToLineBreak)
{
    QFile file;
    if (openRegularFileReadOnly(path, file) != OpenRegularStatus::Ok) {
        return {};
    }
    const qint64 limit = std::max<qint64>(0, maxBytes);
    QByteArray raw = file.read(limit + 1);
    const bool truncated = raw.size() > limit;
    if (truncated) {
        raw.truncate(static_cast<qsizetype>(limit));
    }
    return {decodeTextBytes(raw, truncated, trimToLineBreak), truncated, true};
}
