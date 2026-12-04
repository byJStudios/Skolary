// Local Windows installer core. No school data, cloud access or account receipt.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

internal sealed class InstallerEntry {
    public string Name, Hash;
    public long Size;
}
internal sealed class InstallerDocuments {
    public string Terms, Privacy, TermsVersion, PrivacyVersion;
}
internal static class InstallerCore {
    internal const string AppExe = "schul_manager_2.exe";

    // Existing shortcuts can be replaced only if they belong to the exact
    // installation family, variant and an older or identical immutable release.
    internal static void VerifyShortcutTarget(string old, string root, string nextRelease, string variant) {
        Require(!String.IsNullOrEmpty(old) && Path.IsPathRooted(old), "Invalid shortcut target");
        string releases = Path.GetFullPath(Path.Combine(root, "releases"));
        string full = Path.GetFullPath(old);
        string directory = Path.GetDirectoryName(full);
        Require(Path.GetFileName(full) == AppExe &&
            String.Equals(Path.GetDirectoryName(directory), releases, StringComparison.OrdinalIgnoreCase),
            "Existing unrelated shortcut");
        const string pattern = @"^([0-9]+\.[0-9]+\.[0-9]+)-b([0-9]+)-(owner|tester)-[a-f0-9]{12}$";
        var prior = Regex.Match(Path.GetFileName(directory), pattern);
        var next = Regex.Match(nextRelease, pattern);
        long oldBuild, newBuild;
        Require(prior.Success && next.Success && prior.Groups[3].Value == variant &&
            next.Groups[3].Value == variant &&
            Int64.TryParse(prior.Groups[2].Value, out oldBuild) &&
            Int64.TryParse(next.Groups[2].Value, out newBuild), "Shortcut variant or version conflict");
        oldBuild = Int64.Parse(prior.Groups[2].Value, CultureInfo.InvariantCulture);
        newBuild = Int64.Parse(next.Groups[2].Value, CultureInfo.InvariantCulture);
        Require(new Version(prior.Groups[1].Value) <= new Version(next.Groups[1].Value) &&
            (oldBuild < newBuild || (oldBuild == newBuild && Path.GetFileName(directory) == nextRelease)),
            "Shortcut downgrade or conflicting release");
        NoLinks(full);
    }
    internal const string LegalPath = "data/flutter_assets/assets/legal/release_bundle.json";
    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    private const long MaxTotal = 512L * 1024 * 1024;
    internal static string Hash(Stream stream) {
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }
    internal static string Hash(byte[] bytes) { using (var s = new MemoryStream(bytes, false)) return Hash(s); }
    private static void Require(bool ok, string error) { if (!ok) throw new InvalidDataException(error); }
    internal static bool ValidName(string name) {
        if (String.IsNullOrEmpty(name) || name.Length > 220 || !Regex.IsMatch(name, @"^[A-Za-z0-9._/+@()-]+$")) return false;
        foreach (var part in name.Split('/')) {
            if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(".") ||
                Regex.IsMatch(part, @"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)", RegexOptions.IgnoreCase)) return false;
        }
        if (Regex.IsMatch(name, @"\.(db|sqlite|sqlite3|key|pem|pfx|p12|log|env|bak)$", RegexOptions.IgnoreCase)) return false;
        return name == AppExe || Regex.IsMatch(name, @"^[A-Za-z0-9_.-]+\.dll$") ||
               name == "data/app.so" || name == "data/icudtl.dat" || name.StartsWith("data/flutter_assets/", StringComparison.Ordinal);
    }
    internal static Dictionary<string, InstallerEntry> ReadManifest(byte[] bytes, string pin) {
        Require(bytes.Length <= 1024 * 1024 && Hash(bytes) == pin, "Manifest integrity");
        var result = new Dictionary<string, InstallerEntry>(StringComparer.OrdinalIgnoreCase);
        long total = 0;
        foreach (var line in Utf8.GetString(bytes).Split(new[]{'\n'}, StringSplitOptions.RemoveEmptyEntries)) {
            var fields = line.TrimEnd('\r').Split('\t');
            long size;
            Require(fields.Length == 3 && Regex.IsMatch(fields[0], "^[a-f0-9]{64}$") &&
                    long.TryParse(fields[1], NumberStyles.None, CultureInfo.InvariantCulture, out size), "Manifest syntax");
            size = long.Parse(fields[1], CultureInfo.InvariantCulture);
            Require(ValidName(fields[2]) && size >= 0 && size <= MaxTotal && !result.ContainsKey(fields[2]), "Unsafe or duplicate manifest entry");
            total += size;
            Require(total <= MaxTotal && result.Count < 4096, "Payload limit");
            result.Add(fields[2], new InstallerEntry { Name = fields[2], Hash = fields[0], Size = size });
        }
        Require(result.ContainsKey(AppExe) && result.ContainsKey(LegalPath) && result.ContainsKey("data/app.so") &&
                result.ContainsKey("data/icudtl.dat"), "Incomplete payload");
        return result;
    }
    internal static InstallerDocuments ReadLegal(byte[] bytes, string pin) {
        Require(bytes.Length > 0 && bytes.Length <= 1048576 && Hash(bytes) == pin, "Legal bundle integrity");
        var serializer = new JavaScriptSerializer { MaxJsonLength = 1048576, RecursionLimit = 12 };
        var bundle = serializer.DeserializeObject(Utf8.GetString(bytes)) as Dictionary<string, object>;
        Require(bundle != null && bundle.Count == 3 && bundle.ContainsKey("schema") && Object.Equals(bundle["schema"], 1), "Legal schema");
        var docs = new InstallerDocuments();
        foreach (string kind in new[]{"terms","privacy"}) {
            Require(bundle.ContainsKey(kind), "Missing legal document");
            var doc = bundle[kind] as Dictionary<string, object>;
            Require(doc != null && doc.Count == 4 && new[]{"version","language","text","sha256"}.All(doc.ContainsKey), "Legal fields");
            string version = doc["version"] as string, language = doc["language"] as string, body = doc["text"] as string;
            Require(version != null && Regex.IsMatch(version, @"^[A-Za-z0-9._-]{1,64}$") &&
                    language == "de" && !String.IsNullOrWhiteSpace(body) &&
                    Utf8.GetByteCount(body) <= 524288 && Hash(Utf8.GetBytes(body)) == doc["sha256"] as string, "Legal content integrity");
            if (kind == "terms") { docs.Terms = body; docs.TermsVersion = version; }
            else { docs.Privacy = body; docs.PrivacyVersion = version; }
        }
        return docs;
    }
    internal static void NoLinks(string path) {
        string current = Path.GetFullPath(path);
        while (!String.IsNullOrEmpty(current)) {
            if (Directory.Exists(current) || File.Exists(current))
                Require((File.GetAttributes(current) & FileAttributes.ReparsePoint) == 0, "Linked destination");
            string parent = Path.GetDirectoryName(current);
            if (String.IsNullOrEmpty(parent) || parent == current) break;
            current = parent;
        }
    }
    private static string Child(string root, string name) {
        Require(ValidName(name), "Unsafe path");
        string path = Path.GetFullPath(Path.Combine(root, name.Replace('/', Path.DirectorySeparatorChar)));
        Require(path.StartsWith(Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase), "Escaping path");
        return path;
    }
    internal static void VerifyDirectory(string root, Dictionary<string, InstallerEntry> manifest) {
        NoLinks(root);
        var remaining = new HashSet<string>(manifest.Keys, StringComparer.OrdinalIgnoreCase);
        var stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count != 0) {
            var folder = stack.Pop();
            foreach (var path in Directory.GetFileSystemEntries(folder)) {
                Require((File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0, "Linked payload");
                if (Directory.Exists(path)) { stack.Push(path); continue; }
                var rel = path.Substring(root.TrimEnd(Path.DirectorySeparatorChar).Length+1).Replace('\\','/');
                Require(remaining.Remove(rel), "Unexpected file");
                var item = manifest[rel];
                Require(rel == item.Name && new FileInfo(path).Length == item.Size, "File size or name");
                using (var stream = File.OpenRead(path)) Require(Hash(stream) == item.Hash, "File hash");
            }
        }
        Require(remaining.Count == 0, "Missing file");
    }
    internal static string Install(Stream archive, string archivePin, Dictionary<string, InstallerEntry> manifest,
        string root, string releaseId, bool terms, bool privacy, bool confirmed) {
        // Cancellation must precede all filesystem writes.
        if (!(terms && privacy && confirmed)) return null;
        Require(Regex.IsMatch(releaseId, @"^[0-9]+\.[0-9]+\.[0-9]+-b[0-9]+-(owner|tester)-[a-f0-9]{12}$"), "Release identity");
        Require(archive.CanSeek && archive.Length <= MaxTotal, "Archive size");
        archive.Position = 0; Require(Hash(archive) == archivePin, "Archive integrity"); archive.Position = 0;
        root = Path.GetFullPath(root);
        NoLinks(root);
        var releases = Path.Combine(root, "releases");
        NoLinks(releases);
        var target = Path.Combine(releases, releaseId);
        NoLinks(target);
        // Existing immutable installations are verified, never overwritten.
        if (Directory.Exists(target)) { VerifyDirectory(target, manifest); return target; }
        Require(!File.Exists(target), "Release path collision");
        Directory.CreateDirectory(releases);
        string staging = Path.Combine(releases, ".stage-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        bool moved = false;
        try {
            using (var zip = new ZipArchive(archive, ZipArchiveMode.Read, true)) {
                Require(zip.Entries.Count == manifest.Count, "Archive inventory");
                var remaining = new HashSet<string>(manifest.Keys, StringComparer.OrdinalIgnoreCase);
                foreach (var entry in zip.Entries) {
                    var name = entry.FullName;
                    Require(ValidName(name) && remaining.Remove(name), "Unexpected archive member");
                    var item = manifest[name];
                    Require(name == item.Name && entry.Length == item.Size, "Archive metadata");
                    var path = Child(staging, name);
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    using (var input = entry.Open())
                    using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        var buffer = new byte[65536]; long count = 0; int n;
                        while ((n = input.Read(buffer, 0, buffer.Length)) != 0) {
                            count += n; Require(count <= item.Size, "Expanded file limit"); output.Write(buffer, 0, n);
                        }
                        Require(count == item.Size, "Truncated file"); output.Flush(true);
                    }
                }
                Require(remaining.Count == 0, "Missing archive member");
            }
            VerifyDirectory(staging, manifest);
            NoLinks(releases);
            Directory.Move(staging, target);
            moved = true;
            return target;
        } finally {
            // Only our newly generated temporary directory may be removed.
            if (!moved && Directory.Exists(staging)) { NoLinks(staging); Directory.Delete(staging, true); }
        }
    }
}
