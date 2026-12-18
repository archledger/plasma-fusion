/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusReply>
#include <QEventLoop>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QScopedPointer>
#include <QTest>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>

#include <limits>

namespace
{

constexpr QLatin1StringView kUnityService("com.canonical.Unity");
constexpr QLatin1StringView kUnityPath("/Unity");

bool busHasUnityOwner(const QDBusConnection &bus)
{
    QDBusConnectionInterface *iface = bus.interface();
    if (!iface) {
        return false;
    }
    const QDBusReply<bool> reply = iface->isServiceRegistered(QString(kUnityService));
    return reply.isValid() && reply.value();
}

QString busUnityOwner(const QDBusConnection &bus)
{
    QDBusConnectionInterface *iface = bus.interface();
    if (!iface) {
        return {};
    }
    const QDBusReply<QString> reply = iface->serviceOwner(QString(kUnityService));
    return reply.isValid() ? reply.value() : QString();
}

bool introspectUnityObject(const QDBusConnection &bus)
{
    // Use asyncCall + a local QEventLoop because the target /Unity object lives on the same Qt
    // main thread inside this test process; a blocking QDBus::Block call would starve dispatch.
    QDBusMessage call = QDBusMessage::createMethodCall(QString(kUnityService),
                                                       QString(kUnityPath),
                                                       QStringLiteral("org.freedesktop.DBus.Introspectable"),
                                                       QStringLiteral("Introspect"));
    QDBusPendingCall pending = bus.asyncCall(call);
    QDBusPendingCallWatcher watcher(pending);
    QEventLoop loop;
    QObject::connect(&watcher, &QDBusPendingCallWatcher::finished, &loop, &QEventLoop::quit);
    QTimer::singleShot(5000, &loop, &QEventLoop::quit);
    if (!watcher.isFinished()) {
        loop.exec();
    }
    if (!watcher.isFinished()) {
        return false;
    }
    const QDBusPendingReply<QString> reply = watcher;
    return reply.isValid() && reply.value().contains(QLatin1String("<node"));
}

void emitLauncherUpdate(QDBusConnection &bus, const QString &path, const QString &appUri, const QVariantMap &props)
{
    QDBusMessage sig = QDBusMessage::createSignal(path, QStringLiteral("com.canonical.Unity.LauncherEntry"), QStringLiteral("Update"));
    sig << appUri << props;
    QVERIFY(bus.send(sig));
}

QObject *createMonitorHost(QQmlEngine &engine)
{
    QQmlComponent component(&engine);
    component.setData(QByteArrayLiteral("import QtQml\n"
                                        "import org.plasmafusion.launcherentry 1.0\n"
                                        "QtObject {\n"
                                        "    readonly property LauncherEntryMonitor monitor: LauncherEntryMonitor {}\n"
                                        "    readonly property var entries: monitor.entries\n"
                                        "    readonly property bool active: monitor.active\n"
                                        "}\n"),
                      QUrl::fromLocalFile(QStringLiteral("/LauncherEntryQmlTest.qml")));
    if (component.status() != QQmlComponent::Ready) {
        qWarning("QQmlComponent failed: %s", qPrintable(component.errorString()));
        return nullptr;
    }
    return component.create();
}

} // namespace

class LauncherEntryDbusTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase();
    void unityServiceHandshakeAndMultiInstanceCoexistence();
    void preExistingExternalUnityOwnerToleratedAndHandedOver();
    void preExistingSameProcessUnityOwnerPreservedAndClaimedOnRelease();
    void wildcardPathSignalAndUnregistrationCleanup();
    void notificationManagerJobsPathIsIgnored();
    void wireSanitizationAndMultiSenderFallback();
};

void LauncherEntryDbusTest::initTestCase()
{
    QVERIFY2(QDBusConnection::sessionBus().isConnected(), "Expected a private dbus-run-session bus");
}

