/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include "config.h"

#include <QProxyStyle>
#include <QString>

namespace PlasmaFusion
{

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
    int glassTier() const;
    qreal animationFactor() const;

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

    QString m_baseStyleName;
    StyleConfig *m_config = nullptr;
};

} // namespace PlasmaFusion
