#!/usr/bin/env bash
#
# install_scheduler.sh — 安裝 gold-monitor-pro 的 macOS launchd 自動排程
#
# 產生三個 LaunchAgent plist 並 load：
#   com.goldmonitor.local   — 台銀黃金存摺，交易時段每 10 分鐘 (週一~週五 09:00-15:50)
#   com.goldmonitor.intl    — 國際金屬，每小時
#   com.goldmonitor.history — History API + 儀表板，開機常駐
#
# 用法：
#   ./scripts/install_scheduler.sh          # 安裝並啟用
#   ./scripts/install_scheduler.sh --remove # 移除並停用
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PYTHON="$(command -v python3)"
AGENT_DIR="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/.gold_monitor_pro/logs"
LOCAL_PLIST="$AGENT_DIR/com.goldmonitor.local.plist"
INTL_PLIST="$AGENT_DIR/com.goldmonitor.intl.plist"
HISTORY_PLIST="$AGENT_DIR/com.goldmonitor.history.plist"

remove_mode=0
[[ "${1:-}" == "--remove" ]] && remove_mode=1

mkdir -p "$AGENT_DIR" "$LOG_DIR"

gen_local() {
  local entries=""
  for wd in 1 2 3 4 5; do
    for h in 9 10 11 12 13 14 15; do
      for m in 0 10 20 30 40 50; do
        entries+="    <dict><key>Weekday</key><integer>$wd</integer><key>Hour</key><integer>$h</integer><key>Minute</key><integer>$m</integer></dict>"$'\n'
      done
    done
  done
  cat > "$LOCAL_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.goldmonitor.local</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PYTHON</string>
    <string>$PROJECT_DIR/src/gold_local_monitor.py</string>
    <string>--check</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$entries  </array>
  <key>StandardOutPath</key><string>$LOG_DIR/local.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/local.err</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
</dict>
</plist>
EOF
}

gen_intl() {
  cat > "$INTL_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.goldmonitor.intl</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PYTHON</string>
    <string>$PROJECT_DIR/src/gold_intl_monitor.py</string>
    <string>--check</string>
  </array>
  <key>StartInterval</key><integer>3600</integer>
  <key>StandardOutPath</key><string>$LOG_DIR/intl.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/intl.err</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
</dict>
</plist>
EOF
}

gen_history() {
  cat > "$HISTORY_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.goldmonitor.history</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PYTHON</string>
    <string>$PROJECT_DIR/src/history_api.py</string>
    <string>--port</string>
    <string>8082</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$LOG_DIR/history.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/history.err</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
</dict>
</plist>
EOF
}

unload() {
  local p="$1"
  if launchctl list 2>/dev/null | grep -q "$(basename "$p" .plist)"; then
    launchctl unload "$p" 2>/dev/null || true
  fi
}

if [[ "$remove_mode" -eq 1 ]]; then
  unload "$LOCAL_PLIST"
  unload "$INTL_PLIST"
  unload "$HISTORY_PLIST"
  rm -f "$LOCAL_PLIST" "$INTL_PLIST" "$HISTORY_PLIST"
  echo "✅ 已移除 gold-monitor-pro 自動排程"
  exit 0
fi

gen_local
gen_intl
gen_history

for p in "$LOCAL_PLIST" "$INTL_PLIST" "$HISTORY_PLIST"; do
  plutil -lint "$p" >/dev/null && echo "✅ plist 合法: $(basename "$p")" || { echo "❌ plist 格式錯誤: $p"; exit 1; }
  launchctl load "$p" 2>/dev/null && echo "✅ 已載入: $(basename "$p")" || echo "⚠️  載入失敗（可能需要終端機完整磁碟存取授權）: $(basename "$p")"
done

echo ""
echo "排程已安裝。日誌位於: $LOG_DIR"
echo "移除請執行: ./scripts/install_scheduler.sh --remove  或  make uninstall-scheduler"
