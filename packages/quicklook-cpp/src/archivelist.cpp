// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "archivelist.h"

#include <KFormat>
#include <KLocalizedString>

#include <QFile>
#include <QFileInfo>
#include <QMimeDatabase>
#include <QStringDecoder>

#include <archive.h>
#include <archive_entry.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <limits>
#include <utility>

namespace
{
constexpr qsizetype ReadChunkBytes = 64 * 1024;

bool isCancelled(const std::shared_ptr<std::atomic<bool>> &cancel)
{
    return cancel && cancel->load(std::memory_order_relaxed);
}

bool isExcludedContainerSuffix(const QString &suffix)
{
    static const QStringList excluded = {
        QStringLiteral("odt"),
        QStringLiteral("ods"),
        QStringLiteral("odp"),
        QStringLiteral("docx"),
        QStringLiteral("xlsx"),
        QStringLiteral("pptx"),
        QStringLiteral("epub"),
        QStringLiteral("jar"),
        QStringLiteral("apk"),
    };
    return excluded.contains(suffix);
}

bool isBidiControl(char16_t ch)
{
    return ch == 0x061C || ch == 0x200E || ch == 0x200F || (ch >= 0x202A && ch <= 0x202E) || (ch >= 0x2066 && ch <= 0x2069);
}

bool isUnsafeControl(char16_t ch)
{
    return ch < 0x0020 || ch == 0x007F || (ch >= 0x0080 && ch <= 0x009F);
}

QString sanitizeInlineMessage(const QString &raw)
{
    QString out;
    out.reserve(std::min<qsizetype>(raw.size(), 256));
    for (const QChar ch : raw) {
        const char16_t u = ch.unicode();
        if (isUnsafeControl(u) || isBidiControl(u)) {
            continue;
        }
        out.append(ch);
        if (out.size() >= 256) {
            break;
        }
    }
    return out.trimmed();
}

QString decodeRawArchiveBytes(const char *utf8Text, const char *rawText)
{
    if (utf8Text && utf8Text[0] != '\0') {
        QStringDecoder decoder(QStringDecoder::Utf8);
        const QByteArray bytes(utf8Text);
        QString decoded = decoder.decode(bytes);
        if (!decoder.hasError()) {
            return decoded;
        }
        return QString::fromLatin1(bytes);
    }
    if (rawText && rawText[0] != '\0') {
        QStringDecoder decoder(QStringDecoder::Utf8);
        const QByteArray bytes(rawText);
        QString decoded = decoder.decode(bytes);
        if (!decoder.hasError()) {
            return decoded;
        }
        return QString::fromLatin1(bytes);
    }
    return {};
}

QString iconForArchiveEntry(const QMimeDatabase &mimeDb, const QString &path, bool isDir, bool isSymlink)
{
    if (isDir) {
        return QStringLiteral("folder");
    }
    if (isSymlink) {
        return QStringLiteral("emblem-symbolic-link");
    }
    // MatchExtension is pure string lookup and never touches the filesystem.
    const QString name = QFileInfo(path).fileName();
    if (!name.isEmpty()) {
        const QMimeType mime = mimeDb.mimeTypeForFile(name, QMimeDatabase::MatchExtension);
        if (mime.isValid() && !mime.iconName().isEmpty()) {
            return mime.iconName();
        }
    }
    return QStringLiteral("application-octet-stream");
}

struct ArchiveStreamState {
    QString path;
    QFile file;
    std::shared_ptr<std::atomic<bool>> cancel;
    qint64 compressedBytesRead = 0;
    qint64 maxCompressedBytes = MaxArchiveCompressedBytes;
    bool compressedLimitHit = false;
    bool cancelled = false;
    QByteArray buffer;
};

int archiveOpenCb(struct archive *a, void *clientData)
{
    auto *state = static_cast<ArchiveStreamState *>(clientData);
    if (isCancelled(state->cancel)) {
        state->cancelled = true;
        archive_set_error(a, ECANCELED, "Cancelled");
        return ARCHIVE_FATAL;
    }
    const QByteArray encodedPath = QFile::encodeName(state->path);
    const int fd = ::open(encodedPath.constData(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        archive_set_error(a, EIO, "Cannot open archive");
        return ARCHIVE_FATAL;
    }
    struct stat st{};
    if (::fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        ::close(fd);
        archive_set_error(a, EINVAL, "Archive must be a regular file");
        return ARCHIVE_FATAL;
    }
    const int flags = ::fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)::fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
    }
    if (!state->file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
        ::close(fd);
        archive_set_error(a, EIO, "Cannot open archive");
        return ARCHIVE_FATAL;
    }
    state->buffer.resize(ReadChunkBytes);
    return ARCHIVE_OK;
}

