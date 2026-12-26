using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

// Updates come exclusively from the public Releases API. Never send a GitHub credential.
internal static class PortableUpdate
{
    const string Repo = "sqs404/dsh-portable";
    const string Prefix = "DeepSeek-Harness-Portable-";
    const string StateName = ".portable-update";
    const string Launcher = "启动 DeepSeek Harness.exe";
    static readonly string[] Managed = { "node_modules", "node.exe", "package.json", "package-lock.json",
        "LICENSE", "README.md", "使用说明.txt", "THIRD_PARTY_NOTICES.md", "portable.json", Launcher };
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    static readonly Regex VersionText = new Regex(@"^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$");
    static readonly Regex Digest = new Regex("^[a-f0-9]{64}$");
    internal sealed class Bundle { public string version { get; set; } public string edition { get; set; } public string dsh { get; set; } }
    internal sealed class Asset { public string name { get; set; } public string digest { get; set; } public long size { get; set; } }
    internal sealed class Release { public string tag_name { get; set; } public bool prerelease { get; set; } public bool draft { get; set; } public Asset[] assets { get; set; } }
    internal sealed class Pending { public string version { get; set; } public string sha { get; set; } public bool delta { get; set; } public string from { get; set; } }

    static T Json<T>(string text) { return new JavaScriptSerializer().Deserialize<T>(text); }
    static Bundle Info(string root)
    {
        var info = Json<Bundle>(File.ReadAllText(Path.Combine(root, "portable.json"), Utf8));
        if (!VersionText.IsMatch(info.version) || !Regex.IsMatch(info.edition, "^(Standard|Full)$"))
            throw new InvalidDataException("便携版信息无效");
        return info;
    }

