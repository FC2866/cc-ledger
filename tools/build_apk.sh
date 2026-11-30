#!/usr/bin/env bash
# 一键构建 release APK。
#
# 为什么不在项目目录里直接跑 flutter build apk：
#   本项目在 Windows 上常被放在含中文的目录里，AGP 的 aapt2 / AOT snapshotter
#   在 Windows 上处理非 ASCII 路径会失败（Error: Unable to read file ...app.dill /
#   AOT snapshotter exited with code 255）。所以先拷一份到纯 ASCII 路径构建，
#   再把产物拷回 dist。
#
# 用法：
#   bash tools/build_apk.sh              # 自动 +1 Build Number 后打通用包（三架构）
#   bash tools/build_apk.sh --split      # 同上，但按 ABI 拆分出精简包
#   bash tools/build_apk.sh --no-bump    # 不涨版本号，原样重打（只用于验证构建环境）
#   bash tools/build_apk.sh --keep       # 保留 ASCII 构建目录（排查构建问题用）
set -euo pipefail

# 项目根目录取脚本所在目录的上一级，换机器、换路径都不用改脚本。
SRC="$(cd "$(dirname "$0")/.." && pwd)"
# 构建副本必须落在纯 ASCII 路径下（原因见上方注释），但那是 Windows 才有的毛病：
#   Windows（MINGW / MSYS / CYGWIN）：拷一份到系统临时目录，或用 BUILD_DIR 指定；
#   Linux / macOS：路径本来就干净，直接在项目目录里构建，省掉一次全量复制。
# 判断放在这里而不是各段各判一次，后面所有步骤都只认 BUILD_DIR 是否等于 SRC。
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=1 ;;
  *)                    IS_WINDOWS=0 ;;
esac
if [ "$IS_WINDOWS" -eq 1 ]; then
  BUILD_DIR="${BUILD_DIR:-${TMPDIR:-/tmp}/ledger_apk}"
else
  BUILD_DIR="${BUILD_DIR:-$SRC}"
fi
DIST="$SRC/dist"
KEEP=0
SPLIT=0
BUMP=1

for arg in "$@"; do
  case "$arg" in
    --keep)    KEEP=1 ;;
    --split)   SPLIT=1 ;;
    --no-bump) BUMP=0 ;;
    *) echo "!! 未知参数 $arg（可用：--split / --no-bump / --keep）" >&2; exit 1 ;;
  esac
done

# 工具链位置一律从环境读，缺了才用常见默认值 —— 脚本里不写死任何本机路径。
# 换机器时把 JAVA_HOME / ANDROID_HOME / GRADLE_USER_HOME export 出去即可。
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$HOME/.gradle}"
if [ -n "${JAVA_HOME-}" ]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn

APP_VERSION_DART="$SRC/lib/core/app_version.dart"

# ---------------------------------------------------------------- 版本号
# 规矩：**每次重新打包都必须涨版本号**。
#   Android 只认 versionCode 更大的包做覆盖安装，同一个 versionCode 重打出来的
#   包会被系统拒装（INSTALL_FAILED_VERSION_DOWNGRADE / 应用未安装），而且两份
#   同名不同内容的 APK 在手机上和网盘里根本分不出谁新谁旧。
# 所以这里默认把 Build Number +1（0.2.0+2 → 0.2.0+3）。
#
# 版本号在仓库里只有一个真源：pubspec.yaml 的 version 行。
# 「关于」页显示的版本与备份 header 里的 app_version 都读
# lib/core/app_version.dart 的同一个常量，由本脚本从 pubspec 同步过来。
# README 的 release 徽章用 shields 的动态徽章、发布清单直接指向 pubspec，
# 都不再写死版本号 —— 每多抄一处，就多一个改漏的机会。
VERSION="$(grep -E '^version:' "$SRC/pubspec.yaml" | head -1 | sed -E 's/^version:[[:space:]]*//' | tr -d '[:space:]')"
if [ -z "$VERSION" ]; then
  echo "!! 读不到 pubspec.yaml 的 version 行" >&2
  exit 1
fi

