// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "overlay.h"
#include "area.h"
#include "ocrlang.h"
#include "pin.h"

#include <QClipboard>
#include <QCoreApplication>
#include <QCursor>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDateTime>
#include <QFile>
#include <QGuiApplication>
#include <QProcess>
#include <QQmlComponent>
#include <QQuickImageProvider>
#include <QQuickWindow>
#include <QScreen>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QtConcurrentRun>

#include <KLocalizedQmlContext>
#include <KLocalizedString>
#include <LayerShellQt/Window>

#include <algorithm>

#ifdef __GLIBC__
#include <malloc.h>
#endif

using namespace Qt::StringLiterals;

// The still pictures for the overlay's Image items ("image://capture/SCREEN/SERIAL"; the serial
// keeps Qt Quick from showing a picture of an earlier capture).
class CaptureImages : public QQuickImageProvider
{
public:
    CaptureImages()
        : QQuickImageProvider(QQuickImageProvider::Image)
    {
    }
    QImage requestImage(const QString &id, QSize *size, const QSize &) override
    {
        const QImage image = pictures.value(id.section(u'/', 0, 0));
        if (size) {
            *size = image.size();
        }
        return image;
    }
    QHash<QString, QImage> pictures;
};

// Live 15x15 native-pixel patches for the freeze-zoom color picker loupe
// ("image://capture-loupe/SCREEN/SERIAL/PX/PY").
class LoupeImages : public QQuickImageProvider
{
public:
    LoupeImages()
        : QQuickImageProvider(QQuickImageProvider::Image)
    {
    }
    QImage requestImage(const QString &id, QSize *size, const QSize &) override
    {
        const QStringList parts = id.split(u'/');
        if (parts.size() < 4) {
            return {};
        }
        const QString &screen = parts.at(0);
        const int px = parts.at(2).toInt();
        const int py = parts.at(3).toInt();
        const QImage patch = extractLoupePatch(pictures.value(screen), QPoint(px, py), 15);
        if (size) {
            *size = patch.size();
        }
        return patch;
    }
    QHash<QString, QImage> pictures;
};

QString Overlay::normalizeMode(const QString &mode)
{
    const QString lower = mode.trimmed().toLower();
    if (lower == u"pin"_s || lower == u"color"_s || lower == u"qr"_s || lower == u"ocr"_s) {
        return lower;
    }
    return u"ocr"_s;
}

Overlay::Overlay(QObject *parent)
    : QObject(parent)
    , m_mode(u"ocr"_s)
{
    m_images = new CaptureImages; // the engine owns it
    m_engine.addImageProvider(u"capture"_s, m_images);
    m_loupeImages = new LoupeImages; // the engine owns it
    m_engine.addImageProvider(u"capture-loupe"_s, m_loupeImages);
    KLocalization::setupLocalizedContext(&m_engine);
    m_pinManager = new PinManager(&m_engine, this);
    m_ocrLangs = new OcrLanguageStore(this);
    connect(m_ocrLangs, &OcrLanguageStore::changed, this, &Overlay::syncLanguagesToWindows);
    connect(m_ocrLangs, &OcrLanguageStore::saveFailed, this, [] {
        showPlasmaOsd(u"dialog-error"_s, i18nc("@info OSD message when saving OCR languages fails", "Could not save OCR languages"));
    });
    // Compiled once, now: a capture then only makes its windows.
    m_component = new QQmlComponent(&m_engine, this);
    m_component->loadFromModule("org.plasmafusion.copytextoverlay", "Overlay", QQmlComponent::PreferSynchronous);
    if (m_component->isError()) {
        qWarning().noquote() << "copytext-overlay:" << m_component->errorString();
    }
}

