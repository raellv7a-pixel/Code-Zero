#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QProcess>
#include <QQueue>
#include <QTimer>
#include <QVariantMap>

class ShellBridge final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    Q_PROPERTY(QVariantMap data READ data NOTIFY dataChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)

public:
    explicit ShellBridge(QObject *parent = nullptr);
    ~ShellBridge() override;

    bool available() const { return available_; }
    QVariantMap data() const { return data_; }
    QString status() const { return status_; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void call(QString op, QVariantMap fields);

signals:
    void availableChanged();
    void dataChanged();
    void statusChanged();
    void finished(QString op, QVariantMap payload);

private:
    struct Request { QString op; QVariantMap fields; };

    void advance();
    void discover();
    void complete(int exitCode, QProcess::ExitStatus exitStatus);
    void listen();
    void listenerEnded();
    void watchRuntime();
    void setAvailable(bool value);
    void setStatus(const QString &value);
    void setData(QVariantMap value);

    QFileSystemWatcher watcher_;
    QProcess command_;
    QProcess listener_;
    QTimer reconnect_;
    QTimer timeout_;
    QQueue<Request> queue_;
    QString configPath_;
    QString runtimePath_;
    QString instance_;
    QString activeOp_;
    QString status_;
    QVariantMap data_;
    bool discovering_ = false;
    bool wantSnapshot_ = false;
    bool available_ = false;
};
