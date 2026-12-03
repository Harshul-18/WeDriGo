// Microphone and speaker for the on-device assistant.
//
// The microphone records 16 kHz mono 16-bit PCM. In listening mode a simple
// voice-activity check cuts the stream into short utterances (speech, then
// 0.8 s of quiet, or 5 s at most). The speaker reads fixed English templates
// with the phone's own voice.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'prompts.dart';

const _sampleRate = 16000;
const _bytesPerSecond = _sampleRate * 2;

class VoiceInput {
  /// Made on first use: the chat screen is built in the background with the
  /// other tabs, and the recorder plugin should only start when the mic is used.
  AudioRecorder? _recorderOrNull;
  AudioRecorder get _recorder => _recorderOrNull ??= AudioRecorder();
  StreamSubscription<Uint8List>? _sub;
  bool _paused = false;

  bool get active => _sub != null;

  /// Asks for the microphone, the first time with a one-line reason.
  static Future<bool> askPermission(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('mic_explained') != true && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Microphone'),
          content: const Text('WeDriGo listens on this phone only, so you can speak with your hands busy.'),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
        ),
      );
      await prefs.setBool('mic_explained', true);
    }
    final recorder = AudioRecorder();
    try {
      return await recorder.hasPermission();
    } on Object {
      return false;
    } finally {
      await recorder.dispose();
    }
  }

  static const _config = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: _sampleRate,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
  );

  /// Listens until [stop], calling [onUtterance] with each spoken phrase.
  Future<bool> listen(void Function(Uint8List pcm) onUtterance) async {
    await stop();
    try {
      final stream = await _recorder.startStream(_config);
      final speech = BytesBuilder(copy: false);
      var talking = false;
      var quietBytes = 0;
      _sub = stream.listen((data) {
        if (_paused) {
          speech.clear();
          talking = false;
          return;
        }
        final loud = _rms(data) > 900;
        if (loud) {
          talking = true;
          quietBytes = 0;
        } else if (talking) {
          quietBytes += data.length;
        }
        if (talking) speech.add(data);
        final endOfPhrase = talking && quietBytes > _bytesPerSecond * 0.8;
        if (endOfPhrase || speech.length > _bytesPerSecond * 5) {
          onUtterance(speech.takeBytes());
          talking = false;
          quietBytes = 0;
        }
      });
      return true;
    } on Object {
      _sub = null;
      return false;
    }
  }

  /// Push to talk: records up to 30 s until [stopRecording].
  final _clip = BytesBuilder(copy: false);
  Timer? _limit;

  Future<bool> startRecording({void Function()? onLimit}) async {
    await stop();
    _clip.clear();
    try {
      final stream = await _recorder.startStream(_config);
      _sub = stream.listen((data) => _clip.add(data));
      _limit = Timer(const Duration(seconds: 30), () => onLimit?.call());
      return true;
    } on Object {
      _sub = null;
      return false;
    }
  }

  Future<Uint8List> stopRecording() async {
    await stop();
    return _clip.takeBytes();
  }

  /// Ignore the microphone while the phone speaks, so it does not hear itself.
  void pause(bool on) => _paused = on;

  Future<void> stop() async {
    _limit?.cancel();
    _limit = null;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    try {
      await _recorderOrNull?.stop();
    } on Object {
      // Not recording.
    }
  }

  Future<void> dispose() async {
    await stop();
    await _recorderOrNull?.dispose();
  }

  static double _rms(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    var sum = 0.0;
    final n = bytes.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final s = data.getInt16(i * 2, Endian.little).toDouble();
      sum += s * s;
    }
    return n == 0 ? 0 : math.sqrt(sum / n);
  }
}

/// Reads fixed templates aloud with the phone's own English voice.
class Speaker {
  final _tts = FlutterTts();
  bool _ready = false;

  Future<void> say(String text, {VoiceInput? mic}) async {
    try {
      if (!_ready) {
        await _tts.setLanguage(aiLanguage == 'en' ? 'en-US' : aiLanguage);
        await _tts.awaitSpeakCompletion(true);
        _ready = true;
      }
      mic?.pause(true);
      await _tts.speak(text);
    } on Object {
      // No voice on this phone: the screen shows the same text.
    } finally {
      mic?.pause(false);
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } on Object {
      // Nothing to stop.
    }
  }
}
