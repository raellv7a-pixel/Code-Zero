// SPDX-License-Identifier: GPL-3.0-or-later
#include "shellbridge.h"
#include "theme.h"
#include "writer.h"

#include <QCommandLineParser>
#include <QDBusConnection>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QIcon>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QTranslator>

using namespace Qt::StringLiterals;

namespace {
class WriterTranslation final : public QTranslator
{
public:
    WriterTranslation()
    {
        const auto language = QLocale::system().language();
        if (language != QLocale::Portuguese && language != QLocale::C) return;
        QFile file(u":/xwriter/i18n/pt_BR.json"_s);
        if (file.open(QIODevice::ReadOnly)) catalog = QJsonDocument::fromJson(file.readAll()).object();
    }

    bool isEmpty() const override { return catalog.isEmpty(); }
    QString translate(const char *, const char *source, const char *, int) const override
    {
        return catalog.value(QString::fromUtf8(source)).toString();
    }

private:
    QJsonObject catalog;
};
}

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    QCoreApplication::setOrganizationName(u"Code Zero"_s);
    QCoreApplication::setOrganizationDomain(u"codezero.dev"_s);
    QCoreApplication::setApplicationName(u"X Writer"_s);
    QCoreApplication::setApplicationVersion(u"0.1.0"_s);
    QGuiApplication::setDesktopFileName(u"dev.codezero.XWriter"_s);
    QGuiApplication::setWindowIcon(QIcon(u":/xwriter/XLiquid/x-ice.svg"_s));
    QQuickStyle::setStyle(u"Basic"_s);
    QCommandLineParser parser;
    parser.setApplicationDescription(u"Editor de textos da Code Zero"_s);
    parser.addHelpOption();
    parser.addVersionOption();
    const QCommandLineOption document(u"document"_s, u"Abre um documento da biblioteca pelo UUID."_s, u"uuid"_s);
    parser.addOption(document);
    parser.addPositionalArgument(u"arquivo"_s, u"Abre um arquivo TXT, Markdown ou HTML."_s, u"[arquivo]"_s);
    parser.process(app);
    const auto files = parser.positionalArguments();
    if (files.size() > 1 || (!files.isEmpty() && parser.isSet(document))) parser.showHelp(2);

    WriterTranslation translation;
    if (!translation.isEmpty()) app.installTranslator(&translation);

    Writer writer;
    Theme theme;
    ShellBridge shell;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(u"writer"_s, &writer);
    engine.rootContext()->setContextProperty(u"theme"_s, &theme);
    engine.rootContext()->setContextProperty(u"shell"_s, &shell);
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    QDBusConnection::systemBus().connect(u"org.freedesktop.login1"_s, u"/org/freedesktop/login1"_s,
        u"org.freedesktop.login1.Manager"_s, u"PrepareForSleep"_s, &writer, SLOT(suspended(bool)));
    engine.load(QUrl(u"qrc:/xwriter/Main.qml"_s));
    if (engine.rootObjects().isEmpty()) return 1;

    if (parser.isSet(document)) writer.openManaged(parser.value(document));
    else if (!files.isEmpty()) writer.open(QUrl::fromUserInput(files.first(), QDir::currentPath(), QUrl::AssumeLocalFile));
    return app.exec();
}
