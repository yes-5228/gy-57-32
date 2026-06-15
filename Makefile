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
		echo "   macOS: brew install python3"; \
		exit 1; \
	fi
	@if [ -z "$(PIP_CMD)" ]; then \
		echo "❌ 未找到 pip3 或 pip，请先安装 pip"; \
		echo "   macOS: python3 -m ensurepip --upgrade"; \
		exit 1; \
	fi
	@if ! command -v npm > /dev/null 2>&1; then \
		echo "❌ 未找到 npm，请先安装 Node.js"; \
		echo "   macOS: brew install node"; \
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

ensure-script:
	@if [ ! -x $(VERIFY_SCRIPT) ]; then \
		chmod +x $(VERIFY_SCRIPT); \
	fi

frontend-build: ensure-script
	@$(VERIFY_SCRIPT) --frontend

backend-check: ensure-script
	@$(VERIFY_SCRIPT) --backend

docker-validate: ensure-script
	@$(VERIFY_SCRIPT) --docker

verify-all: ensure-script
	@$(VERIFY_SCRIPT) --all

clean:
	@echo "=== 清理构建产物 ==="
	@rm -rf $(FRONTEND_DIR)/dist
	@rm -rf $(FRONTEND_DIR)/node_modules
	@find $(BACKEND_DIR) -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true
	@echo "✅ 清理完成"
