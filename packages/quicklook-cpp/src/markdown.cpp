// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "markdown.h"

#include <QFontDatabase>
#include <QGuiApplication>
#include <QList>
#include <QPalette>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextDocument>
#include <QTextFrame>
#include <QTextTable>

#include <algorithm>

namespace
{
QColor blendColors(const QColor &base, const QColor &overlay, qreal weight)
{
    const qreal w = std::clamp(weight, 0.0, 1.0);
    return QColor::fromRgbF(base.redF() * (1.0 - w) + overlay.redF() * w,
                            base.greenF() * (1.0 - w) + overlay.greenF() * w,
                            base.blueF() * (1.0 - w) + overlay.blueF() * w,
                            1.0);
}

QString sanitizeAltText(const QString &raw)
{
    QString out;
    out.reserve(std::min<qsizetype>(raw.size(), 120));
    for (const QChar ch : raw) {
        const char16_t u = ch.unicode();
        if (u < 0x0020 || u == 0x007F || (u >= 0x0080 && u <= 0x009F)) {
            continue;
        }
        if (u == 0x061C || u == 0x200E || u == 0x200F || (u >= 0x202A && u <= 0x202E) || (u >= 0x2066 && u <= 0x2069)) {
            continue;
        }
        out.append(ch);
        if (out.size() >= 120) {
            break;
        }
    }
    return out.trimmed();
}

void styleFramesRecursively(QTextFrame *frame, const MarkdownPalette &palette)
{
    if (!frame) {
        return;
    }
    if (auto *table = qobject_cast<QTextTable *>(frame)) {
        QTextTableFormat tableFmt = table->format();
        tableFmt.setBorder(1.0);
        tableFmt.setBorderStyle(QTextFrameFormat::BorderStyle_Solid);
        tableFmt.setBorderBrush(palette.border);
        tableFmt.setCellPadding(6.0);
        tableFmt.setCellSpacing(0.0);
        tableFmt.setTopMargin(8.0);
        tableFmt.setBottomMargin(8.0);
        tableFmt.setHeaderRowCount(table->rows() > 1 ? 1 : 0);
        table->setFormat(tableFmt);

        if (table->rows() > 0) {
            for (int col = 0; col < table->columns(); ++col) {
                QTextTableCell headerCell = table->cellAt(0, col);
                QTextTableCellFormat cellFmt = headerCell.format().toTableCellFormat();
                cellFmt.setBackground(palette.codeBackground);
                headerCell.setFormat(cellFmt);
            }
        }
    }
    const QList<QTextFrame *> children = frame->childFrames();
    for (QTextFrame *child : children) {
        styleFramesRecursively(child, palette);
    }
}

struct ImageEdit {
    int position = 0;
    int length = 0;
    QString placeholder;
    QTextCharFormat format;
};

struct SpanEdit {
    int position = 0;
    int length = 0;
    QTextCharFormat format;
};
}

MarkdownPalette MarkdownPalette::fromColors(const QColor &textColor, const QColor &backgroundColor, const QColor &linkColor, const QColor &alternateBackground)
{
    MarkdownPalette p;
    p.text = textColor.isValid() ? textColor : QColor(QStringLiteral("#eff0f1"));
    p.background = backgroundColor.isValid() ? backgroundColor : QColor(QStringLiteral("#1e2024"));
    p.link = linkColor.isValid() ? linkColor : QColor(QStringLiteral("#3daee9"));
    p.muted = blendColors(p.text, p.background, 0.35);
    p.codeBackground = alternateBackground.isValid() && alternateBackground != p.background ? blendColors(p.background, alternateBackground, 0.75)
                                                                                            : blendColors(p.background, p.text, 0.08);
    p.border = blendColors(p.background, p.text, 0.22);
    return p;
}

MarkdownPalette MarkdownPalette::fromSystemPalette()
{
    const QPalette pal = QGuiApplication::palette();
    return fromColors(pal.color(QPalette::WindowText), pal.color(QPalette::Base), pal.color(QPalette::Link), pal.color(QPalette::AlternateBase));
}

bool isAllowedMarkdownHref(const QString &href)
{
    const QString trimmed = href.trimmed();
    if (trimmed.isEmpty()) {
        return false;
    }
    for (const QChar ch : trimmed) {
        const char16_t u = ch.unicode();
        if (u < 0x0020 || u == 0x007F) {
            return false;
        }
    }
    return trimmed.startsWith(QLatin1String("http://"), Qt::CaseInsensitive) || trimmed.startsWith(QLatin1String("https://"), Qt::CaseInsensitive);
}

