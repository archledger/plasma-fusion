// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "pin.h"

#include <KLocalizedQmlContext>
#include <KLocalizedString>
#include <LayerShellQt/Window>

#include <QClipboard>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QHash>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickWindow>
#include <QSaveFile>
#include <QScreen>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <cmath>

#ifdef __GLIBC__
#include <malloc.h>
#endif

using namespace Qt::StringLiterals;

class PinImages : public QQuickImageProvider
{
public:
    PinImages()
        : QQuickImageProvider(QQuickImageProvider::Image)
    {
    }
    QImage requestImage(const QString &id, QSize *size, const QSize &) override
    {
        bool ok = false;
        const int pinId = id.section(u'/', 0, 0).toInt(&ok);
        const QImage image = ok ? images.value(pinId) : QImage{};
        if (size) {
            *size = image.size();
        }
        return image;
    }
    QHash<int, QImage> images;
};

QString uniquePinSavePath(const QString &directory, const QDateTime &timestamp)
{
    const QString stem = u"plasma-fusion-pin-%1"_s.arg(timestamp.toString(u"yyyyMMdd-HHmmss"_s));
    const QDir dir(directory);
    QString candidate = dir.filePath(stem + u".png"_s);
    if (!QFileInfo::exists(candidate)) {
        return candidate;
    }
    for (int suffix = 1; suffix < 10000; ++suffix) {
        candidate = dir.filePath(u"%1-%2.png"_s.arg(stem).arg(suffix));
        if (!QFileInfo::exists(candidate)) {
            return candidate;
        }
    }
    return {};
}

QString savePinImageAtomic(const QImage &image, const QString &directory, const QDateTime &timestamp)
{
    if (image.isNull() || directory.isEmpty()) {
        return {};
    }
    if (!QDir().mkpath(directory)) {
        return {};
    }
    const QString target = uniquePinSavePath(directory, timestamp);
    if (target.isEmpty()) {
        return {};
    }
    QSaveFile file(target);
    if (!file.open(QIODevice::WriteOnly)) {
        return {};
    }
    if (!image.save(&file, "PNG")) {
        file.cancelWriting();
        return {};
    }
    if (!file.commit()) {
        return {};
    }
    return target;
}

PinManager::PinManager(QQmlEngine *engine, QObject *parent)
    : QObject(parent)
{
    if (engine) {
        m_engine = engine;
    } else {
        m_ownedEngine = std::make_unique<QQmlEngine>();
        KLocalization::setupLocalizedContext(m_ownedEngine.get());
        m_engine = m_ownedEngine.get();
    }
    m_images = new PinImages; // owned by m_engine
    m_engine->addImageProvider(u"pin"_s, m_images);
    m_component = new QQmlComponent(m_engine, this);
    m_component->loadFromModule("org.plasmafusion.copytextoverlay", "PinWindow", QQmlComponent::PreferSynchronous);
    if (m_component->isError()) {
        qWarning().noquote() << "copytext-overlay: PinWindow QML error -" << m_component->errorString();
    }
}

PinManager::~PinManager()
{
    m_destroying = true;
    closeAllPins();
    delete m_component;
    m_component = nullptr;
    m_images = nullptr;
}

