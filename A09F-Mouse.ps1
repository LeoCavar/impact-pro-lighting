<#
    A09F-Mouse.ps1 - Windows controller for Holtek 04D9:A09F gaming mice
    (Zelotes C-13, E-Signal LUOM G10, Phoenix Void RGB, Fater MCR-9000B,
     MSI M99, Ardor Fury, "Impact Pro", and other rebadges).

    Port of the protocol documented in docs/PROTOCOL.md of
    https://github.com/salahmak/holtek-a09f-config

    Usage:
      .\A09F-Mouse.ps1 show
      .\A09F-Mouse.ps1 backup
      .\A09F-Mouse.ps1 color ff8000 -Yes
      .\A09F-Mouse.ps1 mode neon -Yes
      .\A09F-Mouse.ps1 mode standard -P1 255 -P2 0 -Yes
      .\A09F-Mouse.ps1 palette cycle ff0000 00ff00 0000ff ff8000 ffffff 000000 8000ff 00ffff -Yes
      .\A09F-Mouse.ps1 palette dpi ff0000 00ff00 0000ff ff8000 ffffff 000000 8000ff 00ffff -Yes
      .\A09F-Mouse.ps1 polling 500 -Yes
      .\A09F-Mouse.ps1 restore-lighting -File backup.json -Yes
      .\A09F-Mouse.ps1 restore-buttons -File backup.json -Yes

    ALWAYS run "backup" before changing anything: writes are permanent and
    there is no documented factory-reset command.
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateSet('show', 'backup', 'color', 'mode', 'palette', 'polling',
                 'restore-lighting', 'restore-buttons', 'commit', 'key', 'help')]
    [string]$Action,

    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [string[]]$Rest,

    [switch]$Yes,
    [string]$File
)

