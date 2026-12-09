#!/usr/bin/env bash
# =============================================================
#  微信插件 + 登录态 一键恢复脚本（从 Git 仓库还原，不依赖 FTP）
#
#  作用：
#    1. 用 npm 从公开 registry 安装微信插件 @xmanrui/dsh-im
#       （插件是公开 npm 包，无需把 66M 的 node_modules 塞进 git）
#    2. 从仓库里的文件恢复微信登录态（bot token / 账号绑定 / 同步游标）
#    3. 恢复 profile 配置（声明 bundles 加载插件）
#
#  重装沙箱后运行： bash install-weixin.sh
#  完成后重启 dsh web 即自动在线，无需重新扫码。
# =============================================================
set -u

# ===================== 配置区 =====================
PLUGIN_VERSION="5.12.0"      # 插件版本（npm 公开包）
NODE_BIN="/opt/node24/bin"    # node24 运行时路径
# ==================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTDSH="$HOME/.dsh"
PROFILE="$DOTDSH/profiles/web"
WX="$DOTDSH/integrations/dsh-weixin"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# 确保 node 环境
if [ -x "$NODE_BIN/node" ]; then
  export PATH="$NODE_BIN:$PATH"
fi
command -v npm >/dev/null 2>&1 || { log "❌ 找不到 npm，请先安装 node24"; exit 1; }

log "1/4 准备 profile 目录..."
mkdir -p "$PROFILE"

log "2/4 恢复 profile 配置（bundles 声明 + 插件版本）..."
for f in package.json cordis.patch.yml cordis.yml; do
  [ -f "$SCRIPT_DIR/config/profile-web/$f" ] && cp "$SCRIPT_DIR/config/profile-web/$f" "$PROFILE/$f"
done

log "3/4 npm 安装插件 @xmanrui/dsh-im@$PLUGIN_VERSION ..."
cd "$PROFILE" || exit 1
npm install "@xmanrui/dsh-im@$PLUGIN_VERSION" --no-audit --no-fund --loglevel=error \
  || { log "❌ 插件安装失败"; exit 1; }
log "✅ 插件安装完成"

log "4/4 恢复微信登录态..."
mkdir -p "$WX/accounts"
[ -f "$SCRIPT_DIR/dsh-weixin/config.json" ]    && cp "$SCRIPT_DIR/dsh-weixin/config.json" "$WX/config.json"
[ -f "$SCRIPT_DIR/dsh-weixin/workspaces.json" ] && cp "$SCRIPT_DIR/dsh-weixin/workspaces.json" "$WX/workspaces.json"
cp -r "$SCRIPT_DIR/dsh-weixin/accounts/." "$WX/accounts/" 2>/dev/null
[ -f "$SCRIPT_DIR/config/credentials.yaml" ]   && cp "$SCRIPT_DIR/config/credentials.yaml" "$DOTDSH/.credentials.yaml"
chmod 600 "$DOTDSH/.credentials.yaml" 2>/dev/null
log "✅ 登录态恢复完成"

log "全部完成。重启 dsh web 即自动在线，无需重新扫码。"
