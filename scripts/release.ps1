<#
.SYNOPSIS
  Build Flutter Windows release and publish to GitHub / Gitee Releases.

.DESCRIPTION
  flutter build windows --release -> zip (+ optional Inno Setup installer) ->
  git tag -> push -> create Release via API.
  Auto-detects GitHub vs Gitee from origin URL.

.PARAMETER Version
  Explicit version (e.g. 0.2.0). If omitted, reads from pubspec.yaml.

.PARAMETER Note
  Release notes (Markdown).

.PARAMETER DryRun
  Build + zip + local tag only; do NOT push or upload.

.PARAMETER SkipBuild
  Skip flutter build; reuse existing build/windows/x64/runner/Release.

.PARAMETER Package
  Also build the Inno Setup installer (adb-tools-windows-<ver>-setup.exe) from
  scripts/installer.iss and upload it next to the zip. Requires ISCC.exe
  (Inno Setup 6): "winget install -e --id JRSoftware.InnoSetup".

.PARAMETER KeepAllPlatforms
  Skip the default trimming of non-Windows adb/scrcpy binaries from the bundle
  (scripts/trim-assets.ps1). Use it only when you deliberately want the fat,
  all-platform zip (~+30 MB).

.PARAMETER NoTag
  Local packaging only: build + trim + zip + installer, then stop. No git tag,
  no push, no upload, and the "clean worktree" / "tag already exists" gates are
  skipped, so you can try a package while pubspec.yaml is still dirty or while
  the current version has already been tagged.

.EXAMPLE
  ./scripts/release.ps1 -Version 0.2.0 -Note "Add install APK action"
  ./scripts/release.ps1 -DryRun
  ./scripts/release.ps1 -Package -DryRun
  ./scripts/release.ps1 -Package -NoTag -SkipBuild
#>

