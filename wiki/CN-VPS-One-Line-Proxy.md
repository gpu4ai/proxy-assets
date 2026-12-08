# 受限区 VPS 一键打通 GitHub 与 Docker（`sh.gpu4.ai/cnvps`）

面向中国大陆及受限网络区域的 Linux 云主机（腾讯云、阿里云、华为云、火山引擎等，支持 `x86_64/amd64` 与 `aarch64/arm64`），**执行一行 Bash 命令**即可长期稳定解决 GitHub（SSH + HTTPS）与 Docker Hub 拉取失败问题，且重启后自动恢复。

---

## 一、快速开始（一行命令）

### 1. 交互式向导（推荐 — 隐藏输入订阅链接，不留历史记录）

```bash
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo bash
```

### 2. 全自动一行命令（适合批量初始化 / 自动化）

```bash
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<node-domain>:<port>/s/sing-box-desktop/<hash>" bash
```

> 提示：也支持目录短地址 `https://sh.gpu4.ai/cnvps/` 或 `https://sh.gpu4.ai/cnvps`。订阅地址必须是 **`sing-box` JSON 格式**（例如 `proxy-ops` 生成的 `/s/sing-box-desktop/<hash>`，不要填写 Clash YAML 或 Base64 链接）。

---

## 二、方案设计策略（解决哪些现实痛点？）

1. **解决“没代理前下不到 GitHub 二进制”的鸡生蛋问题**
   - 优先从 `https://sh.gpu4.ai/cnvps/bin/sing-box-1.14.4-linux-{amd64,arm64}.tar.gz`（Cloudflare 边缘流式镜像）下载固定版本 `sing-box v1.14.4`，自动回退 GitHub Releases，并严格校验 **SHA256** 后原子安装（旧版自动备份为 `/usr/local/bin/sing-box.bak.<ver>`）。
2. **无头云主机安全：绝不启用 TUN 劫持宿主机路由**
   - 自动剥离订阅中的 `tun` 入站，替换为仅监听本地回环的 `mixed` 混合代理（HTTP + SOCKS5，默认 `127.0.0.1:1080`），避免破坏云主机路由表、内网监控或导致 SSH 失联。
3. **后台常驻 + 重启自启 + 每日自动同步**
   - `sing-box.service`：`After=network-online.target nss-lookup.target`、`Restart=always`、`RestartSec=5`、`StartLimitIntervalSec=0`、`ExecStartPre=sing-box check`，设为 `enabled` 开机自启。
   - `sing-box-sub-sync.timer`：每天 `04:30`（`Persistent=true`）自动同步上游订阅；先通过 `sing-box check` 才原子替换 `/etc/sing-box/config.json`，重启失败自动回滚到上一份可用配置。
   - 更换上游节点域名时自动清理旧 `cache.db`（防止残留失效节点锁死）；自动将 `urltest` 周期调优至 `3m`（多协议秒级自动故障切换）。
4. **精准接管 GitHub / Docker，保留国内云直连**
   - **GitHub SSH (`git@github.com`)**：自动按发行版安装 OpenBSD `nc` (`nc -X 5 -x 127.0.0.1:1080 %h %p`) 或 RHEL `ncat` (`ncat --proxy-type socks5 --proxy 127.0.0.1:1080 %h %p`)，以幂等托管块 `# BEGIN CNVPS-PROXY-MANAGED` 前置写入 `/root/.ssh/config`（及 `SUDO_USER` 的 `~/.ssh/config`），保留原有 `IdentityFile` 不被覆盖。
   - **GitHub HTTPS (`git clone https://github.com/...`)**：通过 `git config --system` 仅对 `github.com` 与 `gist.github.com` 配置 `socks5h://127.0.0.1:1080`，国内 Gitee、内部 GitLab 保持直连。
   - **Docker Hub (`docker pull`)**：自动检测 Docker 并写入 `/etc/systemd/system/docker.service.d/proxy.conf`（内含完整内网段与各大云厂商 `NO_PROXY`）。
   - **国内云内网与镜像站保护**：在 `route.rules` 与 `dns.rules` 中双保险放行 `tencentyun.com`、`myqcloud.com`、`mirrors.tencent.com`、`aliyuncs.com`、`mirrors.aliyun.com`、`myhuaweicloud.com`、`volces.com`、清华 / 中科大镜像站直连。
   - **终端临时代理开关**：安装 `/etc/profile.d/cnvps-proxy.sh`，提供 `proxy_on` / `proxy_off` / `proxy_status`，默认不污染全局 `HTTP_PROXY`（防止影响国内 `apt`/`pip`/云监控组件）。

