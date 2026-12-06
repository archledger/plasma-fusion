/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "style.h"

#include "animations.h"
#include "paint.h"

#include <QAbstractButton>
#include <QAbstractItemView>
#include <QAbstractSlider>
#include <QAbstractSpinBox>
#include <QComboBox>
#include <QEvent>
#include <QFocusFrame>
#include <QLineEdit>
#include <QStyleFactory>
#include <QTabBar>
#include <QWidget>

#include <utility>

namespace PlasmaFusion
{

namespace
{

bool isInteractiveStyledWidget(const QWidget *widget)
{
    return qobject_cast<const QAbstractButton *>(widget) != nullptr || qobject_cast<const QLineEdit *>(widget) != nullptr
        || qobject_cast<const QComboBox *>(widget) != nullptr || qobject_cast<const QAbstractSpinBox *>(widget) != nullptr
        || qobject_cast<const QAbstractSlider *>(widget) != nullptr || qobject_cast<const QTabBar *>(widget) != nullptr;
}

bool isFocusableControl(const QWidget *widget)
{
    return qobject_cast<const QAbstractButton *>(widget) != nullptr || qobject_cast<const QLineEdit *>(widget) != nullptr
        || qobject_cast<const QComboBox *>(widget) != nullptr || qobject_cast<const QAbstractSpinBox *>(widget) != nullptr
        || qobject_cast<const QAbstractSlider *>(widget) != nullptr || qobject_cast<const QTabBar *>(widget) != nullptr;
}

} // namespace

Style::BaseSelection Style::selectBaseStyle(const QString &preferredBase)
{
    const QString candidate = preferredBase.trimmed();
    if (!candidate.isEmpty() && candidate.compare(QLatin1String("PlasmaFusion"), Qt::CaseInsensitive) != 0) {
        if (QStyle *base = QStyleFactory::create(candidate)) {
            return {base, candidate};
        }
    }
    if (QStyle *fusion = QStyleFactory::create(QStringLiteral("Fusion"))) {
        return {fusion, QStringLiteral("Fusion")};
    }
    return {nullptr, QString()};
}

Style::Style(const QString &preferredBase)
    : Style(selectBaseStyle(preferredBase))
{
}

Style::Style(BaseSelection selection)
    : QProxyStyle(selection.style)
    , m_baseStyleName(std::move(selection.name))
    , m_config(new StyleConfig(this))
    , m_transitions(new TransitionRegistry(m_config, this))
{
    connect(m_config, &StyleConfig::glassChanged, this, &Style::glassTierChanged);
    connect(m_config, &StyleConfig::animationFactorChanged, this, &Style::animationFactorChanged);
}

Style::~Style()
{
    if (m_focusFrame) {
        m_focusFrame->setWidget(nullptr);
        delete m_focusFrame.data();
    }
}

QString Style::baseStyleName() const
{
    return m_baseStyleName;
}

StyleConfig *Style::config() const
{
    return m_config;
}

TransitionRegistry *Style::transitions() const
{
    return m_transitions;
}

int Style::glassTier() const
{
    return int(m_config->glass());
}

qreal Style::animationFactor() const
{
    return m_config->animationFactor();
}

void Style::polish(QWidget *widget)
{
    QProxyStyle::polish(widget);
    if (!widget || qobject_cast<QFocusFrame *>(widget) != nullptr) {
        return;
    }

    if (isInteractiveStyledWidget(widget)) {
        widget->setAttribute(Qt::WA_Hover, true);
    }
    if (isFocusableControl(widget)) {
        widget->removeEventFilter(this);
        widget->installEventFilter(this);
        if (widget->hasFocus() && widget->isVisible()) {
            if (QWidget *target = focusTargetForWidget(widget)) {
                updateFocusFrame(target, true);
            }
        }
    }
    if (auto *view = qobject_cast<QAbstractItemView *>(widget)) {
        if (view->viewport()) {
            view->viewport()->setAttribute(Qt::WA_Hover, true);
        }
    }
}

void Style::unpolish(QWidget *widget)
{
    if (widget) {
        widget->removeEventFilter(this);
        if (m_focusFrame && m_focusFrame->widget() == widget) {
            m_focusFrame->setWidget(nullptr);
            m_focusFrame->hide();
        }
    }
    QProxyStyle::unpolish(widget);
}

bool Style::eventFilter(QObject *watched, QEvent *event)
{
    if (auto *widget = qobject_cast<QWidget *>(watched)) {
        switch (event->type()) {
        case QEvent::FocusIn:
            if (QWidget *target = focusTargetForWidget(widget)) {
                updateFocusFrame(target, true);
            }
            break;
        case QEvent::Show:
            if (widget->hasFocus()) {
                if (QWidget *target = focusTargetForWidget(widget)) {
                    updateFocusFrame(target, true);
                }
            }
            break;
        case QEvent::FocusOut:
        case QEvent::Hide:
            if (QWidget *target = focusTargetForWidget(widget)) {
                updateFocusFrame(target, false);
            }
            break;
        default:
            break;
        }
    }
    return QProxyStyle::eventFilter(watched, event);
}

int Style::pixelMetric(PixelMetric metric, const QStyleOption *option, const QWidget *widget) const
{
    switch (metric) {
    case PM_FocusFrameHMargin:
    case PM_FocusFrameVMargin:
        return 4;
    case PM_IndicatorWidth:
    case PM_IndicatorHeight:
    case PM_ExclusiveIndicatorWidth:
    case PM_ExclusiveIndicatorHeight:
    case PM_SliderThickness:
    case PM_SliderControlThickness:
    case PM_SliderLength:
        return 20;
    default:
        return QProxyStyle::pixelMetric(metric, option, widget);
    }
}

int Style::styleHint(StyleHint hint, const QStyleOption *option, const QWidget *widget, QStyleHintReturn *returnData) const
{
    switch (hint) {
    case SH_FocusFrame_AboveWidget:
        return 1;
    default:
        return QProxyStyle::styleHint(hint, option, widget, returnData);
    }
}

void Style::drawPrimitive(PrimitiveElement element, const QStyleOption *option, QPainter *painter, const QWidget *widget) const
{
    if (drawPrimitiveElement(this, element, option, painter, widget, m_config, m_transitions, widgetHasFocusFrame(widget))) {
        return;
    }
    QProxyStyle::drawPrimitive(element, option, painter, widget);
}

void Style::drawControl(ControlElement element, const QStyleOption *option, QPainter *painter, const QWidget *widget) const
{
    if (drawControlElement(this, element, option, painter, widget, m_config, m_transitions, widgetHasFocusFrame(widget))) {
        return;
    }
    QProxyStyle::drawControl(element, option, painter, widget);
}

void Style::drawComplexControl(ComplexControl control, const QStyleOptionComplex *option, QPainter *painter, const QWidget *widget) const
{
    if (drawComplexControlElement(this, control, option, painter, widget, m_config, m_transitions)) {
        return;
    }
    QProxyStyle::drawComplexControl(control, option, painter, widget);
}

QWidget *Style::focusTargetForWidget(QWidget *widget) const
{
    if (!widget) {
        return nullptr;
    }
    QWidget *target = widget;
    if (qobject_cast<QLineEdit *>(widget) != nullptr && widget->parentWidget()) {
        QWidget *parent = widget->parentWidget();
        if (qobject_cast<QAbstractSpinBox *>(parent) != nullptr || qobject_cast<QComboBox *>(parent) != nullptr) {
            target = parent;
        }
    }
    QWidget *container = target->parentWidget();
    if (!container || target->windowType() == Qt::Popup || target->windowType() == Qt::ToolTip) {
        return nullptr;
    }
    if (qobject_cast<QAbstractItemView *>(container) != nullptr
        || (container->parentWidget() && qobject_cast<QAbstractItemView *>(container->parentWidget()) != nullptr)) {
        return nullptr;
    }
    if (target->focusPolicy() == Qt::NoFocus) {
        return nullptr;
    }
    return target;
}

void Style::updateFocusFrame(QWidget *target, bool focused)
{
    if (!target) {
        return;
    }
    if (focused) {
        if (!target->isVisible() || !target->parentWidget()) {
            return;
        }
        if (!m_focusFrame) {
            m_focusFrame = new QFocusFrame();
        }
        if (m_focusFrame->widget() != target) {
            m_focusFrame->setWidget(target);
        }
        m_focusFrame->show();
        m_focusFrame->raise();
        m_focusFrame->update();
    } else if (m_focusFrame && m_focusFrame->widget() == target) {
        m_focusFrame->setWidget(nullptr);
        m_focusFrame->hide();
        m_transitions->progress(target, TransitionKind::Focus, false);
    }
}

bool Style::widgetHasFocusFrame(const QWidget *widget) const
{
    return widget && m_focusFrame && m_focusFrame->widget() == widget && m_focusFrame->isVisible();
}

} // namespace PlasmaFusion
