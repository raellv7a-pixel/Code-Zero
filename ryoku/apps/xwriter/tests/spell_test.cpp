// SPDX-License-Identifier: GPL-3.0-or-later
#include "spell.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>
#include <QTextBlock>
#include <QTextLayout>

#include <enchant.h>

using namespace Qt::StringLiterals;

namespace {
using Span = QPair<int, int>;

QList<Span> underlines(const QTextBlock &block)
{
    QList<Span> result;
    for (const auto &range : block.layout()->formats()) {
        if (range.format.underlineStyle() == QTextCharFormat::SpellCheckUnderline)
            result.append({range.start, range.length});
    }
    return result;
}
} // namespace

class SpellTest final : public QObject
{
    Q_OBJECT

private slots:
    void selectsUnicodeWordsAtDocumentOffsets()
    {
        const auto word = u"d’qze\u0301z"_s;
        QTextDocument document(u"Primeiro bloco\n🙂  "_s + word + u",  123"_s);
        const auto start = document.toPlainText().indexOf(word);
        for (int position = start; position <= start + word.size(); ++position) {
            const auto cursor = SpellHighlighter::wordAt(&document, position);
            QCOMPARE(cursor.selectionStart(), start);
            QCOMPARE(cursor.selectedText(), word);
        }
        QVERIFY(!SpellHighlighter::wordAt(&document, start - 1).hasSelection());
        QVERIFY(!SpellHighlighter::wordAt(&document, start + word.size() + 1).hasSelection());
        QVERIFY(!SpellHighlighter::wordAt(&document, document.characterCount() - 2).hasSelection());
        QVERIFY(SpellHighlighter::wordAt(&document, -1).isNull());
        QVERIFY(SpellHighlighter::wordAt(&document, document.characterCount()).isNull());
    }

    void hunspellBrazilianPortuguese()
    {
        const auto dictionaryDir = qEnvironmentVariable("XWRITER_TEST_PT_BR_DICT_DIR");
        if (dictionaryDir.isEmpty())
            QSKIP("Set XWRITER_TEST_PT_BR_DICT_DIR to the official pt_BR Hunspell dictionary directory");
        QTemporaryDir config;
        QVERIFY(config.isValid());
        const QDir dictionary(dictionaryDir);
        QVERIFY(QDir(config.path()).mkdir(u"hunspell"_s));
        for (const auto &name : {u"pt_BR.aff"_s, u"pt_BR.dic"_s})
            QVERIFY2(QFile::link(dictionary.absoluteFilePath(name), config.filePath(u"hunspell/"_s + name)),
                     qPrintable(dictionary.absoluteFilePath(name)));
        QFile ordering(config.filePath(u"enchant.ordering"_s));
        QVERIFY(ordering.open(QIODevice::WriteOnly));
        QVERIFY(ordering.write("pt_BR:hunspell\n") > 0);
        ordering.close();
        QVERIFY(qputenv("ENCHANT_CONFIG_DIR", config.path().toUtf8()));

        QString provider;
        auto *broker = enchant_broker_init();
        QVERIFY(broker);
        if (auto *dict = enchant_broker_request_dict(broker, "pt_BR")) {
            enchant_dict_describe(dict, [](const char *, const char *name, const char *, const char *, void *data) {
                *static_cast<QString *>(data) = QString::fromUtf8(name);
            }, &provider);
            enchant_broker_free_dict(broker, dict);
        }
        enchant_broker_free(broker);
        QCOMPARE(provider, u"hunspell"_s);

        const auto typo = u"ac\u0327ao"_s;
        const auto correct = u"ac\u0327a\u0303o"_s;
        const auto ignored = u"qzxe\u0301z"_s;
        const auto personal = u"qzwo\u0303k"_s;
        const auto prefix = u"🙂 cafe\u0301, "_s;
        const auto suffix = u"! 123"_s;
        const auto firstLine = prefix + typo + suffix;
        QTextDocument document(firstLine + u"\n"_s + ignored + u" "_s + personal + u" "_s + correct);
        const QList<Span> firstExpected{{int(prefix.size()), int(typo.size())}};
        const Span personalSpan{int(ignored.size() + 1), int(personal.size())};
        const QList<Span> secondExpected{{0, int(ignored.size())}, personalSpan};
        {
            SpellHighlighter spell(&document);
            QVERIFY(spell.languages().contains(u"pt_BR"_s));
            QVERIFY(spell.setLanguage(u"pt-BR"_s));
            QCOMPARE(underlines(document.begin()), firstExpected);
            QCOMPARE(underlines(document.begin().next()), secondExpected);
            QVERIFY(!spell.isMisspelled(correct));
            QVERIFY(spell.isMisspelled(typo));
            const auto suggestions = spell.suggestions(typo);
            QVERIFY(suggestions.contains(u"ação"_s));
            auto replacement = SpellHighlighter::wordAt(&document, int(prefix.size() + 2));
            QCOMPARE(replacement.selectedText(), typo);
            replacement.insertText(suggestions.at(suggestions.indexOf(u"ação"_s)));
            spell.rehighlight();
            QCOMPARE(document.begin().text(), prefix + u"ação"_s + suffix);
            QVERIFY(underlines(document.begin()).isEmpty());

            QVERIFY(spell.ignoreForSession(ignored.normalized(QString::NormalizationForm_C)));
            QCOMPARE(underlines(document.begin().next()), QList<Span>{personalSpan});
            QVERIFY(spell.setLanguage({}));
            QVERIFY(spell.setLanguage(u"pt_BR"_s));
            QCOMPARE(underlines(document.begin().next()), QList<Span>{personalSpan});
            QVERIFY(spell.addPersonal(personal));
            QVERIFY(underlines(document.begin().next()).isEmpty());
            QVERIFY(!spell.addPersonal(u"duas palavras"_s));
        }
        SpellHighlighter fresh(&document);
        QVERIFY(fresh.setLanguage(u"pt_BR"_s));
        QCOMPARE(underlines(document.begin().next()), (QList<Span>{{0, int(ignored.size())}}));
        QVERIFY(!fresh.isMisspelled(personal.normalized(QString::NormalizationForm_C)));
    }
};

QTEST_MAIN(SpellTest)
#include "spell_test.moc"
