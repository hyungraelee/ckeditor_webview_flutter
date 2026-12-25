// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:io';

import 'package:ckeditor_webview_flutter/src/ckeditor_assets.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

const _package = 'ckeditor_webview_flutter';

const _usage = '''CKEditor optional editor setup

Usage:
  dart run ckeditor_webview_flutter init --version "^42.0.0"

Options:
  --version <request>  Numeric npm request, e.g. 41.4.1, ^43.0.0, or 44.x.
  --asset <path>       Relative HTML asset key (default: assets/ckeditor.html).
  --help              Show this help.

Run from the consuming Flutter app root after adding this package and running
flutter pub get. This command preserves unrelated pubspec settings/comments,
creates the transformer input, and prints the required widget configuration.
It does not overwrite user HTML, modify Dart files, or invoke Node/npm.
''';

typedef _Options = ({String version, String asset});

/// The pubspec.yaml sections that setup may change; null when absent.
typedef _Sections = ({YamlMap? config, YamlMap? flutter, YamlList? assets});

/// Register an application-owned transformer input without invoking Node/npm.
void initializeEditor(List<String> arguments) {
  if (arguments.contains('--help') || arguments.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  // Complete all validation and construct the YAML before changing any files.
  final options = _parseOptions(arguments);
  final input = _checkInput(options.asset);
  final pubspec = File('pubspec.yaml');
  if (!pubspec.existsSync()) {
    throw const FormatException(
        'Run init from the consuming Flutter app root.');
  }
  final source = pubspec.readAsStringSync();
  final sections = _parsePubspec(source);
  final index = _findRegistration(sections.assets, options.asset);
  final result = _updatePubspec(source, sections, index, options);

  final created = !input.existsSync();
  if (created) {
    input.parent.createSync(recursive: true);
    input.writeAsStringSync('$generatedAssetMarker\n');
  }
  try {
    if (result != source) pubspec.writeAsStringSync(result);
  } catch (_) {
    if (created) input.deleteSync();
    rethrow;
  }
  stdout.writeln(_instructions(options));
}

_Options _parseOptions(List<String> arguments) {
  final options = <String, String>{};
  for (var index = 0; index < arguments.length; index++) {
    final argument = arguments[index];
    final separator = argument.indexOf('=');
    final name = separator < 0 ? argument : argument.substring(0, separator);
    if (name != '--version' && name != '--asset') {
      throw FormatException('Unknown setup option: $argument');
    }
    final String value;
    if (separator >= 0) {
      value = argument.substring(separator + 1);
    } else if (index + 1 < arguments.length &&
        !arguments[index + 1].startsWith('--')) {
      value = arguments[++index];
    } else {
      throw FormatException('Missing value for $name.');
    }
    if (value.isEmpty || options.containsKey(name)) {
      throw FormatException('Empty or duplicate setup option: $name');
    }
    options[name] = value;
  }
  final version = options['--version'];
  if (version == null ||
      !RegExp(r'^(?:[~^]?\d+\.\d+\.\d+|\d+\.(?:x|\d+\.x))$')
          .hasMatch(version)) {
    throw const FormatException(
      'Supply --version with an exact, caret/tilde, or numeric wildcard '
      'request, such as "^43.0.0". Tags, URLs, and prereleases are not accepted.',
    );
  }
  final asset = options['--asset'] ?? 'assets/ckeditor.html';
  if (!isEditorAssetKey(asset)) {
    throw const FormatException(invalidEditorAssetMessage);
  }
  return (version: version, asset: asset);
}

/// Returns the HTML input, which is either missing or already generated.
File _checkInput(String asset) {
  final parts = asset.split('/');
  var current = Directory.current.path;
  for (var index = 0; index < parts.length; index++) {
    current = '$current/${parts[index]}';
    final type = FileSystemEntity.typeSync(current, followLinks: false);
    final expected = index == parts.length - 1
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (type != FileSystemEntityType.notFound && type != expected) {
      throw FormatException('Asset path contains a conflicting entry: $asset');
    }
  }
  final input = File(asset);
  if (input.existsSync() &&
      input.readAsStringSync().trim() != generatedAssetMarker) {
    throw FormatException(
      'Refusing to overwrite existing HTML at $asset. Choose another --asset.',
    );
  }
  return input;
}

_Sections _parsePubspec(String source) {
  final document = loadYaml(source);
  if (document is! YamlMap ||
      document['dependencies'] is! YamlMap ||
      !(document['dependencies'] as YamlMap).containsKey(_package)) {
    throw const FormatException(
      'Add ckeditor_webview_flutter as an application dependency and run '
      'flutter pub get before initialization.',
    );
  }
  final dependencies = document['dependencies'] as YamlMap;
  if (dependencies['flutter'] is! YamlMap ||
      (dependencies['flutter'] as YamlMap)['sdk'] != 'flutter') {
    throw const FormatException('The consuming project must be a Flutter app.');
  }
  final config = document[_package];
  final flutter = document['flutter'];
  if (config != null && config is! YamlMap ||
      flutter != null && flutter is! YamlMap) {
    throw const FormatException(
      'The ckeditor_webview_flutter and flutter sections must be YAML maps.',
    );
  }
  final assets = flutter is YamlMap ? flutter['assets'] : null;
  if (assets != null && assets is! YamlList) {
    throw const FormatException('flutter.assets must be a YAML list.');
  }
  return (
    config: config as YamlMap?,
    flutter: flutter as YamlMap?,
    assets: assets as YamlList?,
  );
}

/// Returns the index of [asset] in [assets], or null when it is not registered.
int? _findRegistration(YamlList? assets, String asset) {
  final matches = <int>[];
  for (final (index, entry) in (assets ?? const []).indexed) {
    if (entry is YamlMap ? entry['path'] != asset : entry != asset) continue;
    matches.add(index);
    if (entry is! YamlMap) continue;
    if (entry.keys.any((key) => key != 'path' && key != 'transformers')) {
      throw FormatException(
        'Asset $asset has additional restrictions. Choose another --asset.',
      );
    }
    if (!_canRegister(entry['transformers'])) {
      throw FormatException(
        'Asset $asset has a conflicting transformer. Choose another --asset.',
      );
    }
  }
  if (matches.length > 1) {
    throw FormatException('Asset $asset is registered more than once.');
  }
  return matches.firstOrNull;
}

/// Whether [transformers] is unset or contains only this package's transformer.
bool _canRegister(Object? transformers) => switch (transformers) {
      null => true,
      YamlList(isEmpty: true) => true,
      YamlList(length: 1, first: YamlMap(length: 1, :final entries)) =>
        entries.single.key == 'package' && entries.single.value == _package,
      _ => false,
    };

String _updatePubspec(
  String source,
  _Sections sections,
  int? index,
  _Options options,
) {
  final (:config, :flutter, :assets) = sections;
  final (:version, :asset) = options;
  final editor = YamlEditor(source);
  if (config == null) {
    editor.update([_package], {'editor_version': version});
  } else if (config['editor_version'] != version) {
    editor.update([_package, 'editor_version'], version);
  }
  if (flutter == null) editor.update(['flutter'], <String, Object>{});
  final transformers = [
    {'package': _package},
  ];
  final registration = {'path': asset, 'transformers': transformers};
  if (assets == null) {
    editor.update(['flutter', 'assets'], [registration]);
  } else if (index == null) {
    editor.appendToList(['flutter', 'assets'], registration);
  } else if (assets[index] case final YamlMap entry) {
    if (entry['transformers'] case null || YamlList(isEmpty: true)) {
      editor.update(['flutter', 'assets', index, 'transformers'], transformers);
    }
  } else {
    editor.update(['flutter', 'assets', index], registration);
  }
  return editor.toString();
}

String _instructions(_Options options) =>
    '''Editor setup complete: ${options.asset} (${options.version}).

Use this option on each widget that should load the generated editor:
  CkEditorWebView(controller: controller, editorAsset: '${options.asset}')

Run flutter pub get, then flutter run/build. Node.js 20+ and npm are required
when building this asset, not during init or on the mobile device.
Widgets without editorAsset continue to use the bundled CKEditor $bundledEditorVersion.
Commit pubspec.yaml and ${options.asset}. After a successful build, also commit
ckeditor_webview_flutter.lock. If a lock already exists and the version request
changed, run dart run ckeditor_webview_flutter --update, then flutter clean.
''';
