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
