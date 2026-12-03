// The on-device assistant: Gemma 4 E2B (LiteRT-LM) through flutter_gemma,
// plus a small speech-to-text model (Moonshine tiny) for short voice replies.
//
// The model only ever returns JSON (form fields, intents, job lists), and
// every answer is checked before use. Without the model, or with the AI
// switched off, the app uses its rule-based versions.
//
// The model is loaded only when needed (Describe it, the 2-minute start
// window, the climb-down alarm) and unloaded after. It is never loaded
// during the work timer.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_gemma_litertlm/flutter_gemma_litertlm.dart';
import 'package:flutter_gemma_speech/flutter_gemma_speech.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'groq_explanation.dart' show groqConfigured, groqJson, groqTranscribe;
import 'prompts.dart';

enum AiStatus { checking, unsupported, notDownloaded, downloading, ready }

/// One model call, for the demo panel's counter and the API cost estimate.
class AiCall {
  final String kind; // "form", "jobs", "start", "alarm", "agent", "transcribe"
  final int ms;
  final bool accepted;

  /// Tokens in and out, counted with Gemma's own tokenizer.
  final int inTokens;
  final int outTokens;

  /// Photos sent with the prompt.
  final int images;

  /// Seconds of speech turned into text.
  final double audioSeconds;

  const AiCall(this.kind, this.ms, this.accepted,
      {this.inTokens = 0, this.outTokens = 0, this.images = 0, this.audioSeconds = 0});
}

class OnDeviceAi extends ChangeNotifier {
  static const modelUrl =
      'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm';
  static const modelFile = 'gemma-4-E2B-it.litertlm';
  static const sttUrl = 'https://huggingface.co/litert-community/moonshine-tiny/resolve/main/moonshine_tiny_5s_i8.tflite';
  static const sttTokenizerUrl = 'https://huggingface.co/UsefulSensors/moonshine/resolve/main/ctranslate2/tiny/tokenizer.json';
  static const sttFile = 'moonshine_tiny_5s_i8.tflite';

  /// Shown on the download button.
  static const sizeText = '2.6 GB';

  /// The phone needs this much memory, and this much free storage to download.
  static const _minRamBytes = 6 * 1024 * 1024 * 1024;
  static const _minFreeBytes = 3500 * 1024 * 1024;

  static const _enabledKey = 'ai_enabled';

  AiStatus status = AiStatus.checking;

  /// Download progress, 0–100.
  int progress = 0;

  /// Why the phone is not supported, or why a download failed.
  String? note;

  /// The demo panel's AI switch: off shows the rule-based fallback.
  bool enabled = true;

  InferenceModel? _model;
  SpeechRecognizer? _stt;
  bool _sttInstalled = false;

  /// Every model call this session.
  final List<AiCall> calls = [];

  int get outputs => calls.length;
  int get rejected => calls.where((c) => !c.accepted).length;

  bool get loaded => _model != null;

  /// For testing: `--dart-define=AI_THINK=groq` (with GROQ_API_KEY) runs the
  /// thinking step (json) and speech to text on Groq, until Gemma is
  /// downloaded. Once Gemma is ready, everything runs on the phone again.
  /// Speaking (text to speech) is always on the phone.
  static const bool thinkOnGroq = String.fromEnvironment('AI_THINK') == 'groq';

  bool get _groq => thinkOnGroq && groqConfigured;

  /// True when answers come from Groq (test build), not the phone's model.
  bool get onGroq => enabled && _groq && status != AiStatus.ready;

  /// True when the assistant can be used right now.
  bool get available => enabled && (status == AiStatus.ready || _groq);

