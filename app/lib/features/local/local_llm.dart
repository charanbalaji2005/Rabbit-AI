import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Provider id used by [ChatTarget] for models that run on the phone.
const kLocalProvider = 'local';

/// A compressed model bundled inside the APK (assets/models/manifest.json).
class LocalModel {
  const LocalModel({
    required this.id,
    required this.name,
    required this.file,
    this.description = '',
    this.parameters = '',
    this.quantization = '',
    this.sizeBytes = 0,
    this.originalSizeBytes = 0,
    this.contextLength = 4096,
    this.minRamGb = 0,
    this.license = '',
    this.licenseUrl = '',
    this.isDefault = false,
    this.bundled = false,
    this.extracted = false,
    this.loaded = false,
    this.downloadable = false,
    this.downloading = false,
    this.downloadedBytes = 0,
    this.generation = const {},
  });

  final String id, name, file, description, parameters, quantization, license, licenseUrl;
  final int sizeBytes, originalSizeBytes, contextLength;
  final num minRamGb;
  final bool isDefault, bundled, extracted, loaded;

  /// Not inside the APK: offered for download in the app. [extracted] means it's downloaded.
  final bool downloadable, downloading;

  /// Bytes of a partial download kept on the phone (resumed on the next download).
  final int downloadedBytes;

  /// Per-model generation settings from the manifest (temperature, maxTokens, reasoning...).
  final Map<String, dynamic> generation;

  /// On the phone and ready to load: built into the APK, or downloaded.
  bool get available => bundled || (downloadable && extracted);

  /// Writes its reasoning inside `<think>…</think>` before the answer (DeepSeek R1).
  bool get reasoning => generation['reasoning'] == true;

  /// False for models trained without a system prompt (DeepSeek R1 recommends none).
  bool get usesSystemPrompt => generation['systemPrompt'] != false;

  /// Shown in pickers: "Qwen2.5 1.5B · Q4_K_M · 1.1 GB".
  String get subtitle => [if (quantization.isNotEmpty) quantization, if (sizeBytes > 0) formatBytes(sizeBytes)].join(' · ');

  factory LocalModel.fromMap(Map m) => LocalModel(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? m['id'] as String,
        file: (m['file'] as String?) ?? '',
        description: (m['description'] as String?) ?? '',
        parameters: (m['parameters'] as String?) ?? '',
        quantization: (m['quantization'] as String?) ?? '',
        sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
        originalSizeBytes: (m['originalSizeBytes'] as num?)?.toInt() ?? 0,
        contextLength: (m['contextLength'] as num?)?.toInt() ?? 4096,
        minRamGb: (m['minRamGb'] as num?) ?? 0,
        license: (m['license'] as String?) ?? '',
        licenseUrl: (m['licenseUrl'] as String?) ?? '',
        isDefault: (m['default'] as bool?) ?? false,
        bundled: (m['bundled'] as bool?) ?? false,
        extracted: (m['extracted'] as bool?) ?? false,
        loaded: (m['loaded'] as bool?) ?? false,
        downloadable: (m['downloadable'] as bool?) ?? false,
        downloading: (m['downloading'] as bool?) ?? false,
        downloadedBytes: (m['downloadedBytes'] as num?)?.toInt() ?? 0,
        generation: m['generation'] is Map ? Map<String, dynamic>.from(m['generation'] as Map) : const {},
      );
}

class LocalStatus {
  const LocalStatus({this.supported = false, this.unsupportedReason, this.models = const [], this.loadedId, this.loadedInfo, this.device = const {}});
  final bool supported;
  final String? unsupportedReason;
  final List<LocalModel> models;
  final String? loadedId;
  final Map<String, dynamic>? loadedInfo;
  final Map<String, dynamic> device;

  List<LocalModel> get usable => supported ? models.where((m) => m.available).toList() : const [];

  /// Optional models the user can still download.
  List<LocalModel> get downloadable => supported ? models.where((m) => m.downloadable && !m.extracted).toList() : const [];
  LocalModel? get defaultModel => usable.where((m) => m.isDefault).firstOrNull ?? usable.where((m) => m.bundled).firstOrNull ?? usable.firstOrNull;
  int get totalRamBytes => (device['totalRamBytes'] as num?)?.toInt() ?? 0;

