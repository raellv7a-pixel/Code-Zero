#include "metrics.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QTextBoundaryFinder>
#include <QTimeZone>
#include <QUuid>

#include <algorithm>
#include <chrono>
#include <optional>
#include <utility>
#include <vector>

#ifdef Q_OS_LINUX
#include <time.h>
#endif

namespace {

char32_t nextCodePoint(QStringView text, qsizetype &position)
{
    const auto first = text.at(position++);
    if (first.isHighSurrogate() && position < text.size() && text.at(position).isLowSurrogate())
        return QChar::surrogateToUcs4(first, text.at(position++));
    return first.unicode();
}

bool hasWordContent(QStringView text)
{
    for (qsizetype i = 0; i < text.size();) {
        if (QChar::isLetterOrNumber(nextCodePoint(text, i)))
            return true;
    }
    return false;
}

WritingSession::Reading systemReading()
{
    using namespace std::chrono;
    WritingSession::Reading reading{
        duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count(),
        QDateTime::currentDateTime()};
#ifdef Q_OS_LINUX
    // CLOCK_MONOTONIC excludes suspend. BOOTTIME detects a missed sleep notification
    // so we don't implicitly keep an idle window open after waking.
    timespec boot{}, monotonic{};
    if (clock_gettime(CLOCK_BOOTTIME, &boot) == 0 && clock_gettime(CLOCK_MONOTONIC, &monotonic) == 0) {
        reading.monotonicMs = qint64(monotonic.tv_sec) * 1000 + monotonic.tv_nsec / 1000000;
        reading.suspendedMs = (qint64(boot.tv_sec) * 1000 + boot.tv_nsec / 1000000) - reading.monotonicMs;
    }
#endif
    return reading;
}

struct Record {
    QString id;
    QString documentId;
    QDate date;
    QDateTime startedAt;
    QDateTime endedAt;
    qint64 activeMs = 0;
    qint64 typedWords = 0;
    qint64 pastedWords = 0;
    qint64 removedWords = 0;
    bool dirty = false;

    bool hasActivity() const { return activeMs || typedWords || pastedWords || removedWords; }

    QVariantMap summary() const
    {
        const auto added = typedWords + pastedWords;
        return {{QStringLiteral("id"), id},
                {QStringLiteral("documentId"), documentId},
                {QStringLiteral("date"), date.toString(Qt::ISODate)},
                {QStringLiteral("startedAt"), startedAt.toOffsetFromUtc(startedAt.offsetFromUtc()).toString(Qt::ISODateWithMs)},
                {QStringLiteral("endedAt"), endedAt.toOffsetFromUtc(endedAt.offsetFromUtc()).toString(Qt::ISODateWithMs)},
                {QStringLiteral("activeSeconds"), activeMs / 1000},
                {QStringLiteral("typedWords"), typedWords},
                {QStringLiteral("pastedWords"), pastedWords},
                {QStringLiteral("removedWords"), removedWords},
                {QStringLiteral("addedWords"), added},
                {QStringLiteral("netWords"), added - removedWords},
                {QStringLiteral("wordsPerMinute"), activeMs ? typedWords * 60000.0 / activeMs : 0.0}};
    }
};

Record newRecord(const QString &documentId, const QDateTime &start)
{
    return {QUuid::createUuid().toString(QUuid::WithoutBraces), documentId, start.date(), start, start};
}

Record readRecord(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const auto json = QJsonDocument::fromJson(file.readAll()).object();
    if (json.value(QStringLiteral("version")).toInt() != 1)
        return {};
    return {json.value(QStringLiteral("id")).toString(),
            json.value(QStringLiteral("documentId")).toString(),
            QDate::fromString(json.value(QStringLiteral("date")).toString(), Qt::ISODate),
            QDateTime::fromString(json.value(QStringLiteral("startedAt")).toString(), Qt::ISODateWithMs),
            QDateTime::fromString(json.value(QStringLiteral("endedAt")).toString(), Qt::ISODateWithMs),
            json.value(QStringLiteral("activeMs")).toInteger(),
            json.value(QStringLiteral("typedWords")).toInteger(),
            json.value(QStringLiteral("pastedWords")).toInteger(),
            json.value(QStringLiteral("removedWords")).toInteger()};
}

bool writeRecord(const QDir &directory, Record &record)
{
    if (!record.dirty)
        return true;
    QSaveFile file(directory.filePath(record.id + QStringLiteral(".json")));
    if (!file.open(QIODevice::WriteOnly))
        return false;
    auto json = QJsonObject::fromVariantMap(record.summary());
    json.insert(QStringLiteral("version"), 1);
    json.insert(QStringLiteral("activeMs"), record.activeMs);
    const auto bytes = QJsonDocument(json).toJson(QJsonDocument::Compact);
    if (file.write(bytes) != bytes.size() || !file.commit())
        return false;
    record.dirty = false;
    return true;
}

} // namespace

