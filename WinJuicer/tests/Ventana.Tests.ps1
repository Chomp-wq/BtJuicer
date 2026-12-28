# How the window works, not how it looks: the queue of tasks, closing, cancelling, what it
# reads again and what it keeps. The rules are pure functions and are tested without a window;
# the rest builds the real one, without showing it, with tasks made for the test.

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Wj = Get-Module WinJuicer
    $script:Root = Split-Path -Parent $PSScriptRoot

    # One thing waiting for its turn. What it does is said by Work and Arguments; Name is only for the test.
    function New-Turn {
        param([string]$Name, [string]$Work = 'Run', [hashtable]$Arguments = @{ Ids = @('x') }, [string]$Key = '', [switch]$First, [switch]$Quiet)
        @{ Status = $Name; Work = $Work; Arguments = $Arguments; Done = $null; Failed = $null; Quiet = [bool]$Quiet; First = [bool]$First; Key = $Key }
    }

    # A control of a game's page, and a reading of what is on screen.
    function New-Click {
        param([string]$Name, [string]$About = '', [string]$Game = 'steam:1', [string]$Action = 'PacerOn', $Value)
        New-Turn $Name 'GameAction' @{ Game = @{ Id = $Game; Exe = 'C:\J\uno.exe'; ExeName = 'uno.exe' }; Action = $Action; Value = $Value } $(if ($About) { "game|$Game|$About" } else { '' }) -First
    }

    # The queue after asking for those things in that order.
    function New-Queue {
        param([object[]]$Items = @())
        $q = New-Object System.Collections.ArrayList
        foreach ($i in $Items) { Add-JuicerGuiQueueItem $q $i }
        , $q
    }

    function Get-Order {
        param($Queue)
        (@($Queue | ForEach-Object { $_.Status }) -join ' ')
    }

    # What the functions need of a window, without one.
    function Set-FakeGui {
        param([hashtable]$Over = @{})
        $timer = New-Object psobject
        $timer | Add-Member ScriptMethod Start { $null }
        $timer | Add-Member ScriptMethod Stop { $null }
        $gui = @{
            C = @{ Status = @{ Text = 'Listo.'; ToolTip = $null }; Busy = @{ Visibility = 'Collapsed' }; CancelTask = @{ Visibility = 'Collapsed' }; CompPanel = @{ IsEnabled = $true }; StartupPanel = @{ IsEnabled = $true } }
            Queue = (New-Object System.Collections.ArrayList); Task = $null; Timer = $timer; Off = @{}; Busy = $false
            Sync = [hashtable]::Synchronized(@{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false; Wrote = $false; Loaded = $null; Ended = $null; CopyDone = $false; ShieldDone = $false })
            Closing = $false; UpdateOnClose = $null; Opened = $false; Spare = $null; NoSpare = $true; Used = (New-Object System.Collections.ArrayList); Pending = @()
            Games = @(); Covers = @{}; CoverTried = @{}; CoversOfflineUntil = $null; Tiles = @{}
        }
        foreach ($k in $Over.Keys) { $gui[$k] = $Over[$k] }
        & $Wj { param($g) $script:Gui = $g } $gui
        $gui
    }

    # Something running: Handle is all that is looked at until it ends.
    function New-Running {
        param([string]$Work, [hashtable]$Arguments = @{}, [bool]$Ended = $false)
        @{ Work = $Work; Arguments = $Arguments; Handle = @{ IsCompleted = $Ended }; Cancelled = $false; Status = "$Work…"; Quiet = $false; Plain = $false; Key = '' }
    }

    # Runs that in a window that is built but not shown, in a session of its own: WPF wants a
    # single-threaded one, whatever the test host uses. Returns the last thing it gives back.
    # Wait-Gui does what the window's timer would.
    function Invoke-InWindow {
        param([Parameter(Mandatory)][scriptblock]$Body)
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $tools = {
            function Wait-Gui {
                param([int]$Seconds = 120, [scriptblock]$Until)
                $limit = (Get-Date).AddSeconds($Seconds)
                while ((Get-Date) -lt $limit) {
                    Complete-JuicerGuiTask
                    if ($Until) { if (& $Until) { break } } elseif (-not $script:Gui.Task -and $script:Gui.Queue.Count -eq 0) { break }
                    Start-Sleep -Milliseconds 50
                }
            }
            function Invoke-GuiButton {
                param([string]$Name)
                $handler = $script:Gui.Handlers[$Name]
                & $handler
            }
            $null = Show-JuicerGui -NoShow
            $c = $script:Gui.C
        }
        $psm = (Join-Path $Root 'WinJuicer.psm1') -replace "'", "''"
        [void]$ps.AddScript("Import-Module '$psm' -Force`n& (Get-Module WinJuicer) {`n$tools`n$Body`n}")
        try {
            $out = @($ps.Invoke())
            foreach ($e in $ps.Streams.Error) { Write-Host "    $e" }
            $ps.Streams.Error.Count | Should -Be 0
            $out[-1]
        } finally {
            $ps.Dispose()
            $rs.Dispose()
        }
    }
}

AfterAll { & (Get-Module WinJuicer) { $script:Gui = $null } }

Describe 'Ventana: en qué orden se hace lo que se pide' {
    It 'dos clics seguidos en la página de un juego se hacen en el orden en que se dieron' {
        $q = New-Queue @((New-Click 'ritmo' 'pacer'), (New-Click 'gpu' 'gpu'), (New-Click 'fps' 'fps'))
        Get-Order $q | Should -Be 'ritmo gpu fps'
    }

    It 'el mismo control tres veces es una vez: la última' {
        $q = New-Queue @((New-Click 'uno' 'pacer'), (New-Click 'dos' 'pacer'), (New-Click 'tres' 'pacer'))
        Get-Order $q | Should -Be 'tres'
    }

    It 'lo pedido después de «Quitar» no ocupa el sitio de lo de antes' {
        $q = New-Queue @((New-Click 'poner' 'pacer'), (New-Click 'quitar' '' -Action 'Quitar'), (New-Click 'poner-otra-vez' 'pacer'))
        Get-Order $q | Should -Be 'poner quitar poner-otra-vez'
    }

    It 'el mismo control de dos juegos son dos cosas' {
        $q = New-Queue @((New-Click 'a' 'pacer' 'steam:1'), (New-Click 'b' 'pacer' 'steam:2'))
        Get-Order $q | Should -Be 'a b'
    }

    It 'lo que se pide va antes que lo de fondo, que nadie espera' {
        $q = New-Queue @((New-Turn 'listo' 'Ready' @{ Changes = $true } -Quiet), (New-Turn 'revisar' 'Audit' @{} 'tarea|Audit' -Quiet), (New-Turn 'uno'), (New-Turn 'dos'))
        Get-Order $q | Should -Be 'uno dos listo revisar'
    }

    It 'lo que se está mirando va lo primero, pero un cambio no adelanta a otro pedido antes' {
        # A page is only read: it goes ahead of everything.
        Get-Order (New-Queue @((New-Turn 'aplicar'), (New-Turn 'pagina' 'GamePage' @{ Game = @{ Id = 'a' } } 'gamepage' -First -Quiet))) | Should -Be 'pagina aplicar'
        # A click on it changes something: «Deshacer todo», asked for first, goes first.
        Get-Order (New-Queue @((New-Turn 'deshacer' 'Run' @{ Undo = @('a') }), (New-Click 'ritmo' 'pacer'))) | Should -Be 'deshacer ritmo'
        # And the next change goes behind that click, even if it is not of the page.
        Get-Order (New-Queue @((New-Click 'ritmo' 'pacer'), (New-Turn 'listo' 'Ready' @{ Changes = $true } -Quiet), (New-Turn 'aplicar'))) | Should -Be 'ritmo aplicar listo'
    }

    It 'nada de lo pedido se pierde ni cambia de orden entre sí, se pida lo que se pida por medio' {
        # Changes with no key, among readings of every kind: always 1 2 3 4.
        $noise = @(
            { New-Turn 'x' 'Ready' @{ Changes = $true } -Quiet }, { New-Turn 'x' 'GamePage' @{ Game = @{ Id = 'a' } } 'gamepage' -First -Quiet }
            { New-Turn 'x' 'Debloat' @{} 'tarea|Debloat' -First -Quiet }, { New-Turn 'x' 'Audit' @{} 'tarea|Audit' }
        )
        foreach ($n in $noise) {
            foreach ($firsts in @(), @(2), @(1, 3), @(4), @(1, 2, 3, 4)) {
                $items = foreach ($i in 1..4) { & $n; New-Turn "$i" -First:($firsts -contains $i) }
                $q = New-Queue $items
                (@($q | Where-Object { $_.Work -eq 'Run' } | ForEach-Object { $_.Status }) -join '') | Should -Be '1234' -Because "por delante: $($firsts -join ','); por medio: $n"
            }
        }
    }

    It 'una lectura repetida se hace una vez, y con la prisa de quien la espera' {
        # In the background first, then somebody opens the tab: it goes ahead.
        $q = New-Queue @((New-Turn 'estado' 'Snapshot' @{} 'estado' -Quiet), (New-Turn 'listo' 'Ready' @{ Changes = $true } -Quiet), (New-Turn 'estado' 'Snapshot' @{} 'estado' -First -Quiet))
        Get-Order $q | Should -Be 'estado listo'
        # The other way round it keeps its place in front.
        $q = New-Queue @((New-Turn 'listo' 'Ready' @{ Changes = $true } -Quiet), (New-Turn 'estado' 'Snapshot' @{} 'estado' -First -Quiet), (New-Turn 'estado' 'Snapshot' @{} 'estado' -Quiet))
        Get-Order $q | Should -Be 'estado listo'
    }

    It 'lo que Win Juicer hace por su cuenta no pasa por pedido' {
        $own = New-Turn 'pendiente' 'PacerPending' @{} -Quiet
        Test-JuicerGuiAskedChange $own | Should -BeFalse
        Test-JuicerGuiAskedChange (New-Turn 'aplicar') | Should -BeTrue
        Test-JuicerGuiAskedChange (New-Turn 'simular' 'Run' @{ Simulate = $true }) | Should -BeFalse
        Get-Order (New-Queue @($own, (New-Turn 'aplicar'))) | Should -Be 'aplicar pendiente'
    }

    It 'un doble clic en «Optimizar» es uno, también si el primero ya está en marcha' {
        $empty = New-Queue
        $running = New-Click 'x' '' -Action 'Optimizar'
        Test-JuicerGuiRepeated $empty 'steam:1' 'Optimizar' $null -Running $running | Should -BeTrue
        Test-JuicerGuiRepeated $empty 'steam:2' 'Optimizar' $null -Running $running | Should -BeFalse
        Test-JuicerGuiRepeated $empty 'steam:1' 'Fps' 120 -Running (New-Click 'x' '' -Action 'Fps' -Value 144) | Should -BeFalse
        # With «Quitar» waiting behind it, optimizing again is another thing.
        Test-JuicerGuiRepeated (New-Queue @((New-Click 'y' '' -Action 'Quitar'))) 'steam:1' 'Optimizar' $null -Running $running | Should -BeFalse
        Test-JuicerGuiRepeated (New-Queue @((New-Turn 'todos' 'GameSetup' @{ What = 'Quitar' }))) 'steam:1' 'Optimizar' $null -Running $running | Should -BeFalse
        Test-JuicerGuiRepeated $empty 'steam:1' 'Optimizar' $null | Should -BeFalse
    }

    It 'la barra de abajo dice lo que espera, sin contar lo de fondo' {
        Format-JuicerGuiWaiting (New-Queue @((New-Turn 'x' 'Ready' @{ Changes = $true } -Quiet))) | Should -Be ''
        Format-JuicerGuiWaiting (New-Queue @((New-Turn 'Cambiando el DNS…'))) | Should -Be '  ·  En espera: Cambiando el DNS'
        Format-JuicerGuiWaiting (New-Queue @((New-Turn 'a'), (New-Turn 'b'))) | Should -Be '  ·  En espera: 2 cosas'
    }

    It 'con otro .exe elegido, lo que esperaba para ese juego va al nuevo' {
        $q = New-Queue @((New-Click 'ritmo' 'pacer'), (New-Click 'otro' 'pacer' 'steam:2'), (New-Turn 'todos' 'GameSetup' @{ Games = @(@{ Id = 'steam:1'; Exe = 'C:\J\uno.exe'; ExeName = 'uno.exe' }) }), (New-Turn 'aplicar'))
        Update-JuicerGuiQueuedGame $q @{ Id = 'steam:1'; Exe = 'C:\J\bueno.exe'; ExeName = 'bueno.exe' }
        $q[0].Arguments.Game.ExeName | Should -Be 'bueno.exe'
        $q[0].Arguments.Game.Exe | Should -Be 'C:\J\bueno.exe'
        $q[1].Arguments.Game.ExeName | Should -Be 'uno.exe'
        $q[2].Arguments.Games[0].ExeName | Should -Be 'bueno.exe'
    }
}

