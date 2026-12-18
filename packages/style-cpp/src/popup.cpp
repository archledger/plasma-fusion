/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "popup.h"

#include "paint.h"

#include <KWindowEffects>

#include <QAbstractItemView>
#include <QAbstractSlider>
#include <QApplication>
#include <QComboBox>
#include <QCoreApplication>
#include <QEvent>
#include <QFontMetrics>
#include <QFrame>
#include <QGuiApplication>
#include <QImage>
#include <QMenu>
#include <QMetaEnum>
#include <QMetaProperty>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QPlatformSurfaceEvent>
#include <QProxyStyle>
#include <QRectF>
#include <QScrollBar>
#include <QStyle>
#include <QStyleOption>
#include <QStyleOptionMenuItem>
#include <QWidget>
#include <QWindow>

#include <algorithm>
#include <cmath>
#include <vector>

namespace PlasmaFusion
{

namespace
{

const QColor s_ink(20, 24, 39); // #141827

// Triple box-blur Gaussian matching packages/decoration-cpp/src/shadow.cpp.
std::vector<int> boxesForGauss(qreal sigma, int n)
{
    const qreal wIdeal = std::sqrt((12.0 * sigma * sigma / n) + 1.0);
    int wl = int(std::floor(wIdeal));
    if (wl % 2 == 0) {
        --wl;
    }
    wl = std::max(1, wl);
    const int wu = wl + 2;
    const qreal mIdeal = (12.0 * sigma * sigma - n * wl * wl - 4.0 * n * wl - 3.0 * n) / (-4.0 * wl - 4.0);
    const int m = std::clamp(int(std::round(mIdeal)), 0, n);
    std::vector<int> sizes;
    sizes.reserve(size_t(n));
    for (int i = 0; i < n; ++i) {
        sizes.push_back(i < m ? wl : wu);
    }
    return sizes;
}

void boxLine(const float *src, float *dst, int count, int stride, int radius)
{
    const float scale = 1.0f / float(2 * radius + 1);
    float acc = 0.0f;
    for (int i = 0; i <= radius && i < count; ++i) {
        acc += src[i * stride];
    }
    for (int i = 0; i < count; ++i) {
        dst[i * stride] = acc * scale;
        const int add = i + radius + 1;
        const int sub = i - radius;
        if (add < count) {
            acc += src[add * stride];
        }
        if (sub >= 0) {
            acc -= src[sub * stride];
        }
    }
}

void gaussianBlur(std::vector<float> &buf, int w, int h, qreal sigma)
{
    if (sigma <= 0.0) {
        return;
    }
    std::vector<float> tmp(buf.size());
    for (int size : boxesForGauss(sigma, 3)) {
        const int radius = (size - 1) / 2;
        if (radius <= 0) {
            continue;
        }
        for (int y = 0; y < h; ++y) {
            boxLine(buf.data() + y * w, tmp.data() + y * w, w, 1, radius);
        }
        for (int x = 0; x < w; ++x) {
            boxLine(tmp.data() + x, buf.data() + x, h, w, radius);
        }
    }
}

std::vector<float> renderLayerMask(int w, int h, const QRectF &frame, qreal radius, int dy, int blur)
{
    QImage mask(w, h, QImage::Format_Alpha8);
    mask.fill(0);
    {
        QPainter painter(&mask);
        painter.setRenderHint(QPainter::Antialiasing, true);
        painter.setPen(Qt::NoPen);
        painter.setBrush(Qt::black);
        painter.drawRoundedRect(frame.translated(0.0, dy), radius, radius);
    }

    std::vector<float> buf(size_t(w) * size_t(h));
    for (int y = 0; y < h; ++y) {
        const uchar *line = mask.constScanLine(y);
        for (int x = 0; x < w; ++x) {
            buf[size_t(y) * w + x] = line[x] / 255.0f;
        }
    }
    gaussianBlur(buf, w, h, std::max(0, blur) / 2.0);
    return buf;
}

KWindowShadowTile::Ptr makeTile(const QImage &image)
{
    auto tile = KWindowShadowTile::Ptr::create();
    tile->setImage(image);
    return tile;
}

bool isPopupMenu(const QWidget *widget)
{
    return widget && qobject_cast<const QMenu *>(widget) != nullptr && !widget->inherits("QTornOffMenu") && widget->windowType() != Qt::Tool;
}

QString stripStyleSheetComments(const QString &css)
{
    QString out;
    out.reserve(css.size());
    bool inSingle = false;
    bool inDouble = false;
    const qsizetype n = css.size();
    for (qsizetype i = 0; i < n; ++i) {
        const QChar ch = css.at(i);
        if (!inSingle && !inDouble && ch == QLatin1Char('/') && i + 1 < n && css.at(i + 1) == QLatin1Char('*')) {
            i += 2;
            while (i + 1 < n && !(css.at(i) == QLatin1Char('*') && css.at(i + 1) == QLatin1Char('/'))) {
                ++i;
            }
            if (i + 1 < n) {
                ++i;
            }
            out.append(QLatin1Char(' '));
            continue;
        }
        if (!inDouble && ch == QLatin1Char('\'') && (i == 0 || css.at(i - 1) != QLatin1Char('\\'))) {
            inSingle = !inSingle;
        } else if (!inSingle && ch == QLatin1Char('"') && (i == 0 || css.at(i - 1) != QLatin1Char('\\'))) {
            inDouble = !inDouble;
        }
        out.append(ch);
    }
    return out;
}

bool isSelectorIdentChar(QChar ch)
{
    return ch.isLetterOrNumber() || ch == QLatin1Char('_') || ch == QLatin1Char('-');
}

bool containsWhitespaceWord(QStringView text, QStringView target)
{
    if (target.isEmpty()) {
        return false;
    }
    qsizetype pos = 0;
    const qsizetype len = text.size();
    while (pos < len) {
        while (pos < len && text.at(pos).isSpace()) {
            ++pos;
        }
        const qsizetype start = pos;
        while (pos < len && !text.at(pos).isSpace()) {
            ++pos;
        }
        if (pos > start && text.sliced(start, pos - start) == target) {
            return true;
        }
    }
    return false;
}

bool widgetMatchesAttributeExpr(const QWidget *widget, QStringView rawAttr)
{
    if (!widget) {
        return false;
    }
    const QStringView expr = rawAttr.trimmed();
    if (expr.isEmpty()) {
        return false;
    }

    qsizetype pos = 0;
    const qsizetype len = expr.size();
    while (pos < len && isSelectorIdentChar(expr.at(pos))) {
        ++pos;
    }
    if (pos == 0) {
        return false;
    }
    const QByteArray propName = expr.sliced(0, pos).toUtf8();
    while (pos < len && expr.at(pos).isSpace()) {
        ++pos;
    }

    const QVariant val = widget->property(propName.constData());
    if (!val.isValid()) {
        return false;
    }
    if (pos >= len) {
        return true;
    }

    enum class AttrOp {
        Equal,
        Includes,
        DashMatch
    };
    AttrOp op = AttrOp::Equal;
    if (expr.at(pos) == QLatin1Char('=')) {
        op = AttrOp::Equal;
        ++pos;
    } else if (expr.at(pos) == QLatin1Char('~') && pos + 1 < len && expr.at(pos + 1) == QLatin1Char('=')) {
        op = AttrOp::Includes;
        pos += 2;
    } else if (expr.at(pos) == QLatin1Char('|') && pos + 1 < len && expr.at(pos + 1) == QLatin1Char('=')) {
        op = AttrOp::DashMatch;
        pos += 2;
    } else {
        return false;
    }

    while (pos < len && expr.at(pos).isSpace()) {
        ++pos;
    }
    if (pos >= len) {
        return false;
    }

    QString expected;
    if (expr.at(pos) == QLatin1Char('"') || expr.at(pos) == QLatin1Char('\'')) {
        const QChar quote = expr.at(pos++);
        bool closed = false;
        while (pos < len) {
            const QChar ch = expr.at(pos++);
            if (ch == QLatin1Char('\\') && pos < len) {
                expected.append(expr.at(pos++));
                continue;
            }
            if (ch == quote) {
                closed = true;
                break;
            }
            expected.append(ch);
        }
        if (!closed || !expr.sliced(pos).trimmed().isEmpty()) {
            return false;
        }
    } else {
        expected = expr.sliced(pos).trimmed().toString();
    }

    if (val.metaType().id() == QMetaType::QStringList) {
        const QStringList list = val.toStringList();
        if (op == AttrOp::Includes) {
            return !expected.isEmpty() && list.contains(expected);
        }
        const QString joined = list.join(QLatin1Char(' '));
        if (op == AttrOp::Equal) {
            return joined == expected;
        }
        return joined == expected || (joined.size() > expected.size() && joined.startsWith(expected) && joined.at(expected.size()) == QLatin1Char('-'));
    }

    QStringList candidates;
    if (const QMetaObject *mo = widget->metaObject()) {
        const int propIdx = mo->indexOfProperty(propName.constData());
        if (propIdx >= 0 && mo->property(propIdx).isEnumType()) {
            const QMetaEnum me = mo->property(propIdx).enumerator();
            const QByteArray key = me.isFlag() ? me.valueToKeys(val.toInt()) : QByteArray(me.valueToKey(val.toInt()));
            if (!key.isEmpty()) {
                candidates.append(QString::fromLatin1(key));
            }
        }
    }
    const QString strVal = val.toString();
    if (!strVal.isEmpty() || candidates.isEmpty()) {
        candidates.append(strVal);
    }

    for (const QString &actual : candidates) {
        switch (op) {
        case AttrOp::Equal:
            if (actual == expected) {
                return true;
            }
            break;
        case AttrOp::Includes:
            if (containsWhitespaceWord(actual, expected)) {
                return true;
            }
            break;
        case AttrOp::DashMatch:
            if (actual == expected || (actual.size() > expected.size() && actual.startsWith(expected) && actual.at(expected.size()) == QLatin1Char('-'))) {
                return true;
            }
            break;
        }
    }
    return false;
}

enum class SelectorCombinator {
    None,
    Descendant,
    Child
};

struct CompoundSelector {
    bool exactClass = false;
    QStringView typeToken;
    QList<QStringView> ids;
    QList<QStringView> attrs;
    SelectorCombinator combinatorToNext = SelectorCombinator::None;
};

bool parseCompoundSelector(QStringView compound, CompoundSelector *out)
{
    if (!out || compound.isEmpty()) {
        return false;
    }

    qsizetype pos = 0;
    const qsizetype len = compound.size();
    if (compound.at(pos) == QLatin1Char('.')) {
        out->exactClass = true;
        ++pos;
        if (pos >= len || !isSelectorIdentChar(compound.at(pos))) {
            return false;
        }
    }

    if (pos < len) {
        if (!out->exactClass && compound.at(pos) == QLatin1Char('*')) {
            out->typeToken = compound.sliced(pos, 1);
            ++pos;
        } else if (isSelectorIdentChar(compound.at(pos))) {
            const qsizetype start = pos;
            while (pos < len && isSelectorIdentChar(compound.at(pos))) {
                ++pos;
            }
            out->typeToken = compound.sliced(start, pos - start);
        }
    }

    while (pos < len) {
        const QChar ch = compound.at(pos);
        if (ch == QLatin1Char(':')) {
            break;
        }
        if (ch == QLatin1Char('#')) {
            ++pos;
            const qsizetype start = pos;
            while (pos < len && isSelectorIdentChar(compound.at(pos))) {
                ++pos;
            }
            if (pos == start) {
                return false;
            }
            out->ids.append(compound.sliced(start, pos - start));
            continue;
        }
        if (ch == QLatin1Char('[')) {
            ++pos;
            const qsizetype attrStart = pos;
            bool attrSingle = false;
            bool attrDouble = false;
            int depth = 1;
            while (pos < len && depth > 0) {
                const QChar ac = compound.at(pos);
                if (!attrDouble && ac == QLatin1Char('\'') && compound.at(pos - 1) != QLatin1Char('\\')) {
                    attrSingle = !attrSingle;
                } else if (!attrSingle && ac == QLatin1Char('"') && compound.at(pos - 1) != QLatin1Char('\\')) {
                    attrDouble = !attrDouble;
                } else if (!attrSingle && !attrDouble) {
                    if (ac == QLatin1Char('[')) {
                        ++depth;
                    } else if (ac == QLatin1Char(']')) {
                        --depth;
                    }
                }
                ++pos;
            }
            if (depth != 0) {
                return false;
            }
            out->attrs.append(compound.sliced(attrStart, pos - attrStart - 1));
            continue;
        }
        return false;
    }

    return !out->typeToken.isEmpty() || !out->ids.isEmpty() || !out->attrs.isEmpty();
}

bool parseSelectorChain(QStringView rawSelector, QList<CompoundSelector> *segments)
{
    const QStringView selector = rawSelector.trimmed();
    if (!segments || selector.isEmpty()) {
        return false;
    }

    const qsizetype n = selector.size();
    qsizetype pos = 0;
    while (pos < n) {
        const qsizetype start = pos;
        bool inSingle = false;
        bool inDouble = false;
        int bracketDepth = 0;
        int parenDepth = 0;
        while (pos < n) {
            const QChar ch = selector.at(pos);
            if (!inDouble && ch == QLatin1Char('\'') && (pos == start || selector.at(pos - 1) != QLatin1Char('\\'))) {
                inSingle = !inSingle;
            } else if (!inSingle && ch == QLatin1Char('"') && (pos == start || selector.at(pos - 1) != QLatin1Char('\\'))) {
                inDouble = !inDouble;
            } else if (!inSingle && !inDouble) {
                if (ch == QLatin1Char('[')) {
                    ++bracketDepth;
                } else if (ch == QLatin1Char(']')) {
                    bracketDepth = std::max(0, bracketDepth - 1);
                } else if (ch == QLatin1Char('(')) {
                    ++parenDepth;
                } else if (ch == QLatin1Char(')')) {
                    parenDepth = std::max(0, parenDepth - 1);
                } else if (bracketDepth == 0 && parenDepth == 0
                           && (ch.isSpace() || ch == QLatin1Char('>') || ch == QLatin1Char('+') || ch == QLatin1Char('~'))) {
                    break;
                }
            }
            ++pos;
        }

        CompoundSelector compound;
        if (!parseCompoundSelector(selector.sliced(start, pos - start), &compound)) {
            return false;
        }

        bool sawSpace = false;
        while (pos < n && selector.at(pos).isSpace()) {
            sawSpace = true;
            ++pos;
        }
        if (pos < n) {
            const QChar comb = selector.at(pos);
            if (comb == QLatin1Char('>')) {
                compound.combinatorToNext = SelectorCombinator::Child;
                ++pos;
                while (pos < n && selector.at(pos).isSpace()) {
                    ++pos;
                }
                if (pos >= n) {
                    return false;
                }
            } else if (comb == QLatin1Char('+') || comb == QLatin1Char('~')) {
                return false;
            } else if (sawSpace) {
                compound.combinatorToNext = SelectorCombinator::Descendant;
            } else {
                return false;
            }
        }
        segments->append(std::move(compound));
    }
    return !segments->isEmpty();
}

bool compoundTypeMatchesWidget(const CompoundSelector &compound, const QWidget *widget)
{
    if (compound.typeToken.isEmpty() || compound.typeToken == QLatin1String("*")) {
        return true;
    }
    if (compound.typeToken == QLatin1String("QToolTip")) {
        return PopupHelper::isTooltipPopup(widget);
    }
    QByteArray className = compound.typeToken.toUtf8();
    className.replace("--", "::");
    if (compound.exactClass) {
        return widget->metaObject() != nullptr && QByteArrayView(widget->metaObject()->className()) == className;
    }
    return widget->inherits(className.constData());
}

bool compoundMatchesWidget(const CompoundSelector &compound, const QWidget *widget)
{
    if (!widget || !compoundTypeMatchesWidget(compound, widget)) {
        return false;
    }
    for (const QStringView id : compound.ids) {
        if (widget->objectName().isEmpty() || widget->objectName() != id) {
            return false;
        }
    }
    for (const QStringView attr : compound.attrs) {
        if (!widgetMatchesAttributeExpr(widget, attr)) {
            return false;
        }
    }
    return true;
}

bool selectorChainMatchesWidget(const QList<CompoundSelector> &segments, qsizetype index, const QWidget *widget)
{
    if (!widget || !compoundMatchesWidget(segments.at(index), widget)) {
        return false;
    }
    if (index == 0) {
        return true;
    }
    const SelectorCombinator comb = segments.at(index - 1).combinatorToNext;
    if (comb == SelectorCombinator::Child) {
        return selectorChainMatchesWidget(segments, index - 1, widget->parentWidget());
    }
    if (comb == SelectorCombinator::Descendant) {
        for (const QWidget *anc = widget->parentWidget(); anc != nullptr; anc = anc->parentWidget()) {
            if (selectorChainMatchesWidget(segments, index - 1, anc)) {
                return true;
            }
        }
    }
    return false;
}

bool selectorMatchesPopup(QStringView rawSelector, const QWidget *popup)
{
    if (!popup) {
        return false;
    }
    QList<CompoundSelector> segments;
    if (!parseSelectorChain(rawSelector, &segments)) {
        return false;
    }
    const qsizetype last = segments.size() - 1;
    if (selectorChainMatchesWidget(segments, last, popup)) {
        return true;
    }
    if (PopupHelper::isComboPopupContainer(popup)) {
        if (const auto *combo = qobject_cast<const QComboBox *>(popup->parentWidget())) {
            if (selectorChainMatchesWidget(segments, last, combo)) {
                return true;
            }
        }
        const QList<const QAbstractItemView *> views = popup->findChildren<const QAbstractItemView *>();
        for (const QAbstractItemView *view : views) {
            if (view && selectorChainMatchesWidget(segments, last, view)) {
                return true;
            }
            if (view && view->viewport() && selectorChainMatchesWidget(segments, last, view->viewport())) {
                return true;
            }
        }
    }
    return false;
}

bool styleSheetTargetsPopup(const QString &rawCss, const QWidget *popup)
{
    const QString css = stripStyleSheetComments(rawCss).trimmed();
    if (css.isEmpty()) {
        return false;
    }
    if (!css.contains(QLatin1Char('{'))) {
        return true;
    }

    int braceDepth = 0;
    int bracketDepth = 0;
    int parenDepth = 0;
    bool inSingle = false;
    bool inDouble = false;
    qsizetype selectorStart = 0;
    const qsizetype n = css.size();

    for (qsizetype i = 0; i < n; ++i) {
        const QChar ch = css.at(i);
        if (!inDouble && ch == QLatin1Char('\'') && (i == 0 || css.at(i - 1) != QLatin1Char('\\'))) {
            inSingle = !inSingle;
            continue;
        }
        if (!inSingle && ch == QLatin1Char('"') && (i == 0 || css.at(i - 1) != QLatin1Char('\\'))) {
            inDouble = !inDouble;
            continue;
        }
        if (inSingle || inDouble) {
            continue;
        }
        if (braceDepth == 0) {
            if (ch == QLatin1Char('[')) {
                ++bracketDepth;
                continue;
            }
            if (ch == QLatin1Char(']')) {
                bracketDepth = std::max(0, bracketDepth - 1);
                continue;
            }
            if (ch == QLatin1Char('(')) {
                ++parenDepth;
                continue;
            }
            if (ch == QLatin1Char(')')) {
                parenDepth = std::max(0, parenDepth - 1);
                continue;
            }
            if (ch == QLatin1Char(',') && bracketDepth == 0 && parenDepth == 0) {
                if (selectorMatchesPopup(QStringView(css).sliced(selectorStart, i - selectorStart), popup)) {
                    return true;
                }
                selectorStart = i + 1;
                continue;
            }
        }
        if (ch == QLatin1Char('{')) {
            if (braceDepth == 0) {
                if (selectorMatchesPopup(QStringView(css).sliced(selectorStart, i - selectorStart), popup)) {
                    return true;
                }
                bracketDepth = 0;
                parenDepth = 0;
            }
            ++braceDepth;
            continue;
        }
        if (ch == QLatin1Char('}')) {
            braceDepth = std::max(0, braceDepth - 1);
            if (braceDepth == 0) {
                selectorStart = i + 1;
            }
            continue;
        }
    }
    return false;
}

void paintPopupSurfaceImpl(QPainter *painter, const QRect &rawRect, const PopupTokens &tokens, bool fillBackground)
{
    if (!painter || rawRect.width() < 2 || rawRect.height() < 2) {
        return;
    }

    const qreal dpr = 1.0 / dpx(painter);
    const qreal hl = hairline(dpr);
    const QRectF outerRect = snapOuterRect(painter, QRectF(rawRect));
    const QRectF borderRect = insetRectForStroke(painter, outerRect, hl);
    const qreal r = std::clamp(tokens.radius - hl * 0.5, 0.0, std::min(borderRect.width(), borderRect.height()) * 0.5);

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, true);

