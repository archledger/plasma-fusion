// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QColor>
#include <QImage>
#include <QPoint>
#include <QPointF>
#include <QSizeF>
#include <QString>

enum class ColorFormat {
    Oklch,
    Hex,
    Rgb,
};

struct OklchColor {
    double l = 0.0; // lightness in [0, 1]
    double c = 0.0; // chroma >= 0
    double h = 0.0; // hue angle in degrees [0, 360)
};

// Exact CSS Color 4 / Björn Ottosson sRGB -> linear sRGB -> LMS -> OKLab -> OKLCH conversion.
// Achromatic pixels with C < 1e-4 are clamped to C = 0, H = 0 so grays never emit noisy hues.
OklchColor srgbToOklch(const QColor &color);

// Formats a sampled opaque sRGB color as oklch(L% C H), #rrggbb, or rgb(r, g, b).
QString formatColor(const QColor &color, ColorFormat format);

ColorFormat nextColorFormat(ColorFormat format);
ColorFormat parseColorFormat(const QString &name);
QString colorFormatId(ColorFormat format);
QString colorFormatLabel(ColorFormat format);

// Maps logical window coordinates to clamped native pixel coordinates in img. When windowSize is
// valid, uses exact nativeWidth / windowWidth & nativeHeight / windowHeight ratios matching
// Overlay.qml instead of img.devicePixelRatio() alone.
QPoint nativePixelForLogical(const QImage &img, const QPointF &logicalPos, const QSizeF &windowSize = {});

// Inverse of nativePixelForLogical: returns the logical window coordinates of a native pixel center.
QPointF logicalPosForNativePixel(const QImage &img, const QPoint &nativePos, const QSizeF &windowSize = {});

// Samples a native pixel at logical coordinates (using windowSize ratios when provided, else DPR).
QColor samplePixel(const QImage &img, const QPointF &logicalPos, const QSizeF &windowSize = {});

// Samples a native pixel directly, clamped to img bounds.
QColor sampleNativePixel(const QImage &img, const QPoint &nativePos);

// Extracts a crisp square gridSize x gridSize patch centered on centerNative (odd gridSize).
// Out-of-bounds pixels near screen edges are padded with dark background so the center pixel
// stays aligned with the loupe reticle.
QImage extractLoupePatch(const QImage &img, const QPoint &centerNative, int gridSize = 15);
