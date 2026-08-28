# Gold Monitor Pro v4

**獨立運作的貴金屬價格監控系統** — 將台灣銀行黃金存摺與國際現貨（黃金/白銀/鉑金）拆分為兩支獨立程式，支援交叉驗證、多來源 fallback、快取比對與 Telegram 通知。

---

## Overview

Gold Monitor Pro v4 解決原版單一監控程式的五大問題：

1. **台銀 day page 偶發錯誤** → 玉山銀行交叉驗證，差價 > 5 元發警告不發 alert
2. **台銀不提供銀/鉑金** → 移除 BOTAdapter，純 Yahoo Finance + Alpha Vantage fallback
3. **存摺 vs 國際報價混用** → 拆分為 4 個獨立監控物件，各自獨立快取與閾值
4. **依賴 SQLite** → 改用 `/tmp/` JSON 檔案快取，零資料庫相依
5. **週一特殊邏輯缺漏** → 統一「同日 intraday 前一筆 / 上一營業日（週五）收盤」比對基準

---

## Features

### 核心功能

| 監控物件 | ID | 資料來源 | 比對基準 | 閾值 |
|---------|-----|----------|----------|------|
| 📊 台銀黃金存摺 | `gold_local` | 台灣銀行 day page（主）<br>玉山銀行（交叉驗證） | 同日倒數第二筆 / 上一營業日收盤 | 30 NTD |
| 🌐 國際黃金現貨 | `gold_intl` | Yahoo Finance GC=F（主）<br>Alpha Vantage（備用） | 同日上一筆 / 上一營業日收盤 | 25 USD |
| 🌐 國際白銀現貨 | `silver_intl` | Yahoo Finance SI=F（主）<br>Alpha Vantage（備用） | 同日上一筆 / 上一營業日收盤 | 20 USD |
| 🌐 國際鉑金現貨 | `platinum_intl` | Yahoo Finance PL=F（主）<br>Alpha Vantage（備用） | 同日上一筆 / 上一營業日收盤 | 15 USD |

### 技術特色

- **交叉驗證**：台銀 vs 玉山銀行，差價 ≤ 5 元才發 alert，否則發「資料異常」警告
- **Cloudflare Bypass**：台銀 day page 被擋時自動改用 Jina Reader (r.jina.ai) 取得乾淨 markdown
- **多來源 Fallback**：Yahoo Finance 失敗自動切換 Alpha Vantage
- **快取優先比對**：10 分鐘（本地） / 60 分鐘（國際）內用快取，超時才抓前一筆或前一營業日
- **自動清理**：快取檔案超過 7 天自動刪除
- **雙輸出通道**：stdout 列印（測試/除錯）+ Telegram Bot（可選啟用）
- **獨立部署**：兩支程式可分別排程，互不干擾

---

## Architecture

```
gold-monitor-pro/
├── gold_local_monitor.py     # 📊 黃金存摺（台銀 + 玉山交叉驗證）
├── gold_intl_monitor.py      # 🌐 國際金屬（金/銀/鉑 Yahoo + AV）
├── tests/                    # 10 個整合測試
│   ├── run_all.py
│   ├── test_01_local_price_match.py
│   ├── test_02_cross_validate_pass.py
│   ├── test_03_local_alert.py
│   ├── test_04_cross_validate_fail.py
│   ├── test_05_local_baseline_fail.py
│   ├── test_06_intl_prices.py
│   ├── test_07_intl_alert.py
│   ├── test_08_intl_baseline_fail.py
│   ├── test_09_av_fallback.py
│   └── test_10_cache_cleanup.py
└── ~/.qclaw/gold_monitor_pro_config.json  # 共用設定檔
```

### 資料流

**gold_local_monitor.py**
```
Taiwan Bank day page (rate.bot.com.tw/gold/chart/day)
    ↓ Cloudflare 擋截?
Jina Reader (r.jina.ai/https://...) → HTML/markdown → parse
    ↓
解析價格表格 → LocalGoldPrice(buy, sell, time, date)
    ↓
交叉驗證：fetch_esun_gold_price() → JSON-LD PriceSpecification
    ↓ diff <= 5 元?
比對基準：快取(10 min) → day page 倒數第二筆 → 前一營業日收盤
    ↓ change >= threshold?
AlertManager.send_alert() → stdout + (Telegram)
    ↓
更新快取 → _cleanup_old_cache(7 天)
```

