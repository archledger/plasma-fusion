/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "launcherentrymonitor.h"

#include <QDBusVariant>
#include <QDir>
#include <QProcess>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryFile>
#include <QTest>

#include <cmath>
#include <limits>

using PlasmaFusion::LauncherEntryMonitor;

namespace
{

QDBusConnection offlineConnection()
{
    return QDBusConnection(QStringLiteral("pf-launcherentry-offline-test"));
}

} // namespace

class LauncherEntryUnitTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void normalizeAppId_data();
    void normalizeAppId();
    void partialUpdatesPreserveFields();
    void clampingAndInvalidPropertyTypes();
    void multiSenderLifecycleAndCleanup();
    void boundedSendersAndApps();
    void deniedUnityServiceMarksMonitorInactive();
};

void LauncherEntryUnitTest::normalizeAppId_data()
{
    QTest::addColumn<QString>("input");
    QTest::addColumn<QString>("expected");

    QTest::newRow("chrome-uri") << QStringLiteral("application://google-chrome.desktop") << QStringLiteral("google-chrome");
    QTest::newRow("chrome-pwa-preserves-case") << QStringLiteral("application://chrome-abc123-Default.desktop") << QStringLiteral("chrome-abc123-Default");
    QTest::newRow("slack-preserves-case") << QStringLiteral("application://com.slack.Slack.desktop") << QStringLiteral("com.slack.Slack");
    QTest::newRow("telegram-double-desktop-suffix") << QStringLiteral("application://org.telegram.desktop.desktop") << QStringLiteral("org.telegram.desktop");
    QTest::newRow("scheme-without-suffix") << QStringLiteral("application://firefox") << QStringLiteral("firefox");
    QTest::newRow("scheme-case-insensitive") << QStringLiteral("APPLICATION://brave-browser.desktop") << QStringLiteral("brave-browser");
    QTest::newRow("bare-desktop-file") << QStringLiteral("google-chrome.desktop") << QStringLiteral("google-chrome");
    QTest::newRow("bare-desktop-id") << QStringLiteral("org.kde.dolphin") << QStringLiteral("org.kde.dolphin");
    QTest::newRow("percent-encoded-space") << QStringLiteral("application://My%20App.desktop") << QStringLiteral("My App");
    QTest::newRow("percent-encoded-dash") << QStringLiteral("application://chrome%2Dapp.desktop") << QStringLiteral("chrome-app");

    // Rejected inputs
    QTest::newRow("empty") << QString() << QString();
    QTest::newRow("scheme-only") << QStringLiteral("application://") << QString();
    QTest::newRow("dot-desktop-only") << QStringLiteral("application://.desktop") << QString();
    QTest::newRow("hidden-dot-prefix") << QStringLiteral("application://.hidden.desktop") << QString();
    QTest::newRow("http-scheme-rejected") << QStringLiteral("http://evil.example/app.desktop") << QString();
    QTest::newRow("file-scheme-rejected") << QStringLiteral("file:///usr/share/applications/foo.desktop") << QString();
    QTest::newRow("javascript-scheme-rejected") << QStringLiteral("javascript:alert(1)") << QString();
    QTest::newRow("path-traversal") << QStringLiteral("application://../etc/passwd.desktop") << QString();
    QTest::newRow("nested-slash") << QStringLiteral("application://foo/bar.desktop") << QString();
    QTest::newRow("encoded-slash") << QStringLiteral("application://foo%2Fbar.desktop") << QString();
    QTest::newRow("encoded-backslash") << QStringLiteral("application://foo%5Cbar.desktop") << QString();
    QTest::newRow("encoded-nul") << QStringLiteral("application://foo%00bar.desktop") << QString();
    QTest::newRow("truncated-percent") << QStringLiteral("application://foo%2.desktop") << QString();
    QTest::newRow("bad-percent-hex") << QStringLiteral("application://foo%ZZbar.desktop") << QString();
    QTest::newRow("control-newline") << QStringLiteral("application://foo\nbar.desktop") << QString();
    QTest::newRow("proto-pollution") << QStringLiteral("application://__proto__.desktop") << QString();
    QTest::newRow("constructor-key") << QStringLiteral("application://constructor.desktop") << QString();
    QTest::newRow("prototype-key") << QStringLiteral("application://prototype.desktop") << QString();
    QTest::newRow("oversized") << (QStringLiteral("application://") + QString(300, u'a') + QStringLiteral(".desktop")) << QString();
}

