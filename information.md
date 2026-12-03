# HackSTEM hackathon: challenge information

Everything known about the challenge, collected from the organizers' documents:

- `HackSTEM_Proposal_Organized.docx.pdf`: the challenge brief (sections 1–10).
- `HackSTEM AI Safety Workshop (1).pptx.pdf`: the workshop slides.
- `HackSTEM_Post-Workshop_Questions_and_Answers.pdf`: the organizers' answers to all teams' questions.
- `HackSTEM_challenge_details.docx` (received 2 December 2026): the official thresholds, sites,
  dates, horizons and working hours.

Facts marked **(observed)** were checked against the live API on 2 December 2026. Where the
documents disagree, the challenge details document is the newest and wins.

---

## 1. The event at a glance

| | |
|---|---|
| Event | **HackSTEM – AI Safety Innovation for Field Operations** |
| Organizer | Siemens Energy, through its *Energy4Good* program. HackSTEM connects university students with volunteer experts on real energy problems. The jury is entirely Siemens Energy staff. |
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
  "is it safe for me tomorrow?"

### Who they are (challenge details §1.1, §1.2)

- **Site Manager (Planning & Optimization)**: responsible for planning maintenance at one or
  more wind farms. Focused on resource optimization, scheduling, minimizing downtime and health
  and safety (H&S) compliance. **Main goal:** maximize productive working hours by planning the
  week ahead from the expected weather.
- **Site Technician (Operational & Safety)**: works on the turbines, often at height and exposed
  to changing weather. **Main goal:** know in advance whether working tomorrow will be safe.
  Primary concern: personal safety and task feasibility.

### Side by side

| | **Site Manager** | **Site Technician** |
|---|---|---|
| Focus | Planning, scheduling, resource optimization, H&S compliance | Personal safety and task feasibility |
| Main question | "Which days this week are suitable for field work?" | "Is it safe to work on site tomorrow?" |
| Planning horizon | **up to 5 days** (challenge details; the brief said 7) | **24 hours** |
| Key needs | early weather-risk alerts for the coming week; suitable days; less technician idle time | clear, simple safety alerts for the next working day; the main weather risks to be aware of |
| Their tasks | site access, major corrective maintenance, crane operation | blade replacement, blade delamination repair, tower/nacelle inspection |

The organizers assign each task to a role. Keep their split even where it looks odd: blade
replacement uses a crane but belongs to the **Technician**.

### The six tasks

| # | Task | Role | Priority | Required continuous window | Key risks | Key differentiator |
|---|---|---|---|---|---|---|
| 1 | Site access and work authorization | Manager | Critical | the **whole working period** | lightning, strong wind, heavy precipitation, snow/ice, extreme temperatures, poor visibility | daily decision whether technicians can enter the farm; broadest envelope, since it is a general authorization, not a specialized activity |
| 2 | Major corrective maintenance | Manager | High | **≥ 5 h** | crane instability, wind/gusts, lightning, heat/cold stress, precipitation, slippery surfaces, icing | unplanned work with heavy components, cranes, several technicians, long exposure |
| 3 | Crane operation | Manager | Medium | **≥ 4 h** | suspended-load instability, sudden load movement from gusts, lightning, poor visibility, precipitation, icing | lifting blades, gearbox, generator or nacelle; intentionally **more wind-sensitive** than major corrective maintenance |
| 4 | Blade replacement (severe damage / burnout) | Technician | Critical | **≥ 5 h** | uncontrolled blade movement, strong gusts, crane instability, lightning, precipitation, icing, reduced visibility | the **most wind-sensitive** task: a clear reason to reject a window that other tasks could still use |
| 5 | Blade delamination repair | Technician | High | **≥ 3 h** | gusts at height, lightning, precipitation, moisture on repair materials, icing, temperature-dependent curing | precision composite repair by rope access or platform; combines wind, moisture and temperature |
| 6 | Tower / nacelle inspection or troubleshooting | Technician | Medium | **≥ 2 h** | lightning, strong wind during access, ice fall, precipitation, heat/cold exposure | shortest and least restrictive; finds short opportunities when conditions are otherwise unsuitable |

### Same weather, different message

The brief lists **role-aware alerts** as an optional idea (§7): the same forecast gives each
role a different alert. Example: strong gusts are forecast for Thursday afternoon.

- **Manager:** "Thursday's crane lift won't get a 4-hour window. Move it to Friday."
  This is the scheduling consequence.
- **Technician:** "Blade repair is possible Thursday 08:00–12:00. Be down before the gusts at
  14:00." This is what to do on site.

### Who makes the final call

- The app **only recommends**. Final operational authorization stays with a **human** (Q&A).
- The documents **do not say which role** that human is. In practice it is usually the site
  manager or supervisor, and a technician can always refuse unsafe work.

### Scope

