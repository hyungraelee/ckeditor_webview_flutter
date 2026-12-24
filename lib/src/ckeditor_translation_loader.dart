// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;

import 'ckeditor_engine.dart';

const _translationTimeout = Duration(seconds: 3);

typedef CkEditorTranslation = ({String language, String script});

/// Downloads the UI translation for [locale] that matches [engine]. Returns
/// null for English and whenever no translation is available.
Future<CkEditorTranslation?> loadCkEditorTranslation(
  Locale locale,
  CkEditorEngine engine,
) async {
  final language = _translationLanguage(locale);
  if (language == 'en') return null;

  final client = HttpClient()..connectionTimeout = _translationTimeout;
  try {
    final script = await (() async {
      final uri = Uri.https(
        'cdn.ckeditor.com',
        engine.isModern
            ? '/ckeditor5/${engine.version}/translations/$language.umd.js'
            : '/ckeditor5/${engine.version}/super-build/translations/'
                '$language.js',
      );
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return null;
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) return null;
      }
      final source = utf8.decode(bytes);
      return source.isEmpty ? null : source;
    })()
        .timeout(_translationTimeout);
    return script == null ? null : (language: language, script: script);
  } catch (_) {
    // Localization is optional; the local English editor must still start.
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Registers [translation] in the editor document and returns the UI language
/// that the editor can use. Both translation formats register themselves in
/// window.CKEDITOR_TRANSLATIONS.
Future<String> registerCkEditorTranslation(
  CkEditorTranslation? translation,
  Future<Object> Function(String script) execute,
) async {
  if (translation == null) return 'en';
  final (:language, :script) = translation;
  try {
    final registered = await execute(
      '(() => { $script\n'
      'return !!window.CKEDITOR_TRANSLATIONS?.'
      '[${jsonEncode(language)}]?.dictionary; })()',
    );
    return registered == true ? language : 'en';
  } catch (_) {
    // A failed translation must not prevent the local English editor.
    return 'en';
  }
}

String _translationLanguage(Locale locale) {
  final language = locale.languageCode.toLowerCase();
  final country = locale.countryCode?.toUpperCase();
  if (language == 'zh') {
    return locale.scriptCode == 'Hant' ||
            (locale.scriptCode != 'Hans' &&
                const {'TW', 'HK', 'MO'}.contains(country))
        ? 'zh'
        : 'zh-cn';
  }
  if (language == 'pt' && country == 'BR') return 'pt-br';
  if (language == 'es' && country == 'CO') return 'es-co';
  if (language == 'de' && country == 'CH') return 'de-ch';
  if (language == 'sr' && locale.scriptCode == 'Latn') return 'sr-latn';
  return language;
}
