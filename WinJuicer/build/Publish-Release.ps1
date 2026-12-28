<#
.SYNOPSIS
    Publishes what Build-Release.ps1 left in Dist in the release «winjuicer», the one
    everybody downloads from.

.DESCRIPTION
    Only the CI runs it, and only on main (job «publicar»): it cannot be tried by hand, so
    everything it asks of GitHub goes through Gh, and tests/Distribucion.Tests.ps1 runs it
    whole against a made-up release.

    The order is what matters. At every moment, and if any step fails, the launcher that is
    published has to find its own zip:
      1. WinJuicer-<version>.zip      nobody asks for it yet
      2. winjuicer-<version>.ps1      the way back to this version
      3. winjuicer.ps1                from here on, everybody gets the new version
      4. WinJuicer.zip                the same zip, for whoever downloads it by hand
    WinJuicer.zip goes after the launcher because the launchers published until December 2026
    download that one and check it against the SHA256 they carry: changed before them, the
    one-line command would answer «La descarga no coincide» until step 3, or for good if step 3
    failed. The new launchers never look at it.

    Then what is only information (the tag, the title and the notes) and the cleanup: a
    failure there is a warning, because the version is already out.
#>
param(
    [Parameter(Mandatory)][string]$Dist,
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$Repository,
    [Parameter(Mandatory)][string]$Commit,
    [string]$Tag = 'winjuicer',
    [int]$Keep = 10,
    [int]$PauseSec = 10,
    # One call to GitHub's command line, with its arguments: returns what it prints, throws if it fails.
    [scriptblock]$Gh = {
        param([string[]]$Arguments)
        $out = & gh @Arguments
        if ($LASTEXITCODE -ne 0) { throw "gh $($Arguments[0..2] -join ' '): código $LASTEXITCODE" }
        $out
    }
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src/Version.ps1')

# The network of the CI fails now and then: it insists.
function Invoke-ReleaseCall {
    param([scriptblock]$Call, [string[]]$Arguments, [int]$PauseSec)
    for ($n = 1; ; $n++) {
        try { return (& $Call $Arguments) } catch {
            if ($n -ge 3) { throw }
            Write-Host "Intento $n sin éxito ($_). Otra vez en $PauseSec s."
            Start-Sleep -Seconds $PauseSec
        }
    }
}

# What a release holds, apart from its version: the files of its zip and the code of its launcher.
# Two with the same fingerprint are the same Win Juicer.
function Get-ReleaseFingerprint {
    param([string]$Zip, [string]$Launcher)
    Add-Type -AssemblyName 'System.IO.Compression', 'System.IO.Compression.FileSystem'
    $sha = [Security.Cryptography.SHA256]::Create()
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $lines = @(foreach ($e in $archive.Entries) {
                if ($e.FullName -eq 'version.txt') { continue }
                $stream = $e.Open()
                try { '{0} {1}' -f $e.FullName, [BitConverter]::ToString($sha.ComputeHash($stream)) } finally { $stream.Dispose() }
            })
    } finally {
        $archive.Dispose()
        $sha.Dispose()
    }
    # Its last line is the call, with the version, the zip and the hash.
    $code = @([IO.File]::ReadAllLines($Launcher) | Where-Object { $_ -notlike 'Start-WinJuicerOneLine *' })
    (@($lines | Sort-Object) + $code) -join "`n"
}

# The assets of versions older than the Keep newest ones.
function Select-ReleaseOldAsset {
    param([string[]]$Names, [int]$Keep)
    $known = @(foreach ($n in $Names) {
            $m = [regex]::Match($n, '^winjuicer-(\d+(?:\.\d+){3})\.(?:zip|ps1)$', 'IgnoreCase')
            if ($m.Success) { @{ Name = $n; Version = $m.Groups[1].Value } }
        })
    $newest = @($known | ForEach-Object { $_.Version } | Select-Object -Unique | Sort-Object { [version]$_ } -Descending | Select-Object -First $Keep)
    @($known | Where-Object { $newest -notcontains $_.Version } | ForEach-Object { $_.Name })
}

$number = ConvertTo-JuicerVersionNumber $Version
if ($null -eq $number -or $number.Revision -lt 1) { throw "Para publicar hace falta una versión con número (año.mes.día.ejecución): $Version" }
$assets = @{
    VersionZip = Join-Path $Dist "WinJuicer-$Version.zip"
    VersionLauncher = Join-Path $Dist "winjuicer-$Version.ps1"
    Launcher = Join-Path $Dist 'winjuicer.ps1'
    Zip = Join-Path $Dist 'WinJuicer.zip'
}
foreach ($f in $assets.Values) { if (-not (Test-Path -LiteralPath $f)) { throw "Falta $f" } }