  factory LocalStatus.fromMap(Map m) => LocalStatus(
        supported: (m['supported'] as bool?) ?? false,
        unsupportedReason: m['unsupportedReason'] as String?,
        models: ((m['models'] as List?) ?? const []).map((e) => LocalModel.fromMap(e as Map)).toList(),
        loadedId: m['loadedId'] as String?,
        loadedInfo: m['loadedInfo'] is Map ? Map<String, dynamic>.from(m['loadedInfo'] as Map) : null,
        device: m['device'] is Map ? Map<String, dynamic>.from(m['device'] as Map) : const {},
      );
}

/// Measured numbers from the last on-device reply (never estimated).
class LocalGenStats {
  const LocalGenStats(this.raw);
  final Map<String, dynamic> raw;
  int get promptTokens => (raw['promptTokens'] as num?)?.toInt() ?? 0;
  int get reusedTokens => (raw['reusedTokens'] as num?)?.toInt() ?? 0;
  int get genTokens => (raw['genTokens'] as num?)?.toInt() ?? 0;
  int get droppedMessages => (raw['droppedMessages'] as num?)?.toInt() ?? 0;
  double get tokensPerSecond => (raw['tokensPerSecond'] as num?)?.toDouble() ?? 0;
  double get promptMs => (raw['promptMs'] as num?)?.toDouble() ?? 0;
  String get stopReason => (raw['stopReason'] as String?) ?? '';
}

class LocalLlmException implements Exception {
  LocalLlmException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// Splits a reasoning model's output (DeepSeek R1) into its thinking and its answer at
/// `</think>`. The chat template may open `<think>` itself, so the stream can start inside the
/// thinking with no opening tag.
class ThinkSplitter {
  final _raw = StringBuffer();
  String thinking = '';
  String answer = '';

  void add(String piece) {
    _raw.write(piece);
    final s = _raw.toString();
    final end = s.indexOf('</think>');
    if (end < 0) {
      thinking = _strip(s);
      answer = '';
    } else {
      thinking = _strip(s.substring(0, end));
      answer = s.substring(end + '</think>'.length).trimLeft();
    }
  }

  static String _strip(String s) {
    var t = s.trimLeft();
    if (t.startsWith('<think>')) t = t.substring('<think>'.length);
    return t.trim();
  }
}

/// A reply being generated: [text] streams pieces as they're produced, [done] completes with stats.
class LocalGeneration {
  LocalGeneration(this.text, this.done);
  final Stream<String> text;
  final Future<LocalGenStats> done;
}

String formatBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).round()} MB';
  return '${(b / 1024).round()} KB';
}

/// Runs the bundled, compressed model with llama.cpp on the phone's CPU (Android only).
/// No network: the weights ship inside the APK and are copied once to app storage.
class LocalLlm extends ChangeNotifier {
  LocalLlm._();
  static final LocalLlm instance = LocalLlm._();

  static const _methods = MethodChannel('rabbit/local_llm');
  static const _events = EventChannel('rabbit/local_llm/events');
  static const _prefModel = 'local_model_id';
  static const _prefProfile = 'local_perf_profile';

  /// The native engine exists only in the Android build.
  bool get platformSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  LocalStatus? status;

  /// Model being copied out of the APK, and how far along (0..1).
  String? preparingId;
  double? prepareProgress;
  String? loadingId;
  String? lastError;
  LocalGenStats? lastStats;

  /// Optional models downloading now: id -> progress (0..1, null when the size is unknown).
  final downloadProgress = <String, double?>{};
  final downloadReceived = <String, int>{};

  /// Why the last download of a model stopped (null when it finished).
  final downloadErrors = <String, String?>{};

  bool isDownloading(String id) => downloadProgress.containsKey(id);

  /// Downloads an optional model into app storage (resumes a partial download, verifies the
  /// SHA-256). Progress arrives through [downloadProgress]. Throws [LocalLlmException].
  Future<void> download(String id) async {
    if (!platformSupported || isDownloading(id)) return;
    if (!_pluginOk) await refresh();
    _listen();
    downloadProgress[id] = null;
    downloadErrors.remove(id);
    notifyListeners();
    try {
      await _methods.invokeMethod<String>('download', {'id': id});
    } on PlatformException catch (e) {
      throw LocalLlmException(e.code, e.message ?? 'The download failed.');
    } on MissingPluginException {
      throw LocalLlmException('unsupported', 'This build has no on-device AI engine.');
    } finally {
      downloadProgress.remove(id);
      await refresh();
    }
  }

  /// Pauses a download; the part already downloaded is kept and resumed next time.
  Future<void> cancelDownload(String id) async {
    if (!platformSupported) return;
    try {
      await _methods.invokeMethod<void>('cancelDownload', {'id': id});
    } catch (_) {}
  }

