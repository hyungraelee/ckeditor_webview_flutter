// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart' show immutable;

/// A snapshot of the editor model, without HTML tags or toolbar UI.
@immutable
class CkEditorContentStats {
  CkEditorContentStats({required this.text, required this.isEmpty})
      : characterCount = text.characters.length;

  /// Plain text with newlines between blocks and for soft line breaks.
  /// List markers and non-text objects do not contribute text.
  final String text;

  /// Unicode grapheme clusters, including whitespace and newlines.
  /// A compound emoji or a combining sequence counts as one character.
  final int characterCount;

  /// True when the model has no content other than whitespace/empty blocks.
  /// A horizontal rule is content even though it contributes no text.
  final bool isEmpty;
}
