/*
 * Copyright (c) 2026, LadybirdBrowser/ladybird contributors
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */

#include <AK/StringView.h>
#include <AK/Vector.h>
#include <UI/Qt/StringUtils.h>
#include <UI/Qt/Translation.h>

#include <QApplication>
#include <QByteArray>
#include <QCoreApplication>
#include <QEvent>
#include <QLatin1String>
#include <QLocale>
#include <QString>
#include <QTranslator>
#include <QWidget>
#include <QtGlobal>

#include <cstring>
#include <memory>

namespace Ladybird {

namespace {

// The compiled Qt Linguist catalog. Keeping a single shared catalog lets localize() and every installed
// DictionaryTranslator instance resolve strings identically, regardless of which QObject owns the translator.
std::unique_ptr<QTranslator> s_catalog;
bool s_initialized { false };
QString s_language_code { "en" };
QString s_language_override;

struct LanguageChangeListenerEntry {
    void* context { nullptr };
    LanguageChangeListener callback { nullptr };
};
Vector<LanguageChangeListenerEntry> s_language_change_listeners;
bool s_notifying_language_change_listeners { false };

static bool is_simplified_chinese_code(QString const& code)
{
    return code == QLatin1String("zh") || code == QLatin1String("zh-cn") || code == QLatin1String("zh-hans") || code == QLatin1String("zh-sg") || code == QLatin1String("zh-my");
}

static QString normalize_language_code(QString const& language)
{
    auto code = language.toLower().replace('_', '-');
    if (code.isEmpty() || code == QLatin1String("system") || code == QLatin1String("auto"))
        return QLocale::system().name().toLower().replace('_', '-');
    return code;
}

static QString resolve_language_code()
{
    auto language = s_language_override.isEmpty() ? qEnvironmentVariable("LADYBIRD_LANGUAGE") : s_language_override;
    if (language.isEmpty())
        language = QLocale::system().name();

    auto code = normalize_language_code(language);
    if (is_simplified_chinese_code(code))
        return QStringLiteral("zh-CN");
    return QStringLiteral("en");
}

static void rebuild_catalog()
{
    s_catalog = std::make_unique<QTranslator>();
    s_language_code = resolve_language_code();
    if (s_language_code != QLatin1String("zh-CN"))
        return;

    // The .qm file is embedded in the ladybird executable through ladybird.qrc and the Qt resource system added in
    // UI/Qt/CMakeLists.txt. English needs no catalog: Qt falls back to the source strings.
    if (!s_catalog->load(QStringLiteral(":/translations/ladybird_zh_CN.qm")))
        qWarning("Unable to load the Simplified Chinese translation catalog");
}

static void initialize()
{
    s_initialized = true;
    rebuild_catalog();
}

}

QString ui_language_code()
{
    if (!s_initialized)
        initialize();
    return s_language_code;
}

void set_ui_language(QString const& code)
{
    if (!s_initialized)
        initialize();

    auto raw = code.trimmed().toLower();
    auto follows_system = raw.isEmpty() || raw == QLatin1String("system") || raw == QLatin1String("auto");
    auto normalized = follows_system ? QString {} : normalize_language_code(code);
    s_language_override = normalized;
    auto resolved = follows_system ? resolve_language_code() : (is_simplified_chinese_code(normalized) ? QStringLiteral("zh-CN") : QStringLiteral("en"));

    // Only reload the catalog when the resolved language actually changed. Native controls that were created while a
    // previous language was active still need to be notified on every explicit language change.
    if (resolved != s_language_code) {
        s_language_code = resolved;
        rebuild_catalog();
    }

    // A listener may register or unregister another listener while we notify. Work from fixed snapshots, defer
    // removals, and skip entries that were removed during this notification.
    s_notifying_language_change_listeners = true;
    auto listener_count = s_language_change_listeners.size();
    for (decltype(listener_count) i = 0; i < listener_count; ++i) {
        auto listener = s_language_change_listeners[i];
        if (listener.callback)
            listener.callback(listener.context);
    }
    s_notifying_language_change_listeners = false;
    s_language_change_listeners.remove_all_matching([](auto const& listener) { return listener.callback == nullptr; });

    // Let Qt widgets that implement changeEvent() retranslate their tr() strings immediately. Settings can be applied
    // while the QApplication is still being created, so guard the Qt event delivery.
    if (qApp) {
        QEvent event(QEvent::LanguageChange);
        QCoreApplication::sendEvent(qApp, &event);
        for (auto* widget : QApplication::topLevelWidgets())
            QCoreApplication::sendEvent(widget, &event);
    }
}

bool ui_translation_enabled()
{
    if (!s_initialized)
        initialize();
    return !s_catalog->isEmpty();
}

void add_language_change_listener(void* context, LanguageChangeListener callback)
{
    s_language_change_listeners.append({ context, callback });
}

void remove_language_change_listener(void* context, LanguageChangeListener callback)
{
    if (s_notifying_language_change_listeners) {
        for (auto& listener : s_language_change_listeners) {
            if (listener.context == context && listener.callback == callback) {
                listener.callback = nullptr;
                return;
            }
        }
        return;
    }

    s_language_change_listeners.remove_first_matching([&](auto const& listener) {
        return listener.context == context && listener.callback == callback;
    });
}

QString localize(AK::StringView text)
{
    if (!s_initialized)
        initialize();

    if (text.is_empty())
        return {};

    auto utf8_source = QByteArray { text.characters_without_null_termination(), static_cast<qsizetype>(text.length()) };
    auto translated = s_catalog->translate("Ladybird", utf8_source.constData(), nullptr, -1);
    if (!translated.isEmpty())
        return translated;
    return qstring_from_ak_string(text);
}

QString localize(char const* text)
{
    return localize(AK::StringView { text, std::strlen(text) });
}

DictionaryTranslator::DictionaryTranslator(QObject* parent)
    : QTranslator(parent)
{
}

QString DictionaryTranslator::translate(char const*, char const* source_text, char const*, int) const
{
    if (!source_text)
        return {};

    // All fork-maintained strings live in the "Ladybird" context of ladybird_zh_CN.ts. Mapping every tr() context to
    // it means we do not have to rewrite upstream call sites just to add translations.
    if (!s_catalog)
        return {};
    return s_catalog->translate("Ladybird", source_text, nullptr, -1);
}

bool DictionaryTranslator::isEmpty() const
{
    // installTranslator() asks isEmpty() before any catalog has been initialized, so never dereference a missing
    // catalog here.
    return !s_catalog || s_catalog->isEmpty();
}

}