int PinManager::pin(const QImage &image, const QRectF &logicalArea, QScreen *screen)
{
    if (image.isNull() || image.width() <= 0 || image.height() <= 0 || !m_engine || !m_images) {
        return -1;
    }
    const qint64 imgBytes = image.sizeInBytes();
    if (imgBytes <= 0 || imgBytes > kMaxTotalBytes) {
        notifyOsd(u"dialog-warning"_s, i18nc("@info OSD message when a pinned capture exceeds memory limit", "Screenshot too large to pin"));
        return -1;
    }
    if (!m_component || !m_component->isReady()) {
        qWarning().noquote() << "copytext-overlay: PinWindow component not ready";
        return -1;
    }

    // Enforce bounded count (<= 8) and bounded uncompressed pixel memory (<= 96 MiB).
    while (!m_pins.isEmpty() && (m_pins.size() >= kMaxPins || (m_totalBytes + imgBytes) > kMaxTotalBytes)) {
        closePin(m_pins.constFirst().id);
    }

    QScreen *targetScreen = screen ? screen : QGuiApplication::primaryScreen();
    const QRect screenGeom = targetScreen ? targetScreen->geometry() : QRect(0, 0, 1920, 1080);

    const int rawW = std::max(16, qRound(logicalArea.width()));
    const int rawH = std::max(16, qRound(logicalArea.height()));
    QSize baseSize(rawW, rawH);
    if (screenGeom.width() > 0 && screenGeom.height() > 0 && (baseSize.width() > screenGeom.width() || baseSize.height() > screenGeom.height())) {
        const qreal fit = std::min(qreal(screenGeom.width()) / baseSize.width(), qreal(screenGeom.height()) / baseSize.height());
        baseSize =
            QSize(std::clamp(qRound(baseSize.width() * fit), 16, screenGeom.width()), std::clamp(qRound(baseSize.height() * fit), 16, screenGeom.height()));
    }

    const int maxLeft = std::max(0, screenGeom.width() - baseSize.width());
    const int maxTop = std::max(0, screenGeom.height() - baseSize.height());
    const int left = std::clamp(qRound(logicalArea.x()), 0, maxLeft);
    const int top = std::clamp(qRound(logicalArea.y()), 0, maxTop);

    const int id = ++m_nextId;
    m_images->images.insert(id, image);

    const QVariantMap props{
        {u"pinId"_s, id},
        {u"picture"_s, QUrl(u"image://pin/%1"_s.arg(id))},
        {u"pinOpacity"_s, 1.0},
        {u"zoom"_s, 1.0},
    };
    QObject *object = m_component->createWithInitialProperties(props);
    auto *window = qobject_cast<QQuickWindow *>(object);
    if (!window) {
        qWarning().noquote() << "copytext-overlay: could not create PinWindow -" << (object ? u"not a window"_s : m_component->errorString().trimmed());
        delete object;
        m_images->images.remove(id);
        return -1;
    }

    if (targetScreen) {
        window->setScreen(targetScreen);
        connect(targetScreen, &QScreen::geometryChanged, this, &PinManager::onScreenGeometryChanged, Qt::UniqueConnection);
    }
    window->setGeometry(screenGeom.x() + left, screenGeom.y() + top, baseSize.width(), baseSize.height());

    if (auto *layer = LayerShellQt::Window::get(window)) {
        layer->setLayer(LayerShellQt::Window::LayerTop);
        layer->setAnchors({LayerShellQt::Window::AnchorTop, LayerShellQt::Window::AnchorLeft});
        layer->setMargins(QMargins(left, top, 0, 0));
        layer->setDesiredSize(baseSize);
        layer->setWantsToBeOnActiveScreen(false);
        layer->setExclusiveZone(-1);
        layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
        layer->setScope(u"plasma-fusion-pin"_s);
        if (targetScreen) {
            layer->setScreen(targetScreen);
        }
    }

    connect(window, SIGNAL(moveRequested(int, qreal, qreal)), this, SLOT(movePin(int, qreal, qreal)));
    connect(window, SIGNAL(dragEnded(int)), this, SLOT(resetDragAccum(int)));
    connect(window, SIGNAL(zoomRequested(int, qreal)), this, SLOT(zoomPin(int, qreal)));
    connect(window, SIGNAL(resetZoomRequested(int)), this, SLOT(resetZoom(int)));
    connect(window, SIGNAL(opacityDeltaRequested(int, qreal)), this, SLOT(adjustOpacity(int, qreal)));
    connect(window, SIGNAL(opacityCycleRequested(int)), this, SLOT(cycleOpacity(int)));
    connect(window, SIGNAL(copyRequested(int)), this, SLOT(copyPin(int)));
    connect(window, SIGNAL(saveRequested(int)), this, SLOT(savePin(int)));
    connect(window, SIGNAL(closeRequested(int)), this, SLOT(closePin(int)));

    PinEntry entry;
    entry.id = id;
    entry.image = image;
    entry.bytes = imgBytes;
    entry.window = window;
    entry.screen = targetScreen;
    entry.screenGeom = screenGeom;
    entry.baseSize = baseSize;
    entry.currentSize = baseSize;
    entry.left = left;
    entry.top = top;
    entry.zoom = 1.0;
    entry.opacity = 1.0;

    m_pins.append(entry);
    m_totalBytes += imgBytes;

    window->show();
    Q_EMIT pinCountChanged();
    return id;
}