  /// The engine ships for Android here (arm64). Other platforms: no AI.
  static bool get platformSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    enabled = prefs.getBool(_enabledKey) ?? true;
    if (!platformSupported) {
      _setStatus(AiStatus.unsupported, 'Not supported on this phone. Everything else works without it.');
      return;
    }
    try {
      await FlutterGemma.initialize(
        inferenceEngines: [LiteRtLmEngine()],
        sttBackends: [LiteRtSttBackend()],
      );
      if (await FlutterGemma.isModelInstalled(modelFile)) {
        await _activate();
        _setStatus(AiStatus.ready);
        return;
      }
      final capacity = await _capacity();
      if (capacity != null && (capacity.$1 < _minRamBytes || capacity.$2 < _minFreeBytes)) {
        _setStatus(AiStatus.unsupported, 'Not supported on this phone. Everything else works without it.');
        return;
      }
      _setStatus(AiStatus.notDownloaded);
    } on Object catch (e) {
      _setStatus(AiStatus.unsupported, 'Not supported on this phone. Everything else works without it. ($e)');
    }
  }

  /// (total memory, free storage) in bytes, from MainActivity.
  Future<(int, int)?> _capacity() async {
    try {
      final m = await const MethodChannel('wedrigo/device').invokeMapMethod<String, int>('capacity');
      if (m == null) return null;
      return (m['totalRam'] ?? 0, m['freeStorage'] ?? 0);
    } on Object {
      return null;
    }
  }

  /// Makes the installed files the active model (no download when on disk).
  Future<void> _activate() async {
    await FlutterGemma.installModel(modelType: ModelType.gemma4, fileType: ModelFileType.litertlm)
        .fromNetwork(modelUrl)
        .install();
    try {
      if (await FlutterGemma.isModelInstalled(sttFile)) {
        await _installStt();
      }
    } on Object {
      _sttInstalled = false;
    }
  }

  Future<void> _installStt() async {
    await FlutterGemma.installStt()
        .modelFromNetwork(sttUrl)
        .tokenizerFromNetwork(sttTokenizerUrl)
        .ofType(SttModelType.moonshine)
        .install();
    _sttInstalled = true;
  }

  Future<void> download() async {
    if (status != AiStatus.notDownloaded) return;
    _setStatus(AiStatus.downloading);
    progress = 0;
    try {
      await FlutterGemma.installModel(modelType: ModelType.gemma4, fileType: ModelFileType.litertlm)
          .fromNetwork(modelUrl)
          .withProgress((p) {
            progress = p;
            notifyListeners();
          })
          .install();
      try {
        await _installStt(); // small; Gemma's audio input is the fallback
      } on Object {
        _sttInstalled = false;
      }
      _setStatus(AiStatus.ready);
    } on Object catch (e) {
      _setStatus(AiStatus.notDownloaded, 'Download failed. Try again on Wi-Fi. ($e)');
    }
  }

  Future<void> delete() async {
    await unload();
    try {
      await FlutterGemma.uninstallModel(modelFile);
      await FlutterGemma.uninstallStt();
    } on Object {
      // Already gone.
    }
    _sttInstalled = false;
    _setStatus(AiStatus.notDownloaded);
  }

  Future<void> setEnabled(bool on) async {
    enabled = on;
    if (!on) await unload();
    await (await SharedPreferences.getInstance()).setBool(_enabledKey, on);
    notifyListeners();
  }

  // ------------------------------------------------------------ Load/unload

  Future<void> _queue = Future.value();

  /// Runs model work one call at a time.
  Future<T> _locked<T>(Future<T> Function() work) {
    final result = _queue.then((_) => work());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Loads the model if the assistant is available. False when it is not.
  Future<bool> ensureLoaded() => _locked(() async {
        if (!available) return false;
        if (_model != null) return true;
        try {
          // Without the speech model, Gemma's own audio input transcribes.
          // Images on (the assistant's photos); 2048 tokens leave room for one photo and the chat.
          _model = await FlutterGemma.getActiveModel(
            maxTokens: _sttInstalled ? 2048 : 4096,
            supportAudio: !_sttInstalled,
            supportImage: true,
            maxNumImages: 1,
          );
          if (_sttInstalled) _stt = await FlutterGemma.getActiveStt(language: aiLanguage);
          notifyListeners();
          return true;
        } on Object {
          _model = null;
          return false;
        }
      });

  Future<void> unload() => _locked(() async {
        final model = _model, stt = _stt;
        _model = null;
        _stt = null;
        try {
          await stt?.close();
          await model?.close();
        } on Object {
          // Already closed.
        }
        notifyListeners();
      });

  // ------------------------------------------------------------------ Calls

  void _log(String kind, Stopwatch watch, bool accepted,
      {int inTokens = 0, int outTokens = 0, int images = 0, double audioSeconds = 0}) {
    calls.add(AiCall(kind, watch.elapsedMilliseconds, accepted,
        inTokens: inTokens, outTokens: outTokens, images: images, audioSeconds: audioSeconds));
    notifyListeners();
  }

  /// Asks for JSON and returns [check]'s result, or null when the model is
  /// missing, the reply is not JSON, or [check] rejects it (returns null).
  /// [image] is an optional photo (JPEG or PNG) sent with the prompt.
  Future<T?> json<T>(String kind, String prompt, T? Function(Map<String, dynamic> json) check,
      {Uint8List? image, int maxOutputTokens = 300}) async {
    if (onGroq) return _jsonOnGroq(kind, prompt, check, image, maxOutputTokens);
    if (!await ensureLoaded()) return null;
    return _locked(() async {
      final model = _model;
      if (model == null) return null;
      final watch = Stopwatch()..start();
      T? result;
      var inTokens = 0, outTokens = 0;
      try {
        final session = await model.createSession(
          temperature: 0,
          topK: 1,
          maxOutputTokens: maxOutputTokens,
          enableVisionModality: image != null,
        );
        try {
          await session.addQueryChunk(image == null
              ? Message(text: prompt, isUser: true)
              : Message.withImage(text: prompt, imageBytes: image, isUser: true));
          final reply = await session.getResponse();
          try {
            inTokens = await session.sizeInTokens(prompt);
            outTokens = await session.sizeInTokens(reply);
          } on Object {
            // Counting is only for the estimate.
          }
          final map = _firstJsonObject(reply);
          result = map == null ? null : check(map);
        } finally {
          await session.close();
        }
      } on Object {
        result = null;
      }
      _log(kind, watch, result != null, inTokens: inTokens, outTokens: outTokens, images: image == null ? 0 : 1);
      return result;
    });
  }

  /// The same as [json], but the model runs on Groq (testing only).
  Future<T?> _jsonOnGroq<T>(String kind, String prompt, T? Function(Map<String, dynamic> json) check,
      Uint8List? image, int maxOutputTokens) async {
    final watch = Stopwatch()..start();
    T? result;
    var inTokens = 0, outTokens = 0;
    try {
      final (reply, inT, outT) = await groqJson(prompt, image: image, maxTokens: maxOutputTokens);
      inTokens = inT;
      outTokens = outT;
      final map = _firstJsonObject(reply);
      result = map == null ? null : check(map);
    } on Object catch (e) {
      debugPrint('Groq: $e');
    }
    // Groq counts the photo inside inTokens, so images stays 0 here.
    _log(kind, watch, result != null, inTokens: inTokens, outTokens: outTokens);
    return result;
  }

  /// Raw 16 kHz mono 16-bit PCM to text. Null when nothing could be heard.
  Future<String?> transcribe(Uint8List pcm) async {
    if (pcm.length < 3200) return null; // under 0.1 s
    if (onGroq) return _transcribeOnGroq(pcm);
    if (!await ensureLoaded()) return null;
    return _locked(() async {
      final watch = Stopwatch()..start();
      String? text;
      try {
        final stt = _stt;
        if (stt != null) {
          // Moonshine hears 5 s at a time: split longer recordings.
          const chunk = 16000 * 2 * 5;
          final parts = <String>[];
          for (var i = 0; i < pcm.length; i += chunk) {
            final end = i + chunk > pcm.length ? pcm.length : i + chunk;
            parts.add((await stt.transcribe(Uint8List.sublistView(pcm, i, end))).trim());
          }
          text = parts.where((p) => p.isNotEmpty).join(' ');
        } else if (_model != null) {
          final session = await _model!.createSession(temperature: 0, topK: 1, maxOutputTokens: 120, enableAudioModality: true);
          try {
            await session.addQueryChunk(Message(text: transcribePrompt, isUser: true, audioBytes: wavFromPcm(pcm)));
            text = (await session.getResponse()).trim();
          } finally {
            await session.close();
          }
        }
      } on Object {
        text = null;
      }
      if (text != null && text.isEmpty) text = null;
      _log('transcribe', watch, text != null, audioSeconds: pcm.length / 32000);
      return text;
    });
  }

  /// The same as [transcribe], but Whisper on Groq (testing only).
  Future<String?> _transcribeOnGroq(Uint8List pcm) async {
    final watch = Stopwatch()..start();
    String? text;
    try {
      text = await groqTranscribe(wavFromPcm(pcm), language: aiLanguage);
    } on Object catch (e) {
      debugPrint('Groq: $e');
    }
    if (text != null && text.isEmpty) text = null;
    _log('transcribe', watch, text != null, audioSeconds: pcm.length / 32000);
    return text;
  }

  void _setStatus(AiStatus s, [String? why]) {
    status = s;
    note = why;
    notifyListeners();
  }
}

/// The first {...} object in [reply], or null.
Map<String, dynamic>? _firstJsonObject(String reply) {
  final start = reply.indexOf('{');
  final end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(reply.substring(start, end + 1));
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

/// A WAV file (16 kHz, mono, 16-bit) around raw PCM, for Gemma's audio input.
Uint8List wavFromPcm(Uint8List pcm) {
  final header = ByteData(44);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // mono
  header.setUint32(24, 16000, Endian.little);
  header.setUint32(28, 32000, Endian.little); // bytes per second
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...pcm]);
}
