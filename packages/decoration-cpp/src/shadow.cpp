/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "shadow.h"

#include <KDecoration3/DecorationShadow>

#include <QHash>
#include <QPainter>
#include <QPainterPath>

#include <algorithm>
#include <cmath>
#include <vector>

namespace PlasmaFusion
{

namespace
{

QHash<QString, std::shared_ptr<KDecoration3::DecorationShadow>> s_cache;

QPainterPath roundedPath(const QRectF &r, qreal radius, bool tl, bool tr, bool br, bool bl)
{
    QPainterPath p;
    radius = std::max<qreal>(0, std::min(radius, std::min(r.width(), r.height()) / 2));
    const qreal rtl = tl ? radius : 0;
    const qreal rtr = tr ? radius : 0;
    const qreal rbr = br ? radius : 0;
    const qreal rbl = bl ? radius : 0;
    p.moveTo(r.left() + rtl, r.top());
    p.lineTo(r.right() - rtr, r.top());
    if (rtr > 0) {
        p.arcTo(QRectF(r.right() - 2 * rtr, r.top(), 2 * rtr, 2 * rtr), 90, -90);
    }
    p.lineTo(r.right(), r.bottom() - rbr);
    if (rbr > 0) {
        p.arcTo(QRectF(r.right() - 2 * rbr, r.bottom() - 2 * rbr, 2 * rbr, 2 * rbr), 0, -90);
    }
    p.lineTo(r.left() + rbl, r.bottom());
    if (rbl > 0) {
        p.arcTo(QRectF(r.left(), r.bottom() - 2 * rbl, 2 * rbl, 2 * rbl), 270, -90);
    }
    p.lineTo(r.left(), r.top() + rtl);
    if (rtl > 0) {
        p.arcTo(QRectF(r.left(), r.top(), 2 * rtl, 2 * rtl), 180, -90);
    }
    p.closeSubpath();
    return p;
}

// Box sizes whose triple convolution approximates a Gaussian of the given sigma.
std::vector<int> boxesForGauss(qreal sigma, int n)
{
    const qreal wIdeal = std::sqrt((12 * sigma * sigma / n) + 1);
    int wl = int(std::floor(wIdeal));
    if (wl % 2 == 0) {
        wl--;
    }
    const int wu = wl + 2;
    const qreal mIdeal = (12 * sigma * sigma - n * wl * wl - 4 * n * wl - 3 * n) / (-4.0 * wl - 4);
    const int m = int(std::round(mIdeal));
    std::vector<int> sizes;
    for (int i = 0; i < n; ++i) {
        sizes.push_back(i < m ? wl : wu);
    }
    return sizes;
}

// One box blur pass along a line of `count` samples spaced `stride` apart (zeros outside).
void boxLine(const float *src, float *dst, int count, int stride, int radius)
{
    const float scale = 1.0f / float(2 * radius + 1);
    float acc = 0;
    for (int i = 0; i <= radius && i < count; ++i) {
        acc += src[i * stride];
    }
    for (int i = 0; i < count; ++i) {
        dst[i * stride] = acc * scale;
        const int add = i + radius + 1;
        const int sub = i - radius;
        if (add < count) {
            acc += src[add * stride];
        }
        if (sub >= 0) {
            acc -= src[sub * stride];
        }
    }
}

void gaussianBlur(std::vector<float> &buf, int w, int h, qreal sigma)
{
    if (sigma <= 0) {
        return;
    }
    std::vector<float> tmp(buf.size());
    for (int size : boxesForGauss(sigma, 3)) {
        const int radius = (size - 1) / 2;
        for (int y = 0; y < h; ++y) {
            boxLine(buf.data() + y * w, tmp.data() + y * w, w, 1, radius);
        }
        for (int x = 0; x < w; ++x) {
            boxLine(tmp.data() + x, buf.data() + x, h, w, radius);
        }
    }
}

std::vector<float> renderLayerMask(int w, int h, const QRectF &frame, qreal outline, qreal outerRadius, int dy, int blur, bool tl, bool tr, bool br, bool bl)
{
    QImage mask(w, h, QImage::Format_Alpha8);
    mask.fill(0);
    {
        QPainter painter(&mask);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(Qt::NoPen);
        painter.setBrush(Qt::black);
        const QRectF shape = frame.adjusted(-outline, -outline, outline, outline).translated(0, dy);
        painter.drawPath(roundedPath(shape, outerRadius, tl, tr, br, bl));
    }

    std::vector<float> buf(size_t(w) * size_t(h));
    for (int y = 0; y < h; ++y) {
        const uchar *line = mask.constScanLine(y);
        for (int x = 0; x < w; ++x) {
            buf[size_t(y) * w + x] = line[x] / 255.0f;
        }
    }
    gaussianBlur(buf, w, h, std::max(0, blur) / 2.0);
    return buf;
}

} // namespace

QString ShadowParams::key() const
{
    return QStringLiteral("%1/%2/%3/%4/%5/%6/%7/%8/%9/%10%11%12%13")
        .arg(color.name(QColor::HexRgb))
        .arg(opacity, 0, 'f', 4)
        .arg(blur)
        .arg(dy)
        .arg(contactOpacity, 0, 'f', 4)
        .arg(contactBlur)
        .arg(contactDy)
        .arg(frameRadius, 0, 'f', 3)
        .arg(outline, 0, 'f', 3)
        .arg(int(topLeft))
        .arg(int(topRight))
        .arg(int(bottomRight))
        .arg(int(bottomLeft));
}

ShadowImage renderShadow(const ShadowParams &p)
{
    const qreal opacity = std::clamp<qreal>(p.opacity * p.color.alphaF(), 0, 1);
    const qreal contactOpacity = std::clamp<qreal>(p.contactOpacity * p.color.alphaF(), 0, 1);
    const bool hasPrimary = opacity > 0;
    const bool hasContact = contactOpacity > 0;
    const int reach1 = hasPrimary ? int(std::ceil(3 * (std::max(0, p.blur) / 2.0))) : 0;
    const int reach2 = hasContact ? int(std::ceil(3 * (std::max(0, p.contactBlur) / 2.0))) : 0;
    const int outExt = int(std::ceil(std::max<qreal>(0, p.outline)));
    const qreal outerRadius = p.frameRadius + p.outline;

    const int padL = std::max(reach1, reach2) + outExt;
    const int padR = padL;
    const int padT = std::max({0, hasPrimary ? reach1 + outExt - p.dy : 0, hasContact ? reach2 + outExt - p.contactDy : 0});
    const int padB = std::max({0, hasPrimary ? reach1 + outExt + p.dy : 0, hasContact ? reach2 + outExt + p.contactDy : 0});

    // The frame in the image: large enough that the middle of each side is past every corner's
    // influence, so KWin can stretch the centre row / column.
    const int maxReach = std::max(reach1, reach2);
    const int maxDy = std::max(hasPrimary ? std::abs(p.dy) : 0, hasContact ? std::abs(p.contactDy) : 0);
    const int box = 2 * (maxReach + maxDy + int(std::ceil(outerRadius)) + 2) + 1;
    const int w = padL + box + padR;
    const int h = padT + box + padB;
    const QRectF frame(padL, padT, box, box);

    const std::vector<float> buf1 = hasPrimary
        ? renderLayerMask(w, h, frame, p.outline, outerRadius, p.dy, p.blur, p.topLeft, p.topRight, p.bottomRight, p.bottomLeft)
        : std::vector<float>();
    const std::vector<float> buf2 = hasContact
        ? renderLayerMask(w, h, frame, p.outline, outerRadius, p.contactDy, p.contactBlur, p.topLeft, p.topRight, p.bottomRight, p.bottomLeft)
        : std::vector<float>();

    QImage image(w, h, QImage::Format_ARGB32_Premultiplied);
    const qreal r = p.color.redF();
    const qreal g = p.color.greenF();
    const qreal b = p.color.blueF();
    for (int y = 0; y < h; ++y) {
        auto *line = reinterpret_cast<QRgb *>(image.scanLine(y));
        for (int x = 0; x < w; ++x) {
            const size_t idx = size_t(y) * w + x;
            const qreal a1 = hasPrimary ? std::clamp<qreal>(buf1[idx] * opacity, 0, 1) : 0.0;
            const qreal a2 = hasContact ? std::clamp<qreal>(buf2[idx] * contactOpacity, 0, 1) : 0.0;
            // Porter-Duff SourceOver of two same-color shadow layers: 1 - (1 - a1) * (1 - a2).
            const qreal a = 1.0 - (1.0 - a1) * (1.0 - a2);
            line[x] = qRgba(int(std::lround(r * a * 255)), int(std::lround(g * a * 255)), int(std::lround(b * a * 255)), int(std::lround(a * 255)));
        }
    }

    // Cut out the frame (1 px inside it, so no seam shows at fractional scales).
    {
        QPainter painter(&image);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(Qt::NoPen);
        painter.setBrush(Qt::black);
        painter.setCompositionMode(QPainter::CompositionMode_DestinationOut);
        painter.drawPath(roundedPath(frame.adjusted(1, 1, -1, -1), std::max<qreal>(0, p.frameRadius - 1), p.topLeft, p.topRight, p.bottomRight, p.bottomLeft));
    }

    ShadowImage result;
    result.image = image;
    result.padding = QMarginsF(padL, padT, padR, padB);
    result.innerRect = QRectF(padL + box / 2, padT + box / 2, 1, 1);
    return result;
}

std::shared_ptr<KDecoration3::DecorationShadow> shadowFor(const ShadowParams &params)
{
    const QString key = params.key();
    auto it = s_cache.constFind(key);
    if (it != s_cache.constEnd()) {
        return *it;
    }
    const ShadowImage rendered = renderShadow(params);
    auto shadow = std::make_shared<KDecoration3::DecorationShadow>();
    shadow->setPadding(rendered.padding);
    shadow->setInnerShadowRect(rendered.innerRect);
    shadow->setShadow(rendered.image);
    s_cache.insert(key, shadow);
    return shadow;
}

void clearShadowCache()
{
    s_cache.clear();
}

} // namespace PlasmaFusion
