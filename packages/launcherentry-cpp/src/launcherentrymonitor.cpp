/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "launcherentrymonitor.h"

#include <QDBusConnectionInterface>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusReply>
#include <QDBusVariant>
#include <QList>
#include <QMetaType>
#include <QPointer>
#include <QUrl>

#include <algorithm>
#include <cmath>

namespace PlasmaFusion
{

namespace
{

constexpr int kMaxRawUriLength = 512;
constexpr int kMaxAppIdLength = 256;
constexpr QLatin1StringView kApplicationScheme("application://");
constexpr QLatin1StringView kDesktopSuffix(".desktop");
constexpr QLatin1StringView kNotificationManagerJobsPath("/org/kde/notificationmanager/jobs");
constexpr QLatin1StringView kUnityServiceName("com.canonical.Unity");
constexpr QLatin1StringView kUnityObjectPath("/Unity");

bool isHexDigit(QChar ch)
{
    const ushort u = ch.unicode();
    return (u >= '0' && u <= '9') || (u >= 'a' && u <= 'f') || (u >= 'A' && u <= 'F');
}

bool hasValidPercentEncoding(const QString &input)
{
    for (qsizetype i = 0; i < input.size(); ++i) {
        if (input.at(i) == u'%') {
            if (i + 2 >= input.size() || !isHexDigit(input.at(i + 1)) || !isHexDigit(input.at(i + 2))) {
                return false;
            }
            i += 2;
        }
    }
    return true;
}

bool isReservedJsKey(const QString &id)
{
    return id == QLatin1String("__proto__") || id == QLatin1String("constructor") || id == QLatin1String("prototype");
}

} // namespace

// Ref-counted per-QDBusConnection registration of /Unity and com.canonical.Unity.
// Matches Plasma's SmartLauncherBackend availability handshake while safely sharing a single
// registration across multiple LauncherEntryMonitor instances (e.g. multi-monitor docks) and
// preserving any pre-existing external or in-process owner (such as stock SmartLauncherBackend).
class UnityBusRegistration : public QObject
{
public:
    static UnityBusRegistration *acquire(const QDBusConnection &bus, LauncherEntryMonitor *monitor)
    {
        const QString key = bus.name();
        auto &registry = activeRegistrations();
        UnityBusRegistration *reg = registry.value(key, nullptr);
        if (!reg) {
            reg = new UnityBusRegistration(bus);
            registry.insert(key, reg);
        }
        reg->attach(monitor);
        return reg;
    }

    static void release(UnityBusRegistration *reg, LauncherEntryMonitor *monitor)
    {
        if (!reg) {
            return;
        }
        reg->detach(monitor);
    }

    bool isAvailable() const
    {
        return m_available;
    }

private:
    static QHash<QString, UnityBusRegistration *> &activeRegistrations()
    {
        static QHash<QString, UnityBusRegistration *> registrations;
        return registrations;
    }

    explicit UnityBusRegistration(const QDBusConnection &bus)
        : m_busName(bus.name())
        , m_bus(bus)
    {
        m_ownerWatcher = new QDBusServiceWatcher(QString(kUnityServiceName), m_bus, QDBusServiceWatcher::WatchForOwnerChange, this);
        connect(m_ownerWatcher,
                &QDBusServiceWatcher::serviceOwnerChanged,
                this,
                [this](const QString &service, const QString &oldOwner, const QString &newOwner) {
                    Q_UNUSED(oldOwner)
                    if (service == kUnityServiceName) {
                        onUnityOwnerChanged(newOwner);
                    }
                });
        ensureRegistered();
    }

    ~UnityBusRegistration() override
    {
        teardown();
    }

    void attach(LauncherEntryMonitor *monitor)
    {
        if (!m_monitors.contains(monitor)) {
            m_monitors.append(monitor);
        }
        if (!m_available) {
            const bool prevAvailable = m_available;
            ensureRegistered();
            if (m_available != prevAvailable) {
                notifyMonitors();
            }
        }
    }

