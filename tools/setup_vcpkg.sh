#!/usr/bin/env bash
# vcpkg 引导 + baseline 写入 + 版本解析预演
#
# 用法：
#   bash tools/setup_vcpkg.sh              # 只做 dry-run，打印解析出的版本
#   bash tools/setup_vcpkg.sh --install    # 真的编译安装（首次 20–40 分钟）
#   bash tools/setup_vcpkg.sh --tag 2024.09.30   # 指定 baseline 用哪个官方快照
#
# 为什么 baseline 优先取官方 tag 而不是 HEAD：tag 是发布点，半年后重来还能落到
# 同一个 commit；HEAD 每天都在动，今天填的 sha 明天就是历史里一个无名的 commit。

set -uo pipefail

VCPKG_ROOT="${VCPKG_ROOT:-$HOME/vcpkg}"
DO_INSTALL=0
WANT_TAG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install) DO_INSTALL=1; shift ;;
        --tag)     WANT_TAG="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done

RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; DIM=$'\033[2m'; RST=$'\033[0m'
ok()   { printf '%sOK%s   %s\n'   "$GRN" "$RST" "$*"; }
bad()  { printf '%sFAIL%s %s\n'   "$RED" "$RST" "$*"; }
warn() { printf '%sWARN%s %s\n'  "$YEL" "$RST" "$*"; }
hint() { printf '     %s→ %s%s\n' "$DIM" "$*" "$RST"; }

if [[ ! -f vcpkg.json ]]; then
    bad "当前目录没有 vcpkg.json（$PWD）"
    hint "cd ~/work/cachelab 再跑"
    exit 1
fi

# ---------------------------------------------------------------- 1. 依赖
echo "== 1. 编译依赖 =="
missing=()
for t in git curl zip unzip tar pkg-config autoconf automake libtool; do
    command -v "$t" >/dev/null 2>&1 || missing+=("$t")
