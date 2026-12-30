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
KEEP="$DL/Keep"
ARCHIVE="${ARCHIVE_DIR:-$DL/_Archive}"
LOG_DIR="$HOME/Library/Logs/downloads-org"
LOG="${LOG_FILE:-$LOG_DIR/downloads-org.log}"
MIN_AGE_MIN="${MIN_AGE_MIN:-60}"                     # 只处理修改时间早于 N 分钟的文件（避开正在下载的）
STALE_ARCHIVE_DAYS="${STALE_ARCHIVE_DAYS:-90}"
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

mode=auto
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --cleanup|--stats|--check-config)
      [[ "$mode" == auto ]] || die "不能同时指定多个运行模式"
      mode="${arg#--}" ;;
    *) die "未知参数: $arg。支持 --stats、--cleanup、--dry-run" ;;
  esac
done
held_lock=""
# 配置错误、下载目录不可用时也要限制 stderr 的增长。
if [[ "$DRY_RUN" == 0 && "$mode" != check-config && "$mode" != stats ]]; then
  trap finish EXIT
fi
for path in "$DL" "$ARCHIVE" "$LOG"; do
  [[ "$path" == /* ]] || die "需要绝对路径: $path"
done
for n in "$MIN_AGE_MIN" "$STALE_INSTALLER_DAYS" "$STALE_ARCHIVE_DAYS"; do
  [[ "$n" =~ ^(0|[1-9][0-9]{0,6})$ ]] || die "无效的时间参数: $n"
done
[[ "$DRY_RUN" == 0 || "$DRY_RUN" == 1 ]] || die "DRY_RUN 只能为 0 或 1"
[[ -d "$DL" ]] || die "下载目录不存在: $DL"
[[ ! "$DL" -ef "$ARCHIVE" ]] || die "归档根目录不能与下载目录相同"
[[ "$ARCHIVE" != "$KEEP" && ! "$ARCHIVE" -ef "$KEEP" ]] || die "Keep 不能用作归档目录"
[[ ! -L "$ARCHIVE" ]] || die "请直接指定归档目录的实际路径"
[[ "$mode" != check-config ]] || exit 0
if [[ "$mode" == stats ]]; then
  [[ -e "$ARCHIVE" ]] || { echo "归档目录尚未创建，合计 0 B"; exit 0; }
  exec du -h -d 1 "$ARCHIVE"
fi

# 在创建锁、清理归档之前确认能列出下载目录。
if ! find -H "$DL" -maxdepth 1 -print >/dev/null; then
  die "无法列出 ${DL}。请检查目录权限及系统设置 → 隐私与安全性 → 文件与文件夹中 bash 的下载文件夹权限。"
fi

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
if [[ "$mode" == auto ]]; then prune_logs; fi
if [[ "$DRY_RUN" == 0 ]]; then
  if [[ "$mode" == auto && ! -e "$KEEP" && ! -L "$KEEP" ]]; then
    if [[ -d "$ARCHIVE/Keep" && ! -L "$ARCHIVE/Keep" ]]; then
      mv -n "$ARCHIVE/Keep" "$KEEP" || die "无法迁移 Keep 目录"
    else
      mkdir "$KEEP" || die "无法创建 Keep 目录"
    fi
  fi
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

move_item() {
  local action="$1" file="$2" dir="$3" dest
  [[ ! -L "$dir" && ! -L "$file" ]] || return 1
  target_path "$dir" "${file##*/}"
  if [[ "$DRY_RUN" == 0 ]]; then
    [[ -d "$dir" ]] || mkdir -p "$dir" || return 1
    mv -n "$file" "$dest" || return 1
    [[ ! -e "$file" && -e "$dest" ]] || return 1
  fi
  log "$action: $file -> $dest${4:-}"
}

# 自定义归档目录可能位于下载目录某个子文件夹中，不能把它移入自身。
protected_folder() {
  local folder="$1" parent="$ARCHIVE"
  case "${folder##*/}" in Keep|_Archive) return 0 ;; esac
  while [[ -n "$parent" ]]; do
    [[ "$folder" -ef "$parent" ]] && return 0
    parent="${parent%/*}"
  done
  return 1
}

