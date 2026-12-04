// SPDX-License-Identifier: GPL-3.0-or-later
#include "writer.h"
#include "spell.h"

#include <QClipboard>
#include <QDir>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QFont>
#include <QGuiApplication>
#include <QQuickItem>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextList>

using namespace Qt::StringLiterals;
namespace {
QString alignmentName(Qt::Alignment flags)
{
    if (flags & Qt::AlignHCenter) return u"center"_s;
    if (flags & Qt::AlignRight) return u"right"_s;
    if (flags & Qt::AlignJustify) return u"justify"_s;
    return u"left"_s;
}

QString listName(const QTextList *list)
{
    if (!list) return u"none"_s;
    const auto style = list->format().style();
    return style == QTextListFormat::ListDisc || style == QTextListFormat::ListCircle
        || style == QTextListFormat::ListSquare ? u"bullet"_s : u"number"_s;
}

QObject *nativeSelection(const QQuickItem *editor)
{
    return editor ? editor->property("cursorSelection").value<QObject *>() : nullptr;
}
}

QTextCursor Writer::cursor() const
{
    QTextCursor cur(const_cast<WriterDocument *>(&m_document));
    const auto last = m_document.characterCount() - 1;
    cur.setPosition(qBound(0, m_anchor, last));
    cur.setPosition(qBound(0, m_position, last), QTextCursor::KeepAnchor);
    return cur;
}

void Writer::selection(int anchor, int position)
{
    if (m_loading || (anchor == m_anchor && position == m_position)) return;
    m_anchor = anchor;
    m_position = position;
    ++m_selectionGeneration;
    emit formatChanged();
    m_selectLater.start();
}

QVariantMap Writer::format() const
{
    const auto cur = cursor();
    const auto chars = cur.charFormat();
    const auto native = nativeSelection(m_editor);
    const auto font = !cur.hasSelection() && native ? native->property("font").value<QFont>() : chars.font();
    const auto block = cur.blockFormat();
    return {{u"bold"_s, font.bold()}, {u"italic"_s, font.italic()}, {u"underline"_s, font.underline()},
        {u"strike"_s, font.strikeOut()}, {u"heading"_s, block.headingLevel()}, {u"indent"_s, block.indent()},
        {u"list"_s, listName(cur.currentList())}, {u"align"_s, alignmentName(block.alignment())},
        {u"quote"_s, block.hasProperty(QTextFormat::BlockQuoteLevel) && block.intProperty(QTextFormat::BlockQuoteLevel) > 0},
        {u"link"_s, chars.anchorHref()}};
}