Overlay::~Overlay()
{
    if (m_qrWatcher) {
        m_qrWatcher->disconnect(this);
        if (m_qrWatcher->isRunning()) {
            m_qrWatcher->waitForFinished();
        }
    }
    m_pictures.clear();
    for (QQuickWindow *window : std::as_const(m_windows)) {
        window->close();
        delete window;
    }
    m_windows.clear();
    // Destroy QML consumers before m_engine tears down its image providers and QML types.
    delete m_pinManager;
    m_pinManager = nullptr;
    delete m_component;
    m_component = nullptr;
    m_images->pictures.clear();
    m_loupeImages->pictures.clear();
}

QString Overlay::helper() const
{
    return QCoreApplication::applicationDirPath() + u"/plasma-fusion-copytext"_s;
}

void Overlay::Start()
{
    StartMode(u"ocr"_s);
}

void Overlay::StartMode(const QString &mode)
{
    // A second press while the box is being chosen, or while the helper/QR reader processes the
    // last one, does nothing (as the helper's lock: the helper would drop the second area).
    if (m_active || m_reading) {
        return;
    }
    m_mode = normalizeMode(mode);
    m_active = true;
    m_clock.start();
    m_pictures.clear();
    // Refresh installed OCR languages asynchronously so Start() and Wayland paint never block.
    m_ocrLangs->refresh();
    // A capture of its own for each Start(): what an earlier one still answers (after a failure
    // ended it) is dropped, not kept until the next.
    if (m_capture) {
        m_capture->deleteLater();
    }
    auto *capture = new ScreenCapture(this);
    m_capture = capture;
    connect(capture, &ScreenCapture::captured, this, [this, capture](const QString &screenName, const QImage &image) {
        if (capture != m_capture || !m_active) {
            qInfo().noquote() << "copytext-overlay: a picture of" << screenName << "after the end, dropped";
            return;
        }
        m_pictures.insert(screenName, image);
        if (--m_waiting == 0) {
            showAll();
        }
    });
    connect(capture, &ScreenCapture::failed, this, [this, capture](const QString &screenName, const QString &reason) {
        qWarning().noquote() << "copytext-overlay: no picture of" << screenName << "-" << reason;
        if (capture == m_capture && m_active) {
            const QString failedMode = m_mode;
            m_pictures.clear();
            closeAll();
            if (failedMode == u"ocr"_s) {
                fallBack();
            } else {
                showPlasmaOsd(u"dialog-error"_s, i18nc("@info OSD message when screen capture fails", "Screen capture unavailable"));
            }
        }
    });
    const auto screens = QGuiApplication::screens();
    m_waiting = screens.size();
    for (QScreen *screen : screens) {
        capture->capture(screen->name());
    }
}

