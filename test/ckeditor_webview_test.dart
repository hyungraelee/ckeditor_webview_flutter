// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:ckeditor_webview_flutter/ckeditor_webview_flutter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fake_webview_platform.dart';

const generatedAsset = 'assets/ckeditor.html';
const generatedDocument = 'file:///app/flutter_assets/$generatedAsset';

void main() {
  late FakeWebViewPlatform platform;
  late CkEditorController controller;

  setUp(() {
    platform = FakeWebViewPlatform();
    WebViewPlatform.instance = platform;
  });

  /// Creates the controller inside the test's fake-time zone. A command queue
  /// created in setUp would wait for real microtasks and never complete here.
  void editorTest(String description, WidgetTesterCallback body) =>
      testWidgets(description, (tester) async {
        controller = CkEditorController();
        addTearDown(controller.dispose);
        await body(tester);
      });

  /// Finish the native load, then let the bridge announce readiness.
  Future<void> makeReady(WidgetTester tester,
      [String document = bundledDocument]) async {
    platform.current.finishLoading(document);
    await tester.pump();
    // The bridge announces readiness only after Flutter initializes it.
    expect(platform.current.options, isNotNull);
    platform.current.event('ready');
    await tester.pump();
    final displayed = tester.widget<WebViewWidget>(find.byType(WebViewWidget));
    expect(displayed.platform.params.controller, same(platform.current));
  }

  Future<void> removeEditor(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Let the best-effort bridge cleanup finish before the test ends.
    await tester.pump();
  }

  editorTest('loads the bundled asset and passes its options to the bridge',
      (tester) async {
    var ready = 0;
    await tester.pumpWidget(screen(CkEditorWebView(
      controller: controller,
      initialHtml: '<p>Seed</p>',
      readOnly: true,
      toolbarItems: const ['bold'],
      changeDebounce: const Duration(milliseconds: 50),
      onReady: () => ready++,
    )));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(platform.current.loadedAsset,
        'packages/ckeditor_webview_flutter/assets/editor/index.html');

    platform.current.finishLoading();
    await tester.pump();
    final options = platform.current.options!;
    expect(options['initialHtml'], '<p>Seed</p>');
    expect(options['readOnly'], true);
    expect(options['toolbarItems'], ['bold']);
    expect(options['changeDebounceMs'], 50);
    expect(options['uiLanguage'], 'en');
    expect(options['licenseKey'], isNull);
    expect(controller.state, CkEditorState.loading);

    platform.current.event('ready');
    await tester.pump();
    expect(ready, 1);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(await controller.getHtml(), '<p>Seed</p>');
    await removeEditor(tester);
    expect(platform.current.destroyCalls, 1);
  });

  editorTest('only the editor document can be opened', (tester) async {
    final blocked = <Uri>[];
    await tester.pumpWidget(screen(CkEditorWebView(
      controller: controller,
      onNavigationBlocked: blocked.add,
    )));
    final webView = platform.current;
    Future<void> expectBlocked(String url) async {
      expect(await webView.navigate(url), NavigationDecision.prevent);
      expect(blocked.last, Uri.parse(url));
    }

    const foreign = [
      'https://example.com/',
      '$bundledDocument?query=1',
      'file:///app/flutter_assets/other.html',
    ];
    for (final url in foreign) {
      await expectBlocked(url);
    }
    expect(
        await webView.navigate(bundledDocument), NavigationDecision.navigate);
    webView.finishLoading();
    await tester.pump();
    expect(await webView.navigate('$bundledDocument#section'),
        NavigationDecision.navigate);
    expect(blocked, hasLength(foreign.length));
    for (final url in foreign) {
      await expectBlocked(url);
    }
    // Once loaded, the same asset under another root is a different document.
    await expectBlocked(bundledDocument.replaceFirst('/app/', '/other/'));
    await removeEditor(tester);
  });

  editorTest('a foreign page is fatal and never initializes the bridge',
      (tester) async {
    const foreign = 'file:///app/flutter_assets/other.html';
    final errors = <CkEditorError>[];
    await tester.pumpWidget(
        screen(CkEditorWebView(controller: controller, onError: errors.add)));
    platform.current.startPage(foreign);
    await tester.pump();
    expect(errors.single.code, 'navigation_blocked');
    expect(controller.state, CkEditorState.error);
    await tester.tap(find.text('Retry'));
    await tester.pump();

    // Finishing a foreign page must not count as loading the editor either.
    platform.current
      ..startPage(bundledDocument)
      ..finishPage(foreign);
    await tester.pump();
    expect(platform.current.initializeCalls, 0);
    platform.current.finishPage(bundledDocument);
    await tester.pump();
    expect(platform.current.initializeCalls, 1);
    expect(errors, hasLength(1));
    await removeEditor(tester);
  });

  editorTest('a repeated finish event initializes the bridge once',
      (tester) async {
    await tester.pumpWidget(screen(CkEditorWebView(controller: controller)));
    platform.current.finishLoading();
    platform.current.finishPage(bundledDocument);
    await tester.pump();
    platform.current.finishPage(bundledDocument);
    await tester.pump();
    expect(platform.current.initializeCalls, 1);
    await removeEditor(tester);
  });

  editorTest('a document that cannot be loaded offers a retry', (tester) async {
    final errors = <CkEditorError>[];
    platform.loadError = StateError('Fixture failure');
    await tester.pumpWidget(
        screen(CkEditorWebView(controller: controller, onError: errors.add)));
    await tester.pump();
    expect(errors.single.code, 'webview_load_failed');
    expect(errors.single.cause, platform.loadError);
    platform.loadError = null;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await makeReady(tester);
    expect(controller.isReady, true);
    await removeEditor(tester);
  });

  editorTest('bridge events reach the current widget callbacks',
      (tester) async {
    final log = <String>[];
    Widget editor(String name) => screen(CkEditorWebView(
          controller: controller,
          enableContentStats: true,
          onFocus: () => log.add('$name focus'),
          onBlur: () => log.add('$name blur'),
          onChanged: (html) => log.add('$name $html'),
          onContentStatsChanged: (stats) => log.add('$name ${stats.text}'),
        ));
    void send(FakeWebView webView) => webView
      ..event('focus')
      ..event('blur')
      ..event('change', {'html': 'html'})
      ..event('contentStats', {'text': 'text', 'isEmpty': false});

    await tester.pumpWidget(editor('first'));
    await makeReady(tester);
    await tester.pumpWidget(editor('second'));
    send(platform.current);
    expect(log, ['second focus', 'second blur', 'second html', 'second text']);
    log.clear();
    await removeEditor(tester);
    send(platform.current);
    expect(log, isEmpty);
  });

  editorTest('leaving the app takes a snapshot of a ready editor',
      (tester) async {
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    Future<void> leave() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
    }

    await tester.pumpWidget(screen(CkEditorWebView(controller: controller)));
    await leave();
    expect(platform.current.commands, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await makeReady(tester);
    platform.current.html = '<p>Not reported yet</p>';
    await leave();
    expect(platform.current.commands.single.$1, 'getHtml');
    expect(controller.cachedHtml, '<p>Not reported yet</p>');
    await removeEditor(tester);
  });

  editorTest('custom builders replace the loading and error views',
      (tester) async {
    VoidCallback? retry;
    Widget editor() => screen(CkEditorWebView(
          controller: controller,
          loadingBuilder: (_) => const Text('Custom loading'),
          errorBuilder: (_, error, callback) {
            retry = callback;
            return Text('Custom ${error.code}');
          },
        ));
    await tester.pumpWidget(editor());
    expect(find.text('Custom loading'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    platform.current.failResource(isForMainFrame: true);
    await tester.pump();
    expect(find.text('Custom webview_load_failed'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    retry!();
    await tester.pump();
    await makeReady(tester);
    expect(find.text('Custom loading'), findsNothing);

    controller.dispose();
    await tester.pumpWidget(editor());
    expect(find.text('Custom disposed'), findsOneWidget);
    expect(retry, isNull);
    await removeEditor(tester);
  });

  editorTest('height is fixed, fills bounded space, or falls back to 360',
      (tester) async {
    Future<void> expectHeight(Widget parent, double height) async {
      await tester.pumpWidget(screen(parent));
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(tester.getSize(find.byType(CkEditorWebView)).height, height);
      await removeEditor(tester);
    }

    await expectHeight(
        Align(child: CkEditorWebView(controller: controller, height: 240)),
        240);
    await expectHeight(
        Align(child: CkEditorWebView(controller: controller)), 600);
    await expectHeight(
        ListView(children: [CkEditorWebView(controller: controller)]), 360);
  });

  editorTest('a reloaded page is fatal and retry restores the last snapshot',
      (tester) async {
    final errors = <CkEditorError>[];
    await tester.pumpWidget(screen(CkEditorWebView(
      controller: controller,
      initialHtml: '<p>Seed</p>',
      onError: errors.add,
    )));
    await makeReady(tester);
    platform.current.event('change', {'html': '<p>Edited</p>'});
    platform.current.startPage(bundledDocument);
    await tester.pump();
    expect(errors.single.code, 'webview_reloaded');
    expect(controller.state, CkEditorState.error);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(platform.webViews, hasLength(2));
    await makeReady(tester);
    expect(platform.current.options!['initialHtml'], '<p>Edited</p>');
    expect(controller.isReady, true);
    expect(find.text('Retry'), findsNothing);
    await removeEditor(tester);
  });

  editorTest('a creation failure reported after ready offers a retry',
      (tester) async {
    final errors = <CkEditorError>[];
    await tester.pumpWidget(
        screen(CkEditorWebView(controller: controller, onError: errors.add)));
    await makeReady(tester);
    platform.current.event(
        'error', {'code': 'editor_create_failed', 'message': 'Late failure'});
    await tester.pump();
    expect(errors.single.code, 'editor_create_failed');
    expect(controller.state, CkEditorState.error);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await makeReady(tester);
    expect(controller.isReady, true);
    await removeEditor(tester);
  });

  editorTest('only main-frame resource failures stop the editor',
      (tester) async {
    final errors = <CkEditorError>[];
    await tester.pumpWidget(
        screen(CkEditorWebView(controller: controller, onError: errors.add)));
    platform.current.failResource(isForMainFrame: false);
    expect(errors, isEmpty);
    platform.current.failResource(isForMainFrame: true);
    await tester.pump();
    expect(errors.single.code, 'webview_load_failed');
    expect(find.text('Retry'), findsOneWidget);
    await removeEditor(tester);
  });

  editorTest('an invalid asset key is rejected before creating a WebView',
      (tester) async {
    for (final asset in [
      '../ckeditor.html',
      'https://example.com/a.html',
      'a.js'
    ]) {
      final errors = <CkEditorError>[];
      await tester.pumpWidget(screen(CkEditorWebView(
        key: ValueKey(asset),
        controller: controller,
        editorAsset: asset,
        onError: errors.add,
      )));
      await tester.pump();
      expect(errors.single.code, 'invalid_editor_asset');
      expect(find.text(errors.single.message), findsOneWidget);
      expect(platform.webViews, isEmpty);
      expect(controller.state, CkEditorState.notInitialized);
    }
  });

  editorTest('a second editor cannot take over an attached controller',
      (tester) async {
    final errors = <CkEditorError>[];
    await tester.pumpWidget(screen(Column(children: [
      CkEditorWebView(controller: controller, height: 200),
      CkEditorWebView(controller: controller, height: 200, onError: errors.add),
    ])));
    await tester.pump();
    expect(errors.single.code, 'controller_already_attached');
    expect(controller.state, CkEditorState.loading);
    await removeEditor(tester);
  });

  editorTest('remounting a controller restores content and applies readOnly',
      (tester) async {
    Widget editor(String key, {bool readOnly = false}) => screen(
          CkEditorWebView(
            key: ValueKey(key),
            controller: controller,
            initialHtml: '<p>Seed</p>',
            readOnly: readOnly,
          ),
        );
    await tester.pumpWidget(editor('first'));
    await makeReady(tester);
    final first = platform.current;
    first.event('change', {'html': '<p>Edited</p>'});

    // The new element attaches before Flutter disposes a replaced element, so
    // screens remount by removing the previous editor first.
    await tester.pumpWidget(screen(const SizedBox()));
    await tester.pump();
    expect(first.destroyCalls, 1);
    expect(controller.state, CkEditorState.notInitialized);

    await tester.pumpWidget(editor('second'));
    await makeReady(tester);
    expect(platform.current.options!['initialHtml'], '<p>Edited</p>');
    await tester.pumpWidget(editor('second', readOnly: true));
    await tester.pump();
    expect(platform.webViews, hasLength(2));
    expect(platform.current.commands.single.$1, 'setReadOnly');
    expect(platform.current.commands.single.$2, [true]);
    await removeEditor(tester);
  });

  editorTest('swapping the controller opens a new editor', (tester) async {
    final other = CkEditorController();
    addTearDown(other.dispose);
    await tester.pumpWidget(screen(CkEditorWebView(controller: controller)));
    await makeReady(tester);
    await tester.pumpWidget(screen(CkEditorWebView(controller: other)));
    await tester.pump();
    expect(platform.webViews, hasLength(2));
    expect(controller.state, CkEditorState.notInitialized);
    expect(other.state, CkEditorState.loading);
    await makeReady(tester);
    expect(other.isReady, true);
    await removeEditor(tester);
  });

  editorTest('a listening screen can rebuild while the editor opens and closes',
      (tester) async {
    final states = <CkEditorState>[];
    Widget listening({required bool showEditor}) => _ListeningScreen(
          controller: controller,
          onNotified: () => states.add(controller.state),
          child: showEditor
              ? CkEditorWebView(controller: controller)
              : const SizedBox(),
        );
    await tester.pumpWidget(screen(listening(showEditor: true)));
    expect(tester.takeException(), isNull);
    expect(states, [CkEditorState.loading]);
    await makeReady(tester);
    expect(find.text('ready'), findsOneWidget);

    // Only the editor is removed; the listening screen stays mounted.
    await tester.pumpWidget(screen(listening(showEditor: false)));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(states.last, CkEditorState.notInitialized);
    expect(find.text('notInitialized'), findsOneWidget);
    await removeEditor(tester);
  });

  editorTest('onError can rebuild the screen when opening fails immediately',
      (tester) async {
    String? message;
    await tester.pumpWidget(screen(StatefulBuilder(
      builder: (context, setState) => Column(children: [
        if (message != null) Text('Screen: $message'),
        SafeArea(
          child: CkEditorWebView(
            controller: controller,
            height: 200,
            editorAsset: '../ckeditor.html',
            onError: (error) => setState(() => message = error.code),
          ),
        ),
      ]),
    )));
    await tester.pump();
    expect(find.text('Screen: invalid_editor_asset'), findsOneWidget);
  });

  group('generated assets', () {
    Map<String, Object?> info([String version = '41.4.1']) => {
          'protocol': 2,
          'version': version,
          'translationFormat':
              int.parse(version.split('.').first) >= 42 ? 'umd' : 'legacy',
        };

    Future<void> open(WidgetTester tester, CkEditorWebView editor) async {
      await tester.pumpWidget(screen(editor));
      platform.current.finishLoading(generatedDocument);
      await tester.pump();
    }

    editorTest('activation is sent only to engines that require it',
        (tester) async {
      for (final (version, quoted, expected) in [
        ('41.4.1', false, null),
        ('43.0.0', true, null),
        ('44.1.0', false, 'runtime-key'),
        ('44.1.0', true, 'runtime-key'),
      ]) {
        platform.bundleInfo = info(version);
        platform.quoteResults = quoted;
        await open(
          tester,
          CkEditorWebView(
            controller: controller,
            editorAsset: generatedAsset,
            licenseKey: 'runtime-key',
          ),
        );
        expect(platform.current.loadedAsset, generatedAsset);
        expect(platform.current.options!['licenseKey'], expected);
        await removeEditor(tester);
      }
    });

    editorTest('an engine that requires activation rejects an empty key',
        (tester) async {
      platform.bundleInfo = info('44.0.0');
      await open(
        tester,
        CkEditorWebView(
          controller: controller,
          editorAsset: generatedAsset,
          licenseKey: ' ',
        ),
      );
      expect(controller.error!.code, 'invalid_license_key');
      expect(platform.current.options, isNull);
      await removeEditor(tester);
    });

    editorTest('incompatible metadata never initializes the bridge',
        (tester) async {
      for (final metadata in <Object?>[
        null,
        {...info(), 'protocol': 1},
        {...info(), 'version': 'latest'},
        {...info(), 'version': '41.4'},
        {...info('42.0.0'), 'translationFormat': 'legacy'},
      ]) {
        platform.bundleInfo = metadata;
        await open(
          tester,
          CkEditorWebView(controller: controller, editorAsset: generatedAsset),
        );
        expect(controller.error!.code, 'invalid_editor_bundle');
        expect(platform.current.options, isNull);
        await removeEditor(tester);
      }
    });

    editorTest('features need matching support in the generated asset',
        (tester) async {
      for (final (flag, option, value, editor) in [
        (
          'supportsConfig',
          'config',
          const {'placeholder': 'Write'},
          CkEditorWebView(
            controller: controller,
            editorAsset: generatedAsset,
            config: const {'placeholder': 'Write'},
          )
        ),
        (
          'supportsCustomCss',
          'customCss',
          'p { color: red; }',
          CkEditorWebView(
            controller: controller,
            editorAsset: generatedAsset,
            customCss: 'p { color: red; }',
          )
        ),
        (
          'supportsTables',
          'enableTables',
          true,
          CkEditorWebView(
            controller: controller,
            editorAsset: generatedAsset,
            enableTables: true,
          )
        ),
        (
          'supportsContentStats',
          'enableContentStats',
          true,
          CkEditorWebView(
            controller: controller,
            editorAsset: generatedAsset,
            enableContentStats: true,
          )
        ),
      ]) {
        platform.bundleInfo = info();
        await open(tester, editor);
        expect(controller.error?.code, 'invalid_editor_bundle', reason: flag);
        await removeEditor(tester);

        platform.bundleInfo = {...info(), flag: true};
        await open(tester, editor);
        expect(controller.error, isNull, reason: flag);
        expect(platform.current.options![option], value, reason: flag);
        await removeEditor(tester);
      }
    });
  });

  group('automatic height', () {
    Map<String, Object?> layout(double height,
            {double? caretTop,
            double? caretBottom,
            bool captureGestures = false}) =>
        {
          'height': height,
          'caretTop': caretTop,
          'caretBottom': caretBottom,
          'captureGestures': captureGestures,
        };

    editorTest('follows the document but keeps the minimum', (tester) async {
      await tester.pumpWidget(screen(SingleChildScrollView(
        child: CkEditorWebView(
          controller: controller,
          autoHeight: true,
          minHeight: 200,
        ),
      )));
      double height() => tester.getSize(find.byType(CkEditorWebView)).height;
      expect(height(), 200);
      await makeReady(tester);
      // The bridge reports layout only when it was asked to.
      expect(platform.current.options!['autoHeight'], true);
      expect(platform.current.options!['minHeight'], 200);
      platform.current.event('resize', layout(900));
      await tester.pump();
      expect(height(), 900);
      platform.current.event('resize', layout(50));
      await tester.pump();
      expect(height(), 200);
      await removeEditor(tester);
    });

    editorTest('scrolls the form until the caret is visible', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(screen(SingleChildScrollView(
        controller: scroll,
        child: CkEditorWebView(controller: controller, autoHeight: true),
      )));
      await makeReady(tester);
      platform.current
          .event('resize', layout(2000, caretTop: 1000, caretBottom: 1020));
      await tester.pump();
      // The 600px test screen reveals the caret with a 20px margin.
      expect(scroll.offset, 1020 - 600 + 20);
      platform.current
          .event('resize', layout(2000, caretTop: 100, caretBottom: 120));
      await tester.pump();
      expect(scroll.offset, 100 - 20);
      await removeEditor(tester);
    });

    editorTest('keeps the caret above an opening keyboard', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(screen(SingleChildScrollView(
        controller: scroll,
        child: CkEditorWebView(controller: controller, autoHeight: true),
      )));
      await makeReady(tester);
      platform.current
          .event('resize', layout(2000, caretTop: 500, caretBottom: 520));
      await tester.pump();
      expect(scroll.offset, 0);
      tester.view.viewInsets =
          FakeViewPadding(bottom: 200 * tester.view.devicePixelRatio);
      await tester.pump();
      expect(scroll.offset, 520 - (600 - 200) + 20);
      await removeEditor(tester);
    });

    editorTest('reveals the caret of an editor below other form fields',
        (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(screen(SingleChildScrollView(
        controller: scroll,
        child: Column(children: [
          const SizedBox(height: 300),
          CkEditorWebView(controller: controller, autoHeight: true),
        ]),
      )));
      await makeReady(tester);
      platform.current
          .event('resize', layout(2000, caretTop: 1500, caretBottom: 1520));
      await tester.pump();
      expect(scroll.offset, 300 + 1520 - 600 + 20);
      platform.current
          .event('resize', layout(2000, caretTop: 100, caretBottom: 120));
      await tester.pump();
      expect(scroll.offset, 300 + 100 - 20);
      await removeEditor(tester);
    });

    editorTest('does not move the form while the user is scrolling it',
        (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(screen(SingleChildScrollView(
        controller: scroll,
        child: Column(children: [
          const SizedBox(height: 300, child: Text('Form')),
          CkEditorWebView(controller: controller, autoHeight: true),
        ]),
      )));
      await makeReady(tester);
      platform.current.event('resize', layout(2000));
      await tester.pump();
      final drag = await tester.startGesture(const Offset(400, 280));
      await drag.moveBy(const Offset(0, -100));
      await tester.pump();
      final offset = scroll.offset;
      expect(offset, greaterThan(0));
      platform.current
          .event('resize', layout(2000, caretTop: 1500, caretBottom: 1520));
      await tester.pump();
      expect(scroll.offset, offset);
      await drag.up();
      await removeEditor(tester);
    });

    // This covers only the recognizer that the widget requests. A platform view
    // compares Factory.type to decide whether to apply a changed request.
    editorTest('requests eager gestures only when the editor needs them',
        (tester) async {
      Type recognizer() {
        final webView =
            tester.widget<WebViewWidget>(find.byType(WebViewWidget));
        final created =
            webView.platform.params.gestureRecognizers.single.constructor();
        addTearDown(created.dispose);
        return created.runtimeType;
      }

      Widget editor({required bool autoHeight}) => screen(SingleChildScrollView(
            child:
                CkEditorWebView(controller: controller, autoHeight: autoHeight),
          ));
      await tester.pumpWidget(editor(autoHeight: true));
      await makeReady(tester);
      expect(recognizer(), LongPressGestureRecognizer);
      platform.current.event('resize', layout(500, captureGestures: true));
      await tester.pump();
      expect(recognizer(), EagerGestureRecognizer);
      platform.current.event('resize', layout(500));
      await tester.pump();
      expect(recognizer(), LongPressGestureRecognizer);

      await tester.pumpWidget(editor(autoHeight: false));
      await makeReady(tester);
      expect(recognizer(), EagerGestureRecognizer);
      await removeEditor(tester);
    });
  });
}

/// SafeArea places another component between the screen and the editor, as in
/// real screens, so Flutter's build-phase checks see the editor's own parent.
Widget screen(Widget child) =>
    MaterialApp(home: Material(child: SafeArea(child: child)));

/// A screen that rebuilds from the controller, like one enabling a save button.
class _ListeningScreen extends StatefulWidget {
  const _ListeningScreen({
    required this.controller,
    required this.onNotified,
    required this.child,
  });

  final CkEditorController controller;
  final VoidCallback onNotified;
  final Widget child;

  @override
  State<_ListeningScreen> createState() => _ListeningScreenState();
}

class _ListeningScreenState extends State<_ListeningScreen> {
  void _rebuild() {
    widget.onNotified();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Text(widget.controller.state.name),
        Expanded(child: SafeArea(child: widget.child)),
      ]);
}
