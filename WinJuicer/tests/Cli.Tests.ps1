# The command line: what -Simular promises, and that WinJuicer.ps1, Start-Juicer and the
# README agree on the parameters. Every test works on the in-memory machine and the
# throwaway home of Initialize-JuicerTest.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Root = Split-Path -Parent $PSScriptRoot

    function Clear-CliJournal {
        foreach ($n in 'diario.json', 'diario.1.json', 'diario.dañado.json') { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -ErrorAction SilentlyContinue }
    }

    # The journal's text, or '' when there is none: a Simular must leave it as it was.
    function Get-CliJournalText {
        $p = Get-JuicerJournalPath
        if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { '' }
    }

    # What it prints, in one line: where the console folds a sentence is not what is tested.
    function Get-CliText {
        param([object[]]$Records)
        (@($Records | ForEach-Object { "$_" }) -join ' ') -replace '\s+', ' '
    }

    # The parameter names of a script's param block, from its syntax tree (nothing runs).
    function Get-CliScriptParams {
        param([string]$Path)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    }
}

Describe '-Simular no cambia nada' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
    }
    AfterEach { Clear-CliJournal }

    It '-DeshacerTodo -Simular dice qué se deshará y no deshace nada' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $snap = Get-MachineSnapshot $M
        $journal = Get-CliJournalText
        $journal | Should -Not -BeNullOrEmpty
        $out = @(Start-Juicer -DeshacerTodo -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        ($out | Out-String) | Should -BeLike '*Se deshar*'
        Get-MachineSnapshot $M | Should -Be $snap
        Get-CliJournalText | Should -Be $journal
        Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.modo' | Should -Not -BeNullOrEmpty
    }

    It '-Deshacer X -Simular lo mismo, y un ajuste sin cambios se dice' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $snap = Get-MachineSnapshot $M
        $journal = Get-CliJournalText
        $out = @(Start-Juicer -Deshacer 'juegos.modo', 'no.guardado' -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        $text = $out | Out-String
        $text | Should -BeLike '*Se deshar*'
        $text | Should -BeLike '*no.guardado: no hay cambios de Win Juicer guardados*'
        Get-MachineSnapshot $M | Should -Be $snap
        Get-CliJournalText | Should -Be $journal
    }

    It '-DeshacerTodo -Simular sin diario no inventa nada' {
        $out = @(Start-Juicer -DeshacerTodo -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        ($out | Out-String) | Should -BeLike '*No hay cambios de Win Juicer que deshacer*'
    }

    It 'sin -Simular, -DeshacerTodo sí deshace (la prueba de que la de arriba prueba algo)' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        @(Start-Juicer -DeshacerTodo -Si 6>$null)[-1] | Should -Be 0
        Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.modo' | Should -BeNullOrEmpty
    }

    It '-Importar -Simular enseña lo que haría sin hacerlo' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $file = Join-Path (Get-JuicerHome) ('cli-export-' + [guid]::NewGuid().ToString('N') + '.json')
        try {
            [void](Export-JuicerConfig $file)
            [void](Undo-JuicerTweak 'juegos.modo')
            $snap = Get-MachineSnapshot $M
            $journal = Get-CliJournalText
            @(Start-Juicer -Importar $file -Simular -Si 6>$null)[-1] | Should -Be 0
            Get-MachineSnapshot $M | Should -Be $snap
            Get-CliJournalText | Should -Be $journal
        } finally { Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue }
    }

    It 'las acciones que no se pueden enseñar sin hacerlas se niegan con 2 antes de tocar nada' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $snap = Get-MachineSnapshot $M
        $journal = Get-CliJournalText
        $report = Join-Path (Get-JuicerHome) ('cli-informe-' + [guid]::NewGuid().ToString('N') + '.txt')
        $cases = @(
            @{ Name = 'LimitarFps'; Args = @{ LimitarFps = 'cs2.exe' } }
            @{ Name = 'OptimizarJuegos'; Args = @{ OptimizarJuegos = $true } }
            @{ Name = 'Mantener'; Args = @{ Mantener = $true } }
            @{ Name = 'MantenerJuegos'; Args = @{ MantenerJuegos = 'Activar' } }
            @{ Name = 'ModoMonitor'; Args = @{ ModoMonitor = 'VRR' } }
            @{ Name = 'MotorPacer'; Args = @{ MotorPacer = 'rtss' } }
            @{ Name = 'CalibrarJuego'; Args = @{ CalibrarJuego = 'cs2.exe' } }
            @{ Name = 'PantallaOled'; Args = @{ PantallaOled = 'Si' } }
            @{ Name = 'ProteccionAdultos'; Args = @{ ProteccionAdultos = 'Activar' } }
            @{ Name = 'BloquearWeb'; Args = @{ BloquearWeb = 'ejemplo.com' } }
            @{ Name = 'Instalar'; Args = @{ Instalar = 'Valve.Steam' } }
            @{ Name = 'RestaurarDiario'; Args = @{ RestaurarDiario = $true } }
            @{ Name = 'Exportar'; Args = @{ Exportar = $report } }
            @{ Name = 'Informe'; Args = @{ Informe = $report } }
            @{ Name = 'NuevaMedida'; Args = @{ NuevaMedida = $true } }
            @{ Name = 'MedirJuego'; Args = @{ MedirJuego = 30 } }
            @{ Name = 'ApuntarAjuste'; Args = @{ ApuntarAjuste = $true; AjusteCpu = 'CO -25' } }
            @{ Name = 'OlvidarAjuste'; Args = @{ OlvidarAjuste = $true } }
            @{ Name = 'ModoPrudente'; Args = @{ ModoPrudente = 'Activar'; Juego = 'cs2.exe' } }
            @{ Name = 'RestaurarPerfilesNvidia'; Args = @{ RestaurarPerfilesNvidia = $true } }
        )
        foreach ($c in $cases) {
            $a = $c.Args
            $out = @(Start-Juicer @a -Simular -Si 6>&1)
            $out[-1] | Should -Be 2 -Because $c.Name
            ($out | Out-String) | Should -BeLike "*-Simular no vale con -$($c.Name): no puede enseñarse sin hacerlo*" -Because $c.Name
        }
        Get-MachineSnapshot $M | Should -Be $snap
        Get-CliJournalText | Should -Be $journal
        Test-Path -LiteralPath $report | Should -BeFalse
    }

    It 'con -Simular siguen valiendo las acciones que enseñan o simulan' {
        @(Start-Juicer -Lista -Simular 6>$null)[-1] | Should -Be 0
        @(Start-Juicer -Revisar -Simular 6>$null)[-1] | Should -Be 0
        @(Start-Juicer -Aplicar 'juegos.modo' -Simular -Si 6>$null)[-1] | Should -Be 0
        Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.modo' | Should -BeNullOrEmpty
    }
}

