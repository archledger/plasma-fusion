/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    pfdeco-preview: offline test tool for the Plasma Fusion decoration (not installed).

    Loads the built plugin through its plugin factory with a mock KDecoration3 bridge (the same
    private interface KWin and the Window Decorations settings page implement), drives it through
    window states, hover and press events, and composites what KWin would show (shadow nine-patch,
    client area clipped with the border radius, decoration image, outline) into PNG files at the
    given scales. It also checks the snap-layouts trigger against a fake kglobalaccel D-Bus service
    and the tablet-mode title bars against a fake org.kde.KWin.TabletModeManager when a session bus
    is available (run it under dbus-run-session), the 40 px title bar on short screens through a
    fake KWin output, and the shadow at 200 % against an exact Gaussian rendered at 2x. Built
    against KDecoration 6.8 (PFDECO_HAVE_STYLES), it also checks the "styles" of the plugin
    metadata and the shadow-only decoration KWin asks for with the "style" argument.

      pfdeco-preview --out DIR --scheme FILE.colors --name dark [--fonts DIR] [--backdrop PNG]
                     [--frame X,Y,W,H] [--scales 1,1.3333333]

    With --fuzz it runs random scenes instead (runFuzz below: random configuration, button lists,
    fonts, window states, screens, input events), --scenes of them from the generator seeded with
    --seed; PF_FUZZ_COUNT and PF_FUZZ_SEED give the defaults.

    The caller sets XDG_CONFIG_HOME to a scratch directory; the tool writes plasmafusionrc and
    kwinrc there for each scene (kdeglobals should be the colour scheme, for the accent ring).
*/

#include "../src/shadow.h"

#include <KDecoration3/DecoratedWindow>
#include <KDecoration3/Decoration>
#include <KDecoration3/DecorationButton>
#include <KDecoration3/DecorationSettings>
#include <KDecoration3/DecorationShadow>
#include <KDecoration3/Private/DecoratedWindowPrivate>
#include <KDecoration3/Private/DecorationBridge>
#include <KDecoration3/Private/DecorationSettingsPrivate>

#include <KColorScheme>
#include <KConfig>
#include <KConfigGroup>
#include <KPluginFactory>
#include <KPluginMetaData>
#include <KSharedConfig>

#include <QAbstractAnimation>
#include <QCommandLineParser>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDir>
#include <QEasingCurve>
#include <QEventLoop>
#include <QFileInfo>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QHoverEvent>
#include <QIcon>
#include <QImage>
#include <QJsonObject>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QPluginLoader>
#include <QRandomGenerator>
#include <QTextStream>
#include <QTimer>
#include <QVariantAnimation>
#include <QWheelEvent>

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>

using namespace KDecoration3;

namespace
{

QTextStream &out()
{
    static QTextStream s(stdout);
    return s;
}

void wait(int ms)
{
    QEventLoop loop;
    QTimer::singleShot(ms, &loop, &QEventLoop::quit);
    loop.exec();
}

struct WindowState {
    bool active = true;
    QString caption = QStringLiteral("Appearance");
    bool maximized = false;
    bool maximizedH = false;
    bool maximizedV = false;
    qreal width = 650;
    qreal height = 504;
    Qt::Edges edges;
    qreal scale = 1;
    bool shaded = false;
    bool keepAbove = false;
    bool keepBelow = false;
    bool onAllDesktops = false;
    bool maximizeable = true;
    bool closeable = true;
    bool minimizeable = true;
    bool contextHelp = false;
    bool shadeable = false;
    bool moveable = true;
    bool resizeable = true;
    bool modal = false;
    QIcon icon;
    KSharedConfig::Ptr scheme;
    // what the decoration requested
    int toggleMaximize = 0;
    int close = 0;
    int minimize = 0;
    int menu = 0;
    QString toolTip;
};

class MockWindow : public DecoratedWindowPrivateV4
{
public:
    MockWindow(DecoratedWindow *client, Decoration *decoration, WindowState *state)
        : DecoratedWindowPrivateV4(client, decoration)
        , st(state)
    {
    }

    WindowState *st;

    DecoratedWindow *w()
    {
        return window();
    }

    bool isActive() const override
    {
        return st->active;
    }
    QString caption() const override
    {
        return st->caption;
    }
    bool isOnAllDesktops() const override
    {
        return st->onAllDesktops;
    }
    bool isShaded() const override
    {
        return st->shaded;
    }
    QIcon icon() const override
    {
        return st->icon;
    }
    bool isMaximized() const override
    {
        return st->maximized;
    }
    bool isMaximizedHorizontally() const override
    {
        return st->maximized || st->maximizedH;
    }
    bool isMaximizedVertically() const override
    {
        return st->maximized || st->maximizedV;
    }
    bool isKeepAbove() const override
    {
        return st->keepAbove;
    }
    void setKeepAbove(bool above)
    {
        if (st->keepAbove == above) {
            return;
        }
        st->keepAbove = above;
        Q_EMIT window()->keepAboveChanged(above);
    }
    bool isKeepBelow() const override
    {
        return st->keepBelow;
    }
    bool isCloseable() const override
    {
        return st->closeable;
    }
    bool isMaximizeable() const override
    {
        return st->maximizeable;
    }
    bool isMinimizeable() const override
    {
        return st->minimizeable;
    }
    bool providesContextHelp() const override
    {
        return st->contextHelp;
    }
    bool isModal() const override
    {
        return st->modal;
    }
    bool isShadeable() const override
    {
        return st->shadeable;
    }
    bool isMoveable() const override
    {
        return st->moveable;
    }
    bool isResizeable() const override
    {
        return st->resizeable;
    }
    qreal width() const override
    {
        return st->width;
    }
    qreal height() const override
    {
        return st->shaded ? 0 : st->height;
    }
    QSizeF size() const override
    {
        return QSizeF(width(), height());
    }
    QPalette palette() const override
    {
        return KColorScheme::createApplicationPalette(st->scheme);
    }
    Qt::Edges adjacentScreenEdges() const override
    {
        return st->edges;
    }
    qreal scale() const override
    {
        return st->scale;
    }
    qreal nextScale() const override
    {
        return st->scale;
    }
    void setScale(qreal s)
    {
        if (qFuzzyCompare(st->scale, s)) {
            return;
        }
        st->scale = s;
        Q_EMIT window()->nextScaleChanged();
        Q_EMIT window()->scaleChanged();
    }
    void requestShowToolTip(const QString &text) override
    {
        st->toolTip = text;
    }
    void requestHideToolTip() override
    {
    }
    void requestClose() override
    {
        ++st->close;
    }
    void requestToggleMaximization(Qt::MouseButtons) override
    {
        ++st->toggleMaximize;
    }
    void requestMinimize() override
    {
        ++st->minimize;
    }
    void requestContextHelp() override
    {
    }
    void requestToggleOnAllDesktops() override
    {
    }
    void requestToggleShade() override
    {
    }
    void requestToggleKeepAbove() override
    {
    }
    void requestToggleKeepBelow() override
    {
    }
    void requestShowWindowMenu(const QRect &) override
    {
        ++st->menu;
    }
    QString windowClass() const override
    {
        return QStringLiteral("pfdeco-preview");
    }
    bool hasApplicationMenu() const override
    {
        return false;
    }
    bool isApplicationMenuActive() const override
    {
        return false;
    }
    void showApplicationMenu(int) override
    {
    }
    void requestShowApplicationMenu(const QRect &, int) override
    {
    }
    QString applicationMenuServiceName() const override
    {
        return QString();
    }
    QString applicationMenuObjectPath() const override
    {
        return QString();
    }
    void popup(const Positioner &, QMenu *) override
    {
    }
    bool isExcludedFromCapture() const override
    {
        return false;
    }
    void requestToggleExcludeFromCapture() override
    {
    }

    QColor color(ColorGroup group, ColorRole role) const override
    {
        // as KWin's DecorationPalette: the Header colour set
        const KColorScheme header(group == ColorGroup::Active ? QPalette::Active : QPalette::Inactive, KColorScheme::Header, st->scheme);
        switch (role) {
        case ColorRole::Frame:
        case ColorRole::TitleBar:
            return header.background().color();
        case ColorRole::Foreground:
            return header.foreground().color();
        }
        return QColor();
    }
};

QList<DecorationButtonType> s_left{DecorationButtonType::Menu};
QList<DecorationButtonType> s_right{DecorationButtonType::Minimize, DecorationButtonType::Maximize, DecorationButtonType::Close};
QFont s_font;

class MockSettings : public DecorationSettingsPrivateV2
{
public:
    explicit MockSettings(DecorationSettings *parent)
        : DecorationSettingsPrivateV2(parent)
    {
    }
    bool isOnAllDesktopsAvailable() const override
    {
        return true;
    }
    bool isAlphaChannelSupported() const override
    {
        return true;
    }
    bool isCloseOnDoubleClickOnMenu() const override
    {
        return false;
    }
    QList<DecorationButtonType> decorationButtonsLeft() const override
    {
        return s_left;
    }
    QList<DecorationButtonType> decorationButtonsRight() const override
    {
        return s_right;
    }
    BorderSize borderSize() const override
    {
        return BorderSize::None;
    }
    QFont font() const override
    {
        return s_font;
    }
    QFontMetricsF fontMetrics() const override
    {
        return QFontMetricsF(s_font);
    }
    bool isAlwaysShowExcludeFromCapture() const override
    {
        return false;
    }
};

class MockBridge : public DecorationBridge
{
public:
    WindowState *next = nullptr;
    MockWindow *last = nullptr;

    std::unique_ptr<DecoratedWindowPrivate> createClient(DecoratedWindow *client, Decoration *decoration) override
    {
        auto window = std::make_unique<MockWindow>(client, decoration, next);
        last = window.get();
        return window;
    }
    std::unique_ptr<DecorationSettingsPrivate> settings(DecorationSettings *parent) override
    {
        return std::make_unique<MockSettings>(parent);
    }
};

} // namespace

// KWin's TabletModeManager stand-in on /org/kde/KWin (service org.kde.KWin): a property the
// decoration reads with an asynchronous Properties.Get and a signal it follows.
class FakeTabletMode : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.KWin.TabletModeManager")
    Q_PROPERTY(bool tabletMode READ tabletMode NOTIFY tabletModeChanged)
public:
    bool mode = false;
    bool tabletMode() const
    {
        return mode;
    }
    void set(bool tablet)
    {
        mode = tablet;
        Q_EMIT tabletModeChanged(tablet);
    }
Q_SIGNALS:
    void tabletModeChanged(bool tabletMode);
};

// KWin::LogicalOutput stand-in: the window's screen (window.output.geometry, logical px).
class FakeOutput : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QRect geometry READ geometry NOTIFY geometryChanged)
public:
    QRect rect;
    QRect geometry() const
    {
        return rect;
    }
    void setGeometry(const QRect &r)
    {
        rect = r;
        Q_EMIT geometryChanged();
    }
Q_SIGNALS:
    void geometryChanged();
};

// kglobalaccel stand-in: counts invokeShortcut calls on /component/kwin.
class FakeAccel : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.kglobalaccel.Component")
public:
    int count = 0;
    QStringList names;
public Q_SLOTS:
    Q_SCRIPTABLE void invokeShortcut(const QString &name)
    {
        ++count;
        names << name;
    }
};

namespace
{

QIcon makeAppIcon()
{
    // A stand-in for the board's AppIcon "settings" tile (blue rounded square with a light disc).
    QIcon icon;
    for (int size : {16, 22, 26, 32, 35, 48, 64}) {
        QImage img(size, size, QImage::Format_ARGB32_Premultiplied);
        img.fill(Qt::transparent);
        QPainter p(&img);
        p.setRenderHint(QPainter::Antialiasing);
        QLinearGradient g(0, 0, 0, size);
        g.setColorAt(0, QColor(96, 110, 140));
        g.setColorAt(1, QColor(58, 66, 90));
        p.setPen(Qt::NoPen);
        p.setBrush(g);
        p.drawRoundedRect(QRectF(0, 0, size, size), size * 0.25, size * 0.25);
        p.setBrush(QColor(236, 239, 246));
        p.drawEllipse(QRectF(size * 0.3, size * 0.3, size * 0.4, size * 0.4));
        p.end();
        icon.addPixmap(QPixmap::fromImage(img));
    }
    return icon;
}

QPainterPath roundedPath(const QRectF &r, const BorderRadius &radius)
{
    QPainterPath p;
    const qreal tl = radius.topLeft(), tr = radius.topRight(), br = radius.bottomRight(), bl = radius.bottomLeft();
    p.moveTo(r.left() + tl, r.top());
    p.lineTo(r.right() - tr, r.top());
    if (tr > 0) {
        p.arcTo(QRectF(r.right() - 2 * tr, r.top(), 2 * tr, 2 * tr), 90, -90);
    }
    p.lineTo(r.right(), r.bottom() - br);
    if (br > 0) {
        p.arcTo(QRectF(r.right() - 2 * br, r.bottom() - 2 * br, 2 * br, 2 * br), 0, -90);
    }
    p.lineTo(r.left() + bl, r.bottom());
    if (bl > 0) {
        p.arcTo(QRectF(r.left(), r.bottom() - 2 * bl, 2 * bl, 2 * bl), 270, -90);
    }
    p.lineTo(r.left(), r.top() + tl);
    if (tl > 0) {
        p.arcTo(QRectF(r.left(), r.top(), 2 * tl, 2 * tl), 180, -90);
    }
    p.closeSubpath();
    return p;
}

// What KWin draws for one window: shadow tiles, client (clipped), decoration, outline.
void composite(QPainter &p, Decoration *deco, const QPointF &pos, const QColor &clientColor)
{
    const QRectF frame(pos, deco->size());
    // shadow nine-patch (the centre is not drawn, as in KWin)
    if (const auto shadow = deco->shadow()) {
        const QImage img = shadow->shadow();
        const QMarginsF pad = shadow->padding();
        const QRectF outer = frame.marginsAdded(pad);
        const QRectF tl = shadow->topLeftGeometry(), t = shadow->topGeometry(), tr = shadow->topRightGeometry();
        const QRectF r = shadow->rightGeometry(), br = shadow->bottomRightGeometry(), b = shadow->bottomGeometry();
        const QRectF bl = shadow->bottomLeftGeometry(), l = shadow->leftGeometry();
        p.drawImage(QRectF(outer.topLeft(), tl.size()), img, tl);
        p.drawImage(QRectF(QPointF(outer.right() - tr.width(), outer.top()), tr.size()), img, tr);
        p.drawImage(QRectF(QPointF(outer.right() - br.width(), outer.bottom() - br.height()), br.size()), img, br);
        p.drawImage(QRectF(QPointF(outer.left(), outer.bottom() - bl.height()), bl.size()), img, bl);
        p.drawImage(QRectF(outer.left() + tl.width(), outer.top(), outer.width() - tl.width() - tr.width(), t.height()), img, t);
        p.drawImage(QRectF(outer.left() + bl.width(), outer.bottom() - b.height(), outer.width() - bl.width() - br.width(), b.height()), img, b);
        p.drawImage(QRectF(outer.left(), outer.top() + tl.height(), l.width(), outer.height() - tl.height() - bl.height()), img, l);
        p.drawImage(QRectF(outer.right() - r.width(), outer.top() + tr.height(), r.width(), outer.height() - tr.height() - br.height()), img, r);
    }
    const qreal dpr = p.device()->devicePixelRatioF();
    // decoration image
    QImage decoImage((deco->size() * dpr).toSize(), QImage::Format_ARGB32_Premultiplied);
    decoImage.setDevicePixelRatio(dpr);
    decoImage.fill(Qt::transparent);
    {
        QPainter dp(&decoImage);
        deco->paint(&dp, QRectF(QPointF(0, 0), deco->size()));
    }
    p.save();
    p.setRenderHint(QPainter::Antialiasing);
    p.setClipPath(roundedPath(frame, deco->borderRadius()));
    p.fillRect(QRectF(frame.left(), frame.top() + deco->borderTop(), frame.width(), frame.height() - deco->borderTop()), clientColor);
    p.drawImage(frame.topLeft(), decoImage);
    p.restore();
    const BorderOutline outline = deco->borderOutline();
    if (!outline.isNull()) {
        const qreal t = outline.thickness();
        const BorderRadius ri = outline.radius();
        const BorderRadius ro(ri.topLeft() > 0 ? ri.topLeft() + t : 0,
                              ri.topRight() > 0 ? ri.topRight() + t : 0,
                              ri.bottomRight() > 0 ? ri.bottomRight() + t : 0,
                              ri.bottomLeft() > 0 ? ri.bottomLeft() + t : 0);
        QPainterPath ring = roundedPath(frame.adjusted(-t, -t, t, t), ro);
        ring.addPath(roundedPath(frame, ri));
        ring.setFillRule(Qt::OddEvenFill);
        p.save();
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(Qt::NoPen);
        p.setBrush(outline.color());
        p.drawPath(ring);
        p.restore();
    }
}

// snapOnHover / keepAboveBorder / activeWindowBorder: 1 / 0 writes true / false, -1 leaves the key out (the contract's default)
void writeConfig(const QString &style, int snapOnHover, bool snapScript, int keepAboveBorder = -1, int activeWindowBorder = -1)
{
    KConfig fusion(QStringLiteral("plasmafusionrc"), KConfig::NoGlobals);
    KConfigGroup deco(&fusion, QStringLiteral("Decoration"));
    deco.writeEntry("ButtonStyle", style);
    if (snapOnHover < 0) {
        deco.deleteEntry("SnapLayoutsOnHover");
    } else {
        deco.writeEntry("SnapLayoutsOnHover", snapOnHover == 1);
    }
    if (keepAboveBorder < 0) {
        deco.deleteEntry("KeepAboveBorder");
    } else {
        deco.writeEntry("KeepAboveBorder", keepAboveBorder == 1);
    }
    if (activeWindowBorder < 0) {
        deco.deleteEntry("ActiveWindowBorder");
    } else {
        deco.writeEntry("ActiveWindowBorder", activeWindowBorder == 1);
    }
    fusion.sync();
    KConfig kwin(QStringLiteral("kwinrc"), KConfig::NoGlobals);
    KConfigGroup plugins(&kwin, QStringLiteral("Plugins"));
    plugins.writeEntry("plasmafusion-snapEnabled", snapScript);
    kwin.sync();
}

// --- the shadow at 200 % -------------------------------------------------------------------

bool insideRoundedRect(qreal x, qreal y, const QRectF &r, qreal radius)
{
    if (!r.contains(x, y)) {
        return false;
    }
    const qreal cx = std::clamp(x, r.left() + radius, r.right() - radius);
    const qreal cy = std::clamp(y, r.top() + radius, r.bottom() - radius);
    return (x - cx) * (x - cx) + (y - cy) * (y - cy) <= radius * radius;
}

// Exact CSS box-shadow alpha at `scale` device px per image px: the rounded shape (antialiased),
// blurred with a true Gaussian of sigma * scale (separable, 4 sigma reach), times the opacity.
std::vector<float> exactShadow(int w, int h, const QRectF &shape, qreal radius, qreal sigma, qreal opacity)
{
    QImage mask(w, h, QImage::Format_Alpha8);
    mask.fill(0);
    {
        QPainter p(&mask);
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(Qt::NoPen);
        p.setBrush(Qt::black);
        QPainterPath path;
        path.addRoundedRect(shape, radius, radius);
        p.drawPath(path);
    }
    const int reach = int(std::ceil(4 * sigma));
    std::vector<float> kernel(2 * reach + 1);
    double sum = 0;
    for (int i = -reach; i <= reach; ++i) {
        kernel[i + reach] = float(std::exp(-0.5 * (i / sigma) * (i / sigma)));
        sum += kernel[i + reach];
    }
    for (auto &k : kernel) {
        k = float(k / sum);
    }
    std::vector<float> a(size_t(w) * h), b(size_t(w) * h, 0.f);
    for (int y = 0; y < h; ++y) {
        const uchar *line = mask.constScanLine(y);
        for (int x = 0; x < w; ++x) {
            a[size_t(y) * w + x] = line[x] / 255.f;
        }
    }
    for (int y = 0; y < h; ++y) {
        const float *src = a.data() + size_t(y) * w;
        float *dst = b.data() + size_t(y) * w;
        for (int x = 0; x < w; ++x) {
            float acc = 0;
            const int lo = std::max(0, x - reach), hi = std::min(w - 1, x + reach);
            for (int i = lo; i <= hi; ++i) {
                acc += src[i] * kernel[i - x + reach];
            }
            dst[x] = acc;
        }
    }
    std::vector<float> col(h);
    for (int x = 0; x < w; ++x) {
        for (int y = 0; y < h; ++y) {
            col[y] = b[size_t(y) * w + x];
        }
        for (int y = 0; y < h; ++y) {
            float acc = 0;
            const int lo = std::max(0, y - reach), hi = std::min(h - 1, y + reach);
            for (int i = lo; i <= hi; ++i) {
                acc += col[i] * kernel[i - y + reach];
            }
            a[size_t(y) * w + x] = float(acc * opacity);
        }
    }
    return a;
}

// KWin's GL_LINEAR sampling of a 1x image at `scale` device px per image px (texel centres).
float sampleLinear(const std::vector<float> &img, int w, int h, qreal dx, qreal dy, qreal scale)
{
    const qreal u = std::clamp((dx + 0.5) / scale - 0.5, 0.0, qreal(w - 1));
    const qreal v = std::clamp((dy + 0.5) / scale - 0.5, 0.0, qreal(h - 1));
    const int x0 = int(std::floor(u)), y0 = int(std::floor(v));
    const int x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
    const qreal fx = u - x0, fy = v - y0;
    auto at = [&](int x, int y) {
        return qreal(img[size_t(y) * w + x]);
    };
    return float((at(x0, y0) * (1 - fx) + at(x1, y0) * fx) * (1 - fy) + (at(x0, y1) * (1 - fx) + at(x1, y1) * fx) * fy);
}

struct ShadowCheck {
    qreal at1x = 1; // plugin image vs exact, at 1x
    qreal upscale = 1; // exact 1x sampled at 2x vs exact 2x: what the missing @2x image costs
    qreal total = 1; // plugin image sampled at 2x vs exact 2x: what a 200 % screen shows
};

std::vector<float>
exactDualShadow(int w, int h, const QRectF &grown, qreal radius, qreal sigma1, qreal dy1, qreal opacity1, qreal sigma2, qreal dy2, qreal opacity2)
{
    std::vector<float> res = exactShadow(w, h, grown.translated(0, dy1), radius, sigma1, opacity1);
    if (opacity2 > 0) {
        const std::vector<float> c = exactShadow(w, h, grown.translated(0, dy2), radius, sigma2, opacity2);
        for (size_t i = 0; i < res.size(); ++i) {
            res[i] = 1.0f - (1.0f - res[i]) * (1.0f - c[i]);
        }
    }
    return res;
}

ShadowCheck checkShadowAtScale(const QImage &plugin,
                               const QMarginsF &pad,
                               qreal k,
                               qreal opacityAmbient,
                               qreal blurAmbient,
                               qreal dyAmbient,
                               qreal opacityContact,
                               qreal blurContact,
                               qreal dyContact,
                               const QString &prefix,
                               bool saveSheet)
{
    // Geometry of the plugin's image (shadow.cpp): frame at (pad.left(), pad.top(), boxW, boxH),
    // shape = frame grown by the 1 px outline (outer radius 14), composited from ambient + contact.
    const int w = plugin.width(), h = plugin.height();
    const qreal ext = pad.left();
    const qreal boxW = w - pad.left() - pad.right();
    const qreal boxH = h - pad.top() - pad.bottom();
    const QRectF frame(pad.left(), pad.top(), boxW, boxH);
    const QRectF grown = frame.adjusted(-1, -1, 1, 1);
    const qreal radius = 14;
    const qreal sigma1 = blurAmbient / 2.0;
    const qreal sigma2 = blurContact / 2.0;
    std::vector<float> pluginAlpha(size_t(w) * h);
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            pluginAlpha[size_t(y) * w + x] = qAlpha(plugin.pixel(x, y)) / 255.f;
        }
    }
    ShadowCheck r;
    const std::vector<float> ref1 = exactDualShadow(w, h, grown, radius, sigma1, dyAmbient, opacityAmbient, sigma2, dyContact, opacityContact);
    r.at1x = 0;
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            if (!insideRoundedRect(x + 0.5, y + 0.5, grown, radius)) {
                r.at1x = std::max(r.at1x, qreal(std::abs(pluginAlpha[size_t(y) * w + x] - ref1[size_t(y) * w + x])));
            }
        }
    }
    const int W = int(std::lround(w * k)), H = int(std::lround(h * k));
    const QRectF grownK(grown.x() * k, grown.y() * k, grown.width() * k, grown.height() * k);
    const std::vector<float> refK =
        exactDualShadow(W, H, grownK, radius * k, sigma1 * k, dyAmbient * k, opacityAmbient, sigma2 * k, dyContact * k, opacityContact);
    r.upscale = 0;
    r.total = 0;
    // evidence: the bottom-left corner at 200 %, 2x zoom: KWin's sampling of the plugin image,
    // the exact 2x Gaussian, and their difference x 50
    const QRect crop(0, int((frame.bottom() - 60) * k), int((ext + 80) * k), int((h - frame.bottom() + 60) * k));
    QImage sheet;
    if (saveSheet) {
        sheet = QImage(crop.width() * 3, crop.height(), QImage::Format_RGB32);
        sheet.fill(Qt::white);
    }
    for (int Y = 0; Y < H; ++Y) {
        for (int X = 0; X < W; ++X) {
            const bool outside = !insideRoundedRect((X + 0.5) / k, (Y + 0.5) / k, grown, radius);
            const float exact = refK[size_t(Y) * W + X];
            const float kwin = sampleLinear(pluginAlpha, w, h, X, Y, k);
            if (outside) {
                r.upscale = std::max(r.upscale, qreal(std::abs(sampleLinear(ref1, w, h, X, Y, k) - exact)));
                r.total = std::max(r.total, qreal(std::abs(kwin - exact)));
            }
            if (saveSheet && crop.contains(X, Y)) {
                const int cx = X - crop.x(), cy = Y - crop.y();
                auto grey = [](float a) {
                    const int v = std::clamp(int(std::lround(255 * (1 - a))), 0, 255);
                    return qRgb(v, v, v);
                };
                sheet.setPixel(cx, cy, outside ? grey(kwin) : qRgb(40, 60, 120));
                sheet.setPixel(cx + crop.width(), cy, outside ? grey(exact) : qRgb(40, 60, 120));
                sheet.setPixel(cx + 2 * crop.width(), cy, outside ? grey(std::min(1.f, 50 * std::abs(kwin - exact))) : qRgb(40, 60, 120));
            }
        }
    }
    if (saveSheet) {
        sheet.scaled(sheet.size() * 2, Qt::IgnoreAspectRatio, Qt::FastTransformation).save(prefix + QStringLiteral("-shadow-200pct-corner-2x.png"));
    }
    return r;
}