Describe 'Ventana: pedir algo con otra cosa en marcha' {
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'la misma lectura no se pide dos veces mientras se está haciendo' {
        $gui = Set-FakeGui @{ Task = @{ Work = 'Debloat'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Debloat'; Cancelled = $false } }
        Start-JuicerGuiTask 'Leyendo las apps instaladas…' 'Debloat' @{} $null -First -Quiet
        $gui.Queue.Count | Should -Be 0
        # Cancelled, it will not give its result: this one is needed.
        $gui.Task.Cancelled = $true
        Start-JuicerGuiTask 'Leyendo las apps instaladas…' 'Debloat' @{} $null -First -Quiet
        $gui.Queue.Count | Should -Be 1
        # And the same button twice, waiting, is once.
        Start-JuicerGuiTask 'Leyendo las apps instaladas…' 'Debloat' @{} $null -First -Quiet
        $gui.Queue.Count | Should -Be 1
    }

    It 'un cambio igual que el que está en marcha espera su turno, no se descarta' {
        $gui = Set-FakeGui @{ Task = @{ Work = 'Restore'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Restore'; Cancelled = $false } }
        Start-JuicerGuiTask 'Creando punto de restauración…' 'Restore' @{} $null
        $gui.Queue.Count | Should -Be 1
    }

    It 'lo que se pide lo dice al momento; lo de fondo no toca la barra' {
        $gui = Set-FakeGui @{ Task = (New-Running 'Audit') }
        Start-JuicerGuiTask 'Buscando versiones nuevas…' 'Update' @{} $null -Quiet
        $gui.C.Status.Text | Should -Be 'Listo.'
        Start-JuicerGuiTask 'Cambiando el DNS…' 'Run' @{ Dns = 'x' } $null -Key 'dns'
        $gui.C.Status.Text | Should -BeLike 'Cambiando el DNS…*espera*'
        Get-Order $gui.Queue | Should -Be 'Cambiando el DNS… Buscando versiones nuevas…'
    }

    It 'lo que una tarea empieza al acabar va detrás de lo que ya esperaba' {
        # Nothing runs at that moment, but somebody was waiting first.
        $gui = Set-FakeGui
        [void]$gui.Queue.Add((New-Turn 'aplicar'))
        Start-JuicerGuiTask 'Leyendo…' 'Run' @{ Undo = @('a') } $null
        $gui.Task | Should -BeNullOrEmpty
        Get-Order $gui.Queue | Should -Be 'aplicar Leyendo…'
    }
}

Describe 'Ventana: varias preferencias seguidas' {
    It 'las que esperan son una sola tarea, y de cada una cuenta el último clic' {
        $q = New-Queue @((New-Turn 'pref' 'Run' @{ Toggles = @(@{ Id = 'a'; On = $true }) } 'preferencias'))
        Add-JuicerGuiToggle $q 'b' $true | Should -BeTrue
        Add-JuicerGuiToggle $q 'a' $false | Should -BeTrue
        $q.Count | Should -Be 1
        @($q[0].Arguments.Toggles | ForEach-Object { "$($_.Id)=$($_.On)" }) | Should -Be @('b=True', 'a=False')
        $on = Get-JuicerGuiQueuedToggles $q
        $on['a'] | Should -BeFalse
        $on['b'] | Should -BeTrue
        $on.ContainsKey('c') | Should -BeFalse
    }

    It 'sin ninguna esperando, o con otro cambio pedido detrás, no se añaden' {
        Add-JuicerGuiToggle (New-Queue) 'a' $true | Should -BeFalse
        $q = New-Queue @((New-Turn 'pref' 'Run' @{ Toggles = @(@{ Id = 'a'; On = $true }) } 'preferencias'), (New-Turn 'deshacer' 'Run' @{ Undo = @('a') }))
        Add-JuicerGuiToggle $q 'b' $true | Should -BeFalse
        @($q[0].Arguments.Toggles).Count | Should -Be 1
        # A reading behind them is not in the way.
        $q = New-Queue @((New-Turn 'pref' 'Run' @{ Toggles = @(@{ Id = 'a'; On = $true }) } 'preferencias'), (New-Turn 'listo' 'Ready' @{ Changes = $true } -Quiet))
        Add-JuicerGuiToggle $q 'b' $true | Should -BeTrue
    }
}

Describe 'Ventana: qué cambia algo y qué se puede cancelar' {
    It 'cada tarea está en la lista de las que cambian algo, o de las que no' {
        $names = & $Wj { @{ Work = @($script:GuiWork.Keys); Writes = @($script:GuiWorkWrites.Keys) } }
        @($names.Work | Where-Object { $names.Writes -notcontains $_ }) | Should -BeNullOrEmpty
        @($names.Writes | Where-Object { $names.Work -notcontains $_ }) | Should -BeNullOrEmpty
    }

    It '<Work>, <Case>: <Changes>' -ForEach @(
        @{ Case = 'aplicando'; Work = 'Run'; Arguments = @{ Ids = @('a') }; Changes = $true }
        @{ Case = 'simulando'; Work = 'Run'; Arguments = @{ Ids = @('a'); Simulate = $true }; Changes = $false }
        @{ Case = 'leyendo la lista'; Work = 'Startup'; Arguments = @{}; Changes = $false }
        @{ Case = 'quitando uno'; Work = 'Startup'; Arguments = @{ Item = @{ Id = 'a' }; Enable = $false }; Changes = $true }
        @{ Case = 'quitando varios'; Work = 'Startup'; Arguments = @{ Disable = @(@{ Id = 'a' }) }; Changes = $true }
        @{ Case = 'leyendo'; Work = 'FineTune'; Arguments = @{ Hw = @{ Cpu = @{} } }; Changes = $false }
        @{ Case = 'apuntando'; Work = 'FineTune'; Arguments = @{ Save = $true }; Changes = $true }
        @{ Case = 'olvidando'; Work = 'FineTune'; Arguments = @{ Forget = $true }; Changes = $true }
        @{ Case = 'midiendo'; Work = 'GameCalibrate'; Arguments = @{ Game = @{} }; Changes = $false }
        @{ Case = 'verificando'; Work = 'GameVerify'; Arguments = @{ Game = @{} }; Changes = $true }
        @{ Case = 'activando'; Work = 'Shield'; Arguments = @{ Level = 2 }; Changes = $true }
        @{ Case = 'optimizando'; Work = 'GameSetup'; Arguments = @{ What = 'Recomendado' }; Changes = $true }
        @{ Case = 'sólo buscando'; Work = 'GameSetup'; Arguments = @{ What = 'Refresh' }; Changes = $false }
        @{ Case = 'por si acaso'; Work = 'NoEstaEnLaLista'; Arguments = @{}; Changes = $true }
    ) {
        Test-JuicerGuiMutating $Work $Arguments | Should -Be $Changes
    }

    It 'sólo se cancela lo que únicamente lee, y nada de la protección' {
        $x = & $Wj { @{ Cancel = @($script:CancellableWork); Measure = @($script:MeasureWork); Writes = $script:GuiWorkWrites; Work = $script:GuiWork } }
        foreach ($w in $x.Cancel) {
            $x.Work.ContainsKey($w) | Should -BeTrue -Because $w
            $x.Writes[$w] | Should -Be $false -Because $w
            $x.Work[$w].ToString() | Should -Not -Match 'Shield' -Because $w
        }
        foreach ($w in 'Run', 'Restore', 'Shield', 'ShieldCheck', 'Extras', 'CopyUpdate', 'GameSetup', 'TasksOff', 'Limiter') { $x.Cancel | Should -Not -Contain $w }
        @($x.Measure | Where-Object { $x.Cancel -notcontains $_ }) | Should -BeNullOrEmpty
    }

    It 'antes de cambiar algo por su cuenta, espera si la ventana se está cerrando' {
        $script:Sync = @{ Mutating = $false; Closing = $true; Cancel = $false }
        $script:Seen = @()
        # While it waits it is not changing anything; the person says «No» to closing, and it goes on.
        Mock -ModuleName WinJuicer Start-Sleep { $script:Seen += $script:Sync.Mutating; if ($script:Seen.Count -ge 2) { $script:Sync.Closing = $false } }
        Enter-JuicerGuiChange $Sync
        $Sync.Mutating | Should -BeTrue
        $Seen | Should -Be @($false, $false)
    }
}

Describe 'Ventana: cerrar' {
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'decide según lo que hay en ese momento: <Name>' -ForEach @(
        @{ Name = 'nada en marcha'; With = @{ Work = ''; Running = $false; Mutating = $false; Waiting = 0 }; Action = 'Close'; Kind = '' }
        @{ Name = 'leyendo'; With = @{ Work = 'Audit'; Running = $true; Mutating = $false; Waiting = 0 }; Action = 'Close'; Kind = '' }
        @{ Name = 'aplicando'; With = @{ Work = 'Run'; Running = $true; Mutating = $true; Waiting = 0 }; Action = 'Refuse'; Kind = 'Cambio' }
        @{ Name = 'aplicando, diga lo que diga'; With = @{ Work = 'Run'; Running = $true; Mutating = $true; Waiting = 2; Answered = @('Medida', 'Cola', 'Pendiente') }; Action = 'Refuse'; Kind = 'Cambio' }
        @{ Name = 'midiendo'; With = @{ Work = 'GameMeasure'; Running = $true; Mutating = $false; Waiting = 0 }; Action = 'Ask'; Kind = 'Medida' }
        @{ Name = 'calibrando'; With = @{ Work = 'GameCalibrate'; Running = $true; Mutating = $false; Waiting = 0 }; Action = 'Ask'; Kind = 'Medida' }
        @{ Name = 'calibrando, poniendo el frame pacer'; With = @{ Work = 'GameCalibrate'; Running = $true; Mutating = $true; Waiting = 0 }; Action = 'Refuse'; Kind = 'Cambio' }
        @{ Name = 'midiendo, ya contestado, con cambios en espera'; With = @{ Work = 'Frames'; Running = $true; Mutating = $false; Waiting = 1; Answered = @('Medida') }; Action = 'Ask'; Kind = 'Cola' }
        @{ Name = 'juego con un cambio pendiente'; With = @{ Work = ''; Running = $false; Mutating = $false; Waiting = 0; Pending = @('cs2.exe') }; Action = 'Notice'; Kind = 'Pendiente' }
        @{ Name = 'todo contestado'; With = @{ Work = 'Frames'; Running = $true; Mutating = $false; Waiting = 1; Pending = @('cs2.exe'); Answered = @('Medida', 'Cola', 'Pendiente') }; Action = 'Close'; Kind = '' }
    ) {
        $d = Get-JuicerGuiCloseDecision @With
        $d.Action | Should -Be $Action
        $d.Kind | Should -Be $Kind
        if ($Action -ne 'Close') { $d.Text | Should -Not -BeNullOrEmpty }
    }

    It 'lo que espera y no cambia nada no hace preguntar' {
        $gui = Set-FakeGui
        [void]$gui.Queue.Add((New-Turn 'revisar' 'Audit' @{} -Quiet))
        [void]$gui.Queue.Add((New-Turn 'pendiente' 'PacerPending' @{} -Quiet))
        (Get-JuicerGuiCloseState).Action | Should -Be 'Close'
        [void]$gui.Queue.Add((New-Turn 'aplicar'))
        (Get-JuicerGuiCloseState).Text | Should -BeLike 'Hay 1 cambio esperando*'
    }

    It 'si mientras pregunta empieza un cambio, no se cierra' {
        $script:Fake = Set-FakeGui @{ Task = (New-Running 'GameMeasure'); UpdateOnClose = @{ Latest = 'b' } }
        [void]$Fake.Queue.Add((New-Turn 'aplicar'))
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'nada empieza mientras hay algo en marcha' }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        # The measurement ends while the question is on screen, and a change is running by the time it is answered.
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:Fake.Task = New-Running 'Run' @{ Ids = @('a') }; $true }
        $closes = Test-JuicerGuiMayClose
        $closes | Should -BeFalse
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Text -like '*está aplicando cambios*' }
        $Fake.Closing | Should -BeFalse
        $Fake.Sync.Closing | Should -BeFalse
        $Fake.UpdateOnClose | Should -BeNullOrEmpty -Because 'un cierre posterior no debe abrir la actualización por sorpresa'
        $Fake.Queue.Count | Should -Be 1
    }

    It 'mientras pregunta no empieza nada de lo que espera; si se queda abierta, sigue' {
        $script:Fake = Set-FakeGui
        [void]$Fake.Queue.Add((New-Turn 'aplicar'))
        $script:During = $null
        $script:Started = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Started += $Status }
        Mock -ModuleName WinJuicer Confirm-JuicerGui {
            # What the timer would do meanwhile.
            & (Get-Module WinJuicer) { Start-JuicerGuiNext }
            $script:During = $script:Fake.Queue.Count
            $false
        }
        $closes = Test-JuicerGuiMayClose
        $closes | Should -BeFalse
        $During | Should -Be 1
        $Started | Should -Be @('aplicar')
        $Fake.Queue.Count | Should -Be 0
    }

    It 'con «Sí» se cierra, y lo que esperaba no se aplica' {
        $script:Fake = Set-FakeGui
        [void]$Fake.Queue.Add((New-Turn 'aplicar'))
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'nada empieza al cerrar' }
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $true }
        $closes = Test-JuicerGuiMayClose
        $closes | Should -BeTrue
        $Fake.Closing | Should -BeTrue
        & $Wj { Start-JuicerGuiNext }
        $Fake.Queue.Count | Should -Be 1
    }

    It 'una tarea que acaba mientras se cierra no da paso a la siguiente' {
        $script:Fake = Set-FakeGui @{ Closing = $true }
        [void]$Fake.Queue.Add((New-Turn 'aplicar'))
        $ps = [powershell]::Create()
        [void]$ps.AddScript('@{ Hecho = $true }')
        $h = $ps.BeginInvoke()
        [void]$h.AsyncWaitHandle.WaitOne(20000)
        $Fake.Task = @{ PS = $ps; Runspace = $null; Handle = $h; Done = $null; Failed = $null; Work = 'Audit'; Arguments = @{}; Status = 'Revisando…'; Quiet = $true; Before = ''; Cancelled = $false; Began = [DateTime]::UtcNow }
        $script:Started = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Started += $Status }
        Complete-JuicerGuiTask
        $Fake.Task | Should -BeNullOrEmpty
        $Fake.Queue.Count | Should -Be 1
        $Started.Count | Should -Be 0
        $Fake.Closing = $false
        & $Wj { Start-JuicerGuiNext }
        $Started | Should -Be @('aplicar')
    }

    It 'si se cerró antes de poder revisar la protección, se revisa al cerrarse' {
        Mock -ModuleName WinJuicer Update-JuicerCopy { $null }
        Mock -ModuleName WinJuicer Repair-JuicerShield { $null }
        $gui = Set-FakeGui @{ Opened = $true }
        Complete-JuicerGuiClose
        Should -Invoke -ModuleName WinJuicer Update-JuicerCopy -Times 1 -Exactly
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 1 -Exactly
        # Done already: not twice. And never on screen: nothing to do.
        $gui.Sync.CopyDone = $true; $gui.Sync.ShieldDone = $true
        Complete-JuicerGuiClose
        [void](Set-FakeGui)
        Complete-JuicerGuiClose
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 1 -Exactly
    }

    It 'la actualización se abre cuando ya se ha cerrado, una vez' {
        Mock -ModuleName WinJuicer Start-JuicerUpdate { $null }
        $gui = Set-FakeGui @{ UpdateOnClose = @{ Latest = 'b' } }
        Complete-JuicerGuiClose
        Complete-JuicerGuiClose
        Should -Invoke -ModuleName WinJuicer Start-JuicerUpdate -Times 1 -Exactly
        $gui.UpdateOnClose | Should -BeNullOrEmpty
    }
}

