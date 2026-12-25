// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:ckeditor_webview_flutter/ckeditor_webview_flutter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fake_webview_platform.dart';

/// These tests run Flutter's own platform view gesture handling. Only the
/// native view behind it is fake.
void main() {
  const touch = Offset(400, 200);
  const down = PointerDownEvent;
  const move = PointerMoveEvent;
  const up = PointerUpEvent;
  late _SurfacePlatform platform;
  late CkEditorController controller;
  late ScrollController form;

  setUp(() {
    platform = _SurfacePlatform();
    WebViewPlatform.instance = platform;
  });

  /// Shows the form, or updates it, and waits for the editor's new WebView.
  Future<void> open(WidgetTester tester, {required bool autoHeight}) async {
    await tester.pumpWidget(MaterialApp(
      home: SingleChildScrollView(
        controller: form,
        child: Column(children: [
          CkEditorWebView(
            controller: controller,
            autoHeight: autoHeight,
            height: autoHeight ? null : 500,
          ),
          const SizedBox(height: 2000),
        ]),
      ),
    ));
    platform.current.finishLoading();
    await tester.pump();
    platform.current.event('ready');
    await tester.pump();
  }

  void editorTest(
    String description,
    WidgetTesterCallback body, {
    bool autoHeight = true,
  }) =>
      testWidgets(description, (tester) async {
        controller = CkEditorController();
        addTearDown(controller.dispose);
        form = ScrollController();
        addTearDown(form.dispose);
        await open(tester, autoHeight: autoHeight);
        await body(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      });

  Future<void> capture(WidgetTester tester, bool captureGestures) async {
    platform.current.event('resize', {
      'height': 500,
      'caretTop': null,
      'caretBottom': null,
      'captureGestures': captureGestures,
    });
    await tester.pump();
  }

  /// Drags up inside the editor. Returns the types of the events it received.
  Future<List<Type>> drag(WidgetTester tester) async {
    platform.nativeView.events.clear();
    await tester.dragFrom(touch, const Offset(0, -100));
    await tester.pump();
    return platform.nativeView.eventTypes;
  }

  editorTest('drags scroll the form until the editor captures gestures',
      (tester) async {
    expect(await drag(tester), isEmpty);
    final scrolled = form.offset;
    expect(scrolled, greaterThan(0));

    await capture(tester, true);
    expect(await drag(tester), [down, move, move, up]);
    expect(form.offset, scrolled);

    await capture(tester, false);
    expect(await drag(tester), isEmpty);
    expect(form.offset, greaterThan(scrolled));
  });

  editorTest('a long press that starts a selection stays with the editor',
      (tester) async {
    await capture(tester, false);
    final gesture = await tester.startGesture(touch);
    await tester.pump(kLongPressTimeout);
    // Selecting a word during the press turns capturing on.
    await capture(tester, true);
    await gesture.moveBy(const Offset(0, -100));
    await gesture.up();
    expect(platform.nativeView.eventTypes, [down, move, up]);
    expect(form.offset, 0);
  });

  editorTest('a captured drag stays with the editor after capturing ends',
      (tester) async {
    await capture(tester, true);
    final gesture = await tester.startGesture(touch);
    await gesture.moveBy(const Offset(0, -50));
    await capture(tester, false);
    await gesture.moveBy(const Offset(0, -50));
    await gesture.up();
    expect(platform.nativeView.eventTypes, [down, move, move, up]);
    expect(form.offset, 0);
  });

  editorTest('a fixed-height editor always receives drags', autoHeight: false,
      (tester) async {
    expect(await drag(tester), [down, move, move, up]);
    expect(form.offset, 0);
  });

  editorTest('switching to a fixed height hands every drag to the editor',
      (tester) async {
    expect(await drag(tester), isEmpty);
    final scrolled = form.offset;
    await open(tester, autoHeight: false);
    expect(platform.webViews, hasLength(2));
    expect(await drag(tester), [down, move, move, up]);
    expect(form.offset, scrolled);
  });
}

class _SurfacePlatform extends FakeWebViewPlatform {
  final nativeView = _NativeView();

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _SurfaceWidget(params, nativeView);
}

class _SurfaceWidget extends PlatformWebViewWidget {
  _SurfaceWidget(super.params, this.nativeView) : super.implementation();

  final _NativeView nativeView;

  @override
  Widget build(BuildContext context) => PlatformViewSurface(
        controller: nativeView,
        gestureRecognizers: params.gestureRecognizers,
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      );
}

class _NativeView extends PlatformViewController {
  final events = <PointerEvent>[];

  List<Type> get eventTypes => [
        for (final event in events)
          switch (event) {
            PointerDownEvent() => PointerDownEvent,
            PointerMoveEvent() => PointerMoveEvent,
            PointerUpEvent() => PointerUpEvent,
            _ => event.runtimeType,
          }
      ];

  @override
  int get viewId => 0;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async =>
      events.add(event);

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispose() async {}
}
