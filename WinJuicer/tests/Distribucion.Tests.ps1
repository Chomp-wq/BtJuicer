# How Win Juicer reaches people and leaves their PC: version numbers and news, what the release
# holds and in which order it is published, the copy in Program Files, the window without a console,
# and uninstalling. GitHub is a made-up one, and every folder is inside TestDrive; only the last test
# of the console opens the real window, and only where WINJUICER_PRUEBAS_REALES says so.

BeforeDiscovery {
    $script:DistWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    $script:DistReal = $false
    if ($script:DistWindows -and $env:WINJUICER_PRUEBAS_REALES -eq '1') {
        $distPrincipal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
        $script:DistReal = $distPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:DistMod = Get-Module WinJuicer
    $script:DistRoot = Split-Path -Parent $PSScriptRoot

    # WinJuicer.ps1 cannot be loaded without running it: its functions, from its syntax tree.
    $script:DistMain = Join-Path $script:DistRoot 'WinJuicer.ps1'
    $script:DistAst = [System.Management.Automation.Language.Parser]::ParseFile($script:DistMain, [ref]$null, [ref]$null)
    foreach ($distFn in 'ConvertTo-JuicerCommandLineArgument', 'Get-JuicerRelaunchArguments', 'Get-JuicerHeadlessWindowCommand', 'Get-JuicerWindowWait', 'Open-JuicerHeadlessWindow', 'Repair-JuicerSourceFolder') {
        $distFound = $script:DistAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $distFn }, $true)
        . ([scriptblock]::Create($distFound.Extent.Text))
    }

    # What is built and published, in a folder of its own, so that the news and the files can be the test's.
    function New-DistTree {
        param([string]$Path, [string[]]$News = @('# Novedades', '', '## 28 de diciembre de 2026', '', '- Una cosa nueva.'))
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        foreach ($i in 'src', 'build') { Copy-Item -LiteralPath (Join-Path $script:DistRoot $i) -Destination $Path -Recurse }
        foreach ($i in 'WinJuicer.cmd', 'WinJuicer.ps1', 'WinJuicer.psm1', 'README.md') { Copy-Item -LiteralPath (Join-Path $script:DistRoot $i) -Destination $Path }
        [IO.File]::WriteAllText((Join-Path $Path 'NOVEDADES.md'), ($News -join "`n"), (New-Object Text.UTF8Encoding $false))
        $Path
    }

    # A GitHub release in a folder: answers the calls Publish-Release.ps1 makes and writes them down.
    # Fail: patterns of the calls that do not work.
    function New-DistRelease {
        param([string]$Path, [string[]]$Fail = @(), [switch]$Missing)
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        $remote = @{ Path = $Path; Exists = -not $Missing; Fail = $Fail; Log = New-Object System.Collections.ArrayList; Title = ''; Notes = '' }
        $remote.Gh = {
            param([string[]]$Arguments)
            $line = $Arguments -join ' '
            [void]$remote.Log.Add($line)
            foreach ($f in $remote.Fail) { if ($line -match $f) { throw "fallo de red ($f)" } }
            $after = { param($Name) $k = [array]::IndexOf($Arguments, $Name); if ($k -ge 0) { $Arguments[$k + 1] } }
            switch -Regex ($line) {
                '^api --method PATCH' { return }
                '^api repos/\S+/releases/tags/' { if (-not $remote.Exists) { throw 'HTTP 404' }; return '77' }
                '^api repos/\S+/releases/77/assets' { return @(Get-ChildItem -LiteralPath $remote.Path -File | ForEach-Object { $_.Name }) }
                '^release create ' { $remote.Exists = $true; return }
                '^release download ' {
                    $to = & $after '--dir'
                    $got = @(Get-ChildItem -LiteralPath $remote.Path -File | Where-Object { $_.Name -cmatch '^(winjuicer\.ps1|WinJuicer\.zip)$' })
                    if ($got.Count -eq 0) { throw 'no assets match the file pattern' }
                    foreach ($g in $got) { Copy-Item -LiteralPath $g.FullName -Destination $to }
                    return
                }
                '^release upload ' { Copy-Item -LiteralPath $Arguments[3] -Destination $remote.Path -Force; return }
                '^release edit ' { $remote.Title = & $after '--title'; $remote.Notes = [IO.File]::ReadAllText((& $after '--notes-file')); return }
                '^release delete-asset ' { Remove-Item -LiteralPath (Join-Path $remote.Path $Arguments[3]); return }
                default { throw "llamada inesperada: $line" }
            }
        }.GetNewClosure()
        $remote
    }

    # Builds that version from the tree and publishes it. Returns what Publish-Release.ps1 returns.
    function Publish-Dist {
        param([string]$Tree, [string]$Version, [hashtable]$Release)
        $dist = Join-Path $TestDrive ('dist-' + [guid]::NewGuid().ToString('N'))
        [void](& (Join-Path $Tree 'build/Build-Release.ps1') -Out $dist -Version $Version)
        & (Join-Path $Tree 'build/Publish-Release.ps1') -Dist $dist -Version $Version -Repository 'alguien/repo' -Commit ('c' * 40) -PauseSec 0 -Gh $Release.Gh 6>$null
    }

    function Get-DistUploads {
        param([hashtable]$Release)
        @($Release.Log | Where-Object { $_ -like 'release upload *' } | ForEach-Object { [regex]::Match($_, '([^\\/ ]+) --repo').Groups[1].Value })
    }

    function Get-DistHash {
        param([string]$Path)
        $hash = Get-FileHash -LiteralPath $Path -Algorithm SHA256
        $hash.Hash
    }

    # A small Win Juicer on disk: a module that loads two files, with Mark written in them.
    function New-DistCopy {
        param([string]$Path, [string]$Version, [string]$Mark)
        New-Item -ItemType Directory -Path (Join-Path $Path 'src') -Force | Out-Null
        $module = 'foreach ($file in ''Uno'', ''Shield'',', '    ''Dos'') { }', "# $Mark"
        [IO.File]::WriteAllText((Join-Path $Path 'WinJuicer.psm1'), ($module -join "`n"))
        foreach ($f in 'WinJuicer.ps1', 'WinJuicer.cmd', 'README.md', 'src/Uno.ps1', 'src/Shield.ps1', 'src/Dos.ps1') { [IO.File]::WriteAllText((Join-Path $Path $f), "# $Mark") }
        if ($Version) { [IO.File]::WriteAllText((Join-Path $Path 'version.txt'), $Version) }
    }
}

AfterAll { Remove-Item -LiteralPath $env:WINJUICER_HOME -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Versiones' {
    It '<A> frente a <B>: <Newer>' -ForEach @(
        @{ A = '2026.12.28.151'; B = '2026.12.28.150'; Newer = $true }
        @{ A = '2026.12.28.150'; B = '2026.12.28.151'; Newer = $false }
        @{ A = '2026.12.28.150'; B = '2026.12.28.150'; Newer = $false }
        # As numbers, not as text: 10 comes after 9.
        @{ A = '2026.10.1.99'; B = '2026.9.30.98'; Newer = $true }
        @{ A = '2027.1.1.200'; B = '2026.12.31.199'; Newer = $true }
        # Releases used to be named after a git SHA: any of them is older than one with a number.
        @{ A = '2026.12.28.150'; B = '9cec6a1'; Newer = $true }
        @{ A = '9cec6a1'; B = '2026.12.28.150'; Newer = $false }
        @{ A = '1234567'; B = '2026.12.28.150'; Newer = $false }
        @{ A = '9cec6a1'; B = 'abc1234'; Newer = $null }
        # A development copy has none.
        @{ A = '2026.12.28.150'; B = ''; Newer = $true }
        @{ A = ''; B = ''; Newer = $null }
    ) {
        Test-JuicerNewerVersion $A $B | Should -Be $Newer
    }

    It 'se dice con su fecha, no con un número' {
        Format-JuicerVersion '2026.12.28.150' | Should -Be 'versión del 28 de diciembre de 2026'
        Format-JuicerVersion '9cec6a1' | Should -Be 'versión 9cec6a1'
        Format-JuicerVersion '2026.13.40.1' | Should -Be 'versión 2026.13.40.1'
        Format-JuicerVersion '' | Should -Be 'copia de desarrollo'
        Format-JuicerVersion 'dev' | Should -Be 'copia de desarrollo'
    }

    Context 'aviso de versión nueva' {
        BeforeEach { $script:DistNoCheck = $env:WINJUICER_SIN_COMPROBAR; $env:WINJUICER_SIN_COMPROBAR = $null }
        AfterEach { $env:WINJUICER_SIN_COMPROBAR = $script:DistNoCheck }

        It 'quien tiene una copia más nueva que la publicada no recibe el aviso de «versión nueva»' {
            Get-JuicerUpdateNotice -Local '2026.12.28.151' -Latest { '2026.12.27.150' } | Should -BeNullOrEmpty
            Get-JuicerUpdateNotice -Local '2026.12.28.151' -Latest { 'abc1234' } | Should -BeNullOrEmpty
            Get-JuicerUpdateNotice -Local '2026.12.28.151' -Latest { '2026.12.28.151' } | Should -BeNullOrEmpty
        }

        It 'quien tiene una anterior, también las de antes con un SHA, lo recibe con la fecha' {
            $n = Get-JuicerUpdateNotice -Local '9cec6a1' -Latest { '2026.12.28.150' }
            $n.Text | Should -Be 'Hay una versión nueva de Win Juicer, del 28 de diciembre de 2026.'
            $n.Detail | Should -Be 'Publicada: 2026.12.28.150. La tuya: 9cec6a1.'
            $n.Command | Should -BeLike 'irm https://*/winjuicer.ps1 | iex'
            (Get-JuicerUpdateNotice -Local '2026.12.28.150' -Latest { '2026.12.28.152' }).Text | Should -BeLike '*del mismo día que la tuya*'
            (Get-JuicerUpdateNotice -Local '9cec6a1' -Latest { 'abc1234' }).Text | Should -Be 'Hay otra versión de Win Juicer publicada.'
        }
    }
}