void LauncherEntryDbusTest::unityServiceHandshakeAndMultiInstanceCoexistence()
{
    const QString probeConnName = QStringLiteral("pf-test-unity-probe");
    QDBusConnection probe = QDBusConnection::connectToBus(QDBusConnection::SessionBus, probeConnName);
    QVERIFY(probe.isConnected());

    // Nothing advertises com.canonical.Unity before a monitor starts.
    QVERIFY(!busHasUnityOwner(probe));

    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    QScopedPointer<QObject> host1(createMonitorHost(engine));
    QVERIFY(!host1.isNull());
    QCOMPARE(host1->property("active").toBool(), true);
    QVERIFY(busHasUnityOwner(probe));
    QCOMPARE(busUnityOwner(probe), QDBusConnection::sessionBus().baseService());
    QVERIFY(introspectUnityObject(probe));

    // A second dock instance in the same process (multi-monitor setup) must coexist cleanly.
    QScopedPointer<QObject> host2(createMonitorHost(engine));
    QVERIFY(!host2.isNull());
    QCOMPARE(host2->property("active").toBool(), true);
    QCOMPARE(host1->property("active").toBool(), true);
    QCOMPARE(busUnityOwner(probe), QDBusConnection::sessionBus().baseService());
    QVERIFY(introspectUnityObject(probe));

    emitLauncherUpdate(probe,
                       QStringLiteral("/com/canonical/unity/launcherentry/777"),
                       QStringLiteral("application://google-chrome.desktop"),
                       {{QStringLiteral("progress"), 0.5}, {QStringLiteral("progress-visible"), true}});
    QTRY_COMPARE(host1->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap().value(QStringLiteral("progress")).toDouble(), 0.5);
    QTRY_COMPARE(host2->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap().value(QStringLiteral("progress")).toDouble(), 0.5);

    // Destroying the first monitor must keep com.canonical.Unity and /Unity alive for host2.
    host1.reset();
    QVERIFY(busHasUnityOwner(probe));
    QCOMPARE(busUnityOwner(probe), QDBusConnection::sessionBus().baseService());
    QVERIFY(introspectUnityObject(probe));
    QCOMPARE(host2->property("active").toBool(), true);

    emitLauncherUpdate(probe,
                       QStringLiteral("/com/canonical/unity/launcherentry/777"),
                       QStringLiteral("application://google-chrome.desktop"),
                       {{QStringLiteral("progress"), 0.9}});
    QTRY_COMPARE(host2->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap().value(QStringLiteral("progress")).toDouble(), 0.9);

    // Destroying the last monitor releases com.canonical.Unity and unregisters /Unity.
    host2.reset();
    QTRY_VERIFY(!busHasUnityOwner(probe));
    QCOMPARE(QDBusConnection::sessionBus().objectRegisteredAt(QString(kUnityPath)), nullptr);

    probe = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(probeConnName);
}

void LauncherEntryDbusTest::preExistingExternalUnityOwnerToleratedAndHandedOver()
{
    const QString extConnName = QStringLiteral("pf-test-external-unity");
    const QString senderConnName = QStringLiteral("pf-test-external-sender");
    QDBusConnection ext = QDBusConnection::connectToBus(QDBusConnection::SessionBus, extConnName);
    QDBusConnection sender = QDBusConnection::connectToBus(QDBusConnection::SessionBus, senderConnName);
    QVERIFY(ext.isConnected());
    QVERIFY(sender.isConnected());

    QObject extUnityObj;
    QVERIFY(ext.registerObject(QString(kUnityPath), &extUnityObj));
    QVERIFY(ext.registerService(QString(kUnityService)));
    const QString extBase = ext.baseService();
    QCOMPARE(busUnityOwner(sender), extBase);

    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    // Teardown while external owner is still active must leave external owner untouched.
    {
        QScopedPointer<QObject> tempHost(createMonitorHost(engine));
        QVERIFY(!tempHost.isNull());
        QCOMPARE(tempHost->property("active").toBool(), true);
        QCOMPARE(busUnityOwner(sender), extBase);
    }
    QCOMPARE(busUnityOwner(sender), extBase);

    // While queued behind an external owner, the monitor is active and receives signals, and
    // seamlessly takes over com.canonical.Unity if the external owner exits.
    QScopedPointer<QObject> host(createMonitorHost(engine));
    QVERIFY(!host.isNull());
    QCOMPARE(host->property("active").toBool(), true);
    QCOMPARE(busUnityOwner(sender), extBase);

    emitLauncherUpdate(sender,
                       QStringLiteral("/com/canonical/unity/launcherentry/888"),
                       QStringLiteral("application://chromium.desktop"),
                       {{QStringLiteral("progress"), 0.42}, {QStringLiteral("progress-visible"), true}});
    QTRY_COMPARE(host->property("entries").toMap().value(QStringLiteral("chromium")).toMap().value(QStringLiteral("progress")).toDouble(), 0.42);

    ext = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(extConnName);

    QTRY_COMPARE(busUnityOwner(sender), QDBusConnection::sessionBus().baseService());
    QVERIFY(introspectUnityObject(sender));
    QCOMPARE(host->property("active").toBool(), true);

    host.reset();
    QTRY_VERIFY(!busHasUnityOwner(sender));
    QCOMPARE(QDBusConnection::sessionBus().objectRegisteredAt(QString(kUnityPath)), nullptr);

    sender = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(senderConnName);
}

