#!/bin/bash
# dsh 存活守护 + 自动恢复 + 邮件通知 + 双隧道/备份任务看护
# 由 systemd 常驻运行；也可 nohup bash dsh-watchdog.sh & 手动运行

set -u

PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export HOME="${DSH_WEB_HOME:-$PROJ_DIR/.home}"
export DSH_HOME="${DSH_HOME:-$HOME/.dsh}"
export PATH="$PROJ_DIR/.runtime/node24/bin:$PROJ_DIR/.runtime/npm-global/bin:$PROJ_DIR/.runtime/bin:/usr/local/node/bin:/usr/local/bin:/usr/bin:/bin"

DOMAIN="stowing-work-perpetual.ngrok-free.dev"
NGROK_AUTHTOKEN="3N9PqPTbGy0torp7LTIO5N246DF_32krjv4Zv2DdQAyCvjSP1"
CHECK_INTERVAL="${CHECK_INTERVAL:-60}"

LOG="/tmp/dsh-watchdog.log"
DSH_LOG="/tmp/dsh-web.log"
CF_LOG="/tmp/cloudflared.log"
NGROK_LOG="/tmp/ngrok.log"
BACKUP_LOG="/tmp/backup-chat.log"
WEIXIN_LOG="/tmp/backup-weixin.log"
PORT="8080"

LAST_TOKEN=""
CF_DOMAIN=""
NG_BAD=0
CF_BAD=0
CF_RETRY_AFTER=0

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

send_mail() {
  local token="$1"
  python3 << PYEOF
import smtplib, ssl
from email.mime.text import MIMEText
from email.header import Header
try:
    body = "你的 dsh 已自动恢复，最新链接：\n\nhttps://stowing-work-perpetual.ngrok-free.dev/?token=${token}\n\n守护脚本已自动拉起服务。"
    msg = MIMEText(body, "plain", "utf-8")
    msg["Subject"] = Header("dsh 已自动恢复（最新链接）", "utf-8")
    msg["From"] = "skykk1@126.com"
    msg["To"] = "1144738218@qq.com, 2231577447@qq.com"
    ctx = ssl.create_default_context()
    s = smtplib.SMTP_SSL("smtp.126.com", 465, timeout=30, context=ctx)
    s.login("skykk1@126.com", "TC78sSMwC7mb4fPh")
    s.sendmail("skykk1@126.com", ["1144738218@qq.com","2231577447@qq.com"], msg.as_string())
    s.quit()
    print("MAIL_OK")
except Exception as e:
    print("MAIL_FAIL", e)
PYEOF
}

cf_domain() {
  grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | grep -v 'api\.' | tail -1 | sed -E 's#https?://##'
}

port_pid() {
  ss -tlnp 2>/dev/null | grep ":$PORT " | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2
}

# 连续 3 次探测（间隔 5s）全部失败才判定无响应。
# 单次 5s 超时会把模型长请求期间的瞬时卡顿误判为宕机，而重启 dsh 会更换访问 token，
# 用户手上的链接立刻失效，因此这里做去抖。
dsh_down() {
  local i code
  for i in 1 2 3; do
    code=$(curl -s -o /dev/null --max-time 8 -w '%{http_code}' "http://127.0.0.1:$PORT/" 2>/dev/null)
    if [ -n "$code" ] && [ "$code" != "000" ]; then
      return 1
    fi
    [ "$i" -lt 3 ] && sleep 5
  done
  return 0
}

# 隧道活着 = 公网域名能返回任意 HTTP 状态；502/503/504/无响应 视为链路断
public_ok() {
  local code
  code=$(curl -s -o /dev/null --max-time 20 -H 'ngrok-skip-browser-warning: 1' -L -w '%{http_code}' "$1" 2>/dev/null)
  # 隧道失联时 Cloudflare 返回 530、ngrok 返回 502/504；无响应为空/000
  case "$code" in
    ""|"000"|5[0-9][0-9]) return 1 ;;
    *) return 0 ;;
  esac
}

