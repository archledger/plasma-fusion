/*
    Test tooling (not installed): loads kcm_plasmafusion as System Settings does (the plugin from
    QT_PLUGIN_PATH, no page shown) and runs commands read from stdin, one per line:

      waitshell            wait (max 10 s) until the module has read the Plasma shell
      wait MS              run the event loop for MS milliseconds
      load | save | defaults
      set PROPERTY VALUE   true/false, integers, or text
      call METHOD [TEXT]   an invokable without arguments (resetLayout, restorePreviousDesktop, ...),
                           or with one text argument, the rest of the line (importSettings PATH)
      waitidle [MS]        wait (max MS, default 90 s) until the module is no longer busy
      get PROPERTY         prints PROPERTY=value (a list or a map as one line of JSON)
      dump                 prints every property of the module, one per line
      sh COMMAND           runs COMMAND with bash -c and waits for it
      unload               deletes the module, as System Settings does when the page is left (the
                           commands that need it then say so)
      quitafter MS         QCoreApplication::exit() MS milliseconds from now, as closing System
                           Settings ends its event loops: from then on no event loop turns
      heartbeat MS         counts a timer's ticks every MS milliseconds from now on (the event loop
                           running, as a page that does not freeze)
      beats                prints beats=N, the ticks since the last beats, and starts again
      interrupted          leaves errno at EINTR, as a system call a signal cut short does (the fit
                           tool ending while the event loop waits): the end of input must still end
                           kcmctl
      # ...                comment

    Output lines start with "kcmctl: "; the first one names the plugin file that was loaded. Exit
    status 0, or 2 when the plugin could not be loaded.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include <KPluginMetaData>
#include <KQuickConfigModule>
#include <KQuickConfigModuleLoader>

#include <QColor>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QMetaProperty>
#include <QTextStream>
#include <QThread>
#include <QTimer>

#include <cerrno>
#include <cstdio>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

namespace
{
QTextStream out(stdout);
// quitafter fired: event loops return at once (QEventLoop::exec after QCoreApplication::exit).
bool quitting = false;

void spin(int ms)
{
    QEventLoop loop;
    QTimer::singleShot(ms, &loop, &QEventLoop::quit);
    loop.exec();
}

bool waitFor(QObject *module, const char *property, bool wanted, int maxMs)
{
    QElapsedTimer timer;
    timer.start();
    while (module->property(property).toBool() != wanted) {
        if (timer.elapsed() > maxMs || quitting) {
            return false;
        }
        spin(50);
    }
    return true;
}

QString valueText(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::QColor) {
        return value.value<QColor>().name(QColor::HexArgb);
    }
    // A list or a map (the rows of a preview) has no text of its own: one line of JSON.
    if (value.metaType().id() == QMetaType::QVariantList || value.metaType().id() == QMetaType::QVariantMap) {
        return QString::fromUtf8(QJsonDocument::fromVariant(value).toJson(QJsonDocument::Compact));
    }
    return value.toString();
}

void dump(QObject *module)
{
    const QMetaObject *meta = module->metaObject();
    for (int i = 0; i < meta->propertyCount(); ++i) {
        const QMetaProperty property = meta->property(i);
        const QString name = QString::fromLatin1(property.name());
        if (name == QLatin1String("objectName") || name == QLatin1String("mainUi") || name == QLatin1String("metaData")
            || name == QLatin1String("columnWidth") || name == QLatin1String("depth") || name == QLatin1String("currentIndex")) {
            continue;
        }
        const QVariant value = property.read(module);
        if (value.canConvert<QString>() || value.metaType().id() == QMetaType::QColor) {
            out << "kcmctl: " << name << '=' << valueText(value) << Qt::endl;
        }
    }
}
} // namespace

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    const KPluginMetaData metaData(QStringLiteral("plasma/kcms/systemsettings/kcm_plasmafusion"));
    auto result = KQuickConfigModuleLoader::loadModule(metaData, &app);
    if (!result) {
        out << "kcmctl: cannot load the module: " << result.errorString << Qt::endl;
        return 2;
    }
    KQuickConfigModule *module = result.plugin;
    out << "kcmctl: plugin " << metaData.fileName() << Qt::endl;
    QMetaObject::invokeMethod(module, "load");

    QTimer heartbeat;
    int beats = 0;
    QObject::connect(&heartbeat, &QTimer::timeout, &heartbeat, [&beats] {
        ++beats;
    });

    // Standard input as a file descriptor, not as stdio's stdin: for a FILE*, Qt reads with
    // fgetc and retries while errno is EINTR (QFSFileEnginePrivate::nativeRead, Qt 6.11), but at
    // the end of input fgetc returns EOF at once without touching errno, so an EINTR left over
    // from any earlier system call (the fit tool's exit signal) spun kcmctl there forever. The
    // descriptor is read with read(2), which retries EINTR itself and returns 0 at the end.
    QFile input;
    if (!input.open(STDIN_FILENO, QIODevice::ReadOnly)) {
        out << "kcmctl: cannot read the commands: " << input.errorString() << Qt::endl;
        return 2;
    }
    QTextStream in(&input);
    QString line;
    while (in.readLineInto(&line)) {
        line = line.trimmed();
        if (line.isEmpty() || line.startsWith(QLatin1Char('#'))) {
            continue;
        }
        const QString command = line.section(QLatin1Char(' '), 0, 0);
        const QString rest = line.section(QLatin1Char(' '), 1);
        out << "kcmctl: > " << line << Qt::endl;
        static const QStringList withoutModule = {QStringLiteral("wait"),
                                                  QStringLiteral("sh"),
                                                  QStringLiteral("beats"),
                                                  QStringLiteral("quitafter"),
                                                  QStringLiteral("interrupted")};
        if (!module && !withoutModule.contains(command)) {
            out << "kcmctl: the module is unloaded" << Qt::endl;
            continue;
        }
        if (command == QLatin1String("waitshell")) {
            spin(100);
            if (!waitFor(module, "shellLoading", false, 10000)) {
                out << "kcmctl: timeout waiting for the shell state" << Qt::endl;
            }
        } else if (command == QLatin1String("wait")) {
            spin(rest.toInt());
        } else if (command == QLatin1String("load") || command == QLatin1String("save") || command == QLatin1String("defaults")) {
            QMetaObject::invokeMethod(module, command.toLatin1().constData());
            spin(200);
        } else if (command == QLatin1String("set")) {
            const QString name = rest.section(QLatin1Char(' '), 0, 0);
            const QString text = rest.section(QLatin1Char(' '), 1);
            QVariant value = text;
            if (text == QLatin1String("true") || text == QLatin1String("false")) {
                value = text == QLatin1String("true");
            } else {
                bool isNumber = false;
                const int number = text.toInt(&isNumber);
                if (isNumber) {
                    value = number;
                }
            }
            if (!module->setProperty(name.toLatin1().constData(), value)) {
                out << "kcmctl: cannot set " << name << Qt::endl;
            }
        } else if (command == QLatin1String("call")) {
            const QString method = rest.section(QLatin1Char(' '), 0, 0);
            const QString argument = rest.section(QLatin1Char(' '), 1);
            const bool called = rest.contains(QLatin1Char(' ')) ? QMetaObject::invokeMethod(module, method.toLatin1().constData(), Q_ARG(QString, argument))
                                                                : QMetaObject::invokeMethod(module, method.toLatin1().constData());
            if (!called) {
                out << "kcmctl: cannot call " << rest << Qt::endl;
            }
            spin(200);
        } else if (command == QLatin1String("waitidle")) {
            spin(200);
            // "waitidle MS" bounds the wait (default 90 s).
            if (!waitFor(module, "busy", false, rest.toInt() > 0 ? rest.toInt() : 90000)) {
                out << "kcmctl: timeout waiting for the action" << Qt::endl;
            }
        } else if (command == QLatin1String("get")) {
            out << "kcmctl: " << rest << '=' << valueText(module->property(rest.toLatin1().constData())) << Qt::endl;
        } else if (command == QLatin1String("dump")) {
            dump(module);
        } else if (command == QLatin1String("unload")) {
            delete module;
            module = nullptr;
        } else if (command == QLatin1String("quitafter")) {
            QTimer::singleShot(rest.toInt(), &app, [] {
                quitting = true;
                QCoreApplication::exit(0);
            });
        } else if (command == QLatin1String("heartbeat")) {
            heartbeat.start(rest.toInt());
        } else if (command == QLatin1String("interrupted")) {
            errno = EINTR;
        } else if (command == QLatin1String("beats")) {
            out << "kcmctl: beats=" << beats << Qt::endl;
            beats = 0;
        } else if (command == QLatin1String("sh")) {
            // Plain fork and exec, not QProcess: bash -c, our channels, the event loop turning
            // while it runs. (The end-of-input spin once blamed on QProcess here was the stale
            // EINTR described where the commands are read.)
            const QByteArray script = rest.toLocal8Bit();
            const pid_t child = fork();
            if (child == 0) {
                execlp("bash", "bash", "-c", script.constData(), static_cast<char *>(nullptr));
                _exit(127);
            }
            if (child > 0) {
                int status = 0;
                while (waitpid(child, &status, WNOHANG) == 0) {
                    QCoreApplication::processEvents();
                    QThread::msleep(50);
                }
            }
        } else {
            out << "kcmctl: unknown command " << command << Qt::endl;
        }
    }
    delete module;
    return 0;
}
