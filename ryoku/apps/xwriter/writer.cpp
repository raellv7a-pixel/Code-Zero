// SPDX-License-Identifier: GPL-3.0-or-later
#include "writer.h"
#include "spell.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFont>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLockFile>
#include <QQuickItem>
#include <QQuickTextDocument>
#include <QStandardPaths>
#include <QTextCursor>
#include <algorithm>
#include <utility>

using namespace Qt::StringLiterals;
using storage::Format;
namespace {
QString field(const QJsonObject &row, QLatin1StringView key) { return row.value(key).toString(); }

bool privateContent(const QJsonObject &row, Format &format, QString &content)
{
    const auto text = row.value("content"_L1);
    if (!text.isString()) return false;
    const auto name = field(row, "format"_L1);
    if (name == u"text") format = Format::Text;
    else if (name == u"markdown") format = Format::Markdown;
    else if (name == u"html") format = Format::Html;
    else return false;
    content = text.toString();
    return true;
}

std::unique_ptr<QLockFile> claimDraft(const QString &path)
{
    auto lock = std::make_unique<QLockFile>(storage::lockPath(path));
    lock->setStaleLockTime(0); // A live editor may own a recovered draft indefinitely.
    return lock->tryLock() ? std::move(lock) : nullptr;
}

QString libraryDefault()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation)).filePath(u"X Writer"_s);
}

QString model(const QString &name)
{
    if (name == u"story") return u"# Conto\n\n## Abertura\n\n## Travessia\n\n## Desfecho\n"_s;
    if (name == u"article") return u"# Artigo\n\n## Introdução\n\n## Desenvolvimento\n\n## Conclusão\n"_s;
    if (name == u"script") return u"# Roteiro de vídeo\n\n## Gancho\n\n## Cena 1\n\n## Encerramento\n"_s;
    if (name == u"diary") return u"# Diário\n\n## Hoje\n\n## O que ficou comigo\n"_s;
    if (name == u"project") return u"# Planejamento de projeto\n\n## Objetivo\n\n## Próximas ações\n\n- \n"_s;
    if (name == u"ideas") return u"# Lista de ideias\n\n- Primeira ideia\n"_s;
    return {};
}

QVariantList privateRows(const QDir &dir, const QString &current = {})
{
    QVariantList out;
    for (const auto &name : dir.entryList({u"*.json"_s}, QDir::Files | QDir::NoSymLinks, QDir::Name | QDir::Reversed)) {
        const auto key = name.chopped(5);
        if (key == current) continue;
        QString error;
        auto row = storage::readObject(dir.filePath(name), error);
        if (row.isEmpty()) continue;
        row.remove(u"content"_s);
        row.insert(u"key"_s, key);
        out.append(row.toVariantMap());
    }
    std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(u"date"_s).toString() > b.toMap().value(u"date"_s).toString();
    });
    return out;
}

bool acceptableKey(const QString &key) { return storage::validId(key); }
}

