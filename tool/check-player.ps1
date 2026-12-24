param([string]$Flutter = 'flutter')
$ErrorActionPreference = 'Stop'
Push-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
try {
    $dir = Join-Path (Join-Path $PWD 'build') ('reeltide-qa-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    $mp4 = Join-Path $dir 'test.mp4'
    $hls = Join-Path $dir 'vod.m3u8'
    & ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=320x180:rate=24 -t 10 -an -g 48 -c:v libx264 -movflags +faststart $mp4
    if ($LASTEXITCODE -ne 0) { throw 'MP4 fixture failed' }
    & ffmpeg -loglevel error -y -i $mp4 -c copy -f hls -hls_time 2 -hls_list_size 0 $hls
    if ($LASTEXITCODE -ne 0) { throw 'HLS fixture failed' }
    $fragmented = Join-Path $dir 'fragmented.m3u8'
    Push-Location $dir
    try {
        & ffmpeg -loglevel error -y -i $mp4 -c copy -f hls -hls_segment_type fmp4 -hls_time 2 -hls_list_size 0 $fragmented
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath 'init.mp4')) {
            throw 'Fragmented MP4 fixture failed'
        }
    } finally {
        Pop-Location
    }
    $offset = Join-Path $dir 'offset.mp4'
    & ffmpeg -loglevel error -y -i $mp4 -vf 'tpad=start_duration=2:start_mode=add' -an -g 48 -c:v libx264 -movflags +faststart $offset
    if ($LASTEXITCODE -ne 0) { throw 'Time-shifted fixture failed' }
    & $Flutter build windows --debug --target tool/playback_check.dart
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
    $stage = Join-Path $dir 'player'
    & (Join-Path $PSScriptRoot 'stage-player.ps1') -Source 'build\windows\x64\runner\Debug' -Destination $stage -DebugBuild | Out-Null
    $process = Start-Process -FilePath (Join-Path $stage 'ReelTide.exe') -WindowStyle Hidden -PassThru -WorkingDirectory $stage
    if (!$process.WaitForExit(180000)) {
        $process.Kill()
        throw 'Native playback test timed out'
    }
    $report = Get-Content -LiteralPath (Join-Path $dir 'check.txt')
    Write-Output $report
    if ($process.ExitCode -ne 0 -or $report[-1] -ne 'PASS') { throw 'Native playback test failed' }
    $version = & (Join-Path $PSScriptRoot 'check-version.ps1')
    if ($report -notcontains "OK version $version") { throw 'Application version mismatch' }
} finally {
    Pop-Location
}