Describe 'Ventana: lo que hace al abrirse' {
    BeforeEach { $script:M = New-FakeMachine }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'primero la copia protegida y la protección; internet, lo último' {
        $script:Order = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Order += $(if ($Quiet) { $Work } else { "$Work (no es de fondo)" }) }
        Mock -ModuleName WinJuicer Show-JuicerGuiHome { $null }
        [void](Set-FakeGui @{ AuditRunning = $false })
        Start-JuicerGuiBackground
        $Order | Should -Be @('CopyUpdate', 'Extras', 'Ready', 'Audit', 'Update')
        # The PC could not be read: the protection is put right all the same, and the window can be used.
        $script:Order = @()
        $gui = Set-FakeGui @{ Ready = $false }
        Resolve-JuicerGuiInitFailure
        $Order | Should -Be @('CopyUpdate', 'Extras', 'Update')
        $gui.Ready | Should -BeTrue
    }

    It 'la protección se revisa aunque falle lo demás, y sin preguntar a internet' {
        Mock -ModuleName WinJuicer Repair-JuicerShield { $null }
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo { @{ Active = $true } }
        Mock -ModuleName WinJuicer Repair-JuicerTaskWindows { throw 'sin tareas' }
        Mock -ModuleName WinJuicer Get-JuicerUserMismatch { throw 'sin usuario' }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { throw 'ocupado' }
        Mock -ModuleName WinJuicer Get-JuicerPacerPending { throw 'ocupado' }
        Mock -ModuleName WinJuicer Get-JuicerUpdateNotice { throw 'sin internet' }
        $sync = @{ Mutating = $false }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Extras } $sync @{}
        $r.Shield.Active | Should -BeTrue
        $sync.ShieldDone | Should -BeTrue
        $sync.Mutating | Should -BeFalse
        $null -eq $r.Pending | Should -BeTrue -Because 'no se sabe quién espera, que no es que no espere nadie'
        Should -Invoke -ModuleName WinJuicer Get-JuicerUpdateNotice -Times 0 -Exactly
        $u = & $Wj { param($Sync, $A) & $script:GuiWork.Update } $sync @{}
        $u.Update | Should -BeNullOrEmpty
    }

    It 'un diario que sólo está ocupado no se ofrece restaurar' {
        [void](Set-FakeGui)
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $true }
        Mock -ModuleName WinJuicer Restore-JuicerJournal { throw 'no hay nada que restaurar' }
        Mock -ModuleName WinJuicer Show-JuicerGuiUndo { $null }
        Mock -ModuleName WinJuicer Start-JuicerGuiSnapshotRefresh { $null }
        Resolve-JuicerGuiJournal @{ JournalError = 'puede que lo esté usando otro programa'; JournalKind = 'Ocupado'; JournalBackup = $true }
        Should -Invoke -ModuleName WinJuicer Confirm-JuicerGui -Times 0 -Exactly
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Text -like '*otro programa*' -and $Text -notlike '*dañado*' }
    }

    It 'la copia de Program Files la pone al día la ventana, no lo que hay antes de verla' {
        # In the console and the orders, before anything; with the window, behind it (CopyUpdate).
        $text = Get-Content -LiteralPath (Join-Path $Root 'src/Console.ps1') -Raw -Encoding UTF8
        $text | Should -Match '\(\$cli -or \$Consola\)[^\r\n]+Update-JuicerCopy'
        (& $Wj { $script:GuiWork.CopyUpdate.ToString() }) | Should -Match 'Update-JuicerCopy'
    }

    It 'sólo repasa sus archivos uno a uno si vienen marcados de internet' {
        $text = Get-Content -LiteralPath (Join-Path $Root 'WinJuicer.ps1') -Raw -Encoding UTF8
        $text | Should -Match "Stream = 'Zone\.Identifier'"
        @([regex]::Matches($text, '\| Unblock-File')).Count | Should -Be 1
        $text | Should -Match 'if \(\$marked\) \{ Get-ChildItem [^\r\n]+\| Unblock-File'
    }
}

