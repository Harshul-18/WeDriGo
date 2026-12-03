/// App languages, kept simple.
///
/// The English text is the key, so the code reads normally:
///
///     t('Check')                                  -> "Prüfen" in German
///     t('Start task at {time}', {'time': '08:10'}) -> "Aufgabe um 08:10 starten"
///
/// Text without a translation stays English, so nothing ever shows blank.
/// The shared widgets (SectionHeader, ListRow, PillButton, StatusCard, ...)
/// call [t] on their own text, so a fixed label only needs an entry below.
/// To add a language: add its code to [appLanguages] and a map like [_german].
library;

/// Languages the user can pick: code -> name shown in the menu.
const appLanguages = {'en': 'English', 'de': 'Deutsch'};

/// The language in use ('en' or 'de'). Set by AppState from the phone's
/// language or the user's choice.
String appLanguage = 'en';

/// [english] in the app's language, with `{name}` placeholders filled from [args].
String t(String english, [Map<String, Object?> args = const {}]) {
  var text = appLanguage == 'de' ? (_german[english] ?? english) : english;
  args.forEach((key, value) => text = text.replaceAll('{$key}', '$value'));
  return text;
}

/// English writes "wind gusts" mid-sentence; German keeps nouns capitalised.
String lowerName(String label) => appLanguage == 'de' ? label : label.toLowerCase();

