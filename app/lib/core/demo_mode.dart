import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'config.dart';

/// Built-in demo credentials for exploring the app without signing up or verifying email.
const kDemoEmail = 'demo@rabbitai.app';
const kDemoPassword = 'DemoUser@123';
const kDemoToken = 'rabbit_demo_session_token';

bool isDemoCredentials(String email, String password) =>
    email.trim().toLowerCase() == kDemoEmail && password == kDemoPassword;

/// Stateful in-memory backend used when signed in with the demo account.
class DemoBackend {
  DemoBackend._() {
    reset();
  }

  static final DemoBackend instance = DemoBackend._();

  late Map<String, dynamic> _user;
  late Map<String, dynamic> _profile;
  late bool _emailUpdates;
  late bool _memoryEnabled;
  late bool _memoryAuto;
  String? _chatLockPin;
  String? _githubLogin;
  String? _githubHint;
  int _seq = 100;

  late List<Map<String, dynamic>> _agents;
  late Map<String, List<Map<String, dynamic>>> _knowledge;
  late Map<String, List<Map<String, dynamic>>> _agentMemories;
  late Map<String, List<Map<String, dynamic>>> _examples;
  late Map<String, List<Map<String, dynamic>>> _agentKeys;
  late Map<String, List<Map<String, dynamic>>> _tuningRuns;
  late List<Map<String, dynamic>> _userMemories;
  late List<Map<String, dynamic>> _conversations;
  late Map<String, List<Map<String, dynamic>>> _messages;
  late Map<String, Map<String, dynamic>> _providerKeys;
  late List<Map<String, dynamic>> _resumeGrades;
  late Map<String, Map<String, dynamic>> _attachments;

  String _nextId(String prefix) => '$prefix-${++_seq}';
  String _nowIso() => DateTime.now().toUtc().toIso8601String();
  Map<String, dynamic> get userMap => Map<String, dynamic>.from(_user);

