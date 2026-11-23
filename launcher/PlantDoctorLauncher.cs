﻿// Plant Doctor — مشغّل تطبيق الكمبيوتر
// بيشغّل app.py جوا Ubuntu (WSL) بالخلفية، بيبيّن شاشة تحميل، وبيفتح الواجهة بالمتصفح لما تجهز.
// بيضل أيقونة صغيرة جنب الساعة: دبل كليك = افتح التطبيق، كليك يمين = إيقاف وإغلاق.
//
// البناء: دبل كليك على build.bat (بيستعمل csc.exe اللي جاي مع Windows، ما بدك تثبّت شي).

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace PlantDoctor
{
    static class Program
    {
        // ---- الإعدادات
        public const string ProjectDir = "~/plant-disease";      // مجلد المشروع جوا Ubuntu
        public const string PreferredDistro = "Ubuntu-24.04";
        public const string DefaultUrl = "http://localhost:7860/";

        // عنوان التطبيق الشغّال، منحفظه بملف عشان لو فتحت الـ exe مرة تانية
        public static readonly string UrlFile = Path.Combine(Path.GetTempPath(), "plant_doctor_url.txt");

        [STAThread]
        static void Main()
        {
            bool first;
            using (Mutex mutex = new Mutex(true, "PlantDoctorLauncher", out first))
            {
                if (!first)
                {
                    // المشغّل شغّال أصلاً: منفتح الصفحة إذا جاهزة
                    string url = ReadUrlFile();
                    if (url != null && ServerUp(url)) OpenBrowser(url);
                    else MessageBox.Show("The app is starting, please wait a moment.", "Plant Doctor");
                    return;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new Launcher());
            }
        }

        public static string ReadUrlFile()
        {
            try { return File.Exists(UrlFile) ? File.ReadAllText(UrlFile).Trim() : null; }
            catch (Exception) { return null; }
        }

        public static void OpenBrowser(string url)
        {
            try
            {
                Process.Start(url);
            }
            catch (Exception ex)
            {
                MessageBox.Show("Open this link in your browser: " + url + "\n\n" + ex.Message, "Plant Doctor");
            }
        }

        public static bool ServerUp(string url)
        {
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Timeout = 1500;
                req.Proxy = null;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    return (int)resp.StatusCode < 500;
                }
            }
            catch (WebException ex)
            {
                HttpWebResponse r = ex.Response as HttpWebResponse;
                return r != null && (int)r.StatusCode < 500;
            }
            catch (Exception)
            {
                return false;
            }
        }

        public static string WslExe()
        {
            string windir = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            // برنامج 32-bit على Windows 64-bit ما بيشوف System32 الحقيقي، فمنجرّب Sysnative
            if (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess)
            {
                string sysnative = Path.Combine(Path.Combine(windir, "Sysnative"), "wsl.exe");
                if (File.Exists(sysnative)) return sysnative;
            }
            string sys32 = Path.Combine(Path.Combine(windir, "System32"), "wsl.exe");
            return File.Exists(sys32) ? sys32 : "wsl.exe";
        }
    }

    class Launcher : ApplicationContext
    {
        readonly NotifyIcon tray = new NotifyIcon();
        readonly SplashForm splash = new SplashForm();
        readonly Control invoker = new Control();
        readonly StringBuilder output = new StringBuilder();
        readonly string logPath = Path.Combine(Path.GetTempPath(), "plant_doctor_launcher.log");
        Process server;
        string distro;
        volatile string port;   // البورت اللي منشغّل عليه التطبيق
        volatile string url;    // العنوان اللي اشتغل فيه
        volatile bool started;  // التطبيق طبع "Running on local URL"
        LocalProxy proxy;       // وسيط 127.0.0.1 → Ubuntu (بس إذا localhost ما بيوصل لحاله)
        DateTime startedAt;
        volatile bool ready;
        volatile bool quitting;

        public Launcher()
        {
            GC.KeepAlive(invoker.Handle); // منجهّزه عشان نرجع للواجهة من thread تاني
            try { File.WriteAllText(logPath, "", Encoding.UTF8); } catch (Exception) { }

            Icon icon = null;
            try { icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch (Exception) { }
            tray.Icon = icon ?? SystemIcons.Application;
            tray.Text = "Plant Doctor";
            ContextMenuStrip menu = new ContextMenuStrip();
            menu.Items.Add("Open the app", null, delegate { if (ready) Program.OpenBrowser(url); });
            menu.Items.Add("Stop and exit", null, delegate { Quit(); });
            tray.ContextMenuStrip = menu;
            tray.DoubleClick += delegate { if (ready) Program.OpenBrowser(url); };
            tray.Visible = true;

            splash.FormClosing += delegate(object sender, FormClosingEventArgs e)
            {
                // إذا سكّرت شاشة التحميل قبل ما يجهز، منوقف كل شي
                if (!ready && !quitting) Quit(false);
            };
            splash.Show();

            Thread worker = new Thread(StartAndWait);
            worker.IsBackground = true;
            worker.Start();
        }

        void UI(MethodInvoker action)
        {
            try { invoker.BeginInvoke(action); } catch (Exception) { }
        }

        void StartAndWait()
        {
            // التوزيعات اللي منجرّبها بالترتيب، وآخر شي التوزيعة الافتراضية (بدون -d)
            List<string> candidates;
            int attempt = 0;
            int outputMark = 0;
            try
            {
                Log("---- " + DateTime.Now);
                candidates = FindDistros();
                candidates.Add(null);
                distro = candidates[0];
                Log("distro: " + (distro ?? "(default)"));
                StartServer();
            }
            catch (Win32Exception)
            {
                Fail("WSL was not found on this computer. Ubuntu (WSL) must be installed.", false);
                return;
            }
            catch (Exception ex)
            {
                Fail("Could not start the app: " + ex.Message, true);
                return;
            }

            DateTime deadline = DateTime.Now.AddMinutes(4);
            string ip = null;
            bool triedIp = false;
            int portRetries = 0;
            while (!quitting)
            {
                string p = port;
                string[] hosts = ip != null ? new string[] { "localhost", ip } : new string[] { "localhost" };
                foreach (string h in hosts)
                {
                    string candidateUrl = "http://" + h + ":" + p + "/";
                    if (Program.ServerUp(candidateUrl))
                    {
                        url = candidateUrl;
                        if (h != "localhost")
                        {
                            // المتصفح بيسمح بالكاميرا والحافظة بس على عنوان محلي (127.0.0.1)، مش على عنوان Ubuntu،
                            // فمنفتح وسيط صغير على هالجهاز بيمرّر كل شي لـ Ubuntu
                            try
                            {
                                proxy = new LocalProxy(h, int.Parse(p));
                                string local = "http://127.0.0.1:" + proxy.Port + "/";
                                if (Program.ServerUp(local)) url = local;
                                Log("local proxy: " + local + " -> " + candidateUrl);
                            }
                            catch (Exception ex)
                            {
                                Log("proxy failed: " + ex.Message);
                            }
                        }
                        UI(OnReady);
                        return;
                    }
                }
                // التطبيق اشتغل بس localhost ما بيوصله؟ على بعض الأجهزة لازم عنوان Ubuntu نفسه
                if (started && !triedIp && (DateTime.Now - startedAt).TotalSeconds > 5)
                {
                    triedIp = true;
                    ip = WslIp();
                    Log("localhost not reachable, WSL IP: " + (ip ?? "(none)"));
                }
                if (server.HasExited)
                {
                    server.WaitForExit(); // لنتأكد إنو كل رسائله انقرت
                    string recent = OutputSince(outputMark);
                    if (recent.Contains("Cannot find empty port") && portRetries < 3)
                    {
                        // البورت مستعمل جوا Ubuntu: منجرّب بورت تاني
                        portRetries++;
                        Log("port busy, retrying");
                        lock (output) { outputMark = output.Length; }
                        try { StartServer(); }
                        catch (Exception ex)
                        {
                            Fail("Could not start the app: " + ex.Message, true);
                            return;
                        }
                        continue;
                    }
                    if (recent.Contains("DISTRO_NOT_FOUND") && attempt + 1 < candidates.Count)
                    {
                        // WSL ما عرف الاسم: منجرّب اللي بعده
                        attempt++;
                        distro = candidates[attempt];
                        Log("retry with distro: " + (distro ?? "(default)"));
                        lock (output) { outputMark = output.Length; }
                        try { StartServer(); }
                        catch (Exception ex)
                        {
                            Fail("Could not start the app: " + ex.Message, true);
                            return;
                        }
                        continue;
                    }
                    Fail("The app stopped before it was ready.", true);
                    return;
                }
                if (DateTime.Now > deadline)
                {
                    Fail("The app took too long and never became ready.", true);
                    return;
                }
                Thread.Sleep(700);
            }
        }

        List<string> FindDistros()
        {
            // "wsl -l -q" بيطلّع أسماء التوزيعات بـ UTF-16، وأحياناً معها رموز مخفية، فمنشيلها
            List<string> preferred = new List<string>();
            List<string> others = new List<string>();
            string text = RunWsl("-l -q", Encoding.Unicode);
            foreach (string raw in text.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string name = CleanName(raw);
                if (name.Length == 0) continue;
                if (name != raw.Trim()) Log("distro name had hidden characters: " + Codes(raw));
                if (string.Equals(name, Program.PreferredDistro, StringComparison.OrdinalIgnoreCase))
                {
                    if (!preferred.Contains(name)) preferred.Insert(0, name);
                }
                else if (name.IndexOf("Ubuntu", StringComparison.OrdinalIgnoreCase) >= 0 && !others.Contains(name))
                {
                    others.Add(name);
                }
            }
            preferred.AddRange(others);
            return preferred;
        }

        string WslIp()
        {
            try
            {
                string text = RunWsl(DistroArgs() + "--exec hostname -I", Encoding.UTF8).Replace("\0", "").Trim();
                string[] parts = text.Split(new char[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                return parts.Length > 0 && Regex.IsMatch(parts[0], @"^\d+\.\d+\.\d+\.\d+$") ? parts[0] : null;
            }
            catch (Exception)
            {
                return null;
            }
        }

        static string RunWsl(string args, Encoding encoding)
        {
            ProcessStartInfo psi = new ProcessStartInfo(Program.WslExe(), args);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.StandardOutputEncoding = encoding;
            using (Process p = Process.Start(psi))
            {
                string text = p.StandardOutput.ReadToEnd();
                p.WaitForExit(15000);
                return text;
            }
        }

        // أسماء توزيعات WSL فيها بس حروف وأرقام و - _ .
        static string CleanName(string raw)
        {
            StringBuilder sb = new StringBuilder();
            foreach (char c in raw)
            {
                if ((c < 128 && char.IsLetterOrDigit(c)) || c == '-' || c == '_' || c == '.') sb.Append(c);
            }
            return sb.ToString();
        }

        static string Codes(string raw)
        {
            StringBuilder sb = new StringBuilder();
            foreach (char c in raw)
            {
                if (c < 32 || c > 126) sb.Append("U+" + ((int)c).ToString("X4") + " ");
                else sb.Append(c);
            }
            return sb.ToString();
        }

        string OutputSince(int mark)
        {
            lock (output)
            {
                return mark < output.Length ? output.ToString(mark, output.Length - mark) : "";
            }
        }

        string DistroArgs()
        {
            // بدون علامات تنصيص: الاسم ما فيه فراغات، و wsl.exe أحياناً بيعتبر التنصيص جزء من الاسم
            return distro != null ? "-d " + distro + " " : "";
        }

        // بورت فاضي عشوائي، عشان ما يتعارض مع نسخة تانية من التطبيق شغّالة جوا Ubuntu
        static string PickPort()
        {
            TcpListener l = new TcpListener(IPAddress.Loopback, 0);
            l.Start();
            int p = ((IPEndPoint)l.LocalEndpoint).Port;
            l.Stop();
            return p.ToString();
        }

        void StartServer()
        {
            port = PickPort();
            started = false;
            Log("port: " + port);
            string cmd = "cd " + Program.ProjectDir + " && source .venv/bin/activate"
                + " && exec python -u app.py --host 0.0.0.0 --port " + port;
            ProcessStartInfo psi = new ProcessStartInfo(Program.WslExe(), DistroArgs() + "-- bash -lc \"" + cmd + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            server = new Process();
            server.StartInfo = psi;
            server.OutputDataReceived += OnOutput;
            server.ErrorDataReceived += OnOutput;
            server.Start();
            server.BeginOutputReadLine();
            server.BeginErrorReadLine();
        }

        void OnOutput(object sender, DataReceivedEventArgs e)
        {
            if (e.Data == null) return;
            string line = e.Data.Replace("\0", "");
            Log(line);
            if (!started && line.Contains("Running on local URL"))
            {
                startedAt = DateTime.Now;
                started = true;
            }
        }

        void Log(string line)
        {
            lock (output)
            {
                output.AppendLine(line);
                try { File.AppendAllText(logPath, line + Environment.NewLine, Encoding.UTF8); } catch (Exception) { }
            }
        }

        string LastLines(int count)
        {
            StringBuilder keep = new StringBuilder();
            string[] lines;
            lock (output) { lines = output.ToString().Split('\n'); }
            int taken = 0;
            for (int i = lines.Length - 1; i >= 0 && taken < count; i--)
            {
                string l = lines[i].Trim();
                // رسائل TensorFlow التقنية ما بتفيد هون
                if (l.Length == 0 || l.StartsWith("I0000") || l.StartsWith("W0000") || l.Contains("absl::InitializeLog")) continue;
                keep.Insert(0, l + "\n");
                taken++;
            }
            return keep.ToString().Trim();
        }

        void OnReady()
        {
            if (quitting) return;
            ready = true;
            try { File.WriteAllText(Program.UrlFile, url); } catch (Exception) { }
            splash.Close();
            Program.OpenBrowser(url);
            string tip = "Plant Doctor — " + url;
            tray.Text = tip.Length <= 63 ? tip : "Plant Doctor";
            tray.ShowBalloonTip(5000, "Plant Doctor",
                "The app is ready and open in your browser. To close it: right-click the green icon next to the clock → Stop and exit.",
                ToolTipIcon.Info);
            server.EnableRaisingEvents = true;
            server.Exited += delegate { Fail("The app stopped.", true); };
        }

        void Fail(string message, bool showLog)
        {
            if (quitting) return;
            UI(delegate
            {
                if (quitting) return;
                if (!splash.IsDisposed) splash.Hide();
                string text = message;
                if (showLog)
                {
                    string last = LastLines(12);
                    if (last.Length > 0) text += "\n\nLast messages from the app:\n" + last;
                    text += "\n\nFull log: " + logPath;
                }
                MessageBox.Show(text, "Plant Doctor", MessageBoxButtons.OK, MessageBoxIcon.Error,
                    MessageBoxDefaultButton.Button1, MessageBoxOptions.RtlReading | MessageBoxOptions.RightAlign);
                Quit();
            });
        }

        void Quit()
        {
            Quit(true);
        }

        void Quit(bool closeSplash)
        {
            if (quitting) return;
            quitting = true;
            tray.Visible = false;
            if (closeSplash)
            {
                try { if (!splash.IsDisposed) splash.Close(); } catch (Exception) { }
            }
            try { File.Delete(Program.UrlFile); } catch (Exception) { }
            if (proxy != null) proxy.Stop();
            StopServer();
            ExitThread();
        }

        void StopServer()
        {
            if (server == null) return;
            try
            {
                if (server.HasExited) return;
                // سكّرة wsl.exe لحالها ما بتوقف بايثون جوا Ubuntu، فمنوقفه بـ pkill
                ProcessStartInfo psi = new ProcessStartInfo(Program.WslExe(),
                    DistroArgs() + "--exec pkill -f \"app.py --host 0.0.0.0 --port " + port + "\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                using (Process p = Process.Start(psi)) { p.WaitForExit(8000); }
                if (!server.WaitForExit(8000)) server.Kill();
            }
            catch (Exception) { }
        }

        protected override void ExitThreadCore()
        {
            tray.Visible = false;
            tray.Dispose();
            base.ExitThreadCore();
        }
    }

    // وسيط TCP صغير: بيستقبل على 127.0.0.1 وبيمرّر كل البيانات (بالاتجاهين) لعنوان Ubuntu.
    class LocalProxy
    {
        readonly TcpListener listener;
        readonly string targetHost;
        readonly int targetPort;
        public readonly int Port;

        public LocalProxy(string host, int port)
        {
            targetHost = host;
            targetPort = port;
            listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            Port = ((IPEndPoint)listener.LocalEndpoint).Port;
            Thread t = new Thread(AcceptLoop);
            t.IsBackground = true;
            t.Start();
        }

        void AcceptLoop()
        {
            while (true)
            {
                TcpClient client;
                try { client = listener.AcceptTcpClient(); }
                catch (Exception) { return; } // انوقف
                TcpClient c = client;
                Thread t = new Thread(delegate () { Handle(c); });
                t.IsBackground = true;
                t.Start();
            }
        }

        void Handle(TcpClient client)
        {
            TcpClient server = new TcpClient();
            try
            {
                server.Connect(targetHost, targetPort);
                client.NoDelay = true;
                server.NoDelay = true;
                NetworkStream fromBrowser = client.GetStream();
                NetworkStream fromApp = server.GetStream();
                Thread up = new Thread(delegate () { Pump(fromBrowser, fromApp, client, server); });
                up.IsBackground = true;
                up.Start();
                Pump(fromApp, fromBrowser, client, server);
            }
            catch (Exception) { }
            finally
            {
                try { client.Close(); } catch (Exception) { }
                try { server.Close(); } catch (Exception) { }
            }
        }

        static void Pump(Stream from, Stream to, TcpClient a, TcpClient b)
        {
            byte[] buffer = new byte[65536];
            try
            {
                int n;
                while ((n = from.Read(buffer, 0, buffer.Length)) > 0)
                {
                    to.Write(buffer, 0, n);
                    to.Flush();
                }
            }
            catch (Exception) { }
            // واحد من الطرفين سكّر: منسكّر التنين عشان الاتجاه التاني يوقف كمان
            try { a.Close(); } catch (Exception) { }
            try { b.Close(); } catch (Exception) { }
        }

        public void Stop()
        {
            try { listener.Stop(); } catch (Exception) { }
        }
    }

    class SplashForm : Form
    {
        public SplashForm()
        {
            Text = "Plant Doctor";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterScreen;
            ShowInTaskbar = true;
            BackColor = Color.FromArgb(0x2E, 0x7D, 0x32); // نفس أخضر التطبيق
            ClientSize = new Size(440, 300);
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch (Exception) { }

            PictureBox logo = new PictureBox();
            logo.SizeMode = PictureBoxSizeMode.Zoom;
            logo.BackColor = Color.Transparent;
            logo.SetBounds((ClientSize.Width - 150) / 2, 16, 150, 150);
            Stream png = Assembly.GetExecutingAssembly().GetManifestResourceStream("PlantDoctor.splash.png");
            if (png != null) logo.Image = Image.FromStream(png);
            Controls.Add(logo);

            Label title = new Label();
            title.Text = "Plant Doctor";
            title.ForeColor = Color.White;
            title.Font = new Font("Segoe UI", 16f, FontStyle.Bold);
            title.TextAlign = ContentAlignment.MiddleCenter;
            title.SetBounds(0, 172, ClientSize.Width, 36);
            Controls.Add(title);

            Label status = new Label();
            status.Text = "Loading the model... the first start can take a minute";
            status.ForeColor = Color.FromArgb(0xDC, 0xED, 0xC8);
            status.Font = new Font("Segoe UI", 10f);
            status.TextAlign = ContentAlignment.MiddleCenter;
            status.SetBounds(0, 212, ClientSize.Width, 26);
            Controls.Add(status);

            ProgressBar bar = new ProgressBar();
            bar.Style = ProgressBarStyle.Marquee;
            bar.MarqueeAnimationSpeed = 30;
            bar.SetBounds(80, 256, ClientSize.Width - 160, 10);
            Controls.Add(bar);
        }
    }
}
