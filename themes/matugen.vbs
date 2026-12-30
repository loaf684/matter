' Hidden launcher for matugen.ps1: wscript is a GUI-subsystem host with no console,
' so running matugen on wallpaper change never flashes a PowerShell window.
Function QuoteArg(ByVal s)
    Dim res, i, ch, bs
    res = """"
    bs = 0
    For i = 1 To Len(s)
        ch = Mid(s, i, 1)
        If ch = "\" Then
            bs = bs + 1
        ElseIf ch = """" Then
            res = res & String(bs * 2, "\") & "\"""
            bs = 0
        Else
            If bs > 0 Then
                res = res & String(bs, "\")
                bs = 0
            End If
            res = res & ch
        End If
    Next
    If bs > 0 Then res = res & String(bs * 2, "\")
    QuoteArg = res & """"
End Function

Dim shell, args, cmd, i, a
Set shell = CreateObject("WScript.Shell")
Set args = WScript.Arguments
If args.Count = 0 Then WScript.Quit 0
cmd = "powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File " & QuoteArg(args(0))
For i = 1 To args.Count - 1
    a = args(i)
    If LCase(a) = "-synccurrent" Or LCase(a) = "-force" Then
        cmd = cmd & " " & a
    Else
        cmd = cmd & " " & QuoteArg(a)
    End If
Next
WScript.Quit shell.Run(cmd, 0, True)
