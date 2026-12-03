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

On first launch the app asks for your name, phone number (test values are filled in) and role (**Site technician** or **Site manager**). A technician then picks their site manager from a few made-up demo managers; a manager picks their site. The app then shows only that role's screens; **Settings → Debug** switches role or restarts the setup. The sandbox API has no data for Hardegsen yet, so for a demo pick **Osnabrück**: its forecast for 31 Dec 2024 to 5 Feb 2025 ships with the app and works offline.

## What it does

- **Decision.** Go / Delay / No-Go by the organisers' rule only: all limits must hold for one continuous window of the task's length.
  - **Go**: the window starts at the planned start.
  - **Delay**: it starts later within the assessed period; the screen shows when.
  - **No-Go**: no such window; the screen shows which limit broke and the longest safe stretch.
- **Yellow warning.** When a task threshold is exceeded within four hours before the planned start or four hours after its planned end, the result shows a yellow warning if that forecast point is at least six hours after the check is run (by the demo clock). The app then searches the following seven days for the earliest safe start and offers **Use suggested time**. The 4 h and 6 h values come from a study of weather fronts in Australia: a first estimate. The warning never changes Go / Delay / No-Go.
- **Times** are shown in Europe/Berlin local time. A demo clock starts at 06:10 on the site's demo day (`demo_day` in `assets/sites.csv`), because the forecast is historical. Switching site moves the clock to that site's demo day.
- **Time to get down** is set per task (`get_down_minutes` in `assets/task_settings.csv`, 20 min if empty) and shown under each task. It only sets when the climb-down alarm rings. It never changes a decision.
- **Technician.** Plan a task by form or with **…or describe it** (a rule-based parser, no AI; the mic shows "Voice coming soon"). The result is a full-width coloured banner with the reason and a timeline. **Start task** checks in and opens the active-task screen.
- **Active task.** Countdown to "be down by", forecast age, and the climb-down alarm. Alerts are confirmed by a tap or by holding a volume button for about 1 second. With no OK in 5 minutes the site manager is alerted; 15 minutes past "be down by" the technician is marked overdue.
- **Climb-down alarm** (Android and iOS): an exact, full-screen notification that repeats every 25 s until confirmed. It is set on the phone, so it rings without signal. Not available on web.
- **Simulated SMS.** With phone data off, an update goes by SMS when the phone has had no data for 30 minutes or the climb-down is close. The app shows it on a mock lock screen and SMS thread; nothing is sent.
- **Manager.** All six tasks, as "Site tasks" and "Technician tasks". **Find best days** gives a 7-day outlook with the best day; a day opens the same banner result where the manager can assign two or more technicians to work together (made-up demo technicians, plus yourself for testing). A technician cannot start until at least two people are assigned; if a one-person job is opened, both the technician and manager are prompted to add a partner. The manager cannot remove a teammate if that would leave fewer than two. The **Technicians** tab shows who is on site, planned jobs, and a red escalation card with "Call on site radio" and "Call" the technician.
- **My jobs** (technician): new jobs from the manager with **Check this job**, upcoming and done.
- **Offline.** Every fetched forecast is kept on the phone and reused without a connection, labelled with its fetch time.
- **Decision log** under the settings gear, copyable as CSV.

The app checks forecast weather limits only. The site supervisor gives the final authorisation.

### Demo panel

Long-press the large title (**WeDriGo**, **Active task**, **My jobs** or **Technicians**) to open it. Everything in it is simulated:

- Demo clock **+10 / +30 / +60 min** and **Reset clock**
- **Phone data** on/off
- **Simulate forecast run**: a labelled synthetic storm (lightning 35 %, gusts +5 m/s for 2 h) from 40 minutes after the demo clock
- **Seed demo jobs** and **Reset demo data**

Demo path: Osnabrück, blade delamination repair tomorrow 08:00 → **Check** (Delay, window from 18:10) → **Start task** → demo panel → phone data off → **Simulate forecast run** → **+30 min** → lock-screen SMS → reply OK.

### Code layout

```
lib/core/   decision engine, rules, weather, formatting (no Flutter UI)
lib/data/   repositories (profile, jobs, control room), demo people, demo clock, alarms, log
lib/state/  AppState: the one ChangeNotifier the screens read
lib/ui/     theme, widgets, screens
lib/ai/     interfaces: ExplanationProvider, FormFiller, HandsFreeConfirmation
```

Storage is behind `ProfileRepository`, `JobsRepository` and `ControlRoomRepository`, with local versions for now.

## Thresholds and sites

Limits live in `assets/thresholds.csv`, one row per limit:

```
task_id,role,task,window_hours,variable,operator,threshold,unit
blade_delamination_repair,technician,Blade delamination repair,3,wg_10m,<,12,m/s
```

- `window_hours` is a number of hours, or `period` for tasks that need the whole working period, such as site access.
- `operator` is one of `<`, `<=`, `>`, `>=`.
- `variable` is any API variable name. Three are computed on the phone:
  - `tp_1h`: 1-hour precipitation sum from the 10-minute `tp`.
  - `rh_2m`: relative humidity at 2 m from `t_2m` and the dew point `d_2m`.
  - `heat_index`: NOAA heat index in °C from `t_2m` and `rh_2m`. The sandbox API has no heat-index series. If the organizers name one on the day, put that name in the file instead.
