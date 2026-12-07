param(
    [string]$ConfigPath = ''
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

# ============================================================================
#  Встроенные значения на случай, если чего-то нет в ini
# ============================================================================

$BUILTIN_INI = @'
[defaults]
subdirs          =
subdirs_markers  = package.json, composer.json
subdirs_skip     = .*, node_modules, vendor, dist, build
commands         = claude, terminal, explorer
osp             = no
osp_modules     = C:\OSPanel\modules
osp_env         = osp add ${php}
osp_project_ini = .osp\project.ini
osp_php_key     = php_engine
php_mode        = ini

[command:claude]
title = Claude
shell = powershell
keep  = yes
run   = claude

[command:terminal]
title = Терминал (cmd)
shell = cmd
keep  = yes

[command:explorer]
title = Открыть папку в проводнике
shell = none
run   = explorer.exe "${path}"

[command:php]
title   = PHP shell (среда OSPanel)
shell   = cmd
keep    = yes
php     = ini
if_file = ${osp_ini}

[command:php-select]
title = PHP shell — выбрать версию
shell = cmd
keep  = yes
php   = select

[command:composer-install]
title   = composer install
shell   = cmd
keep    = yes
php     = ini
if_file = composer.json
run     = composer install

[command:composer-update]
title   = composer update
shell   = cmd
keep    = yes
php     = ini
if_file = composer.json
run     = composer update

[command:npm-install]
title   = npm install
shell   = cmd
keep    = yes
if_file = package.json
run     = npm install

[command:npm-dev]
title         = npm run dev
shell         = cmd
keep          = yes
if_npm_script = dev
run           = npm run dev

[command:npm-build]
title         = npm run build
shell         = cmd
keep          = yes
if_npm_script = build
run           = npm run build

[command:npm-run]
title        = npm run ...
shell        = cmd
keep         = yes
if_file      = package.json
select       = npm-scripts
select_title = Скрипты package.json
run          = npm run ${select}
'@

# ============================================================================
#  Разбор ini
# ============================================================================

function Read-IniLines {
    # Возвращает упорядоченный словарь: имя секции -> словарь ключ -> массив значений.
    # Ключ можно повторять (например run) — значения накапливаются.
    # Строка без '=' попадает в псевдоключ '*' (совместимость со старым [directories]).
    param([string[]]$Lines)

    $sections = [ordered]@{}
    $cur = $null
    foreach ($raw in $Lines) {
        if ($null -eq $raw) { continue }
        $line = $raw.Trim()
        if (-not $line) { continue }
        if ($line[0] -eq ';' -or $line[0] -eq '#') { continue }

        if ($line[0] -eq '[' -and $line[$line.Length - 1] -eq ']') {
            $name = $line.Substring(1, $line.Length - 2).Trim()
            if (-not $sections.Contains($name)) { $sections[$name] = [ordered]@{} }
            $cur = $sections[$name]
            continue
        }
        if ($null -eq $cur) { continue }

        $eq = $line.IndexOf('=')
        if ($eq -ge 0) {
            $key = $line.Substring(0, $eq).Trim().ToLower()
            $val = $line.Substring($eq + 1).Trim()
        } else {
            $key = '*'
            $val = $line
        }
        if (-not $key) { continue }
        if ($val.Length -ge 2 -and $val[0] -eq '"' -and $val[$val.Length - 1] -eq '"') {
            $val = $val.Substring(1, $val.Length - 2)
        }
        if (-not $cur.Contains($key)) { $cur[$key] = @() }
        $cur[$key] = @($cur[$key]) + $val
    }
    return $sections
}

function Read-IniFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [ordered]@{} }
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction SilentlyContinue)
    return Read-IniLines -Lines $lines
}

function Get-IniValue {
    param($Section, [string]$Key, $Default = $null)
    if ($null -eq $Section) { return $Default }
    if (-not $Section.Contains($Key)) { return $Default }
    $vals = @($Section[$Key])
    if ($vals.Count -eq 0) { return $Default }
    return $vals[$vals.Count - 1]
}

function Get-IniList {
    param($Section, [string]$Key)
    if ($null -eq $Section) { return @() }
    if (-not $Section.Contains($Key)) { return @() }
    return @($Section[$Key])
}

function Get-Setting {
    # Значение из секции, иначе из [defaults], иначе из встроенных значений.
    param($Section, [string]$Key, $Fallback = $null)
    $v = Get-IniValue $Section $Key $null
    if ($null -ne $v) { return $v }
    $v = Get-IniValue $script:UserDefaults $Key $null
    if ($null -ne $v) { return $v }
    $v = Get-IniValue $script:BuiltinDefaults $Key $null
    if ($null -ne $v) { return $v }
    return $Fallback
}