la_ssize_t archiveReadCb(struct archive *a, void *clientData, const void **buffer)
{
    auto *state = static_cast<ArchiveStreamState *>(clientData);
    if (isCancelled(state->cancel)) {
        state->cancelled = true;
        archive_set_error(a, ECANCELED, "Cancelled");
        return -1;
    }
    if (state->compressedBytesRead >= state->maxCompressedBytes) {
        state->compressedLimitHit = true;
        archive_set_error(a, EFBIG, "Archive compressed stream limit reached");
        return -1;
    }
    const qint64 remaining = state->maxCompressedBytes - state->compressedBytesRead;
    const qint64 chunk = std::min<qint64>(state->buffer.size(), remaining);
    const qint64 readCount = state->file.read(state->buffer.data(), chunk);
    if (isCancelled(state->cancel)) {
        state->cancelled = true;
        archive_set_error(a, ECANCELED, "Cancelled");
        return -1;
    }
    if (readCount < 0) {
        archive_set_error(a, EIO, "Failed reading archive");
        return -1;
    }
    state->compressedBytesRead += readCount;
    *buffer = state->buffer.constData();
    return static_cast<la_ssize_t>(readCount);
}

la_int64_t archiveSkipCb(struct archive *a, void *clientData, la_int64_t request)
{
    auto *state = static_cast<ArchiveStreamState *>(clientData);
    if (isCancelled(state->cancel)) {
        state->cancelled = true;
        archive_set_error(a, ECANCELED, "Cancelled");
        return 0;
    }
    if (request <= 0) {
        return 0;
    }
    const qint64 pos = state->file.pos();
    const qint64 size = state->file.size();
    if (pos >= size) {
        return 0;
    }
    const qint64 step = std::min<qint64>(static_cast<qint64>(request), size - pos);
    if (!state->file.seek(pos + step)) {
        return 0;
    }
    return static_cast<la_int64_t>(step);
}

la_int64_t archiveSeekCb(struct archive *a, void *clientData, la_int64_t offset, int whence)
{
    auto *state = static_cast<ArchiveStreamState *>(clientData);
    if (isCancelled(state->cancel)) {
        state->cancelled = true;
        archive_set_error(a, ECANCELED, "Cancelled");
        return ARCHIVE_FATAL;
    }
    qint64 base = 0;
    switch (whence) {
    case SEEK_SET:
        base = 0;
        break;
    case SEEK_CUR:
        base = state->file.pos();
        break;
    case SEEK_END:
        base = state->file.size();
        break;
    default:
        archive_set_error(a, EINVAL, "Unsupported seek origin");
        return ARCHIVE_FATAL;
    }
    const qint64 delta = static_cast<qint64>(offset);
    if ((delta > 0 && base > std::numeric_limits<qint64>::max() - delta) || (delta < 0 && base < std::numeric_limits<qint64>::min() - delta)) {
        archive_set_error(a, EINVAL, "Seek offset overflow");
        return ARCHIVE_FATAL;
    }
    const qint64 target = base + delta;
    if (target < 0) {
        archive_set_error(a, EINVAL, "Negative seek offset");
        return ARCHIVE_FATAL;
    }
    if (!state->file.seek(target)) {
        archive_set_error(a, EIO, "Seek failed");
        return ARCHIVE_FATAL;
    }
    return static_cast<la_int64_t>(state->file.pos());
}

int archiveCloseCb(struct archive *, void *clientData)
{
    auto *state = static_cast<ArchiveStreamState *>(clientData);
    state->file.close();
    state->buffer.clear();
    return ARCHIVE_OK;
}

QString formatDescription(struct archive *a)
{
    const char *rawFormat = archive_format_name(a);
    QString fmt = rawFormat ? sanitizeInlineMessage(QString::fromUtf8(rawFormat)) : QString();
    if (archive_filter_code(a, 0) != ARCHIVE_FILTER_NONE) {
        const char *rawFilter = archive_filter_name(a, 0);
        const QString filter = rawFilter ? sanitizeInlineMessage(QString::fromUtf8(rawFilter)) : QString();
        if (!filter.isEmpty()) {
            if (fmt.isEmpty()) {
                return filter;
            }
            return fmt + QStringLiteral(" (") + filter + QLatin1Char(')');
        }
    }
    return fmt;
}
}

