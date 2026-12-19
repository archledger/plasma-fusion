// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "quicklook.h"
#include "markdown.h"
#include "textdecode.h"
#include "thumbnails.h"

#include <KApplicationTrader>
#include <KFileItem>
#include <KFormat>
#include <KIO/DirectorySizeJob>
#include <KIO/JobUiDelegateFactory>
#include <KIO/OpenUrlJob>
#include <KIO/PreviewJob>
#include <KLocalizedString>

#include <QClipboard>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFuture>
#include <QGuiApplication>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocale>
#include <QMimeDatabase>
#include <QMutex>
#include <QMutexLocker>
#include <QPixmap>
#include <QThread>
#include <QThreadPool>
#include <QWindow>
#include <QtConcurrentRun>

#include <algorithm>
#include <optional>
#include <utility>

namespace
{
struct ArchiveWorkerPool {
    QMutex mutex;
    QThreadPool *pool = nullptr;
    QList<std::weak_ptr<std::atomic<bool>>> tokens;
    bool postRoutineRegistered = false;
};

ArchiveWorkerPool &archiveWorkerPool()
{
    static ArchiveWorkerPool state;
    return state;
}

void shutdownArchiveWorkerPool()
{
    QThreadPool *pool = nullptr;
    QList<std::shared_ptr<std::atomic<bool>>> liveTokens;
    {
        ArchiveWorkerPool &state = archiveWorkerPool();
        QMutexLocker lock(&state.mutex);
        for (const auto &weak : std::as_const(state.tokens)) {
            if (auto token = weak.lock()) {
                liveTokens.append(std::move(token));
            }
        }
        state.tokens.clear();
        pool = state.pool;
        state.pool = nullptr;
        state.postRoutineRegistered = false;
    }
    for (const auto &token : liveTokens) {
        token->store(true, std::memory_order_relaxed);
    }
    if (pool) {
        // Bound teardown so a stalled filesystem read cannot hang application exit indefinitely.
        // Normal runs finish well within this window and free the pool cleanly before static teardown.
        constexpr int ShutdownWaitMs = 1500;
        if (pool->waitForDone(ShutdownWaitMs)) {
            delete pool;
        }
    }
}

QThreadPool *acquireArchiveWorkerPool(const std::shared_ptr<std::atomic<bool>> &cancelToken)
{
    ArchiveWorkerPool &state = archiveWorkerPool();
    QMutexLocker lock(&state.mutex);
    state.tokens.erase(std::remove_if(state.tokens.begin(),
                                      state.tokens.end(),
                                      [](const std::weak_ptr<std::atomic<bool>> &weak) {
                                          return weak.expired();
                                      }),
                       state.tokens.end());
    state.tokens.append(cancelToken);
    if (!state.pool) {
        state.pool = new QThreadPool();
        state.pool->setMaxThreadCount(std::max(2, std::min(4, QThread::idealThreadCount())));
    }
    if (!state.postRoutineRegistered && QCoreApplication::instance()) {
        qAddPostRoutine(&shutdownArchiveWorkerPool);
        state.postRoutineRegistered = true;
    }
    return state.pool;
}

bool isImage(const QMimeType &mime)
{
    if (mime.name().startsWith(QLatin1String("image/"))) {
        return true;
    }
    // Image formats with another MIME type (Krita's, for one) that a Qt image plugin reads.
    const QList<QByteArray> readable = QImageReader::supportedMimeTypes();
    return readable.contains(mime.name().toLatin1());
}

bool isMarkdownFile(const QString &mimeType, const QString &suffix)
{
    return mimeType == QLatin1String("text/markdown") || mimeType == QLatin1String("text/x-markdown") || suffix == QLatin1String("md")
        || suffix == QLatin1String("markdown") || suffix == QLatin1String("mkd");
}

bool isCsvOrTsvFile(const QString &mimeType, const QString &suffix)
{
    return mimeType == QLatin1String("text/csv") || mimeType == QLatin1String("text/tab-separated-values") || suffix == QLatin1String("csv")
        || suffix == QLatin1String("tsv");
}
}

