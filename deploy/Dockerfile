FROM node:25.2.1 AS web_builder

RUN npm install -g pnpm@10

WORKDIR /web
COPY web/package.json web/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile --shamefully-hoist

COPY web/ ./
RUN pnpm run build:prod

FROM golang:1.26.2-alpine3.23 AS builder

ENV GO111MODULE=on
WORKDIR /go/release

COPY go.mod go.sum ./
RUN go mod download

COPY . .
COPY --from=web_builder /web/dist ./static/secure

ARG VERSION=ray

RUN set -eux \
    && MODULE_PATH="$(go list -m)" \
    && CGO_ENABLED=0 go build -trimpath \
       -ldflags="-X '${MODULE_PATH}/app.Version=${VERSION}' -s -w -buildid=" \
       -o bepusdt ./main

FROM alpine:3.20

ENV TZ=Asia/Shanghai

RUN apk add --no-cache tzdata ca-certificates \
    && ln -fs /usr/share/zoneinfo/Asia/Shanghai /etc/localtime

WORKDIR /app
COPY --from=builder /go/release/bepusdt /usr/local/bin/bepusdt

EXPOSE 8080

# 使用内嵌静态资源探测 HTTP 服务，避免触发 GET / 的首次安装锁定 (InstallLock) 或首页 302 跳转
HEALTHCHECK --interval=5s --timeout=3s --start-period=15s --retries=12 \
  CMD wget -q --spider "http://127.0.0.1:8080/payment/assets/img/favicon.ico" || exit 1

ENTRYPOINT ["bepusdt"]
CMD ["start"]