Describe 'Ventana: lo que se lee otra vez y lo que se conserva' {
    BeforeEach {
        $script:M = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $script:Sync = @{ Status = ''; Mutating = $false }
    }
    # What is left waiting for a game must not reach the next tests.
    AfterEach { Remove-Item -LiteralPath (Get-JuicerPacerPath), (Get-JuicerJournalPath) -Force -ErrorAction SilentlyContinue }

    It 'una preferencia sólo hace leer esa, y el estado queda como si se leyera todo' {
        $before = Get-JuicerGuiSnapshot -SkipChanges
        $before.Changes = @{ 'pref.extensiones' = @('lo que cambia') }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync @{ Toggles = @(@{ Id = 'pref.extensiones'; On = $true }) }
        $r.Results[0].Outcome | Should -BeIn @('Aplicado', 'YaEstaba')
        $r.Only | Should -BeTrue
        $r.Snapshot.Partial | Should -BeTrue
        @($r.Snapshot.States.Keys) | Should -Be @('pref.extensiones')
        $merged = Merge-JuicerGuiSnapshot $before $r.Snapshot
        $full = Get-JuicerGuiSnapshot -SkipChanges
        $merged.States.Count | Should -Be $full.States.Count
        foreach ($id in $full.States.Keys) { $merged.States[$id].State | Should -Be $full.States[$id].State -Because $id }
        $merged.States['pref.extensiones'].State | Should -Be 'Aplicado'
        $merged.Changes['pref.extensiones'] | Should -Be @('lo que cambia') -Because 'los detalles no se han vuelto a calcular'
        $merged.ContainsKey('Partial') | Should -BeFalse
    }

    It 'los ajustes del plan de energía se leen juntos' {
        $cat = @(@{ Id = 'energia.a' }, @{ Id = 'energia.b' }, @{ Id = 'ui.c' }, @{ Id = 'ui.d' })
        Get-JuicerGuiNearIds @('energia.a') $cat | Should -Be @('energia.a', 'energia.b')
        Get-JuicerGuiNearIds @('ui.d') $cat | Should -Be @('ui.d')
    }

    It 'lo que Windows deshizo deja de estarlo sólo para lo que se acaba de tocar' {
        $old = @{ States = @{ a = @{ State = 'Pendiente' } }; Dns = @('x'); Changes = @{}; Drift = @(@{ Id = 'a!' }, @{ Id = 'b' }); SystemRestoreOff = $true }
        $m = Merge-JuicerGuiSnapshot $old @{ States = @{ a = @{ State = 'Aplicado' } }; Dns = @(); Changes = @{}; Drift = @(); Partial = $true; Ids = @('a') }
        @($m.Drift | ForEach-Object { $_.Id }) | Should -Be @('b')
        $m.Dns | Should -Be @('x')
        $m.SystemRestoreOff | Should -BeTrue
        $old.States.a.State | Should -Be 'Pendiente' -Because 'se funde en una copia'
    }

    It 'sin punto de restauración y con algo Extremo, no aplica nada hasta que se diga que sí' {
        Mock -ModuleName WinJuicer New-JuicerRestorePoint { @{ Ok = $false; Message = 'Está desactivado.' } }
        Mock -ModuleName WinJuicer Get-JuicerGuiSnapshot { @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweak { @{ Id = $Tweak.Id; Title = $Tweak.Title; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() } }
        $risky = (Get-JuicerCatalog | Where-Object { [int]$_.Level -eq 3 } | Select-Object -First 1).Id
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync @{ Ids = @($risky, 'ui.carpetas'); RestorePoint = $true; Hw = @{ Cpu = @{} } }
        $r.NeedsConfirm | Should -BeLike '*¿Seguir sin él?'
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweak -Times 0 -Exactly
        # What to start again if the answer is yes: the same, without the restore point.
        $r.Arguments.RestorePoint | Should -BeFalse
        $r.Arguments.Ids | Should -Be @($risky, 'ui.carpetas')
        $r.Arguments.ContainsKey('Hw') | Should -BeFalse
        $again = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync $r.Arguments
        @($again.Results).Count | Should -Be 2
        # Nothing Extremo: it goes on, and says that there was none.
        $plain = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync @{ Ids = @('ui.carpetas'); RestorePoint = $true }
        $plain.Rp.Ok | Should -BeFalse
        @($plain.Results).Count | Should -Be 1
    }

    It 'deshacer el ritmo de un juego abierto lo deja en espera, y la ventana se entera' {
        $M.Backend.State.FpsBackend = 'nvidia'
        Mock -ModuleName WinJuicer Get-JuicerGuiSnapshot { @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() } }
        [void](Invoke-JuicerTweak (New-JuicerFpsLimitTweak 'cs2.exe' 100))
        [void]$M.Backend.State.Running.Add('cs2.exe')
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync @{ Undo = @('fps:cs2.exe') }
        $r.Results[0].Outcome | Should -Be 'Pendiente'
        $r.Pending | Should -Be @('cs2.exe')
        $r.Undo | Should -BeTrue
        $M.Backend.State.FpsLimits['cs2.exe'] | Should -Be 100
        Format-JuicerGuiOnClose $r.Results $true | Should -Be '1 se deshará al cerrar el juego.'
        Format-JuicerGuiOnClose @(@{ Outcome = 'Pendiente' }, @{ Outcome = 'Pendiente' }, @{ Outcome = 'Aplicado' }) $true | Should -Be '2 se desharán al cerrar cada juego.'
        Format-JuicerGuiOnClose @(@{ Outcome = 'Aplicado' }) $true | Should -Be ''
    }

    It '«Listo para jugar» se revisa sólo si ha cambiado algo que mira' {
        Test-JuicerGuiReadyChanged @(@{ Id = 'pref.extensiones'; Outcome = 'Aplicado' }) | Should -BeFalse
        Test-JuicerGuiReadyChanged @(@{ Id = 'juegos.modo'; Outcome = 'YaEstaba' }) | Should -BeFalse
        Test-JuicerGuiReadyChanged @(@{ Id = 'juegos.modo'; Outcome = 'Aplicado' }) | Should -BeTrue
        Test-JuicerGuiReadyChanged @(@{ Id = 'fps:cs2.exe'; Outcome = 'Deshecho' }) | Should -BeTrue
    }

    It 'un problema que se acaba de arreglar ya no se ofrece arreglar' {
        $f = @(
            @{ Area = 'Juegos'; Severity = 'Medio'; Title = 'Modo juego desactivado'; Detail = 'x'; Fix = 'juegos.modo' }
            @{ Area = 'Juegos'; Severity = 'Bajo'; Title = 'HAGS desactivada'; Detail = 'x'; Fix = 'juegos.hags' }
            @{ Area = 'Juegos'; Severity = 'Alto'; Title = 'Otra cosa'; Detail = 'x'; Fix = 'energia.plan' }
            @{ Area = 'Equipo'; Severity = 'Alto'; Title = 'Sin arreglo aquí'; Detail = 'x'; Fix = '' }
        )
        $states = @{ 'juegos.modo' = @{ State = 'Aplicado' }; 'juegos.hags' = @{ State = 'Aplicado' }; 'energia.plan' = @{ State = 'Pendiente' } }
        $r = @(Update-JuicerFindingsForState $f $states @('juegos.hags'))
        $r.Count | Should -Be 4
        $r[0].Severity | Should -Be 'Ok'
        $r[0].Title | Should -Be 'Modo juego desactivado: hecho'
        $r[1].Title | Should -Be 'HAGS desactivada: hecho (falta reiniciar)'
        $r[2].Severity | Should -Be 'Alto'
        $r[3].Severity | Should -Be 'Alto'
        $f[0].Severity | Should -Be 'Medio' -Because 'se cambia una copia'
        # Again, with everything read again: it does not add another «hecho».
        @(Update-JuicerFindingsForState $r $states @())[0].Title | Should -Be 'Modo juego desactivado: hecho'
    }

    It 'la galería sólo se dibuja de nuevo si un juego se ve distinto' {
        $g = @{ Id = 'steam:1'; Name = 'Uno'; Launcher = 'Steam'; Exe = 'C:\x\uno.exe'; ExeName = 'uno.exe'; Fps = 171 }
        Test-JuicerTileChanged $g $g.Clone() | Should -BeFalse
        # What only the page shows does not count.
        $page = $g.Clone(); $page.Tech = @{ Engine = 'Unreal' }; $page.New = $false; $page.Safe = $false
        Test-JuicerTileChanged $g $page | Should -BeFalse
        foreach ($k in 'Fps', 'Safe', 'Waiting', 'New', 'Hidden', 'Gpu', 'Priority', 'Minimal') {
            $other = $g.Clone(); $other[$k] = $(if ($k -eq 'Fps') { 120 } else { $true })
            Test-JuicerTileChanged $g $other | Should -BeTrue -Because $k
        }
        Test-JuicerTileChanged $null $g | Should -BeTrue
    }
}

