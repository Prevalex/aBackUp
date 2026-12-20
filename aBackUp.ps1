#requires -Version 5.1

<#
.SYNOPSIS
    Mirror folders from Windows and .MyF profiles. Use -WhatIf to preview the commands.
.DESCRIPTION
    Each run updates the mirror and writes a summary and a standalone restore script.
    Robocopy /MIR deletes files from the mirror when they disappear from the source.
    Exit codes are 0 for success, 1 for copy or reporting errors, and 2 for setup errors.
.PARAMETER Destination
    An existing drive or folder. aBackUp creates an aBackUp subfolder inside it.
.PARAMETER ProfileName
    Specify a .MyF profile by name or path, for example -Profile KEEPER.
    Without -Profile, use the default .MyF files, Windows folders and browser data.
.PARAMETER IncludeDefault
    Run the default profile first. The exit code reflects failures in either profile.
.PARAMETER ConfigRoot
    Look for .MyF files here. Defaults to the .USR environment variable or the script folder.
.PARAMETER LogRoot
    Store local logs here. Defaults to the .LOGS environment variable or %LOCALAPPDATA%\aLOGS.
.PARAMETER WhatIf
    Show the commands without elevating privileges, checking volumes or writing files.
.PARAMETER NoElevation
    Skip the elevation prompt. Without administrator rights, volume checks and /B are disabled.
.PARAMETER SkipDiskCheck
    Skip volume health checks and chkdsk.
.PARAMETER ExcludeSystem
    Exclude files with the system attribute when mirroring folders.
.PARAMETER ExcludeHidden
    Exclude files with the hidden attribute when mirroring folders.
.PARAMETER Version
    Print the aBackUp version and exit. The short form is -V.
.PARAMETER Help
    Show this help and exit.
.PARAMETER Legacy
    Accept the CMD switches /D (preview), /F (profile), /NA (no elevation),
    /NC (skip disk checks), /S- (exclude system files) and /H- (exclude hidden files).
.EXAMPLE
    .\aBackUp.ps1 -V
.EXAMPLE
    .\aBackUp.ps1 A: -WhatIf
.EXAMPLE
    .\aBackUp.ps1 A: -Profile KEEPER -IncludeDefault -WhatIf
.EXAMPLE
    .\aBackUp.ps1 A: /F KEEPER /D
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Position = 0)] [string]$Destination,
    [Alias('Profile','F')] [string]$ProfileName,
    [switch]$IncludeDefault,
    [string]$ConfigRoot = [Environment]::GetEnvironmentVariable('.USR'),
    [string]$LogRoot = [Environment]::GetEnvironmentVariable('.LOGS'),
    [Alias('DryRun','D')] [switch]$WhatIf,
    [Alias('NA')] [switch]$NoElevation,
    [Alias('NC')] [switch]$SkipDiskCheck,
    [switch]$ExcludeSystem,
    [switch]$ExcludeHidden,
    [Alias('V')] [switch]$Version,
    [Alias('H')] [switch]$Help,
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)] [string[]]$Legacy
)

# Проверка установки не требует диска, профилей или повышения прав.
if ($Version) {
    'aBackUp 0.1.1'
    exit 0
}

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# Robocopy сообщает о скопированных файлах ненулевым кодом даже при успехе.
$PSNativeCommandUseErrorActionPreference = $false
$utf8 = [Text.UTF8Encoding]::new($true)
$machine = $env:COMPUTERNAME
$user = $env:USERNAME