$source = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class A09FDriver
{
    const int VID = 0x04D9;
    const int PID = 0xA09F;
    static readonly int[] ADD = { 0x25, -10, -28, 0x76, 0x47, 0x54, -26, 0x76 };
    static readonly byte[] KEY_CHARS = Encoding.ASCII.GetBytes("0123456789ABCDEF");

    // mode encoded as mode | (p1 << 8) | (p2 << 16)
    static readonly Dictionary<string, int> MODES = new Dictionary<string, int> {
        { "off",          0x00 | (0x00 << 8) | (0x00 << 16) },
        { "standard",     0x01 | (0xFF << 8) | (0x00 << 16) },
        { "breathing",    0x02 | (0x03 << 8) | (0x00 << 16) },
        { "neon",         0x03 | (0x03 << 8) | (0xFF << 16) },
        { "wave",         0x04 | (0x03 << 8) | (0xFF << 16) },
        { "key-reaction", 0x05 | (0xFF << 8) | (0x00 << 16) },
        { "trailing",     0x06 | (0x02 << 8) | (0x00 << 16) },
        { "drag",         0x07 | (0x02 << 8) | (0x00 << 16) },
        { "slide",        0x08 | (0xFF << 8) | (0x00 << 16) },
        { "yo-yo",        0x09 | (0xFF << 8) | (0x10 << 16) },
        { "marbles",      0x0A | (0xFF << 8) | (0x01 << 16) },
        { "flying-star",  0x0B | (0xFF << 8) | (0x00 << 16) }
    };
    static readonly int[][] READ_GROUPS = {
        new int[]{0x81,0}, new int[]{0x82,0}, new int[]{0x83,0}, new int[]{0x8B,0},
        new int[]{0x8C,0}, new int[]{0x8D,0}, new int[]{0x90,0}, new int[]{0x90,1},
        new int[]{0x91,0}, new int[]{0x92,0}, new int[]{0x92,1}, new int[]{0x92,2}
    };

    static IntPtr _fh = IntPtr.Zero, _ih = IntPtr.Zero;
    static byte[] _key = null;
    static Mutex _lock = null;
    const string LockName = @"Local\A09F-Mouse-Control";

    static void AcquireLock()
    {
        if (_lock != null) return;
        try { _lock = new Mutex(false, LockName); }
        catch { return; }
        try { if (!_lock.WaitOne(1500)) throw new IOException("Another A09F tool is using the mouse. Close it and retry."); }
        catch (AbandonedMutexException) { }  // previous instance crashed; we own it now
    }

    // ---------------- native imports ----------------
    [StructLayout(LayoutKind.Sequential)]
    struct HIDD_ATTRIBUTES { public uint Size; public ushort VendorID; public ushort ProductID; public ushort VersionNumber; }

    [StructLayout(LayoutKind.Sequential)]
    struct HIDP_CAPS {
        public ushort Usage, UsagePage, InputReportByteLength, OutputReportByteLength, FeatureReportByteLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved;
        public ushort NumberLinkCollectionNodes, NumberInputButtonCaps, NumberInputValueCaps, NumberInputDataIndices;
        public ushort NumberOutputButtonCaps, NumberOutputValueCaps, NumberOutputDataIndices;
        public ushort NumberFeatureButtonCaps, NumberFeatureValueCaps, NumberFeatureDataIndices;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct SP_DEVICE_INTERFACE_DATA { public uint cbSize; public Guid InterfaceClassGuid; public uint Flags; public UIntPtr Reserved; }

    [StructLayout(LayoutKind.Sequential)]
    struct OVERLAPPED { public IntPtr Internal; public IntPtr InternalHigh; public uint Offset; public uint OffsetHigh; public IntPtr hEvent; }

    const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000;
    const uint FILE_SHARE_READ = 1, FILE_SHARE_WRITE = 2, OPEN_EXISTING = 3, FILE_FLAG_OVERLAPPED = 0x40000000;
    const uint DIGCF_PRESENT = 2, DIGCF_DEVICEINTERFACE = 16;
    const uint ERROR_IO_PENDING = 997, WAIT_OBJECT_0 = 0;
    const int ERROR_OPERATION_ABORTED = 995, ERROR_INVALID_HANDLE = 6, ERROR_DEVICE_NOT_CONNECTED = 1167;

    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetAttributes(IntPtr h, out HIDD_ATTRIBUTES a);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetPreparsedData(IntPtr h, out IntPtr p);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_FreePreparsedData(IntPtr p);
    [DllImport("hid.dll", SetLastError = true)] static extern int HidP_GetCaps(IntPtr p, out HIDP_CAPS c);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetFeature(IntPtr h, byte[] buf, uint len);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_SetFeature(IntPtr h, byte[] buf, uint len);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFile(string path, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(IntPtr h, byte[] buf, uint n, out uint read, ref OVERLAPPED ov);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(IntPtr h, byte[] buf, uint n, out uint written, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetOverlappedResult(IntPtr h, ref OVERLAPPED ov, out uint read, bool wait);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CancelIoEx(IntPtr h, ref OVERLAPPED ov);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateEvent(IntPtr sec, bool manual, bool initial, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr h, uint ms);

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr SetupDiGetClassDevs(ref Guid cls, string enumerator, IntPtr parent, uint flags);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr devInfo, ref Guid cls, uint index, ref SP_DEVICE_INTERFACE_DATA iface);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr set, ref SP_DEVICE_INTERFACE_DATA iface, IntPtr detail, int size, out int required, IntPtr devInfo);
    [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

    // ---------------- packet layer ----------------
    public static byte[] Packet(int cmd, int a1, int a2, int a3, int a4, int a5, int a6)
    {
        int[] b = { a1, a2, a3, a4, a5, a6 };
        byte[] p = new byte[8];
        p[0] = (byte)cmd;
        int sum = cmd;
        for (int i = 0; i < 6; i++) { p[i + 1] = (byte)b[i]; sum += b[i]; }
        p[7] = (byte)((0xFF - sum) & 0xFF);
        return p;
    }
    public static byte[] Packet(int cmd, params int[] data)
    {
        int[] d = new int[6];
        for (int i = 0; i < Math.Min(6, data.Length); i++) d[i] = data[i];
        return Packet(cmd, d[0], d[1], d[2], d[3], d[4], d[5]);
    }

    static byte[] DescrambleQ(byte[] c)
    {
        byte[] v = new byte[8];
        for (int i = 0; i < 8; i++) v[i] = (byte)((c[i] - ADD[i]) & 0xFF);
        ulong x = 0;
        for (int i = 0; i < 8; i++) x = (x << 8) | v[i];
        ulong y = (x >> 3) | (x << 61);
        byte[] q = new byte[8];
        for (int i = 0; i < 8; i++) q[i] = (byte)(y >> (56 - 8 * i));
        return q;
    }

    public static byte[] Scramble(byte[] p, byte[] k)
    {
        int[] q = new int[8];
        q[0] = p[5]; q[1] = p[4] ^ k[0]; q[2] = p[7] ^ k[1]; q[3] = p[6] ^ k[2];
        q[4] = p[1] ^ k[3]; q[5] = p[0] ^ k[4]; q[6] = p[3] ^ k[5]; q[7] = p[2];
        byte[] r = new byte[8];
        for (int i = 0; i < 8; i++)
            r[i] = (byte)(((((q[i] << 3) & 0xFF) | (q[(i + 1) % 8] >> 5)) + ADD[i]) & 0xFF);
        return r;
    }

    public static byte[] Unscramble(byte[] c, byte[] k)
    {
        byte[] q = DescrambleQ(c);
        byte[] p = new byte[8];
        p[5] = q[0]; p[4] = (byte)(q[1] ^ k[0]); p[7] = (byte)(q[2] ^ k[1]); p[6] = (byte)(q[3] ^ k[2]);
        p[1] = (byte)(q[4] ^ k[3]); p[0] = (byte)(q[5] ^ k[4]); p[3] = (byte)(q[6] ^ k[5]); p[2] = q[7];
        return p;
    }

    static bool IsHexChar(byte b) { return (b >= (byte)'0' && b <= (byte)'9') || (b >= (byte)'A' && b <= (byte)'F'); }

    static byte[] KeyFromIdle(byte[] c)
    {
        byte[] q = DescrambleQ(c);
        if (q[0] != 0 || q[7] != 0) return null;
        for (int i = 1; i <= 6; i++) if (!IsHexChar(q[i])) return null;
        byte[] k = new byte[6];
        for (int i = 0; i < 6; i++) k[i] = q[i + 1];
        return k;
    }

    static List<byte[]> KeyCandidates(byte[] c)
    {
        byte[] q = DescrambleQ(c);
        var list = new List<byte[]>();
        if (q[0] != 0) return list;
        foreach (byte k3 in KEY_CHARS)
            foreach (byte k5 in KEY_CHARS)
                list.Add(new byte[] { q[1], q[2], q[3], k3, q[5], k5 });
        return list;
    }

    // ---------------- device layer ----------------
    static byte[] GetFeature()
    {
        byte[] buf = new byte[9];
        if (!HidD_GetFeature(_fh, buf, 9)) throw new IOException("HidD_GetFeature failed, Win32=" + Marshal.GetLastWin32Error());
        byte[] d = new byte[8];
        Array.Copy(buf, 1, d, 0, 8);
        return d;
    }

    static void SetFeature(byte[] wire)
    {
        byte[] buf = new byte[9];
        buf[0] = 0;
        Array.Copy(wire, 0, buf, 1, 8);
        if (!HidD_SetFeature(_fh, buf, 9)) throw new IOException("HidD_SetFeature failed, Win32=" + Marshal.GetLastWin32Error());
    }

    static void Send(byte[] plain)
    {
        SetFeature(Scramble(plain, _key));
        Thread.Sleep(20);
    }

    static void CloseHandles()
    {
        if (_ih != IntPtr.Zero && _ih != new IntPtr(-1)) { CloseHandle(_ih); _ih = IntPtr.Zero; }
        if (_fh != IntPtr.Zero && _fh != new IntPtr(-1)) { CloseHandle(_fh); _fh = IntPtr.Zero; }
    }

    static void Reopen()
    {
        CloseHandles();
        Open();
    }

    static byte[] ReadInput(int timeout, bool allowReopen = true)
    {
        if (_ih == IntPtr.Zero || _ih == new IntPtr(-1))
        {
            if (!allowReopen) return new byte[0];
            Reopen();
        }
        OVERLAPPED ov = new OVERLAPPED();
        IntPtr ev = CreateEvent(IntPtr.Zero, false, false, null);
        ov.hEvent = ev;
        try
        {
            // Windows input report length is 33 (1 report-ID byte + 32 data bytes).
            byte[] buf = new byte[33];
            uint read = 0;
            bool ok = ReadFile(_ih, buf, 33, out read, ref ov);
            int err = Marshal.GetLastWin32Error();
            if (!ok)
            {
                if (err == ERROR_IO_PENDING)
                {
                    uint w = WaitForSingleObject(ev, (uint)timeout);
                    if (w != WAIT_OBJECT_0)
                    {
                        CancelIoEx(_ih, ref ov);
                        uint dummy = 0;
                        // Let the aborted I/O finish before this OVERLAPPED/event goes away.
                        GetOverlappedResult(_ih, ref ov, out dummy, true);
                        return new byte[0];
                    }
                    if (!GetOverlappedResult(_ih, ref ov, out read, false)) return new byte[0];
                }
                else if (allowReopen && (err == ERROR_DEVICE_NOT_CONNECTED ||
                                         err == ERROR_OPERATION_ABORTED || err == ERROR_INVALID_HANDLE))
                {
                    // The device was replugged or the handle went stale: reconnect once.
                    Reopen();
                    return ReadInput(timeout, false);
                }
                else throw new IOException("ReadFile failed, Win32=" + err);
            }
            if (read <= 1) return new byte[0];
            byte[] result = new byte[read - 1];  // drop the leading report-ID byte
            Array.Copy(buf, 1, result, 0, (int)read - 1);
            return result;
        }
        finally { if (ev != IntPtr.Zero) CloseHandle(ev); }
    }

    struct Reply { public byte[] Values; public byte[] Data; }

    static Reply Read(int cmd, int arg)
    {
        while (ReadInput(15).Length > 0) { }
        Send(Packet(cmd, arg));
        Thread.Sleep(30);
        byte[] raw = Unscramble(GetFeature(), _key);
        if (raw[0] != (byte)cmd)
            throw new IOException("Unexpected reply to " + cmd.ToString("X2") + ": " + BitConverter.ToString(raw));
        Reply r = new Reply();
        r.Values = new byte[6];
        Array.Copy(raw, 1, r.Values, 0, 6);
        int want = (cmd == 0x90 || cmd == 0x91) ? 32 : (cmd == 0x92 ? 64 : 0);
        var data = new List<byte>();
        DateTime t0 = DateTime.Now;
        while (data.Count < want && (DateTime.Now - t0).TotalMilliseconds < 600)
        {
            byte[] x = ReadInput(30);
            if (x.Length > 0) data.AddRange(x);
        }
        r.Data = data.ToArray();
        return r;
    }

    static string KeyPath()
    {
        string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "A09F-Tools");
        Directory.CreateDirectory(dir);
        return Path.Combine(dir, "key.txt");
    }

    static bool Probe(byte[] key)
    {
        SetFeature(Scramble(Packet(0x83), key));
        Thread.Sleep(15);
        return Unscramble(GetFeature(), key)[0] == 0x83;
    }

    static byte[] DetectKey()
    {
        string cache = null;
        try { cache = File.ReadAllText(KeyPath()).Trim().ToUpperInvariant(); } catch { }
        byte[] idle = GetFeature();
        byte[] exact = KeyFromIdle(idle);
        var candidates = new List<byte[]>();
        if (cache != null && cache.Length == 6)
        {
            byte[] k = Encoding.ASCII.GetBytes(cache);
            bool ok = true;
            foreach (byte b in k) if (!IsHexChar(b)) ok = false;
            if (ok) candidates.Add(k);
        }
        if (exact != null) candidates.Add(exact);
        candidates.AddRange(KeyCandidates(idle));
        foreach (byte[] k in candidates)
        {
            if (Probe(k))
            {
                try { File.WriteAllText(KeyPath(), Encoding.ASCII.GetString(k)); } catch { }
                return k;
            }
        }
        throw new IOException("Could not detect scramble key. Replug the mouse and retry.");
    }

    static void Open()
    {
        AcquireLock();
        if (_fh != IntPtr.Zero)
        {
            // Reuse the handle only if the device still answers a feature read.
            byte[] probe = new byte[9];
            if (HidD_GetFeature(_fh, probe, 9)) return;
            int err = Marshal.GetLastWin32Error();
            if (err != ERROR_DEVICE_NOT_CONNECTED && err != ERROR_INVALID_HANDLE &&
                err != ERROR_OPERATION_ABORTED) return;
            CloseHandles();
        }
        Guid hidGuid = new Guid("4d1e55b2-f16f-11cf-88cb-001111000030");
        IntPtr set = SetupDiGetClassDevs(ref hidGuid, null, IntPtr.Zero, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (set == IntPtr.Zero || set == new IntPtr(-1)) throw new IOException("SetupDiGetClassDevs failed");
        try
        {
            for (uint i = 0; ; i++)
            {
                SP_DEVICE_INTERFACE_DATA iface = new SP_DEVICE_INTERFACE_DATA();
                iface.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
                if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref hidGuid, i, ref iface)) break;
                int required = 0;
                SetupDiGetDeviceInterfaceDetail(set, ref iface, IntPtr.Zero, 0, out required, IntPtr.Zero);
                if (required <= 4) continue;
                IntPtr detail = Marshal.AllocHGlobal(required);
                try
                {
                    Marshal.WriteInt32(detail, 0, IntPtr.Size == 8 ? 8 : 6);
                    if (!SetupDiGetDeviceInterfaceDetail(set, ref iface, detail, required, out required, IntPtr.Zero)) continue;
                    string path = Marshal.PtrToStringUni(new IntPtr(detail.ToInt64() + 4));
                    IntPtr h = CreateFile(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                          IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
                    if (h == IntPtr.Zero || h == new IntPtr(-1)) continue;
                    HIDD_ATTRIBUTES attr = new HIDD_ATTRIBUTES();
                    attr.Size = (uint)Marshal.SizeOf(typeof(HIDD_ATTRIBUTES));
                    HIDP_CAPS caps;
                    IntPtr prep;
                    bool good = false;
                    if (HidD_GetAttributes(h, out attr) && attr.VendorID == VID && attr.ProductID == PID
                        && HidD_GetPreparsedData(h, out prep))
                    {
                        // HidP_STATUS_SUCCESS is 0x00110000, not zero.
                        if (HidP_GetCaps(prep, out caps) == 0x00110000)
                            good = caps.UsagePage == 0xFF00;
                        HidD_FreePreparsedData(prep);
                    }
                    if (!good) { CloseHandle(h); continue; }
                    _fh = h;
                    _ih = CreateFile(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                     IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, IntPtr.Zero);
                    if (_ih == IntPtr.Zero || _ih == new IntPtr(-1))
                        throw new IOException("Could not open overlapped input handle");
                }
                finally { Marshal.FreeHGlobal(detail); }
                if (_fh != IntPtr.Zero) break;
            }
        }
        finally { SetupDiDestroyDeviceInfoList(set); }
        if (_fh == IntPtr.Zero) throw new IOException("Holtek 04D9:A09F config interface (usage page FF00) not found");
        _key = DetectKey();
    }

    public static string Init()
    {
        Open();
        return Encoding.ASCII.GetString(_key);
    }

    static byte[] ParseRgb(string hex)
    {
        string h = hex.Trim().TrimStart('#').Replace(" ", "");
        if (h.Length != 6) throw new ArgumentException("Colour must be RRGGBB (6 hex digits)");
        byte[] b = new byte[3];
        for (int i = 0; i < 3; i++) b[i] = Convert.ToByte(h.Substring(i * 2, 2), 16);
        return b;
    }

    static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }

    public static Dictionary<string, object> Dump()
    {
        Open();
        var o = new Dictionary<string, object>();
        o["key"] = Encoding.ASCII.GetString(_key);
        o["vidpid"] = "04d9:a09f";
        foreach (int[] g in READ_GROUPS)
        {
            Reply r = Read(g[0], g[1]);
            o[g[0].ToString("x2") + ":" + g[1]] = new Dictionary<string, string> {
                { "reply", Hex(r.Values) }, { "data", Hex(r.Data) }
            };
        }
        return o;
    }

    public static string Show()
    {
        Dictionary<string, object> d = Dump();
        var sb = new StringBuilder();
        sb.AppendLine("key             " + d["key"]);
        byte[] c = ParseRgb((string)((Dictionary<string,string>)d["8c:0"])["reply"].Substring(0, 6));
        byte[] md = new byte[3];
        string m = ((Dictionary<string,string>)d["8d:0"])["reply"];
        for (int i = 0; i < 3; i++) md[i] = Convert.ToByte(m.Substring(i * 2, 2), 16);
        string modeName = "unknown";
        foreach (var kv in MODES) if (kv.Value == (md[0] | (md[1] << 8) | (md[2] << 16))) modeName = kv.Key;
        sb.AppendLine("colour          #" + Hex(c));
        sb.AppendLine("effect          " + modeName + " (raw " + Hex(md) + ")");
        int div = Convert.ToInt32(((Dictionary<string,string>)d["81:0"])["reply"].Substring(0, 2), 16);
        sb.AppendLine("polling rate    " + (div > 0 ? (1000 / div).ToString() : "?") + " Hz (div " + div + ")");
        foreach (string p in new string[] { "90:0", "90:1" })
        {
            string h = ((Dictionary<string,string>)d[p])["data"];
            var parts = new List<string>();
            for (int i = 0; i + 6 <= 48 && i + 6 <= h.Length; i += 6) parts.Add("#" + h.Substring(i, 6));
            sb.AppendLine(p == "90:0" ? "cycle palette  " + string.Join(" ", parts) : "DPI colours    " + string.Join(" ", parts));
        }
        sb.AppendLine("DPI table       " + ((Dictionary<string,string>)d["91:0"])["data"].Substring(0, Math.Min(16, ((Dictionary<string,string>)d["91:0"])["data"].Length)));
        return sb.ToString();
    }

    static void VerifyColor(byte[] want)
    {
        byte[] got = Read(0x8C, 0).Values;
        if (got[0] != want[0] || got[1] != want[1] || got[2] != want[2])
            throw new IOException("Colour mismatch on readback: got " + Hex(got));
    }
    static void VerifyMode(int mode, int p1, int p2)
    {
        byte[] got = Read(0x8D, 0).Values;
        if (got[0] != (byte)mode || got[1] != (byte)p1 || got[2] != (byte)p2)
            throw new IOException("Effect mismatch on readback: got " + Hex(got));
    }

    public static string SetColor(string hex)
    {
        Open();
        byte[] rgb = ParseRgb(hex);
        int mode = Read(0x8D, 0).Values[0];
        Send(Packet(0x0C, rgb[0], rgb[1], rgb[2]));
        if (mode != 0x01) Send(Packet(0x0D, 0x01, 0xFF, 0x00));

        // This firmware drives the visible LEDs from the colour tables, not
        // only from the wheel-colour register. Fill all three so a static
        // colour is actually visible on every zone.
        byte[] table = new byte[32];
        for (int i = 0; i < 8; i++) Array.Copy(rgb, 0, table, i * 3, 3);
        WriteBlock(0x10, 0, 0x18, table);
        WriteBlock(0x10, 1, 0x18, table);
        Send(Packet(0x08, 0xAA, 0xCC, 0xEE));

        VerifyColor(rgb);
        VerifyMode(0x01, 0xFF, 0x00);
        byte[] pal = Read(0x90, 0).Data;
        for (int i = 0; i < 24; i++)
            if (i < pal.Length && pal[i] != table[i])
                throw new IOException("Palette mismatch on readback");
        return "OK: static colour #" + Hex(rgb) + " applied to all colour registers and verified";
    }

    public static string SetMode(string name, int p1, int p2)
    {
        Open();
        string key = name.ToLowerInvariant();
        if (!MODES.ContainsKey(key)) throw new ArgumentException("Unknown effect: " + name);
        int v = MODES[key];
        int m = v & 0xFF, dp1 = (v >> 8) & 0xFF, dp2 = (v >> 16) & 0xFF;
        if (p1 >= 0) dp1 = p1;
        if (p2 >= 0) dp2 = p2;
        Send(Packet(0x0D, m, dp1, dp2));
        VerifyMode(m, dp1, dp2);
        return "OK: effect " + key + " (mode " + m.ToString("X2") + " params " + dp1.ToString("X2") + " " + dp2.ToString("X2") + ") verified";
    }

    static byte[] WriteBlock(int cmd, int page, int length, byte[] data)
    {
        Send(Packet(cmd, page, length));
        for (int i = 0; i < data.Length; i += 32)
        {
            byte[] report = new byte[33];
            report[0] = 0;
            Array.Copy(data, i, report, 1, Math.Min(32, data.Length - i));
            // hidraw write() maps to WriteFile (interrupt OUT) on Windows,
            // not HidD_SetOutputReport - the latter times out on this firmware.
            uint written = 0;
            if (!WriteFile(_fh, report, 33, out written, IntPtr.Zero) || written != 33)
                throw new IOException("WriteFile failed, Win32=" + Marshal.GetLastWin32Error());
            Thread.Sleep(25);
        }
        Thread.Sleep(120);
        return Read(cmd | 0x80, page).Data;
    }

    public static string SetPalette(string table, string colors)
    {
        Open();
        int page = table.ToLowerInvariant() == "cycle" ? 0 : 1;
        string[] parts = colors.Split(new char[] { ' ', ',', ';' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length != 8) throw new ArgumentException("Exactly 8 RRGGBB colours are required");
        byte[] data = new byte[32];
        for (int i = 0; i < 8; i++)
        {
            byte[] rgb = ParseRgb(parts[i]);
            Array.Copy(rgb, 0, data, i * 3, 3);
        }
        byte[] old = Read(0x90, page).Data;
        byte[] back = WriteBlock(0x10, page, 0x18, data);
        int n = Math.Min(32, back.Length);
        for (int i = 0; i < n; i++) if (back[i] != data[i]) throw new IOException("Palette mismatch on readback");
        return "OK: " + table + " palette written and verified";
    }

    public static string SetPolling(int hz)
    {
        Open();
        int div;
        switch (hz) { case 1000: div = 1; break; case 500: div = 2; break; case 250: div = 4; break; case 125: div = 8; break;
            default: throw new ArgumentException("Polling must be 1000, 500, 250 or 125 Hz"); }
        Send(Packet(0x01, div));
        byte[] got = Read(0x81, 0).Values;
        if (got[0] != (byte)div) throw new IOException("Polling mismatch on readback: " + Hex(got));
        return "OK: polling " + hz + " Hz (divider " + div + ") verified";
    }

    public static string RestoreLighting(string colorHex, string modeHex)
    {
        Open();
        byte[] rgb = ParseRgb(colorHex);
        if (modeHex.Length < 6) throw new ArgumentException("Bad saved effect");
        int m = Convert.ToInt32(modeHex.Substring(0, 2), 16);
        int p1 = Convert.ToInt32(modeHex.Substring(2, 2), 16);
        int p2 = Convert.ToInt32(modeHex.Substring(4, 2), 16);
        Send(Packet(0x0C, rgb[0], rgb[1], rgb[2]));
        Send(Packet(0x0D, m, p1, p2));
        VerifyColor(rgb);
        VerifyMode(m, p1, p2);
        return "OK: lighting restored from backup and verified";
    }

    public static string RestoreButtons(string dataHex)
    {
        Open();
        string h = dataHex.Replace(" ", "");
        if (h.Length < 128) throw new ArgumentException("Bad saved button map");
        byte[] data = new byte[64];
        for (int i = 0; i < 64; i++) data[i] = Convert.ToByte(h.Substring(i * 2, 2), 16);
        if (Read(0x92, 1).Data.Length < 64) throw new IOException("Could not read current button map");
        byte[] back = WriteBlock(0x12, 1, 0x40, data);
        for (int i = 0; i < 64; i++) if (back[i] != data[i]) throw new IOException("Button map mismatch on readback");
        return "OK: button map restored from backup and verified";
    }

    public static string Commit()
    {
        Open();
        Send(Packet(0x08, 0xAA, 0xCC, 0xEE));
        return "OK: vendor commit/save packet sent";
    }
}
'@

try {
    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
} catch {
    Write-Error "Failed to compile the HID driver: $($_.Exception.Message)"
    exit 1
}

$script:BackupDir = Join-Path $env:LOCALAPPDATA 'A09F-Tools\backups'

function Confirm-Write([string]$what) {
    if ($Yes) { return }
    Write-Host "About to write PERMANENTLY to the mouse: $what" -ForegroundColor Yellow
    $a = Read-Host 'Continue? [y/N]'
    if ($a.Trim().ToLowerInvariant() -ne 'y') { Write-Host 'Aborted.'; exit 0 }
}

function Get-BackupFile() {
    if ($File) { return $File }
    return Join-Path $script:BackupDir ('config-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
}

switch ($Action) {
    'help' {
        Get-Content -Path $PSCommandPath | Select-Object -First 24
    }
    'key' {
        try { [A09FDriver]::Init() } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'show' {
        try { [A09FDriver]::Show() } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'backup' {
        try {
            $cfg = [A09FDriver]::Dump()
            $path = Get-BackupFile
            $dir = Split-Path -Parent $path
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding UTF8
            Write-Host "Backup saved to $path" -ForegroundColor Green
            [A09FDriver]::Show()
        } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'color' {
        if ($Rest.Count -lt 1) { Write-Error 'Usage: color RRGGBB'; exit 1 }
        Confirm-Write "static colour #$($Rest[0]) (effect will be set to Standard)"
        try { [A09FDriver]::SetColor($Rest[0]) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'mode' {
        if ($Rest.Count -lt 1) { Write-Error 'Usage: mode NAME [--p1 N] [--p2 N]'; exit 1 }
        $p1 = -1; $p2 = -1
        for ($i = 1; $i -lt $Rest.Count; $i++) {
            if ($Rest[$i] -eq '--p1' -and $i + 1 -lt $Rest.Count) { $p1 = [int]$Rest[++$i] }
            if ($Rest[$i] -eq '--p2' -and $i + 1 -lt $Rest.Count) { $p2 = [int]$Rest[++$i] }
        }
        Confirm-Write "lighting effect '$($Rest[0])'"
        try { [A09FDriver]::SetMode($Rest[0], $p1, $p2) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'palette' {
        if ($Rest.Count -lt 9) { Write-Error 'Usage: palette cycle|dpi C1 C2 C3 C4 C5 C6 C7 C8'; exit 1 }
        $table = $Rest[0]
        if ($table -notin @('cycle', 'dpi')) { Write-Error 'Table must be cycle or dpi'; exit 1 }
        $colors = $Rest[1..8]
        Confirm-Write "$table colour palette"
        try { [A09FDriver]::SetPalette($table, ($colors -join ' ')) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'commit' {
        Confirm-Write 'vendor commit/save packet (08 aa cc ee)'
        try { [A09FDriver]::Commit() } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'polling' {
        if ($Rest.Count -lt 1) { Write-Error 'Usage: polling 1000|500|250|125'; exit 1 }
        Confirm-Write "polling rate $($Rest[0]) Hz"
        try { [A09FDriver]::SetPolling([int]$Rest[0]) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'restore-lighting' {
        if (-not $File) { Write-Error '-File is required (path to a backup JSON)'; exit 1 }
        try {
            $cfg = Get-Content -LiteralPath $File -Raw | ConvertFrom-Json
            $col = $cfg.'8c:0'.reply.Substring(0, 6)
            $md = $cfg.'8d:0'.reply.Substring(0, 6)
        } catch { Write-Error "Could not read backup: $($_.Exception.Message)"; exit 1 }
        Confirm-Write "restore colour #$col and effect $md from $File"
        try { [A09FDriver]::RestoreLighting($col, $md) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
    'restore-buttons' {
        if (-not $File) { Write-Error '-File is required (path to a backup JSON)'; exit 1 }
        try { $cfg = Get-Content -LiteralPath $File -Raw | ConvertFrom-Json; $data = $cfg.'92:1'.data } catch { Write-Error "Could not read backup: $($_.Exception.Message)"; exit 1 }
        Confirm-Write "restore button map from $File"
        try { [A09FDriver]::RestoreButtons($data) } catch { Write-Error $_.Exception.Message; exit 1 }
    }
}