Describe 'Novedades' {
    BeforeAll {
        $text = @(
            '# Novedades', '', 'Texto suelto que no es de nadie.', ''
            '## 28 de diciembre de 2026', '', '- **Una** cosa con `código` y [enlace](https://ejemplo.com).', '- Otra que sigue', '  en la línea de abajo.', ''
            '## 3 de noviembre de 2026', '* La vieja.', ''
            '## Antes', 'Sin fecha.', ''
        ) -join "`r`n"
        $script:DistNews = @(ConvertFrom-JuicerNews $text)
    }

    It 'lee cada entrada con su fecha y sus líneas, en texto normal' {
        $DistNews.Count | Should -Be 3
        $DistNews[0].Title | Should -Be '28 de diciembre de 2026'
        $DistNews[0].Date | Should -Be ([datetime]'2026-12-28')
        $DistNews[0].Lines | Should -Be @('Una cosa con código y enlace.', 'Otra que sigue en la línea de abajo.')
        $DistNews[1].Date | Should -Be ([datetime]'2026-11-03')
        $DistNews[2].Date | Should -BeNullOrEmpty
        $DistNews[2].Lines | Should -Be @('Sin fecha.')
        @(ConvertFrom-JuicerNews '').Count | Should -Be 0
    }

    It 'enseña sólo lo que no se ha visto, y a quien no ha visto ninguna, la última' {
        @(Select-JuicerUnseenNews $DistNews '28 de diciembre de 2026').Count | Should -Be 0
        @(Select-JuicerUnseenNews $DistNews 'Antes' | ForEach-Object { $_.Title }) | Should -Be @('28 de diciembre de 2026', '3 de noviembre de 2026')
        @(Select-JuicerUnseenNews $DistNews '' | ForEach-Object { $_.Title }) | Should -Be @('28 de diciembre de 2026')
        @(Select-JuicerUnseenNews $DistNews 'una que ya no está' | ForEach-Object { $_.Title }) | Should -Be @('28 de diciembre de 2026')
        @(Select-JuicerUnseenNews @() '').Count | Should -Be 0
    }

    It 'se escriben en líneas sueltas' {
        @(Format-JuicerNews $DistNews -Max 2) | Should -Be @('28 de diciembre de 2026', '· Una cosa con código y enlace.', '· Otra que sigue en la línea de abajo.', '', '3 de noviembre de 2026', '· La vieja.')
    }

    It 'las de este Win Juicer se leen: la primera tiene fecha y dice algo, y van de la más nueva a la más vieja' {
        $own = @(Get-JuicerNews $DistRoot)
        $own.Count | Should -BeGreaterThan 0
        $own[0].Date | Should -Not -BeNullOrEmpty
        @($own[0].Lines).Count | Should -BeGreaterThan 0
        # Publish-Release.ps1 refuses a draft: better known here, on the branch.
        @($own[0].Lines | Where-Object { $_ -match 'se completa al final' }) | Should -BeNullOrEmpty
        $dates = @($own | ForEach-Object { $_.Date })
        $dates | Should -Be @($dates | Sort-Object -Descending)
        @(Get-JuicerNews (Join-Path $TestDrive 'no-existe')).Count | Should -Be 0
    }

    It 'dos versiones del mismo día no se confunden: quien vio la segunda ve la tercera' {
        $own = @(Get-JuicerNews $DistRoot)
        # What somebody has seen is kept by its title: two alike and the newest would never be told.
        @($own | ForEach-Object { $_.Title } | Group-Object | Where-Object { $_.Count -gt 1 }) | Should -BeNullOrEmpty
        $new = @(Select-JuicerUnseenNews $own '28 de diciembre de 2026 (segunda versión)')
        @($new | ForEach-Object { $_.Title }) | Should -Contain '28 de diciembre de 2026 (tercera versión)'
        @($new | ForEach-Object { $_.Title }) | Should -Not -Contain '28 de diciembre de 2026 (segunda versión)'
        $third = @($new | Where-Object { $_.Title -eq '28 de diciembre de 2026 (tercera versión)' })[0]
        @($third.Lines).Count | Should -BeLessOrEqual 14
        $third.Lines[0] | Should -BeLike '*«Mi red»*'
    }

    It 'quien vio la última publicada ve la nueva, y sólo la nueva; cabe en una tarjeta' {
        $own = @(Get-JuicerNews $DistRoot)
        $titles = @($own | ForEach-Object { $_.Title })
        $titles | Should -Contain '29 de diciembre de 2026'
        $seen = @(Select-JuicerUnseenNews $own '28 de diciembre de 2026 (tercera versión)' | ForEach-Object { $_.Title })
        $seen | Should -Contain '29 de diciembre de 2026'
        $seen | Should -Not -Contain '28 de diciembre de 2026 (tercera versión)'
        @($own[0].Lines).Count | Should -BeLessOrEqual 14
    }
}

