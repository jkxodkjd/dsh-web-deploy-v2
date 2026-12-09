#!/usr/bin/env bash
# =============================================================
#  dsh 聊天记录实时备份脚本（防沙箱重装丢失）
#
#  原理：每隔 N 秒把 ~/.dsh 里「真正的聊天记录 + 配置」打包上传到 FTP。
#        node_modules（可重装的技能依赖）不参与备份，避免 28M 大包刷爆磁盘。
#        重装后运行 restore-chat.sh 一键还原。
#
#  用法：
#    1) 后台常驻：  nohup bash backup-chat.sh > /tmp/backup-chat.log 2>&1 &
#    2) 只备份一次： INTERVAL=0 bash backup-chat.sh
# =============================================================
set -u

# ===================== 配置区 =====================
FTP_HOST="ftpupload.net"
FTP_PORT="21"
FTP_USER="if0_42828787"
FTP_PASS="a2231577447"
FTP_DIR="/文件传输/dsh-chat-backup"   # 远程备份目录
INTERVAL="60"                # 备份间隔（秒）；0 = 只跑一次
KEEP_LOCAL="3"               # 本地 /tmp 保留最近 N 份
KEEP_REMOTE="3"              # 远程 FTP 保留最近 N 份
RETRY="6"                    # 单次操作最大重试次数
# ==================================================

BACKUP_ROOT="$HOME/.dsh"
TMPDIR="/tmp"
AUTH="$FTP_USER:$FTP_PASS"
BASE="ftp://$FTP_HOST:$FTP_PORT${FTP_DIR%/}/"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# 远程清理：FTP 只保留最近 KEEP_REMOTE 份备份
remote_prune() {
  local keep="${KEEP_REMOTE:-3}"
  command -v python3 >/dev/null 2>&1 || return 0
  # 必须加总超时：实测 ftp.nlst() 在 FTP 链路卡住时能阻塞十几分钟，
  # 把整条 60s 备份循环一起拖死（12:41-12:55 就没有出包）。
  timeout 90 python3 - "$AUTH" "$BASE" "$keep" << 'PYEOF'
import ftplib, sys, re
from urllib.parse import urlparse
auth, base, keep = sys.argv[1], sys.argv[2], int(sys.argv[3])
user, _, pwd = auth.partition(":")
p = urlparse(base)
try:
    ftp = ftplib.FTP()
    ftp.connect(p.hostname, p.port or 21, timeout=25)
    ftp.sock.settimeout(25)
    ftp.login(user, pwd)
    path = p.path.lstrip("/")
    if path:
        ftp.cwd(path)
    files = [f for f in ftp.nlst() if re.match(r"^dsh-backup-\d{8}-\d{6}\.tar\.gz$", f)]
    files.sort()
    for f in (files[:-keep] if len(files) > keep else []):
        ftp.delete(f)
    ftp.quit()
except Exception:
    pass
PYEOF
}

# 带重试的上传（FTP 偶发超时，重试即可成功）
ftp_upload() {
  local src="$1" remote="$2" i
  for i in $(seq 1 "$RETRY"); do
    if curl -sS --connect-timeout 15 --max-time 300 -u "$AUTH" -T "$src" "$remote" 2>/dev/null; then
      return 0
    fi
    log "    上传重试 $i/$RETRY ..."
    sleep 3
  done
  return 1
}

do_backup() {
  local stamp fname remote size
  # 文件名用 Asia/Shanghai，与 FTP 上已有备份的命名一致，否则按名称排序会被 remote_prune 当成旧包删掉
  stamp="$(TZ=Asia/Shanghai date +%Y%m%d-%H%M%S)"
  fname="dsh-backup-$stamp.tar.gz"
  remote="$BASE$fname"

  # 1) 打包 ~/.dsh，排除 node_modules（可重装）和临时文件
  tar czf "$TMPDIR/$fname" -C "$(dirname "$BACKUP_ROOT")" \
    --exclude='node_modules' \
    --exclude='*.log' --exclude='*.tmp' \
    "$(basename "$BACKUP_ROOT")" 2>/dev/null || { log "❌ 打包失败"; return 1; }

  size=$(du -h "$TMPDIR/$fname" | cut -f1)

  # 2) 上传（带重试）
  if ftp_upload "$TMPDIR/$fname" "$remote"; then
    log "✅ 备份成功 $fname ($size)"
  else
    log "❌ 备份失败 $fname（已重试 $RETRY 次）"
  fi

  # 3) 清理本地旧包
  ls -1t "$TMPDIR"/dsh-backup-*.tar.gz 2>/dev/null | tail -n +"$((KEEP_LOCAL+1))" | xargs -r rm -f

  # 4) 远程只保留最近 KEEP_REMOTE 份
  remote_prune
}

if [ ! -d "$BACKUP_ROOT" ]; then
  log "❌ 找不到 $BACKUP_ROOT（dsh 尚未运行）"
  exit 1
fi

log "开始备份：间隔 ${INTERVAL}s，目标 ${FTP_HOST}${FTP_DIR}（排除 node_modules）"
while true; do
  do_backup
  [ "${INTERVAL:-0}" = "0" ] && break
  sleep "$INTERVAL"
done
