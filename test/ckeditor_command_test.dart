// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Runs the package command in the Dart VM, as `dart run` and Flutter's asset
/// transformer do. It must keep working without Flutter libraries.
void main() {
  final package = Directory.current.path;
  final dart = '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}';
  late Directory app;

  setUp(() {
    app = Directory.systemTemp.createTempSync('ckeditor-command-test-');
    File('${app.path}/pubspec.yaml').writeAsStringSync('''
name: consuming_app
dependencies:
  flutter:
    sdk: flutter
  ckeditor_webview_flutter: ^0.1.0
''');
  });
  tearDown(() => app.deleteSync(recursive: true));

  ProcessResult run(List<String> arguments, {String? path}) => Process.runSync(
        dart,
        [
          '--packages=$package/.dart_tool/package_config.json',
          '$package/bin/ckeditor_webview_flutter.dart',
          ...arguments,
        ],
        workingDirectory: app.path,
        environment: path == null ? null : {'PATH': path},
      );

  test('init prepares the input and version that the builder uses', () {
    final setup = run(['init', '--version', '^43.0.0']);
    expect(setup.stderr, isEmpty);
    expect(setup.exitCode, 0);
    expect(setup.stdout, contains("editorAsset: 'assets/ckeditor.html'"));

    // Print the arguments that a real build would pass to Node.js.
    final tools = Directory('${app.path}/tools')..createSync();
    final node = File('${tools.path}/node')
      ..writeAsStringSync('#!/bin/sh\nprintf \'%s\\n\' "\$@"\n');
    expect(Process.runSync('chmod', ['755', node.path]).exitCode, 0);
    // Flutter copies the asset and passes absolute temporary paths.
    final transformer = Directory.systemTemp.createTempSync('transformer-');
    addTearDown(() => transformer.deleteSync(recursive: true));
    final input = File('${app.path}/assets/ckeditor.html')
        .copySync('${transformer.path}/input.html');
    final output = '${transformer.path}/output.html';
    final build =
        run(['--input=${input.path}', '--output=$output'], path: tools.path);
    expect(build.stderr, isEmpty);
    expect(build.exitCode, 0);
    expect((build.stdout as String).trim().split('\n'), [
      '$package/tool/ckeditor_builder/build.cjs',
      app.resolveSymbolicLinksSync(),
      package,
      '^43.0.0',
      output,
    ]);
  }, testOn: '!windows');

  test('failures are printed and set the exit code', () {
    final setup = run(['init', '--version', 'latest']);
    expect(setup.exitCode, 1);
    expect(setup.stdout, isEmpty);
    expect(
        setup.stderr,
        startsWith('CKEditor build failed: FormatException: '
            'Supply --version with an exact'));

    File('${app.path}/user.html').writeAsStringSync('<p>User content</p>');
    final build = run(['--input', 'user.html', '--output', 'out.html']);
    expect(build.exitCode, 1);
    expect(
        build.stderr,
        contains('The input must be an HTML placeholder containing '
            '<!-- ckeditor_webview_flutter:generated -->.'));

    final update = run(['--update']);
    expect(update.exitCode, 1);
    expect(update.stderr,
        contains('Set ckeditor_webview_flutter.editor_version in pubspec'));
  });
}