    void detach(LauncherEntryMonitor *monitor)
    {
        m_monitors.removeAll(monitor);
        if (!m_monitors.isEmpty()) {
            return;
        }

        if (activeRegistrations().value(m_busName, nullptr) == this) {
            activeRegistrations().remove(m_busName);
        }
        teardown();
        if (m_notifying) {
            deleteLater();
        } else {
            delete this;
        }
    }

    void ensureRegistered()
    {
        if (!m_bus.isConnected()) {
            m_available = false;
            return;
        }

        QDBusConnectionInterface *iface = m_bus.interface();
        if (!iface) {
            m_available = false;
            return;
        }

        const QString unityService(kUnityServiceName);
        const QString unityPath(kUnityObjectPath);
        const QString selfService = m_bus.baseService();

        const QDBusReply<QString> ownerReply = iface->serviceOwner(unityService);
        const QString currentOwner = ownerReply.isValid() ? ownerReply.value() : QString();

        // If our own connection already owns com.canonical.Unity (either from our own earlier
        // request or from another in-process component like Plasma's stock SmartLauncherBackend),
        // keep that registration intact and confirm /Unity is exported on this connection.
        if (!currentOwner.isEmpty() && currentOwner == selfService) {
            if (!m_registeredObject && m_bus.objectRegisteredAt(unityPath) == nullptr) {
                if (!m_unityObject) {
                    m_unityObject = new QObject(this);
                }
                m_registeredObject = m_bus.registerObject(unityPath, m_unityObject);
            }
            m_available = (m_bus.objectRegisteredAt(unityPath) != nullptr);
            return;
        }

        // Export /Unity on this connection before requesting com.canonical.Unity so that once we
        // own (or are promoted from the queue to own) the name, /Unity is immediately reachable.
        if (!m_registeredObject && m_bus.objectRegisteredAt(unityPath) == nullptr) {
            if (!m_unityObject) {
                m_unityObject = new QObject(this);
            }
            m_registeredObject = m_bus.registerObject(unityPath, m_unityObject);
        }

        const bool hasLocalUnityObject = (m_bus.objectRegisteredAt(unityPath) != nullptr);
        if (hasLocalUnityObject && !m_requestedService) {
            const QDBusReply<QDBusConnectionInterface::RegisterServiceReply> reply =
                iface->registerService(unityService, QDBusConnectionInterface::QueueService, QDBusConnectionInterface::DontAllowReplacement);
            if (reply.isValid() && (reply.value() == QDBusConnectionInterface::ServiceRegistered || reply.value() == QDBusConnectionInterface::ServiceQueued)) {
                m_requestedService = true;
                m_available = true;
                return;
            }
            if (m_registeredObject) {
                m_bus.unregisterObject(unityPath);
                m_registeredObject = false;
            }
        }

        // Registration was denied or skipped; Unity is still available iff another owner holds
        // com.canonical.Unity on this bus.
        const QDBusReply<bool> hasOwner = iface->isServiceRegistered(unityService);
        m_available = hasOwner.isValid() && hasOwner.value();
    }

    void onUnityOwnerChanged(const QString &newOwner)
    {
        if (m_tornDown) {
            return;
        }

        const bool prevAvailable = m_available;
        const QString selfService = m_bus.baseService();

        if (newOwner.isEmpty()) {
            // The previous owner (external or same-process) released com.canonical.Unity.
            // Re-claim /Unity and com.canonical.Unity while at least one monitor is attached.
            m_requestedService = false;
            ensureRegistered();
        } else if (newOwner == selfService) {
            if (!m_registeredObject && m_bus.objectRegisteredAt(QString(kUnityObjectPath)) == nullptr) {
                if (!m_unityObject) {
                    m_unityObject = new QObject(this);
                }
                m_registeredObject = m_bus.registerObject(QString(kUnityObjectPath), m_unityObject);
            }
            m_available = (m_bus.objectRegisteredAt(QString(kUnityObjectPath)) != nullptr);
        } else {
            // Another bus connection owns com.canonical.Unity; queue ourselves if possible so we
            // take over seamlessly if that owner exits later.
            if (!m_requestedService) {
                ensureRegistered();
            } else {
                m_available = true;
            }
        }

        if (m_available != prevAvailable) {
            notifyMonitors();
        }
    }

