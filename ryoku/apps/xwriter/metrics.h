#pragma once

#include <QDateTime>
#include <QString>
#include <QVariant>

#include <functional>
#include <memory>

QVariantMap textMetrics(const QString &text);

class WritingSession
{
public:
    struct Reading {
        qint64 monotonicMs;
        QDateTime wall;
        qint64 suspendedMs = 0;
    };
    using Clock = std::function<Reading()>;

    explicit WritingSession(QString stateDirectory = {}, Clock clock = {});
    ~WritingSession();

    void startDocument(const QString &documentId);
    void setEnabled(bool enabled);
    void setFocused(bool focused);
    void setPaused(bool paused);
    void setSuspended(bool suspended);
    void setIdleSeconds(int seconds);
    void noteEdit(qint64 typedAdded, qint64 pastedAdded, qint64 removed = 0);

    QVariantMap snapshot();
    QVariantList history(const QString &documentId = {});
    QVariantList sessions(const QString &documentId = {});
    bool save();

private:
    struct State;
    std::unique_ptr<State> state;
};
