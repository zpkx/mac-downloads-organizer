#!/bin/bash
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
LABEL="local.downloads-org"
DEST="$HOME/Library/Application Support/downloads-org"
BIN="$DEST/downloads-org.sh"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
TEMPLATE="$SRC/$LABEL.plist.template"
DOMAIN="gui/$(id -u)"
DL_DIR="${DL_DIR:-$HOME/Downloads}"
ARCHIVE_DIR="${ARCHIVE_DIR:-$DL_DIR/_Archive}"
LOG_DIR="$HOME/Library/Logs/downloads-org"
LOG_FILE="${LOG_FILE:-$LOG_DIR/downloads-org.log}"
MIN_AGE_MIN="${MIN_AGE_MIN:-60}"
STALE_ARCHIVE_DAYS="${STALE_ARCHIVE_DAYS:-90}"
STALE_INSTALLER_DAYS="${STALE_INSTALLER_DAYS:-30}"

[[ "${DRY_RUN:-0}" == 0 ]] || { echo "演练请使用 DRY_RUN=1 bash downloads-org.sh" >&2; exit 1; }
[ -d "$DL_DIR" ] || { echo "下载目录不存在: $DL_DIR" >&2; exit 1; }
plutil -lint "$TEMPLATE"
/bin/bash -n "$SRC/downloads-org.sh"
mkdir -p "$DEST" "$HOME/Library/LaunchAgents" "$LOG_DIR"
tmp="$(mktemp "$PLIST.XXXXXX")"
trap 'rm -f "$tmp" "${stage:-}"' EXIT
stage="$(mktemp "$BIN.XXXXXX")"
cp "$TEMPLATE" "$tmp"
plutil -insert ProgramArguments.0 -string "$BIN" "$tmp"
plutil -insert WatchPaths.0 -string "$DL_DIR" "$tmp"
plutil -replace StandardOutPath -string "$LOG_DIR/stdout.log" "$tmp"
plutil -replace StandardErrorPath -string "$LOG_DIR/stderr.log" "$tmp"

# 将同一组默认值写入已安装脚本，手动执行也沿用安装参数。
{
  echo '#!/bin/bash'
  for key in DL_DIR ARCHIVE_DIR LOG_FILE MIN_AGE_MIN STALE_ARCHIVE_DAYS STALE_INSTALLER_DAYS; do
    plutil -insert "EnvironmentVariables.$key" -string "${!key}" "$tmp"
    printf 'if [ -z "${%s:-}" ]; then %s=%q; fi\n' "$key" "$key" "${!key}"
  done
  tail -n +2 "$SRC/downloads-org.sh"
} > "$stage"
chmod 755 "$stage"
plutil -lint "$tmp"
/bin/bash -n "$stage"
"$stage" --check-config
mv -f "$stage" "$BIN"
mv -f "$tmp" "$PLIST"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl enable "$DOMAIN/$LABEL"
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "安装完成，RunAtLoad 将自动执行首次扫描。"
echo "演练: DRY_RUN=1 \"$BIN\""
echo "日志: $LOG_FILE"