    void notifyMonitors()
    {
        const bool prevNotifying = m_notifying;
        m_notifying = true;
        const QList<QPointer<LauncherEntryMonitor>> snapshot = m_monitors;
        for (const QPointer<LauncherEntryMonitor> &monitor : snapshot) {
            if (monitor) {
                monitor->updateActiveState();
            }
        }
        m_notifying = prevNotifying;
    }

    void teardown()
    {
        if (m_tornDown) {
            return;
        }
        m_tornDown = true;

        if (m_ownerWatcher) {
            delete m_ownerWatcher;
            m_ownerWatcher = nullptr;
        }
        if (m_bus.isConnected()) {
            if (m_requestedService) {
                if (QDBusConnectionInterface *iface = m_bus.interface()) {
                    iface->unregisterService(QString(kUnityServiceName));
                }
                m_requestedService = false;
            }
            if (m_registeredObject) {
                m_bus.unregisterObject(QString(kUnityObjectPath));
                m_registeredObject = false;
            }
        }
        m_available = false;
    }

    QString m_busName;
    QDBusConnection m_bus;
    QDBusServiceWatcher *m_ownerWatcher = nullptr;
    QObject *m_unityObject = nullptr;
    QList<QPointer<LauncherEntryMonitor>> m_monitors;
    bool m_registeredObject = false;
    bool m_requestedService = false;
    bool m_available = false;
    bool m_notifying = false;
    bool m_tornDown = false;
};

LauncherEntryMonitor::LauncherEntryMonitor(QObject *parent)
    : LauncherEntryMonitor(QDBusConnection::sessionBus(), parent)
{
}

LauncherEntryMonitor::LauncherEntryMonitor(const QDBusConnection &connection, QObject *parent)
    : QObject(parent)
    , m_bus(QString())
{
    connectToBus(connection);
}

LauncherEntryMonitor::~LauncherEntryMonitor()
{
    disconnectFromBus();
}

QVariantMap LauncherEntryMonitor::entries() const
{
    return m_entries;
}

bool LauncherEntryMonitor::isActive() const
{
    return m_active;
}

QString LauncherEntryMonitor::normalizeAppId(const QString &appUri)
{
    if (appUri.isEmpty() || appUri.size() > kMaxRawUriLength) {
        return {};
    }

    QString raw = appUri;
    if (raw.contains(QLatin1String("://"))) {
        if (!raw.startsWith(kApplicationScheme, Qt::CaseInsensitive)) {
            return {};
        }
        raw.remove(0, kApplicationScheme.size());
    } else if (raw.contains(u':')) {
        return {};
    }

    if (raw.isEmpty()) {
        return {};
    }

    QString decoded = raw;
    if (raw.contains(u'%')) {
        if (!hasValidPercentEncoding(raw)) {
            return {};
        }
        decoded = QUrl::fromPercentEncoding(raw.toUtf8());
    }

    if (decoded.isEmpty() || decoded.size() > kMaxAppIdLength) {
        return {};
    }

    for (const QChar ch : std::as_const(decoded)) {
        const ushort u = ch.unicode();
        if (u < 0x20 || u == 0x7F || ch == u'/' || ch == u'\\' || ch == u':') {
            return {};
        }
    }

    if (decoded.startsWith(u'.') || decoded.contains(QLatin1String(".."))) {
        return {};
    }

    if (decoded.endsWith(kDesktopSuffix)) {
        decoded.chop(kDesktopSuffix.size());
    }

    if (decoded.isEmpty() || decoded.startsWith(u'.') || isReservedJsKey(decoded)) {
        return {};
    }

    return decoded;
}

void LauncherEntryMonitor::connectToBus(const QDBusConnection &connection)
{
    disconnectFromBus();
    m_bus = connection;

    if (!m_bus.isConnected()) {
        return;
    }

    m_watcher = new QDBusServiceWatcher(this);
    m_watcher->setConnection(m_bus);
    m_watcher->setWatchMode(QDBusServiceWatcher::WatchForUnregistration);
    connect(m_watcher, &QDBusServiceWatcher::serviceUnregistered, this, &LauncherEntryMonitor::handleServiceUnregistered);

    const bool connected = m_bus.connect(QString(),
                                         QString(),
                                         QStringLiteral("com.canonical.Unity.LauncherEntry"),
                                         QStringLiteral("Update"),
                                         this,
                                         SLOT(onLauncherEntryUpdate(QString, QVariantMap, QDBusMessage)));
    if (connected) {
        m_signalConnected = true;
        m_unityRegistration = UnityBusRegistration::acquire(m_bus, this);
        updateActiveState();
    } else {
        delete m_watcher;
        m_watcher = nullptr;
    }
}

void LauncherEntryMonitor::disconnectFromBus()
{
    if (m_signalConnected && m_bus.isConnected()) {
        m_bus.disconnect(QString(),
                         QString(),
                         QStringLiteral("com.canonical.Unity.LauncherEntry"),
                         QStringLiteral("Update"),
                         this,
                         SLOT(onLauncherEntryUpdate(QString, QVariantMap, QDBusMessage)));
    }
    m_signalConnected = false;
    if (m_unityRegistration) {
        UnityBusRegistration *reg = m_unityRegistration;
        m_unityRegistration = nullptr;
        UnityBusRegistration::release(reg, this);
    }
    if (m_watcher) {
        delete m_watcher;
        m_watcher = nullptr;
    }
    updateActiveState();
}

void LauncherEntryMonitor::updateActiveState()
{
    const bool nextActive = m_signalConnected && m_unityRegistration && m_unityRegistration->isAvailable();
    if (m_active != nextActive) {
        m_active = nextActive;
        Q_EMIT activeChanged();
    }
}

QVariant LauncherEntryMonitor::unwrapVariant(const QVariant &value)
{
    if (value.userType() == qMetaTypeId<QDBusVariant>()) {
        return value.value<QDBusVariant>().variant();
    }
    return value;
}

bool LauncherEntryMonitor::parseCount(const QVariant &raw, qint64 &out)
{
    const QVariant value = unwrapVariant(raw);
    switch (value.typeId()) {
    case QMetaType::LongLong:
    case QMetaType::Int:
    case QMetaType::Short:
    case QMetaType::SChar:
    case QMetaType::Long: {
        out = std::clamp<qint64>(value.toLongLong(), 0, kMaxCount);
        return true;
    }
    case QMetaType::ULongLong:
    case QMetaType::UInt:
    case QMetaType::UShort:
    case QMetaType::UChar:
    case QMetaType::ULong: {
        const quint64 v = value.toULongLong();
        out = (v > static_cast<quint64>(kMaxCount)) ? kMaxCount : static_cast<qint64>(v);
        return true;
    }
    case QMetaType::Double:
    case QMetaType::Float: {
        const double v = value.toDouble();
        if (!std::isfinite(v)) {
            return false;
        }
        if (v <= 0.0) {
            out = 0;
            return true;
        }
        if (v >= static_cast<double>(kMaxCount)) {
            out = kMaxCount;
            return true;
        }
        out = static_cast<qint64>(std::llround(v));
        return true;
    }
    default:
        return false;
    }
}

bool LauncherEntryMonitor::parseProgress(const QVariant &raw, double &out)
{
    const QVariant value = unwrapVariant(raw);
    switch (value.typeId()) {
    case QMetaType::Double:
    case QMetaType::Float: {
        const double v = value.toDouble();
        if (!std::isfinite(v)) {
            return false;
        }
        out = std::clamp(v, 0.0, 1.0);
        return true;
    }
    case QMetaType::LongLong:
    case QMetaType::Int:
    case QMetaType::Short:
    case QMetaType::SChar:
    case QMetaType::Long: {
        out = (value.toLongLong() <= 0) ? 0.0 : 1.0;
        return true;
    }
    case QMetaType::ULongLong:
    case QMetaType::UInt:
    case QMetaType::UShort:
    case QMetaType::UChar:
    case QMetaType::ULong: {
        out = (value.toULongLong() == 0) ? 0.0 : 1.0;
        return true;
    }
    default:
        return false;
    }
}

bool LauncherEntryMonitor::parseBool(const QVariant &raw, bool &out)
{
    const QVariant value = unwrapVariant(raw);
    if (value.typeId() != QMetaType::Bool) {
        return false;
    }
    out = value.toBool();
    return true;
}

void LauncherEntryMonitor::onLauncherEntryUpdate(const QString &appUri, const QVariantMap &properties, const QDBusMessage &message)
{
    // Plasma's notification server broadcasts KIO job progress on this fixed path, including job
    // counts as count-visible. The dock reads KIO jobs directly via TransferJobs.qml so job counts
    // never overwrite unread notification badges.
    if (message.path() == kNotificationManagerJobsPath) {
        return;
    }
    applyUpdate(message.service(), appUri, properties);
}

void LauncherEntryMonitor::applyUpdate(const QString &sender, const QString &appUri, const QVariantMap &properties)
{
    const QString appId = normalizeAppId(appUri);
    if (appId.isEmpty()) {
        return;
    }

    // Parse recognized properties before allocating a sender or app slot so unknown or malformed
    // updates cannot exhaust the per-sender or global tracking bounds. Valid hidden values (e.g.
    // count sent before count-visible) are retained so subsequent partial updates still work.
    bool hasCount = false;
    qint64 parsedCount = 0;
    if (const auto it = properties.constFind(QStringLiteral("count")); it != properties.constEnd()) {
        hasCount = parseCount(it.value(), parsedCount);
    }
    bool hasCountVisible = false;
    bool parsedCountVisible = false;
    if (const auto it = properties.constFind(QStringLiteral("count-visible")); it != properties.constEnd()) {
        hasCountVisible = parseBool(it.value(), parsedCountVisible);
    }
    bool hasProgress = false;
    double parsedProgress = 0.0;
    if (const auto it = properties.constFind(QStringLiteral("progress")); it != properties.constEnd()) {
        hasProgress = parseProgress(it.value(), parsedProgress);
    }
    bool hasProgressVisible = false;
    bool parsedProgressVisible = false;
    if (const auto it = properties.constFind(QStringLiteral("progress-visible")); it != properties.constEnd()) {
        hasProgressVisible = parseBool(it.value(), parsedProgressVisible);
    }
    bool hasUrgent = false;
    bool parsedUrgent = false;
    if (const auto it = properties.constFind(QStringLiteral("urgent")); it != properties.constEnd()) {
        hasUrgent = parseBool(it.value(), parsedUrgent);
    }

    if (!hasCount && !hasCountVisible && !hasProgress && !hasProgressVisible && !hasUrgent) {
        return;
    }

    auto senderIt = m_senderEntries.find(sender);
    const bool newSender = (senderIt == m_senderEntries.end());
    if (newSender) {
        if (m_senderEntries.size() >= kMaxSenders) {
            return;
        }
        senderIt = m_senderEntries.insert(sender, {});
        if (!sender.isEmpty() && m_watcher && m_bus.isConnected()) {
            m_watcher->addWatchedService(sender);
            // Close the race where a short-lived sender disconnects before the unregistration
            // watch takes effect, without blocking the plasmashell main thread.
            QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"),
                                                               QStringLiteral("/org/freedesktop/DBus"),
                                                               QStringLiteral("org.freedesktop.DBus"),
                                                               QStringLiteral("NameHasOwner"));
            call << sender;
            auto *pending = new QDBusPendingCallWatcher(m_bus.asyncCall(call), this);
            connect(pending, &QDBusPendingCallWatcher::finished, this, [this, sender, pending]() {
                pending->deleteLater();
                const QDBusPendingReply<bool> reply = *pending;
                if (reply.isValid() && !reply.value()) {
                    handleServiceUnregistered(sender);
                }
            });
        }
    }

