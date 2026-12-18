/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "colors.h"

#include <KDecoration3/DecoratedWindow>

#include <KColorScheme>

#include <QPalette>

#include <algorithm>
#include <cmath>
#include <utility>

namespace PlasmaFusion
{

using KDecoration3::ColorGroup;
using KDecoration3::ColorRole;

namespace
{
const QColor s_ink(20, 24, 39); // #141827, light-scheme text; light boards tint with rgba(20,24,39,a)
const QColor s_defaultAccent(47, 111, 223); // #2f6fdf
const QColor s_defaultAccentTop(50, 113, 223); // #3271df
const QColor s_defaultAccentBottom(40, 100, 204); // #2864cc

QColor valid(const QColor &c, const QColor &fallback)
{
    return c.isValid() ? c : fallback;
}

qreal linearChannel(qreal v)
{
    return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
}

qreal contrastWithWhite(const QColor &c)
{
    const qreal l = 0.2126 * linearChannel(c.redF()) + 0.7152 * linearChannel(c.greenF()) + 0.0722 * linearChannel(c.blueF());
    return 1.05 / (l + 0.05);
}

std::pair<QColor, QColor> verticalAccentStops(const QColor &accent)
{
    if (accent.rgb() == s_defaultAccent.rgb()) {
        return {s_defaultAccentTop, s_defaultAccentBottom};
    }
    float h = 0;
    float s = 0;
    float l = 0;
    float a = 1;
    accent.getHslF(&h, &s, &l, &a);
    if (h < 0) {
        h = 0;
    }
    const QColor bottom = QColor::fromHslF(h, s, std::clamp(l - 0.04f, 0.05f, 1.0f));
    if (contrastWithWhite(accent) < 4.5) {
        // Custom accent is already near the AA ceiling against white glyphs: avoid lifting the top stop.
        return {accent, bottom};
    }
    QColor top = QColor::fromHslF(h, s, std::clamp(l + 0.03f, 0.0f, 0.85f));
    if (contrastWithWhite(top) < 4.5) {
        float lo = l;
        float hi = std::clamp(l + 0.03f, 0.0f, 0.85f);
        for (int i = 0; i < 8; ++i) {
            const float mid = 0.5f * (lo + hi);
            const QColor probe = QColor::fromHslF(h, s, mid);
            if (contrastWithWhite(probe) >= 4.5) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        top = QColor::fromHslF(h, s, lo);
    }
    return {top, bottom};
}

// The 3 px ring of a hovered button is the scheme's DecorationHover (#5b9dff next to the #2f6fdf
// accent, Windows.dc.html:108) at 30 %. A window whose accent differs from the global one (its own
// colour scheme) gets a lighter, more saturated version of its accent instead.
QColor hoverColor(const QColor &accent)
{
    const KColorScheme selection(QPalette::Active, KColorScheme::Selection);
    if (selection.background().color().rgb() == accent.rgb()) {
        const QColor hover = selection.decoration(KColorScheme::HoverColor).color();
        if (hover.isValid()) {
            return hover;
        }
    }
    float h, s, l, a;
    accent.getHslF(&h, &s, &l, &a);
    return QColor::fromHslF(h < 0 ? 0 : h, qMin(1.0f, s * 1.35f), qMin(0.85f, l + 0.15f));
}

// Focus highlight for Always-on-Top windows: DecorationFocus from the matching Window colour
// scheme (#8ab8ff dark, #2f6fdf light, #ffd23f high contrast, or the session's wallpaper accent),
// falling back to the window's own accent when it uses a different per-window scheme or the scheme
// leaves FocusColor unset or transparent.
QColor keepAboveFocusColor(const QColor &windowActive, const QColor &accent)
{
    const KColorScheme windowScheme(QPalette::Active, KColorScheme::Window);
    const KColorScheme selectionScheme(QPalette::Active, KColorScheme::Selection);
    if (windowScheme.background().color().rgb() == windowActive.rgb() && selectionScheme.background().color().rgb() == accent.rgb()) {
        const QColor focus = windowScheme.decoration(KColorScheme::FocusColor).color();
        if (focus.isValid() && focus.alpha() > 0) {
            return focus;
        }
    }
    return accent;
}
} // namespace

QColor mix(const QColor &a, const QColor &b, qreal t)
{
    if (t <= 0) {
        return a;
    }
    if (t >= 1) {
        return b;
    }
    return QColor::fromRgbF(a.redF() + (b.redF() - a.redF()) * t,
                            a.greenF() + (b.greenF() - a.greenF()) * t,
                            a.blueF() + (b.blueF() - a.blueF()) * t,
                            a.alphaF() + (b.alphaF() - a.alphaF()) * t);
}

QColor withAlpha(const QColor &c, qreal alpha)
{
    QColor r(c);
    r.setAlphaF(qBound(0.0, c.alphaF() * alpha, 1.0));
    return r;
}

Colors Colors::fromWindow(const KDecoration3::DecoratedWindow *window)
{
    Colors c;
    const QPalette palette = window ? window->palette() : QPalette();
    if (window) {
        c.titleActive = window->color(ColorGroup::Active, ColorRole::TitleBar);
        c.titleInactive = window->color(ColorGroup::Inactive, ColorRole::TitleBar);
        c.textActive = window->color(ColorGroup::Active, ColorRole::Foreground);
        c.textInactive = window->color(ColorGroup::Inactive, ColorRole::Foreground);
    }
    // Colors.dc.html defaults (Plasma Fusion Dark) for anything the scheme leaves out
    c.titleActive = valid(c.titleActive, QColor(34, 40, 64));
    c.titleInactive = valid(c.titleInactive, c.titleActive);
    c.textActive = valid(c.textActive, QColor(232, 235, 244));
    c.textInactive = valid(c.textInactive, c.textActive);
    c.windowActive = valid(palette.color(QPalette::Active, QPalette::Window), c.titleActive);
    c.windowInactive = valid(palette.color(QPalette::Inactive, QPalette::Window), c.windowActive);
    c.accent = valid(palette.color(QPalette::Active, QPalette::Highlight), s_defaultAccent);
    c.accent.setAlpha(255);
    const auto [accentTop, accentBottom] = verticalAccentStops(c.accent);
    c.accentTop = accentTop;
    c.accentBottom = accentBottom;

    c.dark = qGray(c.titleActive.rgb()) < 128;
    c.accentRing = withAlpha(hoverColor(c.accent), 0.30);
    const QColor keepAboveFocus = keepAboveFocusColor(c.windowActive, c.accent);
    const bool highContrast = c.windowActive.rgb() == QColor(Qt::black).rgb() && c.textActive.rgb() == QColor(Qt::white).rgb();
    c.keepAboveOutlineActive = QColor(keepAboveFocus.red(), keepAboveFocus.green(), keepAboveFocus.blue(), highContrast ? 255 : 245);
    c.keepAboveOutlineInactive = QColor(keepAboveFocus.red(), keepAboveFocus.green(), keepAboveFocus.blue(), highContrast ? 210 : 165);
    c.activeWindowOutline = QColor(c.accent.red(), c.accent.green(), c.accent.blue(), highContrast ? 255 : (c.dark ? 225 : 210));
    c.glyphActive = c.textActive;
    if (c.dark) {
        // Main.dc.html:94-96, 145-147; Windows.dc.html:120, spec 5 & 6
        c.tint = Qt::white;
        c.glyphInactive = QColor(163, 171, 194); // #a3abc2
        c.dot = QColor(136, 145, 170); // #8891aa
        c.dotInactiveOpacity = 0.40;
        c.fillActive = 0.10;
        c.fillInactive = 0.07;
        c.fillDisabled = 0.05;
        c.edgeActiveOpacity = 0.12;
        c.edgeInactiveOpacity = 0.08;
        c.topRimOpacity = 0.22;
        c.shadow = Qt::black;
        c.shadowActiveOpacity = 0.48;
        c.shadowContactActiveOpacity = 0.34;
        c.shadowInactiveOpacity = 0.26;
    } else {
        // MainLight.dc.html:76, 94-96, 138, 145-147
        c.tint = s_ink;
        c.glyphInactive = QColor(91, 98, 120); // #5b6278
        c.dot = QColor(154, 160, 178); // #9aa0b2
        c.dotInactiveOpacity = 0.45;
        c.fillActive = 0.10;
        c.fillInactive = 0.07;
        c.fillDisabled = 0.04;
        c.edgeActiveOpacity = 0.13;
        c.edgeInactiveOpacity = 0.09;
        c.topRimOpacity = 0.92;
        c.shadow = s_ink;
        c.shadowActiveOpacity = 0.15;
        c.shadowContactActiveOpacity = 0.09;
        c.shadowInactiveOpacity = 0.09;
    }
    return c;
}

QColor Colors::edge(bool active) const
{
    // Windows.dc.html spec 5 / MainLight.dc.html: 1 px outer occlusion border, opaque over the window background.
    const QColor base = active ? windowActive : windowInactive;
    QColor e = mix(QColor(base.red(), base.green(), base.blue()), tint, active ? edgeActiveOpacity : edgeInactiveOpacity);
    e.setAlpha(255);
    return e;
}

} // namespace PlasmaFusion