    if (fillBackground) {
        painter->setPen(Qt::NoPen);
        painter->setBrush(tokens.background);
        painter->drawRoundedRect(borderRect, r, r);
    }

    if (hasPaint(tokens.topRim)) {
        const QRectF rimRect = outerRect.adjusted(hl, hl, -hl, -hl);
        const qreal rimR = std::max<qreal>(0.0, r - hl * 0.5);
        drawTopCrescent(painter, rimRect, rimR, tokens.topRim, hl);
    }

    if (hasPaint(tokens.border)) {
        painter->setBrush(Qt::NoBrush);
        painter->setPen(QPen(tokens.border, hl));
        painter->drawRoundedRect(borderRect, r, r);
    }

    painter->restore();
}

QFont sectionFontFor(const QFont &baseFont)
{
    QFont secFont = baseFont;
    secFont.setBold(true);
    if (secFont.pointSizeF() > 0.0) {
        secFont.setPointSizeF(std::max(8.0, secFont.pointSizeF() - 1.0));
    } else if (secFont.pixelSize() > 0) {
        secFont.setPixelSize(std::max(10, secFont.pixelSize() - 1));
    }
    return secFont;
}

int menuItemIconSlotWidth(const QProxyStyle *style, const QStyleOptionMenuItem *option, const QWidget *widget, int *iconExtentOut = nullptr)
{
    const int iconExtent = style ? style->pixelMetric(QStyle::PM_SmallIconSize, option, widget) : 16;
    if (iconExtentOut) {
        *iconExtentOut = iconExtent;
    }
    if (option && (option->maxIconWidth > 0 || !option->icon.isNull())) {
        return std::max(option->maxIconWidth, iconExtent);
    }
    return 0;
}

void splitMenuItemText(const QString &text, QString *label, QString *shortcut)
{
    const int tabIdx = text.indexOf(QLatin1Char('\t'));
    if (tabIdx >= 0) {
        *label = text.left(tabIdx);
        *shortcut = text.mid(tabIdx + 1);
    } else {
        *label = text;
        shortcut->clear();
    }
}

} // namespace