Describe 'Lo que se publica' {
    BeforeAll { $script:DistTree = New-DistTree (Join-Path $TestDrive 'arbol') }

    It 'cada arrancador descarga el zip de su versión, con su huella, y el zip lleva las novedades' {
        $out = Join-Path $TestDrive 'dist'
        $r = & (Join-Path $DistTree 'build/Build-Release.ps1') -Out $out -Version '2026.12.28.150'
        @(Get-ChildItem -LiteralPath $out | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('winjuicer.ps1', 'WinJuicer.zip', 'winjuicer-2026.12.28.150.ps1', 'WinJuicer-2026.12.28.150.zip' | Sort-Object)
        $text = [IO.File]::ReadAllText($r.Launcher)
        $text | Should -BeLike "*/releases/download/winjuicer/WinJuicer-2026.12.28.150.zip' -Sha256 '$($r.Sha256)' -Version '2026.12.28.150'*"
        $text | Should -Not -Match '__[A-Z0-9]+__'
        [IO.File]::ReadAllText($r.VersionLauncher) | Should -BeExactly $text
        Get-DistHash $r.VersionZip | Should -Be $r.Sha256
        Get-DistHash $r.Zip | Should -Be $r.Sha256
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($r.Zip)
        try { @($z.Entries | ForEach-Object { $_.FullName }) | Should -Contain 'NOVEDADES.md' } finally { $z.Dispose() }
    }

    It 'sin novedades escritas no hay versión' {
        $empty = New-DistTree (Join-Path $TestDrive 'arbol-vacio') @('# Novedades', '', '## 28 de diciembre de 2026', '', '## 1 de diciembre de 2026', '', '- Algo.')
        { & (Join-Path $empty 'build/Build-Release.ps1') -Out (Join-Path $TestDrive 'dist-vacio') -Version '2026.12.28.150' } | Should -Throw '*NOVEDADES.md*'
    }
}

Describe 'Publicar' {
    BeforeAll {
        $script:DistTree = New-DistTree (Join-Path $TestDrive 'arbol')
        # Today's: named after a SHA, and its launcher downloads WinJuicer.zip.
        $script:DistOldTree = New-DistTree (Join-Path $TestDrive 'arbol-viejo')
        [IO.File]::WriteAllText((Join-Path $DistOldTree 'README.md'), 'la de antes')
        $script:DistOldDist = Join-Path $TestDrive 'dist-viejo'
        [void](& (Join-Path $DistOldTree 'build/Build-Release.ps1') -Out $DistOldDist -Version 'abc1234')

        function New-DistOldRelease {
            param([string[]]$Fail = @())
            $rel = New-DistRelease (Join-Path $TestDrive ('remoto-' + [guid]::NewGuid().ToString('N'))) -Fail $Fail
            Copy-Item -LiteralPath (Join-Path $script:DistOldDist 'WinJuicer.zip') -Destination $rel.Path
            [IO.File]::WriteAllText((Join-Path $rel.Path 'winjuicer.ps1'), [IO.File]::ReadAllText((Join-Path $script:DistOldDist 'winjuicer.ps1')).Replace('WinJuicer-abc1234.zip', 'WinJuicer.zip'))
            $rel
        }

        # What anybody gets from the one-line command: whether its launcher finds the zip it expects.
        function Test-DistLauncher {
            param([hashtable]$Release, [string]$Name = 'winjuicer.ps1')
            $m = [regex]::Match([IO.File]::ReadAllText((Join-Path $Release.Path $Name)), "/([^/']+\.zip)' -Sha256 '([0-9A-F]{64})'")
            $zip = Join-Path $Release.Path $m.Groups[1].Value
            (Test-Path -LiteralPath $zip) -and (Get-DistHash $zip) -eq $m.Groups[2].Value
        }
    }

    It 'sube primero el zip con su número y por último el nombre de siempre, y cuenta qué hay de nuevo' {
        $rel = New-DistOldRelease
        Test-DistLauncher $rel | Should -BeTrue -Because 'es el punto de partida'
        $r = Publish-Dist $DistTree '2026.12.28.150' $rel
        $r.Published | Should -BeTrue
        Get-DistUploads $rel | Should -BeExactly @('WinJuicer-2026.12.28.150.zip', 'winjuicer-2026.12.28.150.ps1', 'winjuicer.ps1', 'WinJuicer.zip')
        Test-DistLauncher $rel | Should -BeTrue
        Test-DistLauncher $rel 'winjuicer-2026.12.28.150.ps1' | Should -BeTrue
        $rel.Title | Should -Be 'Win Juicer: versión del 28 de diciembre de 2026'
        $rel.Notes | Should -BeLike '*Una cosa nueva.*winjuicer-2026.12.28.150.ps1 | iex*'
        @($rel.Log | Where-Object { $_ -like 'api --method PATCH repos/alguien/repo/git/refs/tags/winjuicer*' -and $_ -like "*sha=$('c' * 40)*" }).Count | Should -Be 1
    }

    It 'si falla la subida de <Que>, la orden de una línea sigue funcionando' -ForEach @(
        @{ Que = 'el zip'; Fail = 'upload .*WinJuicer-2026\S*zip'; Now = 'abc1234' }
        @{ Que = 'el arrancador con número'; Fail = 'upload .*winjuicer-2026\S*ps1'; Now = 'abc1234' }
        @{ Que = 'el arrancador'; Fail = 'upload .*winjuicer\.ps1'; Now = 'abc1234' }
        @{ Que = 'el zip de siempre'; Fail = 'upload .*WinJuicer\.zip'; Now = '2026.12.28.150' }
    ) {
        $rel = New-DistOldRelease -Fail $Fail
        { Publish-Dist $DistTree '2026.12.28.150' $rel } | Should -Throw '*fallo de red*'
        # It insisted before giving up.
        @($rel.Log | Where-Object { $_ -match $Fail }).Count | Should -Be 3
        Test-DistLauncher $rel | Should -BeTrue
        ConvertFrom-JuicerLauncherVersion ([IO.File]::ReadAllText((Join-Path $rel.Path 'winjuicer.ps1'))) | Should -Be $Now
    }

    It 'una ejecución anterior que acaba tarde no pisa la versión posterior' {
        $rel = New-DistOldRelease
        [void](Publish-Dist $DistTree '2026.12.28.151' $rel)
        $rel.Log.Clear()
        # Even with a later date: a job of an old commit, run again the next day.
        $r = Publish-Dist $DistOldTree '2026.12.29.150' $rel
        $r.Published | Should -BeFalse
        $r.Reason | Should -Be 'Posterior'
        @(Get-DistUploads $rel).Count | Should -Be 0
        ConvertFrom-JuicerLauncherVersion ([IO.File]::ReadAllText((Join-Path $rel.Path 'winjuicer.ps1'))) | Should -Be '2026.12.28.151'
    }

    It 'un cambio que no llega al zip (pruebas, este trabajo) no saca versión; uno que sí llega, sí' {
        $tree = New-DistTree (Join-Path $TestDrive 'arbol-igual')
        $rel = New-DistOldRelease
        [void](Publish-Dist $tree '2026.12.28.150' $rel)
        $rel.Log.Clear()
        $r = Publish-Dist $tree '2026.12.28.151' $rel
        $r.Published | Should -BeFalse
        $r.Reason | Should -Be 'Igual'
        @(Get-DistUploads $rel).Count | Should -Be 0
        # The same run again (it was cut halfway) does finish the job.
        (Publish-Dist $tree '2026.12.28.150' $rel).Published | Should -BeTrue
        @(Get-DistUploads $rel).Count | Should -Be 4
        [IO.File]::AppendAllText((Join-Path $tree 'README.md'), 'algo más')
        (Publish-Dist $tree '2026.12.28.152' $rel).Published | Should -BeTrue
    }

    It 'si sólo falla la etiqueta, el título o la limpieza, la versión está publicada' {
        $rel = New-DistOldRelease -Fail 'PATCH', 'release edit', 'delete-asset', 'assets\?'
        (Publish-Dist $DistTree '2026.12.28.150' $rel).Published | Should -BeTrue
        Test-DistLauncher $rel | Should -BeTrue
    }

    It 'guarda las 10 últimas versiones y borra las anteriores, y nada más' {
        $rel = New-DistOldRelease
        foreach ($n in 1..12) { foreach ($f in "WinJuicer-2026.12.1.$n.zip", "winjuicer-2026.12.1.$n.ps1") { [IO.File]::WriteAllText((Join-Path $rel.Path $f), 'x') } }
        [IO.File]::WriteAllText((Join-Path $rel.Path 'otra-cosa.txt'), 'x')
        [void](Publish-Dist $DistTree '2026.12.28.150' $rel)
        $names = @(Get-ChildItem -LiteralPath $rel.Path -File | ForEach-Object { $_.Name })
        foreach ($n in 1..3) { $names | Should -Not -Contain "WinJuicer-2026.12.1.$n.zip"; $names | Should -Not -Contain "winjuicer-2026.12.1.$n.ps1" }
        foreach ($n in 4..12) { $names | Should -Contain "WinJuicer-2026.12.1.$n.zip"; $names | Should -Contain "winjuicer-2026.12.1.$n.ps1" }
        foreach ($f in 'winjuicer.ps1', 'WinJuicer.zip', 'WinJuicer-2026.12.28.150.zip', 'otra-cosa.txt') { $names | Should -Contain $f }
    }

    It 'la primera vez crea la release' {
        $rel = New-DistRelease (Join-Path $TestDrive 'remoto-nuevo') -Missing
        (Publish-Dist $DistTree '2026.12.28.150' $rel).Published | Should -BeTrue
        @($rel.Log | Where-Object { $_ -like 'release create winjuicer *' }).Count | Should -Be 1
        Test-DistLauncher $rel | Should -BeTrue
    }

    It 'no publica una versión sin número ni unas novedades sin escribir' {
        $rel = New-DistOldRelease
        { Publish-Dist $DistTree 'abc1234' $rel } | Should -Throw '*versión con número*'
        $draft = New-DistTree (Join-Path $TestDrive 'arbol-borrador') @('## 28 de diciembre de 2026', '', '- (se completa al final)')
        { Publish-Dist $draft '2026.12.28.150' $rel } | Should -Throw '*está sin escribir*'
        $rel.Log.Count | Should -Be 0
    }

    It 'la comprobación de después: bien si el arrancador y sus zips cuadran, error si no' {
        $rel = New-DistOldRelease
        [void](Publish-Dist $DistTree '2026.12.28.150' $rel)
        $get = { param([string]$Url, [string]$File) Copy-Item -LiteralPath (Join-Path $rel.Path ($Url -replace '^.*/', '')) -Destination $File -Force }.GetNewClosure()
        $check = Join-Path $DistTree 'build/Test-Release.ps1'
        { & $check -Version '2026.12.28.150' -Tries 1 -PauseSec 0 -Get $get 6>$null } | Should -Not -Throw
        { & $check -Version '2026.12.28.151' -Tries 2 -PauseSec 0 -Get $get 6>$null } | Should -Throw '*es el de la versión 2026.12.28.150*'
        [IO.File]::WriteAllText((Join-Path $rel.Path 'WinJuicer.zip'), 'otra cosa')
        { & $check -Version '2026.12.28.150' -Tries 1 -PauseSec 0 -Get $get 6>$null } | Should -Throw '*WinJuicer.zip no es el zip que espera*'
    }
}

Describe 'Un PC que no deja funcionar los scripts, y el zip sin extraer' {
    BeforeAll {
        # Runs that code the way PowerShell does under an application control policy.
        function Invoke-DistConstrained {
            param([string]$Code)
            $rs = [runspacefactory]::CreateRunspace()
            $rs.Open()
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            try {
                # The module Write-Host comes from, loaded beforehand, as in any PowerShell window.
                [void]$ps.AddScript("Write-Host ''").Invoke()
                $ps.Commands.Clear()
                $ps.Streams.ClearStreams()
                $rs.SessionStateProxy.LanguageMode = 'ConstrainedLanguage'
                $result = @($ps.AddScript($Code).Invoke())
                @{ Result = $result; Said = (@($ps.Streams.Information | ForEach-Object { "$($_.MessageData)" }) -join "`n"); Errors = @($ps.Streams.Error | ForEach-Object { "$_" }) }
            } finally {
                $ps.Dispose()
                $rs.Dispose()
            }
        }
    }

    It 'el arrancador lo explica en vez de dar un error de PowerShell' {
        $template = [IO.File]::ReadAllText((Join-Path $DistRoot 'build/winjuicer.ps1.in'))
        $r = Invoke-DistConstrained ($template.Replace('__ZIP__', 'x.zip').Replace('__SHA256__', ('0' * 64)).Replace('__VERSION__', '2026.12.28.150'))
        $r.Said | Should -BeLike '*directiva de seguridad*No es un fallo de la descarga*'
        $r.Errors | Should -BeNullOrEmpty
    }

    It 'WinJuicer.ps1 también, antes de hacer nada más' {
        $first = $DistAst.EndBlock.Statements[0]
        $first.Extent.Text | Should -BeLike '*LanguageMode*exit 1*'
        $r = Invoke-DistConstrained ($first.Extent.Text.Replace('exit 1', "'parado'"))
        $r.Said | Should -BeLike '*directiva de seguridad*'
        $r.Result | Should -Be @('parado')
        $r.Errors | Should -BeNullOrEmpty
    }

    It 'WinJuicer.cmd abierto desde dentro del zip pide extraerlo' -Skip:(-not $DistWindows) {
        $alone = Join-Path $TestDrive 'solo'
        New-Item -ItemType Directory -Path $alone | Out-Null
        Copy-Item -LiteralPath (Join-Path $DistRoot 'WinJuicer.cmd') -Destination $alone
        $said = & $env:ComSpec /d /c "call `"$(Join-Path $alone 'WinJuicer.cmd')`" < nul" 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 1
        $said | Should -BeLike '*Extraer todo*'
    }
}

Describe 'Volver a abrirse, y la ventana sin consola' {
    It 'la consola de administrador del menú de texto se cierra al salir; la de una acción se queda para leerla' {
        $menu = @(Get-JuicerRelaunchArguments 'C:\Win Juicer\WinJuicer.ps1' @{ Consola = [switch]$true })
        $menu | Should -Not -Contain '-NoExit'
        $menu[-3..-1] | Should -Be @('-File', '"C:\Win Juicer\WinJuicer.ps1"', '-Consola')
        @(Get-JuicerRelaunchArguments 'C:\x.ps1' @{}) | Should -Not -Contain '-NoExit'
        $list = @(Get-JuicerRelaunchArguments 'C:\x.ps1' @{ Lista = [switch]$true })
        $list | Should -Contain '-NoExit'
        [array]::IndexOf($list, '-NoExit') | Should -BeLessThan ([array]::IndexOf($list, '-File')) -Because 'lo que va detrás de -File es para el script'
        @(Get-JuicerRelaunchArguments 'C:\x.ps1' @{ Aplicar = @('uno', 'dos') })[-2..-1] | Should -Be @('-Aplicar', '"uno,dos"')
        @(Get-JuicerRelaunchArguments 'C:\x.ps1' @{ Si = [switch]$false }) | Should -Not -Contain '-Si'
    }

    It 'la orden: conhost --headless desde Windows 10 2004, con las rutas entre comillas; antes, nada' {
        $c = Get-JuicerHeadlessWindowCommand -Script 'C:\Mis cosas\WinJuicer.ps1' -PowerShell 'C:\Program Files\PowerShell\7\pwsh.exe' -Build 26100 -SystemRoot 'C:\WINDOWS\'
        $c.Execute | Should -Be 'C:\WINDOWS\System32\conhost.exe'
        $c.Argument | Should -Be '--headless "C:\Program Files\PowerShell\7\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -STA -File "C:\Mis cosas\WinJuicer.ps1"'
        Get-JuicerHeadlessWindowCommand -Script 'x' -PowerShell 'C:\x\powershell.exe' -Build 18363 -SystemRoot 'C:\WINDOWS' | Should -BeNullOrEmpty
        Get-JuicerHeadlessWindowCommand -Script 'x' -PowerShell 'C:\x\powershell_ise.exe' -Build 26100 -SystemRoot 'C:\WINDOWS' | Should -BeNullOrEmpty
    }

    Context 'esperar a la ventana' {
        BeforeAll {
            $script:DistPs = if ($env:SystemRoot) { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' } else { 'pwsh' }
            function New-DistChild {
                param([string]$Code)
                $script:DistPid = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.txt')
                @{ Execute = $script:DistPs; Argument = "-NoProfile -Command `"[IO.File]::WriteAllText('$($script:DistPid)', [string]`$PID); $Code`"" }
            }
            function Get-DistChild {
                if (Test-Path -LiteralPath $script:DistPid) { Get-Process -Id ([int][IO.File]::ReadAllText($script:DistPid)) -ErrorAction SilentlyContinue }
            }
        }
        AfterEach { Get-DistChild | Stop-Process -Force -ErrorAction SilentlyContinue }

        It 'si avisa de que está en pantalla, sigue abierta y la consola ya se puede cerrar' -Skip:(-not $DistWindows) {
            Open-JuicerHeadlessWindow (New-DistChild "[void][Threading.EventWaitHandle]::OpenExisting('Local\WinJuicer-ventana-' + `$env:WINJUICER_SINCONSOLA).Set(); Start-Sleep -Seconds 120") -TimeoutSec 60 | Should -BeTrue
            Get-DistChild | Should -Not -BeNullOrEmpty
            $env:WINJUICER_SINCONSOLA | Should -BeNullOrEmpty -Because 'lo que se abra después no es esa ventana'
        }

        It 'si se cierra sin avisar, no espera más' -Skip:(-not $DistWindows) {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            Open-JuicerHeadlessWindow (New-DistChild 'exit 3') -TimeoutSec 120 | Should -BeFalse
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 100
        }

        It 'si se queda colgada, la para: nunca hay dos' -Skip:(-not $DistWindows) {
            Open-JuicerHeadlessWindow (New-DistChild 'Start-Sleep -Seconds 300') -TimeoutSec 15 | Should -BeFalse
            Test-Path -LiteralPath $DistPid | Should -BeTrue -Because 'llegó a arrancar'
            Get-DistChild | Should -BeNullOrEmpty
            $env:WINJUICER_SINCONSOLA | Should -BeNullOrEmpty
        }

        It 'mientras dé señales de que carga, espera más de lo que esperaba; si calla, la para' -Skip:(-not $DistWindows) {
            $sign = "`$l = [Threading.EventWaitHandle]::OpenExisting('Local\WinJuicer-cargando-' + `$env:WINJUICER_SINCONSOLA); `$w = [Threading.EventWaitHandle]::OpenExisting('Local\WinJuicer-ventana-' + `$env:WINJUICER_SINCONSOLA); [void]`$l.Set(); "
            Open-JuicerHeadlessWindow (New-DistChild ($sign + 'Start-Sleep -Seconds 14; [void]$w.Set(); Start-Sleep -Seconds 120')) -TimeoutSec 12 -AfterSignSec 60 | Should -BeTrue
            Get-DistChild | Stop-Process -Force -ErrorAction SilentlyContinue
            Open-JuicerHeadlessWindow (New-DistChild ($sign + 'Start-Sleep -Seconds 300')) -TimeoutSec 60 -AfterSignSec 3 | Should -BeFalse
            Get-DistChild | Should -BeNullOrEmpty
        }

        It 'si sale justo cuando se acaba el tiempo, no la cierra' -Skip:(-not $DistWindows) {
            $script:DistPid = Join-Path $TestDrive 'ninguno.txt'
            Mock Start-Process {
                $script:DistSeen = $env:WINJUICER_SINCONSOLA
                [pscustomobject]@{ Id = 999999999; HasExited = $false }
            }
            Mock Get-JuicerWindowWait {
                $late = [Threading.EventWaitHandle]::OpenExisting("Local\WinJuicer-ventana-$($script:DistSeen)")
                [void]$late.Set()
                $late.Dispose()
                @{ Stop = $true; Text = '' }
            }
            Open-JuicerHeadlessWindow @{ Execute = 'x'; Argument = '-x' } | Should -BeTrue
        }

        It 'cuánto se espera y qué se dice: <name>' -TestCases @(
            @{ name = 'sin señales, 40 s, como siempre'; e = 39; q = 39; s = 0; stop = $false; text = '*Sigue abriéndose*' }
            @{ name = 'sin señales, se acabó'; e = 40; q = 40; s = 0; stop = $true; text = '*Sigue abriéndose*' }
            @{ name = 'recién abierta, nada que decir'; e = 3; q = 3; s = 1; stop = $false; text = '' }
            @{ name = 'lenta pero viva'; e = 80; q = 75; s = 1; stop = $false; text = '*Sigue abriéndose*' }
            @{ name = 'con todo leído, falta poco'; e = 30; q = 2; s = 2; stop = $false; text = '*Ya falta poco*' }
            @{ name = 'viva y luego callada'; e = 95; q = 90; s = 1; stop = $true; text = '*' }
            @{ name = 'dando señales sin parar, tampoco para siempre'; e = 180; q = 1; s = 50; stop = $true; text = '*' }
        ) {
            $w = Get-JuicerWindowWait -Elapsed $e -Quiet $q -Signs $s
            $w.Stop | Should -Be $stop
            $w.Text | Should -BeLike $text
        }

        It 'si ni siquiera arranca, lo dice y no falla' -Skip:(-not $DistWindows) {
            $script:DistPid = Join-Path $TestDrive 'ninguno.txt'
            Open-JuicerHeadlessWindow @{ Execute = (Join-Path $TestDrive 'no-existe.exe'); Argument = '-x' } -TimeoutSec 30 | Should -BeFalse
            $env:WINJUICER_SINCONSOLA | Should -BeNullOrEmpty
        }
    }

    Context 'el aviso, del lado de la ventana' {
        BeforeEach { $script:DistToken = [guid]::NewGuid().ToString('N') }
        AfterEach { & $DistMod { $script:WindowSignal = ''; $script:NoConsole = $false } }

        It 'avisa una vez, con la ventana delante de las demás y sin dejarla fija encima' -Skip:(-not $DistWindows) {
            $ready = New-Object Threading.EventWaitHandle ($false, [Threading.EventResetMode]::ManualReset, "Local\WinJuicer-ventana-$DistToken")
            try {
                $win = [pscustomobject]@{ Topmost = $false; Seen = New-Object System.Collections.ArrayList }
                $win | Add-Member -MemberType ScriptMethod -Name Activate -Value { [void]$this.Seen.Add($this.Topmost); $true }
                Send-JuicerWindowSignal $win
                $win.Seen.Count | Should -Be 0 -Because 'nadie lo ha pedido'
                Set-JuicerWindowSignal $DistToken
                Test-JuicerNoConsole | Should -BeTrue
                $ready.WaitOne(0) | Should -BeFalse
                Send-JuicerWindowSignal $win
                $ready.WaitOne(0) | Should -BeTrue
                @($win.Seen) | Should -Be @($true)
                $win.Topmost | Should -BeFalse
            } finally {
                $ready.Dispose()
            }
            { Send-JuicerWindowSignal $null } | Should -Not -Throw
        }

        It 'dice que sigue cargando a quien espera, y a nadie más' -Skip:(-not $DistWindows) {
            { Send-JuicerLoadingSignal } | Should -Not -Throw
            $load = New-Object Threading.EventWaitHandle ($false, [Threading.EventResetMode]::AutoReset, "Local\WinJuicer-cargando-$DistToken")
            try {
                Set-JuicerWindowSignal $DistToken
                $load.WaitOne(0) | Should -BeTrue -Because 'con los archivos ya leídos'
                Send-JuicerLoadingSignal
                $load.WaitOne(0) | Should -BeTrue
                & $DistMod { $script:WindowSignal = '' }
                Send-JuicerLoadingSignal
                $load.WaitOne(0) | Should -BeFalse -Because 'la ventana ya está en pantalla'
            } finally {
                $load.Dispose()
            }
            # Whoever waits did not make that event (or is gone): nothing happens.
            Set-JuicerWindowSignal $DistToken
            { Send-JuicerLoadingSignal } | Should -Not -Throw
        }

        It 'lo que no tiene la forma de su aviso no cuenta' {
            Set-JuicerWindowSignal '..\otra-cosa'
            Test-JuicerNoConsole | Should -BeFalse
        }

        It 'si la ventana falla: antes de verse, termina y la abre quien espera; después, el menú de texto en una consola' {
            Mock -ModuleName WinJuicer Start-Process { return }
            Set-JuicerWindowSignal $DistToken
            Resolve-JuicerWindowFailure | Should -Be 1
            Should -Invoke -ModuleName WinJuicer Start-Process -Times 0 -Exactly
            & $DistMod { $script:WindowSignal = '' }
            Resolve-JuicerWindowFailure | Should -Be 0
            Should -Invoke -ModuleName WinJuicer Start-Process -Times 1 -Exactly -ParameterFilter { $ArgumentList -like '*WinJuicer.ps1" -Consola' }
        }
    }

    It 'de verdad: WinJuicer.ps1 abre su ventana y cierra la consola' -Tag 'Windows' -Skip:(-not $DistReal) {
        $names = 'WINJUICER_HOME', 'WINJUICER_SIN_COMPROBAR', 'WINJUICER_CONSOLA_VISIBLE'
        $saved = @{}
        foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
        $mine = { @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.Contains($DistMain) }) }
        $p = $null
        try {
            $env:WINJUICER_HOME = Join-Path $TestDrive 'datos-ventana'
            $env:WINJUICER_SIN_COMPROBAR = '1'
            $env:WINJUICER_CONSOLA_VISIBLE = $null
            $p = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$DistMain`"" -PassThru
            # Without having asked for it, Windows PowerShell does not know the exit code later.
            [void]$p.Handle
            $ended = $p.WaitForExit(120000)
            foreach ($x in (& $mine)) { Write-Host "    $($x.Name) $($x.ProcessId), abierto por $($x.ParentProcessId): $($x.CommandLine)" }
            $ended | Should -BeTrue -Because 'si sigue abierta es que la ventana sin consola no avisó y la ha abierto ella'
            $p.ExitCode | Should -Be 0
            $shell = @(& $mine | Where-Object { $_.Name -in 'powershell.exe', 'pwsh.exe' })
            $shell.Count | Should -Be 1
            (Get-Process -Id $shell[0].ParentProcessId).ProcessName | Should -Be 'conhost'
            (Get-Process -Id $shell[0].ProcessId).MainWindowTitle | Should -BeLike 'Win Juicer*'
        } finally {
            if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            foreach ($x in (& $mine)) { Stop-Process -Id $x.ProcessId -Force -ErrorAction SilentlyContinue }
            foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
        }
    }

    It 'de verdad: lo que se publica, instalado por el arrancador en Program Files, abre su ventana' -Tag 'Windows' -Skip:(-not $DistReal) {
        $names = 'WINJUICER_SIN_COMPROBAR', 'WINJUICER_CONSOLA_VISIBLE'
        $saved = @{}
        foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
        $version = '0.0.0.' + (Get-Random -Minimum 1000 -Maximum 9999)
        $root = Join-Path $env:ProgramFiles 'WinJuicer-descarga'
        $hadRoot = Test-Path -LiteralPath $root
        # From a release it only uses its own data folder, whatever WINJUICER_HOME says.
        $data = Join-Path $env:ProgramData 'WinJuicer'
        $hadData = Test-Path -LiteralPath $data
        $mine = { @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.Contains("\WinJuicer-descarga\$version-") }) }
        try {
            $env:WINJUICER_SIN_COMPROBAR = '1'
            $env:WINJUICER_CONSOLA_VISIBLE = $null
            $built = & (Join-Path $DistRoot 'build/Build-Release.ps1') -Out (Join-Path $TestDrive 'dist-ventana') -Version $version
            # The launcher as it is published, but for its last line: the zip is the one just built.
            Invoke-Expression (([IO.File]::ReadAllLines($built.Launcher) | Where-Object { $_ -notlike 'Start-WinJuicerOneLine *' }) -join "`n")
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $package = @{ Source = $built.Zip; Sha256 = $built.Sha256; Version = $version }
            Start-WinJuicerOneLine @package
            $shell = $null
            while (-not $shell -and $watch.Elapsed.TotalSeconds -lt 180) {
                Start-Sleep -Milliseconds 500
                foreach ($x in @(& $mine | Where-Object { $_.Name -eq 'powershell.exe' })) {
                    $proc = Get-Process -Id $x.ProcessId -ErrorAction SilentlyContinue
                    $parent = Get-Process -Id $x.ParentProcessId -ErrorAction SilentlyContinue
                    if ($proc -and $parent -and $parent.ProcessName -eq 'conhost' -and $proc.MainWindowTitle -like 'Win Juicer*') { $shell = $x }
                }
            }
            $seconds = [int]$watch.Elapsed.TotalSeconds
            foreach ($x in (& $mine)) { Write-Host "    $($x.Name) $($x.ProcessId), abierto por $($x.ParentProcessId)" }
            $shell | Should -Not -BeNullOrEmpty -Because 'la ventana de la versión publicada tiene que salir, y sin consola'
            Write-Host "    del arrancador a la ventana: $seconds s"
            if ($seconds -gt 20) { Write-Host "::warning::Win Juicer ha tardado $seconds s en abrir su ventana desde el arrancador" }
            # Everything the module asks for is in what gets published: a missing file is only skipped.
            $dir = @(Get-ChildItem -LiteralPath $root -Directory -Filter "$version-*")
            $dir.Count | Should -Be 1
            $list = [regex]::Match([IO.File]::ReadAllText((Join-Path $dir[0].FullName 'WinJuicer.psm1')), '(?s)foreach \(\$file in (.+?)\) \{').Groups[1].Value
            $wanted = @([regex]::Matches($list, "'(\w+)'") | ForEach-Object { $_.Groups[1].Value })
            $wanted.Count | Should -BeGreaterThan 20
            foreach ($f in $wanted) { Test-Path -LiteralPath (Join-Path $dir[0].FullName "src\$f.ps1") | Should -BeTrue -Because "$f.ps1" }
            $log = @(Get-Content -LiteralPath (Join-Path $data 'registro.log') -Encoding UTF8 -Tail 40)
            foreach ($line in $log) { Write-Host "    $line" }
            @($log | Where-Object { $_ -like '*Error en la ventana*' }) | Should -BeNullOrEmpty
        } finally {
            foreach ($x in (& $mine)) { Stop-Process -Id $x.ProcessId -Force -ErrorAction SilentlyContinue }
            foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
            Start-Sleep -Seconds 1
            if ($hadRoot) { Get-ChildItem -LiteralPath $root -Directory -Filter "$version-*" -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
            elseif (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
            if (-not $hadData -and (Test-Path -LiteralPath $data)) { Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'La copia de Program Files' {
    BeforeEach {
        $script:DistCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:DistSrc = Join-Path $DistCase 'abierto'
        $script:DistDst = Join-Path $DistCase 'instalado'
        New-Item -ItemType Directory -Path $DistSrc -Force | Out-Null
        $script:DistOldRoot = & $DistMod { $script:ModuleRoot }
        & $DistMod { param($r) $script:ModuleRoot = $r } $DistSrc
        Mock -ModuleName WinJuicer Get-JuicerInstallDir { $script:DistDst }

        function Get-DistMark {
            param([string]$File = 'src/Dos.ps1')
            $text = [IO.File]::ReadAllText((Join-Path $script:DistDst $File))
            $text -replace '(?s)^.*# ', ''
        }
    }
    AfterEach { & $DistMod { param($r) $script:ModuleRoot = $r } $DistOldRoot }

    It 'la primera vez se copia entera, sin dejar nada de paso' {
        New-DistCopy $DistSrc '2026.12.28.150' 'nueva'
        Install-JuicerCopy | Should -Be $DistDst
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        Get-JuicerVersion $DistDst | Should -Be '2026.12.28.150'
        @(Get-ChildItem -LiteralPath $DistDst -Directory | ForEach-Object { $_.Name }) | Should -Be @('src')
    }

    It 'una versión anterior (<Mine>) no pisa la más nueva (<Theirs>)' -ForEach @(
        @{ Mine = '2026.12.28.150'; Theirs = '2026.12.28.200' }
        @{ Mine = 'abc1234'; Theirs = '2026.12.28.200' }
    ) {
        New-DistCopy $DistSrc $Mine 'vieja'
        New-DistCopy $DistDst $Theirs 'nueva'
        Install-JuicerCopy | Should -Be $DistDst
        Get-DistMark | Should -Be 'nueva'
        Get-JuicerVersion $DistDst | Should -Be $Theirs
    }

    It 'pero sí si a la más nueva le falta algo: una copia entera protege, y una a medias no' {
        New-DistCopy $DistSrc '2026.12.28.150' 'vieja'
        New-DistCopy $DistDst '2026.12.28.200' 'nueva'
        Remove-Item -LiteralPath (Join-Path $DistDst 'src/Shield.ps1')
        Test-JuicerCopyComplete $DistDst | Should -BeFalse
        [void](Install-JuicerCopy)
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        Get-DistMark | Should -Be 'vieja'
    }

    It 'la que se abre (<Mine>) sustituye a <Theirs>, con sus archivos y ninguno más' -ForEach @(
        @{ Mine = '2026.12.28.150'; Theirs = '2026.12.27.149' }
        @{ Mine = '2026.12.28.150'; Theirs = 'abc1234' }
        @{ Mine = 'def5678'; Theirs = 'abc1234' }
        @{ Mine = ''; Theirs = '2026.12.28.150' }
    ) {
        New-DistCopy $DistSrc $Mine 'nueva'
        New-DistCopy $DistDst $Theirs 'vieja'
        [IO.File]::WriteAllText((Join-Path $DistDst 'src/DeAntes.ps1'), '# vieja')
        [void](Install-JuicerCopy)
        foreach ($f in 'src/Uno.ps1', 'src/Dos.ps1', 'WinJuicer.ps1', 'WinJuicer.psm1') { Get-DistMark $f | Should -Be 'nueva' }
        [string](Get-JuicerVersion $DistDst) | Should -Be $Mine
        Test-Path -LiteralPath (Join-Path $DistDst 'src/DeAntes.ps1') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $DistDst -Directory | ForEach-Object { $_.Name }) | Should -Be @('src')
    }

    It 'si ya es la misma no se vuelve a copiar' {
        New-DistCopy $DistSrc '2026.12.28.150' 'igual'
        New-DistCopy $DistDst '2026.12.28.150' 'igual'
        Mock -ModuleName WinJuicer Move-JuicerItem { return }
        Install-JuicerCopy | Should -Be $DistDst
        Should -Invoke -ModuleName WinJuicer Move-JuicerItem -Times 0 -Exactly
        # One byte of difference is enough to put it right.
        [IO.File]::WriteAllText((Join-Path $DistDst 'src/Dos.ps1'), '# tocada')
        [void](Install-JuicerCopy)
        Should -Invoke -ModuleName WinJuicer Move-JuicerItem -ParameterFilter { $To -eq (Join-Path $script:DistDst 'src') } -Times 1 -Exactly
    }

    It 'si el cambio falla a mitad, queda la anterior entera' {
        New-DistCopy $DistSrc '2026.12.28.150' 'nueva'
        New-DistCopy $DistDst '2026.12.27.149' 'vieja'
        # Only the new src into its place: the old one can still be put back.
        Mock -ModuleName WinJuicer Move-JuicerItem { throw 'Acceso denegado' } -ParameterFilter { $From -like '*src.nuevo*src' }
        { Install-JuicerCopy } | Should -Throw '*Acceso denegado*'
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        Get-DistMark | Should -Be 'vieja'
        Get-JuicerVersion $DistDst | Should -Be '2026.12.27.149'
        @(Get-ChildItem -LiteralPath $DistDst -Directory | ForEach-Object { $_.Name }) | Should -Be @('src')
    }

    It 'con un archivo en uso tampoco se queda a medias' -Skip:(-not $DistWindows) {
        New-DistCopy $DistSrc '2026.12.28.150' 'nueva'
        New-DistCopy $DistDst '2026.12.27.149' 'vieja'
        $open = New-Object IO.FileStream ((Join-Path $DistDst 'src\Dos.ps1'), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try { { Install-JuicerCopy } | Should -Throw } finally { $open.Dispose() }
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        foreach ($f in 'src/Uno.ps1', 'src/Dos.ps1', 'WinJuicer.ps1') { Get-DistMark $f | Should -Be 'vieja' }
        [void](Install-JuicerCopy)
        Get-DistMark | Should -Be 'nueva'
    }

    It 'una actualización cortada por un apagón se recupera al abrir' {
        New-DistCopy $DistSrc '2026.12.28.150' 'abierta'
        New-DistCopy $DistDst '2026.12.28.200' 'protegida'
        Rename-Item -LiteralPath (Join-Path $DistDst 'src') -NewName 'src.viejo'
        [void](Install-JuicerCopy)
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        Get-DistMark | Should -Be 'protegida'
    }

    It 'y la tarea que arranca justo entonces se arregla sola, sin esperar a que se abra' {
        New-DistCopy $DistDst '2026.12.28.200' 'protegida'
        # Whole: not touched, whatever is next to it.
        Copy-Item -LiteralPath (Join-Path $DistDst 'src') -Destination (Join-Path $DistDst 'src.viejo') -Recurse
        [IO.File]::WriteAllText((Join-Path $DistDst 'src.viejo/Dos.ps1'), '# de antes')
        Repair-JuicerSourceFolder $DistDst -WaitSec 0
        Get-DistMark | Should -Be 'protegida'
        Remove-Item -LiteralPath (Join-Path $DistDst 'src') -Recurse
        Repair-JuicerSourceFolder $DistDst -WaitSec 0
        Get-DistMark | Should -Be 'de antes'
        Test-Path -LiteralPath (Join-Path $DistDst 'src.viejo') | Should -BeFalse
        # With nothing to put back, it leaves things as they are.
        Rename-Item -LiteralPath (Join-Path $DistDst 'src') -NewName 'src.nuevo'
        Repair-JuicerSourceFolder $DistDst -WaitSec 0
        Test-Path -LiteralPath (Join-Path $DistDst 'src') | Should -BeFalse
    }

    It 'la lista de archivos que comprueba es la del módulo de verdad' {
        New-Item -ItemType Directory -Path (Join-Path $DistDst 'src') -Force | Out-Null
        foreach ($f in 'WinJuicer.psm1', 'WinJuicer.ps1') { Copy-Item -LiteralPath (Join-Path $DistRoot $f) -Destination $DistDst }
        Get-ChildItem -LiteralPath (Join-Path $DistRoot 'src') -Filter '*.ps1' | Copy-Item -Destination (Join-Path $DistDst 'src')
        Test-JuicerCopyComplete $DistDst | Should -BeTrue
        foreach ($f in 'Shield.ps1', 'Gui.ps1', 'Uninstall.ps1') {
            Rename-Item -LiteralPath (Join-Path $DistDst "src/$f") -NewName 'aparte.txt'
            Test-JuicerCopyComplete $DistDst | Should -BeFalse -Because $f
            Rename-Item -LiteralPath (Join-Path $DistDst 'src/aparte.txt') -NewName $f
        }
    }
}

Describe 'Quitar Win Juicer' {
    BeforeEach {
        $script:M = New-FakeMachine
        foreach ($f in 'diario.json', 'diario.1.json', 'diario.dañado.json') { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $f) -ErrorAction SilentlyContinue }
        $script:DistBefore = Get-MachineSnapshot $M
        $script:DistCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:DistInstall = Join-Path $DistCase 'WinJuicer'
        $script:DistDownloads = Join-Path $DistCase 'WinJuicer-descarga'
        $script:DistProfile = Join-Path $DistCase 'perfil'
        foreach ($d in $DistInstall, $DistDownloads, $DistProfile) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        # What the machine has: the two tasks that are turned on and off on their own.
        $script:DistTasks = @{ Upkeep = $true; TuneWatch = $true }
        $script:DistCleanup = $null
        Mock -ModuleName WinJuicer Get-JuicerInstallDir { $script:DistInstall }
        Mock -ModuleName WinJuicer Get-JuicerDownloadRoot { $script:DistDownloads }
        Mock -ModuleName WinJuicer Get-JuicerTuneWatchDir { $script:DistProfile }
        Mock -ModuleName WinJuicer Test-JuicerUpkeep { $script:DistTasks.Upkeep }
        Mock -ModuleName WinJuicer Test-JuicerTuneWatch { $script:DistTasks.TuneWatch }
        Mock -ModuleName WinJuicer Unregister-JuicerUpkeep { $script:DistTasks.Upkeep = $false }
        Mock -ModuleName WinJuicer Unregister-JuicerTuneWatch { $script:DistTasks.TuneWatch = $false }
        Mock -ModuleName WinJuicer Start-JuicerUninstallCleanup { $script:DistCleanup = $Command }
        Mock -ModuleName WinJuicer Install-JuicerCopy { $script:DistInstall }
        Mock -ModuleName WinJuicer Repair-JuicerShield { return }
        Mock -ModuleName WinJuicer Test-JuicerCopyComplete { $true }

        function Enable-DistShield { Write-JuicerReg 'HKLM\SOFTWARE\WinJuicer\Proteccion' 'Activada' 'DWord' 1 }
    }

    It 'deshace todo, quita sus tareas y deja sus carpetas para cuando se cierre' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        Get-MachineSnapshot $M | Should -Not -Be $DistBefore
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeTrue -Because $r.Message
        Get-MachineSnapshot $M | Should -Be $DistBefore
        @($r.Results | ForEach-Object { $_.Outcome }) | Should -Be @('Deshecho')
        $DistTasks.Upkeep | Should -BeFalse
        $DistTasks.TuneWatch | Should -BeFalse
        foreach ($d in $DistInstall, $DistDownloads, (Get-JuicerHome)) { $DistCleanup.Argument.Contains("Remove-Item -LiteralPath '$d' -Recurse") | Should -BeTrue -Because $d }
        $DistCleanup.Argument | Should -BeLike "*Wait-Process -Id $PID *"
        Test-Path -LiteralPath $DistProfile | Should -BeFalse -Because 'estaba vacía'
        $r.Message | Should -BeLike '*se ha quitado de este PC, con sus cambios deshechos*'
        # The folder it was unzipped into is the person's.
        $r.Message | Should -BeLike "*bórrala tú ($DistRoot)*"
        $DistCleanup.Argument.Contains($DistRoot) | Should -BeFalse
    }

    It 'la protección contra contenido adulto se queda entera: su clave, su copia y el registro' {
        Enable-DistShield
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeTrue -Because $r.Message
        Test-JuicerShield | Should -BeTrue
        $DistCleanup.Argument.Contains("'$DistInstall'") | Should -BeFalse -Because 'su tarea la usa'
        $DistCleanup.Argument.Contains("'$DistDownloads'") | Should -BeTrue
        $DistCleanup.Argument | Should -BeLike "*'registro`*.log'*"
        # Undoing may have touched something it keeps: checked at once, and its copy as well.
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 1 -Exactly
        Should -Invoke -ModuleName WinJuicer Install-JuicerCopy -Times 1 -Exactly
        $r.Message | Should -BeLike '*La protección contra contenido adulto sigue puesta: es para siempre*'
    }

    It 'si su copia no está entera, no borra la descarga: es la que la puede arreglar' {
        Enable-DistShield
        Mock -ModuleName WinJuicer Test-JuicerCopyComplete { $false }
        [void](Invoke-JuicerUninstall)
        $DistCleanup.Argument.Contains($DistDownloads) | Should -BeFalse
    }

    It 'si algo no se puede deshacer, no se quita nada' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        Mock -ModuleName WinJuicer Restore-JuicerActionState { throw 'Acceso denegado' }
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.Message | Should -BeLike '*no se ha quitado*sin deshacer*Acceso denegado*'
        $DistTasks.Upkeep | Should -BeTrue
        $DistCleanup | Should -BeNullOrEmpty
        (Read-JuicerJournal).Count | Should -Be 1
    }

    It 'si lo único que queda es una app que la Tienda ya no tiene, dice cómo seguir' {
        $M.Backend.State.Appx['Microsoft.Print3D'] = @{ Installed = $true; Provisioned = $false }
        [void]$M.Backend.State.StoreGone.Add('9PBPCH085S3S')
        [void](Invoke-JuicerTweak (New-JuicerAppxTweak (Find-JuicerDebloatApp 'Microsoft.Print3D')))
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.OnlyGone | Should -BeTrue
        $r.Gone | Should -Be @('app:Microsoft.Print3D')
        $r.Message | Should -BeLike '*no se ha quitado*Print 3D*Lo demás ya está deshecho*lista de Deshacer, podrás quitar Win Juicer*'
        $DistCleanup | Should -BeNullOrEmpty
        [void](Clear-JuicerRemovedApp 'app:Microsoft.Print3D')
        (Invoke-JuicerUninstall).Ok | Should -BeTrue
    }

    It 'con otro fallo además, no se da por resuelto' {
        Mock -ModuleName WinJuicer Undo-JuicerAll {
            @{ Id = 'app:Microsoft.Print3D'; Title = 'Quitar Print 3D'; Outcome = 'Error'; Message = (Format-JuicerAppGone 'Microsoft.Print3D'); Reboot = 'No'; Changes = @() }
            @{ Id = 'x'; Title = 'Otro'; Outcome = 'Error'; Message = 'Acceso denegado'; Reboot = 'No'; Changes = @() }
        }
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.OnlyGone | Should -BeFalse
        $r.Gone | Should -Be @('app:Microsoft.Print3D')
        $r.Message | Should -BeLike '*Quedan cambios sin deshacer*Otro (Acceso denegado)*'
    }

    It 'con cambios de otra cuenta que ahora no se pueden devolver, dice cuáles y por qué, y no se quita' {
        $M.Backend.State.Spi[[uint32]0x1042] = $true
        Set-FakeAccount $M 'A' 'A'
        foreach ($id in 'juegos.raton', 'ui.animaciones', 'update.entrega') { [void](Invoke-JuicerTweak (Find-JuicerTweak $id)) }
        Set-FakeAccount $M 'B' 'B'
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        foreach ($id in 'juegos.raton', 'ui.animaciones') { $r.Message.Contains((Find-JuicerTweak $id).Title) | Should -BeTrue -Because $id }
        $r.Message.Contains((Find-JuicerTweak 'update.entrega').Title) | Should -BeFalse -Because 'eso sí ha vuelto'
        $r.Message | Should -BeLike '*cuenta «PC\Ana»*sesión abierta*'
        $DistCleanup | Should -BeNullOrEmpty
        $DistTasks.Upkeep | Should -BeTrue
        # From Ana's own session, everything goes.
        Set-FakeAccount $M 'A' 'A'
        (Invoke-JuicerUninstall).Ok | Should -BeTrue
    }

    It 'con un juego abierto pide cerrarlo y no quita nada' {
        Mock -ModuleName WinJuicer Undo-JuicerAll { @{ Id = 'fps:x.exe'; Title = 'Frame pacer: x.exe'; Outcome = 'Pendiente'; Message = ''; Reboot = 'No'; Changes = @() } }
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.Message | Should -BeLike '*juego abierto: ciérralo*'
        $DistTasks.Upkeep | Should -BeTrue
        $DistCleanup | Should -BeNullOrEmpty
    }

    It 'si el diario no se puede leer, no quita nada: sin él no hay vuelta atrás' {
        [IO.File]::WriteAllText((Get-JuicerJournalPath), 'esto no es un diario')
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.Message | Should -BeLike 'No se ha quitado nada*'
        $DistTasks.Upkeep | Should -BeTrue
        $DistCleanup | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Get-JuicerJournalPath) | Should -BeTrue
    }

    It 'si una tarea no se deja quitar, sus archivos se quedan' {
        Mock -ModuleName WinJuicer Unregister-JuicerUpkeep { throw 'Acceso denegado' }
        $r = Invoke-JuicerUninstall
        $r.Ok | Should -BeFalse
        $r.Message | Should -BeLike '*no se pudo quitar la tarea que optimiza los juegos nuevos*Acceso denegado*'
        $DistCleanup | Should -BeNullOrEmpty
    }

    It 'con -KeepRecords se quedan el diario y el registro' {
        $r = Invoke-JuicerUninstall -KeepRecords
        $r.Ok | Should -BeTrue
        $DistCleanup.Argument | Should -BeLike "*'registro`*.log','diario`*.json'*"
        $r.Message | Should -BeLike '*El diario y el registro se quedan en*'
    }

    It 'lo que va a hacer se dice antes, y mirarlo no cambia nada' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $applied = Get-MachineSnapshot $M
        $text = Format-JuicerUninstallConfirm (Get-JuicerUninstallPlan)
        $text | Should -BeLike "*Primero se deshace tu cambio*Después se quita:*juegos nuevos*ajuste fino*$DistInstall*$DistDownloads*Se queda como está:*¿Quitarlo[?]"
        $text | Should -Not -BeLike '*protección contra contenido adulto*'
        Get-MachineSnapshot $M | Should -Be $applied
        $DistTasks.Upkeep | Should -BeTrue
        Enable-DistShield
        $text = Format-JuicerUninstallConfirm (Get-JuicerUninstallPlan) -NoQuestion
        $text | Should -BeLike '*La protección contra contenido adulto sigue puesta: es para siempre*'
        $text | Should -Not -BeLike '*su copia (*' -Because 'la usa la protección'
        $text | Should -Not -BeLike '*¿Quitarlo[?]*'
    }

    It 'la limpieza (Windows <Build>) espera a que se cierre, borra lo suyo y respeta el registro' -Skip:(-not $DistWindows) -ForEach @(@{ Build = 18363 }, @{ Build = 22631 }) {
        $gone = Join-Path $DistCase "la carpeta d'aquí"
        $data = Join-Path $DistCase 'datos'
        foreach ($d in $gone, (Join-Path $data 'portadas')) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        foreach ($f in (Join-Path $gone 'a.txt'), (Join-Path $data 'registro.log'), (Join-Path $data 'registro.1.log'), (Join-Path $data 'juegos.json'), (Join-Path $data 'portadas\x.jpg')) { [IO.File]::WriteAllText($f, 'x') }
        $done = Start-Process -FilePath $env:ComSpec -ArgumentList '/c exit' -PassThru -WindowStyle Hidden
        [void]$done.WaitForExit(30000)
        $c = Get-JuicerUninstallCleanup -Folders @($gone, '') -Clear $data -Keep 'registro*.log' -ProcessId $done.Id -Build $Build
        $c.Execute | Should -BeLike $(if ($Build -lt 19041) { '*powershell.exe' } else { '*conhost.exe' })
        $run = Start-Process -FilePath $c.Execute -ArgumentList $c.Argument -WindowStyle Hidden -PassThru
        [void]$run.WaitForExit(90000)
        Test-Path -LiteralPath $gone | Should -BeFalse
        @(Get-ChildItem -LiteralPath $data | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('registro.1.log', 'registro.log')
    }

    It 'sin nada que borrar no hay limpieza' {
        Get-JuicerUninstallCleanup -Folders @('', '') -ProcessId 1 | Should -BeNullOrEmpty
    }
}

