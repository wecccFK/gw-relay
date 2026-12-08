# gw-relay

[gemini-web2api-go](https://github.com/zexadev/gemini-web2api-go) 的部署包装（Render / 任意 Docker 平台），作为 api.web-tools.top 中转站的一个上游渠道。

- `Dockerfile`：固定版本官方二进制 + SHA256 校验
- `start.sh`：启动、自动应用推荐设置、首次导入 Cookie、每小时把数据库备份到 HF 私有数据集，重启后自动恢复

## 环境变量（全部在平台后台以 Secret 形式设置，不进仓库）

| 变量 | 说明 |
|---|---|
| `ADMIN_TOKEN` | 管理面板 `/admin` 登录口令 |
| `API_KEY` | `/v1/*` 调用密钥 |
| `GEMINI_COOKIE` | 可选，Google 账号 Cookie（仅全新启动、无备份时导入） |
| `HF_TOKEN` / `BACKUP_REPO` | 可选，数据库备份到 Hugging Face 私有数据集 |
| `PORT` | 平台注入，默认 7860 |

## AI Studio 反代（2026-12-08 加入）
同一个容器里另跑 [AIStudio2API](https://github.com/Mag1cFall/AIStudio2API)（SpiderMonkey 后端，不需要浏览器，约 100 MB 内存），前面用 Caddy 按路径分流：
- `/as/v1/*`、`/as/v1beta/*` → AIStudio2API（OpenAI / Gemini 格式，原生思考），密钥 `AS_API_KEY`
- 其他路径 → gemini-web2api-go（原来的网页版）
- AIStudio2API 的管理接口不对外开放
- 账户登录状态（`auth/`）每小时和数据库一起备份到 HF 数据集（`as_auth.b64`）；没有备份时用 `AS_COOKIE` 播种