PopupHelper::PopupHelper(const StyleConfig *config, QStyle *baseStyle, QObject *parent)
    : QObject(parent)
    , m_config(config)
    , m_baseStyle(baseStyle)
{
    if (m_config) {
        connect(m_config, &StyleConfig::glassChanged, this, [this](StyleConfig::GlassTier) {
            updateAllPopups();
        });
    }
}

PopupHelper::~PopupHelper()
{
    const auto entries = m_entries.values();
    m_entries.clear();
    for (PopupEntry *entry : entries) {
        cleanupEntry(entry, entry && entry->widget != nullptr);
    }
    const QList<const QObject *> remainingKeys = m_savedStates.keys();
    for (const QObject *key : remainingKeys) {
        if (auto *widget = qobject_cast<QWidget *>(const_cast<QObject *>(key))) {
            widget->removeEventFilter(this);
            restoreWidgetState(widget);
        }
    }
    m_savedStates.clear();
    m_tileCache.clear();
}

void PopupHelper::setBaseStyle(QStyle *baseStyle)
{
    m_baseStyle = baseStyle;
}

bool PopupHelper::isComboPopupContainer(const QWidget *widget)
{
    return widget && widget->inherits("QComboBoxPrivateContainer");
}

bool PopupHelper::isTooltipPopup(const QWidget *widget)
{
    if (!widget) {
        return false;
    }
    if (widget->inherits("QTipLabel")) {
        return true;
    }
    if (widget->isWindow() && widget->windowType() == Qt::ToolTip) {
        if (const auto *frame = qobject_cast<const QFrame *>(widget)) {
            return frame->frameShape() != QFrame::NoFrame;
        }
    }
    return false;
}

bool PopupHelper::isManagedPopup(const QWidget *widget)
{
    return widget && (isPopupMenu(widget) || isComboPopupContainer(widget) || isTooltipPopup(widget));
}

QWidget *PopupHelper::comboPopupContainerFor(const QWidget *widget)
{
    for (const QWidget *cur = widget; cur; cur = cur->parentWidget()) {
        if (isComboPopupContainer(cur)) {
            return const_cast<QWidget *>(cur);
        }
    }
    return nullptr;
}

