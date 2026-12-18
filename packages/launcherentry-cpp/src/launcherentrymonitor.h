/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#pragma once

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusServiceWatcher>
#include <QHash>
#include <QObject>
#include <QString>
#include <QVariantMap>
#include <qqmlregistration.h>

namespace PlasmaFusion
{

class UnityBusRegistration;

// Listens on the session D-Bus for com.canonical.Unity.LauncherEntry.Update(s uri, a{sv} props)
// signals from any sender and any object path, matching Plasma's SmartLauncher. Advertises Unity
// launcher availability (/Unity + com.canonical.Unity) via a ref-counted per-bus registration so
// browsers such as Chromium publish download progress, exposes sanitized per-desktop-id state
// ({count, countVisible, progress, progressVisible, urgent}) to the Plasma Fusion dock, and clears
// stale state automatically when a sending application leaves the bus.
class LauncherEntryMonitor : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantMap entries READ entries NOTIFY entriesChanged)
    Q_PROPERTY(bool active READ isActive NOTIFY activeChanged)

public:
    static constexpr qint64 kMaxCount = 999999;
    static constexpr int kMaxSenders = 256;
    static constexpr int kMaxAppsPerSender = 64;

    explicit LauncherEntryMonitor(QObject *parent = nullptr);
    explicit LauncherEntryMonitor(const QDBusConnection &connection, QObject *parent = nullptr);
    ~LauncherEntryMonitor() override;

    QVariantMap entries() const;
    bool isActive() const;

    // Normalizes a LauncherEntry URI ("application://google-chrome.desktop", "application://foo",
    // or a bare desktop id) to the dock's desktop-id key (case preserved, single trailing
    // ".desktop" stripped). Returns an empty string for malformed, non-application-scheme,
    // oversized, traversal, or control-character inputs.
    static QString normalizeAppId(const QString &appUri);

    // Applies one Update signal payload for a sender (exposed publicly for offline unit tests).
    void applyUpdate(const QString &sender, const QString &appUri, const QVariantMap &properties);

    // Drops all entries owned by a sender that left the bus (exposed publicly for unit tests).
    void handleServiceUnregistered(const QString &sender);

Q_SIGNALS:
    void entriesChanged();
    void activeChanged();

private Q_SLOTS:
    void onLauncherEntryUpdate(const QString &appUri, const QVariantMap &properties, const QDBusMessage &message);

private:
    friend class UnityBusRegistration;

    struct EntryState {
        qint64 count = 0;
        bool countVisible = false;
        quint64 countSeq = 0;
        double progress = 0.0;
        bool progressVisible = false;
        quint64 progressSeq = 0;
        bool urgent = false;
    };

    void connectToBus(const QDBusConnection &connection);
    void disconnectFromBus();
    void updateActiveState();
    bool recomputeAppEntry(const QString &appId);
    static bool parseCount(const QVariant &value, qint64 &out);
    static bool parseProgress(const QVariant &value, double &out);
    static bool parseBool(const QVariant &value, bool &out);
    static QVariant unwrapVariant(const QVariant &value);

    QDBusConnection m_bus;
    QDBusServiceWatcher *m_watcher = nullptr;
    UnityBusRegistration *m_unityRegistration = nullptr;
    bool m_signalConnected = false;
    bool m_active = false;
    quint64 m_seq = 0;
    // sender unique name -> (normalized appId -> per-sender merged state)
    QHash<QString, QHash<QString, EntryState>> m_senderEntries;
    QVariantMap m_entries;
};

} // namespace PlasmaFusion
