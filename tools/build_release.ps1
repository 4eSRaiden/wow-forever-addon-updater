param([string]$OutDir)
$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
$null = New-Item -ItemType Directory -Force $OutDir
$dest = (Resolve-Path -LiteralPath $OutDir).Path
Push-Location $root
try {
    cargo test --release --locked
    if ($LASTEXITCODE) { throw 'Tests failed' }
    cargo build --release --locked
    if ($LASTEXITCODE) { throw 'Build failed' }
    $platform = ((rustc -vV | Select-String '^host: ').Line -replace '^host: ', '').Trim()
    if ($platform -notlike 'x86_64-pc-windows-*') { throw 'Windows x64 host required' }
    $metadata = cargo metadata --format-version 1 --locked --filter-platform $platform | Out-String | ConvertFrom-Json
    if ($LASTEXITCODE) { throw 'Cargo metadata failed' }
    $name = 'WoW-Forever-Addon-Updater.exe'
    $source = Join-Path $metadata.target_directory "release\$name"
    $exe = Join-Path $dest $name
    Copy-Item -LiteralPath $source -Destination $exe -Force
    $sum = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path $dest 'SHA256SUMS.txt'), "$sum  $name`n", [Text.Encoding]::ASCII)
    $text = [Text.StringBuilder]::new()
    [void]$text.AppendLine('Third-party components used by the Rust build (including build tools).')
    foreach ($pkg in ($metadata.packages | Where-Object source | Sort-Object name, version)) {
        [void]$text.AppendLine("`n--- $($pkg.name) $($pkg.version) | $($pkg.license) ---")
        [void]$text.AppendLine("https://crates.io/crates/$($pkg.name)/$($pkg.version)")
        $folder = (Get-Item -LiteralPath $pkg.manifest_path).Directory.FullName
        $files = @(Get-ChildItem -LiteralPath $folder -File | Where-Object Name -Match '^(license|licence|copying|notice|copyright)($|[.-])')
        if ($pkg.license_file) { $files += Get-Item -LiteralPath (Join-Path $folder $pkg.license_file) }
        foreach ($f in ($files | Sort-Object FullName -Unique)) {
            [void]$text.AppendLine([IO.File]::ReadAllText($f.FullName))
        }
    }
    [void]$text.AppendLine('Rust standard library and toolchain notices: https://www.rust-lang.org/policies/licenses')
    [IO.File]::WriteAllText((Join-Path $dest 'THIRD-PARTY-NOTICES.txt'), $text.ToString(), [Text.UTF8Encoding]::new($false))
    Write-Output "Built $exe ($sum)"
} finally { Pop-Location }