void Overlay::showAll()
{
    qInfo().noquote() << "copytext-overlay: pictures in" << m_clock.elapsed() << "ms";
    if (!m_component->isReady()) {
        const QString failedMode = m_mode;
        closeAll();
        if (failedMode == u"ocr"_s) {
            fallBack();
        }
        return;
    }
    ++m_serial;
    m_images->pictures = m_pictures;
    m_loupeImages->pictures = m_pictures;
    const auto screens = QGuiApplication::screens();
    for (QScreen *screen : screens) {
        if (!m_pictures.contains(screen->name())) {
            continue;
        }
        const QImage pic = m_pictures.value(screen->name());
        const qreal dpr = pic.devicePixelRatio() > 0.0 ? pic.devicePixelRatio() : 1.0;
        const QVariantMap properties{
            {u"screenName"_s, screen->name()},
            {u"picture"_s, QUrl(u"image://capture/%1/%2"_s.arg(screen->name()).arg(m_serial))},
        };
        QObject *object = m_component->createWithInitialProperties(properties);
        auto *window = qobject_cast<QQuickWindow *>(object);
        if (!window) {
            qWarning().noquote() << "copytext-overlay: no overlay window on" << screen->name() << "-"
                                 << (object ? u"not a window"_s : m_component->errorString().trimmed());
            delete object;
            continue;
        }
        window->setProperty("managedByHost", true);
        window->setProperty("mode", m_mode);
        window->setProperty("colorFormat", colorFormatId(m_colorFormat));
        window->setProperty("captureDpr", dpr);
        window->setProperty("captureSerial", m_serial);
        window->setProperty("nativeWidth", pic.width());
        window->setProperty("nativeHeight", pic.height());
        window->setProperty("availableLanguages", QVariant::fromValue(m_ocrLangs->availableLanguages()));
        window->setProperty("selectedLanguages", QVariant::fromValue(m_ocrLangs->selectedLanguages()));
        window->setScreen(screen);
        window->setGeometry(screen->geometry());
        // Above everything, the panels too, over the whole screen, with the keyboard (Esc).
        if (auto *layer = LayerShellQt::Window::get(window)) {
            layer->setLayer(LayerShellQt::Window::LayerOverlay);
            layer->setAnchors(
                {LayerShellQt::Window::AnchorTop, LayerShellQt::Window::AnchorBottom, LayerShellQt::Window::AnchorLeft, LayerShellQt::Window::AnchorRight});
            layer->setExclusiveZone(-1);
            layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
            layer->setScope(u"plasma-fusion-copytext"_s);
            layer->setWantsToBeOnActiveScreen(false);
            layer->setScreen(screen);
        }
        connect(window, SIGNAL(chosen(QString, QRectF)), this, SLOT(chosen(QString, QRectF)));
        connect(window, SIGNAL(cancelled()), this, SLOT(cancelled()));
        connect(window, SIGNAL(modeChangedByUser(QString)), this, SLOT(onModeChangedByUser(QString)));
        connect(window, SIGNAL(colorFormatCycleRequested()), this, SLOT(onColorFormatCycleRequested()));
        connect(window, SIGNAL(colorSampleRequested(QString, qreal, qreal)), this, SLOT(onColorSampleRequested(QString, qreal, qreal)));
        connect(window, SIGNAL(colorNudgeRequested(QString, int, int)), this, SLOT(onColorNudgeRequested(QString, int, int)));
        connect(window, SIGNAL(colorPicked(QString, int, int)), this, SLOT(onColorPicked(QString, int, int)));
        connect(window, SIGNAL(languageToggled(QString)), this, SLOT(onLanguageToggled(QString)));
        m_windows.append(window);
        window->show();
    }
    // Not one window: the helper's own way, as on KWin's refusal, rather than a selection that
    // never shows and a Start() that does nothing from then on. "shown in" is said only with a
    // window (the release tests take it as the overlay seen).
    if (m_windows.isEmpty()) {
        qWarning().noquote() << "copytext-overlay: no overlay window, Spectacle's selection instead";
        const QString failedMode = m_mode;
        m_pictures.clear();
        closeAll();
        if (failedMode == u"ocr"_s) {
            fallBack();
        }
        return;
    }
    if (m_mode == u"color"_s) {
        seedInitialColorSample();
    }
    qInfo().noquote() << "copytext-overlay: shown in" << m_clock.elapsed() << "ms at" << QDateTime::currentMSecsSinceEpoch();
}

void Overlay::closeAll()
{
    for (QQuickWindow *window : std::as_const(m_windows)) {
        window->close();
        window->deleteLater();
    }
    m_windows.clear();
    m_images->pictures.clear();
    m_loupeImages->pictures.clear();
    m_activeSampleScreen.clear();
    m_activeSampleNativePos = {};
    m_hasActiveSample = false;
    if (m_active) {
        qInfo().noquote() << "copytext-overlay: closed";
        // It waits for the next capture, maybe for hours: the pictures and the windows' memory go
        // back to the system once the windows are gone (glibc keeps freed memory otherwise).
        QTimer::singleShot(1000, this, [] {
#ifdef __GLIBC__
            malloc_trim(0);
#endif
            QFile status(u"/proc/self/status"_s);
            if (status.open(QIODevice::ReadOnly)) {
                for (const QByteArray &line : status.readAll().split('\n')) {
                    if (line.startsWith("VmRSS:")) {
                        qInfo().noquote() << "copytext-overlay: waiting," << line.mid(6).trimmed();
                    }
                }
            }
        });
    }
    m_active = false;
}