OLD_VERSION="$VERSION"
if [ "$BUMP" -eq 1 ]; then
  BASE="${VERSION%%+*}"
  if [ "$BASE" = "$VERSION" ]; then
    BUILD=0
  else
    BUILD="${VERSION##*+}"
  fi
  case "$BUILD" in
    ''|*[!0-9]*) echo "!! version 行的 Build Number 不是数字：$VERSION" >&2; exit 1 ;;
  esac
  VERSION="$BASE+$((BUILD + 1))"
  echo "==> 版本 $OLD_VERSION → $VERSION（Build Number 自动 +1）"

  sed -i "s|^version: .*|version: $VERSION|" "$SRC/pubspec.yaml"
  sed -i "s|^const String kAppVersion = '.*';|const String kAppVersion = '$VERSION';|" "$APP_VERSION_DART"

  # 回读校验：两处都必须落到新版本号上。
  check() {
    if ! grep -q "$VERSION" "$1"; then
      echo "!! 版本号没写进 $1，构建中止（避免出现版本号不一致的包）" >&2
      exit 1
    fi
  }
  check "$SRC/pubspec.yaml"
  check "$APP_VERSION_DART"
  echo "==> 版本号已同步：pubspec.yaml（唯一真源）→ lib/core/app_version.dart"
else
  echo "==> 版本 $VERSION（--no-bump，未改版本号）"
fi

# ---------------------------------------------------------------- 同步源码
if [ "$BUILD_DIR" = "$SRC" ]; then
  echo "==> 直接在项目目录构建（当前系统不需要 ASCII 副本）"
else
  echo "==> 同步源码到 ASCII 路径 $BUILD_DIR"
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"
  cd "$SRC"
  # 用 while read 而不是 for $(ls)：包根的主文档文件名里带空格，
  # 单词拆分会把它撕成三段，cp 直接报 cannot stat。
  ls -A | grep -vE '^(build|\.dart_tool|dist)$' | while IFS= read -r item; do
    cp -r "$item" "$BUILD_DIR/"
  done
fi

# ---------------------------------------------------------------- 签名密钥
# 坑：android/key.properties 里 storeFile=../keys/upload-keystore.jks 是相对
# android/ 目录解析的，而 android/ 的父目录是包根 —— Gradle 真正去找的是
# <pkg>/android/keys/upload-keystore.jks，不是 <pkg>/keys/。
# 源项目里密钥放在 keys/（跟 RELEASE_CHECKLIST 的说明一致），所以这里补一份到
# 构建副本的 android/keys/ 下。漏了这一步会报：
#   Keystore file '...\android\keys\upload-keystore.jks' not found for signing config 'release'
KEYSTORE="$SRC/keys/upload-keystore.jks"
if [ ! -f "$KEYSTORE" ]; then
  echo "!! 找不到签名密钥 $KEYSTORE" >&2
  echo "   没有它 release 会退回 debug 签名，旧版本就再也覆盖升级不了。" >&2
  exit 1
fi
if [ "$BUILD_DIR" != "$SRC" ]; then
  mkdir -p "$BUILD_DIR/android/keys"
  cp "$KEYSTORE" "$BUILD_DIR/android/keys/upload-keystore.jks"
  echo "==> 密钥已放到副本的 android/keys/"
else
  echo "==> 在项目目录构建：密钥已在 keys/，Gradle 会按 ../keys 找到它"
fi

# ---------------------------------------------------------------- 构建
echo "==> 构建"
cd "$BUILD_DIR"
# flutter 可执行文件：优先 FLUTTER_ROOT，其次 PATH。
if [ -n "${FLUTTER_ROOT-}" ] && [ -x "$FLUTTER_ROOT/bin/flutter" ]; then
  FLUTTER="$FLUTTER_ROOT/bin/flutter"
elif command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
else
  echo "!! 找不到 flutter：设 FLUTTER_ROOT，或把 flutter 加进 PATH" >&2
  exit 1
fi
if [ "$SPLIT" -eq 1 ]; then
  "$FLUTTER" build apk --release --split-per-abi
else
  "$FLUTTER" build apk --release
fi