    auto &apps = senderIt.value();
    auto appIt = apps.find(appId);
    if (appIt == apps.end()) {
        if (apps.size() >= kMaxAppsPerSender) {
            if (newSender && apps.isEmpty()) {
                m_senderEntries.erase(senderIt);
            }
            return;
        }
        appIt = apps.insert(appId, EntryState{});
    }

    EntryState &state = appIt.value();
    if (hasCount) {
        state.count = parsedCount;
        state.countSeq = ++m_seq;
    }
    if (hasCountVisible) {
        state.countVisible = parsedCountVisible;
        state.countSeq = ++m_seq;
    }
    if (hasProgress) {
        state.progress = parsedProgress;
        state.progressSeq = ++m_seq;
    }
    if (hasProgressVisible) {
        state.progressVisible = parsedProgressVisible;
        state.progressSeq = ++m_seq;
    }
    if (hasUrgent) {
        state.urgent = parsedUrgent;
    }

    if (recomputeAppEntry(appId)) {
        Q_EMIT entriesChanged();
    }
}

void LauncherEntryMonitor::handleServiceUnregistered(const QString &sender)
{
    if (m_watcher && !sender.isEmpty()) {
        m_watcher->removeWatchedService(sender);
    }

    const auto it = m_senderEntries.find(sender);
    if (it == m_senderEntries.end()) {
        return;
    }

    const QList<QString> affectedApps = it.value().keys();
    m_senderEntries.erase(it);

    bool changed = false;
    for (const QString &appId : affectedApps) {
        if (recomputeAppEntry(appId)) {
            changed = true;
        }
    }
    if (changed) {
        Q_EMIT entriesChanged();
    }
}

