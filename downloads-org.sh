#!/bin/bash
# downloads-org.sh —— 下载目录自动归档（launchd 定时触发 / 也可手动跑一次）
#
# 手动执行：  ~/Library/Application\ Support/downloads-org/downloads-org.sh
# 演练模式：  DRY_RUN=1 bash downloads-org.sh     只打印不搬文件
#
# 兼容 macOS 自带 bash 3.2（不用关联数组、不用 ${var,,}）

set -uo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"

# ---------------- 可调参数 ----------------
DL="${DL_DIR:-$HOME/Downloads}"
ARCHIVE="${ARCHIVE_DIR:-$DL/_Archive}"
LOG_DIR="$HOME/Library/Logs/downloads-org"
LOG="${LOG_FILE:-$LOG_DIR/downloads-org.log}"
MIN_AGE_MIN="${MIN_AGE_MIN:-60}"                     # 只处理修改时间早于 N 分钟的文件（避开正在下载的）
STALE_INSTALLER_DAYS="${STALE_INSTALLER_DAYS:-30}"  # dmg/pkg 超过 N 天没动过 → 移入废纸篓
DRY_RUN="${DRY_RUN:-0}"
MAX_LOG_BYTES=1048576

# ---------------- 分类规则：目录名:扩展名列表（空格分隔） ----------------
RULES=(
  "Installers:dmg pkg"
  "Documents:pdf doc docx txt md rtf pages numbers key xls xlsx csv ppt pptx epub"
  "Images:jpg jpeg png gif heic heif webp svg bmp tiff psd ai raw cr2 nef"
  "Video:mp4 mov mkv avi webm m4v flv"
  "Audio:mp3 wav flac aac m4a ogg aiff"
  "Archives:zip rar 7z tar gz bz2 xz tgz iso"
  "Code:sh py js ts json yml yaml html css ipynb toml"
  "Fonts:ttf otf woff woff2"
  "Disk:img vmdk qcow2 vhd"
)
# 未命中的落到 Other
# -------------------------------------------

die() { echo "ERROR: $*" >&2; exit 1; }

# 只处理本项目生成的三份历史日志，跳过符号链接。
prune_logs() {
  local cutoff history modified
  cutoff=$(date +%s) || die "无法计算日志保留期限"
  cutoff=$((cutoff - 90 * 86400))
  for history in "$LOG.1" "$LOG_DIR/stdout.log.1" "$LOG_DIR/stderr.log.1"; do
    [[ -f "$history" && ! -L "$history" ]] || continue
    modified=$(stat -f%m "$history") || die "无法读取历史日志: $history"
    (( modified < cutoff )) || continue
    if [[ "$DRY_RUN" == 1 ]]; then
      printf '[dry] 删除过期日志: %s\n' "$history"
    else
      rm -f "$history" || die "无法删除过期日志: $history"
    fi
  done
}

# 保留原文件的 inode，避免 launchd 打开的输出流继续写入 .1。
rotate_log() {
  local file="$1" size tmp
  [[ -f "$file" ]] || return 0
  [[ ! -L "$file" && ! -d "$file.1" ]] || return 1
  size=$(stat -f%z "$file") || return 1
  (( size >= MAX_LOG_BYTES )) || return 0
  tmp=$(mktemp "$file.XXXXXX") || return 1
  if ! tail -c "$MAX_LOG_BYTES" "$file" > "$tmp" || ! mv -f "$tmp" "$file.1"; then
    rm -f "$tmp"
    return 1
  fi
  : > "$file"
}

finish() {
  local result=$? file
  for file in "$LOG_DIR/stdout.log" "$LOG_DIR/stderr.log"; do
    if ! rotate_log "$file"; then
      echo "日志轮转失败: $file" >&2
      result=1
    fi
  done
  if [[ -n "$held_lock" ]]; then
    rotate_log "$LOG" || { echo "日志轮转失败: $LOG" >&2; result=1; }
    rmdir "$held_lock" || result=1
  fi
  exit "$result"
}

held_lock=""
# 配置错误、下载目录不可用时也要限制 stderr 的增长。
if [[ "$DRY_RUN" == 0 && "${1:-}" != --check-config ]]; then
  trap finish EXIT
