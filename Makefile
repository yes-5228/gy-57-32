.PHONY: help frontend-build backend-check docker-validate verify-all install-deps clean

FRONTEND_DIR := ./frontend
BACKEND_DIR := ./backend
FRONTEND_PORT := 5173
BACKEND_PORT := 8000
BACKEND_HEALTH_URL := http://127.0.0.1:$(BACKEND_PORT)/api/health

help:
	@echo "可用命令："
	@echo "  make install-deps    - 安装前后端依赖"
	@echo "  make frontend-build  - 构建前端，验证构建是否成功"
	@echo "  make backend-check   - 启动后端并验证健康检查"
	@echo "  make docker-validate - 验证 docker-compose 配置"
	@echo "  make verify-all      - 一次性执行所有验收检查"
	@echo "  make clean           - 清理构建产物和临时文件"

install-deps:
	@echo "=== 安装前端依赖 ==="
	@cd $(FRONTEND_DIR) && npm install
	@echo "=== 安装后端依赖 ==="
	@cd $(BACKEND_DIR) && pip install -r requirements.txt

frontend-build:
	@echo "=== 开始前端构建 ==="
	@cd $(FRONTEND_DIR) && npm run build
	@if [ -d "$(FRONTEND_DIR)/dist" ]; then \
		echo "✅ 前端构建成功，产物位于 $(FRONTEND_DIR)/dist"; \
	else \
		echo "❌ 前端构建失败，未找到 dist 目录"; \
		exit 1; \
	fi

backend-check:
	@echo "=== 启动后端服务并进行健康检查 ==="
	@cd $(BACKEND_DIR) && python -m uvicorn app.main:app --host 127.0.0.1 --port $(BACKEND_PORT) & \
	BACKEND_PID=$$!; \
	echo "后端服务 PID: $$BACKEND_PID"; \
	echo "等待服务启动..."; \
	sleep 3; \
	RETRY=0; \
	MAX_RETRIES=5; \
	while [ $$RETRY -lt $$MAX_RETRIES ]; do \
		if curl -s $(BACKEND_HEALTH_URL) | grep -q "ok"; then \
			echo "✅ 后端健康检查通过"; \
			kill $$BACKEND_PID 2>/dev/null || true; \
			exit 0; \
		fi; \
		RETRY=$$((RETRY + 1)); \
		echo "重试 $$RETRY/$$MAX_RETRIES..."; \
		sleep 2; \
	done; \
	echo "❌ 后端健康检查失败"; \
	kill $$BACKEND_PID 2>/dev/null || true; \
	exit 1

docker-validate:
	@echo "=== 验证 docker-compose 配置 ==="
	@if ! command -v docker &> /dev/null; then \
		echo "⚠️  未检测到 docker 命令，跳过容器配置验证"; \
		exit 0; \
	fi; \
	if docker compose config > /dev/null 2>&1; then \
		echo "✅ docker-compose 配置验证通过"; \
		docker compose config; \
	else \
		echo "❌ docker-compose 配置验证失败"; \
		exit 1; \
	fi

verify-all:
	@echo "========================================"
	@echo "  开始本地验收检查"
	@echo "========================================"
	@$(MAKE) docker-validate
	@echo ""
	@$(MAKE) frontend-build
	@echo ""
	@$(MAKE) backend-check
	@echo ""
	@echo "========================================"
	@echo "  ✅ 所有验收检查通过！"
	@echo "========================================"

clean:
	@echo "=== 清理构建产物 ==="
	@rm -rf $(FRONTEND_DIR)/dist
	@rm -rf $(FRONTEND_DIR)/node_modules
	@rm -rf $(BACKEND_DIR)/__pycache__
	@rm -rf $(BACKEND_DIR)/app/__pycache__
	@rm -rf $(BACKEND_DIR)/app/routes/__pycache__
	@rm -rf $(BACKEND_DIR)/app/services/__pycache__
	@echo "✅ 清理完成"
