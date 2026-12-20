using System;
using System.IO;
using System.Text;
using System.Net;
using System.Drawing;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using System.Collections.Generic;
using System.Reflection;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
[assembly: AssemblyTitle("Buddha Mail")]
[assembly: AssemblyVersion("1.3.0.0")]
[assembly: AssemblyProduct("Buddha Mail")]
[assembly: AssemblyDescription("Inbox zero. Inner peace.")]

sealed class BuddhaMail : Form {
    readonly bool check;
    readonly WebView2 browser = new WebView2 { Dock = DockStyle.Fill };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
    readonly SemaphoreSlim queue = new SemaphoreSlim(1, 1);
    readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    readonly Uri home;
    Process worker;
    int writes;
    bool pending;

    [STAThread]
    static int Main(string[] args) {
        var check = Array.IndexOf(args, "--check-setup") >= 0;
        bool first;
        // Keep the original lock so both releases cannot write the same profile concurrently.
        using (var mutex = new Mutex(true, "Local\\LumenMail." + (check ? "Test" : "Desktop"), out first)) {
            if (!first) {
                if (!check) MessageBox.Show("Buddha Mail is already open.");
                return 2;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Environment.ExitCode = check ? 1 : 0;
            Application.Run(new BuddhaMail(check));
            return Environment.ExitCode;
        }
    }

    BuddhaMail(bool verify) {
        check = verify;
        Text = "Buddha Mail";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        Size = new Size(1280,820);
        MinimumSize = new Size(900,600);
        StartPosition = FormStartPosition.CenterScreen;
        home = new Uri(Path.Combine(root, "ui", "index.html"));
        Controls.Add(browser);
        Shown += async (s,e) => await Start();
        FormClosing += (s,e) => {
            if (pending || writes != 0) {
                e.Cancel = true;
                browser.CoreWebView2?.ExecuteScriptAsync("window.flushMoves?.();toast('Finishing changes. Please close again when saved.')");
            }
        };
        FormClosed += (s,e) => {
            if (worker != null) {
                try { worker.StandardInput.Close(); } catch {}
                worker.Dispose();
            }
        };
    }

    async Task Start() {
        try {
            if (check) {
                var timer = new System.Windows.Forms.Timer { Interval = 35000 };
                timer.Tick += (s,e) => { timer.Stop(); Close(); };
                timer.Start();
            }
            string cache = check ? Path.Combine(root, "TestWebView") :
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Buddha Mail", "WebView");
            var env = await CoreWebView2Environment.CreateAsync(null,cache);
            await browser.EnsureCoreWebView2Async(env);
            var view = browser.CoreWebView2;
            view.Settings.AreDevToolsEnabled = false;
            view.Settings.AreDefaultContextMenusEnabled = false;
            view.Settings.AreHostObjectsAllowed = false;
            view.Settings.IsPasswordAutosaveEnabled = false;
            view.Settings.IsGeneralAutofillEnabled = false;
            view.Settings.IsWebMessageEnabled = true;
            view.Settings.AreBrowserAcceleratorKeysEnabled = false;
            view.PermissionRequested += (s,e) => e.State = CoreWebView2PermissionState.Deny;
            view.NavigationStarting += (s,e) => e.Cancel = !IsHome(e.Uri);
            view.NewWindowRequested += (s,e) => e.Handled = true;
            view.DownloadStarting += (s,e) => e.Cancel = true;
            view.WebMessageReceived += Receive;
            var start = new ProcessStartInfo {
                FileName = Path.Combine(root,"runtime","python.exe"),
                Arguments = "-I -B -u -X utf8 windows_bridge.py" + (check ? " --check-setup" : ""),
                WorkingDirectory = Path.Combine(root,"runtime"),
                RedirectStandardInput = true, RedirectStandardOutput = true,
                StandardOutputEncoding = new UTF8Encoding(false), UseShellExecute = false, CreateNoWindow = true
            };
            worker = Process.Start(start);
            if (check) {
                Environment.ExitCode=10;
                view.NavigationCompleted += (s,e) => {
                    if (Environment.ExitCode == 10) Environment.ExitCode = e.IsSuccess ? 11 : 19;
                };
            }
            view.Navigate(home.AbsoluteUri);
        } catch(Exception ex) {
            if (!check) MessageBox.Show(this,"Buddha Mail could not start. Check Microsoft Edge WebView2 Runtime and the app installation.\n\n"+ex.Message,Text);
            Environment.ExitCode=1; Close();
        }
    }

    bool IsHome(string path) {
        Uri uri;
        return Uri.TryCreate(path,UriKind.Absolute,out uri) && uri.IsFile && !uri.IsUnc &&
            String.Equals(uri.LocalPath,home.LocalPath,StringComparison.OrdinalIgnoreCase) &&
            uri.Query.Length == 0 && uri.Fragment.Length == 0;
    }

    async void Receive(object sender,CoreWebView2WebMessageReceivedEventArgs args) {
        if (check) Environment.ExitCode=12;
        if (!IsHome(args.Source)) return;
        if (check) Environment.ExitCode=13;
        Dictionary<string,object> request;
        int id;
        string op;
        try {
            var envelope = json.Deserialize<Dictionary<string,object>>(args.TryGetWebMessageAsString());
            id = Convert.ToInt32(envelope["id"]);
            request = (Dictionary<string,object>)envelope["request"];
            op = (string)request["action"];
        } catch { return; }
        if (op=="checkReady") {
            if (check) { Environment.ExitCode=0; Close(); }
            return;
        }
        if (check) Environment.ExitCode=14;
        if (op=="pending") pending = (bool)request["active"];
        bool changes = op=="tryUsername" || op=="save" || op=="send" || op=="batch" || op=="connect" || op=="disconnect" || op=="move" || op=="read" || op=="star";
        if (changes) writes++;
        await queue.WaitAsync();
        try {
            if (IsDisposed) return;
            if (worker.HasExited) throw new IOException();
            // Serialize the request without allowing process arguments or URLs to carry credentials.
            string line = json.Serialize(request);
            byte[] input = Encoding.UTF8.GetBytes(line + "\n");
            await worker.StandardInput.BaseStream.WriteAsync(input,0,input.Length);
            await worker.StandardInput.BaseStream.FlushAsync();
            if (check) Environment.ExitCode=15;
            while (true) {
                var replyLine = await worker.StandardOutput.ReadLineAsync();
                if (IsDisposed) return;
                if (replyLine==null) throw new EndOfStreamException();
                var packet=json.Deserialize<Dictionary<string,object>>(replyLine);
                if (!packet.ContainsKey("native")) {
                    if (check) Environment.ExitCode=packet.ContainsKey("error") ? 17 : 16;
                    packet["id"]=id;
                    if (IsHome(browser.CoreWebView2.Source)) browser.CoreWebView2.PostWebMessageAsJson(json.Serialize(packet));
                    break;
                }
                string answer;
                try { answer = json.Serialize(new { value = Native(packet) }); }
                catch (Exception ex) { answer = json.Serialize(new { error = ex.Message }); }
                var bytes=Encoding.UTF8.GetBytes(answer+"\n");
                await worker.StandardInput.BaseStream.WriteAsync(bytes,0,bytes.Length);
                await worker.StandardInput.BaseStream.FlushAsync();
            }
        } catch {
            if (check) Environment.ExitCode=18;
            if (!IsDisposed) browser.CoreWebView2.PostWebMessageAsJson(json.Serialize(
                new { id=id, error="Mail worker unavailable. Reopen Buddha Mail and check the mailbox before retrying." }));
        } finally {
            if (changes) writes--;
            queue.Release();
        }
    }

    object Native(Dictionary<string,object> p) {
        switch ((string)p["native"]) {
            case "confirm":
                return MessageBox.Show(this,(string)p["detail"],(string)p["title"],
                    MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)==DialogResult.Yes;
            case "link":
                Uri u=new Uri((string)p["url"]);
                if (u.Scheme!="https" && u.Scheme!="http") return false;
                Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute=true });
                return true;
            case "pick":
                using (var dialog = new OpenFileDialog { Multiselect=true,Title="Attach files" }) {
                    return dialog.ShowDialog(this)==DialogResult.OK ? dialog.FileNames : new string[0];
                }
            case "save":
                var name=Path.GetFileName((string)p["filename"]);
                foreach(var c in Path.GetInvalidFileNameChars()) name=name.Replace(c,'_');
                using (var dialog = new SaveFileDialog { FileName=name,OverwritePrompt=true,Title="Save attachment" }) {
                    if (dialog.ShowDialog(this)!=DialogResult.OK) return false;
                    File.WriteAllBytes(dialog.FileName,Convert.FromBase64String((string)p["data"]));
                    return true;
                }
            default: throw new InvalidOperationException("Unsupported desktop request.");
        }
    }
}
