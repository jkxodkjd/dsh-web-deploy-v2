#!/bin/bash
# =============================================================
#  dsh 全守护（keeper）：常驻后台，由 systemd 托管（重启也运行）
#
#  检查项（每 KEEPER_INTERVAL 秒一轮）：
#    1. dsh web（端口 8080 + HTTP 响应）—— 挂了立刻拉起
#    2. backup-chat.sh   —— 没运行就启动
#    3. backup-weixin.sh —— 没运行就启动
#    4. clean-mem.sh     —— 没运行就启动
#    5. dsh-watchdog.sh  —— 没运行就启动
#
#  隧道（ngrok / cloudflared）由 dsh-watchdog.sh 负责，
#  通知邮件由 dsh-notify.timer 负责，keeper 与它们分工互补。
#  la_shi.sh 是整蛊演示脚本，故意不自动启动。
# =============================================================
set -u

PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export HOME="${DSH_WEB_HOME:-$PROJ_DIR/.home}"
export DSH_HOME="${DSH_HOME:-$HOME/.dsh}"
export PATH="$PROJ_DIR/.runtime/node24/bin:$PROJ_DIR/.runtime/npm-global/bin:$PROJ_DIR/.runtime/bin:/usr/local/node/bin:/usr/local/bin:/usr/bin:/bin"

DOMAIN="stowing-work-perpetual.ngrok-free.dev"
PORT="8080"
INTERVAL="${KEEPER_INTERVAL:-30}"

# ===================== 邮件通知配置 =====================
EMAIL_TO="1144738218@qq.com,2231577447@qq.com"
SMTP_SERVER="smtp.126.com"
SMTP_PORT="465"
SMTP_USER="skykk1@126.com"
SMTP_PASS="TC78sSMwC7mb4fPh"
MAIL_COOLDOWN="300"   # 同类事件最短通知间隔（秒），防抖动刷屏
# ========================================================

LOG="/tmp/dsh-keeper.log"
DSH_LOG="/tmp/dsh-web.log"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

declare -A NOTIFY_LAST   # 事件冷却记录（declare 必须在使用前）

# 变动通知邮件：key=事件类型（冷却去重），subject/body=内容
notify() {
  local key="$1" subject="$2" body="$3"
  local now last
  now=$(date +%s)
  last="${NOTIFY_LAST[$key]:-0}"
  if [ $((now - last)) -lt "$MAIL_COOLDOWN" ]; then
    return 0
  fi
  NOTIFY_LAST[$key]=$now
  python3 - "$SMTP_SERVER" "$SMTP_PORT" "$SMTP_USER" "$SMTP_PASS" "$EMAIL_TO" "$subject" "$body" <<'PYEOF'
import sys, smtplib
from email.mime.text import MIMEText
from email.header import Header
from email.utils import formataddr
server, port, user, pwd, to, subject, body = sys.argv[1:8]
msg = MIMEText(body, "plain", "utf-8")
msg["Subject"] = Header(subject, "utf-8")
msg["From"] = formataddr(("dsh keeper", user))
msg["To"] = to
s = smtplib.SMTP_SSL(server, int(port), timeout=20)
s.login(user, pwd)
s.sendmail(user, [x.strip() for x in to.split(",")], msg.as_string())
s.quit()
PYEOF
  log "📧 已发通知邮件：$subject"
}

port_pid() {
  ss -tlnp 2>/dev/null | grep ":$PORT " | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2
}

# dsh 是否无响应：2 次快速探测（间隔 3s）都失败才判定，避免长请求期间误判
dsh_down() {
  local i code
  for i in 1 2; do
    code=$(curl -s -o /dev/null --max-time 8 -w '%{http_code}' "http://127.0.0.1:$PORT/" 2>/dev/null)
    if [ -n "$code" ] && [ "$code" != "000" ]; then
      return 1
    fi
    [ "$i" -lt 2 ] && sleep 3
  done
  return 0
}

