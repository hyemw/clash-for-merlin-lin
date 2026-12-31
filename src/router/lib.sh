#!/bin/sh
# Shared by the NEW installer only. MERLIN_ROOT is an isolated-test prefix.
STORAGE_API=1
CONTROL_DIR="${MERLIN_ROOT}/jffs/addons/clash_for_merlin"
MANAGER_DIR="$CONTROL_DIR/storage-manager"
RECORD="$CONTROL_DIR/storage-install.conf"
CONFIG_FILE="$CONTROL_DIR/config/config.yaml"
RUNTIME_DIR="${MERLIN_ROOT}/tmp/clash_for_merlin-storage"
MOUNTS="${MERLIN_ROOT}/proc/mounts"
HELPER="${MERLIN_ROOT}/usr/sbin/helper.sh"

# Merlin's minimal BusyBox may omit command, sha256sum, od and mkfifo.
has_command() { type "$1" >/dev/null 2>&1; }
if ! has_command sha256sum && has_command openssl; then
    sha256sum() {
        local output hash name='-'
        [ "$#" -le 1 ] || return 1
        [ "$#" -eq 0 ] || name=$1
        output=$(openssl dgst -sha256 "$@") || return 1
        hash=${output##* }
        [ "${#hash}" -eq 64 ] || return 1
        case "$hash" in *[!0-9a-fA-F]*) return 1 ;; esac
        printf '%s  %s\n' "$hash" "$name"
    }
fi
random_id() {
    if has_command od; then od -An -N16 -tx1 /dev/urandom | tr -d ' \n'
    else openssl rand -hex 16; fi
}
make_fifo() {
    if has_command mkfifo; then mkfifo "$1"
    else mknod "$1" p; fi
}
find_paths() {
    local kind="$1" paths path
    paths=$(find "$2" -print) || return 1
    printf '%s\n' "$paths" | while IFS= read -r path; do
        case "$kind" in
            links) if [ -L "$path" ]; then printf '%s\n' "$path"; fi ;;
            files) if [ -f "$path" ] && [ ! -L "$path" ]; then printf '%s\n' "$path"; fi ;;
            *) return 1 ;;
        esac
    done
}

say() { printf '%s\n' "$*"; }
# Check the actual output stream on every call, including stderr redirections.
# Message text is always literal: never interpret user paths/config as escapes.
console_text() {
    local style="$1"
    shift
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ -n "${TERM:-}" ] && [ "$TERM" != dumb ]; then
        printf '\033[%sm%s\033[0m' "$style" "$*"
    else
        printf '%s' "$*"
    fi
}
console_line() {
    local style="$1"
    shift
    console_text "$style" "$*"
    printf '\n'
}
title() { console_line '1;36' "$*"; }
section() { console_line 1 "$*"; }
success() { console_line 32 "$*"; }
warn() { console_line 33 "$*"; }
danger() { console_line 31 "$*"; }
fail() { danger "错误：$*" >&2; return 1; }
display_size() {
    awk -v kb="$1" 'BEGIN {
        if (kb !~ /^[0-9]+$/) printf "未知"
        else if (kb>=1048576) printf "%.1f GiB", kb/1048576
        else if (kb>=1024) printf "%.1f MiB", kb/1024
        else printf "%d KiB", kb
    }'
}
confirm_action() {
    local answer details="${2:-}" action_style="${3:-1}"
    console_line "$action_style" "  1. $1"
    say "  2. 取消，退出脚本（默认）"
    [ -z "$details" ] || say "  3. 查看文件位置和空间明细"
    while :; do
        console_text '1;36' '请输入编号 [默认 2]：'
        IFS= read -r answer || return 1
        case "$answer" in
            1) return 0 ;;
            ''|2) return 1 ;;
            3)
                if [ -n "$details" ]; then
                    "$details"
                    console_line "$action_style" "  1. $1"
                    say "  2. 取消，退出脚本（默认）"
                    say "  3. 再次查看详情"
                else warn "请输入 1 或 2；直接回车取消。"; fi ;;
            *)
                if [ -n "$details" ]; then warn "请输入 1、2 或 3；直接回车取消。"
                else warn "请输入 1 或 2；直接回车取消。"; fi ;;
        esac
    done
}
safe_token() { case "$1" in ''|*[!a-zA-Z0-9_.-]*) return 1 ;; esac; }
safe_path() {
    case "$1" in /*) ;; *) return 1 ;; esac
    case "$1" in *[!a-zA-Z0-9_./-]*|*/../*|*/..|*/./*|*//*|*/) return 1 ;; esac
}
physical_dir() { (CDPATH= cd -P -- "$1" 2>/dev/null && pwd -P); }
sha() { sha256sum "$1" | awk '{print $1}'; }
number() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; }
free_kb() { df -Pk "$1" | awk 'END {print $4}'; }
space() {
    local available
    available=$(free_kb "$1")
    number "$available" && [ "$available" -ge "$2" ] || {
        fail "$1 空间不足：需额外预留 $(display_size "$2")，可用 $(display_size "$available")。请释放空间或选择其他安装位置。"; return 1;
    }
}
memory_space() {
    local available
    available=$(awk '/^MemAvailable:/ {a=$2} /^MemFree:/ {f=$2} END {print a ? a : f}' "${MERLIN_ROOT}/proc/meminfo")
    number "$available" && [ "$available" -ge "$1" ] || {
        fail "可用内存不足：需要至少 $(display_size "$1")（含 32 MiB 余量），可用 $(display_size "$available")。"; return 1;
    }
}