QuickLookItem::QuickLookItem(const QString &path, QObject *parent)
    : QObject(parent)
    , m_path(QFileInfo(path).absoluteFilePath())
    , m_archiveModel(new ArchiveModel(this))
    , m_csvModel(new CsvTableModel(this))
{
    const QFileInfo info(m_path);
    if (!info.exists()) {
        m_kind = QStringLiteral("missing");
        m_iconName = QStringLiteral("dialog-question");
        m_typeName = i18nc("@info a file that was selected is gone", "Not found");
        return;
    }
    const QMimeDatabase db;
    // By name and content, as Dolphin shows the type.
    const QMimeType mime = db.mimeTypeForFile(info);
    m_mimeType = mime.name();
    m_typeName = mime.comment();
    m_iconName = mime.iconName();
    m_modified = info.lastModified();
    if (info.isDir()) {
        m_kind = QStringLiteral("folder");
        m_iconName = QStringLiteral("folder");
    } else if (!info.isFile()) {
        m_kind = QStringLiteral("file");
    } else {
        m_size = info.size();
        const QString suffix = info.suffix().toLower();
        if (m_mimeType == QLatin1String("application/pdf")) {
            m_kind = QStringLiteral("pdf");
        } else if (isImage(mime)) {
            QImageReader reader(m_path);
            if (reader.canRead()) {
                // The view shows the picture with autoTransform on; size() reports the stored
                // dimensions and ignores that transform, so a JPEG rotated 90 or 270 by EXIF has
                // its axes swapped here and the shrink decision is made on the wrong ones. Swap
                // them back for those two rotations.
                m_imageSize = reader.size();
                switch (reader.transformation()) {
                case QImageIOHandler::TransformationRotate90:
                case QImageIOHandler::TransformationMirrorAndRotate90:
                case QImageIOHandler::TransformationFlipAndRotate90:
                case QImageIOHandler::TransformationRotate270:
                    m_imageSize.transpose();
                    break;
                default:
                    break;
                }
                m_kind = reader.imageCount() > 1 ? QStringLiteral("animation") : QStringLiteral("image");
            } else {
                m_kind = QStringLiteral("file");
            }
        } else if (m_mimeType.startsWith(QLatin1String("audio/"))) {
            m_kind = QStringLiteral("audio");
        } else if (m_mimeType.startsWith(QLatin1String("video/"))) {
            m_kind = QStringLiteral("video");
        } else if (isSupportedArchiveMime(m_mimeType, m_path)) {
            m_kind = QStringLiteral("archive");
            m_archiveLoading = true;
        } else if (isMarkdownFile(m_mimeType, suffix) && !looksBinaryFile(m_path)) {
            m_kind = QStringLiteral("markdown");
        } else if (isCsvOrTsvFile(m_mimeType, suffix) && !looksBinaryFile(m_path)) {
            m_kind = QStringLiteral("csv");
        } else if ((mime.inherits(QStringLiteral("text/plain"))
                    || (db.mimeTypeForFile(info, QMimeDatabase::MatchExtension).inherits(QStringLiteral("text/plain")) && hasUnicodeTextBomFile(m_path)))
                   && !looksBinaryFile(m_path)) {
            m_kind = QStringLiteral("text");
        } else {
            m_kind = QStringLiteral("file");
        }
    }
    if (const KService::Ptr service = KApplicationTrader::preferredService(m_mimeType)) {
        m_openWithName = service->name();
    }
}

QuickLookItem::~QuickLookItem()
{
    if (m_job) {
        m_job->kill(KJob::Quietly);
        m_job.clear();
    }
    // Cancel cooperatively without blocking the GUI thread on waitForFinished(); the worker only
    // owns by-value path and shared cancelToken, and shutdownArchiveWorkerPool bounds app teardown.
    cancelArchive();
    if (!m_thumbnailId.isEmpty()) {
        Thumbnails::remove(m_thumbnailId);
    }
}

QUrl QuickLookItem::url() const
{
    return QUrl::fromLocalFile(m_path);
}

QString QuickLookItem::path() const
{
    return m_path;
}

QString QuickLookItem::name() const
{
    return QFileInfo(m_path).fileName();
}

QString QuickLookItem::kind() const
{
    return m_kind;
}

QString QuickLookItem::mimeType() const
{
    return m_mimeType;
}

QString QuickLookItem::typeName() const
{
    return m_typeName;
}

QString QuickLookItem::iconName() const
{
    return m_iconName;
}

QSize QuickLookItem::imageSize() const
{
    return m_imageSize;
}

QString QuickLookItem::details() const
{
    if (m_kind == QLatin1String("missing")) {
        return i18nc("@info", "%1 is no longer there", m_path);
    }
    QStringList parts{m_typeName};
    if (!m_folderSummary.isEmpty()) {
        parts << m_folderSummary;
    }
    if (m_imageSize.isValid()) {
        parts << i18nc("@info image width × height in pixels", "%1 × %2", m_imageSize.width(), m_imageSize.height());
    }
    if (m_size >= 0) {
        parts << KFormat().formatByteSize(m_size);
    }
    if (m_modified.isValid()) {
        parts << i18nc("@info %1 date and time", "Modified %1", QLocale().toString(m_modified, QLocale::ShortFormat));
    }
    parts.removeAll(QString());
    return parts.join(QStringLiteral(" · "));
}

