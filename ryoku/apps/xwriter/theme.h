#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QTimer>
#include <QVariantMap>

class Theme final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap tokens READ tokens NOTIFY tokensChanged)
    Q_PROPERTY(bool follow READ follow WRITE setFollow NOTIFY followChanged)

public:
    explicit Theme(QObject *parent = nullptr);
    const QVariantMap &tokens() const { return m_tokens; }
    bool follow() const { return m_follow; }
    void setFollow(bool follow);

signals:
    void tokensChanged();
    void followChanged();

private:
    void reload();
    void publish(const QVariantMap &tokens);

    QString m_path;
    QFileSystemWatcher m_watcher;
    QTimer m_refresh;
    QTimer m_missing;
    QVariantMap m_tokens;
    bool m_follow = true;
};