bool LauncherEntryMonitor::recomputeAppEntry(const QString &appId)
{
    bool anyCountVisible = false;
    qint64 bestCount = 0;
    quint64 bestCountSeq = 0;

    bool anyProgressVisible = false;
    double bestProgress = 0.0;
    quint64 bestProgressSeq = 0;

    bool anyUrgent = false;

    for (auto senderIt = m_senderEntries.constBegin(); senderIt != m_senderEntries.constEnd(); ++senderIt) {
        const auto appIt = senderIt.value().constFind(appId);
        if (appIt == senderIt.value().constEnd()) {
            continue;
        }
        const EntryState &s = appIt.value();
        if (s.countVisible && (!anyCountVisible || s.countSeq >= bestCountSeq)) {
            anyCountVisible = true;
            bestCount = s.count;
            bestCountSeq = s.countSeq;
        }
        if (s.progressVisible && (!anyProgressVisible || s.progressSeq >= bestProgressSeq)) {
            anyProgressVisible = true;
            bestProgress = s.progress;
            bestProgressSeq = s.progressSeq;
        }
        if (s.urgent) {
            anyUrgent = true;
        }
    }

    const bool active = anyCountVisible || anyProgressVisible || anyUrgent;
    if (!active) {
        return m_entries.remove(appId) > 0;
    }

    QVariantMap next;
    next.insert(QStringLiteral("count"), bestCount);
    next.insert(QStringLiteral("countVisible"), anyCountVisible);
    next.insert(QStringLiteral("progress"), bestProgress);
    next.insert(QStringLiteral("progressVisible"), anyProgressVisible);
    next.insert(QStringLiteral("urgent"), anyUrgent);

    const auto existing = m_entries.constFind(appId);
    if (existing != m_entries.constEnd() && existing.value().toMap() == next) {
        return false;
    }

    m_entries.insert(appId, next);
    return true;
}

} // namespace PlasmaFusion
