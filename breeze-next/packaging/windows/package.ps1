[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$bundle = "$root/build/windows/x64/runner/Release"
$out = "$root/build/dist/windows"
$name = "Breeze-$Version-windows-x64"
$required = @(
    'Breeze.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat',
    'libmpv-2.dll', 'vulkan-1.dll', 'libmpv-LICENSE.txt', 'sqlite3.dll', 'smtc_windows.dll', 'cnativeapi.dll',
    'flutter_secure_storage_windows_plugin.dll', 'media_kit_libs_windows_video_plugin.dll',
    'sqlite3_flutter_libs_plugin.dll', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'
)
foreach ($file in $required) {
    if (!(Test-Path "$bundle/$file" -PathType Leaf) -or !(Get-Item "$bundle/$file").Length) {
        throw "Missing or empty Windows runtime file: $file"
    }
}

New-Item -ItemType Directory -Force -Path $out | Out-Null
$installer = "$out/$name-setup.exe"
$zip = "$out/$name.zip"
$compiler = (Get-Command iscc.exe -ErrorAction Stop).Source
& $compiler /Qp "/DAppVersion=$Version" "/DBundle=$bundle" "/DOutput=$out" "$PSScriptRoot/Breeze.iss"
if ($LASTEXITCODE -ne 0 -or !(Test-Path $installer)) { throw 'Inno Setup build failed' }

if (Test-Path $zip) { Remove-Item -LiteralPath $zip }
[IO.Compression.ZipFile]::CreateFromDirectory($bundle, $zip)
$archive = [IO.Compression.ZipFile]::OpenRead($zip)
try {
    foreach ($file in $required) {
        if (!$archive.GetEntry($file)) { throw "Portable ZIP missing $file" }
    }
} finally {
    $archive.Dispose()
}
$lines = foreach ($path in $zip, $installer) {
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($path))"
}
[IO.File]::WriteAllText("$out/SHA256SUMS.txt", ($lines -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