struct Harness {
    KPluginFactory *factory = nullptr;
    MockBridge bridge;
    std::shared_ptr<DecorationSettings> settings;
    KSharedConfig::Ptr scheme;
    KSharedConfig::Ptr otherScheme; // for the palette-change check
    QString outDir;
    QString name;
    QImage backdrop;
    QRectF frame;
    QColor clientColor;
    int failures = 0;

    struct Instance {
        std::unique_ptr<QObject> owner;
        Decoration *deco = nullptr;
        MockWindow *window = nullptr;
        std::unique_ptr<WindowState> state;
    };

    // shadowOnly: a KDecoration 6.8 shadow-only decoration (only with PFDECO_HAVE_STYLES)
    Instance create(std::unique_ptr<WindowState> state, bool tool = false, const QRectF &tile = QRectF(), QObject *output = nullptr, bool shadowOnly = false)
    {
        Instance in;
        in.state = std::move(state);
        in.state->scheme = scheme;
        if (in.state->icon.isNull()) {
            in.state->icon = makeAppIcon();
        }
        in.owner = std::make_unique<QObject>();
        in.owner->setProperty("utility", tool);
        in.owner->setProperty("toolbar", false);
        in.owner->setProperty("normalWindow", !tool);
        in.owner->setProperty("specialWindow", false);
        if (tile.isValid()) {
            // KWin's window.tile (a KWin::Tile with relativeGeometry), for tiles with padding
            auto *t = new QObject(in.owner.get());
            t->setProperty("relativeGeometry", tile);
            in.owner->setProperty("tile", QVariant::fromValue<QObject *>(t));
        }
        if (output) {
            // KWin's window.output (a KWin::LogicalOutput with a geometry property)
            in.owner->setProperty("output", QVariant::fromValue<QObject *>(output));
        }
        bridge.next = in.state.get();
        QVariantMap args{{QStringLiteral("bridge"), QVariant::fromValue(static_cast<DecorationBridge *>(&bridge))}};
#ifdef PFDECO_HAVE_STYLES
        if (shadowOnly) {
            // What KWin's DecorationBridge::createDecoration() adds for a window with the "Only
            // shadow" window rule.
            args.insert(QStringLiteral("style"), QVariant::fromValue(Style::Shadow));
        }
#else
        Q_UNUSED(shadowOnly)
#endif
        in.deco = factory->create<Decoration>(in.owner.get(), QVariantList{args});
        if (!in.deco) {
            out() << "FAIL cannot create the decoration\n";
            ++failures;
            return in;
        }
        in.window = bridge.last;
        in.deco->setSettings(settings);
        in.deco->create();
        QObject::connect(in.deco, &Decoration::nextStateChanged, in.deco, [deco = in.deco](auto state) {
            deco->apply(state->clone());
        });
        in.deco->init();
        in.deco->apply(in.deco->nextState()->clone());
        return in;
    }

    void destroy(Instance &in)
    {
        // the decoration is a child of the owner
        in.owner.reset();
        in.deco = nullptr;
        in.window = nullptr;
    }

    void hover(Decoration *deco, const QPointF &pos)
    {
        QHoverEvent enter(QEvent::HoverEnter, pos, pos, QPointF(-1, -1));
        QCoreApplication::sendEvent(deco, &enter);
        QHoverEvent move(QEvent::HoverMove, pos, pos, pos);
        QCoreApplication::sendEvent(deco, &move);
    }
    void leave(Decoration *deco)
    {
        QHoverEvent e(QEvent::HoverLeave, QPointF(-1, -1), QPointF(-1, -1), QPointF(-1, -1));
        QCoreApplication::sendEvent(deco, &e);
    }
    void press(Decoration *deco, const QPointF &pos, Qt::MouseButton button = Qt::LeftButton)
    {
        QMouseEvent e(QEvent::MouseButtonPress, pos, pos, button, button, Qt::NoModifier);
        QCoreApplication::sendEvent(deco, &e);
    }
    void release(Decoration *deco, const QPointF &pos, Qt::MouseButton button = Qt::LeftButton)
    {
        QMouseEvent e(QEvent::MouseButtonRelease, pos, pos, button, Qt::NoButton, Qt::NoModifier);
        QCoreApplication::sendEvent(deco, &e);
    }

    QPointF buttonCenter(Decoration *deco, DecorationButtonType type)
    {
        const auto buttons = deco->findChildren<DecorationButton *>();
        for (auto *b : buttons) {
            if (b->type() == type && b->isVisible()) {
                return b->geometry().center();
            }
        }
        return QPointF(-100, -100);
    }

    void render(Decoration *deco, const QString &scene, qreal scale, const QRectF &where)
    {
        const QSize logical = backdrop.isNull() ? QSize(1440, 900) : backdrop.size();
        QImage canvas((QSizeF(logical) * scale).toSize(), QImage::Format_ARGB32_Premultiplied);
        canvas.setDevicePixelRatio(scale);
        QPainter p(&canvas);
        p.setRenderHint(QPainter::SmoothPixmapTransform);
        if (!backdrop.isNull()) {
            p.drawImage(QRectF(QPointF(0, 0), QSizeF(logical)), backdrop);
        } else {
            p.fillRect(QRectF(QPointF(0, 0), QSizeF(logical)), QColor(16, 20, 42));
        }
        composite(p, deco, where.topLeft(), clientColor);
        p.end();
        const QString file = QStringLiteral("%1/%2-%3-s%4.png").arg(outDir, name, scene, scaleLabel(scale));
        canvas.save(file);
    }

    static QString scaleLabel(qreal scale)
    {
        if (qFuzzyCompare(scale, 1.0)) {
            return QStringLiteral("1");
        }
        if (std::abs(scale - 4.0 / 3.0) < 0.001) {
            return QStringLiteral("4-3");
        }
        return QString::number(scale).replace(QLatin1Char('.'), QLatin1Char('_'));
    }

    // The visible buttons: hit areas (geometry) by type.
    QList<DecorationButton *> visibleButtons(Decoration *deco)
    {
        QList<DecorationButton *> list;
        for (auto *b : deco->findChildren<DecorationButton *>()) {
            if (b->isVisible() && b->type() != DecorationButtonType::Spacer) {
                list << b;
            }
        }
        return list;
    }
    QRectF hitOf(Decoration *deco, DecorationButtonType type)
    {
        for (auto *b : visibleButtons(deco)) {
            if (b->type() == type) {
                return b->geometry();
            }
        }
        return QRectF();
    }
    qreal smallestHit(Decoration *deco, bool height)
    {
        qreal smallest = 1e9;
        for (auto *b : visibleButtons(deco)) {
            smallest = std::min(smallest, height ? b->geometry().height() : b->geometry().width());
        }
        return smallest;
    }
    QImage paintTitle(Decoration *deco, qreal scale = 1)
    {
        const QSizeF size(deco->size().width(), deco->borderTop());
        QImage img((size * scale).toSize(), QImage::Format_ARGB32_Premultiplied);
        img.setDevicePixelRatio(scale);
        img.fill(Qt::transparent);
        QPainter p(&img);
        deco->paint(&p, QRectF(QPointF(0, 0), size));
        return img;
    }

    // Whether paint() leaves the decoration untouched: its top 400 px (at least the 60 px a title
    // bar would take) and at most 1600 px of its width, as paintCapped() does for random sizes.
    bool paintsNothing(Decoration *deco, qreal scale = 1)
    {
        const QSizeF size(std::clamp(deco->size().width(), 1.0, 1600.0), std::clamp(deco->size().height(), 60.0, 400.0));
        QImage img((size * scale).toSize(), QImage::Format_ARGB32_Premultiplied);
        img.setDevicePixelRatio(scale);
        img.fill(Qt::transparent);
        {
            QPainter p(&img);
            deco->paint(&p, QRectF(QPointF(0, 0), size));
        }
        for (int y = 0; y < img.height(); ++y) {
            const auto *line = reinterpret_cast<const QRgb *>(img.constScanLine(y));
            for (int x = 0; x < img.width(); ++x) {
                if (qAlpha(line[x]) != 0) {
                    return false;
                }
            }
        }
        return true;
    }

    void check(bool ok, const QString &what)
    {
        out() << (ok ? "PASS " : "FAIL ") << name << ": " << what << "\n";
        out().flush();
        if (!ok) {
            ++failures;
        }
    }
};

// --- random scenes (--fuzz) ------------------------------------------------------------------

// One of `valid`, or (one time in three) an odd value: empty, blank, unknown, out of range, not a
// number, right-to-left text, very long.
QString randomValue(QRandomGenerator &rng, const QStringList &valid)
{
    static const QStringList odd{QString(),
                                 QStringLiteral(" "),
                                 QStringLiteral("Unknown"),
                                 QStringLiteral("-1"),
                                 QStringLiteral("2147483648"),
                                 QStringLiteral("nan"),
                                 QStringLiteral("1e308"),
                                 QStringLiteral("[Decoration]"),
                                 QStringLiteral("\u202e\u0645\u062b\u0627\u0644\u202c"),
                                 QString(400, QLatin1Char('x'))};
    if (rng.bounded(3) == 0) {
        return odd.at(rng.bounded(int(odd.size())));
    }
    return valid.at(rng.bounded(int(valid.size())));
}

// The keys the decoration reads (fusionconfig.cpp), each with a random value or left out.
void writeRandomConfig(QRandomGenerator &rng)
{
    const QStringList booleans{QStringLiteral("true"), QStringLiteral("false"), QStringLiteral("1"), QStringLiteral("0")};
    auto entry = [&rng](KConfigGroup &group, const char *key, const QStringList &valid) {
        if (rng.bounded(5) == 0) {
            group.deleteEntry(key);
        } else {
            group.writeEntry(key, randomValue(rng, valid));
        }
    };
    KConfig fusion(QStringLiteral("plasmafusionrc"), KConfig::NoGlobals);
    KConfigGroup deco(&fusion, QStringLiteral("Decoration"));
    entry(deco, "ButtonStyle", {QStringLiteral("RightGlyphs"), QStringLiteral("LeftCircles"), QStringLiteral("ShowOnHover"), QStringLiteral(" leftcircles ")});
    entry(deco, "SnapLayoutsOnHover", booleans);
    entry(deco, "KeepAboveBorder", booleans);
    entry(deco, "ActiveWindowBorder", booleans);
    fusion.sync();
    KConfig kwin(QStringLiteral("kwinrc"), KConfig::NoGlobals);
    KConfigGroup plugins(&kwin, QStringLiteral("Plugins"));
    entry(plugins, "plasmafusion-snapEnabled", booleans);
    kwin.sync();
    KConfig globals(QStringLiteral("kdeglobals"), KConfig::NoGlobals);
    KConfigGroup kde(&globals, QStringLiteral("KDE"));
    entry(kde, "AnimationDurationFactor", {QStringLiteral("0"), QStringLiteral("0.5"), QStringLiteral("1"), QStringLiteral("20")});
    globals.sync();
}

QList<DecorationButtonType> randomButtons(QRandomGenerator &rng)
{
    static const QList<DecorationButtonType> types{DecorationButtonType::Menu,
                                                   DecorationButtonType::ApplicationMenu,
                                                   DecorationButtonType::OnAllDesktops,
                                                   DecorationButtonType::Minimize,
                                                   DecorationButtonType::Maximize,
                                                   DecorationButtonType::Close,
                                                   DecorationButtonType::ContextHelp,
                                                   DecorationButtonType::Shade,
                                                   DecorationButtonType::KeepBelow,
                                                   DecorationButtonType::KeepAbove,
                                                   DecorationButtonType::Custom,
                                                   DecorationButtonType::Spacer,
                                                   DecorationButtonType::ExcludeFromCapture};
    QList<DecorationButtonType> list;
    const int count = rng.bounded(8);
    for (int i = 0; i < count; ++i) {
        list << types.at(rng.bounded(int(types.size())));
    }
    return list;
}

qreal randomLength(QRandomGenerator &rng)
{
    static const QList<qreal> lengths{0, 1, 7, 40, 99.5, 320, 650, 1366, 2560, 7680};
    return rng.bounded(3) == 0 ? lengths.at(rng.bounded(int(lengths.size()))) : rng.bounded(3000.0);
}

qreal randomScale(QRandomGenerator &rng)
{
    static const QList<qreal> scales{0.5, 1, 1.25, 4.0 / 3.0, 1.5, 1.75, 2, 3};
    return scales.at(rng.bounded(int(scales.size())));
}

QString randomCaption(QRandomGenerator &rng)
{
    static const QStringList captions{QString(),
                                      QStringLiteral("Appearance"),
                                      QStringLiteral("A very long document title that does not fit into the title bar of this window at all — Kate"),
                                      QStringLiteral("\u0645\u0633\u062a\u0646\u062f \u062c\u062f\u064a\u062f \u2014 Kate"),
                                      QStringLiteral("tab\there, new\nline, zero\u200bwidth, e\u0301"),
                                      QStringLiteral("\U0001F600 \U0001F680"),
                                      QString(3000, QLatin1Char('W'))};
    return captions.at(rng.bounded(int(captions.size())));
}

QRect randomScreen(QRandomGenerator &rng)
{
    static const QList<QSize> sizes{QSize(1440, 900), QSize(1280, 799), QSize(1280, 800), QSize(1366, 768), QSize(768, 1366), QSize(3840, 2160), QSize(0, 0)};
    if (rng.bounded(8) == 0) {
        return QRect();
    }
    return QRect(QPoint(0, 0), sizes.at(rng.bounded(int(sizes.size()))));
}

// The decoration painted into an image of at most 1600 x 400 logical px (enough for the title bar
// and two corners of any window).
void paintCapped(Decoration *deco, qreal scale)
{
    const QSizeF logical(std::clamp(deco->size().width(), 1.0, 1600.0), std::clamp(deco->size().height(), 1.0, 400.0));
    QImage img((logical * scale).toSize().expandedTo(QSize(1, 1)), QImage::Format_ARGB32_Premultiplied);
    img.setDevicePixelRatio(scale);
    img.fill(Qt::transparent);
    QPainter p(&img);
    deco->paint(&p, QRectF(QPointF(0, 0), deco->size()));
}

