// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// The model and parsers of Quick Look (quicklook.h, textdecode.h, archive.h, markdown.h, csv.h,
// offlinenetwork.h): file classification, BOM-aware decoding, streaming archive listing and
// security bounds, Markdown rendering and sanitization, RFC 4180 CSV/TSV parsing, offline network
// denial, thumbnails, folders, and session navigation.

#include "quicklook.h"
#include "archivelist.h"
#include "csv.h"
#include "markdown.h"
#include "offlinenetwork.h"
#include "textdecode.h"
#include "thumbnails.h"

#include <QBuffer>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QImage>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>

#include <archive.h>
#include <archive_entry.h>

#include <sys/stat.h>

#include <memory>

namespace
{
struct SyntheticEntry {
    QByteArray path;
    QByteArray data;
    mode_t type = AE_IFREG;
    QByteArray symlinkTarget;
};

bool writeSyntheticArchive(const QString &filePath, int format, int filter, const QList<SyntheticEntry> &entries)
{
    std::unique_ptr<struct archive, decltype(&archive_write_free)> a(archive_write_new(), &archive_write_free);
    if (!a) {
        return false;
    }
    if (filter == ARCHIVE_FILTER_GZIP) {
        if (archive_write_add_filter_gzip(a.get()) != ARCHIVE_OK) {
            return false;
        }
    }
    int fmtRes = ARCHIVE_FATAL;
    if (format == ARCHIVE_FORMAT_ZIP) {
        fmtRes = archive_write_set_format_zip(a.get());
    } else if (format == ARCHIVE_FORMAT_TAR_PAX_RESTRICTED) {
        fmtRes = archive_write_set_format_pax_restricted(a.get());
    } else if (format == ARCHIVE_FORMAT_7ZIP) {
        fmtRes = archive_write_set_format_7zip(a.get());
    }
    if (fmtRes != ARCHIVE_OK) {
        return false;
    }
    const QByteArray encodedPath = QFile::encodeName(filePath);
    if (archive_write_open_filename(a.get(), encodedPath.constData()) != ARCHIVE_OK) {
        return false;
    }
    for (const SyntheticEntry &item : entries) {
        std::unique_ptr<struct archive_entry, decltype(&archive_entry_free)> e(archive_entry_new(), &archive_entry_free);
        archive_entry_set_pathname(e.get(), item.path.constData());
        archive_entry_set_filetype(e.get(), item.type);
        archive_entry_set_perm(e.get(), item.type == AE_IFDIR ? 0755 : 0644);
        if (item.type == AE_IFLNK) {
            archive_entry_set_symlink(e.get(), item.symlinkTarget.constData());
            archive_entry_set_size(e.get(), 0);
        } else if (item.type == AE_IFDIR) {
            archive_entry_set_size(e.get(), 0);
        } else {
            archive_entry_set_size(e.get(), item.data.size());
        }
        if (archive_write_header(a.get(), e.get()) != ARCHIVE_OK) {
            return false;
        }
        if (item.type == AE_IFREG && !item.data.isEmpty()) {
            if (archive_write_data(a.get(), item.data.constData(), static_cast<size_t>(item.data.size())) < 0) {
                return false;
            }
        }
    }
    return archive_write_close(a.get()) == ARCHIVE_OK;
}

QByteArray makeUtf16LeWithBom(const QString &text)
{
    QByteArray out;
    out.append('\xFF');
    out.append('\xFE');
    for (const QChar ch : text) {
        const char16_t u = ch.unicode();
        out.append(static_cast<char>(u & 0xFF));
        out.append(static_cast<char>((u >> 8) & 0xFF));
    }
    return out;
}

QByteArray makeUtf16BeWithBom(const QString &text)
{
    QByteArray out;
    out.append('\xFE');
    out.append('\xFF');
    for (const QChar ch : text) {
        const char16_t u = ch.unicode();
        out.append(static_cast<char>((u >> 8) & 0xFF));
        out.append(static_cast<char>(u & 0xFF));
    }
    return out;
}
}

class QuickLookTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase();
    void kinds_data();
    void kinds();
    void imageDetails();
    void imageExifRotation();
    void imageExifMirrorRotation();
    void text();
    void latin1();
    void truncated();
    void truncatedOneLine();
    void bomAndTextDecode();
    void archiveFormatsAndModel();
    void archiveSanitization();
    void archiveCapsAndDecompressionBomb();
    void archiveExcludesOfficeContainers();
    void markdownRenderingAndSecurity();
    void markdownTruncation();
    void offlineNetworkManager();
    void csvAndTsvParsing();
    void csvCapsAndEncoding();
    void thumbnails();
    void hiDpiThumbnail();
    void folder();
    void missing();
    void session();
    void relativeAndRemote();

private:
    QString write(const QString &name, const QByteArray &data);
    QTemporaryDir m_dir;
};

QString QuickLookTest::write(const QString &name, const QByteArray &data)
{
    const QString path = m_dir.filePath(name);
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(data) != data.size()) {
        qFatal("cannot write %s", qPrintable(path));
    }
    return path;
}

