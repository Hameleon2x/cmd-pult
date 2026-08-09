' ---------------------------------------------------------------------------
'  Помощник запуска для osp-launch.ps1
'
'  Зачем он нужен: osp.bat первым делом вызывает getparent.exe и отказывается
'  работать, если родительский процесс — powershell.exe ("Работа в PowerShell
'  не поддерживается"). Меню лаунчера крутится в PowerShell, поэтому окно
'  открывается не напрямую, а через wscript — и родителем становится он.
'
'  Единственный аргумент — путь к файлу-заданию в кодировке UTF-16LE,
'  две строки: рабочий каталог и командная строка. Через файл, а не через
'  аргументы, чтобы не воевать с экранированием кавычек.
' ---------------------------------------------------------------------------

If WScript.Arguments.Count < 1 Then WScript.Quit 1

Dim fso, jobFile, stream, workDir, cmdLine
Set fso = CreateObject("Scripting.FileSystemObject")
jobFile = WScript.Arguments(0)
If Not fso.FileExists(jobFile) Then WScript.Quit 1

' -1 = TristateTrue: читаем как Unicode
Set stream = fso.OpenTextFile(jobFile, 1, False, -1)
workDir = ""
cmdLine = ""
If Not stream.AtEndOfStream Then workDir = stream.ReadLine
If Not stream.AtEndOfStream Then cmdLine = stream.ReadLine
stream.Close

On Error Resume Next
fso.DeleteFile jobFile
On Error GoTo 0

If cmdLine = "" Then WScript.Quit 1

Dim sh
Set sh = CreateObject("WScript.Shell")
If workDir <> "" Then
    On Error Resume Next
    sh.CurrentDirectory = workDir
    On Error GoTo 0
End If

' 1 = SW_SHOWNORMAL: новое окно показывается обычным образом и получает фокус.
sh.Run cmdLine, 1, False
