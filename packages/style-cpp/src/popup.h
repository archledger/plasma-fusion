/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include "config.h"

#include <QColor>
#include <QHash>
#include <QMargins>
#include <QMetaObject>
#include <QObject>
#include <QPalette>
#include <QPointer>
#include <QRegion>
#include <QSize>

#include <KWindowShadow>
#include <KWindowShadowTile>

class QPainter;
class QProxyStyle;
class QRect;
class QStyle;
class QStyleOption;
class QStyleOptionMenuItem;
class QWidget;
class QWindow;

namespace PlasmaFusion
{

struct PopupTokens {
    bool dark = true;
    bool highContrast = false;
    bool solid = false;
    bool shouldBlur = true;
    qreal radius = 14.0;
    QColor opaqueBg;
    QColor background;
    QColor border;
    QColor topRim;
    QColor text;
    QColor mutedText;
    QColor disabledText;
    QColor selectedBg;
    QColor selectedText;
    QColor hoverBg;
};

// Manages 14 px rounded translucent popups (QMenu, QComboBoxPrivateContainer, QTipLabel),
// detaching Breeze's ShadowHelper/event filters, attaching dual-layer KWindowShadow tiles,
// and dynamically toggling KWindowEffects::enableBlurBehind via StyleConfig::glassChanged.
class PopupHelper : public QObject
{
    Q_OBJECT

public:
    explicit PopupHelper(const StyleConfig *config, QStyle *baseStyle = nullptr, QObject *parent = nullptr);
    ~PopupHelper() override;

    void setBaseStyle(QStyle *baseStyle);

    static bool isComboPopupContainer(const QWidget *widget);
    static bool isTooltipPopup(const QWidget *widget);
    static bool isManagedPopup(const QWidget *widget);
    static bool isComboPopupChild(const QWidget *widget);
    static bool hasCustomStyleSheet(const QWidget *widget);
    static QWidget *comboPopupContainerFor(const QWidget *widget);
    static QRegion roundedBlurRegion(const QRect &rect, int radius);
    static PopupTokens resolveTokens(const QStyleOption *option, const QWidget *widget, const StyleConfig *config, bool isTooltip);

    void registerWidget(QWidget *widget);
    void configureComboChild(QWidget *child);
    void unregisterWidget(QWidget *widget);

    bool isRegistered(const QWidget *widget) const;
    bool hasSavedState(const QWidget *widget) const;
    bool shouldBypassBaseAppFilter(const QObject *watched) const;
    bool isBlurEnabled(const QWidget *widget) const;
    QRegion blurRegion(const QWidget *widget) const;
    KWindowShadow *shadowFor(const QWidget *widget) const;
    bool isShadowActive(const QWidget *widget) const;
    int shadowCreationCount() const;
    int cachedTileSetCount() const;

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    struct ShadowTileSet {
        QMargins padding;
        KWindowShadowTile::Ptr topLeft;
        KWindowShadowTile::Ptr top;
        KWindowShadowTile::Ptr topRight;
        KWindowShadowTile::Ptr right;
        KWindowShadowTile::Ptr bottomRight;
        KWindowShadowTile::Ptr bottom;
        KWindowShadowTile::Ptr bottomLeft;
        KWindowShadowTile::Ptr left;
    };

    struct SavedWidgetState {
        bool translucentBackground = false;
        bool noSystemBackground = false;
        bool opaquePaintEvent = false;
        bool autoFillBackground = false;
        bool hover = false;
        bool hadSetPalette = false;
        bool paletteOverridden = false;
        QPalette palette;
        QMetaObject::Connection destroyedConn;
    };

    struct PopupEntry {
        QPointer<QWidget> widget;
        QPointer<QWindow> window;
        QPointer<KWindowShadow> shadow;
        QMetaObject::Connection destroyedConn;
        bool blurEnabled = false;
        QRegion blurRegion;
        bool shadowDark = true;
        int shadowRadius = 14;
        bool shadowActive = false;
    };

    void detachBaseFilters(QObject *target) const;
    void saveWidgetState(QWidget *widget);
    void restoreWidgetState(QWidget *widget);
    void destroyShadow(PopupEntry *entry, bool deleteObject);
    void cleanupEntry(PopupEntry *entry, bool widgetAlive);
    void applyPopupAttributes(QWidget *widget);
    void syncWindowEffects(PopupEntry *entry, bool createShadow);
    void updateAllPopups();
    const ShadowTileSet &tileSetFor(bool dark, int radius);
    PopupEntry *entryForWindow(const QWindow *window) const;
    QWidget *comboContainerForChild(const QWidget *child) const;

    const StyleConfig *m_config = nullptr;
    QPointer<QStyle> m_baseStyle;
    QHash<const QObject *, PopupEntry *> m_entries;
    QHash<const QObject *, SavedWidgetState> m_savedStates;
    QHash<int, ShadowTileSet> m_tileCache;
    int m_shadowCreationCount = 0;
    bool m_updatingPalette = false;
};

void drawPopupSurface(QPainter *painter, const QRect &rawRect, const PopupTokens &tokens);
void drawPopupFrame(QPainter *painter, const QRect &rawRect, const PopupTokens &tokens);
bool drawMenuItem(const QProxyStyle *style, const QStyleOptionMenuItem *option, QPainter *painter, const QWidget *widget, const StyleConfig *config);
bool drawMenuScroller(QPainter *painter, const QStyleOptionMenuItem *option, const QWidget *widget, const StyleConfig *config);
bool drawMenuTearoff(QPainter *painter, const QStyleOptionMenuItem *option, const QWidget *widget, const StyleConfig *config);
QSize menuItemSizeFromContents(const QProxyStyle *style, const QStyleOptionMenuItem *option, const QSize &contentsSize, const QWidget *widget = nullptr);

} // namespace PlasmaFusion
