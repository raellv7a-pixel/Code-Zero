#include "../metrics.h"

#include <QTemporaryDir>
#include <QTest>
#include <QTimeZone>

namespace {

struct FakeClock {
    qint64 monotonicMs = 0;
    QDateTime wall{QDate(2026, 7, 2), QTime(12, 0), QTimeZone::UTC};
    qint64 suspendedMs = 0;

    WritingSession::Reading read() const { return {monotonicMs, wall, suspendedMs}; }

    void tick(qint64 ms)
    {
        monotonicMs += ms;
        wall = wall.addMSecs(ms);
    }
};

qint64 number(const QVariantMap &map, const char *key)
{
    return map.value(QLatin1StringView(key)).toLongLong();
}

} // namespace

class MetricsTest : public QObject
{
    Q_OBJECT

private slots:
    void unicodeVisibleText()
    {
        const auto metrics = textMetrics(QStringLiteral("A\u0301 á 👩‍💻\r\n...\u2028雀!\n"));
        QCOMPARE(number(metrics, "words"), 3);
        QCOMPARE(number(metrics, "letters"), 3);
        QCOMPARE(number(metrics, "characters"), 13);
        QCOMPARE(number(metrics, "nonspace"), 8);
        QCOMPARE(number(metrics, "unique"), 2);
        QCOMPARE(number(metrics, "lines"), 4);
        QCOMPARE(number(metrics, "paragraphs"), 2);
        QCOMPARE(number(metrics, "sentences"), 2);
        QCOMPARE(number(metrics, "quietSeconds"), 1);
        QCOMPARE(number(metrics, "aloudSeconds"), 2);

        const auto blank = textMetrics(QStringLiteral("\t\r\n\u2028\u00a0"));
        QCOMPARE(number(blank, "lines"), 3);
        for (const auto *key : {"words", "letters", "nonspace", "unique", "paragraphs", "sentences"})
            QCOMPARE(number(blank, key), 0);
        QCOMPARE(number(textMetrics({}), "lines"), 0);
        QCOMPARE(number(textMetrics(QStringLiteral("𐐀𐐨")), "letters"), 2);
    }

    void originalHorizonText()
    {
        const auto metrics = textMetrics(QStringLiteral(
            "Além do horizonte\nA partida\nLia viu o céu. No cais, João sorriu. 🌊\n"
            "O vento trouxe café, música e pão.\nMapa\nLanterna\n星と月"));
        QCOMPARE(number(metrics, "words"), 25);
        QCOMPARE(number(metrics, "letters"), 90);
        QCOMPARE(number(metrics, "characters"), 119);
        QCOMPARE(number(metrics, "nonspace"), 96);
        QCOMPARE(number(metrics, "paragraphs"), 7);
        QCOMPARE(number(metrics, "unique"), 24);
    }

    void focusIdlePauseAndClockAdjustments()
    {
        QTemporaryDir temporary;
        QVERIFY(temporary.isValid());
        FakeClock clock;
        WritingSession session(temporary.path(), [&] { return clock.read(); });
        session.startDocument(QStringLiteral("editor"));
        session.setIdleSeconds(10);
        session.noteEdit(100, 100);
        clock.tick(1000);
        session.setFocused(true);
        clock.tick(1000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 0);

        session.noteEdit(2, 0);
        clock.tick(5000);
        clock.wall = clock.wall.addSecs(1800);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 5);
        clock.tick(15000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 10);
        session.setPaused(true);
        session.noteEdit(100, 100, 100);
        clock.tick(20000);
        session.setPaused(false);
        session.noteEdit(0, 6, 1);
        clock.tick(2000);
        session.setFocused(false);
        clock.tick(5000);
        session.setFocused(true);
        clock.tick(5000);
        session.setEnabled(false);
        session.noteEdit(100, 100);
        clock.tick(5000);
        session.setEnabled(true);

