#!/usr/bin/env bash
# CacheLab 环境自检
#
# 用法：
#   cd ~/work/cachelab && bash tools/verify_env.sh
#
# 每一项失败都打印修复命令并继续往下跑，最后汇总。
# 不用 set -e：环境自检的价值在于一次把问题全列出来，
# 而不是遇到第一个错误就停。

set -uo pipefail

RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; DIM=$'\033[2m'; RST=$'\033[0m'
FAIL=0
WARN=0

ok()   { printf '  %sOK%s    %s\n' "$GRN" "$RST" "$*"; }
bad()  { printf '  %sFAIL%s  %s\n' "$RED" "$RST" "$*"; FAIL=$((FAIL+1)); }
warn() { printf '  %sWARN%s  %s\n' "$YEL" "$RST" "$*"; WARN=$((WARN+1)); }
hint() { printf '        %s→ %s%s\n' "$DIM" "$*" "$RST"; }
sec()  { printf '\n%s\n' "$*"; }

# ver_ge A B → A >= B 时返回 0
# 做法：两者按版本序排，若最小值就是 B，说明 A 不小于 B。
# 相等时 tail 与 head 都是同一串，判断 $min == $need 仍然成立。
ver_ge() {
    local a=$1 b=$2 min
    min=$(printf '%s\n%s\n' "$a" "$b" | sort -V | head -1)
    [[ "$min" == "$b" ]]
}

# ---------------------------------------------------------------- 位置检查
sec "0. 工作目录"

if [[ ! -f docker-compose.yml ]]; then
    bad "当前目录没有 docker-compose.yml（当前：$PWD）"
    hint "cd 到项目根目录再跑：cd ~/work/cachelab && bash tools/verify_env.sh"
    hint "若项目还在 Windows 盘上，先拷过来："
    hint "  mkdir -p ~/work && cp -r /mnt/d/APPLICATION/DeepSeek-Hardness/Personal-Project/20261208163222/src/cachelab ~/work/"
    echo
    echo "问题没解决前，后面的检查结果不可信。"
    exit 1
fi
ok "项目根目录 $PWD"

