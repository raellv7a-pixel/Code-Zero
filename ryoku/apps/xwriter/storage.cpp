// SPDX-License-Identifier: GPL-3.0-or-later
#include "storage.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QJsonDocument>
#include <QLockFile>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringConverter>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextFragment>
#include <QUrl>
#include <QUuid>

using namespace Qt::StringLiterals;

QVariant WriterDocument::loadResource(int type, const QUrl &)
{
    // A valid empty image also prevents the layout from trying another loader.
    if (type == ImageResource)
        return QImage{};
    return QByteArray{};
}

namespace storage {
namespace {
constexpr qint64 maxSize = 64 * 1024 * 1024;
constexpr auto privatePermissions = QFileDevice::ReadOwner | QFileDevice::WriteOwner;

bool fail(QString &error, const QString &message)
{
    error = message;
    return false;
}

QString secureDirectory(QStandardPaths::StandardLocation location)
{
    const QString path = QStandardPaths::writableLocation(location);
    if (!QFileInfo::exists(path) && QDir().mkpath(path))
        QFile::setPermissions(path, privatePermissions | QFileDevice::ExeOwner);
    return path;
}

bool prepare(QSaveFile &file, const QByteArray &bytes, QString &error, bool privateFile)
{
    if (bytes.size() > maxSize)
        return fail(error, u"O arquivo excede o limite de 64 MiB."_s);
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly)
        || (privateFile && !file.setPermissions(privatePermissions))
        || file.write(bytes) != bytes.size())
        return fail(error, file.errorString());
    return true;
}
}

bool format(const QString &path, Format &out)
{
    const auto suffix = QFileInfo(path).suffix().toLower();
    if (suffix == u"txt" || suffix.isEmpty()) out = Format::Text;
    else if (suffix == u"md" || suffix == u"markdown") out = Format::Markdown;
    else if (suffix == u"html" || suffix == u"htm") out = Format::Html;
    else return false;
    return true;
}

QString name(Format format)
{
    switch (format) {
    case Format::Text: return u"text"_s;
    case Format::Markdown: return u"markdown"_s;
    case Format::Html: return u"html"_s;
    }
    Q_UNREACHABLE();
}

QString localPath(const QUrl &url)
{
    if (!url.isLocalFile() || !url.host().isEmpty() || url.hasFragment() || url.hasQuery())
        return {};
    const QFileInfo info(url.toLocalFile());
    if (!info.isAbsolute() || info.isSymLink())
        return {};
    const auto parent = info.dir().canonicalPath();
    return parent.isEmpty() ? QString{} : QDir(parent).filePath(info.fileName());
}

QString uuid() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }

bool validId(const QString &id)
{
    const auto value = QUuid::fromString(id);
    return !value.isNull() && value.toString(QUuid::WithoutBraces) == id;
}

QString timestamp() { return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs); }
QString dataDirectory() { return secureDirectory(QStandardPaths::AppLocalDataLocation); }
QString stateDirectory() { return secureDirectory(QStandardPaths::StateLocation); }

QString lockPath(const QString &target)
{
    const QDir state(stateDirectory());
    state.mkpath(u"locks"_s);
    return state.filePath(u"locks/"_s + QString::fromLatin1(version(target.toUtf8()).toHex()) + u".lock"_s);
}

QByteArray version(QByteArrayView bytes) { return QCryptographicHash::hash(bytes, QCryptographicHash::Sha256); }

bool read(const QString &path, QByteArray &bytes, QString &error)
{
    error.clear();
    const QFileInfo info(path);
    if (info.isSymLink() || !info.isFile())
        return fail(error, u"O destino não é um arquivo regular."_s);
    if (info.size() > maxSize)
        return fail(error, u"O arquivo excede o limite de 64 MiB."_s);
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return fail(error, file.errorString());
    bytes = file.read(maxSize + 1);
    if (file.error() != QFileDevice::NoError)
        return fail(error, file.errorString());
    if (bytes.size() > maxSize)
        return fail(error, u"O arquivo excede o limite de 64 MiB."_s);
    return true;
}

bool load(const QString &path, Source &source, QString &error)
{
    QByteArray bytes;
    if (!read(path, bytes, error)) return false;
    using enum QStringConverter::Encoding;
    auto codec = Utf8;
    auto encoding = Encoding::Utf8;
    if (bytes.startsWith("\xEF\xBB\xBF")) encoding = Encoding::Utf8Bom;
    else if (bytes.startsWith("\xFF\xFE")) { encoding = Encoding::Utf16LE; codec = Utf16LE; }
    else if (bytes.startsWith("\xFE\xFF")) { encoding = Encoding::Utf16BE; codec = Utf16BE; }
    if (codec != Utf8 && bytes.size() % 2 != 0)
        return fail(error, u"Arquivo UTF-16 incompleto."_s);
    QStringDecoder decoder(codec, QStringConverter::Flag::Stateless);
    QString text = decoder(bytes);
    if (decoder.hasError() || text.contains(QChar::Null))
        return fail(error, u"Não é texto UTF-8 ou UTF-16 com BOM válido."_s);
    const auto crlf = text.count(u"\r\n");
    const auto lf = text.count(u'\n') - crlf;
    const auto cr = text.count(u'\r') - crlf;
    const QString newline = crlf > lf && crlf >= cr ? u"\r\n"_s : cr > lf ? u"\r"_s : u"\n"_s;
    text.replace(u"\r\n"_s, u"\n"_s);
    text.replace(u'\r', u'\n');
    source = {std::move(text), version(bytes), encoding, newline};
    return true;
}

