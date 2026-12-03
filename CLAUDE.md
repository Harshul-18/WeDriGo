# CLAUDE.md — WeDriGo · HackSTEM hackathon (3 December 2026)

This file holds everything we know about the hackathon and about this app, so any
session can start working without re-reading the organizers' documents.

Compiled on 2 December 2026 from three organizer documents (not in this repo):

- `HackSTEM_Proposal_Organized.docx.pdf`: the challenge brief (10 pages, sections 1–10).
- `HackSTEM AI Safety Workshop (1).pptx.pdf`: the workshop slides.
- `HackSTEM_Post-Workshop_Questions_and_Answers.pdf`: the organizers' answers to all teams' questions.

A fourth document, `HackSTEM_challenge_details.docx` (received 2 December 2026), has the
**official thresholds** for all six tasks (variables `ws_100m`, `wg_100m`, `lpi`, `tp`, `ia_bld1`,
`t_2m`, `r_100m`), the **sites and dates** (Suderdeich, Schonwohld, Natenstedt, Leiferde, two
attempts each in 2025), the horizons (manager 5 days, technician 1 day) and working hours
(08:00–17:00 UTC, every day). All of these are now in the app: `assets/thresholds.csv` and
`assets/sites.csv` hold the official values (checked against the live API on 2 December: all
four sites return all seven variables). Where this file still describes placeholders or guessed
variable names below, the CSVs win.

API facts marked **(observed)** were checked against the live API on 2 December 2026.
Statements in the docs win over our interpretations; where we guess, we say so.

---

## 1. The event at a glance

| | |
|---|---|
| Event | **HackSTEM – AI Safety Innovation for Field Operations** |
| Organizer | Siemens Energy, through its *Energy4Good* program. HackSTEM connects university students with volunteer experts on real energy problems. Jury is entirely Siemens Energy staff. |
| Hackathon day | **3 December 2026**, one day ("work fast and stay focused"). Online connection across Spain, Denmark and Germany; the German format is confirmed by email. |
| Our team | **Team 8, Germany group**. 55 students, 12 teams, 4–5 per team. |
| Timeline | 1. Workshop + Q&A (done) → 2. Hackathon, 3 Dec 2026 → 3. Incubathon, Jan–Jun 2027 (selected teams keep building with coaching). |
| Before the event | No contact with mentors or challenge owners until the hackathon. Individual cases: inesabad@u4impact.org. |

**Who helps on the day**

- **Challenge owners**, for technical questions (API, data, tools). Their time is limited, so
  bring prepared questions.
  - Irati Boda: Scrum Master and Data Scientist
  - Irma Riadigos: Data Analysis and Simulation
  - Sergio Castillo: Meteorology Specialist and Data Scientist
- **Our assigned mentor** guides the idea and helps when stuck, but does not solve it for us.

---

## 2. The challenge

**Core question the app must answer:**

> Can I safely perform this task, at this place, at this time?

Build an **AI-powered, mobile-first field safety assistant** for wind-farm technicians that
turns weather forecasts (including lightning) into practical, role-aware safety decisions.
It is explicitly **"not another weather app"**: the focus is operational decisions, not
weather visualization.

The app should:

1. consume forecast data from the provided API,
2. interpret the weather in terms of **operational risk**,
3. adapt to the **task** and/or **user role**,
4. give **clear alerts and recommended actions**,
5. work **mobile-first** and **low-connectivity-friendly**.

The user should understand within seconds:

- what weather risks matter now,
- why they matter,
- who is affected,
- what to do,
- when conditions improve.

**Input → output** (workshop slide "Your mission"):

- **Input:** user role + location + task + planned time.
- **Output:** risk level + recommended action (**Go / Delay / No-Go**) + suitable working window + short explanation.

**Example solution workflow** (from the brief; suggested, not mandatory):

1. Ingest forecast data from the API.
2. Assess risk by role and activity: hazard detection, then threshold logic.
3. Generate AI advice: recommendation and explanation.
4. Deliver to the user: app, notification, or fallback (offline mode, cached info, simulated SMS).

---

## 3. Roles and the six tasks

The challenge has exactly **two roles**, the **Site Manager** and the **Site Technician**.
They look at the same forecast but ask different questions:

- The **manager** plans ahead and decides for the whole site.
- The **technician** does the work on the turbine and needs a quick, personal answer:
  "is it safe for me, today or tomorrow?"

### Who they are

- **Site Manager**: runs a wind farm. Plans and schedules the work, uses people and equipment
  well, and is responsible for health and safety (H&S) compliance. Decides **whether the site
  opens** and **when** the big jobs happen. Does not do the work at height.
- **Site Technician**: does the field tasks. Climbs the tower, works in the nacelle or on
  ropes at the blade, repairs and inspects. **Personally exposed** to wind, lightning, rain,
  ice and heat or cold.

