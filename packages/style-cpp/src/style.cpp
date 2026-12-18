/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "style.h"

#include "animations.h"
#include "paint.h"
#include "popup.h"

#include <QAbstractButton>
#include <QAbstractItemView>
#include <QAbstractSlider>
#include <QAbstractSpinBox>
#include <QApplication>
#include <QComboBox>
#include <QCoreApplication>
#include <QEvent>
#include <QFocusFrame>
#include <QFrame>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QStyleFactory>
#include <QStyleOptionMenuItem>
#include <QStyleOptionSlider>
#include <QTabBar>
#include <QTextEdit>
#include <QWidget>

#include <algorithm>
#include <utility>

namespace PlasmaFusion
{

namespace
{

bool isFusionTextEdit(const QWidget *widget)
{
    return qobject_cast<const QTextEdit *>(widget) != nullptr || qobject_cast<const QPlainTextEdit *>(widget) != nullptr;
}

bool isStyledFusionTextEdit(const QWidget *widget)
{
    const auto *frame = qobject_cast<const QFrame *>(widget);
    if (!frame || !isFusionTextEdit(widget)) {
        return false;
    }
    return frame->frameShape() == QFrame::StyledPanel && !PopupHelper::hasCustomStyleSheet(widget);
}

int sliderPositionFromValue64(int min, int max, int logicalValue, int span, bool upsideDown)
{
    if (span <= 0 || max <= min) {
        return 0;
    }
    const qint64 clamped = std::clamp<qint64>(logicalValue, min, max);
    const quint64 range = quint64(qint64(max) - qint64(min));
    const quint64 p = upsideDown ? quint64(qint64(max) - clamped) : quint64(clamped - qint64(min));
    const quint64 uSpan = quint64(span);
    const quint64 prod = p * uSpan;
    quint64 pos = prod / range;
    if ((prod % range) * 2 >= range) {
        ++pos;
    }
    return int(std::min(pos, uSpan));
}

bool isFusionControlWidget(const QWidget *widget)
{
    return qobject_cast<const QAbstractButton *>(widget) != nullptr || qobject_cast<const QLineEdit *>(widget) != nullptr
        || qobject_cast<const QComboBox *>(widget) != nullptr || qobject_cast<const QAbstractSpinBox *>(widget) != nullptr
        || qobject_cast<const QAbstractSlider *>(widget) != nullptr || qobject_cast<const QTabBar *>(widget) != nullptr || isFusionTextEdit(widget);
}

// Scoped forwarder preserving Breeze::Style's qApp-level event filter for non-popup widgets
// while preventing Breeze from painting 4 px corners onto managed translucent popups.
class BaseAppEventFilter : public QObject
{
public:
    BaseAppEventFilter(QStyle *baseStyle, PopupHelper *popups, QObject *parent)
        : QObject(parent)
        , m_baseStyle(baseStyle)
        , m_popups(popups)
    {
    }