QList<int> PinManager::pinIds() const
{
    QList<int> ids;
    ids.reserve(m_pins.size());
    for (const PinEntry &entry : m_pins) {
        ids.append(entry.id);
    }
    return ids;
}

QQuickWindow *PinManager::windowForPin(int id) const
{
    const PinEntry *entry = findPin(id);
    return entry ? entry->window.data() : nullptr;
}

QMargins PinManager::pinMargins(int id) const
{
    const PinEntry *entry = findPin(id);
    return entry ? QMargins(entry->left, entry->top, 0, 0) : QMargins();
}

QSize PinManager::pinSize(int id) const
{
    const PinEntry *entry = findPin(id);
    return entry ? entry->currentSize : QSize();
}

qreal PinManager::pinZoom(int id) const
{
    const PinEntry *entry = findPin(id);
    return entry ? entry->zoom : 0.0;
}

qreal PinManager::pinOpacity(int id) const
{
    const PinEntry *entry = findPin(id);
    return entry ? entry->opacity : 0.0;
}

PinManager::PinEntry *PinManager::findPin(int id)
{
    for (PinEntry &entry : m_pins) {
        if (entry.id == id) {
            return &entry;
        }
    }
    return nullptr;
}

const PinManager::PinEntry *PinManager::findPin(int id) const
{
    for (const PinEntry &entry : m_pins) {
        if (entry.id == id) {
            return &entry;
        }
    }
    return nullptr;
}

void PinManager::applyGeometry(PinEntry &entry)
{
    if (entry.screen && entry.screenGeom != entry.screen->geometry()) {
        // Keep bounds tied to live screen geometry if it changed without a cached update.
        entry.screenGeom = entry.screen->geometry();
    }
    const int maxLeft = std::max(0, entry.screenGeom.width() - entry.currentSize.width());
    const int maxTop = std::max(0, entry.screenGeom.height() - entry.currentSize.height());
    entry.left = std::clamp(entry.left, 0, maxLeft);
    entry.top = std::clamp(entry.top, 0, maxTop);

    if (!entry.window) {
        return;
    }
    if (entry.window->size() != entry.currentSize) {
        entry.window->resize(entry.currentSize);
    }
    entry.window->setPosition(entry.screenGeom.x() + entry.left, entry.screenGeom.y() + entry.top);
    if (auto *layer = LayerShellQt::Window::get(entry.window)) {
        layer->setDesiredSize(entry.currentSize);
        layer->setMargins(QMargins(entry.left, entry.top, 0, 0));
    }
}

void PinManager::onScreenGeometryChanged(const QRect &geometry)
{
    if (auto *changedScreen = qobject_cast<QScreen *>(sender())) {
        updateScreenGeometry(changedScreen, geometry);
    }
}

