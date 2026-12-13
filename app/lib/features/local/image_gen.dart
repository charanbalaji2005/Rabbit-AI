import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ImageGenException implements Exception {
  ImageGenException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// Offline image generation with the Stable Diffusion model bundled in the APK
/// (assets/models/image: SDXS-512, a one-step distilled SD 1.5), run by stable-diffusion.cpp on
/// the phone's CPU. The folder's config.json holds the settings the model needs.
class LocalImageGen extends ChangeNotifier {
  LocalImageGen._();
  static final LocalImageGen instance = LocalImageGen._();

  static const _methods = MethodChannel('rabbit/image_gen');
  static const _events = EventChannel('rabbit/image_gen/events');
  static const _llm = MethodChannel('rabbit/local_llm');

  /// Used when the model folder has no config.json: SD 1.5 at its native 512 px.
  static const defaultSize = 512;
  static const defaultSteps = 16;
  static const defaultCfg = 7.0;

  bool get platformSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// loading | preparing | sampling | decoding | done (null when idle).
  String? stage;
  int step = 0, steps = 0;
  double? progress;
  bool busy = false;

  StreamSubscription<dynamic>? _sub;
  Future<String>? _modelDir;

  void _listen() {
    _sub ??= _events.receiveBroadcastStream().listen((e) {
      if (e is! Map || e['type'] != 'progress') return;
      stage = e['stage'] as String?;
      step = (e['step'] as num?)?.toInt() ?? step;
      steps = (e['steps'] as num?)?.toInt() ?? steps;
      progress = (e['progress'] as num?)?.toDouble();
      notifyListeners();
    }, onError: (_) {});
  }

  /// "Drawing… step 4 of 16" style text for the chat.
  String get statusText => switch (stage) {
        'loading' => 'Loading the image model',
        'sampling' when steps > 1 => 'Drawing… step ${step.clamp(0, steps)} of $steps',
        'sampling' => 'Drawing…',
        'decoding' => 'Finishing the image',
        'done' => 'Done',
        _ => 'Preparing the image model',
      };

  Future<String> _dir() => _modelDir ??= () async {
        try {
          final p = await _llm.invokeMethod<String>('extractAssetDir', {'asset': 'models/image'});
          if (p == null) throw ImageGenException('missing', 'The image model is missing from this build.');
          return p;
        } on PlatformException catch (e) {
          throw ImageGenException(e.code, e.message ?? 'Couldn’t set up the image model.');
        }
      }().catchError((Object e) {
        _modelDir = null;
        throw e;
      });

  /// The bundled model's settings (config.json next to the weights), or SD 1.5 defaults.
  static Future<Map<String, dynamic>> _config(String dir) async {
    try {
      final f = File('$dir/config.json');
      if (await f.exists()) return Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
    } catch (_) {}
    return const {};
  }

  /// Generates an image for [prompt] and returns the PNG's path in app storage. Size, steps and
  /// guidance default to what the bundled model needs.
  Future<String> generate({
    required String prompt,
    int? width,
    int? height,
    int? steps,
    double? cfg,
    int seed = -1,
  }) async {
    if (!platformSupported) throw ImageGenException('unsupported', 'Image generation is available in the Android app.');
    _listen();
    busy = true;
    stage = 'preparing';
    step = 0;
    progress = null;
    notifyListeners();
    try {
      final dir = await _dir();
      final c = await _config(dir);
      final size = (c['size'] as num?)?.toInt() ?? defaultSize;
      width ??= size;
      height ??= size;
      steps ??= (c['steps'] as num?)?.toInt() ?? defaultSteps;
      cfg ??= (c['cfg'] as num?)?.toDouble() ?? defaultCfg;
      this.steps = steps;
      final path = await _methods.invokeMethod<String>('generate', {
        'modelDir': dir,
        'prompt': prompt,
        'width': width,
        'height': height,
        'steps': steps,
        'cfg': cfg,
        'seed': seed,
      });
      if (path == null) throw ImageGenException('generate_failed', 'Image generation failed.');
      return path;
    } on PlatformException catch (e) {
      throw ImageGenException(e.code, e.message ?? 'Image generation failed.');
    } on MissingPluginException {
      throw ImageGenException('unsupported', 'This build has no image engine.');
    } finally {
      busy = false;
      stage = null;
      notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!platformSupported) return;
    try {
      await _methods.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  Future<void> unload() async {
    if (!platformSupported) return;
    try {
      await _methods.invokeMethod<void>('unload');
    } catch (_) {}
  }
}
