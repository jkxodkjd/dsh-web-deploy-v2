# SECRETS.md — 凭证说明

本仓库**公开**但内含真实凭证（FTP 密码、ngrok token、模型 API Key、SMTP 密码），
按仓库所有者决定**不脱敏**直接入库。请勿分享仓库链接。

## 凭证位置一览

| 凭证 | 在哪个脚本/文件里 | 用途 |
| --- | --- | --- |
| FTP 账号密码（`if0_42828787`） | `backup-chat.sh`、`backup-weixin.sh`、`restore-chat.sh`、`restore-weixin.sh` 配置区 | 聊天备份 + 微信备份的上传/下载通道 |
| ngrok authtoken | `deploy.sh`、`dsh-watchdog.sh` 配置区 | 固定域名隧道 `stowing-work-perpetual.ngrok-free.dev` |
| TELEAI_API_KEY（模型 Key） | `deploy.sh` 配置区、`config/credentials.yaml` | dsh 调用模型的 Key |
| SMTP（`skykk1@126.com`） | `dsh-watchdog.sh`、`dsh-keeper.sh` 内嵌 Python、`notify-link.sh` 读 `.secrets/smtp.env` | watchdog / keeper / notify-link 的通知邮件 |
| chisel 隧道认证（`dshssh` / `K7mQp2Lv9Xw4Rt6B`） | `chisel-ssh.sh` | SSH 直连通道的隧道凭证（配合随机 trycloudflare URL 使用） |
| 微信机器人登录态 | `dsh-weixin/accounts/**/state.json`、`dsh-weixin/config.json`、`dsh-weixin/workspaces.json` | 机器人会话状态（按所有者决定不加密入库） |
| 微信机器人 bot token | `config/credentials.yaml`（`DSH_WEIXIN_BOT_TOKEN_*`） | 当前账号 `wx_5a36c857a1d5f5b20651b166` 的 bot token |

## 修改凭证

直接改对应脚本顶部「配置区」即可，改完重启对应服务生效：

```bash
systemctl restart dsh-web.service    # watchdog（内含 ngrok/SMTP 凭证）
systemctl restart dsh-keeper.service # keeper
systemctl restart dsh-notify.service # 链接心跳
```
