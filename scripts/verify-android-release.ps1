param(
    [Parameter(Mandatory)][string]$Tag,
    [Parameter(Mandatory)][string]$Apk,
    [Parameter(Mandatory)][string]$BuildTools
)

$ErrorActionPreference = 'Stop'
$source = Get-Content -Raw -LiteralPath 'android/app/build.gradle'
$version = [regex]::Match($source, "(?m)^[ \t]*versionName[ \t]+'(\d+\.\d+\.\d+)'[ \t]*\r?$").Groups[1].Value
$code = [regex]::Match($source, '(?m)^[ \t]*versionCode[ \t]+([1-9]\d*)[ \t]*\r?$').Groups[1].Value
if (!$version -or !$code -or $Tag -cne "v$version") {
    throw 'Expected a stable tag matching the Android versionName and versionCode.'
}

$apkFile = Get-Item -LiteralPath $Apk
if ($apkFile.Name -cne 'Breeze-Android.apk') { throw 'The published APK name must be Breeze-Android.apk.' }
$aapt = Join-Path $BuildTools $(if ($IsWindows) { 'aapt2.exe' } else { 'aapt2' })
$signer = Join-Path $BuildTools $(if ($IsWindows) { 'apksigner.bat' } else { 'apksigner' })
$align = Join-Path $BuildTools $(if ($IsWindows) { 'zipalign.exe' } else { 'zipalign' })
$packageName = 'app.melo.music.next'
$identity = "package: name='$packageName' versionCode='$code' versionName='$version'"

$badging = & $aapt dump badging $apkFile.FullName
if ($LASTEXITCODE -ne 0 -or !($badging -clike "$identity*") -or
    !($badging -match '^launchable-activity:') -or !($badging -match '^leanback-launchable-activity:')) {
    throw 'Unexpected APK identity or missing phone/TV launcher.'
}
$manifest = & $aapt dump xmltree --file AndroidManifest.xml $apkFile.FullName
if ($LASTEXITCODE -ne 0 -or !($manifest -match 'android.permission.REQUEST_INSTALL_PACKAGES') -or
    !($manifest -match 'app\.melo\.music\.next\.updates') -or ($manifest -match 'breeze_fixture_security')) {
    throw 'Expected the production update permission and provider.'
}
$archive = [IO.Compression.ZipFile]::OpenRead($apkFile.FullName)
try {
    foreach ($demo in @('first-light', 'slow-orbit', 'afterglow')) {
        if ($null -ne $archive.GetEntry("assets/audio/$demo.wav")) { throw "Unexpected demo audio in the APK: $demo" }
    }
} finally { $archive.Dispose() }

& $align -c -P 16 4 $apkFile.FullName
if ($LASTEXITCODE -ne 0) { throw 'APK alignment verification failed.' }
$certificates = & $signer verify --print-certs $apkFile.FullName
if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed.' }
$fingerprints = @($certificates | Where-Object { $_ -match '^Signer #\d+ certificate SHA-256 digest:' })
$expected = 'ca26aa07ee9eae9699cf3f7973d31aa7ee6a2f64955aadb0b597f168fecc6d76'
if ($fingerprints.Count -ne 1 -or $fingerprints[0] -cne "Signer #1 certificate SHA-256 digest: $expected") {
    throw 'Expected the existing Breeze Android release certificate.'
}

$commit = git rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Source revision not found.' }
$tagged = git rev-parse ('refs/tags/' + $Tag + '^{commit}')
if ($LASTEXITCODE -ne 0 -or $tagged -cne $commit) { throw 'HEAD must match the release tag.' }
$hash = (Get-FileHash -LiteralPath $apkFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

# Write LF so sha256sum can handle the checksum on Linux even if this runs on Windows.
[IO.File]::WriteAllText("$($apkFile.FullName).sha256", "$hash  Breeze-Android.apk" + [char]10)
[ordered]@{
    schema = 1
    tag = $Tag
    sourceCommit = $commit
    packageName = $packageName
    versionName = $version
    versionCode = [int]$code
    asset = [ordered]@{name=$apkFile.Name;size=$apkFile.Length;sha256=$hash}
} | ConvertTo-Json -Depth 3 |
    Set-Content -Encoding utf8NoBOM -LiteralPath (Join-Path $apkFile.DirectoryName 'breeze-android.json')
"Verified $Tag, code $code, and the existing Breeze release signer. SHA-256 $hash"
