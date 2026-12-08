# VPS 防锁死网络防火墙与 SSH 安全加固手册

本加固体系内置在 `proxy-ops` 中，目标是在**默认拒绝全部无关入站流量**、防范端口扫描与 SSH 暴力破解的同时，通过**动态端口发现 + 双监听 + 180 秒死手自动回滚**机制杜绝锁死 VPS。

---

## 一、核心安全架构

### 1. 独立 `nftables` 表 `inet proxy_ops_fw`（默认全拒、动态同步）
- **单表覆盖 IPv4 + IPv6**，持久化于 `/etc/proxy-ops/firewall.nft`，开机由 `proxy-ops-firewall.service` 原子加载。
- **绝不执行 `nft flush ruleset`**：完美保留 `vasma` 可能创建的端口跳跃表（`table inet v2ray_agent_*`）。
- **自动动态发现放行清单（无需手工维护端口）**：
  - 基础网络必须流量：`lo` 回环、`ct state established,related`、RFC 4890 ICMPv6（保证 IPv6 NDP 不断网）、限速 ICMPv4、DHCPv4/v6 客户端续约 (`68/udp`, `546/udp`)。
  - **SSH 端口**：自动读取有效 `sshd -T` 与当前会话端口，配置动态集每 IP 限速（`update @ssh_ratelimit_v4/v6`，默认 **`10 次/分钟`** 防爆破）。
  - **`sing-box` 全部公网端口**：解析 `/etc/v2ray-agent/sing-box/conf/config/*.json`（回退 `config.json`），自动识别 TCP、UDP、`naive` 双栈 TCP+UDP、`wireguard`，**自动剔除 `127.0.0.1` / `::1` 本地回环端口**。
  - **Nginx 伪装站 & 订阅端口**：解析 `/etc/nginx/conf.d/*.conf` 内 `server {}` 块（自动排除 `vasma` 临时 `checkPortOpen.conf` 及回环地址）。
  - **80 端口智能策略 (`ALLOW_PORT_80="auto"`)**：检查 `/root/.acme.sh/*/*.conf` 续签方式，存在非 DNS-01 证书或公网 `:80` 监听时自动放行 `80/tcp`（确保 Let's Encrypt 续签不断）；全站 DNS-01 且无 `:80` 监听时自动关闭。
  - **自定义白名单**：支持在 `/etc/proxy-ops/node.env` 中追加 `EXTRA_ALLOW_PORTS="tcp/8443,udp/51820"`。
- **变更自动联动**：`proxy-ops-watch.path` 监听 `/etc/v2ray-agent/sing-box/conf/config` 与 `/etc/nginx/conf.d`，每次变更通过健康检查后自动执行 `harden.sh reconcile --from-apply` 同步防火墙规则。

### 2. SSH 安全策略（默认保留 `22` 并新增 `2223`）
- **默认模式 (`HARDEN_SSH_KEEP_22="true"`, `HARDEN_SSH_PORT="2223"`)**：
  - 同时保留 `22` 并新增监听 `2223`，双端口均受 **`10 次/分钟`** 限速与密钥登录保护；即使尚未在云厂商控制台（GCP / AWS / 阿里云等）放行 `2223`，`22` 仍可正常登录，彻底防止锁死。
- **严格单端口模式 (`--drop-22` / `HARDEN_SSH_KEEP_22="false"`)**：
  - 仅在 Phase 3 **实测验证外部新会话已通过 `2223` 连入**后，Phase 4 才会移除 `22` 端口。
- **多发行版兼容**：
  - 自动适配 Ubuntu 24.04 **`ssh.socket` Socket Activation**（显式写 `0.0.0.0:<port>` + `[::]:<port>` + `BindIPv6Only=ipv6-only`，按正确顺序先停 `ssh.service` 再重启 `ssh.socket` 并确保 `/run/sshd` 存在）以及 Debian / RHEL `ssh(d).service`。
  - 通过进程树定位真实登录用户，**绝不弱化已有 `PermitRootLogin no`**；仅在验证存在有效公钥且目录权限满足 `StrictModes` 后才禁用 `PasswordAuthentication`。
- **内核加固**：写入 `/etc/sysctl.d/99-proxy-ops-hardening.conf`（启用 `tcp_syncookies`、禁 ICMP 重定向、采用多网卡安全的松散 `rp_filter=2`）。

---

## 二、零锁死 5 阶段执行流程（Phase 0–4）

```text
Phase 0 预检与备份   -> 校验真实登录用户与有效公钥、检测 ssh.socket/旧防火墙、备份全量配置
Phase 1 挂死手开关   -> systemd-run 挂载 180 秒倒计时零依赖回滚脚本 (harden-rollback.sh)
Phase 2 试运行生效   -> 原子加载 inet proxy_ops_fw + 启用双监听 SSH + 本机校验 SSH-2.0 banner
Phase 3 外部实测确认 -> 释放锁，提示开第 2 终端测试 ssh -p 2223 登录并执行 sudo proxy-ops harden confirm
                        (若 180 秒内未确认，定时器自动无条件恢复原 SSH 与原防火墙！)
Phase 4 正式收口     -> 拆除回滚定时器、写入 node.env、启用开机自启 proxy-ops-firewall.service
```

> 安全护栏：`--non-interactive` 模式下**硬性禁止修改 SSH 配置**，仅允许 `--firewall-only`。

---

## 三、常用命令速查

```bash
# 1. 先只读预览将放行/拦截的全部端口与 nft 规则（推荐每次启用前先看）
sudo proxy-ops harden plan

# 2. 执行完整交互式安全加固（默认保留 22 + 新增 2223 + 10/min 限速 + 180s 自动回滚）
sudo proxy-ops harden apply

# 3. 在第 2 个终端测试新端口登录后确认生效
sudo proxy-ops harden confirm

# 4. 仅启用防火墙（不改动任何 SSH 配置）
sudo proxy-ops harden apply --firewall-only

# 5. 确认云防火墙已放行 2223 后，切换为仅保留 2223（关闭 22）
sudo proxy-ops harden apply --drop-22

# 6. 查看当前防火墙与 SSH 加固状态
sudo proxy-ops harden status

# 7. 临时暂停防火墙 10 分钟（最长 1800 秒，到期自动恢复锁定）
sudo proxy-ops harden pause 600

# 8. 防火墙开启后如需进入 vasma 升级或改端口（自动暂停 -> 退出即重算收口）
sudo proxy-ops vasma

# 9. 手动回滚 / 关闭防火墙
sudo proxy-ops harden rollback
sudo proxy-ops harden disable
```

---

## 四、`/etc/proxy-ops/node.env` 配置项

存量节点升级代码后默认 `ENABLE_FIREWALL="false"`，绝不会在未授权时静默改动现有防火墙。

```bash
ENABLE_FIREWALL="false"     # true 表示已启用 proxy-ops 防火墙托管
HARDEN_SSH_PORT="2223"      # 附加 / 目标 SSH 端口
HARDEN_SSH_KEEP_22="true"   # true=保留 22 并新增 2223；false=仅保留 HARDEN_SSH_PORT
ALLOW_PORT_80="auto"        # auto | true | false
EXTRA_ALLOW_PORTS=""        # 如 "tcp/8443,udp/51820"
SSH_RATELIMIT_RPM="10"      # SSH 每 IP 每分钟新建连接上限
```
