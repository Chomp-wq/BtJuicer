# The text menu, driven by a queue of answers: every screen opens, says what it did not understand,
# leaves with Intro, and what an action did is on screen before anything clears it. All on the
# in-memory machine and the throwaway home of Initialize-JuicerTest.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Mod = Get-Module WinJuicer
    $script:MenuRoot = Split-Path -Parent $PSScriptRoot

    function Clear-MenuJournal {
        foreach ($n in 'diario.json', 'diario.1.json', 'diario.dañado.json') { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -ErrorAction SilentlyContinue }
    }

    # What a screen prints, in one line: where the console folds the text is not what is tested here.
    function Join-MenuText {
        param([object[]]$Records)
        (@($Records | ForEach-Object { "$_" }) -join ' ') -replace '\s+', ' '
    }

    # Opens a screen with these answers, in order. One question more than there are answers is an error:
    # a menu that goes round for ever ends here, and so does one that asks twice.
    function Invoke-MenuScreen {
        param([string]$Name, [string[]]$Answers = @(), [hashtable]$With = @{})
        $script:MenuAnswers = New-Object System.Collections.Queue
        foreach ($a in $Answers) { $script:MenuAnswers.Enqueue($a) }
        $script:MenuPrompts = New-Object System.Collections.ArrayList
        $script:MenuLog = New-Object System.Collections.ArrayList
        Join-MenuText @(& $Name @With 6>&1)
    }

    # The same, for what the function gives back and not for what it prints.
    function Get-MenuReturn {
        param([string]$Name, [string[]]$Answers = @(), [hashtable]$With = @{})
        $script:MenuAnswers = New-Object System.Collections.Queue
        foreach ($a in $Answers) { $script:MenuAnswers.Enqueue($a) }
        $script:MenuPrompts = New-Object System.Collections.ArrayList
        $script:MenuLog = New-Object System.Collections.ArrayList
        & $Name @With 6>$null
    }

    # The lines as they are on screen, with what -NoNewline joins.
    function Get-MenuLines {
        param([object[]]$Records)
        $line = ''
        foreach ($r in $Records) {
            if ($r -isnot [System.Management.Automation.InformationRecord]) { continue }
            $line += [string]$r.MessageData.Message
            if (-not $r.MessageData.NoNewLine) { $line; $line = '' }
        }
        if ($line) { $line }
    }

    function New-MenuResult {
        param([string]$Title = 'Algo', [string]$Outcome = 'Aplicado', [string]$Id = 'x', [string]$Message = '')
        @{ Id = $Id; Title = $Title; Outcome = $Outcome; Message = $Message; Reboot = 'No'; Changes = @() }
    }

    # Everything the screens would read of this very PC, or open on it.
    function Set-MenuMocks {
        Mock -ModuleName WinJuicer Read-JuicerChoice {
            [void]$script:MenuPrompts.Add([string]$Prompt)
            if ($script:MenuAnswers.Count -eq 0) { throw "La pantalla vuelve a preguntar («$Prompt») y la prueba no tiene más respuestas." }
            $script:MenuAnswers.Dequeue()
        }
        Mock -ModuleName WinJuicer Wait-JuicerKey { [void]$script:MenuLog.Add('Espera') }
        Mock -ModuleName WinJuicer Get-JuicerUpdateNotice { $null }
        Mock -ModuleName WinJuicer Get-JuicerUserMismatch { $null }
        Mock -ModuleName WinJuicer Get-JuicerDrift { @() }
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @() }
        Mock -ModuleName WinJuicer Test-JuicerUpkeep { $false }
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Cpu = @{}; Gpus = @(); Modules = @() } }
        Mock -ModuleName WinJuicer Format-JuicerHardwareSummary { 'Un PC de prueba' }
        Mock -ModuleName WinJuicer Get-JuicerConsoleAdvice { @{} }
        Mock -ModuleName WinJuicer Get-JuicerGpuCount { 1 }
    }

    # A wired card whose speed somebody left fixed: what «Devolver la tarjeta de red a la velocidad automática» is for.
    function Add-MenuForcedNic {
        param([hashtable]$Machine)
        [void]$Machine.Backend.State.Nics.Add(@{ Guid = (New-FakeLink).Guid; Description = 'Realtek PCIe GbE Family Controller'; Props = @{ '*SpeedDuplex' = @{ Value = '3'; Valid = @('0', '1', '2', '3', '4', '6'); Default = '0' } } })
    }

    function Reset-MenuState {
        & $script:Mod { $script:Interactive = $true; $script:Screen = $false; $script:InputClosed = $false; $script:MenuNotice = '' }
    }
}

AfterAll {
    & $script:Mod { $script:Interactive = $true; $script:Screen = $true; $script:InputClosed = $false; $script:MenuNotice = '' }
}

Describe 'Cada pantalla: dice lo que no entiende y sale con Intro' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        Mock -ModuleName WinJuicer Get-JuicerGameStatus { @{ Id = 'steam:1'; Name = 'Uno'; ExeName = 'uno.exe'; Exe = 'C:\Juegos\uno.exe'; Dir = 'C:\Juegos'; Hidden = $false } }
        Mock -ModuleName WinJuicer Get-JuicerGames { @() }
        Mock -ModuleName WinJuicer Write-JuicerGameList { return }
        Mock -ModuleName WinJuicer Update-JuicerGameSafety { @{ Protected = @(); Warned = @(); Unread = $false } }
        Mock -ModuleName WinJuicer Repair-JuicerGameSetups { @() }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { @() }
        Mock -ModuleName WinJuicer Get-JuicerPacerConflictsHere { @() }
        Mock -ModuleName WinJuicer Get-JuicerMainGpuVendor { 'NVIDIA' }
        Mock -ModuleName WinJuicer Get-JuicerDebloatState { @{ Name = 'Microsoft.BingNews'; Title = 'Noticias'; What = 'Noticias.'; Class = 'Seguro'; Need = ''; Recommended = $true; Retired = '' } }
        Mock -ModuleName WinJuicer Test-JuicerWinget { $true }
        Mock -ModuleName WinJuicer Get-JuicerWingetInstalled { @{} }
        Mock -ModuleName WinJuicer Get-JuicerAppSuggestions { @{} }
        Mock -ModuleName WinJuicer Get-JuicerCurrentDns { @{ Adapter = 'Ethernet'; Provider = 'Otro'; V4 = @('192.0.2.1'); V6 = @() } }
        Mock -ModuleName WinJuicer Get-JuicerStartupReview { @{ Name = 'Cosa'; Source = 'Registro'; Command = 'C:\cosa.exe'; Enabled = $true; BootDelay = $null; Verdict = 'Prescindible'; Why = ''; ReadOnly = $true } }
        Mock -ModuleName WinJuicer Get-JuicerVideoControllers { @() }
        Mock -ModuleName WinJuicer Get-JuicerCpuInfo { @{ Name = ''; Vendor = ''; Cores = 0; Threads = 0 } }
        Mock -ModuleName WinJuicer Get-JuicerTuneGuideFindings { @() }
        Mock -ModuleName WinJuicer Get-JuicerTuneCheck { @() }
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $false }
    }
    AfterEach { Clear-MenuJournal }

    It '<Screen>' -ForEach @(
        @{ Screen = 'Show-JuicerGames' }
        @{ Screen = 'Show-JuicerGameList' }
        @{ Screen = 'Show-JuicerLimiter' }
        @{ Screen = 'Show-JuicerMaintenance' }
        @{ Screen = 'Show-JuicerProfiles' }
        @{ Screen = 'Show-JuicerTweakList' }
        @{ Screen = 'Show-JuicerDebloat' }
        @{ Screen = 'Show-JuicerInstall' }
        @{ Screen = 'Show-JuicerStartup' }
        @{ Screen = 'Show-JuicerDns' }
        @{ Screen = 'Show-JuicerUndo' }
        @{ Screen = 'Show-JuicerFineTune' }
        @{ Screen = 'Show-JuicerHomeNet' }
    ) {
        $text = Invoke-MenuScreen $Screen @('zzz', '')
        $text | Should -BeLike '*Opción no válida: zzz*'
        $MenuAnswers.Count | Should -Be 0
        # «0» is Volver in all of them, and never a mistake.
        Invoke-MenuScreen $Screen @('0') | Should -Not -BeLike '*no válida*'
        $MenuAnswers.Count | Should -Be 0
    }

    It 'el menú principal: lo que no existe se dice, y 0 sale' {
        $text = Invoke-MenuScreen 'Show-JuicerMainMenu' @('zzz', '0')
        $text | Should -BeLike '*Opción no válida: zzz*'
        $text | Should -BeLike '*17 Mi red medir y mejorar la conexión*18 Novedades*19 Quitar Win Juicer de este PC*'
    }

    It 'un número que no está en la lista se dice con su número' {
        Invoke-MenuScreen 'Show-JuicerUndo' @('7', '') | Should -BeLike '*No existe el número 7.*'
        Invoke-MenuScreen 'Show-JuicerDns' @('99', '') | Should -BeLike '*No existe el número 99.*'
        Invoke-MenuScreen 'Show-JuicerTweakList' @('5000', '') | Should -BeLike '*No existe el número 5000.*'
        Invoke-MenuScreen 'Show-JuicerGameList' @('3', '') | Should -BeLike '*No existe el número 3.*'
    }

    It 'en los ajustes uno a uno vale el identificador, como en -Aplicar' {
        Mock -ModuleName WinJuicer Show-JuicerTweakScreen { return }
        [void](Invoke-MenuScreen 'Show-JuicerTweakList' @('ui.menu', ''))
        Should -Invoke -ModuleName WinJuicer Show-JuicerTweakScreen -Times 1 -Exactly -ParameterFilter { $Tweak.Id -eq 'ui.menu' }
    }

    It 'el detalle de un ajuste dice su identificador; el de un juego, que es su ruta, no' {
        $t = Find-JuicerTweak 'ui.menu'
        Join-MenuText @(Show-JuicerTweakDetail $t (Get-JuicerTweakState $t) 6>&1) | Should -BeLike '*Identificador: ui.menu*'
        $g = New-JuicerPriorityTweak 'C:\Juegos\uno.exe'
        Join-MenuText @(Show-JuicerTweakDetail $g (Get-JuicerTweakState $g) 6>&1) | Should -Not -BeLike '*Identificador*'
    }

    It 'lo que sale de Inicio y no se puede cambiar desde aquí no cuenta para «P»' {
        [void](Invoke-MenuScreen 'Show-JuicerStartup' @(''))
        $MenuPrompts[0] | Should -Not -BeLike '*prescindibles*'
    }
}

Describe 'Los menús caben en una consola de 80 columnas' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Get-JuicerConsoleWidth { 78 }
    }

    It '<Screen>: ninguna línea pasa del borde y no falta ninguna opción' -ForEach @(
        @{ Screen = 'Show-JuicerMainMenu'; Last = 19 }
        @{ Screen = 'Show-JuicerGames'; Last = 7 }
        @{ Screen = 'Show-JuicerMaintenance'; Last = 7 }
        @{ Screen = 'Show-JuicerHomeNet'; Last = 10 }
    ) {
        $script:MenuAnswers = New-Object System.Collections.Queue
        $script:MenuAnswers.Enqueue('0')
        $script:MenuPrompts = New-Object System.Collections.ArrayList
        $script:MenuLog = New-Object System.Collections.ArrayList
        $lines = @(Get-MenuLines @(& $Screen 6>&1))
        $wide = @($lines | Where-Object { $_.Length -gt 78 })
        $wide -join "`n" | Should -BeNullOrEmpty
        foreach ($n in 0..$Last) { @($lines | Where-Object { $_ -match ('^\s{2,3}' + $n + '  \S') }).Count | Should -Be 1 -Because "opción $n" }
    }
}