# /proc/mounts escapes are intentionally rejected, not evaluated as shell text.
# Initial support: ASCII paths without spaces, ext2/3/4, real /dev partitions.
mount_for() {
    awk -v path="$1" '
        $1 ~ /^\/dev\// && ($2==path || index(path,$2 "/")==1) && length($2)>n {
            n=length($2); row=$1 "|" $2 "|" $3 "|" $4
        } END {if(n) print row; else exit 1}' "$MOUNTS"
}
uuid_for() {
    local value
    value=$(blkid -s UUID -o value "$1" 2>/dev/null)
    if ! safe_token "$value"; then
        value=$(blkid "$1" 2>/dev/null | sed -n 's/.* UUID="\([^"]*\)".*/\1/p')
    fi
    safe_token "$value" || return 1
    printf '%s\n' "$value"
}
volume_for_uuid() {
    local device point filesystem options extra value found=''
    while read -r device point filesystem options extra; do
        case "$device:$filesystem" in /dev/*:ext2|/dev/*:ext3|/dev/*:ext4) ;; *) continue ;; esac
        safe_path "$point" || continue
        value=$(uuid_for "$device") || continue
        [ "$value" = "$1" ] || continue
        [ -z "$found" ] || { fail "分区 UUID 重复或重复挂载，拒绝自动选择"; return 1; }
        found=$point
    done < "$MOUNTS"
    [ -n "$found" ] || return 1
    printf '%s\n' "$found"
}
inspect_mount() {
    local info options rest detected_uuid
    has_command blkid || { fail "外部存储模式需要固件提供 blkid 以验证 UUID"; return 1; }
    info=$(mount_for "$1") || { fail "目标不是已挂载的磁盘分区：$1"; return 1; }
    DEVICE=${info%%|*}; rest=${info#*|}
    MOUNT_POINT=${rest%%|*}; rest=${rest#*|}
    FS_TYPE=${rest%%|*}; options=${rest#*|}
    safe_path "$MOUNT_POINT" || { fail "暂不支持包含空格或特殊字符的挂载路径"; return 1; }
    case "$FS_TYPE" in ext2|ext3|ext4) ;; *) fail "暂不支持文件系统 $FS_TYPE"; return 1 ;; esac
    case ",$options," in *,ro,*|*,noexec,*) fail "分区只读或禁止执行：$MOUNT_POINT"; return 1 ;; esac
    [ -d "$MOUNT_POINT" ] && [ -w "$MOUNT_POINT" ] || return 1
    detected_uuid=$(uuid_for "$DEVICE") || { fail "无法读取分区 UUID：$DEVICE"; return 1; }
    UUID=$detected_uuid
}
entware_root() {
    local root
    root=$(physical_dir "${MERLIN_ROOT}/opt") || return 1
    safe_path "$root" || return 1
    [ -x "$root/bin/opkg" ] && [ -f "$root/etc/opkg.conf" ] || return 1
    inspect_mount "$root" || return 1
    "$root/bin/opkg" --version >/dev/null 2>&1 || return 1
    OPT_ROOT=$root
}

# The record is data, never sourced/eval'ed. Unknown/duplicate fields are errors.
read_record() {
    [ -f "$RECORD" ] && [ ! -L "$RECORD" ] || return 1
    local key value seen='|' line
    SCHEMA= MODE= UUID= PROGRAM_REL= DATA_REL= RELEASE= INSTALL_ID= DASHBOARD= PAGE=
    while IFS= read -r line || [ -n "$line" ]; do
        key=${line%%=*}; value=${line#*=}
        [ "$line" != "$key" ] || return 1
        case "$seen" in *"|$key|"*) return 1 ;; esac
        seen="$seen$key|"
        case "$key" in
            schema) SCHEMA=$value ;; mode) MODE=$value ;; uuid) UUID=$value ;;
            program_rel) PROGRAM_REL=$value ;; data_rel) DATA_REL=$value ;;
            release) RELEASE=$value ;; install_id) INSTALL_ID=$value ;;
            dashboard) DASHBOARD=$value ;; page) PAGE=$value ;;
            *) fail "未知安装记录字段：$key"; return 1 ;;
        esac
    done < "$RECORD"
    case "$SCHEMA" in 1|2) ;; *) return 1 ;; esac
    case "$MODE" in entware|usb|jffs) ;; *) return 1 ;; esac
    safe_token "$INSTALL_ID" && safe_token "$RELEASE" || return 1
    [ "${#RELEASE}" -eq 64 ] || return 1
    case "$PAGE" in user[0-9].asp|user[0-9][0-9].asp) ;; *) return 1 ;; esac
    case "$DASHBOARD" in yes|no) ;; *) return 1 ;; esac
    # Relative paths must remain below the selected volume, never its root.
    case "$PROGRAM_REL:$DATA_REL" in /*|*:/*) return 1 ;; esac
    safe_path "/$PROGRAM_REL" && safe_path "/$DATA_REL" || return 1
    if [ "$MODE" = jffs ]; then [ "$UUID" = internal ] || return 1
    else safe_token "$UUID" || return 1; fi
}
write_record() {
    local target="$1"
    (umask 077; {
        printf 'schema=2\nmode=%s\nuuid=%s\nprogram_rel=%s\ndata_rel=%s\n' "$MODE" "$UUID" "$PROGRAM_REL" "$DATA_REL"
        printf 'release=%s\ninstall_id=%s\ndashboard=%s\npage=%s\n' "$RELEASE" "$INSTALL_ID" "$DASHBOARD" "$PAGE"
    } > "$target")
}

# Locate by UUID on every use. /opt must still resolve to this volume in Entware mode.
resolve_storage() {
    local device mountpoint filesystem options extra found='' candidate
    if [ "$MODE" = jffs ]; then
        VOLUME="${MERLIN_ROOT}/jffs"
    else
        found=$(volume_for_uuid "$UUID") || { fail "等待目标存储或 UUID 存在歧义：$UUID"; return 1; }
        [ -n "$found" ] || { fail "等待目标存储：$UUID"; return 1; }
        VOLUME=$found
        candidate=$UUID
        if ! inspect_mount "$VOLUME" || [ "$UUID" != "$candidate" ]; then UUID=$candidate; return 1; fi
        if [ "$MODE" = entware ]; then
            candidate=$(physical_dir "${MERLIN_ROOT}/opt") || return 1
            [ "$candidate/lib/clash_for_merlin" = "$VOLUME/$PROGRAM_REL" ] || {
                fail "/opt 尚未就绪或已指向其他安装"; return 1;
            }
            [ -x "$candidate/bin/opkg" ] || return 1
        fi
    fi
    PROGRAM_BASE="$VOLUME/$PROGRAM_REL"
    DATA_DIR="$VOLUME/$DATA_REL"
    # Existing parents must not redirect writes to another disk.
    [ "$(physical_dir "$PROGRAM_BASE")" = "$PROGRAM_BASE" ] &&
        [ "$(physical_dir "$DATA_DIR")" = "$DATA_DIR" ] || return 1
    [ "$(cat "$PROGRAM_BASE/.installation-id" 2>/dev/null)" = "$INSTALL_ID" ] &&
        [ "$(cat "$DATA_DIR/.installation-id" 2>/dev/null)" = "$INSTALL_ID" ] || {
            fail "存储上的安装标记不匹配"; return 1;
        }
    PROGRAM_DIR=$PROGRAM_BASE
    # Read the previous layout for service/uninstall and automatic in-place upgrades.
    [ "$SCHEMA" != 1 ] || PROGRAM_DIR="$PROGRAM_BASE/releases/$RELEASE"
    [ "$(physical_dir "$PROGRAM_DIR")" = "$PROGRAM_DIR" ] &&
        [ "$(cat "$PROGRAM_DIR/.installation-id" 2>/dev/null)" = "$INSTALL_ID" ] || return 1
    CORE_BIN="$PROGRAM_DIR/clash"
    [ "$MODE" != jffs ] || CORE_BIN="$RUNTIME_DIR/bin/clash"
}

lock_control() {
    mkdir -p "$RUNTIME_DIR" || return 1
    # Do not remove someone else's lock based solely on a stale/reused PID.
    mkdir "$RUNTIME_DIR/control.lock" 2>/dev/null || { fail "另一项操作正在运行；异常中断后请核查 control.lock"; return 1; }
    printf '%s\n' "$$" > "$RUNTIME_DIR/control.lock/owner"
}
unlock_control() {
    if [ "$(cat "$RUNTIME_DIR/control.lock/owner" 2>/dev/null)" = "$$" ]; then
        rm -f "$RUNTIME_DIR/control.lock/owner"
        rmdir "$RUNTIME_DIR/control.lock" 2>/dev/null
    fi
}
state() {
    mkdir -p "$RUNTIME_DIR" || return 1
    printf '%s\n' "$*" > "$RUNTIME_DIR/state.new.$$" && mv -f "$RUNTIME_DIR/state.new.$$" "$RUNTIME_DIR/state"
}
load_helper() {
    . "$HELPER" || return 1
    if ! has_command am_settings_unset; then
        # Older helpers expose get/set only. Preserve all other addons' settings.
        am_settings_unset() {
            local key="$1" path="$_am_settings_path" temporary
            case "$key" in clash_external_controller|clash_secret|clash_config_path|clash_version) ;; *) return 1 ;; esac
            [ -e "$path" ] || return 0
            [ -f "$path" ] && [ ! -L "$path" ] || return 1
            temporary="$path.clash-unset.$$"
            if ! cp -p "$path" "$temporary" ||
                ! awk -v key="$key" '$1!=key {print}' "$path" > "$temporary" ||
                ! mv -f "$temporary" "$path"; then
                rm -f "$temporary"; return 1
            fi
        }
    fi
}
load_connection() {
    load_helper || return 1
    CTL=$(am_settings_get clash_external_controller)
    CTL=${CTL:-0.0.0.0:9090}
    SECRET=$(am_settings_get clash_secret)
    # An explicitly empty secret means unauthenticated LAN access, as the UI permits.
    local host
    PORT=${CTL##*:}; host=${CTL%:*}
    number "$PORT" && [ "$PORT" -gt 0 ] && [ "$PORT" -le 65535 ] || return 1
    case "$host" in 0.0.0.0|'*') host=127.0.0.1 ;; '[::]') host='[::1]' ;; esac
    API_URL="http://$host:$PORT"
}
core_pids() { pidof clash 2>/dev/null; }
stop_core() {
    local pids attempt=0
    pids=$(core_pids)
    [ -z "$pids" ] || kill $pids 2>/dev/null
    while [ -n "$(core_pids)" ] && [ "$attempt" -lt 5 ]; do sleep 1; attempt=$((attempt+1)); done
    pids=$(core_pids)
    [ -z "$pids" ] || kill -9 $pids 2>/dev/null
    [ -z "$(core_pids)" ] || return 1
    state stopped
}
prepare_core() {
    local expected actual bytes kb staging
    if [ "$MODE" != jffs ]; then
        [ -x "$CORE_BIN" ] && [ "$(sha "$CORE_BIN")" = "$(cat "$PROGRAM_DIR/core.sha256")" ] || return 1
        return 0
    fi
    expected=$(cat "$PROGRAM_DIR/core.sha256")
    [ "$(sha "$PROGRAM_DIR/core.gz")" = "$(cat "$PROGRAM_DIR/archive.sha256")" ] || return 1
    actual=$(sha "$CORE_BIN" 2>/dev/null)
    [ -x "$CORE_BIN" ] && [ "$expected" = "$actual" ] && return 0
    # Old executable is never replaced while it is in use.
    [ -z "$(core_pids)" ] || { fail "请先停止服务再准备新内核"; return 1; }
    bytes=$(cat "$PROGRAM_DIR/core.bytes"); number "$bytes" || return 1
    kb=$(( (bytes+1023)/1024 + 32768 ))
    space "${MERLIN_ROOT}/tmp" "$kb" && memory_space "$kb" || return 1
    mkdir -p "$RUNTIME_DIR/bin" || return 1
    staging="$RUNTIME_DIR/bin/clash.new.$$"
    if ! gzip -dc "$PROGRAM_DIR/core.gz" > "$staging" ||
        [ "$(sha "$staging")" != "$expected" ] || ! chmod 755 "$staging" || ! "$staging" -v >/dev/null 2>&1; then
        rm -f "$staging"; return 1
    fi
    mv -f "$staging" "$CORE_BIN"
}
check_config() {
    [ -f "$CONFIG_FILE" ] || { state config-required; fail "请上传配置到 $CONFIG_FILE"; return 1; }
    prepare_core || { state core-unavailable; return 1; }
    # -f and -d are shared by Clash and mihomo; relative provider paths use DATA_DIR.
    "$CORE_BIN" -t -f "$CONFIG_FILE" -d "$DATA_DIR" > "$RUNTIME_DIR/config-check.log" 2>&1 || {
        state config-invalid; fail "配置检查失败，详见 $RUNTIME_DIR/config-check.log"; return 1;
    }
}
probe_api() {
    curl --noproxy '*' -fsS --max-time 2 -H "Authorization: Bearer $SECRET" "$API_URL/$1"
}
start_core() {
    local pid attempt=0 fifo logpid
    [ ! -e "$CONTROL_DIR/storage-uninstalled" ] || { fail "本安装已卸载或正在清理"; return 1; }
    [ "$(cat "$CONTROL_DIR/storage-enabled" 2>/dev/null)" = yes ] || { state stopped; return 0; }
    resolve_storage || { state waiting-storage; return 1; }
    if [ -n "$(core_pids)" ]; then
        if load_connection && probe_api version >/dev/null 2>&1 &&
            probe_api yml/json >/dev/null 2>&1 && [ -n "$(core_pids)" ]; then
            state running
            return 0
        fi
        state api-unavailable
        fail "已有内核进程，但 /version、/yml/json 接口未就绪"
        return 1
    fi
    check_config && load_connection || return 1
    state starting
    fifo="$RUNTIME_DIR/output.$$"
    make_fifo "$fifo" || return 1
    sh "$MANAGER_DIR/log-writer.sh" "$RUNTIME_DIR/clash.log" < "$fifo" > /dev/null 2>&1 &
    logpid=$!
    "$CORE_BIN" -f "$CONFIG_FILE" -d "$DATA_DIR" -ext-ctl "$CTL" -secret "$SECRET" \
        -ext-ui "$DATA_DIR/ui" > "$fifo" 2>&1 &
    pid=$!
    while [ "$attempt" -lt 15 ]; do
        kill -0 "$pid" 2>/dev/null || break
        # /version alone is insufficient: this UI requires the custom /yml route.
        if probe_api version >/dev/null 2>&1 && probe_api yml/json >/dev/null 2>&1 && kill -0 "$pid" 2>/dev/null; then
            rm -f "$fifo"
            state running
            am_settings_set clash_version "$("$CORE_BIN" -v | head -n 1 | tr ' ' '_')"
            return 0
        fi
        attempt=$((attempt+1)); sleep 1
    done
    kill "$pid" 2>/dev/null
    sleep 1
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    kill "$logpid" 2>/dev/null
    rm -f "$fifo"
    state start-failed
    fail "内核或定制 API 未就绪，详见 $RUNTIME_DIR/clash.log"
}

restore_ui() {
    local menu="${MERLIN_ROOT}/www/require/modules/menuTree.js" work="$RUNTIME_DIR/menuTree.js"
    mkdir -p "${MERLIN_ROOT}/www/user" || return 1
    cp "$MANAGER_DIR/clashUI.asp" "${MERLIN_ROOT}/www/user/$PAGE" || return 1
    # Only one menu bind owned by this installer; build from the current menu.
    # Multi-anchor: 3006 menuTree.js has no Tools_OtherSettings.asp
    # (verified against asuswrt-merlin.ng master menuTree.js);
    # Network Tools tabs are Main_Analysis/Main_Netstat/Main_WOL.
    awk -v page="$PAGE" '
        index($0,"url: \"" page "\"")==0 {
            print
            if(!done && (index($0,"url: \"Advanced_TOR_Content.asp\"") || \
                         index($0,"url: \"Tools_OtherSettings.asp\"") || \
                         index($0,"url: \"Main_Netstat_Content.asp\""))) {
                print "\t\t\t\t\t{url: \"" page "\", tabName: \"Clash\"},"
                done=1
            }
        }' "$menu" > "$work.new" || return 1
    if ! grep -q "url: \"$PAGE\"" "$work.new"; then
        rm -f "$work.new"
        fail "无法定位网络工具菜单（menuTree.js 结构未知），已回滚未挂载"
        return 1
    fi
    if awk -v m="$menu" '$2==m {f=1} END {exit !f}' "$MOUNTS"; then
        # Refuse to unmount an unrelated plugin's menu bind.
        [ -f "$RUNTIME_DIR/menu-owned" ] || { fail "菜单已由其他插件挂载，请先解除冲突"; return 1; }
        umount "$menu" || return 1
    fi
    mv -f "$work.new" "$work" && mount -o bind "$work" "$menu" || return 1
    : > "$RUNTIME_DIR/menu-owned"
}

# Match the command and script path, not a substring in another plugin's command.
project_hook_lines() {
    awk -v home="$CONTROL_DIR" -v selection="$2" '
        {
            command=$0
            sub(/^[ \t]*/, "", command)
            sub(/^(\/bin\/)?(sh|bash)[ \t]+/, "", command)
            sub(/^["\047]/, "", command)
            split(command, words, /["\047 \t]/)
            own=(words[1]==home "/service-start.sh" || words[1]==home "/clash_service.sh" ||
                 words[1]==home "/storage-manager/service.sh")
            if (command ~ /;|&&|\|\|/) own=0
            if ((selection=="owned" && own) || (selection!="owned" && !own)) print
        }' "$1"
}

hook_file() {
    local hook="$1" action="$2" path="${MERLIN_ROOT}/jffs/scripts/$1" tmp input registration=''
    tmp="$path.storage-new.$$"
    if [ -L "$path" ]; then fail "不覆盖软链接钩子：$path"; return 1; fi
    if [ -n "$action" ]; then
        registration=$(printf 'sh "%s/service.sh" %s "$@" # clash-storage-v1' "$MANAGER_DIR" "$action")
    fi
    input=$path; [ -f "$input" ] || input=/dev/null
    # Insert immediately after the shebang, so an existing exit 0 cannot bypass us.
    # Preserve the order of all other plugin commands and remove only our marker.
    awk -v line="$registration" '
        NR==1 {
            if($0 ~ /^#!/) {print; if(line!="") print line; next}
            if(line!="") print line
        }
        index($0,"# clash-storage-v1")==0 {print}
        END {if(NR==0) {print "#!/bin/sh"; if(line!="") print line}}
    ' "$input" > "$tmp" || return 1
    chmod 755 "$tmp" && mv -f "$tmp" "$path"
}
register_hooks() {
    mkdir -p "${MERLIN_ROOT}/jffs/scripts" || return 1
    hook_file services-start boot && hook_file post-mount mounted && hook_file unmount unmounting &&
        hook_file services-stop shutdown && hook_file service-event event
}
register_watch() {
    cru a ClashStorageWatch "* * * * * sh \"$MANAGER_DIR/service.sh\" watch"
}
