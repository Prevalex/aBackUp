#requires -Version 5.1
# Ответы GitHub заменены локальными данными. Установщик из тестового ZIP
# копирует файлы только в TEMP и не пишет PATH в реестр.
$ErrorActionPreference = 'Stop'
$file = Join-Path $PSScriptRoot '..\install.ps1'
$source = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($file))
$loader = [scriptblock]::Create($source)
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $temp ('ab-fetch-test-' + [guid]::NewGuid().ToString('N'))
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$oldLocal = $env:LOCALAPPDATA
$oldPath = $env:Path
$fixture = "$root\fixture.zip"
$asset = @{ name = 'aBackUp-2.10.3-windows.zip'; digest = '' }
$reply = @{ tag_name = 'v2.10.3'; draft = $false; prerelease = $false; assets = @($asset) }
$previous = @{ tag_name = 'v2.9.0'; assets = @(@{ name = 'aBackUp-2.9.0-windows.zip' }) }

function Invoke-RestMethod([string]$Uri, [switch]$UseBasicParsing) {
    if ($Uri -cmatch '^https://raw\.githubusercontent\.com/Prevalex/aBackUp/[0-9a-f]{40}/install\.ps1$') {
        return $source
    }
    if ($Uri -ceq 'https://api.github.com/repos/Prevalex/aBackUp/releases/tags/v2.9.0') { return $previous }
    if ($Uri -cne 'https://api.github.com/repos/Prevalex/aBackUp/releases/latest') { throw "Unexpected API: $Uri" }
    return $reply
}

function Invoke-WebRequest([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing) {
    if ($Uri -ceq 'https://github.com/Prevalex/aBackUp/releases/download/v2.9.0/aBackUp-2.9.0-windows.zip') {
        [IO.File]::Copy("$root\old.zip", $OutFile)
        return
    }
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
    $env:LOCALAPPDATA = "$root\Local"
    $env:Path = "$env:SystemRoot\System32;$PSHOME"
    $stub = @'
param($InstallDir, [switch]$AddToPath, [switch]$Force)
& "$PSScriptRoot\local.ps1" -InstallDir $InstallDir -Force:$Force
"$InstallDir|$AddToPath|$Force"
'@
    $package = "$root\package"
    [void][IO.Directory]::CreateDirectory($package)
    Copy-Item -LiteralPath "$PSScriptRoot\..\Install-aBackUp.ps1" -Destination "$package\local.ps1"
    [IO.File]::WriteAllText("$package\Install-aBackUp.ps1", $stub)
    [IO.File]::WriteAllText("$package\aBackUp.ps1", "'aBackUp 2.9.0'")
    [IO.File]::WriteAllText("$package\aBackUp.cmd", 'old')
    [IO.File]::WriteAllText("$package\LICENSE", 'license')
    Compress-Archive -Path "$package\*" -DestinationPath "$root\old.zip"
    $previous.assets[0].digest = 'sha256:' + (Get-FileHash -LiteralPath "$root\old.zip").Hash
    $custom = "$root\custom folder"
    & "$package\local.ps1" -InstallDir $custom
    [IO.File]::WriteAllText("$custom\Work.MyF", 'personal')
    [IO.File]::WriteAllText("$package\aBackUp.ps1", "'aBackUp 2.10.3'")
    [IO.File]::WriteAllText("$package\aBackUp.cmd", 'new')
    Compress-Archive -Path "$package\*" -DestinationPath $fixture
    $asset.digest = 'sha256:' + (Get-FileHash -LiteralPath $fixture).Hash.ToLowerInvariant()
    $result = & $loader -InstallDir "$root\app" -AddToPath -Force
    if ($result -cne "$root\app|True|True") { throw 'Incorrect installer parameters' }
    Write-Host 'OK: Версия, имя ZIP, контрольная сумма и параметры установщика'

    # Короткая команда добавляет программу в PATH без принудительной замены.
    $entry = Join-Path $PSScriptRoot '..\get.ps1'
    $quick = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($entry))
    $result = $quick | Invoke-Expression
    if ($result -cne "$env:LOCALAPPDATA\Programs\aBackUp|True|False") { throw 'Incorrect quick install defaults' }
    Write-Host 'OK: Короткая команда передаёт -AddToPath без -Force'

    $env:Path = "$custom;$env:Path"
    [IO.File]::WriteAllText("$custom\aBackUp.cmd", 'edited')
    $blocked = $false
    try { $quick | Invoke-Expression } catch { $blocked = $_.Exception.Message -like 'Missing or modified file*' }
    if (!$blocked -or [IO.File]::ReadAllText("$custom\aBackUp.ps1") -ne "'aBackUp 2.9.0'") { throw 'Local changes lost' }
    [IO.File]::WriteAllText("$custom\aBackUp.cmd", 'old')
    $result = $quick | Invoke-Expression
    if ($result -cne "$custom|True|True" -or [IO.File]::ReadAllText("$custom\aBackUp.cmd") -ne 'new' -or
        [IO.File]::ReadAllText("$custom\Work.MyF") -ne 'personal') { throw 'Failed to upgrade custom installation' }
    $result = $quick | Invoke-Expression
    if ($result -cne "$custom|True|False") { throw 'Unexpected forced reinstall' }
    Write-Host 'OK: Изменения защищены, обновление в выбранной папке сохраняет .MyF'

    $split = "$root\CMD"
    [void][IO.Directory]::CreateDirectory("$split\PS1")
    $wrapper = 'set "script=%~dp0PS1\aBackUp.ps1"'
    [IO.File]::WriteAllText("$split\aBackUp.cmd", $wrapper)
    [IO.File]::WriteAllText("$split\PS1\aBackUp.ps1", "'aBackUp 2.9.0'")
    $env:Path = "$split;$env:Path"
    $quick | Invoke-Expression
    if ([IO.File]::ReadAllText("$split\PS1\aBackUp.ps1") -ne "'aBackUp 2.10.3'" -or
        [IO.File]::ReadAllText("$split\aBackUp.cmd") -ne $wrapper -or [IO.File]::Exists("$split\PS1\aBackUp.cmd")) {
        throw 'Unexpected files in the split installation'
    }
    Write-Host 'OK: В раздельной установке заменён только PS1'
    [IO.File]::WriteAllText("$split\PS1\aBackUp.ps1", "'aBackUp 3.0.0'")
    $blocked = $false
    try { $quick | Invoke-Expression } catch { $blocked = $_.Exception.Message -like '*is newer*' }
    if (!$blocked) { throw 'Downgrade allowed' }
    $result = & $loader -Update -InstallDir "$root\chosen" -AddToPath
    if ($result -cne "$root\chosen|True|False") { throw 'Explicit -InstallDir ignored' }
    Write-Host 'OK: Понижение версии заблокировано, явный -InstallDir важнее PATH'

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
    $env:LOCALAPPDATA = $oldLocal
    $env:Path = $oldPath
    if ([IO.Path]::GetDirectoryName($root) -eq $temp -and [IO.Path]::GetFileName($root) -match '^ab-fetch-test-[0-9a-f]{32}$' -and [IO.Directory]::Exists($root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
