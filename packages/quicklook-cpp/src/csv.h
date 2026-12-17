// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <QAbstractListModel>
#include <QChar>
#include <QList>
#include <QString>
#include <QStringList>
#include <QVariantList>

#include <optional>

inline constexpr qint64 CsvByteLimit = 512 * 1024;
inline constexpr int MaxCsvRows = 2000;
inline constexpr int MaxCsvColumns = 100;
inline constexpr qsizetype MaxCsvCellChars = 4096;
inline constexpr int MinCsvColumnWidth = 72;
inline constexpr int MaxCsvColumnWidth = 280;

struct CsvLimits {
    int maxRows = MaxCsvRows;
    int maxColumns = MaxCsvColumns;
    qsizetype maxCellChars = MaxCsvCellChars;
};

struct CsvData {
    QStringList headers;
    QList<QStringList> rows;
    QList<int> columnWidths;
    QChar delimiter = QLatin1Char(',');
    QString delimiterName;
    int columnCount = 0;
    bool truncated = false;
};

// Probes ',', ';', '\t', and '|' across up to 20 logical RFC 4180 records (respecting quoted
// fields), preferring a consistent multi-column split and falling back to ','.
QChar detectCsvDelimiter(const QString &text);

// Localized display name for a CSV/TSV delimiter character.
QString csvDelimiterDisplayName(QChar delimiter);

// Pure RFC 4180 parser handling quoted multiline fields, "" escapes, CRLF/LF/CR line endings,
// trailing newlines, ragged rows, and unclosed EOF quotes within bounded row/column/cell limits.
CsvData parseCsv(const QString &text, std::optional<QChar> forcedDelimiter = std::nullopt, bool byteTruncated = false, const CsvLimits &limits = {});

class CsvTableModel : public QAbstractListModel
{
    Q_OBJECT

public:
    enum Roles {
        CellsRole = Qt::UserRole + 1,
        DisplayCellsRole,
        RowIndexRole,
    };

    explicit CsvTableModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setCsvData(CsvData data);
    void clear();

    QStringList headers() const;
    QVariantList columnWidthsVariant() const;
    int columnCountValue() const;
    QChar delimiter() const;
    QString delimiterName() const;
    bool truncated() const;
    QString plainText() const;

private:
    CsvData m_data;
};
