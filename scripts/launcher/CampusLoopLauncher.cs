using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("CampusLoop One-Click Launcher")]
[assembly: AssemblyDescription("One-click Windows desktop launcher with live health checks for CampusLoop (JC2001 Group 5)")]
[assembly: AssemblyCompany("JC2001 Group 5")]
[assembly: AssemblyProduct("CampusLoop")]
[assembly: AssemblyVersion("1.2.1.0")]
[assembly: AssemblyFileVersion("1.2.1.0")]

namespace CampusLoopLauncherApp
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string repoRoot = LocateRepoRoot(exeDir);
            string manualPdf = LocateManualPdf(exeDir, repoRoot);

            if (args != null && args.Length > 0)
            {
                for (int i = 0; i < args.Length; i++)
                {
                    if (string.Equals(args[i], "--check", StringComparison.OrdinalIgnoreCase))
                    {
                        bool hasStart = !string.IsNullOrEmpty(repoRoot) &&
                            File.Exists(Path.Combine(repoRoot, "scripts", "start-local.ps1"));
                        bool hasHelper = !string.IsNullOrEmpty(repoRoot) &&
                            File.Exists(Path.Combine(repoRoot, "scripts", "launcher", "run-oneclick.ps1"));
                        Console.WriteLine("RepoRoot=" + (repoRoot ?? "<not found>"));
                        Console.WriteLine("StartScript=" + (hasStart ? "OK" : "MISSING"));
                        Console.WriteLine("OneClickHelper=" + (hasHelper ? "OK" : "MISSING"));
                        Console.WriteLine("UserManual=" + (manualPdf ?? "<not found>"));
                        Console.WriteLine("DockerInPath=" + (CommandExists("docker.exe") ? "YES" : "NO"));
                        Console.WriteLine("NodeInPath=" + (CommandExists("node.exe") ? "YES" : "NO"));
                        Console.WriteLine("RealPython=" + (HasRealPython() ? "YES" : "NO"));
                        return (hasStart && hasHelper) ? 0 : 2;
                    }
                }
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new LauncherForm(exeDir, repoRoot, manualPdf));
            return 0;
        }

        internal static string LocateRepoRoot(string startDir)
        {
            if (string.IsNullOrEmpty(startDir))
            {
                return null;
            }

            string directChild = Path.Combine(startDir, "CampusLoop");
            if (IsCampusLoopRoot(directChild))
            {
                return Path.GetFullPath(directChild);
            }

            DirectoryInfo cur = new DirectoryInfo(startDir);
            for (int depth = 0; depth < 6 && cur != null; depth++)
            {
                if (IsCampusLoopRoot(cur.FullName))
                {
                    return cur.FullName;
                }
                cur = cur.Parent;
            }
            return null;
        }

        private static bool IsCampusLoopRoot(string dir)
        {
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir))
            {
                return false;
            }
            return File.Exists(Path.Combine(dir, "docker-compose.yml")) &&
                   File.Exists(Path.Combine(dir, "scripts", "start-local.ps1"));
        }

        internal static string LocateManualPdf(string exeDir, string repoRoot)
        {
            string parentDir = null;
            if (repoRoot != null)
            {
                DirectoryInfo p = Directory.GetParent(repoRoot);
                parentDir = p != null ? p.FullName : repoRoot;
            }

            string[] candidates = new string[]
            {
                Path.Combine(exeDir, "CampusLoop_User_Manual.pdf"),
                repoRoot != null ? Path.Combine(repoRoot, "CampusLoop_User_Manual.pdf") : null,
                parentDir != null ? Path.Combine(parentDir, "CampusLoop_User_Manual.pdf") : null,
                repoRoot != null ? Path.Combine(repoRoot, "output", "JC2001_Group5_Final_Submission_20261203", "02_PoC_Software", "CampusLoop_User_Manual.pdf") : null
            };
            for (int i = 0; i < candidates.Length; i++)
            {
                if (!string.IsNullOrEmpty(candidates[i]) && File.Exists(candidates[i]))
                {
                    return Path.GetFullPath(candidates[i]);
                }
            }
            return null;
        }

        internal static bool CommandExists(string exeName)
        {
            string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
            string[] dirs = pathEnv.Split(';');
            for (int i = 0; i < dirs.Length; i++)
            {
                string d = dirs[i].Trim().Trim('"');
                if (string.IsNullOrEmpty(d)) continue;
                try
                {
                    string full = Path.Combine(d, exeName);
                    if (File.Exists(full)) return true;
                }
                catch { }
            }
            return false;
        }

        internal static bool HasRealPython()
        {
            string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
            string[] dirs = pathEnv.Split(';');
            for (int i = 0; i < dirs.Length; i++)
            {
                string d = dirs[i].Trim().Trim('"');
                if (string.IsNullOrEmpty(d)) continue;
                if (d.IndexOf("WindowsApps", StringComparison.OrdinalIgnoreCase) >= 0) continue;
                try
                {
                    if (File.Exists(Path.Combine(d, "python.exe"))) return true;
                }
                catch { }
            }
            return CommandExists("py.exe");
        }

        internal static string FetchHttpBody(string url, int timeoutMs, out bool ok)
        {
            ok = false;
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "GET";
                req.Timeout = timeoutMs;
                req.ReadWriteTimeout = timeoutMs;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    int code = (int)resp.StatusCode;
                    ok = (code >= 200 && code < 400);
                    using (Stream stream = resp.GetResponseStream())
                    {
                        if (stream == null) return string.Empty;
                        using (StreamReader reader = new StreamReader(stream))
                        {
                            return reader.ReadToEnd();
                        }
                    }
                }
            }
            catch
            {
                return string.Empty;
            }
        }

        internal static bool CheckDockerDaemon()
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "docker";
                psi.Arguments = "info --format {{.ServerVersion}}";
                psi.CreateNoWindow = true;
                psi.UseShellExecute = false;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                using (Process p = Process.Start(psi))
                {
                    if (p == null) return false;
                    if (!p.WaitForExit(3500))
                    {
                        try { p.Kill(); } catch { }
                        return false;
                    }
                    return p.ExitCode == 0;
                }
            }
            catch
            {
                return false;
            }
        }
    }

    internal sealed class LauncherForm : Form
    {
        private readonly string _exeDir;
        private readonly string _repoRoot;
        private readonly string _manualPdf;

        private readonly Color _navy = Color.FromArgb(27, 73, 101);
        private readonly Color _accent = Color.FromArgb(43, 108, 176);
        private readonly Color _mint = Color.FromArgb(14, 159, 110);
        private readonly Color _coral = Color.FromArgb(217, 72, 59);
        private readonly Color _amber = Color.FromArgb(180, 83, 9);
        private readonly Color _bg = Color.FromArgb(245, 248, 252);
        private readonly Color _card = Color.White;
        private readonly Color _border = Color.FromArgb(212, 223, 236);
        private readonly Color _slate = Color.FromArgb(71, 85, 105);

        private Label _lblOverall;
        private Label _lblDocker;
        private Label _lblApi;
        private Label _lblUi;
        private Label _lblDbRedis;
        private Label _lblWorker;
        private Label _lblMinio;
        private Label _lblPrereq;
        private Label _lblToast;
        private Button _btnRefresh;
        private System.Windows.Forms.Timer _pollTimer;
        private int _refreshRunning;

        public LauncherForm(string exeDir, string repoRoot, string manualPdf)
        {
            _exeDir = exeDir;
            _repoRoot = repoRoot;
            _manualPdf = manualPdf;

            Text = "CampusLoop One-Click Launcher  ·  Group 5";
            ClientSize = new Size(680, 622);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = _bg;
            Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);

            try
            {
                Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            }
            catch { }

            BuildUi();

            _pollTimer = new System.Windows.Forms.Timer();
            _pollTimer.Interval = 5000;
            _pollTimer.Tick += delegate { RefreshStatusAsync(); };
            Shown += delegate
            {
                CheckUnextractedZipWarning();
                RefreshStatusAsync();
                _pollTimer.Start();
            };
            FormClosing += delegate
            {
                if (_pollTimer != null) _pollTimer.Stop();
            };
        }

        private void CheckUnextractedZipWarning()
        {
            bool inTemp = _exeDir.IndexOf("\\Temp\\", StringComparison.OrdinalIgnoreCase) >= 0 ||
                          _exeDir.IndexOf("wincompress", StringComparison.OrdinalIgnoreCase) >= 0 ||
                          _exeDir.IndexOf("Temp1_", StringComparison.OrdinalIgnoreCase) >= 0 ||
                          _exeDir.IndexOf("Rar$", StringComparison.OrdinalIgnoreCase) >= 0 ||
                          _exeDir.IndexOf("7zO", StringComparison.OrdinalIgnoreCase) >= 0;

            if (_repoRoot == null)
            {
                string msg = inTemp
                    ? "It looks like you launched this .exe directly inside a ZIP preview.\n\n" +
                      "Please EXTRACT (Unzip) the entire ZIP archive to a normal folder first (for example D:\\CampusLoop\\), " +
                      "then double-click CampusLoop_Launcher.exe.\n\n" +
                      "检测到您直接在压缩包预览中双击了启动器。请先将压缩包完整解压到普通文件夹，再双击启动！"
                    : "Could not locate the CampusLoop project folder (docker-compose.yml + scripts\\start-local.ps1).\n\n" +
                      "Please keep CampusLoop_Launcher.exe beside the CampusLoop\\ folder or inside the project root.";
                MessageBox.Show(msg, "CampusLoop Launcher — Unzip First / 请先解压", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            else if (inTemp)
            {
                string tip = "Notice: You launched CampusLoop from a temporary archive folder:\n" + _exeDir + "\n\n" +
                             "It will still work, but Windows or your zip tool may clean up Temp folders later.\n" +
                             "Recommendation: Extract the whole ZIP to a normal folder (e.g. D:\\CampusLoop\\) before using daily.\n\n" +
                             "提示：当前是在压缩软件临时目录中运行的，建议先完整解压到普通文件夹后再使用。";
                MessageBox.Show(tip, "CampusLoop Launcher — Temp Folder Tip / 临时目录提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
        }

        private void BuildUi()
        {
            // Header Banner
            Panel header = new Panel();
            header.Dock = DockStyle.Top;
            header.Height = 84;
            header.BackColor = _navy;
            header.Paint += delegate(object s, PaintEventArgs e)
            {
                using (LinearGradientBrush br = new LinearGradientBrush(
                    header.ClientRectangle,
                    Color.FromArgb(19, 41, 75),
                    Color.FromArgb(27, 94, 128),
                    15f))
                {
                    e.Graphics.FillRectangle(br, header.ClientRectangle);
                }
            };
            Controls.Add(header);

            Label lblKicker = new Label();
            lblKicker.Text = "JC2001 SOFTWARE ENGINEERING  ·  GROUP 5";
            lblKicker.ForeColor = Color.FromArgb(191, 219, 254);
            lblKicker.BackColor = Color.Transparent;
            lblKicker.Font = new Font("Segoe UI", 8.2f, FontStyle.Bold);
            lblKicker.Location = new Point(22, 12);
            lblKicker.AutoSize = true;
            header.Controls.Add(lblKicker);

            Label lblTitle = new Label();
            lblTitle.Text = "CampusLoop  —  One-Click Launcher";
            lblTitle.ForeColor = Color.White;
            lblTitle.BackColor = Color.Transparent;
            lblTitle.Font = new Font("Segoe UI", 16f, FontStyle.Bold);
            lblTitle.Location = new Point(20, 29);
            lblTitle.AutoSize = true;
            header.Controls.Add(lblTitle);

            Label lblSub = new Label();
            lblSub.Text = "Auto-starts Backend, Frontend, Database, Redis, Worker & MinIO with Live Health Checks";
            lblSub.UseMnemonic = false;
            lblSub.ForeColor = Color.FromArgb(219, 234, 254);
            lblSub.BackColor = Color.Transparent;
            lblSub.Font = new Font("Segoe UI", 8.6f, FontStyle.Regular);
            lblSub.Location = new Point(22, 60);
            lblSub.AutoSize = true;
            header.Controls.Add(lblSub);

            _lblOverall = new Label();
            _lblOverall.Text = "CHECKING...";
            _lblOverall.TextAlign = ContentAlignment.MiddleCenter;
            _lblOverall.BackColor = Color.FromArgb(30, 58, 95);
            _lblOverall.ForeColor = Color.FromArgb(219, 234, 254);
            _lblOverall.Font = new Font("Segoe UI", 8.5f, FontStyle.Bold);
            _lblOverall.Location = new Point(502, 24);
            _lblOverall.Size = new Size(156, 30);
            header.Controls.Add(_lblOverall);

            // Card 1: 6-Service Live Health Dashboard
            Panel statusCard = CreateCard(18, 98, 644, 134);
            Controls.Add(statusCard);

            Label lblStTitle = new Label();
            lblStTitle.Text = "LIVE SYSTEM HEALTH DASHBOARD (AUTO-REFRESH EVERY 5s)";
            lblStTitle.Font = new Font("Segoe UI", 8.2f, FontStyle.Bold);
            lblStTitle.ForeColor = _slate;
            lblStTitle.Location = new Point(14, 10);
            lblStTitle.AutoSize = true;
            statusCard.Controls.Add(lblStTitle);

            _btnRefresh = CreateSmallButton("Refresh Now", 538, 6, 92, 24, Color.FromArgb(241, 245, 249), _navy);
            _btnRefresh.Click += delegate { RefreshStatusAsync(); };
            statusCard.Controls.Add(_btnRefresh);

            _lblDocker  = CreateHealthTile("Docker Engine: checking...", 14, 36, 198);
            _lblApi     = CreateHealthTile("Backend API (:8001): ...", 222, 36, 198);
            _lblUi      = CreateHealthTile("Frontend UI (:5174): ...", 430, 36, 200);
            _lblDbRedis = CreateHealthTile("DB & Redis: checking...", 14, 68, 198);
            _lblWorker  = CreateHealthTile("Worker (:8002): ...", 222, 68, 198);
            _lblMinio   = CreateHealthTile("MinIO S3 (:19000): ...", 430, 68, 200);
            statusCard.Controls.Add(_lblDocker);
            statusCard.Controls.Add(_lblApi);
            statusCard.Controls.Add(_lblUi);
            statusCard.Controls.Add(_lblDbRedis);
            statusCard.Controls.Add(_lblWorker);
            statusCard.Controls.Add(_lblMinio);

            _lblPrereq = new Label();
            _lblPrereq.UseMnemonic = false;
            _lblPrereq.Text = _repoRoot != null
                ? "Checking Node.js, Python & frontend packages..."
                : "Project folder not found — please unzip the archive first.";
            _lblPrereq.ForeColor = _repoRoot != null ? _slate : _coral;
            _lblPrereq.Font = new Font("Segoe UI", 8.0f, FontStyle.Regular);
            _lblPrereq.Location = new Point(14, 106);
            _lblPrereq.Size = new Size(616, 18);
            _lblPrereq.AutoEllipsis = true;
            statusCard.Controls.Add(_lblPrereq);

            // Card 2: One-Click Controls (Dual Mode: Docker Recommended + No-Docker Local PG Fallback)
            Panel ctrlCard = CreateCard(18, 244, 644, 118);
            Controls.Add(ctrlCard);

            Button btnStart = CreateActionButton("▶  Start CampusLoop (Docker · Full)", 14, 14, 344, 46, _mint, Color.White, 10.6f);
            btnStart.Enabled = (_repoRoot != null);
            btnStart.Click += delegate { RunPowerShellAction("Start", false); };
            ctrlCard.Controls.Add(btnStart);

            Button btnNoDocker = CreateActionButton("⚡ Start Without Docker (Local PG)", 366, 14, 264, 46, Color.FromArgb(67, 81, 232), Color.White, 9.8f);
            btnNoDocker.Enabled = (_repoRoot != null);
            btnNoDocker.Click += delegate { RunPowerShellAction("Start", true); };
            ctrlCard.Controls.Add(btnNoDocker);

            Button btnStop = CreateActionButton("■ Stop Safely (Keep Data)", 14, 70, 174, 34, Color.FromArgb(254, 242, 242), _coral, 8.9f);
            btnStop.FlatAppearance.BorderColor = Color.FromArgb(252, 165, 165);
            btnStop.FlatAppearance.BorderSize = 1;
            btnStop.Enabled = (_repoRoot != null);
            btnStop.Click += delegate { RunPowerShellAction("Stop", false); };
            ctrlCard.Controls.Add(btnStop);

            Button btnStatus = CreateActionButton("Full Health Report", 196, 70, 144, 34, Color.FromArgb(239, 246, 255), _navy, 8.9f);
            btnStatus.FlatAppearance.BorderColor = Color.FromArgb(191, 219, 254);
            btnStatus.FlatAppearance.BorderSize = 1;
            btnStatus.Enabled = (_repoRoot != null);
            btnStatus.Click += delegate { RunPowerShellAction("Status", false); };
            ctrlCard.Controls.Add(btnStatus);

            Button btnRebuild = CreateActionButton("Rebuild & Start", 348, 70, 136, 34, Color.FromArgb(248, 250, 252), _slate, 8.9f);
            btnRebuild.FlatAppearance.BorderColor = _border;
            btnRebuild.FlatAppearance.BorderSize = 1;
            btnRebuild.Enabled = (_repoRoot != null);
            btnRebuild.Click += delegate { RunPowerShellAction("Rebuild", false); };
            ctrlCard.Controls.Add(btnRebuild);

            Button btnLogs = CreateActionButton("View Logs", 492, 70, 138, 34, Color.FromArgb(255, 251, 235), _amber, 8.9f);
            btnLogs.FlatAppearance.BorderColor = Color.FromArgb(253, 230, 138);
            btnLogs.FlatAppearance.BorderSize = 1;
            btnLogs.Enabled = (_repoRoot != null);
            btnLogs.Click += delegate { RunPowerShellAction("Logs", false); };
            ctrlCard.Controls.Add(btnLogs);

            // Card 3: Quick-Open Links
            Panel linkCard = CreateCard(18, 374, 644, 58);
            Controls.Add(linkCard);

            Button btnMarket = CreateSmallButton("Open Homepage (:5174)", 14, 12, 174, 34, Color.FromArgb(239, 246, 255), _accent);
            btnMarket.Click += delegate { OpenTarget("http://127.0.0.1:5174/"); };
            linkCard.Controls.Add(btnMarket);

            Button btnAdmin = CreateSmallButton("Admin Console (/admin)", 196, 12, 156, 34, Color.FromArgb(245, 243, 255), Color.FromArgb(109, 40, 217));
            btnAdmin.Click += delegate { OpenTarget("http://127.0.0.1:5174/admin"); };
            linkCard.Controls.Add(btnAdmin);

            Button btnApi = CreateSmallButton("API Docs (:8001)", 360, 12, 124, 34, Color.FromArgb(240, 253, 244), _mint);
            btnApi.Click += delegate { OpenTarget("http://127.0.0.1:8001/docs"); };
            linkCard.Controls.Add(btnApi);

            Button btnManual = CreateSmallButton("User Manual PDF", 492, 12, 138, 34, Color.FromArgb(255, 251, 235), _amber);
            btnManual.Enabled = (_manualPdf != null);
            btnManual.Click += delegate { if (_manualPdf != null) OpenTarget(_manualPdf); };
            linkCard.Controls.Add(btnManual);

            // Card 4: 3-Role Demo Accounts (One-Click Copy)
            Panel accCard = CreateCard(18, 444, 644, 144);
            Controls.Add(accCard);

            Label lblAccTitle = new Label();
            lblAccTitle.Text = "PRE-SEEDED DEMO ACCOUNTS (SINGLE STACK · 1-CLICK COPY)";
            lblAccTitle.Font = new Font("Segoe UI", 8.2f, FontStyle.Bold);
            lblAccTitle.ForeColor = _slate;
            lblAccTitle.Location = new Point(14, 10);
            lblAccTitle.AutoSize = true;
            accCard.Controls.Add(lblAccTitle);

            AddAccountRow(accCard, 34, "Seller (Xiao Lin)", Color.FromArgb(15, 118, 110), "demo.seller@example.invalid", "CampusDemo@2026");
            AddAccountRow(accCard, 63, "Buyer (Xiao Zhou)", Color.FromArgb(29, 78, 216), "demo.buyer@example.invalid", "CampusDemo@2026");
            AddAccountRow(accCard, 92, "Admin (Fresh DB)", Color.FromArgb(109, 40, 217), "admin.demo@example.com", "Demo@12345");

            Label lblTip = new Label();
            lblTip.UseMnemonic = false;
            lblTip.Text = "Tip: Use a Normal window (Buyer) + Incognito/InPrivate window (Seller) to test chat, offers & meetups live.";
            lblTip.ForeColor = _slate;
            lblTip.Font = new Font("Segoe UI", 8.0f, FontStyle.Italic);
            lblTip.Location = new Point(14, 121);
            lblTip.AutoSize = true;
            accCard.Controls.Add(lblTip);

            // Bottom Toast Status Line
            _lblToast = new Label();
            _lblToast.UseMnemonic = false;
            _lblToast.Text = "Ready. Click Start CampusLoop — Docker, frontend packages, database & health checks run automatically.";
            _lblToast.ForeColor = _slate;
            _lblToast.Font = new Font("Segoe UI", 8.2f, FontStyle.Regular);
            _lblToast.Location = new Point(20, 598);
            _lblToast.Size = new Size(640, 18);
            Controls.Add(_lblToast);
        }

        private Panel CreateCard(int x, int y, int w, int h)
        {
            Panel p = new Panel();
            p.Location = new Point(x, y);
            p.Size = new Size(w, h);
            p.BackColor = _card;
            p.Paint += delegate(object s, PaintEventArgs e)
            {
                using (Pen pen = new Pen(_border, 1f))
                {
                    e.Graphics.DrawRectangle(pen, 0, 0, p.Width - 1, p.Height - 1);
                }
            };
            return p;
        }

        private Label CreateHealthTile(string text, int x, int y, int w)
        {
            Label l = new Label();
            l.UseMnemonic = false;
            l.Text = text;
            l.Location = new Point(x, y);
            l.Size = new Size(w, 26);
            l.TextAlign = ContentAlignment.MiddleCenter;
            l.BackColor = Color.FromArgb(241, 245, 249);
            l.ForeColor = _slate;
            l.Font = new Font("Segoe UI", 8.2f, FontStyle.Bold);
            return l;
        }

        private Button CreateActionButton(string text, int x, int y, int w, int h, Color bg, Color fg, float fontSize)
        {
            Button b = new Button();
            b.UseMnemonic = false;
            b.Text = text;
            b.Location = new Point(x, y);
            b.Size = new Size(w, h);
            b.BackColor = bg;
            b.ForeColor = fg;
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.Font = new Font("Segoe UI", fontSize, FontStyle.Bold);
            b.Cursor = Cursors.Hand;
            return b;
        }

        private Button CreateSmallButton(string text, int x, int y, int w, int h, Color bg, Color fg)
        {
            Button b = new Button();
            b.UseMnemonic = false;
            b.Text = text;
            b.Location = new Point(x, y);
            b.Size = new Size(w, h);
            b.BackColor = bg;
            b.ForeColor = fg;
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderColor = _border;
            b.FlatAppearance.BorderSize = 1;
            b.Font = new Font("Segoe UI", 8.3f, FontStyle.Bold);
            b.Cursor = Cursors.Hand;
            return b;
        }

        private void AddAccountRow(Panel parent, int y, string roleLabel, Color roleColor, string email, string pass)
        {
            Label lRole = new Label();
            lRole.UseMnemonic = false;
            lRole.Text = roleLabel;
            lRole.ForeColor = roleColor;
            lRole.Font = new Font("Segoe UI", 8.4f, FontStyle.Bold);
            lRole.Location = new Point(14, y + 3);
            lRole.Size = new Size(112, 20);
            parent.Controls.Add(lRole);

            Label lCred = new Label();
            lCred.UseMnemonic = false;
            lCred.Text = email + " / " + pass;
            lCred.ForeColor = Color.FromArgb(30, 41, 59);
            lCred.Font = new Font("Consolas", 8.0f, FontStyle.Regular);
            lCred.Location = new Point(128, y + 4);
            lCred.Size = new Size(344, 20);
            lCred.AutoEllipsis = true;
            parent.Controls.Add(lCred);

            Button bEmail = CreateSmallButton("Copy Email", 476, y, 76, 24, Color.FromArgb(248, 250, 252), _navy);
            bEmail.Click += delegate { CopyText(email, roleLabel + " email"); };
            parent.Controls.Add(bEmail);

            Button bPass = CreateSmallButton("Copy Pass", 556, y, 74, 24, Color.FromArgb(248, 250, 252), _navy);
            bPass.Click += delegate { CopyText(pass, roleLabel + " password"); };
            parent.Controls.Add(bPass);
        }

        private void CopyText(string value, string desc)
        {
            try
            {
                Clipboard.SetText(value);
                _lblToast.ForeColor = _mint;
                _lblToast.Text = "Copied " + desc + " to clipboard.";
            }
            catch (Exception ex)
            {
                _lblToast.ForeColor = _coral;
                _lblToast.Text = "Clipboard error: " + ex.Message;
            }
        }

        private void OpenTarget(string target)
        {
            try
            {
                Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
                _lblToast.ForeColor = _accent;
                _lblToast.Text = "Opened: " + target;
            }
            catch (Exception ex)
            {
                MessageBox.Show("Could not open " + target + "\n\n" + ex.Message, "CampusLoop Launcher",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private void RunPowerShellAction(string action, bool noDocker)
        {
            if (string.IsNullOrEmpty(_repoRoot)) return;
            string scriptPath;
            if (noDocker)
            {
                scriptPath = Path.Combine(_repoRoot, "scripts", "start-no-docker.ps1");
            }
            else
            {
                string helper = Path.Combine(_repoRoot, "scripts", "launcher", "run-oneclick.ps1");
                string fallback = Path.Combine(_repoRoot, "scripts", "start-local.ps1");
                scriptPath = File.Exists(helper) ? helper : fallback;
            }

            string args = string.Format(
                "-NoProfile -ExecutionPolicy Bypass -File \"{0}\" -Action {1}",
                scriptPath,
                action);

            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "powershell.exe";
                psi.Arguments = args;
                psi.WorkingDirectory = _repoRoot;
                psi.UseShellExecute = true;
                Process p = Process.Start(psi);
                _lblToast.ForeColor = _accent;
                _lblToast.Text = (noDocker ? "Running No-Docker [" : "Running [") + action + "] in progress console — health lights update automatically...";
                if (p != null)
                {
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            p.WaitForExit();
                            if (!IsDisposed && IsHandleCreated)
                            {
                                BeginInvoke((MethodInvoker)delegate { RefreshStatusAsync(); });
                            }
                        }
                        catch { }
                    });
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("Failed to launch PowerShell:\n" + ex.Message, "CampusLoop Launcher",
                    MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private void RefreshStatusAsync()
        {
            if (Interlocked.Exchange(ref _refreshRunning, 1) == 1) return;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    bool hasDockerCmd = Program.CommandExists("docker.exe");
                    bool dockerUp = hasDockerCmd && Program.CheckDockerDaemon();
                    bool hasNode = Program.CommandExists("node.exe");
                    bool hasPy = Program.HasRealPython();
                    bool hasVite = !string.IsNullOrEmpty(_repoRoot) &&
                        File.Exists(Path.Combine(_repoRoot, "frontend", "node_modules", "vite", "bin", "vite.js"));

                    bool apiOk;
                    string readyBody = Program.FetchHttpBody("http://127.0.0.1:8001/ready", 1200, out apiOk);
                    bool dbOk = apiOk && readyBody.IndexOf("\"database\":\"ok\"", StringComparison.OrdinalIgnoreCase) >= 0;
                    if (!dbOk && apiOk)
                    {
                        dbOk = readyBody.IndexOf("\"database\": \"ok\"", StringComparison.OrdinalIgnoreCase) >= 0;
                    }
                    bool redisOk = apiOk && readyBody.IndexOf("\"redis\":\"ok\"", StringComparison.OrdinalIgnoreCase) >= 0;
                    if (!redisOk && apiOk)
                    {
                        redisOk = readyBody.IndexOf("\"redis\": \"ok\"", StringComparison.OrdinalIgnoreCase) >= 0;
                    }

                    bool uiOk;
                    Program.FetchHttpBody("http://127.0.0.1:5174/market", 1200, out uiOk);
                    bool workerOk;
                    Program.FetchHttpBody("http://127.0.0.1:8002/healthz", 1200, out workerOk);
                    bool dockerMinioOk;
                    Program.FetchHttpBody("http://127.0.0.1:19000/minio/health/live", 1200, out dockerMinioOk);
                    bool localMediaOk;
                    Program.FetchHttpBody("http://127.0.0.1:9000/minio/health/live", 1200, out localMediaOk);

                    int dockerHealthyCount = (dockerUp ? 1 : 0) + (apiOk ? 1 : 0) + (uiOk ? 1 : 0) +
                                             ((dbOk && redisOk) ? 1 : 0) + (workerOk ? 1 : 0) + (dockerMinioOk ? 1 : 0);
                    bool isNoDockerActive = (apiOk && dbOk && redisOk) &&
                                            (!dockerUp || (localMediaOk && !workerOk && !dockerMinioOk));
                    bool noDockerReady = isNoDockerActive && uiOk;

                    if (IsDisposed || !IsHandleCreated) return;
                    BeginInvoke((MethodInvoker)delegate
                    {
                        Color okBg = Color.FromArgb(209, 250, 229);
                        Color okFg = Color.FromArgb(6, 95, 70);
                        Color infoBg = Color.FromArgb(224, 242, 254);
                        Color infoFg = Color.FromArgb(3, 105, 161);
                        Color offBg = Color.FromArgb(241, 245, 249);
                        Color warnBg = Color.FromArgb(254, 243, 199);
                        Color errBg = Color.FromArgb(254, 226, 226);

                        if (isNoDockerActive)
                        {
                            SetTile(_lblDocker, "● Mode: No-Docker (Local)", infoBg, infoFg);
                        }
                        else
                        {
                            SetTile(_lblDocker,
                                dockerUp ? "● Docker: Running" : (hasDockerCmd ? "○ Docker: Stopped" : "○ Docker: Not Installed"),
                                dockerUp ? okBg : (hasDockerCmd ? warnBg : offBg),
                                dockerUp ? okFg : (hasDockerCmd ? _amber : _slate));
                        }

                        SetTile(_lblApi,
                            apiOk ? "● Backend API: Healthy" : "○ Backend API: Stopped",
                            apiOk ? okBg : offBg, apiOk ? okFg : _slate);

                        SetTile(_lblUi,
                            uiOk ? "● Frontend UI: Healthy" : "○ Frontend UI: Stopped",
                            uiOk ? okBg : offBg, uiOk ? okFg : _slate);

                        SetTile(_lblDbRedis,
                            (dbOk && redisOk) ? "● PG & Redis: Healthy" : (apiOk ? "◐ PG/Redis: Degraded" : "○ PG & Redis: Stopped"),
                            (dbOk && redisOk) ? okBg : (apiOk ? warnBg : offBg),
                            (dbOk && redisOk) ? okFg : (apiOk ? _amber : _slate));

                        if (isNoDockerActive)
                        {
                            SetTile(_lblWorker, "● Worker: In-Process", okBg, okFg);
                        }
                        else
                        {
                            SetTile(_lblWorker,
                                workerOk ? "● Worker: Healthy" : "○ Worker: Stopped",
                                workerOk ? okBg : offBg, workerOk ? okFg : _slate);
                        }

                        if (dockerMinioOk)
                        {
                            SetTile(_lblMinio, "● MinIO S3: Healthy", okBg, okFg);
                        }
                        else if (localMediaOk)
                        {
                            SetTile(_lblMinio, "● Media: Local (:9000)", okBg, okFg);
                        }
                        else if (isNoDockerActive)
                        {
                            SetTile(_lblMinio, "○ MinIO: Optional", offBg, _slate);
                        }
                        else
                        {
                            SetTile(_lblMinio, "○ MinIO S3: Stopped", offBg, _slate);
                        }

                        if (dockerHealthyCount == 6)
                        {
                            SetTile(_lblOverall, "● ALL 6 HEALTHY", okBg, okFg);
                        }
                        else if (noDockerReady)
                        {
                            SetTile(_lblOverall, "● READY (NO-DOCKER)", okBg, okFg);
                        }
                        else if (dockerHealthyCount > 0 || localMediaOk)
                        {
                            int shown = isNoDockerActive
                                ? ((apiOk ? 1 : 0) + (uiOk ? 1 : 0) + ((dbOk && redisOk) ? 1 : 0) + (localMediaOk ? 1 : 0))
                                : dockerHealthyCount;
                            int total = isNoDockerActive ? 4 : 6;
                            SetTile(_lblOverall, string.Format("◐ {0}/{1} RUNNING", shown, total), warnBg, _amber);
                        }
                        else
                        {
                            SetTile(_lblOverall, "○ STOPPED", Color.FromArgb(30, 58, 95), Color.FromArgb(219, 234, 254));
                        }

                        if (_repoRoot != null)
                        {
                            _lblPrereq.ForeColor = (hasNode && hasPy) ? _slate : _coral;
                            _lblPrereq.Text = string.Format(
                                "Tools: Node {0}  |  Python {1}  |  UI Deps: {2}  |  Folder: {3}",
                                hasNode ? "OK" : "MISSING",
                                hasPy ? "OK" : "MISSING",
                                hasVite ? "Installed" : "Auto-install on first Start",
                                _repoRoot);
                        }
                    });
                }
                catch { }
                finally
                {
                    Interlocked.Exchange(ref _refreshRunning, 0);
                }
            });
        }

        private static void SetTile(Label lbl, string text, Color bg, Color fg)
        {
            lbl.Text = text;
            lbl.BackColor = bg;
            lbl.ForeColor = fg;
        }
    }
}
