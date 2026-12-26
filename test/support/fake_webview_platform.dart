// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const bundledDocument =
    'file:///app/flutter_assets/packages/ckeditor_webview_flutter/assets/editor/index.html';

/// Records what the widget asks a native WebView to do. JavaScript is never
/// executed: tests send the bridge's channel events explicitly.
class FakeWebViewPlatform extends WebViewPlatform {
  final webViews = <FakeWebView>[];

  /// Result of reading window.CKEDITOR_BUNDLE_INFO in a generated asset.
  Object? bundleInfo;

  /// Android quotes JavaScript string results again; iOS returns them as is.
  bool quoteResults = false;

  /// Result of evaluating a translation script.
  Object Function() registerTranslation = () => true;

  /// Thrown while a WebView loads its document.
  Object? loadError;

  FakeWebView get current => webViews.last;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final webView = FakeWebView(params, this);
    webViews.add(webView);
    return webView;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) =>
      _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _FakeWebViewWidget(params);
}

class FakeWebView extends PlatformWebViewController {
  FakeWebView(super.params, this._platform) : super.implementation();

  final FakeWebViewPlatform _platform;
  final commands = <(String, List<Object?>)>[];
  final translationScripts = <String>[];
  final _channels = <String, void Function(JavaScriptMessage)>{};
  JavaScriptMode? _javaScriptMode;
  late _FakeNavigationDelegate _navigation;
  String? loadedAsset;
  Map<String, dynamic>? options;

  /// The part of the initialization script that runs before the bridge.
  String? initializationSetup;
  String html = '';
  int initializeCalls = 0;
  int destroyCalls = 0;

  /// Completes the document load the way native WebViews report it.
  void finishLoading([String url = bundledDocument]) {
    startPage(url);
    finishPage(url);
  }

  void startPage(String url) => _navigation.onPageStarted(url);

  void finishPage(String url) => _navigation.onPageFinished(url);

  void failResource({bool? isForMainFrame}) =>
      _navigation.onWebResourceError(WebResourceError(
        errorCode: -1,
        description: 'Fixture failure',
        isForMainFrame: isForMainFrame,
      ));

  Future<NavigationDecision> navigate(String url) async => _navigation
      .onNavigationRequest(NavigationRequest(url: url, isMainFrame: true));

  /// Posts to window.CkEditorChannel, the name used by assets/editor/editor.js.
  void event(String type, [Object? data]) => _channels['CkEditorChannel']!(
      JavaScriptMessage(message: jsonEncode({'type': type, 'data': data})));

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async =>
      _javaScriptMode = javaScriptMode;

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      _channels[params.name] = params.onMessageReceived;

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async =>
      _navigation = handler as _FakeNavigationDelegate;

  @override
  Future<void> loadFlutterAsset(String key) async {
    // The bridge needs both before its document starts running.
    if (_javaScriptMode != JavaScriptMode.unrestricted ||
        !_channels.containsKey('CkEditorChannel')) {
      throw StateError('The bridge cannot run in this WebView.');
    }
    if (_platform.loadError case final error?) throw error;
    loadedAsset = key;
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    if (javaScript.contains('CKEDITOR_BUNDLE_INFO')) {
      return _result(_platform.bundleInfo);
    }
    if (javaScript.contains('CKEDITOR_TRANSLATIONS')) {
      translationScripts.add(javaScript);
      return _platform.registerTranslation();
    }
    if (javaScript.contains('ckBridge.destroy()')) {
      destroyCalls++;
      return true;
    }
    const initialize = 'void window.ckBridge.initialize(';
    final start = javaScript.indexOf(initialize);
    if (start != -1) {
      final end = javaScript.lastIndexOf('); return true;');
      options =
          jsonDecode(javaScript.substring(start + initialize.length, end));
      html = options!['initialHtml'] as String;
      initializationSetup = javaScript.substring(0, start);
      initializeCalls++;
      return true;
    }
    const invoke = 'window.ckBridge.invoke(';
    if (!javaScript.startsWith(invoke) || !javaScript.endsWith(')')) {
      throw StateError('Unexpected script: $javaScript');
    }
    final [command as String, args as List<Object?>] = jsonDecode(
            '[${javaScript.substring(invoke.length, javaScript.length - 1)}]')
        as List<Object?>;
    commands.add((command, args));
    if (command == 'setHtml') html = args.single as String;
    return _result({'ok': true, 'data': command == 'getHtml' ? html : null});
  }

  String _result(Object? value) {
    final json = jsonEncode(value);
    return _platform.quoteResults ? jsonEncode(json) : json;
  }
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  late NavigationRequestCallback onNavigationRequest;
  late PageEventCallback onPageStarted;
  late PageEventCallback onPageFinished;
  late WebResourceErrorCallback onWebResourceError;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async =>
      this.onNavigationRequest = onNavigationRequest;

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async =>
      this.onPageStarted = onPageStarted;

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async =>
      this.onPageFinished = onPageFinished;

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async =>
      this.onWebResourceError = onWebResourceError;
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) =>
      SizedBox.expand(key: const Key('native-webview'));
}