  void reset() {
    final now = DateTime.now().toUtc();
    final t1 = now.subtract(const Duration(minutes: 14)).toIso8601String();
    final t2 = now.subtract(const Duration(hours: 3)).toIso8601String();
    _seq = 100;
    _user = {'id': 'demo-user', 'name': 'Demo User', 'email': kDemoEmail, 'image': null};
    _profile = {
      'website': 'https://rabbit-ai.example.com',
      'country': 'India',
      'languages': <String>['English'],
      'linkedin': '',
      'avatarData': null,
    };
    _emailUpdates = true;
    _memoryEnabled = true;
    _memoryAuto = true;
    _chatLockPin = null;
    _githubLogin = null;
    _githubHint = null;

    _agents = [
      {
        'id': 'demo-agent-1',
        'name': 'Study Buddy',
        'description': 'Explains concepts clearly with concise examples and quizzes.',
        'systemPrompt': 'Explain clearly using concise examples, structured takeaways, and optional quick checks.',
        'provider': 'free',
        'model': 'llama-3.3-70b-versatile',
        'temperature': 0.6,
        'color': 'aurora',
        'avatarStyle': 'sphere',
        'learningEnabled': true,
        'memoryEnabled': true,
        'learningMode': 'adaptive',
        'webSearch': 'auto',
        'autoRetrain': true,
        'memoryCount': 2,
        'exampleCount': 1,
        'knowledgeCount': 1,
        'suggestionCount': 0,
        'updatedAt': t1,
      },
      {
        'id': 'demo-agent-2',
        'name': 'Code Reviewer',
        'description': 'Reviews architecture, edge cases, and test coverage.',
        'systemPrompt': 'Focus on correctness, clarity, edge cases, and idiomatic patterns.',
        'provider': 'free',
        'model': 'gemini-2.5-flash',
        'temperature': 0.3,
        'color': 'ocean',
        'avatarStyle': 'cube',
        'learningEnabled': true,
        'memoryEnabled': true,
        'learningMode': 'adaptive',
        'webSearch': 'off',
        'autoRetrain': false,
        'memoryCount': 1,
        'exampleCount': 1,
        'knowledgeCount': 0,
        'suggestionCount': 0,
        'updatedAt': t2,
      },
    ];

    _knowledge = {
      'demo-agent-1': [
        {
          'id': 'know-1',
          'title': 'Active Recall Notes',
          'sourceType': 'text',
          'charCount': 640,
          'createdAt': t2,
        },
      ],
      'demo-agent-2': [],
    };
    _agentMemories = {
      'demo-agent-1': [
        {
          'id': 'amem-1',
          'content': 'Keep explanations under 5 bullet points unless asked for more depth.',
          'category': 'instruction',
          'source': 'explicit',
          'enabled': true,
          'status': 'active',
          'pinned': true,
          'confidence': 1.0,
          'createdAt': t2,
        },
        {
          'id': 'amem-2',
          'content': 'Include one short practice question at the end of study topics.',
          'category': 'preference',
          'source': 'conversation',
          'enabled': true,
          'status': 'active',
          'pinned': false,
          'confidence': 0.92,
          'createdAt': t1,
        },
      ],
      'demo-agent-2': [
        {
          'id': 'amem-3',
          'content': 'Flag missing null checks and async error handling first.',
          'category': 'instruction',
          'source': 'explicit',
          'enabled': true,
          'status': 'active',
          'pinned': true,
          'confidence': 1.0,
          'createdAt': t2,
        },
      ],
    };
    _examples = {
      'demo-agent-1': [
        {
          'id': 'ex-1',
          'input': 'How does spaced repetition work?',
          'output': 'Spaced repetition schedules reviews right before you forget, strengthening long-term recall with less total study time.',
          'source': 'feedback',
          'approved': true,
        },
      ],
      'demo-agent-2': [
        {
          'id': 'ex-2',
          'input': 'Review this retry loop.',
          'output': 'Add a max-attempt bound and exponential backoff so transient network errors do not spin indefinitely.',
          'source': 'feedback',
          'approved': true,
        },
      ],
    };
    _agentKeys = {'demo-agent-1': [], 'demo-agent-2': []};
    _tuningRuns = {'demo-agent-1': [], 'demo-agent-2': []};

    _userMemories = [
      {
        'id': 'umem-1',
        'content': 'Prefer concise answers with runnable code snippets.',
        'category': 'preference',
        'source': 'explicit',
        'enabled': true,
        'pinned': true,
        'updatedAt': t1,
      },
      {
        'id': 'umem-2',
        'content': 'Working with Flutter and TypeScript.',
        'category': 'fact',
        'source': 'conversation',
        'enabled': true,
        'pinned': false,
        'updatedAt': t2,
      },
    ];

    _conversations = [
      {
        'id': 'demo-conv-1',
        'title': 'Welcome to Rabbit AI Demo',
        'provider': 'free',
        'model': 'llama-3.3-70b-versatile',
        'agentId': 'demo-agent-1',
        'agentName': 'Study Buddy',
        'pinned': true,
        'archived': false,
        'locked': false,
        'shared': false,
        'updatedAt': t1,
      },
      {
        'id': 'demo-conv-2',
        'title': 'Code review checklist',
        'provider': 'free',
        'model': 'gemini-2.5-flash',
        'agentId': 'demo-agent-2',
        'agentName': 'Code Reviewer',
        'pinned': false,
        'archived': false,
        'locked': false,
        'shared': false,
        'updatedAt': t2,
      },
    ];

    _messages = {
      'demo-conv-1': [
        {
          'id': 'msg-1',
          'role': 'user',
          'content': 'What can I explore in this demo workspace?',
          'status': 'complete',
          'feedback': 0,
          'createdAt': t1,
        },
        {
          'id': 'msg-2',
          'role': 'assistant',
          'content': 'You are signed in with the **Rabbit AI demo account** (`$kDemoEmail`).\n\n'
              '```nexora-card\n'
              '{"type":"takeaways","title":"What works in Demo Mode","items":['
              '"Chat live with simulated streaming responses (or switch agents/models)",'
              '"Create, edit, and teach custom agents with memories and knowledge",'
              '"Search, pin, archive, lock, and share conversations in History",'
              '"Manage personal memory, provider keys, and profile settings"'
              ']}\n'
              '```',
          'status': 'complete',
          'feedback': 1,
          'model': 'llama-3.3-70b-versatile',
          'createdAt': t1,
        },
      ],
      'demo-conv-2': [
        {
          'id': 'msg-3',
          'role': 'user',
          'content': 'Give me a quick 3-point PR review checklist.',
          'status': 'complete',
          'feedback': 0,
          'createdAt': t2,
        },
        {
          'id': 'msg-4',
          'role': 'assistant',
          'content': '1. **Correctness & edge cases:** empty inputs, timeouts, and error paths.\n'
              '2. **Clarity:** small single-purpose functions without duplicated logic.\n'
              '3. **Verification:** tests cover both happy paths and failure cases.',
          'status': 'complete',
          'feedback': 0,
          'model': 'gemini-2.5-flash',
          'createdAt': t2,
        },
      ],
    };

    _providerKeys = {};
    _resumeGrades = [];
    _attachments = {};
  }

  Map<String, dynamic> _agentById(String id) {
    final idx = _agents.indexWhere((a) => a['id'] == id);
    if (idx < 0) throw ApiException(404, 'Agent not found.');
    return _agents[idx];
  }

  Map<String, dynamic> _convById(String id) {
    final idx = _conversations.indexWhere((c) => c['id'] == id);
    if (idx < 0) throw ApiException(404, 'Conversation not found.');
    return _conversations[idx];
  }

