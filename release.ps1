param(
    [string]$Repo = $env:GITHUB_REPOSITORY,
    [string]$Notes = "",
    # 触发本次发布的 tag；CI 里由 workflow 传进来，本地留空表示不校验
    [string]$Tag = $env:GITHUB_REF_NAME,
    # update.json 的 minVersion；留空则用当前版本号
    [string]$MinVersion = "",
    [ValidateSet("stable", "beta")]
    [string]$Channel = "stable",
    [string]$Runtime = "win-x64",
    # 默认多文件发布：单文件自解压在 longPathAware + 非 ASCII 用户目录下会创建解压目录失败。
    # 要回退旧的单文件形态就加 -SingleFile。
    [switch]$SingleFile,
    # 上一版的 files.json；传了就据此生成 delete.txt（新版本删掉的文件清单）
    [string]$PreviousFiles = "",
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

[xml]$props = Get-Content (Join-Path $root "Directory.Build.props")
$version = ($props.Project.PropertyGroup | Where-Object { $_.Version } | Select-Object -First 1).Version
if ([string]::IsNullOrWhiteSpace($version)) {
    throw "Directory.Build.props is missing Version"
}

if ($Tag -and $Tag -ne "v$version") {
    throw "Tag $Tag does not match project version v$version"
}

if (-not $SkipTests) {
    Write-Host "Running tests..."
    dotnet test "tests\Lx.Tests\Lx.Tests.csproj" -c Release --nologo
    if ($LASTEXITCODE -ne 0) {
        throw "Tests failed"
    }
}

# 先不打包：删除清单要写进发布目录，然后再压 zip
& (Join-Path $root "publish.ps1") -Runtime $Runtime -MultiFile:(-not $SingleFile) -NoZip
if ($LASTEXITCODE -ne 0) {
    throw "publish.ps1 failed"
}

$slug = "Lx-yulin-carp"
$out = Join-Path $root "dist\$slug-$version-$Runtime"
if (-not (Test-Path $out)) {
    throw "publish.ps1 did not create $out"
}

# 上一版有、这一版没有的文件：写进 delete.txt，客户端替换时先备份再删
$deleteList = Join-Path $out "delete.txt"
if (Test-Path -LiteralPath $deleteList) {
    Remove-Item -LiteralPath $deleteList -Force
}
if (-not [string]::IsNullOrWhiteSpace($PreviousFiles) -and (Test-Path -LiteralPath $PreviousFiles)) {
    $prev = Get-Content -LiteralPath $PreviousFiles -Raw | ConvertFrom-Json
    if ($prev -and $prev.files) {
        $prevPaths = @($prev.files | ForEach-Object { $_.path })
        $nowPaths = @(
            Get-ChildItem -LiteralPath $out -Recurse -File |
                Where-Object { $_.Name -ne 'delete.txt' } |
                ForEach-Object { $_.FullName.Substring($out.Length).TrimStart('\', '/').Replace('\', '/') }
        )
        $removed = @($prevPaths | Where-Object { $nowPaths -notcontains $_ })
        if ($removed.Count -gt 0) {
            [System.IO.File]::WriteAllText($deleteList, (($removed -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
            Write-Host "delete.txt: $($removed.Count) files removed vs previous release"
        }
    }
}

# 打包（含 delete.txt）
$zip = "$out.zip"
if (Test-Path -LiteralPath $zip) {
    Remove-Item -LiteralPath $zip -Force
}
Compress-Archive -Path (Join-Path $out "*") -DestinationPath $zip -Force

$setup = Join-Path $root "dist\Lx-yulin-carp-$version-Setup.exe"
Write-Host "Building Setup.exe..."
dotnet build "tools\Lx.Setup\Lx.Setup.csproj" -c Release --nologo "-p:PayloadZip=$zip"
if ($LASTEXITCODE -ne 0) {
    throw "Setup build failed"
}
# 优先按"当前版本"精确找；找不到再退回最新的 *-Setup.exe
$setupOutDir = Join-Path $root "tools\Lx.Setup\bin\Release\net48"
$builtSetup = Get-Item (Join-Path $setupOutDir "Lx-yulin-carp-$version-Setup.exe") -ErrorAction SilentlyContinue
if (-not $builtSetup) {
    $builtSetup = Get-ChildItem $setupOutDir -Filter "*-Setup.exe" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}
if (-not $builtSetup) {
    throw "Setup.exe 没有产出（tools\Lx.Setup\bin\Release\net48 下找不到 *-Setup.exe）"
}
Copy-Item -LiteralPath $builtSetup.FullName -Destination $setup -Force

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
if (-not $Repo -or -not $Repo.Contains("/")) {
    Write-Warning "没有传 -Repo：update.json 的 url 会是占位地址，只适合本地测试"
}

$baseUrl = if ($Repo -and $Repo.Contains("/")) {
    "https://github.com/$Repo/releases/download/v$version"
} else {
    "https://example.invalid/Lx/releases/download/v$version"
}
$assetName = "$slug-$version-$Runtime.zip"

if ([string]::IsNullOrWhiteSpace($Notes)) {
    $Notes = "Lx yulin carp v$version 更新（详见 RELEASE.md）"
}

$manifestName = if ($Channel -eq "beta") { "update-beta.json" } else { "update.json" }
$filesName = if ($Channel -eq "beta") { "files-beta.json" } else { "files.json" }

# 差量更新清单：发布目录里每个文件的相对路径 + sha256 + 大小。
# 客户端拿它和本地文件比对，只下变化的那些；没有这份清单就退回整包。
$publishDir = $out
$fileEntries = @(
    Get-ChildItem -LiteralPath $publishDir -Recurse -File |
        Where-Object { $_.Name -ne 'delete.txt' } |
        Sort-Object FullName | ForEach-Object {
        [ordered]@{
            # PS 5.1 的 .NET Framework 没有 Path.GetRelativePath，手动截断
            path = $_.FullName.Substring($publishDir.Length).TrimStart('\', '/').Replace('\', '/')
            sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash.ToLowerInvariant()
            size = $_.Length
        }
    }
)
$filesManifest = [ordered]@{ version = $version; files = $fileEntries } | ConvertTo-Json -Depth 6
$filesPath = Join-Path $root "dist\$filesName"
[System.IO.File]::WriteAllText($filesPath, $filesManifest, [System.Text.UTF8Encoding]::new($false))
$effectiveMinVersion = if ([string]::IsNullOrWhiteSpace($MinVersion)) { $version } else { $MinVersion }

$manifest = [ordered]@{
    version = $version
    url = "$baseUrl/$assetName"
    sha256 = $hash
    notes = $Notes
    minVersion = $effectiveMinVersion
    channel = $Channel
    files = "$baseUrl/$filesName"
} | ConvertTo-Json -Depth 5

$manifestPath = Join-Path $root "dist\$manifestName"
[System.IO.File]::WriteAllText($manifestPath, $manifest, [System.Text.UTF8Encoding]::new($false))

Write-Host "Version: $version"
Write-Host "ZIP: $zip"
Write-Host "SETUP: $setup"
Write-Host "SHA256: $hash"
Write-Host "Manifest: $manifestPath"
Write-Host "Files: $filesPath（$($fileEntries.Count) 个文件）"

# 发布页附一份校验清单：玩家下完可以直接 certutil/Get-FileHash 对一下。
# 包含 zip、Setup、update.json、files.json，以及本地构建过的 APK（CI 不构建 APK，没有就跳过）。
$checksumFiles = @($zip, $setup, $manifestPath, $filesPath)
$apk = Get-ChildItem (Join-Path $root "dist") -Filter "$slug-remote-$version.apk" -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($apk) {
    $checksumFiles += $apk.FullName
}

$lines = foreach ($file in $checksumFiles) {
    if (Test-Path -LiteralPath $file) {
        $fileHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant()
        "{0}  {1}" -f $fileHash, (Split-Path $file -Leaf)
    }
}

$checksumPath = Join-Path $root "dist\sha256.txt"
[System.IO.File]::WriteAllText($checksumPath, (($lines -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
Write-Host "Checksums: $checksumPath"