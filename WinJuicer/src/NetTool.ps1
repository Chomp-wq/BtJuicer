# The engine of «Mi red»: what measures the network, what reads how this PC is connected, the network
# tweaks that are tried before they stay, and the watch that looks for pauses while somebody plays. What a
# person sees (the question, the flow, the verdict, the advice and the history) is in HomeNet.ps1.
#
# Nothing here runs at start-up but the Skip of its tweaks, which is why those only read the registry and
# small files. Everything that can be missing on a PC (wifi, its service, its DLL, a counter) answers $null.

# --- Limits -----------------------------------------------------------------
# None of them comes from a standard: all are our own choice, and no text may present them as a rule.

$script:NetBusyDownMbps = 2.0        # this PC is «using the line» above this, on average, receiving...
$script:NetBusyUpMbps = 1.0          # ...or above this sending. The pings themselves are a few kb/s.
$script:NetHeavyDownMbps = 20.0      # watch: only from here on is this PC to blame for a pause, while its line is not known...
$script:NetHeavyUpMbps = 5.0         # ...or from here on sending. A video is under both
$script:NetHeavyShare = 0.4          # ...and once it is known, from this part of what the line gives
$script:NetLateMs = 10.0             # trial by blocks: an answer this much over the median is late
$script:NetPauseMs = 50.0            # watch: an answer this much over the last minute's median is bad
$script:NetPauseJoinMs = 5000        # watch: bad answers this near belong to the same pause, and a scan this near coincides
$script:NetWatchMinMinutes = 10      # a shorter watch is not compared with another
$script:NetMinPauses = 2             # pauses of one kind before anything is advised or offered: one can be chance
$script:NetPauseSpread = 2.0         # two watches differ by more than chance from this many times what a count of pauses varies by itself
$script:NetPausesToTell = 4          # pauses that had to be expected with a tweak on before saying that it does not help
$script:NetDropDays = 14             # how far back the drops of the cable are counted
$script:NetMinDrops = 3              # drops before anything is said
$script:NetQuietMinutes = 2          # drops this near a start, a sleep or our own restart of the card do not count
$script:NetWeakDbm = -75             # signal at or under this is called weak
$script:NetBadFrames = 5             # frames damaged by the cable during a test before blaming it
$script:NetCableMetric = 10          # interface metric given to the cable: under every automatic one of a wifi

# Cards with a known fault of drops, by the product name Windows shows, which is not translated.
$script:NetDropCards = 'I225|I226|E3100'

# Where the load comes from, in the order they are tried. Urls: separated by spaces, shared out among the
# connections. Every request goes without a token and with the generic agent «WinJuicer»: nothing about the
# person.
# OVHcloud publishes its files for measuring downloads (https://proof.ovh.net/files/). For the upload no
# public alternative was found: without Cloudflare, the person keeps the line busy on their own.
$script:LoadSources = @{
    Down = @(
        @{ Name = 'Cloudflare'; Urls = 'https://speed.cloudflare.com/__down?bytes=25000000 https://t0.speed.cloudflare.com/__down?bytes=25000000 https://t1.speed.cloudflare.com/__down?bytes=25000000 https://t2.speed.cloudflare.com/__down?bytes=25000000 https://t3.speed.cloudflare.com/__down?bytes=25000000' }
        @{ Name = 'OVHcloud'; Urls = 'https://proof.ovh.net/files/100Mb.dat' }
    )
    Up = @(
        @{ Name = 'Cloudflare'; Urls = 'https://t0.speed.cloudflare.com/__up?bytes=10000000 https://t1.speed.cloudflare.com/__up?bytes=10000000 https://t2.speed.cloudflare.com/__up?bytes=10000000 https://t3.speed.cloudflare.com/__up?bytes=10000000' }
    )
}

# Programs that sit between the games and the network. They matter only when measuring, so the automatic
# diagnosis does not list them.
$script:NetworkSuites = @(
    @{ P = 'Killer (Intelligence|Control|Performance|Network)|cFosSpeed|GameFirst|SmartByte'; T = 'Tienes {0}, que reparte la conexión entre tus programas'; D = 'Si algo va lento, repite esta prueba con él cerrado y compara.' }
    @{ P = 'ExitLag|WTFast|NoPing'; T = 'Tienes {0}, que lleva tu partida por otro camino'; D = 'Esta prueba no pasa por ahí. Compara el ping que marca el juego con él y sin él: sólo merece la pena si baja.' }
)

# --- Pings on one clock, and the watch ----------------------------------------
#
# PowerShell cannot time several pings at once to a tenth of a millisecond: it would only notice each answer
# when it looks. Two addresses share the same ticks, so that «bad at home» is told by the same instant being
# bad in both, and not by comparing two totals taken one after the other.
# The watch keeps its state in a static: the window starts it from one runspace and reads it from another.

