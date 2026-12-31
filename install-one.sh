#!/bin/sh
# 一条命令安装：curl -L https://github.com/hyemw/clash-for-merlin-lin/releases/download/v1.1.0/clash-for-merlin-lin-v1.1.0-final.tar.gz | tar xz -C /tmp && sh /tmp/install-one.sh
set -e
cd /tmp
sh src/router/install.sh --mode jffs --no-dashboard --binary /tmp/mihomo.gz --yes --start
echo "安装完成：打开后台 VPN -> Clash，粘贴订阅链接导入"
