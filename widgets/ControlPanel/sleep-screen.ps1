# Turns off all displays (monitor standby) without sleeping the PC.
# Waits for mouse buttons and hotkey keys to be released first so trailing
# key-up / click-release events do not immediately wake the monitor back up.
param(
    [int]$SettleMs = 240,
    [int]$MaxWaitMs = 2200,
    [switch]$DryRun
)

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class YasbSleepScreen {
    const uint WM_SYSCOMMAND = 0x0112;
    const uint SC_MONITORPOWER = 0xF170;
    const uint SMTO_ABORTIFHUNG = 0x0002;
    static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);

    [DllImport("user32.dll")]
    static extern short GetAsyncKeyState(int vKey);

    [DllImport("user32.dll", SetLastError = true)]
    static extern IntPtr SendMessageTimeoutW(
        IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

    static bool AnyInputDown() {
        int[] specials = new int[] {
            0x01, 0x02, 0x04, 0x05, 0x06,
            0x08, 0x09, 0x0D, 0x10, 0x11, 0x12, 0x1B, 0x20,
            0x5B, 0x5C, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5
        };
        foreach (int vk in specials) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        for (int vk = 0x21; vk <= 0x2E; vk++) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        for (int vk = 0x30; vk <= 0x5A; vk++) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        for (int vk = 0x60; vk <= 0x6F; vk++) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        for (int vk = 0x70; vk <= 0x87; vk++) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        for (int vk = 0xBA; vk <= 0xDF; vk++) {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0)
                return true;
        }
        return false;
    }

    public static void SleepMonitor(int settleMs, int maxWaitMs, bool dryRun) {
        int waited = 0;
        while (waited < maxWaitMs && AnyInputDown()) {
            Thread.Sleep(25);
            waited += 25;
        }
        if (settleMs > 0)
            Thread.Sleep(settleMs);
        if (!dryRun) {
            UIntPtr res;
            SendMessageTimeoutW(
                HWND_BROADCAST,
                WM_SYSCOMMAND,
                new UIntPtr(SC_MONITORPOWER),
                new IntPtr(2),
                SMTO_ABORTIFHUNG,
                500,
                out res
            );
        }
    }
}
"@

[YasbSleepScreen]::SleepMonitor($SettleMs, $MaxWaitMs, [bool]$DryRun)
