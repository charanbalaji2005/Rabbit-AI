import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

class VoiceException implements Exception {
  VoiceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Offline voice, bundled in the APK (assets/models/voice):
///  * speech to text with Whisper Tiny (multilingual, int8 ONNX)
///  * text to speech with Piper (en_US lessac medium)
/// Both run with sherpa-onnx on background isolates; nothing leaves the phone.
class OfflineVoice {
  OfflineVoice._();
  static final OfflineVoice instance = OfflineVoice._();

  static const _methods = MethodChannel('rabbit/local_llm');

  /// Whisper reads at most 30 s at a time.
  static const maxRecording = Duration(seconds: 30);

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True while a reply is being read aloud.
  final ValueNotifier<bool> speaking = ValueNotifier(false);

  final _dirs = <String, Future<String>>{};

  /// Unpacks a voice model folder from the APK once (per app version) and returns its path.
  Future<String> _assetDir(String asset) => _dirs[asset] ??= () async {
        try {
          final path = await _methods.invokeMethod<String>('extractAssetDir', {'asset': asset});
          if (path == null) throw VoiceException('The voice model is missing from this build.');
          return path;
        } on PlatformException catch (e) {
          throw VoiceException(e.message ?? 'Couldn’t set up the voice model.');
        }
      }().catchError((Object e) {
        _dirs.remove(asset); // retry next time
        throw e;
      });

  // ---- Speech to text (Whisper) ----------------------------------------------------------

  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _micSub;
  BytesBuilder _pcm = BytesBuilder(copy: false);
  Timer? _limit;

  bool get listening => _recorder != null;