void LauncherEntryUnitTest::normalizeAppId()
{
    QFETCH(QString, input);
    QFETCH(QString, expected);
    QCOMPARE(LauncherEntryMonitor::normalizeAppId(input), expected);
}

void LauncherEntryUnitTest::partialUpdatesPreserveFields()
{
    LauncherEntryMonitor monitor(offlineConnection());
    QVERIFY(!monitor.isActive());
    QSignalSpy spy(&monitor, &LauncherEntryMonitor::entriesChanged);

    // Electron / Slack sets unread badge count first.
    monitor.applyUpdate(QStringLiteral(":1.10"),
                        QStringLiteral("application://com.slack.Slack.desktop"),
                        {{QStringLiteral("count"), qint64(7)}, {QStringLiteral("count-visible"), true}});
    QCOMPARE(spy.count(), 1);

    QVariantMap entry = monitor.entries().value(QStringLiteral("com.slack.Slack")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 7);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), false);
    QCOMPARE(entry.value(QStringLiteral("urgent")).toBool(), false);

    // Subsequent partial progress update must not wipe count / countVisible.
    monitor.applyUpdate(QStringLiteral(":1.10"),
                        QStringLiteral("application://com.slack.Slack.desktop"),
                        {{QStringLiteral("progress"), 0.42}, {QStringLiteral("progress-visible"), true}});
    QCOMPARE(spy.count(), 2);

    entry = monitor.entries().value(QStringLiteral("com.slack.Slack")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 7);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.42);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), true);

    // Subsequent progress-only update keeps progressVisible = true (Chrome download pattern).
    monitor.applyUpdate(QStringLiteral(":1.10"), QStringLiteral("application://com.slack.Slack.desktop"), {{QStringLiteral("progress"), 0.85}});
    QCOMPARE(spy.count(), 3);
    entry = monitor.entries().value(QStringLiteral("com.slack.Slack")).toMap();
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.85);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), true);

    // Hiding progress keeps count; hiding both removes the exported entry.
    monitor.applyUpdate(QStringLiteral(":1.10"), QStringLiteral("application://com.slack.Slack.desktop"), {{QStringLiteral("progress-visible"), false}});
    QCOMPARE(spy.count(), 4);
    entry = monitor.entries().value(QStringLiteral("com.slack.Slack")).toMap();
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), false);

    monitor.applyUpdate(QStringLiteral(":1.10"), QStringLiteral("application://com.slack.Slack.desktop"), {{QStringLiteral("count-visible"), false}});
    QCOMPARE(spy.count(), 5);
    QVERIFY(!monitor.entries().contains(QStringLiteral("com.slack.Slack")));

    // Re-enabling count-visible restores the remembered count while the sender is still alive.
    monitor.applyUpdate(QStringLiteral(":1.10"), QStringLiteral("application://com.slack.Slack.desktop"), {{QStringLiteral("count-visible"), true}});
    QCOMPARE(spy.count(), 6);
    entry = monitor.entries().value(QStringLiteral("com.slack.Slack")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 7);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);

    // Redundant identical update emits no spurious entriesChanged signal.
    monitor.applyUpdate(QStringLiteral(":1.10"), QStringLiteral("application://com.slack.Slack.desktop"), {{QStringLiteral("count"), qint64(7)}});
    QCOMPARE(spy.count(), 6);
}

