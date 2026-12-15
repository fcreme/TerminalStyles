# THROWAWAY SPIKE. Shared by outer.ps1 and inner.ps1: the display's size, its
# modes, changing its resolution, and a full-screen PNG. Runs only on a GitHub
# Windows runner, never on a user's machine.

if (-not ('SpikeDisplay' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class SpikeDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern int ChangeDisplaySettings(ref DEVMODE devMode, int flags);
    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    static DEVMODE Blank() {
        DEVMODE dm = new DEVMODE();
        dm.dmDeviceName = new string('\0', 32);
        dm.dmFormName = new string('\0', 32);
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        return dm;
    }

    public static string Modes() {
        SortedSet<string> seen = new SortedSet<string>();
        DEVMODE dm = Blank();
        int i = 0;
        while (EnumDisplaySettings(null, i, ref dm)) {
            seen.Add(dm.dmPelsWidth + "x" + dm.dmPelsHeight);
            i++;
        }
        return string.Join(" ", seen);
    }

    // 0 = changed; 1 = needs a restart; negative = refused (-2 = no such mode).
    public static int Set(int width, int height) {
        DEVMODE dm = Blank();
        if (!EnumDisplaySettings(null, -1, ref dm)) { return -100; }
        dm.dmPelsWidth = width;
        dm.dmPelsHeight = height;
        dm.dmFields = 0x80000 | 0x100000;
        return ChangeDisplaySettings(ref dm, 0);
    }

    public static int Width() { return GetSystemMetrics(0); }
    public static int Height() { return GetSystemMetrics(1); }
}
'@
}
[void][SpikeDisplay]::SetProcessDPIAware()
Add-Type -AssemblyName System.Drawing

function Save-Shot {
    param([Parameter(Mandatory)][string]$Path)
    $w = [SpikeDisplay]::Width()
    $h = [SpikeDisplay]::Height()
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.CopyFromScreen(0, 0, 0, 0, (New-Object System.Drawing.Size $w, $h))
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
}
