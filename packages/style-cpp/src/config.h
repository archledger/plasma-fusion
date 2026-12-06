/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include <KConfigWatcher>
#include <KSharedConfig>

#include <QColor>
#include <QObject>
#include <QString>

class QStyleOption;

namespace PlasmaFusion
{

struct AccentGradient {
    QColor top;
    QColor bottom;
};

// Live configuration and palette/contrast helpers for the Plasma Fusion widget style.
class StyleConfig : public QObject
{
    Q_OBJECT
    Q_PROPERTY(GlassTier glass READ glass NOTIFY glassChanged)
    Q_PROPERTY(qreal animationFactor READ animationFactor NOTIFY animationFactorChanged)

public:
    enum class GlassTier {
        Full = 0,
        Reduced = 1,
        Solid = 2,
    };
    Q_ENUM(GlassTier)

    explicit StyleConfig(QObject *parent = nullptr);
    ~StyleConfig() override;

    GlassTier glass() const;
    bool isSolidGlass() const;
    qreal animationFactor() const;
    bool reducedMotion() const;
    int scaledDuration(int baseMs) const;

    static GlassTier parseGlass(const QString &value);
    static bool isDarkOption(const QStyleOption *option);
    static qreal relativeLuminance(const QColor &color);
    static qreal contrastRatio(const QColor &a, const QColor &b);
    static AccentGradient accentGradientStops(const QColor &accent, const QColor &foreground = Qt::white, qreal minContrast = 4.5);

public Q_SLOTS:
    void reload();

Q_SIGNALS:
    void glassChanged(PlasmaFusion::StyleConfig::GlassTier glass);
    void animationFactorChanged(qreal factor);

private:
    GlassTier readGlass() const;
    qreal readAnimationFactor() const;

    KSharedConfig::Ptr m_fusionConfig;
    KSharedConfig::Ptr m_globalsConfig;
    KConfigWatcher::Ptr m_fusionWatcher;
    KConfigWatcher::Ptr m_globalsWatcher;
    GlassTier m_glass = GlassTier::Full;
    qreal m_animationFactor = 1.0;
};

} // namespace PlasmaFusion
