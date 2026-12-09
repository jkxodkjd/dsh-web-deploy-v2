# dsh web 部署工具包（当前环境版本）

DeepSeek Harness（dsh）浏览器 UI 的一键部署、自动备份恢复、双隧道冗余、存活守护工具包。
本仓库是**当前线上环境正在运行的脚本版本**（2026-12-09 快照），专为「小磁盘沙箱 / 重装丢失」场景设计：
重装后跑两个恢复脚本即可完全还原聊天记录、配置、微信插件与登录态，无需重新扫码、无需重装插件。

> ⚠️ 本仓库为**公开仓库**，内含真实凭证（FTP 密码、ngrok token、模型 API Key、SMTP 密码），
> 请勿把本仓库链接分享出去 —— 拿到仓库即拿到全部凭证。
> 唯一例外：`dsh-weixin/state.json`（微信机器人登录态）按仓库所有者决定**原样入库**，
> 它仅是机器人账号的会话状态，不含个人微信凭证。

---

## 目录结构

| 文件 | 作用 |
| --- | --- |
| `deploy.sh` | 一键部署：恢复配置 → 写凭证 → 建工作区 → 起双隧道 → 启动 dsh → 输出链接 |
| `backup-chat.sh` | 聊天记录 + 配置 实时备份（常驻，每 60s 一次，排除 node_modules） |
| `restore-chat.sh` | 聊天记录 + 配置 一键恢复（从 FTP 下载最新备份解压覆盖） |
| `backup-weixin.sh` | 微信插件 + 登录态 备份（常驻，每 30 分钟一次，11MB） |
| `restore-weixin.sh` | 微信插件 + 登录态 一键恢复（重启 dsh 后微信直接在线，免扫码） |
| `dsh-watchdog.sh` | 存活守护：每 60s 检查 cloudflared / dsh / ngrok + 三个备份任务，挂了自动拉起，token 变化自动发邮件 |
| `dsh-keeper.sh` | **全守护（最新）**：每 30s 检查 dsh web（端口+HTTP，挂了立刻拉起）+ 所有常驻脚本（watchdog/备份/磁盘守护）没运行的全部拉起；由 systemd 托管，重启也运行 |
| `clean-mem.sh` | 磁盘使用率守护，超 80% 自动清理可再生缓存，白名单保护关键内容 |
| `notify-link.sh` | 链接心跳通知：每小时实测可用链接并发邮件，防止拿旧链接反复试 |
| `la_shi.sh` | 趣味演示脚本（定时生成/删除文件） |
| `config/cordis.patch.yml` | dsh profile 补丁（权限、模型、工作区） |
| `dsh-weixin/` | 微信插件本体 + 登录态（config.json / workspaces.json / accounts/**/state.json） |
| `SECRETS.md` | 凭证清单：每个占位符对应哪个真实凭证、在哪里能找到 |
| `README-旧版.md` | 旧版本 README 留档（历史参考） |

---

## 快速开始（全新环境）

前置：Node.js v24 + pnpm + dsh + ngrok + cloudflared 已装好。

```bash
# 1) 按 SECRETS.md 导出凭证（脚本会自动读取）
export FTP_USER=... FTP_PASS=...
export NGROK_AUTHTOKEN=...
export TELEAI_API_KEY=...
export SMTP_USER=... SMTP_PASS=...

# 2) 一键部署
bash deploy.sh
```

跑完会打印两个访问链接（Cloudflare 临时隧道 + ngrok 固定域名，共用同一个 token），任选一个打开。

---

## 脚本详解

### 1. `deploy.sh` — 一键部署

分 7 步：恢复 dsh 配置 → 写入凭证 → 创建默认工作区 → 启动 Cloudflare 隧道（最多重试 12 次，拿不到 URL 自动降级为 ngrok 单隧道）→ 启动 ngrok 固定域名隧道 → 启动 dsh web（`--trusted-host` 同时信任两个域名）→ 输出访问链接。

配置区变量：`NGROK_AUTHTOKEN`、`NGROK_DOMAIN`（固定域名）、`TELEAI_API_KEY`、`TELEAI_BASE`（模型网关）、`MODEL_ID`、`DOCS_DIR`、`PORT`。

### 2. `backup-chat.sh` — 聊天记录实时备份（常驻）

每 `INTERVAL`（默认 60s）秒把 `~/.dsh` 打包上传 FTP。**故意排除 `node_modules`**（技能依赖可重装，避免大包刷爆磁盘）。远程只保留最近 `KEEP_REMOTE`（默认 3）份。

两个关键实现细节（踩过坑）：
- **文件名时间戳用 `TZ=Asia/Shanghai`**：与 FTP 上已有备份命名时区一致，否则按文件名排序时会被 `remote_prune` 误当旧包删掉。
- **远程清理用 Python `ftplib` 而非 curl**：该 FTP 服务器不支持 curl 的 `QUOT DELE`（返回 550），必须走 ftplib 的 `ftp.delete()`。