void QuickLookTest::initTestCase()
{
    QStandardPaths::setTestModeEnabled(true);
    QVERIFY(m_dir.isValid());
    QImage picture(40, 30, QImage::Format_RGB32);
    picture.fill(Qt::darkCyan);
    QVERIFY(picture.save(m_dir.filePath(QStringLiteral("picture.png"))));
    write(QStringLiteral("drawing.svg"),
          "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"#3daee9\"/></svg>\n");
    write(QStringLiteral("notes.txt"), "Hello Plasma Fusion\nsecond line \xe2\x82\xac\n");
    write(QStringLiteral("script.py"), "print('hello')\n");
    write(QStringLiteral("data.json"), "{\"a\": 1}\n");
    write(QStringLiteral("binary.txt"), QByteArray("abc\0def", 7));
    write(QStringLiteral("binary.md"), QByteArray("# hi\0bin", 8));
    write(QStringLiteral("binary.csv"), QByteArray("a,b\0c\n", 6));
    write(QStringLiteral("readme.md"), "# Title\n\nHello **Markdown**.\n");
    write(QStringLiteral("bom-readme.md"), QByteArray("\xEF\xBB\xBF# BOM Heading\n\nBody.\n"));
    write(QStringLiteral("table.csv"), "Name,Value\nAlpha,1\nBeta,2\n");
    write(QStringLiteral("table.tsv"), "Name\tValue\nAlpha\t1\n");
    write(QStringLiteral("excel-utf16.csv"), makeUtf16LeWithBom(QStringLiteral("City;Temp\r\nMontréal;12,5\r\n")));
    write(QStringLiteral("utf16.txt"), makeUtf16LeWithBom(QStringLiteral("UTF-16 note €\n")));
    write(QStringLiteral("document.pdf"), "%PDF-1.4\n%\xe2\xe3\xcf\xd3\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n");
    write(QStringLiteral("sound.wav"), QByteArray("RIFF\x24\x00\x00\x00WAVEfmt ", 16) + QByteArray(28, '\0'));
    // An MP4 file's first box ("ftyp", brand mp42).
    write(QStringLiteral("clip.mp4"), QByteArray::fromHex("00000018667479706d703432000000006d70343269736f6d") + QByteArray(64, '\0'));
    QVERIFY(writeSyntheticArchive(m_dir.filePath(QStringLiteral("archive.zip")),
                                  ARCHIVE_FORMAT_ZIP,
                                  ARCHIVE_FILTER_NONE,
                                  {
                                      {QByteArrayLiteral("docs/"), {}, AE_IFDIR, {}},
                                      {QByteArrayLiteral("docs/inside.txt"), QByteArrayLiteral("inside\n"), AE_IFREG, {}},
                                  }));
    QVERIFY(writeSyntheticArchive(m_dir.filePath(QStringLiteral("bundle.tar.gz")),
                                  ARCHIVE_FORMAT_TAR_PAX_RESTRICTED,
                                  ARCHIVE_FILTER_GZIP,
                                  {
                                      {QByteArrayLiteral("src/"), {}, AE_IFDIR, {}},
                                      {QByteArrayLiteral("src/main.cpp"), QByteArrayLiteral("int main() {}\n"), AE_IFREG, {}},
                                  }));
    QVERIFY(writeSyntheticArchive(m_dir.filePath(QStringLiteral("bundle.7z")),
                                  ARCHIVE_FORMAT_7ZIP,
                                  ARCHIVE_FILTER_NONE,
                                  {
                                      {QByteArrayLiteral("alpha.txt"), QByteArrayLiteral("hello 7z\n"), AE_IFREG, {}},
                                  }));
    QVERIFY(writeSyntheticArchive(m_dir.filePath(QStringLiteral("letter.odt")),
                                  ARCHIVE_FORMAT_ZIP,
                                  ARCHIVE_FILTER_NONE,
                                  {
                                      {QByteArrayLiteral("mimetype"), QByteArrayLiteral("application/vnd.oasis.opendocument.text"), AE_IFREG, {}},
                                      {QByteArrayLiteral("content.xml"), QByteArrayLiteral("<office:document-content/>"), AE_IFREG, {}},
                                  }));
    write(QStringLiteral("folder/a.txt"), "a\n");
    write(QStringLiteral("folder/b.txt"), "bb\n");
    write(QStringLiteral("folder/sub/c.txt"), "ccc\n");
}

void QuickLookTest::kinds_data()
{
    QTest::addColumn<QString>("name");
    QTest::addColumn<QString>("kind");
    QTest::newRow("PNG") << "picture.png" << "image";
    QTest::newRow("SVG") << "drawing.svg" << "image";
    QTest::newRow("text") << "notes.txt" << "text";
    QTest::newRow("UTF-16 text") << "utf16.txt" << "text";
    QTest::newRow("Python") << "script.py" << "text";
    QTest::newRow("JSON") << "data.json" << "text";
    QTest::newRow("NUL in a .txt") << "binary.txt" << "file";
    QTest::newRow("NUL in a .md") << "binary.md" << "file";
    QTest::newRow("NUL in a .csv") << "binary.csv" << "file";
    QTest::newRow("Markdown") << "readme.md" << "markdown";
    QTest::newRow("BOM Markdown") << "bom-readme.md" << "markdown";
    QTest::newRow("CSV") << "table.csv" << "csv";
    QTest::newRow("TSV") << "table.tsv" << "csv";
    QTest::newRow("Excel UTF-16 CSV") << "excel-utf16.csv" << "csv";
    QTest::newRow("PDF") << "document.pdf" << "pdf";
    QTest::newRow("WAV") << "sound.wav" << "audio";
    QTest::newRow("MP4") << "clip.mp4" << "video";
    QTest::newRow("ZIP") << "archive.zip" << "archive";
    QTest::newRow("tar.gz") << "bundle.tar.gz" << "archive";
    QTest::newRow("7z") << "bundle.7z" << "archive";
    QTest::newRow("ODT excluded from archive") << "letter.odt" << "file";
    QTest::newRow("folder") << "folder" << "folder";
}

void QuickLookTest::kinds()
{
    QFETCH(QString, name);
    QFETCH(QString, kind);
    QuickLookItem item(m_dir.filePath(name));
    QCOMPARE(item.kind(), kind);
    QCOMPARE(item.name(), name);
    QVERIFY2(!item.typeName().isEmpty(), qPrintable(item.mimeType()));
}

void QuickLookTest::imageDetails()
{
    QuickLookItem item(m_dir.filePath(QStringLiteral("picture.png")));
    QCOMPARE(item.imageSize(), QSize(40, 30));
    QVERIFY2(item.details().contains(QStringLiteral("40 × 30")), qPrintable(item.details()));
    QVERIFY2(item.details().contains(QStringLiteral("Modified")), qPrintable(item.details()));
}

void QuickLookTest::imageExifRotation()
{
    // EXIF Orientation 6 means the picture is shown rotated 90 degrees, so the size the view
    // compares against is swapped: a 40x20 file is 20x40 on screen. Reading the stored size here
    // is what made a rotated photo get downscaled for no reason (63dc7fc2).
    QuickLookItem item(QFINDTESTDATA("fixtures/exif-rotate90.jpg"));
    QVERIFY2(!item.imageSize().isEmpty(), "the fixture was not found or not read");
    QCOMPARE(item.imageSize(), QSize(20, 40));
}

void QuickLookTest::imageExifMirrorRotation()
{
    // Orientation 7 mirrors horizontally and rotates 90: the axes are swapped too, and the last
    // two cases of the switch above only looked handled while the enum names were wrong.
    QuickLookItem item(QFINDTESTDATA("fixtures/exif-mirror-rotate90.jpg"));
    QVERIFY2(!item.imageSize().isEmpty(), "the fixture was not found or not read");
    QCOMPARE(item.imageSize(), QSize(20, 40));
}

void QuickLookTest::text()
{
    QuickLookItem item(m_dir.filePath(QStringLiteral("notes.txt")));
    QCOMPARE(item.text(), QString());
    item.load();
    QCOMPARE(item.text(), QStringLiteral("Hello Plasma Fusion\nsecond line €\n"));
    QVERIFY(!item.textTruncated());
}

void QuickLookTest::latin1()
{
    const QString path = write(QStringLiteral("latin1.txt"), "caf\xe9 cr\xe8me\n");
    QuickLookItem item(path);
    QCOMPARE(item.kind(), QStringLiteral("text"));
    item.load();
    QCOMPARE(item.text(), QStringLiteral("café crème\n"));
}

void QuickLookTest::truncated()
{
    QByteArray data;
    const QByteArray line = QByteArray(99, 'x') + '\n';
    while (data.size() <= QuickLookItem::TextLimit + 1000) {
        data += line;
    }
    QuickLookItem item(write(QStringLiteral("big.log"), data));
    QCOMPARE(item.kind(), QStringLiteral("text"));
    item.load();
    QVERIFY(item.textTruncated());
    QVERIFY(item.text().size() <= QuickLookItem::TextLimit);
    QVERIFY(item.text().size() > QuickLookItem::TextLimit - line.size());
    QVERIFY(item.text().endsWith(QLatin1Char('\n')));
}

void QuickLookTest::truncatedOneLine()
{
    // One line longer than the limit (a minified file), the limit inside a two-byte character.
    QByteArray data("a");
    while (data.size() <= QuickLookItem::TextLimit + 100) {
        data += "\xc3\xa9";
    }
    QuickLookItem item(write(QStringLiteral("oneline.json"), data));
    QCOMPARE(item.kind(), QStringLiteral("text"));
    item.load();
    QVERIFY(item.textTruncated());
    QVERIFY2(item.text().startsWith(QStringLiteral("a\u00e9")), qPrintable(item.text().left(8)));
    // Read as UTF-8 up to the last whole character: not as Latin-1 ("\u00c3\u00a9"), no replacement
    // character for the cut one.
    QVERIFY(!item.text().contains(QChar(0xC3)));
    QVERIFY(!item.text().contains(QChar::ReplacementCharacter));
    QVERIFY(item.text().endsWith(QStringLiteral("\u00e9")));
}

void QuickLookTest::bomAndTextDecode()
{
    // UTF-8 BOM stripped cleanly.
    const QByteArray utf8Bom = QByteArray("\xEF\xBB\xBFhello €\n");
    QCOMPARE(detectTextBom(utf8Bom).encoding, TextEncoding::Utf8);
    QCOMPARE(detectTextBom(utf8Bom).bomLength, 3);
    QVERIFY(!looksBinaryBytes(utf8Bom));
    QCOMPARE(decodeTextBytes(utf8Bom), QStringLiteral("hello €\n"));

    // UTF-16 LE and BE BOMs do not trigger binary classification on ASCII high zero bytes.
    const QByteArray utf16Le = makeUtf16LeWithBom(QStringLiteral("A,B\r\n1,2\r\n"));
    QCOMPARE(detectTextBom(utf16Le).encoding, TextEncoding::Utf16LE);
    QVERIFY(!looksBinaryBytes(utf16Le));
    QCOMPARE(decodeTextBytes(utf16Le), QStringLiteral("A,B\r\n1,2\r\n"));

    const QByteArray utf16Be = makeUtf16BeWithBom(QStringLiteral("Hello €"));
    QCOMPARE(detectTextBom(utf16Be).encoding, TextEncoding::Utf16BE);
    QVERIFY(!looksBinaryBytes(utf16Be));
    QCOMPARE(decodeTextBytes(utf16Be), QStringLiteral("Hello €"));

    // Genuine UTF-16 NUL code unit (0x0000) is still treated as binary.
    QByteArray utf16Nul = makeUtf16LeWithBom(QStringLiteral("ab"));
    utf16Nul.append('\0');
    utf16Nul.append('\0');
    QVERIFY(looksBinaryBytes(utf16Nul));

    // UTF-32 LE BOM checked before UTF-16 LE BOM.
    const QByteArray utf32Le(
        "\xFF\xFE\x00\x00"
        "A\x00\x00\x00",
        8);
    QCOMPARE(detectTextBom(utf32Le).encoding, TextEncoding::Utf32LE);
    QVERIFY(!looksBinaryBytes(utf32Le));
    QCOMPARE(decodeTextBytes(utf32Le), QStringLiteral("A"));

    // Stray NUL beyond the first 8 KiB probe window is stripped during decode.
    QByteArray lateNul(BinaryProbeBytes + 16, 'a');
    lateNul[BinaryProbeBytes + 4] = '\0';
    QVERIFY(!looksBinaryBytes(lateNul));
    const QString decoded = decodeTextBytes(lateNul);
    QVERIFY(!decoded.contains(QChar(0)));
    QCOMPARE(decoded.size(), BinaryProbeBytes + 15);

    // Non-regular files (FIFOs) named with .md/.csv/.txt suffixes must never block probes or classification.
    for (const QString &name : {QStringLiteral("pipe.md"), QStringLiteral("pipe.csv"), QStringLiteral("pipe.txt")}) {
        const QString fifoPath = m_dir.filePath(name);
        QCOMPARE(::mkfifo(QFile::encodeName(fifoPath).constData(), 0600), 0);
        QElapsedTimer timer;
        timer.start();
        QuickLookItem fifoItem(fifoPath);
        QCOMPARE(fifoItem.kind(), QStringLiteral("file"));
        QVERIFY(looksBinaryFile(fifoPath));
        QVERIFY(!hasUnicodeTextBomFile(fifoPath));
        QVERIFY(!readAndDecodeTextFile(fifoPath, 1024).ok);
        QVERIFY2(timer.elapsed() < 1000, qPrintable(QStringLiteral("FIFO probe blocked for ") + name));
    }
}

void QuickLookTest::archiveFormatsAndModel()
{
    // Async loading through QuickLookItem for ZIP.
    QuickLookItem zipItem(m_dir.filePath(QStringLiteral("archive.zip")));
    QCOMPARE(zipItem.kind(), QStringLiteral("archive"));
    QVERIFY(zipItem.archiveLoading());
    zipItem.load();
    QTRY_VERIFY_WITH_TIMEOUT(!zipItem.archiveLoading(), 10000);
    QVERIFY2(zipItem.archiveError().isEmpty(), qPrintable(zipItem.archiveError()));
    QCOMPARE(zipItem.archiveFileCount(), 1);
    QCOMPARE(zipItem.archiveDirCount(), 1);
    QCOMPARE(zipItem.archiveTotalSize(), 7);
    QCOMPARE(zipItem.archiveModel()->rowCount(), 2);
    QVERIFY(zipItem.archivePlainText().contains(QStringLiteral("docs/inside.txt")));

    // tar.gz inspection.
    const ArchiveResult tarRes = inspectArchive(m_dir.filePath(QStringLiteral("bundle.tar.gz")));
    QVERIFY2(tarRes.error.isEmpty(), qPrintable(tarRes.error));
    QVERIFY(tarRes.format.contains(QStringLiteral("gzip"), Qt::CaseInsensitive));
    QCOMPARE(tarRes.fileCount, 1);
    QCOMPARE(tarRes.dirCount, 1);
    QCOMPARE(tarRes.totalSize, 14);

    // 7z inspection.
    const ArchiveResult sevenZipRes = inspectArchive(m_dir.filePath(QStringLiteral("bundle.7z")));
    QVERIFY2(sevenZipRes.error.isEmpty(), qPrintable(sevenZipRes.error));
    QCOMPARE(sevenZipRes.fileCount, 1);
    QCOMPARE(sevenZipRes.entries.first().path, QStringLiteral("alpha.txt"));
    QCOMPARE(sevenZipRes.totalSize, 9);
}

void QuickLookTest::archiveSanitization()
{
    // Traversal and absolute paths.
    const SanitizedArchivePath trav = sanitizeArchivePath(QStringLiteral("../../etc/passwd"));
    QCOMPARE(trav.display, QStringLiteral("etc/passwd"));
    QVERIFY(trav.suspicious);

    const SanitizedArchivePath absPath = sanitizeArchivePath(QStringLiteral("/var/secret.key"));
    QCOMPARE(absPath.display, QStringLiteral("var/secret.key"));
    QVERIFY(absPath.suspicious);

    const SanitizedArchivePath winTrav = sanitizeArchivePath(QStringLiteral("C:\\Windows\\..\\evil.exe"));
    QCOMPARE(winTrav.display, QStringLiteral("evil.exe"));
    QVERIFY(winTrav.suspicious);

    // ANSI escape sequences (CSI + OSC) and C0/C1 controls.
    const SanitizedArchivePath ansi = sanitizeArchivePath(QStringLiteral("\x1b[31mred\x1b[0m/\x1b]0;title\x07safe.txt"));
    QCOMPARE(ansi.display, QStringLiteral("red/safe.txt"));
    QVERIFY(ansi.suspicious);

    // Unicode BiDi spoofing controls (RLO, isolates, LRM/RLM).
    const SanitizedArchivePath bidi = sanitizeArchivePath(QStringLiteral("invoice_\u202Egpj.exe\u2066\u200F"));
    QCOMPARE(bidi.display, QStringLiteral("invoice_gpj.exe"));
    QVERIFY(bidi.suspicious);

    // Display length cap (512 chars).
    const SanitizedArchivePath longPath = sanitizeArchivePath(QString(900, QLatin1Char('a')));
    QCOMPARE(longPath.display.size(), MaxArchivePathDisplayLength);
    QVERIFY(longPath.display.endsWith(QChar(0x2026)));

    // Real tar archive with traversal + symlink: never extracted or followed, both sanitized.
    const QString evilTar = m_dir.filePath(QStringLiteral("evil.tar.gz"));
    QVERIFY(writeSyntheticArchive(evilTar,
                                  ARCHIVE_FORMAT_TAR_PAX_RESTRICTED,
                                  ARCHIVE_FILTER_GZIP,
                                  {
                                      {QByteArrayLiteral("../../escape.txt"), QByteArrayLiteral("nope"), AE_IFREG, {}},
                                      {QByteArrayLiteral("link"), {}, AE_IFLNK, QByteArrayLiteral("/etc/passwd")},
                                  }));
    const ArchiveResult res = inspectArchive(evilTar);
    QVERIFY2(res.error.isEmpty(), qPrintable(res.error));
    QCOMPARE(res.entries.size(), 2);
    QCOMPARE(res.entries.at(0).path, QStringLiteral("escape.txt"));
    QVERIFY(res.entries.at(0).suspicious);
    QVERIFY(res.entries.at(1).isSymlink);
    QCOMPARE(res.entries.at(1).symlinkTarget, QStringLiteral("etc/passwd"));
    QVERIFY(res.entries.at(1).suspicious);
    QVERIFY(!QFileInfo::exists(m_dir.filePath(QStringLiteral("escape.txt"))));
}

void QuickLookTest::archiveCapsAndDecompressionBomb()
{
    // Entry count limit.
    QList<SyntheticEntry> many;
    for (int i = 0; i < 30; ++i) {
        many.append({QByteArrayLiteral("file_") + QByteArray::number(i) + QByteArrayLiteral(".txt"), QByteArrayLiteral("x"), AE_IFREG, {}});
    }
    const QString manyZip = m_dir.filePath(QStringLiteral("many.zip"));
    QVERIFY(writeSyntheticArchive(manyZip, ARCHIVE_FORMAT_ZIP, ARCHIVE_FILTER_NONE, many));
    ArchiveLimits entryCap;
    entryCap.maxEntries = 10;
    const ArchiveResult entryLimited = inspectArchive(manyZip, nullptr, entryCap);
    QVERIFY(entryLimited.truncated);
    QCOMPARE(entryLimited.entries.size(), 10);

    // Compressed stream byte cap.
    ArchiveLimits compCap;
    compCap.maxCompressedBytes = 128;
    const ArchiveResult compLimited = inspectArchive(manyZip, nullptr, compCap);
    QVERIFY(compLimited.truncated);

    // Streaming .tar.gz decompression bomb: 8 MiB of highly compressible zeros across two entries,
    // capped at 2 MiB decompressed bytes -> stops immediately with truncated=true.
    const QByteArray zeros(4 * 1024 * 1024, '\0');
    const QString bombTarGz = m_dir.filePath(QStringLiteral("bomb.tar.gz"));
    QVERIFY(writeSyntheticArchive(bombTarGz,
                                  ARCHIVE_FORMAT_TAR_PAX_RESTRICTED,
                                  ARCHIVE_FILTER_GZIP,
                                  {
                                      {QByteArrayLiteral("bomb1.bin"), zeros, AE_IFREG, {}},
                                      {QByteArrayLiteral("bomb2.bin"), zeros, AE_IFREG, {}},
                                  }));
    ArchiveLimits bombCap;
    bombCap.maxDecompressedBytes = 2 * 1024 * 1024;
    const ArchiveResult bombRes = inspectArchive(bombTarGz, nullptr, bombCap);
    QVERIFY(bombRes.truncated);
    QVERIFY(bombRes.error.isEmpty());
    QCOMPARE(bombRes.entries.size(), 1);
    QCOMPARE(bombRes.entries.first().path, QStringLiteral("bomb1.bin"));

    // Multi-entry .tar.gz where each entry fits under the cap individually, exercising the
    // chunked archive_read_data_block decompressed-byte counter across entries.
    const QByteArray oneMiB(1024 * 1024, 'A');
    const QString multiTarGz = m_dir.filePath(QStringLiteral("multi-bomb.tar.gz"));
    QVERIFY(writeSyntheticArchive(multiTarGz,
                                  ARCHIVE_FORMAT_TAR_PAX_RESTRICTED,
                                  ARCHIVE_FILTER_GZIP,
                                  {
                                      {QByteArrayLiteral("p1.bin"), oneMiB, AE_IFREG, {}},
                                      {QByteArrayLiteral("p2.bin"), oneMiB, AE_IFREG, {}},
                                      {QByteArrayLiteral("p3.bin"), oneMiB, AE_IFREG, {}},
                                      {QByteArrayLiteral("p4.bin"), oneMiB, AE_IFREG, {}},
                                  }));
    ArchiveLimits chunkCap;
    chunkCap.maxDecompressedBytes = 2 * 1024 * 1024 + 256 * 1024;
    const ArchiveResult chunkRes = inspectArchive(multiTarGz, nullptr, chunkCap);
    QVERIFY(chunkRes.truncated);
    QVERIFY(chunkRes.error.isEmpty());
    QVERIFY(chunkRes.entries.size() >= 2 && chunkRes.entries.size() <= 3);

    // Corrupt ZIP reports an error cleanly instead of crashing.
    const QString corruptZip = write(QStringLiteral("corrupt.zip"), QByteArray("PK\x03\x04", 4) + QByteArray(60, '\0'));
    QuickLookItem corruptItem(corruptZip);
    QCOMPARE(corruptItem.kind(), QStringLiteral("archive"));
    corruptItem.load();
    QTRY_VERIFY_WITH_TIMEOUT(!corruptItem.archiveLoading(), 10000);
    QVERIFY(!corruptItem.archiveError().isEmpty());

    // Cooperative cancellation & item-switch lifecycle.
    auto cancel = std::make_shared<std::atomic<bool>>(true);
    const ArchiveResult cancelledRes = inspectArchive(manyZip, cancel);
    QVERIFY(cancelledRes.cancelled);

    // Non-regular files (e.g. a FIFO) must be rejected immediately without hanging open()/read().
    const QString fifoPath = m_dir.filePath(QStringLiteral("stall.zip"));
    QCOMPARE(::mkfifo(QFile::encodeName(fifoPath).constData(), 0600), 0);
    QElapsedTimer fifoTimer;
    fifoTimer.start();
    const ArchiveResult fifoRes = inspectArchive(fifoPath);
    QVERIFY2(fifoTimer.elapsed() < 2000, "FIFO archive scan must reject immediately");
    QVERIFY(!fifoRes.error.isEmpty());
    QVERIFY(fifoRes.entries.isEmpty());

    {
        QuickLookSession switchSession;
        QVERIFY(switchSession.setFiles({multiTarGz, m_dir.filePath(QStringLiteral("notes.txt"))}, m_dir.path()));
        switchSession.next();
        QCOMPARE(switchSession.current()->kind(), QStringLiteral("text"));
        switchSession.previous();
        QCOMPARE(switchSession.current()->kind(), QStringLiteral("archive"));
        QTRY_VERIFY_WITH_TIMEOUT(!switchSession.current()->archiveLoading(), 10000);
        QCOMPARE(switchSession.current()->archiveFileCount(), 4);
        // Replacing items while an archive scan is active must not block the GUI thread.
        QElapsedTimer replaceTimer;
        replaceTimer.start();
        QVERIFY(switchSession.setFiles({bombTarGz}, m_dir.path()));
        QVERIFY(switchSession.setFiles({m_dir.filePath(QStringLiteral("notes.txt"))}, m_dir.path()));
        QVERIFY2(replaceTimer.elapsed() < 2000, "Replacing active archive item should return promptly");
    }
}

void QuickLookTest::archiveExcludesOfficeContainers()
{
    const QStringList excluded = {
        QStringLiteral("doc.odt"),
        QStringLiteral("sheet.ods"),
        QStringLiteral("slides.odp"),
        QStringLiteral("doc.docx"),
        QStringLiteral("sheet.xlsx"),
        QStringLiteral("slides.pptx"),
        QStringLiteral("book.epub"),
        QStringLiteral("app.jar"),
        QStringLiteral("app.apk"),
    };
    for (const QString &name : excluded) {
        QVERIFY2(!isSupportedArchiveMime(QStringLiteral("application/zip"), name), qPrintable(name));
    }
    QVERIFY(isSupportedArchiveMime(QStringLiteral("application/zip"), QStringLiteral("real.zip")));
    QVERIFY(isSupportedArchiveMime(QStringLiteral("application/x-compressed-tar"), QStringLiteral("src.tar.gz")));
}

void QuickLookTest::markdownRenderingAndSecurity()
{
    const QString md = QStringLiteral(
        "# Heading 1\n\n"
        "| Col A | Col B |\n"
        "| --- | --- |\n"
        "| 1 | 2 |\n\n"
        "> Quoted note\n\n"
        "```cpp\nint x = 1;\n```\n\n"
        "![Remote chart](https://evil.example/track.png)\n"
        "![ ](../local-secret.png)\n"
        "![](../empty-alt.png)\n"
        "<img src=\"https://evil.example/raw.png\" />\n"
        "<script>alert(1)</script>\n"
        "[Safe HTTPS](https://example.org/docs)\n"
        "[Safe HTTP](http://example.org/page)\n"
        "[Bad File](file:///etc/passwd)\n"
        "[Bad JS](javascript:alert(1))\n"
        "[Bad Data](data:text/html,boom)\n");
    const QString html = renderMarkdownHtml(md);

    // GFM structure rendered.
    QVERIFY(html.contains(QStringLiteral("Heading 1")));
    QVERIFY(html.contains(QStringLiteral("<table"), Qt::CaseInsensitive));
    QVERIFY(html.contains(QStringLiteral("Quoted note")));
    QVERIFY(html.contains(QStringLiteral("int x = 1;")));

    // Zero image elements or active script tags; images replaced with plain placeholders.
    QVERIFY2(!html.contains(QStringLiteral("<img"), Qt::CaseInsensitive), qPrintable(html));
    QVERIFY2(!html.contains(QStringLiteral("<script"), Qt::CaseInsensitive), qPrintable(html));
    QVERIFY(html.contains(QStringLiteral("[Remote chart]")));
    QVERIFY(html.contains(QStringLiteral("[image]")));

    // Only http:// and https:// href attributes survive.
    QVERIFY(html.contains(QStringLiteral("https://example.org/docs")));
    QVERIFY(html.contains(QStringLiteral("http://example.org/page")));
    QVERIFY(!html.contains(QStringLiteral("href=\"file:"), Qt::CaseInsensitive));
    QVERIFY(!html.contains(QStringLiteral("href=\"javascript:"), Qt::CaseInsensitive));
    QVERIFY(!html.contains(QStringLiteral("href=\"data:"), Qt::CaseInsensitive));

    // UTF-8 BOM stripped so first-line heading parses cleanly.
    QuickLookItem bomMd(m_dir.filePath(QStringLiteral("bom-readme.md")));
    QCOMPARE(bomMd.kind(), QStringLiteral("markdown"));
    bomMd.load();
    QVERIFY(!bomMd.text().startsWith(QChar(0xFEFF)));
    QVERIFY(bomMd.text().startsWith(QStringLiteral("# BOM Heading")));
    const QString bomHtml = bomMd.renderMarkdown(Qt::white, Qt::black, Qt::cyan, Qt::darkGray);
    QVERIFY(bomHtml.contains(QStringLiteral("<h1"), Qt::CaseInsensitive));
}

void QuickLookTest::markdownTruncation()
{
    QByteArray bigMd("# Large doc\n\n");
    const QByteArray para("Lorem ipsum dolor sit amet, consectetur adipiscing elit.\n\n");
    while (bigMd.size() <= MarkdownLimit + 2048) {
        bigMd += para;
    }
    QuickLookItem item(write(QStringLiteral("huge.md"), bigMd));
    QCOMPARE(item.kind(), QStringLiteral("markdown"));
    item.load();
    QVERIFY(item.textTruncated());
    QVERIFY(item.text().size() <= MarkdownLimit);
}

void QuickLookTest::offlineNetworkManager()
{
    OfflineNetworkAccessManagerFactory factory;
    QObject parent;
    QNetworkAccessManager *nam = factory.create(&parent);
    QVERIFY(nam != nullptr);

    const QList<QUrl> urls = {
        QUrl(QStringLiteral("https://example.invalid/pixel.png")),
        QUrl(QStringLiteral("http://127.0.0.1:9/probe")),
        QUrl(QStringLiteral("file:///etc/passwd")),
    };
    for (const QUrl &url : urls) {
        QNetworkReply *reply = nam->get(QNetworkRequest(url));
        QVERIFY(reply != nullptr);
        QSignalSpy finishedSpy(reply, &QNetworkReply::finished);
        QVERIFY(finishedSpy.wait(5000));
        QCOMPARE(reply->error(), QNetworkReply::ContentAccessDenied);
        QVERIFY(reply->readAll().isEmpty());
        reply->deleteLater();
    }
}

void QuickLookTest::csvAndTsvParsing()
{
    // RFC 4180 multiline quoted field, escaped quotes, embedded delimiter, trailing newline.
    const QString rfc = QStringLiteral(
        "Name,Quote,Amount\r\n"
        "\"Alice\",\"She said \"\"hi\"\",\r\nthen left\",42\r\n"
        "\"Bob\",\"plain\",7\r\n");
    const CsvData parsed = parseCsv(rfc);
    QCOMPARE(parsed.delimiter, QLatin1Char(','));
    QCOMPARE(parsed.columnCount, 3);
    QCOMPARE(parsed.headers, (QStringList{QStringLiteral("Name"), QStringLiteral("Quote"), QStringLiteral("Amount")}));
    QCOMPARE(parsed.rows.size(), 2);
    QCOMPARE(parsed.rows.at(0).at(1), QStringLiteral("She said \"hi\",\nthen left"));
    QCOMPARE(parsed.rows.at(1).at(0), QStringLiteral("Bob"));
    QVERIFY(!parsed.truncated);

    // Semicolon auto-detection (European decimals with commas).
    const QString semi = QStringLiteral("Item;Price;Total\nApple;1,50;3,00\nPear;2,25;4,50\n");
    QCOMPARE(detectCsvDelimiter(semi), QLatin1Char(';'));
    const CsvData semiData = parseCsv(semi);
    QCOMPARE(semiData.columnCount, 3);
    QCOMPARE(semiData.rows.at(0).at(1), QStringLiteral("1,50"));

    // Pipe auto-detection.
    QCOMPARE(detectCsvDelimiter(QStringLiteral("a|b|c\n1|2|3\n")), QLatin1Char('|'));

    // Single-column fallback to comma.
    QCOMPARE(detectCsvDelimiter(QStringLiteral("OnlyCol\nval1\nval2\n")), QLatin1Char(','));

    // Bare CR line endings + ragged rows padded cleanly.
    const CsvData ragged = parseCsv(QStringLiteral("a,b\r1\r2,3,4"));
    QCOMPARE(ragged.columnCount, 3);
    QCOMPARE(ragged.headers, (QStringList{QStringLiteral("a"), QStringLiteral("b"), QString()}));
    QCOMPARE(ragged.rows.size(), 2);
    QCOMPARE(ragged.rows.at(0), (QStringList{QStringLiteral("1"), QString(), QString()}));
    QCOMPARE(ragged.rows.at(1), (QStringList{QStringLiteral("2"), QStringLiteral("3"), QStringLiteral("4")}));

    // Unclosed quote at EOF terminates cleanly without hanging.
    const CsvData unclosed = parseCsv(QStringLiteral("h1,h2\n\"unterminated,still in cell"));
    QCOMPARE(unclosed.rows.size(), 1);
    QCOMPARE(unclosed.rows.at(0).at(0), QStringLiteral("unterminated,still in cell"));

    // TSV fixes '\t' even when fields contain commas and semicolons.
    const QString tsvPath = write(QStringLiteral("commas.tsv"), "A\tB\n1,2;3\t4,5;6\n");
    QuickLookItem tsvItem(tsvPath);
    QCOMPARE(tsvItem.kind(), QStringLiteral("csv"));
    tsvItem.load();
    QCOMPARE(tsvItem.csvColumnCount(), 2);
    QCOMPARE(tsvItem.csvRowCount(), 1);
    QCOMPARE(tsvItem.csvDelimiterName(), QStringLiteral("Tab"));

    // Copying single-column tables with empty final rows or empty headers preserves row/column count on round-trip.
    CsvTableModel emptyRowModel;
    emptyRowModel.setCsvData(parseCsv(QStringLiteral("h\n\"\""), QLatin1Char('\t')));
    QCOMPARE(emptyRowModel.columnCountValue(), 1);
    QCOMPARE(emptyRowModel.rowCount(), 1);
    const QString copiedEmptyRow = emptyRowModel.plainText();
    QCOMPARE(copiedEmptyRow, QStringLiteral("h\n\"\""));
    const CsvData reparsedEmptyRow = parseCsv(copiedEmptyRow, QLatin1Char('\t'));
    QCOMPARE(reparsedEmptyRow.columnCount, 1);
    QCOMPARE(reparsedEmptyRow.headers, (QStringList{QStringLiteral("h")}));
    QCOMPARE(reparsedEmptyRow.rows.size(), 1);
    QCOMPARE(reparsedEmptyRow.rows.at(0), (QStringList{QString()}));

    CsvTableModel emptyHeaderModel;
    emptyHeaderModel.setCsvData(parseCsv(QStringLiteral("\"\""), QLatin1Char('\t')));
    QCOMPARE(emptyHeaderModel.columnCountValue(), 1);
    QCOMPARE(emptyHeaderModel.rowCount(), 0);
    const QString copiedEmptyHeader = emptyHeaderModel.plainText();
    QCOMPARE(copiedEmptyHeader, QStringLiteral("\"\""));
    const CsvData reparsedEmptyHeader = parseCsv(copiedEmptyHeader, QLatin1Char('\t'));
    QCOMPARE(reparsedEmptyHeader.columnCount, 1);
    QCOMPARE(reparsedEmptyHeader.headers, (QStringList{QString()}));
    QCOMPARE(reparsedEmptyHeader.rows.size(), 0);
}

void QuickLookTest::csvCapsAndEncoding()
{
    // Excel UTF-16 LE BOM semicolon CSV.
    QuickLookItem excel(m_dir.filePath(QStringLiteral("excel-utf16.csv")));
    QCOMPARE(excel.kind(), QStringLiteral("csv"));
    excel.load();
    QCOMPARE(excel.csvHeaders(), (QStringList{QStringLiteral("City"), QStringLiteral("Temp")}));
    QCOMPARE(excel.csvRowCount(), 1);
    QCOMPARE(excel.csvDelimiterName(), QStringLiteral("Semicolon"));
    QVERIFY(excel.csvPlainText().contains(QStringLiteral("Montréal")));

    // Row, column, and cell caps + width clamping.
    CsvLimits tight;
    tight.maxRows = 5;
    tight.maxColumns = 3;
    tight.maxCellChars = 8;
    QString manyRows = QStringLiteral("c1,c2,c3,c4\n");
    for (int i = 0; i < 10; ++i) {
        manyRows += QStringLiteral("0123456789abcdef,b,c,d\n");
    }
    const CsvData capped = parseCsv(manyRows, QLatin1Char(','), false, tight);
    QVERIFY(capped.truncated);
    QCOMPARE(capped.columnCount, 3);
    QCOMPARE(capped.rows.size(), 5);
    QCOMPARE(capped.rows.first().first(), QStringLiteral("01234567"));
    for (const int w : capped.columnWidths) {
        QVERIFY(w >= MinCsvColumnWidth && w <= MaxCsvColumnWidth);
    }
}

void QuickLookTest::thumbnails()
{
    const int before = Thumbnails::count();
    QuickLookSession session;
    QVERIFY(session.setFiles({m_dir.filePath(QStringLiteral("notes.txt"))}, m_dir.path()));
    QuickLookItem *item = session.current();
    // A text file has a viewer of its own: no thumbnail is asked for.
    QVERIFY(item->thumbnailDone());
    QVERIFY(item->thumbnail().isEmpty());
    // Its viewer could not load: the file view asks for KIO's thumbnail.
    item->requestThumbnail();
    QVERIFY(!item->thumbnailDone());
    QTRY_VERIFY_WITH_TIMEOUT(item->thumbnailDone(), 30000);
    if (item->thumbnail().isEmpty()) {
        QSKIP("no KIO thumbnailer for text files (kio-extras)");
    }
    QCOMPARE(Thumbnails::count(), before + 1);
    // Asked once only.
    item->requestThumbnail();
    QVERIFY(item->thumbnailDone());
    // Another selection: the old item's thumbnail goes with it.
    QVERIFY(session.setFiles({m_dir.filePath(QStringLiteral("script.py"))}, m_dir.path()));
    QCOMPARE(Thumbnails::count(), before);
}

void QuickLookTest::hiDpiThumbnail()
{
    QImage bigThumb(768, 1024, QImage::Format_RGB32);
    bigThumb.fill(QColor(200, 60, 60));
    QByteArray pngBytes;
    {
        QBuffer buf(&pngBytes);
        QVERIFY(buf.open(QIODevice::WriteOnly));
        QVERIFY(bigThumb.save(&buf, "PNG"));
    }
    const QString odtPath = m_dir.filePath(QStringLiteral("hidpi-test.odt"));
    QVERIFY(writeSyntheticArchive(odtPath,
                                  ARCHIVE_FORMAT_ZIP,
                                  ARCHIVE_FILTER_NONE,
                                  {
                                      {QByteArrayLiteral("mimetype"), QByteArrayLiteral("application/vnd.oasis.opendocument.text"), AE_IFREG, {}},
                                      {QByteArrayLiteral("Thumbnails/thumbnail.png"), pngBytes, AE_IFREG, {}},
                                      {QByteArrayLiteral("content.xml"),
                                       QByteArrayLiteral("<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\"/>"),
                                       AE_IFREG,
                                       {}},
                                      {QByteArrayLiteral("META-INF/manifest.xml"),
                                       QByteArrayLiteral("<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"/>"),
                                       AE_IFREG,
                                       {}},
                                  }));

    QuickLookItem item(odtPath);
    QCOMPARE(item.kind(), QStringLiteral("file"));
    item.setThumbnailDevicePixelRatio(2.0);
    QCOMPARE(item.thumbnailDevicePixelRatio(), 2.0);
    item.load();
    QTRY_VERIFY_WITH_TIMEOUT(item.thumbnailDone(), 30000);
    if (item.thumbnail().isEmpty()) {
        QSKIP("no KIO thumbnailer for OpenDocument files (kio-extras)");
    }
    QVERIFY2(item.thumbnailPixelSize().height() > 512,
             qPrintable(QStringLiteral("Expected HiDPI 2.0x KIO thumbnail height > 512, got %1x%2")
                            .arg(item.thumbnailPixelSize().width())
                            .arg(item.thumbnailPixelSize().height())));
    const QString id = item.thumbnail().path().section(QLatin1Char('/'), -1);
    const QImage stored = Thumbnails::get(id);
    QVERIFY(!stored.isNull());
    QCOMPARE(stored.devicePixelRatio(), 2.0);
}

void QuickLookTest::folder()
{
    QuickLookItem item(m_dir.filePath(QStringLiteral("folder")));
    QSignalSpy changed(&item, &QuickLookItem::detailsChanged);
    item.load();
    QVERIFY2(item.details().contains(QStringLiteral("3 items")), qPrintable(item.details()));
    // KIO adds the size of everything below: 2 + 3 + 4 bytes.
    QTRY_VERIFY_WITH_TIMEOUT(item.details().contains(QStringLiteral("in all")), 10000);
    QVERIFY2(item.details().contains(QStringLiteral("9 B in all")), qPrintable(item.details()));
}

void QuickLookTest::missing()
{
    QuickLookItem item(m_dir.filePath(QStringLiteral("gone.txt")));
    QCOMPARE(item.kind(), QStringLiteral("missing"));
    QVERIFY2(item.details().contains(QStringLiteral("no longer there")), qPrintable(item.details()));
}

void QuickLookTest::session()
{
    QuickLookSession session;
    QSignalSpy current(&session, &QuickLookSession::currentChanged);
    const QStringList two{m_dir.filePath(QStringLiteral("picture.png")), m_dir.filePath(QStringLiteral("notes.txt"))};
    QVERIFY(session.setFiles(two, m_dir.path()));
    QCOMPARE(session.count(), 2);
    QCOMPARE(session.index(), 0);
    QCOMPARE(session.current()->name(), QStringLiteral("picture.png"));
    // Space again on the same selection: the caller closes the preview.
    QVERIFY(!session.setFiles(two, m_dir.path()));
    session.next();
    QCOMPARE(session.index(), 1);
    // The text is read when the file is shown.
    QCOMPARE(session.current()->text(), QStringLiteral("Hello Plasma Fusion\nsecond line €\n"));
    session.next();
    QCOMPARE(session.index(), 0);
    session.previous();
    QCOMPARE(session.index(), 1);
    // Another selection: shown from its first file.
    QVERIFY(session.setFiles({m_dir.filePath(QStringLiteral("script.py"))}, m_dir.path()));
    QCOMPARE(session.count(), 1);
    QCOMPARE(session.index(), 0);
    session.next();
    QCOMPARE(session.index(), 0);
    QVERIFY(current.count() >= 5);
}

void QuickLookTest::relativeAndRemote()
{
    QuickLookSession session;
    QVERIFY(session.setFiles({QStringLiteral("notes.txt"),
                              QUrl::fromLocalFile(m_dir.filePath(QStringLiteral("script.py"))).toString(),
                              QStringLiteral("https://example.org/remote.txt")},
                             m_dir.path()));
    QCOMPARE(session.paths(), (QStringList{m_dir.filePath(QStringLiteral("notes.txt")), m_dir.filePath(QStringLiteral("script.py"))}));
    // Remote files only: nothing changes.
    QVERIFY(session.setFiles({QStringLiteral("sftp://host/file.txt")}, m_dir.path()));
    QCOMPARE(session.count(), 2);
}

QTEST_MAIN(QuickLookTest)
#include "quicklooktest.moc"
