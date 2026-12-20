# Короткая команда выполняется в сеансе пользователя. Оставляем переменные
# внутри блока, а выбор релиза и проверку ZIP поручаем тому же загрузчику.
& {
    $url = 'https://raw.githubusercontent.com/Prevalex/aBackUp/4813789243d44494c41ae69d95d85022a619abd4/install.ps1'
    $loader = Invoke-RestMethod -Uri $url -UseBasicParsing -ErrorAction Stop
    & ([scriptblock]::Create($loader)) -AddToPath
}
