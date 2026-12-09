#!/usr/bin/env bash
# =============================================================
#  dsh 聊天记录恢复脚本（重装后一键还原）
#
#  用法： bash restore-chat.sh
#  自动下载最新备份并解压覆盖 ~/.dsh，重启 dsh web 即恢复。
# =============================================================
set -u

# ===================== 配置区（与 backup-chat.sh 一致） =====================
FTP_HOST="ftpupload.net"
FTP_PORT="21"
FTP_USER="${FTP_USER:-YOUR_FTP_USER}"
FTP_PASS="${FTP_PASS:-YOUR_FTP_PASSWORD}"
FTP_DIR="/文件传输/dsh-chat-backup"
RETRY="8"
# ===========================================================================

AUTH="$FTP_USER:$FTP_PASS"
BASE="ftp://$FTP_HOST:$FTP_PORT${FTP_DIR%/}/"
TMPDIR="/tmp"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# 带重试的列目录
ftp_list() {
  local i out
  for i in $(seq 1 "$RETRY"); do
    out=$(curl -sS --connect-timeout 15 --max-time 40 --list-only -u "$AUTH" "$BASE" 2>/dev/null)
    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
    log "    列目录重试 $i/$RETRY ..."
    sleep 3
  done
  return 1
}

# 带重试的下载
ftp_get() {
  local remote="$1" out="$2" i
  for i in $(seq 1 "$RETRY"); do
    if curl -sS --connect-timeout 15 --max-time 900 -C - -u "$AUTH" -o "$out" "$remote" 2>/dev/null && [ -s "$out" ] && gzip -t "$out" 2>/dev/null; then
      return 0
    fi
    gzip -t "$out" 2>/dev/null || rm -f "$out"
    log "    下载重试 $i/$RETRY ..."
    sleep 3
  done
  return 1
}

log "列出远程备份..."
LIST=$(ftp_list) || { log "❌ 无法访问 FTP，请检查网络/凭证"; exit 1; }

LATEST=$(printf '%s\n' "$LIST" | grep -E '^dsh-backup-[0-9]{8}-[0-9]{6}\.tar\.gz$' | sort | tail -1)
if [ -z "$LATEST" ]; then
  log "❌ 未找到备份文件（目录里没有 dsh-backup-*.tar.gz）"
  exit 1
fi
log "最新备份：$LATEST"

ftp_get "$BASE$LATEST" "$TMPDIR/$LATEST" || { log "❌ 下载失败"; exit 1; }

log "解压恢复 ~/.dsh ..."
tar xzf "$TMPDIR/$LATEST" -C "$HOME" 2>/dev/null || { log "❌ 解压失败"; exit 1; }

log "✅ 恢复完成。重启 dsh web 即可看到历史聊天记录。"
rm -f "$TMPDIR/$LATEST"
