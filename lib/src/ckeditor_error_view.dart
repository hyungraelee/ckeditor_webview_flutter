// SPDX-License-Identifier: GPL-2.0-or-later

import 'package:flutter/material.dart';

/// Replaces the editor after a fatal error when no errorBuilder is supplied.
class CkEditorErrorView extends StatelessWidget {
  const CkEditorErrorView({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;

  /// Null when the editor cannot be opened again.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: Text(message, textAlign: TextAlign.center),
                ),
              ),
              if (onRetry != null)
                FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}
