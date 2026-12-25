// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Lets swipes scroll the form around an automatic-height editor. The editor
/// receives a touch after a long press, when it moves sideways on a wide table,
/// or at once while the editor captures gestures.
///
/// A platform view compares only Factory.type when its recognizers change, and
/// replacing one drops the remaining events of a touch in progress. A single
/// recognizer therefore reads the current state during each touch.
class CkEditorGestureRecognizer extends LongPressGestureRecognizer {
  CkEditorGestureRecognizer({
    required this.capturesGestures,
    required this.isOnWideTable,
    required this.touchSlop,
  });

  final ValueGetter<bool> capturesGestures;

  /// Whether a position in the editor is on a table that scrolls sideways.
  final bool Function(Offset position) isOnWideTable;

  /// The distance at which the surrounding scroll views claim a drag.
  ///
  /// [gestureSettings] would also shorten the distance that a long press may
  /// move on recent Flutter versions.
  final double touchSlop;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (capturesGestures()) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    // A longer move rejects the long press, so check the direction first.
    // Otherwise the editor would receive the drag only after it has ended.
    if (event is PointerMoveEvent && event.pointer == primaryPointer) {
      final start = initialPosition!;
      final moved = event.position - start.global;
      if (moved.distance > touchSlop &&
          moved.dx.abs() > moved.dy.abs() &&
          isOnWideTable(start.local)) {
        resolve(GestureDisposition.accepted);
      }
    }
    super.handleEvent(event);
  }
}