void LauncherEntryDbusTest::preExistingSameProcessUnityOwnerPreservedAndClaimedOnRelease()
{
    QDBusConnection session = QDBusConnection::sessionBus();
    const QString probeConnName = QStringLiteral("pf-test-sameproc-probe");
    QDBusConnection probe = QDBusConnection::connectToBus(QDBusConnection::SessionBus, probeConnName);
    QVERIFY(probe.isConnected());

    // Simulate Plasma's stock SmartLauncherBackend registering /Unity and com.canonical.Unity
    // on the shared sessionBus() inside the same process before the dock loads.
    QObject stockBackend;
    QVERIFY(session.registerObject(QString(kUnityPath), &stockBackend));
    QVERIFY(session.registerService(QString(kUnityService)));
    QCOMPARE(busUnityOwner(probe), session.baseService());

    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    {
        QScopedPointer<QObject> host1(createMonitorHost(engine));
        QVERIFY(!host1.isNull());
        QCOMPARE(host1->property("active").toBool(), true);
        QCOMPARE(session.objectRegisteredAt(QString(kUnityPath)), &stockBackend);
    }
    // Destroying our monitor must NOT drop the stock in-process component's registration.
    QCOMPARE(busUnityOwner(probe), session.baseService());
    QCOMPARE(session.objectRegisteredAt(QString(kUnityPath)), &stockBackend);

    // If the stock component later releases com.canonical.Unity and /Unity while our monitor is
    // alive, our monitor must seamlessly reclaim both.
    QScopedPointer<QObject> host2(createMonitorHost(engine));
    QVERIFY(!host2.isNull());
    QCOMPARE(host2->property("active").toBool(), true);

    QVERIFY(session.unregisterService(QString(kUnityService)));
    session.unregisterObject(QString(kUnityPath));

    QTRY_COMPARE(busUnityOwner(probe), session.baseService());
    QVERIFY(session.objectRegisteredAt(QString(kUnityPath)) != nullptr);
    QVERIFY(introspectUnityObject(probe));
    QCOMPARE(host2->property("active").toBool(), true);

    host2.reset();
    QTRY_VERIFY(!busHasUnityOwner(probe));
    QCOMPARE(session.objectRegisteredAt(QString(kUnityPath)), nullptr);

    probe = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(probeConnName);
}

