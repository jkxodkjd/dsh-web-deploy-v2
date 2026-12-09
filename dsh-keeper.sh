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

LOG="/tmp/dsh-keeper.log"
DSH_LOG="/tmp/dsh-web.log"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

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
  cd "$PROJ_DIR" || exit 1
  : > "$DSH_LOG"
  nohup dsh web --host 127.0.0.1 --port "$PORT" --no-open \
    --public-url "https://$DOMAIN/" --trusted-host "$DOMAIN" >> "$DSH_LOG" 2>&1 &
  sleep 12
}

start_backup() {
  log "⚠️  backup-chat.sh 未运行，启动聊天备份"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-chat.sh" >> /tmp/backup-chat.log 2>&1 &
}

start_weixin() {
  log "⚠️  backup-weixin.sh 未运行，启动微信备份"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/backup-weixin.sh" >> /tmp/backup-weixin.log 2>&1 &
}

start_clean() {
  log "⚠️  clean-mem.sh 未运行，启动磁盘守护"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/clean-mem.sh" >> /tmp/clean-mem.log 2>&1 &
}

start_watchdog() {
  log "⚠️  dsh-watchdog.sh 未运行，启动存活守护"
  cd "$PROJ_DIR" || exit 1
  nohup bash "$PROJ_DIR/dsh-watchdog.sh" >> /tmp/dsh-watchdog.log 2>&1 &
}

log "🔧 keeper 启动，每 ${INTERVAL}s 检查一轮（PID $$）"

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

  sleep "$INTERVAL"
done
