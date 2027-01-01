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
[assembly: AssemblyVersion("1.5.9.0")]
[assembly: AssemblyProduct("Buddha Mail")]
[assembly: AssemblyDescription("Inbox zero. Inner peace.")]

sealed class BuddhaMail : Form {
    const string RuntimeDownload = "https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section";
    readonly bool check;
    readonly WebView2 browser = new WebView2 { Dock = DockStyle.Fill };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
    readonly SemaphoreSlim queue = new SemaphoreSlim(1, 1);
    readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    readonly Uri home;
    Process worker, senderWorker;
    int writes, authChanges;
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
        var workArea = Screen.FromPoint(Cursor.Position).WorkingArea;
        Size = new Size(Math.Min(1280,workArea.Width),Math.Min(820,workArea.Height));
        MinimumSize = new Size(Math.Min(900,workArea.Width),Math.Min(600,workArea.Height));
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
            StopSenderWorker();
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
            if (!File.Exists(home.LocalPath)) throw new FileNotFoundException("The Buddha Mail interface is missing. Reinstall Buddha Mail from the original installer.");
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
            worker = StartWorker("windows_bridge.py" + (check ? " --check-setup" : ""));
            if (check) Environment.ExitCode=10;
            view.NavigationCompleted += (s,e) => {
                if (check && Environment.ExitCode == 10) Environment.ExitCode = e.IsSuccess ? 11 : 19;
                if (!check && !e.IsSuccess && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled) {
                    StartupError("The mailbox interface could not load. Reinstall Buddha Mail from the original installer.\n\n" + e.WebErrorStatus);
                    Close();
                }
            };
            view.Navigate(home.AbsoluteUri);
        } catch (WebView2RuntimeNotFoundException) {
            Environment.ExitCode=1;
            if (!check) OfferRuntimeInstall();
            Close();
        } catch(Exception ex) {
            StartupError("Buddha Mail could not start.\n\n" + ex.Message);
            Close();
        }
    }

    void StartupError(string message) {
        Environment.ExitCode=1;
        if (!check) MessageBox.Show(this,message,Text,MessageBoxButtons.OK,MessageBoxIcon.Error);
    }

    void OfferRuntimeInstall() {
        using (var help = new Form {
            Text = "Install Microsoft Edge WebView2 Runtime", StartPosition = FormStartPosition.CenterParent,
            AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, AutoScaleMode = AutoScaleMode.Font,
            FormBorderStyle = FormBorderStyle.FixedDialog, ShowInTaskbar = false, MinimizeBox = false, MaximizeBox = false
        }) {
            var layout = new FlowLayoutPanel {
                AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, FlowDirection = FlowDirection.TopDown,
                WrapContents = false, Padding = new Padding(18), Dock = DockStyle.Fill
            };
            layout.Controls.Add(new Label {
                Text = "Buddha Mail needs the Microsoft Edge WebView2 Evergreen Runtime. Open Microsoft’s download page, run the Evergreen Bootstrapper, then open Buddha Mail again from Start.",
                AutoSize = true, MaximumSize = new Size(410,0), Margin = new Padding(3,3,3,12)
            });
            var buttons = new FlowLayoutPanel { AutoSize = true };
            var open = new Button { Text = "Open Microsoft download", AutoSize = true };
            var close = new Button { Text = "Close", AutoSize = true, DialogResult = DialogResult.Cancel };
            open.Click += (s,e) => {
                try {
                    Process.Start(new ProcessStartInfo(RuntimeDownload) { UseShellExecute = true });
                    help.Close();
                } catch {
                    MessageBox.Show(help,"Open this address in your browser:\n\n" + RuntimeDownload,help.Text,
                        MessageBoxButtons.OK,MessageBoxIcon.Information);
                }
            };
            buttons.Controls.Add(open);
            buttons.Controls.Add(close);
            layout.Controls.Add(buttons);
            help.Controls.Add(layout);
            help.AcceptButton = open;
            help.CancelButton = close;
            help.ShowDialog(this);
        }
    }

    Process StartWorker(string command) {
        var start = new ProcessStartInfo {
            FileName = Path.Combine(root,"runtime","python.exe"),
            Arguments = "-I -B -u -X utf8 " + command,
            WorkingDirectory = Path.Combine(root,"runtime"),
            RedirectStandardInput = true, RedirectStandardOutput = true,
            StandardOutputEncoding = new UTF8Encoding(false), UseShellExecute = false, CreateNoWindow = true
        };
        return Process.Start(start);
    }

    void StopSenderWorker() {
        var process = senderWorker;
        senderWorker = null;
        if (process != null) {
            try { if (!process.HasExited) process.Kill(); }
            catch (InvalidOperationException) {}
            catch (System.ComponentModel.Win32Exception) {}
        }
    }

    async Task ReceiveSender(int id, Dictionary<string,object> request) {
        var failure = new { id, result = new { senderSyncFailure = "network" } };
        string response = json.Serialize(failure);
        if (!check && authChanges == 0 && senderWorker == null) {
            Process process = null;
            try {
                process = StartWorker("backend.py --sender-sync");
                senderWorker = process;
                byte[] input = Encoding.UTF8.GetBytes(json.Serialize(request) + "\n");
                await process.StandardInput.BaseStream.WriteAsync(input,0,input.Length);
                await process.StandardInput.BaseStream.FlushAsync();
                process.StandardInput.Close();
                var replyLine = await process.StandardOutput.ReadLineAsync();
                if (senderWorker == process && replyLine != null) {
                    var packet = json.Deserialize<Dictionary<string,object>>(replyLine);
                    if (packet.ContainsKey("result")) {
                        packet["id"] = id;
                        response = json.Serialize(packet);
                    }
                }
            } catch {
                // Report sender transport failures separately from regular mail.
            } finally {
                if (senderWorker == process) StopSenderWorker();
                if (process != null) process.Dispose();
            }
        }
        if (!IsDisposed && IsHome(browser.CoreWebView2.Source))
            browser.CoreWebView2.PostWebMessageAsJson(response);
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
        if (op=="domainSync") {
            await ReceiveSender(id,request);
            return;
        }
        bool authChange = op=="connect" || op=="disconnect" || op=="tryUsername";
        if (authChange) {
            authChanges++;
            StopSenderWorker();
        }
        if (op=="pending") pending = (bool)request["active"];
        bool changes = op=="file" || op=="pinnedFiles" || op=="tryUsername" || op=="save" || op=="send" || op=="batch" || op=="connect" || op=="disconnect" || op=="move" || op=="read" || op=="star";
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
                try {
                    object value = (string)packet["native"] == "preview"
                        ? (object)await Preview(packet) : Native(packet);
                    answer = json.Serialize(new { value });
                }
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
            if (authChange) authChanges--;
            queue.Release();
        }
    }

    // The document never enters the mailbox WebView. Use a separate private PDF renderer
    // without a host bridge, script access, downloads, outbound navigation or network requests.
    async Task<bool> Preview(Dictionary<string,object> packet) {
        string mime = (string)packet["mime"];
        byte[] data = Convert.FromBase64String((string)packet["data"]);
        using (var window = new Form {
            Text = "Preview — " + (string)packet["filename"], StartPosition = FormStartPosition.CenterParent,
            Size = new Size(Math.Min(920, Width), Math.Min(820, Height)), MinimizeBox = false, KeyPreview = true
        }) {
            window.KeyDown += (s,e) => { if (e.KeyCode == Keys.Escape) window.Close(); };
            if (mime == "text/plain") {
                window.Controls.Add(new TextBox {
                    Multiline = true, ReadOnly = true, Dock = DockStyle.Fill, ScrollBars = ScrollBars.Vertical,
                    Text = Encoding.UTF8.GetString(data).TrimStart((char)0xfeff).Replace("\r\n","\n").Replace("\n","\r\n"),
                    Font = SystemFonts.MessageBoxFont, BackColor = SystemColors.Window
                });
                window.ShowDialog(this);
                return true;
            }
            if (mime == "image/png" || mime == "image/jpeg") {
                using (var input = new MemoryStream(data, false))
                using (var image = Image.FromStream(input, false, true)) {
                    window.Controls.Add(new PictureBox { Image = image, Dock = DockStyle.Fill, SizeMode = PictureBoxSizeMode.Zoom });
                    window.ShowDialog(this);
                    return true;
                }
            }
            if (mime != "application/pdf") throw new InvalidOperationException("Unsupported preview format.");
            var preview = new WebView2 { Dock = DockStyle.Fill };
            window.Controls.Add(preview);
            var env = browser.CoreWebView2.Environment;
            var options = env.CreateCoreWebView2ControllerOptions();
            options.ProfileName = "DocumentPreview";
            options.IsInPrivateModeEnabled = true;
            // The dialog is shown only after its restricted viewer is ready.
            _ = preview.Handle;
            await preview.EnsureCoreWebView2Async(env, options);
            var view = preview.CoreWebView2;
            view.Settings.IsScriptEnabled = false;
            view.Settings.AreHostObjectsAllowed = false;
            view.Settings.IsWebMessageEnabled = false;
            view.Settings.AreDevToolsEnabled = false;
            view.Settings.AreDefaultContextMenusEnabled = false;
            view.Settings.AreBrowserAcceleratorKeysEnabled = false;
            view.LaunchingExternalUriScheme += (s,e) => e.Cancel = true;
            view.Settings.HiddenPdfToolbarItems = CoreWebView2PdfToolbarItems.Save | CoreWebView2PdfToolbarItems.SaveAs;
            view.PermissionRequested += (s,e) => e.State = CoreWebView2PermissionState.Deny;
            view.NewWindowRequested += (s,e) => e.Handled = true;
            view.DownloadStarting += (s,e) => e.Cancel = true;
            const string url = "https://preview.invalid/document.pdf";
            view.NavigationStarting += (s,e) => e.Cancel = e.Uri.Split('#')[0] != url;
            view.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.All);
            view.WebResourceRequested += (s,e) => {
                if (e.Request.Uri == url && e.Request.Method == "GET") {
                    e.Response = env.CreateWebResourceResponse(new MemoryStream(data, false), 200, "OK",
                        "Content-Type: application/pdf\r\nContent-Disposition: inline\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff");
                } else {
                    e.Response = env.CreateWebResourceResponse(null, 403, "Blocked", "");
                }
            };
            view.NavigationCompleted += (s,e) => {
                if (!e.IsSuccess && !window.IsDisposed && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled) {
                    MessageBox.Show(window, "Could not preview this PDF. Try Save As instead.", "Buddha Mail");
                    window.Close();
                }
            };
            window.Shown += (s,e) => view.Navigate(url);
            window.ShowDialog(this);
            return true;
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
                using (var dialog = new OpenFileDialog { Multiselect=true,Title=(bool)p["pin"] ? "Pin files" : "Attach files" }) {
                    try { return dialog.ShowDialog(this)==DialogResult.OK ? dialog.FileNames : new string[0]; }
                    finally { browser.Focus(); }
                }
            case "save":
                var name=Path.GetFileName((string)p["filename"]);
                foreach(var c in Path.GetInvalidFileNameChars()) name=name.Replace(c,'_');
                using (var dialog = new SaveFileDialog { FileName=name,OverwritePrompt=true,Title="Save attachment" }) {
                    try { if (dialog.ShowDialog(this)!=DialogResult.OK) return false; }
                    finally { browser.Focus(); }
                    File.WriteAllBytes(dialog.FileName,Convert.FromBase64String((string)p["data"]));
                    return true;
                }
            default: throw new InvalidOperationException("Unsupported desktop request.");
        }
    }
}
