#requires -Version 5.1
# GitHub передаёт этот файл как текст. Сохраняйте его в UTF-8 без BOM,
# чтобы PowerShell мог разобрать параметры при запуске из строки.
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\aBackUp",
    [switch]$AddToPath,
    [switch]$Update,
    [switch]$Force
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Выбираем версию один раз. Если между запросами выйдет новый релиз,
# адрес ZIP и его контрольная сумма останутся от одного выпуска.
$repo = 'Prevalex/aBackUp'
$release = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$repo/releases/latest"
if ($release.draft -or $release.prerelease -or $release.tag_name -cnotmatch '^v\d+\.\d+\.\d+$') {
    throw 'Expected a stable aBackUp release with a vX.Y.Z tag.'
}
$tag = $release.tag_name

function Expand-Release($Info, [string]$Folder) {
    $versionTag = $Info.tag_name
    $name = "aBackUp-$($versionTag.Substring(1))-windows.zip"
    $assets = @($Info.assets | Where-Object { $_.name -ceq $name })
    if ($assets.Count -ne 1 -or $assets[0].digest -notmatch '^sha256:[0-9a-f]{64}$') {
        throw "Missing release file or SHA-256 for $name."
    }
    $zip = Join-Path $work $name
    Write-Host "Downloading $repo $versionTag..."
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$repo/releases/download/$versionTag/$name" -OutFile $zip
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    if ("sha256:$hash" -ne $assets[0].digest) {
        throw "SHA-256 mismatch for $name. Installation cancelled."
    }
    Unblock-File -LiteralPath $zip
    Expand-Archive -LiteralPath $zip -DestinationPath $Folder
}

# При повторном запуске обновляем активную установку, даже если при первой
# установке выбрали другую папку. Явный -InstallDir всегда имеет приоритет.
$scriptOnly = $false
if ($Update -and $Force) { throw 'Use -Update for verified updates or -Force for explicit replacement, not both.' }
if ($Update -and !$PSBoundParameters.ContainsKey('InstallDir')) {
    $cmd = Get-Command aBackUp.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) {
        $dir = [IO.Path]::GetDirectoryName($cmd.Path)
        if ([IO.File]::Exists("$dir\PS1\aBackUp.ps1") -and
            [IO.File]::ReadAllText($cmd.Path).Contains('set "script=%~dp0PS1\aBackUp.ps1"')) {
            # На MISLAND у CMD и планировщика одна рабочая копия в PS1.
            # Их собственные сценарии и порядок PATH должны сохраниться.
            $InstallDir = "$dir\PS1"
            $scriptOnly = $true
        } elseif ([IO.File]::Exists("$dir\aBackUp.LICENSE.txt") -and [IO.File]::Exists("$dir\aBackUp.ps1")) {
            $InstallDir = $dir
        } else {
            throw "Unrecognized aBackUp installation at '$dir'. Specify -InstallDir explicitly."
        }
    }
}
$InstallDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir)
if (!$PSCmdlet.ShouldProcess($InstallDir, "Install $repo $tag")) { return }

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work = Join-Path $temp ('ab-install-' + [guid]::NewGuid().ToString('N'))
$unpacked = Join-Path $work 'release'
[void][IO.Directory]::CreateDirectory($work)
try {
    $installed = Join-Path $InstallDir 'aBackUp.ps1'
    if ($Update -and [IO.File]::Exists($installed)) {
        # Не запускаем найденный в PATH файл для определения версии.
        $text = [IO.File]::ReadAllText($installed)
        if ($text -notmatch "(?m)^\s*'aBackUp (\d+\.\d+\.\d+)'\s*$") {
            throw "Unknown aBackUp version in '$installed'. No files changed."
        }
        $current = $Matches[1]
        if ([version]$current -gt [version]$tag.Substring(1)) {
            throw "Installed version $current is newer than $tag. No files changed."
        }
        if ("v$current" -eq $tag -and $scriptOnly) {
            Write-Host "aBackUp $tag - $installed (already installed)"
            return
        }
        if ("v$current" -ne $tag) {
            # Разрешаем автоматическую замену только неизменённых файлов
            # прошлого выпуска. Профили и посторонние файлы в проверку не входят.
            $old = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$repo/releases/tags/v$current"
            if ($old.tag_name -cne "v$current") { throw "Cannot verify version $current." }
            Expand-Release $old "$work\old"
            $files = @{ 'aBackUp.ps1' = 'aBackUp.ps1' }
            if (!$scriptOnly) {
                $files['aBackUp.cmd'] = 'aBackUp.cmd'
                $files['aBackUp.LICENSE.txt'] = 'LICENSE'
            }
            foreach ($name in $files.Keys) {
                $path = Join-Path $InstallDir $name
                $original = Join-Path "$work\old" $files[$name]
                if (![IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path).Hash -ne (Get-FileHash -LiteralPath $original).Hash) {
                    throw "Missing or modified file '$path'. Automatic update cancelled."
                }
            }
            $Force = $true
        }
    }

    Expand-Release $release $unpacked
    if ($scriptOnly) {
        # Планировщик может запустить скрипт во время обновления. Подменяем
        # файл целиком, чтобы он никогда не прочитал недописанную копию.
        if (!$Force -or (Get-Item -LiteralPath $installed -Force).LinkType) { throw "Cannot replace $installed" }
        $staged = "$installed.$([guid]::NewGuid().ToString('N')).tmp"
        try {
            [IO.File]::Copy("$unpacked\aBackUp.ps1", $staged)
            [IO.File]::Replace($staged, $installed, "$work\previous.ps1")
        } finally {
            if ([IO.File]::Exists($staged)) { Remove-Item -LiteralPath $staged }
        }
        Write-Host "aBackUp $tag - $installed"
        return
    }
    & "$unpacked\Install-aBackUp.ps1" -InstallDir $InstallDir -AddToPath:$AddToPath -Force:$Force
} finally {
    # Не оставляем во временной папке архив и вторую копию программы.
    if ([IO.Path]::GetDirectoryName($work) -eq $temp -and
        [IO.Path]::GetFileName($work) -match '^ab-install-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
