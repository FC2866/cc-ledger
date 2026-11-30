#!/usr/bin/env bash
# 一键导出 UI 截图（视觉自审用）。
#
# 用法：
#   bash tools/shots.sh            重出全部截图到 artifacts/ui_shots/
#   bash tools/shots.sh --check    只比对不写盘，有像素差异退出码非 0
#   bash tools/shots.sh --open     出图后打开产物目录
#   bash tools/shots.sh 16         只跑用例名含 16 的（对应 flutter --plain-name）
#
# 为什么不直接敲 flutter test：
#   1. flutter 常常不在 PATH 里，得先探 FLUTTER_ROOT 再退回 PATH；
#   2. --update-goldens 会整目录重写，跑之前得确认产物目录在；
#   3. 跑完要数张数 —— 用例被注释掉时 flutter test 依然「全绿」，
#      只有数一遍 PNG 才能发现「少了一张」。
set -euo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$SRC/artifacts/ui_shots"
SPEC="tools/ui_shots/capture_test.dart"

UPDATE=1
OPEN=0
NAME=""

while [ $# -gt 0 ]; do
  case "$1" in
    --check) UPDATE=0 ;;
    --open)  OPEN=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    -*) echo "!! 未知参数 $1（可用：--check / --open / 用例名片段）" >&2; exit 1 ;;
    *) NAME="$1" ;;
  esac
  shift
done

# ---------------------------------------------------------------- 找 flutter
# 优先 FLUTTER_ROOT，最后看 PATH。
FLUTTER=""
if [ -n "${FLUTTER_ROOT-}" ] && [ -f "$FLUTTER_ROOT/bin/flutter.bat" ]; then
  FLUTTER="$FLUTTER_ROOT/bin/flutter.bat"
elif command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
else
  echo "!! 找不到 flutter：设 FLUTTER_ROOT，或把 flutter 加进 PATH" >&2
  exit 1
fi

cd "$SRC"
mkdir -p "$OUT"

# ---------------------------------------------------------------- 跑
CMD=("$FLUTTER" test "$SPEC" --reporter=compact)
if [ "$UPDATE" -eq 1 ]; then CMD+=(--update-goldens); fi
if [ -n "$NAME" ]; then CMD+=(--plain-name "$NAME"); fi

echo "== flutter: $FLUTTER"
echo "== 产物目录: $OUT"
if [ "$UPDATE" -eq 1 ]; then echo "== 模式: 重出（--update-goldens）"; else echo "== 模式: 只比对（--check）"; fi
if [ -n "$NAME" ]; then echo "== 过滤: $NAME"; fi

set +e
"${CMD[@]}"
CODE=$?
set -e

# ---------------------------------------------------------------- 数张数
# 用例被注释掉、或 golden 文件被删，flutter test 都不会报错。
# 把实际 PNG 数量打出来，跟用例数对不上就该警觉。
COUNT=$(find "$OUT" -name "*.png" | grep -c . || true)
echo ""
echo "== PNG 张数: $COUNT"
if [ "$UPDATE" -eq 0 ] && [ "$CODE" -eq 0 ]; then
  echo "== 全部与已存截图一致"
fi

if [ "$OPEN" -eq 1 ]; then
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) explorer.exe "$(cygpath -w "$OUT")" >/dev/null 2>&1 || true ;;
    Darwin) open "$OUT" ;;
    *) xdg-open "$OUT" >/dev/null 2>&1 || true ;;
  esac
fi

exit "$CODE"