  /// Starts recording 16 kHz mono audio. [onLimit] fires if the 30 s limit stops it.
  Future<void> startListening({VoidCallback? onLimit}) async {
    if (!supported) throw VoiceException('Offline voice is available in the Android app.');
    if (_recorder != null) return;
    await stopSpeaking();
    final rec = AudioRecorder();
    if (!await rec.hasPermission()) {
      await rec.dispose();
      throw VoiceException('Allow microphone access to talk to Rabbit AI.');
    }
    unawaited(_assetDir('models/voice/asr').then((_) {}, onError: (_) {})); // unpack while the user speaks
    _pcm = BytesBuilder(copy: false);
    final stream = await rec.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      autoGain: true,
      noiseSuppress: true,
    ));
    _recorder = rec;
    _micSub = stream.listen(_pcm.add);
    _limit = Timer(maxRecording, () => onLimit?.call());
  }

  /// Stops recording and returns what was said ('' for silence or a very short tap).
  Future<String> stopAndTranscribe() async {
    final rec = _recorder;
    if (rec == null) return '';
    _recorder = null;
    _limit?.cancel();
    await rec.stop();
    await _micSub?.cancel();
    await rec.dispose();
    final bytes = _pcm.takeBytes();
    if (bytes.length < 16000 * 2 * 0.4) return ''; // under 0.4 s
    final dir = await _assetDir('models/voice/asr');
    try {
      return await Isolate.run(() => _transcribe(dir, bytes));
    } catch (e) {
      throw VoiceException('Couldn’t recognise speech: $e');
    }
  }

  /// Stops recording without transcribing.
  Future<void> cancelListening() async {
    final rec = _recorder;
    _recorder = null;
    _limit?.cancel();
    if (rec == null) return;
    await rec.cancel();
    await _micSub?.cancel();
    await rec.dispose();
  }

  static String _transcribe(String dir, Uint8List bytes) {
    sherpa.initBindings();
    final data = ByteData.sublistView(bytes);
    final samples = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    final recognizer = sherpa.OfflineRecognizer(sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: '$dir/tiny-encoder.int8.onnx',
          decoder: '$dir/tiny-decoder.int8.onnx',
          task: 'transcribe', // language '' = detect it
        ),
        tokens: '$dir/tiny-tokens.txt',
        modelType: 'whisper',
        numThreads: 2,
        debug: false,
      ),
    ));
    try {
      final stream = recognizer.createStream();
      stream.acceptWaveform(samples: samples, sampleRate: 16000);
      recognizer.decode(stream);
      final text = recognizer.getResult(stream).text;
      stream.free();
      return cleanTranscript(text);
    } finally {
      recognizer.free();
    }
  }

  /// Whisper marks non-speech as "[BLANK_AUDIO]", "(music)" and similar; those aren't words.
  @visibleForTesting
  static String cleanTranscript(String text) =>
      text.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  // ---- Text to speech (Piper) ------------------------------------------------------------

  int _speakToken = 0;
  Isolate? _ttsIsolate;

  /// Reads [text] aloud (Markdown and code are skipped). Returns when it's done or stopped.
  Future<void> speak(String text) async {
    if (!supported) throw VoiceException('Offline voice is available in the Android app.');
    await stopSpeaking();
    final token = ++_speakToken;
    final sentences = speechChunks(text);
    if (sentences.isEmpty) return;
    speaking.value = true;
    final port = ReceivePort();
    var started = false;
    String? error;
    try {
      final dir = await _assetDir('models/voice/tts');
      if (token != _speakToken) return;
      _ttsIsolate = await Isolate.spawn(_ttsWorker, [port.sendPort, dir, sentences]);
      await for (final msg in port) {
        if (token != _speakToken) break;
        if (msg is List && msg.isNotEmpty && msg[0] == 'rate') {
          await _methods.invokeMethod<void>('audioStart', {'sampleRate': msg[1]});
          started = true;
        } else if (msg is Float32List) {
          if (started && msg.isNotEmpty) await _methods.invokeMethod<void>('audioWrite', {'samples': msg});
        } else if (msg is List && msg.isNotEmpty && msg[0] == 'error') {
          error = msg[1] as String?;
          break;
        } else if (msg == 'done') {
          break;
        }
      }
      if (token == _speakToken && started) await _methods.invokeMethod<void>('audioFinish');
    } finally {
      port.close();
      _ttsIsolate?.kill(priority: Isolate.immediate);
      _ttsIsolate = null;
      if (token == _speakToken) speaking.value = false;
    }
    if (error != null) throw VoiceException('Couldn’t read this aloud: $error');
  }

  Future<void> stopSpeaking() async {
    if (!speaking.value && _ttsIsolate == null) return;
    _speakToken++;
    _ttsIsolate?.kill(priority: Isolate.immediate);
    _ttsIsolate = null;
    speaking.value = false;
    try {
      await _methods.invokeMethod<void>('audioStop');
    } catch (_) {}
  }

  static void _ttsWorker(List<Object> args) {
    final send = args[0] as SendPort;
    final dir = args[1] as String;
    final sentences = (args[2] as List).cast<String>();
    try {
      sherpa.initBindings();
      final tts = sherpa.OfflineTts(sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          vits: sherpa.OfflineTtsVitsModelConfig(
            model: '$dir/en_US-lessac-medium.onnx',
            tokens: '$dir/tokens.txt',
            dataDir: '$dir/espeak-ng-data',
          ),
          numThreads: 2,
          debug: false,
        ),
      ));
      send.send(['rate', tts.sampleRate]);
      for (final s in sentences) {
        send.send(tts.generate(text: s).samples);
      }
      tts.free();
      send.send('done');
    } catch (e) {
      send.send(['error', '$e']);
    }
  }

  /// Turns a Markdown reply into short, speakable chunks (sentences, merged up to ~240 chars).
  @visibleForTesting
  static List<String> speechChunks(String markdown, {int maxChars = 2400}) {
    var t = markdown
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ') // code blocks aren't read out
        .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1] ?? '')
        .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1] ?? '') // links, images
        .replaceAllMapped(RegExp(r'\\boxed\{([^}]*)\}'), (m) => m[1] ?? '')
        .replaceAll(RegExp(r'\\[\(\)\[\]]|\$\$?'), ' ') // LaTeX delimiters
        .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>|[-*+]|\d+[.)])\s+', multiLine: true), '')
        .replaceAll(RegExp(r'[*_~#|]'), ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ');
    if (t.length > maxChars) t = '${t.substring(0, maxChars)}…';
    final parts = t.split(RegExp(r'(?<=[.!?…])\s+|\n+')).map((s) => s.trim()).where((s) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(s));
    final out = <String>[];
    for (final p in parts) {
      // The first sentence stays on its own so speech starts as soon as possible.
      if (out.length >= 2 && out.last.length + p.length < 240) {
        out[out.length - 1] = '${out.last} $p';
      } else {
        out.add(p);
      }
    }
    return out;
  }
}
