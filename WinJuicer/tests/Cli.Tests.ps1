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
            Conexion = @{ Conexion = $true }; Novedades = @{ Novedades = $true }; Desinstalar = @{ Desinstalar = $true }
        }
        # What goes with an order and is not one.
        $script:CliModifiers = 'AjusteCpu', 'AjusteGpu', 'HerramientaGpu', 'Juego', 'Prioridad', 'NivelProteccion', 'BloquearWeb', 'Fps', 'Simular', 'Si', 'AceptoRiesgos', 'SinPuntoDeRestauracion', 'Consola'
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
        @(Start-Juicer -ProteccionAdultos Estado -BloquearWeb 'ejemplo.com' -Si 6>$null)[-1] | Should -Be 2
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

    It 'la carpeta de datos apartada se cuenta en la primera orden' {
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'carpeta-apartada.txt'), 'C:\ProgramData\WinJuicer.apartada')
        (Get-CliText @(Start-Juicer -Novedades 6>&1)) | Should -BeLike '*La carpeta de datos de Win Juicer la había creado otra cuenta*'
        (Get-CliText @(Start-Juicer -Novedades 6>&1)) | Should -Not -BeLike '*otra cuenta*'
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

    It 'Bloquear dice qué nombres se bloquean' {
        $script:CliActive = $true
        (Get-CliText @(Start-Juicer -BloquearWeb 'ejemplo.com' -Si 6>&1)) | Should -BeLike '*Se bloquean ejemplo.com y www.ejemplo.com.*m.ejemplo.com*'
        (Get-CliText @(Start-Juicer -BloquearWeb 'X' -Si 6>&1)) | Should -Not -BeLike '*añádelas*'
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
    }
}