  void _syncAgentCounts(String id) {
    final a = _agentById(id);
    a['memoryCount'] = (_agentMemories[id] ?? const []).length;
    a['exampleCount'] = (_examples[id] ?? const []).length;
    a['knowledgeCount'] = (_knowledge[id] ?? const []).length;
  }

  Map<String, dynamic> _asMap(Object? body) =>
      body is Map ? Map<String, dynamic>.from(body) : const <String, dynamic>{};

  Future<dynamic> handle(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    final uri = Uri.parse(path);
    final p = uri.path;
    final q = {...uri.queryParameters, ...?query};
    final m = method.toUpperCase();
    final b = _asMap(body);

    if (p == '/v1/profile') {
      if (m == 'GET') {
        return {
          'user': Map<String, dynamic>.from(_user),
          'profile': Map<String, dynamic>.from(_profile),
          'stats': {
            'agents': _agents.length,
            'conversations': _conversations.length,
            'keys': _providerKeys.length,
          },
        };
      }
      if (m == 'PATCH') {
        if (b['name'] is String && (b['name'] as String).trim().isNotEmpty) {
          _user['name'] = (b['name'] as String).trim();
        }
        for (final k in ['website', 'country', 'languages', 'linkedin', 'avatarData']) {
          if (b.containsKey(k)) _profile[k] = b[k];
        }
        return {'ok': true};
      }
    }

    if (p == '/v1/email-preferences') {
      if (m == 'GET') return {'updates': _emailUpdates};
      if (m == 'PUT') {
        _emailUpdates = b['updates'] as bool? ?? _emailUpdates;
        return {'updates': _emailUpdates};
      }
    }

    if (p == '/v1/models' && m == 'GET') {
      return _catalogPayload();
    }

    if (p.startsWith('/v1/providers/') && p.endsWith('/models') && m == 'GET') {
      final prov = p.split('/')[3];
      final list = (_catalogPayload()['models'] as List)
          .cast<Map<String, dynamic>>()
          .where((x) => x['provider'] == prov)
          .map((x) => x['id'] as String)
          .toList();
      return {'models': list.isEmpty ? ['demo-model-1'] : list};
    }

    if (p == '/v1/agents') {
      if (m == 'GET') return {'agents': _agents.map((a) => Map<String, dynamic>.from(a)).toList()};
      if (m == 'POST') {
        final id = _nextId('demo-agent');
        final agent = <String, dynamic>{
          'id': id,
          'name': (b['name'] as String?)?.trim().isNotEmpty == true ? (b['name'] as String).trim() : 'New Agent',
          'description': (b['description'] as String?) ?? '',
          'systemPrompt': (b['systemPrompt'] as String?) ?? '',
          'provider': (b['provider'] as String?) ?? 'free',
          'model': (b['model'] as String?) ?? 'llama-3.3-70b-versatile',
          'temperature': (b['temperature'] as num?)?.toDouble() ?? 0.7,
          'color': (b['color'] as String?) ?? 'aurora',
          'avatarStyle': (b['avatarStyle'] as String?) ?? 'sphere',
          'learningEnabled': (b['learningEnabled'] as bool?) ?? true,
          'memoryEnabled': (b['memoryEnabled'] as bool?) ?? true,
          'learningMode': (b['learningMode'] as String?) ?? 'adaptive',
          'webSearch': (b['webSearch'] as String?) ?? 'auto',
          'autoRetrain': (b['autoRetrain'] as bool?) ?? true,
          'memoryCount': 0,
          'exampleCount': 0,
          'knowledgeCount': 0,
          'suggestionCount': 0,
          'updatedAt': _nowIso(),
        };
        _agents.insert(0, agent);
        _knowledge[id] = [];
        _agentMemories[id] = [];
        _examples[id] = [];
        _agentKeys[id] = [];
        _tuningRuns[id] = [];
        return {'agent': Map<String, dynamic>.from(agent)};
      }
    }

    if (p.startsWith('/v1/agents/')) {
      return _handleAgentsSubroute(m, p, q, b);
    }

    if (p == '/v1/conversations' && m == 'GET') {
      final search = (q['q'] ?? '').trim().toLowerCase();
      final archived = q['archived'] == 'true';
      final wantLocked = q['locked'] == 'true';
      final list = _conversations.where((c) {
        if (wantLocked) return c['locked'] == true;
        if (c['locked'] == true) return false;
        if ((c['archived'] == true) != archived) return false;
        if (search.isNotEmpty) {
          final title = (c['title'] as String).toLowerCase();
          final msgs = (_messages[c['id']] ?? const []).any((msg) => (msg['content'] as String).toLowerCase().contains(search));
          return title.contains(search) || msgs;
        }
        return true;
      }).map((c) => Map<String, dynamic>.from(c)).toList();
      final lockedCount = _conversations.where((c) => c['locked'] == true).length;
      return {'conversations': list, 'nextBefore': null, 'lockedCount': lockedCount};
    }

    if (p.startsWith('/v1/conversations/')) {
      return _handleConversationSubroute(m, p, b);
    }

    if (p == '/v1/chat-lock') {
      if (m == 'GET') return {'hasPin': _chatLockPin != null};
      if (m == 'PUT') {
        final cur = b['currentPin'] as String?;
        if (_chatLockPin != null && cur != _chatLockPin) throw ApiException(403, 'Current PIN is incorrect.');
        _chatLockPin = (b['pin'] as String?) ?? '';
        return {'token': 'demo-unlock-token', 'expiresAt': DateTime.now().add(const Duration(minutes: 15)).toUtc().toIso8601String()};
      }
      if (m == 'DELETE') {
        if (b['pin'] != _chatLockPin) throw ApiException(403, 'Incorrect PIN.');
        _chatLockPin = null;
        return {'ok': true};
      }
    }

    if (p == '/v1/chat-lock/unlock' && m == 'POST') {
      if (b['pin'] != _chatLockPin) throw ApiException(403, 'Incorrect PIN.');
      return {'token': 'demo-unlock-token', 'expiresAt': DateTime.now().add(const Duration(minutes: 15)).toUtc().toIso8601String()};
    }

    if (p == '/v1/memory') {
      if (m == 'GET') {
        return {
          'memories': _userMemories.map((e) => Map<String, dynamic>.from(e)).toList(),
          'settings': {'enabled': _memoryEnabled, 'auto': _memoryAuto},
        };
      }
      if (m == 'POST') {
        final item = {
          'id': _nextId('umem'),
          'content': (b['content'] as String?) ?? '',
          'category': (b['category'] as String?) ?? 'preference',
          'source': 'explicit',
          'enabled': true,
          'pinned': false,
          'updatedAt': _nowIso(),
        };
        _userMemories.insert(0, item);
        return {'memory': item};
      }
      if (m == 'DELETE') {
        _userMemories.clear();
        return {'ok': true};
      }
    }

    if (p.startsWith('/v1/memory/')) {
      final id = p.substring('/v1/memory/'.length);
      if (m == 'PATCH') {
        final item = _userMemories.firstWhere((e) => e['id'] == id, orElse: () => throw ApiException(404, 'Memory not found.'));
        for (final k in ['content', 'pinned', 'enabled']) {
          if (b.containsKey(k)) item[k] = b[k];
        }
        item['updatedAt'] = _nowIso();
        return {'ok': true};
      }
      if (m == 'DELETE') {
        _userMemories.removeWhere((e) => e['id'] == id);
        return {'ok': true};
      }
    }

    if (p == '/v1/memory-settings' && m == 'PATCH') {
      if (b.containsKey('enabled')) _memoryEnabled = b['enabled'] as bool;
      if (b.containsKey('auto')) _memoryAuto = b['auto'] as bool;
      return {'enabled': _memoryEnabled, 'auto': _memoryAuto};
    }

    if (p == '/v1/provider-keys' && m == 'GET') {
      return {'keys': _providerKeys.values.map((e) => Map<String, dynamic>.from(e)).toList()};
    }

    if (p.startsWith('/v1/provider-keys/')) {
      final parts = p.split('/');
      final prov = parts[3];
      if (parts.length == 5 && parts[4] == 'test' && m == 'POST') {
        return {'ok': true, 'message': 'Demo $prov key verified.'};
      }
      if (m == 'PUT') {
        final key = (b['apiKey'] as String?) ?? '';
        final hint = key.length >= 8 ? '${key.substring(0, 4)}…${key.substring(key.length - 4)}' : 'demo…key';
        _providerKeys[prov] = {
          'provider': prov,
          'keyHint': hint,
          'baseUrl': b['baseUrl'],
          'enabled': true,
        };
        return {'ok': true};
      }
      if (m == 'PATCH') {
        final k = _providerKeys[prov];
        if (k != null && b.containsKey('enabled')) k['enabled'] = b['enabled'];
        return {'ok': true};
      }
      if (m == 'DELETE') {
        _providerKeys.remove(prov);
        return {'ok': true};
      }
    }

    if (p == '/v1/github/status' && m == 'GET') {
      return {
        'connected': _githubLogin != null,
        if (_githubLogin != null) 'login': _githubLogin,
        if (_githubHint != null) 'hint': _githubHint,
      };
    }
    if (p == '/v1/github/token') {
      if (m == 'PUT' || m == 'POST') {
        _githubLogin = 'demo-dev';
        _githubHint = 'ghp_…demo';
        return {'ok': true};
      }
      if (m == 'DELETE') {
        _githubLogin = null;
        _githubHint = null;
        return {'ok': true};
      }
    }
    if (p == '/v1/github/repos' && m == 'GET') {
      return {
        'repos': [
          {
            'fullName': 'rabbit-ai/starter-agent',
            'description': 'Sample agent repository for demo workspace',
            'private': false,
            'stars': 128,
            'language': 'Dart',
          },
        ],
      };
    }

    if (p == '/v1/resume/grades' && m == 'GET') {
      return {'grades': _resumeGrades.map((g) => Map<String, dynamic>.from(g)).toList()};
    }
    if (p.startsWith('/v1/resume/grades/')) {
      final parts = p.split('/');
      final id = parts[4];
      final g = _resumeGrades.firstWhere((x) => x['id'] == id, orElse: () => throw ApiException(404, 'Grade not found.'));
      if (parts.length == 6 && parts[5] == 'correct' && m == 'POST') {
        g['correctedOverall'] = b['overall'];
        return {'trained': g['agentId'] != null};
      }
      if (m == 'GET') return {'grade': Map<String, dynamic>.from(g)};
    }

    if (p.startsWith('/v1/messages/') && p.endsWith('/feedback') && m == 'POST') {
      final msgId = p.split('/')[3];
      final val = (b['value'] as num?)?.toInt() ?? 0;
      for (final list in _messages.values) {
        for (final msg in list) {
          if (msg['id'] == msgId) msg['feedback'] = val;
        }
      }
      return {'learned': val == 1 ? 'example' : (val == -1 ? 'lesson' : null)};
    }

    if (p.startsWith('/v1/attachments/') && m == 'DELETE') {
      _attachments.remove(p.substring('/v1/attachments/'.length));
      return {'ok': true};
    }

    if (p.startsWith('/api/share/') && m == 'GET') {
      final conv = _conversations.first;
      return {
        'title': conv['title'],
        'model': conv['model'],
        'agentName': conv['agentName'],
        'messages': (_messages[conv['id']] ?? const []).map((x) => Map<String, dynamic>.from(x)).toList(),
      };
    }

    if (p.startsWith('/v1/shared/') && p.endsWith('/continue') && m == 'POST') {
      return {'conversationId': _conversations.first['id']};
    }

    return {'ok': true};
  }

