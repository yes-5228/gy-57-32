#!/usr/bin/env bash
set -e

FRONTEND_DIR="./frontend"
BACKEND_DIR="./backend"
BACKEND_PORT=8000
BACKEND_HEALTH_URL="http://127.0.0.1:${BACKEND_PORT}/api/health"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

PYTHON_CMD=""
PIP_CMD=""
BACKEND_PID=""
BACKEND_LOG=""
declare -a RUNNING_PIDS=()

log_info() {
    echo -e "${YELLOW}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[PASS]${NC} $1"
}

log_error() {
    echo -e "${RED}[FAIL]${NC} $1"
}

log_warn() {
    echo -e "${CYAN}[WARN]${NC} $1"
}

find_command() {
    local candidates=("$@")
    for cmd in "${candidates[@]}"; do
        if command -v "$cmd" &> /dev/null; then
            echo "$cmd"
            return 0
        fi
    done
    return 1
}

check_port_available() {
    local port="$1"
    local check_cmd

    if command -v lsof &> /dev/null; then
        check_cmd="lsof -iTCP:${port} -sTCP:LISTEN -t 2>/dev/null"
    elif command -v ss &> /dev/null; then
        check_cmd="ss -ltnH 'sport = :${port}' 2>/dev/null | awk '{print \$4}'"
    elif command -v netstat &> /dev/null; then
        check_cmd="netstat -ltn 2>/dev/null | awk '\$4 ~ /:${port}\$/ {print \$4}'"
    else
        log_warn "未找到 lsof/ss/netstat，跳过端口占用检测"
        return 0
    fi

    local result
    result=$(eval "$check_cmd" 2>/dev/null || true)

    if [ -n "$result" ]; then
        log_error "端口 ${port} 已被占用，无法启动后端服务"
        echo ""
        echo "  占用详情："
        if command -v lsof &> /dev/null; then
            lsof -iTCP:"${port}" -sTCP:LISTEN 2>/dev/null | sed 's/^/    /' || true
        else
            echo "    ${result}" | sed 's/^/    /'
        fi
        echo ""
        echo "  解决方法："
        echo "    1. 关闭占用端口的程序后重试"
        echo "    2. 或修改脚本中的 BACKEND_PORT 使用其他端口"
        return 1
    fi

    log_info "端口 ${port} 可用"
    return 0
}

get_children_pids() {
    local parent_pid="$1"
    if command -v pgrep &> /dev/null; then
        pgrep -P "$parent_pid" 2>/dev/null || true
    elif command -v ps &> /dev/null; then
        ps -o pid= --ppid "$parent_pid" 2>/dev/null | tr -d ' ' || true
    fi
}

kill_process_tree() {
    local root_pid="$1"
    local signal="${2:-TERM}"

    if [ -z "$root_pid" ] || ! kill -0 "$root_pid" 2>/dev/null; then
        return 0
    fi

    local children
    children=$(get_children_pids "$root_pid")

    local child
    for child in $children; do
        if [ -n "$child" ]; then
            kill_process_tree "$child" "$signal"
        fi
    done

    kill -"$signal" "$root_pid" 2>/dev/null || true
    wait "$root_pid" 2>/dev/null || true
}

force_kill_process_tree() {
    local root_pid="$1"

    log_info "  发送 TERM 信号到进程树 PID: $root_pid"
    kill_process_tree "$root_pid" TERM

    sleep 1

    if kill -0 "$root_pid" 2>/dev/null; then
        log_warn "  进程未响应 TERM，升级到 KILL 信号"
        kill_process_tree "$root_pid" KILL
    fi
}

