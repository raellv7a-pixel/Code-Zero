// SPDX-License-Identifier: GPL-3.0-or-later
#include "metrics.h"
#include "storage.h"

#include <QDebug>
#include <QElapsedTimer>
#include <QFont>
#include <QGuiApplication>
#include <QSysInfo>
#include <QTest>
#include <QTextBlock>
#include <QTextCursor>

#include <utility>

using namespace Qt::StringLiterals;

namespace {

void reportTime(const char *operation, qsizetype inputUnits, int iterations, qint64 elapsedNs)
{
    const double wallMs = elapsedNs / 1'000'000.0;
    qInfo("%s: %lld UTF-16 code units, %d iterations, %.3f ms wall total, %.4f ms/op",
          operation, static_cast<long long>(inputUnits), iterations, wallMs, wallMs / iterations);
}

} // namespace

class MeasureTest final : public QObject
{
    Q_OBJECT

private slots:
    void initTestCase()
    {
        qInfo().noquote() << "Measurement environment:" << QSysInfo::prettyProductName()
                          << QSysInfo::kernelVersion() << QSysInfo::currentCpuArchitecture()
                          << "| Qt" << qVersion() << QGuiApplication::platformName();
    }

    void authoredUnicode_data()
    {
        QTest::addColumn<int>("paragraphs");
        QTest::addColumn<int>("iterations");
        QTest::newRow("small") << 1 << 256;
        QTest::newRow("large") << 4096 << 5;
    }

    void authoredUnicode()
    {
        QFETCH(int, paragraphs);
        QFETCH(int, iterations);
        QString text = u"Café. O cafe\u0301 aquece a manhã 🌊!\n"_s.repeated(paragraphs);
        text.chop(1);

        QVariantMap measured;
        QElapsedTimer timer;
        timer.start();
        for (int i = 0; i < iterations; ++i)
            measured = textMetrics(text);
        reportTime("textMetrics", text.size(), iterations, timer.nsecsElapsed());

        // Six words contain 4 + 1 + 4 + 6 + 1 + 5 letters. Café/café fold to one word.
        // Each paragraph has 21 letter graphemes, two punctuation marks, one emoji, and six spaces.
        // Only the intervening newlines add graphemes; they do not add visible characters.
        const qint64 words = 6LL * paragraphs;
        const std::pair<QLatin1StringView, qint64> expected[] = {
            {"words"_L1, words}, {"letters"_L1, 21LL * paragraphs},
            {"characters"_L1, 30LL * paragraphs + paragraphs - 1}, {"nonspace"_L1, 24LL * paragraphs},
            {"paragraphs"_L1, paragraphs}, {"sentences"_L1, 2LL * paragraphs},
            {"lines"_L1, paragraphs}, {"unique"_L1, 5},
            {"quietSeconds"_L1, (words * 60 + 249) / 250}, {"aloudSeconds"_L1, (words * 60 + 129) / 130},
        };
        for (const auto &[key, value] : expected)
            QCOMPARE_EQ(measured.value(key).toLongLong(), value);
    }

    void richHtml()
    {
        constexpr int paragraphs = 4096;
        constexpr int iterations = 3;
        const QString html = u"<!DOCTYPE html><html><body><p>Início.</p>"_s
            + u"<p><strong>Maré &amp; café</strong> 🌊 <em>chegam cedo.</em></p>"_s.repeated(paragraphs)
            + u"<p>Fim.</p></body></html>"_s;
        const QString plain = u"Início.\n"_s + u"Maré & café 🌊 chegam cedo.\n"_s.repeated(paragraphs) + u"Fim."_s;

        WriterDocument document;
        QElapsedTimer timer;
        timer.start();
        for (int i = 0; i < iterations; ++i)
            storage::render(document, html, storage::Format::Html);
        reportTime("QTextDocument HTML load", html.size(), iterations, timer.nsecsElapsed());
        QCOMPARE(document.blockCount(), paragraphs + 2);
        QCOMPARE(document.toPlainText(), plain);

        QString saved;
        timer.restart();
        for (int i = 0; i < iterations; ++i)
            saved = storage::serialize(document, storage::Format::Html);
        reportTime("QTextDocument HTML save", plain.size(), iterations, timer.nsecsElapsed());

        WriterDocument reopened;
        storage::render(reopened, saved, storage::Format::Html);
        QCOMPARE(reopened.blockCount(), paragraphs + 2);
        QCOMPARE(reopened.toPlainText(), plain);
        const auto firstParagraph = reopened.firstBlock().next();
        QTextCursor cursor(firstParagraph);
        cursor.setPosition(firstParagraph.position() + 2);
        QCOMPARE(cursor.charFormat().fontWeight(), int(QFont::Bold));
        cursor.setPosition(firstParagraph.position() + u"Maré & café 🌊 ch"_s.size());
        QVERIFY(cursor.charFormat().fontItalic());
    }
};

QTEST_MAIN(MeasureTest)
#include "measure_test.moc"
