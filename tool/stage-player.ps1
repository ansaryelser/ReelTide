param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Destination,
    [switch]$DebugBuild
)
$ErrorActionPreference = 'Stop'

# Use exactly the same DLLs in the native smoke test and the portable ZIP.
# Never copy the runner wholesale. It may hold an old runtime or a profile.
$binary = @(
    'ReelTide.exe', 'flutter_windows.dll', 'media_kit_video_plugin.dll',
    'volume_controller_plugin.dll', 'libmpv-2.dll', 'libEGL.dll', 'libGLESv2.dll', 'zlib.dll'
)
New-Item -ItemType Directory -Path $Destination | Out-Null
foreach ($file in $binary) {
    Copy-Item -LiteralPath (Join-Path $Source $file) -Destination $Destination
}
$native = Join-Path $Source 'native_assets.json'
if (Test-Path -LiteralPath $native) { Copy-Item -LiteralPath $native -Destination $Destination }
$data = Join-Path $Destination 'data'
New-Item -ItemType Directory -Path $data | Out-Null
$assets = @('icudtl.dat', 'flutter_assets')
if (-not $DebugBuild) { $assets += 'app.so' }
foreach ($asset in $assets) {
    Copy-Item -LiteralPath (Join-Path $Source "data\$asset") -Destination $data -Recurse
}
Copy-Item -LiteralPath (Join-Path $Source 'licenses') -Destination $Destination -Recurse
Write-Output $binary
