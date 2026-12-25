#!/bin/bash
# 打包入口：一次同时产出 rootless 与 roothide 两个 deb
#   rootless 走 $THEOS（默认 ~/theos）
#   roothide 走 roothide/theos（默认 ~/theos-roothide）
set -euo pipefail
cd "$(dirname "$0")"

THEOS_ROOTLESS="${THEOS_ROOTLESS:-$HOME/theos}"
THEOS_ROOTHIDE="${THEOS_ROOTHIDE:-$HOME/theos-roothide}"

for dir in "$THEOS_ROOTLESS" "$THEOS_ROOTHIDE"; do
    if [[ ! -d "$dir" ]]; then
        echo "缺少 Theos：$dir" >&2
        exit 1
    fi
done

# 每次打包自动升一位 patch 版本号，并同步 control 与 prefs/Resources/Info.plist
bump_version() {
    local current major minor patch
    current=$(awk -F': *' '/^Version:/ {print $2; exit}' control)
    major=$(printf '%s' "$current" | cut -d. -f1)
    minor=$(printf '%s' "$current" | cut -d. -f2)
    patch=$(printf '%s' "$current" | cut -d. -f3)
    patch=$(( ${patch:-0} + 1 ))

    local new="$major.$minor.$patch"
    echo "==> 版本号 $current → $new"

    sed -i '' "s|^Version: .*|Version: $new|" control
    /usr/libexec/PlistBuddy \
        -c "Set :CFBundleShortVersionString $new" \
        -c "Set :CFBundleVersion $new" \
        prefs/Resources/Info.plist
}

bump_version

build() {
    local scheme=$1 theos=$2
    echo "==> 构建 ${scheme}（${theos}）"
    THEOS="$theos" make clean >/dev/null
    THEOS="$theos" make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME="$scheme"
}

build rootless "$THEOS_ROOTLESS"
build roothide "$THEOS_ROOTHIDE"

echo "==> 产物"
ls -1 packages/*.deb