Describe 'Menú Juegos' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
    }

    It 'los números van seguidos desde el 1 y cada uno abre lo suyo' {
        foreach ($f in 'Show-JuicerGameList', 'Show-JuicerLimiter', 'Show-JuicerFrameMeasure', 'Show-JuicerConfigureGame', 'Show-JuicerConfiguredGames', 'Show-JuicerDefenderLibraries', 'Show-JuicerUpkeep') {
            Mock -ModuleName WinJuicer $f { return }
        }
        $text = Invoke-MenuScreen 'Show-JuicerGames' @('1', '2', '3', '4', '5', '6', '7', '0')
        $text | Should -BeLike '* 1 Tus juegos * 2 Frame pacer * 3 Medir FPS y frametimes * 4 Configurar un juego * 5 Juegos configurados * 6 Exclusiones de Defender * 7 Optimizar solos los juegos nuevos *'
        foreach ($f in 'Show-JuicerGameList', 'Show-JuicerLimiter', 'Show-JuicerFrameMeasure', 'Show-JuicerConfigureGame', 'Show-JuicerConfiguredGames', 'Show-JuicerDefenderLibraries', 'Show-JuicerUpkeep') {
            Should -Invoke -ModuleName WinJuicer $f -Times 1 -Exactly
        }
    }

    It 'optimizar solos los juegos nuevos: dice cómo está, pregunta y lo cambia' {
        Mock -ModuleName WinJuicer Register-JuicerUpkeep { return }
        Mock -ModuleName WinJuicer Unregister-JuicerUpkeep { return }
        [void](Invoke-MenuScreen 'Show-JuicerUpkeep' @('n'))
        Should -Invoke -ModuleName WinJuicer Register-JuicerUpkeep -Times 0 -Exactly
        Invoke-MenuScreen 'Show-JuicerUpkeep' @('s') | Should -BeLike '*Activado: al iniciar sesión*'
        Should -Invoke -ModuleName WinJuicer Register-JuicerUpkeep -Times 1 -Exactly
        Mock -ModuleName WinJuicer Test-JuicerUpkeep { $true }
        Invoke-MenuScreen 'Show-JuicerUpkeep' @('s') | Should -BeLike '*Desactivado.*'
        $MenuPrompts[0] | Should -BeLike '*activado. ¿Lo desactivo?*'
        Should -Invoke -ModuleName WinJuicer Unregister-JuicerUpkeep -Times 1 -Exactly
        Mock -ModuleName WinJuicer Unregister-JuicerUpkeep { throw 'Acceso denegado' }
        Invoke-MenuScreen 'Show-JuicerUpkeep' @('s') | Should -BeLike '*No se pudo cambiar: Acceso denegado*'
    }

    Context 'Tus juegos' {
        BeforeEach {
            Mock -ModuleName WinJuicer Get-JuicerGames { @() }
            Mock -ModuleName WinJuicer Get-JuicerGameStatus {
                @{ Id = 'steam:1'; Name = 'Uno'; ExeName = 'uno.exe'; Exe = 'C:\Juegos\uno.exe'; Hidden = $false }
                @{ Id = 'steam:2'; Name = 'Dos'; ExeName = 'dos.exe'; Exe = 'C:\Juegos\dos.exe'; Hidden = $false }
            }
            Mock -ModuleName WinJuicer Write-JuicerGameList { return }
            Mock -ModuleName WinJuicer Invoke-JuicerGameSetup { New-MenuResult 'Frame pacer' }
        }

        It 'lo que ha hecho se lee antes de volver a la lista' {
            Mock -ModuleName WinJuicer Write-JuicerHeader { if (-not $Loading) { [void]$script:MenuLog.Add('Pantalla') } }
            Mock -ModuleName WinJuicer Show-JuicerResults { [void]$script:MenuLog.Add('Resultado') }
            [void](Invoke-MenuScreen 'Show-JuicerGameList' @('1', 'O', ''))
            @($MenuLog) | Should -Be @('Pantalla', 'Resultado', 'Espera', 'Pantalla')
            Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 1 -Exactly -ParameterFilter { @($Games).Count -eq 1 -and $What -eq 'Recomendado' -and $Force }
        }

        It 'sin nada que cambiar, también lo dice' {
            Mock -ModuleName WinJuicer Invoke-JuicerGameSetup { return }
            Invoke-MenuScreen 'Show-JuicerGameList' @('t', 'Q', '') | Should -BeLike '*No había nada que cambiar.*'
            Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 1 -Exactly -ParameterFilter { @($Games).Count -eq 2 -and -not $Force }
            @($MenuLog) | Should -Be @('Espera')
        }

        It 'lo que existe se hace y lo que falta se dice' {
            Invoke-MenuScreen 'Show-JuicerGameList' @('2,9', 'O', '') | Should -BeLike '*No existe el número 9.*'
            Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 1 -Exactly -ParameterFilter { @($Games).Count -eq 1 -and $Games[0].Name -eq 'Dos' }
        }

        It '«0» en qué hacer vuelve a la lista sin tocar nada' {
            [void](Invoke-MenuScreen 'Show-JuicerGameList' @('1', '0', ''))
            Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 0 -Exactly
        }

        It '«t» con sólo juegos ocultos lo explica en vez de no hacer nada' {
            Mock -ModuleName WinJuicer Get-JuicerGameStatus { @{ Id = 'steam:1'; Name = 'Uno'; ExeName = 'uno.exe'; Exe = 'C:\Juegos\uno.exe'; Hidden = $true } }
            Invoke-MenuScreen 'Show-JuicerGameList' @('O', 't', '') | Should -BeLike '*«t» no cuenta los ocultos*'
            Should -Invoke -ModuleName WinJuicer Invoke-JuicerGameSetup -Times 0 -Exactly
        }
    }

    It 'medir: un número de segundos que no vale se dice, por largo que sea, y se mide un minuto' {
        Mock -ModuleName WinJuicer Invoke-JuicerFrameCapture { [void]$script:MenuLog.Add("Mide $Seconds"); New-JuicerFinding 'Juego: uno.exe' 'Info' 'medida' }
        foreach ($typed in '99999999999', '5', 'un rato') {
            Invoke-MenuScreen 'Show-JuicerFrameMeasure' @($typed, '') | Should -BeLike '*de 10 a 600: se medirán 60 segundos.*medida*'
            $MenuLog | Should -Contain 'Mide 60'
        }
        Invoke-MenuScreen 'Show-JuicerFrameMeasure' @('90', '') | Should -Not -BeLike '*de 10 a 600*'
        $MenuLog | Should -Contain 'Mide 90'
    }

    It 'medir: Intro es al pulsar la tecla en el juego, y C la cuenta atrás de 20 segundos' {
        Mock -ModuleName WinJuicer Invoke-JuicerFrameCapture { [void]$script:MenuLog.Add("Tecla $([bool]$WaitKey), espera $Delay"); New-JuicerFinding 'Juego: uno.exe' 'Info' 'medida' }
        $text = Invoke-MenuScreen 'Show-JuicerFrameMeasure' @('30', '')
        $text | Should -BeLike '*pulsa Ctrl+Mayús+F10*Un pitido dice que empieza y dos que ha acabado. Tres pitidos: no ha salido como pediste*se para sola a los 5 minutos, o antes si cierras el juego.*'
        $MenuPrompts[1] | Should -Be 'Cómo empezar: Intro = al pulsar Ctrl+Mayús+F10 en el juego, C = cuenta atrás de 20 s'
        $MenuLog[0] | Should -BeLike 'Tecla True,*'
        $text = Invoke-MenuScreen 'Show-JuicerFrameMeasure' @('30', 'c')
        # The countdown is heard too; what has to do with the key is not said.
        $text | Should -BeLike '*Un pitido dice que empieza y dos que ha acabado.*'
        $text | Should -Not -BeLike '*Tres pitidos*'
        $MenuLog[0] | Should -Be 'Tecla False, espera 20'
    }

    It 'un juego que no dejó pasar la tecla empieza por la cuenta atrás, y sin nadie delante también' {
        Mock -ModuleName WinJuicer Test-JuicerGameNoKey { $Exe -eq 'uno.exe' }
        (Get-MenuReturn 'Read-JuicerMeasureStart' @('') @{ Exe = 'uno.exe' }).Delay | Should -Be 20
        $MenuPrompts[0] | Should -BeLike 'Cómo empezar: Intro = cuenta atrás de 20 s, T = *'
        (Get-MenuReturn 'Read-JuicerMeasureStart' @('t') @{ Exe = 'uno.exe' }).WaitKey | Should -BeTrue
        (Get-MenuReturn 'Read-JuicerMeasureStart' @('') @{ Exe = 'dos.exe' }).WaitKey | Should -BeTrue
        & $Mod { $script:InputClosed = $true }
        (Get-MenuReturn 'Read-JuicerMeasureStart' @('') @{ Exe = 'dos.exe' }).Delay | Should -Be 20
    }

    It 'la información de un juego de Java dice por qué no lleva ritmo, y nada más' {
        $M.Backend.State.FpsBackend = 'nvidia'
        $text = Join-MenuText @(Write-JuicerGamePacerInfo @{ Name = 'Minecraft'; ExeName = 'javaw.exe'; Exe = 'javaw.exe'; Dir = '' } 6>&1)
        $text | Should -BeLike '*Sin frame pacer: con javaw.exe funcionan todos los programas de Java*'
        $text | Should -Not -BeLike '*Ritmo automático*'
    }

    It 'cómo ha ido un juego: sólo con las medidas comparables, y con dos o más' {
        Mock -ModuleName WinJuicer Get-JuicerGameTrend { @{ Points = @(@{ Comparable = $true; Low1 = 90.0 }, @{ Comparable = $false; Low1 = 200.0 }, @{ Comparable = $true; Low1 = 110.0 }); Summary = 'Resumen de prueba.' } }
        $text = Join-MenuText @(Write-JuicerGameTrend 'uno.exe' 6>&1)
        $text | Should -BeLike '*1 % bajo de tus 2 medidas comparables*(90 FPS)*(110 FPS)*Resumen de prueba.*'
        $text.Contains([string][char]0x2588) | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerGameTrend { @{ Points = @(@{ Comparable = $true; Low1 = 90.0 }); Summary = '' } }
        @(Write-JuicerGameTrend 'uno.exe' 6>&1).Count | Should -Be 0
    }

    It 'configurar un juego: con una sola gráfica lo dice donde se puede leer' {
        $exe = Join-Path $TestDrive 'juego.exe'
        [IO.File]::WriteAllText($exe, 'x')
        # The screen is cleared by each header: what counts is what is written after the last one.
        Mock -ModuleName WinJuicer Write-JuicerHeader { [void]$script:MenuLog.Add([string](& $script:Mod { $script:MenuNotice })) }
        [void](Invoke-MenuScreen 'Show-JuicerConfigureGame' @($exe, 'n'))
        $MenuLog.Count | Should -Be 2
        $MenuLog[1] | Should -BeLike 'Sólo hay una tarjeta gráfica*'
    }
}

