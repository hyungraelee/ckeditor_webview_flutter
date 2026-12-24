// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, ValueChanged, VoidCallback;
import 'package:meta/meta.dart' show internal;

import 'ckeditor_bridge.dart';
import 'ckeditor_content_stats.dart';
import 'ckeditor_error.dart';

/// Initialization and lifecycle state of a [CkEditorController].
enum CkEditorState { notInitialized, loading, ready, error, disposed }

/// Own this controller in the using screen and dispose it with that screen.
/// One controller can be attached to only one editor at a time.
/// API futures throw [CkEditorError]; errors also reach the widget's onError.
class CkEditorController extends ChangeNotifier {
  CkEditorController({
    this.readyTimeout = const Duration(seconds: 15),
    this.commandTimeout = const Duration(seconds: 10),
  }) {
    if (readyTimeout <= Duration.zero || commandTimeout <= Duration.zero) {
      throw ArgumentError('Editor timeouts must be positive.');
    }
  }

  /// Error events that end the session even when the editor is already ready.
  /// `editor_create_failed` can follow ready: starting layout or statistics is
  /// part of creation, and the bridge destroys the editor when that fails.
  static const _fatalEventCodes = {
    'asset_load_failed',
    'editor_create_failed',
    'javascript_error',
  };

  final Duration readyTimeout;
  final Duration commandTimeout;

  CkEditorState _state = CkEditorState.notInitialized;
  CkEditorError? _error;
  String? _cachedHtml;
  int _htmlRevision = 0;
  Completer<void> _ready = _createReady();
  Future<void> _commandTail = Future<void>.value();
  Timer? _readyTimer;
  _EditorSession? _session;
  bool _notificationPending = false;

  CkEditorState get state => _state;
  CkEditorError? get error => _error;
  bool get isReady => _state == CkEditorState.ready;

  /// A best-effort snapshot for remounting this same controller. At save time,
  /// await getHtml() instead: this snapshot may lag input by the debounce delay.
  String? get cachedHtml => _cachedHtml;

  Future<void> get whenReady async {
    _checkDisposed();
    if (_state == CkEditorState.error) throw _error!;
    final ready = _ready.future;
    await ready.timeout(
      readyTimeout,
      onTimeout: () {
        throw const CkEditorError(
          code: 'ready_timeout',
          message: 'The editor is not ready.',
        );
      },
    );
    _checkDisposed();
    if (!identical(ready, _ready.future)) {
      throw const CkEditorError(
          code: 'detached', message: 'The editor connection changed.');
    }
    if (_state == CkEditorState.error) throw _error!;
  }

  Future<void> setHtml(String html) => _queue((session) async {
        final revision = _htmlRevision;
        await _send(session, 'setHtml', [html]);
        if (revision == _htmlRevision) _cachedHtml = html;
      });

  /// Reads the current model, including uncommitted SourceEditing textarea data.
  Future<String> getHtml() => _queue((session) async {
        final revision = _htmlRevision;
        final html = await _send(session, 'getHtml');
        if (html is! String) {
          throw const CkEditorError(
            code: 'invalid_bridge_result',
            message: 'The editor returned invalid HTML data.',
          );
        }
        if (revision == _htmlRevision) _cachedHtml = html;
        return html;
      });

  Future<void> setReadOnly(bool readOnly) => _queue((session) async {
        await _send(session, 'setReadOnly', [readOnly]);
      });

  Future<void> focus() => _queue((session) async {
        await _send(session, 'focus');
      });

  Future<void> clear() => setHtml('');

  /// Reads current content statistics, including pending source edits.
  /// Requires CkEditorWebView.enableContentStats; otherwise throws
  /// `content_stats_disabled`. Change notifications may lag by changeDebounce.
  Future<CkEditorContentStats> getContentStats() => _queue((session) async {
        if (!session.enableContentStats) {
          throw const CkEditorError(
            code: 'content_stats_disabled',
            message: 'Enable content statistics on editor creation.',
          );
        }
        final data = await _send(session, 'getContentStats');
        try {
          return decodeContentStats(data);
        } on FormatException catch (error) {
          throw CkEditorError(
            code: 'invalid_bridge_result',
            message: 'The editor returned invalid content statistics.',
            cause: error,
          );
        }
      });