Describe 'Ventana: portadas sin internet' {
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'pregunta una vez, trae los iconos de una y no vuelve a insistir hasta que pasa el rato' {
        $games = @(1..25 | ForEach-Object { @{ Id = "steam:$_"; Name = "Juego $_"; Dir = ''; Exe = "C:\J\$_.exe"; Launcher = 'Steam' } })
        $script:Fake = Set-FakeGui @{ Games = $games }
        $script:Batches = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Batches += , $Arguments }
        Start-JuicerGuiCovers
        $Batches.Count | Should -Be 1
        $Batches[0].Games.Count | Should -Be 10
        $Batches[0].NoDownload | Should -BeFalse
        # No internet: the other 15 in one go, only with what is on this PC.
        Complete-JuicerGuiCovers @{ Covers = @{}; Offline = $true; NoDownload = $false; Unknown = @($Batches[0].Games | ForEach-Object { $_.Id }) }
        $Batches.Count | Should -Be 2
        $Batches[1].Games.Count | Should -Be 15
        $Batches[1].NoDownload | Should -BeTrue
        Complete-JuicerGuiCovers @{ Covers = @{}; Offline = $false; NoDownload = $true; Unknown = @($Batches[1].Games | ForEach-Object { $_.Id }) }
        Start-JuicerGuiCovers
        $Batches.Count | Should -Be 2 -Because 'todavía no toca'
        # The time has passed: they are looked for again.
        $Fake.CoversOfflineUntil = [datetime]::MinValue
        Start-JuicerGuiCovers
        $Batches.Count | Should -Be 3
        $Batches[2].NoDownload | Should -BeFalse
        $Batches[2].Games.Count | Should -Be 10
    }

    It 'con internet, por tandas, y sin repetir las que no tienen portada' {
        $games = @(1..12 | ForEach-Object { @{ Id = "steam:$_"; Name = "Juego $_"; Dir = ''; Exe = ''; Launcher = 'Steam' } })
        [void](Set-FakeGui @{ Games = $games })
        $script:Batches = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Batches += , $Arguments }
        Start-JuicerGuiCovers
        Complete-JuicerGuiCovers @{ Covers = @{}; Offline = $false; NoDownload = $false; Unknown = @() }
        Complete-JuicerGuiCovers @{ Covers = @{}; Offline = $false; NoDownload = $false; Unknown = @() }
        @($Batches | ForEach-Object { $_.Games.Count }) | Should -Be @(10, 2)
    }
}

Describe 'Ventana: lo que dice cuando algo no sale' {
    It 'dice lo que se estaba haciendo, no el nombre de la tarea' {
        $t = Format-JuicerGuiFailure 'Añadiendo exclusiones…' 'Run' @{ Games = @(1) } 'Acceso denegado'
        $t | Should -BeLike 'No se pudo terminar: Añadiendo exclusiones.*'
        $t | Should -BeLike '*«Deshacer»*'
        $t | Should -BeLike '*Acceso denegado*'
        $t | Should -BeLike '*registro.log*'
        $t | Should -Not -BeLike '*(Run)*'
        Format-JuicerGuiFailure 'Revisando el equipo…' 'Audit' @{} 'x' | Should -Not -BeLike '*«Deshacer»*'
    }

    It 'al cancelar una calibración no dice que no ha cambiado nada si puso el frame pacer' {
        Format-JuicerGuiCancelled 'GameCalibrate' $false | Should -Be 'Cancelado: no se ha guardado ninguna medida.'
        Format-JuicerGuiCancelled 'GameCalibrate' $true | Should -BeLike '*sí queda puesto*'
        Format-JuicerGuiCancelled 'Installed' $false | Should -Be 'Cancelado.'
    }

    It 'con frame-pacer.json ocupado, la sección lo dice y lo demás sigue' {
        Mock -ModuleName WinJuicer Read-JuicerGuiLimiter { throw 'No se pudo leer frame-pacer.json: puede que lo esté usando otro programa.' }
        $l = Get-JuicerGuiLimiter
        $l.Unread | Should -BeLike '*otro programa*'
        @($l.Limits).Count | Should -Be 0
    }
}

Describe 'Reiniciar el Explorador' {
    BeforeEach {
        # Two people signed in: 10 is this session's Explorer, 20 the other's.
        $script:Shells = @(@{ Id = 10; SessionId = 1 }, @{ Id = 20; SessionId = 2 })
        Mock -ModuleName WinJuicer Get-Process { [pscustomobject]@{ Id = 1; SessionId = 1 } } -ParameterFilter { $Id }
        Mock -ModuleName WinJuicer Get-Process { $script:Shells | ForEach-Object { [pscustomobject]$_ } } -ParameterFilter { $Name -contains 'explorer' }
    }

    It 'cierra sólo el de esta sesión y dice que ha vuelto' {
        Mock -ModuleName WinJuicer Stop-Process { $script:Shells = @(@{ Id = 11; SessionId = 1 }, @{ Id = 20; SessionId = 2 }) }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        Restart-JuicerExplorer | Should -BeTrue
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
        Should -Invoke -ModuleName WinJuicer Stop-Process -Times 1 -Exactly -ParameterFilter { (@($Id) -join ',') -eq '10' }
    }

    It 'si no vuelve lo dice, y explica cómo abrirlo' {
        Mock -ModuleName WinJuicer Stop-Process { $script:Shells = @(@{ Id = 20; SessionId = 2 }) }
        Restart-JuicerExplorer -TimeoutMs 300 | Should -BeFalse
        [void](New-FakeMachine)
        $help = Get-JuicerExplorerHelp
        $help | Should -BeLike '*explorer*'
        $help | Should -Not -BeLike '*AutoRestartShell*'
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'AutoRestartShell' 'DWord' 0
        Get-JuicerExplorerHelp | Should -BeLike '*AutoRestartShell*'
    }
}

Describe 'Medidas de los juegos: no se pierde lo que había' {
    BeforeEach {
        $script:History = Join-Path (Get-JuicerHome) 'juegos-fps.json'
        Remove-Item -LiteralPath $History, "$History.dañado" -Force -ErrorAction SilentlyContinue
        1..3 | ForEach-Object { Save-JuicerFrameResult @{ Application = 'a.exe'; AvgFps = [double]$_; Date = "2026-10-0${_}T10:00:00" } }
    }
    AfterEach { Remove-Item -LiteralPath $History, "$History.dañado" -Force -ErrorAction SilentlyContinue }

    It 'ocupado por otro programa: avisa y deja el archivo como estaba' -Skip:(-not $OnWindows) {
        $before = [IO.File]::ReadAllText($History)
        $busy = [IO.File]::Open($History, 'Open', 'ReadWrite', 'None')
        try {
            { Save-JuicerFrameResult @{ Application = 'a.exe'; AvgFps = 99.0 } } | Should -Throw
        } finally {
            $busy.Dispose()
        }
        [IO.File]::ReadAllText($History) | Should -Be $before
        Test-Path -LiteralPath "$History.dañado" | Should -BeFalse
    }

    It 'si no se puede guardar, lo medido se enseña igual y se dice que no cuenta' {
        [void](New-FakeMachine)
        $script:FramesCsv = Join-Path $TestDrive 'fotogramas.csv'
        1..300 | ForEach-Object {
            [pscustomobject][ordered]@{ Application = 'a.exe'; ProcessID = '100'; SwapChainAddress = '0x1'; SyncInterval = '0'; AllowsTearing = '1'; PresentMode = 'Hardware: Independent Flip'; FrameTime = '10.0000'; CPUBusy = '3.2'; GPUBusy = '4' }
        } | Export-Csv -LiteralPath $FramesCsv -NoTypeInformation -Encoding UTF8
        Mock -ModuleName WinJuicer Get-JuicerPresentMon { 'PresentMon.exe' }
        Mock -ModuleName WinJuicer Start-Sleep { $null }
        Mock -ModuleName WinJuicer Get-JuicerProcessCpu { @() }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Cpu = @{ Threads = 8 }; Gpus = @() } }
        Mock -ModuleName WinJuicer Get-JuicerDisplays { @() }
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerPowerSource { 'AC' }
        # A PresentMon that writes that file where it is told, and has ended after being looked at a few times.
        Mock -ModuleName WinJuicer Start-Process {
            $list = @($ArgumentList)
            if ($list[0] -eq '--output_file') { Copy-Item -LiteralPath $script:FramesCsv -Destination ([string]$list[1]).Trim('"') }
            $proc = [pscustomobject]@{ Id = 0; ExitCode = 0; Calls = 0 }
            $proc | Add-Member -MemberType ScriptProperty -Name HasExited -Value { $this.Calls++; $this.Calls -gt 4 }
            $proc | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { $true }
            $proc
        }
        Mock -ModuleName WinJuicer Save-JuicerFrameResult { throw 'juegos-fps.json está ocupado' }
        $f = @(Invoke-JuicerFrameCapture -Seconds 5 -Delay 0 -Process 'a.exe' -NoFrameGenWarning)
        $lost = @($f | Where-Object { $_.Title -eq 'Esta medida no se ha podido guardar' })
        $lost.Count | Should -Be 1
        $lost[0].Detail | Should -BeLike '*juegos-fps.json está ocupado*'
        @($f | Where-Object { $_.Title -like 'Media 100 FPS*' }).Count | Should -Be 1
    }

    It 'dañado: lo aparta, sin borrarlo, y empieza otro' {
        [IO.File]::WriteAllText($History, '[{ "Application": "a.exe", ')
        Save-JuicerFrameResult @{ Application = 'b.exe'; AvgFps = 50.0; Date = '2026-10-05T10:00:00' }
        [IO.File]::ReadAllText("$History.dañado") | Should -Be '[{ "Application": "a.exe", '
        $h = @(Read-JuicerFrameHistory)
        $h.Count | Should -Be 1
        $h[0].Application | Should -Be 'b.exe'
    }
}

