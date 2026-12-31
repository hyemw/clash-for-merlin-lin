#!/bin/sh
# 一键更新：从 GitHub Release 下载最新安装包，覆盖程序文件，保留配置和内核。
SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
. "$SCRIPT_DIR/lib.sh"
REPO="hyemw/clash-for-merlin-lin"
TMP=/tmp/clash_update.$$
mkdir -p "$TMP" || exit 1
trap 'rm -rf "$TMP"' EXIT
say() { echo "UPDATE: $*"; }
fail() { echo "UPDATE_FAIL: $*" >&2; exit 1; }
cur=$(cat "$SCRIPT_DIR/VERSION" 2>/dev/null || echo "0")
say "当前版本 $cur，正在检查更新……"
api=$(curl -fsSL -m 30 "https://api.github.com/repos/$REPO/releases/latest") || fail "检查更新失败，请检查网络"
tag=$(printf '%s' "$api" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
[ -n "$tag" ] || fail "没有找到发布版本"
if [ "$tag" = "$cur" ]; then say "已是最新版本 $cur"; exit 0; fi
say "发现新版本 $tag，正在下载……"
url="https://github.com/$REPO/releases/download/$tag/clash-for-merlin-lin.tar.gz"
curl -fsSL -m 120 -o "$TMP/pkg.tar.gz" "$url" || fail "下载更新包失败"
tar xzf "$TMP/pkg.tar.gz" -C "$TMP" || fail "更新包解压失败"
src=$(find "$TMP" -type d -name router | head -1)
[ -n "$src" ] || fail "更新包结构不正确"
web=$(dirname "$src")/web
# 覆盖程序文件（配置 config/ 和内核 binaries/ 不动）
for f in "$src"/*.sh "$src"/VERSION; do
    [ -f "$f" ] && cp "$f" "$SCRIPT_DIR/" || true
done
chmod +x "$SCRIPT_DIR"/*.sh 2>/dev/null
if [ -f "$web/clashUI.asp" ]; then
    cp "$web/clashUI.asp" "$SCRIPT_DIR/clashUI.asp"
    cp "$web/clashUI.asp" /www/user/user1.asp 2>/dev/null || true
fi
say "已更新到 $tag，正在重启服务……"
sh "$SCRIPT_DIR/service.sh" restart clash
say "更新完成 $tag"
