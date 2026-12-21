# `https://sh.gpu4.ai/cnvps/` — 受限区域 (CN) VPS 网络与 GitHub 一键打通方案

面向中国大陆及受限网络区域的 Linux 云主机（腾讯云、阿里云、华为云、火山引擎等，支持 `amd64` / `arm64`），通过**一行 Bash 命令**完成：

1. **免直连 GitHub 的 `sing-box` 内核安装**：优先通过 `https://sh.gpu4.ai/cnvps/bin/` Cloudflare 边缘镜像流式下载固定版本 `sing-box v1.14.4`（严格校验 SHA256），自动回退 GitHub Releases。
2. **无头云主机安全的回环代理（绝不劫持宿主机路由）**：自动拉取您的 `sing-box` JSON 订阅，剥离桌面端 `tun` 入站，替换为仅监听本地回环的 `mixed` 混合代理（HTTP + SOCKS5，默认 `127.0.0.1:1080`），零 SSH 断连风险。
3. **永久后台运行 + 重启自启 + 每日自动同步**：
   - 加固 `sing-box.service`（`After=network-online.target`、`Restart=always`、`ExecStartPre=sing-box check`、`enabled` 开机自启）。
   - 配置每日自动同步定时器 `sing-box-sub-sync.timer`（`Persistent=true`，上游节点端口/规则更新自动同步，失败自动保留 LKG 配置并回滚；更换上游域名时自动清理过期 `cache.db`）。
   - 自动将 `urltest` 测速周期调优为 `3m`（多协议故障自动秒切）。
4. **精准打通 GitHub（SSH + HTTPS）与 Docker Hub，保留国内云内网直连**：
   - **GitHub SSH**：自动适配发行版安装 OpenBSD `nc` (`-X 5 -x`) 或 `ncat` (`--proxy-type socks5`)，以幂等托管块写入 `~/.ssh/config`（优先匹配 `ProxyCommand`，不破坏已有 `IdentityFile`）。
   - **GitHub HTTPS**：`git config --system` 仅对 `github.com` / `gist.github.com` 走 `socks5h://127.0.0.1:1080`，国内 Gitee / 内网 GitLab 保持直连。
   - **Docker Hub**：自动检测 Docker 并写入 `/etc/systemd/system/docker.service.d/proxy.conf`（附带完整内网段与腾讯云/阿里云/华为云/火山引擎 `NO_PROXY`）。
   - **国内云内网与镜像站保护**：`route` 与 `dns` 双重放行 `tencentyun.com`、`myqcloud.com`、`aliyuncs.com`、`myhuaweicloud.com`、`volces.com`、清华/中科大镜像站直连。
   - **终端快捷切换**：安装 `/etc/profile.d/cnvps-proxy.sh`（默认不污染全局 `HTTP_PROXY`），需要时随时 `proxy_on` / `proxy_off` / `proxy_status`。

---

## 一行命令使用方式

### 1. 交互式向导（推荐 — 隐藏输入订阅链接，不留历史记录）
```bash
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo bash
```

### 2. 全自动一行命令（适合批量初始化 / 自动化）
```bash
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<你的节点>:<端口>/s/sing-box-desktop/<hash>" bash
```

*(也可直接用目录短地址 `https://sh.gpu4.ai/cnvps/` 或 `https://sh.gpu4.ai/cnvps`。)*

---

## 常用参数

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--sub-url <url>` | 读取 `SUB_URL` / `/etc/sing-box/sub.env` | 指定 `sing-box` JSON 订阅地址 |
| `--port <port>` | `1080` | 本地回环混合代理端口（HTTP + SOCKS5） |
| `--api-port <port>` | `19091` | 本地回环 Clash API 端口 |
| `--no-ssh` / `--no-git` / `--no-docker` | 自动开启 | 跳过对应组件的代理配置 |
| `--http-proxy` / `--https-proxy` / `--socks-proxy` | 无 | 把已有 HTTP/HTTPS/SOCKS 代理写到 Docker、GitHub HTTPS，以及（仅 SOCKS）GitHub SSH |
| `--proxy-only` | 关闭 | 只应用上述代理。不安装 sing-box，不改默认路由，不改 sshd |
| `--no-restart-docker` | 重启（仅配置变更时） | 写入 Docker 代理配置但不重启容器引擎 |
| `--global-env` | 关闭 | 额外在 `/etc/profile.d/cnvps-proxy.sh` 中默认开启全局代理环境变量 |
| `--non-interactive` | 关闭 | 无交互模式（需传入 `SUB_URL` 或已有 `/etc/sing-box/sub.env`） |
| `--uninstall` | - | 干净移除托管服务、定时器与 SSH/Git/Docker 代理块 |

---

## 安装后日常运维命令 (`cnvps-proxy`)

```bash
cnvps-proxy status        # 查看服务、定时器、本地端口与当前选中的最优节点组
cnvps-proxy nodes         # 查看订阅内全部节点及 Clash API 实测延迟
cnvps-proxy test          # 一键体检 GitHub (HTTPS/SSH)、Docker Hub、Google 与出口 IP
cnvps-proxy sync --force  # 立即拉取最新订阅并校验重启
cnvps-proxy logs 50       # 查看最近 50 行 sing-box 日志
```
