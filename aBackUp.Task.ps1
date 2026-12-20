#requires -Version 5.1

<#
.SYNOPSIS
    Run the profiles configured for the MISLAND scheduled tasks.
    The adjacent aBackUp.ps1 handles backup and restore operations.
.EXAMPLE
    .\aBackUp.Task.ps1 -TaskName pBackUper -WhatIf
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('aBackUper', 'pBackUper')]
    [string]$TaskName,
    [switch]$WhatIf
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$backup = Join-Path $PSScriptRoot 'aBackUp.ps1'
$portable = $TaskName -eq 'pBackUper'
$destination = if ($portable) { 'I:' } else { 'A:' }
$logRoot = [Environment]::GetEnvironmentVariable('.LOGS')
if (-not $logRoot) { $logRoot = "$env:LOCALAPPDATA\aLOGS" }
$taskLog = Join-Path $logRoot "$TaskName.log"
$started = Get-Date

function Open-Report([string]$Path) {
    # Сохраняем привычное открытие сводок в Блокноте. Ошибка его запуска
    # не меняет результат самого копирования.
    try {
        Start-Process -FilePath "$env:SystemRoot\System32\notepad.exe" -ArgumentList ('"' + $Path + '"') -WindowStyle Maximized
    } catch { Write-Warning $_.Exception.Message }
}

function Unlock-PortableDrive {
    # Букву H: может получить другой носитель. Перед запуском программы
    # с правами администратора проверяем диск и подпись Western Digital.
    $unlock = 'H:\WD Drive Unlock.exe'
    $cd = [IO.DriveInfo]::new('H')
    if (-not $cd.IsReady -or $cd.VolumeLabel -ne 'WD Unlocker' -or -not [IO.File]::Exists($unlock)) {
        throw 'Drive I: is unavailable and WD Unlocker was not found on H:.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $unlock
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike '*CN="Western Digital Technologies, Inc."*') {
        throw 'Cannot verify the digital signature of WD Drive Unlock.exe.'
    }
    Start-Process -FilePath $unlock -WindowStyle Normal
    # Как в pBackUper.cmd, пользователь вводит пароль в окне WD.
    for ($i = 0; $i -lt 10 -and -not [IO.Directory]::Exists('I:\'); $i++) {
        Start-Sleep -Seconds 1
    }
}

$rc = 0
$details = @()
try {
    if (-not $WhatIf) {
        $user = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $user.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Configure the task to run with the highest privileges.'
        }
        if ($portable -and -not [IO.Directory]::Exists('I:\')) { Unlock-PortableDrive }
    }
    if (-not [IO.Directory]::Exists("$destination\")) { throw "Drive $destination is unavailable." }
    $volume = [IO.DriveInfo]::new("$destination\").VolumeLabel
    if (-not $volume) { $volume = $destination[0] }
    $logDir = Join-Path $logRoot "aBackUp\$volume"

    # Оба диска получают обычный профиль и KEEPER. Только переносной
    # диск дополнительно получает A:\SnapGit. Ошибки первого вызова
    # сохраняются в общем результате даже при успехе второго.
    $runs = @(
        @{ IncludeDefault = $true; Profile = 'KEEPER' }
        if ($portable) { @{ Profile = 'SNAPGIT' } }
    )
    foreach ($run in $runs) {
        & $backup -Destination $destination -NoElevation -WhatIf:$WhatIf @run
        $result = $LASTEXITCODE
        $rc = [Math]::Max($rc, $result)
        $label = if ($run.ContainsKey('IncludeDefault')) { 'Default + KEEPER' } else { 'SNAPGIT' }
        $details += "$label RC=$result"
        # Ошибка проверки дисков или конфигурации останавливает запись.
        if ($result -eq 2) { break }
    }
    if (-not $WhatIf -and [IO.Directory]::Exists($logDir)) {
        # Открываем только новые сводки, чтобы при сбое не показать вчерашние.
        $ids = @('Default','KEEPER')
        if ($portable) { $ids += 'SNAPGIT' }
        foreach ($id in $ids) {
            $report = Get-ChildItem -LiteralPath $logDir -Directory -Filter "*.$env:COMPUTERNAME.$env:USERNAME.$id" |
                Where-Object CreationTime -ge $started | Sort-Object Name -Descending | Select-Object -First 1
            if ($report) {
                $log = Join-Path $report.FullName "aBackUp.$id.RC.log"
                if ([IO.File]::Exists($log)) { Open-Report $log }
            }
        }
    }
} catch {
    $rc = 2
    $details += $_.Exception.Message
    [Console]::Error.WriteLine($_.Exception.Message)
}

if (-not $WhatIf) {
    # Последний результат остаётся первой записью в прежнем журнале задачи.
    try {
        [void][IO.Directory]::CreateDirectory($logRoot)
        $entry = "{0:dd.MM.yyyy HH:mm:ss}  {1} {2}  RC={3}  {4}`r`n`r`n" -f $started,$TaskName,$destination,$rc,($details -join ' | ')
        $history = if ([IO.File]::Exists($taskLog)) { [IO.File]::ReadAllText($taskLog) } else { '' }
        [IO.File]::WriteAllText($taskLog, $entry + $history, [Text.UTF8Encoding]::new($true))
        if ($rc -eq 2) { Open-Report $taskLog }
    } catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        $rc = 2
    }
}
exit $rc