  Future<dynamic> _handleAgentsSubroute(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic> body,
  ) async {
    final parts = path.split('/'); // ['', 'v1', 'agents', id, ...]
    final id = parts[3];
    final agent = _agentById(id);

    if (parts.length == 4) {
      if (method == 'GET') return {'agent': Map<String, dynamic>.from(agent)};
      if (method == 'PATCH') {
        for (final e in body.entries) {
          agent[e.key] = e.value;
        }
        agent['updatedAt'] = _nowIso();
        return {'agent': Map<String, dynamic>.from(agent)};
      }
      if (method == 'DELETE') {
        _agents.removeWhere((a) => a['id'] == id);
        return {'ok': true};
      }
    }

    final sub = parts[4];
    if (sub == 'knowledge') {
      final list = _knowledge.putIfAbsent(id, () => []);
      if (parts.length == 5) {
        if (method == 'GET') return {'sources': list.map((e) => Map<String, dynamic>.from(e)).toList()};
        if (method == 'POST') {
          final content = (body['content'] as String?) ?? '';
          list.insert(0, {
            'id': _nextId('know'),
            'title': (body['title'] as String?) ?? 'Untitled',
            'sourceType': (body['sourceType'] as String?) ?? 'text',
            'charCount': content.length,
            'createdAt': _nowIso(),
          });
          _syncAgentCounts(id);
          return {'chunks': (content.length / 400).ceil().clamp(1, 20)};
        }
      }
      if (parts.length == 6 && parts[5] == 'github' && method == 'POST') {
        final repo = (body['repo'] as String?) ?? 'demo/repo';
        list.insert(0, {
          'id': _nextId('know'),
          'title': repo,
          'sourceType': 'github',
          'charCount': 2400,
          'createdAt': _nowIso(),
        });
        _syncAgentCounts(id);
        return {'files': ['README.md', 'lib/main.dart']};
      }
      if (parts.length == 6 && method == 'DELETE') {
        list.removeWhere((s) => s['id'] == parts[5]);
        _syncAgentCounts(id);
        return {'ok': true};
      }
    }

    if (sub == 'memories') {
      final list = _agentMemories.putIfAbsent(id, () => []);
      if (parts.length == 5) {
        if (method == 'GET') return {'memories': list.map((e) => Map<String, dynamic>.from(e)).toList()};
        if (method == 'POST') {
          list.insert(0, {
            'id': _nextId('amem'),
            'content': (body['content'] as String?) ?? '',
            'category': (body['category'] as String?) ?? 'preference',
            'source': 'explicit',
            'enabled': true,
            'status': 'active',
            'pinned': false,
            'confidence': 1.0,
            'createdAt': _nowIso(),
          });
          _syncAgentCounts(id);
          return {'ok': true};
        }
        if (method == 'DELETE') {
          if (query['all'] == 'true') {
            list.clear();
          } else {
            list.removeWhere((m) => m['source'] == 'conversation');
          }
          _syncAgentCounts(id);
          return {'ok': true};
        }
      }
      if (parts.length == 6) {
        final memId = parts[5];
        if (method == 'PATCH') {
          final m = list.firstWhere((e) => e['id'] == memId, orElse: () => throw ApiException(404, 'Memory not found.'));
          for (final e in body.entries) {
            m[e.key] = e.value;
          }
          return {'ok': true};
        }
        if (method == 'DELETE') {
          list.removeWhere((e) => e['id'] == memId);
          _syncAgentCounts(id);
          return {'ok': true};
        }
      }
    }

    if (sub == 'events' && method == 'GET') {
      return {
        'events': [
          {'type': 'created', 'summary': 'Demo agent initialized with starter knowledge.', 'createdAt': _nowIso()},
        ],
      };
    }

    if (sub == 'examples') {
      final list = _examples.putIfAbsent(id, () => []);
      if (parts.length == 5) {
        if (method == 'GET') return {'examples': list.map((e) => Map<String, dynamic>.from(e)).toList()};
        if (method == 'POST') {
          list.insert(0, {
            'id': _nextId('ex'),
            'input': (body['input'] as String?) ?? '',
            'output': (body['output'] as String?) ?? '',
            'source': 'manual',
            'approved': true,
          });
          _syncAgentCounts(id);
          return {'ok': true};
        }
      }
      if (parts.length == 6) {
        final exId = parts[5];
        if (method == 'PATCH') {
          final ex = list.firstWhere((e) => e['id'] == exId, orElse: () => throw ApiException(404, 'Example not found.'));
          for (final e in body.entries) {
            ex[e.key] = e.value;
          }
          return {'ok': true};
        }
        if (method == 'DELETE') {
          list.removeWhere((e) => e['id'] == exId);
          _syncAgentCounts(id);
          return {'ok': true};
        }
      }
    }

    if (sub == 'api-keys') {
      final list = _agentKeys.putIfAbsent(id, () => []);
      if (parts.length == 5) {
        if (method == 'GET') return {'keys': list.map((e) => Map<String, dynamic>.from(e)).toList()};
        if (method == 'POST') {
          final keyId = _nextId('key');
          final secret = 'nx_live_demo_${keyId}_preview';
          list.insert(0, {
            'id': keyId,
            'name': (body['name'] as String?) ?? 'Demo key',
            'keyPrefix': secret.substring(0, 14),
            'requestCount': 0,
            'lastUsedAt': null,
            'scopes': body['scopes'] ?? ['chat'],
            'settings': body['settings'] ?? const <String, dynamic>{},
            'expiresAt': body['expiresAt'],
          });
          return {'secret': secret};
        }
      }
      if (parts.length == 6) {
        final keyId = parts[5];
        if (method == 'PATCH') {
          final k = list.firstWhere((e) => e['id'] == keyId, orElse: () => throw ApiException(404, 'API key not found.'));
          for (final e in body.entries) {
            k[e.key] = e.value;
          }
          return {'ok': true};
        }
        if (method == 'DELETE') {
          list.removeWhere((e) => e['id'] == keyId);
          return {'ok': true};
        }
      }
    }

    if (sub == 'finetune') {
      if (parts.length == 5 && method == 'GET') {
        return {'exampleCount': (_examples[id] ?? const []).length, 'minExamples': 10, 'jobs': <Map<String, dynamic>>[]};
      }
      if (parts.length == 6 && parts[5] == 'dataset' && method == 'GET') {
        return (_examples[id] ?? const [])
            .map((e) => jsonEncode({'messages': [{'role': 'user', 'content': e['input']}, {'role': 'assistant', 'content': e['output']}]}))
            .join('\n');
      }
      return {'ok': true};
    }

    if (sub == 'tune') {
      final runs = _tuningRuns.putIfAbsent(id, () => []);
      if (parts.length == 6 && parts[5] == 'runs' && method == 'GET') {
        return {'runs': runs.map((r) => Map<String, dynamic>.from(r)).toList()};
      }
      if (parts.length == 6 && parts[5] == 'generate' && method == 'POST') {
        final count = ((body['count'] as num?)?.toInt() ?? 2).clamp(1, 5);
        for (var i = 0; i < count; i++) {
          (_examples.putIfAbsent(id, () => [])).insert(0, {
            'id': _nextId('ex'),
            'input': 'Sample question ${i + 1} for ${agent['name']}',
            'output': 'Concise structured answer tailored to ${(body['goal'] as String?) ?? 'your instructions'}.',
            'source': 'synthetic',
            'approved': true,
          });
        }
        _syncAgentCounts(id);
        return {'created': count};
      }
      if (parts.length == 6 && parts[5] == 'import' && method == 'POST') {
        return {'imported': 1};
      }
      if (parts.length == 6 && parts[5] == 'prompt' && method == 'POST') {
        final run = <String, dynamic>{
          'id': _nextId('tune'),
          'kind': 'prompt',
          'goal': (body['goal'] as String?) ?? '',
          'status': 'completed',
          'baselineScore': 7.2,
          'tunedScore': 8.6,
          'promptBefore': agent['systemPrompt'],
          'promptAfter': '${agent['systemPrompt']} Prioritize ${(body['goal'] as String?) ?? 'clarity and accuracy'}.',
          'applied': false,
          'details': {'cases': <Map<String, dynamic>>[]},
          'createdAt': _nowIso(),
        };
        runs.insert(0, run);
        return {'run': run};
      }
      if (parts.length == 8 && parts[5] == 'runs') {
        final runId = parts[6];
        final action = parts[7];
        final r = runs.firstWhere((x) => x['id'] == runId, orElse: () => throw ApiException(404, 'Run not found.'));
        if (action == 'apply') {
          r['applied'] = true;
          agent['systemPrompt'] = r['promptAfter'];
        } else if (action == 'revert') {
          r['applied'] = false;
          agent['systemPrompt'] = r['promptBefore'];
        }
        return {'ok': true};
      }
    }

    return {'ok': true};
  }