**gold_intl_monitor.py**
```
Yahoo Finance (GC=F/SI=F/PL=F + USDTWD=X)
    ↓ 失敗?
Alpha Vantage Adapter → fallback
    ↓
InternationalPrice(metal, price, fx_rate, source, timestamp)
    ↓
比對基準：快取(60 min) → Yahoo 前一小時收盤 → 前一營業日收盤
    ↓ change >= threshold?
AlertManager.send_alert() → stdout + (Telegram)
    ↓
更新快取 → _cleanup_old_cache(7 天)
```

---

## Requirements

- **Python** ≥ 3.11
- **系統依賴**：`curl`、`python3`、`pip3`
- **外部服務存取**：
  - Taiwan Bank (rate.bot.com.tw) — HTTP
  - Esun Bank (wealth.esunbank.com) — HTTP
  - Jina Reader (r.jina.ai) — HTTP
  - Yahoo Finance (query1.finance.yahoo.com) — HTTP
  - Alpha Vantage (www.alphavantage.co) — HTTPS + API Key
  - Telegram Bot API (api.telegram.org) — HTTPS（選用）

### Python 套件

標準庫模組：`json`、`os`、`re`、`sys`、`urllib`、`datetime`、`typing`、`dataclasses`

外部套件（需安裝）：
```bash
pip3 install playwright  # 僅 gold_local_monitor 的 BOTAdapter fallback 時需用
```

> 注：Playwright 僅在台銀主要來源與 Jina Reader 都失敗時作為最後 fallback 使用。一般情況下不會觸發。

---

## Installation

```bash
# 1. 取得程式碼
cd /path/to/gold-monitor-pro

# 2. 安裝相依套件（可選，Playwright fallback 用）
pip3 install playwright
playwright install chromium

# 3. 建立設定檔
mkdir -p ~/.qclaw
cp config.example.json ~/.qclaw/gold_monitor_pro_config.json
# 編輯設定檔，填入 API keys 與 Telegram 參數
```

---

## Configuration

設定檔位置：`~/.qclaw/gold_monitor_pro_config.json`

```json
{
  "thresholds": {
    "gold_local": 30,
    "gold_intl": 25,
    "silver_intl": 20,
    "platinum_intl": 15
  },
  "channels": {
    "telegram": {
      "enabled": false,
      "bot_token": "<your-bot-token>",
      "chat_id": "<your-chat-id>"
    }
  },
  "alpha_vantage": {
    "api_key": "<your-alpha-vantage-api-key>",
    "enabled": true
  },
  "yahoo_finance": {
    "enabled": true,
    "fallback_to_alpha_vantage": true
  }
}
```

| 參數 | 說明 | 預設值 |
|------|------|--------|
| `thresholds.gold_local` | 台銀黃金存摺變動門檻 (NTD/gram) | 30 |
| `thresholds.gold_intl` | 國際黃金變動門檻 (USD/oz) | 25 |
| `thresholds.silver_intl` | 國際白銀變動門檻 (USD/oz) | 20 |
| `thresholds.platinum_intl` | 國際鉑金變動門檻 (USD/oz) | 15 |
| `channels.telegram.enabled` | 是否啟用 Telegram 通知 | `false` |
| `channels.telegram.bot_token` | Telegram Bot Token | `<your-bot-token>` |
| `channels.telegram.chat_id` | 接收訊息的 Chat ID | `<your-chat-id>` |
| `alpha_vantage.api_key` | Alpha Vantage API Key | `<your-api-key>` |
| `alpha_vantage.enabled` | 是否啟用 Alpha Vantage fallback | `true` |
| `yahoo_finance.enabled` | 是否啟用 Yahoo Finance | `true` |
| `yahoo_finance.fallback_to_alpha_vantage` | Yahoo 失敗時是否嘗試 AV | `true` |

> **注意**：secrets 請勿提交至版本控制。範例值請以 `<your-...>` 佔位符替代。

---

## Quick Start

