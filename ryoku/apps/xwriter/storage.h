// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QByteArray>
#include <QJsonObject>
#include <QString>
#include <QTextDocument>
#include <functional>

class WriterDocument final : public QTextDocument
{
public:
    using QTextDocument::QTextDocument;
    QVariant loadResource(int, const QUrl &) override;
};

namespace storage {
enum class Format { Text, Markdown, Html };
enum class Encoding { Utf8, Utf8Bom, Utf16LE, Utf16BE };
struct Source {
    QString text;
    QByteArray version;
    Encoding encoding = Encoding::Utf8;
    QString newline = QStringLiteral("\n");
};

bool format(const QString &path, Format &out);
QString name(Format format);
QString localPath(const QUrl &url);
QString uuid();
bool validId(const QString &id);
QString timestamp();
QString dataDirectory();
QString stateDirectory();
QString lockPath(const QString &target);
QByteArray version(QByteArrayView bytes);
bool read(const QString &path, QByteArray &bytes, QString &error);
bool load(const QString &path, Source &source, QString &error);
void render(QTextDocument &document, const QString &text, Format format);
QString serialize(const QTextDocument &document, Format format);
QByteArray encode(QString text, Encoding encoding, const QString &newline);
bool save(const QString &path, const QByteArray &bytes, const QByteArray &expected, QString &error);
bool privateWrite(const QString &path, const QByteArray &bytes, QString &error);
QJsonObject readObject(const QString &path, QString &error, bool optional = true);
bool changeObject(const QString &path, const std::function<bool(QJsonObject &)> &edit, QString &error);
}