    bool eventFilter(QObject *watched, QEvent *event) override
    {
        if (!m_baseStyle || !watched) {
            return false;
        }
        if (m_popups && m_popups->shouldBypassBaseAppFilter(watched)) {
            return false;
        }
        return static_cast<QObject *>(m_baseStyle.data())->eventFilter(watched, event);
    }

private:
    QPointer<QStyle> m_baseStyle;
    QPointer<PopupHelper> m_popups;
};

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
    , m_popups(new PopupHelper(m_config, selection.style, this))
    , m_baseAppFilter(selection.style ? new BaseAppEventFilter(selection.style, m_popups, this) : nullptr)
{
    if (QCoreApplication *app = QCoreApplication::instance(); app && selection.style && m_baseAppFilter) {
        app->removeEventFilter(selection.style);
        app->installEventFilter(m_baseAppFilter);
    }
    connect(m_config, &StyleConfig::glassChanged, this, &Style::glassTierChanged);
    connect(m_config, &StyleConfig::animationFactorChanged, this, &Style::animationFactorChanged);
    connect(m_config, &StyleConfig::colorSchemeChanged, this, &Style::repaintVisibleWidgets);
}

Style::~Style()
{
    if (QCoreApplication *app = QCoreApplication::instance(); app && m_baseAppFilter) {
        app->removeEventFilter(m_baseAppFilter);
    }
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

PopupHelper *Style::popups() const
{
    return m_popups;
}

int Style::glassTier() const
{
    return int(m_config->glass());
}

qreal Style::animationFactor() const
{
    return m_config->animationFactor();
}

void Style::polish(QApplication *app)
{
    QProxyStyle::polish(app);
    if (app && baseStyle() && m_baseAppFilter) {
        app->removeEventFilter(baseStyle());
        app->removeEventFilter(m_baseAppFilter);
        app->installEventFilter(m_baseAppFilter);
    }
}

void Style::unpolish(QApplication *app)
{
    if (app && m_baseAppFilter) {
        app->removeEventFilter(m_baseAppFilter);
    }
    QProxyStyle::unpolish(app);
}

void Style::polish(QWidget *widget)
{
    if (!widget) {
        return;
    }
    if (PopupHelper::isManagedPopup(widget)) {
        if (PopupHelper::hasCustomStyleSheet(widget)) {
            m_popups->unregisterWidget(widget);
            return;
        }
        m_popups->registerWidget(widget);
        return;
    }
    if (PopupHelper::isComboPopupChild(widget)) {
        QWidget *container = PopupHelper::comboPopupContainerFor(widget);
        if (container && PopupHelper::hasCustomStyleSheet(container)) {
            m_popups->unregisterWidget(container);
            m_popups->unregisterWidget(widget);
            return;
        }
        if (container) {
            m_popups->registerWidget(container);
        }
        m_popups->configureComboChild(widget);
        return;
    }

    QProxyStyle::polish(widget);
    if (qobject_cast<QFocusFrame *>(widget) != nullptr) {
        return;
    }

    if (isFusionControlWidget(widget)) {
        widget->setAttribute(Qt::WA_Hover, true);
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
    if (!widget) {
        return;
    }
    widget->removeEventFilter(this);
    if (m_transitions) {
        m_transitions->setCompanion(widget, nullptr);
    }
    if (m_focusFrame && m_focusFrame->widget() == widget) {
        m_focusFrame->setWidget(nullptr);
        m_focusFrame->hide();
    }
    const bool isPopup =
        PopupHelper::isManagedPopup(widget) || PopupHelper::isComboPopupChild(widget) || m_popups->isRegistered(widget) || m_popups->hasSavedState(widget);
    m_popups->unregisterWidget(widget);
    if (!isPopup) {
        QProxyStyle::unpolish(widget);
    }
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
    case PM_MenuPanelWidth:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::pixelMetric(metric, option, widget);
        }
        return 0;
    case PM_MenuHMargin:
    case PM_MenuVMargin:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::pixelMetric(metric, option, widget);
        }
        return 6;
    case PM_ToolTipLabelFrameWidth:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::pixelMetric(metric, option, widget);
        }
        return 5;
    case PM_DefaultFrameWidth:
        if (PopupHelper::isComboPopupContainer(widget) && !PopupHelper::hasCustomStyleSheet(widget)) {
            return 6;
        }
        if (isStyledFusionTextEdit(widget)) {
            return 5;
        }
        return QProxyStyle::pixelMetric(metric, option, widget);
    case PM_ScrollBarExtent:
        return 12;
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
    case SH_Menu_Mask:
    case SH_ToolTip_Mask:
    case SH_ComboBox_Popup:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::styleHint(hint, option, widget, returnData);
        }
        return 0;
    case SH_ToolTipLabel_Opacity:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::styleHint(hint, option, widget, returnData);
        }
        return 255;
    case SH_ComboBox_PopupFrameStyle:
        if (widget && PopupHelper::hasCustomStyleSheet(widget)) {
            return QProxyStyle::styleHint(hint, option, widget, returnData);
        }
        return QFrame::StyledPanel | QFrame::Plain;
    default:
        return QProxyStyle::styleHint(hint, option, widget, returnData);
    }
}

QSize Style::sizeFromContents(ContentsType ct, const QStyleOption *opt, const QSize &contentsSize, const QWidget *widget) const
{
    if (ct == CT_MenuItem) {
        if (const auto *mOpt = qstyleoption_cast<const QStyleOptionMenuItem *>(opt)) {
            return menuItemSizeFromContents(this, mOpt, contentsSize, widget);
        }
    }
    return QProxyStyle::sizeFromContents(ct, opt, contentsSize, widget);
}

