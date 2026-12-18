// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include "archivelist.h"
#include "csv.h"

#include <QAbstractListModel>
#include <QColor>
#include <QDateTime>
#include <QFutureWatcher>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QSize>
#include <QStringList>
#include <QUrl>
#include <QVariantList>

#include <atomic>
#include <memory>

class KJob;

// One file of a preview: what it is (which viewer shows it) and the facts under it. The text of a
// text/markdown file, the table of a CSV/TSV file, the streaming listing of an archive, the size
// of a folder and the thumbnail of any other file are fetched only when the item is shown (load()).
class QuickLookItem : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QUrl url READ url CONSTANT)
    Q_PROPERTY(QString path READ path CONSTANT)
    Q_PROPERTY(QString name READ name CONSTANT)
    // image, animation, pdf, archive, markdown, csv, text, audio, video, folder or file (no viewer
    // of its own: its thumbnail or icon), missing (gone since it was selected).
    Q_PROPERTY(QString kind READ kind CONSTANT)
    Q_PROPERTY(QString mimeType READ mimeType CONSTANT)
    Q_PROPERTY(QString typeName READ typeName CONSTANT)
    Q_PROPERTY(QString iconName READ iconName CONSTANT)
    Q_PROPERTY(QSize imageSize READ imageSize CONSTANT)
    // The line under the preview: type, size, modified, image size; a folder's item count and size.
    Q_PROPERTY(QString details READ details NOTIFY detailsChanged)
    Q_PROPERTY(QString text READ text NOTIFY textChanged)
    Q_PROPERTY(bool textTruncated READ textTruncated NOTIFY textChanged)
    // Archive listing model and summary properties (kind "archive").
    Q_PROPERTY(QAbstractListModel *archiveModel READ archiveModel CONSTANT)
    Q_PROPERTY(QString archiveFormat READ archiveFormat NOTIFY archiveChanged)
    Q_PROPERTY(int archiveFileCount READ archiveFileCount NOTIFY archiveChanged)
    Q_PROPERTY(int archiveDirCount READ archiveDirCount NOTIFY archiveChanged)
    Q_PROPERTY(qint64 archiveTotalSize READ archiveTotalSize NOTIFY archiveChanged)
    Q_PROPERTY(QString archiveTotalSizeText READ archiveTotalSizeText NOTIFY archiveChanged)
    Q_PROPERTY(bool archiveTruncated READ archiveTruncated NOTIFY archiveChanged)
    Q_PROPERTY(QString archiveError READ archiveError NOTIFY archiveChanged)
    Q_PROPERTY(bool archiveLoading READ archiveLoading NOTIFY archiveChanged)
    // CSV/TSV table model and summary properties (kind "csv").
    Q_PROPERTY(QAbstractListModel *csvModel READ csvModel CONSTANT)
    Q_PROPERTY(QStringList csvHeaders READ csvHeaders NOTIFY csvChanged)
    Q_PROPERTY(QVariantList csvColumnWidths READ csvColumnWidths NOTIFY csvChanged)
    Q_PROPERTY(int csvRowCount READ csvRowCount NOTIFY csvChanged)
    Q_PROPERTY(int csvColumnCount READ csvColumnCount NOTIFY csvChanged)
    Q_PROPERTY(QString csvDelimiterName READ csvDelimiterName NOTIFY csvChanged)
    Q_PROPERTY(bool csvTruncated READ csvTruncated NOTIFY csvChanged)
    // image://quicklook-thumbnail/... once KIO made one (kind "file"), else empty.
    Q_PROPERTY(QUrl thumbnail READ thumbnail NOTIFY thumbnailChanged)
    Q_PROPERTY(bool thumbnailDone READ thumbnailDone NOTIFY thumbnailChanged)
    Q_PROPERTY(QSize thumbnailPixelSize READ thumbnailPixelSize NOTIFY thumbnailChanged)
    // The application "Open" starts (the preferred one for the type), empty when there is none.
    Q_PROPERTY(QString openWithName READ openWithName CONSTANT)