Describe 'Menú del frame pacer' {
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Update-JuicerGameSafety { @{ Protected = @(); Warned = @(); Unread = $false } }
        Mock -ModuleName WinJuicer Repair-JuicerGameSetups { @() }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { @() }
        Mock -ModuleName WinJuicer Get-JuicerPacerConflictsHere { @() }
        Mock -ModuleName WinJuicer Get-JuicerMainGpuVendor { 'NVIDIA' }
        Mock -ModuleName WinJuicer Get-JuicerUnlimitedGames { 'dota2.exe' }
        Mock -ModuleName WinJuicer Get-JuicerFpsLimits { @{ Id = 'fps:cs2.exe'; Exe = 'cs2.exe'; Fps = 141; Exact = 0; Backend = 'nvidia' } }
        Mock -ModuleName WinJuicer Add-JuicerFpsLimit { New-MenuResult 'Frame pacer' }
        Mock -ModuleName WinJuicer Set-JuicerPacerPriority { New-MenuResult 'Frame pacer' }
        Mock -ModuleName WinJuicer Undo-JuicerEntry { New-MenuResult 'Frame pacer' 'Deshecho' }
        Mock -ModuleName WinJuicer Update-JuicerFpsLimits { New-MenuResult 'Frame pacer' }
        Mock -ModuleName WinJuicer Set-JuicerPacerEngine { New-MenuResult 'Frame pacer' }
        Mock -ModuleName WinJuicer Clear-JuicerPacerCalibration { return }
    }

    It 'la opción <Key>: el resultado se lee antes de que se limpie la pantalla' -ForEach @(
        @{ Key = 'A'; More = @('cs2.exe', '') }
        @{ Key = 'M'; More = @() }
        @{ Key = 'P'; More = @('1', 'L') }
        @{ Key = 'Q'; More = @('1') }
        @{ Key = 'E'; More = @('1') }
        @{ Key = 'O'; More = @() }
        @{ Key = 'R'; More = @() }
    ) {
        Mock -ModuleName WinJuicer Write-JuicerHeader { [void]$script:MenuLog.Add('Pantalla') }
        Mock -ModuleName WinJuicer Show-JuicerResults { [void]$script:MenuLog.Add('Resultado') }
        [void](Invoke-MenuScreen 'Show-JuicerLimiter' (@($Key) + @($More) + @('')))
        @($MenuLog) | Should -Be @('Pantalla', 'Resultado', 'Espera', 'Pantalla')
    }

    It 'olvidar las calibraciones y cambiar de motor lo dicen aunque no haya nada que recalcular' {
        Mock -ModuleName WinJuicer Update-JuicerFpsLimits { return }
        Mock -ModuleName WinJuicer Set-JuicerPacerEngine { return }
        Invoke-MenuScreen 'Show-JuicerLimiter' @('O', '') | Should -BeLike '*Calibraciones olvidadas.*No había nada que cambiar.*'
        Invoke-MenuScreen 'Show-JuicerLimiter' @('E', '1', '') | Should -BeLike '*Motor del frame pacer: *'
    }

    It 'quitar un juego va por donde espera a que se cierre si está abierto' {
        [void](Invoke-MenuScreen 'Show-JuicerLimiter' @('Q', '1', ''))
        Should -Invoke -ModuleName WinJuicer Undo-JuicerEntry -Times 1 -Exactly -ParameterFilter { $Id -eq 'fps:cs2.exe' }
    }

    It 'un número que no existe se dice y no hace nada' {
        Invoke-MenuScreen 'Show-JuicerLimiter' @('Q', '8', '') | Should -BeLike '*No existe el número 8.*'
        Invoke-MenuScreen 'Show-JuicerLimiter' @('P', '1', 'X', '') | Should -BeLike '*Opción no válida: X*'
        Should -Invoke -ModuleName WinJuicer Undo-JuicerEntry -Times 0 -Exactly
        Should -Invoke -ModuleName WinJuicer Set-JuicerPacerPriority -Times 0 -Exactly
    }

    It 'calibrar: avisa si han cambiado los sombreadores, y empieza como se le diga' {
        Mock -ModuleName WinJuicer Get-JuicerShaderWarning { 'Desde tu última medida ha cambiado el driver.' }
        Mock -ModuleName WinJuicer Get-JuicerBenchNote { 'Usa la prueba del propio juego.' }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationProposal { $null }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { [void]$script:MenuLog.Add("$Exe $Seconds s, tecla $([bool]$WaitKey), espera $Delay"); New-JuicerFinding 'Juego: cs2.exe' 'Info' 'medida' }
        Invoke-MenuScreen 'Show-JuicerLimiter' @('C', '1', '2', 'C', '') | Should -BeLike '*ha cambiado el driver.*Usa la prueba del propio juego.*'
        $MenuLog[0] | Should -Be 'cs2.exe 90 s, tecla False, espera 20'
        [void](Invoke-MenuScreen 'Show-JuicerLimiter' @('C', '1', '', '', ''))
        $MenuLog[0] | Should -BeLike 'cs2.exe 60 s, tecla True,*'
    }

    It 'verificar otro día: V sale sólo si hay algo por verificar, y con un juego no pregunta cuál' {
        Invoke-MenuScreen 'Show-JuicerLimiter' @('V', '') | Should -BeLike '*Opción no válida: V*'
        $script:MenuPending = @{ Exe = 'cs2.exe'; Old = 141; New = 150; Action = 'Subir'; Why = 'x' }
        Mock -ModuleName WinJuicer Get-JuicerCalibrationState { 'Activa' }
        Mock -ModuleName WinJuicer Select-JuicerCalibration { @{ Fps = 150; Date = ''; Verified = '' } }
        Mock -ModuleName WinJuicer Get-JuicerPendingVerify { $script:MenuPending }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerVerify { [void]$script:MenuLog.Add("Verifica $($Proposal.New), tecla $([bool]$WaitKey)"); @{ Findings = @(New-JuicerFinding 'Frame pacer: cs2.exe' 'Ok' 'Verificado a 150 FPS'); Decision = @{ Action = 'Confirmado' }; NextProposal = $null } }
        $text = Invoke-MenuScreen 'Show-JuicerLimiter' @('V', '', '')
        $text | Should -BeLike '*1. cs2.exe:*Sin verificar: es una subida*V Verificar un juego*sostiene sus 150 FPS*Verificado a 150 FPS*'
        @($MenuLog) | Should -Be @('Verifica 150, tecla True', 'Espera')
        # Once checked it says when, and there is nothing left to choose.
        Mock -ModuleName WinJuicer Select-JuicerCalibration { @{ Fps = 150; Date = ''; Verified = '2026-03-12T10:00:00' } }
        $script:MenuPending = $null
        $text = Invoke-MenuScreen 'Show-JuicerLimiter' @('')
        $text | Should -BeLike '*Verificado el *'
        $text | Should -Not -BeLike '*Verificar un juego*'
    }

    It 'si no se puede verificar lo dice y vuelve; si no lo sostiene, propone otro ritmo' {
        Mock -ModuleName WinJuicer Get-JuicerPendingVerify { @{ Exe = 'cs2.exe'; Old = 141; New = 150; Action = 'Subir'; Why = 'x' } }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerVerify { throw 'No se pudo leer la pantalla.' }
        Mock -ModuleName WinJuicer Invoke-JuicerConsoleCalibration { [void]$script:MenuLog.Add("Propone $($Proposal.New)") }
        Invoke-MenuScreen 'Invoke-JuicerVerifyLater' @('') @{ Exe = 'cs2.exe' } | Should -BeLike '*No se pudo verificar: No se pudo leer la pantalla.*'
        $MenuLog.Count | Should -Be 0
        Mock -ModuleName WinJuicer Invoke-JuicerPacerVerify { @{ Findings = @(New-JuicerFinding 'Frame pacer: cs2.exe' 'Medio' 'No sostiene 150 FPS'); Decision = @{ Action = 'Bajar' }; NextProposal = @{ Exe = 'cs2.exe'; New = 141 } } }
        Invoke-MenuScreen 'Invoke-JuicerVerifyLater' @('') @{ Exe = 'cs2.exe' } | Should -BeLike '*No sostiene 150 FPS*'
        @($MenuLog) | Should -Be @('Propone 141')
    }

    It 'un cambio en espera que al final no se ha hecho se dice con su motivo' {
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { New-MenuResult 'Frame pacer: a.exe' 'NoAplica' 'fps:a.exe' 'Sin tocar: tiene antitrampas.' }
        Invoke-MenuScreen 'Show-JuicerLimiter' @('') | Should -BeLike '*Frame pacer: a.exe*Sin tocar: tiene antitrampas.*'
    }

    It 'un juego que falla desde que se optimizó sale con su aviso' {
        Mock -ModuleName WinJuicer Update-JuicerGameSafety { @{ Protected = @(); Warned = @(@{ Exe = 'cs2.exe'; Name = 'Counter-Strike 2'; Kind = 'Cierre'; Before = 0; Count = 2; Worse = $false }); Unread = $false } }
        Invoke-MenuScreen 'Show-JuicerLimiter' @('') | Should -BeLike '*Counter-Strike 2 se ha cerrado con error 2 veces*T es el modo prudente*'
    }

    It 'con su archivo en uso se dice y se vuelve, sin dar un error' {
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { throw 'El archivo está en uso.' }
        Mock -ModuleName WinJuicer Read-JuicerPacer { throw 'El archivo del frame pacer está en uso.' }
        Invoke-MenuScreen 'Show-JuicerLimiter' | Should -BeLike '*El archivo del frame pacer está en uso.*'
        $MenuPrompts.Count | Should -Be 0
        @($MenuLog) | Should -Be @('Espera')
    }
}

