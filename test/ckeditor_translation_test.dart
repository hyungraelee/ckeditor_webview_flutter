// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:io';

import 'package:ckeditor_webview_flutter/ckeditor_webview_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fake_translation_server.dart';
import 'support/fake_webview_platform.dart';

void main() {
  late FakeWebViewPlatform platform;
  late FakeTranslationServer server;

  setUp(() {
    platform = FakeWebViewPlatform();
    WebViewPlatform.instance = platform;
    server = FakeTranslationServer();
    final previous = HttpOverrides.current;
    HttpOverrides.global = server;
    addTearDown(() => HttpOverrides.global = previous);
  });

  /// Opens an editor on a device using [locale] and returns its UI language.
  Future<String> openEditor(
    WidgetTester tester,
    Locale locale, {
    String? editorAsset,
  }) async {
    tester.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    final controller = CkEditorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: CkEditorWebView(controller: controller, editorAsset: editorAsset),
    ));
    platform.current.finishLoading(editorAsset == null
        ? bundledDocument
        : 'file:///app/flutter_assets/$editorAsset');
    await tester.pump();
    final language = platform.current.options!['uiLanguage'] as String;
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    return language;
  }

  testWidgets('English never contacts the translation host', (tester) async {
    expect(await openEditor(tester, const Locale('en', 'GB')), 'en');
    expect(server.requests, isEmpty);
    expect(platform.current.translationScripts, isEmpty);
  });

  testWidgets('the bundled engine registers a matching legacy translation',
      (tester) async {
    expect(await openEditor(tester, const Locale('ko', 'KR')), 'ko');
    expect(
        server.requests.single,
        Uri.parse('https://cdn.ckeditor.com/ckeditor5/41.4.1/super-build/'
            'translations/ko.js'));
    expect(server.closedClients, 1);
    final script = platform.current.translationScripts.single;
    expect(script, contains('/* translation */'));
    expect(script, contains('["ko"]?.dictionary'));
  });

  testWidgets('generated engines request translations of their own version',
      (tester) async {
    for (final (version, format, path) in [
      ('41.0.0', 'legacy', '41.0.0/super-build/translations/ko.js'),
      ('43.1.0', 'umd', '43.1.0/translations/ko.umd.js'),
    ]) {
      platform.bundleInfo = {
        'protocol': 2,
        'version': version,
        'translationFormat': format,
      };
      expect(
        await openEditor(tester, const Locale('ko'),
            editorAsset: 'assets/ckeditor.html'),
        'ko',
      );
      expect(server.requests.last.path, '/ckeditor5/$path');
    }
  });

  testWidgets('regional locales use the names published by CKEditor',
      (tester) async {
    const hant = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    const hansInHongKong = Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'HK');
    const serbianLatin =
        Locale.fromSubtags(languageCode: 'sr', scriptCode: 'Latn');
    for (final (locale, language) in const [
      (Locale('zh', 'TW'), 'zh'),
      (hant, 'zh'),
      (hansInHongKong, 'zh-cn'),
      (Locale('zh', 'CN'), 'zh-cn'),
      (Locale('pt', 'BR'), 'pt-br'),
      (Locale('pt', 'PT'), 'pt'),
      (Locale('es', 'CO'), 'es-co'),
      (Locale('de', 'CH'), 'de-ch'),
      (serbianLatin, 'sr-latn'),
      (Locale('sr'), 'sr'),
    ]) {
      expect(await openEditor(tester, locale), language, reason: '$locale');
      expect(server.requests.last.pathSegments.last, '$language.js');
      expect(platform.current.translationScripts.single,
          contains('["$language"]?.dictionary'));
    }
  });

  testWidgets('download failures keep the English editor', (tester) async {
    Future<void> expectEnglish(String reason) async {
      expect(await openEditor(tester, const Locale('ko')), 'en',
          reason: reason);
      expect(platform.current.translationScripts, isEmpty, reason: reason);
    }

    server.statusCode = HttpStatus.notFound;
    await expectEnglish('missing translation');
    server.statusCode = HttpStatus.ok;
    server.body = [];
    await expectEnglish('empty translation');
    server.body = List.filled(256 * 1024 + 1, 0x20);
    await expectEnglish('oversized translation');
    server.body = [0xff];
    await expectEnglish('invalid UTF-8');
    server.connectionError = const SocketException('Fixture is offline');
    await expectEnglish('offline');
    expect(server.requests, hasLength(5));
    expect(server.closedClients, 5);
  });

  testWidgets('a translation the engine cannot register keeps English',
      (tester) async {
    platform.registerTranslation = () => false;
    expect(await openEditor(tester, const Locale('ko')), 'en');
    platform.registerTranslation = () => throw StateError('Fixture failure');
    expect(await openEditor(tester, const Locale('ko')), 'en');
    expect(platform.current.translationScripts, hasLength(1));
  });
}
