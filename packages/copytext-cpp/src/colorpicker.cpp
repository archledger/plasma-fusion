// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "colorpicker.h"

#include <algorithm>
#include <cmath>

using namespace Qt::StringLiterals;

namespace
{
constexpr double kPi = 3.14159265358979323846;
constexpr double kAchromaticChromaEpsilon = 1e-4;

double srgbChannelToLinear(double channel)
{
    if (channel <= 0.04045) {
        return channel / 12.92;
    }
    return std::pow((channel + 0.055) / 1.055, 2.4);
}
}

OklchColor srgbToOklch(const QColor &color)
{
    const QColor rgb = color.toRgb();
    const double r = srgbChannelToLinear(rgb.red() / 255.0);
    const double g = srgbChannelToLinear(rgb.green() / 255.0);
    const double b = srgbChannelToLinear(rgb.blue() / 255.0);

    // Linear sRGB -> LMS (Björn Ottosson's OKLab specification / CSS Color 4).
    const double l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
    const double m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
    const double s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;

    const double lRoot = std::cbrt(l);
    const double mRoot = std::cbrt(m);
    const double sRoot = std::cbrt(s);

    const double okL = std::clamp(0.2104542553 * lRoot + 0.7936177850 * mRoot - 0.0040720468 * sRoot, 0.0, 1.0);
    const double okA = 1.9779984951 * lRoot - 2.4285922050 * mRoot + 0.4505937099 * sRoot;
    const double okB = 0.0259040371 * lRoot + 0.7827717662 * mRoot - 0.8086757660 * sRoot;

    const double chroma = std::hypot(okA, okB);
    if (chroma < kAchromaticChromaEpsilon) {
        return OklchColor{okL, 0.0, 0.0};
    }

    double hue = std::atan2(okB, okA) * (180.0 / kPi);
    if (hue < 0.0) {
        hue += 360.0;
    }
    if (hue >= 360.0) {
        hue = 0.0;
    }
    return OklchColor{okL, chroma, hue};
}

QString formatColor(const QColor &color, ColorFormat format)
{
    const QColor rgb = color.toRgb();
    switch (format) {
    case ColorFormat::Oklch: {
        const OklchColor oklch = srgbToOklch(rgb);
        const double lPct = std::clamp(oklch.l * 100.0, 0.0, 100.0);
        if (oklch.c == 0.0) {
            return u"oklch(%1% 0 0)"_s.arg(QString::number(lPct, 'f', 1));
        }
        double hue = oklch.h;
        // Avoid printing 360.0 when hue rounds up from 359.96+.
        if (std::round(hue * 10.0) >= 3600.0) {
            hue = 0.0;
        }
        return u"oklch(%1% %2 %3)"_s.arg(QString::number(lPct, 'f', 1), QString::number(oklch.c, 'f', 3), QString::number(hue, 'f', 1));
    }
    case ColorFormat::Hex:
        return u"#%1%2%3"_s.arg(rgb.red(), 2, 16, u'0').arg(rgb.green(), 2, 16, u'0').arg(rgb.blue(), 2, 16, u'0');
    case ColorFormat::Rgb:
        return u"rgb(%1, %2, %3)"_s.arg(rgb.red()).arg(rgb.green()).arg(rgb.blue());
    }
    return {};
}

ColorFormat nextColorFormat(ColorFormat format)
{
    switch (format) {
    case ColorFormat::Oklch:
        return ColorFormat::Hex;
    case ColorFormat::Hex:
        return ColorFormat::Rgb;
    case ColorFormat::Rgb:
        return ColorFormat::Oklch;
    }
    return ColorFormat::Oklch;
}

ColorFormat parseColorFormat(const QString &name)
{
    const QString lower = name.trimmed().toLower();
    if (lower == u"hex"_s) {
        return ColorFormat::Hex;
    }
    if (lower == u"rgb"_s) {
        return ColorFormat::Rgb;
    }
    return ColorFormat::Oklch;
}

QString colorFormatId(ColorFormat format)
{
    switch (format) {
    case ColorFormat::Oklch:
        return u"oklch"_s;
    case ColorFormat::Hex:
        return u"hex"_s;
    case ColorFormat::Rgb:
        return u"rgb"_s;
    }
    return u"oklch"_s;
}

