// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// Offscreen interaction, keyboard shortcut ownership, track switching while playing and paused,
// track rejection, Unicode sanitization, accessibility, narrow reflow, and touch checks against
// the real Main.qml and MediaViewer.qml.

#include "offlinenetwork.h"
#include "quicklook.h"
#include "thumbnails.h"

#include <KLocalizedQmlContext>
#include <KLocalizedString>

#include <QAccessible>
#include <QDir>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QMetaObject>
#include <QMetaProperty>
#include <QObject>
#include <QPointingDevice>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQmlExpression>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QScopeGuard>
#include <QSignalSpy>
#include <QTest>
#include <QUrl>
#include <QVariant>

#include <algorithm>
#include <cmath>
#include <memory>

namespace
{
class SpyQuickLookSession : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY filesChanged)
    Q_PROPERTY(int index READ index NOTIFY currentChanged)
    Q_PROPERTY(QuickLookItem *current READ current NOTIFY currentChanged)

public:
    explicit SpyQuickLookSession(QObject *parent = nullptr)
        : QObject(parent)
    {
        connect(&m_inner, &QuickLookSession::filesChanged, this, &SpyQuickLookSession::filesChanged);
        connect(&m_inner, &QuickLookSession::currentChanged, this, &SpyQuickLookSession::currentChanged);
    }

    bool setFiles(const QStringList &files, const QString &workingDirectory)
    {
        m_externalOpenCount = 0;
        return m_inner.setFiles(files, workingDirectory);
    }

    int count() const
    {
        return m_inner.count();
    }

    int index() const
    {
        return m_inner.index();
    }

    QuickLookItem *current() const
    {
        return m_inner.current();
    }

    int externalOpenCount() const
    {
        return m_externalOpenCount;
    }

    bool externalOpenRequested() const
    {
        return m_externalOpenCount > 0;
    }

    Q_INVOKABLE void next()
    {
        m_inner.next();
    }

    Q_INVOKABLE void previous()
    {
        m_inner.previous();
    }

    // Spy only: never invoke KIO::OpenUrlJob or launch any external application in tests.
    Q_INVOKABLE void openCurrent()
    {
        ++m_externalOpenCount;
    }

    Q_INVOKABLE void writeReport(const QString &file, const QVariantList &entries)
    {
        m_inner.writeReport(file, entries);
    }

    Q_INVOKABLE QString clipboardText() const
    {
        return m_inner.clipboardText();
    }

Q_SIGNALS:
    void filesChanged();
    void currentChanged();

private:
    QuickLookSession m_inner;
    int m_externalOpenCount = 0;
};

QQuickItem *findVisualByName(QQuickItem *root, const QString &name)
{
    if (!root) {
        return nullptr;
    }
    if (root->objectName() == name) {
        return root;
    }
    const auto children = root->childItems();
    for (QQuickItem *child : children) {
        if (QQuickItem *found = findVisualByName(child, name)) {
            return found;
        }
    }
    return nullptr;
}

template<typename Predicate>
QQuickItem *findVisualWhere(QQuickItem *root, const Predicate &predicate)
{
    if (!root) {
        return nullptr;
    }
    if (predicate(root)) {
        return root;
    }
    const auto children = root->childItems();
    for (QQuickItem *child : children) {
        if (QQuickItem *found = findVisualWhere(child, predicate)) {
            return found;
        }
    }
    return nullptr;
}

qreal position(const QObject *player)
{
    return player->property("position").toReal();
}

// QMediaPlayer::playbackState by its enumerator name, without linking Qt Multimedia.
QString playbackState(const QObject *player)
{
    const QMetaObject *meta = player->metaObject();
    const QMetaProperty property = meta->property(meta->indexOfProperty("playbackState"));
    return QString::fromLatin1(property.enumerator().valueToKey(property.read(player).toInt()));
}

// A slider drag ends like this: the new value, then moved(), which MediaViewer turns into a seek.
bool sliderSeek(QQuickItem *slider, qreal target)
{
    return slider->setProperty("value", target) && QMetaObject::invokeMethod(slider, "moved");
}

struct PlayingSpan {
    qreal lowest = 0;
    qreal highest = 0;
    qreal last = 0;
    bool reached = false;
};

// Samples the position of a playing player from now on, every 50 ms of wall-clock time, so a slow
// event loop lengthens the gaps but not the span: the lowest sample shows a snap back to an
// earlier passage, the highest a jump forward. Stops once the position reaches `target` after at
// least `minimumMs`, or at `capMs`.
PlayingSpan observePlaying(const QObject *player, qreal target, int minimumMs, int capMs)
{
    QElapsedTimer timer;
    timer.start();
    PlayingSpan span;
    span.lowest = span.highest = position(player);
    for (;;) {
        const qreal pos = position(player);
        span.lowest = std::min(span.lowest, pos);
        span.highest = std::max(span.highest, pos);
        span.last = pos;
        if (pos >= target && timer.elapsed() >= minimumMs) {
            span.reached = true;
            return span;
        }
        if (timer.elapsed() >= capMs) {
            return span;
        }
        QTest::qWait(50);
    }
}

bool hasUnpairedSurrogate(const QString &text)
{
    for (qsizetype i = 0; i < text.size(); ++i) {
        const QChar ch = text.at(i);
        if (ch.isHighSurrogate()) {
            if (i + 1 >= text.size() || !text.at(i + 1).isLowSurrogate()) {
                return true;
            }
            ++i;
        } else if (ch.isLowSurrogate()) {
            return true;
        }
    }
    return false;
}
}

