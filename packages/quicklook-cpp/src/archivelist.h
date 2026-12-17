// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <QAbstractListModel>
#include <QDateTime>
#include <QList>
#include <QMetaType>
#include <QString>

#include <atomic>
#include <memory>

inline constexpr int MaxArchiveEntries = 2000;
inline constexpr qint64 MaxArchiveCompressedBytes = 64LL * 1024 * 1024;
inline constexpr qint64 MaxArchiveDecompressedBytes = 256LL * 1024 * 1024;
inline constexpr qsizetype MaxArchivePathDisplayLength = 512;

struct ArchiveLimits {
    int maxEntries = MaxArchiveEntries;
    qint64 maxCompressedBytes = MaxArchiveCompressedBytes;
    qint64 maxDecompressedBytes = MaxArchiveDecompressedBytes;
};

struct SanitizedArchivePath {
    QString display;
    bool suspicious = false;
};

struct ArchiveEntry {
    QString path;
    QString symlinkTarget;
    qint64 size = 0;
    QString sizeText;
    QString iconName;
    QDateTime modified;
    bool isDir = false;
    bool isSymlink = false;
    bool suspicious = false;
};

struct ArchiveResult {
    QString format;
    QList<ArchiveEntry> entries;
    int fileCount = 0;
    int dirCount = 0;
    qint64 totalSize = 0;
    bool truncated = false;
    bool cancelled = false;
    QString error;
};

Q_DECLARE_METATYPE(ArchiveResult)

// Explicit archive MIME allowlist that excludes ZIP-backed document/package containers (.odt,
// .docx, .epub, .jar, .apk, ...) so they keep their KIO thumbnails in FileViewer.
bool isSupportedArchiveMime(const QString &mimeType, const QString &filePath);

// Normalizes and defangs untrusted archive paths and symlink targets: strips leading slashes and
// traversal segments, removes NUL/C0/C1 controls, ANSI escape sequences, and Unicode BiDi
// controls, flags suspicious inputs, and caps display length.
SanitizedArchivePath sanitizeArchivePath(const QString &raw);

// Streams archive metadata with libarchive without extracting anything to disk or following
// symlinks, enforcing entry, compressed-read, and decompressed-skip limits plus cancellation.
ArchiveResult inspectArchive(const QString &path, const std::shared_ptr<std::atomic<bool>> &cancel = nullptr, const ArchiveLimits &limits = {});

class ArchiveModel : public QAbstractListModel
{
    Q_OBJECT

public:
    enum Roles {
        PathRole = Qt::UserRole + 1,
        SymlinkTargetRole,
        SizeRole,
        SizeTextRole,
        IsDirRole,
        IsSymlinkRole,
        SuspiciousRole,
        IconNameRole,
    };

    explicit ArchiveModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setEntries(QList<ArchiveEntry> entries);
    void clear();
    QString plainTextListing() const;

private:
    QList<ArchiveEntry> m_entries;
};
