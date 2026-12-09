#!/usr/bin/env bash
# 链接心跳通知：把「当前实测可用」的访问链接定时发到用户邮箱。
# 由 dsh-notify.timer 每小时触发（也可手动 bash notify-link.sh 立即发一封）。
# 目的：token 只在 dsh 重启时变化，守护脚本的「变化才发」在长时间不重启时不会再提醒，
#       用户容易拿旧链接反复试，因此加一层定时心跳兜底。
set -u

PROJ_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SECRETS="$PROJ_DIR/.secrets/smtp.env"
DSH_LOG="${DSH_LOG:-/tmp/dsh-web.log}"
CF_LOG="${CF_LOG:-/tmp/cloudflared.log}"
LOG="${NOTIFY_LOG:-/tmp/dsh-notify.log}"
NGROK_DOMAIN="${NGROK_DOMAIN:-stowing-work-perpetual.ngrok-free.dev}"
PORT="${PORT:-8080}"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

die() { log "❌ $*"; exit 1; }

[ -f "$SECRETS" ] || die "缺少 SMTP 配置 $SECRETS"
# shellcheck disable=SC1090
set -a; . "$SECRETS"; set +a   # 必须导出，否则 python 子进程读不到
[ -n "${SMTP_USER:-}" ] && [ -n "${MAIL_TO:-}" ] || die "SMTP 配置不完整"

TOKEN="$(grep -oE 'token=[A-Za-z0-9_-]+' "$DSH_LOG" 2>/dev/null | tail -1 | sed 's/token=//')"
CF_DOMAIN="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | grep -v 'api\.' | tail -1 | sed -E 's#https?://##')"
[ -n "$TOKEN" ] || die "$DSH_LOG 里找不到访问 token（dsh 可能没在跑）"

# 发送前先本机实测，确认这串 token 真的能用，避免把死链接发给用户
CK="$(mktemp)"
UI_CODE="$(curl -s -o /dev/null -c "$CK" -b "$CK" -L --max-time 20 -w '%{http_code}' "http://127.0.0.1:$PORT/?token=$TOKEN")"
rm -f "$CK"
if [ "$UI_CODE" != "200" ]; then
  log "⚠️ 本机 UI 返回 $UI_CODE（token 可能已失效或 dsh 正在重启），本次仍发送但在邮件里标注状态"
fi

# 逐条实测公网入口（不带 token 只看隧道是否通，避免把 token 交给外部）
probe() {
  local c
  c=$(curl -s -o /dev/null --max-time 20 -H 'ngrok-skip-browser-warning: 1' -L -w '%{http_code}' "https://$1/" 2>/dev/null)
  echo "$c"
}
NGROK_PROBE="$(probe "$NGROK_DOMAIN")"
CF_PROBE=""
[ -n "$CF_DOMAIN" ] && CF_PROBE="$(probe "$CF_DOMAIN")"
NGROK_URL="https://$NGROK_DOMAIN/?token=$TOKEN"
CF_URL=""
[ -n "$CF_DOMAIN" ] && CF_URL="https://$CF_DOMAIN/?token=$TOKEN"

if [ -n "${DRY_RUN:-}" ]; then
  log "DRY_RUN：只打印不发送"
fi

export DRY_RUN="${DRY_RUN:-}"
python3 - "$TOKEN" "$NGROK_URL" "$CF_URL" "$UI_CODE" "$NGROK_PROBE" "$CF_PROBE" << 'PYEOF' | tee -a "$LOG"
import os, smtplib, ssl, sys
from email.mime.text import MIMEText
from email.header import Header
from email.utils import formataddr

token, ngrok_url, cf_url, ui_code, ngrok_probe, cf_probe = sys.argv[1:7]
def mark(c):
    if not c or c == "000":
        return "不可达（隧道没连上）"
    if c in ("502", "503", "504"):
        return f"异常（HTTP {c}，隧道断开）"
    if c == "401":
        return "隧道正常（未带 token 探测返回 401，属预期）"
    return f"可用（HTTP {c}）"
host = os.environ["SMTP_HOST"]
port = int(os.environ["SMTP_PORT"])
user = os.environ["SMTP_USER"]
password = os.environ["SMTP_PASS"]
recipients = [r.strip() for r in os.environ["MAIL_TO"].split(",") if r.strip()]

lines = [
    "dsh 链接心跳（定时自检，每小时一封；不需要回复）",
    "",
    f"检测时间：{__import__('datetime').datetime.now().astimezone().strftime('%F %T %Z')}",
    f"本机 UI 实测状态：HTTP {ui_code}（200 = token 有效、服务正常）",
    "",
    "【首选】ngrok 固定域名（国内可解析）；浏览器首次打开会出现 ngrok 提示页，点「Visit Site」一次即可，之后直接进：",
    ngrok_url,
    f"  本机实测隧道状态：{mark(ngrok_probe)}",
    "",
    "【备用】Cloudflare 临时域名（无提示页，但国内运营商 DNS 经常解析不到，打不开属正常）：",
    cf_url or "（当前没有 Cloudflare 域名）",
    f"  本机实测隧道状态：{mark(cf_probe) if cf_probe else '无'}",
    "",
    "云电脑本机：",
    f"http://127.0.0.1:8080/?token={token}",
    "",
    "说明：只有 dsh 重启时 token 才会变化；如果打开提示未授权，请用本封邮件里的链接。",
]
body = "\n".join(lines)

msg = MIMEText(body, "plain", "utf-8")
msg["Subject"] = Header(f"dsh 访问链接（{__import__('datetime').datetime.now().astimezone().strftime('%m-%d %H:%M')} 实测 状态{ui_code}）", "utf-8")
msg["From"] = formataddr(("dsh-watchdog", user))
msg["To"] = ", ".join(recipients)

if os.environ.get("DRY_RUN"):
    print("---- 邮件预览 ----")
    print(body)
    print("---- 预览结束 ----")
    sys.exit(0)

ctx = ssl.create_default_context()
last = None
for attempt in range(1, 4):
    try:
        s = smtplib.SMTP_SSL(host, port, timeout=40, context=ctx)
        s.set_debuglevel(0)
        s.login(user, password)
        refused = s.sendmail(user, recipients, msg.as_string())
        s.quit()
        if refused:
            print(f"MAIL_PARTIAL 被拒收: {refused}")
        else:
            print("MAIL_OK 全部收件人已被服务器接收")
        sys.exit(0 if not refused else 2)
    except Exception as e:
        last = e
        print(f"MAIL_FAIL 第{attempt}次: {type(e).__name__}: {e}")
print(f"MAIL_GIVEUP {last}")
sys.exit(3)
PYEOF
rc=${PIPESTATUS[0]}
log "心跳邮件结束，退出码 $rc"
exit $rc
