# 目录结构

> 从旧 README 迁出。`lib/` 按 app / core / features / shared 四层分，`features/` 下每一个
> 子目录都是一个业务域，各自带 data（模型 + DAO）/ domain（纯函数）/ presentation（页面与组件）。

### 目录结构

```
lib/
├── main.dart                     入口：开库 → ProviderScope → HomeShell
├── app/
│   ├── providers.dart            全局 Provider（数据库、当前视角）
│   ├── home_shell.dart           底部悬浮胶囊 tab bar + 中央凸起「记一笔」
│   ├── nav_registry.dart         18 条功能入口（标题 / 分组 / 拼音首字母）
│   ├── screen_search_screen.dart 功能搜索页
│   ├── dashboard_layout_provider.dart  首页三块开关
│   ├── reduce_motion_provider.dart     减少动效三档
│   ├── glass_effect_provider.dart      减弱透明效果开关 + GlassScope
│   └── config/app_theme.dart     亮/暗两套主题
├── core/
│   ├── money.dart                金额唯一入口：分 ↔ 元
│   ├── database/                 app_database / ddl / seed_data
│   ├── crypto/                   aes_security_helper / master_key_store
│   ├── backup/                   data_engine / orchestrator / auto_scheduler / sync_log_dao
│   ├── export/                   csv_exporter / csv_importer（RFC 4180）/ csv_import_service（预检 + 执行）
│   ├── network/                  webdav_service / client_adapter / credentials / error_mapper
│   └── utils/                    amount_input_controller / math_evaluator
├── features/
│   ├── dashboard/                首页：汇总卡 + 周期账单提醒 + 扇形构成卡（周 / 月可切）+ 连续记账 + 流水列表 + 月份步进 + 视角过滤
│   ├── transactions/             账户、分类、流水、模板、周期计划、待确认草稿、快照的 DAO / Provider / 页面
│   ├── projects/                 项目 DAO / 纯函数计算器（含日维度）/ 项目看板 / 项目详情 / 日柱图
│   ├── analytics/                复盘：月度趋势、扇形构成（domain 纯函数 + 共用卡）、四维度支出排行、逐月对比、年度回顾
│   ├── budget/                   预算：月度总额度 + 分类上限的 DAO / 健康度纯函数 / 设置页 / 首页环形
│   ├── logs/                     操作日志：模型 / DAO / 文案纯函数 / 按天分组 / 查看页（只写本机，不进备份）
│   ├── settings/                 设置页 + 坚果云备份与恢复页 + CSV 导入页 + 示例账本
│   └── auto_capture/             自动记账：无障碍通道 / 电商词表与场景否决 / 文本解析（int 分）/ 去重 /
│                                 待确认卡 + 草稿池（单条与批量落库）/ 二级页
│                                 （原生侧 android/.../PaymentAccessibilityService.kt 等 8 个 Kotlin 文件）
└── shared/
    ├── utils/feedback_helper.dart
    └── widgets/                  选择器、键盘、Toast、空态、页头（page_header）与二级页顶栏（ledger_app_bar）等复用组件
```