param(
    [string]$Version,
    [string]$Note,
    [switch]$DryRun,
    [switch]$SkipBuild,
    [switch]$Package,
    [switch]$KeepAllPlatforms,
    [switch]$NoTag
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $RepoRoot

function Info  { param([string]$m) Write-Host "==> $m" -ForegroundColor Cyan }
function Ok    { param([string]$m) Write-Host "    $m" -ForegroundColor Green }
function Warn  { param([string]$m) Write-Host "    [warn] $m" -ForegroundColor Yellow }
function Fail  { param([string]$m) Write-Host "    [FAIL] $m" -ForegroundColor Red; exit 1 }

# Locate ISCC.exe (Inno Setup 6 compiler). Order: $env:ISCC_PATH -> common
# install dirs -> PATH -> uninstall registry keys.
function Resolve-Iscc {
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    $candidates = @(
        $env:ISCC_PATH,
        (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe'),
        (Join-Path $pf86 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $cmd = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1'
    )
    foreach ($k in $keys) {
        $loc = (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue).InstallLocation
        if ($loc) {
            $exe = Join-Path $loc 'ISCC.exe'
            if (Test-Path $exe) { return $exe }
        }
    }
    return $null
}

# Load .env-style config files (KEY=VALUE, # comments, blank lines ignored).
# Merge order (later wins): repo scripts/.release.env -> user ~/.adb-tools/release.env.
function Load-ReleaseEnv {
    param([string[]]$Paths)
    $merged = @{}
    foreach ($p in $Paths) {
        if (-not (Test-Path $p)) { continue }
        foreach ($line in Get-Content $p) {
            $l = $line.Trim()
            if (-not $l -or $l.StartsWith('#')) { continue }
            $idx = $l.IndexOf('=')
            if ($idx -lt 1) { continue }
            $key = $l.Substring(0, $idx).Trim()
            $val = $l.Substring($idx + 1).Trim()
            # Strip surrounding quotes
            if ($val.Length -ge 2 -and (($val.StartsWith('"') -and $val.EndsWith('"')) -or
                                         ($val.StartsWith("'") -and $val.EndsWith("'")))) {
                $val = $val.Substring(1, $val.Length - 2)
            }
            if ($key -and $val) { $merged[$key] = $val }
        }
    }
    return $merged
}

$repoEnvPath = Join-Path $PSScriptRoot '.release.env'
$userEnvDir  = Join-Path $env:USERPROFILE '.adb-tools'
$userEnvPath = Join-Path $userEnvDir 'release.env'
$cfg = Load-ReleaseEnv @($repoEnvPath, $userEnvPath)

# ── 1. Sanity: clean worktree ────────────────────────────────────────────
if ($NoTag) {
    Warn "-NoTag: skip clean-worktree check"
} else {
    Info "Check working tree..."
    $gitStatus = git status --porcelain 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "git not available" }
    if ($gitStatus) { Fail "Dirty worktree - commit or stash first:`n$gitStatus" }
    Ok "Worktree clean"
}

# ── 2. Resolve version ───────────────────────────────────────────────────
if (-not $Version) {
    $pubspec = Join-Path $RepoRoot 'pubspec.yaml'
    if (Test-Path $pubspec) {
        $m = Select-String -Path $pubspec -Pattern '^version:\s*([\w.\-+]+)' | Select-Object -First 1
        if ($m) { $Version = $m.Matches[0].Groups[1].Value.Split('+')[0] }
    }
}
if (-not $Version) { $Version = Read-Host "Version (e.g. 0.2.0)" }
if (-not $Version) { Fail "Version is empty" }
$Tag = "v$Version"
Ok "Version=$Version  Tag=$Tag"

if (-not $NoTag) {
    if (git tag -l $Tag) { Fail "Tag $Tag already exists" }
}

if (-not $Note) { $Note = "Release v$Version" }

# ── 3. Paths ─────────────────────────────────────────────────────────────
$ReleaseDir = Join-Path $RepoRoot 'build\windows\x64\runner\Release'
$DistDir    = Join-Path $RepoRoot 'dist'
$ExeName    = 'ADBTools.exe'
$ZipName    = "adb-tools-windows-$Version.zip"
$ZipPath    = Join-Path $DistDir $ZipName
$SetupName  = "adb-tools-windows-$Version-setup.exe"
$SetupPath  = Join-Path $DistDir $SetupName

# ── 4. Flutter release build ──────────────────────────────────────────────
if ($SkipBuild) {
    Info "Skip build (-SkipBuild)"
    if (-not (Test-Path (Join-Path $ReleaseDir $ExeName))) {
        Fail "No release dir: $ReleaseDir"
    }
} else {
    Info "flutter build windows --release"
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    $flutterLog = Join-Path $env:TEMP "flutter_build_$(Get-Random).log"
    # Resolve the full path first: starting "flutter.bat" by bare name with
    # UseShellExecute=false can land on a stale copy, whose FLUTTER_ROOT check
    # then fails with "not a clone of the GitHub project".
    $flutterCmd = Get-Command 'flutter.bat' -ErrorAction SilentlyContinue
    if (-not $flutterCmd) { Fail "flutter.bat not found in PATH" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $flutterCmd.Source
    $psi.Arguments = "--no-version-check build windows --release"
    $psi.WorkingDirectory = (Get-Location).Path
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    ($stdout + "`n" + $stderr) | Out-File $flutterLog -Encoding utf8
    if ($proc.ExitCode -ne 0) {
        Get-Content $flutterLog | Select-Object -Last 20
        Fail "flutter build failed (exit=$($proc.ExitCode))"
    }
}

# ── 4b. Trim non-target platform binaries ─────────────────────────────────
# pubspec declares "assets/" recursively, so linux/macOS adb+scrcpy land in the
# Windows bundle too (~80 MB raw). Keep only win unless -KeepAllPlatforms.
if ($KeepAllPlatforms) {
    Warn "-KeepAllPlatforms: shipping adb/scrcpy for every platform"
} else {
    Info "Trim non-Windows binaries from bundle..."
    try {
        & (Join-Path $PSScriptRoot 'trim-assets.ps1') -Platform win -ReleaseDir $ReleaseDir
    } catch {
        Fail "trim-assets.ps1 failed: $($_.Exception.Message)"
    }
}

# ── 5. Zip ────────────────────────────────────────────────────────────────
Info "Create zip package..."
New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
Compress-Archive -Path (Join-Path $ReleaseDir '*') -DestinationPath $ZipPath -Force
$sha    = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLower()
$sizeMB = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
$sizeText = "$sizeMB MB"
Ok "Artifact = $ZipName  $sizeText  sha256=$sha"

# Collect release assets: zip always, installer when -Package.
$assets = @(
    [pscustomobject]@{ Name = $ZipName; Path = $ZipPath; Sha256 = $sha; Size = $sizeText
                       ContentType = 'application/zip' }
)

# ── 5b. Installer (Inno Setup) ────────────────────────────────────────────
if ($Package) {
    Info "Create installer package (Inno Setup)..."
    $iscc = Resolve-Iscc
    if (-not $iscc) {
        Fail ("ISCC.exe (Inno Setup 6) not found. Install it first:`n" +
              "  winget install -e --id JRSoftware.InnoSetup`n" +
              "or set `$env:ISCC_PATH to the full path of ISCC.exe")
    }
    Ok "ISCC = $iscc"

    $issPath  = Join-Path $PSScriptRoot 'installer.iss'
    $iconPath = Join-Path $RepoRoot 'assets\icons\app_icon_light.ico'
    if (-not (Test-Path $issPath))  { Fail "Missing $issPath" }
    if (-not (Test-Path $iconPath)) { Fail "Missing $iconPath" }

    if (Test-Path $SetupPath) { Remove-Item $SetupPath -Force }
    $isccArgs = @(
        "/DAppVersion=$Version",
        "/DSourceDir=$ReleaseDir",
        "/DOutputDir=$DistDir",
        "/DIconFile=$iconPath",
        "/DExeName=$ExeName",
        $issPath
    )
    $isccLog = Join-Path $env:TEMP "inno_build_$(Get-Random).log"
    $isccOut = & $iscc @isccArgs 2>&1
    $isccCode = $LASTEXITCODE
    $isccOut | Out-File $isccLog -Encoding utf8
    if ($isccCode -ne 0 -or -not (Test-Path $SetupPath)) {
        $isccOut | Select-Object -Last 20
        Fail "ISCC failed (exit=$isccCode), full log: $isccLog"
    }
    $setupSha    = (Get-FileHash -Path $SetupPath -Algorithm SHA256).Hash.ToLower()
    $setupSizeMB = [math]::Round((Get-Item $SetupPath).Length / 1MB, 2)
    $setupSize   = "$setupSizeMB MB"
    Ok "Artifact = $SetupName  $setupSize  sha256=$setupSha"
    $assets += [pscustomobject]@{ Name = $SetupName; Path = $SetupPath; Sha256 = $setupSha
                                  Size = $setupSize; ContentType = 'application/octet-stream' }
}

# ── 6. Local git tag ──────────────────────────────────────────────────────
$assetLines = ($assets | ForEach-Object { "  - $($_.Name)  ($($_.Size), sha256: $($_.Sha256))" }) -join "`n"
$tagMsg = @"
Release $Tag

$Note

Assets:
$assetLines
"@

if ($NoTag) {
    Info "-NoTag: skip git tag"
} else {
    Info "Create annotated tag $Tag"
    git tag -a $Tag -m $tagMsg
    if ($LASTEXITCODE -ne 0) { Fail "git tag failed" }
    Ok "Tag created locally"
}

if ($DryRun -or $NoTag) {
    if ($DryRun) { Warn "-DryRun: skip push and release upload" }
    if ($NoTag)  { Warn "-NoTag: package only, nothing tagged or published" }
    Write-Host ""
    Write-Host "Artifacts:" -ForegroundColor Cyan
    foreach ($a in $assets) {
        $fi = Get-Item $a.Path
        Write-Host ("  {0,-45} {1,10}  {2}" -f $fi.Name, $a.Size, $fi.FullName)
    }
    Write-Host ""
    if ($NoTag) {
        Write-Host "Next steps:" -ForegroundColor Cyan
        Write-Host "  Nothing was tagged or published. Drop -NoTag to do a real release."
    } else {
        Write-Host "Next steps:" -ForegroundColor Cyan
        Write-Host "  git push origin $Tag"
        Write-Host "  Provide token via env var, $repoEnvPath, or $userEnvPath"
        Write-Host "  then rerun WITHOUT -DryRun"
    }
    exit 0
}

# ── 7. Detect platform (GitHub / Gitee) from origin URL ─────────────────
$originUrl = (git remote get-url origin 2>$null).Trim()
$platform  = $null
$owner     = $null
$repo      = $null

if ($originUrl -match 'github\.com[:/]([^/]+)/([^/]+?)(?:\.git)?$') {
    $platform = 'github'; $owner = $Matches[1]; $repo = $Matches[2]
} elseif ($originUrl -match 'gitee\.com[:/]([^/]+)/([^/]+?)(?:\.git)?$') {
    $platform = 'gitee'; $owner = $Matches[1]; $repo = $Matches[2]
}

if (-not $platform) {
    Fail "Unknown origin URL: $originUrl (only github.com / gitee.com supported)"
}
Ok "Platform=$platform  Repo=$owner/$repo"

# ── 8. Auth token ─────────────────────────────────────────────────────────
# Precedence: $env:XXX directly set > repo scripts/.release.env > user ~/.adb-tools/release.env
$envKey = if ($platform -eq 'github') { 'GITHUB_TOKEN' } else { 'GITEE_TOKEN' }
$token  = if (Test-Path "Env:$envKey") { [Environment]::GetEnvironmentVariable($envKey, 'Process') } else { $null }
if (-not $token -and $cfg.ContainsKey($envKey)) { $token = $cfg[$envKey] }
if (-not $token) {
    Fail "Missing $envKey. Set it via env var, $repoEnvPath, or $userEnvPath"
}

# ── 9. Push tag (with Basic Auth so git can authenticate) ────────────────
Info "Push tag to origin..."
$pair = "x-access-token:$token"
$b64  = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($pair))
$errLog = Join-Path $env:TEMP "adb-tools-git-err.log"
$outLog = Join-Path $env:TEMP "adb-tools-git-out.log"
Remove-Item $errLog,$outLog -ErrorAction SilentlyContinue
# Use single-string args so the space in "Authorization: Basic xxx" isn't split.
$gitPushArgs = "-c `"http.extraHeader=Authorization: Basic $b64`" push origin `"$Tag`""
$pushProc = Start-Process -FilePath 'git' -ArgumentList $gitPushArgs -NoNewWindow -Wait -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
$pushCode = $pushProc.ExitCode
if ($pushCode -ne 0) {
    $errMsg = (Get-Content $errLog -ErrorAction SilentlyContinue) -join "`n"
    Remove-Item $errLog,$outLog -ErrorAction SilentlyContinue
    $lsArgs = "-c `"http.extraHeader=Authorization: Basic $b64`" ls-remote --tags origin `"refs/tags/$Tag`""
    $lsProc = Start-Process -FilePath 'git' -ArgumentList $lsArgs -NoNewWindow -Wait -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    $remoteTag = (Get-Content $outLog -ErrorAction SilentlyContinue)
    if ($lsProc.ExitCode -eq 0 -and $remoteTag) {
        Warn "Tag $Tag already exists on remote; skipping push"
    } else {
        Fail "git push origin $Tag failed: $errMsg"
    }
} else {
    Ok "Tag pushed"
}

# ── 10. Create Release + upload asset ────────────────────────────────────
# GitHub API requires TLS 1.2; PowerShell 5 defaults may not negotiate it.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$headers = @{ Authorization = "Bearer $token"; 'User-Agent' = 'adb-tools-release' }

if ($platform -eq 'github') {
    $api      = "https://api.github.com/repos/$owner/$repo/releases"

    Info "Create GitHub Release $Tag..."
    # PS 5.1 encodes a string body as ASCII, turning non-ASCII (e.g. Chinese) into '?'.
    # Send UTF-8 bytes explicitly so the release notes survive intact.
    $json = @{ tag_name = $Tag; name = "Release $Tag"; body = $Note; draft = $false; prerelease = $false } | ConvertTo-Json
    $body = [Text.Encoding]::UTF8.GetBytes($json)
    $rel = $null
    try {
        $rel = Invoke-RestMethod -Method Post -Uri $api -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $body
    } catch {
        # 422 already_exists → find existing release and upload directly.
        if ($_.Exception.Response -and $_.Exception.Response.StatusCode.value__ -eq 422) {
            Warn "Release for $Tag already exists; uploading asset to existing release"
            $existing = Invoke-RestMethod -Method Get -Uri "$api/tags/$Tag" -Headers $headers
            $rel = $existing
        } else {
            Fail "Create release failed: $($_.Exception.Message)`n$($_.ErrorDetails.Message)"
        }
    }
    Add-Type -AssemblyName System.Net.Http
    $ghClient = [System.Net.Http.HttpClient]::new()
    $ghClient.DefaultRequestHeaders.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $token)
    try {
        foreach ($a in $assets) {
            Info "Upload asset $($a.Name)..."
            $uploadUrl  = ($rel.upload_url -replace '\{.*', "?name=$($a.Name)")
            $bytes      = [System.IO.File]::ReadAllBytes($a.Path)
            $fileContent = [System.Net.Http.ByteArrayContent]::new($bytes)
            $fileContent.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse($a.ContentType)
            $ghResp = $ghClient.PostAsync($uploadUrl, $fileContent).GetAwaiter().GetResult()
            if (-not $ghResp.IsSuccessStatusCode) {
                # 422 => an asset with the same name is already attached (rerun case).
                if ([int]$ghResp.StatusCode -eq 422) {
                    Warn "Asset $($a.Name) already attached; skipping"
                } else {
                    Fail "Upload asset failed: $($ghResp.StatusCode) $($ghResp.Content.ReadAsStringAsync().Result)"
                }
            }
        }
    } finally { $ghClient.Dispose() }
    Ok "Published: $($rel.html_url)"

} else {
    # Gitee
    $api = "https://gitee.com/api/v5/repos/$owner/$repo/releases"
    Info "Create Gitee Release $Tag..."
    $createBody = @{
        access_token = $token
        tag_name     = $Tag
        name         = "Release $Tag"
        body         = $Note
        draft        = $false
        prerelease   = $false
        target_commitish = 'main'
    }
    try {
        $rel = Invoke-RestMethod -Method Post -Uri $api -Body $createBody
    } catch {
        Fail "Create release failed: $($_.Exception.Message)`n$($_.ErrorDetails.Message)"
    }
    $releaseId = $rel.id
    $uploadApi = "https://gitee.com/api/v5/repos/$owner/$repo/releases/$releaseId/attach_files"

    Add-Type -AssemblyName System.Net.Http
    $client = [System.Net.Http.HttpClient]::new()
    try {
        foreach ($a in $assets) {
            Info "Upload asset $($a.Name)..."
            $form = [System.Net.Http.MultipartFormDataContent]::new()
            $form.Add([System.Net.Http.StringContent]::new($token), 'access_token')
            $form.Add([System.Net.Http.StringContent]::new($a.Name), 'name')
            $fileContent = [System.Net.Http.ByteArrayContent]::new([System.IO.File]::ReadAllBytes($a.Path))
            $fileContent.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse($a.ContentType)
            $form.Add($fileContent, 'file', $a.Name)
            $resp = $client.PostAsync($uploadApi, $form).GetAwaiter().GetResult()
            if (-not $resp.IsSuccessStatusCode) {
                Fail "Upload asset $($a.Name) failed: $($resp.StatusCode) $($resp.Content.ReadAsStringAsync().Result)"
            }
        }
    } finally { $client.Dispose() }
    Ok "Published: $($rel.html_url)"
}

Write-Host ""
Write-Host "=== Done ===" -ForegroundColor Green
Write-Host "  Version    $Version"
Write-Host "  Tag        $Tag"
foreach ($a in $assets) {
    Write-Host "  Artifact   dist/$($a.Name)  ($($a.Size), sha256=$($a.Sha256))"
}
Write-Host "  Remote     origin ($platform)"