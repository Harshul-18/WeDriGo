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

On first launch the app asks for your name, crew, phone numbers and time to get down. It then opens on the **Plan** tab as a technician at **Suderdeich**, the first of the organisers' four sites. Tap **Organiser scenarios** to load one of their 12 test cases; the forecast for all 12 periods ships with the app and works offline.

## The organisers' rules (final challenge details)

- **Files:** `assets/thresholds.csv` (six tasks), `assets/sites.csv` (Suderdeich, Schonwohld, Natenstedt, Leiferde) and `assets/scenarios.csv` (12 scenarios: 6 tasks × 2 attempts).
- **Variables:** `ws_100m`, `wg_100m`, `lpi`, `tp_1h`, `ia_bld1`, `t_2m`, `r_100m`. The API is asked for `tp`; `tp_1h` is its 1-hour sum, because the limits are in mm/h.
- **Working hours:** 08:00–17:00 UTC, every day, one value in `lib/core/config.dart`. Every window lies fully inside the working hours of one day. Site access (`period`) needs all of 08:00–17:00: Go or No-Go.
- **Times** are shown in UTC with a "UTC" label, as the organisers define everything in UTC; German local time is a small grey hint (e.g. "09:00 local").
- **Technician:** the working hours of the chosen day, from the planned start (default 08:00 UTC, 10-minute steps). Go: the window fits from the start. Delay: a later window that day. No-Go: none that day.
- **Manager:** 1, 3 or 5 days, one row per day. Go: the window fits from 08:00. Delay: it starts later that day. No-Go: none.
- **Scenarios:** `date_end` is treated as exclusive (`dateEndExclusive` in `config.dart`): a manager scenario is 5 working days, a technician scenario is `date_ini`. **Organiser scenarios** on the Plan screen sets the role, form and demo clock (06:00 UTC on `date_ini`) and runs the check. The demo panel's **Run all 12 scenarios** gives a table you can copy as CSV.
- **Open questions** (our assumptions, listed in `lib/core/config.dart`): `date_end` exclusive; `tp` limit as the 1-hour sum; `ia_bld1` exactly 0 without icing (the API data has exact zeros, smallest other value 0.01); windows fully inside 08:00–17:00; `lpi` already in percent (the API returns 0–100).
- **Bundled forecast:** `assets/demo_forecast.json` holds the organisers' API data for the 12 scenario periods. Refresh it with `python3 tool/fetch_demo_forecast.py assets/demo_forecast.json`.

## What it does

- **Decision.** Go / Delay / No-Go by the organisers' rule only: all limits must hold for one continuous window of the task's length.
  - **Go**: the window starts at the planned start.
  - **Delay**: it starts later within the assessed period; the screen shows when.
  - **No-Go**: no such window; the screen shows which limit broke and the longest safe stretch.
