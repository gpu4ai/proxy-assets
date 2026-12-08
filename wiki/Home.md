# gpu4ai Proxy Infrastructure Wiki

欢迎使用 **gpu4ai 代理基础设施运维知识库**。本 Wiki 汇总了两大核心场景的**一行命令标准化落地方法**、安全加固策略与日常排障手册：

```mermaid
flowchart LR
    A["海外代理节点 (sing-box + nginx)"] -->|"自托管订阅 & .srs 资产"| B["终端设备 (Android / Desktop / ClashMeta)"]
    A -->|"HTTPS 订阅同步 (每日定时)"| C["受限区 CN 云主机 (127.0.0.1:1080)"]
    C -->|"SSH / HTTPS (SOCKS5)"| D["GitHub"]
    C -->|"HTTP_PROXY + NO_PROXY"| E["Docker Hub"]
    F["https://sh.gpu4.ai/"] -->|"边缘脚本 & sing-box 镜像"| A
    F -->|"免直连 GitHub 引导"| C
```

---

## 高频场景速查

| 场景 | 目标机器 | 一行命令 | 详细文档 |
|---|---|---|---|
| **受限区 VPS 打通 GitHub & Docker** | 中国大陆云主机（腾讯 / 阿里 / 华为 / 火山等） | `curl -fsSL https://sh.gpu4.ai/cnvps/install \| sudo bash` | [[CN-VPS-One-Line-Proxy]] |
| **海外裸机 / 存量节点一键部署代理** | 全新海外 VPS 或已装 `v2ray-agent` 的节点 | `curl -fsSL https://sh.gpu4.ai/proxy-ops/install \| sudo bash` | [[Bare-VPS-Onboarding]] |
| **VPS 网络与 SSH 防锁死安全加固** | 已接入 `proxy-ops` 的海外代理节点 | `sudo proxy-ops harden plan` → `sudo proxy-ops harden apply` | [[VPS-Security-Hardening]] |
| **故障诊断、升级与应急回滚** | 全部节点 | `cnvps-proxy test` / `sudo proxy-ops check` | [[Troubleshooting-and-Operations]] |

---

## `https://sh.gpu4.ai/` 统一入口总表

所有脚本均部署在 Cloudflare Workers 自定义域名 `sh.gpu4.ai` 上，启用严格白名单、流式 `#!` / gzip 魔数校验与 `X-Robots-Tag: noindex, nofollow`：

| URL | 用途 | 备注 |
|---|---|---|
| `https://sh.gpu4.ai/cnvps/install` | 受限区 VPS 一键部署 `sing-box` 客户端 + GitHub / Docker 代理 | 别名：`/cnvps`、`/cnvps/`、`/cnvps/install.sh` |
| `https://sh.gpu4.ai/cnvps/bin/sing-box-1.14.4-linux-amd64.tar.gz` | `sing-box v1.14.4` (`amd64`) 边缘流式镜像 | 国内免直连 GitHub 下载，客户端强校验 SHA256 |
| `https://sh.gpu4.ai/cnvps/bin/sing-box-1.14.4-linux-arm64.tar.gz` | `sing-box v1.14.4` (`arm64`) 边缘流式镜像 | 支持 ARM 云主机 |
| `https://sh.gpu4.ai/proxy-ops/install` | 海外裸机 / 存量节点一键引导（`vasma` + `proxy-ops` + 可选加固） | 别名：`/proxy-ops`、`/proxy-ops/install.sh` |
| `POST https://sh.gpu4.ai/proxy-ops/enroll` | 自动为新节点签发严格只读的 GitHub Deploy Key | 需 `ENROLL_SECRET` 鉴权 |

---

## 导航目录

1. [[CN-VPS-One-Line-Proxy|受限区 VPS 一键打通 GitHub 与 Docker（sh.gpu4.ai/cnvps）]]
2. [[Bare-VPS-Onboarding|海外裸机与存量节点一键接入指南（sh.gpu4.ai/proxy-ops）]]
3. [[VPS-Security-Hardening|VPS 防锁死网络防火墙与 SSH 安全加固手册]]
4. [[Troubleshooting-and-Operations|日常运维、vasma 升级策略与常见故障排查]]