The roles' focus, questions and horizons come from the brief (§2) and the workshop slides.
Where this file adds "in practice", that is general domain knowledge, not from the organizers.

### Side by side

| | **Site Manager** | **Site Technician** |
|---|---|---|
| Focus (brief) | Planning, scheduling, resource optimization, H&S compliance | Personal safety and task feasibility |
| Main question (brief) | "Which days next week are suitable for field work?" | "Will it be safe to work tomorrow?" |
| Planning horizon | up to **7 days** | **24 hours** |
| Scope | the whole site: all jobs, all people | their own task, right now or tomorrow |
| Decides | whether the site opens; **when** jobs happen and **who** does them | whether **they** can safely do **their** task |
| Needs from the app (brief) | early weather-risk alerts for the coming week; suitable days and work windows; less technician idle time and avoidable downtime | clear, simple alerts for the next working day; a direct "is site work safe?"; the main hazards and the recommended action |
| Best output | an overview: compare days, see the best day and window per task | one big Go / Delay / No-Go, a time window, what to do, all understandable in seconds |
| Typical use (in practice) | the day or week before, planning and booking cranes and crews | on site, before and during the task, often with poor or no signal |
| Their tasks (brief §) | 3.1 site access, 3.2 major corrective maintenance, 3.3 crane operation | 3.4 blade replacement, 3.5 blade delamination repair, 3.6 tower/nacelle inspection |

### The six tasks

The organizers assign each task to a role. Keep their split even where it looks odd: blade
replacement uses a crane but belongs to the **Technician**.

| Brief § | Task | Role | Priority | Required continuous window | Key risks | What makes it distinct |
|---|---|---|---|---|---|---|
| 3.1 | Site access and work authorization | Manager | Critical | the **whole working period** | lightning, strong wind, heavy precipitation, snow/ice, extreme temperatures, poor visibility | daily go/no-go for entering the farm; broadest envelope |
| 3.2 | Major corrective maintenance | Manager | High | **≥ 5 h** | crane instability, wind/gusts, lightning, heat/cold stress, precipitation, slippery surfaces, icing | heavy components, cranes, several technicians, long exposure |
| 3.3 | Crane operation | Manager | Medium | **≥ 4 h** | suspended-load instability, gusts, lightning, poor visibility, precipitation, icing | more wind-sensitive than general maintenance |
| 3.4 | Blade replacement (severe damage / burnout) | Technician | Critical | **≥ 5 h** | uncontrolled blade movement, strong gusts, crane instability, lightning, precipitation, icing, reduced visibility | **most wind-sensitive** task |
| 3.5 | Blade delamination repair | Technician | High | **≥ 3 h** | gusts at height, lightning, precipitation, moisture, icing, temperature-dependent curing | combines wind, moisture and temperature |
| 3.6 | Tower / nacelle inspection or troubleshooting | Technician | Medium | **≥ 2 h** | lightning, strong wind during access, ice fall, precipitation, heat/cold exposure | shortest, least restrictive |

### Same weather, different message

The challenge lists **role-aware alerts** as an optional idea (§7): the same forecast gives each
role a different alert. Example: strong gusts are forecast for Thursday afternoon.

- **Manager:** "Thursday's crane lift won't get a 4-hour window. Move it to Friday."
  This is the scheduling consequence.
- **Technician:** "Blade repair is possible Thursday 08:00–12:00. Be down before the gusts at
  14:00." This is what to do on site.

### Who makes the final call

- The app **only recommends**. The organizers say final operational authorization stays with
  a **human** (§4).
- The documents **do not say which role** that human is. In practice it is usually the site
  manager or supervisor, and a technician can always refuse unsafe work.
- WeDriGo's SMS alerts reflect this:
  - the technician's alert ends with "Supervisor confirms."
  - the manager's alert ends with "Confirm with the technician."

### Scope

A team may **focus on one role and one scenario**, or optionally support all of them. All teams
get the same six task definitions, locations and time periods on the day.

### How WeDriGo implements the two roles

State as of commit `c23e68c` (2 December 2026). For setup and demo people, see §17.

- **One role per phone.** The role is chosen once in setup; only Settings → Debug switches it.
- **Select or Describe.** A switch at the top of the Plan tab shows either the pickers or the
  Describe view. Describe is a **mock** of voice/text input: a text field, a mic button that
  writes an example sentence, "We understood" and **Use these details**, which fills the shared
  `PlanForm` and goes back to Select. Parsed by `RuleFormFiller` (`lib/ai/interfaces.dart`).
- **Which tasks belong to which role** comes from the `role` column of `assets/thresholds.csv`.
  - A **manager** can check **every** task, in one list (site tasks first): the manager plans
    and assigns all work on the site, including the technician tasks.
  - A **technician** sees only technician tasks, or all tasks if the CSV has none for technicians.