QString colorFormatLabel(ColorFormat format)
{
    switch (format) {
    case ColorFormat::Oklch:
        return u"OKLCH"_s;
    case ColorFormat::Hex:
        return u"HEX"_s;
    case ColorFormat::Rgb:
        return u"RGB"_s;
    }
    return u"OKLCH"_s;
}

QPoint nativePixelForLogical(const QImage &img, const QPointF &logicalPos, const QSizeF &windowSize)
{
    if (img.isNull() || img.width() <= 0 || img.height() <= 0) {
        return {};
    }
    const qreal dpr = img.devicePixelRatio() > 0.0 ? img.devicePixelRatio() : 1.0;
    const qreal scaleX = windowSize.width() > 0.0 ? (qreal(img.width()) / windowSize.width()) : dpr;
    const qreal scaleY = windowSize.height() > 0.0 ? (qreal(img.height()) / windowSize.height()) : dpr;
    const int px = std::clamp(static_cast<int>(std::floor(logicalPos.x() * scaleX)), 0, img.width() - 1);
    const int py = std::clamp(static_cast<int>(std::floor(logicalPos.y() * scaleY)), 0, img.height() - 1);
    return QPoint(px, py);
}

QPointF logicalPosForNativePixel(const QImage &img, const QPoint &nativePos, const QSizeF &windowSize)
{
    if (img.isNull() || img.width() <= 0 || img.height() <= 0) {
        return {};
    }
    const qreal dpr = img.devicePixelRatio() > 0.0 ? img.devicePixelRatio() : 1.0;
    const qreal scaleX = windowSize.width() > 0.0 ? (qreal(img.width()) / windowSize.width()) : dpr;
    const qreal scaleY = windowSize.height() > 0.0 ? (qreal(img.height()) / windowSize.height()) : dpr;
    const int px = std::clamp(nativePos.x(), 0, img.width() - 1);
    const int py = std::clamp(nativePos.y(), 0, img.height() - 1);
    return QPointF((px + 0.5) / scaleX, (py + 0.5) / scaleY);
}

QColor samplePixel(const QImage &img, const QPointF &logicalPos, const QSizeF &windowSize)
{
    if (img.isNull() || img.width() <= 0 || img.height() <= 0) {
        return {};
    }
    return sampleNativePixel(img, nativePixelForLogical(img, logicalPos, windowSize));
}

QColor sampleNativePixel(const QImage &img, const QPoint &nativePos)
{
    if (img.isNull() || img.width() <= 0 || img.height() <= 0) {
        return {};
    }
    const int px = std::clamp(nativePos.x(), 0, img.width() - 1);
    const int py = std::clamp(nativePos.y(), 0, img.height() - 1);
    QColor c = img.pixelColor(px, py).toRgb();
    c.setAlpha(255);
    return c;
}

QImage extractLoupePatch(const QImage &img, const QPoint &centerNative, int gridSize)
{
    const int size = std::max(3, (gridSize % 2 == 0) ? gridSize + 1 : gridSize);
    QImage patch(size, size, QImage::Format_RGB32);
    patch.fill(QColor(0x10, 0x12, 0x18));
    if (img.isNull() || img.width() <= 0 || img.height() <= 0) {
        return patch;
    }
    const int half = size / 2;
    const int cx = std::clamp(centerNative.x(), 0, img.width() - 1);
    const int cy = std::clamp(centerNative.y(), 0, img.height() - 1);
    for (int dy = 0; dy < size; ++dy) {
        const int sy = cy - half + dy;
        if (sy < 0 || sy >= img.height()) {
            continue;
        }
        auto *dstRow = reinterpret_cast<QRgb *>(patch.scanLine(dy));
        for (int dx = 0; dx < size; ++dx) {
            const int sx = cx - half + dx;
            if (sx < 0 || sx >= img.width()) {
                continue;
            }
            const QColor c = img.pixelColor(sx, sy);
            dstRow[dx] = qRgb(c.red(), c.green(), c.blue());
        }
    }
    return patch;
}
