## 改了什么

<!-- 一句话说清。如果是修 bug，先说清原来错在哪 -->

## 怎么验证的

- [ ] `dart format lib test tools` → 0 changed
- [ ] `flutter analyze` → 0 error 0 warning
- [ ] `flutter test` → 全绿（当前基线 1554 passed）
- [ ] `bash tools/shots.sh` + `bash tools/shots.sh --check` → 退出码 0（改动了 UI 时必跑）

设备/系统上手工验证过的部分：

<!-- 例：Pixel 8 / Android 15，验了长按语音与自动记账确认卡片 -->

## 有没有破坏性变更

- [ ] 数据库结构变更（需要迁移脚本）
- [ ] 备份格式变更（formatVersion 要 +1，且旧备份仍可解）
- [ ] Android 权限 / Manifest 变更
- [ ] 依赖增删（说明理由）

以上都没勾就是纯逻辑改动。

## 关联 Issue

<!-- Closes #123 -->
