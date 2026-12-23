param(
    [switch]$NoLaunch,
    [switch]$VerifyHashes,
    [switch]$SkipGpuCheck,
    [string]$BaseUrl = 'http://127.0.0.1:8797',
    [int]$StartTimeoutSec = 90
)
$ErrorActionPreference = 'Stop'
$script:ExitCode = 0
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'
$exe = Join-Path $app 'Speech-Studio.exe'
$outputDir = Join-Path $root 'output'
$logsDir = Join-Path $root 'logs'
New-Item -ItemType Directory -Force -Path $outputDir, $logsDir | Out-Null
$logPath = Join-Path $logsDir ("check-stack-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$transcriptOn = $false

function Invoke-JsonRequest {
    param(
        [string]$Method,
        [string]$Url,
        $Body = $null,
        [int]$TimeoutSec = 30
    )
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = $Method
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    $req.Accept = 'application/json'
    $req.Proxy = $null
    if ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Depth 20 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $req.ContentType = 'application/json; charset=utf-8'
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Close() }
    }
    $resp = $null
    try {
        $resp = $req.GetResponse()
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) { $resp = $_.Exception.Response }
        else { throw ("HTTP {0} {1}: {2}" -f $Method, $Url, $_.Exception.Message) }
    }
    try {
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        try { $text = $reader.ReadToEnd() } finally { $reader.Close() }
        $status = [int]$resp.StatusCode
    } finally {
        $resp.Close()
    }
    if ($status -lt 200 -or $status -ge 300) { throw ("HTTP {0} {1} {2}: {3}" -f $status, $Method, $Url, $text) }
    if ($text.Trim().Length -eq 0) { return $null }
    return ($text | ConvertFrom-Json)
}

function Invoke-StudioTool {
    param(
        [string]$Name,
        [hashtable]$ToolArgs,
        [int]$TimeoutSec = 90
    )
    $body = @{
        jsonrpc = '2.0'
        id = 1
        method = 'tools/call'
        params = @{ name = $Name; arguments = $ToolArgs }
    }
    $r = Invoke-JsonRequest -Method Post -Url ($BaseUrl + '/mcp') -Body $body -TimeoutSec $TimeoutSec
    if ($r.error) { throw ("MCP {0}: {1}" -f $Name, $r.error.message) }
    if (-not $r.result) { throw ("MCP {0}: пустой ответ" -f $Name) }
    if ($r.result.isError) {
        $detail = 'неизвестная ошибка'
        if ($r.result.content -and $r.result.content.Count -gt 0) { $detail = [string]$r.result.content[0].text }
        throw ("MCP {0}: {1}" -f $Name, $detail)
    }
    if ($null -ne $r.result.structuredContent) { return $r.result.structuredContent }
    if ($r.result.content -and $r.result.content.Count -gt 0) {
        $text = [string]$r.result.content[0].text
        try { return ($text | ConvertFrom-Json) } catch { return $text }
    }
    return $null
}

function Test-Mp3File {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -lt 5000) { return $false }
    $ffprobe = Join-Path $root 'app\tools\ffmpeg\ffprobe.exe'
    $ffmpeg = Join-Path $root 'app\tools\ffmpeg\ffmpeg.exe'
    if (-not (Test-Path -LiteralPath $ffprobe -PathType Leaf)) { throw ("Для проверки MP3 не найден {0}." -f $ffprobe) }
    if (-not (Test-Path -LiteralPath $ffmpeg -PathType Leaf)) { throw ("Для проверки MP3 не найден {0}." -f $ffmpeg) }
    $oldEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $codecLines = @(& $ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of default=noprint_wrappers=1:nokey=1 $Path 2>$null)
        $probeExit = $LASTEXITCODE
        if ($probeExit -ne 0) { return $false }
        $codecs = @($codecLines | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        if (-not ($codecs -contains 'mp3')) { return $false }
        & $ffmpeg -v error -i $Path -f null - 2>$null
        $decodeExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldEap }
    return ($decodeExit -eq 0)
}

