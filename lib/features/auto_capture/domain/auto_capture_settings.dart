import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/secure_key_value_store.dart';
import '../../../core/network/webdav_providers.dart';
import '../data/capture_channel.dart';

/// 自动记账的用户设置（V35 起；V44 加「只记付款」，V46 把它改成唯一的源头闸）。
///
/// 【为什么只剩两个布尔】这两个开关回答的是同一件事的两半：开不开、开到哪。
/// V43 曾经有过一张「哪些 App 不记」的包名表（默认含拼多多），V44 的白名单
/// 一落地它就废了 —— 白名单之外的 App 一屏都不采，表里列谁都不再改变结果。
/// 留着一颗拨了没反应的开关，比没有这颗开关更坏：用户会以为它在生效。
///
/// 【为什么默认关】无障碍服务能读到全屏文字，这件事必须由用户自己同意。
/// 默认开会在第一次安装时就要权限弹窗，而那时用户还不知道这 App 干什么。
@immutable
class AutoCaptureSettings {
  const AutoCaptureSettings({
    this.enabled = false,
    this.payOnly = true,
  });

  /// 总开关。关掉之后无障碍服务即使被系统启用也不再上报候选。
  final bool enabled;

  /// 源头白名单：只认微信与支付宝的付款页。
  ///
  /// 【V51：它不再是用户开关，恒为 true】原来这是一颗独立的开关，
  /// 现在并进总开关了 —— 开着总开关就收窄到这两个 App，关掉就一条不采。
  /// 字段留着而不是删掉，是因为解析链（[AutoCaptureEngine.interpret] /
  /// [CaptureTextParser.payOnly]）与原生闸门都按这个布尔分支；把它删掉
  /// 等于把「只认付款、不认转账」这条规则一起删掉。
  ///
  /// 【为什么还要持久化】老版本写下的 '0' 会留在钥匙串里。读的时候不认它
  /// （见 [AutoCaptureSettingsNotifier.build]），同时下一次拨开关会把它洗成
  /// '1'，升级用户不会带着一颗「静默关闭」的历史开关继续跑。
  ///
  /// 【关】只有一种情况会让它是 false：解析链被单独调用（模拟捕获的测试
  /// 语料）。真正的关掉是总开关那一件事，不要再给用户第二个「关」。
  final bool payOnly;

  AutoCaptureSettings copyWith({bool? enabled, bool? payOnly}) =>
      AutoCaptureSettings(
        enabled: enabled ?? this.enabled,
        payOnly: payOnly ?? this.payOnly,
      );

  @override
  bool operator ==(Object other) =>
      other is AutoCaptureSettings &&
      other.enabled == enabled &&
      other.payOnly == payOnly;

  @override
  int get hashCode => Object.hash(enabled, payOnly);
}

class AutoCaptureSettingsNotifier extends AsyncNotifier<AutoCaptureSettings> {
  /// 与 AssistantDefaults 同一命名空间：settings.* 下按功能分键。
  static const String enabledKey = 'settings.auto_capture.enabled';

  /// 旧版「只记付款」开关留下的键。
  ///
  /// 【留着读写，但不再相信它的值】V51 把两颗开关并成一颗之后，这个键对
  /// 界面的意义没了，可升级用户的钥匙串里还躺着它 —— 有人当年把它拨成
  /// '0'，那是「什么都不记」。现在再把 '0' 读回来并尊重它，等于让一颗已经
  /// 从设置页消失的开关继续决定用户能不能记账，而他找不到地方关掉它。
  /// 所以：读进来一律按 true 落状态，下一次拨总开关时顺手写回 '1'。
  static const String payOnlyKey = 'settings.auto_capture.pay_only';

  @override
  Future<AutoCaptureSettings> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(enabledKey);
    return AutoCaptureSettings(enabled: raw == '1' || raw == 'true');
  }

  Future<void> setEnabled(bool enabled) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(enabledKey, enabled ? '1' : '0');
    // 顺序：先落盘，再通知原生。反过来的话原生可能已经开始上报，
    // 而这边还没记住「用户同意过」，下次冷启动会把开关读回关。
    //
    // 这里直接 new 一个通道而不是读 captureChannelProvider：那个 provider
    // 所在的文件反过来要 import 本文件（拿 autoCaptureSettingsProvider），
    // 两个文件互相引用在 Dart 里能编过，但阅读顺序会变成环。而这条调用只是
    // 一次 invokeMethod，不碰 setMethodCallHandler，独立实例完全等价。
    await CaptureChannel().setCaptureEnabled(enabled);
    // 【白名单跟着总开关一起推】V51 起它恒为 true，而原生那份的历史默认值
    // 曾经是 false（V46 的语义）。用户升级上来、只拨总开关的那一次，就是
    // 把原生侧那个旧的 false 洗成 true 的唯一时机 —— 不在这里推，无障碍
    // 服务会一直站在 :54 那道 isPayOnly 闸前面一个事件都不采。
    await CaptureChannel().setPayOnly(true);
    // 顺手把旧键洗成 '1'：写一次之后，即使以后有人翻钥匙串也读不到 '0'。
    await store.write(payOnlyKey, '1');
    final AutoCaptureSettings current =
        state.valueOrNull ?? const AutoCaptureSettings();
    state = AsyncValue<AutoCaptureSettings>.data(
      current.copyWith(enabled: enabled),
    );
  }
}

final autoCaptureSettingsProvider =
    AsyncNotifierProvider<AutoCaptureSettingsNotifier, AutoCaptureSettings>(
  AutoCaptureSettingsNotifier.new,
);