function Initialize-JuicerNetProbe {
    if ('WinJuicer.NetWatch' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Threading;

namespace WinJuicer {
    // Pings several addresses at the same time: tick n of every address leaves at n * interval. Each address
    // has its own threads, taking turns, so an answer that takes a second does not delay the next tick.
    // In the results NaN is a lost answer and -1 a tick that was not measured (the PC slept, or could not
    // attend to it in time), which is nobody's fault.
    public sealed class NetProbe {
        public const double NotMeasured = -1;
        const double Pending = double.NegativeInfinity;
        static readonly byte[] Body = new byte[32];

        readonly IPAddress[] _to;
        readonly int _interval;
        readonly int _timeout;
        readonly int _count;
        readonly int _giveUp;
        readonly double[][] _ms;
        readonly int[] _done;
        readonly bool[] _answered;
        readonly bool[] _dead;
        readonly object _gate = new object();
        readonly ManualResetEvent _stop = new ManualResetEvent(false);
        readonly Stopwatch _clock = new Stopwatch();
        readonly List<Thread> _threads = new List<Thread>();

        // giveUpAfter: an address without one answer in its first ticks is left alone; 0 never gives up.
        public NetProbe(string[] addresses, int intervalMs, int timeoutMs, int count, int giveUpAfter) {
            if (addresses == null) addresses = new string[0];
            _interval = Math.Max(20, intervalMs);
            _timeout = Math.Max(100, timeoutMs);
            _count = Math.Max(1, count);
            _giveUp = giveUpAfter;
            _to = new IPAddress[addresses.Length];
            _ms = new double[addresses.Length][];
            _done = new int[addresses.Length];
            _answered = new bool[addresses.Length];
            _dead = new bool[addresses.Length];
            for (int a = 0; a < addresses.Length; a++) {
                IPAddress ip;
                // One that is not an address never answers; it does not spoil the others.
                _to[a] = IPAddress.TryParse(addresses[a], out ip) ? ip : null;
                _ms[a] = new double[_count];
                for (int t = 0; t < _count; t++) _ms[a][t] = Pending;
            }
        }

        public void Start() {
            // One thread more than the waits that can overlap: a time-out always runs a little over.
            int turns = (_timeout + _interval - 1) / _interval + 1;
            _clock.Start();
            for (int a = 0; a < _to.Length; a++) {
                for (int k = 0; k < turns && k < _count; k++) {
                    var t = new Thread(Loop, 256 * 1024);
                    t.IsBackground = true;
                    t.Priority = ThreadPriority.AboveNormal;
                    t.Name = "WinJuicer ping";
                    _threads.Add(t);
                    t.Start(new int[] { a, k, turns });
                }
            }
        }

        // Tells the threads to end; each one does as soon as the ping it has in hand is over.
        public void Stop() { _stop.Set(); }

        public bool Running {
            get {
                foreach (var t in _threads) { if (t.IsAlive) return true; }
                return false;
            }
        }

        public long ElapsedMs { get { return _clock.ElapsedMilliseconds; } }

        // The ticks of one address that are over, in order and without gaps.
        public double[] Read(int address) {
            lock (_gate) {
                int n = _dead[address] ? Math.Min(_giveUp, _done[address]) : _done[address];
                var copy = new double[n];
                Array.Copy(_ms[address], copy, n);
                return copy;
            }
        }

        void Write(int address, int tick, double ms) {
            lock (_gate) {
                _ms[address][tick] = ms;
                if (ms >= 0) _answered[address] = true;
                while (_done[address] < _count && !double.IsNegativeInfinity(_ms[address][_done[address]])) _done[address]++;
                if (_giveUp > 0 && !_answered[address] && _done[address] >= _giveUp) _dead[address] = true;
            }
        }

        bool Dead(int address) { lock (_gate) { return _dead[address]; } }

        void Loop(object state) {
            var turn = (int[])state;
            int address = turn[0];
            int late = Math.Max(250, _interval);
            using (var ping = new Ping()) {
                for (int tick = turn[1]; tick < _count; tick += turn[2]) {
                    long due = (long)tick * _interval;
                    long wait = due - _clock.ElapsedMilliseconds;
                    if (_stop.WaitOne(wait > 0 ? (int)Math.Min(wait, int.MaxValue) : 0)) return;
                    if (Dead(address)) return;
                    Write(address, tick, _clock.ElapsedMilliseconds - due > late ? NotMeasured : Once(ping, _to[address], _timeout));
                }
            }
        }

        static double Once(Ping ping, IPAddress to, int timeoutMs) {
            if (to == null) return double.NaN;
            try {
                long from = Stopwatch.GetTimestamp();
                PingReply reply = ping.Send(to, timeoutMs, Body);
                double ms = (Stopwatch.GetTimestamp() - from) * 1000.0 / Stopwatch.Frequency;
                if (reply == null || reply.Status != IPStatus.Success) return double.NaN;
                // Our clock gives the tenths. When it says much more than Windows, what was slow is this PC.
                if (Math.Abs(ms - reply.RoundtripTime) > 2) ms = reply.RoundtripTime;
                return Math.Round(ms, 1);
            } catch (Exception) {
                return double.NaN;
            }
        }

        // Milliseconds until an address accepts a connection, or NaN. No data is sent: it is closed at once.
        public static double Connect(string address, int port, int timeoutMs) {
            IPAddress ip;
            if (!IPAddress.TryParse(address, out ip)) return double.NaN;
            try {
                using (var s = new Socket(ip.AddressFamily, SocketType.Stream, ProtocolType.Tcp)) {
                    long from = Stopwatch.GetTimestamp();
                    IAsyncResult r = s.BeginConnect(ip, port, null, null);
                    if (!r.AsyncWaitHandle.WaitOne(timeoutMs)) return double.NaN;
                    double ms = (Stopwatch.GetTimestamp() - from) * 1000.0 / Stopwatch.Frequency;
                    s.EndConnect(r);
                    return Math.Round(ms, 1);
                }
            } catch (Exception) {
                return double.NaN;
            }
        }
    }

    public static class NetMath {
        static bool Answered(double ms) { return ms >= 0 && !double.IsNaN(ms); }

        static void Put(List<double> sorted, double ms) {
            if (!Answered(ms)) return;
            int at = sorted.BinarySearch(ms);
            sorted.Insert(at < 0 ? ~at : at, ms);
        }

        static void Take(List<double> sorted, double ms) {
            if (!Answered(ms)) return;
            int at = sorted.BinarySearch(ms);
            if (at >= 0) sorted.RemoveAt(at);
        }

        static double Middle(List<double> sorted) {
            int n = sorted.Count;
            return n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
        }

        // The ticks lost, or more than overMs above the median of the window ticks before each one (of the
        // first window, for those in it). In C# because a watch of three hours has forty thousand of them.
        public static int[] Late(double[] series, int window, double overMs) {
            var late = new List<int>();
            if (series == null) return late.ToArray();
            window = Math.Max(1, window);
            var sorted = new List<double>();
            for (int i = 0; i < window && i < series.Length; i++) Put(sorted, series[i]);
            for (int t = 0; t < series.Length; t++) {
                if (t > window) { Take(sorted, series[t - window - 1]); Put(sorted, series[t - 1]); }
                double ms = series[t];
                if (double.IsNaN(ms)) { late.Add(t); continue; }
                if (ms < 0 || sorted.Count == 0) continue;
                if (ms > Middle(sorted) + overMs) late.Add(t);
            }
            return late.ToArray();
        }

        public static bool AnyAnswer(double[] series) {
            if (series == null) return false;
            foreach (double ms in series) { if (Answered(ms)) return true; }
            return false;
        }
    }

    public sealed class NetWatchReading {
        public bool Running;
        public DateTime Started;
        public int IntervalMs;
        public long ElapsedMs;
        public string[] Addresses;
        // The adapter it was started on: whoever ends it may be on another network by then.
        public string Adapter;
        public double[][] Series;
        // The counters of the adapter, once a second: when (ms since the start), received, sent.
        public long[] ByteMs;
        public long[] BytesIn;
        public long[] BytesOut;
        // When a search for wifi networks ended (ms since the start), and whether Windows agreed to tell.
        public long[] Scans;
        public bool ScansHeard;
    }

    // «Vigilar mientras juego». One at a time, in background threads: it ends by itself at maxMs, or with
    // the process. What it saw can still be read afterwards.
    public static class NetWatch {
        delegate void Notice(IntPtr data, IntPtr context);

        [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(int version, IntPtr reserved, out int negotiated, out IntPtr handle);
        [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr handle, IntPtr reserved);
        [DllImport("wlanapi.dll")] static extern int WlanRegisterNotification(IntPtr handle, int source, bool ignoreDuplicate, Notice callback, IntPtr context, IntPtr reserved, out int previous);

        sealed class Session {
            public NetProbe Probe;
            public DateTime Started;
            public int IntervalMs;
            public int MaxMs;
            public string[] Addresses;
            public string AdapterText;
            public Guid Adapter;
            public IntPtr Wlan = IntPtr.Zero;
            public bool Heard;
            public long EndMs = -1;
            public readonly ManualResetEvent Stop = new ManualResetEvent(false);
            public readonly List<long> ByteMs = new List<long>();
            public readonly List<long> BytesIn = new List<long>();
            public readonly List<long> BytesOut = new List<long>();
            public readonly List<long> Scans = new List<long>();
        }

        static readonly object Gate = new object();
        // Static, or the garbage collector would take it away while Windows still calls it.
        static readonly Notice OnNotice = Hear;
        static volatile Session _now;

        public static void Start(string[] addresses, int intervalMs, int maxMs, string adapter) {
            Stop();
            var s = new Session();
            s.Addresses = addresses == null ? new string[0] : addresses;
            s.IntervalMs = Math.Max(100, intervalMs);
            s.MaxMs = Math.Max(1000, maxMs);
            s.AdapterText = adapter == null ? "" : adapter;
            Guid id;
            s.Adapter = Guid.TryParse(s.AdapterText, out id) ? id : Guid.Empty;
            // It never gives up on an address: the network may come back.
            s.Probe = new NetProbe(s.Addresses, s.IntervalMs, 1000, s.MaxMs / s.IntervalMs, 0);
            s.Started = DateTime.Now;
            // Seen by the others only once all its threads are there.
            s.Probe.Start();
            _now = s;
            var side = new Thread(Side, 256 * 1024);
            side.IsBackground = true;
            side.Name = "WinJuicer vigilancia";
            side.Start(s);
        }

        public static void Stop() {
            Session s = _now;
            if (s == null) return;
            s.Stop.Set();
            s.Probe.Stop();
        }

        public static NetWatchReading Read() {
            Session s = _now;
            if (s == null) return null;
            var r = new NetWatchReading();
            r.Running = !s.Stop.WaitOne(0) && s.Probe.Running;
            r.Started = s.Started;
            r.IntervalMs = s.IntervalMs;
            r.Addresses = s.Addresses;
            r.Adapter = s.AdapterText;
            r.Series = new double[s.Addresses.Length][];
            for (int a = 0; a < s.Addresses.Length; a++) r.Series[a] = s.Probe.Read(a);
            lock (Gate) {
                r.ElapsedMs = s.EndMs >= 0 ? s.EndMs : s.Probe.ElapsedMs;
                r.ByteMs = s.ByteMs.ToArray();
                r.BytesIn = s.BytesIn.ToArray();
                r.BytesOut = s.BytesOut.ToArray();
                r.Scans = s.Scans.ToArray();
                r.ScansHeard = s.Heard;
            }
            return r;
        }

        static void Side(object state) {
            var s = (Session)state;
            Listen(s);
            NetworkInterface card = null;
            while (true) {
                long now = s.Probe.ElapsedMs;
                try {
                    if (card == null) card = Find(s.AdapterText);
                    if (card != null) {
                        IPInterfaceStatistics b = card.GetIPStatistics();
                        lock (Gate) { s.ByteMs.Add(now); s.BytesIn.Add(b.BytesReceived); s.BytesOut.Add(b.BytesSent); }
                    }
                } catch (Exception) {
                    card = null;
                }
                if (now >= s.MaxMs) { s.Probe.Stop(); s.Stop.Set(); }
                if (s.Stop.WaitOne(1000)) break;
            }
            lock (Gate) { s.EndMs = Math.Min(s.Probe.ElapsedMs, s.MaxMs); }
            // Outside the lock: closing waits for a call that may be waiting for it.
            if (s.Wlan != IntPtr.Zero) { try { WlanCloseHandle(s.Wlan, IntPtr.Zero); } catch (Exception) { } }
        }

        public static NetworkInterface Find(string adapter) {
            if (string.IsNullOrEmpty(adapter)) return null;
            foreach (NetworkInterface n in NetworkInterface.GetAllNetworkInterfaces()) {
                if (string.Equals(n.Id, adapter, StringComparison.OrdinalIgnoreCase)) return n;
            }
            return null;
        }

        // The end of every search for networks, whoever asked for it. Source 8 is the ACM's, the one Windows
        // gives without the permission for the location.
        static void Listen(Session s) {
            try {
                int version;
                IntPtr h;
                if (WlanOpenHandle(2, IntPtr.Zero, out version, out h) != 0) return;
                int previous;
                if (WlanRegisterNotification(h, 8, false, OnNotice, IntPtr.Zero, IntPtr.Zero, out previous) != 0) { WlanCloseHandle(h, IntPtr.Zero); return; }
                s.Wlan = h;
                lock (Gate) { s.Heard = true; }
            } catch (Exception) {
                // No wlanapi.dll: a PC without wifi.
            }
        }

        // WLAN_NOTIFICATION_DATA: source at 0, code at 4, the adapter's GUID at 8. Codes 7 and 8: a search
        // for networks ended, well or not. It arrives on a thread of Windows'.
        static void Hear(IntPtr data, IntPtr context) {
            try {
                Session s = _now;
                if (s == null || data == IntPtr.Zero || Marshal.ReadInt32(data, 0) != 8) return;
                int code = Marshal.ReadInt32(data, 4);
                if (code != 7 && code != 8) return;
                var id = (Guid)Marshal.PtrToStructure(new IntPtr(data.ToInt64() + 8), typeof(Guid));
                if (s.Adapter != Guid.Empty && id != s.Adapter) return;
                lock (Gate) { s.Scans.Add(s.Probe.ElapsedMs); }
            } catch (Exception) {
                // An exception here would end the process.
            }
        }
    }
}
'@
}

# --- Keeping the line busy ------------------------------------------------------
#
# Downloads or uploads as much as the line gives, for as long as the pings need it busy, and throws it away.

function Initialize-JuicerLineLoad {
    if ('WinJuicer.LineLoad' -as [type]) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace WinJuicer {
    // One load at a time, its state in a static as the watch's. The sources are tried in order: the next one
    // when no connection has carried data within some seconds, or when all of them have failed.
    // It stops by itself at maxBytes (of all the sources together) or maxMs after the first data.
    public static class LineLoad {
        const int Connections = 8;
        const int Block = 64 * 1024;
        // The first source also pays for what Windows does only once (its proxy, the name, the first TLS).
        const int FirstDataMs = 4000;
        const int NextDataMs = 3000;
        const long UploadBytes = 10000000;
        // An answer shorter than this is not the file asked for (a sign-in page, an error said nicely).
        const long ShortestBody = 1000000;

        sealed class Run {
            public bool Up;
            public string[] Names;
            public string[] Urls;
            public long MaxBytes;
            public int MaxMs;
            public long Bytes;
            public volatile string Source = "";
            public volatile string Error = "";
            public volatile bool Ended;
            public readonly CancellationTokenSource Cancel = new CancellationTokenSource();
            public bool Full { get { return Interlocked.Read(ref Bytes) >= MaxBytes; } }
        }

        sealed class Attempt {
            public Run Run;
            public string[] Urls;
            public HttpClient Client;
            public CancellationToken Token;
            public long Bytes;
            public int Alive;
            public volatile string Error = "";
            public readonly List<IDisposable> Open = new List<IDisposable>();
            public void Count(int n) { Interlocked.Add(ref Run.Bytes, n); Interlocked.Add(ref Bytes, n); }
        }

        static readonly object Gate = new object();
        static Run _now;

        public static bool Running { get { Run r = _now; return r != null && !r.Ended; } }
        public static long Bytes { get { Run r = _now; return r == null ? 0 : Interlocked.Read(ref r.Bytes); } }
        public static string Source { get { Run r = _now; return r == null ? "" : r.Source; } }
        public static string Error { get { Run r = _now; return r == null ? "" : r.Error; } }

        // urls[i]: the addresses of names[i], separated by spaces.
        public static void Start(bool up, string[] names, string[] urls, long maxBytes, int maxMs) {
            lock (Gate) {
                Stop();
                var r = new Run();
                r.Up = up;
                r.Names = names;
                r.Urls = urls;
                r.MaxBytes = Math.Max(1, maxBytes);
                r.MaxMs = Math.Max(100, maxMs);
                _now = r;
                var t = new Thread(Drive);
                t.IsBackground = true;
                t.Name = "WinJuicer carga";
                t.Start(r);
            }
        }

        public static void Stop() {
            Run r = _now;
            if (r == null) return;
            r.Ended = true;
            try { r.Cancel.Cancel(); } catch (AggregateException) { }
        }

        static void Drive(object state) {
            var r = (Run)state;
            try {
                for (int i = 0; i < r.Names.Length; i++) {
                    if (r.Cancel.IsCancellationRequested || r.Full || Try(r, i)) break;
                }
            } catch (Exception e) {
                r.Error = e.GetBaseException().Message;
            } finally {
                r.Ended = true;
            }
        }

        // True when this source kept the line busy until the end, so that no other is needed.
        static bool Try(Run r, int index) {
            var a = new Attempt();
            a.Run = r;
            a.Urls = r.Urls[index].Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            var stop = CancellationTokenSource.CreateLinkedTokenSource(r.Cancel.Token);
            a.Token = stop.Token;
            var handler = new HttpClientHandler();
            handler.UseCookies = false;
            a.Client = new HttpClient(handler);
            a.Client.Timeout = Timeout.InfiniteTimeSpan;
            a.Client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "WinJuicer");
            a.Client.DefaultRequestHeaders.ExpectContinue = false;
            a.Alive = Connections;
            for (int i = 0; i < Connections; i++) {
                var t = new Thread(Carry);
                t.IsBackground = true;
                t.Name = "WinJuicer carga " + i;
                t.Start(new object[] { a, i });
            }
            bool flowing = false;
            bool good = false;
            int patience = index == 0 ? FirstDataMs : NextDataMs;
            var clock = Stopwatch.StartNew();
            while (true) {
                if (r.Cancel.Token.WaitHandle.WaitOne(20) || r.Full) { good = true; break; }
                if (!flowing && Interlocked.Read(ref a.Bytes) > 0) {
                    flowing = true;
                    r.Source = r.Names[index];
                    r.Error = "";
                    clock = Stopwatch.StartNew();
                }
                if (Interlocked.CompareExchange(ref a.Alive, 0, 0) == 0) break;
                if (flowing && clock.ElapsedMilliseconds >= r.MaxMs) { good = true; break; }
                if (!flowing && clock.ElapsedMilliseconds >= patience) break;
            }
            if (good) {
                // A small load on a fast line is over before the loop above sees it start.
                if (Interlocked.Read(ref a.Bytes) > 0) r.Source = r.Names[index];
                r.Error = "";
                r.Ended = true;
            } else {
                r.Source = "";
                r.Error = a.Error.Length > 0 ? a.Error : "sin respuesta";
            }
            Close(a, stop);
            return good;
        }

        // The connections end by themselves on seeing the cancellation; one stuck waiting for data does not
        // see it, and has its answer taken away.
        static void Close(Attempt a, CancellationTokenSource stop) {
            try { stop.Cancel(); } catch (AggregateException) { }
            for (int i = 0; i < 25 && Interlocked.CompareExchange(ref a.Alive, 0, 0) > 0; i++) Thread.Sleep(20);
            IDisposable[] open;
            lock (a.Open) { open = a.Open.ToArray(); a.Open.Clear(); }
            foreach (IDisposable d in open) { try { d.Dispose(); } catch (Exception) { } }
            try { a.Client.Dispose(); } catch (Exception) { }
        }

        static void Carry(object state) {
            var args = (object[])state;
            var a = (Attempt)args[0];
            int next = (int)args[1];
            try {
                var buffer = new byte[Block];
                while (!a.Token.IsCancellationRequested && !a.Run.Full) {
                    string url = a.Urls[next % a.Urls.Length];
                    next++;
                    long carried = a.Run.Up ? Upload(a, url) : Download(a, url, buffer);
                    if (carried < 0) return;
                    if (carried < ShortestBody && !a.Token.IsCancellationRequested && !a.Run.Full) { a.Error = "respuesta demasiado corta"; return; }
                }
            } catch (Exception e) {
                if (!a.Token.IsCancellationRequested && !a.Run.Full) a.Error = e.GetBaseException().Message;
            } finally {
                Interlocked.Decrement(ref a.Alive);
            }
        }

        // Bytes of one request, or -1 when the server refused it.
        static long Download(Attempt a, string url, byte[] buffer) {
            using (var ask = new HttpRequestMessage(HttpMethod.Get, url))
            using (var answer = a.Client.SendAsync(ask, HttpCompletionOption.ResponseHeadersRead, a.Token).GetAwaiter().GetResult()) {
                if (!answer.IsSuccessStatusCode) { a.Error = "HTTP " + (int)answer.StatusCode; return -1; }
                long total = 0;
                lock (a.Open) { a.Open.Add(answer); }
                using (var body = answer.Content.ReadAsStreamAsync().GetAwaiter().GetResult()) {
                    int got;
                    while (!a.Token.IsCancellationRequested && !a.Run.Full && (got = body.Read(buffer, 0, buffer.Length)) > 0) { total += got; a.Count(got); }
                }
                lock (a.Open) { a.Open.Remove(answer); }
                return total;
            }
        }

        static long Upload(Attempt a, string url) {
            using (var ask = new HttpRequestMessage(HttpMethod.Post, url)) {
                var body = new Noise(a);
                ask.Content = body;
                using (var answer = a.Client.SendAsync(ask, HttpCompletionOption.ResponseHeadersRead, a.Token).GetAwaiter().GetResult()) {
                    if (!answer.IsSuccessStatusCode) { a.Error = "HTTP " + (int)answer.StatusCode; return -1; }
                    return body.Sent;
                }
            }
        }

        // What is uploaded: random, or something on the way could compress it.
        sealed class Noise : HttpContent {
            static readonly byte[] Data = Make();
            readonly Attempt _a;
            public long Sent;

            public Noise(Attempt a) { _a = a; }

            static byte[] Make() {
                var b = new byte[Block];
                new Random().NextBytes(b);
                return b;
            }

            protected override bool TryComputeLength(out long length) { length = UploadBytes; return true; }

            protected override Task SerializeToStreamAsync(Stream stream, TransportContext context) { return Send(stream); }

            async Task Send(Stream stream) {
                while (Sent < UploadBytes) {
                    if (_a.Token.IsCancellationRequested || _a.Run.Full) throw new OperationCanceledException();
                    int n = (int)Math.Min(UploadBytes - Sent, Data.Length);
                    await stream.WriteAsync(Data, 0, n, _a.Token).ConfigureAwait(false);
                    Sent += n;
                    _a.Count(n);
                }
            }
        }
    }
}
'@
    # Windows PowerShell only references System.dll by itself; PowerShell 7 references everything, and
    # naming one there would leave out the rest.
    if ($PSVersionTable.PSVersion.Major -lt 6) { Add-Type -TypeDefinition $code -ReferencedAssemblies 'System.Net.Http' } else { Add-Type -TypeDefinition $code }
}

# --- The wifi, as Windows sees it ---------------------------------------------------
#
# wlanapi.dll, only with what works without the permission for the location, which Win Juicer's own
# «Desactivar la ubicación» takes away: https://learn.microsoft.com/en-us/windows/win32/nativewifi/wi-fi-access-location-changes
# The name of the network and the address of the access point are never read.

function Initialize-JuicerWlan {
    if ('WinJuicer.Wlan' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WinJuicer {
    public sealed class WlanReading {
        public const int Unknown = int.MinValue;
        public int FreqMHz = Unknown;
        public int Channel = Unknown;
        public int WidthMHz = Unknown;
        public int Dbm = Unknown;
        public int Quality = Unknown;
        public int RxKbps = Unknown;
        public int TxKbps = Unknown;
        public int Phy = Unknown;
    }

    public static class Wlan {
        [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(int version, IntPtr reserved, out int negotiated, out IntPtr handle);
        [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr handle, IntPtr reserved);
        [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr handle, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll")] static extern int WlanQueryInterface(IntPtr handle, ref Guid adapter, int opcode, IntPtr reserved, out int size, out IntPtr data, out int kind);
        [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr memory);

        // WLAN_INTF_OPCODE, wlanapi.h.
        const int CurrentConnection = 7;
        const int ChannelNumber = 8;
        const int RealtimeQuality = 19;
        const int Rssi = 0x10000102;
        // Windows 11 24H2: from here on CurrentConnection asks for the permission for the location.
        const int LocationBuild = 26100;

        // Null without the service, or when that adapter is not connected to a wifi. adapter: its GUID, or
        // empty for the first one that is connected.
        public static WlanReading Read(string adapter, int build) {
            int version;
            IntPtr h;
            if (WlanOpenHandle(2, IntPtr.Zero, out version, out h) != 0) return null;
            try {
                Guid id;
                if (!FindConnected(h, adapter, out id)) return null;
                var r = new WlanReading();
                if (!ParseRealtime(Query(h, id, RealtimeQuality), r) && build < LocationBuild) ParseConnection(Query(h, id, CurrentConnection), r);
                ParseChannel(Query(h, id, ChannelNumber), r);
                if (r.Dbm == WlanReading.Unknown) ParseRssi(Query(h, id, Rssi), r);
                // Microsoft's own scale: 0 is -100 dBm and 100 is -50.
                if (r.Dbm == WlanReading.Unknown && r.Quality != WlanReading.Unknown) r.Dbm = r.Quality / 2 - 100;
                return r;
            } finally {
                WlanCloseHandle(h, IntPtr.Zero);
            }
        }

        // WLAN_INTERFACE_INFO_LIST: how many (4), index (4), and from 8 on 532 bytes each: GUID (16),
        // description (512) and state (4), which is 1 when connected.
        static bool FindConnected(IntPtr h, string adapter, out Guid id) {
            id = Guid.Empty;
            Guid want;
            if (!Guid.TryParse(adapter == null ? "" : adapter, out want)) want = Guid.Empty;
            IntPtr list;
            if (WlanEnumInterfaces(h, IntPtr.Zero, out list) != 0 || list == IntPtr.Zero) return false;
            try {
                int n = Marshal.ReadInt32(list, 0);
                for (int i = 0; i < n; i++) {
                    var item = new IntPtr(list.ToInt64() + 8 + 532L * i);
                    var g = (Guid)Marshal.PtrToStructure(item, typeof(Guid));
                    if (Marshal.ReadInt32(item, 528) != 1 || (want != Guid.Empty && g != want)) continue;
                    id = g;
                    return true;
                }
                return false;
            } finally {
                WlanFreeMemory(list);
            }
        }

        // The answer copied out with the size Windows gives, so that nothing is ever read past it.
        static byte[] Query(IntPtr h, Guid id, int opcode) {
            int size;
            IntPtr data;
            int kind;
            if (WlanQueryInterface(h, ref id, opcode, IntPtr.Zero, out size, out data, out kind) != 0 || data == IntPtr.Zero) return null;
            try {
                var b = new byte[Math.Max(0, size)];
                Marshal.Copy(data, b, 0, b.Length);
                return b;
            } finally {
                WlanFreeMemory(data);
            }
        }

        static int Percent(int v) { return v >= 0 && v <= 100 ? v : WlanReading.Unknown; }
        static int Signal(int v) { return v >= -120 && v < 0 ? v : WlanReading.Unknown; }
        static int Rate(int v) { return v > 0 ? v : WlanReading.Unknown; }
        // The page calls the field «Mhz» and describes it in kHz.
        static int MHz(int v) { return v > 100000 ? v / 1000 : v; }

        // WLAN_REALTIME_CONNECTION_QUALITY: phy (0), quality (4), rates (8 and 12), MLO (16), number of links
        // (20), and the first link from 24: its id (24), frequency (28), width (32) and signal (36).
        public static bool ParseRealtime(byte[] b, WlanReading r) {
            if (b == null || b.Length < 24) return false;
            r.Phy = BitConverter.ToInt32(b, 0);
            r.Quality = Percent(BitConverter.ToInt32(b, 4));
            r.RxKbps = Rate(BitConverter.ToInt32(b, 8));
            r.TxKbps = Rate(BitConverter.ToInt32(b, 12));
            if (BitConverter.ToInt32(b, 20) < 1 || b.Length < 40) return true;
            int f = MHz(BitConverter.ToInt32(b, 28));
            if (f >= 2400 && f <= 7125) r.FreqMHz = f;
            int w = BitConverter.ToInt32(b, 32);
            if (w >= 20000) w = w / 1000;
            if (w == 20 || w == 40 || w == 80 || w == 160 || w == 320) r.WidthMHz = w;
            r.Dbm = Signal(BitConverter.ToInt32(b, 36));
            return true;
        }

        // WLAN_CONNECTION_ATTRIBUTES: state (4), mode (4), profile name (512); the association from 520: the
        // network's name (36), type (4), access point (6, and 2 of padding), and then phy (568), index (572),
        // quality (576) and rates (580 and 584). The names in between are not looked at.
        public static bool ParseConnection(byte[] b, WlanReading r) {
            if (b == null || b.Length < 588) return false;
            r.Phy = BitConverter.ToInt32(b, 568);
            r.Quality = Percent(BitConverter.ToInt32(b, 576));
            r.RxKbps = Rate(BitConverter.ToInt32(b, 580));
            r.TxKbps = Rate(BitConverter.ToInt32(b, 584));
            return true;
        }

        public static bool ParseChannel(byte[] b, WlanReading r) {
            if (b == null || b.Length < 4) return false;
            int c = BitConverter.ToInt32(b, 0);
            if (c < 1 || c > 233) return false;
            r.Channel = c;
            return true;
        }

        public static bool ParseRssi(byte[] b, WlanReading r) {
            if (b == null || b.Length < 4) return false;
            r.Dbm = Signal(BitConverter.ToInt32(b, 0));
            return r.Dbm != WlanReading.Unknown;
        }
    }
}
'@
}

# Whether Windows has the connection marked as metered.
function Initialize-JuicerNetCost {
    if ('WinJuicer.NetCost' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WinJuicer {
    // netlistmgr.h. Only the first method is used; the others keep their place in the table.
    [ComImport, Guid("DCB00008-570F-4A9B-8D69-199FDBA5723B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface INetworkCostManager {
        void GetCost(out uint cost, IntPtr destination);
        void GetDataPlanStatus(IntPtr status, IntPtr destination);
        void SetDestinationAddresses(uint length, IntPtr destinations, short append);
    }

    [ComImport, Guid("DCB00C01-570F-4A9B-8D69-199FDBA5723B")]
    class NetworkListManager { }

    public static class NetCost {
        // NLM_CONNECTION_COST of the way to the internet: the low 16 bits are the kind (1 unrestricted, 2 a
        // fixed allowance, 4 by the byte, 0 not known), the high ones its flags.
        public static int Get() {
            object manager = new NetworkListManager();
            try {
                uint cost;
                ((INetworkCostManager)manager).GetCost(out cost, IntPtr.Zero);
                return (int)(cost & 0xFFFF);
            } finally {
                Marshal.ReleaseComObject(manager);
            }
        }
    }
}
'@
}

# --- Reading this PC -------------------------------------------------------------------

# How one family (IPv4 or IPv6) of an adapter leaves for the internet, or $null when it has no way out by it
# (a cable to a printer or a NAS). Interface and Route are the two metrics Windows adds to choose.
function Get-WinLinkFamily {
    param([int]$IfIndex, [string]$Family)
    $prefix = if ($Family -eq 'IPv6') { '::/0' } else { '0.0.0.0/0' }
    $r = @(Get-NetRoute -InterfaceIndex $IfIndex -DestinationPrefix $prefix -ErrorAction SilentlyContinue | Where-Object { $_ } | Sort-Object { [int64]$_.RouteMetric }) | Select-Object -First 1
    if (-not $r) { return $null }
    $nic = Get-NetIPInterface -InterfaceIndex $IfIndex -AddressFamily $Family -ErrorAction SilentlyContinue | Select-Object -First 1
    @{
        Gateway = [string]$r.NextHop; Route = [int]$r.RouteMetric
        Interface = $(if ($nic) { [int]$nic.InterfaceMetric } else { $null }); Auto = $(if ($nic) { [string]$nic.AutomaticMetric -eq 'Enabled' } else { $null })
    }
}

# The connected physical adapters with everything «Mi red» needs to know. What cannot be read is $null in its
# field, and an adapter that fails does not take the others with it.
function Get-WinNetLinks {
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })) {
        try {
            $wireless = [int]$a.NdisPhysicalMedium -eq 9
            $link = @{
                Guid = [string]$a.InterfaceGuid; Name = [string]$a.Name; Description = [string]$a.InterfaceDescription; IfIndex = [int]$a.ifIndex
                Wireless = $wireless; Usb = ([string]$a.PnPDeviceID -like 'USB\*'); Mobile = $false; LinkSpeed = [int64]$a.ReceiveLinkSpeed
                MaxLinkMbps = $null; FullDuplex = $null; SpeedForced = $null; V4 = $null; V6 = $null
            }
            if (-not $wireless) {
                if ($null -ne $a.FullDuplex) { $link.FullDuplex = [bool]$a.FullDuplex }
                try {
                    $speed = Get-WinNicProp $link.Guid '*SpeedDuplex'
                    if ($speed) { $link.MaxLinkMbps = ConvertTo-JuicerMaxLinkMbps $speed.Valid; $link.SpeedForced = ConvertTo-JuicerLong $speed.Value }
                } catch { Write-Verbose "Sin propiedades de $($link.Name): $_" }
            }
            foreach ($family in 'IPv4', 'IPv6') {
                try { $link[$(if ($family -eq 'IPv4') { 'V4' } else { 'V6' })] = Get-WinLinkFamily $link.IfIndex $family } catch { Write-Verbose "Sin ruta $family de $($link.Name): $_" }
            }
            # A phone by cable (its driver), a SIM inside the PC (the medium), or an iPhone sharing its data by
            # wifi, which always has this address.
            $link.Mobile = [int]$a.NdisPhysicalMedium -eq 8 -or [string]$a.DriverFileName -match '^(rndis|usbrndis|netaapl)' -or ($link.V4 -and $link.V4.Gateway -eq '172.20.10.1')
            [void]$out.Add($link)
        } catch {
            Write-Verbose "Adaptador ilegible: $_"
        }
    }
    , $out.ToArray()
}

# The network cards as their drivers describe themselves in the registry: fast, and in the same words in every
# language. Every wired card that offers this setting: @{ Guid; Description; Value; Valid; Default }, texts. A
# card taken out stays listed: LinkUp tells it.
function Get-WinNicProps {
    param([string]$Keyword)
    $out = New-Object System.Collections.ArrayList
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    try {
        $class = $base.OpenSubKey('SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}')
        if ($null -eq $class) { return , @() }
        foreach ($n in @($class.GetSubKeyNames() | Where-Object { $_ -match '^\d{4}$' })) {
            $card = $null
            $offer = $null
            try {
                $card = $class.OpenSubKey($n)
                # Wired (6 is Ethernet) and physical (NCF_PHYSICAL).
                if ($null -eq $card -or [int]$card.GetValue('*IfType', 0) -ne 6 -or ([int]$card.GetValue('Characteristics', 0) -band 4) -eq 0) { continue }
                $offer = $card.OpenSubKey("Ndi\Params\$Keyword")
                if ($null -eq $offer) { continue }
                $choices = $card.OpenSubKey("Ndi\Params\$Keyword\Enum")
                $valid = @(if ($choices) { $choices.GetValueNames() | Where-Object { $_ -ne '' }; $choices.Dispose() })
                $default = [string]$offer.GetValue('default', '')
                $value = [string]$card.GetValue($Keyword, $default)
                [void]$out.Add(@{ Guid = [string]$card.GetValue('NetCfgInstanceId', ''); Description = [string]$card.GetValue('DriverDesc', ''); Value = $value; Valid = $valid; Default = $default })
            } catch {
                Write-Verbose "Tarjeta $n ilegible: $_"
            } finally {
                if ($offer) { $offer.Dispose() }
                if ($card) { $card.Dispose() }
            }
        }
        $class.Dispose()
    } finally {
        $base.Dispose()
    }
    , $out.ToArray()
}

# One setting of one card: @{ Value; Valid; Default }, or $null when the card or the setting is not there.
function Get-WinNicProp {
    param([string]$Guid, [string]$Keyword)
    $cards = Get-WinNicProps $Keyword
    foreach ($c in $cards) { if ($c.Guid -eq $Guid) { return @{ Value = $c.Value; Valid = $c.Valid; Default = $c.Default } } }
    $null
}

# Changes a setting of the driver, which restarts the card: whoever calls says so first.
function Set-WinNicProp {
    param([string]$Guid, [string]$Keyword, [string]$Value)
    $a = Get-NetAdapter -ErrorAction Stop | Where-Object { [string]$_.InterfaceGuid -eq $Guid } | Select-Object -First 1
    if (-not $a) { throw (New-Object System.Management.Automation.ItemNotFoundException "No encuentro el adaptador $Guid.") }
    # By the object and not by its keyword, which starts with a * and would be read as a pattern.
    $p = Get-NetAdapterAdvancedProperty -Name ([WildcardPattern]::Escape($a.Name)) -AllProperties -ErrorAction Stop | Where-Object { [string]$_.RegistryKeyword -eq $Keyword } | Select-Object -First 1
    if (-not $p) { throw "El driver de $($a.Name) no deja cambiar «$Keyword» desde aquí." }
    Set-NetAdapterAdvancedProperty -InputObject $p -RegistryValue $Value -ErrorAction Stop
}

# Whether an adapter has a link now; $null when it is not there (taken out, disabled, or restarting).
function Test-WinLinkUp {
    param([string]$Guid)
    foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ([string]$n.Id -eq $Guid) { return ([string]$n.OperationalStatus -eq 'Up') }
    }
    $null
}

# The wifi adapters connected now, by GUID.
function Get-WinWifiLinks {
    , @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object { [string]$_.NetworkInterfaceType -eq 'Wireless80211' -and [string]$_.OperationalStatus -eq 'Up' } | ForEach-Object { [string]$_.Id })
}

# The metric of an adapter in one family: its own number, or back to the one Windows works out.
function Set-WinLinkMetric {
    param([string]$Guid, [string]$Family, [int]$Metric, [bool]$Auto)
    $a = Get-NetAdapter -ErrorAction Stop | Where-Object { [string]$_.InterfaceGuid -eq $Guid } | Select-Object -First 1
    if (-not $a) { throw (New-Object System.Management.Automation.ItemNotFoundException "No encuentro el adaptador $Guid.") }
    if ($Auto) {
        Set-NetIPInterface -InterfaceIndex $a.ifIndex -AddressFamily $Family -AutomaticMetric Enabled -ErrorAction Stop
    } else {
        Set-NetIPInterface -InterfaceIndex $a.ifIndex -AddressFamily $Family -AutomaticMetric Disabled -InterfaceMetric $Metric -ErrorAction Stop
    }
}

# The wifi's power saving in a plan, 'AC' or 'DC'; $null when it cannot be read (the plan is gone).
function Get-WinWifiPowerIndex {
    param([string]$Plan, [string]$Side)
    try {
        Initialize-JuicerNative
        $n = [WinJuicer.Native]::ReadPowerIndex($Plan, $script:WifiPowerGroup, $script:WifiPowerSetting, ($Side -ne 'DC'))
        if ($n -lt 0) { return $null }
        $n
    } catch {
        Write-Verbose "Sin el ahorro del wifi: $_"
        $null
    }
}

# What an adapter has received and sent since it started, and the frames that arrived damaged.
function Get-WinNetBytes {
    param([string]$Guid)
    if (-not $Guid) { return $null }
    try {
        foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ([string]$n.Id -ne $Guid) { continue }
            $s = $n.GetIPStatistics()
            return @{ In = [int64]$s.BytesReceived; Out = [int64]$s.BytesSent; InErrors = [int64]$s.IncomingPacketsWithErrors }
        }
    } catch {
        Write-Verbose "Sin contadores de ${Guid}: $_"
    }
    $null
}