bool isSupportedArchiveMime(const QString &mimeType, const QString &filePath)
{
    const QString suffix = QFileInfo(filePath).suffix().toLower();
    if (isExcludedContainerSuffix(suffix)) {
        return false;
    }
    static const QStringList allowed = {
        QStringLiteral("application/zip"),
        QStringLiteral("application/x-tar"),
        QStringLiteral("application/x-compressed-tar"),
        QStringLiteral("application/x-bzip-compressed-tar"),
        QStringLiteral("application/x-bzip2-compressed-tar"),
        QStringLiteral("application/x-xz-compressed-tar"),
        QStringLiteral("application/x-zstd-compressed-tar"),
        QStringLiteral("application/x-7z-compressed"),
        QStringLiteral("application/x-cpio"),
        QStringLiteral("application/x-archive"),
        QStringLiteral("application/vnd.debian.binary-package"),
        QStringLiteral("application/x-rar"),
        QStringLiteral("application/vnd.rar"),
    };
    return allowed.contains(mimeType);
}

SanitizedArchivePath sanitizeArchivePath(const QString &raw)
{
    SanitizedArchivePath out;
    QString stripped;
    stripped.reserve(raw.size());

    const qsizetype n = raw.size();
    for (qsizetype i = 0; i < n; ++i) {
        const char16_t u = raw.at(i).unicode();
        // Strip ANSI escape sequences (CSI, OSC, and 2-byte ESC controls) before dropping lone
        // control characters so trailing parameter bytes like "[31m" do not leak into the label.
        if (u == 0x001B) {
            out.suspicious = true;
            if (i + 1 < n) {
                const char16_t next = raw.at(i + 1).unicode();
                if (next == '[') {
                    i += 2;
                    while (i < n && raw.at(i).unicode() >= 0x30 && raw.at(i).unicode() <= 0x3F) {
                        ++i;
                    }
                    while (i < n && raw.at(i).unicode() >= 0x20 && raw.at(i).unicode() <= 0x2F) {
                        ++i;
                    }
                    if (i < n && raw.at(i).unicode() >= 0x40 && raw.at(i).unicode() <= 0x7E) {
                        // Consumed final CSI byte; loop increment advances past it.
                    } else {
                        --i;
                    }
                    continue;
                }
                if (next == ']') {
                    i += 2;
                    while (i < n) {
                        const char16_t c = raw.at(i).unicode();
                        if (c == 0x0007) {
                            break;
                        }
                        if (c == 0x001B && i + 1 < n && raw.at(i + 1).unicode() == '\\') {
                            ++i;
                            break;
                        }
                        ++i;
                    }
                    continue;
                }
                if (next >= 0x40 && next <= 0x5F) {
                    ++i;
                    continue;
                }
            }
            continue;
        }
        // Single-character C1 CSI (U+009B).
        if (u == 0x009B) {
            out.suspicious = true;
            ++i;
            while (i < n && raw.at(i).unicode() >= 0x30 && raw.at(i).unicode() <= 0x3F) {
                ++i;
            }
            while (i < n && raw.at(i).unicode() >= 0x20 && raw.at(i).unicode() <= 0x2F) {
                ++i;
            }
            if (!(i < n && raw.at(i).unicode() >= 0x40 && raw.at(i).unicode() <= 0x7E)) {
                --i;
            }
            continue;
        }
        if (isUnsafeControl(u) || isBidiControl(u)) {
            out.suspicious = true;
            continue;
        }
        stripped.append(raw.at(i));
    }

    if (stripped.startsWith(QLatin1Char('/')) || stripped.startsWith(QLatin1Char('\\'))) {
        out.suspicious = true;
    }
    stripped.replace(QLatin1Char('\\'), QLatin1Char('/'));
    while (stripped.startsWith(QLatin1Char('/'))) {
        stripped.remove(0, 1);
    }
    // Strip Windows drive prefixes such as "C:/".
    if (stripped.size() >= 2 && stripped.at(0).isLetter() && stripped.at(1) == QLatin1Char(':')) {
        out.suspicious = true;
        stripped.remove(0, 2);
        while (stripped.startsWith(QLatin1Char('/'))) {
            stripped.remove(0, 1);
        }
    }

    QStringList parts;
    const QStringList rawParts = stripped.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    for (const QString &segment : rawParts) {
        if (segment == QLatin1String(".")) {
            continue;
        }
        if (segment == QLatin1String("..")) {
            out.suspicious = true;
            if (!parts.isEmpty()) {
                parts.removeLast();
            }
            continue;
        }
        parts.append(segment);
    }

    QString normalized = parts.join(QLatin1Char('/'));
    if (normalized.size() > MaxArchivePathDisplayLength) {
        qsizetype cut = MaxArchivePathDisplayLength - 1;
        if (cut > 0 && normalized.at(cut - 1).isHighSurrogate()) {
            --cut;
        }
        normalized = normalized.left(cut) + QChar(0x2026);
    }
    out.display = normalized;
    return out;
}

