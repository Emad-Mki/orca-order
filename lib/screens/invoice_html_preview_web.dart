// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:ui_web' as ui;

import 'package:flutter/widgets.dart';

int _invoicePreviewViewId = 0;

Widget buildInvoiceHtmlPreview(String htmlContent) {
  final viewType = 'orca-invoice-preview-${_invoicePreviewViewId++}';
  ui.platformViewRegistry.registerViewFactory(viewType, (int viewId) {
    final iframe = html.IFrameElement()
      ..srcdoc = htmlContent
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.background = '#ffffff';
    iframe.setAttribute('loading', 'eager');
    iframe.setAttribute('title', 'Invoice preview');
    return iframe;
  });
  return LayoutBuilder(
    builder: (context, constraints) => SizedBox(
      width: constraints.maxWidth,
      height: constraints.maxHeight,
      child: HtmlElementView(viewType: viewType),
    ),
  );
}
