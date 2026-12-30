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

**升级前请先预览。** 新版会清理已有归档，包括文档、代码和照片。请将需要永久保留的文件移入 `~/Downloads/Keep/`。默认安装后立即运行一次。

```bash
cd mac-downloads-organizer
DRY_RUN=1 bash downloads-org.sh  # 预览归档和清理计划，不写文件
bash install.sh
```

后续触发方式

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
                     Folders      下载目录第一层的文件夹，整体归档
                     Other        其它
~/Downloads/Keep                  手动放入，永久保留
```

- **同名不覆盖**：目标已存在时自动追加 `-20261229-214503` 时间戳
- **扫描范围**：只处理下载目录第一层。普通文件按扩展名归档，文件夹连同全部内容移入 `_Archive/Folders/`，不拆分、不合并。跳过 `Keep/`、`_Archive/`、自定义归档目录及其上级目录、符号链接、隐藏项和临时项。
- **自动清理**：每次先清理已有归档，再处理下载目录。过期文件和文件夹移入废纸篓，脚本不会清空废纸篓。
- **时间判断**：内容修改时间（mtime）和文件状态变更时间（ctime）都超过阈值才处理。macOS 本地文件归档时会更新 ctime，之后改名或改权限也可能延长保留期。静置时间只能降低误移风险，无法判断暂停的下载是否已完成。
- **跳过临时文件**：`.download` `.crdownload` `.part` `.tmp` 及隐藏文件
- **互斥锁**：两个触发同时发生也只跑一个，残留锁 1 小时后自动清除
- **日志**：默认集中在 `~/Library/Logs/downloads-org/`，升级时旧日志保留在原处。

## 归档保留期限

| 文件 | 默认保留期限 |
| --- | --- |
| `~/Downloads/Keep/` 及其全部内容 | 永久保留，包括安装包 |
| 按类型归档的 `.dmg`、`.pkg` 普通文件（忽略大小写） | 30 天 |
| `_Archive/Folders/` 下的第一层文件夹及其全部内容 | 90 天 |
| 各分类中的其他普通文件 | 90 天 |

**文件夹按自身的 mtime 和 ctime 判断静置时间和保留期限。** 修改深层文件不一定会更新外层文件夹的时间。清理时整个文件夹一起移入废纸篓，内部的安装包也随文件夹保留 90 天。需要长期保留的内容请移到下载目录下的 `Keep/`。

清理只检查 `Folders` 下的直接子目录，以及 `RULES` 分类和 `Other` 下的直接普通文件。归档根目录散放的文件和未配置的目录不参与清理。正常归档时在下载目录下创建 `Keep/`，与默认的 `_Archive/` 同级。若只有旧版 `_Archive/Keep/`，会将它迁到新位置。若两处都已有目录，则保留两者，不合并、不覆盖。

```bash
bash downloads-org.sh --stats               # 查看各目录和总体磁盘占用
bash downloads-org.sh --cleanup --dry-run   # 预览过期项、文件夹数量和普通文件总字节数
bash downloads-org.sh --cleanup             # 只清理过期归档，不归档新下载
```

预览和清理只统计普通文件的大小，不进入文件夹计算内部大小。可用 `--stats` 单独统计磁盘占用。移入废纸篓后仍占用磁盘空间。清理日志记录本轮时间、原路径、目标路径和普通文件大小。使用自定义安装配置时，可直接运行已安装的脚本并附加相同参数。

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
| `MIN_AGE_MIN` | 60 | 文件和文件夹归档前的静置分钟数 |
| `STALE_ARCHIVE_DAYS` | 90 | 普通归档文件和整个文件夹的保留天数 |
| `STALE_INSTALLER_DAYS` | 30 | 安装包保留天数 |
| `ARCHIVE_DIR` | `~/Downloads/_Archive` | 归档根目录，可指向外置盘 |
| `DL_DIR` | `~/Downloads` | 监视目录（安装时用 `DL_DIR=... bash install.sh`） |
| `LOG_FILE` | `~/Library/Logs/downloads-org/downloads-org.log` | 仅自定义主日志路径 |

两项保留期限独立生效。设为 9999 及以上可关闭对应清理，设为 0 会在下次扫描时清理该类型的全部符合条件的文件。历史日志的 90 天期限独立计算。

改规则时编辑 `downloads-org.sh` 的 `RULES` 后重新安装。目录名可用中文，新增分类也会参与清理。扩展名忽略大小写，按第一条匹配规则分类，`.ts` 默认归入 Code。

## 验证与排查

若后台任务报 `find: …/Downloads: Operation not permitted`，请在「系统设置 → 隐私与安全性 → 文件与文件夹」检查 bash 的「下载」文件夹权限。终端运行成功不能证明 launchd 任务也有访问权限。授权后可等待下一轮扫描，再用下方命令查看任务的 `last exit code`（0 表示成功）。历史错误不会自动从日志中消失。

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
