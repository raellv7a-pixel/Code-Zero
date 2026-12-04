// SPDX-License-Identifier: GPL-3.0-or-later
#include "storage.h"

#include <QFile>
#include <QTemporaryDir>
#include <QTest>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextFragment>

class StorageTest final : public QObject
{
    Q_OBJECT
private slots:
    void externalConflict();
    void encodingAndFormats();
    void restrictedDestination();
    void corruptedIndex();
    void filesystemFull();
};

void StorageTest::externalConflict()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    const auto path = root.filePath(QStringLiteral("Além do horizonte 😊.txt"));
    QString error;
    QVERIFY(storage::save(path, "first", {}, error));
    storage::Source a, b;
    QVERIFY(storage::load(path, a, error));
    QVERIFY(storage::load(path, b, error));
    QVERIFY(storage::save(path, "second", b.version, error));
    QVERIFY(!storage::save(path, "third", a.version, error));
    QVERIFY(!storage::save(path, "overwritten", {}, error));
    QVERIFY(storage::load(path, a, error));
    QCOMPARE(a.text, QStringLiteral("second"));
}

void StorageTest::encodingAndFormats()
{
    QTemporaryDir root;
    QString error;
    const auto path = root.filePath(QStringLiteral("texto.txt"));
    const auto text = QStringLiteral("Além\n🎉 <b>literal</b>");
    const auto encoded = storage::encode(text, storage::Encoding::Utf16LE, QStringLiteral("\r\n"));
    QVERIFY(storage::save(path, encoded, {}, error));
    storage::Source src;
    QVERIFY(storage::load(path, src, error));
    QCOMPARE(src.text, text);
    QCOMPARE(src.newline, QStringLiteral("\r\n"));
    QCOMPARE(storage::encode(src.text, src.encoding, src.newline), encoded);

    WriterDocument doc;
    storage::render(doc, src.text, storage::Format::Text);
    QCOMPARE(doc.toPlainText(), text);
    storage::render(doc, QStringLiteral("<h2>Além</h2><p><strong>luz</strong> <em>mar</em><img src='https://example.invalid/x'></p>"), storage::Format::Html);
    QVERIFY(!doc.toPlainText().contains(QChar::ObjectReplacementCharacter));
    QCOMPARE(doc.firstBlock().blockFormat().headingLevel(), 2);
    QCOMPARE(doc.firstBlock().next().begin().fragment().charFormat().fontWeight(), int(QFont::Bold));
    const auto html = storage::serialize(doc, storage::Format::Html);
    QVERIFY(!html.contains(QStringLiteral("example.invalid")));
    storage::render(doc, storage::serialize(doc, storage::Format::Markdown), storage::Format::Markdown);
    QCOMPARE(doc.toPlainText().trimmed(), QStringLiteral("Além\nluz mar"));
    QCOMPARE(doc.firstBlock().blockFormat().headingLevel(), 2);
}

void StorageTest::restrictedDestination()
{
    QTemporaryDir root;
    QString error;
    const auto target = root.filePath(QStringLiteral("target.txt"));
    const auto alias = root.filePath(QStringLiteral("alias.txt"));
    QVERIFY(storage::save(target, "safe", {}, error));
    QVERIFY(QFile::link(target, alias));
    QVERIFY(!storage::save(alias, "unsafe", storage::version("safe"), error));
    QVERIFY(!storage::save(root.filePath(QStringLiteral("missing/sub.txt")), "unsafe", {}, error));
    QVERIFY(!storage::save(QStringLiteral("/dev/full"), "unsafe", {}, error));
    QVERIFY(QFile::setPermissions(target, QFileDevice::ReadOwner));
    QVERIFY(!storage::save(target, "unsafe", storage::version("safe"), error));
    QFile file(target);
    QVERIFY(file.open(QIODevice::ReadOnly));
    QCOMPARE(file.readAll(), QByteArray("safe"));
}

void StorageTest::filesystemFull()
{
    const auto directory = qEnvironmentVariable("XWRITER_ENOSPC_DIR");
    if (directory.isEmpty()) QSKIP("Run this case on a disposable 1 MiB tmpfs");
    const auto path = directory + QStringLiteral("/document.txt");
    QString error;
    QVERIFY(storage::save(path, "previous", {}, error));
    QVERIFY(!storage::save(path, QByteArray(2 * 1024 * 1024, 'x'), storage::version("previous"), error));
    QByteArray readBack;
    QVERIFY(storage::read(path, readBack, error));
    QCOMPARE(readBack, QByteArray("previous"));
}

void StorageTest::corruptedIndex()
{
    QTemporaryDir root;
    QString error;
    const auto path = root.filePath(QStringLiteral("index.json"));
    QVERIFY(storage::privateWrite(path, "broken", error));
    QVERIFY(!storage::changeObject(path, [](QJsonObject &index) { index.insert("example", true); return true; }, error));
    QFile file(path);
    QVERIFY(file.open(QIODevice::ReadOnly));
    QCOMPARE(file.readAll(), QByteArray("broken"));
    QVERIFY(!(file.permissions() & (QFileDevice::ReadGroup | QFileDevice::ReadOther)));
}

QTEST_MAIN(StorageTest)
#include "storage_test.moc"