Describe 'Comillas de los argumentos al volver a abrir como administrador' {
    BeforeAll {
        # The function lives in WinJuicer.ps1 (the relaunch runs before the module loads): take
        # it from the syntax tree and define it here, so it is tested as the pure function it is.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'WinJuicer.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-JuicerCommandLineArgument' }, $true)
        . ([scriptblock]::Create($fn.Extent.Text))

        # What CommandLineToArgvW (and so powershell.exe -File) makes of one quoted argument.
        function Read-CliQuoted {
            param([string]$Text)
            $sb = New-Object Text.StringBuilder
            $i = 1   # past the opening quote
            while ($i -lt $Text.Length) {
                $c = $Text[$i]
                if ($c -eq '\') {
                    $n = 0
                    while ($i -lt $Text.Length -and $Text[$i] -eq '\') { $n++; $i++ }
                    if ($i -lt $Text.Length -and $Text[$i] -eq '"') {
                        [void]$sb.Append('\', [int][math]::Floor($n / 2))
                        if ($n % 2 -eq 1) { [void]$sb.Append('"'); $i++ }
                    } else { [void]$sb.Append('\', $n) }
                } elseif ($c -eq '"') { return $sb.ToString() }
                else { [void]$sb.Append($c); $i++ }
            }
            throw 'Comilla sin cerrar'
        }
    }

    It 'un valor normal sólo se entrecomilla' {
        ConvertTo-JuicerCommandLineArgument 'C:\Archivos de programa\x.json' | Should -Be '"C:\Archivos de programa\x.json"'
        ConvertTo-JuicerCommandLineArgument '' | Should -Be '""'
    }

    It 'una barra final se duplica para no comerse la comilla de cierre' {
        ConvertTo-JuicerCommandLineArgument 'C:\Mi carpeta\' | Should -Be '"C:\Mi carpeta\\"'
        ConvertTo-JuicerCommandLineArgument 'C:\a\\' | Should -Be '"C:\a\\\\"'
    }

    It 'una comilla dentro se escapa, con sus barras anteriores duplicadas' {
        ConvertTo-JuicerCommandLineArgument 'dice "hola"' | Should -Be '"dice \"hola\""'
        ConvertTo-JuicerCommandLineArgument 'a\"b' | Should -Be '"a\\\"b"'
    }

    It 'lo que lee Windows es el valor de origen, sea el que sea' {
        foreach ($v in 'plano', 'C:\dir\', 'C:\dir\\', 'a"b', 'a\"b', 'a\\"b', '"', '\"', 'termina en comilla"', 'con espacios y \ sueltas\x') {
            Read-CliQuoted (ConvertTo-JuicerCommandLineArgument $v) | Should -Be $v -Because $v
        }
    }
}

Describe 'Parámetros: WinJuicer.ps1, Start-Juicer y el README no se separan' {
    BeforeAll {
        $script:ScriptParams = @(Get-CliScriptParams (Join-Path $script:Root 'WinJuicer.ps1'))
        $script:Readme = [IO.File]::ReadAllText((Join-Path $script:Root 'README.md'))
        $script:ScriptText = [IO.File]::ReadAllText((Join-Path $script:Root 'WinJuicer.ps1'))
        $i = $script:Readme.IndexOf('### Desde la línea de órdenes')
        $j = $script:Readme.IndexOf('## Recomendado para este equipo')
        $script:Cli = $script:Readme.Substring($i, $j - $i)
        $script:StartParams = @((Get-Command Start-Juicer).Parameters.Keys)
        # As it is read: without the marks of its links, bullets and bold, and wherever each line is folded.
        $script:ReadmePlain = ((($script:Readme -replace '\[([^\]]+)\]\([^)]+\)', '$1') -replace '(?m)^\s*- ', '') -replace '[`*]', '') -replace '\s+', ' '
    }

    It 'WinJuicer.ps1 tiene parámetros' {
        $script:ScriptParams.Count | Should -BeGreaterThan 30
    }

    It 'cada parámetro de WinJuicer.ps1 lo tiene Start-Juicer (y al revés)' {
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
        $startOnly = @($script:StartParams | Where-Object { $_ -notin $common -and $_ -notin $script:ScriptParams })
        $startOnly | Should -BeNullOrEmpty
        $missing = @($script:ScriptParams | Where-Object { $_ -notin $script:StartParams })
        $missing | Should -BeNullOrEmpty
    }

    It 'cada parámetro de WinJuicer.ps1 tiene su .PARAMETER' {
        $help = @([regex]::Matches($script:ScriptText, '(?m)^\.PARAMETER (\w+)') | ForEach-Object { $_.Groups[1].Value })
        $missing = @($script:ScriptParams | Where-Object { $_ -notin $help })
        $missing | Should -BeNullOrEmpty
        $extra = @($help | Where-Object { $_ -notin $script:ScriptParams })
        $extra | Should -BeNullOrEmpty
    }

    It 'cada parámetro de WinJuicer.ps1 sale en la lista de la línea de órdenes del README' {
        $missing = @($script:ScriptParams | Where-Object { $script:Cli -notmatch ('(?<![\w-])-' + $_ + '(?!\w)') })
        $missing | Should -BeNullOrEmpty
    }

    It 'el README dice que los códigos de salida valen desde una consola de administrador' {
        $script:Cli | Should -BeLike '*desde una consola de administrador*'
    }

    It 'cada archivo de src sale en la «Estructura» del README' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter '*.ps1' | ForEach-Object { $_.Name })
        $files.Count | Should -BeGreaterThan 20
        @($files | Where-Object { -not $script:Readme.Contains("  src/$_ ") }) | Should -BeNullOrEmpty
    }

    It 'cada pestaña de la ventana sale en la tabla del README, y ninguna que no exista' {
        $gui = [IO.File]::ReadAllText((Join-Path $script:Root 'src/Gui.ps1'))
        # The three inside «Ajustes» are not tabs of the window.
        $inner = 'Detalles', 'Preferencias', 'Perfiles'
        $tabs = @([regex]::Matches($gui, '<TabItem\b[^>]*\bHeader="([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notin $inner })
        $tabs.Count | Should -BeGreaterThan 8
        $from = $script:Readme.IndexOf('| Pestaña | Para qué es |', [StringComparison]::Ordinal)
        $from | Should -BeGreaterThan 0
        $table = [regex]::Match($script:Readme.Substring($from), '^(\|[^\n]*\n)+').Value
        $rows = @([regex]::Matches($table, '(?m)^\| \*\*([^*]+)\*\* \|') | ForEach-Object { $_.Groups[1].Value })
        @($tabs | Where-Object { $_ -notin $rows }) | Should -BeNullOrEmpty
        @($rows | Where-Object { $_ -notin $tabs }) | Should -BeNullOrEmpty
        $rows | Should -Be $tabs -Because 'quien lo lee las busca de izquierda a derecha'
    }

    It 'cada opción del menú de texto sale en el README, con su número' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'src/Console.ps1'), [ref]$null, [ref]$null)
        $menu = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-JuicerMainMenu' }, $true)
        $options = @([regex]::Matches($menu.Extent.Text, "@\('(\d+)', '([^']+)', '") | ForEach-Object { '{0,4}  {1}' -f $_.Groups[1].Value, $_.Groups[2].Value })
        $options.Count | Should -BeGreaterThan 15
        @($options | Where-Object { $script:Readme -notmatch ('(?m)^' + [regex]::Escape($_) + '( {2}|\r?$)') }) | Should -BeNullOrEmpty
    }

    It 'los enlaces del índice del README llevan a un título que existe' {
        # GitHub makes a title's link from its text: lower case, without punctuation, with hyphens for spaces.
        $text = [regex]::Replace($script:Readme, '(?s)```.*?```', '')
        $titles = @([regex]::Matches($text, '(?m)^#{1,6} (.+?)\r?$') | ForEach-Object { ($_.Groups[1].Value.ToLowerInvariant() -replace '[^\w\- ]', '') -replace ' ', '-' })
        $links = @([regex]::Matches($text, '\]\(#([^)]+)\)') | ForEach-Object { $_.Groups[1].Value })
        $links.Count | Should -BeGreaterThan 20
        @($links | Where-Object { $titles -cnotcontains $_ }) | Should -BeNullOrEmpty
    }

    It 'lo que admiten -ConectadoPor y -BloquearWeb sale en la línea de órdenes del README' {
        $set = @((Get-Command Start-Juicer).Parameters['ConectadoPor'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] })[0]
        $words = @($set.ValidValues) + @(& (Get-Module WinJuicer) { $script:ShieldPresets.Keys })
        $words.Count | Should -BeGreaterThan 12
        @($words | Where-Object { $script:Cli -cnotmatch ('(?<!\w)' + [regex]::Escape($_) + '(?!\w)') }) | Should -BeNullOrEmpty
    }

    It 'cada archivo de datos de Win Juicer sale en el README' {
        $names = @(foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter '*.ps1') {
                [regex]::Matches([IO.File]::ReadAllText($f.FullName), "Join-Path \(Get-JuicerHome\) '([^']+\.(?:json|csv))'") | ForEach-Object { $_.Groups[1].Value }
            })
        $names | Should -Contain 'conexion.json'
        $names | Should -Contain 'ultima-medida.csv'
        @($names | Where-Object { -not $script:Readme.Contains('`' + $_ + '`') }) | Should -BeNullOrEmpty
    }

    It 'cada archivo de pruebas sale en «Pruebas» del README' {
        $part = $script:Readme.Substring($script:Readme.LastIndexOf('## Pruebas', [StringComparison]::Ordinal))
        $files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' | ForEach-Object { $_.Name -replace '\.Tests\.ps1$', '' })
        $files.Count | Should -BeGreaterThan 20
        @($files | Where-Object { -not ($part.Contains('`' + $_ + '`') -or $part.Contains('`' + $_ + '.Tests.ps1`')) }) | Should -BeNullOrEmpty
    }

    It 'los niveles de «Mi red» del README son los que usa el programa' {
        $n = & (Get-Module WinJuicer) { @{ Some = $script:NetAddedSome; Play = $script:NetAddedPlay; Broken = $script:NetAddedBroken } }
        $text = 'menos de {0} ms, «{1}»; desde {0}, «{2}»; desde {3}, «{4}»; desde {5}, «{6}»' -f $n.Some, (Get-JuicerAddedWord 0), (Get-JuicerAddedWord $n.Some), $n.Play, (Get-JuicerAddedWord $n.Play), $n.Broken, (Get-JuicerAddedWord $n.Broken)
        $script:ReadmePlain.Contains($text) | Should -BeTrue -Because $text
    }

    It 'el README lleva entera «Necesito ayuda ahora», para leerla desde un móvil' {
        Mock -ModuleName WinJuicer Test-JuicerShield { $false }
        # With an administrator and another one already there, it is the one that has every step.
        $help = @(Get-JuicerShieldHelp -Accounts @{ IsAdmin = $true; OtherAdmins = 1; Note = '' })
        $help.Count | Should -BeGreaterThan 3
        # A line that only opens a list («Los pasos:») may be said in other words.
        $lines = @($help | ForEach-Object { $_.Title; $_.Lines } | Where-Object { $_ -and $_ -notlike '*:' } | ForEach-Object { ($_ -replace '^- ', '') -replace '\s+', ' ' })
        $lines.Count | Should -BeGreaterThan 20
        @($lines | Where-Object { -not $script:ReadmePlain.Contains($_) }) | Should -BeNullOrEmpty
        # Where those ideas come from is said beside them.
        $script:ReadmePlain | Should -BeLike '*estudios sobre dejar de fumar; para la pornografía hay menos pruebas.*'
    }

    It 'el README y el programa dicen lo mismo de la búsqueda segura en Firefox' {
        $text = 'la búsqueda segura de Google y Bing la pone el filtro de CleanBrowsing, no una regla del navegador'
        (@(Get-JuicerShieldExplanation 1) -join ' ').Contains($text) | Should -BeTrue
        $script:ReadmePlain.Contains($text) | Should -BeTrue
    }

    It 'las direcciones y los nombres de la protección que da el README son los del programa' {
        $s = & (Get-Module WinJuicer) {
            @{ Strict = $script:ShieldDns[$script:ShieldLevels[2].Dns[0]].V4; Even = $script:ShieldDns[$script:ShieldLevels[1].Dns[0]].V4; Names = @($script:ShieldTextName, $script:ShieldTextPlace) }
        }
        # Somebody may read them out at a hotel's reception.
        $text = '{0} (nivel estricto) o {1} (equilibrado)' -f ($s.Strict -join ' y '), ($s.Even -join ' y ')
        $script:ReadmePlain.Contains($text) | Should -BeTrue -Because $text
        # Whoever is contacted is said.
        @($s.Names | Where-Object { -not $_ -or -not $script:ReadmePlain.Contains($_) }) | Should -BeNullOrEmpty
    }

    It 'las cifras de medir juegos y red que da el README son las del programa' {
        $n = & (Get-Module WinJuicer) { @{ Runs = $script:ProofRuns; Clicks = $script:ProofClicks; Down = $script:NetOwnDownMbps; Up = $script:NetOwnUpMbps; Watch = $script:NetWatchMinMinutes } }
        $n.Runs | Should -Be 2 -Because 'el README dice «dos veces con él y dos sin él»'
        $up = $n.Up.ToString([Globalization.CultureInfo]::InvariantCulture).Replace('.', ',')
        foreach ($text in 'mide la misma escena dos veces con él y dos sin él', "si hay $($n.Clicks) clics o más en cada medida", "vale desde $($n.Down) Mb/s de bajada o $up de subida", "si las dos duraron al menos $($n.Watch) minutos") {
            $script:ReadmePlain.Contains($text) | Should -BeTrue -Because $text
        }
    }
}

