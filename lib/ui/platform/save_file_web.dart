import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Downloads [text] as [fileName] in the browser. Returns true when started.
Future<bool> saveTextFile(String fileName, String text, String mimeType) async {
  final blob = web.Blob(
    [text.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName
    ..style.display = 'none';
  web.document.body?.append(a);
  a.click();
  a.remove();
  web.URL.revokeObjectURL(url);
  return true;
}
