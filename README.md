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
