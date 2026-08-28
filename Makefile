# Gold Monitor Pro v4 - Makefile
# 使用方式: make <target> 或 make help 查看所有指令

.PHONY: help test test-local test-intl test-verbose serve serve-local serve-intl serve-history check check-json lint format clean install install-scheduler uninstall-scheduler

default: help

SRC_DIR := src
TEST_DIR := tests
CONFIG_FILE := ~/.gold_monitor_pro_config.json
CACHE_DIR := /tmp

help: ## 顯示所有可用指令
	awk 'BEGIN {FS = ":.*##"; printf "\n\033[1mGold Monitor Pro v4 - 可用指令\033[0m\n\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' $(MAKEFILE_LIST)

##@ Testing
test: ## 執行所有整合測試 (10/10)
	cd $(TEST_DIR) && python3 run_all.py

test-local: ## 僅測試 gold_local 相關測試 (1-5)
	cd $(TEST_DIR) && python3 test_01_local_price_match.py && python3 test_02_cross_validate_pass.py && python3 test_03_local_alert.py && python3 test_04_cross_validate_fail.py && python3 test_05_local_baseline_fail.py

test-intl: ## 僅測試 gold_intl 相關測試 (6-10)
	cd $(TEST_DIR) && python3 test_06_intl_prices.py && python3 test_07_intl_alert.py && python3 test_08_intl_baseline_fail.py && python3 test_09_av_fallback.py && python3 test_10_cache_cleanup.py

test-verbose: ## 執行測試並顯示詳細輸出
	cd $(TEST_DIR) && python3 run_all.py 2>&1 | grep -E "(執行|測試|通過|失敗|✅|❌)"

##@ Development
check: ## 執行一次價格檢查 (text 格式)
	python3 $(SRC_DIR)/gold_local_monitor.py --check
	python3 $(SRC_DIR)/gold_intl_monitor.py --check

check-json: ## 執行一次價格檢查 (JSON 格式)
	python3 $(SRC_DIR)/gold_local_monitor.py --check --log-format json
	python3 $(SRC_DIR)/gold_intl_monitor.py --check --log-format json

check-local: ## 僅檢查本地黃金存摺
	python3 $(SRC_DIR)/gold_local_monitor.py --check

check-intl: ## 僅檢查國際金屬
	python3 $(SRC_DIR)/gold_intl_monitor.py --check

lint: ## 執行程式碼檢查
	ruff check $(SRC_DIR)/ $(TEST_DIR)/

format: ## 格式化程式碼
	ruff format $(SRC_DIR)/ $(TEST_DIR)/

type-check: ## 型別檢查
	pyright $(SRC_DIR)/ $(TEST_DIR)/

##@ Server
serve: serve-local ## 啟動本地監控 HTTP 伺服器 (預設 port 8080)
serve-local: ## 啟動 gold_local HTTP 伺服器
	echo "啟動 gold_local HTTP 伺服器 (port 8080)..."
	python3 $(SRC_DIR)/gold_local_monitor.py --serve --port 8080

serve-intl: ## 啟動 gold_intl HTTP 伺服器
	echo "啟動 gold_intl HTTP 伺服器 (port 8081)..."
	python3 $(SRC_DIR)/gold_intl_monitor.py --serve --port 8081

serve-history: ## 啟動獨立 History API 伺服器
	echo "啟動 History API 伺服器 (port 8082)..."
	python3 $(SRC_DIR)/history_api.py --port 8082

serve-all: ## 同時啟動所有伺服器 (背景執行)
	echo "啟動所有伺服器..."
	python3 $(SRC_DIR)/gold_local_monitor.py --serve --port 8080 &
	python3 $(SRC_DIR)/gold_intl_monitor.py --serve --port 8081 &
	python3 $(SRC_DIR)/history_api.py --port 8082 &
	echo "伺服器已在背景啟動:"
	echo "  gold_local:  http://localhost:8080"
	echo "  gold_intl:   http://localhost:8081"
	echo "  history_api: http://localhost:8082"
	echo ""
	echo "使用 'make stop-all' 停止所有伺服器"

stop-all: ## 停止所有背景伺服器
	pkill -f "gold_local_monitor.py --serve" 2>/dev/null || true
	pkill -f "gold_intl_monitor.py --serve" 2>/dev/null || true
	pkill -f "history_api.py" 2>/dev/null || true
	echo "所有伺服器已停止"

##@ API Testing
api-health: ## 測試 /health 端點 (需先啟動 serve)
	curl -s http://localhost:8080/health | python3 -m json.tool

api-history-local: ## 測試本地歷史 API
	curl -s "http://localhost:8080/api/v1/history/gold_local?days=7" | python3 -m json.tool

api-history-intl: ## 測試國際歷史 API
	curl -s "http://localhost:8081/api/v1/history/gold_intl?days=7" | python3 -m json.tool
	curl -s "http://localhost:8081/api/v1/history/silver_intl?days=7" | python3 -m json.tool
	curl -s "http://localhost:8081/api/v1/history/platinum_intl?days=7" | python3 -m json.tool

api-all: api-health api-history-local api-history-intl ## 測試所有 API 端點

