import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';
import '../../core/util.dart';
import '../../widgets/dot_face.dart';
import '../agents/agents_repository.dart';
import '../local/image_gen.dart';
import '../local/semantic_memory.dart';
import '../local/local_llm.dart';

/// Either an agent (which brings its own model) or a raw provider/model.
class ChatTarget {
  const ChatTarget({this.agentId, this.agentName, this.agentColor, this.avatarStyle, required this.provider, required this.model, required this.label});
  final String? agentId, agentName, agentColor, avatarStyle;
  final String provider, model, label;
  bool get isAgent => agentId != null;

  factory ChatTarget.agent(Agent a) =>
      ChatTarget(agentId: a.id, agentName: a.name, agentColor: a.color, avatarStyle: a.avatarStyle, provider: a.provider, model: a.model, label: a.name);
  factory ChatTarget.model(CatalogModel m) => ChatTarget(provider: m.provider, model: m.id, label: m.name);

  /// A compressed model bundled in the APK, run on the phone with no network.
  factory ChatTarget.local(LocalModel m) => ChatTarget(provider: kLocalProvider, model: m.id, label: '${m.name} · On-device');

  bool get isLocal => provider == kLocalProvider;

  Map<String, dynamic> toJson() =>
      {'agentId': agentId, 'agentName': agentName, 'agentColor': agentColor, 'avatarStyle': avatarStyle, 'provider': provider, 'model': model, 'label': label};
  factory ChatTarget.fromJson(Map<String, dynamic> j) => ChatTarget(
        agentId: j['agentId'] as String?,
        agentName: j['agentName'] as String?,
        agentColor: j['agentColor'] as String?,
        avatarStyle: j['avatarStyle'] as String?,
        provider: j['provider'] as String,
        model: j['model'] as String,
        label: j['label'] as String,
      );

