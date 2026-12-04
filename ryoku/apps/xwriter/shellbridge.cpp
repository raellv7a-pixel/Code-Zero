#include "shellbridge.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcessEnvironment>
#include <QStandardPaths>
#include <utility>

namespace {
constexpr auto program = "quickshell";
constexpr auto snapshot = "snapshot";
constexpr auto disconnected = QT_TRANSLATE_NOOP("ShellBridge", "Style-X sidebar is disconnected");

QVariantMap failure(const QString &error)
{
    return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
}

QVariantMap emptyView()
{
    return {{QStringLiteral("notes"), QVariantList{}}, {QStringLiteral("tasks"), QVariantList{}},
            {QStringLiteral("events"), QVariantList{}}};
}
}

ShellBridge::ShellBridge(QObject *parent)
    : QObject(parent), data_(emptyView())
{
    configPath_ = qEnvironmentVariable("XWRITER_STYLE_X_CONFIG", QStringLiteral("/opt/ryoku/style-x"));
    runtimePath_ = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    auto environment = QProcessEnvironment::systemEnvironment();
    environment.remove(QStringLiteral("QS_CONFIG_PATH"));
    environment.remove(QStringLiteral("QS_CONFIG_NAME"));
    for (auto *process : {&command_, &listener_}) {
        process->setProcessEnvironment(environment);
        process->setStandardErrorFile(QProcess::nullDevice());
    }

    timeout_.setSingleShot(true);
    timeout_.setInterval(4000);
    connect(&timeout_, &QTimer::timeout, this, [this] { command_.kill(); });
    connect(&command_, &QProcess::finished, this, &ShellBridge::complete);
    connect(&command_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) complete(-1, QProcess::CrashExit);
    });
    connect(&listener_, &QProcess::started, this, [this] {
        wantSnapshot_ = true;
        advance();
    });
    connect(&listener_, &QProcess::readyReadStandardOutput, this, [this] {
        listener_.readAllStandardOutput();
        wantSnapshot_ = true;
        advance();
    });
    connect(&listener_, &QProcess::finished, this, &ShellBridge::listenerEnded);
    connect(&listener_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) listenerEnded();
    });

    // Watch the Quickshell runtime index for a replacement instance, including
    // when Writer was started before the shell. No periodic discovery process.
    reconnect_.setSingleShot(true);
    reconnect_.setInterval(180);
    connect(&watcher_, &QFileSystemWatcher::directoryChanged, this, [this] { reconnect_.start(); });
    connect(&reconnect_, &QTimer::timeout, this, [this] {
        watchRuntime();
        if (instance_.isEmpty()) refresh();
    });
    watchRuntime();
    QTimer::singleShot(0, this, &ShellBridge::refresh);
}

ShellBridge::~ShellBridge()
{
    for (auto *process : {&command_, &listener_}) {
        process->disconnect(this);
        if (process->state() != QProcess::NotRunning) {
            process->kill();
            process->waitForFinished();
        }
    }
}

void ShellBridge::watchRuntime()
{
    if (runtimePath_.isEmpty()) return;
    const QString base = runtimePath_ + QStringLiteral("/quickshell");
    const QStringList candidates{runtimePath_, base, base + QStringLiteral("/by-id"), base + QStringLiteral("/by-path")};
    auto watched = watcher_.directories();
    for (const auto &path : candidates) {
        if (!watched.contains(path) && QFileInfo(path).isDir()) watcher_.addPath(path);
    }
}

void ShellBridge::refresh()
{
    wantSnapshot_ = true;
    advance();
}

void ShellBridge::call(QString op, QVariantMap fields)
{
    if (!available_) {
        emit finished(std::move(op), failure(tr(disconnected)));
        return;
    }
    if (op.isEmpty() || op == QLatin1StringView(snapshot)) {
        emit finished(std::move(op), failure(tr("Unknown sidebar operation")));
        return;
    }
    queue_.enqueue({std::move(op), std::move(fields)});
    advance();
}