QVariantMap textMetrics(const QString &text)
{
    const QStringView view(text);
    qsizetype characters = 0, nonspace = 0, letters = 0, paragraphs = 0;
    qsizetype lines = !text.isEmpty();
    bool inParagraph = false;
    QTextBoundaryFinder graphemes(QTextBoundaryFinder::Grapheme, text);
    for (qsizetype start = 0, end = graphemes.toNextBoundary(); end >= 0;
         start = end, end = graphemes.toNextBoundary()) {
        ++characters;
        bool visible = false;
        const auto cluster = view.sliced(start, end - start);
        for (qsizetype i = 0; i < cluster.size();) {
            const auto cp = nextCodePoint(cluster, i);
            visible |= !QChar::isSpace(cp);
            letters += QChar::isLetter(cp);
        }
        nonspace += visible;
        const auto first = cluster.front().unicode();
        if (first == '\n' || first == '\r' || first == 0x85 || first == 0x2029) {
            ++lines;
            inParagraph = false;
        } else if (first == 0x2028) {
            ++lines;
        } else if (visible && !inParagraph) {
            ++paragraphs;
            inParagraph = true;
        }
    }

    qsizetype words = 0;
    QSet<QString> unique;
    QTextBoundaryFinder wordFinder(QTextBoundaryFinder::Word, text);
    for (qsizetype start = 0, end = wordFinder.toNextBoundary(); end >= 0;
         start = end, end = wordFinder.toNextBoundary()) {
        const auto word = view.sliced(start, end - start);
        if (hasWordContent(word)) {
            ++words;
            unique.insert(word.toString().normalized(QString::NormalizationForm_C).toCaseFolded());
        }
    }

    qsizetype sentences = 0;
    QTextBoundaryFinder sentenceFinder(QTextBoundaryFinder::Sentence, text);
    for (qsizetype start = 0, end = sentenceFinder.toNextBoundary(); end >= 0;
         start = end, end = sentenceFinder.toNextBoundary()) {
        sentences += hasWordContent(view.sliced(start, end - start));
    }

    return {{QStringLiteral("words"), words}, {QStringLiteral("letters"), letters},
            {QStringLiteral("characters"), characters}, {QStringLiteral("nonspace"), nonspace},
            {QStringLiteral("paragraphs"), paragraphs}, {QStringLiteral("sentences"), sentences},
            {QStringLiteral("lines"), lines}, {QStringLiteral("unique"), unique.size()},
            {QStringLiteral("quietSeconds"), (words * 60 + 249) / 250},
            {QStringLiteral("aloudSeconds"), (words * 60 + 129) / 130}};
}

struct WritingSession::State {
    QDir directory;
    Clock clock;
    Reading previous;
    Record current;
    std::vector<Record> pending;
    std::optional<qint64> lastEdit;
    qint64 idleMs = 60000;
    bool enabled = true;
    bool focused = false;
    bool paused = false;
    bool suspended = false;

    State(QString path, Clock customClock)
        : directory(path.isEmpty()
                      ? QDir(QStandardPaths::writableLocation(QStandardPaths::StateLocation)).filePath(QStringLiteral("writing-sessions"))
                      : std::move(path)),
          clock(customClock ? std::move(customClock) : Clock(systemReading)),
          previous(clock()), current(newRecord({}, previous.wall))
    {
    }

    bool tracking() const { return enabled && focused && !paused && !suspended; }

    void rotate(const QString &documentId, const QDateTime &when)
    {
        auto next = newRecord(documentId, when);
        if (current.dirty)
            pending.push_back(std::move(current));
        current = std::move(next);
    }

    void advance()
    {
        const auto now = clock();
        if (now.monotonicMs < previous.monotonicMs || now.suspendedMs - previous.suspendedMs > 250)
            lastEdit.reset();
        if (tracking() && lastEdit) {
            const auto elapsed = now.monotonicMs - previous.monotonicMs;
            auto remaining = std::min(elapsed, idleMs - (previous.monotonicMs - *lastEdit));
            // Project from the prior wall reading so a clock adjustment doesn't create activity.
            auto start = previous.wall;
            while (remaining > 0) {
                const auto nextDay = start.date().addDays(1).startOfDay(start.timeZone());
                const auto portion = nextDay.isValid() ? std::min(remaining, start.msecsTo(nextDay)) : remaining;
                if (current.date != start.date())
                    rotate(current.documentId, start);
                current.activeMs += portion;
                start = start.addMSecs(portion);
                current.endedAt = std::max(current.endedAt, start);
                current.dirty = true;
                remaining -= portion;
            }
        }
        if (current.date != now.wall.date())
            rotate(current.documentId, now.wall);
        previous = now;
    }