---

## 三、命令行参数参考

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--sub-url <url>` | 读取 `SUB_URL` 或复用 `/etc/sing-box/sub.env` | 指定 `sing-box` JSON 订阅地址 |
| `--port <port>` | `1080` | 本地回环混合代理端口（HTTP + SOCKS5） |
| `--api-port <port>` | `19091` | 本地回环 Clash API 端口 |
| `--with-ssh` / `--no-ssh` | 开启 | 是否配置 GitHub SSH SOCKS5 `ProxyCommand` |
| `--with-git` / `--no-git` | 开启 | 是否配置 Git 对 `github.com` / `gist.github.com` 的 HTTPS 代理 |
| `--with-docker` / `--no-docker` | 自动检测 | 是否配置 Docker 守护进程代理 |
| `--no-restart-docker` | 仅配置变更时重启 | 写入 Docker `proxy.conf` 但不重启运行中的 Docker |
| `--global-env` | 关闭 | 在 `/etc/profile.d/cnvps-proxy.sh` 中默认导出全局 `HTTP_PROXY` |
| `--force-upgrade-singbox` | 关闭 | 即使当前版本 `>= 1.14.4` 也重新校验并安装固定版 |
| `--skip-test` | 关闭 | 跳过安装完成后的第 `[6/6]` 步端到端验收 |
| `--non-interactive` | 关闭 | 无交互自动化模式（需提供 `SUB_URL` 或已有 `/etc/sing-box/sub.env`） |
| `--uninstall` | - | 彻底移除托管服务、定时器与 SSH / Git / Docker 代理配置块 |

---

## 四、安装后日常运维命令（`cnvps-proxy`）

```bash
cnvps-proxy status          # 查看服务、定时器、版本、端口与当前自动选中的最优节点
cnvps-proxy nodes           # 查看订阅内全部节点及 Clash API 实测延迟
cnvps-proxy test            # 一键验收 GitHub (HTTPS/SSH)、Docker Hub、Google 与出口 IP
cnvps-proxy sync --force    # 立即从上游拉取最新订阅并校验重启
cnvps-proxy logs 50         # 查看最近 50 行 sing-box 运行日志
cnvps-proxy restart         # 重启 sing-box.service
```

临时让当前终端的 `curl` / `pip` / `npm` 等命令走代理：

```bash
source /etc/profile.d/cnvps-proxy.sh
proxy_on      # 开启当前会话代理
proxy_status  # 查看状态
proxy_off     # 关闭当前会话代理
```

### 更换订阅源

只需重跑一键命令并传入新的 `SUB_URL`，脚本会自动更新 `/etc/sing-box/sub.env`（`0600`）、清理旧 `cache.db`、校验新配置并无损切换：

```bash
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<new-node>:<port>/s/sing-box-desktop/<hash>" bash -s -- --non-interactive --no-restart-docker
```

---

## 五、本机落盘文件清单

| 路径 | 权限 | 用途 |
|---|---|---|
| `/usr/local/bin/sing-box` | `0755` | 固定版 `sing-box` 二进制（v1.14.4） |
| `/etc/sing-box/sub.env` | `0600` | 订阅地址与端口配置（仅 root 可读） |
| `/etc/sing-box/config.json` | `0600` | 适配后的无头服务端运行配置 |
| `/usr/local/bin/sing-box-sub-sync.sh` | `0755` | 原子拉取、适配、校验与回滚脚本 |
| `/usr/local/bin/cnvps-proxy` | `0755` | 运维与体检 CLI |
| `/etc/systemd/system/sing-box.service` | `0644` | 后台常驻 + 重启自启单元 |
| `/etc/systemd/system/sing-box-sub-sync.{service,timer}` | `0644` | 每日自动订阅同步定时器 |
| `/etc/systemd/system/docker.service.d/proxy.conf` | `0644` | Docker 代理配置（如本机已装 Docker） |
| `/etc/profile.d/cnvps-proxy.sh` | `0644` | `proxy_on` / `proxy_off` / `proxy_status` 快捷函数 |
