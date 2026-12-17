// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QByteArray>
#include <QImage>
#include <QString>

struct BarcodeResult {
    bool found = false;
    bool isBinary = false;
    bool isUrl = false;
    QString format;
    QString text;
    QString previewText;
    qsizetype byteLength = 0;
};

// Strips ANSI escape sequences, C0/C1 control characters, and Unicode BiDi controls, collapses
// whitespace, and truncates to maxChars for safe plain-text OSD display.
QString sanitizeBarcodePreview(const QString &text, int maxChars = 80);

// Returns true when text starts with http:// or https:// (case-insensitive, after trimming).
bool isHttpUrl(const QString &text);

// Classifies raw barcode bytes into either valid UTF-8 text (with sanitized preview) or a binary
// payload report that must never be written to the clipboard.
BarcodeResult classifyBarcodePayload(const QByteArray &rawBytes, const QString &format, bool hintBinary = false);

// Formats a safe plain-text Plasma OSD message for a decoded (or absent) barcode result.
// URLs are explicitly noted as not opened; binary payloads report format and byte length only.
QString formatBarcodeOsdMessage(const BarcodeResult &result);

// Decodes the first valid QR code or barcode in image using ZXing (when compiled with
// PF_HAVE_ZXING) or zbarimg --quiet --raw fallback. Safe to run off the GUI thread.
// Never opens URLs or URIs.
BarcodeResult decodeBarcode(const QImage &image);
