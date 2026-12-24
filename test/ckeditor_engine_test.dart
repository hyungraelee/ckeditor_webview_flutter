// SPDX-License-Identifier: GPL-2.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:ckeditor_webview_flutter/src/ckeditor_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the bundled engine version matches the bundled assets', () {
    final info =
        jsonDecode(File('assets/editor/build-info.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(CkEditorEngine.bundled.version, info['version']);
    expect(CkEditorEngine.bundled.isModern, false);
    expect(CkEditorEngine.bundled.requiresLicenseKey, false);
  });
}