# ---------------------------------------------------------------- 收集产物
# 文件名带完整版本（含 Build Number），两次构建不会互相覆盖，也能一眼看出谁新。
echo "==> 收集产物到 $DIST"
mkdir -p "$DIST"
shopt -s nullglob
for apk in build/app/outputs/flutter-apk/*.apk; do
  base="$(basename "$apk")"
  case "$base" in
    app-release.apk)             out="ledger-$VERSION-release.apk" ;;
    app-arm64-v8a-release.apk)   out="ledger-$VERSION-arm64-v8a.apk" ;;
    app-armeabi-v7a-release.apk) out="ledger-$VERSION-armeabi-v7a.apk" ;;
    app-x86_64-release.apk)      out="ledger-$VERSION-x86_64.apk" ;;
    *) out="ledger-$VERSION-${base#app-}" ;;
  esac
  cp "$apk" "$DIST/$out"
  echo "    $out"
done

# 旧包一律清掉：versionCode 更低的装不上，留着只会让人装错版本。
for old in "$DIST"/ledger-*.apk; do
  case "$(basename "$old")" in
    ledger-"$VERSION"-*) ;;
    *) rm -f "$old"; echo "    删除旧包 $(basename "$old")" ;;
  esac
done

# ---------------------------------------------------------------- 同步安装说明
# 安装说明里写死了版本号、versionCode 和包文件名，打完包不跟着改就会和产物对不上
# （曾经出现文档说 0.2.0、dist 里却是 0.2.0+3 的情况）。这里一并改掉。
NOTE="$DIST/安装说明.md"
if [ -f "$NOTE" ]; then
  APK_FILE="$DIST/ledger-$VERSION-release.apk"
  APK_BYTES=$(wc -c < "$APK_FILE" | tr -d '[:space:]')
  SIZE_MB=$(( (APK_BYTES + 524288) / 1048576 ))
  APK_MB=$(awk "BEGIN{printf \"%.2f\", $APK_BYTES/1048576}")
  # 字节数与两个哈希必须跟着产物一起改：用户照着文档核校验值，拿到的若是上一版
  # 的数，只会判定「下错了 / 被人改过」。
  APK_MD5=$(md5sum "$APK_FILE" | cut -d' ' -f1)
  APK_SHA=$(sha256sum "$APK_FILE" | cut -d' ' -f1)
  # 分隔符用 # 而不是 |：表头那一行的模式里本身就有 |，用 | 当分隔符会把 sed 拆崩
  # （报 sed: unknown flag in s command）。
  sed -i -E "s#^版本 \`[^\`]*\` \(versionCode [0-9]+\)#版本 \`$VERSION\` (versionCode ${VERSION##*+})#" "$NOTE"
  sed -i -E "s#ledger-[0-9][^ ]*-release\.apk#ledger-$VERSION-release.apk#g" "$NOTE"
  sed -i -E "s#^(\| \*\*ledger-[^|]*\*\* \| )[^|]*MB#\1$SIZE_MB MB#" "$NOTE"
  sed -i -E "s#^\| 文件大小 \|.*#| 文件大小 | $APK_BYTES 字节（$APK_MB MB） |#" "$NOTE"
  sed -i -E "s#^\| MD5 \|.*#| MD5 | \`$APK_MD5\` |#" "$NOTE"
  sed -i -E "s#^\| SHA-256 \|.*#| SHA-256 | \`$APK_SHA\` |#" "$NOTE"
  echo "==> 安装说明已同步：$VERSION / versionCode ${VERSION##*+} / $SIZE_MB MB / $APK_MD5"
fi

# ---------------------------------------------------------------- 校验
echo "==> 校验签名"
# 取 build-tools 下版本号最大的那一份，不写死版本号。
BT_DIR="$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)"
BT_DIR="${BT_DIR%/}"
if [ -x "$BT_DIR/apksigner" ]; then
  APKSIGNER="$BT_DIR/apksigner"
else
  APKSIGNER="$BT_DIR/apksigner.bat"
fi
# 两个细节：
#  1) 必须带 -v，否则 apksigner 不打印 "Verifies" 这行，只有证书信息；
#  2) apksigner.bat 的输出是 CRLF，grep '^Verifies' 会被行尾 \r 顶掉，先 tr -d。
# 靠退出码判定成败，不靠输出文本。
for f in "$DIST"/ledger-"$VERSION"-*.apk; do
  echo "--- $(basename "$f")"
  if ! out="$("$APKSIGNER" verify -v --print-certs "$f" 2>&1)"; then
    echo "!! 验签失败: $f" >&2
    echo "$out" >&2
    exit 1
  fi
  printf '%s' "$out" | tr -d '\r' | grep -E '^Verifies|v2 scheme|v3 scheme|SHA-256 digest'
done

# ---------------------------------------------------------------- 收尾
# 先离开 $BUILD_DIR 再删：当前目录被删掉之后，后面任何命令（连 ls 都算）
# 都会报 "Not a directory"。
cd "$SRC"
if [ "$KEEP" -eq 0 ] && [ "$BUILD_DIR" != "$SRC" ]; then
  rm -rf "$BUILD_DIR"
  echo "==> 已清理 $BUILD_DIR"
fi

echo "==> 完成：$VERSION"
ls -lh "$DIST"
