// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "metrics.h"
#include <QElapsedTimer>
#include "storage.h"

#include <QFileSystemWatcher>
#include <QFutureWatcher>
#include <QObject>
#include <QPointer>
#include <QSettings>
#include <QTimer>
#include <QUrl>
#include <QVariant>
#include <memory>

class QQuickTextDocument;
class QLockFile;
class QQuickItem;
class SpellHighlighter;
class QTextCursor;
Q_MOC_INCLUDE("QQuickTextDocument")

class Writer final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString title READ title NOTIFY changed)
    Q_PROPERTY(QString path READ path NOTIFY changed)
    Q_PROPERTY(QString id READ id NOTIFY changed)
    Q_PROPERTY(QString fileFormat READ fileFormat NOTIFY changed)
    Q_PROPERTY(QString noteId READ noteId NOTIFY changed)
    Q_PROPERTY(QString noteRevision READ noteRevision NOTIFY changed)
    Q_PROPERTY(bool rich READ rich NOTIFY changed)
    Q_PROPERTY(bool dirty READ dirty NOTIFY changed)
    Q_PROPERTY(QStringList collections READ collections NOTIFY documentsChanged)
    Q_PROPERTY(bool managed READ managed NOTIFY changed)
    Q_PROPERTY(bool requiresSaveConsent READ requiresSaveConsent NOTIFY changed)
    Q_PROPERTY(QVariantMap currentMetadata READ currentMetadata NOTIFY changed)
    Q_PROPERTY(bool spellAvailable READ spellAvailable NOTIFY settingsChanged)
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(QVariantList documents READ documents NOTIFY documentsChanged)
    Q_PROPERTY(QVariantList recoveries READ recoveries NOTIFY recoveriesChanged)
    Q_PROPERTY(QVariantList versions READ versions NOTIFY versionsChanged)
    Q_PROPERTY(QVariantMap stats READ stats NOTIFY statsChanged)
    Q_PROPERTY(QVariantMap selectionStats READ selectionStats NOTIFY selectionStatsChanged)
    Q_PROPERTY(QVariantMap format READ format NOTIFY formatChanged)
    Q_PROPERTY(QVariantMap productivity READ productivity NOTIFY productivityChanged)
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY settingsChanged)
    Q_PROPERTY(QStringList languages READ languages NOTIFY settingsChanged)
public:
    explicit Writer(QObject *parent = nullptr);
    ~Writer() override;

    QString title() const { return m_title; }
    QString path() const { return m_path; }
    QString id() const { return m_id; }
    QString fileFormat() const { return storage::name(m_format); }
    QString noteId() const { return m_noteId; }
    QString noteRevision() const { return m_noteRevision; }
    bool rich() const { return m_format != storage::Format::Text; }
    bool dirty() const;
    QString status() const { return m_status; }
    QVariantList documents() const { return m_documents; }
    QVariantList recoveries() const;
    QStringList collections() const { return m_collections; }
    bool managed() const;
    bool requiresSaveConsent() const;
    QVariantMap currentMetadata() const { return m_entry.toVariantMap(); }
    bool spellAvailable() const;
    QVariantList versions() const;
    QVariantMap stats() const;
    QVariantMap selectionStats() const { return m_selectionStats; }
    QVariantMap format() const;
    QVariantMap productivity() const { return m_productivity; }
    QVariantMap settings() const { return m_settings; }
    QStringList languages() const;

    Q_INVOKABLE void attach(QQuickTextDocument *quick);
    Q_INVOKABLE void selection(int anchor, int position);
    Q_INVOKABLE bool create(const QString &templateName);
    Q_INVOKABLE bool open(const QUrl &url);
    Q_INVOKABLE bool openManaged(const QString &id);
    Q_INVOKABLE bool rename(const QString &title);
    Q_INVOKABLE bool save(bool allowConversion = false);
    Q_INVOKABLE bool saveAs(const QUrl &url, bool adopt);
    Q_INVOKABLE bool duplicate();
    Q_INVOKABLE bool metadata(const QString &collection, const QString &commaTags, bool favorite);
    Q_INVOKABLE bool trash(const QString &id, bool move);
    Q_INVOKABLE void search(const QString &query, const QString &scope, const QString &order);
    Q_INVOKABLE bool restoreDraft(const QString &key);
    Q_INVOKABLE bool discardDraft(const QString &key);
    Q_INVOKABLE QString revision(const QString &key) const;
    Q_INVOKABLE bool restoreRevision(const QString &key);
    Q_INVOKABLE void apply(const QString &kind, const QString &value = {});
    Q_INVOKABLE QVariantMap find(const QString &term, int from, bool backward = false) const;
    Q_INVOKABLE bool replace(const QString &term, const QString &replacement, int from, bool all);
    Q_INVOKABLE void setting(const QString &key, const QVariant &value);
    Q_INVOKABLE bool note(const QString &title, const QString &text, const QString &noteId, const QString &revision);
    Q_INVOKABLE void confirmNote(const QVariantMap &row);
    Q_INVOKABLE void paste();
    Q_INVOKABLE QStringList spellSuggestions(int pos) const;
    Q_INVOKABLE bool spellMisspelled(int pos) const;
    Q_INVOKABLE void spellReplace(int pos, const QString &value);
    Q_INVOKABLE void spellAdd(int pos);
    Q_INVOKABLE void spellIgnore(int pos);
    Q_INVOKABLE void startActivity(bool active);
    Q_INVOKABLE bool preserveDraft();
    Q_INVOKABLE void setDiscardOnSwitch(bool discard) { m_discardOnSwitch = discard; }
    Q_INVOKABLE void abandon();