void PinManager::updateScreenGeometry(QScreen *screen, const QRect &geometry)
{
    if (!screen || geometry.width() <= 0 || geometry.height() <= 0) {
        return;
    }
    for (PinEntry &entry : m_pins) {
        if (entry.screen != screen) {
            continue;
        }
        entry.screenGeom = geometry;
        if (entry.currentSize.width() > geometry.width() || entry.currentSize.height() > geometry.height()) {
            const qreal maxFit =
                std::min(qreal(geometry.width()) / std::max(1, entry.baseSize.width()), qreal(geometry.height()) / std::max(1, entry.baseSize.height()));
            entry.zoom = std::clamp(std::min(entry.zoom, maxFit), kMinZoom, kMaxZoom);
            const int nextW = std::clamp(qRound(entry.baseSize.width() * entry.zoom), 16, geometry.width());
            const int nextH = std::clamp(qRound(entry.baseSize.height() * entry.zoom), 16, geometry.height());
            entry.currentSize = QSize(nextW, nextH);
            if (entry.window) {
                entry.window->setProperty("zoom", entry.zoom);
            }
        }
        const int maxLeft = std::max(0, entry.screenGeom.width() - entry.currentSize.width());
        const int maxTop = std::max(0, entry.screenGeom.height() - entry.currentSize.height());
        entry.left = std::clamp(entry.left, 0, maxLeft);
        entry.top = std::clamp(entry.top, 0, maxTop);
        if (entry.window) {
            if (entry.window->size() != entry.currentSize) {
                entry.window->resize(entry.currentSize);
            }
            entry.window->setPosition(entry.screenGeom.x() + entry.left, entry.screenGeom.y() + entry.top);
            if (auto *layer = LayerShellQt::Window::get(entry.window)) {
                layer->setDesiredSize(entry.currentSize);
                layer->setMargins(QMargins(entry.left, entry.top, 0, 0));
            }
        }
    }
}

void PinManager::movePin(int id, qreal dx, qreal dy)
{
    PinEntry *entry = findPin(id);
    if (!entry) {
        return;
    }
    if (entry->screen) {
        entry->screenGeom = entry->screen->geometry();
    }
    entry->accumX += dx;
    entry->accumY += dy;
    const int stepX = static_cast<int>(std::trunc(entry->accumX));
    const int stepY = static_cast<int>(std::trunc(entry->accumY));
    if (stepX == 0 && stepY == 0) {
        return;
    }
    entry->accumX -= stepX;
    entry->accumY -= stepY;

    const int maxLeft = std::max(0, entry->screenGeom.width() - entry->currentSize.width());
    const int maxTop = std::max(0, entry->screenGeom.height() - entry->currentSize.height());
    const int nextLeft = std::clamp(entry->left + stepX, 0, maxLeft);
    const int nextTop = std::clamp(entry->top + stepY, 0, maxTop);
    if (nextLeft == entry->left && nextTop == entry->top) {
        return;
    }
    entry->left = nextLeft;
    entry->top = nextTop;
    applyGeometry(*entry);
}

void PinManager::resetDragAccum(int id)
{
    if (PinEntry *entry = findPin(id)) {
        entry->accumX = 0.0;
        entry->accumY = 0.0;
    }
}

void PinManager::zoomPin(int id, qreal factor)
{
    PinEntry *entry = findPin(id);
    if (!entry || factor <= 0.0) {
        return;
    }
    if (entry->screen) {
        entry->screenGeom = entry->screen->geometry();
    }
    qreal nextZoom = std::clamp(entry->zoom * factor, kMinZoom, kMaxZoom);
    int nextW = std::max(16, qRound(entry->baseSize.width() * nextZoom));
    int nextH = std::max(16, qRound(entry->baseSize.height() * nextZoom));

    // Keep pinned window within screen bounds while preserving aspect ratio.
    if (entry->screenGeom.width() > 0 && entry->screenGeom.height() > 0 && (nextW > entry->screenGeom.width() || nextH > entry->screenGeom.height())) {
        const qreal maxFit = std::min(qreal(entry->screenGeom.width()) / entry->baseSize.width(), qreal(entry->screenGeom.height()) / entry->baseSize.height());
        nextZoom = std::clamp(std::min(nextZoom, maxFit), kMinZoom, kMaxZoom);
        nextW = std::clamp(qRound(entry->baseSize.width() * nextZoom), 16, entry->screenGeom.width());
        nextH = std::clamp(qRound(entry->baseSize.height() * nextZoom), 16, entry->screenGeom.height());
    }

    entry->zoom = nextZoom;
    entry->currentSize = QSize(nextW, nextH);
    applyGeometry(*entry);
    if (entry->window) {
        entry->window->setProperty("zoom", entry->zoom);
    }
}

