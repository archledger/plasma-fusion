/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "config.h"

#include <KColorScheme>
#include <KConfigGroup>

#include <QCoreApplication>
#include <QDynamicPropertyChangeEvent>
#include <QEvent>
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

ColorSetTokens readColorSet(QPalette::ColorGroup group, KColorScheme::ColorSet set, const KSharedConfig::Ptr &cfg)
{
    const KColorScheme scheme(group, set, cfg);
    ColorSetTokens tokens;
    tokens.background = scheme.background(KColorScheme::NormalBackground).color();
    tokens.backgroundAlternate = scheme.background(KColorScheme::AlternateBackground).color();
    tokens.foreground = scheme.foreground(KColorScheme::NormalText).color();
    tokens.inactiveText = scheme.foreground(KColorScheme::InactiveText).color();
    tokens.focusDecoration = scheme.decoration(KColorScheme::FocusColor).color();
    tokens.hoverDecoration = scheme.decoration(KColorScheme::HoverColor).color();
    return tokens;
}

bool isColorSchemeConfigGroup(const KConfigGroup &group, const QByteArrayList &names)
{
    KConfigGroup top = group;
    while (top.parent().isValid() && top.parent().name() != QLatin1String("<default>")) {
        top = top.parent();
    }
    const QString topName = top.name();
    if (topName.startsWith(QLatin1String("Colors:")) || topName.startsWith(QLatin1String("ColorEffects:")) || topName == QLatin1String("WM")) {
        return true;
    }
    if (topName == QLatin1String("General")) {
        return names.isEmpty() || names.contains(QByteArrayLiteral("ColorScheme")) || names.contains(QByteArrayLiteral("ColorSchemeHash"))
            || names.contains(QByteArrayLiteral("AccentColor")) || names.contains(QByteArrayLiteral("accentColorFromWallpaper"))
            || names.contains(QByteArrayLiteral("TintFactor"));
    }
    return false;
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
    m_schemeTokens = readSchemeTokens(activeSchemeConfig());

    if (QCoreApplication *app = QCoreApplication::instance()) {
        app->installEventFilter(this);
    }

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
        if (group.name() == QLatin1String("KDE")) {
            if (names.isEmpty() || names.contains(QByteArrayLiteral("AnimationDurationFactor"))) {
                const qreal next = qBound(0.0, group.readEntry("AnimationDurationFactor", 1.0), 10.0);
                if (qAbs(next - m_animationFactor) > 1e-6) {
                    m_animationFactor = next;
                    Q_EMIT animationFactorChanged(m_animationFactor);
                }
            }
        }
        if (isColorSchemeConfigGroup(group, names)) {
            refreshSchemeTokens(false);
        }
    });
}

StyleConfig::~StyleConfig()
{
    if (QCoreApplication *app = QCoreApplication::instance()) {
        app->removeEventFilter(this);
    }
}

const SchemeTokens &StyleConfig::schemeTokens() const
{
    return m_schemeTokens;
}

SchemeTokens StyleConfig::readSchemeTokens(const KSharedConfig::Ptr &config)
{
    const KSharedConfig::Ptr cfg = config ? config : KSharedConfig::openConfig(QStringLiteral("kdeglobals"));
    SchemeTokens tokens;
    tokens.windowActive = readColorSet(QPalette::Active, KColorScheme::Window, cfg);
    tokens.windowInactive = readColorSet(QPalette::Inactive, KColorScheme::Window, cfg);
    tokens.viewActive = readColorSet(QPalette::Active, KColorScheme::View, cfg);
    tokens.viewInactive = readColorSet(QPalette::Inactive, KColorScheme::View, cfg);
    tokens.buttonActive = readColorSet(QPalette::Active, KColorScheme::Button, cfg);
    tokens.buttonInactive = readColorSet(QPalette::Inactive, KColorScheme::Button, cfg);
    tokens.selectionActive = readColorSet(QPalette::Active, KColorScheme::Selection, cfg);
    tokens.selectionInactive = readColorSet(QPalette::Inactive, KColorScheme::Selection, cfg);

    tokens.hasHeaderSet = KColorScheme::isColorSetSupported(cfg, KColorScheme::Header);
    if (tokens.hasHeaderSet) {
        tokens.headerActive = readColorSet(QPalette::Active, KColorScheme::Header, cfg);
        tokens.headerInactive = readColorSet(QPalette::Inactive, KColorScheme::Header, cfg);
    } else {
        const KConfigGroup wm(cfg, QStringLiteral("WM"));
        if (wm.hasKey("activeBackground")) {
            tokens.hasHeaderSet = true;
            tokens.headerActive.background = wm.readEntry("activeBackground", QColor());
            tokens.headerActive.foreground = wm.readEntry("activeForeground", QColor());
            tokens.headerInactive.background = wm.readEntry("inactiveBackground", tokens.headerActive.background);
            tokens.headerInactive.foreground = wm.readEntry("inactiveForeground", tokens.headerActive.foreground);
        }
    }
    return tokens;
}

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

    refreshSchemeTokens(false);
}

bool StyleConfig::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == QCoreApplication::instance() && event) {
        if (event->type() == QEvent::ApplicationPaletteChange) {
            refreshSchemeTokens(true);
        } else if (event->type() == QEvent::DynamicPropertyChange) {
            const auto *propEvent = static_cast<QDynamicPropertyChangeEvent *>(event);
            if (propEvent->propertyName() == QByteArrayLiteral("KDE_COLOR_SCHEME_PATH")) {
                refreshSchemeTokens(true);
            }
        }
    }
    return QObject::eventFilter(watched, event);
}

KSharedConfig::Ptr StyleConfig::activeSchemeConfig() const
{
    if (const QCoreApplication *app = QCoreApplication::instance()) {
        const QString appSchemePath = app->property("KDE_COLOR_SCHEME_PATH").toString();
        if (!appSchemePath.isEmpty()) {
            return KSharedConfig::openConfig(appSchemePath, KConfig::SimpleConfig);
        }
    }
    return m_globalsConfig;
}

void StyleConfig::refreshSchemeTokens(bool reparseConfig)
{
    const KSharedConfig::Ptr cfg = activeSchemeConfig();
    if (reparseConfig && cfg) {
        cfg->reparseConfiguration();
    }
    const SchemeTokens next = readSchemeTokens(cfg);
    if (next != m_schemeTokens) {
        m_schemeTokens = next;
        Q_EMIT colorSchemeChanged();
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