void Writer::apply(const QString &kind, const QString &value)
{
    if (!rich()) return;
    auto cur = cursor();
    if (kind == u"bold" || kind == u"italic" || kind == u"underline" || kind == u"strike") {
        const bool enabled = !format().value(kind).toBool();
        if (!cur.hasSelection()) {
            if (auto *native = nativeSelection(m_editor)) {
                auto font = native->property("font").value<QFont>();
                if (kind == u"bold") font.setBold(enabled);
                if (kind == u"italic") font.setItalic(enabled);
                if (kind == u"underline") font.setUnderline(enabled);
                if (kind == u"strike") font.setStrikeOut(enabled);
                native->setProperty("font", font);
            }
        } else {
            QTextCharFormat change;
            if (kind == u"bold") change.setFontWeight(enabled ? QFont::Bold : QFont::Normal);
            if (kind == u"italic") change.setFontItalic(enabled);
            if (kind == u"underline") change.setFontUnderline(enabled);
            if (kind == u"strike") change.setFontStrikeOut(enabled);
            cur.mergeCharFormat(change);
        }
    } else if (kind == u"link") {
        const QUrl url(value.trimmed(), QUrl::StrictMode);
        if (!value.isEmpty() && (!url.isValid() || (url.scheme() != u"https" && url.scheme() != u"http" && url.scheme() != u"mailto"))) {
            error(u"Use um endereço https://, http:// ou mailto:."_s);
            return;
        }
        if (!cur.hasSelection()) cur.select(QTextCursor::WordUnderCursor);
        if (!cur.hasSelection()) return;
        QTextCharFormat change;
        change.setAnchor(!value.isEmpty());
        change.setAnchorHref(url.toString());
        change.setFontUnderline(!value.isEmpty());
        cur.mergeCharFormat(change);
    } else {
        const auto first = m_document.findBlock(cur.selectionStart());
        const auto last = m_document.findBlock(qMax(cur.selectionStart(), cur.selectionEnd() - 1));
        if (kind == u"list" && value != u"none") {
            QTextListFormat list;
            list.setStyle(value == u"number" ? QTextListFormat::ListDecimal : QTextListFormat::ListDisc);
            list.setIndent(qMax(1, cur.blockFormat().indent() + 1));
            cur.setPosition(first.position());
            cur.setPosition(last.position() + qMax(0, last.length() - 1), QTextCursor::KeepAnchor);
            cur.createList(list);
        } else {
            const auto selection = format();
            cur.beginEditBlock();
            for (auto block = first; block.isValid(); block = block.next()) {
                auto f = block.blockFormat();
                if (kind == u"align") {
                    f.setAlignment(value == u"right" ? Qt::AlignRight : value == u"center" ? Qt::AlignHCenter
                        : value == u"justify" ? Qt::AlignJustify : Qt::AlignLeft);
                } else if (kind == u"heading") {
                    const int level = qBound(0, value.toInt(), 3);
                    f.setHeadingLevel(level);
                    QTextCharFormat heading;
                    heading.setFontWeight(level ? QFont::Bold : QFont::Normal);
                    heading.setProperty(QTextFormat::FontSizeAdjustment, level == 1 ? 3 : level == 2 ? 2 : level == 3 ? 1 : 0);
                    QTextCursor line(block);
                    line.movePosition(QTextCursor::EndOfBlock, QTextCursor::KeepAnchor);
                    line.mergeCharFormat(heading);
                    line.mergeBlockCharFormat(heading);
                } else if (kind == u"quote") {
                    const bool enabled = !selection.value(u"quote"_s).toBool();
                    f.setProperty(QTextFormat::BlockQuoteLevel, enabled ? 1 : 0);
                    f.setIndent(qMax(0, f.indent() + (enabled ? 1 : -1)));
                } else if (kind == u"indent") {
                    f.setIndent(qBound(0, f.indent() + qBound(-1, value.toInt(), 1), 12));
                } else if (kind == u"list") {
                    if (auto *list = QTextCursor(block).currentList()) list->remove(block);
                    if (block == last) break;
                    continue;
                } else break;
                QTextCursor line(block);
                line.setBlockFormat(f);
                if (block == last) break;
            }
            cur.endEditBlock();
        }
    }
    emit formatChanged();
}

QVariantMap Writer::find(const QString &term, int from, bool backward) const
{
    if (term.isEmpty()) return {};
    const auto flags = backward ? QTextDocument::FindBackward : QTextDocument::FindFlags{};
    const auto end = m_document.characterCount() - 1;
    auto match = m_document.find(term, qBound(0, from, end), flags);
    if (match.isNull()) match = m_document.find(term, backward ? end : 0, flags);
    if (match.isNull()) return {};
    return {{u"start"_s, match.selectionStart()}, {u"end"_s, match.selectionEnd()}};
}

bool Writer::replace(const QString &term, const QString &replacement, int from, bool all)
{
    if (term.isEmpty()) return false;
    auto cur = cursor();
    if (!all) {
        if (cur.selectedText().compare(term, Qt::CaseInsensitive) != 0) {
            const auto match = find(term, from);
            if (match.isEmpty()) return false;
            cur.setPosition(match.value(u"start"_s).toInt());
            cur.setPosition(match.value(u"end"_s).toInt(), QTextCursor::KeepAnchor);
        }
        cur.insertText(replacement);
        if (m_editor) m_editor->setProperty("cursorPosition", cur.position());
        return true;
    }
    auto step = m_document.find(term);
    if (step.isNull()) return false;
    cur.beginEditBlock();
    do {
        step.insertText(replacement);
        step = m_document.find(term, step.position());
    } while (!step.isNull());
    cur.endEditBlock();
    return true;
}