Describe 'Línea de órdenes: correcciones de la revisión' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
    }

    It 'los colores de nivel de la consola siguen siendo de consola (la ventana tiene los suyos)' {
        & (Get-Module WinJuicer) { $script:LevelColors[1] } | Should -Be 'Green'
        & (Get-Module WinJuicer) { $script:GuiLevelColors[1] } | Should -Be '#4CC38A'
        $t = Find-JuicerTweak 'juegos.modo'
        $Error.Clear()
        Write-JuicerTweakLine 1 $t (Get-JuicerTweakState $t) $null 6>$null
        @($Error | Where-Object { "$_" -like '*ForegroundColor*' }).Count | Should -Be 0
    }

    It 'una ruta relativa de -Exportar es la de la carpeta de PowerShell, no la del proceso' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('wjcli-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        Push-Location $dir
        try {
            @(Start-Juicer -Exportar 'config.json' 6>$null)[-1] | Should -Be 0
            Test-Path -LiteralPath (Join-Path $dir 'config.json') | Should -BeTrue
            @(Start-Juicer -Importar 'config.json' -Simular -Si 6>$null)[-1] | Should -Be 0
        } finally {
            Pop-Location
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'un modificador solo no abre la ventana como si nada: dice con qué va' {
        Mock -ModuleName WinJuicer Show-JuicerGui { throw 'no debería abrirse' }
        $out = @(Start-Juicer -Prioridad Latencia -Juego 'cs2.exe' 6>&1)
        $out[-1] | Should -Be 2
        ($out -join ' ') | Should -BeLike '*no hace nada por sí solo*'
        @(Start-Juicer -Simular 6>$null)[-1] | Should -Be 2
    }

    It 'cambios junto a una acción que vuelve antes no se pierden en silencio' {
        @(Start-Juicer -Perfil Seguro -OptimizarJuegos -Si 6>$null)[-1] | Should -Be 2
        @(Start-Juicer -Equipo -Aplicar 'juegos.modo' -Si 6>$null)[-1] | Should -Be 2
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It '-Fps y -MedirJuego se comprueban antes de cualquier acción' {
        @(Start-Juicer -OptimizarJuegos -Fps 14 -Si 6>$null)[-1] | Should -Be 2
        @(Start-Juicer -CalibrarJuego 'cs2.exe' -MedirJuego 3 -Si 6>$null)[-1] | Should -Be 2
    }

    It 'deshacer el ritmo de un juego quita también lo que esperaba a que se cerrara' {
        $M.Backend.State.FpsBackend = 'nvidia'
        [void](Add-JuicerFpsLimit 'cs2.exe' 141)
        [void](Add-JuicerPacerPending 'cs2.exe' 'Set' 144)
        (Undo-JuicerTweak 'fps:cs2.exe').Outcome | Should -Be 'Deshecho'
        @(Get-JuicerPacerPending) | Should -Not -Contain 'cs2.exe'
    }
}

Describe 'Ventana: la cola de tareas' {
    It 'lo de fondo que arranca al acabar otra tarea va detrás de lo que espera' {
        & (Get-Module WinJuicer) {
            $saved = $script:Gui
            try {
                $script:Gui = @{ Queue = (New-Object System.Collections.ArrayList); Task = $null }
                [void]$script:Gui.Queue.Add(@{ Status = 'Juego'; Work = 'GamePage'; Arguments = @{ Exe = 'cs2.exe' }; Quiet = $false })
                Start-JuicerGuiTask 'Portadas' 'Covers' @{ Batch = 2 } { } -Quiet
                $script:Gui.Queue.Count | Should -Be 2
                $script:Gui.Queue[0].Work | Should -Be 'GamePage'
                $script:Gui.Queue[1].Work | Should -Be 'Covers'
                $script:Gui.Task | Should -BeNullOrEmpty
            } finally {
                $script:Gui = $saved
            }
        }
    }
}

Describe 'Órdenes que no van juntas' {
    BeforeAll {
        # Every order, with the arguments that make it one. The protection's, only to ask: a test must
        # never turn it on where it runs.
        $script:CliOrders = [ordered]@{
            Perfil = @{ Perfil = 'Seguro' }; Recomendado = @{ Recomendado = $true }; Aplicar = @{ Aplicar = 'juegos.modo' }; Deshacer = @{ Deshacer = 'juegos.modo' }
            DeshacerTodo = @{ DeshacerTodo = $true }; QuitarApps = @{ QuitarApps = 'Microsoft.BingNews' }; Dns = @{ Dns = 'Google' }; Importar = @{ Importar = 'no-existe.json' }
            RestaurarDiario = @{ RestaurarDiario = $true }; RestaurarPerfilesNvidia = @{ RestaurarPerfilesNvidia = $true }; Lista = @{ Lista = $true }; Revisar = @{ Revisar = $true }
            Estado = @{ Estado = $true }; Informe = @{ Informe = 'no.txt' }; Diagnostico = @{ Diagnostico = $true }; PantallaOled = @{ PantallaOled = 'Si' }; ModoMonitor = @{ ModoMonitor = 'VRR' }
            ProteccionAdultos = @{ ProteccionAdultos = 'Estado' }; Mantener = @{ Mantener = $true }; MantenerJuegos = @{ MantenerJuegos = 'Desactivar' }; Juegos = @{ Juegos = $true }
            OptimizarJuegos = @{ OptimizarJuegos = $true }; MotorPacer = @{ MotorPacer = 'Auto' }; ModoPrudente = @{ ModoPrudente = 'Activar' }; CalibrarJuego = @{ CalibrarJuego = 'cs2.exe' }
            LimitarFps = @{ LimitarFps = 'cs2.exe' }; MedirJuego = @{ MedirJuego = 30 }; OlvidarAjuste = @{ OlvidarAjuste = $true }; ApuntarAjuste = @{ ApuntarAjuste = $true }
            Medir = @{ Medir = $true }; NuevaMedida = @{ NuevaMedida = $true }; Exportar = @{ Exportar = 'no.json' }; Equipo = @{ Equipo = $true }; Instalar = @{ Instalar = 'Valve.Steam' }
            Conexion = @{ Conexion = $true }; MiRed = @{ MiRed = $true }; Novedades = @{ Novedades = $true }; Desinstalar = @{ Desinstalar = $true }
        }
        # What goes with an order and is not one.
        $script:CliModifiers = 'AjusteCpu', 'AjusteGpu', 'HerramientaGpu', 'Juego', 'Prioridad', 'NivelProteccion', 'BloquearWeb', 'Fps', 'Simular', 'Si', 'AceptoRiesgos', 'SinPuntoDeRestauracion', 'Consola', 'SinCarga', 'ConectadoPor'
        $script:CliChanges = 'Perfil', 'Recomendado', 'Aplicar', 'Deshacer', 'DeshacerTodo', 'QuitarApps', 'Dns', 'Importar'
        $script:CliSetup = 'PantallaOled', 'ModoMonitor', 'MotorPacer'
        $script:CliPace = 'LimitarFps', 'CalibrarJuego', 'OptimizarJuegos'

        # Whether both run, as the README tells it.
        function Test-CliPair {
            param([string]$One, [string]$Two)
            if ($One -in $script:CliChanges -and $Two -in $script:CliChanges) { return $true }
            if ($One -in $script:CliSetup -and $Two -in ($script:CliSetup + $script:CliPace)) { return $true }
            if ($Two -in $script:CliSetup -and $One -in $script:CliPace) { return $true }
            ($One -in 'Medir', 'NuevaMedida') -and ($Two -in 'Medir', 'NuevaMedida')
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
    }

    It 'cada parámetro es una orden o algo que va con una' {
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
        $known = @($CliOrders.Keys) + $CliModifiers
        @((Get-Command Start-Juicer).Parameters.Keys | Where-Object { $_ -notin $common -and $_ -notin $known }) | Should -BeNullOrEmpty
    }

    It 'cualquier pareja o se hace entera o se rechaza' {
        $names = @($CliOrders.Keys)
        $wrong = @(for ($i = 0; $i -lt $names.Count; $i++) {
                for ($j = $i + 1; $j -lt $names.Count; $j++) {
                    $said = [string](Test-JuicerCliArguments -Asked @($names[$i], $names[$j]))
                    if ((Test-CliPair $names[$i] $names[$j]) -ne (-not $said)) { "$($names[$i]) + $($names[$j]): $said" }
                }
            })
        $wrong -join "`n" | Should -BeNullOrEmpty
        # Three at once: one that does not fit is enough.
        Test-JuicerCliArguments -Asked 'ModoMonitor', 'MotorPacer', 'LimitarFps' | Should -BeNullOrEmpty
        Test-JuicerCliArguments -Asked 'ModoMonitor', 'MotorPacer', 'Perfil' | Should -BeLike '*no va junto a*'
    }

    It 'la línea de órdenes conoce cada orden, la rechaza con otra y no toca nada' {
        $before = Get-MachineSnapshot $M
        foreach ($name in $CliOrders.Keys) {
            $other = if ($name -eq 'Novedades') { 'Lista' } else { 'Novedades' }
            $call = $CliOrders[$name].Clone()
            $call[$other] = $true
            $out = @(Start-Juicer @call -Si 6>&1)
            $out[-1] | Should -Be 2 -Because $name
            $text = Get-CliText $out
            $text | Should -BeLike '*no va junto a*ejecútalos por separado*' -Because $name
            $text | Should -Match "-$name\b" -Because $name
        }
        Get-MachineSnapshot $M | Should -Be $before
        Get-CliJournalText | Should -Be ''
    }

    It '-MedirJuego con -CalibrarJuego es cuánto medir, no otra orden' {
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { @() }
        Mock -ModuleName WinJuicer Get-JuicerFrameGenMeasureWarning { '' }
        @(Start-Juicer -CalibrarJuego 'cs2.exe' -MedirJuego 90 -Si 6>$null)[-1] | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerPacerCalibration -Times 1 -Exactly -ParameterFilter { $Seconds -eq 90 }
    }

    It '-Prioridad sin nada a lo que ponérsela se dice antes de hacer lo demás' {
        Mock -ModuleName WinJuicer Set-JuicerPacerEngine { return }
        @(Start-Juicer -MotorPacer 'Auto' -Prioridad Latencia -Si 6>$null)[-1] | Should -Be 2
        Should -Invoke -ModuleName WinJuicer Set-JuicerPacerEngine -Times 0 -Exactly
    }

    It '-SinCarga y -ConectadoPor son de -MiRed: solos, o con otra orden, se dice y no se hace nada' {
        Mock -ModuleName WinJuicer Show-JuicerConnection { throw 'no debería probar nada' }
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet { throw 'no debería medir nada' }
        $out = @(Start-Juicer -SinCarga 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*-SinCarga va con -MiRed.*'
        $out = @(Start-Juicer -ConectadoPor 'Router' -Conexion 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*-ConectadoPor va con -MiRed.*'
        # What -MiRed does with -Simular is told, not refused.
        Test-JuicerCliArguments -Asked @('MiRed') -Given @('MiRed', 'SinCarga', 'ConectadoPor', 'Simular') -Simulate | Should -BeNullOrEmpty
    }

    It 'cómo usas el monitor, el motor y todos los juegos, en una sola orden' {
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { @{ Name = 'Monitor de prueba' } }
        Mock -ModuleName WinJuicer Format-JuicerMonitor { 'Monitor de prueba' }
        Mock -ModuleName WinJuicer Set-JuicerMonitorOled { $true }
        Mock -ModuleName WinJuicer Set-JuicerMonitorMode { return }
        Mock -ModuleName WinJuicer Set-JuicerPacerEngine { return }
        Mock -ModuleName WinJuicer Get-JuicerGames { @() }
        Mock -ModuleName WinJuicer Get-JuicerGameStatus { @() }
        Mock -ModuleName WinJuicer Invoke-JuicerGameSetup { @{ Id = 'x'; Title = 'Juego'; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() } }
        @(Start-Juicer -PantallaOled 'Si' -ModoMonitor 'VRR' -MotorPacer 'Auto' -OptimizarJuegos -Si 6>$null)[-1] | Should -Be 0
        foreach ($f in 'Set-JuicerMonitorOled', 'Set-JuicerMonitorMode', 'Set-JuicerPacerEngine', 'Invoke-JuicerGameSetup') { Should -Invoke -ModuleName WinJuicer $f -Times 1 -Exactly }
        # A game that could not be moved to the other engine stops the rest.
        Mock -ModuleName WinJuicer Set-JuicerPacerEngine { @{ Id = 'x'; Title = 'Juego'; Outcome = 'Error'; Message = 'No'; Reboot = 'No'; Changes = @() } }
        @(Start-Juicer -MotorPacer 'Auto' -OptimizarJuegos -Si 6>$null)[-1] | Should -Be 1
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 1 -Exactly
    }

    It 'activar la protección y bloquear una web en la misma orden hace las dos' {
        $script:CliShield = New-Object System.Collections.ArrayList
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        Mock -ModuleName WinJuicer Invoke-JuicerShieldCli { [void]$script:CliShield.Add($What); 0 }
        @(Start-Juicer -ProteccionAdultos Activar -BloquearWeb 'ejemplo.com' -Si 6>$null)[-1] | Should -Be 0
        @($CliShield) | Should -Be @('Activar', 'Bloquear')
        $CliShield.Clear()
        @(Start-Juicer -BloquearWeb 'ejemplo.com' -Si 6>$null)[-1] | Should -Be 0
        @($CliShield) | Should -Be @('Bloquear')
        $CliShield.Clear()
        foreach ($what in 'Estado', 'Comprobar', 'Mantener', 'Ayuda') {
            @(Start-Juicer -ProteccionAdultos $what -BloquearWeb 'ejemplo.com' -Si 6>$null)[-1] | Should -Be 2 -Because $what
        }
        $CliShield.Count | Should -Be 0
    }
}

Describe 'Deshacer desde la línea de órdenes pregunta' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'pref.oscuro'))
    }
    AfterEach {
        Clear-CliJournal
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It '-DeshacerTodo: con un no, nada; con un sí, todo' {
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        $out = @(Start-Juicer -DeshacerTodo 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Modo juego*No se ha deshecho nada.*'
        (Read-JuicerJournal).Count | Should -Be 2
        Mock -ModuleName WinJuicer Read-Host { 's' }
        @(Start-Juicer -DeshacerTodo 6>$null)[-1] | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'sin nadie que conteste no deshace nada: lo dice y sale con 2' {
        Mock -ModuleName WinJuicer Read-Host { $null }
        $out = @(Start-Juicer -DeshacerTodo 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*No hay nadie para contestar: añade -Si*'
        # With powershell -NonInteractive, Read-Host throws instead.
        Mock -ModuleName WinJuicer Read-Host { throw (New-Object System.InvalidOperationException 'NonInteractive') }
        @(Start-Juicer -DeshacerTodo 6>$null)[-1] | Should -Be 2
        @(Start-Juicer -Aplicar 'juegos.ventana' 6>$null)[-1] | Should -Be 2
        (Read-JuicerJournal).Count | Should -Be 2
    }

    It '-Deshacer: uno por su nombre no pregunta; varios, sí' {
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        @(Start-Juicer -Deshacer 'juegos.modo', 'pref.oscuro' 6>$null)[-1] | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 2
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        @(Start-Juicer -Deshacer 'juegos.modo' 6>$null)[-1] | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 1
    }

    It '-Deshacer X -Aplicar Y con un no a lo segundo: lo deshecho se cuenta igual' {
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        $out = @(Start-Juicer -Deshacer 'juegos.modo' -Aplicar 'juegos.ventana' 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -Match '\[ok\]\s+Modo juego'
        Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.modo' | Should -BeNullOrEmpty
        Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.ventana' | Should -BeNullOrEmpty
    }

    It 'con -Si no quita las tareas que siguen activas: dice cómo' {
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' }; @{ Id = 'TuneWatch'; What = 'la tarea que vigila tu ajuste fino al iniciar sesión' } }
        Mock -ModuleName WinJuicer Disable-JuicerActiveTasks { return }
        $out = @(Start-Juicer -DeshacerTodo -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*-MantenerJuegos Desactivar y -OlvidarAjuste*'
        Should -Invoke -ModuleName WinJuicer Disable-JuicerActiveTasks -Times 0 -Exactly
    }
}

Describe 'Códigos de salida y avisos de la línea de órdenes' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
    }
    AfterEach { Clear-CliJournal }

    It 'lo que falló o Windows no mantuvo es un 1; lo que espera a un juego, no' {
        Get-JuicerExitCode @(@{ Outcome = 'Aplicado' }, @{ Outcome = 'Pendiente' }, @{ Outcome = 'NoAplica' }) | Should -Be 0
        Get-JuicerExitCode @() | Should -Be 0
        Get-JuicerExitCode @(@{ Outcome = 'Aplicado' }, @{ Outcome = 'NoSeMantuvo' }) | Should -Be 1
        Get-JuicerExitCode @(@{ Outcome = 'Error' }) | Should -Be 1
        # A PC that takes the write and does nothing with it.
        $M.Backend.RegWrite = { return }
        @(Start-Juicer -Aplicar 'pref.oscuro' -Si -SinPuntoDeRestauracion 6>$null)[-1] | Should -Be 1
    }

    It '-Lista trae los nombres de las apps y de los programas, aunque las apps no se puedan leer' {
        $text = Get-CliText @(Start-Juicer -Lista 6>&1)
        $text | Should -BeLike '*Apps que se pueden quitar (-QuitarApps)*Microsoft.BingNews*Programas para instalar (-Instalar)*Valve.Steam*'
        $M.Backend.AppxRead = { throw 'sin Appx' }
        $out = @(Start-Juicer -Lista 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Microsoft.BingNews*Valve.Steam*'
    }

    It 'un nombre que casi es: dice cuál puede ser' {
        $out = @(Start-Juicer -QuitarApps 'BingNew' -Si 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*No sé quitar «BingNew». ¿Quizá: Microsoft.BingNews (Noticias)?*'
        $out = @(Start-Juicer -QuitarApps 'zzzzz' -Si 6>&1)
        (Get-CliText $out) | Should -BeLike '*Los nombres salen con -Lista.*'
        $out = @(Start-Juicer -Instalar 'Steam' -Si 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*Valve.Steam (Steam*'
    }

    It '-Importar con sólo preferencias: las enseña, pregunta, y si ya están no pregunta' {
        $file = Join-Path $TestDrive 'preferencias.json'
        [IO.File]::WriteAllText($file, '{ "Version": 1, "Tweaks": [], "Toggles": { "pref.oscuro": true }, "Apps": [], "Dns": null }')
        $before = Get-MachineSnapshot $M
        $out = @(Start-Juicer -Importar $file -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Tema oscuro*'
        Get-MachineSnapshot $M | Should -Be $before
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        $out = @(Start-Juicer -Importar $file 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Tema oscuro: sí*'
        Get-MachineSnapshot $M | Should -Be $before
        @(Start-Juicer -Importar $file -Si 6>$null)[-1] | Should -Be 0
        Get-JuicerJournalEntry (Read-JuicerJournal) 'pref.oscuro' | Should -Not -BeNullOrEmpty
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        $out = @(Start-Juicer -Importar $file 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Ya está todo aplicado.*'
    }

    It '-Informe, -Diagnostico y -MantenerJuegos hacen lo suyo y salen con 0' {
        Mock -ModuleName WinJuicer Get-JuicerAudit { @{ Area = 'Windows'; Severity = 'Medio'; Title = 'Algo que mirar'; Detail = 'Detalle.'; Fix = ''; Go = '' } }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Cpu = @{}; Gpus = @(); Modules = @() } }
        Mock -ModuleName WinJuicer Format-JuicerHardwareSummary { 'Un PC de prueba' }
        Mock -ModuleName WinJuicer Register-JuicerUpkeep { return }
        $report = Join-Path $TestDrive 'informe.txt'
        $out = @(Start-Juicer -Informe $report 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Informe guardado en*Revísalo antes de publicarlo*'
        [IO.File]::ReadAllText($report) | Should -BeLike '*Win Juicer, *Algo que mirar*'
        [IO.File]::ReadAllText($report) | Should -BeLike '*Lo que ha cambiado Win Juicer*'
        $out = @(Start-Juicer -Diagnostico 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Algo que mirar*'
        $out = @(Start-Juicer -MantenerJuegos Activar -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Activado: al iniciar sesión*'
        Should -Invoke -ModuleName WinJuicer Register-JuicerUpkeep -Times 1 -Exactly
    }

    It 'si la ventana falla donde nadie ve la consola, el menú de texto no se abre ahí' {
        Mock -ModuleName WinJuicer Show-JuicerGui { throw 'sin WPF' }
        Mock -ModuleName WinJuicer Test-JuicerNoConsole { $true }
        Mock -ModuleName WinJuicer Resolve-JuicerWindowFailure { 7 }
        Mock -ModuleName WinJuicer Show-JuicerMainMenu { throw 'no debería abrirse' }
        Mock -ModuleName WinJuicer Update-JuicerCopy { return }
        @(Start-Juicer 6>$null)[-1] | Should -Be 7
        Should -Invoke -ModuleName WinJuicer Show-JuicerMainMenu -Times 0 -Exactly
        Should -Invoke -ModuleName WinJuicer Update-JuicerCopy -Times 0 -Exactly
    }

    It 'sin carpeta de datos en la que fiarse lo dice y sale con 1; la protección sigue' {
        Mock -ModuleName WinJuicer Get-JuicerHome { throw 'La carpeta de datos es de otra cuenta.' }
        Mock -ModuleName WinJuicer Invoke-JuicerShieldCli { 0 }
        $out = @(Start-Juicer -Lista 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*La carpeta de datos es de otra cuenta.*'
        @(Start-Juicer -ProteccionAdultos Mantener 6>$null)[-1] | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerShieldCli -Times 1 -Exactly
    }

    It 'lo que aquí no aplica se nombra con su motivo, y no se dice que está todo aplicado' {
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber' 'String' '19045'
        $out = @(Start-Juicer -Aplicar 'fondo.recall' -Si 6>&1)
        $out[-1] | Should -Be 0
        $text = Get-CliText $out
        $text | Should -BeLike '*Se queda fuera:*no aplica en este equipo. Recall sólo existe en Windows 11 24H2*No queda nada más que aplicar.*'
        $text | Should -Not -BeLike '*Ya está todo aplicado*'
        # Applied for real: then it is.
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        (Get-CliText @(Start-Juicer -Aplicar 'juegos.modo' -Si 6>&1)) | Should -BeLike '*Ya está todo aplicado.*'
    }

    It 'lo que no se puede leer se nombra y es un 1, también si lo demás se aplica' {
        Mock -ModuleName WinJuicer Get-JuicerTweakState { @{ State = 'Error'; Reason = 'Acceso denegado.'; Undoable = $false; Pending = @() } } -ParameterFilter { $Tweak.Id -eq 'juegos.modo' }
        $out = @(Start-Juicer -Aplicar 'juegos.modo' -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*no se ha podido leer cómo está. Acceso denegado.*No queda nada más que aplicar.*'
        @(Start-Juicer -Aplicar 'juegos.modo', 'pref.oscuro' -Si -SinPuntoDeRestauracion 6>$null)[-1] | Should -Be 1
        Get-JuicerJournalEntry (Read-JuicerJournal) 'pref.oscuro' | Should -Not -BeNullOrEmpty
    }

    It '-Revisar no da por bueno lo que no ha podido mirar' {
        Mock -ModuleName WinJuicer Get-JuicerDrift { @() }
        Mock -ModuleName WinJuicer Get-JuicerDriftUnread { @{ Id = 'juegos.modo'; Title = 'Modo juego'; State = 'Error'; Reason = 'Acceso denegado.' } }
        $out = @(Start-Juicer -Revisar 6>&1)
        $out[-1] | Should -Be 1
        $text = Get-CliText $out
        $text | Should -BeLike '*No se ha podido revisar:*Modo juego: no se ha podido leer cómo está. Acceso denegado.*Lo demás que aplicó Win Juicer sigue en su sitio.*'
        $text | Should -Not -BeLike '*Todo lo que aplicó*'
    }

    It '-QuitarApps avisa de lo que se borra con la app, también con -Si' {
        $M.Backend.State.Appx['Microsoft.MicrosoftStickyNotes'] = @{ Installed = $true; Provisioned = $false }
        $out = @(Start-Juicer -QuitarApps 'Microsoft.MicrosoftStickyNotes' -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Se borra también lo que guarda dentro.*vacía, y sólo en tu cuenta.*tus notas se pierden para siempre.*'
        $M.Backend.State.Appx.ContainsKey('Microsoft.MicrosoftStickyNotes') | Should -BeTrue
    }

    It '-LimitarFps es la excepción: pone el ritmo con RivaTuner aunque el juego tenga antitrampas' {
        $M.Backend.State.FpsBackend = 'rtss'
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        $cheatDir = Join-Path $TestDrive 'conantitrampas'
        New-Item -ItemType Directory -Path (Join-Path $cheatDir 'EasyAntiCheat') -Force | Out-Null
        $library = Read-JuicerLibraryState
        $library.Exe['steam:77'] = Join-Path $cheatDir 'conantitrampas.exe'
        Save-JuicerLibraryState $library
        try {
            # From anywhere else it is refused.
            (Set-JuicerPacerFps 'conantitrampas.exe' 120).Outcome | Should -Be 'NoAplica'
            @(Start-Juicer -LimitarFps 'conantitrampas.exe' -Fps 120 -Si 6>$null)[-1] | Should -Be 0
            $M.Backend.State.FpsLimits['conantitrampas.exe'] | Should -Be 120
            # And without a rate, the one for the screen: the same permission goes along.
            Mock -ModuleName WinJuicer Add-JuicerFpsLimit { @{ Id = 'x'; Title = 'x'; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() } }
            @(Start-Juicer -LimitarFps 'conantitrampas.exe' -Si 6>$null)[-1] | Should -Be 0
            Should -Invoke -ModuleName WinJuicer Add-JuicerFpsLimit -Times 1 -Exactly -ParameterFilter { $AllowAntiCheat }
        } finally {
            Remove-Item -LiteralPath (Get-JuicerPacerPath), (Get-JuicerLibraryPath) -Force -ErrorAction SilentlyContinue
        }
    }

    It 'calibrar sale con lo que pasó con el ritmo que propuso' {
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { New-JuicerFinding 'Juego: a.exe' 'Info' 'medida' }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationProposal { @{ Exe = 'a.exe'; Old = 171; New = 150 } }
        Mock -ModuleName WinJuicer Save-JuicerPacerCalibration { $f = New-JuicerFinding 'Juego: a.exe' 'Medio' 'No se ha podido poner'; $f.Outcome = $script:CliPacerOutcome; $f }
        foreach ($t in @(@('Aplicado', 0), @('Pendiente', 0), @('Error', 1), @('NoSeMantuvo', 1))) {
            $script:CliPacerOutcome = $t[0]
            @(Start-Juicer -CalibrarJuego 'a.exe' -Si 6>$null)[-1] | Should -Be $t[1] -Because $t[0]
        }
    }

    It 'calibrar no toca con -Si un ritmo elegido a mano: se queda, lo dice y sale con 0' {
        $script:CliOwn = 90
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerFrameGenMeasureWarning { '' }
        Mock -ModuleName WinJuicer Get-JuicerShaderWarning { '' }
        Mock -ModuleName WinJuicer Get-JuicerPacerFps { if ($script:CliOwn -lt 0) { throw 'no se puede leer' }; $script:CliOwn }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { New-JuicerFinding 'Juego: a.exe' 'Info' 'medida' }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationProposal { @{ Exe = 'a.exe'; Old = 90; New = 120 } }
        Mock -ModuleName WinJuicer Save-JuicerPacerCalibration { $f = New-JuicerFinding 'Juego: a.exe' 'Ok' 'Puesto'; $f.Outcome = 'Aplicado'; $f }
        $out = @(Start-Juicer -CalibrarJuego 'a.exe' -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*No se ha cambiado: los 90 FPS los elegiste tú. Para aplicarlo: -LimitarFps a.exe -Fps 120*'
        # Not knowing is not «there is none», and that did fail.
        $script:CliOwn = -1
        $out = @(Start-Juicer -CalibrarJuego 'a.exe' -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*no se ha podido leer si el ritmo de a.exe lo elegiste tú*'
        # With somebody there it is asked, once told; nobody answering is a 2, and -Si is not what to add.
        $script:CliOwn = 90
        Mock -ModuleName WinJuicer Read-Host { $null }
        $out = @(Start-Juicer -CalibrarJuego 'a.exe' 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*Los 90 FPS de ahora los elegiste tú.*con -LimitarFps a.exe -Fps 90.*'
        (Get-CliText $out) | Should -Not -BeLike '*añade -Si*'
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 0 -Exactly
        Mock -ModuleName WinJuicer Read-Host { 's' }
        @(Start-Juicer -CalibrarJuego 'a.exe' 6>$null)[-1] | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 1 -Exactly
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It '-Perfil se aplica entero y avisa de lo que no conviene en este equipo' {
        $script:CliIds = @()
        Mock -ModuleName WinJuicer Get-JuicerProfile { Find-JuicerTweak 'juegos.modo'; Find-JuicerTweak 'juegos.raton' }
        Mock -ModuleName WinJuicer Split-JuicerPending { @{ Todo = @($Tweaks); LeftOut = @() } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweakSet { $script:CliIds = @($Tweaks | ForEach-Object { $_.Id }); @{ Id = 'x'; Title = 'x'; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() } }
        Mock -ModuleName WinJuicer Get-JuicerConsoleAdvice { @{ 'juegos.modo' = @{ Verdict = 'NoRecomendado'; Reason = 'Aquí no sirve.' } } }
        $out = @(Start-Juicer -Perfil Rendimiento -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Aviso: «*Modo juego*» no conviene en este equipo: Aquí no sirve.*'
        $CliIds | Should -Be @('juegos.modo', 'juegos.raton')
        # What is asked for by its name has been chosen: no notice.
        (Get-CliText @(Start-Juicer -Aplicar 'juegos.modo' -Si 6>&1)) | Should -Not -BeLike '*no conviene*'
        Mock -ModuleName WinJuicer Get-JuicerConsoleAdvice { @{} }
        (Get-CliText @(Start-Juicer -Perfil Rendimiento -Si 6>&1)) | Should -Not -BeLike '*no conviene*'
    }

    It 'calibrar y medir un juego: avisa si han cambiado los sombreadores, y siempre empieza a los 10 segundos' {
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerFrameGenMeasureWarning { '' }
        Mock -ModuleName WinJuicer Get-JuicerShaderWarning { "Ha cambiado el driver para $Exe." }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationProposal { $null }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { New-JuicerFinding 'Juego: a.exe' 'Info' 'medida' }
        Mock -ModuleName WinJuicer Invoke-JuicerFrameCapture { New-JuicerFinding 'Juego: a.exe' 'Info' 'medida' }
        (Get-CliText @(Start-Juicer -CalibrarJuego 'a.exe' 6>&1)) | Should -BeLike '*Ha cambiado el driver para a.exe.*Tienes 10 segundos para volver al juego. Un pitido dice que empieza y dos que ha acabado.*'
        (Get-CliText @(Start-Juicer -MedirJuego 30 -Juego 'a.exe' 6>&1)) | Should -BeLike '*Ha cambiado el driver para a.exe.*'
        (Get-CliText @(Start-Juicer -MedirJuego 30 6>&1)) | Should -Not -BeLike '*Ha cambiado el driver*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerFrameCapture -Times 2 -Exactly -ParameterFilter { -not $WaitKey -and $Delay -eq 10 }
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerPacerCalibration -Times 1 -Exactly -ParameterFilter { -not $WaitKey }
    }

    It 'la carpeta de datos apartada se cuenta en la primera orden' {
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'carpeta-apartada.txt'), 'C:\ProgramData\WinJuicer.apartada')
        (Get-CliText @(Start-Juicer -Novedades 6>&1)) | Should -BeLike '*La carpeta de datos de Win Juicer la había creado otra cuenta*'
        (Get-CliText @(Start-Juicer -Novedades 6>&1)) | Should -Not -BeLike '*La carpeta de datos de Win Juicer*'
    }
}

Describe 'Sin nadie que conteste, un 2 en cada orden que pregunta' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
        Mock -ModuleName WinJuicer Read-Host { $null }
        Mock -ModuleName WinJuicer Write-JuicerShieldState { return }
    }
    AfterEach {
        Clear-CliJournal
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It 'la protección: activar, subir y bloquear no hacen nada y lo dicen; con un Intro de verdad es un 0' {
        $script:CliActive = $false
        $script:CliTyped = $null
        Mock -ModuleName WinJuicer Read-Host { $script:CliTyped }
        Mock -ModuleName WinJuicer Test-JuicerShield { $script:CliActive }
        Mock -ModuleName WinJuicer Get-JuicerShieldLevel { 1 }
        Mock -ModuleName WinJuicer Enable-JuicerShield { throw 'nadie ha dicho que sí' }
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { throw 'nadie ha dicho que sí' }
        $orders = @(
            @{ On = $false; Args = @{ ProteccionAdultos = 'Activar' } }
            @{ On = $false; Args = @{ ProteccionAdultos = 'Activar'; NivelProteccion = 'Estricto' } }
            @{ On = $true; Args = @{ ProteccionAdultos = 'Subir' } }
            @{ On = $true; Args = @{ BloquearWeb = 'ejemplo.com' } }
            @{ On = $true; Args = @{ ProteccionAdultos = 'Bloquear' } }
        )
        foreach ($order in $orders) {
            $script:CliActive = $order.On
            $params = $order.Args
            $why = @($params.Values) -join ' '
            $script:CliTyped = $null
            $out = @(Start-Juicer @params 6>&1)
            $out[-1] | Should -Be 2 -Because $why
            (Get-CliText $out) | Should -BeLike '*No hay nadie para contestar*' -Because $why
            $script:CliTyped = ''
            $out = @(Start-Juicer @params 6>&1)
            $out[-1] | Should -Be 0 -Because $why
            (Get-CliText $out) | Should -Not -BeLike '*No hay nadie*' -Because $why
        }
    }

    It 'calibrar, los perfiles de NVIDIA y el diario' {
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { New-JuicerFinding 'Juego: a.exe' 'Info' 'medida' }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationProposal { @{ Exe = 'a.exe'; Old = 171; New = 150 } }
        Mock -ModuleName WinJuicer Save-JuicerPacerCalibration { throw 'nadie ha dicho que sí' }
        Mock -ModuleName WinJuicer Get-JuicerNvBackups { @{ Date = '2026-01-01'; Files = @('perfiles.bin'); Path = 'x' } }
        Mock -ModuleName WinJuicer Restore-JuicerNvProfiles { throw 'nadie ha dicho que sí' }
        Mock -ModuleName WinJuicer Test-JuicerJournalFile { $true }
        Mock -ModuleName WinJuicer Restore-JuicerJournal { throw 'nadie ha dicho que sí' }
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        foreach ($params in @{ CalibrarJuego = 'a.exe' }, @{ RestaurarPerfilesNvidia = $true }, @{ RestaurarDiario = $true }) {
            $why = @($params.Keys) -join ' '
            $out = @(Start-Juicer @params 6>&1)
            $out[-1] | Should -Be 2 -Because $why
            (Get-CliText $out) | Should -BeLike '*No hay nadie para contestar*' -Because $why
        }
        (Read-JuicerJournal).Count | Should -Be 1
    }

    It 'también si se quedó sin respuesta la segunda pregunta, y lo hecho hasta ahí sigue hecho' {
        # «Yes» to the first one only.
        Mock -ModuleName WinJuicer Read-Host { $script:CliAnswered++; if ($script:CliAnswered -eq 1) { 's' } else { $null } }
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' } }
        Mock -ModuleName WinJuicer Disable-JuicerActiveTasks { throw 'nadie ha dicho que sí' }
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $script:CliAnswered = 0
        $out = @(Start-Juicer -DeshacerTodo 6>&1)
        $out[-1] | Should -Be 2
        (Read-JuicerJournal).Count | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*-MantenerJuegos Desactivar.*'
        # An Extremo one is asked on its own, and that one nobody answered.
        $script:CliAnswered = 0
        $out = @(Start-Juicer -Aplicar 'seguridad.hipervisor' -SinPuntoDeRestauracion 6>&1)
        $out[-1] | Should -Be 2
        $script:CliAnswered | Should -Be 2
        $M.Fake.Bcd.ContainsKey('hypervisorlaunchtype') | Should -BeFalse
    }
}

Describe 'La protección, por línea de órdenes: el código dice lo que se ha comprobado' {
    BeforeEach {
        $script:M = New-FakeMachine
        $script:CliActive = $false
        $script:CliChecks = @()
        Mock -ModuleName WinJuicer Test-JuicerShield { $script:CliActive }
        Mock -ModuleName WinJuicer Get-JuicerShieldLevel { 2 }
        Mock -ModuleName WinJuicer Write-JuicerShieldState { return }
        Mock -ModuleName WinJuicer Enable-JuicerShield { $script:CliActive = $true }
        Mock -ModuleName WinJuicer Get-JuicerShieldCheck { $script:CliChecks }
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { 'ejemplo.com' }
    }

    It 'Comprobar: 0 sólo si la prueba ha salido bien' {
        $script:CliActive = $true
        foreach ($t in @(@($true, 0), @($false, 1), @($null, 1))) {
            $script:CliChecks = @(@{ Key = 'Prueba'; Ok = $t[0]; Title = 'La prueba'; Detail = '' })
            @(Start-Juicer -ProteccionAdultos Comprobar 6>$null)[-1] | Should -Be $t[1] -Because "«$($t[0])»"
        }
    }

    It 'Activar: 1 si Windows sigue abriendo la web de prueba; un navegador abierto desde antes no cuenta' {
        $script:CliChecks = @(@{ Key = 'Navegador'; Ok = $false; Title = 'Brave está abierto desde antes'; Detail = '' }, @{ Key = 'Prueba'; Ok = $true; Title = 'La prueba'; Detail = '' })
        @(Start-Juicer -ProteccionAdultos Activar -Si 6>$null)[-1] | Should -Be 0
        $script:CliActive = $false
        $script:CliChecks[1].Ok = $false
        # And the site asked for in the same order is blocked all the same.
        @(Start-Juicer -ProteccionAdultos Activar -BloquearWeb 'ejemplo.com' -Si 6>$null)[-1] | Should -Be 1
        $CliActive | Should -BeTrue
        Should -Invoke -ModuleName WinJuicer Add-JuicerShieldBlock -Times 1 -Exactly
    }

    It 'lo que hay abierto en el PC sale después de comprobar, y no cambia el código' {
        $script:CliActive = $true
        $script:CliChecks = @(@{ Key = 'Prueba'; Ok = $true; Title = 'La prueba'; Detail = '' })
        Mock -ModuleName WinJuicer Get-JuicerShieldGaps { @{ Ok = $null; Title = 'Tienes instalado UnaVpn'; Detail = 'Una VPN puede saltarse el filtro.'; Key = 'Abierto'; Tweak = '' } }
        $out = @(Start-Juicer -ProteccionAdultos Comprobar 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*La protección funciona.*Lo que hemos encontrado abierto en este PC*Tienes instalado UnaVpn.*'
        # Not when it is turned on: that is no moment for a list of ways around it.
        $script:CliActive = $false
        $out = @(Start-Juicer -ProteccionAdultos Activar -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -Not -BeLike '*encontrado abierto*'
    }

    It 'si la tenías y ya no está, Activar la vuelve a poner como estaba, y nunca más baja' {
        $script:CliLost = @{ Level = 1; Since = '2026-01-10T09:00:00'; Blocked = @('ejemplo.com'); Whole = @() }
        $script:CliChecks = @(@{ Key = 'Prueba'; Ok = $true; Title = 'La prueba'; Detail = '' })
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { if (-not $script:CliActive) { $script:CliLost } }
        Mock -ModuleName WinJuicer Restore-JuicerShieldLost { $script:CliActive = $true }
        $out = @(Start-Juicer -ProteccionAdultos Activar -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Tenías puesta la protección (equilibrada, desde el 10 de enero de 2026)*con las webs que tenías bloqueadas y con el día en que la activaste.*'
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 1 -Exactly
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 0 -Exactly
        # A stricter one, if it is asked for: with its sites and its day all the same.
        $script:CliActive = $false
        @(Start-Juicer -ProteccionAdultos Activar -NivelProteccion Estricto -Si 6>$null)[-1] | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 2 -Exactly
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 1 -Exactly -ParameterFilter { $Level -eq 2 }
        # A lower one is not a way down.
        $script:CliActive = $false
        $script:CliLost.Level = 2
        (Get-CliText @(Start-Juicer -ProteccionAdultos Activar -NivelProteccion Equilibrado -Si 6>&1)) | Should -BeLike '*Vuelve la estricta, que es la que tenías, no la equilibrada.*'
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 3 -Exactly
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 1 -Exactly
    }

    It 'la que era estricta vuelve estricta: con -Si o escribiendo, y con o sin la equilibrada pedida' {
        $script:CliChecks = @(@{ Key = 'Prueba'; Ok = $true; Title = 'La prueba'; Detail = '' })
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { if (-not $script:CliActive) { @{ Level = 2; Since = '2026-01-10T09:00:00'; Blocked = @(); Whole = @() } } }
        Mock -ModuleName WinJuicer Restore-JuicerShieldLost { $script:CliActive = $true }
        Mock -ModuleName WinJuicer Test-JuicerConsolePreflight { $true }
        Mock -ModuleName WinJuicer Read-Host { 'ACTIVAR' }
        $times = 0
        foreach ($with in @{ Si = $true }, @{ Si = $true; NivelProteccion = 'Equilibrado' }, @{ NivelProteccion = 'Equilibrado' }) {
            $times++
            $script:CliActive = $false
            $out = @(Start-Juicer -ProteccionAdultos Activar @with 6>&1)
            $out[-1] | Should -Be 0
            # It says so: the level it had, and that the lower one is not what comes back.
            (Get-CliText $out) | Should -BeLike '*Tenías puesta la protección (estricta*'
            if ($with.NivelProteccion) { (Get-CliText $out) | Should -BeLike '*Vuelve la estricta, que es la que tenías, no la equilibrada.*' }
            Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times $times -Exactly
            # The network is asked about the strict filter, not about the other one.
            Should -Invoke -ModuleName WinJuicer Test-JuicerConsolePreflight -Times $times -Exactly -ParameterFilter { $Level -eq 2 }
        }
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 0 -Exactly
    }

    It 'volver a ponerla también se escribe, con la ayuda a una letra, y sin nadie no se hace nada' {
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { @{ Level = 2; Since = '2026-01-10T09:00:00'; Blocked = @(); Whole = @() } }
        Mock -ModuleName WinJuicer Restore-JuicerShieldLost { $script:CliActive = $true }
        $script:CliAnswers = New-Object System.Collections.Queue
        Mock -ModuleName WinJuicer Read-Host { $script:CliAnswers.Dequeue() }
        foreach ($a in 'a', 'v', 'activar') { $script:CliAnswers.Enqueue($a) }
        $out = @(Start-Juicer -ProteccionAdultos Activar 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*V = volver a ponerla como estaba, A = necesito ayuda ahora*Con quién hablar*Escribe ACTIVAR*No se ha activado.*'
        $script:CliAnswers.Enqueue('')
        @(Start-Juicer -ProteccionAdultos Activar 6>$null)[-1] | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 0 -Exactly
        foreach ($a in 'v', 'ACTIVAR') { $script:CliAnswers.Enqueue($a) }
        [void]@(Start-Juicer -ProteccionAdultos Activar 6>$null)
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 1 -Exactly
        $script:CliActive = $false
        Mock -ModuleName WinJuicer Read-Host { $null }
        @(Start-Juicer -ProteccionAdultos Activar 6>$null)[-1] | Should -Be 2
        Should -Invoke -ModuleName WinJuicer Restore-JuicerShieldLost -Times 1 -Exactly
        & (Get-Module WinJuicer) { $script:InputClosed = $false }
    }

    It 'Mantener hace la revisión de la tarea, y sale con 0' {
        Mock -ModuleName WinJuicer Invoke-JuicerShieldUpkeep { 'Dns' }
        # Its result is not the exit code: nothing else may come out of it.
        $out = @(Start-Juicer -ProteccionAdultos Mantener -Si 6>$null)
        $out | Should -Be @(0)
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerShieldUpkeep -Times 1 -Exactly
    }

    It 'Ayuda: los mismos textos que la ventana, también sin activar, y no pregunta ni cambia nada' {
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        $before = Get-MachineSnapshot $M
        foreach ($on in $false, $true) {
            $script:CliActive = $on
            $out = @(Start-Juicer -ProteccionAdultos Ayuda 6>&1)
            $out[-1] | Should -Be 0
            $text = Get-CliText $out
            foreach ($s in @(Get-JuicerShieldHelp)) { $text.Contains([string]$s.Title) | Should -BeTrue -Because $s.Title }
            $text | Should -BeLike '*024*800 911 2000*'
        }
        Get-MachineSnapshot $M | Should -Be $before
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 0 -Exactly
    }

    It 'al ir a activarla, la ayuda está a una letra, y después se vuelve a preguntar el nivel' {
        $script:CliAnswers = New-Object System.Collections.Queue
        foreach ($a in 'a', 'Q', '') { $script:CliAnswers.Enqueue($a) }
        Mock -ModuleName WinJuicer Read-Host { $script:CliAnswers.Dequeue() }
        $out = @(Start-Juicer -ProteccionAdultos Activar 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*A = necesito ayuda ahora*Con quién hablar*Escribe ACTIVAR*No se ha activado.*'
        $CliAnswers.Count | Should -Be 0
        $CliActive | Should -BeFalse
        & (Get-Module WinJuicer) { $script:InputClosed = $false }
    }

    It 'Activar y Subir miran antes la red: si no deja salir al filtro, no, tampoco con -Si' {
        foreach ($ip in @(& (Get-Module WinJuicer) { $script:ShieldDns.Values | ForEach-Object { $_.V4 } })) { [void]$M.Backend.State.DnsDown.Add($ip) }
        $M.Backend.State.Resolve['www.msftconnecttest.com|'] = @('13.107.4.52')
        $out = @(Start-Juicer -ProteccionAdultos Activar -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*Esta red no deja salir al DNS del filtro.*Prueba en otra red.*No se ha activado.*'
        $CliActive | Should -BeFalse
        # Nor is a word asked for when it is not going to be done.
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        @(Start-Juicer -ProteccionAdultos Activar -NivelProteccion Equilibrado 6>$null)[-1] | Should -Be 1
        $script:CliActive = $true
        Mock -ModuleName WinJuicer Get-JuicerShieldLevel { 1 }
        $out = @(Start-Juicer -ProteccionAdultos Subir -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*Prueba en otra red.*Sigue en la equilibrada.*'
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 0 -Exactly
        # What cannot be told is said, and does not stop it.
        $M.Backend.State.Resolve.Clear()
        $out = @(Start-Juicer -ProteccionAdultos Subir -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*No hay conexión: no se puede comprobar*'
        Should -Invoke -ModuleName WinJuicer Enable-JuicerShield -Times 1 -Exactly -ParameterFilter { $Level -eq 2 }
    }

    It 'Bloquear sin decir qué: una lista con lo que cuesta cada una, y se eligen por su número' {
        $script:CliActive = $true
        $script:CliAnswers = New-Object System.Collections.Queue
        foreach ($a in '5, ejemplo.com', 'BLOQUEAR') { $script:CliAnswers.Enqueue($a) }
        Mock -ModuleName WinJuicer Read-Host { $script:CliAnswers.Dequeue() }
        $script:CliBlocked = @()
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { $script:CliBlocked = @($Sites); 'discord.com' }
        $out = @(Start-Juicer -ProteccionAdultos Bloquear 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '* 1 X (Twitter)*5 Discord*también te quita la app de Discord*6 Bluesky*Se bloquearán para siempre en todo el equipo: Discord, ejemplo.com.*'
        $CliBlocked | Should -Be @('Discord', 'ejemplo.com')
        # With -Si and nothing said, the names that can be used.
        $out = @(Start-Juicer -ProteccionAdultos Bloquear -Si 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*-BloquearWeb: X, Reddit, Tumblr, Telegram, Discord, Bluesky, IA, Buscadores o ejemplo.com*'
    }

    It 'una web que ya estaba y ahora se cierra entera se dice así, y no como si fuera nueva' {
        $script:CliActive = $true
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { '*.ejemplo.com' }
        (Get-CliText @(Start-Juicer -BloquearWeb 'ejemplo.com' -Si 6>&1)) | Should -BeLike '*Ahora enteras en los navegadores: ejemplo.com.*'
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { return }
        (Get-CliText @(Start-Juicer -BloquearWeb 'ejemplo.com' -Si 6>&1)) | Should -BeLike '*Ya estaban bloqueadas.*'
    }

    It 'Bloquear dice la web a la que se queda el enlace, y no lo que se ha escrito' {
        $script:CliActive = $true
        (Get-CliText @(Start-Juicer -BloquearWeb 'https://www.ejemplo.com/una/pagina?x=1' -Si 6>&1)) | Should -BeLike '*para siempre en todo el equipo: *ejemplo.com. No se podrán*'
        (Get-CliText @(Start-Juicer -BloquearWeb 'https://www.ejemplo.com/una/pagina?x=1' -Si 6>&1)) | Should -Not -BeLike '*una/pagina*'
    }

    It 'Bloquear dice qué nombres se bloquean' {
        $script:CliActive = $true
        (Get-CliText @(Start-Juicer -BloquearWeb 'ejemplo.com' -Si 6>&1)) | Should -BeLike '*Se bloquean ejemplo.com y www.ejemplo.com.*m.ejemplo.com*'
        (Get-CliText @(Start-Juicer -BloquearWeb 'X' -Si 6>&1)) | Should -Not -BeLike '*añádelas*'
    }
}

Describe 'El corte de la red, por línea de órdenes' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        # A wired card whose speed somebody left fixed.
        [void]$M.Backend.State.Nics.Add(@{ Guid = (New-FakeLink).Guid; Description = 'Realtek PCIe GbE Family Controller'; Props = @{ '*SpeedDuplex' = @{ Value = '3'; Valid = @('0', '1', '2', '3', '4', '6'); Default = '0' } } })
        $script:CliNic = $M.Backend.State.Nics[0].Props['*SpeedDuplex']
        $script:CliReply = $null
        Mock -ModuleName WinJuicer Read-Host { $script:CliReply }
        $script:CliCut = '*Internet se va a cortar unos segundos. No lo hagas en mitad de una partida.*'
    }
    AfterEach {
        Clear-CliJournal
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It '-Aplicar: pregunta antes; sin nadie sale con 2, y con -Si sigue' {
        # «Yes» to applying it, and then nobody, a no or a yes to the cut.
        Mock -ModuleName WinJuicer Read-Host { $script:CliAsked++; if ($script:CliAsked -eq 1) { 's' } else { $script:CliReply } }
        $script:CliAsked = 0
        $out = @(Start-Juicer -Aplicar 'reparar.tarjetared' -SinPuntoDeRestauracion 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike $CliCut
        $CliNic.Value | Should -Be '3'
        $script:CliReply = 'n'
        $script:CliAsked = 0
        $out = @(Start-Juicer -Aplicar 'reparar.tarjetared' -SinPuntoDeRestauracion 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Saltado: has elegido no cortar ahora la red.*'
        $CliNic.Value | Should -Be '3'
        # Only looking at what it would do cuts nothing.
        (Get-CliText @(Start-Juicer -Aplicar 'reparar.tarjetared' -Simular 6>&1)) | Should -Not -BeLike $CliCut
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        @(Start-Juicer -Aplicar 'reparar.tarjetared' -SinPuntoDeRestauracion -Si 6>$null)[-1] | Should -Be 0
        $CliNic.Value | Should -Be '0'
        # Somebody fixes it again: -Revisar -Si puts it back without asking either.
        $CliNic.Value = '4'
        @(Start-Juicer -Revisar -Si -SinPuntoDeRestauracion 6>$null)[-1] | Should -Be 0
        $CliNic.Value | Should -Be '0'
    }

    It '-Deshacer también, aunque sea uno solo; y con la lista, en la misma pregunta' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared'))
        $out = @(Start-Juicer -Deshacer 'reparar.tarjetared' 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike $CliCut
        $CliNic.Value | Should -Be '0'
        $script:CliAsked = 0
        Mock -ModuleName WinJuicer Read-Host { $script:CliAsked++; 'n' }
        @(Start-Juicer -Deshacer 'reparar.tarjetared' 6>$null)[-1] | Should -Be 0
        $CliNic.Value | Should -Be '0'
        $CliAsked | Should -Be 1
        $out = @(Start-Juicer -DeshacerTodo 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike $CliCut
        $CliAsked | Should -Be 2
        (Get-CliText @(Start-Juicer -DeshacerTodo -Simular 6>&1)) | Should -BeLike $CliCut
        (Get-CliText @(Start-Juicer -Desinstalar -Simular 6>&1)) | Should -BeLike $CliCut
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        @(Start-Juicer -Deshacer 'reparar.tarjetared' -Si 6>$null)[-1] | Should -Be 0
        $CliNic.Value | Should -Be '3'
    }
}

Describe '-MiRed' {
    BeforeAll {
        $script:CliNetFile = Join-Path (Get-JuicerHome) 'conexion.json'

        # The questions put to the network, by their beginning.
        function Get-CliNetCalls {
            param([string]$Like)
            @($script:M.Backend.State.Calls | Where-Object { $_ -like $Like })
        }

        function Clear-CliNet {
            Remove-Item -LiteralPath $script:CliNetFile -Force -ErrorAction SilentlyContinue
            $script:M.Backend.State.Calls.Clear()
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        Set-FakeNetwork $M @(New-FakeLink)
        $s = $M.Backend.State
        $s.GatewayMacs['192.168.1.1'] = 'AA-BB-CC-11-22-33'
        $s.Ping['192.168.1.1'] = @(1..40 | ForEach-Object { 2 })
        $s.Ping['1.1.1.1'] = @(1..40 | ForEach-Object { 14 })
        # A hundred megabits a second in each direction, and a router that takes its time while it is busy.
        foreach ($kind in 'Down', 'Up') {
            $s.Load[$kind] = @{ Bytes = @([int64]1000, [int64]25000000, [int64]37500000, [int64]50000000, [int64]62500000, [int64]75000000); Source = 'Cloudflare'; Error = '' }
            $s.PingLoad[$kind] = @{ '192.168.1.1' = @(1..10 | ForEach-Object { 130 }); '1.1.1.1' = @(1..10 | ForEach-Object { 145 }) }
        }
        Clear-CliJournal
        Clear-CliNet
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
    }
    AfterEach {
        Clear-CliJournal
        Clear-CliNet
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It '-SinCarga: mide en calma sin preguntar, lo guarda y no cambia ningún ajuste' {
        $out = @(Start-Juicer -MiRed -SinCarga 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Por cable, a 1 Gb/s.*No ocupa la línea ni envía datos tuyos.*Midiendo en calma*'
        (Get-CliNetCalls 'load*').Count | Should -Be 0
        (Get-CliNetCalls 'ping 1.1.1.1').Count | Should -BeGreaterThan 0
        Test-Path -LiteralPath $CliNetFile | Should -BeTrue
        Get-CliJournalText | Should -Be ''
    }

    It 'con -Simular sólo dice qué haría y con quién contactaría' {
        $out = @(Start-Juicer -MiRed -Simular -ConectadoPor 'Repetidor' 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Nunca más de 1 GB.*Contacta con tu router, Cloudflare y, si hace falta, OVHcloud.*'
        (Get-CliText @(Start-Juicer -MiRed -Simular -SinCarga 6>&1)) | Should -BeLike '*No ocupa la línea ni envía datos tuyos.*'
        foreach ($like in 'ping*', 'load*', 'tcp*') { (Get-CliNetCalls $like).Count | Should -Be 0 }
        Test-Path -LiteralPath $CliNetFile | Should -BeFalse
    }

    It 'antes de ocupar la línea pregunta: sin nadie no mide y sale con 2; con un no, mide sin ocuparla' {
        Mock -ModuleName WinJuicer Read-Host { $null }
        $out = @(Start-Juicer -MiRed 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*¿Ocupar la línea para medirla?*No hay nadie para contestar: añade -SinCarga*, o -Si *'
        (Get-CliNetCalls 'ping*').Count | Should -Be 0
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        $out = @(Start-Juicer -MiRed 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Se mide sin ocuparla.*'
        (Get-CliNetCalls 'load*').Count | Should -Be 0
        Mock -ModuleName WinJuicer Read-Host { 's' }
        @(Start-Juicer -MiRed 6>$null)[-1] | Should -Be 0
        (Get-CliNetCalls 'load Down*').Count | Should -Be 1
    }

    It 'sin nadie y con una línea que se paga por lo que gasta, no ofrece -Si para ocuparla' {
        Mock -ModuleName WinJuicer Read-Host { $null }
        $out = @(Start-Juicer -MiRed -ConectadoPor 'Movil' 6>&1)
        $out[-1] | Should -Be 2
        (Get-CliText $out) | Should -BeLike '*No hay nadie para contestar: añade -SinCarga*hay que aceptarlo a mano*'
        (Get-CliText $out) | Should -Not -BeLike '*sin preguntar*'
        (Get-CliNetCalls 'load*').Count | Should -Be 0
    }

    It '-Si la ocupa sin preguntar; de uso medido no basta, y hace falta un sí escrito' {
        $out = @(Start-Juicer -MiRed -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliNetCalls 'load Down*').Count | Should -Be 1
        (Get-CliNetCalls 'load Up*').Count | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*Qué hacer, por orden*1. *'
        Clear-CliNet
        $M.Backend.State.Metered = $true
        $out = @(Start-Juicer -MiRed -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliNetCalls 'load*').Count | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*uso medido: no se ha ocupado la línea, para no gastar tus datos.*'
        (Get-CliText $out) | Should -Not -BeLike '*esto gasta de tus datos*'
        Mock -ModuleName WinJuicer Read-Host { 's' }
        $out = @(Start-Juicer -MiRed 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*uso medido: esto gasta de tus datos.*'
        (Get-CliNetCalls 'load Down*').Count | Should -Be 1
    }

    It 'por un móvil, -Si tampoco la ocupa: ni si lo sabe Windows ni si lo dices tú' {
        foreach ($way in 'enlace', 'dicho') {
            Clear-CliNet
            Set-FakeNetwork $M @(New-FakeLink -Over @{ Mobile = ($way -eq 'enlace') })
            $with = @{ MiRed = $true; Si = $true }
            if ($way -eq 'dicho') { $with.ConectadoPor = 'Movil' }
            $out = @(Start-Juicer @with 6>&1)
            $out[-1] | Should -Be 0 -Because $way
            (Get-CliNetCalls 'load*').Count | Should -Be 0 -Because $way
            (Get-CliText $out) | Should -BeLike '*Sales a internet por un móvil: no se ha ocupado la línea, para no gastar sus datos.*'
            (Get-CliText $out) | Should -Not -BeLike '*esto gasta de sus datos*'
        }
        # A written yes is what it takes, after reading what it spends.
        Mock -ModuleName WinJuicer Read-Host { 's' }
        $out = @(Start-Juicer -MiRed 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Sales a internet por un móvil: esto gasta de sus datos*'
        (Get-CliNetCalls 'load Down*').Count | Should -Be 1
        # Simulating does not say that it would fill it.
        (Get-CliText @(Start-Juicer -MiRed -Simular -Si -ConectadoPor 'Movil' 6>&1)) | Should -Not -BeLike '*Nunca más de 1 GB*'
    }

    It '-ConectadoPor se recuerda, y si no se puede guardar vale para esta medida' {
        $out = @(Start-Juicer -MiRed -SinCarga -ConectadoPor 'Repetidor' 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Tu PC va por cable a un repetidor.*'
        (Get-CliText @(Start-Juicer -MiRed -SinCarga 6>&1)) | Should -BeLike '*Tu PC va por cable a un repetidor.*'
        $M.Backend.State.GatewayMacs.Clear()
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet { $script:CliConnected = $Setup; throw 'hasta aquí' }
        $out = @(Start-Juicer -MiRed -SinCarga -ConectadoPor 'Plc' 6>&1)
        (Get-CliText $out) | Should -BeLike '*Vale para esta medida, pero no se ha podido guardar: Windows no dice cuál es tu router*'
        $CliConnected | Should -Be 'Plc'
    }

    It 'con una VPN no pregunta si puede ocupar la línea, porque no la va a ocupar' {
        $M.Backend.State.Route.Virtual = $true
        $out = @(Start-Juicer -MiRed 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*una VPN o un adaptador virtual.*No ocupa la línea ni envía datos tuyos.*'
        (Get-CliText $out) | Should -Not -BeLike '*¿Ocupar la línea*'
        (Get-CliNetCalls 'load*').Count | Should -Be 0
    }

    It 'lo que podrías probar sale con su nombre, y no se prueba solo' {
        [void]$M.Backend.State.Nics.Add(@{ Guid = (New-FakeLink).Guid; Description = 'Realtek PCIe GbE Family Controller'; Props = @{ '*SpeedDuplex' = @{ Value = '3'; Valid = @('0', '1', '2', '3', '4', '6'); Default = '0' } } })
        $out = @(Start-Juicer -MiRed -SinCarga 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Ajustes que puedes probar*reparar.tarjetared: Devolver la tarjeta de red a la velocidad automática.*Se prueban desde «Mi red»*'
        $M.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '3'
    }

    It 'si no contesta nadie, o no se puede medir, es un 1' {
        $M.Backend.State.Ping.Clear()
        $out = @(Start-Juicer -MiRed -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliNetCalls 'load*').Count | Should -Be 0
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet { throw 'Tienes un juego abierto: ciérralo y mide después.' }
        $out = @(Start-Juicer -MiRed -SinCarga 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*No se ha podido medir: Tienes un juego abierto*'
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { throw 'roto' }
        @(Start-Juicer -MiRed -SinCarga 6>$null)[-1] | Should -Be 1
    }
}

Describe '-Conexion, -Novedades y -Desinstalar' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-CliJournal
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $true; Results = @(); Message = 'Win Juicer se ha quitado.' } }
        Mock -ModuleName WinJuicer Update-JuicerCopy { return }
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
    }
    AfterEach {
        Clear-CliJournal
        & (Get-Module WinJuicer) { $script:InputClosed = $false; $script:Interactive = $true }
    }

    It '-Conexion: 0 si se pudo probar y 1 si no; con -Simular sólo dice con quién contactaría' {
        Mock -ModuleName WinJuicer Invoke-JuicerConnectionTest { @{ Route = $null; Router = $null; Internet = $null; Findings = @(@{ Area = 'Conexión'; Severity = 'Ok'; Title = 'Tu conexión va bien'; Detail = ''; Fix = ''; Go = '' }) } }
        $out = @(Start-Juicer -Conexion -Simular 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*La prueba dura*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerConnectionTest -Times 0 -Exactly
        $out = @(Start-Juicer -Conexion 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Tu conexión va bien*'
        Mock -ModuleName WinJuicer Invoke-JuicerConnectionTest { throw 'sin red' }
        @(Start-Juicer -Conexion 6>$null)[-1] | Should -Be 1
    }

    It '-Novedades enseña las últimas' {
        Mock -ModuleName WinJuicer Get-JuicerNews { @{ Title = 'Versión de prueba'; Lines = @('Una cosa nueva.') } }
        $out = @(Start-Juicer -Novedades 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Versión de prueba*Una cosa nueva.*'
    }

    It '-Desinstalar enseña la lista y pregunta; sin un sí, no quita nada' {
        $out = @(Start-Juicer -Desinstalar -Simular -Si 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*Se quitará Win Juicer de este PC.*Modo juego*Después se quita:*Se queda como está:*'
        Mock -ModuleName WinJuicer Read-Host { 'n' }
        $out = @(Start-Juicer -Desinstalar 6>&1)
        $out[-1] | Should -Be 0
        (Get-CliText $out) | Should -BeLike '*No se ha quitado nada.*'
        Mock -ModuleName WinJuicer Read-Host { $null }
        @(Start-Juicer -Desinstalar 6>$null)[-1] | Should -Be 2
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerUninstall -Times 0 -Exactly
        # Its copy in Program Files is about to go: it is not brought up to date first.
        Should -Invoke -ModuleName WinJuicer Update-JuicerCopy -Times 0 -Exactly
    }

    It '-Desinstalar -Si no pregunta, y si algo queda sin deshacer sale con 1' {
        Mock -ModuleName WinJuicer Read-Host { throw 'no debería preguntar' }
        @(Start-Juicer -Desinstalar -Si 6>$null)[-1] | Should -Be 0
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $false; Results = @(); Message = 'Win Juicer no se ha quitado.' } }
        $out = @(Start-Juicer -Desinstalar -Si 6>&1)
        $out[-1] | Should -Be 1
        (Get-CliText $out) | Should -BeLike '*Win Juicer no se ha quitado.*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerUninstall -Times 2 -Exactly
        # An app that cannot come back is not forgotten without somebody saying so.
        Mock -ModuleName WinJuicer Clear-JuicerRemovedApp { throw 'no debería olvidar nada' }
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $false; Results = @(); Gone = @('app:Microsoft.BingNews'); Message = 'Win Juicer no se ha quitado.' } }
        @(Start-Juicer -Desinstalar -Si 6>$null)[-1] | Should -Be 1
        Should -Invoke -ModuleName WinJuicer Clear-JuicerRemovedApp -Times 0 -Exactly
    }
}