Writer::Writer(QObject *parent) : QObject(parent), m_draftKey(storage::uuid())
{
    m_settings = {{u"font"_s, QString{}}, {u"size"_s, 17}, {u"zoom"_s, 100}, {u"width"_s, 690},
        {u"directory"_s, libraryDefault()}, {u"wrap"_s, true}, {u"autosave"_s, true}, {u"saveInterval"_s, 20},
        {u"history"_s, true}, {u"retention"_s, 20}, {u"language"_s, u"pt_BR"_s}, {u"spell"_s, true},
        {u"focusTypewriter"_s, false}, {u"stats"_s, true}, {u"track"_s, true}, {u"paused"_s, false}, {u"idle"_s, 30},
        {u"goalWords"_s, 0}, {u"goalDaily"_s, 0}, {u"goalMinutes"_s, 0}, {u"followTheme"_s, true}};
    for (auto it = m_settings.begin(); it != m_settings.end(); ++it) {
        const auto fallback = it.value();
        auto stored = m_preferences.value(it.key(), fallback);
        if (stored.convert(fallback.metaType())) it.value() = stored;
    }
    m_title = u"Sem título"_s;
    m_status = u"Novo documento"_s;
    m_scope = u"all"_s;
    m_order = u"edited"_s;
    m_spell = new SpellHighlighter(&m_document);
    m_spell->setLanguage(m_settings.value(u"spell"_s).toBool() ? m_settings.value(u"language"_s).toString() : QString());
    m_session.setEnabled(m_settings.value(u"track"_s).toBool());
    m_session.setPaused(m_settings.value(u"paused"_s).toBool());
    m_session.setIdleSeconds(m_settings.value(u"idle"_s).toInt());
    m_session.startDocument(m_draftKey);

    for (auto *timer : {&m_analyzeLater, &m_selectLater, &m_recoverLater, &m_saveLater})
        timer->setSingleShot(true);
    m_analyzeLater.setInterval(260);
    m_selectLater.setInterval(150);
    m_recoverLater.setInterval(900);
    m_saveLater.setInterval(1000 * m_settings.value(u"saveInterval"_s).toInt());
    m_productivityTimer.setInterval(1000);
    connect(&m_analyzeLater, &QTimer::timeout, this, &Writer::refreshStatistics);
    connect(&m_selectLater, &QTimer::timeout, this, &Writer::refreshSelection);
    connect(&m_recoverLater, &QTimer::timeout, this, &Writer::preserveDraft);
    connect(&m_saveLater, &QTimer::timeout, this, [this] { saveInternal(true); });
    connect(&m_productivityTimer, &QTimer::timeout, this, &Writer::refreshProductivity);
    connect(&m_analysis, &QFutureWatcher<QVariantMap>::finished, this, [this] {
        m_analysisPending = false;
        if (m_analysisGeneration == m_generation) {
            m_stats = m_analysis.result();
            const auto base = m_stats.take(u"_baseWords"_s);
            if (!m_baselineText.isEmpty()) {
                m_wordCount = base.isValid() ? base.toLongLong() : m_stats.value(u"words"_s).toLongLong();
                m_baselineText.clear();
            }
            accountWords(m_stats.value(u"words"_s).toLongLong());
            refreshProductivity();
            emit statsChanged();
        } else if (!m_analyzeLater.isActive()) {
            refreshStatistics();
        }
    });
    connect(&m_selectedAnalysis, &QFutureWatcher<QVariantMap>::finished, this, [this] {
        m_selectedPending = false;
        if (m_selectedGeneration == m_selectionGeneration)
            setSelectionStatistics(m_selectedAnalysis.result());
        else if (!m_selectLater.isActive())
            refreshSelection();
    });
    connect(&m_document, &QTextDocument::contentsChange, this, &Writer::activityEdit);
    connect(&m_document, &QTextDocument::contentsChanged, this, [this] {
        if (m_loading) return;
        ++m_generation;
        ++m_selectionGeneration;
        m_analyzeLater.start();
        m_selectLater.start();
        if (dirty()) {
            if (!m_recoverLater.isActive()) m_recoverLater.start();
            if (!m_saveLater.isActive() && m_settings.value(u"autosave"_s).toBool() && managed())
                m_saveLater.start();
            setStatus(u"Editado"_s);
        } else if (m_status == u"Editado") {
            m_saveLater.stop();
            m_recoverLater.stop();
            removeCurrentDraft();
            setStatus(m_noteId.isEmpty() ? (m_path.isEmpty() ? u"Novo documento"_s : u"Salvo"_s) : u"Nota da shell"_s);
        }
        emit formatChanged();
        emit changed();
    });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &path) {
        if (path == storage::dataDirectory()) refreshLibrary();
        else emit recoveriesChanged();
    });
    const auto drafts = QDir(storage::stateDirectory()).filePath(u"drafts"_s);
    QDir().mkpath(drafts);
    m_watcher.addPaths({storage::dataDirectory(), drafts});
    refreshLibrary();
    refreshStatistics();
    updateWritingHistory();
    refreshProductivity();
}