void Writer::paste()
{
    const auto text = QGuiApplication::clipboard()->text();
    if (text.isEmpty()) return;
    m_pendingPastes += textMetrics(text).value(u"words"_s).toInt();
    auto cur = cursor();
    if (m_editor) {
        const int position = m_editor->property("cursorPosition").toInt();
        const int start = m_editor->property("selectionStart").toInt();
        const int end = m_editor->property("selectionEnd").toInt();
        cur.setPosition(position == start ? end : start);
        cur.setPosition(position, QTextCursor::KeepAnchor);
    }
    cur.insertText(text);
    if (m_editor) m_editor->setProperty("cursorPosition", cur.position());
}

QStringList Writer::languages() const { return m_spell->languages(); }
bool Writer::spellAvailable() const { return m_spell->available(); }

QTextCursor Writer::spellingWord(int pos) const
{
    return SpellHighlighter::wordAt(const_cast<WriterDocument *>(&m_document), pos);
}

QStringList Writer::spellSuggestions(int pos) const { return m_spell->suggestions(spellingWord(pos).selectedText()); }
bool Writer::spellMisspelled(int pos) const { return m_spell->isMisspelled(spellingWord(pos).selectedText()); }

void Writer::spellReplace(int pos, const QString &value)
{
    auto word = spellingWord(pos);
    if (word.hasSelection() && !value.isEmpty()) word.insertText(value);
}

void Writer::spellAdd(int pos) { m_spell->addPersonal(spellingWord(pos).selectedText()); }
void Writer::spellIgnore(int pos) { m_spell->ignoreForSession(spellingWord(pos).selectedText()); }

void Writer::setting(const QString &key, const QVariant &value)
{
    auto it = m_settings.find(key);
    if (it == m_settings.end()) return;
    QVariant updated = value;
    if (key == u"directory") {
        const auto local = value.toUrl().toLocalFile();
        const auto path = local.isEmpty() ? value.toString() : local;
        if (!QDir::isAbsolutePath(path)) { error(u"Escolha um diretório local absoluto."_s); return; }
        updated = QDir::cleanPath(path);
    } else if (!updated.convert(it.value().metaType())) return;
    if (updated.typeId() == QMetaType::Int) {
        const int n = updated.toInt();
        if (key == u"fontSize" || key == u"size") updated = qBound(10, n, 46);
        else if (key == u"width") updated = qBound(340, n, 1400);
        else if (key == u"zoom") updated = qBound(60, n, 200);
        else if (key == u"retention") updated = qBound(1, n, 100);
        else if (key == u"idle" || key == u"saveInterval") updated = qBound(5, n, 600);
        else updated = qBound(0, n, 1000000);
    }
    if (updated == it.value()) return;
    it.value() = updated;
    m_preferences.setValue(key, updated);
    if (key == u"language" || key == u"spell") {
        m_spell->setLanguage(m_settings.value(u"spell"_s).toBool() ? m_settings.value(u"language"_s).toString() : QString());
    } else if (key == u"track" || key == u"paused") {
        if (key == u"track") m_session.setEnabled(updated.toBool());
        else m_session.setPaused(updated.toBool());
        if (!m_settings.value(u"track"_s).toBool() || m_settings.value(u"paused"_s).toBool()) {
            m_productivityTimer.stop();
            m_lastActivity.invalidate();
            m_session.save();
        }
        refreshProductivity();
    } else if (key == u"idle") {
        m_session.setIdleSeconds(updated.toInt());
    } else if (key == u"saveInterval") {
        m_saveLater.setInterval(1000 * updated.toInt());
    } else if (key == u"autosave" && !updated.toBool()) m_saveLater.stop();
    emit settingsChanged();
}
