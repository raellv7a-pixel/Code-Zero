#include "spell.h"

#include <QColor>
#include <QLocale>
#include <QTextBoundaryFinder>
#include <QTextBlock>
#include <QTextDocument>

#include <enchant.h>

namespace {

bool containsLetter(QStringView word)
{
    for (qsizetype i = 0; i < word.size(); ++i) {
        const auto ch = word.at(i);
        if (ch.isLetter())
            return true;
        if (ch.isHighSurrogate() && i + 1 < word.size() && word.at(i + 1).isLowSurrogate()
            && QChar::isLetter(QChar::surrogateToUcs4(ch, word.at(i + 1))))
            return true;
    }
    return false;
}

bool isSingleWord(const QString &word)
{
    QTextBoundaryFinder finder(QTextBoundaryFinder::Word, word);
    return finder.toNextBoundary() == word.size() && containsLetter(word);
}

QString normalizedLanguage(QString language)
{
    return language.replace(u'-', u'_').toLower();
}

} // namespace

SpellHighlighter::SpellHighlighter(QTextDocument *document)
    : QSyntaxHighlighter(document), broker(enchant_broker_init())
{
    misspelled.setUnderlineStyle(QTextCharFormat::SpellCheckUnderline);
    misspelled.setUnderlineColor(QColor(QStringLiteral("#d64e61")));

    const auto installed = languages();
    auto preferred = QLocale::system().uiLanguages();
    preferred.prepend(QLocale::system().name());
    for (const auto &language : preferred) {
        const auto tag = normalizedLanguage(language);
        for (const auto &candidate : installed) {
            if (normalizedLanguage(candidate) == tag && setLanguage(candidate))
                return;
        }
    }
    for (const auto &language : preferred) {
        const auto base = normalizedLanguage(language).section(u'_', 0, 0);
        for (const auto &candidate : installed) {
            if (normalizedLanguage(candidate).section(u'_', 0, 0) == base && setLanguage(candidate))
                return;
        }
    }
    setLanguage({});
}

SpellHighlighter::~SpellHighlighter()
{
    if (dictionary)
        enchant_broker_free_dict(broker, dictionary);
    if (broker)
        enchant_broker_free(broker);
}

QStringList SpellHighlighter::languages() const
{
    QStringList result;
    if (broker) {
        enchant_broker_list_dicts(broker, [](const char *tag, const char *, const char *, const char *, void *data) {
            static_cast<QStringList *>(data)->append(QString::fromUtf8(tag));
        }, &result);
    }
    result.removeDuplicates();
    result.sort(Qt::CaseInsensitive);
    return result;
}

bool SpellHighlighter::setLanguage(const QString &language)
{
    if (language == selectedLanguage && (dictionary || language.isEmpty()))
        return true;
    if (dictionary)
        enchant_broker_free_dict(broker, dictionary);
    dictionary = nullptr;
    selectedLanguage = language;
    if (broker && !language.isEmpty()) {
        const auto tag = QString(language).replace(u'-', u'_').toUtf8();
        dictionary = enchant_broker_request_dict(broker, tag.constData());
        if (dictionary) {
            const auto ignored = sessionIgnores.constFind(normalizedLanguage(language));
            if (ignored != sessionIgnores.cend()) {
                for (const auto &word : *ignored)
                    enchant_dict_add_to_session(dictionary, word.constData(), word.size());
            }
        }
    }
    rehighlight();
    return language.isEmpty() || dictionary;
}

QString SpellHighlighter::language() const { return selectedLanguage; }

bool SpellHighlighter::available() const { return dictionary != nullptr; }

QTextCursor SpellHighlighter::wordAt(QTextDocument *document, int position)
{
    const auto block = document->findBlock(position);
    if (!block.isValid())
        return {};
    QTextCursor cursor(document);
    cursor.setPosition(position);
    const auto text = block.text();
    const auto offset = position - block.position();
    QTextBoundaryFinder finder(QTextBoundaryFinder::Word, text);
    finder.setPosition(offset);
    const bool atBoundary = finder.isAtBoundary();
    const auto end = finder.toNextBoundary();
    finder.setPosition(offset);
    const auto start = atBoundary ? offset : finder.toPreviousBoundary();
    const QStringView view(text);
    const auto select = [&](qsizetype first, qsizetype last) {
        if (first < 0 || last <= first || !containsLetter(view.sliced(first, last - first)))
            return false;
        cursor.setPosition(block.position() + int(first));
        cursor.setPosition(block.position() + int(last), QTextCursor::KeepAnchor);
        return true;
    };
    if (!select(start, end) && atBoundary)
        select(finder.toPreviousBoundary(), offset);
    return cursor;
}

bool SpellHighlighter::isMisspelled(const QString &word) const
{
    if (!dictionary || !isSingleWord(word))
        return false;
    const auto bytes = word.toUtf8();
    return enchant_dict_check(dictionary, bytes.constData(), bytes.size()) > 0;
}

QStringList SpellHighlighter::suggestions(const QString &word) const
{
    if (!dictionary || !isSingleWord(word))
        return {};
    const auto bytes = word.toUtf8();
    if (enchant_dict_check(dictionary, bytes.constData(), bytes.size()) <= 0)
        return {};
    size_t count = 0;
    auto **list = enchant_dict_suggest(dictionary, bytes.constData(), bytes.size(), &count);
    if (!list)
        return {};
    QStringList result;
    result.reserve(qsizetype(count));
    for (size_t i = 0; i < count; ++i)
        result.append(QString::fromUtf8(list[i]));
    enchant_dict_free_string_list(dictionary, list);
    return result;
}

bool SpellHighlighter::addPersonal(const QString &word)
{
    if (!dictionary || !isSingleWord(word))
        return false;
    const auto bytes = word.toUtf8();
    enchant_dict_add(dictionary, bytes.constData(), bytes.size());
    if (enchant_dict_get_error(dictionary))
        return false;
    rehighlight();
    return true;
}

bool SpellHighlighter::ignoreForSession(const QString &word)
{
    if (!dictionary || !isSingleWord(word))
        return false;
    const auto bytes = word.toUtf8();
    enchant_dict_add_to_session(dictionary, bytes.constData(), bytes.size());
    if (enchant_dict_get_error(dictionary))
        return false;
    sessionIgnores[normalizedLanguage(selectedLanguage)].insert(bytes);
    rehighlight();
    return true;
}

void SpellHighlighter::highlightBlock(const QString &text)
{
    if (!dictionary)
        return;
    const QStringView view(text);
    QTextBoundaryFinder finder(QTextBoundaryFinder::Word, text);
    for (qsizetype start = 0, end = finder.toNextBoundary(); end >= 0;
         start = end, end = finder.toNextBoundary()) {
        const auto token = view.sliced(start, end - start);
        if (!containsLetter(token))
            continue;
        const auto bytes = token.toUtf8();
        if (enchant_dict_check(dictionary, bytes.constData(), bytes.size()) > 0)
            setFormat(int(start), int(end - start), misspelled);
    }
}
