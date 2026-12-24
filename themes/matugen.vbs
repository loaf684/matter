' Hidden launcher for matugen.ps1: wscript is a GUI-subsystem host with no console,
' so running matugen on wallpaper change never flashes a PowerShell window.
Dim shell, args, cmd, i, a
Set shell = CreateObject("WScript.Shell")
Set args = WScript.Arguments
If args.Count = 0 Then WScript.Quit 0
cmd = "powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & args(0) & """"
For i = 1 To args.Count - 1
    a = args(i)
    If Left(a, 1) = "-" Then
        cmd = cmd & " " & a
    Else
        a = Replace(a, """", "\""")
        If Right(a, 1) = "\" Then a = a & "\"
        cmd = cmd & " """ & a & """"
    End If
Next
WScript.Quit shell.Run(cmd, 0, True)