try {
    Start-Transcript -Path $logPath -Force | Out-Null
    $transcriptOn = $true
    Write-Host '=== Проверка переносимой студии Voice Studio RU ==='
    Write-Host ("Время: {0}" -f (Get-Date))
    Write-Host ("Папка сборки: {0}" -f $root)
    Write-Host ("ОС: {0}; 64-бит: {1}" -f [Environment]::OSVersion.VersionString, [Environment]::Is64BitOperatingSystem)
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Нужна 64-битная Windows x64.' }

    Write-Host ''
    Write-Host '[1/5] Файлы сборки'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw ("Не найден {0}" -f $exe) }
    $manifestPath = Join-Path $root 'manifest\files.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw ("Не найден манифест целостности {0}" -f $manifestPath) }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $bad = @()
    $checked = 0
    foreach ($f in $manifest.files) {
        $p = Join-Path $app ($f.path -replace '/', '\')
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $bad += [string]$f.path; continue }
        if ((Get-Item -LiteralPath $p).Length -ne [int64]$f.size) { $bad += ([string]$f.path + ' (размер)'); continue }
        $checked++
    }
    if ($bad.Count -gt 0) {
        throw ("Повреждены или отсутствуют файлы ({0}): {1}" -f $bad.Count, (($bad | Select-Object -First 8) -join '; '))
    }
    Write-Host ("[OK] Проверено по размеру файлов: {0}. Модели Qwen3-TTS, рантайм и ffmpeg на месте." -f $checked)
    if ($VerifyHashes) {
        Write-Host '[..] Полная сверка SHA-256 (может занять несколько минут)...'
        $hashBad = @()
        foreach ($f in $manifest.files) {
            $p = Join-Path $app ($f.path -replace '/', '\')
            $actual = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actual -ne ([string]$f.sha256).ToLowerInvariant()) { $hashBad += [string]$f.path }
        }
        if ($hashBad.Count -gt 0) { throw ("Не совпала SHA-256 ({0}): {1}" -f $hashBad.Count, (($hashBad | Select-Object -First 8) -join '; ')) }
        Write-Host ("[OK] SHA-256 совпала для всех {0} файлов." -f $manifest.files.Count)
    } else {
        Write-Host '[i] Быстрая проверка: размеры. Для полной сверки запустите: powershell -ExecutionPolicy Bypass -File scripts\check-stack.ps1 -VerifyHashes -NoLaunch'
    }

    Write-Host ''
    Write-Host '[2/5] Видеокарта и драйвер'
    if ($SkipGpuCheck) {
        Write-Host '[SKIP] Проверка NVIDIA пропущена (режим отладки).' -ForegroundColor Yellow
    } else {
        $smi = Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
        if (-not $smi) {
            $cudaDll = Join-Path $env:SystemRoot 'System32\nvcuda.dll'
            $hint = ''
            if (Test-Path -LiteralPath $cudaDll) { $hint = ' Файл nvcuda.dll есть, но nvidia-smi не найден — проверьте установку драйвера.' }
            throw ("nvidia-smi.exe не найден. Нужен NVIDIA RTX 5050 с драйвером 580 или новее.{0}" -f $hint)
        }
        $lines = @(& $smi.Source --query-gpu=name,memory.total,driver_version --format=csv,noheader,nounits 2>$null)
        if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) { throw 'nvidia-smi не увидел NVIDIA GPU. Установите/обновите драйвер NVIDIA 580+.' }
        $parts = @($lines[0] -split ',' | ForEach-Object { $_.Trim() })
        if ($parts.Count -lt 3) { throw ("Неожиданный ответ nvidia-smi: {0}" -f $lines[0]) }
        $gpuName = $parts[0]
        $vram = 0
        [void][int]::TryParse(($parts[1] -replace '[^0-9]', ''), [ref]$vram)
        $drv = $parts[2]
        Write-Host ("[i] GPU: {0}; VRAM: {1} ГБ; драйвер: {2}" -f $gpuName, [math]::Round($vram / 1024.0, 1), $drv)
        if ($gpuName -notmatch 'NVIDIA') { throw ("nvidia-smi вернул неожиданное имя GPU: {0}" -f $gpuName) }
        $drvVer = $null
        [void][version]::TryParse(($drv -replace '[^0-9.].*$', ''), [ref]$drvVer)
        if ($null -eq $drvVer -or $drvVer -lt [version]'580.0') {
            throw ("Драйвер NVIDIA {0} слишком старый. Нужен 580 или новее (сборка CUDA 13)." -f $drv)
        }
        if ($gpuName -notmatch '5050') { Write-Host ("[WARN] Ожидалась RTX 5050, обнаружено: {0}. Продолжаем, если видеопамяти достаточно." -f $gpuName) -ForegroundColor Yellow }
        if ($vram -gt 0 -and $vram -lt 7000) { Write-Host ("[WARN] VRAM меньше 7 ГБ ({0} МБ): Qwen3-TTS 1.7B может не поместиться." -f $vram) -ForegroundColor Yellow }
        Write-Host '[OK] NVIDIA GPU и драйвер подходят для CUDA 13.'
    }

    Write-Host ''
    Write-Host '[3/5] Запуск студии и локальный сервис'
    if (-not $NoLaunch) {
        $running = @(Get-Process -Name 'Speech-Studio' -ErrorAction SilentlyContinue)
        if ($running.Count -eq 0) {
            Start-Process -FilePath $exe -WorkingDirectory $app | Out-Null
            Write-Host '[..] Speech Studio запускается...'
        } else {
            Write-Host ("[i] Speech Studio уже запущена (PID {0})." -f $running[0].Id)
        }
    } else {
        Write-Host '[i] Запуск студии пропущен (-NoLaunch).'
    }
    $deadline = (Get-Date).AddSeconds($StartTimeoutSec)
    $healthy = $false
    while ((Get-Date) -lt $deadline) {
        try {
            [void](Invoke-JsonRequest -Method Get -Url ($BaseUrl + '/health') -TimeoutSec 2)
            $healthy = $true
            break
        } catch { }
        Start-Sleep -Milliseconds 800
    }
    if (-not $healthy) {
        $appLog = Join-Path $app 'logs\speech-studio.log'
        $detail = ''
        if (Test-Path -LiteralPath $appLog) {
            $tail = @(Get-Content -LiteralPath $appLog -Tail 4 -ErrorAction SilentlyContinue)
            if ($tail.Count -gt 0) { $detail = ' Последние строки лога: ' + ($tail -join ' | ') }
        }
        throw ("Локальный сервис не ответил на {0}/health за {1} с. Лог: {2}.{3}" -f $BaseUrl, $StartTimeoutSec, $appLog, $detail)
    }
    Write-Host '[OK] Локальный сервис Speech Studio отвечает.'

    $setup = Invoke-JsonRequest -Method Get -Url ($BaseUrl + '/setup/status') -TimeoutSec 30
    $missing = @($setup.components | Where-Object { $_.requirement -eq 'required' -and $_.delivery -ne 'external' -and -not $_.installed } | ForEach-Object { [string]$_.id })
    if (-not $setup.ready -or $missing.Count -gt 0) {
        throw ("Студия не готова к работе. Не хватает обязательных компонентов: {0}. Если открыто окно «Первый запуск» — закройте его и пришлите этот лог." -f (($missing | Select-Object -Unique) -join ', '))
    }
    if (-not $SkipGpuCheck -and (-not $setup.gpu -or -not $setup.gpu.cuda13Ok)) {
        $reason = ''
        if ($setup.gpu -and $setup.gpu.reason) { $reason = [string]$setup.gpu.reason }
        throw ("Speech Studio не считает видеокарту/драйвер подходящими для CUDA 13 (gpu.cuda13Ok=false, причина: {0}). Нужен драйвер NVIDIA 580+." -f $reason)
    }
    Write-Host ("[OK] Готовность студии: ready=true; GPU: {0}; драйвер: {1}." -f $setup.gpu.name, $setup.gpu.driverVersion)
    Write-Host '[i] Если поверх открылось окно «Первый запуск» с кнопкой «Продолжить» — нажмите её один раз; данные уже на месте.'

    Write-Host ''
    Write-Host '[4/5] Тестовый синтез через Qwen3-TTS (MCP)'
    $checkText = 'Проверка синтеза речи. Голосовой стек готов к озвучке книг.'
    $done = $null
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        $res = Invoke-StudioTool -Name 'speak_text' -ToolArgs @{
            text = $checkText
            engine = 'qwen3-tts'
            voice = 'serena'
            lang = 'ru'
            format = 'mp3'
            seconds = 40
        } -TimeoutSec 75
        if ($res.done -eq $true) { $done = $res; break }
        Write-Host ("[..] Qwen3-TTS ещё работает (попытка {0}/5)..." -f $attempt)
        Start-Sleep -Seconds 2
    }
    if ($null -eq $done) { throw 'Qwen3-TTS не завершил тестовый синтез за отведённое время.' }
    $made = [string]$done.file
    if (-not ($made -and (Test-Path -LiteralPath $made -PathType Leaf))) { throw ("Студия сообщила об успехе, но файл не найден: {0}" -f $made) }
    $dest = Join-Path $outputDir 'Проверка-Qwen.mp3'
    Copy-Item -LiteralPath $made -Destination $dest -Force
    $size = (Get-Item -LiteralPath $dest).Length
    if (-not (Test-Mp3File -Path $dest)) {
        $head = ''
        try { $bytes = [System.IO.File]::ReadAllBytes($dest); if ($bytes.Length -gt 0) { $n = [Math]::Min(4, $bytes.Length); $head = (($bytes[0..($n-1)] | ForEach-Object { $_.ToString('X2') }) -join ' ') } } catch { }
        throw ("Файл {0} не похож на MP3 (размер {1} байт, начало: {2}). Синтез или копирование повредили файл." -f $dest, $size, $head)
    }
    $duration = ''
    if ($null -ne $done.duration) { $duration = [string]$done.duration }
    Write-Host ("[OK] Qwen3-TTS синтезировал звук. Файл: {0} ({1} КБ, длительность: {2} с)." -f $dest, [math]::Round($size / 1KB, 1), $duration)

    Write-Host ''
    Write-Host '[5/5] Итог'
    Write-Host '[PASS] Стек готов к работе на этом ПК.' -ForegroundColor Green
    Write-Host ("Лог проверки: {0}" -f $logPath)
} catch {
    Write-Host ''
    Write-Host ("[FAIL] {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ("Лог проверки: {0}" -f $logPath)
    $script:ExitCode = 1
} finally {
    if ($transcriptOn) { try { Stop-Transcript | Out-Null } catch { } }
}
exit $script:ExitCode