  // These binding methods are only for CkEditorWebView. The using screen should
  // access the public APIs above, without managing JavaScript.
  @internal
  void attach({
    required Object owner,
    required Future<Object> Function(String) execute,
    required String initialHtml,
    required CkEditorCallbacks callbacks,
  }) {
    _checkDisposed();
    if (_session != null) {
      throw const CkEditorError(
        code: 'controller_already_attached',
        message: 'A controller can only be attached to one editor at a time.',
      );
    }
    _session = _EditorSession(owner, execute, callbacks);
    _cachedHtml ??= initialHtml;
    _error = null;
    _state = CkEditorState.loading;
    _readyTimer = Timer(readyTimeout, () {
      reportError(
        owner,
        const CkEditorError(
          code: 'ready_timeout',
          message: 'Editor initialization timed out. Please retry.',
        ),
        fatal: true,
      );
    });
    _notifyAfterBuild();
  }

  @internal
  Future<void> initialize(Object owner, CkEditorOptions options) async {
    final session = _session;
    if (session == null ||
        !identical(session.owner, owner) ||
        _state != CkEditorState.loading) {
      return;
    }
    try {
      session.enableContentStats = options.enableContentStats;
      final result = await _execute(
        session,
        encodeInitialization(options, initialHtml: _cachedHtml ?? ''),
      );
      if (result != true) {
        throw const CkEditorError(
          code: 'bridge_missing',
          message: 'The local editor bridge is unavailable.',
        );
      }
    } catch (error) {
      if (!identical(_session, session)) return;
      reportError(
        owner,
        _asError(
            error, 'bridge_initialize_failed', 'Editor initialization failed.'),
        fatal: true,
      );
    }
  }

  @internal
  void handleMessage(Object owner, String message) {
    final session = _session;
    if (session == null ||
        !identical(session.owner, owner) ||
        _state == CkEditorState.error ||
        _state == CkEditorState.disposed) {
      return;
    }
    final CkEditorEvent event;
    try {
      event = CkEditorEvent.decode(message);
    } catch (error) {
      reportError(
        owner,
        CkEditorError(
          code: 'invalid_json_message',
          message: 'The editor sent an invalid event.',
          cause: error,
        ),
        fatal: _state == CkEditorState.loading,
      );
      return;
    }

    // User callbacks stay outside the JSON validation catch block.
    final callbacks = session.callbacks;
    switch (event) {
      case CkEditorReadyEvent():
        if (_state != CkEditorState.loading) return;
        _readyTimer?.cancel();
        _state = CkEditorState.ready;
        _ready.complete();
        notifyListeners();
        // A listener may have detached this editor.
        if (identical(_session, session)) callbacks.onReady();
      case CkEditorChangeEvent(:final html):
        if (!isReady) return;
        _cachedHtml = html;
        _htmlRevision++;
        callbacks.onChanged(html);
      case CkEditorFocusEvent():
        if (isReady) callbacks.onFocus();
      case CkEditorBlurEvent():
        if (isReady) callbacks.onBlur();
      case CkEditorResizeEvent(:final layout):
        if (isReady) callbacks.onLayoutChanged(layout);
      case CkEditorContentStatsEvent(:final stats):
        if (isReady && session.enableContentStats) {
          callbacks.onContentStatsChanged(stats);
        }
      case CkEditorErrorEvent(:final error):
        reportError(
          owner,
          error,
          fatal: _state == CkEditorState.loading ||
              _fatalEventCodes.contains(error.code),
        );
    }
  }

  @internal
  void reportError(Object owner, CkEditorError error, {bool fatal = false}) {
    final session = _session;
    if (session == null ||
        !identical(session.owner, owner) ||
        _state == CkEditorState.disposed ||
        identical(_error, error)) {
      return;
    }
    _error = error;
    if (fatal) {
      _state = CkEditorState.error;
      _readyTimer?.cancel();
      if (!_ready.isCompleted) _ready.completeError(error);
      session.end(error);
    }
    notifyListeners();
    if (identical(_session, session)) session.callbacks.onError(error);
  }

  @internal
  void detach(Object owner) {
    if (!identical(_session?.owner, owner)) return;
    _endSession(
      const CkEditorError(
          code: 'detached', message: 'The editor was detached.'),
    );
    _ready = _createReady();
    _commandTail = Future<void>.value();
    _state = CkEditorState.notInitialized;
    _error = null;
    _notifyAfterBuild();
  }

  /// The widget attaches and detaches from initState, didUpdateWidget, and
  /// dispose, where listeners cannot rebuild. A microtask always runs after the
  /// synchronous build, including the first one, which runs outside a frame.
  void _notifyAfterBuild() {
    if (_notificationPending) return;
    _notificationPending = true;
    scheduleMicrotask(() {
      _notificationPending = false;
      if (_state != CkEditorState.disposed) notifyListeners();
    });
  }

