import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';

class ProfileData {
  ProfileData({
    required this.name,
    required this.email,
    this.website,
    this.country,
    this.languages = const [],
    this.linkedin,
    this.avatarData,
    this.agents = 0,
    this.conversations = 0,
    this.keys = 0,
  });
  final String name, email;
  final String? website, country, linkedin, avatarData;
  final List<String> languages;
  final int agents, conversations, keys;

  factory ProfileData.fromJson(Map<String, dynamic> j) {
    final u = Map<String, dynamic>.from(j['user'] as Map);
    final p = Map<String, dynamic>.from(j['profile'] as Map);
    final s = Map<String, dynamic>.from((j['stats'] as Map?) ?? const {});
    return ProfileData(
      name: (u['name'] as String?) ?? '',
      email: u['email'] as String,
      website: p['website'] as String?,
      country: p['country'] as String?,
      languages: ((p['languages'] as List?) ?? const []).cast<String>(),
      linkedin: p['linkedin'] as String?,
      avatarData: p['avatarData'] as String?,
      agents: (s['agents'] as num?)?.toInt() ?? 0,
      conversations: (s['conversations'] as num?)?.toInt() ?? 0,
      keys: (s['keys'] as num?)?.toInt() ?? 0,
    );
  }
}

final profileProvider = FutureProvider<ProfileData>((ref) async {
  final data = await ref.read(apiProvider).get('/v1/profile');
  return ProfileData.fromJson(Map<String, dynamic>.from(data as Map));
});

class ThemeModeController extends Notifier<ThemeMode> {
  static const _key = 'theme_mode';
  @override
  ThemeMode build() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null) state = ThemeMode.values.firstWhere((m) => m.name == v, orElse: () => ThemeMode.light);
    });
    return ThemeMode.light;
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    (await SharedPreferences.getInstance()).setString(_key, mode.name);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);