bool PopupHelper::isComboPopupChild(const QWidget *widget)
{
    if (!widget || isComboPopupContainer(widget)) {
        return false;
    }
    return comboPopupContainerFor(widget->parentWidget()) != nullptr;
}

bool PopupHelper::hasCustomStyleSheet(const QWidget *widget)
{
    if (!widget) {
        return false;
    }
    const QWidget *popup = isComboPopupChild(widget) ? comboPopupContainerFor(widget) : widget;
    if (!popup) {
        return false;
    }
    if (!popup->styleSheet().trimmed().isEmpty()) {
        return true;
    }
    if (isComboPopupContainer(popup)) {
        if (const auto *combo = qobject_cast<const QComboBox *>(popup->parentWidget()); combo && !combo->styleSheet().trimmed().isEmpty()) {
            return true;
        }
        const QList<const QAbstractItemView *> views = popup->findChildren<const QAbstractItemView *>();
        for (const QAbstractItemView *view : views) {
            if (!view) {
                continue;
            }
            if (!view->styleSheet().trimmed().isEmpty()) {
                return true;
            }
            if (view->viewport() && !view->viewport()->styleSheet().trimmed().isEmpty()) {
                return true;
            }
        }
    }
    for (const QWidget *cur = popup->parentWidget(); cur; cur = cur->parentWidget()) {
        if (!cur->styleSheet().trimmed().isEmpty() && styleSheetTargetsPopup(cur->styleSheet(), popup)) {
            return true;
        }
    }
    if (const auto *app = qobject_cast<const QApplication *>(QCoreApplication::instance())) {
        if (!app->styleSheet().trimmed().isEmpty() && styleSheetTargetsPopup(app->styleSheet(), popup)) {
            return true;
        }
    }
    return false;
}

QRegion PopupHelper::roundedBlurRegion(const QRect &rect, int radius)
{
    if (rect.width() <= 0 || rect.height() <= 0) {
        return {};
    }
    const int r = std::clamp(radius, 0, std::min(rect.width(), rect.height()) / 2);
    if (r <= 0) {
        return QRegion(rect);
    }

    QRegion region;
    for (int y = 0; y < r; ++y) {
        // Evaluate at the outer edge of each 1 px strip (dy = r - y) so no strip corner ever
        // protrudes outside radius r when scaled to any fractional or integer DPR.
        const int dy = r - y;
        const qreal dx = std::sqrt(std::max(0.0, qreal(r) * r - qreal(dy) * dy));
        int inset = std::clamp(int(std::ceil(qreal(r) - dx)), 0, rect.width() / 2);
        while (inset < r && (r - inset) * (r - inset) + dy * dy > r * r) {
            ++inset;
        }
        const int stripW = rect.width() - 2 * inset;
        if (stripW > 0) {
            region += QRect(rect.x() + inset, rect.y() + y, stripW, 1);
            region += QRect(rect.x() + inset, rect.y() + rect.height() - 1 - y, stripW, 1);
        }
    }
    if (rect.height() > 2 * r) {
        region += QRect(rect.x(), rect.y() + r, rect.width(), rect.height() - 2 * r);
    }
    return region;
}

PopupTokens PopupHelper::resolveTokens(const QStyleOption *option, const QWidget *widget, const StyleConfig *config, bool isTooltip)
{
    const ControlTokens t = resolveControlTokens(option, config, widget);
    const StyleConfig::GlassTier glass = config ? config->glass() : StyleConfig::GlassTier::Full;
    // Only apply translucent alpha when painting onto a real widget with WA_TranslucentBackground.
    // Null-widget callers (Chrome's Qt 6 shim, LibreOffice kf6/qt6, QQC2) and non-translucent
    // popups receive an opaque surface so alpha never composites over an opaque backing store.
    const bool canTranslucency = widget != nullptr && widget->testAttribute(Qt::WA_TranslucentBackground);

    PopupTokens pt;
    pt.radius = isTooltip ? 8.0 : 14.0;

    if (isTooltip) {
        const QPalette pal = option ? option->palette : QPalette();
        QColor tipBg = pal.color(QPalette::Active, QPalette::ToolTipBase);
        if (!tipBg.isValid() || tipBg.alpha() == 0) {
            tipBg = t.windowBg;
        }
        tipBg.setAlpha(255);
        QColor tipText = pal.color(QPalette::Active, QPalette::ToolTipText);
        if (!tipText.isValid()) {
            tipText = t.text;
        }
        tipText.setAlpha(255);

        const bool tipDark = qGray(tipBg.rgb()) < 128;
        const bool tipHC = t.highContrast
            || (StyleConfig::contrastRatio(tipBg, tipText) >= 19.0 && (tipBg.rgb() == QColor(Qt::black).rgb() || tipBg.rgb() == QColor(Qt::white).rgb()));
        const bool solid = (glass == StyleConfig::GlassTier::Solid) || tipHC || !canTranslucency;

        pt.dark = tipDark;
        pt.highContrast = tipHC;
        pt.solid = solid;
        pt.shouldBlur = !solid;
        pt.opaqueBg = tipBg;
        pt.background = tipBg;
        pt.background.setAlphaF(solid ? 1.0 : (glass == StyleConfig::GlassTier::Reduced ? 0.96 : 0.94));
        pt.border = tipHC ? mixColors(tipBg, tipText, 0.65) : (tipDark ? withAlpha(Qt::white, 0.12) : withAlpha(s_ink, 0.14));
        pt.topRim = solid ? QColor(Qt::transparent)
                          : (tipDark ? withAlpha(Qt::white, glass == StyleConfig::GlassTier::Reduced ? 0.18 : 0.22)
                                     : withAlpha(Qt::white, glass == StyleConfig::GlassTier::Reduced ? 0.84 : 0.92));
        pt.text = ensureContrast(tipText, tipBg, 4.5, tipDark);
        pt.mutedText = pt.text;
        pt.disabledText = t.disabledText;
        pt.selectedBg = t.selectedRowBg;
        pt.selectedText = t.selectedRowText;
        pt.hoverBg = tipDark ? withAlpha(Qt::white, 0.06) : withAlpha(s_ink, 0.05);
        return pt;
    }

    const bool solid = (glass == StyleConfig::GlassTier::Solid) || t.highContrast || !canTranslucency;
    pt.dark = t.dark;
    pt.highContrast = t.highContrast;
    pt.solid = solid;
    pt.shouldBlur = !solid;

    QColor opaqueBase = t.highContrast ? t.windowBg : mixColors(t.windowBg, t.baseBg, 0.25);
    opaqueBase.setAlpha(255);
    pt.opaqueBg = opaqueBase;

    pt.background = opaqueBase;
    if (!solid) {
        pt.background.setAlphaF(glass == StyleConfig::GlassTier::Reduced ? 0.94 : 0.88);
    }

    pt.border = t.highContrast ? mixColors(opaqueBase, t.text, 0.65) : t.border;
    pt.topRim = solid ? QColor(Qt::transparent)
                      : (t.dark ? withAlpha(Qt::white, glass == StyleConfig::GlassTier::Reduced ? 0.18 : 0.22)
                                : withAlpha(Qt::white, glass == StyleConfig::GlassTier::Reduced ? 0.84 : 0.92));
    const bool preferLighter = StyleConfig::relativeLuminance(opaqueBase) < 0.18;
    pt.text = ensureContrast(t.text, opaqueBase, 4.5, preferLighter);
    pt.mutedText = ensureContrast(t.mutedText, opaqueBase, 4.5, preferLighter);
    pt.disabledText = t.disabledText;
    pt.selectedBg = t.selectedRowBg;
    pt.selectedText = t.selectedRowText;
    pt.hoverBg = t.dark ? withAlpha(Qt::white, 0.06) : withAlpha(s_ink, 0.05);
    return pt;
}

void PopupHelper::detachBaseFilters(QObject *target) const
{
    if (!m_baseStyle || !target) {
        return;
    }
    target->removeEventFilter(m_baseStyle.data());
    const QList<QObject *> children = m_baseStyle->findChildren<QObject *>();
    for (QObject *child : children) {
        if (child) {
            target->removeEventFilter(child);
        }
    }
}