// One random change or input event for a live decoration.
void randomStep(Harness &h, Harness::Instance &in, QRandomGenerator &rng, FakeTabletMode *tablet, FakeOutput *screen)
{
    Decoration *d = in.deco;
    WindowState &st = *in.state;
    DecoratedWindow *dw = in.window->w();
    auto flip = [&rng] {
        return rng.bounded(2) == 1;
    };
    // Anywhere over the title bar and a little around it, or the centre of a visible button. (One
    // draw per statement: the order of function arguments is unspecified, and a seed has to give
    // the same scenes with every compiler.)
    auto point = [&] {
        const auto buttons = h.visibleButtons(d);
        if (!buttons.isEmpty() && flip()) {
            return buttons.at(rng.bounded(int(buttons.size())))->geometry().center();
        }
        const qreal x = rng.bounded(d->size().width() + 80) - 40;
        const qreal y = rng.bounded(d->borderTop() + 80) - 40;
        return QPointF(x, y);
    };
    auto mouseButton = [&rng] {
        static const QList<Qt::MouseButton> buttons{Qt::LeftButton, Qt::LeftButton, Qt::RightButton, Qt::MiddleButton};
        return buttons.at(rng.bounded(int(buttons.size())));
    };
    switch (rng.bounded(26)) {
    case 0:
    case 1:
        h.hover(d, point());
        break;
    case 2:
        h.leave(d);
        break;
    case 3:
    case 4: {
        const QPointF p = point();
        h.press(d, p, mouseButton());
        break;
    }
    case 5:
    case 6: {
        const QPointF p = point();
        h.release(d, p, mouseButton());
        break;
    }
    case 7: {
        const QPointF p = point();
        QMouseEvent e(QEvent::MouseButtonDblClick, p, p, Qt::LeftButton, Qt::LeftButton, Qt::NoModifier);
        QCoreApplication::sendEvent(d, &e);
        break;
    }
    case 8: {
        const QPointF p = point();
        QWheelEvent e(p, p, QPoint(), QPoint(0, flip() ? 120 : -120), Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        QCoreApplication::sendEvent(d, &e);
        break;
    }
    case 9:
        st.active = !st.active;
        Q_EMIT dw->activeChanged(st.active);
        break;
    case 10:
        st.maximized = !st.maximized;
        Q_EMIT dw->maximizedChanged(st.maximized);
        break;
    case 11:
        st.maximizedH = flip();
        st.maximizedV = flip();
        Q_EMIT dw->maximizedHorizontallyChanged(st.maximizedH);
        Q_EMIT dw->maximizedVerticallyChanged(st.maximizedV);
        break;
    case 12:
        st.shaded = !st.shaded;
        Q_EMIT dw->shadedChanged(st.shaded);
        break;
    case 13:
        st.width = randomLength(rng);
        st.height = randomLength(rng);
        Q_EMIT dw->widthChanged(st.width);
        Q_EMIT dw->heightChanged(st.height);
        Q_EMIT dw->sizeChanged(QSizeF(st.width, st.height));
        break;
    case 14:
        st.caption = randomCaption(rng);
        Q_EMIT dw->captionChanged(st.caption);
        break;
    case 15:
        st.edges = Qt::Edges::fromInt(rng.bounded(16));
        Q_EMIT dw->adjacentScreenEdgesChanged(st.edges);
        break;
    case 16:
        if (h.otherScheme) {
            st.scheme = st.scheme == h.scheme ? h.otherScheme : h.scheme;
        }
        Q_EMIT dw->paletteChanged(in.window->palette());
        break;
    case 17:
        st.scale = randomScale(rng);
        Q_EMIT dw->nextScaleChanged();
        Q_EMIT dw->scaleChanged();
        break;
    case 18:
        writeRandomConfig(rng);
        wait(1); // the configuration is read again in the next event-loop pass
        Q_EMIT h.settings->reconfigured();
        break;
    case 19:
        s_left = randomButtons(rng);
        s_right = randomButtons(rng);
        QGuiApplication::setLayoutDirection(rng.bounded(4) == 0 ? Qt::RightToLeft : Qt::LeftToRight);
        Q_EMIT h.settings->decorationButtonsLeftChanged(s_left);
        Q_EMIT h.settings->decorationButtonsRightChanged(s_right);
        break;
    case 20:
        s_font.setPixelSize(1 + rng.bounded(64));
        Q_EMIT h.settings->fontChanged(s_font);
        break;
    case 21:
        if (tablet) {
            tablet->set(flip());
        }
        break;
    case 22:
        if (screen) {
            screen->setGeometry(randomScreen(rng));
        }
        break;
    case 23:
        switch (rng.bounded(8)) {
        case 0:
            st.closeable = !st.closeable;
            Q_EMIT dw->closeableChanged(st.closeable);
            break;
        case 1:
            st.maximizeable = !st.maximizeable;
            Q_EMIT dw->maximizeableChanged(st.maximizeable);
            break;
        case 2:
            st.minimizeable = !st.minimizeable;
            Q_EMIT dw->minimizeableChanged(st.minimizeable);
            break;
        case 3:
            st.keepAbove = !st.keepAbove;
            Q_EMIT dw->keepAboveChanged(st.keepAbove);
            break;
        case 4:
            st.keepBelow = !st.keepBelow;
            Q_EMIT dw->keepBelowChanged(st.keepBelow);
            break;
        case 5:
            st.onAllDesktops = !st.onAllDesktops;
            Q_EMIT dw->onAllDesktopsChanged(st.onAllDesktops);
            break;
        case 6:
            st.contextHelp = !st.contextHelp;
            Q_EMIT dw->providesContextHelpChanged(st.contextHelp);
            break;
        default:
            st.shadeable = !st.shadeable;
            Q_EMIT dw->shadeableChanged(st.shadeable);
            break;
        }
        break;
    case 24:
        st.icon = flip() ? QIcon() : makeAppIcon();
        Q_EMIT dw->iconChanged(st.icon);
        break;
    default:
        // Mostly short, sometimes long enough for the snap-layouts timer (600 ms) and the animations.
        wait(rng.bounded(50) == 0 ? 650 : rng.bounded(30));
        break;
    }
}

// --fuzz: `scenes` random scenes from a generator seeded with `seed` (the same seed repeats the
// same scenes). Each one writes a random configuration, picks the button lists, title font, layout
// direction, tablet mode, window state, tile and screen, creates the decoration, runs up to 24
// random changes and input events on it, paints it and destroys it. Meant for the sanitizer build
// (tools/sanitizers/run.sh), where a memory error or undefined behaviour stops the process; the
// checks here are only that the borders stay finite and not negative.
void runFuzz(Harness &h, FakeTabletMode *tablet, int scenes, quint32 seed)
{
    QRandomGenerator rng(seed);
    const QFont font = s_font;
    const auto left = s_left;
    const auto right = s_right;
    FakeOutput screen;
    int checked = 0;
    int shadowScenes = 0;
    for (int i = 0; i < scenes; ++i) {
        writeRandomConfig(rng);
        s_left = randomButtons(rng);
        s_right = randomButtons(rng);
        s_font = font;
        s_font.setPixelSize(1 + rng.bounded(40));
        QGuiApplication::setLayoutDirection(rng.bounded(6) == 0 ? Qt::RightToLeft : Qt::LeftToRight);
        if (tablet && rng.bounded(4) == 0) {
            tablet->set(rng.bounded(2) == 1);
        }
        wait(1); // the configuration is read again in the next event-loop pass

        auto state = std::make_unique<WindowState>();
        state->active = rng.bounded(4) != 0;
        state->caption = randomCaption(rng);
        state->maximized = rng.bounded(4) == 0;
        state->maximizedH = rng.bounded(8) == 0;
        state->maximizedV = rng.bounded(8) == 0;
        state->width = randomLength(rng);
        state->height = randomLength(rng);
        state->edges = Qt::Edges::fromInt(rng.bounded(4) == 0 ? rng.bounded(16) : 0);
        state->scale = randomScale(rng);
        state->shaded = rng.bounded(10) == 0;
        state->keepAbove = rng.bounded(6) == 0;
        state->onAllDesktops = rng.bounded(6) == 0;
        state->maximizeable = rng.bounded(6) != 0;
        state->closeable = rng.bounded(8) != 0;
        state->minimizeable = rng.bounded(6) != 0;
        state->contextHelp = rng.bounded(6) == 0;
        state->shadeable = rng.bounded(6) == 0;
        state->modal = rng.bounded(8) == 0;
        // create() gives every window the app icon; some lose it again once created.
        const bool noIcon = rng.bounded(6) == 0;
        const bool tool = rng.bounded(5) == 0;
        QRectF tile;
        if (rng.bounded(4) == 0) {
            const qreal x = rng.bounded(1.5) - 0.25;
            const qreal y = rng.bounded(1.5) - 0.25;
            const qreal w = rng.bounded(1.25);
            tile = QRectF(x, y, w, rng.bounded(1.25));
        }
        const bool onScreen = rng.bounded(2) == 1;
        screen.rect = randomScreen(rng);
        const int steps = rng.bounded(25);
#ifdef PFDECO_HAVE_STYLES
        // Every fourth scene is shadow-only. Not drawn from the generator, so a seed gives the same
        // scenes with and without styles.
        const bool shadowOnly = i % 4 == 3;
#else
        const bool shadowOnly = false;
#endif
        out() << "fuzz scene " << i << ": " << state->width << " x " << state->height << " at " << state->scale << ", " << s_left.size() << " + "
              << s_right.size() << " buttons, tool " << tool << ", tile " << tile.isValid() << ", screen " << (onScreen ? screen.rect.height() : -1) << ", "
              << steps << " steps" << (shadowOnly ? ", shadow only" : "") << "\n";
        out().flush();

        auto in = h.create(std::move(state), tool, tile, onScreen ? &screen : nullptr, shadowOnly);
        if (!in.deco) {
            continue; // create() counted the failure
        }
        if (noIcon) {
            in.state->icon = QIcon();
            Q_EMIT in.window->w()->iconChanged(QIcon());
        }
        for (int s = 0; s < steps; ++s) {
            randomStep(h, in, rng, tablet, onScreen ? &screen : nullptr);
        }
        wait(rng.bounded(20));
        paintCapped(in.deco, in.state->scale);
        const qreal borders[] = {in.deco->borderLeft(), in.deco->borderTop(), in.deco->borderRight(), in.deco->borderBottom()};
        for (const qreal b : borders) {
            if (!std::isfinite(b) || b < 0) {
                h.check(false,
                        QStringLiteral("scene %1: border %2 (left, top, right, bottom: %3 %4 %5 %6)")
                            .arg(i)
                            .arg(b)
                            .arg(borders[0])
                            .arg(borders[1])
                            .arg(borders[2])
                            .arg(borders[3]));
                break;
            }
        }
        if (const auto shadow = in.deco->shadow()) {
            const QMarginsF pad = shadow->padding();
            if (!std::isfinite(pad.left() + pad.top() + pad.right() + pad.bottom()) || shadow->shadow().isNull()) {
                h.check(false, QStringLiteral("scene %1: shadow image or padding invalid").arg(i));
            }
        }
        const BorderOutline outline = in.deco->borderOutline();
        if (!outline.isNull() && (!std::isfinite(outline.thickness()) || outline.thickness() <= 0)) {
            h.check(false, QStringLiteral("scene %1: outline thickness %2 invalid").arg(i).arg(outline.thickness()));
        }
        if (shadowOnly) {
            // Whatever happened to it, a shadow-only decoration keeps no borders, no title bar and
            // no buttons, and paints nothing.
            const bool empty = borders[0] == 0 && borders[1] == 0 && borders[2] == 0 && borders[3] == 0 && in.deco->titleBar().height() == 0;
            if (!empty || !h.visibleButtons(in.deco).isEmpty() || !h.paintsNothing(in.deco)) {
                h.check(false,
                        QStringLiteral("scene %1: shadow only, but top border %2, title bar %3, %4 buttons or painted")
                            .arg(i)
                            .arg(borders[1])
                            .arg(in.deco->titleBar().height())
                            .arg(h.visibleButtons(in.deco).size()));
            }
            ++shadowScenes;
        }
        h.destroy(in);
        ++checked;
    }
    s_font = font;
    s_left = left;
    s_right = right;
    QGuiApplication::setLayoutDirection(Qt::LeftToRight);
    h.check(h.failures == 0,
            QStringLiteral("%1 random scenes (seed %2), %3 decorations created, painted and destroyed (%4 shadow-only)")
                .arg(scenes)
                .arg(seed)
                .arg(checked)
                .arg(shadowScenes));
}

} // namespace

int main(int argc, char **argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    QCommandLineParser parser;
    parser.addHelpOption();
    parser.addOption({QStringLiteral("out"), QStringLiteral("output directory"), QStringLiteral("dir")});
    parser.addOption({QStringLiteral("scheme"), QStringLiteral("colour scheme file"), QStringLiteral("file")});
    parser.addOption({QStringLiteral("other-scheme"), QStringLiteral("second colour scheme (palette-change check)"), QStringLiteral("file")});
    parser.addOption({QStringLiteral("name"), QStringLiteral("file name prefix"), QStringLiteral("name"), QStringLiteral("dark")});
    parser.addOption({QStringLiteral("fonts"), QStringLiteral("directory with .ttf files to load"), QStringLiteral("dir")});
    parser.addOption({QStringLiteral("backdrop"), QStringLiteral("1440x900 background image"), QStringLiteral("png")});
    parser.addOption({QStringLiteral("frame"), QStringLiteral("window frame X,Y,W,H"), QStringLiteral("rect"), QStringLiteral("549,263,650,504")});
    parser.addOption({QStringLiteral("client"), QStringLiteral("client colour"), QStringLiteral("color"), QStringLiteral("#1b2031")});
    parser.addOption({QStringLiteral("scales"), QStringLiteral("comma separated"), QStringLiteral("list"), QStringLiteral("1,1.3333333")});
    parser.addOption({QStringLiteral("decoration-plugin"), QStringLiteral("plugin file"), QStringLiteral("file"), QStringLiteral(PFDECO_PLUGIN)});
    parser.addOption({QStringLiteral("font"),
                      QStringLiteral("title font (QFont string)"),
                      QStringLiteral("font"),
                      QStringLiteral("Manrope,10.5,-1,5,600,0,0,0,0,0,0,0,0,0,0,1,,0,0")});
    parser.addOption({QStringLiteral("fuzz"), QStringLiteral("run random scenes instead of the checks (--scenes, --seed)")});
    parser.addOption({QStringLiteral("scenes"), QStringLiteral("number of random scenes (default: PF_FUZZ_COUNT, else 200)"), QStringLiteral("n")});
    parser.addOption({QStringLiteral("seed"), QStringLiteral("seed of the random scenes (default: PF_FUZZ_SEED, else 1)"), QStringLiteral("n")});
    parser.process(app);

    if (parser.isSet(QStringLiteral("fonts"))) {
        QDir dir(parser.value(QStringLiteral("fonts")));
        for (const QString &f : dir.entryList({QStringLiteral("*.ttf")}, QDir::Files)) {
            QFontDatabase::addApplicationFont(dir.filePath(f));
        }
    }
    s_font.fromString(parser.value(QStringLiteral("font")));
    if (s_font.pointSizeF() > 0) {
        // KWin on Wayland: 96 dpi logical, so 10.5 pt = 14 px (the offscreen platform uses another dpi)
        s_font.setPixelSize(int(std::lround(s_font.pointSizeF() * 96.0 / 72.0)));
    }
    out() << "title font: " << s_font.toString() << " resolved family " << QFontInfo(s_font).family() << " style " << QFontInfo(s_font).styleName() << " px "
          << QFontInfo(s_font).pixelSize() << "\n";

    const QString pluginPath = QFileInfo(parser.value(QStringLiteral("decoration-plugin"))).absoluteFilePath();
    QPluginLoader loader(pluginPath);
    auto *factory = qobject_cast<KPluginFactory *>(loader.instance());
    if (!factory) {
        out() << "FAIL cannot load plugin " << pluginPath << ": " << loader.errorString() << "\n";
        return 2;
    }
    // KWin takes the plugin id from the file name (the embedded metadata has no explicit Id).
    const KPluginMetaData meta(loader);
    out() << "plugin id: " << meta.pluginId() << " (" << meta.name() << ")\n";

    Harness h;
    h.factory = factory;
    h.settings = std::make_shared<DecorationSettings>(&h.bridge);
    h.scheme = KSharedConfig::openConfig(parser.value(QStringLiteral("scheme")), KConfig::SimpleConfig);
    if (parser.isSet(QStringLiteral("other-scheme"))) {
        h.otherScheme = KSharedConfig::openConfig(parser.value(QStringLiteral("other-scheme")), KConfig::SimpleConfig);
    }
    h.outDir = parser.value(QStringLiteral("out"));
    h.name = parser.value(QStringLiteral("name"));
    QDir().mkpath(h.outDir);
    if (parser.isSet(QStringLiteral("backdrop"))) {
        h.backdrop = QImage(parser.value(QStringLiteral("backdrop"))).convertToFormat(QImage::Format_ARGB32_Premultiplied);
    }
    const QStringList fr = parser.value(QStringLiteral("frame")).split(QLatin1Char(','));
    h.frame = QRectF(fr.value(0).toDouble(), fr.value(1).toDouble(), fr.value(2).toDouble(), fr.value(3).toDouble());
    h.clientColor = QColor(parser.value(QStringLiteral("client")));

    // KWin creates shadow-only decorations only for a plugin whose metadata lists "shadow" in
    // "styles" (KDecoration 6.8); a build against an older KDecoration lists no styles at all.
    {
        const QJsonObject deco = meta.rawData().value(QStringLiteral("org.kde.kdecoration3")).toObject();
#ifdef PFDECO_HAVE_STYLES
        const QStringList styles = deco.value(QStringLiteral("styles")).toVariant().toStringList();
        h.check(styles == QStringList{QStringLiteral("titled"), QStringLiteral("shadow")},
                QStringLiteral("metadata styles: [%1] (titled, shadow)").arg(styles.join(QStringLiteral(", "))));
#else
        h.check(!deco.contains(QStringLiteral("styles")), QStringLiteral("metadata: no styles before KDecoration 6.8"));
#endif
    }

    FakeAccel accel;
    bool dbus = false;
    {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected() && bus.registerService(QStringLiteral("org.kde.kglobalaccel"))
            && bus.registerObject(QStringLiteral("/component/kwin"), &accel, QDBusConnection::ExportScriptableSlots)) {
            dbus = true;
        }
    }
    out() << "fake kglobalaccel on the session bus: " << (dbus ? "yes" : "no (snap checks skipped)") << "\n";
    FakeTabletMode fakeTablet;
    bool tabletDbus = false;
    {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected() && bus.registerService(QStringLiteral("org.kde.KWin"))
            && bus.registerObject(QStringLiteral("/org/kde/KWin"),
                                  &fakeTablet,
                                  QDBusConnection::ExportAllProperties | QDBusConnection::ExportAllSignals | QDBusConnection::ExportAllSlots)) {
            tabletDbus = true;
        }
    }
    out() << "fake KWin TabletModeManager on the session bus: " << (tabletDbus ? "yes" : "no (tablet checks skipped)") << "\n";

    if (parser.isSet(QStringLiteral("fuzz"))) {
        // An option, else the environment variable, else the default.
        auto number = [&parser](const QString &option, const char *variable, uint fallback) {
            const QString text = parser.isSet(option) ? parser.value(option) : qEnvironmentVariable(variable);
            bool ok = false;
            const uint value = text.toUInt(&ok);
            return ok ? value : fallback;
        };
        const int scenes = int(std::min(number(QStringLiteral("scenes"), "PF_FUZZ_COUNT", 200), 100000u));
        const quint32 seed = number(QStringLiteral("seed"), "PF_FUZZ_SEED", 1);
        out() << "random scenes: " << scenes << ", seed " << seed << " (repeat with --fuzz --scenes " << scenes << " --seed " << seed << ")\n";
        runFuzz(h, tabletDbus ? &fakeTablet : nullptr, scenes, seed);
        out() << (h.failures == 0 ? "ALL PASS" : "FAILURES: ") << (h.failures ? QString::number(h.failures) : QString()) << "\n";
        return h.failures == 0 ? 0 : 1;
    }

    QList<qreal> scales;
    for (const QString &s : parser.value(QStringLiteral("scales")).split(QLatin1Char(','))) {
        scales << s.toDouble();
    }

    auto base = [&h](qreal scale) {
        auto st = std::make_unique<WindowState>();
        st->width = h.frame.width();
        st->height = h.frame.height() - 50;
        st->scale = scale;
        return st;
    };

    // Tablet mode at start (the first decoration of the process creates the watcher): the value
    // comes from an asynchronous Properties.Get, so KWin started in tablet mode is not missed
    // (TABLET.md F3); later changes come from the signal.
    if (tabletDbus) {
        writeConfig(QStringLiteral("RightGlyphs"), -1, true);
        wait(5);
        fakeTablet.mode = true; // no signal: only the Get can see it
        auto in = h.create(base(1));
        if (in.deco) {
            const qreal before = in.deco->borderTop();
            wait(400);
            const qreal after = in.deco->borderTop();
            h.check(std::abs(after - 52) <= 0.01,
                    QStringLiteral("tablet mode at start read with an asynchronous Properties.Get: title bar %1 -> %2 (52)").arg(before).arg(after));
            fakeTablet.set(false);
            wait(200);
            h.check(std::abs(in.deco->borderTop() - 50) <= 0.01,
                    QStringLiteral("tabletModeChanged(false) signal: title bar back to %1").arg(in.deco->borderTop()));
            h.destroy(in);
        }
    }

    for (qreal scale : scales) {
        using Setup = std::function<void(WindowState &)>;
        using Action = std::function<void(Harness &, Decoration *)>;
        struct Scene {
            QString name;
            QString style;
            bool tool;
            Setup setup;
            Action action;
            QRectF tile = QRectF();
        };
        const QList<Scene> scenes{
            {QStringLiteral("01-active"), QStringLiteral("RightGlyphs"), false, nullptr, nullptr},
            {QStringLiteral("02-inactive"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.active = false;
             },
             nullptr},
            {QStringLiteral("03-hover-maximize"),
             QStringLiteral("RightGlyphs"),
             false,
             nullptr,
             [](Harness &h, Decoration *d) {
                 h.hover(d, h.buttonCenter(d, DecorationButtonType::Maximize));
             }},
            {QStringLiteral("04-hover-close"),
             QStringLiteral("RightGlyphs"),
             false,
             nullptr,
             [](Harness &h, Decoration *d) {
                 h.hover(d, h.buttonCenter(d, DecorationButtonType::Close));
             }},
            {QStringLiteral("05-pressed-minimize"),
             QStringLiteral("RightGlyphs"),
             false,
             nullptr,
             [](Harness &h, Decoration *d) {
                 const QPointF c = h.buttonCenter(d, DecorationButtonType::Minimize);
                 h.hover(d, c);
                 h.press(d, c);
             }},
            {QStringLiteral("06-inactive-hover-close"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.active = false;
             },
             [](Harness &h, Decoration *d) {
                 h.hover(d, h.buttonCenter(d, DecorationButtonType::Close));
             }},
            {QStringLiteral("07-maximized"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.maximized = true;
             },
             nullptr},
            {QStringLiteral("08-tiled-left"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.edges = Qt::LeftEdge | Qt::TopEdge | Qt::BottomEdge;
             },
             nullptr},
            {QStringLiteral("09-tiled-right"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.edges = Qt::RightEdge | Qt::TopEdge | Qt::BottomEdge;
             },
             nullptr},
            {QStringLiteral("09b-tiled-left-gaps"), QStringLiteral("RightGlyphs"), false, nullptr, nullptr, QRectF(0, 0, 0.5, 1)},
            {QStringLiteral("09c-tiled-quarter-gaps"), QStringLiteral("RightGlyphs"), false, nullptr, nullptr, QRectF(0.5, 0.5, 0.5, 0.5)},
            {QStringLiteral("10-tool"),
             QStringLiteral("RightGlyphs"),
             true,
             [](WindowState &s) {
                 s.caption = QStringLiteral("Layers");
             },
             nullptr},
            {QStringLiteral("11-left"), QStringLiteral("LeftCircles"), false, nullptr, nullptr},
            {QStringLiteral("12-left-hover"),
             QStringLiteral("LeftCircles"),
             false,
             nullptr,
             [](Harness &h, Decoration *d) {
                 h.hover(d, h.buttonCenter(d, DecorationButtonType::Minimize));
             }},
            {QStringLiteral("13-left-inactive"),
             QStringLiteral("LeftCircles"),
             false,
             [](WindowState &s) {
                 s.active = false;
             },
             nullptr},
            {QStringLiteral("14-showonhover-away"), QStringLiteral("ShowOnHover"), false, nullptr, nullptr},
            {QStringLiteral("15-showonhover-over"),
             QStringLiteral("ShowOnHover"),
             false,
             nullptr,
             [](Harness &h, Decoration *d) {
                 h.hover(d, QPointF(300, 20));
             }},
            {QStringLiteral("16-long-title"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.caption = QStringLiteral("A very long document title that does not fit into the title bar of this window at all — Kate");
             },
             nullptr},
            {QStringLiteral("17-disabled"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.maximizeable = false;
                 s.minimizeable = false;
             },
             nullptr},
            {QStringLiteral("18-shaded"),
             QStringLiteral("RightGlyphs"),
             false,
             [](WindowState &s) {
                 s.shaded = true;
             },
             nullptr},
            {QStringLiteral("19-maximized-left"),
             QStringLiteral("LeftCircles"),
             false,
             [](WindowState &s) {
                 s.maximized = true;
             },
             nullptr},
        };

        for (const Scene &scene : scenes) {
            writeConfig(scene.style, true, true);
            wait(5); // lets the per-pass config throttle expire
            auto st = base(scale);
            if (scene.setup) {
                scene.setup(*st);
            }
            const bool maximized = st->maximized;
            QRectF where = h.frame;
            if (maximized) {
                where = QRectF(0, 34, h.backdrop.isNull() ? 1440 : h.backdrop.width(), 600);
                st->width = where.width();
                st->height = where.height() - 40;
            }
            auto in = h.create(std::move(st), scene.tool, scene.tile);
            if (!in.deco) {
                continue;
            }
            if (scene.action) {
                scene.action(h, in.deco);
            }
            wait(350);
            h.render(in.deco, scene.name, scale, where);
            h.destroy(in);
        }

        // Extra buttons in the same style, a toggled keep-above and context help.
        {
            s_left = {DecorationButtonType::Menu, DecorationButtonType::OnAllDesktops};
            s_right = {DecorationButtonType::ContextHelp,
                       DecorationButtonType::KeepAbove,
                       DecorationButtonType::KeepBelow,
                       DecorationButtonType::Shade,
                       DecorationButtonType::ApplicationMenu,
                       DecorationButtonType::Spacer,
                       DecorationButtonType::Minimize,
                       DecorationButtonType::Maximize,
                       DecorationButtonType::Close};
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto st = base(scale);
            st->keepAbove = true;
            st->contextHelp = true;
            st->shadeable = true;
            auto in = h.create(std::move(st));
            if (in.deco) {
                h.hover(in.deco, h.buttonCenter(in.deco, DecorationButtonType::KeepBelow));
                wait(350);
                h.render(in.deco, QStringLiteral("20-extra-buttons"), scale, h.frame);
                h.destroy(in);
            }
            s_left = {DecorationButtonType::Menu};
            s_right = {DecorationButtonType::Minimize, DecorationButtonType::Maximize, DecorationButtonType::Close};
        }

        // Geometry checks against the board (Windows.dc.html anatomy), at this scale.
        {
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto in = h.create(base(scale));
            if (in.deco) {
                const qreal w = in.deco->size().width();
                auto *deco = in.deco;
                const auto buttons = deco->findChildren<DecorationButton *>();
                QRectF close, maximize, minimize, menu;
                // hit areas are the circle plus half the gap on each side: same centre as the circle
                for (auto *b : buttons) {
                    const QRectF g = b->geometry();
                    switch (b->type()) {
                    case DecorationButtonType::Close:
                        close = g;
                        break;
                    case DecorationButtonType::Maximize:
                        maximize = g;
                        break;
                    case DecorationButtonType::Minimize:
                        minimize = g;
                        break;
                    case DecorationButtonType::Menu:
                        menu = g;
                        break;
                    default:
                        break;
                    }
                }
                const qreal tol = 1.0 / scale + 0.01;
                h.check(std::abs(in.deco->borderTop() - 50) <= tol,
                        QStringLiteral("title bar %1 px (board 50) at scale %2").arg(in.deco->borderTop()).arg(scale));
                h.check(std::abs((w - close.center().x()) - 24) <= 0.01,
                        QStringLiteral("close centre %1 px from the right (board 10 + 14 = 24)").arg(w - close.center().x()));
                h.check(std::abs(close.center().x() - maximize.center().x() - 34) <= 0.01,
                        QStringLiteral("circle pitch %1 (board 28 + 6 = 34)").arg(close.center().x() - maximize.center().x()));
                h.check(std::abs((w - maximize.center().x()) - 58) <= 0.01,
                        QStringLiteral("maximize centre %1 px from the right (snap flyout expects 58)").arg(w - maximize.center().x()));
                h.check(std::abs(menu.center().x() - (16 + 13)) <= 0.01, QStringLiteral("icon centre x %1 (board 16 + 13 = 29)").arg(menu.center().x()));
                h.check(in.deco->borderLeft() == 0 && in.deco->borderRight() == 0 && in.deco->borderBottom() == 0, QStringLiteral("no side/bottom borders"));
                const BorderRadius r = in.deco->borderRadius();
                h.check(r.bottomLeft() > 12 && r.bottomRight() > 12, QStringLiteral("bottom clip radius %1").arg(r.bottomLeft()));
                const BorderOutline o = in.deco->borderOutline();
                h.check(!o.isNull() && o.radius().topLeft() + o.thickness() > 13.5 && o.radius().topLeft() + o.thickness() < 14.5,
                        QStringLiteral("outline outer radius %1 (board 14)").arg(o.radius().topLeft() + o.thickness()));
                h.check(in.deco->resizeOnlyBorders().left() >= 7.5 && in.deco->resizeOnlyBorders().bottom() >= 7.5,
                        QStringLiteral("resize band %1 px (board 8)").arg(in.deco->resizeOnlyBorders().left()));
                h.check(bool(in.deco->shadow()), QStringLiteral("active shadow present"));
                if (const auto shadow = in.deco->shadow()) {
                    // Dual-layer CSS Gaussian model under the middle of the window:
                    // ambient (blur 46, dy 20, 48 % dark / 15 % light) + contact (blur 11, dy 4, 34 % / 9 %).
                    const QImage img = shadow->shadow();
                    const QMarginsF pad = shadow->padding();
                    const int col = int(shadow->innerShadowRect().x());
                    const qreal frameBottom = img.height() - pad.bottom();
                    const bool dark = in.window->palette().color(QPalette::Window).lightness() < 128;
                    const qreal ambientOpacity = dark ? 0.48 : 0.15;
                    const qreal contactOpacity = dark ? 0.34 : 0.09;
                    const qreal ambientSigma = 23.0;
                    const qreal contactSigma = 5.5;
                    const qreal ambientBottom = frameBottom + 1 + 20;
                    const qreal contactBottom = frameBottom + 1 + 4;
                    qreal worst = 0;
                    for (int row = int(frameBottom); row < img.height(); ++row) {
                        const qreal y = row + 0.5;
                        const qreal a1 = ambientOpacity * 0.5 * std::erfc((y - ambientBottom) / (ambientSigma * std::sqrt(2.0)));
                        const qreal a2 = contactOpacity * 0.5 * std::erfc((y - contactBottom) / (contactSigma * std::sqrt(2.0)));
                        const qreal model = 1.0 - (1.0 - a1) * (1.0 - a2);
                        const qreal got = qAlpha(img.pixel(col, row)) / 255.0;
                        worst = std::max(worst, std::abs(got - model));
                    }
                    h.check(worst < 0.02,
                            QStringLiteral("dual-layer active shadow below the window within %1 alpha of the CSS Gaussian").arg(worst, 0, 'f', 4));

                    // Contact shadow band directly beneath the window must exceed ambient-only alpha.
                    const int contactRow = int(frameBottom) + 2;
                    const qreal contactY = contactRow + 0.5;
                    const qreal ambientOnly = ambientOpacity * 0.5 * std::erfc((contactY - ambientBottom) / (ambientSigma * std::sqrt(2.0)));
                    const qreal gotContact = qAlpha(img.pixel(col, contactRow)) / 255.0;
                    h.check(
                        gotContact > ambientOnly + (dark ? 0.08 : 0.02),
                        QStringLiteral("active shadow contact band at +2 px (%1 > ambient-only %2)").arg(gotContact, 0, 'f', 4).arg(ambientOnly, 0, 'f', 4));
                }
                // Top-edge specular hairline on active floating window (both paintTitle and composited frame at y == outline),
                // plus button micro-shading on active Close.
                {
                    const qreal midX = w / 2.0;
                    const int px = int(std::round(midX * scale));
                    const int midY = std::max(4, int(std::round(5.0 * scale)));
                    const QImage titleImg = h.paintTitle(in.deco, scale);
                    const QColor topPx = titleImg.pixelColor(px, 0);
                    const QColor midPx = titleImg.pixelColor(px, midY);
                    const int topSum = topPx.red() + topPx.green() + topPx.blue();
                    const int midSum = midPx.red() + midPx.green() + midPx.blue();
                    const bool dark = in.window->palette().color(QPalette::Window).lightness() < 128;
                    h.check(topSum > midSum + (dark ? 60 : 18),
                            QStringLiteral("active floating window paints top specular hairline (%1 sum %2 > interior %3 sum %4)")
                                .arg(topPx.name())
                                .arg(topSum)
                                .arg(midPx.name())
                                .arg(midSum));

                    // Composite check: outer BorderOutline at frame.top - outline, specular rim at y == outline (frame.top).
                    QImage comp(QSize(int(std::ceil((w + 40) * scale)), int(std::ceil((in.deco->size().height() + 40) * scale))),
                                QImage::Format_ARGB32_Premultiplied);
                    comp.setDevicePixelRatio(scale);
                    comp.fill(dark ? QColor(16, 20, 42) : QColor(221, 230, 244));
                    {
                        QPainter cp(&comp);
                        cp.setRenderHint(QPainter::SmoothPixmapTransform);
                        composite(cp, in.deco, QPointF(20, 20), h.clientColor);
                    }
                    const int cx = int(std::round((20.0 + midX) * scale));
                    const int yRim = int(std::round(20.0 * scale));
                    const int yInt = int(std::round(25.0 * scale));
                    const QColor compRim = comp.pixelColor(cx, yRim);
                    const QColor compInt = comp.pixelColor(cx, yInt);
                    h.check(
                        compRim.red() + compRim.green() + compRim.blue() > compInt.red() + compInt.green() + compInt.blue() + (dark ? 60 : 18),
                        QStringLiteral("composited active floating window has top specular rim at y==outline (%1 vs %2)").arg(compRim.name(), compInt.name()));

                    // Active Close button vertical micro-shading: top interior brighter than bottom interior.
                    const QPointF closeC = h.buttonCenter(in.deco, DecorationButtonType::Close);
                    const int closeX = int(std::round(closeC.x() * scale));
                    const int closeTopY = int(std::round((closeC.y() - 9.0) * scale));
                    const int closeBotY = int(std::round((closeC.y() + 9.0) * scale));
                    const QColor cTop = titleImg.pixelColor(closeX, closeTopY);
                    const QColor cBot = titleImg.pixelColor(closeX, closeBotY);
                    h.check(cTop.red() + cTop.green() + cTop.blue() > cBot.red() + cBot.green() + cBot.blue() + 6,
                            QStringLiteral("active close button vertical micro-shading (%1 > %2)").arg(cTop.name(), cBot.name()));

                    // Hover Maximize button vertical micro-shading (#3271DF -> #2864CC) + top glint.
                    const QPointF maxC = h.buttonCenter(in.deco, DecorationButtonType::Maximize);
                    h.hover(in.deco, maxC);
                    wait(260);
                    const QImage hoverImg = h.paintTitle(in.deco, scale);
                    const int maxX = int(std::round(maxC.x() * scale));
                    const int maxTopY = int(std::round((maxC.y() - 9.0) * scale));
                    const int maxBotY = int(std::round((maxC.y() + 9.0) * scale));
                    const int maxGlintY = int(std::floor((maxC.y() - 14.0) * scale + 0.5));
                    const QColor mTop = hoverImg.pixelColor(maxX, maxTopY);
                    const QColor mBot = hoverImg.pixelColor(maxX, maxBotY);
                    const QColor mGlint = hoverImg.pixelColor(maxX, maxGlintY);
                    h.check(mTop.red() + mTop.green() + mTop.blue() > mBot.red() + mBot.green() + mBot.blue() + 12,
                            QStringLiteral("hovered maximize vertical gradient (%1 > %2)").arg(mTop.name(), mBot.name()));
                    h.check(mGlint.red() + mGlint.green() + mGlint.blue() > mTop.red() + mTop.green() + mTop.blue(),
                            QStringLiteral("hovered maximize inner top glint (%1 > %2)").arg(mGlint.name(), mTop.name()));
                    h.leave(in.deco);

                    // Inactive transition interpolation and final fade-out of top specular rim.
                    const auto activeShadow = in.deco->shadow();
                    in.state->active = false;
                    Q_EMIT in.window->w()->activeChanged(false);
                    wait(40);
                    const QImage midFadeImg = h.paintTitle(in.deco, scale);
                    const int fadeTop = midFadeImg.pixelColor(px, 0).red() + midFadeImg.pixelColor(px, 0).green() + midFadeImg.pixelColor(px, 0).blue();
                    const int fadeMid =
                        midFadeImg.pixelColor(px, midY).red() + midFadeImg.pixelColor(px, midY).green() + midFadeImg.pixelColor(px, midY).blue();
                    h.check(fadeTop > fadeMid && fadeTop < topSum,
                            QStringLiteral("specular rim interpolates during active->inactive transition (top %1, mid %2, activeTop %3)")
                                .arg(fadeTop)
                                .arg(fadeMid)
                                .arg(topSum));
                    wait(260);
                    const QImage inactImg = h.paintTitle(in.deco, scale);
                    const QColor inactTop = inactImg.pixelColor(px, 0);
                    const QColor inactMid = inactImg.pixelColor(px, midY);
                    h.check(std::abs(inactTop.red() - inactMid.red()) <= 1 && std::abs(inactTop.green() - inactMid.green()) <= 1
                                && std::abs(inactTop.blue() - inactMid.blue()) <= 1,
                            QStringLiteral("inactive window top specular rim fades to 0 (%1 vs %2)").arg(inactTop.name(), inactMid.name()));

                    // Inactive window recessed shadow check (blur 28, dy 10, 26 % dark / 9 % light).
                    const auto inactShadow = in.deco->shadow();
                    h.check(bool(inactShadow) && activeShadow && inactShadow->shadow() != activeShadow->shadow(),
                            QStringLiteral("inactive shadow differs from active dual-layer shadow"));
                    if (inactShadow) {
                        const QImage simg = inactShadow->shadow();
                        const QMarginsF spad = inactShadow->padding();
                        const int scol = int(inactShadow->innerShadowRect().x());
                        const qreal sframeBottom = simg.height() - spad.bottom();
                        const qreal sop = dark ? 0.26 : 0.09;
                        const qreal ssigma = 14.0;
                        const qreal sshapeBottom = sframeBottom + 1 + 10;
                        qreal sworst = 0;
                        for (int row = int(sframeBottom); row < simg.height(); ++row) {
                            const qreal y = row + 0.5;
                            const qreal model = sop * 0.5 * std::erfc((y - sshapeBottom) / (ssigma * std::sqrt(2.0)));
                            const qreal got = qAlpha(simg.pixel(scol, row)) / 255.0;
                            sworst = std::max(sworst, std::abs(got - model));
                        }
                        h.check(sworst < 0.02, QStringLiteral("inactive shadow within %1 alpha of CSS 0 10 28 px").arg(sworst, 0, 'f', 4));
                    }
                }
                h.destroy(in);
            }
            auto st = base(scale);
            st->maximized = true;
            auto mx = h.create(std::move(st));
            if (mx.deco) {
                h.check(std::abs(mx.deco->borderTop() - 40) <= 1.0 / scale + 0.01,
                        QStringLiteral("maximized title bar %1 (board 40)").arg(mx.deco->borderTop()));
                h.check(!mx.deco->shadow() && mx.deco->borderOutline().isNull() && mx.deco->borderRadius().bottomLeft() == 0,
                        QStringLiteral("maximized: no shadow, no outline, square"));
                const QImage mxImg = h.paintTitle(mx.deco, scale);
                const int mxX = int(std::round(mx.deco->size().width() / 2.0 * scale));
                const int mxMidY = std::max(4, int(std::round(5.0 * scale)));
                const QColor mxTop = mxImg.pixelColor(mxX, 0);
                const QColor mxMid = mxImg.pixelColor(mxX, mxMidY);
                h.check(std::abs(mxTop.red() - mxMid.red()) <= 1 && std::abs(mxTop.green() - mxMid.green()) <= 1 && std::abs(mxTop.blue() - mxMid.blue()) <= 1,
                        QStringLiteral("maximized window suppresses top specular rim (%1 vs %2)").arg(mxTop.name(), mxMid.name()));
                h.destroy(mx);
            }
            auto padded = h.create(base(scale), false, QRectF(0, 0, 0.5, 1));
            if (padded.deco) {
                const BorderRadius r = padded.deco->borderRadius();
                const BorderRadius o = padded.deco->borderOutline().radius();
                h.check(r.bottomLeft() > 12 && r.bottomRight() == 0 && o.topLeft() == 0 && o.topRight() == 0 && o.bottomLeft() > 12 && o.bottomRight() == 0,
                        QStringLiteral("left tile with gaps: only the outer bottom corner is round"));
                const QImage tImg = h.paintTitle(padded.deco, scale);
                const int tx = int(std::round(padded.deco->size().width() / 2.0 * scale));
                const int ty = std::max(4, int(std::round(5.0 * scale)));
                const QColor tTop = tImg.pixelColor(tx, 0);
                const QColor tMid = tImg.pixelColor(tx, ty);
                h.check(std::abs(tTop.red() - tMid.red()) <= 1 && std::abs(tTop.green() - tMid.green()) <= 1 && std::abs(tTop.blue() - tMid.blue()) <= 1,
                        QStringLiteral("padded tile suppresses top specular rim (%1 vs %2)").arg(tTop.name(), tMid.name()));
                h.destroy(padded);
            }
            {
                auto flushSt = base(scale);
                flushSt->edges = Qt::LeftEdge | Qt::TopEdge | Qt::BottomEdge;
                auto flush = h.create(std::move(flushSt));
                if (flush.deco) {
                    const QImage fImg = h.paintTitle(flush.deco, scale);
                    const int fx = int(std::round(flush.deco->size().width() / 2.0 * scale));
                    const int fy = std::max(4, int(std::round(5.0 * scale)));
                    const QColor fTop = fImg.pixelColor(fx, 0);
                    const QColor fMid = fImg.pixelColor(fx, fy);
                    h.check(std::abs(fTop.red() - fMid.red()) <= 1 && std::abs(fTop.green() - fMid.green()) <= 1 && std::abs(fTop.blue() - fMid.blue()) <= 1,
                            QStringLiteral("flush tiled window suppresses top specular rim (%1 vs %2)").arg(fTop.name(), fMid.name()));
                    h.destroy(flush);
                }
            }
            auto quarter = h.create(base(scale), false, QRectF(0.5, 0.5, 0.5, 0.5));
            if (quarter.deco) {
                const QImage qImg = h.paintTitle(quarter.deco, scale);
                const int qx = int(std::round(quarter.deco->size().width() / 2.0 * scale));
                const int qy = std::max(4, int(std::round(5.0 * scale)));
                const QColor qTop = qImg.pixelColor(qx, 0);
                const QColor qMid = qImg.pixelColor(qx, qy);
                h.check(std::abs(qTop.red() - qMid.red()) <= 1 && std::abs(qTop.green() - qMid.green()) <= 1 && std::abs(qTop.blue() - qMid.blue()) <= 1,
                        QStringLiteral("quarter tile adjacent to top tile suppresses top specular rim (%1 vs %2)").arg(qTop.name(), qMid.name()));
                h.destroy(quarter);
            }
            auto tool = h.create(base(scale), true);
            if (tool.deco) {
                h.check(std::abs(tool.deco->borderTop() - 32) <= 1.0 / scale + 0.01,
                        QStringLiteral("tool window title bar %1 (board 32)").arg(tool.deco->borderTop()));
                h.destroy(tool);
            }
        }

#ifdef PFDECO_HAVE_STYLES
        // Shadow-only decoration (KDecoration 6.8: KWin's "Only shadow" window rule): no title bar,
        // no buttons, no borders, nothing painted; the shadow,
        // the outline and the resize band are the titled decoration's, active and inactive.
        {
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto titled = h.create(base(scale));
            auto in = h.create(base(scale), false, QRectF(), nullptr, true);
            if (titled.deco && in.deco) {
                auto *d = in.deco;
                h.check(d->borderLeft() == 0 && d->borderTop() == 0 && d->borderRight() == 0 && d->borderBottom() == 0 && d->titleBar().height() == 0,
                        QStringLiteral("shadow only: no borders, no title bar (top %1, title bar %2)").arg(d->borderTop()).arg(d->titleBar().height()));
                h.check(d->findChildren<DecorationButton *>().isEmpty(),
                        QStringLiteral("shadow only: no buttons (%1)").arg(d->findChildren<DecorationButton *>().size()));
                h.check(h.paintsNothing(d, scale), QStringLiteral("shadow only: paints nothing"));
                const BorderRadius r = d->borderRadius();
                h.check(r.topLeft() > 12 && r.topRight() > 12 && r.bottomRight() > 12 && r.bottomLeft() > 12,
                        QStringLiteral("shadow only: clip radius %1 %2 %3 %4 on every corner")
                            .arg(r.topLeft())
                            .arg(r.topRight())
                            .arg(r.bottomRight())
                            .arg(r.bottomLeft()));
                h.check(d->resizeOnlyBorders() == titled.deco->resizeOnlyBorders(),
                        QStringLiteral("shadow only: resize band %1 px like the titled decoration").arg(d->resizeOnlyBorders().left()));
                auto same = [&h](Decoration *a, Decoration *b, const QString &state) {
                    const BorderOutline oa = a->borderOutline();
                    const BorderOutline ob = b->borderOutline();
                    h.check(!oa.isNull() && oa.thickness() == ob.thickness() && oa.color() == ob.color() && oa.radius() == ob.radius()
                                && oa.radius().topLeft() > 12 && oa.radius().bottomRight() > 12,
                            QStringLiteral("shadow only, %1: outline %2 px %3, radius %4 like the titled decoration (%5)")
                                .arg(state, QString::number(oa.thickness()), oa.color().name(QColor::HexArgb), QString::number(oa.radius().topLeft()))
                                .arg(ob.color().name(QColor::HexArgb)));
                    const auto sa = a->shadow();
                    const auto sb = b->shadow();
                    h.check(sa && sb && sa->shadow() == sb->shadow() && sa->padding() == sb->padding() && sa->innerShadowRect() == sb->innerShadowRect(),
                            QStringLiteral("shadow only, %1: the titled decoration's shadow").arg(state));
                };
                same(d, titled.deco, QStringLiteral("active"));
                const QColor activeEdge = d->borderOutline().color();
                for (auto *instance : {&in, &titled}) {
                    instance->state->active = false;
                    Q_EMIT instance->window->w()->activeChanged(false);
                }
                same(d, titled.deco, QStringLiteral("inactive"));
                h.check(d->borderOutline().color() != activeEdge,
                        QStringLiteral("shadow only: the outline follows activation (%1 -> %2)")
                            .arg(activeEdge.name(QColor::HexArgb), d->borderOutline().color().name(QColor::HexArgb)));
                for (auto *instance : {&in, &titled}) {
                    instance->state->active = true;
                    Q_EMIT instance->window->w()->activeChanged(true);
                }
                // A new button style (LeftCircles creates its own buttons) brings none back.
                writeConfig(QStringLiteral("LeftCircles"), true, true);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                wait(30);
                h.check(d->findChildren<DecorationButton *>().isEmpty() && d->borderTop() == 0 && h.paintsNothing(d, scale),
                        QStringLiteral("shadow only: still no buttons and no title bar after a reconfigure"));
                writeConfig(QStringLiteral("RightGlyphs"), true, true);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                wait(350);
                h.render(d, QStringLiteral("27-shadow-only"), scale, h.frame);
            }
            h.destroy(in);
            h.destroy(titled);
            auto st = base(scale);
            st->maximized = true;
            auto mx = h.create(std::move(st), false, QRectF(), nullptr, true);
            if (mx.deco) {
                h.check(!mx.deco->shadow() && mx.deco->borderOutline().isNull() && mx.deco->borderTop() == 0 && mx.deco->borderRadius().topLeft() == 0
                            && mx.deco->borderRadius().bottomLeft() == 0,
                        QStringLiteral("shadow only, maximized: no shadow, no outline, no title bar, square"));
                h.destroy(mx);
            }
        }
#endif

        // Always-on-Top highlight border (KeepAboveBorder, default true): thicker device-pixel-
        // snapped focus border with matching expanded shadow and zero geometry shift.
        {
            writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1); // KeepAboveBorder absent -> default true
            wait(5);
            auto normal = h.create(base(scale));
            auto pinnedSt = base(scale);
            pinnedSt->keepAbove = true;
            auto pinned = h.create(std::move(pinnedSt));
            if (normal.deco && pinned.deco) {
                const QMarginsF normalBorders = normal.deco->borders();
                const BorderOutline normalOutline = normal.deco->borderOutline();
                const auto normalShadow = normal.deco->shadow();

                const BorderOutline activeOutline = pinned.deco->borderOutline();
                const qreal devicePx = 1.0 / scale;
                const qreal expectedThickness = std::max(std::round(2.0 * scale) / scale, 2.0 * devicePx);
                const qreal dpxCount = activeOutline.thickness() * scale;
                const QColor expectedFocus = KColorScheme(QPalette::Active, KColorScheme::Window, h.scheme).decoration(KColorScheme::FocusColor).color();

                h.check(!activeOutline.isNull() && std::abs(activeOutline.thickness() - expectedThickness) < 1e-6
                            && std::abs(dpxCount - std::round(dpxCount)) < 1e-4 && activeOutline.thickness() >= 2.0 * devicePx - 1e-6
                            && activeOutline.thickness() > normalOutline.thickness() + 1e-6,
                        QStringLiteral("keep-above active at scale %1: snapped outline %2 px (%3 dpx, expected %4, normal %5)")
                            .arg(scale)
                            .arg(activeOutline.thickness(), 0, 'f', 4)
                            .arg(dpxCount, 0, 'f', 2)
                            .arg(expectedThickness, 0, 'f', 4)
                            .arg(normalOutline.thickness(), 0, 'f', 4));
                h.check(activeOutline.color().rgb() == expectedFocus.rgb() && activeOutline.color().alpha() >= 235
                            && activeOutline.color() != normalOutline.color(),
                        QStringLiteral("keep-above active at scale %1: focus colour %2 (expected RGB %3, alpha >= 235)")
                            .arg(scale)
                            .arg(activeOutline.color().name(QColor::HexArgb), expectedFocus.name()));
                h.check(pinned.deco->borders() == normalBorders,
                        QStringLiteral("keep-above active at scale %1: borders unchanged (%2 vs %3)")
                            .arg(scale)
                            .arg(pinned.deco->borderTop())
                            .arg(normalBorders.top()));

                // Shadow must use p.outline == activeOutline.thickness() so it expands outside the border.
                const bool dark = pinned.window->palette().color(QPalette::Window).lightness() < 128;
                PlasmaFusion::ShadowParams expectedShadowParams;
                expectedShadowParams.color = dark ? QColor(Qt::black) : QColor(20, 24, 39);
                expectedShadowParams.opacity = dark ? 0.48 : 0.15;
                expectedShadowParams.blur = 46;
                expectedShadowParams.dy = 20;
                expectedShadowParams.contactBlur = 11;
                expectedShadowParams.contactDy = 4;
                expectedShadowParams.contactOpacity = dark ? 0.34 : 0.09;
                expectedShadowParams.frameRadius = std::round(13.0 * scale) / scale;
                expectedShadowParams.outline = activeOutline.thickness();
                const PlasmaFusion::ShadowImage expectedShadow = PlasmaFusion::renderShadow(expectedShadowParams);
                const auto pinnedShadow = pinned.deco->shadow();
                h.check(bool(pinnedShadow) && bool(normalShadow) && pinnedShadow->padding() == expectedShadow.padding
                            && pinnedShadow->shadow() == expectedShadow.image && pinnedShadow->shadow() != normalShadow->shadow(),
                        QStringLiteral("keep-above active at scale %1: shadow matches outline %2 px (padL %3 vs normal %4)")
                            .arg(scale)
                            .arg(activeOutline.thickness(), 0, 'f', 3)
                            .arg(pinnedShadow ? pinnedShadow->padding().left() : -1)
                            .arg(normalShadow ? normalShadow->padding().left() : -1));

                h.render(pinned.deco, QStringLiteral("28-keep-above"), scale, h.frame);

                // Inactive pinned window: same focus hue & thickness, softer alpha, still distinct.
                pinned.state->active = false;
                Q_EMIT pinned.window->w()->activeChanged(false);
                const BorderOutline inactiveOutline = pinned.deco->borderOutline();
                PlasmaFusion::ShadowParams expectedInactiveShadowParams;
                expectedInactiveShadowParams.color = dark ? QColor(Qt::black) : QColor(20, 24, 39);
                expectedInactiveShadowParams.opacity = dark ? 0.26 : 0.09;
                expectedInactiveShadowParams.blur = 28;
                expectedInactiveShadowParams.dy = 10;
                expectedInactiveShadowParams.frameRadius = std::round(13.0 * scale) / scale;
                expectedInactiveShadowParams.outline = inactiveOutline.thickness();
                const PlasmaFusion::ShadowImage expectedInactiveShadow = PlasmaFusion::renderShadow(expectedInactiveShadowParams);
                const auto pinnedInactiveShadow = pinned.deco->shadow();
                h.check(!inactiveOutline.isNull() && std::abs(inactiveOutline.thickness() - activeOutline.thickness()) < 1e-6
                            && inactiveOutline.color().rgb() == expectedFocus.rgb() && inactiveOutline.color().alpha() < activeOutline.color().alpha()
                            && inactiveOutline.color().alpha() >= 140 && pinned.deco->borders() == normalBorders && bool(pinnedInactiveShadow)
                            && pinnedInactiveShadow->padding() == expectedInactiveShadow.padding
                            && pinnedInactiveShadow->shadow() == expectedInactiveShadow.image,
                        QStringLiteral("keep-above inactive at scale %1: same hue/thickness %2, softer alpha %3 < active %4, shadow matches")
                            .arg(scale)
                            .arg(inactiveOutline.thickness(), 0, 'f', 4)
                            .arg(inactiveOutline.color().alpha())
                            .arg(activeOutline.color().alpha()));

                // Maximized pinned window: clears outline & shadow cleanly (no edge bleed).
                pinned.state->active = true;
                Q_EMIT pinned.window->w()->activeChanged(true);
                pinned.state->maximized = true;
                Q_EMIT pinned.window->w()->maximizedChanged(true);
                h.check(pinned.deco->borderOutline().isNull() && !pinned.deco->shadow(),
                        QStringLiteral("keep-above maximized at scale %1: outline and shadow cleared").arg(scale));
                pinned.state->maximized = false;
                Q_EMIT pinned.window->w()->maximizedChanged(false);
                h.check(pinned.deco->borderOutline() == activeOutline && pinned.deco->borderOutline() != normalOutline
                            && pinned.deco->borders() == normalBorders,
                        QStringLiteral("keep-above unmaximized at scale %1: highlight outline restored without geometry shift").arg(scale));

                // Live toggle on an existing window via setKeepAbove(true/false) -> keepAboveChanged.
                normal.window->setKeepAbove(true);
                h.check(normal.deco->borderOutline() == activeOutline && normal.deco->borderOutline() != normalOutline
                            && normal.deco->borders() == normalBorders && normal.deco->shadow() && normal.deco->shadow()->shadow() == expectedShadow.image,
                        QStringLiteral("keep-above live toggle on at scale %1: outline & shadow update, borders unchanged").arg(scale));
                normal.window->setKeepAbove(false);
                h.check(normal.deco->borderOutline() == normalOutline && normal.deco->borders() == normalBorders && normal.deco->shadow()
                            && normal.deco->shadow()->shadow() == normalShadow->shadow(),
                        QStringLiteral("keep-above live toggle off at scale %1: normal hairline & shadow restored, borders unchanged").arg(scale));

                // KeepAboveBorder=false disables the highlight while preserving the normal hairline.
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, 0);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                h.check(pinned.deco->borderOutline() == normalOutline && pinned.deco->borders() == normalBorders && pinned.deco->shadow()
                            && pinned.deco->shadow()->shadow() == normalShadow->shadow(),
                        QStringLiteral("KeepAboveBorder=false at scale %1: pinned window keeps exact normal hairline").arg(scale));
                auto disabledSt = base(scale);
                disabledSt->keepAbove = true;
                auto disabled = h.create(std::move(disabledSt));
                if (disabled.deco) {
                    h.check(disabled.deco->borderOutline() == normalOutline && disabled.deco->borders() == normalBorders,
                            QStringLiteral("KeepAboveBorder=false new pinned window at scale %1: exact normal hairline").arg(scale));
                    h.destroy(disabled);
                }

                // Reconfigure back to default (enabled) restores the highlight border live.
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, 1);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                h.check(pinned.deco->borderOutline() == activeOutline && pinned.deco->borderOutline() != normalOutline
                            && pinned.deco->borders() == normalBorders,
                        QStringLiteral("KeepAboveBorder=true reconfigure at scale %1: highlight border restored live").arg(scale));

#ifdef PFDECO_HAVE_STYLES
                // Shadow-only decoration ("Only shadow" KWin rule) also shows the KeepAbove border.
                {
                    auto shSt = base(scale);
                    shSt->keepAbove = true;
                    auto shPinned = h.create(std::move(shSt), false, QRectF(), nullptr, true);
                    if (shPinned.deco) {
                        const BorderOutline shOutline = shPinned.deco->borderOutline();
                        h.check(shOutline == activeOutline && shOutline != normalOutline && shPinned.deco->borders() == QMarginsF(0, 0, 0, 0)
                                    && shPinned.deco->titleBar().height() == 0 && h.paintsNothing(shPinned.deco, scale),
                                QStringLiteral("shadow-only keep-above at scale %1: highlight border matches titled, still 0 borders").arg(scale));
                        shPinned.window->setKeepAbove(false);
                        h.check(shPinned.deco->borderOutline() == normalOutline && shPinned.deco->borders() == QMarginsF(0, 0, 0, 0),
                                QStringLiteral("shadow-only keep-above toggle off at scale %1: reverts to normal hairline").arg(scale));
                        shPinned.window->setKeepAbove(true);
                        shPinned.state->maximized = true;
                        Q_EMIT shPinned.window->w()->maximizedChanged(true);
                        h.check(shPinned.deco->borderOutline().isNull() && !shPinned.deco->shadow(),
                                QStringLiteral("shadow-only keep-above maximized at scale %1: outline and shadow cleared").arg(scale));
                        h.destroy(shPinned);
                    }
                }
