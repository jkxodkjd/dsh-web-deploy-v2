#!/usr/bin/env bash
# =============================================================
#  拉屎脚本 💩
#  每 60 秒生成一个内容为"你好"的文件，累计 10 个后全部删除，
#  然后重新开始，无限循环。
#
#  用法：
#    后台常驻： nohup bash la_shi.sh > /tmp/la_shi.log 2>&1 &
# =============================================================
set -u

WORKDIR="/tmp/la_shi"     # 文件生成目录
COUNT="10"                 # 每轮生成文件数
INTERVAL="60"              # 生成间隔（秒）

mkdir -p "$WORKDIR"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] 拉屎脚本启动：每 ${INTERVAL}s 生成 1 个，攒够 ${COUNT} 个后删除重来"

round=1
while true; do
  echo "[$(date '+%H:%M:%S')] ── 第 $round 轮开始 ──"
  for i in $(seq 1 "$COUNT"); do
    fname="你好-$(printf '%02d' "$i").txt"
    echo "你好" > "$WORKDIR/$fname"
    echo "[$(date '+%H:%M:%S')] 生成第 $i 个文件：$fname"
    # 最后一个不等待，直接进入删除
    if [ "$i" -lt "$COUNT" ]; then
      sleep "$INTERVAL"
    fi
  done

  # 删除本轮全部文件
  rm -f "$WORKDIR"/你好-*.txt
  echo "[$(date '+%H:%M:%S')] 已删除本轮 $COUNT 个文件，重新开始"
  round=$((round+1))
done
