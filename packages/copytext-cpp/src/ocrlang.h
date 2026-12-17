// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QByteArray>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>

class QProcess;

// Parses `tesseract --list-langs` output with the same rules as plasma-fusion-copytext:
// drops blank lines, header lines containing spaces or ending with ':', and "osd".
QStringList parseTesseractLanguages(const QByteArray &output);

// Validates a single OCR language code (including Tesseract script/<Name> models) or a
// '+'-separated spec (1 to 4 codes), rejecting path traversal, empty segments, and "osd".
bool isValidOcrLangCode(const QString &code);
bool isValidOcrLangSpec(const QString &spec);

// Filters requested languages against installed languages (preserving order, unique, max 4).
// Falls back to the first installed language when the intersection is empty.
QStringList resolveOcrLanguages(const QStringList &requested, const QStringList &installed);

// Joins 1..4 validated language codes with '+'.
QString formatOcrLangSpec(const QStringList &languages);

// Async OCR language enumerator and spectaclerc [General] ocrLanguages persistence store.
// Never blocks Start() or Wayland painting.
class OcrLanguageStore : public QObject
{
    Q_OBJECT
public:
    static constexpr int kMaxLanguages = 4;

    explicit OcrLanguageStore(QObject *parent = nullptr);
    ~OcrLanguageStore() override;

    // Starts async `tesseract --list-langs` enumeration; no-op if a refresh is already running.
    void refresh();

    QStringList availableLanguages() const
    {
        return m_available;
    }
    QStringList selectedLanguages() const
    {
        return m_selected;
    }
    QString langSpec() const
    {
        return formatOcrLangSpec(m_selected);
    }
    // True when spectaclerc held a valid ocrLanguages entry or the user changed languages via UI,
    // and no uncompleted refresh makes the cached spectaclerc entry stale.
    bool hasExplicitSelection() const
    {
        return m_explicitSelection && (!m_refreshPending || m_userModifiedDuringRefresh);
    }
    bool isLoaded() const
    {
        return m_loaded;
    }

    // Toggles a language code (keeping 1..4 unique installed languages) and persists to spectaclerc.
    bool toggleLanguage(const QString &code);
    // Replaces selection with filtered 1..4 installed languages and persists to spectaclerc.
    bool setSelectedLanguages(const QStringList &languages);

    // Reads spectaclerc [General] ocrLanguages without modifying disk.
    static QStringList readConfigLanguages();
    // Persists spectaclerc [General] ocrLanguages via KF6::ConfigCore; returns true on sync success.
    static bool writeConfigLanguages(const QStringList &languages);

    // Test hooks for deterministic offline tests without depending on host tessdata packs.
    void setTesseractProgram(const QString &program);
    void loadAvailableLanguages(const QStringList &installed);

Q_SIGNALS:
    void changed();
    void saveFailed();

private:
    QString m_program;
    QPointer<QProcess> m_process;
    QStringList m_available;
    QStringList m_selected;
    bool m_explicitSelection = false;
    bool m_loaded = false;
    bool m_refreshPending = false;
    bool m_userModifiedDuringRefresh = false;
};
