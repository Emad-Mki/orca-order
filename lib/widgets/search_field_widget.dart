import 'package:flutter/material.dart';

/// حقل بحث مع أيقونة وميزات متقدمة
class SearchFieldWidget extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final VoidCallback? onClear;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final TextInputAction textInputAction;
  final bool compact;

  const SearchFieldWidget({
    super.key,
    required this.controller,
    this.hintText = 'ابحث...',
    this.onClear,
    this.onChanged,
    this.autofocus = false,
    this.textInputAction = TextInputAction.search,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 8,
        vertical: compact ? 2 : 8,
      ),
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        textInputAction: textInputAction,
        decoration: InputDecoration(
          hintText: hintText,
          prefixIcon: const Icon(Icons.search),
          prefixIconConstraints: compact
              ? const BoxConstraints(minWidth: 48, minHeight: 48)
              : null,
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    controller.clear();
                    onClear?.call();
                  },
                )
              : null,
          border: const OutlineInputBorder(),
          filled: true,
          isDense: compact,
          contentPadding: compact
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
              : null,
        ),
        onChanged: onChanged,
      ),
    );
  }
}