  Future<dynamic> _handleConversationSubroute(String method, String path, Map<String, dynamic> body) async {
    final parts = path.split('/'); // ['', 'v1', 'conversations', id, ...]
    final id = parts[3];
    final conv = _convById(id);

    if (parts.length == 4) {
      if (method == 'PATCH') {
        for (final k in ['title', 'pinned', 'archived', 'locked']) {
          if (body.containsKey(k)) conv[k] = body[k];
        }
        conv['updatedAt'] = _nowIso();
        return {'ok': true};
      }
      if (method == 'DELETE') {
        _conversations.removeWhere((c) => c['id'] == id);
        _messages.remove(id);
        return {'ok': true};
      }
    }

    if (parts.length == 5 && parts[4] == 'messages' && method == 'GET') {
      return {
        'conversation': Map<String, dynamic>.from(conv),
        'messages': (_messages[id] ?? const []).map((m) => Map<String, dynamic>.from(m)).toList(),
      };
    }

    if (parts.length == 5 && parts[4] == 'share') {
      if (method == 'POST') {
        conv['shared'] = true;
        return {'url': '${AppConfig.apiBaseUrl}/s/demo-$id'};
      }
      if (method == 'DELETE') {
        conv['shared'] = false;
        return {'ok': true};
      }
    }

    if (parts.length == 5 && parts[4] == 'api-key' && method == 'POST') {
      final agentId = (conv['agentId'] as String?) ?? _agents.first['id'] as String;
      final agent = _agentById(agentId);
      final secret = 'nx_live_demo_${_nextId('k')}';
      return {'secret': secret, 'baseUrl': AppConfig.publicApiBase, 'agent': {'id': agent['id'], 'name': agent['name']}};
    }

    return {'ok': true};
  }

