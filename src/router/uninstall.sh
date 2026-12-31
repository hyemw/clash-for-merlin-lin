#!/bin/sh
# Discover installed files and integrations; installation records are not required.
SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
. "$SCRIPT_DIR/lib.sh"
YES=no CHECK=no
usage() {
    cat <<'EOF'
用法：sh uninstall.sh [--yes] [--check]
  默认       打印删除清单，确认后删除本项目程序、配置、数据、管理脚本和入口
  --purge    兼容旧参数，与默认卸载相同
  --check    只显示检测结果，不停止服务、不修改文件
  --yes      跳过交互确认
新旧版均可清理；不依赖安装记录。外部磁盘须先挂载才能扫描和清理。
EOF
}
for argument in "$@"; do
    case "$argument" in
        --yes) YES=yes ;; --purge) ;; --check) CHECK=yes ;;
        --help|-h) usage; exit 0 ;;
        *) fail "未知参数：$argument"; usage; exit 1 ;;
    esac
done

plain_directory() {
    local path="$1"
    safe_path "$path" || return 1
    while [ "$path" != / ]; do
        [ ! -L "$path" ] || { fail "拒绝经过软链接目录：$path"; return 1; }
        [ ! -e "$path" ] || [ -d "$path" ] || return 1
        path=${path%/*}; [ -n "$path" ] || path=/
    done
}
directory_issue() {
    local path="$1"
    safe_path "$path" || { printf '路径包含不支持的字符：%s\n' "$path"; return; }
    while [ "$path" != / ]; do
        if [ -L "$path" ]; then
            printf '上级目录是软链接：%s -> %s\n' "$path" "$(readlink "$path")"; return
        fi
        if [ -e "$path" ] && [ ! -d "$path" ]; then
            printf '路径不是目录：%s\n' "$path"; return
        fi
        path=${path%/*}; [ -n "$path" ] || path=/
    done
}
mount_details() {
    awk -v path="$1" '$2==path || index($2,path "/")==1 {
        printf "挂载点 %s；来源 %s；类型 %s\n", $2, $1, $3
    }' "$MOUNTS"
}
no_nested_mounts() {
    awk -v path="$1" '$2==path || index($2,path "/")==1 {f=1} END {exit f ? 1 : 0}' "$MOUNTS" || {
        fail "目录包含挂载点，暂不删除：$1"; return 1;
    }
}
owned_page() {
    [ -f "$1" ] && [ ! -L "$1" ] && grep -q 'Clash UI Management' "$1"
}
# All candidates are fixed project locations, never paths taken from a record.
program_candidates() {
    printf '%s\n' "$CONTROL_DIR/program"
    local device point filesystem options extra opt
    while read -r device point filesystem options extra; do
        case "$device:$filesystem" in /dev/*:ext2|/dev/*:ext3|/dev/*:ext4) ;; *) continue ;; esac
        safe_path "$point" || continue
        printf '%s\n' "$point/clash_for_merlin/program" "$point/lib/clash_for_merlin" "$point/entware/lib/clash_for_merlin"
        # Also find Entware installations under custom directories with /opt detached.
        find "$point" -xdev -type d -name clash_for_merlin -print | while IFS= read -r opt; do
            case "$opt" in */lib/clash_for_merlin) safe_path "$opt" && printf '%s\n' "$opt" ;; esac
        done
    done < "$MOUNTS"
    opt=$(physical_dir "${MERLIN_ROOT}/opt") || return 0
    safe_path "$opt" && printf '%s\n' "$opt/lib/clash_for_merlin"
}
program_owned() {
    [ -d "$1" ] || [ -L "$1" ]
}
data_for_program() {
    case "$1" in
        */lib/clash_for_merlin) printf '%s/var/lib/clash_for_merlin\n' "${1%/lib/clash_for_merlin}" ;;
        */clash_for_merlin/program) printf '%s/data\n' "${1%/program}" ;;
    esac
}
# Include data even if the core/program was already removed.
data_candidates() {
    program_candidates | while IFS= read -r path; do data_for_program "$path"; done
}
watch_jobs() {
    cru l | awk '/#ClashStorageWatch#/ || $1=="ClashStorageWatch" {print}'
}
watch_owned() {
    local jobs="$1"
    printf '%s\n' "$jobs" | awk -v path="$MANAGER_DIR/service.sh" '
        index($0,path)==0 {bad=1} END {exit bad ? 1 : 0}'
}
# An upload/extraction directory is installation input, never installed runtime data.
is_package() {
    { [ -f "$1/storage-installer/install.sh" ] && [ -f "$1/storage-installer/lib.sh" ]; } ||
        { [ -f "$1/build.sh" ] && [ -f "$1/src/router/install.sh" ]; }
}
PACKAGE_DIRS=
for path in "${SCRIPT_DIR%/*}" "$(pwd -P)" "${MERLIN_ROOT}/tmp/clash_for_merlin"; do
    is_package "$path" && PACKAGE_DIRS="$PACKAGE_DIRS
