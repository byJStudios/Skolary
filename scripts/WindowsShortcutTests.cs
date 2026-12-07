// Real Windows shortcut operations in a temporary fixture tree.
// No synthetic executable files are executed.
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;

internal static class WindowsShortcutTests {
    private static int count;
    private static void Check(bool ok,string label) {
        if(!ok) throw new Exception("FAIL "+label);
        Console.WriteLine("PASS "+label); count++;
    }
    private static string Link(string path,string target=null) {
        object shell=null, link=null;
        try {
            var type=Type.GetTypeFromProgID("WScript.Shell");
            shell=Activator.CreateInstance(type);
            link=type.InvokeMember("CreateShortcut",BindingFlags.InvokeMethod,null,shell,new object[]{path});
            var lt=link.GetType();
            if(target!=null) {
                lt.InvokeMember("TargetPath",BindingFlags.SetProperty,null,link,new object[]{target});
                lt.InvokeMember("Save",BindingFlags.InvokeMethod,null,link,null);
            }
            return (string)lt.InvokeMember("TargetPath",BindingFlags.GetProperty,null,link,null);
        } finally {
            if(link!=null) Marshal.FinalReleaseComObject(link);
            if(shell!=null) Marshal.FinalReleaseComObject(shell);
        }
    }
    [STAThread]
    public static int Main() {
        string fixture=Path.Combine(Path.GetTempPath(),"SkolaryShortcutFixture_"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fixture);
        string root=Path.Combine(fixture,"install"), programs=Path.Combine(fixture,"programs");
        Directory.CreateDirectory(programs);
        const string oldRelease="0.8.2-b59-tester-123456abcdef";
        const string nextRelease="0.9.0-b60-tester-abcdef123456";
        string old=Path.Combine(root,"releases",oldRelease,InstallerCore.AppExe);
        string next=Path.Combine(root,"releases",nextRelease,InstallerCore.AppExe);
        string legacy=Path.Combine(programs,"Skolary (Pilot).lnk");
        string beta=Path.Combine(programs,"Skolary (Beta).lnk");
        string owner=Path.Combine(programs,"Skolary - Entwickler (Pilot).lnk");
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(old)); File.WriteAllText(old,"old fixture");
            Directory.CreateDirectory(Path.GetDirectoryName(next)); File.WriteAllText(next,"new fixture");
            Link(legacy,old); Link(owner,old);
            WindowsInstaller.WriteShortcut(next,root,programs,nextRelease,"tester");
            Check(!File.Exists(legacy)&&File.Exists(beta)&&Link(beta)==next,"legacy-only shortcut migrated");
            Check(Link(owner)==old&&File.ReadAllText(old)=="old fixture","owner shortcut and old release unchanged");
            Link(legacy,old);
            WindowsInstaller.WriteShortcut(next,root,programs,nextRelease,"tester");
            Check(!File.Exists(legacy)&&Link(beta)==next,"duplicate legacy shortcut consolidated");
            WindowsInstaller.WriteShortcut(next,root,programs,nextRelease,"tester");
            Check(Link(beta)==next,"identical setup is idempotent");
            string unrelated=Path.Combine(fixture,"unrelated.exe");
            File.WriteAllText(unrelated,"unrelated fixture");
            Link(legacy,unrelated);
            bool rejected=false;
            try { WindowsInstaller.WriteShortcut(next,root,programs,nextRelease,"tester"); }
            catch(InvalidDataException) { rejected=true; }
            Check(rejected&&Link(legacy)==unrelated&&Link(beta)==next,"unrelated legacy shortcut remains untouched");
            File.Delete(legacy);
            Link(beta,unrelated);
            rejected=false;
            try { WindowsInstaller.WriteShortcut(next,root,programs,nextRelease,"tester"); }
            catch(InvalidDataException) { rejected=true; }
            Check(rejected&&Link(beta)==unrelated&&!File.Exists(legacy),"unrelated beta shortcut remains untouched");
            // Stable uses the existing tester identity and migrates only validated shortcuts.
            Link(beta,next); Link(legacy,old);
            const string stableRelease="1.0.0-b80-tester-abcdef123456";
            string stableTarget=Path.Combine(root,"releases",stableRelease,InstallerCore.AppExe);
            string stable=Path.Combine(programs,"Skolary.lnk");
            Directory.CreateDirectory(Path.GetDirectoryName(stableTarget)); File.WriteAllText(stableTarget,"stable fixture");
            Link(stable,unrelated);
            rejected=false;
            try { WindowsInstaller.WriteShortcut(stableTarget,root,programs,stableRelease,"tester"); }
            catch(InvalidDataException) { rejected=true; }
            Check(rejected&&Link(stable)==unrelated&&Link(beta)==next&&Link(legacy)==old,"unrelated stable shortcut preserved");
            File.Delete(stable);
            WindowsInstaller.WriteShortcut(stableTarget,root,programs,stableRelease,"tester");
            Check(Link(stable)==stableTarget&&!File.Exists(beta)&&!File.Exists(legacy),"stable shortcut consolidates validated beta and pilot");
            Check(Link(owner)==old&&File.ReadAllText(old)=="old fixture","stable tester preserves owner and old binaries");
            WindowsInstaller.WriteShortcut(stableTarget,root,programs,stableRelease,"tester");
            Check(Link(stable)==stableTarget,"stable shortcut idempotent");
            bool restart;
            Check(WindowsInstaller.TryRestartRequest(new string[0],out restart)&&!restart,"manual install keeps normal completion");
            Check(WindowsInstaller.TryRestartRequest(new[]{"--restart-after-update"},out restart)&&restart,"OTA requests restart only");
            Check(!WindowsInstaller.TryRestartRequest(new[]{"/SILENT"},out restart)&&!restart,"silent argument rejected");
            Check(!WindowsInstaller.TryRestartRequest(new[]{"--restart-after-update","other"},out restart),"extra argument rejected");
            Check(WindowsInstaller.RestartTarget(Path.GetDirectoryName(stableTarget),root,stableRelease,"tester")==stableTarget,"exact installed restart target");
            rejected=false;
            try { WindowsInstaller.RestartTarget(Path.GetDirectoryName(next),root,stableRelease,"tester"); }
            catch(InvalidDataException) { rejected=true; }
            Check(rejected,"older release cannot restart as new");
            Check(WindowsInstaller.IsStableRelease("1.0.1-b81-tester-abcdef123456")&&!WindowsInstaller.IsStableRelease(nextRelease),"maintenance releases keep stable branding");
            Check(Directory.GetFiles(programs,".skolary-*").Length==0,"no temporary shortcuts remain");
            Console.WriteLine("WINDOWS_SHORTCUT_FIXTURES_OK | "+count+" checks");
            return 0;
        } finally { Directory.Delete(fixture,true); }
    }
}
