// SPDX-License-Identifier: GPL-2.0-or-later

import 'ckeditor_error.dart';

/// The only document that one WebView session may open, and how far it loaded.
class CkEditorDocument {
  /// Throws a [CkEditorError] unless [assetKey] is a plain relative HTML asset.
  CkEditorDocument(this.assetKey) {
    if (!RegExp(r'^[A-Za-z0-9_./-]+\.html$').hasMatch(assetKey) ||
        assetKey
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const CkEditorError(
        code: 'invalid_editor_asset',
        message:
            'Use a relative HTML asset key without traversal or URL components.',
      );
    }
  }

  static const bundledAssetKey =
      'packages/ckeditor_webview_flutter/assets/editor/index.html';

  final String assetKey;

  /// The loaded document, without a fragment, once its page started.
  Uri? _url;
  bool _isFinished = false;

  /// After the page started, only fragments of the same document are allowed.
  bool allows(Uri uri) =>
      _isEditorDocument(uri) &&
      (_url == null || uri.replace(fragment: '') == _url);

  /// Returns the error to report when this page must not run the editor.
  CkEditorError? startPage(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !_isEditorDocument(uri)) {
      return const CkEditorError(
        code: 'navigation_blocked',
        message: 'The editor page is not allowed.',
      );
    }
    if (_url != null) {
      return const CkEditorError(
        code: 'webview_reloaded',
        message: 'The editor page changed. Please retry.',
      );
    }
    _url = uri.replace(fragment: '');
    return null;
  }

  /// Returns true once, when the bridge in this document can be initialized.
  bool finishPage(String url) {
    final uri = Uri.tryParse(url);
    if (_isFinished || uri == null || !_isEditorDocument(uri)) return false;
    return _isFinished = true;
  }

  bool _isEditorDocument(Uri uri) =>
      uri.scheme == 'file' &&
      uri.host.isEmpty &&
      !uri.hasQuery &&
      uri.normalizePath().path.endsWith('/flutter_assets/$assetKey');
}
