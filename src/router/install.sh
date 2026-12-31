#!/bin/sh
# Independent storage-aware installer. Does not invoke or edit legacy scripts.
SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
. "$SCRIPT_DIR/lib.sh"
if [ -f "$SCRIPT_DIR/../web/clashUI.asp" ]; then
    SOURCE=$(physical_dir "$SCRIPT_DIR/../..") || exit 1
else
    SOURCE=$(physical_dir "$SCRIPT_DIR/..") || exit 1
fi
REQUEST_MODE= TARGET= BINARY= IMPORT_CONFIG= CHECK=no YES=no DASHBOARD=yes PROFILE_SET=no INTENT=keep CHOOSE_LOCATION=no

usage() {
    cat <<'EOF'
用法：sh src/router/install.sh [选项]（安装包内也可用 sh install.sh）
  --mode entware|usb|jffs|auto  安装位置；省略则交互选择
  --target MOUNTPOINT          USB 分区挂载点（不是任意安装子目录）
  --binary FILE.gz            指定唯一内核压缩包；否则按架构检测
  --source DIRECTORY          源码根目录或解压后的安装包根目录
  --config FILE               首次安装导入配置，不覆盖已有配置
  --dashboard / --no-dashboard 安装/省略独立 Dashboard
  --start / --no-start         安装后启用/停用；默认保留既有意图，首次启用
  --check                     只检测并展示计划，不创建文件、不注册钩子
  --yes                       无交互确认（仍必须指定模式）
  --help                      显示帮助
EOF
}
while [ "$#" -gt 0 ]; do
    case "$1" in
        --mode|--target|--binary|--source|--config)
            [ "$#" -ge 2 ] || { usage; exit 1; }
            case "$1" in
                --mode) REQUEST_MODE=$2 ;; --target) TARGET=$2 ;; --binary) BINARY=$2 ;;
                --source) SOURCE=$(physical_dir "$2") || exit 1 ;;
                --config) IMPORT_CONFIG=$2 ;;
            esac; shift 2 ;;
        --check) CHECK=yes; shift ;; --yes) YES=yes; shift ;;
        --no-dashboard) DASHBOARD=no; PROFILE_SET=yes; shift ;;
        --dashboard) DASHBOARD=yes; PROFILE_SET=yes; shift ;;
        --start) INTENT=yes; shift ;; --no-start) INTENT=no; shift ;;
        --help|-h) usage; exit 0 ;;
        *) fail "未知参数：$1"; usage; exit 1 ;;
    esac
done
# Both the source checkout and the distribution ZIP are valid payload roots.
if [ -f "$SOURCE/src/web/clashUI.asp" ]; then
    UI_SOURCE="$SOURCE/src/web/clashUI.asp"
    DASHBOARD_SOURCE="$SOURCE/assets/dashboard"
    BINARY_DIR="$SOURCE/kernels/mihomo"
else
    UI_SOURCE="$SOURCE/clashUI.asp"
    DASHBOARD_SOURCE="$SOURCE/dashboard"
    BINARY_DIR="$SOURCE/binaries"
fi
case "$REQUEST_MODE" in ''|auto|entware|usb|jffs) ;; *) fail "未知安装模式"; exit 1 ;; esac
[ -z "$TARGET" ] || [ "$REQUEST_MODE" = usb ] || { fail "--target 仅用于显式 USB 模式"; exit 1; }

for command in awk sed grep sha256sum gzip df du wc find sort cp mv chmod mkdir nvram curl pidof mount umount cru tr sync; do
    has_command "$command" || { fail "缺少命令：$command"; exit 1; }
done
has_command od || has_command openssl || { fail "需要 od 或 openssl 生成安装标记"; exit 1; }
has_command mkfifo || has_command mknod || { fail "需要 mkfifo 或 mknod 创建日志管道"; exit 1; }
[ -d "${MERLIN_ROOT}/jffs" ] && [ -w "${MERLIN_ROOT}/jffs" ] || { fail "JFFS 未挂载或不可写"; exit 1; }
nvram get rc_support | grep -q am_addons || { fail "固件不支持 Addons API"; exit 1; }
load_helper || exit 1

