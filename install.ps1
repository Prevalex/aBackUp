#requires -Version 5.1
# GitHub передаёт этот файл как текст. Сохраняйте его в UTF-8 без BOM,
# чтобы PowerShell мог разобрать параметры при запуске из строки.
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\aBackUp",
    [switch]$AddToPath,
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
$name = "aBackUp-$($tag.Substring(1))-windows.zip"
$assets = @($release.assets | Where-Object { $_.name -ceq $name })
if ($assets.Count -ne 1 -or $assets[0].digest -notmatch '^sha256:[0-9a-f]{64}$') {
    throw "Missing release file or SHA-256 for $name."
}
if (!$PSCmdlet.ShouldProcess($InstallDir, "Install $repo $tag")) { return }

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work = Join-Path $temp ('ab-install-' + [guid]::NewGuid().ToString('N'))
$zip = Join-Path $work $name
$unpacked = Join-Path $work 'release'
[void][IO.Directory]::CreateDirectory($work)
try {
    Write-Host "Downloading $repo $tag..."
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$repo/releases/download/$tag/$name" -OutFile $zip
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    if ("sha256:$hash" -ne $assets[0].digest) {
        throw "SHA-256 mismatch for $name. Installation cancelled."
    }

    # Распаковываем только проверенный архив. За обновление файлов, профили
    # и пользовательский PATH отвечает установщик именно этого выпуска.
    Unblock-File -LiteralPath $zip
    Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
    & "$unpacked\Install-aBackUp.ps1" -InstallDir $InstallDir -AddToPath:$AddToPath -Force:$Force
} finally {
    # Не оставляем во временной папке архив и вторую копию программы.
    if ([IO.Path]::GetDirectoryName($work) -eq $temp -and
        [IO.Path]::GetFileName($work) -match '^ab-install-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
