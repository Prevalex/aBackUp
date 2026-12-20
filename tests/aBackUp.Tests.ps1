#requires -Version 5.1
# Сквозные проверки без Pester. Все операции записи, включая /MIR, ограничены
# новым каталогом в TEMP. Подменяем только окружение текущего процесса.
$ErrorActionPreference = 'Stop'
$backupScript = Join-Path $PSScriptRoot '..\aBackUp.ps1'
$installer = Join-Path $PSScriptRoot '..\Install-aBackUp.ps1'
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $temp ('ab-test-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
$oldLocal = $env:LOCALAPPDATA
$oldMachine = $env:COMPUTERNAME
$oldSource = $env:AB_TEST_SOURCE
$oldUsr = [Environment]::GetEnvironmentVariable('.USR')
$oldLogs = [Environment]::GetEnvironmentVariable('.LOGS')
$utf8 = [Text.UTF8Encoding]::new($true)

function Assert-True([bool]$Condition, [string]$Rule) {
    if (-not $Condition) { throw "FAIL: $Rule" }
    Write-Host "OK: $Rule" -ForegroundColor Green
}

function Write-Fixture([string]$Path, [string]$Content) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path, $Content, $utf8)
}

function Get-TestState {
    # При обходе родителя NTFS может вернуть старую дату подкаталога.
    # Читаем актуальные метки непосредственно у каждого объекта.
    Get-ChildItem -LiteralPath $root -Recurse -Force | ForEach-Object {
        $_.Refresh()
        $_ | Select-Object FullName, LastWriteTimeUtc
    }
}

