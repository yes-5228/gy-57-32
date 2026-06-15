.PHONY: help frontend-build backend-check docker-validate verify-all install-deps clean

FRONTEND_DIR := ./frontend
BACKEND_DIR := ./backend
VERIFY_SCRIPT := ./verify.sh

PYTHON_CMD := $(shell command -v python3 2>/dev/null || command -v python 2>/dev/null || echo "")
PIP_CMD := $(shell command -v pip3 2>/dev/null || command -v pip 2>/dev/null || echo "")

help:
	@echo "可用命令："
	@echo "  make install-deps    - 安装前后端依赖"
	@echo "  make frontend-build  - 构建前端，验证构建是否成功"
	@echo "  make backend-check   - 启动后端并验证健康检查"
	@echo "  make docker-validate - 验证 docker-compose 配置"
	@echo "  make verify-all      - 一次性执行所有验收检查（推荐）"
	@echo "  make clean           - 清理构建产物和临时文件"

install-deps:
	@echo "=== 检测可用命令 ==="
	@if [ -z "$(PYTHON_CMD)" ]; then \
		echo "❌ 未找到 python3 或 python，请先安装 Python"; \
		exit 1; \
	fi
	@if [ -z "$(PIP_CMD)" ]; then \
		echo "❌ 未找到 pip3 或 pip，请先安装 pip"; \
		exit 1; \
	fi
	@if ! command -v npm > /dev/null 2>&1; then \
		echo "❌ 未找到 npm，请先安装 Node.js"; \
		exit 1; \
	fi
	@echo "  Python: $(PYTHON_CMD)"
	@echo "  Pip:    $(PIP_CMD)"
	@echo "  Node:   $$(node --version 2>/dev/null)"
	@echo "  Npm:    $$(npm --version 2>/dev/null)"
	@echo ""
	@echo "=== 安装前端依赖 ==="
	@cd $(FRONTEND_DIR) && npm install
	@echo ""
	@echo "=== 安装后端依赖 ==="
	@cd $(BACKEND_DIR) && $(PIP_CMD) install -r requirements.txt
	@echo ""
	@echo "✅ 所有依赖安装完成"

frontend-build:
	@if ! command -v npm > /dev/null 2>&1; then \
		echo "❌ 未找到 npm，请先安装 Node.js"; \
		echo "   macOS: brew install node"; \
		exit 1; \
	fi
	@echo "=== 开始前端构建 ==="
	@cd $(FRONTEND_DIR) && npm run build
	@if [ -d "$(FRONTEND_DIR)/dist" ]; then \
		echo "✅ 前端构建成功，产物位于 $(FRONTEND_DIR)/dist"; \
	else \
		echo "❌ 前端构建失败，未找到 dist 目录"; \
		exit 1; \
	fi

backend-check:
	@if [ -z "$(PYTHON_CMD)" ]; then \
		echo "❌ 未找到 python3 或 python，请先安装 Python"; \
		echo "   macOS: brew install python3"; \
		exit 1; \
	fi
	@if ! command -v curl > /dev/null 2>&1; then \
		echo "❌ 未找到 curl，请先安装 curl"; \
		exit 1; \
	fi
	@echo "=== 检测后端依赖 ==="
	@if ! $(PYTHON_CMD) -c "import fastapi, uvicorn" 2>/dev/null; then \
		if [ -z "$(PIP_CMD)" ]; then \
			echo "❌ 未找到 pip，无法安装依赖"; \
			exit 1; \
		fi; \
		echo "后端依赖未安装，正在安装..."; \
		cd $(BACKEND_DIR) && $(PIP_CMD) install -r requirements.txt; \
	fi
	@echo "=== 启动后端服务并进行健康检查 ==="
	@BACKEND_LOG=$$(mktemp /tmp/backend.XXXXXX.log); \
	cd $(BACKEND_DIR) && $(PYTHON_CMD) -m uvicorn app.main:app --host 127.0.0.1 --port 8000 > $$BACKEND_LOG 2>&1 & \
	BACKEND_PID=$$!; \
	echo "后端服务 PID: $$BACKEND_PID"; \
	echo "等待服务启动..."; \
	sleep 3; \
	RETRY=0; \
	MAX_RETRIES=5; \
	while [ $$RETRY -lt $$MAX_RETRIES ]; do \
		if curl -s http://127.0.0.1:8000/api/health | grep -q "ok"; then \
			echo "✅ 后端健康检查通过"; \
			kill $$BACKEND_PID 2>/dev/null || true; \
			wait $$BACKEND_PID 2>/dev/null || true; \
			rm -f $$BACKEND_LOG; \
			exit 0; \
		fi; \
		RETRY=$$((RETRY + 1)); \
		echo "重试 $$RETRY/$$MAX_RETRIES..."; \
		sleep 2; \
	done; \
	echo "❌ 后端健康检查失败"; \
	echo "后端日志输出："; \
	sed 's/^/    /' $$BACKEND_LOG 2>/dev/null || true; \
	kill $$BACKEND_PID 2>/dev/null || true; \
	wait $$BACKEND_PID 2>/dev/null || true; \
	rm -f $$BACKEND_LOG; \
	exit 1

docker-validate:
	@echo "=== 验证 docker-compose 配置 ==="
	@if ! command -v docker > /dev/null 2>&1; then \
		echo "⚠️  未检测到 docker 命令，跳过容器配置验证"; \
		exit 0; \
	fi; \
	if docker compose config > /dev/null 2>&1; then \
		echo "✅ docker-compose 配置验证通过"; \
		docker compose config; \
	else \
		echo "❌ docker-compose 配置验证失败"; \
		docker compose config 2>&1 || true; \
		exit 1; \
	fi

verify-all:
	@if [ ! -x $(VERIFY_SCRIPT) ]; then \
		chmod +x $(VERIFY_SCRIPT); \
	fi
	@$(VERIFY_SCRIPT) --all

clean:
	@echo "=== 清理构建产物 ==="
	@rm -rf $(FRONTEND_DIR)/dist
	@rm -rf $(FRONTEND_DIR)/node_modules
	@find $(BACKEND_DIR) -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true
	@echo "✅ 清理完成"
