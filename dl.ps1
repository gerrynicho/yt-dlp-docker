# Downloads into the parent folder (d:\yt-dl), in a date-named subfolder like 2026-12-22.
# Usage:
#   .\dl.ps1 <url> [more yt-dlp args]
#   .\dl.ps1 <url> -a            # audio only (mp3)
#   .\dl.ps1 <url> -m           # music: best audio + metadata + thumbnail (also --music)
#   .\dl.ps1 <url> -b           # run in the background (also --background); log in the logs folder
#   .\dl.ps1 list               # show ongoing downloads and their progress
#   .\dl.ps1 -h | --help        # show help
#   .\dl.ps1 --version          # show dl.ps1 + yt-dlp versions
#   .\dl.ps1 -Update             # rebuild image with latest yt-dlp
param(
    [switch]$a,
    [Alias('m')][switch]$music,
    [Alias('b')][switch]$background,
    [switch]$Update,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

# No Set-Location: the compose file is addressed by path, so your shell stays in its current folder.
$ComposeFile = Join-Path $PSScriptRoot "docker-compose.yml"

$ScriptVersion = '1.6.0'

function Show-Help {
    Write-Host @"
dl $ScriptVersion - yt-dlp in Docker, saving into $(Split-Path $PSScriptRoot -Parent)

Usage:
  dl <url> [options] [extra yt-dlp args]
  dl list         Show ongoing downloads (foreground and background)

Options:
  -a              Audio only (mp3)
  -m, --music     Best audio + embedded metadata & thumbnail
  -b, --background  Run hidden in the background; log goes to $PSScriptRoot\logs\<date>_<time>.log
  -Update         Rebuild the Docker image with the latest yt-dlp
  -h, --help      Show this help
  --version       Show dl and yt-dlp versions

Output:
  Single video   <yyyy-MM-dd>\Title [id].ext
  Playlist       <Playlist title>\N - Title [id].ext

Video quality: best available up to 1080p.

Any other arguments are passed straight to yt-dlp (later -o overrides the default).
"@
}

# Lists running download containers, both foreground and background. Titles and stages come
# from "docker logs". Docker holds back progress updates (they have no newline) until it has
# 16 KB of them, so fresh numbers come from the background log file or the .part file's size.
function Show-Downloads {
    $rows = @(docker ps --filter label=com.docker.compose.project=yt-dl `
        --filter label=com.docker.compose.service=yt-dlp --format '{{.ID}}|{{.RunningFor}}|{{.Names}}')
    if ($LASTEXITCODE -ne 0) {
        Write-Host "dl: could not reach Docker. Is Docker Desktop running?" -ForegroundColor Red
        return 1
    }
    if (-not $rows) { Write-Host "No ongoing downloads."; return 0 }

    Write-Host "$($rows.Count) ongoing download(s):"
    $ansi = [string][char]27 + '\[[0-9;]*[A-Za-z]'
    [array]::Reverse($rows)   # docker lists newest first; show oldest first
    # Complete progress lines only; Docker can cut the newest one short.
    $progressRe = '^\[download\]\s+([\d.]+)% of\s+~?\s*([\d.]+)([KMGT]?i?B)(.*(?:ETA\s+\S+| in \S+).*)$'
    $units = @{ B = 1; KiB = 1KB; MiB = 1MB; GiB = 1GB; TiB = 1TB }
    $root = Split-Path $PSScriptRoot -Parent
    $errLogs = @(Get-ChildItem (Join-Path $PSScriptRoot 'logs') -Filter *.log.err -ErrorAction SilentlyContinue)
    $n = 0
    foreach ($row in $rows) {
        $id, $started, $container = $row -split '\|', 3
        $title = $null; $dest = $null; $url = $null; $item = $null; $progress = $null
        $formats = @(); $part = $null; $status = 'Starting'

        foreach ($raw in (docker logs $id 2>&1)) {
            $line = ("$raw" -replace $ansi, '').Trim()
            if ($line -match $progressRe) {
                $progress = $line   # parsed once, after the loop
                $status = $null
            } elseif ($line -match '^\[download\] Destination: (.+)$') {
                $dest = $Matches[1]
                $name = ($dest -split '[\\/]')[-1]
                $part = $null
                if ($name -match '\.f([\w-]+)\.\w+$') {
                    $index = [array]::IndexOf($formats, $Matches[1])
                    if ($index -ge 0 -and $formats.Count -gt 1) { $part = "part $($index + 1)/$($formats.Count)" }
                }
                $title = $name -replace '(\.f[\w-]+)?\.\w+$', ''
                $progress = $null; $status = 'Starting'
            } elseif ($line -match '^\[download\] Downloading item (\d+) of (\d+)') {
                $item = "item $($Matches[1])/$($Matches[2])"
                $title = $null; $part = $null; $progress = $null; $status = 'Starting'
            } elseif ($line -match '^\[info\] .*Downloading \d+ format\(s\): (.+)$') {
                $formats = @($Matches[1] -split '[+,]\s*')
            } elseif ($line -match '^\[[^\]]+\] Extracting URL: (.+)$') {
                if (-not $url) { $url = $Matches[1] }
            } elseif ($line -match '^\[dl\] Refused with 403') {
                $status = 'Refused by the site, retrying'
            } elseif ($line -match '^\[(Merger|ExtractAudio|Metadata|EmbedThumbnail|Fixup\w*|VideoConvertor|VideoRemuxer)\]') {
                $status = "Finishing up ($($Matches[1]))"
            }
        }

        # The background log's name for this container is in its .err file.
        $approx = '~'
        $errLog = $errLogs | Where-Object { Select-String -LiteralPath $_.FullName -SimpleMatch $container -Quiet } |
            Select-Object -First 1
        if ($errLog) {
            $last = Get-Content -LiteralPath ($errLog.FullName -replace '\.err$', '') -Tail 3 -Encoding UTF8 |
                Where-Object { $_ -match $progressRe } | Select-Object -Last 1
            if ($last -and ($progress -or $status -eq 'Starting')) { $progress = $last; $status = $null; $approx = '' }
        }
        $partFile = $null
        if ($approx -and $dest) {
            $partFile = Get-Item -LiteralPath (Join-Path $root "$dest.part") -ErrorAction SilentlyContinue
        }

        if (-not $title) { $title = if ($url) { $url } else { "(container $id)" } }
        if ($status -eq 'Starting' -and $partFile) {
            $info = @('{0:N1}MiB downloaded so far' -f ($partFile.Length / 1MB))
        } elseif ($status) { $info = @($status) }
        else {
            $null = $progress -match $progressRe
            $percent = $Matches[1]; $size = $Matches[2]; $unit = $Matches[3]; $tail = $Matches[4]
            if ($partFile -and $units[$unit] -and [double]$size -gt 0) {
                $percent = '{0:N1}' -f [Math]::Min(100, 100 * $partFile.Length / ([double]$size * $units[$unit]))
            }
            $info = @("$percent% of $size$unit")
            if ($tail -match ' at\s+([\d.]+\S+/s)') { $info += "$approx$($Matches[1])" }
            if ($tail -match 'ETA\s+([\d:]+)') { $info += "ETA $approx$($Matches[1])" }
        }
        $info += @($part, $item, "started $started") | Where-Object { $_ }

        $n++
        Write-Host ""
        Write-Host "$n. $title" -ForegroundColor Cyan
        Write-Host "   $($info -join ' | ')"
    }
    return 0
}

if ($Rest.Count -eq 1 -and $Rest[0] -eq 'list') {
    # yt-dlp prints UTF-8; without this, non-English titles come out garbled.
    $oldEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
        $code = Show-Downloads
    } finally { [Console]::OutputEncoding = $oldEncoding }
    exit $code
}

if ($Rest -contains '-h' -or $Rest -contains '--help' -or $Rest -contains '-help') { Show-Help; exit 0 }
if ($Rest -contains '--version' -or $Rest -contains '-version') {
    Write-Host "dl $ScriptVersion"
    Write-Host -NoNewline "yt-dlp "
    docker compose -f $ComposeFile run --rm yt-dlp --version
    exit $LASTEXITCODE
}

# PowerShell has no native "--music"; it lands in $Rest, so pull it out here.
if ($Rest -contains '--background') {
    $background = $true
    $Rest = @($Rest | Where-Object { $_ -ne '--background' })
}
if ($Rest -contains '--music') {
    $music = $true
    $Rest = @($Rest | Where-Object { $_ -ne '--music' })
}

if ($Update) {
    docker compose -f $ComposeFile build --no-cache
    exit $LASTEXITCODE
}

if (-not $Rest) {
    Show-Help
    exit 1
}

# Single videos go into d:\yt-dl\<yyyy-MM-dd>\ (the parent of this folder).
# Playlists/channels skip the date and go straight into d:\yt-dl\<playlist title>\
# (yt-dlp falls back to $stamp when the URL has no playlist_title).
$stamp = Get-Date -Format "yyyy-MM-dd"
$ytArgs = @("-o", "%(playlist_title|$stamp)s/%(playlist_index&{} - |)s%(title)s [%(id)s].%(ext)s")
if ($music) {
    $ytArgs += @("-f", "bestaudio", "-x", "--audio-format", "best", "--embed-metadata", "--embed-thumbnail")
} elseif ($a) { $ytArgs += @("-x", "--audio-format", "mp3") }
else { $ytArgs += @("-S", "res:1080") }  # best quality up to 1080p; also right for vertical videos
$ytArgs += $Rest

if ($background) {
    $logDir = Join-Path $PSScriptRoot 'logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    $log = Join-Path $logDir "$(Get-Date -Format 'yyyy-MM-dd_HH-mm-ss').log"
    # -T: no TTY (there is no console); quote each arg because Start-Process joins them with spaces.
    $all = @('compose', '-f', $ComposeFile, 'run', '--rm', '-T', 'yt-dlp') + $ytArgs
    $argLine = ($all | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
    $proc = Start-Process docker -ArgumentList $argLine -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    Write-Host "Started in background (PID $($proc.Id)). Log: $log"
    Write-Host "Watch it:  Get-Content '$log' -Wait -Tail 5"
    exit 0
}

docker compose -f $ComposeFile run --rm yt-dlp @ytArgs
$code = $LASTEXITCODE
if ($code -ne 0) { Write-Host "dl: download failed (exit code $code)" -ForegroundColor Red }
exit $code