done
if [[ ${#missing[@]} -gt 0 ]]; then
    bad "缺: ${missing[*]}"
    hint "sudo apt install -y git curl zip unzip tar pkg-config autoconf automake libtool libtool-bin build-essential"
    # Debian/Ubuntu 把 libtool 拆成两个包：libtool 给 libtoolize，libtool-bin 给 /usr/bin/libtool。
    # 只装前者，command -v libtool 仍然查不到，vcpkg 编 port 时才会在半路炸。
else
    ok "引导所需工具齐全"
fi

# ---------------------------------------------------------------- 2. vcpkg 本体
echo
echo "== 2. vcpkg 本体 =="
if [[ -x "$VCPKG_ROOT/vcpkg" ]]; then
    ok "已存在 $VCPKG_ROOT/vcpkg"
elif [[ -d "$VCPKG_ROOT/.git" ]]; then
    ok "已有仓库 $VCPKG_ROOT，补跑 bootstrap"
    "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics || { bad "bootstrap 失败"; exit 1; }
else
    echo "    克隆 vcpkg 到 $VCPKG_ROOT（约 300–600 MB，视网络 2–10 分钟）"
    git clone https://github.com/microsoft/vcpkg "$VCPKG_ROOT" || { bad "clone 失败"; exit 1; }
    "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics || { bad "bootstrap 失败"; exit 1; }
    ok "bootstrap 完成"
fi

export PATH="$VCPKG_ROOT:$PATH"

# ---------------------------------------------------------------- 3. 选 baseline
echo
echo "== 3. baseline 选择 =="

if [[ -n "$WANT_TAG" ]]; then
    SHA=$(git -C "$VCPKG_ROOT" rev-parse --verify "$WANT_TAG^{commit}" 2>/dev/null || true)
    if [[ -z "$SHA" ]]; then
        bad "tag $WANT_TAG 在本地仓库里不存在"
        hint "git -C $VCPKG_ROOT tag -l | tail -20  # 看有哪些"
        exit 1
    fi
    ok "指定 tag $WANT_TAG → $SHA"
else
    TAG=$(git -C "$VCPKG_ROOT" describe --tags --abbrev=0 2>/dev/null || true)
    if [[ -n "$TAG" ]]; then
        SHA=$(git -C "$VCPKG_ROOT" rev-parse --verify "$TAG^{commit}")
        ok "最近官方快照 $TAG → $SHA"
    else
        SHA=$(git -C "$VCPKG_ROOT" rev-parse HEAD)
        warn "仓库里没有 tag，退回 HEAD → $SHA（可复现性弱于 tag）"
    fi
fi

COMMIT_DATE=$(git -C "$VCPKG_ROOT" show -s --format=%ci "$SHA" | cut -d' ' -f1)
echo "     该 commit 日期: $COMMIT_DATE"

# 校验：sha 必须是 40 位十六进制
if [[ ! "$SHA" =~ ^[0-9a-f]{40}$ ]]; then
    bad "取到的不是 40 位 sha: '$SHA'"
    exit 1
fi

# ---------------------------------------------------------------- 4. 写入
echo
echo "== 4. 写入 vcpkg.json =="

python3 - "$SHA" <<'PY'
import json
import pathlib
import sys

sha = sys.argv[1]
path = pathlib.Path("vcpkg.json")
data = json.loads(path.read_text(encoding="utf-8"))
old = data.get("builtin-baseline", "")
data["builtin-baseline"] = sha
path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"     builtin-baseline: {old} → {sha}")
PY

[[ $? -eq 0 ]] || { bad "写 vcpkg.json 失败"; exit 1; }
ok "vcpkg.json 已更新"

# ---------------------------------------------------------------- 5. 预演
echo
echo "== 5. 版本解析预演 =="
echo "    这会联网拉 port 元数据，首次约 1–3 分钟"
echo

set -o pipefail
RESOLVED=$("$VCPKG_ROOT/vcpkg" install --dry-run --triplet x64-linux 2>&1)
RC=$?

if [[ $RC -ne 0 ]]; then
    bad "dry-run 失败"
    echo "$RESOLVED" | tail -25 | sed 's/^/     /'
    hint "baseline 太旧/太新导致某个 port 不存在时，换一个 tag 重试："
    hint "  bash tools/setup_vcpkg.sh --tag <另一个 tag>"
    exit 1
fi

echo "$RESOLVED" | grep -E '@[0-9]' | sed 's/^/     /'
echo

# 抽出关键包版本，与设计文档钉的版本对照
echo "    与设计文档约定的版本对照："
check_ver() {
    local name=$1 want=$2
    local got
    got=$(echo "$RESOLVED" | grep -oE "${name}:[a-z0-9-]+@[0-9][^ ]*" | head -1 | cut -d@ -f2)
    if [[ -z "$got" ]]; then
        warn "$name 未出现在解析结果里"
    elif [[ "$got" == "$want" ]]; then
        ok "$name $got"
    else
        warn "$name 解析为 $got，文档约定 $want"
    fi
}
check_ver redis-plus-plus 1.3.12
check_ver hiredis         1.2.0
check_ver mysql-connector-cpp 8.3.0
check_ver simdjson        3.9.0
check_ver nlohmann-json   3.11.3
check_ver catch2          3.5.4

echo
echo "    版本与文档不一致时的决策规则（按顺序判断）："
echo "      1. 补丁号不同（1.3.12 → 1.3.14）：直接接受，更新文档里的版本号"
echo "      2. 次版本号不同（3.9 → 3.10）：看上游 changelog 有无 API 破坏，无则接受"
echo "      3. 主版本号不同（3 → 4）：换 baseline tag 回退，别硬吃"
echo "      4. 无论哪种，最终以 dry-run 解析结果为准写进文档，不要让文档和实际脱节"

# ---------------------------------------------------------------- 6. 装或不装
echo
if [[ $DO_INSTALL -eq 1 ]]; then
    echo "== 6. 安装（首次 20–40 分钟，mysql-connector-cpp 与 openssl 是大头）=="
    "$VCPKG_ROOT/vcpkg" install --triplet x64-linux
    rc=$?
    if [[ $rc -eq 0 ]]; then
        ok "安装完成，二进制缓存在 ~/.cache/vcpkg/archives，重装会快很多"
    else
        bad "安装失败（退出码 $rc）"
        hint "看末尾的错误。常见的三个原因："
        hint "  - 缺 autoconf/automake/libtool：sudo apt install -y autoconf automake libtool libtool-bin"
        hint "  - 磁盘不足：mysql-connector-cpp 编译中间文件要 2–3 GB"
        hint "  - 网络：某些 port 从 GitHub releases 下载源码，代理不稳会超时"
        exit $rc
    fi
else
    echo "== 6. 跳过实际安装 =="
    echo "    确认版本没问题后再跑：bash tools/setup_vcpkg.sh --install"
    echo "    或者只装需要的：$VCPKG_ROOT/vcpkg install catch2 simdjson"
fi

# ---------------------------------------------------------------- 7. CMake 接线
echo
echo "== 7. 给 CMake 用 =="
echo "    把这一行加进 ~/.bashrc，CMakePresets 会读它："
echo
echo "      export VCPKG_ROOT=$VCPKG_ROOT"
echo
echo "    然后："
echo "      cmake --preset dev"
echo "      # 预设里已带 -DCMAKE_TOOLCHAIN_FILE=\$env{VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake"