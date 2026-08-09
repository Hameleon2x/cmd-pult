' Запускает команду в новом окне, но фокус оставляет на лаунчере.
' Аргументы:
'   0 — рабочий каталог
'   1 — команда (например: "cmd /k osp add php-7.4" или "powershell -NoExit -Command claude")
If WScript.Arguments.Count < 2 Then WScript.Quit 1

Dim sh
Set sh = CreateObject("WScript.Shell")
sh.CurrentDirectory = WScript.Arguments(0)

' 4 = SW_SHOWNOACTIVATE — просим систему не активировать новое окно.
' Для новых консольных окон (cmd/powershell) этот флаг conhost часто игнорирует,
' поэтому ниже мы дополнительно возвращаем фокус лаунчеру.
sh.Run WScript.Arguments(1), 4, False

' Дать новому окну время появиться, затем несколько раз пытаемся вернуть фокус.
Dim i
For i = 1 To 8
    WScript.Sleep 60
    On Error Resume Next
    If sh.AppActivate("OSPanel Launcher") Then
        On Error GoTo 0
        Exit For
    End If
    On Error GoTo 0
Next
