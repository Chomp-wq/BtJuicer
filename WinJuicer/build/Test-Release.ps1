<#
.SYNOPSIS
    Downloads what has just been published as anybody would, and checks that the launcher is
    the one of this version and that its zip is the one it expects. Throws if it is not.

.DESCRIPTION
    Nothing it downloads is run. Several tries: GitHub may take a while to serve the new files.
#>
param(
    [Parameter(Mandatory)][string]$Version,
    [string]$LauncherUrl,
    [int]$Tries = 6,
    [int]$PauseSec = 20,
    # Downloads a URL to a file; the tests pass their own.
    [scriptblock]$Get = { param([string]$Url, [string]$File) Invoke-WebRequest -Uri $Url -OutFile $File -UseBasicParsing -TimeoutSec 120 }
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Version.ps1')
if (-not $LauncherUrl) { $LauncherUrl = $script:ReleaseLauncherUrl }

function Test-ReleaseDownload {
    param([string]$Url, [string]$Version, [string]$Folder, [scriptblock]$Get)
    $launcher = Join-Path $Folder 'winjuicer.ps1'
    & $Get $Url $launcher
    $text = [IO.File]::ReadAllText($launcher)
    $live = ConvertFrom-JuicerLauncherVersion $text
    if ($live -ne $Version) { throw "el arrancador publicado es el de la versión $live, y se esperaba la $Version" }
    $m = [regex]::Match($text, "-Source '(?<url>https://[^']+)' -Sha256 '(?<hash>[0-9A-Fa-f]{64})'")
    if (-not $m.Success) { throw 'el arrancador publicado no dice qué zip descarga' }
    # Its own zip, and the one offered to download by hand.
    foreach ($zipUrl in $m.Groups['url'].Value, ($Url -replace '[^/]+$', 'WinJuicer.zip')) {
        $zip = Join-Path $Folder 'zip'
        & $Get $zipUrl $zip
        $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if ($hash -ne $m.Groups['hash'].Value) { throw "$zipUrl no es el zip que espera el arrancador (SHA256 $hash)" }
    }
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('wj-comprobar-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    for ($n = 1; ; $n++) {
        try {
            Test-ReleaseDownload $LauncherUrl $Version $work $Get
            Write-Host "Lo publicado es la $Version, y su zip coincide."
            break
        } catch {
            if ($n -ge $Tries) { throw "Lo publicado no está bien: $_" }
            Write-Host "Intento ${n}: $_. Otra vez en $PauseSec s."
            Start-Sleep -Seconds $PauseSec
        }
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