  Future<dynamic> upload(
    String path, {
    required String fileName,
    required List<int> bytes,
    Map<String, String> fields = const {},
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.5);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    onProgress?.call(1.0);

    if (path == '/v1/attachments') {
      final id = _nextId('att');
      final lower = fileName.toLowerCase();
      final kind = (lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.webp'))
          ? 'image'
          : 'document';
      final att = {'id': id, 'name': fileName, 'kind': kind, 'size': bytes.length, 'mime': ''};
      _attachments[id] = att;
      return {'attachment': att};
    }

    if (path.endsWith('/knowledge/upload')) {
      final parts = path.split('/');
      final agentId = parts[3];
      _knowledge.putIfAbsent(agentId, () => []).insert(0, {
        'id': _nextId('know'),
        'title': fileName,
        'sourceType': 'file',
        'charCount': bytes.length,
        'createdAt': _nowIso(),
      });
      _syncAgentCounts(agentId);
      return {'chunks': (bytes.length / 800).ceil().clamp(1, 15)};
    }

    if (path == '/v1/resume/grade') {
      final grade = <String, dynamic>{
        'id': _nextId('grade'),
        'fileName': fileName,
        'overall': 82,
        'correctedOverall': null,
        'agentId': fields['agentId'],
        'model': 'llama-3.3-70b-versatile',
        'createdAt': _nowIso(),
        'result': {
          'summary': 'Strong engineering fundamentals with clear project outcomes (demo evaluation).',
          'sections': [
            {'name': 'Impact & Metrics', 'score': 8, 'measured': 8.0, 'judged': 8, 'verified': true, 'comment': 'Clear project descriptions.'},
            {'name': 'Technical Depth', 'score': 8, 'measured': 8.0, 'judged': 8, 'verified': true, 'comment': 'Good stack coverage.'},
          ],
          'strengths': ['Clean structure and scannable sections', 'Relevant technical skills'],
          'improvements': ['Quantify latency or adoption metrics where possible'],
          'keywords': {'matched': <String>['Flutter', 'Dart', 'APIs'], 'missing': <String>[]},
          'evidence': <Map<String, dynamic>>[],
        },
      };
      _resumeGrades.insert(0, grade);
      return {'grade': grade};
    }

    return {'ok': true};
  }

  Stream<SseEvent> streamChat(Map<String, dynamic> body, {required http.Client client}) async* {
    final prompt = (body['message'] as String? ?? '').trim();
    final incognito = body['incognito'] == true;
    final agentId = body['agentId'] as String?;
    Map<String, dynamic>? agent;
    if (agentId != null) {
      for (final a in _agents) {
        if (a['id'] == agentId) {
          agent = a;
          break;
        }
      }
    }
    final model = (body['model'] as String?) ?? (agent?['model'] as String?) ?? 'llama-3.3-70b-versatile';
    final provider = (body['provider'] as String?) ?? (agent?['provider'] as String?) ?? 'free';

    var convId = body['conversationId'] as String?;
    String title;
    if (convId == null || incognito) {
      convId ??= _nextId('demo-conv');
      title = prompt.length > 42 ? '${prompt.substring(0, 42)}…' : prompt;
      if (!incognito) {
        _conversations.insert(0, {
          'id': convId,
          'title': title,
          'provider': provider,
          'model': model,
          'agentId': agent?['id'],
          'agentName': agent?['name'],
          'pinned': false,
          'archived': false,
          'locked': false,
          'shared': false,
          'updatedAt': _nowIso(),
        });
        _messages[convId] = [];
      }
    } else {
      final c = _convById(convId);
      title = c['title'] as String;
      c['updatedAt'] = _nowIso();
    }

    final userMsg = {
      'id': _nextId('msg'),
      'role': 'user',
      'content': prompt,
      'status': 'complete',
      'feedback': 0,
      'createdAt': _nowIso(),
    };
    final msgId = _nextId('msg');
    if (!incognito) {
      _messages.putIfAbsent(convId, () => []).add(userMsg);
    }

    yield SseEvent('meta', {'conversationId': convId, 'messageId': msgId, 'title': title});
    await Future<void>.delayed(const Duration(milliseconds: 120));

    final replyText = _composeDemoReply(prompt, agent: agent, model: model);
    final words = replyText.split(' ');
    for (var i = 0; i < words.length; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 18));
      yield SseEvent('delta', {'text': i == 0 ? words[i] : ' ${words[i]}'});
    }

