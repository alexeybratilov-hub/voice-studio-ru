param(
    [switch]$WithPins
)
$ErrorActionPreference = 'Stop'
$script:Bundle = Split-Path -Parent $PSScriptRoot
$script:NodeExe = $null
$script:TempDir = Join-Path $env:TEMP ("voice-studio-tests-" + [guid]::NewGuid().ToString('N'))
$script:Pass = 0
$script:Fail = 0
$script:Skip = 0
$script:ActiveMock = $null
$script:CleanArtifacts = $false
$script:OldVoiceTestDir = [Environment]::GetEnvironmentVariable('VOICE_TEST_DIR')
New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null

function Write-Case {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    if ($Ok) { $script:Pass++; Write-Host ("[PASS] {0}" -f $Name) }
    else { $script:Fail++; Write-Host ("[FAIL] {0} — {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Skip-Case {
    param([string]$Name, [string]$Reason = '')
    $script:Skip++; Write-Host ("[SKIP] {0} — {1}" -f $Name, $Reason) -ForegroundColor Yellow
}
function Test-PortOpen {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect('127.0.0.1', 8797, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(250)) { $client.EndConnect($ar); return $true }
        return $false
    } catch { return $false } finally { $client.Close() }
}
function Wait-PortClosed {
    param([int]$TimeoutMs = 6000)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-PortOpen)) { return $true }
        Start-Sleep -Milliseconds 150
    }
    return (-not (Test-PortOpen))
}
function Stop-ActiveMock {
    if ($script:ActiveMock) {
        try {
            if (-not $script:ActiveMock.HasExited) { Stop-Process -Id $script:ActiveMock.Id -Force -ErrorAction SilentlyContinue }
        } catch { }
        $script:ActiveMock = $null
        [void](Wait-PortClosed)
    }
}
function Start-Mock {
    param([string]$ScriptName, [hashtable]$EnvVars = @{})
    if (Test-PortOpen) { throw 'Порт 127.0.0.1:8797 уже занят. Закройте Speech Studio и повторите тесты.' }
    $old = @{}
    foreach ($k in $EnvVars.Keys) {
        $old[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, [string]$EnvVars[$k])
    }
    [Environment]::SetEnvironmentVariable('VOICE_TEST_DIR', $script:TempDir)
    try {
        $scriptPath = Join-Path $PSScriptRoot $ScriptName
        $proc = Start-Process -FilePath $script:NodeExe -ArgumentList ('"' + $scriptPath + '"') -PassThru -WindowStyle Hidden
    } finally {
        foreach ($k in $EnvVars.Keys) { [Environment]::SetEnvironmentVariable($k, $old[$k]) }
    }
    $script:ActiveMock = $proc
    $deadline = (Get-Date).AddSeconds(10)
    $up = $false
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 200
        try {
            $resp = Invoke-WebRequest -Uri 'http://127.0.0.1:8797/health' -UseBasicParsing -TimeoutSec 1
            if ($resp.StatusCode -eq 200) { $up = $true; break }
        } catch { }
    }
    if (-not $up) { throw ("Mock {0} не поднялся на порту 8797." -f $ScriptName) }
}
function Read-TextAuto {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { return [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2) }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { return [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3) }
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}
function Invoke-Captured {
    param([string]$Exe, [string[]]$Arguments, [string]$Tag)
    $log = Join-Path $script:TempDir ($Tag + '.log')
    & $Exe @Arguments *> $log
    $code = $LASTEXITCODE
    return [pscustomobject]@{ Code = $code; Text = (Read-TextAuto $log); Log = $log }
}
function Clear-BundleArtifacts {
    param([switch]$NoThrow)
    $errors = New-Object System.Collections.Generic.List[string]
    $patterns = @('logs\check-stack-*.log', 'logs\make-demo-*.log', 'output\Проверка-Qwen.mp3', 'output\Демо-Ворона-и-Лисица.mp3')
    foreach ($pattern in $patterns) {
        $full = Join-Path $script:Bundle $pattern
        foreach ($f in @(Get-ChildItem -Path $full -Force -ErrorAction SilentlyContinue)) {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch { [void]$errors.Add([string]$f.FullName) }
        }
    }
    if ($errors.Count -gt 0 -and -not $NoThrow) { throw ("Не удалось удалить тестовые артефакты: {0}" -f ($errors -join '; ')) }
    return @($errors)
}

