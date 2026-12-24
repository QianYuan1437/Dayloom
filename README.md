# 日织 Dayloom

Windows 11、Android 16 和 Ubuntu 24.04+ 的个人日程本。离线可用，支持用自己的阿里云 OSS 私有桶合并多台设备的记录。

[下载最新版本](https://github.com/QianYuan1437/Dayloom/releases/latest) · [项目主页](https://qianyuan1437.github.io/Dayloom/) · [手机界面](docs/mobile.png) · [报告问题](https://github.com/QianYuan1437/Dayloom/issues)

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
- 在设置里选择 8 种主题色、浅色或深色模式，也可以跟随系统。可指定启动首页。Windows 和 Ubuntu 支持开机自启和四档启动窗口尺寸，下次启动时应用。日程按当地钟表时间记录，不自动跨时区换算。当前版本不提供系统闹钟或后台常驻服务。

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
- 删除标记会保留，离线设备旧快照和桶内历史版本可能仍有原文。单份快照上限 16 MiB。自动同步在启动、恢复前台、修改后约 2 秒和运行中每 5 分钟触发。网络失败后本地记录保留，可以手动重试。OSS 可能产生存储、请求和流量费用。

## 开发和构建

基于 Flutter 3.41.7、Dart 3.11 和 Material 3。主要依赖为 path_provider、flutter_secure_storage、crypto 和 xml。Windows 安装程序使用 [Inno Setup 简体中文翻译](https://github.com/kira-96/Inno-Setup-Chinese-Simplified-Translation)，文件内保留作者信息。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter run
```

- Windows 需要 Visual Studio C++ 桌面开发和 Inno Setup 6。运行 `flutter build windows --release` 后，执行 `./tool/package-windows.ps1 -CrtDirectory "<Visual Studio 的 x64 CRT 可再发行文件目录>" -Compiler "<ISCC.exe 路径>"`。
- Android 使用 JDK 21 和 Android SDK 36。开发可用 `flutter build apk --debug`。发布时用环境变量 `DAYLOOM_KEYSTORE` 指向别名为 dayloom 的专属签名文件，`DAYLOOM_KEY_PASSWORD` 提供密码，执行 `flutter build apk --release`。签名材料须在项目外保存并独立备份。
- Linux 构建依赖见 [Ubuntu workflow](.github/workflows/linux.yml)。执行 `flutter build linux --release` 和 `bash tool/package-linux.sh`。工作流会在 Ubuntu 24.04 上运行测试、构建、安装并在 Xvfb 下验证首帧和二次启动。

同步测试使用模拟存储桶和固定签名向量，无需真实凭证。截图中的日程仅为示例，首次启动时本机日程为空。