A team may **focus on one role and one scenario**, or optionally support all of them. All teams
get the same six task definitions, locations and time periods.

---

## 4. Official thresholds (challenge details §1)

All limits of a task must hold **at the same time** for the **whole** required window.

| Variable | API id | Site access | Major corrective | Crane operation | Blade replacement | Blade delamination | Tower/nacelle |
|---|---|---|---|---|---|---|---|
| Mean wind speed | `ws_100m` | ≤ 15 m/s | ≤ 12 m/s | ≤ 11 m/s | ≤ 11 m/s | ≤ 11 m/s | ≤ 15 m/s |
| Wind gusts | `wg_100m` | ≤ 20 m/s | ≤ 15 m/s | ≤ 12 m/s | ≤ 12 m/s | ≤ 12 m/s | ≤ 20 m/s |
| Lightning probability | `lpi` | < 75 % | < 25 % | < 25 % | < 25 % | < 25 % | < 75 % |
| Precipitation | `tp` | < 2 mm/h | < 1 mm/h | < 0.5 mm/h | < 0.5 mm/h | < 0.5 mm/h | < 2 mm/h |
| Ice on blades | `ia_bld1` | 0, no icing | 0, no icing | 0, no icing | 0, no icing | 0, no icing | 0, no icing |
| Temperature at 2 m, max | `t_2m` | < 32 °C | < 32 °C | < 32 °C | < 30 °C | < 30 °C | < 32 °C |
| Temperature at 2 m, min | `t_2m` | > −10 °C | > −5 °C | > −5 °C | > −5 °C | > −7 °C | > −10 °C |
| Relative humidity | `r_100m` | < 99 % | < 95 % | < 95 % | < 92 % | < 92 % | < 95 % |
| **Required window** | | working period | 5 h | 4 h | 5 h | 3 h | 2 h |

Rationale per limit, as the organizers give it:

- **Site access:** wind for general outdoor work safety; gusts for personnel exposure; lightning
  for outdoor personnel safety; precipitation for access, slip and visibility risk; ice for
  ice-fall and site-access risk; temperature for heat stress and cold exposure; humidity for fog
  and reduced visibility.
- **Major corrective maintenance:** wind for crane and lifting safety; gusts for sudden load
  instability; precipitation for visibility and surface safety; ice for ice throw and access;
  low temperature for cold exposure and dexterity; humidity for condensation and fog.
- **Crane operation:** wind for crane and suspended-load stability; gusts to prevent sudden
  load movement; precipitation for visibility and working conditions; ice for safe component
  handling; humidity for fog and visibility.
- **Blade replacement:** wind for safe blade handling and positioning; gusts to prevent
  uncontrolled blade movement; ice for safe handling and access; high temperature for
  technician heat exposure; humidity for visibility and working conditions.
- **Blade delamination repair:** wind for blade and technician stability; gusts for rope and
  platform safety; precipitation for repair quality and safety; ice for safe blade access;
  high temperature for exposure at height; humidity for adhesives and curing.
- **Tower/nacelle inspection:** wind for safe turbine access; gusts for working-at-height safety;
  precipitation for access and slip risk; ice for ice-fall risk; humidity for condensation and
  visibility.

Note: the Q&A mentioned eight variables, including a heat stress index. The official thresholds
use **seven** (`ws_100m`, `wg_100m`, `lpi`, `tp`, `ia_bld1`, `t_2m`, `r_100m`); heat stress is
covered by the `t_2m` maximum.

---

## 5. Sites, dates, horizon and working hours (challenge details §2, §3)

| # | Task | Location | Coordinates | Attempt 1 | Attempt 2 |
|---|---|---|---|---|---|
| 1 | Major corrective maintenance | Suderdeich | 54.2 °N, 8.9 °E | 2 January 2025 | 10 October 2025 |
| 2 | Crane operation | Suderdeich | 54.2 °N, 8.9 °E | 22 February 2025 | 20 December 2025 |
| 3 | Site access and authorization | Schonwohld | 54.3 °N, 10.0 °E | 10 January 2025 | 8 October 2025 |
| 4 | Blade delamination repair | Schonwohld | 54.3 °N, 10.0 °E | 16 March 2025 | 16 July 2025 |
| 5 | Blade replacement | Natenstedt | 52.8 °N, 8.5 °E | 1 April 2025 | 28 June 2025 |
| 6 | Tower/nacelle inspection | Leiferde | 52.2 °N, 10.5 °E | 9 January 2025 | 27 March 2025 |

- **Forecast dates:**
  - Tasks 1–3 (manager): from the attempt date to the attempt date **+ 5 days**.
  - Tasks 4–6 (technician): from the attempt date to the attempt date **+ 1 day**.
- **Forecast region:** lat 51.9–54.50 °N, lon 5.9–11.10 °E
  (`[54.50, 51.9, 5.9, 11.10]` = lat_max, lat_min, lon_min, lon_max).