Describe 'Perfiles, exportar e importar' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer New-JuicerRestorePoint { @{ Ok = $true; Message = 'Punto de restauración creado.' } }
    }
    AfterEach { Clear-MenuJournal }

    It 'V simula y S ya no hace nada: explica qué tecla es' {
        Mock -ModuleName WinJuicer Invoke-JuicerTweakSet { New-MenuResult 'Algo' 'Simulado' }
        [void](Invoke-MenuScreen 'Show-JuicerProfiles' @('V 1', ''))
        [void](Invoke-MenuScreen 'Show-JuicerProfiles' @('V', '1', ''))
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweakSet -Times 2 -Exactly -ParameterFilter { $Simulate }
        Invoke-MenuScreen 'Show-JuicerProfiles' @('S 1', '') | Should -BeLike '*Para simular ahora es V.*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweakSet -Times 2 -Exactly
    }

    It 'lo que no conviene en este equipo se dice, e Intro lo deja fuera' {
        Mock -ModuleName WinJuicer Split-JuicerPending { @{ Todo = @((Find-JuicerTweak 'juegos.modo'), (Find-JuicerTweak 'juegos.raton')); LeftOut = @() } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweakSet { [void]$script:MenuLog.Add((@($Tweaks | ForEach-Object { $_.Id }) -join ',')); New-MenuResult 'Algo' }
        # Without any, the one question there was.
        Invoke-MenuScreen 'Show-JuicerProfiles' @('1', 's', '') | Should -Not -BeLike '*No conviene*'
        $MenuPrompts[1] | Should -Be '¿Aplicar 2 ajustes? (S/N)'
        $MenuLog[0] | Should -Be 'juegos.modo,juegos.raton'

        Mock -ModuleName WinJuicer Get-JuicerConsoleAdvice { @{ 'juegos.modo' = @{ Verdict = 'NoRecomendado'; Reason = 'Aquí no sirve.' } } }
        Invoke-MenuScreen 'Show-JuicerProfiles' @('1', '', 's', '') | Should -BeLike '*No conviene en este equipo:*Modo juego*: Aquí no sirve.*'
        $MenuPrompts[1] | Should -Be '¿Dejar fuera lo que no conviene? (S/N, Intro = sí)'
        $MenuPrompts[2] | Should -Be '¿Aplicar 1 ajuste? (S/N)'
        $MenuLog[0] | Should -Be 'juegos.raton'
        # Only a written no brings it in.
        [void](Invoke-MenuScreen 'Show-JuicerProfiles' @('1', 'n', 's', ''))
        $MenuPrompts[2] | Should -Be '¿Aplicar 2 ajustes? (S/N)'
        $MenuLog[0] | Should -Be 'juegos.modo,juegos.raton'
        # Simulating asks nothing, and says it.
        Invoke-MenuScreen 'Show-JuicerProfiles' @('V 1', '') | Should -BeLike '*No conviene en este equipo:*'
        $MenuLog[0] | Should -Be 'juegos.modo,juegos.raton'
        # When it was all there was left, nothing is asked either.
        Mock -ModuleName WinJuicer Split-JuicerPending { @{ Todo = @(Find-JuicerTweak 'juegos.modo'); LeftOut = @() } }
        Invoke-MenuScreen 'Show-JuicerProfiles' @('1', '', '') | Should -BeLike '*No queda nada más que aplicar.*'
        @($MenuLog) | Should -Be @('Espera')
    }

    It 'cada nivel dice lo que hace de verdad' {
        $text = Invoke-MenuScreen 'Show-JuicerProfiles' @('')
        $text | Should -BeLike '*sin grabación de Game Bar*'
        $text | Should -BeLike '*sin parte de la seguridad de Windows*'
        $text | Should -BeLike '*Cada ajuste se puede deshacer.*'
        # Not everything can be undone: the protection and Mantenimiento cannot.
        $text | Should -Not -BeLike '*Todo se puede deshacer*'
    }

    It 'un perfil con algo que aquí no aplica o no se puede leer lo nombra, y no dice que está todo aplicado' {
        $script:MenuSplit = @{
            Todo = @(); LeftOut = @(
                @{ Id = 'a'; Title = 'Ajuste de Windows 11'; State = 'NoAplica'; Reason = 'Sólo en Windows 11.' }
                @{ Id = 'b'; Title = 'Ajuste ilegible'; State = 'Error'; Reason = 'Acceso denegado.' }
            )
        }
        Mock -ModuleName WinJuicer Split-JuicerPending { $script:MenuSplit }
        $want = '*Se queda fuera:*Ajuste de Windows 11: no aplica en este equipo. Sólo en Windows 11.*Ajuste ilegible: no se ha podido leer cómo está. Acceso denegado.*No queda nada más que aplicar.*'
        $text = Invoke-MenuScreen 'Show-JuicerProfiles' @('1', '')
        $text | Should -BeLike $want
        $text | Should -Not -BeLike '*Ya está todo aplicado*'
        Mock -ModuleName WinJuicer Get-JuicerRecommendedTweaks { @() }
        $text = Invoke-MenuScreen 'Show-JuicerRecommended'
        $text | Should -BeLike $want
        $text | Should -Not -BeLike '*todo lo recomendado*'
        # Nothing left out: then it is all applied.
        $script:MenuSplit = @{ Todo = @(); LeftOut = @() }
        Invoke-MenuScreen 'Show-JuicerProfiles' @('1', '') | Should -BeLike '*Ya está todo aplicado.*'
        Invoke-MenuScreen 'Show-JuicerRecommended' | Should -BeLike '*Ya tienes aplicado todo lo recomendado para este equipo.*'
    }

    It 'exportar: una carpeta vale, dice dónde queda y pregunta antes de pisar un archivo' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $folder = Join-Path $TestDrive 'exportar'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $file = Join-Path $folder 'winjuicer-config.json'
        Invoke-MenuScreen 'Show-JuicerExport' @("`"$folder`"") | Should -BeLike '*Configuración guardada en *winjuicer-config.json: 1 ajuste*'
        Test-Path -LiteralPath $file | Should -BeTrue
        [IO.File]::WriteAllText($file, 'mío')
        [void](Invoke-MenuScreen 'Show-JuicerExport' @($file, 'n'))
        $MenuPrompts[1] | Should -BeLike '*ya existe. ¿Lo sustituyo?*'
        [IO.File]::ReadAllText($file) | Should -Be 'mío'
        Invoke-MenuScreen 'Show-JuicerExport' @('0') | Should -Not -BeLike '*guardada*'
    }

    It 'importar enseña ajustes y preferencias juntos, pregunta una vez y aplica los dos' {
        $file = Join-Path $TestDrive 'importar.json'
        [IO.File]::WriteAllText($file, '{ "Version": 1, "Tweaks": ["juegos.modo"], "Toggles": { "pref.oscuro": true }, "Apps": [], "Dns": null }')
        [void](Invoke-MenuScreen 'Show-JuicerImport' @($file, 'n'))
        (Read-JuicerJournal).Count | Should -Be 0
        $text = Invoke-MenuScreen 'Show-JuicerImport' @($file, 's')
        $text | Should -BeLike '*Modo juego*Tema oscuro: sí*'
        @($MenuPrompts | Where-Object { $_ -like '*¿Aplicar*' }).Count | Should -Be 1
        $journal = Read-JuicerJournal
        Get-JuicerJournalEntry $journal 'juegos.modo' | Should -Not -BeNullOrEmpty
        Get-JuicerJournalEntry $journal 'pref.oscuro' | Should -Not -BeNullOrEmpty
        # A second time there is nothing left, and nothing to ask.
        Invoke-MenuScreen 'Show-JuicerImport' @($file) | Should -BeLike '*Ya está todo aplicado.*'
    }

    It 'importar nombra las preferencias que se quedan fuera, y lo que se pierde al quitar una app' {
        Mock -ModuleName WinJuicer Get-JuicerConfigToggles { @() }
        Mock -ModuleName WinJuicer Get-JuicerConfigTogglesLeftOut { @{ Id = 'pref.x'; Title = 'Finalizar tarea'; State = 'NoAplica'; Reason = 'Necesita Windows 11 23H2 o posterior.' } }
        $file = Join-Path $TestDrive 'fuera.json'
        [IO.File]::WriteAllText($file, '{ "Version": 1, "Tweaks": ["juegos.modo"], "Toggles": { "pref.oscuro": true }, "Apps": [], "Dns": null }')
        $text = Invoke-MenuScreen 'Show-JuicerImport' @($file, 'n')
        $text | Should -BeLike '*Se queda fuera:*Finalizar tarea: no aplica en este equipo. Necesita Windows 11 23H2 o posterior.*Modo juego*'
        $text | Should -Not -BeLike '*guarda dentro*'
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        $text = Invoke-MenuScreen 'Show-JuicerImport' @($file)
        $text | Should -BeLike '*Finalizar tarea*No queda nada más que aplicar.*'
        $text | Should -Not -BeLike '*Ya está todo aplicado*'
        # An app: what goes with it is said before the question.
        Mock -ModuleName WinJuicer Split-JuicerPending { @{ Todo = @(@{ Id = 'app:Microsoft.MicrosoftStickyNotes'; Title = 'Quitar Notas rápidas'; Level = 2 }); LeftOut = @() } }
        $text = Invoke-MenuScreen 'Show-JuicerImport' @($file, 'n')
        $text | Should -BeLike '*Quitar Notas rápidas*lo que guarda dentro*tus notas se pierden para siempre.*'
    }

    It 'importar un archivo que no lo es lo dice y no toca nada' {
        $file = Join-Path $TestDrive 'otro.json'
        [IO.File]::WriteAllText($file, 'hola')
        Invoke-MenuScreen 'Show-JuicerImport' @($file) | Should -BeLike '*No es un archivo de configuración de Win Juicer*'
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'sin punto de restauración, un ajuste Extremo espera a que digas que sí' {
        Mock -ModuleName WinJuicer New-JuicerRestorePoint { @{ Ok = $false; Message = 'Está desactivada.' } }
        $script:MenuExtreme = Find-JuicerTweak 'seguridad.hipervisor'
        $before = Get-MachineSnapshot $M
        $script:MenuAnswers = New-Object System.Collections.Queue
        $script:MenuPrompts = New-Object System.Collections.ArrayList
        $script:MenuAnswers.Enqueue('n')
        $no = @(Invoke-JuicerTweakSet @($MenuExtreme) -AcceptRisk 6>$null)
        $MenuPrompts[0] | Should -BeLike '*¿Seguir sin él?*'
        @($no | ForEach-Object { $_.Outcome }) | Should -Be @('NoAplica')
        Get-MachineSnapshot $M | Should -Be $before
        $script:MenuAnswers.Enqueue('s')
        $yes = @(Invoke-JuicerTweakSet @($MenuExtreme) -AcceptRisk 6>$null)
        @($yes | Where-Object { $_.Outcome -eq 'NoAplica' -and $_.Message -like '*punto de restauración*' }).Count | Should -Be 0
        # Without anybody to ask, -AceptoRiesgos was the answer.
        & $Mod { $script:Interactive = $false }
        [void](Invoke-JuicerTweakSet @($MenuExtreme) -AcceptRisk 6>$null)
        $MenuPrompts.Count | Should -Be 2
    }
}

Describe 'Diagnóstico: guardar el informe' {
    BeforeEach {
        $script:M = New-FakeMachine
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Get-JuicerAudit { @{ Area = 'Windows'; Severity = 'Medio'; Title = 'Algo que mirar'; Detail = 'Detalle.'; Fix = ''; Go = '' } }
        Mock -ModuleName WinJuicer Update-JuicerAuditState { 'Desde la última vez has arreglado 1 cosa.' }
        Mock -ModuleName WinJuicer Save-JuicerAuditReport { 'C:\Escritorio\informe.txt' }
    }

    It 'G lo guarda y dice dónde; otra tecla se dice sin volver a revisar el equipo' {
        & $Mod { $script:Screen = $true }
        $text = Invoke-MenuScreen 'Show-JuicerAudit' @('zz', 'G')
        $text | Should -BeLike '*Desde la última vez has arreglado 1 cosa.*Opción no válida: zz*Informe guardado en C:\Escritorio\informe.txt*'
        Should -Invoke -ModuleName WinJuicer Get-JuicerAudit -Times 1 -Exactly
        # With what Win Juicer has changed, for whoever is asked for help.
        Should -Invoke -ModuleName WinJuicer Save-JuicerAuditReport -Times 1 -Exactly -ParameterFilter { $Changes -and $Changes.ContainsKey('Applied') }
    }

    It 'si no se puede guardar, lo dice' {
        & $Mod { $script:Screen = $true }
        Mock -ModuleName WinJuicer Save-JuicerAuditReport { throw 'Disco lleno' }
        Invoke-MenuScreen 'Show-JuicerAudit' @('g') | Should -BeLike '*No se pudo guardar el informe: Disco lleno*'
    }

    It 'desde la línea de órdenes no pregunta' {
        [void](Invoke-MenuScreen 'Show-JuicerAudit')
        $MenuPrompts.Count | Should -Be 0
    }
}

Describe 'Instalar, debloat y red' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Test-JuicerWinget { $true }
        Mock -ModuleName WinJuicer Get-JuicerWingetInstalled { @{} }
        Mock -ModuleName WinJuicer Get-JuicerAppSuggestions { @{} }
        Mock -ModuleName WinJuicer Start-JuicerWinget { return }
    }
    AfterEach { Clear-MenuJournal }

    It 'instalar: sólo dice que se ha abierto una ventana si se ha abierto, y con qué' {
        $text = Invoke-MenuScreen 'Show-JuicerInstall' @('9999', '')
        $text | Should -BeLike '*No existe el número 9999.*'
        $text | Should -Not -BeLike '*Se ha abierto*'
        Should -Invoke -ModuleName WinJuicer Start-JuicerWinget -Times 0 -Exactly
        @($MenuLog).Count | Should -Be 0

        $text = Invoke-MenuScreen 'Show-JuicerInstall' @('1,9999', '')
        $text | Should -BeLike '*Se ha abierto una ventana con winget para instalar *: ahí verás el progreso.*No existe el número 9999.*'
        Should -Invoke -ModuleName WinJuicer Start-JuicerWinget -Times 1 -Exactly -ParameterFilter { $Action -eq 'install' -and @($Ids).Count -eq 1 }

        Invoke-MenuScreen 'Show-JuicerInstall' @('Q 1', '') | Should -BeLike '*con winget para desinstalar *'
        Should -Invoke -ModuleName WinJuicer Start-JuicerWinget -Times 1 -Exactly -ParameterFilter { $Action -eq 'uninstall' }
        Invoke-MenuScreen 'Show-JuicerInstall' @('A', '') | Should -BeLike '*para actualizar los programas que reconoce*'
        Should -Invoke -ModuleName WinJuicer Start-JuicerWinget -Times 1 -Exactly -ParameterFilter { $Action -eq 'upgrade' }
    }

    It 'debloat: T sin ninguna recomendada lo dice' {
        Mock -ModuleName WinJuicer Get-JuicerDebloatState { @{ Name = 'Microsoft.BingNews'; Title = 'Noticias'; What = 'Noticias.'; Class = 'Opcional'; Need = ''; Recommended = $false; Retired = '' } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweakSet { return }
        Invoke-MenuScreen 'Show-JuicerDebloat' @('T', '') | Should -BeLike '*No queda ninguna app marcada con «+».*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweakSet -Times 0 -Exactly
    }

    It 'debloat: lo que guarda dentro la app se dice antes de quitarla' {
        Mock -ModuleName WinJuicer Get-JuicerDebloatState { @{ Name = 'Microsoft.MicrosoftStickyNotes'; Title = 'Notas rápidas'; What = 'Notas.'; Class = 'Opcional'; Need = ''; Recommended = $false; Retired = '' } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweakSet { throw 'no se ha dicho que sí' }
        $text = Invoke-MenuScreen 'Show-JuicerDebloat' @('1', 'n', '')
        $text | Should -BeLike '*Se borra también lo que guarda dentro.*vacía, y sólo en tu cuenta.*tus notas se pierden para siempre.*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweakSet -Times 0 -Exactly
    }

    It 'limpiar: dice qué borra antes de preguntar, sin quitarle hierro' {
        Mock -ModuleName WinJuicer Get-JuicerCleanupPreview { @{} }
        Mock -ModuleName WinJuicer Format-JuicerCleanupPreview { 'Temporales: 1 GB' }
        Mock -ModuleName WinJuicer Invoke-JuicerCleanup { throw 'no se ha dicho que sí' }
        $text = Invoke-MenuScreen 'Show-JuicerMaintenance' @('1', 'n', '')
        $text | Should -BeLike '*Temporales: 1 GB*No se puede deshacer: borra temporales*informes de programas que se cerraron solos*'
        $text | Should -Not -BeLike '*sólo borra lo que Windows*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerCleanup -Times 0 -Exactly
    }

    It 'restablecer la red: dice lo que se pierde antes de preguntar, y con un no no toca nada' {
        Mock -ModuleName WinJuicer Get-JuicerNetResetWarning { 'Se borra lo que pusiste a mano.' }
        Mock -ModuleName WinJuicer Invoke-JuicerNetworkReset { @{ Step = 'Winsock'; Ok = $true } }
        $text = Invoke-MenuScreen 'Show-JuicerMaintenance' @('5', 'n', '')
        $text | Should -BeLike '*Se borra lo que pusiste a mano.*'
        $text | Should -Not -BeLike '*Reinicia el equipo*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerNetworkReset -Times 0 -Exactly
        @($MenuLog).Count | Should -Be 0
        Invoke-MenuScreen 'Show-JuicerMaintenance' @('5', 's', '') | Should -BeLike '*Winsock*Reinicia el equipo para completar.*'
    }

    It 'restablecer la red sin copia: sólo si lo dices' {
        Mock -ModuleName WinJuicer Get-JuicerNetResetWarning { 'Aviso.' }
        Mock -ModuleName WinJuicer Invoke-JuicerNetworkReset { @{ Step = 'No se pudo guardar la copia'; Ok = $false } }
        Invoke-MenuScreen 'Show-JuicerMaintenance' @('5', 's', 'n', '') | Should -Not -BeLike '*Reinicia el equipo*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerNetworkReset -Times 0 -Exactly -ParameterFilter { $WithoutCopy }
        [void](Invoke-MenuScreen 'Show-JuicerMaintenance' @('5', 's', 's', ''))
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerNetworkReset -Times 1 -Exactly -ParameterFilter { $WithoutCopy }
    }

    It 'restablecer Windows Update pregunta, como la ventana' {
        Mock -ModuleName WinJuicer Invoke-JuicerUpdateReset { @{ Step = 'Servicios'; Ok = $true } }
        [void](Invoke-MenuScreen 'Show-JuicerMaintenance' @('6', 'n', ''))
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerUpdateReset -Times 0 -Exactly
        [void](Invoke-MenuScreen 'Show-JuicerMaintenance' @('6', 's', ''))
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerUpdateReset -Times 1 -Exactly
    }

    It 'crear un punto de restauración a mano' {
        Mock -ModuleName WinJuicer New-JuicerRestorePoint { @{ Ok = $true; Message = 'Punto de restauración creado.' } }
        Invoke-MenuScreen 'Show-JuicerMaintenance' @('7', '') | Should -BeLike '*Punto de restauración creado.*Si más adelante activas la protección contra contenido adulto y vuelves a este punto, se quita*'
        @($MenuLog) | Should -Be @('Espera')
        # With the protection on, the point has it.
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        Invoke-MenuScreen 'Show-JuicerMaintenance' @('7', '') | Should -Not -BeLike '*vuelves a este punto*'
    }
}

Describe 'Deshacer' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
    }
    AfterEach { Clear-MenuJournal }

    It 'lo de otra cuenta lleva su nombre, y sin saberlo no se pone nada' {
        Mock -ModuleName WinJuicer Get-JuicerEntryAccount { 'Marta' }
        Invoke-MenuScreen 'Show-JuicerUndo' @('') | Should -BeLike '*Modo juego*(de la cuenta Marta)*'
        Mock -ModuleName WinJuicer Get-JuicerEntryAccount { '' }
        Invoke-MenuScreen 'Show-JuicerUndo' @('') | Should -Not -BeLike '*de la cuenta*'
        Mock -ModuleName WinJuicer Get-JuicerEntryAccount { throw 'roto' }
        Invoke-MenuScreen 'Show-JuicerUndo' @('') | Should -BeLike '*Modo juego*'
    }

    It 'dice con sus palabras qué se vuelve a aplicar y qué se completa' {
        Format-JuicerDriftAction @(@{ Kind = 'Ampliado' }) | Should -Be 'completar 1 ajuste'
        Format-JuicerDriftAction @(@{ Kind = '' }, @{ Kind = 'Fps' }) | Should -Be 'volver a aplicar 2 cambios'
        Format-JuicerDriftAction @(@{ Kind = '' }, @{ Kind = 'Ampliado' }) | Should -Be 'volver a aplicar 1 cambio y completar 1 ajuste'
        Mock -ModuleName WinJuicer Get-JuicerDrift { @{ Id = 'juegos.modo'; Title = 'Modo juego'; Kind = 'Ampliado'; State = 'Parcial'; Level = 1; Pending = @() } }
        $text = Invoke-MenuScreen 'Show-JuicerUndo' @('')
        $MenuPrompts[0] | Should -BeLike '*V para completar 1 ajuste*'
        # Nobody has undone anything here, and the note says so.
        $text | Should -BeLike '*Lo que aplicaste sigue puesto.*'
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -BeLike '*complétalo en Deshacer (11)*'
    }

    It 'deshacer todo ofrece quitar también las tareas que siguen activas' {
        Mock -ModuleName WinJuicer Get-JuicerActiveTasks { @{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' } }
        Mock -ModuleName WinJuicer Disable-JuicerActiveTasks { return }
        $text = Invoke-MenuScreen 'Show-JuicerUndo' @('T', 's', 's')
        $text | Should -BeLike '*También sigue activa la tarea que optimiza*Sigue activa la tarea que optimiza*Quitada la tarea que optimiza*'
        Should -Invoke -ModuleName WinJuicer Disable-JuicerActiveTasks -Times 1 -Exactly
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'una app que la Tienda ya no tiene se puede quitar de la lista; un fallo de red, no' {
        Mock -ModuleName WinJuicer Clear-JuicerRemovedApp { New-MenuResult 'Sacar de Deshacer' 'Aplicado' $Id }
        $script:MenuAnswers = New-Object System.Collections.Queue
        $script:MenuPrompts = New-Object System.Collections.ArrayList
        $script:MenuAnswers.Enqueue('s')
        $gone = New-MenuResult 'Quitar Noticias' 'Error' 'app:Microsoft.BingNews' (Format-JuicerAppGone 'Microsoft.BingNews')
        $offline = New-MenuResult 'Quitar El Tiempo' 'Error' 'app:Microsoft.BingWeather' 'Sin internet.'
        [void](Invoke-JuicerGoneApps @($offline) 6>&1)
        $MenuPrompts.Count | Should -Be 0
        Join-MenuText @(Invoke-JuicerGoneApps @($gone, $offline) 6>&1) | Should -BeLike '*Microsoft ya no ofrece esta app*'
        $MenuPrompts.Count | Should -Be 1
        Should -Invoke -ModuleName WinJuicer Clear-JuicerRemovedApp -Times 1 -Exactly -ParameterFilter { $Id -eq 'app:Microsoft.BingNews' }
        # With nobody to ask, the list stays as it is.
        & $Mod { $script:Interactive = $false }
        [void](Invoke-JuicerGoneApps @($gone) 6>&1)
        $MenuPrompts.Count | Should -Be 1
    }

    It 'un diario dañado ofrece la copia; uno que está en uso, sólo lo dice' {
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() })
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() }, @{ Id = 'b'; Title = 'B'; Actions = @() })
        [IO.File]::WriteAllText((Get-JuicerJournalPath), '{ esto no es json')
        [void](Invoke-MenuScreen 'Show-JuicerUndo' @('n'))
        $MenuPrompts[0] | Should -BeLike '*¿Restauro la copia anterior del diario?*'
        Mock -ModuleName WinJuicer Read-JuicerJournal { & $script:Mod { $script:JournalReadKind = 'Ocupado' }; throw 'El diario está en uso.' }
        Invoke-MenuScreen 'Show-JuicerUndo' | Should -BeLike '*El diario está en uso.*'
        $MenuPrompts.Count | Should -Be 0
    }
}

Describe 'Conexión, novedades y quitar Win Juicer' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Invoke-JuicerConnectionTest { @{ Route = $null; Router = $null; Internet = $null; Findings = @(@{ Area = 'Conexión'; Severity = 'Ok'; Title = 'Tu conexión va bien'; Detail = 'Sin cortes.'; Fix = ''; Go = '' }) } }
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $true; Results = @(); Message = 'Win Juicer se ha quitado.' } }
        Mock -ModuleName WinJuicer Get-JuicerUninstallPlan { @{ Shield = $true; Entries = @(); Tasks = @(); Copy = ''; Downloads = ''; Data = 'C:\ProgramData\WinJuicer'; Own = '' } }
    }

    It 'la conexión: dice con quién contacta, y no empieza hasta que lo dices' {
        & $Mod { $script:Screen = $true }
        $text = Invoke-MenuScreen 'Show-JuicerConnection' @('0')
        $text | Should -BeLike '*sólo contacta con dos direcciones*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerConnectionTest -Times 0 -Exactly
        Invoke-MenuScreen 'Show-JuicerConnection' @('') | Should -BeLike '*Tu conexión va bien*'
        Mock -ModuleName WinJuicer Invoke-JuicerConnectionTest { throw 'sin red' }
        Invoke-MenuScreen 'Show-JuicerConnection' @('') | Should -BeLike '*No se pudo hacer la prueba: sin red*'
    }

    It 'novedades: las tres últimas, y sin lista lo dice' {
        Mock -ModuleName WinJuicer Get-JuicerNews { foreach ($i in 1..4) { @{ Title = "Versión $i"; Lines = @("Cosa $i") } } }
        $text = Invoke-MenuScreen 'Show-JuicerNews'
        $text | Should -BeLike '*Versión 1*Cosa 1*Versión 3*Cosa 3*'
        $text | Should -Not -BeLike '*Versión 4*'
        Mock -ModuleName WinJuicer Get-JuicerNews { return }
        Invoke-MenuScreen 'Show-JuicerNews' | Should -BeLike '*no trae la lista de novedades*'
    }

    It 'quitar Win Juicer: enseña qué se queda, con un no sigue todo, y con un sí el menú se cierra' {
        $text = Invoke-MenuScreen 'Show-JuicerMainMenu' @('19', 'n', '19', 's')
        $text | Should -BeLike '*La protección contra contenido adulto sigue puesta: es para siempre.*No se ha quitado nada.*Win Juicer se ha quitado.*'
        $MenuAnswers.Count | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerUninstall -Times 1 -Exactly
    }

    It 'si algo no se pudo deshacer, el menú sigue abierto' {
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $false; Results = @(); Message = 'Win Juicer no se ha quitado. Hay un juego abierto.' } }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('19', 's', '0') | Should -BeLike '*Hay un juego abierto.*'
        $MenuAnswers.Count | Should -Be 0
    }

    It 'una app que ya no se puede reinstalar no deja a Win Juicer sin poder quitarse' {
        Save-JuicerJournal @(@{ Id = 'app:Microsoft.BingNews'; Title = 'Quitar Noticias'; Actions = @() })
        $script:MenuGone = New-MenuResult 'Quitar Noticias' 'Error' 'app:Microsoft.BingNews' (Format-JuicerAppGone 'Microsoft.BingNews')
        $script:MenuTries = 0
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall {
            $script:MenuTries++
            if ((Read-JuicerJournal).Count -eq 0) { return @{ Ok = $true; Results = @(); Gone = @(); Message = 'Win Juicer se ha quitado.' } }
            @{ Ok = $false; Results = @($script:MenuGone); Gone = @('app:Microsoft.BingNews'); Message = 'Win Juicer no se ha quitado.' }
        }
        Mock -ModuleName WinJuicer Clear-JuicerRemovedApp { Save-JuicerJournal @(); New-MenuResult 'Quitar Noticias' 'Deshecho' $Id }
        # A no leaves it as it was.
        $r = @(Get-MenuReturn 'Invoke-JuicerConsoleUninstall' @('s', 'n'))[-1]
        $r.Code | Should -Be 1
        $MenuPrompts[1] | Should -Be '¿La quito de la lista de Deshacer? (S/N)'
        $MenuTries | Should -Be 1
        # With -Si nobody has said that it can be forgotten.
        & $Mod { $script:Interactive = $false }
        @(Get-MenuReturn 'Invoke-JuicerConsoleUninstall')[-1].Code | Should -Be 1
        (Read-JuicerJournal).Count | Should -Be 1
        & $Mod { $script:Interactive = $true }
        $script:MenuTries = 0
        $r = @(Get-MenuReturn 'Invoke-JuicerConsoleUninstall' @('s', 's', 's'))[-1]
        $r.Code | Should -Be 0
        $r.Done | Should -BeTrue
        $MenuPrompts[2] | Should -Be 'Ya no queda nada por deshacer. ¿Quitar ahora Win Juicer? (S/N)'
        $MenuTries | Should -Be 2
        # Something else still to undo: it is not offered again.
        Save-JuicerJournal @(@{ Id = 'app:Microsoft.BingNews'; Title = 'Quitar Noticias'; Actions = @() }, @{ Id = 'b'; Title = 'B'; Actions = @() })
        Mock -ModuleName WinJuicer Clear-JuicerRemovedApp { Save-JuicerJournal @(@{ Id = 'b'; Title = 'B'; Actions = @() }); New-MenuResult 'Quitar Noticias' 'Deshecho' $Id }
        @(Get-MenuReturn 'Invoke-JuicerConsoleUninstall' @('s', 's'))[-1].Code | Should -Be 1
        Clear-MenuJournal
    }

    It 'al abrir apunta de qué cuenta son los cambios, y si no puede, abre igual' {
        Mock -ModuleName WinJuicer Update-JuicerJournalOwner { 1 }
        [void](Invoke-MenuScreen 'Show-JuicerMainMenu' @('zzz', '0'))
        Should -Invoke -ModuleName WinJuicer Update-JuicerJournalOwner -Times 1 -Exactly
        Mock -ModuleName WinJuicer Update-JuicerJournalOwner { throw 'en uso' }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -BeLike '*Mi red*'
    }

    It 'lo que espera a que reinicies se dice en una línea; lo de antes de arrancar, no' {
        Mock -ModuleName WinJuicer Get-JuicerTweakState { @{ State = 'Aplicado'; Reason = ''; Pending = @(); Total = 1 } }
        Mock -ModuleName WinJuicer Get-JuicerConsoleBoot { [datetime]'2026-01-02T08:00:00' }
        Save-JuicerJournal @(@{ Id = 'juegos.hags'; Title = 'Uno'; Reboot = 'Reinicio'; AppliedAt = '2026-01-02T10:00:00'; Actions = @() })
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -BeLike '*Falta 1 cambio por completar: reinicia el PC. Tiene que ser Reiniciar, no Apagar*'
        Mock -ModuleName WinJuicer Get-JuicerConsoleBoot { [datetime]'2026-01-03T08:00:00' }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -Not -BeLike '*por completar*'
        # Nor when it is not known when the PC started.
        Mock -ModuleName WinJuicer Get-JuicerConsoleBoot { return }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -Not -BeLike '*por completar*'
        Clear-MenuJournal
    }

    It 'la carpeta de datos apartada se cuenta una sola vez' {
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'carpeta-apartada.txt'), 'C:\ProgramData\WinJuicer.apartada')
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -BeLike '*está apartada, sin borrar, en C:\ProgramData\WinJuicer.apartada*'
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -Not -BeLike '*está apartada*'
    }

    It 'el aviso de versión nueva usa el texto que lo cuenta; «A» sin versión nueva no es una opción' {
        Mock -ModuleName WinJuicer Get-JuicerUpdateNotice { @{ Local = '1'; Latest = '2'; Command = 'la-orden'; Text = 'Texto del aviso.'; Detail = 'Detalle del aviso.' } }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('0') | Should -BeLike '*Texto del aviso.*la-orden*Detalle del aviso.*'
        Mock -ModuleName WinJuicer Get-JuicerUpdateNotice { $null }
        Invoke-MenuScreen 'Show-JuicerMainMenu' @('A', '0') | Should -BeLike '*Opción no válida: A*'
    }

    It 'la versión sale en el menú principal y no en las demás pantallas' {
        $version = & $Mod { Format-JuicerVersion (Get-JuicerVersion) }
        Join-MenuText @(Write-JuicerHeader 6>&1) | Should -BeLike "*$version*"
        Join-MenuText @(Write-JuicerHeader 'Red' 6>&1) | Should -Not -BeLike "*$version*"
    }
}

Describe 'Cómo dice la consola que la protección está puesta' {
    It 'desde cuándo, cuántos días lleva y con qué filtro' {
        $script:M = New-FakeMachine
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo {
            @{ Active = $true; Since = '2026-03-01T10:00:00'; Days = 11; Level = 2; LevelTitle = 'Estricta'; ProviderTitle = 'un filtro'; Blocked = @{ Presets = @(); Sites = @('ejemplo.com'); WithLevel = @('qwant.com') }; Firewall = '' }
        }
        $text = Join-MenuText @(Write-JuicerShieldState 6>&1)
        $text | Should -BeLike '*Protección contra contenido adulto. Activa desde el *2026: lleva 11 días puesta. Estricta, con un filtro. No se puede desactivar.*'
        $text | Should -BeLike '*Bloqueadas para siempre: ejemplo.com, qwant.com (viene con la estricta).*'
    }

    It 'si la tenías y ya no está, lo dice y cómo volver a ponerla; si nunca la has tenido, no' {
        $script:M = New-FakeMachine
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo { @{ Active = $false } }
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { @{ Level = 2; Since = '2026-01-10T09:00:00'; Blocked = @(); Whole = @() } }
        Join-MenuText @(Write-JuicerShieldState 6>&1) | Should -BeLike '*no activada.*Tenías puesta la protección (estricta, desde el 10 de enero de 2026) y ya no está.*Para volver a ponerla: abre Win Juicer, o usa -ProteccionAdultos Activar.*'
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { $null }
        Join-MenuText @(Write-JuicerShieldState 6>&1) | Should -Not -BeLike '*Tenías*'
    }
}

Describe 'Un ritmo elegido a mano, al calibrar desde el menú' {
    BeforeEach {
        $script:M = New-FakeMachine
        Reset-MenuState
        Set-MenuMocks
        $script:MenuOwn = 90
        $script:MenuProposal = @{ Proposal = @{ Exe = 'uno.exe'; Old = 90; New = 120 } }
        Mock -ModuleName WinJuicer Get-JuicerPacerFps { if ($script:MenuOwn -lt 0) { throw 'no se puede leer' }; $script:MenuOwn }
        Mock -ModuleName WinJuicer Save-JuicerPacerCalibration { New-JuicerFinding 'Juego: uno.exe' 'Ok' 'Puesto' }
    }
    AfterEach { Reset-MenuState }

    It 'se avisa antes de preguntar, y con un sí se cambia' {
        Invoke-MenuScreen 'Invoke-JuicerConsoleCalibration' @('n') $MenuProposal | Should -BeLike '*Los 90 FPS de ahora los elegiste tú.*No se ha cambiado nada.*'
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 0 -Exactly
        [void](Invoke-MenuScreen 'Invoke-JuicerConsoleCalibration' @('s', '') $MenuProposal)
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 1 -Exactly
    }

    It 'sin nadie a quien preguntar se queda, y también si no se puede leer; sin uno propio, como siempre' {
        & $Mod { $script:Interactive = $false }
        Invoke-MenuScreen 'Invoke-JuicerConsoleCalibration' @() $MenuProposal | Should -BeLike '*No se ha cambiado: los 90 FPS los elegiste tú.*-LimitarFps uno.exe -Fps 120*'
        $script:MenuOwn = -1
        Invoke-MenuScreen 'Invoke-JuicerConsoleCalibration' @() $MenuProposal | Should -BeLike '*No se ha cambiado: no se ha podido leer si el ritmo de uno.exe lo elegiste tú*'
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 0 -Exactly
        $script:MenuOwn = 0
        Invoke-MenuScreen 'Invoke-JuicerConsoleCalibration' @() $MenuProposal | Should -Not -BeLike '*elegiste*'
        Should -Invoke -ModuleName WinJuicer Save-JuicerPacerCalibration -Times 1 -Exactly
    }
}

Describe 'Mi red en la consola' {
    BeforeAll {
        $script:MenuNetFile = Join-Path (Get-JuicerHome) 'conexion.json'

        # What a measurement gives back, with what each test needs of it.
        function New-MenuNetResult {
            param([hashtable]$Over = @{})
            $r = @{
                Verdict = @{ Id = 'bien'; Title = 'Tu red va bien'; Severity = 'Ok'; Detail = 'Nada que tocar.'; Why = ''; Explain = ''; Second = $null }
                Lines = @('Hasta tu router: 2 ms.'); LoadNote = ''; OfferOwn = $false; Findings = @(); Hint = $null; Advice = @(); Compare = $null; SavedWhy = ''
            }
            foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }
            $r
        }

        function New-MenuAdvice {
            param([string]$Title, [int]$Cost = 0, [string]$Fix = '', [string]$Url = '')
            @{ Id = 'x'; Title = $Title; Why = 'Por esto.'; How = 'Así.'; Cost = $Cost; Fix = $Fix; Url = $Url }
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        Set-FakeNetwork $M @(New-FakeLink)
        $M.Backend.State.GatewayMacs['192.168.1.1'] = 'AA-BB-CC-11-22-33'
        Clear-MenuJournal
        Remove-Item -LiteralPath $MenuNetFile -Force -ErrorAction SilentlyContinue
        Reset-MenuState
        Set-MenuMocks
        # The log of the machine that runs the tests is none of their business, nor its keyboard.
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        Mock -ModuleName WinJuicer Test-JuicerKeyboard { $false }
        Mock -ModuleName WinJuicer Test-JuicerKeyPressed { $false }
        $script:MenuNet = New-MenuNetResult
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet {
            [void]$script:MenuLog.Add("carga $([bool]$Load), mía $([bool]$OwnLoad), medidos $([bool]$AllowMetered), «$Setup», ciudad $CityMs")
            $script:MenuNet
        }
    }
    AfterEach {
        Remove-Item -LiteralPath $MenuNetFile -Force -ErrorAction SilentlyContinue
        Clear-MenuJournal
    }

    It 'pregunta una vez a qué aparato llega el cable, y se acuerda' {
        # Left for later: it does not insist in the same visit.
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('', '0')
        $text | Should -BeLike '*Por cable, a 1 Gb/s.*El cable de tu PC, ¿a qué aparato llega?*1 Al router*2 A un repetidor o amplificador*6 No lo sé*'
        $MenuPrompts[0] | Should -Be 'Número, o Intro para dejarlo'
        # A number that is not there is said, and asked again.
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('9', '2', '0')
        $text | Should -BeLike '*No existe el número 9.*Tu PC va por cable a un repetidor.*'
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('0')
        $text | Should -BeLike '*Tu PC va por cable a un repetidor.*'
        $text | Should -Not -BeLike '*¿a qué aparato*'
        # And it can be changed, with what was said marked.
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('7', '1', '0')
        $text | Should -BeLike '*A un repetidor o amplificador (lo que dijiste)*Tu PC va por cable al router.*'
    }

    It 'las diez opciones, y las de medir dicen lo que hacen y no empiezan sin un sí' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Mock -ModuleName WinJuicer Show-JuicerConnection { [void]$script:MenuLog.Add('Prueba rápida'); 0 }
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('1', '0')
        $text | Should -BeLike '* 1 Prueba rápida * 2 Medir también con la línea ocupada * 3 Medir sin ocupar la línea * 4 Medir con una descarga mía * 5 Ping a otras ciudades * 6 Vigilar mientras juego * 7 Cambiar cómo estoy conectado * 8 Ajustes que puedes probar * 9 Abrir la página de tu router * 10 Olvidar esta red * 0 Volver*'
        @($MenuLog) | Should -Be @('Prueba rápida')
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', 'n', '0')
        $text | Should -BeLike '*Nunca más de 1 GB.*'
        $MenuPrompts[1] | Should -Be '¿Empezar? (S/N)'
        $MenuLog.Count | Should -Be 0
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', 's', '0')
        $text | Should -BeLike '*Tu red va bien*Hasta tu router: 2 ms.*'
        @($MenuLog) | Should -Be @('carga True, mía False, medidos False, «», ciudad ', 'Espera')
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', '0') | Should -BeLike '*No ocupa la línea ni envía datos tuyos.*'
        $MenuLog[0] | Should -BeLike 'carga False, mía False,*'
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('4', 's', '0') | Should -BeLike '*empieces tú una descarga grande*Para dejarlo a medias, pulsa cualquier tecla.*'
        $MenuLog[0] | Should -BeLike 'carga False, mía True,*'
    }

    It 'de uso medido: avisa de que gasta tus datos, y con tu sí la ocupa' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $M.Backend.State.Metered = $true
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', 's', '0') | Should -BeLike '*uso medido: esto gasta de tus datos.*'
        $MenuLog[0] | Should -BeLike 'carga True, mía False, medidos True,*'
    }

    It 'por un móvil: avisa de que gasta sus datos, lo sepa Windows o lo hayas dicho tú' {
        [void](Set-JuicerHomeNetSetup -Setup 'Movil')
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', 's', '0') | Should -BeLike '*Sales a internet por un móvil: esto gasta de sus datos*'
        $MenuLog[0] | Should -BeLike 'carga True, mía False, medidos True,*'
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', 's', '0') | Should -Not -BeLike '*por un móvil*'
        $MenuLog[0] | Should -BeLike 'carga True, mía False, medidos False,*'
    }

    It 'al acabar de vigilar dice qué hacer, y a qué aparato te conectas si no lo ha dicho nadie' {
        $script:MenuWatch = @{
            Minutes = 10; Saved = $true; Summary = 'Dos parones.'; Moments = @(); Compare = $null; Setup = ''; Seen = @{ HomePauses = 2 }
            Advice = @((New-MenuAdvice 'Consejo uno'), (New-MenuAdvice 'Consejo dos'), (New-MenuAdvice 'Consejo tres' -Cost 1), (New-MenuAdvice 'Consejo cuatro' -Cost 2))
        }
        Mock -ModuleName WinJuicer Start-JuicerNetWatch { @{ Running = $true; Seconds = 1 } }
        Mock -ModuleName WinJuicer Stop-JuicerNetWatch { [void]$script:MenuLog.Add("«$Setup»"); $script:MenuWatch }
        $text = Invoke-MenuScreen 'Show-JuicerNetWatch' @('', '', '') @{ Setup = 'Mesh' }
        $text | Should -BeLike '*Dos parones.*Qué hacer, por orden*Di en la opción 7 a qué aparato te conectas: los consejos cambian.*1. Consejo uno*3. Consejo tres*'
        $text | Should -Not -BeLike '*Consejo cuatro*'
        $MenuLog[0] | Should -Be '«Mesh»'
        $MenuPrompts[2] | Should -Be 'V para ver el resto (1 más), Intro para seguir'
        Invoke-MenuScreen 'Show-JuicerNetWatch' @('', '', 'v') | Should -BeLike '*4. Consejo cuatro*'
        # Said already, and with three there is nothing more to ask.
        $MenuWatch.Setup = 'Router'
        $MenuWatch.Advice = @($MenuWatch.Advice | Select-Object -First 3)
        Invoke-MenuScreen 'Show-JuicerNetWatch' @('', '') | Should -Not -BeLike '*opción 7*'
        # Too few pauses to advise anything: no heading either.
        $MenuWatch.Advice = @()
        Invoke-MenuScreen 'Show-JuicerNetWatch' @('', '') | Should -Not -BeLike '*Qué hacer*'
    }

    It 'lo dicho sin poder guardarlo vale para medir' {
        $M.Backend.State.GatewayMacs.Clear()
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', '3', 's', '0') | Should -BeLike '*No se ha podido guardar para otro día: Windows no dice cuál es tu router*'
        $MenuLog[0] | Should -BeLike '*«Repetidor»*'
        # Whoever has just said it is not told to say it.
        $script:MenuNet = New-MenuNetResult @{ Setup = 'Repetidor'; Hint = @{ Setup = ''; Text = 'Puede que en medio haya algo que no es cable.' } }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', '3', 's', '0') | Should -Not -BeLike '*Dilo en la opción 7*'
        $script:MenuNet.Setup = ''
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('', '3', 's', '0') | Should -BeLike '*algo que no es cable. Dilo en la opción 7: los consejos cambian*'
    }

    It 'lo dicho del cable no vale para el wifi de la misma visita: se pregunta otra vez' {
        $M.Backend.State.GatewayMacs.Clear()
        # The cable is unplugged while this is open.
        Mock -ModuleName WinJuicer Show-JuicerConnection { Set-FakeNetwork $script:M @(New-FakeLink -Wireless); 0 }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('2', '1', '', '3', 's', '0') | Should -BeLike '*El cable de tu PC, ¿a qué aparato llega?*Por wifi.*¿A qué aparato te conectas?*'
        @($MenuLog) | Should -Be @('carga False, mía False, medidos False, «», ciudad ', 'Espera')
    }

    It 'los consejos: los tres primeros, el resto si se pide, y dónde se hace cada cosa' {
        $script:MenuNet = New-MenuNetResult @{
            Verdict = @{ Id = 'cola-casa'; Title = 'Se atasca en tu casa'; Severity = 'Medio'; Detail = 'Con la línea ocupada.'; Why = ''; Explain = ''; Second = @{ Title = 'Y también en calma'; Severity = 'Bajo'; Detail = 'Un poco.' } }
            Advice = @((New-MenuAdvice 'Consejo uno' -Fix 'red.eee'), (New-MenuAdvice 'Consejo dos' -Url 'router'), (New-MenuAdvice 'Consejo tres' -Cost 1), (New-MenuAdvice 'Consejo cuatro' -Cost 2))
        }
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', '', '0')
        $text | Should -BeLike '*Se atasca en tu casa*Además: Y también en calma*Qué hacer, por orden*1. Consejo uno*es la opción 8*2. Consejo dos*opción 9*3. Consejo tres (un cable)*'
        $text | Should -Not -BeLike '*Consejo cuatro*'
        $MenuPrompts[2] | Should -Be 'V para ver el resto (1 más), Intro para seguir'
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', 'v', '0') | Should -BeLike '*4. Consejo cuatro (hay que comprar algo)*'
    }

    It 'si no se puede medir lo dice, y si se para a medias también' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $script:MenuNet = New-MenuNetResult @{ Verdict = $null }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('4', 's', '0') | Should -BeLike '*Lo has parado a medias: no se ha guardado nada.*'
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet { throw 'Tienes un juego abierto: ciérralo y mide después.' }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', '0') | Should -BeLike '*No se ha podido medir: Tienes un juego abierto*'
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { throw 'roto' }
        Invoke-MenuScreen 'Show-JuicerHomeNet' | Should -BeLike '*No se ha podido mirar tu red: roto*'
    }

    It 'un ajuste que no ha servido se deshace sólo si dices que sí' {
        Mock -ModuleName WinJuicer Undo-JuicerEntry { [void]$script:MenuLog.Add("Deshace $Id"); New-MenuResult 'Algo' 'Deshecho' }
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $script:MenuNet = New-MenuNetResult @{ Compare = @{ Text = 'Sigue igual que antes.'; Undo = @{ Id = 'red.eee'; Text = 'No se nota mejora con el ajuste.' } } }
        # This one cuts the network when it is undone, and it is said before.
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', 'n', '0') | Should -BeLike '*Sigue igual que antes.*No se nota mejora con el ajuste.*Internet se va a cortar unos segundos.*'
        $MenuPrompts[2] | Should -Be '¿Lo deshago? (S/N)'
        $MenuLog | Should -Not -Contain 'Deshace red.eee'
        [void](Invoke-MenuScreen 'Show-JuicerHomeNet' @('3', 's', 's', '0'))
        $MenuLog | Should -Contain 'Deshace red.eee'
    }

    It 'las ciudades, y la más cercana sirve para la siguiente medida' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Mock -ModuleName WinJuicer Invoke-JuicerCityTest {
            @{ Rows = @(@{ Id = 'a'; City = 'París'; Ms = 27.0; Text = 'París · 27 ms' }, @{ Id = 'b'; City = 'Tokio'; Ms = $null; Text = 'Tokio · sin medir' }); Nearest = 27.0; Warning = 'Un aviso.'; Note = 'Una nota.'; Game = 'De tu juego.'; Cancelled = $false }
        }
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('5', 's', '5', 'n', '3', 's', '0')
        $text | Should -BeLike '*centros de datos de Amazon*Un aviso.*París · 27 ms*Tokio · sin medir*Una nota.*De tu juego.*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerCityTest -Times 1 -Exactly
        $MenuLog | Should -Contain 'carga False, mía False, medidos False, «», ciudad 27'
    }

    It 'vigilar: hasta que se pulsa una tecla, y luego cuenta cada parón' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        # Ten minutes of an answer every half second, with a pause of two seconds in both places.
        $near = New-Object 'double[]' 1200
        $far = New-Object 'double[]' 1200
        for ($i = 0; $i -lt 1200; $i++) { $near[$i] = 3; $far[$i] = 15 }
        for ($i = 300; $i -lt 304; $i++) { $near[$i] = 300; $far[$i] = 320 }
        $M.Backend.State.Watch = @{ Running = $false; Started = [datetime]'2026-03-12T22:00:00'; IntervalMs = 500; ElapsedMs = 600000; Addresses = @('192.168.1.1', '1.1.1.1'); Series = @{ '192.168.1.1' = $near; '1.1.1.1' = $far }; Bytes = @{ Ms = [long[]]@(); In = [long[]]@(); Out = [long[]]@() }; Scans = [long[]]@(); ScansHeard = $true }
        [void](Invoke-MenuScreen 'Show-JuicerHomeNet' @('6', '0', '0'))
        @($M.Backend.State.Calls | Where-Object { $_ -like 'watch*' }).Count | Should -Be 0
        # Without a keyboard to look at, Intro stops it.
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('6', '', '', '0')
        $text | Should -BeLike '*En 10 minutos ha habido 1 parón*22:02*'
        $MenuPrompts[2] | Should -Be 'Vigilando. Pulsa Intro para pararla'
        $M.Backend.State.WatchOn | Should -BeFalse
        # With one, any key: the first look only empties what was typed before.
        Mock -ModuleName WinJuicer Test-JuicerKeyboard { $true }
        $script:MenuLooks = 0
        Mock -ModuleName WinJuicer Test-JuicerKeyPressed { $script:MenuLooks++; $script:MenuLooks -ge 4 }
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('6', '', '0')
        $text | Should -BeLike '*Vigilando: 10:00. Pulsa cualquier tecla para pararla.*En 10 minutos ha habido 1 parón*'
        $script:MenuLooks | Should -Be 4
        $M.Backend.State.WatchOn | Should -BeFalse
        $text | Should -Not -BeLike '*No se ha guardado para comparar otro día.*'
        # What cannot be kept is said: it will not be there to compare.
        $script:MenuLooks = 0
        $M.Backend.State.GatewayMacs.Clear()
        Invoke-MenuScreen 'Show-JuicerNetWatch' @('') | Should -BeLike '*En 10 minutos ha habido 1 parón*No se ha guardado para comparar otro día.*'
        # With no way out to the internet it does not start, and says why.
        $M.Backend.State.Route = $null
        Invoke-MenuScreen 'Show-JuicerNetWatch' @('') | Should -BeLike '*no tiene por dónde salir a internet.*'
    }

    It 'los ajustes que puedes probar: sólo los de tu red, y el que corta internet lo pregunta' {
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('8', '0') | Should -BeLike '*8 Ajustes que puedes probar ahora mismo, ninguno para tu red*Ahora mismo no hay ninguno para tu red*'
        Add-MenuForcedNic $M
        Mock -ModuleName WinJuicer Invoke-JuicerNetTrial { [void]$script:MenuLog.Add("Prueba $Id"); @{ Kept = $true; Title = 'x'; Detail = 'Hecho: se queda.' } }
        $text = Invoke-MenuScreen 'Show-JuicerHomeNet' @('8', '1', 'n', '0')
        $text | Should -BeLike '*para tu red, ahora: 1*1. Devolver la tarjeta de red a la velocidad automática*Internet se va a cortar unos segundos. No lo hagas en mitad de una partida. Si la red no vuelve en 20 segundos, se deja como estaba.*'
        $MenuPrompts[2] | Should -Be '¿Seguir? (S/N)'
        $MenuLog.Count | Should -Be 0
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('8', '1', 's', '0') | Should -BeLike '*Hecho: se queda.*'
        @($MenuLog) | Should -Be @('Prueba reparar.tarjetared', 'Espera')
    }

    It 'los que se prueban midiendo dicen cuánto duran, y uno que ahora no se puede dice por qué' {
        Mock -ModuleName WinJuicer Invoke-JuicerNetTrial { [void]$script:MenuLog.Add("Prueba $Id, se puede parar $([bool]$ShouldStop)"); @{ Kept = $false; Title = 'x'; Detail = 'No se nota: se queda como estaba.' } }
        $offers = @(@{ Id = 'red.wifiahorro'; Title = 'El ahorro del wifi'; Why = 'Por esto.'; Trial = $true; Skip = '' }, @{ Id = 'red.eee'; Title = 'El ahorro del cable'; Why = 'Por lo otro.'; Trial = $false; Skip = 'Estás conectado a distancia.' })
        Invoke-MenuScreen 'Show-JuicerNetOffers' @('1', 's') @{ Offers = $offers } | Should -BeLike '*Dura unos dos minutos.*Para dejarlo a medias, pulsa cualquier tecla*No se nota: se queda como estaba.*'
        $MenuLog[0] | Should -Be 'Prueba red.wifiahorro, se puede parar True'
        [void](Invoke-MenuScreen 'Show-JuicerNetOffers' @('2') @{ Offers = $offers })
        @($MenuLog) | Should -Be @('Espera')
        Mock -ModuleName WinJuicer Invoke-JuicerNetTrial { throw 'La red ha cambiado a mitad.' }
        Invoke-MenuScreen 'Show-JuicerNetOffers' @('1', 's') @{ Offers = $offers } | Should -BeLike '*La red ha cambiado a mitad.*'
    }

    It 'la página del router y olvidar esta red dicen lo que ha pasado' {
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        Mock -ModuleName WinJuicer Open-JuicerRouterPage { $true }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('9', '0') | Should -BeLike '*La página de tu router se abre en tu navegador.*'
        Mock -ModuleName WinJuicer Open-JuicerRouterPage { $false }
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('9', '0') | Should -BeLike '*No se ha encontrado la página de tu router*'
        [void](Invoke-MenuScreen 'Show-JuicerHomeNet' @('10', 'n', '0'))
        (Get-JuicerHomeNetState).Setup | Should -Be 'Repetidor'
        Invoke-MenuScreen 'Show-JuicerHomeNet' @('10', 's', '0') | Should -BeLike '*Olvidada: de esta red ya no hay nada guardado.*'
        (Get-JuicerHomeNetState).Asked | Should -BeFalse
    }
}

Describe 'El corte de la red se pregunta antes' {
    BeforeEach {
        $script:M = New-FakeMachine
        Add-MenuForcedNic $M
        Clear-MenuJournal
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        $script:MenuNic = $M.Backend.State.Nics[0].Props['*SpeedDuplex']
    }
    AfterEach { Clear-MenuJournal }

    It 'en la ficha del ajuste, al aplicarlo y al deshacerlo' {
        $with = @{ Tweak = (Find-JuicerTweak 'reparar.tarjetared') }
        $text = Invoke-MenuScreen 'Show-JuicerTweakScreen' @('A', 'n', '') $with
        $text | Should -BeLike '*Internet se va a cortar unos segundos.*se deja como estaba.*'
        $MenuNic.Value | Should -Be '3'
        [void](Invoke-MenuScreen 'Show-JuicerTweakScreen' @('A', 's', 'D', 'n', '') $with)
        $MenuNic.Value | Should -Be '0'
        [void](Invoke-MenuScreen 'Show-JuicerTweakScreen' @('D', 's', '') $with)
        $MenuNic.Value | Should -Be '3'
    }

    It 'al deshacer por número: con un no se deshace lo demás' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared'))
        Mock -ModuleName WinJuicer Undo-JuicerEntry { [void]$script:MenuLog.Add($Id); New-MenuResult 'Algo' 'Deshecho' }
        [void](Invoke-MenuScreen 'Show-JuicerUndo' @('1,2', 'n', ''))
        $MenuLog | Should -Contain 'juegos.modo'
        $MenuLog | Should -Not -Contain 'reparar.tarjetared'
        [void](Invoke-MenuScreen 'Show-JuicerUndo' @('1,2', 's', ''))
        $MenuLog | Should -Contain 'reparar.tarjetared'
        # All at once: said with the list, and one question for everything.
        Invoke-MenuScreen 'Show-JuicerUndo' @('T', 'n', '') | Should -BeLike '*Internet se va a cortar unos segundos. No lo hagas en mitad de una partida.*'
        $MenuPrompts.Count | Should -Be 3
    }

    It 'al aplicar varios: no se pregunta si no hay nada que cambiar' {
        $t = @((Find-JuicerTweak 'reparar.tarjetared'))
        $r = @(Get-MenuReturn 'Invoke-JuicerTweakSet' @('n') @{ Tweaks = $t; NoRestorePoint = $true })
        $r[-1].Outcome | Should -Be 'NoAplica'
        $r[-1].Message | Should -BeLike 'Saltado:*'
        $MenuNic.Value | Should -Be '3'
        # Already as it should be: the network does not notice.
        $MenuNic.Value = '0'
        [void](Get-MenuReturn 'Invoke-JuicerTweakSet' @() @{ Tweaks = $t; NoRestorePoint = $true })
        $MenuPrompts.Count | Should -Be 0
    }
}

Describe 'Protección contra contenido adulto en la consola' {
    BeforeEach {
        $script:M = New-FakeMachine
        Reset-MenuState
        Set-MenuMocks
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        Mock -ModuleName WinJuicer Get-JuicerShieldLevel { 2 }
        Mock -ModuleName WinJuicer Write-JuicerShieldState { return }
        Mock -ModuleName WinJuicer Invoke-JuicerShieldCli { 0 }
    }

    It 'más webs, comprobar y ayuda: cada número hace lo suyo, y lo abierto sale después de comprobar' {
        Mock -ModuleName WinJuicer Write-JuicerShieldCheck { [void]$script:MenuLog.Add('Comprueba') }
        Mock -ModuleName WinJuicer Get-JuicerShieldGaps {
            @{ Ok = $null; Title = 'Tienes instalado UnaVpn'; Detail = 'Una VPN puede saltarse el filtro.'; Key = 'Abierto'; Tweak = '' }
            @{ Ok = $null; Title = 'Tienes activado Hyper-V'; Detail = 'Desactívalo.'; Key = 'Abierto'; Tweak = 'comp.hyperv' }
        }
        $text = Invoke-MenuScreen 'Show-JuicerShield' @('2', '3', '')
        $text | Should -BeLike '*2? Bloquear más webs para siempre: X, Reddit, Discord*3? Comprobar que funciona*4? Necesito ayuda ahora*0? Volver*'
        $text | Should -BeLike '*Lo que hemos encontrado abierto en este PC*· Tienes instalado UnaVpn. Una VPN puede saltarse el filtro.*Hyper-V.*Está en «Ajustes uno a uno»: comp.hyperv.*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerShieldCli -Times 1 -Exactly -ParameterFilter { $What -eq 'Bloquear' }
        @($MenuLog) | Should -Be @('Espera', 'Comprueba', 'Espera')
        # With nothing open there is no list, and no praise either.
        Mock -ModuleName WinJuicer Get-JuicerShieldGaps { return }
        Invoke-MenuScreen 'Show-JuicerShield' @('3', '') | Should -Not -BeLike '*encontrado abierto*'
    }

    It 'la ayuda se lee entera, sin apuntar en ningún sitio que se ha leído' {
        Mock -ModuleName WinJuicer Write-JuicerLog { throw 'no se apunta' }
        $text = Invoke-MenuScreen 'Show-JuicerShield' @('4', '')
        $text | Should -BeLike '*Ahora mismo*próximos 10 minutos*Con quién hablar*024*Línea 024: https://www.sanidad.gob.es/linea024/home.htm*Que alguien de confianza guarde la contraseña*El móvil y los demás aparatos*'
    }

    It 'los sitios bloqueados con una versión anterior: se ofrece cerrarlos enteros, y hay que escribirlo' {
        Mock -ModuleName WinJuicer Add-JuicerShieldWholeSites { $Sites }
        Invoke-MenuScreen 'Show-JuicerShield' @('5', '') | Should -BeLike '*Opción no válida: 5*'
        Mock -ModuleName WinJuicer Get-JuicerShieldNarrowSites { 'ejemplo.com' }
        $text = Invoke-MenuScreen 'Show-JuicerShield' @('5', 'bloquear', '')
        $text | Should -BeLike '*5? Bloquear también el resto de direcciones de estos sitios*Son: ejemplo.com.*terminan en .ejemplo.com*No se ha bloqueado nada más.*'
        Should -Invoke -ModuleName WinJuicer Add-JuicerShieldWholeSites -Times 0 -Exactly
        Invoke-MenuScreen 'Show-JuicerShield' @('5', 'BLOQUEAR', '') | Should -BeLike '*Ahora enteras en los navegadores: ejemplo.com.*'
        Should -Invoke -ModuleName WinJuicer Add-JuicerShieldWholeSites -Times 1 -Exactly
    }

    It 'el acceso directo de la ayuda se pone desde aquí, y dice cómo ha ido' {
        Mock -ModuleName WinJuicer New-JuicerShieldHelpShortcut { @{ Ok = $true; Path = 'x'; Text = 'Ya está en tu escritorio.' } }
        Invoke-MenuScreen 'Show-JuicerShield' @('6', '') | Should -BeLike '*6? Poner un acceso directo de la ayuda en el escritorio*Ya está en tu escritorio.*'
        @($MenuLog) | Should -Be @('Espera')
    }

    It 'lo que vino con la estricta se dice, para que nadie se lo encuentre sin saber por qué' {
        $said = @(Format-JuicerShieldBlocked @{ Presets = @('X'); Sites = @('ejemplo.com'); WithLevel = @('qwant.com', 'mojeek.com') })
        $said[-1] | Should -Be 'qwant.com y mojeek.com (vienen con la estricta)'
        $said | Should -Contain 'ejemplo.com'
        @(Format-JuicerShieldBlocked @{ Presets = @(); Sites = @('ejemplo.com'); WithLevel = @() }) | Should -Be @('ejemplo.com')
    }

    It 'en la estricta, «1» no es una opción y se dice' {
        Invoke-MenuScreen 'Show-JuicerShield' @('1', '') | Should -BeLike '*Opción no válida: 1*'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerShieldCli -Times 0 -Exactly
    }

    It 'la comprobación acaba con el mismo veredicto que la ventana' {
        $script:MenuChecks = @(@{ Key = 'Dns'; Ok = $true; Title = 'DNS puesto'; Detail = '' }, @{ Key = 'Prueba'; Ok = $null; Title = 'Sin conexión'; Detail = '' })
        Mock -ModuleName WinJuicer Get-JuicerShieldCheck { $script:MenuChecks }
        $out = @(Write-JuicerShieldCheck 6>&1)
        Join-MenuText $out | Should -BeLike '*No se ha podido comprobar si la protección funciona. La protección sigue puesta.*'
        $out[-1].Ok | Should -Be $null
        @($out[-1].Checks).Count | Should -Be 2
        $script:MenuChecks[1].Ok = $true
        Join-MenuText @(Write-JuicerShieldCheck 6>&1) | Should -BeLike '*La protección funciona. Si aun así*'
        $script:MenuChecks[1].Ok = $false
        Join-MenuText @(Write-JuicerShieldCheck 6>&1) | Should -BeLike '*La protección tiene 1 problema. Corrige lo que sale mal*'
    }
}

Describe 'Texto de los menús' {
    BeforeAll {
        $script:MenuAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:MenuRoot 'src/Console.ps1'), [ref]$null, [ref]$null)
    }

    It 'toda pregunta de sí o no acaba en la pregunta' {
        # «¿Limpiar esto? No se puede deshacer (S/N)»: the S or N has to answer the last thing read.
        $calls = @($MenuAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Confirm-JuicerAction' }, $true))
        $calls.Count | Should -BeGreaterThan 15
        $bad = @(foreach ($c in $calls) {
                $text = $c.CommandElements[1]
                if ($text -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -and $text -isnot [System.Management.Automation.Language.ExpandableStringExpressionAst]) { continue }
                if (-not $text.Value.TrimEnd().EndsWith('?')) { $text.Value }
            })
        $bad | Should -BeNullOrEmpty
    }
}