ArchiveResult inspectArchive(const QString &path, const std::shared_ptr<std::atomic<bool>> &cancel, const ArchiveLimits &limits)
{
    ArchiveResult result;
    if (isCancelled(cancel)) {
        result.cancelled = true;
        return result;
    }

    // Declare stream state before archiveHandle so C++ destroys archiveHandle (calling
    // archiveCloseCb) while state is still alive on every return path.
    ArchiveStreamState state;
    state.path = path;
    state.cancel = cancel;
    state.maxCompressedBytes = std::max<qint64>(1, limits.maxCompressedBytes);

    std::unique_ptr<struct archive, decltype(&archive_read_free)> archiveHandle(archive_read_new(), &archive_read_free);
    if (!archiveHandle) {
        result.error = i18nc("@info", "Unable to initialize archive reader");
        return result;
    }

    // Explicit format and in-process filter allowlist: uses seekable ZIP central-directory reading
    // and avoids filters that may spawn external decompression subprocesses.
    archive_read_support_format_zip_seekable(archiveHandle.get());
    archive_read_support_format_tar(archiveHandle.get());
    archive_read_support_format_7zip(archiveHandle.get());
    archive_read_support_format_cpio(archiveHandle.get());
    archive_read_support_format_ar(archiveHandle.get());
    archive_read_support_format_rar(archiveHandle.get());
    archive_read_support_format_rar5(archiveHandle.get());
    archive_read_support_format_empty(archiveHandle.get());

    archive_read_support_filter_gzip(archiveHandle.get());
    archive_read_support_filter_bzip2(archiveHandle.get());
    archive_read_support_filter_xz(archiveHandle.get());
    archive_read_support_filter_zstd(archiveHandle.get());
    archive_read_support_filter_lzma(archiveHandle.get());
    archive_read_support_filter_none(archiveHandle.get());

    archive_read_set_callback_data(archiveHandle.get(), &state);
    archive_read_set_open_callback(archiveHandle.get(), &archiveOpenCb);
    archive_read_set_read_callback(archiveHandle.get(), &archiveReadCb);
    archive_read_set_skip_callback(archiveHandle.get(), &archiveSkipCb);
    archive_read_set_seek_callback(archiveHandle.get(), &archiveSeekCb);
    archive_read_set_close_callback(archiveHandle.get(), &archiveCloseCb);

    if (archive_read_open1(archiveHandle.get()) != ARCHIVE_OK) {
        if (state.cancelled) {
            result.cancelled = true;
        } else if (state.compressedLimitHit) {
            result.truncated = true;
        } else {
            const char *err = archive_error_string(archiveHandle.get());
            result.error = err ? sanitizeInlineMessage(QString::fromUtf8(err)) : i18nc("@info", "Could not read this archive");
        }
        return result;
    }
    if (state.compressedLimitHit) {
        result.truncated = true;
        return result;
    }

    const int maxEntries = std::max(0, limits.maxEntries);
    const qint64 maxDecompressedBytes = std::max<qint64>(0, limits.maxDecompressedBytes);
    qint64 skippedDecompressedBytes = 0;

    const QMimeDatabase mimeDb;
    const KFormat format;
    struct archive_entry *entry = nullptr;

    while (true) {
        if (isCancelled(cancel)) {
            result.cancelled = true;
            break;
        }
        const int headerStatus = archive_read_next_header(archiveHandle.get(), &entry);
        if (headerStatus == ARCHIVE_EOF) {
            if (state.compressedLimitHit) {
                result.truncated = true;
            }
            if (result.format.isEmpty()) {
                result.format = formatDescription(archiveHandle.get());
            }
            break;
        }
        if (headerStatus != ARCHIVE_OK && headerStatus != ARCHIVE_WARN) {
            if (state.cancelled) {
                result.cancelled = true;
            } else if (state.compressedLimitHit) {
                result.truncated = true;
            } else {
                const char *err = archive_error_string(archiveHandle.get());
                result.error = err ? sanitizeInlineMessage(QString::fromUtf8(err)) : i18nc("@info", "Archive appears damaged");
            }
            break;
        }

        if (result.format.isEmpty()) {
            result.format = formatDescription(archiveHandle.get());
        }

        const bool hasFilter = archive_filter_code(archiveHandle.get(), 0) != ARCHIVE_FILTER_NONE;
        if (hasFilter && static_cast<qint64>(archive_filter_bytes(archiveHandle.get(), 0)) > maxDecompressedBytes) {
            result.truncated = true;
            break;
        }

        if (result.entries.size() >= maxEntries) {
            result.truncated = true;
            break;
        }

        const mode_t fileType = archive_entry_filetype(entry);
        const bool isDir = fileType == AE_IFDIR;
        const bool isSymlink = fileType == AE_IFLNK;

        const QString rawPath = decodeRawArchiveBytes(archive_entry_pathname_utf8(entry), archive_entry_pathname(entry));
        const SanitizedArchivePath cleanPath = sanitizeArchivePath(rawPath);

        // Skip synthetic root "." directory entries emitted by tar archives unless suspicious.
        const bool skipRootDot = isDir && cleanPath.display.isEmpty() && !cleanPath.suspicious;
        if (!skipRootDot) {
            ArchiveEntry item;
            item.path = cleanPath.display.isEmpty() ? i18nc("@info placeholder for an empty unsafe archive path", "(unnamed entry)") : cleanPath.display;
            item.isDir = isDir;
            item.isSymlink = isSymlink;
            item.suspicious = cleanPath.suspicious;

            if (isSymlink) {
                const QString rawTarget = decodeRawArchiveBytes(archive_entry_symlink_utf8(entry), archive_entry_symlink(entry));
                const SanitizedArchivePath cleanTarget = sanitizeArchivePath(rawTarget);
                item.symlinkTarget = cleanTarget.display;
                item.suspicious = item.suspicious || cleanTarget.suspicious;
            }

            const la_int64_t rawSize = archive_entry_size_is_set(entry) ? archive_entry_size(entry) : 0;
            item.size = rawSize > 0 ? static_cast<qint64>(rawSize) : 0;
            item.sizeText = isDir ? QString() : format.formatByteSize(item.size);
            item.iconName = iconForArchiveEntry(mimeDb, item.path, isDir, isSymlink);
            if (archive_entry_mtime_is_set(entry)) {
                item.modified = QDateTime::fromSecsSinceEpoch(archive_entry_mtime(entry));
            }

            if (isDir) {
                ++result.dirCount;
            } else {
                ++result.fileCount;
                if (item.size > 0) {
                    if (result.totalSize > std::numeric_limits<qint64>::max() - item.size) {
                        result.totalSize = std::numeric_limits<qint64>::max();
                    } else {
                        result.totalSize += item.size;
                    }
                }
            }
            result.entries.append(std::move(item));
        }

        // Advance past entry payload without extracting to disk. On compressed streaming formats
        // (.tar.gz, .tar.xz, ...), bound total skipped decompressed bytes so decompression bombs
        // stop immediately instead of inflating gigabytes inside archive_read_data_skip().
        const la_int64_t declaredRaw = archive_entry_size_is_set(entry) ? archive_entry_size(entry) : 0;
        const qint64 declaredSize = declaredRaw > 0 ? static_cast<qint64>(declaredRaw) : 0;

        if (hasFilter && !isDir && !isSymlink) {
            if (declaredSize > maxDecompressedBytes - skippedDecompressedBytes) {
                result.truncated = true;
                break;
            }
            const void *block = nullptr;
            size_t blockSize = 0;
            la_int64_t blockOffset = 0;
            bool stopLoop = false;
            while (true) {
                if (isCancelled(cancel)) {
                    result.cancelled = true;
                    stopLoop = true;
                    break;
                }
                const int dataStatus = archive_read_data_block(archiveHandle.get(), &block, &blockSize, &blockOffset);
                if (dataStatus == ARCHIVE_EOF) {
                    break;
                }
                if (dataStatus != ARCHIVE_OK && dataStatus != ARCHIVE_WARN) {
                    if (state.cancelled) {
                        result.cancelled = true;
                    } else if (state.compressedLimitHit) {
                        result.truncated = true;
                    } else {
                        const char *err = archive_error_string(archiveHandle.get());
                        result.error = err ? sanitizeInlineMessage(QString::fromUtf8(err)) : i18nc("@info", "Archive appears damaged");
                    }
                    stopLoop = true;
                    break;
                }
                const qint64 chunkBytes = static_cast<qint64>(blockSize);
                if (chunkBytes > maxDecompressedBytes - skippedDecompressedBytes
                    || static_cast<qint64>(archive_filter_bytes(archiveHandle.get(), 0)) > maxDecompressedBytes) {
                    result.truncated = true;
                    stopLoop = true;
                    break;
                }
                skippedDecompressedBytes += chunkBytes;
            }
            if (stopLoop) {
                break;
            }
        } else {
            const int skipStatus = archive_read_data_skip(archiveHandle.get());
            if (skipStatus != ARCHIVE_OK && skipStatus != ARCHIVE_WARN) {
                if (state.cancelled) {
                    result.cancelled = true;
                } else if (state.compressedLimitHit) {
                    result.truncated = true;
                } else {
                    const char *err = archive_error_string(archiveHandle.get());
                    result.error = err ? sanitizeInlineMessage(QString::fromUtf8(err)) : i18nc("@info", "Archive appears damaged");
                }
                break;
            }
        }
    }

    return result;
}

