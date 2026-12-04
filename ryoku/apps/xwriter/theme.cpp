#include "theme.h"

#include <QColor>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

#include <algorithm>
#include <cmath>

namespace {
QColor mix(const QColor &base, const QColor &top, qreal amount)
{
    return QColor::fromRgbF(base.redF() + (top.redF() - base.redF()) * amount,
                           base.greenF() + (top.greenF() - base.greenF()) * amount,
                           base.blueF() + (top.blueF() - base.blueF()) * amount);
}

qreal luminance(const QColor &color)
{
    const auto linear = [](qreal n) {
        return n <= .04045 ? n / 12.92 : std::pow((n + .055) / 1.055, 2.4);
    };
    return .2126 * linear(color.redF()) + .7152 * linear(color.greenF()) + .0722 * linear(color.blueF());
}

qreal contrast(const QColor &a, const QColor &b)
{
    const auto [low, high] = std::minmax({luminance(a), luminance(b)});
    return (high + .05) / (low + .05);
}

QColor readable(const QColor &preferred, const QColor &base)
{
    if (contrast(preferred, base) >= 4.5)
        return preferred;
    const QColor black(Qt::black), white(Qt::white);
    const auto end = contrast(white, base) >= contrast(black, base) ? white : black;
    for (int step = 1; step < 12; ++step) {
        const auto candidate = mix(preferred, end, step / 12.0);
        if (contrast(candidate, base) >= 4.5)
            return candidate;
    }
    return end;
}

QString font(const QJsonObject &appearance, const QString &key, const QString &fallback)
{
    const auto value = appearance.value(key).toString().trimmed();
    return value.isEmpty() || value.size() > 128 ? fallback : value;
}

qreal metric(const QJsonObject &object, const QString &key, qreal fallback, qreal min, qreal max)
{
    const auto value = object.value(key).toDouble(fallback);
    return std::isfinite(value) && value >= 0 ? std::clamp(value, min, max) : fallback;
}

QVariantMap palette(const QJsonObject &roles = {}, const QJsonObject &appearance = {},
                    const QJsonObject &material = {}, bool reduceMotion = false)
{
    const auto role = [&roles](const QString &key, const QColor &fallback) {
        const QColor color(roles.value(key).toString());
        return color.isValid() ? color : fallback;
    };
    const auto surface = role(QStringLiteral("surface"), QColor(QStringLiteral("#0f0f11")));
    const auto scheme = appearance.value(QStringLiteral("scheme")).toString();
    const bool light = scheme == QStringLiteral("light") || (scheme != QStringLiteral("dark") && luminance(surface) > .42);
    const auto neutral = [light](const char *dark, const char *bright) { return QColor(QString::fromLatin1(light ? bright : dark)); };
    const auto plate = material.value(QStringLiteral("plate")).toString();
    const auto edge = material.value(QStringLiteral("edge")).toString();
    const auto tintValue = material.value(QStringLiteral("tint"));
    const auto blurValue = material.value(QStringLiteral("blur"));
    const auto isUnit = [](const QJsonValue &v) { return v.isDouble() && v.toDouble() >= 0 && v.toDouble() <= 1; };
    const bool glass = material.value(QStringLiteral("glass")).toBool() && isUnit(tintValue) && isUnit(blurValue);
    const qreal tint = glass ? tintValue.toDouble() : 1;

    const auto canvas = mix(neutral("#0f0f11", "#f5f5f7"), surface, .78);
    const auto rail = mix(neutral("#161618", "#ebebee"), role(QStringLiteral("surfaceContainerLow"), neutral("#161618", "#ebebee")), .66);
    const auto raised = mix(neutral("#1e1e21", "#ffffff"), role(QStringLiteral("surfaceContainerHigh"), neutral("#1e1e21", "#ffffff")), .7);
    const auto accent = role(QStringLiteral("primary"), QColor(QStringLiteral("#a5b7ff")));
    const auto solid = neutral("#ffffff", "#1d1d1f");
    const auto railInk = readable(role(QStringLiteral("onSurface"), solid), rail);
    const auto muted = readable(role(QStringLiteral("onSurfaceVariant"), neutral("#a6a6ad", "#626269")), rail);
    const auto selection = mix(rail, accent, light ? .13 : .16);
    const auto toolbar = mix(rail, raised, plate == QStringLiteral("solid") ? .8 : (glass ? .40 + .35 * (1 - tint) : .32));
    const auto panelRadius = metric(appearance, QStringLiteral("radiusPanel"), 16, 0, 64);
    const auto angular = appearance.value(QStringLiteral("preset")).toString() == QStringLiteral("angular");
    const auto line = mix(rail, role(QStringLiteral("outlineVariant"), solid),
                          edge == QStringLiteral("none") ? .03 : edge == QStringLiteral("light") ? .27 : .15);
    const auto pick = [light](qreal dark, qreal bright) { return light ? bright : dark; };
    return {
        {QStringLiteral("active"), !roles.isEmpty()}, {QStringLiteral("light"), light},
        {QStringLiteral("canvas"), canvas}, {QStringLiteral("rail"), rail}, {QStringLiteral("raised"), raised},
        {QStringLiteral("toolbar"), toolbar}, {QStringLiteral("line"), line},
        {QStringLiteral("hover"), mix(rail, solid, pick(.10, .075))},
        {QStringLiteral("pressed"), mix(rail, solid, pick(.15, .11))},
        {QStringLiteral("ink"), readable(railInk, canvas)}, {QStringLiteral("railInk"), railInk},
        {QStringLiteral("muted"), muted}, {QStringLiteral("accent"), accent},
        {QStringLiteral("iconLiquid"), material.value(QStringLiteral("glass")).toBool()},
        {QStringLiteral("accentInk"), readable(accent, selection)}, {QStringLiteral("selection"), selection},
        {QStringLiteral("onAccent"), readable(role(QStringLiteral("onPrimary"), neutral("#101019", "#ffffff")), accent)},
        {QStringLiteral("solid"), solid}, {QStringLiteral("onSolid"), neutral("#0f0f11", "#ffffff")},
        {QStringLiteral("danger"), readable(role(QStringLiteral("error"), neutral("#ff8c87", "#ac2626")), rail)},
        {QStringLiteral("glow"), pick(.36, .22) * (glass ? 1 + .24 * (1 - tint) : 1)},
        {QStringLiteral("fontUi"), font(appearance, QStringLiteral("fontUi"), QStringLiteral("Sans Serif"))},
        {QStringLiteral("fontDisplay"), font(appearance, QStringLiteral("fontDisplay"), QStringLiteral("Sans Serif"))},
        {QStringLiteral("fontMono"), font(appearance, QStringLiteral("fontMono"), QStringLiteral("Monospace"))},
        {QStringLiteral("density"), metric(appearance, QStringLiteral("spacing"), 1, .8, 1.35)},
        {QStringLiteral("scale"), metric(appearance, QStringLiteral("scale"), 1, .75, 1.6)},
        {QStringLiteral("radius"), metric(appearance, QStringLiteral("radiusControl"), 10, 0, 48)},
        {QStringLiteral("panelRadius"), panelRadius},
        {QStringLiteral("writingRadius"), angular ? 0 : panelRadius},
        {QStringLiteral("motion"), reduceMotion ? 0 : metric(appearance, QStringLiteral("motionMs"), 180, 0, 1000)}
    };
}

QVariantMap decode(const QByteArray &bytes)
{
    const auto snapshot = QJsonDocument::fromJson(bytes).object();
    if (snapshot.value(QStringLiteral("schema")).toDouble() != 1 || !snapshot.value(QStringLiteral("appearance")).isObject())
        return {};
    const auto roles = snapshot.value(QStringLiteral("roles")).toObject();
    static const QRegularExpression hex(QStringLiteral("\\A#[0-9a-fA-F]{6}\\z"));
    static constexpr const char *required[] = {
        "primary", "onPrimary", "secondary", "onSecondary", "tertiary", "onTertiary", "background", "onBackground",
        "surface", "onSurface", "surfaceContainerLow", "surfaceContainer", "surfaceContainerHigh", "onSurfaceVariant",
        "outline", "outlineVariant", "inverseSurface", "inverseOnSurface", "error", "onError"
    };
    for (const auto *key : required)
        if (!hex.match(roles.value(QLatin1StringView(key)).toString()).hasMatch())
            return {};
    return palette(roles, snapshot.value(QStringLiteral("appearance")).toObject(),
                   snapshot.value(QStringLiteral("material")).toObject(), snapshot.value(QStringLiteral("reduceMotion")).toBool());
}
}