    static void NoLink(string path)
    {
        if ((Directory.Exists(path) || File.Exists(path)) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("更新路径不能是链接：" + path);
    }
    static string State(string root)
    {
        string dir = Path.Combine(root, StateName);
        NoLink(dir);
        Directory.CreateDirectory(dir);
        return dir;
    }
    static void Note(string dir, string text)
    {
        try { File.AppendAllText(Path.Combine(dir, "update.log"), DateTime.Now.ToString("s") + " " + text + Environment.NewLine, Utf8); }
        catch { }
    }
    static string Sha(Stream stream)
    {
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }
    static void Require(bool valid, string message) { if (!valid) throw new InvalidDataException(message); }

    internal static Asset Select(Release release, Bundle current, bool fullOnly, out string target, out bool delta)
    {
        target = null; delta = false;
        if (release.draft || release.prerelease || release.assets == null) return null;
        Asset full = null;
        string pattern = "^" + Prefix + @"([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})-" + current.edition + @"\.zip$";
        foreach (var file in release.assets)
        {
            Match m = Regex.Match(file.name, pattern);
            if (!m.Success || new Version(m.Groups[1].Value) <= new Version(target ?? current.version)) continue;
            full = file; target = m.Groups[1].Value;
        }
        if (full == null || fullOnly) return full;
        string wanted = Prefix + target + "-" + current.edition + "-from-" + current.version + ".zip";
        foreach (var file in release.assets)
            if (file.name == wanted && file.size > 0 && file.size < full.size && ValidDigest(file))
            { delta = true; return file; }
        return full;
    }
    static bool ValidDigest(Asset file)
    {
        return file.digest != null && file.digest.StartsWith("sha256:", StringComparison.Ordinal) && Digest.IsMatch(file.digest.Substring(7));
    }

    static HttpWebResponse Get(string url)
    {
        for (int i = 0; i < 5; i++)
        {
            var uri = new Uri(url);
            Require(uri.Scheme == "https" && uri.IsDefaultPort && (uri.Host == "api.github.com" || uri.Host == "github.com" ||
                uri.Host.EndsWith(".githubusercontent.com", StringComparison.OrdinalIgnoreCase)), "更新地址不受信任");
            var req = (HttpWebRequest)WebRequest.Create(uri);
            req.UserAgent = "dsh-portable-updater"; req.AllowAutoRedirect = false;
            req.Timeout = 15000; req.ReadWriteTimeout = 30000;
            var response = (HttpWebResponse)req.GetResponse();
            if (response.StatusCode == HttpStatusCode.OK) return response;
            using (response) { url = new Uri(uri, response.Headers["Location"]).AbsoluteUri; }
        }
        throw new IOException("更新地址重定向过多");
    }

    static Release Latest(string root)
    {
        try
        {
            using (var response = Get("https://api.github.com/repos/" + Repo + "/releases/latest"))
            using (var reader = new StreamReader(response.GetResponseStream(), Utf8)) return Json<Release>(reader.ReadToEnd());
        }
        catch (WebException error)
        {
            using (var response = error.Response as HttpWebResponse)
            {
                if (response == null || ((int)response.StatusCode != 429 && response.StatusCode != HttpStatusCode.Forbidden)) throw;
            }
        }

        // A per-edition asset avoids the API quota shared by anonymous clients.
        string url = "https://github.com/" + Repo + "/releases/latest/download/portable-" + Info(root).edition + ".json";
        using (var response = Get(url))
        using (var reader = new StreamReader(response.GetResponseStream(), Utf8))
        {
            var result = Json<Release>(reader.ReadToEnd());
            result.tag_name = null; // Resolve against latest/download, not a tag from the file.
            return result;
        }
    }

    static string Check(string root, bool manual)
    {
        string dir = State(root);
        using (File.Open(Path.Combine(dir, "download.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
        {
            string stamp = Path.Combine(dir, "last-check");
            string pending = Path.Combine(dir, "pending.json");
            if (File.Exists(pending)) return "已下载更新。请关闭服务并重新启动便携版。";
            if (!manual && DateTime.UtcNow - File.GetLastWriteTimeUtc(stamp) < TimeSpan.FromHours(24)) return null;
            if (!manual) File.WriteAllText(stamp, "");
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            Release release;
            try { release = Latest(root); }
            catch (WebException error)
            {
                using (var response = error.Response as HttpWebResponse)
                {
                    if (response != null && response.StatusCode == HttpStatusCode.NotFound)
                        return "最新发布尚未提供当前版型的自动更新清单。";
                    throw;
                }
            }
            return Queue(root, release, delegate(string url) { return Get(url).GetResponseStream(); });
        }
    }

    internal static string Queue(string root, Release release, Func<string, Stream> fetch)
    {
        string dir = State(root);
        string pending = Path.Combine(dir, "pending.json");
        string stamp = Path.Combine(dir, "last-check");
        var current = Info(root);
        string target; bool delta;
        var file = Select(release, current, File.Exists(Path.Combine(dir, "force-full")), out target, out delta);
        if (file == null) { File.WriteAllText(stamp, ""); return "没有更新的同版型便携包。"; }
        Require(ValidDigest(file) && file.size > 0 && file.size < 1024L * 1024 * 1024, "附件大小或 SHA-256 无效");
        string route = release.tag_name == null ? "latest/download/" : "download/" + Uri.EscapeDataString(release.tag_name) + "/";
        string url = "https://github.com/" + Repo + "/releases/" + route + file.name;
        string archive = Path.Combine(dir, "pending.zip");
        NoLink(archive);
        try
        {
            using (var input = fetch(url))
            using (var output = new FileStream(archive, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
            {
                byte[] buffer = new byte[131072]; int n;
                while ((n = input.Read(buffer, 0, buffer.Length)) > 0)
                {
                    Require(output.Length + n <= file.size, "附件超出声明大小");
                    output.Write(buffer, 0, n);
                }
                output.Position = 0;
                Require(output.Length == file.size && Sha(output) == file.digest.Substring(7), "下载校验失败");
            }
        }
        catch
        {
            if (delta) { File.WriteAllText(Path.Combine(dir, "force-full"), ""); File.Delete(stamp); }
            if (File.Exists(archive)) File.Delete(archive);
            throw;
        }
        var item = new Pending { version = target, sha = file.digest.Substring(7), delta = delta, from = current.version };
        NoLink(pending + ".tmp");
        File.WriteAllText(pending + ".tmp", new JavaScriptSerializer().Serialize(item), Utf8);
        File.Move(pending + ".tmp", pending);
        File.WriteAllText(stamp, "");
        return "已下载并校验 " + target + (delta ? " 增量包" : " 完整包") + "。关闭服务后下次启动自动安装。";
    }

    internal static void Background(string root)
    {
        if (!Enabled(root)) return;
        ThreadPool.QueueUserWorkItem(delegate {
            try { string text = Check(root, false); if (text != null) Note(State(root), text); }
            catch (Exception ex) { Note(Path.Combine(root, StateName), "检查更新失败：" + ex.Message); }
        });
    }

    // Only add files in the application allowlist; never unpack data, settings or arbitrary root files.
    static string SafePath(string root, string name)
    {
        string[] parts = name.Split('/');
        Require(parts.Length == 1 ? name != "node_modules" && Array.IndexOf(Managed, name) >= 0 : parts[0] == "node_modules", "更新包含非程序文件");
        string path = root;
        foreach (string part in parts)
        {
            Require(part.Length > 0 && part.IndexOfAny(Path.GetInvalidFileNameChars()) < 0 && !part.EndsWith(".") && !part.EndsWith(" ") &&
                !Regex.IsMatch(part, @"^(CON|NUL|PRN|AUX|COM[0-9]|LPT[0-9])(\.|$)", RegexOptions.IgnoreCase), "非法文件路径");
            path = Path.Combine(path, part);
        }
        return path;
    }

    internal static void Prepare(string root, string stage, string archive, Pending item)
    {
        var current = Info(root);
        Require(current.version == item.from && VersionText.IsMatch(item.version) && new Version(item.version) > new Version(current.version), "更新不适用于当前版本");
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var input = File.OpenRead(archive))
        {
            Require(Sha(input) == item.sha, "安装包校验失败");
            input.Position = 0;
            using (var zip = new ZipArchive(input, ZipArchiveMode.Read))
            {
                long total = 0;
                Require(zip.Entries.Count <= 100000, "文件数超限");
                foreach (var entry in zip.Entries)
                {
                    string name = entry.FullName;
                    Require(entry.Length >= 0 && entry.Length < 1024L * 1024 * 1024 && (total += entry.Length) <= 3L * 1024 * 1024 * 1024 && seen.Add(name), "重复文件或解压大小超限");
                    if (name == "reuse.sha256" && item.delta) continue;
                    string path = SafePath(stage, name);
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    entry.ExtractToFile(path);
                }
                if (item.delta)
                {
                    var list = zip.GetEntry("reuse.sha256");
                    Require(list != null && list.Length < 32 * 1024 * 1024, "差分索引缺失或过大");
                    using (var reader = new StreamReader(list.Open(), Utf8))
                    {
                        string line;
                        while ((line = reader.ReadLine()) != null)
                        {
                            Require(line.Length > 66 && line.Substring(64, 2) == "  " && Digest.IsMatch(line.Substring(0,64)), "差分索引损坏");
                            string name = line.Substring(66);
                            Require(seen.Add(name) && seen.Count <= 100000, "重复的差分路径");
                            string source = SafePath(root, name);
                            string dest = SafePath(stage, name);
                            Directory.CreateDirectory(Path.GetDirectoryName(dest));
                            File.Copy(source, dest);
                            using (var data = File.OpenRead(dest)) Require(Sha(data) == line.Substring(0,64), "旧文件不匹配：" + name);
                        }
                    }
                }
            }
        }
        var next = Info(stage);
        Require(next.version == item.version && next.edition == current.edition, "更新版型或版本错误");
        Validate(stage);
    }

    static void Validate(string dir)
    {
        foreach (string name in Managed)
        {
            string path = Path.Combine(dir, name); NoLink(path);
            Require(name == "node_modules" ? Directory.Exists(path) : File.Exists(path), "缺少程序文件：" + name);
        }
        Require(File.Exists(Path.Combine(dir, "node_modules/@deepseek-ai/dsh/lib/bin.js")), "缺少 DSH 入口");
    }
    static void Move(string from, string to, string name)
    {
        string a = Path.Combine(from, name), b = Path.Combine(to, name);
        if (name == "node_modules") Directory.Move(a, b); else File.Move(a, b);
    }

    internal static void Swap(string root, string stage, string backup)
    {
        Validate(root); Validate(stage);
        Directory.CreateDirectory(backup);
        var saved = new Stack<string>(); var installed = new Stack<string>();
        try
        {
            foreach (string name in Managed)
            {
                Move(root, backup, name); saved.Push(name);
                Move(stage, root, name); installed.Push(name);
            }
        }
        catch
        {
            while (installed.Count > 0) Move(root, stage, installed.Pop());
            while (saved.Count > 0) Move(backup, root, saved.Pop());
            throw;
        }
    }

    static bool Enabled(string root) { return !File.Exists(Path.Combine(root, "disable-auto-update.txt")); }
    internal static FileStream Running(string root)
    {
        return File.Open(Path.Combine(State(root), "running.lock"), FileMode.OpenOrCreate, FileAccess.Read, FileShare.Read);
    }

    // A temporary copy is needed because Windows locks an executing .exe.
    internal static bool Handoff(string root, bool rollback, bool explicitApply)
    {
        string dir = State(root);
        if (!rollback && ((!explicitApply && !Enabled(root)) || !File.Exists(Path.Combine(dir, "pending.json")))) return false;
        if (rollback) Validate(Path.Combine(dir, "previous"));
        string worker = Path.Combine(dir, "install.exe");
        NoLink(worker);
        File.Copy(Application.ExecutablePath, worker, true);
        Process.Start(new ProcessStartInfo(worker, (rollback ? "--restore " : "--install ") + Process.GetCurrentProcess().Id)
            { UseShellExecute = false, WorkingDirectory = dir });
        return true;
    }

    static int Install(string dir, bool rollback, int parentId)
    {
        var folder = new DirectoryInfo(dir.TrimEnd(Path.DirectorySeparatorChar));
        Require(folder.Name == StateName && Path.GetFileName(Application.ExecutablePath) == "install.exe", "只允许由启动器调用安装程序");
        string root = folder.Parent.FullName; NoLink(dir);
        try { using (var parent = Process.GetProcessById(parentId)) Require(parent.WaitForExit(15000), "原启动器未退出"); }
        catch (ArgumentException) { }
        string pending = Path.Combine(dir, "pending.json"), archive = Path.Combine(dir, "pending.zip");
        string previous = Path.Combine(dir, "previous"), force = Path.Combine(dir, "force-full");
        string stage = Path.Combine(dir, "stage-" + Guid.NewGuid().ToString("N"));
        string backup = Path.Combine(dir, "backup-" + Guid.NewGuid().ToString("N"));
        bool blocked = false;
        try
        {
            using (File.Open(Path.Combine(dir, "running.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            using (File.Open(Path.Combine(dir, "download.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                NoLink(previous);
                try
                {
                    if (!rollback)
                    {
                        Directory.CreateDirectory(stage);
                        var item = Json<Pending>(File.ReadAllText(pending, Utf8));
                        Prepare(root, stage, archive, item);
                    }
                    Swap(root, rollback ? previous : stage, backup);
                }
                catch
                {
                    blocked = Directory.Exists(backup) && Directory.GetFileSystemEntries(backup).Length != 0;
                    if (!rollback && !blocked)
                    {
                        File.WriteAllText(force, ""); File.Delete(Path.Combine(dir, "last-check"));
                        File.Delete(pending); File.Delete(archive);
                    }
                    throw;
                }
                if (rollback) File.WriteAllText(Path.Combine(root, "disable-auto-update.txt"), "Rollback: delete to enable auto update.");
                File.Delete(pending); File.Delete(archive); File.Delete(force);
                if (Directory.Exists(previous)) Directory.Delete(previous, true);
                Directory.Move(backup, previous);
                Note(dir, "当前便携版：" + Info(root).version);
            }
        }
        catch (Exception ex)
        {
            Note(dir, "更新未完成：" + ex.Message);
            if (blocked) throw new IOException("回滚未完成，旧文件已保留：" + backup, ex);
            if (rollback) throw;
        }
        finally
        {
            if (!blocked && Directory.Exists(stage)) { try { Directory.Delete(stage, true); } catch { } }
        }
        Process.Start(new ProcessStartInfo(Path.Combine(root, Launcher), "--skip-update") { WorkingDirectory = root, UseShellExecute = false });
        return 0;
    }

    internal static int Command(string root, string[] args)
    {
        if (args.Length == 2 && (args[0] == "--install" || args[0] == "--restore")) return Install(root, args[0] == "--restore", int.Parse(args[1]));
        if (args.Length == 1 && args[0] == "--rollback")
        {
            using (File.Open(Path.Combine(State(root), "running.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)) { }
            Handoff(root, true, true); return 0;
        }
        if (args.Length == 1 && args[0] == "--update")
        {
            string message = Check(root, true);
            MessageBox.Show(message, "DeepSeek Harness 便携版更新");
            if (File.Exists(Path.Combine(State(root), "pending.json")))
            {
                try { using (File.Open(Path.Combine(State(root), "running.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)) { } }
                catch (IOException) { return 0; }
                Handoff(root, false, true);
            }
            return 0;
        }
        throw new ArgumentException("已支持的选项：--update、--rollback");
    }
}