public:
    // Text files: at most this much is read (a preview, not an editor).
    static constexpr qint64 TextLimit = 512 * 1024;

    explicit QuickLookItem(const QString &path, QObject *parent = nullptr);
    ~QuickLookItem() override;

    QUrl url() const;
    QString path() const;
    QString name() const;
    QString kind() const;
    QString mimeType() const;
    QString typeName() const;
    QString iconName() const;
    QSize imageSize() const;
    QString details() const;
    QString text() const;
    bool textTruncated() const;
    QAbstractListModel *archiveModel() const;
    QString archiveFormat() const;
    int archiveFileCount() const;
    int archiveDirCount() const;
    qint64 archiveTotalSize() const;
    QString archiveTotalSizeText() const;
    bool archiveTruncated() const;
    QString archiveError() const;
    bool archiveLoading() const;
    QAbstractListModel *csvModel() const;
    QStringList csvHeaders() const;
    QVariantList csvColumnWidths() const;
    int csvRowCount() const;
    int csvColumnCount() const;
    QString csvDelimiterName() const;
    bool csvTruncated() const;
    QUrl thumbnail() const;
    bool thumbnailDone() const;
    QSize thumbnailPixelSize() const;
    qreal thumbnailDevicePixelRatio() const;
    void setThumbnailDevicePixelRatio(qreal dpr);
    QString openWithName() const;

    // Fetches what showing the item needs (once).
    void load();
    // Cooperatively cancels any in-flight background archive scan when switching away.
    void cancelArchive();
    // KIO's thumbnail, for a file shown by the file view because its own viewer could not load
    // (its Qt module missing: a PDF without Qt PDF). Once; nothing for kinds that have one already.
    Q_INVOKABLE void requestThumbnail();
    // Renders the loaded Markdown source using the active Kirigami palette.
    Q_INVOKABLE QString renderMarkdown(const QColor &textColor,
                                       const QColor &backgroundColor,
                                       const QColor &linkColor,
                                       const QColor &alternateBackground) const;
    // Plain-text serialization and clipboard copy helpers for non-TextArea viewers.
    Q_INVOKABLE QString archivePlainText() const;
    Q_INVOKABLE QString csvPlainText() const;
    Q_INVOKABLE void copyText(const QString &text) const;

Q_SIGNALS:
    void detailsChanged();
    void textChanged();
    void archiveChanged();
    void csvChanged();
    void thumbnailChanged();

private:
    void loadText();
    void loadMarkdown();
    void loadCsv();
    void loadArchive();
    void loadFolder();
    void loadThumbnail();

    QString m_path;
    QString m_kind;
    QString m_mimeType;
    QString m_typeName;
    QString m_iconName;
    QString m_openWithName;
    QSize m_imageSize;
    qint64 m_size = -1;
    QDateTime m_modified;
    QString m_text;
    bool m_textTruncated = false;
    ArchiveModel *m_archiveModel = nullptr;
    QString m_archiveFormat;
    int m_archiveFileCount = 0;
    int m_archiveDirCount = 0;
    qint64 m_archiveTotalSize = 0;
    bool m_archiveTruncated = false;
    QString m_archiveError;
    bool m_archiveLoading = false;
    std::shared_ptr<std::atomic<bool>> m_archiveCancel;
    QPointer<QFutureWatcher<ArchiveResult>> m_archiveWatcher;
    CsvTableModel *m_csvModel = nullptr;
    QString m_folderSummary;
    QUrl m_thumbnail;
    QString m_thumbnailId;
    QSize m_thumbnailPixelSize;
    qreal m_thumbnailDpr = 0.0;
    bool m_thumbnailDone = false;
    bool m_thumbnailRequested = false;
    bool m_loaded = false;
    QPointer<KJob> m_job;
};

// The files of one preview, in the order they were given, and the one shown.
class QuickLookSession : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY filesChanged)
    Q_PROPERTY(int index READ index NOTIFY currentChanged)
    Q_PROPERTY(QuickLookItem *current READ current NOTIFY currentChanged)

public:
    explicit QuickLookSession(QObject *parent = nullptr);

    // Paths or file: URLs, relative ones to workingDirectory. Returns false when they are the files
    // shown already: a second Space on the same selection closes the preview.
    bool setFiles(const QStringList &files, const QString &workingDirectory);

    int count() const;
    int index() const;
    QuickLookItem *current() const;
    QStringList paths() const;

    Q_INVOKABLE void next();
    Q_INVOKABLE void previous();
    // Opens the shown file in its application, then the preview closes.
    Q_INVOKABLE void openCurrent();
    // Test mode (--test-report): the JSON of the shown viewers, written at the end, and the text
    // on the clipboard (what Ctrl+C copied).
    Q_INVOKABLE void writeReport(const QString &file, const QVariantList &entries);
    Q_INVOKABLE QString clipboardText() const;

Q_SIGNALS:
    void filesChanged();
    void currentChanged();
    void closeRequested();

private:
    void setIndex(int index);

    QList<QuickLookItem *> m_items;
    int m_index = -1;
};
