// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Lets swipes scroll the form around an automatic-height editor. The editor
/// receives a touch after a long press, or at once while it captures gestures.
///
/// A platform view compares only Factory.type when its recognizers change, and
/// replacing one drops the remaining events of a touch in progress. A single
/// recognizer therefore reads the current state whenever a touch starts.
class CkEditorGestureRecognizer extends LongPressGestureRecognizer {
  CkEditorGestureRecognizer({required this.capturesGestures});

  final ValueGetter<bool> capturesGestures;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (capturesGestures()) resolve(GestureDisposition.accepted);
  }
}
