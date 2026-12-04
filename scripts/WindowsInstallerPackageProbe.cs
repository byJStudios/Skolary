// Read the managed assembly's embedded data only; never execute Setup.Main.
using System;
using System.IO;
using System.Reflection;
using System.Linq;
internal static class WindowsInstallerPackageProbe {
    private static byte[] Resource(Assembly assembly,string name) {
        using(var s=assembly.GetManifestResourceStream(name)) {
            if(s==null)throw new Exception("Missing resource");
            using(var m=new MemoryStream()){s.CopyTo(m);return m.ToArray();}
        }
    }
    public static int Main(string[] args) {
        if(args.Length!=1)return 2;
        var a=Assembly.ReflectionOnlyLoadFrom(Path.GetFullPath(args[0]));
        var pins=a.GetType("SetupPins",true);
        Func<string,string> get=field=>(string)pins.GetField(field,BindingFlags.Static|BindingFlags.NonPublic).GetRawConstantValue();
        var manifest=InstallerCore.ReadManifest(Resource(a,"SkolaryManifest"),get("Manifest"));
        var docs=InstallerCore.ReadLegal(Resource(a,"SkolaryLegal"),get("Legal"));
        if(manifest[InstallerCore.LegalPath].Hash!=get("Legal"))throw new Exception("Legal pin mismatch");
        var fixture=Path.Combine(Path.GetTempPath(),"SkolarySetupPayload_"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fixture);
        try {
            var root=Path.Combine(fixture,"isolated-programs");
            using(var payload=a.GetManifestResourceStream("SkolaryPayload")){
                if(InstallerCore.Install(payload,get("Archive"),manifest,root,get("ReleaseId"),false,true,true)!=null||Directory.Exists(root))throw new Exception("Cancel wrote files");
                var target=InstallerCore.Install(payload,get("Archive"),manifest,root,get("ReleaseId"),true,true,true);
                InstallerCore.VerifyDirectory(target,manifest);
                if(InstallerCore.Install(payload,get("Archive"),manifest,root,get("ReleaseId"),true,true,true)!=target)throw new Exception("Reopen failed");
                Console.WriteLine("EXACT_SETUP_PAYLOAD_OK | "+get("Variant")+" | "+manifest.Count+" files | terms "+docs.TermsVersion+" | privacy "+docs.PrivacyVersion+" | synthetic root only");
            }
            return 0;
        }finally{Directory.Delete(fixture,true);}
    }
}
