// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "csv.h"

#include <KLocalizedString>

#include <QHash>

#include <algorithm>
#include <array>
#include <limits>
#include <utility>

namespace
{
struct ParsedRecords {
    QList<QStringList> records;
    bool truncated = false;
};

void appendBounded(QString &cell, QChar ch, qsizetype maxChars, bool &truncated)
{
    if (cell.size() < maxChars) {
        cell.append(ch);
    } else {
        truncated = true;
    }
}

void fixTrailingSurrogate(QString &cell)
{
    if (!cell.isEmpty() && cell.back().isHighSurrogate()) {
        cell.chop(1);
    }
}

ParsedRecords parseRecords(const QString &text, QChar delimiter, int maxRecords, int maxColumns, qsizetype maxCellChars)
{
    ParsedRecords out;
    const qsizetype n = text.size();
    if (n == 0) {
        return out;
    }

    const int recordLimit = std::max(0, maxRecords);
    const int colLimit = std::max(1, maxColumns);
    const qsizetype cellLimit = std::max<qsizetype>(1, maxCellChars);

    qsizetype i = 0;
    while (i < n) {
        if (out.records.size() >= recordLimit) {
            out.truncated = true;
            break;
        }

        QStringList fields;
        while (true) {
            QString cell;
            if (i < n && text.at(i) == QLatin1Char('"')) {
                ++i; // consume opening quote
                while (i < n) {
                    const QChar ch = text.at(i);
                    if (ch == QLatin1Char('"')) {
                        if (i + 1 < n && text.at(i + 1) == QLatin1Char('"')) {
                            appendBounded(cell, QLatin1Char('"'), cellLimit, out.truncated);
                            i += 2;
                        } else {
                            ++i; // consume closing quote
                            break;
                        }
                    } else if (ch == QLatin1Char('\r')) {
                        if (i + 1 < n && text.at(i + 1) == QLatin1Char('\n')) {
                            ++i;
                        }
                        appendBounded(cell, QLatin1Char('\n'), cellLimit, out.truncated);
                        ++i;
                    } else {
                        appendBounded(cell, ch, cellLimit, out.truncated);
                        ++i;
                    }
                }
                // Consume any malformed trailing characters after a closing quote up to delimiter/EOL.
                while (i < n && text.at(i) != delimiter && text.at(i) != QLatin1Char('\n') && text.at(i) != QLatin1Char('\r')) {
                    appendBounded(cell, text.at(i), cellLimit, out.truncated);
                    ++i;
                }
            } else {
                while (i < n && text.at(i) != delimiter && text.at(i) != QLatin1Char('\n') && text.at(i) != QLatin1Char('\r')) {
                    appendBounded(cell, text.at(i), cellLimit, out.truncated);
                    ++i;
                }
            }

            fixTrailingSurrogate(cell);
            if (fields.size() < colLimit) {
                fields.append(std::move(cell));
            } else {
                out.truncated = true;
            }

            if (i < n && text.at(i) == delimiter) {
                ++i;
                continue;
            }
            if (i < n && text.at(i) == QLatin1Char('\r')) {
                if (i + 1 < n && text.at(i + 1) == QLatin1Char('\n')) {
                    i += 2;
                } else {
                    ++i;
                }
                break;
            }
            if (i < n && text.at(i) == QLatin1Char('\n')) {
                ++i;
                break;
            }
            break;
        }
        out.records.append(std::move(fields));
    }

    return out;
}

qsizetype firstLineLength(const QString &cell)
{
    const qsizetype nl = cell.indexOf(QLatin1Char('\n'));
    return nl >= 0 ? nl : cell.size();
}

QString formatCsvField(const QString &field, QChar delimiter)
{
    bool needsQuotes = false;
    for (const QChar ch : field) {
        if (ch == delimiter || ch == QLatin1Char('"') || ch == QLatin1Char('\n') || ch == QLatin1Char('\r')) {
            needsQuotes = true;
            break;
        }
    }
    if (!needsQuotes) {
        return field;
    }
    QString escaped = field;
    escaped.replace(QLatin1Char('"'), QStringLiteral("\"\""));
    return QLatin1Char('"') + escaped + QLatin1Char('"');
}

QString formatCsvRecord(const QStringList &fields, QChar delimiter)
{
    if (fields.size() == 1 && fields.first().isEmpty()) {
        return QStringLiteral("\"\"");
    }
    QStringList formatted;
    formatted.reserve(fields.size());
    for (const QString &field : fields) {
        formatted.append(formatCsvField(field, delimiter));
    }
    return formatted.join(delimiter);
}

QString displayCellText(const QString &cell)
{
    if (!cell.contains(QLatin1Char('\n'))) {
        return cell;
    }
    QString singleLine = cell;
    singleLine.replace(QLatin1Char('\n'), QStringLiteral(" ↵ "));
    return singleLine;
}
}