QString QuickLookItem::text() const
{
    return m_text;
}

bool QuickLookItem::textTruncated() const
{
    return m_textTruncated;
}

QAbstractListModel *QuickLookItem::archiveModel() const
{
    return m_archiveModel;
}

QString QuickLookItem::archiveFormat() const
{
    return m_archiveFormat;
}

int QuickLookItem::archiveFileCount() const
{
    return m_archiveFileCount;
}

int QuickLookItem::archiveDirCount() const
{
    return m_archiveDirCount;
}

qint64 QuickLookItem::archiveTotalSize() const
{
    return m_archiveTotalSize;
}

QString QuickLookItem::archiveTotalSizeText() const
{
    return KFormat().formatByteSize(m_archiveTotalSize);
}

bool QuickLookItem::archiveTruncated() const
{
    return m_archiveTruncated;
}

QString QuickLookItem::archiveError() const
{
    return m_archiveError;
}

bool QuickLookItem::archiveLoading() const
{
    return m_archiveLoading;
}

QAbstractListModel *QuickLookItem::csvModel() const
{
    return m_csvModel;
}

QStringList QuickLookItem::csvHeaders() const
{
    return m_csvModel->headers();
}

QVariantList QuickLookItem::csvColumnWidths() const
{
    return m_csvModel->columnWidthsVariant();
}

int QuickLookItem::csvRowCount() const
{
    return m_csvModel->rowCount();
}

int QuickLookItem::csvColumnCount() const
{
    return m_csvModel->columnCountValue();
}

QString QuickLookItem::csvDelimiterName() const
{
    return m_csvModel->delimiterName();
}

bool QuickLookItem::csvTruncated() const
{
    return m_csvModel->truncated();
}

QUrl QuickLookItem::thumbnail() const
{
    return m_thumbnail;
}

bool QuickLookItem::thumbnailDone() const
{
    return m_thumbnailDone;
}

QSize QuickLookItem::thumbnailPixelSize() const
{
    return m_thumbnailPixelSize;
}

qreal QuickLookItem::thumbnailDevicePixelRatio() const
{
    if (m_thumbnailDpr > 0.0) {
        return std::max<qreal>(1.0, m_thumbnailDpr);
    }
    if (QWindow *focus = QGuiApplication::focusWindow()) {
        if (focus->devicePixelRatio() > 0.0) {
            return std::max<qreal>(1.0, focus->devicePixelRatio());
        }
    }
    const auto windows = QGuiApplication::topLevelWindows();
    for (QWindow *w : windows) {
        if (w && w->isVisible() && w->devicePixelRatio() > 0.0) {
            return std::max<qreal>(1.0, w->devicePixelRatio());
        }
    }
    return qGuiApp && qGuiApp->devicePixelRatio() > 0.0 ? std::max<qreal>(1.0, qGuiApp->devicePixelRatio()) : 1.0;
}

void QuickLookItem::setThumbnailDevicePixelRatio(qreal dpr)
{
    m_thumbnailDpr = dpr > 0.0 ? dpr : 0.0;
}

QString QuickLookItem::openWithName() const
{
    return m_openWithName;
}

void QuickLookItem::load()
{
    if (m_loaded) {
        return;
    }
    m_loaded = true;
    if (m_kind == QLatin1String("text")) {
        loadText();
        m_thumbnailDone = true;
    } else if (m_kind == QLatin1String("markdown")) {
        loadMarkdown();
        m_thumbnailDone = true;
    } else if (m_kind == QLatin1String("csv")) {
        loadCsv();
        m_thumbnailDone = true;
    } else if (m_kind == QLatin1String("archive")) {
        loadArchive();
        m_thumbnailDone = true;
    } else if (m_kind == QLatin1String("folder")) {
        loadFolder();
        m_thumbnailDone = true;
    } else if (m_kind == QLatin1String("file") || m_kind == QLatin1String("audio")) {
        // Any other file: what Dolphin shows for it (a page of a document, an archive's icon...);
        // a song: its cover.
        loadThumbnail();
    } else {
        m_thumbnailDone = true;
    }
}

void QuickLookItem::cancelArchive()
{
    if (m_archiveCancel) {
        m_archiveCancel->store(true, std::memory_order_relaxed);
        m_archiveCancel.reset();
    }
    if (m_archiveWatcher) {
        m_archiveWatcher->disconnect(this);
        m_archiveWatcher->deleteLater();
        m_archiveWatcher.clear();
    }
    // Allow re-loading if the user navigates back to this archive before it finished scanning.
    if (m_archiveLoading) {
        m_loaded = false;
    }
}

