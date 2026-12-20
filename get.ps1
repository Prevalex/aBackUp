# Короткая команда выполняется в сеансе пользователя. Оставляем переменные
# внутри блока, а выбор релиза и проверку ZIP поручаем тому же загрузчику.
& {
    $url = 'https://raw.githubusercontent.com/Prevalex/aBackUp/ff2e9a31438d4a5942ef8bf9a1fb6926e54c1bd5/install.ps1'
    $loader = Invoke-RestMethod -Uri $url -UseBasicParsing -ErrorAction Stop
    & ([scriptblock]::Create($loader)) -Update
}