QString renderMarkdownHtml(const QString &markdown, const MarkdownPalette &palette)
{
    QTextDocument doc;
    doc.setDefaultFont(QGuiApplication::font());
    doc.setDocumentMargin(12.0);
    doc.setMarkdown(markdown, QTextDocument::MarkdownFeatures(QTextDocument::MarkdownDialectGitHub) | QTextDocument::MarkdownNoHTML);

    const QFont monoFont = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    QList<ImageEdit> imageEdits;
    QList<SpanEdit> spanEdits;
    QTextCursor cursor(&doc);

    for (QTextBlock block = doc.begin(); block.isValid(); block = block.next()) {
        QTextBlockFormat blockFmt = block.blockFormat();
        bool blockChanged = false;

        const int heading = blockFmt.headingLevel();
        if (heading > 0) {
            blockFmt.setTopMargin(heading <= 2 ? 14.0 : 10.0);
            blockFmt.setBottomMargin(heading <= 2 ? 6.0 : 4.0);
            blockChanged = true;
        } else if (blockFmt.hasProperty(QTextFormat::BlockCodeFence)) {
            blockFmt.setBackground(palette.codeBackground);
            blockFmt.setTopMargin(6.0);
            blockFmt.setBottomMargin(6.0);
            blockFmt.setLeftMargin(10.0);
            blockFmt.setRightMargin(10.0);
            blockChanged = true;
        } else if (blockFmt.hasProperty(QTextFormat::BlockQuoteLevel)) {
            blockFmt.setLeftMargin(16.0);
            blockFmt.setTopMargin(4.0);
            blockFmt.setBottomMargin(4.0);
            blockFmt.setBackground(blendColors(palette.background, palette.text, 0.04));
            blockChanged = true;
        }

        if (blockChanged) {
            cursor.setPosition(block.position());
            cursor.setBlockFormat(blockFmt);
        }

        const bool inCodeBlock = blockFmt.hasProperty(QTextFormat::BlockCodeFence);
        const bool inBlockQuote = blockFmt.hasProperty(QTextFormat::BlockQuoteLevel);

        for (QTextBlock::iterator it = block.begin(); !it.atEnd(); ++it) {
            const QTextFragment frag = it.fragment();
            if (!frag.isValid()) {
                continue;
            }
            const QTextCharFormat fmt = frag.charFormat();

            if (fmt.isImageFormat()) {
                const QTextImageFormat imgFmt = fmt.toImageFormat();
                QString alt = sanitizeAltText(imgFmt.stringProperty(QTextFormat::ImageAltText));
                if (alt.isEmpty()) {
                    alt = sanitizeAltText(imgFmt.stringProperty(QTextFormat::ImageTitle));
                }
                const QString placeholder = alt.isEmpty() ? QStringLiteral("[image]") : (QLatin1Char('[') + alt + QLatin1Char(']'));

                QTextCharFormat plainFmt;
                plainFmt.setFontItalic(true);
                plainFmt.setForeground(palette.muted);
                plainFmt.setAnchor(false);
                imageEdits.append({frag.position(), frag.length(), placeholder, plainFmt});
                continue;
            }

            QTextCharFormat updated = fmt;
            bool spanChanged = false;

            if (updated.isAnchor() || !updated.anchorHref().isEmpty() || !updated.anchorNames().isEmpty()) {
                if (isAllowedMarkdownHref(updated.anchorHref())) {
                    updated.setAnchorHref(updated.anchorHref().trimmed());
                    updated.setForeground(palette.link);
                    updated.setFontUnderline(true);
                    spanChanged = true;
                } else {
                    updated.setAnchor(false);
                    updated.clearProperty(QTextFormat::AnchorHref);
                    updated.clearProperty(QTextFormat::AnchorName);
                    updated.setFontUnderline(false);
                    updated.setForeground(inBlockQuote ? palette.muted : palette.text);
                    spanChanged = true;
                }
            } else if (inBlockQuote) {
                updated.setForeground(palette.muted);
                spanChanged = true;
            }

            if (inCodeBlock || updated.fontFixedPitch()) {
                updated.setFontFamilies(QStringList{monoFont.family()});
                if (!inCodeBlock) {
                    updated.setBackground(palette.codeBackground);
                }
                spanChanged = true;
            }

            if (spanChanged) {
                spanEdits.append({frag.position(), frag.length(), updated});
            }
        }
    }

    styleFramesRecursively(doc.rootFrame(), palette);

    for (const SpanEdit &edit : std::as_const(spanEdits)) {
        cursor.setPosition(edit.position);
        cursor.setPosition(edit.position + edit.length, QTextCursor::KeepAnchor);
        cursor.setCharFormat(edit.format);
    }

    // Apply image replacements from back to front so earlier document offsets stay valid.
    for (qsizetype i = imageEdits.size() - 1; i >= 0; --i) {
        const ImageEdit &edit = imageEdits.at(i);
        cursor.setPosition(edit.position);
        cursor.setPosition(edit.position + edit.length, QTextCursor::KeepAnchor);
        cursor.insertText(edit.placeholder, edit.format);
    }

    QString html = doc.toHtml();
    const QString css = QStringLiteral("body { color: %1; } a { color: %2; } hr { border: 0; border-top: 1px solid %3; }")
                            .arg(palette.text.name(QColor::HexRgb), palette.link.name(QColor::HexRgb), palette.border.name(QColor::HexRgb));
    const qsizetype styleEnd = html.indexOf(QLatin1String("</style>"));
    if (styleEnd >= 0) {
        html.insert(styleEnd, QLatin1Char('\n') + css + QLatin1Char('\n'));
    }
    return html;
}
