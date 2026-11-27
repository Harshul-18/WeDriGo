# WeDriGo

Weather Driven Go. A Flutter prototype that turns a wind-farm forecast into a Go, Delay, or No-Go for a planned maintenance task.

## Run in Browser (Brave, zero extra SDKs)

```bash
cd WeDriGo
CHROME_EXECUTABLE="/Applications/Brave Browser.app/Contents/MacOS/Brave Browser" /opt/homebrew/bin/flutter run -d chrome
```

The weather API does not return `Access-Control-Allow-Origin` headers, so browser requests to the live API are blocked unless you run on a mobile or desktop target, or disable CORS for local development.

## Mobile targets

- **Android:** install the Android command-line tools, accept licenses, enable USB debugging, then run `flutter run`.
- **iOS Simulator:** install Xcode, point `xcode-select` at it, then `open -a Simulator && flutter run`.

## Defaults

- **Site:** Osnabrück (`52.27, 8.444`)
- **Date:** `2025-01-01` (the shared forecast sandbox has data for 2025)
- **Task:** blade delamination repair, 3 hours
