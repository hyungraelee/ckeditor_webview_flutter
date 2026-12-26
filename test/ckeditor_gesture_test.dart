// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:ui' show GestureSettings;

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
          const SizedBox(height: 50),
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

  Future<void> layout(
    WidgetTester tester, {
    bool captureGestures = false,
    Rect? wideTable,
  }) async {
    platform.current.event('resize', {
      'height': 500,
      'caretTop': null,
      'caretBottom': null,
      'captureGestures': captureGestures,
      'wideTables': [
        if (wideTable != null)
          {
            'left': wideTable.left,
            'top': wideTable.top,
            'right': wideTable.right,
            'bottom': wideTable.bottom,
          },
      ],
    });
    await tester.pump();
  }

  Future<void> capture(WidgetTester tester, bool captureGestures) =>
      layout(tester, captureGestures: captureGestures);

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

  // The editor starts 50 pixels down the form, so this area contains the touch
  // only when it is compared with the position inside the editor.
  final table = Rect.fromLTRB(10, touch.dy - 100, 790, touch.dy - 40);

  editorTest('a sideways drag on a wide table reaches the editor as it moves',
      (tester) async {
    await layout(tester, wideTable: table);
    final gesture = await tester.startGesture(touch);
    await gesture.moveBy(const Offset(-30, 5));
    expect(platform.nativeView.eventTypes, [down, move]);
    // The rest of the touch stays with the table, whatever its direction.
    await gesture.moveBy(const Offset(0, -100));
    await layout(tester);
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.up();
    expect(platform.nativeView.eventTypes, [down, move, move, move, up]);
    expect(form.offset, 0);
  });

  editorTest('a drag down the page on a wide table scrolls the form',
      (tester) async {
    await layout(tester, wideTable: table);
    final gesture = await tester.startGesture(touch);
    // Fast drags pass the slop in both directions with their first move.
    await gesture.moveBy(const Offset(-30, -60));
    await gesture.moveBy(const Offset(-100, -60));
    await gesture.up();
    await tester.pump();
    expect(platform.nativeView.events, isEmpty);
    expect(form.offset, greaterThan(0));
  });

  editorTest('a long press on a wide table stays with the editor',
      (tester) async {
    await layout(tester, wideTable: table);
    final gesture = await tester.startGesture(touch);
    await tester.pump(kLongPressTimeout);
    await gesture.moveBy(const Offset(0, -100));
    await gesture.up();
    expect(platform.nativeView.eventTypes, [down, move, up]);
    expect(form.offset, 0);
  });

  editorTest('a wide table competes with the form at the device touch slop',
      (tester) async {
    tester.view.gestureSettings =
        GestureSettings(physicalTouchSlop: 8 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetGestureSettings);
    await open(tester, autoHeight: false);
    await open(tester, autoHeight: true);
    await layout(tester, wideTable: table);
    final gesture = await tester.startGesture(touch);
    await gesture.moveBy(const Offset(-9, 0));
    await gesture.moveBy(const Offset(0, -12));
    await gesture.up();
    expect(platform.nativeView.eventTypes, [down, move, move, up]);
    expect(form.offset, 0);
  });

  editorTest('sideways drags beside a wide table turn the surrounding page',
      (tester) async {
    final pages = PageController();
    addTearDown(pages.dispose);
    // The controller can move to another widget once its editor is removed.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      home: PageView(controller: pages, children: [
        SingleChildScrollView(
          child: CkEditorWebView(controller: controller, autoHeight: true),
        ),
        const SizedBox(),
      ]),
    ));
    platform.current.finishLoading();
    await tester.pump();
    platform.current.event('ready');
    await layout(tester, wideTable: table);

    await tester.dragFrom(table.center, const Offset(-100, 0));
    await tester.pump();
    expect(platform.nativeView.eventTypes, [down, move, move, up]);
    expect(pages.offset, 0);

    platform.nativeView.events.clear();
    final gesture = await tester.startGesture(table.bottomCenter);
    await gesture.moveBy(const Offset(-100, 0));
    await gesture.moveBy(const Offset(-100, 0));
    expect(platform.nativeView.events, isEmpty);
    expect(pages.offset, greaterThan(0));
    await gesture.up();
    await tester.pumpAndSettle();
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