start_dsh() {
  log "❌ dsh web 未运行或无响应，立即拉起"
  notify "dsh" "【dsh keeper】dsh web 已被自动拉起" \
    "检测到 dsh web 未运行或无响应（端口 $PORT），已于 $(date '+%F %T') 自动重启。"
  cd "$PROJ_DIR" || exit 1
  : > "$DSH_LOG"
  nohup dsh web --host 127.0.0.1 --port "$PORT" --no-open \
    --public-url "https://$DOMAIN/" --trusted-host "$DOMAIN" >> "$DSH_LOG" 2>&1 &
  sleep 12
}

start_backup() {
  log "⚠️  backup-chat.sh 未运行，启动聊天备份"
  notify "chat" "【dsh keeper】backup-chat.sh 已被自动拉起" \
    "检测到聊天备份脚本未运行，已于 $(date '+%F %T') 自动启动。"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-chat.sh" >> /tmp/backup-chat.log 2>&1 &
}

start_weixin() {
  log "⚠️  backup-weixin.sh 未运行，启动微信备份"
  notify "weixin" "【dsh keeper】backup-weixin.sh 已被自动拉起" \
    "检测到微信备份脚本未运行，已于 $(date '+%F %T') 自动启动。"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-weixin.sh" >> /tmp/backup-weixin.log 2>&1 &
}

start_clean() {
  log "⚠️  clean-mem.sh 未运行，启动磁盘守护"
  notify "clean" "【dsh keeper】clean-mem.sh 已被自动拉起" \
    "检测到磁盘守护脚本未运行，已于 $(date '+%F %T') 自动启动。"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/clean-mem.sh" >> /tmp/clean-mem.log 2>&1 &
}

start_watchdog() {
  log "⚠️  dsh-watchdog.sh 未运行，启动存活守护"
  notify "watchdog" "【dsh keeper】dsh-watchdog.sh 已被自动拉起" \
    "检测到存活守护脚本未运行，已于 $(date '+%F %T') 自动启动。"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/dsh-watchdog.sh" >> /tmp/dsh-watchdog.log 2>&1 &
}

start_chisel() {
  log "⚠️  chisel-ssh.sh 未运行，启动 SSH 通道"
  notify "chisel" "【dsh keeper】SSH 通道(chisel-ssh.sh)已被自动拉起" \
    "检测到 SSH 隧道脚本未运行，已于 $(date '+%F %T') 自动启动。"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/chisel-ssh.sh" >> /tmp/chisel-ssh.log 2>&1 &
  # 隧道 URL 是随机生成的，等脚本起来后把新 URL 补进邮件（用户看不到沙箱文件）
  sleep 22
  local url
  url=$(grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" /tmp/chisel-ssh.url 2>/dev/null | head -1)
  if [ -n "$url" ]; then
    notify "chisel-url" "【dsh keeper】SSH 通道新地址：$url" \
      "SSH 直连通道已就绪，在你的电脑上执行：

  chisel client --auth \"dshssh:K7mQp2Lv9Xw4Rt6B\" ${url#https://} 2222:localhost:22
  ssh -p 2222 root@localhost

（chisel 单文件程序：https://github.com/jpillora/chisel/releases）"
  fi
}

log "🔧 keeper 启动，每 ${INTERVAL}s 检查一轮（PID $$）"
notify "keeper" "【dsh keeper】全守护已启动" \
  "keeper 已启动（PID $$），每 ${INTERVAL}s 检查 dsh web 与全部常驻脚本，异常自动拉起并邮件通知。"

while true; do
  # 1) dsh web：端口无监听 或 HTTP 无响应 → 立刻拉起
  if [ -z "$(port_pid)" ] || dsh_down; then
    start_dsh
  fi

  # 2) 常驻脚本：没运行的全部拉起
  pgrep -f "backup-chat.sh"   >/dev/null || start_backup
  pgrep -f "backup-weixin.sh" >/dev/null || start_weixin
  pgrep -f "clean-mem.sh"     >/dev/null || start_clean
  pgrep -f "dsh-watchdog.sh"  >/dev/null || start_watchdog
  pgrep -f "chisel-ssh.sh"    >/dev/null || start_chisel

  sleep "$INTERVAL"
done