void QuickLookItem::requestThumbnail()
{
    if (m_kind == QLatin1String("missing") || m_thumbnailRequested) {
        return;
    }
    m_thumbnailDone = false;
    Q_EMIT thumbnailChanged();
    loadThumbnail();
}

QString QuickLookItem::renderMarkdown(const QColor &textColor, const QColor &backgroundColor, const QColor &linkColor, const QColor &alternateBackground) const
{
    return renderMarkdownHtml(m_text, MarkdownPalette::fromColors(textColor, backgroundColor, linkColor, alternateBackground));
}

QString QuickLookItem::archivePlainText() const
{
    return m_archiveModel->plainTextListing();
}

QString QuickLookItem::csvPlainText() const
{
    return m_csvModel->plainText();
}

void QuickLookItem::copyText(const QString &text) const
{
    if (QClipboard *clipboard = QGuiApplication::clipboard()) {
        clipboard->setText(text);
    }
}

void QuickLookItem::loadText()
{
    const DecodedText decoded = readAndDecodeTextFile(m_path, TextLimit, true);
    if (!decoded.ok) {
        return;
    }
    m_text = decoded.text;
    m_textTruncated = decoded.truncated;
    Q_EMIT textChanged();
}

void QuickLookItem::loadMarkdown()
{
    const DecodedText decoded = readAndDecodeTextFile(m_path, MarkdownLimit, true);
    if (!decoded.ok) {
        return;
    }
    m_text = decoded.text;
    m_textTruncated = decoded.truncated;
    Q_EMIT textChanged();
}

void QuickLookItem::loadCsv()
{
    const DecodedText decoded = readAndDecodeTextFile(m_path, CsvByteLimit, true);
    if (!decoded.ok) {
        return;
    }
    const QString suffix = QFileInfo(m_path).suffix().toLower();
    const bool isTsv = m_mimeType == QLatin1String("text/tab-separated-values") || suffix == QLatin1String("tsv");
    const std::optional<QChar> forcedDelimiter = isTsv ? std::optional<QChar>(QLatin1Char('\t')) : std::nullopt;
    m_csvModel->setCsvData(parseCsv(decoded.text, forcedDelimiter, decoded.truncated));
    Q_EMIT csvChanged();
}

void QuickLookItem::loadArchive()
{
    if (m_archiveCancel) {
        m_archiveCancel->store(true, std::memory_order_relaxed);
    }
    if (m_archiveWatcher) {
        m_archiveWatcher->disconnect(this);
        m_archiveWatcher->deleteLater();
        m_archiveWatcher.clear();
    }
    auto cancelToken = std::make_shared<std::atomic<bool>>(false);
    m_archiveCancel = cancelToken;
    m_archiveLoading = true;
    m_archiveError.clear();
    Q_EMIT archiveChanged();

    auto *watcher = new QFutureWatcher<ArchiveResult>(this);
    m_archiveWatcher = watcher;
    connect(watcher, &QFutureWatcher<ArchiveResult>::finished, this, [this, watcher, cancelToken]() {
        watcher->deleteLater();
        if (m_archiveWatcher == watcher) {
            m_archiveWatcher.clear();
        }
        if (cancelToken != m_archiveCancel || cancelToken->load(std::memory_order_relaxed)) {
            return;
        }
        const ArchiveResult result = watcher->result();
        m_archiveCancel.reset();
        if (result.cancelled) {
            return;
        }
        m_archiveFormat = result.format;
        m_archiveFileCount = result.fileCount;
        m_archiveDirCount = result.dirCount;
        m_archiveTotalSize = result.totalSize;
        m_archiveTruncated = result.truncated;
        m_archiveError = result.error;
        m_archiveModel->setEntries(result.entries);
        m_archiveLoading = false;
        Q_EMIT archiveChanged();
    });

    const QString path = m_path;
    QThreadPool *pool = acquireArchiveWorkerPool(cancelToken);
    QFuture<ArchiveResult> future = QtConcurrent::run(pool, [path, cancelToken]() {
        return inspectArchive(path, cancelToken);
    });
    watcher->setFuture(future);
}