Describe 'Mantener los juegos: cuando no se sabe cuáles se habían visto' {
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        $script:Upkeep = Get-JuicerUpkeepPath
        Remove-Item -LiteralPath $Upkeep, (Get-JuicerPacerPath), (Get-JuicerJournalPath) -Force -ErrorAction SilentlyContinue
        $script:Mon = @{ Display = [pscustomobject]@{ Hz = 165; MaxHz = 165; Primary = $true; MonitorId = '\\?\DISPLAY#AUS27B1#x#{y}'; Monitor = 'VG27AQ' }; Info = @{ Name = 'VG27AQ' }; Vrr = @{ Min = 48; Max = 165; Kind = 'FreeSync' }; Mode = 'Automatico' }
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $script:Mon }
        $script:Installed = @((New-JuicerGame 'Steam' '1' 'Viejo' 'C:\J\Viejo' 'C:\J\Viejo\viejo.exe'))
        foreach ($g in $Installed) { $g.ExeName = (Split-Path -Leaf $g.Exe).ToLowerInvariant() }
        Mock -ModuleName WinJuicer Get-JuicerGames { $script:Installed }
        $script:Toasts = @()
        Mock -ModuleName WinJuicer Show-JuicerToast { $script:Toasts += $Text }
    }
    AfterEach { Remove-Item -LiteralPath $Upkeep, "$Upkeep.dañado" -Force -ErrorAction SilentlyContinue }

    It 'dañado: no optimiza lo que ya estaba instalado, y los da por vistos' {
        [IO.File]::WriteAllText($Upkeep, '{ "Seen": [')
        @(Invoke-JuicerUpkeep).Count | Should -Be 0
        $M.Backend.State.FpsLimits.Count | Should -Be 0
        (Read-JuicerUpkeepState).Seen | Should -Be @('steam:1')
        (Read-JuicerUpkeepState).Lost | Should -Be ''
    }

    It 'ocupado: ni optimiza ni lo escribe' -Skip:(-not $OnWindows) {
        Save-JuicerUpkeepState @{ Seen = @('steam:9'); Signature = 'x' }
        $busy = [IO.File]::Open($Upkeep, 'Open', 'ReadWrite', 'None')
        try {
            @(Invoke-JuicerUpkeep).Count | Should -Be 0
        } finally {
            $busy.Dispose()
        }
        $M.Backend.State.FpsLimits.Count | Should -Be 0
        (Read-JuicerUpkeepState).Seen | Should -Be @('steam:9')
    }

    It 'un juego de Java no queda «sin frame pacer por su antitrampas»' {
        Save-JuicerUpkeepState @{ Seen = @('steam:1'); Signature = (Get-JuicerLimitSignature $Mon) }
        $java = New-JuicerGame 'Minecraft' 'java' 'Minecraft (Java)' 'C:\J\M' 'C:\J\M\javaw.exe'
        $java.ExeName = 'javaw.exe'
        $script:Installed = @($Installed) + $java
        [void](Invoke-JuicerUpkeep)
        ($Toasts -join ' ') | Should -Not -BeLike '*antitrampas*'
        $M.Backend.State.FpsLimits.ContainsKey('javaw.exe') | Should -BeFalse
        ($Toasts -join ' ') | Should -BeLike '*Minecraft (Java) queda sin frame pacer: usa el límite de FPS del propio juego.*'
    }
}

Describe 'Cancelar cierra también el programa que se esperaba' -Skip:(-not $OnWindows) {
    It 'sólo si la tarea se puede cancelar: <Stops>' -ForEach @(@{ Stops = $true; Count = '61' }, @{ Stops = $false; Count = '62' }) {
        $ps = [powershell]::Create()
        $psm = (Join-Path $Root 'WinJuicer.psm1') -replace "'", "''"
        [void]$ps.AddScript("Import-Module '$psm' -Force; & (Get-Module WinJuicer) { `$script:NativeStopsWithTask = `$$Stops; Invoke-WinNative 'ping.exe' @('-n', '$Count', '127.0.0.1') 120 }")
        $find = { Get-CimInstance Win32_Process -Filter "Name = 'PING.EXE'" | Where-Object { $_.CommandLine -like "*-n $Count *" } }
        $h = $ps.BeginInvoke()
        try {
            $limit = (Get-Date).AddSeconds(60)
            while (-not (& $find) -and (Get-Date) -lt $limit) { Start-Sleep -Milliseconds 200 }
            [bool](& $find) | Should -BeTrue
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $ps.Stop()
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 10
            $limit = (Get-Date).AddSeconds(5)
            while ((& $find) -and $Stops -and (Get-Date) -lt $limit) { Start-Sleep -Milliseconds 200 }
            [bool](& $find) | Should -Be (-not $Stops)
            $h.IsCompleted | Should -BeTrue
        } finally {
            & $find | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            $ps.Dispose()
        }
    }
}