void PopupHelper::saveWidgetState(QWidget *widget)
{
    if (!widget) {
        return;
    }
    const QObject *key = widget;
    if (m_savedStates.contains(key)) {
        return;
    }
    SavedWidgetState state;
    state.translucentBackground = widget->testAttribute(Qt::WA_TranslucentBackground);
    state.noSystemBackground = widget->testAttribute(Qt::WA_NoSystemBackground);
    state.opaquePaintEvent = widget->testAttribute(Qt::WA_OpaquePaintEvent);
    state.autoFillBackground = widget->autoFillBackground();
    state.hover = widget->testAttribute(Qt::WA_Hover);
    state.hadSetPalette = widget->testAttribute(Qt::WA_SetPalette);
    if (state.hadSetPalette) {
        state.palette = widget->palette();
    }
    state.destroyedConn = connect(widget, &QObject::destroyed, this, [this, key]() {
        m_savedStates.remove(key);
    });
    m_savedStates.insert(key, state);
}

void PopupHelper::restoreWidgetState(QWidget *widget)
{
    if (!widget) {
        return;
    }
    auto it = m_savedStates.find(static_cast<const QObject *>(widget));
    if (it == m_savedStates.end()) {
        return;
    }
    const SavedWidgetState state = it.value();
    m_savedStates.erase(it);
    disconnect(state.destroyedConn);

    widget->setAttribute(Qt::WA_TranslucentBackground, state.translucentBackground);
    widget->setAttribute(Qt::WA_NoSystemBackground, state.noSystemBackground);
    widget->setAttribute(Qt::WA_OpaquePaintEvent, state.opaquePaintEvent);
    widget->setAttribute(Qt::WA_Hover, state.hover);
    widget->setAutoFillBackground(state.autoFillBackground);
    if (state.paletteOverridden) {
        const bool prevUpdating = m_updatingPalette;
        m_updatingPalette = true;
        widget->setPalette(state.hadSetPalette ? state.palette : QPalette());
        m_updatingPalette = prevUpdating;
    }
}

void PopupHelper::destroyShadow(PopupEntry *entry, bool deleteObject)
{
    if (!entry || !entry->shadow) {
        if (entry) {
            entry->shadowActive = false;
        }
        return;
    }
    entry->shadowActive = false;
    if (entry->shadow->isCreated()) {
        entry->shadow->destroy();
    }
    if (deleteObject) {
        delete entry->shadow.data();
        entry->shadow.clear();
    }
}

void PopupHelper::cleanupEntry(PopupEntry *entry, bool widgetAlive)
{
    if (!entry) {
        return;
    }
    disconnect(entry->destroyedConn);
    if (entry->window) {
        entry->window->removeEventFilter(this);
        if (widgetAlive && entry->blurEnabled) {
            KWindowEffects::enableBlurBehind(entry->window, false);
        }
    }
    destroyShadow(entry, true);
    if (widgetAlive && entry->widget) {
        QWidget *w = entry->widget.data();
        w->removeEventFilter(this);
        if (isComboPopupContainer(w)) {
            for (QWidget *child : w->findChildren<QWidget *>()) {
                if (child) {
                    child->removeEventFilter(this);
                    restoreWidgetState(child);
                }
            }
        }
        restoreWidgetState(w);
    }
    delete entry;
}

void PopupHelper::applyPopupAttributes(QWidget *widget)
{
    if (!widget) {
        return;
    }
    saveWidgetState(widget);
    widget->setAttribute(Qt::WA_TranslucentBackground, true);
    widget->setAttribute(Qt::WA_NoSystemBackground, true);
    widget->setAutoFillBackground(false);
    if (!widget->mask().isEmpty()) {
        widget->clearMask();
    }
    if (isComboPopupContainer(widget)) {
        const QList<QAbstractItemView *> views = widget->findChildren<QAbstractItemView *>();
        for (QAbstractItemView *view : views) {
            configureComboChild(view);
        }
    }
}

void PopupHelper::configureComboChild(QWidget *child)
{
    if (!child) {
        return;
    }
    if (QWidget *container = comboPopupContainerFor(child); container && hasCustomStyleSheet(container)) {
        return;
    }
    detachBaseFilters(child);
    if (auto *view = qobject_cast<QAbstractItemView *>(child)) {
        saveWidgetState(view);
        view->setAutoFillBackground(false);
        view->setAttribute(Qt::WA_NoSystemBackground, true);
        view->removeEventFilter(this);
        view->installEventFilter(this);
        if (QScrollBar *vsb = view->verticalScrollBar()) {
            saveWidgetState(vsb);
            vsb->setAutoFillBackground(false);
            vsb->setAttribute(Qt::WA_Hover, true);
        }
        if (QScrollBar *hsb = view->horizontalScrollBar()) {
            saveWidgetState(hsb);
            hsb->setAutoFillBackground(false);
            hsb->setAttribute(Qt::WA_Hover, true);
        }
        if (QWidget *vp = view->viewport()) {
            detachBaseFilters(vp);
            saveWidgetState(vp);
            vp->setAutoFillBackground(false);
            vp->setAttribute(Qt::WA_NoSystemBackground, true);
            vp->setAttribute(Qt::WA_OpaquePaintEvent, false);
            vp->setAttribute(Qt::WA_Hover, true);
            vp->removeEventFilter(this);
            vp->installEventFilter(this);

            QPalette vpPal = view->palette();
            vpPal.setColor(QPalette::All, QPalette::Base, Qt::transparent);
            vpPal.setColor(QPalette::All, QPalette::Window, Qt::transparent);
            if (!m_updatingPalette && vp->palette() != vpPal) {
                const bool prevUpdating = m_updatingPalette;
                m_updatingPalette = true;
                vp->setPalette(vpPal);
                m_updatingPalette = prevUpdating;
            }
            if (auto it = m_savedStates.find(static_cast<const QObject *>(vp)); it != m_savedStates.end()) {
                it->paletteOverridden = true;
            }
        }
    } else if (child->parentWidget() && qobject_cast<const QAbstractItemView *>(child->parentWidget()) != nullptr) {
        // viewport() passed directly during polish()
        configureComboChild(child->parentWidget());
    } else if (child->inherits("QComboBoxPrivateScroller")) {
        saveWidgetState(child);
        child->setAutoFillBackground(false);
        child->setAttribute(Qt::WA_NoSystemBackground, true);
    } else if (qobject_cast<QAbstractSlider *>(child) != nullptr) {
        saveWidgetState(child);
        child->setAttribute(Qt::WA_Hover, true);
    }
}

void PopupHelper::registerWidget(QWidget *widget)
{
    if (!widget || !isManagedPopup(widget)) {
        return;
    }
    if (hasCustomStyleSheet(widget)) {
        unregisterWidget(widget);
        return;
    }

    const QObject *key = widget;
    PopupEntry *entry = m_entries.value(key, nullptr);
    if (!entry) {
        entry = new PopupEntry;
        entry->widget = widget;
        m_entries.insert(key, entry);
        entry->destroyedConn = connect(widget, &QObject::destroyed, this, [this, key]() {
            if (PopupEntry *dead = m_entries.take(key)) {
                dead->destroyedConn = {};
                cleanupEntry(dead, false);
            }
        });
    }

    applyPopupAttributes(widget);
    detachBaseFilters(widget);

    widget->removeEventFilter(this);
    widget->installEventFilter(this);

    if (widget->windowHandle()) {
        syncWindowEffects(entry, widget->isVisible());
    }
}

void PopupHelper::unregisterWidget(QWidget *widget)
{
    if (!widget) {
        return;
    }
    const QObject *key = widget;
    if (PopupEntry *entry = m_entries.take(key)) {
        cleanupEntry(entry, true);
        return;
    }

    widget->removeEventFilter(this);
    restoreWidgetState(widget);
    if (auto *view = qobject_cast<QAbstractItemView *>(widget)) {
        for (QWidget *sub : {view->viewport(), static_cast<QWidget *>(view->verticalScrollBar()), static_cast<QWidget *>(view->horizontalScrollBar())}) {
            if (sub) {
                sub->removeEventFilter(this);
                restoreWidgetState(sub);
            }
        }
    }
}

bool PopupHelper::isRegistered(const QWidget *widget) const
{
    return widget && m_entries.contains(static_cast<const QObject *>(widget));
}

bool PopupHelper::hasSavedState(const QWidget *widget) const
{
    return widget && m_savedStates.contains(static_cast<const QObject *>(widget));
}