```bash
# 1. 進入專案目錄
cd /path/to/gold-monitor-pro

# 2. 測試本地黃金存摺監控
python3 gold_local_monitor.py --check

# 3. 測試國際金屬監控
python3 gold_intl_monitor.py --check

# 4. 執行完整測試套件
cd tests && python3 run_all.py
```

預期輸出（stdout 範例）：
```
📊 台銀黃金存摺：sell=4706 buy=4655 (09:14)
   日內共 3 筆報價
🔍 交叉驗證：台銀 sell=4706 vs 玉山 sell=4706（差 0 元）
# 無變動超過閾值 → 無 alert

🌐 國際黃金現貨：$4648.3 USD/oz (yahoo)
🌐 國際白銀現貨：$70.35 USD/oz (yahoo)
🌐 國際鉑金現貨：$1857.0 USD/oz (yahoo)
# 無變動超過閾值 → 無 alert
```

---

## Usage

### CLI 參數

兩支程式皆支援：

| 參數 | 說明 |
|------|------|
| `--check` | 執行單次價格檢查與比對（預設行為） |
| `--help` | 顯示說明 |

```bash
# 單次檢查（預設）
python3 gold_local_monitor.py --check
python3 gold_intl_monitor.py --check

# 查看說明
python3 gold_local_monitor.py --help
python3 gold_intl_monitor.py --help
```

### 排程建議

| 程式 | 建議頻率 | 排程範例 (cron) |
|------|----------|-----------------|
| `gold_local_monitor.py` | 10 分鐘（交易時段） | `*/10 9-15 * * 1-5` |
| `gold_intl_monitor.py` | 60 分鐘（全天候） | `0 * * * *` |

> 實際排程視交易時段與需求調整。台銀交易時間約 09:00–15:30（週一至週五）。

### 手動觸發 Alert 測試

暫時降低閾值確認 alert 格式：

```bash
# 修改設定檔或程式暫時調低
# gold_local: threshold 30 → 1
# gold_intl: threshold 25 → 0.01
# 執行 --check 觀察 alert 輸出
# 完成後恢復原閾值
```

---

## Data Model

### LocalGoldPrice (gold_local_monitor.py)

```python
@dataclass
class LocalGoldPrice:
    buy: int          # 銀行買進價 (NTD/gram)
    sell: int         # 銀行賣出價 (NTD/gram)
    time: str         # 報價時間 HH:MM
    date: str         # 報價日期 YYYY-MM-DD
    source: str       # "taiwan_bank" 或 "esun"
    timestamp: str    # ISO 8601 完整時間戳
```

### InternationalPrice (gold_intl_monitor.py)

```python
@dataclass
class InternationalPrice:
    metal: str        # "gold" / "silver" / "platinum"
    price: float      # 現貨價格 (USD/oz)
    fx_rate: float    # USD/TWD 匯率
    source: str       # "yahoo" 或 "alpha_vantage"
    timestamp: str    # ISO 8601 完整時間戳
```

### 快取檔案結構

**`/tmp/gold_monitor_local_baseline.json`**
```json
{
  "price": {"buy": 4655, "sell": 4706, "time": "09:14", "date": "2026-08-28", "source": "taiwan_bank", "timestamp": "2026-08-28T09:14:00"},
  "updated_at": "2026-08-28T09:14:00"
}
```

**`/tmp/gold_monitor_intl_gold.json`**（silver/platinum 同理）
```json
{
  "price": {"metal": "gold", "price": 4648.3, "fx_rate": 31.62, "source": "yahoo", "timestamp": "2026-08-28T09:30:00"},
  "updated_at": "2026-08-28T09:30:00"
}
```

---

## Error Handling

| 情境 | 處理方式 |
|------|----------|
| 台銀 day page 連線失敗 / Cloudflare 擋截 | 自動嘗試 Jina Reader bypass |
| Jina Reader 也失敗 | 回傳 None，改用快取或前一營業日 |
| 玉山銀行抓取失敗 | 跳過交叉驗證，直接用台銀資料（若台銀也失敗則看快取） |
| Yahoo Finance 失敗 | 啟用 Alpha Vantage fallback（需 API key） |
| Alpha Vantage 也失敗 | 回傳 None，改用快取或前一小時收盤 |
| 快取不存在 / 過期 / 損毀 | 忽略快取，改用前一筆 / 前一營業日 |
| 所有基準來源都失敗 | 發送「基準取得失敗」alert，含詳細失敗原因 |
| Telegram 發送失敗 | 僅 stdout 列印，不阻斷主流程 |
| BOTAdapter (Playwright) 初始化失敗 | try/except 捕獲，記錄警告繼續執行 |