用法：`nohup bash backup-chat.sh > /tmp/backup-chat.log 2>&1 &`（常驻）或 `INTERVAL=0 bash backup-chat.sh`（只跑一次）。

### 3. `restore-chat.sh` — 一键恢复

从 FTP 列目录 → 下载最新 `dsh-backup-*.tar.gz`（带 8 次重试）→ 解压覆盖 `~/.dsh` → 重启 dsh web。聊天记录、配置、插件全回来。

### 4. `backup-weixin.sh` — 微信插件+登录态备份（常驻）

每 30 分钟把 `.dsh/integrations/dsh-weixin/`（插件本体 + 登录凭据）打包上传 FTP 专用目录 `/文件传输/dsh-weixin-backup/`。约 11MB。原理同上（ftplib 清理 + 时区命名）。

### 5. `restore-weixin.sh` — 微信一键恢复

从 FTP 下载最新微信备份 → 解压还原插件 + 登录凭据 → 重启 dsh web。**微信直接在线，无需重装插件、无需重新扫码。**

### 6. `dsh-watchdog.sh` — 存活守护（systemd 常驻）

每 `CHECK_INTERVAL`（默认 60s）检查五项，任何一项异常自动处理：

| 检查项 | 判定 | 自动动作 |
| --- | --- | --- |
| cloudflared | 进程不在 / 日志无可用 URL | 重启并等待新 URL |
| dsh web | 端口无监听 / 连续 3 次 HTTP 探测失败（去抖：单次超时不重启，避免长请求期间误判） | 杀进程重启 |
| dsh web | 未 `--trusted-host` 当前 Cloudflare 域名 | 重启 |
| ngrok | `/api/tunnels` 里没有固定域名 | 重启固定域名隧道 |
| backup-chat.sh | 进程不在 | 自动拉起 |
| backup-weixin.sh | 进程不在 | 自动拉起 |

另：dsh 重启会更换访问 token，token 变化时自动发邮件通知（SMTP 凭证走环境变量）。

> 历史教训：dsh web 重启会连带杀掉所有 nohup 子进程（微信备份曾因此停摆数小时），
> 所以 watchdog 必须看护**所有**备份任务，而不只看护聊天备份。

### 7. `dsh-keeper.sh` — 全守护（最新，由 systemd 托管）

每 30s 检查一轮，与 watchdog 分工互补：

| 检查项 | 判定 | 自动动作 |
| --- | --- | --- |
| dsh web | 端口 8080 无监听，或 2 次 HTTP 探测都失败（去抖防误判） | **立刻拉起** dsh web |
| backup-chat.sh / backup-weixin.sh / clean-mem.sh / dsh-watchdog.sh | 进程不在 | 全部自动拉起 |

- **变动邮件通知**：任何一项被检测到异常并自动拉起（以及 keeper 自身启动），立即发邮件到
  `1144738218@qq.com,2231577447@qq.com`（SMTP 配置在脚本顶部，同 watchdog 的 126 邮箱）。
  同类事件 5 分钟冷却去重，防抖动刷屏。

- **systemd 托管**（`dsh-keeper.service`，`Restart=always` + `enabled`）：机器重启后自动运行，
  这就是「重启也运行」的实现方式；watchdog 里也加了 keeper 看护兜底。
- 隧道（ngrok/cloudflared）由 watchdog 负责，通知邮件由 dsh-notify.timer 负责，keeper 不重复。
- la_shi.sh 是整蛊演示脚本，故意不自动启动。
- 实测：杀掉 clean-mem 和 backup-chat，30 秒内 keeper 全部自动拉回。

### 8. `clean-mem.sh` — 磁盘守护（常驻）

根分区很小（约 1.1G），满了会触发环境重置。使用率超阈值（默认 80%）时只清理可再生缓存（系统缓存、bun/pnpm 缓存等），白名单里的关键路径（`~/.dsh`、项目、工具本体）绝不触碰。

### 9. `notify-link.sh` — 链接心跳

由 systemd timer 每小时触发：实测当前 dsh / ngrok / cloudflared 链接可用性，把实测可用链接发邮件。兜底 watchdog 的「变化才通知」——长时间不重启时用户容易拿旧链接反复试。

### 10. `la_shi.sh` — 趣味演示

定时生成/删除文件的整蛊脚本，与生产无关，留档好玩。

---

## 常驻服务一览（systemd 托管，重启自动拉起）

