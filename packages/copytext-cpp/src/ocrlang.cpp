// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#include "ocrlang.h"

#include <KConfig>
#include <KConfigGroup>
#include <kconfig_version.h>

#include <QProcess>
#include <QRegularExpression>

using namespace Qt::StringLiterals;

namespace
{
const QRegularExpression &langCodeRegex()
{
    static const QRegularExpression re(u"^[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)?$"_s);
    return re;
}

const QRegularExpression &langSpecRegex()
{
    static const QRegularExpression re(
        u"^[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)?(\\+[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)?){0,3}$"_s);
    return re;
}
}

QStringList parseTesseractLanguages(const QByteArray &output)
{
    QStringList langs;
    const QString text = QString::fromUtf8(output);
    const QStringList lines = text.split(u'\n', Qt::SkipEmptyParts);
    for (const QString &rawLine : lines) {
        const QString line = rawLine.trimmed();
        if (line.isEmpty() || line.contains(u' ') || line.endsWith(u':') || line == u"osd"_s) {
            continue;
        }
        if (!isValidOcrLangCode(line)) {
            continue;
        }
        if (!langs.contains(line)) {
            langs.append(line);
        }
    }
    return langs;
}

bool isValidOcrLangCode(const QString &code)
{
    return !code.isEmpty() && code != u"osd"_s && langCodeRegex().match(code).hasMatch();
}

bool isValidOcrLangSpec(const QString &spec)
{
    if (!langSpecRegex().match(spec).hasMatch()) {
        return false;
    }
    const QStringList parts = spec.split(u'+');
    for (const QString &part : parts) {
        if (part == u"osd"_s) {
            return false;
        }
    }
    return true;
}

QStringList resolveOcrLanguages(const QStringList &requested, const QStringList &installed)
{
    QStringList resolved;
    for (const QString &raw : requested) {
        const QString code = raw.trimmed();
        if (!isValidOcrLangCode(code)) {
            continue;
        }
        if (!installed.contains(code) || resolved.contains(code)) {
            continue;
        }
        resolved.append(code);
        if (resolved.size() >= OcrLanguageStore::kMaxLanguages) {
            break;
        }
    }
    if (resolved.isEmpty() && !installed.isEmpty()) {
        resolved.append(installed.constFirst());
    }
    return resolved;
}

QString formatOcrLangSpec(const QStringList &languages)
{
    QStringList clean;
    for (const QString &code : languages) {
        if (isValidOcrLangCode(code) && !clean.contains(code)) {
            clean.append(code);
            if (clean.size() >= OcrLanguageStore::kMaxLanguages) {
                break;
            }
        }
    }
    return clean.join(u'+');
}

OcrLanguageStore::OcrLanguageStore(QObject *parent)
    : QObject(parent)
    , m_program(u"tesseract"_s)
{
}

OcrLanguageStore::~OcrLanguageStore()
{
    if (m_process) {
        m_process->disconnect(this);
        if (m_process->state() != QProcess::NotRunning) {
            m_process->kill();
            m_process->waitForFinished(500);
        }
        delete m_process;
    }
}

void OcrLanguageStore::setTesseractProgram(const QString &program)
{
    m_program = program.isEmpty() ? u"tesseract"_s : program;
}

QStringList OcrLanguageStore::readConfigLanguages()
{
    KConfig config(u"spectaclerc"_s, KConfig::SimpleConfig);
    const KConfigGroup general = config.group(u"General"_s);
    const QStringList raw = general.readEntry(u"ocrLanguages"_s, QStringList{});
    QStringList cleaned;
    for (const QString &entry : raw) {
        const QString trimmed = entry.trimmed();
        if (isValidOcrLangCode(trimmed) && !cleaned.contains(trimmed)) {
            cleaned.append(trimmed);
        }
    }
    return cleaned;
}

bool OcrLanguageStore::writeConfigLanguages(const QStringList &languages)
{
    KConfig config(u"spectaclerc"_s, KConfig::SimpleConfig);
    if (!config.isConfigWritable(false)) {
        return false;
    }
    KConfigGroup general = config.group(u"General"_s);
    general.writeEntry(u"ocrLanguages"_s, languages);
#if KCONFIG_VERSION >= QT_VERSION_CHECK(6, 33, 0)
    return config.syncNow();
#else
    return config.sync();
#endif
}

void OcrLanguageStore::loadAvailableLanguages(const QStringList &installed)
{
    QStringList cleanAvailable;
    for (const QString &code : installed) {
        const QString trimmed = code.trimmed();
        if (isValidOcrLangCode(trimmed) && !cleanAvailable.contains(trimmed)) {
            cleanAvailable.append(trimmed);
        }
    }
    m_available = cleanAvailable;
    const QStringList configured = readConfigLanguages();
    QStringList configuredIntersection;
    for (const QString &code : configured) {
        if (m_available.contains(code) && !configuredIntersection.contains(code)) {
            configuredIntersection.append(code);
            if (configuredIntersection.size() >= kMaxLanguages) {
                break;
            }
        }
    }
    if (!configuredIntersection.isEmpty()) {
        m_selected = configuredIntersection;
        m_explicitSelection = true;
    } else {
        m_selected = resolveOcrLanguages({}, m_available);
        m_explicitSelection = false;
    }
    m_loaded = true;
    m_refreshPending = false;
    m_userModifiedDuringRefresh = false;
    Q_EMIT changed();
}

void OcrLanguageStore::refresh()
{
    if (m_process && m_process->state() != QProcess::NotRunning) {
        return;
    }
    m_refreshPending = true;
    m_userModifiedDuringRefresh = false;
    auto *proc = new QProcess(this);
    m_process = proc;
    connect(proc, &QProcess::finished, this, [this, proc](int exitCode, QProcess::ExitStatus exitStatus) {
        const QByteArray out = (exitStatus == QProcess::NormalExit && exitCode == 0) ? proc->readAllStandardOutput() : QByteArray{};
        if (m_process == proc) {
            m_process = nullptr;
        }
        proc->deleteLater();
        loadAvailableLanguages(parseTesseractLanguages(out));
    });
    connect(proc, &QProcess::errorOccurred, this, [this, proc](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            if (m_process == proc) {
                m_process = nullptr;
            }
            proc->deleteLater();
            loadAvailableLanguages({});
        }
    });
    proc->start(m_program, {u"--list-langs"_s});
}

bool OcrLanguageStore::toggleLanguage(const QString &code)
{
    if (!m_available.contains(code)) {
        return false;
    }
    QStringList updated = m_selected;
    const int idx = updated.indexOf(code);
    if (idx >= 0) {
        if (updated.size() <= 1) {
            return false;
        }
        updated.removeAt(idx);
    } else {
        if (updated.size() >= kMaxLanguages) {
            return false;
        }
        updated.append(code);
    }
    return setSelectedLanguages(updated);
}

bool OcrLanguageStore::setSelectedLanguages(const QStringList &languages)
{
    QStringList filtered;
    for (const QString &raw : languages) {
        const QString code = raw.trimmed();
        if (isValidOcrLangCode(code) && m_available.contains(code) && !filtered.contains(code)) {
            filtered.append(code);
            if (filtered.size() >= kMaxLanguages) {
                break;
            }
        }
    }
    if (filtered.isEmpty()) {
        return false;
    }
    if (!writeConfigLanguages(filtered)) {
        Q_EMIT saveFailed();
        return false;
    }
    m_selected = filtered;
    m_explicitSelection = true;
    m_userModifiedDuringRefresh = true;
    Q_EMIT changed();
    return true;
}