$news = @(ConvertFrom-JuicerNews ([IO.File]::ReadAllText((Join-Path $root 'NOVEDADES.md'), [Text.Encoding]::UTF8)))[0]
if (@($news.Lines | Where-Object { $_ -match 'se completa al final' }).Count -gt 0) { throw 'La primera entrada de NOVEDADES.md está sin escribir.' }
$base = "https://github.com/$Repository/releases/download/$Tag"
$title = "Win Juicer: $(Format-JuicerVersion $Version)"
$notes = @(
    '**Para abrirlo**, en PowerShell:'
    ''
    '```'
    "irm $base/winjuicer.ps1 | iex"
    '```'
    ''
    'O descarga `WinJuicer.zip`, **extráelo entero** (clic derecho, «Extraer todo») y haz doble clic en `WinJuicer.cmd`.'
    ''
    "## Novedades del $($news.Title)"
    ''
    @($news.Lines | ForEach-Object { "- $_" })
    ''
    '## Volver a una versión anterior'
    ''
    'Cada versión reciente sigue aquí con su número, entre los archivos de abajo. Para abrir una en concreto, pon su nombre en la orden; por ejemplo, esta:'
    ''
    '```'
    "irm $base/winjuicer-$Version.ps1 | iex"
    '```'
    ''
    "Versión $Version, commit $Commit."
) -join "`n"

$work = Join-Path ([IO.Path]::GetTempPath()) ('wj-publicar-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $notesFile = Join-Path $work 'notas.md'
    [IO.File]::WriteAllText($notesFile, $notes, (New-Object Text.UTF8Encoding $false))

    # Without the release (the first time) the next call fails; if it was only the network, creating
    # it fails too, because it exists, and nothing is published.
    $exists = $true
    try { [void](& $Gh @('api', "repos/$Repository/releases/tags/$Tag")) } catch { $exists = $false }
    if (-not $exists) {
        [void](& $Gh @('release', 'create', $Tag, '--repo', $Repository, '--target', $Commit, '--prerelease', '--title', $title, '--notes-file', $notesFile))
    }

    # What people have now. Without its launcher or its zip (a publish cut halfway), there is nothing to compare.
    $old = Join-Path $work 'publicado'
    New-Item -ItemType Directory -Path $old | Out-Null
    try {
        [void](& $Gh @('release', 'download', $Tag, '--repo', $Repository, '--dir', $old, '--pattern', 'winjuicer.ps1', '--pattern', 'WinJuicer.zip'))
    } catch {
        Write-Host "No se pudo descargar lo publicado hasta ahora: $_"
    }
    $oldLauncher = Join-Path $old 'winjuicer.ps1'
    $oldZip = Join-Path $old 'WinJuicer.zip'
    if (Test-Path -LiteralPath $oldLauncher) {
        $published = ConvertFrom-JuicerLauncherVersion ([IO.File]::ReadAllText($oldLauncher))
        $live = ConvertTo-JuicerVersionNumber $published
        # By the number of the run, not by the date: the job of an older commit run again another day
        # would have a later date. (That number starts again from 1 if the workflow file is renamed.)
        if ($live -and $live.Revision -gt $number.Revision) {
            Write-Host "::notice::Ya hay publicada una versión posterior ($published): esta ($Version) no se publica."
            return [pscustomobject]@{ Published = $false; Version = $published; Reason = 'Posterior' }
        }
        # Nothing new for whoever uses it (only tests, or this workflow): publishing would tell
        # everybody that there is a new version. The same run again does finish what it left halfway.
        if ((Test-Path -LiteralPath $oldZip) -and -not ($live -and $live.Revision -eq $number.Revision) -and
            (Get-ReleaseFingerprint $oldZip $oldLauncher) -ceq (Get-ReleaseFingerprint $assets.Zip $assets.Launcher)) {
            Write-Host "::notice::Lo publicado ($published) es lo mismo: no se publica otra vez."
            return [pscustomobject]@{ Published = $false; Version = $published; Reason = 'Igual' }
        }
    }

    foreach ($which in 'VersionZip', 'VersionLauncher', 'Launcher', 'Zip') {
        Write-Host "Subiendo $(Split-Path -Leaf $assets[$which])"
        [void](Invoke-ReleaseCall $Gh @('release', 'upload', $Tag, $assets[$which], '--repo', $Repository, '--clobber') $PauseSec)
    }

    # «Source code» on the page of the release is what the tag points to.
    try {
        [void](Invoke-ReleaseCall $Gh @('api', '--method', 'PATCH', "repos/$Repository/git/refs/tags/$Tag", '-f', "sha=$Commit", '-F', 'force=true') $PauseSec)
    } catch {
        Write-Host "::warning::La etiqueta $Tag sigue en un commit anterior: $_"
    }
    try {
        [void](Invoke-ReleaseCall $Gh @('release', 'edit', $Tag, '--repo', $Repository, '--title', $title, '--notes-file', $notesFile) $PauseSec)
    } catch {
        Write-Host "::warning::El título y las notas de la release son los de antes: $_"
    }
    try {
        $id = [string]@(& $Gh @('api', "repos/$Repository/releases/tags/$Tag", '--jq', '.id'))[0]
        $names = @(& $Gh @('api', "repos/$Repository/releases/$id/assets?per_page=100", '--jq', '.[].name'))
        foreach ($n in @(Select-ReleaseOldAsset $names $Keep)) {
            Write-Host "Borrando $n, de una versión antigua"
            [void](& $Gh @('release', 'delete-asset', $Tag, $n, '--repo', $Repository, '--yes'))
        }
    } catch {
        Write-Host "::warning::Quedan archivos de versiones antiguas sin borrar: $_"
    }
    [pscustomobject]@{ Published = $true; Version = $Version; Reason = '' }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
