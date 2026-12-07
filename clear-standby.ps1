param([switch]$NoPause)

$ErrorActionPreference = 'Stop'

$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($NoPause) { $args += '-NoPause' }
    $style = $(if ($NoPause) { 'Hidden' } else { 'Normal' })
    try {
        $proc = Start-Process -FilePath powershell.exe -Verb RunAs -WindowStyle $style -Wait -PassThru -ArgumentList $args
        exit $proc.ExitCode
    } catch {
        Write-Host 'The standby clear was not run. Accept the administrator prompt to clear it.'
        exit 2
    }
}

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class StandbyPurge {
    [StructLayout(LayoutKind.Sequential)]
    struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)]
    struct LUID_AND_ATTRIBUTES { public LUID Luid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential)]
    struct TOKEN_PRIVILEGES { public uint PrivilegeCount; public LUID_AND_ATTRIBUTES Privileges; }
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);
    [DllImport("ntdll.dll")]
    static extern int NtSetSystemInformation(int SystemInformationClass, ref int SystemInformation, int SystemInformationLength);
    public static string Run() {
        IntPtr token;
        if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x0020 | 0x0008, out token))
            return "Could not open the process token (" + Marshal.GetLastWin32Error() + ").";
        LUID luid;
        if (!LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out luid))
            return "Could not look up the profile privilege (" + Marshal.GetLastWin32Error() + ").";
        TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
        tp.PrivilegeCount = 1;
        tp.Privileges.Luid = luid;
        tp.Privileges.Attributes = 2;
        if (!AdjustTokenPrivileges(token, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero))
            return "Could not enable the profile privilege (" + Marshal.GetLastWin32Error() + ").";
        if (Marshal.GetLastWin32Error() == 1300)
            return "This window is not running as administrator.";
        int cmd = 4;
        int status = NtSetSystemInformation(80, ref cmd, 4);
        return status == 0 ? "Standby list cleared." : "The clear failed (status " + status + ").";
    }
}
'@

$result = [StandbyPurge]::Run()
Write-Host $result
if (-not $NoPause) { Read-Host 'Press Enter' }
if ($result -ne 'Standby list cleared.') { exit 1 }
exit 0
