// Windows: run tests/update.ps1. All test files live under a fresh temporary directory.
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Web.Script.Serialization;
using U = PortableUpdate;

class UpdateTests
{
    static readonly string[] Files = { "node.exe", "package.json", "package-lock.json", "LICENSE",
        "README.md", "使用说明.txt", "THIRD_PARTY_NOTICES.md", "portable.json", "启动 DeepSeek Harness.exe" };
    static void Check(bool ok, string why) { if (!ok) throw new Exception(why); }
    static void Reject(Action code)
    {
        try { code(); } catch (InvalidDataException) { return; }
        throw new Exception("Invalid update accepted");
    }
    static string Hash(string path)
    {
        using (var sha = SHA256.Create()) using (var file = File.OpenRead(path))
            return BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "").ToLowerInvariant();
    }
    static void Fixture(string root, string version)
    {
        string lib = Path.Combine(root, "node_modules/@deepseek-ai/dsh/lib");
        Directory.CreateDirectory(lib);
        foreach (string name in Files) File.WriteAllText(Path.Combine(root, name), "fixture");
        File.WriteAllText(Path.Combine(lib, "bin.js"), version);
        File.WriteAllText(Path.Combine(root, "portable.json"), new JavaScriptSerializer().Serialize(new U.Bundle { edition="Full", version=version }));
        File.Copy(typeof(UpdateTests).Assembly.Location, Path.Combine(root, Files[8]), true);
    }
    static void Main(string[] args)
    {
        if (args.Length > 0 && args[0] == "--skip-update") { File.WriteAllText("restarted", "yes"); return; }
        if (args.Length > 0 && args[0] == "--install") { U.Command(AppDomain.CurrentDomain.BaseDirectory, args); return; }
        if (args.Length > 0 && args[0] == "--simulate") { Check(U.Handoff(AppDomain.CurrentDomain.BaseDirectory, false, false), "handoff"); return; }
        if (args.Length > 0 && args[0] == "--restore") { U.Command(AppDomain.CurrentDomain.BaseDirectory, args); return; }
        if (args.Length > 0 && args[0] == "--undo") { U.Handoff(AppDomain.CurrentDomain.BaseDirectory, true, true); return; }
        string root = "old", next = "new", patch = "delta.zip", full = "full.zip";
        Fixture(root, "1.0.0"); Fixture(next, "1.1.0");
        byte[] noise = new byte[1024*256]; new Random(37).NextBytes(noise);
        foreach (string dir in new string[] {root, next}) File.WriteAllBytes(Path.Combine(dir, "node.exe"), noise);
        Directory.CreateDirectory("old/data"); File.WriteAllText("old/data/value", "keep");
        File.WriteAllText("old/port.txt", "3181"); File.WriteAllText("old/node_modules/obsolete", "old");
        File.WriteAllText("new/node_modules/added", "new");
        PortablePack.Zip(full, next, Files, ""); PortablePack.Zip(patch, next, Files, root);
        var current = new U.Bundle { edition="Full", version="1.0.0" };
        var all = new U.Asset { name="DeepSeek-Harness-Portable-1.1.0-Full.zip", size=new FileInfo(full).Length, digest="sha256:" + Hash(full) };
        var diff = new U.Asset { name="DeepSeek-Harness-Portable-1.1.0-Full-from-1.0.0.zip", size=new FileInfo(patch).Length, digest="sha256:" + Hash(patch) };
        var release = new U.Release { tag_name="v1.1.0", assets=new U.Asset[] { diff, all, new U.Asset { name="DeepSeek-Harness-Portable-2.0.0-Other.zip" } } };
        bool delta; string target;
        Check(U.Select(release, current, false, out target, out delta) == diff && delta, "patch choice");
        Check(U.Select(release, current, true, out target, out delta) == all && !delta, "full fallback");
        current.edition="Other"; Check(U.Select(release,current,false,out target,out delta)==null, "foreign package");
        current.edition="Full";
        release.prerelease=true; Check(U.Select(release,current,false,out target,out delta)==null, "prerelease"); release.prerelease=false;
        current.version="1.1.0"; Check(U.Select(release,current,false,out target,out delta)==null, "same version");
        var pending = new U.Pending { version="1.1.0", from="1.0.0", delta=true, sha=Hash(patch) };
        Reject(delegate { U.Prepare(root,"invalid",full,pending); });
        using (var bad=ZipFile.Open("bad.zip", ZipArchiveMode.Create)) bad.CreateEntry("node_modules/../data/stolen");
        pending.sha=Hash("bad.zip"); Reject(delegate { U.Prepare(root,"invalid", "bad.zip",pending); });
        pending.sha=Hash(patch); File.WriteAllText("old/node.exe", "corrupt");
        Reject(delegate { U.Prepare(root,"corrupt",patch,pending); });
        File.WriteAllBytes("old/node.exe",noise);
        pending.sha=Hash(full); pending.delta=false; U.Prepare(root, "prepared",full,pending);
        using (File.Open("old/LICENSE",FileMode.Open,FileAccess.Read,FileShare.None))
        {
            bool failed=false; try { U.Swap(root,"prepared","restore"); } catch(IOException) { failed=true; }
            Check(failed && File.Exists("old/node_modules/obsolete") && Hash("old/node.exe")==Hash("new/node.exe"),"failed swap not rolled back");
        }
        Console.WriteLine("PASS: select, full, SHA mismatch, unsafe paths, changed baseline, locked-file rollback");
        diff.digest = "sha256:" + new string('f',64);
        Reject(delegate { U.Queue(root, release, delegate(string url) { return File.OpenRead(patch); }); });
        Check(!File.Exists("old/.portable-update/pending.json"), "unverified payload queued");
        release.tag_name=null;
        U.Queue(root, release, delegate(string url) { Check(url.EndsWith("/latest/download/"+all.name),"full retry"); return File.OpenRead(full); });
        File.Delete("old/.portable-update/pending.json"); File.Delete("old/.portable-update/pending.zip");
        File.Delete("old/.portable-update/force-full");
        diff.digest = "sha256:" + Hash(patch);
        U.Queue(root, release, delegate(string url) { Check(url.EndsWith(diff.name), "unexpected URL"); return File.OpenRead(patch); });
        Launch("--simulate");
        Check(!File.Exists("old/node_modules/obsolete") && File.Exists("old/node_modules/added"), "patch add/remove");
        foreach(string file in Files) Check(Hash(Path.Combine(root,file))==Hash(Path.Combine(next,file)), "file mismatch: "+file);
        Launch("--undo");
        Check(File.Exists("old/node_modules/obsolete") && File.Exists("old/disable-auto-update.txt"), "undo");
        Check(File.ReadAllText("old/data/value")=="keep" && File.ReadAllText("old/port.txt")=="3181", "private files");
        Console.WriteLine("PASS: real EXE handoff, patch, restart, rollback and data retention; fixture ZIP {0} -> {1} bytes",all.size,diff.size);
    }
    static void Launch(string arg)
    {
        string root=Path.GetFullPath("old"); File.Delete("old/restarted");
        using (var p=Process.Start(new ProcessStartInfo(Path.Combine(root, Files[8]),arg) { UseShellExecute=false, WorkingDirectory=root }))
            Check(p.WaitForExit(15000) && p.ExitCode==0, "handoff failed");
        var watch=Stopwatch.StartNew();
        while(!File.Exists("old/restarted") && watch.ElapsedMilliseconds<20000) System.Threading.Thread.Sleep(100);
        Check(File.Exists("old/restarted"),"restart timeout");
    }
}
