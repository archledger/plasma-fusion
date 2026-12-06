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
class QStyleOption;
class QStyleOptionComplex;
class QWidget;

namespace PlasmaFusion
{

class TransitionRegistry;

struct ControlTokens {
    bool dark = true;
    bool highContrast = false;
    bool solidGlass = false;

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

ControlTokens resolveControlTokens(const QStyleOption *option, const StyleConfig *config);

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
