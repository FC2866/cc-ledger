/// 应用版本号 —— 全仓库唯一真源。
///
/// 为什么单独一个文件，而不是像以前那样散在三处：
/// `settings_screen.dart` 的「关于」要显示它，`backup_data_engine.dart` 要把它写进
/// 备份 JSON 的 header（事后才能回答「这份备份是哪个版本吐的」）。两处各抄一份
/// 字面量，改漏一处就是「设置里写 0.5.6、备份 header 写 0.5.5」这种没人会发现的对不上。
///
/// 唯一真源仍然是 `pubspec.yaml` 的 `version:` 行（Gradle 用它生成 versionCode /
/// versionName）。这里的常量由 `tools/build_apk.sh` 在打包时用 sed 同步，脚本里有
/// 回读校验：只要这行没被改成新版本号，构建直接失败。
///
/// 没有引入 `package_info_plus`：为了显示一行字符串而多一个需要平台通道的原生插件，
/// 代价远大于收益。
const String kAppVersion = '0.5.6+76';