class QuickLookViewerTest : public QObject
{
    Q_OBJECT

private:
    QString samplePath(const QString &name) const
    {
        return QDir(m_samplesDir).filePath(name);
    }

    bool openSession(const QStringList &names, int width = 900, int height = 600)
    {
        m_window.reset();
        m_session = std::make_unique<SpyQuickLookSession>();
        QStringList paths;
        paths.reserve(names.size());
        for (const QString &name : names) {
            paths << samplePath(name);
        }
        if (!m_session->setFiles(paths, m_samplesDir)) {
            return false;
        }
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(QUICKLOOK_QML_DIR "/Main.qml")));
        if (!component.isReady()) {
            qWarning("Main.qml load error: %s", qPrintable(component.errorString()));
            return false;
        }
        QObject *obj = component.createWithInitialProperties({{QStringLiteral("session"), QVariant::fromValue(m_session.get())}});
        m_window.reset(qobject_cast<QQuickWindow *>(obj));
        if (!m_window) {
            delete obj;
            return false;
        }
        m_window->resize(width, height);
        m_window->show();
        m_window->requestActivate();
        return QTest::qWaitForWindowActive(m_window.get(), 5000);
    }

    QQuickItem *currentViewer() const
    {
        if (!m_window) {
            return nullptr;
        }
        QQuickItem *loader = findVisualByName(m_window->contentItem(), QStringLiteral("viewer"));
        return loader ? loader->property("item").value<QQuickItem *>() : nullptr;
    }

    QQuickItem *waitForMediaViewerReady(int expectedTracks = -1) const
    {
        QQuickItem *viewer = nullptr;
        const bool ok = QTest::qWaitFor(
            [&]() {
                viewer = currentViewer();
                if (!viewer || viewer->objectName() != QLatin1String("mediaViewer")) {
                    return false;
                }
                if (!viewer->property("ready").toBool()) {
                    return false;
                }
                if (expectedTracks >= 0) {
                    const QVariantList labels = viewer->property("audioTrackLabels").toList();
                    if (labels.size() != expectedTracks) {
                        return false;
                    }
                }
                return true;
            },
            10000);
        return ok ? viewer : nullptr;
    }

    QQuickItem *findSelector(QQuickItem *viewer) const
    {
        return findVisualByName(viewer, QStringLiteral("audioTrackSelector"));
    }

    QQuickItem *findSlider(QQuickItem *viewer) const
    {
        return findVisualByName(viewer, QStringLiteral("positionSlider"));
    }

    QQuickItem *findPlayPauseButton(QQuickItem *viewer) const
    {
        return findVisualByName(viewer, QStringLiteral("playPauseButton"));
    }

    QQuickItem *findAudioTrackLabel(QQuickItem *viewer) const
    {
        return findVisualByName(viewer, QStringLiteral("audioTrackLabel"));
    }

    QQuickItem *findPlaceholder(QQuickItem *viewer) const
    {
        return findVisualWhere(viewer, [](QQuickItem *item) {
            return item->property("text").toString() == QLatin1String("This file cannot be played here");
        });
    }

    QObject *findMediaPlayer(QQuickItem *viewer) const
    {
        if (!viewer) {
            return nullptr;
        }
        const auto children = viewer->findChildren<QObject *>();
        for (QObject *child : children) {
            if (child->inherits("QMediaPlayer")) {
                return child;
            }
        }
        return nullptr;
    }

    void maybeSaveShot(const QString &name) const
    {
        if (m_screenshotDir.isEmpty() || !m_window || !m_window->isVisible()) {
            return;
        }
        QDir().mkpath(m_screenshotDir);
        QTest::qWait(80);
        const QImage img = m_window->grabWindow();
        if (!img.isNull()) {
            img.save(QDir(m_screenshotDir).filePath(name + QStringLiteral(".png")));
        }
    }

