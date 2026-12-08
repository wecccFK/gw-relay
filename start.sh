#!/bin/sh
# Secrets：ADMIN_TOKEN、API_KEY、GEMINI_COOKIE（首次播种）、HF_TOKEN + BACKUP_REPO（数据库备份）
GW=${GW_BIN:-/usr/local/bin/gw}
PORT=${PORT:-7860}
DATA=${DATA_DIR:-$HOME/data}
DB=$DATA/gemini.db
HFAPI=${HF_ENDPOINT:-https://huggingface.co}
BK_FILE=backup.b64
mkdir -p "$DATA"
log() { echo "[start] $*"; }

# 1) 尝试从私有数据集恢复数据库（保住自动续期后的 cookie 和设置）
RESTORED=0
if [ -n "$HF_TOKEN" ] && [ -n "$BACKUP_REPO" ]; then
  if curl -sfL -H "Authorization: Bearer $HF_TOKEN" "$HFAPI/datasets/$BACKUP_REPO/resolve/main/$BK_FILE" -o "$DATA/bk.b64" \
     && base64 -d "$DATA/bk.b64" | gunzip > "$DATA/restore.db" 2>/dev/null \
     && sqlite3 "$DATA/restore.db" 'PRAGMA integrity_check;' | grep -q '^ok$'; then
    mv "$DATA/restore.db" "$DB"; RESTORED=1; log "已从备份恢复数据库"
  else
    log "没有可用备份，全新启动"
  fi
  rm -f "$DATA/bk.b64" "$DATA/restore.db"
fi

# 2) 启动
set -- --port "$PORT" --db "$DB" --admin-token "$ADMIN_TOKEN" --api-key "$API_KEY"
"$GW" "$@" &
PID=$!

# 3) 等就绪后写入推荐设置
AUTH="Authorization: Bearer $ADMIN_TOKEN"
i=0; until curl -sf -o /dev/null -H "$AUTH" "http://127.0.0.1:$PORT/admin/api/config"; do i=$((i+1)); [ $i -gt 60 ] && break; sleep 1; done
# 全新启动（没有备份）时，通过管理接口导入 GEMINI_COOKIE（--cookie-file 导入的记录下次启动会被撤下，所以不用它）
if [ "$RESTORED" = 0 ] && [ -n "$GEMINI_COOKIE" ]; then
  jq -nc --arg c "$GEMINI_COOKIE" '{cookie:$c, authuser:0, label:"main"}' \
   | curl -s -o "$DATA/ck.out" -w '%{http_code}' -X POST -H "$AUTH" -H 'content-type: application/json' --data @- "http://127.0.0.1:$PORT/admin/api/cookies" > "$DATA/ck.code"
  log "导入 GEMINI_COOKIE：HTTP $(cat "$DATA/ck.code") $(head -c 160 "$DATA/ck.out")"
  rm -f "$DATA/ck.out" "$DATA/ck.code"
fi
curl -sf -H "$AUTH" "http://127.0.0.1:$PORT/admin/api/config" \
 | jq -c '.config + {temporary_chat:true, anon_first:true, stream_keepalive_sec:15, retention_days:3}' \
 | curl -sf -o /dev/null -X PUT -H "$AUTH" -H 'content-type: application/json' --data @- "http://127.0.0.1:$PORT/admin/api/config" \
 && log "设置已应用" || log "设置应用失败（不影响使用）"

# 4) 每 BACKUP_EVERY 秒备份一次数据库到私有数据集
backup() {
  sqlite3 "$DB" ".backup '$DATA/snap.db'" || return 1
  # 仓库里存的是「gzip 后的 base64 文本」（普通文本文件，不走 LFS）；提交 API 要求内容再 base64 一次
  gzip -9c "$DATA/snap.db" | base64 -w0 | base64 -w0 > "$DATA/content.txt"; rm -f "$DATA/snap.db"
  jq -nc --rawfile c "$DATA/content.txt" --arg p "$BK_FILE" '{key:"header",value:{summary:"backup"}},{key:"file",value:{content:$c,path:$p,encoding:"base64"}}' > "$DATA/commit.ndjson"
  rm -f "$DATA/content.txt"
  code=$(curl -s -o "$DATA/commit.out" -w '%{http_code}' -X POST -H "Authorization: Bearer $HF_TOKEN" -H 'content-type: application/x-ndjson' \
    --data-binary @"$DATA/commit.ndjson" "$HFAPI/api/datasets/$BACKUP_REPO/commit/main")
  rm -f "$DATA/commit.ndjson"
  [ "$code" = 200 ] && log "备份完成 $(date '+%m-%d %H:%M')" || log "备份失败 HTTP $code $(head -c 200 "$DATA/commit.out")"
}
if [ -n "$HF_TOKEN" ] && [ -n "$BACKUP_REPO" ]; then
  ( sleep 120; while kill -0 $PID 2>/dev/null; do backup; sleep "${BACKUP_EVERY:-3600}"; done ) &
fi
trap 'kill $PID 2>/dev/null' TERM INT
wait $PID
