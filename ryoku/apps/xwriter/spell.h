#pragma once

#include <QHash>
#include <QSet>
#include <QStringList>
#include <QSyntaxHighlighter>
#include <QTextCharFormat>
#include <QTextCursor>

struct _EnchantBroker;
struct _EnchantDict;

class SpellHighlighter : public QSyntaxHighlighter
{
public:
    explicit SpellHighlighter(QTextDocument *document);
    ~SpellHighlighter() override;

    QStringList languages() const;
    bool setLanguage(const QString &language);
    QString language() const;
    bool available() const;
    static QTextCursor wordAt(QTextDocument *document, int position);
    bool isMisspelled(const QString &word) const;
    QStringList suggestions(const QString &word) const;
    bool addPersonal(const QString &word);
    bool ignoreForSession(const QString &word);

protected:
    void highlightBlock(const QString &text) override;

private:
    _EnchantBroker *broker = nullptr;
    _EnchantDict *dictionary = nullptr;
    QString selectedLanguage;
    QHash<QString, QSet<QByteArray>> sessionIgnores;
    QTextCharFormat misspelled;
};
