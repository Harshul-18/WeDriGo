// Saves a text file for the user: a download in the browser, the system's
// "open with" on phones and desktops. Picks the right version per platform.
export 'save_file_io.dart' if (dart.library.js_interop) 'save_file_web.dart';