bool PopupHelper::shouldBypassBaseAppFilter(const QObject *watched) const
{
    if (!watched) {
        return false;
    }
    if (const auto *win = qobject_cast<const QWindow *>(watched)) {
        return entryForWindow(win) != nullptr;
    }
    if (const auto *w = qobject_cast<const QWidget *>(watched)) {
        return isManagedPopup(w) || isComboPopupChild(w) || isRegistered(w);
    }
    return false;
}

bool PopupHelper::isBlurEnabled(const QWidget *widget) const
{
    const PopupEntry *entry = widget ? m_entries.value(static_cast<const QObject *>(widget), nullptr) : nullptr;
    return entry ? entry->blurEnabled : false;
}

QRegion PopupHelper::blurRegion(const QWidget *widget) const
{
    const PopupEntry *entry = widget ? m_entries.value(static_cast<const QObject *>(widget), nullptr) : nullptr;
    return entry ? entry->blurRegion : QRegion();
}

KWindowShadow *PopupHelper::shadowFor(const QWidget *widget) const
{
    const PopupEntry *entry = widget ? m_entries.value(static_cast<const QObject *>(widget), nullptr) : nullptr;
    return entry ? entry->shadow.data() : nullptr;
}

bool PopupHelper::isShadowActive(const QWidget *widget) const
{
    const PopupEntry *entry = widget ? m_entries.value(static_cast<const QObject *>(widget), nullptr) : nullptr;
    return entry ? entry->shadowActive : false;
}

int PopupHelper::shadowCreationCount() const
{
    return m_shadowCreationCount;
}

int PopupHelper::cachedTileSetCount() const
{
    return m_tileCache.size();
}

PopupHelper::PopupEntry *PopupHelper::entryForWindow(const QWindow *window) const
{
    if (!window) {
        return nullptr;
    }
    for (PopupEntry *entry : std::as_const(m_entries)) {
        if (entry->window == window) {
            return entry;
        }
    }
    return nullptr;
}

QWidget *PopupHelper::comboContainerForChild(const QWidget *child) const
{
    QWidget *container = comboPopupContainerFor(child);
    return (container && isRegistered(container)) ? container : nullptr;
}

bool PopupHelper::eventFilter(QObject *watched, QEvent *event)
{
    if (auto *window = qobject_cast<QWindow *>(watched)) {
        PopupEntry *entry = entryForWindow(window);
        if (!entry || !entry->widget) {
            return QObject::eventFilter(watched, event);
        }
        if (event->type() == QEvent::PlatformSurface) {
            const auto *surfaceEvent = static_cast<QPlatformSurfaceEvent *>(event);
            if (surfaceEvent->surfaceEventType() == QPlatformSurfaceEvent::SurfaceAboutToBeDestroyed) {
                destroyShadow(entry, false);
            } else if (surfaceEvent->surfaceEventType() == QPlatformSurfaceEvent::SurfaceCreated) {
                syncWindowEffects(entry, entry->widget->isVisible());
            }
        } else if (event->type() == QEvent::DevicePixelRatioChange) {
            syncWindowEffects(entry, false);
            if (entry->widget->isVisible()) {
                entry->widget->update();
            }
        }
        return QObject::eventFilter(watched, event);
    }

    auto *widget = qobject_cast<QWidget *>(watched);
    if (!widget) {
        return QObject::eventFilter(watched, event);
    }

    if (PopupEntry *entry = m_entries.value(static_cast<const QObject *>(widget), nullptr)) {
        switch (event->type()) {
        case QEvent::Paint:
            break;
        case QEvent::Hide:
            destroyShadow(entry, false);
            break;
        case QEvent::WinIdChange:
        case QEvent::Show:
            applyPopupAttributes(widget);
            detachBaseFilters(widget);
            syncWindowEffects(entry, widget->isVisible());
            break;
        case QEvent::Resize:
            if (!widget->mask().isEmpty()) {
                widget->clearMask();
            }
            syncWindowEffects(entry, false);
            break;
        case QEvent::DevicePixelRatioChange:
            syncWindowEffects(entry, false);
            widget->update();
            if (isComboPopupContainer(widget)) {
                for (QAbstractItemView *view : widget->findChildren<QAbstractItemView *>()) {
                    view->update();
                    if (view->viewport()) {
                        view->viewport()->update();
                    }
                }
            }
            break;
        case QEvent::PaletteChange:
        case QEvent::StyleChange:
            if (!m_updatingPalette) {
                if (event->type() == QEvent::StyleChange && hasCustomStyleSheet(widget)) {
                    unregisterWidget(widget);
                    return QObject::eventFilter(watched, event);
                }
                applyPopupAttributes(widget);
                if (event->type() == QEvent::StyleChange) {
                    detachBaseFilters(widget);
                }
                syncWindowEffects(entry, widget->isVisible());
            }
            break;
        case QEvent::ChildAdded:
            if (isComboPopupContainer(widget)) {
                applyPopupAttributes(widget);
            }
            break;
        default:
            break;
        }
    } else if (QWidget *container = comboContainerForChild(widget)) {
        if (event->type() == QEvent::PaletteChange || event->type() == QEvent::StyleChange || event->type() == QEvent::Show) {
            if (!m_updatingPalette) {
                if (event->type() == QEvent::StyleChange && hasCustomStyleSheet(container)) {
                    unregisterWidget(container);
                    return QObject::eventFilter(watched, event);
                }
                configureComboChild(widget);
                if (PopupEntry *containerEntry = m_entries.value(static_cast<const QObject *>(container), nullptr)) {
                    syncWindowEffects(containerEntry, container->isVisible());
                }
            }
        }
    }

    return QObject::eventFilter(watched, event);
}

void PopupHelper::syncWindowEffects(PopupEntry *entry, bool createShadow)
{
    if (!entry || !entry->widget) {
        return;
    }

    QWidget *widget = entry->widget.data();
    QWindow *win = widget->windowHandle();
    const bool newWindow = (entry->window != win);
    if (entry->window && newWindow) {
        entry->window->removeEventFilter(this);
        destroyShadow(entry, true);
    }
    entry->window = win;
    if (!win) {
        entry->blurEnabled = false;
        entry->blurRegion = QRegion();
        return;
    }

    if (newWindow) {
        detachBaseFilters(win);
        win->removeEventFilter(this);
        win->installEventFilter(this);
    }

    if (newWindow || createShadow) {
        // Clear any stale non-PlasmaFusion shadow (e.g. if widget switched style at runtime).
        const QList<KWindowShadow *> existingShadows = win->findChildren<KWindowShadow *>();
        for (KWindowShadow *other : existingShadows) {
            if (other && other != entry->shadow.data() && other->objectName() != QLatin1String("PlasmaFusionPopupShadow")) {
                other->destroy();
                other->deleteLater();
            }
        }
    }

    QStyleOption opt;
    opt.initFrom(widget);
    const bool isTip = isTooltipPopup(widget);
    const PopupTokens pt = resolveTokens(&opt, widget, m_config, isTip);
    const int radius = isTip ? 8 : 14;

    const QRegion region = pt.shouldBlur ? roundedBlurRegion(QRect(QPoint(0, 0), widget->size()), radius) : QRegion();
    if (win->handle() != nullptr) {
        KWindowEffects::enableBlurBehind(win, pt.shouldBlur, region);
    }
    entry->blurEnabled = pt.shouldBlur;
    entry->blurRegion = region;

    const bool readyForShadow = widget->isVisible() && win->handle() != nullptr;
    if (!readyForShadow) {
        destroyShadow(entry, false);
        return;
    }

    const bool wasActive = entry->shadowActive;
    if (!createShadow && !wasActive) {
        return;
    }

    const bool profileChanged = !entry->shadow || entry->shadow->window() != win || entry->shadowDark != pt.dark || entry->shadowRadius != radius;
    if (profileChanged) {
        const bool deleteExisting = entry->shadow && entry->shadow->parent() != win;
        destroyShadow(entry, deleteExisting);
        if (!entry->shadow) {
            auto *shadow = new KWindowShadow(win);
            shadow->setObjectName(QStringLiteral("PlasmaFusionPopupShadow"));
            entry->shadow = shadow;
        }

        const ShadowTileSet &tiles = tileSetFor(pt.dark, radius);
        entry->shadow->setTopLeftTile(tiles.topLeft);
        entry->shadow->setTopTile(tiles.top);
        entry->shadow->setTopRightTile(tiles.topRight);
        entry->shadow->setRightTile(tiles.right);
        entry->shadow->setBottomRightTile(tiles.bottomRight);
        entry->shadow->setBottomTile(tiles.bottom);
        entry->shadow->setBottomLeftTile(tiles.bottomLeft);
        entry->shadow->setLeftTile(tiles.left);
        entry->shadow->setPadding(tiles.padding);
        entry->shadow->setWindow(win);
        entry->shadowDark = pt.dark;
        entry->shadowRadius = radius;
    }

    if (entry->shadow && !entry->shadowActive) {
        entry->shadow->create();
        entry->shadowActive = true;
        ++m_shadowCreationCount;
    }
}

