# 界面截图

真机尺寸 780×1688（截图管线原始产物），全部由 `tools/shots.sh` 跑 golden 用例生成，
不是手工摆拍的图 —— 改了界面就该重出，能对得上的时候才算数。

| 文件 | 界面 | 看什么 |
|---|---|---|
| `home.png` | 首页（深色） | 汇总卡、周期账单提醒、扇形构成卡、连续记账、流水列表、月份步进 |
| `home-light.png` | 首页（浅色） | 同一套布局在浅色下的五级色阶与卡片层级 |
| `add-transaction.png` | 记一笔 | 自定义键盘（四则运算）、分类选择、账户与项目归属 |
| `analytics.png` | 复盘 · 总览 | 月度趋势柱/线切换、扇形构成、年度回顾入口 |
| `ledger.png` | 复盘 · 流水 | 四段共用同一套页头 + 月/年步进器，月份只有一处能翻 |
| `budget.png` | 首页 · 预算卡 | 通宽进度条、大号百分比、三档健康度配色 |
| `operation-log.png` | 操作日志 | 按天分组、分类/项目/标签筛选、改前改后 |
| `settings.png` | 设置 | 六张分组卡、二级页入口、备份与恢复 |

重新生成：

```bash
bash tools/shots.sh                       # 全量重出到 artifacts/ui_shots/
python tools/make_screenshots.py          # 挑 8 张压成宽 780 放进本目录
```

`artifacts/` 不入库（见 `.gitignore`），本目录这 8 张是唯一进仓库的截图。
