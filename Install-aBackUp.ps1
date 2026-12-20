#requires -Version 5.1

<#
.SYNOPSIS
    Install aBackUp from an extracted release or a source checkout.
.PARAMETER InstallDir
    Install here. The default folder is %LOCALAPPDATA%\Programs\aBackUp.
.PARAMETER AddToPath
    Add the folder to PATH for this user and session. This is automatic
    when you omit -InstallDir. Use -AddToPath:$false to opt out.
.PARAMETER Force
    Allow replacement of program files whose contents differ from this release.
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
    throw "Choose a local folder. A PATH entry cannot contain a semicolon. Received '$InstallDir'."
}

# Проверяем весь комплект до записи. Профили и другие файлы пользователя
# в список устанавливаемых файлов не входят.
$pending = foreach ($name in 'aBackUp.ps1', 'aBackUp.cmd', 'LICENSE') {
    $source = Join-Path $PSScriptRoot $name
    $targetName = if ($name -eq 'LICENSE') { 'aBackUp.LICENSE.txt' } else { $name }
    $target = Join-Path $InstallDir $targetName
    if (![IO.File]::Exists($source)) { throw "The installation package is missing '$source'." }
    if (Test-Path -LiteralPath $target) {
        $file = Get-Item -LiteralPath $target -Force
        if ($file.PSIsContainer -or $file.LinkType) { throw "Expected a regular file at '$target'." }
        if ((Get-FileHash -LiteralPath $source).Hash -eq (Get-FileHash -LiteralPath $target).Hash) { continue }
        if (!$Force) { throw "The existing file '$target' differs from this release. Use -Force to replace it." }
    }
    [pscustomobject]@{ Source = $source; Target = $target }
}

$action = 'Install aBackUp'
if ($AddToPath) { $action += ' and add the folder to the user PATH' }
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
    Write-Host 'Sign out of Windows and back in to make the PATH change available to other applications.'
}
Write-Host "Installed aBackUp in '$InstallDir'. Run & '$InstallDir\aBackUp.cmd' -V to check the version."
