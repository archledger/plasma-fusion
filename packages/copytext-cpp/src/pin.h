// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QDateTime>
#include <QImage>
#include <QList>
#include <QMargins>
#include <QObject>
#include <QPointer>
#include <QRectF>
#include <QSize>
#include <QString>

#include <memory>

class PinImages;
class QQmlComponent;
class QQmlEngine;
class QQuickWindow;
class QScreen;

// Returns a collision-safe PNG path in directory: plasma-fusion-pin-YYYYMMDD-HHMMSS.png,
// appending -1, -2, ... if a file with that name already exists.
QString uniquePinSavePath(const QString &directory, const QDateTime &timestamp);

// Saves image atomically as PNG using QSaveFile into directory (creating it if needed).
// Returns the saved file path on success, or an empty string on failure.
QString savePinImageAtomic(const QImage &image, const QString &directory, const QDateTime &timestamp = QDateTime::currentDateTime());

// Manages floating Pin-to-Screen LayerTop screenshot windows with its own image://pin/<id>
// provider, completely decoupled from Overlay's full-screen capture buffers.
class PinManager : public QObject
{
    Q_OBJECT
public:
    static constexpr int kMaxPins = 8;
    static constexpr qint64 kMaxTotalBytes = 96LL * 1024 * 1024;
    static constexpr qreal kMinZoom = 0.25;
    static constexpr qreal kMaxZoom = 4.0;
    static constexpr qreal kMinOpacity = 0.30;
    static constexpr qreal kMaxOpacity = 1.00;
    static constexpr qreal kOpacityStep = 0.10;

    // When engine is null, PinManager creates and owns a localized QQmlEngine (used in unit tests).
    explicit PinManager(QQmlEngine *engine = nullptr, QObject *parent = nullptr);
    ~PinManager() override;

    // Pins cropped native pixels at logicalArea on origin screen. Returns positive pin id, or -1
    // when refused (null image or single crop exceeding kMaxTotalBytes).
    int pin(const QImage &image, const QRectF &logicalArea, QScreen *screen);

    int pinCount() const
    {
        return m_pins.size();
    }
    qint64 totalBytes() const
    {
        return m_totalBytes;
    }
    QList<int> pinIds() const;
    QQuickWindow *windowForPin(int id) const;
    QMargins pinMargins(int id) const;
    QSize pinSize(int id) const;
    qreal pinZoom(int id) const;
    qreal pinOpacity(int id) const;

public Q_SLOTS:
    void movePin(int id, qreal dx, qreal dy);
    void resetDragAccum(int id);
    void zoomPin(int id, qreal factor);
    void resetZoom(int id);
    void adjustOpacity(int id, qreal delta);
    void cycleOpacity(int id);
    void copyPin(int id);
    QString savePin(int id, const QString &directoryOverride = {});
    void closePin(int id);
    void closeAllPins();
    void updateScreenGeometry(QScreen *screen, const QRect &geometry);

Q_SIGNALS:
    void pinCountChanged();
    void osdMessage(const QString &icon, const QString &text);

private Q_SLOTS:
    void onScreenGeometryChanged(const QRect &geometry);

private:
    struct PinEntry {
        int id = 0;
        QImage image;
        qint64 bytes = 0;
        QPointer<QQuickWindow> window;
        QPointer<QScreen> screen;
        QRect screenGeom;
        QSize baseSize;
        QSize currentSize;
        int left = 0;
        int top = 0;
        qreal accumX = 0.0;
        qreal accumY = 0.0;
        qreal zoom = 1.0;
        qreal opacity = 1.0;
    };

    PinEntry *findPin(int id);
    const PinEntry *findPin(int id) const;
    void applyGeometry(PinEntry &entry);
    void notifyOsd(const QString &icon, const QString &text);

    std::unique_ptr<QQmlEngine> m_ownedEngine;
    QPointer<QQmlEngine> m_engine;
    QQmlComponent *m_component = nullptr;
    PinImages *m_images = nullptr; // owned by m_engine
    QList<PinEntry> m_pins;
    qint64 m_totalBytes = 0;
    int m_nextId = 0;
    bool m_destroying = false;
};