plain_parents() {
    local path="$1"
    while [ "$path" != / ]; do
        [ ! -L "$path" ] || { fail "目标路径包含软链接：$path"; return 1; }
        [ ! -e "$path" ] || [ -d "$path" ] || return 1
        path=${path%/*}; [ -n "$path" ] || path=/
    done
}
[ ! -e "$CONTROL_DIR/.storage-purge" ] || { fail "存在未完成清理，请先重试新版卸载器 --purge --yes"; exit 1; }
case "$(cat "$CONTROL_DIR/storage-uninstalled" 2>/dev/null)" in
    detaching|purge-pending) fail "卸载尚未完成，请先重试新版卸载器"; exit 1 ;;
esac

EXISTING=no OLD_UUID= OLD_PROGRAM_REL= OLD_DATA_REL=
if [ -e "$RECORD" ] || [ -L "$RECORD" ]; then
    REQUEST_DASHBOARD=$DASHBOARD
    read_record || { fail "已有安装记录无效，拒绝覆盖"; exit 1; }
    [ "$PROFILE_SET" = no ] || DASHBOARD=$REQUEST_DASHBOARD
    ORIGINAL_RECORD_HASH=$(sha "$RECORD")
    EXISTING=yes OLD_UUID=$UUID
    OLD_PROGRAM_REL=$PROGRAM_REL OLD_DATA_REL=$DATA_REL
    [ -n "$REQUEST_MODE" ] || REQUEST_MODE=$MODE
    [ "$REQUEST_MODE" != auto ] || REQUEST_MODE=$MODE
    [ "$REQUEST_MODE" = "$MODE" ] || { fail "本入口暂不执行跨模式迁移，请保留原安装模式"; exit 1; }
    resolve_storage || { fail "原存储不可用，拒绝以新安装覆盖"; exit 1; }
else
    # Never leave both legacy and new service owners registered.
    for hook in services-start service-start service-event; do
        path="${MERLIN_ROOT}/jffs/scripts/$hook"
        if [ -f "$path" ] && [ -n "$(project_hook_lines "$path" owned)" ]; then
            fail "检测到旧安装钩子；请先运行本安装包的 sh uninstall.sh --check，再运行 sh uninstall.sh（确认后删除旧安装，先自行备份配置），然后重新安装"; exit 1
        fi
    done
    [ ! -e "$CONTROL_DIR/.webui_page" ] || { fail "检测到旧页面记录；先运行本安装包的 sh uninstall.sh，再重新安装"; exit 1; }
    [ -z "$(am_settings_get clash_config_path)" ] || { fail "检测到旧配置设置；先运行本安装包的 sh uninstall.sh（确认后删除旧安装，先自行备份配置），再重新安装"; exit 1; }
    if cru l | grep -q 'ClashStorageWatch'; then fail "已有同名巡检任务，拒绝覆盖"; exit 1; fi
fi

RECOMMEND=jffs ENTWARE_AVAILABLE=no USB_CANDIDATES= USB_COUNT=0
if entware_root 2>/dev/null; then
    ENTWARE_AVAILABLE=yes
    RECOMMEND=entware
fi
while read -r device point filesystem options extra; do
    case "$device:$filesystem" in /dev/*:ext2|/dev/*:ext3|/dev/*:ext4) ;; *) continue ;; esac
    safe_path "$point" || continue
    case ",$options," in *,ro,*|*,noexec,*) continue ;; esac
    inspect_mount "$point" >/dev/null 2>&1 || continue
    USB_CANDIDATES="${USB_CANDIDATES}${point}
"
    USB_COUNT=$((USB_COUNT+1))
done < "$MOUNTS"
if [ "$RECOMMEND" = jffs ] && [ "$USB_COUNT" -gt 0 ]; then RECOMMEND=usb; fi
say ""
title "========== Clash for Merlin 安装 =========="
if [ -z "$REQUEST_MODE" ]; then
    [ -t 0 ] || { fail "非交互调用必须指定 --mode"; exit 1; }
    CHOOSE_LOCATION=yes
    say ""
    section "第 1 步 / 3：选择安装位置"
    say "请选择程序和数据的存放位置。"
    say ""
    if [ "$ENTWARE_AVAILABLE" = yes ]; then
        success "  1. 使用已有 Entware（推荐）"
        say "     ${OPT_ROOT}（可用 $(display_size "$(free_kb "$OPT_ROOT")")）"
        say "     内核和数据放在 Entware 目录，运行时需要磁盘保持连接。"
    else
        warn "  1. 使用已有 Entware（不可选：未检测到可用的 Entware）"
    fi
    say ""
    if [ "$USB_COUNT" -gt 0 ]; then
        if [ "$RECOMMEND" = usb ]; then success "  2. 使用 USB 磁盘（推荐）"
        else say "  2. 使用 USB 磁盘"; fi
        say "     可用分区：$USB_COUNT 个；程序和数据单独存放，不依赖 Entware。"
        say "     运行时需要磁盘保持连接。"
    else
        warn "  2. 使用 USB 磁盘（不可选：未检测到可用的 ext2/3/4 分区）"
    fi
    say ""
    if [ "$RECOMMEND" = jffs ]; then success "  3. 使用路由器内部存储（JFFS + 内存，推荐）"
    else say "  3. 使用路由器内部存储（JFFS + 内存）"; fi
    say "     ${MERLIN_ROOT}/jffs（可用 $(display_size "$(free_kb "${MERLIN_ROOT}/jffs")")）"
    say "     不需要 USB；压缩内核保存在 JFFS，每次开机解压到内存运行。"
    say ""
    say "  4. 取消安装，退出脚本"
    say ""
    case "$RECOMMEND" in entware) DEFAULT_CHOICE=1 ;; usb) DEFAULT_CHOICE=2 ;; jffs) DEFAULT_CHOICE=3 ;; esac
    while :; do
        console_text '1;36' "请输入编号 1-4 [回车选择 ${DEFAULT_CHOICE}]："
        IFS= read -r choice || { say "已取消安装，未修改文件。"; exit 1; }
        case "${choice:-$DEFAULT_CHOICE}" in
            1)
                [ "$ENTWARE_AVAILABLE" = yes ] || { warn "Entware 当前不可用，请选择其他编号。"; continue; }
                REQUEST_MODE=entware; break ;;
            2)
                [ "$USB_COUNT" -gt 0 ] || { warn "没有可用 USB 分区，请选择其他编号。"; continue; }
                REQUEST_MODE=usb; break ;;
            3) REQUEST_MODE=jffs; break ;;
            4) say "已取消安装，未修改文件。"; exit 1 ;;
            *) warn "请输入 1、2、3 或 4。" ;;
        esac
    done
fi
[ "$REQUEST_MODE" != auto ] || REQUEST_MODE=$RECOMMEND
MODE=$REQUEST_MODE
case "$MODE" in
    entware)
        entware_root || { fail "Entware 当前不可用"; exit 1; }
        VOLUME=$MOUNT_POINT
        PROGRAM_REL="${OPT_ROOT#"$VOLUME"/}/lib/clash_for_merlin"
        DATA_REL="${OPT_ROOT#"$VOLUME"/}/var/lib/clash_for_merlin"
        if [ "$OPT_ROOT" = "$VOLUME" ]; then PROGRAM_REL=lib/clash_for_merlin; DATA_REL=var/lib/clash_for_merlin; fi ;;
    usb)
        if [ -z "$TARGET" ]; then
            if [ "$EXISTING" = yes ]; then TARGET=$VOLUME
            elif [ -t 0 ]; then
                [ "$USB_COUNT" -gt 0 ] || { fail "没有可用 USB 分区"; exit 1; }
                if [ "$USB_COUNT" -eq 1 ]; then
                    TARGET=$(printf '%s' "$USB_CANDIDATES" | sed -n '1p')
                else
                    say ""
                    section "请选择 USB 分区："
                    index=0
                    while IFS= read -r point; do
                        [ -n "$point" ] || continue
                        index=$((index+1))
                        say "  $index. ${point}（可用 $(display_size "$(free_kb "$point")")）"
                    done <<EOF
$USB_CANDIDATES
EOF
                    say "  0. 取消安装"
                    while :; do
                        console_text '1;36' '请输入分区编号 [0 取消]：'
                        IFS= read -r choice || choice=0
                        case "$choice" in ''|0) say "已取消安装，未修改文件。"; exit 1 ;; esac
                        if number "$choice" && [ "$choice" -ge 1 ] && [ "$choice" -le "$USB_COUNT" ]; then
                            TARGET=$(printf '%s' "$USB_CANDIDATES" | sed -n "${choice}p")
                            break
                        fi
                        warn "请输入列表中的分区编号，或输入 0 取消。"
                    done
                fi
            else fail "USB 模式请显式指定 --target（不自动选择第一块磁盘）"; exit 1; fi
        fi
        TARGET=$(physical_dir "$TARGET") || { fail "目标挂载点不存在"; exit 1; }
        inspect_mount "$TARGET" || exit 1
        [ "$TARGET" = "$MOUNT_POINT" ] || { fail "--target 必须是分区挂载点"; exit 1; }
        VOLUME=$MOUNT_POINT PROGRAM_REL=clash_for_merlin/program DATA_REL=clash_for_merlin/data ;;
    jffs)
        VOLUME="${MERLIN_ROOT}/jffs" UUID=internal
        PROGRAM_REL=addons/clash_for_merlin/program DATA_REL=addons/clash_for_merlin/data ;;
    *) fail "未知安装模式：$MODE"; exit 1 ;;
esac
if [ "$MODE" != jffs ]; then
    [ "$(volume_for_uuid "$UUID")" = "$VOLUME" ] || { fail "目标存储身份存在歧义"; exit 1; }
fi
if [ "$EXISTING" = yes ]; then
    [ "$UUID:$PROGRAM_REL:$DATA_REL" = "$OLD_UUID:$OLD_PROGRAM_REL:$OLD_DATA_REL" ] || {
        fail "目标与原安装不一致；不隐式迁移"; exit 1;
    }
fi
PROGRAM_BASE="$VOLUME/$PROGRAM_REL" DATA_DIR="$VOLUME/$DATA_REL"
safe_path "$PROGRAM_BASE" && safe_path "$DATA_DIR" && safe_path "$CONTROL_DIR" || { fail "目标路径含不支持的字符"; exit 1; }

plain_parents "$PROGRAM_BASE" && plain_parents "$DATA_DIR" &&
    plain_parents "$CONTROL_DIR/config" && plain_parents "$MANAGER_DIR" || exit 1
[ ! -L "$CONFIG_FILE" ] && [ ! -L "$CONTROL_DIR/storage-enabled" ] || { fail "配置或状态文件不能是软链接"; exit 1; }
if [ "$EXISTING" = no ]; then
    for path in "$PROGRAM_BASE" "$DATA_DIR" "$MANAGER_DIR"; do
        [ ! -e "$path" ] || { fail "目标目录已存在，拒绝覆盖非本次安装目录：$path"; exit 1; }
    done
    INSTALL_ID=$(random_id)
    safe_token "$INSTALL_ID" || exit 1
fi
awk -v path="$PROGRAM_BASE" '
    $2==path || index($2,path "/")==1 {found=1}
    END {exit found ? 1 : 0}' "$MOUNTS" || { fail "程序目录包含挂载点，拒绝替换"; exit 1; }

ARCH=$(uname -m)
binary_matches() {
    case "$ARCH:$(basename "$1")" in
        armv5*:*-armv5-*.gz|armv6*:*-armv6-*.gz|armv7*:*-armv7-*.gz|aarch64:*-arm64-*.gz|aarch64:*-armv8-*.gz) return 0 ;;
    esac
    return 1
}
if [ -z "$BINARY" ]; then
    for candidate in "$BINARY_DIR"/*.gz; do
        [ -f "$candidate" ] && binary_matches "$candidate" || continue
        [ -z "$BINARY" ] || { fail "有多个兼容内核，请通过 --binary 明确选择"; exit 1; }
        BINARY=$candidate
    done
fi
[ -f "$BINARY" ] && binary_matches "$BINARY" || { fail "没有适用于 $ARCH 的内核压缩包"; exit 1; }
gzip -t "$BINARY" || { fail "压缩包损坏"; exit 1; }
CORE_BYTES=$(gzip -dc "$BINARY" | wc -c | tr -d ' ')
number "$CORE_BYTES" && [ "$CORE_BYTES" -gt 0 ] || exit 1
CORE_KB=$(( (CORE_BYTES+1023)/1024 ))
ARCHIVE_KB=$(du -k "$BINARY" | awk '{print $1}')
ARCHIVE_HASH=$(sha "$BINARY")
[ -f "$UI_SOURCE" ] || { fail "缺少管理页"; exit 1; }
for file in lib.sh service.sh uninstall.sh log-writer.sh test-proxy.sh import.sh update.sh VERSION; do
    [ -f "$SCRIPT_DIR/$file" ] || { fail "安装器不完整：$file"; exit 1; }
done
DASH_KB=0
if [ "$DASHBOARD" = yes ]; then
    [ -f "$DASHBOARD_SOURCE/index.html" ] || { fail "缺少 Dashboard"; exit 1; }
    DASH_LINKS=$(find_paths links "$DASHBOARD_SOURCE") || exit 1
    [ -z "$DASH_LINKS" ] || { fail "Dashboard 包不应包含软链接"; exit 1; }
    DASH_KB=$(du -sk "$DASHBOARD_SOURCE" | awk '{print $1}')
fi
# Include management/UI resources in release identity; no reliance on archive filename alone.
RELEASE=$({
    printf '%s\n%s\n' "$ARCHIVE_HASH" "$DASHBOARD"
    for file in lib.sh service.sh uninstall.sh log-writer.sh test-proxy.sh import.sh update.sh VERSION; do sha "$SCRIPT_DIR/$file"; done
    sha "$UI_SOURCE"
    if [ "$DASHBOARD" = yes ]; then
        (cd "$DASHBOARD_SOURCE" && find_paths files . | LC_ALL=C sort | while IFS= read -r file; do sha256sum "$file"; done)
    fi
} | sha256sum | awk '{print $1}')
PROGRAM_DIR=$PROGRAM_BASE
SCHEMA=2
if [ -n "$IMPORT_CONFIG" ]; then
    [ -f "$IMPORT_CONFIG" ] && [ ! -L "$IMPORT_CONFIG" ] || { fail "配置文件不存在或为软链接"; exit 1; }
    [ ! -e "$CONFIG_FILE" ] || { fail "主配置已存在，不允许安装器覆盖"; exit 1; }
fi

MANAGEMENT_KB=$(du -k "$UI_SOURCE" "$SCRIPT_DIR/lib.sh" "$SCRIPT_DIR/service.sh" "$SCRIPT_DIR/uninstall.sh" "$SCRIPT_DIR/log-writer.sh" "$SCRIPT_DIR/test-proxy.sh" "$SCRIPT_DIR/import.sh" "$SCRIPT_DIR/update.sh" "$SCRIPT_DIR/VERSION" | awk '{n+=$1} END {print n}')
NEED_JFFS=$((MANAGEMENT_KB+2048))
NEED_PROGRAM=$((CORE_KB+DASH_KB+2048))
if [ "$MODE" = jffs ]; then
    NEED_PROGRAM=$((ARCHIVE_KB+DASH_KB+2048))
    NEED_JFFS=$((NEED_JFFS+NEED_PROGRAM))
    space "${MERLIN_ROOT}/tmp" "$((CORE_KB+32768))" && memory_space "$((CORE_KB+32768))" || exit 1
else space "$VOLUME" "$NEED_PROGRAM" || exit 1; fi
space "${MERLIN_ROOT}/jffs" "$NEED_JFFS" || exit 1
if [ -n "$IMPORT_CONFIG" ]; then space "${MERLIN_ROOT}/jffs" "$((NEED_JFFS+$(du -k "$IMPORT_CONFIG" | awk '{print $1}')))" || exit 1; fi
say ""
if [ "$CHOOSE_LOCATION" = yes ]; then section "第 2 步 / 3：核对安装计划"
else section "核对安装计划"; fi
say "------------------------------------------"
case "$MODE" in
    entware) say "安装方式：使用已有 Entware"; say "存放位置：$OPT_ROOT" ;;
    usb) say "安装方式：USB 磁盘"; say "目标分区：$VOLUME" ;;
    jffs) say "安装方式：路由器内部存储（JFFS + 内存）" ;;
esac
if [ "$DASHBOARD" = yes ]; then say "管理界面：梅林管理页 + 独立 Dashboard"
else say "管理界面：仅梅林管理页（不含独立 Dashboard）"; fi
success "空间检查：安装所需空间充足"
if [ "$MODE" != jffs ]; then say "使用条件：运行时需要磁盘保持连接"
else say "使用条件：每次开机解压内核到内存运行"; fi
if [ "$EXISTING" = yes ]; then
    say "安装操作：更新程序，保留已有配置和数据"
    warn "          旧程序直接覆盖，不保留升级备份。"
else
    say "安装操作：首次安装"
fi
if [ -n "$IMPORT_CONFIG" ]; then
    say "代理配置：导入 $IMPORT_CONFIG"
elif [ -f "$CONFIG_FILE" ]; then
    say "代理配置：保留现有主配置"
else
    warn "代理配置：尚未提供配置，安装后需要上传自己的配置才能启动代理。"
fi
say ""
show_install_details() {
    say ""
    section "安装详情"
    say "  内核：$(basename "$BINARY" .gz)"
    say ""
    section "文件位置"
    say "  程序：$PROGRAM_DIR"
    say "  数据：$DATA_DIR"
    say "  管理：$MANAGER_DIR"
    say "  配置：$CONFIG_FILE"
    say ""
    section "空间预算"
    say "  JFFS：需额外预留 $(display_size "$NEED_JFFS")，可用 $(display_size "$(free_kb "${MERLIN_ROOT}/jffs")")"
    if [ "$MODE" = jffs ]; then
        say "  内存：内核展开 $(display_size "$CORE_KB")，已额外检查 32 MiB 余量"
    else
        say "  磁盘：需额外预留 $(display_size "$NEED_PROGRAM")，可用 $(display_size "$(free_kb "$VOLUME")")"
    fi
    say "  规则库、订阅缓存和服务运行仍会占用额外空间及内存。"
    say ""
}
[ "$CHECK" = no ] || { show_install_details; say "仅检查结束，未写入文件。"; exit 0; }
if [ "$YES" != yes ]; then
    [ -t 0 ] || { fail "非交互安装请使用 --yes，或先用 --check"; exit 1; }
    if [ "$CHOOSE_LOCATION" = yes ]; then section "第 3 步 / 3：确认安装"
    else section "确认安装"; fi
    confirm_action "按以上计划开始安装" show_install_details || { say "已取消安装，未修改文件。"; exit 1; }
fi
say ""
say "正在安装，请稍候……"
lock_control || exit 1
finish() {
    local result=$?
    trap - EXIT HUP INT TERM
    unlock_control
    exit "$result"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
# Recheck storage and the record before overwriting files.
if [ "$EXISTING" = yes ]; then
    [ "$(sha "$RECORD")" = "$ORIGINAL_RECORD_HASH" ] || { fail "安装记录在检测后变化，请重试"; exit 1; }
else [ ! -e "$RECORD" ] || { fail "安装记录在检测后变化，请重试"; exit 1; }; fi
if [ "$MODE" != jffs ]; then
    expected_uuid=$UUID
    inspect_mount "$VOLUME" && [ "$UUID" = "$expected_uuid" ] || exit 1
fi
if [ -n "$(core_pids)" ]; then
    [ "$EXISTING" = yes ] || { fail "另有 clash 正在运行，拒绝接管"; exit 1; }
fi
if [ "$INTENT" = keep ]; then
    if [ -f "$CONTROL_DIR/storage-enabled" ]; then INTENT=$(cat "$CONTROL_DIR/storage-enabled"); else INTENT=yes; fi
fi
case "$INTENT" in yes|no) ;; *) fail "启停意图记录无效"; exit 1 ;; esac
if [ "$EXISTING" = no ]; then
    am_webui_page=none
    am_get_webui_page "$UI_SOURCE"
    PAGE=$am_webui_page
fi
case "$PAGE" in user[0-9].asp|user[0-9][0-9].asp) ;; *) fail "无法分配管理页面"; exit 1 ;; esac
stop_core || exit 1
mkdir -p "$CONTROL_DIR/config" "$PROGRAM_DIR" "$DATA_DIR" "$MANAGER_DIR" "${MERLIN_ROOT}/www/user" || exit 1
printf '%s\n' "$INSTALL_ID" > "$PROGRAM_DIR/.installation-id" || exit 1
printf '%s\n' "$INSTALL_ID" > "$DATA_DIR/.installation-id" || exit 1
# Retain the chosen layout so an ordinary reinstall/uninstall can finish partial work.
write_record "$RECORD.new" && mv "$RECORD.new" "$RECORD" || exit 1
printf '%s\n' "$INTENT" > "$CONTROL_DIR/storage-enabled.new" &&
    mv "$CONTROL_DIR/storage-enabled.new" "$CONTROL_DIR/storage-enabled" || exit 1
for file in lib.sh service.sh uninstall.sh log-writer.sh test-proxy.sh import.sh update.sh VERSION; do cp "$SCRIPT_DIR/$file" "$MANAGER_DIR/$file" || exit 1; done
cp "$UI_SOURCE" "$MANAGER_DIR/clashUI.asp" || exit 1
chmod 755 "$MANAGER_DIR"/*.sh || exit 1

# Direct overwrite: no release directories, transaction snapshots or rollback copies.
if [ "$MODE" = jffs ]; then
    cp "$BINARY" "$PROGRAM_DIR/core.gz" || exit 1
    mkdir -p "$RUNTIME_DIR/bin" || exit 1
    VERIFY_CORE="$RUNTIME_DIR/bin/clash"
else VERIFY_CORE="$PROGRAM_DIR/clash"; fi
gzip -dc "$BINARY" > "$VERIFY_CORE" && chmod 755 "$VERIFY_CORE" || exit 1
"$VERIFY_CORE" -v > "$PROGRAM_DIR/core.version" 2>&1 || { fail "内核架构不兼容或无法执行"; exit 1; }
sha "$VERIFY_CORE" > "$PROGRAM_DIR/core.sha256" || exit 1
printf '%s\n' "$ARCHIVE_HASH" > "$PROGRAM_DIR/archive.sha256" || exit 1
printf '%s\n' "$CORE_BYTES" > "$PROGRAM_DIR/core.bytes" || exit 1
rm -rf "$PROGRAM_DIR/dashboard" || exit 1
mkdir "$PROGRAM_DIR/dashboard" || exit 1
if [ "$DASHBOARD" = yes ]; then cp -R "$DASHBOARD_SOURCE/." "$PROGRAM_DIR/dashboard/" || exit 1; fi
rm -rf "$PROGRAM_DIR/releases" || exit 1
CONFIG_ACTION='保留已有配置'
if [ -n "$IMPORT_CONFIG" ]; then
    cp "$IMPORT_CONFIG" "$CONFIG_FILE.new" && chmod 600 "$CONFIG_FILE.new" && mv "$CONFIG_FILE.new" "$CONFIG_FILE" || exit 1
    CONFIG_ACTION='已导入配置'
elif [ ! -f "$CONFIG_FILE" ]; then CONFIG_ACTION='尚未提供配置'; fi
for key in clash_external_controller clash_secret; do
    [ "$key:$EXISTING" != clash_secret:yes ] || continue
    if [ -z "$(am_settings_get "$key")" ]; then
        case "$key" in clash_external_controller) value=0.0.0.0:9090 ;; clash_secret) value= ;; esac
        am_settings_set "$key" "$value" || exit 1
    fi
done
am_settings_set clash_config_path "$CONTROL_DIR/config" || exit 1
register_hooks && restore_ui && register_watch || { fail "管理集成未完成，修正错误后重新运行相同安装命令"; exit 1; }
rm -f "$CONTROL_DIR/storage-uninstalled" || exit 1
START_RESULT=0
if [ -f "$CONFIG_FILE" ] && [ "$INTENT" = yes ]; then start_core || START_RESULT=$?
elif [ ! -f "$CONFIG_FILE" ]; then state config-required
else state stopped; fi
sync || exit 1

say ""
title "========== 安装结果 =========="
case "$(cat "$RUNTIME_DIR/state")" in
    running) success "安装完成，代理服务运行中。" ;;
    config-required) warn "安装完成，尚未提供配置，代理服务未启动。" ;;
    stopped) say "安装完成，代理服务保持停止。" ;;
    *) danger "文件已安装，但代理服务未就绪。" ;;
esac
say ""
section "安装位置与用途"
say ""
say "  程序目录：$PROGRAM_DIR"
if [ "$MODE" = jffs ]; then
    say "    保存压缩内核，开机时解压到下面的运行目录。"
else
    say "    存放并运行 mihomo 代理内核。"
fi
if [ "$DASHBOARD" = yes ]; then
    say "    独立 Dashboard 保存在此目录的 dashboard/ 子目录。"
fi
say ""
say "  数据目录：$DATA_DIR"
say "    保存规则库、订阅文件和持久缓存。"
say ""
say "  主配置：$CONFIG_FILE"
say "    保存节点、策略组、规则等代理设置（${CONFIG_ACTION}）。"
say ""
say "  管理目录：$MANAGER_DIR"
say "    保存启停、卸载脚本和梅林管理页；安装信息保存在上级项目目录。"
say ""
say "  运行目录：$RUNTIME_DIR"
if [ "$MODE" = jffs ]; then
    say "    存放解压后的运行内核、日志和临时状态，重启后重新生成。"
else
    say "    存放日志和临时状态，重启后清空。"
fi
say ""
say "  系统脚本：${MERLIN_ROOT}/jffs/scripts"
say "    在现有脚本中加入本插件的开机、磁盘和服务事件调用。"
say ""
say "  页面位置：${MERLIN_ROOT}/www/user/${PAGE}"
say "    梅林管理页面的运行副本，通过下面的后台入口访问。"
say ""
say "管理页面：路由器管理后台 Tools → Clash"
if [ ! -f "$CONFIG_FILE" ]; then
    say ""
    section "下一步：上传自己的配置，再启动代理"
    cat <<EOF
  把完整 mihomo 配置上传为 /tmp/my-config.yaml，然后执行：

  cp /tmp/my-config.yaml ${CONFIG_FILE}
  chmod 600 ${CONFIG_FILE}
  sh ${MANAGER_DIR}/service.sh check && sh ${MANAGER_DIR}/service.sh start
EOF
elif [ "$START_RESULT" -ne 0 ]; then
    say ""
    section "下一步：检查配置和日志，再重试启动"
    cat <<EOF
  sh ${MANAGER_DIR}/service.sh check
  cat ${RUNTIME_DIR}/config-check.log
  tail -n 80 ${RUNTIME_DIR}/clash.log
  sh ${MANAGER_DIR}/service.sh start
EOF
elif [ "$INTENT" = no ]; then
    say ""
    say "需要启动时执行："
    say "  sh ${MANAGER_DIR}/service.sh start"
else
    say "在管理页查看服务、修改代理设置；首次使用请设置自己的 API 密钥。"
    if [ "$DASHBOARD" = yes ] && load_connection; then
        say "独立 Dashboard：http://路由器IP:${PORT}/ui/"
    fi
fi
say ""
say "安装成功后，可删除上传的 ZIP 和解压暂存目录；主配置不在暂存目录中。"
say "日常管理与卸载说明：安装包内 docs/installation.md"
exit "$START_RESULT"