private Q_SLOTS:
    void initTestCase()
    {
        QGuiApplication::setQuitOnLastWindowClosed(false);
        KLocalizedString::setApplicationDomain("plasma-fusion-quicklook");
        if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE")) {
            QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));
        }
        m_samplesDir = qEnvironmentVariable("PF_QUICKLOOK_SAMPLES_DIR");
        QVERIFY2(!m_samplesDir.isEmpty() && QDir(m_samplesDir).exists(), qPrintable(QStringLiteral("PF_QUICKLOOK_SAMPLES_DIR missing: ") + m_samplesDir));
        m_screenshotDir = qEnvironmentVariable("PF_QL_SCREENSHOT_DIR");
        m_touchDevice = QTest::createTouchDevice();
        m_touchDevice->setParent(this);

        m_engine.setNetworkAccessManagerFactory(&m_offlineNetwork);
        KLocalization::setupLocalizedContext(&m_engine);
        m_engine.addImageProvider(QStringLiteral("quicklook-thumbnail"), new ThumbnailProvider);
    }

    void cleanup()
    {
        m_window.reset();
        m_session.reset();
    }

    void menuSelectionWithEnter()
    {
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QVERIFY(selector->isVisible());
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);

        // Open the track menu with Space while the selector has keyboard focus, move to Track 2,
        // and confirm with Return. Neither Space nor Return may close Quick Look or open externally.
        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());

        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QVERIFY2(m_window->isVisible(), "Space on focused Audio track selector must not close preview");
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        maybeSaveShot(QStringLiteral("wide-menu-open"));

        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(m_session->index(), 0);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);

        QTest::keyClick(m_window.get(), Qt::Key_Return);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        const bool menu_closed = !popup->property("visible").toBool();
        const bool preview_open = m_window->isVisible();
        const bool external_open_requested = m_session->externalOpenRequested();
        QVERIFY2(menu_closed && preview_open && !external_open_requested,
                 qPrintable(QStringLiteral("Return in open track menu failed: menu_closed=%1 preview_open=%2 external_open=%3")
                                .arg(menu_closed)
                                .arg(preview_open)
                                .arg(external_open_requested)));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        QCOMPARE(selector->property("currentIndex").toInt(), 1);
        QCOMPARE(m_session->index(), 0);

        // Confirm Keypad Enter works identically on an opened menu (selecting Track 3).
        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 2);
        QTest::keyClick(m_window.get(), Qt::Key_Enter);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        QVERIFY(!popup->property("visible").toBool() && m_window->isVisible() && !m_session->externalOpenRequested());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        QCOMPARE(m_session->index(), 0);
    }

    void menuDismissalWithEscape()
    {
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);

        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());
        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);

        // Highlight Track 2, then press Escape: menu dismisses without changing track or closing preview.
        QVERIFY2(viewer->property("mediaOwnsEscape").toBool(), "MediaViewer must claim Escape while track menu is open");
        QVERIFY2(viewer->property("mediaOwnsActivate").toBool(), "MediaViewer must claim Return/Enter while track menu is open");
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);

        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        const bool menu_closed = !popup->property("visible").toBool();
        const bool preview_open = m_window->isVisible();
        const bool external_open_requested = m_session->externalOpenRequested();
        QVERIFY2(menu_closed && preview_open && !external_open_requested,
                 qPrintable(QStringLiteral("Escape in open track menu failed: menu_closed=%1 preview_open=%2 external_open=%3")
                                .arg(menu_closed)
                                .arg(preview_open)
                                .arg(external_open_requested)));
        QVERIFY(!viewer->property("mediaOwnsEscape").toBool());
        QVERIFY(!viewer->property("mediaOwnsActivate").toBool());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QCOMPARE(selector->property("currentIndex").toInt(), 0);
        QCOMPARE(m_session->index(), 0);

        // A second Escape now closes the preview window.
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!m_window->isVisible(), 2000);
        QVERIFY(!m_session->externalOpenRequested());
    }

    void fileSwitchingOutsideSelectorAndDolphinBaseline()
    {
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("recording-edge.mka"), QStringLiteral("tone.wav")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);

        // Initial state (as opened from Dolphin via Space): no transport control has focus, so
        // arrows switch files and Space / Escape / Return keep their window-level behavior.
        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QCOMPARE(m_session->index(), 1);
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);

        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(m_session->index(), 2);
        viewer = waitForMediaViewerReady(1);
        QVERIFY(viewer);
        QVERIFY(!findSelector(viewer)->isVisible());

        QTest::keyClick(m_window.get(), Qt::Key_Up);
        QCOMPARE(m_session->index(), 1);
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);

        QTest::keyClick(m_window.get(), Qt::Key_Left);
        QCOMPARE(m_session->index(), 0);
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);

        // Closed selector: Up/Down switch tracks, while open menu also blocks Left/Right file switch.
        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);
        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QVERIFY2(m_session->index() == 0, "Down on focused Audio track selector must switch tracks, not files");
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        QTest::keyClick(m_window.get(), Qt::Key_Up);
        QVERIFY2(m_session->index() == 0, "Up on focused Audio track selector must switch tracks, not files");
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);

        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QCOMPARE(m_session->index(), 0);
        QVERIFY(popup->property("visible").toBool());
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);

        // Pointer focus on Play/Pause: clicking gives active focus, so Space toggles playback
        // without closing preview while arrows and Escape still belong to the window.
        QQuickItem *playBtn = findPlayPauseButton(viewer);
        QObject *player = findMediaPlayer(viewer);
        QVERIFY(playBtn);
        QVERIFY(player);
        const QPointF playCenter = playBtn->mapToScene(QPointF(playBtn->width() / 2.0, playBtn->height() / 2.0));
        QTest::mouseClick(m_window.get(), Qt::LeftButton, Qt::NoModifier, playCenter.toPoint());
        QTRY_VERIFY(playBtn->hasActiveFocus());
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PausedState"), 2000);

        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QVERIFY2(m_window->isVisible(), "Space after clicking Play/Pause must toggle playback, not close preview");
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PlayingState"), 2000);

        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QVERIFY(m_window->isVisible());
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PausedState"), 2000);

        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QCOMPARE(m_session->index(), 1);
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);

        // Pointer focus on Audio track selector: clicking opens the menu and focuses the selector
        // so keyboard navigation works, and Space after closing still reopens the focused selector.
        QQuickItem *ptrSelector = findSelector(viewer);
        QVERIFY(ptrSelector);
        QObject *ptrPopup = ptrSelector->property("popup").value<QObject *>();
        QVERIFY(ptrPopup);
        const QPointF selCenter = ptrSelector->mapToScene(QPointF(ptrSelector->width() / 2.0, ptrSelector->height() / 2.0));
        QTest::mouseClick(m_window.get(), Qt::LeftButton, Qt::NoModifier, selCenter.toPoint());
        QTRY_VERIFY_WITH_TIMEOUT(ptrPopup->property("opened").toBool(), 2000);
        QTRY_VERIFY(ptrSelector->hasActiveFocus());

        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(ptrSelector->property("highlightedIndex").toInt(), 1);
        QTest::keyClick(m_window.get(), Qt::Key_Return);
        QTRY_VERIFY_WITH_TIMEOUT(!ptrPopup->property("visible").toBool(), 2000);
        QVERIFY(!ptrPopup->property("visible").toBool() && m_window->isVisible() && !m_session->externalOpenRequested());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);

        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QVERIFY2(m_window->isVisible(), "Space on pointer-focused Audio track selector must reopen menu, not close preview");
        QTRY_VERIFY_WITH_TIMEOUT(ptrPopup->property("opened").toBool(), 2000);
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!ptrPopup->property("visible").toBool(), 2000);
        QVERIFY(m_window->isVisible());
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!m_window->isVisible(), 2000);

        // Space outside focused transport controls still closes Quick Look (Dolphin Space workflow).
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QVERIFY(waitForMediaViewerReady(3));
        QTest::keyClick(m_window.get(), Qt::Key_Space);
        QTRY_VERIFY_WITH_TIMEOUT(!m_window->isVisible(), 2000);
        QVERIFY(!m_session->externalOpenRequested());

        // Return outside the open track menu still requests external open.
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QVERIFY(waitForMediaViewerReady(3));
        QTest::keyClick(m_window.get(), Qt::Key_Return);
        QTRY_VERIFY_WITH_TIMEOUT(m_session->externalOpenRequested(), 2000);
        QVERIFY(!m_window->isVisible());
    }

    void focusOnSlider()
    {
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QQuickItem *playBtn = findPlayPauseButton(viewer);
        QQuickItem *slider = findSlider(viewer);
        QVERIFY(playBtn);
        QVERIFY(slider);

        // Pause playback via the button so slider keyboard stepping is tested independently of Space.
        QObject *player = findMediaPlayer(viewer);
        QVERIFY(player);
        const QPointF playCenter = playBtn->mapToScene(QPointF(playBtn->width() / 2.0, playBtn->height() / 2.0));
        QTest::mouseClick(m_window.get(), Qt::LeftButton, Qt::NoModifier, playCenter.toPoint());
        QVERIFY(m_window->isVisible());
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PausedState"), 2000);

        slider->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(slider->hasActiveFocus());
        const qreal beforeRight = slider->property("value").toReal();

        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QVERIFY2(m_session->index() == 0, "Right on focused horizontal slider must seek, not switch files");
        QVERIFY(m_window->isVisible());
        const qreal afterRight = slider->property("value").toReal();
        QVERIFY2(afterRight > beforeRight,
                 qPrintable(QStringLiteral("Expected slider value to increase on Right: before=%1 after=%2").arg(beforeRight).arg(afterRight)));
        QTRY_VERIFY_WITH_TIMEOUT(position(player) > beforeRight, 2000);

        QTest::keyClick(m_window.get(), Qt::Key_Left);
        QCOMPARE(m_session->index(), 0);
        const qreal afterLeft = slider->property("value").toReal();
        QVERIFY2(afterLeft < afterRight,
                 qPrintable(QStringLiteral("Expected slider value to decrease on Left: afterRight=%1 afterLeft=%2").arg(afterRight).arg(afterLeft)));

        // Non-conflicting Down arrow still switches files from the horizontal slider.
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(m_session->index(), 1);
        QVERIFY(waitForMediaViewerReady(1));

        // Fresh playing session: seek to a well-separated passage (>= 1500 ms) via slider keys,
        // switch tracks immediately, and verify zero backward snap-back and bounded forward advance
        // (cannot be satisfied by playback catching up from 0 ms).
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        slider = findSlider(viewer);
        QVERIFY(slider);
        player = findMediaPlayer(viewer);
        QVERIFY(player);
        slider->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(slider->hasActiveFocus());

        for (int i = 0; i < 6 && position(player) < 1600.0; ++i) {
            QTest::keyClick(m_window.get(), Qt::Key_Right);
        }
        const qreal soughtPlaying = position(player);
        QVERIFY2(soughtPlaying >= 1500.0 && soughtPlaying <= 2300.0, qPrintable(QStringLiteral("Unexpected slider seek target: %1").arg(soughtPlaying)));
        QVERIFY(QMetaObject::invokeMethod(viewer, "selectAudioTrack", Q_ARG(int, 1)));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        PlayingSpan span = observePlaying(player, soughtPlaying + 200.0, 0, 1000);
        QVERIFY2(span.lowest >= soughtPlaying - 50.0,
                 qPrintable(QStringLiteral("Playing passage snapped backward: sought=%1 observed=%2").arg(soughtPlaying).arg(span.lowest)));
        QVERIFY2(span.reached, qPrintable(QStringLiteral("Playing switch failed to advance from %1 within 1000 ms").arg(soughtPlaying)));
        QCOMPARE(playbackState(player), QStringLiteral("PlayingState"));

        // Only the simulated rewind needs a controlled clock. A real backend seek can block for
        // longer than the entire window before the test gets to switch tracks.
        const auto switchAfterSeek = [viewer](int index, int ageMs) {
            const double nowMs = viewer->property("pendingSeekTimeMs").toDouble() + ageMs;
            return QMetaObject::invokeMethod(viewer, "selectAudioTrackAt", Q_ARG(int, index), Q_ARG(double, nowMs));
        };

        // GStreamer can report the pre-seek position. The last millisecond is still protected.
        QVERIFY(sliderSeek(slider, 1800.0));
        QCOMPARE(viewer->property("pendingSeekTarget").toReal(), 1800.0);
        QVERIFY(viewer->property("pendingSeekTimeMs").toDouble() > 0);
        QVERIFY(player->setProperty("position", 300));
        QVERIFY(switchAfterSeek(2, 150));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        span = observePlaying(player, 2000.0, 0, 1000);
        QVERIFY2(span.lowest >= 1750.0, qPrintable(QStringLiteral("Seek to 1800 ms lost at age 150 ms: observed=%1").arg(span.lowest)));
        QVERIFY2(span.reached, "Preserved seek failed to advance to >= 2000 ms within 1000 ms");
        QCOMPARE(playbackState(player), QStringLiteral("PlayingState"));

        // A second switch inside the seek's 150 ms window: the seek restored by the first switch is
        // still pending, so the second switch can snap back to the pre-seek position as well.
        QVERIFY(sliderSeek(slider, 1800.0));
        // Compare whole milliseconds exactly. Fuzzy comparison at epoch scale can miss a 1 ms change.
        const qint64 seekTime = viewer->property("pendingSeekTimeMs").toLongLong();
        QVERIFY(player->setProperty("position", 300));
        QVERIFY(switchAfterSeek(0, 0));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QCOMPARE(viewer->property("pendingSeekTimeMs").toLongLong(), seekTime);
        QVERIFY(player->setProperty("position", 300));
        QVERIFY(switchAfterSeek(2, 150));
        QCOMPARE(viewer->property("pendingSeekTimeMs").toLongLong(), seekTime);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        span = observePlaying(player, 2000.0, 0, 1000);
        QVERIFY2(span.lowest >= 1750.0,
                 qPrintable(QStringLiteral("User seek was not preserved after a second switch in the seek window: observed=%1").arg(span.lowest)));
        QVERIFY2(span.reached, "Seek restored by the second switch failed to advance to >= 2000 ms within 1000 ms");
        QCOMPARE(playbackState(player), QStringLiteral("PlayingState"));

        // Settled switch (> 150 ms after any user seek) must not issue an unconditional second seek.
        QTest::qWait(200);
        QCOMPARE(viewer->property("pendingSeekTarget").toReal(), 1800.0);
        QVERIFY(player->setProperty("position", 500));
        QVERIFY(QMetaObject::invokeMethod(viewer, "selectAudioTrack", Q_ARG(int, 0)));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        const qreal settledPos = position(player);
        QVERIFY2(settledPos < 1000.0, qPrintable(QStringLiteral("Settled switch unexpectedly jumped to %1").arg(settledPos)));

        // Exercise the first expired millisecond while the target is still pending.
        QVERIFY(sliderSeek(slider, 1800.0));
        QTRY_VERIFY_WITH_TIMEOUT(position(player) >= 1750.0, 2000);
        QVERIFY(player->setProperty("position", 300));
        QTRY_VERIFY_WITH_TIMEOUT(position(player) < 1000.0, 2000);
        QCOMPARE(viewer->property("pendingSeekTarget").toReal(), 1800.0);
        QVERIFY(switchAfterSeek(1, 151));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        const qreal afterExpiry = position(player);
        QVERIFY2(afterExpiry < 1000.0, qPrintable(QStringLiteral("Switch reused the 1800 ms seek at age 151 ms: observed=%1").arg(afterExpiry)));
        span = observePlaying(player, afterExpiry + 200.0, 0, 1000);
        QVERIFY2(span.highest < 1750.0, qPrintable(QStringLiteral("Switch went back to an expired seek: observed=%1").arg(span.highest)));
        QVERIFY2(span.reached, qPrintable(QStringLiteral("Playback after the switch failed to advance from %1").arg(afterExpiry)));
        QCOMPARE(playbackState(player), QStringLiteral("PlayingState"));

        // Paused same-turn slider seek + snap-back preserves exact paused position without starting playback.
        QVERIFY(QMetaObject::invokeMethod(player, "pause"));
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PausedState"), 2000);
        QVERIFY(sliderSeek(slider, 1800.0));
        QVERIFY(player->setProperty("position", 300));
        QVERIFY(switchAfterSeek(2, 150));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        QTest::qWait(200);
        QCOMPARE(playbackState(player), QStringLiteral("PausedState"));
        QCOMPARE(player->property("position").toLongLong(), 1800);

        // Escape on the slider still closes the preview.
        slider->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(slider->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!m_window->isVisible(), 2000);
    }

    void trackSwitchKeepsPassage_data()
    {
        QTest::addColumn<QString>("file");
        QTest::addColumn<QString>("nextFile");
        QTest::newRow("video") << QStringLiteral("recording.mkv") << QStringLiteral("recording-edge.mka");
        QTest::newRow("audio only") << QStringLiteral("recording-edge.mka") << QStringLiteral("recording.mkv");
    }

    void trackSwitchKeepsPassage()
    {
        QFETCH(QString, file);
        QFETCH(QString, nextFile);
        QVERIFY(openSession({file, nextFile}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QObject *player = findMediaPlayer(viewer);
        QQuickItem *slider = findSlider(viewer);
        QQuickItem *selector = findSelector(viewer);
        QQuickItem *playBtn = findPlayPauseButton(viewer);
        QVERIFY(player && slider && selector && playBtn);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QTRY_COMPARE_WITH_TIMEOUT(playbackState(player), QStringLiteral("PlayingState"), 2000);
        const qreal duration = player->property("duration").toReal();

        // Playing: a slider seek and a switch to the second track in the same turn, before any
        // backend could apply the seek. The seek lands beyond the observation's 1200 ms cap, so
        // playback restarting from the beginning cannot catch up with the checked passage; the
        // lowest sample catches a snap back at any time within the span.
        QVERIFY(sliderSeek(slider, std::min(1800.0, std::floor(duration * 0.6))));
        const qreal playingBefore = position(player);
        QVERIFY2(playingBefore >= 1600.0, qPrintable(QStringLiteral("Slider seek did not land: %1").arg(playingBefore)));
        QVERIFY(QMetaObject::invokeMethod(viewer, "selectAudioTrack", Q_ARG(int, 1)));
        const PlayingSpan playing = observePlaying(player, playingBefore + 200.0, 500, 1200);
        QVERIFY2(playing.lowest >= playingBefore - 50.0,
                 qPrintable(QStringLiteral("Playing switch snapped back: before=%1 lowest=%2").arg(playingBefore).arg(playing.lowest)));
        QVERIFY2(playing.reached && playing.last < 2900.0,
                 qPrintable(QStringLiteral("Playing switch did not continue the passage: before=%1 last=%2").arg(playingBefore).arg(playing.last)));
        QCOMPARE(playbackState(player), QStringLiteral("PlayingState"));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        QCOMPARE(player->property("activeAudioTrack").toInt(), 1);
        QCOMPARE(selector->property("currentIndex").toInt(), 1);

        // Paused: Pause, a slider seek and a switch to the silent third track in one turn, then an
        // out-of-range index, which keeps that selection. The position stays exactly where it was.
        QVERIFY(QMetaObject::invokeMethod(playBtn, "clicked"));
        QVERIFY(sliderSeek(slider, std::min(1200.0, std::floor(duration * 0.4))));
        const qint64 pausedBefore = player->property("position").toLongLong();
        QCOMPARE(playbackState(player), QStringLiteral("PausedState"));
        QVERIFY2(pausedBefore >= 1000, qPrintable(QStringLiteral("Paused seek did not land: %1").arg(pausedBefore)));
        QVERIFY(QMetaObject::invokeMethod(viewer, "selectAudioTrack", Q_ARG(int, 2)));
        QVERIFY(QMetaObject::invokeMethod(viewer, "selectAudioTrack", Q_ARG(int, 99)));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        QTest::qWait(500);
        QCOMPARE(player->property("position").toLongLong(), pausedBefore);
        QCOMPARE(playbackState(player), QStringLiteral("PausedState"));
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 2);
        QCOMPARE(player->property("activeAudioTrack").toInt(), 2);
        QCOMPARE(selector->property("currentIndex").toInt(), 2);

        // The next file starts again from its first track.
        m_session->next();
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        player = findMediaPlayer(viewer);
        QVERIFY(player);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QCOMPARE(player->property("activeAudioTrack").toInt(), 0);
        QCOMPARE(findSelector(viewer)->property("currentIndex").toInt(), 0);
    }

    void actualSelectionRejection()
    {
        // Real Qt Multimedia FFmpeg rejection: bad-track.mka exposes Playable (PCM) + Unsupported
        // (unknown codec A_UNSUPPORTED_TEST). Selecting Track 1 triggers FormatError; MediaViewer
        // must report the failure with Open With guidance and show zero false selection (-1).
        QVERIFY(openSession({QStringLiteral("bad-track.mka"), QStringLiteral("recording.mkv")}));
        QQuickItem *viewer = waitForMediaViewerReady(2);
        QVERIFY(viewer);
        QVERIFY(!viewer->property("failed").toBool());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);

        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QVERIFY(selector->isVisible());
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);

        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());
        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);

        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);
        QTest::keyClick(m_window.get(), Qt::Key_Return);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);

        const bool menu_closed = !popup->property("visible").toBool();
        const bool preview_open = m_window->isVisible();
        const bool external_open_requested = m_session->externalOpenRequested();
        QVERIFY2(menu_closed && preview_open && !external_open_requested,
                 qPrintable(QStringLiteral("Rejection via Enter failed: menu_closed=%1 preview_open=%2 external_open=%3")
                                .arg(menu_closed)
                                .arg(preview_open)
                                .arg(external_open_requested)));

        // The report's status ("error") and error text come from these two properties.
        QTRY_VERIFY_WITH_TIMEOUT(viewer->property("failed").toBool(), 3000);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), -1);
        QCOMPARE(selector->property("currentIndex").toInt(), -1);
        QVERIFY(!selector->isVisible());
        QVERIFY(!viewer->property("effectiveErrorString").toString().isEmpty());

        QQuickItem *placeholder = findPlaceholder(viewer);
        QVERIFY(placeholder);
        QVERIFY(placeholder->isVisible());
        QVERIFY(placeholder->property("explanation").toString().contains(QStringLiteral("Open")));
        maybeSaveShot(QStringLiteral("rejection-fallback"));

        // After rejection hides/disables transport, window shortcuts recover cleanly for next file.
        QTest::keyClick(m_window.get(), Qt::Key_Right);
        QCOMPARE(m_session->index(), 1);
        viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QVERIFY(!viewer->property("failed").toBool());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QVERIFY(findSelector(viewer)->isVisible());

        // The rejected file plays again from its first track once the preview returns to it.
        QTest::keyClick(m_window.get(), Qt::Key_Left);
        QCOMPARE(m_session->index(), 0);
        viewer = waitForMediaViewerReady(2);
        QVERIFY(viewer);
        QVERIFY(!viewer->property("failed").toBool());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QVERIFY(findSelector(viewer)->isVisible());
    }

    void menuStabilityAndInPlaceReset()
    {
        QVERIFY(openSession({QStringLiteral("recording.mkv"), QStringLiteral("tone.wav")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);

        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());
        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);

        // Repeated syncAudioTracks() while labels are unchanged must not reset the ComboBox model
        // or close an open track menu.
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);
        QSignalSpy modelSpy(selector, SIGNAL(modelChanged()));
        QSignalSpy labelsSpy(viewer, SIGNAL(audioTrackLabelsChanged()));
        QVERIFY(QMetaObject::invokeMethod(viewer, "syncAudioTracks"));
        QCOMPARE(modelSpy.count(), 0);
        QCOMPARE(labelsSpy.count(), 0);
        QVERIFY(popup->property("visible").toBool());
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);

        // In-place item reassignment on an existing MediaViewer closes the open menu and resets state.
        // Parent to m_session so the item outlives m_window during teardown.
        auto *singleTrackItem = new QuickLookItem(samplePath(QStringLiteral("tone.wav")), m_session.get());
        singleTrackItem->load();
        viewer->setProperty("item", QVariant::fromValue(singleTrackItem));
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        QTRY_COMPARE_WITH_TIMEOUT(viewer->property("audioTrackLabels").toList().size(), 1, 5000);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);
        QVERIFY(!selector->isVisible());
        QVERIFY(!viewer->property("mediaOwnsEscape").toBool());
        QVERIFY(!viewer->property("mediaOwnsSpace").toBool());
    }

    void unicodeTitleTruncation()
    {
        QVERIFY(openSession({QStringLiteral("recording-unicode.mka")}));
        QQuickItem *viewer = waitForMediaViewerReady(2);
        QVERIFY(viewer);

        const QVariantList labels = viewer->property("audioTrackLabels").toList();
        QCOMPARE(labels.size(), 2);
        const QString first = labels.at(0).toString();
        const QString second = labels.at(1).toString();

        QVERIFY2(!hasUnpairedSurrogate(first), qPrintable(QStringLiteral("Unpaired UTF-16 surrogate in truncated title: ") + first));
        QVERIFY2(first.contains(QStringLiteral("\U0001F3B5\u2026")),
                 qPrintable(QStringLiteral("Expected complete supplementary glyph before ellipsis, got: ") + first));
        QCOMPARE(second, QStringLiteral("Track 2"));
    }

    void narrowReflowLabelTabAndTouch()
    {
        QVERIFY(openSession({QStringLiteral("recording-unicode.mka"), QStringLiteral("recording.mkv")}, 900, 600));
        QQuickItem *viewer = waitForMediaViewerReady(2);
        QVERIFY(viewer);

        QQuickItem *playBtn = findPlayPauseButton(viewer);
        QQuickItem *slider = findSlider(viewer);
        QQuickItem *selector = findSelector(viewer);
        QQuickItem *label = findAudioTrackLabel(viewer);
        QVERIFY(playBtn);
        QVERIFY(slider);
        QVERIFY(selector);
        QVERIFY(label);

        // Visible label and Accessible name match.
        QVERIFY(label->isVisible());
        QCOMPARE(label->property("text").toString(), QStringLiteral("Audio track"));

        // Wide layout: playback row and Audio track selector sit side by side without overflow.
        QVERIFY(!viewer->property("narrowControls").toBool());
        const QPointF playPosWide = playBtn->mapToItem(viewer, QPointF(0, 0));
        const QPointF selectorPosWide = selector->mapToItem(viewer, QPointF(0, 0));
        QVERIFY2(
            std::abs(playPosWide.y() - selectorPosWide.y()) < 16.0,
            qPrintable(QStringLiteral("Expected wide transport controls on one row: playY=%1 selectorY=%2").arg(playPosWide.y()).arg(selectorPosWide.y())));
        QVERIFY(selectorPosWide.x() + selector->width() <= viewer->width() + 1.0);

        // Real Tab traversal reaches Play/Pause, Position slider, and Audio track selector.
        bool reachedPlay = false;
        bool reachedSlider = false;
        bool reachedSelector = false;
        for (int i = 0; i < 12 && !(reachedPlay && reachedSlider && reachedSelector); ++i) {
            QTest::keyClick(m_window.get(), Qt::Key_Tab);
            if (playBtn->hasActiveFocus()) {
                reachedPlay = true;
            } else if (slider->hasActiveFocus()) {
                reachedSlider = true;
            } else if (selector->hasActiveFocus()) {
                reachedSelector = true;
            }
        }
        QVERIFY2(reachedPlay && reachedSlider && reachedSelector,
                 qPrintable(QStringLiteral("Tab order incomplete: play=%1 slider=%2 selector=%3").arg(reachedPlay).arg(reachedSlider).arg(reachedSelector)));

        // Narrow layout (380 px): selector wraps cleanly to a second row with zero horizontal overflow,
        // and its open menu stays within the window width even for an 80-code-point track name.
        m_window->resize(380, 500);
        QTRY_VERIFY_WITH_TIMEOUT(viewer->property("narrowControls").toBool(), 2000);
        QTest::qWait(80);
        const QPointF playPosNarrow = playBtn->mapToItem(viewer, QPointF(0, 0));
        const QPointF selectorPosNarrow = selector->mapToItem(viewer, QPointF(0, 0));
        const QPointF labelPosNarrow = label->mapToItem(viewer, QPointF(0, 0));
        QVERIFY2(
            selectorPosNarrow.y() > playPosNarrow.y() + playBtn->height() * 0.5,
            qPrintable(
                QStringLiteral("Expected selector on second row in narrow window: playY=%1 selectorY=%2").arg(playPosNarrow.y()).arg(selectorPosNarrow.y())));
        QVERIFY(labelPosNarrow.x() >= 0.0);
        QVERIFY(selectorPosNarrow.x() + selector->width() <= viewer->width() + 1.0);
        maybeSaveShot(QStringLiteral("narrow-reflow"));

        selector->forceActiveFocus(Qt::TabFocusReason);
        QObject *popup = selector->property("popup").value<QObject *>();
        QVERIFY(popup);
        QVERIFY(QMetaObject::invokeMethod(popup, "open"));
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        const qreal popupWidth = popup->property("width").toReal();
        QVERIFY2(popupWidth <= m_window->width() + 1.0,
                 qPrintable(QStringLiteral("Narrow popup overflows window: popupWidth=%1 windowWidth=%2").arg(popupWidth).arg(m_window->width())));
        maybeSaveShot(QStringLiteral("narrow-menu-open"));
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);

        // Pointer/touch activation on the Audio track selector opens the menu and selects Track 2;
        // when KDE_KIRIGAMI_TABLET_MODE=1 is active, interactive transport targets are >= 44 px.
        m_window->resize(640, 520);
        QTest::qWait(80);
        if (qEnvironmentVariableIntValue("KDE_KIRIGAMI_TABLET_MODE") == 1) {
            QVERIFY2(playBtn->height() >= 44.0, qPrintable(QStringLiteral("Touch Play/Pause height < 44: %1").arg(playBtn->height())));
            QVERIFY2(slider->height() >= 44.0, qPrintable(QStringLiteral("Touch Slider height < 44: %1").arg(slider->height())));
            QVERIFY2(selector->height() >= 44.0, qPrintable(QStringLiteral("Touch ComboBox height < 44: %1").arg(selector->height())));
        }
        // A real touch tap while another control has focus opens the menu with keyboard focus on
        // the selector: Down moves the highlight and Escape closes only the menu.
        slider->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(slider->hasActiveFocus());
        const QPointF center = selector->mapToScene(QPointF(selector->width() / 2.0, selector->height() / 2.0));
        QTest::touchEvent(m_window.get(), m_touchDevice).press(0, center.toPoint(), m_window.get());
        QTest::touchEvent(m_window.get(), m_touchDevice).release(0, center.toPoint(), m_window.get());
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        QVERIFY(selector->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(selector->property("highlightedIndex").toInt(), 1);
        QTest::keyClick(m_window.get(), Qt::Key_Escape);
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        QVERIFY(m_window->isVisible());
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 0);

        QTest::mouseClick(m_window.get(), Qt::LeftButton, Qt::NoModifier, center.toPoint());
        QTRY_VERIFY_WITH_TIMEOUT(popup->property("opened").toBool(), 2000);
        maybeSaveShot(QStringLiteral("touch-menu-open"));
        // Select Track 2 by clicking the second delegate inside the opened popup list.
        QQuickItem *popupContent = popup->property("contentItem").value<QQuickItem *>();
        QVERIFY(popupContent);
        QQuickItem *secondOption = findVisualWhere(popupContent, [](QQuickItem *item) {
            return item->inherits("QQuickItemDelegate") && item->property("index").toInt() == 1;
        });
        QVERIFY(secondOption);
        const QPointF optCenter = secondOption->mapToScene(QPointF(secondOption->width() / 2.0, secondOption->height() / 2.0));
        QTest::mouseClick(m_window.get(), Qt::LeftButton, Qt::NoModifier, optCenter.toPoint());
        QTRY_VERIFY_WITH_TIMEOUT(!popup->property("visible").toBool(), 2000);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        QVERIFY(m_window->isVisible());
        QVERIFY(!m_session->externalOpenRequested());
    }

    // What a screen reader gets from Qt's accessibility interface (no AT-SPI bridge offscreen):
    // the selector's label and the track it currently plays, following a change of track.
    void selectorAccessibleLabelAndValue()
    {
        QAccessible::setActive(true);
        const auto inactive = qScopeGuard([] {
            QAccessible::setActive(false);
        });
        QVERIFY(openSession({QStringLiteral("recording.mkv")}));
        QQuickItem *viewer = waitForMediaViewerReady(3);
        QVERIFY(viewer);
        QQuickItem *selector = findSelector(viewer);
        QVERIFY(selector);
        QAccessibleInterface *accessible = QAccessible::queryAccessibleInterface(selector);
        QVERIFY(accessible);
        QCOMPARE(accessible->role(), QAccessible::ComboBox);
        QString name = accessible->text(QAccessible::Name);
        QVERIFY2(name.contains(QStringLiteral("Audio track")) && name.contains(QStringLiteral("1 · Game Audio")), qPrintable(name));

        selector->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(selector->hasActiveFocus());
        QTest::keyClick(m_window.get(), Qt::Key_Down);
        QCOMPARE(viewer->property("selectedAudioTrack").toInt(), 1);
        name = accessible->text(QAccessible::Name);
        QVERIFY2(name.contains(QStringLiteral("Audio track")) && name.contains(QStringLiteral("2 · Microphone")), qPrintable(name));
    }

    // The window draws the theme's background behind every viewer; the text view has none of
    // its own, so its text sits directly on the window's colour.
    void nonMediaViewerOnThemeBackground()
    {
        QVERIFY(openSession({QStringLiteral("notes.txt")}));
        QTRY_VERIFY(currentViewer() && currentViewer()->objectName() == QLatin1String("textViewer"));
        QQmlExpression themeBackground(qmlContext(m_window.get()), m_window.get(), QStringLiteral("Kirigami.Theme.backgroundColor"));
        const QColor expected = themeBackground.evaluate().value<QColor>();
        QVERIFY2(!themeBackground.hasError(), qPrintable(themeBackground.error().toString()));
        maybeSaveShot(QStringLiteral("text-viewer"));
        QCOMPARE(m_window->color(), expected);
    }

private:
    QString m_samplesDir;
    QString m_screenshotDir;
    QPointingDevice *m_touchDevice = nullptr;
    OfflineNetworkAccessManagerFactory m_offlineNetwork;
    QQmlEngine m_engine;
    std::unique_ptr<SpyQuickLookSession> m_session;
    std::unique_ptr<QQuickWindow> m_window;
};

QTEST_MAIN(QuickLookViewerTest)
#include "quicklookviewertest.moc"