function Split-Csv {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    return @($Text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-Bool {
    param($Value, [bool]$Default = $false)
    if ($null -eq $Value) { return $Default }
    $s = ([string]$Value).Trim().ToLower()
    if ($s -eq '') { return $Default }
    if (@('1', 'yes', 'y', 'true', 'on', 'да') -contains $s)  { return $true }
    if (@('0', 'no', 'n', 'false', 'off', 'нет') -contains $s) { return $false }
    return $Default
}

function Expand-Path {
    param([string]$Text)
    if (-not $Text) { return $Text }
    return [Environment]::ExpandEnvironmentVariables($Text.Trim().Trim('"'))
}

function Expand-Tokens {
    param([string]$Text, [hashtable]$Vars)
    if (-not $Text) { return $Text }
    foreach ($k in $Vars.Keys) {
        $Text = $Text.Replace('${' + $k + '}', [string]$Vars[$k])
    }
    return $Text
}

function Test-NameMatch {
    param([string]$Name, [string[]]$Patterns)
    foreach ($p in $Patterns) {
        if ($Name -like $p) { return $true }
    }
    return $false
}

# ============================================================================
#  Интерфейс: прокручиваемый список
# ============================================================================

function Find-NextSelectable {
    param([bool[]]$Sel, [int]$From, [int]$Step)
    $n = $Sel.Count
    if ($n -eq 0) { return $From }
    $i = $From
    for ($k = 0; $k -lt $n; $k++) {
        $i += $Step
        if ($i -lt 0)   { $i = $n - 1 }
        if ($i -ge $n)  { $i = 0 }
        if ($Sel[$i])   { return $i }
    }
    return $From
}

# Оранжевого среди 16 цветов консоли нет: если консоль понимает ANSI-коды,
# берём цвет 208 из палитры 256, иначе ближайший — DarkYellow.
$script:OrangeVt = ''
try { if ($Host.UI.SupportsVirtualTerminal) { $script:OrangeVt = "$([char]27)[38;5;208m" } } catch { }

function Write-Row {
    param([int]$Row, [string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Gray, [bool]$Dim = $false,
          [bool]$Orange = $false)
    $width = [Math]::Max(20, [Console]::WindowWidth - 1)
    if ($Text.Length -gt $width) { $Text = $Text.Substring(0, $width) }
    $padded = $Text.PadRight($width)
    [Console]::SetCursorPosition(0, $Row)
    if ($Orange -and $script:OrangeVt) {
        Write-Host "$($script:OrangeVt)$padded$([char]27)[0m" -NoNewline
    } elseif ($Orange) {
        Write-Host $padded -ForegroundColor DarkYellow -NoNewline
    } elseif ($Dim) {
        Write-Host $padded -NoNewline
    } else {
        Write-Host $padded -ForegroundColor $Color -NoNewline
    }
}

# ----------------------------------------------------------------------------
#  Ввод: клавиши, мышь, изменение размера окна.
#  [Console]::ReadKey мышь не видит, поэтому события читаются напрямую из
#  консоли (ReadConsoleInput). Не вышло скомпилировать или консоль не та —
#  работаем по-старому, только клавиатурой.
# ----------------------------------------------------------------------------

$script:ConsoleApi = $false
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PultConsole {
    // INPUT_RECORD: поля KEY_EVENT и MOUSE_EVENT лежат поверх друг друга.
    [StructLayout(LayoutKind.Explicit, Size = 20)]
    public struct Rec {
        [FieldOffset(0)]  public ushort EventType;  // 1 — клавиша, 2 — мышь
        [FieldOffset(4)]  public int    KeyDown;
        [FieldOffset(10)] public ushort VirtualKey;
        [FieldOffset(14)] public ushort Char;
        [FieldOffset(4)]  public short  X;
        [FieldOffset(6)]  public short  Y;
        [FieldOffset(8)]  public uint   Buttons;
        [FieldOffset(16)] public uint   Flags;      // 0 — нажатие/отпускание, 2 — двойной клик, 4 — колесо
    }

    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint m);
    [DllImport("kernel32.dll", EntryPoint = "ReadConsoleInputW")]
    static extern bool ReadConsoleInput(IntPtr h, [Out] Rec[] buf, uint len, out uint n);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("user32.dll")] public static extern uint GetDoubleClickTime();

    static IntPtr In { get { return GetStdHandle(-10); } }

    // Включает события мыши и снимает QuickEdit (иначе клик выделяет текст).
    // Возвращает прежний режим или -1, если консоль не дала.
    public static long EnableMouse() {
        uint m;
        if (!GetConsoleMode(In, out m)) return -1;
        uint n = (m | 0x10 | 0x08 | 0x80) & ~(uint)0x40 & ~(uint)0x200;
        if (!SetConsoleMode(In, n)) return -1;
        return m;
    }
    public static void RestoreMode(long m) {
        if (m >= 0) SetConsoleMode(In, (uint)m | 0x80);
    }

    // Следующее событие; EventType = 0, если за ms ничего не пришло.
    public static Rec Next(uint ms) {
        Rec[] buf = new Rec[1];
        uint n;
        if (WaitForSingleObject(In, ms) != 0) return new Rec();
        if (!ReadConsoleInput(In, buf, 1, out n) || n == 0) return new Rec();
        return buf[0];
    }

    public static string KeyName(Rec r) { return ((ConsoleKey)r.VirtualKey).ToString(); }
    public static int WheelDelta(Rec r) { return (short)(r.Buttons >> 16); }
}
'@
    $script:ConsoleApi = $true
} catch { }

$script:DoubleClickMs = 500
if ($script:ConsoleApi) { try { $script:DoubleClickMs = [int][PultConsole]::GetDoubleClickTime() } catch { } }
$script:MouseButtons = 0

function Read-UiEvent {
    # Ждёт события интерфейса и возвращает его описание:
    #   @{ Type = 'key';    Key = <имя как у ConsoleKey>; Char = <символ> }
    #   @{ Type = 'click';  Row = <строка буфера> }   — левая кнопка
    #   @{ Type = 'rclick' }                          — правая кнопка
    #   @{ Type = 'wheel';  Up = <bool> }
    #   @{ Type = 'resize' }
    # Размер окна проверяется опросом: не всякая консоль о нём сообщает.
    param([int]$Width, [int]$Height, [bool]$Mouse)
    while ($true) {
        if ([Console]::WindowWidth -ne $Width -or [Console]::WindowHeight -ne $Height) {
            return @{ Type = 'resize' }
        }
        if (-not $Mouse) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                return @{ Type = 'key'; Key = [string]$k.Key; Char = $k.KeyChar }
            }
            Start-Sleep -Milliseconds 100
            continue
        }

        $r = [PultConsole]::Next(150)
        if ($r.EventType -eq 1 -and $r.KeyDown) {
            return @{ Type = 'key'; Key = [PultConsole]::KeyName($r); Char = [char]$r.Char }
        }
        if ($r.EventType -ne 2) { continue }

        if ($r.Flags -eq 4) { return @{ Type = 'wheel'; Up = ([PultConsole]::WheelDelta($r) -gt 0) } }
        $prev = $script:MouseButtons
        $script:MouseButtons = $r.Buttons
        if ($r.Flags -ne 0 -and $r.Flags -ne 2) { continue }
        # Нажатие — когда кнопки ещё не было. Двойной клик распознаётся по времени
        # между нажатиями: Windows Terminal отдельного события для него не шлёт.
        if (($r.Buttons -band 1) -and -not ($prev -band 1)) { return @{ Type = 'click'; Row = [int]$r.Y } }
        if (($r.Buttons -band 2) -and -not ($prev -band 2)) { return @{ Type = 'rclick' } }
    }
}

