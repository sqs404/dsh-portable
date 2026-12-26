using System;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;

// Build-time only. Walk the fresh npm staging tree, never a user profile.
public static class PortablePack
{
    static bool DirectoryEntry(string path)
    {
        FileAttributes a = File.GetAttributes(path);
        if ((a & FileAttributes.ReparsePoint) != 0) throw new IOException("Unexpected link: " + path);
        return (a & FileAttributes.Directory) != 0;
    }

    static string Hash(string path)
    {
        using (var sha = SHA256.Create())
        using (var stream = File.OpenRead(path))
            return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }

    // A patch contains changed files and a hash list of every file to reuse.
    // Removed files never enter the new tree. No data from the old directory is archived.
    public static void Zip(string output, string stage, string[] files, string previous)
    {
        using (var zip = ZipFile.Open(output, ZipArchiveMode.Create))
        {
            var reuse = new StringBuilder();
            foreach (string file in files) Add(zip, stage, file, previous, reuse);
            Add(zip, stage, "node_modules", previous, reuse);
            if (!String.IsNullOrEmpty(previous))
            {
                using (var text = new StreamWriter(zip.CreateEntry("reuse.sha256").Open(), new UTF8Encoding(false)))
                    text.Write(reuse.ToString());
            }
        }
    }

    static void Add(ZipArchive zip, string root, string name, string previous, StringBuilder reuse)
    {
        string path = Path.Combine(root, name);
        if (DirectoryEntry(path))
        {
            foreach (string entry in Directory.EnumerateFileSystemEntries(path))
                Add(zip, root, name + "/" + Path.GetFileName(entry), previous, reuse);
            return;
        }
        if (!String.IsNullOrEmpty(previous))
        {
            string old = Path.Combine(previous, name);
            if (File.Exists(old) && new FileInfo(old).Length == new FileInfo(path).Length)
            {
                string hash = Hash(path);
                if (Hash(old) == hash) { reuse.AppendLine(hash + "  " + name); return; }
            }
        }
        zip.CreateEntryFromFile(path, name);
    }
}