# Whether Windows itself is downloading (updates, the Store); $null when it cannot be told in five seconds.
function Test-WinDownloading {
    $ps = [powershell]::Create()
    try {
        [void]$ps.AddScript("@(Get-DeliveryOptimizationStatus -ErrorAction Stop | Where-Object { [string]`$_.Status -eq 'Downloading' }).Count")
        $task = $ps.BeginInvoke()
        if (-not $task.AsyncWaitHandle.WaitOne(5000)) {
            [void]$ps.BeginStop($null, $null)
            return $null
        }
        $n = @($ps.EndInvoke($task))
        $ps.Dispose()
        if ($n.Count -eq 0) { return $null }
        [int]$n[0] -gt 0
    } catch {
        Write-Verbose "Sin datos de las descargas de Windows: $_"
        $null
    }
}

# The pings of several addresses on the same ticks: @{ address = array of ms, $null for a lost one }. An
# address silent in its first five is left alone with those five.
function Invoke-WinPingPair {
    param([string[]]$Addresses, [int]$Count = 40, [int]$IntervalMs = 200, [int]$MaxMs = 9000)
    $out = @{}
    $list = [string[]]@($Addresses | Where-Object { $_ } | Select-Object -Unique)
    if ($list.Count -eq 0) { return $out }
    Initialize-JuicerNetProbe
    $probe = New-Object WinJuicer.NetProbe ($list, $IntervalMs, 1000, $Count, 5)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $probe.Start()
        while ($probe.Running -and $watch.ElapsedMilliseconds -lt $MaxMs) { Start-Sleep -Milliseconds 100 }
    } finally {
        $probe.Stop()
    }
    for ($i = 0; $i -lt $list.Count; $i++) { $out[$list[$i]] = $probe.Read($i) }
    ConvertTo-JuicerPingTimes $out
}

function Start-WinLineLoad {
    param([ValidateSet('Down', 'Up')][string]$Kind, [int64]$MaxBytes = 500000000, [int]$MaxMs = 6000)
    Initialize-JuicerLineLoad
    $sources = @($script:LoadSources[$Kind])
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        # Windows PowerShell opens two connections per server unless told, and may not offer TLS 1.2.
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        foreach ($u in @($sources | ForEach-Object { $_.Urls -split ' ' })) { [Net.ServicePointManager]::FindServicePoint([uri]$u).ConnectionLimit = 8 }
    }
    [WinJuicer.LineLoad]::Start(($Kind -eq 'Up'), [string[]]@($sources | ForEach-Object { $_.Name }), [string[]]@($sources | ForEach-Object { $_.Urls }), $MaxBytes, $MaxMs)
}

function Get-WinLineLoad {
    if (-not ('WinJuicer.LineLoad' -as [type])) { return @{ Running = $false; Bytes = [int64]0; Source = ''; Error = '' } }
    @{ Running = [WinJuicer.LineLoad]::Running; Bytes = [WinJuicer.LineLoad]::Bytes; Source = [WinJuicer.LineLoad]::Source; Error = [WinJuicer.LineLoad]::Error }
}

function Stop-WinLineLoad { if ('WinJuicer.LineLoad' -as [type]) { [WinJuicer.LineLoad]::Stop() } }

function Get-WinLineCost {
    $metered = $null
    try {
        Initialize-JuicerNetCost
        $kind = [WinJuicer.NetCost]::Get()
        if ($kind -ne 0) { $metered = [bool]($kind -band 6) }
    } catch {
        Write-Verbose "No se sabe si la conexión es de uso medido: $_"
    }
    @{ Metered = $metered }
}

# The band, the channel and the signal of the wifi that adapter is connected to (the first connected one, without
# a Guid). What Windows does not say is $null.
function Get-WinWlanInfo {
    param([string]$Guid = '')
    if (-not (Test-JuicerWindows)) { return $null }
    try {
        Initialize-JuicerWlan
        $build = Get-JuicerWindowsBuild
        $r = [WinJuicer.Wlan]::Read($Guid, $build)
        if ($null -eq $r) { return $null }
        $known = { param($v) if ($v -ne [WinJuicer.WlanReading]::Unknown) { $v } else { $null } }
        $mhz = & $known $r.FreqMHz
        $channel = & $known $r.Channel
        $rx = & $known $r.RxKbps
        $tx = & $known $r.TxKbps
        $band = $null
        if ($mhz) {
            $band = ConvertTo-JuicerWifiBand $mhz
            # The channel routers show is the one Windows gives apart: the frequency can be the middle of a wide
            # channel. Unless it is of another band, as it may be with a wifi 7 that joins two.
            if (-not $channel -or ($band -eq '2,4 GHz' -and $channel -gt 14) -or ($band -eq '5 GHz' -and $channel -lt 32)) { $channel = ConvertTo-JuicerWifiChannel $mhz }
        } elseif ($channel) {
            $band = Get-JuicerWifiChannelBand -Channel $channel -Phy $r.Phy -Build $build
        }
        @{
            Band = $band; Channel = $channel
            WidthMHz = & $known $r.WidthMHz; Dbm = & $known $r.Dbm; Quality = & $known $r.Quality
            RxMbps = $(if ($rx) { [int][Math]::Round($rx / 1000) } else { $null }); TxMbps = $(if ($tx) { [int][Math]::Round($tx / 1000) } else { $null })
        }
    } catch {
        # No wlanapi.dll (some Windows Server), or no service.
        Write-Verbose "Sin datos del wifi: $($_.Exception.GetBaseException().Message)"
        $null
    }
}

# The router's own number, which tells one house's network from another. It is never shown, logged or saved as it is.
function Get-WinGatewayMac {
    param([string]$Gateway, [int]$IfIndex = 0)
    if (-not $Gateway) { return '' }
    try {
        $p = @{ IPAddress = $Gateway; ErrorAction = 'Stop' }
        if ($IfIndex -gt 0) { $p.InterfaceIndex = $IfIndex }
        $n = @(Get-NetNeighbor @p | Where-Object { [string]$_.LinkLayerAddress -match '[1-9A-Fa-f]' }) | Select-Object -First 1
        if ($n) { return [string]$n.LinkLayerAddress }
    } catch {
        Write-Verbose "Sin la dirección del router: $_"
    }
    ''
}