void render(QTextDocument &document, const QString &text, Format format)
{
    const bool undo = document.isUndoRedoEnabled();
    document.setUndoRedoEnabled(false);
    switch (format) {
    case Format::Text: document.setPlainText(text); break;
    case Format::Markdown:
        document.setMarkdown(text, QTextDocument::MarkdownFeatures(QTextDocument::MarkdownDialectGitHub)
            | QTextDocument::MarkdownNoHTML);
        break;
    case Format::Html: document.setHtml(text); break;
    }
    if (format != Format::Text) {
        QList<QPair<int, int>> images;
        QList<QPair<int, int>> unsafeLinks;
        for (auto block = document.begin(); block.isValid(); block = block.next()) {
            for (auto it = block.begin(); !it.atEnd(); ++it) {
                const auto fragment = it.fragment();
                if (fragment.charFormat().isImageFormat()) images.emplaceBack(fragment.position(), fragment.length());
                const auto format = fragment.charFormat();
                if (format.isAnchor() && !format.anchorHref().isEmpty()) {
                    const auto scheme = QUrl(format.anchorHref(), QUrl::StrictMode).scheme();
                    if (scheme != u"https" && scheme != u"http" && scheme != u"mailto"
                        && !format.anchorHref().startsWith(u'#'))
                        unsafeLinks.emplaceBack(fragment.position(), fragment.length());
                }
            }
        }
        QTextCursor cursor(&document);
        for (const auto &[pos, length] : unsafeLinks) {
            cursor.setPosition(pos);
            cursor.setPosition(pos + length, QTextCursor::KeepAnchor);
            QTextCharFormat clean;
            clean.setAnchor(false);
            clean.setAnchorHref({});
            cursor.mergeCharFormat(clean);
        }
        for (auto it = images.crbegin(); it != images.crend(); ++it) {
            cursor.setPosition(it->first);
            cursor.setPosition(it->first + it->second, QTextCursor::KeepAnchor);
            cursor.removeSelectedText();
        }
    }
    document.setUndoRedoEnabled(undo);
    document.setModified(false);
}

QString serialize(const QTextDocument &document, Format format)
{
    switch (format) {
    case Format::Text: return document.toRawText().replace(QChar::ParagraphSeparator, u'\n').replace(QChar::LineSeparator, u'\n');
    case Format::Markdown: return document.toMarkdown(QTextDocument::MarkdownDialectGitHub);
    case Format::Html: {
        auto html = document.toHtml();
        const auto tag = html.indexOf(u"<body style=\"");
        const auto end = tag < 0 ? -1 : html.indexOf(u"\">", tag + 13);
        // Qt emits the current view's default font as body CSS. Inline styling
        // is document content; the default font/zoom is not.
        if (end >= 0) html.replace(tag, end - tag + 2, u"<body>"_s);
        return html;
    }
    }
    Q_UNREACHABLE();
}

QByteArray encode(QString text, Encoding encoding, const QString &newline)
{
    if (newline != u"\n") text.replace(u"\n"_s, newline);
    if (encoding == Encoding::Utf8) return text.toUtf8();
    const auto codec = encoding == Encoding::Utf16LE ? QStringConverter::Utf16LE
        : encoding == Encoding::Utf16BE ? QStringConverter::Utf16BE : QStringConverter::Utf8;
    QStringEncoder encoder(codec, QStringConverter::Flag::WriteBom);
    return encoder(text);
}

bool save(const QString &path, const QByteArray &bytes, const QByteArray &expected, QString &error)
{
    error.clear();
    QLockFile lock(lockPath(path));
    if (!lock.tryLock()) return fail(error, u"O arquivo está sendo salvo em outra janela."_s);
    auto matches = [&]() {
        QFileInfo info(path);
        if (info.isSymLink()) return fail(error, u"Links simbólicos não podem ser sobrescritos."_s);
        if (!info.exists() && expected.isEmpty()) return true;
        if (!info.isFile() || !info.isWritable()) return fail(error, u"Destino ausente, sem permissão ou não regular."_s);
        QByteArray existing;
        if (!read(path, existing, error)) return false;
        if (version(existing) == expected) return true;
        return fail(error, u"O arquivo mudou fora desta janela. Abra novamente ou salve uma cópia."_s);
    };
    if (!matches()) return false;
    QSaveFile file(path);
    if (!prepare(file, bytes, error, false) || !matches()) return false;
    return file.commit() || fail(error, file.errorString());
}

bool privateWrite(const QString &path, const QByteArray &bytes, QString &error)
{
    error.clear();
    const QFileInfo info(path);
    if (info.isSymLink() || (info.exists() && !info.isFile()))
        return fail(error, u"O destino não é um arquivo regular."_s);
    if (!info.dir().exists() && !QDir().mkpath(info.dir().absolutePath()))
        return fail(error, u"Não foi possível criar o diretório de recuperação."_s);
    QSaveFile file(path);
    return prepare(file, bytes, error, true) && (file.commit() || fail(error, file.errorString()));
}

QJsonObject readObject(const QString &path, QString &error, bool optional)
{
    error.clear();
    const QFileInfo info(path);
    if (optional && !info.isSymLink() && !info.exists()) return {};
    QByteArray bytes;
    if (!read(path, bytes, error)) return {};
    const auto parsed = QJsonDocument::fromJson(bytes);
    if (!parsed.isObject()) {
        error = u"O arquivo de metadados está ilegível. Ele foi preservado."_s;
        return {};
    }
    return parsed.object();
}

bool changeObject(const QString &path, const std::function<bool(QJsonObject &)> &edit, QString &error)
{
    QLockFile lock(lockPath(path));
    if (!lock.tryLock()) return fail(error, u"Os metadados estão sendo atualizados em outra janela."_s);
    auto state = readObject(path, error);
    if (!error.isEmpty()) return false;
    if (!edit(state)) return true;
    return privateWrite(path, QJsonDocument(state).toJson(QJsonDocument::Compact), error);
}
}