$path"
done
path=$(physical_dir "$SCRIPT_DIR/../..")
if is_package "$path"; then PACKAGE_DIRS="$PACKAGE_DIRS
$path"; fi
protected_directory() {
    local path="$1" package
    is_package "$path" && return 0
    while IFS= read -r package; do
        [ -n "$package" ] || continue
        case "$package" in "$path"|"$path"/*) return 0 ;; esac
    done <<EOF
$PACKAGE_DIRS
EOF
    return 1
}
plain_directory "$CONTROL_DIR" && plain_directory "$MANAGER_DIR" || exit 1
load_helper || exit 1
CANDIDATES=$(program_candidates | LC_ALL=C sort -u)
PROGRAMS=$(printf '%s\n' "$CANDIDATES" | while IFS= read -r path; do
    program_owned "$path" && printf '%s\n' "$path"
done)
DATA=$(printf '%s\n' "$CANDIDATES" | while IFS= read -r path; do
    path=$(data_for_program "$path")
    { [ -d "$path" ] || [ -L "$path" ]; } && printf '%s\n' "$path"
done)
DELETE_DIRS= DELETE_FILES= DELETE_LINKS= KEEP= BLOCKED= HOOKS= PAGES= SETTINGS=
for path in $PROGRAMS $DATA "$CONTROL_DIR/config" "$CONTROL_DIR/configs" "$CONTROL_DIR/binaries" "$CONTROL_DIR/dashboard" "$CONTROL_DIR/dashboard2" "$CONTROL_DIR/log" "$CONTROL_DIR/bin" "$RUNTIME_DIR" "${MERLIN_ROOT}/tmp/clash_for_merlin"; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    # A symlink is an entry to unlink, never a directory to recursively delete.
    if [ -L "$path" ] && plain_directory "${path%/*}" >/dev/null 2>&1; then
        DELETE_LINKS="$DELETE_LINKS
$path"
        target=$(readlink "$path")
        KEEP="$KEEP
${target}（链接目标，不沿 ${path} 删除）"
    elif protected_directory "$path"; then
        KEEP="$KEEP
${path}（安装包目录，供重新安装）"
    elif plain_directory "$path" >/dev/null 2>&1 && no_nested_mounts "$path" >/dev/null 2>&1; then
        if info=$(mount_for "$path"); then
            case ",${info##*|}," in *,ro,*) BLOCKED="$BLOCKED
${path}（磁盘只读）"; continue ;; esac
        fi
        DELETE_DIRS="$DELETE_DIRS
$path"
    else
        reason=$(directory_issue "$path")
        [ -n "$reason" ] || reason=$(mount_details "$path")
        BLOCKED="$BLOCKED
${path}（${reason}）"
    fi
done
for file in lib.sh service.sh uninstall.sh log-writer.sh test-proxy.sh import.sh update.sh VERSION clashUI.asp; do
    path="$MANAGER_DIR/$file"
    { [ -e "$path" ] || [ -L "$path" ]; } && DELETE_FILES="$DELETE_FILES
$path"
done
for file in service-start.sh clash_service.sh service-lib.sh init.sh uninstall.sh log-writer.sh clashUI.asp menuTree.js .webui_page storage-install.conf storage-enabled storage-uninstalled clash.pid push.sh; do
    path="$CONTROL_DIR/$file"
    { [ -e "$path" ] || [ -L "$path" ]; } && DELETE_FILES="$DELETE_FILES
$path"
done
for path in "${MERLIN_ROOT}/tmp/clash" "${MERLIN_ROOT}/tmp/clash.previous"; do
    if [ -f "$path" ] || [ -L "$path" ]; then DELETE_FILES="$DELETE_FILES
$path"; fi
done
for path in "${MERLIN_ROOT}"/www/user/user*.asp; do
    owned_page "$path" && PAGES="$PAGES
$path"
done
for hook in services-start service-start post-mount unmount services-stop service-event; do
    path="${MERLIN_ROOT}/jffs/scripts/$hook"
    [ -f "$path" ] && [ ! -L "$path" ] || continue
    [ -z "$(project_hook_lines "$path" owned)" ] || HOOKS="$HOOKS
$path"
done
JOBS=$(watch_jobs) || exit 1
if [ -n "$JOBS" ] && ! watch_owned "$JOBS"; then
    KEEP="$KEEP
ClashStorageWatch（由其他命令使用）"
    JOBS=
fi
for key in clash_external_controller clash_secret clash_config_path clash_version; do
    [ -z "$(am_settings_get "$key")" ] || SETTINGS="$SETTINGS $key"
done
old_config=$(am_settings_get clash_config_path)
if [ -n "$old_config" ] && [ "$old_config" != "$CONTROL_DIR/config" ] && [ "$old_config" != "$CONTROL_DIR/configs" ]; then
    KEEP="$KEEP
${old_config}（默认目录外的自定义配置，无法判定整个目录归属）"
fi
# Show unrelated files at shared roots instead of silently discarding them.
for path in "$CONTROL_DIR"/* "$CONTROL_DIR"/.[!.]* "$MANAGER_DIR"/*; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    [ "$path" != "$MANAGER_DIR" ] || continue
    case "
$DELETE_DIRS
$DELETE_FILES
$DELETE_LINKS
$KEEP
$BLOCKED
" in *"
$path
"*|*"
${path}（"*) continue ;; esac
    KEEP="$KEEP
${path}（非本项目已知文件）"
done
for path in $PACKAGE_DIRS; do
    case "$KEEP" in *"${path}（安装包目录"*) ;; *) KEEP="$KEEP
${path}（安装包目录，供重新安装）" ;; esac
done
menu="${MERLIN_ROOT}/www/require/modules/menuTree.js"
MENU_REMOVE=no
if awk -v path="$menu" '$2==path {f=1} END {exit !f}' "$MOUNTS"; then
    if [ "$menu" -ef "$RUNTIME_DIR/menuTree.js" ] || [ "$menu" -ef "$CONTROL_DIR/menuTree.js" ]; then MENU_REMOVE=yes
    else
        KEEP="$KEEP
${menu}（其他插件的菜单挂载）"
        for path in $PAGES; do
            if grep -qF "url: \"$(basename "$path")\"" "$menu"; then
                BLOCKED="$BLOCKED
${path}（其他插件菜单仍引用本页面）"
            fi
        done
    fi
fi
# Empty/uninstalled machines do not need locks, flags or process changes.
if [ -z "$DELETE_DIRS$DELETE_FILES$DELETE_LINKS$PAGES$HOOKS$JOBS$SETTINGS$BLOCKED" ] && [ "$MENU_REMOVE" = no ]; then
    say "未检测到已安装的本项目文件或入口，无需卸载。"
    exit 0
fi
print_list() { printf '%s\n' "$1" | sed '/^$/d; s/^/  /'; }
title "========== Clash for Merlin 卸载 =========="
say "卸载计划：停止代理服务，并清理下列项目文件和管理入口。"
danger "主配置（含节点和规则）、数据和内核将一起删除，不会自动备份。"
say "需要保留的配置请先备份到下列删除目录之外；取消不会修改文件。"
say ""
section "[删除目录及其中全部内容]"
if [ -n "$DELETE_DIRS" ]; then print_list "$DELETE_DIRS"; else say "  无"; fi
say ""
section "[删除文件]"
if [ -n "$DELETE_FILES$PAGES" ]; then print_list "$DELETE_FILES
$PAGES"; else say "  无"; fi
if [ -n "$DELETE_LINKS" ]; then
    say ""
    section "[删除软链接：只删除链接，不删除目标内容]"
    for path in $DELETE_LINKS; do say "  $path -> $(readlink "$path")"; done
fi
say ""
section "[移除系统中的项目入口]"
for path in $HOOKS; do say "  ${path}：仅移除 Clash 调用，保留脚本及其他命令"; done
[ -z "$JOBS" ] || say "  巡检任务：ClashStorageWatch"
[ "$MENU_REMOVE" = no ] || say "  菜单：解除 $menu 的项目挂载"
[ -z "$SETTINGS" ] || say "  项目设置：$SETTINGS"
pids=$(core_pids)
[ -z "$pids" ] || say "  停止 Clash 进程：$pids"
say ""
section "[保留：安装包及非本项目内容]"
if [ -n "$KEEP" ]; then print_list "$KEEP"; else say "  无"; fi
if [ -n "$BLOCKED" ]; then
    say ""
    danger "[无法删除：处理冲突后重试]"
    print_list "$BLOCKED"
fi
say ""
warn "未挂载的磁盘无法检测；需要清理时请挂载后再次运行。"
[ "$CHECK" != yes ] || { say "仅查看计划，未执行删除。"; exit 0; }
[ -z "$BLOCKED" ] || { fail "存在上述冲突，本次未执行卸载"; exit 2; }
if [ "$YES" != yes ]; then
    [ -t 0 ] || { fail "非交互调用需显式添加 --yes；本次未执行删除"; exit 1; }
    danger "确认删除以上内容（包括配置和数据）："
    confirm_action "确认卸载，删除以上内容" '' 31 || { say "已取消，未执行删除。"; exit 1; }
fi
lock_control || exit 1
trap 'unlock_control' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$CONTROL_DIR" || exit 1
printf 'purging\n' > "$CONTROL_DIR/storage-uninstalled" || exit 1
printf 'no\n' > "$CONTROL_DIR/storage-enabled" || exit 1
errors=0
stop_core || errors=1
for path in $HOOKS; do
    temporary="$path.clash-uninstall.$$"
    [ -f "$path" ] && [ ! -L "$path" ] &&
        project_hook_lines "$path" keep > "$temporary" && chmod 755 "$temporary" && mv -f "$temporary" "$path" || errors=1
done
if [ -n "$JOBS" ]; then
    jobs_now=$(watch_jobs)
    watch_owned "$jobs_now" && cru d ClashStorageWatch || errors=1
fi
[ "$MENU_REMOVE" = no ] || umount "$menu" || errors=1
for path in $PAGES; do
    owned_page "$path" && rm -f "$path" || errors=1
done
for key in clash_external_controller clash_secret clash_config_path clash_version; do
    am_settings_unset "$key" || errors=1
done
[ "$errors" -eq 0 ] || { fail "部分项目入口未移除，未继续删除程序文件；修正错误后重试"; exit 1; }
# Use the displayed plan for deletion. Never recursively remove installation input.
for path in $DELETE_LINKS; do
    if [ -L "$path" ]; then rm -f "$path" || exit 2
    elif [ -e "$path" ]; then fail "软链接在检测后已改变，停止删除：$path"; exit 2; fi
done
for path in $DELETE_DIRS; do
    [ "$path" != "$RUNTIME_DIR" ] || continue
    protected_directory "$path" && { fail "目录已变为安装包，停止删除：$path"; exit 2; }
    plain_directory "$path" && no_nested_mounts "$path" && rm -rf "$path" || exit 2
done
for path in $DELETE_FILES; do rm -f "$path" || exit 2; done
# Remove transient fences only after the entry scripts and persistent record are gone.
rm -f "$CONTROL_DIR/storage-enabled" "$CONTROL_DIR/storage-uninstalled" || exit 2
rmdir "$MANAGER_DIR" 2>/dev/null || :
rmdir "$CONTROL_DIR" 2>/dev/null || :
unlock_control
trap - EXIT
case "
$DELETE_DIRS
" in *"
$RUNTIME_DIR
"*) plain_directory "$RUNTIME_DIR" && no_nested_mounts "$RUNTIME_DIR" && rm -rf "$RUNTIME_DIR" || exit 2 ;; esac
success "卸载完成：已删除清单中的项目文件并移除项目入口。安装包目录未删除，可直接重新运行 install.sh。"
