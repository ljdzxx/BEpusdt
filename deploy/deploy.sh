#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${ENV_FILE:-$PROJECT_ROOT/.env}"

NAME="${CONTAINER_NAME:-bepusdt}"
IMAGE="${IMAGE_NAME:-bepusdt-local:ray}"
BACKUP="$NAME-previous"
BIND_IP="${BIND_IP:-127.0.0.1}"
PORT="${PORT:-4040}"
DATA_DIR="${DATA_DIR:-$SCRIPT_DIR/data}"
LABEL="bepusdt.deploy.managed"

usage() {
  cat <<'EOF'
用法：bash deploy/deploy.sh [build|start|stop|update|reset|logs]
不传参数时显示交互菜单。

  build   使用当前源码构建镜像，不拉取代码或操作容器
  start   首次构建并启动；已有容器则直接启动
  stop    停止容器，保留容器、数据库和日志
  update  git pull --ff-only，重新构建并替换容器（失败自动回滚）
  reset   在运行中的容器内执行 bepusdt reset 重置管理员入口与密码
  logs    查看运行日志（跟踪 deploy/data/logs/bepusdt.log 与容器输出）

默认配置：
  容器名称：bepusdt（可通过 CONTAINER_NAME 覆盖）
  镜像名称：bepusdt-local:ray（可通过 IMAGE_NAME 覆盖）
  监听绑定：127.0.0.1:4040 -> 容器 :8080（可通过 BIND_IP / PORT 覆盖，配合宿主机 Nginx 反代）
  数据目录：./deploy/data -> 容器 /var/lib/bepusdt
  日志目录：./deploy/data/logs -> 容器 /var/log/bepusdt
  可选配置：若项目根目录存在 .env（或指定 ENV_FILE），只读挂载至 /app/.env
EOF
}

fail() { echo "错误：$*" >&2; exit 1; }

if [[ $# -eq 1 && ( "$1" == --help || "$1" == -h ) ]]; then
  usage
  exit 0
fi

if [[ $# -eq 0 ]]; then
  cat <<EOF
1) 启动 $NAME ($BIND_IP:$PORT -> 8080)
2) 停止 $NAME
3) 更新 $NAME (git pull + 重建 + 健康检查回滚)
4) 构建镜像 ($IMAGE)
5) 重置后台账号密码与安全入口 (bepusdt reset)
6) 查看日志
0) 退出
EOF
  read -r -p '请选择：' choice
  case "$choice" in
    1) set -- start ;;
    2) set -- stop ;;
    3) set -- update ;;
    4) set -- build ;;
    5) set -- reset ;;
    6) set -- logs ;;
    0) exit 0 ;;
    *) fail '无效选项。' ;;
  esac
fi

[[ $# -eq 1 ]] || { usage >&2; exit 1; }
ACTION="$1"
case "$ACTION" in
  build|start|stop|update|reset|logs) ;;
  *) fail '操作必须是 build、start、stop、update、reset 或 logs。' ;;
esac

command -v docker >/dev/null 2>&1 || fail '请先安装 Docker。'
docker info >/dev/null 2>&1 || fail '无法连接 Docker，请检查服务和访问权限。'

resolve_version() {
  if command -v git >/dev/null 2>&1 && git -C "$PROJECT_ROOT" rev-parse --short HEAD >/dev/null 2>&1; then
    echo "ray-$(git -C "$PROJECT_ROOT" rev-parse --short HEAD)"
  else
    echo "ray"
  fi
}

build_image() {
  local ver
  ver="$(resolve_version)"
  docker build \
    --file "$SCRIPT_DIR/Dockerfile" \
    --build-arg "VERSION=$ver" \
    --tag "$IMAGE" \
    "$PROJECT_ROOT"
}

if [[ "$ACTION" == build ]]; then
  build_image
  echo "$IMAGE 镜像构建完成。"
  exit 0
fi