const Map<String, String> _german = {
  // Dates
  'Mon': 'Mo', 'Tue': 'Di', 'Wed': 'Mi', 'Thu': 'Do', 'Fri': 'Fr', 'Sat': 'Sa', 'Sun': 'So',
  'Monday': 'Montag', 'Tuesday': 'Dienstag', 'Wednesday': 'Mittwoch', 'Thursday': 'Donnerstag',
  'Friday': 'Freitag', 'Saturday': 'Samstag', 'Sunday': 'Sonntag',
  'Jan': 'Jan.', 'Feb': 'Feb.', 'Mar': 'März', 'Apr': 'Apr.', 'May': 'Mai', 'Jun': 'Juni',
  'Jul': 'Juli', 'Aug': 'Aug.', 'Sep': 'Sep.', 'Oct': 'Okt.', 'Nov': 'Nov.', 'Dec': 'Dez.',
  'Today': 'Heute', 'Tomorrow': 'Morgen',

  // Weather limits
  'Wind speed': 'Windgeschwindigkeit',
  'Wind speed at 100 m': 'Windgeschwindigkeit in 100 m',
  'Wind gusts': 'Windböen',
  'Wind gusts at 100 m': 'Windböen in 100 m',
  'Lightning probability': 'Blitzwahrscheinlichkeit',
  'Precipitation (10 min)': 'Niederschlag (10 min)',
  'Precipitation (1 h)': 'Niederschlag (1 h)',
  'Temperature': 'Temperatur',
  'Relative humidity at 50 m': 'Relative Luftfeuchte in 50 m',
  'Relative humidity': 'Relative Luftfeuchte',
  'Dew point': 'Taupunkt',
  'Heat index': 'Hitzeindex',
  'Visibility': 'Sichtweite',
  'Snowfall': 'Schneefall',
  'Ice on blades': 'Eis an den Rotorblättern',

  // Tasks (labels from thresholds.csv)
  'Blade replacement': 'Rotorblatttausch',
  'Blade delamination repair': 'Reparatur Blattdelamination',
  'Tower/nacelle inspection': 'Turm-/Gondelinspektion',
  'Site access and authorisation': 'Zugang und Freigabe',
  'Major corrective maintenance': 'Große Instandsetzung',
  'Crane operation': 'Kranbetrieb',

  // Plan
  'Settings': 'Einstellungen',
  'Phone language': 'Telefonsprache',
  'You are…': 'Sie sind…',
  'Technician': 'Techniker',
  'Manager': 'Manager',
  'Plan your task…': 'Aufgabe planen…',
  '…or describe it': '…oder beschreiben',
  'Site': 'Standort',
  'Start': 'Start',
  'Local time': 'Ortszeit',
  'Task': 'Aufgabe',
  'From': 'Ab',
  'Look ahead': 'Vorschau',
  '1 day': '1 Tag',
  '{n} days': '{n} Tage',
  'Working hours': 'Arbeitszeit',
  'Work starts': 'Arbeitsbeginn',
  'Work ends': 'Arbeitsende',
  'Site tasks': 'Standortaufgaben',
  'Technician tasks': 'Technikeraufgaben',
  'Check': 'Prüfen',
  'Find best days': 'Beste Tage finden',
  'Could not check': 'Prüfung nicht möglich',
  'The check covers your working day, 08:00–17:00 UTC.': 'Die Prüfung umfasst Ihren Arbeitstag, 08:00–17:00 UTC.',
  'Works offline with saved forecasts.': 'Funktioniert offline mit gespeicherten Vorhersagen.',
  "Bundled copy of the organisers' forecast. Works offline.": 'Mitgelieferte Kopie der Vorhersage der Veranstalter. Funktioniert offline.',
  "Bundled copy of the organisers' forecast": 'Mitgelieferte Kopie der Vorhersage der Veranstalter',
  'Offline copy, saved {time}. Works offline.': 'Offline-Kopie, gespeichert {time}. Funktioniert offline.',
  'Forecast updated at {time}. Works offline.': 'Vorhersage aktualisiert um {time}. Funktioniert offline.',
  'Needs the whole working period': 'Braucht die ganze Arbeitszeit',
  'Needs {time} of suitable weather': 'Braucht {time} geeignetes Wetter',
  'Day': 'Tag',
  'Time': 'Uhrzeit',
  'Done': 'Fertig',
  'Cancel': 'Abbrechen',
  'OK': 'OK',

  // Errors
  'No data signal, and no saved forecast covers this time. Save forecasts while online, or pick a day in the bundled demo data.': 'Kein Datensignal, und keine gespeicherte Vorhersage deckt diese Zeit ab. Speichern Sie Vorhersagen online oder wählen Sie einen Tag aus den Demo-Daten.',
  'Could not reach the forecast service, and no saved forecast covers this time.':
      'Der Vorhersagedienst ist nicht erreichbar, und keine gespeicherte Vorhersage deckt diese Zeit ab.',

  // Describe it
  'Describe it': 'Beschreiben',
  'Type your job. We fill in the form for you to check.': 'Beschreiben Sie Ihre Arbeit. Wir füllen das Formular aus, Sie prüfen es.',
  'Voice coming soon': 'Sprache folgt bald',
  'We understood': 'Wir haben verstanden',
  'Use these details': 'Diese Angaben übernehmen',
  'You check the form before anything is decided.': 'Sie prüfen das Formular, bevor etwas entschieden wird.',

  // Result
  'Why': 'Warum',
  'Be down by {time}': 'Unten sein bis {time}',
  'Not at {start} · down by {end}': 'Nicht um {start} · unten bis {end}',
  'No safe window': 'Kein sicheres Zeitfenster',
  'In working hours': 'In der Arbeitszeit',
  'In working hours, {hours}': 'In der Arbeitszeit, {hours}',
  'Limit {limit} · at {time}': 'Grenze {limit} · um {time}',
  'No data': 'Keine Daten',
  'Green: all limits hold. Amber: close to a limit. Red: a limit breaks. Times are UTC.':
      'Grün: alle Grenzen eingehalten. Gelb: nahe an einer Grenze. Rot: Grenze überschritten. Zeiten in UTC.',
  'Start task at {time}': 'Aufgabe um {time} starten',
  'Hands busy? Press volume up to start.': 'Hände voll? Lauter-Taste drücken zum Starten.',
  'WeDriGo checks the weather only.': 'WeDriGo prüft nur das Wetter.',
  'Assign to a crew': 'Einem Team zuweisen',
  'Find the next safe day': 'Nächsten sicheren Tag finden',
  'Tell {name}': '{name} informieren',
  'No safe day found': 'Kein sicherer Tag gefunden',
  'None of the next 5 days has a long enough safe window from this start time.':
      'Keiner der nächsten 5 Tage hat ab dieser Startzeit ein ausreichend langes sicheres Fenster.',
  'Message to {name}': 'Nachricht an {name}',
  'No-Go for {task} at {site}, {when}. Please check the week.\n\n(Simulated: nothing is sent in this demo.)':
      'No-Go für {task} in {site}, {when}. Bitte die Woche prüfen.\n\n(Simuliert: In dieser Demo wird nichts gesendet.)',

  // Why texts
  'All {n} limits hold from {start} to {end}.': 'Alle {n} Grenzen halten von {start} bis {end}.',
  ' Later, at {time}, {breach}.': ' Später, um {time}: {breach}.',
  'The {need} window from {time} does not fit.': 'Das {need}-Fenster ab {time} passt nicht.',
  'At {time}, {breach}.': 'Um {time}: {breach}.',
  '{why} The first {need} window with all limits holding starts at {time}.':
      '{why} Das erste {need}-Fenster mit allen Grenzen beginnt um {time}.',
  'The limits break': 'Die Grenzen werden überschritten',
  '{names} break the limits': '{names} überschreiten die Grenzen',
  '{broken} in this period. The longest safe stretch is {longest}, but the task needs {need}.':
      '{broken} in diesem Zeitraum. Der längste sichere Abschnitt ist {longest}, die Aufgabe braucht aber {need}.',
  'none': 'keiner',
  ' and ': ' und ',
  'there is no forecast for {name}': 'keine Vorhersage für {name}',
  '{name}: {value} (limit {limit})': '{name}: {value} (Grenze {limit})',
  'All limits hold': 'Alle Grenzen halten',
  'Until {time}, then {name}': 'Bis {time}, dann {name}',
  'Later start': 'Späterer Start',
  '{name} at {time}': '{name} um {time}',
  'No suitable window': 'Kein geeignetes Fenster',
  '{name}: {value} at {time}, {when}. Forecasts this far ahead can shift. Check again before going up.':
      '{name}: {value} um {time}, {when}. So weit im Voraus kann sich die Vorhersage verschieben. Vor dem Aufstieg erneut prüfen.',
  '{time} before your work starts': '{time} vor Arbeitsbeginn',
  '{time} after your work ends': '{time} nach Arbeitsende',
  'no forecast': 'keine Vorhersage',

  // Week
  'This week': 'Diese Woche',
  'Plan': 'Planen',
  '{task} · {site} · needs {need}': '{task} · {site} · braucht {need}',
  'whole working period': 'ganze Arbeitszeit',
  'No forecast data': 'Keine Vorhersagedaten',
  'From {time}': 'Ab {time}',
  'No safe day in this period.': 'Kein sicherer Tag in diesem Zeitraum.',
  'Best day': 'Bester Tag',
  '{slot} · {need} of safe weather': '{slot} · {need} sicheres Wetter',
  'Working hours 08:00–17:00 UTC. Forecasts further ahead are less certain, so re-check the day before.':
      'Arbeitszeit 08:00–17:00 UTC. Weiter entfernte Vorhersagen sind unsicherer, prüfen Sie am Vortag erneut.',

  // Assign
  'Assign job': 'Auftrag zuweisen',
  'Crew': 'Team',
  'Free on {day}': 'Frei am {day}',
  'Choose a crew': 'Team wählen',
  'Assign to {crew}': 'Zuweisen an {crew}',
  '{crew} has the job in My jobs.': '{crew} hat den Auftrag unter Meine Aufträge.',
  'The crew gets the job on their phones.': 'Das Team erhält den Auftrag auf dem Telefon.',
  '{crew} gets the job on their phones, with the climb-down alarm set at the start.':
      '{crew} erhält den Auftrag auf dem Telefon, mit Abstiegsalarm ab Start.',

  // Tabs
  'Crews': 'Teams',
  'My jobs': 'Meine Aufträge',

  // Active task
  'Active task': 'Laufende Aufgabe',
  'Back online': 'Wieder online',
  'Forecast updated at {time}.': 'Vorhersage aktualisiert um {time}.',
  '1 alert came by SMS at {time}': '1 Warnung kam per SMS um {time}',
  'You replied OK.': 'Sie haben mit OK geantwortet.',
  'Not answered yet.': 'Noch nicht beantwortet.',
  'Climb-down alarm': 'Abstiegsalarm',
  'Rings and vibrates until you confirm.': 'Klingelt und vibriert, bis Sie bestätigen.',
  'Alert came by SMS': 'Warnung kam per SMS',
  '{name} informed': '{name} informiert',
  'Reply OK to the SMS, or confirm here.': 'Antworten Sie OK auf die SMS oder bestätigen Sie hier.',
  'The control room sees the new alert.': 'Die Leitstelle sieht die neue Warnung.',
  'Climbing down': 'Abstieg läuft',
  '{name} informed (simulated). Reminder at {time}.': '{name} informiert (simuliert). Erinnerung um {time}.',
  'Forecast is {age} old': 'Vorhersage ist {age} alt',
  'Saved at {time}. The climb-down alarm still works offline.': 'Gespeichert um {time}. Der Abstiegsalarm funktioniert auch offline.',
  'Climb-down alarm at {time}': 'Abstiegsalarm um {time}',
  'Set on this phone. Works without signal.': 'Auf diesem Telefon gestellt. Funktioniert ohne Netz.',
  'Conditions still OK': 'Bedingungen weiter OK',
  'Forecast checked at {time}. You get an alert if it changes.': 'Vorhersage geprüft um {time}. Sie werden gewarnt, wenn sie sich ändert.',
  '{name} alerted': '{name} alarmiert',
  'No confirmation within 5 minutes. Expect a call on the site radio.':
      'Keine Bestätigung innerhalb von 5 Minuten. Rechnen Sie mit einem Funkruf.',
  'Finish the task first: tap "I\'m down safely".': 'Beenden Sie zuerst die Aufgabe: Tippen Sie auf „Sicher unten".',
  'No data signal · alerts come by SMS': 'Kein Datensignal · Warnungen per SMS',
  'OK, climbing down': 'OK, ich steige ab',
  'Hands busy? Press volume up.': 'Hände voll? Lauter-Taste drücken.',
  "I'm down safely": 'Sicher unten',
  'Call {name}': '{name} anrufen',
  'Start climbing down now': 'Jetzt mit dem Abstieg beginnen',
  '{time} late': '{time} zu spät',
  'past "be down by"': 'nach „unten sein bis"',
  'until you must be down': 'bis Sie unten sein müssen',
  'left in your safe window': 'verbleibend im sicheren Fenster',
  'Started {time}': 'Gestartet {time}',
  '{time} after "be down by"': '{time} nach „unten sein bis"',
  '{time} before the window closed': '{time} bevor das Fenster schloss',
  'Task finished': 'Aufgabe beendet',
  'Down safely': 'Sicher unten',
  'Control room updated': 'Leitstelle aktualisiert',
  'Check-out saved': 'Abmeldung gespeichert',
  'Your check-out is logged with the forecast you used.': 'Ihre Abmeldung ist mit der verwendeten Vorhersage protokolliert.',
  'It reaches the control room when the phone has data.': 'Sie erreicht die Leitstelle, sobald das Telefon Daten hat.',
  'Back to plan': 'Zurück zur Planung',
  'Call {number}': '{number} anrufen',

  // Alarm and messages
  'Be down by {time}. {task} at {site}.': 'Unten sein bis {time}. {task} in {site}.',
  '{hazard} from {time} at {site}. Start climbing down now. Be down by {down}. Reply OK.':
      '{hazard} ab {time} in {site}. Jetzt absteigen. Unten sein bis {down}. Antworten Sie OK.',
  'New forecast: {name}{value} from {time}.': 'Neue Vorhersage: {name}{value} ab {time}.',
  'Thanks. {name}, your site manager, has been told you are climbing down.': 'Danke. {name}, Ihr Standortleiter, weiß, dass Sie absteigen.',
  'Simulated SMS · tap the message to reply': 'Simulierte SMS · zum Antworten tippen',
  'Simulated SMS · Today {time}': 'Simulierte SMS · Heute {time}',
  'Text Message': 'Textnachricht',
  'Back': 'Zurück',
  'Delivered': 'Zugestellt',
  'Reply OK to confirm you are climbing down.': 'Antworten Sie OK, um den Abstieg zu bestätigen.',

  // My jobs
  'No jobs yet. Jobs your site manager assigns to your crew appear here.':
      'Noch keine Aufträge. Aufträge Ihres Standortleiters erscheinen hier.',
  'New from your manager': 'Neu von Ihrem Manager',
  'Upcoming': 'Geplant',
  'Planned': 'Geplant',
  '{day}, from {time}': '{day}, ab {time}',
  '{day}, down safely at {time}': '{day}, sicher unten um {time}',
  'Each job is checked against the latest forecast before you start.':
      'Jeder Auftrag wird vor dem Start mit der neuesten Vorhersage geprüft.',
  'New': 'Neu',
  'From {name}, {time}': 'Von {name}, {time}',
  '{day}, {start} to {end}': '{day}, {start} bis {end}',
  'Check this job': 'Diesen Auftrag prüfen',

  // Crews
  'All crews OK': 'Alle Teams OK',
  'Nobody is on site.': 'Niemand ist vor Ort.',
  'Forecast checked at {time}. Nothing affects anyone on site.': 'Vorhersage geprüft um {time}. Nichts betrifft jemanden vor Ort.',
  'On site now': 'Jetzt vor Ort',
  'Checked out': 'Abgemeldet',
  '{task} · down by {time}': '{task} · unten bis {time}',
  '{task} · out at {time}': '{task} · abgemeldet um {time}',
  'No reply': 'Keine Antwort',
  'Overdue': 'Überfällig',
  'Push and SMS are simulated in this demo. SMS goes out only when a phone has had no data for 30 minutes or the climb-down is close.': 'Push und SMS sind in dieser Demo simuliert. SMS geht nur raus, wenn ein Telefon 30 Minuten keine Daten hatte oder der Abstieg kurz bevorsteht.',
  '{crew} is overdue': '{crew} ist überfällig',
  'No reply from {crew}': 'Keine Antwort von {crew}',
  'Not checked out {n} min after "be down by" {time}.': 'Nicht abgemeldet {n} min nach „unten sein bis" {time}.',
  'Alert sent at {time}. No OK after {n} minutes.': 'Warnung gesendet um {time}. Kein OK nach {n} Minuten.',
  'Alert sent by SMS at {time}. No OK after {n} minutes.': 'Warnung per SMS um {time}. Kein OK nach {n} Minuten.',
  ' Their phone has had no data since {time}.': ' Ihr Telefon hat seit {time} keine Daten.',
  'Site radio': 'Funk',
  "Use your site radio, channel 3. An app can't operate the radio.":
      'Nutzen Sie den Standortfunk, Kanal 3. Eine App kann den Funk nicht bedienen.',
  'Call on site radio, channel 3': 'Über Funk rufen, Kanal 3',

  // Profile
  'Welcome to WeDriGo': 'Willkommen bei WeDriGo',
  'Tell us who you are. You can change this later.': 'Wer sind Sie? Sie können das später ändern.',
  'You': 'Sie',
  'Name': 'Name',
  'Your phone': 'Ihr Telefon',
  'Your team': 'Ihr Team',
  'Site manager': 'Standortleiter',
  'Manager phone': 'Telefon Leiter',
  '{crew} lead': 'Leitung {crew}',
  'Shown on alerts, jobs and the Crews tab. Demo names are filled in; change them to your team.':
      'Erscheint in Warnungen, Aufträgen und unter Teams. Demo-Namen sind eingetragen; ersetzen Sie sie durch Ihr Team.',
  'Time to get down': 'Zeit zum Abstieg',
  'Only sets when the climb-down alarm rings. It never changes a Go, Delay or No-Go decision.':
      'Legt nur fest, wann der Abstiegsalarm klingelt. Ändert nie eine Go-, Delay- oder No-Go-Entscheidung.',
  'Records': 'Protokolle',
  'Decision log': 'Entscheidungsprotokoll',
  'Continue': 'Weiter',
  'Save': 'Speichern',
  'Profile saved': 'Profil gespeichert',
  'Language': 'Sprache',
  'Be down soon': 'Bald unten sein',
  ' · simulated': ' · simuliert',
  'needs {need}': 'braucht {need}',
  '{need} of safe weather': '{need} sicheres Wetter',
  'Connection': 'Verbindung',
  '{time} local': '{time} Ortszeit',
  'Relative humidity at 100 m': 'Relative Luftfeuchte in 100 m',
  'Organiser scenarios': 'Szenarien der Veranstalter',
  '{n} test cases from the challenge': '{n} Testfälle aus der Challenge',
  'Tasks 1–3 open as manager, 4–6 as technician.': 'Aufgaben 1–3 öffnen als Manager, 4–6 als Techniker.',
  'Attempt {n}': 'Versuch {n}',
  'All scenarios': 'Alle Szenarien',
  'Times in UTC': 'Zeiten in UTC',
  'Copied {n} rows': '{n} Zeilen kopiert',
  'Window': 'Fenster',
  'Run all 12 scenarios': 'Alle 12 Szenarien prüfen',
  'Verdict, window and first limit broken. Copy as CSV.': 'Ergebnis, Fenster und erste überschrittene Grenze. Als CSV kopierbar.',
  'Working hours 08:00–17:00 UTC': 'Arbeitszeit 08:00–17:00 UTC',
  'Ask your site manager to check the coming days.': 'Bitten Sie Ihre Standortleitung, die nächsten Tage zu prüfen.',
  'Forecast': 'Vorhersage',

  // Week planner
  'Plan the week': 'Woche planen',
  'Jobs this week': 'Aufträge dieser Woche',
  'Say or type the jobs': 'Aufträge sagen oder tippen',
  'Type the jobs': 'Aufträge tippen',
  'Understand': 'Verstehen',
  '+ Add job': '+ Auftrag hinzufügen',
  'Add job': 'Auftrag hinzufügen',
  'Add': 'Hinzufügen',
  'Optional': 'Optional',
  'Earliest day': 'Frühester Tag',
  'Deadline': 'Frist',
  'Any': 'Beliebig',
  'End of week': 'Wochenende',
  'Make schedule': 'Plan erstellen',
  'Site access is checked every day for each site and shown on the calendar.':
      'Der Standortzugang wird jeden Tag für jeden Standort geprüft und im Kalender gezeigt.',
  'Calendar': 'Kalender',
  'List': 'Liste',
  'Not scheduled': 'Nicht eingeplant',
  'Assign all': 'Alle zuweisen',
  'Re-plan': 'Neu planen',
  'Remove': 'Entfernen',
  'Change crew': 'Team wechseln',
  'Schedule': 'Plan',
  'Jobs': 'Aufträge',
  'No other crew with this skill is free at this time.': 'Kein anderes Team mit dieser Fähigkeit ist zu dieser Zeit frei.',

  // Offline assistant and voice
  'Offline assistant': 'Offline-Assistent',
  'Assistant': 'Assistent',
  'Status': 'Status',
  'Size': 'Größe',
  'Delete model': 'Modell löschen',
  'Ready': 'Bereit',
  'Not downloaded': 'Nicht geladen',
  'Not supported on this phone': 'Auf diesem Telefon nicht unterstützt',
  'Switched off': 'Ausgeschaltet',
  'Use the AI': 'KI verwenden',
  'Tap to speak': 'Zum Sprechen tippen',
  'Listening… tap to stop': 'Hört zu … zum Beenden tippen',
  "Listening… say 'start task'": "Hört zu … sagen Sie 'start task'",
  "Listening… say 'OK' or press volume up.": "Hört zu … sagen Sie 'OK' oder drücken Sie die Lauter-Taste.",
  'Voice is off. Tap Start task or press volume up.':
      'Sprache ist aus. Tippen Sie auf Aufgabe starten oder drücken Sie die Lauter-Taste.',
  'Task started. Be down by {time}.': 'Aufgabe gestartet. Unten sein bis {time}.',
  'Undo ({s} s)': 'Rückgängig ({s} s)',
  'Fire climb-down alarm now': 'Abstiegsalarm jetzt auslösen',
  'Seed week jobs': 'Wochenaufträge anlegen',
  'Which site? Pick it in the form.': 'Welcher Standort? Bitte im Formular wählen.',
  'Which task? Pick it in the form.': 'Welche Aufgabe? Bitte im Formular wählen.',
};
