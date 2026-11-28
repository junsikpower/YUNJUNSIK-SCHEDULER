$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $projectRoot 'build\app\outputs\flutter-apk\app-release.apk'
if (!(Test-Path -LiteralPath $source)) { throw 'Build the release APK before packaging.' }
$destination = Join-Path $projectRoot 'dist'
New-Item -ItemType Directory -Path $destination -Force | Out-Null
$packageVersion = ((Get-Content (Join-Path $projectRoot 'pubspec.yaml') | Select-String '^version:').Line -split ':', 2)[1].Trim()
$apkName = "scheduler-$packageVersion.apk"
$apk = Join-Path $destination $apkName
Copy-Item -LiteralPath $source -Destination $apk -Force
$algorithm = [Security.Cryptography.SHA256]::Create()
$stream = [IO.File]::OpenRead($apk)
try { $hash = [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-', '') }
finally { $stream.Dispose(); $algorithm.Dispose() }
"$hash  $apkName" | Set-Content -LiteralPath (Join-Path $destination 'SHA256SUMS.txt') -Encoding ASCII
[pscustomobject]@{File=$apk; SHA256=$hash; Length=(Get-Item -LiteralPath $apk).Length} | ConvertTo-Json
