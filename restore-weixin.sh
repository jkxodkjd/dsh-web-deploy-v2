#!/usr/bin/env bash
# =============================================================
#  微信插件 + 登录态 恢复脚本（重装后一键还原）
#
#  用法： bash restore-weixin.sh
#  从 FTP 下载最新备份，解压还原插件本体 + 登录凭据，
#  重启 dsh web 后微信直接在线，无需重装、无需重新扫码。
# =============================================================
set -u

FTP_HOST="ftpupload.net"
FTP_PORT="21"
FTP_USER="${FTP_USER:-YOUR_FTP_USER}"
FTP_PASS="${FTP_PASS:-YOUR_FTP_PASSWORD}"
FTP_DIR="/文件传输/dsh-weixin-backup"
RETRY="6"

AUTH="$FTP_USER:$FTP_PASS"
BASE="ftp://$FTP_HOST:$FTP_PORT${FTP_DIR%/}/"
TMPDIR="/tmp"

log() { echo "[$(date +%H:%M:%S)] $*"; }

ftp_list() {
  local i out
  for i in $(seq 1 "$RETRY"); do
    out=$(curl -sS --connect-timeout 15 --max-time 40 --list-only -u "$AUTH" "$BASE" 2>/dev/null)
    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
    log "    列目录重试 $i/$RETRY ..."; sleep 3
  done
  return 1
}

ftp_get() {
  local remote="$1" out="$2" i
  for i in $(seq 1 "$RETRY"); do
    if curl -sS --connect-timeout 15 --max-time 180 -u "$AUTH" -o "$out" "$remote" 2>/dev/null && [ -s "$out" ]; then
      return 0
    fi
    log "    下载重试 $i/$RETRY ..."; sleep 3
  done
  return 1
}

log "列出微信备份..."
LIST=$(ftp_list) || { log "❌ 无法访问 FTP"; exit 1; }

LATEST=$(printf '%s\n' "$LIST" | grep -E '^dsh-weixin-[0-9]{8}-[0-9]{6}\.tar\.gz$' | sort | tail -1)
[ -z "$LATEST" ] && { log "❌ 未找到微信备份"; exit 1; }
log "最新备份：$LATEST"

ftp_get "$BASE$LATEST" "$TMPDIR/$LATEST" || { log "❌ 下载失败"; exit 1; }

log "解压还原插件+登录态 ..."
tar xzf "$TMPDIR/$LATEST" -C "$HOME" 2>/dev/null || { log "❌ 解压失败"; exit 1; }

log "✅ 微信插件+登录态已还原。重启 dsh web 即自动在线，无需重扫码。"
rm -f "$TMPDIR/$LATEST"
