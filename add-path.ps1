# Makes "dl" available in every terminal. Safe to run more than once.
# Uses the bin folder next to this repo, and creates bin\dl.cmd there if it is missing.
$bin = Join-Path (Split-Path $PSScriptRoot -Parent) 'bin'
$launcher = Join-Path $bin 'dl.cmd'

if (-not (Test-Path -LiteralPath $launcher)) {
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    $repo = Split-Path $PSScriptRoot -Leaf
    Set-Content -LiteralPath $launcher -Encoding Ascii -Value @(
        '@echo off'
        "powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0..\$repo\dl.ps1`" %*"
    )
    Write-Host "Created $launcher"
}

$p = [Environment]::GetEnvironmentVariable('Path','User')
if (($p -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', "$p;$bin", 'User')
    Write-Host "Added $bin to your PATH. Open a new terminal to use dl."
} else {
    Write-Host "$bin is already in your PATH."
}