- **Working hours:** 08:00–17:00 **UTC**, Monday to Sunday.
- **(observed)** All four sites return all seven official variables from the API.

---

## 6. Decision rules: Go / Delay / No-Go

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

**Workshop example** (blade delamination repair, Hardegsen, next 24 h; labelled
*"example thresholds, not operational"*, so superseded by section 4). All must hold for
**≥ 3 consecutive hours**: wind < 10 m/s, gusts < 12 m/s, lightning < 5 %, precipitation
< 1 mm/h, temperature > −5 °C, humidity < 95 %.

Example output from the slides:

- **Go**, "Perform the task between 08:00 and 12:00".
- Why: "Wind is acceptable in the morning, but lightning probability increases after 14:00."

The brief's version of the same example shows a *Safety status* of "Caution" together with
the recommended action and the reason.

---

## 7. The weather API (MyWeather&Energy forecast data)

### Access

- **Endpoint:** `POST https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net/api/timeseries/simulation/json`
- **No** key, token or registration. **No** rate limits. The test API **is** the event API.
- **No CORS headers**, so browsers block direct calls; a browser app needs a proxy or backend.
- The brief says data comes as JSON or CSV.

### Request body (JSON)

```json
{
  "from": 1735689600000,
  "to":   1735776000000,
  "coordinates": [{ "lat": 54.2, "lon": 8.9 }],
  "variables": ["ws_100m", "wg_100m", "lpi", "tp", "ia_bld1", "t_2m", "r_100m"]
}
```

- `from` / `to` are epoch **milliseconds**, UTC. **(observed)** Both ends are inclusive:
  09:00 → 10:00 returns 7 points.
- An empty `variables` list returns **all** variables (56 identifiers). The organizers warn that
  most of them are irrelevant.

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
- **Coverage is limited (observed):** Hardegsen (51.65 N, 9.83 E), the workshop's example site,
  returns `nearestCoordinate: null` and **no variables**. It lies outside the forecast region.
- Data covers **2025** dates.
- The response contains **no units**.

### Data facts (Q&A)

- **10-minute** resolution. Timestamps are in **UTC** (e.g. `2025-01-01T11:20:00Z`).
- A **fixed historical forecast**, not live and not updated. **Treat it as the current forecast.**
  It holds past forecasts, not observations of what actually happened.
- Horizon is up to **10 days**, but assess only the days specified for each task.
- **No missing values** are expected in the challenge datasets.
- **Lightning** is a forecast **probability**. There are no real-time strike observations.
- **Onshore only**. There are no marine variables.
- The challenge scenarios use **fixed datasets**, not a live feed.
- **Open question:** whether `tp` is the amount per 10-minute step or already a rate. The
  thresholds are in mm/**hour**, so ask the challenge owners before comparing.

### Other identifiers

Besides the seven official ones, the API returns other heights of the same quantities
(`ws_10m` … `ws_200m`, `wg_10m` … `wg_150m`, `t_50m` … `t_200m`, `r_50m` … `r_200m`,
`ia_bld2`, `ia_bld3`, `ia_cyl`) and:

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
since poor visibility and moisture appear among the key risks.

### Data rules

- Weather data **must come only from this API**. No other weather sources.
- Other external services are allowed: maps, translation, simulated SMS, and so on.
- Data may be processed, stored and cached freely, and **may be sent to external LLMs**.
- **Synthetic data is allowed** to demonstrate edge cases, but it **must be clearly labelled** as synthetic.
- The demo may use **cached** data. It does not have to call the API live.

---

## 8. Minimum functional requirements (must work LIVE in the final demo)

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

## 9. Optional advanced ideas and maturity levels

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

## 10. AI and LLM use

- The organizers provide **no** LLM access, neither for coding nor inside the app. Teams' own
  tools and models are allowed.
- Options they suggested (check current pricing, limits and data terms before relying on any):
  - **Groq**: free API access to several LLMs and an official Python library. The organizers
    called it "a good recommendation".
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
- There is a prize for **Most Innovative Use of AI** (section 12).

---

## 11. Connectivity, offline and alerts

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

## 12. Deliverables, submission, pitch and judging

**Deliver** (brief section 9):

1. a prototype: mobile app, web app, dashboard, assistant, or a hybrid,
2. a short **user journey**: who the user is, their problem, how we help,
3. a brief **technical approach**: API/data use, alert generation, use of AI,
4. a short **deployment concept**: scalability, and what it would take to make it real.

**Submission and pitch**

- Code goes in a **private GitHub repository** with **access granted to the mentors and
  challenge owners** (challenge details §3.4).
- A **live demonstration** is required.
- The **pitch is 3 minutes, in English**, in any format. It must make the idea clear and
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
**non-exclusive, royalty-free** right to use, modify and publish them. Teams can keep using and
sharing their work.
