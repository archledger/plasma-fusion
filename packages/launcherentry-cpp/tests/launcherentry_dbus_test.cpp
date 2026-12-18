/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include <QDBusConnection>
#include <QDBusMessage>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QScopedPointer>
#include <QTest>
#include <QUrl>
#include <QVariantMap>

#include <limits>

namespace
{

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
    void wildcardPathSignalAndUnregistrationCleanup();
    void notificationManagerJobsPathIsIgnored();
    void wireSanitizationAndMultiSenderFallback();
};

void LauncherEntryDbusTest::initTestCase()
{
    QVERIFY2(QDBusConnection::sessionBus().isConnected(), "Expected a private dbus-run-session bus");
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