| | **Site Manager** | **Site Technician** |
|---|---|---|
| Setup text | "I plan the week and assign jobs to technicians." | "I work on the turbines and check if a task is safe." |
| Setup step 2 | picks **their site** | picks **their site manager** ("They get your alerts and assign your jobs.") |
| Plan tab form | **one task list with all six tasks**, site, **From** day. Fixed 5-day horizon and 08:00–17:00 UTC working hours (challenge details §1.1, §3.3) | task list with the 3 technician tasks, site, **Start** (day + time) |
| Answer (checked automatically on every change) | a card with one verdict per day for 5 days; the status sheet shows **Best day** and **Assign this day**. Tap a day for its detail screen. Site access has to hold for the whole working hours, so each day is Go or No-Go only. | reason rows; the status sheet shows the verdict and, on a Delay, **Start at HH:MM** |
| Other tabs | **Schedule**: the next 7 days, one row per technician, jobs as task-coloured blocks with a weather dot; pick a task for a weather row (fits / tight / does not fit) and a day for the reasons. **Technicians**: On site now / Planned / Checked out | **My jobs**: New from your manager / Upcoming / Done |
| Undo | an Undo snackbar after assigning; **Unassign** on the status card, the day detail and the Schedule day | – |
| ⋮ menu | **People**: all site managers and technicians, today's state and coming jobs | same |
| During the work | sees each technician's status: OK, climbing down, no reply, overdue, done | Active task screen: "be down by" time, climb-down alarm, "OK, climbing down", "I'm down safely", SMS fallback when there is no data signal |
| SMS alert wording (`alertText`) | the scheduling consequence: "slot … holds", "Reschedule to …", "Reassign the job." | what to do on site: "work 08:00–12:00, climb down by …", "do not start …" |

Code pointers:

- `Role` enum: `lib/core/rules.dart`
- Tabs per role: `lib/ui/screens/root_screen.dart`
- Shared Plan layout (top bar, Select/Describe switch, task list, status sheet, auto-check): `lib/ui/screens/plan_parts.dart`
- Plan screens: `technician_plan_screen.dart`, `manager_plan_screen.dart`; `plan_screen.dart` picks one by role
- One form object for both roles and both input modes: `PlanForm` (`AppState.form`)
- Task lists: `AppState.siteTasks` and `AppState.technicianTasks` in `lib/state/app_state.dart`
- Alert wording: `alertText` in `lib/core/explain.dart`
- Manager-only screens: `manager_plan_screen.dart`, `schedule_screen.dart`, `technicians_screen.dart`, `assign_sheet.dart`
- People overview: `people_screen.dart`; task colours and codes: `lib/ui/widgets/task_style.dart`
- Technician-only screens: `my_jobs_screen.dart`, `active_task_screen.dart`

---

## 4. Decision rules: how the organizers define Go / Delay / No-Go

The organizers' suggested meaning (Q&A section 3):

- **GO**: all of the task's weather criteria are met **throughout the required continuous window**.
  Final operational authorization stays with a **human**; the app only recommends.
- **DELAY**: the planned window is unsuitable, but a suitable window exists **later** in the evaluated period.
- **NO-GO**: no suitable window anywhere in the evaluated period.

Telling DELAY apart from NO-GO correctly is explicitly called important.

Rules for windows:

- **All** relevant variables must meet their thresholds **at the same time**, for the **whole** window.
- The window must be **continuous**. It cannot be split into separate intervals.
- No extra rules are needed: no mandatory waiting periods, no start-time restrictions, and no
  modelling of individual steps that cannot be interrupted (such as resin application).
- The thresholds already cover **both worker safety and repair quality**, such as curing conditions.
- Thresholds arrive **on the hackathon day as a CSV file**, for all six tasks.

**Example thresholds** (workshop slide: blade delamination repair, Hardegsen, next 24 h;
labelled *"example thresholds, not operational"*). All must hold for **≥ 3 consecutive hours**:

| Variable | Threshold |
|---|---|
| Mean wind speed | < 10 m/s |
| Wind gusts | < 12 m/s |
| Lightning probability | < 5 % |
| Precipitation | < 1 mm/hour |
| Temperature at 2 m | > −5 °C |
| Relative humidity | < 95 % |

Example output from the slides:

- **Go**, "Perform the task between 08:00 and 12:00".
- Why: "Wind is acceptable in the morning, but lightning probability increases after 14:00."

The brief's version of the same example shows a *Safety status* of "Caution" together with
the recommended action and the reason.

**On the hackathon day the organizers will give us:**

- the variable identifiers and what each one means,
- the units,
- the threshold CSV,
- the locations,
- the evaluation periods.

---

## 5. The weather API (MyWeather&Energy forecast data)

### Access

- **Endpoint:** `POST https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net/api/timeseries/simulation/json`
- **No** key, token or registration. **No** rate limits. The test API **is** the event API.
- **No CORS headers**, so browsers block direct calls. See section 12 for how the app handles this.
- The brief says data comes as JSON or CSV. We use the `/json` endpoint above.

### Request body (JSON)

```json
{
  "from": 1735689600000,
  "to":   1735776000000,
  "coordinates": [{ "lat": 52.27, "lon": 8.444 }],
  "variables": ["ws_100m", "wg_100m", "lpi", "tp", "t_2m", "r_50m"]
}
```

- `from` / `to` are epoch **milliseconds**, UTC. **(observed)** Both ends are inclusive:
  09:00 → 10:00 returns 7 points.
- An empty `variables` list returns **all** variables. The organizers warn that most of them
  are irrelevant.

### Response shape (observed)

```json
{ "from": ..., "to": ...,
  "data": [ { "coordinate": {"lat":..,"lon":..},
              "nearestCoordinate": {"lat":..,"lon":..},
              "variables": [ { "name": "t_2m",
                               "series": [ {"date": "2025-01-01T09:00:00Z", "value": 4.1}, ... ] } ] } ] }
```

- Requests snap to the nearest grid point. For example, 52.27 / 8.444 resolves to
  52.2625 / 8.4138.
