# 日织 Dayloom

Windows 11、Android 16 和 Ubuntu 24.04+ 的个人日程本。离线可用，支持用自己的阿里云 OSS 私有桶合并多台设备的记录。

[下载最新版本](https://github.com/QianYuan1437/Dayloom/releases/latest) · [项目主页](https://qianyuan1437.github.io/Dayloom/) · [手机界面](docs/mobile.png) · [桌面设置](docs/settings.png) · [报告问题](https://github.com/QianYuan1437/Dayloom/issues)

![桌面界面，日程为演示数据](docs/desktop.png)

## 安装

| 系统 | 安装方式 |
| --- | --- |
| Windows 11 x64 | 运行 `Dayloom-windows-x64-setup.exe`，或将 ZIP 完整解压后运行 `dayloom.exe`。未使用商业代码签名证书。 |
| Android 16 | 安装签名通用包 `Dayloom-android.apk`，包含 arm64-v8a、armeabi-v7a 和 x86_64。 |
| Ubuntu 24.04+ amd64 | 在下载目录执行 `sudo apt install ./Dayloom-linux-amd64.deb`。同步凭证需要已解锁的 GNOME Keyring 或兼容的 Secret Service。 |

每个文件的 SHA-256 见同一发行版的 `SHA256SUMS.txt`。下载后可用 PowerShell 的 `Get-FileHash 文件名` 或 Linux 的 `sha256sum 文件名` 核对。

## 安排一天

- 选择日期，点「新建日程」或手机右上角的加号。填写标题、分类、时间和备注。支持全天、同日时间段以及按周批量创建 2、4、8 或 12 次。重复生成的日程可单独修改。
- 时间重叠会提示。勾选圆圈标记完成，点日程卡片编辑或删除，删除后可在提示条中撤销。
- 在周视图或月历上左右滑动，日期下的色点代表类别。在「记录」里按标题、备注、日期（如 `2026-12-24`）、类别和完成状态筛选。桌面快捷键为 Ctrl+N 新建、Ctrl+F 打开记录。
- 在设置里选择主题色、浅色或深色模式，也可以跟随系统。可指定启动首页。日程按当地钟表时间记录，不自动跨时区换算。

## 日程提醒

在新建或编辑日程时，打开「日程提醒」，选择「系统通知」或「闹钟响铃」。旧日程和新建日程默认不提醒。定时日程可以在开始时提醒，也可以提前 1 分钟至 7 天。全天日程可选择当天任意时刻，默认 09:00。保存前可以看到实际提醒时间。[查看 Android 提醒界面](docs/alarm.png) · [锁屏闹钟](docs/lockscreen.png)

### 测试闹钟

打开「设置 → 日程提醒」，启用「允许本机提醒」。点「立即测试」可直接检查弹窗和铃声，点「10 秒后」可先锁屏或收起到托盘。倒计时期间可取消，响铃后可停止，也可从系统通知选择稍后提醒。测试不会创建日程，不写入 OSS。[查看测试入口](docs/test-alarm.png)

### 稍后提醒

选「闹钟响铃」后，响铃时可以选择停止或稍后提醒。在「设置 → 日程提醒」选择稍后提醒间隔（5、10、15 或 30 分钟，默认 10 分钟）。点击稍后提醒会停止本次响铃，从点击时重新计时。这个操作只影响本机，日程的时间和其他设备的闹钟保持不变。普通系统通知不会弹出全屏闹钟。

### Android 16

- 在「设置 → 日程提醒」允许通知、精确闹钟和锁屏全屏显示。锁屏时可直接停止或推迟闹钟，设置了密码等安全锁屏时隐藏日程内容。手机正在使用时，系统通常以横幅形式提醒。未允许全屏显示时可从通知操作，未允许精确闹钟时可能延迟。
- 点「闹钟铃声」选择系统闹钟音或本地音频。点铃声右边的恢复按钮可改回系统默认。铃声仅保存在本机设置中，音频文件不会上传到 OSS。若选中的本地文件已无法读取，会尝试使用系统默认铃声。音量、通知渠道和勿扰设置会影响实际声音。
- 已排好的提醒无需联网，离开界面后仍可投递。重启解锁后会重新排程。在系统中强行停止 Dayloom 后，请重新打开应用。

### Windows 11 和 Ubuntu

闹钟通知里可选择稍后提醒或停止。保持 Dayloom 运行即可，可收起到托盘并启用静默自启。完全退出、电脑休眠或关机时无法按时提醒。如果在稍后提醒到期前重新打开应用，会继续计时。Ubuntu 需要桌面会话支持通知操作和声音主题。

在「设置 → 日程提醒 → 闹钟铃声」点当前铃声选择本地音频。Windows 支持 MP3、WAV、M4A、AAC、FLAC，Ubuntu 支持 MP3、WAV、FLAC、OGG Vorbis。具体解码能力取决于系统组件。点击铃声右侧的恢复按钮可改回系统默认。电脑只保存本机文件路径，请保留原文件。文件不可用时会尝试播放系统铃声。自定义铃声只用于闹钟，普通通知沿用系统通知音。

### 多设备提醒

提醒方式和时间随日程同步，各设备在收到日程后本地排程。若只希望手机响铃，可在电脑「设置 → 日程提醒」关闭「允许本机提醒」。改期、完成、删除或关闭提醒，会撤销本机和已同步更改的设备上的原提醒及稍后提醒。临近开始时请及时同步。请一并更新各端，1.3.0 之前的版本编辑日程可能丢失提醒。

## 桌面待办

在「设置 → 桌面待办」选择「仅今天」或「今起 7 天」。卡片默认显示从今天起 7 天内的未完成日程。点彩色圆圈完成一项，点日程标题打开详情，点右上角的加号新建日程。勾选后，日程和提醒会一起更新，其他设备按原有同步设置接收变更。

- **Windows 11**　打开「固定待办到桌面」，也可以点日程页的图钉或使用托盘菜单。拖动标题移动卡片，拖动右下角调整大小，滚轮或底部箭头可翻页。下次启动会恢复位置和大小。收起到托盘后卡片仍然可用，完全退出会关闭卡片。点卡片右上角的 × 可取消固定。按 Win+D 显示桌面后，卡片仍可勾选和翻页。保存或同步后，卡片会翻到新增或编辑的待办所在页。没有待办变化时保留当前页。
- **Windows 卡片样式**　调整好位置后开启「锁定位置和大小」可避免误拖。关闭锁定后可再次拖动或重置布局。「字体大小」可调至 12–22 px，时间、行高和每页条数会一起调整。「文字颜色」支持跟随主题、预设色或自定义六位十六进制色值，例如 `#A2F4CE`。
- **Android 16**　点「添加到主屏」并在系统弹窗中确认。若桌面不支持直接添加，长按主屏空白处，进入「小组件」后拖入 Dayloom。长按已添加的卡片可按桌面支持的方式调整大小。
- **显示与隐私**　卡片会显示日程标题和时间，请按需添加。显示范围和不透明度仅在当前设备保存。卡片默认不透明度 78%，两端均可调至 0%。全透明时建议深色壁纸配浅色文字，浅色壁纸配深色文字。

[Windows 全透明预览](https://qianyuan1437.github.io/Dayloom/#widgets) · [Windows 浅色预览](docs/widget-light.png) · [Windows 深色预览](docs/widget-dark.png) · [Android 主屏截图](docs/widget-android.png)

## 桌面与外观

- Windows 和 Ubuntu 可设置四档启动尺寸。标题栏最小化左侧的下箭头可随时收起到托盘。关闭窗口默认也收起到托盘，点击托盘菜单里的「显示 Dayloom」或再启动一次即可恢复。选择「退出 Dayloom」可结束进程。Ubuntu 需要 AppIndicator 支持，缺少托盘时窗口最小化到任务栏。
- 在「设置 → 启动与窗口」启用「开机自启」后可切换「开机时静默启动」。新版首次开启自启时默认静默，已配置的旧启动项保留原行为。手动运行程序仍会显示窗口。
- Windows 11 支持纯色、云母、亚克力和透明。选择非纯色材质后，可以在「设置 → 外观」调整背景不透明度（20% 至 100%）。各材质单独记忆，松开滑块保存。Ubuntu 在支持合成的桌面显示透明背景，模糊取决于合成器。高对比度模式使用纯色并停用滚动边缘模糊。
- 在设置开关上悬停或长按可查看说明。可滚动的页面和长菜单在边缘渐隐并逐渐模糊，滚到尽头时最后一项保持清晰。
- 图标可跟随主题色，也可以单独选择八种颜色，桌面端联动标题栏、窗口与托盘图标。Android 选项作用于应用内图标。
- 桌面默认启动时及运行中每 24 小时查询一次正式版，可在「版本与更新」关闭。所有平台均可手动检查。
- GitHub API 连接失败、超时或返回无效数据时，Dayloom 自动尝试 jsDelivr 和官网。可在「设置 → 版本与更新」点「备用源检查」跳过 GitHub API。备用源只提供版本号和发布状态，可能有缓存延迟。检查更新不发送日程或 OSS 配置。
- 发现新版后点击「打开发布页」下载安装。安装包仍由 GitHub Releases 分发，下载时需能访问 GitHub。桌面端更新前请从托盘退出旧版。

<a id="oss"></a>
## 多设备同步

1. 在阿里云准备一个**私有** OSS Bucket，为日程指定独立目录，例如 `Dayloom`（区分大小写，已连接的设备沿用原目录）。建议启用存储桶版本控制并按需备份。
2. 为每台设备准备限定目录的 RAM 凭证。参考[阿里云目录授权说明](https://www.alibabacloud.com/help/en/oss/the-you-are-forbidden-to-list-buckets-error-message-appears-when-you-log-on-to-ossbrowser-using-the-accesskey)。将下例中的 `examplebucket` 和 `Dayloom` 换成实际桶名和目录。无需列举其他桶或删除对象的权限。
3. 打开「设置 → 连接 OSS」，填入桶名、地域 ID（例如 `cn-hangzhou`）、目录、AccessKey ID 和 Secret。Windows 可从本机 OSS Sync 的默认配置位置选择桶和地域，密钥另行填写。**保存后会立即合并所选目录与本机的全部日程**，切换目录前请确认目标。
4. 其他设备使用相同的桶、地域和目录。先在设备 A 新建一项，点「立即同步」，再在设备 B 同步并勾选完成，最后回到 A 同步验证。断开连接会清除本机凭证，保留本地与云端记录。

```json
{
  "Version": "1",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["oss:ListObjects"],
      "Resource": ["acs:oss:*:*:examplebucket"],
      "Condition": { "StringLike": { "oss:Prefix": ["Dayloom/v1/devices/"] } }
    },
    {
      "Effect": "Allow",
      "Action": ["oss:GetObject", "oss:PutObject"],
      "Resource": ["acs:oss:*:*:examplebucket/Dayloom/v1/devices/*"]
    }
  ]
}
```

### 数据和冲突

- Windows 优先使用安装目录下的 `UserData/planner.json`，首次运行时从旧版应用数据目录复制日程与偏好，保留原件。安装路径不可写且尚无日程文件时使用原用户目录。请安装在个人可写目录，分享便携包时勿包含 UserData。Android 和 Ubuntu 使用应用私有目录。退出应用后可备份日程文件。不同设备必须保留独立设备标识，迁移到另一设备请使用同步。
- 连接凭证由 flutter_secure_storage 保存，传输采用 HTTPS 和 [OSS V4 请求签名](https://www.alibabacloud.com/help/en/oss/developer-reference/recommend-to-use-signature-version-4)。本地与桶内日程都是可读 JSON，未做端到端加密。请勿将凭证或个人日程上传到代码仓库。
- 每台设备只写自己的 `<目录>/v1/devices/<设备标识>.json`。每次读取并合并所有设备快照，按记录 ID 和修改时间选择较新版本。时间相同时优先保留删除标记，其他冲突按规范化 JSON 排序决定。请打开设备自动校时。同一条记录的并发编辑不会逐字段合并。
- 删除标记会保留，离线设备旧快照和桶内历史版本可能仍有原文。单份快照上限 16 MiB。自动同步在启动、恢复前台、修改后约 2 秒和设定的间隔触发。间隔可选 5、15、30 或 60 分钟。网络失败后本地记录保留，可以手动重试。OSS 可能产生存储、请求和流量费用。

连接 OSS 后，在「自动同步」下可以单独关闭「后台自动同步」。Windows 和 Ubuntu 的后台同步需要进程仍在运行。Android 由系统在联网时调度，即使应用进程已被系统回收也可以重新启动任务。后台间隔至少 15 分钟，系统省电和网络条件可能导致延迟。手动强行停止后请重新打开应用。

## 开发和构建

GitHub 正式版公开发布后，在仓库根目录使用 PowerShell 7 运行 `./tool/update-release-metadata.ps1`，随官网提交生成的 `docs/latest.json`。该脚本读取已公开的正式版，需已安装 GitHub CLI。备用源只读取这份文件。

基于 Flutter 3.41.7、Dart 3.11 和 Material 3。主要依赖为 path_provider、flutter_secure_storage、crypto 和 xml。Windows 安装程序使用 [Inno Setup 简体中文翻译](https://github.com/kira-96/Inno-Setup-Chinese-Simplified-Translation)，文件内保留作者信息。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter run
```

- Windows 需要 Visual Studio C++ 桌面开发和 Inno Setup 6。运行 `flutter build windows --release` 后，执行 `./tool/package-windows.ps1 -CrtDirectory "<Visual Studio 的 x64 CRT 可再发行文件目录>" -Compiler "<ISCC.exe 路径>"`。
- Android 使用 JDK 21 和 Android SDK 36。开发可用 `flutter build apk --debug`。发布时用环境变量 `DAYLOOM_KEYSTORE` 指向别名为 dayloom 的专属签名文件，`DAYLOOM_KEY_PASSWORD` 提供密码，执行 `flutter build apk --release`。签名材料须在项目外保存并独立备份。
- Linux 构建依赖见 [Ubuntu workflow](.github/workflows/linux.yml)。执行 `flutter build linux --release` 和 `bash tool/package-linux.sh`。工作流会在 Ubuntu 24.04 上运行测试、构建、安装并在 Xvfb 和测试托盘服务下验证静默启动、AppIndicator 注册、关闭隐藏和二次启动恢复。

同步测试使用模拟存储桶和固定签名向量，无需真实凭证。截图中的日程仅为示例，首次启动时本机日程为空。
