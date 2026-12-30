# 下载目录自动归档（launchd + Shell）

MacBook 上的下载目录自动按类型整理，替代 Hazel / Folder Actions，零依赖零费用。

## 结构

| 文件 | 作用 |
| --- | --- |
| `downloads-org.sh` | 归档脚本，规则写在文件顶部 `RULES` 数组里 |
| `local.downloads-org.plist.template` | launchd 任务模板（WatchPaths + 每 15 分钟兜底） |
| `install.sh` | 一键安装/更新，可重复执行 |
| `tests/test.sh` | 临时目录回归测试，使用模拟的 launchctl |

## 安装

```bash
cd mac-downloads-organizer
DRY_RUN=1 bash downloads-org.sh  # 预览归档和清理计划，不写文件
bash install.sh
```

装完会立刻跑一次。之后：

- 下载目录有变化 → 秒级触发（文件还在下载时会被 `MIN_AGE_MIN` 过滤掉）
- 每 15 分钟兜底扫一次，确保“下完没再变动”的文件也能归位

## 归档规则

```
~/Downloads/_Archive/Installers   dmg pkg
                     Documents    pdf doc docx txt md rtf pages numbers key xls xlsx csv ppt pptx epub
                     Images       jpg jpeg png gif heic heif webp svg bmp tiff psd ai raw cr2 nef
                     Video        mp4 mov mkv avi webm m4v flv
                     Audio        mp3 wav flac aac m4a ogg aiff
                     Archives     zip rar 7z tar gz bz2 xz tgz iso
                     Code         sh py js ts json yml yaml html css ipynb toml
                     Fonts        ttf otf woff woff2
                     Disk         img vmdk qcow2 vhd
                     Other        其它
```

- **同名不覆盖**：目标已存在时自动追加 `-20261229-214503` 时间戳
- **过期安装包清理**：先扫描 `_Archive/Installers` 第一层，将超过保留期的 dmg/pkg 移入废纸篓，再归档下载目录第一层的文件。升级前已有的安装包也在清理范围内，建议先演练。
- **时间判断**：内容修改时间（mtime）和文件状态变更时间（ctime）都超过阈值才处理。macOS 本地文件归档时会更新 ctime，之后改名或改权限也可能延长保留期。静置时间只能降低误移风险，无法判断暂停的下载是否已完成。
- **跳过临时文件**：`.download` `.crdownload` `.part` `.tmp` 及隐藏文件
- **互斥锁**：两个触发同时发生也只跑一个，残留锁 1 小时后自动清除
- **日志**：默认集中在 `~/Library/Logs/downloads-org/`，升级时旧日志保留在原处。

## 日志轮转

| 文件 | 内容 |
| --- | --- |
| `downloads-org.log` | 归档、清理和失败记录 |
| `stdout.log` | launchd 任务的标准输出 |
| `stderr.log` | launchd 任务的错误输出 |

脚本退出时检查三个日志，主日志在扫描前也会检查。达到 1 MiB 时，将最近 1 MiB 内容保存到同名的 `.1` 文件，覆盖上一份历史并清空当前日志。轮转后三组文件合计最多约 6 MiB，单次运行中可能暂时超过。演练不会触发轮转。

每次扫描前，脚本会自动删除距上次修改已超过 90 天（90 × 24 小时）的 `.1` 历史日志。仅检查上述三个日志对应的历史文件，跳过符号链接。当前日志不按时间删除。可用 `DRY_RUN=1 bash downloads-org.sh` 预览。

## 常用调整

安装时用环境变量指定参数，路径须为绝对路径。后台任务和手动执行已安装脚本都会使用这组配置。更新时请再次传入自定义参数，省略的参数会恢复默认值。

```bash
DL_DIR="$HOME/Downloads" ARCHIVE_DIR="$HOME/Sorted" MIN_AGE_MIN=20 bash install.sh
```

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `MIN_AGE_MIN` | 60 | 文件静置多久才归档，调大更保守 |
| `STALE_INSTALLER_DAYS` | 30 | 保留天数。9999 及以上关闭清理，0 会在下次扫描时清理所有符合类型的已归档安装包 |
| `ARCHIVE_DIR` | `~/Downloads/_Archive` | 归档根目录，可指向外置盘 |
| `DL_DIR` | `~/Downloads` | 监视目录（安装时用 `DL_DIR=... bash install.sh`） |
| `LOG_FILE` | `~/Library/Logs/downloads-org/downloads-org.log` | 仅自定义主日志路径 |

改规则时编辑 `downloads-org.sh` 的 `RULES` 后重新安装。目录名可用中文，自动清理只扫描 `Installers`。扩展名忽略大小写，按第一条匹配规则分类，`.ts` 默认归入 Code。

## 验证与排查

```bash
bash tests/test.sh  # 隔离测试，不安装真实任务
launchctl print gui/$(id -u)/local.downloads-org | head -20   # 任务是否加载
tail -f ~/Library/Logs/downloads-org/downloads-org.log         # 归档记录
cat ~/Library/Logs/downloads-org/stdout.log                   # 标准输出
cat ~/Library/Logs/downloads-org/stderr.log                   # 脚本报错
DRY_RUN=1 "$HOME/Library/Application Support/downloads-org/downloads-org.sh"  # 演练
```

## 卸载

```bash
launchctl bootout gui/$(id -u)/local.downloads-org
rm -f ~/Library/LaunchAgents/local.downloads-org.plist
rm -rf "$HOME/Library/Application Support/downloads-org"
```

> （注：部分内容由豆包 AI 生成）
