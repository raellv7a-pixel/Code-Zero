// SPDX-License-Identifier: GPL-3.0-or-later
#include "writer.h"

#include <QDate>
#include <QTextCursor>
#include <QtConcurrentRun>

using namespace Qt::StringLiterals;

QVariantMap Writer::stats() const
{
    auto out = m_stats;
    out.insert(u"created"_s, m_entry.value(u"created"_s).toString());
    out.insert(u"modified"_s, m_entry.value(u"modified"_s).toString());
    return out;
}

void Writer::refreshStatistics()
{
    if (m_analysisPending) return;
    m_analysisPending = true;
    m_analysisGeneration = m_generation;
    auto text = m_document.toPlainText();
    // Opened text is needed separately only if edits raced first analysis.
    auto base = m_baselineText == text ? QString{} : m_baselineText;
    m_analysis.setFuture(QtConcurrent::run([text = std::move(text), base = std::move(base)] {
        auto report = textMetrics(text);
        if (!base.isEmpty()) report.insert(u"_baseWords"_s, textMetrics(base).value(u"words"_s));
        return report;
    }));
}

void Writer::refreshSelection()
{
    const auto cur = cursor();
    if (cur.selectionEnd() - cur.selectionStart() > 32768) {
        if (m_selectedPending) return;
        m_selectedPending = true;
        m_selectedGeneration = m_selectionGeneration;
        m_selectedAnalysis.setFuture(QtConcurrent::run([text = cur.selectedText()] { return textMetrics(text); }));
        return;
    }
    setSelectionStatistics(cur.hasSelection() ? textMetrics(cur.selectedText()) : QVariantMap{});
}

void Writer::setSelectionStatistics(QVariantMap out)
{
    if (out == m_selectionStats) return;
    m_selectionStats = std::move(out);
    emit selectionStatsChanged();
}

void Writer::activityEdit(int offset, int removed, int added)
{
    Q_UNUSED(offset);
    if (m_loading || removed == added || !m_active || !m_settings.value(u"track"_s).toBool()) return;
    m_trackNext = true;
    m_session.noteEdit(0, 0);
    m_lastActivity.restart();
    if (!m_productivityTimer.isActive()) m_productivityTimer.start();
}

void Writer::accountWords(qint64 current)
{
    if (!m_baselineText.isEmpty()) {
        if (m_trackNext) m_wordCount = textMetrics(m_baselineText).value(u"words"_s).toLongLong();
        m_baselineText.clear();
    }
    if (m_trackNext) {
        const auto delta = current - m_wordCount;
        const auto pasted = qint64(m_pendingPastes);
        m_session.noteEdit(qMax<qint64>(0, delta - pasted), pasted, qMax<qint64>(0, pasted - delta));
    }
    m_pendingPastes = 0;
    m_trackNext = false;
    m_wordCount = current;
}

void Writer::startActivity(bool active)
{
    if (m_active == active) return;
    m_active = active;
    if (!active) {
        if (m_trackNext) accountWords(textMetrics(m_document.toPlainText()).value(u"words"_s).toLongLong());
        m_productivityTimer.stop();
        m_lastActivity.invalidate();
    }
    m_session.setFocused(active);
    if (!active) m_session.save();
    updateWritingHistory();
    refreshProductivity();
}

void Writer::suspended(bool sleeping)
{
    m_session.setSuspended(sleeping);
    m_productivityTimer.stop();
    m_lastActivity.invalidate();
    if (sleeping) { preserveDraft(); m_session.save(); }
    refreshProductivity();
}

void Writer::updateWritingHistory()
{
    const auto current = m_session.snapshot();
    const auto document = current.value(u"documentId"_s).toString();
    const auto date = current.value(u"date"_s).toString();
    const auto currentSeconds = current.value(u"activeSeconds"_s).toLongLong();
    const auto currentWords = current.value(u"typedWords"_s).toLongLong();
    m_priorDocumentSeconds = -currentSeconds;
    m_priorTodaySeconds = -currentSeconds;
    m_priorTodayWords = -currentWords;
    m_daily = m_session.history();
    for (const auto &row : m_daily) {
        const auto map = row.toMap();
        if (map.value(u"date"_s).toString() != date) continue;
        m_priorTodaySeconds += map.value(u"activeSeconds"_s).toLongLong();
        m_priorTodayWords += map.value(u"typedWords"_s).toLongLong();
        break;
    }
    if (!document.isEmpty()) {
        for (const auto &row : m_session.history(document))
            m_priorDocumentSeconds += row.toMap().value(u"activeSeconds"_s).toLongLong();
    }
}

void Writer::refreshProductivity()
{
    if (m_lastActivity.isValid() && m_lastActivity.hasExpired(m_settings.value(u"idle"_s).toInt() * 1000)) {
        m_productivityTimer.stop();
        m_lastActivity.invalidate();
        m_session.save();
        updateWritingHistory();
    }
    auto current = m_session.snapshot();
    const auto seconds = current.value(u"activeSeconds"_s).toLongLong();
    current.insert(u"accumulatedSeconds"_s, qMax<qint64>(0, m_priorDocumentSeconds + seconds));
    current.insert(u"todaySeconds"_s, qMax<qint64>(0, m_priorTodaySeconds + seconds));
    current.insert(u"todayWords"_s, qMax<qint64>(0, m_priorTodayWords + current.value(u"typedWords"_s).toLongLong()));
    current.insert(u"history"_s, m_daily);
    if (current == m_productivity) return;
    m_productivity = std::move(current);
    emit productivityChanged();
}
