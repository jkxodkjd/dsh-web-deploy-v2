# dsh web 部署包（双隧道冗余 + 自动备份/恢复 + 磁盘守护）

DeepSeek Harness（dsh）浏览器 UI 的一键部署、自动备份恢复、磁盘守护工具包。针对「小磁盘沙箱 / 重装丢失」场景设计，重装后跑两个恢复脚本即可完全还原，无需重新扫码、无需重装插件。

## 目录结构

| 文件 | 作用 |
| --- | --- |
| `deploy.sh` | 一键部署：恢复配置 → 写凭证 → 建工作区 → 起双隧道 → 启动 dsh → 输出链接 |
| `backup-chat.sh` | 聊天记录 + 配置 实时备份（常驻） |
| `restore-chat.sh` | 聊天记录 + 配置 一键恢复 |
| `backup-weixin.sh` | 微信插件 + 登录态 备份（常驻） |
| `restore-weixin.sh` | 微信插件 + 登录态 一键恢复 |
| `clean-mem.sh` | 磁盘使用率守护，超阈值自动清理（常驻） |
| `la_shi.sh` | 拉屎脚本（趣味演示：定时生成/删除文件） |
| `config/cordis.patch.yml` | dsh profile 补丁（权限、模型、工作区） |
| `config/credentials.yaml` | 凭证快照（模型 API Key + 浏览器会话） |
| `.gitignore` | 忽略 `*.log`、`*.bak` |

---

## 快速开始（全新环境）

```bash
# 前置：node24 + pnpm + dsh + ngrok + cloudflared 已装好（见下方「环境依赖」）
bash deploy.sh
```

跑完会打印两个访问链接（Cloudflare + ngrok，共用同一个 token），任选一个打开即可。

---

## 环境依赖

| 依赖 | 说明 |
| --- | --- |
| Node.js v24 | 路径固定 `/opt/node24/bin`（`deploy.sh` 的 `PATH` 写死了这一项） |
| pnpm | 全局装 `@deepseek-ai/dsh` 用 |
| dsh | `dsh web` 本体，命令需在 `PATH` 中 |
| ngrok | 固定域名隧道（`deploy.sh` 隧道②） |
| cloudflared | 临时隧道（`deploy.sh` 隧道①，可选，失败会降级单隧道） |

---

## 脚本详解

### 1. `deploy.sh` — 一键部署

**功能**：分 7 步把 dsh web 拉起来，并同时建立两条隧道。

执行步骤：

1. 恢复 dsh 配置：`config/cordis.patch.yml` → `~/.dsh/profiles/web/cordis.patch.yml`
2. 写入凭证：生成 `~/.dsh/.credentials.yaml`（写入 `TELEAI_API_KEY`，权限 600）
3. 创建默认工作区目录：`<DOCS_DIR>/deepseek-harness/default-workspace`
4. 启动隧道① Cloudflare 临时隧道（最多重试 12 次；拿不到 URL 就降级为单隧道）
5. 启动隧道② ngrok 固定域名
6. 启动 dsh web（`--trusted-host` 同时信任两个域名）
7. 输出访问链接（两个链接共用同一个 token）

**配置区（脚本顶部）**：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `NGROK_AUTHTOKEN` | （敏感，见脚本顶部） | ngrok 账号 token |
| `NGROK_DOMAIN` | `stowing-work-perpetual.ngrok-free.dev` | ngrok 固定域名 |
| `TELEAI_API_KEY` | （敏感，见脚本顶部） | 模型 API Key |
| `TELEAI_BASE` | `https://api-maas.teleai.com.cn/v1` | 模型网关 |
| `MODEL_ID` | `xing4.1-preview` | 模型名 |
| `DOCS_DIR` | `/home/user/Documents` | 工作区 Documents 根目录 |
| `PORT` | `8080` | 后端端口 |

---

### 2. `backup-chat.sh` — 聊天记录实时备份（常驻）

**功能**：每隔 `INTERVAL` 秒把 `~/.dsh` 里「真正的聊天记录 + 配置」打包上传到 FTP。**排除 `node_modules`**（可重装的技能依赖），避免大包刷爆磁盘。重装后由 `restore-chat.sh` 一键还原。

**用法**：

```bash
# 后台常驻
nohup bash backup-chat.sh > /tmp/backup-chat.log 2>&1 &
# 只备份一次
INTERVAL=0 bash backup-chat.sh
```

**配置区（脚本顶部）**：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `FTP_HOST` | `ftpupload.net` | FTP 主机 |
| `FTP_PORT` | `21` | FTP 端口 |
| `FTP_USER` | `if0_42828787` | FTP 账号 |
| `FTP_PASS` | （敏感，见脚本顶部） | FTP 密码 |
| `FTP_DIR` | `/文件传输/dsh-chat-backup` | 远程备份目录 |
| `INTERVAL` | `60` | 备份间隔（秒），`0` = 只跑一次 |
| `KEEP_LOCAL` | `3` | 本地 `/tmp` 保留最近 N 份 |
| `KEEP_REMOTE` | `3` | 远程 FTP 保留最近 N 份 |
| `RETRY` | `6` | 单次操作最大重试次数 |

**打包规则**：`~/.dsh` 全量，排除 `node_modules`、`*.log`、`*.tmp`。

---

### 3. `restore-chat.sh` — 聊天记录一键恢复

**功能**：从 FTP 下载最新一份 `dsh-backup-*.tar.gz`，解压覆盖 `~/.dsh`，重启 dsh web 即恢复历史聊天记录。

**用法**：

```bash
bash restore-chat.sh
```