Writer::~Writer()
{
    preserveDraft();
    m_session.setFocused(false);
    m_session.save();
}

bool Writer::dirty() const { return m_document.isModified(); }

bool Writer::managed() const
{
    return !m_id.isEmpty() && field(m_entry, "id"_L1) == m_id && field(m_entry, "path"_L1) == m_path
        && !m_entry.value("external"_L1).toBool() && !m_entry.value("trashed"_L1).toBool();
}

bool Writer::requiresSaveConsent() const
{
    return dirty() && !m_path.isEmpty() && (m_format == Format::Markdown || (m_format == Format::Html && !managed()));
}

void Writer::attach(QQuickTextDocument *quick)
{
    if (!quick) return;
    m_editor = qobject_cast<QQuickItem *>(quick->parent());
    if (m_editor) connect(m_editor, SIGNAL(fontChanged(QFont)), this, SLOT(syncEditorFont()), Qt::UniqueConnection);
    if (quick->textDocument() != &m_document)
        quick->setTextDocument(&m_document);
    syncEditorFont();
}

void Writer::syncEditorFont()
{
    if (!m_editor) return;
    const auto font = m_editor->property("font").value<QFont>();
    if (font != m_document.defaultFont()) m_document.setDefaultFont(font);
}

void Writer::setStatus(const QString &status)
{
    if (m_status == status) return;
    m_status = status;
    emit changed();
}

bool Writer::error(const QString &message)
{
    setStatus(u"Falha: %1"_s.arg(message));
    return false;
}

QString Writer::indexPath() const { return QDir(storage::dataDirectory()).filePath(u"library.json"_s); }

QString Writer::draftPath(const QString &key) const
{
    return QDir(storage::stateDirectory()).filePath(u"drafts/"_s + key + u".json"_s);
}

QString Writer::historyPath() const
{
    const auto key = m_id.isEmpty() ? (m_path.isEmpty() ? QString{} : QString::fromLatin1(storage::version(m_path.toUtf8()).toHex())) : m_id;
    return key.isEmpty() ? QString{} : QDir(storage::stateDirectory()).filePath(u"history/"_s + key);
}

QString Writer::historyFile(const QString &key) const { return QDir(historyPath()).filePath(key + u".json"_s); }

QVariantList Writer::recoveries() const { return privateRows(QFileInfo(draftPath(m_draftKey)).dir(), m_draftKey); }

QVariantList Writer::versions() const
{
    const auto dir = historyPath();
    return dir.isEmpty() ? QVariantList{} : privateRows(QDir(dir));
}

bool Writer::prepareSwitch() { return m_discardOnSwitch || preserveDraft(); }

void Writer::switchDocument(const QString &path, const QString &id, const QString &title, Format format,
                            const storage::Source &source, const QJsonObject &entry,
                            const QString &noteId, const QString &noteRevision)
{
    if (m_discardOnSwitch) removeCurrentDraft();
    if (m_trackNext) accountWords(textMetrics(m_document.toPlainText()).value(u"words"_s).toLongLong());
    m_session.startDocument(!id.isEmpty() ? id : !noteId.isEmpty() ? u"note:"_s + noteId : storage::uuid());
    m_loading = true;
    m_recoverLater.stop();
    m_saveLater.stop();
    m_draftLock.reset();
    m_draftKey = storage::uuid();
    m_id = id;
    m_path = path;
    m_title = title;
    m_format = format;
    m_source = source;
    m_entry = entry;
    m_noteId = noteId;
    m_noteRevision = noteRevision;
    m_anchor = m_position = m_pendingPastes = 0;
    storage::render(m_document, source.text, format);
    m_baselineText = m_document.toPlainText();
    m_wordCount = 0;
    if (m_editor) m_editor->setProperty("cursorPosition", 0);
    m_loading = false;
    m_status = noteId.isEmpty() ? u"Salvo"_s : u"Nota da shell"_s;
    m_stats.clear();
    ++m_generation;
    ++m_selectionGeneration;
    m_analyzeLater.start();
    refreshSelection();
    updateWritingHistory();
    refreshProductivity();
    emit statsChanged();
    emit documentChanged();
    emit changed();
    emit formatChanged();
    emit versionsChanged();
    emit recoveriesChanged();
}

