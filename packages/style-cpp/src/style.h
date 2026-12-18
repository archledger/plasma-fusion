/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include "config.h"

#include <QPointer>
#include <QProxyStyle>
#include <QString>

class QApplication;
class QFocusFrame;

namespace PlasmaFusion
{

class PopupHelper;
class TransitionRegistry;

// QProxyStyle delegating base widget layout/fallbacks to Breeze (or Fusion if Breeze is absent).
class Style : public QProxyStyle
{
    Q_OBJECT
    Q_PROPERTY(QString baseStyleName READ baseStyleName CONSTANT)
    Q_PROPERTY(int glassTier READ glassTier NOTIFY glassTierChanged)
    Q_PROPERTY(qreal animationFactor READ animationFactor NOTIFY animationFactorChanged)

public:
    explicit Style(const QString &preferredBase = QStringLiteral("Breeze"));
    ~Style() override;

    QString baseStyleName() const;
    StyleConfig *config() const;
    TransitionRegistry *transitions() const;
    PopupHelper *popups() const;
    int glassTier() const;
    qreal animationFactor() const;

    using QProxyStyle::polish;
    using QProxyStyle::unpolish;
    void polish(QApplication *app) override;
    void unpolish(QApplication *app) override;
    void polish(QWidget *widget) override;
    void unpolish(QWidget *widget) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

    int pixelMetric(PixelMetric metric, const QStyleOption *option = nullptr, const QWidget *widget = nullptr) const override;
    int styleHint(StyleHint hint, const QStyleOption *option = nullptr, const QWidget *widget = nullptr, QStyleHintReturn *returnData = nullptr) const override;
    QSize sizeFromContents(ContentsType ct, const QStyleOption *opt, const QSize &contentsSize, const QWidget *widget = nullptr) const override;
    QRect subControlRect(ComplexControl cc, const QStyleOptionComplex *opt, SubControl sc, const QWidget *widget = nullptr) const override;
    SubControl hitTestComplexControl(ComplexControl cc, const QStyleOptionComplex *opt, const QPoint &pt, const QWidget *widget = nullptr) const override;

    void drawPrimitive(PrimitiveElement element, const QStyleOption *option, QPainter *painter, const QWidget *widget = nullptr) const override;
    void drawControl(ControlElement element, const QStyleOption *option, QPainter *painter, const QWidget *widget = nullptr) const override;
    void drawComplexControl(ComplexControl control, const QStyleOptionComplex *option, QPainter *painter, const QWidget *widget = nullptr) const override;

Q_SIGNALS:
    void glassTierChanged();
    void animationFactorChanged();

private:
    struct BaseSelection {
        QStyle *style = nullptr;
        QString name;
    };

    explicit Style(BaseSelection selection);
    static BaseSelection selectBaseStyle(const QString &preferredBase);
    QWidget *focusTargetForWidget(QWidget *widget) const;
    void updateFocusFrame(QWidget *target, bool focused);
    bool widgetHasFocusFrame(const QWidget *widget) const;
    void repaintVisibleWidgets() const;

    QString m_baseStyleName;
    StyleConfig *m_config = nullptr;
    TransitionRegistry *m_transitions = nullptr;
    PopupHelper *m_popups = nullptr;
    QObject *m_baseAppFilter = nullptr;
    QPointer<QFocusFrame> m_focusFrame;
};

} // namespace PlasmaFusion
