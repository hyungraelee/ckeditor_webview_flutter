// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:collection';
import 'dart:convert';
import 'dart:ui' show Rect;

import 'ckeditor_content_stats.dart';
import 'ckeditor_error.dart';

/// UI geometry only; it never changes the saved document HTML. The wide tables
/// are the visible areas of tables that scroll sideways.
typedef CkEditorLayout = ({
  double height,
  double? caretTop,
  double? caretBottom,
  bool captureGestures,
  List<Rect> wideTables,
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
      wideTables: _decodeWideTables(data['wideTables']),
    );
  }
  throw const FormatException('Invalid editor geometry.');
}

List<Rect> _decodeWideTables(Object? data) => switch (data) {
      // Older generated assets do not report wide tables.
      null => const [],
      final List<Object?> tables => [
          for (final table in tables)
            switch (table) {
              {
                'left': final num left,
                'top': final num top,
                'right': final num right,
                'bottom': final num bottom,
              } =>
                Rect.fromLTRB(left.toDouble(), top.toDouble(), right.toDouble(),
                    bottom.toDouble()),
              _ => throw const FormatException('Invalid table geometry.'),
            },
        ],
      _ => throw const FormatException('Invalid table geometry.'),
    };

/// Settings that the bridge applies when it creates an editor. Every setting is
/// required so that the widget cannot silently omit one.
class CkEditorOptions {
  const CkEditorOptions({
    required this.readOnly,
    required this.changeDebounce,
    required this.autoHeight,
    required this.minHeight,
    required this.enableTables,
    required this.enableContentStats,
    required this.uiLanguage,
    required this.toolbarItems,
    required this.config,
    required this.customCss,
    required this.licenseKey,
  });

  final bool readOnly;
  final Duration changeDebounce;
  final bool autoHeight;
  final double minHeight;
  final bool enableTables;
  final bool enableContentStats;
  final String uiLanguage;
  final List<String>? toolbarItems;
  final Map<String, Object?>? config;
  final String? customCss;
  final String? licenseKey;
}

/// Stops vertical drags from moving the page inside an automatic-height editor.
///
/// Android WebViews can pan the page within the visible part of a taller view,
/// which would hide the toolbar. Elements that scroll by themselves, such as
/// wide tables, allow panning again, so the rule includes the document content.
/// Menus are outside the content and still scroll.
///
/// Applied from Flutter so that existing generated assets need no rebuild.
const _preventPagePanning =
    "const style = document.createElement('style'); style.textContent = "
    "'html, .ck-content * { touch-action: pan-x pinch-zoom; }'; "
    'document.head.append(style); ';

/// The script returns a boolean, not a Promise (native WebViews do not await
/// it). Completion is announced by a ready or error event.
///
/// Throws a [CkEditorError] when the config cannot be sent as JSON.
String encodeInitialization(
  CkEditorOptions options, {
  required String initialHtml,
}) {
  _validateConfigValue(options.config, HashSet<Object>.identity());
  final json = jsonEncode({
    'initialHtml': initialHtml,
    'readOnly': options.readOnly,
    'changeDebounceMs': options.changeDebounce.inMilliseconds,
    'autoHeight': options.autoHeight,
    'minHeight': options.minHeight,
    'enableTables': options.enableTables,
    'enableContentStats': options.enableContentStats,
    'uiLanguage': options.uiLanguage,
    'toolbarItems': options.toolbarItems,
    'config': options.config,
    'customCss': options.customCss,
    'licenseKey': options.licenseKey,
  });
  return '(() => { if (!window.ckBridge) return false; '
      '${options.autoHeight ? _preventPagePanning : ''}'
      'void window.ckBridge.initialize($json); return true; })()';
}

const destroyScript =
    'if (window.ckBridge) void window.ckBridge.destroy(); true;';

String encodeCommand(String command, List<Object?> args) =>
    'window.ckBridge.invoke(${jsonEncode(command)}, ${jsonEncode(args)})';

/// Returns the command's data, or throws the [CkEditorError] it reported.
Object? decodeCommandResult(Object result) {
  try {
    final json = decodeJsonResult(result);
    if (json is! Map<String, dynamic> || json['ok'] is! bool) {
      throw const FormatException('Invalid command envelope.');
    }
    if (json['ok'] == false) throw decodeEditorError(json['error']);
    if (!json.containsKey('data')) {
      throw const FormatException('Missing command data.');
    }
    return json['data'];
  } on CkEditorError {
    rethrow;
  } catch (error) {
    throw CkEditorError(
      code: 'invalid_bridge_result',
      message: 'The editor command response could not be decoded.',
      cause: error,
    );
  }
}

/// Decodes a script result that is a JSON string. Android returns the string
/// quoted once more; iOS returns the JSON string itself.
Object? decodeJsonResult(Object? result) {
  for (var i = 0; i < 2 && result is String; i++) {
    result = jsonDecode(result);
  }
  return result;
}

// Validate before JSON encoding, which can otherwise invoke arbitrary toJson
// methods or report generic serialization errors instead of a config error.
void _validateConfigValue(Object? value, Set<Object> ancestors) {
  if (value == null || value is bool || value is String) return;
  if (value is num && value.isFinite) return;
  if ((value is! Map && value is! List) || !ancestors.add(value)) {
    throw const CkEditorError(
      code: 'invalid_editor_config',
      message:
          'Config must contain only acyclic JSON values and finite numbers.',
    );
  }
  try {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String ||
            key.contains('.') ||
            const {'__proto__', 'prototype', 'constructor'}.contains(key)) {
          throw const CkEditorError(
            code: 'invalid_editor_config',
            message:
                'Config keys must be strings without dots or prototype keys.',
          );
        }
        _validateConfigValue(entry.value, ancestors);
      }
    } else {
      for (final item in value as List) {
        _validateConfigValue(item, ancestors);
      }
    }
  } finally {
    ancestors.remove(value);
  }
}