  // v2: earlier builds saved automatic picks too, which pinned users to whatever model
  // happened to be first. Only explicit choices are saved now, so the old value is ignored.
  static const _prefKey = 'last_chat_target_v2';
  static Future<ChatTarget?> loadLast() async {
    final raw = (await SharedPreferences.getInstance()).getString(_prefKey);
    if (raw == null) return null;
    try {
      return ChatTarget.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAsLast() async => (await SharedPreferences.getInstance()).setString(_prefKey, jsonEncode(toJson()));
}

class WebSource {
  const WebSource(this.id, this.title, this.url, {this.snippet = '', this.favicon, String? domain}) : _domain = domain;
  final String id, title, url, snippet;
  final String? favicon;
  final String? _domain;
  String get domain => _domain ?? Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url;
}

/// A backend tool the message triggered (decided from what the user typed).
class ToolUse {
  const ToolUse(this.name, {this.url, this.modifier});
  final String name;
  final String? url, modifier;
}

/// A GitHub repository returned by the repo-search tool.
class RepoItem {
  const RepoItem({required this.fullName, required this.url, this.description, this.stars = 0, this.language, this.updated = '', this.avatar, this.topics = const [], this.license});
  final String fullName, url, updated;
  final String? description, language, avatar, license;
  final int stars;
  final List<String> topics;
  factory RepoItem.fromJson(Map j) => RepoItem(
        fullName: j['fullName'] as String,
        url: j['url'] as String,
        description: j['description'] as String?,
        stars: (j['stars'] as num?)?.toInt() ?? 0,
        language: j['language'] as String?,
        updated: (j['updated'] as String?) ?? '',
        avatar: j['avatar'] as String?,
        topics: ((j['topics'] as List?) ?? const []).cast<String>(),
        license: j['license'] as String?,
      );
}

/// What a reply was grounded on, and anything the agent learned from the message.
class MsgSources {
  const MsgSources({this.knowledge = const [], this.web = const [], this.learned = const [], this.note, this.searchQuery, this.searchDecidedBy, this.repos = const [], this.repoQuery, this.repoError, this.repoBroadened = false});
  final List<RepoItem> repos;
  final String? repoQuery, repoError;
  final bool repoBroadened;
  final List<String> knowledge;
  final List<WebSource> web;
  final List<String> learned;
  final String? note, searchQuery, searchDecidedBy;
  bool get isEmpty => knowledge.isEmpty && web.isEmpty && learned.isEmpty && note == null && searchQuery == null && repoQuery == null;

  factory MsgSources.fromJson(Map<String, dynamic> j) => MsgSources(
        knowledge: ((j['knowledge'] as List?) ?? const []).map((k) => (k as Map)['title'] as String).toList(),
        web: ((j['web'] as List?) ?? const []).map((w) {
          final m = w as Map;
          return WebSource(m['id'] as String, m['title'] as String, m['url'] as String,
              snippet: (m['snippet'] as String?) ?? '', favicon: m['favicon'] as String?, domain: m['domain'] as String?);
        }).toList(),
        learned: ((j['learned'] as List?) ?? const []).cast<String>(),
        note: j['note'] as String?,
        searchQuery: (j['search'] as Map?)?['query'] as String?,
        searchDecidedBy: (j['search'] as Map?)?['decidedBy'] as String?,
        repos: ((j['repos'] as List?) ?? const []).map((r) => RepoItem.fromJson(r as Map)).toList(),
        repoQuery: (j['repoSearch'] as Map?)?['query'] as String?,
        repoError: (j['repoSearch'] as Map?)?['error'] as String?,
        repoBroadened: ((j['repoSearch'] as Map?)?['broadened'] as bool?) ?? false,
      );
}

/// A file attached to a message.
class MsgFile {
  const MsgFile({required this.id, required this.name, required this.kind, required this.size, this.mime = ''});
  final String id, name, kind, mime;
  final int size;
  factory MsgFile.fromJson(Map<String, dynamic> j) =>
      MsgFile(id: j['id'] as String, name: j['name'] as String, kind: (j['kind'] as String?) ?? 'document', size: (j['size'] as num?)?.toInt() ?? 0, mime: (j['mime'] as String?) ?? '');
}

class ChatMsg {
  ChatMsg({this.id, required this.role, this.content = '', this.status = 'complete', this.feedback = 0, this.model, this.error, this.sources, this.tool, DateTime? createdAt, this.files = const []})
      : createdAt = createdAt ?? DateTime.now();
  String? id;
  final String role;
  String content;

  /// thinking | streaming | complete | stopped | error
  String status;
  int feedback;
  String? model;
  String? error;
  MsgSources? sources;
  ToolUse? tool;

  /// Replaces "Thinking" while the on-device model is being set up ("Loading the on-device model…").
  String? progress;

  /// A reasoning model's thinking, shown collapsed above the answer (not saved or sent back).
  String? reasoning;

  /// A picture made on the phone (PNG in app storage), shown above [content].
  String? imagePath;
  final DateTime createdAt;
  List<MsgFile> files;

  bool get isUser => role == 'user';

  factory ChatMsg.fromJson(Map<String, dynamic> j) => ChatMsg(
        id: j['id'] as String,
        role: j['role'] as String,
        content: (j['content'] as String?) ?? '',
        status: (j['status'] as String?) == 'streaming' ? 'stopped' : (j['status'] as String? ?? 'complete'),
        feedback: (j['feedback'] as num?)?.toInt() ?? 0,
        model: j['model'] as String?,
        createdAt: parseDate(j['createdAt']),
        files: ((j['attachments'] as List?) ?? const []).map((f) => MsgFile.fromJson(Map<String, dynamic>.from(f as Map))).toList(),
        sources: (j['usage'] is Map && (j['usage'] as Map)['sources'] is Map)
            ? MsgSources.fromJson(Map<String, dynamic>.from((j['usage'] as Map)['sources'] as Map))
            : null,
        tool: (j['usage'] is Map && (j['usage'] as Map)['tool'] is Map)
            ? ToolUse(((j['usage'] as Map)['tool'] as Map)['name'] as String, url: ((j['usage'] as Map)['tool'] as Map)['url'] as String?)
            : null,
      );
}

/// Drafts survive switching conversations within a session.
final Map<String, String> chatDrafts = {};

class ChatController extends ChangeNotifier {
  ChatController(this._api, {this.conversationId});
  final ApiClient _api;
  String? conversationId;
  String? title;
  ChatTarget? target;
  final List<ChatMsg> messages = [];
  bool loading = false;
  String? loadError;

  /// Incognito chats are never stored server-side and the agent doesn't learn from them.
  bool incognito = false;

  /// True when the server reported this conversation is locked and needs a PIN unlock.
  bool lockedOut = false;
  bool locked = false;
  http.Client? _client;
  bool _stopRequested = false;
  bool _disposed = false;

  bool _localRunning = false;

  bool get isStreaming => _client != null || _localRunning;

  /// On-device chats live only in this screen: they aren't sent to the server or saved to History.
  bool get isLocal => target?.isLocal ?? false;

  FaceMood get mood {
    if (messages.isEmpty) return FaceMood.idle;
    final last = messages.last;
    if (last.isUser) return FaceMood.idle;
    return switch (last.status) {
      'thinking' => FaceMood.thinking,
      'streaming' => FaceMood.speaking,
      'error' => FaceMood.error,
      _ => last.feedback == 1 ? FaceMood.happy : FaceMood.idle,
    };
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    final id = conversationId;
    if (id == null) return;
    loading = true;
    loadError = null;
    lockedOut = false;
    _notify();
    try {
      final data = await _api.get('/v1/conversations/$id/messages') as Map;
      final conv = Map<String, dynamic>.from(data['conversation'] as Map);
      title = conv['title'] as String?;
      locked = (conv['locked'] as bool?) ?? false;
      messages
        ..clear()
        ..addAll((data['messages'] as List).map((m) => ChatMsg.fromJson(Map<String, dynamic>.from(m as Map))));
      target ??= ChatTarget(
        agentId: conv['agentId'] as String?,
        provider: conv['provider'] as String,
        model: conv['model'] as String,
        label: conv['model'] as String,
      );
    } on ApiException catch (e) {
      if (e.status == 403 && e.message.toLowerCase().contains('locked')) {
        lockedOut = true;
      } else {
        loadError = e.message;
      }
    } catch (e) {
      loadError = errorText(e);
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<void> setLocked(bool value) async {
    final id = conversationId;
    if (id == null) return;
    await _api.patch('/v1/conversations/$id', {'locked': value});
    locked = value;
    _notify();
  }

  /// [remember]: save as the default for new chats. False for automatic picks, so the
  /// app keeps defaulting to Groq until the user chooses something else.
  void setTarget(ChatTarget t, {bool remember = true}) {
    target = t;
    if (remember) t.saveAsLast();
    _notify();
  }

  /// null = the agent's web-search setting decides; true/false forces it for this message.
  Future<void> send(String text, {String? attachmentName, String? attachmentText, bool? webSearch, List<MsgFile> files = const []}) async {
    final t = target;
    if (t == null || isStreaming || text.trim().isEmpty) return;
    if (t.isLocal) {
      final userMsg = ChatMsg(role: 'user', content: text.trim());
      final reply = ChatMsg(role: 'assistant', status: 'thinking', model: t.label.replaceAll(' · On-device', ''));
      messages
        ..add(userMsg)
        ..add(reply);
      _stopRequested = false;
      await _runLocal(t.model, reply);
      return;
    }
    final shown = attachmentName == null ? text.trim() : '${text.trim()}\n\n<attachment name="$attachmentName">\n</attachment>';
    final history = incognito
        ? messages.where((m) => m.status == 'complete' && m.content.trim().isNotEmpty).toList().reversed.take(20).toList().reversed
            .map((m) => {'role': m.isUser ? 'user' : 'assistant', 'content': m.content}).toList()
        : const <Map<String, String>>[];
    final userMsg = ChatMsg(role: 'user', content: shown, files: files);
    messages.add(userMsg);
    final reply = ChatMsg(role: 'assistant', status: 'thinking', model: t.model);
    messages.add(reply);
    _stopRequested = false;
    final client = http.Client();
    _client = client;
    _notify();

    try {
      final stream = _api.stream('/v1/chat', {
        if (conversationId != null && !incognito) 'conversationId': conversationId,
        if (conversationId == null && t.agentId != null) 'agentId': t.agentId,
        if (conversationId == null && t.agentId == null) ...{'provider': t.provider, 'model': t.model},
        'message': text.trim(),
        if (attachmentName != null) 'attachment': {'name': attachmentName, 'text': attachmentText ?? ''},
        if (webSearch != null) 'webSearch': webSearch,
        if (files.isNotEmpty) 'attachmentIds': files.map((f) => f.id).toList(),
        if (incognito) ...{'incognito': true, 'history': history},
      }, client: client);
      await for (final ev in stream) {
        switch (ev.event) {
          case 'meta':
            if (!incognito) conversationId = ev.data['conversationId'] as String? ?? conversationId;
            reply.id = ev.data['messageId'] as String?;
            title = ev.data['title'] as String? ?? title;
          case 'tool':
            final name = ev.data['name'] as String? ?? '';
            reply.tool = ToolUse(name, url: ev.data['url'] as String?, modifier: ev.data['modifier'] as String?);
            if (name == 'regenerate') {
              // The server replaced its previous answer: drop the command bubble and the old reply.
              messages.remove(userMsg);
              final replaced = ev.data['replacedMessageId'] as String?;
              final before = messages.indexOf(reply) - 1;
              if (replaced != null && messages.any((m) => m.id == replaced)) {
                messages.removeWhere((m) => m.id == replaced);
              } else if (before >= 0 && !messages[before].isUser) {
                messages.removeAt(before);
              }
            }
          case 'sources':
            reply.sources = MsgSources.fromJson(ev.data);
          case 'delta':
            reply.status = 'streaming';
            reply.content += (ev.data['text'] as String?) ?? '';
          case 'done':
            reply.status = (ev.data['status'] as String?) ?? 'complete';
          case 'error':
            reply.status = 'error';
            reply.error = ev.data['message'] as String? ?? 'The model returned an error.';
        }
        _notify();
      }
      if (reply.status == 'thinking' || reply.status == 'streaming') {
        reply.status = _stopRequested ? 'stopped' : 'error';
        if (!_stopRequested) reply.error = 'The response ended unexpectedly. Try again.';
      }
    } catch (e) {
      if (_stopRequested) {
        reply.status = 'stopped';
      } else if (reply.content.isEmpty && _isConnectionError(e) && await _offlineFallback(reply)) {
        return; // answered on the phone instead
      } else {
        reply.status = 'error';
        reply.error = errorText(e);
      }
    } finally {
      client.close();
      _client = null;
      _notify();
    }
  }

  static bool _isConnectionError(Object e) => (e is ApiException && e.isNetwork) || e is http.ClientException;

  /// The cloud model couldn't be reached: answer with the bundled on-device model instead.
  Future<bool> _offlineFallback(ChatMsg reply) async {
    final llm = LocalLlm.instance;
    if (!llm.platformSupported) return false;
    LocalModel? model;
    try {
      model = await llm.preferredModel();
    } catch (_) {
      return false;
    }
    if (model == null) return false;
    _client?.close();
    _client = null;
    reply
      ..status = 'thinking'
      ..error = null
      ..model = '${model.name} · offline';
    _notify();
    await _runLocal(model.id, reply, fallback: true);
    return true;
  }

  /// Streams a reply from the on-device model into [reply], using this chat's history as context.
  Future<void> _runLocal(String modelId, ChatMsg reply, {bool fallback = false}) async {
    final llm = LocalLlm.instance;
    final history = <Map<String, String>>[];
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (identical(m, reply)) break;
      // Image requests and pictures aren't text the model can use: leave both out.
      if (m.imagePath != null || (m.isUser && i + 1 < messages.length && messages[i + 1].imagePath != null)) continue;
      final ok = m.isUser || m.status == 'complete' || m.status == 'stopped';
      final text = m.content.replaceAll(RegExp(r'\n\n<attachment[\s\S]*</attachment>$'), '').trim();
      if (!ok || text.isEmpty) continue;
      history.add({'role': m.isUser ? 'user' : 'assistant', 'content': text});
    }
    // The engine also trims to the context window; this keeps prompts small and fast.
    var recent = history.length > 24 ? history.sublist(history.length - 24) : history;
    // Long chats: bring back older messages about the same topic (MiniLM, on the phone).
    if (history.length > 24 && recent.isNotEmpty && recent.last['role'] == 'user') {
      final question = recent.last['content']!;
      final recalled = await SemanticMemory.instance.recall(question, history.sublist(0, history.length - 24));
      if (recalled.isNotEmpty) {
        recent = [
          ...recent.sublist(0, recent.length - 1),
          {'role': 'user', 'content': '${SemanticMemory.note(recalled)}\n$question'},
        ];
      }
    }

    _localRunning = true;
    void onLlmChange() {
      if (reply.status != 'thinking') return;
      final p = llm.prepareProgress;
      reply.progress = llm.preparingId == modelId
          ? 'Unpacking the on-device model${p == null ? '' : '… ${(p * 100).round()}%'}'
          : llm.loadingId == modelId
              ? 'Loading the on-device model'
              : (fallback ? 'No connection, answering on this phone' : null);
      _notify();
    }

    llm.addListener(onLlmChange);
    onLlmChange();
    StreamSubscription<String>? sub;
    try {
      final model = llm.modelById(modelId);
      final g = model?.generation ?? const <String, dynamic>{};
      double num_(String k, double d) => (g[k] as num?)?.toDouble() ?? d;
      final gen = llm.generate(
        modelId: modelId,
        messages: [
          if (model?.usesSystemPrompt ?? true) {'role': 'system', 'content': LocalLlm.systemPrompt()},
          ...recent,
        ],
        temperature: num_('temperature', 0.7),
        topP: num_('topP', 0.9),
        topK: (g['topK'] as num?)?.toInt() ?? 40,
        minP: num_('minP', 0.05),
        repeatPenalty: num_('repeatPenalty', 1.1),
        maxTokens: (g['maxTokens'] as num?)?.toInt() ?? 768,
      );
      // Reasoning models (DeepSeek R1) write their thinking first, closed by </think>; it's shown
      // separately from the answer, and only the answer goes back into the chat history.
      final split = (model?.reasoning ?? false) ? ThinkSplitter() : null;
      sub = gen.text.listen((piece) {
        if (piece.isEmpty) return;
        if (split != null) {
          split.add(piece);
          reply
            ..reasoning = split.thinking
            ..content = split.answer
            ..status = split.answer.isEmpty ? 'thinking' : 'streaming'
            ..progress = split.answer.isEmpty ? 'Thinking it through' : null;
        } else {
          reply
            ..status = 'streaming'
            ..progress = null
            ..content += piece;
        }
        _notify();
      });
      // [done] completes after the text stream has delivered every piece and closed.
      final stats = await gen.done;
      reply.progress = null;
      if (split != null && split.answer.isEmpty && split.thinking.isNotEmpty) {
        // Ran out of room (or was stopped) before finishing its thinking: show what it has.
        reply
          ..content = split.thinking
          ..reasoning = null;
      }
      if (stats.stopReason == 'cancelled' || _stopRequested) {
        reply.status = 'stopped';
      } else if (reply.content.trim().isEmpty) {
        reply
          ..status = 'error'
          ..error = 'The on-device model returned an empty answer. Try rephrasing.';
      } else {
        reply.status = 'complete';
      }
    } catch (e) {
      reply.progress = null;
      if (_stopRequested) {
        reply.status = 'stopped';
      } else {
        reply
          ..status = 'error'
          ..error = e is LocalLlmException ? e.message : errorText(e);
      }
    } finally {
      llm.removeListener(onLlmChange);
      await sub?.cancel();
      _localRunning = false;
      _notify();
    }
  }

  void stop() {
    _stopRequested = true;
    _client?.close();
    if (_localRunning) LocalLlm.instance.cancel();
    if (_imageRunning) LocalImageGen.instance.cancel();
  }

  bool _imageRunning = false;

  /// Draws [prompt] with the bundled Stable Diffusion model (SDXS-512), fully offline.
  Future<void> generateImage(String prompt) async {
    final text = prompt.trim();
    if (text.isEmpty || isStreaming) return;
    final gen = LocalImageGen.instance;
    final userMsg = ChatMsg(role: 'user', content: text);
    final reply = ChatMsg(role: 'assistant', status: 'thinking', model: 'Stable Diffusion (SDXS) · offline')..progress = gen.statusText;
    messages
      ..add(userMsg)
      ..add(reply);
    _stopRequested = false;
    _imageRunning = true;
    _localRunning = true; // blocks other sends; stop() cancels the image
    final started = DateTime.now();
    void onProgress() {
      if (reply.status != 'thinking') return;
      reply.progress = gen.statusText;
      _notify();
    }

    gen.addListener(onProgress);
    _notify();
    try {
      final path = await gen.generate(prompt: text);
      final secs = DateTime.now().difference(started).inSeconds;
      reply
        ..imagePath = path
        ..content = 'Made on your phone in ${secs}s · ${LocalImageGen.defaultSize}×${LocalImageGen.defaultSize}'
        ..status = 'complete';
    } on ImageGenException catch (e) {
      reply.status = (e.code == 'cancelled' || _stopRequested) ? 'stopped' : 'error';
      if (reply.status == 'error') reply.error = e.message;
    } catch (e) {
      reply
        ..status = 'error'
        ..error = errorText(e);
    } finally {
      gen.removeListener(onProgress);
      reply.progress = null;
      _imageRunning = false;
      _localRunning = false;
      _notify();
    }
  }

  /// Re-sends the user message that preceded a failed reply.
  Future<void> retry(ChatMsg failed) async {
    final i = messages.indexOf(failed);
    if (i < 1 || isStreaming) return;
    final question = messages[i - 1];
    final text = question.content.replaceAll(RegExp(r'\n\n<attachment[\s\S]*</attachment>$'), '');
    messages.removeRange(i - 1, i + 1);
    _notify();
    await send(text);
  }

  /// Returns what the agent learned: 'example', 'lesson' or null.
  Future<String?> giveFeedback(ChatMsg msg, int value, {String? note}) async {
    if (msg.id == null) return null;
    final previous = msg.feedback;
    msg.feedback = value;
    _notify();
    try {
      final res = await _api.post('/v1/messages/${msg.id}/feedback', {'value': value, if (note != null && note.isNotEmpty) 'note': note}) as Map;
      return res['learned'] as String?;
    } catch (e) {
      msg.feedback = previous;
      _notify();
      rethrow;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _client?.close();
    if (_localRunning) LocalLlm.instance.cancel();
    super.dispose();
  }
}
