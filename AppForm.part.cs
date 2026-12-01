// WinForms front end appended to the reverse-engineered A09FDriver class.
using System.Text.RegularExpressions;
using System.Windows.Forms;
using System.Drawing;

public static class Program
{
    [STAThread]
    public static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainForm());
    }
}

public class MainForm : Form
{
    private Label _info;
    private Label _status;
    private ToolTip _tip;
    private TextBox _log;
    private TextBox _hex;
    private ComboBox _effect;
    private ComboBox _polling;
    private NumericUpDown _p1, _p2;
    private readonly Button[] _pal = new Button[8];
    private readonly Color[] _palColors = new Color[8];

    private static readonly string BackupFolder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "A09F-Tools", "backups");

    public MainForm()
    {
        Text = "Impact Pro Lighting  -  Holtek 04D9:A09F";
        ClientSize = new Size(700, 630);
        Font = new Font("Segoe UI", 9);
        BackColor = Color.FromArgb(246, 247, 250);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        _tip = new ToolTip { AutoPopDelay = 5000, InitialDelay = 400 };
        BuildUi();
        Shown += (s, e) => RefreshStatus();
    }

    private void BuildUi()
    {
        _info = new Label { Location = new Point(16, 14), Size = new Size(506, 42), Font = new Font("Segoe UI", 9), ForeColor = Color.FromArgb(35, 45, 65) };
        Controls.Add(_info);
        _status = new Label { Text = "●", Location = new Point(530, 18), Size = new Size(40, 30), Font = new Font("Segoe UI", 18), ForeColor = Color.Silver, TextAlign = ContentAlignment.MiddleCenter };
        Controls.Add(_status);
        Button refresh = new Button { Text = "Refresh", Location = new Point(585, 18), Size = new Size(98, 30) };
        refresh.Click += (s, e) => RefreshStatus();
        _tip.SetToolTip(refresh, "Re-read all settings from the mouse");
        Controls.Add(refresh);

        GroupBox gbColor = new GroupBox { Text = "Static colour", Location = new Point(16, 68), Size = new Size(330, 142) };
        _hex = new TextBox { Location = new Point(14, 30), Size = new Size(120, 24), Text = "ff0000" };
        gbColor.Controls.Add(_hex);
        Button pick = new Button { Text = "Pick...", Location = new Point(142, 29), Size = new Size(70, 26) };
        pick.Click += (s, e) => { using (ColorDialog d = new ColorDialog()) { if (d.ShowDialog() == DialogResult.OK) _hex.Text = d.Color.R.ToString("x2") + d.Color.G.ToString("x2") + d.Color.B.ToString("x2"); } };
        gbColor.Controls.Add(pick);
        Button applyColor = new Button { Text = "Apply static colour", Location = new Point(14, 68), Size = new Size(200, 30) };
        applyColor.Click += (s, e) => Run(() => { A09FDriver.SetColor(_hex.Text); RefreshStatus(); }, "static colour #" + _hex.Text);
        _tip.SetToolTip(applyColor, "Applies this colour to the wheel, cycle palette and DPI colours");
        gbColor.Controls.Add(applyColor);
        gbColor.Controls.Add(new Label { Text = "RRGGBB hex. Sets the Standard effect automatically.", Location = new Point(14, 108), Size = new Size(300, 20), ForeColor = Color.Gray });
        Controls.Add(gbColor);

        GroupBox gbEffect = new GroupBox { Text = "Lighting effect", Location = new Point(358, 68), Size = new Size(326, 142) };
        gbEffect.Controls.Add(new Label { Text = "Effect", Location = new Point(14, 15), Size = new Size(100, 16) });
        gbEffect.Controls.Add(new Label { Text = "P1", Location = new Point(196, 15), Size = new Size(40, 16) });
        gbEffect.Controls.Add(new Label { Text = "P2", Location = new Point(252, 15), Size = new Size(40, 16) });
        _effect = new ComboBox { Location = new Point(14, 34), Size = new Size(170, 24), DropDownStyle = ComboBoxStyle.DropDownList };
        _effect.Items.AddRange(new object[] { "off", "standard", "breathing", "neon", "wave", "key-reaction", "trailing", "drag", "slide", "yo-yo", "marbles", "flying-star" });
        _effect.SelectedIndex = 1;
        gbEffect.Controls.Add(_effect);
        _p1 = new NumericUpDown { Location = new Point(194, 34), Size = new Size(50, 24), Minimum = -1, Maximum = 255, Value = -1 };
        _p2 = new NumericUpDown { Location = new Point(250, 34), Size = new Size(50, 24), Minimum = -1, Maximum = 255, Value = -1 };
        gbEffect.Controls.Add(_p1); gbEffect.Controls.Add(_p2);
        Button applyEffect = new Button { Text = "Apply effect", Location = new Point(14, 73), Size = new Size(200, 30) };
        applyEffect.Click += (s, e) => Run(() => { A09FDriver.SetMode(_effect.Text, (int)_p1.Value, (int)_p2.Value); RefreshStatus(); }, "effect " + _effect.Text);
        _tip.SetToolTip(applyEffect, "P1/P2 are speed/brightness/length; -1 uses the effect default");
        gbEffect.Controls.Add(applyEffect);
        gbEffect.Controls.Add(new Label { Text = "P1 / P2 = -1 uses the effect default.", Location = new Point(14, 112), Size = new Size(290, 20), ForeColor = Color.Gray });
        Controls.Add(gbEffect);

        GroupBox gbPalette = new GroupBox { Text = "Cycle palette (8 colours)", Location = new Point(16, 224), Size = new Size(330, 130) };
        for (int i = 0; i < 8; i++)
        {
            int idx = i;
            Button b = new Button { Location = new Point(14 + (i % 4) * 76, 26 + (i / 4) * 34), Size = new Size(68, 28), BackColor = Color.Black, Text = (i + 1).ToString() };
            b.Click += (s, e) => { using (ColorDialog d = new ColorDialog()) { if (d.ShowDialog() == DialogResult.OK) { _palColors[idx] = d.Color; b.BackColor = d.Color; } } };
            _pal[i] = b;
            gbPalette.Controls.Add(b);
        }
        Button applyPal = new Button { Text = "Write cycle palette to mouse", Location = new Point(14, 98), Size = new Size(220, 26) };
        applyPal.Click += (s, e) => Run(() =>
        {
            string colors = "";
            for (int i = 0; i < 8; i++) colors += _palColors[i].R.ToString("x2") + _palColors[i].G.ToString("x2") + _palColors[i].B.ToString("x2") + " ";
            A09FDriver.SetPalette("cycle", colors);
            A09FDriver.Commit();
        }, "cycle palette");
        _tip.SetToolTip(applyPal, "Click a numbered swatch to pick a colour, then write all 8");
        gbPalette.Controls.Add(applyPal);
        Controls.Add(gbPalette);

        GroupBox gbDev = new GroupBox { Text = "Device", Location = new Point(358, 224), Size = new Size(326, 130) };
        gbDev.Controls.Add(new Label { Text = "Polling rate", Location = new Point(14, 24), Size = new Size(90, 20) });
        _polling = new ComboBox { Location = new Point(105, 22), Size = new Size(80, 24), DropDownStyle = ComboBoxStyle.DropDownList };
        _polling.Items.AddRange(new object[] { 1000, 500, 250, 125 });
        _polling.SelectedItem = 500;
        gbDev.Controls.Add(_polling);
        Button applyPoll = new Button { Text = "Apply", Location = new Point(195, 21), Size = new Size(110, 26) };
        applyPoll.Click += (s, e) => Run(() => A09FDriver.SetPolling((int)_polling.SelectedItem), "polling " + _polling.SelectedItem + " Hz");
        gbDev.Controls.Add(applyPoll);
        Button backup = new Button { Text = "Backup", Location = new Point(14, 62), Size = new Size(82, 28) };
        backup.Click += (s, e) => Run(() => DoBackup(), "backup saved");
        _tip.SetToolTip(backup, "Save the full on-board configuration before experimenting");
        gbDev.Controls.Add(backup);
        Button restoreLight = new Button { Text = "Restore lighting", Location = new Point(103, 62), Size = new Size(105, 28) };
        restoreLight.Click += (s, e) => Run(() => Restore(false), "lighting restored");
        gbDev.Controls.Add(restoreLight);
        Button restoreBtns = new Button { Text = "Restore buttons", Location = new Point(215, 62), Size = new Size(95, 28) };
        restoreBtns.Click += (s, e) => Run(() => Restore(true), "buttons restored");
        gbDev.Controls.Add(restoreBtns);
        gbDev.Controls.Add(new Label { Text = "Writes are permanent. Back up before experimenting.", Location = new Point(14, 100), Size = new Size(300, 20), ForeColor = Color.Firebrick });
        Controls.Add(gbDev);

        Controls.Add(new Label { Text = "Log", Location = new Point(16, 368), Size = new Size(100, 20), Font = new Font("Segoe UI", 9, FontStyle.Bold) });
        Controls.Add(new Label { Text = "v1.0  -  Holtek 04d9:a09f  -  writes are permanent", Location = new Point(330, 368), Size = new Size(354, 20), ForeColor = Color.Gray, TextAlign = ContentAlignment.MiddleRight });
        _log = new TextBox { Location = new Point(16, 390), Size = new Size(668, 222), Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Font = new Font("Consolas", 9), BackColor = Color.White };
        Controls.Add(_log);
    }

    private void Log(string text)
    {
        _log.AppendText(DateTime.Now.ToString("HH:mm:ss") + "  " + text + Environment.NewLine);
        _log.SelectionStart = _log.TextLength;
        _log.ScrollToCaret();
    }

    private void Run(Action action, string what)
    {
        Cursor = Cursors.WaitCursor;
        try { action(); Log("OK: " + what); }
        catch (Exception ex) { Log("ERROR: " + ex.Message); MessageBox.Show(this, ex.Message, "Error", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        finally { Cursor = Cursors.Default; }
    }

    private void RefreshStatus()
    {
      try
      {
        Dictionary<string, object> d = A09FDriver.Dump();
        Dictionary<string, string> col = (Dictionary<string, string>)d["8c:0"];
        Dictionary<string, string> md = (Dictionary<string, string>)d["8d:0"];
        Dictionary<string, string> poll = (Dictionary<string, string>)d["81:0"];
        int div = Convert.ToInt32(poll["reply"].Substring(0, 2), 16);
        _info.Text = "VID/PID 04d9:a09f   key " + (string)d["key"] +
                     "   colour #" + col["reply"].Substring(0, 6) +
                     "   effect " + md["reply"].Substring(0, 6) +
                     "   polling " + (div > 0 ? (1000 / div).ToString() : "?") + " Hz";
        string pal = ((Dictionary<string, string>)d["90:0"])["data"];
        for (int i = 0; i < 8; i++)
        {
            int r = Convert.ToInt32(pal.Substring(i * 6, 2), 16);
            int g = Convert.ToInt32(pal.Substring(i * 6 + 2, 2), 16);
            int b = Convert.ToInt32(pal.Substring(i * 6 + 4, 2), 16);
            _palColors[i] = Color.FromArgb(r, g, b);
            _pal[i].BackColor = _palColors[i];
        }
        _status.ForeColor = Color.SeaGreen;
        Log("Read current configuration from mouse.");
      }
      catch (Exception ex)
      {
        _status.ForeColor = Color.Firebrick;
        Log("ERROR reading mouse: " + ex.Message + " - unplug/replug the mouse, then press Refresh.");
        MessageBox.Show(this, ex.Message, "Mouse read error", MessageBoxButtons.OK, MessageBoxIcon.Warning);
      }
    }

    private string DoBackup()
    {
        Dictionary<string, object> d = A09FDriver.Dump();
        Directory.CreateDirectory(BackupFolder);
        string path = Path.Combine(BackupFolder, "config-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".json");
        var lines = new List<string>();
        foreach (var kv in d)
        {
            if (kv.Value is string)
                lines.Add("  \"" + kv.Key + "\": \"" + (string)kv.Value + "\"");
            else
            {
                Dictionary<string, string> inner = (Dictionary<string, string>)kv.Value;
                lines.Add("  \"" + kv.Key + "\": { \"reply\": \"" + inner["reply"] + "\", \"data\": \"" + inner["data"] + "\" }");
            }
        }
        File.WriteAllText(path, "{\n" + string.Join(",\n", lines) + "\n}");
        Log("Backup: " + path);
        return path;
    }

    private void Restore(bool buttons)
    {
        OpenFileDialog ofd = new OpenFileDialog { Filter = "Backup JSON|*.json", InitialDirectory = BackupFolder };
        if (ofd.ShowDialog(this) != DialogResult.OK) return;
        string txt = File.ReadAllText(ofd.FileName);
        if (buttons)
        {
            Match m = Regex.Match(txt, "\"92:1\"\\s*:\\s*\\{[^}]*\"data\"\\s*:\\s*\"([0-9a-fA-F]+)\"");
            if (!m.Success) throw new Exception("No button map found in that backup.");
            A09FDriver.RestoreButtons(m.Groups[1].Value);
        }
        else
        {
            Match c = Regex.Match(txt, "\"8c:0\"\\s*:\\s*\\{\\s*\"reply\"\\s*:\\s*\"([0-9a-fA-F]{6})\"");
            Match m = Regex.Match(txt, "\"8d:0\"\\s*:\\s*\\{\\s*\"reply\"\\s*:\\s*\"([0-9a-fA-F]{6})\"");
            if (!c.Success || !m.Success) throw new Exception("No lighting data found in that backup.");
            A09FDriver.RestoreLighting(c.Groups[1].Value, m.Groups[1].Value);
        }
        RefreshStatus();
    }
}
