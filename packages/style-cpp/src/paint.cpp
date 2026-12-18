/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "paint.h"

#include "animations.h"
#include "popup.h"

#include <QAbstractButton>
#include <QAbstractItemView>
#include <QAbstractSpinBox>
#include <QComboBox>
#include <QFocusFrame>
#include <QFontMetrics>
#include <QFrame>
#include <QLinearGradient>
#include <QPaintDevice>
#include <QPainter>
#include <QPainterPath>
#include <QPlainTextEdit>
#include <QProxyStyle>
#include <QPushButton>
#include <QRectF>
#include <QStyleOption>
#include <QStyleOptionButton>
#include <QStyleOptionComboBox>
#include <QStyleOptionFocusRect>
#include <QStyleOptionFrame>
#include <QStyleOptionProgressBar>
#include <QStyleOptionSlider>
#include <QStyleOptionSpinBox>
#include <QStyleOptionTab>
#include <QStyleOptionTabBarBase>
#include <QStyleOptionTitleBar>
#include <QStyleOptionToolButton>
#include <QStyleOptionViewItem>
#include <QTabBar>
#include <QTextEdit>
#include <QWidget>

#include <algorithm>
#include <cmath>

namespace PlasmaFusion
{

namespace
{

const QColor s_ink(20, 24, 39); // #141827
const QColor s_defaultSapphire(47, 111, 223); // #2f6fdf
const QColor s_darkFocusSapphire(138, 184, 255); // #8ab8ff
const QColor s_darkSoftRowText(207, 224, 255); // #cfe0ff
const QColor s_lightSoftRowText(29, 79, 176); // #1d4fb0

qreal painterDpr(const QPainter *painter)
{
    if (!painter || !painter->device()) {
        return 1.0;
    }
    const qreal ratio = painter->device()->devicePixelRatioF();
    return ratio > 0.0 ? ratio : 1.0;
}

qreal snappedBoldBorder(qreal dpr)
{
    return dpr > 1.0 ? (std::max(1.0, std::round(1.5 * dpr)) / dpr) : 1.5;
}

QColor darkenColor(const QColor &c, qreal amount)
{
    const QColor rgb = c.toRgb();
    const qreal factor = std::clamp(1.0 - amount, 0.0, 1.0);
    return QColor::fromRgbF(rgb.redF() * factor, rgb.greenF() * factor, rgb.blueF() * factor, rgb.alphaF());
}

bool schemeMatchesOptionPalette(const QPalette &palette, const SchemeTokens &scheme)
{
    return scheme.windowActive.background.isValid() && scheme.buttonActive.background.isValid() && scheme.selectionActive.background.isValid()
        && scheme.windowActive.background.rgb() == palette.color(QPalette::Active, QPalette::Window).rgb()
        && scheme.buttonActive.background.rgb() == palette.color(QPalette::Active, QPalette::Button).rgb()
        && scheme.selectionActive.background.rgb() == palette.color(QPalette::Active, QPalette::Highlight).rgb();
}

const SchemeTokens &resolveSchemeTokens(const StyleConfig *config, SchemeTokens &fallbackStorage)
{
    if (config) {
        return config->schemeTokens();
    }
    fallbackStorage = StyleConfig::readSchemeTokens(KSharedConfig::Ptr());
    return fallbackStorage;
}

QPainterPath roundedPathSelective(const QRectF &r, qreal radius, bool tl, bool tr, bool br, bool bl)
{
    QPainterPath p;
    const qreal rad = std::max<qreal>(0.0, std::min(radius, std::min(r.width(), r.height()) * 0.5));
    const qreal rtl = tl ? rad : 0.0;
    const qreal rtr = tr ? rad : 0.0;
    const qreal rbr = br ? rad : 0.0;
    const qreal rbl = bl ? rad : 0.0;

    p.moveTo(r.left() + rtl, r.top());
    p.lineTo(r.right() - rtr, r.top());
    if (rtr > 0.0) {
        p.arcTo(QRectF(r.right() - 2.0 * rtr, r.top(), 2.0 * rtr, 2.0 * rtr), 90.0, -90.0);
    }
    p.lineTo(r.right(), r.bottom() - rbr);
    if (rbr > 0.0) {
        p.arcTo(QRectF(r.right() - 2.0 * rbr, r.bottom() - 2.0 * rbr, 2.0 * rbr, 2.0 * rbr), 0.0, -90.0);
    }
    p.lineTo(r.left() + rbl, r.bottom());
    if (rbl > 0.0) {
        p.arcTo(QRectF(r.left(), r.bottom() - 2.0 * rbl, 2.0 * rbl, 2.0 * rbl), 270.0, -90.0);
    }
    p.lineTo(r.left(), r.top() + rtl);
    if (rtl > 0.0) {
        p.arcTo(QRectF(r.left(), r.top(), 2.0 * rtl, 2.0 * rtl), 180.0, -90.0);
    }
    p.closeSubpath();
    return p;
}

void drawCircleTopCrescent(QPainter *painter, const QRectF &circle, const QColor &color, qreal thickness = 1.0)
{
    if (!hasPaint(color) || thickness <= 0.0 || circle.width() <= 2.0 || circle.height() <= 2.0) {
        return;
    }
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    QPainterPath clip;
    clip.addEllipse(circle);
    painter->setClipPath(clip, Qt::IntersectClip);
    painter->setClipRect(QRectF(circle.left() - 1.0, circle.top() - 1.0, circle.width() + 2.0, circle.height() * 0.5 + thickness), Qt::IntersectClip);

    QPainterPath crescent;
    crescent.addEllipse(circle);
    crescent.addEllipse(circle.translated(0.0, thickness));
    crescent.setFillRule(Qt::OddEvenFill);

    painter->setPen(Qt::NoPen);
    painter->setBrush(color);
    painter->drawPath(crescent);
    painter->restore();
}

void paintSculptedSurface(QPainter *painter,
                          const QRectF &rect,
                          qreal radius,
                          const QColor &topFill,
                          const QColor &bottomFill,
                          const QColor &borderColor,
                          qreal borderWidth,
                          const QColor &rimColor,
                          const QColor &insetShadowColor)
{
    const qreal dpr = painterDpr(painter);
    const qreal r = std::clamp(radius, 0.0, std::min(rect.width(), rect.height()) * 0.5);
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);

    if (topFill == bottomFill) {
        painter->setBrush(topFill);
    } else {
        QLinearGradient grad(rect.topLeft(), rect.bottomLeft());
        grad.setColorAt(0.0, topFill);
        grad.setColorAt(1.0, bottomFill);
        painter->setBrush(grad);
    }
    painter->setPen(Qt::NoPen);
    painter->drawRoundedRect(rect, r, r);

    if (hasPaint(rimColor)) {
        drawTopCrescent(painter, rect, r, rimColor, hairline(dpr));
    }
    if (hasPaint(insetShadowColor)) {
        drawTopCrescent(painter, rect, r, insetShadowColor, 2.0);
    }

