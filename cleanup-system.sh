#!/usr/bin/env bash
# =============================================================
#  系统瘦身清理脚本
#
#  作用：删除沙箱里用不到的系统库/文档/语言包/无用 Python 包等，
#        给磁盘腾空间。
#
#  注意：
#    - 在「全新容器」里跑，能实实在在减少磁盘占用；
#    - 在已运行的 overlay2 环境里跑，文件会被 whiteout 标记，
#      但不会释放底层镜像层的空间（Docker overlay 机制）。
#
#  用法： bash cleanup-system.sh
# =============================================================
set -u

log() { echo "[$(date +%H:%M:%S)] $*"; }

log "开始清理系统冗余文件..."

# ---- 1. 软件文档 / man 手册（无人看）----
if [ -d /usr/share/doc ]; then
  rm -rf /usr/share/doc && log "✅ 已删 /usr/share/doc"
fi
if [ -d /usr/share/man ]; then
  rm -rf /usr/share/man && log "✅ 已删 /usr/share/man"
fi

# ---- 2. locale 语言包（只保留 en / zh）----
if [ -d /usr/share/locale ]; then
  cd /usr/share/locale
  ls | grep -viE '^(en|zh)' | while read -r d; do rm -rf "$d"; done
  log "✅ locale 已清理，剩余: $(ls | tr '\n' ' ')"
  cd - >/dev/null
fi

# ---- 3. apt 的 nodejs 库（dsh 用 node24，这套用不上）----
if [ -d /usr/share/nodejs ]; then
  rm -rf /usr/share/nodejs && log "✅ 已删 /usr/share/nodejs"
fi

# ---- 4. 无用的 Python 包（playwright / pandas）----
for pkg in \
  /usr/local/lib/python3.13/dist-packages/playwright \
  /usr/local/lib/python3.13/dist-packages/playwright-*.dist-info \
  /usr/local/lib/python3.13/dist-packages/pandas \
  /usr/local/lib/python3.13/dist-packages/pandas-*.dist-info; do
  if compgen -G "$pkg" >/dev/null 2>&1; then
    rm -rf $pkg && log "✅ 已删 $pkg"
  fi
done

# ---- 5. OpenClaw/MCP 生态工具（未使用时可删）----
# 包本体
if [ -d /usr/local/lib/node_modules/mcporter ]; then
  rm -rf /usr/local/lib/node_modules/mcporter && log "✅ 已删 mcporter"
fi
if [ -d /usr/local/lib/node_modules/clawhub ]; then
  rm -rf /usr/local/lib/node_modules/clawhub && log "✅ 已删 clawhub"
fi
# 残留的 bin 符号链接
for f in /usr/local/bin/mcporter /usr/local/bin/clawhub /usr/local/bin/clawdhub; do
  if [ -L "$f" ] || [ -e "$f" ]; then
    rm -f "$f" && log "✅ 已删残留命令 $f"
  fi
done

log "清理完成。当前磁盘：$(df -h / | tail -1 | awk '{print $4" 可用 ("$5" 已用)"}')"
