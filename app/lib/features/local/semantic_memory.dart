import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Long-chat memory for on-device replies. The phone models only see the most recent messages;
/// this finds the older ones that are about the same thing as the new question, using the
/// bundled MiniLM sentence-embedding model (offline, ~25 MB).
class SemanticMemory {
  SemanticMemory._();
  static final instance = SemanticMemory._();

  static const _methods = MethodChannel('rabbit/local_llm');

  /// Embeddings already computed, keyed by text. Bounded so a long session can't grow it forever.
  final _cache = <String, Float32List>{};
  static const _cacheLimit = 2000;
  bool _broken = false;

  /// L2-normalized vectors for [texts], in order. Throws if the model can't run.
  Future<List<Float32List>> embed(List<String> texts) async {
    final missing = texts.where((t) => !_cache.containsKey(t)).toSet().toList();
    for (var i = 0; i < missing.length; i += 16) {
      final part = missing.sublist(i, math.min(i + 16, missing.length));
      final res = await _methods.invokeMapMethod<String, dynamic>('embed', {'texts': part});
      final dim = (res?['dim'] as num?)?.toInt() ?? 0;
      final flat = res?['vectors'];
      final values = flat is Float32List ? flat : Float32List.fromList([for (final v in (flat as List? ?? const [])) (v as num).toDouble()]);
      if (dim <= 0 || values.length != dim * part.length) throw StateError('Bad embedding result');
      for (var j = 0; j < part.length; j++) {
        if (_cache.length >= _cacheLimit) _cache.remove(_cache.keys.first);
        _cache[part[j]] = Float32List.sublistView(values, j * dim, (j + 1) * dim);
      }
    }
    return [for (final t in texts) _cache[t]!];
  }

  /// Picks up to [limit] of [older] messages most related to [question]. Returns an empty list if
  /// nothing is close enough, or if the memory model isn't available (it never blocks a reply).
  Future<List<Map<String, String>>> recall(String question, List<Map<String, String>> older, {int limit = 4}) async {
    if (_broken || older.isEmpty || question.trim().isEmpty) return const [];
    try {
      final texts = [question, for (final m in older) _clip(m['content'] ?? '')];
      final vecs = await embed(texts);
      final q = vecs.first;
      final scored = <(int, double)>[];
      for (var i = 0; i < older.length; i++) {
        scored.add((i, dot(q, vecs[i + 1])));
      }
      scored.sort((a, b) => b.$2.compareTo(a.$2));
      final picked = scored.where((s) => s.$2 >= minScore).take(limit).map((s) => s.$1).toList()..sort();
      return [for (final i in picked) older[i]];
    } on MissingPluginException {
      _broken = true;
      return const [];
    } on PlatformException catch (e) {
      if (e.code == 'unsupported' || e.code == 'missing') _broken = true;
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Cosine similarity below this is treated as unrelated (MiniLM, normalized vectors).
  static const minScore = 0.3;

  static double dot(Float32List a, Float32List b) {
    var s = 0.0;
    for (var i = 0; i < a.length && i < b.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  /// MiniLM reads at most ~256 words; the start of a message says what it's about.
  static String _clip(String s) => s.length > 1200 ? s.substring(0, 1200) : s;

  /// Formats recalled messages as a short note placed before the new question.
  static String note(List<Map<String, String>> recalled) {
    final b = StringBuffer('Earlier in this conversation (for context):\n');
    for (final m in recalled) {
      final who = m['role'] == 'user' ? 'User' : 'You';
      var text = (m['content'] ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.length > 600) text = '${text.substring(0, 600)}…';
      b.writeln('- $who: $text');
    }
    return b.toString();
  }
}
