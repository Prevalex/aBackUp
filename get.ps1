# Короткая команда выполняется в сеансе пользователя. Оставляем переменные
# внутри блока, а выбор релиза и проверку ZIP поручаем тому же загрузчику.
& {
    $url = 'https://raw.githubusercontent.com/Prevalex/aBackUp/8e01a5b2d947b7feee98719f83bfbc77f2e1964e/install.ps1'
    $loader = Invoke-RestMethod -Uri $url -UseBasicParsing -ErrorAction Stop
    & ([scriptblock]::Create($loader)) -AddToPath -Update
}
