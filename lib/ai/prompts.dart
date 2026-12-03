// Every prompt, spoken sentence and keyword list of the on-device assistant,
// in one place so other languages (German, Spanish, Danish) can be added.
//
// Ground rules:
// - The model never decides safety and only ever returns JSON.
// - Every spoken sentence is a fixed template filled with engine values.

/// The assistant's language. Only English exists for now.
const String aiLanguage = 'en';

// ----------------------------------------------------------- Spoken templates

/// Spoken after any start: "Task started. Be down by 11:00 UTC. Say cancel to undo."
String sayTaskStarted(String downBy) => 'Task started. Be down by $downBy. Say cancel to undo.';

const String sayTaskCancelled = 'Task cancelled.';

/// The climb-down alert, plus an optional reason from the engine for a
/// forecast change, e.g. "Lightning risk from 09:50 UTC."
String sayClimbDown(String downBy, {String? reason}) =>
    'Climb-down time. ${reason == null ? '' : '$reason '}Start climbing down now. '
    'Be down by $downBy. Say OK to confirm.';

String sayThanks(String downBy) => 'Thanks. Be down by $downBy.';

String sayNoMoreTime(String downBy) => 'No. You must be down by $downBy.';

String sayMoreTimeOk(String downBy) => 'Understood. You must still be down by $downBy.';

const String saySupervisorAlerted = 'Your supervisor has been alerted.';

// ------------------------------------------------------------------- Keywords
// Matched before the model: instant, free and offline.

const List<String> startWords = ['start', 'starting', 'begin', 'beginning', 'go ahead'];
const List<String> cancelWords = ['cancel', 'undo', 'stop', 'abort'];
const List<String> confirmWords = ['ok', 'okay', 'copy', 'coming down', 'climbing down', 'on my way'];
const List<String> problemWords = ['help', 'emergency', 'stuck', 'hurt', 'injured', 'problem'];

/// True when [text] contains one of [words] as whole words.
bool hasKeyword(String text, List<String> words) {
  final t = ' ${text.toLowerCase().replaceAll(RegExp(r"[^a-z0-9' ]"), ' ')} ';
  return words.any((w) => t.contains(' $w '));
}

// -------------------------------------------------------------------- Prompts

/// Describe it: one sentence → Plan form fields.
String formPrompt({
  required String text,
  required String sites,
  required String tasks,
  required String today,
  required String workingHours,
}) =>
    '''
You fill in a form for a wind turbine work planner. Reply with JSON only, no other text:
{"site_id": string|null, "task_id": string|null, "date": "YYYY-MM-DD"|null, "start_utc": "HH:MM"|null}
Use only these site ids: $sites
Use only these task ids: $tasks
Today is $today. Working hours are $workingHours. Use null for anything not said.

Examples:
Text: "Tower inspection at Leiferde tomorrow from 10"
JSON: {"site_id": "leiferde", "task_id": "tower_inspection", "date": "<today+1>", "start_utc": "10:00"}
Text: "blade repair schonwohld"
JSON: {"site_id": "schonwohld", "task_id": "blade_delamination_repair", "date": null, "start_utc": null}
Text: "replace a blade on 2 April at half past eight"
JSON: {"site_id": null, "task_id": "blade_replacement", "date": "2025-04-02", "start_utc": "08:30"}

Text: "$text"
JSON:''';

/// Week planner: a sentence → a list of jobs.
String jobsPrompt({
  required String text,
  required String sites,
  required String tasks,
  required String today,
}) =>
    '''
You list maintenance jobs for a wind farm week planner. Reply with JSON only, no other text:
{"jobs": [{"task_id": string, "site_id": string, "count": number, "earliest": "YYYY-MM-DD"|null, "deadline": "YYYY-MM-DD"|null}]}
Use only these site ids: $sites
Use only these task ids: $tasks
Today is $today.

Examples:
Text: "crane operation at Suderdeich"
JSON: {"jobs": [{"task_id": "crane_operation", "site_id": "suderdeich", "count": 1, "earliest": null, "deadline": null}]}
Text: "two tower inspections at Leiferde and a blade replacement at Natenstedt"
JSON: {"jobs": [{"task_id": "tower_inspection", "site_id": "leiferde", "count": 2, "earliest": null, "deadline": null}, {"task_id": "blade_replacement", "site_id": "natenstedt", "count": 1, "earliest": null, "deadline": null}]}
Text: "major maintenance at Suderdeich by Wednesday"
JSON: {"jobs": [{"task_id": "major_corrective_maintenance", "site_id": "suderdeich", "count": 1, "earliest": null, "deadline": "<the coming Wednesday>"}]}

Text: "$text"
JSON:''';

/// Start window: what a technician said, when no keyword matched.
String startIntentPrompt(String text) => '''
A wind turbine technician is about to start a task. Classify what they said. Reply with JSON only:
{"intent": "start" | "cancel" | "other"}
"start" only if they clearly say they are starting the task now.

Text: "$text"
JSON:''';

/// Climb-down alarm: a reply, when no keyword matched.
String alarmIntentPrompt(String text) => '''
A wind turbine technician was told to climb down now. Classify the reply. Reply with JSON only:
{"intent": "confirm" | "more_time" | "problem" | "unclear", "minutes": number|null}
"confirm": they are coming down. "more_time": they ask for more minutes (put the number in minutes).
"problem": they are stuck, hurt or need help. Anything else: "unclear".

Text: "$text"
JSON:''';

/// Gemma's audio input, when the speech-to-text model is missing.
const String transcribePrompt = 'Transcribe this recording exactly. Reply with the words only.';