void PinManager::resetZoom(int id)
{
    PinEntry *entry = findPin(id);
    if (!entry) {
        return;
    }
    entry->zoom = 1.0;
    entry->currentSize = entry->baseSize;
    applyGeometry(*entry);
    if (entry->window) {
        entry->window->setProperty("zoom", entry->zoom);
    }
}

void PinManager::adjustOpacity(int id, qreal delta)
{
    PinEntry *entry = findPin(id);
    if (!entry) {
        return;
    }
    const qreal snapped = std::round((entry->opacity + delta) * 100.0) / 100.0;
    entry->opacity = std::clamp(snapped, kMinOpacity, kMaxOpacity);
    if (entry->window) {
        entry->window->setProperty("pinOpacity", entry->opacity);
    }
}

void PinManager::cycleOpacity(int id)
{
    PinEntry *entry = findPin(id);
    if (!entry) {
        return;
    }
    if (entry->opacity <= kMinOpacity + 0.01) {
        entry->opacity = kMaxOpacity;
    } else {
        const qreal next = std::round((entry->opacity - kOpacityStep) * 100.0) / 100.0;
        entry->opacity = std::clamp(next, kMinOpacity, kMaxOpacity);
    }
    if (entry->window) {
        entry->window->setProperty("pinOpacity", entry->opacity);
    }
}

void PinManager::copyPin(int id)
{
    const PinEntry *entry = findPin(id);
    if (!entry || entry->image.isNull()) {
        return;
    }
    if (QClipboard *clipboard = QGuiApplication::clipboard()) {
        clipboard->setImage(entry->image);
    }
    notifyOsd(u"edit-copy"_s, i18nc("@info OSD message when a pinned screenshot is copied", "Screenshot copied"));
}

QString PinManager::savePin(int id, const QString &directoryOverride)
{
    const PinEntry *entry = findPin(id);
    if (!entry || entry->image.isNull()) {
        return {};
    }
    const QString basePictures = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    QString targetDir = directoryOverride;
    if (targetDir.isEmpty()) {
        targetDir = basePictures.isEmpty() ? QString(QDir::homePath() + u"/Pictures/Screenshots"_s) : QString(basePictures + u"/Screenshots"_s);
    }
    const QString saved = savePinImageAtomic(entry->image, targetDir);
    if (saved.isEmpty()) {
        notifyOsd(u"dialog-error"_s, i18nc("@info OSD message when saving a pinned screenshot fails", "Could not save screenshot"));
        return {};
    }
    notifyOsd(u"document-save"_s, i18nc("@info OSD message when a pinned screenshot is saved", "Screenshot saved"));
    return saved;
}

void PinManager::closePin(int id)
{
    for (int i = 0; i < m_pins.size(); ++i) {
        if (m_pins[i].id != id) {
            continue;
        }
        PinEntry entry = std::move(m_pins[i]);
        m_pins.removeAt(i);
        m_totalBytes = std::max<qint64>(0, m_totalBytes - entry.bytes);
        if (m_engine && m_images) {
            m_images->images.remove(id);
        }
        if (entry.window) {
            entry.window->close();
            if (m_destroying) {
                delete entry.window;
            } else {
                entry.window->deleteLater();
            }
        }
        entry.image = {};
#ifdef __GLIBC__
        malloc_trim(0);
        if (!m_destroying) {
            QTimer::singleShot(250, this, [] {
                malloc_trim(0);
            });
        }
#endif
        Q_EMIT pinCountChanged();
        return;
    }
}

void PinManager::closeAllPins()
{
    while (!m_pins.isEmpty()) {
        closePin(m_pins.constLast().id);
    }
}

void PinManager::notifyOsd(const QString &icon, const QString &text)
{
    Q_EMIT osdMessage(icon, text);
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        return;
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(u"org.kde.plasmashell"_s, u"/org/kde/osdService"_s, u"org.kde.osdService"_s, u"showText"_s);
    msg.setArguments({icon, text});
    bus.asyncCall(msg);
}
