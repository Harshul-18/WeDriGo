import 'package:url_launcher/url_launcher.dart';

/// Hands [text] to the system as a data URL (Android, iOS, desktop). Not
/// every system opens calendar data this way; returns false when it did not.
/// A real phone build would write a file and share it instead.
Future<bool> saveTextFile(String fileName, String text, String mimeType) async {
  final uri = Uri.dataFromString(text, mimeType: mimeType, encoding: null);
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
