// Isolated installer fixture. Never points at a real application or profile.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

internal static class WindowsInstallerTests {
    private static int count=0;
    private static void Assert(bool condition,string label) { if(!condition) throw new Exception("FAIL "+label); count++; Console.WriteLine("PASS "+label); }
    private static void Reject(Action action,string label) { bool rejected=false;try{action();}catch(InvalidDataException){rejected=true;}Assert(rejected,label); }
    private static byte[] Bytes(string value){return new UTF8Encoding(false).GetBytes(value);}
    private static byte[] Legal(string terms, string privacy) {
        var doc = new JavaScriptSerializer().Serialize(new { schema=1,
            terms=new {version="fixture-1",language="de",text=terms,sha256=InstallerCore.Hash(Bytes(terms))},
            privacy=new {version="fixture-2",language="de",text=privacy,sha256=InstallerCore.Hash(Bytes(privacy))}
        });
        return Bytes(doc);
    }
    private static byte[] Manifest(Dictionary<string,byte[]> files) {
        return Bytes(String.Join("\n",files.Select(f=>InstallerCore.Hash(f.Value)+"\t"+f.Value.Length+"\t"+f.Key)));
    }
    private static byte[] Zip(Dictionary<string,byte[]> files) {
        using(var stream=new MemoryStream()) {
            using(var zip=new ZipArchive(stream,ZipArchiveMode.Create,true)) {
                foreach(var f in files) { using(var entry=zip.CreateEntry(f.Key).Open()){entry.Write(f.Value,0,f.Value.Length);} }
            }
            return stream.ToArray();
        }
    }
    private static string Install(byte[] zip,Dictionary<string,InstallerEntry> manifest,string root,string release,bool t=true,bool p=true,bool c=true) {
        using(var stream=new MemoryStream(zip,false))return InstallerCore.Install(stream,InstallerCore.Hash(zip),manifest,root,release,t,p,c);
    }
    public static int Main() {
        string fixture=Path.Combine(Path.GetTempPath(),"SkolarySetupFixture_"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fixture);
        string root=Path.Combine(fixture,"programs");
        const string release="0.8.2-b45-owner-123456abcdef";
        try {
            var legal=Legal("Fixture terms","Fixture privacy");
            var docs=InstallerCore.ReadLegal(legal,InstallerCore.Hash(legal));
            Assert(docs.Terms=="Fixture terms"&&docs.Privacy=="Fixture privacy","exact legal texts");
            Reject(()=>InstallerCore.ReadLegal(legal,new string('0',64)),"legal pin mismatch");
            var changed=Bytes(Encoding.UTF8.GetString(legal).Replace("Fixture terms","Changed terms"));
            Reject(()=>InstallerCore.ReadLegal(changed,InstallerCore.Hash(changed)),"legal document hash mismatch");
            var files=new Dictionary<string,byte[]> {
                {InstallerCore.AppExe,Bytes("fixture exe")},{InstallerCore.LegalPath,legal},
                {"data/app.so",Bytes("synthetic aot")},{"data/icudtl.dat",Bytes("synthetic icu")},
                {"flutter_windows.dll",Bytes("synthetic runtime")}
            };
            var bytes=Manifest(files);
            var manifest=InstallerCore.ReadManifest(bytes,InstallerCore.Hash(bytes));
            var zip=Zip(files);
            Assert(manifest.Count==5,"complete manifest");
            Reject(()=>InstallerCore.ReadManifest(bytes,new string('0',64)),"manifest hash mismatch");
            foreach(string name in new[]{"../bad.dll","data/flutter_assets/../escape.dll","C:/root.dll","data/flutter_assets/a:stream","data/flutter_assets/CON.txt","data/flutter_assets/data.sqlite","data/flutter_assets/trailing.","data/flutter_assets//double"}) {
                Assert(!InstallerCore.ValidName(name),"unsafe path rejected: "+name);
            }
            var dup=Bytes(Encoding.UTF8.GetString(bytes)+"\n"+InstallerCore.Hash(files["flutter_windows.dll"])+"\t"+files["flutter_windows.dll"].Length+"\tFLUTTER_WINDOWS.dll");
            Reject(()=>InstallerCore.ReadManifest(dup,InstallerCore.Hash(dup)),"case collision rejected");
            foreach(bool t in new[]{false,true})foreach(bool p in new[]{false,true})foreach(bool c in new[]{false,true}) {
                if(t&&p&&c)continue;
                Assert(Install(zip,manifest,root,release,t,p,c)==null&&!Directory.Exists(root),"cancel before writes "+t+"/"+p+"/"+c);
            }
            var sentinel=Path.Combine(fixture,"unrelated-school-data.fixture"); File.WriteAllText(sentinel,"unchanged");
            using(var stream=new MemoryStream(zip,false))Reject(()=>InstallerCore.Install(stream,new string('0',64),manifest,root,release,true,true,true),"archive hash mismatch");
            Assert(!Directory.Exists(root),"invalid archive before writes");
            var target=Install(zip,manifest,root,release);
            Assert(Directory.Exists(target)&&File.ReadAllText(Path.Combine(target,InstallerCore.AppExe))=="fixture exe","verified atomic install");
            Assert(Install(zip,manifest,root,release)==target,"identical install idempotent");
            File.WriteAllText(Path.Combine(target,InstallerCore.AppExe),"existing modified release");
            Reject(()=>Install(zip,manifest,root,release),"modified prior install rejected");
            Assert(File.ReadAllText(Path.Combine(target,InstallerCore.AppExe))=="existing modified release","no overwrite");
            var update="0.8.2-b46-owner-abcdef123456";
            var target2=Install(zip,manifest,root,update);
            Assert(target2!=target&&Directory.Exists(target)&&Directory.Exists(target2),"side by side update preserves old release");
            var extra=new Dictionary<string,byte[]>(files);extra.Add("data/flutter_assets/extra.txt",Bytes("bad"));
            Reject(()=>Install(Zip(extra),manifest,root,"0.8.2-b47-owner-111111111111"),"unexpected ZIP member");
            var corrupt=new Dictionary<string,byte[]>(files);corrupt[InstallerCore.AppExe]=Bytes("corrupt exe");
            Reject(()=>Install(Zip(corrupt),manifest,root,"0.8.2-b48-owner-222222222222"),"corrupt extracted file");
            var traversal=new Dictionary<string,byte[]>(files);traversal.Remove("flutter_windows.dll");traversal.Add("../escape.dll",Bytes("synthetic runtime"));
            Reject(()=>Install(Zip(traversal),manifest,root,"0.8.2-b49-owner-333333333333"),"ZIP traversal rejected");
            Assert(!Directory.GetDirectories(Path.Combine(root,"releases"),".stage-*").Any(),"failed stages cleaned");
            Assert(!File.Exists(Path.Combine(root,"escape.dll"))&&File.ReadAllText(sentinel)=="unchanged","unrelated data unchanged");
            const string next = "0.9.0-b60-tester-abcdef123456";
            string releases = Path.Combine(root,"releases");
            Func<string,string> oldPath = id => Path.Combine(releases,id,InstallerCore.AppExe);
            InstallerCore.VerifyShortcutTarget(oldPath("0.8.2-b59-tester-123456abcdef"),root,next,"tester");
            Assert(true,"prior tester shortcut accepted for beta migration");
            InstallerCore.VerifyShortcutTarget(oldPath(next),root,next,"tester");
            Assert(true,"identical release shortcut idempotent");
            Reject(()=>InstallerCore.VerifyShortcutTarget(oldPath("0.8.2-b59-owner-123456abcdef"),root,next,"tester"),"owner shortcut preserved");
            Reject(()=>InstallerCore.VerifyShortcutTarget(oldPath("0.9.1-b61-tester-123456abcdef"),root,next,"tester"),"newer shortcut preserved");
            Reject(()=>InstallerCore.VerifyShortcutTarget(oldPath("0.8.2-b61-tester-123456abcdef"),root,next,"tester"),"higher build with older version rejected");
            Reject(()=>InstallerCore.VerifyShortcutTarget(oldPath("0.9.0-b60-tester-111111111111"),root,next,"tester"),"conflicting same-build shortcut preserved");
            Reject(()=>InstallerCore.VerifyShortcutTarget(Path.Combine(releases,"nested","0.8.2-b59-tester-123456abcdef",InstallerCore.AppExe),root,next,"tester"),"nested lookalike path rejected");
            Reject(()=>InstallerCore.VerifyShortcutTarget(Path.Combine(fixture,"unrelated",InstallerCore.AppExe),root,next,"tester"),"unrelated shortcut preserved");
            Console.WriteLine("WINDOWS_SETUP_FIXTURES_OK | "+count+" checks");
            return 0;
        } finally {Directory.Delete(fixture,true);}
    }
}