# Milliseconds until a server accepts a connection, or $null. Its name is looked up apart, and once: it is not
# what is being timed.
function Measure-WinTcpConnect {
    param([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 1500)
    try {
        Initialize-JuicerNetProbe
        $ip = @(Get-JuicerCached -Key "host:$HostName" -Seconds 300 -Read { [Net.Dns]::GetHostAddresses($HostName) | Where-Object { [string]$_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { [string]$_ } | Select-Object -First 1 })
        if ($ip.Count -eq 0) { return $null }
        $ms = [WinJuicer.NetProbe]::Connect($ip[0], $Port, $TimeoutMs)
        if ([double]::IsNaN($ms)) { return $null }
        [double]$ms
    } catch {
        Write-Verbose "Sin conexión con ${HostName}: $_"
        $null
    }
}

function Start-WinNetWatch {
    param([string[]]$Addresses, [int]$IntervalMs = 500, [int]$MaxMs = 10800000, [string]$Guid = '')
    Initialize-JuicerNetProbe
    [WinJuicer.NetWatch]::Start([string[]]@($Addresses | Where-Object { $_ }), $IntervalMs, $MaxMs, $Guid)
}

# What the watch has seen so far, also after it ends; $null when there has been none. Series: address -> the ms of
# each tick, NaN when lost and -1 when not measured. Bytes and Scans count ms from the start.
function Read-WinNetWatch {
    if (-not ('WinJuicer.NetWatch' -as [type])) { return $null }
    $r = [WinJuicer.NetWatch]::Read()
    if ($null -eq $r) { return $null }
    $series = @{}
    for ($i = 0; $i -lt $r.Addresses.Length; $i++) { $series[$r.Addresses[$i]] = $r.Series[$i] }
    @{
        Running = $r.Running; Started = $r.Started; IntervalMs = $r.IntervalMs; ElapsedMs = $r.ElapsedMs; Addresses = $r.Addresses; Series = $series; Guid = $r.Adapter
        Bytes = @{ Ms = $r.ByteMs; In = $r.BytesIn; Out = $r.BytesOut }; Scans = $r.Scans; ScansHeard = $r.ScansHeard
    }
}

function Stop-WinNetWatch { if ('WinJuicer.NetWatch' -as [type]) { [WinJuicer.NetWatch]::Stop() } }

# --- Pure pieces, testable without a network ---------------------------------------------

# «2,5», in any language of Windows.
function Format-JuicerNetNumber {
    param([double]$Value, [int]$Decimals = 1)
    [Math]::Round($Value, $Decimals).ToString('0.###', [Globalization.CultureInfo]::InvariantCulture).Replace('.', ',')
}

# «85 Mb/s», «3,2 Mb/s»: tenths only when they tell something.
function Format-JuicerMbps {
    param([double]$Mbps)
    "$(Format-JuicerNetNumber $Mbps $(if ($Mbps -ge 10) { 0 } else { 1 })) Mb/s"
}

# «1 Gb/s», «100 Mb/s», from the bits a second Windows gives.
function Format-JuicerLinkSpeed {
    param([int64]$BitsPerSecond)
    if ($BitsPerSecond -ge 1000000000) { return "$(Format-JuicerNetNumber ($BitsPerSecond / 1e9)) Gb/s" }
    "$(Format-JuicerNetNumber ($BitsPerSecond / 1e6) 0) Mb/s"
}

# The median with its decimals (Get-JuicerMedian rounds to whole numbers). Nulls do not count.
function Get-JuicerExactMedian {
    param([AllowNull()][object[]]$Values)
    $v = @($Values | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object)
    if ($v.Count -eq 0) { return $null }
    $mid = [int][Math]::Floor($v.Count / 2)
    if ($v.Count % 2 -eq 1) { return [double]$v[$mid] }
    ([double]$v[$mid - 1] + [double]$v[$mid]) / 2
}

# The series of the NetProbe class (NaN = lost, -1 = not measured) as the rest of the program wants them: ms, and
# $null for a lost one. A tick that this PC let pass (it was asleep, or too busy) is no loss of the network, so
# it goes, and from all the series at once: the same place has to go on being the same instant.
function ConvertTo-JuicerPingTimes {
    param([Parameter(Mandatory)][hashtable]$Series)
    $skip = @{}
    foreach ($a in $Series.Keys) {
        $s = $Series[$a]
        for ($i = 0; $i -lt $s.Length; $i++) { if ($s[$i] -lt 0) { $skip[$i] = $true } }
    }
    $out = @{}
    foreach ($a in $Series.Keys) {
        $s = $Series[$a]
        $times = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $s.Length; $i++) {
            if ($skip.ContainsKey($i)) { continue }
            if ([double]::IsNaN($s[$i])) { [void]$times.Add($null) } else { [void]$times.Add([double]$s[$i]) }
        }
        $out[$a] = $times.ToArray()
    }
    $out
}

# How much this PC used the line between two readings of NetBytes: @{ DownMbps; UpMbps; Busy }. $null when a
# reading is missing, or when a counter went backwards because the adapter restarted.
function Get-JuicerLineUse {
    param([AllowNull()][hashtable]$Before, [AllowNull()][hashtable]$After, [double]$Seconds)
    if (-not $Before -or -not $After -or $Seconds -le 0) { return $null }
    if ($null -eq $Before.In -or $null -eq $After.In -or $null -eq $Before.Out -or $null -eq $After.Out) { return $null }
    $down = [double]$After.In - [double]$Before.In
    $up = [double]$After.Out - [double]$Before.Out
    if ($down -lt 0 -or $up -lt 0) { return $null }
    $down = $down * 8 / $Seconds / 1e6
    $up = $up * 8 / $Seconds / 1e6
    @{ DownMbps = [Math]::Round($down, 1); UpMbps = [Math]::Round($up, 1); Busy = ($down -gt $script:NetBusyDownMbps -or $up -gt $script:NetBusyUpMbps) }
}

# Who may be using it, to say beside a busy line. Windows: what the backend's Downloading answers.
function Get-JuicerLineUseHint {
    param([AllowNull()]$Windows)
    if ($Windows -eq $true) { return 'Windows está descargando actualizaciones o juegos de la Tienda.' }
    'Míralo en el Administrador de tareas, columna Red. Suelen ser Steam, Epic, OneDrive o Google Drive.'
}

# A cable that damages what it carries, proved by the counter of the card and not guessed: NetBytes before and
# after a test. A zero proves nothing (some drivers do not count them), so then nothing is said.
function Get-JuicerCableErrorFindings {
    param([AllowNull()][hashtable]$Before, [AllowNull()][hashtable]$After)
    if (-not $Before -or -not $After -or $null -eq $Before.InErrors -or $null -eq $After.InErrors) { return }
    $n = [int64]$After.InErrors - [int64]$Before.InErrors
    if ($n -lt $script:NetBadFrames) { return }
    New-JuicerFinding 'Red' 'Medio' "Durante la prueba han llegado $n paquetes estropeados por el cable" 'Cámbialo o prueba otro puerto. Es lo que cuenta la propia tarjeta de red: aquí no hace falta adivinar.'
}

# The top speed of a wired port, from the values its driver offers for the speed; $null when it does not tell.
# 1 to 4 are 10 and 100 Mb/s, 5 and 6 are 1 Gb/s, 7 is 10 Gb/s, and from 1000 up it is the speed itself:
# https://learn.microsoft.com/en-us/windows-hardware/drivers/network/enumeration-keywords
function ConvertTo-JuicerMaxLinkMbps {
    param([AllowNull()][object[]]$Valid)
    $best = 0
    foreach ($text in @($Valid)) {
        $n = ConvertTo-JuicerLong ([string]$text)
        if ($null -eq $n) { continue }
        $mbps = if ($n -ge 1000) { $n } elseif ($n -eq 7) { 10000 } elseif ($n -in 5, 6) { 1000 } elseif ($n -in 3, 4) { 100 } elseif ($n -in 1, 2) { 10 } else { 0 }
        if ($mbps -gt $best) { $best = $mbps }
    }
    if ($best -gt 0) { [int]$best } else { $null }
}

# --- The wifi, in words

# MHz or kHz: Windows uses both. Outside the three bands, $null: a guess would send somebody to the wrong one.
function ConvertTo-JuicerWifiBand {
    param([double]$Frequency)
    if ($Frequency -gt 100000) { $Frequency = $Frequency / 1000 }
    if ($Frequency -ge 2400 -and $Frequency -le 2500) { return '2,4 GHz' }
    if ($Frequency -ge 4900 -and $Frequency -le 5900) { return '5 GHz' }
    if ($Frequency -ge 5925 -and $Frequency -le 7125) { return '6 GHz' }
    $null
}

function ConvertTo-JuicerWifiChannel {
    param([double]$Frequency)
    if ($Frequency -gt 100000) { $Frequency = $Frequency / 1000 }
    $f = [int][Math]::Round($Frequency)
    if ($f -eq 2484) { return 14 }
    if ($f -ge 2412 -and $f -le 2472) { return [int][Math]::Floor(($f - 2407) / 5) }
    if ($f -ge 5000 -and $f -le 5900) { return [int][Math]::Floor(($f - 5000) / 5) }
    if ($f -eq 5935) { return 2 }
    if ($f -ge 5955 -and $f -le 7115) { return [int][Math]::Floor(($f - 5950) / 5) }
    $null
}

# The band from the channel alone, only when it cannot be another: 6 GHz numbers its channels from 1 again (1,
# 5, 9…233, one in four). It needs Windows 11 and wifi 6 or later (phy 10 and up, DOT11_PHY_TYPE); where neither
# rules it out, only the numbers 6 GHz does not use tell the band. $null for the rest.
function Get-JuicerWifiChannelBand {
    param([int]$Channel, [int]$Phy = [int]::MinValue, [int]$Build = 0)
    $can6 = $Build -ge 22000 -and ($Phy -lt 1 -or $Phy -ge 10)
    if ($can6 -and $Channel % 4 -eq 1) { return $null }
    if ($Channel -ge 1 -and $Channel -le 14) { return '2,4 GHz' }
    if ($Channel -ge 32 -and $Channel -le 177) { return '5 GHz' }
    $null
}

# The signal in a word. The limits are the ones people who install wifi use, not a rule.
function Get-JuicerWifiSignalWord {
    param([int]$Dbm)
    if ($Dbm -ge -55) { 'muy buena' } elseif ($Dbm -ge -67) { 'buena' } elseif ($Dbm -gt $script:NetWeakDbm) { 'justa' } else { 'mala' }
}

# «Por wifi, en 5 GHz, con buena señal (-58 dBm)» or «Por cable, a 1 Gb/s»: how this PC is connected. Link is one
# of NetLinks and Wlan what WlanInfo gives; what is not known is left out.
function Format-JuicerLinkLine {
    param([AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Wlan)
    if (-not $Link) { return '' }
    if (-not $Link.Wireless) {
        $speed = if ($Link.LinkSpeed -gt 0) { ", a $(Format-JuicerLinkSpeed $Link.LinkSpeed)" } else { '' }
        return "$(if ($Link.Mobile) { 'Por un móvil o un módem' } else { 'Por cable' })$speed"
    }
    $text = 'Por wifi'
    if ($Wlan -and $Wlan.Band) { $text += ", en $($Wlan.Band)" }
    if ($Wlan -and $null -ne $Wlan.Dbm) { $text += ", con señal $(Get-JuicerWifiSignalWord $Wlan.Dbm) ($($Wlan.Dbm) dBm)" }
    $text
}

# What the wifi itself tells. Never another band than 5 GHz: whether the PC and the router have 6 GHz is not
# known here. Drivers: Get-JuicerPnpDrivers, for the age of the wifi's; leave it out where it was already said. Setup:
# what this PC is joined to, as the person said ('' when it is not known).
function Get-JuicerWifiFindings {
    param([AllowNull()][hashtable]$Info, [bool]$Usb = $false, [object[]]$Drivers = @(), [string]$Setup = '')
    $area = 'Conexión'
    $closer = 'Acércate al router o pon un repetidor a medio camino.'
    $five = 'Si tu router tiene 5 GHz'
    switch ($Setup) {
        # Somebody who already goes through a repeater is not told to buy one, nor to come near a router that is not the one.
        'Repetidor' { $closer = 'Acerca el PC al repetidor.'; $five = 'Si tu repetidor tiene 5 GHz' }
        'Mesh' { $closer = 'Acerca el PC al aparato mesh.'; $five = 'Si tu mesh tiene 5 GHz' }
        'Plc' { $closer = 'Acerca el PC al PLC.'; $five = 'Si tu PLC tiene 5 GHz' }
        'Movil' { $closer = 'Acerca el móvil al PC.'; $five = 'Si tu móvil puede compartir en 5 GHz' }
    }
    if ($Info) {
        $parts = @(
            if ($Info.Band) { $Info.Band }
            if ($Info.Channel) { "canal $($Info.Channel)" }
            if ($null -ne $Info.Dbm) { "señal $($Info.Dbm) dBm" }
        )
        if ($parts.Count -gt 0) { New-JuicerFinding $area 'Info' "Wifi: $($parts -join ', ')" }
        if ($null -ne $Info.Dbm -and $Info.Dbm -le $script:NetWeakDbm) {
            New-JuicerFinding $area 'Medio' "Te llega poca señal ($($Info.Dbm) dBm)" "$closer Ningún ajuste de Windows sube la señal."
        }
        if ($Info.Band -eq '2,4 GHz') {
            New-JuicerFinding $area 'Bajo' 'Estás en la red de 2,4 GHz, la más llena de vecinos y Bluetooth' "$five y te llega bien, úsala."
        }
    }
    if ($Usb) { New-JuicerFinding $area 'Info' 'Tu wifi es un adaptador USB' 'Aléjalo de puertos y discos USB 3 con un alargador: su ruido cae en 2,4 GHz.' }
    if (@($Drivers).Count -gt 0) {
        foreach ($f in @(Get-JuicerDriverFindings @($Drivers | Where-Object { $_.Class -eq 'NET' }))) { $f.Area = $area; $f }
    }
}

# --- The cable and the wifi at once

# The adapter the traffic leaves by, among NetLinks; $null through a VPN or when it is none of them.
function Get-JuicerRouteLink {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    if (-not $Route -or $Route.Virtual) { return $null }
    foreach ($l in @($Links | Where-Object { $_ })) { if ($Route.Guid -and $l.Guid -eq $Route.Guid) { return $l } }
    foreach ($l in @($Links | Where-Object { $_ })) { if ($Route.Name -and $l.Name -eq $Route.Name) { return $l } }
    $null
}

function Test-JuicerGateway {
    param([AllowNull()]$Family)
    [bool]($Family -and $Family.Gateway -and [string]$Family.Gateway -notin '0.0.0.0', '::')
}

# A wired adapter with its own way to the internet while the traffic leaves by the wifi; $null otherwise. A cable
# to a printer or a NAS has no way out, and does not count.
function Get-JuicerIdleCable {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    $out = Get-JuicerRouteLink $Route $Links
    if (-not $out -or -not $out.Wireless) { return $null }
    foreach ($l in @($Links | Where-Object { $_ -and -not $_.Wireless -and -not $_.Mobile })) { if (Test-JuicerGateway $l.V4) { return $l } }
    $null
}

function Get-JuicerDualLinkFindings {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    if (-not (Get-JuicerIdleCable $Route $Links)) { return }
    New-JuicerFinding 'Red' 'Medio' 'Tienes el cable conectado, pero Windows está usando el wifi' 'Lo más simple: apaga el wifi mientras juegas. Si prefieres dejarlo encendido, «Mi red» puede hacer que Windows use antes el cable, y comprobar si en tu casa va mejor.'
}

# The metric the cable needs to go before the wifi, for each family in which the wifi goes before it now:
# @{ State = @{ Guid; Name; Items }; Skip }. Windows adds the metric of the route to the adapter's, so both
# count. The wifi's own changes with its speed: a fixed distance from today's could fail tomorrow, and that is
# why the target is a low number and not «five less».
function Get-JuicerCableFirstPlan {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    $cable = Get-JuicerIdleCable $Route $Links
    if (-not $cable) { return @{ State = $null; Skip = 'Windows no está dejando el cable por el wifi: no hace falta.' } }
    $wifi = Get-JuicerRouteLink $Route $Links
    $items = @()
    foreach ($family in @(@{ Key = 'V4'; Name = 'IPv4' }, @{ Key = 'V6'; Name = 'IPv6' })) {
        $w = $wifi[$family.Key]
        $c = $cable[$family.Key]
        if (-not (Test-JuicerGateway $w) -or -not (Test-JuicerGateway $c)) { continue }
        if ($null -eq $w.Interface -or $null -eq $c.Interface -or $null -eq $c.Auto) { return @{ State = $null; Skip = 'Windows no ha dicho qué prefiere de los dos. No se toca.' } }
        $total = [int]$w.Interface + [int]$w.Route
        if ([int]$c.Interface + [int]$c.Route -lt $total) { continue }
        $target = [Math]::Min($script:NetCableMetric, $total - [int]$c.Route - 5)
        if ($target -lt 1) { return @{ State = $null; Skip = 'La métrica de tu wifi está puesta a mano por debajo de la del cable: quítala antes en las propiedades del adaptador.' } }
        $items += @{ Family = $family.Name; Auto = [bool]$c.Auto; Metric = [int]$c.Interface; Target = [int]$target }
    }
    if ($items.Count -eq 0) { return @{ State = $null; Skip = 'Windows no está dejando el cable por el wifi: no hace falta.' } }
    @{ State = @{ Guid = $cable.Guid; Name = $cable.Name; Items = $items }; Skip = '' }
}

# Whether going by the cable is no worse than the wifi was (Get-JuicerPingStats of the same address before and
# after); $null when one of the two has no answers. Our own limit: one ms more of variation is the same.
function Compare-JuicerWayChange {
    param([AllowNull()][hashtable]$Wifi, [AllowNull()][hashtable]$Cable)
    if (-not $Wifi -or -not $Cable -or $Wifi.Received -eq 0 -or $Cable.Received -eq 0) { return $null }
    $Cable.Lost -le $Wifi.Lost -and [double]$Cable.Jitter -le [double]$Wifi.Jitter + 1
}

# --- The trial by blocks

# Blocks: @{ On (with the setting); Times }. Late is lost, or NetLateMs over the median of them all. Better only
# when every block with the setting has fewer late answers than every one without it: with four and four, chance
# does that once in seventy, and a tie is not better. $null without answers.
function Compare-JuicerTrialBlocks {
    param([object[]]$Blocks)
    $all = New-Object System.Collections.ArrayList
    foreach ($b in $Blocks) { foreach ($t in @($b.Times)) { [void]$all.Add($t) } }
    $mid = Get-JuicerExactMedian $all.ToArray()
    if ($null -eq $mid) { return $null }
    $with = @()
    $without = @()
    foreach ($b in $Blocks) {
        $n = @(@($b.Times) | Where-Object { $null -eq $_ -or [double]$_ -gt $mid + $script:NetLateMs }).Count
        if ($b.On) { $with += $n } else { $without += $n }
    }
    if ($with.Count -eq 0 -or $without.Count -eq 0) { return $null }
    $worst = [int]($with | Measure-Object -Maximum).Maximum
    $best = [int]($without | Measure-Object -Minimum).Minimum
    @{ Better = ($worst -lt $best); WorstWith = $worst; BestWithout = $best }
}

# --- Drops of the cable

# From the raw times of each drop, the ones that count: not beside a start, a sleep or a restart of the card of
# our own (Quiet), and those less than half a minute apart are the same one. Oldest first.
function Select-JuicerLinkDrops {
    param([AllowNull()][datetime[]]$Drops, [AllowNull()][datetime[]]$Quiet)
    $last = $null
    foreach ($d in @($Drops | Where-Object { $_ } | Sort-Object)) {
        if (@($Quiet | Where-Object { $_ -and [Math]::Abs(($d - $_).TotalMinutes) -le $script:NetQuietMinutes }).Count -gt 0) { continue }
        if ($null -ne $last -and ($d - $last).TotalSeconds -lt 30) { $last = $d; continue }
        $last = $d
        $d
    }
}

# Our own restarts of a card, from registro.log: neither undoing nor a trial leaves anything in the journal.
function Get-JuicerOwnNicTimes {
    param([datetime]$Since)
    $path = Join-Path (Get-JuicerHome) 'registro.log'
    if (-not (Test-Path -LiteralPath $path)) { return }
    try { $text = Read-JuicerText $path } catch { Write-Verbose "Registro ilegible: $_"; return }
    foreach ($m in [regex]::Matches($text, '(?m)^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)  .*(?:red\.eee|reparar\.tarjetared)')) {
        $at = [datetime]::ParseExact($m.Groups[1].Value, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
        if ($at -ge $Since) { $at }
    }
}

# The drivers that note a lost link, by the name and the number of their events. The two of
# Realtek are only known from people's logs (event 1, «is disconnected from network»,
# https://www.dell.com/community/Laptops-General-Read-Only/Wired-network-Constantly-disconnected-rt640x64/td-p/5006458):
# its newer drivers use other names that are not known here, so silence with one of those cards proves nothing.
$script:NetDropEvents = @(
    @{ P = 'e2fexpress'; I = 27 }
    @{ P = 'e2fnexpress'; I = 27 }
    @{ P = 'e1dexpress'; I = 27 }
    @{ P = 'e1rexpress'; I = 27 }
    @{ P = 'rt640x64'; I = 1 }
    @{ P = 'RTL8167'; I = 1 }
)

# When the cable has lost its link in the last days, by the providers and numbers of the events, never by their
# text: Windows resetting a wired card (NDIS, 10400) and the drivers of NetDropEvents. Returned as one array;
# $null when the log cannot be read, which is not «no drops».
function Read-JuicerLinkDrops {
    param([datetime]$Now = (Get-Date), [int]$Days = $script:NetDropDays)
    $since = $Now.AddDays(-$Days)
    $times = @()
    $events = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-NDIS'; Id = 10400; StartTime = $since }
    if ($null -eq $events) { return $null }
    if ($events.Count -gt 0) {
        $cards = @(Get-JuicerWiredNics)
        foreach ($e in $events) {
            # That event is of any adapter, wifi included: only the ones that name a wired card.
            $texts = @($e.Properties | ForEach-Object { ([string]$_.Value).Trim('{', '}') } | Where-Object { $_ })
            $mine = @($cards | Where-Object { $c = $_; @($texts | Where-Object { $_ -eq $c.Guid.Trim('{', '}') -or ($c.Description -and $_.StartsWith($c.Description, [StringComparison]::OrdinalIgnoreCase)) }).Count -gt 0 })
            if ($mine.Count -gt 0) { $times += $e.TimeCreated }
        }
    }
    foreach ($source in $script:NetDropEvents) {
        $events = Get-JuicerEvents @{ LogName = 'System'; ProviderName = $source.P; Id = $source.I; StartTime = $since }
        if ($null -eq $events) { return $null }
        foreach ($e in $events) { $times += $e.TimeCreated }
    }
    if ($times.Count -eq 0) { return , @() }
    # Started (12), woke up (1), and on its way to sleep (42) or to shut down (109).
    $quiet = @(foreach ($q in @(@{ P = 'Microsoft-Windows-Kernel-General'; I = 12 }, @{ P = 'Microsoft-Windows-Power-Troubleshooter'; I = 1 }, @{ P = 'Microsoft-Windows-Kernel-Power'; I = 42, 109 })) {
            $events = Get-JuicerEvents @{ LogName = 'System'; ProviderName = $q.P; Id = $q.I; StartTime = $since }
            foreach ($e in @($events | Where-Object { $_ })) { $e.TimeCreated }
        })
    $quiet += @(Get-JuicerOwnNicTimes $since)
    , @(Select-JuicerLinkDrops -Drops $times -Quiet $quiet)
}

# Drops: Read-JuicerLinkDrops. Links: NetLinks, to know the card. Setup: what the cable goes to, '' when it is not known;
# while the traffic leaves by the wifi, what the person said is of the wifi, and must not be given here.
function Get-JuicerLinkDropFindings {
    param([AllowNull()][object[]]$Drops, [AllowNull()][object[]]$Links, [string]$Setup = '')
    $n = @($Drops | Where-Object { $_ }).Count
    if ($n -lt $script:NetMinDrops) { return }
    $card = @($Links | Where-Object { $_ -and -not $_.Wireless -and [string]$_.Description -match $script:NetDropCards }) | Select-Object -First 1
    $device = switch ($Setup) { 'Repetidor' { 'repetidor' } 'Mesh' { 'aparato mesh' } 'Plc' { 'PLC' } }
    $also = "Un reinicio del $(if ($device) { $device } else { 'router' }), o desenchufar tú el cable, también cuenta como corte."
    $how = "Prueba otro cable y otro puerto del router. Si sigue, actualiza el driver de red desde la web del fabricante de la placa. $also"
    if ($device) { $how = "Prueba otro cable entre el PC y el $device, y mira si el $device se apaga o se reinicia solo. Si sigue, actualiza el driver de red desde la web del fabricante de la placa. $also" }
    if ($card) { $how = "Tu tarjeta ($($card.Description)) tiene un fallo conocido que Intel intentó corregir en el driver: actualízalo primero. Si sigue cortándose, «Mi red» puede apagar el ahorro de energía del cable: a unos les sirve y a otros no. $also" }
    New-JuicerFinding 'Red' 'Medio' "La red por cable se ha cortado $n veces en dos semanas" $how
}

# Whether the drops fell once EEE was off, per day and not in total: the two stretches are not the same length.
# Before: how many in BeforeDays; After, in AfterDays. $null before a week has gone by.
function Get-JuicerEeeVerdict {
    param([int]$Before, [double]$BeforeDays = $script:NetDropDays, [int]$After, [double]$AfterDays)
    if ($AfterDays -lt 7 -or $BeforeDays -le 0) { return $null }
    $days = [int][Math]::Floor($AfterDays)
    $good = ($After / $AfterDays) -le ($Before / $BeforeDays) / 2
    $text = "Antes, $Before cortes en $([int]$BeforeDays) días. Desde que lo apagaste, $After en $days días."
    @{ Helps = $good; Text = $(if ($good) { "$text Parece que era esto." } else { "$text Sigue cortándose: no era esto. Deshazlo." }) }
}

# --- Programs between the games and the network

function Get-JuicerNetworkSuiteFindings {
    param([AllowNull()][string[]]$Installed)
    foreach ($s in $script:NetworkSuites) {
        $name = @($Installed | Where-Object { $_ -match $s.P }) | Select-Object -First 1
        if ($name) { New-JuicerFinding 'Conexión' 'Info' ($s.T -f "«$name»") $s.D }
    }
}

# --- The watch: what it saw --------------------------------------------------------------

# The ticks of one address, or $null when it never answered (then it says nothing about the line).
function Get-JuicerWatchSeries {
    param([hashtable]$Watch, [string]$Address)
    if (-not $Address -or -not $Watch.Series -or $null -eq $Watch.Series[$Address]) { return $null }
    $s = [double[]]$Watch.Series[$Address]
    if (-not [WinJuicer.NetMath]::AnyAnswer($s)) { return $null }
    , $s
}

# How much this PC was using the line between two moments of the watch, from its samples of the counters.
function Get-JuicerWatchUse {
    param([hashtable]$Watch, [double]$FromMs, [double]$ToMs)
    $b = $Watch.Bytes
    if (-not $b -or $null -eq $b.Ms) { return $null }
    $ms = [long[]]$b.Ms
    if ($ms.Length -lt 2) { return $null }
    $a = 0
    while ($a -lt $ms.Length - 2 -and $ms[$a + 1] -le $FromMs) { $a++ }
    $z = $a + 1
    while ($z -lt $ms.Length - 1 -and $ms[$z] -lt $ToMs) { $z++ }
    Get-JuicerLineUse @{ In = $b.In[$a]; Out = $b.Out[$a] } @{ In = $b.In[$z]; Out = $b.Out[$z] } (($ms[$z] - $ms[$a]) / 1000)
}

# «parón de 2 s», «tirones durante 8 s».
function Format-JuicerPause {
    param([double]$Seconds, [bool]$Solid = $true)
    $long = if ($Seconds -lt 1) { 'menos de 1 s' } elseif ($Seconds -lt 90) { "$([int][Math]::Round($Seconds)) s" } else { "$([int][Math]::Round($Seconds / 60)) min" }
    if ($Solid) { "parón de $long" } else { "tirones durante $long" }
}

# From how much use on this PC takes the blame for a pause, in Mb/s: @{ Down; Up }. Runs: the measurements kept of this
# network (Get-JuicerNetRuns). The best that Win Juicer's own load got each way is what the line gives; the
# person's own downloads do not tell it.
function Get-JuicerBusyLimits {
    param([AllowNull()][object[]]$Runs)
    $limits = @{ Down = $script:NetHeavyDownMbps; Up = $script:NetHeavyUpMbps }
    foreach ($way in @(@{ Id = 'Down'; Least = 0.5 }, @{ Id = 'Up'; Least = 0.3 })) {
        $best = 0.0
        foreach ($run in @($Runs | Where-Object { $_ -is [hashtable] })) {
            $phase = $run[$way.Id]
            if ($phase -is [hashtable] -and $phase.Valid -and -not $phase.Own -and [double]$phase.Mbps -gt $best) { $best = [double]$phase.Mbps }
        }
        if ($best -gt 0) { $limits[$way.Id] = [Math]::Max([double]$way.Least, $best * $script:NetHeavyShare) }
    }
    $limits
}

# What a watch saw. Watch: what WatchRead gives; Router and Internet, which of its addresses is which (by
# default the first and the last; with only one, it is internet's). A bad moment is two ticks in a row, or
# three in five seconds, lost or NetPauseMs over the median of the last minute. One alone is nothing, unless it
# was bad in both places at once and a search for wifi networks ended beside it. Limits: Get-JuicerBusyLimits, from
# what is known of the line. Returns
#   Moments   up to Max, the longest ones, in order of time: @{ At; Seconds; Kind; Scan; DownMbps; UpMbps; WorstMs; Text }.
#             Kind: 'Casa' (the router too), 'Fuera' (the router was fine), 'PC' (this PC was filling the line),
#             'NoSe' (the router never answers). WorstMs: $null when there was no answer at all.
#             A use under the limits (a video, a stream) takes no blame: it is only told beside the side it came from.
#   Total, HomePauses, OutPauses, PcPauses, UnknownPauses, ScanPauses (the ones at home beside a search)
#   Minutes, Scans (how many searches ended), ScansHeard, Answered, Summary (one or two sentences)
function Get-JuicerWatchMoments {
    param([AllowNull()][hashtable]$Watch, [string]$Router = '', [string]$Internet = '', [int]$Max = 10, [AllowNull()][hashtable]$Limits)
    if (-not $Watch) { return $null }
    if (-not $Limits) { $Limits = Get-JuicerBusyLimits }
    Initialize-JuicerNetProbe
    $list = @($Watch.Addresses)
    if (-not $Internet -and $list.Count -gt 0) { $Internet = [string]$list[$list.Count - 1] }
    if (-not $Router -and $list.Count -gt 1) { $Router = [string]$list[0] }
    $tick = [Math]::Max(1, [int]$Watch.IntervalMs)
    $window = [int][Math]::Max(5, [Math]::Round(60000 / $tick))
    $join = [int][Math]::Max(2, [Math]::Floor($script:NetPauseJoinMs / $tick))
    $scans = @(if ($null -ne $Watch.Scans) { $Watch.Scans })
    $r = @{
        Moments = @(); Total = 0; HomePauses = 0; OutPauses = 0; PcPauses = 0; UnknownPauses = 0; ScanPauses = 0
        Minutes = [int][Math]::Floor([double]$Watch.ElapsedMs / 60000); Scans = $scans.Count; ScansHeard = [bool]$Watch.ScansHeard; Answered = $true; Summary = ''
    }
    $far = Get-JuicerWatchSeries $Watch $Internet
    $near = Get-JuicerWatchSeries $Watch $Router
    # What a game feels is the way to the internet. Where nobody answers there, the router is what is left.
    $main = if ($null -ne $far) { $far } else { $near }
    if ($null -eq $main) {
        $r.Answered = $false
        $r.Summary = 'Ni tu router ni internet contestan a esta prueba, así que no se ha podido ver nada.'
        return $r
    }
    $nearLate = @{}
    if ($null -ne $near) { foreach ($t in [WinJuicer.NetMath]::Late($near, $window, $script:NetPauseMs)) { $nearLate[[int]$t] = $true } }

    $groups = New-Object System.Collections.ArrayList
    $open = New-Object System.Collections.ArrayList
    foreach ($t in [WinJuicer.NetMath]::Late($main, $window, $script:NetPauseMs)) {
        if ($open.Count -gt 0 -and $t - $open[$open.Count - 1] -gt $join) { [void]$groups.Add($open.ToArray()); $open = New-Object System.Collections.ArrayList }
        [void]$open.Add([int]$t)
    }
    if ($open.Count -gt 0) { [void]$groups.Add($open.ToArray()) }

    $moments = New-Object System.Collections.ArrayList
    foreach ($g in $groups) {
        $from = [double]$g[0] * $tick
        $to = ([double]$g[$g.Count - 1] + 1) * $tick
        $scan = @($scans | Where-Object { $_ -ge $from - $script:NetPauseJoinMs -and $_ -le $to + $script:NetPauseJoinMs }).Count -gt 0
        $pause = $false
        for ($i = 1; $i -lt $g.Count -and -not $pause; $i++) { $pause = ($g[$i] - $g[$i - 1] -eq 1) -or ($i -ge 2 -and $g[$i] - $g[$i - 2] -le $join) }
        if (-not $pause) { $pause = $scan -and $null -ne $far -and @($g | Where-Object { $nearLate.ContainsKey($_) }).Count -gt 0 }
        if (-not $pause) { continue }
        $kind = 'NoSe'
        if ($null -ne $near) {
            # A tick either side: the two answers of a same instant do not arrive at once.
            $both = @($g | Where-Object { $nearLate.ContainsKey($_) -or $nearLate.ContainsKey($_ - 1) -or $nearLate.ContainsKey($_ + 1) }).Count
            $kind = if ($both * 2 -ge $g.Count) { 'Casa' } else { 'Fuera' }
        }
        $use = Get-JuicerWatchUse $Watch ($from - $script:NetPauseJoinMs) $to
        # The direction that is nearest its own limit, or furthest over it: a download has its uploads, and the other way round.
        $doing = ''
        $beside = ''
        if ($use) {
            $down = $use.DownMbps / $Limits.Down
            $up = $use.UpMbps / $Limits.Up
            $speed = Format-JuicerMbps $(if ($up -gt $down) { $use.UpMbps } else { $use.DownMbps })
            if ([Math]::Max($down, $up) -ge 1) {
                $kind = 'PC'
                $doing = if ($up -gt $down) { "subía datos a $speed" } else { "descargaba a $speed" }
            } elseif ($use.Busy) {
                $beside = " (tu PC usaba $speed de $(if ($up -gt $down) { 'subida' } else { 'bajada' }))"
            }
        }
        $worst = $null
        foreach ($i in $g) { if ($main[$i] -ge 0 -and ($null -eq $worst -or $main[$i] -gt $worst)) { $worst = $main[$i] } }
        $m = @{
            At = ([datetime]$Watch.Started).AddMilliseconds($from); Seconds = ($to - $from) / 1000; Kind = $kind; Scan = $scan; WorstMs = $worst
            DownMbps = $(if ($use) { $use.DownMbps } else { $null }); UpMbps = $(if ($use) { $use.UpMbps } else { $null }); Text = ''
        }
        $what = Format-JuicerPause $m.Seconds ($g.Count -ge 0.6 * ($g[$g.Count - 1] - $g[0] + 1))
        $m.Text = $m.At.ToString('HH\:mm', [Globalization.CultureInfo]::InvariantCulture) + ' · ' + $(
            switch ($kind) {
                'PC' { "$what mientras tu PC $doing" }
                'Casa' { "$what, también en tu router: es de tu casa (wifi, repetidor o router)$(if ($scan) { ', y coincide con una búsqueda de redes wifi' })" }
                'Fuera' { "$what; tu router iba bien: vino de tu router hacia fuera" }
                default { "$what; tu router no contesta a esta prueba y no se puede saber de qué lado vino" }
            }) + $beside
        [void]$moments.Add($m)
    }
    $r.Total = $moments.Count
    $r.HomePauses = @($moments | Where-Object { $_.Kind -eq 'Casa' }).Count
    $r.OutPauses = @($moments | Where-Object { $_.Kind -eq 'Fuera' }).Count
    $r.PcPauses = @($moments | Where-Object { $_.Kind -eq 'PC' }).Count
    $r.UnknownPauses = @($moments | Where-Object { $_.Kind -eq 'NoSe' }).Count
    $r.ScanPauses = @($moments | Where-Object { $_.Kind -eq 'Casa' -and $_.Scan }).Count
    $r.Moments = @($moments | Sort-Object { -[double]$_.Seconds } | Select-Object -First $Max | Sort-Object { $_.At })

    $span = if ($r.Minutes -lt 1) { 'En menos de un minuto' } elseif ($r.Minutes -eq 1) { 'En un minuto' } else { "En $($r.Minutes) minutos" }
    $where = if ($null -ne $far) { 'hasta internet' } else { 'hasta tu router' }
    if ($r.Total -eq 0) {
        $r.Summary = "$span no ha habido parones $where. Si has notado tirones, mira el servidor del juego o los FPS."
        return $r
    }
    $sides = @(
        if ($r.HomePauses) { "$($r.HomePauses) dentro de casa" }
        if ($r.OutPauses) { "$($r.OutPauses) de tu router hacia fuera" }
        if ($r.PcPauses) { "$($r.PcPauses) con tu PC usando internet" }
        if ($r.UnknownPauses) { "$($r.UnknownPauses) sin saber de qué lado" }
    )
    $r.Summary = "$span ha habido $(Format-JuicerCount $r.Total 'parón' 'parones') ${where}: $($sides -join ', ')."
    if ($r.Total -eq 1) { $r.Summary += ' Uno solo puede ser casualidad.' }
    if ($r.ScanPauses -gt 0) { $r.Summary += " $(if ($r.ScanPauses -eq 1) { 'Uno coincide' } else { "$($r.ScanPauses) coinciden" }) con una búsqueda de redes wifi." }
    $r
}

# What is kept of a watch in conexion.json, figures only. Seen: Get-JuicerWatchMoments. Wireless: whether it was
# by wifi. Tweak: whether «Menos parones del wifi» was on (Test-JuicerNetApplied 'red.wifiescaneo'). Setup: what
# the PC was connected to, '' when it is not known.
function ConvertTo-JuicerWatchRecord {
    param([Parameter(Mandatory)][hashtable]$Seen, [Parameter(Mandatory)][datetime]$At, [bool]$Wireless, [bool]$Tweak, [string]$Setup = '')
    @{
        At = $At.ToString('s', [Globalization.CultureInfo]::InvariantCulture); Minutes = [int]$Seen.Minutes; HomePauses = [int]$Seen.HomePauses; ScanPauses = [int]$Seen.ScanPauses
        OutPauses = [int]$Seen.OutPauses; PcPauses = [int]$Seen.PcPauses; UnknownPauses = [int]$Seen.UnknownPauses
        Tweak = $Tweak; Wireless = $Wireless; Medium = $(if ($Wireless) { 'Wifi' } else { 'Cable' }); Setup = $Setup
    }
}

# The kept watches long enough to be compared, the newest first.
function Get-JuicerLongWatches {
    param([AllowNull()][object[]]$Watches)
    @($Watches | Where-Object { $_ -and [int]$_.Minutes -ge $script:NetWatchMinMinutes } | Sort-Object { ConvertTo-JuicerSortDate $_.At } -Descending)
}

# Whether the pauses of one time are fewer (-1) or more (1) than those of another, or it can be chance (0). Pauses
# that come when they come vary by the square root of how many there are, so two in an hour against none in ten
# minutes says nothing. One of the two has to be half of the other or less, besides. The one rule for every comparison
# of watches; the limits are our own choice.
function Compare-JuicerPauseRate {
    param([int]$Before, [double]$BeforeMinutes, [int]$Now, [double]$NowMinutes)
    if ($BeforeMinutes -le 0 -or $NowMinutes -le 0) { return 0 }
    $a = $Before / $BeforeMinutes
    $b = $Now / $NowMinutes
    if ($a -eq $b -or [Math]::Min($a, $b) -gt [Math]::Max($a, $b) / 2) { return 0 }
    $chance = [Math]::Sqrt($Before / ($BeforeMinutes * $BeforeMinutes) + $Now / ($NowMinutes * $NowMinutes))
    if ([Math]::Abs($a - $b) -lt $script:NetPauseSpread * $chance) { return 0 }
    if ($b -lt $a) { -1 } else { 1 }
}

# With and without «Menos parones del wifi», from the kept watches of one network: the newest ones that are alike, and
# the ones right before them that are not. Several in a row add up, so that «watch another match» is of use. $null when
# there is not one of each, when there was nothing to improve, or when the last one was by cable. Helps: $null when so
# few pauses tell nothing.
function Compare-JuicerWatches {
    param([AllowNull()][object[]]$Watches)
    $good = @(Get-JuicerLongWatches $Watches)
    if ($good.Count -eq 0 -or $good[0].Wireless -eq $false) { return $null }
    $good = @($good | Where-Object { $_.Wireless -ne $false })
    # Connected the same way: one by a repeater and one by the router would give the tweak what the change of device did.
    $setup = [string]$good[0].Setup
    if ($setup -notin '', 'NoSe') { $good = @($good | Where-Object { [string]$_.Setup -in '', 'NoSe', $setup }) }
    $sum = @{ With = @{ Pauses = 0; Minutes = 0 }; Without = @{ Pauses = 0; Minutes = 0 } }
    $turns = 0
    $last = $null
    foreach ($w in $good) {
        $side = if ($w.Tweak) { 'With' } else { 'Without' }
        if ($side -ne $last) { $turns++; $last = $side }
        if ($turns -gt 2) { break }
        $sum[$side].Pauses += [int]$w.HomePauses
        $sum[$side].Minutes += [int]$w.Minutes
    }
    $without = $sum.Without
    $with = $sum.With
    if ($with.Minutes -eq 0 -or $without.Pauses -lt 1) { return $null }
    $change = Compare-JuicerPauseRate $without.Pauses $without.Minutes $with.Pauses $with.Minutes
    $expected = $without.Pauses / $without.Minutes * $with.Minutes
    $text = "Sin el ajuste, $(Format-JuicerCount $without.Pauses 'parón' 'parones') en $($without.Minutes) minutos; con él, $($with.Pauses) en $($with.Minutes)."
    if ($change -lt 0) { return @{ Helps = $true; Text = "$text Es poca muestra: si vuelves a notarlos, repite la prueba." } }
    # Down to half or less, but it can be chance: neither is it known, and «no se nota mejora» would deny its own figures.
    $fewer = 2 * $with.Pauses * $without.Minutes -le $without.Pauses * $with.Minutes
    if ($change -eq 0 -and ($fewer -or $expected -lt $script:NetPausesToTell)) { return @{ Helps = $null; Text = "$text Con tan pocos no se puede saber si ayuda: vigila otra partida." } }
    @{ Helps = $false; Text = "$text No se nota mejora: puedes quitarlo." }
}

# The watches kept in conexion.json, of every network. A file that is not there, is busy or is not right gives
# none: HomeNet.ps1 is who looks after it.
function Get-JuicerSavedWatches {
    $path = Join-Path (Get-JuicerHome) 'conexion.json'
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $data = ConvertTo-JuicerHashtable ((Read-JuicerText $path) | ConvertFrom-Json)
        if ($data -isnot [hashtable] -or $data.Networks -isnot [hashtable]) { return }
        foreach ($key in @($data.Networks.Keys)) { foreach ($w in @($data.Networks[$key].Watches)) { if ($w -is [hashtable]) { $w } } }
    } catch {
        Write-Verbose "conexion.json ilegible: $_"
    }
}

# --- The network tweaks ------------------------------------------------------------------
#
# All of them Level 0: they never go in a profile nor in «Optimizar Windows». The two that only make sense when
# they help are applied by Invoke-JuicerNetTrial, which measures and undoes; a tweak applied by itself could
# not say whether it was for anything.

# The tweak being tried now, which its Skip lets through.
$script:NetTrialOpen = ''

# What the journal keeps of a tweak, or $null. Its text is looked at first: understanding all of it is slow, and
# this is asked for every one of these tweaks each time the catalog is read.
function Get-JuicerNetEntry {
    param([string]$Id)
    try {
        $path = Get-JuicerJournalPath
        if (-not (Test-Path -LiteralPath $path) -or -not (Read-JuicerText $path).Contains("`"$Id`"")) { return $null }
        $journal = Read-JuicerJournal
        Get-JuicerJournalEntry $journal $Id
    } catch {
        # Whoever reads the catalog says that the journal cannot be read; it is not said five times more.
        Write-Verbose "Diario ilegible: $_"
        $null
    }
}

# Applied: then its Skip never hides it, or Undo could not be reached.
function Test-JuicerNetApplied {
    param([string]$Id)
    $null -ne (Get-JuicerNetEntry $Id)
}

# What to change. Applied for a second time («Volver a aplicar», when Windows has put it back), the journal still
# holds only the first state, and that is all Undo can return: so the same thing is changed again, and not what is in
# use today. State: what has just been read, which the first time is the same.
function Get-JuicerNetKept {
    param([string]$Id, [AllowNull()][hashtable]$State)
    $entry = Get-JuicerNetEntry $Id
    $kept = if ($entry) { @($entry.Actions)[0].State } else { $null }
    if ($kept) { $kept } else { $State }
}

# In a remote session, cutting the network leaves the person outside.
function Get-JuicerRemoteSkip {
    if (& (Get-JuicerBackend).RemoteSession) { return 'Estás conectado a distancia: al cortarse la red te quedarías fuera. Hazlo delante del PC.' }
    $null
}

# Waits for an adapter to have a link again after restarting: two looks in a row, because it comes and goes
# while it agrees the speed.
function Wait-JuicerLink {
    param([string]$Guid, [int]$Seconds = 20)
    $b = Get-JuicerBackend
    $ups = 0
    for ($i = 0; $i -lt $Seconds * 2; $i++) {
        Start-Sleep -Milliseconds 500
        if ((& $b.LinkUp $Guid) -eq $true) { $ups++ } else { $ups = 0 }
        if ($ups -ge 2) { return $true }
    }
    $false
}

# Changes a setting of a card's driver, which cuts the network for some seconds. If it had a link and it does not
# come back, the old value is written again and it is said.
function Set-JuicerNicValue {
    param([string]$Guid, [string]$Keyword, [string]$Value, [string]$Back, [string]$Sorry)
    $b = Get-JuicerBackend
    $up = & $b.LinkUp $Guid
    & $b.NicPropSet $Guid $Keyword $Value
    if ($up -ne $true -or (Wait-JuicerLink $Guid)) { return }
    & $b.NicPropSet $Guid $Keyword $Back
    [void](Wait-JuicerLink $Guid)
    throw $Sorry
}

# State: @{ Items = @(@{ Guid; Name; Keyword; Value }) }.
function Restore-JuicerNicValues {
    param([hashtable]$State)
    $b = Get-JuicerBackend
    foreach ($it in @($State.Items | Where-Object { $_ })) {
        $now = & $b.NicPropGet $it.Guid $it.Keyword
        # Already back (the change undid itself): the network is not cut again for nothing.
        if ($now -and [string]$now.Value -eq [string]$it.Value) { continue }
        $up = & $b.LinkUp $it.Guid
        try {
            & $b.NicPropSet $it.Guid $it.Keyword $it.Value
        } catch [System.Management.Automation.ItemNotFoundException] {
            # The card is no longer in the PC: there is nowhere to put it back.
            Write-JuicerLog "Red: $($it.Name) ya no está; no hay nada que devolver"
            continue
        }
        if ($up -eq $true -and -not (Wait-JuicerLink $it.Guid)) { Write-JuicerLog "Red: $($it.Name) no ha recuperado la conexión al deshacer" }
    }
}

# Every card of State to '0', unless one of them is not in the journal: it was in another state, or was not in the PC,
# when the tweak was applied for the first time, and Undo could not put it back.
function Set-JuicerNicValues {
    param([string]$Id, [hashtable]$State, [string]$Sorry)
    # The Skip lets an applied one through, or Undo could not be reached; to apply it again the reason is the same.
    $remote = Get-JuicerRemoteSkip
    if ($remote) { throw $remote }
    $items = @($State.Items | Where-Object { $_ })
    $kept = @((Get-JuicerNetKept $Id $State).Items | Where-Object { $_ } | ForEach-Object { [string]$_.Guid })
    if (@($items | Where-Object { [string]$_.Guid -notin $kept }).Count -gt 0) { throw 'Lo aplicaste con otra tarjeta de red. Deshazlo primero y vuelve a aplicarlo.' }
    foreach ($it in $items) { Set-JuicerNicValue -Guid $it.Guid -Keyword $it.Keyword -Value '0' -Back $it.Value -Sorry $Sorry }
}

# --- reparar.tarjetared

# Wired cards in the PC with the speed fixed by hand at 10 or 100 Mb/s, or at half duplex, whose driver offers
# automatic. From 1 Gb/s full duplex up it is never touched: some people fix it to stop the drops of their card.
function Get-JuicerForcedNics {
    $b = Get-JuicerBackend
    $cards = & $b.NicPropList '*SpeedDuplex'
    foreach ($c in @($cards | Where-Object { $_ })) {
        if ([string]$c.Value -notin '1', '2', '3', '4', '5' -or @($c.Valid) -notcontains '0') { continue }
        if ($null -ne (& $b.LinkUp $c.Guid)) { $c }
    }
}

function Get-JuicerNicSpeedSkip {
    if (Test-JuicerNetApplied 'reparar.tarjetared') { return $null }
    if (@(Get-JuicerForcedNics).Count -eq 0) { return 'Tu tarjeta de red ya negocia la velocidad sola.' }
    Get-JuicerRemoteSkip
}

function New-JuicerNicSpeedTweak {
    @{
        Id = 'reparar.tarjetared'; Category = 'Reparación'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Devolver la tarjeta de red a la velocidad automática'
        What = 'Quita la velocidad de 10 o 100 Mb/s que alguien, o una guía, dejó fijada a mano. Si la red no vuelve en 20 segundos, se deja como estaba.'
        # The diagnosis only shows this sentence beside its button, so the cut is said here too.
        Gain = 'La tarjeta y el router vuelven a acordar la mejor velocidad: descargas más rápidas y, si estaba a medias, sin pérdidas. Al aplicarlo, Internet se corta unos segundos.'
        Cost = 'Internet se corta unos segundos al aplicarlo y al deshacerlo. Si la fijaste tú por un aparato antiguo, no lo apliques.'
        Skip = { Get-JuicerNicSpeedSkip }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'tarjetared'; Label = 'Tarjeta de red por cable: velocidad y dúplex en automático'
                Test = { @(Get-JuicerForcedNics).Count -eq 0 }
                Capture = { @{ Items = @(Get-JuicerForcedNics | ForEach-Object { @{ Guid = $_.Guid; Name = $_.Description; Keyword = '*SpeedDuplex'; Value = [string]$_.Value } }) } }
                Apply = { param($s) Set-JuicerNicValues 'reparar.tarjetared' $s 'La red no ha vuelto en automático. Lo he dejado como estaba.' }
                Restore = { param($s) Restore-JuicerNicValues $s }
            }
        )
    }
}

# --- red.eee

# The wired cards of this PC, connected or not, by their driver: every one offers its speed.
function Get-JuicerWiredNics {
    $b = Get-JuicerBackend
    $cards = & $b.NicPropList '*SpeedDuplex'
    foreach ($c in @($cards | Where-Object { $_ })) { if ($null -ne (& $b.LinkUp $c.Guid)) { $c } }
}

# How many times the cable has dropped in the last days; $null when Windows' log cannot be read.
function Get-JuicerLinkDropCount {
    $seen = @(Get-JuicerCached -Key 'linkdrops' -Seconds 300 -Read { @{ Drops = Read-JuicerLinkDrops } })[0]
    if ($null -eq $seen.Drops) { return $null }
    @($seen.Drops).Count
}

# The cards with the known fault whose driver lets the cable's power saving be turned off, and have it on.
function Get-JuicerEeeNics {
    $cards = & (Get-JuicerBackend).NicPropList '*EEE'
    foreach ($c in @($cards | Where-Object { $_ })) {
        if ([string]$c.Description -notmatch $script:NetDropCards -or [string]$c.Value -eq '0' -or @($c.Valid) -notcontains '0') { continue }
        if ($null -ne (& (Get-JuicerBackend).LinkUp $c.Guid)) { $c }
    }
}

function Get-JuicerEeeSkip {
    if (Test-JuicerNetApplied 'red.eee') { return $null }
    # The log is only read where there is such a card: on any other PC this costs nothing.
    if (@(Get-JuicerWiredNics | Where-Object { [string]$_.Description -match $script:NetDropCards }).Count -eq 0) { return 'Es sólo para unas tarjetas de red que a veces se cortan (Intel I225 e I226, y Killer E3100), y este PC no tiene ninguna.' }
    $drops = Get-JuicerLinkDropCount
    if ($null -eq $drops) { return 'No se ha podido leer en Windows si tu red por cable se corta. Sin eso no se sabe si te hace falta.' }
    if ($drops -lt $script:NetMinDrops) { return 'Tu red por cable no se está cortando: no te hace falta.' }
    if (@(Get-JuicerEeeNics).Count -eq 0) {
        $offer = & (Get-JuicerBackend).NicPropList '*EEE'
        if (@($offer | Where-Object { $_ -and [string]$_.Description -match $script:NetDropCards -and [string]$_.Value -eq '0' }).Count -gt 0) { return 'El ahorro de energía del cable ya está apagado: no es eso.' }
        return 'Tu driver no deja cambiarlo desde aquí. Búscalo en Administrador de dispositivos > tu tarjeta > Opciones avanzadas, «Energy Efficient Ethernet».'
    }
    Get-JuicerRemoteSkip
}

function New-JuicerEeeTweak {
    @{
        Id = 'red.eee'; Category = 'Red'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Apagar el ahorro de energía del cable de red'
        What = 'Apaga «Energy Efficient Ethernet» en la tarjeta de red. Es para unas tarjetas (Intel I225 e I226, y Killer E3100) que a veces se cortan solas. Si la red no vuelve en 20 segundos, se deja como estaba.'
        Gain = 'Puede acabar con los cortes: a unos les sirve y a otros no. Actualiza primero el driver de la tarjeta, que es lo que más arregla. No baja el ping.'
        Cost = 'Internet se corta unos segundos al aplicarlo y al deshacerlo. No lo hagas en mitad de una partida.'
        Skip = { Get-JuicerEeeSkip }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'eee'; Label = 'Tarjeta de red por cable: ahorro de energía (EEE) apagado'
                Test = { @(Get-JuicerEeeNics).Count -eq 0 }
                # Drops: how many there were, to compare a week later.
                Capture = { @{ Items = @(Get-JuicerEeeNics | ForEach-Object { @{ Guid = $_.Guid; Name = $_.Description; Keyword = '*EEE'; Value = [string]$_.Value } }); Drops = [int](Get-JuicerLinkDropCount) } }
                Apply = { param($s) Set-JuicerNicValues 'red.eee' $s 'La red no ha vuelto sin el ahorro de energía. Lo he dejado como estaba.' }
                Restore = { param($s) Restore-JuicerNicValues $s }
            }
        )
    }
}

# A week or more after red.eee: whether the drops have fallen. Nothing before, or when the log cannot be read.
function Get-JuicerEeeFollowUp {
    param([datetime]$Now = (Get-Date))
    $entry = Get-JuicerNetEntry 'red.eee'
    if (-not $entry) { return }
    $at = ConvertTo-JuicerSortDate $entry.AppliedAt
    $state = @($entry.Actions)[0].State
    if ($at -eq [datetime]::MinValue -or -not $state -or [int]$state.Drops -lt 1) { return }
    # Windows' log is looked at for as many days as before, at most.
    $days = [Math]::Min(($Now - $at).TotalDays, $script:NetDropDays)
    if ($days -lt 7) { return }
    $drops = Read-JuicerLinkDrops -Now $Now
    if ($null -eq $drops) { return }
    $after = @($drops | Where-Object { $_ -gt $at }).Count
    $v = Get-JuicerEeeVerdict -Before ([int]$state.Drops) -After $after -AfterDays $days
    if (-not $v) { return }
    if ($v.Helps) { New-JuicerFinding 'Red' 'Ok' 'Tu red por cable se corta menos desde que apagaste su ahorro de energía' $v.Text }
    else { New-JuicerFinding 'Red' 'Medio' 'Apagar el ahorro de energía del cable no ha quitado los cortes' $v.Text }
}

# --- red.wifiahorro

$script:WifiPowerGroup = '19cbb8fa-5279-450e-9fac-8a3d5fedd0c1'
$script:WifiPowerSetting = '12bbebe6-58d6-4636-95bb-3217ef867c1a'
$script:TrialOnlySkip = 'Se prueba desde «Mi red»: sólo se queda si en tu PC se nota al medir.'

# Which value of the plan is «maximum performance». The guides contradict each other on the numbers, so it is
# read from the names Windows keeps, which carry the English one in every language. $null unless exactly one is.
function Get-JuicerWifiMaxIndex {
    $root = "HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\$($script:WifiPowerGroup)\$($script:WifiPowerSetting)"
    $found = @(foreach ($i in 0..3) { if ((Get-JuicerRegString (Read-JuicerReg "$root\$i" 'FriendlyName')) -match 'Maximum Performance') { $i } })
    if ($found.Count -ne 1) { return $null }
    $found[0]
}

# The wifi's saving in the plan and the side in use: @{ Plan; Side; Index; Max }.
function Get-JuicerWifiPower {
    $plan = Get-JuicerActivePlan
    $side = Get-JuicerPowerSource
    @{ Plan = $plan; Side = $side; Index = & (Get-JuicerBackend).WifiPowerIndex $plan $side; Max = Get-JuicerWifiMaxIndex }
}

# Writes it, and activates the plan again if it is the one in use: without that it changes nothing until later.
function Set-JuicerWifiPower {
    param([string]$Plan, [string]$Side, [int]$Index)
    $verb = if ($Side -eq 'DC') { '/setdcvalueindex' } else { '/setacvalueindex' }
    $r = Invoke-JuicerNative 'powercfg.exe' @($verb, $Plan, $script:WifiPowerGroup, $script:WifiPowerSetting, [string]$Index)
    if ($r.Code -ne 0) { throw "powercfg no ha podido cambiar el ahorro del wifi: $($r.Output)" }
    if ((Get-JuicerActivePlan) -eq $Plan) { [void](Invoke-JuicerNative 'powercfg.exe' @('/setactive', $Plan)) }
}

# Why it cannot be tried here, or $null.
function Get-JuicerWifiPowerSkip {
    $wifi = & (Get-JuicerBackend).WifiLinks
    if (@($wifi | Where-Object { $_ }).Count -eq 0) { return 'Este PC no está usando el wifi.' }
    $p = Get-JuicerWifiPower
    if ($null -eq $p.Max) { return 'Windows no dice qué valor es el de máximo rendimiento. No se toca.' }
    if ($null -eq $p.Index) { return 'No se ha podido leer el ahorro del wifi de tu plan de energía. No se toca.' }
    if ($p.Index -eq $p.Max) { return 'Tu wifi ya está a máximo rendimiento.' }
    $null
}

# Applied is judged where it was applied: with the charger out the other side is in use, and nothing was changed there.
function Test-JuicerWifiPowerMax {
    $entry = Get-JuicerNetEntry 'red.wifiahorro'
    $s = if ($entry) { @($entry.Actions)[0].State } else { Get-JuicerWifiPower }
    $now = & (Get-JuicerBackend).WifiPowerIndex $s.Plan $s.Side
    # That plan has been deleted, and the change with it.
    if ($entry -and $null -eq $now) { return $true }
    $now -eq (Get-JuicerWifiMaxIndex)
}

function New-JuicerWifiPowerTweak {
    @{
        Id = 'red.wifiahorro'; Category = 'Red'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Wifi sin ahorro de energía'
        What = 'Pone el wifi a máximo rendimiento en tu plan de energía, sólo como estés ahora: enchufado o con batería.'
        Gain = 'Con el ahorro, la tarjeta puede dormirse a ratos y algunas respuestas llegan tarde. Se queda puesto sólo si en tu PC se nota al medir.'
        Cost = 'Con batería, dura menos. Enchufado, ninguno.'
        Skip = {
            if (Test-JuicerNetApplied 'red.wifiahorro') { return $null }
            if ($script:NetTrialOpen -ne 'red.wifiahorro') { return $script:TrialOnlySkip }
            Get-JuicerWifiPowerSkip
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'wifiahorro'; Label = 'Plan de energía: ahorro del wifi en «Máximo rendimiento»'
                Test = { Test-JuicerWifiPowerMax }
                Capture = { $p = Get-JuicerWifiPower; @{ Plan = $p.Plan; Side = $p.Side; Index = [int]$p.Index } }
                Apply = {
                    param($s)
                    $max = Get-JuicerWifiMaxIndex
                    if ($null -eq $max) { throw 'Windows no dice qué valor es el de máximo rendimiento. No se toca.' }
                    $at = Get-JuicerNetKept 'red.wifiahorro' $s
                    Set-JuicerWifiPower $at.Plan $at.Side $max
                }
                Restore = {
                    param($s)
                    if (Test-JuicerPlanExists $s.Plan) { Set-JuicerWifiPower $s.Plan $s.Side ([int]$s.Index) } else { Write-JuicerLog 'Ahorro del wifi: ese plan de energía ya no existe; no hay nada que devolver' }
                }
            }
        )
    }
}

# --- red.cableprimero

# Its plan with what is connected now (Get-JuicerCableFirstPlan). Slow: only for a trial.
function Get-JuicerCableFirstNow {
    $b = Get-JuicerBackend
    $links = & $b.NetLinks
    Get-JuicerCableFirstPlan (& $b.DnsRoute) $links
}

# Applied: the cable keeps the number it was given, or it is not connected now, which is nothing gone wrong.
function Test-JuicerCableFirst {
    $entry = Get-JuicerNetEntry 'red.cableprimero'
    if (-not $entry) { return $null -eq (Get-JuicerCableFirstNow).State }
    $s = @($entry.Actions)[0].State
    $links = & (Get-JuicerBackend).NetLinks
    $cable = @($links | Where-Object { $_ -and $_.Guid -eq $s.Guid }) | Select-Object -First 1
    if (-not $cable) { return $true }
    foreach ($it in @($s.Items)) {
        $family = $cable[$(if ($it.Family -eq 'IPv6') { 'V6' } else { 'V4' })]
        if ($family -and $null -ne $family.Interface -and [int]$family.Interface -ne [int]$it.Target) { return $false }
    }
    $true
}

function New-JuicerCableFirstTweak {
    @{
        Id = 'red.cableprimero'; Category = 'Red'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Usar el cable antes que el wifi'
        What = 'Hace que Windows use antes el cable que el wifi cuando los dos están conectados. No cambia el DNS ni corta la red.'
        Gain = 'Tu partida deja de pasar por el wifi. Se queda puesto sólo si, al medir, por el cable va igual o mejor.'
        Cost = 'Ninguno. Si quitas el cable, Windows vuelve al wifi solo.'
        Skip = {
            if (Test-JuicerNetApplied 'red.cableprimero') { return $null }
            if ($script:NetTrialOpen -ne 'red.cableprimero') { return $script:TrialOnlySkip }
            $plan = Get-JuicerCableFirstNow
            if ($plan.Skip) { $plan.Skip } else { $null }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'cableprimero'; Label = 'Orden de las redes: el cable antes que el wifi'
                Test = { Test-JuicerCableFirst }
                Capture = { (Get-JuicerCableFirstNow).State }
                Apply = {
                    param($s)
                    $to = Get-JuicerNetKept 'red.cableprimero' $s
                    foreach ($it in @($to.Items | Where-Object { $_ })) { & (Get-JuicerBackend).LinkMetricSet $to.Guid $it.Family ([int]$it.Target) $false }
                }
                Restore = {
                    param($s)
                    foreach ($it in @($s.Items | Where-Object { $_ })) {
                        try {
                            & (Get-JuicerBackend).LinkMetricSet $s.Guid $it.Family ([int]$it.Metric) ([bool]$it.Auto)
                        } catch [System.Management.Automation.ItemNotFoundException] {
                            Write-JuicerLog "Red: $($s.Name) ya no está; no hay nada que devolver"
                        }
                    }
                }
            }
        )
    }
}

# --- red.wifiescaneo: a small helper, as the one of the audio

$script:WifiTask = 'Win Juicer - wifi sin parones'
$script:WifiHelperFile = 'wifi-sin-parones.ps1'
$script:WifiHelperAnswer = 'wifi-sin-parones.json'

# The watches by wifi of any network that saw enough pauses at home without it.
function Test-JuicerWifiPausesSeen {
    @(Get-JuicerSavedWatches | Where-Object { $_.Wireless -ne $false -and -not $_.Tweak -and [int]$_.HomePauses -ge $script:NetMinPauses }).Count -gt 0
}

function Get-JuicerWifiScanSkip {
    $h = & (Get-JuicerBackend).WifiHelperState
    if ($h -and $h.Installed) { return $null }
    if (Test-JuicerNetApplied 'red.wifiescaneo') { return $null }
    # First, because it is only a file: most PCs stop here.
    if (-not (Test-JuicerWifiPausesSeen)) { return 'Haz antes «Vigilar mientras juego», en «Mi red», con el PC por wifi: si no hay parones en tu casa, no te hace falta.' }
    $wifi = & (Get-JuicerBackend).WifiLinks
    if (@($wifi | Where-Object { $_ }).Count -eq 0) { return 'Este PC no está usando el wifi.' }
    $null
}

function New-JuicerWifiScanTweak {
    @{
        Id = 'red.wifiescaneo'; Category = 'Red'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Menos parones del wifi mientras juegas'
        What = 'Mientras tienes un juego a pantalla completa, pide al driver del wifi que evite salirse del canal para buscar otras redes. Es una función de Windows para voz y vídeo en directo. Lo hace un script pequeño que arranca al iniciar sesión (tarea programada «Win Juicer - wifi sin parones»). Antes de quedarse comprueba que tu wifi lo admite.'
        Gain = 'Si tu wifi se para un momento cada varios minutos, esos parones pueden acortarse o desaparecer. No baja el ping normal.'
        Cost = 'Un proceso oculto pequeño. Mientras juegas, el PC tarda más en pasar a otro punto wifi con mejor señal.'
        Skip = { Get-JuicerWifiScanSkip }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'wifiescaneo'; Label = 'Tarea «Win Juicer - wifi sin parones» y su script'
                Test = { $h = & (Get-JuicerBackend).WifiHelperState; [bool]($h -and $h.Installed) }
                Capture = { $h = & (Get-JuicerBackend).WifiHelperState; @{ Installed = [bool]($h -and $h.Installed) } }
                Apply = { & (Get-JuicerBackend).WifiHelperInstall }
                Restore = { param($s) if (-not $s.Installed) { & (Get-JuicerBackend).WifiHelperRemove } }
            }
        )
    }
}

# Why the helper cannot stay, from what it wrote after its first try: @{ Ok; Error; ReadBack }. '' when it works.
# The answer is never got round by running the script as administrator: it lives in the user's folder.
function Get-JuicerWifiHelperVerdict {
    param([AllowNull()]$Answer)
    if (-not $Answer) { return 'No ha contestado a tiempo. No se ha cambiado nada.' }
    if ([int]$Answer.Error -eq 5) { return 'Windows no deja usar esta función con tu usuario. No se ha cambiado nada.' }
    if ([int]$Answer.Error -ne 0) { return "Windows no ha dejado usar esta función (error $([int]$Answer.Error)). No se ha cambiado nada." }
    if (-not $Answer.ReadBack) { return 'Tu driver de wifi no admite esta función. No se ha cambiado nada.' }
    ''
}

# The driver's «media streaming mode» (opcode 3, wlanapi.h) works only while the connection lasts and while who
# asked for it keeps its handle open. That is why a process has to be there; when it ends, nothing stays.
$script:WifiHoldCSharp = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace WinJuicer {
    public static class WifiHold {
        [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(int version, IntPtr reserved, out int negotiated, out IntPtr handle);
        [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr handle, IntPtr reserved);
        [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr handle, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll")] static extern int WlanQueryInterface(IntPtr handle, ref Guid adapter, int opcode, IntPtr reserved, out int size, out IntPtr data, out int kind);
        [DllImport("wlanapi.dll")] static extern int WlanSetInterface(IntPtr handle, ref Guid adapter, int opcode, int size, ref int value, IntPtr reserved);
        [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr memory);
        [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);

        const int MediaStreaming = 3;

        // QUERY_USER_NOTIFICATION_STATE: 2 is a program in full screen and 3 one in exclusive Direct3D.
        // A film counts as well, and it does no harm.
        public static bool Wanted(int state) { return state == 2 || state == 3; }

        // Until the process ends. answerPath: where the first try leaves whether this wifi allows it.
        public static void Run(string answerPath, int pollMs) {
            IntPtr h = IntPtr.Zero;
            bool tried = File.Exists(answerPath);
            var mine = new List<Guid>();
            while (true) {
                if (h == IntPtr.Zero) {
                    int version;
                    if (WlanOpenHandle(2, IntPtr.Zero, out version, out h) != 0) h = IntPtr.Zero;
                    mine.Clear();
                }
                List<Guid> cards = h == IntPtr.Zero ? null : Connected(h);
                if (cards == null) {
                    // The wifi service has stopped or started again: that handle is no longer good.
                    if (h != IntPtr.Zero) { WlanCloseHandle(h, IntPtr.Zero); h = IntPtr.Zero; }
                } else {
                    if (!tried && cards.Count > 0) { tried = true; Try(h, cards[0], answerPath); }
                    int state;
                    bool want = SHQueryUserNotificationState(out state) == 0 && Wanted(state);
                    foreach (Guid c in cards) {
                        // Windows turns it off by itself when the wifi reconnects: it is looked at every time.
                        if (want && !Get(h, c)) { if (Set(h, c, true) == 0 && !mine.Contains(c)) mine.Add(c); }
                        if (!want && mine.Contains(c)) { Set(h, c, false); mine.Remove(c); }
                    }
                }
                Thread.Sleep(pollMs);
            }
        }

        static void Try(IntPtr h, Guid card, string answerPath) {
            int error = Set(h, card, true);
            bool back = false;
            if (error == 0) {
                Thread.Sleep(2000);
                back = Get(h, card);
                Set(h, card, false);
            }
            File.WriteAllText(answerPath, "{\"Ok\":" + (back ? "true" : "false") + ",\"Error\":" + error + ",\"ReadBack\":" + (back ? "true" : "false") + "}");
        }

        static int Set(IntPtr h, Guid card, bool on) {
            int v = on ? 1 : 0;
            return WlanSetInterface(h, ref card, MediaStreaming, 4, ref v, IntPtr.Zero);
        }

        static bool Get(IntPtr h, Guid card) {
            int size;
            IntPtr data;
            int kind;
            if (WlanQueryInterface(h, ref card, MediaStreaming, IntPtr.Zero, out size, out data, out kind) != 0 || data == IntPtr.Zero) return false;
            try { return size >= 4 && Marshal.ReadInt32(data, 0) != 0; } finally { WlanFreeMemory(data); }
        }

        // The adapters with a wifi connected, or null when the handle no longer works. The list: how many (4),
        // index (4), and from 8 on 532 bytes each, the GUID first and the state at 528 (1 is connected).
        static List<Guid> Connected(IntPtr h) {
            IntPtr list;
            if (WlanEnumInterfaces(h, IntPtr.Zero, out list) != 0 || list == IntPtr.Zero) return null;
            try {
                var ids = new List<Guid>();
                int n = Marshal.ReadInt32(list, 0);
                for (int i = 0; i < n; i++) {
                    var item = new IntPtr(list.ToInt64() + 8 + 532L * i);
                    if (Marshal.ReadInt32(item, 528) == 1) ids.Add((Guid)Marshal.PtrToStructure(item, typeof(Guid)));
                }
                return ids;
            } finally {
                WlanFreeMemory(list);
            }
        }
    }
}
'@

function Get-JuicerWifiHelperScript {
    $head = @'
# Win Juicer: menos parones del wifi mientras juegas.
# Mientras hay un programa a pantalla completa, pide al driver del wifi que evite salirse del canal
# para buscar otras redes. Al cerrarlo, o al cerrar este proceso, el wifi vuelve a lo de siempre.
# Lo arranca una tarea programada al iniciar sesión; «Deshacer» en Win Juicer la quita junto con este archivo.
$ErrorActionPreference = 'Stop'
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\WinJuicerWifiSinParones', [ref]$created)
if (-not $created) { return }
try {
    try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal' } catch { $null = $_ }
'@
    $tail = "    [WinJuicer.WifiHold]::Run((Join-Path `$PSScriptRoot '$($script:WifiHelperAnswer)'), 5000)`n} finally {`n    `$mutex.ReleaseMutex()`n}`n"
    $head + "`n    Add-Type -TypeDefinition @'`n" + $script:WifiHoldCSharp + "`n'@`n" + $tail
}

# The file first: without it there is no need to ask for the task, which is slower.
function Get-WinWifiHelperState {
    $file = Join-Path (Get-JuicerAudioHelperDir) $script:WifiHelperFile
    if (-not (Test-JuicerWindows) -or -not (Test-Path -LiteralPath $file)) { return @{ Installed = $false; Running = $false } }
    $task = $null
    try { $task = Get-ScheduledTask -TaskName $script:WifiTask -ErrorAction SilentlyContinue } catch { Write-Verbose "Sin tareas programadas: $_" }
    @{ Installed = $null -ne $task; Running = [bool]($null -ne $task -and [string]$task.State -eq 'Running') }
}

function Install-WinWifiHelper {
    if (-not (Test-JuicerWindows)) { return }
    $user = Get-JuicerTaskUser
    $dir = Get-JuicerAudioHelperDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $file = Join-Path $dir $script:WifiHelperFile
    $answer = Join-Path $dir $script:WifiHelperAnswer
    Remove-Item -LiteralPath $answer -Force -ErrorAction SilentlyContinue
    # Everything as the audio's helper does it: with a BOM, no window, as the person and not elevated.
    [IO.File]::WriteAllText($file, (Get-JuicerWifiHelperScript), (New-Object Text.UTF8Encoding $true))
    $action = New-JuicerHiddenTaskAction -Script $file
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = 'PT30S'
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -Priority 8 -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $script:WifiTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Pide al driver del wifi que no busque otras redes mientras juegas (Win Juicer).' -Force | Out-Null
    Repair-JuicerTaskWindows
    $said = $null
    try {
        Start-ScheduledTask -TaskName $script:WifiTask -ErrorAction Stop
        # It compiles, tries it for two seconds and writes how it went.
        for ($i = 0; $i -lt 30 -and -not $said; $i++) {
            Start-Sleep -Milliseconds 500
            if (Test-Path -LiteralPath $answer) { try { $said = (Read-JuicerText $answer) | ConvertFrom-Json } catch { Write-Verbose "Aún se está escribiendo: $_" } }
        }
    } catch {
        Write-JuicerLog "Wifi sin parones: la tarea no ha arrancado: $_"
    }
    $why = Get-JuicerWifiHelperVerdict $said
    if ($why) { Remove-WinWifiHelper; throw $why }
    Write-JuicerLog 'Wifi sin parones: tarea registrada; el driver del wifi lo admite'
}

function Remove-WinWifiHelper {
    if (-not (Test-JuicerWindows)) { return }
    $dir = Get-JuicerAudioHelperDir
    $task = Get-ScheduledTask -TaskName $script:WifiTask -ErrorAction SilentlyContinue
    if ($null -ne $task) {
        # Where the task says: it may be of another account of this PC.
        $dir = (Get-JuicerTaskScript $task (Join-Path $dir $script:WifiHelperFile)) -replace '[\\/][^\\/]*$', ''
        Stop-ScheduledTask -TaskName $script:WifiTask -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $script:WifiTask -Confirm:$false
    }
    # Ending the process is what gives the wifi back its searches.
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop | Where-Object { $_.CommandLine -like "*$($script:WifiHelperFile)*" })) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-JuicerLog "Wifi sin parones: no se pudo buscar el proceso: $_"
    }
    foreach ($name in $script:WifiHelperFile, $script:WifiHelperAnswer) { Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue }
    Write-JuicerLog 'Wifi sin parones: tarea y script quitados'
}

# --- Trying a tweak ----------------------------------------------------------------------

$script:NetTrialIds = 'reparar.tarjetared', 'red.eee', 'red.wifiahorro', 'red.cableprimero', 'red.wifiescaneo'

# Ten seconds of pings to one address, and how much this PC used the line meanwhile: @{ Times; Use }.
function Measure-JuicerNetBlock {
    param([string]$Address, [string]$Guid)
    $b = Get-JuicerBackend
    $before = & $b.NetBytes $Guid
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $pings = & $b.PingPair @($Address) 100 100 11000
    # Never less than the pings take: a fake that answers at once would make any traffic look huge.
    $seconds = [Math]::Max(10, $clock.Elapsed.TotalSeconds)
    @{ Times = @($pings[$Address]); Use = Get-JuicerLineUse $before (& $b.NetBytes $Guid) $seconds }
}

function Undo-JuicerNetTrial {
    param([hashtable]$Out, [string]$Id)
    $u = Undo-JuicerTweak $Id
    if ($u.Outcome -eq 'Error') { $Out.Detail = "$($Out.Detail) No se ha podido deshacer del todo: $($u.Message) Vuelve a intentarlo en Deshacer.".Trim() }
}

# Ten-second blocks without and with the setting, in an order that a slow drift cannot favour. In the journal
# before the first one: if the light goes out half way, Undo knows.
function Invoke-JuicerWifiPowerTrial {
    param([hashtable]$Tweak, [hashtable]$Out, [scriptblock]$Say, [scriptblock]$Stop)
    $b = Get-JuicerBackend
    $links = & $b.NetLinks
    $link = Get-JuicerRouteLink (& $b.DnsRoute) $links
    if (-not $link -or -not $link.Wireless -or -not (Test-JuicerGateway $link.V4)) { $Out.Detail = 'Este PC no está usando el wifi.'; return }
    $was = Get-JuicerWifiPower
    $r = Invoke-JuicerTweak $Tweak
    if ($r.Outcome -ne 'Aplicado') {
        $Out.Detail = if ($r.Message) { $r.Message } else { 'Tu wifi ya está a máximo rendimiento.' }
        if ($r.Outcome -eq 'NoSeMantuvo') { Undo-JuicerNetTrial $Out $Tweak.Id }
        return
    }
    try {
        $blocks = @()
        $busy = 0
        $order = $false, $true, $true, $false, $true, $false, $false, $true
        for ($i = 0; $i -lt $order.Count; $i++) {
            if (& $Stop) { $Out.Detail = 'Lo has parado a medias. Lo he dejado como estaba.'; return }
            & $Say "Midiendo tu wifi con y sin el ahorro: tramo $($i + 1) de $($order.Count)…"
            Set-JuicerWifiPower $was.Plan $was.Side $(if ($order[$i]) { $was.Max } else { [int]$was.Index })
            Start-Sleep -Milliseconds 1000
            $m = Measure-JuicerNetBlock $link.V4.Gateway $link.Guid
            if ((Get-JuicerPowerSource) -ne $was.Side) { $Out.Detail = 'Has enchufado o quitado el cargador a medias, y así no se puede comparar. Lo he dejado como estaba.'; return }
            if (@($m.Times | Where-Object { $null -ne $_ }).Count -eq 0) { $Out.Detail = 'Tu router no contesta a esta prueba, y sin eso no se puede comparar. Lo he dejado como estaba.'; return }
            if ($m.Use -and $m.Use.Busy) {
                $busy++
                if ($busy -gt 2) { $Out.Detail = 'No se ha podido comparar: este PC no ha dejado de usar internet. Lo he dejado como estaba.'; return }
                $i--
                continue
            }
            $blocks += @{ On = $order[$i]; Times = $m.Times }
        }
        # Cancelled during the last one: somebody who says stop does not find it applied.
        if (& $Stop) { $Out.Detail = 'Lo has parado a medias. Lo he dejado como estaba.'; return }
        $v = Compare-JuicerTrialBlocks $blocks
        if ($v -and $v.Better) {
            $Out.Kept = $true
            $Out.Detail = "Con el ahorro llegaban tarde al menos $($v.BestWithout) de cada 100 respuestas de tu router en cada tramo; sin él, $(if ($v.WorstWith -eq 0) { 'ninguna' } else { "$($v.WorstWith) como mucho" }). Se queda puesto; puedes quitarlo en Deshacer."
        } else {
            $Out.Detail = 'Ahorro del wifi: no ha cambiado nada. Lo he dejado como estaba.'
        }
    } finally {
        if (-not $Out.Kept) { Undo-JuicerNetTrial $Out $Tweak.Id }
    }
}

# How a stretch went, for the text of the trial of the cable.
function Format-JuicerWayStats {
    param([hashtable]$Stats)
    "varía $(Format-JuicerNetNumber $Stats.Jitter) ms y $(if ($Stats.Lost -eq 0) { 'no se pierde ninguna' } elseif ($Stats.Lost -eq 1) { "se pierde 1 de $($Stats.Sent)" } else { "se pierden $($Stats.Lost) de $($Stats.Sent)" })"
}

function Invoke-JuicerCableFirstTrial {
    param([hashtable]$Tweak, [hashtable]$Out, [scriptblock]$Say, [scriptblock]$Stop)
    $b = Get-JuicerBackend
    $links = & $b.NetLinks
    $route = & $b.DnsRoute
    $plan = Get-JuicerCableFirstPlan $route $links
    if ($plan.Skip) { $Out.Detail = $plan.Skip; return }
    $wifi = Get-JuicerRouteLink $route $links
    $cable = Get-JuicerIdleCable $route $links
    # The same router by both ways is what tells the house apart; with two different ones, what they share.
    $to = if ($wifi.V4 -and $wifi.V4.Gateway -eq $cable.V4.Gateway) { [string]$cable.V4.Gateway } else { $script:ConnectionTarget }
    & $Say 'Midiendo por el wifi…'
    $a = Measure-JuicerNetBlock $to $wifi.Guid
    if (@($a.Times | Where-Object { $null -ne $_ }).Count -eq 0 -and $to -ne $script:ConnectionTarget) {
        $to = $script:ConnectionTarget
        $a = Measure-JuicerNetBlock $to $wifi.Guid
    }
    if (& $Stop) { $Out.Detail = 'Lo has parado a medias. No se ha cambiado nada.'; return }
    if ($a.Use -and $a.Use.Busy) { $Out.Detail = 'No se ha podido comparar: este PC está usando internet. No se ha cambiado nada.'; return }
    $r = Invoke-JuicerTweak $Tweak
    if ($r.Outcome -ne 'Aplicado') {
        $Out.Detail = if ($r.Message) { $r.Message } else { 'Windows ya usa antes el cable.' }
        if ($r.Outcome -eq 'NoSeMantuvo') { Undo-JuicerNetTrial $Out $Tweak.Id }
        return
    }
    try {
        Start-Sleep -Milliseconds 2000
        $links = & $b.NetLinks
        $now = Get-JuicerRouteLink (& $b.DnsRoute) $links
        if (-not $now -or $now.Wireless) { $Out.Detail = 'Windows sigue prefiriendo el wifi. Lo he dejado como estaba.'; return }
        & $Say 'Midiendo por el cable…'
        $c = Measure-JuicerNetBlock $to $cable.Guid
        if (& $Stop) { $Out.Detail = 'Lo has parado a medias. Lo he dejado como estaba.'; return }
        if ($c.Use -and $c.Use.Busy) { $Out.Detail = 'No se ha podido comparar: este PC estaba usando internet. Lo he dejado como estaba.'; return }
        $by = Get-JuicerPingStats $a.Times
        $on = Get-JuicerPingStats $c.Times
        $good = Compare-JuicerWayChange $by $on
        if ($null -eq $good) { $Out.Detail = 'Nadie ha contestado a esta prueba y no se ha podido comparar. Lo he dejado como estaba.'; return }
        if ($good) {
            $Out.Kept = $true
            $Out.Detail = "Ahora sales por el cable. Por el wifi, la respuesta $(Format-JuicerWayStats $by); por el cable, $(Format-JuicerWayStats $on)."
        } else {
            $Out.Detail = 'En tu casa va mejor el wifi que ese cable, seguramente porque el cable acaba en un repetidor o un PLC. Lo he dejado como estaba.'
        }
    } finally {
        if (-not $Out.Kept) { Undo-JuicerNetTrial $Out $Tweak.Id }
    }
}

# The ones that are not tried with pings: applied, and what can be seen of them is said.
function Invoke-JuicerNetApply {
    param([hashtable]$Tweak, [hashtable]$Out, [scriptblock]$Say)
    & $Say $(if ($Tweak.Id -eq 'red.wifiescaneo') { 'Comprobando si tu wifi lo admite…' } else { 'Internet se va a cortar unos segundos…' })
    $r = Invoke-JuicerTweak $Tweak
    $Out.Kept = $r.Outcome -in 'Aplicado', 'YaEstaba'
    if (-not $Out.Kept) {
        $Out.Detail = $r.Message
        if ($r.Outcome -eq 'NoSeMantuvo') { Undo-JuicerNetTrial $Out $Tweak.Id }
        return
    }
    switch ($Tweak.Id) {
        'red.eee' { $Out.Detail = 'Hecho. Dentro de una semana, «Mi red» compara los cortes de antes con los de después.' }
        'red.wifiescaneo' { $Out.Detail = "Hecho: tu wifi lo admite. Repite «Vigilar mientras juego» al menos $($script:NetWatchMinMinutes) minutos y se comparan los parones." }
        default {
            $links = & (Get-JuicerBackend).NetLinks
            $wired = @($links | Where-Object { $_ -and -not $_.Wireless -and $_.LinkSpeed -gt 0 }) | Select-Object -First 1
            $Out.Detail = if ($wired) { "Hecho. Tu tarjeta y el router han acordado $(Format-JuicerLinkSpeed $wired.LinkSpeed)." } else { 'Hecho.' }
        }
    }
}

# Tries a network tweak: @{ Kept; Title; Detail }. Kept: it has stayed. Detail: why, to show as it is.
# OnStatus gets a text at each step. ShouldStop: a block that says $true when the person cancels; it is asked only
# between steps, and what was half way is undone before returning.
function Invoke-JuicerNetTrial {
    param([Parameter(Mandatory)][string]$Id, [scriptblock]$OnStatus, [scriptblock]$ShouldStop)
    if ($Id -notin $script:NetTrialIds) { throw "«$Id» no es un ajuste de la red que se pueda probar." }
    $tweak = Find-JuicerTweak $Id
    $out = @{ Kept = $false; Title = $tweak.Title; Detail = '' }
    # One that Windows, or somebody, has taken away since then is put back; not the two that are measured, because what
    # they would compare is not what the journal keeps.
    if ((Test-JuicerNetApplied $Id) -and ($Id -in 'red.wifiahorro', 'red.cableprimero' -or (Get-JuicerTweakState $tweak).State -eq 'Aplicado')) {
        $out.Kept = $true
        $out.Detail = 'Ya está puesto. Para quitarlo, usa Deshacer.'
        return $out
    }
    $say = if ($OnStatus) { $OnStatus } else { { param($t) Write-Verbose $t } }
    $stop = if ($ShouldStop) { $ShouldStop } else { { $false } }
    $script:NetTrialOpen = $Id
    try {
        switch ($Id) {
            'red.wifiahorro' { Invoke-JuicerWifiPowerTrial $tweak $out $say $stop }
            'red.cableprimero' { Invoke-JuicerCableFirstTrial $tweak $out $say $stop }
            default { Invoke-JuicerNetApply $tweak $out $say }
        }
    } finally {
        $script:NetTrialOpen = ''
    }
    Write-JuicerLog "Mi red: prueba de $Id, $(if ($out.Kept) { 'se queda' } else { 'no se queda' }): $($out.Detail)"
    $out
}

# What this PC may try, for how it is connected: @{ Id; Title; Why; Trial; Skip } each, only what applies and is
# not on already. Trial: it is measured and undone by itself. Skip: why it cannot be done right now, or ''.
# State: Get-JuicerHomeNetState's, of which it uses Link, Route, Setup and Vpn; and, when they are there, Links
# (all of NetLinks, not to read them again) and Good ($true: the last measurement at home was fine, and then
# the saving of the wifi is not worth trying).
function Get-JuicerNetTweakOffers {
    param([AllowNull()][hashtable]$State)
    if (-not $State -or -not $State.Link -or $State.Vpn -or $State.Setup -eq 'Movil' -or $State.Link.Mobile) { return }
    $offer = {
        param([string]$Id, [string]$Why, [bool]$Trial, [string]$Skip)
        @{ Id = $Id; Title = (Find-JuicerTweak $Id).Title; Why = $Why; Trial = $Trial; Skip = $Skip }
    }
    $links = if ($State.Links) { $State.Links } else { & (Get-JuicerBackend).NetLinks }
    $wireless = [bool]$State.Link.Wireless
    $idle = if ($wireless) { Get-JuicerIdleCable $State.Route $links } else { $null }

    if ($idle -and -not (Test-JuicerNetApplied 'red.cableprimero')) {
        $plan = Get-JuicerCableFirstPlan $State.Route $links
        & $offer 'red.cableprimero' 'Tienes el cable conectado, pero Windows está usando el wifi. Se mide por los dos y se queda sólo si por el cable va igual o mejor.' $true $plan.Skip
    }
    if ((-not $wireless -or $idle) -and @(Get-JuicerForcedNics).Count -gt 0) {
        & $offer 'reparar.tarjetared' 'Alguien dejó fijada a mano una velocidad baja en tu tarjeta de red. Internet se corta unos segundos.' $false ([string](Get-JuicerRemoteSkip))
    }
    if (-not $wireless -and -not (Test-JuicerNetApplied 'red.eee')) {
        $skip = Get-JuicerEeeSkip
        $remote = Get-JuicerRemoteSkip
        # Only a remote session is worth telling: the other reasons mean that it is not for this PC.
        if (-not $skip -or ($remote -and $skip -eq $remote)) { & $offer 'red.eee' "Tu red por cable se ha cortado $(Get-JuicerLinkDropCount) veces en dos semanas, y tu tarjeta es de las que tienen ese fallo. Internet se corta unos segundos." $false ([string]$skip) }
    }
    if ($wireless -and $State.Good -ne $true -and -not (Test-JuicerNetApplied 'red.wifiahorro') -and -not (Get-JuicerWifiPowerSkip)) {
        & $offer 'red.wifiahorro' 'Tu wifi tiene puesto el ahorro de energía. Se mide con y sin él unos dos minutos, y se queda sólo si se nota.' $true ''
    }
    $helper = & (Get-JuicerBackend).WifiHelperState
    if ($wireless -and -not $helper.Installed -and -not (Get-JuicerWifiScanSkip)) {
        & $offer 'red.wifiescaneo' 'Al vigilar tu wifi hubo parones dentro de casa. Esto puede acortarlos: después se repite la vigilancia y se compara.' $false ''
    }
}