void LauncherEntryUnitTest::clampingAndInvalidPropertyTypes()
{
    LauncherEntryMonitor monitor(offlineConnection());
    const QString sender = QStringLiteral(":1.20");
    const QString uri = QStringLiteral("application://google-chrome.desktop");

    // Negative and out-of-range numeric values are clamped safely.
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), qint64(-42)},
                            {QStringLiteral("count-visible"), true},
                            {QStringLiteral("progress"), -0.5},
                            {QStringLiteral("progress-visible"), true},
                        });
    QVariantMap entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 0);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.0);

    // Huge uint64 count and >1.0 progress clamp to upper bounds.
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), quint64(999999999ULL)},
                            {QStringLiteral("progress"), 4.25},
                        });
    entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), LauncherEntryMonitor::kMaxCount);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 1.0);

    // NaN, +Inf, -Inf, and wrong types (string / bool for numeric, int for bool) are ignored
    // without corrupting valid existing state.
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), qint64(5)},
                            {QStringLiteral("progress"), 0.5},
                        });
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), std::numeric_limits<double>::quiet_NaN()},
                            {QStringLiteral("progress"), std::numeric_limits<double>::infinity()},
                            {QStringLiteral("count-visible"), QStringLiteral("false")},
                            {QStringLiteral("progress-visible"), 0},
                            {QStringLiteral("urgent"), 1},
                        });
    entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 5);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.5);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("urgent")).toBool(), false);

    // Wrapped QDBusVariant values and negative infinity progress are handled cleanly.
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), QVariant::fromValue(QDBusVariant(qint64(12)))},
                            {QStringLiteral("progress"), -std::numeric_limits<double>::infinity()},
                            {QStringLiteral("urgent"), QVariant::fromValue(QDBusVariant(true))},
                        });
    entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 12);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.5);
    QCOMPARE(entry.value(QStringLiteral("urgent")).toBool(), true);

    // Bool sent for count/progress is rejected (never coerced to 1).
    monitor.applyUpdate(sender,
                        uri,
                        {
                            {QStringLiteral("count"), true},
                            {QStringLiteral("progress"), false},
                        });
    entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 12);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.5);

    // Malformed URI is ignored completely.
    monitor.applyUpdate(sender, QStringLiteral("http://evil/chrome.desktop"), {{QStringLiteral("count"), 9}, {QStringLiteral("count-visible"), true}});
    QCOMPARE(monitor.entries().size(), 1);
}

void LauncherEntryUnitTest::multiSenderLifecycleAndCleanup()
{
    LauncherEntryMonitor monitor(offlineConnection());
    QSignalSpy spy(&monitor, &LauncherEntryMonitor::entriesChanged);

    // Sender A sets an unread count for google-chrome; Sender B reports a download progress ring.
    monitor.applyUpdate(QStringLiteral(":1.100"),
                        QStringLiteral("application://google-chrome.desktop"),
                        {{QStringLiteral("count"), 3}, {QStringLiteral("count-visible"), true}});
    monitor.applyUpdate(QStringLiteral(":1.200"),
                        QStringLiteral("application://google-chrome.desktop"),
                        {{QStringLiteral("progress"), 0.65}, {QStringLiteral("progress-visible"), true}});

    QVariantMap entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 3);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progress")).toDouble(), 0.65);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), true);

    // Sender B exits: download ring clears, Sender A's unread count survives.
    monitor.handleServiceUnregistered(QStringLiteral(":1.200"));
    entry = monitor.entries().value(QStringLiteral("google-chrome")).toMap();
    QCOMPARE(entry.value(QStringLiteral("count")).toLongLong(), 3);
    QCOMPARE(entry.value(QStringLiteral("countVisible")).toBool(), true);
    QCOMPARE(entry.value(QStringLiteral("progressVisible")).toBool(), false);

    // Sender A exits: entry disappears completely.
    monitor.handleServiceUnregistered(QStringLiteral(":1.100"));
    QVERIFY(!monitor.entries().contains(QStringLiteral("google-chrome")));
    QVERIFY(monitor.entries().isEmpty());

    // Unregistering an unknown sender is a safe no-op.
    const int before = spy.count();
    monitor.handleServiceUnregistered(QStringLiteral(":1.999"));
    QCOMPARE(spy.count(), before);
}

