import 'package:flutter/material.dart';

/// نص زر عائم ممتد بعرض ثابت، ليكون طول الأزرار متساويًا.
class ActionFabLabel extends StatelessWidget {
  const ActionFabLabel(this.text, {super.key});

  static const double width = 112;

  final String text;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
      ),
    );
  }
}