QChar detectCsvDelimiter(const QString &text)
{
    static constexpr std::array<char16_t, 4> Candidates = {',', ';', '\t', '|'};
    constexpr int ProbeRecords = 20;

    QChar best = QLatin1Char(',');
    int bestTier = 0;
    int bestRatio = 0;
    int bestFreq = 0;

    for (const char16_t rawCandidate : Candidates) {
        const QChar candidate(rawCandidate);
        const ParsedRecords sample = parseRecords(text, candidate, ProbeRecords, MaxCsvColumns, 256);

        QList<int> counts;
        counts.reserve(sample.records.size());
        for (const QStringList &rec : sample.records) {
            if (rec.size() == 1 && rec.first().trimmed().isEmpty()) {
                continue;
            }
            counts.append(static_cast<int>(rec.size()));
        }
        if (counts.isEmpty()) {
            continue;
        }

        QHash<int, int> freq;
        int minCount = counts.first();
        int maxCount = counts.first();
        for (const int c : std::as_const(counts)) {
            minCount = std::min(minCount, c);
            maxCount = std::max(maxCount, c);
            if (c > 1) {
                freq[c] = freq.value(c, 0) + 1;
            }
        }
        if (freq.isEmpty()) {
            continue;
        }

        int modeCount = 0;
        int modeFreq = 0;
        for (auto it = freq.cbegin(); it != freq.cend(); ++it) {
            if (it.value() > modeFreq || (it.value() == modeFreq && it.key() > modeCount)) {
                modeCount = it.key();
                modeFreq = it.value();
            }
        }

        int tier = 1;
        if (minCount == maxCount && minCount > 1) {
            tier = counts.size() >= 2 ? 3 : 2;
        } else if (counts.first() == modeCount && modeCount > 1) {
            tier = 2;
        }
        const int ratio = static_cast<int>((static_cast<qint64>(modeFreq) * 1000) / counts.size());

        if (tier > bestTier || (tier == bestTier && ratio > bestRatio) || (tier == bestTier && ratio == bestRatio && modeFreq > bestFreq)) {
            best = candidate;
            bestTier = tier;
            bestRatio = ratio;
            bestFreq = modeFreq;
        }
    }

    return best;
}

QString csvDelimiterDisplayName(QChar delimiter)
{
    switch (delimiter.unicode()) {
    case ';':
        return i18nc("@info CSV delimiter", "Semicolon");
    case '\t':
        return i18nc("@info CSV delimiter", "Tab");
    case '|':
        return i18nc("@info CSV delimiter", "Pipe");
    case ',':
    default:
        return i18nc("@info CSV delimiter", "Comma");
    }
}

