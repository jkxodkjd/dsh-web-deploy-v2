#!/usr/bin/env bash
# =============================================================
#  自动清理内存(磁盘)脚本 🧹
#
#  背景：沙箱根分区很小（约 1.1G），磁盘一满就会被重置，
#        之前 dsh/ngrok 全被清空就是这个原因。
#  作用：每隔 CHECK_INTERVAL 秒检查一次磁盘，使用率超过
#        THRESHOLD 时自动清理「安全可再生的无用文件」，
#        绝不触碰关键内容（聊天记录/配置/工具本体/项目）。
#
#  用法：
#    后台常驻： nohup bash clean-mem.sh > /tmp/clean-mem.log 2>&1 &
# =============================================================
set -u

# ===================== 配置区 =====================
THRESHOLD="80"          # 磁盘使用率超过此值(%)才触发清理
CHECK_INTERVAL="300"    # 检查间隔（秒），默认 5 分钟
CLEAN_BUN="0"           # 是否清理 bun 缓存(95M)？1=清理 0=保留
                        # 默认 0，因为 bun 是预装工具，保守起见先保留
# ==================================================

# ---- 白名单：这些路径绝对不删（关键内容） ----
PROTECT_PATHS=(
  "/home/user/.dsh"                       # 聊天记录 + 配置
  "/home/user/workspace"                  # 项目工作区
  "/home/user/Documents"                  # 文档工作区
  "/opt/node-v24.9.0-linux-x64"           # node 24 本体
  "/opt/node24"                           # node 软链
  "/usr/local/pnpm-global/global"         # dsh 本体依赖
  "/usr/local/bin"                        # dsh/ngrok/cloudflared 二进制
  "/tmp/dsh-web-deploy"                   # 部署脚本仓库
  "/tmp/la_shi"                           # 拉屎脚本工作目录
)

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

usage() {
  df / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5}'
}

is_protected() {
  local p
  for p in "${PROTECT_PATHS[@]}"; do
    case "$1" in
      "$p"|"$p"/*) return 0 ;;
    esac
  done
  return 1
}

clean_once() {
  local freed=0
  log "── 触发清理，磁盘使用率 $(usage)% ──"

  # 1) npm 缓存
  if [ -d "$HOME/.npm" ]; then
    du -sh "$HOME/.npm" 2>/dev/null | awk '{print "  清 npm 缓存:",$1}'
    npm cache clean --force 2>/dev/null
  fi

  # 2) pnpm 缓存（可重新生成）
  if [ -d "$HOME/.cache/pnpm" ]; then
    du -sh "$HOME/.cache/pnpm" 2>/dev/null | awk '{print "  清 pnpm 缓存:",$1}'
    rm -rf "$HOME/.cache/pnpm" 2>/dev/null
  fi

  # 3) 冗余 pnpm store（dsh 实际用的是 global/5/.pnpm）
  if [ -d /usr/local/pnpm-global/store ]; then
    du -sh /usr/local/pnpm-global/store 2>/dev/null | awk '{print "  清冗余 pnpm store:",$1}'
    rm -rf /usr/local/pnpm-global/store 2>/dev/null
  fi

  # 4) /tmp 临时文件（跳过白名单）
  if [ -d /tmp ]; then
    local item
    for item in /tmp/* /tmp/.[!.]*; do
      [ -e "$item" ] || continue
      is_protected "$item" && continue
      case "$(basename "$item")" in
        clean-mem.log|la_shi.log|backup-chat.log|ngrok.log|dsh-web.log|cloudflared.log) continue ;;
      esac
      if [ -f "$item" ]; then
        rm -f "$item" 2>/dev/null
      elif [ -d "$item" ] && [ -z "$(find "$item" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        rmdir "$item" 2>/dev/null
      fi
    done
    log "  已清理 /tmp 临时文件（已跳过仓库/日志/工作目录）"
  fi

  # 5) apt 缓存
  apt-get clean 2>/dev/null
  rm -rf /var/cache/apt/archives/*.deb 2>/dev/null

  # 6) 可选：bun 缓存
  if [ "$CLEAN_BUN" = "1" ] && [ -d "$HOME/.bun" ]; then
    du -sh "$HOME/.bun" 2>/dev/null | awk '{print "  清 bun 缓存:",$1}'
    rm -rf "$HOME/.bun" 2>/dev/null
  fi

  log "── 清理完成，磁盘使用率 $(usage)%，可用 $(df -h / | awk 'NR==2{print $4}') ──"
}

log "自动清理脚本启动：阈值 ${THRESHOLD}%，检查间隔 ${CHECK_INTERVAL}s"
log "当前磁盘使用率 $(usage)%，可用 $(df -h / | awk 'NR==2{print $4}')"

while true; do
  U="$(usage)"
  if [ -n "$U" ] && [ "$U" -ge "$THRESHOLD" ]; then
    clean_once
  fi
  sleep "$CHECK_INTERVAL"
done