void ShellBridge::advance()
{
    if (discovering_ || !activeOp_.isEmpty() || command_.state() != QProcess::NotRunning) return;
    if (instance_.isEmpty()) {
        if (wantSnapshot_) discover();
        return;
    }
    if (listener_.state() != QProcess::Running || (!wantSnapshot_ && queue_.isEmpty())) return;

    Request request;
    if (queue_.isEmpty()) {
        wantSnapshot_ = false;
        request.op = QString::fromLatin1(snapshot);
    } else {
        request = queue_.dequeue();
    }
    activeOp_ = request.op;
    const auto json = QJsonDocument(QJsonObject::fromVariantMap(request.fields)).toJson(QJsonDocument::Compact);
    timeout_.start();
    command_.start(QString::fromLatin1(program), {QStringLiteral("ipc"), QStringLiteral("--id"), instance_,
                   QStringLiteral("call"), QStringLiteral("xwriter"), QStringLiteral("request"),
                   request.op, QString::fromUtf8(json)});
}

void ShellBridge::discover()
{
    setStatus(tr("Connecting to Style-X sidebar…"));
    discovering_ = true;
    wantSnapshot_ = false;
    timeout_.start();
    command_.start(QString::fromLatin1(program), {QStringLiteral("list"), QStringLiteral("--json"),
                   QStringLiteral("--path"), configPath_});
}

void ShellBridge::complete(int exitCode, QProcess::ExitStatus exitStatus)
{
    timeout_.stop();
    const bool success = exitCode == 0 && exitStatus == QProcess::NormalExit;
    const auto response = success ? QJsonDocument::fromJson(command_.readAllStandardOutput()) : QJsonDocument{};
    if (discovering_) {
        discovering_ = false;
        QString newest;
        QString id;
        for (const auto &entry : response.array()) {
            const auto candidate = entry.toObject();
            const auto launched = candidate.value(QStringLiteral("launch_time")).toString();
            const auto candidateId = candidate.value(QStringLiteral("id")).toString();
            if (!candidateId.isEmpty() && (id.isEmpty() || launched > newest || (launched == newest && candidateId > id))) {
                newest = launched;
                id = candidateId;
            }
        }
        if (id.isEmpty()) {
            setStatus(tr(disconnected));
            wantSnapshot_ = false;
            return;
        }
        instance_ = id;
        listen();
        return;
    }

    const QString op = std::exchange(activeOp_, {});
    if (op.isEmpty()) return;
    auto reply = response.object().toVariantMap();
    const bool protocol = reply.value(QStringLiteral("version")).toInt() == 1;
    if (!protocol || instance_.isEmpty()) {
        reply = failure(tr("Style-X did not respond; refresh before retrying"));
        setAvailable(false);
        setData(emptyView());
        setStatus(reply.value(QStringLiteral("error")).toString());
        if (listener_.state() != QProcess::NotRunning) listener_.kill();
    } else {
        const auto data = reply.value(QStringLiteral("data")).toMap();
        setAvailable(!data.isEmpty());
        if (!data.isEmpty()) setData(data);
        setStatus(available_ ? tr("Connected to Style-X sidebar") : reply.value(QStringLiteral("error")).toString());
    }
    if (op != QLatin1StringView(snapshot)) emit finished(op, reply);
    advance();
}

void ShellBridge::listen()
{
    listener_.start(QString::fromLatin1(program), {QStringLiteral("ipc"), QStringLiteral("--id"), instance_,
                    QStringLiteral("listen"), QStringLiteral("xwriter"), QStringLiteral("changed")});
}

void ShellBridge::listenerEnded()
{
    instance_.clear();
    setAvailable(false);
    setData(emptyView());
    setStatus(tr(disconnected));
    while (!queue_.isEmpty()) emit finished(queue_.dequeue().op, failure(tr(disconnected)));
    // The runtime index watcher discovers replacements. If an index event
    // already arrived while the old process was closing, retain its debounce.
    watchRuntime();
}

void ShellBridge::setAvailable(bool value)
{
    if (available_ == value) return;
    available_ = value;
    emit availableChanged();
}

void ShellBridge::setStatus(const QString &value)
{
    if (status_ == value) return;
    status_ = value;
    emit statusChanged();
}

void ShellBridge::setData(QVariantMap value)
{
    if (data_ == value) return;
    data_ = std::move(value);
    emit dataChanged();
}
