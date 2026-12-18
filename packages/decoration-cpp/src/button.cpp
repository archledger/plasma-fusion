/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "button.h"

#include "decoration.h"

#include <KDecoration3/DecoratedWindow>

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QIcon>
#include <QLocale>
#include <QMouseEvent>
#include <QPaintEngine>
#include <QPainter>
#include <QPainterPath>
#include <QTimer>
#include <QVariantAnimation>

#include <cmath>

namespace PlasmaFusion
{

using KDecoration3::DecorationButtonType;

namespace
{
constexpr int s_hoverDuration = 150; // ms at AnimationDurationFactor 1
constexpr int s_pressDuration = 80;

// The board's tooltip text is English; the plugin has no translations, so other languages keep
// KWin's translated "Maximize" / "Restore".
bool englishUi()
{
    static const bool english = QLocale::system().uiLanguages().value(0, QStringLiteral("en")).startsWith(QLatin1String("en"));
    return english;
}

QColor darker(const QColor &c, qreal amount)
{
    // the pressed look: the colour under 20 % black (Aurorae part: PRESS_DARKEN)
    return QColor::fromRgbF(c.redF() * (1 - amount), c.greenF() * (1 - amount), c.blueF() * (1 - amount), c.alphaF());
}

qreal paintScale(const QPainter *painter, const Decoration *deco)
{
    if (painter && painter->device()) {
        const qreal dpr = painter->device()->devicePixelRatioF();
        if (dpr > 0) {
            return dpr;
        }
    }
    if (deco) {
        const qreal dpx = deco->devicePixel();
        if (dpx > 0) {
            return 1.0 / dpx;
        }
    }
    return 1.0;
}

qreal hairlineForScale(qreal scale)
{
    return scale > 0 ? std::max(1.0, std::floor(scale + 0.25)) / scale : 1.0;
}

// Dominant horizontal/vertical edge offset from the 24-unit grid centre (12, 12), in logical px.
// Snapping the edge rather than only the centre keeps even-dpx strokes crisp on both centred
// bars (Minimize at y=12) and inset box edges (Maximize at x/y = 6, 18 -> ±0.25 * size).
QPointF glyphEdgeOffset(Glyph glyph, qreal size)
{
    const qreal u = size / 24.0;
    switch (glyph) {
    case Glyph::Maximize:
        return QPointF(6.0 * u, 6.0 * u);
    case Glyph::Restore:
        return QPointF(6.0 * u, 2.0 * u);
    case Glyph::Shade:
    case Glyph::Unshade:
        return QPointF(0.0, 6.0 * u);
    case Glyph::KeepAbove:
    case Glyph::KeepBelow:
        return QPointF(0.0, 7.0 * u);
    case Glyph::OnAllDesktops:
        return QPointF(0.0, 8.0 * u);
    default:
        return QPointF(0.0, 0.0);
    }
}

qreal snapGlyphAxis(qreal centerCoord, qreal edgeOffset, qreal scale, int strokeDpx)
{
    const qreal edgeDpx = (centerCoord - edgeOffset) * scale;
    const qreal snappedEdgeDpx = (strokeDpx % 2 != 0) ? (std::floor(edgeDpx) + 0.5) : std::round(edgeDpx);
    return snappedEdgeDpx / scale + edgeOffset;
}

// Glyph strokes: 1.8 units of the 24 grid (Windows.dc.html svg.i). Snap stroke thickness to whole
// device pixels and align each glyph's dominant horizontal/vertical edges to a pixel centre
// (N + 0.5) for odd-dpx strokes or an integer pixel boundary (N) for even-dpx strokes so strokes
// stay crisp at every DPR.
void paintGlyph(QPainter *painter, Glyph glyph, const QPointF &center, qreal size, qreal strokeUnits, const QColor &color, qreal scale)
{
    if (glyph == Glyph::None || color.alpha() == 0) {
        return;
    }
    const qreal safeScale = scale > 0 ? scale : 1.0;
    const qreal rawStroke = strokeUnits * size / 24.0;
    const int strokeDpx = std::max(1, int(std::lround(rawStroke * safeScale)));
    const qreal strokeWidth = qreal(strokeDpx) / safeScale;
    const QPointF edgeOffset = glyphEdgeOffset(glyph, size);
    const QPointF c(snapGlyphAxis(center.x(), edgeOffset.x(), safeScale, strokeDpx), snapGlyphAxis(center.y(), edgeOffset.y(), safeScale, strokeDpx));
    QTransform t;
    t.translate(c.x() - size / 2, c.y() - size / 2);
    t.scale(size / 24.0, size / 24.0);
    const QPainterPath path = t.map(glyphPath(glyph));
    QPen pen(color, strokeWidth, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin);
    painter->setPen(pen);
    painter->setBrush(Qt::NoBrush);
    painter->drawPath(path);
}

void paintCircleCrescent(QPainter *painter, const QRectF &circle, qreal thickness, const QColor &color)
{
    if (thickness <= 0 || color.alpha() == 0) {
        return;
    }
    painter->save();
    QPainterPath clip;
    clip.addEllipse(circle);
    painter->setClipPath(clip, Qt::IntersectClip);
    painter->setClipRect(QRectF(circle.left() - 1, circle.top() - 1, circle.width() + 2, circle.height() * 0.5 + thickness), Qt::IntersectClip);
    QPainterPath crescent;
    crescent.addEllipse(circle);
    crescent.addEllipse(circle.translated(0, thickness));
    crescent.setFillRule(Qt::OddEvenFill);
    painter->setPen(Qt::NoPen);
    painter->setBrush(color);
    painter->drawPath(crescent);
    painter->restore();
}
} // namespace

Button::Button(DecorationButtonType type, KDecoration3::Decoration *decoration, QObject *parent)
    : KDecoration3::DecorationButton(type, decoration, parent)
{
    init();
}

Button::Button(QObject *parent, const QVariantList &args)
    : Button(args.value(0).value<DecorationButtonType>(), args.value(1).value<KDecoration3::Decoration *>(), parent)
{
    // Plugin-factory buttons are instantiated standalone by offscreen exporters (kde-gtk-config's
    // DummyDecorationBridge) and System Settings' titlebar-button preview, which paint the button
    // directly without hovering the parent Decoration or laying it out in Decoration::m_left/m_right.
    m_standalone = true;
}

Button::~Button() = default;

void Button::init()
{
    const QEasingCurve curve = Decoration::standardEasing();
    m_hoverAnimation = new QVariantAnimation(this);
    m_hoverAnimation->setEasingCurve(curve);
    connect(m_hoverAnimation, &QVariantAnimation::valueChanged, this, [this](const QVariant &v) {
        m_hover = v.toReal();
        update();
    });
    m_pressAnimation = new QVariantAnimation(this);
    m_pressAnimation->setEasingCurve(curve);
    connect(m_pressAnimation, &QVariantAnimation::valueChanged, this, [this](const QVariant &v) {
        m_press = v.toReal();
        update();
    });

    connect(this, &KDecoration3::DecorationButton::hoveredChanged, this, &Button::onHoveredChanged);
    connect(this, &KDecoration3::DecorationButton::pressedChanged, this, [this](bool pressed) {
        animateTo(m_pressAnimation, m_press, pressed ? 1 : 0, s_pressDuration);
    });

    if (type() == DecorationButtonType::Maximize) {
        m_snapTimer = new QTimer(this);
        m_snapTimer->setSingleShot(true);
        m_snapTimer->setInterval(SnapDelay);
        connect(m_snapTimer, &QTimer::timeout, this, &Button::onSnapTimeout);
    }
    if (type() == DecorationButtonType::Menu) {
        if (auto *w = decoration() ? decoration()->window() : nullptr) {
            connect(w, &KDecoration3::DecoratedWindow::iconChanged, this, [this] {
                update();
            });
        }
    }
}

Decoration *Button::fusionDecoration() const
{
    return qobject_cast<Decoration *>(decoration());
}

void Button::setVisualRect(const QRectF &rect)
{
    if (m_visual != rect) {
        m_visual = rect;
        update();
    }
}

void Button::animateTo(QVariantAnimation *animation, qreal current, qreal target, int baseDuration)
{
    Decoration *deco = fusionDecoration();
    const int duration = deco ? deco->animationDuration(baseDuration) : baseDuration;
    animation->stop();
    animation->setEasingCurve(Decoration::standardEasing());
    if (m_standalone || duration <= 0 || qFuzzyCompare(current, target)) {
        if (animation == m_hoverAnimation) {
            m_hover = target;
        } else {
            m_press = target;
        }
        update();
        return;
    }
    animation->setDuration(int(duration * std::abs(target - current)) + 1);
    animation->setStartValue(current);
    animation->setEndValue(target);
    animation->start();
}

void Button::onHoveredChanged(bool hovered)
{
    animateTo(m_hoverAnimation, m_hover, hovered ? 1 : 0, s_hoverDuration);
    if (Decoration *deco = fusionDecoration()) {
        deco->buttonHoverChanged();
    }
    if (!m_snapTimer) {
        return;
    }
    if (hovered && !isPressed()) {
        Decoration *deco = fusionDecoration();
        if (deco && deco->snapHoldAllowed() && englishUi()) {
            // Windows.dc.html tooltip; replaces the text KDecoration just requested (KWin shows
            // the last request after its wake-up delay).
            deco->requestShowToolTip(isChecked() ? QStringLiteral("Restore \u00b7 hold for snap layouts")
                                                 : QStringLiteral("Maximize \u00b7 hold for snap layouts"));
        }
        // With SnapLayoutsOnHover=true, resting on maximize of the active window for 600 ms opens
        // the snap layouts too (never in tablet mode).
        if (deco && deco->snapHoverAllowed()) {
            m_snapMode = SnapMode::Hover;
            m_snapTimer->start();
        }
    } else if (!hovered && m_snapMode != SnapMode::None) {
        // Leaving the button ends the hover trigger, and a press that slides off the button
        // (which cancels its click as well) does not open the snap layouts either.
        m_snapTimer->stop();
        m_snapMode = SnapMode::None;
    }
}

void Button::mousePressEvent(QMouseEvent *event)
{
    KDecoration3::DecorationButton::mousePressEvent(event);
    if (!m_snapTimer) {
        return;
    }
    // A press cancels the hover trigger; holding the left button starts the hold trigger.
    m_snapTimer->stop();
    m_snapMode = SnapMode::None;
    m_snapFiredOnHold = false;
    Decoration *deco = fusionDecoration();
    if (event->button() == Qt::LeftButton && isPressed() && deco && deco->snapHoldAllowed()) {
        m_snapMode = SnapMode::Hold;
        m_snapTimer->start();
    }
}

void Button::mouseReleaseEvent(QMouseEvent *event)
{
    if (m_snapTimer) {
        m_snapTimer->stop();
        m_snapMode = SnapMode::None;
    }
    if (m_snapFiredOnHold && event->button() == Qt::LeftButton) {
        // The hold opened the snap layouts: release without toggling maximize (the base class
        // clicks only when the release is inside the button).
        m_snapFiredOnHold = false;
        QMouseEvent outside(event->type(),
                            QPointF(-1e6, -1e6),
                            event->globalPosition(),
                            event->button(),
                            event->buttons(),
                            event->modifiers(),
                            event->pointingDevice());
        KDecoration3::DecorationButton::mouseReleaseEvent(&outside);
        event->setAccepted(outside.isAccepted());
        return;
    }
    KDecoration3::DecorationButton::mouseReleaseEvent(event);
}

void Button::onSnapTimeout()
{
    Decoration *deco = fusionDecoration();
    const SnapMode mode = m_snapMode;
    m_snapMode = SnapMode::None;
    if (!deco) {
        return;
    }
    if (mode == SnapMode::Hover && deco->snapHoverAllowed() && isHovered() && !isPressed() && !deco->snapHoverFired()) {
        deco->setSnapHoverFired();
        invokeSnapLayouts();
    } else if (mode == SnapMode::Hold && deco->snapHoldAllowed() && isPressed() && isHovered()) {
        m_snapFiredOnHold = true;
        invokeSnapLayouts();
    }
}

void Button::invokeSnapLayouts()
{
    if (Decoration *deco = fusionDecoration()) {
        deco->requestHideToolTip();
    }
    // The KWin global shortcut registered by the plasmafusion-snap script, through kglobalaccel
    // (hosted by KWin itself): asynchronous, never wait for the reply inside the compositor.
    QDBusMessage message = QDBusMessage::createMethodCall(QStringLiteral("org.kde.kglobalaccel"),
                                                          QStringLiteral("/component/kwin"),
                                                          QStringLiteral("org.kde.kglobalaccel.Component"),
                                                          QStringLiteral("invokeShortcut"));
    message << QStringLiteral("Plasma Fusion: Snap Layouts");
    QDBusConnection::sessionBus().asyncCall(message);
}

Glyph Button::glyph() const
{
    switch (type()) {
    case DecorationButtonType::Minimize:
        return Glyph::Minimize;
    case DecorationButtonType::Maximize:
        return isChecked() ? Glyph::Restore : Glyph::Maximize;
    case DecorationButtonType::Close:
        return Glyph::Close;
    case DecorationButtonType::KeepAbove:
        return Glyph::KeepAbove;
    case DecorationButtonType::KeepBelow:
        return Glyph::KeepBelow;
    case DecorationButtonType::OnAllDesktops:
        return Glyph::OnAllDesktops;
    case DecorationButtonType::Shade:
        return isChecked() ? Glyph::Unshade : Glyph::Shade;
    case DecorationButtonType::ContextHelp:
        return Glyph::ContextHelp;
    case DecorationButtonType::ApplicationMenu:
        return Glyph::ApplicationMenu;
    case DecorationButtonType::ExcludeFromCapture:
        return Glyph::ExcludeFromCapture;
    default:
        return Glyph::None;
    }
}

void Button::paint(QPainter *painter, const QRectF &repaintArea)
{
    Q_UNUSED(repaintArea)
    if (!isVisible() || type() == DecorationButtonType::Spacer) {
        return;
    }
    Decoration *deco = fusionDecoration();
    if (!deco) {
        return;
    }
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing);
    painter->setRenderHint(QPainter::SmoothPixmapTransform);
    if (type() == DecorationButtonType::Menu) {
        paintIcon(painter);
    } else if (deco->buttonStyle() == ButtonStyle::LeftCircles) {
        paintDot(painter);
    } else {
        paintCircle(painter);
    }
    painter->restore();
}