- **Coverage is limited (observed):** **Hardegsen (51.65 N, 9.83 E)**, the workshop's example
  site, currently returns `nearestCoordinate: null` and **no variables**.
  52.27 / 8.444 (the brief's Python example) works. **Check every new site** before demoing.
- Sandbox data covers **2025** dates.
- The response contains **no units**. Units come with the variable list on the day.

### Data facts (Q&A)

- **10-minute** resolution. Timestamps are in **UTC** (e.g. `2025-01-01T11:20:00Z`).
- A **fixed historical forecast**, not live and not updated. **Treat it as the current forecast.**
  It holds past forecasts, not observations of what actually happened.
- Horizon is up to **10 days**, but assess only the days specified for each task.
- **No missing values** are expected in the challenge datasets.
- **Lightning** is a forecast **probability**. There are no real-time strike observations.
- **Onshore only**. There are no marine variables.
- The challenge scenarios use **fixed datasets**, not a live feed.

### Variables relevant to the challenge

The Q&A names eight variables; the official identifiers come on the day. The mapping below
is **our guess** from the identifiers the API returns. Confirm it with the challenge owners.

| Challenge variable | Unit (Q&A) | Likely API identifier(s) | Notes |
|---|---|---|---|
| Wind speed | m/s | `ws_10m`, `ws_50m`, `ws_100m`, `ws_150m`, `ws_200m` | The app uses `ws_100m` (around hub height). Which height counts is not confirmed. |
| Wind gusts | m/s | `wg_10m`, `wg_50m`, `wg_100m`, `wg_150m` | The app uses `wg_100m`. |
| Temperature at 2 m | °C | `t_2m` | Also `t_50m` … `t_200m`. |
| Relative humidity | % | `r_50m`, `r_100m`, `r_150m`, `r_200m` | **No `r_2m`** in the list. The app uses `r_50m`. |
| Precipitation | mm | `tp` | **Unclear whether this is per 10 min or a rate.** The threshold is in mm/**hour**, so confirm before comparing. |
| Ice on blades | kg/m² | probably `ia_bld1`, `ia_bld2`, `ia_bld3` (maybe `ia_cyl`) | **Not used by the app yet.** |
| Heat stress index | °C | **not found** among the 56 identifiers | Ask on the day. It may be added or may need computing. |
| Lightning probability | % | probably `lpi` | Confirm it really is a % probability. |

The other identifiers in the full list are:

- `wd_*`: wind direction
- `sf`: probably snowfall
- `sp`: surface pressure
- `vis`: visibility
- `d_2m`: dew point
- `sl`
- `den_*`: air density
- `ic_*`, `lwc_*`, `mvd_*`: icing physics
- `*dswrf`: radiation

The organizers say these are not needed. `vis` and `d_2m` could still help explanations,
since poor visibility and moisture appear among the key risks. Thresholds, though, come only
from the official CSV.

### Data rules

- Weather data **must come only from this API**. No other weather sources.
- Other external services are allowed: maps, translation, simulated SMS, and so on.
- Data may be processed, stored and cached freely, and **may be sent to external LLMs**.
- **Synthetic data is allowed** to demonstrate edge cases, but it **must be clearly labelled** as synthetic.
- The demo may use **cached** data. It does not have to call the API live.

---

## 6. Minimum functional requirements (must work LIVE in the final demo)

From brief section 5. The Q&A repeats several times that these must run during the demonstration.

1. **Risk intelligence**
   - Connect to the API and consume forecast data.
   - Identify the hazards relevant to the selected activity.
   - Combine variables into one operational risk view.
2. **AI-powered decision support**
   - Turn the data into a **simple risk level**.
   - Give a **concise recommendation**.
   - **Explain it in plain language.**
3. **Mobile-first UX**
   - Designed for a phone.
   - Understandable **within seconds**.
   - Built for field staff, not weather experts.
4. **Alerting concept**
   - Show how alerts reach the user: app notification, fallback logic, or simulated SMS/broadcast.
   - A real telecom integration is **not** required; simulating it is fine.
5. **Cost and scalability**
   - Explain how the solution could be deployed cost-effectively at scale.

What the Q&A says about expectations:

- A **partially functional prototype** is expected, covering the basic workflow: forecast
  data → task risk assessment → clear recommendation.
- A **clickable mock-up alone is not enough**. A UX/architecture-only prototype is not enough either.
- **A simpler prototype that meets the minimum beats a more ambitious concept that does not.**
- Optional features may be **simulated or just explained** in the pitch.

---

## 7. Optional advanced ideas and maturity levels

Optional features (they strengthen the proposal):

- **Role-aware alerts**: the same weather produces different alerts for technician and manager.
- **Activity-aware recommendations**: risk logic changes per task.
- **Scenario simulator / what-if questions**, for example:
  - "Can I move this task from Tuesday to Wednesday?"
  - "Can one technician safely do two tasks at the same site tomorrow?"
  - "What is the earliest window for this activity?"
- **Offline / low-connectivity mode**: cached data, a degraded mode, fallback alerts.

Suggested maturity levels:

1. **Weather Hazard Monitor**: visualization, simple thresholds and alerts.
2. **Role / Activity-Aware Assistant**: per-role and per-task thresholds, tailored recommendations.
3. **AI Decision Support**: natural-language explanations, best work windows, summaries, what-if.
4. **Resilient / Offline Alerting**: cached mode, fallback communication, simulated SMS/broadcast/emergency logic.

---

## 8. AI and LLM use

- The organizers provide **no** LLM access, neither for coding nor inside the app. Our own tools
  and models are allowed.
- Options they suggested (check current pricing, limits and data terms before relying on any):
  - **Groq**: free API access to several LLMs and an official Python library. The organizers
    called it "a good recommendation". **This app uses Groq.**
  - **Google Agent Development Kit (ADK)** with the Gemini API. The free tier includes
    **Gemini 3.5 Flash**; you need your own key, and limits apply.
  - **Ollama**: local open models, no key needed, if the laptop has enough resources.
- **No restrictions** on sending weather data, coordinates or operational context to external
  LLMs. Hosted and local models are both acceptable.
- On the AI contribution, the organizers called **"deterministic safety engine + LLM for
  explanations, natural-language questions and what-if rescheduling" a welcome approach**.
  No approach is mandatory.
- The workshop wrap-up says AI should go **beyond checking thresholds**: use context to explain
  risks and recommend suitable actions. What-if rescheduling is the suggested optional extra.
- There is a prize for **Most Innovative Use of AI** (section 10).

---

## 9. Connectivity, offline and alerts

- Technicians use **mobile devices** on site. Connectivity can be slow, unreliable or absent.
  **Do not assume** mobile data, SMS or calls will always work.
- "Low connectivity" covers both slow/unreliable links and fully offline sites.
- **Offline mode is optional**, not mandatory, but it is encouraged as an extra. Cached forecasts
  with **clear freshness warnings** are an acceptable way to handle it.
- Hosting of the AI assistant is not prescribed (cloud or something connectivity-tolerant).
- Alerts must be **shown** reaching the user, but may be **simulated**.
- For the cost criterion, explain how fallback channels scale. For example, paid SMS costs grow
  with the number of technicians.

---

## 10. Deliverables, submission, pitch and judging

**Deliver** (brief section 9):

1. a prototype: mobile app, web app, dashboard, assistant, or a hybrid,
2. a short **user journey**: who the user is, their problem, how we help,
3. a brief **technical approach**: API/data use, alert generation, use of AI,
4. a short **deployment concept**: scalability, and what it would take to make it real.

**Submission and pitch**

- Code goes in a **private GitHub repository** with **access granted to the organizers**.
  The current remote is `github.com/Harshul-18/WeDriGo`: make sure it is private and shared
  with them.
- A **live demonstration** is required.
- The **pitch is 3 minutes, in English**, in any format we like. It must make the idea clear and
  contain everything needed to develop it further.
- **The app must be in English.** Multilingual support is an optional plus; the UX criterion
  mentions "several languages".
- Preparing in advance is allowed and recommended: API client, app template, prompts, designs,
  slide template, open-source libraries. Not all code has to be written on 3 December.

**Jury criteria.** All six carry **equal weight**. *Cost and scalability* breaks ties between
close teams, and the slide calls it a "key criterion".

| Criterion | What they look for |
|---|---|
| Innovation and creativity | Original, scalable ideas beyond standard safety tools |
| Technical feasibility | Reusable AI integrating weather APIs, geolocation and messaging; **MVP achievable within 4 months** |
| Cost and scalability | Minimal recurring cost to reach **thousands of technicians worldwide** (ignore the weather API's cost) |
| User experience | Simple, clear alerts that work offline, with low connectivity, and in several languages |
| Safety and business impact | Accurate real-time alerts and practical guidance that reduce exposure to severe weather |
| Pitch and vision | A clear, persuasive pitch of the approach, impact and future of the MVP |

**Prizes** (a team can win **at most one**):

- **€3,000**: Best Project Overall
- **€1,500**: Greatest Security Impact
- **€1,500**: Most Innovative Use of AI

**Incubathon:** ideas are selected **on the hackathon day**, and **four projects** continue
from January to June 2027, as an independent project or a bachelor's/master's thesis. Credits
depend on the format and the university.

**Ownership:** code and idea **belong to the students**. Siemens Energy gets a
**non-exclusive, royalty-free** right to use, modify and publish them. We can keep using and
sharing our work.

---

## 11. Our app: WeDriGo ("Weather Driven Go")

A Flutter app (Flutter stable, Dart `^3.14`, state management with `provider`). It turns the
organizers' forecast into **Go / Delay / No-Go** for a task, serves both roles (§3), and keeps
working offline. This section describes commit `c23e68c`.

| Path | Contents |
|---|---|
| `lib/core/` | Logic, no UI. `weather.dart`: API client, offline copies, computed `tp_1h`, `rh_2m`, `heat_index`. `rules.dart`: roles, sites, task limits from the CSVs. `engine.dart`: windows and verdicts. `explain.dart`: rule-based texts and SMS. `format.dart`: site-local times. |
| `lib/ai/` | Groq features: explanations in several languages, questions, filling the form from a sentence. **Not used by the screens yet** (see §13). |
| `lib/data/` | Kept on the phone: profile, jobs, check-ins, alerts and simulated SMS (`control_room.dart`), climb-down alarm, decision log, demo clock, demo people, server settings. |
| `lib/state/app_state.dart` | App state: the forms and running checks. |
| `lib/ui/` | Screens and widgets. |
| `assets/` | `thresholds.csv` (limits per task; placeholders except blade delamination), `task_settings.csv` (§17), `sites.csv`, `demo_forecast.json` (bundled offline copy), `fake_forecast.json` (§16). |
| `deploy/` | Optional Cloudflare Worker (§17). |
| `test/` | Unit and widget tests. `live_api_test.dart` runs only with `--dart-define=LIVE_API=true`; `groq_live_test.dart` needs a Groq key. |

**Verdict** (`lib/core/engine.dart`):

- **Organizers' rule:**
  - **Go**: all limits hold for the required time from the planned start.
  - **Delay**: a window like that starts later in the period.
  - **No-Go**: otherwise.
- **WeDriGo can only make it stricter.** Extra checks: gusts at crane hook height, a cap on
  rope-suspension time, the time needed to get down, and tighter wind limits further ahead in
  the manager's week (×0.9 on days 2–3, ×0.8 on days 4–7). The organizers' verdict is kept
  alongside.
- **For information only, never changes the verdict:**
  - **amber** when a value is within 10 % of a limit,
  - a **yellow warning** when a limit breaks within 4 h before or after the slot.

**Forecast source:** the live API, then a saved copy when offline, then the bundled demo copy.
Each result shows which one it used and how old it is. Times are shown in the site's local time.

---

## 12. Running, testing and environment notes

```bash
flutter pub get
flutter test            # engine + widget tests
flutter analyze
```

**Web (works on the Chromebook):**

```bash
flutter run -d web-server
```

- Open **http://localhost:8080** in the normal ChromeOS Chrome.
- This machine is a **Chromebook Linux container**: `flutter run -d chrome` fails with
  "No supported devices found" because Chrome lives on the ChromeOS side.
- If the page doesn't load, add port 8080 under ChromeOS Settings → Developers → Linux →
  Port forwarding.
- The `/api/` proxy exists **only in the Flutter dev server**. A `flutter build web` build on
  static hosting has no proxy, so a hosted web demo needs its own proxy or backend.
- The README's paragraph saying **Check** "can fail in the browser" predates the proxy and is outdated.

**Other targets**

- `flutter run -d linux`: desktop build that calls the API directly, with no CORS issue.
- Android/iOS: see `README.md`.

**Groq explanation**

```bash
flutter run -d web-server --dart-define=GROQ_API_KEY=<key>
```

- **Never commit the key.**
- In a web build the key ends up in the JavaScript bundle, so use it only for local demos.
- Groq calls from the browser are untested; they may hit CORS like the weather API did.

---

## 13. Open gaps (candidate to-dos)

As of commit `c23e68c`. Most gaps from the first version of this file are fixed.

1. **The screens don't use the AI yet.** The Groq code in `lib/ai/` is ready, but the "Why"
   text and the describe sheet use the rule-based versions in `lib/ai/interfaces.dart`. The
   rule-based text already explains in plain language, but the AI criterion and prize need
   the AI version visible in the demo.
2. **Official limits are in** (see the top of this file). Still open: whether `tp` is per
   10 min or already a rate. The app compares the hourly sum `tp_1h` with the mm/h limits,
   which is stricter if `tp` is a rate. Ask the challenge owners.
3. **The crane hook-gust check** (WeDriGo's own, `task_settings.csv`) now scales from
   `ws_100m` (`hookGustFactorFrom100m`). It is much stricter than the official crane limits.
4. **Phones don't share data.** A manager's assignment only reaches a technician on the same
   phone (§17).
5. Small items:
   - The README's CORS paragraph is outdated.
   - `material_ui` is in `pubspec.yaml` but unused.

---

## 14. Hackathon-day checklist

1. Get the **variable identifiers, meanings and units**.
   - Use their names in `assets/thresholds.csv`.
   - If the organizers provide heat index or hourly precipitation themselves, use those
     instead of the phone-computed ones in `lib/core/weather.dart`.
2. Get the **threshold CSV** and put it into `assets/thresholds.csv`, replacing our
   placeholders. The parser is in `lib/core/rules.dart`.
3. Get the **locations and evaluation periods**. Add them to `assets/sites.csv` (keep the fake
   row, §16) and confirm the API returns data for each one (`nearestCoordinate` not null).
4. Agree on our **focus**: one role and scenario done well beats all six done badly.
5. Make sure the minimum requirements **run live**: API → risk → recommendation →
   plain-language explanation → simulated alert. Keep a **cached or labelled-synthetic
   fallback** in case the venue network fails.
6. Prepare the **3-minute English pitch**:
   - user journey,
   - technical approach (data, risk logic, AI),
   - deployment and cost concept (thousands of technicians, low recurring cost, offline fallback costs),
   - future MVP within 4 months.
7. Push to the **private GitHub repo** and give the organizers access.

---

## 15. Conventions for working in this repo

- **The safety decision is deterministic** and lives in `lib/core/engine.dart`. An LLM may explain,
  summarise or answer what-if questions about it, but must **never change the decision, the
  times or the hazards**. This matches the Groq system prompt and the organizers' "human keeps
  final authorization" framing.
- **Weather data comes only from the organizer API.** Any synthetic or test data must be
  visibly labelled as synthetic in the UI.
- **All user-facing text is in English.**
- Store times in **UTC** internally. Convert only for display.
- **Never commit API keys.** Pass them with `--dart-define`.
- Run `flutter test` and `flutter analyze` after changes to the engine or rules. Add a test for
  each new decision rule (Go, Delay, No-Go and edge cases).
- When the official thresholds, variables or sites arrive, update this file (§4, §5, §11).

---

## 16. Fake test site (synthetic data for UI checks)

Added on 2 December 2026, to check how the screens look (Go, amber, Delay, No-Go, yellow
warning, suggestions) without the API and without hunting for the right real day.

- **Site:** `fake_test_site`, shown as **FAKE test site (synthetic data)**, at 0° N 0° E.
  **Not a real place.** It is the last row of `assets/sites.csv`.
- **Data:** `assets/fake_forecast.json`. Synthetic 10-minute steps for 1–19 February 2026
  (UTC), with the official variables (`ws_100m`, `wg_100m`, `t_2m`, `d_2m`, `r_100m`, `tp`,
  `lpi`, `ia_bld1`). The table below was made with the old placeholder limits; with the
  official ones the days still show Go, amber, Delay and No-Go, but some verdicts moved
  (e.g. Mon 9 is now No-Go for every task: ice on the blades).
- **Generator:** `tool/make_fake_forecast.dart`. Change the day scenarios in `_scenarios`, then
  run `dart run tool/make_fake_forecast.dart`.
- **Never sent to the API.** The file sets `"synthetic": true`. For that site, `loadForecast`
  (`lib/core/weather.dart`) returns the file's data and makes no network call.
- **Labelled on screen** as "FAKE test data (synthetic), not a real forecast." under results,
  and "FAKE test data" as the source of check-ins (§15: synthetic data must be labelled).
- **Demo clock:** picking the site moves it to **Mon 2 Feb 2026 06:10**. The day pickers offer
  Mon 2 to Mon 9 February.

**How to use:** Plan → site → **FAKE test site (synthetic data)** → pick a day → **Check**.

What each day shows for the default task, **blade delamination repair at 08:00** (checked by
running the app's own check on 2 December 2026):

| Day | Fake weather | Result |
|---|---|---|
| Mon 2 Feb (demo "today") | calm | Go |
| Tue 3 Feb (default "tomorrow") | calm | Go, all green |
| Wed 4 Feb | gusts 10–11.6 m/s all day | Go, amber (close to the 12 m/s gust limit) |
| Thu 5 Feb | strong wind until about 11:00 | Delay 10:40–13:40, yellow warning, suggests Sat 7 Feb 10:00 |
| Fri 6 Feb | storm with rain, all day | No-Go, yellow warning, suggests Sat 7 Feb 10:00 |
| Sat 7 Feb | storm ends 08:30, rain until 09:30 | Delay 10:00–13:00, yellow warning, suggests Sun 8 Feb 00:00 |
| Sun 8 Feb | dry morning, thunderstorm 13:30–15:00 | Go with a yellow warning, suggests Tue 10 Feb 09:50 |
| Mon 9 Feb | frost (−8 °C) and ice on the blades | No-Go, yellow warning, suggests Tue 10 Feb 09:50 |

Tue 10 to Thu 19 February are calm after a thaw at about 10:00 on Tue 10. Only the
yellow-warning search reaches them.

Other tasks, at 08:00:

- **Blade replacement** (stricter wind and ice limits): Wed 4 is a No-Go.
- **Tower/nacelle inspection:** Mon 9 is now a No-Go (official ice limit).
- **Manager, Find best days, site access** (07:00–17:00, from Tue 3 Feb): Go, Go, No-Go, No-Go,
  No-Go, No-Go, Go. The best day is Tue 3 Feb.
- **Manager, Find best days, crane operation:** Go, Go, Delay, No-Go, Delay, Go, No-Go.

Notes:

- **Every Delay and No-Go here also has a yellow warning.** The warning window
  (4 h before the start to 4 h after the end) includes the planned slot itself.
- **Sat 7's suggestion is at midnight**, because the 7-day search does not avoid night hours.
- **A suggested slot can get its own yellow warning** when the bad weather ends just before it.
  The last two notes are open questions about the yellow-warning rule (merged from `dev` on
  2 December).
- **Replacing `assets/sites.csv`** with the organizers' file on 3 December drops the fake row. Add
  it back to keep the fake site.
- **With `--dart-define=WEDRIGO_SERVER=...`** the app uses the server's `sites.csv`, so the fake
  site only appears if its row is uploaded too.
- **Take the row out of `assets/sites.csv` before the final demo** if the fake site should not
  show in the site picker.

### Until the hackathon starts: API off, fake site only

- **The weather API is off by default** (`useWeatherApi` in `lib/core/weather.dart`). The app
  then offers only sites with synthetic data (the fake test site) and never makes a network call
  for forecasts. **On 3 December turn it on** with `--dart-define=WEDRIGO_USE_API=true`
  (or change the default).
- **Technician "Why" text** comes from `reasonEndpoint` (`lib/ai/reason_endpoint.dart`), never from
  user input. By default it is generated on the phone (`templateExplanation`). Set
  `--dart-define=WEDRIGO_REASON_URL=https://…` to have a server write it: the app POSTs
  `{"facts": assessmentFacts(...)}` and expects `{"reason": "..."}`. A reply that changes the
  decision or uses times not in the facts is ignored and the local text is shown.

---

## 17. Setup, roles and people (changed 2 December 2026)

- **Setup** (`lib/ui/screens/setup_screen.dart`): step 1 asks for name, phone and role, with
  test values filled in (after **Restart setup**, the previous answers). In step 2 a
  **technician** picks their site manager, and a **manager** picks their site. Old profiles
  (with a crew) run the setup again.
- **Time to get down belongs to the task**, not the person: `get_down_minutes` in
  `assets/task_settings.csv` (placeholders: 15–30 min, 20 if empty), read as `TaskRule.getDown`.
  It sets the climb-down alarm only.
- **One role per person.** The Plan screen has no role toggle any more. Only
  **Settings → Debug** switches role or restarts the setup (`AppState.switchRole`,
  `AppState.restartSetup`).
- **No crews.** The challenge never mentions crews, so jobs (`AssignedJob.assignee`) and
  check-ins (`CheckIn.technician`) belong to **one person, by name**. The manager's tab is
  **Technicians**. The fields use neutral names so a group could be added back as another
  kind of assignee.
- **People are made up.** `lib/data/people.dart` has three demo site managers (Lea Hoffmann's
  site is the fake test site) and three demo technicians. There is no user database.
- **Backend.** The only server is the optional Cloudflare Worker in `deploy/` (settings CSVs,
  weather endpoint, Groq key). It is used only with `--dart-define=WEDRIGO_SERVER=...`.
  Profiles, jobs, check-ins, alerts and the decision log stay on each phone
  (`shared_preferences`), so a manager's phone and a technician's phone do not share anything
  yet. To test assign → My jobs, assign the job to yourself (listed as "This phone, for
  testing"), then switch role in Settings.
