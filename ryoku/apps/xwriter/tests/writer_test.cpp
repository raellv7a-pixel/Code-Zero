// SPDX-License-Identifier: GPL-3.0-or-later
#include "writer.h"

#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QInputMethodEvent>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickTextDocument>
#include <QTemporaryDir>
#include <QTest>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextFragment>

using namespace Qt::StringLiterals;

class WriterTest final : public QObject
{
    Q_OBJECT
private slots:
    void libraryVersionsAndCrashDraft();
    void externalConflictAndPlainText();
    void nativeCompositionAndClipboard();
    void visualFontLeavesDocumentIntact();
    void incompleteRecoveryKeepsCurrentDocument();
    void recoveryHasOneLiveOwner();
    void failedDiscardSwitchKeepsEdits();
    void externalHtmlRequiresExplicitConversion();
};

static QObject *mount(QQmlComponent &component, Writer &writer)
{
    component.setData("import QtQuick\nTextEdit { textFormat: TextEdit.RichText }", QUrl(u"qrc:/xwriter/test.qml"_s));
    auto *item = component.create();
    if (item)
        writer.attach(item->property("textDocument").value<QQuickTextDocument *>());
    return item;
}

static QTextDocument *document(QObject *item)
{
    return item->property("textDocument").value<QQuickTextDocument *>()->textDocument();
}

void WriterTest::libraryVersionsAndCrashDraft()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
    QCoreApplication::setApplicationName(u"writer-library-test"_s);
    QString id;
    {
        Writer writer;
        QQmlEngine engine;
        QQmlComponent component(&engine);
        const std::unique_ptr<QObject> item(mount(component, writer));
        QVERIFY2(item, qPrintable(component.errorString()));
        writer.setting(u"autosave"_s, false);
        writer.setting(u"directory"_s, root.filePath(u"docs"_s));
        QVERIFY(writer.create(u"blank"_s));
        id = writer.id();
        QVERIFY(writer.rename(u"Além do horizonte"_s));
        QVERIFY(writer.metadata(u"Ficção"_s, u"conto, laboratório"_s, true));
        QVERIFY(writer.collections().contains(u"Ficção"_s));
        QTextCursor text(document(item.get()));
        text.insertText(u"Brisa às três. Maré 🌊."_s);
        QVERIFY(writer.dirty());
        writer.selection(0, 5);
        writer.apply(u"bold"_s);
        QCOMPARE(document(item.get())->firstBlock().begin().fragment().charFormat().fontWeight(), int(QFont::Bold));
        QVERIFY(writer.save());
        QVERIFY(!writer.dirty());
        QTRY_COMPARE(writer.stats().value(u"words"_s).toInt(), 4);
        QVERIFY(writer.openManaged(id));
        QCOMPARE(document(item.get())->toPlainText(), u"Brisa às três. Maré 🌊."_s);
        QCOMPARE(document(item.get())->firstBlock().begin().fragment().charFormat().fontWeight(), int(QFont::Bold));
        text = QTextCursor(document(item.get()));
        text.movePosition(QTextCursor::End);
        text.insertText(u" Amanheceu."_s);
        QVERIFY(writer.save());
        QCOMPARE(writer.versions().size(), 2);
        QVERIFY(writer.revision(writer.versions().last().toMap().value(u"key"_s).toString()).contains(u"Maré"));
        text.movePosition(QTextCursor::End);
        text.insertText(u" Rascunho privado."_s);
        QVERIFY(writer.preserveDraft());
    }
    {
        Writer writer;
        QQmlEngine engine;
        QQmlComponent component(&engine);
        const std::unique_ptr<QObject> item(mount(component, writer));
        QVERIFY2(item, qPrintable(component.errorString()));
        QVERIFY(!writer.recoveries().isEmpty());
        const auto key = writer.recoveries().first().toMap().value(u"key"_s).toString();
        QVERIFY(writer.restoreDraft(key));
        QVERIFY(writer.dirty());
        QVERIFY(document(item.get())->toPlainText().endsWith(u"Rascunho privado."));
        QVERIFY(writer.save());
        QCOMPARE(writer.id(), id);
        const auto before = document(item.get())->toPlainText();
        QVERIFY(writer.restoreRevision(writer.versions().last().toMap().value(u"key"_s).toString()));
        QVERIFY(!document(item.get())->toPlainText().endsWith(u"Rascunho privado."));
        QVERIFY(!writer.versions().isEmpty());
        QCOMPARE(writer.revision(writer.versions().first().toMap().value(u"key"_s).toString()), before);
        QVERIFY(writer.trash(id, true));
        QVERIFY(!writer.openManaged(id));
        QVERIFY(writer.trash(id, false));
        QVERIFY(writer.openManaged(id));
    }
}

