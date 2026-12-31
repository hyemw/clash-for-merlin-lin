#!/bin/sh
SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
. "$SCRIPT_DIR/lib.sh"
ACTION=$1
shift || exit 1
case "$ACTION" in
    event)
        load_helper
        case "$2" in
            clashimporturl)
                url=""
                i=0
                while [ $i -lt 10 ]; do
                    url=$(am_settings_get clash_import_url)
                    [ -n "$url" ] && break
                    i=$((i+1)); sleep 1
                done
                CONFIG_FILE="$CONFIG_FILE" RESTART_CMD="sh $SCRIPT_DIR/service.sh restart clash" sh "$SCRIPT_DIR/import.sh" url "$url" >> "$RUNTIME_DIR/clash.log" 2>&1
                exit $? ;;
            clashclear)
                sh "$SCRIPT_DIR/service.sh" stop clash >> "$RUNTIME_DIR/clash.log" 2>&1
                rm -f "$CONFIG_FILE" "$CONFIG_FILE".bak.*
                rm -rf "$DATA_DIR/proxy_providers" "$DATA_DIR/rule_providers" "$DATA_DIR/cache.db"
                am_settings_set clash_import_url ""
                exit 0 ;;
            clashgueston)
                gw=""; i=0; while [ $i -lt 10 ]; do gw=$(am_settings_get clash_guest_gw); [ -n "$gw" ] && break; i=$((i+1)); sleep 1; done; sh "$SCRIPT_DIR/guest.sh" on "$gw" >> "$RUNTIME_DIR/clash.log" 2>&1
                exit $? ;;
            clashguestoff)
                sh "$SCRIPT_DIR/guest.sh" off >> "$RUNTIME_DIR/clash.log" 2>&1
                exit $? ;;
            clashupdate)
                sh "$SCRIPT_DIR/update.sh" >> "$RUNTIME_DIR/clash.log" 2>&1
                exit $? ;;
            clashimportyaml)
                CONFIG_FILE="$CONFIG_FILE" RESTART_CMD="sh $SCRIPT_DIR/service.sh restart clash" sh "$SCRIPT_DIR/import.sh" chunks >> "$RUNTIME_DIR/clash.log" 2>&1
                exit $? ;;
        esac
        case "$2" in
            clashstop) ACTION=stop ;;
            clashstart) ACTION=start ;;
            clash) ACTION=restart ;;
            *) exit 0 ;;
        esac ;;
    boot|mounted)
        # Do not hold up firmware hooks while waiting for /opt or decompressing.
        sh "$SCRIPT_DIR/service.sh" reconcile "$ACTION" "$1" > /dev/null 2>&1 &
        exit 0 ;;
    start|stop|restart|check|status|reconcile|watch|unmounting|shutdown) ;;
    *) fail "用法：service.sh start|stop|restart|check|status"; exit 1 ;;
esac
# A persistent fence also covers workers queued before uninstall took the lock.
if [ -e "$CONTROL_DIR/storage-uninstalled" ]; then
    case "$ACTION" in status|stop|shutdown) ;;
        start|restart|check) fail "本安装已卸载或正在清理，请重新安装后再启动"; exit 1 ;;
        *) exit 0 ;;
    esac