**配置区**：与 `backup-chat.sh` 一致（`FTP_HOST/PORT/USER/PASS/DIR`），`RETRY=8`。

---

### 4. `backup-weixin.sh` — 微信插件 + 登录态备份（常驻）

**功能**：把「微信连接插件本体 + 扫码登录凭据/状态」打包上传 FTP。重装后由 `restore-weixin.sh` 还原，**无需重装插件、无需重新扫码**。

**打包内容**：

- `.dsh/.credentials.yaml` — 登录 token
- `.dsh/integrations` — 账号绑定 + 同步游标
- `.dsh/profiles/web/node_modules/@xmanrui` — 插件本体
- `.dsh/profiles/web/.plugin-manager` — 插件安装记录

**用法**：

```bash
# 后台常驻
nohup bash backup-weixin.sh > /tmp/backup-weixin.log 2>&1 &
# 只跑一次
INTERVAL=0 bash backup-weixin.sh
```

**配置区（脚本顶部）**：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `FTP_HOST` | `ftpupload.net` | FTP 主机 |
| `FTP_PORT` | `21` | FTP 端口 |
| `FTP_USER` | `if0_42828787` | FTP 账号 |
| `FTP_PASS` | （敏感，见脚本顶部） | FTP 密码 |
| `FTP_DIR` | `/文件传输/dsh-weixin-backup` | 微信备份专用目录 |
| `INTERVAL` | `1800` | 备份间隔（秒），默认 30 分钟 |
| `KEEP_REMOTE` | `2` | FTP 保留最近 N 份 |
| `RETRY` | `6` | 单次操作最大重试次数 |

---

### 5. `restore-weixin.sh` — 微信插件 + 登录态恢复

**功能**：从 FTP 下载最新一份 `dsh-weixin-*.tar.gz`，解压还原插件本体 + 登录凭据，重启 dsh web 后微信直接在线。

**用法**：

```bash
bash restore-weixin.sh
```

**配置区**：`FTP_DIR=/文件传输/dsh-weixin-backup`，`RETRY=6`。

---

### 6. `clean-mem.sh` — 磁盘守护（常驻）

**功能**：每隔 `CHECK_INTERVAL` 秒检查一次磁盘使用率，超过 `THRESHOLD` 时自动清理「安全可再生的无用文件」，**绝不触碰关键内容**（聊天记录 / 配置 / 工具本体 / 项目）。

**用法**：

```bash
nohup bash clean-mem.sh > /tmp/clean-mem.log 2>&1 &
```

**配置区（脚本顶部）**：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `THRESHOLD` | `80` | 磁盘使用率超过此值(%)才触发清理 |
| `CHECK_INTERVAL` | `300` | 检查间隔（秒），默认 5 分钟 |
| `CLEAN_BUN` | `0` | 是否清理 bun 缓存(95M)，`1`=清理 `0`=保留 |

**白名单（绝不删除）**：

```
/home/user/.dsh                 # 聊天记录 + 配置
/home/user/workspace            # 项目工作区
/home/user/Documents            # 文档工作区
/opt/node-v24.9.0-linux-x64     # node 24 本体
/opt/node24                     # node 软链
/usr/local/pnpm-global/global   # dsh 本体依赖
/usr/local/bin                  # dsh/ngrok/cloudflared 二进制
/tmp/dsh-web-deploy             # 部署脚本仓库
/tmp/la_shi                     # 拉屎脚本工作目录
```

**清理项**：npm 缓存 → pnpm 缓存 → 冗余 pnpm store → `/tmp` 临时文件（跳过白名单和日志文件）→ apt 缓存 → 可选 bun 缓存。

---

### 7. `la_shi.sh` — 拉屎脚本（趣味演示）

**功能**：每 60 秒生成一个内容为「你好」的文件，累计 10 个后全部删除，然后重新开始，无限循环。

**用法**：

```bash
nohup bash la_shi.sh > /tmp/la_shi.log 2>&1 &
```

**配置区（脚本顶部）**：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `WORKDIR` | `/tmp/la_shi` | 文件生成目录 |
| `COUNT` | `10` | 每轮生成文件数 |
| `INTERVAL` | `60` | 生成间隔（秒） |

---

## 配置文件详解

### `config/cordis.patch.yml`

dsh profile 补丁，部署时被 `deploy.sh` 复制到 `~/.dsh/profiles/web/cordis.patch.yml`，内容包含：

- **完全权限**：`danger-full-access` + `approval: never`（永不询问）
- **模型提供方**：TeleAI 星辰（OpenAI 兼容网关 `https://api-maas.teleai.com.cn/v1`）
- **默认模型**：`xing4.1-preview`（contextWindow 131072）
- **默认工作区**：`<documentsDirectory>/deepseek-harness/default-workspace`

### `config/credentials.yaml`

凭证快照，`deploy.sh` 会读取其中的 `TELEAI_API_KEY` 重新生成到 `~/.dsh/.credentials.yaml`（`refs` 结构）。文件内还包含浏览器会话 grant（`client-connection/browser-session`）。

---

## 注意事项

- ⚠️ 脚本顶部**明文存有敏感信息**（FTP 密码、ngrok token、TeleAI API Key），建议将本仓库设为**私有仓库**。
- 聊天记录备份**故意排除 `node_modules`**，因为技能依赖可重装；只有微信插件单独走 `backup-weixin.sh`（因为需要保留登录态）。
- `clean-mem.sh` 的阈值默认 80%，因为沙箱根分区很小（约 1.1G），满了会触发重置。
- `deploy.sh` 的 Cloudflare 隧道可能因 429 限流失败，脚本会自动降级为 ngrok 单隧道，不影响使用。