    if (hasPaint(borderColor) && borderWidth > 0.0) {
        painter->setBrush(Qt::NoBrush);
        painter->setPen(QPen(borderColor, borderWidth));
        painter->drawRoundedRect(rect, r, r);
    }
    painter->restore();
}

bool isEmbeddedEdit(const QWidget *widget)
{
    if (!widget || !widget->parentWidget()) {
        return false;
    }
    const QWidget *parent = widget->parentWidget();
    return qobject_cast<const QAbstractSpinBox *>(parent) != nullptr || qobject_cast<const QComboBox *>(parent) != nullptr;
}

bool usesPrimaryButtonFill(const QStyleOptionButton *btnOpt)
{
    if (!btnOpt) {
        return false;
    }
    const bool flat = btnOpt->features.testFlag(QStyleOptionButton::Flat);
    return btnOpt->state.testFlag(QStyle::State_On) || (!flat && btnOpt->features.testFlag(QStyleOptionButton::DefaultButton));
}

QRectF tabBaselineRect(const QPainter *painter, const QRectF &r, QTabBar::Shape shape)
{
    const qreal hl = hairline(painterDpr(painter));
    if (shape == QTabBar::RoundedSouth || shape == QTabBar::TriangularSouth) {
        return QRectF(r.left(), snapToDevicePixel(painter, r.top(), Qt::Vertical), r.width(), hl);
    }
    if (shape == QTabBar::RoundedWest || shape == QTabBar::TriangularWest) {
        return QRectF(snapToDevicePixel(painter, r.right(), Qt::Horizontal) - hl, r.top(), hl, r.height());
    }
    if (shape == QTabBar::RoundedEast || shape == QTabBar::TriangularEast) {
        return QRectF(snapToDevicePixel(painter, r.left(), Qt::Horizontal), r.top(), hl, r.height());
    }
    return QRectF(r.left(), snapToDevicePixel(painter, r.bottom(), Qt::Vertical) - hl, r.width(), hl);
}

void drawProgressCapsule(QPainter *painter, const QRectF &groove, const QStyleOptionProgressBar *pbOpt, const ControlTokens &t, bool drawTrack, bool drawFill)
{
    const qreal barH = std::min<qreal>(6.0, groove.height());
    const QRectF capsule(groove.left(), groove.center().y() - barH * 0.5, groove.width(), barH);
    const qreal radius = barH * 0.5;

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    painter->setPen(Qt::NoPen);

    if (drawTrack) {
        painter->setBrush(t.track);
        painter->drawRoundedRect(capsule, radius, radius);
    }

    if (drawFill && pbOpt) {
        const bool enabled = pbOpt->state.testFlag(QStyle::State_Enabled);
        const bool rtl = pbOpt->direction == Qt::RightToLeft;
        const qint64 span = qint64(pbOpt->maximum) - qint64(pbOpt->minimum);
        const qreal frac = span > 0 ? std::clamp(qreal(pbOpt->progress - pbOpt->minimum) / qreal(span), 0.0, 1.0) : 0.0;

        QPainterPath clip;
        clip.addRoundedRect(capsule, radius, radius);
        painter->setClipPath(clip, Qt::IntersectClip);

        painter->setBrush(enabled ? (t.highContrast ? t.accent : t.primaryStops.top) : t.disabledBorder);
        if (pbOpt->minimum == 0 && pbOpt->maximum == 0) {
            const qreal segW = std::max(barH * 2.0, capsule.width() * 0.32);
            painter->drawRoundedRect(QRectF(capsule.left() + (capsule.width() - segW) * 0.5, capsule.top(), segW, barH), radius, radius);
        } else if (frac > 0.0) {
            const qreal fillW = std::max(barH, capsule.width() * frac);
            const qreal x = (rtl != pbOpt->invertedAppearance) ? (capsule.right() - fillW) : capsule.left();
            painter->drawRoundedRect(QRectF(x, capsule.top(), fillW, barH), radius, radius);
        }
    }

    painter->restore();
}

bool isItemViewWidget(const QWidget *widget)
{
    if (!widget) {
        return false;
    }
    if (qobject_cast<const QAbstractItemView *>(widget) != nullptr) {
        return true;
    }
    return widget->parentWidget() && qobject_cast<const QAbstractItemView *>(widget->parentWidget()) != nullptr;
}

QWidget *transitionTargetWidget(const QWidget *widget, bool allowTabBar = false)
{
    // Multi-part containers (item views, tab bars) share one QWidget* across multiple painted
    // sub-elements; keying TransitionRegistry on them would collide across parts and trigger repaints.
    if (!widget || isItemViewWidget(widget)) {
        return nullptr;
    }
    if (!allowTabBar && qobject_cast<const QTabBar *>(widget) != nullptr) {
        return nullptr;
    }
    return const_cast<QWidget *>(widget);
}

struct ButtonPaintOptions {
    bool isPrimary = false;
    bool flat = false;
    bool isToolButton = false;
    bool treatStateOnAsPrimary = true;
};

void drawButtonPanel(QPainter *painter,
                     const QRect &rawRect,
                     const QStyleOption *option,
                     const QWidget *widget,
                     const StyleConfig *config,
                     TransitionRegistry *transitions,
                     const ButtonPaintOptions &opts)
{
    if (rawRect.width() < 2 || rawRect.height() < 2) {
        return;
    }
    const ControlTokens t = resolveControlTokens(option, config, widget);
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const bool sunken = option->state.testFlag(QStyle::State_Sunken);
    const bool stateOn = option->state.testFlag(QStyle::State_On);
    const bool activeToggle = opts.treatStateOnAsPrimary && stateOn;
    const bool openPopupSurface = !opts.treatStateOnAsPrimary && stateOn;
    const bool hovered = enabled && option->state.testFlag(QStyle::State_MouseOver);

    const qreal hoverT = transitions ? transitions->progress(transitionTargetWidget(widget), TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);

    if (opts.flat && !hovered && !sunken && !activeToggle) {
        return;
    }

    const qreal dpr = painterDpr(painter);
    const qreal borderW = hairline(dpr);
    const QRectF rect = insetRectForStroke(painter, QRectF(rawRect), borderW);
    const qreal radius = std::min(10.0, std::min(rect.width(), rect.height()) * 0.5);

    if (!enabled) {
        paintSculptedSurface(painter, rect, radius, t.disabledFill, t.disabledFill, t.disabledBorder, borderW, Qt::transparent, Qt::transparent);
        return;
    }

    QColor topFill(Qt::transparent);
    QColor botFill(Qt::transparent);
    QColor borderColor(Qt::transparent);
    QColor rimColor(Qt::transparent);
    QColor insetShadow(Qt::transparent);

    if (opts.isPrimary || activeToggle) {
        topFill = t.primaryStops.top;
        botFill = t.primaryStops.bottom;
        if (hoverT > 0.0 && !sunken && !t.highContrast) {
            const QColor liftedTop = mixColors(topFill, Qt::white, 0.08 * hoverT);
            if (StyleConfig::contrastRatio(liftedTop, t.accentText) >= 4.5) {
                topFill = liftedTop;
            }
        }
        if (sunken) {
            topFill = darkenColor(topFill, 0.20);
            botFill = darkenColor(botFill, 0.20);
            insetShadow = t.dark ? QColor(0, 0, 0, 82) : QColor(20, 24, 39, 46);
        } else if (!t.highContrast) {
            rimColor = withAlpha(Qt::white, 0.24 + 0.08 * hoverT);
        }
        borderColor = t.highContrast ? t.focusColor : (t.dark ? withAlpha(Qt::white, 0.14 + 0.08 * hoverT) : withAlpha(s_ink, 0.14 + 0.06 * hoverT));
    } else if (opts.flat && opts.isToolButton) {
        const QColor restBg = Qt::transparent;
        const QColor hoverBg = t.dark ? withAlpha(Qt::white, 0.11) : withAlpha(s_ink, 0.07);
        const QColor pressBg = t.dark ? withAlpha(Qt::white, 0.06) : withAlpha(s_ink, 0.12);
        topFill = sunken ? pressBg : mixColors(restBg, hoverBg, hoverT);
        botFill = topFill;
        borderColor = (hoverT > 0.01 || sunken)
            ? (t.dark ? withAlpha(Qt::white, 0.14 * std::max(hoverT, sunken ? 1.0 : 0.0)) : withAlpha(s_ink, 0.12 * std::max(hoverT, sunken ? 1.0 : 0.0)))
            : QColor(Qt::transparent);
        if (sunken) {
            insetShadow = t.dark ? QColor(0, 0, 0, 64) : QColor(20, 24, 39, 32);
        } else if (hoverT > 0.01 && !t.highContrast) {
            rimColor = withAlpha(Qt::white, (t.dark ? 0.18 : 0.70) * hoverT);
        }
    } else {
        const qreal effectiveHoverT = openPopupSurface ? std::max(hoverT, 1.0) : hoverT;
        const bool depressed = sunken && !openPopupSurface;
        if (t.highContrast) {
            topFill = depressed ? darkenColor(t.buttonBg, 0.25) : t.buttonBg;
            botFill = topFill;
            borderColor = (openPopupSurface || effectiveHoverT > 0.5) ? t.hoverAccent : withAlpha(Qt::white, 0.60);
        } else if (t.dark) {
            const QColor restTop = mixColors(t.buttonBg, Qt::white, 0.05);
            const QColor restBot = mixColors(t.buttonBg, Qt::black, 0.06);
            const QColor hovTop = mixColors(t.buttonBg, Qt::white, 0.11);
            const QColor hovBot = t.buttonBg;
            if (depressed) {
                topFill = mixColors(t.buttonBg, Qt::black, 0.18);
                botFill = topFill;
                insetShadow = QColor(0, 0, 0, 82);
            } else {
                topFill = mixColors(restTop, hovTop, effectiveHoverT);
                botFill = mixColors(restBot, hovBot, effectiveHoverT);
                rimColor = withAlpha(Qt::white, 0.16 + 0.06 * effectiveHoverT);
            }
            borderColor = openPopupSurface ? mixColors(t.borderStrong, t.focusColor, 0.75) : mixColors(t.border, t.borderStrong, effectiveHoverT);
        } else {
            const QColor restTop = mixColors(t.buttonBg, Qt::white, 0.90);
            const QColor restBot = t.buttonBg;
            const QColor hovTop = mixColors(t.buttonBg, Qt::white, 0.65);
            const QColor hovBot = mixColors(t.buttonBg, s_ink, 0.04);
            if (depressed) {
                topFill = mixColors(t.buttonBg, s_ink, 0.10);
                botFill = topFill;
                insetShadow = QColor(20, 24, 39, 36);
            } else {
                topFill = mixColors(restTop, hovTop, effectiveHoverT);
                botFill = mixColors(restBot, hovBot, effectiveHoverT);
                rimColor = withAlpha(Qt::white, 0.95);
            }
            borderColor = openPopupSurface ? mixColors(t.borderStrong, t.focusColor, 0.75) : mixColors(t.border, t.borderStrong, effectiveHoverT);
        }
    }

    paintSculptedSurface(painter, rect, radius, topFill, botFill, borderColor, borderW, rimColor, insetShadow);
}

void drawLineEditSurfaceWithFill(QPainter *painter, const QRect &rawRect, const QStyleOption *option, const ControlTokens &t, const QColor &fillColor)
{
    if (rawRect.width() < 2 || rawRect.height() < 2) {
        return;
    }
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const qreal dpr = painterDpr(painter);
    const qreal hl = hairline(dpr);
    const QRectF rect = insetRectForStroke(painter, QRectF(rawRect), hl);
    const qreal radius = std::min(10.0, std::min(rect.width(), rect.height()) * 0.5);

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    painter->setPen(Qt::NoPen);
    painter->setBrush(fillColor);
    painter->drawRoundedRect(rect, radius, radius);
    if (enabled && !t.highContrast) {
        drawTopCrescent(painter, rect, radius, t.dark ? QColor(0, 0, 0, 48) : withAlpha(s_ink, 0.06), hl);
    }
    painter->restore();
}

void drawLineEditSurface(QPainter *painter, const QRect &rawRect, const QStyleOption *option, const ControlTokens &t, bool fillInterior)
{
    if (!fillInterior) {
        return;
    }
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    drawLineEditSurfaceWithFill(painter, rawRect, option, t, enabled ? t.baseBg : t.disabledFill);
}

void drawLineEditBorder(QPainter *painter,
                        const QRect &rawRect,
                        const QStyleOption *option,
                        const QWidget *widget,
                        const ControlTokens &t,
                        TransitionRegistry *transitions)
{
    if (rawRect.width() < 2 || rawRect.height() < 2) {
        return;
    }
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const bool hovered = enabled && option->state.testFlag(QStyle::State_MouseOver);
    const bool focused = enabled && option->state.testFlag(QStyle::State_HasFocus);
    const qreal hoverT = transitions ? transitions->progress(transitionTargetWidget(widget), TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);

    const qreal dpr = painterDpr(painter);
    const qreal borderW = focused ? snappedBoldBorder(dpr) : hairline(dpr);
    const QRectF rect = insetRectForStroke(painter, QRectF(rawRect), borderW);
    const qreal radius = std::min(10.0, std::min(rect.width(), rect.height()) * 0.5);

    QColor borderColor;
    if (!enabled) {
        borderColor = t.disabledBorder;
    } else if (focused) {
        borderColor = t.focusColor;
    } else if (t.highContrast) {
        borderColor = hoverT > 0.5 ? t.hoverAccent : withAlpha(Qt::white, 0.65);
    } else {
        borderColor = mixColors(t.border, t.borderStrong, hoverT);
    }

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    painter->setBrush(Qt::NoBrush);
    painter->setPen(QPen(borderColor, borderW));
    painter->drawRoundedRect(rect, radius, radius);
    painter->restore();
}

void drawFocusRing(QPainter *painter, const QRectF &strokeRect, qreal radius, const QColor &color, qreal width = 2.0)
{
    if (!hasPaint(color) || strokeRect.width() <= 2.0 || strokeRect.height() <= 2.0) {
        return;
    }
    const qreal r = std::clamp(radius, 0.0, std::min(strokeRect.width(), strokeRect.height()) * 0.5);
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    painter->setBrush(Qt::NoBrush);
    painter->setPen(QPen(color, width, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter->drawRoundedRect(strokeRect, r, r);
    painter->restore();
}

bool isQuickStyleObject(const QStyleOption *option, const QWidget *widget)
{
    return widget == nullptr && option != nullptr && option->styleObject != nullptr && option->styleObject->inherits("QQuickItem");
}

bool canExpandOutsideRect(const QPainter *painter, const QRect &rect, int margin)
{
    const QRectF expanded = QRectF(rect).adjusted(-margin, -margin, margin, margin);
    if (painter->hasClipping()) {
        const QRectF clip = painter->clipBoundingRect();
        if (!clip.contains(expanded)) {
            return false;
        }
    }
    const QPaintDevice *dev = painter->device();
    if (!dev) {
        return false;
    }
    const qreal dpr = dev->devicePixelRatioF() > 0.0 ? dev->devicePixelRatioF() : 1.0;
    const QRectF deviceRect(0.0, 0.0, dev->width() / dpr, dev->height() / dpr);
    return deviceRect.contains(painter->transform().mapRect(expanded));
}

void drawScrollBarThumb(QPainter *painter,
                        const QRect &grooveOrSliderRect,
                        Qt::Orientation orientation,
                        const QStyleOption *option,
                        const QWidget *widget,
                        const ControlTokens &t,
                        TransitionRegistry *transitions)
{
    if (grooveOrSliderRect.isEmpty()) {
        return;
    }
    const auto *slOpt = qstyleoption_cast<const QStyleOptionSlider *>(option);
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const bool sunken = enabled && option->state.testFlag(QStyle::State_Sunken);
    const bool hovered =
        enabled && (option->state.testFlag(QStyle::State_MouseOver) || sunken || (slOpt && slOpt->activeSubControls.testFlag(QStyle::SC_ScrollBarSlider)));

    const qreal hoverT = transitions ? transitions->progress(transitionTargetWidget(widget), TransitionKind::Scrollbar, hovered) : (hovered ? 1.0 : 0.0);

    const qreal thickness = 4.0 + 2.0 * hoverT;
    QColor fill = mixColors(t.scrollThumbRest, t.scrollThumbHover, hoverT);
    if (sunken) {
        fill = t.scrollThumbPress;
    }

    const QRectF sr(grooveOrSliderRect);
    QRectF thumb;
    if (orientation == Qt::Vertical) {
        const qreal x = (sr.width() >= thickness + 4.0) ? (sr.right() - thickness - 2.0) : (sr.center().x() - thickness * 0.5);
        const qreal len = std::max<qreal>(thickness, sr.height() - 4.0);
        thumb = QRectF(x, sr.top() + 2.0, thickness, len);
    } else {
        const qreal y = (sr.height() >= thickness + 4.0) ? (sr.bottom() - thickness - 2.0) : (sr.center().y() - thickness * 0.5);
        const qreal len = std::max<qreal>(thickness, sr.width() - 4.0);
        thumb = QRectF(sr.left() + 2.0, y, len, thickness);
    }

    const qreal radius = thickness * 0.5;
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    painter->setPen(Qt::NoPen);
    painter->setBrush(fill);
    painter->drawRoundedRect(thumb, radius, radius);
    painter->restore();
}

} // namespace

bool hasPaint(const QColor &c)
{
    return c.isValid() && c.alpha() > 0;
}

qreal dpx(const QPainter *painter)
{
    return 1.0 / painterDpr(painter);
}

qreal hairline(qreal dpr)
{
    const qreal safeDpr = dpr > 0.0 ? dpr : 1.0;
    return std::max(1.0, std::floor(safeDpr + 0.25)) / safeDpr;
}

namespace
{

struct AxisTransform {
    qreal scale = 1.0;
    qreal offset = 0.0;
};

AxisTransform painterAxisTransform(const QPainter *painter, Qt::Orientation axis)
{
    if (painter) {
        const QTransform t = painter->deviceTransform();
        if (t.type() <= QTransform::TxScale) {
            const qreal s = (axis == Qt::Horizontal) ? t.m11() : t.m22();
            const qreal o = (axis == Qt::Horizontal) ? t.dx() : t.dy();
            if (std::abs(s) > 1e-6) {
                return AxisTransform{s, o};
            }
        }
    }
    return AxisTransform{painterDpr(painter), 0.0};
}

} // namespace

qreal snapToDevicePixel(qreal value, qreal dpr)
{
    const qreal safeDpr = dpr > 0.0 ? dpr : 1.0;
    return std::round(value * safeDpr) / safeDpr;
}

qreal snapToDevicePixel(const QPainter *painter, qreal value, Qt::Orientation axis)
{
    const AxisTransform ax = painterAxisTransform(painter, axis);
    return (std::round(value * ax.scale + ax.offset) - ax.offset) / ax.scale;
}

QPointF snapPointToDevicePixel(const QPainter *painter, const QPointF &point)
{
    return QPointF(snapToDevicePixel(painter, point.x(), Qt::Horizontal), snapToDevicePixel(painter, point.y(), Qt::Vertical));
}

qreal snapStrokeCenter(qreal value, qreal dpr, qreal strokeWidth)
{
    const qreal safeDpr = dpr > 0.0 ? dpr : 1.0;
    const int strokeDpx = std::max(1, int(std::lround(strokeWidth * safeDpr)));
    if (strokeDpx % 2 != 0) {
        return (std::floor(value * safeDpr) + 0.5) / safeDpr;
    }
    return std::round(value * safeDpr) / safeDpr;
}

qreal snapStrokeCenter(const QPainter *painter, qreal value, qreal strokeWidth, Qt::Orientation axis)
{
    const AxisTransform ax = painterAxisTransform(painter, axis);
    const int strokeDpx = std::max(1, int(std::lround(strokeWidth * std::abs(ax.scale))));
    const qreal dev = value * ax.scale + ax.offset;
    const qreal snapped = (strokeDpx % 2 != 0) ? (std::floor(dev) + 0.5) : std::round(dev);
    return (snapped - ax.offset) / ax.scale;
}

QRectF snapOuterRect(const QRectF &rect, qreal dpr)
{
    const qreal safeDpr = dpr > 0.0 ? dpr : 1.0;
    const qreal left = std::round(rect.left() * safeDpr) / safeDpr;
    const qreal top = std::round(rect.top() * safeDpr) / safeDpr;
    const qreal right = std::round(rect.right() * safeDpr) / safeDpr;
    const qreal bottom = std::round(rect.bottom() * safeDpr) / safeDpr;
    return QRectF(QPointF(left, top), QPointF(right, bottom));
}

QRectF snapOuterRect(const QPainter *painter, const QRectF &rect)
{
    const qreal left = snapToDevicePixel(painter, rect.left(), Qt::Horizontal);
    const qreal top = snapToDevicePixel(painter, rect.top(), Qt::Vertical);
    const qreal right = snapToDevicePixel(painter, rect.right(), Qt::Horizontal);
    const qreal bottom = snapToDevicePixel(painter, rect.bottom(), Qt::Vertical);
    return QRectF(QPointF(left, top), QPointF(right, bottom));
}

QRectF insetRectForStroke(const QRectF &outerRect, qreal dpr, qreal strokeWidth)
{
    const QRectF snapped = snapOuterRect(outerRect, dpr);
    const qreal half = std::max<qreal>(0.0, strokeWidth * 0.5);
    const qreal halfX = std::min(half, snapped.width() * 0.5);
    const qreal halfY = std::min(half, snapped.height() * 0.5);
    return snapped.adjusted(halfX, halfY, -halfX, -halfY);
}

QRectF insetRectForStroke(const QPainter *painter, const QRectF &outerRect, qreal strokeWidth)
{
    const QRectF snapped = snapOuterRect(painter, outerRect);
    const qreal half = std::max<qreal>(0.0, strokeWidth * 0.5);
    const qreal halfX = std::min(half, snapped.width() * 0.5);
    const qreal halfY = std::min(half, snapped.height() * 0.5);
    return snapped.adjusted(halfX, halfY, -halfX, -halfY);
}

QColor withAlpha(const QColor &c, qreal alpha)
{
    QColor out = c.toRgb();
    out.setAlphaF(std::clamp(alpha, 0.0, 1.0));
    return out;
}

QColor mixColors(const QColor &a, const QColor &b, qreal t)
{
    const qreal k = std::clamp(t, 0.0, 1.0);
    if (k <= 0.0) {
        return a;
    }
    if (k >= 1.0) {
        return b;
    }
    const QColor ca = a.toRgb();
    const QColor cb = b.toRgb();
    return QColor::fromRgbF(ca.redF() + (cb.redF() - ca.redF()) * k,
                            ca.greenF() + (cb.greenF() - ca.greenF()) * k,
                            ca.blueF() + (cb.blueF() - ca.blueF()) * k,
                            ca.alphaF() + (cb.alphaF() - ca.alphaF()) * k);
}

QColor ensureContrast(const QColor &fg, const QColor &bg, qreal minContrast, bool preferLighter)
{
    if (StyleConfig::contrastRatio(fg, bg) >= minContrast) {
        return fg;
    }
    float h = 0.0f;
    float s = 0.0f;
    float l = 0.0f;
    float a = 1.0f;
    fg.toRgb().getHslF(&h, &s, &l, &a);
    h = std::max(0.0f, h);

    const float poleL = preferLighter ? 1.0f : 0.0f;
    const QColor pole = QColor::fromHslF(h, s, poleL).toRgb();
    if (StyleConfig::contrastRatio(pole, bg) < minContrast) {
        return StyleConfig::contrastRatio(Qt::white, bg) >= StyleConfig::contrastRatio(Qt::black, bg) ? QColor(Qt::white) : QColor(Qt::black);
    }

    float pass = poleL;
    float fail = l;
    QColor best = pole;
    for (int i = 0; i < 16; ++i) {
        const float mid = 0.5f * (pass + fail);
        const QColor probe = QColor::fromHslF(h, s, mid).toRgb();
        if (StyleConfig::contrastRatio(probe, bg) >= minContrast) {
            pass = mid;
            best = probe;
        } else {
            fail = mid;
        }
    }
    return best;
}

void drawTopCrescent(QPainter *painter, const QRectF &rect, qreal radius, const QColor &color, qreal thickness)
{
    if (!hasPaint(color) || thickness <= 0.0 || rect.width() <= 2.0 || rect.height() <= 2.0) {
        return;
    }
    const qreal r = std::clamp(radius, 0.0, std::min(rect.width(), rect.height()) * 0.5);
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);

    QPainterPath clip;
    clip.addRoundedRect(rect, r, r);
    painter->setClipPath(clip, Qt::IntersectClip);
    painter->setClipRect(QRectF(rect.left() - 1.0, rect.top() - 1.0, rect.width() + 2.0, std::max(r + thickness + 1.0, thickness * 2.0)), Qt::IntersectClip);

    QPainterPath crescent;
    crescent.addRoundedRect(rect, r, r);
    crescent.addRoundedRect(rect.translated(0.0, thickness), r, r);
    crescent.setFillRule(Qt::OddEvenFill);

    painter->setPen(Qt::NoPen);
    painter->setBrush(color);
    painter->drawPath(crescent);
    painter->restore();
}

void drawChevron(QPainter *painter, const QRectF &box, qreal size, int direction, const QColor &color, qreal stroke)
{
    // direction: 0 = down, 1 = up, 2 = right, 3 = left
    if (box.isEmpty() || !hasPaint(color)) {
        return;
    }
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);
    const QPointF c = box.center();
    const qreal rx = size * 0.34;
    const qreal ry = size * 0.18;
    QPainterPath path;
    switch (direction) {
    case 0:
        path.moveTo(c.x() - rx, c.y() - ry);
        path.lineTo(c.x(), c.y() + ry);
        path.lineTo(c.x() + rx, c.y() - ry);
        break;
    case 1:
        path.moveTo(c.x() - rx, c.y() + ry);
        path.lineTo(c.x(), c.y() - ry);
        path.lineTo(c.x() + rx, c.y() + ry);
        break;
    case 2:
        path.moveTo(c.x() - ry, c.y() - rx);
        path.lineTo(c.x() + ry, c.y());
        path.lineTo(c.x() - ry, c.y() + rx);
        break;
    default:
        path.moveTo(c.x() + ry, c.y() - rx);
        path.lineTo(c.x() - ry, c.y());
        path.lineTo(c.x() + ry, c.y() + rx);
        break;
    }
    painter->setPen(QPen(color, stroke, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter->setBrush(Qt::NoBrush);
    painter->drawPath(path);
    painter->restore();
}

ControlTokens resolveControlTokens(const QStyleOption *option, const StyleConfig *config, const QWidget *widget)
{
    ControlTokens t;
    QPalette pal = option ? option->palette : QPalette();
    const QWidget *paletteSource = widget;
    if (!paletteSource && option) {
        paletteSource = qobject_cast<const QWidget *>(option->styleObject);
    }
    if (paletteSource && pal.color(QPalette::Active, QPalette::Window).alpha() == 0 && paletteSource->window() && paletteSource->window() != paletteSource) {
        const QPalette winPal = paletteSource->window()->palette();
        if (winPal.color(QPalette::Active, QPalette::Window).alpha() > 0) {
            pal = winPal;
        }
    }

    QStyleOption palOpt;
    palOpt.palette = pal;
    t.dark = option ? StyleConfig::isDarkOption(&palOpt) : StyleConfig::isDarkOption(nullptr);
    const QColor fallbackWindow = t.dark ? QColor(27, 32, 49) : QColor(255, 255, 255);
    const QColor fallbackBase = t.dark ? QColor(31, 37, 64) : QColor(255, 255, 255);
    const QColor fallbackButton = t.dark ? QColor(38, 45, 76) : QColor(238, 240, 245);
    const QColor fallbackText = t.dark ? QColor(232, 235, 244) : s_ink;

    auto validColor = [](const QColor &c, const QColor &fb) {
        return c.isValid() ? c : fb;
    };

    t.windowBg = validColor(pal.color(QPalette::Active, QPalette::Window), fallbackWindow);
    t.baseBg = validColor(pal.color(QPalette::Active, QPalette::Base), fallbackBase);
    t.buttonBg = validColor(pal.color(QPalette::Active, QPalette::Button), fallbackButton);
    t.text = validColor(pal.color(QPalette::Active, QPalette::WindowText), fallbackText);
    t.disabledText = validColor(pal.color(QPalette::Disabled, QPalette::ButtonText), t.dark ? QColor(111, 120, 146) : QColor(154, 160, 178));

    t.accent = validColor(pal.color(QPalette::Active, QPalette::Highlight), s_defaultSapphire);
    t.accent.setAlpha(255);
    t.accentText = validColor(pal.color(QPalette::Active, QPalette::HighlightedText), Qt::white);
    t.accentText.setAlpha(255);

    t.highContrast = (t.windowBg.rgb() == QColor(Qt::black).rgb() && t.text.rgb() == QColor(Qt::white).rgb())
        || (StyleConfig::contrastRatio(t.windowBg, t.text) >= 19.0
            && (t.windowBg.rgb() == QColor(Qt::black).rgb() || t.windowBg.rgb() == QColor(Qt::white).rgb()));

    t.primaryStops = StyleConfig::accentGradientStops(t.accent, t.accentText, 4.5);

    SchemeTokens fallbackScheme;
    const SchemeTokens &scheme = resolveSchemeTokens(config, fallbackScheme);
    const bool schemeMatches = schemeMatchesOptionPalette(pal, scheme);

    QColor mutedCandidate;
    if (schemeMatches && scheme.windowActive.inactiveText.isValid()) {
        mutedCandidate = scheme.windowActive.inactiveText;
    } else {
        const QColor placeholder = pal.color(QPalette::Active, QPalette::PlaceholderText);
        if (placeholder.isValid() && placeholder.alpha() > 0) {
            const QColor composited = placeholder.alpha() < 255
                ? mixColors(t.windowBg, QColor(placeholder.red(), placeholder.green(), placeholder.blue()), placeholder.alphaF())
                : placeholder;
            if (composited.rgb() != t.text.rgb()) {
                mutedCandidate = composited;
            }
        }
        if (!mutedCandidate.isValid()) {
            mutedCandidate = mixColors(t.windowBg, t.text, t.highContrast ? 0.84 : 0.70);
        }
    }
    mutedCandidate.setAlpha(255);
    t.mutedText = ensureContrast(mutedCandidate, t.windowBg, 4.5, t.dark);

    if (schemeMatches) {
        const QColor kFocus = scheme.buttonActive.focusDecoration;
        const QColor kHover = scheme.buttonActive.hoverDecoration;
        t.focusColor = kFocus.isValid() ? kFocus : t.accent;
        t.hoverAccent = kHover.isValid() ? kHover : t.accent;
    } else {
        t.hoverAccent = t.dark && t.accent.rgb() == s_defaultSapphire.rgb() ? QColor(91, 157, 255) : t.accent;
        if (t.dark && t.accent.rgb() == s_defaultSapphire.rgb() && !t.highContrast) {
            t.focusColor = s_darkFocusSapphire;
        } else {
            t.focusColor = ensureContrast(t.accent, t.windowBg, t.highContrast ? 4.5 : 3.0, t.dark);
        }
    }
    t.focusColor = ensureContrast(t.focusColor, t.windowBg, t.highContrast ? 4.5 : 3.0, t.dark);
    if (t.highContrast) {
        t.hoverAccent = ensureContrast(t.hoverAccent, t.windowBg, 4.5, t.dark);
    }

    if (t.highContrast) {
        t.border = withAlpha(Qt::white, 0.55);
        t.borderStrong = t.hoverAccent;
        t.disabledFill = QColor(18, 20, 30);
        t.disabledBorder = withAlpha(Qt::white, 0.25);
        t.track = withAlpha(Qt::white, 0.35);
        t.selectedRowBg = t.accent;
        t.selectedRowText = t.accentText;
        t.scrollThumbRest = withAlpha(Qt::white, 0.72);
        t.scrollThumbHover = t.hoverAccent;
        t.scrollThumbPress = Qt::white;
    } else if (t.dark) {
        t.border = withAlpha(Qt::white, 0.12);
        t.borderStrong = withAlpha(Qt::white, 0.28);
        t.disabledFill = withAlpha(Qt::white, 0.04);
        t.disabledBorder = withAlpha(Qt::white, 0.07);
        t.track = withAlpha(Qt::white, 0.16);
        const QColor tintSrc = t.accent.rgb() == s_defaultSapphire.rgb() ? QColor(91, 157, 255) : t.accent;
        t.selectedRowBg = withAlpha(tintSrc, 0.20);
        const QColor blendedRow = mixColors(t.baseBg, tintSrc, 0.20);
        t.selectedRowText = t.accent.rgb() == s_defaultSapphire.rgb() ? s_darkSoftRowText : ensureContrast(s_darkSoftRowText, blendedRow, 4.5, true);
        t.scrollThumbRest = withAlpha(Qt::white, 0.30);
        t.scrollThumbHover = withAlpha(Qt::white, 0.50);
        t.scrollThumbPress = withAlpha(Qt::white, 0.66);
    } else {
        t.border = withAlpha(s_ink, 0.14);
        t.borderStrong = withAlpha(s_ink, 0.32);
        t.disabledFill = withAlpha(s_ink, 0.03);
        t.disabledBorder = withAlpha(s_ink, 0.08);
        t.track = withAlpha(s_ink, 0.14);
        t.selectedRowBg = withAlpha(t.accent, 0.12);
        const QColor blendedRow = mixColors(t.baseBg, t.accent, 0.12);
        t.selectedRowText = t.accent.rgb() == s_defaultSapphire.rgb() ? s_lightSoftRowText : ensureContrast(t.accent, blendedRow, 4.5, false);
        t.scrollThumbRest = withAlpha(s_ink, 0.30);
        t.scrollThumbHover = withAlpha(s_ink, 0.48);
        t.scrollThumbPress = withAlpha(s_ink, 0.62);
    }

    return t;
}

bool drawPrimitiveElement(const QProxyStyle *style,
                          QStyle::PrimitiveElement element,
                          const QStyleOption *option,
                          QPainter *painter,
                          const QWidget *widget,
                          const StyleConfig *config,
                          TransitionRegistry *transitions,
                          bool widgetHasFocusFrame)
{
    if (!option || !painter) {
        return false;
    }

    switch (element) {
    case QStyle::PE_PanelMenu: {
        const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);
        drawPopupSurface(painter, option->rect, pt);
        return true;
    }

    case QStyle::PE_FrameMenu: {
        const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);
        drawPopupFrame(painter, option->rect, pt);
        return true;
    }

    case QStyle::PE_PanelTipLabel: {
        const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, true);
        drawPopupSurface(painter, option->rect, pt);
        return true;
    }