  StreamSubscription<dynamic>? _eventsSub;
  final _streams = <String, StreamController<String>>{};
  Future<LocalStatus>? _statusFuture;
  final _loads = <String, Future<Map<String, dynamic>>>{};

  /// True once the native plugin answered; events are only subscribed then (a missing
  /// plugin, e.g. in widget tests, would otherwise report an error).
  bool _pluginOk = false;

  void _listen() {
    if (!platformSupported || !_pluginOk) return;
    _eventsSub ??= _events.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
  }

  void _onEvent(dynamic e) {
    if (e is! Map) return;
    switch (e['type']) {
      case 'token':
        _streams[e['requestId']]?.add((e['text'] as String?) ?? '');
      case 'prepare':
        preparingId = (e['done'] == true) ? null : e['id'] as String?;
        prepareProgress = (e['progress'] as num?)?.toDouble();
        notifyListeners();
      case 'download':
        final id = e['id'] as String?;
        if (id == null) break;
        if (e['done'] == true) {
          downloadProgress.remove(id);
          downloadErrors[id] = e['error'] as String?;
          refresh();
        } else {
          downloadErrors.remove(id);
          downloadProgress[id] = (e['progress'] as num?)?.toDouble();
          downloadReceived[id] = (e['received'] as num?)?.toInt() ?? 0;
          notifyListeners();
        }
      case 'loaded':
        refresh();
      case 'unloaded':
        refresh();
    }
  }

  Future<LocalStatus> refresh() {
    if (!platformSupported) {
      return Future.value(status = const LocalStatus(unsupportedReason: 'On-device AI is available in the Android app.'));
    }
    return _statusFuture ??= () async {
      try {
        final m = await _methods.invokeMapMethod<String, dynamic>('status');
        status = LocalStatus.fromMap(m ?? const {});
        _pluginOk = true;
        _listen();
      } on PlatformException catch (e) {
        status = LocalStatus(unsupportedReason: e.message);
      } on MissingPluginException {
        status = const LocalStatus(unsupportedReason: 'This build has no on-device AI engine.');
      } finally {
        _statusFuture = null;
      }
      notifyListeners();
      return status!;
    }();
  }

  /// The model new chats use: the user's pick if it's still bundled, else the build's default.
  Future<LocalModel?> preferredModel() async {
    final s = status ?? await refresh();
    final id = (await SharedPreferences.getInstance()).getString(_prefModel);
    return s.usable.where((m) => m.id == id).firstOrNull ?? s.defaultModel;
  }

  Future<void> setPreferred(String id) async => (await SharedPreferences.getInstance()).setString(_prefModel, id);

  /// eco | balanced | performance | adaptive
  Future<String> profile() async => (await SharedPreferences.getInstance()).getString(_prefProfile) ?? 'adaptive';

  Future<void> setProfile(String p) async {
    (await SharedPreferences.getInstance()).setString(_prefProfile, p);
    final loaded = status?.loadedId;
    if (loaded != null) await ensureLoaded(loaded, reload: true);
  }

  LocalModel? modelById(String id) => status?.models.where((m) => m.id == id).firstOrNull;

  /// Copies the bundled model to app storage (first run only). Safe to call any time.
  Future<void> prepare(String id) async {
    if (!platformSupported) return;
    if (!_pluginOk) await refresh();
    _listen();
    try {
      await _methods.invokeMethod<String>('prepare', {'id': id});
    } on PlatformException catch (e) {
      throw LocalLlmException(e.code, e.message ?? 'Couldn’t set up the on-device model.');
    } on MissingPluginException {
      throw LocalLlmException('unsupported', 'This build has no on-device AI engine.');
    } finally {
      if (preparingId == id) preparingId = null;
      notifyListeners();
    }
  }

  /// Called at startup: unpacks the default model in the background so the first chat is quick.
  Future<void> warmUp() async {
    if (!platformSupported) return;
    try {
      final m = await preferredModel();
      if (m != null && !m.extracted) await prepare(m.id);
      await refresh();
    } catch (_) {/* reported again when a chat needs the model */}
  }