function Select-FromList {
    param(
        [Parameter(Mandatory)][string]   $Title,
        [Parameter(Mandatory)][string[]] $Items,
        [string[]] $Tags = @(),
        [bool[]]   $Selectable = @(),
        [bool[]]   $Orange = @(),
        [string]   $Hint,
        [int]      $InitialIndex = 0
    )
    if (-not $Items -or $Items.Count -eq 0) { return -1 }
    $count = $Items.Count

    $sel = $Selectable
    if (-not $sel -or $sel.Count -ne $count) {
        $sel = New-Object 'bool[]' $count
        for ($i = 0; $i -lt $count; $i++) { $sel[$i] = $true }
    }

    $firstSel = -1; $lastSel = -1
    for ($i = 0; $i -lt $count; $i++) {
        if ($sel[$i]) { if ($firstSel -lt 0) { $firstSel = $i }; $lastSel = $i }
    }
    if ($firstSel -lt 0) { return -1 }

    $idx = $InitialIndex
    if ($idx -lt 0 -or $idx -ge $count -or -not $sel[$idx]) { $idx = $firstSel }

    $hintText = if ($Hint) { $Hint } else { 'UP/DOWN — навигация, Enter — выбор, Esc — назад' }
    $oldMode = -1
    if ($script:ConsoleApi) { $oldMode = [PultConsole]::EnableMouse() }
    $mouse = ($oldMode -ge 0)
    $lastClick = -1; $lastClickAt = 0
    $listTop = 0; $view = 0; $top = 0
    $drawn = $false
    # $follow — прокрутить список к выбранному пункту. Колесо крутит только сам
    # список, курсор остаётся где был; клавиши и клик возвращают список к курсору.
    $follow = $true

    try {
        while ($true) {
            if (-not $drawn) {
                # Шапка и размеры списка. Перерисовывается целиком и при изменении размера окна.
                [Console]::CursorVisible = $false
                $winW = [Console]::WindowWidth
                $winH = [Console]::WindowHeight
                Clear-Host
                foreach ($tl in @($Title -split "`r?`n")) { Write-Host $tl -ForegroundColor Cyan }
                Write-Host ''
                Write-Host $hintText -ForegroundColor DarkGray
                Write-Host ''
                $listTop = [Console]::CursorTop

                # Строк под список: столько, сколько влезает в окно, плюс строка-индикатор прокрутки.
                $avail = $winH - $listTop - 2
                if ($avail -lt 1) { $avail = 1 }
                $view = [Math]::Min($count, $avail)
                for ($i = 0; $i -le $view; $i++) { Write-Host '' }
                $drawn = $true
            }

            if ($follow) {
                if ($idx -lt $top)         { $top = $idx }
                if ($idx -ge $top + $view) { $top = $idx - $view + 1 }
            }
            if ($top -gt $count - $view)  { $top = $count - $view }
            if ($top -lt 0)               { $top = 0 }

            for ($r = 0; $r -lt $view; $r++) {
                $i = $top + $r
                if ($i -ge $count) { Write-Row -Row ($listTop + $r) -Text '' -Dim $true; continue }

                $tag = if ($Tags -and $i -lt $Tags.Count) { $Tags[$i] } else { '' }
                if (-not $sel[$i]) {
                    $text = "$($Items[$i])$tag"
                    if ($Orange -and $i -lt $Orange.Count -and $Orange[$i]) {
                        Write-Row -Row ($listTop + $r) -Text $text -Orange $true
                    } elseif ($Items[$i].Trim()) {
                        Write-Row -Row ($listTop + $r) -Text $text -Color DarkCyan
                    } else {
                        Write-Row -Row ($listTop + $r) -Text $text -Dim $true
                    }
                    continue
                }
                $marker = if ($i -eq $idx) { '  > ' } else { '    ' }
                $text = "$marker$($Items[$i])$tag"
                if ($i -eq $idx) {
                    Write-Row -Row ($listTop + $r) -Text $text -Color Green
                } else {
                    Write-Row -Row ($listTop + $r) -Text $text -Dim $true
                }
            }

            $status = ''
            if ($count -gt $view) {
                $above = $top
                $below = $count - $top - $view
                $parts = @()
                if ($above -gt 0) { $parts += "выше ещё $above" }
                if ($below -gt 0) { $parts += "ниже ещё $below" }
                $status = '    ' + ($parts -join ',  ')
            }
            Write-Row -Row ($listTop + $view) -Text $status -Color DarkGray

            $ev = Read-UiEvent -Width $winW -Height $winH -Mouse $mouse
            switch ($ev.Type) {
                'resize' {
                    # Пока окно тянут, размер меняется много раз — даём ему устояться.
                    Start-Sleep -Milliseconds 80
                    $drawn = $false
                }
                'wheel' {
                    # По 3 строки, без перехода по кругу: у края списка просто останавливается.
                    $top += $(if ($ev.Up) { -3 } else { 3 })
                    $follow = $false
                }
                'rclick' { return -1 }
                'click' {
                    # Клик ставит курсор на пункт, второй клик по нему же в пределах
                    # времени двойного клика — выбор.
                    $r = $ev.Row - $listTop
                    if ($r -lt 0 -or $r -ge $view) { break }
                    $i = $top + $r
                    if ($i -ge $count -or -not $sel[$i]) { break }
                    $now = [Environment]::TickCount
                    if ($i -eq $lastClick -and ($now - $lastClickAt) -le $script:DoubleClickMs) { return $i }
                    $idx = $i; $lastClick = $i; $lastClickAt = $now
                }
                'key' {
                    $follow = $true
                    switch ($ev.Key) {
                        'UpArrow'   { $idx = Find-NextSelectable $sel $idx -1 }
                        'DownArrow' { $idx = Find-NextSelectable $sel $idx  1 }
                        'PageUp'    { for ($n = 0; $n -lt $view; $n++) { $idx = Find-NextSelectable $sel $idx -1 } }
                        'PageDown'  { for ($n = 0; $n -lt $view; $n++) { $idx = Find-NextSelectable $sel $idx  1 } }
                        'Home'      { $idx = $firstSel }
                        'End'       { $idx = $lastSel }
                        'Enter'     { return $idx }
                        'Escape'    { return -1 }
                        default {
                            if ($ev.Char -eq 'q' -or $ev.Char -eq 'Q') { return -1 }
                        }
                    }
                }
            }
        }
    } finally {
        if ($mouse) { [PultConsole]::RestoreMode($oldMode) }
        [Console]::CursorVisible = $true
        try { [Console]::SetCursorPosition(0, [Math]::Min([Console]::WindowHeight - 1, $listTop + $view + 1)) } catch { }
        Write-Host ''
    }
}

