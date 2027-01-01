<p align="center">
  <img src="docs/assets/banner.svg" alt="Clash for Merlin（Lin 极简版）" width="880">
</p>

<p align="center">
  <strong>华硕梅林固件上的 mihomo 显式代理插件。一屏完成导入，不绕 tab，界面和路由器原生页面长得一模一样。</strong>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue.svg" alt="License: Apache-2.0"></a>
  <img src="https://img.shields.io/badge/firmware-Asuswrt--Merlin-111318.svg" alt="Firmware: Asuswrt-Merlin">
  <img src="https://img.shields.io/badge/core-mihomo-5e6ad2.svg" alt="Core: mihomo">
</p>

## 适合谁

- 梅林固件、不想插 U 盘、只想粘贴订阅就用的用户
- 已有旁路由、主路由只做备用显式代理的用户

不适合：需要透明代理接管全屋流量的用户（那是旁路由 OpenClash 的活）。

## 为什么做极简版

原版功能很多，唯独没有最需要的订阅导入：只有分段编辑器（还加载不出来），没有订阅链接导入、没有 YAML 上传，菜单里也找不到入口。

这一版砍掉分段编辑器、测速、复制命令、旧 dashboard，核心只留最基本的事。导入时自动合并路由器需要的字段（controller 9090、密钥空、mixed-port 7890、allow-lan、zashboard 面板），旧配置自动备份，导入后自动重启。页面和脚本平时不运行，零常驻内存；装在 JFFS，不需要 U 盘。

## 功能

| | |
|---|---|
| **订阅链接导入** | 粘贴链接，一键导入。导入前校验，失败不覆盖旧配置 |
| **YAML 导入** | 上传文件或粘贴内容，三种导入方式任选 |
| **开关与状态** | 启用是/否、运行模式（规则/全局/直连）、运行中/节点数，一屏看全 |
| **删除** | 清除配置，一键清空节点和配置 |
| **zashboard 面板** | 选节点、看连接在 zashboard（dist-no-fonts，路由器省空间），局域网免密码 |
| **访客网络出口** | 不开启（纯访客）/ 主路由 Clash 直连 / 旁路由代理（自定义 IP）。连访客 WiFi 自动走旁路由 OpenClash，主路由不用开代理 |
| **显式代理** | 设备填本机 IP，端口 7890（HTTP/SOCKS），分流规则与 OpenClash 一致 |
| **原生界面** | 左侧菜单「VPN → Clash」页签入口，华硕原生框架/配色/表格布局 |

## 安装

前置：梅林固件（3006 系列实测 RT-BE86U 3006.102.10）、JFFS 自定义脚本已启用、SSH 已开启（系统管理 → 系统设置）。

SSH 登录路由器，一条命令（安装包已含 mihomo 内核）：

```sh
curl -L https://github.com/hyemw/clash-for-merlin-lin/releases/download/v1.1.0/clash-for-merlin-lin-v1.1.0-final.tar.gz | tar xz -C /tmp && sh /tmp/install-one.sh
```

装完打开后台左侧「VPN → Clash」，粘贴订阅链接点导入。设备代理填本机 IP，端口 7890，选节点点「打开 zashboard 面板」。

卸载：`sh /jffs/addons/clash_for_merlin/storage-manager/uninstall.sh --yes`

## 使用

- **换订阅**：粘贴新链接点导入，自动覆盖并重启，约 20 秒
- **清空节点**：点「清除配置」确认，服务停止、节点清空
- **手机使用**：Wi-Fi 详情 → 代理 → 手动 → 主机填路由器 IP，端口 7890；每个 Wi-Fi 单独设置，回家自动生效、出门自动失效
- **7890 打不开是正常的**：那是代理端口不是网页；面板是后台 VPN→Clash 和 `http://路由器IP:9090/ui/zashboard/`

## 常见问题

**订阅链接导入失败？**
先看日志 `/tmp/clash_for_merlin-storage/clash.log`。常见原因：链接域名被墙（如 workers.dev 路由器直连超时），换自己域名的订阅链接，或用粘贴 YAML。

**导入后打不开国外网站？**
看页面状态是否「运行中 · 节点 N 个」；到 zashboard 确认策略组选的不是 DIRECT。

**YAML 太大导入不了？**
粘贴导入上限约 45KB（custom_settings 分片限制），大配置请用订阅链接。

**面板要密码吗？**
不要。密钥默认空，仅局域网可达；不要把 9090 映射到公网。

**和旁路由冲突吗？**
不冲突。本插件是显式代理，设备不填代理就完全不走它。注意旁路由的 DHCP 要关掉，全家只让主路由发 DHCP，否则手机网关会被旁路由抢走。

**菜单里找不到 Clash？**
硬刷新后台页面（Ctrl+F5）；入口在左侧「VPN」区的顶部页签最后一个。

## 致谢与协议

复刻自 [zhangzhenhu/clash_for_merlin](https://github.com/zhangzhenhu/clash_for_merlin)，感谢原作者。面板 [zashboard](https://github.com/Zephyruso/zashboard)，内核 [mihomo](https://github.com/MetaCubeX/mihomo)。

本项目遵循 Apache License 2.0，见 [LICENSE](LICENSE)。