bool Writer::updateEntry(const QString &id, const QJsonObject &values, bool create)
{
    QString why;
    bool found = false;
    QJsonObject updated;
    const bool ok = storage::changeObject(indexPath(), [&](QJsonObject &library) {
        if (!create && !library.value(id).isObject()) return false;
        updated = library.value(id).toObject();
        for (auto it = values.begin(); it != values.end(); ++it) updated.insert(it.key(), it.value());
        library.insert(id, updated);
        found = true;
        return true;
    }, why);
    if (!ok || !found) return error(ok ? u"Documento não encontrado."_s : why);
    if (m_id == id) m_entry = updated;
    refreshLibrary();
    return true;
}

bool Writer::makeManaged(const QString &title, const QString &text, Format input, const QString &fromNote)
{
    if (!prepareSwitch()) return false;
    const auto directory = m_settings.value(u"directory"_s).toString();
    if (!QDir().mkpath(directory)) return error(u"Não foi possível criar o diretório de documentos."_s);
    const auto id = storage::uuid();
    const auto path = storage::localPath(QUrl::fromLocalFile(QDir(directory).filePath(id + u".html"_s)));
    if (path.isEmpty()) return error(u"Diretório de documentos inválido."_s);
    WriterDocument newDoc;
    storage::render(newDoc, text, input);
    newDoc.setMetaInformation(QTextDocument::DocumentTitle, title);
    const auto content = storage::serialize(newDoc, Format::Html);
    const auto bytes = content.toUtf8();
    QString why;
    if (!storage::save(path, bytes, {}, why)) return error(why);
    const auto now = storage::timestamp();
    QJsonObject entry{{u"id"_s, id}, {u"title"_s, title}, {u"path"_s, path},
        {u"created"_s, now}, {u"modified"_s, now}, {u"accessed"_s, now}, {u"note"_s, fromNote},
        {u"trashed"_s, false}, {u"favorite"_s, false}, {u"tags"_s, QJsonArray{}}};
    if (!updateEntry(id, entry, true)) {
        // Keep the portable document even if the catalog could not be updated.
        const auto failure = m_status;
        switchDocument(path, {}, title, Format::Html, storage::Source{content, storage::version(bytes)}, {});
        setStatus(failure + u" Arquivo salvo em %1"_s.arg(path));
        return false;
    }
    switchDocument(path, id, title, Format::Html, storage::Source{content, storage::version(bytes)}, entry);
    return true;
}

bool Writer::create(const QString &templateName)
{
    return makeManaged(u"Sem título"_s, model(templateName), Format::Markdown);
}

bool Writer::loadPath(const QString &path, const QString &id, const QJsonObject &entry)
{
    storage::Source source;
    Format format;
    QString why;
    if (!storage::format(path, format)) return error(u"Escolha um arquivo TXT, Markdown ou HTML."_s);
    if (!storage::load(path, source, why)) return error(why);
    if (!prepareSwitch()) return false;
    QString title = field(entry, "title"_L1);
    if (title.isEmpty()) title = QFileInfo(path).completeBaseName();
    switchDocument(path, id, title, format, source, entry);
    if (!id.isEmpty()) updateEntry(id, {{u"accessed"_s, storage::timestamp()}});
    return true;
}