fi
read_record || { fail "安装记录缺失或无效"; exit 1; }
# Interactive control commands report their outcome; background hooks remain quiet.
show_paths() {
    say "配置文件：$CONFIG_FILE"
    say "内核文件：$CORE_BIN"
    say "数据目录：$DATA_DIR"
    say "运行日志：$RUNTIME_DIR/clash.log"
}
show_failure() {
    case "$(cat "$RUNTIME_DIR/state" 2>/dev/null)" in
        config-invalid)
            say "内核检查输出（末尾 20 行）：" >&2
            tail -n 20 "$RUNTIME_DIR/config-check.log" >&2 ;;
        config-required) fail "主配置文件缺失：$CONFIG_FILE" ;;
        core-unavailable) fail "内核不可用：${CORE_BIN}；请检查文件完整性、执行权限及可用空间" ;;
        start-failed)
            fail "启动失败：进程退出或 /version、/yml/json 接口未就绪"
            say "运行日志（末尾 20 行）：$RUNTIME_DIR/clash.log" >&2
            [ ! -f "$RUNTIME_DIR/clash.log" ] || tail -n 20 "$RUNTIME_DIR/clash.log" >&2 ;;
        api-unavailable) fail "已有内核进程，但 API 检查未通过；请查看运行日志，修复后执行 restart" ;;
        *) fail "操作未完成；请检查存储、API 连接设置及运行日志：$RUNTIME_DIR/clash.log" ;;
    esac
}
if [ "$ACTION" = status ]; then
    say "模式：${MODE}；启用：$(cat "$CONTROL_DIR/storage-enabled" 2>/dev/null)"
    say "上次记录状态：$(cat "$RUNTIME_DIR/state" 2>/dev/null)"
    say "配置：${CONFIG_FILE}；存储 UUID：$UUID"
    if resolve_storage; then say "程序：${PROGRAM_DIR}；数据：$DATA_DIR"
    else say "存储：不可用，请检查目标磁盘和安装目录"; fi
    pids=$(core_pids)
    if [ -z "$pids" ]; then
        say "当前状态：未运行（未检测到内核进程）"
    elif load_connection; then
        say "内核 PID：$pids"
        if probe_api version >/dev/null 2>&1 && probe_api yml/json >/dev/null 2>&1 && [ -n "$(core_pids)" ]; then
            say "当前状态：运行中；/version、/yml/json 接口检查通过"
        else say "当前状态：异常（进程存在，但 API 检查未通过）"; fi
        say "API 地址：$API_URL"
    else
        say "内核 PID：$pids"
        say "当前状态：进程存在，无法检查 API；请检查 API 连接设置"
    fi
    say "运行日志：$RUNTIME_DIR/clash.log"
    exit 0
fi
if [ "$ACTION" = reconcile ]; then
    # One worker per event; concurrent workers exit if another control action owns the lock.
    lock_control || exit 0
    trap 'unlock_control' EXIT
    trap 'exit 1' HUP INT TERM
    [ ! -e "$CONTROL_DIR/storage-uninstalled" ] || exit 0
    restore_ui || { state ui-failed; exit 1; }
    sh "$SCRIPT_DIR/guest.sh" apply > /dev/null 2>&1
    # Firmware cron lives in RAM; reinstall this job after every reboot.
    register_watch || { state scheduler-failed; exit 1; }
    if [ "$1" = boot ]; then rm -f "$RUNTIME_DIR/shutting-down" "$RUNTIME_DIR/ejecting"; fi
    unlock_control
    attempt=0
    until resolve_storage; do
        state waiting-storage
        [ "$attempt" -lt 15 ] || exit 1
        attempt=$((attempt+1)); sleep 2
    done
    if [ "$1" = mounted ]; then
        [ "$MODE" != jffs ] && [ "$2" = "$VOLUME" ] || exit 0
        rm -f "$RUNTIME_DIR/ejecting" "$RUNTIME_DIR/start-failures"
    fi
    lock_control || exit 0
    [ ! -e "$CONTROL_DIR/storage-uninstalled" ] || exit 0
    read_record || exit 1
    resolve_storage || exit 1
    start_core
    exit $?
fi
lock_control || exit 1
trap 'unlock_control' EXIT
trap 'exit 1' HUP INT TERM
if [ -e "$CONTROL_DIR/storage-uninstalled" ]; then
    case "$ACTION" in stop|shutdown) ;; start|restart|check) exit 1 ;; *) exit 0 ;; esac