- A variable the API does not return stops the check with an error naming it, so a typo never turns into a silent No-Go.
- Lines starting with `#` are shown in the app as a note.

Only the blade delamination repair limits come from the workshop. The other tasks, and the heat-index limits, are placeholders. Replace the file with the organizers' CSV, and `assets/sites.csv` with their locations, then restart the app. No code change is needed.

`assets/sites.csv` has one row per site:

```
id,label,lat,lon,first_day,last_day,demo_day
osnabrueck,Osnabrück,52.27,8.444,2025-01-01,2025-12-31,2025-01-02
```

`first_day` and `last_day` (optional) are the days the forecast data covers; the date pickers stay inside them. `demo_day` (optional) is where the demo clock starts. The first row is the default site. Leave the dates empty to use the real calendar.

### Hackathon-day checklist

1. Put the organizers' thresholds in `assets/thresholds.csv`. If their file has other columns, map them to the ones above.
2. Put their locations and assessment days in `assets/sites.csv`. The workshop example, Hardegsen (51.65, 9.83), had no data in the sandbox before the event.
3. Check that the API returns every variable for every site:

```bash
flutter test test/live_api_test.dart --dart-define=LIVE_API=true
```

4. Restart the app and run one check per site.

### WeDriGo safety settings

Not used in decisions any more: the app follows the organisers' rule only. The file is kept for reference.

`assets/task_settings.csv` holds WeDriGo's former extra checks, kept apart from the organisers' thresholds so their file can be swapped in without losing them:

```
task_id,lift_height_m,chart_gust_limit_ms,max_suspension_hours
crane_operation,50,12,
blade_replacement,100,10,
blade_delamination_repair,,,4
```

Take lift heights and chart limits from the crane manual and lift plan. Whether the API's `ws_10m` is a 10-minute mean (as FEM 5.016 assumes) should be confirmed with the organisers. Blade lifts have a larger sail area than crane charts assume, so the real limit is usually lower; the crane manual decides.

## AI (not used yet)

The app makes no AI calls. `lib/ai/interfaces.dart` defines where AI could plug in later: `ExplanationProvider` (the "Why" text), `FormFiller` (Describe it) and `HandsFreeConfirmation` (volume-button hold). Each has a rule-based version used today. Older Groq code is kept in `lib/ai/` but is not wired in.

## Server (Cloudflare Worker)

One free Cloudflare Worker (`deploy/worker.js`) holds everything that should not be built into the app:

| What | Where it lives | Route |
| --- | --- | --- |
| `thresholds.csv`, `sites.csv` (site name to lat/lon), `task_settings.csv` | Workers KV | `GET /config` |
| Weather API endpoint | Workers KV | `GET /config` |
| Groq API key | Worker secret, never sent to the app | `POST /ai` |

The free plan allows 100,000 requests a day and 100,000 KV reads a day, with no card needed. Each app start uses one request, and each AI text one more.

### Setup (about 10 minutes, once)

1. Make a free account at dash.cloudflare.com, then sign in from the `deploy` folder:

   ```bash
   cd deploy && npx wrangler login
   ```

2. Create the settings store, and paste the `id` it prints into `deploy/wrangler.toml`:

   ```bash
   npx wrangler kv namespace create CONFIG
   ```

3. Add the secrets. Each command asks for the value, so it never lands in a file or your shell history:

   ```bash
   npx wrangler secret put GROQ_API_KEY
   ```

   ```bash
   npx wrangler secret put APP_TOKEN
   ```

   `APP_TOKEN` is any long random string, for example from `openssl rand -hex 16`. With it set, the Worker answers only requests that send it, so the organisers' endpoint and thresholds are not open to anyone who finds the URL.

4. Upload the CSV files and the endpoint, then publish the Worker:

   ```bash
   ./upload_config.sh
   ```

   ```bash
   npx wrangler deploy
   ```

   `deploy` prints the URL, such as `https://wedrigo.your-account.workers.dev`.

5. Check it. You should see the CSV text as JSON; a 401 error means the token is wrong:

   ```bash
   curl -H "X-WeDriGo-Token: YOUR_TOKEN" https://wedrigo.your-account.workers.dev/config
   ```

6. Run the app against it:

   ```bash
   flutter run --dart-define=WEDRIGO_SERVER=https://wedrigo.your-account.workers.dev --dart-define=WEDRIGO_TOKEN=YOUR_TOKEN
   ```

### Changing settings later

Edit the files in `assets/` and run `./upload_config.sh` again. There is no new app build: phones get the change at their next start, within 5 minutes. To change only the weather endpoint, run `WEATHER_ENDPOINT=https://... ./upload_config.sh`.

### When the server is not reachable

The app tries, in order: the server, the last copy it saved from the server, then the files built into the app. A server copy is used and saved only if all three CSV files parse, so a broken upload never breaks the app. The info card says which copy is in use.

### What is secret and what is not

The Groq key is the only real secret, and it stays on Cloudflare. `APP_TOKEN` ships inside the app, so it keeps out casual visitors and crawlers but is not a password. `AI_PROXY_URL` still works and overrides `WEDRIGO_SERVER/ai` for the AI route.

## Tests

```bash
flutter test
```

The live API check is skipped unless asked for; see the hackathon-day checklist. The tests were written for the previous version and have not been updated for the new structure.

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