bool Writer::open(const QUrl &url)
{
    const auto path = storage::localPath(url);
    if (path.isEmpty()) return error(u"Abra um arquivo local que não seja um link simbólico."_s);
    QString why;
    const auto library = storage::readObject(indexPath(), why);
    if (why.isEmpty()) {
        for (auto it = library.begin(); it != library.end(); ++it) {
            auto row = it.value().toObject();
            if (field(row, "path"_L1) == path && !row.value(u"trashed"_s).toBool())
                return loadPath(path, it.key(), row);
        }
    }
    if (!loadPath(path, {}, {})) return false;
    if (!why.isEmpty()) return true;
    const auto id = storage::uuid();
    const QFileInfo info(path);
    QJsonObject entry{{u"id"_s, id}, {u"title"_s, m_title}, {u"path"_s, path}, {u"external"_s, true},
        {u"created"_s, info.birthTime().toUTC().toString(Qt::ISODateWithMs)},
        {u"modified"_s, info.lastModified().toUTC().toString(Qt::ISODateWithMs)}, {u"accessed"_s, storage::timestamp()}};
    if (updateEntry(id, entry, true)) {
        m_id = id;
        m_entry = std::move(entry);
        m_session.startDocument(id);
        emit changed();
        emit versionsChanged();
    }
    return true;
}

bool Writer::openManaged(const QString &id)
{
    if (!storage::validId(id)) return error(u"Identificador de documento inválido."_s);
    QString why;
    const auto row = storage::readObject(indexPath(), why).value(id).toObject();
    if (!why.isEmpty()) return error(why);
    if (row.isEmpty() || row.value(u"trashed"_s).toBool()) return error(u"Documento indisponível. Verifique a lixeira."_s);
    const auto path = storage::localPath(QUrl::fromLocalFile(field(row, "path"_L1)));
    if (path.isEmpty()) return error(u"Caminho de documento inválido."_s);
    return loadPath(path, id, row);
}

bool Writer::rename(const QString &title)
{
    const auto value = title.trimmed().left(180);
    if (value.isEmpty() || !m_noteId.isEmpty()) return false;
    if (m_id.isEmpty()) {
        m_title = value;
        return makeManaged(value, storage::serialize(m_document, m_format), m_format);
    }
    if (!updateEntry(m_id, {{u"title"_s, value}})) return false;
    m_title = value;
    emit changed();
    return true;
}

bool Writer::save(bool allowConversion) { return saveInternal(false, allowConversion); }

bool Writer::saveInternal(bool automatic, bool allowConversion)
{
    if (!m_noteId.isEmpty() || (automatic && !managed())) return false;
    if (m_path.isEmpty()) {
        const auto previous = m_draftKey;
        const bool saved = makeManaged(m_title, storage::serialize(m_document, m_format), m_format);
        if (m_draftKey != previous && QFile::exists(draftPath(previous))) {
            if (auto lock = claimDraft(draftPath(previous)); lock && QFile::remove(draftPath(previous)))
                emit recoveriesChanged();
        }
        return saved;
    }
    if (!dirty()) return true;
    if (requiresSaveConsent() && !allowConversion)
        return error(u"Confirme a conversão ou exporte uma cópia para preservar o original."_s);
    if (managed()) m_document.setMetaInformation(QTextDocument::DocumentTitle, m_title);
    const auto content = storage::serialize(m_document, m_format);
    const auto bytes = storage::encode(content, m_source.encoding, m_source.newline);
    setStatus(u"Salvando…"_s);
    QString why;
    if (!storage::save(m_path, bytes, m_source.version, why)) {
        const bool kept = preserveDraft();
        return error(why + (kept ? u" Rascunho recuperável preservado."_s : u" Não foi possível gravar o rascunho."_s));
    }
    const auto now = storage::timestamp();
    const bool catalogSaved = m_id.isEmpty() || updateEntry(m_id, {{u"modified"_s, now}});
    const bool history = snapshot(content, m_format, automatic);
    m_source.text = content;
    m_source.version = storage::version(bytes);
    m_document.setModified(false);
    m_saveLater.stop();
    m_recoverLater.stop();
    removeCurrentDraft();
    if (!catalogSaved)
        setStatus(u"Arquivo salvo; não foi possível atualizar a biblioteca."_s);
    else
        setStatus(history ? u"Salvo"_s : u"Salvo; não foi possível registrar a versão."_s);
    emit changed();
    emit statsChanged();
    return true;
}