function Resolve-LocalPath([string]$Path) {
    # В aBackUp буква всегда означает корень диска, даже если на нём раньше
    # работали в другом каталоге.
    if ($Path -match '^[a-z]:$') { $Path += '\' }
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if ($resolved -notmatch '^[a-z]:\\') { throw "Expected a path with a drive letter. Received '$Path'." }
    return [IO.Path]::GetFullPath($resolved)
}

# Имена из профиля становятся каталогами на диске с копиями. Разрешаем
# ровно одно имя, чтобы ключ из .MyF не мог вывести /MIR за пределы зеркала.
function Assert-LeafName([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
        $Name -match '[. ]$|^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)') {
        throw "Invalid backup item name '$Name'."
    }
}

function Find-MyF([string]$Name) {
    # Как в aFolders, явно заданный путь и текущий каталог имеют приоритет.
    $candidates = @($Name)
    if ([IO.Path]::GetFileName($Name) -eq $Name) {
        $candidates += [IO.Path]::Combine($ConfigRoot, $Name)
    }
    foreach ($candidate in $candidates) {
        foreach ($suffix in '', '.MyF') {
            $file = Resolve-LocalPath ($candidate + $suffix)
            if ([IO.File]::Exists($file)) { return $file }
        }
    }
    throw "Profile '$Name' was not found. Check the current directory and '$ConfigRoot'."
}

# Читаем .MyF как данные. Не передаём значения интерпретатору команд.
function Import-MyF([string]$Path, [System.Collections.IDictionary]$Folders) {
    $lineNumber = 0
    foreach ($line in [IO.File]::ReadAllLines($Path, [Text.UTF8Encoding]::new($false, $true))) {
        $lineNumber++
        if ($line -match '^\s*(#|$)') { continue }
        $pair = $line.Split([char[]]'=', 2)
        if ($pair.Length -ne 2) { throw "Expected name=path at ${Path}:$lineNumber." }
        $key = $pair[0].Trim()
        Assert-LeafName $key
        $value = $pair[1].Trim()
        if ($value -match '^"(.*)"$') { $value = $Matches[1] }
        # До конца объединения профилей сохраняем и запрет на копирование.
        # Иначе Windows добавила бы исключённую папку заново из реестра.
        if ($value -eq '_') { $Folders[$key] = '_'; continue }
        if (-not [Environment]::GetEnvironmentVariable('.USR')) {
            $value = $value -ireplace '%\.USR%', $ConfigRoot.Replace('$', '$$')
        }
        $value = [Environment]::ExpandEnvironmentVariables($value)
        if ($value -match '%[^%]+%' -or $value -notmatch '^[a-z]:[\\/]') {
            throw "Cannot resolve '$value' to an absolute path at ${Path}:$lineNumber."
        }
        $Folders[$key] = [IO.Path]::GetFullPath($value)
    }
}

function Add-ShellFolders([System.Collections.IDictionary]$Folders) {
    $shell = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey(
        'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders')
    if (-not $shell) { throw 'Cannot read User Shell Folders for the current user.' }
    try {
        foreach ($key in 'Personal','My Music','My Pictures','My Video','Desktop','Favorites','Start Menu') {
            # Два /MIR в один каталог уничтожили бы результат первого прохода.
            if ($Folders.Contains($key)) { continue }
            $value = $shell.GetValue($key)
            if ($value -notmatch '^[a-z]:\\') { throw "Cannot resolve the Windows folder '$key'." }
            $Folders[$key] = [IO.Path]::GetFullPath($value)
        }
    } finally { $shell.Dispose() }
}

# Source запоминает исходный путь. Relative задаёт место внутри копии,
# поэтому для восстановления пригоден носитель с любой буквой.
function New-BackupItem([string]$Name, [string]$Source, [string]$Relative, [bool]$IsFile) {
    [pscustomobject]@{
        Name = $Name
        Source = $Source
        Relative = $Relative
        IsFile = $IsFile
        Success = $false
    }
}

# Сначала строим полный план. До завершения проверки конфигурации ничего не пишем.
function New-BackupPlan([string]$CustomFile) {
    $folders = [ordered]@{}
    if ($CustomFile) {
        # Отдельный профиль полностью задаёт свой набор. Папки пользователя
        # и данные браузеров попадут только в отдельное задание Default.
        $id = [IO.Path]::GetFileNameWithoutExtension($CustomFile)
        Assert-LeafName $id
        if ($id -eq 'Default') { throw 'The name Default is reserved for the standard profile.' }
        $profiles = @($CustomFile)
        Import-MyF $CustomFile $folders
    } else {
        $id = 'Default'
        # Поздняя запись с тем же именем заменяет раннюю. Сначала общие
        # настройки, затем уточнения для компьютера и текущего пользователя.
        $profiles = @(
            foreach ($filename in 'Any.Any.MyF', "$machine.Any.MyF", "$machine.$user.MyF") {
                $path = [IO.Path]::Combine($ConfigRoot, $filename)
                if ([IO.File]::Exists($path)) {
                    Import-MyF $path $folders
                    $path
                }
            }
        )
        Add-ShellFolders $folders
    }
    $items = @(
        foreach ($entry in $folders.GetEnumerator()) {
            if ($entry.Value -eq '_') { continue }
            if ($entry.Key -eq 'Browsers') { throw "The name Browsers is reserved for browser files." }
            New-BackupItem $entry.Key $entry.Value $entry.Key $false
        }
        if (-not $CustomFile) {
            # Закладки и история — четыре отдельных файла. Зеркалирование
            # каталога браузера захватило бы кэш и остальные данные профиля.
            foreach ($browser in 'Chrome', 'Edge') {
                $vendor = if ($browser -eq 'Chrome') { 'Google' } else { 'Microsoft' }
                foreach ($file in 'Bookmarks','History') {
                    $name = "${browser}_$file"
                    $path = "$env:LOCALAPPDATA\$vendor\$browser\User Data\Default\$file"
                    New-BackupItem $name $path "Browsers\$name" $true
                }
            }
        }
    )
    if (-not $items.Count) { throw "Profile '$id' contains no folders to back up." }
    [pscustomobject]@{ Id = $id; Profiles = $profiles; Items = $items }
}

# Эти функции также входят в автономный сценарий восстановления.
function Assert-SeparatePaths([string]$First, [string]$Second) {
    $a = [IO.Path]::GetFullPath($First).TrimEnd('\') + '\'
    $b = [IO.Path]::GetFullPath($Second).TrimEnd('\') + '\'
    if ($a.StartsWith($b, [StringComparison]::OrdinalIgnoreCase) -or
        $b.StartsWith($a, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Paths overlap. Check '$First' and '$Second'."
    }
}

function Assert-WritePath([string]$Path) {
    # Не позволяем подменить каталог назначения ссылкой на другое дерево.
    $current = [IO.Path]::GetFullPath($Path)
    while ($current -and $current.Length -gt 3) {
        if ([IO.Directory]::Exists($current) -or [IO.File]::Exists($current)) {
            if ([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) {
                throw "The destination path contains a link or junction at '$current'."
            }
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function Get-CopyOptions([string]$From, [string]$To, [bool]$Mirror, [string]$Exclude, [bool]$Admin) {
    # Зеркало повторяет удаления. При обычном восстановлении /E возвращает
    # содержимое подкаталогов и оставляет файлы, которых нет в копии.
    if ($Mirror) { '/MIR' } else { '/E' }
    # Не переходим по соединениям каталогов. После ошибки пробуем ещё
    # дважды с интервалом 3 секунды. /FFT и /DST учитывают разницу временных меток.
    '/NP', '/XJ', '/R:2', '/W:3', '/MT', '/FFT', '/DST'
    if ($Admin) { '/B' }
    if ($Exclude) { "/XA:$Exclude" }
    # Google Drive может быть на любой из сторон. Для него сохраняем режим
    # с возобновлением передачи и без буферизации больших файлов.
    foreach ($path in $From, $To) {
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
        if ($drive.IsReady -and $drive.VolumeLabel -match 'Google') { '/J', '/Z'; break }
    }
    '/XD', '.tmp.drivedownload', '.tmp.driveupload', '__pycache__', '/XF', 'desktop.ini'
}

# Возвращает фактический код Robocopy. Ошибки обычного копирования идут через исключения.
function Invoke-Transfer([string]$From, [string]$To, [bool]$IsFile, [string[]]$Options, [bool]$Preview) {
    if ($IsFile) {
        Write-Host ('Copy "{0}" "{1}"' -f $From, $To)
    } else {
        Write-Host ('Robocopy "{0}" "{1}" {2}' -f $From, $To, ($Options -join ' '))
    }
    if ($Preview) { return 0 }
    Assert-WritePath $To
    if ($IsFile) {
        if (-not [IO.File]::Exists($From)) { throw "Source file '$From' does not exist." }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($To))
        [IO.File]::Copy($From, $To, $true)
        return 0
    }
    if (-not [IO.Directory]::Exists($From)) { throw "Source folder '$From' is unavailable." }
    & "$env:SystemRoot\System32\robocopy.exe" $From $To @Options | Out-Host
    return $LASTEXITCODE
}

function Invoke-Restore {
    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    if ($Name -and $All) { throw 'Choose either -Name or -All.' }
    if (-not $Name -and -not $All) {
        if ($Apply) { throw 'Specify -Name or -All before using -Apply.' }
        Write-Host "Backed up from $($data.Machine)\$($data.User)"
        Write-Host "Original backup location was $($data.FilesRoot)"
        $data.Items | Format-Table Name, Source, Success -AutoSize | Out-Host
        Write-Host 'For one item, use -From <backup folder> -Name <item> -To <destination>.'
        Write-Host 'For multiple items, use -From <backup folder> -All -DriveMap @{ "D:" = "E:"; "C:" = "F:\OldC" }'
        Write-Host 'Preview only until you specify -Apply. Warning! -Apply -Mirror deletes extra files at the destination.'
        return 0
    }
    foreach ($key in $Name) {
        if ($key -notin $data.Items.Name) { throw "This backup contains no item named '$key'." }
    }
    # Даже на том же компьютере диски могли поменяться местами. Принимаем
    # корень копий только от пользователя, в том числе для предпросмотра.
    if ($From -notmatch '^[a-z]:\\' -or -not [IO.Directory]::Exists($From)) {
        throw 'Use -From with an existing backup folder such as B:\aBackUp\Files\OLDPC\alex.'
    }
    $From = [IO.Path]::GetFullPath($From)
    $selected = @($data.Items | Where-Object { $All -or $_.Name -in $Name })
    if (([int][bool]$To + [int][bool]$DriveMap + [int][bool]$OriginalPaths) -ne 1) {
        throw 'Choose exactly one destination option (-To, -DriveMap or -OriginalPaths).'
    }
    if ($OriginalPaths -and "$env:COMPUTERNAME\$env:USERNAME" -ne "$($data.Machine)\$($data.User)") {
        throw 'The computer or user has changed. Specify new paths with -To or -DriveMap.'
    }
    if ($To -and $selected.Count -ne 1) { throw 'Select one item for -To. Use -DriveMap for multiple items.' }

    # Проверяем весь выбор до первой записи. Если забыли указать одну
    # из новых букв, прерываем операцию ещё до копирования первого файла.
    $targets = @()
    $tasks = foreach ($item in $selected) {
        $src = [IO.Path]::Combine($From, $item.Relative)
        $dst = $To
        if ($OriginalPaths) { $dst = $item.Source }
        if ($DriveMap) {
            # Для D:\Work\Reports и замены D: на E:\OldD новый путь будет
            # E:\OldD\Work\Reports. Старое дерево внутри диска сохраняется.
            $letter = $item.Source.Substring(0, 2)
            $root = [string]$DriveMap[$letter]
            if ($root -notmatch '^[a-z]:(\\.*)?$') { throw "No valid destination was specified for drive $letter" }
            $dst = $root.TrimEnd('\') + $item.Source.Substring(2)
        }
        if ($dst -notmatch '^[a-z]:\\') { throw "Provide an absolute destination path instead of '$dst'." }
        $dst = [IO.Path]::GetFullPath($dst).TrimEnd('\')
        if ($dst.Length -le 3) { throw 'Restoring directly to a drive root is not allowed.' }
        Assert-SeparatePaths $From $dst
        Assert-WritePath $dst
        foreach ($previous in $targets) { Assert-SeparatePaths $previous $dst }
        $targets += $dst
        # После сбоя папка может содержать смесь старых и новых файлов.
        # Использовать такую папку для зеркального восстановления опасно.
        if (-not $item.Success) { throw "The backup of '$($item.Name)' is incomplete. Select only items with Success=True." }
        if (($item.IsFile -and -not [IO.File]::Exists($src)) -or
            (-not $item.IsFile -and -not [IO.Directory]::Exists($src))) { throw "Backup item '$src' is missing." }
        $options = @()
        if (-not $item.IsFile) { $options = @(Get-CopyOptions $src $dst $Mirror $data.Exclude $false) }
        [pscustomobject]@{ From = $src; To = $dst; IsFile = $item.IsFile; Options = $options }
    }
    # Одни и те же проверенные пути используются для просмотра и записи.
    if (-not $Apply) {
        foreach ($task in $tasks) {
            [void](Invoke-Transfer $task.From $task.To $task.IsFile $task.Options $true)
        }
        Write-Host 'Preview only. Add -Apply to write files.'
        return 0
    }
    $failed = $false
    foreach ($task in $tasks) {
        try {
            $rc = Invoke-Transfer $task.From $task.To $task.IsFile $task.Options $false
            if ($rc -lt 0 -or $rc -ge 8) { throw "Robocopy: RC=$rc ($($task.To))" }
        } catch {
            [Console]::Error.WriteLine($_.Exception.Message)
            $failed = $true
        }
    }
    if ($failed) { return 1 }
    return 0
}

# Полный автономный PS1 создаётся до копирования на носитель.
# Пути хранятся в однострочном JSON, без подстановки в команды PowerShell.
function Write-RestoreScript([string]$Path, $Plan) {
    $json = [ordered]@{
        Machine = $machine
        User = $user
        FilesRoot = $filesRoot
        Exclude = $exclude
        Items = $Plan.Items
    } | ConvertTo-Json -Depth 5 -Compress
    $header = @'
#requires -Version 5.1
<#
.SYNOPSIS
    List backed-up items or preview a restore. Use -Apply to write files.
.DESCRIPTION
    Run without arguments to list items. Select successful items with -Name or -All.
    Supply the current backup folder with -From and choose one destination option.
    Use -To for one item or -DriveMap for several. Use -OriginalPaths only on
    the original computer under the original account.
    -Apply can overwrite files. -Apply -Mirror also deletes extra destination files.
.EXAMPLE
    .\aRestore.Default.ps1 -From 'B:\aBackUp\Files\OLDPC\alex' -Name Personal -To 'E:\Documents'
.EXAMPLE
    .\aRestore.Default.ps1 -From 'B:\aBackUp\Files\OLDPC\alex' -All -DriveMap @{ 'D:'='E:'; 'C:'='F:\OldC' }
#>
[CmdletBinding()]
param(
    [string[]]$Name, [switch]$All, [switch]$Apply, [switch]$Mirror,
    [string]$From, [string]$To, [hashtable]$DriveMap, [switch]$OriginalPaths
)
$ErrorActionPreference = 'Stop'
'@
    $body = @(
        $header
        '$data = ConvertFrom-Json -InputObject @'''
        $json
        "'@"
        foreach ($fn in 'Assert-SeparatePaths','Assert-WritePath','Get-CopyOptions','Invoke-Transfer','Invoke-Restore') {
            "function $fn {"
            (Get-Item -LiteralPath "Function:\$fn").Definition
            '}'
        }
        'try { exit (Invoke-Restore) } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 2 }'
    )
    [IO.File]::WriteAllLines($Path, [string[]]$body, $utf8)
}

function Test-BackupPlan($Plans) {
    # Оба профиля пишут в Files\<ПК>\<пользователь>. Повтор ключа привёл
    # бы к очистке первой копии при запуске второго /MIR.
    $names = @{}
    foreach ($plan in $Plans) {
        foreach ($item in $plan.Items) {
            if ($names.ContainsKey($item.Name)) {
                throw "Duplicate item name '$($item.Name)' in the backup plan. No files were copied."
            }
            $names[$item.Name] = $true
            if ($item.Source.Length -le 3) { throw "Invalid backup source '$($item.Source)'." }
            $item.Source = $item.Source.TrimEnd('\')
            # Если зеркало или текущий журнал лежит внутри источника,
            # задание начнёт копировать собственный результат.
            Assert-SeparatePaths $item.Source $backupRoot
            Assert-SeparatePaths $item.Source $localLogs
            Assert-WritePath ([IO.Path]::Combine($filesRoot, $item.Relative))
        }
    }
    Assert-SeparatePaths $localLogs $backupRoot
    Assert-WritePath $localLogs
    Assert-WritePath $archiveRoot
}

# Проверяем каждый том один раз за весь запуск, без исправлений файловой системы.
function Assert-DrivesReady($Plans) {
    $roots = @($Plans | ForEach-Object {
        foreach ($item in $_.Items) { [IO.Path]::GetPathRoot($item.Source) }
    })
    $roots += [IO.Path]::GetPathRoot($Destination)
    foreach ($root in ($roots | Sort-Object -Unique)) {
        $drive = [IO.DriveInfo]::new($root)
        for ($attempt = 1; -not $drive.IsReady -and $attempt -le 5; $attempt++) {
            Write-Host "Waiting for drive $root ($attempt/5)"
            Start-Sleep -Seconds 30
        }
        if (-not $drive.IsReady) { throw "Drive $root is unavailable." }
        # Виртуальный диск нужен для чтения, но chkdsk к нему неприменим.
        if ($drive.VolumeLabel -match 'Google') { continue }
        $letter = $root.Substring(0, 2)
        Write-Host "Checking drive $letter"
        $volume = Get-CimInstance -ClassName Win32_Volume -Filter "DriveLetter='$letter'"
        if (-not $volume) { throw "Cannot inspect volume $letter" }
        if ($volume.DirtyBitSet) { throw "Windows flagged volume $letter for a disk check." }
        if ($null -eq $volume.DirtyBitSet) {
            # Некоторые тома не сообщают состояние через Win32_Volume.
            & "$env:SystemRoot\System32\fsutil.exe" dirty query $letter | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Cannot verify the health of volume $letter" }
        }
        & "$env:SystemRoot\System32\chkdsk.exe" $letter | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "chkdsk on $letter returned exit code $LASTEXITCODE." }
    }
}

# В одном задании продолжаем после ошибки отдельной папки. В журнале и
# сценарии восстановления остаётся результат каждого элемента.
function Invoke-BackupPlan($Plan) {
    $id = $Plan.Id
    $started = Get-Date
    $job = '{0:yyyy-MM-dd_HH-mm-ss-fff}.{1}.{2}.{3}' -f $started, $machine, $user, $id
    $jobDir = [IO.Path]::Combine($localLogs, $job)
    $archive = [IO.Path]::Combine($archiveRoot, $job)
    $rcLog = [IO.Path]::Combine($jobDir, "aBackUp.$id.RC.log")
    $restore = [IO.Path]::Combine($jobDir, "aRestore.$id.ps1")
    Write-Host "[$id] $($Plan.Profiles -join ', ')"
    # В режиме просмотра нельзя даже создать каталог на внешнем диске
    # или заменить журнал предыдущего запуска.
    if (-not $WhatIf) {
        [void][IO.Directory]::CreateDirectory($jobDir)
        [void][IO.Directory]::CreateDirectory($archive)
        [void][IO.Directory]::CreateDirectory($filesRoot)
        [IO.File]::WriteAllLines($rcLog, [string[]]@(
            "$job | $volumeName | $filesRoot"
            "Profiles: $($Plan.Profiles -join ', ')"
            "Admin: $admin | Disk checks: $checkDrives | Exclude: $exclude"
            'Robocopy: 0..7 OK, >=8 ERROR'
        ), $utf8)
        Write-Host "Writing the summary to $rcLog"
    }

    $failed = 0
    foreach ($item in $Plan.Items) {
        $target = [IO.Path]::Combine($filesRoot, $item.Relative)
        $options = @()
        try {
            if (-not $item.IsFile) {
                $options = @(Get-CopyOptions $item.Source $target $true $exclude $admin)
                if (-not $WhatIf) { $options += "/UNILOG:$jobDir\Folder.$($item.Name).log" }
            }
            $rc = Invoke-Transfer $item.Source $target $item.IsFile $options $WhatIf
            if ($WhatIf) { continue }
            # У Robocopy коды 1..7 описывают выполненную работу и различия.
            # Ошибку копирования он обозначает кодом от 8.
            $item.Success = $rc -ge 0 -and $rc -lt 8
            $status = "RC=$rc"
        } catch {
            if ($WhatIf) { throw }
            $status = $_.Exception.Message
        }
        $result = if ($item.Success) { 'OK' } else { $failed++; 'ERROR' }
        $line = "[$result] $($item.Name) | $status | $($item.Source) -> $target"
        if (-not $item.Success) { [Console]::Error.WriteLine($line) }
        [IO.File]::AppendAllText($rcLog, "$line`r`n", $utf8)
    }
    if ($WhatIf) { return 0 }

    $elapsed = (Get-Date) - $started
    $summary = "[$id] Items=$($Plan.Items.Count) | Errors=$failed | Elapsed=$elapsed"
    Write-Host $summary
    [IO.File]::AppendAllText($rcLog, "$summary`r`n", $utf8)
    Write-RestoreScript $restore $Plan
    # В Logs храним результаты всех запусков. В Files остаётся одно
    # актуальное зеркало данных с последней сводкой каждого профиля.
    foreach ($file in [IO.Directory]::GetFiles($jobDir)) {
        $name = [IO.Path]::GetFileName($file)
        [IO.File]::Copy($file, [IO.Path]::Combine($archive, $name), $false)
    }
    # У профилей разные имена. Не удаляем маской предыдущие журналы и сценарии.
    foreach ($file in $rcLog, $restore) {
        $to = [IO.Path]::Combine($filesRoot, [IO.Path]::GetFileName($file))
        Assert-WritePath $to
        [IO.File]::Copy($file, $to, $true)
    }
    if ($failed) { return 1 }
    return 0
}

function Start-ElevatedBackup {
    # Запускаем ту же версию PowerShell и ждём её результата. Абсолютные
    # пути сохраняют выбор профиля при смене рабочего каталога после UAC.
    $exe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    $arguments = @(
        '-NoProfile'; '-File'; $PSCommandPath; '-NoElevation'
        '-Destination'; $Destination
        '-ConfigRoot'; $ConfigRoot
        '-LogRoot'; $LogRoot
        if ($customFile) { '-Profile'; $customFile }
        if ($IncludeDefault) { '-IncludeDefault' }
        if ($SkipDiskCheck) { '-SkipDiskCheck' }
        if ($ExcludeHidden) { '-ExcludeHidden' }
        if ($ExcludeSystem) { '-ExcludeSystem' }
    )
    # Сохраняем аргументы с пробелами и завершающим слешем, включая корень A:\.
    $quoted = foreach ($arg in $arguments) {
        if ($arg.Contains('"')) { throw "Unexpected double quote in argument '$arg'." }
        '"' + ($arg -replace '(\\+)$', '$1$1') + '"'
    }
    $process = Start-Process -FilePath "$PSHOME\$exe" -ArgumentList ($quoted -join ' ') -Verb RunAs -Wait -PassThru
    return $process.ExitCode
}

# Точка входа. Приводим прежние ключи CMD и новые параметры к одному набору
# настроек до проверки прав и до любых операций записи.
try {
    if ($Help -or $Destination -in '/?', '-h') {
        Get-Help -Name $PSCommandPath -Detailed | Out-Host
        exit 0
    }
    if (-not $Destination) { throw 'Specify a drive or folder. Try .\aBackUp.ps1 E: -WhatIf' }
    for ($i = 0; $Legacy -and $i -lt $Legacy.Count; $i++) {
        switch ($Legacy[$i]) {
            '/D'  { $WhatIf = $true }
            '/NA' { $NoElevation = $true }
            '/NC' { $SkipDiskCheck = $true }
            '/S-' { $ExcludeSystem = $true }
            '/H-' { $ExcludeHidden = $true }
            '/F'  {
                $i++
                if ($ProfileName -or $i -ge $Legacy.Count -or [string]::IsNullOrWhiteSpace($Legacy[$i]) -or $Legacy[$i] -match '^/') {
                    throw 'Specify one profile after /F.'
                }
                $ProfileName = $Legacy[$i]
            }
            default { throw "Unknown argument '$($Legacy[$i])'." }
        }
    }
    if ($PSBoundParameters.ContainsKey('ProfileName') -and [string]::IsNullOrWhiteSpace($ProfileName)) {
        throw 'Specify a profile name or path after -Profile.'
    }
    # На компьютере без библиотеки CMD профили можно положить рядом со
    # скриптом. Локальные журналы тогда пойдут в профиль Windows.
    if (-not $ConfigRoot) { $ConfigRoot = $PSScriptRoot }
    if (-not $LogRoot) { $LogRoot = "$env:LOCALAPPDATA\aLOGS" }
    $ConfigRoot = Resolve-LocalPath $ConfigRoot
    $LogRoot = Resolve-LocalPath $LogRoot
    $Destination = Resolve-LocalPath $Destination
    if (-not [IO.Directory]::Exists($Destination)) { throw "Destination '$Destination' is unavailable." }
    $customFile = if ($ProfileName) { Find-MyF $ProfileName }
    $admin = [Security.Principal.WindowsPrincipal]::new(
        [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin -and -not $NoElevation -and -not $WhatIf) {
        exit (Start-ElevatedBackup)
    }

    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Destination))
    $volumeName = $drive.VolumeLabel
    if (-not $volumeName) { $volumeName = $drive.Name.Substring(0, 1) }
    Assert-LeafName $volumeName
    $backupRoot = [IO.Path]::Combine($Destination, 'aBackUp')
    $filesRoot = "$backupRoot\Files\$machine\$user"
    $localLogs = [IO.Path]::Combine($LogRoot, 'aBackUp', $volumeName)
    $archiveRoot = "$backupRoot\Logs\$machine"
    $exclude = ''
    if ($ExcludeSystem) { $exclude += 'S' }
    if ($ExcludeHidden) { $exclude += 'H' }
    # Без -Profile выполняется только Default. С -Profile выполняется
    # отдельное задание, а -IncludeDefault добавляет перед ним Default.
    $plans = @(
        if (-not $customFile -or $IncludeDefault) { New-BackupPlan }
        if ($customFile) { New-BackupPlan $customFile }
    )
    Test-BackupPlan $plans
    $checkDrives = $admin -and -not $SkipDiskCheck -and -not $WhatIf
    if ($WhatIf) { Write-Host 'WHATIF: Skipping disk checks, file transfers and log writes.' }
    elseif ($checkDrives) { Assert-DrivesReady $plans }
    else { Write-Host 'Disk checks are disabled.' }

    # Планировщик видит один итог. Успех KEEPER не должен скрыть ошибку
    # предыдущего задания или сбой сохранения журналов.
    $exitCode = 0
    foreach ($plan in $plans) {
        try {
            $result = Invoke-BackupPlan $plan
            if ($result -ne 0) { $exitCode = 1 }
        } catch {
            [Console]::Error.WriteLine("[$($plan.Id)] $($_.Exception.Message)")
            $exitCode = 1
        }
    }
    exit $exitCode
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 2
}
