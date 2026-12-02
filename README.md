# WeDriGo

Weather Driven Go. An app that turns a wind-farm forecast into a Go, Delay, or No-Go for a planned maintenance task.

## What you need

- [Flutter](https://docs.flutter.dev/get-started/install) (stable), on your PATH
- Git

```bash
git clone https://github.com/Harshul-18/WeDriGo.git
cd WeDriGo
flutter pub get
flutter devices
```

`flutter devices` lists the browsers, simulators, and phones this machine can launch.

The app opens on the Osnabrück site, the date `2025-01-01`, and blade delamination repair (3 hours). The shared forecast sandbox has data for 2025 dates. Pick a 2025 day, then tap **Check**.

When a task threshold is exceeded within four hours before the planned start or four hours after its planned end, the app shows a yellow warning if that forecast point is at least six hours after the check is run. It then searches weather data for the following seven days for the earliest safe alternate start time. The current sandbox contains historical 2025 data, so it cannot produce forecast points six hours ahead of the actual current date; the warning and reschedule flow requires future forecast data to be returned by the API.

## Any browser

This serves the app on your machine and prints a local URL. Open that URL in Chrome, Edge, Firefox, Safari, or Brave.

```bash
flutter run -d web-server
```

Stop it with `q` in that terminal.

The weather API does not send browser CORS headers. The screen loads in every browser, and **Check** can fail in the browser with a network error. A phone or desktop build below talks to the API directly and does not hit that block.

For a local browser demo only, Chromium-based browsers can be started with web security off. Do not use this for anything except this demo:

```bash
flutter run -d chrome --web-browser-flag "--disable-web-security"
```

On Edge, point Flutter at the Edge executable first, then use the same flag. On macOS:

```bash
export CHROME_EXECUTABLE="/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
flutter run -d chrome --web-browser-flag "--disable-web-security"
```

On Windows the Edge path is usually `C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`.

## Android

Install Android Studio or the Android command-line tools, then accept the licenses:

```bash
flutter doctor --android-licenses
```

Turn on USB debugging on the phone, plug it in, and accept the computer prompt. Then:

```bash
flutter devices
flutter run
```

If more than one device is listed, pass its id: `flutter run -d <device-id>`.

For an emulator, start one from Android Studio and run the same `flutter run` command.

## iOS (macOS only)

Install Xcode from the App Store, then:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
open -a Simulator
flutter run
```

For a physical iPhone, connect it, trust the computer, open `ios/Runner.xcworkspace` in Xcode once, and set a personal development team under Signing & Capabilities. Then `flutter run`.