ArchiveModel::ArchiveModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int ArchiveModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : static_cast<int>(m_entries.size());
}

QVariant ArchiveModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_entries.size()) {
        return {};
    }
    const ArchiveEntry &entry = m_entries.at(index.row());
    switch (role) {
    case Qt::DisplayRole:
    case PathRole:
        return entry.path;
    case SymlinkTargetRole:
        return entry.symlinkTarget;
    case SizeRole:
        return entry.size;
    case SizeTextRole:
        return entry.sizeText;
    case IsDirRole:
        return entry.isDir;
    case IsSymlinkRole:
        return entry.isSymlink;
    case SuspiciousRole:
        return entry.suspicious;
    case IconNameRole:
        return entry.iconName;
    default:
        return {};
    }
}

QHash<int, QByteArray> ArchiveModel::roleNames() const
{
    return {
        {PathRole, QByteArrayLiteral("entryPath")},
        {SymlinkTargetRole, QByteArrayLiteral("symlinkTarget")},
        {SizeRole, QByteArrayLiteral("entrySize")},
        {SizeTextRole, QByteArrayLiteral("sizeText")},
        {IsDirRole, QByteArrayLiteral("isDir")},
        {IsSymlinkRole, QByteArrayLiteral("isSymlink")},
        {SuspiciousRole, QByteArrayLiteral("suspicious")},
        {IconNameRole, QByteArrayLiteral("iconName")},
    };
}

void ArchiveModel::setEntries(QList<ArchiveEntry> entries)
{
    beginResetModel();
    m_entries = std::move(entries);
    endResetModel();
}

void ArchiveModel::clear()
{
    if (m_entries.isEmpty()) {
        return;
    }
    beginResetModel();
    m_entries.clear();
    endResetModel();
}

QString ArchiveModel::plainTextListing() const
{
    QStringList lines;
    lines.reserve(m_entries.size());
    for (const ArchiveEntry &entry : m_entries) {
        QString line = entry.path;
        if (entry.isDir) {
            line += QLatin1Char('/');
        } else if (entry.isSymlink && !entry.symlinkTarget.isEmpty()) {
            line += QStringLiteral(" -> ") + entry.symlinkTarget;
        }
        if (!entry.isDir && !entry.sizeText.isEmpty()) {
            line += QLatin1Char('\t') + entry.sizeText;
        }
        lines.append(line);
    }
    return lines.join(QLatin1Char('\n'));
}
