#requires -Version 5.1

<#
.SYNOPSIS
    Устанавливает aBackUp из распакованного архива или каталога проекта.
.PARAMETER InstallDir
    Каталог программы. По умолчанию — %LOCALAPPDATA%\Programs\aBackUp.
.PARAMETER AddToPath
    Добавить папку в PATH пользователя и этого сеанса. Без -InstallDir это
    происходит автоматически. Для отключения укажите -AddToPath:$false.
.PARAMETER Force
    Разрешить замену отличающихся файлов программы при обновлении.
.EXAMPLE
    .\Install-aBackUp.ps1
.EXAMPLE
    .\Install-aBackUp.ps1 -InstallDir 'D:\Tools\aBackUp' -AddToPath
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\aBackUp",
    [switch]$AddToPath,
    [switch]$Force
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# При явном выборе папки меняем PATH только по просьбе пользователя.
if (!$PSBoundParameters.ContainsKey('AddToPath')) {
    $AddToPath = !$PSBoundParameters.ContainsKey('InstallDir')
}

function Add-PathEntry([string]$PathList, [string]$Directory) {
    foreach ($entry in $PathList.Split(';')) {
        if ([Environment]::ExpandEnvironmentVariables($entry.Trim('"')).TrimEnd('\') -eq $Directory) {
            return $PathList
        }
    }
    if ($PathList -and !$PathList.EndsWith(';')) { $PathList += ';' }
    return $PathList + $Directory
}

$InstallDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir).TrimEnd('\')
if ($InstallDir -notmatch '^[a-z]:\\' -or ($AddToPath -and $InstallDir.Contains(';'))) {
    throw "Укажите локальную папку. Для PATH в имени не должно быть точки с запятой. Получено '$InstallDir'."
}

# Проверяем весь комплект до записи. Профили и другие файлы пользователя
# в список устанавливаемых файлов не входят.
$pending = foreach ($name in 'aBackUp.ps1', 'aBackUp.cmd', 'LICENSE') {
    $source = Join-Path $PSScriptRoot $name
    $targetName = if ($name -eq 'LICENSE') { 'aBackUp.LICENSE.txt' } else { $name }
    $target = Join-Path $InstallDir $targetName
    if (![IO.File]::Exists($source)) { throw "В комплекте отсутствует файл '$source'." }
    if (Test-Path -LiteralPath $target) {
        $file = Get-Item -LiteralPath $target -Force
        if ($file.PSIsContainer -or $file.LinkType) { throw "Ожидался обычный файл '$target'." }
        if ((Get-FileHash -LiteralPath $source).Hash -eq (Get-FileHash -LiteralPath $target).Hash) { continue }
        if (!$Force) { throw "Файл '$target' уже существует и отличается. Для обновления укажите -Force." }
    }
    [pscustomobject]@{ Source = $source; Target = $target }
}

$action = 'Установить aBackUp'
if ($AddToPath) { $action += ' и добавить папку в PATH пользователя' }
if (!$PSCmdlet.ShouldProcess($InstallDir, $action)) { return }

[void][IO.Directory]::CreateDirectory($InstallDir)
foreach ($item in $pending) {
    [IO.File]::Copy($item.Source, $item.Target, $Force.IsPresent)
}

if ($AddToPath) {
    # PATH процесса объединяет системные и личные каталоги. В профиль пишем
    # только пользовательскую часть, сохраняя ссылки вида %USERPROFILE%.
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $old = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $new = Add-PathEntry $old $InstallDir
        if ($new -ne $old) {
            $kind = if ($old) { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
            $key.SetValue('Path', $new, $kind)
        }
    } finally { $key.Dispose() }
    $env:Path = Add-PathEntry $env:Path $InstallDir
    Write-Host 'Для остальных приложений изменение PATH вступит в силу после повторного входа в Windows.'
}
Write-Host "aBackUp установлен. Проверка версии: & '$InstallDir\aBackUp.cmd' -V"
