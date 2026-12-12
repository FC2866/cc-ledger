# 文档索引

本目录分两层：**根目录是正式文档**（对外发布、长期维护），**`history/` 是过程记录**（开发期间的方案与报告，只作背景，不再更新）。

## 正式文档

| 文档 | 讲什么 | 谁适合看 |
|---|---|---|
| [WHY.md](WHY.md) | 为什么做这个 App：零后端这个决定是怎么来的 | 所有人，尤其第一次听说这个项目的人 |
| [FEATURES.md](FEATURES.md) | 能力清单与边界，一条一条列清楚 | 想快速知道它能不能满足自己的人 |
| [USER_GUIDE.md](USER_GUIDE.md) | 使用手册：安装、记账、复盘、预算、备份恢复、自动记账、语音、AI 分析、常见问题 | 装好 App 的用户 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 分层、状态管理、数据流、加密与备份容器格式 | 想读代码或提 PR 的开发者 |
| [DESIGN.md](DESIGN.md) | 设计系统：色彩、间距、圆角、玻璃质感、动效原则 | 改 UI 的人 |
| [DESIGN_NOTES.md](DESIGN_NOTES.md) | 若干设计取舍的短记录 | 对细节好奇的人 |
| [PROJECT_LAYOUT.md](PROJECT_LAYOUT.md) | 目录结构导读，文件该放哪 | 新加入的贡献者 |
| [BUILD_AND_RUN.md](BUILD_AND_RUN.md) | 从零跑起来：环境、依赖、构建、真机调试 | 新加入的贡献者 |
| [TEST_BASELINE.md](TEST_BASELINE.md) | 测试基线与四道门禁怎么跑、失败怎么读 | 提交 PR 前 |
| [UI_VISUAL_SYSTEM_V4.md](UI_VISUAL_SYSTEM_V4.md) | 视觉规范细节（V4 基线） | 改 UI 的人 |
| [UI_SHOTS.md](UI_SHOTS.md) | golden 截图门禁：怎么重出、怎么比对 | 改了 UI 之后 |
| [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md) | 发版清单：每一版都要走一遍 | 发版的人 |
| [RELEASE_NOTES_v0.5.6.md](RELEASE_NOTES_v0.5.6.md) | 当前版本的 Release 正文 | 想看这一版改了什么的人 |
| [MAINTAINING.md](MAINTAINING.md) | 维护者手册：门禁、发版、issue 标签、PR 红线、项目边界 | 维护者 |
| [LAUNCH.md](LAUNCH.md) | 首发文案（V2EX / 少数派 / Reddit）与发布节奏 | 维护者 |

## 过程记录（`history/`）

开发期间的方案与阶段报告：UI 打磨报告 V2–V22、动效方案、玻璃质感方案、竞品差距方案 V1–V3、优化报告、已知问题报告、开源规划。**这些是历史快照，里面的数字与结论以当时为准**，不要当作当前状态。要了解"为什么当初这么选"，来这里翻；要了解"现在是什么样"，看根目录的正式文档。

## 从哪开始

- 只是想用：读 [USER_GUIDE.md](USER_GUIDE.md)。
- 想改代码：`PROJECT_LAYOUT.md` → `BUILD_AND_RUN.md` → `ARCHITECTURE.md` → `TEST_BASELINE.md`。
- 想发版：`RELEASE_CHECKLIST.md` → `MAINTAINING.md`。