        const auto report = session.snapshot();
        QCOMPARE(number(report, "activeSeconds"), 12);
        QCOMPARE(number(report, "typedWords"), 2);
        QCOMPARE(number(report, "pastedWords"), 6);
        QCOMPARE(number(report, "addedWords"), 8);
        QCOMPARE(number(report, "removedWords"), 1);
        QCOMPARE(number(report, "netWords"), 7);
        QCOMPARE(number(report, "wordsPerMinute"), 10);
    }

    void suspendingClearsTheIdleWindow()
    {
        QTemporaryDir temporary;
        QVERIFY(temporary.isValid());
        FakeClock clock;
        WritingSession session(temporary.path(), [&] { return clock.read(); });
        session.setFocused(true);
        session.noteEdit(1, 0);
        clock.tick(2000);
        session.setSuspended(true);
        clock.suspendedMs += 3600000;
        clock.wall = clock.wall.addSecs(3600);
        session.setSuspended(false);
        clock.tick(4000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 2);

        session.noteEdit(1, 0);
        clock.tick(1000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 3);
        clock.suspendedMs += 3600000;
        clock.wall = clock.wall.addSecs(3600);
        clock.tick(3000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 3);
        clock.tick(5000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 3);
        session.noteEdit(0, 0);
        clock.tick(1000);
        QCOMPARE(number(session.snapshot(), "activeSeconds"), 4);
    }

    void dailyHistoryAndUniquePersistentSessions()
    {
        QTemporaryDir temporary;
        QVERIFY(temporary.isValid());
        FakeClock clock;
        clock.wall.setTime(QTime(23, 59, 55));
        const auto source = QStringLiteral("source");
        const auto other = QStringLiteral("other");
        WritingSession first(temporary.path(), [&] { return clock.read(); });
        first.startDocument(source);
        first.setFocused(true);
        first.noteEdit(1, 2);
        clock.tick(10000);
        first.startDocument(other);
        first.noteEdit(4, 0);
        clock.tick(1000);
        QVERIFY(first.save());
        const auto firstId = first.snapshot().value(QStringLiteral("id"));

        WritingSession second(temporary.path(), [&] { return clock.read(); });
        second.startDocument(other);
        second.setFocused(true);
        second.noteEdit(3, 0);
        const auto secondId = second.snapshot().value(QStringLiteral("id"));
        QVERIFY(firstId != secondId);
        clock.tick(2000);
        QVERIFY(second.save());
        QVERIFY(second.save());

        WritingSession reader(temporary.path(), [&] { return clock.read(); });
        const auto days = reader.history();
        QCOMPARE(days.size(), 2);
        const auto today = days.first().toMap();
        const auto yesterday = days.last().toMap();
        QCOMPARE(today.value(QStringLiteral("date")).toString(), QStringLiteral("2026-07-03"));
        QCOMPARE(number(today, "activeSeconds"), 8);
        QCOMPARE(number(today, "typedWords"), 7);
        QCOMPARE(number(today, "sessionCount"), 3);
        QCOMPARE(number(yesterday, "activeSeconds"), 5);
        QCOMPARE(number(yesterday, "pastedWords"), 2);

        const auto sourceSessions = reader.sessions(source);
        QCOMPARE(sourceSessions.size(), 2);
        QCOMPARE(number(sourceSessions.first().toMap(), "activeSeconds"), 5);
        const auto old = sourceSessions.last().toMap();
        const auto timestamp = [&](const char *key) {
            return QDateTime::fromString(old.value(QLatin1StringView(key)).toString(), Qt::ISODateWithMs);
        };
        QCOMPARE(timestamp("startedAt"), QDateTime(QDate(2026, 7, 2), QTime(23, 59, 55), QTimeZone::UTC));
        QCOMPARE(timestamp("endedAt"), QDateTime(QDate(2026, 7, 3), QTime(0, 0), QTimeZone::UTC));
        QCOMPARE(reader.history(other).size(), 1);
        QCOMPARE(reader.sessions(other).size(), 2);
    }
};

QTEST_GUILESS_MAIN(MetricsTest)
#include "metrics_test.moc"
