#!/bin/sh
# Secrets：ADMIN_TOKEN、API_KEY、GEMINI_COOKIE（首次播种）、HF_TOKEN + BACKUP_REPO（数据库备份）
# AI Studio：AS_API_KEY、AS_ADMIN_PASSWORD、AS_COOKIE（首次播种，有备份时不用）
GW=${GW_BIN:-/usr/local/bin/gw}
PUBLIC_PORT=${PORT:-7860}
PORT=7861   # gw 内部端口；对外由 Caddy 监听 PUBLIC_PORT
AS_DIR=$HOME/as
AS_BK=as_auth.b64
mkdir -p "$AS_DIR"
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

# 1b) AI Studio 账户：优先从备份恢复（保住续期后的登录状态），否则用 AS_COOKIE 播种
AS_RESTORED=0
if [ -n "$HF_TOKEN" ] && [ -n "$BACKUP_REPO" ]; then
  if curl -sfL -H "Authorization: Bearer $HF_TOKEN" "$HFAPI/datasets/$BACKUP_REPO/resolve/main/$AS_BK" -o "$DATA/as.b64" \
     && base64 -d "$DATA/as.b64" | tar xzf - -C "$AS_DIR" 2>/dev/null && [ -n "$(ls -A "$AS_DIR/auth" 2>/dev/null)" ]; then
    AS_RESTORED=1; log "已从备份恢复 AI Studio 账户：$(ls "$AS_DIR/auth" | tr '\n' ' ')"
  fi
  rm -f "$DATA/as.b64"
fi
# 有 AS_COOKIE 就导入（备份里的登录掉线时用它重新登录；只认 AS_EMAIL 这个号，别的号一律拒绝）。导入成功后请删掉 AS_COOKIE
if [ -n "$AS_COOKIE" ]; then
  if [ -n "$AS_EMAIL" ]; then EM="--email $AS_EMAIL --authuser 0"; else EM=""; fi
  # 同名账户已存在时 setup 会拒绝：先挪开旧的，导入失败再放回
  OLD="$AS_DIR/auth/$AS_EMAIL"; [ -n "$AS_EMAIL" ] && [ -d "$OLD" ] && rm -rf "$OLD.bak" && mv "$OLD" "$OLD.bak"
  (cd "$AS_DIR" && aistudio2api setup --cookie "$AS_COOKIE" $EM 2>&1 | tail -3 | sed 's/^/[start] AS: /')
  if [ -d "$OLD.bak" ]; then
    if [ -f "$OLD/storage-state.json" ]; then rm -rf "$OLD.bak"; log "AS: 已用新 Cookie 重新登录 $AS_EMAIL"
    else rm -rf "$OLD"; mv "$OLD.bak" "$OLD"; log "AS: 新 Cookie 导入失败，保留原账户"; fi
  fi
fi
export LISTEN_ADDR=127.0.0.1:2048 PREVIEW_LISTEN_ADDR=127.0.0.1:2050 AUTO_START=true \
  PROXY_API_KEY="$AS_API_KEY" ADMIN_AUTH_ENABLED=true ADMIN_PASSWORD="${AS_ADMIN_PASSWORD:-$ADMIN_TOKEN}"
unset AS_COOKIE
if [ -n "$AS_API_KEY" ]; then
  ( cd "$AS_DIR"; while true; do aistudio2api >"$DATA/as.log" 2>&1; log "AI Studio 进程退出，5 秒后重启"; sleep 5; done ) &
fi
( while true; do PORT=$PUBLIC_PORT caddy run --config /etc/Caddyfile --adapter caddyfile 2>&1 | grep -v '"level":"info"'; log "Caddy 退出，2 秒后重启"; sleep 2; done ) &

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
  if [ -d "$AS_DIR/auth" ] && [ -n "$(ls -A "$AS_DIR/auth" 2>/dev/null)" ]; then
    tar czf - -C "$AS_DIR" --exclude='auth/.leases' auth | base64 -w0 | base64 -w0 > "$DATA/as.txt"
    jq -nc --rawfile c "$DATA/as.txt" --arg p "$AS_BK" '{key:"file",value:{content:$c,path:$p,encoding:"base64"}}' >> "$DATA/commit.ndjson"
    rm -f "$DATA/as.txt"
  fi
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