Describe 'Ventana: con la ventana de verdad' -Skip:(-not $OnWindows) {
    It 'cancelar para lo que lee en unos segundos, sin error, y pasa a lo siguiente' {
        $r = Invoke-InWindow {
            $script:GuiWork.Lenta = { $Sync.Status = 'Durmiendo…'; foreach ($i in 1..600) { Start-Sleep -Milliseconds 200 }; @{ Fin = $true } }
            $script:GuiWork.Rapida = { @{ Valor = 7 } }
            foreach ($w in 'Lenta', 'Rapida') { $script:GuiWorkWrites[$w] = $false }
            $script:CancellableWork += 'Lenta'
            Start-JuicerGuiTask 'Mirando algo largo…' 'Lenta' @{ N = 1 } { $script:Gui.LongDone = $true } -Failed { $script:Gui.Undone = $true }
            Start-JuicerGuiTask 'Otra cosa…' 'Rapida' @{ N = 1 } { param($r) $script:Gui.Value = $r.Valor; $script:Gui.Said = [string]$script:Gui.C.Status.Text }
            Wait-Gui -Until { $script:Gui.Sync.Status -eq 'Durmiendo…' }
            Complete-JuicerGuiTask
            $shown = @{ Cancel = [string]$c.CancelTask.Visibility; Bar = [string]$c.Busy.Visibility; Status = [string]$c.Status.Text }
            $watch = [Diagnostics.Stopwatch]::StartNew()
            Stop-JuicerGuiTask
            $shown.After = [string]$c.CancelTask.Visibility
            Wait-Gui -Until { $script:Gui.Undone }
            $seconds = $watch.Elapsed.TotalSeconds
            Wait-Gui
            $r = @{ Shown = $shown; Seconds = $seconds; Undone = [bool]$script:Gui.Undone; LongDone = [bool]$script:Gui.LongDone; Value = $script:Gui.Value; Messages = @($script:Gui.Silent) }
            $script:Gui.Window.Close()
            $r
        }
        $r.Shown.Cancel | Should -Be 'Visible'
        $r.Shown.Bar | Should -Be 'Visible'
        $r.Shown.Status | Should -BeLike 'Durmiendo…*En espera: Otra cosa'
        $r.Shown.After | Should -Be 'Collapsed'
        $r.Seconds | Should -BeLessThan 5
        $r.Undone | Should -BeTrue
        $r.LongDone | Should -BeFalse
        $r.Value | Should -Be 7
        $r.Messages | Should -BeNullOrEmpty
    }

    It 'lo que cambia algo no se cancela, ni deja cerrar, ni deja empezar la actualización' {
        $r = Invoke-InWindow {
            function script:Start-JuicerUpdate {
                param($Update)
                $script:Gui.Updates += @($Update.Latest)
            }
            $script:Gui.Updates = @()
            $script:Gui.Window.Add_Closed({ $script:Gui.WasClosed = $true })
            $script:GuiWork.Cambio = { $Sync.Status = 'Cambiando…'; Start-Sleep -Seconds 5; @{ Fin = $true } }
            $script:GuiWorkWrites.Cambio = $true
            $script:Gui.Update = @{ Latest = 'b'; Local = 'a'; Command = 'orden' }
            Start-JuicerGuiTask 'Cambiando…' 'Cambio' @{ N = 1 } { $script:Gui.Fin = $true }
            Wait-Gui -Until { $script:Gui.Sync.Status -eq 'Cambiando…' }
            Complete-JuicerGuiTask
            $o = @{ Cancel = [string]$c.CancelTask.Visibility }
            Stop-JuicerGuiTask
            $o.Cut = [bool]$script:Gui.Task.Cancelled
            Invoke-GuiButton 'BtnUpdateNow'
            $o.Told = [string]$script:Gui.Silent[-1]
            # And if the change starts while it asks: the window stays, and nothing has been started.
            function script:Confirm-JuicerGui { $true }
            $script:Gui.UpdateOnClose = $script:Gui.Update
            $script:Gui.Window.Close()
            $o.ClosedEarly = [bool]$script:Gui.WasClosed
            $o.UpdatesEarly = @($script:Gui.Updates).Count
            $o.Flag = [bool]$script:Gui.UpdateOnClose
            Wait-Gui
            $o.Fin = [bool]$script:Gui.Fin
            Invoke-GuiButton 'BtnUpdateNow'
            $o.Closed = [bool]$script:Gui.WasClosed
            $o.Updates = @($script:Gui.Updates)
            $o
        }
        $r.Cancel | Should -Be 'Collapsed'
        $r.Cut | Should -BeFalse
        $r.Told | Should -BeLike '*está trabajando*'
        $r.ClosedEarly | Should -BeFalse
        $r.UpdatesEarly | Should -Be 0
        $r.Flag | Should -BeFalse
        $r.Fin | Should -BeTrue
        $r.Closed | Should -BeTrue
        $r.Updates | Should -Be @('b')
    }

    It 'la sesión preparada se usa una vez, y una tarea no ve lo que dejó otra' {
        $r = Invoke-InWindow {
            $script:GuiWork.Deja = { $script:Huella = 5; $global:Huella = 5; @{ V = $script:Huella } }
            $script:GuiWork.Mira = { @{ V = [string]$script:Huella + [string]$global:Huella } }
            foreach ($w in 'Deja', 'Mira') { $script:GuiWorkWrites[$w] = $false }
            Start-JuicerGuiTask 'a…' 'Deja' @{ N = 1 } { param($r) $script:Gui.A = $r.V }
            # The spare one starts loading once this one has loaded, and only one.
            Wait-Gui -Until { $script:Gui.Spare }
            Wait-Gui
            Wait-Gui -Until { $script:Gui.Spare.Handle.IsCompleted }
            $spare = $script:Gui.Spare.Runspace.InstanceId
            Start-JuicerGuiTask 'b…' 'Mira' @{ N = 1 } { param($r) $script:Gui.B = $r.V }
            $same = $script:Gui.Task.Runspace.InstanceId -eq $spare
            $left = [bool]$script:Gui.Spare
            Wait-Gui
            Wait-Gui -Until { Clear-JuicerGuiRunspaces; $script:Gui.Used.Count -eq 0 } -Seconds 30
            $o = @{ A = $script:Gui.A; B = $script:Gui.B; Same = $same; Left = $left; NoSpare = $script:Gui.NoSpare; Used = $script:Gui.Used.Count; Log = [IO.File]::ReadAllText((Get-JuicerLogPath)) }
            $script:Gui.Window.Close()
            $o
        }
        $r.A | Should -Be 5
        $r.B | Should -Be ''
        $r.Same | Should -BeTrue
        $r.Left | Should -BeFalse
        $r.NoSpare | Should -BeFalse
        $r.Used | Should -Be 0
        $r.Log | Should -Match 'Tarea Mira: arranque \d+ ms, trabajo \d+ ms'
    }

    It 'una tarea que falla lo dice con palabras, y las demás siguen' {
        $r = Invoke-InWindow {
            $script:GuiWork.Rota = { throw 'Se ha roto a propósito' }
            $script:GuiWork.Rapida = { @{ Valor = 7 } }
            foreach ($w in 'Rota', 'Rapida') { $script:GuiWorkWrites[$w] = $false }
            Start-JuicerGuiTask 'Haciendo algo raro…' 'Rota' @{ N = 1 } { $null }
            Start-JuicerGuiTask 'Otra cosa…' 'Rapida' @{ N = 1 } { param($r) $script:Gui.Value = $r.Valor }
            Wait-Gui
            $o = @{ Messages = @($script:Gui.Silent); Value = $script:Gui.Value; Status = [string]$c.Status.Text; Tip = [string]$c.Status.ToolTip }
            $script:Gui.Window.Close()
            $o
        }
        $r.Messages.Count | Should -Be 1
        $r.Messages[0] | Should -BeLike '*No se pudo terminar: Haciendo algo raro.*Se ha roto a propósito*'
        $r.Messages[0] | Should -Not -BeLike '*Rota)*'
        $r.Value | Should -Be 7
        $r.Status | Should -Be 'Listo.'
        $r.Tip | Should -Be 'Listo.'
    }

    It 'los botones que sólo se mueven o marcan siguen encendidos, y no empiezan ninguna tarea' {
        $r = Invoke-InWindow {
            Set-JuicerGuiBusy $true
            $o = @{ Off = @($script:GuiAlwaysOn | Where-Object { -not $c[$_].IsEnabled }); Apply = $c.BtnApply.IsEnabled; Prefs = $c.PrefPanel.IsEnabled }
            Set-JuicerGuiBusy $false
            $o.Starts = @($script:GuiAlwaysOn | Where-Object { $script:Gui.Handlers[$_].ToString() -match 'Start-JuicerGui|Invoke-JuicerGui(Apply|Home)' })
            $o.Missing = @($script:GuiAlwaysOn | Where-Object { -not $script:Gui.Handlers.ContainsKey($_) })
            # Off because of what the window shows: grey, and saying why.
            $tip = $c.BtnPacerForget.ToolTip
            Set-JuicerGuiButton 'BtnPacerForget' $false 'No hay nada que olvidar.'
            $o.Why = [string]$c.BtnPacerForget.ToolTip
            Set-JuicerGuiButton 'BtnPacerForget' $true 'No hay nada que olvidar.'
            $o.Back = [object]::Equals($c.BtnPacerForget.ToolTip, $tip)
            $script:Gui.Window.Close()
            $o
        }
        $r.Off | Should -BeNullOrEmpty
        $r.Apply | Should -BeFalse
        $r.Prefs | Should -BeTrue -Because 'los clics se suman a lo que espera'
        $r.Starts | Should -BeNullOrEmpty
        $r.Missing | Should -BeNullOrEmpty
        $r.Why | Should -Be 'No hay nada que olvidar.'
        $r.Back | Should -BeTrue
    }

    It 'lo marcado para instalar no se pierde al buscar ni al dibujar la lista otra vez' {
        $r = Invoke-InWindow {
            $script:Gui.Installed = @{}
            Show-JuicerGuiApps
            $ids = @('Valve.Steam', 'Discord.Discord')
            foreach ($id in $ids) { $script:Gui.InstallChecks[$id].Check.IsChecked = $true }
            Update-JuicerGuiInstallCount
            $o = @{ Text = [string]$c.BtnInstall.Content }
            $c.SearchBox.Text = 'steam'
            $o.Visible = @($script:Gui.InstallChecks.Values | Where-Object { $_.Check.Visibility -eq 'Visible' }).Count
            $o.Columns = @($c.AppsPanel.Children | Where-Object { $_.Visibility -eq 'Visible' }).Count
            $o.Ticked = @(Get-JuicerCheckedTags $script:Gui.InstallChecks | Sort-Object)
            $c.SearchBox.Text = 'no existe [x'
            $o.None = @([string]$c.AppSearchNone.Visibility, [string]$c.AppSearchNone.Text)
            $script:Gui.Installed = @{ 'valve.steam' = $true }
            Show-JuicerGuiApps
            $o.Again = @(Get-JuicerCheckedTags $script:Gui.InstallChecks | Sort-Object)
            # The question names every one of them, seen or not. «No»: nothing is started.
            function script:Test-JuicerWinget { $true }
            function script:Start-JuicerWinget { throw 'no se ha dicho que sí' }
            Invoke-JuicerGuiWinget 'install'
            $o.Asked = [string]$script:Gui.Silent[-1]
            $script:Gui.Window.Close()
            $o
        }
        $r.Text | Should -Be 'Instalar seleccionados (2)'
        $r.Visible | Should -Be 1
        $r.Columns | Should -Be 1
        $r.Ticked | Should -Be @('Discord.Discord', 'Valve.Steam')
        $r.None[0] | Should -Be 'Visible'
        $r.None[1] | Should -BeLike '*«no existe `[x»*'
        $r.Again | Should -Be @('Discord.Discord', 'Valve.Steam')
        $r.Asked | Should -BeLike '*Se instalará:*Discord*Steam*'
    }

    It 'las apps de la Tienda no se pueden desmarcar en el arranque, y no se prometen' {
        $r = Invoke-InWindow {
            $script:Gui.Startup = @()
            $items = @(
                @{ Id = 'run:a'; Name = 'Asistente'; Kind = 'Run'; Enabled = $true; Verdict = 'Prescindible'; Why = 'sobra'; Command = 'a.exe'; Source = 'Registro' }
                @{ Id = 'store:b'; Name = 'Spotify'; Kind = 'Tienda'; Enabled = $true; ReadOnly = $true; Verdict = 'Prescindible'; Why = 'sobra'; How = 'Se cambia en Configuración'; Command = 'pkg'; Source = 'App de la Tienda' }
            )
            # Something else running: what is clicked waits, and the box shows it as it was left.
            [void]$script:Gui.Queue.Add(@{ Status = 'x'; Work = 'Startup'; Arguments = @{ Item = $items[0]; Enable = $false }; Quiet = $false; First = $false; Key = 'arranque|run:a' })
            Show-JuicerGuiStartup $items
            $script:Gui.Queue.Clear()
            $boxes = @($c.StartupPanel.Children | Where-Object { $_.Tag -is [hashtable] })
            $o = @{ Enabled = @($boxes | ForEach-Object { [bool]$_.IsEnabled }); Checked = @($boxes | ForEach-Object { [bool]$_.IsChecked }) }
            Invoke-GuiButton 'BtnStartupJunk'
            $o.Asked = [string]$script:Gui.Silent[-1]
            $script:Gui.Window.Close()
            $o
        }
        $r.Enabled | Should -Be @($true, $false)
        $r.Checked | Should -Be @($false, $true)
        $r.Asked | Should -BeLike '*Asistente*'
        $r.Asked | Should -Not -BeLike '*Spotify*'
    }

    It 'volver de la página de un juego sin cambios deja la galería como estaba' {
        $r = Invoke-InWindow {
            $games = @(
                @{ Id = 'custom:uno'; Name = 'Uno'; Launcher = 'custom'; Dir = 'C:\x'; Exe = 'C:\x\uno.exe'; ExeName = 'uno.exe'; Fps = 171 }
                @{ Id = 'custom:java'; Name = 'Minecraft (Java)'; Launcher = 'custom'; Dir = 'C:\y'; Exe = 'C:\y\javaw.exe'; ExeName = 'javaw.exe' }
            )
            $script:Gui.GamesLoaded = $true
            Show-JuicerGuiGallery $games
            $tile = { $script:Gui.Sections[0].Tiles | Where-Object { $_.Name -eq 'Uno' } | ForEach-Object { $_.Button } }
            $page = { param($g) @{ Game = $g; Engine = 'nvidia'; Priority = 'Fluidez'; Manual = 0; Auto = @{ Fps = 171; Why = 'x'; Calibrated = $false }; TwoGpus = $false; Tips = @() } }
            # As opening it, without reading this PC.
            $open = { param($g) $script:Gui.Game = $g; $c.GalleryPage.Visibility = 'Collapsed'; $c.GamePage.Visibility = 'Visible' }
            # Marked, to know it again: a gallery drawn anew has other tiles.
            (& $tile).Uid = 'primera'
            & $open $games[0]
            Show-JuicerGuiGamePage (& $page $games[0].Clone())
            Close-JuicerGuiGame
            $o = @{ Same = (& $tile).Uid -eq 'primera' }
            & $open $games[0]
            $changed = $games[0].Clone(); $changed.Fps = 120
            Show-JuicerGuiGamePage (& $page $changed)
            # Another click waiting: the controls are not drawn with the state from before it.
            [void]$script:Gui.Queue.Add(@{ Status = 'x'; Work = 'GameAction'; Arguments = @{ Game = @{ Id = 'custom:uno' }; Action = 'PacerOff' }; Quiet = $false; First = $true; Key = 'game|custom:uno|pacer' })
            $c.GamePacerOn.IsChecked = $false
            Show-JuicerGuiGamePage (& $page $changed.Clone())
            $o.Kept = -not $c.GamePacerOn.IsChecked
            $script:Gui.Queue.Clear()
            Close-JuicerGuiGame
            $o.Redrawn = (& $tile).Uid -ne 'primera'
            # One that runs with a program many others use: no pace and no priority, and it says why.
            & $open $games[1]
            Show-JuicerGuiGamePage (& $page $games[1].Clone())
            $o.Java = @($c.GamePacerOn.IsEnabled, $c.GamePacerBox.IsEnabled, $c.GamePrioOn.IsEnabled)
            $o.JavaNote = [string]$c.GamePacerNote.Text
            & $open $games[0]
            Show-JuicerGuiGamePage (& $page $changed.Clone())
            $o.Normal = @($c.GamePacerOn.IsEnabled, $c.GamePacerBox.IsEnabled, $c.GamePrioOn.IsEnabled)
            Disable-JuicerGuiGameControls
            $o.Reading = @($c.GamePacerOn.IsEnabled, $c.GamePacerBox.IsEnabled, $c.GamePrioOn.IsEnabled, $c.GameGpuOn.IsEnabled)
            $script:Gui.Window.Close()
            $o
        }
        $r.Same | Should -BeTrue
        $r.Kept | Should -BeTrue
        $r.Redrawn | Should -BeTrue
        $r.Java | Should -Be @($false, $false, $false)
        $r.JavaNote | Should -BeLike '*Java*'
        $r.Normal | Should -Be @($true, $true, $true)
        $r.Reading | Should -Be @($false, $false, $false, $false)
    }

    It 'una preferencia: el estado se funde, lo que espera se ve puesto y no salta un mensaje' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{ 'pref.extensiones' = @('x') }; Drift = @(); SystemRestoreOff = $false }
            $script:Gui.Findings = @((New-JuicerFinding 'Juegos' 'Medio' 'Modo juego desactivado' 'x' 'juegos.modo'))
            # Another task is running: the click waits, and a second one is added to it.
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            Invoke-JuicerGuiToggle 'pref.extensiones' $true
            Invoke-JuicerGuiToggle 'pref.ocultos' $true
            $o = @{ Waiting = $script:Gui.Queue.Count; Toggles = @($script:Gui.Queue[0].Arguments.Toggles).Count; Status = [string]$c.Status.Text }
            Show-JuicerGuiToggles 'Preferencias' $c.PrefPanel
            $o.Shown = [bool]($c.PrefPanel.Children | Where-Object { $_.Tag -eq 'pref.extensiones' }).IsChecked
            $script:Gui.Queue.Clear()
            $done = @{ Id = 'pref.extensiones'; Title = 'Mostrar las extensiones'; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() }
            Complete-JuicerGuiRun @{ Results = @($done); Rp = $null; Pending = $null; Only = $true; Undo = $false; Snapshot = @{ States = @{ 'pref.extensiones' = @{ State = 'Aplicado'; Reason = ''; Undoable = $true } }; Dns = @(); Changes = @{}; Drift = @(); Partial = $true; Ids = @('pref.extensiones') } }
            $o.Messages = @($script:Gui.Silent).Count
            $o.Said = [string]$c.Status.Text
            $o.State = $script:Gui.Snapshot.States['pref.extensiones'].State
            $o.Rest = $script:Gui.Snapshot.States.Count -eq $states.Count
            $o.Details = [string]$script:Gui.Snapshot.Changes['pref.extensiones']
            $o.Queued = @($script:Gui.Queue | ForEach-Object { $_.Work })
            # And applying what the review found: the card says it is done, without waiting for another review.
            $full = @{ States = $states.Clone(); Dns = @(); Changes = @{}; Drift = @() }
            $full.States['juegos.modo'] = @{ State = 'Aplicado'; Reason = ''; Undoable = $true }
            Complete-JuicerGuiRun @{ Results = @(@{ Id = 'juegos.modo'; Title = 'Modo juego'; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() }); Rp = $null; Pending = $null; Only = $false; Undo = $false; Snapshot = $full }
            $o.Finding = [string]$script:Gui.Findings[0].Title
            $o.Ready = @($script:Gui.Queue | ForEach-Object { $_.Work })
            $script:Gui.Queue.Clear()
            # Extremo without a restore point, and «No»: nothing is started again.
            Complete-JuicerGuiRun @{ NeedsConfirm = '¿Seguir sin él?'; Arguments = @{ Ids = @('x'); RestorePoint = $false } }
            $o.Refused = $script:Gui.Queue.Count
            $o.RefusedText = [string]$c.Status.Text
            function script:Confirm-JuicerGui { $true }
            [void]$script:Gui.Queue.Add(@{ Status = 'otra'; Work = 'Run'; Arguments = @{ Ids = @('y') }; Quiet = $false; First = $false; Key = '' })
            Complete-JuicerGuiRun @{ NeedsConfirm = '¿Seguir sin él?'; Arguments = @{ Ids = @('x'); RestorePoint = $false } }
            $o.Accepted = [string]$script:Gui.Queue[0].Arguments.Ids[0]
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Waiting | Should -Be 1
        $r.Toggles | Should -Be 2
        $r.Status | Should -BeLike '*espera a que acabe*'
        $r.Shown | Should -BeTrue
        $r.Messages | Should -Be 0
        $r.Said | Should -Be 'Hecho: Mostrar las extensiones.'
        $r.State | Should -Be 'Aplicado'
        $r.Rest | Should -BeTrue
        $r.Details | Should -Be 'x'
        $r.Queued | Should -BeNullOrEmpty -Because 'una preferencia no hace revisar nada más'
        $r.Finding | Should -Be 'Modo juego desactivado: hecho'
        $r.Ready | Should -Be @('Ready')
        $r.Refused | Should -Be 0
        $r.RefusedText | Should -Be 'No se ha aplicado nada.'
        $r.Accepted | Should -Be 'x' -Because 'ya había tenido su turno: sigue antes que lo pedido después'
    }

    It 'lo que esta versión amplía no se cuenta como deshecho por Windows, y se dice por qué se avisa de un juego' {
        $r = Invoke-InWindow {
            $script:Gui.Snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @(@{ Id = 'ui.busqueda'; Title = 'Búsqueda'; State = 'Parcial'; Level = 1; Kind = 'Ampliado' }) }
            Show-JuicerGuiHome
            $o = @{ Button = [string]$c.BtnDriftReapply.Content; Note = [string]$c.DriftNote.Text }
            $script:Gui.Snapshot.Drift = @(@{ Id = 'juegos.modo'; Title = 'Modo juego'; State = 'Pendiente'; Level = 1; Kind = '' })
            Show-JuicerGuiHome
            $o.Button2 = [string]$c.BtnDriftReapply.Content
            $o.Note2 = [string]$c.DriftNote.Text
            Show-JuicerGuiLimiter @{ Unread = 'No se pudo leer frame-pacer.json.'; Limits = @() }
            $o.Limiter = [string]$c.LimitNote.Text
            # The games waiting: null is «no se sabe», and what was known stays.
            Update-JuicerGuiPendingWatch @('cs2.exe')
            Update-JuicerGuiPendingWatch $null
            $o.Pending = @($script:Gui.Pending)
            Update-JuicerGuiPendingWatch @()
            $o.None = @($script:Gui.Pending).Count
            # The journal busy: it does not say that it is damaged.
            $path = Get-JuicerJournalPath
            [IO.File]::WriteAllText($path, '[]')
            $busy = [IO.File]::Open($path, 'Open', 'ReadWrite', 'None')
            try { Show-JuicerGuiUndo } finally { $busy.Dispose(); Remove-Item -LiteralPath $path -Force }
            $o.Undo = [string]$c.UndoNote.Text
            $script:Gui.Window.Close()
            $o
        }
        $r.Button | Should -Be 'Completarlos'
        $r.Note | Should -Not -BeLike 'Una actualización de Windows*'
        $r.Button2 | Should -Be 'Volver a aplicarlos'
        $r.Note2 | Should -BeLike 'Una actualización de Windows*'
        $r.Limiter | Should -Be 'No se pudo leer frame-pacer.json.'
        $r.Pending | Should -Be @('cs2.exe')
        $r.None | Should -Be 0
        $r.Undo | Should -BeLike '*lo esté usando otro programa*'
        $r.Undo | Should -Not -BeLike '*dañado*'
    }

    It 'deshacer todo pregunta con las tareas que siguen, y después si se quitan' {
        $r = Invoke-InWindow {
            $script:Gui.Asked = @()
            $script:Gui.Started = @()
            function script:Confirm-JuicerGui {
                param([string]$Text)
                $script:Gui.Asked += $Text
                $true
            }
            function script:Read-JuicerJournalSafe { , @(@{ Id = 'a'; Title = 'Uno' }, @{ Id = 'b'; Title = 'Dos' }) }
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Started += @{ Status = $Status; Work = $Work; Arguments = $Arguments; Options = "$First$Quiet$Failed$Key$Dequeued$Done" }
            }
            $task = @{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' }
            Invoke-GuiButton 'BtnUndoAll'
            Invoke-JuicerGuiUndoAll @($task)
            Invoke-JuicerGuiTasksOff @($task)
            # None on: there is nothing to ask.
            Invoke-JuicerGuiTasksOff @()
            $o = @{ Asked = @($script:Gui.Asked); Works = @($script:Gui.Started | ForEach-Object { $_.Work }); Ids = @($script:Gui.Started[1].Arguments.Undo); Off = @($script:Gui.Started[2].Arguments.Tasks).Count }
            $script:Gui.Window.Close()
            $o
        }
        $r.Asked.Count | Should -Be 2
        $r.Asked[0] | Should -BeLike '*la tarea que optimiza los juegos nuevos*'
        $r.Asked[1] | Should -BeLike '*¿La quito también?*'
        $r.Works | Should -Be @('ActiveTasks', 'Run', 'TasksOff')
        $r.Ids | Should -Be @('b', 'a')
        $r.Off | Should -Be 1
    }

    It 'F5 vuelve a leer la pestaña, también con algo en marcha, y pulsarlo tres veces es una' {
        $r = Invoke-InWindow {
            $o = @{}
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            Set-JuicerGuiAdvanced $true
            # The PC has not been read yet: that is what is being done.
            $o.Early = (Invoke-JuicerGuiKey 'F5' $false) -and $script:Gui.Queue.Count -eq 0
            $script:Gui.Ready = $true
            foreach ($tab in 'TabAjustes', 'TabMantenimiento') {
                $c.Tabs.SelectedItem = $c[$tab]
                $script:Gui.Queue.Clear()
                foreach ($i in 1..3) { $o[$tab] = Invoke-JuicerGuiKey 'F5' $false }
                $o["$tab cola"] = @($script:Gui.Queue | ForEach-Object { "$($_.Work) $($_.Arguments.Changes)" })
            }
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Early | Should -BeTrue
        foreach ($tab in 'TabAjustes', 'TabMantenimiento') {
            $r[$tab] | Should -BeTrue
            $r["$tab cola"] | Should -Be @('Snapshot True')
        }
    }

    It 'nada que pregunte a Windows antes de su mensaje lo hace en la ventana' {
        $r = Invoke-InWindow {
            $o = @{}
            foreach ($b in 'BtnOptimize', 'BtnNetReset', 'BtnCleanup', 'BtnUndoAll', 'BtnUpdateNow') { $o[$b] = $script:Gui.Handlers[$b].ToString() }
            $script:Gui.Window.Close()
            $o
        }
        $r.BtnOptimize | Should -Not -Match 'Get-JuicerOptimizeWarning'
        $r.BtnOptimize | Should -Match 'OptimizeWarning'
        $r.BtnNetReset | Should -Match 'NetWarning'
        $r.BtnUndoAll | Should -Not -Match 'Get-JuicerActiveTasks'
        $r.BtnUpdateNow | Should -Not -Match 'Start-JuicerUpdate'
        (& $Wj { $script:GuiWork.NetWarning.ToString() }) | Should -Match 'Get-JuicerNetResetWarning'
    }
}