bool Writer::saveAs(const QUrl &url, bool adopt)
{
    const auto path = storage::localPath(url);
    if (path.isEmpty()) return error(u"Escolha um destino local válido."_s);
    if (path == m_path) return error(u"Escolha outro arquivo para salvar uma cópia."_s);
    Format format;
    if (!storage::format(path, format)) return error(u"Use a extensão .txt, .md ou .html."_s);
    QString why;
    const auto text = storage::serialize(m_document, format);
    const auto bytes = text.toUtf8();
    if (!storage::save(path, bytes, {}, why)) return error(why);
    if (adopt && m_noteId.isEmpty()) {
        m_document.setModified(false);
        removeCurrentDraft();
        return open(QUrl::fromLocalFile(path));
    }
    setStatus(u"Cópia salva em %1"_s.arg(QFileInfo(path).fileName()));
    return true;
}

bool Writer::duplicate()
{
    return makeManaged(u"%1 (cópia)"_s.arg(m_title), storage::serialize(m_document, m_format), m_format, m_noteId);
}

bool Writer::metadata(const QString &collection, const QString &commaTags, bool favorite)
{
    QJsonArray tags;
    for (const auto &part : QStringView(commaTags).split(u',', Qt::SkipEmptyParts)) {
        const auto tag = part.trimmed().left(80).toString();
        if (!tag.isEmpty() && !tags.contains(tag)) tags.append(tag);
        if (tags.size() == 32) break;
    }
    return updateEntry(m_id, {{u"collection"_s, collection.trimmed().left(100)}, {u"tags"_s, tags}, {u"favorite"_s, favorite}});
}

bool Writer::trash(const QString &id, bool move)
{
    const auto ok = updateEntry(id, {{u"trashed"_s, move}});
    if (ok && id == m_id) {
        setStatus(move ? u"Movido para a lixeira. O arquivo foi preservado."_s : u"Restaurado"_s);
        emit changed();
    }
    return ok;
}

void Writer::search(const QString &query, const QString &scope, const QString &order)
{
    m_query = query.trimmed();
    m_scope = scope;
    m_order = order;
    refreshLibrary();
}

void Writer::refreshLibrary()
{
    QString why;
    const auto library = storage::readObject(indexPath(), why);
    if (!why.isEmpty()) { error(why); return; }
    const auto active = library.value(m_id).toObject();
    if (!active.isEmpty() && active != m_entry) {
        m_entry = active;
        m_title = field(active, "title"_L1);
        emit changed();
    }
    QVariantList rows;
    QStringList collections;
    for (auto it = library.begin(); it != library.end(); ++it) {
        const auto row = it.value().toObject();
        const bool trash = row.value(u"trashed"_s).toBool();
        const auto collection = field(row, "collection"_L1);
        if (!trash && !collection.isEmpty() && !collections.contains(collection)) collections.append(collection);
        if ((m_scope == u"trash") != trash) continue;
        if (m_scope == u"favorites" && !row.value(u"favorite"_s).toBool()) continue;
        if (m_scope == u"external" && !row.value(u"external"_s).toBool()) continue;
        if (m_scope.startsWith(u"collection:") && field(row, "collection"_L1) != QStringView(m_scope).sliced(11)) continue;
        if (!m_query.isEmpty() && !field(row, "title"_L1).contains(m_query, Qt::CaseInsensitive)
            && !field(row, "collection"_L1).contains(m_query, Qt::CaseInsensitive)
            && !QString::fromUtf8(QJsonDocument(row.value(u"tags"_s).toArray()).toJson(QJsonDocument::Compact)).contains(m_query, Qt::CaseInsensitive)) {
            const auto path = field(row, "path"_L1);
            storage::Source document;
            Format format;
            if (!storage::format(path, format) || !storage::load(path, document, why)) continue;
            if (format != Format::Text) {
                WriterDocument parsed;
                storage::render(parsed, document.text, format);
                if (!parsed.toPlainText().contains(m_query, Qt::CaseInsensitive)) continue;
            } else if (!document.text.contains(m_query, Qt::CaseInsensitive)) continue;
        }
        rows.append(row.toVariantMap());
    }
    const auto key = m_scope == u"recent" ? u"accessed"_s : m_order == u"created" ? u"created"_s : u"modified"_s;
    std::sort(rows.begin(), rows.end(), [&](const QVariant &a, const QVariant &b) {
        const auto lhs = a.toMap(), rhs = b.toMap();
        if (m_order == u"title" && m_scope != u"recent")
            return QString::localeAwareCompare(lhs.value(u"title"_s).toString(), rhs.value(u"title"_s).toString()) < 0;
        return lhs.value(key).toString() > rhs.value(key).toString();
    });
    if (m_scope == u"recent" && rows.size() > 40) rows.resize(40);
    std::sort(collections.begin(), collections.end());
    if (m_documents != rows || m_collections != collections) {
        m_documents = std::move(rows);
        m_collections = std::move(collections);
        emit documentsChanged();
    }
}

