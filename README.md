# DeepSeek Harness 免安装便携版（Windows）构建工程

DeepSeek Harness 的 Windows 免安装便携版：内置官方 Node.js 与全部程序包，解压后双击启动器即可使用，无需安装任何软件。

本仓库提供启动器源码（C#）、一键构建脚本与使用文档。

## 快速使用

从 [Releases](https://github.com/sqs404/dsh-portable/releases) 下载最新压缩包，解压后双击「启动 DeepSeek Harness.exe」即可使用（默认端口 3081）。

## 仓库内容

```
dsh-portable/
├── launcher.cs                 启动器源码（C#）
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

### 手动构建（需要另备 npm）

```bat
:: 1. Node.js 运行时
::    从 https://nodejs.org/dist/v24.24.0/node-v24.24.0-win-x64.zip 解压出 node.exe

:: 2. 官方运行时依赖
mkdir dist && cd dist
echo {"name":"dsh-portable-runtime","private":true,"dependencies":{"@deepseek-ai/dsh":"0.3.0-rc.4"}}> package.json
npm install --ignore-scripts --no-audit --no-fund

:: 3. 编译启动器（Windows 自带 .NET Framework 编译器）
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:winexe /codepage:65001 ^
    /r:System.Windows.Forms.dll /out:"启动 DeepSeek Harness.exe" ..\launcher.cs

:: 4. 把 node.exe 复制进 dist 即完成；双击启动器即可运行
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