void Button::paintIcon(QPainter *painter) const
{
    const Decoration *deco = fusionDecoration();
    const auto *window = deco->window();
    QIcon icon = window ? window->icon() : QIcon();
    if (icon.isNull()) {
        icon = QIcon::fromTheme(QStringLiteral("application-x-executable"));
    }
    QRectF rect = m_visual.isEmpty() ? QRectF(geometry().center() - QPointF(13, 13), QSizeF(26, 26)) : m_visual;
    const qreal dpr = paintScale(painter, deco);
    // Snap the icon to device pixels so it is not resampled.
    rect =
        QRectF(std::round(rect.x() * dpr) / dpr, std::round(rect.y() * dpr) / dpr, std::round(rect.width() * dpr) / dpr, std::round(rect.height() * dpr) / dpr);
    const QPixmap pixmap = icon.pixmap(rect.size().toSize(), dpr);
    // Windows.dc.html:95 inactive windows show the icon at 60 %
    painter->setOpacity(painter->opacity() * (0.6 + 0.4 * deco->activeProgress()));
    painter->drawPixmap(rect, pixmap, QRectF(QPointF(0, 0), QSizeF(pixmap.size())));
}

void Button::paintCircle(QPainter *painter) const
{
    const Decoration *deco = fusionDecoration();
    const Colors &c = deco->colors();
    const Metrics &m = deco->metrics();
    const bool offscreenStandalone = m_standalone || (painter->paintEngine() && painter->paintEngine()->type() == QPaintEngine::SVG);
    const qreal opacity = offscreenStandalone ? 1.0 : deco->buttonsOpacity();
    if (opacity <= 0.001) {
        return;
    }
    painter->setOpacity(painter->opacity() * opacity);

    QRectF circle = m_visual;
    if (circle.isEmpty()) {
        const qreal s = std::min(geometry().width(), geometry().height()) * m.circle / (m.circle + m.gap);
        circle = QRectF(geometry().center() - QPointF(s / 2, s / 2), QSizeF(s, s));
    }
    const qreal t = deco->activeProgress();
    const bool close = type() == DecorationButtonType::Close;
    // Toggle buttons that are on (keep above, on all desktops, ...) keep the pressed accent look.
    const bool toggled = isCheckable() && isChecked() && type() != DecorationButtonType::Maximize && type() != DecorationButtonType::Shade;

    QColor topFill;
    QColor botFill;
    QColor glyphColor;
    qreal ring = 0;
    qreal glintAlpha = 0;
    qreal pressShadowAlpha = 0;
    if (!isEnabled()) {
        topFill = withAlpha(c.tint, c.fillDisabled);
        botFill = topFill;
        glyphColor = withAlpha(c.glyphActive, 0.30);
    } else {
        // Rest: Main.dc.html:94-96 (inactive) and 145-147 (active): tint 7 % / 10 %, close red only
        // on the active window (Windows.dc.html spec 3, vertical micro-shading + top glint).
        const QColor restNeutralActive = withAlpha(c.tint, c.fillActive);
        const QColor restInactive = withAlpha(c.tint, c.fillInactive);
        const QColor restTop = close ? s_closeTop : restNeutralActive;
        const QColor restBot = close ? s_closeRed : restNeutralActive;
        topFill = mix(restInactive, restTop, t);
        botFill = mix(restInactive, restBot, t);
        glyphColor = mix(c.glyphInactive, close ? QColor(Qt::white) : c.glyphActive, t);
        // Hover (Windows.dc.html:108): vertical accent gradient (close: red), white glyph, 3 px ring.
        // Offscreen exporters (kde-gtk-config) synthesize MouseButtonPress without HoverEnter for
        // pressed assets, so standalone buttons treat a press as hovered too.
        const qreal hoverEff = m_standalone ? std::max(m_hover, m_press) : m_hover;
        const qreal hot = std::max(hoverEff, toggled ? 1.0 : 0.0);
        const QColor hotTop = close ? s_closeTop : c.accentTop;
        const QColor hotBot = close ? s_closeRed : c.accentBottom;
        topFill = mix(topFill, hotTop, hot);
        botFill = mix(botFill, hotBot, hot);
        glyphColor = mix(glyphColor, Qt::white, hot);
        ring = hoverEff;
        // Pressed (and toggled on): darkened 20 % with inner top depression shadow and suppressed glint.
        const qreal press = std::max(m_press * hoverEff, toggled ? 1.0 : 0.0);
        if (press > 0) {
            topFill = darker(topFill, 0.20 * press);
            botFill = darker(botFill, 0.20 * press);
        }
        const qreal baseGlint = close ? 0.22 * std::max(t, hot) : 0.24 * hot;
        glintAlpha = baseGlint * (1.0 - press);
        pressShadowAlpha = (c.dark ? 0.32 : 0.14) * press;
    }

    painter->setPen(Qt::NoPen);
    if (ring > 0.001) {
        const QColor ringColor = close ? withAlpha(s_closeRed, 0.30) : c.accentRing;
        const qreal grow = 3.0 * circle.width() / 28.0;
        painter->setBrush(withAlpha(ringColor, ring));
        painter->drawEllipse(circle.adjusted(-grow, -grow, grow, grow));
    }
    if (topFill == botFill) {
        painter->setBrush(topFill);
    } else {
        QLinearGradient grad(circle.topLeft(), circle.bottomLeft());
        grad.setColorAt(0.0, topFill);
        grad.setColorAt(1.0, botFill);
        painter->setBrush(grad);
    }
    painter->drawEllipse(circle);
    const qreal dpr = paintScale(painter, deco);
    const qreal dpx = 1.0 / dpr;
    const qreal glintWidth = qFuzzyCompare(dpx, deco->devicePixel()) ? m.hairline : hairlineForScale(dpr);
    if (glintAlpha > 0.001) {
        QColor glint = Qt::white;
        glint.setAlphaF(glintAlpha);
        paintCircleCrescent(painter, circle, glintWidth, glint);
    }
    if (pressShadowAlpha > 0.001) {
        QColor shadow(0, 0, 0);
        shadow.setAlphaF(pressShadowAlpha);
        paintCircleCrescent(painter, circle, 2.0 * dpx, shadow);
    }
    paintGlyph(painter, glyph(), circle.center(), m.glyph * circle.width() / m.circle, 1.8, glyphColor, dpr);
}