fi
read_record || exit 1
case "$ACTION" in
    start|restart)
        if [ "$ACTION" = restart ]; then say "正在重启 mihomo 服务……"
        else say "正在启动 mihomo 服务……"; fi
        if ! resolve_storage; then
            fail "启动未完成：安装存储或程序目录不可用"
            exit 1
        fi
        show_paths
        say "正在检查配置和内核，可能下载缺失的规则数据，请等待。"
        if ! check_config; then
            show_failure
            [ "$ACTION" != restart ] || say "重启已取消，尚未执行停止服务。"
            exit 1
        fi
        # Validate connection settings before stopping a running service, too.
        load_connection || { fail "启动未完成：无法读取有效的 API 连接设置"; exit 1; }
        say "配置检查通过。"
        previous_pids=$(core_pids)
        if [ "$ACTION" = restart ]; then
            say "正在停止原服务……"
            stop_core || { fail "重启失败：未能停止内核进程 $(core_pids)"; exit 1; }
        fi
        rm -f "$RUNTIME_DIR/shutting-down" "$RUNTIME_DIR/ejecting" "$RUNTIME_DIR/start-failures"
        printf 'yes\n' > "$CONTROL_DIR/storage-enabled.new" &&
            mv -f "$CONTROL_DIR/storage-enabled.new" "$CONTROL_DIR/storage-enabled" || {
                fail "启动未完成：无法保存服务启用设置"; exit 1;
            }
        say "正在等待内核进程及 /version、/yml/json 接口就绪……"
        if ! start_core; then show_failure; exit 1; fi
        if [ "$ACTION" = restart ]; then say "服务重启成功。"
        elif [ -n "$previous_pids" ]; then say "服务已在运行，接口检查通过，无需重复启动。"
        else say "服务启动成功。"; fi
        say "内核 PID：$(core_pids)"
        say "API 地址：${API_URL}；/version、/yml/json 接口检查通过。"
        say "查看状态：sh $SCRIPT_DIR/service.sh status"
        say "停止服务：sh $SCRIPT_DIR/service.sh stop" ;;
    stop)
        say "正在停止 mihomo 服务……"
        previous_pids=$(core_pids)
        printf 'no\n' > "$CONTROL_DIR/storage-enabled.new" &&
            mv -f "$CONTROL_DIR/storage-enabled.new" "$CONTROL_DIR/storage-enabled" || {
                fail "停止未完成：无法保存服务停用设置"; exit 1;
            }
        stop_core || { fail "停止失败：内核进程仍存在，PID：$(core_pids)"; exit 1; }
        if [ -n "$previous_pids" ]; then say "服务已停止。"
        else say "服务原本未运行。"; fi
        say "已保存停用设置，开机、挂载及巡检不会自动启动服务。"
        say "启动服务：sh $SCRIPT_DIR/service.sh start" ;;
    check)
        say "正在检查 mihomo 配置……"
        say "配置文件：$CONFIG_FILE"
        if ! resolve_storage; then
            fail "配置检查未完成：安装存储或程序目录不可用"
            exit 1
        fi
        say "数据目录：$DATA_DIR"
        say "内核文件：$CORE_BIN"
        say "检查期间可能下载缺失的 geodata 或规则数据，请等待。"
        if check_config; then
            say "配置检查通过。此命令不会启动或重启服务。"
            say "完整日志：$RUNTIME_DIR/config-check.log"
        else
            if [ "$(cat "$RUNTIME_DIR/state" 2>/dev/null)" = config-invalid ]; then
                say "内核检查输出（末尾 20 行）：" >&2
                tail -n 20 "$RUNTIME_DIR/config-check.log" >&2
            else
                fail "配置检查未完成：请检查主配置文件、内核及存储空间"
            fi
            exit 1
        fi ;;
    unmounting)
        # Ignore other disks; do not alter the user's enabled intent.
        # /opt may already have been detached by another Entware hook.
        [ "$MODE" != jffs ] || exit 0
        target_volume=$(volume_for_uuid "$UUID") || exit 0
        [ "$1" = "$target_volume" ] || exit 0
        : > "$RUNTIME_DIR/ejecting"
        stop_core ;;
    shutdown) : > "$RUNTIME_DIR/shutting-down"; stop_core ;;
    watch)
        [ ! -f "$RUNTIME_DIR/shutting-down" ] && [ ! -f "$RUNTIME_DIR/ejecting" ] || exit 0
        if ! resolve_storage; then
            [ -z "$(core_pids)" ] || stop_core || exit 1
            state waiting-storage
            exit 0
        fi
        [ "$(cat "$CONTROL_DIR/storage-enabled" 2>/dev/null)" = yes ] || exit 0
        [ -z "$(core_pids)" ] || { state running; exit 0; }
        failures=$(cat "$RUNTIME_DIR/start-failures" 2>/dev/null)
        number "$failures" || failures=0
        [ "$failures" -lt 3 ] || { state retry-limit; exit 1; }
        if start_core; then rm -f "$RUNTIME_DIR/start-failures"
        else printf '%s\n' "$((failures+1))" > "$RUNTIME_DIR/start-failures"; exit 1; fi ;;
    *) exit 1 ;;
esac