  Future<Map<String, dynamic>> ensureLoaded(String id, {bool reload = false}) {
    if (!platformSupported) throw LocalLlmException('unsupported', 'On-device AI is available in the Android app.');
    if (!reload && status?.loadedId == id && status?.loadedInfo != null) return Future.value(status!.loadedInfo!);
    return _loads[id] ??= () async {
      if (!_pluginOk) await refresh();
      _listen();
      loadingId = id;
      lastError = null;
      notifyListeners();
      try {
        final info = await _methods.invokeMapMethod<String, dynamic>('load', {'id': id, 'profile': await profile()});
        await refresh();
        return info ?? const <String, dynamic>{};
      } on PlatformException catch (e) {
        lastError = e.message;
        throw LocalLlmException(e.code, e.message ?? 'Couldn’t load the on-device model.');
      } on MissingPluginException {
        throw LocalLlmException('unsupported', 'This build has no on-device AI engine.');
      } finally {
        loadingId = null;
        _loads.remove(id);
        notifyListeners();
      }
    }();
  }

  Future<void> unload() async {
    if (!platformSupported) return;
    await _methods.invokeMethod<void>('unload');
    await refresh();
  }

  /// Frees the storage used by the unpacked copy; the model stays in the APK and is unpacked again on next use.
  Future<void> deleteExtracted(String id) async {
    await _methods.invokeMethod<void>('deleteExtracted', {'id': id});
    await refresh();
  }

  Future<Map<String, dynamic>> deviceInfo() async =>
      platformSupported ? (await _methods.invokeMapMethod<String, dynamic>('device')) ?? const {} : const {};

  /// System prompt for on-device chats. It's the start of every prompt, so the engine keeps it in
  /// its KV cache between replies; keep it identical across calls (it only changes once a day).
  static String systemPrompt() {
    final now = DateTime.now();
    final date = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return 'You are Rabbit AI, a helpful assistant running entirely on the user\'s phone, offline. Today is $date. '
        'Answer clearly and concisely, and use Markdown (lists, code blocks) when it helps. '
        'You cannot browse the web, open files or see images, and you don\'t know about events after your training data; '
        'say so briefly when it matters instead of guessing.';
  }

  final _primed = <String>{};

  /// Loads [modelId] and runs the system prompt through it once, in the background, so the first
  /// reply starts fast: every weight gets read from storage into RAM, and the system prompt is
  /// already in the KV cache (the engine reuses the shared prompt prefix). Safe to call often.
  Future<void> prime(String modelId) async {
    if (!platformSupported) return;
    final key = '$modelId|${systemPrompt()}';
    try {
      await ensureLoaded(modelId);
      if (_primed.contains(key)) return;
      _primed.add(key);
      final withSystem = modelById(modelId)?.usesSystemPrompt ?? true;
      await _methods.invokeMapMethod<String, dynamic>('generate', {
        'requestId': 'prime',
        'messages': [
          if (withSystem) {'role': 'system', 'content': systemPrompt()},
          {'role': 'user', 'content': 'Hi'},
        ],
        'temperature': 0.0,
        'maxTokens': 1,
      });
    } catch (_) {
      _primed.remove(key); // retried on the next call; real errors are shown when the user sends
    }
  }

  /// Generates a reply to [messages] (role: system | user | assistant).
  LocalGeneration generate({
    required String modelId,
    required List<Map<String, String>> messages,
    double temperature = 0.7,
    double topP = 0.9,
    int topK = 40,
    double minP = 0.05,
    double repeatPenalty = 1.1,
    int maxTokens = 768,
  }) {
    final requestId = 'g${DateTime.now().microsecondsSinceEpoch}';
    final ctrl = StreamController<String>();
    _streams[requestId] = ctrl;
    final done = () async {
      try {
        await ensureLoaded(modelId);
        final res = await _methods.invokeMapMethod<String, dynamic>('generate', {
          'requestId': requestId,
          'messages': messages,
          'temperature': temperature,
          'topP': topP,
          'topK': topK,
          'minP': minP,
          'repeatPenalty': repeatPenalty,
          'maxTokens': maxTokens,
        });
        // Token events and the result travel on different channels; let queued tokens land first.
        await Future<void>.delayed(const Duration(milliseconds: 16));
        final stats = LocalGenStats(res ?? const {});
        lastStats = stats;
        notifyListeners();
        return stats;
      } on PlatformException catch (e) {
        throw LocalLlmException(e.code, e.message ?? 'The on-device model stopped unexpectedly.');
      } on MissingPluginException {
        throw LocalLlmException('unsupported', 'This build has no on-device AI engine.');
      } finally {
        _streams.remove(requestId);
        await ctrl.close();
      }
    }();
    return LocalGeneration(ctrl.stream, done);
  }

  Future<void> cancel() async {
    if (!platformSupported) return;
    try {
      await _methods.invokeMethod<void>('cancel');
    } catch (_) {}
  }
}

final localLlmProvider = ChangeNotifierProvider<LocalLlm>((_) => LocalLlm.instance);