void LauncherEntryUnitTest::boundedSendersAndApps()
{
    LauncherEntryMonitor monitor(offlineConnection());

    // Updates with only unknown or invalid fields must not consume per-sender app slots or sender slots.
    for (int i = 0; i < LauncherEntryMonitor::kMaxAppsPerSender + 10; ++i) {
        monitor.applyUpdate(QStringLiteral(":1.noisy"),
                            QStringLiteral("application://noise-%1.desktop").arg(i),
                            {{QStringLiteral("unknown-prop"), 42}, {QStringLiteral("count"), QStringLiteral("bad")}});
    }
    monitor.applyUpdate(QStringLiteral(":1.noisy"), QStringLiteral("application://real-app.desktop"), {{QStringLiteral("count"), 7}});
    QVERIFY(monitor.entries().isEmpty());
    monitor.applyUpdate(QStringLiteral(":1.noisy"), QStringLiteral("application://real-app.desktop"), {{QStringLiteral("count-visible"), true}});
    QCOMPARE(monitor.entries().value(QStringLiteral("real-app")).toMap().value(QStringLiteral("count")).toLongLong(), 7);
    monitor.handleServiceUnregistered(QStringLiteral(":1.noisy"));
    QVERIFY(monitor.entries().isEmpty());

    for (int i = 0; i < LauncherEntryMonitor::kMaxSenders + 10; ++i) {
        monitor.applyUpdate(QStringLiteral(":1.noop-%1").arg(i), QStringLiteral("application://noop.desktop"), {{QStringLiteral("unknown-prop"), true}});
    }

    // One sender cannot register more than kMaxAppsPerSender apps.
    for (int i = 0; i < LauncherEntryMonitor::kMaxAppsPerSender + 10; ++i) {
        monitor.applyUpdate(QStringLiteral(":1.flood"),
                            QStringLiteral("application://app-%1.desktop").arg(i),
                            {{QStringLiteral("count"), 1}, {QStringLiteral("count-visible"), true}});
    }
    QCOMPARE(monitor.entries().size(), LauncherEntryMonitor::kMaxAppsPerSender);
    monitor.handleServiceUnregistered(QStringLiteral(":1.flood"));
    QVERIFY(monitor.entries().isEmpty());

    // Total tracked senders are capped at kMaxSenders.
    for (int i = 0; i < LauncherEntryMonitor::kMaxSenders + 10; ++i) {
        monitor.applyUpdate(QStringLiteral(":1.%1").arg(i), QStringLiteral("application://sender-app-%1.desktop").arg(i), {{QStringLiteral("urgent"), true}});
    }
    QCOMPARE(monitor.entries().size(), LauncherEntryMonitor::kMaxSenders);
}

void LauncherEntryUnitTest::deniedUnityServiceMarksMonitorInactive()
{
    const QString dbusDaemon = QStandardPaths::findExecutable(QStringLiteral("dbus-daemon"));
    if (dbusDaemon.isEmpty()) {
        QSKIP("dbus-daemon not available");
    }

    QTemporaryFile conf(QDir::tempPath() + QStringLiteral("/pf-deny-unity-XXXXXX.conf"));
    QVERIFY(conf.open());
    const QByteArray tmpDirXml = QDir::tempPath().toHtmlEscaped().toUtf8();
    const QByteArray configXml = QByteArrayLiteral(
                                     "<!DOCTYPE busconfig PUBLIC \"-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN\"\n"
                                     " \"http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd\">\n"
                                     "<busconfig>\n"
                                     "  <type>session</type>\n"
                                     "  <keep_umask/>\n"
                                     "  <listen>unix:tmpdir=")
        + tmpDirXml
        + QByteArrayLiteral("</listen>\n"
                            "  <auth>EXTERNAL</auth>\n"
                            "  <policy context=\"default\">\n"
                            "    <allow send_destination=\"*\" eavesdrop=\"true\"/>\n"
                            "    <allow eavesdrop=\"true\"/>\n"
                            "    <allow own=\"*\"/>\n"
                            "    <deny own=\"com.canonical.Unity\"/>\n"
                            "  </policy>\n"
                            "</busconfig>\n");
    QCOMPARE(conf.write(configXml), configXml.size());
    conf.flush();

    QProcess daemon;
    daemon.start(dbusDaemon, {QStringLiteral("--nofork"), QStringLiteral("--print-address=1"), QStringLiteral("--config-file=") + conf.fileName()});
    QVERIFY2(daemon.waitForStarted(5000), qPrintable(daemon.errorString()));

    struct DaemonGuard {
        QProcess *proc;
        ~DaemonGuard()
        {
            if (proc->state() != QProcess::NotRunning) {
                proc->terminate();
                if (!proc->waitForFinished(3000)) {
                    proc->kill();
                    proc->waitForFinished(2000);
                }
            }
        }
    } guard{&daemon};

    QVERIFY(daemon.waitForReadyRead(5000));
    const QString address = QString::fromUtf8(daemon.readLine()).trimmed();
    QVERIFY(!address.isEmpty());

    const QString connName = QStringLiteral("pf-test-denied-unity");
    {
        QDBusConnection restricted = QDBusConnection::connectToBus(address, connName);
        QVERIFY(restricted.isConnected());

        LauncherEntryMonitor monitor(restricted);
        QCOMPARE(monitor.isActive(), false);
        QCOMPARE(restricted.objectRegisteredAt(QStringLiteral("/Unity")), nullptr);
    }
    QDBusConnection::disconnectFromBus(connName);
}

QTEST_GUILESS_MAIN(LauncherEntryUnitTest)

#include "launcherentry_unit_test.moc"
