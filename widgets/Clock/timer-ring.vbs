' Hidden launcher for timer-ring.ps1: wscript is a GUI-subsystem host with no console,
' so neither it nor PowerShell ever flashes a window. Waits for PowerShell to finish.
Dim shell, args, cmd, i
Set shell = CreateObject("WScript.Shell")
Set args = WScript.Arguments
If args.Count = 0 Then WScript.Quit 0
cmd = "powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & args(0) & """"
For i = 1 To args.Count - 1
    cmd = cmd & " " & args(i)
Next
WScript.Quit shell.Run(cmd, 0, True)