void PopupHelper::updateAllPopups()
{
    const QList<const QObject *> keys = m_entries.keys();
    for (const QObject *key : keys) {
        PopupEntry *entry = m_entries.value(key, nullptr);
        if (!entry || !entry->widget) {
            continue;
        }
        syncWindowEffects(entry, false);
        if (!entry->widget->isVisible()) {
            continue;
        }
        entry->widget->update();
        if (isComboPopupContainer(entry->widget.data())) {
            for (QAbstractItemView *view : entry->widget->findChildren<QAbstractItemView *>()) {
                view->update();
                if (view->viewport()) {
                    view->viewport()->update();
                }
            }
        }
    }
}

const PopupHelper::ShadowTileSet &PopupHelper::tileSetFor(bool dark, int radius)
{
    const int cacheKey = (dark ? 100 : 0) + radius;
    auto it = m_tileCache.constFind(cacheKey);
    if (it != m_tileCache.constEnd()) {
        return *it;
    }

    const bool isTip = (radius <= 8);
    const QColor shadowColor = dark ? QColor(Qt::black) : s_ink;
    const qreal ambientOpacity = isTip ? (dark ? 0.30 : 0.12) : (dark ? 0.48 : 0.15);
    const int ambientBlur = isTip ? 12 : 44;
    const int ambientDy = isTip ? 4 : 18;
    const qreal contactOpacity = isTip ? (dark ? 0.22 : 0.08) : (dark ? 0.34 : 0.09);
    const int contactBlur = isTip ? 4 : 10;
    const int contactDy = isTip ? 1 : 3;

    const int reach1 = int(std::ceil(3.0 * (ambientBlur / 2.0)));
    const int reach2 = int(std::ceil(3.0 * (contactBlur / 2.0)));
    const int maxReach = std::max(reach1, reach2);
    const int maxDy = std::max(std::abs(ambientDy), std::abs(contactDy));

    const int padL = maxReach;
    const int padR = maxReach;
    const int padT = std::max({0, reach1 - ambientDy, reach2 - contactDy});
    const int padB = std::max({0, reach1 + ambientDy, reach2 + contactDy});

    const int c = radius;
    const int box = 2 * (maxReach + maxDy + c + 2) + 1;
    const int w = padL + box + padR;
    const int h = padT + box + padB;
    const QRectF frame(padL, padT, box, box);

    const std::vector<float> buf1 = renderLayerMask(w, h, frame, radius, ambientDy, ambientBlur);
    const std::vector<float> buf2 = renderLayerMask(w, h, frame, radius, contactDy, contactBlur);

    QImage image(w, h, QImage::Format_ARGB32_Premultiplied);
    const qreal r = shadowColor.redF();
    const qreal g = shadowColor.greenF();
    const qreal b = shadowColor.blueF();
    for (int y = 0; y < h; ++y) {
        auto *line = reinterpret_cast<QRgb *>(image.scanLine(y));
        for (int x = 0; x < w; ++x) {
            const size_t idx = size_t(y) * w + x;
            const qreal a1 = std::clamp<qreal>(buf1[idx] * ambientOpacity, 0.0, 1.0);
            const qreal a2 = std::clamp<qreal>(buf2[idx] * contactOpacity, 0.0, 1.0);
            const qreal a = 1.0 - (1.0 - a1) * (1.0 - a2);
            line[x] = qRgba(int(std::lround(r * a * 255.0)), int(std::lround(g * a * 255.0)), int(std::lround(b * a * 255.0)), int(std::lround(a * 255.0)));
        }
    }

    // Cut out the popup interior cleanly so translucent surfaces never double-darken.
    {
        QPainter painter(&image);
        painter.setRenderHint(QPainter::Antialiasing, true);
        painter.setPen(Qt::NoPen);
        painter.setBrush(Qt::black);
        painter.setCompositionMode(QPainter::CompositionMode_DestinationOut);
        painter.drawRoundedRect(frame, radius, radius);
    }

    const int mx = w / 2;
    const int my = h / 2;
    ShadowTileSet set;
    set.padding = QMargins(padL, padT, padR, padB);
    set.topLeft = makeTile(image.copy(0, 0, padL + c, padT + c));
    set.top = makeTile(image.copy(mx, 0, 1, padT));
    set.topRight = makeTile(image.copy(w - padR - c, 0, padR + c, padT + c));
    set.right = makeTile(image.copy(w - padR, my, padR, 1));
    set.bottomRight = makeTile(image.copy(w - padR - c, h - padB - c, padR + c, padB + c));
    set.bottom = makeTile(image.copy(mx, h - padB, 1, padB));
    set.bottomLeft = makeTile(image.copy(0, h - padB - c, padL + c, padB + c));
    set.left = makeTile(image.copy(0, my, padL, 1));

    return *m_tileCache.insert(cacheKey, set);
}

void drawPopupSurface(QPainter *painter, const QRect &rawRect, const PopupTokens &tokens)
{
    paintPopupSurfaceImpl(painter, rawRect, tokens, true);
}

void drawPopupFrame(QPainter *painter, const QRect &rawRect, const PopupTokens &tokens)
{
    paintPopupSurfaceImpl(painter, rawRect, tokens, false);
}

