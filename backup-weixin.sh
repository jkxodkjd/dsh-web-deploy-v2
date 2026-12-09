#!/usr/bin/env bash
# =============================================================
#  微信插件 + 登录态 备份脚本
#
#  作用：把「微信连接插件本体 + 扫码登录凭据/状态」打包上传到 FTP，
#        沙箱重装后运行 restore-weixin.sh 一键还原，
#        无需重新安装插件、无需重新扫码。
#
#  关键文件：
#    - profiles/web/node_modules/@xmanrui/dsh-im  插件本体(32M)
#    - .credentials.yaml                           登录 token
#    - integrations/dsh-weixin/*                   账号绑定 + 同步游标
#    - integrations/dsh-im/*                       群历史数据
#    - profiles/web/.plugin-manager/*              插件安装记录
#
#  用法：
#    后台常驻： nohup bash backup-weixin.sh > /tmp/backup-weixin.log 2>&1 &
#    只跑一次： INTERVAL=0 bash backup-weixin.sh
# =============================================================
set -u

# ===================== 配置区 =====================
FTP_HOST="ftpupload.net"
FTP_PORT="21"
FTP_USER="${FTP_USER:-YOUR_FTP_USER}"
FTP_PASS="${FTP_PASS:-YOUR_FTP_PASSWORD}"
FTP_DIR="/文件传输/dsh-weixin-backup"   # 微信备份专用目录
INTERVAL="1800"              # 备份间隔（秒），默认 30 分钟
KEEP_REMOTE="2"              # FTP 保留最近 N 份
RETRY="6"
# ==================================================

DOTDSH="$HOME/.dsh"
TMPDIR="/tmp"
AUTH="$FTP_USER:$FTP_PASS"
BASE="ftp://$FTP_HOST:$FTP_PORT${FTP_DIR%/}/"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# 远程清理：FTP 只保留最近 KEEP_REMOTE 份
# 注意：该 FTP 服务器不支持 curl 的 QUOT DELE（550），必须用 ftplib
remote_prune() {
  local keep="${KEEP_REMOTE:-2}"
  python3 - "$keep" << 'PYEOF' 2>/dev/null
import ftplib, sys
keep = int(sys.argv[1])
try:
    ftp = ftplib.FTP()
    ftp.connect('ftpupload.net', 21, timeout=30)
    import os as _os
    ftp.login(_os.environ.get('FTP_USER',''), _os.environ.get('FTP_PASS',''))
    ftp.cwd('/文件传输/dsh-weixin-backup/')
    files = sorted(f for f in ftp.nlst()
                   if f.startswith('dsh-weixin-') and f.endswith('.tar.gz'))
    for f in files[:-keep]:
        ftp.delete(f)
        print(f"  远程清理旧备份：{f}")
except Exception:
    pass
ftp.quit()
PYEOF
}

ftp_upload() {
  local src="$1" remote="$2" i
  for i in $(seq 1 "$RETRY"); do
    if curl -sS --connect-timeout 20 --max-time 200 -u "$AUTH" -T "$src" "$remote" 2>/dev/null; then
      return 0
    fi
    log "    上传重试 $i/$RETRY ..."
    sleep 5
  done
  return 1
}

do_backup() {
  local stamp fname remote size
  stamp="$(date +%Y%m%d-%H%M%S)"
  fname="dsh-weixin-$stamp.tar.gz"
  remote="$BASE$fname"

  tar czf "$TMPDIR/$fname" -C "$HOME" \
    .dsh/.credentials.yaml \
    .dsh/integrations \
    .dsh/profiles/web/node_modules/@xmanrui \
    .dsh/profiles/web/.plugin-manager 2>/dev/null \
    || { log "❌ 打包失败"; return 1; }

  size=$(du -h "$TMPDIR/$fname" | cut -f1)

  if ftp_upload "$TMPDIR/$fname" "$remote"; then
    log "✅ 微信备份成功 $fname ($size)"
  else
    log "❌ 备份失败 $fname"
  fi

  rm -f "$TMPDIR/$fname"
  remote_prune
}

if [ ! -d "$DOTDSH" ]; then
  log "❌ 找不到 $DOTDSH"
  exit 1
fi

log "微信插件+登录态备份启动：间隔 ${INTERVAL}s"
while true; do
  do_backup
  [ "${INTERVAL:-0}" = "0" ] && break
  sleep "$INTERVAL"
done