# 使用管道和 pipefail 同时捕获 find 和处理循环的错误。
scan() {
  local action="$1" file base ext dir category size=0 bytes=0 detail=""
  local done_count=0 failed=0 folders=0 is_folder
  shift
  "$@" | {
    while IFS= read -r -d '' file; do
      base="${file##*/}"
      case "$base" in
        .*|*.download|*.crdownload|*.part|*.partial|*.tmp|*.opdownload) continue ;;
      esac
      is_folder=0
      size=0
      detail=""
      if [[ -d "$file" ]]; then
        protected_folder "$file" && continue
        is_folder=1
        dir="$ARCHIVE/Folders"
        detail=" (整个文件夹)"
        if [[ "$action" == trash ]]; then dir="$HOME/.Trash"; fi
      elif [[ "$action" == trash ]]; then
        dir="$HOME/.Trash"
        if [[ -L "$file" || ! -f "$file" ]] || ! size=$(stat -f%z "$file"); then
          log "ERROR: 无法读取文件: $file"
          failed=$((failed+1))
          continue
        fi
        detail=" ($size B)"
      else
        ext=""
        [[ "$base" == *.* ]] && ext="${base##*.}"
        category_for "$ext"
        dir="$ARCHIVE/$category"
      fi
      if move_item "$action" "$file" "$dir" "$detail"; then
        done_count=$((done_count+1))
        folders=$((folders+is_folder))
        bytes=$((bytes+size))
      else
        log "ERROR: $action 失败: $file -> $dir"
        failed=$((failed+1))
      fi
    done
    detail=""
    if [[ "$action" == trash ]]; then
      detail="，普通文件合计 $bytes B，文件夹 $folders 个（不计内部大小）"
    fi
    if (( done_count + failed > 0 || DRY_RUN )) || [[ "$mode" == cleanup ]]; then
      log "$action 完成 $done_count, 失败 $failed$detail"
      if [[ "$mode" == cleanup && "$DRY_RUN" == 0 ]]; then
        echo "移入废纸篓 $done_count 项${detail}，失败 $failed"
      fi
    fi
    (( failed == 0 ))
  }
}

downloads() {
  local filters=(-mindepth 1 -maxdepth 1 '(' -type f -o -type d ')')
  # mtime 可由下载工具保留。ctime 会随写入、重命名和归档更新。
  if (( MIN_AGE_MIN > 0 )); then
    filters+=(-mmin "+$MIN_AGE_MIN" -cmin "+$MIN_AGE_MIN")
  fi
  find -H "$DL" "${filters[@]}" -print0
}

expired_items() {
  local entry name dir
  local roots=() filters=(-mindepth 1 -maxdepth 1) installer=()
  # 仅筛选 Folders 的直接子目录。内部文件不参与分类或安装包清理。
  if (( STALE_ARCHIVE_DAYS > 0 )); then
    filters+=(-mmin "+$((STALE_ARCHIVE_DAYS*1440))" -cmin "+$((STALE_ARCHIVE_DAYS*1440))")
  fi
  dir="$ARCHIVE/Folders"
  if (( STALE_ARCHIVE_DAYS < 9999 )) && [[ -d "$dir" && ! -L "$dir" && ! "$dir" -ef "$DL" && ! "$dir" -ef "$KEEP" ]]; then
    find "$dir" "${filters[@]}" -type d -print0 || return 1
  fi
  for entry in "${RULES[@]}" Other; do
    name="${entry%%:*}"
    case "$name" in Keep|Folders) continue ;; ''|.|..|*/*) die "分类目录无效: $name" ;; esac
    dir="$ARCHIVE/$name"
    [[ -d "$dir" && ! -L "$dir" ]] || continue
    [[ ! "$dir" -ef "$DL" && ! "$dir" -ef "$KEEP" && ! "$dir" -ef "$ARCHIVE/Keep" ]] || continue
    roots+=("$dir")
  done
  (( ${#roots[@]} > 0 )) || return 0
  # 两种期限独立判断，关闭安装包清理后也不能落入普通文件规则。
  if (( STALE_ARCHIVE_DAYS < 9999 )); then
    find "${roots[@]}" "${filters[@]}" -type f ! '(' -iname '*.pkg' -o -iname '*.dmg' ')' -print0 || return 1
  fi
  if (( STALE_INSTALLER_DAYS < 9999 )); then
    installer=('(' -iname '*.pkg' -o -iname '*.dmg' ')')
    if (( STALE_INSTALLER_DAYS > 0 )); then
      installer+=(-mmin "+$((STALE_INSTALLER_DAYS*1440))" -cmin "+$((STALE_INSTALLER_DAYS*1440))")
    fi
    find "${roots[@]}" -maxdepth 1 -type f "${installer[@]}" -print0 || return 1
  fi
}

# 清理先于归档，避免同一轮内清理刚移动的文件。
status=0
scan trash expired_items || status=1
if [[ "$mode" == auto ]]; then
  scan move downloads || status=1
fi
exit "$status"
