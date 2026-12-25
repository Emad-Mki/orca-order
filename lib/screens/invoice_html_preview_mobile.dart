import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

Widget buildInvoiceHtmlPreview(String html) {
  return InAppWebView(
    initialData: InAppWebViewInitialData(
      data: html,
      mimeType: 'text/html',
      encoding: 'utf-8',
    ),
  );
}
