# Tests dl.ps1 and add-path.ps1 with a fake docker. Needs no Docker or network, and does not touch your PATH.
# Run: powershell -ExecutionPolicy Bypass -File tests\dl.test.ps1
$repo = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) "dl test $PID"
$copy = Join-Path $tmp 'my videos\repo'
$videos = Split-Path $copy -Parent
$script:passed = 0; $script:failed = 0

function Test-That([string]$Name, [bool]$Ok, $Got) {
    if ($Ok) { $script:passed++; Write-Host "ok    $Name" }
    else { $script:failed++; Write-Host "FAIL  $Name`n        got: $Got" -ForegroundColor Red }
}

# dl.ps1 finds these functions before the real commands.
function docker {
    $global:LASTEXITCODE = 0
    switch ($args[0]) {
        'ps' { $global:FakeRows; $global:LASTEXITCODE = $global:FakePsCode }
        'logs' { $global:FakeLogs[$args[1]] }
        'compose' { $global:Call = ($args | ForEach-Object { "<$_>" }) -join ''; $global:LASTEXITCODE = $global:FakeRunCode }
    }
}
function Start-Process($FilePath, $ArgumentList, $WindowStyle, [switch]$PassThru, $RedirectStandardOutput, $RedirectStandardError) {
    $global:Call = $ArgumentList
    [pscustomobject]@{ Id = 1234 }
}
function Invoke-Dl {
    $global:Call = ''
    $script:out = (& (Join-Path $copy 'dl.ps1') @args 6>&1 | Out-String -Width 1000) -replace "`r", ''
    $script:code = $LASTEXITCODE
}

