/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include "config.h"

#include <QColor>
#include <QStyle>

class QPainter;
class QProxyStyle;
class QRectF;
class QStyleOption;
class QStyleOptionComplex;
class QWidget;

namespace PlasmaFusion
{

class TransitionRegistry;

struct ControlTokens {
    bool dark = true;
    bool highContrast = false;

    QColor windowBg;
    QColor baseBg;
    QColor buttonBg;
    QColor text;
    QColor mutedText;
    QColor disabledText;
    QColor accent;
    QColor accentText;
    QColor hoverAccent;
    QColor focusColor;
    AccentGradient primaryStops;

    QColor border;
    QColor borderStrong;
    QColor disabledFill;
    QColor disabledBorder;
    QColor track;
    QColor selectedRowBg;
    QColor selectedRowText;
    QColor scrollThumbRest;
    QColor scrollThumbHover;
    QColor scrollThumbPress;
};

ControlTokens resolveControlTokens(const QStyleOption *option, const StyleConfig *config, const QWidget *widget = nullptr);

bool hasPaint(const QColor &c);
qreal dpx(const QPainter *painter);
qreal hairline(qreal dpr);
qreal snapToDevicePixel(qreal value, qreal dpr);
qreal snapToDevicePixel(const QPainter *painter, qreal value, Qt::Orientation axis);
QPointF snapPointToDevicePixel(const QPainter *painter, const QPointF &point);
qreal snapStrokeCenter(qreal value, qreal dpr, qreal strokeWidth);
qreal snapStrokeCenter(const QPainter *painter, qreal value, qreal strokeWidth, Qt::Orientation axis);
QRectF snapOuterRect(const QRectF &rect, qreal dpr);
QRectF snapOuterRect(const QPainter *painter, const QRectF &rect);
QRectF insetRectForStroke(const QRectF &outerRect, qreal dpr, qreal strokeWidth);
QRectF insetRectForStroke(const QPainter *painter, const QRectF &outerRect, qreal strokeWidth);
QColor withAlpha(const QColor &c, qreal alpha);
QColor mixColors(const QColor &a, const QColor &b, qreal t);
QColor ensureContrast(const QColor &fg, const QColor &bg, qreal minContrast, bool preferLighter);
void drawTopCrescent(QPainter *painter, const QRectF &rect, qreal radius, const QColor &color, qreal thickness = 1.0);
void drawChevron(QPainter *painter, const QRectF &box, qreal size, int direction, const QColor &color, qreal stroke = 1.8);

bool drawPrimitiveElement(const QProxyStyle *style,
                          QStyle::PrimitiveElement element,
                          const QStyleOption *option,
                          QPainter *painter,
                          const QWidget *widget,
                          const StyleConfig *config,
                          TransitionRegistry *transitions,
                          bool widgetHasFocusFrame);

bool drawControlElement(const QProxyStyle *style,
                        QStyle::ControlElement element,
                        const QStyleOption *option,
                        QPainter *painter,
                        const QWidget *widget,
                        const StyleConfig *config,
                        TransitionRegistry *transitions,
                        bool widgetHasFocusFrame);

bool drawComplexControlElement(const QProxyStyle *style,
                               QStyle::ComplexControl control,
                               const QStyleOptionComplex *option,
                               QPainter *painter,
                               const QWidget *widget,
                               const StyleConfig *config,
                               TransitionRegistry *transitions);

} // namespace PlasmaFusion
