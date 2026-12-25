// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../bin/src/ckeditor_setup.dart';

void main() {
  late Directory previous;
  late Directory app;
  const pubspec = '''
name: consuming_app
dependencies:
  flutter:
    sdk: flutter
  ckeditor_webview_flutter: ^0.1.0
# Keep this application comment.
flutter:
  uses-material-design: true
  assets:
    - assets/existing.txt
''';

  setUp(() {
    previous = Directory.current;
    app = Directory.systemTemp.createTempSync('ckeditor-setup-test-');
    Directory.current = app;
    File('pubspec.yaml').writeAsStringSync(pubspec);
  });
  tearDown(() {
    Directory.current = previous;
    app.deleteSync(recursive: true);
  });

  /// Contents of every file, and null for every directory or link.
  Map<String, String?> project() => {
        for (final entity
            in app.listSync(recursive: true, followLinks: false)
              ..sort((a, b) => a.path.compareTo(b.path)))
          entity.path: entity is File ? entity.readAsStringSync() : null,
      };

  void expectFailure(List<String> arguments, String message) {
    final before = project();
    expect(
      () => initializeEditor(arguments),
      throwsA(isA<FormatException>()
          .having((error) => error.message, 'message', contains(message))),
      reason: '$arguments',
    );
    expect(project(), before, reason: '$arguments');
  }

  String capture(void Function() body) {
    final output = _CapturedOutput();
    IOOverrides.runZoned(body, stdout: () => output);
    return output.text.toString();
  }

  test('init preserves unrelated YAML and is idempotent', () {
    initializeEditor(['--version', '^42.0.0']);
    final first = File('pubspec.yaml').readAsStringSync();
    final document = loadYaml(first) as YamlMap;
    expect(first, contains('# Keep this application comment.'));
    expect(document['flutter']['uses-material-design'], true);
    expect(document['flutter']['assets'][0], 'assets/existing.txt');
    expect(document['flutter']['assets'][1]['path'], 'assets/ckeditor.html');
    expect(document['ckeditor_webview_flutter']['editor_version'], '^42.0.0');
    expect(File('assets/ckeditor.html').readAsStringSync(),
        '<!-- ckeditor_webview_flutter:generated -->\n');
    initializeEditor(['--version=^42.0.0']);
    expect(File('pubspec.yaml').readAsStringSync(), first);
  });

  test('init updates the version without duplicating an existing asset', () {
    initializeEditor(['--version', '41.4.1']);
    initializeEditor(['--version', '44.x']);
    final document = loadYaml(File('pubspec.yaml').readAsStringSync());
    expect(document['ckeditor_webview_flutter']['editor_version'], '44.x');
    expect(document['flutter']['assets'], hasLength(2));
  });

  test('existing user HTML is preserved on setup failure', () {
    Directory('assets').createSync();
    File('assets/ckeditor.html').writeAsStringSync('<p>User content</p>');
    expect(
        () => initializeEditor(['--version', '42.0.0']), throwsFormatException);
    expect(
        File('assets/ckeditor.html').readAsStringSync(), '<p>User content</p>');
    expect(File('pubspec.yaml').readAsStringSync(), pubspec);
  });

  test('conflicting transformers fail before creating an asset', () {
    final source = pubspec.replaceFirst('    - assets/existing.txt', '''
    - path: assets/ckeditor.html
      transformers:
        - package: another_transformer''');
    File('pubspec.yaml').writeAsStringSync(source);
    expect(
        () => initializeEditor(['--version', '42.0.0']), throwsFormatException);
    expect(File('assets/ckeditor.html').existsSync(), false);
    expect(File('pubspec.yaml').readAsStringSync(), source);
  });

  test('invalid versions and asset paths leave the project unchanged', () {
    for (final arguments in [
      ['--version', 'latest'],
      ['--version', '42.0.0', '--asset', '../editor.html'],
      ['--version', '42.0.0', '--asset', '/editor.html'],
      ['--version', '42.0.0', '--asset', 'assets//editor.html'],
    ]) {
      expect(() => initializeEditor(arguments), throwsFormatException);
      expect(File('pubspec.yaml').readAsStringSync(), pubspec);
      expect(Directory('assets').existsSync(), false);
    }
  });

  test('help describes every option and changes nothing', () {
    final before = project();
    for (final arguments in [
      ['--help'],
      ['-h'],
      ['--unknown', '--help'],
    ]) {
      final help = capture(() => initializeEditor(arguments));
      expect(help, contains('dart run ckeditor_webview_flutter init'));
      expect(help, contains('--version <request>'));
      expect(help, contains('--asset <path>'));
    }
    expect(project(), before);
  });

  test('unknown, incomplete, and repeated options are rejected', () {
    for (final (arguments, message) in [
      (['--versions', '42.0.0'], 'Unknown setup option: --versions'),
      (['42.0.0'], 'Unknown setup option: 42.0.0'),
      (['--version'], 'Missing value for --version.'),
      (['--version', '--asset', 'a.html'], 'Missing value for --version.'),
      (['--version='], 'Empty or duplicate setup option: --version'),
      (
        ['--version', '42.0.0', '--version=43.0.0'],
        'Empty or duplicate setup option: --version'
      ),
      (['--asset', 'a.html'], 'Supply --version with an exact'),
    ]) {
      expectFailure(arguments, message);
    }
  });

  test('versions are exact, caret, tilde, or numeric wildcard requests', () {
    for (final version in ['41.4.1', '~41.0.0', '^43.0.0', '44.x', '48.5.x']) {
      initializeEditor(['--version', version]);
      expect(
          loadYaml(File('pubspec.yaml').readAsStringSync())[
              'ckeditor_webview_flutter']['editor_version'],
          version);
    }
    for (final version in [
      '42',
      '42.0',
      'x',
      '>=42.0.0',
      '43.0.0-alpha.1',
      'https://example.com/ckeditor5.tgz',
    ]) {
      expectFailure(['--version', version], 'Supply --version with an exact');
    }
  });

  test('assets are relative HTML keys', () {
    for (final asset in [
      './editor.html',
      'assets/../editor.html',
      'assets/editor.htm',
      'assets/editor.html?mode=1',
      'https://example.com/editor.html',
      r'assets\editor.html',
    ]) {
      expectFailure(['--version', '42.0.0', '--asset', asset],
          'Use a relative HTML asset key');
    }
  });

  test('a custom asset is created, registered, and explained', () {
    const asset = 'assets/editors/mail_v2.html';
    final output = capture(
        () => initializeEditor(['--asset=$asset', '--version', '^43.0.0']));
    expect(File(asset).readAsStringSync(),
        '<!-- ckeditor_webview_flutter:generated -->\n');
    expect(loadYaml(File('pubspec.yaml').readAsStringSync())['flutter'], {
      'uses-material-design': true,
      'assets': ['assets/existing.txt', _registration(asset)],
    });
    expect(output, startsWith('Editor setup complete: $asset (^43.0.0).'));
    expect(output, contains("editorAsset: '$asset'"));
    expect(output, contains('Commit pubspec.yaml and $asset.'));
    expect(output, contains('the bundled CKEditor 41.4.1.'));
  });

  test('an asset path cannot replace or pass through another entry', () {
    const message = 'Asset path contains a conflicting entry';
    Directory('directory.html').createSync();
    expectFailure(
        ['--version', '42.0.0', '--asset', 'directory.html'], message);
    File('file').createSync();
    expectFailure(
        ['--version', '42.0.0', '--asset', 'file/editor.html'], message);
    final outside = Directory.systemTemp.createTempSync('ckeditor-outside-');
    addTearDown(() => outside.deleteSync(recursive: true));
    Link('linked').createSync(outside.path);
    expectFailure(
        ['--version', '42.0.0', '--asset', 'linked/editor.html'], message);
    expect(outside.listSync(), isEmpty);
  });

  test('only a Flutter app that depends on the package is changed', () {
    for (final (source, message) in [
      ('- not a map', 'Add ckeditor_webview_flutter as an application'),
      ('name: app', 'Add ckeditor_webview_flutter as an application'),
      (
        pubspec.replaceFirst('  ckeditor_webview_flutter: ^0.1.0\n', ''),
        'Add ckeditor_webview_flutter as an application'
      ),
      (
        pubspec.replaceFirst('  flutter:\n    sdk: flutter\n', ''),
        'The consuming project must be a Flutter app.'
      ),
      (
        pubspec.replaceFirst('sdk: flutter', 'sdk: other'),
        'The consuming project must be a Flutter app.'
      ),
      (
        '${pubspec}ckeditor_webview_flutter: enabled\n',
        'sections must be YAML maps.'
      ),
      (
        '${pubspec.split('flutter:\n  uses').first}flutter: enabled\n',
        'sections must be YAML maps.'
      ),
      (
        pubspec.replaceFirst('\n    - assets/existing.txt', ' assets/'),
        'flutter.assets must be a YAML list.'
      ),
    ]) {
      File('pubspec.yaml').writeAsStringSync(source);
      expectFailure(['--version', '42.0.0'], message);
    }
    File('pubspec.yaml').deleteSync();
    expectFailure(['--version', '42.0.0'], 'Run init from the consuming');
  });

  test('registrations with other rules are not changed', () {
    const asset = '    - path: assets/ckeditor.html';
    for (final (entry, message) in [
      ('$asset\n      flavors: [dev]', 'has additional restrictions.'),
      (
        '$asset\n      transformers:\n        - package: other',
        'has a conflicting transformer.'
      ),
      (
        '$asset\n      transformers:\n'
            '        - package: ckeditor_webview_flutter\n'
            '          args: [--fast]',
        'has a conflicting transformer.'
      ),
      (
        '$asset\n      transformers:\n'
            '        - package: ckeditor_webview_flutter\n'
            '        - package: other',
        'has a conflicting transformer.'
      ),
      ('$asset\n    - assets/ckeditor.html', 'is registered more than once.'),
    ]) {
      File('pubspec.yaml').writeAsStringSync(
          pubspec.replaceFirst('    - assets/existing.txt', entry));
      expectFailure(['--version', '42.0.0'], message);
    }
  });

  test('incomplete registrations are completed in place', () {
    for (final entry in [
      '    - assets/ckeditor.html',
      '    - path: assets/ckeditor.html',
      '    - path: assets/ckeditor.html\n      transformers: []',
    ]) {
      File('pubspec.yaml').writeAsStringSync(pubspec.replaceFirst(
          '    - assets/existing.txt', '$entry\n    - assets/existing.txt'));
      initializeEditor(['--version', '42.0.0']);
      final source = File('pubspec.yaml').readAsStringSync();
      expect(
          loadYaml(source)['flutter']['assets'],
          [
            _registration('assets/ckeditor.html'),
            'assets/existing.txt',
          ],
          reason: entry);
      expect(source, contains('# Keep this application comment.'));
    }
  });

  test('missing Flutter sections are created', () {
    for (final source in [
      pubspec.split('flutter:\n  uses').first,
      '${pubspec.split('flutter:\n  uses').first}flutter:\n',
      pubspec.split('  assets:').first,
      pubspec.replaceFirst('\n    - assets/existing.txt', ''),
    ]) {
      File('pubspec.yaml').writeAsStringSync(source);
      initializeEditor(['--version', '42.0.0']);
      expect(
          loadYaml(File('pubspec.yaml').readAsStringSync())['flutter']
              ['assets'],
          [_registration('assets/ckeditor.html')],
          reason: source);
    }
  });

  test('an existing generated input is not rewritten', () {
    const input = '\n<!-- ckeditor_webview_flutter:generated -->';
    Directory('assets').createSync();
    File('assets/ckeditor.html').writeAsStringSync(input);
    initializeEditor(['--version', '42.0.0']);
    expect(File('assets/ckeditor.html').readAsStringSync(), input);
  });

  // Windows has no chmod; the behavior itself is platform independent.
  void changeMode(String mode, String path) =>
      expect(Process.runSync('chmod', [mode, path]).exitCode, 0);

  test('a failed input write leaves the pubspec unchanged', () {
    Directory('assets').createSync();
    changeMode('555', 'assets');
    expect(() => initializeEditor(['--version', '42.0.0']),
        throwsA(isA<FileSystemException>()));
    expect(File('pubspec.yaml').readAsStringSync(), pubspec);
  }, testOn: '!windows');

  test('a failed pubspec write removes only a newly created input', () {
    void protect(String mode) => changeMode(mode, 'pubspec.yaml');

    protect('444');
    expect(() => initializeEditor(['--version', '42.0.0']),
        throwsA(isA<FileSystemException>()));
    expect(File('assets/ckeditor.html').existsSync(), false);
    expect(File('pubspec.yaml').readAsStringSync(), pubspec);

    protect('644');
    initializeEditor(['--version', '42.0.0']);
    protect('444');
    expect(() => initializeEditor(['--version', '43.0.0']),
        throwsA(isA<FileSystemException>()));
    expect(File('assets/ckeditor.html').existsSync(), true);
  }, testOn: '!windows');
}

Map<String, Object> _registration(String asset) => {
      'path': asset,
      'transformers': [
        {'package': 'ckeditor_webview_flutter'},
      ],
    };

class _CapturedOutput implements Stdout {
  final text = StringBuffer();

  @override
  void writeln([Object? object = '']) => text.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