bool Writer::preserveDraft()
{
    if (!dirty()) return true;
    if (!m_draftLock) m_draftLock = claimDraft(draftPath(m_draftKey));
    if (!m_draftLock) return error(u"O rascunho está em uso em outra janela."_s);
    const QJsonObject row{{u"title"_s, m_title}, {u"id"_s, m_id}, {u"path"_s, m_path},
        {u"format"_s, fileFormat()}, {u"content"_s, storage::serialize(m_document, rich() ? Format::Html : Format::Text)},
        {u"base"_s, QString::fromLatin1(m_source.version.toHex())}, {u"date"_s, storage::timestamp()},
        {u"note"_s, m_noteId}, {u"noteRevision"_s, m_noteRevision}};
    QString why;
    if (storage::privateWrite(draftPath(m_draftKey), QJsonDocument(row).toJson(QJsonDocument::Compact), why)) return true;
    return error(u"Não foi possível preservar o rascunho: %1"_s.arg(why));
}

void Writer::abandon()
{
    m_document.setModified(false);
    m_saveLater.stop();
    m_recoverLater.stop();
    removeCurrentDraft();
    emit changed();
}

void Writer::removeCurrentDraft()
{
    if (m_draftLock && QFile::remove(draftPath(m_draftKey))) emit recoveriesChanged();
    m_draftLock.reset();
}

bool Writer::discardDraft(const QString &key)
{
    if (!acceptableKey(key)) return false;
    auto lock = claimDraft(draftPath(key));
    if (!lock) return error(u"O rascunho está em uso em outra janela."_s);
    if (!QFile::remove(draftPath(key))) return error(u"Não foi possível remover o rascunho."_s);
    emit recoveriesChanged();
    return true;
}

bool Writer::restoreDraft(const QString &key)
{
    if (!acceptableKey(key)) return false;
    auto lock = claimDraft(draftPath(key));
    if (!lock) return error(u"O rascunho está em uso em outra janela."_s);
    QString why;
    const auto row = storage::readObject(draftPath(key), why, false);
    if (!why.isEmpty()) return error(why);
    const auto path = storage::localPath(QUrl::fromLocalFile(field(row, "path"_L1)));
    const auto id = field(row, "id"_L1);
    Format format;
    QString draft;
    if (!privateContent(row, format, draft)) return error(u"Rascunho incompleto. A cópia de recuperação foi preservada."_s);
    storage::Source base;
    if (!path.isEmpty()) storage::load(path, base, why);
    base.version = QByteArray::fromHex(field(row, "base"_L1).toLatin1());
    base.text = draft;
    if (!prepareSwitch()) return false;
    switchDocument(path, storage::validId(id) ? id : QString{}, field(row, "title"_L1),
        format == Format::Markdown ? Format::Html : format, base, storage::readObject(indexPath(), why).value(id).toObject(),
        field(row, "note"_L1), field(row, "noteRevision"_L1));
    m_format = format;
    m_draftKey = key;
    m_draftLock = std::move(lock);
    m_document.setModified(true);
    setStatus(u"Rascunho recuperado. Revise antes de salvar."_s);
    emit changed();
    emit recoveriesChanged();
    return true;
}

