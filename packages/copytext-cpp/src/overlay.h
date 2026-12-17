// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include "barcode.h"
#include "capture.h"
#include "colorpicker.h"

#include <QElapsedTimer>
#include <QFutureWatcher>
#include <QHash>
#include <QImage>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QQmlEngine>
#include <QRectF>
#include <QString>

class CaptureImages;
class LoupeImages;
class OcrLanguageStore;
class PinManager;
class QQmlComponent;
class QQuickWindow;

// The selection overlay (CopyText board), on the session bus as org.plasmafusion.CopyTextOverlay:
// Start() opens in "ocr" mode (100% backward-compatible); StartMode(mode) opens in "ocr", "pin",
// "color", or "qr". Esc ends the overlay without side effects.
class Overlay : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.plasmafusion.CopyTextOverlay")
public:
    explicit Overlay(QObject *parent = nullptr);
    ~Overlay() override;

    static QString normalizeMode(const QString &mode);

    QString mode() const
    {
        return m_mode;
    }
    ColorFormat colorFormat() const
    {
        return m_colorFormat;
    }
    PinManager *pinManager() const
    {
        return m_pinManager;
    }
    OcrLanguageStore *ocrLanguageStore() const
    {
        return m_ocrLangs;
    }

public Q_SLOTS:
    Q_SCRIPTABLE void Start();
    Q_SCRIPTABLE void StartMode(const QString &mode);

private Q_SLOTS:
    void chosen(const QString &screenName, const QRectF &area);
    void cancelled();
    void onModeChangedByUser(const QString &mode);
    void onColorFormatCycleRequested();
    void onColorSampleRequested(const QString &screenName, qreal logicalX, qreal logicalY);
    void onColorNudgeRequested(const QString &screenName, int dx, int dy);
    void onColorPicked(const QString &screenName, int nativeX, int nativeY);
    void onLanguageToggled(const QString &code);

private:
    void showAll();
    void closeAll();
    void read(const QImage &area);
    void decodeQr(const QImage &area);
    void fallBack();
    void syncLanguagesToWindows();
    void applyColorSample(const QString &screenName, const QPoint &nativePos, const QPointF &logicalPos);
    void seedInitialColorSample();
    QQuickWindow *windowForScreen(const QString &screenName) const;
    QString helper() const;

    static void copyTextToClipboard(const QString &text);
    static void showPlasmaOsd(const QString &icon, const QString &text);

    QQmlEngine m_engine;
    QQmlComponent *m_component = nullptr;
    CaptureImages *m_images = nullptr;
    LoupeImages *m_loupeImages = nullptr;
    PinManager *m_pinManager = nullptr;
    OcrLanguageStore *m_ocrLangs = nullptr;
    ScreenCapture *m_capture = nullptr; // this Start()'s
    QPointer<QFutureWatcher<BarcodeResult>> m_qrWatcher;
    QHash<QString, QImage> m_pictures;
    QList<QQuickWindow *> m_windows;
    QElapsedTimer m_clock;
    QString m_mode;
    ColorFormat m_colorFormat = ColorFormat::Oklch;
    QString m_activeSampleScreen;
    QPoint m_activeSampleNativePos;
    bool m_hasActiveSample = false;
    int m_waiting = 0;
    int m_serial = 0;
    bool m_active = false;
    bool m_reading = false; // helper OCR or async QR decoding in progress
};
