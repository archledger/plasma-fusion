// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QRect>
#include <QRectF>
#include <QSizeF>

// The box drawn in a window's logical pixels as the native pixels of that screen's picture:
// every pixel the box touches, inside the picture. When windowSize is provided (e.g. a fractional
// HiDPI output like 2880x1800 @ 1.75x whose logical window is 1646x1029), uses the exact
// picture/window ratio matching Overlay.qml's Image fill to avoid fractional-floor drift.
inline QRect nativeArea(const QRectF &box, qreal dpr, const QRect &picture, const QSizeF &windowSize = {})
{
    const qreal fallback = dpr > 0.0 ? dpr : 1.0;
    const qreal scaleX = (windowSize.width() > 0.0 && picture.width() > 0) ? (qreal(picture.width()) / windowSize.width()) : fallback;
    const qreal scaleY = (windowSize.height() > 0.0 && picture.height() > 0) ? (qreal(picture.height()) / windowSize.height()) : fallback;
    const QRectF native(box.x() * scaleX, box.y() * scaleY, box.width() * scaleX, box.height() * scaleY);
    return native.toAlignedRect().intersected(picture);
}