void WriterTest::externalConflictAndPlainText()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
    QCoreApplication::setApplicationName(u"writer-external-test"_s);
    const auto path = root.filePath(u"Já era.txt"_s);
    QString why;
    QVERIFY(storage::save(path, "<b>literal</b>", {}, why));
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY2(item, qPrintable(component.errorString()));
    QVERIFY(writer.open(QUrl::fromLocalFile(path)));
    QVERIFY(!writer.rich());
    QCOMPARE(document(item.get())->toPlainText(), u"<b>literal</b>"_s);
    QTextCursor cur(document(item.get()));
    cur.movePosition(QTextCursor::End);
    cur.insertText(u" meu texto"_s);
    QVERIFY(storage::save(path, "edicao externa", storage::version("<b>literal</b>"), why));
    QVERIFY(!writer.save());
    QVERIFY(writer.dirty());
    QVERIFY(writer.status().contains(u"Rascunho recuperável"));
    QVERIFY(writer.trash(writer.id(), true));
    QByteArray bytes;
    QVERIFY(storage::read(path, bytes, why));
    QCOMPARE(bytes, QByteArray("edicao externa"));
    const auto exported = root.filePath(u"Exportado.txt"_s);
    QVERIFY(writer.saveAs(QUrl::fromLocalFile(exported), false));
    QVERIFY(writer.dirty());
    QCOMPARE(writer.path(), path);
    const auto copy = root.filePath(u"Salvo como.txt"_s);
    QVERIFY(writer.saveAs(QUrl::fromLocalFile(copy), true));
    QVERIFY(!writer.dirty());
    QCOMPARE(writer.path(), copy);
    QCOMPARE(document(item.get())->toPlainText(), u"<b>literal</b> meu texto"_s);
    QVERIFY(storage::read(path, bytes, why));
    QCOMPARE(bytes, QByteArray("edicao externa"));
}

void WriterTest::nativeCompositionAndClipboard()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY2(item, qPrintable(component.errorString()));
    auto *doc = document(item.get());
    QInputMethodEvent preedit(u"候補"_s, {});
    QCoreApplication::sendEvent(item.get(), &preedit);
    QVERIFY(!writer.dirty());
    QVERIFY(doc->isEmpty());
    QInputMethodEvent cancel;
    QCoreApplication::sendEvent(item.get(), &cancel);
    QVERIFY(doc->isEmpty());
    QCoreApplication::sendEvent(item.get(), &preedit);
    QInputMethodEvent commit;
    commit.setCommitString(u"ação e\u0301 👩‍💻"_s);
    QCoreApplication::sendEvent(item.get(), &commit);
    QCOMPARE(doc->toPlainText(), u"ação e\u0301 👩‍💻"_s);
    QVERIFY(writer.dirty());
    QVERIFY(QMetaObject::invokeMethod(item.get(), "select", 0, 4));
    QGuiApplication::clipboard()->setText(u"Café"_s);
    writer.paste(); // The view's coalesced selection notification may not have run yet.
    QCOMPARE(doc->toPlainText(), u"Café e\u0301 👩‍💻"_s);
    QVERIFY(QMetaObject::invokeMethod(item.get(), "undo"));
    QCOMPARE(doc->toPlainText(), u"ação e\u0301 👩‍💻"_s);
    QVERIFY(QMetaObject::invokeMethod(item.get(), "redo"));
    QCOMPARE(doc->toPlainText(), u"Café e\u0301 👩‍💻"_s);
}

void WriterTest::visualFontLeavesDocumentIntact()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
    QString why;
    const auto path = root.filePath(u"visual.html"_s);
    QVERIFY(storage::save(path, "<p>Hello <b>world</b></p><p>Second line</p>", {}, why));
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY2(item, qPrintable(component.errorString()));
    QVERIFY(writer.open(QUrl::fromLocalFile(path)));
    auto *doc = document(item.get());
    auto serialized = storage::serialize(*doc, storage::Format::Html);
    QVERIFY(QMetaObject::invokeMethod(item.get(), "select", 0, 5));
    auto font = item->property("font").value<QFont>();
    font.setPixelSize(30);
    font.setFamily(u"monospace"_s);
    QVERIFY(item->setProperty("font", font));
    QCOMPARE(item->property("selectedText").toString(), u"Hello"_s);
    QCOMPARE(item->property("cursorPosition").toInt(), 5);
    QCOMPARE(storage::serialize(*doc, storage::Format::Html), serialized);
    QVERIFY(!writer.dirty());

    QTextCursor cursor(doc);
    cursor.movePosition(QTextCursor::End);
    cursor.insertText(u" more"_s);
    serialized = storage::serialize(*doc, storage::Format::Html);
    font.setPixelSize(21);
    QVERIFY(item->setProperty("font", font));
    QCOMPARE(storage::serialize(*doc, storage::Format::Html), serialized);
    QVERIFY(writer.dirty());
    QVERIFY(QMetaObject::invokeMethod(item.get(), "undo"));
    QCOMPARE(doc->toPlainText(), u"Hello world\nSecond line"_s);
}

