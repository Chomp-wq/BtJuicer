<#
.SYNOPSIS
    Builds what the one-line launcher downloads: WinJuicer-<version>.zip, and
    winjuicer.ps1 with the name of that zip and its SHA256 inside.

.DESCRIPTION
    The same two files are also left with the other name: WinJuicer.zip (what the
    page of the release offers, and what older launchers download) and
    winjuicer-<version>.ps1 (the way back to this version). Publish-Release.ps1
    uploads the four of them.
#>
param(
    [string]$Out = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'),
    [string]$Version = 'dev'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ($Version -notmatch '^[\w\.\-]+$') { throw "Versión no válida: $Version" }
if (-not (Test-Path -LiteralPath $Out)) { New-Item -ItemType Directory -Path $Out | Out-Null }
$Out = (Resolve-Path -LiteralPath $Out).ProviderPath

# What the app shows as «Novedades» and the release as its notes: a version that says nothing is a slip.
. (Join-Path $root 'src/Version.ps1')
$news = @(ConvertFrom-JuicerNews ([IO.File]::ReadAllText((Join-Path $root 'NOVEDADES.md'), [Text.Encoding]::UTF8)))
if ($news.Count -eq 0 -or @($news[0].Lines).Count -eq 0) { throw 'NOVEDADES.md no dice nada de la última versión: escribe al menos una línea en su primera entrada.' }

# What the tool needs to run, and nothing else: no tests, no build.
$files = @('WinJuicer.cmd', 'WinJuicer.ps1', 'WinJuicer.psm1', 'README.md', 'NOVEDADES.md') +
    @(Get-ChildItem -LiteralPath (Join-Path $root 'src') -Filter '*.ps1' -File | Sort-Object Name | ForEach-Object { 'src/' + $_.Name })

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$zip = Join-Path $Out 'WinJuicer.zip'
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in $files) {
        # Forward slashes: what every unzipper, Expand-Archive in 5.1 included, expects.
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $root $f), $f)
    }
    # How the copy knows which version it is, to tell when there is a newer one.
    $w = New-Object IO.StreamWriter ($archive.CreateEntry('version.txt').Open()), (New-Object Text.ASCIIEncoding)
    try { $w.Write($Version) } finally { $w.Dispose() }
} finally {
    $archive.Dispose()
}

$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
# Each launcher downloads the zip that carries its own version, never a name whose content changes:
# publishing the next one cannot leave a launcher with somebody else's zip.
$zipName = "WinJuicer-$Version.zip"
Copy-Item -LiteralPath $zip -Destination (Join-Path $Out $zipName) -Force
$template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'winjuicer.ps1.in'))
$text = $template.Replace('__SHA256__', $hash).Replace('__VERSION__', $Version).Replace('__ZIP__', $zipName)
$launcher = Join-Path $Out 'winjuicer.ps1'
$pinned = Join-Path $Out "winjuicer-$Version.ps1"
foreach ($f in $launcher, $pinned) { [IO.File]::WriteAllText($f, $text, (New-Object Text.ASCIIEncoding)) }
[pscustomobject]@{
    Zip = $zip; VersionZip = (Join-Path $Out $zipName); Launcher = $launcher; VersionLauncher = $pinned
    Sha256 = $hash; Files = $files.Count + 1
}
