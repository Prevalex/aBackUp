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

# Учитываем, задана ли папка явно, даже если она совпала со стандартной.
# Передаём решение установщику из ZIP, включая выпуски со старыми настройками.
if (!$PSBoundParameters.ContainsKey('AddToPath')) {
    $AddToPath = !$PSBoundParameters.ContainsKey('InstallDir')
}
if ($Update -and $Force) { throw 'Use -Update for verified updates or -Force for explicit replacement, not both.' }
$InstallDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir)
$action = "Install $repo $tag"
if ($AddToPath) { $action += ' and add directory to user PATH' }
if (!$PSCmdlet.ShouldProcess($InstallDir, $action)) { return }

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work = Join-Path $temp ('ab-install-' + [guid]::NewGuid().ToString('N'))
$unpacked = Join-Path $work 'release'
[void][IO.Directory]::CreateDirectory($work)
try {
    $installed = Join-Path $InstallDir 'aBackUp.ps1'
    if ($Update -and [IO.File]::Exists($installed)) {
        # Для определения версии достаточно прочитать файл в выбранной папке.
        $text = [IO.File]::ReadAllText($installed)
        if ($text -notmatch "(?m)^\s*'aBackUp (\d+\.\d+\.\d+)'\s*$") {
            throw "Unknown aBackUp version in '$installed'. No files changed."
        }
        $current = $Matches[1]
        if ([version]$current -gt [version]$tag.Substring(1)) {
            throw "Installed version $current is newer than $tag. No files changed."
        }
        if ("v$current" -ne $tag) {
            # Разрешаем автоматическую замену только неизменённых файлов
            # прошлого выпуска. Профили и посторонние файлы в проверку не входят.
            $old = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$repo/releases/tags/v$current"
            if ($old.tag_name -cne "v$current") { throw "Cannot verify version $current." }
            Expand-Release $old "$work\old"
            $files = @{
                'aBackUp.ps1' = 'aBackUp.ps1'
                'aBackUp.cmd' = 'aBackUp.cmd'
                'aBackUp.LICENSE.txt' = 'LICENSE'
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
    & "$unpacked\Install-aBackUp.ps1" -InstallDir $InstallDir -AddToPath:$AddToPath -Force:$Force
} finally {
    # Не оставляем во временной папке архив и вторую копию программы.
    if ([IO.Path]::GetDirectoryName($work) -eq $temp -and
        [IO.Path]::GetFileName($work) -match '^ab-install-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