# Cloudflare 快速隧道：进程退出/限流时不要每分钟硬试。实测连续重建会触发
# "quick tunnel provisioning failed with status 429"，此时等 15 分钟再试。
cf_try() {
  local now; now="$(date +%s)"
  if [ "$now" -lt "$CF_RETRY_AFTER" ]; then
    return 0
  fi
  start_cloudflared
  if [ -z "$CF_DOMAIN" ]; then
    CF_RETRY_AFTER=$(( now + 900 ))
    log "Cloudflare 隧道没建起来（多为 quick tunnel 429 限流），15 分钟内不再重试；ngrok 入口不受影响"
  else
    CF_RETRY_AFTER=0
  fi
}

start_cloudflared() {
  log "cloudflared 未运行，启动 Cloudflare 隧道"
  pkill -x cloudflared 2>/dev/null || true
  sleep 1
  : > "$CF_LOG"
  nohup cloudflared tunnel --url "http://127.0.0.1:$PORT" --no-autoupdate > "$CF_LOG" 2>&1 &
  local i
  for i in $(seq 1 30); do
    sleep 2
    CF_DOMAIN="$(cf_domain)"
    [ -n "$CF_DOMAIN" ] && break
  done
  if [ -n "$CF_DOMAIN" ]; then
    log "Cloudflare 隧道: $CF_DOMAIN"
  else
    log "Cloudflare 隧道启动后未拿到 URL"
  fi
}

start_ngrok() {
  log "ngrok 未运行，启动固定域名隧道"
  pkill -x ngrok 2>/dev/null || true
  sleep 1
  mkdir -p "$HOME/.config/ngrok"
  ngrok config add-authtoken "$NGROK_AUTHTOKEN" >/dev/null 2>&1 || true
  nohup ngrok http "$PORT" --url "https://$DOMAIN" --log stdout > "$NGROK_LOG" 2>&1 &
  sleep 8
}

start_dsh() {
  local args=(web --host 127.0.0.1 --port "$PORT" --no-open --public-url "https://$DOMAIN/")
  [ -n "$CF_DOMAIN" ] && args+=(--trusted-host "$CF_DOMAIN")
  args+=(--trusted-host "$DOMAIN")
  log "启动 dsh web（trusted-host: ${CF_DOMAIN:-无} $DOMAIN）"
  cd "$PROJ_DIR" || exit 1
  : > "$DSH_LOG"
  nohup dsh "${args[@]}" > "$DSH_LOG" 2>&1 &
  sleep 12
}

start_backup() {
  log "backup-chat.sh 未运行，启动聊天备份"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-chat.sh" >> "$BACKUP_LOG" 2>&1 &
  sleep 1
}

start_weixin_backup() {
  log "backup-weixin.sh 未运行，启动微信备份"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-weixin.sh" >> "$WEIXIN_LOG" 2>&1 &
  sleep 1
}

CF_DOMAIN="$(cf_domain)"
CUR_TOKEN=$(grep -oE 'token=[A-Za-z0-9_-]+' "$DSH_LOG" 2>/dev/null | tail -1 | sed 's/token=//')
LAST_TOKEN="${CUR_TOKEN:-}"

log "守护启动，每 ${CHECK_INTERVAL}s 检查一次（PID $$）"