Describe 'Deshacer todo y las tareas que siguen' {
    It 'el texto dice qué tareas siguen activas, y sin ellas no dice nada de tareas' {
        $j = @([pscustomobject]@{ Id = 'x'; Title = 'Cambio'; Reboot = 'No' })
        $both = @(@{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' }, @{ Id = 'TuneWatch'; What = 'la tarea que vigila tu ajuste fino al iniciar sesión' })
        Format-JuicerUndoAllConfirm $j -ActiveTasks $both | Should -BeLike '*También siguen activas la tarea que optimiza los juegos nuevos al iniciar sesión y la tarea que vigila*¿Seguir[?]'
        Format-JuicerUndoAllConfirm $j -ActiveTasks @($both[0]) | Should -BeLike '*También sigue activa la tarea*'
        Format-JuicerUndoAllConfirm $j | Should -Not -BeLike '*sigue activa*'
        Format-JuicerTasksOffConfirm $both | Should -BeLike 'Siguen activas*¿Las quito también?*'
        Format-JuicerTasksOffConfirm @($both[0]) | Should -BeLike 'Sigue activa*¿La quito también?*'
        Format-JuicerTasksOffConfirm @() | Should -Be ''
    }

    It 'las encuentra, y quitarlas dice cuál no se dejó' {
        $script:DistTasks = @{ Upkeep = $true; TuneWatch = $true }
        Mock -ModuleName WinJuicer Test-JuicerUpkeep { $script:DistTasks.Upkeep }
        Mock -ModuleName WinJuicer Test-JuicerTuneWatch { $script:DistTasks.TuneWatch }
        Mock -ModuleName WinJuicer Unregister-JuicerUpkeep { $script:DistTasks.Upkeep = $false }
        Mock -ModuleName WinJuicer Unregister-JuicerTuneWatch { throw 'Acceso denegado' }
        $on = @(Get-JuicerActiveTasks)
        @($on | ForEach-Object { $_.Id }) | Should -Be @('Upkeep', 'TuneWatch')
        $stuck = @(Disable-JuicerActiveTasks $on)
        $stuck.Count | Should -Be 1
        $stuck[0].Id | Should -Be 'TuneWatch'
        $stuck[0].Error | Should -BeLike '*Acceso denegado*'
        @(Get-JuicerActiveTasks | ForEach-Object { $_.Id }) | Should -Be @('TuneWatch')
    }
}
