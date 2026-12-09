#!/usr/bin/env bash
# =============================================================
#  dsh web 一键部署脚本（双隧道冗余）
#
#  同时启动两条隧道，都指向同一个 8080 后端：
#    ① Cloudflare 临时隧道（trycloudflare.com，无需账号）
#    ② ngrok 固定域名（stowing-work-perpetual.ngrok-free.dev）
#  两条链路一个挂了，另一个自动顶上，token 不用换。
#
#  下次部署（新机器/重装/沙箱重建）直接运行本脚本即可。
# =============================================================
set -euo pipefail

PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 本项目自带的运行时（node24 / dsh / ngrok / cloudflared），HOME 也隔离在项目目录内
export HOME="${DSH_WEB_HOME:-$PROJ_DIR/.home}"
export PATH="$PROJ_DIR/.runtime/node24/bin:$PROJ_DIR/.runtime/npm-global/bin:$PROJ_DIR/.runtime/bin:/opt/node24/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

# ---- 固定参数（改动只需改这里）----
NGROK_AUTHTOKEN="3N9PqPTbGy0torp7LTIO5N246DF_32krjv4Zv2DdQAyCvjSP1"
NGROK_DOMAIN="stowing-work-perpetual.ngrok-free.dev"
TELEAI_API_KEY="sk-ls28H91SHiufoWU9t9GejiKRxxzNv79SzOSACoP19zJZbD1RuH4R"
TELEAI_BASE="https://api-maas.teleai.com.cn/v1"
MODEL_ID="xing4.1-preview"
DOCS_DIR="$HOME/Documents"
PORT="8080"

echo "==> [1/7] 恢复 dsh 配置（权限 + 模型 + 工作区）"
mkdir -p "$HOME/.dsh/profiles/web"
sed "s#/home/user/Documents#$DOCS_DIR#g" "$PROJ_DIR/config/cordis.patch.yml" > "$HOME/.dsh/profiles/web/cordis.patch.yml"

echo "==> [2/7] 写入凭证"
mkdir -p "$HOME/.dsh"
cat > "$HOME/.dsh/.credentials.yaml" <<EOF
version: 1

refs:
  TELEAI_API_KEY: $TELEAI_API_KEY

records: {}
EOF
chmod 600 "$HOME/.dsh/.credentials.yaml"

echo "==> [3/7] 创建默认工作区目录"
mkdir -p "$DOCS_DIR/deepseek-harness/default-workspace"

echo "==> [4/7] 启动隧道①：Cloudflare 临时隧道"
pkill -x cloudflared 2>/dev/null || true
sleep 1
CF_DOMAIN=""
for i in $(seq 1 12); do
  pkill -x cloudflared 2>/dev/null || true
  sleep 2
  nohup cloudflared tunnel --url "http://127.0.0.1:$PORT" --no-autoupdate > /tmp/cloudflared.log 2>&1 &
  sleep 10
  CF_DOMAIN=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' /tmp/cloudflared.log | grep -v 'api\.' | head -1 | sed -E 's#https?://##') || true
  [ -n "$CF_DOMAIN" ] && break
  echo "    第 $i 次未拿到 URL（可能 429 限流），重试..."
done
if [ -n "$CF_DOMAIN" ]; then
  echo "    ✅ Cloudflare: $CF_DOMAIN"
else
  echo "    ⚠️ Cloudflare 隧道本次失败，仅用 ngrok 单隧道"
fi

echo "==> [5/7] 启动隧道②：ngrok 固定域名"
mkdir -p "$HOME/.config/ngrok"
ngrok config add-authtoken "$NGROK_AUTHTOKEN" >/dev/null 2>&1 || true
pkill -x ngrok 2>/dev/null || true
sleep 1
nohup ngrok http "$PORT" --url "https://$NGROK_DOMAIN" > /tmp/ngrok.log 2>&1 &
sleep 6
echo "    ✅ ngrok: $NGROK_DOMAIN"

echo "==> [6/7] 启动 dsh web（同时信任两个域名）"
PID=$(ss -tlnp 2>/dev/null | grep ":$PORT" | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2) || true
if [ -n "$PID" ]; then kill "$PID" 2>/dev/null || true; fi
sleep 1
TRUST_ARGS=(--public-url "https://$NGROK_DOMAIN/")
[ -n "$CF_DOMAIN" ] && TRUST_ARGS+=(--trusted-host "$CF_DOMAIN")
TRUST_ARGS+=(--trusted-host "$NGROK_DOMAIN")
nohup dsh web --host 127.0.0.1 --port "$PORT" --no-open "${TRUST_ARGS[@]}" > /tmp/dsh-web.log 2>&1 &
sleep 12

echo "==> [7/7] 输出访问链接"
TOKEN=$(grep -oE 'token=[A-Za-z0-9_-]{20,}' /tmp/dsh-web.log | head -1 | cut -d= -f2)
echo ""
echo "=============================================="
echo "  部署完成 ✅（双隧道，一个挂了自动换另一个）"
if [ -n "$CF_DOMAIN" ]; then
  echo "  ① Cloudflare: https://$CF_DOMAIN/?token=${TOKEN:-<见日志>}"
fi
echo "  ② ngrok:      https://$NGROK_DOMAIN/?token=${TOKEN:-<见日志>}"
echo "  （两个链接共用同一个 token，任意一个都能访问）"
echo "=============================================="