| 服务 | 单元 | 内容 |
| --- | --- | --- |
| dsh-web | `dsh-web.service` | dsh-watchdog.sh（隧道 + dsh + 双备份看护 + keeper 看护） |
| dsh-keeper | `dsh-keeper.service` | dsh-keeper.sh（dsh web + 全部常驻脚本看护） |
| dsh-notify | `dsh-notify.timer`（每小时） | notify-link.sh 链接心跳邮件 |

---

## SSH 直连通道（chisel-ssh.sh）

在 dsh web UI 之外，从你自己的电脑直接 SSH 进沙箱（root，密码登录）：

```
chisel-ssh.sh  ──►  chisel server(127.0.0.1:8081, 带认证)
                      ▲
                      │ cloudflared 快速隧道（免费、无需账号）
                      ▼
                 https://<随机>.trycloudflare.com
                      ▲
        你电脑: chisel client --auth "dshssh:***" <URL> 2222:localhost:22
                      ▼
                 ssh -p 2222 root@localhost   # 密码 = 沙箱 root 密码
```

- **为什么不用 ngrok 第二条隧道**：免费 ngrok 账号只允许一个端点（主 dsh web 隧道占着，
  ERR_NGROK_334），所以 SSH 通道走 cloudflared 快速隧道。
- **URL 每次重启随机生成**：当前 URL 在沙箱内 `/tmp/chisel-ssh.url`（也打进日志
  `/tmp/chisel-ssh.log`）；keeper 拉起通道时会发邮件通知（邮件里让你看这个文件）。
- **限流注意**：trycloudflare 快速隧道有较严的创建频率限制（429），keeper 会自动重试，
  通常等几分钟即恢复。
- 本通道由 keeper 看护，掉线自动重建；chisel 隧道带 `--auth` 认证，URL 泄露也无法白嫖。

---

## 微信插件与登录态（本仓库新增入库内容）

```
dsh-weixin/
├── config.json          # 插件配置
├── workspaces.json      # 工作区绑定
└── accounts/
    └── wx_06f47eef1b1641a519592109/
        └── state.json   # 登录态：p2p 会话 ID、同步游标（getUpdatesBuf）、已见消息列表
```

- **双保险**：登录态同时存在于（a）FTP 聊天备份（每 60s，含整个 integrations 目录）、（b）FTP 微信专用备份（每 30min）、（c）本仓库。
- `state.json` 是**活的会话状态**：恢复后微信机器人直接在线；失效则需重新扫码。
- 恢复顺序建议：先 `restore-chat.sh`（整体还原），微信若未自动上线再跑 `restore-weixin.sh`。

---

## 凭证清单（重要）

见 [`SECRETS.md`](SECRETS.md)。要点：本仓库按所有者决定**不脱敏**，真实凭证直接写在脚本配置区：

| 凭证 | 在哪 | 泄露后果 |
| --- | --- | --- |
| FTP 账号（备份通道） | backup-*/restore-* 配置区 | 备份被删/篡改 |
| ngrok authtoken | deploy.sh / dsh-watchdog.sh | 隧道被劫持 |
| TELEAI_API_KEY（模型 Key） | deploy.sh / credentials.yaml | 账单被盗刷 |
| SMTP 邮箱密码 | dsh-watchdog.sh / .secrets/smtp.env | 邮箱被冒发邮件 |

---

## 常见问题（踩坑记录）

1. **FTP 速度慢（~12KB/s）**：3MB 备份约 4-5 分钟。曾测试换 axxpan 网盘 WebDAV（`pan.axxpan.com/dav`），被 Cloudflare 人机验证全面拦截（curl/无头浏览器/反检测浏览器/代理/8 种客户端 UA 全部 403），脚本化备份不可用，放弃。
2. **FTP 双向不稳定**：上传偶发成功但下载校验曾出现连接重置（5.5MB/11MB 中断）。所以恢复脚本都带多次重试。
3. **cloudflared 偶发 `Unauthorized: Tunnel not found`**：临时隧道的正常现象，watchdog 会自动重连；拿不到 URL 时 deploy.sh 自动降级 ngrok 单隧道。
4. **ngrok 心跳超时**：`heartbeat timeout, terminating session` 后自动重连，通常不影响使用。
5. **overlay 文件系统 `du` 虚高**：`du` 把底层镜像层和上层叠加重复计算，实际占用以 `df` 为准。
6. **Chromium 不能删**：office 技能渲染依赖它（libgallium/libLLVM 渲染链），磁盘清理脚本白名单已保护。

---

## 设计原则

- **数据双通道**：聊天记录/配置/登录态走 FTP（快、可自动清理旧份）+ 本 git 仓库（版本化）；
  登录态三处同时存在（FTP 聊天备份、FTP 微信备份、仓库）。
- **一切可重建**：node_modules、微信插件本体都能重装；真正不可再生的只有聊天记录和登录态。
- **去抖 + 白名单**：所有自动修复都先确认再动手；所有清理都有白名单保护。
