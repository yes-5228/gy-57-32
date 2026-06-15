#!/usr/bin/env bash
set -e

FRONTEND_DIR="./frontend"
BACKEND_DIR="./backend"
BACKEND_PORT=8000
BACKEND_HEALTH_URL="http://127.0.0.1:${BACKEND_PORT}/api/health"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() {
    echo -e "${YELLOW}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[PASS]${NC} $1"
}

log_error() {
    echo -e "${RED}[FAIL]${NC} $1"
}

check_docker_compose() {
    log_info "验证 docker-compose 配置..."

    if ! command -v docker &> /dev/null; then
        log_info "未检测到 docker 命令，跳过容器配置验证"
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

check_backend_health() {
    log_info "启动后端服务并进行健康检查..."

    if ! python -c "import fastapi, uvicorn" 2>/dev/null; then
        log_info "后端依赖未安装，正在安装..."
        (cd "${BACKEND_DIR}" && pip install -r requirements.txt)
    fi

    (cd "${BACKEND_DIR}" && python -m uvicorn app.main:app --host 127.0.0.1 --port "${BACKEND_PORT}" > /tmp/backend.log 2>&1) &
    BACKEND_PID=$!
    log_info "后端服务 PID: ${BACKEND_PID}"

    log_info "等待服务启动..."
    sleep 3

    RETRY=0
    MAX_RETRIES=5
    while [ ${RETRY} -lt ${MAX_RETRIES} ]; do
        if curl -s "${BACKEND_HEALTH_URL}" | grep -q "ok"; then
            log_success "后端健康检查通过"
            kill ${BACKEND_PID} 2>/dev/null || true
            wait ${BACKEND_PID} 2>/dev/null || true
            return 0
        fi
        RETRY=$((RETRY + 1))
        log_info "重试 ${RETRY}/${MAX_RETRIES}..."
        sleep 2
    done

    log_error "后端健康检查失败"
    log_info "后端日志："
    cat /tmp/backend.log 2>/dev/null || true
    kill ${BACKEND_PID} 2>/dev/null || true
    wait ${BACKEND_PID} 2>/dev/null || true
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
        check_docker_compose
        ;;
    --frontend)
        check_frontend_build
        ;;
    --backend)
        check_backend_health
        ;;
    --all|-a)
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