    if (!incognito) {
      _messages[convId]!.add({
        'id': msgId,
        'role': 'assistant',
        'content': replyText,
        'status': 'complete',
        'feedback': 0,
        'model': model,
        'createdAt': _nowIso(),
      });
    }
    yield const SseEvent('done', {'status': 'complete'});
  }

  String _composeDemoReply(String prompt, {Map<String, dynamic>? agent, required String model}) {
    final who = agent != null ? '**${agent['name']}** (`$model`)' : '`$model`';
    return 'Demo reply from $who:\n\n'
        'You asked: *“$prompt”*\n\n'
        'This response is generated locally by **Rabbit AI Demo Mode** so you can test streaming replies, '
        'agents, memory, and chat history without configuring API keys or email verification.\n\n'
        '- Switch models or agents from the picker at the top\n'
        '- Create or edit agents under **Agents**\n'
        '- Manage saved chats in **History**';
  }

  Map<String, dynamic> _catalogPayload() => {
        'providers': [
          {'id': 'free', 'label': 'Free Tier', 'configured': true, 'requiresKey': false},
          {'id': 'openai', 'label': 'OpenAI', 'configured': _providerKeys.containsKey('openai'), 'requiresKey': true},
          {'id': 'anthropic', 'label': 'Anthropic', 'configured': _providerKeys.containsKey('anthropic'), 'requiresKey': true},
          {'id': 'gemini', 'label': 'Google Gemini', 'configured': true, 'requiresKey': false},
          {'id': 'groq', 'label': 'Groq', 'configured': true, 'requiresKey': false},
        ],
        'models': [
          {
            'id': 'llama-3.3-70b-versatile',
            'name': 'Llama 3.3 70B',
            'provider': 'free',
            'description': 'Fast all-round model (Demo)',
            'available': true,
            'capabilities': ['tools'],
          },
          {
            'id': 'gemini-2.5-flash',
            'name': 'Gemini 2.5 Flash',
            'provider': 'free',
            'description': 'Fast multimodal model (Demo)',
            'available': true,
            'capabilities': ['vision', 'tools'],
          },
          {
            'id': 'openai/gpt-oss-120b',
            'name': 'GPT-OSS 120B',
            'provider': 'free',
            'description': 'Open-weights reasoning model (Demo)',
            'available': true,
            'capabilities': ['tools'],
          },
        ],
        'free': {'enabled': true, 'remaining': 50, 'dailyLimit': 50},
      };
}
