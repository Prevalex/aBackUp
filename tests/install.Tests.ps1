#requires -Version 5.1
# Ответы GitHub заменены локальными данными. Установщик из архива только
# возвращает параметры, чтобы тесты не меняли файлы программы и PATH.
$ErrorActionPreference = 'Stop'
$file = Join-Path $PSScriptRoot '..\install.ps1'
$source = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($file))
$loader = [scriptblock]::Create($source)
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $temp ('ab-fetch-test-' + [guid]::NewGuid().ToString('N'))
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$fixture = "$root\fixture.zip"
$asset = @{ name = 'aBackUp-2.10.3-windows.zip'; digest = '' }
$reply = @{ tag_name = 'v2.10.3'; draft = $false; prerelease = $false; assets = @($asset) }

function Invoke-RestMethod([string]$Uri, [switch]$UseBasicParsing) {
    if ($Uri -cmatch '^https://raw\.githubusercontent\.com/Prevalex/aBackUp/[0-9a-f]{40}/install\.ps1$') {
        return $source
    }
    if ($Uri -cne 'https://api.github.com/repos/Prevalex/aBackUp/releases/latest') { throw "Unexpected API: $Uri" }
    return $reply
}

function Invoke-WebRequest([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing) {
    if ($Uri -cne 'https://github.com/Prevalex/aBackUp/releases/download/v2.10.3/aBackUp-2.10.3-windows.zip') {
        throw "Unexpected ZIP: $Uri"
    }
    [IO.File]::Copy($fixture, $OutFile)
}

function Assert-Rejected([string]$Message) {
    try { & $loader -InstallDir "$root\app" } catch {
        if ($_.Exception.Message -notlike $Message) { throw }
        Write-Host "OK: $($_.Exception.Message)"
        return
    }
    throw "Expected rejection: $Message"
}

try {
    [void][IO.Directory]::CreateDirectory($root)
    $env:TEMP = $env:TMP = $root
    $stub = 'param($InstallDir, [switch]$AddToPath, [switch]$Force) "$InstallDir|$AddToPath|$Force"'
    [IO.File]::WriteAllText("$root\Install-aBackUp.ps1", $stub)
    Compress-Archive -LiteralPath "$root\Install-aBackUp.ps1" -DestinationPath $fixture
    $asset.digest = 'sha256:' + (Get-FileHash -LiteralPath $fixture).Hash.ToLowerInvariant()
    $result = & $loader -InstallDir "$root\app" -AddToPath -Force
    if ($result -cne "$root\app|True|True") { throw 'Incorrect installer parameters' }
    Write-Host 'OK: Версия, имя ZIP, контрольная сумма и параметры установщика'

    # Короткая команда добавляет программу в PATH без принудительной замены.
    $entry = Join-Path $PSScriptRoot '..\get.ps1'
    $result = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($entry)) | Invoke-Expression
    if ($result -cne "$env:LOCALAPPDATA\Programs\aBackUp|True|False") { throw 'Incorrect quick install defaults' }
    Write-Host 'OK: Короткая команда передаёт -AddToPath без -Force'

    $reply.prerelease = $true
    Assert-Rejected 'Expected a stable*'
    $reply.prerelease = $false
    $asset.digest = 'sha256:' + ('0' * 64)
    Assert-Rejected 'SHA-256 mismatch*'
    $asset.digest = $null
    Assert-Rejected 'Missing release file*'
    if (Get-ChildItem -LiteralPath $root -Filter 'ab-install-*') { throw 'Temporary directory left behind' }
    Write-Host 'OK: Временные файлы удалены после успеха и ошибки'
} finally {
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
    if ([IO.Path]::GetDirectoryName($root) -eq $temp -and [IO.Path]::GetFileName($root) -match '^ab-fetch-test-[0-9a-f]{32}$' -and [IO.Directory]::Exists($root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
