import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/format.dart';
import '../core/i18n.dart';

/// The climb-down alarm as a local notification, so it rings with no
/// network and with the app in the background.
///
/// The app runs on a demo clock, so an alarm at demo time T is scheduled at
/// the real time "now + (T − demo now)". It rings, then again every 25
/// seconds for 5 minutes, until the technician confirms in the app.
class ClimbDownAlarm {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _ringIds = [100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112];
  static const _reminderId = 200;
  static const _repeatEvery = Duration(seconds: 25);

  /// Local notifications are used on phones only.
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'climb_down',
      'Climb-down alarm',
      channelDescription: 'Rings when it is time to climb down.',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      playSound: true,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(
      presentSound: true,
      presentAlert: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    ),
  );

  Future<void> init() async {
    if (!supported) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
          ),
        ),
      );
      _ready = true;
    } on Object {
      // Without notifications the in-app alarm still works while it is open.
    }
  }

  /// Asks for the permissions the alarm needs. Called at the first Start task.
  Future<void> requestPermissions() async {
    if (!_ready) return;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    await android?.requestExactAlarmsPermission();
    await android?.requestFullScreenIntentPermission();
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    await ios?.requestPermissions(alert: true, sound: true);
  }

  tz.TZDateTime _realTime(DateTime demoTime, DateTime demoNow) =>
      tz.TZDateTime.from(DateTime.now().add(demoTime.difference(demoNow)), siteLocation);

  Future<void> _at(int id, tz.TZDateTime when, String title, String body) => _plugin.zonedSchedule(
        id: id,
        scheduledDate: when,
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.alarmClock,
        title: title,
        body: body,
      );

  /// Rings at [alarmAt] (demo time), then every 25 s for 5 minutes.
  Future<void> scheduleAlarm({
    required DateTime alarmAt,
    required DateTime demoNow,
    required String body,
  }) async {
    await cancel();
    if (!_ready || !alarmAt.isAfter(demoNow)) return;
    try {
      final first = _realTime(alarmAt, demoNow);
      for (var i = 0; i < _ringIds.length; i++) {
        await _at(_ringIds[i], first.add(_repeatEvery * i), t('Start climbing down now'), body);
      }
    } on Object {
      // Exact alarms not allowed: the in-app alarm still works while open.
    }
  }

  /// One reminder at [at] (demo time), after the alarm was confirmed.
  Future<void> scheduleReminder({required DateTime at, required DateTime demoNow, required String body}) async {
    if (!_ready || !at.isAfter(demoNow)) return;
    try {
      await _at(_reminderId, _realTime(at, demoNow), t('Be down soon'), body);
    } on Object {
      // See scheduleAlarm.
    }
  }

  Future<void> cancel() async {
    if (!_ready) return;
    try {
      await _plugin.cancelAll();
    } on Object {
      // Nothing scheduled.
    }
  }
}
