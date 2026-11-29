import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/util.dart';

class Agent {
  Agent({
    required this.id,
    required this.name,
    required this.description,
    required this.systemPrompt,
    required this.provider,
    required this.model,
    required this.temperature,
    required this.color,
    required this.learningEnabled,
    required this.memoryEnabled,
    required this.memoryCount,
    required this.exampleCount,
    required this.knowledgeCount,
    required this.updatedAt,
    this.learningMode = 'adaptive',
    this.avatarStyle = 'sphere',
    this.webSearch = 'auto',
    this.suggestionCount = 0,
    this.autoRetrain = true,
  });

  final String id, name, description, systemPrompt, provider, model, color;
  final double temperature;
  final bool learningEnabled, memoryEnabled;
  final int memoryCount, exampleCount, knowledgeCount, suggestionCount;
  final DateTime updatedAt;
  final String learningMode, avatarStyle, webSearch;
  final bool autoRetrain;

  factory Agent.fromJson(Map<String, dynamic> j) => Agent(
        id: j['id'] as String,
        name: j['name'] as String,
        description: (j['description'] as String?) ?? '',
        systemPrompt: (j['systemPrompt'] as String?) ?? '',
        provider: j['provider'] as String,
        model: j['model'] as String,
        temperature: ((j['temperature'] as num?) ?? 0.7).toDouble(),
        color: (j['color'] as String?) ?? 'aurora',
        learningEnabled: (j['learningEnabled'] as bool?) ?? true,
        memoryEnabled: (j['memoryEnabled'] as bool?) ?? true,
        memoryCount: (j['memoryCount'] as num?)?.toInt() ?? 0,
        exampleCount: (j['exampleCount'] as num?)?.toInt() ?? 0,
        knowledgeCount: (j['knowledgeCount'] as num?)?.toInt() ?? 0,
        updatedAt: parseDate(j['updatedAt']),
        learningMode: (j['learningMode'] as String?) ?? 'adaptive',
        avatarStyle: (j['avatarStyle'] as String?) ?? 'sphere',
        webSearch: (j['webSearch'] as String?) ?? 'auto',
        suggestionCount: (j['suggestionCount'] as num?)?.toInt() ?? 0,
        autoRetrain: (j['autoRetrain'] as bool?) ?? true,
      );
}

class CatalogModel {
  CatalogModel({required this.id, required this.name, required this.provider, required this.description, required this.available, required this.capabilities});
  final String id, name, provider, description;
  final bool available;
  final List<String> capabilities;
  factory CatalogModel.fromJson(Map<String, dynamic> j) => CatalogModel(
        id: j['id'] as String,
        name: j['name'] as String,
        provider: j['provider'] as String,
        description: (j['description'] as String?) ?? '',
        available: (j['available'] as bool?) ?? false,
        capabilities: ((j['capabilities'] as List?) ?? const []).cast<String>(),
      );
}

class ProviderInfo {
  ProviderInfo({required this.id, required this.label, required this.configured, required this.requiresKey});
  final String id, label;
  final bool configured, requiresKey;
  factory ProviderInfo.fromJson(Map<String, dynamic> j) => ProviderInfo(
        id: j['id'] as String,
        label: j['label'] as String,
        configured: j['configured'] as bool,
        requiresKey: j['requiresKey'] as bool,
      );
}

class FreeTier {
  const FreeTier({this.enabled = false, this.remaining = 0, this.dailyLimit = 0});
  final bool enabled;
  final int remaining, dailyLimit;
}

class ModelCatalog {
  ModelCatalog(this.providers, this.models, [this.free = const FreeTier()]);
  final List<ProviderInfo> providers;
  final List<CatalogModel> models;
  final FreeTier free;
  String label(String provider) => providers.where((p) => p.id == provider).firstOrNull?.label ?? provider;
  bool configured(String provider) => providers.any((p) => p.id == provider && p.configured);
}

class Memory {
  Memory(this.id, this.content, this.category, this.source, this.enabled,
      {this.status = 'active', this.reason, this.confidence = 1, this.pinned = false, this.createdAt});
  final String id, content, category, source, status;
  final String? reason;
  final double confidence;
  final bool enabled, pinned;
  final DateTime? createdAt;
  bool get suggested => status == 'suggested';
  factory Memory.fromJson(Map<String, dynamic> j) => Memory(
        j['id'] as String, j['content'] as String, j['category'] as String, j['source'] as String, j['enabled'] as bool,
        status: (j['status'] as String?) ?? 'active',
        reason: j['reason'] as String?,
        confidence: ((j['confidence'] as num?) ?? 1).toDouble(),
        pinned: (j['pinned'] as bool?) ?? false,
        createdAt: j['createdAt'] == null ? null : parseDate(j['createdAt']),
      );
}

class LearningEvent {
  LearningEvent(this.type, this.summary, this.createdAt);
  final String type, summary;
  final DateTime createdAt;
  factory LearningEvent.fromJson(Map<String, dynamic> j) => LearningEvent(j['type'] as String, j['summary'] as String, parseDate(j['createdAt']));
}

class KeySettings {
  const KeySettings({this.rateLimitPerMinute, this.dailyCap, this.maxTokens, this.temperature, this.allowSystemPrompt = true, this.allowedOrigins = const [], this.webSearch = false});
  final int? rateLimitPerMinute, dailyCap, maxTokens;
  final double? temperature;
  final bool allowSystemPrompt, webSearch;
  final List<String> allowedOrigins;

  factory KeySettings.fromJson(Map<String, dynamic> j) => KeySettings(
        rateLimitPerMinute: (j['rateLimitPerMinute'] as num?)?.toInt(),
        dailyCap: (j['dailyCap'] as num?)?.toInt(),
        maxTokens: (j['maxTokens'] as num?)?.toInt(),
        temperature: (j['temperature'] as num?)?.toDouble(),
        allowSystemPrompt: (j['allowSystemPrompt'] as bool?) ?? true,
        allowedOrigins: ((j['allowedOrigins'] as List?) ?? const []).cast<String>(),
        webSearch: (j['webSearch'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        if (rateLimitPerMinute != null) 'rateLimitPerMinute': rateLimitPerMinute,
        if (dailyCap != null) 'dailyCap': dailyCap,
        if (maxTokens != null) 'maxTokens': maxTokens,
        if (temperature != null) 'temperature': temperature,
        'allowSystemPrompt': allowSystemPrompt,
        if (allowedOrigins.isNotEmpty) 'allowedOrigins': allowedOrigins,
        'webSearch': webSearch,
      };
}

class Example {
  Example(this.id, this.input, this.output, this.source, this.approved);
  final String id, input, output, source;
  final bool approved;
  factory Example.fromJson(Map<String, dynamic> j) =>
      Example(j['id'] as String, j['input'] as String, j['output'] as String, j['source'] as String, j['approved'] as bool);
}

class KnowledgeSource {
  KnowledgeSource(this.id, this.title, this.sourceType, this.charCount, this.createdAt);
  final String id, title, sourceType;
  final int charCount;
  final DateTime createdAt;
  factory KnowledgeSource.fromJson(Map<String, dynamic> j) => KnowledgeSource(
      j['id'] as String, j['title'] as String, j['sourceType'] as String, (j['charCount'] as num).toInt(), parseDate(j['createdAt']));
}

class AgentApiKey {
  AgentApiKey(this.id, this.name, this.keyPrefix, this.requestCount, this.lastUsedAt,
      {this.scopes = const ['chat'], this.settings = const KeySettings(), this.expiresAt});
  final String id, name, keyPrefix;
  final int requestCount;
  final DateTime? lastUsedAt, expiresAt;
  final List<String> scopes;
  final KeySettings settings;
  factory AgentApiKey.fromJson(Map<String, dynamic> j) => AgentApiKey(
        j['id'] as String, j['name'] as String, j['keyPrefix'] as String,
        (j['requestCount'] as num?)?.toInt() ?? 0, j['lastUsedAt'] == null ? null : parseDate(j['lastUsedAt']),
        scopes: ((j['scopes'] as List?) ?? const ['chat']).cast<String>(),
        settings: KeySettings.fromJson(Map<String, dynamic>.from((j['settings'] as Map?) ?? const {})),
        expiresAt: j['expiresAt'] == null ? null : parseDate(j['expiresAt']),
      );
}

class FinetuneJob {
  FinetuneJob(this.id, this.status, this.baseModel, this.fineTunedModel, this.error, this.exampleCount, this.createdAt);
  final String id, status, baseModel;
  final String? fineTunedModel, error;
  final int exampleCount;
  final DateTime createdAt;
  factory FinetuneJob.fromJson(Map<String, dynamic> j) => FinetuneJob(j['id'] as String, j['status'] as String, j['baseModel'] as String,
      j['fineTunedModel'] as String?, j['error'] as String?, (j['exampleCount'] as num).toInt(), parseDate(j['createdAt']));
}

class TuningRun {
  TuningRun(this.id, this.kind, this.goal, this.status, this.baseline, this.tuned, this.before, this.after, this.applied, this.cases, this.createdAt);
  final String id, kind, goal, status;
  final double? baseline, tuned;
  final String? before, after;
  final bool applied;
  final List<Map<String, dynamic>> cases;
  final DateTime createdAt;
  factory TuningRun.fromJson(Map<String, dynamic> j) => TuningRun(
        j['id'] as String, j['kind'] as String, (j['goal'] as String?) ?? '', j['status'] as String,
        (j['baselineScore'] as num?)?.toDouble(), (j['tunedScore'] as num?)?.toDouble(),
        j['promptBefore'] as String?, j['promptAfter'] as String?, (j['applied'] as bool?) ?? false,
        (((j['details'] as Map?)?['cases'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList(),
        parseDate(j['createdAt']),
      );
}

class FinetuneState {
  FinetuneState(this.exampleCount, this.minExamples, this.jobs);
  final int exampleCount, minExamples;
  final List<FinetuneJob> jobs;
}

List<Map<String, dynamic>> _list(dynamic data, String key) =>
    ((data as Map)[key] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();

class AgentsRepository {
  AgentsRepository(this._api);
  final ApiClient _api;

  Future<List<Agent>> list() async => _list(await _api.get('/v1/agents'), 'agents').map(Agent.fromJson).toList();
  Future<Agent> get(String id) async => Agent.fromJson(Map<String, dynamic>.from((await _api.get('/v1/agents/$id'))['agent'] as Map));
  Future<Agent> create(Map<String, dynamic> body) async =>
      Agent.fromJson(Map<String, dynamic>.from((await _api.post('/v1/agents', body))['agent'] as Map));
  Future<void> update(String id, Map<String, dynamic> body) => _api.patch('/v1/agents/$id', body);
  Future<void> delete(String id) => _api.delete('/v1/agents/$id');

  Future<ModelCatalog> catalog() async {
    final data = await _api.get('/v1/models');
    final f = Map<String, dynamic>.from(((data as Map)['free'] as Map?) ?? const {});
    return ModelCatalog(
      _list(data, 'providers').map(ProviderInfo.fromJson).toList(),
      _list(data, 'models').map(CatalogModel.fromJson).toList(),
      FreeTier(enabled: (f['enabled'] as bool?) ?? false, remaining: (f['remaining'] as num?)?.toInt() ?? 0, dailyLimit: (f['dailyLimit'] as num?)?.toInt() ?? 0),
    );
  }

  Future<List<String>> liveModels(String provider) async => ((await _api.get('/v1/providers/$provider/models'))['models'] as List).cast<String>();

  Future<List<KnowledgeSource>> knowledge(String id) async =>
      _list(await _api.get('/v1/agents/$id/knowledge'), 'sources').map(KnowledgeSource.fromJson).toList();
  Future<int> addKnowledge(String id, String title, String content, String type) async =>
      ((await _api.post('/v1/agents/$id/knowledge', {'title': title, 'content': content, 'sourceType': type}))['chunks'] as num).toInt();
  Future<int> uploadKnowledge(String id, String fileName, List<int> bytes) async =>
      ((await _api.upload('/v1/agents/$id/knowledge/upload', fileName: fileName, bytes: bytes))['chunks'] as num).toInt();
  Future<List<String>> importGithub(String id, String repo, {String? branch}) async =>
      (((await _api.post('/v1/agents/$id/knowledge/github', {'repo': repo, if (branch != null && branch.isNotEmpty) 'branch': branch}))['files'] as List?) ?? const []).cast<String>();
  Future<void> deleteKnowledge(String id, String sourceId) => _api.delete('/v1/agents/$id/knowledge/$sourceId');

  Future<List<Memory>> memories(String id) async => _list(await _api.get('/v1/agents/$id/memories'), 'memories').map(Memory.fromJson).toList();
  Future<void> addMemory(String id, String content, String category) => _api.post('/v1/agents/$id/memories', {'content': content, 'category': category});
  Future<void> updateMemory(String id, String memId, Map<String, dynamic> body) => _api.patch('/v1/agents/$id/memories/$memId', body);
  Future<void> deleteMemory(String id, String memId) => _api.delete('/v1/agents/$id/memories/$memId');
  Future<void> clearMemories(String id, {bool all = false}) => _api.delete('/v1/agents/$id/memories${all ? '?all=true' : ''}');
  Future<List<LearningEvent>> events(String id) async => _list(await _api.get('/v1/agents/$id/events'), 'events').map(LearningEvent.fromJson).toList();

  Future<List<Example>> examples(String id) async => _list(await _api.get('/v1/agents/$id/examples'), 'examples').map(Example.fromJson).toList();
  Future<void> addExample(String id, String input, String output) => _api.post('/v1/agents/$id/examples', {'input': input, 'output': output});
  Future<void> updateExample(String id, String exId, Map<String, dynamic> body) => _api.patch('/v1/agents/$id/examples/$exId', body);
  Future<void> deleteExample(String id, String exId) => _api.delete('/v1/agents/$id/examples/$exId');

  Future<List<AgentApiKey>> apiKeys(String id) async => _list(await _api.get('/v1/agents/$id/api-keys'), 'keys').map(AgentApiKey.fromJson).toList();
  Future<String> createApiKey(String id, String name, {List<String> scopes = const ['chat'], KeySettings settings = const KeySettings(), DateTime? expiresAt}) async =>
      (await _api.post('/v1/agents/$id/api-keys', {
        'name': name,
        'scopes': scopes,
        'settings': settings.toJson(),
        if (expiresAt != null) 'expiresAt': expiresAt.toUtc().toIso8601String(),
      }))['secret'] as String;
  Future<void> updateApiKey(String id, String keyId, {required List<String> scopes, required KeySettings settings, DateTime? expiresAt}) =>
      _api.patch('/v1/agents/$id/api-keys/$keyId', {'scopes': scopes, 'settings': settings.toJson(), 'expiresAt': expiresAt?.toUtc().toIso8601String()});
  Future<void> revokeApiKey(String id, String keyId) => _api.delete('/v1/agents/$id/api-keys/$keyId');

  Future<FinetuneState> finetune(String id) async {
    final d = await _api.get('/v1/agents/$id/finetune') as Map;
    return FinetuneState((d['exampleCount'] as num).toInt(), (d['minExamples'] as num).toInt(), _list(d, 'jobs').map(FinetuneJob.fromJson).toList());
  }

  Future<String> dataset(String id) => _api.getText('/v1/agents/$id/finetune/dataset');
  Future<void> startFinetune(String id, String baseModel, {String provider = 'openai'}) => _api.post('/v1/agents/$id/finetune', {'baseModel': baseModel, 'provider': provider});
  Future<List<TuningRun>> tuningRuns(String id) async => _list(await _api.get('/v1/agents/$id/tune/runs'), 'runs').map(TuningRun.fromJson).toList();
  Future<int> draftExamples(String id, String goal, int count) async => ((await _api.post('/v1/agents/$id/tune/generate', {'goal': goal, 'count': count}))['created'] as num).toInt();
  Future<int> importDataset(String id, String data) async => ((await _api.post('/v1/agents/$id/tune/import', {'data': data}))['imported'] as num).toInt();
  Future<TuningRun> instantTune(String id, String goal) async =>
      TuningRun.fromJson(Map<String, dynamic>.from((await _api.post('/v1/agents/$id/tune/prompt', {'goal': goal}))['run'] as Map));
  Future<void> applyRun(String id, String runId, {bool revert = false}) => _api.post('/v1/agents/$id/tune/runs/$runId/${revert ? 'revert' : 'apply'}');
  Future<void> refreshFinetune(String id) => _api.post('/v1/agents/$id/finetune/refresh');
  Future<void> applyFinetune(String id, String jobId) => _api.post('/v1/agents/$id/finetune/$jobId/apply');
}

final agentsRepositoryProvider = Provider<AgentsRepository>((ref) => AgentsRepository(ref.read(apiProvider)));
final agentsListProvider = FutureProvider.autoDispose<List<Agent>>((ref) => ref.read(agentsRepositoryProvider).list());
final catalogProvider = FutureProvider.autoDispose<ModelCatalog>((ref) => ref.read(agentsRepositoryProvider).catalog());
final agentProvider = FutureProvider.autoDispose.family<Agent, String>((ref, id) => ref.read(agentsRepositoryProvider).get(id));
