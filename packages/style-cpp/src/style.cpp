/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "style.h"

#include <QStyleFactory>

#include <utility>

namespace PlasmaFusion
{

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
{
    connect(m_config, &StyleConfig::glassChanged, this, &Style::glassTierChanged);
    connect(m_config, &StyleConfig::animationFactorChanged, this, &Style::animationFactorChanged);
}

Style::~Style() = default;

QString Style::baseStyleName() const
{
    return m_baseStyleName;
}

StyleConfig *Style::config() const
{
    return m_config;
}

int Style::glassTier() const
{
    return int(m_config->glass());
}

qreal Style::animationFactor() const
{
    return m_config->animationFactor();
}

} // namespace PlasmaFusion
