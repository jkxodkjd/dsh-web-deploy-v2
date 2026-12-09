# SECRETS.md — 凭证清单

本仓库**公开**，脚本中所有真实凭证已替换为环境变量占位符。
部署前按本清单导出对应环境变量，脚本即自动读取。

## 凭证对照表

| 占位符（脚本里） | 真实值来源 | 用途 | 泄露后果 |
| --- | --- | --- | --- |
| `YOUR_FTP_USER` / `YOUR_FTP_PASSWORD` | FTP 服务商后台（账号 `if0_42828787` 一类） | 聊天备份 + 微信备份的上传/下载通道 | 备份被删/篡改/泄露 |
| `YOUR_NGROK_TOKEN` | ngrok 账号 Settings → API | 固定域名隧道 `stowing-work-perpetual.ngrok-free.dev` | 隧道被劫持 |
| `YOUR_MODEL_API_KEY` | 模型网关（TELEAI_BASE）后台 | dsh 调用模型的 Key | 账单被盗刷 |
| `SMTP_USER` / `SMTP_PASS` | 126 邮箱后台开启 SMTP 服务得到 | watchdog / notify-link 的通知邮件 | 邮箱被冒发邮件 |

## 部署时导出示例

```bash
export FTP_USER="..." FTP_PASS="..."
export NGROK_AUTHTOKEN="..."
export TELEAI_API_KEY="..."
export SMTP_USER="..." SMTP_PASS="..."
```

## 注意事项

- 脚本读取顺序：脚本内默认值（占位符）→ 环境变量。已脱敏的脚本在环境变量存在时自动使用真实值。
- `notify-link.sh` 另有自己的 SMTP 配置文件路径 `.secrets/smtp.env`（不入仓库），格式：
  ```bash
  SMTP_USER="..."
  SMTP_PASS="..."
  ```
- **`dsh-weixin/state.json` 是唯一原样入库的敏感文件**（微信机器人登录态，按仓库所有者决定不加密）。
  它仅是机器人账号的会话状态；若仓库被他人拿到并恢复，机器人会以该状态上线——
  请勿在公开仓库中照抄此做法，个人私有仓库则无此顾虑。
- 建议：即使本仓库公开，也不要把 `.secrets/`、FTP 密码、模型 Key 写进任何会提交的文件。
