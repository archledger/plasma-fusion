/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "launcherentrymonitor.h"

#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QMetaType>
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
        m_active = true;
        Q_EMIT activeChanged();
    } else {
        delete m_watcher;
        m_watcher = nullptr;
    }
}

void LauncherEntryMonitor::disconnectFromBus()
{
    if (m_active && m_bus.isConnected()) {
        m_bus.disconnect(QString(),
                         QString(),
                         QStringLiteral("com.canonical.Unity.LauncherEntry"),
                         QStringLiteral("Update"),
                         this,
                         SLOT(onLauncherEntryUpdate(QString, QVariantMap, QDBusMessage)));
    }
    if (m_watcher) {
        delete m_watcher;
        m_watcher = nullptr;
    }
    if (m_active) {
        m_active = false;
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
    if (const auto it = properties.constFind(QStringLiteral("count")); it != properties.constEnd()) {
        qint64 parsed = 0;
        if (parseCount(it.value(), parsed)) {
            state.count = parsed;
            state.countSeq = ++m_seq;
        }
    }
    if (const auto it = properties.constFind(QStringLiteral("count-visible")); it != properties.constEnd()) {
        bool parsed = false;
        if (parseBool(it.value(), parsed)) {
            state.countVisible = parsed;
            state.countSeq = ++m_seq;
        }
    }
    if (const auto it = properties.constFind(QStringLiteral("progress")); it != properties.constEnd()) {
        double parsed = 0.0;
        if (parseProgress(it.value(), parsed)) {
            state.progress = parsed;
            state.progressSeq = ++m_seq;
        }
    }
    if (const auto it = properties.constFind(QStringLiteral("progress-visible")); it != properties.constEnd()) {
        bool parsed = false;
        if (parseBool(it.value(), parsed)) {
            state.progressVisible = parsed;
            state.progressSeq = ++m_seq;
        }
    }
    if (const auto it = properties.constFind(QStringLiteral("urgent")); it != properties.constEnd()) {
        bool parsed = false;
        if (parseBool(it.value(), parsed)) {
            state.urgent = parsed;
        }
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