void QuickLookItem::loadFolder()
{
    const QDir dir(m_path);
    const auto entries = dir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System).count();
    m_folderSummary = i18ncp("@info items directly in a folder", "%1 item", "%1 items", entries);
    Q_EMIT detailsChanged();
    // The size of everything below it, which can take a while.
    auto *job = KIO::directorySize(url());
    m_job = job;
    connect(job, &KJob::result, this, [this, job, entries] {
        if (!job->error()) {
            m_folderSummary = i18ncp("@info items directly in a folder", "%1 item", "%1 items", entries) + QStringLiteral(" · ")
                + i18nc("@info total size of a folder", "%1 in all", KFormat().formatByteSize(job->totalSize()));
            Q_EMIT detailsChanged();
        }
    });
}

void QuickLookItem::loadThumbnail()
{
    m_thumbnailRequested = true;
    const KFileItemList items{KFileItem(url(), m_mimeType)};
    const QStringList plugins = KIO::PreviewJob::availablePlugins();
    const qreal dpr = thumbnailDevicePixelRatio();
    auto *job = new KIO::PreviewJob(items, QSize(512, 512), &plugins);
    job->setDevicePixelRatio(dpr);
    job->setScaleType(KIO::PreviewJob::ScaledAndCached);
    m_job = job;
    connect(job, &KIO::PreviewJob::gotPreview, this, [this](const KFileItem &, const QPixmap &preview) {
        if (!m_thumbnailId.isEmpty()) {
            Thumbnails::remove(m_thumbnailId);
        }
        const QImage img = preview.toImage();
        m_thumbnailPixelSize = img.size();
        m_thumbnailId = Thumbnails::add(img);
        m_thumbnail = QUrl(QStringLiteral("image://quicklook-thumbnail/") + m_thumbnailId);
    });
    connect(job, &KJob::result, this, [this] {
        m_thumbnailDone = true;
        Q_EMIT thumbnailChanged();
    });
    job->start();
}

QuickLookSession::QuickLookSession(QObject *parent)
    : QObject(parent)
{
}

bool QuickLookSession::setFiles(const QStringList &files, const QString &workingDirectory)
{
    QStringList paths;
    for (const QString &file : files) {
        const QUrl url = QUrl::fromUserInput(file, workingDirectory, QUrl::AssumeLocalFile);
        // Local files only: a remote one would have to be fetched first.
        if (url.isLocalFile()) {
            paths << QFileInfo(url.toLocalFile()).absoluteFilePath();
        }
    }
    // Nothing to show (remote files only): the preview stays as it is.
    if (paths.isEmpty()) {
        return true;
    }
    if (!m_items.isEmpty() && paths == this->paths()) {
        return false;
    }
    QList<QuickLookItem *> oldItems;
    oldItems.swap(m_items);
    m_index = -1;
    for (QuickLookItem *old : std::as_const(oldItems)) {
        old->cancelArchive();
    }
    for (const QString &path : std::as_const(paths)) {
        m_items << new QuickLookItem(path, this);
    }
    Q_EMIT filesChanged();
    setIndex(m_items.isEmpty() ? -1 : 0);
    qDeleteAll(oldItems);
    return true;
}

int QuickLookSession::count() const
{
    return m_items.count();
}

int QuickLookSession::index() const
{
    return m_index;
}

QuickLookItem *QuickLookSession::current() const
{
    return m_index >= 0 ? m_items.at(m_index) : nullptr;
}

QStringList QuickLookSession::paths() const
{
    QStringList result;
    for (const QuickLookItem *item : m_items) {
        result << item->path();
    }
    return result;
}

void QuickLookSession::next()
{
    if (m_items.count() > 1) {
        setIndex((m_index + 1) % m_items.count());
    }
}

void QuickLookSession::previous()
{
    if (m_items.count() > 1) {
        setIndex((m_index + m_items.count() - 1) % m_items.count());
    }
}

void QuickLookSession::openCurrent()
{
    QuickLookItem *item = current();
    if (!item || item->kind() == QLatin1String("missing")) {
        return;
    }
    auto *job = new KIO::OpenUrlJob(item->url(), item->mimeType());
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, nullptr));
    // The preview ends once the application is started (ending it before would end the job).
    connect(job, &KJob::result, this, &QuickLookSession::closeRequested);
    job->start();
}

void QuickLookSession::writeReport(const QString &file, const QVariantList &entries)
{
    QFile out(file);
    if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        out.write(QJsonDocument(QJsonArray::fromVariantList(entries)).toJson());
    }
}

QString QuickLookSession::clipboardText() const
{
    return QGuiApplication::clipboard()->text();
}

void QuickLookSession::setIndex(int index)
{
    if (QuickLookItem *previous = current(); previous && index != m_index) {
        previous->cancelArchive();
    }
    m_index = index;
    if (QuickLookItem *item = current()) {
        item->load();
    }
    Q_EMIT currentChanged();
}