try {
    New-Item -ItemType Directory -Path $copy -Force | Out-Null
    Copy-Item (Join-Path $repo 'dl.ps1'), (Join-Path $repo 'add-path.ps1'), (Join-Path $repo 'docker-compose.yml') $copy
    $global:FakeRows = @(); $global:FakeLogs = @{}; $global:FakePsCode = 0; $global:FakeRunCode = 0

    Invoke-Dl; Test-That 'no arguments: help and exit code 1' ($code -eq 1 -and $out -like '*Usage:*') "$code $out"
    Invoke-Dl --help; Test-That '--help: names the download folder' ($code -eq 0 -and $out.Contains("saving into $videos")) "$code $out"

    Invoke-Dl url
    Test-That 'video: up to 1080p' $Call.Contains('<-S><res:1080>') $Call
    Test-That 'video: dated folder, or playlist name' $Call.Contains("<-o><%(playlist_title|$(Get-Date -Format 'yyyy-MM-dd'))s/") $Call
    Test-That 'video: compose file found in a path with spaces' $Call.Contains("<-f><$copy\docker-compose.yml>") $Call
    Invoke-Dl url -a; Test-That '-a: mp3' ($Call.Contains('<-x><--audio-format><mp3>') -and -not $Call.Contains('res:1080')) $Call
    Invoke-Dl url -m; $short = $Call
    Test-That '-m: best audio with metadata' $Call.Contains('<bestaudio><-x><--audio-format><best><--embed-metadata><--embed-thumbnail>') $Call
    Invoke-Dl url --music; Test-That '--music: same as -m' ($Call -eq $short) $Call
    Invoke-Dl url --output 'a b.%(ext)s'; Test-That 'other options are passed on, last' $Call.EndsWith('<url><--output><a b.%(ext)s>') $Call
    Invoke-Dl -Update; Test-That '-Update: rebuilds the image' $Call.EndsWith('<build><--no-cache>') $Call
    $global:FakeRunCode = 7; Invoke-Dl url; $global:FakeRunCode = 0
    Test-That 'failure: passes on the exit code and says so' ($code -eq 7 -and $out -like '*download failed (exit code 7)*') "$code $out"

    foreach ($flag in '-b', '--background') {
        if ($flag -eq '-b') { Invoke-Dl url -b } else { Invoke-Dl url --background }
        Test-That "${flag}: runs without a terminal, with quoted arguments" $Call.Contains('"-T" "yt-dlp" "-o" "%(playlist_title|') $Call
        Test-That "${flag}: names the log" $out.Contains("Log: $copy\logs\") $out
    }

    Invoke-Dl list; Test-That 'list: nothing running' ($out.Trim() -eq 'No ongoing downloads.') $out
    $global:FakePsCode = 1; Invoke-Dl list; $global:FakePsCode = 0
    Test-That 'list: explains missing Docker' ($code -eq 1 -and $out -like '*could not reach Docker*') "$code $out"

    $global:FakeRows = 'ccc|1 second ago|run-c', 'bbb|1 minute ago|run-b', 'aaa|2 minutes ago|run-a'
    $esc = [string][char]27
    $global:FakeLogs = @{
        aaa = '[youtube] Extracting URL: https://x/1', '[info] 1: Downloading 1 format(s): 399+251',
            '[download] Destination: d/First [1].f399.mp4', '[download] 100% of 5.00MiB in 00:00:01 at 5.00MiB/s',
            '[download] Destination: d/First [1].f251.webm', "$esc[K[download]  50.0% of   10.00MiB at    2.00MiB/s ETA 00:03"
        bbb = '[download] Downloading item 2 of 9', '[download] Destination: d/Second [2].webm'
        ccc = @('[youtube] Extracting URL: https://x/3')
    }
    Invoke-Dl list
    Test-That 'list: counts downloads' $out.Contains('3 ongoing download(s):') $out
    Test-That 'list: oldest first, with title, progress, speed and part' $out.Contains("1. First [1]`n   50.0% of 10.00MiB | ~2.00MiB/s | ETA ~00:03 | part 2/2 | started 2 minutes ago") $out
    Test-That 'list: playlist item' $out.Contains("2. Second [2]`n   Starting | item 2/9 |") $out
    Test-That 'list: shows the URL until the title is known' $out.Contains("3. https://x/3`n   Starting |") $out

    New-Item -ItemType Directory -Path "$videos\d", "$copy\logs" -Force | Out-Null
    [IO.File]::WriteAllBytes("$videos\d\First [1].f251.webm.part", (New-Object byte[] 2621440))
    Invoke-Dl list; Test-That 'list: percentage from the .part file' ($out -match '25[.,]0% of 10\.00MiB') $out
    Set-Content "$copy\logs\x.log.err" ' Container run-a Created'
    Set-Content "$copy\logs\x.log" '[download]  75.0% of   10.00MiB at    3.00MiB/s ETA 00:01'
    Invoke-Dl list; Test-That 'list: exact progress from the background log' $out.Contains('75.0% of 10.00MiB | 3.00MiB/s | ETA 00:01') $out

    $global:FakeLogs.bbb += '[dl] Refused with 403. Retrying in 15s'
    $global:FakeLogs.ccc += '[Merger] Merging formats into "x"'
    Invoke-Dl list
    Test-That 'list: waiting for a retry' $out.Contains('Refused by the site, retrying') $out
    Test-That 'list: finishing up' $out.Contains('Finishing up (Merger)') $out

    # Swap the PATH write for a fake, so the real PATH stays as it is.
    $setter = "[Environment]::SetEnvironmentVariable("
    $code = [IO.File]::ReadAllText("$copy\add-path.ps1")
    if (-not $code.Contains($setter)) { throw 'add-path.ps1 changed: update the PATH stub in this test before running it.' }
    [IO.File]::WriteAllText("$copy\add-path.ps1", $code.Replace($setter, 'Set-FakePath @('))
    function Set-FakePath($Values) { $global:FakePath = $Values[1] }
    & "$copy\add-path.ps1" 6>&1 | Out-Null
    $launcher = "$videos\bin\dl.cmd"
    Test-That 'add-path: adds the bin folder next to the repo' $FakePath.EndsWith(";$videos\bin") 'other PATH value'
    $help = (cmd /c "`"$launcher`" --help" | Out-String)
    Test-That 'add-path: the launcher it creates starts dl' $help.Contains("saving into $videos") $help
    Set-Content $launcher 'mine'; & "$copy\add-path.ps1" 6>&1 | Out-Null
    Test-That 'add-path: keeps an existing launcher' ((Get-Content $launcher) -eq 'mine') (Get-Content $launcher)
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host "`n$passed passed, $failed failed"
exit [int]($failed -gt 0)
