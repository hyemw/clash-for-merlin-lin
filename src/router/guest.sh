#!/bin/sh
# 访客网络走旁路由代理：把访客网段流量策略路由到旁路由（如 192.168.5.8 的 OpenClash）。
# 用法：guest.sh on [旁路由IP] | off | apply | status
SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
. "$SCRIPT_DIR/lib.sh"
STATE="$CONTROL_DIR/guest-proxy"
TABLE=88
MARK=0x88

guest_subnets() {
    # SDN/访客网络网段：nvram 里形如 sdn_rl 的规则，或 br 接口地址推导
    nvram show 2>/dev/null | grep -oE '192\.168\.[0-9]+\.0/24' | sort -u | grep -v '^192\.168\.5\.0/24$'
    for br in $(ifconfig 2>/dev/null | grep -oE '^br[0-9]+' | sort -u); do
        ip=$(ifconfig "$br" 2>/dev/null | grep -oE 'inet addr:192\.168\.[0-9]+\.[0-9]+' | cut -d: -f2)
        case "$ip" in 192.168.5.*|"") ;; *) echo "$ip" | sed 's/\.[0-9]*$/.0\/24/' ;; esac
    done
}

apply_rules() {
    gw=$1
    ip route replace default via "$gw" table $TABLE 2>/dev/null
    ip rule del fwmark $MARK table $TABLE 2>/dev/null
    echo 2 > /proc/sys/net/ipv4/conf/all/rp_filter 2>/dev/null
    for i in /proc/sys/net/ipv4/conf/*/rp_filter; do echo 2 > $i 2>/dev/null; done
    ip rule add fwmark $MARK table $TABLE
    iptables -t mangle -N GUEST_PROXY 2>/dev/null
    iptables -t mangle -F GUEST_PROXY
    for net in $(guest_subnets | sort -u); do
        iptables -t mangle -A GUEST_PROXY -s "$net" -d 192.168.0.0/16 -j RETURN
        iptables -t mangle -A GUEST_PROXY -s "$net" -j MARK --set-mark $MARK
    done
    iptables -t mangle -C PREROUTING -j GUEST_PROXY 2>/dev/null || iptables -t mangle -A PREROUTING -j GUEST_PROXY
    for net in $(guest_subnets | sort -u); do
        iptables -t nat -C POSTROUTING -s "$net" -o br0 -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s "$net" -o br0 -j MASQUERADE
        iptables -C FORWARD -s "$net" -o br0 -j ACCEPT 2>/dev/null || iptables -I FORWARD 1 -s "$net" -o br0 -j ACCEPT
        iptables -C FORWARD -d "$net" -i br0 -j ACCEPT 2>/dev/null || iptables -I FORWARD 1 -d "$net" -i br0 -j ACCEPT
    done
    # DNS 指到旁路由
    for net in $(guest_subnets | sort -u); do
        iptables -t nat -C PREROUTING -s "$net" -p udp --dport 53 -j DNAT --to-destination "$gw" 2>/dev/null || \
        iptables -t nat -A PREROUTING -s "$net" -p udp --dport 53 -j DNAT --to-destination "$gw"
    done
}

clear_rules() {
    iptables -t mangle -D PREROUTING -j GUEST_PROXY 2>/dev/null
    iptables -t mangle -F GUEST_PROXY 2>/dev/null
    iptables -t mangle -X GUEST_PROXY 2>/dev/null
    ip rule del fwmark $MARK table $TABLE 2>/dev/null
    ip route flush table $TABLE 2>/dev/null
    iptables -t nat -S PREROUTING 2>/dev/null | grep 'dport 53' | grep DNAT | while read -r line; do
        iptables -t nat $(echo "$line" | sed 's/^-A/-D/') 2>/dev/null
    done
}

case "$1" in
    on)
        gw=${2:-192.168.5.8}
        mkdir -p "$CONTROL_DIR"
        printf '%s\n' "$gw" > "$STATE"
        load_helper 2>/dev/null; am_settings_set clash_guest_gw "$gw" 2>/dev/null; am_settings_set clash_guest_mode custom 2>/dev/null
        apply_rules "$gw"
        say "访客网络已走 $gw 代理" ;;
    off)
        rm -f "$STATE"
        load_helper 2>/dev/null; am_settings_set clash_guest_mode off 2>/dev/null
        clear_rules
        say "访客网络代理已关闭" ;;
    apply)
        [ -f "$STATE" ] || exit 0
        apply_rules "$(cat "$STATE")" ;;
    status)
        if [ -f "$STATE" ]; then say "访客代理：开（$(cat "$STATE")）"; else say "访客代理：关"; fi ;;
    *) fail "用法：guest.sh on [IP]|off|apply|status"; exit 1 ;;
esac