bool Writer::snapshot(const QString &content, Format format, bool automatic)
{
    if (!m_settings.value(u"history"_s).toBool() || historyPath().isEmpty()) return true;
    QLockFile lock(storage::lockPath(historyPath()));
    if (!lock.tryLock()) return false;
    const auto rows = versions();
    if (!rows.isEmpty()) {
        const auto newest = rows.first().toMap();
        const auto date = QDateTime::fromString(newest.value(u"date"_s).toString(), Qt::ISODateWithMs);
        if (automatic && date.secsTo(QDateTime::currentDateTimeUtc()) < 300) return true;
        if (newest.value(u"digest"_s).toString() == QString::fromLatin1(storage::version(content.toUtf8()).toHex())) return true;
    }
    QDir().mkpath(historyPath());
    QString why;
    const auto key = storage::uuid();
    const QJsonObject row{{u"content"_s, content}, {u"format"_s, storage::name(format)}, {u"date"_s, storage::timestamp()},
        {u"digest"_s, QString::fromLatin1(storage::version(content.toUtf8()).toHex())},
        {u"words"_s, textMetrics(m_document.toPlainText()).value(u"words"_s).toDouble()}};
    if (!storage::privateWrite(historyFile(key), QJsonDocument(row).toJson(QJsonDocument::Compact), why)) return false;
    const int retained = m_settings.value(u"retention"_s).toInt();
    for (qsizetype i = qMax(0, retained - 1); i < rows.size(); ++i)
        QFile::remove(historyFile(rows[i].toMap().value(u"key"_s).toString()));
    emit versionsChanged();
    return true;
}

QString Writer::revision(const QString &key) const
{
    if (!acceptableKey(key) || historyPath().isEmpty()) return {};
    QString why;
    const auto row = storage::readObject(historyFile(key), why);
    Format format;
    QString content;
    if (!privateContent(row, format, content) || field(row, "digest"_L1) != QString::fromLatin1(storage::version(content.toUtf8()).toHex()))
        return {};
    WriterDocument snapshot;
    storage::render(snapshot, content, format);
    return snapshot.toPlainText();
}

bool Writer::restoreRevision(const QString &key)
{
    if (!acceptableKey(key) || historyPath().isEmpty()) return false;
    QString why;
    const auto row = storage::readObject(historyFile(key), why, false);
    if (!why.isEmpty()) return error(why);
    Format format;
    QString content;
    if (!privateContent(row, format, content) || field(row, "digest"_L1) != QString::fromLatin1(storage::version(content.toUtf8()).toHex()))
        return error(u"Versão incompleta ou alterada. A cópia no histórico foi preservada."_s);
    if (!snapshot(storage::serialize(m_document, m_format), m_format, false)) return error(u"Não foi possível preservar a versão atual."_s);
    if (!prepareSwitch()) return false;
    auto source = m_source;
    source.text = std::move(content);
    const auto destinationFormat = m_format;
    switchDocument(m_path, m_id, m_title, format, source, m_entry);
    m_format = destinationFormat;
    m_document.setModified(true);
    setStatus(u"Versão anterior restaurada. Salve para aplicar."_s);
    emit changed();
    return preserveDraft();
}

bool Writer::note(const QString &title, const QString &text, const QString &id, const QString &rev)
{
    if (!prepareSwitch()) return false;
    switchDocument({}, {}, title, Format::Text, storage::Source{text, {}}, {}, id, rev);
    return true;
}

void Writer::confirmNote(const QVariantMap &row)
{
    if (m_noteId.isEmpty() || row.value(u"id"_s).toString() != m_noteId) return;
    m_noteRevision = row.value(u"rev"_s).toString();
    m_title = row.value(u"title"_s).toString();
    if (m_document.toPlainText() == row.value(u"text"_s).toString()) {
        m_document.setModified(false);
        removeCurrentDraft();
        setStatus(u"Nota salva na shell"_s);
    }
    emit changed();
}
