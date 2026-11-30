import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/secure_key_value_store.dart';
import '../../../../core/network/webdav_providers.dart';

/// AI 分析层的配置（V32）。
///
/// 【为什么这东西存在】「聊聊」的聊天路径一个字都不联网，模型只在用户点
/// 四个固定按钮时被调用一次。这个配置就是那四个按钮的开关和凭据。
///
/// 【为什么开关和凭据分三个键存】照 DashboardLayout 与 AssistantDefaults 的
/// 同一理由：以后加第四个字段时，老用户不会因为整包 JSON 解析失败而一次
/// 丢掉已经填好的 baseUrl 和模型名。
///
/// 【为什么 baseUrl 和 model 有默认值、key 没有】默认值能让用户「只填一个
/// key 就能用」，少两格输入就少两次放弃。key 没有默认值也不该有 —— 那是个
/// 只属于用户自己的东西。
@immutable
class AiSettings {
  const AiSettings({
    this.enabled = false,
    this.baseUrl = defaultBaseUrl,
    this.model = defaultModel,
    this.apiKey = '',
  });

  /// 默认走 OpenAI 兼容的 chat/completions 形状，换供应商只需要改这一格。
  static const String defaultBaseUrl =
      'https://api.deepseek.com/v1/chat/completions';
  static const String defaultModel = 'deepseek-chat';

  /// 总开关。关着时四个按钮变灰，点了只提示去设置里开，不发任何请求。
  final bool enabled;

  final String baseUrl;
  final String model;
  final String apiKey;

  /// 四个按钮能不能真的发请求。缺一样都不行，缺了就静默不联网。
  bool get isReady =>
      enabled &&
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty;

  /// 给设置页显示的 mask 文本。key 从不回显明文。
  String get maskedKey {
    final String key = apiKey.trim();
    if (key.isEmpty) return '';
    if (key.length <= 8) return '••••••';
    return key.substring(0, 3) + '••••••' + key.substring(key.length - 4);
  }

  AiSettings copyWith({
    bool? enabled,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) {
    return AiSettings(
      enabled: enabled ?? this.enabled,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AiSettings &&
      other.enabled == enabled &&
      other.baseUrl == baseUrl &&
      other.model == model &&
      other.apiKey == apiKey;

  @override
  int get hashCode => Object.hash(enabled, baseUrl, model, apiKey);
}

class AiSettingsNotifier extends AsyncNotifier<AiSettings> {
  static const String enabledKey = 'settings.ai.enabled';
  static const String baseUrlKey = 'settings.ai.baseUrl';
  static const String modelKey = 'settings.ai.model';
  static const String apiKeyKey = 'settings.ai.apiKey';

  @override
  Future<AiSettings> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final List<String?> raw = await Future.wait<String?>(<Future<String?>>[
      store.read(enabledKey),
      store.read(baseUrlKey),
      store.read(modelKey),
      store.read(apiKeyKey),
    ]);
    return AiSettings(
      enabled: raw[0] == 'true',
      baseUrl: _or(raw[1], AiSettings.defaultBaseUrl),
      model: _or(raw[2], AiSettings.defaultModel),
      apiKey: _or(raw[3], ''),
    );
  }

  static String _or(String? value, String fallback) {
    if (value == null || value.isEmpty) return fallback;
    return value;
  }

  Future<void> setEnabled(bool value) async {
    await _write(enabledKey, value ? 'true' : 'false');
    state = AsyncValue<AiSettings>.data(_current.copyWith(enabled: value));
  }

  Future<void> setBaseUrl(String value) async {
    final String next = value.trim();
    final String stored = next.isEmpty ? AiSettings.defaultBaseUrl : next;
    await _write(baseUrlKey, stored);
    state = AsyncValue<AiSettings>.data(_current.copyWith(baseUrl: stored));
  }

  Future<void> setModel(String value) async {
    final String next = value.trim();
    final String stored = next.isEmpty ? AiSettings.defaultModel : next;
    await _write(modelKey, stored);
    state = AsyncValue<AiSettings>.data(_current.copyWith(model: stored));
  }

  Future<void> setApiKey(String value) async {
    final String next = value.trim();
    await _write(apiKeyKey, next);
    state = AsyncValue<AiSettings>.data(_current.copyWith(apiKey: next));
  }

  Future<void> clearApiKey() async {
    await _write(apiKeyKey, '');
    state = AsyncValue<AiSettings>.data(_current.copyWith(apiKey: ''));
  }

  AiSettings get _current => state.valueOrNull ?? const AiSettings();

  Future<void> _write(String key, String value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    if (value.isEmpty) {
      await store.delete(key);
    } else {
      await store.write(key, value);
    }
  }
}

final AsyncNotifierProvider<AiSettingsNotifier, AiSettings> aiSettingsProvider =
    AsyncNotifierProvider<AiSettingsNotifier, AiSettings>(
        AiSettingsNotifier.new);
