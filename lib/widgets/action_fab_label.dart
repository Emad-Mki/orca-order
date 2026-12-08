import 'package:flutter/material.dart';

/// نص زر عائم ممتد بحجم النص نفسه، ليكون الشكل موحدًا دون مساحة زائدة.
class ActionFabLabel extends StatelessWidget {
  const ActionFabLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
