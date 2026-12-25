// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Answers the optional translation download without network access.
class FakeTranslationServer extends HttpOverrides {
  final requests = <Uri>[];
  int statusCode = HttpStatus.ok;
  List<int> body = utf8.encode('/* translation */');
  Object? connectionError;
  int closedClients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeClient(this);
}

class _FakeClient implements HttpClient {
  _FakeClient(this._server);

  final FakeTranslationServer _server;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    _server.requests.add(url);
    if (_server.connectionError case final error?) throw error;
    return _FakeRequest(_server);
  }

  @override
  void close({bool force = false}) => _server.closedClients++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this._server);

  final FakeTranslationServer _server;

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async {
    if (followRedirects) throw StateError('Redirects must not be followed.');
    return _FakeResponse(_server);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this._server);

  final FakeTranslationServer _server;

  @override
  int get statusCode => _server.statusCode;

  // A generator completes cancellation in the caller's zone, which lets tests
  // with fake time stop reading an oversized body.
  Stream<List<int>> _chunks() async* {
    final middle = _server.body.length ~/ 2;
    yield _server.body.sublist(0, middle);
    yield _server.body.sublist(middle);
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _chunks().listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