- **Amber note on a Go** (Jannis's forecast-drift idea). If a limit breaks within `warn_hours` (default 4 h) before or after the work, at a forecast point at least `warn_after_hours` (default 6 h) ahead, the Go shows an amber note: forecasts that far ahead can shift. Both values are per site in `assets/sites.csv`. It never changes the decision. It looks only at forecast points inside the data fetched for the check.
- **Broken limits** are listed under Delay and No-Go, each with its value, limit and time. A No-Go says "Ask your site manager to check the coming days." and offers **Find the next safe day** (next 5 days, same start time) and **Tell** the site manager (simulated).
- **Names** of the site manager and the crew leads are entered in the profile (demo names filled in) and used on alerts, jobs and the Crews tab.
- **Demo clock.** The forecast is historical, so a demo clock starts at 06:10 UTC on the site's demo day (`demo_day` in `assets/sites.csv`). Switching site moves the clock to that site's demo day; a scenario moves it to 06:00 UTC on `date_ini`.
- **Time to get down** (10, 20 or 30 min, in the profile) only sets when the climb-down alarm rings. It never changes a decision.
- **Technician.** Plan a task by form or with **…or describe it** (a rule-based parser, no AI; the mic shows "Voice coming soon"). The result is a full-width coloured banner with the reason and a timeline. **Start task** checks in and opens the active-task screen.
- **Active task.** Countdown to "be down by", forecast age, and the climb-down alarm. Alerts are confirmed by a tap, a press of volume up, or by saying OK. With no OK in 5 minutes the supervisor is alerted; 15 minutes past "be down by" the crew is marked overdue.
- **Climb-down alarm** (Android and iOS): an exact, full-screen notification that repeats every 25 s until confirmed. It is set on the phone, so it rings without signal. Not available on web.
- **Simulated SMS.** With phone data off, an update goes by SMS when the phone has had no data for 30 minutes or the climb-down is close. The app shows it on a mock lock screen and SMS thread; nothing is sent.
- **Manager.** All six tasks, as "Site tasks" and "Technician tasks". **Find best days** checks 1, 3 or 5 days within working hours and shows the best day; a day opens the same banner result with **Assign to a crew**. The **Crews** tab shows who is on site, planned jobs, and a red escalation card with "Call on site radio" and "Call crew lead".
- **My jobs** (technician): new jobs from the manager with **Check this job**, upcoming and done.
- **Offline.** Every fetched forecast is kept on the phone and reused without a connection, labelled with its fetch time.
- **Decision log** under the settings gear, copyable as CSV.

The app checks forecast weather limits only. The site supervisor gives the final authorisation.

### Demo panel

Long-press the large title (**WeDriGo**, **Active task**, **My jobs** or **Crews**) to open it. Everything in it is simulated:

- Demo clock **+10 / +30 / +60 min** and **Reset clock**
- **Phone data** on/off
- **Simulate forecast run**: a labelled synthetic storm (lightning 35 %, gusts +5 m/s for 2 h) from 40 minutes after the demo clock
- **Run all 12 scenarios**: verdict, window and first limit broken per scenario day, copyable as CSV
- **Seed demo jobs** and **Reset demo data**

Demo path: **Organiser scenarios** → a technician scenario (4–6) → **Check** result → **Start task** → demo panel → phone data off → **Simulate forecast run** → **+30 min** → lock-screen SMS → reply OK.

### Code layout

```
lib/core/   decision engine, rules, weather, formatting (no Flutter UI)
lib/data/   repositories (profile, jobs, control room), demo clock, alarms, log
lib/state/  AppState: the one ChangeNotifier the screens read
lib/ui/     theme, widgets, screens
lib/ai/     interfaces: ExplanationProvider, FormFiller, HandsFreeConfirmation
```

Storage is behind `ProfileRepository`, `JobsRepository` and `ControlRoomRepository`, with local versions for now.

## Thresholds and sites

Limits live in `assets/thresholds.csv`, one row per limit:

```
task_id,role,task,window_hours,variable,operator,threshold,unit
blade_delamination_repair,technician,Blade delamination repair,3,wg_100m,<=,12,m/s
```

- `window_hours` is a number of hours, or `period` for tasks that need the whole working period, such as site access.
- `operator` is one of `<`, `<=`, `>`, `>=`.
- `variable` is any API variable name. Three are computed on the phone:
  - `tp_1h`: 1-hour precipitation sum from the 10-minute `tp`.
  - `rh_2m`: relative humidity at 2 m from `t_2m` and the dew point `d_2m`.
  - `heat_index`: NOAA heat index in °C from `t_2m` and `rh_2m`. The sandbox API has no heat-index series. If the organizers name one on the day, put that name in the file instead.
- A variable the API does not return stops the check with an error naming it, so a typo never turns into a silent No-Go.
- Lines starting with `#` are shown in the app as a note.

The file holds the organisers' final limits for all six tasks.

`assets/sites.csv` has one row per site:

```
id,label,lat,lon,first_day,last_day,demo_day
suderdeich,Suderdeich,54.2,8.9,2025-01-02,2025-12-25,2025-01-02
```

`first_day` and `last_day` (optional) are the days the forecast data covers; the date pickers stay inside them. `demo_day` (optional) is where the demo clock starts. The first row is the default site. Leave the dates empty to use the real calendar.

### Checking the API

Check that the API returns every variable for every scenario period (it also prints the `lpi` range and the `ia_bld1` zeros):

```bash
flutter test test/live_api_test.dart --dart-define=LIVE_API=true
```

WeDriGo's former extra checks (gust at hook height, rope suspension, `assets/task_settings.csv`) are removed: only the organisers' limits decide.

## On-device AI (optional, Android)

Gemma 4 E2B runs on the phone through `flutter_gemma` (LiteRT-LM), with Moonshine tiny for speech to text. It is **not bundled**: Settings → Offline assistant shows the status (Not downloaded / Ready / Not supported on this phone) and downloads about 2.6 GB on Wi-Fi. The phone needs Android 11+ (minSdk 30), arm64 and about 6 GB RAM.

Ground rules:

- The AI never decides safety. It only returns JSON (form fields, job lists, intents), and every answer is checked: unknown sites and tasks are dropped, times are rounded to 10 minutes inside 08:00–17:00 UTC, bad JSON falls back to the rules.
- Keywords run before the model ("start", "cancel", "ok", "help", "stuck"…). Anything unclear is never a start or a confirm.
- Spoken sentences are fixed English templates in `lib/ai/prompts.dart` (`aiLanguage` is the one language setting).
- Everything works with no AI: typing, buttons and the volume-up press. The demo panel has an AI on/off switch and shows "AI outputs: N, rejected: M".

Where it is used:

- **Describe it**: "Understand" and a tap-to-talk mic (30 s max).
- **Go / Delay**: for 2 minutes the phone listens for "start task" (countdown shown), then the model is unloaded. After a start it says "Task started. Be down by … Say cancel to undo." with a 10 s Undo.
- **Climb-down alarm**: it speaks the alert and listens up to 5 minutes. OK → climbing down; "help", "stuck"… → the site manager is alerted at once; "more time" → the engine checks, the answer never moves "be down by". Silence repeats every 20 s, then the normal escalation takes over. No microphone or model during the work timer; the model is preloaded about 1 minute before the alarm.

Files: `lib/ai/on_device_ai.dart` (download, load/unload, JSON calls, log), `lib/ai/ai_tasks.dart` (checks and fallbacks), `lib/ai/voice.dart` (mic and speaker), `lib/ai/prompts.dart`.

## Assistant tab (chat agent, voice mode, photos)

A third tab for both roles, like a chat app: type, dictate with the mic, attach a photo, or open **voice mode** (listen → think → speak, mute, end, photo, live camera). The agent is in `lib/ai/agent.dart`:

1. Gemma reads the chat (and a photo) and answers with JSON only: `{"say": "...", "tool": "...", "args": {...}}`.
2. The JSON is checked: unknown tools, sites, tasks and crews are refused; missing details are asked for.
3. Reading tools run at once and their answer is the engine's own text. Tools that change something wait for **Confirm**.
4. Without the model, keyword rules pick the tool; photos and voice need the model (or the Groq test mode below).

Each role has its **own** set of tools: the prompt lists only that role's tools, and a tool name from the other role is refused. Switching role clears the chat. The technician's tasks are also limited to technician tasks (tower inspection, blade repair, blade replacement).

**Technician (5 tools)**

| Tool | Arguments | What it does | Confirm? |
|---|---|---|---|
| `check_weather` | site_id, task_id, date?, start_utc? | Engine's Go / Delay / No-Go and "be down by" for one task on one day; open the result to start the task | No |
| `task_status` | none | The task in progress, "be down by" and time left | No |
| `my_jobs` | none | Jobs the site manager assigned to my crew | No |
| `report_damage` | component, damage, severity (low/medium/high), task_id?, site_id? | Saves a damage report (from words or a photo) and drafts the repair job for the manager | Yes |
| `call_for_help` | reason | Alerts the supervisor now. Safety words ("help", "stuck", "injured"…) propose it without the model | Yes |

**Manager (5 tools)**

| Tool | Arguments | What it does | Confirm? |
|---|---|---|---|
| `find_best_days` | site_id, task_id, from_date? | Engine checks the next 5 days for one task and marks the best day | No |
| `draft_job` | task_id, site_id, count?, earliest?, deadline? | Adds jobs to Jobs this week (also from a damage photo); the planner picks the time | Yes |
| `crew_unavailable` | crew, date | A crew (or its lead, e.g. "Alex") is off that day; the week is planned again | Yes |
| `plan_week` | none | The deterministic planner schedules Jobs this week over 5 days | No |
| `crew_status` | none | Who is on a turbine now and who needs attention | No |

`?` = optional. Tools marked "Yes" show a Confirm card and change nothing until you press Confirm. The answers of all tools are the engine's own text, never the model's.

Photo answers are labelled "AI suggestion · a person checks before acting". Hands-free start and alarm "OK": a press of **volume up**, a tap, or voice within the 2-minute (start) and 5-minute (alarm) windows.

### How the assistant is prompted

Every turn sends one prompt (`_prompt` in `lib/ai/agent.dart`), about 850 tokens in and 70 out:

- **Role and rules**: never decide safety, short answers, use the chat so far ("it", "that day", "Suderdeich"), ask when the site or task is missing, only the manager books jobs.
- **Dates**: a list of the next 8 days ("2025-01-03 (Fri)") to copy from, so the model never computes a weekday. "29 June" without a year is in the demo year.
- **Ids**: the sites, tasks (with their window), crews with their leads, and the role's tools.
- **Few-shot examples**: 5 per role, one of them a follow-up (below). They are left out when a photo is attached, to keep the prompt small for Gemma.
- **Chat so far**: the last 6 messages, each with its tool's answer (up to 300 characters), so a follow-up knows the site, task and date.

Two checks in code, not in the prompt: safety words ("help", "stuck", "injured"…) skip the model and propose `call_for_help`; a manager's photo job without a site named in the message asks "Which site?" instead of guessing.

#### Few-shot examples in the prompt

`<tomorrow>` and `<in 3 days>` are filled with real dates from the demo clock.

**Technician**

| User | Model answer (JSON) |
|---|---|
| can i go up at leiferde tmrw for the tower check? | `{"say": "Checking tomorrow at Leiferde.", "tool": "check_weather", "args": {"site_id": "leiferde", "task_id": "tower_inspection", "date": "<tomorrow>"}}` |
| how's the wind looking | `{"say": "Which site and which task?", "tool": null, "args": {}}` |
| suderdeich, blade repair, around 10 *(follow-up)* | `{"say": "Checking blade repair at Suderdeich.", "tool": "check_weather", "args": {"site_id": "suderdeich", "task_id": "blade_delamination_repair", "start_utc": "10:00"}}` |
| theres oil dripping from the gearbox | `{"say": "That looks like a gearbox oil leak. Keep clear of it and report it.", "tool": "report_damage", "args": {"component": "gearbox", "damage": "oil leak", "severity": "medium"}}` |
| schedule the blade repair for friday | `{"say": "Planning jobs is your site manager's work. I can check Friday's weather for you, or report the damage so they plan it.", "tool": null, "args": {}}` |

**Manager**

| User | Model answer (JSON) |
|---|---|
| when's the best time to swap a blade at natenstedt | `{"say": "Let me check the next days.", "tool": "find_best_days", "args": {"site_id": "natenstedt", "task_id": "blade_replacement"}}` |
| ok book it for the best day *(follow-up)* | `{"say": "Adding it for that day.", "tool": "draft_job", "args": {"task_id": "blade_replacement", "site_id": "natenstedt", "earliest": "<in 3 days>", "deadline": "<in 3 days>"}}` |
| we need 2 tower checks at leiferde before `<in 3 days>` | `{"say": "Adding two tower inspections.", "tool": "draft_job", "args": {"task_id": "tower_inspection", "site_id": "leiferde", "count": 2, "deadline": "<in 3 days>"}}` |
| alex's crew can't come in tomorrow | `{"say": "Noted.", "tool": "crew_unavailable", "args": {"crew": "Crew 2", "date": "<tomorrow>"}}` |
| need a crane job | `{"say": "At which site?", "tool": null, "args": {}}` |

#### Prompts the assistant handles

Tested on Groq (`openai/gpt-oss-20b`, photos on `qwen/qwen3.8-27b`) with `tool/groq_agent_test.sh`, and the photo flow on a Samsung A56. Gemma gets the same prompt; it has not been re-tested with the new examples yet.

**Technician**

| You say | What happens |
|---|---|
| hey can i go up at leiferde tmrw for the tower check? | `check_weather` for tomorrow; says when the forecast does not cover that day and which day it used |
| and what about friday at 10? *(follow-up)* | `check_weather`, same site and task, Friday 10:00 UTC |
| how's the wind looking today → suderdeich, blade repair | Asks "Which site and which task?", then `check_weather` |
| Is blade repair OK at Suderdeich on Monday at 10? *(not run yet)* | `check_weather` for that day and start |
| what am i doing this week | `my_jobs` |
| how much time have i got left up here | `task_status` ("No task in progress" until a task is started) |
| theres a crack on the blade tip, maybe 20cm, paint peeling off around it | `report_damage` → Confirm → report saved for the manager |
| 📷 photo + found this on the blade, what is it | Names the likely damage and a safe next step → `report_damage` with a draft repair job → Confirm |
| can you schedule the blade replacement at natenstedt for sunday | Says only the site manager plans jobs, offers a weather check |
| my harness is stuck i cant get down / I need help / someone is injured | `call_for_help` card at once, without the model |

**Manager**

| You say | What happens |
|---|---|
| Best days for a blade replacement at Natenstedt | `find_best_days`: 5 days from the engine, best day marked |
| OK schedule it for sun 29 June at 8 *(follow-up)* | `draft_job` for that day (the planner picks the safe time); says if the day is outside the planned week |
| when's the earliest i can get a crane up at suderdeich → ok go with the best day | `find_best_days`, then `draft_job` on the best day |
| we need two tower inspections at leiferde before friday | `draft_job`, 2 jobs with a deadline |
| Draft two crane lifts at Suderdeich | `draft_job`, 2 jobs |
| alex's crew is off tomorrow / Crew 2 is off on Wednesday | `crew_unavailable` (lead names work) → Confirm → planned again |
| right, put the week together / Plan the week | `plan_week`: schedule summary → open the schedule |
| need a crane job done → schonwohld | Asks "Which site?", then `draft_job` |
| who's out on a turbine right now? | `crew_status` |
| 📷 photo + what should we do about this? → surderdeich | Names the likely problem, asks "Which site?" (typos are fine) → `draft_job` → Confirm |

Last Groq run: 15 of 18 right. The 3 misses came from Groq's free limit (8,000 tokens a minute); the app now waits and retries up to 3 times.

### Groq test mode (before Gemma is downloaded)

`tool/run_phone_groq.sh` asks for a Groq key (hidden) and runs the app with `--dart-define=AI_THINK=groq`. Then the thinking step runs on Groq and the mic uses Groq's Whisper (`whisper-large-v3-turbo`). Once Gemma is downloaded, everything runs on the phone again and Groq is not called. Speaking is always on the phone. The key is built into that debug app: do not share the APK. `tool/groq_agent_test.sh` runs the prompts above on the computer and prints tokens and the cost on Claude Haiku, Sonnet and Opus.

## Week planner (manager)

Plan → "Plan the week" → add jobs (or say/type them) → "Make schedule". `lib/core/week_planner.dart` places the jobs with fixed rules: blade replacement first, then major maintenance and blade repair, then crane and tower inspection; longer jobs first, then the earliest deadline; the earliest safe day and slot; a free crew with the skill (`assets/crews.csv`), 30 min travel between sites, the crew with the fewest hours. Site access is shown per day. The calendar shows 5 days from 08:00 to 17:00 UTC, one colour per crew; jobs that do not fit are listed with the reason. "Assign all" sends them to the crews' My jobs. Demo panel → "Seed week jobs" fills a demo week (24 March 2025).

## Server (Cloudflare Worker)

One free Cloudflare Worker (`deploy/worker.js`) holds everything that should not be built into the app:

| What | Where it lives | Route |
| --- | --- | --- |
| `thresholds.csv`, `sites.csv` (site name to lat/lon) | Workers KV | `GET /config` |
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
