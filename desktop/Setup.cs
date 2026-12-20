using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
[assembly: AssemblyTitle("Lumen Mail Setup")]
[assembly: AssemblyVersion("1.2.1.0")]
[assembly: AssemblyProduct("Lumen Mail")]

static class Setup {
    [STAThread]
    static int Main(string[] args) {
        bool check = Array.IndexOf(args,"--check-setup") >= 0;
        string parent=check ? Path.GetTempPath() : Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Lumen Mail");
        string folder=Path.Combine(parent,check ? "LumenCheck-"+Guid.NewGuid().ToString("N") : "1.2.1");
        string exe=Path.Combine(folder,"Lumen Mail.exe");
        try {
            if (!check && MessageBox.Show("Install Lumen Mail 1.2.1 for your Windows account?\n\n"+folder+
                "\n\nSetup adds a Start menu shortcut. Existing mail and settings are kept.",
                "Lumen Mail",MessageBoxButtons.OKCancel,MessageBoxIcon.Information)!=DialogResult.OK) return 0;
            Directory.CreateDirectory(folder);
            using(var data=Assembly.GetExecutingAssembly().GetManifestResourceStream("Payload.zip"))
            using(var zip=new ZipArchive(data,ZipArchiveMode.Read)){
                foreach(var item in zip.Entries) {
                    string filename=Path.GetFullPath(Path.Combine(folder,item.FullName));
                    if (!filename.StartsWith(folder+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
                        throw new IOException("Invalid installation path.");
                    Directory.CreateDirectory(Path.GetDirectoryName(filename));
                    using(var source=item.Open())
                    using(var dest=File.Create(filename)) source.CopyTo(dest);
                }
            }
            if (check) {
                using(var proc=Process.Start(exe,"--check-setup")) {
                    if (!proc.WaitForExit(50000)) return 3;
                    return proc.ExitCode;
                }
            }
            try {
                dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
                dynamic shortcut=shell.CreateShortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs),"Lumen Mail.lnk"));
                shortcut.TargetPath=exe;
                shortcut.WorkingDirectory=folder;
                shortcut.IconLocation=exe+",0";
                shortcut.Save();
            } catch {
                MessageBox.Show("Installed. The Start menu shortcut could not be created. Open "+exe);
            }
            Process.Start(exe);
            return 0;
        } catch (Exception error) {
            if(!check)MessageBox.Show("Please close any open Lumen Mail window and retry setup.\n\n"+error.Message,"Lumen Mail",MessageBoxButtons.OK,MessageBoxIcon.Error);
            return 1;
        } finally {
            if (check && Directory.Exists(folder)) {
                try { Directory.Delete(folder,true); } catch(IOException) {}
            }
        }
    }
}