void LauncherEntryDbusTest::wildcardPathSignalAndUnregistrationCleanup()
{
    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    QScopedPointer<QObject> host(createMonitorHost(engine));
    QVERIFY(!host.isNull());
    QCOMPARE(host->property("active").toBool(), true);
    QVERIFY(host->property("entries").toMap().isEmpty());

    const QString chromeConnName = QStringLiteral("pf-test-chrome");
    const QString discordConnName = QStringLiteral("pf-test-discord");

    QDBusConnection chrome = QDBusConnection::connectToBus(QDBusConnection::SessionBus, chromeConnName);
    QDBusConnection discord = QDBusConnection::connectToBus(QDBusConnection::SessionBus, discordConnName);
    QVERIFY(chrome.isConnected());
    QVERIFY(discord.isConnected());

    // Chrome broadcasts download progress from an arbitrary per-process numeric object path.
    emitLauncherUpdate(chrome,
                       QStringLiteral("/com/canonical/unity/launcherentry/12345"),
                       QStringLiteral("application://google-chrome.desktop"),
                       {{QStringLiteral("progress"), 0.35}, {QStringLiteral("progress-visible"), true}});

    QTRY_VERIFY(host->property("entries").toMap().contains(QStringLiteral("google-chrome")));
    QVariantMap chromeEntry = host->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(chromeEntry.value(QStringLiteral("progress")).toDouble(), 0.35);
    QCOMPARE(chromeEntry.value(QStringLiteral("progressVisible")).toBool(), true);
    QCOMPARE(chromeEntry.value(QStringLiteral("countVisible")).toBool(), false);

    // Partial update from Chrome only carries the new progress value.
    emitLauncherUpdate(chrome,
                       QStringLiteral("/com/canonical/unity/launcherentry/12345"),
                       QStringLiteral("application://google-chrome.desktop"),
                       {{QStringLiteral("progress"), 0.75}});
    QTRY_COMPARE(host->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap().value(QStringLiteral("progress")).toDouble(), 0.75);
    QCOMPARE(host->property("entries").toMap().value(QStringLiteral("google-chrome")).toMap().value(QStringLiteral("progressVisible")).toBool(), true);

    // Electron / Discord broadcasts an unread badge count from a different object path.
    emitLauncherUpdate(discord,
                       QStringLiteral("/com/canonical/unity/launcherentry/987654"),
                       QStringLiteral("application://discord.desktop"),
                       {{QStringLiteral("count"), qint64(4)}, {QStringLiteral("count-visible"), true}, {QStringLiteral("urgent"), true}});
    QTRY_VERIFY(host->property("entries").toMap().contains(QStringLiteral("discord")));
    const QVariantMap discordEntry = host->property("entries").toMap().value(QStringLiteral("discord")).toMap();
    QCOMPARE(discordEntry.value(QStringLiteral("count")).toLongLong(), 4);
    QCOMPARE(discordEntry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(discordEntry.value(QStringLiteral("urgent")).toBool(), true);

    // Closing Chrome drops its bus connection; serviceUnregistered must clear its progress ring
    // while leaving Discord untouched. Release the local QDBusConnection handle before calling
    // disconnectFromBus so QtDBus actually closes the underlying socket.
    chrome = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(chromeConnName);
    QTRY_VERIFY(!host->property("entries").toMap().contains(QStringLiteral("google-chrome")));
    QVERIFY(host->property("entries").toMap().contains(QStringLiteral("discord")));

    // Closing Discord clears the last entry.
    discord = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(discordConnName);
    QTRY_VERIFY(host->property("entries").toMap().isEmpty());
}

void LauncherEntryDbusTest::notificationManagerJobsPathIsIgnored()
{
    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    QScopedPointer<QObject> host(createMonitorHost(engine));
    QVERIFY(!host.isNull());
    QCOMPARE(host->property("active").toBool(), true);

    const QString senderName = QStringLiteral("pf-test-notif-jobs");
    QDBusConnection sender = QDBusConnection::connectToBus(QDBusConnection::SessionBus, senderName);
    QVERIFY(sender.isConnected());

    // Plasma's libnotificationmanager broadcasts KIO jobs on /org/kde/notificationmanager/jobs
    // with count-visible=true. The dock uses TransferJobs.qml for KIO jobs and must ignore this
    // path so job counts do not pollute unread notification badges.
    emitLauncherUpdate(sender,
                       QStringLiteral("/org/kde/notificationmanager/jobs"),
                       QStringLiteral("application://org.kde.dolphin.desktop"),
                       {{QStringLiteral("count"), qint64(2)},
                        {QStringLiteral("count-visible"), true},
                        {QStringLiteral("progress"), 0.5},
                        {QStringLiteral("progress-visible"), true}});

    // Also send a normal app update on the same connection as a fence so we know the bus delivered
    // the earlier message too.
    emitLauncherUpdate(sender,
                       QStringLiteral("/com/canonical/unity/launcherentry/42"),
                       QStringLiteral("application://chrome-pwa123-Default.desktop"),
                       {{QStringLiteral("count"), qint64(1)}, {QStringLiteral("count-visible"), true}});

    QTRY_VERIFY(host->property("entries").toMap().contains(QStringLiteral("chrome-pwa123-Default")));
    QVERIFY(!host->property("entries").toMap().contains(QStringLiteral("org.kde.dolphin")));

    sender = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(senderName);
    QTRY_VERIFY(host->property("entries").toMap().isEmpty());
}

void LauncherEntryDbusTest::wireSanitizationAndMultiSenderFallback()
{
    QQmlEngine engine;
    engine.addImportPath(QStringLiteral(PF_QML_IMPORT_DIR));

    QScopedPointer<QObject> host(createMonitorHost(engine));
    QVERIFY(!host.isNull());

    const QString s1Name = QStringLiteral("pf-test-s1");
    const QString s2Name = QStringLiteral("pf-test-s2");
    QDBusConnection s1 = QDBusConnection::connectToBus(QDBusConnection::SessionBus, s1Name);
    QDBusConnection s2 = QDBusConnection::connectToBus(QDBusConnection::SessionBus, s2Name);
    QVERIFY(s1.isConnected());
    QVERIFY(s2.isConnected());

    // Malformed URI rejected; out-of-range progress and count clamped on wire delivery.
    emitLauncherUpdate(s1,
                       QStringLiteral("/com/canonical/unity/launcherentry/101"),
                       QStringLiteral("application://../escape.desktop"),
                       {{QStringLiteral("count"), qint64(5)}, {QStringLiteral("count-visible"), true}});
    emitLauncherUpdate(s1,
                       QStringLiteral("/com/canonical/unity/launcherentry/101"),
                       QStringLiteral("application://brave-browser.desktop"),
                       {{QStringLiteral("count"), qint64(1500000)}, {QStringLiteral("count-visible"), true}});
    // Wait for s1's count before emitting on s2 because cross-connection delivery is unordered.
    QTRY_VERIFY(host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap().value(QStringLiteral("countVisible")).toBool());
    emitLauncherUpdate(s2,
                       QStringLiteral("/com/canonical/unity/launcherentry/202"),
                       QStringLiteral("application://brave-browser.desktop"),
                       {{QStringLiteral("progress"), 2.5}, {QStringLiteral("progress-visible"), true}});

    QTRY_VERIFY(host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap().value(QStringLiteral("progressVisible")).toBool());
    QVariantMap brave = host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap();
    QCOMPARE(brave.value(QStringLiteral("count")).toLongLong(), 999999);
    QCOMPARE(brave.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(brave.value(QStringLiteral("progress")).toDouble(), 1.0);
    QCOMPARE(host->property("entries").toMap().size(), 1);

    // NaN over wire does not corrupt existing valid progress.
    emitLauncherUpdate(s2,
                       QStringLiteral("/com/canonical/unity/launcherentry/202"),
                       QStringLiteral("application://brave-browser.desktop"),
                       {{QStringLiteral("progress"), std::numeric_limits<double>::quiet_NaN()}});
    // Fence via s2 urgent flag to ensure the NaN signal was processed.
    emitLauncherUpdate(s2,
                       QStringLiteral("/com/canonical/unity/launcherentry/202"),
                       QStringLiteral("application://brave-browser.desktop"),
                       {{QStringLiteral("urgent"), true}});
    QTRY_VERIFY(host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap().value(QStringLiteral("urgent")).toBool());
    QCOMPARE(host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap().value(QStringLiteral("progress")).toDouble(), 1.0);

    // Disconnecting s2 clears progress & urgent while s1's count stays intact.
    s2 = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(s2Name);
    QTRY_VERIFY(!host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap().value(QStringLiteral("progressVisible")).toBool());
    brave = host->property("entries").toMap().value(QStringLiteral("brave-browser")).toMap();
    QCOMPARE(brave.value(QStringLiteral("count")).toLongLong(), 999999);
    QCOMPARE(brave.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(brave.value(QStringLiteral("urgent")).toBool(), false);

    s1 = QDBusConnection(QString());
    QDBusConnection::disconnectFromBus(s1Name);
    QTRY_VERIFY(host->property("entries").toMap().isEmpty());
}

QTEST_GUILESS_MAIN(LauncherEntryDbusTest)

#include "launcherentry_dbus_test.moc"
