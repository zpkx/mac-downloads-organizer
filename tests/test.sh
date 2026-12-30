#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset DL_DIR ARCHIVE_DIR LOG_FILE MIN_AGE_MIN STALE_ARCHIVE_DAYS STALE_INSTALLER_DAYS DRY_RUN
export HOME="$tmp/home"
dl="$HOME/Downloads"
archive="$dl/_Archive"
logs="$HOME/Library/Logs/downloads-org"
log="$logs/downloads-org.log"
mkdir -p "$dl" "$tmp/bin" "$tmp/src"
run() { /bin/bash downloads-org.sh "$@"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

touch -t 201002030000 "$dl/app.DMG" "$dl/code.ts" "$dl/test.PDF" "$dl/a.PART" "$dl/.secret"
touch "$dl/"$'换\n行.txt' "$dl/README"
DRY_RUN=1 MIN_AGE_MIN=0 run > "$tmp/preview"
grep -q 'Code/code.ts' "$tmp/preview"
[[ ! -e "$archive" && ! -e "$HOME/Library" && ! -e "$HOME/.Trash" ]]
run
[[ -f "$dl/app.DMG" && -f "$dl/code.ts" ]]
MIN_AGE_MIN=0 run
[[ -f "$archive/Code/code.ts" && -f "$archive/Documents/test.PDF" ]]
[[ -f "$archive/Documents/"$'换\n行.txt' && -f "$archive/Other/README" ]]
[[ -f "$dl/.secret" && -f "$dl/a.PART" ]]
inst="$archive/Installers"
run
[[ -f "$inst/app.DMG" && ! -e "$HOME/.Trash" ]]
echo "PASS 分类、静置时间、演练、旧 mtime"

mkdir "$HOME/.Trash"
echo old > "$HOME/.Trash/app.DMG"
touch "$inst/notes.txt" "$dl/new.pkg"
STALE_INSTALLER_DAYS=9999 run
[[ -f "$inst/app.DMG" ]]
DRY_RUN=1 STALE_INSTALLER_DAYS=0 run > "$tmp/preview"
grep -q 'trash: ' "$tmp/preview"
[[ -f "$inst/app.DMG" ]]
STALE_INSTALLER_DAYS=0 MIN_AGE_MIN=0 run
[[ ! -e "$inst/app.DMG" && -f "$inst/new.pkg" && -f "$inst/notes.txt" ]]
[[ "$(cat "$HOME/.Trash/app.DMG")" == old ]]
ls "$HOME/.Trash"/app-*.DMG >/dev/null
echo "PASS 清理、废纸篓同名保护、当轮保留"

touch "$dl/code.ts" "$archive/Images" "$dl/item.png"
if MIN_AGE_MIN=0 run 2>"$tmp/error"; then fail "移动错误没有返回非零"; fi
[[ -f "$dl/item.png" && ! -e "$archive/.lock" ]]
ls "$archive/Code"/code-*.ts >/dev/null
grep -q ERROR "$log"
if ARCHIVE_DIR="$archive/Images" run 2>/dev/null; then fail "归档目录无效"; fi
mkdir "$archive/.lock"
MIN_AGE_MIN=0 run
[[ -d "$archive/.lock" ]]
touch -t 201002030000 "$archive/.lock"
rm "$archive/Images"
mkfile 2m "$log"
mkfile 1m "$logs/stdout.log"
mkfile 2m "$logs/stderr.log"
echo previous > "$logs/stderr.log.1"
DRY_RUN=1 run >/dev/null
[[ ! -e "$log.1" && ! -e "$logs/stdout.log.1" && "$(cat "$logs/stderr.log.1")" == previous ]]
(
  MIN_AGE_MIN=0 run
  echo after-out
  echo after-err >&2
) >> "$logs/stdout.log" 2>> "$logs/stderr.log"
for file in "$log" "$logs/stdout.log" "$logs/stderr.log"; do
  [[ "$(stat -f%z "$file.1")" == 1048576 && ! -e "$file.2" ]]
done
[[ "$(cat "$logs/stdout.log")" == after-out && "$(cat "$logs/stderr.log")" == after-err ]]
mkfile 1m "$logs/stderr.log"
if DL_DIR="$tmp/missing" run 2>> "$logs/stderr.log"; then fail "缺少下载目录"; fi
[[ ! -s "$logs/stderr.log" ]]
tail -c 256 "$logs/stderr.log.1" | tr -d '\000' | grep -q 'missing'
[[ -f "$log.1" && -f "$archive/Images/item.png" && ! -e "$archive/.lock" ]]
echo "PASS 错误码、重名、锁、日志轮转"

boundary=$(( $(date +%s) - 90 * 86400 ))
old_time=$(date -r "$((boundary - 300))" +%Y%m%d%H%M)
recent_time=$(date -r "$((boundary + 300))" +%Y%m%d%H%M)
touch -t "$old_time" "$log.1" "$logs/stdout.log.1" "$logs/unrelated.log.1" "$log"
touch -t "$recent_time" "$logs/stderr.log.1"
DRY_RUN=1 run > "$tmp/preview"
grep -Fq "$log.1" "$tmp/preview"
[[ -f "$log.1" && -f "$logs/stdout.log.1" ]]
run
[[ ! -e "$log.1" && ! -e "$logs/stdout.log.1" ]]
[[ -f "$log" && -f "$logs/unrelated.log.1" && -f "$logs/stderr.log.1" ]]
ln -s "$logs/unrelated.log.1" "$logs/stdout.log.1"
touch -t "$old_time" "$logs/stderr.log.1"
run
[[ -L "$logs/stdout.log.1" && ! -e "$logs/stderr.log.1" ]]
echo "PASS 90 天历史日志清理、演练、近期日志和其他文件保护"

if (( EUID != 0 )); then
  mkdir "$tmp/denied"
  chmod 000 "$tmp/denied"
  if DL_DIR="$tmp/denied" ARCHIVE_DIR="$archive" STALE_INSTALLER_DAYS=0 run 2>"$tmp/denied.err"; then
    fail "无法读取下载目录时应退出"
  fi
  chmod 700 "$tmp/denied"
  grep -q '无法列出' "$tmp/denied.err"
  [[ -f "$inst/new.pkg" && ! -e "$archive/.lock" ]]
  echo "PASS 下载目录不可读时跳过清理"
fi

(
  export ARCHIVE_DIR="$tmp/retention" LOG_FILE="$tmp/cleanup.log"
  a="$ARCHIVE_DIR"
  run
  [[ -d "$dl/Keep" ]]
  for category in Installers Documents Images Video Audio Archives Code Fonts Disk Other; do
    mkdir -p "$a/$category"
    printf abc > "$a/$category/$category.txt"
  done
  mkdir -p "$a/Documents/sub" "$a/Custom" "$dl/Keep/nested"
  touch "$dl/Keep/save.pkg" "$dl/Keep/save.txt" "$dl/Keep/nested/save.txt" "$a/Custom/custom.txt"
  touch "$a/Documents/sub/file" "$a/Documents/.hidden" "$a/Documents/incomplete.part"
  ln -s "$dl/Keep/save.txt" "$a/Documents/link"
  printf test > "$a/Code/setup.PKG"
  touch -t 201002030000 "$a/Code/setup.PKG" "$a/Images/Images.txt"
  touch "$dl/manual.pdf"
  run --stats > "$tmp/stats"
  grep -Fq "$a/Documents" "$tmp/stats"
  run --cleanup --dry-run > "$tmp/preview"
  grep -q '合计 0 B' "$tmp/preview"
  STALE_ARCHIVE_DAYS=0 STALE_INSTALLER_DAYS=9999 run --cleanup --dry-run > "$tmp/preview"
  grep -q '合计 30 B' "$tmp/preview"
  [[ -f "$a/Code/Code.txt" && ! -e "$a/.lock" ]]
  if run --cleanpu >/dev/null 2>&1; then fail "不允许未知命令执行归档"; fi
  STALE_ARCHIVE_DAYS=0 STALE_INSTALLER_DAYS=9999 MIN_AGE_MIN=0 run --cleanup > "$tmp/report"
  grep -q '合计 30 B' "$tmp/report"
  grep -Fq "$a/Code/Code.txt -> $HOME/.Trash/Code.txt (3 B)" "$LOG_FILE"
  [[ -f "$a/Code/setup.PKG" && -f "$dl/manual.pdf" && ! -e "$a/Installers/Installers.txt" ]]
  STALE_ARCHIVE_DAYS=0 STALE_INSTALLER_DAYS=0 run
  [[ -f "$HOME/.Trash/setup.PKG" && ! -e "$a/Code/setup.PKG" ]]
  [[ -f "$dl/Keep/save.pkg" && -f "$dl/Keep/save.txt" && -f "$dl/Keep/nested/save.txt" ]]
  [[ -f "$a/Custom/custom.txt" && -L "$a/Documents/link" && -f "$a/Documents/sub/file" ]]
  [[ -f "$a/Documents/.hidden" && -f "$a/Documents/incomplete.part" ]]
  rmdir "$a/Images"
  ln -s "$dl/Keep" "$a/Images"
  STALE_ARCHIVE_DAYS=0 STALE_INSTALLER_DAYS=0 run --cleanup >/dev/null
  [[ -f "$dl/Keep/save.txt" && -f "$dl/Keep/save.pkg" ]]
  echo "PASS 全分类清理、安装包独立期限、Keep 保护、统计和预览"
)

(
  export DL_DIR="$tmp/migration" MIN_AGE_MIN=0 STALE_INSTALLER_DAYS=0 STALE_ARCHIVE_DAYS=0
  old="$DL_DIR/_Archive/Keep"
  new="$DL_DIR/Keep"
  mkdir -p "$old"
  echo original > "$old/save.pkg"
  run --dry-run >/dev/null
  [[ -f "$old/save.pkg" && ! -e "$new" ]]
  run
  [[ ! -e "$old" && "$(cat "$new/save.pkg")" == original ]]
  mkdir "$old"
  echo separate > "$old/save.pkg"
  run
  [[ "$(cat "$old/save.pkg")" == separate && "$(cat "$new/save.pkg")" == original ]]
  echo "PASS Keep 迁移及同名目录保护"
)

(
  export DL_DIR="$tmp/folder-test" STALE_INSTALLER_DAYS=0
  d="$DL_DIR"
  f="$d/_Archive/Folders"
  mkdir -p "$d/项目 A/sub" "$d/Keep/safe" "$d/.hidden" "$d/busy.download" "$d/test.pkg"
  touch "$d/项目 A/sub/setup.pkg" "$d/项目 A/report.pdf" "$d/Keep/safe/file" "$d/test.pkg/example"
  ln -s "$d/Keep" "$d/link"
  run
  [[ -d "$d/项目 A" && ! -e "$f" ]]
  MIN_AGE_MIN=0 run --dry-run > "$tmp/preview"
  grep -Fq "$f/项目 A" "$tmp/preview"
  [[ ! -e "$f" ]]
  MIN_AGE_MIN=0 STALE_ARCHIVE_DAYS=0 run
  [[ -f "$f/项目 A/sub/setup.pkg" && -f "$f/项目 A/report.pdf" && -f "$f/test.pkg/example" ]]
  [[ -d "$d/.hidden" && -d "$d/busy.download" && -L "$d/link" && -f "$d/Keep/safe/file" ]]
  mkdir "$d/项目 A"
  touch "$d/项目 A/new" "$f/loose.txt"
  ln -s "$d/Keep" "$f/alias"
  MIN_AGE_MIN=0 run
  [[ -f "$f/项目 A/sub/setup.pkg" && ! -d "$d/项目 A" ]]
  ls "$f/项目 A-"*/new >/dev/null
  mkdir -p "$HOME/.Trash/项目 A"
  touch "$HOME/.Trash/项目 A/original"
  STALE_ARCHIVE_DAYS=0 run --cleanup --dry-run > "$tmp/preview"
  grep -Fq '文件夹 3 个' "$tmp/preview"
  [[ -f "$f/项目 A/sub/setup.pkg" ]]
  STALE_ARCHIVE_DAYS=0 run --cleanup >/dev/null
  [[ ! -e "$f/项目 A" && -f "$HOME/.Trash/项目 A/original" && -f "$HOME/.Trash/test.pkg/example" ]]
  ls "$HOME/.Trash/项目 A-"*/sub/setup.pkg >/dev/null
  [[ -f "$f/loose.txt" && -L "$f/alias" && -f "$d/Keep/safe/file" ]]
  ARCHIVE_DIR="$d/storage/sorted" MIN_AGE_MIN=0 run
  [[ -d "$d/storage/sorted" && -d "$f" && -d "$d/Keep" ]]
  echo "PASS 第一层目录整体归档、到期清理、嵌套文件保护、同名和自定义路径"
)

export PATH="$tmp/bin:$PATH"
printf '%s\n' '#!/bin/bash' 'echo "$1" >> "$HOME/calls"' > "$tmp/bin/launchctl"
chmod +x "$tmp/bin/launchctl"
[[ "$(command -v launchctl)" == "$tmp/bin/launchctl" ]] || fail launchctl
label=local.downloads-org
plist="$HOME/Library/LaunchAgents/$label.plist"
bin="$HOME/Library/Application Support/downloads-org/downloads-org.sh"
custom="$tmp/"'资料 & <A>| B \ $x'
mkdir -p "$custom" "$HOME/Library/LaunchAgents"
cp install.sh downloads-org.sh "$tmp/src/"
echo old > "$plist"
if /bin/bash "$tmp/src/install.sh" >/dev/null 2>&1; then fail "缺少模板"; fi
[[ "$(cat "$plist")" == old && ! -e "$HOME/calls" ]]
cp "$label.plist.template" "$tmp/src/"
if MIN_AGE_MIN=-1 /bin/bash "$tmp/src/install.sh" >/dev/null 2>&1; then fail "非法参数"; fi
[[ "$(cat "$plist")" == old && ! -e "$HOME/calls" ]]
DL_DIR="$custom" ARCHIVE_DIR="$tmp/archive" MIN_AGE_MIN=0 STALE_ARCHIVE_DAYS=120 STALE_INSTALLER_DAYS=45 /bin/bash install.sh
get() { plutil -extract "$1" raw "$plist"; }
[[ "$(get EnvironmentVariables.STALE_ARCHIVE_DAYS)" == 120 ]]
[[ "$(get WatchPaths.0)" == "$custom" && "$(get EnvironmentVariables.DL_DIR)" == "$custom" ]]
[[ "$(get ProgramArguments)" == 1 && "$(get WatchPaths)" == 1 ]]
[[ "$(get EnvironmentVariables.STALE_INSTALLER_DAYS)" == 45 && "$(get ProgramArguments.0)" == "$bin" ]]
grep -q bootstrap "$HOME/calls"
touch "$custom/report.pdf" "$dl/untouched.pdf"
"$bin"
[[ -f "$tmp/archive/Documents/report.pdf" && -f "$dl/untouched.pdf" ]]
echo "PASS 安装保护、特殊路径、持久化配置"
/bin/bash install.sh >/dev/null
[[ "$(get EnvironmentVariables.LOG_FILE)" == "$log" ]]
[[ "$(get StandardOutPath)" == "$logs/stdout.log" ]]
[[ "$(get StandardErrorPath)" == "$logs/stderr.log" ]]
[[ "$(get EnvironmentVariables.MIN_AGE_MIN)" == 60 ]]
[[ "$(get EnvironmentVariables.STALE_INSTALLER_DAYS)" == 30 ]]
[[ "$(get EnvironmentVariables.STALE_ARCHIVE_DAYS)" == 90 ]]
echo "PASS 默认静置 60 分钟、安装包 30 天、普通文件 90 天"