if [[ "$PWD" == /mnt/* ]]; then
    warn "代码位于 /mnt/ 下，跨 DrvFs 的 IO 慢 5–10 倍且 inotify 会丢事件"
    hint "移到 Linux 文件系统：cp -r $PWD ~/work/cachelab && cd ~/work/cachelab"
fi

# ---------------------------------------------------------------- 编译器
sec "1. 编译器"

if command -v g++-13 >/dev/null 2>&1; then
    ok "g++-13 $(g++-13 -dumpfullversion)"
else
    bad "缺 g++-13"
    hint "sudo apt install -y g++-13"
fi

if command -v clang++-17 >/dev/null 2>&1; then
    ok "clang++-17 $(clang++-17 --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
else
    warn "缺 clang++-17（CI 的第二个矩阵项，本机可不装）"
    hint "sudo apt install -y clang-17"
fi

# ---------------------------------------------------------------- 构建工具
sec "2. 构建工具"

if command -v cmake >/dev/null 2>&1; then
    cm_ver=$(cmake --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')
    if ver_ge "$cm_ver" "3.28.0"; then
        ok "cmake $cm_ver"
    else
        bad "cmake $cm_ver < 3.28.0"
        hint "sudo apt install -y cmake  # 24.04 自带 3.28.3"
    fi
else
    bad "缺 cmake"
    hint "sudo apt install -y cmake"
fi

if command -v ninja >/dev/null 2>&1; then
    ok "ninja $(ninja --version)"
else
    bad "缺 ninja"
    hint "sudo apt install -y ninja-build"
fi

for t in git curl zip unzip tar pkg-config; do
    if command -v "$t" >/dev/null 2>&1; then
        ok "$t"
    else
        bad "缺 $t（vcpkg 引导需要）"
    fi
done

# ---------------------------------------------------------------- 容器
sec "3. 容器"

if command -v docker >/dev/null 2>&1; then
    ok "docker $(docker --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
else
    bad "缺 docker"
    hint "sudo apt install -y docker.io"
    hint "注意：用 WSL 内原生 docker.io，不要装 Docker Desktop（cpuset 语义会被改写）"
fi

if docker compose version >/dev/null 2>&1; then
    ok "docker compose $(docker compose version --short 2>/dev/null || echo v2)"
else
    bad "缺 docker compose v2"
    hint "sudo apt install -y docker-compose-v2"
fi

if docker info >/dev/null 2>&1; then
    ok "docker daemon 可达"
else
    bad "docker daemon 不可达"
    hint "sudo service docker start"
    hint "若报 permission denied：sudo usermod -aG docker \$USER && newgrp docker"
fi

# ---------------------------------------------------------------- 客户端
sec "4. 客户端"

if command -v redis-cli >/dev/null 2>&1; then
    ok "redis-cli"
else
    bad "缺 redis-cli"
    hint "sudo apt install -y redis-tools"
fi

if command -v mysql >/dev/null 2>&1; then
    ok "mysql client"
else
    bad "缺 mysql 客户端（verify 脚本与 restore.sh 都要用）"
    hint "sudo apt install -y default-mysql-client"
fi

# ---------------------------------------------------------------- 服务
sec "5. 服务"

if ! docker info >/dev/null 2>&1; then
    warn "docker 不可达，跳过服务检查"
else
    if [[ ! -f experiments/schema.sql ]]; then
        bad "缺 experiments/schema.sql"
        hint "docker 会把不存在的挂载路径建成目录，initdb 静默不执行"
    else
        ok "experiments/schema.sql 存在"
    fi

    printf '  启动容器…\n'
    if docker compose up -d >/tmp/cachelab-compose-up.log 2>&1; then
        ok "docker compose up"
    else
        bad "docker compose up 失败"
        hint "看日志：tail -30 /tmp/cachelab-compose-up.log"
    fi

    printf '  等待 redis 与 mysql 就绪…\n'
    redis_ready=0
    for _ in $(seq 1 30); do
        if redis-cli -h 127.0.0.1 ping 2>/dev/null | grep -q PONG; then redis_ready=1; break; fi
        sleep 1
    done
    if [[ $redis_ready -eq 1 ]]; then ok "redis 应答 PONG"; else bad "redis 30 秒内未就绪"; fi

    mysql_ready=0
    for _ in $(seq 1 40); do
        if mysqladmin -h 127.0.0.1 -uroot -pcachelab ping >/dev/null 2>&1; then mysql_ready=1; break; fi
        sleep 2
    done
    if [[ $mysql_ready -eq 1 ]]; then ok "mysql 应答 ping"; else bad "mysql 80 秒内未就绪"; fi

    if [[ $redis_ready -eq 1 ]]; then
        echo
        echo "  Redis 内存配置（maxmemory 必须是 0）："
        redis-cli -h 127.0.0.1 INFO memory \
            | grep -E "used_memory_human|maxmemory_human|maxmemory_policy" \
            | sed 's/^/        /'
        mm=$(redis-cli -h 127.0.0.1 INFO memory | grep -E '^maxmemory:' | tr -d '\r' | cut -d: -f2)
        if [[ "${mm:-x}" == "0" ]]; then
            ok "maxmemory=0，应用层 LRU 是唯一的淘汰器"
        else
            bad "maxmemory=$mm，Redis 会自行淘汰，evictions 指标失去意义"
            hint "docker compose down && docker compose up -d  # 用仓库里的 compose 文件覆盖"
        fi
    fi

    if [[ $mysql_ready -eq 1 ]]; then
        echo
        echo "  MySQL 版本与缓冲池："
        mysql -h 127.0.0.1 -uroot -pcachelab -N -e \
            "select version(), @@innodb_buffer_pool_size" 2>/dev/null | sed 's/^/        /'
        tbl=$(mysql -h 127.0.0.1 -uroot -pcachelab cachelab -N -e \
            "show tables like 'schema_placeholder'" 2>/dev/null)
        if [[ -n "$tbl" ]]; then ok "initdb 已执行"; else bad "initdb 未执行，检查 schema.sql 挂载"; fi
    fi

    # ------------------------------------------------------------ cpuset
    sec "6. cpuset 是否生效"

    for c in cachelab-redis cachelab-mysql; do
        cp_val=$(docker inspect "$c" --format '{{.HostConfig.CpusetCpus}}' 2>/dev/null || true)
        if [[ -n "$cp_val" ]]; then
            ok "$c cpuset=$cp_val"
        else
            bad "$c cpuset 为空"
            hint "Docker Desktop 环境下 cpuset 会被翻译掉，改用 WSL 内 docker.io"
        fi
    done
fi

# ---------------------------------------------------------------- 汇总
sec "汇总"
printf '  FAIL %d   WARN %d\n' "$FAIL" "$WARN"
if [[ $FAIL -eq 0 ]]; then
    printf '  %s环境就绪，可以开始 D02。%s\n' "$GRN" "$RST"
    exit 0
fi
printf '  %s按上面的 → 提示逐条修，修完重跑本脚本。%s\n' "$RED" "$RST"
exit 2