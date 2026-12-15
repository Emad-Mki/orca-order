import 'package:flutter/material.dart';

/// Filled action button that guards rapid taps and reports progress in-place.
class AsyncActionButton extends StatefulWidget {
  const AsyncActionButton({
    required this.onPressed,
    required this.child,
    this.enabled = true,
    this.style,
    super.key,
  });

  final Future<void> Function() onPressed;
  final Widget child;
  final bool enabled;
  final ButtonStyle? style;

  @override
  State<AsyncActionButton> createState() => _AsyncActionButtonState();
}

class _AsyncActionButtonState extends State<AsyncActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || !widget.enabled) return;
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: _busy || !widget.enabled ? null : _run,
        style: widget.style,
        child: _busy
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : widget.child,
      );
}