---

## Logging and Observability

- **Stdout**：所有 alert 訊息（含 HTML 格式）皆列印至 stdout，便於測試驗證與管線整合
- **結構化日誌**：`[NEEDS VERIFICATION]` — 目前無 JSON 結構化日誌，僅 stdout 文字輸出
- **錯誤可見性**：關鍵失敗（抓取失敗、解析失敗、快取讀寫錯誤）會印出錯誤訊息與堆疊

---

## Testing

### 測試套件

```bash
cd tests
python3 run_all.py
```

### 測試案例 (10/10 通過)

| # | 測試 | 驗證重點 |
|---|------|----------|
| 1 | `test_01_local_price_match.py` | 台銀 day page 價格與官網一致（Jina Reader） |
| 2 | `test_02_cross_validate_pass.py` | 台銀 vs 玉山 差 ≤ 5 元，交叉驗證通過 |
| 3 | `test_03_local_alert.py` | gold_local alert 觸發，含 📊台銀黃金存摺 標籤 |
| 4 | `test_04_cross_validate_fail.py` | 差 > 5 元 → 發警告不發 alert |
| 5 | `test_05_local_baseline_fail.py` | 基準取得失敗 → alert 含快取狀態、rows 數、前一營業日結果 |
| 6 | `test_06_intl_prices.py` | 三金屬皆取得 Yahoo Finance 報價 |
| 7 | `test_07_intl_alert.py` | gold_intl alert 觸發，含 🌐國際黃金現貨 標籤 |
| 8 | `test_08_intl_baseline_fail.py` | intl 基準失敗 → alert 含快取狀態、前一小時、金屬名稱 |
| 9 | `test_09_av_fallback.py` | Yahoo 失敗 → Alpha Vantage fallback，source=alpha_vantage |
| 10 | `test_10_cache_cleanup.py` | 8 天前快取檔案被自動刪除 |

> 注：測試 2/3 依賴即時市場資料。當台銀與玉山實際報價差異 > 5 元時，測試會顯示「交叉驗證失敗」（此為正確行為，非程式錯誤）。

---

## Build

無建置步驟。純 Python 腳本，直接執行。

---

## Deployment

`[NEEDS VERIFICATION]` — 專案無標準化部署文件。建議部署方式：

1. **手動部署**：將 `gold_local_monitor.py`、`gold_intl_monitor.py` 複製至執行環境（如 `/usr/local/bin/` 或專用目錄）
2. **設定檔**：部署 `~/.qclaw/gold_monitor_pro_config.json` 至執行使用者家目錄
3. **排程**：使用 `cron` 或 `systemd timer` 定期執行 `--check`
4. **依賴**：確保目標機器有 Python 3.11+、網路存取權限、Playwright（選用）

```bash
# 範例：手動部署到 ~/scripts/
cp gold_local_monitor.py gold_intl_monitor.py ~/scripts/
chmod +x ~/scripts/gold_*_monitor.py
```

---

## Security

- **Secrets 管理**：API keys、Bot tokens 僅存於本地設定檔（`~/.qclaw/gold_monitor_pro_config.json`），不進版控
- **網路傳輸**：所有外部 API 均使用 HTTPS（Alpha Vantage、Telegram、Yahoo Finance）
- **輸入驗證**：解析網頁/JSON 時使用 regex 與結構化提取，無 `eval()`/`exec()`
- **權限最小化**：快取寫入 `/tmp/`，不需 root 權限
- **無認證機制**：程式本身無內建認證，依賴作業系統檔案權限保護設定檔

---

## Troubleshooting

