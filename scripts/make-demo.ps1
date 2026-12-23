param(
    [string]$BaseUrl = 'http://127.0.0.1:8797',
    [int]$TimeoutSec = 240
)
$ErrorActionPreference = 'Stop'
$script:ExitCode = 0
$root = Split-Path -Parent $PSScriptRoot
$outputDir = Join-Path $root 'output'
$logsDir = Join-Path $root 'logs'
New-Item -ItemType Directory -Force -Path $outputDir, $logsDir | Out-Null
$logPath = Join-Path $logsDir ("make-demo-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$transcriptOn = $false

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

function Invoke-JsonRequest {
    param([string]$Method, [string]$Url, $Body = $null, [int]$TimeoutSec = 30)
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = $Method
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    $req.Accept = 'application/json'
    $req.Proxy = $null
    if ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Depth 30 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $req.ContentType = 'application/json; charset=utf-8'
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Close() }
    }
    $resp = $null
    try { $resp = $req.GetResponse() }
    catch [System.Net.WebException] {
        if ($_.Exception.Response) { $resp = $_.Exception.Response }
        else { throw ("HTTP {0} {1}: {2}" -f $Method, $Url, $_.Exception.Message) }
    }
    try {
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        try { $text = $reader.ReadToEnd() } finally { $reader.Close() }
        $status = [int]$resp.StatusCode
    } finally { $resp.Close() }
    if ($status -lt 200 -or $status -ge 300) { throw ("HTTP {0} {1} {2}: {3}" -f $status, $Method, $Url, $text) }
    if ($text.Trim().Length -eq 0) { return $null }
    return ($text | ConvertFrom-Json)
}

function Get-JobId {
    param($Response)
    if ($null -eq $Response) { return $null }
    foreach ($name in @('job_id', 'id')) {
        $prop = $Response.PSObject.Properties[$name]
        if ($null -ne $prop -and $null -ne $prop.Value -and ([string]$prop.Value).Trim().Length -gt 0) { return [string]$prop.Value }
    }
    return $null
}

function Wait-StudioJob {
    param([string]$JobId, [string]$Title, [int]$MaxSec = 240)
    $deadline = (Get-Date).AddSeconds($MaxSec)
    while ($true) {
        $state = Invoke-JsonRequest -Method Get -Url ("{0}/jobs/{1}?wait=15" -f $BaseUrl, $JobId) -TimeoutSec 30
        $status = [string]$state.status
        if ($status -eq 'done') { return $state }
        if (@('error', 'failed', 'cancelled', 'abandoned', 'interrupted') -contains $status) {
            $detail = ''
            if ($null -ne $state.error) {
                if ($state.error -is [string]) { $detail = $state.error }
                else {
                    $p = $state.error.PSObject.Properties['text']
                    if ($null -ne $p -and $p.Value) { $detail = [string]$p.Value } else { $detail = ($state.error | ConvertTo-Json -Compress -Depth 8) }
                }
            }
            if (-not $detail) { $detail = ($state | ConvertTo-Json -Compress -Depth 8) }
            throw ("{0}: задача {1} завершилась со статусом {2}: {3}" -f $Title, $JobId, $status, $detail)
        }
        $stage = [string]$state.stage
        $msg = [string]$state.msg
        $pct = $state.pct
        Write-Host ("[..] {0}: {1} {2} {3}%" -f $Title, $status, $msg, $pct)
        if ((Get-Date) -ge $deadline) { throw ("{0}: задача {1} не завершилась за {2} с (статус {3})." -f $Title, $JobId, $MaxSec, $status) }
    }
}