detect_commands() {
    log_info "检测可用命令..."

    PYTHON_CMD=$(find_command python3 python) || true
    PIP_CMD=$(find_command pip3 pip) || true

    if [ -n "$PYTHON_CMD" ]; then
        log_info "  Python: $PYTHON_CMD ($($PYTHON_CMD --version 2>&1))"
    fi
    if [ -n "$PIP_CMD" ]; then
        log_info "  Pip:    $PIP_CMD"
    fi
    if command -v node &> /dev/null; then
        log_info "  Node:   node ($(node --version 2>&1))"
    fi
    if command -v npm &> /dev/null; then
        log_info "  Npm:    npm ($(npm --version 2>&1))"
    fi
    if command -v curl &> /dev/null; then
        log_info "  Curl:   curl"
    fi
    if command -v docker &> /dev/null; then
        log_info "  Docker: docker ($(docker --version 2>&1))"
    fi
}

preflight_check() {
    local mode="$1"
    echo "========================================"
    echo "  运行前依赖检查"
    echo "========================================"

    local missing=()

    if [ "$mode" = "frontend" ] || [ "$mode" = "all" ]; then
        if ! command -v node &> /dev/null; then
            missing+=("node (Node.js)")
        fi
        if ! command -v npm &> /dev/null; then
            missing+=("npm")
        fi
    fi

    if [ "$mode" = "backend" ] || [ "$mode" = "all" ]; then
        if [ -z "$PYTHON_CMD" ]; then
            missing+=("python3 或 python")
        fi
        if [ -z "$PIP_CMD" ]; then
            missing+=("pip3 或 pip")
        fi
        if ! command -v curl &> /dev/null; then
            missing+=("curl")
        fi
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        log_error "缺少以下必需工具，请先安装后再运行验收："
        for tool in "${missing[@]}"; do
            echo "    - $tool"
        done
        echo ""
        echo "安装参考："
        for tool in "${missing[@]}"; do
            case "$tool" in
                *python*)   echo "    macOS:   brew install python3" ;;
                *pip*)      echo "    macOS:   python3 -m ensurepip --upgrade" ;;
                *node*|*npm*) echo "    macOS:   brew install node" ;;
                *curl*)     echo "    macOS:   brew install curl" ;;
                *)          echo "    $tool: 请参考官方文档安装" ;;
            esac
        done
        exit 1
    fi

    if [ "$mode" = "docker" ] || [ "$mode" = "all" ]; then
        if ! command -v docker &> /dev/null; then
            log_warn "未检测到 docker，将跳过容器配置验证"
        fi
    fi

    log_success "依赖检查通过"
    echo ""
}

cleanup() {
    echo ""
    log_info "正在清理后台服务..."

    for pid in "${RUNNING_PIDS[@]}"; do
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            force_kill_process_tree "$pid"
        fi
    done

    if [ -n "$BACKEND_PID" ] && kill -0 "$BACKEND_PID" 2>/dev/null; then
        log_info "  停止后端服务进程树"
        force_kill_process_tree "$BACKEND_PID"
    fi

    if [ -n "$BACKEND_LOG" ] && [ -f "$BACKEND_LOG" ]; then
        rm -f "$BACKEND_LOG"
    fi

    RUNNING_PIDS=()
    BACKEND_PID=""
    BACKEND_LOG=""
}

trap cleanup EXIT INT TERM

check_docker_compose() {
    log_info "验证 docker-compose 配置..."

    if ! command -v docker &> /dev/null; then
        log_warn "未检测到 docker 命令，跳过容器配置验证"
        return 0
    fi

    if docker compose config > /dev/null 2>&1; then
        log_success "docker-compose 配置验证通过"
        return 0
    else
        log_error "docker-compose 配置验证失败"
        docker compose config 2>&1 || true
        return 1
    fi
}

check_frontend_build() {
    log_info "开始前端构建..."

    if [ ! -d "${FRONTEND_DIR}/node_modules" ]; then
        log_info "前端依赖未安装，正在安装..."
        (cd "${FRONTEND_DIR}" && npm install)
    fi

    (cd "${FRONTEND_DIR}" && npm run build)

    if [ -d "${FRONTEND_DIR}/dist" ]; then
        log_success "前端构建成功，产物位于 ${FRONTEND_DIR}/dist"
        return 0
    else
        log_error "前端构建失败，未找到 dist 目录"
        return 1
    fi
}