void Overlay::chosen(const QString &screenName, const QRectF &area)
{
    const QString activeMode = m_mode;
    const QImage picture = m_pictures.value(screenName);
    QQuickWindow *overlayWindow = windowForScreen(screenName);
    QScreen *originScreen = nullptr;
    for (QScreen *screen : QGuiApplication::screens()) {
        if (screen->name() == screenName) {
            originScreen = screen;
            break;
        }
    }
    const QSizeF windowSize = overlayWindow ? QSizeF(overlayWindow->size()) : (originScreen ? QSizeF(originScreen->size()) : QSizeF());
    m_pictures.clear();
    closeAll();
    if (picture.isNull()) {
        return;
    }
    // The box is in the window's logical pixels; the picture is native (Tesseract & QR read more).
    const QRect native = nativeArea(area, picture.devicePixelRatio(), picture.rect(), windowSize);
    if (native.isEmpty()) {
        return;
    }
    QImage crop = picture.copy(native);
    if (activeMode == u"pin"_s) {
        crop.setDevicePixelRatio(picture.devicePixelRatio() > 0.0 ? picture.devicePixelRatio() : 1.0);
        m_pinManager->pin(crop, area, originScreen);
        return;
    }
    crop.setDevicePixelRatio(1.0);
    if (activeMode == u"qr"_s) {
        decodeQr(crop);
        return;
    }
    read(crop);
}

void Overlay::cancelled()
{
    m_pictures.clear();
    closeAll();
}

void Overlay::onModeChangedByUser(const QString &mode)
{
    const QString normalized = normalizeMode(mode);
    m_mode = normalized;
    for (QQuickWindow *window : std::as_const(m_windows)) {
        window->setProperty("mode", normalized);
        if (normalized != u"ocr"_s) {
            window->setProperty("languageMenuOpen", false);
        }
    }
    if (normalized == u"color"_s) {
        seedInitialColorSample();
    }
}

void Overlay::onColorFormatCycleRequested()
{
    m_colorFormat = nextColorFormat(m_colorFormat);
    const QString fmtId = colorFormatId(m_colorFormat);
    for (QQuickWindow *window : std::as_const(m_windows)) {
        window->setProperty("colorFormat", fmtId);
        if (window->property("hasSample").toBool()) {
            const QColor sampled = window->property("sampledColor").value<QColor>();
            window->setProperty("sampledColorText", formatColor(sampled, m_colorFormat));
        }
    }
}

void Overlay::onColorSampleRequested(const QString &screenName, qreal logicalX, qreal logicalY)
{
    const QImage pic = m_pictures.value(screenName);
    if (pic.isNull()) {
        return;
    }
    QQuickWindow *window = windowForScreen(screenName);
    const QSizeF windowSize = window ? QSizeF(window->size()) : QSizeF();
    const QPoint nativePos = nativePixelForLogical(pic, QPointF(logicalX, logicalY), windowSize);
    applyColorSample(screenName, nativePos, QPointF(logicalX, logicalY));
}

void Overlay::onColorNudgeRequested(const QString &screenName, int dx, int dy)
{
    // Route keyboard nudges to the centrally active sample's screen when one exists, so pressing
    // arrows while another monitor's overlay holds keyboard focus never jumps the loupe away.
    const QString targetScreen = (m_hasActiveSample && !m_activeSampleScreen.isEmpty()) ? m_activeSampleScreen : screenName;
    const QImage pic = m_pictures.value(targetScreen);
    QQuickWindow *window = windowForScreen(targetScreen);
    if (pic.isNull() || !window) {
        return;
    }
    const bool useActive = m_hasActiveSample && targetScreen == m_activeSampleScreen;
    const int curX = useActive ? m_activeSampleNativePos.x() : pic.width() / 2;
    const int curY = useActive ? m_activeSampleNativePos.y() : pic.height() / 2;
    const int nextX = std::clamp(curX + dx, 0, pic.width() - 1);
    const int nextY = std::clamp(curY + dy, 0, pic.height() - 1);
    const QPointF logicalPos = logicalPosForNativePixel(pic, QPoint(nextX, nextY), QSizeF(window->size()));
    applyColorSample(targetScreen, QPoint(nextX, nextY), logicalPos);
}

void Overlay::onColorPicked(const QString &screenName, int nativeX, int nativeY)
{
    QString targetScreen = screenName;
    QPoint targetPos(nativeX, nativeY);
    if (targetScreen.isEmpty()) {
        if (!m_hasActiveSample) {
            seedInitialColorSample();
        }
        if (!m_hasActiveSample) {
            m_pictures.clear();
            closeAll();
            return;
        }
        targetScreen = m_activeSampleScreen;
        targetPos = m_activeSampleNativePos;
    }
    const QImage pic = m_pictures.value(targetScreen);
    const ColorFormat fmt = m_colorFormat;
    m_pictures.clear();
    closeAll();
    if (pic.isNull()) {
        return;
    }
    const QColor color = sampleNativePixel(pic, targetPos);
    if (!color.isValid()) {
        return;
    }
    const QString formatted = formatColor(color, fmt);
    copyTextToClipboard(formatted);
    showPlasmaOsd(u"color-picker"_s, formatted);
}

void Overlay::onLanguageToggled(const QString &code)
{
    if (m_ocrLangs) {
        m_ocrLangs->toggleLanguage(code);
    }
}

void Overlay::syncLanguagesToWindows()
{
    if (!m_ocrLangs) {
        return;
    }
    const QVariant avail = QVariant::fromValue(m_ocrLangs->availableLanguages());
    const QVariant sel = QVariant::fromValue(m_ocrLangs->selectedLanguages());
    for (QQuickWindow *window : std::as_const(m_windows)) {
        window->setProperty("availableLanguages", avail);
        window->setProperty("selectedLanguages", sel);
    }
}

void Overlay::applyColorSample(const QString &screenName, const QPoint &nativePos, const QPointF &logicalPos)
{
    const QImage pic = m_pictures.value(screenName);
    QQuickWindow *target = windowForScreen(screenName);
    if (pic.isNull() || !target) {
        return;
    }
    const QColor color = sampleNativePixel(pic, nativePos);
    const QString formatted = formatColor(color, m_colorFormat);
    m_activeSampleScreen = screenName;
    m_activeSampleNativePos = nativePos;
    m_hasActiveSample = true;
    const QUrl loupeUrl(u"image://capture-loupe/%1/%2/%3/%4"_s.arg(screenName).arg(m_serial).arg(nativePos.x()).arg(nativePos.y()));
    for (QQuickWindow *window : std::as_const(m_windows)) {
        if (window == target) {
            window->setProperty("sampleNativeX", nativePos.x());
            window->setProperty("sampleNativeY", nativePos.y());
            window->setProperty("pointerX", logicalPos.x());
            window->setProperty("pointerY", logicalPos.y());
            window->setProperty("sampledColor", color);
            window->setProperty("sampledColorText", formatted);
            window->setProperty("loupePicture", loupeUrl);
            window->setProperty("hasSample", true);
        } else {
            window->setProperty("hasSample", false);
        }
    }
}

void Overlay::seedInitialColorSample()
{
    if (m_windows.isEmpty()) {
        return;
    }
    const QPoint cursor = QCursor::pos();
    QQuickWindow *target = nullptr;
    QPointF localPos;
    for (QQuickWindow *window : std::as_const(m_windows)) {
        if (window->geometry().contains(cursor)) {
            target = window;
            localPos = QPointF(cursor - window->geometry().topLeft());
            break;
        }
    }
    if (!target) {
        target = m_windows.constFirst();
        localPos = QPointF(target->width() / 2.0, target->height() / 2.0);
    }
    const QString screenName = target->property("screenName").toString();
    onColorSampleRequested(screenName, localPos.x(), localPos.y());
}

QQuickWindow *Overlay::windowForScreen(const QString &screenName) const
{
    for (QQuickWindow *window : std::as_const(m_windows)) {
        if (window->property("screenName").toString() == screenName) {
            return window;
        }
    }
    return nullptr;
}

void Overlay::read(const QImage &area)
{
    // A private directory in the runtime directory, removed once the helper is done with it.
    auto *dir = new QTemporaryDir(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + u"/plasma-fusion-copytext-overlay.XXXXXX"_s);
    const QString file = dir->filePath(u"region.png"_s);
    if (!dir->isValid() || !area.save(file, "PNG")) {
        qWarning().noquote() << "copytext-overlay: the area could not be saved";
        delete dir;
        return;
    }
    // Until the helper is done, Start() waits (m_reading).
    m_reading = true;
    auto *process = new QProcess(this);
    connect(process, &QProcess::finished, this, [this, process, dir] {
        m_reading = false;
        process->deleteLater();
        delete dir;
    });
    connect(process, &QProcess::errorOccurred, this, [this, process, dir](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            qWarning().noquote() << "copytext-overlay: plasma-fusion-copytext did not start";
            m_reading = false;
            process->deleteLater();
            delete dir;
        }
    });
    QStringList args{u"--image"_s, file};
    if (m_ocrLangs && m_ocrLangs->hasExplicitSelection()) {
        const QString spec = m_ocrLangs->langSpec();
        if (isValidOcrLangSpec(spec)) {
            args << u"--lang"_s << spec;
        }
    }
    process->start(helper(), args);
}

void Overlay::decodeQr(const QImage &area)
{
    m_reading = true;
    auto *watcher = new QFutureWatcher<BarcodeResult>(this);
    m_qrWatcher = watcher;
    connect(watcher, &QFutureWatcher<BarcodeResult>::finished, this, [this, watcher] {
        const BarcodeResult result = watcher->result();
        if (m_qrWatcher == watcher) {
            m_qrWatcher = nullptr;
        }
        m_reading = false;
        watcher->deleteLater();

        if (result.found && !result.isBinary && !result.text.isEmpty()) {
            copyTextToClipboard(result.text);
        }
        const QString icon = result.found ? (result.isBinary ? u"dialog-warning"_s : u"view-barcode-qr"_s) : u"dialog-information"_s;
        showPlasmaOsd(icon, formatBarcodeOsdMessage(result));
#ifdef __GLIBC__
        malloc_trim(0);
#endif
    });
    watcher->setFuture(QtConcurrent::run(decodeBarcode, area));
}

void Overlay::fallBack()
{
    // KWin refused the pictures (no desktop file allowing ScreenShot2, an older KWin): the helper's
    // own way, Spectacle's selection.
    QProcess process;
    process.setProgram(helper());
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.insert(u"PLASMA_FUSION_COPYTEXT_NO_OVERLAY"_s, u"1"_s);
    process.setProcessEnvironment(environment);
    process.startDetached();
}

void Overlay::copyTextToClipboard(const QString &text)
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (bus.isConnected()) {
        QDBusMessage call = QDBusMessage::createMethodCall(u"org.kde.klipper"_s, u"/klipper"_s, u"org.kde.klipper.klipper"_s, u"setClipboardContents"_s);
        call.setArguments({text});
        const QDBusMessage reply = bus.call(call, QDBus::Block, 1000);
        if (reply.type() != QDBusMessage::ErrorMessage) {
            return;
        }
    }
    if (QClipboard *clipboard = QGuiApplication::clipboard()) {
        clipboard->setText(text);
    }
}

void Overlay::showPlasmaOsd(const QString &icon, const QString &text)
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        return;
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/org/kde/osdService"_s, u"org.kde.osdService"_s, u"showText"_s);
    msg.setArguments({icon, text});
    bus.asyncCall(msg);
}
