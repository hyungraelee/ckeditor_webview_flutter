// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:convert';

import 'ckeditor_content_stats.dart';
import 'ckeditor_error.dart';

/// UI geometry only; it never changes the saved document HTML.
typedef CkEditorLayout = ({
  double height,
  double? caretTop,
  double? caretBottom,
  bool captureGestures,
});

/// An event posted to Flutter by the bridge in assets/editor/editor.js.
sealed class CkEditorEvent {
  const CkEditorEvent();

  /// Throws a [FormatException] unless the complete event is valid. The type
  /// names match EVENT in editor.js.
  factory CkEditorEvent.decode(String message) {
    final json = jsonDecode(message);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid event envelope.');
    }
    final data = json['data'];
    return switch (json['type']) {
      'ready' => const CkEditorReadyEvent(),
      'change' => CkEditorChangeEvent(_decodeChangedHtml(data)),
      'focus' => const CkEditorFocusEvent(),
      'blur' => const CkEditorBlurEvent(),
      'resize' => CkEditorResizeEvent(_decodeLayout(data)),
      'contentStats' => CkEditorContentStatsEvent(decodeContentStats(data)),
      'error' => CkEditorErrorEvent(decodeEditorError(data)),
      _ => throw const FormatException('Unknown event type.'),
    };
  }
}

final class CkEditorReadyEvent extends CkEditorEvent {
  const CkEditorReadyEvent();
}

final class CkEditorChangeEvent extends CkEditorEvent {
  const CkEditorChangeEvent(this.html);
  final String html;
}

final class CkEditorFocusEvent extends CkEditorEvent {
  const CkEditorFocusEvent();
}

final class CkEditorBlurEvent extends CkEditorEvent {
  const CkEditorBlurEvent();
}

final class CkEditorResizeEvent extends CkEditorEvent {
  const CkEditorResizeEvent(this.layout);
  final CkEditorLayout layout;
}

final class CkEditorContentStatsEvent extends CkEditorEvent {
  const CkEditorContentStatsEvent(this.stats);
  final CkEditorContentStats stats;
}

final class CkEditorErrorEvent extends CkEditorEvent {
  const CkEditorErrorEvent(this.error);
  final CkEditorError error;
}

CkEditorContentStats decodeContentStats(Object? data) => switch (data) {
      {'text': final String text, 'isEmpty': final bool isEmpty} =>
        CkEditorContentStats(text: text, isEmpty: isEmpty),
      _ => throw const FormatException('Invalid content statistics.'),
    };

CkEditorError decodeEditorError(Object? data) => switch (data) {
      {'code': final String code, 'message': final String message} =>
        CkEditorError(code: code, message: message),
      _ => throw const FormatException('Invalid editor error.'),
    };

String _decodeChangedHtml(Object? data) => switch (data) {
      {'html': final String html} => html,
      _ => throw const FormatException('Invalid change event.'),
    };

CkEditorLayout _decodeLayout(Object? data) {
  if (data
      case {
        'height': final num height,
        'captureGestures': final bool captureGestures,
      } when height.isFinite && height > 0) {
    // The caret is either fully known or absent.
    final caret = switch ((data['caretTop'], data['caretBottom'])) {
      (null, null) => (null, null),
      (final num top, final num bottom) when top.isFinite && bottom.isFinite =>
        (top.toDouble(), bottom.toDouble()),
      _ => throw const FormatException('Invalid caret geometry.'),
    };
    return (
      height: height.toDouble(),
      caretTop: caret.$1,
      caretBottom: caret.$2,
      captureGestures: captureGestures,
    );
  }
  throw const FormatException('Invalid editor geometry.');
}