public slots:
    void suspended(bool sleeping);

signals:
    void changed();
    void documentChanged();
    void documentsChanged();
    void recoveriesChanged();
    void versionsChanged();
    void statsChanged();
    void selectionStatsChanged();
    void settingsChanged();
    void formatChanged();
    void productivityChanged();

private:
    bool loadPath(const QString &path, const QString &id, const QJsonObject &entry);
    bool makeManaged(const QString &title, const QString &text, storage::Format input, const QString &fromNote = {});
    void switchDocument(const QString &path, const QString &id, const QString &title,
                        storage::Format format, const storage::Source &source, const QJsonObject &entry,
                        const QString &noteId = {}, const QString &noteRevision = {});
    bool updateEntry(const QString &id, const QJsonObject &values, bool create = false);
    void refreshLibrary();
    void updateWritingHistory();
    void accountWords(qint64 current);
    void refreshStatistics();
    void refreshSelection();
    void refreshProductivity();
    void setSelectionStatistics(QVariantMap out);
    void activityEdit(int offset, int removed, int added);
    void setStatus(const QString &status);
    bool error(const QString &message);
    bool snapshot(const QString &content, storage::Format format, bool automatic);
    bool saveInternal(bool automatic, bool allowConversion = false);
    bool prepareSwitch();
    void removeCurrentDraft();
    QTextCursor cursor() const;
    QTextCursor spellingWord(int pos) const;
    QString indexPath() const;
    QString draftPath(const QString &key) const;
    QString historyPath() const;
    QString historyFile(const QString &key) const;

private slots:
    void syncEditorFont();

private:

    QSettings m_preferences;
    WriterDocument m_document;
    QPointer<QQuickItem> m_editor;
    SpellHighlighter *m_spell = nullptr;
    WritingSession m_session;
    QFileSystemWatcher m_watcher;
    QFutureWatcher<QVariantMap> m_analysis, m_selectedAnalysis;
    quint64 m_generation = 0, m_analysisGeneration = 0, m_selectionGeneration = 0, m_selectedGeneration = 0;
    bool m_analysisPending = false, m_selectedPending = false;
    QTimer m_analyzeLater, m_selectLater, m_recoverLater, m_saveLater, m_productivityTimer;
    QStringList m_collections;
    QElapsedTimer m_lastActivity;
    QVariantList m_daily;
    qint64 m_priorDocumentSeconds = 0, m_priorTodaySeconds = 0, m_priorTodayWords = 0;
    bool m_active = false;
    QVariantMap m_settings, m_stats, m_selectionStats, m_productivity;
    QVariantList m_documents;
    QJsonObject m_entry;
    storage::Source m_source;
    storage::Format m_format = storage::Format::Html;
    QString m_id, m_path, m_title, m_noteId, m_noteRevision, m_status, m_query, m_scope, m_order;
    QString m_draftKey;
    std::unique_ptr<QLockFile> m_draftLock;
    int m_anchor = 0, m_position = 0;
    QString m_baselineText;
    qint64 m_wordCount = 0;
    int m_pendingPastes = 0;
    bool m_loading = false, m_trackNext = false, m_discardOnSwitch = false;
};
