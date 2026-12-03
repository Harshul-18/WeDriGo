# Changes overview

## What changed

- Reworded the yellow task-result warning in plain language, without technical threshold wording.
- Updated manager job assignment to allow selecting multiple technicians and require at least two for a new job.
- Added team assignment handling so schedule changes apply to active teammates together.
- Made the technician's main Plan check require a matching paired assignment before starting. The Start button stays visible but grey and explains that another technician is needed; an unpaired, safe task can still be saved to My jobs with “Start later”.
- Kept technician removal available: a two-person team is removed together, while larger teams can be reduced one member at a time.
- Added a prompt for technicians viewing a one-person job; they cannot start it until a partner is assigned. The warning clears when a second technician joins.
- Replaced the manager's pairing popup with an inline notice above the Plan form, using the same style and placement as technician week requests. Its action opens the existing add-technician flow, and the notice clears when the team is complete.
- Updated demo assignments, related assignment guidance, and focused manager/schedule/week-request safety tests.
- Assign sheet: a team summary at the top shows the picked technicians as removable chips, a "2 / 2+" counter and "Pick 1 more" / "Team of N ready". Rows are checkboxes that screen readers announce, and only the list scrolls, so the summary and the button stay in view. The minimum team size is `AppState.minTeamSize` (2); larger teams are still allowed.
- The day result has one Unassign button for everyone on that task and day. One person or one pair is removed in one tap. Anything more ("Unassign technicians…") opens a bottom sheet listing each person with their time and partner, where the manager ticks who leaves. Nobody with a partner may be left alone (`AppState.unassignProblem`, `unassignJobs`).
- Older jobs without a team id that share site, task and time now count as one team (`AppState.teamKeyOf`), so they no longer show as "needs a second technician". The list at the top of Schedule shows each team once.
- Schedule grid: selecting a day no longer shrinks its cells (the border is drawn on top), so "MC" stays on one line and two jobs fit in a cell.
- The Plan notice card is now a shared widget, `NoticeCard` (`lib/ui/widgets/notice_card.dart`). Schedule uses it for the "needs a second technician" boxes, so both tabs look the same: white with a black border, a people icon and a black button.
- The technician's "Second technician needed" card and the My jobs dialog are blue with a people icon (`AppColors.staffing`), so they never look like the yellow weather warning. The manager's notice cards are black.
- Settings (avatar) → Supervisor: technicians can add or edit the supervisor's phone number. **Call supervisor** there and on the active task opens the phone app with the number filled in (`tel:` link).
- My jobs: **Add all jobs to calendar** saves every new and upcoming job in one .ics file (`buildIcsCalendar`), with site, coordinates and teammates.
- Task window (result screen, technician): **Add to calendar** at the very end of the page (seen only after scrolling down) saves that work slot.
- Removed the white explanation card under the Go/Delay/No-Go banner.
- Weather that turns soon after the work ends (within 4 h) is now part of the yellow warning box, for the technician too, in plain words without numbers, e.g. "The wind gusts get stronger soon after the work ends. Finish on time." (`afterWorkText` in `lib/core/explain.dart`).
- Merged GitHub's surrounding-aware forecast (weather near the site in the yellow box). Kept both features; nearby weather is written in plain words without values or distances, e.g. "Strong wind gusts west of the site may reach it around Thu 5 Feb 14:20." (`plainRegionWarning`).
- Faster Check: nearby weather is sampled about every 10 km (at most 5 MB per area) and the suggested start uses the site's own forecast. Settings -> Forecast -> "Detailed nearby weather (slow)" brings back the full 3 km grid.
- The whole app is translated into German, Spanish and Danish (`lib/l10n/`). The ⋮ menu → Language and the first setup step switch the language; saved jobs stay in English and are translated when shown.

## Main areas to review

- `lib/data/repositories.dart` — stores team identity with assignments and supports older individual assignments.
- `lib/state/app_state.dart` — assignment, pairing, main Check/start, schedule-move, and safety rules.
- `lib/ui/screens/assign_sheet.dart` — multi-technician selection and adding a partner.
- `lib/ui/screens/my_jobs_screen.dart`, `result_screen.dart`, `root_screen.dart`, `manager_plan_screen.dart`, and `schedule_screen.dart` — technician warnings, inline manager notice, start protection, schedule and removal behavior.
- `test/pairing_safety_test.dart`, `test/technician_plan_test.dart`, and the manager/schedule/week-request tests — coverage for team assignment and safety behavior.
- `README.md` — assignment guidance.

## Validation and notes

- Targeted Flutter tests passed: manager plan, manager moves, schedule, week request, and pairing safety.
- `flutter analyze` completed with existing informational deprecation/style findings; it reported no compile errors.
- The app is available at `http://localhost:8080/` for review.
- Manager notices are in-app in the current local/demo app; they are not cross-device push notifications.
