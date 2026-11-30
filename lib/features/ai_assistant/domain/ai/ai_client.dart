library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 全仓唯一持有网络能力的类（V32）。
///
/// 【为什么只有它联网】「聊聊」的聊天路径一个字都不碰模型，这条约束如果靠
/// 提醒靠 code review 记住，早晚会被谁不小心接错。所以做成结构上的：
/// 只有这个类能发 HTTP，而它只在四个按钮的 onPressed 里被 new 出来，
/// 请求结束就销毁。assistant_controller 一行网络代码都没有。
///
/// 【为什么用 dart:io 的 HttpClient 而不是加 http 依赖】目标只有 Android
/// APK，dart:io 够用；少一个依赖就少一份兼容风险和一个版本号。真实网络
/// 动作被抽成 [AiTransport] 注入，这一层自己不持有请求能力 —— 上层不给
/// 实现，它就永远不联网（测试里注入一个直接抛错的实现，能证明这一点）。

/// 一次 HTTP POST 的最小契约。
///
/// 返回响应体字符串；任何失败（超时 / DNS / 非 2xx / 体为空）都返回 null，
/// 不抛异常。调用方只关心「拿到正文了没有」。
typedef AiTransport = Future<String?> Function({
  required Uri endpoint,
  required Map<String, String> headers,
  required String body,
  required Duration timeout,
});

/// 生产实现：dart:io。只在 App 里用。
class IoAiTransport {
  const IoAiTransport();

  Future<String?> call({
    required Uri endpoint,
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
  }) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = timeout
      // 不跟随跳转：跳转目标不可预期，一个被劫持的 baseUrl 能借 302 把
      // Authorization 头带去别的主机。
      ..maxConnectionsPerHost = 1;

    try {
      final HttpClientRequest request =
          await client.postUrl(endpoint).timeout(timeout);
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(body));

      final HttpClientResponse response =
          await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // 把响应体读空再关，避免连接池里留半截连接。
        await response.drain<void>().catchError((Object _) {});
        return null;
      }
      final String text =
          await response.transform(utf8.decoder).join().timeout(timeout);
      if (text.isEmpty) return null;
      return text;
    } catch (_) {
      // 任何异常都静默：这是可选的增强层，不该有弹窗、不该阻断任何现有功能。
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// 一次 AI 请求的失败原因。UI 只需要区分「没配」「没连上」「拿到了但没用」。
enum AiFailure { notConfigured, network, badResponse }

enum AiRunStatus { ok, failed, cancelled }

class AiRunOutcome<T> {
  const AiRunOutcome.ok(T value)
      : status = AiRunStatus.ok,
        _value = value,
        failure = null;

  const AiRunOutcome.failed(this.failure)
      : status = AiRunStatus.failed,
        _value = null;

  const AiRunOutcome.cancelled()
      : status = AiRunStatus.cancelled,
        _value = null,
        failure = null;

  final AiRunStatus status;
  final T? _value;
  final AiFailure? failure;

  T get value => _value as T;
  bool get isOk => status == AiRunStatus.ok;
}

/// 一次请求的完整参数。
class AiRequest {
  const AiRequest({
    required this.endpoint,
    required this.model,
    required this.apiKey,
    required this.systemPrompt,
    required this.userPayload,
    this.timeout = const Duration(seconds: 6),
    this.temperature = 0.2,
  });

  final String endpoint;
  final String model;
  final String apiKey;
  final String systemPrompt;
  final String userPayload;
  final Duration timeout;

  /// 温度压到 0.2：这四个任务要的是「照着事实说话」，不是发挥。
  final double temperature;

  /// 组一个 OpenAI / DeepSeek 兼容的 chat/completions 请求体。
  Map<String, Object?> toPayload() => <String, Object?>{
        'model': model,
        'temperature': temperature,
        // 不流式：半截文本意味着「说到一半断了」的状态要额外设计，
        // 而 6 秒能拿到的内容本来也不长。
        'stream': false,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': systemPrompt},
          <String, String>{'role': 'user', 'content': userPayload},
        ],
      };
}

/// 调用一次模型，把响应体里的 content 字符串取出来。
///
/// 返回 null = 这次没拿到可信正文。调用方据此降级，不做重试 ——
/// 重试只会把一个失败变成三次失败，还多花三倍 token。
Future<String?> callAi(AiRequest request,
    {required AiTransport transport}) async {
  final Uri endpoint;
  try {
    endpoint = Uri.parse(request.endpoint.trim());
  } catch (_) {
    return null;
  }
  if (!endpoint.hasScheme || endpoint.host.isEmpty) return null;

  final String? raw = await transport(
    endpoint: endpoint,
    headers: <String, String>{
      'Authorization': 'Bearer ' + request.apiKey,
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    },
    body: jsonEncode(request.toPayload()),
    timeout: request.timeout,
  );
  if (raw == null) return null;

  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;

  final Object? choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final Object? first = choices.first;
  if (first is! Map) return null;
  final Object? message = first['message'];
  if (message is! Map) return null;
  final Object? content = message['content'];
  if (content is! String || content.trim().isEmpty) return null;

  return content;
}

/// 把模型返回的 content 解析成 JSON 对象。
///
/// 【为什么要剥代码围栏】模型经常把 JSON 包在 ```json ... ``` 里，即使
/// prompt 里明说了「只输出 JSON」。这不是它不听话，是训练数据里那种格式
/// 太多了。剥一下比在 prompt 里反复强调有效。
Map<String, Object?>? parseAiJson(String content) {
  String text = content.trim();
  if (text.startsWith('```')) {
    final int firstBreak = text.indexOf('\n');
    if (firstBreak >= 0) text = text.substring(firstBreak + 1);
    if (text.endsWith('```')) text = text.substring(0, text.length - 3);
    text = text.trim();
  }
  // 兜底：截取第一个 { 到最后一个 }。前后有废话时也能救回来。
  final int start = text.indexOf('{');
  final int end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final String body = text.substring(start, end + 1);

  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  return <String, Object?>{
    for (final MapEntry<Object?, Object?> e in decoded.entries)
      e.key.toString(): e.value
  };
}
