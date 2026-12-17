// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <QByteArray>
#include <QByteArrayView>
#include <QString>

enum class TextEncoding {
    Utf8,
    Utf16LE,
    Utf16BE,
    Utf32LE,
    Utf32BE,
};

struct TextBomInfo {
    TextEncoding encoding = TextEncoding::Utf8;
    qsizetype bomLength = 0;
};

struct DecodedText {
    QString text;
    bool truncated = false;
    bool ok = false;
};

// Bytes inspected for NUL code units when deciding whether a file is binary text.
inline constexpr qsizetype BinaryProbeBytes = 8192;

// Detects a leading UTF-32, UTF-8, or UTF-16 BOM without throwing away the byte order.
TextBomInfo detectTextBom(QByteArrayView data);

// BOM-aware binary probe: inspects UTF-16/UTF-32 code units when a BOM is present so Excel
// UTF-16 CSV/TSV and BOM-prefixed Unicode text files are not rejected for high zero bytes.
bool looksBinaryBytes(QByteArrayView sample);
bool looksBinaryFile(const QString &path);
bool hasUnicodeTextBomFile(const QString &path);

// Decodes UTF-8/UTF-16/UTF-32 with a stateful QStringDecoder and Latin-1 fallback for invalid
// UTF-8, strips any leading BOM, and removes stray NUL code units beyond the initial probe.
QString decodeTextBytes(const QByteArray &raw, bool truncated = false, bool trimToLineBreak = true);

// Reads at most maxBytes from path and decodes it via decodeTextBytes().
DecodedText readAndDecodeTextFile(const QString &path, qint64 maxBytes, bool trimToLineBreak = true);
