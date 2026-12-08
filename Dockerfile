FROM alpine:3.20
RUN apk add --no-cache ca-certificates curl jq sqlite tzdata coreutils
# 固定版本 + SHA256 校验（来自官方 Release 的 SHA256SUMS.txt）
ARG VER=v4.34.1
ARG SHA=256bf327f83737294856275b3fbb6f3dcfa92d5e47cd3f80160a7aa9f4b62c04
RUN curl -fsSL -o /usr/local/bin/gw "https://github.com/zexadev/gemini-web2api-go/releases/download/${VER}/gemini-web2api-go_${VER}_linux_amd64" \
 && echo "${SHA}  /usr/local/bin/gw" | sha256sum -c - \
 && chmod +x /usr/local/bin/gw
RUN adduser -D -u 1000 user
COPY --chmod=755 start.sh /start.sh
USER user
ENV HOME=/home/user TZ=Asia/Shanghai
WORKDIR /home/user
EXPOSE 7860
CMD ["/start.sh"]
