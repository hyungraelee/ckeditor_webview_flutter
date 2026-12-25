// SPDX-License-Identifier: GPL-2.0-or-later

/// Asset rules shared by the widget and the commands in bin/. The commands run
/// in the Dart VM, so this library must not import Flutter.
library;

/// The CKEditor version in assets/editor.
const bundledEditorVersion = '41.4.1';

/// Identifies HTML files that the asset transformer may replace.
const generatedAssetMarker = '<!-- ckeditor_webview_flutter:generated -->';

const invalidEditorAssetMessage =
    'Use a relative HTML asset key without traversal or URL components.';

bool isEditorAssetKey(String key) =>
    RegExp(r'^[A-Za-z0-9_./-]+\.html$').hasMatch(key) &&
    !key.split('/').any((part) => part.isEmpty || part == '.' || part == '..');