    bool flush()
    {
        if (pending.empty() && !current.dirty)
            return true;
        if (!QDir().mkpath(directory.absolutePath()))
            return false;
        std::erase_if(pending, [this](Record &record) { return writeRecord(directory, record); });
        return writeRecord(directory, current) && pending.empty();
    }

    QList<Record> records(const QString &documentId)
    {
        advance();
        QMap<QString, Record> records;
        const auto insert = [&](const Record &record) {
            if (!record.id.isEmpty() && record.date.isValid() && record.hasActivity()
                && (documentId.isEmpty() || documentId == record.documentId))
                records.insert(record.id, record);
        };
        for (const auto &file : directory.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::NoSort))
            insert(readRecord(directory.filePath(file)));
        for (const auto &record : pending)
            insert(record);
        insert(current);
        auto list = records.values();
        std::sort(list.begin(), list.end(), [](const Record &a, const Record &b) {
            if (a.startedAt != b.startedAt)
                return a.startedAt > b.startedAt;
            return a.id < b.id;
        });
        return list;
    }

    void setTrackingFlag(bool &flag, bool value)
    {
        if (flag == value)
            return;
        advance();
        flag = value;
        if (!tracking())
            lastEdit.reset();
    }
};

WritingSession::WritingSession(QString stateDirectory, Clock clock)
    : state(std::make_unique<State>(std::move(stateDirectory), std::move(clock)))
{
}

WritingSession::~WritingSession()
{
    save();
}

void WritingSession::startDocument(const QString &documentId)
{
    if (state->current.documentId == documentId)
        return;
    state->advance();
    state->rotate(documentId, state->previous.wall);
    state->lastEdit.reset();
    state->flush();
}

void WritingSession::setEnabled(bool enabled) { state->setTrackingFlag(state->enabled, enabled); }
void WritingSession::setFocused(bool focused) { state->setTrackingFlag(state->focused, focused); }
void WritingSession::setPaused(bool paused) { state->setTrackingFlag(state->paused, paused); }
void WritingSession::setSuspended(bool suspended) { state->setTrackingFlag(state->suspended, suspended); }

void WritingSession::setIdleSeconds(int seconds)
{
    state->advance();
    if (state->lastEdit && state->previous.monotonicMs - *state->lastEdit >= state->idleMs)
        state->lastEdit.reset();
    state->idleMs = qint64(std::max(0, seconds)) * 1000;
}

void WritingSession::noteEdit(qint64 typedAdded, qint64 pastedAdded, qint64 removed)
{
    state->advance();
    if (!state->tracking())
        return;
    state->lastEdit = state->previous.monotonicMs;
    if (!typedAdded && !pastedAdded && !removed)
        return;
    auto &record = state->current;
    record.typedWords += typedAdded;
    record.pastedWords += pastedAdded;
    record.removedWords += removed;
    record.endedAt = std::max(record.endedAt, state->previous.wall);
    record.dirty = true;
}

QVariantMap WritingSession::snapshot()
{
    state->advance();
    auto map = state->current.summary();
    map.insert(QStringLiteral("enabled"), state->enabled);
    map.insert(QStringLiteral("focused"), state->focused);
    map.insert(QStringLiteral("paused"), state->paused);
    map.insert(QStringLiteral("suspended"), state->suspended);
    return map;
}

QVariantList WritingSession::sessions(const QString &documentId)
{
    QVariantList result;
    for (const auto &record : state->records(documentId))
        result.append(record.summary());
    return result;
}

QVariantList WritingSession::history(const QString &documentId)
{
    QMap<QDate, Record> days;
    QMap<QDate, qsizetype> counts;
    for (const auto &record : state->records(documentId)) {
        auto &day = days[record.date];
        day.date = record.date;
        day.documentId = documentId;
        if (!day.startedAt.isValid() || record.startedAt < day.startedAt)
            day.startedAt = record.startedAt;
        day.endedAt = std::max(day.endedAt, record.endedAt);
        day.activeMs += record.activeMs;
        day.typedWords += record.typedWords;
        day.pastedWords += record.pastedWords;
        day.removedWords += record.removedWords;
        ++counts[record.date];
    }

    QVariantList result;
    for (auto day = days.constEnd(); day != days.constBegin();) {
        --day;
        auto summary = day->summary();
        summary.insert(QStringLiteral("sessionCount"), counts.value(day.key()));
        result.append(std::move(summary));
    }
    return result;
}

bool WritingSession::save()
{
    state->advance();
    return state->flush();
}