void Button::paintDot(QPainter *painter) const
{
    // Windows.dc.html:116-125: plain 13 px circles at rest (#8891aa); hovering any of them shows all
    // in colour with glyphs, close red, the others the accent (the Aurorae -Left themes' group hover).
    const Decoration *deco = fusionDecoration();
    const Colors &c = deco->colors();
    const Metrics &m = deco->metrics();
    QRectF dot = m_visual;
    if (dot.isEmpty()) {
        dot = QRectF(geometry().center() - QPointF(m.dot / 2, m.dot / 2), QSizeF(m.dot, m.dot));
    }
    const qreal t = deco->activeProgress();
    // Tablet mode (TABLET.md 4.9, nothing may depend on hover): the active window shows the hover
    // look all the time, and every window shows the glyphs.
    const bool tablet = deco->isTablet();
    const qreal hoverEff = m_standalone ? std::max(m_hover, m_press) : m_hover;
    const qreal group =
        tablet ? std::max(deco->groupHoverProgress(), t) : (m_standalone ? std::max(deco->groupHoverProgress(), hoverEff) : deco->groupHoverProgress());
    const bool close = type() == DecorationButtonType::Close;
    QColor topFill = withAlpha(c.dot, c.dotInactiveOpacity + (1 - c.dotInactiveOpacity) * t);
    QColor botFill = topFill;
    QColor glyphColor = withAlpha(QColor(Qt::white), tablet ? 1.0 : group);
    if (!isEnabled()) {
        topFill = withAlpha(c.dot, 0.30);
        botFill = topFill;
        glyphColor = withAlpha(QColor(Qt::white), 0.5 * group);
    } else {
        topFill = mix(topFill, close ? s_closeTop : c.accentTop, group);
        botFill = mix(botFill, close ? s_closeRed : c.accentBottom, group);
        const bool toggled = isCheckable() && isChecked() && type() != DecorationButtonType::Maximize;
        const qreal press = std::max(m_press * hoverEff, toggled ? 1.0 : 0.0);
        if (press > 0) {
            topFill = darker(topFill, 0.20 * press);
            botFill = darker(botFill, 0.20 * press);
        }
    }
    painter->setPen(Qt::NoPen);
    if (topFill == botFill) {
        painter->setBrush(topFill);
    } else {
        QLinearGradient grad(dot.topLeft(), dot.bottomLeft());
        grad.setColorAt(0.0, topFill);
        grad.setColorAt(1.0, botFill);
        painter->setBrush(grad);
    }
    painter->drawEllipse(dot);
    paintGlyph(painter, glyph(), dot.center(), m.dotGlyph * dot.width() / m.dot, 2.4, glyphColor, paintScale(painter, deco));
}

} // namespace PlasmaFusion

#include "moc_button.cpp"