Theme::Theme(QObject *parent) : QObject(parent), m_tokens(palette())
{
    const auto runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (!QDir::isAbsolutePath(runtime))
        return;
    m_path = QDir(runtime).filePath(QStringLiteral("code-zero-style-x-theme.json"));
    m_refresh.setSingleShot(true);
    m_refresh.setInterval(65);
    m_missing.setSingleShot(true);
    m_missing.setInterval(900);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this] { m_refresh.start(); });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] { m_refresh.start(); });
    connect(&m_refresh, &QTimer::timeout, this, &Theme::reload);
    connect(&m_missing, &QTimer::timeout, this, [this] { publish(palette()); });
    reload();
}

void Theme::setFollow(bool follow)
{
    if (m_follow == follow)
        return;
    m_follow = follow;
    if (follow) {
        reload();
    } else {
        m_refresh.stop();
        m_missing.stop();
        const auto paths = m_watcher.files() + m_watcher.directories();
        if (!paths.isEmpty())
            m_watcher.removePaths(paths);
        publish(palette());
    }
    emit followChanged();
}

void Theme::reload()
{
    if (!m_follow || m_path.isEmpty())
        return;
    const QFileInfo file(m_path);
    const auto directory = file.absolutePath();
    if (m_watcher.directories().isEmpty())
        m_watcher.addPath(directory);
    const auto missing = [this] {
        if (m_tokens.value(QStringLiteral("active")).toBool() && !m_missing.isActive())
            m_missing.start();
    };
    if (!file.exists()) { missing(); return; }
    if (m_watcher.files().isEmpty())
        m_watcher.addPath(m_path);
    QFile input(m_path);
    constexpr qint64 limit = 64 * 1024;
    if (!file.isFile() || !input.open(QIODevice::ReadOnly)) { missing(); return; }
    const auto bytes = input.read(limit + 1);
    if (bytes.size() > limit || input.error() != QFileDevice::NoError) { missing(); return; }
    const auto tokens = decode(bytes);
    if (tokens.isEmpty()) { missing(); return; }
    m_missing.stop();
    publish(tokens);
}

void Theme::publish(const QVariantMap &tokens)
{
    if (m_tokens == tokens)
        return;
    m_tokens = tokens;
    emit tokensChanged();
}