try {
    Start-Transcript -Path $logPath -Force | Out-Null
    $transcriptOn = $true
    Write-Host '=== Демо-сцена «Ворона и Лисица» (И. А. Крылов, общественное достояние) ==='
    Write-Host ("Время: {0}" -f (Get-Date))
    try {
        [void](Invoke-JsonRequest -Method Get -Url ($BaseUrl + '/health') -TimeoutSec 4)
    } catch {
        throw ("Speech Studio не отвечает на {0}. Сначала запустите «02-Проверить-стек.bat»; после PASS окно студии можно оставить открытым." -f $BaseUrl)
    }

    $names = @('Рассказчик','Рассказчик','Рассказчик','Рассказчик','Лисица','Лисица','Рассказчик','Ворона','Рассказчик')
    $lines = @(
        'Уж сколько раз твердили миру, что лесть гнусна, вредна; но только всё не впрок, и в сердце льстец всегда отыщет уголок.',
        'Вороне где-то бог послал кусочек сыру; на ель Ворона взгромоздясь, позавтракать было совсем уж собралась, да позадумалась, а сыр во рту держала.',
        'На ту беду Лиса близехонько бежала; вдруг сырный дух Лису остановил: Лисица видит сыр, Лисицу сыр пленил.',
        'Плутовка к дереву на цыпочках подходит, вертит хвостом, с Вороны глаз не сводит и говорит так сладко, чуть дыша:',
        'Голубушка, как хороша! Ну что за шейка, что за глазки! Рассказывать, так, право, сказки! Какие пёрышки! Какой носок!',
        'И, верно, ангельский быть должен голосок! Спой, светик, не стыдись! Что, ежели, сестрица, при красоте такой и петь ты мастерица, — ведь ты б у нас была царь-птица!',
        'Вещуньина с похвал вскружилась голова, от радости в зобу дыханье спёрло, — и на приветливы Лисицыны слова Ворона каркнула во всё воронье горло:',
        'Кар-р-р! Кар-р-р!',
        'Сыр выпал — и с ним была плутовка такова.'
    )
    $narr = 'Calm, expressive Russian storytelling, warm low timbre, measured theatrical pace.'
    $fox1 = 'Sly, sweet, flattering female voice, soft coaxing tone, playful and cunning.'
    $fox2 = 'Sweet flattering female voice, growing excited and persuasive, playful and cunning.'
    $crow = 'Loud hoarse crow caw, boastful and excited, like a real crow.'
    $dirs = @($narr, $narr, $narr, $narr, $fox1, $fox2, $narr, $crow, $narr)
    $pauses = @(800, 700, 700, 500, 350, 500, 700, 500, 300)

    $created = Invoke-JsonRequest -Method Post -Url ($BaseUrl + '/projects') -Body @{
        name = 'Демо — Ворона и Лисица'
        text = ($lines -join [Environment]::NewLine)
        engine = 'qwen3-tts'
        lang = 'ru'
        split = 'lines'
        voice = 'uncle_fu'
    } -TimeoutSec 30
    $projectId = [string]$created.project_id
    if (-not $projectId) { throw 'Студия не вернула project_id при создании демо-проекта.' }
    Write-Host ("[OK] Проект создан: {0}" -f $projectId)

    $project = Invoke-JsonRequest -Method Get -Url ("{0}/projects/{1}" -f $BaseUrl, $projectId) -TimeoutSec 30
    $blocks = @($project.chapters[0].blocks)
    if ($blocks.Count -ne $lines.Count) { throw ("Ожидалось блоков: {0}, студия создала: {1}. Разбиение текста не совпало." -f $lines.Count, $blocks.Count) }
    for ($i = 0; $i -lt $blocks.Count; $i++) {
        $blocks[$i].speaker = $names[$i]
        $blocks[$i].direction = $dirs[$i]
        $blocks[$i].pause_ms = [int64]$pauses[$i]
    }
    $project.cast = [pscustomobject]@{
        'Рассказчик' = 'uncle_fu'
        'Ворона' = 'vivian'
        'Лисица' = 'sohee'
    }
    $updated = Invoke-JsonRequest -Method Put -Url ("{0}/projects/{1}" -f $BaseUrl, $projectId) -Body $project -TimeoutSec 30
    Write-Host '[OK] Роли и подача назначены: Рассказчик — uncle_fu, Ворона — vivian, Лисица — sohee (встроенные голоса Qwen3-TTS).'
    Write-Host '[i] Ударения, паузы и произношение имён можно поправить в окне студии после первого прослушивания.'

    Write-Host '[..] Синтез всех реплик через Qwen3-TTS...'
    $synthResp = Invoke-JsonRequest -Method Post -Url ("{0}/projects/{1}/synth" -f $BaseUrl, $projectId) -Body @{} -TimeoutSec 30
    $jobId = Get-JobId $synthResp
    if ($jobId) { [void](Wait-StudioJob -JobId $jobId -Title 'Синтез' -MaxSec $TimeoutSec) } else { Write-Host '[i] Синтез выполнен синхронно.' }

    $after = Invoke-JsonRequest -Method Get -Url ("{0}/projects/{1}" -f $BaseUrl, $projectId) -TimeoutSec 30
    $statusProp = $after.PSObject.Properties['status']
    if ($null -eq $statusProp -or $null -eq $statusProp.Value) { throw 'Ответ студии не содержит карты project.status.<id>.state. Формат ответа не совпал; экспорт не запускался.' }
    $statusMap = $statusProp.Value
    $missingStatus = New-Object System.Collections.Generic.List[string]
    $statuses = @($after.chapters[0].blocks | ForEach-Object {
        $entry = $statusMap.PSObject.Properties[[string]$_.id]
        if ($null -eq $entry -or $null -eq $entry.Value) { [void]$missingStatus.Add([string]$_.id); return '' }
        $stateProp = $entry.Value.PSObject.Properties['state']
        if ($null -eq $stateProp -or $null -eq $stateProp.Value) { [void]$missingStatus.Add([string]$_.id); return '' }
        [string]$stateProp.Value
    })
    if ($missingStatus.Count -gt 0) { throw ("Ответ студии не содержит состояние в project.status.<id>.state для блоков: {0}. Формат ответа не совпал; экспорт не запускался." -f ($missingStatus -join ', ')) }
    $notReady = @($statuses | Where-Object { $_ -ne 'ready' })
    Write-Host ("[i] Статусы блоков: {0}" -f ($statuses -join ', '))
    if ($notReady.Count -gt 0) { throw ("Не все блоки озвучены: не готово {0} из {1}. Откройте проект в студии и посмотрите ошибки блоков." -f $notReady.Count, $statuses.Count) }

    Write-Host '[..] Экспорт демо в MP3...'
    $exportResp = Invoke-JsonRequest -Method Post -Url ("{0}/projects/{1}/export" -f $BaseUrl, $projectId) -Body @{ format = 'mp3'; kbps = 192 } -TimeoutSec 30
    $exportJob = Get-JobId $exportResp
    if ($exportJob) { [void](Wait-StudioJob -JobId $exportJob -Title 'Экспорт' -MaxSec $TimeoutSec) }

    $exports = Invoke-JsonRequest -Method Get -Url ("{0}/projects/{1}/exports" -f $BaseUrl, $projectId) -TimeoutSec 30
    $dir = [string]$exports.dir
    $candidates = @()
    if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) {
        $candidates = @(Get-ChildItem -LiteralPath $dir -Filter '*.mp3' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    }
    if ($candidates.Count -eq 0) { throw ("Экспорт завершился, но MP3 не найден в папке экспорта: {0}" -f $dir) }
    $dest = Join-Path $outputDir 'Демо-Ворона-и-Лисица.mp3'
    Copy-Item -LiteralPath $candidates[0].FullName -Destination $dest -Force
    $size = (Get-Item -LiteralPath $dest).Length
    if (-not (Test-Mp3File -Path $dest)) { throw ("Экспортированный файл {0} не прошёл проверку ffprobe/ffmpeg как MP3 (размер {1} байт)." -f $dest, $size) }
    Write-Host ("[OK] Демо готово: {0} ({1} МБ); MP3 подтверждён ffprobe/ffmpeg." -f $dest, [math]::Round($size / 1MB, 2))
    Write-Host ("[i] Проект «{0}» ({1}) сохранён в студии — откройте его в режиме Speech, чтобы прослушать и поправить реплики." -f 'Демо — Ворона и Лисица', $projectId)
    Write-Host '[PASS] Демо-озвучка выполнена.'
    Write-Host ("Лог: {0}" -f $logPath)
} catch {
    Write-Host ''
    Write-Host ("[FAIL] {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ("Лог: {0}" -f $logPath)
    $script:ExitCode = 1
} finally {
    if ($transcriptOn) { try { Stop-Transcript | Out-Null } catch { } }
}
exit $script:ExitCode