check_backend_deps() {
    log_info "检查后端 Python 依赖..."

    if ! $PYTHON_CMD -c "import fastapi, uvicorn" 2>/dev/null; then
        log_info "后端依赖未安装，正在安装..."
        (cd "${BACKEND_DIR}" && $PIP_CMD install -r requirements.txt)
    fi

    if $PYTHON_CMD -c "import fastapi, uvicorn" 2>/dev/null; then
        log_success "后端依赖检查通过"
        return 0
    else
        log_error "后端依赖安装失败"
        return 1
    fi
}

check_backend_health() {
    log_info "启动后端服务并进行健康检查..."

    check_port_available "${BACKEND_PORT}" || return 1
    check_backend_deps || return 1

    BACKEND_LOG=$(mktemp /tmp/backend.XXXXXX.log)

    (cd "${BACKEND_DIR}" && $PYTHON_CMD -m uvicorn app.main:app --host 127.0.0.1 --port "${BACKEND_PORT}" --workers 1 > "$BACKEND_LOG" 2>&1) &
    BACKEND_PID=$!
    RUNNING_PIDS+=("$BACKEND_PID")
    log_info "后端服务 PID: ${BACKEND_PID}"

    log_info "等待服务启动..."
    sleep 3

    RETRY=0
    MAX_RETRIES=5
    while [ ${RETRY} -lt ${MAX_RETRIES} ]; do
        if curl -s "${BACKEND_HEALTH_URL}" | grep -q "ok"; then
            log_success "后端健康检查通过"
            force_kill_process_tree "$BACKEND_PID"
            RUNNING_PIDS=("${RUNNING_PIDS[@]/$BACKEND_PID}")
            BACKEND_PID=""
            rm -f "$BACKEND_LOG"
            BACKEND_LOG=""
            return 0
        fi
        RETRY=$((RETRY + 1))
        log_info "重试 ${RETRY}/${MAX_RETRIES}..."
        sleep 2
    done

    log_error "后端健康检查失败"
    log_info "后端日志输出："
    sed 's/^/    /' "$BACKEND_LOG" 2>/dev/null || true
    force_kill_process_tree "$BACKEND_PID"
    RUNNING_PIDS=("${RUNNING_PIDS[@]/$BACKEND_PID}")
    BACKEND_PID=""
    return 1
}

show_help() {
    echo "用法: $0 [选项]"
    echo ""
    echo "选项："
    echo "  --docker     仅验证 docker-compose 配置"
    echo "  --frontend   仅验证前端构建"
    echo "  --backend    仅验证后端启动"
    echo "  --all        执行所有检查（默认）"
    echo "  -h, --help   显示帮助信息"
    echo ""
    echo "示例："
    echo "  $0              执行所有验收检查"
    echo "  $0 --frontend   仅验证前端构建"
    echo "  $0 --backend    仅验证后端启动"
}

run_all_checks() {
    echo "========================================"
    echo "  开始本地验收检查"
    echo "========================================"
    echo ""

    local failed=0

    check_docker_compose || failed=1
    echo ""
    check_frontend_build || failed=1
    echo ""
    check_backend_health || failed=1
    echo ""

    if [ ${failed} -eq 0 ]; then
        echo "========================================"
        log_success "所有验收检查通过！"
        echo "========================================"
        exit 0
    else
        echo "========================================"
        log_error "部分验收检查失败，请查看上面的错误信息"
        echo "========================================"
        exit 1
    fi
}

case "${1:-all}" in
    --docker)
        detect_commands
        preflight_check "docker"
        check_docker_compose
        ;;
    --frontend)
        detect_commands
        preflight_check "frontend"
        check_frontend_build
        ;;
    --backend)
        detect_commands
        preflight_check "backend"
        check_backend_health
        ;;
    --all|-a)
        detect_commands
        preflight_check "all"
        run_all_checks
        ;;
    -h|--help)
        show_help
        ;;
    *)
        log_error "未知选项: $1"
        show_help
        exit 1
        ;;
esac