#endif
                // Restore default config (key absent).
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1);
                wait(5);
            }
            h.destroy(pinned);
            h.destroy(normal);
        }

        // Active-window accent highlight border (ActiveWindowBorder, default false): crisp 2 px
        // device-pixel-snapped accent border on the active non-maximized window with zero geometry
        // shift, suppressed on inactive/maximized/disabled windows, with KeepAboveBorder precedence.
        {
            writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, -1); // ActiveWindowBorder absent -> default false
            wait(5);
            auto baseline = h.create(base(scale));
            auto inactiveBaselineSt = base(scale);
            inactiveBaselineSt->active = false;
            auto inactiveBaseline = h.create(std::move(inactiveBaselineSt));
            if (baseline.deco && inactiveBaseline.deco) {
                const QMarginsF normalBorders = baseline.deco->borders();
                const BorderOutline normalOutline = baseline.deco->borderOutline();
                const BorderOutline inactiveNormalOutline = inactiveBaseline.deco->borderOutline();
                const auto normalShadow = baseline.deco->shadow();
                const auto inactiveNormalShadow = inactiveBaseline.deco->shadow();
                const qreal devicePx = 1.0 / scale;
                const qreal expectedThickness = std::max(std::round(2.0 * scale) / scale, 2.0 * devicePx);
                const QColor expectedAccent = KColorScheme::createApplicationPalette(h.scheme).color(QPalette::Active, QPalette::Highlight);
                const QColor expectedFocus = KColorScheme(QPalette::Active, KColorScheme::Window, h.scheme).decoration(KColorScheme::FocusColor).color();

                // Default (key absent): active non-pinned window stays on the 1 px hairline.
                h.check(normalOutline.thickness() < expectedThickness - 1e-6 && normalOutline.color().rgb() != expectedAccent.rgb(),
                        QStringLiteral("active-border default off at scale %1: stays on normal hairline %2 px (%3)")
                            .arg(scale)
                            .arg(normalOutline.thickness(), 0, 'f', 4)
                            .arg(normalOutline.color().name(QColor::HexArgb)));

                // Enable ActiveWindowBorder=true and reconfigure live.
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, 1);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                const BorderOutline activeOutline = baseline.deco->borderOutline();
                const qreal dpxCount = activeOutline.thickness() * scale;
                h.check(!activeOutline.isNull() && std::abs(activeOutline.thickness() - expectedThickness) < 1e-6
                            && std::abs(dpxCount - std::round(dpxCount)) < 1e-4 && activeOutline.thickness() >= 2.0 * devicePx - 1e-6
                            && activeOutline.thickness() > normalOutline.thickness() + 1e-6 && activeOutline.color().rgb() == expectedAccent.rgb()
                            && activeOutline.color().alpha() >= 200 && activeOutline.color() != normalOutline.color(),
                        QStringLiteral("active-border on at scale %1: thickness %2 (%3 dpx), colour %4 (expected accent %5)")
                            .arg(scale)
                            .arg(activeOutline.thickness(), 0, 'f', 4)
                            .arg(dpxCount, 0, 'f', 2)
                            .arg(activeOutline.color().name(QColor::HexArgb), expectedAccent.name()));
                h.check(baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border on at scale %1: 0 px border/geometry shift (%2 vs %3)")
                            .arg(scale)
                            .arg(baseline.deco->borderTop())
                            .arg(normalBorders.top()));

                const bool dark = baseline.window->palette().color(QPalette::Window).lightness() < 128;
                PlasmaFusion::ShadowParams expectedShadowParams;
                expectedShadowParams.color = dark ? QColor(Qt::black) : QColor(20, 24, 39);
                expectedShadowParams.opacity = dark ? 0.48 : 0.15;
                expectedShadowParams.blur = 46;
                expectedShadowParams.dy = 20;
                expectedShadowParams.contactBlur = 11;
                expectedShadowParams.contactDy = 4;
                expectedShadowParams.contactOpacity = dark ? 0.34 : 0.09;
                expectedShadowParams.frameRadius = std::round(13.0 * scale) / scale;
                expectedShadowParams.outline = activeOutline.thickness();
                const PlasmaFusion::ShadowImage expectedShadow = PlasmaFusion::renderShadow(expectedShadowParams);
                const auto activeShadow = baseline.deco->shadow();
                h.check(bool(activeShadow) && bool(normalShadow) && activeShadow->padding() == expectedShadow.padding
                            && activeShadow->shadow() == expectedShadow.image && activeShadow->shadow() != normalShadow->shadow(),
                        QStringLiteral("active-border on at scale %1: shadow expands cleanly for outline %2 px")
                            .arg(scale)
                            .arg(activeOutline.thickness(), 0, 'f', 3));

                h.render(baseline.deco, QStringLiteral("29-active-border"), scale, h.frame);

                // Inactive window stays on exact normal inactive hairline (absent when inactive).
                h.check(inactiveBaseline.deco->borderOutline() == inactiveNormalOutline && inactiveBaseline.deco->borders() == normalBorders
                            && inactiveBaseline.deco->shadow() && inactiveBaseline.deco->shadow()->shadow() == inactiveNormalShadow->shadow(),
                        QStringLiteral("active-border inactive window at scale %1: absent (normal hairline & shadow)").arg(scale));

                // Live activation change toggles accent border off on deactivation and back on activation.
                baseline.state->active = false;
                Q_EMIT baseline.window->w()->activeChanged(false);
                h.check(baseline.deco->borderOutline() == inactiveNormalOutline && baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border live deactivate at scale %1: reverts to normal inactive hairline").arg(scale));
                baseline.state->active = true;
                Q_EMIT baseline.window->w()->activeChanged(true);
                h.check(baseline.deco->borderOutline() == activeOutline && baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border live reactivate at scale %1: accent border returns").arg(scale));

                // Maximized window clears outline and shadow cleanly.
                baseline.state->maximized = true;
                Q_EMIT baseline.window->w()->maximizedChanged(true);
                h.check(baseline.deco->borderOutline().isNull() && !baseline.deco->shadow(),
                        QStringLiteral("active-border maximized at scale %1: outline and shadow cleared").arg(scale));
                baseline.state->maximized = false;
                Q_EMIT baseline.window->w()->maximizedChanged(false);
                h.check(baseline.deco->borderOutline() == activeOutline && baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border unmaximized at scale %1: accent border restored").arg(scale));

                // Precedence: when BOTH KeepAbove and Active apply, KeepAboveBorder keeps distinct precedence.
                baseline.window->setKeepAbove(true);
                const BorderOutline bothOutline = baseline.deco->borderOutline();
                h.check(bothOutline.color().rgb() == expectedFocus.rgb() && bothOutline.color() != activeOutline.color()
                            && std::abs(bothOutline.thickness() - expectedThickness) < 1e-6 && baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border + keep-above precedence at scale %1: keep-above %2 over active %3")
                            .arg(scale)
                            .arg(bothOutline.color().name(QColor::HexArgb), activeOutline.color().name(QColor::HexArgb)));
                // Turning KeepAboveBorder off while ActiveWindowBorder stays on falls back cleanly to active accent border.
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, 0, 1);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                h.check(baseline.deco->borderOutline() == activeOutline && baseline.deco->borders() == normalBorders,
                        QStringLiteral("active-border with KeepAboveBorder=false at scale %1: active pinned window uses active accent border").arg(scale));
                baseline.window->setKeepAbove(false);
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, 1);
                wait(5);
                Q_EMIT h.settings->reconfigured();

#ifdef PFDECO_HAVE_STYLES
                // Shadow-only decoration ("Only shadow" KWin rule) also shows the active accent border.
                {
                    auto shActive = h.create(base(scale), false, QRectF(), nullptr, true);
                    if (shActive.deco) {
                        h.check(shActive.deco->borderOutline() == activeOutline && shActive.deco->borders() == QMarginsF(0, 0, 0, 0)
                                    && shActive.deco->titleBar().height() == 0 && h.paintsNothing(shActive.deco, scale),
                                QStringLiteral("shadow-only active-border at scale %1: matches titled, 0 borders").arg(scale));
                        shActive.state->active = false;
                        Q_EMIT shActive.window->w()->activeChanged(false);
                        h.check(shActive.deco->borderOutline() == inactiveNormalOutline && shActive.deco->borders() == QMarginsF(0, 0, 0, 0),
                                QStringLiteral("shadow-only active-border inactive at scale %1: reverts to normal hairline").arg(scale));
                        shActive.state->active = true;
                        Q_EMIT shActive.window->w()->activeChanged(true);
                        shActive.state->maximized = true;
                        Q_EMIT shActive.window->w()->maximizedChanged(true);
                        h.check(shActive.deco->borderOutline().isNull() && !shActive.deco->shadow(),
                                QStringLiteral("shadow-only active-border maximized at scale %1: outline and shadow cleared").arg(scale));
                        h.destroy(shActive);
                    }
                }
#endif

                // Turning ActiveWindowBorder back off reverts live to the normal 1 px hairline.
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, 0);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                h.check(baseline.deco->borderOutline() == normalOutline && baseline.deco->borders() == normalBorders && baseline.deco->shadow()
                            && baseline.deco->shadow()->shadow() == normalShadow->shadow(),
                        QStringLiteral("ActiveWindowBorder=false reconfigure at scale %1: reverts to exact normal hairline").arg(scale));

                // Restore default config (keys absent).
                writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, -1);
                wait(5);
            }
            h.destroy(inactiveBaseline);
            h.destroy(baseline);
        }

        // State changes on a live decoration: no crash, borders follow.
        {
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto in = h.create(base(scale));
            if (in.deco) {
                auto *win = in.window;
                auto *dw = win->w();
                for (int i = 0; i < 3; ++i) {
                    in.state->maximized = true;
                    Q_EMIT dw->maximizedChanged(true);
                    in.state->active = false;
                    Q_EMIT dw->activeChanged(false);
                    in.state->edges = Qt::LeftEdge | Qt::TopEdge | Qt::BottomEdge;
                    Q_EMIT dw->adjacentScreenEdgesChanged(in.state->edges);
                    in.state->maximized = false;
                    Q_EMIT dw->maximizedChanged(false);
                    in.state->width = 200 + 50 * i;
                    Q_EMIT dw->widthChanged(in.state->width);
                    Q_EMIT dw->sizeChanged(QSizeF(in.state->width, in.state->height));
                    in.state->active = true;
                    Q_EMIT dw->activeChanged(true);
                    in.state->caption = QString();
                    Q_EMIT dw->captionChanged(QString());
                    in.state->edges = {};
                    Q_EMIT dw->adjacentScreenEdgesChanged({});
                    in.state->width = 40; // narrower than the buttons
                    Q_EMIT dw->widthChanged(in.state->width);
                    in.state->shaded = true;
                    Q_EMIT dw->shadedChanged(true);
                    in.state->shaded = false;
                    Q_EMIT dw->shadedChanged(false);
                    Q_EMIT dw->paletteChanged(win->palette());
                    Q_EMIT h.settings->reconfigured();
                    wait(30);
                    QImage img(QSize(260, 60), QImage::Format_ARGB32_Premultiplied);
                    img.fill(Qt::transparent);
                    QPainter p(&img);
                    in.deco->paint(&p, QRectF(0, 0, 260, 60));
                }
                h.check(std::abs(in.deco->borderTop() - 50) <= 1.0 / scale + 0.01,
                        QStringLiteral("state churn survived, title bar back to %1").arg(in.deco->borderTop()));
                // A window that switches to another colour scheme (per-window schemes, or the global
                // Dark <-> Light switch): the title bar follows the new Header colour.
                if (h.otherScheme) {
                    in.state->width = 650;
                    Q_EMIT dw->widthChanged(in.state->width);
                    const KSharedConfig::Ptr previous = in.state->scheme;
                    in.state->scheme = h.otherScheme;
                    Q_EMIT dw->paletteChanged(win->palette());
                    wait(250);
                    QImage img(QSize(650, 60), QImage::Format_ARGB32_Premultiplied);
                    img.fill(Qt::transparent);
                    {
                        QPainter p(&img);
                        in.deco->paint(&p, QRectF(0, 0, 650, 60));
                    }
                    const QColor expected = KColorScheme(QPalette::Active, KColorScheme::Header, h.otherScheme).background().color();
                    const QColor got = img.pixelColor(300, 5);
                    h.check(std::abs(got.red() - expected.red()) <= 1 && std::abs(got.blue() - expected.blue()) <= 1,
                            QStringLiteral("palette change: title bar %1 follows the new scheme %2").arg(got.name(), expected.name()));
                    in.state->scheme = previous;
                }
                h.destroy(in);
            }
        }

        // Snap-layouts trigger (contract: hover or hold maximize 600 ms -> invokeShortcut).
        if (dbus) {
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto in = h.create(base(scale));
            if (in.deco) {
                const QPointF c = h.buttonCenter(in.deco, DecorationButtonType::Maximize);
                accel.count = 0;
                h.hover(in.deco, c);
                wait(450);
                h.check(accel.count == 0, QStringLiteral("hover: nothing before 600 ms"));
                wait(400);
                h.check(accel.count == 1 && accel.names.value(0) == QStringLiteral("Plasma Fusion: Snap Layouts"),
                        QStringLiteral("hover 600 ms invokes 'Plasma Fusion: Snap Layouts' (%1 calls)").arg(accel.count));
                wait(700);
                h.check(accel.count == 1, QStringLiteral("hover: fires once per hover"));
                // off the button onto the title and back, without leaving the decoration: the
                // flyout's shortcut toggles, so no second trigger
                QHoverEvent away(QEvent::HoverMove, QPointF(200, 20), QPointF(200, 20), c);
                QCoreApplication::sendEvent(in.deco, &away);
                wait(50);
                QHoverEvent back(QEvent::HoverMove, c, c, QPointF(200, 20));
                QCoreApplication::sendEvent(in.deco, &back);
                wait(800);
                h.check(accel.count == 1, QStringLiteral("hover: no second trigger until the pointer leaves the title bar"));
                h.leave(in.deco);
                wait(50);
                h.hover(in.deco, c);
                wait(800);
                h.check(accel.count == 2, QStringLiteral("hover: fires again after leaving (%1 calls)").arg(accel.count));
                h.leave(in.deco);
                wait(50);
                // hold
                accel.count = 0;
                const int before = in.state->toggleMaximize;
                h.hover(in.deco, c);
                wait(100);
                h.press(in.deco, c);
                wait(750);
                h.check(accel.count == 1, QStringLiteral("hold 600 ms invokes the shortcut (%1 calls)").arg(accel.count));
                h.release(in.deco, c);
                wait(100);
                h.check(in.state->toggleMaximize == before, QStringLiteral("release after the hold does not toggle maximize"));
                // a quick click still maximizes, and does not fire
                accel.count = 0;
                h.press(in.deco, c);
                wait(80);
                h.release(in.deco, c);
                wait(100);
                h.check(in.state->toggleMaximize == before + 1 && accel.count == 0, QStringLiteral("a click maximizes without the flyout"));
                h.leave(in.deco);
                h.destroy(in);
            }
            // inactive window: no trigger
            {
                auto st = base(scale);
                st->active = false;
                auto inactive = h.create(std::move(st));
                if (inactive.deco) {
                    accel.count = 0;
                    h.hover(inactive.deco, h.buttonCenter(inactive.deco, DecorationButtonType::Maximize));
                    wait(800);
                    h.check(accel.count == 0, QStringLiteral("inactive window: no trigger"));
                    h.destroy(inactive);
                }
            }
            // The script disabled: no flyout at all, so hold and release maximize as usual.
            for (int hoverKey : {1, 0, -1}) {
                writeConfig(QStringLiteral("RightGlyphs"), hoverKey, false);
                wait(5);
                auto off = h.create(base(scale));
                if (off.deco) {
                    const QPointF c = h.buttonCenter(off.deco, DecorationButtonType::Maximize);
                    accel.count = 0;
                    h.hover(off.deco, c);
                    h.press(off.deco, c);
                    wait(800);
                    h.release(off.deco, c);
                    wait(100);
                    h.check(accel.count == 0 && off.state->toggleMaximize == 1 && !off.state->toolTip.contains(QLatin1String("hold")),
                            QStringLiteral("script off (SnapLayoutsOnHover=%1): hold does nothing special, release maximizes, plain tooltip '%2'")
                                .arg(hoverKey)
                                .arg(off.state->toolTip));
                    h.destroy(off);
                }
            }
            // Contract default (owner decision 4, hold): SnapLayoutsOnHover absent or false.
            for (int hoverKey : {-1, 0}) {
                writeConfig(QStringLiteral("RightGlyphs"), hoverKey, true);
                wait(5);
                auto hold = h.create(base(scale));
                if (hold.deco) {
                    const QString label = hoverKey < 0 ? QStringLiteral("default (key absent)") : QStringLiteral("SnapLayoutsOnHover=false");
                    const QPointF c = h.buttonCenter(hold.deco, DecorationButtonType::Maximize);
                    accel.count = 0;
                    h.hover(hold.deco, c);
                    wait(900);
                    h.check(accel.count == 0, QStringLiteral("%1: resting 900 ms on maximize opens nothing").arg(label));
                    h.check(hold.state->toolTip == QStringLiteral("Maximize \u00b7 hold for snap layouts"),
                            QStringLiteral("%1: tooltip '%2'").arg(label, hold.state->toolTip));
                    h.press(hold.deco, c);
                    wait(80);
                    h.release(hold.deco, c);
                    wait(100);
                    h.check(hold.state->toggleMaximize == 1 && accel.count == 0, QStringLiteral("%1: after the rest, the first click maximizes").arg(label));
                    h.press(hold.deco, c);
                    wait(750);
                    h.check(accel.count == 1, QStringLiteral("%1: holding 600 ms opens the snap layouts (%2 calls)").arg(label).arg(accel.count));
                    h.release(hold.deco, c);
                    wait(100);
                    h.check(hold.state->toggleMaximize == 1, QStringLiteral("%1: the release after the hold does not toggle maximize").arg(label));
                    h.leave(hold.deco);
                    h.destroy(hold);
                }
            }
            // A press that slides off maximize cancels its click, and the hold with it (review).
            {
                writeConfig(QStringLiteral("RightGlyphs"), -1, true);
                wait(5);
                auto slide = h.create(base(scale));
                if (slide.deco) {
                    const QPointF c = h.buttonCenter(slide.deco, DecorationButtonType::Maximize);
                    const QPointF away(slide.deco->size().width() / 2, c.y());
                    accel.count = 0;
                    h.hover(slide.deco, c);
                    h.press(slide.deco, c);
                    wait(100);
                    h.hover(slide.deco, away);
                    wait(750);
                    h.check(accel.count == 0,
                            QStringLiteral("hold: a press that slides off maximize does not open the snap layouts (%1 calls)").arg(accel.count));
                    h.release(slide.deco, away);
                    wait(100);
                    h.check(slide.state->toggleMaximize == 0, QStringLiteral("hold: the release off the button does not maximize"));
                    h.hover(slide.deco, c);
                    h.press(slide.deco, c);
                    wait(750);
                    h.check(accel.count == 1, QStringLiteral("hold: the next hold on maximize still opens the snap layouts"));
                    h.release(slide.deco, c);
                    wait(100);
                    h.leave(slide.deco);
                    h.destroy(slide);
                }
            }
            // reconfigure switches the style live
            writeConfig(QStringLiteral("RightGlyphs"), true, true);
            wait(5);
            auto live = h.create(base(scale));
            if (live.deco) {
                writeConfig(QStringLiteral("LeftCircles"), true, true);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                wait(50);
                const QPointF close = h.buttonCenter(live.deco, DecorationButtonType::Close);
                h.check(close.x() < 40, QStringLiteral("reconfigure: LeftCircles moves close to the left (x %1)").arg(close.x()));
                writeConfig(QStringLiteral("RightGlyphs"), true, true);
                wait(5);
                Q_EMIT h.settings->reconfigured();
                wait(50);
                h.check(h.buttonCenter(live.deco, DecorationButtonType::Close).x() > live.deco->size().width() - 40,
                        QStringLiteral("reconfigure: back to RightGlyphs"));
                h.destroy(live);
            }
        }

        // Short screens (ADAPTIVE.md 5.12): 40 px title bars under 800 logical px, following the
        // output's geometry (rotation to portrait gives 50 again).
        {
            writeConfig(QStringLiteral("RightGlyphs"), -1, true);
            wait(5);
            FakeOutput screen;
            screen.rect = QRect(0, 0, 1366, 768);
            const qreal tol = 1.0 / scale + 0.01;
            auto in = h.create(base(scale), false, QRectF(), &screen);
            if (in.deco) {
                h.check(std::abs(in.deco->borderTop() - 40) <= tol, QStringLiteral("1366x768 screen: title bar %1 (40)").arg(in.deco->borderTop()));
                h.check(std::abs((in.deco->size().width() - h.buttonCenter(in.deco, DecorationButtonType::Maximize).x()) - 58) <= 0.01,
                        QStringLiteral("1366x768 screen: maximize centre still 58 px from the right"));
                h.render(in.deco, QStringLiteral("23-short-screen"), scale, h.frame);
                screen.setGeometry(QRect(0, 0, 768, 1366));
                wait(10);
                h.check(std::abs(in.deco->borderTop() - 50) <= tol, QStringLiteral("rotated to 768x1366: title bar %1 (50)").arg(in.deco->borderTop()));
                screen.setGeometry(QRect(0, 0, 1280, 799));
                wait(10);
                h.check(std::abs(in.deco->borderTop() - 40) <= tol, QStringLiteral("1280x799: title bar %1 (40)").arg(in.deco->borderTop()));
                screen.setGeometry(QRect(0, 0, 1440, 900));
                wait(10);
                h.check(std::abs(in.deco->borderTop() - 50) <= tol, QStringLiteral("1440x900: title bar %1 (50)").arg(in.deco->borderTop()));
                h.destroy(in);
            }
            screen.rect = QRect(0, 0, 1366, 768);
            auto tool = h.create(base(scale), true, QRectF(), &screen);
            if (tool.deco) {
                h.check(std::abs(tool.deco->borderTop() - 32) <= tol, QStringLiteral("1366x768 screen: tool window keeps %1 (32)").arg(tool.deco->borderTop()));
                h.destroy(tool);
            }
        }

        // Tablet mode (TABLET.md 4.9): touch title bars while KWin reports tablet mode, live.
        if (tabletDbus && dbus) {
            const qreal tol = 1.0 / scale + 0.01;
            writeConfig(QStringLiteral("RightGlyphs"), 1, true); // hover on: tablet mode must still ignore it
            wait(5);
            auto in = h.create(base(scale));
            if (in.deco) {
                h.check(std::abs(in.deco->borderTop() - 50) <= tol, QStringLiteral("laptop: title bar %1 (50)").arg(in.deco->borderTop()));
                fakeTablet.set(true);
                wait(200);
                const qreal w = in.deco->size().width();
                h.check(std::abs(in.deco->borderTop() - 52) <= tol, QStringLiteral("tablet: title bar %1 (52)").arg(in.deco->borderTop()));
                h.check(h.smallestHit(in.deco, false) >= 44 - 0.01 && h.smallestHit(in.deco, true) >= 44 - 0.01,
                        QStringLiteral("tablet: every hit area at least 44 x 44 (smallest %1 x %2)")
                            .arg(h.smallestHit(in.deco, false))
                            .arg(h.smallestHit(in.deco, true)));
                h.check(std::abs((w - h.buttonCenter(in.deco, DecorationButtonType::Close).x()) - 26) <= 0.01
                            && std::abs((w - h.buttonCenter(in.deco, DecorationButtonType::Maximize).x()) - 70) <= 0.01,
                        QStringLiteral("tablet: close centre %1, maximize centre %2 px from the right (26, 70)")
                            .arg(w - h.buttonCenter(in.deco, DecorationButtonType::Close).x())
                            .arg(w - h.buttonCenter(in.deco, DecorationButtonType::Maximize).x()));
                h.render(in.deco, QStringLiteral("21-tablet"), scale, h.frame);
                const QPointF c = h.buttonCenter(in.deco, DecorationButtonType::Maximize);
                accel.count = 0;
                h.hover(in.deco, c);
                wait(900);
                h.check(accel.count == 0, QStringLiteral("tablet: resting on maximize opens nothing even with SnapLayoutsOnHover=true"));
                h.render(in.deco, QStringLiteral("22-tablet-hover-maximize"), scale, h.frame);
                const int toggles = in.state->toggleMaximize;
                h.press(in.deco, c);
                wait(750);
                h.check(accel.count == 1, QStringLiteral("tablet: holding 600 ms (touch long press) opens the snap layouts"));
                h.release(in.deco, c);
                wait(100);
                h.check(in.state->toggleMaximize == toggles, QStringLiteral("tablet: no maximize after the hold"));
                h.press(in.deco, c);
                wait(80);
                h.release(in.deco, c);
                wait(100);
                h.check(in.state->toggleMaximize == toggles + 1, QStringLiteral("tablet: a tap maximizes"));
                h.leave(in.deco);
                fakeTablet.set(false);
                wait(200);
                const qreal closeHit = h.hitOf(in.deco, DecorationButtonType::Close).width();
                h.check(std::abs(in.deco->borderTop() - 50) <= tol && std::abs(closeHit - 34) <= 0.01,
                        QStringLiteral("back to laptop: title bar %1, close hit width %2 (50, 34)").arg(in.deco->borderTop()).arg(closeHit));
                h.destroy(in);
            }
            fakeTablet.set(true);
            wait(50);
#ifdef PFDECO_HAVE_STYLES
            {
                auto shadowOnly = h.create(base(scale), false, QRectF(), nullptr, true);
                if (shadowOnly.deco) {
                    h.check(shadowOnly.deco->borderTop() == 0 && shadowOnly.deco->findChildren<DecorationButton *>().isEmpty(),
                            QStringLiteral("tablet: a shadow-only decoration has no title bar (%1) and no buttons").arg(shadowOnly.deco->borderTop()));
                    h.destroy(shadowOnly);
                }
            }
#endif
            // maximized, tool window, short screen: 44 px bars
            {
                auto st = base(scale);
                st->maximized = true;
                auto mx = h.create(std::move(st));
                if (mx.deco) {
                    h.check(std::abs(mx.deco->borderTop() - 44) <= tol && h.smallestHit(mx.deco, true) >= 44 - 0.01,
                            QStringLiteral("tablet maximized: title bar %1 (44), hit height %2").arg(mx.deco->borderTop()).arg(h.smallestHit(mx.deco, true)));
                    h.destroy(mx);
                }
                auto tool = h.create(base(scale), true);
                if (tool.deco) {
                    h.check(
                        std::abs(tool.deco->borderTop() - 44) <= tol && h.smallestHit(tool.deco, false) >= 44 - 0.01,
                        QStringLiteral("tablet tool window: title bar %1 (44), hit width %2").arg(tool.deco->borderTop()).arg(h.smallestHit(tool.deco, false)));
                    h.destroy(tool);
                }
                FakeOutput screen;
                screen.rect = QRect(0, 0, 1366, 768);
                auto shortScreen = h.create(base(scale), false, QRectF(), &screen);
                if (shortScreen.deco) {
                    h.check(std::abs(shortScreen.deco->borderTop() - 44) <= tol,
                            QStringLiteral("tablet on a 1366x768 screen: title bar %1 (44)").arg(shortScreen.deco->borderTop()));
                    h.destroy(shortScreen);
                }
            }
            // Every KWin button with the app icon next to another button (review): no two hit
            // areas overlap (KDecoration gives a press to the first hovered button), each >= 44.
            {
                s_left = {DecorationButtonType::Menu, DecorationButtonType::OnAllDesktops};
                s_right = {DecorationButtonType::ContextHelp,
                           DecorationButtonType::KeepAbove,
                           DecorationButtonType::KeepBelow,
                           DecorationButtonType::Minimize,
                           DecorationButtonType::Maximize,
                           DecorationButtonType::Menu,
                           DecorationButtonType::Close};
                writeConfig(QStringLiteral("RightGlyphs"), -1, true);
                wait(5);
                auto st = base(scale);
                st->contextHelp = true;
                st->width = 900;
                auto many = h.create(std::move(st));
                if (many.deco) {
                    QList<QRectF> hits;
                    for (auto *b : h.visibleButtons(many.deco)) {
                        hits << b->geometry();
                    }
                    std::sort(hits.begin(), hits.end(), [](const QRectF &a, const QRectF &b) {
                        return a.left() < b.left();
                    });
                    qreal overlap = 0;
                    for (int i = 1; i < hits.size(); ++i) {
                        overlap = std::max(overlap, hits[i - 1].right() - hits[i].left());
                    }
                    h.check(hits.size() == 9 && overlap <= 1e-6 && h.smallestHit(many.deco, false) >= 44 - 0.01,
                            QStringLiteral("tablet, app icon next to other buttons on both sides: %1 hit areas, largest overlap %2, smallest width %3")
                                .arg(hits.size())
                                .arg(overlap)
                                .arg(h.smallestHit(many.deco, false)));
                    h.render(many.deco, QStringLiteral("26-tablet-many-buttons"), scale, h.frame);
                    h.destroy(many);
                }
                s_left = {DecorationButtonType::Menu};
                s_right = {DecorationButtonType::Minimize, DecorationButtonType::Maximize, DecorationButtonType::Close};
            }
            // LeftCircles: 36 px circles with glyphs, hit areas 44
            writeConfig(QStringLiteral("LeftCircles"), -1, true);
            wait(5);
            auto left = h.create(base(scale));
            if (left.deco) {
                h.check(
                    h.smallestHit(left.deco, false) >= 44 - 0.01 && h.smallestHit(left.deco, true) >= 44 - 0.01,
                    QStringLiteral("tablet LeftCircles: smallest hit area %1 x %2").arg(h.smallestHit(left.deco, false)).arg(h.smallestHit(left.deco, true)));
                h.render(left.deco, QStringLiteral("24-tablet-left"), scale, h.frame);
                h.destroy(left);
            }
            // ShowOnHover: always visible in tablet mode (the close circle is red without hover)
            writeConfig(QStringLiteral("ShowOnHover"), -1, true);
            wait(5);
            auto soh = h.create(base(scale));
            if (soh.deco) {
                // below the glyph, inside the circle (36 px in tablet mode)
                const QPointF close = h.buttonCenter(soh.deco, DecorationButtonType::Close) + QPointF(0, 10);
                wait(50);
                const QImage tabletImage = h.paintTitle(soh.deco);
                const QColor tabletColor = tabletImage.pixelColor(close.toPoint());
                h.render(soh.deco, QStringLiteral("25-tablet-showonhover"), scale, h.frame);
                fakeTablet.set(false);
                wait(300);
                const QImage laptopImage = h.paintTitle(soh.deco);
                const QColor laptopColor = laptopImage.pixelColor(close.toPoint());
                const QColor bar = laptopImage.pixelColor(QPoint(300, 10));
                auto near = [](const QColor &a, const QColor &b) {
                    return std::abs(a.red() - b.red()) <= 3 && std::abs(a.green() - b.green()) <= 3 && std::abs(a.blue() - b.blue()) <= 3;
                };
                h.check(near(tabletColor, QColor(217, 67, 75)) && near(laptopColor, bar),
                        QStringLiteral("ShowOnHover: close visible in tablet mode (%1), hidden away from the pointer in laptop mode (%2, bar %3)")
                            .arg(tabletColor.name(), laptopColor.name(), bar.name()));
                h.destroy(soh);
            }
            fakeTablet.set(false);
            wait(50);
        }
    }

    // Always-on-Top highlight border across fractional scales (including 1.325) and scheme changes
    // (Dark / Light / High Contrast).
    {
        writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1);
        wait(5);
        for (const qreal s : {1.0, 1.25, 1.325, 4.0 / 3.0, 1.5, 1.75, 2.0}) {
            auto in = h.create(base(s));
            if (!in.deco) {
                continue;
            }
            const QMarginsF normalBorders = in.deco->borders();
            const BorderOutline normalOutline = in.deco->borderOutline();
            in.window->setKeepAbove(true);
            const BorderOutline pinOutline = in.deco->borderOutline();
            const qreal devicePx = 1.0 / s;
            const qreal expected = std::max(std::round(2.0 * s) / s, 2.0 * devicePx);
            const qreal dpx = pinOutline.thickness() * s;
            h.check(!pinOutline.isNull() && std::abs(pinOutline.thickness() - expected) < 1e-6 && std::abs(dpx - std::round(dpx)) < 1e-4
                        && pinOutline.thickness() >= 2.0 * devicePx - 1e-6 && pinOutline.thickness() > normalOutline.thickness() + 1e-6
                        && in.deco->borders() == normalBorders,
                    QStringLiteral("keep-above scale %1: thickness %2 (%3 dpx) > normal %4, borders unchanged")
                        .arg(s)
                        .arg(pinOutline.thickness(), 0, 'f', 4)
                        .arg(dpx, 0, 'f', 2)
                        .arg(normalOutline.thickness(), 0, 'f', 4));
            h.destroy(in);
        }

        if (h.otherScheme) {
            auto st = base(1);
            st->keepAbove = true;
            auto in = h.create(std::move(st));
            if (in.deco) {
                const QColor before = in.deco->borderOutline().color();
                in.state->scheme = h.otherScheme;
                Q_EMIT in.window->w()->paletteChanged(in.window->palette());
                const QColor after = in.deco->borderOutline().color();
                const QColor otherAccent = KColorScheme::createApplicationPalette(h.otherScheme).color(QPalette::Active, QPalette::Highlight);
                h.check(after.isValid() && after.alpha() >= 235 && after.rgb() == otherAccent.rgb(),
                        QStringLiteral("keep-above paletteChanged: %1 -> %2 (fallback accent %3)")
                            .arg(before.name(QColor::HexArgb), after.name(QColor::HexArgb), otherAccent.name()));
                h.destroy(in);
            }
        }

        const QString hcPath = QFileInfo(parser.value(QStringLiteral("scheme"))).dir().filePath(QStringLiteral("PlasmaFusionHighContrast.colors"));
        if (QFileInfo::exists(hcPath)) {
            const KSharedConfig::Ptr hcScheme = KSharedConfig::openConfig(hcPath, KConfig::SimpleConfig);
            const QVariant prevSchemeProp = qApp->property("KDE_COLOR_SCHEME_PATH");
            qApp->setProperty("KDE_COLOR_SCHEME_PATH", hcPath);
            auto st = base(1);
            st->keepAbove = true;
            auto in = h.create(std::move(st));
            if (in.deco) {
                in.state->scheme = hcScheme;
                Q_EMIT in.window->w()->paletteChanged(in.window->palette());
                const QColor activeColor = in.deco->borderOutline().color();
                in.state->active = false;
                Q_EMIT in.window->w()->activeChanged(false);
                const QColor inactiveColor = in.deco->borderOutline().color();
                const QColor hcFocus = KColorScheme(QPalette::Active, KColorScheme::Window, hcScheme).decoration(KColorScheme::FocusColor).color();
                h.check(activeColor.rgb() == hcFocus.rgb() && activeColor.alpha() >= 245 && inactiveColor.rgb() == hcFocus.rgb()
                            && inactiveColor.alpha() < activeColor.alpha() && inactiveColor.alpha() >= 200,
                        QStringLiteral("keep-above High Contrast: active %1, inactive %2 (expected RGB %3)")
                            .arg(activeColor.name(QColor::HexArgb), inactiveColor.name(QColor::HexArgb), hcFocus.name()));
                h.destroy(in);
            }
            qApp->setProperty("KDE_COLOR_SCHEME_PATH", prevSchemeProp);
        }
    }

    // Active-window highlight border across fractional scales (including 1.325) and scheme changes
    // (Dark / Light / High Contrast).
    {
        writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, 1);
        wait(5);
        for (const qreal s : {1.0, 1.25, 1.325, 4.0 / 3.0, 1.5, 1.75, 2.0}) {
            auto in = h.create(base(s));
            if (!in.deco) {
                continue;
            }
            const QMarginsF activeBorders = in.deco->borders();
            const BorderOutline activeOutline = in.deco->borderOutline();
            const qreal devicePx = 1.0 / s;
            const qreal expected = std::max(std::round(2.0 * s) / s, 2.0 * devicePx);
            const qreal dpx = activeOutline.thickness() * s;
            in.state->active = false;
            Q_EMIT in.window->w()->activeChanged(false);
            const BorderOutline inactiveOutline = in.deco->borderOutline();
            h.check(!activeOutline.isNull() && std::abs(activeOutline.thickness() - expected) < 1e-6 && std::abs(dpx - std::round(dpx)) < 1e-4
                        && activeOutline.thickness() >= 2.0 * devicePx - 1e-6 && activeOutline.thickness() > inactiveOutline.thickness() + 1e-6
                        && in.deco->borders() == activeBorders,
                    QStringLiteral("active-border scale %1: thickness %2 (%3 dpx) > inactive %4, borders unchanged")
                        .arg(s)
                        .arg(activeOutline.thickness(), 0, 'f', 4)
                        .arg(dpx, 0, 'f', 2)
                        .arg(inactiveOutline.thickness(), 0, 'f', 4));
            h.destroy(in);
        }

        if (h.otherScheme) {
            auto in = h.create(base(1));
            if (in.deco) {
                const QColor before = in.deco->borderOutline().color();
                in.state->scheme = h.otherScheme;
                Q_EMIT in.window->w()->paletteChanged(in.window->palette());
                const QColor after = in.deco->borderOutline().color();
                const QColor otherAccent = KColorScheme::createApplicationPalette(h.otherScheme).color(QPalette::Active, QPalette::Highlight);
                h.check(after.isValid() && after.alpha() >= 200 && after.rgb() == otherAccent.rgb(),
                        QStringLiteral("active-border paletteChanged: %1 -> %2 (expected accent %3)")
                            .arg(before.name(QColor::HexArgb), after.name(QColor::HexArgb), otherAccent.name()));
                h.destroy(in);
            }
        }

        const QString hcPath = QFileInfo(parser.value(QStringLiteral("scheme"))).dir().filePath(QStringLiteral("PlasmaFusionHighContrast.colors"));
        if (QFileInfo::exists(hcPath)) {
            const KSharedConfig::Ptr hcScheme = KSharedConfig::openConfig(hcPath, KConfig::SimpleConfig);
            const QVariant prevSchemeProp = qApp->property("KDE_COLOR_SCHEME_PATH");
            qApp->setProperty("KDE_COLOR_SCHEME_PATH", hcPath);
            auto in = h.create(base(1));
            if (in.deco) {
                in.state->scheme = hcScheme;
                Q_EMIT in.window->w()->paletteChanged(in.window->palette());
                const QColor activeColor = in.deco->borderOutline().color();
                const QColor hcAccent = KColorScheme::createApplicationPalette(hcScheme).color(QPalette::Active, QPalette::Highlight);
                in.window->setKeepAbove(true);
                const QColor keepAboveColor = in.deco->borderOutline().color();
                const QColor hcFocus = KColorScheme(QPalette::Active, KColorScheme::Window, hcScheme).decoration(KColorScheme::FocusColor).color();
                h.check(activeColor.rgb() == hcAccent.rgb() && activeColor.alpha() == 255 && keepAboveColor.rgb() == hcFocus.rgb()
                            && keepAboveColor.rgb() != activeColor.rgb(),
                        QStringLiteral("active-border High Contrast: active %1 (accent %2), keep-above %3 (focus %4)")
                            .arg(activeColor.name(QColor::HexArgb), hcAccent.name(), keepAboveColor.name(QColor::HexArgb), hcFocus.name()));
                h.destroy(in);
            }
            qApp->setProperty("KDE_COLOR_SCHEME_PATH", prevSchemeProp);
        }
        writeConfig(QStringLiteral("RightGlyphs"), -1, true, -1, -1);
        wait(5);
    }

    // Motion curve and AnimationDurationFactor=0 checks, plus default SemiBold (600) title font check
    // and direct ShadowParams::key() / renderShadow() dual-layer unit checks.
    {
        PlasmaFusion::ShadowParams single;
        single.opacity = 0.48;
        single.blur = 46;
        single.dy = 20;

        PlasmaFusion::ShadowParams dual = single;
        dual.contactBlur = 11;
        dual.contactDy = 4;
        dual.contactOpacity = 0.34;

        PlasmaFusion::ShadowParams dualAltBlur = dual;
        dualAltBlur.contactBlur = 12;

        PlasmaFusion::ShadowParams dualAltDy = dual;
        dualAltDy.contactDy = 6;

        PlasmaFusion::ShadowParams dualAltOpacity = dual;
        dualAltOpacity.contactOpacity = 0.18;

        PlasmaFusion::ShadowParams inactive = single;
        inactive.opacity = 0.26;
        inactive.blur = 28;
        inactive.dy = 10;

        h.check(single.key() != dual.key() && dual.key() != dualAltBlur.key() && dual.key() != dualAltDy.key() && dual.key() != dualAltOpacity.key()
                    && dual.key() != inactive.key() && single.key() != inactive.key(),
                QStringLiteral("ShadowParams::key() distinguishes single vs dual, contactBlur/Dy/Opacity, and active vs inactive"));

        const PlasmaFusion::ShadowImage singleImg = PlasmaFusion::renderShadow(single);
        const PlasmaFusion::ShadowImage dualImg = PlasmaFusion::renderShadow(dual);
        const int sCol = int(singleImg.innerRect.x());
        const int dCol = int(dualImg.innerRect.x());
        const int sContactRow = int(singleImg.image.height() - singleImg.padding.bottom()) + 2;
        const int dContactRow = int(dualImg.image.height() - dualImg.padding.bottom()) + 2;
        const int sAlpha = qAlpha(singleImg.image.pixel(sCol, sContactRow));
        const int dAlpha = qAlpha(dualImg.image.pixel(dCol, dContactRow));
        h.check(dAlpha > sAlpha + 20,
                QStringLiteral("renderShadow dual-layer renders stronger contact band beneath window (%1 vs single %2)").arg(dAlpha).arg(sAlpha));
    }

    {
        if (!parser.isSet(QStringLiteral("font"))) {
            h.check(s_font.weight() == QFont::DemiBold, QStringLiteral("default title font weight is SemiBold (600), got %1").arg(int(s_font.weight())));
        }
        writeConfig(QStringLiteral("RightGlyphs"), -1, true);
        wait(5);
        auto in = h.create(base(1));
        if (in.deco) {
            const qreal outCubicAt25 = QEasingCurve(QEasingCurve::OutCubic).valueForProgress(0.25);
            const auto anims = in.deco->findChildren<QVariantAnimation *>();
            bool allBezier = anims.size() >= 5;
            qreal worstProgress = 1.0;
            for (const QVariantAnimation *anim : anims) {
                const QEasingCurve curve = anim->easingCurve();
                const qreal at25 = curve.valueForProgress(0.25);
                worstProgress = std::min(worstProgress, at25);
                if (curve.type() != QEasingCurve::BezierSpline || at25 <= 0.65 || at25 <= outCubicAt25) {
                    allBezier = false;
                }
            }
            h.check(allBezier,
                    QStringLiteral("all %1 Decoration and Button animations use calibrated Bezier curve (t=0.25 -> %2 > 0.65 > OutCubic %3)")
                        .arg(anims.size())
                        .arg(worstProgress, 0, 'f', 4)
                        .arg(outCubicAt25, 0, 'f', 4));

            // AnimationDurationFactor=0: active/inactive and button hover/press must snap with zero running animations.
            {
                KConfig globals(QStringLiteral("kdeglobals"), KConfig::NoGlobals);
                KConfigGroup kde(&globals, QStringLiteral("KDE"));
                kde.writeEntry("AnimationDurationFactor", 0.0);
                globals.sync();
            }
            wait(5);
            Q_EMIT h.settings->reconfigured();
            wait(5);
            in.state->active = false;
            Q_EMIT in.window->w()->activeChanged(false);
            bool anyRunning = false;
            for (const QVariantAnimation *anim : anims) {
                if (anim->state() == QAbstractAnimation::Running) {
                    anyRunning = true;
                }
            }
            const QImage snappedImg = h.paintTitle(in.deco, 1);
            const QColor expectedInactive = KColorScheme(QPalette::Inactive, KColorScheme::Header, h.scheme).background().color();
            const QColor gotSnap = snappedImg.pixelColor(325, 5);
            const QColor gotSnapTop = snappedImg.pixelColor(325, 0);
            h.check(!anyRunning && std::abs(gotSnap.red() - expectedInactive.red()) <= 1 && std::abs(gotSnap.blue() - expectedInactive.blue()) <= 1
                        && std::abs(gotSnapTop.red() - gotSnap.red()) <= 1,
                    QStringLiteral("AnimationDurationFactor=0 snaps active->inactive immediately (running=%1, got=%2, expected=%3)")
                        .arg(anyRunning)
                        .arg(gotSnap.name(), expectedInactive.name()));

            const QPointF maxC = h.buttonCenter(in.deco, DecorationButtonType::Maximize);
            h.hover(in.deco, maxC);
            bool buttonRunning = false;
            for (const QVariantAnimation *anim : anims) {
                if (anim->state() == QAbstractAnimation::Running) {
                    buttonRunning = true;
                }
            }
            const QImage btnSnapImg = h.paintTitle(in.deco, 1);
            const QColor gotMax = btnSnapImg.pixelColor(int(std::round(maxC.x())), int(std::round(maxC.y() + 8)));
            const QColor accent = in.window->palette().color(QPalette::Active, QPalette::Highlight);
            h.check(!buttonRunning && std::abs(gotMax.blue() - accent.blue()) <= 25 && gotMax.blue() > gotMax.red() + 40,
                    QStringLiteral("AnimationDurationFactor=0 snaps button hover immediately (running=%1, color=%2, accent=%3)")
                        .arg(buttonRunning)
                        .arg(gotMax.name(), accent.name()));

            {
                KConfig globals(QStringLiteral("kdeglobals"), KConfig::NoGlobals);
                KConfigGroup kde(&globals, QStringLiteral("KDE"));
                kde.deleteEntry("AnimationDurationFactor");
                globals.sync();
            }
            wait(5);
            Q_EMIT h.settings->reconfigured();
            h.destroy(in);
        }
    }

    // Offscreen SVG/asset export (kde-gtk-config's DummyDecorationBridge::paintButton):
    // standalone buttons created via the plugin factory are painted directly without hovering
    // the parent Decoration. Under ShowOnHover, live windows must still hide buttons until
    // hovered, while standalone factory buttons must paint visible normal, backdrop, hover, and
    // press-only ("active") states. Under LeftCircles, standalone hover and press-only states
    // must show the coloured circle and glyph.
    {
        auto countVisible = [](const QImage &img) {
            int visible = 0;
            for (int y = 0; y < img.height(); ++y) {
                const auto *line = reinterpret_cast<const QRgb *>(img.constScanLine(y));
                for (int x = 0; x < img.width(); ++x) {
                    if (qAlpha(line[x]) > 10) {
                        ++visible;
                    }
                }
            }
            return visible;
        };
        auto renderStandalone = [&h](Decoration *deco, WindowState *st, MockWindow *mw, DecorationButtonType type, bool active, bool hover, bool press) {
            std::unique_ptr<DecorationButton> btn(
                h.factory->create<DecorationButton>(deco, QVariantList{QVariant::fromValue(type), QVariant::fromValue(deco)}));
            QImage img(50, 50, QImage::Format_ARGB32_Premultiplied);
            img.fill(Qt::transparent);
            if (!btn) {
                return img;
            }
            const QRectF geom(0, 0, 50, 50);
            btn->setGeometry(geom);
            if (st->active != active) {
                st->active = active;
                Q_EMIT mw->w()->activeChanged(active);
            }
            if (hover) {
                QHoverEvent ev(QEvent::HoverEnter, geom.center(), geom.center(), geom.center() - QPointF(1, 1));
                QCoreApplication::sendEvent(btn.get(), &ev);
            }
            if (press) {
                QMouseEvent ev(QEvent::MouseButtonPress, geom.center(), geom.center(), Qt::LeftButton, Qt::LeftButton, Qt::NoModifier);
                QCoreApplication::sendEvent(btn.get(), &ev);
            }
            QPainter p(&img);
            btn->paint(&p, geom);
            return img;
        };

        {
            KConfig globals(QStringLiteral("kdeglobals"), KConfig::NoGlobals);
            KConfigGroup kde(&globals, QStringLiteral("KDE"));
            kde.writeEntry("AnimationDurationFactor", 1.0);
            globals.sync();
        }
        writeConfig(QStringLiteral("ShowOnHover"), -1, true);
        wait(5);
        auto soh = h.create(base(1));
        if (soh.deco) {
            // Live Decoration::paint() still hides buttons away from the pointer in laptop mode.
            const QImage titleImg = h.paintTitle(soh.deco, 1);
            const QPoint closePt = (h.buttonCenter(soh.deco, DecorationButtonType::Close) + QPointF(0, 8)).toPoint();
            const QColor liveClose = titleImg.pixelColor(closePt);
            const QColor barColor = titleImg.pixelColor(QPoint(300, 10));
            h.check(std::abs(liveClose.red() - barColor.red()) <= 3 && std::abs(liveClose.green() - barColor.green()) <= 3
                        && std::abs(liveClose.blue() - barColor.blue()) <= 3,
                    QStringLiteral("ShowOnHover live titlebar still hides unhovered buttons (%1 vs bar %2)").arg(liveClose.name(), barColor.name()));

            const QImage closeNorm = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Close, true, false, false);
            const QImage minNorm = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Minimize, true, false, false);
            const QImage maxNorm = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Maximize, true, false, false);
            const QImage closeBackdrop = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Close, false, false, false);
            const QImage maxHover = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Maximize, true, true, false);
            const QImage maxActive = renderStandalone(soh.deco, soh.state.get(), soh.window, DecorationButtonType::Maximize, true, false, true);

            const QColor closeFill = closeNorm.pixelColor(25, 36);
            const QColor maxHoverFill = maxHover.pixelColor(25, 36);
            const QColor maxActiveFill = maxActive.pixelColor(25, 36);
            const int hoverSum = maxHoverFill.red() + maxHoverFill.green() + maxHoverFill.blue();
            const int activeSum = maxActiveFill.red() + maxActiveFill.green() + maxActiveFill.blue();
            h.check(countVisible(closeNorm) > 200 && countVisible(minNorm) > 200 && countVisible(maxNorm) > 200 && countVisible(closeBackdrop) > 200,
                    QStringLiteral("ShowOnHover offscreen standalone buttons paint visible assets (close=%1 min=%2 max=%3 backdrop=%4)")
                        .arg(countVisible(closeNorm))
                        .arg(countVisible(minNorm))
                        .arg(countVisible(maxNorm))
                        .arg(countVisible(closeBackdrop)));
            h.check(closeFill.alpha() > 200 && closeFill.red() > 180 && closeFill.red() > closeFill.blue() + 80,
                    QStringLiteral("ShowOnHover offscreen close-normal paints red circle (%1)").arg(closeFill.name(QColor::HexArgb)));
            h.check(maxHoverFill.alpha() > 200 && maxHoverFill.blue() > maxHoverFill.red() + 40,
                    QStringLiteral("ShowOnHover offscreen maximize-hover paints accent fill (%1)").arg(maxHoverFill.name(QColor::HexArgb)));
            h.check(maxActiveFill.alpha() > 200 && maxActiveFill.blue() > maxActiveFill.red() + 30 && activeSum < hoverSum - 20,
                    QStringLiteral("ShowOnHover offscreen maximize-active (press-only) paints darkened accent fill (%1 < hover %2)")
                        .arg(maxActiveFill.name(QColor::HexArgb), maxHoverFill.name(QColor::HexArgb)));
            h.destroy(soh);
        }

        writeConfig(QStringLiteral("LeftCircles"), -1, true);
        wait(5);
        auto lc = h.create(base(1));
        if (lc.deco) {
            const QImage dotNorm = renderStandalone(lc.deco, lc.state.get(), lc.window, DecorationButtonType::Close, true, false, false);
            const QImage dotHover = renderStandalone(lc.deco, lc.state.get(), lc.window, DecorationButtonType::Close, true, true, false);
            const QImage dotActive = renderStandalone(lc.deco, lc.state.get(), lc.window, DecorationButtonType::Close, true, false, true);
            const QColor dNorm = dotNorm.pixelColor(25, 29);
            const QColor dHover = dotHover.pixelColor(25, 29);
            const QColor dActive = dotActive.pixelColor(25, 29);
            h.check(countVisible(dotNorm) > 80 && std::abs(dNorm.red() - dNorm.blue()) < 60,
                    QStringLiteral("LeftCircles offscreen close-normal paints neutral dot (%1, px=%2)")
                        .arg(dNorm.name(QColor::HexArgb))
                        .arg(countVisible(dotNorm)));
            h.check(dHover.alpha() > 200 && dHover.red() > 180 && dHover.red() > dHover.blue() + 80,
                    QStringLiteral("LeftCircles offscreen close-hover paints red circle (%1)").arg(dHover.name(QColor::HexArgb)));
            h.check(dActive.alpha() > 200 && dActive.red() > 120 && dActive.red() > dActive.blue() + 50 && dActive.red() < dHover.red() - 15,
                    QStringLiteral("LeftCircles offscreen close-active paints darkened red circle (%1 < hover %2)")
                        .arg(dActive.name(QColor::HexArgb), dHover.name(QColor::HexArgb)));
            h.destroy(lc);
        }

        {
            KConfig globals(QStringLiteral("kdeglobals"), KConfig::NoGlobals);
            KConfigGroup kde(&globals, QStringLiteral("KDE"));
            kde.deleteEntry("AnimationDurationFactor");
            globals.sync();
        }
        wait(5);
    }

    // HiDPI pixel precision: Minimize glyph crispness at 1.5x (1 dpx), 1.75x (2 dpx), 2.0x (2 dpx),
    // painter-DPR awareness (1.0x window painted onto a 2.0x device), and 2.0x button glint matching hairline.
    {
        writeConfig(QStringLiteral("RightGlyphs"), -1, true);
        wait(5);

        auto checkMinimizeDash = [&](qreal windowScale, qreal paintDpr, int expectedRows, const QString &label) {
            auto in = h.create(base(windowScale));
            if (!in.deco) {
                return;
            }
            const QImage img = h.paintTitle(in.deco, paintDpr);
            const QPointF minC = h.buttonCenter(in.deco, DecorationButtonType::Minimize);
            const int x = int(std::round(minC.x() * paintDpr));
            const int cy = int(std::round(minC.y() * paintDpr));
            const QColor bg = img.pixelColor(x, cy - int(std::round(5.0 * paintDpr)));
            auto diff = [&](const QColor &c) {
                return std::abs(c.red() - bg.red()) + std::abs(c.green() - bg.green()) + std::abs(c.blue() - bg.blue());
            };
            int activeRows = 0;
            int peakDiff = 0;
            int partialRows = 0;
            const int span = int(std::ceil(4.0 * paintDpr));
            for (int y = cy - span; y <= cy + span; ++y) {
                peakDiff = std::max(peakDiff, diff(img.pixelColor(x, y)));
            }
            QStringList profile;
            for (int y = cy - span; y <= cy + span; ++y) {
                const int d = diff(img.pixelColor(x, y));
                if (d > 12) {
                    ++activeRows;
                    if (d < peakDiff * 7 / 10) {
                        ++partialRows;
                    }
                    profile << QStringLiteral("%1:%2").arg(y).arg(d);
                }
            }
            h.check(peakDiff > 80 && activeRows == expectedRows && partialRows == 0,
                    QStringLiteral("%1: minimize dash expected %2 crisp dpx rows (got active=%3 partial=%4 peak=%5 [%6])")
                        .arg(label)
                        .arg(expectedRows)
                        .arg(activeRows)
                        .arg(partialRows)
                        .arg(peakDiff)
                        .arg(profile.join(QLatin1Char(' '))));
            h.destroy(in);
        };

        checkMinimizeDash(1.5, 1.5, 1, QStringLiteral("1.5x minimize glyph"));
        checkMinimizeDash(1.75, 1.75, 2, QStringLiteral("1.75x minimize glyph"));
        checkMinimizeDash(2.0, 2.0, 2, QStringLiteral("2.0x minimize glyph"));
        checkMinimizeDash(1.0, 2.0, 2, QStringLiteral("1.0x window painted onto 2.0x device"));
        checkMinimizeDash(1.0, 1.5, 1, QStringLiteral("1.0x window painted onto 1.5x device"));
        checkMinimizeDash(2.0, 1.5, 1, QStringLiteral("2.0x window painted onto 1.5x device"));

        // Maximize glyph at 2.0x (size 13, 2-dpx even stroke, edges at ±6.5 dpx from center):
        // snapping the box edges rather than only the center yields 2 crisp dpx rows on both top
        // and bottom edges (4 active rows total across the center column, 0 partial fringe rows).
        {
            auto in = h.create(base(2.0));
            if (in.deco) {
                const QImage img = h.paintTitle(in.deco, 2.0);
                const QPointF maxC = h.buttonCenter(in.deco, DecorationButtonType::Maximize);
                const int cx = int(std::round(maxC.x() * 2.0));
                const int cy = int(std::round(maxC.y() * 2.0));
                const QColor bg = img.pixelColor(cx, cy);
                auto diff = [&](const QColor &c) {
                    return std::abs(c.red() - bg.red()) + std::abs(c.green() - bg.green()) + std::abs(c.blue() - bg.blue());
                };
                int peakDiff = 0;
                int activeRows = 0;
                int partialRows = 0;
                QStringList profile;
                for (int y = cy - 12; y <= cy + 12; ++y) {
                    peakDiff = std::max(peakDiff, diff(img.pixelColor(cx, y)));
                }
                for (int y = cy - 12; y <= cy + 12; ++y) {
                    const int d = diff(img.pixelColor(cx, y));
                    if (d > 12) {
                        ++activeRows;
                        if (d < peakDiff * 7 / 10) {
                            ++partialRows;
                        }
                        profile << QStringLiteral("%1:%2").arg(y).arg(d);
                    }
                }
                h.check(peakDiff > 80 && activeRows == 4 && partialRows == 0,
                        QStringLiteral("2.0x maximize glyph top+bottom edges expected 4 crisp dpx rows (got active=%1 partial=%2 peak=%3 [%4])")
                            .arg(activeRows)
                            .arg(partialRows)
                            .arg(peakDiff)
                            .arg(profile.join(QLatin1Char(' '))));
                h.destroy(in);
            }
        }

        // Close button top glint thickness must match hairline at 1.75x and 2.0x (2 dpx),
        // and button visual rects must snap to integer dpx diameters (42 dpx at 1.5x, 49 dpx at 1.75x, 56 dpx at 2.0x).
        for (const qreal s : {1.5, 1.75, 2.0}) {
            auto inS = h.create(base(s));
            if (!inS.deco) {
                continue;
            }
            const QImage img = h.paintTitle(inS.deco, s);
            const QPointF closeC = h.buttonCenter(inS.deco, DecorationButtonType::Close);
            const int x = int(std::round(closeC.x() * s));
            int topRow = -1;
            int botRow = -1;
            for (int y = 0; y < img.height(); ++y) {
                const QColor c = img.pixelColor(x, y);
                if (c.red() > c.blue() + 80) {
                    if (topRow < 0) {
                        topRow = y;
                    }
                    botRow = y;
                }
            }
            const int expectedSpan = int(std::lround(28.0 * s));
            const int gotSpan = (topRow >= 0 && botRow >= topRow) ? (botRow - topRow + 1) : 0;
            h.check(std::abs(gotSpan - expectedSpan) <= 1,
                    QStringLiteral("%1x close button visual height snapped to dpx grid (got %2 dpx, expected %3)")
                        .arg(s, 0, 'f', 2)
                        .arg(gotSpan)
                        .arg(expectedSpan));
            if (s >= 1.75 && topRow >= 0 && topRow + 4 < img.height()) {
                const auto lum = [](const QColor &c) {
                    return c.red() + c.green() + c.blue();
                };
                const int l0 = lum(img.pixelColor(x, topRow));
                const int l1 = lum(img.pixelColor(x, topRow + 1));
                const int l2 = lum(img.pixelColor(x, topRow + 2));
                const int l3 = lum(img.pixelColor(x, topRow + 3));
                // With 2 dpx hairline glint (22% white), row topRow+1 is glinted and clearly brighter than interior topRow+2.
                h.check(l1 > l2 + 30 && std::abs(l2 - l3) <= 10,
                        QStringLiteral("%1x close button top glint spans 2 dpx hairline (lum rows %2..%3: %4, %5, %6, %7)")
                            .arg(s, 0, 'f', 2)
                            .arg(topRow)
                            .arg(topRow + 3)
                            .arg(l0)
                            .arg(l1)
                            .arg(l2)
                            .arg(l3));
            }
            h.destroy(inS);
        }
    }

    // HiDPI shadows at 150 %, 175 %, and 200 % plus live scale-transition consistency.
    // KDecoration3 / KWin 6.7.5–6.8.4 draw a decoration shadow image at one image pixel per logical
    // pixel (DecorationShadow::topRightGeometry() uses raw QImage::width()/height() and
    // KWin::Shadow::elementSize() returns it verbatim as logical size with GL_LINEAR nine-patch
    // sampling; no devicePixelRatio path exists). Verify the 1x image contract stays invariant across
    // live scale transitions (1.0 -> 1.5 -> 1.75 -> 2.0) and matches an exact Gaussian at every scale.
    {
        writeConfig(QStringLiteral("RightGlyphs"), -1, true);
        wait(5);
        auto in = h.create(base(1.0));
        if (in.deco && in.deco->shadow()) {
            const bool dark = in.window->palette().color(QPalette::Window).lightness() < 128;
            const qreal opacityAmbient = dark ? 0.48 : 0.15;
            const qreal opacityContact = dark ? 0.34 : 0.09;
            const QImage basePlugin = in.deco->shadow()->shadow();
            const QMarginsF basePad = in.deco->shadow()->padding();
            for (const qreal s : {1.5, 1.75, 2.0}) {
                in.window->setScale(s);
                const auto sh = in.deco->shadow();
                h.check(bool(sh), QStringLiteral("%1x scale transition keeps active shadow").arg(s, 0, 'f', 2));
                if (!sh) {
                    continue;
                }
                const QImage plugin = sh->shadow();
                const QMarginsF pad = sh->padding();
                const QRectF inner = sh->innerShadowRect();
                h.check(qFuzzyCompare(plugin.devicePixelRatio(), 1.0) && inner.left() >= pad.left() && inner.top() >= pad.top()
                            && inner.right() <= plugin.width() - pad.right() && inner.bottom() <= plugin.height() - pad.bottom() && inner.width() >= 1.0
                            && inner.height() >= 1.0,
                        QStringLiteral("%1x DecorationShadow honors 1x KWin 9-patch contract (dpr=%2 img=%3x%4 inner=%5,%6 %7x%8 pad=%9,%10)")
                            .arg(s, 0, 'f', 2)
                            .arg(plugin.devicePixelRatio())
                            .arg(plugin.width())
                            .arg(plugin.height())
                            .arg(inner.x())
                            .arg(inner.y())
                            .arg(inner.width())
                            .arg(inner.height())
                            .arg(pad.left())
                            .arg(pad.top()));
                const int extraOutlinePx = std::max(0, int(std::ceil(in.deco->borderOutline().thickness())) - 1);
                h.check(plugin.width() == basePlugin.width() + 4 * extraOutlinePx && plugin.height() == basePlugin.height() + 4 * extraOutlinePx
                            && qFuzzyCompare(pad.left(), basePad.left() + extraOutlinePx) && qFuzzyCompare(pad.top(), basePad.top() + extraOutlinePx),
                        QStringLiteral("%1x scale transition updates shadow padding consistently with outline thickness (size=%2x%3 pad=%4,%5 extra=%6)")
                            .arg(s, 0, 'f', 2)
                            .arg(plugin.width())
                            .arg(plugin.height())
                            .arg(pad.left())
                            .arg(pad.top())
                            .arg(extraOutlinePx));
                const bool is2x = qFuzzyCompare(s, 2.0);
                const ShadowCheck result =
                    checkShadowAtScale(plugin, pad, s, opacityAmbient, 46, 20, opacityContact, 11, 4, h.outDir + QStringLiteral("/") + h.name, is2x);
                h.check(result.upscale < 0.004,
                        QStringLiteral("%1 %: upscaling alone (exact 1x shadow sampled like KWin vs exact %2x) differs by at most %3 alpha (%4/255)")
                            .arg(int(std::lround(s * 100)))
                            .arg(s, 0, 'f', 2)
                            .arg(result.upscale, 0, 'f', 4)
                            .arg(result.upscale * 255, 0, 'f', 2));
                h.check(result.total < 0.02,
                        QStringLiteral("%1 %: the plugin's shadow as KWin draws it vs an exact %2x Gaussian: at most %3 alpha (at 1x: %4)")
                            .arg(int(std::lround(s * 100)))
                            .arg(s, 0, 'f', 2)
                            .arg(result.total, 0, 'f', 4)
                            .arg(result.at1x, 0, 'f', 4));
            }
            h.destroy(in);
        }
    }

    out() << (h.failures == 0 ? "ALL PASS" : "FAILURES: ") << (h.failures ? QString::number(h.failures) : QString()) << "\n";
    return h.failures == 0 ? 0 : 1;
}

#include "preview.moc"
