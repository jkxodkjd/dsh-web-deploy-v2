#!/bin/bash
# ============================================================================
#  chisel-ssh.sh —— SSH-over-ngrok 通道守护（沙箱侧）
# ----------------------------------------------------------------------------
#  原理：chisel server 监听 127.0.0.1:8081，经 ngrok 免费 HTTP 隧道暴露到公网；
#        你的电脑上运行 chisel client，把本地 2222 端口转发到沙箱 SSH(22)。
#        SSH 流量封装在 WebSocket 里穿过 ngrok，免费版可用（ngrok TCP 隧道要付费）。
#
#  你的电脑（Windows/Mac/Linux 均可）只需要 chisel 这一个单文件程序：
#    1) chisel client https://USER:PASS@XXXX.ngrok-free.dev 2222:localhost:22
#    2) ssh -p 2222 root@localhost        （密码登录，即沙箱 root）
#
#  本脚本由 dsh-keeper.sh 看护，掉了自动拉起。
# ============================================================================

PROJ_DIR="/data/shared/dsh-web-deploy"
CHISEL="/tmp/chisel"
CLOUDFLARED="/data/shared/dsh-web-deploy/.runtime/bin/cloudflared"
CHISEL_PORT="8081"
TUNNEL_LOG="/tmp/chisel-tunnel.log"
CHISEL_LOG="/tmp/chisel-server.log"
URL_FILE="/tmp/chisel-ssh.url"

# 隧道认证（chisel server --auth，客户端 URL 里带上）
TUN_USER="dshssh"
TUN_PASS="K7mQp2Lv9Xw4Rt6B"

export HOME=/root
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# 清理旧实例（按进程名精确匹配，避免误伤）
pkill -x chisel 2>/dev/null
pkill -f "cloudflared tunnel --no-autoupdate --url" 2>/dev/null
sleep 1

# 1) chisel server（带认证，URL 泄露也没人能白嫖隧道）
nohup "$CHISEL" server --port "$CHISEL_PORT" --auth "$TUN_USER:$TUN_PASS" \
  > "$CHISEL_LOG" 2>&1 &
sleep 2

# 2) cloudflared 快速隧道 → 8081（免费 ngrok 只允许一个端点，主隧道占着，
#    所以 SSH 通道走 cloudflared 快速隧道；URL 每次重启随机生成）
nohup "$CLOUDFLARED" tunnel --no-autoupdate --url "http://localhost:$CHISEL_PORT" \
  > "$TUNNEL_LOG" 2>&1 &
sleep 15

# 3) 从日志提取公网 URL
URL=$(grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" "$TUNNEL_LOG" | head -1)
if [ -z "$URL" ]; then
  echo "$(date '+%F %T') ❌ 未拿到隧道 URL（可能 trycloudflare 限流 429，稍后 keeper 会重试）"
  : > "$URL_FILE"   # 清掉旧 URL，避免读到失效地址
  tail -3 "$TUNNEL_LOG"
  exit 1
fi

cat > "$URL_FILE" <<EOF
公网入口: $URL
客户端命令:
  chisel client https://${TUN_USER}:${TUN_PASS}@${URL#https://} 2222:localhost:22
  ssh -p 2222 root@localhost        # 密码登录沙箱 root
EOF

echo "$(date '+%F %T') ✅ SSH 通道就绪: $URL"
echo "客户端命令: chisel client https://${TUN_USER}:${TUN_PASS}@${URL#https://} 2222:localhost:22"
echo "然后:        ssh -p 2222 root@localhost"

# 4) 保持存活（被 keeper 看护，掉线由 keeper 拉起整个脚本）
while true; do
  pgrep -x chisel >/dev/null || break
  pgrep -f "cloudflared tunnel --no-autoupdate --url" >/dev/null || break
  sleep 30
done
echo "$(date '+%F %T') ⚠️ chisel/ngrok 退出，keeper 会重新拉起"
