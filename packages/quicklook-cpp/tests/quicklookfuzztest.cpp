// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

// Seeded adversarial fuzz test for Quick Look's untrusted-input parsers (BOM text decoder,
// libarchive reader + path sanitizer, Markdown HTML renderer, RFC 4180 CSV/TSV parser).
// Honors PF_FUZZ_SEED (default 1) and PF_FUZZ_COUNT (default 200) like pfdeco-fuzz and kcmctl-fuzz.

#include "archivelist.h"
#include "csv.h"
#include "markdown.h"
#include "textdecode.h"

#include <QFile>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QTest>

#include <algorithm>
#include <array>
#include <cstdint>
#include <random>

namespace
{
quint64 envUint(const char *name, quint64 fallback)
{
    bool ok = false;
    const quint64 val = qEnvironmentVariable(name).toULongLong(&ok);
    return ok ? val : fallback;
}

bool hasForbiddenPathChar(const QString &s)
{
    for (const QChar ch : s) {
        const char16_t u = ch.unicode();
        if (u < 0x0020 || u == 0x007F || (u >= 0x0080 && u <= 0x009F)) {
            return true;
        }
        if (u == 0x061C || u == 0x200E || u == 0x200F || (u >= 0x202A && u <= 0x202E) || (u >= 0x2066 && u <= 0x2069)) {
            return true;
        }
    }
    return false;
}

QByteArray randomBytes(std::mt19937_64 &rng, int minLen, int maxLen)
{
    std::uniform_int_distribution<int> lenDist(minLen, maxLen);
    std::uniform_int_distribution<int> byteDist(0, 255);
    const int len = lenDist(rng);
    QByteArray out(len, Qt::Uninitialized);
    for (int i = 0; i < len; ++i) {
        out[i] = static_cast<char>(byteDist(rng));
    }
    return out;
}

QString randomPathLike(std::mt19937_64 &rng)
{
    static const QStringList tokens = {
        QStringLiteral("/"),
        QStringLiteral("\\"),
        QStringLiteral(".."),
        QStringLiteral("."),
        QStringLiteral("dir"),
        QStringLiteral("file.txt"),
        QStringLiteral("C:"),
        QStringLiteral("\x1b[31m"),
        QStringLiteral("\x1b[2J"),
        QStringLiteral("\x1b]0;spoof\x07"),
        QStringLiteral("\u009B1m"),
        QStringLiteral("\u202E"),
        QStringLiteral("\u2066"),
        QStringLiteral("\u200F"),
        QString(1, QChar(0)),
        QString(1, QChar(0x07)),
        QString(1, QChar(0x7F)),
        QString(64, QLatin1Char('x')),
    };
    std::uniform_int_distribution<int> countDist(1, 24);
    std::uniform_int_distribution<qsizetype> tokDist(0, tokens.size() - 1);
    QString out;
    const int parts = countDist(rng);
    for (int i = 0; i < parts; ++i) {
        out += tokens.at(tokDist(rng));
    }
    return out;
}

QString randomMarkdown(std::mt19937_64 &rng)
{
    static const QStringList pieces = {
        QStringLiteral("# Heading\n"),
        QStringLiteral("## Sub\n"),
        QStringLiteral("| a | b |\n|---|---|\n| 1 | 2 |\n"),
        QStringLiteral("> quote\n"),
        QStringLiteral("```\ncode\n```\n"),
        QStringLiteral("![alt](https://evil.invalid/x.png)\n"),
        QStringLiteral("![](file:///etc/passwd)\n"),
        QStringLiteral("![bad\u202E](../../secret.jpg)\n"),
        QStringLiteral("<img src=\"https://evil.invalid/raw.png\">\n"),
        QStringLiteral("<script>alert(1)</script>\n"),
        QStringLiteral("[ok](https://example.org/a)\n"),
        QStringLiteral("[bad](javascript:alert(1))\n"),
        QStringLiteral("[local](file:///etc/shadow)\n"),
        QStringLiteral("[data](data:text/html,hi)\n"),
        QStringLiteral("*em* **strong** `code` "),
        QStringLiteral("[![nested](https://evil.invalid/b.png)](javascript:void(0))\n"),
    };
    std::uniform_int_distribution<int> countDist(1, 18);
    std::uniform_int_distribution<qsizetype> pieceDist(0, pieces.size() - 1);
    QString out;
    const int parts = countDist(rng);
    for (int i = 0; i < parts; ++i) {
        out += pieces.at(pieceDist(rng));
    }
    return out;
}

QString randomCsv(std::mt19937_64 &rng)
{
    static const QStringList atoms = {
        QStringLiteral(","),
        QStringLiteral(";"),
        QStringLiteral("\t"),
        QStringLiteral("|"),
        QStringLiteral("\""),
        QStringLiteral("\"\""),
        QStringLiteral("\n"),
        QStringLiteral("\r\n"),
        QStringLiteral("\r"),
        QStringLiteral("val"),
        QStringLiteral("1,50"),
        QStringLiteral("hello world"),
        QString(120, QLatin1Char('z')),
    };
    std::uniform_int_distribution<int> countDist(0, 80);
    std::uniform_int_distribution<qsizetype> atomDist(0, atoms.size() - 1);
    QString out;
    const int parts = countDist(rng);
    for (int i = 0; i < parts; ++i) {
        out += atoms.at(atomDist(rng));
    }
    return out;
}
}

class QuickLookFuzzTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void fuzzParsers();
};

void QuickLookFuzzTest::fuzzParsers()
{
    const quint64 seed = envUint("PF_FUZZ_SEED", 1);
    const int rounds = static_cast<int>(std::clamp<quint64>(envUint("PF_FUZZ_COUNT", 200), 1, 100000));
    std::mt19937_64 rng(seed);

    QTemporaryDir tempDir;
    QVERIFY(tempDir.isValid());

    static const std::array<QByteArray, 6> boms = {
        QByteArray(),
        QByteArray("\xEF\xBB\xBF", 3),
        QByteArray("\xFF\xFE", 2),
        QByteArray("\xFE\xFF", 2),
        QByteArray("\xFF\xFE\x00\x00", 4),
        QByteArray("\x00\x00\xFE\xFF", 4),
    };
    static const std::array<QByteArray, 5> archiveMagics = {
        QByteArray("PK\x03\x04", 4),
        QByteArray("7z\xBC\xAF\x27\x1C", 6),
        QByteArray("\x1F\x8B\x08\x00", 4),
        QByteArray("!<arch>\n", 8),
        QByteArray(),
    };
    const QRegularExpression hrefRe(QStringLiteral("href\\s*=\\s*\"([^\"]*)\""), QRegularExpression::CaseInsensitiveOption);

    ArchiveLimits fuzzArchiveLimits;
    fuzzArchiveLimits.maxEntries = 64;
    fuzzArchiveLimits.maxCompressedBytes = 64 * 1024;
    fuzzArchiveLimits.maxDecompressedBytes = 256 * 1024;

    CsvLimits fuzzCsvLimits;
    fuzzCsvLimits.maxRows = 64;
    fuzzCsvLimits.maxColumns = 16;
    fuzzCsvLimits.maxCellChars = 64;

    for (int round = 0; round < rounds; ++round) {
        // 1. BOM text decoder fuzzing.
        const QByteArray &bom = boms[rng() % boms.size()];
        const QByteArray raw = bom + randomBytes(rng, 0, 512);
        (void)detectTextBom(raw);
        (void)looksBinaryBytes(raw);
        const QString decoded = decodeTextBytes(raw, (round % 2) == 1, true);
        QVERIFY2(!decoded.contains(QChar(0)), qPrintable(QStringLiteral("NUL survived decode at round %1").arg(round)));

        // 2. Archive path sanitizer fuzzing.
        const SanitizedArchivePath sanitized = sanitizeArchivePath(randomPathLike(rng));
        QVERIFY(sanitized.display.size() <= MaxArchivePathDisplayLength);
        QVERIFY(!sanitized.display.startsWith(QLatin1Char('/')));
        QVERIFY(!sanitized.display.startsWith(QLatin1Char('\\')));
        QVERIFY(!sanitized.display.split(QLatin1Char('/')).contains(QStringLiteral("..")));
        QVERIFY(!hasForbiddenPathChar(sanitized.display));

        // 3. Adversarial raw bytes into libarchive reader.
        const QByteArray &magic = archiveMagics[rng() % archiveMagics.size()];
        const QString fuzzArcPath = tempDir.filePath(QStringLiteral("fuzz.bin"));
        {
            QFile f(fuzzArcPath);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
            f.write(magic + randomBytes(rng, 0, 1024));
        }
        const ArchiveResult arc = inspectArchive(fuzzArcPath, nullptr, fuzzArchiveLimits);
        QVERIFY(arc.entries.size() <= fuzzArchiveLimits.maxEntries);
        QVERIFY(arc.totalSize >= 0);
        for (const ArchiveEntry &e : arc.entries) {
            QVERIFY(e.size >= 0);
            QVERIFY(e.path.size() <= MaxArchivePathDisplayLength);
            QVERIFY(!hasForbiddenPathChar(e.path));
            QVERIFY(!e.path.split(QLatin1Char('/')).contains(QStringLiteral("..")));
            QVERIFY(!hasForbiddenPathChar(e.symlinkTarget));
        }

        // 4. Markdown renderer security invariants.
        const QString html = renderMarkdownHtml(randomMarkdown(rng));
        QVERIFY2(!html.contains(QStringLiteral("<img"), Qt::CaseInsensitive), qPrintable(QStringLiteral("img tag survived at round %1").arg(round)));
        QVERIFY2(!html.contains(QStringLiteral("<script"), Qt::CaseInsensitive), qPrintable(QStringLiteral("script tag survived at round %1").arg(round)));
        auto it = hrefRe.globalMatch(html);
        while (it.hasNext()) {
            const QString href = it.next().captured(1);
            QVERIFY2(isAllowedMarkdownHref(href), qPrintable(QStringLiteral("disallowed href '%1' at round %2").arg(href).arg(round)));
        }

        // 5. CSV/TSV parser invariants.
        const CsvData csv = parseCsv(randomCsv(rng), std::nullopt, false, fuzzCsvLimits);
        QVERIFY(csv.rows.size() <= fuzzCsvLimits.maxRows);
        QVERIFY(csv.columnCount <= fuzzCsvLimits.maxColumns);
        QCOMPARE(csv.headers.size(), csv.columnCount);
        QCOMPARE(csv.columnWidths.size(), csv.columnCount);
        for (const int width : csv.columnWidths) {
            QVERIFY(width >= MinCsvColumnWidth && width <= MaxCsvColumnWidth);
        }
        for (const QString &h : csv.headers) {
            QVERIFY(h.size() <= fuzzCsvLimits.maxCellChars);
        }
        for (const QStringList &row : csv.rows) {
            QCOMPARE(row.size(), csv.columnCount);
            for (const QString &cell : row) {
                QVERIFY(cell.size() <= fuzzCsvLimits.maxCellChars);
            }
        }
    }

    qInfo("quicklook-fuzz: seed %llu, %d rounds passed (repeat with PF_FUZZ_SEED=%llu PF_FUZZ_COUNT=%d)",
          static_cast<unsigned long long>(seed),
          rounds,
          static_cast<unsigned long long>(seed),
          rounds);
}

QTEST_MAIN(QuickLookFuzzTest)
#include "quicklookfuzztest.moc"
