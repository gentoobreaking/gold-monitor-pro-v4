#!/usr/bin/env python3
"""
Price History Chart API
提供最近 N 天的價格歷史資料，供前端繪製走勢圖。
"""

import json
import os
import sys
from datetime import datetime, timedelta
from http.server import HTTPServer, BaseHTTPRequestHandler
from typing import Dict, List, Optional, Any
from urllib.parse import urlparse, parse_qs

# 導入現有模組
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gold_local_monitor import LOCAL_CACHE_FILE, CACHE_MAX_DAYS, _load_json_cache
from gold_intl_monitor import CACHE_DIR, _intl_cache_file

HISTORY_CACHE_FILE = os.path.join(CACHE_DIR, "gold_monitor_history.json")
DEFAULT_HISTORY_DAYS = 7
INTL_METALS = ["gold", "silver", "platinum"]
DASHBOARD_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dashboard.html")


class HistoryAPIHandler(BaseHTTPRequestHandler):
    """HTTP request handler for history API"""

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)

        # 儀表板首頁 (T015)
        if path == "/" or path == "/index.html":
            self.send_static_file(DASHBOARD_FILE, "text/html; charset=utf-8")
            return

        # CORS headers
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

        if path == "/health":
            self.handle_health()
        elif path == "/api/v1/latest":
            self.handle_latest()
        elif path.startswith("/api/v1/history/"):
            metal = path.split("/")[-1]
            days = int(query.get("days", [DEFAULT_HISTORY_DAYS])[0])
            self.handle_history(metal, days)
        else:
            self.send_error(404, "Not Found")

    def send_static_file(self, file_path: str, content_type: str):
        """Serve a small static file (used by the dashboard route)."""
        try:
            with open(file_path, "rb") as f:
                body = f.read()
        except OSError:
            self.send_response(404)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"Not Found")
            return
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def handle_health(self):
        """Health check endpoint"""
        sources = {
            "taiwan_bank": "unknown",
            "esun_bank": "unknown",
            "yahoo_finance": "unknown",
        }

        # 檢查台銀本地快取
        if os.path.exists(LOCAL_CACHE_FILE):
            sources["taiwan_bank"] = "ok"

        # 檢查玉山銀行 - 嘗試快速連線測試
        try:
            req = urllib.request.Request(
                "https://wealth.esunbank.com/zh-tw/gold/price/current-price",
                headers={"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"}
            )
            urllib.request.urlopen(req, timeout=5)
            sources["esun_bank"] = "ok"
        except Exception:
            sources["esun_bank"] = "unreachable"

        # 檢查 Yahoo Finance - 檢查國際金屬快取
        intl_count = sum(1 for m in INTL_METALS if os.path.exists(_intl_cache_file(m)))
        if intl_count > 0:
            sources["yahoo_finance"] = f"ok ({intl_count}/3 metals cached)"
        else:
            sources["yahoo_finance"] = "no cache"

        response = {
            "status": "ok",
            "sources": sources,
            "metals": self.get_metals_health(),
            "timestamp": datetime.now().isoformat()
        }
        self.wfile.write(json.dumps(response, ensure_ascii=False).encode("utf-8"))

    def handle_history(self, metal: str, days: int):
        """Get price history for a metal"""
        cutoff = datetime.now() - timedelta(days=days)
        history = []

        if metal == "gold_local":
            history = self.get_local_history(cutoff)
        elif metal in ["gold_intl", "silver_intl", "platinum_intl"]:
            history = self.get_intl_history(metal, cutoff)
        else:
            self.send_error(400, f"Unknown metal: {metal}")
            return

        response = {
            "metal": metal,
            "days": days,
            "count": len(history),
            "data": history
        }
        self.wfile.write(json.dumps(response, ensure_ascii=False).encode("utf-8"))

    def handle_latest(self):
        """即時價格 + 相對基準變動"""
        data = self.get_latest()
        self.wfile.write(json.dumps(data, ensure_ascii=False).encode("utf-8"))

    def get_latest(self) -> Dict:
        """組裝四個監控物件的最新價格與相對基準變動"""
        result: Dict[str, Any] = {"gold_local": self._local_latest()}
        for m in INTL_METALS:
            result[f"{m}_intl"] = self._intl_latest(m)
        result["timestamp"] = datetime.now().isoformat()
        return result

    def _local_latest(self) -> Optional[Dict]:
        if not os.path.exists(LOCAL_CACHE_FILE):
            return None
        cache = _load_json_cache(LOCAL_CACHE_FILE)
        if not cache:
            return None
        price = cache.get("price") or cache.get("now")
        if not price:
            return None
        updated_at = cache.get("updated_at")
        buy = price.get("buy")
        sell = price.get("sell")
        entry = {
            "buy": buy,
            "sell": sell,
            "source": price.get("source"),
            "timestamp": updated_at,
            "updated_at": updated_at,
        }
        base_buy = price.get("baseline_buy")
        base_sell = price.get("baseline_sell")
        if buy is not None and base_buy is not None:
            entry["change_buy"] = round(buy - base_buy, 2)
            entry["change_buy_pct"] = round((buy - base_buy) / base_buy * 100, 2) if base_buy else None
        if sell is not None and base_sell is not None:
            entry["change_sell"] = round(sell - base_sell, 2)
            entry["change_sell_pct"] = round((sell - base_sell) / base_sell * 100, 2) if base_sell else None
        return entry

    def _intl_latest(self, metal_key: str) -> Optional[Dict]:
        cf = _intl_cache_file(metal_key)
        if not os.path.exists(cf):
            return None
        cache = _load_json_cache(cf)
        if not cache:
            return None
        price = cache.get("price")
        updated_at = cache.get("updated_at")
        entry = {
            "price": price,
            "fx_rate": cache.get("fx_rate"),
            "source": cache.get("source"),
            "timestamp": updated_at,
            "updated_at": updated_at,
        }
        base = cache.get("baseline_price")
        if price is not None and base is not None:
            entry["change"] = round(price - base, 2)
            entry["change_pct"] = round((price - base) / base * 100, 2) if base else None
        return entry

    def get_local_history(self, cutoff: datetime) -> List[Dict]:
        """Get gold_local price history from cache"""
        history = []

        # 讀取 history cache（如果存在）
        if os.path.exists(HISTORY_CACHE_FILE):
            data = _load_json_cache(HISTORY_CACHE_FILE)
            if data and "history" in data:
                for entry in data["history"]:
                    ts = datetime.fromisoformat(entry["timestamp"])
                    if ts >= cutoff:
                        history.append({
                            "timestamp": entry["timestamp"],
                            "buy": entry["buy"],
                            "sell": entry["sell"],
                            "baseline_buy": entry.get("baseline_buy"),
                            "baseline_sell": entry.get("baseline_sell"),
                        })

        # 讀取 baseline cache 當作最新一筆
        if os.path.exists(LOCAL_CACHE_FILE):
            cache = _load_json_cache(LOCAL_CACHE_FILE)
            if cache:
                # 兼容兩種格式：新格式有 price，舊格式有 now
                price_data = cache.get("price") or cache.get("now")
                if price_data:
                    entry = {
                        "timestamp": cache["updated_at"],
                        "buy": price_data.get("buy"),
                        "sell": price_data.get("sell"),
                        "baseline_buy": price_data.get("baseline_buy"),
                        "baseline_sell": price_data.get("baseline_sell"),
                    }
                    ts = datetime.fromisoformat(entry["timestamp"])
                    if ts >= cutoff and entry["buy"] is not None:
                        history.append(entry)

        # 去重並排序
        seen = set()
        unique = []
        for h in history:
            key = h["timestamp"]
            if key not in seen:
                seen.add(key)
                unique.append(h)

        return sorted(unique, key=lambda x: x["timestamp"])

    def get_intl_history(self, metal: str, cutoff: datetime) -> List[Dict]:
        """Get international metal price history"""
        history = []
        metal_key = metal.replace("_intl", "")
        cache_file = _intl_cache_file(metal_key)

        if os.path.exists(cache_file):
            cache = _load_json_cache(cache_file)
            if cache and "price" in cache:
                entry = {
                    "timestamp": cache["updated_at"],
                    "price": cache["price"],
                    "fx_rate": cache.get("fx_rate"),
                    "source": cache.get("source"),
                }
                ts = datetime.fromisoformat(entry["timestamp"])
                if ts >= cutoff:
                    history.append(entry)

        return history

    def get_metals_health(self) -> Dict:
        """各金屬最後更新時間與年齡（秒）"""
        metals: Dict[str, Any] = {"gold_local": self._cache_meta(LOCAL_CACHE_FILE)}
        for m in INTL_METALS:
            metals[f"{m}_intl"] = self._cache_meta(_intl_cache_file(m))
        return metals

    def _cache_meta(self, path: str) -> Optional[Dict]:
        if not os.path.exists(path):
            return None
        c = _load_json_cache(path)
        if not c:
            return None
        ua = c.get("updated_at")
        return {"last_update": ua, "age_seconds": self._metal_age(ua)}

    def _metal_age(self, updated_at: Optional[str]) -> Optional[int]:
        if not updated_at:
            return None
        try:
            ts = datetime.fromisoformat(updated_at)
            return int((datetime.now() - ts).total_seconds())
        except Exception:
            return None

    def log_message(self, format, *args):
        """Suppress default log messages"""
        pass


def run_server(host: str = "0.0.0.0", port: int = 8080):
    """Run the history API server"""
    server = HTTPServer((host, port), HistoryAPIHandler)
    print(f"History API server running on http://{host}:{port}")
    print(f"Endpoints:")
    print(f"  GET /health")
    print(f"  GET /api/v1/latest")
    print(f"  GET /api/v1/history/gold_local?days=7")
    print(f"  GET /api/v1/history/gold_intl?days=7")
    print(f"  GET /api/v1/history/silver_intl?days=7")
    print(f"  GET /api/v1/history/platinum_intl?days=7")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down server...")
        server.shutdown()


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description="Price History Chart API")
    parser.add_argument("--host", default="0.0.0.0", help="Bind host")
    parser.add_argument("--port", type=int, default=8080, help="Bind port")
    args = parser.parse_args()
    run_server(args.host, args.port)
