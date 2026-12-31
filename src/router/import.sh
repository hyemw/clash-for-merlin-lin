#!/bin/sh
# clash-for-merlin-lin: subscription / YAML import
# Usage: import.sh url <https://...> | import.sh file <path.yaml> | import.sh chunks
# Env overrides (for local tests): CONFIG_FILE, RESTART_CMD, API_URL, NO_RESTART=1
set -u

CONFIG_FILE=${CONFIG_FILE:-/jffs/addons/clash_for_merlin/configs/config.yaml}
API_URL=${API_URL:-http://127.0.0.1:9090}
TMP_YAML=/tmp/clash_import.$$.yaml
MERGED=/tmp/clash_merged.$$.yaml
trap 'rm -f "$TMP_YAML" "$MERGED"' EXIT

fail() { echo "IMPORT_FAIL: $*" >&2; exit 1; }

fetch_url() {
    url=$1
    case "$url" in http://*|https://*) ;; *) fail "链接必须以 http:// 或 https:// 开头";; esac
    if type curl >/dev/null 2>&1; then
        curl -fsSL --max-time 30 -A "clash.meta" -o "$TMP_YAML" "$url" || fail "下载订阅失败，请检查链接"
    else
        wget -q -T 30 -O "$TMP_YAML" "$url" || fail "下载订阅失败，请检查链接"
    fi
}

# Reassemble base64 chunks stored by the web UI in custom_settings
# (clash_yaml_chunks=N, clash_yaml_0..N-1). Requires am_settings_get on router.
assemble_chunks() {
    [ -f /usr/sbin/helper.sh ] && . /usr/sbin/helper.sh
    type am_settings_get >/dev/null 2>&1 || fail "当前环境不支持分片导入"
    n=""; i=0
    while [ $i -lt 10 ]; do
        n=$(am_settings_get clash_yaml_chunks)
        [ -n "$n" ] && [ "$n" -gt 0 ] 2>/dev/null && break
        i=$((i+1)); sleep 1
    done
    [ -n "$n" ] && [ "$n" -gt 0 ] 2>/dev/null || fail "没有收到 YAML 内容"
    : > /tmp/clash_chunks.$$.b64
    i=0
    while [ "$i" -lt "$n" ]; do
        am_settings_get "clash_yaml_$i" >> /tmp/clash_chunks.$$.b64
        i=$((i+1))
    done
    openssl base64 -d -A -in /tmp/clash_chunks.$$.b64 -out "$TMP_YAML" || fail "YAML 解码失败"
    rm -f /tmp/clash_chunks.$$.b64
}

validate_yaml() {
    [ -s "$TMP_YAML" ] || fail "内容为空"
    grep -Eq '^(proxies|proxy-providers):' "$TMP_YAML" || \
        fail "不是有效的 Clash 配置：缺少 proxies 或 proxy-providers"
}

# Merge: keep user config body, force router-safe header fields.
merge_config() {
    {
        echo "external-controller: 0.0.0.0:9090"
        echo "secret: \"\""
        echo "mixed-port: 7890"
        echo "allow-lan: true"
        echo "external-ui: ui"
        echo "external-ui-name: zashboard"
        echo "external-ui-url: https://github.com/Zephyruso/zashboard/releases/latest/download/dist-no-fonts.zip"
        # Drop conflicting top-level keys from the imported config
        awk '
            /^(external-controller|secret|mixed-port|allow-lan|external-ui|external-ui-name|external-ui-url|port|socks-port):/ {skip=1; next}
            /^[^ \t]/ {skip=0}
            !skip {print}
        ' "$TMP_YAML"
    } > "$MERGED"
    grep -Eq '^(proxies|proxy-providers):' "$MERGED" || fail "合并后配置无效"
}

install_config() {
    mkdir -p "$(dirname "$CONFIG_FILE")"
    [ -f "$CONFIG_FILE" ] && cp "$CONFIG_FILE" "$CONFIG_FILE.bak.$(date +%Y%m%d%H%M%S)"
    cp "$MERGED" "$CONFIG_FILE" || fail "写入配置失败"
}

restart_service() {
    [ "${NO_RESTART:-0}" = "1" ] && return 0
    if [ -n "${RESTART_CMD:-}" ]; then sh -c "$RESTART_CMD"; return $?; fi
    # Router default: service.sh next to this script, else legacy path
    dir=$(dirname "$0")
    if [ -f "$dir/service.sh" ]; then sh "$dir/service.sh" restart clash
    elif [ -f /jffs/addons/clash_for_merlin/clash_service.sh ]; then
        sh /jffs/addons/clash_for_merlin/clash_service.sh restart clash
    fi
}

# After restart, point each select group at its first real node (not DIRECT/REJECT).
select_first_nodes() {
    [ "${NO_RESTART:-0}" = "1" ] && return 0
    command -v curl >/dev/null 2>&1 || return 0
    i=0
    while [ "$i" -lt 15 ]; do
        curl -fsS --max-time 2 "$API_URL/version" >/dev/null 2>&1 && break
        i=$((i+1)); sleep 1
    done
    # Extract "group<TAB>first-node" pairs with awk over the JSON (best effort).
    curl -fsS --max-time 5 "$API_URL/proxies" 2>/dev/null | \
    tr ',' '\n' | grep -E '"(name|type|now)"' > /tmp/clash_proxies.$$.txt || return 0
    rm -f /tmp/clash_proxies.$$.txt
    # Full selection is done by the web UI JS (proper JSON parsing);
    # shell side only verifies the API is up. Never block import on this.
    return 0
}

case "${1:-}" in
    url)    [ -n "${2:-}" ] || fail "缺少订阅链接"; fetch_url "$2" ;;
    file)   [ -f "${2:-}" ] || fail "文件不存在"; cp "$2" "$TMP_YAML" ;;
    chunks) assemble_chunks ;;
    *) echo "用法: $0 url <链接> | file <yaml> | chunks" >&2; exit 2 ;;
esac

validate_yaml
merge_config
install_config
restart_service
select_first_nodes
echo "IMPORT_OK"