| 現象 | 可能原因 | 排查步驟 |
|------|----------|----------|
| `gold_local_monitor.py` 無輸出/報錯 | 台銀、玉山、Jina Reader 皆失敗 | 檢查網路連線；手動 `curl` 測試三個端點 |
| 交叉驗證頻繁失敗 | 台銀與玉山報價天然差異 > 5 元 | 觀察實際報價差異；必要時調整 `CROSS_VALIDATE_THRESHOLD` |
| 國際金屬無資料 | Yahoo Finance 限流 / Alpha Vantage key 無效 | 檢查 API key；確認 `yahoo_finance.enabled=true` |
| Telegram 不收到訊息 | `enabled=false` 或 token/chat_id 錯誤 | 檢查設定檔；手動 `curl` 測試 Bot API |
| 快取未自動清理 | `_cleanup_old_cache` 未被呼叫 | 確認 `_save_json_cache` 有呼叫 cleanup；檢查檔案 mtime |
| 星期一比對錯誤 | `fetch_prev_business_day_close` 抓不到上週五 | 手動測試台銀歷史頁面；確認連假邏輯 |

---

## Limitations

| 限制 | 說明 |
|------|------|
| **無 history cache** | 規格書規劃的 `/tmp/gold_monitor_history.json`（週五寫入、週一讀取）未實作。目前週一改用「往前找最多 5 天找前一營業日」邏輯直接抓台銀歷史頁面。 |
| **無 `--daily` 模式** | 規格書提及的每日模式已移除，快取清理改為寫入時自動執行。 |
| **Playwright 非必要** | 僅作為台銀+Jina 都失敗時的最後 fallback，一般不會觸發。 |
| **單執行緒** | 無並發處理，若需高頻監控請自行多程序排程。 |
| **無持久化資料庫** | 僅 `/tmp/` 快取，重開機即遺失歷史基準。 |
| **Alpha Vantage 限制** | 免費版每日 25 次請求，分鐘 5 次。高頻排程可能觸及限制。 |
| **Yahoo Finance 無 SLA** | 非官方 API，可能隨時變更回應格式或限流。 |
| **Jina Reader 依賴第三方** | `r.jina.ai` 為免費服務，無可用性保證。 |

---

## Development Guide

### 專案結構

```
gold-monitor-pro/
├── gold_local_monitor.py      # 主程式：台銀黃金存摺
├── gold_intl_monitor.py       # 主程式：國際金屬
├── tests/                     # 整合測試
│   ├── run_all.py             # 測試入口
│   └── test_*.py              # 10 個測試案例
└── config.example.json        # 設定檔範本（建議新增）
```

### 開發流程

1. 修改程式碼
2. 執行測試：`cd tests && python3 run_all.py`
3. 手動驗證：`python3 gold_local_monitor.py --check`
4. 更新設定檔範本（如有新增參數）
5. 提交變更

### 代碼風格

- Python 3.11+ type hints
- `ruff check` / `ruff format` / `pyright` 通過
- 函數、類別有 docstring
- 關鍵邏輯有測試覆蓋

### 新增監控物件

1. 在 `ConfigManager.DEFAULT_CONFIG` 加入閾值
2. 在對應 monitor 類別加入處理邏輯
3. 在 `AlertManager` 加入訊息模板
4. 新增整合測試

---

## Documentation

- 規格書：`../ai-tasks/gold-monitor-pro/spec.md`
- 任務紀錄：`../ai-tasks/gold-monitor-pro/tasks/*.md`
- 設定檔範本：`config.example.json`（需自行建立）

---

> README 產生時間：2026-08-28  
> 依據：source code (gold_local_monitor.py, gold_intl_monitor.py)、spec.md、config.json、tests/ 測試結果

---
## License

本專案採用 **Apache License 2.0** 授權。

- 完整授權條款見 [`LICENSE`](LICENSE)（專案根目錄）
- Apache-2.0 官方條款：<https://www.apache.org/licenses/LICENSE-2.0>
- 版權與貢獻者資訊以 LICENSE 檔案為準

> 本專案為研究/模擬用途，授權條款不構成任何投資建議或保證；
> 使用/修改/再散佈前請詳閱 LICENSE 全文。

本專案僅供個人量化研究與教育用途。資料來源（FinMind、TWSE、TPEX）之使用請遵守各平台之服務條款。

Proprietary - All rights reserved.

---

## Contributing

1. Fork 專案
2. 建立 feature branch
3. 修改並通過所有測試
4. 發起 Pull Request

---

## 貢獻指南

歡迎提交 Issue 和 Pull Request。

## 聯繫方式

如有問題或建議，請創建 Issue。

