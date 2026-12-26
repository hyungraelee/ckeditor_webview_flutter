// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:flutter/widgets.dart';

import 'ckeditor_bridge.dart';

const _margin = 20.0;

/// Scrolls the vertical scroll view around [editor] until the caret in [layout]
/// is inside the viewport and above the keyboard.
void revealCaret(BuildContext editor, CkEditorLayout layout) {
  final caretTop = layout.caretTop;
  final caretBottom = layout.caretBottom;
  final scrollable = Scrollable.maybeOf(editor);
  final editorBox = editor.findRenderObject();
  final viewport = scrollable?.context.findRenderObject();
  if (caretTop == null ||
      caretBottom == null ||
      scrollable == null ||
      editorBox is! RenderBox ||
      viewport is! RenderBox ||
      !editorBox.hasSize ||
      !viewport.hasSize ||
      scrollable.axisDirection != AxisDirection.down) {
    return;
  }
  final position = scrollable.position;
  // Never fight a scroll that the user or the app already started.
  if (!position.hasContentDimensions || position.isScrollingNotifier.value) {
    return;
  }
  final origin = editorBox.localToGlobal(Offset.zero).dy;
  final viewportTop = viewport.localToGlobal(Offset.zero).dy;
  final viewportBottom = viewportTop + viewport.size.height;
  final media = MediaQuery.of(editor);
  final keyboardTop = media.size.height - media.viewInsets.bottom;
  final visibleTop = viewportTop + _margin;
  final visibleBottom =
      (viewportBottom < keyboardTop ? viewportBottom : keyboardTop) - _margin;
  final top = origin + caretTop;
  final bottom = origin + caretBottom;
  final delta = bottom > visibleBottom
      ? bottom - visibleBottom
      : top < visibleTop
          ? top - visibleTop
          : 0.0;
  if (delta.abs() < 1) return;
  final target = (position.pixels + delta)
      .clamp(position.minScrollExtent, position.maxScrollExtent)
      .toDouble();
  if ((target - position.pixels).abs() >= 1) position.jumpTo(target);
}
