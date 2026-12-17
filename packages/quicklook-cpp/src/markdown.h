// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <QColor>
#include <QString>

inline constexpr qint64 MarkdownLimit = 256 * 1024;

struct MarkdownPalette {
    QColor text;
    QColor background;
    QColor link;
    QColor muted;
    QColor codeBackground;
    QColor border;

    static MarkdownPalette fromColors(const QColor &textColor, const QColor &backgroundColor, const QColor &linkColor, const QColor &alternateBackground);
    static MarkdownPalette fromSystemPalette();
};

// Only http:// and https:// anchors survive sanitization; local, script, and data URLs are stripped.
bool isAllowedMarkdownHref(const QString &href);

// Renders GitHub-flavored Markdown via QTextDocument with raw HTML disabled, strips all image
// resources into plain [alt] placeholders, scrubs non-http(s) links, and emits palette-aware HTML.
QString renderMarkdownHtml(const QString &markdown, const MarkdownPalette &palette = MarkdownPalette::fromSystemPalette());
