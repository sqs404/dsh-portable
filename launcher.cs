// Windows 便携版启动器。登录链接只保存在运行中的启动器内存中。
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

static class DshLauncher
{
    const int DEFAULT_PORT = 3081;
    static readonly object Sync = new object();
    static StreamWriter logWriter;
    static string loginUrl;

    static int Main(string[] args)
    {
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            bool skip = args.Length == 1 && args[0] == "--skip-update";
            if (args.Length != 0 && !skip) return PortableUpdate.Command(root, args);
            using (PortableUpdate.Running(root)) return Run(skip);
        }
        catch (Exception ex) { Fail("无法启动便携版：" + ex.Message); return 1; }
        finally
        {
            lock (Sync)
            {
                if (logWriter != null) logWriter.Dispose();
                logWriter = null;
            }
        }
    }

    static int Run(bool skipUpdate)
    {
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string nodeExe = Path.Combine(baseDir, "node.exe");
        string entry = Path.Combine(baseDir, "node_modules", "@deepseek-ai", "dsh", "lib", "bin.js");
        string dataDir = Path.Combine(baseDir, "data");
        int port = DEFAULT_PORT;

        if (!File.Exists(nodeExe))
        {
            Fail("未找到 node.exe（请确认它与启动器在同一目录）");
            return 1;
        }
        // 新布局入口：node_modules\@deepseek-ai\dsh\lib\bin.js；兼容旧源码布局 apps\cli\lib\bin.js
        if (!File.Exists(entry))
        {
            // 兼容旧源码布局 apps\cli\lib\bin.js
            string legacy = Path.Combine(baseDir, "apps", "cli", "lib", "bin.js");
            if (File.Exists(legacy)) entry = legacy;
            else
            {
                Fail("未找到 DeepSeek Harness 运行时（node_modules\\@deepseek-ai\\dsh\\lib\\bin.js 缺失）");
                return 1;
            }
        }

        string portFile = Path.Combine(baseDir, "port.txt");
        if (File.Exists(portFile) &&
            (!int.TryParse(File.ReadAllText(portFile).Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out port)
             || port < 1 || port > 65535))
        {
            Fail("port.txt 必须是 1 到 65535 之间的整数；删除该文件可恢复默认端口 3081。");
            return 1;
        }

        // 同一目录、同一端口的第二次启动只发信号，不读取旧日志，也不交换登录凭据。
        string key;
        using (SHA256 hash = SHA256.Create())
            key = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(baseDir.ToUpperInvariant())));
        bool first;
        using (EventWaitHandle reopen = new EventWaitHandle(false, EventResetMode.AutoReset,
            @"Local\DshPortable-" + key + "-" + port, out first))
        {
            if (!first) { reopen.Set(); return 0; }
            if (PortOpen("127.0.0.1", port))
            {
                Fail("端口 " + port + " 已被其他程序占用，请在 port.txt 中指定另一个端口。");
                return 1;
            }
            if (!skipUpdate && PortableUpdate.Handoff(baseDir, false, false)) return 0;
            Directory.CreateDirectory(dataDir);
            return Serve(baseDir, nodeExe, entry, dataDir, port, reopen);
        }
    }

    static int Serve(string baseDir, string nodeExe, string entry, string dataDir, int port, EventWaitHandle reopen)
    {
        // 运行日志（每次启动覆盖，便于排查启动失败）
        try
        {
            logWriter = new StreamWriter(Path.Combine(baseDir, "dsh-console.log"), false, new UTF8Encoding(true));
            logWriter.AutoFlush = true;
        }
        catch { logWriter = null; }

        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = nodeExe;
        psi.EnvironmentVariables["DSH_HOME"] = dataDir;
        // --no-open：新版 dsh 默认会自动打开浏览器，由启动器统一负责"就绪后打开一次"，
        // 这样既避免弹出两个页面，又能拿到 token 地址。
        psi.Arguments = "\"" + entry + "\" web --host 127.0.0.1 --port " + port.ToString() + " --no-open";
        psi.WorkingDirectory = baseDir;
        psi.UseShellExecute = false;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        // Node 固定输出 UTF-8；不指定时 StreamReader 会按系统 OEM 代码页解码，中文日志乱码。
        psi.StandardOutputEncoding = new UTF8Encoding(false);
        psi.StandardErrorEncoding = new UTF8Encoding(false);
        psi.CreateNoWindow = false; // 双击时给 node 子进程一个可关闭的控制台窗口

        using (Process child = new Process())
        using (ManualResetEvent ready = new ManualResetEvent(false))
        using (ManualResetEvent exited = new ManualResetEvent(false))
        {
            child.StartInfo = psi;
            child.EnableRaisingEvents = true;
            child.Exited += delegate { try { exited.Set(); } catch (ObjectDisposedException) { } };
            child.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e)
            {
                if (e.Data == null) return;
                Log(e.Data);
                string url = ExtractLoginUrl(e.Data, port);
                if (url == null) return;
                lock (Sync) { loginUrl = url; }
                ready.Set();
            };
            child.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e)
            {
                if (e.Data != null) Log(e.Data);
            };
            child.Start();
            child.BeginOutputReadLine();
            child.BeginErrorReadLine();

            // 监听端口开放不等于初始化完成；只接受本次进程明确公告的本机入口。
            WaitHandle[] startup = { exited, ready };
            int state = WaitHandle.WaitAny(startup, 90000);
            if (state == WaitHandle.WaitTimeout)
            {
                Log("启动超过 90 秒，继续等待 DSH 就绪。");
                state = WaitHandle.WaitAny(startup);
            }
            if (state == 0 || child.HasExited)
            {
                child.WaitForExit();
                Fail("DSH 就绪前退出，退出码 " + child.ExitCode + "。请查看 dsh-console.log。");
                return child.ExitCode == 0 ? 1 : child.ExitCode;
            }

            // 启动期间的重复双击合并为一次。就绪后可再次双击打开新的浏览器页面。
            PortableUpdate.Background(baseDir);
            reopen.Reset();
            WaitHandle[] running = { exited, reopen };
            do
            {
                if (child.HasExited) break;
                string url;
                lock (Sync) { url = loginUrl; }
                OpenBrowser(url);
            } while (WaitHandle.WaitAny(running) == 1);
            child.WaitForExit();
            return child.ExitCode;
        }
    }

    static string ExtractLoginUrl(string line, int port)
    {
        string root = "http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture) + "/";
        string prefix = "dsh web: " + root;
        if (line == null || !line.StartsWith(prefix, StringComparison.Ordinal)) return null;
        string query = line.Substring(prefix.Length);
        if (query.Length != 0 && !Regex.IsMatch(query, @"\A\?token=[A-Za-z0-9_.-]+\z")) return null;
        return root + query;
    }

    static void Log(string message)
    {
        lock (Sync)
        {
            if (logWriter == null) return;
            string safe = Regex.Replace(message, @"(?i)([?&]token=)[^\s&#]+", "$1[已隐藏]");
            try { logWriter.WriteLine(DateTime.Now.ToString("HH:mm:ss") + " " + safe); }
            catch (IOException) { }
        }
    }

    static void OpenBrowser(string url)
    {
        Log("打开浏览器");
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo(url);
            psi.UseShellExecute = true;
            Process.Start(psi);
        }
        catch (Exception) { Fail("无法打开默认浏览器。请检查默认浏览器设置后再次双击启动器。"); }
    }

    /// 尝试建立 TCP 连接判断端口是否已就绪。
    static bool PortOpen(string host, int port)
    {
        try
        {
            using (TcpClient client = new TcpClient())
            {
                IAsyncResult ar = client.BeginConnect(host, port, null, null);
                using (WaitHandle wait = ar.AsyncWaitHandle)
                    if (!wait.WaitOne(800)) return false;
                client.EndConnect(ar);
                return client.Connected;
            }
        }
        catch { return false; }
    }

    static void Fail(string message)
    {
        Log("失败: " + message);
        try
        {
            System.Windows.Forms.MessageBox.Show(message, "DeepSeek Harness 便携版", System.Windows.Forms.MessageBoxButtons.OK, System.Windows.Forms.MessageBoxIcon.Error);
        }
        catch
        {
            try { File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "启动失败.log"), message + Environment.NewLine); }
            catch { }
        }
    }
}