function Show-Message {
    param([string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Yellow)
    Clear-Host
    Write-Host ''
    Write-Host $Text -ForegroundColor $Color
    Write-Host ''
    Write-Host 'Нажмите любую клавишу...' -ForegroundColor DarkGray
    [Console]::ReadKey($true) | Out-Null
}

function Read-Text {
    param([string]$Prompt)
    Clear-Host
    Write-Host ''
    Write-Host $Prompt -ForegroundColor Cyan
    Write-Host 'Пустая строка — отмена.' -ForegroundColor DarkGray
    Write-Host ''
    [Console]::CursorVisible = $true
    $value = Read-Host '>'
    if ([string]::IsNullOrWhiteSpace($value)) { return $null }
    return $value
}

# ============================================================================
#  Конфигурация
# ============================================================================

$iniPath = if ($ConfigPath) { $ConfigPath } else { Join-Path $PSScriptRoot 'pult.ini' }
# pult.ini в git не хранится. При первом запуске он делается из примера.
if (-not $ConfigPath -and -not (Test-Path -LiteralPath $iniPath)) {
    $exampleIni = Join-Path $PSScriptRoot 'pult.example.ini'
    if (Test-Path -LiteralPath $exampleIni) { Copy-Item -LiteralPath $exampleIni -Destination $iniPath }
}
$userIni    = Read-IniFile $iniPath
$builtinIni = Read-IniLines -Lines ($BUILTIN_INI -split "`r?`n")

$script:UserDefaults    = $userIni['defaults']
$script:BuiltinDefaults = $builtinIni['defaults']

# --- секции команд: встроенные, поверх — пользовательские (по ключам) --------
$script:CommandSections = @{}
foreach ($src in @($builtinIni, $userIni)) {
    foreach ($secName in $src.Keys) {
        if ($secName -notmatch '^\s*(?i:command|cmd)\s*:\s*(.+?)\s*$') { continue }
        $id = $matches[1].ToLower()
        if (-not $script:CommandSections.ContainsKey($id)) { $script:CommandSections[$id] = [ordered]@{} }
        $target = $script:CommandSections[$id]
        foreach ($k in $src[$secName].Keys) { $target[$k] = @($src[$secName][$k]) }
    }
}

# --- группы: несколько команд одним пунктом меню ------------------------------
$script:GroupSections = @{}
foreach ($src in @($builtinIni, $userIni)) {
    foreach ($secName in $src.Keys) {
        if ($secName -notmatch '^\s*(?i:group)\s*:\s*(.+?)\s*$') { continue }
        $script:GroupSections[$matches[1].ToLower()] = $src[$secName]
    }
}

function New-DirConfig {
    param([string]$Path, $Section)

    $path = Expand-Path $Path
    if (-not $path) { return $null }
    $path = $path.TrimEnd('\')

    $osp = Get-Bool (Get-Setting $Section 'osp' 'no')
    $subRaw = Get-Setting $Section 'subdirs' ''
    $subAuto = ($subRaw -and $subRaw.Trim().ToLower() -eq 'auto')

    return [PSCustomObject]@{
        Path       = $path
        Title      = Get-Setting $Section 'title' $path
        Enabled    = Get-Bool (Get-Setting $Section 'enabled' 'yes') $true
        Create     = Get-Bool (Get-Setting $Section 'create' 'yes') $true
        Osp        = $osp
        Marker     = Get-Bool (Get-Setting $Section 'osp_marker' $(if ($osp) { 'yes' } else { 'no' }))
        Modules    = Expand-Path (Get-Setting $Section 'osp_modules' 'C:\OSPanel\modules')
        OspEnv     = Get-Setting $Section 'osp_env' 'osp add ${php}'
        ProjectIni = Get-Setting $Section 'osp_project_ini' '.osp\project.ini'
        PhpKey     = Get-Setting $Section 'osp_php_key' 'php_engine'
        PhpMode    = (Get-Setting $Section 'php_mode' 'ini').ToLower()
        SubAuto     = $subAuto
        Subdirs     = $(if ($subAuto) { @() } else { Split-Csv $subRaw })
        SubMarkers  = Split-Csv (Get-Setting $Section 'subdirs_markers' 'package.json, composer.json')
        SubSkip     = Split-Csv (Get-Setting $Section 'subdirs_skip' '.*, node_modules, vendor, dist, build')
        Exclude    = Split-Csv (Get-Setting $Section 'exclude' '')
        Include    = Split-Csv (Get-Setting $Section 'include' '')
        Commands   = Split-Csv (Get-Setting $Section 'commands' 'claude, terminal, explorer')
    }
}

function Get-DirConfigs {
    $list = @()
    foreach ($secName in $userIni.Keys) {
        if ($secName -match '^\s*(?i:dir|directory)\s*:\s*(.+?)\s*$') {
            $sec  = $userIni[$secName]
            $path = Get-IniValue $sec 'path' $matches[1]
            $cfg  = New-DirConfig -Path $path -Section $sec
            if ($cfg -and $cfg.Enabled) { $list += $cfg }
        }
        elseif ($secName -match '^\s*(?i:directories)\s*$') {
            # Старый формат: голые пути или  dir = путь
            $sec = $userIni[$secName]
            $paths = @(Get-IniList $sec '*') + @(Get-IniList $sec 'dir')
            foreach ($p in $paths) {
                $cfg = New-DirConfig -Path $p -Section $null
                if ($cfg -and $cfg.Enabled) { $list += $cfg }
            }
        }
    }
    if ($list.Count -eq 0) {
        $cfg = New-DirConfig -Path 'C:\OSPanel\home' -Section $null
        if ($cfg) { $list = @($cfg) }
    }
    # Убираем дубли путей, сохраняя порядок.
    $seen = @{}; $out = @()
    foreach ($d in $list) {
        $k = $d.Path.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $out += $d
    }
    return , $out
}

function Get-CommandDef {
    param([string]$Id)
    $key = $Id.ToLower()
    if (-not $script:CommandSections.ContainsKey($key)) { return $null }
    $sec = $script:CommandSections[$key]

    $runLines = @(Get-IniList $sec 'run' | Where-Object { $_ -and $_.Trim() })
    $php = (Get-IniValue $sec 'php' 'no').ToLower()
    if ($php -eq 'true' -or $php -eq '1') { $php = 'yes' }
    if ($php -eq 'false' -or $php -eq '') { $php = 'no' }

    return [PSCustomObject]@{
        Id          = $key
        Title       = Get-IniValue $sec 'title' $Id
        Shell       = (Get-IniValue $sec 'shell' 'cmd').ToLower()
        Spawn       = (Get-IniValue $sec 'spawn' 'auto').ToLower()
        Keep        = Get-Bool (Get-IniValue $sec 'keep' 'yes') $true
        Run         = $runLines
        Cwd         = Get-IniValue $sec 'cwd' ''
        Php         = $php
        UseOspEnv   = Get-Bool (Get-IniValue $sec 'osp_env' 'yes') $true
        IfFile      = Split-Csv (Get-IniValue $sec 'if_file' '')
        IfDir       = Split-Csv (Get-IniValue $sec 'if_dir' '')
        IfNpmScript = Get-IniValue $sec 'if_npm_script' ''
        IfOsp       = Get-Bool (Get-IniValue $sec 'if_osp' 'no')
        Projects    = Split-Csv (Get-IniValue $sec 'projects' '')
        Select      = Get-IniValue $sec 'select' ''
        SelectTitle = Get-IniValue $sec 'select_title' ''
        Ask         = Get-IniValue $sec 'ask' ''
    }
}

function Get-GroupDef {
    # step = <id команды> [@ подпапка]. Подпапка считается от корня проекта,
    # '@ .' — сам корень, без '@' — выбранный пункт.
    param([string]$Id)
    $key = $Id.ToLower()
    if (-not $script:GroupSections.ContainsKey($key)) { return $null }
    $sec = $script:GroupSections[$key]

    $steps = @()
    foreach ($s in (Get-IniList $sec 'step')) {
        if (-not $s -or -not $s.Trim()) { continue }
        $cmdId = $s; $sub = $null
        $at = $s.IndexOf('@')
        if ($at -ge 0) {
            $cmdId = $s.Substring(0, $at)
            $sub   = $s.Substring($at + 1).Trim().Trim([char]'\', [char]'/')
            if ($sub -eq '.') { $sub = '' }
        }
        $steps += [PSCustomObject]@{ Command = $cmdId.Trim(); Sub = $sub }
    }

    return [PSCustomObject]@{
        Id       = $key
        IsGroup  = $true
        Title    = Get-IniValue $sec 'title' $Id
        Layout   = (Get-IniValue $sec 'layout' 'windows').Trim().ToLower()
        Steps    = $steps
        Projects = Split-Csv (Get-IniValue $sec 'projects' '')
    }
}

# ============================================================================
#  Проекты
# ============================================================================

function Get-NpmScripts {
    param([string]$ProjectPath)
    $pkg = Join-Path $ProjectPath 'package.json'
    if (-not (Test-Path -LiteralPath $pkg)) { return $null }
    try {
        return (Get-Content -LiteralPath $pkg -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).scripts
    } catch {
        return $null
    }
}

function Get-SubdirEntries {
    param([string]$ProjectPath, $DirCfg)

    # Явный список подпапок из subdirs.
    if (-not $DirCfg.SubAuto) {
        return @($DirCfg.Subdirs | Where-Object {
            Test-Path -LiteralPath (Join-Path $ProjectPath $_) -PathType Container
        })
    }

    # subdirs = auto: любая подпапка, где есть один из subdirs_markers.
    # Пустой subdirs_markers — берём все подпапки, кроме subdirs_skip.
    $out = @()
    foreach ($s in @(Get-ChildItem -LiteralPath $ProjectPath -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($DirCfg.SubSkip.Count -gt 0 -and (Test-NameMatch $s.Name $DirCfg.SubSkip)) { continue }
        if ($DirCfg.SubMarkers.Count -eq 0) { $out += $s.Name; continue }
        foreach ($m in $DirCfg.SubMarkers) {
            if (Test-Path -LiteralPath (Join-Path $s.FullName $m)) { $out += $s.Name; break }
        }
    }
    return $out
}

function Get-ProjectEntries {
    param($DirConfigs)
    $list = @()
    foreach ($cfg in $DirConfigs) {
        if (-not (Test-Path -LiteralPath $cfg.Path -PathType Container)) { continue }
        $projects = @(Get-ChildItem -LiteralPath $cfg.Path -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
        foreach ($p in $projects) {
            if ($cfg.Include.Count -gt 0 -and -not (Test-NameMatch $p.Name $cfg.Include)) { continue }
            if ($cfg.Exclude.Count -gt 0 -and (Test-NameMatch $p.Name $cfg.Exclude)) { continue }

            $hasOsp = Test-Path -LiteralPath (Join-Path $p.FullName $cfg.ProjectIni)
            $list += [PSCustomObject]@{
                Display     = $p.Name
                FullPath    = $p.FullName
                ProjectPath = $p.FullName
                Folder      = $p.Name
                Sub         = ''
                Dir         = $cfg
                HasOsp      = $hasOsp
            }
            foreach ($sub in (Get-SubdirEntries -ProjectPath $p.FullName -DirCfg $cfg)) {
                $list += [PSCustomObject]@{
                    Display     = "$($p.Name)/$sub"
                    FullPath    = (Join-Path $p.FullName $sub)
                    ProjectPath = $p.FullName
                    Folder      = $p.Name
                    Sub         = $sub
                    Dir         = $cfg
                    HasOsp      = $hasOsp
                }
            }
        }
    }
    return , $list
}

function New-ProjectFolder {
    # Спрашивает имя и создаёт папку проекта. Возвращает имя или $null (отмена).
    param($DirCfg)
    $bad = [System.IO.Path]::GetInvalidFileNameChars()
    while ($true) {
        $name = Read-Text -Prompt "Новый проект в $($DirCfg.Path)`nИмя папки:"
        if ($null -eq $name) { return $null }
        $name = $name.Trim()

        $problem = $null
        if ($name -eq '.' -or $name -eq '..' -or $name.IndexOfAny($bad) -ge 0) {
            $problem = "Недопустимое имя папки: $name"
        } elseif (Test-Path -LiteralPath (Join-Path $DirCfg.Path $name)) {
            $problem = "Уже есть: $(Join-Path $DirCfg.Path $name)"
        }
        if ($problem) { Show-Message $problem Red; continue }

        try {
            # Не New-Item: тот спотыкается о [ ] в имени.
            [System.IO.Directory]::CreateDirectory((Join-Path $DirCfg.Path $name)) | Out-Null
        } catch {
            Show-Message "Не удалось создать папку:`n  $(Join-Path $DirCfg.Path $name)`n`n$($_.Exception.Message)" Red
            return $null
        }
        return $name
    }
}

# ============================================================================
#  PHP / OSPanel
# ============================================================================

function Get-AvailablePhp {
    param($DirCfg)
    if (-not $DirCfg.Modules -or -not (Test-Path -LiteralPath $DirCfg.Modules)) { return @() }
    return @(
        Get-ChildItem -LiteralPath $DirCfg.Modules -Directory -Filter 'PHP-*' -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty Name | Sort-Object
    )
}

function Select-PhpVersion {
    param($DirCfg)
    $versions = Get-AvailablePhp -DirCfg $DirCfg
    if ($versions.Count -eq 0) {
        Show-Message "Модули PHP-* не найдены в:`n  $($DirCfg.Modules)`n`nПроверьте ключ osp_modules в pult.ini." Red
        return $null
    }
    $sel = Select-FromList -Title 'Выбор версии PHP' -Items $versions `
        -Hint 'UP/DOWN, Enter — выбрать, Esc — назад к меню действий'
    if ($sel -lt 0) { return $null }
    return $versions[$sel]
}

function Get-PhpFromProjectIni {
    param($Entry)
    $cfg = $Entry.Dir
    $iniFile = Join-Path $Entry.ProjectPath $cfg.ProjectIni
    if (-not (Test-Path -LiteralPath $iniFile)) { return $null }
    $pattern = '^\s*' + [regex]::Escape($cfg.PhpKey) + '\s*=\s*(\S+)'
    foreach ($line in (Get-Content -LiteralPath $iniFile -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ($line -match $pattern) { return $matches[1] }
    }
    return $null
}

function Resolve-Php {
    param($Entry, [string]$Mode)
    $cfg = $Entry.Dir
    if ($Mode -eq 'yes' -or -not $Mode) { $Mode = $cfg.PhpMode }
    if ($Mode -ne 'select') {
        $fromIni = Get-PhpFromProjectIni -Entry $Entry
        if ($fromIni) { return $fromIni }
    }
    return Select-PhpVersion -DirCfg $cfg
}

# ============================================================================
#  Видимость и запуск команд
# ============================================================================

function New-EntryVars {
    # Плейсхолдеры, известные ещё до запуска команды (нужны и в условиях, и в run).
    param($Entry)
    return @{
        path     = $Entry.FullPath
        project  = $Entry.ProjectPath
        name     = $Entry.Display
        folder   = $Entry.Folder
        sub      = $Entry.Sub
        root     = $Entry.Dir.Path
        modules  = $Entry.Dir.Modules
        osp_ini  = (Join-Path $Entry.ProjectPath $Entry.Dir.ProjectIni)
        php      = ''
        php_name = ''
        select   = ''
        input    = ''
    }
}

function Resolve-CondPath {
    # Путь из if_file/if_dir: плейсхолдеры + абсолютный путь как есть,
    # относительный — от выбранного пункта.
    param([string]$Spec, $Entry, [hashtable]$Vars)
    $p = (Expand-Tokens $Spec $Vars).Trim()
    if (-not $p) { return $null }
    if ([System.IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $Entry.FullPath $p)
}

function Test-CommandVisible {
    param($Def, $Entry)
    if (-not $Def) { return $false }
    $needsPhp = ($Def.Php -ne 'no')
    if (($Def.IfOsp -or $needsPhp) -and -not $Entry.Dir.Osp) { return $false }
    if ($Def.Projects.Count -gt 0 -and -not (Test-NameMatch $Entry.Folder $Def.Projects)) { return $false }

    $vars = New-EntryVars -Entry $Entry

    if ($Def.IfFile.Count -gt 0) {
        $ok = $false
        foreach ($f in $Def.IfFile) {
            $p = Resolve-CondPath -Spec $f -Entry $Entry -Vars $vars
            if ($p -and (Test-Path -LiteralPath $p)) { $ok = $true; break }
        }
        if (-not $ok) { return $false }
    }
    if ($Def.IfDir.Count -gt 0) {
        $ok = $false
        foreach ($d in $Def.IfDir) {
            $p = Resolve-CondPath -Spec $d -Entry $Entry -Vars $vars
            if ($p -and (Test-Path -LiteralPath $p -PathType Container)) { $ok = $true; break }
        }
        if (-not $ok) { return $false }
    }
    if ($Def.IfNpmScript) {
        $scripts = Get-NpmScripts -ProjectPath $Entry.FullPath
        if (-not $scripts -or -not $scripts.PSObject.Properties[$Def.IfNpmScript]) { return $false }
    }
    return $true
}

function Get-StepEntry {
    # Пункт, в котором выполняется шаг группы.
    param($Entry, $Sub)
    if ($null -eq $Sub) { return $Entry }
    $display = if ($Sub) { "$($Entry.Folder)/$Sub" } else { $Entry.Folder }
    $full    = if ($Sub) { Join-Path $Entry.ProjectPath $Sub } else { $Entry.ProjectPath }
    return [PSCustomObject]@{
        Display     = $display
        FullPath    = $full
        ProjectPath = $Entry.ProjectPath
        Folder      = $Entry.Folder
        Sub         = $Sub
        Dir         = $Entry.Dir
        HasOsp      = $Entry.HasOsp
    }
}

function Get-GroupProblem {
    # Ошибка в описании группы (пустая, ссылка на несуществующую команду) или $null.
    param($Group)
    if ($Group.Steps.Count -eq 0) { return 'нет ни одного step' }
    foreach ($st in $Group.Steps) {
        if (-not (Get-CommandDef -Id $st.Command)) { return "нет секции [command:$($st.Command)]" }
    }
    return $null
}

function Test-GroupVisible {
    # Группа видна, только если видны все её шаги. Если хоть один шаг привязан
    # к подпапке — группа показывается только у корня проекта.
    param($Group, $Entry)
    if ($Group.Projects.Count -gt 0 -and -not (Test-NameMatch $Entry.Folder $Group.Projects)) { return $false }
    if ($Entry.Sub -and @($Group.Steps | Where-Object { $null -ne $_.Sub }).Count -gt 0) { return $false }
    foreach ($st in $Group.Steps) {
        $e = Get-StepEntry -Entry $Entry -Sub $st.Sub
        if (-not (Test-Path -LiteralPath $e.FullPath -PathType Container)) { return $false }
        if (-not (Test-CommandVisible -Def (Get-CommandDef -Id $st.Command) -Entry $e)) { return $false }
    }
    return $true
}

function Invoke-GroupDef {
    # layout = windows — каждый шаг в своём окне.
    # layout = panes / tabs — все шаги в одном окне Windows Terminal: панелями
    # или вкладками. Шаги с shell = none запускаются как обычно, мимо терминала.
    # Версия PHP спрашивается один раз на всю группу. Отмена любого вопроса
    # обрывает группу: в режиме panes/tabs не откроется ничего.
    param($Group, $Entry)
    $collect = ($Group.Layout -eq 'panes' -or $Group.Layout -eq 'tabs')
    if ($collect -and -not (Get-Command 'wt.exe' -ErrorAction SilentlyContinue)) {
        Show-Message "Windows Terminal (wt.exe) не найден — шаги откроются отдельными окнами." Yellow
        $collect = $false
    }

    $script:GroupPhp = @{}
    $parts = @()
    try {
        foreach ($st in $Group.Steps) {
            $e = Get-StepEntry -Entry $Entry -Sub $st.Sub
            $r = Invoke-CommandDef -Def (Get-CommandDef -Id $st.Command) -Entry $e -Collect:$collect
            if ($r -is [hashtable]) { $parts += $r; continue }
            if (-not $r) { return }
        }
    } finally {
        $script:GroupPhp = $null
    }
    if ($parts.Count -eq 0) { return }

    # wt -w new new-tab -d <папка> <команда> ; split-pane -d <папка> <команда> ...
    # ';' — разделитель команд wt, поэтому внутри самих команд он экранируется.
    $sub = if ($Group.Layout -eq 'panes') { 'split-pane' } else { 'new-tab' }
    $wt = @()
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $verb = if ($i -eq 0) { 'new-tab' } else { $sub }
        $wt += "$verb -d `"$($parts[$i].Cwd)`" $($parts[$i].Line.Replace(';', '\;'))"
    }
    $line = 'wt.exe -w new ' + ($wt -join ' ; ')
    try {
        # Через помощника, как и cmd: родителем не должен быть powershell.
        Start-ViaHelper -Line $line -Cwd $Entry.ProjectPath
    } catch {
        Show-Message "Не удалось запустить:`n  $line`n`n$($_.Exception.Message)" Red
    }
}

function Resolve-Selection {
    # Список для ключа select. Возвращает выбранное значение или $null (отмена).
    param($Def, $Entry)
    $spec = $Def.Select
    if (-not $spec) { return '' }
    $spec = $spec.Trim()
    $title = if ($Def.SelectTitle) { $Def.SelectTitle } else { $Def.Title }

    $items = @()
    if ($spec.ToLower() -eq 'npm-scripts') {
        $scripts = Get-NpmScripts -ProjectPath $Entry.FullPath
        if ($scripts) { $items = @($scripts.PSObject.Properties | ForEach-Object { $_.Name }) }
        if ($items.Count -eq 0) {
            Show-Message "В package.json нет секции scripts." Yellow
            return $null
        }
    }
    elseif ($spec.ToLower() -eq 'php') {
        $items = Get-AvailablePhp -DirCfg $Entry.Dir
        if ($items.Count -eq 0) { Show-Message "Модули PHP-* не найдены." Red; return $null }
    }
    elseif ($spec -match '^(?i:list)\s*:\s*(.+)$') {
        $items = Split-Csv $matches[1]
    }
    else {
        $items = Split-Csv $spec
    }
    if ($items.Count -eq 0) { return $null }

    $sel = Select-FromList -Title $title -Items $items -Hint 'UP/DOWN, Enter — выбрать, Esc — назад'
    if ($sel -lt 0) { return $null }
    return $items[$sel]
}

function Invoke-CommandDef {
    # $true — запущено, $false — отменено. С -Collect консольная команда не
    # запускается, а возвращается как @{ Line; Cwd } — для сборки в Windows Terminal.
    param($Def, $Entry, [switch]$Collect)

    $vars  = New-EntryVars -Entry $Entry
    $lines = @()

    if ($Def.Php -ne 'no') {
        $engine = $null
        if ($script:GroupPhp -and $script:GroupPhp.ContainsKey($Entry.ProjectPath)) {
            $engine = $script:GroupPhp[$Entry.ProjectPath]
        } else {
            $engine = Resolve-Php -Entry $Entry -Mode $Def.Php
            if ($engine -and $null -ne $script:GroupPhp) { $script:GroupPhp[$Entry.ProjectPath] = $engine }
        }
        if (-not $engine) { return $false }
        $vars['php_name'] = $engine
        $vars['php']      = $engine.ToLower()
        if ($Def.UseOspEnv -and $Entry.Dir.OspEnv) {
            $lines += Expand-Tokens $Entry.Dir.OspEnv $vars
        }
    }

    if ($Def.Select) {
        $picked = Resolve-Selection -Def $Def -Entry $Entry
        if ($null -eq $picked) { return $false }
        $vars['select'] = $picked
    }

    if ($Def.Ask) {
        $text = Read-Text -Prompt $Def.Ask
        if ($null -eq $text) { return $false }
        $vars['input'] = $text
    }

    foreach ($r in $Def.Run) { $lines += Expand-Tokens $r $vars }
    $lines = @($lines | Where-Object { $_ -and $_.Trim() })

    $cwd = if ($Def.Cwd) { Expand-Tokens $Def.Cwd $vars } else { $Entry.FullPath }
    if (-not (Test-Path -LiteralPath $cwd -PathType Container)) { $cwd = $Entry.FullPath }

    # Собираем список процессов к запуску: exe + аргументы + готовая строка.
    $targets = @()
    switch ($Def.Shell) {
        'none' {
            if ($lines.Count -eq 0) { return $false }
            foreach ($line in $lines) {
                $p = Split-ExeArgs -Line $line
                $targets += @{ Exe = $p[0]; Args = $p[1]; Line = $line }
            }
        }
        { $_ -eq 'powershell' -or $_ -eq 'pwsh' } {
            $exe    = if ($Def.Shell -eq 'pwsh') { 'pwsh.exe' } else { 'powershell.exe' }
            $psArgs = '-NoLogo -NoProfile'
            if ($Def.Keep) { $psArgs += ' -NoExit' }
            if ($lines.Count -gt 0) {
                $joined = ($lines -join '; ').Replace('"', '\"')
                $psArgs += " -Command `"$joined`""
            }
            $targets += @{ Exe = $exe; Args = $psArgs; Line = "$exe $psArgs" }
        }
        default {
            # Заголовок окна — чтобы различать окна, когда их открыто несколько.
            # Ставится после osp add: тот задаёт свой заголовок.
            $winTitle = 'title ' + ("$($Entry.Display) - $($Def.Title)" -replace '([\^&|<>])', '^$1')
            if ($Def.Php -ne 'no' -and $Def.UseOspEnv -and $Entry.Dir.OspEnv) {
                $lines = @($lines[0], $winTitle) + @($lines | Select-Object -Skip 1)
            } else {
                $lines = @($winTitle) + $lines
            }

            $flag = if ($Def.Keep) { '/k' } else { '/c' }
            $cmdArgs = $flag
            if ($lines.Count -gt 0) {
                $joined = $lines -join ' && '
                # cmd съедает первую и последнюю кавычку, если строка с неё начинается,
                # поэтому в таком случае оборачиваем всё ещё одной парой.
                if ($joined.StartsWith('"')) { $joined = '"' + $joined + '"' }
                $cmdArgs = "$flag $joined"
            }
            $targets += @{ Exe = 'cmd.exe'; Args = $cmdArgs; Line = "cmd.exe $cmdArgs" }
        }
    }

    if ($Collect -and $Def.Shell -ne 'none') {
        return @{ Line = $targets[0].Line; Cwd = $cwd }
    }

    # spawn = auto: через помощника для cmd (иначе osp видит родителем
    # powershell и отказывается работать), напрямую — для всего остального.
    $useHelper = switch ($Def.Spawn) {
        'helper' { $true }
        'direct' { $false }
        default  { $Def.Shell -ne 'none' -and $Def.Shell -ne 'powershell' -and $Def.Shell -ne 'pwsh' }
    }

    foreach ($t in $targets) {
        try {
            if ($useHelper) {
                Start-ViaHelper -Line $t.Line -Cwd $cwd
            } elseif ($t.Args) {
                Start-Process -FilePath $t.Exe -ArgumentList $t.Args -WorkingDirectory $cwd | Out-Null
            } else {
                Start-Process -FilePath $t.Exe -WorkingDirectory $cwd | Out-Null
            }
        } catch {
            Show-Message "Не удалось запустить:`n  $($t.Line)`n`n$($_.Exception.Message)" Red
        }
    }
    return $true
}

function Start-ViaHelper {
    # Запуск через pult-spawn.vbs: родителем окна становится wscript.exe.
    # Команда передаётся файлом-заданием, чтобы не экранировать кавычки.
    param([string]$Line, [string]$Cwd)

    $vbs = Join-Path $PSScriptRoot 'pult-spawn.vbs'
    if (-not (Test-Path -LiteralPath $vbs)) {
        # Запасной вариант: посредник cmd (родителем станет он же, а не PowerShell).
        Start-Process -FilePath 'cmd.exe' -ArgumentList "/c start `"`" $Line" -WorkingDirectory $Cwd | Out-Null
        return
    }
    $job = Join-Path $env:TEMP ('pult-' + [Guid]::NewGuid().ToString('N') + '.job')
    [System.IO.File]::WriteAllText($job, "$Cwd`r`n$Line`r`n", [System.Text.UnicodeEncoding]::new($false, $true))
    # Start-Process не берёт аргументы в кавычки — пути с пробелами квотируем сами.
    Start-Process -FilePath 'wscript.exe' -ArgumentList "//nologo `"$vbs`" `"$job`"" | Out-Null
}

function Split-ExeArgs {
    # Делит строку запуска на программу и аргументы (с учётом кавычек в пути).
    param([string]$Line)
    $line = $Line.Trim()
    if ($line.StartsWith('"')) {
        $end = $line.IndexOf('"', 1)
        if ($end -lt 0) { $end = $line.Length - 1 }
        return @($line.Substring(1, $end - 1), $line.Substring([Math]::Min($end + 1, $line.Length)).Trim())
    }
    $sp = $line.IndexOf(' ')
    if ($sp -lt 0) { return @($line, '') }
    return @($line.Substring(0, $sp), $line.Substring($sp + 1).Trim())
}

# ============================================================================
#  Меню действий
# ============================================================================

function Show-ActionMenu {
    param($Entry)

    # Курсор остаётся на последнем выбранном пункте — и после запуска команды,
    # и при повторном заходе в этот же проект.
    if ($null -eq $script:ActionIdx) { $script:ActionIdx = @{} }
    $key = $Entry.FullPath
    $lastIdx = if ($script:ActionIdx.ContainsKey($key)) { $script:ActionIdx[$key] } else { -1 }

    while ($true) {
        $items = @(); $defs = @()
        foreach ($id in $Entry.Dir.Commands) {
            $group = Get-GroupDef -Id $id
            if ($group) {
                $problem = Get-GroupProblem -Group $group
                if ($problem) {
                    $items += "$($group.Title)  [$problem]"
                    $defs  += $null
                    continue
                }
                if (-not (Test-GroupVisible -Group $group -Entry $Entry)) { continue }
                $items += $group.Title
                $defs  += $group
                continue
            }
            $def = Get-CommandDef -Id $id
            if (-not $def) {
                $items += "$id  [нет секции [command:$id] в ini]"
                $defs  += $null
                continue
            }
            if (-not (Test-CommandVisible -Def $def -Entry $Entry)) { continue }
            $items += $def.Title
            $defs  += $def
        }

        $items += '<-- Назад к списку проектов'; $defs += 'back'
        $items += 'Выход';                       $defs += 'quit'

        $title = "Проект: $($Entry.Display)"
        $title += "`nПуть:   $($Entry.FullPath)"
        if ($Entry.Dir.Osp) {
            $php = Get-PhpFromProjectIni -Entry $Entry
            $title += if ($php) { "`nPHP:    $php  (из $($Entry.Dir.ProjectIni))" }
                      else      { "`nPHP:    не задан в $($Entry.Dir.ProjectIni) — будет спрошен" }
        }
        $title += "`n`nЧто запустить?"

        $sel = Select-FromList -Title $title -Items $items -InitialIndex $lastIdx `
            -Hint 'UP/DOWN, Enter — запуск, Esc — назад к проектам'
        if ($sel -lt 0) { return 'back' }
        $lastIdx = $sel
        $script:ActionIdx[$key] = $sel

        $chosen = $defs[$sel]
        if ($chosen -eq 'back') { return 'back' }
        if ($chosen -eq 'quit') { return 'quit' }
        if ($null -eq $chosen)  { continue }

        if ($chosen.IsGroup) {
            Invoke-GroupDef -Group $chosen -Entry $Entry
        } else {
            Invoke-CommandDef -Def $chosen -Entry $Entry | Out-Null
        }
    }
}

# ============================================================================
#  Главный цикл
# ============================================================================

$dirConfigs   = Get-DirConfigs
$launcherName = Get-IniValue $userIni['launcher'] 'title' 'Проекты'

# Последние открытые проекты: полные пути, свежие сверху. Файл рядом с пультом,
# в git не хранится. Путей держим с запасом: удалённые и скрытые пропускаются.
$script:RecentPath = Join-Path $PSScriptRoot 'pult.recent'
$script:RecentMax  = 5
$recentRaw = Get-IniValue $userIni['launcher'] 'recent' $null
if ($null -ne $recentRaw) {
    $n = 0
    if ([int]::TryParse($recentRaw.Trim(), [ref]$n) -and $n -ge 0) { $script:RecentMax = $n }
}

function Read-Recent {
    if (-not (Test-Path -LiteralPath $script:RecentPath)) { return @() }
    return @(Get-Content -LiteralPath $script:RecentPath -Encoding UTF8 -ErrorAction SilentlyContinue |
        Where-Object { $_ -and $_.Trim() })
}

function Add-Recent {
    param([string]$Path)
    if ($script:RecentMax -le 0) { return }
    $paths = @($Path) + @(Read-Recent | Where-Object { $_ -ne $Path }) | Select-Object -First 30
    try {
        [System.IO.File]::WriteAllLines($script:RecentPath, [string[]]@($paths), [System.Text.UTF8Encoding]::new($true))
    } catch { }
}

function Get-MainList {
    # Список строится абзацами: сначала «Последние открытые», затем по абзацу на
    # директорию — заголовок + её проекты + «Создать проект».
    # Rows: проект, @{ CreateIn = директория } или $null (заголовок/пустая строка).
    # Blocks: 'recent' или путь директории — чтобы вернуть курсор в тот же абзац.
    param($Entries)
    $displays = @(); $tags = @(); $selectable = @(); $orange = @(); $rows = @(); $blocks = @()

    if ($script:RecentMax -gt 0) {
        $byPath = @{}
        foreach ($e in $Entries) { if (-not $byPath.ContainsKey($e.FullPath)) { $byPath[$e.FullPath] = $e } }
        $recent = @()
        foreach ($p in (Read-Recent)) {
            if ($recent.Count -ge $script:RecentMax) { break }
            if ($byPath.ContainsKey($p)) { $recent += $byPath[$p] }
        }
        if ($recent.Count -gt 0) {
            $displays += 'Последние открытые'; $tags += ''; $selectable += $false; $orange += $true
            $rows += $null; $blocks += 'recent'
            foreach ($e in $recent) {
                $displays += "  $($e.Display)"; $tags += ''; $selectable += $true; $orange += $false
                $rows += $e; $blocks += 'recent'
            }
        }
    }

    foreach ($cfg in $dirConfigs) {
        if (-not (Test-Path -LiteralPath $cfg.Path -PathType Container)) { continue }
        $group = @($Entries | Where-Object { $_.Dir.Path -eq $cfg.Path })
        if ($group.Count -eq 0 -and -not $cfg.Create) { continue }
        if ($rows.Count -gt 0) {
            $displays += ' '; $tags += ''; $selectable += $false; $orange += $false; $rows += $null; $blocks += ''
        }

        $displays += $cfg.Title; $tags += ''; $selectable += $false; $orange += $false
        $rows += $null; $blocks += $cfg.Path
        foreach ($e in $group) {
            $displays   += "  $($e.Display)"
            $tags       += $(if ($cfg.Marker -and -not $e.HasOsp) { "  [нет $($cfg.ProjectIni)]" } else { '' })
            $selectable += $true
            $orange     += $false
            $rows       += $e
            $blocks     += $cfg.Path
        }
        if ($cfg.Create) {
            $displays += '  + Создать проект'; $tags += ''; $selectable += $true; $orange += $false
            $rows     += @{ CreateIn = $cfg }; $blocks += $cfg.Path
        }
    }
    return @{ Displays = $displays; Tags = $tags; Selectable = $selectable; Orange = $orange
              Rows = $rows; Blocks = $blocks }
}

function Find-MainRow {
    # Индекс проекта в списке: сначала в том же абзаце, потом где угодно; -1 — нет.
    param($List, [string]$Path, [string]$Block)
    $any = -1
    for ($i = 0; $i -lt $List.Rows.Count; $i++) {
        $r = $List.Rows[$i]
        if (-not $r -or $r -is [hashtable] -or $r.FullPath -ne $Path) { continue }
        if ($List.Blocks[$i] -eq $Block) { return $i }
        if ($any -lt 0) { $any = $i }
    }
    return $any
}

$entries = Get-ProjectEntries -DirConfigs $dirConfigs
$list = Get-MainList -Entries $entries
if ($list.Rows.Count -eq 0) {
    Clear-Host
    Write-Host 'Проекты не найдены. Проверены директории:' -ForegroundColor Red
    foreach ($d in $dirConfigs) { Write-Host "  $($d.Path)" -ForegroundColor DarkGray }
    Write-Host ''
    Write-Host "Впишите свои папки с проектами в секции [dir:...] файла:" -ForegroundColor Yellow
    Write-Host "  $iniPath" -ForegroundColor Yellow
    Write-Host ''
    Read-Host 'Enter — выход' | Out-Null
    exit 0
}

# Курсор возвращается на тот же проект, с которого уходили в меню действий.
$initial = -1
while ($true) {
    $sel = Select-FromList -Title $launcherName -Items $list.Displays -Tags $list.Tags -Selectable $list.Selectable `
        -Orange $list.Orange -Hint 'UP/DOWN, Enter — выбрать, Esc/q — выход' -InitialIndex $initial
    if ($sel -lt 0) { break }
    $initial = $sel

    $row = $list.Rows[$sel]
    if ($row -is [hashtable]) {
        $name = New-ProjectFolder -DirCfg $row.CreateIn
        if (-not $name) { continue }
        # Новая папка появляется в списке, курсор встаёт на неё, сразу открывается её меню.
        $entries = Get-ProjectEntries -DirConfigs $dirConfigs
        $list = Get-MainList -Entries $entries
        $newPath = (Get-Item -LiteralPath (Join-Path $row.CreateIn.Path $name)).FullName
        for ($i = 0; $i -lt $list.Rows.Count; $i++) {
            $r = $list.Rows[$i]
            if ($r -and $r -isnot [hashtable] -and -not $r.Sub -and $r.FullPath -eq $newPath) { $initial = $i; $row = $r; break }
        }
        if ($row -is [hashtable]) {
            # Скрыта include/exclude — меню всё равно открываем.
            $row = [PSCustomObject]@{
                Display = $name; FullPath = $newPath; ProjectPath = $newPath; Folder = $name
                Sub = ''; Dir = $row.CreateIn; HasOsp = $false
            }
        }
    }

    # Проект поднимается наверх «Последних открытых». Курсор после возврата —
    # на нём же и в том же абзаце: из «Последних» это будет первая строка.
    $block = $list.Blocks[$initial]
    Add-Recent -Path $row.FullPath
    if ((Show-ActionMenu -Entry $row) -eq 'quit') { break }
    $list = Get-MainList -Entries $entries
    $found = Find-MainRow -List $list -Path $row.FullPath -Block $block
    if ($found -ge 0) { $initial = $found }
}

Clear-Host
exit 0