function Test-Mp3Fixture {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $ffprobe = Join-Path $script:Bundle 'app\tools\ffmpeg\ffprobe.exe'
    $ffmpeg = Join-Path $script:Bundle 'app\tools\ffmpeg\ffmpeg.exe'
    if (-not (Test-Path -LiteralPath $ffprobe -PathType Leaf) -or -not (Test-Path -LiteralPath $ffmpeg -PathType Leaf)) { return $false }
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
function Invoke-PsScript {
    param([string]$ScriptRel, [string[]]$ExtraArgs = @(), [string]$Tag)
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:Bundle $ScriptRel)) + $ExtraArgs
    return (Invoke-Captured -Exe 'powershell.exe' -Arguments $argsList -Tag $Tag)
}

try {
    $nodeCmd = Get-Command node.exe -ErrorAction SilentlyContinue
    if (-not $nodeCmd) { throw 'node.exe не найден в PATH. Офлайн-тесты сборки требуют Node.js (только для разработки, не для работы студии).' }
    $script:NodeExe = $nodeCmd.Source
    Write-Host '=== Офлайн-тесты сборки Voice Studio RU ==='
    Write-Host ("Папка сборки: {0}" -f $script:Bundle)

    foreach ($d in @('logs', 'output')) {
        $p = Join-Path $script:Bundle $d
        New-Item -ItemType Directory -Force -Path $p | Out-Null
        if ((Get-ChildItem -LiteralPath $p -Force | Measure-Object).Count -gt 0) {
            throw ("Папка {0} не пуста. Тестовый прогон перезаписывает logs/ и output/; запускайте его на сборочной копии с пустыми папками." -f $d)
        }
    }
    if (Test-PortOpen) { throw 'Порт 127.0.0.1:8797 уже занят. Закройте Speech Studio и повторите тесты.' }
    $script:CleanArtifacts = $true

    Write-Host ''
    Write-Host '[1/6] Синтаксис, кодировки, launchers'
    foreach ($rel in @('scripts\check-stack.ps1', 'scripts\make-demo.ps1')) {
        $f = Join-Path $script:Bundle $rel
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors)
        $bytes = [System.IO.File]::ReadAllBytes($f)
        $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        Write-Case ("Синтаксис и UTF-8 BOM: {0}" -f $rel) (($errors.Count -eq 0) -and $bom) ("parse_errors={0}, bom={1}" -f $errors.Count, $bom)
    }
    foreach ($bat in @('01-Запустить-студию.bat', '02-Проверить-стек.bat', '03-Озвучить-демо.bat')) {
        $f = Join-Path $script:Bundle $bat
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Write-Case ("Launcher: {0}" -f $bat) $false 'файл отсутствует'; continue }
        $bytes = [System.IO.File]::ReadAllBytes($f)
        $nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
        $txt = [System.IO.File]::ReadAllText($f)
        $crlf = $txt.Contains([string][char]13 + [char]10)
        Write-Case ("Launcher ASCII/CRLF: {0}" -f $bat) (($nonAscii -eq 0) -and $crlf) ("non_ascii={0}, crlf={1}" -f $nonAscii, $crlf)
    }

    Write-Host ''
    Write-Host '[2/6] Целостность файлов app/ и manifest'
    $r = Invoke-Captured -Exe $script:NodeExe -Arguments @((Join-Path $PSScriptRoot 'verify-bundle.mjs')) -Tag 'verify-bundle'
    Write-Case 'verify-bundle.mjs (182 файла, SHA-256 и SHA256SUMS)' ($r.Code -eq 0 -and $r.Text -match 'bad=0') ("exit={0}: {1}" -f $r.Code, $r.Text.Trim())
    if ($WithPins) {
        $r = Invoke-Captured -Exe $script:NodeExe -Arguments @((Join-Path $PSScriptRoot 'preload.mjs'), '--verify') -Tag 'preload-verify'
        Write-Case 'preload.mjs --verify (34 позиции, закреплённые SHA-256 и записи установки)' ($r.Code -eq 0 -and $r.Text -match 'BAD 0') ("exit={0}: {1}" -f $r.Code, $r.Text.Trim())
    } else {
        Skip-Case 'preload.mjs --verify' 'запускается с ключом -WithPins'
    }

    Write-Host ''
    Write-Host '[3/6] check-stack на mock-сервере: PASS и корректный MP3'
    Clear-BundleArtifacts
    Start-Mock -ScriptName 'mock-studio-server.mjs'
    $r = Invoke-PsScript -ScriptRel 'scripts\check-stack.ps1' -ExtraArgs @('-NoLaunch', '-SkipGpuCheck') -Tag 'check-pass'
    $outFile = Join-Path $script:Bundle 'output\Проверка-Qwen.mp3'
    $outOk = ((Test-Path -LiteralPath $outFile -PathType Leaf) -and ((Get-Item -LiteralPath $outFile).Length -gt 5000) -and (Test-Mp3Fixture $outFile))
    Write-Case 'check-stack.ps1: mock PASS' ($r.Code -eq 0 -and $r.Text -match '\[PASS\]' -and $outOk) ("exit={0}, output_ok={1}" -f $r.Code, $outOk)
    Stop-ActiveMock

    Write-Host ''
    Write-Host '[4/6] check-stack отклоняет повреждённый MP3'
    Clear-BundleArtifacts
    Start-Mock -ScriptName 'mock-studio-server.mjs' -EnvVars @{ MOCK_MP3 = 'corrupt' }
    $r = Invoke-PsScript -ScriptRel 'scripts\check-stack.ps1' -ExtraArgs @('-NoLaunch', '-SkipGpuCheck') -Tag 'check-bad-mp3'
    Write-Case 'check-stack.ps1: FAIL на мусорном файле' ($r.Code -eq 1 -and $r.Text -match 'не похож на MP3' -and $r.Text -notmatch '\[PASS\]') ("exit={0}" -f $r.Code)
    Stop-ActiveMock

    Write-Host ''
    Write-Host '[5/6] make-demo: контракт статусов и PASS'
    Clear-BundleArtifacts
    Start-Mock -ScriptName 'mock-demo-server.mjs' -EnvVars @{ MOCK_DEMO_BAD_STATUS = '1' }
    $r = Invoke-PsScript -ScriptRel 'scripts\make-demo.ps1' -Tag 'demo-bad-status'
    $demoOut = Join-Path $script:Bundle 'output\Демо-Ворона-и-Лисица.mp3'
    Write-Case 'make-demo.ps1: понятный FAIL без project.status' ($r.Code -eq 1 -and $r.Text -match 'project\.status\.<id>\.state' -and -not (Test-Path -LiteralPath $demoOut)) ("exit={0}, out_exists={1}" -f $r.Code, (Test-Path -LiteralPath $demoOut))
    Stop-ActiveMock
    Clear-BundleArtifacts
    Start-Mock -ScriptName 'mock-demo-server.mjs'
    $r = Invoke-PsScript -ScriptRel 'scripts\make-demo.ps1' -Tag 'demo-pass'
    $demoOk = ((Test-Path -LiteralPath $demoOut -PathType Leaf) -and ((Get-Item -LiteralPath $demoOut).Length -gt 5000) -and (Test-Mp3Fixture $demoOut))
    Write-Case 'make-demo.ps1: mock PASS' ($r.Code -eq 0 -and $r.Text -match '\[PASS\]' -and $demoOk) ("exit={0}, output_ok={1}" -f $r.Code, $demoOk)
    Stop-ActiveMock

    Write-Host ''
    Write-Host '[6/6] check-stack без NVIDIA: ожидаемый понятный отказ'
    $smi = Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
    if (-not $smi) {
        Clear-BundleArtifacts
        $r = Invoke-PsScript -ScriptRel 'scripts\check-stack.ps1' -Tag 'check-nogpu'
        Write-Case 'check-stack.ps1 без NVIDIA: FAIL с подсказкой' ($r.Code -eq 1 -and $r.Text -match 'nvidia-smi\.exe не найден' -and $r.Text -notmatch '\[PASS\]') ("exit={0}" -f $r.Code)
    } else {
        Skip-Case 'check-stack.ps1 без NVIDIA' 'на этой машине найден nvidia-smi.exe — ветка проверяется только на сборочном ПК без NVIDIA'
    }
} catch {
    $script:Fail++
    Write-Host ("[FATAL] {0}" -f $_.Exception.Message) -ForegroundColor Red
} finally {
    Stop-ActiveMock
    if ($script:CleanArtifacts) {
        $cleanErrors = @(Clear-BundleArtifacts -NoThrow)
        if ($cleanErrors.Count -gt 0) {
            $script:Fail++
            Write-Host ("[FAIL] Очистка тестовых артефактов: {0}" -f ($cleanErrors -join '; ')) -ForegroundColor Red
        }
    }
    [Environment]::SetEnvironmentVariable('VOICE_TEST_DIR', $script:OldVoiceTestDir)
    $removed = $false
    for ($i = 0; $i -lt 5; $i++) {
        try { Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction Stop; $removed = $true; break } catch { Start-Sleep -Milliseconds 300 }
    }
    if (-not $removed -and (Test-Path -LiteralPath $script:TempDir)) {
        $script:Fail++
        Write-Host ("[FAIL] Не удалось удалить временную папку {0}" -f $script:TempDir) -ForegroundColor Red
    }
}
Write-Host ''
Write-Host ("ИТОГ: PASS={0} FAIL={1} SKIP={2}" -f $script:Pass, $script:Fail, $script:Skip)
if ($script:Fail -eq 0 -and $script:Pass -gt 0) { exit 0 } else { exit 1 }