QRect Style::subControlRect(ComplexControl cc, const QStyleOptionComplex *opt, SubControl sc, const QWidget *widget) const
{
    if (cc == CC_ScrollBar) {
        const auto *sb = qstyleoption_cast<const QStyleOptionSlider *>(opt);
        if (!sb) {
            return QProxyStyle::subControlRect(cc, opt, sc, widget);
        }
        // Scrollbar arrow buttons are intentionally omitted; return empty arrow rects and span the
        // full groove/slider/page geometry across sb->rect regardless of breezerc arrow settings.
        switch (sc) {
        case SC_ScrollBarAddLine:
        case SC_ScrollBarSubLine:
        case SC_ScrollBarFirst:
        case SC_ScrollBarLast:
            return QRect();
        case SC_ScrollBarGroove:
            return sb->rect;
        case SC_ScrollBarSlider:
        case SC_ScrollBarSubPage:
        case SC_ScrollBarAddPage: {
            const QRect groove = sb->rect;
            const bool horizontal = sb->orientation == Qt::Horizontal;
            const int maxlen = horizontal ? groove.width() : groove.height();
            if (maxlen <= 0) {
                return QRect();
            }
            const int sliderMin = std::max(1, pixelMetric(PM_ScrollBarSliderMin, sb, widget));
            const qint64 range = qint64(sb->maximum) - qint64(sb->minimum);
            int sliderLen = maxlen;
            if (range > 0) {
                const qint64 page = std::max<qint64>(1, sb->pageStep);
                const qint64 computed = (page * qint64(maxlen)) / (range + page);
                sliderLen = int(std::clamp<qint64>(computed, std::min(sliderMin, maxlen), maxlen));
            }
            const int avail = std::max(0, maxlen - sliderLen);
            const int sliderStart = sliderPositionFromValue64(sb->minimum, sb->maximum, sb->sliderPosition, avail, sb->upsideDown);

            QRect ret;
            if (sc == SC_ScrollBarSlider) {
                if (horizontal) {
                    ret.setRect(groove.x() + sliderStart, groove.y(), sliderLen, groove.height());
                } else {
                    ret.setRect(groove.x(), groove.y() + sliderStart, groove.width(), sliderLen);
                }
            } else if (sc == SC_ScrollBarSubPage) {
                if (horizontal) {
                    if (sb->upsideDown) {
                        ret.setRect(groove.x() + sliderStart + sliderLen, groove.y(), std::max(0, maxlen - sliderStart - sliderLen), groove.height());
                    } else {
                        ret.setRect(groove.x(), groove.y(), sliderStart, groove.height());
                    }
                } else {
                    if (sb->upsideDown) {
                        ret.setRect(groove.x(), groove.y() + sliderStart + sliderLen, groove.width(), std::max(0, maxlen - sliderStart - sliderLen));
                    } else {
                        ret.setRect(groove.x(), groove.y(), groove.width(), sliderStart);
                    }
                }
            } else {
                if (horizontal) {
                    if (sb->upsideDown) {
                        ret.setRect(groove.x(), groove.y(), sliderStart, groove.height());
                    } else {
                        ret.setRect(groove.x() + sliderStart + sliderLen, groove.y(), std::max(0, maxlen - sliderStart - sliderLen), groove.height());
                    }
                } else {
                    if (sb->upsideDown) {
                        ret.setRect(groove.x(), groove.y(), groove.width(), sliderStart);
                    } else {
                        ret.setRect(groove.x(), groove.y() + sliderStart + sliderLen, groove.width(), std::max(0, maxlen - sliderStart - sliderLen));
                    }
                }
            }
            return visualRect(sb->direction, groove, ret);
        }
        default:
            return QRect();
        }
    }
    return QProxyStyle::subControlRect(cc, opt, sc, widget);
}

QStyle::SubControl Style::hitTestComplexControl(ComplexControl cc, const QStyleOptionComplex *opt, const QPoint &pt, const QWidget *widget) const
{
    if (cc == CC_ScrollBar && opt) {
        // Match QCommonStyle: hit-test scrollbar geometry directly without checking opt->subControls,
        // because QScrollBar::initStyleOption() sets subControls to SC_None during mouse input.
        for (const SubControl sc : {SC_ScrollBarSlider, SC_ScrollBarSubPage, SC_ScrollBarAddPage, SC_ScrollBarGroove}) {
            if (subControlRect(cc, opt, sc, widget).contains(pt)) {
                return sc;
            }
        }
        return SC_None;
    }
    return QProxyStyle::hitTestComplexControl(cc, opt, pt, widget);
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
        m_transitions->setCompanion(target, m_focusFrame.data());
        m_transitions->progress(target, TransitionKind::Focus, true);
        m_focusFrame->show();
        m_focusFrame->raise();
        m_focusFrame->update();
    } else if (m_focusFrame && m_focusFrame->widget() == target) {
        m_transitions->setCompanion(target, nullptr);
        m_focusFrame->setWidget(nullptr);
        m_focusFrame->hide();
        m_transitions->progress(target, TransitionKind::Focus, false);
    }
}

bool Style::widgetHasFocusFrame(const QWidget *widget) const
{
    return widget && m_focusFrame && m_focusFrame->widget() == widget && m_focusFrame->isVisible();
}

void Style::repaintVisibleWidgets() const
{
    if (!qobject_cast<QApplication *>(QCoreApplication::instance())) {
        return;
    }
    const bool isAppStyle = (QApplication::style() == this);
    const QWidgetList widgets = QApplication::allWidgets();
    for (QWidget *widget : widgets) {
        if (!widget || !widget->isVisible()) {
            continue;
        }
        if (isAppStyle || widget->style() == this || (m_focusFrame && widget == m_focusFrame.data())) {
            widget->update();
        }
    }
}

} // namespace PlasmaFusion