while true; do
  # 1. cloudflared（带 15 分钟退避，避免撞 quick tunnel 的 429 限流）
  if ! pgrep -x cloudflared >/dev/null; then
    cf_try
  else
    CF_DOMAIN="$(cf_domain)"
    if [ -z "$CF_DOMAIN" ]; then
      log "cloudflared 在跑但日志中没有可用 URL，重启"
      cf_try
    fi
  fi

  # 2. dsh（端口 + HTTP 响应 + 是否信任当前 Cloudflare 域名）
  DSH_PID="$(port_pid)"
  if [ -z "$DSH_PID" ]; then
    log "$PORT 端口无监听，启动 dsh"
    start_dsh
  elif dsh_down; then
    log "dsh 连续 3 次探测无响应，重启（pid $DSH_PID）"
    kill "$DSH_PID" 2>/dev/null || true
    sleep 3
    kill -0 "$DSH_PID" 2>/dev/null && kill -9 "$DSH_PID" 2>/dev/null
    start_dsh
  else
    DSH_CMD=$(tr '\0' ' ' < "/proc/$DSH_PID/cmdline" 2>/dev/null)
    if [ -n "$CF_DOMAIN" ] && [[ "$DSH_CMD" != *"--trusted-host $CF_DOMAIN"* ]]; then
      # 只为 Cloudflare 临时域名变化而重启 dsh 的代价太大：dsh 一重启就换访问 token，
      # 用户手里的链接立刻失效；而 *.trycloudflare.com 在国内常被 DNS 污染（实测
      # 223.5.5.5 / 119.29.29.29 直接 NXDOMAIN），它只是备用入口。因此这里只记日志。
      # ngrok 固定域名在冷启动时已由 start_dsh 写入 --trusted-host，主入口不受影响。
      log "提示：Cloudflare 新域名 $CF_DOMAIN 未在 dsh 信任列表内（不重启 dsh，避免换 token；ngrok 入口正常）"
    fi
  fi

  # 3. ngrok
  if ! curl -s --max-time 5 http://127.0.0.1:4040/api/tunnels 2>/dev/null | grep -q "$DOMAIN"; then
    start_ngrok
  fi

  # 3.5 公网入口真实可达性自检（本机进程活着不等于隧道能连到 ngrok/CF 边缘）
  if public_ok "https://$DOMAIN/"; then
    NG_BAD=0
  else
    NG_BAD=$((NG_BAD + 1))
    log "ngrok 公网入口探测失败（连续 $NG_BAD 次）"
    if [ "$NG_BAD" -ge 2 ]; then
      log "重启 ngrok 隧道（固定域名不变，不会换 token）"
      start_ngrok; NG_BAD=0
    fi
  fi
  if [ -n "$CF_DOMAIN" ]; then
    if public_ok "https://$CF_DOMAIN/"; then
      CF_BAD=0
    else
      CF_BAD=$((CF_BAD + 1))
      log "Cloudflare 公网入口探测失败（连续 $CF_BAD 次）"
      if [ "$CF_BAD" -ge 3 ]; then
        cf_try; CF_BAD=0
      fi
    fi
  fi

  # 4. backup-chat
  if ! pgrep -f "backup-chat.sh" >/dev/null; then
    start_backup
  fi

  # 4b. backup-weixin
  if ! pgrep -f "backup-weixin.sh" >/dev/null; then
    start_weixin_backup
  fi

  # 4c. dsh-keeper（全守护；systemd 已保证其存活，这里兜底）
  if ! pgrep -f "dsh-keeper.sh" >/dev/null; then
    log "dsh-keeper.sh 未运行，启动全守护"
    cd "$PROJ_DIR" || exit 1
    nohup bash "$PROJ_DIR/dsh-keeper.sh" >> /tmp/dsh-keeper.log 2>&1 &
  fi

  # 5. token 变化邮件通知
  CUR_TOKEN=$(grep -oE 'token=[A-Za-z0-9_-]+' "$DSH_LOG" 2>/dev/null | tail -1 | sed 's/token=//')
  if [ -n "$CUR_TOKEN" ] && [ "$CUR_TOKEN" != "$LAST_TOKEN" ]; then
    log "token 变化，发送邮件"
    send_mail "$CUR_TOKEN" >> "$LOG" 2>&1
    LAST_TOKEN="$CUR_TOKEN"
  fi

  sleep "$CHECK_INTERVAL"
done
