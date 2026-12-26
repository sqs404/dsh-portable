# DeepSeek Harness 免安装便携版（Windows）构建工程

DeepSeek Harness 的 Windows 免安装便携版：内置官方 Node.js 与所选版型的程序包，解压后双击启动器即可使用，无需安装任何软件。

本仓库提供启动器源码（C#）、一键构建脚本与使用文档。

## 快速使用

从 [Releases](https://github.com/sqs404/dsh-portable/releases) 下载最新压缩包，解压后双击「启动 DeepSeek Harness.exe」即可使用（默认端口 3081）。

## 版型与自动更新

便携版版本号和 DSH 版本号分开管理。便携版 `1.0.0` 内置 DSH `0.3.0-rc.4`，可在 `portable.json` 查看版型和版本。

| 版型 | 用途 | 默认目录 |
| --- | --- | --- |
| Standard | 推荐。去除调试符号、源码映射、类型声明、部分包的开发源码和非目标架构预编译件，保留 Windows x64 Office 引擎 | `dist` |
| Full | 保留 npm 在 Windows x64 上安装的全部依赖文件，便于调试 | `dist-full` |

两版均保留原生 Office 引擎和自动更新。Full 方便调试依赖，并不增加模型能力或解锁额外功能。

首次从旧便携版迁移：关闭服务，备份旧 `data`，将新版解压到新目录，按需复制 `data` 和 `port.txt`，不要覆盖混装。旧启动器没有自动更新能力。

- 启动器在服务就绪后后台检查本仓库的 GitHub `releases/latest`，每 24 小时最多自动检查一次。不会跟随 npm 自动切换上游版本，也不会跨版型升级。网络异常不阻止使用。
- 只接受符合命名规则的较新正式发布附件。优先下载匹配当前版本且较小的增量包，否则下载同版型完整 ZIP。下载时按 GitHub API 提供的 SHA-256 校验。API 限流时改用同仓库最新发布的 `portable-版型.json` 清单进行校验，安装前复核；缺少摘要则拒绝。差分校验失败后下次检查改用完整包。请勿将未经信任的文件放入程序目录。
- 更新在关闭服务后下次启动时安装，不中断当前会话。下载未完成就退出时，下次检查重新下载。更新缓存、日志及上一版程序在 `.portable-update`，更新时请预留完整安装包和临时目录所需空间。
- 不覆盖 `data`、`port.txt` 和其他用户文件。回滚只恢复程序，不撤销 DSH 的数据迁移。安装前备份重要数据。
- 在启动器同目录新建 `disable-auto-update.txt` 停用自动检查及自动安装，删除后恢复。命令行直接启动 Node 不触发更新。

在便携目录 PowerShell 里执行（建议先关闭服务）：

```powershell
& ".\启动 DeepSeek Harness.exe" --update    # 手动检查，下载完成后确认安装
& ".\启动 DeepSeek Harness.exe" --rollback  # 恢复上一版并停用自动更新
```

## 仓库内容

```
dsh-portable/
├── launcher.cs                 启动器源码（C#）
├── update.cs                   自动更新与安装回滚
├── pack.cs                     分版裁剪、打包及差分索引
├── tests/                      服务回归和更新器测试
├── build.ps1                   一键构建脚本（下载 Node → 安装依赖 → 编译 → 组装）
├── docs/使用说明.txt            成品内置的中文使用说明
├── LICENSE / THIRD_PARTY_NOTICES.md
└── README.md                   本说明
```

## 从源码构建

### 环境要求

- **64 位 Windows 10 / 11**（构建与运行均需）
- 网络连接（下载 Node.js 与 npm 依赖）

无需安装任何开发工具：Node.js 由脚本自动下载，C# 编译器使用 Windows 自带的 `csc`。

### 一键构建

```powershell
# 默认使用官方源
powershell -ExecutionPolicy Bypass -File .\build.ps1 -Zip
```

国内网络加速：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1 -Zip `
    -Registry "https://registry.npmmirror.com/" `
    -NodeMirror "https://npmmirror.com/mirrors/node/"
```

脚本执行：

1. 下载官方 **Node.js**（默认 v24.24.0）并取出 `node.exe`；DSH 0.3 要求 Node.js 24.22.3+（24.x）或 26.13.1+，缓存版本不符会自动重新下载；
2. 用 npm **扁平安装**官方发布包 `@deepseek-ai/dsh@0.3.0-rc.4`（`--ignore-scripts`，产物为纯真实目录、零链接）；版本变化时先在临时目录安装、校验新运行时，再替换旧文件；
   想用预览版本可传具体发布号，例如 `-DshVersion "0.4.0-alpha.1"`；
3. 用系统自带 `csc` 编译 `launcher.cs` 生成 `启动 DeepSeek Harness.exe`（每次构建都重新编译，避免沿用旧启动器）；
4. 复制文档，组装出 `dist\` 便携目录（可选 `-Zip` 打包）。

`-OutDir` 请选择空目录或原便携版构建目录。升级前请先关闭服务并备份 `data\`。
打包只收录运行时、依赖、清单、启动器和随附文档，不包含 `data\`、日志、`port.txt` 和其他根目录文件。不要直接压缩用过的整个目录。

### 构建与发布其他版型

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Edition Full -Zip
# 示例：基于独立目录中已解压的 1.0.0 标准版生成下一版标准 ZIP 和增量 ZIP
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Edition Standard -PortableVersion 1.0.1 -PreviousDir C:\previous\standard -Zip
```

发布前递增 `-PortableVersion`（三段数字），按需设置 `-DshVersion`。`-Zip` 总是安装干净的新依赖，使用 npm 缓存加速。`-PreviousDir` 只用于读取同版型的旧文件，不会被写入。差分包包含新增或改变的文件和可复用文件的哈希清单，不是独立安装包。

每次将各版型完整包 `DeepSeek-Harness-Portable-版本-版型.zip`、可选差分包 `DeepSeek-Harness-Portable-版本-版型-from-旧版本.zip`、对应 `.sha256` 和每个版型生成的 `portable-版型.json` 一起上传到同一正式 Release，设为 Latest。不要重命名附件。发布摘要来自 GitHub 或同一发布的校验清单，不等同于独立代码签名。

### 自动化测试

```powershell
# 先用默认参数成功构建以填充本地 npm 缓存
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\regression.ps1 -Edition Standard
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\regression.ps1 -Edition Full
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\update.ps1
```

## 使用方法

1. 把构建产物（或 Releases 下载的压缩包）解压到任意位置（路径可含中文）；
2. 双击 **`启动 DeepSeek Harness.exe`**；
3. 浏览器自动打开 `http://127.0.0.1:3081`，按页面提示配置模型服务（如 DeepSeek API Key）后即可使用；
4. 关闭弹出的黑色命令行窗口即停止服务。

- **自定义端口**：目录下新建 `port.txt` 写入端口号即可（默认 3081）；
- **命令行启动**（在便携目录的 cmd 中执行，端口按需更换）：

```bat
set "DSH_HOME=%CD%\data"
node.exe node_modules\@deepseek-ai\dsh\lib\bin.js web --host 127.0.0.1 --port 3081
```

## 工作原理

- 启动器为内置 Node 进程设置 `DSH_HOME`，首次运行自动初始化 `data\profiles\web`。
- 登录地址仅取自当前进程公告的 `127.0.0.1` 和选定端口。启动器不从日志恢复登录链接，日志中的 token 参数会被隐藏。
- 再次双击时，启动器通知同目录、同端口的运行实例重新打开浏览器；启动中的双击会合并。端口被其他程序占用时提示修改 `port.txt`。
- 手动启动时，请打开终端打印的登录链接；无有效 Cookie 直接访问裸地址可能返回 401。

## 注意事项

- 官方标注 DeepSeek Harness 为**开发者预览版**，迭代快，可能存在破坏性变更；
- Agent 可能修改文件、执行命令，请从测试目录开始使用；
- 模型 API 与联网搜索需要网络；离线时可启动程序但无法调用模型；
- 仅支持 **64 位 Windows 10 / 11**；
- 本工程为官方 npm 发布包的 Windows 分发封装，非官方制品；许可证 MIT（见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`），版权归 DeepSeek AI 及其贡献者所有。

## 相关链接

- 官方项目：[deepseek-ai/deepseek-harness](https://github.com/deepseek-ai/deepseek-harness)
- 官方 npm 包：[`@deepseek-ai/dsh`](https://www.npmjs.com/package/@deepseek-ai/dsh)