try {
    $env:LOCALAPPDATA = "$root\profile"
    $env:AB_TEST_SOURCE = "$root\дані = тест !"
    $config = "$root\config"
    $dest = "$root\dest"
    $files = "$dest\aBackUp\Files\$env:COMPUTERNAME\$env:USERNAME"
    $logs = "$root\logs"
    $restore = "$files\aRestore.KEEPER.ps1"
    $common = @{
        Destination = $dest
        ConfigRoot = $config
        LogRoot = $logs
        SkipDiskCheck = $true
        NoElevation = $true
    }
    [void][IO.Directory]::CreateDirectory($dest)
    [Environment]::SetEnvironmentVariable('.USR', $null)
    [Environment]::SetEnvironmentVariable('.LOGS', $null)

    # Имитируем новый ПК. Ни один тест не должен менять PATH реального пользователя.
    $version = & $backupScript -V
    Assert-True ($LASTEXITCODE -eq 0 -and $version -cmatch '^aBackUp \d+\.\d+\.\d+$') 'Ключ -V работает без назначения и профилей'
    $install = "$env:LOCALAPPDATA\Programs\aBackUp"
    & $installer -WhatIf
    Assert-True (!(Test-Path -LiteralPath $install)) 'Предпросмотр установки не создаёт папок'
    & $installer -AddToPath:$false
    $installedVersion = & "$install\aBackUp.cmd" -version
    Assert-True ($LASTEXITCODE -eq 0 -and $installedVersion -ceq $version -and
        [IO.File]::Exists("$install\aBackUp.LICENSE.txt") -and ![IO.File]::Exists("$install\aBackUp.Task.ps1")) 'После установки CMD и PS1 показывают одну версию без заданий MISLAND'
    $customDir = "$root\мой каталог"
    Write-Fixture "$customDir\aBackUp.cmd" 'custom'
    Write-Fixture "$customDir\Work.MyF" 'Work=C:\Work'
    $conflict = $false
    try { & $installer -InstallDir $customDir } catch { $conflict = $_.Exception.Message -like '*-Force*' }
    Assert-True ($conflict -and ![IO.File]::Exists("$customDir\aBackUp.ps1") -and
        [IO.File]::ReadAllText("$customDir\aBackUp.cmd") -eq 'custom') 'Конфликт останавливает установку до записи'
    & $installer -InstallDir $customDir -Force
    $installedAt = [IO.File]::GetLastWriteTimeUtc("$customDir\aBackUp.cmd")
    & $installer -InstallDir $customDir
    $updatedVersion = & "$customDir\aBackUp.cmd" -V
    Assert-True ($LASTEXITCODE -eq 0 -and $updatedVersion -ceq $version -and
        [IO.File]::GetLastWriteTimeUtc("$customDir\aBackUp.cmd") -eq $installedAt -and
        [IO.File]::ReadAllText("$customDir\Work.MyF") -eq 'Work=C:\Work') 'Обновление и повторная установка сохраняют личный профиль'

    Write-Fixture "$config\Any.Any.MyF" @"
# Отключаем все реальные системные папки
Personal=_
My Music=_
My Pictures=_
My Video=_
Desktop=_
Favorites=_
Start Menu=_
Work=$root\missing
"@
    Write-Fixture "$config\$env:COMPUTERNAME.Any.MyF" "Work=$root\also-missing`r`nPC=$root\pc"
    Write-Fixture "$config\$env:COMPUTERNAME.$env:USERNAME.MyF" "Work=$root\work"
    Write-Fixture "$config\KEEPER.MyF" 'Копия="%AB_TEST_SOURCE%"'
    Write-Fixture "$root\work\one.txt" 'one'
    Write-Fixture "$root\pc\two.txt" 'two'
    Write-Fixture "$env:AB_TEST_SOURCE\three.txt" 'three'
    Write-Fixture "$env:AB_TEST_SOURCE\desktop.ini" 'skip'
    Write-Fixture "$env:AB_TEST_SOURCE\__pycache__\cached" 'skip'
    foreach ($path in 'Google\Chrome','Microsoft\Edge') {
        Write-Fixture "$env:LOCALAPPDATA\$path\User Data\Default\Bookmarks" 'bookmarks'
        Write-Fixture "$env:LOCALAPPDATA\$path\User Data\Default\History" 'history'
    }

    & $backupScript $dest /F "$config\KEEPER.MyF" /NA /NC /D /S- /H- -LogRoot $logs
    Assert-True ($LASTEXITCODE -eq 0 -and !(Test-Path "$dest\aBackUp") -and !(Test-Path $logs)) 'Старый /D ничего не создаёт'
    $preview = & $backupScript @common -IncludeDefault -Profile KEEPER -WhatIf 6>&1 | Out-String
    $commands = @($preview -split '\r?\n' | Where-Object { $_ -match '^(Robocopy|Copy) "' })
    $outside = @($commands | Where-Object { $_.Split('"')[1] -notlike "$root\*" })
    Assert-True ($LASTEXITCODE -eq 0 -and ($commands -match '^Robocopy ').Count -eq 3 -and
        ($commands -match '^Copy ').Count -eq 4 -and !$outside.Count) 'В плане только тестовые пути, приоритеты .MyF и исключения соблюдены'

    # Ошибка первого профиля не должна исчезнуть после успеха второго.
    $lock = [IO.File]::Open("$root\work\one.txt", 'Open', 'Read', 'None')
    try {
        & $backupScript @common -IncludeDefault -Profile KEEPER
        Assert-True ($LASTEXITCODE -eq 1 -and [IO.File]::Exists("$files\Копия\three.txt") -and
            [IO.File]::ReadAllText("$files\aBackUp.Default.RC.log") -match '\[ERROR\] Work \| RC=(8|9|1[0-9])') 'Занятый файл даёт общий код 1, второй профиль выполнен'
    } finally { $lock.Dispose() }
    & "$files\aRestore.Default.ps1" -From $files -Name Work -To "$root\incomplete" -Apply
    Assert-True ($LASTEXITCODE -ne 0 -and !(Test-Path "$root\incomplete")) 'Неполная копия исключена из восстановления'

    & $backupScript @common
    Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::Exists("$files\Work\one.txt") -and
        [IO.File]::Exists("$files\PC\two.txt") -and [IO.File]::Exists("$files\Browsers\Edge_History") -and
        [IO.File]::Exists($restore)) 'Успешные коды Robocopy, браузеры и независимые итоги Default и KEEPER'
    Assert-True (!(Test-Path "$files\Копия\desktop.ini") -and !(Test-Path "$files\Копия\__pycache__")) 'Технические файлы исключены'
    $copies = @(Get-ChildItem -LiteralPath $root -Recurse -Filter 'aRestore.KEEPER.ps1' -File)
    Assert-True ($copies.Count -eq 3 -and @($copies | Get-FileHash | Select-Object -ExpandProperty Hash -Unique).Count -eq 1) 'Все три экземпляра восстановления полностью совпадают'
    Write-Fixture "$files\2026-12-17_11-12-13.OLD.cmd" 'old'
    $before = @(Get-TestState)
    & $backupScript @common -IncludeDefault -Profile KEEPER -WhatIf
    $after = @(Get-TestState)
    Assert-True ($LASTEXITCODE -eq 0 -and !(Compare-Object $before $after -Property FullName,LastWriteTimeUtc)) 'Предпросмотр сохраняет существующие файлы, журналы и время их изменения'

    $new = "$root\new path"
    $env:COMPUTERNAME = 'AB-OTHER-PC'
    & $restore -Name Копия -To $new -Apply
    Assert-True ($LASTEXITCODE -eq 2 -and !(Test-Path $new)) 'Нельзя взять источник по прежней букве без -From'
    & $restore -Name Копия -From $files -Apply
    Assert-True ($LASTEXITCODE -eq 2) 'Запись требует явного назначения'
    & $restore -From $files -All -OriginalPaths -Apply
    Assert-True ($LASTEXITCODE -eq 2) 'На другом ПК старые пути не разрешены'
    & $restore -From $files -All -DriveMap @{'?:'='C:'} -Apply
    Assert-True ($LASTEXITCODE -eq 2) 'Для каждой старой буквы требуется явная замена'
    & $restore -From $files -Name Копия -To $new
    Assert-True ($LASTEXITCODE -eq 0 -and !(Test-Path $new)) 'Предпросмотр восстановления ничего не создаёт'
    Write-Fixture "$new\extra.txt" 'keep'
    & $restore -From $files -Name Копия -To $new -Apply
    Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText("$new\three.txt") -eq 'three' -and
        [IO.File]::Exists("$new\extra.txt")) 'Восстановление по новому пути сохраняет лишние файлы'
    & $restore -From $files -Name Копия -To $new -Mirror -Apply
    Assert-True ($LASTEXITCODE -eq 0 -and !(Test-Path "$new\extra.txt")) 'Явный -Mirror удаляет лишние файлы'
    $map = @{}
    $map[$root.Substring(0, 2)] = "$root\new-disk"
    & "$files\aRestore.Default.ps1" -From $files -Name Work,Edge_History -DriveMap $map -Apply
    $moved = "$root\new-disk" + $root.Substring(2)
    Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::Exists("$moved\work\one.txt") -and
        [IO.File]::Exists("$moved\profile\Microsoft\Edge\User Data\Default\History")) 'Смена корня для группы папок и файлов'
    $env:COMPUTERNAME = $oldMachine

    Write-Fixture "$config\conflict.MyF" "Work=$root\pc"
    & $backupScript @common -IncludeDefault -Profile conflict
    Assert-True ($LASTEXITCODE -eq 2 -and [IO.File]::Exists("$files\Work\one.txt")) 'Два зеркала с одним именем отклонены до записи'
    Write-Fixture "$config\unsafe.MyF" "Loop=$dest"
    & $backupScript @common -Profile unsafe
    Assert-True ($LASTEXITCODE -eq 2) 'Нельзя зеркалировать папку в саму себя'
    Write-Fixture "$config\invalid.MyF" "..\bad=$root\work"
    & $backupScript @common -Profile invalid
    Assert-True ($LASTEXITCODE -eq 2) 'Имя в профиле не может вывести /MIR за пределы каталога копий'
} finally {
    $env:LOCALAPPDATA = $oldLocal
    $env:COMPUTERNAME = $oldMachine
    $env:AB_TEST_SOURCE = $oldSource
    [Environment]::SetEnvironmentVariable('.USR', $oldUsr)
    [Environment]::SetEnvironmentVariable('.LOGS', $oldLogs)
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $temp -and
        [IO.Path]::GetFileName($root) -match '^ab-test-[0-9a-f]{12}$' -and [IO.Directory]::Exists($root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
exit 0