void WriterTest::incompleteRecoveryKeepsCurrentDocument()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY2(item, qPrintable(component.errorString()));
    writer.setting(u"directory"_s, root.filePath(u"docs"_s));
    QVERIFY(writer.create(u"blank"_s));
    const auto id = writer.id();
    QTextCursor cur(document(item.get()));
    cur.insertText(u"Conteúdo a preservar."_s);
    QString why;
    const auto invalid = storage::uuid();
    const QDir state(storage::stateDirectory());
    const auto draft = state.filePath(u"drafts/%1.json"_s.arg(invalid));
    const auto version = state.filePath(u"history/%1/%2.json"_s.arg(id, invalid));
    QVERIFY(storage::privateWrite(draft, "{}", why));
    QVERIFY(storage::privateWrite(version, "{}", why));
    QVERIFY(!writer.restoreDraft(invalid));
    QVERIFY(!writer.restoreRevision(invalid));
    QCOMPARE(writer.id(), id);
    QCOMPARE(document(item.get())->toPlainText(), u"Conteúdo a preservar."_s);
    QVERIFY(writer.dirty());
    QVERIFY(QFile::exists(draft));
    QVERIFY(QFile::exists(version));
}

static void useTemporaryWriterHome(const QTemporaryDir &root)
{
    qputenv("XDG_CONFIG_HOME", root.filePath(u"config"_s).toUtf8());
    qputenv("XDG_STATE_HOME", root.filePath(u"state"_s).toUtf8());
    qputenv("XDG_DATA_HOME", root.filePath(u"data"_s).toUtf8());
}

void WriterTest::recoveryHasOneLiveOwner()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    useTemporaryWriterHome(root);
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const auto key = storage::uuid();
    QString why;
    const auto draft = QDir(storage::stateDirectory()).filePath(u"drafts/%1.json"_s.arg(key));
    QVERIFY(storage::privateWrite(draft, R"({"title":"Draft","format":"text","content":"uma primeira frase"})", why));
    Writer first;
    Writer other;
    const std::unique_ptr<QObject> firstView(mount(component, first));
    const std::unique_ptr<QObject> otherView(mount(component, other));
    QVERIFY(firstView && otherView);
    QVERIFY(first.restoreDraft(key));
    QVERIFY(!other.restoreDraft(key));
    QVERIFY(!other.discardDraft(key));
    QTextCursor cur(document(firstView.get()));
    cur.movePosition(QTextCursor::End);
    cur.insertText(u" e outra"_s);
    QVERIFY(first.preserveDraft());
    QVERIFY(QFile::exists(draft));
    first.setting(u"directory"_s, root.filePath(u"docs"_s));
    QVERIFY(first.save());
    QVERIFY(!QFile::exists(draft));
    QVERIFY(other.openManaged(first.id()));
    QCOMPARE(document(otherView.get())->toPlainText(), u"uma primeira frase e outra"_s);
}

void WriterTest::failedDiscardSwitchKeepsEdits()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    useTemporaryWriterHome(root);
    QString why;
    const auto path = root.filePath(u"original.txt"_s);
    QVERIFY(storage::save(path, "original", {}, why));
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY(item);
    QVERIFY(writer.open(QUrl::fromLocalFile(path)));
    QTextCursor cur(document(item.get()));
    cur.movePosition(QTextCursor::End);
    cur.insertText(u" e edição"_s);
    QVERIFY(writer.preserveDraft());
    writer.setDiscardOnSwitch(true);
    QVERIFY(!writer.open(QUrl::fromLocalFile(root.filePath(u"ausente.txt"_s))));
    writer.setDiscardOnSwitch(false);
    QVERIFY(writer.dirty());
    QVERIFY(writer.save());
    QByteArray bytes;
    QVERIFY(storage::read(path, bytes, why));
    QCOMPARE(bytes, QStringLiteral("original e edição").toUtf8());
}

void WriterTest::externalHtmlRequiresExplicitConversion()
{
    QTemporaryDir root;
    QVERIFY(root.isValid());
    useTemporaryWriterHome(root);
    const auto path = root.filePath(u"externo.html"_s);
    const QByteArray original = "<p>original</p><img src=\"local.png\" alt=\"imagem\" />";
    QString why;
    QVERIFY(storage::save(path, original, {}, why));
    Writer writer;
    QQmlEngine engine;
    QQmlComponent component(&engine);
    const std::unique_ptr<QObject> item(mount(component, writer));
    QVERIFY(item);
    QVERIFY(writer.open(QUrl::fromLocalFile(path)));
    QVERIFY(!writer.requiresSaveConsent());
    QTextCursor cur(document(item.get()));
    cur.movePosition(QTextCursor::End);
    cur.insertText(u" e edição"_s);
    QVERIFY(writer.requiresSaveConsent());
    QVERIFY(!writer.save());
    QVERIFY(writer.saveAs(QUrl::fromLocalFile(root.filePath(u"cópia.html"_s)), false));
    QByteArray bytes;
    QVERIFY(storage::read(path, bytes, why));
    QCOMPARE(bytes, original);
    QVERIFY(writer.save(true));
    QVERIFY(storage::read(path, bytes, why));
    QVERIFY(bytes.contains("edi"));
    QVERIFY(!bytes.contains("local.png"));
}

QTEST_MAIN(WriterTest)
#include "writer_test.moc"
