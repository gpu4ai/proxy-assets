# 海外裸机与存量节点一键接入指南（`sh.gpu4.ai/proxy-ops`）

使用一条命令即可将 **全新海外裸机** 或 **已安装 `mack-a/v2ray-agent (sing-box)` 的存量 VPS** 接入 `gpu4ai/proxy-ops` 控制面，自动完成自托管规则集、多端订阅编译（Android / Desktop / ClashMeta / Shadowrocket）、TLS 自动续签感知与可选安全加固。

---

## 一、一行命令启动

### 1. 默认交互式向导（推荐 — 零凭据落入 Shell 历史）

```bash
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash
```

### 2. 无交互自动化（适用于已装好 `sing-box` 与订阅的节点）

```bash
# 方式 A：通过入网密钥由 API 自动注册本机专属只读 Deploy Key（推荐，密钥不落盘）
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash

# 方式 B：复用只读 GitHub Fine-Grained PAT
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash

# 方式 C：无交互接入并顺带开启仅防火墙加固（不改 SSH）
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash -s -- --non-interactive --harden-firewall-only
```

---

## 二、6 步全流程说明（`[1/6]` .. `[6/6]`）

### `[1/6]` 6 态环境检测与裸机 `vasma` 引导
引导脚本自动识别当前 VPS 状态，避免误伤存量环境：

| 识别状态 | 判定条件 | 自动动作 |
|---|---|---|
| `ALREADY_ONBOARDED` | 已接入 `proxy-ops` | 直接同步并刷新配置 |
| `SINGBOX_READY` | 已装 `sing-box` 且已有订阅盐与本地订阅 | 秒跳过 `vasma`，直接进入控制面接入 |
| `SINGBOX_NO_SUB` | 已装 `sing-box` 但未初始化订阅 | 引导进入 `vasma` 执行 `7 -> 6` 生成订阅 |
| `SINGBOX_PARTIAL` / `BARE` | 全新裸机或未装完 | 预检 TTY / SELinux / 备份残留 `/root/install.sh` → 拉取 `vasma` → 两轮交互引导 |
| `XRAY_PRIMARY` | 仅装了 Xray 核心 | 拒绝静默覆盖，保护现有节点不中断 |

- **双来源拉取防删库**：默认 `--vasma-source auto`，优先从上游 `mack-a/v2ray-agent` 拉取并通过 6 项完整性校验；若上游 404 / 不可达，自动降级至 `gpu4ai/proxy-assets` 固定镜像包（`vasma-bundle.tar.gz` + `decoy-site-html9.zip`，均校验 SHA256），并自动传递 `--upstream-mode mirror` 给 `bootstrap.sh`。
- **裸机两轮向导提示**：
  - **第 1 轮**：在 `vasma` 菜单选 **`1. 安装`** → 选择 **`sing-box`** 核心 → 按提示绑定域名与端口。
  - **第 2 轮**（若尚未生成订阅）：选 **`7. 订阅管理`** → **`6. 生成订阅`**，完成后退出菜单自动接续 `proxy-ops`。

### `[2/6]` 配置私有仓库只读凭据
若本机尚未保存凭据，交互向导提供 3 选 1：
1. **API 自动注册只读 Deploy Key（推荐）**：输入一次 `ENROLL_SECRET`，本机自动生成 Ed25519 密钥对并调用 `POST https://sh.gpu4.ai/proxy-ops/enroll` 自动绑定 `read_only: true` Deploy Key。
2. **粘贴只读 GitHub PAT**：保存至 `/etc/proxy-ops/repo.token`（`0600`）。
3. **手动复制公钥到 GitHub**：打印公钥等待确认后自动验证 `ssh -T git@github.com`。

### `[3/6]` 同步控制面与 `[4/6]` 自托管资产编译验收
- 克隆或 fast-forward 拉取控制面至 `/opt/proxy-ops`。
- 自动拉取 `.srs`、ClashMeta 规则/Geo 数据库与 `metacubexd` 面板至本机 Nginx 静态目录（彻底脱离第三方 `gh-proxy.com` / `jsdelivr`）。
- 编译服务端与多端订阅配置，通过 `sing-box check` + `nginx -t` + `healthcheck --full` 全量验收后启用 `proxy-ops-watch.path`、`proxy-ops-drift.timer`、`proxy-ops-sync.timer`。

### `[5/6]` 可选安全加固（严格在业务验收通过之后）
交互菜单提供 3 个选项（默认 `[3]` 暂跳过，避免忘记开云防火墙）：
- `[1]` 完整安全加固：默认拒绝无关端口 + 自动放行代理/伪装站端口 + **保留 SSH `22` 并新增 `2223`**（限速 `10/min` + 180 秒自动回滚）
- `[2]` 仅启用防火墙（不修改 SSH 配置）
- `[3]` 暂跳过（稍后随时 `sudo proxy-ops harden plan` 预览再开启）

### `[6/6]` 输出多端订阅与日常入口
输出本机全部订阅地址，日常运维直接运行：

```bash
sudo proxy-ops              # 打开中文交互式控制面板
sudo proxy-ops status       # 查看节点、证书、防火墙、住宅分流状态卡片
sudo proxy-ops show-subs    # 查看全平台订阅链接
sudo proxy-ops check        # 运行全量健康检查
```

---

## 三、主要 CLI 参数

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--vasma-source <auto\|upstream\|mirror>` | `auto` | `vasma` 拉取来源（默认上游优先 + 验证镜像兜底） |
| `--skip-vasma` | 关闭 | 跳过裸机 `vasma` 引导 |
| `--skip-harden` | 关闭 | 跳过第 `[5/6]` 步安全加固提示 |
| `--harden-firewall-only` | 关闭 | 启用仅防火墙加固（支持 `--non-interactive`） |
| `--harden-ssh-port <port>` | `2223` | 附加 SSH 监听端口（需为 `1024..65535`） |
| `--node-id <id>` / `--node-label <name>` | 自动检测 | 自定义节点标识与显示名称 |
| `--ipv6-mode <auto\|ipv4_only\|dual_stack>` | `auto` | 出口 IPv6 策略 |
| `--upgrade-singbox` | 关闭 | 强制升级 `sing-box` 到固定版本 |
| `--non-interactive` | 关闭 | 无交互自动化模式 |