##@ Configuration
config-example: ## 複製範例配置到 ~/.gold_monitor_pro_config.json
	mkdir -p ~/.gold_monitor_pro_config.json
	cp config.example.json $(CONFIG_FILE)
	echo "已複製 config.example.json 到 $(CONFIG_FILE)"
	echo "請編輯該檔案填入 API keys 和 Telegram/Discord/Email 參數"

config-show: ## 顯示目前配置
	cat $(CONFIG_FILE) | python3 -m json.tool

config-edit: ## 編輯配置檔
	$${EDITOR:-vim} $(CONFIG_FILE)

config-test: ## 驗證配置檔語法
	python3 -c "import json,os; json.load(open(os.path.expanduser('$(CONFIG_FILE)')))" && echo "✅ 配置檔語法正確"

##@ Cache Management
cache-show: ## 顯示所有快取檔案
	ls -la $(CACHE_DIR)/gold_monitor*.json 2>/dev/null || echo "無快取檔案"

cache-clean: ## 清除所有快取
	rm -f $(CACHE_DIR)/gold_monitor*.json
	echo "已清除所有快取"

cache-clean-old: ## 清除 7 天前的快取 (手動觸發)
	python3 -c "import os, time; cache_dir='$(CACHE_DIR)'; now=time.time(); [os.remove(os.path.join(cache_dir, f)) or print(f'已刪除: {f}') for f in os.listdir(cache_dir) if f.startswith('gold_monitor') and now - os.path.getmtime(os.path.join(cache_dir, f)) > 7*86400]"

##@ Alert Testing
alert-test-local: ## 測試本地 Alert (暫時降低閾值)
	python3 -c "import json,os,sys; sys.path.insert(0,'src'); p=os.path.expanduser('$(CONFIG_FILE)'); c=json.load(open(p)); o=c['thresholds']['gold_local']; c['thresholds']['gold_local']=1; json.dump(c,open(p,'w'),indent=2); from gold_local_monitor import GoldLocalMonitor; GoldLocalMonitor().check(); c['thresholds']['gold_local']=o; json.dump(c,open(p,'w'),indent=2); print('local alert test done; threshold restored to',o)"

alert-test-intl: ## 測試國際 Alert (暫時降低閾值)
	python3 -c "import json,os,sys; sys.path.insert(0,'src'); p=os.path.expanduser('$(CONFIG_FILE)'); c=json.load(open(p)); o=c['thresholds']['gold_intl']; c['thresholds']['gold_intl']=0.01; json.dump(c,open(p,'w'),indent=2); from gold_intl_monitor import GoldIntlMonitor; GoldIntlMonitor().check('gold'); c['thresholds']['gold_intl']=o; json.dump(c,open(p,'w'),indent=2); print('intl alert test done; threshold restored to',o)"

alert-test-all: alert-test-local alert-test-intl ## 測試所有 Alert

##@ Installation
install: ## 安裝依賴套件
	pip3 install -q playwright ruff pyright
	playwright install chromium
	echo "✅ 依賴安裝完成"

install-dev: install ## 安裝開發依賴 (含測試工具)
	pip3 install -q pytest pytest-asyncio
	echo "✅ 開發依賴安裝完成"


##@ Scheduler
install-scheduler: ## 安裝 macOS launchd 自動排程 (local/intl/history)
	./scripts/install_scheduler.sh

uninstall-scheduler: ## 移除 launchd 自動排程
	launchctl unload $(HOME)/Library/LaunchAgents/com.goldmonitor.local.plist 2>/dev/null || true
	launchctl unload $(HOME)/Library/LaunchAgents/com.goldmonitor.intl.plist 2>/dev/null || true
	launchctl unload $(HOME)/Library/LaunchAgents/com.goldmonitor.history.plist 2>/dev/null || true
	rm -f $(HOME)/Library/LaunchAgents/com.goldmonitor.local.plist $(HOME)/Library/LaunchAgents/com.goldmonitor.intl.plist $(HOME)/Library/LaunchAgents/com.goldmonitor.history.plist
	echo "已移除自動排程"
##@ Maintenance
clean: stop-all cache-clean ## 停止伺服器並清除快取
	find . -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
	find . -name "*.pyc" -delete 2>/dev/null || true
	echo "✅ 清理完成"

status: ## 顯示專案狀態
	echo "\n\033[1m=== 專案狀態 ===\033[0m"
	echo "程式碼:"
	ls -la $(SRC_DIR)/*.py
	echo "\n測試:"
	ls $(TEST_DIR)/test_*.py | wc -l | xargs echo "測試檔案數:"
	echo "\n配置檔:"
	test -f $(CONFIG_FILE) && echo "  ✅ 存在" || echo "  ❌ 不存在 (執行 make config-example)"
	echo "\n快取:"
	ls $(CACHE_DIR)/gold_monitor*.json 2>/dev/null | wc -l | xargs echo "快取檔案數:"
	echo "\nGit 狀態:"
	git status --short

##@ CI/CD
ci: lint type-check test ## CI 流程 (lint + type-check + test)
	echo "\n✅ CI 通過"

PORT ?= 8080
DAYS ?= 7