fi
for path in "$DL" "$ARCHIVE" "$LOG"; do
  [[ "$path" == /* ]] || die "需要绝对路径: $path"
done
for n in "$MIN_AGE_MIN" "$STALE_INSTALLER_DAYS"; do
  [[ "$n" =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "无效的时间参数: $n"
done
[[ "$DRY_RUN" == 0 || "$DRY_RUN" == 1 ]] || die "DRY_RUN 只能为 0 或 1"
[[ -d "$DL" ]] || die "下载目录不存在: $DL"
[[ ! "$DL" -ef "$ARCHIVE" ]] || die "归档根目录不能与下载目录相同"
[[ ! -L "$ARCHIVE" ]] || die "请直接指定归档目录的实际路径"
[[ "${1:-}" != --check-config ]] || exit 0

log() {
  if [[ "$DRY_RUN" == 1 ]]; then
    printf '[dry] %s\n' "$*"
  else
    printf '%s %s\n' "$timestamp" "$*" >> "$LOG" || die "无法写入日志: $LOG"
  fi
}

if [[ "$DRY_RUN" == 0 ]]; then
  mkdir -p "$ARCHIVE" "${LOG%/*}/" || die "无法创建归档或日志目录"
  LOCK="$ARCHIVE/.lock"
  if ! mkdir "$LOCK" 2>/dev/null; then
    [[ -d "$LOCK" && ! -L "$LOCK" ]] || die "无法创建锁: $LOCK"
    stale=$(find "$LOCK" -maxdepth 0 -mmin +60) || die "无法读取锁"
    [[ -n "$stale" ]] || exit 0
    rmdir "$LOCK" && mkdir "$LOCK" || die "无法重新获取锁"
  fi
  held_lock="$LOCK"
fi
prune_logs
if [[ "$DRY_RUN" == 0 ]]; then
  rotate_log "$LOG" || die "日志轮转失败: $LOG"
  : >> "$LOG" || die "无法写入日志: $LOG"
fi

timestamp=$(date '+%F %T')
stamp=$(date +%Y%m%d-%H%M%S)
shopt -s nocasematch

# 直接设置 category 和 dest，避免为每个文件启动子进程。
category_for() {
  local entry list
  category=Other
  [[ -n "$1" ]] || return 0
  for entry in "${RULES[@]}"; do
    list=" ${entry#*:} "
    case "$list" in
      *" $1 "*) category="${entry%%:*}"; return ;;
    esac
  done
}

target_path() {
  local dir="$1" name="$2" stem suffix n=1
  dest="$dir/$name"
  [[ -e "$dest" || -L "$dest" ]] || return 0
  case "$name" in
    *.*) stem="${name%.*}"; suffix=".${name##*.}" ;;
    *) stem="$name"; suffix="" ;;
  esac
  dest="$dir/$stem-$stamp$suffix"
  while [[ -e "$dest" || -L "$dest" ]]; do
    n=$((n+1))
    dest="$dir/$stem-$stamp-$n$suffix"
  done
}

move_file() {
  local action="$1" file="$2" dir="$3" dest
  [[ ! -L "$dir" ]] || return 1
  target_path "$dir" "${file##*/}"
  if [[ "$DRY_RUN" == 0 ]]; then
    [[ -d "$dir" ]] || mkdir -p "$dir" || return 1
    mv -n "$file" "$dest" || return 1
    [[ ! -e "$file" && -f "$dest" ]] || return 1
  fi
  log "$action: $file -> $dest"
}

# 使用管道和 pipefail 同时捕获 find 和处理循环的错误。
scan() {
  local action="$1" root="$2" minutes="$3" file base ext dir category
  local done_count=0 failed=0
  local filters=(-maxdepth 1 -type f)
  # mtime 可由下载工具保留。ctime 会随写入、重命名和归档更新。
  if (( minutes > 0 )); then
    filters+=(-mmin "+$minutes" -cmin "+$minutes")
  fi
  find -H "$root" "${filters[@]}" -print0 | {
    while IFS= read -r -d '' file; do
      base="${file##*/}"
      case "$base" in
        .*|*.download|*.crdownload|*.part|*.partial|*.tmp|*.opdownload) continue ;;
      esac
      if [[ "$action" == trash ]]; then
        case "$base" in *.dmg|*.pkg) ;; *) continue ;; esac
        dir="$HOME/.Trash"
      else
        ext=""
        [[ "$base" == *.* ]] && ext="${base##*.}"
        category_for "$ext"
        dir="$ARCHIVE/$category"
      fi
      if move_file "$action" "$file" "$dir"; then
        done_count=$((done_count+1))
      else
        log "ERROR: $action 失败: $file -> $dir"
        failed=$((failed+1))
      fi
    done
    if (( done_count + failed > 0 || DRY_RUN )); then
      log "$action 完成 $done_count, 失败 $failed"
    fi
    (( failed == 0 ))
  }
}

# 先清理已有归档，保证本轮新归档的文件不会被立即清理。
status=0
installers="$ARCHIVE/Installers"
if (( STALE_INSTALLER_DAYS < 9999 )) && [[ -d "$installers" ]]; then
  [[ ! -L "$installers" && ! "$installers" -ef "$DL" ]] || die "安装包目录无效"
  scan trash "$installers" "$((STALE_INSTALLER_DAYS * 1440))" || status=1
fi
scan move "$DL" "$MIN_AGE_MIN" || status=1
exit "$status"