CsvData parseCsv(const QString &text, std::optional<QChar> forcedDelimiter, bool byteTruncated, const CsvLimits &limits)
{
    CsvData out;
    out.delimiter = forcedDelimiter.value_or(detectCsvDelimiter(text));
    out.delimiterName = csvDelimiterDisplayName(out.delimiter);
    out.truncated = byteTruncated;

    const int maxDataRows = std::max(0, limits.maxRows);
    const int maxColumns = std::max(1, limits.maxColumns);
    const qsizetype maxCellChars = std::max<qsizetype>(1, limits.maxCellChars);

    // Header row plus up to maxDataRows data rows.
    const int maxRecords = maxDataRows < std::numeric_limits<int>::max() ? maxDataRows + 1 : maxDataRows;
    ParsedRecords parsed = parseRecords(text, out.delimiter, maxRecords, maxColumns, maxCellChars);
    out.truncated = out.truncated || parsed.truncated;

    if (parsed.records.isEmpty()) {
        return out;
    }

    int colCount = 0;
    for (const QStringList &rec : std::as_const(parsed.records)) {
        colCount = std::max(colCount, static_cast<int>(rec.size()));
    }
    colCount = std::min(colCount, maxColumns);
    out.columnCount = colCount;

    out.headers = std::move(parsed.records.first());
    while (out.headers.size() < colCount) {
        out.headers.append(QString());
    }

    out.rows.reserve(std::max<qsizetype>(0, parsed.records.size() - 1));
    for (qsizetype r = 1; r < parsed.records.size(); ++r) {
        QStringList row = std::move(parsed.records[r]);
        while (row.size() < colCount) {
            row.append(QString());
        }
        out.rows.append(std::move(row));
    }

    out.columnWidths.resize(colCount);
    const qsizetype sampleRows = std::min<qsizetype>(out.rows.size(), 200);
    for (int col = 0; col < colCount; ++col) {
        qsizetype maxLen = firstLineLength(out.headers.at(col));
        for (qsizetype r = 0; r < sampleRows; ++r) {
            maxLen = std::max(maxLen, firstLineLength(out.rows.at(r).at(col)));
            if (maxLen >= 40) {
                break;
            }
        }
        const int px = static_cast<int>(std::min<qsizetype>(maxLen, 40)) * 8 + 24;
        out.columnWidths[col] = std::clamp(px, MinCsvColumnWidth, MaxCsvColumnWidth);
    }

    return out;
}

CsvTableModel::CsvTableModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int CsvTableModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : static_cast<int>(m_data.rows.size());
}

QVariant CsvTableModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_data.rows.size()) {
        return {};
    }
    const QStringList &row = m_data.rows.at(index.row());
    switch (role) {
    case Qt::DisplayRole:
    case CellsRole:
        return row;
    case DisplayCellsRole: {
        QStringList display;
        display.reserve(row.size());
        for (const QString &cell : row) {
            display.append(displayCellText(cell));
        }
        return display;
    }
    case RowIndexRole:
        return index.row();
    default:
        return {};
    }
}

QHash<int, QByteArray> CsvTableModel::roleNames() const
{
    return {
        {CellsRole, QByteArrayLiteral("cells")},
        {DisplayCellsRole, QByteArrayLiteral("displayCells")},
        {RowIndexRole, QByteArrayLiteral("rowIndex")},
    };
}

void CsvTableModel::setCsvData(CsvData data)
{
    beginResetModel();
    m_data = std::move(data);
    endResetModel();
}

void CsvTableModel::clear()
{
    beginResetModel();
    m_data = {};
    endResetModel();
}

QStringList CsvTableModel::headers() const
{
    return m_data.headers;
}

QVariantList CsvTableModel::columnWidthsVariant() const
{
    QVariantList list;
    list.reserve(m_data.columnWidths.size());
    for (const int width : m_data.columnWidths) {
        list.append(width);
    }
    return list;
}

int CsvTableModel::columnCountValue() const
{
    return m_data.columnCount;
}

QChar CsvTableModel::delimiter() const
{
    return m_data.delimiter;
}

QString CsvTableModel::delimiterName() const
{
    return m_data.delimiterName;
}

bool CsvTableModel::truncated() const
{
    return m_data.truncated;
}

QString CsvTableModel::plainText() const
{
    if (m_data.columnCount == 0 && m_data.headers.isEmpty()) {
        return {};
    }
    QStringList lines;
    lines.reserve(1 + m_data.rows.size());
    lines.append(formatCsvRecord(m_data.headers, m_data.delimiter));
    for (const QStringList &row : m_data.rows) {
        lines.append(formatCsvRecord(row, m_data.delimiter));
    }
    return lines.join(QLatin1Char('\n'));
}
