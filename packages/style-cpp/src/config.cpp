/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "config.h"

#include <KConfigGroup>

#include <QCoreApplication>
#include <QGuiApplication>
#include <QPalette>
#include <QStyleOption>

#include <algorithm>
#include <cmath>

namespace PlasmaFusion
{

namespace
{
const QColor s_defaultSapphire(47, 111, 223); // #2f6fdf
const QColor s_defaultSapphireTop(50, 113, 223); // #3271df (4.60:1 vs white)
const QColor s_defaultSapphireBottom(40, 100, 204); // #2864cc (5.55:1 vs white)

const QColor s_defaultDestructive(201, 58, 66); // #c93a42
const QColor s_defaultDestructiveTop(211, 66, 74); // #d3424a (4.52:1 vs white)
const QColor s_defaultDestructiveBottom(186, 48, 56); // #ba3038 (5.89:1 vs white)

qreal linearChannel(qreal channel)
{
    return channel <= 0.04045 ? channel / 12.92 : std::pow((channel + 0.055) / 1.055, 2.4);
}

QColor binarySearchLightness(float h, float s, float passingL, float failingL, const QColor &fg, qreal minContrast, int steps)
{
    QColor best = QColor::fromHslF(h, s, passingL).toRgb();
    for (int i = 0; i < steps; ++i) {
        const float mid = 0.5f * (passingL + failingL);
        const QColor probe = QColor::fromHslF(h, s, mid).toRgb();
        if (StyleConfig::contrastRatio(probe, fg) >= minContrast) {
            passingL = mid;
            best = probe;
        } else {
            failingL = mid;
        }
    }
    return best;
}

QColor clampLuminanceForContrast(const QColor &color, const QColor &fg, qreal minContrast, bool moveDarker)
{
    if (StyleConfig::contrastRatio(color, fg) >= minContrast) {
        return color;
    }

    float h = 0.0f;
    float s = 0.0f;
    float l = 0.0f;
    float a = 1.0f;
    color.getHslF(&h, &s, &l, &a);
    h = std::max(0.0f, h);

    const float poleL = moveDarker ? 0.0f : 1.0f;
    const QColor poleColor = QColor::fromHslF(h, s, poleL).toRgb();
    if (StyleConfig::contrastRatio(poleColor, fg) < minContrast) {
        return StyleConfig::contrastRatio(Qt::black, fg) >= StyleConfig::contrastRatio(Qt::white, fg) ? QColor(Qt::black) : QColor(Qt::white);
    }

    return binarySearchLightness(h, s, poleL, l, fg, minContrast, 24);
}

QColor clampCeilingLightness(float h, float s, float safeL, float targetL, const QColor &fg, qreal minContrast)
{
    const QColor target = QColor::fromHslF(h, s, targetL).toRgb();
    if (StyleConfig::contrastRatio(target, fg) >= minContrast) {
        return target;
    }
    return binarySearchLightness(h, s, safeL, targetL, fg, minContrast, 16);
}
} // namespace

StyleConfig::StyleConfig(QObject *parent)
    : QObject(parent)
    , m_fusionConfig(KSharedConfig::openConfig(QStringLiteral("plasmafusionrc"), KConfig::NoGlobals))
    , m_globalsConfig(KSharedConfig::openConfig(QStringLiteral("kdeglobals")))
    , m_fusionWatcher(KConfigWatcher::create(m_fusionConfig))
    , m_globalsWatcher(KConfigWatcher::create(m_globalsConfig))
{
    m_glass = readGlass();
    m_animationFactor = readAnimationFactor();

    connect(m_fusionWatcher.data(), &KConfigWatcher::configChanged, this, [this](const KConfigGroup &group, const QByteArrayList &names) {
        if (group.name() != QLatin1String("Effects")) {
            return;
        }
        if (!names.isEmpty() && !names.contains(QByteArrayLiteral("Glass"))) {
            return;
        }
        const GlassTier next = parseGlass(group.readEntry("Glass", QStringLiteral("Full")));
        if (next != m_glass) {
            m_glass = next;
            Q_EMIT glassChanged(m_glass);
        }
    });

    connect(m_globalsWatcher.data(), &KConfigWatcher::configChanged, this, [this](const KConfigGroup &group, const QByteArrayList &names) {
        if (group.name() != QLatin1String("KDE")) {
            return;
        }
        if (!names.isEmpty() && !names.contains(QByteArrayLiteral("AnimationDurationFactor"))) {
            return;
        }
        const qreal next = qBound(0.0, group.readEntry("AnimationDurationFactor", 1.0), 10.0);
        if (qAbs(next - m_animationFactor) > 1e-6) {
            m_animationFactor = next;
            Q_EMIT animationFactorChanged(m_animationFactor);
        }
    });
}

StyleConfig::~StyleConfig() = default;

StyleConfig::GlassTier StyleConfig::glass() const
{
    return m_glass;
}

bool StyleConfig::isSolidGlass() const
{
    return m_glass == GlassTier::Solid;
}

qreal StyleConfig::animationFactor() const
{
    return m_animationFactor;
}

bool StyleConfig::reducedMotion() const
{
    return qFuzzyIsNull(m_animationFactor) || m_animationFactor < 0.0;
}

int StyleConfig::scaledDuration(int baseMs) const
{
    if (baseMs <= 0 || reducedMotion()) {
        return 0;
    }
    return qMax(1, qRound(baseMs * m_animationFactor));
}

StyleConfig::GlassTier StyleConfig::parseGlass(const QString &value)
{
    const QString trimmed = value.trimmed();
    if (trimmed.compare(QLatin1String("Solid"), Qt::CaseInsensitive) == 0) {
        return GlassTier::Solid;
    }
    if (trimmed.compare(QLatin1String("Reduced"), Qt::CaseInsensitive) == 0) {
        return GlassTier::Reduced;
    }
    return GlassTier::Full;
}

bool StyleConfig::isDarkOption(const QStyleOption *option)
{
    QColor windowColor;
    if (option) {
        windowColor = option->palette.color(QPalette::Active, QPalette::Window);
    } else if (qobject_cast<QGuiApplication *>(QCoreApplication::instance())) {
        windowColor = QGuiApplication::palette().color(QPalette::Active, QPalette::Window);
    } else {
        windowColor = QPalette().color(QPalette::Active, QPalette::Window);
    }

    if (!windowColor.isValid() && option) {
        windowColor = option->palette.color(QPalette::Window);
    }
    if (!windowColor.isValid()) {
        return true;
    }
    return qGray(windowColor.rgb()) < 128;
}

qreal StyleConfig::relativeLuminance(const QColor &color)
{
    const QColor rgb = color.toRgb();
    return 0.2126 * linearChannel(rgb.redF()) + 0.7152 * linearChannel(rgb.greenF()) + 0.0722 * linearChannel(rgb.blueF());
}

qreal StyleConfig::contrastRatio(const QColor &a, const QColor &b)
{
    const qreal la = relativeLuminance(a);
    const qreal lb = relativeLuminance(b);
    return (std::max(la, lb) + 0.05) / (std::min(la, lb) + 0.05);
}

AccentGradient StyleConfig::accentGradientStops(const QColor &accent, const QColor &foreground, qreal minContrast)
{
    QColor base = accent.isValid() ? accent.toRgb() : s_defaultSapphire;
    base.setAlpha(255);

    QColor fg = foreground.isValid() ? foreground.toRgb() : QColor(Qt::white);
    fg.setAlpha(255);

    if (fg.rgb() == QColor(Qt::white).rgb() && minContrast <= 4.5) {
        if (base.rgb() == s_defaultSapphire.rgb()) {
            return {s_defaultSapphireTop, s_defaultSapphireBottom};
        }
        if (base.rgb() == s_defaultDestructive.rgb()) {
            return {s_defaultDestructiveTop, s_defaultDestructiveBottom};
        }
    }

    const bool moveDarker = contrastRatio(Qt::black, fg) >= contrastRatio(Qt::white, fg);
    const QColor safeBase = clampLuminanceForContrast(base, fg, minContrast, moveDarker);
    const bool darkBase = relativeLuminance(safeBase) <= relativeLuminance(fg);

    float h = 0.0f;
    float s = 0.0f;
    float l = 0.0f;
    float a = 1.0f;
    safeBase.getHslF(&h, &s, &l, &a);
    h = std::max(0.0f, h);

    if (darkBase) {
        const float bottomL = std::clamp(l - 0.04f, std::min(l, 0.05f), l);
        const QColor bottom = clampLuminanceForContrast(QColor::fromHslF(h, s, bottomL).toRgb(), fg, minContrast, true);
        const float topTarget = std::clamp(l + 0.03f, l, std::max(l, 0.85f));
        const QColor top = clampCeilingLightness(h, s, l, topTarget, fg, minContrast);
        return {top, bottom};
    }

    const float topL = std::clamp(l + 0.03f, l, std::max(l, 0.95f));
    const QColor top = clampLuminanceForContrast(QColor::fromHslF(h, s, topL).toRgb(), fg, minContrast, false);
    const float bottomTarget = std::clamp(l - 0.04f, std::min(l, 0.05f), l);
    const QColor bottom = clampCeilingLightness(h, s, l, bottomTarget, fg, minContrast);
    return {top, bottom};
}

void StyleConfig::reload()
{
    m_fusionConfig->reparseConfiguration();
    m_globalsConfig->reparseConfiguration();

    const GlassTier nextGlass = readGlass();
    if (nextGlass != m_glass) {
        m_glass = nextGlass;
        Q_EMIT glassChanged(m_glass);
    }

    const qreal nextFactor = readAnimationFactor();
    if (qAbs(nextFactor - m_animationFactor) > 1e-6) {
        m_animationFactor = nextFactor;
        Q_EMIT animationFactorChanged(m_animationFactor);
    }
}

StyleConfig::GlassTier StyleConfig::readGlass() const
{
    const KConfigGroup effects(m_fusionConfig, QStringLiteral("Effects"));
    return parseGlass(effects.readEntry("Glass", QStringLiteral("Full")));
}

qreal StyleConfig::readAnimationFactor() const
{
    const KConfigGroup kde(m_globalsConfig, QStringLiteral("KDE"));
    return qBound(0.0, kde.readEntry("AnimationDurationFactor", 1.0), 10.0);
}

} // namespace PlasmaFusion