  Future<T> _queue<T>(Future<T> Function(_EditorSession) action) {
    final ready = _ready.future;
    final result = _commandTail.then((_) async {
      try {
        _checkDisposed();
        await ready.timeout(
          readyTimeout,
          onTimeout: () {
            throw const CkEditorError(
              code: 'ready_timeout',
              message: 'The editor is not ready.',
            );
          },
        );
        if (!identical(ready, _ready.future) || _session == null) {
          throw const CkEditorError(
            code: 'detached',
            message: 'The editor connection changed.',
          );
        }
        if (!isReady) {
          throw _error ??
              const CkEditorError(
                code: 'editor_not_ready',
                message: 'The editor is not ready.',
              );
        }
        return await action(_session!);
      } catch (error, stackTrace) {
        final editorError = _asError(
          error,
          'bridge_call_failed',
          'The editor command failed.',
        );
        if (identical(ready, _ready.future) && _session != null) {
          reportError(
            _session!.owner,
            editorError,
            fatal: _state == CkEditorState.loading,
          );
        }
        Error.throwWithStackTrace(editorError, stackTrace);
      }
    });
    // A failed command must not block later commands or leave an unhandled
    // internal queue future. The returned API future still delivers the error.
    _commandTail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  Future<Object?> _send(
    _EditorSession session,
    String command, [
    List<Object?> args = const [],
  ]) async =>
      decodeCommandResult(
          await _execute(session, encodeCommand(command, args)));

  Future<Object> _execute(_EditorSession session, String script) async {
    final result = await session.run(script, commandTimeout);
    if (!identical(_session, session)) {
      throw const CkEditorError(
          code: 'detached', message: 'The editor connection changed.');
    }
    if (session.endError case final error?) throw error;
    return result;
  }

  void _endSession(CkEditorError error) {
    _readyTimer?.cancel();
    if (!_ready.isCompleted) _ready.completeError(error);
    final session = _session;
    _session = null;
    if (session != null) {
      session.end(error);
      unawaited(_destroy(session));
    }
  }

  Future<void> _destroy(_EditorSession session) async {
    try {
      await session.execute(destroyScript).timeout(commandTimeout);
    } catch (_) {
      // Cleanup must also tolerate a WebView whose native view is already gone.
    }
  }

  void _checkDisposed() {
    if (_state == CkEditorState.disposed) {
      throw const CkEditorError(
        code: 'disposed',
        message: 'The editor controller is disposed.',
      );
    }
  }

  static Completer<void> _createReady() {
    final completer = Completer<void>();
    unawaited(
      completer.future.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {},
      ),
    );
    return completer;
  }

  static CkEditorError _asError(Object error, String code, String message) {
    if (error is CkEditorError) return error;
    return CkEditorError(
      code: error is TimeoutException ? 'command_timeout' : code,
      message: message,
      cause: error,
    );
  }

  @override
  void dispose() {
    if (_state == CkEditorState.disposed) return;
    _endSession(
      const CkEditorError(
        code: 'disposed',
        message: 'The editor controller was disposed.',
      ),
    );
    _state = CkEditorState.disposed;
    super.dispose();
  }
}

/// How the attached widget handles events. Each session owns its callbacks, so
/// ending the session stops all of them.
class CkEditorCallbacks {
  const CkEditorCallbacks({
    required this.onReady,
    required this.onChanged,
    required this.onContentStatsChanged,
    required this.onFocus,
    required this.onBlur,
    required this.onError,
    required this.onLayoutChanged,
  });

  final VoidCallback onReady;
  final ValueChanged<String> onChanged;
  final ValueChanged<CkEditorContentStats> onContentStatsChanged;
  final VoidCallback onFocus;
  final VoidCallback onBlur;
  final ValueChanged<CkEditorError> onError;
  final ValueChanged<CkEditorLayout> onLayoutChanged;
}

class _EditorSession {
  _EditorSession(this.owner, this.execute, this.callbacks);

  final Object owner;
  final Future<Object> Function(String) execute;
  final CkEditorCallbacks callbacks;
  final Set<Completer<Object>> _pending = {};
  CkEditorError? endError;
  bool enableContentStats = false;

  Future<Object> run(String script, Duration timeout) async {
    if (endError case final error?) throw error;
    final result = Completer<Object>();
    _pending.add(result);
    // Only outstanding native calls need cancellation. Attaching a listener to
    // one session-long Future for every command retains completed calls until
    // the screen closes.
    unawaited(Future<Object>.sync(() => execute(script)).then<void>(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    ));
    try {
      return await result.future.timeout(timeout);
    } finally {
      _pending.remove(result);
    }
  }

  void end(CkEditorError error) {
    if (endError != null) return;
    endError = error;
    for (final result in _pending) {
      if (!result.isCompleted) result.completeError(error);
    }
    _pending.clear();
  }
}
