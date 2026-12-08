FROM alpine:3.20
RUN apk add --no-cache ca-certificates curl jq sqlite tzdata coreutils tar caddy
# 固定版本 + SHA256 校验（来自官方 Release 的 SHA256SUMS.txt）
ARG VER=v4.34.1
ARG SHA=256bf327f83737294856275b3fbb6f3dcfa92d5e47cd3f80160a7aa9f4b62c04
RUN curl -fsSL -o /usr/local/bin/gw "https://github.com/zexadev/gemini-web2api-go/releases/download/${VER}/gemini-web2api-go_${VER}_linux_amd64" \
 && echo "${SHA}  /usr/local/bin/gw" | sha256sum -c - \
 && chmod +x /usr/local/bin/gw
# AIStudio2API（AI Studio 反代，原生思考；静态编译，SpiderMonkey 后端不需要浏览器）
ARG AS_VER=v0.3.18
ARG AS_SHA=ecf8568f290262e1bcc33140599ddfd302f67e616c2f23680eb2059b4a2e6e24
RUN curl -fsSL -o /tmp/as.tgz "https://github.com/Mag1cFall/AIStudio2API/releases/download/${AS_VER}/aistudio2api-${AS_VER}-linux-amd64.tar.gz" \
 && echo "${AS_SHA}  /tmp/as.tgz" | sha256sum -c - \
 && tar xzf /tmp/as.tgz -C /tmp && mv /tmp/aistudio2api-*/aistudio2api /usr/local/bin/aistudio2api \
 && chmod +x /usr/local/bin/aistudio2api && rm -rf /tmp/as.tgz /tmp/aistudio2api-*
RUN adduser -D -u 1000 user
COPY --chmod=755 start.sh /start.sh
COPY Caddyfile /etc/Caddyfile
USER user
ENV HOME=/home/user TZ=Asia/Shanghai
WORKDIR /home/user
EXPOSE 7860
CMD ["/start.sh"]