exists() { docker container inspect "$1" >/dev/null 2>&1; }
running() { [[ "$(docker container inspect --format '{{.State.Running}}' "$1")" == true ]]; }
check_owner() {
  [[ "$(docker container inspect --format "{{index .Config.Labels \"$LABEL\"}}" "$NAME")" == "true" ]] \
    || fail "容器 $NAME 不是本脚本创建的，请先处理同名容器。"
}

if [[ "$ACTION" == stop ]]; then
  if exists "$NAME"; then
    check_owner
    docker stop "$NAME"
    echo "$NAME 已停止，数据库和日志保留在 $DATA_DIR。"
  else
    echo "$NAME 尚未创建。"
  fi
  exit 0
fi

if [[ "$ACTION" == reset ]]; then
  exists "$NAME" || fail "容器 $NAME 尚未创建，请先启动容器。"
  check_owner
  running "$NAME" || fail "容器 $NAME 未运行，请先执行 start。"
  docker exec -it "$NAME" bepusdt reset
  exit 0
fi

if [[ "$ACTION" == logs ]]; then
  if [[ -f "$DATA_DIR/logs/bepusdt.log" ]]; then
    tail -n 100 -f "$DATA_DIR/logs/bepusdt.log" "$DATA_DIR/logs/task.log"
  elif exists "$NAME"; then
    docker logs --tail 100 -f "$NAME"
  else
    fail "找不到日志文件且容器 $NAME 尚未创建。"
  fi
  exit 0
fi

mkdir -p "$DATA_DIR/logs"
chmod 700 "$DATA_DIR" 2>/dev/null || true
DATA_DIR="$(cd -- "$DATA_DIR" && pwd)"

RESOLVED_ENV=""
if [[ -f "$ENV_FILE" ]]; then
  [[ -r "$ENV_FILE" ]] || fail "配置文件不可读：$ENV_FILE"
  RESOLVED_ENV="$(cd -- "$(dirname -- "$ENV_FILE")" && pwd)/$(basename -- "$ENV_FILE")"
fi

PUBLISH_ARG="$PORT:8080"
if [[ -n "$BIND_IP" ]]; then
  PUBLISH_ARG="$BIND_IP:$PORT:8080"
fi

create_container() {
  local -a extra_args=()
  if [[ -n "$RESOLVED_ENV" ]]; then
    # godotenv.Load() 不会覆盖已存在的进程环境变量，因此下方显式传入的容器内路径和监听地址始终优先生效
    extra_args+=(--mount "type=bind,source=$RESOLVED_ENV,target=/app/.env,readonly")
  fi

  docker run -d \
    --name "$NAME" \
    --label "$LABEL=true" \
    --restart unless-stopped \
    --publish "$PUBLISH_ARG" \
    --env TZ=Asia/Shanghai \
    --env LISTEN=:8080 \
    --env SQLITE=/var/lib/bepusdt/sqlite.db \
    --env LOG=/var/log/bepusdt/ \
    --add-host host.docker.internal:host-gateway \
    --mount "type=bind,source=$DATA_DIR,target=/var/lib/bepusdt" \
    --mount "type=bind,source=$DATA_DIR/logs,target=/var/log/bepusdt" \
    "${extra_args[@]}" \
    "$IMAGE"
}

wait_ready() {
  local attempt health
  for ((attempt=0; attempt<60; attempt++)); do
    running "$NAME" || return 1
    health="$(docker container inspect --format '{{.State.Health.Status}}' "$NAME")" || return 1
    [[ "$health" != healthy ]] || return 0
    sleep 2
  done
  echo "$NAME 在 120 秒内未通过健康检查。" >&2
  return 1
}

if exists "$NAME"; then
  check_owner
fi

if [[ "$ACTION" == start ]]; then
  if exists "$NAME"; then
    MOUNTED_ENV="$(docker container inspect --format '{{range .Mounts}}{{if eq .Destination "/app/.env"}}{{.Source}}{{end}}{{end}}' "$NAME")"
    [[ "$MOUNTED_ENV" == "$RESOLVED_ENV" ]] || fail '配置文件挂载状态与已有容器不一致，请使用 update 重建容器。'
    docker start "$NAME"
  else
    if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
      build_image
    fi
    create_container
  fi
  wait_ready || fail "启动未通过健康检查，请查看 $DATA_DIR/logs/bepusdt.log 或运行 docker logs $NAME。"
  echo "$NAME 已启动，宿主机监听：$PUBLISH_ARG，数据目录：$DATA_DIR"
  exit 0
fi

# update：拉取或构建失败时，现有容器继续运行不中断
command -v git >/dev/null 2>&1 || fail '请先安装 Git。'
exists "$BACKUP" && fail "存在备份容器 $BACKUP，请先检查并处理上次更新。"
git -C "$PROJECT_ROOT" pull --ff-only
build_image

HAD_OLD=false
WAS_RUNNING=false
NEW_ATTEMPTED=false
COMMITTED=false

rollback() {
  local status=$?
  trap - EXIT INT TERM
  if [[ "$COMMITTED" != true ]]; then
    echo '更新未完成，正在回滚至原容器状态。' >&2
    if [[ "$NEW_ATTEMPTED" == true ]] && exists "$NAME"; then
      docker rm -f "$NAME" || true
    fi
    if [[ "$HAD_OLD" == true ]]; then
      if exists "$BACKUP"; then
        docker rename "$BACKUP" "$NAME" || true
      fi
      if [[ "$WAS_RUNNING" == true ]]; then
        docker start "$NAME" || true
      fi
    fi
  fi
  exit "$status"
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if exists "$NAME"; then
  HAD_OLD=true
  if running "$NAME"; then WAS_RUNNING=true; fi
  docker stop "$NAME"
  docker rename "$NAME" "$BACKUP"
fi
NEW_ATTEMPTED=true
create_container
wait_ready || fail "新容器未通过健康检查，请检查 $DATA_DIR/logs/bepusdt.log 及 Docker 日志。"
COMMITTED=true
if [[ "$HAD_OLD" == true ]]; then
  docker rm "$BACKUP"
fi
echo "$NAME 更新完成，宿主机监听：$PUBLISH_ARG，数据目录：$DATA_DIR"