    case QStyle::PE_PanelButtonCommand: {
        const auto *btnOpt = qstyleoption_cast<const QStyleOptionButton *>(option);
        const bool flat = btnOpt && btnOpt->features.testFlag(QStyleOptionButton::Flat);
        const bool isDefault = btnOpt && btnOpt->features.testFlag(QStyleOptionButton::DefaultButton);
        drawButtonPanel(painter, option->rect, option, widget, config, transitions, {isDefault && !flat, flat, false, true});
        return true;
    }

    case QStyle::PE_PanelButtonTool: {
        const bool autoRaise = option->state.testFlag(QStyle::State_AutoRaise);
        drawButtonPanel(painter, option->rect, option, widget, config, transitions, {false, autoRaise, true, true});
        return true;
    }

    case QStyle::PE_FrameFocusRect: {
        if (!option->state.testFlag(QStyle::State_HasFocus)) {
            return true;
        }
        if (widgetHasFocusFrame) {
            return true;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        if (isItemViewWidget(widget)) {
            const QRectF r = QRectF(option->rect).adjusted(1.0, 1.0, -1.0, -1.0);
            drawFocusRing(painter, r, 6.0, t.focusColor, 2.0);
            return true;
        }
        if (qobject_cast<const QPushButton *>(widget)) {
            const QRectF r = QRectF(option->rect).adjusted(1.0, 1.0, -1.0, -1.0);
            drawFocusRing(painter, r, 8.5, t.focusColor, 2.0);
            return true;
        }
        const bool isQuick = isQuickStyleObject(option, widget);
        if ((!option->styleObject || isQuick) && canExpandOutsideRect(painter, option->rect, 4)) {
            const QRectF r = QRectF(option->rect).adjusted(-3.0, -3.0, 3.0, 3.0);
            drawFocusRing(painter, r, 13.0, t.focusColor, 2.0);
        } else {
            const QRectF r = QRectF(option->rect).adjusted(1.0, 1.0, -1.0, -1.0);
            const qreal radius = (isQuick && std::min(option->rect.width(), option->rect.height()) >= 28) ? 9.0 : 8.0;
            drawFocusRing(painter, r, radius, t.focusColor, 2.0);
        }
        return true;
    }

    case QStyle::PE_PanelLineEdit: {
        if (isEmbeddedEdit(widget)) {
            return true;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawLineEditSurface(painter, option->rect, option, t, true);
        return true;
    }

    case QStyle::PE_FrameLineEdit: {
        if (isEmbeddedEdit(widget)) {
            return true;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawLineEditBorder(painter, option->rect, option, widget, t, transitions);
        return true;
    }

    case QStyle::PE_IndicatorCheckBox: {
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool enabled = option->state.testFlag(QStyle::State_Enabled);
        const bool hovered = enabled && option->state.testFlag(QStyle::State_MouseOver);
        const bool on = option->state.testFlag(QStyle::State_On);
        const bool mixed = option->state.testFlag(QStyle::State_NoChange);
        const bool active = on || mixed;
        QWidget *animWidget = transitionTargetWidget(widget);

        const qreal hoverT = transitions ? transitions->progress(animWidget, TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);
        const qreal toggleT = transitions ? transitions->progress(animWidget, TransitionKind::Toggle, active) : (active ? 1.0 : 0.0);

        const qreal dpr = painterDpr(painter);
        const qreal borderW = snappedBoldBorder(dpr);
        const QRectF optionRect(option->rect);
        const qreal side = std::min(optionRect.width(), optionRect.height());
        const QRectF rawBox(optionRect.center().x() - side * 0.5, optionRect.center().y() - side * 0.5, side, side);
        const QRectF box = insetRectForStroke(painter, rawBox, borderW);
        const qreal radius = std::min(6.0, std::min(box.width(), box.height()) * 0.5);

        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);

        const QColor uncheckedFill = enabled ? t.baseBg : t.disabledFill;
        const QColor uncheckedBorder = enabled ? mixColors(t.borderStrong, t.hoverAccent, hoverT) : t.disabledBorder;

        if (!enabled && !active) {
            paintSculptedSurface(painter, box, radius, uncheckedFill, uncheckedFill, uncheckedBorder, borderW, Qt::transparent, Qt::transparent);
            painter->restore();
            return true;
        }

        const QColor activeTop = enabled ? t.primaryStops.top : mixColors(t.primaryStops.top, t.windowBg, 0.45);
        const QColor activeBot = enabled ? t.primaryStops.bottom : mixColors(t.primaryStops.bottom, t.windowBg, 0.45);
        const QColor topFill = mixColors(uncheckedFill, activeTop, toggleT);
        const QColor botFill = mixColors(uncheckedFill, activeBot, toggleT);
        const QColor borderColor = toggleT > 0.5 ? QColor(Qt::transparent) : uncheckedBorder;
        const QColor rim = (!t.highContrast && enabled && toggleT > 0.05) ? withAlpha(Qt::white, 0.24 * toggleT) : QColor(Qt::transparent);

        paintSculptedSurface(painter, box, radius, topFill, botFill, borderColor, hasPaint(borderColor) ? borderW : 0.0, rim, Qt::transparent);

        if (toggleT > 0.05) {
            QColor glyphColor = enabled ? t.accentText : t.disabledText;
            glyphColor.setAlphaF(glyphColor.alphaF() * toggleT);
            if (mixed) {
                const qreal dashW = box.width() * 0.52;
                const qreal dashH = std::max(2.0, box.height() * 0.13);
                const QRectF dash(box.center().x() - dashW * 0.5, box.center().y() - dashH * 0.5, dashW, dashH);
                painter->setPen(Qt::NoPen);
                painter->setBrush(glyphColor);
                painter->drawRoundedRect(dash, dashH * 0.5, dashH * 0.5);
            } else {
                QTransform xf;
                xf.translate(box.left(), box.top());
                xf.scale(box.width() / 24.0, box.height() / 24.0);
                QPainterPath mark;
                mark.moveTo(5.0, 12.2);
                mark.lineTo(9.8, 16.8);
                mark.lineTo(19.0, 7.2);
                painter->setPen(QPen(glyphColor, std::max(1.8, box.width() * 0.13), Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
                painter->setBrush(Qt::NoBrush);
                painter->drawPath(xf.map(mark));
            }
        }
        painter->restore();
        return true;
    }

    case QStyle::PE_IndicatorRadioButton: {
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool enabled = option->state.testFlag(QStyle::State_Enabled);
        const bool hovered = enabled && option->state.testFlag(QStyle::State_MouseOver);
        const bool on = option->state.testFlag(QStyle::State_On);
        QWidget *animWidget = transitionTargetWidget(widget);

        const qreal hoverT = transitions ? transitions->progress(animWidget, TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);
        const qreal toggleT = transitions ? transitions->progress(animWidget, TransitionKind::Toggle, on) : (on ? 1.0 : 0.0);

        const qreal dpr = painterDpr(painter);
        const qreal borderW = snappedBoldBorder(dpr);
        const QRectF optionRect(option->rect);
        const qreal side = std::min(optionRect.width(), optionRect.height());
        const QRectF rawCircle(optionRect.center().x() - side * 0.5, optionRect.center().y() - side * 0.5, side, side);
        const QRectF insetCircle = insetRectForStroke(painter, rawCircle, borderW);
        const QRectF circle(insetCircle.left(), insetCircle.top(), std::max(2.0, insetCircle.width()), std::max(2.0, insetCircle.height()));

        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);

        const QColor uncheckedFill = enabled ? t.baseBg : t.disabledFill;
        const QColor uncheckedBorder = enabled ? mixColors(t.borderStrong, t.hoverAccent, hoverT) : t.disabledBorder;
        const QColor activeTop = enabled ? t.primaryStops.top : mixColors(t.primaryStops.top, t.windowBg, 0.45);
        const QColor activeBot = enabled ? t.primaryStops.bottom : mixColors(t.primaryStops.bottom, t.windowBg, 0.45);
        const QColor topFill = mixColors(uncheckedFill, activeTop, toggleT);
        const QColor botFill = mixColors(uncheckedFill, activeBot, toggleT);

        QLinearGradient grad(circle.topLeft(), circle.bottomLeft());
        grad.setColorAt(0.0, topFill);
        grad.setColorAt(1.0, botFill);
        painter->setBrush(grad);
        if (toggleT > 0.5) {
            painter->setPen(Qt::NoPen);
        } else {
            painter->setPen(QPen(uncheckedBorder, borderW));
        }
        painter->drawEllipse(circle);

        if (!t.highContrast && enabled && toggleT > 0.05) {
            drawCircleTopCrescent(painter, circle, withAlpha(Qt::white, 0.24 * toggleT), hairline(dpr));
        }

        if (toggleT > 0.05) {
            const qreal dotSize = circle.width() * 0.42 * (0.5 + 0.5 * toggleT);
            QColor dotColor = enabled ? t.accentText : t.disabledText;
            dotColor.setAlphaF(dotColor.alphaF() * toggleT);
            painter->setPen(Qt::NoPen);
            painter->setBrush(dotColor);
            painter->drawEllipse(circle.center(), dotSize * 0.5, dotSize * 0.5);
        }
        painter->restore();
        return true;
    }

    case QStyle::PE_FrameTabBarBase: {
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const auto *baseOpt = qstyleoption_cast<const QStyleOptionTabBarBase *>(option);
        const QTabBar::Shape shape = baseOpt ? baseOpt->shape : QTabBar::RoundedNorth;
        painter->save();
        painter->setPen(Qt::NoPen);
        painter->setBrush(t.border);
        painter->drawRect(tabBaselineRect(painter, QRectF(option->rect), shape));
        painter->restore();
        return true;
    }

    case QStyle::PE_PanelItemViewItem: {
        const auto *vOpt = qstyleoption_cast<const QStyleOptionViewItem *>(option);
        const bool selected = option->state.testFlag(QStyle::State_Selected);
        const bool hovered = option->state.testFlag(QStyle::State_MouseOver);
        const bool alternate = vOpt && vOpt->features.testFlag(QStyleOptionViewItem::Alternate);
        const bool hasCustomBrush = vOpt && vOpt->backgroundBrush.style() != Qt::NoBrush;
        if (!selected && !hovered && !alternate && !hasCustomBrush) {
            return true;
        }

        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool rtl = option->direction == Qt::RightToLeft;
        const QStyleOptionViewItem::ViewItemPosition pos = vOpt ? vOpt->viewItemPosition : QStyleOptionViewItem::OnlyOne;

        bool tl = true;
        bool tr = true;
        bool br = true;
        bool bl = true;
        qreal leftInset = 2.0;
        qreal rightInset = 2.0;
        if (pos == QStyleOptionViewItem::Beginning) {
            tl = !rtl;
            bl = !rtl;
            tr = rtl;
            br = rtl;
            if (rtl) {
                leftInset = 0.0;
            } else {
                rightInset = 0.0;
            }
        } else if (pos == QStyleOptionViewItem::Middle) {
            tl = tr = br = bl = false;
            leftInset = 0.0;
            rightInset = 0.0;
        } else if (pos == QStyleOptionViewItem::End) {
            tl = rtl;
            bl = rtl;
            tr = !rtl;
            br = !rtl;
            if (rtl) {
                rightInset = 0.0;
            } else {
                leftInset = 0.0;
            }
        }

        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);
        if (hasCustomBrush && !selected) {
            painter->fillRect(option->rect, vOpt->backgroundBrush);
        } else if (alternate && !selected && !hovered) {
            painter->fillRect(option->rect, option->palette.alternateBase());
        }

        if (selected || hovered) {
            const QRectF rowRect = QRectF(option->rect).adjusted(leftInset, 1.0, -rightInset, -1.0);
            const QColor fill = selected ? t.selectedRowBg : (t.dark ? withAlpha(Qt::white, 0.06) : withAlpha(s_ink, 0.05));
            const QPainterPath path = roundedPathSelective(rowRect, 8.0, tl, tr, br, bl);
            painter->setPen(Qt::NoPen);
            painter->setBrush(fill);
            painter->drawPath(path);
        }
        painter->restore();
        return true;
    }

    default:
        Q_UNUSED(style)
        return false;
    }
}

bool drawControlElement(const QProxyStyle *style,
                        QStyle::ControlElement element,
                        const QStyleOption *option,
                        QPainter *painter,
                        const QWidget *widget,
                        const StyleConfig *config,
                        TransitionRegistry *transitions,
                        bool widgetHasFocusFrame)
{
    if (!option || !painter) {
        return false;
    }

    switch (element) {
    case QStyle::CE_PushButton: {
        const auto *btnOpt = qstyleoption_cast<const QStyleOptionButton *>(option);
        if (!btnOpt) {
            return false;
        }
        drawControlElement(style, QStyle::CE_PushButtonBevel, btnOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        QStyleOptionButton labelOpt(*btnOpt);
        if (style) {
            labelOpt.rect = style->subElementRect(QStyle::SE_PushButtonContents, btnOpt, widget);
        }
        drawControlElement(style, QStyle::CE_PushButtonLabel, &labelOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        if (btnOpt->state.testFlag(QStyle::State_HasFocus)) {
            QStyleOptionFocusRect focusOpt;
            focusOpt.QStyleOption::operator=(*btnOpt);
            if (isQuickStyleObject(btnOpt, widget)) {
                focusOpt.rect = btnOpt->rect;
            } else if (style) {
                focusOpt.rect = style->subElementRect(QStyle::SE_PushButtonFocusRect, btnOpt, widget);
            }
            drawPrimitiveElement(style, QStyle::PE_FrameFocusRect, &focusOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        }
        return true;
    }

    case QStyle::CE_PushButtonBevel: {
        const auto *btnOpt = qstyleoption_cast<const QStyleOptionButton *>(option);
        if (!btnOpt) {
            return false;
        }
        drawPrimitiveElement(style, QStyle::PE_PanelButtonCommand, btnOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        if (btnOpt->features.testFlag(QStyleOptionButton::HasMenu)) {
            const ControlTokens t = resolveControlTokens(option, config, widget);
            const bool isPrimary = usesPrimaryButtonFill(btnOpt);
            const QColor arrowColor = !btnOpt->state.testFlag(QStyle::State_Enabled) ? t.disabledText : (isPrimary ? t.accentText : t.text);
            const int menuW = style ? style->pixelMetric(QStyle::PM_MenuButtonIndicator, btnOpt, widget) : 14;
            const int margin = 8;
            const QRectF arrowBox(btnOpt->direction == Qt::RightToLeft ? btnOpt->rect.left() + margin : btnOpt->rect.right() - margin - menuW,
                                  btnOpt->rect.top(),
                                  menuW,
                                  btnOpt->rect.height());
            drawChevron(painter, arrowBox, 12.0, 0, arrowColor, 1.6);
        }
        return true;
    }

    case QStyle::CE_PushButtonLabel: {
        const auto *btnOpt = qstyleoption_cast<const QStyleOptionButton *>(option);
        if (!btnOpt || !style || !style->baseStyle()) {
            return false;
        }
        QStyleOptionButton copy(*btnOpt);
        if (usesPrimaryButtonFill(btnOpt) && btnOpt->state.testFlag(QStyle::State_Enabled)) {
            const ControlTokens t = resolveControlTokens(option, config, widget);
            copy.palette.setColor(QPalette::All, QPalette::ButtonText, t.accentText);
            copy.palette.setColor(QPalette::All, QPalette::WindowText, t.accentText);
        }
        style->baseStyle()->drawControl(QStyle::CE_PushButtonLabel, &copy, painter, widget);
        return true;
    }

    case QStyle::CE_FocusFrame: {
        const auto *frame = qobject_cast<const QFocusFrame *>(widget);
        const QWidget *target = frame ? frame->widget() : widget;
        const qreal focusT = transitions ? transitions->progress(const_cast<QWidget *>(target), TransitionKind::Focus, true) : 1.0;
        if (focusT <= 0.01) {
            return true;
        }
        const ControlTokens t = resolveControlTokens(option, config, target ? target : widget);
        const QColor ringColor = withAlpha(t.focusColor, focusT);
        const bool compactControl = target && (target->inherits("QCheckBox") || target->inherits("QRadioButton") || target->inherits("QSlider"));
        const qreal radius = compactControl ? 11.0 : 13.0;
        const QRectF strokeRect = QRectF(option->rect).adjusted(1.0, 1.0, -1.0, -1.0);
        drawFocusRing(painter, strokeRect, radius, ringColor, 2.0);
        return true;
    }

    case QStyle::CE_ProgressBar: {
        const auto *pbOpt = qstyleoption_cast<const QStyleOptionProgressBar *>(option);
        if (!pbOpt) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool enabled = pbOpt->state.testFlag(QStyle::State_Enabled);
        const bool showText = pbOpt->textVisible && !pbOpt->text.isEmpty() && pbOpt->rect.height() > 14;
        const bool rtl = pbOpt->direction == Qt::RightToLeft;

        QRectF groove(pbOpt->rect);
        QRectF labelRect;
        if (showText) {
            const QFontMetrics fm(pbOpt->fontMetrics);
            const qreal labelW = std::max(fm.horizontalAdvance(QStringLiteral("100%")), fm.horizontalAdvance(pbOpt->text)) + 6.0;
            const qreal gap = 8.0;
            if (groove.width() > labelW + gap + 24.0) {
                if (rtl) {
                    labelRect = QRectF(groove.left(), groove.top(), labelW, groove.height());
                    groove.setLeft(groove.left() + labelW + gap);
                } else {
                    labelRect = QRectF(groove.right() - labelW, groove.top(), labelW, groove.height());
                    groove.setRight(groove.right() - labelW - gap);
                }
            }
        }

        drawProgressCapsule(painter, groove, pbOpt, t, true, true);

        if (!labelRect.isEmpty()) {
            painter->save();
            painter->setPen(enabled ? t.mutedText : t.disabledText);
            painter->drawText(labelRect, Qt::AlignVCenter | (rtl ? Qt::AlignLeft : Qt::AlignRight), pbOpt->text);
            painter->restore();
        }
        return true;
    }

    case QStyle::CE_ProgressBarGroove: {
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawProgressCapsule(painter, QRectF(option->rect), nullptr, t, true, false);
        return true;
    }

    case QStyle::CE_ProgressBarContents: {
        const auto *pbOpt = qstyleoption_cast<const QStyleOptionProgressBar *>(option);
        if (!pbOpt) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawProgressCapsule(painter, QRectF(option->rect), pbOpt, t, false, true);
        return true;
    }

    case QStyle::CE_ProgressBarLabel: {
        const auto *pbOpt = qstyleoption_cast<const QStyleOptionProgressBar *>(option);
        if (!pbOpt || !pbOpt->textVisible || pbOpt->text.isEmpty()) {
            return true;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        painter->save();
        painter->setPen(pbOpt->state.testFlag(QStyle::State_Enabled) ? t.mutedText : t.disabledText);
        painter->drawText(pbOpt->rect, Qt::AlignCenter, pbOpt->text);
        painter->restore();
        return true;
    }

    case QStyle::CE_TabBarTab: {
        const auto *tabOpt = qstyleoption_cast<const QStyleOptionTab *>(option);
        if (!tabOpt) {
            return false;
        }
        drawControlElement(style, QStyle::CE_TabBarTabShape, tabOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        drawControlElement(style, QStyle::CE_TabBarTabLabel, tabOpt, painter, widget, config, transitions, widgetHasFocusFrame);
        return true;
    }

    case QStyle::CE_TabBarTabShape: {
        const auto *tabOpt = qstyleoption_cast<const QStyleOptionTab *>(option);
        if (!tabOpt) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool enabled = tabOpt->state.testFlag(QStyle::State_Enabled);
        const bool selected = tabOpt->state.testFlag(QStyle::State_Selected);
        const bool hovered = enabled && tabOpt->state.testFlag(QStyle::State_MouseOver);
        const qreal hoverT = transitions ? transitions->progress(transitionTargetWidget(widget), TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);

        const QRectF r(tabOpt->rect);
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);
        painter->setPen(Qt::NoPen);

        if (!selected && hoverT > 0.01) {
            const QColor wash = t.dark ? withAlpha(Qt::white, 0.06 * hoverT) : withAlpha(s_ink, 0.05 * hoverT);
            painter->setBrush(wash);
            painter->drawRoundedRect(r.adjusted(2.0, 2.0, -2.0, -4.0), 7.0, 7.0);
        }

        // Baseline hairline across tab span
        painter->setBrush(t.border);
        const QTabBar::Shape shape = tabOpt->shape;
        painter->drawRect(tabBaselineRect(painter, r, shape));

        const bool south = (shape == QTabBar::RoundedSouth || shape == QTabBar::TriangularSouth);
        const bool west = (shape == QTabBar::RoundedWest || shape == QTabBar::TriangularWest);
        const bool east = (shape == QTabBar::RoundedEast || shape == QTabBar::TriangularEast);

        if (selected) {
            const QColor indicator = enabled ? (t.highContrast ? t.focusColor : t.accent) : t.disabledBorder;
            painter->setBrush(indicator);
            const qreal thick = 3.0;
            const qreal inset = std::min<qreal>(6.0, std::min(r.width(), r.height()) * 0.2);
            QRectF bar;
            if (south) {
                bar = QRectF(r.left() + inset, r.top(), std::max(4.0, r.width() - 2.0 * inset), thick);
            } else if (west) {
                bar = QRectF(r.right() - thick, r.top() + inset, thick, std::max(4.0, r.height() - 2.0 * inset));
            } else if (east) {
                bar = QRectF(r.left(), r.top() + inset, thick, std::max(4.0, r.height() - 2.0 * inset));
            } else {
                bar = QRectF(r.left() + inset, r.bottom() - thick, std::max(4.0, r.width() - 2.0 * inset), thick);
            }
            painter->drawRoundedRect(bar, 1.5, 1.5);
        }
        painter->restore();
        return true;
    }

    case QStyle::CE_TabBarTabLabel: {
        const auto *tabOpt = qstyleoption_cast<const QStyleOptionTab *>(option);
        if (!tabOpt || !style || !style->baseStyle()) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool selected = tabOpt->state.testFlag(QStyle::State_Selected);
        const bool enabled = tabOpt->state.testFlag(QStyle::State_Enabled);
        QStyleOptionTab copy(*tabOpt);
        copy.palette.setColor(QPalette::All, QPalette::WindowText, !enabled ? t.disabledText : (selected ? t.text : t.mutedText));
        copy.palette.setColor(QPalette::All, QPalette::ButtonText, !enabled ? t.disabledText : (selected ? t.text : t.mutedText));
        if (selected) {
            painter->save();
            QFont f = painter->font();
            f.setWeight(QFont::Bold);
            painter->setFont(f);
            style->baseStyle()->drawControl(QStyle::CE_TabBarTabLabel, &copy, painter, widget);
            painter->restore();
        } else {
            style->baseStyle()->drawControl(QStyle::CE_TabBarTabLabel, &copy, painter, widget);
        }
        return true;
    }

    case QStyle::CE_ItemViewItem: {
        const auto *vOpt = qstyleoption_cast<const QStyleOptionViewItem *>(option);
        if (!vOpt || !style || !style->baseStyle()) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        QStyleOptionViewItem copy(*vOpt);
        if (copy.palette.color(QPalette::Active, QPalette::Window).alpha() == 0 && widget && widget->window() && widget->window() != widget) {
            const QPalette winPal = widget->window()->palette();
            if (winPal.color(QPalette::Active, QPalette::Window).alpha() > 0) {
                copy.palette.setColor(QPalette::All, QPalette::Window, winPal.color(QPalette::Active, QPalette::Window));
                copy.palette.setColor(QPalette::All, QPalette::Base, winPal.color(QPalette::Active, QPalette::Base));
            }
        }
        if (copy.state.testFlag(QStyle::State_Selected) && !t.highContrast) {
            copy.palette.setColor(QPalette::All, QPalette::HighlightedText, t.selectedRowText);
        }
        style->baseStyle()->drawControl(QStyle::CE_ItemViewItem, &copy, painter, widget);
        return true;
    }

    case QStyle::CE_ShapedFrame: {
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return false;
        }
        if (widget && widget->inherits("QTipLabel")) {
            return true;
        }
        if (PopupHelper::isComboPopupContainer(widget)) {
            const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);
            drawPopupSurface(painter, option->rect, pt);
            return true;
        }
        if (PopupHelper::isTooltipPopup(widget)) {
            const auto *frameOpt = qstyleoption_cast<const QStyleOptionFrame *>(option);
            if (frameOpt && frameOpt->frameShape == QFrame::NoFrame) {
                return false;
            }
            const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, true);
            drawPopupSurface(painter, option->rect, pt);
            return true;
        }
        if (PopupHelper::isComboPopupChild(widget)) {
            return true;
        }
        if (qobject_cast<const QTextEdit *>(widget) != nullptr || qobject_cast<const QPlainTextEdit *>(widget) != nullptr) {
            const auto *frameOpt = qstyleoption_cast<const QStyleOptionFrame *>(option);
            if (frameOpt && frameOpt->frameShape == QFrame::StyledPanel) {
                const ControlTokens t = resolveControlTokens(option, config, widget);
                const bool enabled = option->state.testFlag(QStyle::State_Enabled);
                const QColor disabledBase = option->palette.color(QPalette::Disabled, QPalette::Base);
                const QColor fillColor = enabled ? t.baseBg : (disabledBase.isValid() ? disabledBase : t.disabledFill);
                drawLineEditSurfaceWithFill(painter, option->rect, option, t, fillColor);
                drawLineEditBorder(painter, option->rect, option, widget, t, transitions);
                return true;
            }
        }
        return false;
    }

    case QStyle::CE_MenuEmptyArea:
        return true;

    case QStyle::CE_MenuItem:
        return drawMenuItem(style, qstyleoption_cast<const QStyleOptionMenuItem *>(option), painter, widget, config);

    case QStyle::CE_MenuScroller:
        return drawMenuScroller(painter, qstyleoption_cast<const QStyleOptionMenuItem *>(option), widget, config);

    case QStyle::CE_MenuTearoff:
        return drawMenuTearoff(painter, qstyleoption_cast<const QStyleOptionMenuItem *>(option), widget, config);

    case QStyle::CE_ScrollBarSlider: {
        const auto *slOpt = qstyleoption_cast<const QStyleOptionSlider *>(option);
        const Qt::Orientation orient = slOpt ? slOpt->orientation : Qt::Vertical;
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawScrollBarThumb(painter, option->rect, orient, option, widget, t, transitions);
        return true;
    }

    case QStyle::CE_ScrollBarAddLine:
    case QStyle::CE_ScrollBarSubLine:
    case QStyle::CE_ScrollBarAddPage:
    case QStyle::CE_ScrollBarSubPage:
        return true;

    default:
        return false;
    }
}

bool drawComplexControlElement(const QProxyStyle *style,
                               QStyle::ComplexControl control,
                               const QStyleOptionComplex *option,
                               QPainter *painter,
                               const QWidget *widget,
                               const StyleConfig *config,
                               TransitionRegistry *transitions)
{
    if (!option || !painter) {
        return false;
    }

    switch (control) {
    case QStyle::CC_ToolButton: {
        const auto *tbOpt = qstyleoption_cast<const QStyleOptionToolButton *>(option);
        if (!tbOpt || !style) {
            return false;
        }
        const QRect buttonRect = style->subControlRect(QStyle::CC_ToolButton, tbOpt, QStyle::SC_ToolButton, widget);
        const QRect menuRect = style->subControlRect(QStyle::CC_ToolButton, tbOpt, QStyle::SC_ToolButtonMenu, widget);

        QStyleOptionToolButton panelOpt(*tbOpt);
        if (tbOpt->subControls.testFlag(QStyle::SC_ToolButton)) {
            panelOpt.rect = tbOpt->subControls.testFlag(QStyle::SC_ToolButtonMenu) ? tbOpt->rect : buttonRect;
            drawPrimitiveElement(style, QStyle::PE_PanelButtonTool, &panelOpt, painter, widget, config, transitions, false);
        }

        QStyleOptionToolButton labelOpt(*tbOpt);
        labelOpt.rect = buttonRect;
        if (style->baseStyle()) {
            if (tbOpt->state.testFlag(QStyle::State_On) && tbOpt->state.testFlag(QStyle::State_Enabled)) {
                const ControlTokens t = resolveControlTokens(option, config, widget);
                labelOpt.palette.setColor(QPalette::All, QPalette::ButtonText, t.accentText);
                labelOpt.palette.setColor(QPalette::All, QPalette::WindowText, t.accentText);
            }
            style->baseStyle()->drawControl(QStyle::CE_ToolButtonLabel, &labelOpt, painter, widget);
        }

        if (tbOpt->subControls.testFlag(QStyle::SC_ToolButtonMenu) && !menuRect.isEmpty()) {
            const ControlTokens t = resolveControlTokens(option, config, widget);
            const QColor arrowColor =
                tbOpt->state.testFlag(QStyle::State_Enabled) ? (tbOpt->state.testFlag(QStyle::State_On) ? t.accentText : t.text) : t.disabledText;
            drawChevron(painter, QRectF(menuRect), 10.0, 0, arrowColor, 1.6);
        }
        return true;
    }

    case QStyle::CC_ComboBox: {
        const auto *cbOpt = qstyleoption_cast<const QStyleOptionComboBox *>(option);
        if (!cbOpt || !style) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        if (cbOpt->frame) {
            if (cbOpt->editable) {
                drawLineEditSurface(painter, cbOpt->rect, cbOpt, t, true);
                drawLineEditBorder(painter, cbOpt->rect, cbOpt, widget, t, transitions);
            } else {
                drawButtonPanel(painter, cbOpt->rect, cbOpt, widget, config, transitions, {false, false, false, false});
            }
        }
        if (cbOpt->subControls.testFlag(QStyle::SC_ComboBoxArrow)) {
            const QRect arrowRect = style->subControlRect(QStyle::CC_ComboBox, cbOpt, QStyle::SC_ComboBoxArrow, widget);
            const QColor chevronColor = cbOpt->state.testFlag(QStyle::State_Enabled) ? t.text : t.disabledText;
            drawChevron(painter, QRectF(arrowRect), 14.0, 0, chevronColor, 1.8);
        }
        return true;
    }

    case QStyle::CC_SpinBox: {
        const auto *sbOpt = qstyleoption_cast<const QStyleOptionSpinBox *>(option);
        if (!sbOpt || !style) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        if (sbOpt->frame) {
            drawLineEditSurface(painter, sbOpt->rect, sbOpt, t, true);
        }

        const QRect upRect = style->subControlRect(QStyle::CC_SpinBox, sbOpt, QStyle::SC_SpinBoxUp, widget);
        const QRect downRect = style->subControlRect(QStyle::CC_SpinBox, sbOpt, QStyle::SC_SpinBoxDown, widget);
        const QRect editRect = style->subControlRect(QStyle::CC_SpinBox, sbOpt, QStyle::SC_SpinBoxEditField, widget);
        const bool enabled = sbOpt->state.testFlag(QStyle::State_Enabled);

        const QRectF upRectF(upRect);
        const QRectF downRectF(downRect);
        const QRectF editRectF(editRect);
        const qreal dpr = painterDpr(painter);
        const qreal hl = hairline(dpr);
        const QRectF fullBox = snapOuterRect(painter, QRectF(sbOpt->rect)).adjusted(hl, hl, -hl, -hl);

        if (sbOpt->frame && !upRect.isEmpty() && !downRect.isEmpty() && !editRect.isEmpty()) {
            const QPointF upCenter = upRectF.center();
            const QPointF downCenter = downRectF.center();
            const QPointF editCenter = editRectF.center();
            const bool sideBySide = std::abs(upCenter.x() - downCenter.x()) > std::abs(upCenter.y() - downCenter.y());
            const bool splitAcrossEdit =
                sideBySide && editCenter.x() > std::min(upCenter.x(), downCenter.x()) && editCenter.x() < std::max(upCenter.x(), downCenter.x());

            painter->save();
            painter->setPen(QPen(t.border, hl));
            if (splitAcrossEdit) {
                const QRectF &leftBtn = (upCenter.x() < downCenter.x()) ? upRectF : downRectF;
                const QRectF &rightBtn = (upCenter.x() < downCenter.x()) ? downRectF : upRectF;
                const qreal leftDividerX = snapStrokeCenter(painter, (leftBtn.right() + editRectF.left()) * 0.5, hl, Qt::Horizontal);
                const qreal rightDividerX = snapStrokeCenter(painter, (editRectF.right() + rightBtn.left()) * 0.5, hl, Qt::Horizontal);
                painter->drawLine(QPointF(leftDividerX, fullBox.top()), QPointF(leftDividerX, fullBox.bottom()));
                painter->drawLine(QPointF(rightDividerX, fullBox.top()), QPointF(rightDividerX, fullBox.bottom()));
            } else {
                const bool buttonsOnLeft = std::max(upCenter.x(), downCenter.x()) < editCenter.x();
                const qreal editDividerX = snapStrokeCenter(painter,
                                                            buttonsOnLeft ? (std::max(upRectF.right(), downRectF.right()) + editRectF.left()) * 0.5
                                                                          : (editRectF.right() + std::min(upRectF.left(), downRectF.left())) * 0.5,
                                                            hl,
                                                            Qt::Horizontal);
                painter->drawLine(QPointF(editDividerX, fullBox.top()), QPointF(editDividerX, fullBox.bottom()));
                if (sideBySide) {
                    const qreal btnDividerX =
                        snapStrokeCenter(painter,
                                         (std::min(upRectF.right(), downRectF.right()) + std::max(upRectF.left(), downRectF.left())) * 0.5,
                                         hl,
                                         Qt::Horizontal);
                    painter->drawLine(QPointF(btnDividerX, fullBox.top()), QPointF(btnDividerX, fullBox.bottom()));
                } else {
                    const qreal midY = snapStrokeCenter(painter,
                                                        (std::min(upRectF.bottom(), downRectF.bottom()) + std::max(upRectF.top(), downRectF.top())) * 0.5,
                                                        hl,
                                                        Qt::Vertical);
                    if (buttonsOnLeft) {
                        painter->drawLine(QPointF(fullBox.left(), midY), QPointF(editDividerX, midY));
                    } else {
                        painter->drawLine(QPointF(editDividerX, midY), QPointF(fullBox.right(), midY));
                    }
                }
            }
            painter->restore();
        }

        const bool upEnabled = enabled && sbOpt->stepEnabled.testFlag(QAbstractSpinBox::StepUpEnabled);
        const bool downEnabled = enabled && sbOpt->stepEnabled.testFlag(QAbstractSpinBox::StepDownEnabled);
        const bool upHot = upEnabled && sbOpt->activeSubControls.testFlag(QStyle::SC_SpinBoxUp)
            && (sbOpt->state.testFlag(QStyle::State_MouseOver) || sbOpt->state.testFlag(QStyle::State_Sunken));
        const bool downHot = downEnabled && sbOpt->activeSubControls.testFlag(QStyle::SC_SpinBoxDown)
            && (sbOpt->state.testFlag(QStyle::State_MouseOver) || sbOpt->state.testFlag(QStyle::State_Sunken));

        const QColor upColor = !upEnabled ? t.disabledText : (upHot ? t.accent : t.text);
        const QColor downColor = !downEnabled ? t.disabledText : (downHot ? t.accent : t.text);

        if (sbOpt->subControls.testFlag(QStyle::SC_SpinBoxUp) && !upRect.isEmpty()) {
            drawChevron(painter, QRectF(upRect), 10.0, 1, upColor, 1.7);
        }
        if (sbOpt->subControls.testFlag(QStyle::SC_SpinBoxDown) && !downRect.isEmpty()) {
            drawChevron(painter, QRectF(downRect), 10.0, 0, downColor, 1.7);
        }

        if (sbOpt->frame) {
            drawLineEditBorder(painter, sbOpt->rect, sbOpt, widget, t, transitions);
        }
        return true;
    }

    case QStyle::CC_Slider: {
        const auto *slOpt = qstyleoption_cast<const QStyleOptionSlider *>(option);
        if (!slOpt || !style) {
            return false;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        const bool enabled = slOpt->state.testFlag(QStyle::State_Enabled);
        const bool horizontal = slOpt->orientation == Qt::Horizontal;

        if (slOpt->subControls.testFlag(QStyle::SC_SliderTickmarks) && style->baseStyle()) {
            QStyleOptionSlider ticksOpt(*slOpt);
            ticksOpt.subControls = QStyle::SC_SliderTickmarks;
            style->baseStyle()->drawComplexControl(QStyle::CC_Slider, &ticksOpt, painter, widget);
        }

        const QRect grooveRaw = style->subControlRect(QStyle::CC_Slider, slOpt, QStyle::SC_SliderGroove, widget);
        const QRect handleRaw = style->subControlRect(QStyle::CC_Slider, slOpt, QStyle::SC_SliderHandle, widget);

        if (slOpt->subControls.testFlag(QStyle::SC_SliderGroove) && !grooveRaw.isEmpty()) {
            const QRectF grooveF(grooveRaw);
            const qreal thick = 6.0;
            const QRectF capsule = horizontal ? QRectF(grooveF.left(), grooveF.center().y() - thick * 0.5, grooveF.width(), thick)
                                              : QRectF(grooveF.center().x() - thick * 0.5, grooveF.top(), thick, grooveF.height());
            const qreal radius = thick * 0.5;

            painter->save();
            painter->setRenderHint(QPainter::Antialiasing, true);
            painter->setPen(Qt::NoPen);
            painter->setBrush(t.track);
            painter->drawRoundedRect(capsule, radius, radius);

            QPainterPath clip;
            clip.addRoundedRect(capsule, radius, radius);
            painter->setClipPath(clip, Qt::IntersectClip);

            const QColor fill = enabled ? (t.highContrast ? t.accent : t.primaryStops.top) : t.disabledBorder;
            painter->setBrush(fill);
            if (!handleRaw.isEmpty()) {
                const QPointF hc = QRectF(handleRaw).center();
                QRectF activeSeg;
                if (horizontal) {
                    const bool rightToLeftFill = slOpt->upsideDown;
                    activeSeg = rightToLeftFill ? QRectF(hc.x(), capsule.top(), std::max(0.0, capsule.right() - hc.x()), thick)
                                                : QRectF(capsule.left(), capsule.top(), std::max(0.0, hc.x() - capsule.left()), thick);
                } else {
                    const bool bottomToTopFill = slOpt->upsideDown;
                    activeSeg = bottomToTopFill ? QRectF(capsule.left(), hc.y(), thick, std::max(0.0, capsule.bottom() - hc.y()))
                                                : QRectF(capsule.left(), capsule.top(), thick, std::max(0.0, hc.y() - capsule.top()));
                }
                painter->drawRoundedRect(activeSeg, radius, radius);
            }
            painter->restore();
        }

        if (slOpt->subControls.testFlag(QStyle::SC_SliderHandle) && !handleRaw.isEmpty()) {
            const bool hovered = enabled && slOpt->activeSubControls.testFlag(QStyle::SC_SliderHandle) && slOpt->state.testFlag(QStyle::State_MouseOver);
            const bool sunken = enabled && slOpt->state.testFlag(QStyle::State_Sunken) && slOpt->activeSubControls.testFlag(QStyle::SC_SliderHandle);

            const qreal hoverT = transitions ? transitions->progress(transitionTargetWidget(widget), TransitionKind::Hover, hovered) : (hovered ? 1.0 : 0.0);

            const qreal baseSide = std::min(handleRaw.width(), handleRaw.height());
            const qreal maxKnob = std::max(8.0, baseSide - 1.0);
            const qreal restKnob = std::max(8.0, baseSide - 2.0);
            const qreal side = sunken ? (restKnob * 0.94) : (restKnob + (maxKnob - restKnob) * hoverT);
            const QPointF c = QRectF(handleRaw).center();
            const QRectF knob(c.x() - side * 0.5, c.y() - side * 0.5, side, side);

            painter->save();
            painter->setRenderHint(QPainter::Antialiasing, true);
            if (!t.highContrast) {
                painter->setPen(Qt::NoPen);
                painter->setBrush(QColor(0, 0, 0, t.dark ? 76 : 44));
                painter->drawEllipse(knob.translated(0.0, 1.0).adjusted(-0.5, -0.5, 0.5, 0.5));
            }
            const QColor knobFill = enabled ? QColor(Qt::white) : mixColors(Qt::white, t.windowBg, 0.40);
            const QColor knobBorder = t.highContrast ? t.focusColor : (t.dark ? QColor(0, 0, 0, 90) : withAlpha(s_ink, 0.22));
            painter->setBrush(knobFill);
            painter->setPen(QPen(knobBorder, hairline(painterDpr(painter))));
            painter->drawEllipse(knob);
            painter->restore();
        }
        return true;
    }

    case QStyle::CC_TitleBar: {
        const auto *tbOpt = qstyleoption_cast<const QStyleOptionTitleBar *>(option);
        if (!tbOpt || !style) {
            return false;
        }
        const bool active =
            (tbOpt->titleBarState & QStyle::State_Active) != 0 || (tbOpt->titleBarState & Qt::WindowActive) != 0 || tbOpt->state.testFlag(QStyle::State_Active);
        const ControlTokens t = resolveControlTokens(option, config, widget);
        SchemeTokens fallbackScheme;
        const SchemeTokens &scheme = resolveSchemeTokens(config, fallbackScheme);
        const bool schemeMatches = schemeMatchesOptionPalette(tbOpt->palette, scheme);

        QColor headerBg;
        QColor headerFg;
        if (schemeMatches && scheme.hasHeaderSet) {
            const ColorSetTokens &hdr = active ? scheme.headerActive : scheme.headerInactive;
            headerBg = hdr.background;
            headerFg = hdr.foreground;
        }
        if (!headerBg.isValid()) {
            const QPalette::ColorGroup cg = active ? QPalette::Active : QPalette::Inactive;
            const QColor winBg = tbOpt->palette.color(cg, QPalette::Window).isValid() ? tbOpt->palette.color(cg, QPalette::Window) : t.windowBg;
            const QColor btnBg = tbOpt->palette.color(cg, QPalette::Button).isValid() ? tbOpt->palette.color(cg, QPalette::Button) : t.buttonBg;
            headerBg = active ? mixColors(winBg, btnBg, 0.65) : (t.highContrast ? winBg : mixColors(winBg, btnBg, 0.30));
        }
        headerBg.setAlpha(255);
        if (!headerFg.isValid()) {
            const bool preferLighter = StyleConfig::relativeLuminance(headerBg) < 0.18;
            headerFg = ensureContrast(active ? t.text : t.mutedText, headerBg, 4.5, preferLighter);
        }
        headerFg.setAlpha(255);

        const qreal dpr = painterDpr(painter);
        painter->save();
        painter->fillRect(tbOpt->rect, headerBg);
        if (widget && tbOpt->rect.height() >= 4) {
            const qreal hl = hairline(dpr);
            const QRectF barRect(tbOpt->rect);
            painter->setPen(Qt::NoPen);
            painter->setBrush(t.border);
            painter->drawRect(QRectF(barRect.left(), snapToDevicePixel(painter, barRect.bottom(), Qt::Vertical) - hl, barRect.width(), hl));
        }

        const bool enabled = tbOpt->state.testFlag(QStyle::State_Enabled);
        if (tbOpt->subControls.testFlag(QStyle::SC_TitleBarSysMenu) && (tbOpt->titleBarFlags & Qt::WindowSystemMenuHint) && !tbOpt->icon.isNull()) {
            const QRect iconRect = style->subControlRect(QStyle::CC_TitleBar, tbOpt, QStyle::SC_TitleBarSysMenu, widget);
            if (!iconRect.isEmpty()) {
                const int extent = std::max(8, std::min(iconRect.width(), iconRect.height()) - 2);
                const QIcon::Mode mode = !enabled ? QIcon::Disabled : (active ? QIcon::Active : QIcon::Normal);
                const QPixmap pix = tbOpt->icon.pixmap(QSize(extent, extent), dpr, mode);
                const QSizeF logical = pix.deviceIndependentSize();
                const QRectF iconRectF(iconRect);
                const QPointF origin =
                    snapPointToDevicePixel(painter, QPointF(iconRectF.center().x() - logical.width() * 0.5, iconRectF.center().y() - logical.height() * 0.5));
                painter->drawPixmap(origin, pix);
            }
        }

        if (tbOpt->subControls.testFlag(QStyle::SC_TitleBarLabel) && !tbOpt->text.isEmpty()) {
            QRect labelRect = style->subControlRect(QStyle::CC_TitleBar, tbOpt, QStyle::SC_TitleBarLabel, widget);
            if (labelRect.isEmpty()) {
                labelRect = tbOpt->rect.adjusted(6, 0, -6, 0);
            }
            const QString elided = tbOpt->fontMetrics.elidedText(tbOpt->text, Qt::ElideRight, std::max(0, labelRect.width()));
            painter->setPen(enabled ? headerFg : t.disabledText);
            const Qt::Alignment align = Qt::AlignVCenter | (tbOpt->direction == Qt::RightToLeft ? Qt::AlignRight : Qt::AlignLeft);
            painter->drawText(labelRect, int(align | Qt::TextSingleLine), elided);
        }

        if (tbOpt->titleBarFlags != Qt::WindowFlags()) {
            const bool minimized = (tbOpt->titleBarState & Qt::WindowMinimized) != 0;
            const bool maximized = (tbOpt->titleBarState & Qt::WindowMaximized) != 0;
            struct TitleButtonSpec {
                QStyle::SubControl subControl;
                QStyle::StandardPixmap pixmap;
                bool visible;
            };
            const TitleButtonSpec buttons[] = {
                {QStyle::SC_TitleBarCloseButton,
                 QStyle::SP_TitleBarCloseButton,
                 (tbOpt->titleBarFlags & (Qt::WindowSystemMenuHint | Qt::WindowCloseButtonHint)) != 0},
                {QStyle::SC_TitleBarMaxButton, QStyle::SP_TitleBarMaxButton, !maximized && (tbOpt->titleBarFlags & Qt::WindowMaximizeButtonHint) != 0},
                {QStyle::SC_TitleBarMinButton, QStyle::SP_TitleBarMinButton, !minimized && (tbOpt->titleBarFlags & Qt::WindowMinimizeButtonHint) != 0},
                {QStyle::SC_TitleBarNormalButton, QStyle::SP_TitleBarNormalButton, minimized || maximized},
                {QStyle::SC_TitleBarShadeButton, QStyle::SP_TitleBarShadeButton, !minimized && (tbOpt->titleBarFlags & Qt::WindowShadeButtonHint) != 0},
                {QStyle::SC_TitleBarUnshadeButton, QStyle::SP_TitleBarUnshadeButton, minimized && (tbOpt->titleBarFlags & Qt::WindowShadeButtonHint) != 0},
                {QStyle::SC_TitleBarContextHelpButton, QStyle::SP_TitleBarContextHelpButton, (tbOpt->titleBarFlags & Qt::WindowContextHelpButtonHint) != 0},
            };

            QStyleOptionTitleBar iconOpt(*tbOpt);
            iconOpt.palette.setColor(QPalette::All, QPalette::WindowText, enabled ? headerFg : t.disabledText);
            iconOpt.palette.setColor(QPalette::All, QPalette::ButtonText, enabled ? headerFg : t.disabledText);

            for (const TitleButtonSpec &btn : buttons) {
                if (!btn.visible || !tbOpt->subControls.testFlag(btn.subControl)) {
                    continue;
                }
                const QRect btnRect = style->subControlRect(QStyle::CC_TitleBar, tbOpt, btn.subControl, widget);
                if (btnRect.isEmpty()) {
                    continue;
                }
                const bool hot = enabled && tbOpt->activeSubControls.testFlag(btn.subControl);
                const bool sunken = hot && tbOpt->state.testFlag(QStyle::State_Sunken);
                const bool hovered = hot && tbOpt->state.testFlag(QStyle::State_MouseOver);
                if (sunken || hovered) {
                    painter->save();
                    painter->setRenderHint(QPainter::Antialiasing, true);
                    const qreal side = std::min(btnRect.width(), btnRect.height());
                    const QRectF circle(QRectF(btnRect).center().x() - side * 0.5, QRectF(btnRect).center().y() - side * 0.5, side, side);
                    painter->setPen(Qt::NoPen);
                    painter->setBrush(t.dark ? withAlpha(Qt::white, sunken ? 0.18 : 0.10) : withAlpha(s_ink, sunken ? 0.14 : 0.08));
                    painter->drawEllipse(circle);
                    painter->restore();
                }
                const QIcon icon = style->standardIcon(btn.pixmap, &iconOpt, widget);
                if (!icon.isNull()) {
                    const int extent = std::max(8, std::min(btnRect.width(), btnRect.height()) - 4);
                    const QPixmap pix = icon.pixmap(QSize(extent, extent), dpr, enabled ? QIcon::Normal : QIcon::Disabled);
                    const QSizeF logical = pix.deviceIndependentSize();
                    const QRectF btnRectF(btnRect);
                    const QPointF origin =
                        snapPointToDevicePixel(painter, QPointF(btnRectF.center().x() - logical.width() * 0.5, btnRectF.center().y() - logical.height() * 0.5));
                    painter->drawPixmap(origin, pix);
                }
            }
        }

        painter->restore();
        return true;
    }

    case QStyle::CC_ScrollBar: {
        const auto *slOpt = qstyleoption_cast<const QStyleOptionSlider *>(option);
        if (!slOpt || !style) {
            return false;
        }
        if (!slOpt->subControls.testFlag(QStyle::SC_ScrollBarSlider)) {
            return true;
        }
        QRect sliderRect = style->subControlRect(QStyle::CC_ScrollBar, slOpt, QStyle::SC_ScrollBarSlider, widget);
        if (sliderRect.isEmpty()) {
            sliderRect = slOpt->rect;
        }
        const ControlTokens t = resolveControlTokens(option, config, widget);
        drawScrollBarThumb(painter, sliderRect, slOpt->orientation, option, widget, t, transitions);
        return true;
    }

    default:
        return false;
    }
}

} // namespace PlasmaFusion
