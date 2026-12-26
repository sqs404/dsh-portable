# DeepSeek Harness 便携版 · Windows x64

[**下载最新完整版**](https://github.com/sqs404/dsh-portable/releases/latest) · [发布记录](https://github.com/sqs404/dsh-portable/releases) · [使用说明](docs/使用说明.txt)

这是 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 的非官方 Windows 便携封装。仅维护**完整版（Full）**，内置 Node.js、DSH、原生 Office 引擎和完整的 npm 依赖。适用于 Windows 10 / 11 x64，无需另装 Node.js。

## 下载与启动

1. 打开最新发布页，在 **Assets** 中下载以 `-Full.zip` 结尾的文件。`-from-` 增量包、`.sha256`、JSON 和 GitHub 的 Source code 都不是安装包。
2. 将 ZIP 完整解压到可写的新目录，双击 **启动 DeepSeek Harness.exe**。不要在压缩包内直接运行。
3. 浏览器会打开本机登录页。按提示配置模型服务，选择工作区。调用在线模型需要网络和相应的服务凭据。

版本号彼此独立：[便携版 v1.0.0](https://github.com/sqs404/dsh-portable/releases/tag/v1.0.0) 内置 DSH `0.3.0-rc.4` 和 Node.js `v24.24.0`。该版本下载约 240 MiB，解压后约 731 MiB。实际安装版本见 `portable.json`。

### 常用操作

| 操作 | 方法 |
| --- | --- |
| 重新打开页面 | 再次双击启动器。直接输入裸地址可能返回 401，请不要转发带令牌的登录链接。 |
| 修改端口 | 关闭服务，在启动器旁的 `port.txt` 中写入 1–65535 的端口号。删除该文件恢复默认值 `3081`。 |
| 停止服务 | 关闭运行服务的命令行窗口。关闭浏览器标签页不会停止服务。 |
| 排查问题 | 启动日志见 `dsh-console.log`，更新日志见 `.portable-update/update.log`。 |

**从旧版本迁移：** 停止服务，备份旧目录中的 `data` 和 `port.txt`，再按需将它们复制到新解压的目录。不要混合覆盖旧程序文件。`data` 包含配置、凭据和会话，请勿分享整个使用过的便携目录。

## 自动更新与回滚

启动器在服务就绪后每 24 小时最多检查一次本仓库的最新正式发布，不跟随上游 npm 版本直接升级。更新会优先下载适用且更小的增量包，否则下载完整 ZIP。下载后和安装前均检查 SHA-256。GitHub API 限流时，改从同一 Release 读取 `portable-Full.json`。

已下载的更新会在关闭服务后下次启动时安装，不替换 `data` 或 `port.txt`。请为下载、解压和保留上一版程序预留空间。**回滚只恢复程序，不撤销用户数据迁移**，请定期备份 `data`。

先关闭服务，在便携目录打开 PowerShell：

```powershell
& ".\启动 DeepSeek Harness.exe" --update    # 手动检查更新
& ".\启动 DeepSeek Harness.exe" --rollback  # 恢复上一版程序，暂停自动更新
```

在启动器旁新建 `disable-auto-update.txt` 可停用自动检查和自动安装，删除后恢复。直接运行 Node 不会触发自动更新。

## 从源码构建

在 Windows x64 上克隆仓库，进入仓库根目录执行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Zip
```

脚本下载 Node.js，通过 npm 安装依赖并使用系统 .NET Framework 自带的 C# 编译器编译启动器。默认输出目录为 `dist-full`。不传 `-Zip` 时仅组装运行目录。可通过 `-OutDir` 指定空目录，或用 `-Registry`、`-NodeMirror`、`-CacheDir` 配置下载源和缓存。

### 测试

首次按默认设置构建成功后，运行以下测试。启动回归使用本地 npm 缓存和临时目录，更新测试使用模拟下载流，不会发布版本。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\regression.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\update.ps1
```

### 发布新版本

发布时递增 `-PortableVersion`（三段数字）。需要更换内置组件时另设 `-DshVersion` 和 `-NodeVersion`。要生成增量包，使用上一版完整解压目录作为只读基线，例如：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Zip `
    -PortableVersion 1.0.1 -PreviousDir "C:\previous\full-1.0.0"
```

将下列产物一起上传到 GitHub 正式 Release，设为 Latest。保留文件名中的 `Full`，已安装的更新器依赖这些名称。

- `DeepSeek-Harness-Portable-<版本>-Full.zip`：完整安装包。
- `DeepSeek-Harness-Portable-<版本>-Full-from-<旧版本>.zip`：可选的增量包。
- 各 ZIP 对应的 `.sha256` 和更新清单 `portable-Full.json`。

不要手动压缩使用过的目录。构建脚本使用干净的 npm 安装生成发布包，排除本地配置、日志和用户数据。

## 许可与上游

本项目使用 [MIT 许可证](LICENSE)。内置组件遵循各自的许可证，详见[第三方声明](THIRD_PARTY_NOTICES.md)和[上游 npm 包](https://www.npmjs.com/package/@deepseek-ai/dsh)。
