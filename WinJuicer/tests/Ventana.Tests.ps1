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
            C = @{
                Status = @{ Text = 'Listo.'; ToolTip = $null }; Busy = @{ Visibility = 'Collapsed'; IsIndeterminate = $true; Maximum = 100; Value = 0 }; CancelTask = @{ Visibility = 'Collapsed' }
                CompPanel = @{ IsEnabled = $true }; StartupPanel = @{ IsEnabled = $true }
                HomeRun = @{ Visibility = 'Collapsed' }; HomeRunText = @{ Text = '' }; HomeRunBar = @{ IsIndeterminate = $true; Maximum = 100; Value = 0 }; HomeOptimizeNote = @{ Visibility = 'Visible' }
                NetRunCard = @{ Visibility = 'Collapsed' }; NetRunText = @{ Text = '' }; NetCancel = @{ Visibility = 'Collapsed' }
                ShieldAccount = @{ Text = ''; Visibility = 'Collapsed' }; ShieldWeb = @{ Text = '' }
            }
            Queue = (New-Object System.Collections.ArrayList); Task = $null; Timer = $timer; Off = @{}; Busy = $false
            Sync = [hashtable]::Synchronized(@{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false; Wrote = $false; Loaded = $null; Ended = $null; Step = 0; Steps = 0; CopyDone = $false; ShieldDone = $false })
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
            # Its layout at that size, and where something ended up in it.
            function Set-GuiSize {
                param([double]$W, [double]$H)
                $root = $script:Gui.Window.Content
                $root.Measure((New-Object System.Windows.Size $W, $H))
                $root.Arrange((New-Object System.Windows.Rect 0, 0, $W, $H))
                $root.UpdateLayout()
            }
            function Get-GuiBox {
                param($Element, $Root = $script:Gui.Window.Content)
                $at = $Element.TransformToAncestor($Root).Transform((New-Object System.Windows.Point 0, 0))
                @{ Left = $at.X; Top = $at.Y; Right = $at.X + $Element.ActualWidth; Bottom = $at.Y + $Element.ActualHeight }
            }
            # From here on nothing runs: what is asked for is noted down (Asked), and so is every question
            # (Questions), which gets that answer.
            function Trace-GuiTask {
                param([bool]$Answer = $true)
                $script:Gui.Asked = New-Object System.Collections.ArrayList
                $script:Gui.Questions = New-Object System.Collections.ArrayList
                $script:Gui.Answer = $Answer
                function script:Start-JuicerGuiTask {
                    param($Status, $Work, $Arguments = @{}, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                    [void]$script:Gui.Asked.Add(@{ Status = $Status; Work = $Work; Arguments = $Arguments; Done = $Done; First = [bool]$First; Quiet = [bool]$Quiet; Failed = $Failed; Key = $Key; Dequeued = [bool]$Dequeued })
                }
                function script:Confirm-JuicerGui {
                    param($Text, $Kind = 'Question', $YesText, $NoText, $List)
                    [void]$script:Gui.Questions.Add(@{ Text = $Text; Kind = $Kind; Yes = $YesText; No = $NoText; List = $List })
                    $script:Gui.Answer
                }
            }
            # What can be read inside something, in order, leaving out what is not on screen: its texts and what
            # its buttons say. Buttons: those, instead.
            function Get-GuiRead {
                param($Element, [switch]$Buttons)
                if ([string]$Element.Visibility -eq 'Collapsed') { return }
                $kind = $Element.GetType().Name
                if ($kind -eq 'Button') { if ($Buttons) { return $Element } else { return [string]$Element.Content } }
                if ($kind -eq 'TextBlock') { if ($Buttons) { return } else { return [string]$Element.Text } }
                $thing = 'System.Windows.DependencyObject' -as [type]
                foreach ($child in ('System.Windows.LogicalTreeHelper' -as [type])::GetChildren($Element)) {
                    if ($child -is $thing) { Get-GuiRead $child -Buttons:$Buttons }
                }
            }
            # What was asked for with Trace-GuiTask, as if it had ended with that.
            function Complete-GuiTask {
                param([int]$At, $Result)
                $task = @($script:Gui.Asked)[$At]
                & $task.Done $Result
            }
            function Push-GuiButton {
                param($Button)
                $Button.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList (('System.Windows.Controls.Primitives.ButtonBase' -as [type])::ClickEvent)))
            }
            # What ends further to the right than that: it would be cut.
            function Get-GuiCut {
                param($Element, [double]$Right)
                if ([string]$Element.Visibility -eq 'Collapsed') { return }
                if ($Element.ActualWidth -gt 0) {
                    $at = Get-GuiBox $Element
                    if ($at.Right -gt $Right + 1) { "$($Element.GetType().Name) $($Element.Name) $($Element.Text) $([int]$at.Right) > $([int]$Right)" }
                }
                $tree = 'System.Windows.Media.VisualTreeHelper' -as [type]
                for ($i = 0; $i -lt $tree::GetChildrenCount($Element); $i++) { Get-GuiCut ($tree::GetChild($Element, $i)) $Right }
            }
            # «Mi red» as the engine would read it: a cable, in a house where it can be remembered. Setup: what the
            # person answered, if they have.
            function New-GuiNetState {
                param([string]$Setup = '', [hashtable]$Over = @{})
                $s = @{
                    Link = @{ Guid = '{A}'; Name = 'Ethernet'; Wireless = $false; LinkSpeed = 1e9 }; Links = @(); Route = @{ Guid = '{A}'; Gateway = '192.168.1.1'; Name = 'Ethernet' }; Wlan = $null; Vpn = $false; Metered = $false
                    Setup = $Setup; Asked = [bool]$Setup; Key = 'casa'; CanSave = $true; Name = ''; Line = 'Por cable, a 1 Gb/s'; Note = ''; SetupLine = (Format-JuicerSetupLine 'Cable' $Setup)
                    Question = $null; Hint = $null; History = @(); Good = $false; Findings = @(); Offers = @(); Watch = $null; Watches = $null
                }
                $s.Question = Get-JuicerHomeNetQuestion $s.Link $s.Route $Setup $null
                foreach ($k in $Over.Keys) { $s[$k] = $Over[$k] }
                $s
            }
            # What it would say of these made-up figures: what a download and an upload add to the calm, and how much of it
            # is already there at the router (Near).
            function New-GuiNetRun {
                param([string]$Setup = '', [double]$Down = 0, [double]$Up = 0, [double]$Near = 0, [switch]$Calm, [hashtable]$Over = @{})
                $state = New-GuiNetState $Setup
                $stats = { param([double]$Ms) @{ Sent = 40; Received = 40; Lost = 0; LossPct = 0; Median = $Ms; Jitter = 0.5; Max = [int]$Ms + 5 } }
                $phase = {
                    param([string]$Kind, [double]$Added)
                    @{ Kind = $Kind; Own = $false; Router = (& $stats (3 + $Near)); Internet = (& $stats (16 + $Added)); Median = 16 + $Added; Added = $Added; AddedRouter = $Near; Mbps = 90; Word = (Get-JuicerAddedWord $Added); Valid = $true; Source = ''; Error = ''; Cancelled = $false }
                }
                $rest = @{ Router = (& $stats 3); Internet = (& $stats 16); Pairs = @{ Both = 0; NearOnly = 0; FarOnly = 0 }; Use = $null }
                $load = @{ Down = $null; Up = $null }
                if (-not $Calm) {
                    $load.Down = & $phase 'Down' $Down
                    $load.Up = & $phase 'Up' $Up
                }
                $verdict = Get-JuicerNetVerdict -Rest $rest @load -Setup $Setup -Link $state.Link -Route $state.Route
                $r = @{
                    Rest = $rest; Down = $load.Down; Up = $load.Up; Verdict = $verdict; Findings = @(); Compare = $null; Saved = $true; SavedWhy = ''; Cancelled = $false
                    Advice = @(Get-JuicerNetAdvice -Verdict $verdict -Setup $Setup -Link $state.Link @load -Offers @() -Route $state.Route)
                    Lines = @(Get-JuicerNetLines $rest $load.Down $load.Up); Figures = 'las cifras'; LoadNote = ''; OfferOwn = $false
                    Hint = $null; Question = $(if ($Setup) { $null } else { $state.Question }); RouterUrl = 'http://192.168.1.1/'; Setup = $Setup
                }
                foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }
                $r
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
        @{ Case = 'quitando uno'; Work = 'Startup'; Arguments = @{ Program = @{ Id = 'a' }; Enable = $false }; Changes = $true }
        @{ Case = 'quitando varios'; Work = 'Startup'; Arguments = @{ Disable = @(@{ Id = 'a' }) }; Changes = $true }
        @{ Case = 'leyendo'; Work = 'FineTune'; Arguments = @{ Hw = @{ Cpu = @{} } }; Changes = $false }
        @{ Case = 'apuntando'; Work = 'FineTune'; Arguments = @{ Save = $true }; Changes = $true }
        @{ Case = 'olvidando'; Work = 'FineTune'; Arguments = @{ Forget = $true }; Changes = $true }
        @{ Case = 'midiendo'; Work = 'GameCalibrate'; Arguments = @{ Game = @{} }; Changes = $false }
        @{ Case = 'verificando'; Work = 'GameVerify'; Arguments = @{ Game = @{} }; Changes = $false }
        @{ Case = 'activando'; Work = 'Shield'; Arguments = @{ Level = 2 }; Changes = $true }
        @{ Case = 'mirando la red antes de activar'; Work = 'ShieldPreflight'; Arguments = @{ Level = 2 }; Changes = $false }
        @{ Case = 'mirando las cuentas'; Work = 'AdminAccounts'; Arguments = @{}; Changes = $false }
        @{ Case = 'quitando Win Juicer'; Work = 'Uninstall'; Arguments = @{ Keep = $true }; Changes = $true }
        @{ Case = 'mirando qué se quitaría'; Work = 'UninstallPlan'; Arguments = @{}; Changes = $false }
        @{ Case = 'probando la conexión'; Work = 'Connection'; Arguments = @{}; Changes = $false }
        @{ Case = 'optimizando'; Work = 'GameSetup'; Arguments = @{ What = 'Recomendado' }; Changes = $true }
        @{ Case = 'sólo buscando'; Work = 'GameSetup'; Arguments = @{ What = 'Refresh' }; Changes = $false }
        @{ Case = 'mirando la red'; Work = 'NetState'; Arguments = @{}; Changes = $false }
        @{ Case = 'apuntando a qué se conecta'; Work = 'NetState'; Arguments = @{ Setup = 'Router' }; Changes = $true }
        @{ Case = 'olvidando la red'; Work = 'NetState'; Arguments = @{ Forget = $true }; Changes = $true }
        @{ Case = 'midiendo la red'; Work = 'HomeNet'; Arguments = @{ Load = $true }; Changes = $false }
        @{ Case = 'probando un ajuste de la red'; Work = 'NetTrial'; Arguments = @{ Id = 'red.wifiahorro' }; Changes = $true }
        @{ Case = 'parando la vigilancia'; Work = 'NetWatchStop'; Arguments = @{}; Changes = $false }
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
        foreach ($w in 'Run', 'Restore', 'Shield', 'ShieldCheck', 'ShieldPreflight', 'Extras', 'CopyUpdate', 'GameSetup', 'TasksOff', 'Limiter', 'Uninstall', 'NetTrial', 'NetState') { $x.Cancel | Should -Not -Contain $w }
        @($x.Measure | Where-Object { $x.Cancel -notcontains $_ }) | Should -BeNullOrEmpty
        # Up to six minutes between waiting and measuring: it can be stopped, and closing asks.
        foreach ($list in $x.Cancel, $x.Measure) { $list | Should -Contain 'GameVerify' }
    }

    It 'verificar se puede cancelar mientras espera y mide, y no mientras escribe' {
        $gui = Set-FakeGui @{ Task = (New-Running 'GameVerify') }
        Show-JuicerGuiProgress
        $gui.C.CancelTask.Visibility | Should -Be 'Visible'
        $gui.Sync.Mutating = $true
        Show-JuicerGuiProgress
        $gui.C.CancelTask.Visibility | Should -Be 'Collapsed'
        & $Wj { $script:Gui = $null }
    }

    It 'la tarea de verificar sólo dice que cambia algo justo antes de escribir, y lo retira aunque falle' {
        $script:Seen = @()
        $script:Breaks = $false
        # Cancelling while the page is read would say that nothing has been kept, with the rate already written.
        $script:Reading = @()
        Mock -ModuleName WinJuicer Get-JuicerGuiGamePage { $script:Reading += [bool]$script:Watched.Mutating; @{ Game = $Game } }
        Mock -ModuleName WinJuicer Get-JuicerGuiPending { $null }
        $sync = @{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false }
        $script:Watched = $sync
        Mock -ModuleName WinJuicer Invoke-JuicerPacerVerify {
            $script:Seen += [bool]$script:Watched.Mutating
            & $OnWrite
            $script:Seen += [bool]$script:Watched.Mutating
            if ($script:Breaks) { throw 'el archivo está ocupado' }
            @{ Findings = @(); Decision = @{ Action = 'Confirmado' }; NextProposal = $null }
        }
        $with = @{ Game = @{ ExeName = 'uno.exe' }; Proposal = @{ Exe = 'uno.exe'; New = 160 }; WaitKey = $true }
        $null = & $Wj { param($Sync, $A) & $script:GuiWork.GameVerify } $sync $with
        $Seen | Should -Be @($false, $true)
        $Reading | Should -Be @($true)
        $sync.Mutating | Should -BeFalse
        $script:Breaks = $true
        { & $Wj { param($Sync, $A) & $script:GuiWork.GameVerify } $sync $with } | Should -Throw '*ocupado*'
        $sync.Mutating | Should -BeFalse
    }

    It 'una prueba de la red se para pidiéndoselo, y sólo las que saben volver atrás' {
        $gui = Set-FakeGui @{ Task = (New-Running 'NetTrial' @{ Id = 'red.wifiahorro' }) }
        # It is changing something all the time, and it can be told to stop all the same.
        $gui.Sync.Mutating = $true
        $gui.Sync.Status = 'Midiendo con el ahorro quitado…'
        & $Wj { Show-JuicerGuiProgress }
        $gui.C.CancelTask.Visibility | Should -Be 'Visible'
        $gui.C.NetRunCard.Visibility | Should -Be 'Visible'
        $gui.C.NetCancel.Visibility | Should -Be 'Visible'
        $gui.C.NetRunText.Text | Should -Be 'Midiendo con el ahorro quitado…'
        # It has nothing here that could be cut: cutting it would be an error.
        & $Wj { Stop-JuicerGuiTask }
        $gui.Sync.Cancel | Should -BeTrue
        $gui.Task.Cancelled | Should -BeTrue
        $gui.C.NetCancel.Visibility | Should -Be 'Collapsed'
        $gui.C.NetRunText.Text | Should -BeLike 'Parando*'
        $gui.C.Status.Text | Should -BeLike 'Parando*'
        foreach ($id in 'reparar.tarjetared', 'red.eee', 'red.wifiescaneo') {
            $gui = Set-FakeGui @{ Task = (New-Running 'NetTrial' @{ Id = $id }) }
            & $Wj { Show-JuicerGuiProgress }
            $gui.C.NetRunCard.Visibility | Should -Be 'Visible' -Because $id
            $gui.C.CancelTask.Visibility | Should -Be 'Collapsed' -Because $id
            $gui.C.NetCancel.Visibility | Should -Be 'Collapsed' -Because $id
            & $Wj { Stop-JuicerGuiTask }
            $gui.Sync.Cancel | Should -BeFalse -Because $id
        }
        # What nobody is waiting for has no card.
        $gui = Set-FakeGui @{ Task = (New-Running 'NetState') }
        & $Wj { Show-JuicerGuiProgress }
        $gui.C.NetRunCard.Visibility | Should -Be 'Collapsed'
        & $Wj { $script:Gui = $null }
    }

    It 'la prueba que se paró y acaba sin resultado se cuenta como un fallo, no como «Cancelado»' {
        $ps = [powershell]::Create()
        [void]$ps.AddScript('$null')
        $h = $ps.BeginInvoke()
        [void]$h.AsyncWaitHandle.WaitOne(20000)
        $gui = Set-FakeGui
        $gui.Task = @{ PS = $ps; Runspace = $null; Handle = $h; Done = $null; Failed = $null; Work = 'NetTrial'; Arguments = @{ Id = 'red.cableprimero' }; Status = 'Probando un ajuste de tu red…'; Quiet = $false; Before = ''; Cancelled = $true; Began = [DateTime]::UtcNow }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        Complete-JuicerGuiTask
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Text -like 'No se pudo terminar: Probando un ajuste de tu red*«Deshacer»*' -and $Kind -eq 'Error' }
        $gui.C.Status.Text | Should -Not -BeLike 'Cancelado*'
        & $Wj { $script:Gui = $null }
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
        @{ Name = 'verificando'; With = @{ Work = 'GameVerify'; Running = $true; Mutating = $false; Waiting = 0 }; Action = 'Ask'; Kind = 'Medida' }
        @{ Name = 'verificando, apuntando el resultado'; With = @{ Work = 'GameVerify'; Running = $true; Mutating = $true; Waiting = 0 }; Action = 'Refuse'; Kind = 'Cambio' }
        @{ Name = 'midiendo, ya contestado, con cambios en espera'; With = @{ Work = 'Frames'; Running = $true; Mutating = $false; Waiting = 1; Answered = @('Medida') }; Action = 'Ask'; Kind = 'Cola' }
        @{ Name = 'juego con un cambio pendiente'; With = @{ Work = ''; Running = $false; Mutating = $false; Waiting = 0; Pending = @('cs2.exe') }; Action = 'Notice'; Kind = 'Pendiente' }
        @{ Name = 'todo contestado'; With = @{ Work = 'Frames'; Running = $true; Mutating = $false; Waiting = 1; Pending = @('cs2.exe'); Answered = @('Medida', 'Cola', 'Pendiente') }; Action = 'Close'; Kind = '' }
        @{ Name = 'midiendo la red'; With = @{ Work = 'HomeNet'; Running = $true; Mutating = $false; Waiting = 0 }; Action = 'Ask'; Kind = 'Medida' }
        @{ Name = 'midiendo la red, guardando la medida'; With = @{ Work = 'HomeNet'; Running = $true; Mutating = $true; Waiting = 0 }; Action = 'Refuse'; Kind = 'Cambio' }
        @{ Name = 'vigilando la conexión'; With = @{ Work = ''; Running = $false; Mutating = $false; Waiting = 0; Watching = $true }; Action = 'Ask'; Kind = 'Vigilar' }
        @{ Name = 'vigilando la conexión, ya contestado'; With = @{ Work = ''; Running = $false; Mutating = $false; Waiting = 0; Watching = $true; Answered = @('Vigilar') }; Action = 'Close'; Kind = '' }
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

    It 'vigilando la conexión pregunta sólo si ya hay algo que perder, y al cerrar guarda las cifras' {
        $m = New-FakeMachine
        $m.Backend.State.WatchOn = $true
        $m.Backend.State.Watch = @{ Started = [datetime]'2026-01-01'; IntervalMs = 500; ElapsedMs = 30000; Addresses = @(); Series = @{}; Bytes = @{ Ms = @(); In = @(); Out = @() }; Scans = @(); ScansHeard = $false }
        $gui = Set-FakeGui @{ Net = @{ Watching = $true }; NetTimer = $null }
        (Get-JuicerGuiCloseState).Action | Should -Be 'Close' -Because 'medio minuto no se guarda'
        $m.Backend.State.Watch.ElapsedMs = 300000
        (Get-JuicerGuiCloseState).Text | Should -BeLike '*vigilando tu conexión*«Parar» en «Mi red»*¿Cerrar igualmente?'
        # It ended by itself a moment ago: nothing is lost by closing.
        $m.Backend.State.WatchOn = $false
        (Get-JuicerGuiCloseState).Action | Should -Be 'Close'
        Mock -ModuleName WinJuicer Stop-JuicerNetWatch { $null }
        Complete-JuicerGuiClose
        Complete-JuicerGuiClose
        Should -Invoke -ModuleName WinJuicer Stop-JuicerNetWatch -Times 1 -Exactly
        $gui.Net.Watching | Should -BeFalse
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
        $Order | Should -Be @('CopyUpdate', 'Extras', 'Ready', 'Audit', 'Update', 'AdminAccounts')
        # The PC could not be read: the protection is put right all the same, and the window can be used.
        $script:Order = @()
        $gui = Set-FakeGui @{ Ready = $false }
        Resolve-JuicerGuiInitFailure
        $Order | Should -Be @('CopyUpdate', 'Extras', 'Update', 'AdminAccounts')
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

    It 'si la protección que había ya no está, se sabe al abrir, y no se vuelve a poner sola' {
        foreach ($n in 'Repair-JuicerShield', 'Repair-JuicerTaskWindows', 'Update-JuicerTuneWatch', 'Update-JuicerJournalOwner', 'Get-JuicerUserMismatch', 'Invoke-JuicerPacerPending', 'Repair-JuicerGameSetups', 'Get-JuicerPacerPending', 'Restore-JuicerShieldLost', 'Enable-JuicerShield') { Mock -ModuleName WinJuicer $n { return } }
        $script:On = $false
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo { @{ Active = $script:On } }
        Mock -ModuleName WinJuicer Get-JuicerShieldLost { @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @(); Whole = @() } }
        (& $Wj { param($Sync, $A) & $script:GuiWork.Extras } @{ Mutating = $false } @{}).Lost.Level | Should -Be 2
        foreach ($n in 'Restore-JuicerShieldLost', 'Enable-JuicerShield') { Should -Invoke -ModuleName WinJuicer $n -Times 0 -Exactly }
        $script:On = $true
        (& $Wj { param($Sync, $A) & $script:GuiWork.Extras } @{ Mutating = $false } @{}).Lost | Should -BeNullOrEmpty
    }

    It 'lo que se sabe de la protección al abrir llega a la ventana, y el acceso directo de la ayuda también' {
        $script:Extra = @{ Shield = @{ Active = $false }; Lost = @{ Level = 2 }; Pending = @(); Mismatch = $null }
        $script:There = $true
        foreach ($n in 'Show-JuicerGuiHome', 'Show-JuicerGuiShield', 'Show-JuicerGuiShieldAccount', 'Update-JuicerGuiPendingWatch') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask {
            if ($Work -eq 'Extras') { & $Done $script:Extra } elseif ($Work -eq 'AdminAccounts') { & $Done @{ Accounts = @{ IsAdmin = $true }; Shortcut = @{ Path = 'C:\Users\Ana\Desktop\Un momento.lnk'; There = $script:There } } }
        }
        $gui = Set-FakeGui @{ AuditRunning = $false; ShieldShortcut = '' }
        Start-JuicerGuiBackground
        $gui.ShieldLost.Level | Should -Be 2
        $gui.ShieldShortcut | Should -BeLike '*Un momento.lnk'
        $script:There = $false
        $gui = Set-FakeGui @{ AuditRunning = $false; ShieldShortcut = '' }
        Start-JuicerGuiBackground
        $gui.ShieldShortcut | Should -Be ''
    }

    It 'con la protección puesta, el DNS se vuelve a pintar en cuanto se sabe, para que no se pueda elegir otro' {
        $script:On = $true
        foreach ($n in 'Show-JuicerGuiHome', 'Show-JuicerGuiShield', 'Show-JuicerGuiShieldAccount', 'Update-JuicerGuiPendingWatch', 'Show-JuicerGuiPowerAndDns') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { if ($Work -eq 'Extras') { & $Done @{ Shield = @{ Active = $script:On }; Lost = $null; Pending = @(); Mismatch = $null } } }
        [void](Set-FakeGui @{ AuditRunning = $false })
        Start-JuicerGuiBackground
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiPowerAndDns -Times 1 -Exactly
        $script:On = $false
        [void](Set-FakeGui @{ AuditRunning = $false })
        Start-JuicerGuiBackground
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiPowerAndDns -Times 1 -Exactly -Because 'sin ella, la lista ya está bien'
    }

    It 'pone al día la vigilancia del ajuste fino de quien ya la tenía, y si no puede sigue con lo demás' {
        foreach ($n in 'Repair-JuicerShield', 'Repair-JuicerTaskWindows', 'Get-JuicerUserMismatch', 'Invoke-JuicerPacerPending', 'Repair-JuicerGameSetups', 'Get-JuicerPacerPending') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo { @{ Active = $false } }
        # A change of the window's own: closing waits for it.
        Mock -ModuleName WinJuicer Update-JuicerTuneWatch { $script:WatchMutating = [bool]$script:WatchSync.Mutating; throw 'sin tareas' }
        $script:WatchSync = @{ Mutating = $false }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Extras } $WatchSync @{}
        Should -Invoke -ModuleName WinJuicer Update-JuicerTuneWatch -Times 1 -Exactly
        $WatchMutating | Should -BeTrue
        $WatchSync.Mutating | Should -BeFalse
        $r.Shield.Active | Should -BeFalse
    }

    It 'apunta de qué cuenta son los cambios que no lo decían, y si no puede sigue con lo demás' {
        foreach ($n in 'Repair-JuicerShield', 'Repair-JuicerTaskWindows', 'Update-JuicerTuneWatch', 'Get-JuicerUserMismatch', 'Invoke-JuicerPacerPending', 'Repair-JuicerGameSetups', 'Get-JuicerPacerPending') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Get-JuicerShieldInfo { @{ Active = $false } }
        Mock -ModuleName WinJuicer Update-JuicerJournalOwner { $script:OwnerMutating = [bool]$script:OwnerSync.Mutating; throw 'diario ocupado' }
        $script:OwnerSync = @{ Mutating = $false }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Extras } $OwnerSync @{}
        Should -Invoke -ModuleName WinJuicer Update-JuicerJournalOwner -Times 1 -Exactly
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerPacerPending -Times 1 -Exactly
        $OwnerMutating | Should -BeTrue
        $OwnerSync.Mutating | Should -BeFalse
        $r.Shield.Active | Should -BeFalse
    }

    It 'lo que quedó esperando a que se reinicie se sabe al abrir, y sólo pregunta cuándo arrancó Windows si hay algo que lo pide' {
        $states = @{ 'juegos.hags' = @{ State = 'Aplicado'; Inverse = $null } }
        $journal = New-Object System.Collections.ArrayList
        [void]$journal.Add(@{ Id = 'juegos.modo'; Title = 'Modo juego'; Reboot = 'No'; AppliedAt = '2026-01-02T10:00:00'; Actions = @() })
        Mock -ModuleName WinJuicer Get-CimInstance { [pscustomobject]@{ LastBootUpTime = [datetime]'2026-01-01T08:00:00' } } -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' }
        (Get-JuicerGuiRebootWaiting -Journal $journal -States $states).Count | Should -Be 0
        (Get-JuicerGuiRebootWaiting -Journal $null -States $states).Count | Should -Be 0
        Should -Invoke -ModuleName WinJuicer Get-CimInstance -Times 0 -Exactly
        [void]$journal.Add(@{ Id = 'juegos.hags'; Title = 'Programación de la GPU'; Reboot = 'Reinicio'; AppliedAt = '2026-01-02T10:00:00'; Actions = @() })
        $waiting = Get-JuicerGuiRebootWaiting -Journal $journal -States $states
        @($waiting.Keys) | Should -Be @('juegos.hags')
        (Get-JuicerGuiRebootNeed $waiting).Note | Should -Be 'Reinicia para completar 1 cambio'
        # Windows does not say when it started: nothing is announced.
        Mock -ModuleName WinJuicer Get-CimInstance { throw 'sin WMI' } -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' }
        (Get-JuicerGuiRebootWaiting -Journal $journal -States $states).Count | Should -Be 0
    }

    It 'la primera lectura trae lo que espera un reinicio y con qué cuenta se está, y apunta cuánto ha tardado' {
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Cpu = @{}; Gpus = @(); Modules = @() } }
        Mock -ModuleName WinJuicer Get-JuicerAdvice { @{} }
        Mock -ModuleName WinJuicer Get-JuicerGuiSnapshot { @{ States = @{ a = @{ State = 'Aplicado' } }; Dns = @(); Changes = @{}; Drift = @() } }
        Mock -ModuleName WinJuicer Get-JuicerGuiRebootWaiting { @{ a = @{ Kind = 'Reinicio'; Id = 'a'; Undone = $false; Title = "$($Journal.Count) y $($States.Count)" } } }
        Mock -ModuleName WinJuicer Get-JuicerAccountReason { 'Es de otra cuenta.' }
        Mock -ModuleName WinJuicer Complete-JuicerReadTiming { $script:Timed = @($HardwareSec, $TweaksSec) }
        $script:Timed = @()
        $script:NoChanges = New-Object System.Collections.ArrayList
        Mock -ModuleName WinJuicer Read-JuicerJournal { , $script:NoChanges }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Init } @{ Status = '' } @{}
        $r.RebootWaiting['a'].Title | Should -Be '0 y 1'
        $r.AccountReason | Should -Be 'Es de otra cuenta.'
        $Timed.Count | Should -Be 2
        $Timed[0] | Should -BeGreaterOrEqual 0
        # A journal that cannot be read: nothing to say, and the window opens.
        Mock -ModuleName WinJuicer Read-JuicerJournal { throw 'dañado' }
        Mock -ModuleName WinJuicer Get-JuicerGuiRebootWaiting { if ($null -ne $Journal) { throw 'no había diario' }; @{} }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Init } @{ Status = '' } @{}
        $r.JournalError | Should -BeLike '*dañado*'
        $r.RebootWaiting.Count | Should -Be 0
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

    It 'al aplicar va diciendo por cuál va y cuántos son' {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Get-JuicerGuiSnapshot { @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() } }
        Mock -ModuleName WinJuicer Invoke-JuicerTweak {
            $script:Seen += "$($script:Sync.Step) de $($script:Sync.Steps)"
            @{ Id = $Tweak.Id; Title = $Tweak.Title; Outcome = 'Aplicado'; Message = ''; Reboot = 'No'; Changes = @() }
        }
        $null = & $Wj { param($Sync, $A) & $script:GuiWork.Run } $Sync @{ Ids = @('ui.carpetas', 'juegos.modo') }
        $Seen | Should -Be @('1 de 2', '2 de 2')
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

    It 'sólo promete «Deshacer» para lo que está ahí: <Work> <Case>' -ForEach @(
        @{ Work = 'Run'; Case = 'aplicando'; Arguments = @{ Ids = @('a') }; Says = 'Lo que ya se hubiera aplicado está en «Deshacer».' }
        @{ Work = 'Run'; Case = 'deshaciendo'; Arguments = @{ Undo = @('a') }; Says = 'Lo que no se haya podido deshacer sigue en «Deshacer».' }
        @{ Work = 'Startup'; Case = 'cambiando uno'; Arguments = @{ Program = @{ Id = 'x' } }; Says = 'Lo que ya se hubiera aplicado está en «Deshacer».' }
        @{ Work = 'Startup'; Case = 'leyendo'; Arguments = @{}; Says = '' }
        @{ Work = 'Shield'; Case = 'activándola'; Arguments = @{ Do = 'x' }; Says = 'Lo que ya estuviera puesto de la protección sigue puesto.' }
        @{ Work = 'NvRestore'; Case = 'restaurando'; Arguments = @{ Path = 'x' }; Says = 'Puede haber quedado a medias: vuelve a restaurar la copia.' }
        @{ Work = 'Uninstall'; Case = 'quitándolo'; Arguments = @{ Keep = $true }; Says = 'Lo que no se haya quitado sigue ahí: vuelve a intentarlo.' }
        @{ Work = 'Upkeep'; Case = 'encendiéndolo'; Arguments = @{ On = $true }; Says = '' }
        @{ Work = 'ForgetApp'; Case = 'olvidando'; Arguments = @{ Ids = @('app:x') }; Says = '' }
    ) {
        Get-JuicerGuiBrokenText $Work $Arguments | Should -Be $Says
        $text = Format-JuicerGuiFailure 'Haciendo algo…' $Work $Arguments 'x'
        if ($Says) { $text | Should -BeLike "*$Says*" } else { $text | Should -Not -BeLike '*«Deshacer»*' }
    }

    It 'cada tarea que cambia algo dice si lo suyo se deshace, o está aquí apuntado que no hay nada que decir' {
        # Tasks, settings of Win Juicer's own, notes: none of them goes through the journal, and there is no
        # sentence that is always true of them. A new one has to be put in one of the three places.
        $silent = 'CopyUpdate', 'TasksOff', 'ForgetApp', 'Restore', 'Explorer', 'Upkeep', 'MonitorMode', 'MonitorOled', 'FineTune', 'NetState'
        $all = & $Wj { @{ Writes = $script:GuiWorkWrites; Undoable = @($script:GuiWorkUndoable); Broken = @($script:GuiWorkBroken.Keys) } }
        $changes = @($all.Writes.Keys | Where-Object { $all.Writes[$_] })
        $known = @($all.Undoable) + @($all.Broken) + $silent
        @($changes | Where-Object { $known -notcontains $_ }) | Should -BeNullOrEmpty
        @($known | Where-Object { $changes -notcontains $_ }) | Should -BeNullOrEmpty
        @($known | Group-Object | Where-Object { $_.Count -gt 1 }) | Should -BeNullOrEmpty
    }

    It 'un error de la propia ventana no manda a «Deshacer» si no se estaba aplicando nada' {
        Format-JuicerGuiCrash 'se rompió' $null | Should -Be "Algo ha fallado: se rompió`n`nLos detalles están en el archivo registro.log."
        Format-JuicerGuiCrash 'se rompió' @{ Work = 'Startup'; Arguments = @{} } | Should -Not -BeLike '*«Deshacer»*'
        Format-JuicerGuiCrash 'se rompió' @{ Work = 'Run'; Arguments = @{ Ids = @('a') } } | Should -BeLike '*queda en «Deshacer».*registro.log.'
    }

    It 'con los permisos de otra cuenta dice eso, y no que algo se haya roto' {
        [void](Set-FakeGui @{ AccountReason = 'Es cosa de tu usuario.' })
        try {
            Format-JuicerGuiFailure 'Activando el mantenimiento…' 'Upkeep' @{ On = $true } 'Excepción al llamar a "EndInvoke": "Es cosa de tu usuario."' | Should -Be "No se puede desde aquí`n`nEs cosa de tu usuario."
            Format-JuicerGuiFailure 'Activando el mantenimiento…' 'Upkeep' @{ On = $true } 'Acceso denegado' | Should -BeLike 'No se pudo terminar*Acceso denegado*'
        } finally {
            & $Wj { $script:Gui = $null }
        }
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

Describe 'Ventana: lo que dice es lo que ha pasado' {
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'Empezar sólo dice que está todo aplicado si ha podido leerlo todo' {
        $tweaks = @(@{ Id = 'a'; Level = 1; Title = 'Uno' }, @{ Id = 'b'; Level = 2; Title = 'Dos' }, @{ Id = 'c'; Level = 1; Title = 'Tres' }, @{ Id = 'd'; Level = 0; Title = 'Cuatro' })
        $advice = @{ a = @{ Verdict = 'Recomendado' }; b = @{ Verdict = 'Recomendado' }; c = @{ Verdict = 'Opcional' }; d = @{ Verdict = 'Recomendado' } }
        # What is not recommended here, and the preferences, do not count.
        $states = @{ a = @{ State = 'Aplicado' }; b = @{ State = 'NoAplica' }; c = @{ State = 'Error' }; d = @{ State = 'Error' } }
        $say = Get-JuicerGuiNothingLeft $tweaks $states $advice
        $say.All | Should -BeTrue
        $say.Text | Should -Be 'Ya tienes aplicado todo lo que conviene a tu equipo.'
        $states.b.State = 'Error'
        $say = Get-JuicerGuiNothingLeft $tweaks $states $advice
        $say.All | Should -BeFalse
        $say.Text | Should -BeLike 'No se ha podido leer cómo está «Dos».*lo demás ya está aplicado.'
        $states.Remove('a')
        (Get-JuicerGuiNothingLeft $tweaks $states $advice).Text | Should -BeLike 'No se ha podido leer cómo están 2 ajustes que convienen*'
        $say = Get-JuicerGuiNothingLeft $tweaks $states @{}
        $say.All | Should -BeFalse
        $say.Text | Should -BeLike 'No se ha podido saber qué conviene*'
    }

    It 'con otra cuenta, lo que es de tu usuario no cuenta como aplicado' {
        $tweaks = @(@{ Id = 'a'; Level = 1; Title = 'Uno' }, @{ Id = 'b'; Level = 1; Title = 'Dos' }, @{ Id = 'c'; Level = 1; Title = 'Tres' })
        $advice = @{ a = @{ Verdict = 'Recomendado' }; b = @{ Verdict = 'Recomendado' }; c = @{ Verdict = 'Recomendado' } }
        $states = @{ a = @{ State = 'Aplicado' }; b = @{ State = 'NoAplica'; Reason = 'Es de otra cuenta.' }; c = @{ State = 'NoAplica'; Reason = 'Tu equipo no lo tiene.' } }
        [void](Set-FakeGui @{ AccountReason = 'Es de otra cuenta.' })
        $say = Get-JuicerGuiNothingLeft $tweaks $states $advice
        $say.All | Should -BeFalse
        $say.Text | Should -Be 'Desde aquí no queda nada por aplicar. Otro ajuste que conviene es cosa de tu usuario, y Win Juicer está abierto con otra cuenta.'
        $states.c.Reason = 'Es de otra cuenta.'
        (Get-JuicerGuiNothingLeft $tweaks $states $advice).Text | Should -BeLike '*Otros 2 ajustes que convienen son cosa de tu usuario*'
        [void](Set-FakeGui @{ AccountReason = '' })
        (Get-JuicerGuiNothingLeft $tweaks $states $advice).All | Should -BeTrue
    }

    It 'cerrar una pregunta de Win Juicer no es volver de Windows: no mira nada por delante de lo que se ha contestado' {
        $script:Looked = 0
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Looked++ }
        # The main window comes to the front while its own question is closing.
        $question = New-Object psobject
        $question | Add-Member ScriptMethod ShowDialog { Update-JuicerGuiReadyOnReturn; $true }
        $gui = Set-FakeGui @{ Ready = $true; ReadyAsk = $true; ReadyLines = @(); ReadyAt = [DateTime]::UtcNow }
        Wait-JuicerGuiDialog $question | Should -BeTrue
        $Looked | Should -Be 0
        $gui.ReadyAsk | Should -BeTrue -Because 'lo que se abrió en Configuración sigue por mirar'
        $broken = New-Object psobject
        $broken | Add-Member ScriptMethod ShowDialog { throw 'no se abre' }
        { Wait-JuicerGuiDialog $broken } | Should -Throw
        Update-JuicerGuiReadyOnReturn
        $Looked | Should -Be 1 -Because 'después, volver a la ventana cuenta otra vez'
        # Before there is a window, or after it.
        & $Wj { $script:Gui = $null }
        Wait-JuicerGuiDialog $question | Should -BeTrue
        # Every question of ours goes through there: the only one left on its own is the main window.
        $text = Get-Content -LiteralPath (Join-Path $Root 'src/Gui.ps1') -Raw -Encoding UTF8
        [regex]::Matches($text, '\$win\.ShowDialog\(\)').Count | Should -Be 1
    }

    It 'pulsar varias veces «Volver a mirar» con algo en marcha lo pide una vez' {
        $gui = Set-FakeGui @{ Task = (New-Running 'Audit') }
        foreach ($i in 1..3) { Start-JuicerGuiReady @{ Asked = $true } }
        @($gui.Queue | ForEach-Object { $_.Work }) | Should -Be @('Ready')
    }

    It 'la página de un juego no dice «Hecho» si no se ha hecho' {
        $again = 'se aplica solo cada vez que abras el juego'
        $wait = 'al cerrarlo, si esta ventana sigue abierta.'
        $cases = @(
            @{ Do = 'PacerOn'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Aplicado' }); Want = "Hecho: $again." }
            @{ Do = 'PacerOn'; Engine = 'rtss'; Res = @(@{ Outcome = 'Aplicado' }); Want = "Hecho: $again, con RivaTuner abierto." }
            @{ Do = 'GpuOn'; Engine = 'rtss'; Res = @(@{ Outcome = 'Aplicado' }); Want = "Hecho: $again." }
            @{ Do = 'Optimizar'; Engine = 'nvidia'; Res = @(@{ Outcome = 'YaEstaba' }); Want = "Ya estaba así: $again." }
            @{ Do = 'Quitar'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Deshecho' }); Want = 'Quitado lo que Win Juicer puso en este juego.' }
            @{ Do = 'Quitar'; Engine = 'nvidia'; Res = @(); Want = 'Ya no hay nada de Win Juicer que quitar.' }
            @{ Do = 'PacerOff'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Deshecho' }); Want = 'Frame pacer quitado de este juego.' }
            @{ Do = 'PacerOff'; Engine = 'nvidia'; Res = @(); Want = 'Este juego no tiene frame pacer.' }
            @{ Do = 'GpuOff'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Deshecho' }); Want = 'Quitado: la gráfica de este juego vuelve a como estaba.' }
            @{ Do = 'PrioOff'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Deshecho' }); Want = 'Quitado: la prioridad de este juego vuelve a como estaba.' }
            @{ Do = 'Ocultar'; Engine = 'nvidia'; Res = @(); Want = 'Oculto: está en «Mostrar ocultos», en Juegos.' }
            @{ Do = 'Mostrar'; Engine = 'nvidia'; Res = @(); Want = 'Este juego vuelve a salir en Juegos.' }
            @{ Do = 'Exe'; Engine = 'nvidia'; Res = @(); Want = 'Guardado: Win Juicer usará ese .exe para este juego.' }
            @{ Do = 'Prioridad'; Engine = 'nvidia'; Res = @(); Want = 'Guardado: se usará cuando se le ponga un ritmo a este juego.' }
            @{ Do = 'PacerOn'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Pendiente' }); Want = "El juego está abierto: el cambio se aplicará $wait" }
            @{ Do = 'PacerOff'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Pendiente' }); Want = "El juego está abierto: el frame pacer se quitará $wait" }
            @{ Do = 'PacerOn'; Engine = 'rtss'; Res = @(@{ Outcome = 'NoAplica'; Message = 'Tiene antitrampas.' }); Want = 'No se ha cambiado nada. Tiene antitrampas.' }
            @{ Do = 'Fps'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Error'; Message = 'Acceso denegado.' }); Want = 'No se ha podido. Acceso denegado.' }
            @{ Do = 'Fps'; Engine = 'nvidia'; Res = @(@{ Outcome = 'NoSeMantuvo'; Message = 'El driver puso otro.' }); Want = 'El cambio no se ha quedado puesto. El driver puso otro.' }
            @{ Do = 'Optimizar'; Engine = 'nvidia'; Res = @(@{ Outcome = 'Aplicado' }, @{ Outcome = 'Error'; Message = 'Sin permiso.' }); Want = 'Hecho sólo en parte. Sin permiso.' }
        )
        foreach ($t in $cases) { Format-JuicerGuiGameDone $t.Do $t.Res $t.Engine | Should -Be $t.Want -Because "$($t.Do), $($t.Engine), $(@($t.Res | ForEach-Object { $_.Outcome }) -join '+')" }
    }

    It 'cambiar la prioridad con el juego abierto dice que se ha perdido su calibración' {
        $fake = New-FakeMachine
        $fake.Backend.State.FpsBackend = 'nvidia'
        Mock -ModuleName WinJuicer Get-JuicerMainGpuVendor { 'NVIDIA' }
        $screen = @{
            Display = [pscustomobject]@{ Monitor = 'X'; MonitorId = 'X'; Hz = 180; MaxHz = 180; ExactHz = 180.0; Primary = $true; RefreshRates = @(60, 180) }
            Info = @{ Brand = 'ASUS'; Name = 'X' }; Vrr = @{ Min = 48; Max = 180; Kind = 'FreeSync'; Trusted = $true }
        }
        try {
            (Add-JuicerFpsLimit 'calibrado.exe' 0 $screen).Outcome | Should -Be 'Aplicado'
            $pacer = Read-JuicerPacer
            Set-JuicerCalibrationEntry $pacer 'calibrado.exe' 'firma' @{ Fps = 150; Why = 'x'; Signature = 'firma'; Date = '2026-01-01T10:00:00' }
            Save-JuicerPacer $pacer
            [void]$fake.Backend.State.Running.Add('calibrado.exe')
            $res = @(Set-JuicerPacerPriority 'calibrado.exe' 'Latencia' $screen)
            $res[0].Outcome | Should -Be 'Pendiente'
            # The words it looks for are the limiter's: if they change there, this says so.
            Format-JuicerGuiGameDone 'Prioridad' $res 'nvidia' | Should -BeLike 'El juego está abierto:*al cerrarlo, si esta ventana sigue abierta. Se ha borrado su calibración: vuelve a calibrar.'
        } finally {
            Remove-Item -LiteralPath (Get-JuicerPacerPath), (Get-JuicerJournalPath) -Force -ErrorAction SilentlyContinue
        }
    }

    It 'varios juegos a la vez: cuenta los que cambian, los que esperan y los que no, con su motivo' {
        $words = @{ Did = 'Juegos optimizados'; Same = 'Ya estaban optimizados'; None = 'No hay juegos.' }
        Format-JuicerGuiGamesDone @() @words | Should -Be 'No hay juegos.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'YaEstaba' }) @words | Should -Be 'Ya estaban optimizados: se aplica solo cada vez que abras esos juegos.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'Aplicado' }, @{ Outcome = 'YaEstaba' }) @words | Should -Be 'Juegos optimizados (1 cambio): se aplica solo cada vez que abras esos juegos.'
        $refused = @{ Outcome = 'NoAplica'; Message = 'Tiene antitrampas.' }
        # None of them changed: not a word about «optimizados».
        Format-JuicerGuiGamesDone @($refused, $refused.Clone()) @words | Should -Be 'No se ha cambiado nada. Tiene antitrampas.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'Aplicado' }, $refused) @words | Should -BeLike 'Juegos optimizados (1 cambio): *1 cambio no se ha hecho. Tiene antitrampas.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'Error'; Message = 'A.' }, @{ Outcome = 'NoSeMantuvo'; Message = 'B.' }) @words | Should -Be 'No se ha cambiado nada.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'Pendiente' }) @words | Should -Be '1 juego abierto: el cambio se aplicará al cerrarlo, si esta ventana sigue abierta.'
        Format-JuicerGuiGamesDone @(@{ Outcome = 'Pendiente' }, @{ Outcome = 'Pendiente' }) @words | Should -Be '2 juegos abiertos: el cambio se aplicará al cerrarlos, si esta ventana sigue abierta.'
    }

    It 'una calibración que no se ha podido poner no se da por puesta' {
        $good = Format-JuicerGuiCalibrated @{ Outcome = 'Aplicado'; Title = 'x'; Detail = '' } 150
        $good.Ok | Should -BeTrue
        $good.Text | Should -BeLike 'Ritmo aplicado: 150 FPS.*'
        $later = Format-JuicerGuiCalibrated @{ Outcome = 'Pendiente'; Title = 'x'; Detail = '' } 150
        $later.Ok | Should -BeTrue
        $later.Text | Should -Not -BeLike '*Ritmo aplicado*'
        $later.Status | Should -BeLike '*al cerrar el juego, si esta ventana sigue abierta.'
        foreach ($outcome in 'NoAplica', 'Error', 'NoSeMantuvo', '') {
            $bad = Format-JuicerGuiCalibrated @{ Outcome = $outcome; Title = 'No se ha podido poner'; Detail = 'Tiene antitrampas.' } 150
            $bad.Ok | Should -BeFalse -Because "«$outcome»"
            $bad.Kind | Should -Be 'Warning'
            $bad.Status | Should -Be 'No se ha podido poner.'
            $bad.Text | Should -BeLike 'No se ha podido poner.*Tiene antitrampas.'
        }
    }

    It 'optimizar todos los juegos dice cómo lo hace el motor que hay' {
        $driver = Format-JuicerGuiOptimizeAllConfirm 3 'nvidia'
        $driver | Should -BeLike 'A tus 3 juegos:*sin inyectar nada en él*¿Seguir?'
        $riva = Format-JuicerGuiOptimizeAllConfirm 1 'rtss'
        $riva | Should -BeLike 'A tu juego:*enganche de RivaTuner, que tiene que estar abierto*antitrampas se dejan como están*'
        $riva | Should -Not -BeLike '*sin inyectar*'
        Format-JuicerGuiOptimizeAllConfirm 2 '' | Should -Not -BeLike '*inyectar*'
    }

    It 'lo que esperaba a que se cerrara el juego y no se ha podido poner también se dice' {
        [void](Set-FakeGui)
        Mock -ModuleName WinJuicer Show-JuicerGuiGallery { $null }
        Mock -ModuleName WinJuicer Show-JuicerGuiLimiter { $null }
        Mock -ModuleName WinJuicer Show-JuicerGuiUndo { $null }
        Mock -ModuleName WinJuicer Update-JuicerGuiPendingWatch { $null }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        Mock -ModuleName WinJuicer Set-JuicerGuiStatus { $script:PendingSaid = [string]$Text }
        $script:PendingSaid = ''
        Complete-JuicerGuiPending @{ Games = @(); Limiter = @{}; Pending = @(); Results = @(@{ Title = 'Frame pacer: a.exe'; Outcome = 'NoAplica'; Message = 'Tiene antitrampas.' }) }
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Kind -eq 'Warning' -and $Text -eq 'Frame pacer: a.exe: Tiene antitrampas.' }
        $PendingSaid | Should -Be ''
        Complete-JuicerGuiPending @{ Games = @(); Limiter = @{}; Pending = @(); Results = @(@{ Title = 'Frame pacer: a.exe'; Outcome = 'Deshecho'; Message = '' }, @{ Title = 'Frame pacer: a.exe'; Outcome = 'Aplicado'; Message = '' }, @{ Title = 'Frame pacer: b.exe'; Outcome = 'Deshecho'; Message = '' }) }
        $PendingSaid | Should -Be 'Juego cerrado. Puesto: Frame pacer: a.exe. Quitado: Frame pacer: b.exe.'
    }

    It 'al abrirse, un cambio que al final no se ha hecho se dice con su motivo' {
        $script:M = New-FakeMachine
        $script:Said = @()
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { if ($Work -eq 'Extras') { & $Done @{ User = $null; Shield = $null; Pending = @(); GameFixes = @(@{ Title = 'Frame pacer: a.exe'; Outcome = 'NoAplica'; Message = 'Tiene antitrampas.' }) } } }
        Mock -ModuleName WinJuicer Update-JuicerGuiPendingWatch { $null }
        Mock -ModuleName WinJuicer Set-JuicerGuiStatus { $script:Said += [string]$Text }
        [void](Set-FakeGui)
        Start-JuicerGuiBackground -NoReading
        $Said | Should -Be @('Frame pacer: a.exe. Tiene antitrampas.')
    }
}

Describe 'Ventana: sus textos no prometen de más' {
    BeforeAll { $script:GuiText = [IO.File]::ReadAllText((Join-Path $Root 'src/Gui.ps1')) }

    It 'no dice «<_>»' -ForEach @(
        'sin que nada vaya más lento', 'sólo borran lo que Windows regenera', 'sólo borra lo que Windows regenera', 'Todo lo que hace Win Juicer se puede deshacer',
        'Todo lo que haga Win Juicer se podrá deshacer', 'todo se puede deshacer', 'todo lo que tenga versión nueva', 'en cuanto lo cierres', 'ábrelo una vez', 'Win Juicer lo activa solo si un juego falla'
    ) { $GuiText.Contains($_) | Should -BeFalse }

    It 'lo que no se puede deshacer se dice donde se habla de deshacer, y dónde aplica cada cosa' {
        $xaml = & $Wj { $script:GuiXaml }
        $note = { param([string]$Name) [regex]::Match($xaml, "x:Name=""$Name""[^>]* Text=""([^""]+)""").Groups[1].Value }
        & $note 'HomeUndoNote' | Should -BeLike '*la protección contra contenido adulto y el Mantenimiento, no.'
        & $note 'HomeAuditNote' | Should -BeLike '*frenazos del procesador*'
        # Scheduled tasks and services are not Task Manager's switch.
        $xaml | Should -BeLike '*mismo interruptor del Administrador de tareas; las tareas programadas se desactivan y los servicios pasan a manual*'
    }
}

Describe 'Ventana: lo que se pierde se dice antes' {
    It 'quitar una app: lo que guarda dentro, y Notas rápidas con sus notas' {
        $app = { param([string]$Name, [string]$Title, [string]$Need = '', [string]$Gone = '') @{ Name = $Name; Title = $Title; Need = $Need; Retired = $Gone } }
        $ask = Format-JuicerGuiRemoveConfirm @((& $app 'Microsoft.WindowsAlarms' 'Reloj y alarmas')) @('OneDrive')
        $ask.Kind | Should -Be 'Question'
        $ask.Text | Should -BeLike 'Se quitará:*· Reloj y alarmas*· OneDrive*Se borra también lo que guarda dentro.*reinstala vacía, y sólo en tu cuenta.*¿Seguir?'
        $ask = Format-JuicerGuiRemoveConfirm @((& $app 'Microsoft.MicrosoftStickyNotes' 'Notas rápidas'))
        $ask.Kind | Should -Be 'Warning'
        $ask.Text | Should -BeLike '*tus notas se pierden para siempre*'
        $ask = Format-JuicerGuiRemoveConfirm @((& $app 'Microsoft.WindowsMaps' 'Mapas' '' 'Ya no está en la Tienda.'), (& $app 'Microsoft.GamingApp' 'App Xbox' 'Tienes juegos de Game Pass.'))
        $ask.Kind | Should -Be 'Warning'
        $ask.Text | Should -BeLike '*Tu equipo las usa:*App Xbox: Tienes juegos*no se puedan volver a instalar:*Mapas: Ya no está*'
        # Only OneDrive, which is not a Store app: nothing about an empty app.
        (Format-JuicerGuiRemoveConfirm @() @('OneDrive')).Text | Should -Not -BeLike '*vacía*'
    }

    It 'importar: lo que se queda fuera se nombra con su motivo, y también lo que borra quitar una app' {
        $states = @{
            'pref.a' = @{ State = 'NoAplica'; Reason = 'Sólo en Windows 11.'; Inverse = 'NoAplica'; InverseReason = 'Sólo en Windows 11.' }
            'pref.b' = @{ State = 'Pendiente'; Reason = ''; Inverse = 'Error'; InverseReason = 'Acceso denegado.' }
            'pref.c' = @{ State = 'Pendiente'; Reason = ''; Inverse = 'Aplicado'; InverseReason = '' }
        }
        $out = @(Get-JuicerGuiImportLeftOut @{ 'pref.a' = $true; 'pref.b' = $false; 'pref.c' = $true; 'pref.d' = $true } $states)
        @($out | ForEach-Object { "$($_.Id) $($_.State) $($_.Reason)" }) | Should -Be @('pref.a NoAplica Sólo en Windows 11.', 'pref.b Error Acceso denegado.')
        $config = @{ Tweaks = @('juegos.modo'); Toggles = @{}; Apps = @('Microsoft.MicrosoftStickyNotes'); Dns = ''; Unknown = @() }
        $ask = Format-JuicerGuiImportConfirm $config $out
        $ask.Kind | Should -Be 'Warning'
        $ask.Text | Should -BeLike '*tus notas se pierden para siempre*Se queda fuera:*pref.a: no aplica en este equipo. Sólo en Windows 11.*pref.b: no se ha podido leer cómo está.*'
        Format-JuicerGuiImportConfirm @{ Tweaks = @('juegos.modo'); Toggles = @{}; Apps = @(); Dns = ''; Unknown = @() } | ForEach-Object { $_.Text } | Should -Not -BeLike '*Se queda fuera*'
    }

    It 'el estado de cada preferencia trae el porqué de su contrario' {
        $script:M = New-FakeMachine
        Mock -ModuleName WinJuicer Get-JuicerTweakState { if ([string]$Tweak.Id -like '*!') { @{ State = 'Error'; Reason = 'No se lee.' } } else { @{ State = 'Pendiente'; Reason = '' } } }
        $snap = Get-JuicerGuiSnapshot -SkipChanges
        $snap.States['pref.extensiones'].Inverse | Should -Be 'Error'
        $snap.States['pref.extensiones'].InverseReason | Should -Be 'No se lee.'
    }
}

Describe 'Ventana: la protección dice lo que ha comprobado' {
    BeforeEach {
        $script:M = New-FakeMachine
        $script:ShieldSaid = @()
        Mock -ModuleName WinJuicer Show-JuicerGuiShield { $null }
        Mock -ModuleName WinJuicer Show-JuicerGuiPowerAndDns { $null }
        Mock -ModuleName WinJuicer Set-JuicerGuiStatus { $script:ShieldSaid += "estado: $Text" }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { $script:ShieldSaid += "$(if ($Kind) { $Kind } else { 'Information' }): $Text"; 'OK' }
        [void](Set-FakeGui)
    }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'si no ha podido hacer la prueba no dice que funciona' {
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { & $Done @{ Checks = $script:ShieldChecks } }
        $script:ShieldChecks = @(@{ Key = 'Dns'; Ok = $true; Title = 'DNS puesto'; Detail = '' }, @{ Key = 'Prueba'; Ok = $null; Title = 'Sin conexión'; Detail = '' })
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[0] | Should -BeLike 'Warning: No se ha podido comprobar si la protección funciona*✓ DNS puesto*? Sin conexión*sigue puesta*'
        $ShieldSaid[1] | Should -Be 'estado: No se ha podido comprobar si la protección funciona.'
        $script:ShieldSaid = @()
        $script:ShieldChecks[1].Ok = $true
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[0] | Should -BeLike 'Information: La protección funciona*'
        $script:ShieldSaid = @()
        $script:ShieldChecks[1].Ok = $false
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[0] | Should -BeLike 'Warning: La protección tiene 1 problema*'
    }

    It 'comprobar cuenta cada pieza, y si es la red la que no deja, lo dice al final' {
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { & $Done @{ Checks = $script:ShieldChecks } }
        $script:ShieldChecks = @(
            @{ Key = 'Dns'; Ok = $null; Title = 'Esta red contesta en lugar del filtro'; Detail = 'Prueba con otra red.'; End = 'La protección sigue puesta. Aquí manda la red.' }
            @{ Key = 'Piezas'; Ok = $true; Title = 'Navegadores y cortafuegos en su sitio'; Detail = '' }
        )
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[0] | Should -Be "Warning: No se ha podido comprobar si la protección funciona`n`n? Esta red contesta en lugar del filtro`n    Prueba con otra red.`n`n✓ Navegadores y cortafuegos en su sitio`n`nLa protección sigue puesta. Aquí manda la red."
        # A piece that is missing is a problem, and it is said in its line.
        $script:ShieldChecks[1].Ok = $false
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[2] | Should -BeLike 'Warning: La protección tiene 1 problema*✗ Navegadores y cortafuegos en su sitio*'
    }

    It 'lo del cortafuegos es lo que hace cada nivel' {
        $rules = @('Cortafuegos: una', 'Cortafuegos: dos', 'Cortafuegos: tres')
        Complete-JuicerGuiShieldTask @{ Info = @{ Active = $true; Level = 1 }; Fixed = $rules } 'Protección activada'
        $ShieldSaid[0] | Should -BeLike '*3 reglas (los DNS públicos sin filtro no responden, ni cifrados)*'
        $script:ShieldSaid = @()
        Complete-JuicerGuiShieldTask @{ Info = @{ Active = $true; Level = 2 }; Fixed = $rules } 'Protección activada'
        $ShieldSaid[0] | Should -BeLike '*3 reglas (el DNS no puede salir del filtro, ni cifrado)*'
    }

    It 'bloquear una web dice qué nombres se bloquean, antes de que digas que sí' {
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:ShieldSaid += "$Text"; $false }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'no se ha dicho que sí' }
        & $Wj { $script:Gui.Shield = @{ Active = $true } }
        Invoke-JuicerGuiShieldBlock 'ejemplo.com'
        $ShieldSaid[0] | Should -BeLike '¿Bloquear ejemplo.com en todo el equipo? No se podrá desbloquear*Se bloquean ejemplo.com y www.ejemplo.com.*m.ejemplo.com*Es para siempre.'
        # Said, and said once.
        [regex]::Matches($ShieldSaid[0], 'para siempre').Count | Should -Be 1
        # X closes its other addresses too: nothing to add.
        Invoke-JuicerGuiShieldBlock 'X'
        $ShieldSaid[1] | Should -BeLike '¿Bloquear X*, para siempre?*'
        $ShieldSaid[1] | Should -Not -BeLike '*añádelas*'
    }

    It 'un enlace que da rodeos bloquea la web a la que lleva, y lo que abre medio internet avisa antes' {
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:ShieldSaid += "$Text"; $false }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'no se ha dicho que sí' }
        & $Wj { $script:Gui.Shield = @{ Active = $true } }
        Invoke-JuicerGuiShieldBlock 'https://www.google.com/url?q=https://ejemplo.com/pagina&sa=D'
        $ShieldSaid[0] | Should -BeLike '¿Bloquear ejemplo.com en todo el equipo?*'
        Invoke-JuicerGuiShieldBlock 'google.com'
        $ShieldSaid[1] | Should -BeLike '¿Bloquear google.com*ATENCIÓN*'
    }

    It 'lo que dice al acabar de bloquear: <Added>' -ForEach @(
        @{ Added = @('ejemplo.com', 'www.ejemplo.com', '*.ejemplo.com'); Says = 'Bloqueada para siempre.' }
        @{ Added = @('*.ejemplo.com'); Says = 'Ya estaba bloqueada; ahora, entera en los navegadores.' }, @{ Added = @(); Says = 'Ya estaba bloqueada.' }
    ) {
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $true }
        $script:New = $Added
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:ShieldSaid += "$Work $($Arguments.Block -join ',')"; & $Done @{ Info = @{ Active = $true }; Added = $script:New } }
        & $Wj { $script:Gui.Shield = @{ Active = $true } }
        Invoke-JuicerGuiShieldBlock ' ejemplo.com '
        $ShieldSaid | Should -Be @('Shield ejemplo.com', "estado: $Says")
    }

    Context 'antes de activarla o subirla' {
        BeforeEach {
            $script:Answers = New-Object System.Collections.Queue
            $script:Items = @()
            $script:Stop = $false
            $script:Found = $false
            $script:Started = @()
            Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:ShieldSaid += "$(if ($Kind) { $Kind } else { 'Question' })|$YesText|$NoText|$Text"; [bool]$script:Answers.Dequeue() }
            Mock -ModuleName WinJuicer Start-JuicerGuiTask {
                $script:Started += "$Work $($Arguments.Level)"
                if ($script:Found) { & $Wj { $script:Gui.Shield = @{ Active = $true; Level = 1 } } }
                if ($Work -eq 'ShieldPreflight') { & $Done @{ Preflight = @{ Stop = $script:Stop; Items = $script:Items }; Level = $Arguments.Level; Up = $Arguments.Up } }
            }
        }

        It 'mira la red, y si no hay nada que decir no lo dice' {
            foreach ($a in $true, $true) { $Answers.Enqueue($a) }
            Invoke-JuicerGuiShieldOn 2
            $Started | Should -Be @('ShieldPreflight 2', 'Shield 2')
            $ShieldSaid[0] | Should -BeLike 'Question|Activar…||Protección contra contenido adulto*Estricta*Es para siempre*¿Activarla?'
            $ShieldSaid[0] | Should -Not -BeLike '*red deja*'
            $ShieldSaid[1] | Should -BeLike 'Warning|Activar para siempre||Última confirmación*, estricta, para siempre*'
        }

        It 'donde el filtro no sale, lo de no hacerlo es lo primero, y con un no aquí no se activa nada' {
            $script:Stop = $true
            $script:Items = @(@{ Key = 'Red'; Text = 'Esta red no deja salir al DNS del filtro.' }, @{ Key = 'Empresa'; Text = 'Este PC parece de una empresa.' })
            $Answers.Enqueue($false)
            Invoke-JuicerGuiShieldOn 1
            $Started | Should -Be @('ShieldPreflight 1')
            $ShieldSaid.Count | Should -Be 1
            $ShieldSaid[0] | Should -BeLike 'Warning|Activar igualmente…|Ahora no|Protección contra contenido adulto*Esta red no deja*de una empresa*Equilibrada*¿Activarla?'
        }

        It 'subirla lleva las mismas, y con la estricta puesta ya no hay nada que subir' {
            & $Wj { $script:Gui.Shield = @{ Active = $true; Level = 1 } }
            $script:Stop = $true
            $script:Items = @(@{ Key = 'Red'; Text = 'Esta red no deja salir al DNS del filtro.' })
            foreach ($a in $true, $true) { $Answers.Enqueue($a) }
            Invoke-JuicerGuiShieldUp
            $Started | Should -Be @('ShieldPreflight 2', 'Shield 2')
            $ShieldSaid[0] | Should -BeLike 'Warning|Pasar igualmente…|Ahora no|Pasar a la estricta*Esta red no deja*¿Pasar a la estricta?'
            $ShieldSaid[1] | Should -BeLike 'Warning|Pasar para siempre||Última confirmación*'
            & $Wj { $script:Gui.Shield.Level = 2 }
            Invoke-JuicerGuiShieldUp
            Invoke-JuicerGuiShieldOn 1
            $Started.Count | Should -Be 2
        }

        It 'si mientras se mira la red resulta que ya estaba puesta, no pregunta otra cosa' {
            $script:Found = $true
            Invoke-JuicerGuiShieldOn 1
            $Started | Should -Be @('ShieldPreflight 1')
            $ShieldSaid | Should -BeNullOrEmpty
        }

        It 'la que ya no está se vuelve a poner con una sola pregunta, la misma mirada a la red, y sólo con un sí' {
            Mock -ModuleName WinJuicer Start-JuicerGuiTask {
                $script:Started += "$Work $($Arguments.Level) $($Arguments.Restore)"
                if ($Work -eq 'ShieldPreflight') { & $Done @{ Preflight = @{ Stop = $script:Stop; Items = $script:Items }; Level = $Arguments.Level; Up = $Arguments.Up; Restore = $Arguments.Restore } }
                else { & $Done @{ Info = @{ Active = $true; Level = 2 }; Fixed = @(); Added = @() } }
            }
            & $Wj { $script:Gui.ShieldLost = @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @('uno.com', 'www.uno.com'); Whole = @('uno.com') } }
            $script:Items = @(@{ Key = 'Empresa'; Text = 'Este PC parece de una empresa.' })
            $Answers.Enqueue($false)
            Invoke-JuicerGuiShieldRestore
            $Started | Should -Be @('ShieldPreflight 2 True')
            $ShieldSaid.Count | Should -Be 1
            $ShieldSaid[0] | Should -BeLike 'Warning|Volver a ponerla||Volver a poner la protección*de una empresa*Estricta*con el día en que la activaste, y es para siempre. ¿Volver a ponerla como estaba, con las webs que tenías bloqueadas?'
            # Where the filter does not get out, not doing it comes first. A yes, and there is no second question.
            $script:Stop = $true
            $script:Started = @()
            $script:ShieldSaid = @()
            $Answers.Enqueue($true)
            & $Wj { $script:Gui.ShieldLost.Blocked = @() }
            Invoke-JuicerGuiShieldRestore
            $Started | Should -Be @('ShieldPreflight 2 True', 'Shield  True')
            $ShieldSaid[0] | Should -BeLike 'Warning|Ponerla igualmente|Ahora no|*¿Volver a ponerla como estaba?'
            $ShieldSaid[1] | Should -Be 'Information: Protección puesta como estaba.'
            $Answers.Count | Should -Be 0
            # On, or without anything to put back: nothing.
            $script:Started = @()
            & $Wj { $script:Gui.Shield = @{ Active = $true } }
            Invoke-JuicerGuiShieldRestore
            & $Wj { $script:Gui.Shield = $null; $script:Gui.ShieldLost = $null }
            Invoke-JuicerGuiShieldRestore
            $Started | Should -BeNullOrEmpty
        }

        It 'si la que había era la estricta, no se activa la equilibrada, ni aunque se pidiera antes de saberlo' {
            Mock -ModuleName WinJuicer Show-JuicerGuiShieldLost { return }
            $script:Lost = @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @(); Whole = @() }
            Mock -ModuleName WinJuicer Start-JuicerGuiTask {
                $script:Started += "$Work $($Arguments.Level)"
                if ($Work -eq 'ShieldPreflight') { & $Done @{ Preflight = @{ Stop = $false; Items = @() }; Level = $Arguments.Level; Up = $false; Restore = $false; Lost = $script:Lost } }
            }
            & $Wj { $script:Gui.C.ShieldCard = New-Object psobject; $script:Gui.C.ShieldCard | Add-Member ScriptMethod BringIntoView { return } }
            # The window did not know yet: the look at the network brings it, and nothing is asked.
            Invoke-JuicerGuiShieldOn 1
            $Started | Should -Be @('ShieldPreflight 1')
            @($ShieldSaid).Count | Should -Be 1
            $ShieldSaid[0] | Should -BeLike 'Warning: La protección que tenías era la estricta*'
            # Now it does: not even the network is looked at.
            Invoke-JuicerGuiShieldOn 1
            $Started.Count | Should -Be 1
            # The strict one can still be turned on, and so can either after losing the other one.
            foreach ($a in $true, $true) { $Answers.Enqueue($a) }
            Invoke-JuicerGuiShieldOn 2
            $Started[-1] | Should -Be 'Shield 2'
            $script:Lost.Level = 1
            & $Wj { $script:Gui.ShieldLost = $null }
            foreach ($a in $true, $true) { $Answers.Enqueue($a) }
            Invoke-JuicerGuiShieldOn 1
            $Started[-1] | Should -Be 'Shield 1'
        }

        It 'al mirar la red dice también la que había, sólo a quien la activa de nuevas' {
            Mock -ModuleName WinJuicer Get-JuicerShieldPreflight { @{ Stop = $false; Items = @() } }
            Mock -ModuleName WinJuicer Get-JuicerShieldLost { @{ Level = 2 } }
            (& $Wj { param($Sync, $A) & $script:GuiWork.ShieldPreflight } @{ Status = '' } @{ Level = 1 }).Lost.Level | Should -Be 2
            foreach ($way in 'Up', 'Restore') { (& $Wj { param($Sync, $A) & $script:GuiWork.ShieldPreflight } @{ Status = '' } @{ Level = 2; $way = $true }).Lost | Should -BeNullOrEmpty }
        }

        It 'si no se puede mirar no impide nada, y lo dice' {
            Mock -ModuleName WinJuicer Get-JuicerShieldPreflight { throw 'sin red' }
            $r = & $Wj { param($Sync, $A) & $script:GuiWork.ShieldPreflight } @{ Status = '' } @{ Level = 1 }
            $r.Level | Should -Be 1
            $r.Preflight.Stop | Should -BeFalse
            @($r.Preflight.Items)[0].Text | Should -BeLike 'No se ha podido comprobar*'
            Mock -ModuleName WinJuicer Get-JuicerShieldPreflight { @{ Stop = ($Level -eq 2); Items = @() } }
            (& $Wj { param($Sync, $A) & $script:GuiWork.ShieldPreflight } @{ Status = '' } @{ Level = 2 }).Preflight.Stop | Should -BeTrue
        }
    }

    It 'lo que hay abierto en este PC va aparte, sin marcas, y no cambia si la protección funciona' {
        Mock -ModuleName WinJuicer Start-JuicerGuiTask {
            & $Done @{
                Checks   = @(@{ Key = 'Prueba'; Ok = $true; Title = 'La prueba no pasa'; Detail = '' })
                Gaps     = @(@{ Key = 'Abierto'; Ok = $null; Title = 'Tienes activado Hyper-V'; Detail = 'Si no lo usas, desactívalo.'; Tweak = 'comp.hyperv' }, @{ Key = 'Abierto'; Ok = $null; Title = 'Un programa que no se instala no aparece aquí'; Detail = ''; Tweak = '' })
                Accounts = @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador.' }
            }
        }
        Invoke-JuicerGuiShieldCheck
        $ShieldSaid[0] | Should -BeLike "Information: La protección funciona*✓ La prueba no pasa*Lo que hemos encontrado abierto en este PC`n· Tienes activado Hyper-V.`n*Si no lo usas, desactívalo. Está en la pestaña Mantenimiento*«Hyper-V».`n· Un programa que no se instala no aparece aquí."
        $ShieldSaid[0] | Should -Not -Match '[?✓✗] Tienes activado'
        $ShieldSaid[1] | Should -BeLike 'estado: La protección funciona*'
        & $Wj { [string]$script:Gui.C.ShieldAccount.Text } | Should -BeLike 'Tu cuenta es de administrador. En «Necesito ayuda ahora»*'
    }

    It 'comprobar trae también lo que hay abierto, y sin ello comprueba igual' {
        Mock -ModuleName WinJuicer Get-JuicerShieldCheck { @{ Key = 'Dns'; Ok = $true; Title = 'DNS puesto'; Detail = '' } }
        Mock -ModuleName WinJuicer Get-JuicerShieldAccounts { @{ IsAdmin = $false; OtherAdmins = 1; Note = '' } }
        Mock -ModuleName WinJuicer Get-JuicerShieldGaps { @{ Title = 'Tienes instalado un programa'; Detail = ''; Tweak = '' } }
        Mock -ModuleName WinJuicer Write-JuicerLog { $script:ShieldSaid += "registro: $Message" }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.ShieldCheck } @{ Status = '' } @{}
        @(@($r.Checks).Count, @($r.Gaps).Count, $r.Accounts.OtherAdmins) | Should -Be @(1, 1, 1)
        Mock -ModuleName WinJuicer Get-JuicerShieldGaps { throw 'no se puede leer' }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.ShieldCheck } @{ Status = '' } @{}
        @(@($r.Checks).Count, @($r.Gaps).Count) | Should -Be @(1, 0)
        $ShieldSaid | Should -BeNullOrEmpty -Because 'lo que hay en el PC no queda apuntado'
    }

    It 'el resto de direcciones de lo ya bloqueado: sólo con un sí, que dice cuáles son' {
        $script:Yes = $false
        $script:Did = @()
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:ShieldSaid += "$Kind|$YesText|$Text"; $script:Yes }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Did += "$Work $($Arguments.Whole -join ',')"; & $Done @{ Info = @{ Active = $true }; Added = @('uno.com', 'dos.com') } }
        & $Wj { $script:Gui.Shield = @{ Active = $true; Narrow = @('uno.com', 'dos.com') } }
        Invoke-JuicerGuiShieldWhole
        $Did | Should -BeNullOrEmpty
        $ShieldSaid[0] | Should -BeLike 'Warning|Bloquear para siempre|¿Bloquear también el resto de direcciones de uno.com y dos.com?*.uno.com y .dos.com. Es para siempre.'
        $script:Yes = $true
        Invoke-JuicerGuiShieldWhole
        $Did | Should -Be @('Shield uno.com,dos.com')
        $ShieldSaid[-1] | Should -Be 'estado: Bloqueadas enteras en los navegadores, para siempre.'
        # Nothing left to close: it does not even ask.
        & $Wj { $script:Gui.Shield.Narrow = @() }
        Invoke-JuicerGuiShieldWhole
        $Did.Count | Should -Be 1
    }

    It 'la tarea de bloquear hace lo que se ha pedido: <Asked>' -ForEach @(
        @{ Asked = 'activar'; Arguments = @{ Level = 1 }; Did = 'nivel 1'; New = 0 }, @{ Asked = 'dos sitios'; Arguments = @{ Block = @('Discord', 'IA') }; Did = 'bloquear Discord,IA'; New = 2 }
        @{ Asked = 'el resto de los de antes'; Arguments = @{ Whole = @('uno.com') }; Did = 'enteros uno.com'; New = 1 }
        @{ Asked = 'volver a ponerla'; Arguments = @{ Restore = $true }; Did = 'como estaba'; New = 0 }
    ) {
        Mock -ModuleName WinJuicer Restore-JuicerShieldLost { $script:ShieldSaid += 'como estaba'; 'DNS del filtro' }
        Mock -ModuleName WinJuicer Enable-JuicerShield { $script:ShieldSaid += "nivel $Level" }
        Mock -ModuleName WinJuicer Add-JuicerShieldBlock { $script:ShieldSaid += "bloquear $($Sites -join ',')"; $Sites }
        Mock -ModuleName WinJuicer Add-JuicerShieldWholeSites { $script:ShieldSaid += "enteros $($Sites -join ',')"; $Sites }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Shield } @{ Status = ''; Mutating = $false } $Arguments
        $ShieldSaid | Should -Be @($Did)
        @($r.Added).Count | Should -Be $New
    }
}

Describe 'Ventana: «Necesito ayuda ahora» no deja rastro' {
    BeforeEach {
        $script:M = New-FakeMachine
        $script:Trace = @()
        Mock -ModuleName WinJuicer New-JuicerGuiShieldHelp { $script:Trace += "ventana: $($Accounts.Note)"; @{ Window = $null; C = @{} } }
        Mock -ModuleName WinJuicer Show-JuicerGuiPanel { $script:Lock }
        Mock -ModuleName WinJuicer Set-JuicerGuiStatus { $script:Trace += "estado: $Text" }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Trace += "tarea: $Work" }
        Mock -ModuleName WinJuicer Write-JuicerLog { $script:Trace += "registro: $Message" }
        Mock -ModuleName WinJuicer Save-JuicerUiPrefs { $script:Trace += 'preferencias' }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { $script:Trace += "mensaje: $Text"; 'OK' }
        $script:Lock = $false
        [void](Set-FakeGui @{ ShieldAccounts = @{ IsAdmin = $true; OtherAdmins = 0; Note = 'eres administrador' }; AccountsOpened = $false })
    }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'abrirla y cerrarla no apunta nada, ni con la protección apagada' {
        Show-JuicerGuiShieldHelp
        $Trace | Should -Be @('ventana: eres administrador')
        $M.Backend.State.Calls | Should -Not -Contain 'LockWorkStation'
    }

    It '«Bloquear el PC y levantarme» lo bloquea, y si no puede dice cómo hacerlo' {
        $script:Lock = $true
        Show-JuicerGuiShieldHelp
        $M.Backend.State.Calls | Should -Contain 'LockWorkStation'
        $Trace.Count | Should -Be 1
        Mock -ModuleName WinJuicer Lock-JuicerPc { throw 'no se puede' }
        Show-JuicerGuiShieldHelp
        $Trace[-1] | Should -BeLike 'mensaje: *la tecla Windows y la L.'
    }

    It 'si su ventana no sale, lo que dice se puede leer igual' {
        Mock -ModuleName WinJuicer Show-JuicerGuiPanel { throw 'sin ventana' }
        Show-JuicerGuiShieldHelp
        $Trace[-1] | Should -BeLike 'mensaje: Ahora mismo*Con quién hablar*'
        @($Trace | Where-Object { $_ -like 'registro*' }) | Should -BeNullOrEmpty
    }

    It 'al volver de las cuentas de Windows enseña el paso que faltaba, sin apuntarlo' {
        Mock -ModuleName WinJuicer Get-JuicerShieldAccounts { @{ IsAdmin = $true; OtherAdmins = 1; Note = 'ya hay otra' } }
        Show-JuicerGuiShieldHelp
        & $Wj { $script:Gui.AccountsOpened = $true }
        Show-JuicerGuiShieldHelp
        Show-JuicerGuiShieldHelp
        $Trace | Should -Be @('ventana: eres administrador', 'ventana: ya hay otra', 'ventana: ya hay otra')
        Should -Invoke -ModuleName WinJuicer Get-JuicerShieldAccounts -Times 1 -Exactly
    }

    It 'sus enlaces abren sólo lo que es suyo' {
        Mock -ModuleName WinJuicer Start-Process { $script:Trace += [string]$ArgumentList }
        foreach ($a in 'https://www.sanidad.gob.es/linea024/home.htm', 'ms-settings:otherusers', 'C:\Windows\notepad.exe', '') { Open-JuicerGuiHelpLink $a }
        $Trace | Should -Be @('https://www.sanidad.gob.es/linea024/home.htm', 'ms-settings:otherusers')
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

Describe 'Ventana: los avisos propios' {
    It 'cada parte en su sitio: <Name>' -ForEach @(
        @{ Name = 'una lista'; Text = "Se aplicarán 2 cambios:`n`n· Uno`n· Dos`n`n¿Seguir?"; List = @(); Title = 'Se aplicarán 2 cambios'; Body = "· Uno`n· Dos"; Ask = '' }
        @{ Name = 'la lista, aparte'; Text = 'Se instalarán 2 programas:'; List = @('Discord', 'Steam'); Title = 'Se instalarán 2 programas'; Body = "· Discord`n· Steam"; Ask = '' }
        @{ Name = 'empieza preguntando'; Text = "¿Cerrar sesión ahora? Guarda antes lo que tengas abierto.`n`nAl volver se completan:"; List = @('Uno'); Title = '¿Cerrar sesión ahora?'; Body = "Guarda antes lo que tengas abierto.`n`nAl volver se completan:`n`n· Uno"; Ask = '' }
        @{ Name = 'algo Extremo'; Text = "EXTREMO: Sin mitigaciones`n`nGanas: algo`n`nPierdes: seguridad`n`n¿Aplicarlo?"; List = @(); Title = 'EXTREMO: Sin mitigaciones'; Body = "Ganas: algo`n`nPierdes: seguridad"; Ask = '¿Aplicarlo?' }
        @{ Name = 'un párrafo largo'; Text = ('Detiene Windows Update y lo vuelve a arrancar. ' * 3) + '¿Seguir?'; List = @(); Title = ''; Body = ('Detiene Windows Update y lo vuelve a arrancar. ' * 3).Trim(); Ask = '' }
        @{ Name = 'sólo la pregunta'; Text = '¿Quitar a Portal 2 lo que le puso Win Juicer?'; List = @(); Title = '¿Quitar a Portal 2 lo que le puso Win Juicer?'; Body = ''; Ask = '' }
        @{ Name = 'un aviso corto'; Text = 'No hay ninguna carpeta seleccionada.'; List = @(); Title = 'No hay ninguna carpeta seleccionada.'; Body = ''; Ask = '' }
        @{ Name = 'saltos de línea de Windows'; Text = "Título`r`n`r`nTexto."; List = @(); Title = 'Título'; Body = 'Texto.'; Ask = '' }
    ) {
        $parts = Get-JuicerDialogParts $Text $List
        $parts.Title | Should -Be $Title
        $parts.Body | Should -Be $Body
        $parts.Ask | Should -Be $Ask
        foreach ($item in $List) { $parts.Text | Should -BeLike "*· $item*" -Because 'quien no ve el aviso lo lee entero' }
    }

    It 'si hay que usar el de Windows, una lista larga se corta antes de salirse de la pantalla' {
        $long = (1..60 | ForEach-Object { "· Ajuste $_" }) -join "`n"
        $lines = @((Limit-JuicerDialogText $long) -split "`n")
        $lines.Count | Should -Be 28
        $lines[-1] | Should -Be '… y 33 líneas más'
        Limit-JuicerDialogText "Uno`nDos" | Should -Be "Uno`nDos"
    }

    It 'cada pregunta dice en su botón lo que hace, y ninguna habla de pulsar «Sí»' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'src/Gui.ps1'), [ref]$null, [ref]$null)
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Confirm-JuicerGui' }, $true))
        $calls.Count | Should -BeGreaterThan 25
        $mute = @($calls | Where-Object {
                $named = @($_.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'YesText' })
                $named.Count -eq 0
            } | ForEach-Object { "línea $($_.Extent.StartLineNumber)" })
        $mute | Should -BeNullOrEmpty
        [regex]::Matches($ast.Extent.Text, '[Pp]ulsa «?(Sí|No)\b|\bSí = ').Count | Should -Be 0
    }
}

Describe 'Ventana: lo que queda para cuando se reinicie' {
    BeforeAll {
        function New-Result {
            param([string]$Id, [string]$Outcome = 'Aplicado', [string]$Reboot = 'Reinicio', [string]$Message = '')
            @{ Id = $Id; Title = "Título de $Id"; Outcome = $Outcome; Message = $Message; Reboot = $Reboot; Changes = @() }
        }
    }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'cuenta lo que espera, y lo deja de contar al deshacerlo: <Name>' -ForEach @(
        @{ Name = 'aplicar'; Runs = @(, @(@{ Id = 'a' })); Left = @('a') }
        @{ Name = 'aplicar y deshacer'; Runs = @(@(@{ Id = 'a' }), @(@{ Id = 'a'; Outcome = 'Deshecho' })); Left = @() }
        @{ Name = 'aplicar dos veces'; Runs = @(@(@{ Id = 'a' }), @(@{ Id = 'a' })); Left = @('a') }
        @{ Name = 'deshacer lo que ya estaba en vigor'; Runs = @(, @(@{ Id = 'a'; Outcome = 'Deshecho' })); Left = @('a') }
        @{ Name = 'deshacerlo y ponerlo otra vez'; Runs = @(@(@{ Id = 'a'; Outcome = 'Deshecho' }), @(@{ Id = 'a' })); Left = @() }
        @{ Name = 'una preferencia, de un lado al otro'; Runs = @(@(@{ Id = 'a!' }), @(@{ Id = 'a!'; Outcome = 'Deshecho' }, @{ Id = 'a' })); Left = @() }
        @{ Name = 'lo que no pide reiniciar'; Runs = @(, @(@{ Id = 'a'; Reboot = 'No' }, @{ Id = 'b'; Reboot = 'Explorador' }, @{ Id = 'c'; Outcome = 'Error' }, @{ Id = 'd'; Outcome = 'YaEstaba' })); Left = @() }
        @{ Name = 'los programas de inicio'; Runs = @(, @(@{ Id = 'inicio-uno'; Reboot = 'Sesion' })); Left = @() }
    ) {
        $waiting = @{}
        foreach ($run in $Runs) {
            $results = @($run | ForEach-Object { $with = $_; New-Result @with })
            Update-JuicerGuiReboot $waiting $results
        }
        (@($waiting.Keys | Sort-Object) -join ',') | Should -Be ($Left -join ',')
    }

    It 'dice qué hace falta y cuántos cambios son' {
        $one = @{ Kind = 'Reinicio'; Id = 'a'; Undone = $false; Title = 'A' }
        $session = @{ Kind = 'Sesion'; Id = 'b'; Undone = $false; Title = 'B' }
        $need = Get-JuicerGuiRebootNeed @{ a = $one }
        $need.Note | Should -Be 'Reinicia para completar 1 cambio'
        $need.Button | Should -Be 'Reiniciar…'
        $need = Get-JuicerGuiRebootNeed @{ b = $session; c = $session }
        $need.Note | Should -Be 'Cierra sesión y vuelve a entrar para completar 2 cambios'
        $need.Button | Should -Be 'Cerrar sesión…'
        (Get-JuicerGuiRebootNeed @{ a = $one; b = $session }).Kind | Should -Be 'Reinicio' -Because 'al reiniciar también se vuelve a entrar'
        (Get-JuicerGuiRebootNeed @{}).Kind | Should -Be ''
    }

    It '«Reiniciar…» pregunta, y no reinicia con un cambio en marcha, aunque empiece mientras pregunta' {
        $script:Fake = Set-FakeGui @{ RebootIds = @{ 'juegos.hags' = @{ Kind = 'Reinicio'; Id = 'juegos.hags'; Undone = $false; Title = 'Programación de la GPU' } } }
        $script:Reply = $false
        $script:Meanwhile = $null
        Mock -ModuleName WinJuicer Restart-JuicerWindows { '' }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:Fake.Task = $script:Meanwhile; $script:Reply }
        Invoke-JuicerGuiRestart
        Should -Invoke -ModuleName WinJuicer Confirm-JuicerGui -Times 1 -Exactly -ParameterFilter { $Kind -eq 'Warning' -and $YesText -eq 'Reiniciar ahora' -and $List -contains 'Programación de la GPU' -and $Text -like '*Tiene que ser Reiniciar, no Apagar*Con el reinicio se completan:' }
        Should -Invoke -ModuleName WinJuicer Restart-JuicerWindows -Times 0 -Exactly
        $script:Reply = $true
        $script:Meanwhile = New-Running 'Run' @{ Ids = @('a') }
        Invoke-JuicerGuiRestart
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Text -like '*está trabajando*' }
        # Still running: it does not even ask.
        Invoke-JuicerGuiRestart
        Should -Invoke -ModuleName WinJuicer Confirm-JuicerGui -Times 2 -Exactly
        Should -Invoke -ModuleName WinJuicer Restart-JuicerWindows -Times 0 -Exactly
        $Fake.Task = $null
        $script:Meanwhile = $null
        Invoke-JuicerGuiRestart
        Should -Invoke -ModuleName WinJuicer Restart-JuicerWindows -Times 1 -Exactly -ParameterFilter { -not $SignOut }
    }

    It 'vigilando la conexión no hay nada que esperar: dice dónde se para' {
        $m = New-FakeMachine
        $m.Backend.State.WatchOn = $true
        $m.Backend.State.Watch = @{ Started = [datetime]'2026-01-01'; IntervalMs = 500; ElapsedMs = 300000; Addresses = @(); Series = @{}; Bytes = @{ Ms = @(); In = @(); Out = @() }; Scans = @(); ScansHeard = $false }
        [void](Set-FakeGui @{ Net = @{ Watching = $true }; NetTimer = $null; RebootIds = @{ 'juegos.hags' = @{ Kind = 'Reinicio'; Id = 'juegos.hags'; Undone = $false; Title = 'Programación de la GPU' } } })
        Mock -ModuleName WinJuicer Restart-JuicerWindows { '' }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { 'OK' }
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $true }
        Invoke-JuicerGuiRestart
        Should -Invoke -ModuleName WinJuicer Show-JuicerGuiMessage -Times 1 -Exactly -ParameterFilter { $Text -like '*vigilando tu conexión*«Parar» en «Mi red»*' -and $Text -notlike '*Espera*' }
        Should -Invoke -ModuleName WinJuicer Restart-JuicerWindows -Times 0 -Exactly
    }

    It 'reinicia o cierra la sesión sin forzar a ningún programa, y dice si Windows no quiso' {
        $script:Said = 0
        Mock -ModuleName WinJuicer Invoke-JuicerNative { @{ Code = $script:Said; Output = 'Acceso denegado.' } }
        Restart-JuicerWindows | Should -Be ''
        Restart-JuicerWindows -SignOut | Should -Be ''
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerNative -Times 1 -Exactly -ParameterFilter { $File -eq 'shutdown.exe' -and ($Arguments -join ' ') -eq '/r /t 0' }
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerNative -Times 1 -Exactly -ParameterFilter { $File -eq 'shutdown.exe' -and ($Arguments -join ' ') -eq '/l' }
        $script:Said = 5
        Restart-JuicerWindows | Should -Be 'Acceso denegado. (código 5)'
    }

    It 'lo que se ha hecho, en pocas palabras' {
        $results = @((New-Result 'a'), (New-Result 'b' -Message 'Algo que saber.'), (New-Result 'c' 'Error' -Message 'No se pudo escribir.'), (New-Result 'd' 'YaEstaba'), (New-Result 'e' 'NoAplica'))
        $sum = Get-JuicerGuiRunSummary $results @{ Ok = $true; Message = 'Punto de restauración creado.' } $false
        $sum.Title | Should -Be 'Hecho: 2 cambios aplicados, y 1 ha fallado'
        $sum.Text | Should -Be '1 ya estaba así, 1 no aplica en este equipo. «Ver todo» dice algo más de uno de ellos. Punto de restauración creado.'
        $sum.Errors | Should -Be @('Título de c: No se pudo escribir.')
        (Get-JuicerGuiRunSummary @((New-Result 'a' 'Deshecho')) $null $true).Title | Should -Be 'Hecho: 1 cambio deshecho'
        (Get-JuicerGuiRunSummary @((New-Result 'a' 'Error')) $null $false).Title | Should -Be 'No se ha podido hacer'
        (Get-JuicerGuiRunSummary @((New-Result 'a' 'YaEstaba')) $null $false).Title | Should -Be 'No había nada que cambiar'
        # Nothing was done for real.
        Get-JuicerGuiRunSummary @((New-Result 'a' 'Simulado')) $null $false | Should -BeNullOrEmpty
        Get-JuicerGuiRunSummary @() $null $false | Should -BeNullOrEmpty
        # The whole list: what went wrong first, whatever its place.
        $all = Format-JuicerGuiResults $results $null $false
        $all.IndexOf('Título de c', [StringComparison]::Ordinal) | Should -BeLessThan $all.IndexOf('Título de a', [StringComparison]::Ordinal)
        Format-JuicerGuiResults @((New-Result 'a' 'Simulado')) $null $false | Should -BeLike 'Simulación: no se ha cambiado nada*'
    }

    It 'la barra enseña cuánto falta, y «Optimizar ahora» lo dice en su tarjeta' {
        $gui = Set-FakeGui @{ Task = (New-Running 'Run' @{ Ids = @('a') }) }
        $gui.Sync.Step = 3; $gui.Sync.Steps = 14; $gui.Sync.Status = '(3/14) Modo juego'
        Show-JuicerGuiProgress
        $gui.C.Busy.IsIndeterminate | Should -BeFalse
        # One more than there are: after the last one its state is still read, and it is not over yet.
        $gui.C.Busy.Maximum | Should -Be 15
        $gui.C.Busy.Value | Should -Be 3
        $gui.C.HomeRun.Visibility | Should -Be 'Collapsed' -Because 'esto no se pidió desde Empezar'
        $gui.Task.Key = 'optimizar'
        Show-JuicerGuiProgress
        $gui.C.HomeRun.Visibility | Should -Be 'Visible'
        $gui.C.HomeOptimizeNote.Visibility | Should -Be 'Collapsed'
        $gui.C.HomeRunText.Text | Should -Be '(3/14) Modo juego'
        $gui.C.HomeRunBar.Value | Should -Be 3
        # A work that does not say how far it is.
        $gui.Sync.Steps = 0
        Show-JuicerGuiProgress
        $gui.C.Busy.IsIndeterminate | Should -BeTrue
        $gui.Task = $null
        Show-JuicerGuiProgress
        $gui.C.HomeRun.Visibility | Should -Be 'Collapsed'
        $gui.C.HomeOptimizeNote.Visibility | Should -Be 'Visible'
    }
}

Describe 'Ventana: que se pueda leer' {
    BeforeAll {
        # The contrast between two colours, as WCAG 2 counts it: 4.5 is what a text needs.
        function Get-Contrast {
            param([string]$One, [string]$Other)
            $light = foreach ($hex in $One, $Other) {
                $part = foreach ($at in 1, 3, 5) {
                    $v = [Convert]::ToInt32($hex.Substring($at, 2), 16) / 255
                    if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) }
                }
                0.2126 * $part[0] + 0.7152 * $part[1] + 0.0722 * $part[2]
            }
            $sorted = @($light | Sort-Object -Descending)
            ($sorted[0] + 0.05) / ($sorted[1] + 0.05)
        }
    }

    It 'ningún color de texto se confunde con el fondo' {
        [Math]::Round((Get-Contrast '#FFFFFF' '#000000'), 1) | Should -Be 21
        $source = [IO.File]::ReadAllText((Join-Path $Root 'src/Gui.ps1'))
        # In the XAML and in the code. Out: the text over the accent, and a button that is off.
        $used = @([regex]::Matches($source, 'Foreground(?:="|" Value="|\s*=\s*'')(#[0-9A-Fa-f]{6})') | ForEach-Object { $_.Groups[1].Value })
        $used.Count | Should -BeGreaterThan 60
        $tables = & $Wj { @($script:GuiLevelColors.Values) + @($script:GuiSeverityColors.Values) + @($script:GuiAdviceColors.Values) + @($script:NetCosts.Values | ForEach-Object { $_[1] }) }
        $states = foreach ($s in 'Pendiente', 'Aplicado', 'Parcial', 'NoAplica', 'Error') { (Get-JuicerStateSuffix $s)[1] }
        $colors = @(@($used) + @($tables) + @($states) | Select-Object -Unique | Where-Object { $_ -notin '#1B1B1F', '#85858F' })
        $colors.Count | Should -BeGreaterThan 6
        $low = foreach ($color in $colors) {
            foreach ($back in '#26262C', '#1F1F25') {
                $ratio = Get-Contrast $color $back
                if ($ratio -lt 4.5) { '{0} sobre {1}: {2:N2}' -f $color, $back, $ratio }
            }
        }
        $low | Should -BeNullOrEmpty
    }
}

Describe 'Ventana: cómo la ve Windows' {
    It 'sin identificador propio la ventana se abre igual' {
        Mock -ModuleName WinJuicer Initialize-JuicerShell { throw 'no se puede compilar' }
        { Set-JuicerAppIdentity } | Should -Not -Throw
        Should -Invoke -ModuleName WinJuicer Initialize-JuicerShell -Times 1 -Exactly
        Set-JuicerDarkTitle ([IntPtr]::Zero) | Should -BeFalse
    }

    It 'lo que se le pide a Windows existe, y a una ventana que no hay no se le hace nada' -Skip:(-not $OnWindows) {
        Initialize-JuicerShell
        [bool]('WinJuicer.Shell' -as [type]) | Should -BeTrue
        # Not the handle of any window: Windows says no, without an error.
        Set-JuicerDarkTitle ([IntPtr]::new(1)) | Should -BeFalse
    }
}

Describe 'Ventana: Ajustes empieza por lo que queda por hacer' {
    It 'cada ajuste en su sitio: <Case>' -ForEach @(
        @{ Case = 'por aplicar y recomendado'; State = 'Pendiente'; Verdict = 'Recomendado'; Undoable = $false; Rank = 0 }
        @{ Case = 'a medias'; State = 'Parcial'; Verdict = 'Opcional'; Undoable = $true; Rank = 1 }
        @{ Case = 'sin leer'; State = 'Error'; Verdict = 'Recomendado'; Undoable = $false; Rank = 2 }
        @{ Case = 'lo aplicó Win Juicer'; State = 'Aplicado'; Verdict = 'Recomendado'; Undoable = $true; Rank = 3 }
        @{ Case = 'ya estaba así'; State = 'Aplicado'; Verdict = 'Recomendado'; Undoable = $false; Rank = 4 }
        @{ Case = 'no aplica'; State = 'NoAplica'; Verdict = 'Recomendado'; Undoable = $false; Rank = 5 }
    ) {
        Get-JuicerTweakRank $State $Verdict $Undoable | Should -Be $Rank
    }

    It 'las categorías con algo por hacer van antes, y dentro de cada una lo recomendado' {
        $catalog = @(
            @{ Id = 'e1'; Category = 'Energía' }
            @{ Id = 'j1'; Category = 'Juegos' }
            @{ Id = 'j2'; Category = 'Juegos' }
            @{ Id = 'j3'; Category = 'Juegos' }
            @{ Id = 'i1'; Category = 'Interfaz' }
            @{ Id = 'p1'; Category = 'Preferencias' }
        )
        $states = @{
            e1 = @{ State = 'Aplicado'; Undoable = $true }; j1 = @{ State = 'Aplicado'; Undoable = $false }; j2 = @{ State = 'Pendiente'; Undoable = $false }
            j3 = @{ State = 'Pendiente'; Undoable = $false }; i1 = @{ State = 'Parcial'; Undoable = $false }; p1 = @{ State = 'Pendiente'; Undoable = $false }
        }
        $order = @(Get-JuicerGuiTweakOrder $catalog $states @{ j3 = @{ Verdict = 'Recomendado' } })
        $said = @($order | ForEach-Object { '{0}: {1}' -f $_.Name, (@($_.Tweaks | ForEach-Object { $_.Id }) -join ' ') })
        $said | Should -Be @('Juegos: j3 j2 j1', 'Interfaz: i1', 'Energía: e1')
    }

    It 'distingue lo que aplicó Win Juicer de lo que ya estaba así' {
        (Get-JuicerStateSuffix 'Aplicado' $true)[0] | Should -BeLike '*aplicado'
        (Get-JuicerStateSuffix 'Aplicado' $false)[0] | Should -BeLike '*ya estaba así'
    }

    It 'una lista vacía dice por qué, y dónde están los demás' {
        Format-JuicerGuiNoTweaks 'Pendiente' $false 84 | Should -Be 'No queda nada por aplicar en este equipo. Con «Todos» en «Mostrar» salen 84.'
        Format-JuicerGuiNoTweaks 'Pendiente' $true 1 | Should -Be 'Nada de lo que queda por aplicar coincide. Con «Todos» en «Mostrar» sale 1.'
        Format-JuicerGuiNoTweaks 'Marcado' $false 0 | Should -Be 'No hay ninguno seleccionado.'
        Format-JuicerGuiNoTweaks '' $true 0 | Should -Be 'Ningún ajuste coincide.'
    }
}

Describe 'Ventana: Deshacer, por cuándo se hizo' {
    It 'lo último arriba, junto lo que se hizo de una vez, y al final lo que no dice cuándo' {
        $now = [datetime]'2026-12-28T18:00:00'
        $entries = @(
            @{ Id = 'vieja'; AppliedAt = '2025-03-02T08:00:00' }
            @{ Id = 'sinfecha'; AppliedAt = 'ayer por la tarde' }
            @{ Id = 'navidad'; AppliedAt = '2026-12-26T10:00:00' }
            @{ Id = 'ayer'; AppliedAt = '2026-12-27T09:05:00' }
            # A run of changes: each one close to the one before, though not to the first.
            @{ Id = 'uno'; AppliedAt = '2026-12-28T17:20:00' }
            @{ Id = 'dos'; AppliedAt = '2026-12-28T17:21:30' }
            @{ Id = 'tres'; AppliedAt = '2026-12-28T17:23:00' }
        )
        $batches = @(Group-JuicerUndoBatches $entries -Now $now)
        @($batches | ForEach-Object { '{0} [{1}]' -f $_.Title, (@($_.Items | ForEach-Object { $_.Id }) -join ' ') }) | Should -Be @(
            'Hoy, 17:20 · 3 cambios [tres dos uno]'
            'Ayer, 9:05 · 1 cambio [ayer]'
            '26 de diciembre, 10:00 · 1 cambio [navidad]'
            '2 de marzo de 2025, 8:00 · 1 cambio [vieja]'
            'Sin una fecha que se pueda leer · 1 cambio [sinfecha]'
        )
    }

    It 'sin nada, ningún grupo' {
        @(Group-JuicerUndoBatches @() -Now ([datetime]'2026-12-28T18:00:00')).Count | Should -Be 0
    }

    It 'reconoce la app que ya no se puede reinstalar, y no otro error' {
        $results = @(
            @{ Id = 'app:Microsoft.WindowsMaps'; Outcome = 'Error'; Message = 'winget devolvió un error.' }
            @{ Id = 'app:Una.Tienda.Local'; Outcome = 'Error'; Message = (Format-JuicerAppGone 'Una.Tienda.Local') }
            @{ Id = 'app:Microsoft.BingNews'; Outcome = 'Error'; Message = 'Sin conexión a internet.' }
            @{ Id = 'app:Microsoft.Print3D'; Outcome = 'Deshecho'; Message = '' }
            @{ Id = 'juegos.modo'; Outcome = 'Error'; Message = 'Acceso denegado.' }
        )
        @(Get-JuicerGuiGoneApps $results) | Should -Be @('app:Microsoft.WindowsMaps', 'app:Una.Tienda.Local')
        @(Get-JuicerGuiGoneApps @()).Count | Should -Be 0
    }
}

Describe 'Lo que cuesta algo se pregunta antes de activarlo' {
    BeforeEach {
        $script:CostAsked = @()
        $script:CostAnswer = 'n'
        Mock -ModuleName WinJuicer Read-JuicerChoice { $script:CostAsked += [string]$Prompt; $script:CostAnswer }
        Mock -ModuleName WinJuicer Invoke-JuicerTweak { @{ Id = 'comp.wsl'; Title = 'WSL'; Outcome = 'Aplicado'; Message = ''; Reboot = 'Reinicio'; Changes = @() } }
        & $Wj { $script:Interactive = $true; $script:InputClosed = $false }
    }
    AfterEach { & $Wj { $script:Interactive = $true } }

    It 'los tres componentes que encienden el hipervisor, y nada más del catálogo' {
        @(Get-JuicerCatalog | Where-Object { $_.Ask } | ForEach-Object { $_.Id } | Sort-Object) | Should -Be @('comp.hyperv', 'comp.sandbox', 'comp.wsl')
        $said = Format-JuicerGuiCostConfirm (Find-JuicerTweak 'comp.wsl')
        $said | Should -BeLike '*WSL*hipervisor*Queda activo al reiniciar.*¿Activarlo?'
    }

    It 'en la consola: con «No» se salta y se dice; con -Si ya está dicho' {
        $wsl = Find-JuicerTweak 'comp.wsl'
        $no = @(Invoke-JuicerTweakSet @($wsl) -NoRestorePoint 6>$null)
        $no[0].Outcome | Should -Be 'NoAplica'
        $no[0].Message | Should -BeLike '*no activarlo*'
        $CostAsked.Count | Should -Be 1
        Should -Invoke -ModuleName WinJuicer Invoke-JuicerTweak -Times 0 -Exactly
        $script:CostAnswer = 's'
        @(Invoke-JuicerTweakSet @($wsl) -NoRestorePoint 6>$null)[0].Outcome | Should -Be 'Aplicado'
        & $Wj { $script:Interactive = $false }
        @(Invoke-JuicerTweakSet @($wsl) -NoRestorePoint 6>$null)[0].Outcome | Should -Be 'Aplicado'
        $CostAsked.Count | Should -Be 2
    }

    It 'en la consola, también si llega en una configuración importada' {
        Mock -ModuleName WinJuicer Get-JuicerConfigToggles { $t = Find-JuicerTweak 'comp.wsl'; @{ Tweak = $t; On = $true; Target = $t; Text = 'WSL: sí' } }
        Mock -ModuleName WinJuicer Set-JuicerToggle { throw 'No se tenía que activar.' }
        # «Sí» to the whole configuration and «No» to this one.
        Mock -ModuleName WinJuicer Read-JuicerChoice { $script:CostAsked += [string]$Prompt; if ($script:CostAsked.Count -eq 1) { 's' } else { 'n' } }
        $done = Invoke-JuicerChangeSet -Config @{ Tweaks = @(); Toggles = @{ 'comp.wsl' = $true }; Apps = @(); Dns = ''; Unknown = @() } -NoRestorePoint 6>$null
        $done.Go | Should -BeTrue
        @($done.Results | ForEach-Object { $_.Outcome }) | Should -Be @('NoAplica')
        $CostAsked[1] | Should -BeLike '¿Lo activo?*'
    }

    It 'al importar en la ventana, sólo las preferencias que cambiarían algo, y lo que cuestan' {
        $states = @{
            puesta = @{ State = 'Aplicado'; Inverse = 'Pendiente' }; quitada = @{ State = 'Pendiente'; Inverse = 'Aplicado' }
            media = @{ State = 'Parcial'; Inverse = 'Parcial' }
        }
        $left = Select-JuicerGuiImportToggles @{ puesta = $true; quitada = $true; media = $false; nueva = $true } $states
        @($left.Keys | Sort-Object) | Should -Be @('media', 'nueva', 'quitada')
        $left['media'] | Should -BeFalse
        # What is on goes off, and what is off already is left alone.
        @((Select-JuicerGuiImportToggles @{ puesta = $false; quitada = $false } $states).Keys) | Should -Be @('puesta')

        $config = @{ Tweaks = @('juegos.modo'); Toggles = @{ 'comp.wsl' = $true }; Apps = @(); Dns = ''; Unknown = @() }
        $ask = Format-JuicerGuiImportConfirm $config
        $ask.Kind | Should -Be 'Warning'
        $ask.Text | Should -BeLike "*$((Find-JuicerTweak 'comp.wsl').Title): sí*Ojo con lo que cuesta*hipervisor*"
        $config.Toggles = @{ 'comp.wsl' = $false }
        $ask = Format-JuicerGuiImportConfirm $config
        $ask.Kind | Should -Be 'Question'
        $ask.Text | Should -Not -BeLike '*Ojo con*'
        $config.Apps = @('Microsoft.WindowsMaps')
        $ask = Format-JuicerGuiImportConfirm $config
        $ask.Kind | Should -Be 'Warning'
        $ask.Text | Should -BeLike '*Quitar Mapas (puede que no se pueda volver a instalar)*'
    }
}

Describe 'Ventana: reiniciar el Explorador, una vez para todo' {
    It 'cuenta los cambios que lo piden, y deja de contar el que se vuelve atrás' {
        $pending = @{}
        Update-JuicerGuiExplorer $pending @(
            @{ Id = 'pref.a'; Outcome = 'Aplicado'; Reboot = 'Explorador' }, @{ Id = 'pref.b'; Outcome = 'Aplicado'; Reboot = 'Explorador' }
            @{ Id = 'pref.c'; Outcome = 'Error'; Reboot = 'Explorador' }, @{ Id = 'pref.d'; Outcome = 'Aplicado'; Reboot = 'No' }
        )
        @($pending.Keys | Sort-Object) | Should -Be @('pref.a', 'pref.b')
        # Turned off again: the way it was when the Explorer started, so there is nothing to see.
        Update-JuicerGuiExplorer $pending @(@{ Id = 'pref.a!'; Outcome = 'Aplicado'; Reboot = 'Explorador' })
        Update-JuicerGuiExplorer $pending @(@{ Id = 'pref.b'; Outcome = 'Deshecho'; Reboot = 'Explorador' })
        $pending.Count | Should -Be 0
    }
}

Describe 'Ventana: el frame pacer, en pocas palabras' {
    It 'una línea para cada cosa, y la cuenta entera en su explicación' {
        $cap = Get-JuicerFpsCap 180 'VRR'
        $say = Get-JuicerGuiPacerLines @{ Backend = 'nvidia'; Monitor = 'Una pantalla: 180 Hz'; Cap = $cap; SuggestRtss = $false }
        $say.Screen | Should -Be 'Una pantalla: 180 Hz'
        $say.Rate | Should -Be '171 FPS'
        $say.Why | Should -Not -Match '3600'
        $say.Why.Length | Should -BeLessThan 160
        $say.WhyTip | Should -Be $cap.Why
        $say.Engine | Should -BeLike '*NVIDIA*'
    }

    It 'dice los decimales sólo con el motor que los admite' {
        $cap = @{ Fps = 143; Exact = 143.92; Short = 'corto'; Why = 'largo' }
        (Get-JuicerGuiPacerLines @{ Backend = 'rtss'; Monitor = 'x'; Cap = $cap }).Rate | Should -Match '^143 FPS \(143\D92 con RivaTuner\)$'
        (Get-JuicerGuiPacerLines @{ Backend = 'nvidia'; Monitor = 'x'; Cap = $cap }).Rate | Should -Be '143 FPS'
    }

    It 'sin motor y sin pantalla lo dice, y no recomienda ningún ritmo' {
        $say = Get-JuicerGuiPacerLines @{ Backend = ''; Monitor = ''; Cap = $null; SuggestRtss = $true }
        $say.Engine | Should -BeLike 'Falta un motor*RivaTuner*'
        $say.Screen | Should -BeLike 'No se ha podido leer*'
        "$($say.Rate)$($say.Why)" | Should -BeNullOrEmpty
    }

    It 'cada forma de usar la pantalla tiene su porqué en una línea: <_>' -ForEach 'VRR', 'Estrobo', 'EstroboSync', 'Fijo' {
        $cap = Get-JuicerFpsCap 165 $_
        $cap.Short | Should -Not -BeNullOrEmpty
        $cap.Short.Length | Should -BeLessThan 160
        $cap.Short | Should -Not -Be $cap.Why
    }

    It 'la cuenta de «¿Por qué este número?» sale sólo donde es la que se ha hecho' {
        $screen = @{ Display = @{ Hz = 180 }; Vrr = $null }
        Format-JuicerGuiCapFormula (Get-JuicerFpsCap 180 'VRR') $screen | Should -BeLike '*180 Hz, 171 FPS*'
        Format-JuicerGuiCapFormula @{ Fps = 171; Use = 'VRR'; Calibrated = $true } $screen | Should -BeNullOrEmpty
        Format-JuicerGuiCapFormula @{ Fps = 150; Use = 'VRR' } $screen | Should -BeNullOrEmpty
        Format-JuicerGuiCapFormula (Get-JuicerFpsCap 180 'Fijo') $screen | Should -BeNullOrEmpty
        Format-JuicerGuiCapFormula (Get-JuicerFpsCap 180 'VRR') $null | Should -BeNullOrEmpty
        # And not in the text that everyone sees the first time.
        & $Wj { $script:GameIntroText } | Should -Not -Match '171|3600'
    }

    It 'antes de calibrar dice la verdad: a un juego sin frame pacer se lo pone' {
        $page = @{ Game = @{ Fps = $null }; Manual = 0; Auto = @{ Fps = 171 } }
        $bare = Format-JuicerGuiMeasureQuestion -Name 'Portal 2' -Work 'GameCalibrate' -Seconds 60 -Page $page
        $bare | Should -BeLike 'Para calibrar Portal 2:*60 segundos*se le pondrá a 171 FPS ahora*'
        $bare | Should -Not -BeLike '*no cambiará nada*'
        $page.Game.Fps = 171
        Format-JuicerGuiMeasureQuestion -Name 'Portal 2' -Work 'GameCalibrate' -Seconds 60 -Page $page | Should -BeLike '*no cambiará nada hasta que aceptes.'
        $measure = Format-JuicerGuiMeasureQuestion -Name 'Portal 2' -Work 'GameMeasure' -Seconds 90 -Page $page -Warning 'Hay otro medidor abierto.'
        $measure | Should -BeLike 'Para medir Portal 2:*90 segundos*Hay otro medidor abierto.*avisará al terminar.'
    }

    It 'los pasos son los de la forma de empezar que se ha elegido, con lo que hacer si el juego no deja pasar la tecla' {
        $key = & $Wj { $script:HotKeyName }
        $page = @{ Game = @{ Fps = 171 }; Manual = 0; Auto = @{ Fps = 171 }; Bench = 'Usa la prueba del propio juego.' }
        $text = Format-JuicerGuiMeasureQuestion -Name 'Portal 2' -Work 'GameMeasure' -Seconds 60 -Page $page -Warning 'Ha cambiado el driver.' -WaitKey
        $text | Should -BeLike "Para medir Portal 2:*1. Pulsa «Empezar»*2. En tu escena más exigente*pulsa ${key}: oirás un pitido.*3. Juega con normalidad 60 segundos*dos pitidos.*cancela y elige la cuenta atrás.*"
        $text | Should -BeLike '*Usa la prueba del propio juego.*Ha cambiado el driver.*avisará al terminar.'
        $text | Should -Not -BeLike '*20 segundos*'
        $count = Format-JuicerGuiMeasureQuestion -Name 'Portal 2' -Work 'GameMeasure' -Seconds 60 -Page $page
        $count | Should -BeLike '*antes de 20 segundos.*3. Juega con normalidad 60 segundos.*'
        $count | Should -Not -BeLike "*$key*"
        # What the beeps mean, in each way: with the countdown there are never three.
        $count | Should -BeLike '*Un pitido dice que empieza y dos que ha acabado.*'
        $count | Should -Not -BeLike '*tres pitidos*'
        $text | Should -BeLike '*Si oyes tres pitidos, algo no ha salido como pediste*la tecla la usa otro programa, no se ha pulsado o el juego se ha cerrado).*'
        # Verifying can be cancelled as the rest, and says the same.
        $verify = Format-JuicerGuiMeasureSteps 45 -WaitKey -Again -First 'Ciérralo y ábrelo.'
        $verify | Should -BeLike '1. Ciérralo y ábrelo.*2. Pulsa «Empezar»*3. En la misma escena exigente de antes*4. Juega con normalidad 45 segundos*cancela y elige la cuenta atrás.*'
        $verify | Should -Not -BeLike '*5 minutos*'
    }

    It 'cambiar el ritmo de un juego no abre un aviso con cada clic: <Name>' -ForEach @(
        @{ Name = 'los FPS'; Action = 'Fps'; Outcome = 'Aplicado'; Message = ''; Says = @() }
        @{ Name = 'la prioridad'; Action = 'Prioridad'; Outcome = 'Aplicado'; Message = ''; Says = @() }
        @{ Name = 'encenderlo'; Action = 'PacerOn'; Outcome = 'Aplicado'; Message = ''; Says = @() }
        @{ Name = 'optimizar, que pone varias cosas'; Action = 'Optimizar'; Outcome = 'Aplicado'; Message = ''; Says = @("Information: Qué se ha puesto en uno.exe:`n· El ritmo.") }
        @{ Name = 'un error'; Action = 'Fps'; Outcome = 'Error'; Message = 'El driver no contesta.'; Says = @("Warning: Frame pacer: El driver no contesta.`n`nQué se ha puesto en uno.exe:`n· El ritmo.") }
        @{ Name = 'otro ritmo que el pedido'; Action = 'Fps'; Outcome = 'Aplicado'; Message = 'NVIDIA lo deja en 160.'; Says = @("Warning: Frame pacer: NVIDIA lo deja en 160.`n`nQué se ha puesto en uno.exe:`n· El ritmo.") }
    ) {
        $script:Said = @()
        $script:Drawn = ''
        foreach ($n in 'Show-JuicerGuiUndo', 'Show-JuicerGuiHome', 'Update-JuicerGuiPendingWatch', 'Set-JuicerGuiStatus') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Show-JuicerGuiGamePage { $script:Drawn = [string]$P.Applied }
        Mock -ModuleName WinJuicer Show-JuicerGuiMessage { $script:Said += "$(if ($Kind) { $Kind } else { 'Information' }): $Text"; 'OK' }
        $applied = "Qué se ha puesto en uno.exe:`n· El ritmo."
        $script:Gave = @{
            Page = @{ Game = @{ Id = 'custom:uno'; ExeName = 'uno.exe'; Exe = 'C:\J\uno.exe'; Hidden = $false }; Engine = 'nvidia'; Applied = $applied }; Pending = $null; Action = $Action; Applied = $applied
            Results = @(@{ Id = 'fps:uno.exe'; Title = 'Frame pacer'; Outcome = $Outcome; Message = $Message; Reboot = 'No' })
        }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { & $Done $script:Gave }
        [void](Set-FakeGui @{ Game = @{ Id = 'custom:uno'; Name = 'Uno'; ExeName = 'uno.exe' } })
        Start-JuicerGuiGameAction $Action 160
        & $Wj { $script:Gui = $null }
        $Said -join '|' | Should -Be ($Says -join '|')
        # What was put is on the page in any case.
        $Drawn | Should -Be $applied
    }

    It 'al aplicar una calibración sobre un ritmo que habías elegido tú, dice cuál era' {
        $f = @{ Outcome = 'Aplicado'; Title = 'Calibrado: de 120 a 160 FPS'; Detail = 'Tu PC lo sostiene. Antes tenías 120 FPS elegidos por ti.' }
        (Format-JuicerGuiCalibrated $f 160).Text | Should -BeLike 'Ritmo aplicado: 160 FPS. Antes tenías 120 FPS elegidos por ti.*Para comprobarlo*'
        $f.Outcome = 'Pendiente'
        (Format-JuicerGuiCalibrated $f 160).Text | Should -BeLike '*al cerrar el juego. Antes tenías 120 FPS elegidos por ti.*'
        $f.Detail = 'Tu PC lo sostiene.'
        (Format-JuicerGuiCalibrated $f 160).Text | Should -Not -BeLike '*Antes tenías*'
    }

    It 'primero se buscan los juegos, y las bibliotecas después' {
        $script:Order = @()
        Mock -ModuleName WinJuicer Read-JuicerJournalSafe { , (New-Object System.Collections.ArrayList) }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerPending { return }
        Mock -ModuleName WinJuicer Get-JuicerGuiCheckedGames { $script:Order += 'juegos'; @{ Id = 'steam:1' } }
        Mock -ModuleName WinJuicer Get-JuicerGameLibraries { $script:Order += 'bibliotecas'; @{ Path = 'C:\Juegos'; Launcher = 'Steam' } }
        Mock -ModuleName WinJuicer New-JuicerDefenderTweak { @{ Id = 'x' } }
        Mock -ModuleName WinJuicer Get-JuicerTweakState { @{ State = 'Pendiente'; Reason = '' } }
        Mock -ModuleName WinJuicer Get-JuicerGuiLimiter { @{ Limits = @() } }
        Mock -ModuleName WinJuicer Get-JuicerGuiSafety { @{ Protected = @(); Warned = @() } }
        Mock -ModuleName WinJuicer Test-JuicerUpkeep { $false }
        Mock -ModuleName WinJuicer Get-JuicerGuiPending { $null }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Games } @{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false } @{}
        $Order | Should -Be @('juegos', 'bibliotecas')
        "$($r.Games.Count) $($r.Libraries.Count) $($r.Libraries[0].State)" | Should -Be '1 1 Pendiente'
    }

    It 'la forma de empezar llega a la medida: <Work>' -ForEach @(
        @{ Work = 'Frames'; Arguments = @{ Seconds = 30 } }, @{ Work = 'GameMeasure'; Arguments = @{ Game = @{ ExeName = 'uno.exe' }; Seconds = 30 } }
        @{ Work = 'GameCalibrate'; Arguments = @{ Game = @{ ExeName = 'uno.exe' }; Seconds = 30 } }, @{ Work = 'GameVerify'; Arguments = @{ Game = @{ ExeName = 'uno.exe' }; Proposal = @{ Exe = 'uno.exe'; New = 160 } } }
    ) {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Invoke-JuicerFrameCapture { $script:Seen += "$WaitKey $Delay" }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerCalibration { $script:Seen += "$WaitKey $Delay" }
        Mock -ModuleName WinJuicer Invoke-JuicerPacerVerify { $script:Seen += "$WaitKey $Delay"; @{ Findings = @(); Decision = 'Repetir'; NextProposal = $null } }
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { @{ Hz = 180 } }
        Mock -ModuleName WinJuicer Get-JuicerFpsLimits { @{ Exe = 'uno.exe'; Fps = 171 } }
        Mock -ModuleName WinJuicer Get-JuicerGuiGamePage { @{ Game = $Game } }
        Mock -ModuleName WinJuicer Get-JuicerGuiPending { $null }
        foreach ($with in $true, $false) {
            $do = $Arguments.Clone()
            $do.WaitKey = $with
            $sync = @{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false }
            $null = & $Wj { param($Sync, $A, $Name) & $script:GuiWork[$Name] } $sync $do $Work
        }
        $Seen | Should -Be @('True 20', 'False 20')
    }

    It 'el ritmo que has elegido tú sólo se cambia si dices que sí, y lo dice antes: con <Manual> FPS puestos a mano' -ForEach @(
        @{ Manual = 120; Shader = $false; Kind = 'Warning'; Says = $true }, @{ Manual = 0; Shader = $true; Kind = 'Warning'; Says = $false }, @{ Manual = 0; Shader = $false; Kind = 'Question'; Says = $false }
    ) {
        $script:Asked = @()
        $script:Answer = $false
        $script:Did = @()
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:Asked += "${Kind}: $Text"; $script:Answer }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { $script:Did += $Work }
        Mock -ModuleName WinJuicer Set-JuicerGuiStatus { $script:Did += $Text }
        $proposal = @{ Exe = 'uno.exe'; Old = 120; New = 160; Why = 'Tu PC lo sostiene.'; ShaderChange = $Shader }
        Invoke-JuicerGuiCalibrationProposal $proposal @{ Id = 'custom:uno'; Name = 'Uno' } $Manual
        $Asked[0] | Should -BeLike "${Kind}: Propuesta para Uno: de 120 a 160 FPS.*¿Aplicar 160 FPS?"
        ($Asked[0] -like '*Los 120 FPS de ahora los elegiste tú.*volver a ponerlos*') | Should -Be $Says
        $Did | Should -Be @('Propuesta descartada: no se ha cambiado nada.')
        $script:Answer = $true
        Invoke-JuicerGuiCalibrationProposal $proposal @{ Id = 'custom:uno'; Name = 'Uno' } $Manual
        $Did[-1] | Should -Be 'GameCalApply'
    }

    It 'la página lleva lo que se sabe del juego antes de medir, y los datos sólo si son de este juego' {
        [void](New-FakeMachine)
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerGameStatus { @{ Id = 'custom:uno'; Name = 'Uno'; Launcher = 'custom'; Dir = ''; Exe = 'uno.exe'; ExeName = 'uno.exe'; Fps = $null } }
        Mock -ModuleName WinJuicer Get-JuicerGpuCount { 1 }
        Mock -ModuleName WinJuicer Test-JuicerGameNoKey { $true }
        Mock -ModuleName WinJuicer Get-JuicerShaderWarning { 'Ha cambiado el driver.' }
        Mock -ModuleName WinJuicer Get-JuicerBenchNote { 'Usa su prueba.' }
        Mock -ModuleName WinJuicer Get-JuicerPacerProof { @{ Kind = 'Igual'; Severity = 'Info'; Title = 'Con y sin'; Detail = 'x' } }
        Mock -ModuleName WinJuicer Get-JuicerPendingVerify { @{ Exe = 'uno.exe'; New = 160 } }
        Mock -ModuleName WinJuicer Get-JuicerPreviousFrameResult { @{ Date = '2026-01-01T10:00:00'; AvgFps = 160; Low1 = 120; Steady = 95; JitterMs = 0.2; Latency = 20; ClickLatency = 31.5; Clicks = 18; LimiterWait = $true } }
        $script:RawOf = 'uno.exe'
        Mock -ModuleName WinJuicer Get-JuicerRawCapture { @{ Path = 'x.csv'; Application = $script:RawOf } }
        $p = Get-JuicerGuiGamePage @{ Id = 'custom:uno'; ExeName = 'uno.exe' }
        $p.NoKey | Should -BeTrue
        @($p.ShaderWarn, $p.Bench, $p.Proof.Title, $p.Verify.New) | Should -Be @('Ha cambiado el driver.', 'Usa su prueba.', 'Con y sin', 160)
        @($p.Last.ClickLatency, $p.Last.Clicks, $p.Last.LimiterWait) | Should -Be @(31.5, 18, $true)
        $p.Raw.Path | Should -Be 'x.csv'
        $script:RawOf = 'otro.exe'
        (Get-JuicerGuiGamePage @{ Id = 'custom:uno'; ExeName = 'uno.exe' }).Raw | Should -BeNullOrEmpty
    }
}

Describe 'Ventana: las novedades, una vez por versión' {
    BeforeAll {
        $script:Notes = @(
            @{ Title = '3 de mayo de 2024'; Date = [datetime]'2024-05-03'; Lines = @('Uno.', 'Dos.', 'Tres.', 'Cuatro.') }
            @{ Title = '1 de mayo de 2024'; Date = [datetime]'2024-05-01'; Lines = @('Cinco.') }
            @{ Title = '1 de abril de 2024'; Date = [datetime]'2024-04-01'; Lines = @('Seis.') }
        )
    }

    It 'la primera vez que se abre Win Juicer en un PC no cuenta nada' {
        Get-JuicerGuiNews $Notes '' $true | Should -BeNullOrEmpty
    }

    It 'viniendo de una versión que no lo apuntaba, las de ésta y no todas' {
        $n = Get-JuicerGuiNews $Notes '' $false
        $n.Title | Should -Be 'Novedades del 3 de mayo de 2024'
        $n.Text | Should -Be "· Uno.`n· Dos.`n· Tres."
        $n.More | Should -BeTrue
        $n.All | Should -BeLike 'Novedades de Win Juicer*Cuatro.'
        $n.All | Should -Not -Match 'Cinco'
    }

    It 'las que se han saltado también están, en «Ver todas»' {
        $n = Get-JuicerGuiNews $Notes '1 de abril de 2024' $false
        $n.Title | Should -Be 'Novedades del 3 de mayo de 2024'
        $n.All | Should -BeLike '*Cuatro.*1 de mayo de 2024*Cinco.'
        $n.All | Should -Not -Match 'Seis'
    }

    It 'las ya vistas no vuelven, y si caben enteras no hay más que ver' {
        Get-JuicerGuiNews $Notes '3 de mayo de 2024' $false | Should -BeNullOrEmpty
        Get-JuicerGuiNews @() '' $false | Should -BeNullOrEmpty
        (Get-JuicerGuiNews @($Notes[1]) '' $false).More | Should -BeFalse
    }
}

Describe 'Ventana: «Listo para jugar», con el botón que lo arregla' {
    It '<Case>' -ForEach @(
        @{ Case = 'lo que un ajuste arregla'; Line = @{ Key = 'modo'; Ok = $false; Fix = 'juegos.modo' }; Text = 'Activar'; Fix = 'juegos.modo' }
        @{ Case = 'lo que se quita, dicho así'; Line = @{ Key = 'grabacion'; Ok = $false; Fix = 'juegos.grabacion' }; Text = 'Desactivar la grabación'; Fix = 'juegos.grabacion' }
        @{ Case = 'lo que se cambia en Configuración'; Line = @{ Key = 'monitor'; Ok = $false; Open = 'ms-settings:display-advanced' }; Text = 'Abrir Configuración'; Open = 'ms-settings:display-advanced' }
        @{ Case = 'lo que ya está bien, nada'; Line = @{ Key = 'modo'; Ok = $true; Fix = 'juegos.modo' } }
        @{ Case = 'lo que ya está aplicado, nada'; Line = @{ Key = 'hags'; Ok = $false; Fix = 'juegos.hags' } }
        @{ Case = 'lo que no conviene en este PC, nada'; Line = @{ Key = 'ventana'; Ok = $false; Fix = 'juegos.ventana' } }
        @{ Case = 'lo que no se sabe cómo está, nada'; Line = @{ Key = 'x'; Ok = $false; Fix = 'no.se.sabe' } }
        @{ Case = 'lo que se arregla en la BIOS, nada'; Line = @{ Key = 'rebar'; Ok = $false } }
        @{ Case = 'la seguridad basada en virtualización, nunca'; Line = @{ Key = 'vbs'; Ok = $false; Fix = 'seguridad.integridad'; Open = 'ms-settings:x' } }
    ) {
        $states = @{ 'juegos.modo' = @{ State = 'Pendiente' }; 'juegos.grabacion' = @{ State = 'Parcial' }; 'juegos.hags' = @{ State = 'Aplicado' }; 'juegos.ventana' = @{ State = 'Pendiente' }; 'seguridad.integridad' = @{ State = 'Pendiente' } }
        $do = Get-JuicerGuiReadyAction -Line $Line -States $states -Advice @{ 'juegos.ventana' = @{ Verdict = 'NoRecomendado' } }
        [string]$do.Text | Should -Be ([string]$Text)
        [string]$do.Fix | Should -Be ([string]$Fix)
        [string]$do.Open | Should -Be ([string]$Open)
    }

    It 'al volver a la ventana se mira otra vez: <Case>' -ForEach @(
        @{ Case = 'tras abrir Configuración, siempre'; Asked = $true; Age = 1; Lines = @(); Due = $true }
        @{ Case = 'algo que se cambia en Windows, pasado un minuto'; Asked = $false; Age = 61; Lines = @(@{ Key = 'monitor'; Ok = $false; Open = 'ms-settings:display-advanced' }); Due = $true }
        @{ Case = 'el portátil con batería, pasado un minuto'; Asked = $false; Age = 61; Lines = @(@{ Key = 'bateria'; Ok = $false }); Due = $true }
        @{ Case = 'lo mismo, antes del minuto: no'; Asked = $false; Age = 59; Lines = @(@{ Key = 'bateria'; Ok = $false }); Due = $false }
        @{ Case = 'lo de la BIOS o lo que espera un reinicio: no'; Asked = $false; Age = 61; Lines = @(@{ Key = 'rebar'; Ok = $false }, @{ Key = 'hags'; Ok = $false }); Due = $false }
        @{ Case = 'todo bien: no'; Asked = $false; Age = 6000; Lines = @(@{ Key = 'monitor'; Ok = $true; Open = 'ms-settings:x' }); Due = $false }
    ) {
        Test-JuicerGuiReadyDue -Asked $Asked -Age $Age -Lines $Lines | Should -Be $Due
    }

    It 'la ventana lo mira al ponerse delante' {
        $text = Get-Content -LiteralPath (Join-Path $Root 'src/Gui.ps1') -Raw -Encoding UTF8
        $text | Should -Match '\$win\.Add_Activated\(\{ Update-JuicerGuiReadyOnReturn \}\)'
    }

    It 'cada pestaña a la que manda un problema tiene su botón' {
        $sent = @(foreach ($f in 'Audit.ps1', 'Tuning.ps1') {
                $text = Get-Content -LiteralPath (Join-Path $Root "src/$f") -Raw -Encoding UTF8
                [regex]::Matches($text, "-Go [^\r\n]*'(Tab\w+)'") | ForEach-Object { $_.Groups[1].Value }
            }) | Select-Object -Unique
        @($sent).Count | Should -BeGreaterThan 1
        $places = & $Wj { $script:GuiPlaces }
        @($sent | Where-Object { -not $places.ContainsKey($_) }) | Should -BeNullOrEmpty
        # The findings of the network send to a tab that is in a variable, which that search does not see.
        $places[(& $Wj { $script:HomeNetTab })] | Should -Be 'Mi red'
        # And the ones the review sets by the place its text names.
        $named = & $Wj { $script:FindingPlaces }
        foreach ($name in $named.Keys) { $places[[string]$named[$name]] | Should -Be $name }
    }
}

Describe 'Ventana: cómo ha ido un juego' {
    BeforeAll {
        function New-TrendPoint {
            param([string]$Date, [double]$Fps, [double]$Low = 0, [string]$Driver = '', [switch]$New, [switch]$Apart)
            @{ Date = $Date; AvgFps = $Fps; Low1 = $Low; Cap = 0; Driver = $Driver; DriverChanged = [bool]$New; Comparable = -not $Apart }
        }
    }

    It 'la escala tiene tres o cuatro valores redondos que lo abarcan todo: <_>' -ForEach @('60', '0.5', '143,151', '170.2,171.1,151', '58,61,240', '999,12', '101,149', '51,99') {
        $values = @($_ -split ',' | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
        $s = Get-JuicerTrendScale $values
        $s.Ticks.Count | Should -BeIn 3, 4
        $s.Low | Should -BeLessOrEqual ($values | Measure-Object -Minimum).Minimum
        $s.High | Should -BeGreaterOrEqual ($values | Measure-Object -Maximum).Maximum
        $s.High - $s.Low | Should -BeGreaterOrEqual 20 -Because 'dos FPS de diferencia no son una caída'
        $s.Ticks[-1] | Should -Be $s.High
    }

    It 'reparte las medidas por igual, dentro del dibujo, y no escribe un driver encima de otro' {
        $points = @(
            (New-TrendPoint '2024-05-01T20:00:00' 100 70 '552.22'), (New-TrendPoint '2024-05-02T20:00:00' 110 0 '555.85' -New)
            (New-TrendPoint '2024-05-02T20:10:00' 90 60 '556.12' -New -Apart), (New-TrendPoint '2024-05-03T20:00:00' 102 80 '556.12'), (New-TrendPoint '2024-06-01T20:00:00' 111 81 '560.70' -New)
        )
        $at = Get-JuicerTrendLayout $points 400 180
        $at.Columns.Count | Should -Be 5
        $steps = @(for ($i = 1; $i -lt 5; $i++) { [Math]::Round($at.Columns[$i].X - $at.Columns[$i - 1].X, 3) })
        @($steps | Select-Object -Unique).Count | Should -Be 1
        foreach ($p in $at.Columns) {
            $p.X | Should -BeGreaterThan $at.Left
            $p.X | Should -BeLessThan $at.Right
            $p.Avg | Should -BeGreaterOrEqual $at.Top
            $p.Avg | Should -BeLessOrEqual $at.Bottom
        }
        $at.Columns[0].Avg | Should -BeLessThan $at.Columns[0].Low1 -Because 'más FPS es más arriba'
        $null -eq $at.Columns[1].Low1 | Should -BeTrue -Because 'no se midió: no es un cero'
        $at.Columns[2].Comparable | Should -BeFalse
        # The second change is too close to write its name; the last one has no room on its right.
        @($at.Columns | ForEach-Object { $_.Driver }) | Should -Be @('', 'Driver 555.85', '', '', 'Driver 560.70')
        $at.Columns[4].DriverX | Should -BeLessThan $at.Columns[4].X
        $at.Columns[1].DriverX | Should -BeGreaterThan $at.Columns[1].X
    }

    It 'lo dice también por escrito, con lo que no se compara y los drivers' {
        Format-JuicerTrendText $null | Should -BeLike 'Todavía no has medido este juego.*'
        Format-JuicerTrendText @{ Points = @(); Summary = '' } | Should -BeLike 'Todavía no has medido este juego.*'
        Format-JuicerTrendText @{ Points = @((New-TrendPoint '2024-05-01T20:00:00' 100 70)); Summary = '' } | Should -Be 'Mide este juego otra vez para ver cómo evoluciona.'
        $points = @(
            (New-TrendPoint '2024-04-01T20:00:00' 60 40 '552.22' -Apart), (New-TrendPoint '2024-05-01T20:00:00' 100.4 70 '552.22')
            (New-TrendPoint '2024-05-03T20:00:00' 110 80 '555.85' -New)
        )
        # As PowerShell 7 reads it from the file.
        $points[2].Date = [datetime]'2024-05-03T20:00:00'
        $text = Format-JuicerTrendText @{ Points = $points; Summary = 'Lo que ha cambiado.' }
        $text | Should -BeLike '3 medidas. La última, del 3 de mayo de 2024: 110 FPS de media y 80 en el 1 % bajo.*'
        $text | Should -BeLike '*La más antigua de las que se pueden comparar con ella, del 1 de mayo de 2024: 100 FPS de media y 70*'
        $text | Should -BeLike '*1 se hizo en otras condiciones*Driver nuevo de la gráfica: 555.85 (3 de mayo de 2024).*Lo que ha cambiado.'
    }

    It 'cada medida se explica sola, y si no se compara lo dice' {
        $now = [datetime]'2024-05-04T10:00:00'
        $p = New-TrendPoint '2024-05-03T20:05:00' 170.4 151 '555.85' -New -Apart
        $p.Cap = 171
        $lines = @((Format-JuicerTrendPoint $p -Now $now) -split "`n")
        $lines | Should -Be @('Ayer, 20:05', 'Media: 170 FPS · 1 % bajo: 151', 'Con el ritmo a 171 FPS', 'Driver de la gráfica: 555.85 (nuevo)', 'Hecha en otras condiciones: no se compara con la última.')
        Format-JuicerTrendPoint @{ Date = 'no es una fecha'; AvgFps = 60; Low1 = 0; Comparable = $true } -Now $now | Should -Be 'Media: 60 FPS'
    }
}

Describe 'Ventana: lo que hacen sus tareas nuevas' {
    It 'sólo se apunta la revisión que se ha pedido: <Asked>' -ForEach @(@{ Asked = $true; Trend = 'Uno menos.'; Times = 1 }, @{ Asked = $false; Trend = ''; Times = 0 }) {
        Mock -ModuleName WinJuicer Get-JuicerAudit { @{ Area = 'Juegos'; Severity = 'Medio'; Title = 'x'; Detail = '' } }
        Mock -ModuleName WinJuicer Update-JuicerAuditState { if (-not $AsParts) { throw 'las dos frases van aparte' }; @{ Trend = 'Uno menos.'; Facts = 'Otro driver.' } }
        $sync = @{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false; AuditAsked = $Asked }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Audit } $sync @{}
        @($r.Findings).Count | Should -Be 1
        $r.Trend | Should -Be $Trend
        $r.Facts | Should -Be $(if ($Asked) { 'Otro driver.' } else { '' })
        $r.Asked | Should -Be $Asked
        $sync.Mutating | Should -BeFalse
        Should -Invoke -ModuleName WinJuicer Update-JuicerAuditState -Times $Times -Exactly
    }

    It 'lo dicho sobre si el monitor es OLED: <Said>' -ForEach @(@{ Said = 'Si'; Saved = 'True' }, @{ Said = 'No'; Saved = 'False' }, @{ Said = 'Auto'; Saved = 'nada' }) {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { @{ Display = @{ Monitor = 'x' }; Info = $null } }
        Mock -ModuleName WinJuicer Set-JuicerMonitorOled { $script:Seen += $(if ($null -eq $Oled) { 'nada' } else { [string]$Oled }) }
        Mock -ModuleName WinJuicer Get-JuicerGuiLimiter { @{ Limits = @() } }
        $null = & $Wj { param($Sync, $A) & $script:GuiWork.MonitorOled } @{ Status = '' } @{ Oled = $Said }
        $Seen | Should -Be @($Saved)
    }

    It 'sin poder leer el diario no hay nada que confirmar, y se dice por qué' {
        Mock -ModuleName WinJuicer Get-JuicerUninstallPlan { throw 'el diario está dañado' }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.UninstallPlan } @{ Status = '' } @{}
        $r.Plan | Should -BeNullOrEmpty
        $r.Error | Should -Be 'el diario está dañado'
    }

    It 'quitar Win Juicer pasa si se conservan los registros, y si se paró dice qué juegos esperan' {
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $false; Results = @(@{ Id = 'a' }); Message = "Registros: $KeepRecords" } }
        Mock -ModuleName WinJuicer Get-JuicerPacerPending { 'cs2.exe' }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Uninstall } @{ Status = '' } @{ Keep = $true }
        $r.Message | Should -Be 'Registros: True'
        $r.Ok | Should -BeFalse
        @($r.Pending) | Should -Be @('cs2.exe')
        @($r.Results).Count | Should -Be 1
        @($r.Gone).Count | Should -Be 0
        # Which ones cannot come back: the window offers to take them off the list.
        Mock -ModuleName WinJuicer Invoke-JuicerUninstall { @{ Ok = $false; Results = @(); Message = 'x'; Gone = @('app:uno', 'app:dos'); OnlyGone = $true } }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Uninstall } @{ Status = '' } @{ Keep = $true }
        $r.Gone | Should -Be @('app:uno', 'app:dos')
    }

    It 'al sacar una app de Deshacer dice si ya se puede quitar Win Juicer: <Case>' -ForEach @(
        @{ Case = 'no queda nada más'; Again = $true; Left = 0; Offer = $true }
        @{ Case = 'queda otro cambio'; Again = $true; Left = 1; Offer = $false }
        @{ Case = 'no se estaba quitando'; Again = $false; Left = 0; Offer = $false }
    ) {
        $script:LeftOver = New-Object System.Collections.ArrayList
        if ($Left) { [void]$LeftOver.Add(@{ Id = 'a'; Title = 'Uno'; Reboot = 'No'; Actions = @() }) }
        Mock -ModuleName WinJuicer Clear-JuicerRemovedApp { return }
        Mock -ModuleName WinJuicer Read-JuicerJournalSafe { , $script:LeftOver }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.ForgetApp } @{ Status = '' } @{ Ids = @('app:uno'); Again = $Again }
        $r.Again | Should -Be $Offer
        Should -Invoke -ModuleName WinJuicer Clear-JuicerRemovedApp -Times 1 -Exactly -ParameterFilter { $Id -eq 'app:uno' }
    }

    It 'la vigilancia del ajuste fino: se pone, se quita, o se queda como estaba si desde aquí no se puede decidir' {
        foreach ($n in 'Save-JuicerTuneRecord', 'Register-JuicerTuneWatch', 'Unregister-JuicerTuneWatch', 'Get-JuicerVideoControllers', 'Get-JuicerCpuInfo', 'Get-JuicerTuneGuideFindings', 'Get-JuicerTuneCheck', 'Read-JuicerTuneRecord') { Mock -ModuleName WinJuicer $n { return } }
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $false }
        Mock -ModuleName WinJuicer Test-JuicerTuneWatch { $true }
        foreach ($watch in $true, $false, $null) { $null = & $Wj { param($Sync, $A) & $script:GuiWork.FineTune } @{ Status = '' } @{ Save = $true; Cpu = 'x'; Gpu = ''; Tool = ''; Watch = $watch } }
        Should -Invoke -ModuleName WinJuicer Save-JuicerTuneRecord -Times 3 -Exactly
        Should -Invoke -ModuleName WinJuicer Register-JuicerTuneWatch -Times 1 -Exactly
        Should -Invoke -ModuleName WinJuicer Unregister-JuicerTuneWatch -Times 1 -Exactly
    }

    It 'un clic en Arranque dice de quién era y qué se ha pedido' {
        Mock -ModuleName WinJuicer Set-JuicerStartupItem { @{ Id = 'x'; Title = 'Inicio'; Outcome = 'Aplicado'; Message = ''; Reboot = 'Sesion' } }
        Mock -ModuleName WinJuicer Get-JuicerStartupReview { return }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Startup } @{ Status = '' } @{ Program = @{ Id = 'run:a'; Name = 'Asistente' }; Enable = $false }
        $r.Item.Id | Should -Be 'run:a'
        $r.Item.Name | Should -Be 'Asistente'
        $r.Item.Enable | Should -BeFalse
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.Startup } @{ Status = '' } @{}
        $r.Item | Should -BeNullOrEmpty
        $r.Results | Should -BeNullOrEmpty
        # Only the one that was asked for: reading the list changes nothing.
        Should -Invoke -ModuleName WinJuicer Set-JuicerStartupItem -Times 1 -Exactly
    }

    It 'ningún dato de una tarea se llama como algo que toda tabla ya tiene: sin él no saldría vacío' {
        $text = & $Wj { (@($script:GuiWork.Values) | ForEach-Object { $_.ToString() }) -join "`n" }
        [regex]::Matches($text, '\$A\.(Item|Keys|Values|Count)\b').Count | Should -Be 0
    }
}

Describe 'Ventana: Arranque no se mueve al pulsar' {
    BeforeAll {
        function New-Program {
            param([string]$Id, [bool]$Enabled = $true, [double]$Delay = 0)
            @{ Id = $Id; Name = "Programa $Id"; Enabled = $Enabled; BootDelay = $Delay }
        }
    }

    It 'la primera vez, lo encendido y lo más lento delante; después, cada uno en su sitio' {
        $items = @((New-Program 'a'), (New-Program 'b' $false), (New-Program 'c' $true 9))
        (@(Get-JuicerGuiStartupOrder -Items $items -Order $null) | ForEach-Object { $_.Id }) -join '' | Should -Be 'cab'
        # One is switched off and another one appears: nothing jumps, and the new one goes to the end.
        $items = @((New-Program 'a'), (New-Program 'b'), (New-Program 'c' $false), (New-Program 'd' $true 20))
        (@(Get-JuicerGuiStartupOrder -Items $items -Order @('c', 'a', 'b', 'ya-no-esta')) | ForEach-Object { $_.Id }) -join '' | Should -Be 'cabd'
        @(Get-JuicerGuiStartupOrder -Items @() -Order @('a')).Count | Should -Be 0
    }

    It 'lo que dice después de un clic es lo que hay: <Case>' -ForEach @(
        @{ Case = 'apagado'; Enable = $false; Now = $false; Outcome = 'Aplicado'; Message = ''; Says = 'Programa a: ya no arranca con Windows.' }
        @{ Case = 'encendido al deshacerlo'; Enable = $true; Now = $true; Outcome = 'Deshecho'; Message = ''; Says = 'Programa a: vuelve a arrancar con Windows.' }
        @{ Case = 'no se deja'; Enable = $false; Now = $true; Outcome = 'NoAplica'; Message = 'Lo cambia Windows.'; Says = 'Programa a: Lo cambia Windows.' }
        @{ Case = 'con error, que va en su mensaje'; Enable = $false; Now = $false; Outcome = 'Error'; Message = 'Acceso denegado'; Says = '' }
    ) {
        Format-JuicerGuiStartupDone -Item @{ Id = 'a'; Name = 'Programa a'; Enable = $Enable } -Items @(New-Program 'a' $Now) -Results @(@{ Outcome = $Outcome; Message = $Message }) | Should -Be $Says
    }
}

Describe 'Ventana: lo que no se puede aplicar dice por qué' {
    AfterEach { & $Wj { $script:Gui = $null } }

    It '<Case>' -ForEach @(
        @{ Case = 'no aplica'; State = 'NoAplica'; Reason = 'Tu gráfica no lo admite.'; Says = 'no aplica'; Why = 'Tu gráfica no lo admite.' }
        @{ Case = 'es de otra cuenta'; State = 'NoAplica'; Reason = 'La cuenta.'; Says = 'no se aplica desde aquí'; Why = 'Es cosa de tu usuario, y Win Juicer está abierto con otra cuenta.' }
        @{ Case = 'sin leer: sin el error en bruto'; State = 'Error'; Reason = 'Excepción 0x80070005'; Says = 'sin leer'; Why = 'No se ha podido leer su estado.' }
        @{ Case = 'sin aplicar: nada'; State = 'Pendiente'; Reason = ''; Says = ''; Why = '' }
    ) {
        [void](Set-FakeGui @{ AccountReason = 'La cuenta.' })
        $out = Get-JuicerGuiLeftOut $State $Reason
        $out.Says | Should -Be $Says
        $out.Why | Should -Be $Why
    }
}

Describe 'Ventana: el DNS elegido no se pierde al volver a leer' {
    It '<Case>' -ForEach @(
        @{ Case = 'elegido y sin aplicar'; Now = 'Cloudflare'; Chosen = 'Quad9'; Pick = 'Quad9' }
        @{ Case = 'sin elegir, el que hay'; Now = 'Cloudflare'; Chosen = ''; Pick = 'Cloudflare' }
        @{ Case = 'uno que no está en la lista: ninguno'; Now = 'Otro'; Chosen = ''; Pick = '' }
        @{ Case = 'sin adaptadores: ninguno'; Now = ''; Chosen = ''; Pick = '' }
    ) {
        Get-JuicerGuiDnsPick -Now $Now -Chosen $Chosen | Should -Be $Pick
    }
}

Describe 'Ventana: lo que no conviene se dice antes de aplicarlo' {
    BeforeEach {
        [void](New-FakeMachine)
        $script:Asked = @()
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:Asked += $Text; $false }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'no se ha dicho que sí' }
    }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'con su motivo, venga de un perfil o de uno suelto; y si no hay ninguno, nada' {
        [void](Set-FakeGui @{ Snapshot = @{ States = @{} }; Advice = @{ 'energia.plan' = @{ Verdict = 'NoRecomendado'; Reason = 'En un portátil gasta batería y da calor.' }; 'juegos.modo' = @{ Verdict = 'Recomendado'; Reason = 'x' } } })
        $title = [string](Find-JuicerTweak 'energia.plan').Title
        Invoke-JuicerGuiApply @('energia.plan', 'juegos.modo')
        $Asked[0].Contains("No conviene en este equipo:`n· ${title}: En un portátil gasta batería y da calor.`n`n¿Seguir?") | Should -BeTrue
        Invoke-JuicerGuiApply @('juegos.modo')
        $Asked[1] | Should -Not -BeLike '*No conviene*'
        # The advice could not be read: as before.
        [void](Set-FakeGui @{ Snapshot = @{ States = @{} }; Advice = $null })
        Invoke-JuicerGuiApply @('energia.plan')
        $Asked[2] | Should -Not -BeLike '*No conviene*'
    }
}

Describe 'Ventana: lo que hacen las tareas de «Mi red»' {
    BeforeEach { $script:Sync = @{ Status = ''; Mutating = $false; Closing = $false; Cancel = $false } }

    It 'medir: lo que se ha pedido llega entero, y mientras se guarda consta que se está cambiando algo' {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { @{ Line = 'Por cable' } }
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet {
            $script:Seen += "$Load $OwnLoad $AllowMetered $Setup $CityMs"
            & $OnStatus 'En calma…'
            $script:Seen += $script:Sync.Status
            $script:Seen += [string](& $ShouldStop)
            & $OnWrite $true
            $script:Seen += "guardando: $($script:Sync.Mutating)"
            & $OnWrite $false
            $script:Seen += "guardado: $($script:Sync.Mutating)"
            @{ Verdict = @{ Id = 'bien' }; Cancelled = $false }
        }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.HomeNet } $Sync @{ Load = $true; OwnLoad = $false; AllowMetered = $true; Setup = 'Plc'; CityMs = 70 }
        $Seen | Should -Be @('True False True Plc 70', 'En calma…', 'False', 'guardando: True', 'guardado: False')
        $r.Run.Verdict.Id | Should -Be 'bien'
        $r.State.Line | Should -Be 'Por cable'
    }

    It 'parar la vigilancia: lo que se ha dicho en esta sesión llega, y al guardar consta' {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { @{ Line = 'Por wifi' } }
        Mock -ModuleName WinJuicer Stop-JuicerNetWatch {
            $script:Seen += $Setup
            & $OnWrite $true
            $script:Seen += [string]$script:Sync.Mutating
            & $OnWrite $false
            @{ Summary = 'x'; Advice = @() }
        }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.NetWatchStop } $Sync @{ Setup = 'Mesh' }
        $Seen | Should -Be @('Mesh', 'True')
        $Sync.Mutating | Should -BeFalse
        $r.Watch.Summary | Should -Be 'x'
    }

    It 'con un juego abierto no mide, y no es un fallo; cualquier otro error sí' {
        $script:Why = 'Tienes un juego abierto: ciérralo y mide después.'
        Mock -ModuleName WinJuicer Invoke-JuicerHomeNet { throw $script:Why }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.HomeNet } $Sync @{ Load = $true }
        $r.Refused | Should -Be $Why
        $script:Why = 'se ha roto otra cosa'
        { & $Wj { param($Sync, $A) & $script:GuiWork.HomeNet } $Sync @{ Load = $true } } | Should -Throw '*otra cosa*'
    }

    It 'la respuesta y el olvido van antes de mirar cómo está, y si no se puede mirar se sabe' {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Set-JuicerHomeNetSetup { $script:Seen += "$Setup $($script:Sync.Mutating)"; @{ Saved = $true; Why = '' } }
        Mock -ModuleName WinJuicer Remove-JuicerHomeNet { $script:Seen += "olvidar $($script:Sync.Mutating)"; $true }
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { $script:Seen += "mirar $($script:Sync.Mutating)"; throw 'el driver del wifi no contesta' }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.NetState } $Sync @{ Setup = 'Mesh' }
        $Seen | Should -Be @('Mesh True', 'mirar False')
        $r.Set.Saved | Should -BeTrue
        $r.Setup | Should -Be 'Mesh'
        $r.State | Should -BeNullOrEmpty
        $script:Seen = @()
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.NetState } $Sync @{ Forget = $true }
        $Seen | Should -Be @('olvidar True', 'mirar False')
        $r.Gone | Should -BeTrue
        # Only looking changes nothing, and says so.
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.NetState } $Sync @{}
        $r.ContainsKey('Gone') | Should -BeFalse
        $r.Set | Should -BeNullOrEmpty
    }

    It 'una prueba consta como un cambio hasta que acaba, también si falla, y ve que se le pide parar' {
        $script:Seen = @()
        Mock -ModuleName WinJuicer Get-JuicerHomeNetState { @{ Line = 'Por wifi' } }
        Mock -ModuleName WinJuicer Invoke-JuicerNetTrial {
            $script:Seen += "$Id $($script:Sync.Mutating) $(& $ShouldStop)"
            $script:Sync.Cancel = $true
            $script:Seen += [string](& $ShouldStop)
            if ($Id -eq 'red.eee') { throw 'la tarjeta no contesta' }
            @{ Kept = $false; Title = 'Ahorro del wifi'; Detail = 'Lo has parado a medias. Lo he dejado como estaba.' }
        }
        $r = & $Wj { param($Sync, $A) & $script:GuiWork.NetTrial } $Sync @{ Id = 'red.wifiahorro' }
        $Seen | Should -Be @('red.wifiahorro True False', 'True')
        $r.Trial.Detail | Should -BeLike 'Lo has parado*'
        $r.State.Line | Should -Be 'Por wifi'
        $Sync.Mutating | Should -BeFalse
        { & $Wj { param($Sync, $A) & $script:GuiWork.NetTrial } $Sync @{ Id = 'red.eee' } } | Should -Throw '*no contesta*'
        $Sync.Mutating | Should -BeFalse
    }
}

Describe 'Ventana: el corte de internet se pregunta antes' {
    BeforeEach {
        [void](New-FakeMachine)
        $script:Asked = @()
        Mock -ModuleName WinJuicer Confirm-JuicerGui { $script:Asked += "$YesText| $Text"; $false }
        Mock -ModuleName WinJuicer Start-JuicerGuiTask { throw 'no se ha dicho que sí' }
        # The first two are only in the list on a PC whose network card needs them.
        Mock -ModuleName WinJuicer Get-JuicerCatalog {
            @{ Id = 'reparar.tarjetared'; Title = 'Tarjeta de red en automático'; Level = 0; Reboot = 'No'; Cost = 'Internet se corta unos segundos.' }
            @{ Id = 'red.eee'; Title = 'Tarjeta de red sin ahorro'; Level = 0; Reboot = 'No'; Cost = 'Internet se corta unos segundos.' }
            @{ Id = 'red.wifiahorro'; Title = 'Wifi sin ahorro'; Level = 0; Reboot = 'No'; Cost = 'Algo de batería.' }
            @{ Id = 'red.cableprimero'; Title = 'El cable primero'; Level = 0; Reboot = 'No'; Cost = 'Ninguno.' }
            @{ Id = 'juegos.modo'; Title = 'Modo de juego'; Level = 1; Reboot = 'No'; Cost = 'Ninguno.' }
        }
        [void](Set-FakeGui @{ Snapshot = @{ States = @{} } })
        & $Wj { $script:Gui.C.ChkKeepRecords = @{ IsChecked = $true } }
    }
    AfterEach { & $Wj { $script:Gui = $null } }

    It 'en la misma pregunta, justo antes de lo que pregunta, y sólo con los dos que cortan' {
        $text = "Se aplicará 1 cambio:`n`n· Uno`n`n¿Seguir?"
        Add-JuicerGuiNetCut $text @('juegos.modo', 'red.wifiescaneo') | Should -Be $text
        $cut = Add-JuicerGuiNetCut $text @('juegos.modo', 'red.eee')
        $cut | Should -Be "Se aplicará 1 cambio:`n`n· Uno`n`nInternet se va a cortar unos segundos. No lo hagas en mitad de una partida. Si la red no vuelve en 20 segundos, se deja como estaba.`n`n¿Seguir?"
        # On undoing, nothing is put back by itself: it is not promised.
        $cut = Add-JuicerGuiNetCut $text @('reparar.tarjetared') -Undo
        $cut | Should -BeLike '*Internet se va a cortar unos segundos. No lo hagas en mitad de una partida.*¿Seguir?'
        $cut | Should -Not -BeLike '*20 segundos*'
    }

    It 'al aplicar desde un problema o al volver a aplicar lo que Windows deshizo' {
        Invoke-JuicerGuiApply @('reparar.tarjetared')
        $Asked[0] | Should -BeLike 'Aplicar| Se aplicará 1 cambio:*se va a cortar unos segundos*20 segundos*¿Seguir?'
        ([regex]::Matches($Asked[0], 'unos segundos')).Count | Should -Be 1 -Because 'no se dice dos veces'
        Invoke-JuicerGuiApply @('red.eee', 'juegos.modo')
        $Asked[1] | Should -BeLike '*2 cambios*se va a cortar unos segundos*'
        Invoke-JuicerGuiApply @('juegos.modo')
        $Asked[2] | Should -Not -BeLike '*cortar*'
    }

    It 'al deshacer uno, todos, o quitar Win Juicer' {
        $script:Entries = @(@{ Id = 'red.eee'; Title = 'Tarjeta de red'; Category = 'Red'; Reboot = 'No'; AppliedAt = '2026-01-01T10:00:00'; Actions = @() })
        Mock -ModuleName WinJuicer Read-JuicerJournalSafe { , $script:Entries }
        Mock -ModuleName WinJuicer Format-JuicerUndoAllConfirm { "Se deshará todo.`n`n¿Seguir?" }
        Mock -ModuleName WinJuicer Format-JuicerUninstallConfirm { "Se irá todo.`n`n¿Quitarlo?" }
        Invoke-JuicerGuiUndoSome @('red.eee')
        Invoke-JuicerGuiUndoAll @()
        Invoke-JuicerGuiUninstall @{ Plan = @{ Entries = $Entries }; Error = '' }
        $Asked.Count | Should -Be 3
        foreach ($text in $Asked) {
            $text | Should -BeLike '*Internet se va a cortar unos segundos. No lo hagas en mitad de una partida.*¿*?'
            $text | Should -Not -BeLike '*20 segundos*'
        }
    }

    It 'y antes de cada ajuste que se prueba desde «Mi red»: <Id>' -ForEach @(
        @{ Id = 'reparar.tarjetared'; Like = 'Aplicar|*se va a cortar unos segundos*20 segundos*' }, @{ Id = 'red.eee'; Like = 'Aplicar|*se va a cortar unos segundos*20 segundos*' }
        @{ Id = 'red.wifiahorro'; Like = 'Probar|*Dura unos dos minutos.*sólo si se nota.*' }, @{ Id = 'red.cableprimero'; Like = 'Probar|*Dura menos de un minuto.*igual o mejor.*' }
    ) {
        Invoke-JuicerGuiNetTrial $Id
        $Asked.Count | Should -Be 1
        $Asked[0] | Should -BeLike $Like
        # The one that neither cuts nor takes any time asks nothing.
        Format-JuicerGuiNetAsk 'red.wifiescaneo' | Should -Be ''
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
        $r.Asked | Should -BeLike '*Se instalarán 2 programas:*Discord*Steam*'
    }

    It 'las apps de la Tienda no se pueden desmarcar en el arranque, y no se prometen' {
        $r = Invoke-InWindow {
            $script:Gui.Startup = @()
            $items = @(
                @{ Id = 'run:a'; Name = 'Asistente'; Kind = 'Run'; Enabled = $true; Verdict = 'Prescindible'; Why = 'sobra'; Command = 'a.exe'; Source = 'Registro' }
                @{ Id = 'store:b'; Name = 'Spotify'; Kind = 'Tienda'; Enabled = $true; ReadOnly = $true; Verdict = 'Prescindible'; Why = 'sobra'; How = 'Se cambia en Configuración'; Command = 'pkg'; Source = 'App de la Tienda' }
            )
            # Something else running: what is clicked waits, and the box shows it as it was left.
            [void]$script:Gui.Queue.Add(@{ Status = 'x'; Work = 'Startup'; Arguments = @{ Program = $items[0]; Enable = $false }; Quiet = $false; First = $false; Key = 'arranque|run:a' })
            Show-JuicerGuiStartup $items
            $script:Gui.Queue.Clear()
            $boxes = @($c.StartupPanel.Children | Where-Object { $_.Tag -is [hashtable] })
            $o = @{ Enabled = @($boxes | ForEach-Object { [bool]$_.IsEnabled }); Checked = @($boxes | ForEach-Object { [bool]$_.IsChecked }) }
            # Its row says where it is changed, and there is a button that goes there while there is any.
            $o.Where = [string]$boxes[1].Content.Children[4].Text
            $o.Door = @([string]$c.BtnStartupStore.Visibility)
            function script:Open-JuicerStartupSettings { $script:Gui.Door = $true }
            Invoke-GuiButton 'BtnStartupStore'
            $o.Went = [bool]$script:Gui.Door
            Invoke-GuiButton 'BtnStartupJunk'
            $o.Asked = [string]$script:Gui.Silent[-1]
            Show-JuicerGuiStartup @($items[0])
            $o.Door += [string]$c.BtnStartupStore.Visibility
            # The protection's task cannot be changed either, but not in Configuración: there is nothing to go to.
            Show-JuicerGuiStartup @(@{ Id = 'task:p'; Name = 'WinJuicer Proteccion'; Kind = 'Task'; Enabled = $true; ReadOnly = $true; Verdict = 'Necesario'; Why = 'mantiene la protección'; How = 'La lleva la protección'; Command = 'x'; Source = 'Tarea' })
            $o.Door += [string]$c.BtnStartupStore.Visibility
            $script:Gui.Window.Close()
            $o
        }
        $r.Enabled | Should -Be @($true, $false)
        $r.Checked | Should -Be @($false, $true)
        $r.Asked | Should -BeLike '*Asistente*'
        $r.Asked | Should -Not -BeLike '*Spotify*'
        $r.Where | Should -Be 'Se cambia en Configuración'
        $r.Door | Should -Be @('Visible', 'Collapsed', 'Collapsed')
        $r.Went | Should -BeTrue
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
            # RivaTuner and an anti-cheat: nothing that puts a pace there, and it says why. One it already has can go.
            $cheat = & $page $changed.Clone()
            $cheat.Engine = 'rtss'; $cheat.AntiCheat = 'BattlEye'; $cheat.AntiCheatNote = 'Tiene BattlEye.'; $cheat.Game.Fps = 0
            $look = { @($c.GamePacerOn.IsEnabled, $c.GamePacerBox.IsEnabled, (-not $script:Gui.Off.ContainsKey('BtnGameCalibrate')), $c.GamePrioOn.IsEnabled) }
            Show-JuicerGuiGamePage $cheat
            $o.Cheat = & $look
            $o.CheatNote = [string]$c.GamePacerNote.Text
            $o.CheatWhy = @([string]$c.GamePacerOn.ToolTip, [string]$c.BtnGameCalibrate.ToolTip)
            $cheat.Game.Fps = 120
            Show-JuicerGuiGamePage $cheat
            $o.CheatSet = & $look
            $cheat.Engine = 'nvidia'; $cheat.Game.Fps = 0
            Show-JuicerGuiGamePage $cheat
            $o.CheatDriver = & $look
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
        $r.Cheat | Should -Be @($false, $false, $false, $true)
        $r.CheatNote | Should -BeLike 'No disponible con RivaTuner en este juego*límite de FPS del propio juego.'
        foreach ($why in $r.CheatWhy) { $why | Should -BeLike '*antitrampas (BattlEye)*' }
        $r.CheatSet | Should -Be @($true, $false, $false, $true)
        $r.CheatDriver | Should -Be @($true, $true, $true, $true)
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
        $r.Note | Should -Not -BeLike 'Lo ha cambiado*'
        $r.Button2 | Should -Be 'Volver a aplicarlos'
        $r.Note2 | Should -BeLike 'Lo ha cambiado una actualización de Windows, otro programa o tú*'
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

    It 'un aviso con una lista muy larga se desplaza por dentro, con sus botones a la vista' {
        $r = Invoke-InWindow {
            $long = "Se aplicarán 80 cambios:`n`n" + ((1..80 | ForEach-Object { "· Ajuste número $_" }) -join "`n") + "`n`n¿Aplicarlos todos?"
            $o = @{}
            foreach ($case in @(@('Question', $long), @('Warning', $long), @('Corto', '¿Quitarlo? Se puede volver a poner.'))) {
                $kind = $(if ($case[0] -eq 'Corto') { 'Question' } else { $case[0] })
                $dialog = New-JuicerGuiDialog (Get-JuicerDialogParts $case[1]) $kind 'YesNo' 'Aplicar' 'Cancelar' 'Entendido' -MaxHeight 500
                $d = $dialog.C
                $d.DialogRoot.Measure((New-Object System.Windows.Size 544, 5000))
                $height = $d.DialogRoot.DesiredSize.Height
                $d.DialogRoot.Arrange((New-Object System.Windows.Rect 0, 0, 544, $height))
                $d.DialogRoot.UpdateLayout()
                $yes = Get-GuiBox $d.DialogYes $d.DialogRoot
                $no = Get-GuiBox $d.DialogNo $d.DialogRoot
                $ask = Get-GuiBox $d.DialogAsk $d.DialogRoot
                $o[$case[0]] = @{
                    Height = $height; Bottom = [Math]::Max($yes.Bottom, $no.Bottom); Right = $no.Right; AskBottom = $ask.Bottom; ButtonsTop = $yes.Top; Asks = [string]$d.DialogAsk.Text
                    Scrolls = $d.DialogBody.ExtentHeight -gt $d.DialogBody.ViewportHeight + 1
                    Labels = @([string]$d.DialogYes.Content, [string]$d.DialogNo.Content); Enter = @([bool]$d.DialogYes.IsDefault, [bool]$d.DialogNo.IsDefault); Esc = @([bool]$d.DialogYes.IsCancel, [bool]$d.DialogNo.IsCancel)
                }
                $dialog.Window.Close()
            }
            $dialog = New-JuicerGuiDialog (Get-JuicerDialogParts 'Hecho.') 'Information' 'OK' 'Aplicar' 'Cancelar' 'Entendido'
            $o.One = @{ Yes = [string]$dialog.C.DialogYes.Visibility; Text = [string]$dialog.C.DialogNo.Content; Enter = [bool]$dialog.C.DialogNo.IsDefault }
            $dialog.Window.Close()
            # In the tests nobody clicks: what it would say is kept, and every question is a «No».
            $o.Answer = Confirm-JuicerGui 'Se instalarán 2 programas:' -YesText 'Instalar' -List 'Discord', 'Steam'
            $o.Kept = [string]$script:Gui.Silent[-1]
            $script:Gui.Window.Close()
            $o
        }
        foreach ($kind in 'Question', 'Warning') {
            $r[$kind].Height | Should -BeLessOrEqual 500
            $r[$kind].Bottom | Should -BeLessOrEqual $r[$kind].Height
            $r[$kind].Right | Should -BeLessOrEqual 544
            $r[$kind].AskBottom | Should -BeLessOrEqual $r[$kind].ButtonsTop
            $r[$kind].Asks | Should -Be '¿Aplicarlos todos?'
            $r[$kind].Scrolls | Should -BeTrue
            $r[$kind].Labels | Should -Be @('Aplicar', 'Cancelar')
            $r[$kind].Esc | Should -Be @($false, $true)
        }
        $r.Question.Enter | Should -Be @($true, $false)
        $r.Warning.Enter | Should -Be @($false, $true) -Because 'lo que no se puede deshacer no se hace con un Intro de más'
        $r.Corto.Height | Should -BeLessThan 260
        $r.Corto.Scrolls | Should -BeFalse
        $r.One.Yes | Should -Be 'Collapsed'
        $r.One.Text | Should -Be 'Entendido'
        $r.One.Enter | Should -BeTrue
        $r.Answer | Should -BeFalse
        $r.Kept | Should -BeLike '*Se instalarán 2 programas:*· Discord*· Steam*'
    }

    It 'lo que no se puede deshacer no se hace con un Intro de más: ahí el botón de siempre es el que no hace nada' {
        $r = Invoke-InWindow {
            # What some of them look up before asking, already found.
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Options = "$Status$Arguments$First$Quiet$Failed$Key$Dequeued"
                if ($Work -notin 'CleanupPreview', 'NetWarning') { throw "no se ha dicho que sí: $Work" }
                & $Done @{ Lines = @('Temporales: 1 GB'); Warn = 'Borra la IP fija.' }
            }
            function script:Start-JuicerModuleWindow { throw 'no se ha dicho que sí' }
            function script:Start-JuicerWinget { throw 'no se ha dicho que sí' }
            function script:Test-JuicerWinget { $true }
            # The kind is what decides which button Enter presses.
            $kind = { ([string]@($script:Gui.Silent)[-1]) -replace '(?s)\].*$', ']' }
            $o = @{ Kinds = @{} }
            foreach ($name in 'BtnCleanup', 'BtnNetReset', 'BtnWuReset', 'BtnMeasureReset', 'BtnPacerForget', 'BtnFineForget') {
                $script:Gui.Silent.Clear()
                Invoke-GuiButton $name
                $o.Kinds[$name] = & $kind
                if ($name -eq 'BtnCleanup') { $o.Cleanup = [string]@($script:Gui.Silent)[-1] }
            }
            $script:Gui.Silent.Clear()
            Invoke-JuicerGuiForgetApp @('app:Microsoft.WindowsMaps')
            $o.Kinds['Quitar de la lista'] = & $kind
            Show-JuicerGuiApps
            $script:Gui.InstallChecks['Valve.Steam'].Check.IsChecked = $true
            Invoke-JuicerGuiWinget 'uninstall'
            $o.Kinds['Desinstalar'] = & $kind
            Invoke-JuicerGuiWinget 'install'
            $o.Install = & $kind
            $script:Gui.Window.Close()
            $o
        }
        $r.Kinds.Count | Should -Be 8
        foreach ($name in $r.Kinds.Keys) { $r.Kinds[$name] | Should -Be '[Warning]' -Because $name }
        $r.Install | Should -Be '[Question]'
        $r.Cleanup | Should -BeLike '*Temporales: 1 GB*informes de programas que se cerraron solos*¿Seguir?'
    }

    It 'en Empezar todo acaba en el mismo sitio, diga lo que diga cada tarjeta y quepan dos columnas o una' {
        $r = Invoke-InWindow {
            $c.Tabs.SelectedItem = $c.TabHome
            foreach ($n in 'ReadyCard', 'DriftCard', 'NewsCard') { $c[$n].Visibility = 'Visible' }
            $o = @{}
            foreach ($text in 'Corto.', ('Un texto bastante más largo que el otro. ' * 6)) {
                foreach ($n in 'HomeOptimizeNote', 'HomeUndoNote', 'ShieldNote', 'DriftNote', 'NewsText') { $c[$n].Text = $text }
                foreach ($size in @(@(1220, 800), @(960, 620))) {
                    Set-GuiSize $size[0] $size[1]
                    $o["$($size[0]) $($text.Length -gt 10)"] = @{
                        Cards = @($c.HomeCards.Children | ForEach-Object { Get-GuiBox $_ }); Column = ('System.Windows.Controls.Grid' -as [type])::GetColumn($c.HomeSide)
                        Title = (Get-GuiBox $c.HomeHw); Drift = (Get-GuiBox $c.DriftCard); News = (Get-GuiBox $c.NewsCard); Ready = (Get-GuiBox $c.ReadyCard); Shield = (Get-GuiBox $c.ShieldCard); Wide = $c.HomeScroll.ScrollableWidth
                    }
                }
            }
            $script:Gui.Window.Close()
            $o
        }
        $r.Count | Should -Be 4
        foreach ($k in $r.Keys) {
            $at = $r[$k]
            $two = $k -like '1220*'
            $at.Column | Should -Be $(if ($two) { 1 } else { 0 }) -Because $k
            foreach ($left in $at.Cards[0].Left, $at.Cards[2].Left, $at.Drift.Left, $at.News.Left, $(if ($two) { $at.Title.Left } else { $at.Ready.Left })) {
                [Math]::Abs($left - $at.Title.Left) | Should -BeLessThan 1.5 -Because "$k, por la izquierda"
            }
            foreach ($right in $at.Cards[1].Right, $at.Cards[3].Right, $at.News.Right, $(if ($two) { $at.Cards[1].Right } else { $at.Shield.Right })) {
                [Math]::Abs($right - $at.Drift.Right) | Should -BeLessThan 1.5 -Because "$k, por la derecha"
            }
            [Math]::Abs($at.Ready.Right - $at.Shield.Right) | Should -BeLessThan 1.5
            [Math]::Abs($at.Cards[0].Bottom - $at.Cards[1].Bottom) | Should -BeLessThan 1.5
            if ($two) {
                [Math]::Abs($at.Ready.Left - $at.Cards[1].Right - 14) | Should -BeLessThan 1.5
                [Math]::Abs($at.Ready.Top - $at.Drift.Top) | Should -BeLessThan 1.5
            }
            $at.Shield.Right | Should -BeLessThan $(if ($two) { 1220 } else { 960 })
            $at.Wide | Should -Be 0
        }
    }

    It 'el título, el texto y el primer botón de una columna empiezan en el mismo sitio' {
        $r = Invoke-InWindow {
            # Something else running: what going to a tab asks for only waits.
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $script:Gui.GamesLoaded = $true
            Set-JuicerGuiAdvanced $true
            $c.GameTitle.Text = 'Portal 2'
            $c.GameStatus.Text = 'Steam · sin configurar'
            $o = @{}
            foreach ($case in @(
                    @('TabHome', 'HomeOptimizeNote', 'BtnHomeOptimize'), @('TabEquipo', 'AuditPanel', 'BtnAuditRecommended'), @('TabInicio', 'StartupPanel', 'BtnStartupJunk'),
                    @('TabJuegos', 'GameTitle', 'GameStatus', 'BtnGameOptimize', 'GamePacerNote', 'GamePacerOn', 'GameGpuOn', 'BtnGameMeasure'),
                    @('TabRed', 'NetLine', 'NetMeasureText', 'BtnNetMeasure', 'NetWatchNote', 'BtnNetWatch')
                )) {
                $c.Tabs.SelectedItem = $c[$case[0]]
                if ($case[0] -eq 'TabJuegos') { $c.GalleryPage.Visibility = 'Collapsed'; $c.GamePage.Visibility = 'Visible' }
                Set-GuiSize 1220 800
                $o[$case[0]] = @($case | Select-Object -Skip 1 | ForEach-Object { (Get-GuiBox $c[$_]).Left })
            }
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Count | Should -Be 5
        foreach ($tab in $r.Keys) {
            foreach ($left in $r[$tab]) { [Math]::Abs($left - $r[$tab][0]) | Should -BeLessThan 1.5 -Because $tab }
        }
    }

    It 'el aviso de otra versión cabe en una ventana pequeña, y la versión se dice por su fecha' {
        $r = Invoke-InWindow {
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Options = "$Status$Arguments$First$Quiet$Failed$Key$Dequeued"
                if ($Work -ne 'Update') { return }
                $notice = Format-JuicerUpdateNotice -Local '2026.12.9.131' -Latest '2026.12.28.140'
                & $Done @{ Update = @{ Local = '2026.12.9.131'; Latest = '2026.12.28.140'; Command = 'la orden'; Text = $notice.Text; Detail = $notice.Detail } }
            }
            Start-JuicerGuiBackground -NoReading
            Set-GuiSize 960 620
            $o = @{ Shown = [string]$c.UpdatePanel.Visibility; Note = [string]$c.UpdateNote.Text; Tip = [string]$c.UpdatePanel.ToolTip.Text; Mine = [string]$c.VersionNote.Text }
            foreach ($n in 'UpdateNote', 'BtnUpdateNow', 'BtnUpdateCopy', 'ChkAdvanced', 'VersionNote') { $o["At$n"] = Get-GuiBox $c[$n] }
            $script:Gui.Window.Close()
            $o
        }
        $r.Shown | Should -Be 'Visible'
        $r.Note | Should -Be 'Hay una versión nueva de Win Juicer, del 28 de diciembre de 2026.'
        $r.Tip | Should -BeLike '*2026.12.28.140*2026.12.9.131*la orden*'
        # A copy of the repository has no version: it says so, and does not leave a gap.
        $r.Mine | Should -BeLike '*copia de desarrollo'
        $r.AtBtnUpdateNow.Left | Should -BeGreaterThan $r.AtUpdateNote.Left
        $r.AtUpdateNote.Right | Should -BeLessOrEqual $r.AtBtnUpdateNow.Left
        $r.AtBtnUpdateCopy.Left | Should -BeGreaterThan $r.AtBtnUpdateNow.Right
        $r.AtBtnUpdateCopy.Right | Should -BeLessThan 949
        $r.AtChkAdvanced.Right | Should -BeLessThan 949
        $r.AtVersionNote.Right | Should -BeLessOrEqual $r.AtChkAdvanced.Left
    }

    It 'con el teclado se ve dónde se está, y las explicaciones dan tiempo a leerlas' {
        $r = Invoke-InWindow {
            Set-GuiSize 1220 800
            $ring = $script:Gui.Window.FindResource('FocusRing')
            $o = @{ NoRing = @(); Short = @() }
            foreach ($n in 'BtnHomeOptimize', 'BtnHomeGames', 'ChkAdvanced', 'GameFluidez', 'TweakLevel', 'TabHome') { if (-not [object]::Equals($c[$n].FocusVisualStyle, $ring)) { $o.NoRing += $n } }
            $service = 'System.Windows.Controls.ToolTipService' -as [type]
            foreach ($n in 'BtnHomeOptimize', 'BtnMeasure', 'ChkAdvanced', 'GameFluidez', 'TweakLevel', 'SearchBox') { if ($service::GetShowDuration($c[$n]) -ne 60000 -or -not $service::GetShowOnDisabled($c[$n])) { $o.Short += $n } }
            # One written as plain text, long: in lines, not in one that leaves the screen.
            $tip = New-Object System.Windows.Controls.ToolTip
            $tip.Style = $script:Gui.Window.FindResource(('System.Windows.Controls.ToolTip' -as [type]))
            $tip.Content = 'palabra ' * 40
            $tip.Measure((New-Object System.Windows.Size 5000, 5000))
            $o.Width = $tip.DesiredSize.Width
            $o.Height = $tip.DesiredSize.Height
            $script:Gui.Window.Close()
            $o
        }
        $r.NoRing | Should -BeNullOrEmpty
        $r.Short | Should -BeNullOrEmpty
        $r.Width | Should -BeLessOrEqual 502
        $r.Height | Should -BeGreaterThan 50
    }

    It 'el modo avanzado añade sus pestañas detrás de las de siempre' {
        $r = Invoke-InWindow {
            $o = @{ All = @($c.Tabs.Items | ForEach-Object { [string]$_.Name }); Advanced = @($script:AdvancedTabs) }
            Set-JuicerGuiAdvanced $false
            $o.Simple = @($c.Tabs.Items | Where-Object { [string]$_.Visibility -eq 'Visible' } | ForEach-Object { [string]$_.Header })
            $script:Gui.Window.Close()
            $o
        }
        $r.Simple | Should -Be @('Empezar', 'Equipo', 'Juegos', 'Mi red', 'Deshacer')
        @($r.All | Select-Object -Skip 5) | Should -Be $r.Advanced
    }

    It 'un lector de pantalla sabe qué es lo que no lleva texto propio, y de cada app se ve qué es' {
        $r = Invoke-InWindow {
            $names = 'System.Windows.Automation.AutomationProperties' -as [type]
            $o = @{ Bare = @() }
            foreach ($n in $c.Keys) {
                $kind = $c[$n].GetType().Name
                # A button or a box says what it has written on it; one with a drawing inside, nothing.
                $mute = $kind -in 'TextBox', 'ComboBox' -or ($kind -in 'Button', 'CheckBox', 'RadioButton' -and $c[$n].Content -isnot [string] -and $c[$n].Content.GetType().Name -ne 'TextBlock')
                if ($mute -and -not $names::GetName($c[$n])) { $o.Bare += $n }
            }
            # Something else running: what this asks for in the background only waits.
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            Show-JuicerGuiStartup @(@{ Id = 'run:a'; Name = 'Asistente'; Kind = 'Run'; Enabled = $true; Verdict = 'Prescindible'; Why = 'sobra'; Command = 'a.exe'; Source = 'Registro' })
            $o.Startup = $names::GetName(@($c.StartupPanel.Children | Where-Object { $_.Tag -is [hashtable] })[0])
            Show-JuicerGuiDebloat @(@{ Name = 'x.noticias'; Title = 'Noticias'; What = 'Titulares del día.'; Class = 'Seguro'; Need = ''; Retired = '' }, @{ Name = 'x.xbox'; Title = 'Xbox'; What = 'La tienda de juegos.'; Class = 'Seguro'; Need = 'juegas con Game Pass'; Retired = '' })
            $o.App = $names::GetName($script:Gui.AppChecks['x.xbox'].Check)
            $o.Lines = @($script:Gui.AppChecks['x.noticias'].Check.Content.Children | ForEach-Object { [string]$_.Text })
            $o.Needed = @($script:Gui.AppChecks['x.xbox'].Check.Content.Children | ForEach-Object { [string]$_.Text })
            Show-JuicerGuiGallery @(@{ Id = 'custom:uno'; Name = 'Uno'; Launcher = 'custom'; Dir = 'C:\x'; Exe = 'C:\x\uno.exe'; ExeName = 'uno.exe'; Fps = 171 })
            $o.Tile = $names::GetName($script:Gui.Sections[0].Tiles[0].Button)
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Bare | Should -BeNullOrEmpty
        $r.Startup | Should -Be 'Asistente, prescindible'
        $r.App | Should -Be 'Xbox, necesaria en este equipo'
        $r.Lines | Should -Be @('Noticias', 'Titulares del día.')
        $r.Needed | Should -Be @('Xbox', 'La tienda de juegos.', 'Necesaria aquí: juegas con Game Pass')
        $r.Tile | Should -BeLike 'Uno: ?*'
    }

    It 'quitar apps: las de «con cuidado» se preguntan una a una, y con un no se quedan' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $app = { param([string]$Name, [string]$Title, [string]$Class) @{ Name = $Name; Title = $Title; What = 'x'; Class = $Class; Need = ''; Retired = '' } }
            Show-JuicerGuiDebloat @((& $app 'Microsoft.GamingApp' 'App Xbox' 'Cuidado'), (& $app 'Microsoft.WindowsAlarms' 'Reloj y alarmas' 'Opcional'))
            foreach ($n in 'Microsoft.GamingApp', 'Microsoft.WindowsAlarms') { $script:Gui.AppChecks[$n].Check.IsChecked = $true }
            $script:Gui.Silent.Clear()
            Invoke-GuiButton 'BtnDebloatRemove'
            $o = @{ Said = @($script:Gui.Silent | ForEach-Object { [string]$_ }) }
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Said.Count | Should -Be 2
        $r.Said[0] | Should -BeLike '?Warning?*CON CUIDADO: quitar App Xbox*¿Quitarla?'
        $r.Said[1] | Should -BeLike '?Question?*· Reloj y alarmas*Se borra también lo que guarda dentro*¿Seguir?'
        $r.Said[1] | Should -Not -BeLike '*Xbox*'
    }

    It 'lo que se hizo queda escrito en Empezar, y lo que falta para completarlo, con su botón' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $c.Tabs.SelectedItem = $c.TabHome
            $one = { param($Id, $Outcome, $Reboot, $Message) @{ Id = $Id; Title = "Título de $Id"; Outcome = $Outcome; Message = [string]$Message; Reboot = $Reboot; Changes = @() } }
            $end = { param($Results, [bool]$Undo) Complete-JuicerGuiRun @{ Results = $Results; Rp = $null; Pending = $null; Only = $false; Undo = $Undo; Snapshot = @{ States = $states.Clone(); Dns = @(); Changes = @{}; Drift = @() } } }
            $look = {
                @{
                    Card = [string]$c.HomeResult.Visibility; Title = [string]$c.HomeResultTitle.Text; Errors = [string]$c.HomeResultErrors.Text; Said = @($script:Gui.Silent).Count
                    Note = [string]$c.RebootNote.Text; Button = [string]$c.BtnReboot.Visibility; There = [string]$c.BtnHomeReboot.Visibility; Label = [string]$c.BtnReboot.Content
                }
            }
            $o = @{ Before = (& $look) }
            & $end @((& $one 'juegos.modo' 'Aplicado' 'No'), (& $one 'juegos.hags' 'Aplicado' 'Reinicio')) $false
            $o.Good = & $look
            Invoke-GuiButton 'BtnHomeResultAll'
            $o.All = [string]$script:Gui.Silent[-1]
            Invoke-GuiButton 'BtnHomeResultClose'
            $o.Closed = & $look
            # Something went wrong: it is in the card, and a message says it too.
            & $end @((& $one 'ui.carpetas' 'Error' 'No' 'Acceso denegado.')) $false
            $o.Bad = & $look
            # In another tab the card is not in sight.
            $c.Tabs.SelectedItem = $c.TabDeshacer
            & $end @((& $one 'juegos.hags' 'Deshecho' 'Reinicio')) $true
            $o.Undone = & $look
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Before.Card | Should -Be 'Collapsed'
        $r.Before.Button | Should -Be 'Collapsed'
        $r.Good.Card | Should -Be 'Visible'
        $r.Good.Title | Should -Be 'Hecho: 2 cambios aplicados'
        $r.Good.Said | Should -Be 0 -Because 'ya lo dice la tarjeta'
        $r.Good.Note | Should -Be 'Reinicia para completar 1 cambio'
        $r.Good.Button | Should -Be 'Visible'
        $r.Good.There | Should -Be 'Visible'
        $r.Good.Label | Should -Be 'Reiniciar…'
        $r.All | Should -BeLike '*Título de juegos.modo*Título de juegos.hags*'
        $r.Closed.Card | Should -Be 'Collapsed'
        $r.Closed.Button | Should -Be 'Visible' -Because 'reiniciar sigue haciendo falta'
        $r.Bad.Title | Should -Be 'No se ha podido hacer'
        $r.Bad.Errors | Should -Be '✗ Título de ui.carpetas: Acceso denegado.'
        $r.Bad.Said | Should -Be ($r.Closed.Said + 1)
        $r.Undone.Said | Should -Be ($r.Bad.Said + 1)
        $r.Undone.Note | Should -Be ''
        $r.Undone.Button | Should -Be 'Collapsed'
    }

    It 'tiene su icono, y si Windows no deja oscurecer la barra del título se abre igual' {
        $r = Invoke-InWindow {
            function script:Set-JuicerDarkTitle { $script:Gui.Dark = $true; throw 'no se puede' }
            $o = @{ Icon = [bool]$script:Gui.Window.Icon }
            # Its handle, without showing it: that is when the title bar is asked for.
            $o.Handle = (New-Object System.Windows.Interop.WindowInteropHelper $script:Gui.Window).EnsureHandle().ToInt64()
            $o.Asked = [bool]$script:Gui.Dark
            $script:Gui.Window.Close()
            $o
        }
        $r.Icon | Should -BeTrue
        $r.Handle | Should -Not -Be 0
        $r.Asked | Should -BeTrue
    }

    It 'con el panel del frame pacer abierto en una ventana pequeña se llega a todo, y los juegos siguen debajo' {
        $r = Invoke-InWindow {
            # Something else running: what going to a tab asks for only waits.
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $script:Gui.GamesLoaded = $true
            Set-JuicerGuiAdvanced $true
            Show-JuicerGuiGallery @(1..6 | ForEach-Object { @{ Id = "custom:j$_"; Name = "Juego $_"; Launcher = 'custom'; Dir = 'C:\x'; Exe = "C:\x\j$_.exe"; ExeName = "j$_.exe" } })
            Show-JuicerGuiGames @(1..6 | ForEach-Object { @{ Path = "D:\Biblioteca$_"; Launcher = 'Steam'; State = 'Pendiente' } })
            $c.Tabs.SelectedItem = $c.TabJuegos
            Set-GuiSize 960 620
            Invoke-GuiButton 'BtnPacerOptions'
            Set-GuiSize 960 620
            $view = $c.GalleryScroll
            $o = @{ Height = $view.ActualHeight; Width = $view.ActualWidth; Hidden = $view.ScrollableHeight; Opened = Get-GuiBox $c.PacerOptions $view }
            # The last buttons of the panel, and the last game under it.
            $last = @{ Button = $c.BtnLibFolder; Game = $script:Gui.Sections[-1].Tiles[-1].Button }
            foreach ($name in $last.Keys) {
                $last[$name].BringIntoView()
                Set-GuiSize 960 620
                $o[$name] = Get-GuiBox $last[$name] $view
            }
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Hidden | Should -BeGreaterThan 0 -Because 'no cabe entero, y se tiene que poder bajar'
        $r.Opened.Top | Should -BeGreaterThan -1.5
        $r.Opened.Top | Should -BeLessThan ($r.Height - 60) -Because 'al abrirlo se ve'
        foreach ($name in 'Button', 'Game') {
            $r[$name].Top | Should -BeGreaterThan -1.5 -Because $name
            $r[$name].Bottom | Should -BeLessThan ($r.Height + 1.5) -Because $name
            $r[$name].Right | Should -BeLessThan ($r.Width + 1.5) -Because $name
        }
    }

    It 'Ajustes se abre por lo que queda por hacer, con cuántos hay de cada, y si no queda nada lo dice' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Aplicado'; Reason = ''; Undoable = $false } }
            foreach ($id in 'ui.carpetas', 'juegos.modo') { $states[$id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            $script:Gui.Advice = @{ 'juegos.modo' = @{ Verdict = 'Recomendado'; Reason = 'x' } }
            Show-JuicerGuiTweaks
            $seen = { foreach ($g in $script:Gui.TweakGroups) { foreach ($e in $g.Items) { if ([string]$e.Check.Visibility -eq 'Visible') { [string]$e.Tweak.Id } } } }
            $text = { param([string]$Id) (@($script:Gui.Checks[$Id].Content.Inlines | ForEach-Object { [string]$_.Text }) -join '') }
            $o = @{ All = $script:Gui.Checks.Count; Seen = @(& $seen); Todo = (& $text 'juegos.modo'); None = [string]$c.TweakNone.Visibility }
            $o.Shows = @($c.TweakShow.Items | ForEach-Object { [string]$_.Content })
            # Both done, one of them by Win Juicer.
            $states['juegos.modo'] = @{ State = 'Aplicado'; Reason = ''; Undoable = $true }
            $states['ui.carpetas'] = @{ State = 'Aplicado'; Reason = ''; Undoable = $false }
            Show-JuicerGuiTweaks
            $o.Done = (& $text 'juegos.modo')
            $o.WasSo = (& $text 'ui.carpetas')
            $o.SeenAfter = @(& $seen).Count
            $o.Empty = [string]$c.TweakNone.Text
            $c.TweakSearch.Text = 'carpetas'
            $o.EmptySearch = [string]$c.TweakNone.Text
            $c.TweakShow.SelectedIndex = 1
            $o.Found = @(& $seen) -contains 'ui.carpetas'
            $o.NoneNow = [string]$c.TweakNone.Visibility
            # «No hacemos» has nothing to read again, and F5 does not go looking for something else.
            Set-JuicerGuiAdvanced $true
            $script:Gui.Ready = $true
            $c.Tabs.SelectedItem = $c.TabMitos
            $script:Gui.Queue.Clear()
            $o.F5 = Invoke-JuicerGuiKey 'F5' $false
            $o.F5Queue = $script:Gui.Queue.Count
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Seen | Should -Be @('juegos.modo', 'ui.carpetas')
        $r.None | Should -Be 'Collapsed'
        $r.Shows[0] | Should -Be 'Sin aplicar (2)'
        $r.Shows[1] | Should -Be "Todos ($($r.All))"
        $r.Shows[2] | Should -Be "Aplicados ($($r.All - 2))"
        $r.Shows[3] | Should -Be 'Recomendados para este equipo (1)'
        $r.Shows[4] | Should -Be 'Sólo los seleccionados'
        $r.Todo[0] | Should -Be ([char]0x2605)
        $r.Done | Should -Not -BeLike "$([char]0x2605)*"
        $r.Done | Should -BeLike '*aplicado'
        $r.WasSo | Should -BeLike '*ya estaba así'
        $r.SeenAfter | Should -Be 0
        $r.Empty | Should -Be "No queda nada por aplicar en este equipo. Con «Todos» en «Mostrar» salen $($r.All)."
        $r.EmptySearch | Should -BeLike 'Nada de lo que queda por aplicar coincide.*'
        $r.Found | Should -BeTrue
        $r.NoneNow | Should -Be 'Collapsed'
        $r.F5 | Should -BeTrue
        $r.F5Queue | Should -Be 0
    }

    It 'los detalles se quedan con lo que se ha pulsado, y dicen lo que acaba de pasar' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            $script:Gui.ChangesPending = $true
            Show-JuicerGuiTweaks
            $text = { @($c.TweakDetail.Children | ForEach-Object { [string]$_.Text }) -join "`n" }
            $title = { [string]$c.TweakDetail.Children[0].Text }
            $folders = [string](Find-JuicerTweak 'ui.carpetas').Title
            Show-JuicerGuiTweakDetail 'juegos.modo' -Hover
            Show-JuicerGuiTweakDetail 'ui.carpetas' -Hover
            $o = @{ Mouse = (& $title) -eq $folders; Free = [string]$c.DetailPin.Visibility }
            Show-JuicerGuiTweakDetail 'ui.carpetas' -Focus
            Show-JuicerGuiTweakDetail 'juegos.modo' -Hover
            $o.Stays = (& $title) -eq $folders
            $o.Pinned = [string]$c.DetailPin.Visibility
            $o.Waiting = & $text
            $script:Gui.ChangesPending = $false
            $states['ui.carpetas'] = @{ State = 'Aplicado'; Reason = ''; Undoable = $true }
            Show-JuicerGuiTweaks
            $o.After = & $text
            $c.TweakSearch.Text = 'juego'
            $o.Unpinned = [string]$c.DetailPin.Visibility
            Show-JuicerGuiTweakDetail 'juegos.modo' -Hover
            $o.Moves = (& $title) -ne $folders
            $script:Gui.Window.Close()
            $o
        }
        $r.Mouse | Should -BeTrue
        $r.Free | Should -Be 'Collapsed'
        $r.Stays | Should -BeTrue
        $r.Pinned | Should -Be 'Visible'
        $r.Waiting | Should -BeLike '*Sin aplicar.*(calculando…)*'
        $r.After | Should -BeLike '*Aplicado por Win Juicer*'
        $r.After | Should -Not -BeLike '*(calculando…)*'
        $r.Unpinned | Should -Be 'Collapsed'
        $r.Moves | Should -BeTrue
    }

    It 'lo que actúa al momento es un interruptor, y se ve si está puesto sin fijarse en el color' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            Show-JuicerGuiTweaks
            Show-JuicerGuiStartup @(@{ Id = 'run:a'; Name = 'Asistente'; Kind = 'Run'; Enabled = $true; Verdict = 'Prescindible'; Why = 'sobra'; Command = 'a.exe'; Source = 'Registro' })
            Set-GuiSize 1220 800
            $part = { param($Box, [string]$Name) [void]$Box.ApplyTemplate(); if ($Box.Template) { $Box.Template.FindName($Name, $Box) } }
            $switches = @{ Preferencia = $c.PrefPanel.Children[0]; Componente = $c.CompPanel.Children[0]; Arranque = @($c.StartupPanel.Children | Where-Object { $_.Tag -is [hashtable] })[0] }
            foreach ($n in 'ChkUpkeep', 'GamePacerOn', 'GamePrudent', 'GameGpuOn', 'GamePrioOn') { $switches[$n] = $c[$n] }
            $ring = $script:Gui.Window.FindResource('FocusRing')
            $o = @{ Boxes = @(); NoRing = @(); Off = @(); On = @(); Count = $switches.Count }
            foreach ($n in $switches.Keys) {
                $box = $switches[$n]
                if (-not (& $part $box 'Track')) { $o.Boxes += $n; continue }
                if (-not [object]::Equals($box.FocusVisualStyle, $ring)) { $o.NoRing += $n }
                foreach ($on in $false, $true) {
                    $box.IsChecked = $on
                    $look = '{0} {1}' -f (& $part $box 'Knob').HorizontalAlignment, (& $part $box 'Mark').Visibility
                    if ($on) { if ($look -ne 'Right Visible') { $o.On += "$n $look" } } elseif ($look -ne 'Left Collapsed') { $o.Off += "$n $look" }
                }
            }
            # What is ticked to be applied later is still a box.
            $o.Ticks = @(foreach ($box in $script:Gui.Checks['ui.carpetas'], $c.ChkRestorePoint) { [bool](& $part $box 'Track') })
            $script:Gui.Window.Close()
            $o
        }
        $r.Count | Should -Be 8
        $r.Boxes | Should -BeNullOrEmpty
        $r.NoRing | Should -BeNullOrEmpty
        $r.Off | Should -BeNullOrEmpty
        $r.On | Should -BeNullOrEmpty
        $r.Ticks | Should -Be @($false, $false)
    }

    It 'activar lo que cuesta pregunta, y con «No» o si falla el interruptor vuelve a su sitio' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            Show-JuicerGuiToggleLists
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $box = { param([string]$Id) @($c.PrefPanel.Children) + @($c.CompPanel.Children) | Where-Object { [string]$_.Tag -eq $Id } }
            # As a click leaves it before anything is asked.
            $wsl = & $box 'comp.wsl'
            $wsl.IsChecked = $true
            Invoke-JuicerGuiToggle 'comp.wsl' $true
            $o = @{ Asked = [string]@($script:Gui.Silent)[-1]; Queued = $script:Gui.Queue.Count; Back = [bool]$wsl.IsChecked }
            # Turning it off, or a preference: there is nothing to warn of.
            $before = @($script:Gui.Silent).Count
            Invoke-JuicerGuiToggle 'comp.wsl' $false
            (& $box 'pref.extensiones').IsChecked = $true
            Invoke-JuicerGuiToggle 'pref.extensiones' $true
            $o.Free = @($script:Gui.Silent).Count - $before
            $o.Waiting = @($script:Gui.Queue[0].Arguments.Toggles).Count
            # And it failed: what Windows has, not what was clicked.
            $failed = $script:Gui.Queue[0].Failed
            $script:Gui.Queue.Clear()
            & $failed
            $o.Redrawn = [bool](& $box 'pref.extensiones').IsChecked
            function script:Confirm-JuicerGui { $true }
            Invoke-JuicerGuiToggle 'comp.wsl' $true
            $o.Yes = [string]$script:Gui.Queue[0].Arguments.Toggles[0].Id
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Asked | Should -BeLike '*hipervisor*'
        $r.Queued | Should -Be 0
        $r.Back | Should -BeFalse
        $r.Free | Should -Be 0
        $r.Waiting | Should -Be 2
        $r.Redrawn | Should -BeFalse
        $r.Yes | Should -Be 'comp.wsl'
    }

    It 'el Explorador se reinicia una vez, cuando se quiera, y no después de cada preferencia' {
        $r = Invoke-InWindow {
            $script:Gui.Snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            $o = @{ Before = [string]$c.BtnExplorer.Visibility }
            foreach ($id in 'pref.extensiones', 'pref.ocultos') {
                $done = @{ Id = $id; Title = $id; Outcome = 'Aplicado'; Message = ''; Reboot = 'Explorador'; Changes = @() }
                Complete-JuicerGuiRun @{ Results = @($done); Rp = $null; Pending = $null; Only = $true; Undo = $false; Snapshot = @{ States = @{ $id = @{ State = 'Aplicado'; Reason = ''; Undoable = $true } }; Dns = @(); Changes = @{}; Drift = @(); Partial = $true; Ids = @($id) } }
            }
            $o.Messages = @($script:Gui.Silent).Count
            $o.Shown = [string]$c.BtnExplorer.Visibility
            $o.Says = [string]$c.BtnExplorer.Content
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Options = "$Status$Arguments$First$Quiet$Failed$Key$Dequeued"
                $script:Gui.Asked = $Work
                & $Done @{ Back = $true }
            }
            # «No», and then «Sí».
            Invoke-GuiButton 'BtnExplorer'
            $o.No = "$($script:Gui.Asked) $($c.BtnExplorer.Visibility)"
            function script:Confirm-JuicerGui { $true }
            Invoke-GuiButton 'BtnExplorer'
            $o.Yes = "$($script:Gui.Asked) $($c.BtnExplorer.Visibility)"
            $script:Gui.Window.Close()
            $o
        }
        $r.Before | Should -Be 'Collapsed'
        $r.Messages | Should -Be 0
        $r.Shown | Should -Be 'Visible'
        $r.Says | Should -BeLike '*(2 cambios)'
        $r.No | Should -Be ' Visible'
        $r.Yes | Should -Be 'Explorer Collapsed'
    }

    It 'Intro en una casilla con su botón al lado es pulsarlo, y con una lista abierta las teclas son de la lista' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $script:Gui.GamesLoaded = $true
            $game = @{ Id = 'custom:uno'; Name = 'Uno'; Launcher = 'custom'; Dir = 'C:\x'; Exe = 'C:\x\uno.exe'; ExeName = 'uno.exe'; Fps = 171 }
            Show-JuicerGuiGallery @($game)
            $c.Tabs.SelectedItem = $c.TabJuegos
            $script:Gui.Game = $game
            $c.GalleryPage.Visibility = 'Collapsed'
            $c.GamePage.Visibility = 'Visible'
            Show-JuicerGuiGamePage @{ Game = $game; Engine = 'nvidia'; Priority = 'Fluidez'; Manual = 0; Auto = @{ Fps = 171; Why = 'x'; Calibrated = $false }; TwoGpus = $false; Tips = @() }
            $script:Gui.Queue.Clear()
            $o = @{ Quiet = [string]$c.GameFpsHint.Visibility }
            $c.GameFps.Text = '144'
            $o.Hint = [string]$c.GameFpsHint.Visibility
            $o.Enter = Invoke-JuicerGuiKey 'Return' $false $c.GameFps
            $o.Queued = @($script:Gui.Queue | ForEach-Object { "$($_.Work) $($_.Arguments.Action) $($_.Arguments.Value)" })
            $script:Gui.Queue.Clear()
            # Off, Enter does not press it either; and in a search box it is nobody's.
            Set-JuicerGuiButton 'BtnGameFpsSet' $false 'Todavía no.'
            $o.Off = Invoke-JuicerGuiKey 'Return' $false $c.GameFps
            $o.Search = Invoke-JuicerGuiKey 'Return' $false $c.GameSearch
            $o.Nothing = $script:Gui.Queue.Count
            $c.GameFps.Text = ''
            $o.Cleared = [string]$c.GameFpsHint.Visibility
            # Esc on the entry of an open list closes the list; anywhere else, the page.
            $o.List = Invoke-JuicerGuiKey 'Escape' $false $c.GameCalSeconds.Items[0]
            $o.Still = [string]$c.GamePage.Visibility
            $o.Page = Invoke-JuicerGuiKey 'Escape' $false $c.GameFps
            $o.Closed = [string]$c.GamePage.Visibility
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Quiet | Should -Be 'Collapsed'
        $r.Hint | Should -Be 'Visible'
        $r.Enter | Should -BeTrue
        $r.Queued | Should -Be @('GameAction Fps 144')
        $r.Off | Should -BeFalse
        $r.Search | Should -BeFalse
        $r.Nothing | Should -Be 0
        $r.Cleared | Should -Be 'Collapsed'
        $r.List | Should -BeFalse
        $r.Still | Should -Be 'Visible'
        $r.Page | Should -BeTrue
        $r.Closed | Should -Be 'Collapsed'
    }

    It 'en las listas del frame pacer cuenta lo que se elige, no por dónde se pasa, y la rueda mueve la página' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            Show-JuicerGuiLimiter @{ Backend = 'nvidia'; Monitor = 'x'; Cap = $null; Mode = 'Automatico'; Limits = @(); Engine = 'Auto'; Engines = @('nvidia', 'rtss'); Calibrated = @(); Conflicts = @(); SuggestRtss = $false }
            $list = $c.PacerEngine
            $c.Tabs.SelectedItem = $c.TabHome
            $script:Gui.Queue.Clear()
            # Down with the arrows: nothing yet.
            $list.SelectedIndex = 1
            $list.SelectedIndex = 2
            $o = @{ Passing = $script:Gui.Queue.Count }
            $o.Key = Invoke-JuicerGuiKey 'Return' $false $list
            Invoke-JuicerGuiPacerChoice 'PacerEngine'
            $o.Chosen = @($script:Gui.Queue | ForEach-Object { "$($_.Work) $($_.Arguments.Engine)" })
            # It failed: the one there was.
            $failed = $script:Gui.Queue[0].Failed
            $script:Gui.Queue.Clear()
            & $failed
            $o.Back = [string]$list.SelectedItem.Tag
            Invoke-JuicerGuiPacerChoice 'PacerEngine'
            $o.Same = $script:Gui.Queue.Count
            # The wheel over a list that is closed.
            $element = 'System.Windows.UIElement' -as [type]
            $mouse = ('System.Windows.Input.InputManager' -as [type])::Current.PrimaryMouseDevice
            $turn = New-Object System.Windows.Input.MouseWheelEventArgs -ArgumentList @($mouse, 0, -120)
            $turn.RoutedEvent = $element::PreviewMouseWheelEvent
            $list.Parent.Add_MouseWheel({ $script:Gui.Wheel = $_.Delta })
            $list.RaiseEvent($turn)
            $o.Wheel = @([string]$turn.Handled, [string]$script:Gui.Wheel, [string]$list.SelectedItem.Tag)
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Passing | Should -Be 0
        $r.Key | Should -BeTrue
        $r.Chosen | Should -Be @('Limiter rtss')
        $r.Back | Should -Be 'Auto'
        $r.Same | Should -Be 0
        $r.Wheel | Should -Be @('True', '-120', 'Auto')
    }

    It 'Deshacer pregunta con la lista, empieza por lo último, y deja quitar la app que ya no se puede reinstalar' {
        $r = Invoke-InWindow {
            $script:Gui.Undoable = @(
                @{ Id = 'a'; Title = 'Uno'; Reboot = 'No'; AppliedAt = '2024-05-01T10:00:00' }
                @{ Id = 'b'; Title = 'Dos'; Reboot = 'Reinicio'; AppliedAt = '2024-05-01T10:01:00'; LastAppliedAt = '2024-05-03T12:00:00' }
                @{ Id = 'c'; Title = 'Tres'; Reboot = 'No'; AppliedAt = '2024-05-02T09:30:00'; LastAppliedAt = '2024-05-02T09:30:01' }
                @{ Id = 'app:Microsoft.WindowsMaps'; Title = 'Quitar Mapas'; Reboot = 'No'; AppliedAt = '2024-04-30T09:30:00' }
            )
            function script:Read-JuicerJournalSafe { , @($script:Gui.Undoable) }
            Show-JuicerGuiUndo
            $rows = @($c.UndoPanel.Children)
            $heads = @($rows | Where-Object { $_.GetType().Name -eq 'DockPanel' -and $_.Children[0].GetType().Name -eq 'StackPanel' })
            $o = @{ Heads = @($heads | ForEach-Object { [string]$_.Children[1].Text }); First = [string]$rows[1].Tag }
            $o.Again = @($rows[3].Content.Inlines | ForEach-Object { [string]$_.Text }) -join ''
            $o.Once = @($rows[1].Content.Inlines | ForEach-Object { [string]$_.Text }) -join ''
            $click = { param($Button) $Button.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList (('System.Windows.Controls.Primitives.ButtonBase' -as [type])::ClickEvent))) }
            # «todos» of the second group: its two, and the button says how many.
            & $click $heads[1].Children[0].Children[0]
            $o.Count = [string]$c.BtnUndoChecked.Content
            Show-JuicerGuiUndo
            $o.Kept = [string]$c.BtnUndoChecked.Content
            Invoke-GuiButton 'BtnUndoChecked'
            $o.Asked = [string]@($script:Gui.Silent)[-1]
            $o.Started = [bool]$script:Gui.Task
            # The app the Store no longer has: its row has the way out.
            $gone = @(@($c.UndoPanel.Children)[-1].Children)[0]
            $o.Way = [string]$gone.Content
            & $click $gone
            $o.Gone = [string]@($script:Gui.Silent)[-1]
            $o.StartedToo = [bool]$script:Gui.Task
            # Bringing it back has just failed: the same is offered after saying it.
            $bad = @{ Id = 'app:Microsoft.WindowsMaps'; Title = 'Quitar Mapas'; Outcome = 'Error'; Message = (Format-JuicerAppGone 'Microsoft.WindowsMaps'); Reboot = 'No'; Changes = @() }
            $told = @($script:Gui.Silent).Count
            Complete-JuicerGuiRun @{ Results = @($bad); Rp = $null; Pending = $null; Only = $false; Undo = $true; Snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() } }
            $o.Offered = @(@($script:Gui.Silent) | Select-Object -Skip $told)[-1]
            function script:Confirm-JuicerGui { $true }
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Options = "$Status$First$Quiet$Failed$Key$Dequeued$Done"
                $script:Gui.Asked = @{ Work = $Work; Arguments = $Arguments }
            }
            Invoke-GuiButton 'BtnUndoChecked'
            $o.Ids = @($script:Gui.Asked.Arguments.Undo)
            Invoke-JuicerGuiForgetApp @('app:Microsoft.WindowsMaps')
            $o.Forget = "$($script:Gui.Asked.Work) $($script:Gui.Asked.Arguments.Ids)"
            # Nothing left: it says what will be here, and the buttons are off.
            $script:Gui.Undoable = @()
            Show-JuicerGuiUndo
            $o.Empty = [string]$c.UndoPanel.Children[0].Text
            $o.Off = @($c.BtnUndoAll.IsEnabled, $c.BtnUndoChecked.IsEnabled)
            $o.Label = [string]$c.BtnUndoChecked.Content
            $script:Gui.Window.Close()
            $o
        }
        $r.Heads | Should -Be @('2 de mayo de 2024, 9:30 · 1 cambio', '1 de mayo de 2024, 10:00 · 2 cambios', '30 de abril de 2024, 9:30 · 1 cambio')
        $r.First | Should -Be 'c'
        $r.Again | Should -BeLike 'Dos*reinicio*aplicado otra vez: 3 de mayo de 2024, 12:00'
        $r.Once | Should -Be 'Tres'
        $r.Count | Should -Be 'Deshacer seleccionados (2)'
        $r.Kept | Should -Be 'Deshacer seleccionados (2)' -Because 'dibujar la lista otra vez no quita lo marcado'
        $r.Asked | Should -BeLike '*· Dos*· Uno*'
        $r.Started | Should -BeFalse
        $r.Way | Should -Be 'Quitar de la lista'
        $r.Gone | Should -BeLike '*Mapas no se puede reinstalar*'
        $r.StartedToo | Should -BeFalse
        $r.Offered | Should -BeLike '*Mapas no se puede reinstalar*'
        $r.Ids | Should -Be @('b', 'a')
        $r.Forget | Should -Be 'ForgetApp app:Microsoft.WindowsMaps'
        $r.Empty | Should -BeLike 'Todavía no hay nada que deshacer*'
        $r.Off | Should -Be @($false, $false)
        $r.Label | Should -Be 'Deshacer seleccionados'
    }

    It 'una portada hecha aquí no repite el nombre que ya va debajo, y restablecer Windows Update dice lo que hace' {
        $r = Invoke-InWindow {
            $cover = New-JuicerGuiCoverVisual @{ Id = 'custom:nadie'; Name = 'portal dos' } 150 225
            $o = @{ Cover = @($cover.Children | ForEach-Object { [string]$_.Text }) }
            Invoke-GuiButton 'BtnWuReset'
            $o.Reset = ([string]@($script:Gui.Silent)[-1]).Contains((Get-JuicerUpdateResetWarning))
            $script:Gui.Window.Close()
            $o
        }
        $r.Cover | Should -Be @('P')
        $r.Reset | Should -BeTrue
    }

    It 'las novedades salen una vez, y no la primera vez que se abre Win Juicer' {
        $r = Invoke-InWindow {
            $path = Get-JuicerUiPrefsPath
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            $old = @{ Title = '1 de mayo de 2024'; Date = [datetime]'2024-05-01'; Lines = @('Uno.') }
            $new = @{ Title = '3 de mayo de 2024'; Date = [datetime]'2024-05-03'; Lines = @('Dos.', 'Tres.', 'Cuatro.', 'Cinco.') }
            $script:Gui.Notes = @($old)
            function script:Get-JuicerNews { $script:Gui.Notes }
            function script:Read-JuicerJournalSafe { , @() }
            $see = {
                $script:Gui.News = $null
                Read-JuicerGuiNews (Read-JuicerUiPrefs)
                Show-JuicerGuiNews
                Save-JuicerGuiNewsSeen
                "$($c.NewsCard.Visibility)/$($c.NewsTitle.Text)/$($c.BtnNewsAll.Visibility)"
            }
            $o = @{ First = (& $see); Kept = (Read-JuicerUiPrefs).NewsSeen }
            $script:Gui.Notes = @($new, $old)
            $o.Update = & $see
            Invoke-GuiButton 'BtnNewsAll'
            $o.All = [string]@($script:Gui.Silent)[-1]
            Invoke-GuiButton 'BtnNewsClose'
            $o.Closed = [string]$c.NewsCard.Visibility
            $o.Again = & $see
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            $script:Gui.Window.Close()
            $o
        }
        $r.First | Should -BeLike 'Collapsed/*'
        $r.Kept | Should -Be '1 de mayo de 2024'
        $r.Update | Should -Be 'Visible/Novedades del 3 de mayo de 2024/Visible'
        $r.All | Should -BeLike '*Dos.*Cinco.'
        $r.All | Should -Not -Match 'Uno'
        $r.Closed | Should -Be 'Collapsed'
        $r.Again | Should -BeLike 'Collapsed/*'
    }

    It '«Listo para jugar» se arregla con su botón, preguntando, y cada problema lleva a su pestaña' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            function script:Open-JuicerSettingsPage {
                param($Uri)
                $script:Gui.Door = $Uri
            }
            function script:Save-JuicerUiPrefs {
                param($Values)
                $script:Gui.Saved = $Values
            }
            $script:Gui.Snapshot = @{ States = @{ 'juegos.grabacion' = @{ State = 'Pendiente' } }; Dns = @(); Changes = @{}; Drift = @() }
            $script:Gui.ReadyLines = @(
                @{ Key = 'grabacion'; Ok = $false; Title = 'Game Bar graba'; Reason = 'Largo, con el nombre del ajuste.'; Plain = 'Corto.'; Fix = 'juegos.grabacion' }
                @{ Key = 'monitor'; Ok = $false; Title = 'Monitor a 60 Hz'; Reason = 'Se cambia así.'; Open = 'ms-settings:display-advanced' }
                @{ Key = 'rebar'; Ok = $false; Title = 'Resizable BAR desactivado'; Reason = 'En la BIOS.' }
            )
            Show-JuicerGuiReady
            $click = { param($Button) $Button.RaiseEvent((New-Object System.Windows.RoutedEventArgs -ArgumentList (('System.Windows.Controls.Primitives.ButtonBase' -as [type])::ClickEvent))) }
            $rows = @($c.ReadyPanel.Children)
            $o = @{ Parts = @($rows | ForEach-Object { $_.Children.Count }); Labels = @($rows[0, 1] | ForEach-Object { [string]$_.Children[2].Content }); Why = @($rows | ForEach-Object { [string]$_.Children[1].Text }) }
            $o.Names = @($rows[0, 1] | ForEach-Object { ('System.Windows.Automation.AutomationProperties' -as [type])::GetName($_.Children[2]) })
            & $click $rows[0].Children[2]
            $o.Asked = [string]@($script:Gui.Silent)[-1]
            $o.Queued = $script:Gui.Queue.Count
            & $click $rows[1].Children[2]
            $o.Door = $script:Gui.Door
            # A finding with nothing to apply: to its tab, which in the simple window was hidden.
            Set-JuicerGuiAdvanced $false
            $card = New-JuicerFindingCard @{ Area = 'Disco'; Severity = 'Alto'; Title = 'Queda poco espacio'; Detail = 'x'; Fix = ''; Go = 'TabMantenimiento' }
            $button = @($card.Child.Children)[-1]
            $o.Go = [string]$button.Content
            & $click $button
            $o.Tab = [object]::Equals($c.Tabs.SelectedItem, $c.TabMantenimiento)
            $o.Mode = @([bool]$script:Gui.Advanced, [bool]$script:Gui.Saved.Advanced)
            $o.None = @((New-JuicerFindingCard @{ Area = 'x'; Severity = 'Info'; Title = 'x'; Detail = ''; Fix = '' }).Child.Children | Where-Object { $_.GetType().Name -eq 'Button' }).Count
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Parts | Should -Be @(3, 3, 2)
        $r.Labels | Should -Be @('Desactivar la grabación', 'Abrir Configuración')
        $r.Why | Should -Be @('Corto.', 'Se cambia así.', 'En la BIOS.')
        $r.Names[0] | Should -Be 'Desactivar la grabación: Game Bar graba'
        $r.Asked | Should -BeLike '*Se aplicará 1 cambio*Qué cuesta: Ya no podrás grabar*'
        $r.Queued | Should -Be 0 -Because 'se ha dicho que no'
        $r.Door | Should -Be 'ms-settings:display-advanced'
        $r.Go | Should -Be 'Ir a Mantenimiento'
        $r.Tab | Should -BeTrue
        $r.Mode | Should -Be @($true, $true)
        $r.None | Should -Be 0
    }

    It 'la prueba de conexión dice antes con quién contacta, y su resultado queda arriba del todo en Equipo' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Frames'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $false; Key = 'x' }
            function script:Format-JuicerHardwareSummary { 'Un equipo' }
            Invoke-GuiButton 'BtnConnection'
            $o = @{ Said = ([string]@($script:Gui.Silent)[-1]).Contains((Get-JuicerConnectionNotice)); Queued = $script:Gui.Queue.Count }
            function script:Confirm-JuicerGui { $true }
            Invoke-GuiButton 'BtnConnection'
            $o.Work = [string]$script:Gui.Queue[0].Work
            $done = $script:Gui.Queue[0].Done
            $script:Gui.Queue.Clear()
            $texts = { @($c.AuditPanel.Children | ForEach-Object { if ($_.GetType().Name -eq 'TextBlock') { [string]$_.Text } elseif ($_.Child) { [string]$_.Child.Children[1].Children[0].Text } }) }
            & $done @{ Findings = @(@{ Area = 'Red'; Severity = 'Medio'; Title = 'Hay cortes hasta tu router'; Detail = 'x'; Fix = '' }) }
            $o.Panel = & $texts
            # The review comes later, on its own: the result stays, and is said once.
            $script:Gui.Findings = @(@{ Area = 'Disco'; Severity = 'Alto'; Title = 'Disco lleno'; Detail = 'x'; Fix = '' })
            Show-JuicerGuiAudit $script:Gui.Findings
            $o.Later = & $texts
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Said | Should -BeTrue
        $r.Queued | Should -Be 0
        $r.Work | Should -Be 'Connection'
        $r.Panel[0] | Should -BeLike 'Tu conexión (*)'
        $r.Panel[1] | Should -Be 'Hay cortes hasta tu router'
        $r.Panel[2] | Should -Be 'Este equipo'
        $r.Later[1] | Should -Be 'Hay cortes hasta tu router'
        @($r.Later | Where-Object { $_ -like 'Tu conexión*' }).Count | Should -Be 1
        $r.Later | Should -Contain 'Disco lleno'
    }

    It 'una revisión pedida dice qué ha cambiado, y deja de decirlo cuando ya no es verdad' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Frames'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $false; Key = 'x' }
            function script:Format-JuicerHardwareSummary { 'Un equipo' }
            $found = @(@{ Area = 'Juegos'; Severity = 'Medio'; Title = 'Modo juego desactivado'; Detail = 'x'; Fix = 'juegos.modo' })
            $says = { @($c.AuditPanel.Children | Where-Object { $_.GetType().Name -eq 'TextBlock' -and [string]$_.Text -eq 'Uno menos que ayer.' }).Count }
            Start-JuicerGuiAudit -Quiet
            $o = @{ Quiet = [bool]$script:Gui.Sync.AuditAsked }
            # Asked for while the quiet one is under way: that one will do, and is noted down.
            Invoke-GuiButton 'BtnAudit'
            $o.Asked = [bool]$script:Gui.Sync.AuditAsked
            $o.Once = $script:Gui.Queue.Count
            $done = $script:Gui.Queue[0].Done
            $script:Gui.Queue.Clear()
            & $done @{ Findings = $found; Trend = 'Uno menos que ayer.'; Facts = 'Ha cambiado el driver.'; Asked = $true }
            $o.Said = & $says
            $o.Reset = [bool]$script:Gui.Sync.AuditAsked
            # The only problem, put right from here.
            $script:Gui.Snapshot = @{ States = @{ 'juegos.modo' = @{ State = 'Aplicado' } }; Dns = @(); Changes = @{}; Drift = @() }
            Update-JuicerGuiFindings
            $o.After = & $says
            $o.Facts = @($c.AuditPanel.Children | Where-Object { $_.GetType().Name -eq 'TextBlock' -and [string]$_.Text -eq 'Ha cambiado el driver.' }).Count
            function script:Save-JuicerAuditReport {
                param($Path, $Summary, $Findings, $Changes)
                $script:Gui.Given = @{ Path = $Path; Summary = $Summary; Findings = $Findings; Changes = $Changes }
                'C:\x\informe.txt'
            }
            # What Windows has undone is already known: reading the whole catalog again would stop the window.
            $script:Gui.Reread = $false
            function script:Get-JuicerDrift { $script:Gui.Reread = $true }
            Invoke-GuiButton 'BtnAuditSave'
            $o.Changes = @(($script:Gui.Given.Changes -is [hashtable]), $script:Gui.Reread)
            $o.Report = [string]@($script:Gui.Silent)[-1]
            $o.Notice = [string](Get-JuicerReportNotice)
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Quiet | Should -BeFalse
        $r.Asked | Should -BeTrue
        $r.Once | Should -Be 1
        $r.Said | Should -Be 1
        $r.Reset | Should -BeFalse
        $r.After | Should -Be 0
        $r.Facts | Should -Be 1 -Because 'lo que ha cambiado en el PC sigue siendo verdad'
        $r.Changes | Should -Be @($true, $false)
        # Which of its sentences depends on the names of this PC.
        $r.Report.EndsWith($r.Notice) | Should -BeTrue
        $r.Report | Should -BeLike '*informe.txt*publicarlo*'
    }

    It 'si el monitor es OLED: rellenar la lista no escribe nada, y lo que se elige se guarda' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $limiter = @{ Backend = 'nvidia'; Monitor = 'x'; Cap = $null; Mode = 'Automatico'; Oled = 'No'; OledByName = $true; Limits = @(); Engine = 'Auto'; Engines = @('nvidia', 'rtss'); Calibrated = @(); Conflicts = @(); SuggestRtss = $false }
            Show-JuicerGuiLimiter $limiter
            $list = $c.MonitorOled
            $o = @{ Shown = [string]$list.SelectedItem.Tag; Name = [string]$list.Items[0].Content; On = $list.IsEnabled }
            Invoke-JuicerGuiPacerChoice 'MonitorOled'
            $o.Writes = $script:Gui.Queue.Count
            $list.SelectedIndex = 1
            $o.Key = Invoke-JuicerGuiKey 'Return' $false $list
            $o.Chosen = @($script:Gui.Queue | ForEach-Object { "$($_.Work) $($_.Arguments.Oled)" })
            $failed = $script:Gui.Queue[0].Failed
            $done = $script:Gui.Queue[0].Done
            $script:Gui.Queue.Clear()
            & $failed
            $o.Back = [string]$list.SelectedItem.Tag
            # Saved: the advice about the monitor that is on screen is looked at again.
            $script:Gui.Findings = @(@{ Area = 'Pantalla'; Severity = 'Info'; Title = 'x'; Detail = ''; Fix = '' })
            $limiter.Oled = 'Si'
            & $done @{ Limiter = $limiter }
            $o.Saved = [string]$list.SelectedItem.Tag
            $o.Running = [bool]$script:Gui.AuditRunning
            $limiter.Oled = ''
            Show-JuicerGuiLimiter $limiter
            $o.Without = @([bool]$list.IsEnabled, [bool]$list.SelectedItem)
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Shown | Should -Be 'No'
        $r.Name | Should -Be 'Automático, por su nombre: sí lo es'
        $r.On | Should -BeTrue
        $r.Writes | Should -Be 0
        $r.Key | Should -BeTrue
        $r.Chosen | Should -Be @('MonitorOled Si')
        $r.Back | Should -Be 'No'
        $r.Saved | Should -Be 'Si'
        $r.Running | Should -BeTrue
        $r.Without | Should -Be @($false, $false)
    }

    It 'la gráfica de un juego: dos líneas que no se distinguen sólo por el color, y se ajusta al ancho' {
        $r = Invoke-InWindow {
            $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' }
            $c.Tabs.SelectedItem = $c.TabJuegos
            $c.GalleryPage.Visibility = 'Collapsed'
            $c.GamePage.Visibility = 'Visible'
            $point = { param([string]$Day, [double]$Fps, [double]$Low, [string]$Driver, [bool]$New, [bool]$Same) @{ Date = "${Day}T20:00:00"; AvgFps = $Fps; Low1 = $Low; Cap = 0; Driver = $Driver; DriverChanged = $New; Comparable = $Same } }
            $points = @(
                (& $point '2024-05-01' 100 70 '552.22' $false $true), (& $point '2024-05-02' 60 40 '552.22' $false $false)
                (& $point '2024-05-03' 104 72 '555.85' $true $true), (& $point '2024-05-04' 106 75 '555.85' $false $true)
            )
            # Two only: each one's column is half of the chart, and must not go over what is beside it.
            $script:Gui.Page = @{ Trend = @{ Points = @($points[2, 3]); Summary = '' } }
            Show-JuicerGuiTrend
            Set-GuiSize 1220 800
            $over = @($c.GameTrendChart.Children | Where-Object { $_.ToolTip } | ForEach-Object { ('System.Windows.Controls.Canvas' -as [type])::GetLeft($_); $c.GameTrendChart.ActualWidth - ('System.Windows.Controls.Canvas' -as [type])::GetLeft($_) - $_.Width })
            $script:Gui.Page = @{ Trend = @{ Points = $points; Summary = 'Lo que ha cambiado.' } }
            Show-JuicerGuiTrend
            $canvas = 'System.Windows.Controls.Canvas' -as [type]
            $look = {
                $all = @($c.GameTrendChart.Children)
                $of = { param([string]$Type) $all | Where-Object { $_.GetType().Name -eq $Type } }
                $lines = @(& $of 'Polyline')
                $round = @(& $of 'Ellipse')
                $square = @(& $of 'Rectangle' | Where-Object { -not $_.ToolTip })
                @{
                    Lines = @($lines | ForEach-Object { "$($_.Points.Count) $([bool]($_.StrokeDashArray.Count))" })
                    Round = @($round | ForEach-Object { [string]$_.Fill -eq [string]$_.Stroke }); Square = @($square | ForEach-Object { [string]$_.Fill -eq [string]$_.Stroke })
                    Tips = @(& $of 'Rectangle' | Where-Object { $_.ToolTip }).Count
                    Texts = @(& $of 'TextBlock' | ForEach-Object { [string]$_.Text })
                    Right = (@($round | ForEach-Object { $canvas::GetLeft($_) + $_.Width }) | Measure-Object -Maximum).Maximum; Width = $c.GameTrendChart.ActualWidth
                }
            }
            Set-GuiSize 1220 800
            $o = @{ Wide = (& $look); Over = $over }
            Set-GuiSize 960 620
            $o.Narrow = & $look
            $o.Legend = @($c.GameTrendLegend.Children | ForEach-Object { [string]$_.Children[1].Text })
            $o.Text = [string]$c.GameTrendText.Text
            # One is no evolution, and a page that could not read them neither.
            $script:Gui.Page = @{ Trend = @{ Points = @($points[0]); Summary = '' } }
            Show-JuicerGuiTrend
            $o.One = @([string]$c.GameTrendBox.Visibility, [string]$c.GameTrendChart.Children.Count, [string]$c.GameTrendText.Text)
            $script:Gui.Page = @{ Trend = $null }
            Show-JuicerGuiTrend
            $o.None = @([string]$c.GameTrendBox.Visibility, [string]$c.GameTrendText.Text)
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        foreach ($at in $r.Wide, $r.Narrow) {
            $at.Lines | Should -Be @('3 False', '3 True') -Because 'une sólo lo que se puede comparar, y una va a trazos'
            $at.Round | Should -Be @($true, $false, $true, $true) -Because 'la que no se compara está hueca'
            $at.Square | Should -Be @($true, $false, $true, $true)
            $at.Tips | Should -Be 4
            $at.Texts | Should -Contain 'Driver 555.85'
            @($at.Texts | Where-Object { $_ -match '^\d+$' }).Count | Should -BeIn 3, 4
            @($at.Texts | Where-Object { $_ -match '20:00$' }).Count | Should -Be 2
            $at.Right | Should -BeLessThan $at.Width
            $at.Right | Should -BeGreaterThan ($at.Width - 60)
        }
        $r.Narrow.Width | Should -BeLessThan $r.Wide.Width
        $r.Over.Count | Should -Be 4
        ($r.Over | Measure-Object -Minimum).Minimum | Should -BeGreaterThan -0.01
        $r.Legend.Count | Should -Be 3
        $r.Legend[2] | Should -BeLike '*no comparables'
        $r.Text | Should -BeLike '4 medidas.*Lo que ha cambiado.'
        $r.One | Should -Be @('Collapsed', '0', 'Mide este juego otra vez para ver cómo evoluciona.')
        $r.None[0] | Should -Be 'Collapsed'
        $r.None[1] | Should -BeLike 'Todavía no*'
    }

    It 'quitar Win Juicer enseña antes qué se va y qué se queda, y la ventana sólo se cierra si se ha quitado' {
        $r = Invoke-InWindow {
            function script:Start-JuicerGuiTask {
                param($Status, $Work, $Arguments, $Done, [switch]$First, [switch]$Quiet, $Failed, $Key, [switch]$Dequeued)
                $script:Gui.Options = "$Status$First$Quiet$Failed$Key$Dequeued$Done"
                $script:Gui.Asked += @(@{ Work = $Work; Arguments = $Arguments })
            }
            function script:Read-JuicerJournalSafe { , @() }
            $script:Gui.Asked = @()
            $plan = @{ Shield = $true; Entries = @(@{ Id = 'a'; Title = 'Modo juego'; Reboot = 'No' }); Tasks = @(); Copy = 'C:\Program Files\WinJuicer'; Downloads = ''; Data = 'C:\ProgramData\WinJuicer'; Own = '' }
            Invoke-GuiButton 'BtnRemoveJuicer'
            $o = @{ Look = @($script:Gui.Asked | ForEach-Object { $_.Work }) }
            Invoke-JuicerGuiUninstall @{ Plan = $null; Error = 'el diario está dañado' }
            $o.Unread = [string]@($script:Gui.Silent)[-1]
            Invoke-JuicerGuiUninstall @{ Plan = $plan; Error = '' }
            $o.Told = [string]@($script:Gui.Silent)[-1]
            $o.No = $script:Gui.Asked.Count
            # With a protection that could still be put back, a «no» leads to where it is.
            $lost = $plan.Clone()
            $lost.Shield = $false
            $lost.Lost = @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @(); Whole = @() }
            $stays = [string]$c.HomeShieldLost.Visibility
            $c.Tabs.SelectedItem = $c.TabDeshacer
            Invoke-JuicerGuiUninstall @{ Plan = $lost; Error = '' }
            $o.Lost = @($stays, [string]$c.HomeShieldLost.Visibility, ($c.Tabs.SelectedItem -eq $c.TabHome), [string]$c.Status.Text, $script:Gui.Asked.Count)
            $c.ChkKeepRecords.IsChecked = $true
            Invoke-JuicerGuiUninstall @{ Plan = $plan; Error = '' }
            $o.Keeps = [string]@($script:Gui.Silent)[-1]
            function script:Confirm-JuicerGui { $true }
            Invoke-JuicerGuiUninstall @{ Plan = $plan; Error = '' }
            $o.Work = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Keep)"
            # Stopped halfway: the window stays, and looks at how everything is now.
            Complete-JuicerGuiUninstall @{ Ok = $false; Message = 'Win Juicer no se ha quitado.'; Results = @(); Pending = @() }
            $o.Halfway = @([string]@($script:Gui.Silent)[-1], [string]$script:Gui.Closing)
            # Done: what was waiting is not done any more, and it closes.
            $script:Gui.Window.Add_Closed({ $script:Gui.WasClosed = $true })
            [void]$script:Gui.Queue.Add(@{ Status = 'x'; Work = 'Run'; Arguments = @{ Ids = @('a') }; Quiet = $false; First = $false; Key = '' })
            # And a watch of the network does not write its figures where everything has just been deleted.
            function script:Stop-JuicerNetWatch { $script:Gui.WatchKept = $true }
            $script:Gui.Net.Watching = $true
            Complete-JuicerGuiUninstall @{ Ok = $true; Message = 'Win Juicer se ha quitado de este PC.'; Results = @(@{ Id = 'a'; Title = 'Uno'; Outcome = 'Deshecho'; Reboot = 'Reinicio' }); Pending = @() }
            $o.Done = [string]@($script:Gui.Silent)[-1]
            $o.Closed = [bool]$script:Gui.WasClosed
            $o.Left = $script:Gui.Queue.Count
            $o.Watch = @([bool]$script:Gui.Net.Watching, [bool]$script:Gui.WatchKept)
            $o
        }
        $r.Watch | Should -Be @($false, $false)
        $r.Look | Should -Be @('UninstallPlan')
        $r.Unread | Should -BeLike '*No se ha quitado nada*el diario está dañado*'
        $r.Told | Should -BeLike '*· Modo juego*La protección contra contenido adulto sigue puesta*'
        $r.No | Should -Be 1
        $r.Lost | Should -Be @('Collapsed', 'Visible', $true, 'No se ha quitado nada. La protección que tenías se puede volver a poner desde aquí.', 1)
        $r.Keeps | Should -BeLike '*el diario y el registro se quedan*'
        $r.Work | Should -Be 'Uninstall True'
        $r.Halfway[0] | Should -BeLike '*no se ha quitado*'
        $r.Halfway[1] | Should -Be 'False'
        $r.Done | Should -BeLike '*se ha quitado de este PC.*Reinicia para completar 1 cambio.'
        $r.Closed | Should -BeTrue
        $r.Left | Should -Be 0
    }
}

Describe 'Ventana: lo que se acaba de arreglar deja de anunciarse' -Skip:(-not $OnWindows) {
    It 'al volver de Configuración se mira otra vez una vez, y Empezar y Equipo dicen lo mismo' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Format-JuicerHardwareSummary { 'Un equipo' }
            function script:Open-JuicerSettingsPage {
                param($Uri)
                $script:Gui.Door = $Uri
            }
            $slow = New-JuicerFinding 'Pantalla' 'Alto' 'Tu monitor funciona a 60 Hz' 'x' -Open 'ms-settings:display-advanced'
            $slow.ReadyKey = 'monitor'
            $script:Gui.Findings = @($slow, (New-JuicerFinding 'Disco' 'Medio' 'Queda poco sitio' 'x'))
            $script:Gui.AuditTrend = 'Uno menos que ayer.'
            $script:Gui.AuditFacts = 'Ha cambiado el driver.'
            $bad = @{ Key = 'monitor'; Ok = $false; Title = 'Monitor a 60 Hz'; Reason = 'x'; Open = 'ms-settings:display-advanced' }
            $script:Gui.ReadyLines = @($bad)
            $script:Gui.ReadyAt = [DateTime]::UtcNow
            $script:Gui.Ready = $true
            $c.Tabs.SelectedItem = $c.TabEquipo
            Show-JuicerGuiAudit $script:Gui.Findings
            $works = { @($script:Gui.Asked | ForEach-Object { $_.Work }) -join ' ' }
            Update-JuicerGuiReadyOnReturn
            $o = @{ Before = & $works }
            $buttons = @(Get-GuiRead $c.AuditPanel -Buttons)
            $o.Labels = @($buttons | ForEach-Object { [string]$_.Content })
            $o.Name = ('System.Windows.Automation.AutomationProperties' -as [type])::GetName($buttons[0])
            Push-GuiButton $buttons[0]
            $o.Door = $script:Gui.Door
            foreach ($i in 1, 2) { Update-JuicerGuiReadyOnReturn }
            $o.Once = & $works
            $o.Quiet = $script:Gui.Asked[0].Quiet
            # Read, and it is fine: «hecho» in Equipo without another review, and what counted problems goes.
            $good = @{ Key = 'monitor'; Ok = $true; Title = 'Monitor a su frecuencia máxima'; Reason = '' }
            Complete-GuiTask 0 @{ Ready = @($good); Asked = $false }
            $o.Titles = @($script:Gui.Findings | ForEach-Object { [string]$_.Title })
            $o.Texts = @(Get-GuiRead $c.AuditPanel)
            $o.Home = [string]$c.ReadyTitle.Text
            # Somewhere else, only what has been asked for; back in Empezar, what may have changed.
            $script:Gui.Asked.Clear()
            $script:Gui.ReadyLines = @($bad)
            $script:Gui.ReadyAt = [DateTime]::UtcNow.AddMinutes(-5)
            $c.Tabs.SelectedItem = $c.TabDeshacer
            Update-JuicerGuiReadyOnReturn
            $o.Elsewhere = & $works
            $c.Tabs.SelectedItem = $c.TabHome
            $o.Back = & $works
            # «Volver a mirar» is asked for: it says what it is doing and how it ended.
            $script:Gui.Asked.Clear()
            Invoke-GuiButton 'BtnReadyCheck'
            $o.Asked = @($script:Gui.Asked[0].Quiet, $script:Gui.Asked[0].Arguments.Asked)
            Complete-GuiTask 0 @{ Ready = @($bad, $good); Asked = $true }
            $o.Said = @([string]$c.Status.Text)
            Complete-GuiTask 0 @{ Ready = @($good); Asked = $true }
            $o.Said += [string]$c.Status.Text
            # A page of Configuración for what is already right: there is nothing to open.
            $o.Right = @(Get-GuiRead (New-JuicerFindingCard (New-JuicerFinding 'Pantalla' 'Ok' 'x' 'x' -Open 'ms-settings:display')) -Buttons).Count
            $script:Gui.Window.Close()
            $o
        }
        $r.Before | Should -Be '' -Because 'se acaba de mirar'
        $r.Labels | Should -Be @('Abrir Configuración')
        $r.Name | Should -Be 'Abrir Configuración: Tu monitor funciona a 60 Hz'
        $r.Door | Should -Be 'ms-settings:display-advanced'
        $r.Once | Should -Be 'Ready'
        $r.Quiet | Should -BeTrue
        $r.Titles | Should -Be @('Tu monitor funciona a 60 Hz: hecho', 'Queda poco sitio')
        $r.Texts | Should -Contain 'Tu monitor funciona a 60 Hz: hecho'
        $r.Texts | Should -Contain 'Ha cambiado el driver.'
        $r.Texts | Should -Not -Contain 'Uno menos que ayer.'
        $r.Texts | Should -Not -Contain 'Abrir Configuración'
        $r.Home | Should -Be '✓ Listo para jugar'
        $r.Elsewhere | Should -Be ''
        $r.Back | Should -Be 'Ready'
        $r.Asked | Should -Be @($false, $true)
        $r.Said | Should -Be @('Mirado otra vez: 1 cosa por mirar.', 'Mirado otra vez: listo para jugar.')
        $r.Right | Should -Be 0
    }

    It 'ninguna línea de «Listo para jugar» enseña el nombre de un ajuste dentro del programa' {
        $r = Invoke-InWindow {
            $script:Gui.Snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() }
            $script:Gui.Advice = @{}
            $in = @{
                GameMode = $false; HagsConfigured = $false; Windowed = $false; VrrOptimize = $false; MonitorUse = 'VRR'; GameDvr = $true; Rebar = $false; PlanKind = 'Economizador'
                OnBattery = $true; BatterySaver = $true; Build = 26100; MonitorHz = 60; MonitorMaxHz = 165; Vbs = $true; Hvci = $true
                Audio = @{ Bluetooth = $false; Name = 'Altavoces'; EnhancementsOff = $false; SampleRate = 44100; LowLatency = $true; DefaultMs = 10; MinMs = 3; CurrentFrames = 480; DefaultFrames = 480 }
            }
            $o = @{ Lines = 0; Texts = @() }
            foreach ($more in @{}, @{ PlanKind = 'Equilibrado'; CpuMax = 80; Hvci = $false }) {
                foreach ($k in $more.Keys) { $in[$k] = $more[$k] }
                $script:Gui.ReadyLines = @(Get-JuicerReadyStatus $in)
                Show-JuicerGuiReady
                $o.Lines += $c.ReadyPanel.Children.Count
                $o.Texts += @(Get-GuiRead $c.ReadyPanel)
            }
            $script:Gui.Window.Close()
            $o
        }
        $r.Lines | Should -BeGreaterThan 20
        @($r.Texts | Where-Object { $_ -match '«[a-z]+\.[a-z0-9]+»' }) | Should -BeNullOrEmpty
    }

    It 'lo que quedó esperando un reinicio se ve nada más abrir; con otra cuenta, lo que no se puede desde aquí está apagado y dice por qué' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $init = @{ Hw = @{ Cpu = @{}; Gpus = @(); Modules = @() }; HwOk = $false; Advice = @{}; Snapshot = @{ States = @{}; Dns = @(); Changes = @{}; Drift = @() }; RebootWaiting = @{}; AccountReason = ''; JournalError = $null }
            Complete-JuicerGuiInit $init
            Set-JuicerGuiUpkeep $false
            $o = @{ None = @([string]$c.RebootNote.Visibility, [string]$c.BtnReboot.Visibility); Free = @($c.ChkUpkeep.IsEnabled, $c.FineWatch.IsEnabled) }
            $init.RebootWaiting = @{ 'juegos.hags' = @{ Kind = 'Reinicio'; Id = 'juegos.hags'; Undone = $false; Title = 'Programación de la GPU' } }
            $init.AccountReason = 'Es cosa de tu usuario.'
            Complete-JuicerGuiInit $init
            $o.Waits = @([string]$c.RebootNote.Visibility, [string]$c.BtnReboot.Visibility)
            $o.Note = [string]$c.RebootNote.Text
            $o.Tip = [string]$c.RebootNote.ToolTip
            Set-JuicerGuiUpkeep $false
            $o.Off = @($c.ChkUpkeep.IsEnabled, $c.FineWatch.IsEnabled, [bool]$c.FineWatch.IsChecked)
            $o.Why = [string]$c.ChkUpkeep.ToolTip
            # Already on, it can be turned off from here.
            Set-JuicerGuiUpkeep $true
            $o.On = $c.ChkUpkeep.IsEnabled
            # Undone from here, it stops waiting.
            Update-JuicerGuiReboot $script:Gui.RebootIds @(@{ Id = 'juegos.hags'; Title = 'x'; Outcome = 'Deshecho'; Message = ''; Reboot = 'Reinicio' })
            Show-JuicerGuiReboot
            $o.Undone = [string]$c.RebootNote.Visibility
            $script:Gui.Window.Close()
            $o
        }
        $r.None | Should -Be @('Collapsed', 'Collapsed')
        $r.Free | Should -Be @($true, $true)
        $r.Waits | Should -Be @('Visible', 'Visible')
        $r.Note | Should -Be 'Reinicia para completar 1 cambio'
        $r.Tip | Should -BeLike 'Tiene que ser Reiniciar, no Apagar*'
        $r.Off | Should -Be @($false, $false, $false)
        $r.Why | Should -Be 'Es cosa de tu usuario.'
        $r.On | Should -BeTrue
        $r.Undone | Should -Be 'Collapsed'
    }
}

Describe 'Ventana: lo que se elige y lo que se está leyendo' -Skip:(-not $OnWindows) {
    It 'el DNS elegido sigue elegido aunque se lea todo otra vez, y el botón sólo se enciende con uno' {
        $r = Invoke-InWindow {
            $choose = { param([string]$Key) foreach ($item in @($c.DnsCombo.Items)) { if ([string]$item.Tag -eq $Key) { $c.DnsCombo.SelectedItem = $item } } }
            $look = { @([string]$c.DnsCombo.SelectedItem.Tag, $c.BtnDns.IsEnabled, ([string]$c.DnsNote.Text -like '*Elegido y sin aplicar*')) }
            $now = { param([string]$Provider) $script:Gui.Snapshot = @{ States = @{}; Dns = @(@{ Adapter = 'Ethernet'; V4 = @('10.0.0.1'); V6 = @(); Provider = $Provider }); Changes = @{}; Drift = @() }; Show-JuicerGuiPowerAndDns }
            & $now 'Cloudflare'
            $o = @{ Items = @($c.DnsCombo.Items.Count); First = & $look }
            & $choose 'Quad9'
            $o.Chosen = & $look
            & $now 'Cloudflare'
            $o.Kept = & $look
            $o.Items += $c.DnsCombo.Items.Count
            & $now 'Quad9'
            $o.InForce = & $look
            $o.Left = [string]$script:Gui.DnsChosen
            & $now 'Otro'
            $o.Unknown = & $look
            $o.Why = [string]$c.BtnDns.ToolTip
            & $choose 'Google'
            $o.Again = & $look
            $script:Gui.Shield = @{ Active = $true; ProviderTitle = 'CleanBrowsing' }
            Show-JuicerGuiPowerAndDns
            $o.Locked = @($c.DnsCombo.IsEnabled, $c.BtnDns.IsEnabled, [string]$script:Gui.DnsChosen)
            $script:Gui.Window.Close()
            $o
        }
        $r.Items[0] | Should -BeGreaterThan 3
        $r.Items[1] | Should -Be $r.Items[0]
        $r.First | Should -Be @('Cloudflare', $true, $false)
        $r.Chosen | Should -Be @('Quad9', $true, $true)
        $r.Kept | Should -Be @('Quad9', $true, $true)
        $r.InForce | Should -Be @('Quad9', $true, $false)
        $r.Left | Should -Be ''
        $r.Unknown | Should -Be @('', $false, $false)
        $r.Why | Should -Be 'Elige antes un DNS de la lista.'
        $r.Again | Should -Be @('Google', $true, $true)
        $r.Locked | Should -Be @($false, $false, '')
    }

    It 'una lista que se está leyendo lo dice, y si no se puede leer dice cómo volver a intentarlo' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $texts = { foreach ($n in 'DebloatPanel', 'StartupPanel', 'FineGuidePanel') { @(Get-GuiRead $c[$n]) -join '|' } }
            $ask = { Start-JuicerGuiDebloat; Start-JuicerGuiStartupList; Start-JuicerGuiFineTune }
            & $ask
            $o = @{ Reading = @(& $texts) }
            foreach ($t in @($script:Gui.Asked)) { & $t.Failed }
            $o.Failed = @(& $texts)
            & $ask
            $o.Again = @(& $texts)
            # With a list already there, it stays while it is read again.
            Show-JuicerGuiStartup @(@{ Id = 'run:a'; Name = 'Asistente'; Kind = 'Run'; Enabled = $true; Verdict = ''; Why = ''; Command = 'a.exe'; Source = 'Registro' })
            Start-JuicerGuiStartupList
            $o.Stays = @(Get-GuiRead $c.StartupPanel)[0]
            foreach ($t in @($script:Gui.Asked)[-1]) { & $t.Failed }
            $o.StaysToo = @(Get-GuiRead $c.StartupPanel)[0]
            $script:Gui.Window.Close()
            $o
        }
        $r.Reading[0] | Should -BeLike 'Leyendo las apps instaladas…*'
        $r.Reading[1] | Should -Be 'Leyendo los programas de inicio…'
        $r.Reading[2] | Should -BeLike 'Buscando los valores de partida*'
        $r.Failed[0] | Should -Be 'No se ha podido leer. Pulsa «Volver a leer».'
        $r.Failed[1] | Should -Be 'No se ha podido leer. Pulsa «Volver a leer».'
        $r.Failed[2] | Should -Be 'No se ha podido leer. Pulsa F5 para volver a intentarlo.'
        $r.Again | Should -Be $r.Reading
        $r.Stays | Should -Be 'Asistente'
        $r.StaysToo | Should -Be 'Asistente'
    }

    It 'el botón de quitar apps dice cuántas, y sin ninguna está apagado' {
        $r = Invoke-InWindow {
            $look = { @([string]$c.BtnDebloatRemove.Content, $c.BtnDebloatRemove.IsEnabled) }
            $o = @{ Start = & $look; Why = [string]$c.BtnDebloatRemove.ToolTip }
            $app = { param([string]$Name, [bool]$Good) @{ Name = $Name; Title = $Name; What = 'x'; Class = 'Seguro'; Need = ''; Retired = ''; Recommended = $Good } }
            Show-JuicerGuiDebloat @((& $app 'a' $true), (& $app 'b' $false))
            Invoke-GuiButton 'BtnDebloatRecommended'
            $o.Safe = & $look
            $box = $script:Gui.AppChecks['b'].Check
            $box.IsChecked = $true
            Push-GuiButton $box
            $o.Click = & $look
            # Read again: what is ticked stays, and so does the count.
            Show-JuicerGuiDebloat @((& $app 'a' $true), (& $app 'b' $false))
            $o.Again = & $look
            Invoke-GuiButton 'BtnDebloatNone'
            $o.None = & $look
            $script:Gui.Window.Close()
            $o
        }
        $r.Start | Should -Be @('Quitar seleccionadas', $false)
        $r.Why | Should -Be 'Marca antes las apps que quieras quitar.'
        $r.Safe | Should -Be @('Quitar seleccionadas (1)', $true)
        $r.Click | Should -Be @('Quitar seleccionadas (2)', $true)
        $r.Again | Should -Be @('Quitar seleccionadas (2)', $true)
        $r.None | Should -Be @('Quitar seleccionadas', $false)
    }

    It 'un clic en Arranque no cambia la lista de orden; volver a leerla, sí' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $program = { param([string]$Id, [bool]$On) @{ Id = $Id; Name = $Id; Kind = 'Run'; Enabled = $On; Verdict = ''; Why = ''; Command = "$Id.exe"; Source = 'Registro' } }
            $order = { @($c.StartupPanel.Children | ForEach-Object { [string]$_.Tag.Id }) -join '' }
            Show-JuicerGuiStartup @((& $program 'a' $true), (& $program 'b' $true), (& $program 'c' $true))
            $o = @{ First = & $order }
            $box = $c.StartupPanel.Children[0]
            $box.IsChecked = $false
            Push-GuiButton $box
            $now = @((& $program 'a' $false), (& $program 'b' $true), (& $program 'c' $true))
            Complete-GuiTask 0 @{ Item = @{ Id = 'a'; Name = 'a'; Enable = $false }; Items = $now; Results = @(@{ Id = 'a'; Title = 'a'; Outcome = 'Aplicado'; Message = ''; Reboot = 'Sesion' }) }
            $o.Clicked = & $order
            $o.Said = [string]$c.Status.Text
            Start-JuicerGuiStartupList
            Complete-GuiTask -1 @{ Items = $now; Results = @() }
            $o.Read = & $order
            $script:Gui.Window.Close()
            $o
        }
        $r.First | Should -Be 'abc'
        $r.Clicked | Should -Be 'abc'
        $r.Said | Should -Be 'a: ya no arranca con Windows.'
        $r.Read | Should -Be 'bca'
    }

    It 'una medida se enseña antes que lo de siempre, con su hora, también con una prueba de conexión encima' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Format-JuicerHardwareSummary { 'Un equipo' }
            $script:Gui.Connection = @{ Findings = @((New-JuicerFinding 'Red' 'Medio' 'Hay cortes' 'x')); At = (Get-Date) }
            Start-JuicerGuiMeasure
            Complete-GuiTask 0 @{ Findings = @((New-JuicerFinding 'Medida' 'Info' 'Arranque: 20 s' 'x')) }
            $o = @{ Texts = @(Get-GuiRead $c.AuditPanel | Where-Object { $_ -notin 'x', 'MEDIO', 'INFO' }); Status = [string]$c.Status.Text }
            $script:Gui.Window.Close()
            $o
        }
        $r.Texts[0] | Should -BeLike 'Tu conexión (*)'
        $r.Texts[1] | Should -Be 'Hay cortes'
        $r.Texts[2] | Should -BeLike 'Antes y después (*)'
        $r.Texts[3] | Should -Be 'Arranque: 20 s'
        $r.Texts[4] | Should -Be 'Este equipo'
        $r.Status | Should -Be 'Medida hecha: está en Equipo, en «Antes y después».'
    }

    It 'las preferencias conservan sus interruptores al leerse otra vez, y lo que no se puede dice por qué' {
        $r = Invoke-InWindow {
            $states = @{}
            foreach ($t in @(Get-JuicerCatalog)) { $states[$t.Id] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false } }
            $states['comp.wsl'] = @{ State = 'NoAplica'; Reason = 'Este Windows no lo trae.'; Undoable = $false }
            $states['ui.carpetas'] = @{ State = 'NoAplica'; Reason = 'Aquí no cambia nada.'; Undoable = $false }
            $states['juegos.modo'] = @{ State = 'Error'; Reason = 'Excepción 0x80070005'; Undoable = $false }
            $script:Gui.Snapshot = @{ States = $states; Dns = @(); Changes = @{}; Drift = @(); SystemRestoreOff = $false }
            Show-JuicerGuiTweaks
            $box = { param($Panel, [string]$Id) @($Panel.Children | Where-Object { [string]$_.Tag -eq $Id })[0] }
            $names = 'System.Windows.Automation.AutomationProperties' -as [type]
            $first = & $box $c.PrefPanel 'pref.extensiones'
            $states['pref.extensiones'] = @{ State = 'Aplicado'; Reason = ''; Undoable = $true }
            Show-JuicerGuiToggleLists
            $o = @{ Same = [object]::ReferenceEquals($first, (& $box $c.PrefPanel 'pref.extensiones')); On = [bool]$first.IsChecked; Usable = $first.IsEnabled }
            $wsl = & $box $c.CompPanel 'comp.wsl'
            $o.Wsl = @(Get-GuiRead $wsl)
            $o.WslName = $names::GetName($wsl)
            $o.WslOn = $wsl.IsEnabled
            # It applies now: another row, without the reason.
            $states['comp.wsl'] = @{ State = 'Pendiente'; Reason = ''; Undoable = $false }
            Show-JuicerGuiToggleLists
            $o.WslAfter = @(Get-GuiRead (& $box $c.CompPanel 'comp.wsl')).Count
            # The same in the list of tweaks, where «todos» does not tick it.
            $line = { param([string]$Id) @($script:Gui.Checks[$Id].Content.Inlines | ForEach-Object { [string]$_.Text }) -join '' }
            $c.TweakShow.SelectedIndex = 1
            Set-JuicerGuiCategoryChecks (Find-JuicerTweak 'ui.carpetas').Category $true
            $o.Folders = @((& $line 'ui.carpetas'), $script:Gui.Checks['ui.carpetas'].IsEnabled, [bool]$script:Gui.Checks['ui.carpetas'].IsChecked)
            $o.Unread = & $line 'juegos.modo'
            $script:Gui.Window.Close()
            $o
        }
        $r.Same | Should -BeTrue -Because 'con uno nuevo se perdería el sitio del teclado'
        $r.On | Should -BeTrue
        $r.Usable | Should -BeTrue
        $r.Wsl[1] | Should -Be 'Este Windows no lo trae.'
        $r.WslName | Should -BeLike '?*, no aplica: Este Windows no lo trae.'
        $r.WslOn | Should -BeFalse
        $r.WslAfter | Should -Be 1
        $r.Folders[0] | Should -BeLike '*– no aplica*Aquí no cambia nada.'
        $r.Folders[1] | Should -BeFalse
        $r.Folders[2] | Should -BeFalse
        $r.Unread | Should -BeLike '*sin leer*No se ha podido leer su estado.'
        $r.Unread | Should -Not -BeLike '*0x80070005*'
    }

    It 'Deshacer dice de qué cuenta es un cambio, y quitar Win Juicer ofrece la salida si lo para una app que ya no se puede reinstalar' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Get-JuicerEntryAccount {
                param($Entry)
                if ($Entry.Id -eq 'a') { 'PC\Ana' } else { '' }
            }
            $row = New-JuicerGuiUndoRow @{ Id = 'a'; Title = 'Uno'; Reboot = 'No' } $false
            $o = @{ Row = @($row.Content.Inlines | ForEach-Object { [string]$_.Text }) -join ''; Name = ('System.Windows.Automation.AutomationProperties' -as [type])::GetName($row) }
            $o.Mine = @((New-JuicerGuiUndoRow @{ Id = 'b'; Title = 'Dos'; Reboot = 'No' } $false).Content.Inlines).Count
            $forget = { @($script:Gui.Asked | Where-Object { $_.Work -eq 'ForgetApp' }) }
            $stop = @{ Ok = $false; Message = 'Win Juicer no se ha quitado.'; Results = @(); Pending = @(); Gone = @() }
            Complete-JuicerGuiUninstall $stop
            $o.Nothing = @(& $forget).Count
            $stop.Gone = @('app:Microsoft.WindowsMaps')
            Complete-JuicerGuiUninstall $stop
            $task = @(& $forget)[0]
            $o.Asked = @([string]$task.Arguments.Ids, [bool]$task.Arguments.Again)
            $o.Question = [string]@($script:Gui.Questions)[-1].Text
            $script:Gui.Asked.Clear()
            & $task.Done @{ Ids = @('app:Microsoft.WindowsMaps'); Again = $false }
            $o.Still = @($script:Gui.Asked | Where-Object { $_.Work -eq 'UninstallPlan' }).Count
            & $task.Done @{ Ids = @('app:Microsoft.WindowsMaps'); Again = $true }
            $o.Then = @($script:Gui.Asked | Where-Object { $_.Work -eq 'UninstallPlan' }).Count
            $script:Gui.Window.Close()
            $o
        }
        $r.Row | Should -Be 'UnoDe la cuenta PC\Ana'
        $r.Name | Should -Be 'Uno, de la cuenta PC\Ana'
        $r.Mine | Should -Be 1
        $r.Nothing | Should -Be 0
        $r.Asked | Should -Be @('app:Microsoft.WindowsMaps', $true)
        $r.Question | Should -BeLike '*Mapas no se puede reinstalar*'
        $r.Still | Should -Be 0
        $r.Then | Should -Be 1
    }
}

Describe 'Ventana: «Mi red», con la ventana de verdad' -Skip:(-not $OnWindows) {
    It 'al abrirla: cómo estás conectado, una pregunta y «Medir», y cabe en la ventana pequeña' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $o = @{ Before = [string]$c.NetLine.Text }
            $script:Gui.Ready = $true
            $c.Tabs.SelectedItem = $c.TabRed
            $o.Key = Invoke-JuicerGuiKey 'F5' $false
            $o.Read = @($script:Gui.Asked | ForEach-Object { "$($_.Work) $($_.Arguments.Count) $($_.Quiet)" })
            $done = $script:Gui.Asked[0].Done
            & $done @{ State = (New-GuiNetState) }
            Set-GuiSize 960 620
            $o.Shown = @(Get-GuiRead $c.NetPage)
            $o.Choices = @($c.NetChoices.Children | ForEach-Object { [string]$_.Content })
            $o.None = @([bool]$c.BtnNetAnswer.IsEnabled, [string]$c.BtnNetAnswer.ToolTip)
            $o.Cities = (Get-GuiBox $c.BtnNetCities).Bottom
            $o.Bottom = (Get-GuiBox $c.NetScroll).Bottom
            $o.Cut = @(Get-GuiCut $c.NetPage (Get-GuiBox $c.NetPage).Right)
            # What is ticked stays, although the page is read again meanwhile.
            $c.NetChoices.Children[1].IsChecked = $true
            Complete-JuicerGuiNet @{ State = (New-GuiNetState) }
            $o.Ticked = @((Get-JuicerGuiNetChoice), [string]$c.BtnNetAnswer.IsEnabled)
            Invoke-GuiButton 'BtnNetAnswer'
            $o.Saves = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Setup) $($script:Gui.Asked[-1].Quiet)"
            Complete-JuicerGuiNet @{ Setup = 'Repetidor'; Set = @{ Saved = $true; Why = '' }; State = (New-GuiNetState 'Repetidor') }
            $o.Answered = @(Get-GuiRead $c.NetPage)
            # «Cambiar»: the same question with what was said ticked, and a way to leave it as it was.
            Invoke-GuiButton 'BtnNetChange'
            $o.Change = @([string]$c.NetAsk.Visibility, (Get-JuicerGuiNetChoice), [string]$c.BtnNetAnswerSkip.Visibility, [string]$c.BtnNetChange.Visibility)
            Invoke-GuiButton 'BtnNetAnswerSkip'
            $o.Left = @([string]$c.NetAsk.Visibility, [string]$c.BtnNetChange.Visibility)
            Invoke-GuiButton 'BtnNetForget'
            $o.Forget = @($script:Gui.Questions[-1].Yes, $script:Gui.Questions[-1].Kind, [string]$script:Gui.Asked[-1].Arguments.Forget)
            Complete-JuicerGuiNet @{ Setup = ''; Gone = $true; State = (New-GuiNetState) }
            $o.Again = @([string]$c.NetAsk.Visibility, [string]$c.NetSetupRow.Visibility)
            $script:Gui.Window.Close()
            $o
        }
        $r.Before | Should -Be 'Mirando cómo estás conectado…'
        $r.Key | Should -BeTrue
        # Every time it is opened, and with F5, without taking the buttons away meanwhile.
        $r.Read | Should -Be @('NetState 0 True', 'NetState 0 True')
        $r.Shown[0..3] | Should -Be @('Cómo estás conectado', 'Por cable, a 1 Gb/s', 'El cable de tu PC, ¿a qué aparato llega?', 'Si pasa por un switch, mira adónde llega el switch.')
        foreach ($text in 'Guardar', 'Medir', 'Medir sin ocupar la línea', 'Ping a otras ciudades', 'Vigilar mientras juego') { $r.Shown | Should -Contain $text }
        foreach ($text in 'Qué hacer, por orden', 'Las cifras', 'Antes y ahora', 'Cambiar', 'Olvidar esta red', 'Ocupar yo la línea', 'Dejarlo como está', 'Parar', 'Cancelar') { $r.Shown | Should -Not -Contain $text }
        $r.Choices | Should -Be @('Al router', 'A un repetidor o amplificador', 'A un aparato mesh', 'A un enchufe con internet (PLC)', 'A un móvil', 'No lo sé')
        $r.None | Should -Be @($false, 'Elige primero una de las opciones.')
        $r.Cities | Should -BeLessThan $r.Bottom -Because 'los botones de medir se ven sin bajar'
        $r.Cut | Should -BeNullOrEmpty
        $r.Ticked | Should -Be @('Repetidor', 'True')
        $r.Saves | Should -Be 'NetState Repetidor False'
        $r.Answered | Should -Contain 'Tu PC va por cable a un repetidor.'
        $r.Answered | Should -Contain 'Cambiar'
        $r.Answered | Should -Contain 'Olvidar esta red'
        $r.Answered | Should -Not -Contain 'El cable de tu PC, ¿a qué aparato llega?'
        $r.Change | Should -Be @('Visible', 'Repetidor', 'Visible', 'Collapsed')
        $r.Left | Should -Be @('Collapsed', 'Visible')
        $r.Forget | Should -Be @('Olvidar', 'Warning', 'True')
        $r.Again | Should -Be @('Visible', 'Collapsed')
    }

    It 'sin conexión, con una VPN, sin poder leerlo, con datos de pago o sin poder recordarlo: lo dice y no pregunta de más' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $o = @{}
            $see = { @([string]$c.NetLine.Visibility, [string]$c.NetNote.Text, [string]$c.NetAsk.Visibility, [string]$c.NetSetupRow.Visibility, [string]$c.BtnNetOwn.Visibility) }
            Complete-JuicerGuiNet @{ State = $null }
            $o.Unread = @([string]$c.NetLine.Text, [string]$c.NetAsk.Visibility)
            Complete-JuicerGuiNet @{ State = (New-GuiNetState '' @{ Link = $null; Route = $null; Line = ''; Question = $null; Note = 'Ahora mismo Windows no tiene por dónde salir a internet.' }) }
            $o.Nothing = & $see
            Complete-JuicerGuiNet @{ State = (New-GuiNetState '' @{ Link = $null; Vpn = $true; Line = ''; Question = $null; Note = 'Todo sale por «Mi VPN».' }) }
            $o.Vpn = & $see
            # Without it, the engine is told nothing it has not been told.
            Complete-JuicerGuiNet @{ State = (New-GuiNetState 'Router') }
            Invoke-GuiButton 'BtnNetMeasure'
            $o.Normal = "$($script:Gui.Questions[-1].Kind) $($script:Gui.Asked[-1].Arguments.Load) $($script:Gui.Asked[-1].Arguments.AllowMetered) $($c.BtnNetOwn.Visibility)"
            # A phone spends data too, and Windows does not say so: kept, or only said while the window is open.
            Complete-JuicerGuiNet @{ State = (New-GuiNetState 'Movil') }
            Invoke-GuiButton 'BtnNetMeasure'
            $o.Phone = @("$($script:Gui.Questions[-1].Kind) $($script:Gui.Asked[-1].Arguments.AllowMetered) $($c.BtnNetOwn.Visibility)", $script:Gui.Questions[-1].Text)
            Complete-JuicerGuiNet @{ Setup = 'Movil'; Set = @{ Saved = $false; Why = 'x' }; State = (New-GuiNetState '' @{ CanSave = $false; Key = '' }) }
            Invoke-GuiButton 'BtnNetMeasure'
            $o.Said = @("$($script:Gui.Questions[-1].Kind) $($script:Gui.Asked[-1].Arguments.AllowMetered) $($c.BtnNetOwn.Visibility)", $script:Gui.Questions[-1].Text)
            Invoke-GuiButton 'BtnNetQuiet'
            $o.PhoneQuiet = "$($script:Gui.Questions[-1].Kind) $($script:Gui.Asked[-1].Arguments.AllowMetered)"
            $script:Gui.Net.Session = $null
            Complete-JuicerGuiNet @{ State = (New-GuiNetState 'Movil' @{ Metered = $true }) }
            $o.Metered = & $see
            Invoke-GuiButton 'BtnNetMeasure'
            $o.Paid = @($script:Gui.Questions[-1].Kind, $script:Gui.Questions[-1].Text, [string]$script:Gui.Asked[-1].Arguments.AllowMetered)
            Invoke-GuiButton 'BtnNetQuiet'
            Invoke-GuiButton 'BtnNetOwn'
            $o.Rest = @($script:Gui.Asked | Select-Object -Last 2 | ForEach-Object { "$($_.Work) $($_.Arguments.Load) $($_.Arguments.OwnLoad) $($_.Arguments.AllowMetered)" })
            # What cannot be remembered is used while the window is open, on this network and on no other.
            Complete-JuicerGuiNet @{ State = (New-GuiNetState '' @{ CanSave = $false; Key = '' }) }
            $o.Cannot = @([string]$c.NetAskNote.Visibility, [string]$c.BtnNetAnswer.Content)
            Complete-JuicerGuiNet @{ Setup = 'Plc'; Set = @{ Saved = $false; Why = 'Windows no dice cuál es tu router.' }; State = (New-GuiNetState '' @{ CanSave = $false; Key = '' }) }
            Invoke-GuiButton 'BtnNetQuiet'
            $o.Session = @([string]$c.NetSetupLine.Text, [string]$c.NetSetupNote.Text, [string]$c.NetAsk.Visibility, [string]$script:Gui.Asked[-1].Arguments.Setup)
            Complete-JuicerGuiNet @{ State = (New-GuiNetState '' @{ CanSave = $false; Key = ''; Route = @{ Guid = '{A}'; Gateway = '10.0.0.1'; Name = 'Ethernet' } }) }
            Invoke-GuiButton 'BtnNetQuiet'
            $o.Other = @([string]$c.NetAsk.Visibility, [string]$script:Gui.Asked[-1].Arguments.Setup)
            $script:Gui.Window.Close()
            $o
        }
        $r.Unread | Should -Be @('No se ha podido leer cómo estás conectado. Puedes medir igualmente.', 'Collapsed')
        $r.Nothing | Should -Be @('Collapsed', 'Ahora mismo Windows no tiene por dónde salir a internet.', 'Collapsed', 'Collapsed', 'Collapsed')
        $r.Vpn | Should -Be @('Collapsed', 'Todo sale por «Mi VPN».', 'Collapsed', 'Collapsed', 'Collapsed')
        $r.Normal | Should -Be 'Question True False Collapsed'
        foreach ($phone in $r.Phone, $r.Said) {
            $phone[0] | Should -Be 'Warning True Visible'
            $phone[1] | Should -BeLike '¿Medir tu conexión?*Sales a internet por un móvil: esto gasta de sus datos*'
        }
        $r.PhoneQuiet | Should -Be 'Question False' -Because 'sin ocupar la línea no se gasta casi nada'
        $r.Metered[4] | Should -Be 'Visible' -Because 'puede ocuparla con lo que iba a descargar igual'
        $r.Paid[0] | Should -Be 'Warning'
        $r.Paid[1] | Should -BeLike '¿Medir tu conexión?*de uso medido: esto gasta de tus datos*'
        $r.Paid[2] | Should -Be 'True'
        $r.Rest | Should -Be @('HomeNet False False False', 'HomeNet False True False')
        $r.Cannot | Should -Be @('Visible', 'Usarlo ahora')
        $r.Session | Should -Be @('Tu PC va por cable a un PLC.', 'Windows no dice cuál es tu router.', 'Collapsed', 'Plc')
        $r.Other | Should -Be @('Visible', '')
    }

    It 'medido con un repetidor malo: el veredicto primero, tres cosas que hacer y las cifras, sin cortar nada' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $c.Tabs.SelectedItem = $c.TabRed
            $o = @{ Cut = @(); Tops = @(); Over = @() }
            # Not answered yet: the question goes under the verdict, with what the measurement has seen.
            $run = New-GuiNetRun '' 129 64 127 -Over @{ Hint = @{ Setup = 'Repetidor'; Text = 'Una pista.' } }
            Invoke-GuiButton 'BtnNetMeasure'
            $done = $script:Gui.Asked[-1].Done
            & $done @{ Run = $run; At = [datetime]'2020-05-01T19:03:00'; State = (New-GuiNetState) }
            Set-GuiSize 1220 800
            $o.Ask = @((Get-GuiBox $c.NetVerdictTitle).Bottom, (Get-GuiBox $c.NetAskText).Top, (Get-GuiBox $c.NetAskText).Bottom, (Get-GuiBox $c.NetAdviceHead).Top)
            $o.Hint = [string]$c.NetAskHint.Text
            # Answered: that result did not know, and it says so where «Medir» is.
            Complete-JuicerGuiNet @{ Setup = 'Repetidor'; Set = @{ Saved = $true; Why = '' }; State = (New-GuiNetState 'Repetidor') }
            $o.Old = @([string]$c.NetAskLater.Visibility, [string]$c.NetSetupNote.Text)
            $run = New-GuiNetRun 'Repetidor' 129 64 127
            & $done @{ Run = $run; At = [datetime]'2020-05-01T19:03:00'; State = (New-GuiNetState 'Repetidor') }
            $o.Note = [string]$c.NetSetupNote.Visibility
            $o.Title = @([string]$c.NetVerdictTitle.Text, [string]$c.NetVerdictWhen.Text, [string]$run.Verdict.Title)
            $o.Body = @(Get-GuiRead $c.NetVerdictBody)
            $o.Verdict = $run.Verdict
            $o.Cards = @($c.NetAdvicePanel.Children | ForEach-Object { , @(Get-GuiRead $_) })
            $o.Advice = @($run.Advice | ForEach-Object { [string]$_.Title })
            $o.Lines = @(Get-GuiRead $c.NetLines)
            $o.Text = [string]$c.NetMeasureText.Visibility
            foreach ($advanced in $false, $true) {
                Set-JuicerGuiAdvanced $advanced
                foreach ($size in @(@(1220, 800), @(960, 620))) {
                    Set-GuiSize $size[0] $size[1]
                    $c.NetScroll.ScrollToTop()
                    $c.NetScroll.UpdateLayout()
                    $o.Cut += @(Get-GuiCut $c.NetPage (Get-GuiBox $c.NetPage).Right)
                    $o.Over += $c.NetScroll.ScrollableWidth
                    $o.Tops += , @((Get-GuiBox $c.NetVerdictTitle).Bottom, (Get-GuiBox $c.NetScroll).Bottom, (Get-GuiBox $c.NetAdviceHead).Top, (Get-GuiBox $c.NetLines).Top, (Get-GuiBox $c.NetWatchCard).Top)
                }
            }
            $o.More = [string]$c.BtnNetAdviceAll.Visibility
            Invoke-GuiButton 'BtnNetAdviceAll'
            $o.All = @($c.NetAdvicePanel.Children.Count, [string]$c.BtnNetAdviceAll.Visibility)
            $script:Gui.Window.Close()
            $o
        }
        $r.Ask[1] | Should -BeGreaterThan $r.Ask[0]
        $r.Ask[3] | Should -BeGreaterThan $r.Ask[2]
        $r.Hint | Should -Be 'Una pista.'
        $r.Old[0] | Should -Be 'Collapsed'
        $r.Old[1] | Should -BeLike '*mide otra vez*'
        $r.Note | Should -Be 'Collapsed'
        # The words of the engine, as they are.
        $r.Title[0] | Should -Be $r.Title[2]
        $r.Title[0] | Should -BeLike 'Cuando la línea se llena, el atasco*'
        $r.Title[1] | Should -BeLike 'Medido: *, 19:03'
        $r.Body | Should -Be @($r.Verdict.Detail, $r.Verdict.Why, $r.Verdict.Explain)
        $r.Advice.Count | Should -BeGreaterThan 3
        $r.Cards.Count | Should -Be 3
        foreach ($i in 0..2) {
            $r.Cards[$i][0] | Should -Be "$($i + 1)"
            $r.Cards[$i][1] | Should -Be $r.Advice[$i]
            $r.Cards[$i][-1] | Should -BeIn 'Gratis', 'Un cable', 'Comprar'
        }
        $r.Lines[0] | Should -BeLike 'En calma: 16 ms. Con una descarga: 145 ms*'
        $r.Text | Should -Be 'Collapsed'
        $r.Cut | Should -BeNullOrEmpty
        foreach ($wide in $r.Over) { $wide | Should -Be 0 }
        $r.Tops.Count | Should -Be 4
        foreach ($at in $r.Tops) {
            $at[0] | Should -BeLessThan $at[1] -Because 'el veredicto se ve sin bajar'
            $at[2] | Should -BeGreaterThan $at[0]
            $at[3] | Should -BeGreaterThan $at[2]
            $at[4] | Should -BeGreaterThan $at[3]
        }
        $r.More | Should -Be 'Visible'
        $r.All | Should -Be @($r.Advice.Count, 'Collapsed')
    }

    It 'todo bien: sin nada que hacer no hay lista de cosas que hacer; y si no vale para otro día, lo dice' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $o = @{}
            $run = New-GuiNetRun 'Router' 5 5 1 -Over @{ RouterUrl = ''; SavedWhy = 'Esta medida no se guarda.' }
            Complete-JuicerGuiNetRun @{ Run = $run; State = (New-GuiNetState 'Router') }
            $o.Good = @([string]$c.NetVerdictTitle.Text, [string]$c.NetVerdictTitle.Foreground, [string]$c.NetAdviceHead.Visibility, [string]$c.BtnNetAdviceAll.Visibility, [string]$c.NetLoadPanel.Visibility, [string]$c.NetCompareCard.Visibility, [string]$c.BtnNetRouter.Visibility)
            $o.Lines = @(Get-GuiRead $c.NetLines)
            # Only in calm, on a line that is paid for: what could not be measured, and the way to do it.
            $run = New-GuiNetRun 'Movil' -Calm -Over @{ LoadNote = 'No se ha ocupado la línea.'; OfferOwn = $true }
            Complete-JuicerGuiNetRun @{ Run = $run; State = (New-GuiNetState 'Movil' @{ Metered = $true }) }
            $o.Calm = @([string]$c.NetLoadNote.Text, [string]$c.BtnNetOwnHere.Visibility, [string]$c.BtnNetOwn.Visibility)
            # Neither a game nor «Cancelar» wipes what was on screen.
            Complete-JuicerGuiNetRun @{ Refused = 'Tienes un juego abierto: ciérralo y mide después.' }
            $o.Refused = [string]$script:Gui.Silent[-1]
            Complete-JuicerGuiNetRun @{ Run = @{ Cancelled = $true; Verdict = $null } }
            $o.After = @([string]$c.NetResult.Visibility, [string]$c.NetLoadNote.Text, [string]$c.Status.Text)
            $script:Gui.Window.Close()
            $o
        }
        $r.Good | Should -Be @('Tu conexión va bien, en calma y ocupada', '#FF4CC38A', 'Collapsed', 'Collapsed', 'Collapsed', 'Collapsed', 'Collapsed')
        $r.Lines | Should -Contain 'Esta medida no se guarda.'
        $r.Calm | Should -Be @('No se ha ocupado la línea.', 'Visible', 'Collapsed')
        $r.Refused | Should -Be '[Warning] Tienes un juego abierto: ciérralo y mide después.'
        $r.After[0] | Should -Be 'Visible'
        $r.After[1] | Should -Be 'No se ha ocupado la línea.'
        $r.After[2] | Should -BeLike 'Cancelado*'
    }

    It 'cada consejo y cada ajuste lleva el botón que le toca, y ninguno sale dos veces' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Open-JuicerSettingsPage {
                param($Uri)
                $script:Gui.OpenedPage = $Uri
            }
            $script:Gui.Snapshot.States = @{ 'reparar.tarjetared' = @{ State = 'Pendiente' } }
            $tip = { param([string]$Id, [string]$Fix, [string]$Url) @{ Id = $Id; Cost = 0; Title = "Consejo $Id"; Why = 'Porque sí.'; How = 'Así.'; Fix = $Fix; Url = $Url } }
            $offer = { param([string]$Id, [string]$Skip) @{ Id = $Id; Title = "Ajuste $Id"; Why = 'Porque sí.'; Trial = ($Id -in 'red.wifiahorro', 'red.cableprimero'); Skip = $Skip } }
            $state = New-GuiNetState 'Router' @{
                Offers = @((& $offer 'red.cableprimero' ''), (& $offer 'reparar.tarjetared' ''), (& $offer 'red.wifiahorro' 'Ahora vas por cable.'))
                Findings = @(@{ Area = 'Red'; Severity = 'Medio'; Title = 'Un problema'; Detail = 'x'; Fix = 'reparar.tarjetared'; Go = 'TabRed' })
            }
            $run = New-GuiNetRun 'Router' 129 64 0 -Over @{ Advice = @((& $tip 'uno' 'red.cableprimero' ''), (& $tip 'dos' 'reparar.tarjetared' ''), (& $tip 'tres' 'red.eee' ''), (& $tip 'cuatro' '' 'router'), (& $tip 'cinco' '' 'ms-settings:delivery-optimization'), (& $tip 'vigilar' '' '')) }
            Complete-JuicerGuiNetRun @{ Run = $run; State = $state }
            $script:Gui.Net.ShowAll = $true
            Show-JuicerGuiNet
            $o = @{ Cards = @($c.NetAdvicePanel.Children | ForEach-Object { (@(Get-GuiRead $_ -Buttons | ForEach-Object { [string]$_.Content }) -join '+') }); Asked = @() }
            $names = 'System.Windows.Automation.AutomationProperties' -as [type]
            $buttons = @(Get-GuiRead $c.NetAdvicePanel -Buttons)
            $o.Names = @($buttons | ForEach-Object { $names::GetName($_) })
            foreach ($b in $buttons) {
                $script:Gui.Asked.Clear()
                $script:Gui.Questions.Clear()
                Push-GuiButton $b
                $o.Asked += "$(@($script:Gui.Questions | ForEach-Object { $_.Yes }) -join '')>$(@($script:Gui.Asked | ForEach-Object { "$($_.Work) $($_.Arguments.Id)" }) -join '')".Trim()
            }
            $o.Page = [string]$script:Gui.OpenedPage
            # Two of the three offers are already up there.
            $o.Offers = @(Get-GuiRead $c.NetOffers)
            $o.Off = @(Get-GuiRead $c.NetOffers -Buttons | ForEach-Object { [bool]$_.IsEnabled })
            $o.Findings = @(@(Get-GuiRead $c.NetFindings), @(Get-GuiRead $c.NetFindings -Buttons).Count)
            # How a trial ended: on top, until it is closed.
            Complete-JuicerGuiNetTrial @{ Trial = @{ Kept = $true; Title = 'Ajuste'; Detail = 'Por el cable va mejor.' }; State = $state }
            $o.Trial = @([string]$c.NetTrialCard.Visibility, [string]$c.NetTrialTitle.Text, [string]$c.NetTrialText.Text)
            $o.Reads = [string]$script:Gui.Asked[-1].Work
            Invoke-GuiButton 'BtnNetTrialClose'
            $o.Closed = [string]$c.NetTrialCard.Visibility
            $script:Gui.Window.Close()
            $o
        }
        $r.Cards | Should -Be @('Probar', 'Aplicar', '', 'Abrir la página de tu router', 'Abrir Configuración', 'Vigilar mientras juego')
        $r.Names | Should -Contain 'Probar: Consejo uno'
        $r.Names | Should -Contain 'Abrir Configuración: Consejo cinco'
        $r.Asked | Should -Be @('Probar>NetTrial red.cableprimero', 'Aplicar>NetTrial reparar.tarjetared', '>NetRouter', '>', 'Vigilar>NetWatchStart')
        $r.Page | Should -Be 'ms-settings:delivery-optimization'
        $r.Offers | Should -Be @('Ajuste red.wifiahorro', 'Porque sí.', 'Probar', 'Ahora vas por cable.')
        $r.Off | Should -Be @($false)
        $r.Findings[0] | Should -Contain 'Un problema'
        $r.Findings[1] | Should -Be 0 -Because 'su ajuste ya tiene botón, y ya estamos en Mi red'
        $r.Trial | Should -Be @('Visible', 'Ajuste', 'Por el cable va mejor.')
        $r.Reads | Should -Be 'Snapshot'
        $r.Closed | Should -Be 'Collapsed'
    }

    It 'mientras se vigila no se llena la línea ni se prueba nada: esos parones no son de la casa; y un consejo que ahora no se puede hacer dice por qué' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $state = New-GuiNetState 'Router' @{ Offers = @(@{ Id = 'red.wifiahorro'; Title = 'Ajuste'; Why = 'Porque sí.'; Trial = $true; Skip = 'Ahora vas por cable.' }) }
            $run = New-GuiNetRun 'Router' 129 64 0 -Over @{ OfferOwn = $true; Advice = @(@{ Id = 'wifi-ahorro'; Cost = 0; Title = 'Un consejo'; Why = ''; How = ''; Fix = 'red.wifiahorro'; Url = '' }) }
            Complete-JuicerGuiNetRun @{ Run = $run; State = $state }
            $o = @{ Card = @(Get-GuiRead $c.NetAdvicePanel); Off = [bool]@(Get-GuiRead $c.NetAdvicePanel -Buttons)[0].IsEnabled }
            $script:Gui.Net.Watching = $true
            $before = $script:Gui.Silent.Count
            foreach ($button in 'BtnNetMeasure', 'BtnNetOwn', 'BtnNetOwnHere') { Invoke-GuiButton $button }
            Invoke-JuicerGuiNetTrial 'red.cableprimero'
            $o.Asked = @($script:Gui.Asked.Count, $script:Gui.Questions.Count, ($script:Gui.Silent.Count - $before))
            $o.Said = [string]$script:Gui.Silent[-1]
            # In calm it only asks the same as the watch: that is not in its way.
            Invoke-GuiButton 'BtnNetQuiet'
            $o.Calm = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Load)"
            $script:Gui.Net.Watching = $false
            Invoke-GuiButton 'BtnNetMeasure'
            $o.After = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Load)"
            $script:Gui.Window.Close()
            $o
        }
        $r.Card | Should -Be @('1', 'Un consejo', 'Probar', 'Ahora vas por cable.', 'Gratis')
        $r.Off | Should -BeFalse
        $r.Asked | Should -Be @(0, 0, 4)
        $r.Said | Should -BeLike '*Estás vigilando tu conexión*Pulsa antes «Parar»*'
        $r.Calm | Should -Be 'HomeNet False'
        $r.After | Should -Be 'HomeNet True'
    }

    It 'antes y ahora: con la última o con la primera, y se puede quitar lo que no ha servido' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $row = { param([string]$Name, [string]$Before, [string]$Result) @{ Id = $Name; Name = $Name; Before = $Before; Now = '40 ms'; Result = $Result; Text = 'x' } }
            $compare = @{
                Confirmed = $false; Text = 'Va mejor. Mide otra vez para confirmarlo.'
                Previous = @{ Label = '2 de mayo a las 10:00, por cable'; Result = 'Mejor'; Text = 'Va mejor.'; Rows = @((& $row 'Con una descarga' '145 ms' 'Mejor')) }
                First = @{ Label = '1 de mayo a las 9:00, por wifi'; Result = 'Mixto'; Text = 'Unas cosas van mejor y otras peor.'; Rows = @((& $row 'Con una descarga' '200 ms' 'Mejor'), (& $row 'Con una subida' '20 ms' 'Peor')) }
                Undo = @{ Id = 'red.wifiahorro'; Title = 'Ahorro del wifi'; Text = 'Este ajuste no ha servido aquí.' }
            }
            Complete-JuicerGuiNetRun @{ Run = (New-GuiNetRun 'Router' 24 5 1 -Over @{ Compare = $compare }); State = (New-GuiNetState 'Router') }
            $o = @{ Last = @(Get-GuiRead $c.NetCompareCard) }
            $c.NetCompareFirst.IsChecked = $true
            $o.First = @(Get-GuiRead $c.NetCompareCard)
            foreach ($size in @(@(1220, 800), @(960, 620))) {
                $c.Tabs.SelectedItem = $c.TabRed
                Set-GuiSize $size[0] $size[1]
                $o["Cut$($size[0])"] = @(Get-GuiCut $c.NetPage (Get-GuiBox $c.NetPage).Right)
            }
            function script:Read-JuicerJournalSafe { , @(@{ Id = 'red.wifiahorro'; Title = 'Ahorro del wifi'; Category = 'Red'; Reboot = 'No'; AppliedAt = '2026-01-01T10:00:00'; Actions = @() }) }
            $undo = @(Get-GuiRead $c.NetCompareUndo -Buttons)
            Push-GuiButton $undo[0]
            $o.Undo = "$($script:Gui.Questions[-1].Yes) $($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Undo -join ',')"
            # Undone, from here or from anywhere else: it is not offered any more, and the page is read again.
            Update-JuicerGuiNetChange @(@{ Id = 'juegos.modo'; Outcome = 'Deshecho' })
            $o.Other = $script:Gui.Asked.Count
            Update-JuicerGuiNetChange @(@{ Id = 'red.wifiahorro'; Outcome = 'Deshecho' })
            $o.Undone = @(@(Get-GuiRead $c.NetCompareUndo).Count, "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Quiet)", $script:Gui.Asked.Count)
            # With only one before, there is nothing to choose.
            $compare.First = $null
            Complete-JuicerGuiNetRun @{ Run = (New-GuiNetRun 'Router' 24 5 1 -Over @{ Compare = $compare }); State = (New-GuiNetState 'Router') }
            $o.Only = @([string]$c.NetCompareWhich.Visibility, [bool]$c.NetComparePrevious.IsChecked, [string]$c.NetCompareLabel.Text)
            $script:Gui.Window.Close()
            $o
        }
        $r.Last[0..3] | Should -Be @('Antes y ahora', 'Va mejor. Mide otra vez para confirmarlo.', 'Este ajuste no ha servido aquí.', 'Deshacer')
        $r.Last | Should -Contain 'Con la del 2 de mayo a las 10:00, por cable'
        $r.Last | Should -Contain '145 ms'
        $r.Last | Should -Not -Contain '200 ms'
        $r.First | Should -Contain 'Con la del 1 de mayo a las 9:00, por wifi: Unas cosas van mejor y otras peor.'
        $r.First[-4..-1] | Should -Be @('Con una subida', '20 ms', '40 ms', 'Peor')
        $r.Cut1220 | Should -BeNullOrEmpty
        $r.Cut960 | Should -BeNullOrEmpty
        $r.Undo | Should -Be 'Deshacer Run red.wifiahorro'
        $r.Other | Should -Be 1
        $r.Undone | Should -Be @(0, 'NetState True', 2)
        $r.Only | Should -Be @('Collapsed', $true, 'Con la del 2 de mayo a las 10:00, por cable')
    }

    It 'vigilar: dice antes con quién contacta, enseña cuánto lleva y, al acabar solo o con «Parar», lo que ha visto' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $script:Gui.Pulse = @{ Running = $true; Started = [datetime]'2026-05-01T21:05:00'; Seconds = 754; Minutes = 12; Why = '' }
            function script:Get-JuicerNetWatch {
                param([switch]$Quick)
                $script:Gui.Quick = [bool]$Quick
                $script:Gui.Pulse
            }
            $o = @{ Idle = @(Get-GuiRead $c.NetWatchCard) }
            $script:Gui.Answer = $false
            Invoke-GuiButton 'BtnNetWatch'
            $o.No = $script:Gui.Asked.Count
            $script:Gui.Answer = $true
            Invoke-GuiButton 'BtnNetWatch'
            $o.Ask = $script:Gui.Questions[-1].Text
            $o.Start = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Quiet)"
            $begun = $script:Gui.Asked[-1].Done
            & $begun @{ Watch = @{ Running = $false; Why = 'Ahora mismo Windows no tiene por dónde salir a internet.' } }
            $o.Not = @([string]$script:Gui.Silent[-1], [string]$script:Gui.Net.Watching)
            & $begun @{ Watch = @{ Running = $true; Why = '' } }
            $o.Going = @(Get-GuiRead $c.NetWatchCard)
            $o.Ticking = @([bool]$script:Gui.NetTimer.IsEnabled, $script:Gui.Quick)
            $o.Close = (Get-JuicerGuiCloseState).Kind
            # It gets to its three hours: it stops asking, and does its accounts, once.
            $script:Gui.Pulse.Running = $false
            Update-JuicerGuiNetClock
            $o.End = @([string]$script:Gui.Asked[-1].Work, [bool]$script:Gui.NetTimer.IsEnabled, [string]$c.NetWatchClock.Text, $script:Gui.Asked.Count)
            $done = $script:Gui.Asked[-1].Done
            & $done @{
                Watch = @{ Running = $false; Seconds = 754; Minutes = 12; Summary = 'En 12 minutos, 2 parones.'; Moments = @(@{ Text = 'A las 21:10, en casa' }, @{ Text = 'A las 21:12, fuera' }); Saved = $false; Compare = $null; Text = 'lo de copiar' }
                State = (New-GuiNetState 'Router')
            }
            $o.Seen = @(Get-GuiRead $c.NetWatchCard)
            $o.Watching = [bool]$script:Gui.Net.Watching
            $o.CloseAfter = (Get-JuicerGuiCloseState).Kind
            # The tweak that was to help and does not: with the button that takes it off.
            $script:Gui.Net.Watch.Compare = @{ Helps = $false; Text = 'No buscar redes no ha servido.'; Undo = 'red.wifiescaneo' }
            $script:Gui.Net.Watch.Saved = $true
            Show-JuicerGuiNetWatch
            $o.Undo = @(Get-GuiRead $c.NetWatchBody)
            # «Parar», and the figures cannot be got: if it is still going, it can be tried again.
            $script:Gui.Pulse.Running = $true
            & $begun @{ Watch = @{ Running = $true; Why = '' } }
            Invoke-GuiButton 'BtnNetWatchStop'
            $o.Stop = [string]$script:Gui.Asked[-1].Work
            $failed = $script:Gui.Asked[-1].Failed
            & $failed
            $o.Failed = @([bool]$script:Gui.Net.Watching, [bool]$script:Gui.NetTimer.IsEnabled, [string]$c.BtnNetWatchStop.Visibility)
            $script:Gui.NetTimer.Stop()
            $script:Gui.Net.Watching = $false
            $script:Gui.Window.Close()
            $o
        }
        $r.Idle | Should -Contain 'Vigilar mientras juego'
        $r.Idle[1] | Should -BeLike '*Mira dos veces por segundo: un tirón muy corto puede no verse. Para solo a las 3 horas o al cerrar Win Juicer.'
        $r.Idle | Should -Not -Contain 'Parar'
        $r.No | Should -Be 0
        $r.Ask | Should -BeLike '*tu router y a 1.1.1.1, un servidor público de Cloudflare*al menos 10 minutos*'
        $r.Start | Should -Be 'NetWatchStart True'
        $r.Not[0] | Should -BeLike '*No se ha empezado a vigilar*no tiene por dónde salir*'
        $r.Not[1] | Should -Be 'False'
        $r.Going[1] | Should -Be 'Vigilando desde las 21:05  ·  0:12:34'
        $r.Going | Should -Contain 'Parar'
        $r.Going[-1] | Should -Be 'Parar' -Because 'mientras vigila no se puede empezar otra'
        $r.Ticking | Should -Be @($true, $true)
        $r.Close | Should -Be 'Vigilar'
        $r.End | Should -Be @('NetWatchStop', $false, 'Parando y sacando las cuentas…', 2)
        $r.Seen[1..3] | Should -Be @('En 12 minutos, 2 parones.', 'A las 21:10, en casa', 'A las 21:12, fuera')
        $r.Seen[4] | Should -BeLike 'Mira dos veces por segundo*No se ha guardado para comparar otro día.'
        $r.Seen | Should -Contain 'Copiar'
        $r.Seen | Should -Contain 'Vigilar mientras juego'
        $r.Watching | Should -BeFalse
        $r.CloseAfter | Should -Be ''
        $r.Undo[-2..-1] | Should -Be @('No buscar redes no ha servido.', 'Deshacer')
        $r.Stop | Should -Be 'NetWatchStop'
        $r.Failed | Should -Be @($true, $true, 'Visible')
    }

    It 'al acabar de vigilar dice qué hacer, por orden, con sus botones y sin repetirlos' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Get-JuicerNetWatch { @{ Running = $true; Started = [datetime]'2026-05-01T21:05:00'; Seconds = 754; Minutes = 12; Why = '' } }
            $c.Tabs.SelectedItem = $c.TabRed
            $offers = @(@{ Id = 'red.wifiescaneo'; Title = 'No buscar redes'; Why = 'x'; Skip = '' }, @{ Id = 'red.wifiahorro'; Title = 'Wifi sin ahorro'; Why = 'y'; Skip = '' })
            # What was said and could not be kept goes with the stop, for the advice to be about this house.
            Complete-JuicerGuiNet @{ Setup = 'Plc'; Set = @{ Saved = $false; Why = 'x' }; State = (New-GuiNetState '' @{ CanSave = $false; Key = '' }) }
            $script:Gui.Net.Watching = $true
            Stop-JuicerGuiNetWatch
            $o = @{ Setup = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Setup)" }
            # «Parar» twice does it once.
            $script:Gui.Task = @{ Work = 'NetWatchStop' }
            $before = $script:Gui.Asked.Count
            Stop-JuicerGuiNetWatch
            $o.Twice = $script:Gui.Asked.Count - $before
            $script:Gui.Task = $null
            $script:Gui.Net.Session = $null
            $done = $script:Gui.Asked[-1].Done
            $advice = @(
                @{ Id = 'wifi-parones'; Cost = 0; Title = 'No busques redes mientras juegas'; Why = 'Los parones van a compás.'; How = 'Se quita cuando quieras.'; Fix = 'red.wifiescaneo'; Url = '' }
                @{ Id = 'sitio'; Cost = 0; Title = 'Acerca el router'; Why = 'Las paredes cuentan.'; How = 'Vigila otra vez.'; Fix = ''; Url = '' }
                @{ Id = 'cable'; Cost = 1; Title = 'Un cable'; Why = 'Es lo más estable.'; How = 'Unos euros.'; Fix = ''; Url = '' }
                @{ Id = 'cuarto'; Cost = 2; Title = 'El cuarto consejo'; Why = 'z'; How = 'z'; Fix = ''; Url = '' }
            )
            $watch = @{ Running = $false; Seconds = 754; Minutes = 12; Summary = 'En 12 minutos, 3 parones.'; Moments = @(@{ Text = 'A las 21:10, en casa' }); Seen = @{ HomePauses = 3; OutPauses = 0 }; Saved = $true; Compare = $null; Text = 'copia'; Setup = ''; Advice = $advice }
            & $done @{ Watch = $watch; State = (New-GuiNetState '' @{ Offers = $offers }) }
            $o.Open = @(Get-GuiRead $c.NetWatchBody)
            $o.Offers = @(Get-GuiRead $c.NetOffers)
            $o.Cut = @()
            foreach ($wide in 1220, 960) {
                Set-GuiSize $wide 620
                $o.Cut += @(Get-GuiCut $c.NetPage (Get-GuiBox $c.NetPage).Right)
            }
            $buttons = @(Get-GuiRead $c.NetWatchBody -Buttons)
            Push-GuiButton $buttons[0]
            $o.Pressed = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Id)"
            # Answered: there is nothing left to ask for.
            Complete-JuicerGuiNet @{ State = (New-GuiNetState 'Repetidor' @{ Offers = $offers }) }
            Show-JuicerGuiNetWatch
            $o.Answered = @(Get-GuiRead $c.NetWatchBody)
            # Nothing seen in the house: no advice and no heading.
            $script:Gui.Net.Watch.Advice = @()
            Show-JuicerGuiNetWatch
            $o.Fine = @(Get-GuiRead $c.NetWatchBody)
            # A new watch: the advice goes, and its tweak is back in its place.
            Complete-JuicerGuiNetWatch @{ Watch = @{ Running = $true; Why = '' } }
            $o.Again = @(Get-GuiRead $c.NetOffers)
            $script:Gui.NetTimer.Stop()
            $script:Gui.Net.Watching = $false
            $script:Gui.Window.Close()
            $o
        }
        $r.Setup | Should -Be 'NetWatchStop Plc'
        $r.Twice | Should -Be 0
        $r.Open | Should -Contain 'Qué hacer, por orden'
        $r.Open.IndexOf('Qué hacer, por orden') | Should -BeGreaterThan $r.Open.IndexOf('A las 21:10, en casa')
        $r.Open.IndexOf('Acerca el router') | Should -BeGreaterThan $r.Open.IndexOf('No busques redes mientras juegas')
        $r.Open | Should -Contain 'Un cable'
        $r.Open | Should -Not -Contain 'El cuarto consejo'
        $r.Open[-1] | Should -Be 'Dime arriba a qué aparato te conectas y el consejo será el de tu casa.'
        $r.Offers | Should -Contain 'Wifi sin ahorro'
        $r.Offers | Should -Not -Contain 'No buscar redes' -Because 'ya está entre los consejos'
        $r.Cut | Should -BeNullOrEmpty
        $r.Pressed | Should -Be 'NetTrial red.wifiescaneo'
        $r.Answered | Should -Contain 'Un cable'
        $r.Answered | Should -Not -Contain 'Dime arriba a qué aparato te conectas y el consejo será el de tu casa.'
        $r.Fine | Should -Not -Contain 'Qué hacer, por orden'
        $r.Again | Should -Contain 'No buscar redes'
    }

    It 'arriba hay un atajo a vigilar, que sólo baja hasta su apartado' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Get-JuicerNetWatch { @{ Running = $true; Started = [datetime]'2026-05-01T21:05:00'; Seconds = 754; Minutes = 12; Why = '' } }
            $c.Tabs.SelectedItem = $c.TabRed
            Complete-JuicerGuiNet @{ State = (New-GuiNetState 'Router') }
            # Nothing in between: the button itself is right under it.
            $alone = [string]$c.NetGoWatch.Visibility
            $script:Gui.Net.At = Get-Date
            $script:Gui.Net.Run = New-GuiNetRun 'Router' 5 5 1
            Show-JuicerGuiNet
            Set-GuiSize 960 620
            $o = @{ Alone = $alone; Above = (Get-GuiBox $c.NetGoWatch).Bottom; Edge = (Get-GuiBox $c.NetScroll).Bottom }
            $script:Gui.Went = 0
            $c.NetWatchCard.Add_RequestBringIntoView({ $script:Gui.Went++ })
            Push-GuiButton $c.NetGoWatch
            $o.Went = $script:Gui.Went
            $o.Asked = "$($script:Gui.Asked.Count) $($script:Gui.Questions.Count)"
            $o.Text = @([string]$c.NetGoWatch.Content)
            $script:Gui.Net.Watching = $true
            Show-JuicerGuiNetWatch
            $o.Text += [string]$c.NetGoWatch.Content
            $script:Gui.Net.Watching = $false
            $script:Gui.Window.Close()
            $o
        }
        $r.Alone | Should -Be 'Collapsed'
        $r.Above | Should -BeLessThan $r.Edge
        $r.Went | Should -Be 1
        $r.Asked | Should -Be '0 0'
        $r.Text | Should -Be @('Vigilar mientras juego', 'Vigilando: ver')
    }

    It 'el ping a otras ciudades: el aviso delante, las que no contestan también, y cabe' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            $c.Tabs.SelectedItem = $c.TabRed
            Invoke-GuiButton 'BtnNetCities'
            $o = @{ Ask = $script:Gui.Questions[-1].Text; Work = $script:Gui.Asked[-1].Work }
            $done = $script:Gui.Asked[-1].Done
            & $done @{ Cities = @{ Cancelled = $true } }
            $o.Cancelled = [string]$c.NetCitiesCard.Visibility
            & $done @{ Cities = @{
                    Rows = @(@{ Id = 'a'; City = 'Madrid'; Ms = 12.0; Text = 'Madrid · 12 ms' }, @{ Id = 'b'; City = 'Virginia'; Ms = 95.0; Text = 'Virginia · 95 ms' }, @{ Id = 'c'; City = 'Sídney'; Ms = $null; Text = 'Sídney · sin medir' })
                    Nearest = 12.0; Warning = 'Tu conexión sale por una VPN.'; Note = 'Son centros de datos.'; Game = ''; Cancelled = $false
                } }
            $o.Read = @(Get-GuiRead $c.NetCitiesCard)
            Set-GuiSize 960 620
            $o.Cut = @(Get-GuiCut $c.NetPage (Get-GuiBox $c.NetPage).Right)
            # The nearest one goes to the next measurement, which can then tell distance from trouble.
            Invoke-GuiButton 'BtnNetQuiet'
            $o.Ms = $script:Gui.Asked[-1].Arguments.CityMs
            $script:Gui.Window.Close()
            $o
        }
        $r.Ask | Should -BeLike '¿Medir el ping a otras ciudades?*centros de datos de Amazon*'
        $r.Work | Should -Be 'NetCities'
        $r.Cancelled | Should -Be 'Collapsed'
        $r.Read | Should -Be @('Ping a otras ciudades', 'Tu conexión sale por una VPN.', 'Madrid · 12 ms', 'Virginia · 95 ms', 'Sídney · sin medir', 'Son centros de datos.')
        $r.Cut | Should -BeNullOrEmpty
        $r.Ms | Should -Be 12
    }

    It 'las doce pestañas del modo avanzado van en una sola fila en la ventana más estrecha' {
        $r = Invoke-InWindow {
            Set-JuicerGuiAdvanced $true
            # What a window 960 wide leaves for its content once its borders are taken off.
            Set-GuiSize 944 581
            $o = @($c.Tabs.Items | ForEach-Object { Get-GuiBox $_ })
            $script:Gui.Window.Close()
            @{ Tops = @($o | ForEach-Object { [int]$_.Top } | Select-Object -Unique); Right = ($o | ForEach-Object { $_.Right } | Measure-Object -Maximum).Maximum; Count = $o.Count }
        }
        $r.Count | Should -Be 12
        $r.Tops.Count | Should -Be 1
        $r.Right | Should -BeLessOrEqual 932
    }
}

Describe 'Ventana: medir un juego, con la ventana de verdad' -Skip:(-not $OnWindows) {
    BeforeAll {
        # Goes before what each test does: a page of a game, without reading this PC.
        $script:GamePageTools = {
            function New-GuiGame {
                param([string]$Name)
                @{ Id = "custom:$Name"; Name = $Name; Launcher = 'custom'; Dir = 'C:\x'; Exe = "C:\x\$Name.exe"; ExeName = "$Name.exe"; Fps = 171 }
            }
            function Show-GuiGame {
                param([hashtable]$Game, [hashtable]$Over = @{})
                $page = @{ Game = $Game; Engine = 'nvidia'; Priority = 'Fluidez'; Manual = 0; Auto = @{ Fps = 171; Why = 'x'; Calibrated = $false }; TwoGpus = $false; Tips = @(); IntroSeen = $true }
                foreach ($k in $Over.Keys) { $page[$k] = $Over[$k] }
                $c.Tabs.SelectedItem = $c.TabJuegos
                $c.GalleryPage.Visibility = 'Collapsed'
                $c.GamePage.Visibility = 'Visible'
                $script:Gui.Game = $Game
                Show-JuicerGuiGamePage $page
            }
        }
        # Something else running: what going to the tab asks for only waits.
        $script:Waiting = { $script:Gui.GamesLoaded = $true; $script:Gui.Task = @{ Work = 'Audit'; Arguments = @{}; Handle = @{ IsCompleted = $false }; Plain = $true; Key = 'tarea|Audit' } }
        function Invoke-InGamePage {
            param([scriptblock]$Body)
            Invoke-InWindow ([scriptblock]::Create("$GamePageTools`n$Waiting`n$Body"))
        }
    }

    It 'cómo empezar se recuerda, es lo mismo en los dos sitios, y con un juego que no deja pasar la tecla es la cuenta atrás' {
        $r = Invoke-InGamePage {
            $look = { "$(Test-JuicerGuiStartKey 'GameStart') $(Test-JuicerGuiStartKey 'FrameStart') $($c.GameStartNote.Visibility) $((Read-JuicerUiPrefs).MeasureStart)" }
            $c.GameStart.SelectedIndex = 1
            $c.GameStart.SelectedIndex = 0
            $o = @{ Names = @($c.GameStart, $c.FrameStart | ForEach-Object { [string]$_.Items[0].Content }); Key = $script:HotKeyName; Seen = @(& $look) }
            Show-GuiGame (New-GuiGame 'uno')
            $o.Seen += & $look
            # Only for this game, and it is not what is remembered.
            Show-GuiGame (New-GuiGame 'sordo') @{ NoKey = $true }
            $o.Seen += & $look
            # They choose the key all the same: drawing the page again does not take it away.
            $c.GameStart.SelectedIndex = 0
            Show-GuiGame (New-GuiGame 'sordo') @{ NoKey = $true }
            $o.Seen += & $look
            Show-GuiGame (New-GuiGame 'uno')
            $c.GameStart.SelectedIndex = 1
            $o.Seen += & $look
            $c.FrameStart.SelectedIndex = 0
            $o.Seen += & $look
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        foreach ($name in $r.Names) { $name | Should -Be "Al pulsar $($r.Key)" -Because 'es la tecla que escucha el motor' }
        $r.Seen | Should -Be @('True True Collapsed Tecla', 'True True Collapsed Tecla', 'False True Visible Tecla', 'True True Visible Tecla', 'False False Collapsed Cuenta', 'True True Collapsed Tecla')
    }

    It 'al medir va la forma elegida, con sus pasos, y «Verificar» sale cuando hay algo por verificar, también otro día' {
        $r = Invoke-InGamePage {
            Trace-GuiTask
            $c.GameStart.SelectedIndex = 0
            Show-GuiGame (New-GuiGame 'uno') @{ MeasureWarn = 'Hay otro medidor abierto.'; ShaderWarn = 'Ha cambiado el driver.'; Bench = 'Usa su prueba.' }
            $o = @{ Asked = @(); Without = [string]$c.BtnGameVerify.Visibility; Notice = [string]$c.GameNoticeText.Text }
            $before = $script:Gui.Asked.Count
            Invoke-GuiButton 'BtnGameVerify'
            $o.Nothing = $script:Gui.Asked.Count - $before
            foreach ($way in 0, 1) {
                $c.GameStart.SelectedIndex = $way
                foreach ($button in 'BtnGameMeasure', 'BtnGameCalibrate', 'BtnFrameMeasure') {
                    Invoke-GuiButton $button
                    $o.Asked += "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.WaitKey)"
                }
            }
            $o.Text = [string]$script:Gui.Questions[0].Text
            $game = New-GuiGame 'uno'
            $game.CalVerify = 'Sin verificar'
            Show-GuiGame $game @{ Verify = @{ Exe = 'uno.exe'; Old = 171; New = 160 }; CalAge = @{ Sentence = 'Calibrado ayer.' } }
            $o.With = [string]$c.BtnGameVerify.Visibility
            $o.Age = [string]$c.GameCalibAge.Text
            Invoke-GuiButton 'BtnGameVerify'
            $o.Verify = $script:Gui.Asked[-1]
            $o.VerifyText = [string]$script:Gui.Questions[-1].Text
            $c.GameStart.SelectedIndex = 0
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Without | Should -Be 'Collapsed'
        $r.Nothing | Should -Be 0
        $r.Asked | Should -Be @('GameMeasure True', 'GameCalibrate True', 'Frames True', 'GameMeasure False', 'GameCalibrate False', 'Frames False')
        $r.Text | Should -BeLike '*Usa su prueba.*Hay otro medidor abierto.*Ha cambiado el driver.*'
        $r.Notice | Should -Not -BeLike '*driver*' -Because 'eso sólo importa al ir a medir'
        $r.With | Should -Be 'Visible'
        $r.Age | Should -Be 'Calibrado ayer. Sin verificar.'
        "$($r.Verify.Work) $($r.Verify.Arguments.Proposal.New) $($r.Verify.Arguments.WaitKey)" | Should -Be 'GameVerify 160 False'
        $r.VerifyText | Should -BeLike 'Para verificar uno a 160 FPS:*'
    }

    It 'lo que dicen tus medidas con y sin el frame pacer va delante, una vez; con la latencia del clic y los datos para guardar' {
        $r = Invoke-InGamePage {
            function script:Get-JuicerGuiSavePath {
                param($Filter, $Name)
                $script:Gui.SaveAs = "$Filter|$Name"
                $script:Gui.SaveTo
            }
            [void][IO.Directory]::CreateDirectory((Get-JuicerHome))
            $raw = Join-Path (Get-JuicerHome) 'prueba-medida.csv'
            [IO.File]::WriteAllText($raw, "Application,ms`nuno.exe,5")
            $last = @{ Date = '2026-01-01T10:00:00'; AvgFps = 170; Low1 = 150; Steady = 95; JitterMs = 0.2; ClickLatency = 31.5; Clicks = 18; Latency = 12; LimiterWait = $true }
            $proof = @{ Kind = 'Mejor'; Severity = 'Ok'; Title = 'En tus medidas va mejor'; Detail = 'Con sus cifras.' }
            Show-GuiGame (New-GuiGame 'uno') @{ Last = $last; Proof = $proof; Raw = @{ Path = $raw; Application = 'uno.exe' } }
            $o = @{ Read = @(Get-GuiRead $c.GameMeasurePanel); Cut = @() }
            foreach ($size in @(1220, 800), @(960, 620)) {
                Set-GuiSize $size[0] $size[1]
                $o.Cut += @(Get-GuiCut $c.GamePage (Get-GuiBox $c.GamePage).Right)
            }
            # Pressed and thought better of: nothing is written.
            $save = @(Get-GuiRead $c.GameMeasurePanel -Buttons)[0]
            $script:Gui.SaveTo = ''
            Push-GuiButton $save
            $script:Gui.SaveTo = Join-Path (Get-JuicerHome) 'copia.csv'
            $o.Early = Test-Path -LiteralPath $script:Gui.SaveTo
            Push-GuiButton $save
            $o.Saved = [IO.File]::ReadAllText($script:Gui.SaveTo)
            $o.SaveAs = $script:Gui.SaveAs
            $o.Status = [string]$c.Status.Text
            [IO.File]::Delete($raw)
            Push-GuiButton $save
            $o.Gone = [string]$script:Gui.Silent[-1]
            # What a measurement has just found, with that verdict among it: once.
            Add-JuicerGuiGameFindings $script:Gui.Page @((New-JuicerFinding 'Medida' 'Info' 'Uno iba a 170 FPS' ''), (New-JuicerFinding 'Medida' 'Ok' $proof.Title $proof.Detail))
            $o.After = @(Get-GuiRead $c.GameMeasurePanel | Where-Object { $_ -eq $proof.Title }).Count
            # Without a click, only what is not counting the limiter's own wait.
            $last.ClickLatency = $null
            Show-GuiGame (New-GuiGame 'uno') @{ Last = $last }
            $o.Waits = @(Get-GuiRead $c.GameMeasurePanel) -join ' '
            $last.LimiterWait = $false
            Show-GuiGame (New-GuiGame 'uno') @{ Last = $last }
            $o.Free = @(Get-GuiRead $c.GameMeasurePanel) -join ' '
            $script:Gui.Queue.Clear()
            $script:Gui.Task = $null
            $script:Gui.Window.Close()
            $o
        }
        $r.Read[1] | Should -Be 'En tus medidas va mejor'
        $r.Read[2] | Should -Be 'Con sus cifras.'
        $r.Read -join ' ' | Should -BeLike '*Tu última medida*Del clic a la pantalla: 31?5 ms*no cuenta el ratón*Guardar los datos de esta medida…'
        $r.Read -join ' ' | Should -Not -BeLike '*Latencia hasta pantalla*'
        $r.Cut | Should -BeNullOrEmpty
        $r.Early | Should -BeFalse
        $r.Saved | Should -Be "Application,ms`nuno.exe,5"
        $r.SaveAs | Should -BeLike '*(*.csv)*|medida-uno.csv'
        $r.Status | Should -BeLike 'Datos de la medida guardados en *copia.csv.'
        $r.Gone | Should -BeLike '*ya no están*'
        $r.After | Should -Be 1
        $r.Waits | Should -Not -BeLike '*atencia*'
        $r.Waits | Should -Not -BeLike '*Guardar los datos*'
        $r.Free | Should -BeLike '*Latencia hasta pantalla: 12?0 ms*'
    }
}

Describe 'Ventana: la protección, con la ventana de verdad' -Skip:(-not $OnWindows) {
    It 'la tarjeta: la ayuda con la protección puesta y sin ella, los días sin más, y lo que se ofrece cabe' {
        $r = Invoke-InWindow {
            $c.Tabs.SelectedItem = $c.TabHome
            $info = {
                param([string[]]$Narrow)
                @{ Active = $true; Since = '2026-01-10T10:00:00'; Days = 57; Level = 1; LevelTitle = 'Equilibrada'; ProviderTitle = 'CleanBrowsing, filtro de adultos'; Phone = ''; Firewall = ''; Blocked = @{ Presets = @(); Sites = @('ejemplo.com'); WithLevel = @(); Count = 2 }; Narrow = $Narrow }
            }
            Show-JuicerGuiShield $null
            Set-GuiSize 1220 800
            $o = @{ Off = @($c.BtnShieldHelp.ActualHeight -gt 0; $c.BtnShieldMore.ActualHeight -gt 0; $c.ShieldAccount.ActualHeight -gt 0); Cut = @() }
            Show-JuicerGuiShieldAccount @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador.' }
            Show-JuicerGuiShield (& $info @('ejemplo.com'))
            foreach ($size in @(1220, 800), @(960, 620)) {
                Set-GuiSize $size[0] $size[1]
                $o.Cut += @(Get-GuiCut $c.ShieldCard (Get-GuiBox $c.ShieldCard).Right)
            }
            $o.On = @($c.BtnShieldHelp.ActualHeight -gt 0; $c.BtnShieldMore.ActualHeight -gt 0; $c.ShieldAccount.ActualHeight -gt 0; $c.BtnShieldWhole.ActualHeight -gt 0)
            $o.Note = [string]$c.ShieldNote.Text
            $o.Account = [string]$c.ShieldAccount.Text
            Show-JuicerGuiShield (& $info @())
            Show-JuicerGuiShieldAccount @{ IsAdmin = $false; OtherAdmins = 1; Note = '' }
            $o.Less = @([string]$c.BtnShieldWhole.Visibility, [string]$c.ShieldAccount.Visibility)
            # With something running, help is still there.
            Set-JuicerGuiBusy $true 'Aplicando…'
            $o.Busy = @([bool]$c.BtnShieldHelp.IsEnabled, [bool]$c.BtnShieldMore.IsEnabled)
            $script:Gui.Window.Close()
            $o
        }
        $r.Off | Should -Be @($true, $false, $false)
        $r.On | Should -Be @($true, $true, $true, $true)
        $r.Cut | Should -BeNullOrEmpty
        $r.Note | Should -BeLike 'Activa desde el 10 de enero de 2026: lleva 57 días puesta. Va con CleanBrowsing*Es para siempre: no se puede desactivar ni bajar de nivel.'
        $r.Note | Should -Not -Match 'récord|racha|enhorabuena|¡'
        $r.Account | Should -Be 'Tu cuenta es de administrador. En «Necesito ayuda ahora» tienes cómo hacer que alguien de confianza guarde la contraseña.'
        $r.Less | Should -Be @('Collapsed', 'Collapsed')
        $r.Busy | Should -Be @($true, $false)
    }

    It 'la que había y ya no está: se dice en su tarjeta y arriba en Empezar, sin preguntar nada, y se quita sola al volver a estar' {
        $r = Invoke-InWindow {
            Trace-GuiTask
            function script:Show-JuicerGuiPowerAndDns { return }
            $c.Tabs.SelectedItem = $c.TabHome
            $tips = { @([string]$c.BtnRestorePoint.ToolTip, [string]$c.ChkRestorePoint.ToolTip) }
            $before = @(& $tips)
            # Whether the balanced one can be turned on, and what its button says when it cannot.
            $soft = { @((-not $script:Gui.Off.ContainsKey('BtnShieldOnSoft')), [string]$c.BtnShieldOnSoft.ToolTip) }
            $see = { @([string]$c.HomeShieldLost.Visibility, [string]$c.ShieldLostPanel.Visibility, [string]$c.ShieldOffPanel.Visibility, ($c.BtnShieldOn.Style -eq $script:Gui.Window.FindResource('Accent'))) }
            Show-JuicerGuiShield @{ Active = $false }
            $o = @{ Never = @(& $see); Cut = @(); SoftNever = @(& $soft) }
            $script:Gui.ShieldLost = @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @('uno.com'); Whole = @() }
            Show-JuicerGuiShield @{ Active = $false }
            $o.Lost = @(& $see)
            $o.SoftLost = @(& $soft)
            $o.SoftOff = [bool]$c.BtnShieldOnSoft.IsEnabled
            $o.HardOff = $script:Gui.Off.ContainsKey('BtnShieldOn')
            $o.Text = [string]$c.ShieldLostText.Text
            $o.Quiet = "$($script:Gui.Asked.Count) $($script:Gui.Questions.Count)"
            foreach ($size in @(1220, 800), @(960, 620)) {
                Set-GuiSize $size[0] $size[1]
                $o.Cut += @(Get-GuiCut $c.ShieldCard (Get-GuiBox $c.ShieldCard).Right) + @(Get-GuiCut $c.HomeShieldLost (Get-GuiBox $c.HomeShieldLost).Right)
            }
            $script:Gui.Went = 0
            $c.ShieldCard.Add_RequestBringIntoView({ $script:Gui.Went++ })
            Invoke-GuiButton 'BtnHomeShieldLost'
            $o.Went = "$($script:Gui.Went) $($script:Gui.Asked.Count)"
            Invoke-GuiButton 'BtnShieldBack'
            $o.Back = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Level) $($script:Gui.Asked[-1].Arguments.Restore)"
            Complete-GuiTask 0 @{ Preflight = @{ Stop = $false; Items = @() }; Level = 2; Up = $false; Restore = $true }
            $o.Ask = $script:Gui.Questions[-1]
            $o.Then = "$($script:Gui.Asked[-1].Work) $($script:Gui.Asked[-1].Arguments.Restore) $($script:Gui.Questions.Count)"
            $on = @{ Active = $true; Since = '2026-02-03T09:00:00'; Days = 9; Level = 2; LevelTitle = 'Estricta'; ProviderTitle = 'CleanBrowsing'; Phone = ''; Firewall = ''; Blocked = @{ Presets = @(); Sites = @(); WithLevel = @(); Count = 0 }; Narrow = @() }
            Complete-GuiTask 1 @{ Info = $on; Fixed = @(); Added = @() }
            $o.On = @(& $see)
            $o.Gone = $null -eq $script:Gui.ShieldLost
            # Beside where a restore point is asked for, nothing about the protection: it would read as a way out.
            $o.Tips = @(& $tips)
            $o.Before = $before
            # The one lost was the balanced one: either will do.
            $script:Gui.ShieldLost = @{ Level = 1; Since = '2026-02-03T09:00:00'; Blocked = @(); Whole = @() }
            Show-JuicerGuiShield @{ Active = $false }
            $o.SoftSame = @(& $soft)
            $script:Gui.Window.Close()
            $o
        }
        $r.Never | Should -Be @('Collapsed', 'Collapsed', 'Visible', $true)
        $r.Lost | Should -Be @('Visible', 'Visible', 'Visible', $false) -Because 'activarla de nuevas sigue ahí, sin ser el botón que destaca'
        $r.Text | Should -BeLike 'Tenías puesta la protección (estricta, desde el 3 de febrero de 2026) y ya no está.*'
        $r.Quiet | Should -Be '0 0'
        $r.Cut | Should -BeNullOrEmpty
        $r.Went | Should -Be '1 0'
        $r.Back | Should -Be 'ShieldPreflight 2 True'
        $r.SoftNever | Should -Be @($true, '')
        $r.SoftLost[0] | Should -BeFalse -Because 'perder la estricta no es una forma de bajar de nivel'
        $r.SoftLost[1] | Should -BeLike '*era la estricta*no se baja de nivel*Volver a ponerla como estaba*'
        $r.SoftOff | Should -BeFalse
        $r.HardOff | Should -BeFalse
        $r.SoftSame | Should -Be @($true, '')
        $r.Ask.Kind | Should -Be 'Warning'
        $r.Ask.Text | Should -BeLike '*¿Volver a ponerla como estaba, con las webs que tenías bloqueadas?'
        $r.Then | Should -Be 'Shield True 1'
        $r.On[0..2] | Should -Be @('Collapsed', 'Collapsed', 'Collapsed')
        $r.Gone | Should -BeTrue
        $r.Tips | Should -Be $r.Before
        "$($r.Tips)" | Should -Not -Match 'protección contra|volver a ponerla'
    }

    It 'el acceso directo de la ayuda: sólo con la protección puesta, dice cómo ha ido y no deja rastro' {
        $r = Invoke-InWindow {
            function script:Write-JuicerLog { $script:Gui.Logged = $true }
            function script:New-JuicerShieldHelpShortcut {
                $script:Gui.Made++
                if ($script:Gui.Made -eq 1) { throw 'sin permiso' }
                if ($script:Gui.Made -eq 2) { return @{ Ok = $false; Path = ''; Text = 'No se ha podido saber cuál es tu escritorio.' } }
                @{ Ok = $true; Path = [string]$env:SystemRoot; Text = 'Ya está en tu escritorio, con el nombre «Un momento».' }
            }
            $script:Gui.Made = 0
            $script:Gui.Logged = $false
            $name = 'Poner un acceso directo en el escritorio'
            $accounts = @{ IsAdmin = $true; OtherAdmins = 0; Note = '' }
            function script:Test-JuicerShield { $false }
            $dialog = New-JuicerGuiShieldHelp $accounts -MaxHeight 560
            $o = @{ Off = @(Get-GuiRead $dialog.C.PanelBody) -contains $name; Status = [string]$c.Status.Text }
            $dialog.Window.Close()
            function script:Test-JuicerShield { $true }
            $dialog = New-JuicerGuiShieldHelp $accounts -MaxHeight 560
            $button = @(Get-GuiRead $dialog.C.PanelBody -Buttons | Where-Object { [string]$_.Content -eq $name })[0]
            $o.Before = $script:Gui.Made
            $o.Said = @()
            foreach ($i in 1, 2, 3) {
                Push-GuiButton $button
                $o.Said += "$($button.Content): $($button.Tag.Text) $($button.Tag.Visibility)"
            }
            $root = $dialog.C.PanelRoot
            $root.Measure((New-Object System.Windows.Size 604, 5000))
            $root.Arrange((New-Object System.Windows.Rect 0, 0, 604, $root.DesiredSize.Height))
            $root.UpdateLayout()
            $o.Right = (Get-GuiBox $button $root).Right
            $dialog.Window.Close()
            # Opened again: it is already there, and it is not offered. Deleted: it is.
            $dialog = New-JuicerGuiShieldHelp $accounts -MaxHeight 560
            $read = @(Get-GuiRead $dialog.C.PanelBody)
            $o.There = @(($read -contains $name), (@($read | Where-Object { $_ -like '*ya está en tu escritorio*«Un momento»*' }).Count))
            $dialog.Window.Close()
            $script:Gui.ShieldShortcut = Join-Path $env:SystemRoot 'no-existe.lnk'
            $dialog = New-JuicerGuiShieldHelp $accounts -MaxHeight 560
            $o.Again = @(Get-GuiRead $dialog.C.PanelBody) -contains $name
            $dialog.Window.Close()
            $o.Trace = @([bool]$script:Gui.Logged, [bool]$script:Gui.Task, ([string]$c.Status.Text -eq $o.Status), $script:Gui.Silent.Count)
            $script:Gui.Window.Close()
            $o
        }
        $r.Off | Should -BeFalse
        $r.Before | Should -Be 0 -Because 'abrir la ayuda no crea nada'
        $r.Said | Should -Be @(
            'No se ha podido poner: No se ha podido crear el acceso directo. Visible'
            'No se ha podido poner: No se ha podido saber cuál es tu escritorio. Visible'
            'Puesto en el escritorio: Ya está en tu escritorio, con el nombre «Un momento». Visible'
        )
        $r.Right | Should -BeLessOrEqual 604
        $r.There | Should -Be @($false, 1)
        $r.Again | Should -BeTrue
        $r.Trace | Should -Be @($false, $false, $true, 0)
    }

    It '«Necesito ayuda ahora»: todo lo que dice el motor, con sus botones a la vista, y nada se abre solo ni queda en la ventana' {
        $r = Invoke-InWindow {
            $script:Gui.LinksSeen = New-Object System.Collections.ArrayList
            function script:Open-JuicerGuiHelpLink {
                param($Address)
                [void]$script:Gui.LinksSeen.Add([string]$Address)
            }
            $o = @{ Status = [string]$c.Status.Text }
            $dialog = New-JuicerGuiShieldHelp @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador.' } -MaxHeight 560
            $root = $dialog.C.PanelRoot
            $root.Measure((New-Object System.Windows.Size 604, 5000))
            $root.Arrange((New-Object System.Windows.Rect 0, 0, 604, $root.DesiredSize.Height))
            $root.UpdateLayout()
            $o.Height = $root.DesiredSize.Height
            $o.Scrolls = $dialog.C.PanelScroll.ScrollableHeight -gt 0
            $o.Bottom = (Get-GuiBox $dialog.C.PanelNo $root).Bottom
            $o.Body = (Get-GuiBox $dialog.C.PanelScroll $root).Bottom
            $o.Right = @($dialog.C.PanelBody.Children | ForEach-Object { (Get-GuiBox $_ $root).Right } | Measure-Object -Maximum).Maximum
            $o.Labels = @([string]$dialog.C.PanelNo.Content, [string]$dialog.C.PanelYes.Content)
            $o.Keys = @([bool]$dialog.C.PanelNo.IsDefault, [bool]$dialog.C.PanelNo.IsCancel, [bool]$dialog.C.PanelYes.IsDefault)
            $read = @(Get-GuiRead $dialog.C.PanelBody)
            $o.Missing = @(Get-JuicerShieldHelp -Accounts @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador.' } | ForEach-Object { @($_.Title) + @($_.Lines) } | Where-Object { $_ -and $read -notcontains [string]$_ })
            $o.Before = $script:Gui.LinksSeen.Count
            $buttons = @(Get-GuiRead $dialog.C.PanelBody -Buttons)
            $o.Buttons = @($buttons | ForEach-Object { [string]$_.Content })
            foreach ($b in $buttons) { if ([string]$b.Content -notlike 'Copiar*') { Push-GuiButton $b } }
            $o.Opened = @($script:Gui.LinksSeen)
            $o.Accounts = [bool]$script:Gui.AccountsOpened
            $dialog.Window.Close()
            # Pressed from the card: no task, and the bar as it was.
            $script:Gui.AccountsOpened = $false
            Invoke-GuiButton 'BtnShieldHelp'
            $o.Task = [bool]$script:Gui.Task
            $o.After = [string]$c.Status.Text
            $o.Messages = $script:Gui.Silent.Count
            $script:Gui.Window.Close()
            $o
        }
        $r.Height | Should -BeLessOrEqual 520
        $r.Scrolls | Should -BeTrue
        $r.Bottom | Should -BeLessOrEqual $r.Height
        $r.Body | Should -BeLessThan $r.Bottom
        $r.Right | Should -BeLessOrEqual 604
        $r.Labels | Should -Be @('Cerrar', 'Bloquear el PC y levantarme')
        $r.Keys | Should -Be @($true, $true, $false)
        $r.Missing | Should -BeNullOrEmpty
        $r.Before | Should -Be 0
        $r.Buttons | Should -Be @('Línea 024', 'Línea de la Vida', 'Dale Una Vuelta', 'Abrir las cuentas de Windows', 'Copiar el nombre del DNS')
        $r.Opened | Should -Be @('https://www.sanidad.gob.es/linea024/home.htm', 'https://www.gob.mx/conasama/articulos/linea-de-la-vida-800-911-2000', 'https://www.daleunavuelta.org/', 'ms-settings:otherusers')
        $r.Accounts | Should -BeTrue
        $r.Task | Should -BeFalse
        $r.After | Should -Be $r.Status
        $r.Messages | Should -Be 0
    }

    It '«Más sitios…»: nada marcado, cada uno con lo que cuesta, y una sola pregunta que los nombra' {
        $r = Invoke-InWindow {
            function script:Get-JuicerShieldPresets {
                foreach ($k in $script:ShieldPresets.Keys) { $p = $script:ShieldPresets[$k]; @{ Id = $k; Title = $p.Title; Cost = [string]$p.Cost; Strong = [bool]$p.Strong; More = [bool]$p.Cost; Done = ($k -eq 'Bluesky') } }
            }
            $dialog = New-JuicerGuiShieldMore -MaxHeight 560
            $root = $dialog.C.PanelRoot
            $root.Measure((New-Object System.Windows.Size 604, 5000))
            $root.Arrange((New-Object System.Windows.Rect 0, 0, 604, $root.DesiredSize.Height))
            $root.UpdateLayout()
            $names = 'System.Windows.Automation.AutomationProperties' -as [type]
            $boxes = @($dialog.Checks)
            $strong = @($boxes | Where-Object { [string]$_.Tag -eq 'Discord' })[0]
            $o = @{
                Ids = @($boxes | ForEach-Object { [string]$_.Tag }); Ticked = @($boxes | Where-Object { $_.IsChecked }).Count; Off = [bool]$dialog.C.PanelYes.IsEnabled
                Read = @(Get-GuiRead $dialog.C.PanelBody); Right = @($boxes | ForEach-Object { (Get-GuiBox $_ $root).Right } | Measure-Object -Maximum).Maximum
                Bottom = (Get-GuiBox $dialog.C.PanelNo $root).Bottom; Height = $root.DesiredSize.Height; Name = $names::GetName($strong)
                Weight = @($strong.Content.Children | ForEach-Object { [string]$_.FontWeight }); Esc = @([bool]$dialog.C.PanelNo.IsCancel, [bool]$dialog.C.PanelYes.IsDefault)
            }
            $strong.IsChecked = $true
            Push-GuiButton $strong
            $o.On = [bool]$dialog.C.PanelYes.IsEnabled
            $strong.IsChecked = $false
            Push-GuiButton $strong
            $o.OffAgain = [bool]$dialog.C.PanelYes.IsEnabled
            $dialog.Window.Close()
            # What pressing its button does: a «no» blocks nothing.
            Trace-GuiTask $false
            Invoke-JuicerGuiShieldBlockSeveral @('Discord', 'IA')
            $o.No = $script:Gui.Asked.Count
            $script:Gui.Answer = $true
            Invoke-JuicerGuiShieldBlockSeveral @()
            $o.Empty = $script:Gui.Questions.Count
            Invoke-JuicerGuiShieldBlockSeveral @('Discord', 'IA')
            $o.Question = $script:Gui.Questions[-1]
            $o.Asked = $script:Gui.Asked[-1]
            # With the protection off there is no list to choose from.
            $script:Gui.Shield = $null
            $script:Gui.ShieldMore = $null
            Invoke-GuiButton 'BtnShieldMore'
            $o.Without = [bool]$script:Gui.ShieldMore
            $script:Gui.Window.Close()
            $o
        }
        $r.Ids | Should -Be @('Telegram', 'Discord', 'IA', 'Buscadores')
        $r.Ticked | Should -Be 0
        $r.Off | Should -BeFalse
        $r.On | Should -BeTrue
        $r.OffAgain | Should -BeFalse
        $r.Read | Should -Contain '✓ Bluesky: ya bloqueado'
        $r.Name | Should -BeLike 'Discord. ATENCIÓN:*chat de voz*'
        $r.Weight | Should -Be @('SemiBold', 'SemiBold') -Because 'es el que quita algo más que una web'
        $r.Esc | Should -Be @($true, $false)
        $r.Right | Should -BeLessOrEqual 604
        $r.Bottom | Should -BeLessOrEqual $r.Height
        $r.Height | Should -BeLessOrEqual 520
        $r.No | Should -Be 0
        $r.Empty | Should -Be 1 -Because 'sin nada marcado no se pregunta'
        $r.Question.Kind | Should -Be 'Warning'
        $r.Question.Yes | Should -Be 'Bloquear para siempre'
        $r.Question.Text | Should -BeLike '*para siempre?*No se podrá desbloquear*'
        @($r.Question.List).Count | Should -Be 2
        $r.Question.List[0] | Should -BeLike 'Discord. ATENCIÓN*'
        $r.Question.List[1] | Should -BeLike 'Grok y Character.AI. *'
        "$($r.Asked.Work) $($r.Asked.Arguments.Block -join ',')" | Should -Be 'Shield Discord,IA'
    }
}
