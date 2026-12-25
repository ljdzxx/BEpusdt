# BEpusdt 源码 Docker 部署说明

本目录提供基于当前项目源码直接构建并运行 BEpusdt 容器的部署脚本，持久化数据与日志统一映射到 `./deploy/data`。

## 目录结构

```text
deploy/
├── Dockerfile               # 三阶段源码构建（前端 pnpm -> Go 编译内嵌 -> Alpine 运行时 + 健康检查）
├── Dockerfile.dockerignore  # 构建上下文排除规则（自动排除 deploy/data、.git、node_modules 等）
├── deploy.sh                # 一键构建 / 启动 / 停止 / 更新（带回滚） / 重置密码 / 查看日志
├── .gitignore               # 忽略 ./deploy/data 持久化目录，防止数据库与日志误提交
└── data/                    # 运行时自动创建（权限 700）
    ├── sqlite.db            # 容器内 /var/lib/bepusdt/sqlite.db
    ├── sqlite.db-wal        # SQLite WAL 日志
    ├── sqlite.db-shm        # SQLite SHM 共享内存文件
    └── logs/                # 容器内 /var/log/bepusdt/
        ├── bepusdt.log
        └── task.log
```

## 常用命令

在项目根目录下执行：

```bash
# 交互式菜单
bash deploy/deploy.sh

# 仅构建镜像（不影响正在运行的旧容器）
bash deploy/deploy.sh build

# 首次构建并启动（或启动已停止容器）
bash deploy/deploy.sh start

# 停止容器（保留 deploy/data 数据和日志）
bash deploy/deploy.sh stop

# 拉取当前分支最新代码、重新编译并平滑替换容器（健康检查失败自动回滚）
bash deploy/deploy.sh update

# 重置管理员账号、密码与后台安全入口
bash deploy/deploy.sh reset

# 实时查看日志
bash deploy/deploy.sh logs
```

## 环境变量覆盖（可选）

- 默认仅绑定宿主机回环地址 `127.0.0.1:4040 -> 8080`，由宿主机 Nginx 反向代理对外提供 HTTPS 服务，避免直接暴露公网端口。
- 如需自定义端口或绑定地址，可在执行时传入环境变量：

```bash
PORT=4040 BIND_IP=127.0.0.1 bash deploy/deploy.sh start
```

- 如需使用 PostgreSQL，可在项目根目录创建 `.env` 并配置 `POSTGRESQL_DSN=...`，脚本会自动以只读方式挂载到容器 `/app/.env`。