bool drawMenuItem(const QProxyStyle *style, const QStyleOptionMenuItem *option, QPainter *painter, const QWidget *widget, const StyleConfig *config)
{
    if (!option || !painter) {
        return false;
    }
    if (option->menuItemType == QStyleOptionMenuItem::EmptyArea) {
        return true;
    }
    if (option->menuItemType == QStyleOptionMenuItem::Scroller) {
        return drawMenuScroller(painter, option, widget, config);
    }
    if (option->menuItemType == QStyleOptionMenuItem::TearOff) {
        return drawMenuTearoff(painter, option, widget, config);
    }

    const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);

    if (option->menuItemType == QStyleOptionMenuItem::Separator) {
        const QRectF r(option->rect);
        if (option->text.isEmpty() && option->icon.isNull()) {
            const qreal dpr = 1.0 / dpx(painter);
            const qreal hl = hairline(dpr);
            const qreal y = snapStrokeCenter(painter, r.center().y(), hl, Qt::Vertical);
            painter->save();
            painter->setPen(QPen(pt.border, hl));
            painter->drawLine(QPointF(r.left() + 8.0, y), QPointF(r.right() - 8.0, y));
            painter->restore();
        } else {
            painter->save();
            painter->setFont(sectionFontFor(option->font));
            painter->setPen(pt.mutedText);
            const QRect textRect = option->rect.adjusted(10, 0, -10, 0);
            painter->drawText(textRect, Qt::AlignVCenter | (option->direction == Qt::RightToLeft ? Qt::AlignRight : Qt::AlignLeft), option->text);
            painter->restore();
        }
        return true;
    }

    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const bool selected = enabled && option->state.testFlag(QStyle::State_Selected);
    const bool rtl = option->direction == Qt::RightToLeft;

    QColor effectiveBg = pt.opaqueBg;
    if (selected) {
        const QRectF pillRect = QRectF(option->rect).adjusted(0.0, 1.0, 0.0, -1.0);
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);
        painter->setPen(Qt::NoPen);
        painter->setBrush(pt.selectedBg);
        painter->drawRoundedRect(pillRect, 8.0, 8.0);
        painter->restore();

        effectiveBg = pt.selectedBg.alpha() == 255 ? pt.selectedBg : mixColors(pt.opaqueBg, pt.selectedBg, pt.selectedBg.alphaF());
    }

    const bool preferLighter = StyleConfig::relativeLuminance(effectiveBg) < 0.18;
    const QColor fg = !enabled ? pt.disabledText : ensureContrast(selected ? pt.selectedText : pt.text, effectiveBg, 4.5, preferLighter);
    const QColor shortcutFg = !enabled ? pt.disabledText : (selected ? fg : ensureContrast(pt.mutedText, effectiveBg, 4.5, preferLighter));

    constexpr int hPad = 10;
    const bool hasCheckCol = option->menuHasCheckableItems || option->checkType != QStyleOptionMenuItem::NotCheckable;
    const int checkColW = hasCheckCol ? 20 : 0;
    int iconExtent = 16;
    const int iconSlotW = menuItemIconSlotWidth(style, option, widget, &iconExtent);
    const int iconColW = iconSlotW > 0 ? iconSlotW + 6 : 0;
    constexpr int arrowColW = 16;

    int x = option->rect.left() + hPad;
    if (hasCheckCol) {
        const QRect checkRect = QStyle::visualRect(option->direction, option->rect, QRect(x, option->rect.top(), 16, option->rect.height()));
        if (option->checked) {
            painter->save();
            painter->setRenderHint(QPainter::Antialiasing, true);
            if (option->checkType == QStyleOptionMenuItem::Exclusive) {
                painter->setPen(Qt::NoPen);
                painter->setBrush(fg);
                painter->drawEllipse(QRectF(checkRect).center(), 3.2, 3.2);
            } else {
                const QPointF c = QRectF(checkRect).center();
                QPainterPath mark;
                mark.moveTo(c.x() - 4.2, c.y() + 0.2);
                mark.lineTo(c.x() - 1.2, c.y() + 3.4);
                mark.lineTo(c.x() + 4.4, c.y() - 3.2);
                painter->setPen(QPen(fg, 1.8, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
                painter->setBrush(Qt::NoBrush);
                painter->drawPath(mark);
            }
            painter->restore();
        }
        x += checkColW;
    }

    if (iconColW > 0) {
        const QRect iconRect = QStyle::visualRect(option->direction, option->rect, QRect(x, option->rect.top(), iconSlotW, option->rect.height()));
        if (!option->icon.isNull()) {
            const QIcon::Mode mode = !enabled ? QIcon::Disabled : (selected ? QIcon::Active : QIcon::Normal);
            const QIcon::State state = option->checked ? QIcon::On : QIcon::Off;
            const qreal dpr = 1.0 / dpx(painter);
            const QPixmap pix = option->icon.pixmap(QSize(iconExtent, iconExtent), dpr, mode, state);
            const QSizeF logicalSize = pix.deviceIndependentSize();
            const QRectF iconRectF(iconRect);
            const QPointF topLeft =
                snapPointToDevicePixel(painter,
                                       QPointF(iconRectF.center().x() - logicalSize.width() * 0.5, iconRectF.center().y() - logicalSize.height() * 0.5));
            painter->drawPixmap(topLeft, pix);
        }
        x += iconColW;
    }

    int rightX = option->rect.right() + 1 - hPad;
    const QRect arrowRect = QStyle::visualRect(option->direction, option->rect, QRect(rightX - 12, option->rect.top(), 12, option->rect.height()));
    rightX -= arrowColW;

    if (option->menuItemType == QStyleOptionMenuItem::SubMenu) {
        drawChevron(painter, QRectF(arrowRect), 10.0, rtl ? 3 : 2, fg, 1.7);
    }

    QString labelText;
    QString shortcutText;
    splitMenuItemText(option->text, &labelText, &shortcutText);

    QFont itemFont = option->font;
    if (option->menuItemType == QStyleOptionMenuItem::DefaultItem) {
        itemFont.setBold(true);
    }

    if (!shortcutText.isEmpty()) {
        const int scWidth = std::max(option->reservedShortcutWidth, QFontMetrics(itemFont).horizontalAdvance(shortcutText));
        const QRect scRect = QStyle::visualRect(option->direction, option->rect, QRect(rightX - scWidth, option->rect.top(), scWidth, option->rect.height()));
        rightX -= (scWidth + 12);

        painter->save();
        painter->setFont(itemFont);
        painter->setPen(shortcutFg);
        painter->drawText(scRect, Qt::AlignVCenter | (rtl ? Qt::AlignLeft : Qt::AlignRight), shortcutText);
        painter->restore();
    }

    const int labelW = std::max(0, rightX - x);
    if (labelW > 0 && !labelText.isEmpty()) {
        const QRect labelRect = QStyle::visualRect(option->direction, option->rect, QRect(x, option->rect.top(), labelW, option->rect.height()));
        const int mnemonicFlag = (!style || style->styleHint(QStyle::SH_UnderlineShortcut, option, widget)) ? Qt::TextShowMnemonic : Qt::TextHideMnemonic;
        painter->save();
        painter->setFont(itemFont);
        painter->setPen(fg);
        painter->drawText(labelRect, Qt::AlignVCenter | Qt::TextSingleLine | mnemonicFlag | (rtl ? Qt::AlignRight : Qt::AlignLeft), labelText);
        painter->restore();
    }

    return true;
}

bool drawMenuScroller(QPainter *painter, const QStyleOptionMenuItem *option, const QWidget *widget, const StyleConfig *config)
{
    if (!option || !painter) {
        return false;
    }
    const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);
    const bool enabled = option->state.testFlag(QStyle::State_Enabled);
    const bool selected = enabled && option->state.testFlag(QStyle::State_Selected);

    if (selected) {
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing, true);
        painter->setPen(Qt::NoPen);
        painter->setBrush(pt.hoverBg);
        painter->drawRoundedRect(QRectF(option->rect).adjusted(2.0, 1.0, -2.0, -1.0), 6.0, 6.0);
        painter->restore();
    }

    const int dir = option->state.testFlag(QStyle::State_UpArrow) ? 1 : 0;
    drawChevron(painter, QRectF(option->rect), 10.0, dir, enabled ? pt.text : pt.disabledText, 1.7);
    return true;
}

bool drawMenuTearoff(QPainter *painter, const QStyleOptionMenuItem *option, const QWidget *widget, const StyleConfig *config)
{
    if (!option || !painter) {
        return false;
    }
    const PopupTokens pt = PopupHelper::resolveTokens(option, widget, config, false);
    const qreal dpr = 1.0 / dpx(painter);
    const qreal hl = hairline(dpr);
    painter->save();
    QPen pen(pt.border, hl, Qt::DashLine);
    painter->setPen(pen);
    const qreal y = snapStrokeCenter(painter, QRectF(option->rect).center().y(), hl, Qt::Vertical);
    painter->drawLine(QPointF(option->rect.left() + 8.0, y), QPointF(option->rect.right() - 8.0, y));
    painter->restore();
    return true;
}

QSize menuItemSizeFromContents(const QProxyStyle *style, const QStyleOptionMenuItem *option, const QSize &contentsSize, const QWidget *widget)
{
    if (!option) {
        return contentsSize;
    }
    if (option->menuItemType == QStyleOptionMenuItem::Separator) {
        if (option->text.isEmpty() && option->icon.isNull()) {
            return QSize(16, 9);
        }
        const QFontMetrics secFm(sectionFontFor(option->font));
        return QSize(std::max({contentsSize.width() + 24, secFm.horizontalAdvance(option->text) + 20, 80}),
                     std::max({contentsSize.height() + 8, secFm.height() + 8, 28}));
    }
    if (option->menuItemType == QStyleOptionMenuItem::Scroller) {
        return QSize(std::max(contentsSize.width(), 40), std::max(contentsSize.height(), 20));
    }
    if (option->menuItemType == QStyleOptionMenuItem::TearOff) {
        return QSize(std::max(contentsSize.width(), 40), 12);
    }

    QFont itemFont = option->font;
    if (option->menuItemType == QStyleOptionMenuItem::DefaultItem) {
        itemFont.setBold(true);
    }
    const QFontMetrics fm(itemFont);

    QString labelText;
    QString shortcutText;
    splitMenuItemText(option->text, &labelText, &shortcutText);

    const int checkColW = (option->menuHasCheckableItems || option->checkType != QStyleOptionMenuItem::NotCheckable) ? 20 : 0;
    const int iconSlotW = menuItemIconSlotWidth(style, option, widget);
    const int iconColW = iconSlotW > 0 ? iconSlotW + 6 : 0;
    const int labelW = fm.size(Qt::TextShowMnemonic, labelText).width();
    const int scWidth = shortcutText.isEmpty() ? 0 : std::max(option->reservedShortcutWidth, fm.horizontalAdvance(shortcutText));
    const int shortcutW = shortcutText.isEmpty() ? 0 : (16 + scWidth);
    const int totalW = 10 + checkColW + iconColW + labelW + shortcutW + 16 + 10;
    const int totalH = std::max({32, contentsSize.height(), fm.height() + 10});
    return QSize(std::max(totalW, contentsSize.width()), totalH);
}

} // namespace PlasmaFusion
