param(
    [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')]
    [string]$Version = '1.0.0',
    [switch]$SkipInstall
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$output = Join-Path $repo 'outputs'
$name = "qinhe-preview-windows-x64-$Version"
$archive = Join-Path $output "$name.zip"
if (Test-Path -LiteralPath $archive) {
    throw "An archive already exists at $archive. Move it before rebuilding."
}

function Invoke-Build($directory, $program, [string[]]$arguments) {
    Push-Location (Join-Path $repo $directory)
    try {
        & $program @arguments
        if ($LASTEXITCODE -ne 0) { throw "$directory build failed." }
    } finally { Pop-Location }
}

Invoke-Build 'backend' 'mvn.cmd' @('-B', 'clean', 'package')
$previousApiUrl = $env:VITE_API_BASE_URL
try {
    $env:VITE_API_BASE_URL = '/api'
    if (!$SkipInstall) { Invoke-Build 'web' 'pnpm.cmd' @('install', '--frozen-lockfile') }
    Invoke-Build 'web' '.\node_modules\.bin\vue-tsc.cmd' @('--noEmit')
    Invoke-Build 'web' '.\node_modules\.bin\vite.cmd' @('build', '--sourcemap', 'false')
    $env:VITE_API_BASE_URL = 'http://127.0.0.1:18080/api'
    if (!$SkipInstall) { Invoke-Build 'miniapp' 'pnpm.cmd' @('install', '--frozen-lockfile') }
    Invoke-Build 'miniapp' '.\node_modules\.bin\vue-tsc.cmd' @('--noEmit')
    Invoke-Build 'miniapp' '.\node_modules\.bin\uni.cmd' @('build', '-p', 'mp-weixin')
} finally { $env:VITE_API_BASE_URL = $previousApiUrl }

$stage = Join-Path $output ("preview-stage-" + [Guid]::NewGuid().ToString('N'))
$bundle = Join-Path $stage $name
New-Item -Path $bundle -ItemType Directory -Force | Out-Null
foreach ($file in @('Start-Qinhe.cmd', 'Start-Qinhe.ps1', 'README.md')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $bundle
}
Copy-Item -LiteralPath (Join-Path $repo 'docs/THIRD_PARTY.md') -Destination $bundle
Copy-Item -LiteralPath (Join-Path $repo 'backend/target/supermarket-api.jar') -Destination $bundle
Copy-Item -LiteralPath (Join-Path $repo 'web/dist') -Destination (Join-Path $bundle 'web') -Recurse
$mini = Join-Path $bundle 'mp-weixin'
New-Item -Path $mini -ItemType Directory | Out-Null
Get-ChildItem -LiteralPath (Join-Path $repo 'miniapp/dist/build/mp-weixin') |
    Where-Object Name -ne 'project.private.config.json' |
    Copy-Item -Destination $mini -Recurse
Compress-Archive -LiteralPath $bundle -DestinationPath $archive
Get-FileHash -LiteralPath $archive -Algorithm SHA256
