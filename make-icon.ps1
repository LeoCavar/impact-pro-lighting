# Generates assets/app.ico for the GUI executable using System.Drawing only.
$src = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;

public static class IconMaker
{
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);

    static GraphicsPath RoundRect(Rectangle r, int radius)
    {
        GraphicsPath p = new GraphicsPath();
        int d = radius * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    public static void Make(string path)
    {
        const int S = 48;
        using (Bitmap bmp = new Bitmap(S, S))
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);

            Rectangle frame = new Rectangle(2, 2, S - 4, S - 4);
            using (GraphicsPath bg = RoundRect(frame, 10))
            using (LinearGradientBrush brush = new LinearGradientBrush(frame,
                       Color.FromArgb(44, 48, 64), Color.FromArgb(18, 20, 30), 45f))
                g.FillPath(brush, bg);

            // RGB halo
            Rectangle ring = new Rectangle(9, 9, S - 18, S - 18);
            Color[] colors = { Color.FromArgb(255, 70, 90), Color.FromArgb(70, 220, 130), Color.FromArgb(70, 160, 255) };
            float[] starts = { 220f, 340f, 100f };
            for (int i = 0; i < 3; i++)
                using (Pen pen = new Pen(colors[i], 4f) { StartCap = LineCap.Round, EndCap = LineCap.Round })
                    g.DrawArc(pen, ring, starts[i], 95f);

            // Mouse silhouette
            using (GraphicsPath mouse = RoundRect(new Rectangle(17, 14, 14, 21), 7))
            using (SolidBrush white = new SolidBrush(Color.FromArgb(240, 244, 250)))
                g.FillPath(white, mouse);
            using (Pen divider = new Pen(Color.FromArgb(60, 66, 84), 1.5f))
                g.DrawLine(divider, 24, 14, 24, 22);

            IntPtr h = bmp.GetHicon();
            try
            {
                using (Icon icon = Icon.FromHandle(h))
                using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write))
                    icon.Save(fs);
            }
            finally { DestroyIcon(h); }
        }
    }
}
'@
Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies System.Drawing
$dir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'assets'
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$icon = Join-Path $dir 'app.ico'
[IconMaker]::Make($icon)
Get-Item -LiteralPath $icon | Select-Object FullName, Length
