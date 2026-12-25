// SPDX-License-Identifier: GPL-2.0-or-later

import 'ckeditor_assets.dart';
import 'ckeditor_bridge.dart';

/// The CKEditor build that runs in an editor document.
class CkEditorEngine {
  const CkEditorEngine._(this.version, this._major, this._metadata);

  /// The build in assets/editor, which needs no metadata check.
  static const bundled = CkEditorEngine._(bundledEditorVersion, 41, {});

  /// Reads the metadata that tool/ckeditor_builder/build.cjs writes into every
  /// generated asset.
  static const metadataScript =
      'JSON.stringify(window.CKEDITOR_BUNDLE_INFO ?? null)';

  /// Decodes the result of [metadataScript]. Throws a [FormatException] when
  /// this package cannot run the generated asset.
  factory CkEditorEngine.decode(Object result) {
    final metadata = decodeJsonResult(result);
    if (metadata is! Map<String, dynamic> ||
        metadata['protocol'] != 2 ||
        metadata['version'] is! String ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(metadata['version'] as String)) {
      throw const FormatException('Unsupported generated editor metadata.');
    }
    final version = metadata['version'] as String;
    final engine = CkEditorEngine._(
        version, int.parse(version.split('.').first), metadata);
    if (metadata['translationFormat'] != (engine.isModern ? 'umd' : 'legacy')) {
      throw const FormatException('Incompatible editor translation metadata.');
    }
    return engine;
  }

  final String version;
  final int _major;
  final Map<String, dynamic> _metadata;

  /// Modern packages publish UMD translations instead of legacy scripts.
  bool get isModern => _major >= 42;
  bool get requiresLicenseKey => _major >= 44;

  /// Older generated assets may predate a feature. Throws a [FormatException]
  /// when a feature that the widget uses is missing.
  void requireSupport({
    required bool config,
    required bool customCss,
    required bool tables,
    required bool contentStats,
  }) {
    for (final (isUsed, flag, feature) in [
      (config, 'supportsConfig', 'feature config'),
      (customCss, 'supportsCustomCss', 'custom CSS'),
      (tables, 'supportsTables', 'tables'),
      (contentStats, 'supportsContentStats', 'content statistics'),
    ]) {
      if (isUsed && _metadata[flag] != true) {
        throw FormatException(
            'Generated asset does not support $feature. Rebuild it.');
      }
    }
  }
}
