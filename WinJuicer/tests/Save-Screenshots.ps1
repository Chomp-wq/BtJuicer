# Screenshots of the window, for reviewing how it looks without a screen:
# builds it with the runner's real hardware and diagnosis, a sample gallery
# and a game's page, and renders each tab to a PNG in Out, in the order the
# window has them, and its dialogs at the end. CI uploads them (30 at most).
param([string]$Out = 'capturas')

$ErrorActionPreference = 'Stop'
$outDir = [IO.Path]::GetFullPath($Out)
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
# Its own home: nothing the window remembers on this machine is touched.
$env:WINJUICER_HOME = Join-Path ([IO.Path]::GetTempPath()) ('wj-capturas-' + [guid]::NewGuid().ToString('N'))

# WPF needs a single-threaded apartment, whatever this host uses.
$rs = [runspacefactory]::CreateRunspace()
$rs.ApartmentState = 'STA'
$rs.Open()
$ps = [powershell]::Create()
$ps.Runspace = $rs
$psm = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1'
[void]$ps.AddScript({
        param($Module, $Out)
        Import-Module $Module -Force
        & (Get-Module WinJuicer) {
            param($Out)
            Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
            $null = Show-JuicerGui -NoShow
            $hw = Get-JuicerHardwareProfile
            $script:Gui.Hw = $hw
            $script:Gui.Advice = Get-JuicerAdvice $hw
            $script:Gui.Snapshot = Get-JuicerGuiSnapshot
            $script:Gui.Ready = $true
            Show-JuicerGuiTweaks
            Show-JuicerGuiApps
            # A few changes to undo, in the journal of its own home: written, not made.
            $journal = New-Object System.Collections.ArrayList
            foreach ($entry in @(
                    @('juegos.modo', '', 6), @('juegos.hags', '', 6), @('ui.carpetas', '', 6), @('pref.extensiones', '', 5)
                    @('app:Clipchamp.Clipchamp', 'Quitar Clipchamp', 5), @('fps:cs2.exe', 'Frame pacer: cs2.exe a 171 FPS', 2), @('red.dns', 'DNS: Cloudflare', 1)
                )) {
                $tweak = Find-JuicerTweak $entry[0]
                [void]$journal.Add(@{
                        Id = $entry[0]; Title = $(if ($tweak) { $tweak.Title } else { $entry[1] }); Category = $(if ($tweak) { $tweak.Category } else { 'Otros' }); Reboot = $(if ($tweak) { $tweak.Reboot } else { 'No' })
                        AppliedAt = (Get-Date).AddDays(-$entry[2]).ToString('s'); Actions = @()
                    })
            }
            Save-JuicerJournal $journal
            Show-JuicerGuiUndo
            $script:Gui.Findings = @(Get-JuicerAudit)
            Show-JuicerGuiAudit $script:Gui.Findings
            Show-JuicerGuiDebloat @(Get-JuicerDebloatState $hw)
            # What Windows measured for the boot (Diagnostics-Performance), as it looks with data: the runner
            # has no slow boots to show, so two plausible entries are drawn in addition to what it has.
            $startup = @(Get-JuicerStartupReview)
            $startup += @{ Id = 'hkcu-run:Steam'; Name = 'Steam'; Source = 'Registro (usuario)'; Kind = 'Registro'; Command = '"C:\Program Files (x86)\Steam\steam.exe" -silent'; Enabled = $true; Verdict = 'Prescindible'; Why = 'Funciona igual abriéndolo cuando lo necesites.'; BootDelay = 14.2 }
            $startup += @{ Id = 'servicio:AdobeARMservice'; Name = 'Adobe Acrobat Update Service'; Source = 'Servicio'; Kind = 'Servicio'; Command = 'AdobeARMservice'; Enabled = $true; Verdict = 'Prescindible'; Why = 'Sólo busca actualizaciones.'; BootDelay = 4.6 }
            # And one from the Store, whose switch only Windows can move.
            $startup += @{ Id = 'tienda:Spotify'; Name = 'Spotify'; Source = 'App de la Tienda'; Kind = 'Tienda'; Command = 'SpotifyAB.SpotifyMusic'; Enabled = $true; ReadOnly = $true; How = $script:StoreStartupHow; Verdict = 'Prescindible'; Why = 'Funciona igual abriéndolo cuando lo necesites.' }
            Show-JuicerGuiStartup $startup
            # The panel of the frame pacer with a gaming screen, which the runner does not have.
            $limiter = Get-JuicerGuiLimiter
            $limiter.Backend = 'nvidia'
            $limiter.Engines = @('nvidia', 'rtss')
            $limiter.Monitor = 'Pantalla de ejemplo: 180 Hz, G-SYNC Compatible 48–180 Hz con LFC'
            $limiter.Mode = 'Automatico'
            $limiter.Cap = Get-JuicerFpsCap 180 'VRR'
            $limiter.Limits = @(@{ Name = 'cs2.exe'; Fps = 171 })
            $limiter.Calibrated = @('cs2.exe')
            $limiter.Conflicts = @()
            $limiter.SuggestRtss = $false
            Show-JuicerGuiLimiter $limiter

            # A sample gallery: drawn covers, an icon and a game with nothing.
            $art = Join-Path ([IO.Path]::GetTempPath()) ('wj-portadas-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $art | Out-Null
            $paint = {
                param([string]$Name, [string]$Path, [byte[]]$Rgb)
                $color = 'System.Windows.Media.Color' -as [type]
                $g = New-Object System.Windows.Controls.Grid
                $g.Width = 300; $g.Height = 450
                $g.Background = New-Object System.Windows.Media.LinearGradientBrush ($color::FromRgb($Rgb[0], $Rgb[1], $Rgb[2])), ($color::FromRgb(20, 20, 26)), 90
                $t = New-Object System.Windows.Controls.TextBlock
                $t.Text = $Name; $t.FontSize = 34; $t.FontWeight = 'Bold'; $t.Foreground = 'White'; $t.TextWrapping = 'Wrap'
                $t.Margin = '20'; $t.VerticalAlignment = 'Bottom'
                [void]$g.Children.Add($t)
                $g.Measure((New-Object System.Windows.Size 300, 450))
                $g.Arrange((New-Object System.Windows.Rect 0, 0, 300, 450))
                $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap 300, 450, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
                $bmp.Render($g)
                $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                $enc.Frames.Add(('System.Windows.Media.Imaging.BitmapFrame' -as [type])::Create($bmp))
                $fs = [IO.File]::Create($Path)
                try { $enc.Save($fs) } finally { $fs.Dispose() }
            }
            $samples = @(
                @('Counter-Strike 2', 'Steam', 'cs2.exe', 171, [byte[]](200, 120, 30)), @('Cyberpunk 2077', 'Steam', 'cyberpunk2077.exe', 0, [byte[]](190, 30, 60)),
                @('Elden Ring', 'Steam', 'eldenring.exe', 60, [byte[]](150, 120, 60)), @('Portal 2', 'Steam', 'portal2.exe', 0, [byte[]](40, 110, 170)),
                @('Fortnite', 'Epic Games', 'fortniteclient-win64-shipping.exe', 0, [byte[]](90, 50, 160)), @('The Witcher 3', 'GOG', 'witcher3.exe', 0, [byte[]](120, 20, 20)),
                @('Forza Horizon 5', 'Xbox', 'forzahorizon5.exe', 0, [byte[]](30, 140, 120))
            )
            $games = @()
            $i = 0
            foreach ($s in $samples) {
                $i++
                $png = Join-Path $art "$i.png"
                & $paint $s[0] $png $s[4]
                # One protected after it failed, one with a change waiting for it to close.
                $games += @{ Id = ('{0}:{1}' -f $s[1], $i).ToLowerInvariant(); Name = $s[0]; Launcher = $s[1]; Dir = 'C:\Juegos'; Exe = "C:\Juegos\$($s[2])"; ExeName = $s[2]; Fps = $(if ($s[3]) { $s[3] } else { $null }); New = ($i -eq 4); Safe = ($i -eq 2); Waiting = ($i -eq 6); Cover = @{ Path = $png; Kind = 'cover' } }
            }
            $icon = Join-Path $art 'icono.png'
            [void](Save-JuicerExeIcon (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') $icon)
            $games += @{ Id = 'custom:herramienta'; Name = 'Juego añadido a mano'; Launcher = 'custom'; Dir = 'C:\Juegos'; Exe = 'C:\Juegos\juego.exe'; ExeName = 'juego.exe'; Cover = @{ Path = $icon; Kind = 'icon' } }
            $games += @{ Id = 'medido:otro.exe'; Name = 'otro'; Launcher = 'Medido o limitado'; Dir = ''; Exe = 'otro.exe'; ExeName = 'otro.exe' }
            # One hidden («no es un juego»): the gallery shows «Mostrar ocultos (1)» and leaves it out.
            $games += @{ Id = 'steam:benchmark'; Name = 'Benchmark de prueba'; Launcher = 'Steam'; Dir = 'C:\Juegos'; Exe = 'C:\Juegos\bench.exe'; ExeName = 'bench.exe'; Hidden = $true }
            $script:Gui.GamesLoaded = $true
            Show-JuicerGuiGallery $games
            Show-JuicerGuiSafety @{ Protected = @(@{ Exe = 'cyberpunk2077.exe'; Name = 'Cyberpunk 2077'; Kind = 'Cierre'; Time = (Get-Date).AddHours(-3).ToString('s'); Module = 'nvwgf2umx.dll' }); Warned = @() }
            # What Windows undid and how ready the PC is, with plausible data (the runner has neither):
            # drawn only, nothing is read or applied. And the update notice with its two buttons, with
            # versions as they are published.
            $script:Gui.Snapshot.Drift = @(
                @{ Id = 'juegos.modo'; Title = 'Modo juego'; State = 'Parcial'; Level = 1 }
                @{ Id = 'juegos.hags'; Title = 'Programación de GPU acelerada por hardware'; State = 'Pendiente'; Level = 1 }
                @{ Id = 'privacidad.telemetria'; Title = 'Telemetría al mínimo y sin sus tareas programadas'; State = 'Pendiente'; Level = 2 }
            )
            $script:Gui.ReadyLines = @(Get-JuicerReadyStatus @{ GameMode = $true; HagsConfigured = $true; HagsRestart = $true; Windowed = $true; GameDvr = $true; Rebar = $true; PlanKind = 'Rendimiento'; CpuMax = 100; OnBattery = $false; MonitorHz = 60; MonitorMaxHz = 165; Vbs = $true; Hvci = $true })
            $c0 = $script:Gui.C
            $c0.UpdateNote.Text = (Format-JuicerUpdateNotice -Local '2026.12.9.131' -Latest '2026.12.28.140').Text
            $c0.UpdatePanel.Visibility = 'Visible'
            $c0.VersionNote.Text = "·  $(Format-JuicerVersion '2026.12.9.131')"
            Show-JuicerGuiHome

            # Whatever Root holds, at that size, to its file.
            $draw = {
                param([string]$Name, $Root, $Background, [double]$W, [double]$H)
                $Root.Background = $Background
                # What has just changed settles at the size it had: otherwise, in a new size, a card can keep its old height.
                $Root.UpdateLayout()
                $Root.Measure((New-Object System.Windows.Size $W, $H))
                $Root.Arrange((New-Object System.Windows.Rect 0, 0, $W, $H))
                $Root.UpdateLayout()
                $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]$W), ([int]$H), 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
                $bmp.Render($Root)
                $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                $enc.Frames.Add(('System.Windows.Media.Imaging.BitmapFrame' -as [type])::Create($bmp))
                $fs = [IO.File]::Create((Join-Path $Out "$Name.png"))
                try { $enc.Save($fs) } finally { $fs.Dispose() }
            }
            $shot = {
                param([string]$Name, [double]$W = 1220, [double]$H = 800)
                & $draw $Name $script:Gui.Window.Content $script:Gui.Window.Background $W $H
            }
            # A question, as tall as what it says: its content, without the title bar that Windows draws.
            $ask = {
                param([string]$Name, [string]$Text, [string]$Kind, [string]$Yes, [string]$No)
                $dialog = New-JuicerGuiDialog (Get-JuicerDialogParts $Text) $Kind 'YesNo' $Yes $No 'Entendido' -MaxHeight 640
                $root = $dialog.C.DialogRoot
                $root.Measure((New-Object System.Windows.Size 544, 5000))
                & $draw $Name $root $dialog.Window.Background 544 ([Math]::Ceiling($root.DesiredSize.Height))
                $dialog.Window.Close()
            }
            $c = $script:Gui.C
            Set-JuicerGuiAdvanced $false
            $c.Tabs.SelectedItem = $c.TabHome
            # The first time a version is opened: what it brings, and nothing that Windows has undone.
            $drift = $script:Gui.Snapshot.Drift
            $script:Gui.Snapshot.Drift = @()
            $script:Gui.News = Get-JuicerGuiNews @(Get-JuicerNews) '' $false
            Show-JuicerGuiNews
            Show-JuicerGuiHome
            & $shot '01-empezar-sencillo'
            $script:Gui.News = $null
            Show-JuicerGuiNews
            $script:Gui.Snapshot.Drift = $drift
            Show-JuicerGuiHome
            & $shot '02-empezar-pantalla-pequena' 960 620
            $c.UpdatePanel.Visibility = 'Collapsed'
            # «Optimizar ahora» halfway, and what it says when it ends (drawn only: nothing is applied).
            $drift = $script:Gui.Snapshot.Drift
            $script:Gui.Snapshot.Drift = @()
            Show-JuicerGuiHome
            $script:Gui.Task = @{ Work = 'Run'; Arguments = @{ Ids = @('juegos.modo') }; Handle = @{ IsCompleted = $false }; Status = 'Optimizando Windows…'; Key = 'optimizar' }
            $script:Gui.Sync.Step = 5
            $script:Gui.Sync.Steps = 14
            $script:Gui.Sync.Status = '(5/14) Programación de GPU acelerada por hardware'
            Set-JuicerGuiStatus $script:Gui.Sync.Status
            Set-JuicerGuiBusy $true
            Show-JuicerGuiProgress
            & $shot '03-empezar-trabajando'
            $script:Gui.Task = $null
            Set-JuicerGuiBusy $false
            Show-JuicerGuiProgress
            Set-JuicerGuiStatus 'Listo.'
            $results = @(Get-JuicerCatalog | Where-Object { [int]$_.Level -eq 1 } | Select-Object -First 13 | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; Outcome = 'Aplicado'; Message = ''; Reboot = $_.Reboot; Changes = @() } })
            $results += @{ Id = 'juegos.hags'; Title = 'Programación de GPU acelerada por hardware'; Outcome = 'Aplicado'; Message = ''; Reboot = 'Reinicio'; Changes = @() }
            $results += @{ Id = 'privacidad.telemetria'; Title = 'Telemetría al mínimo y sin sus tareas programadas'; Outcome = 'Error'; Message = 'Windows no dejó cambiar una de sus tareas programadas: acceso denegado.'; Reboot = 'No'; Changes = @() }
            Update-JuicerGuiReboot $script:Gui.RebootIds $results
            Show-JuicerGuiReboot
            $script:Gui.LastRun = Get-JuicerGuiRunSummary $results @{ Ok = $true; Message = 'Punto de restauración creado.' } $false
            Show-JuicerGuiHomeResult
            & $shot '04-empezar-resultado'
            $script:Gui.LastRun = $null
            $script:Gui.RebootIds = @{}
            Show-JuicerGuiHomeResult
            Show-JuicerGuiReboot
            $script:Gui.Snapshot.Drift = $drift
            Show-JuicerGuiHome
            # A made-up connection test, and what has changed since a made-up review: nothing is measured.
            $near = Get-JuicerPingStats @(2, 3, 2, 14, 2, 27, 3, $null, 2, 19, 3, 2, $null, 8, 2)
            $far = Get-JuicerPingStats @(14, 15, 14, 29, 14, 41, 16, $null, 14, 33, 15, 14, $null, 22, 14)
            $script:Gui.Connection = @{ Findings = @(Get-JuicerConnectionFindings $near $far @{ Name = 'Wi-Fi'; Virtual = $false; Gateway = '192.168.1.1' } $true); At = (Get-Date) }
            $left = @($script:Gui.Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' }).Count
            $script:Gui.AuditTrend = Format-JuicerAuditTrend @{ Date = (Get-Date).AddDays(-12).ToString('s'); Alto = 2; Medio = ($left + 1); Ids = @() } @{ Alto = 0; Medio = $left; Ids = @() }
            $script:Gui.AuditFacts = Format-JuicerFactChanges @{ Date = (Get-Date).AddDays(-12).ToString('s'); Facts = @{ Bios = '1.20'; RamModules = 2; RamSpeed = 6000 } } @{ Facts = @{ Bios = '1.30'; RamModules = 2; RamSpeed = 4800 } }
            Show-JuicerGuiAudit $script:Gui.Findings
            $c.Tabs.SelectedItem = $c.TabEquipo
            & $shot '05-equipo'
            $c.Tabs.SelectedItem = $c.TabJuegos
            & $shot '06-juegos-galeria'
            $c.PacerOptions.Visibility = 'Visible'
            & $shot '07-juegos-pantalla-y-frame-pacer'
            & $shot '08-juegos-pantalla-pequena' 960 620
            $c.PacerOptions.Visibility = 'Collapsed'
            # Two months of made-up measurements: one without a cap, which cannot be compared, and a new driver halfway.
            $measured = {
                param([int]$Days, [double]$Fps, [double]$Low, [string]$Driver, [int]$Cap)
                @{ Application = 'cs2.exe'; Date = (Get-Date).AddDays(-$Days).ToString('s'); AvgFps = $Fps; Low1 = $Low; Cap = $Cap; Signature = 'ejemplo'; Power = 'AC'; GpuDriver = $Driver }
            }
            $history = @(
                (& $measured 62 214 118 '32.0.15.6094' 0), (& $measured 55 168.9 128 '32.0.15.6094' 171), (& $measured 47 169.6 131 '32.0.15.6094' 171), (& $measured 33 168.4 126 '32.0.15.6094' 171)
                (& $measured 21 170 146 '32.0.15.7216' 171), (& $measured 14 170.4 149 '32.0.15.7216' 171), (& $measured 6 169.9 147 '32.0.15.7216' 171), (& $measured 0 170.2 151 '32.0.15.7216' 171)
            )
            $page = @{
                Trend = (Get-JuicerFrameTrend $history)
                Game = $games[0]; Engine = 'nvidia'; Priority = 'Latencia'; Manual = 0; Auto = @{ Fps = 171; Why = 'Pantalla de 180 Hz con frecuencia variable.'; Calibrated = $true }
                Competitive = $true; TwoGpus = $false; Running = $true
                CalAge = (Get-JuicerCalibrationAge (Get-Date).AddDays(-41).ToString('s') 171)
                Last = @{ Date = (Get-Date).ToString('s'); AvgFps = 170.2; Low1 = 151; Steady = 96; JitterMs = 0.21; InputLatency = 12.3 }
                Chart = @{ Series = [double[]](@(5.85) * 50 + @(9.5) + @(5.85) * 40 + @(7.1) + @(5.85) * 60); TargetMs = 5.85; MaxMs = 9.5 }
                Tips = @(Get-JuicerGameTips -ExeName 'cs2.exe' -GpuVendor 'NVIDIA' -Use 'VRR' -Hz 180); Cover = $games[0].Cover
            }
            $script:Gui.Game = $games[0]
            $c.GalleryPage.Visibility = 'Collapsed'
            $c.GamePage.Visibility = 'Visible'
            Show-JuicerGuiGamePage $page
            & $shot '09-juego-pagina'
            # The same page further down, where it is measured: how to start, what four made-up measurements with and
            # without the pacer say, in the program's own words, and a rate that is still to be verified.
            $side = {
                param([int]$Cap, [double]$Fps, [int]$Slow, [double]$Click)
                @{
                    Application = 'cs2.exe'; Cap = $Cap; AvgFps = $Fps; MedianMs = 1000 / $Fps; Seconds = 60.0; SlowFrames = @(($Slow + 9), $Slow, 0, 0, 0, 0, 0); SlowEvents = @(($Slow + 9), $Slow, 0, 0, 0, 0, 0); ClickLatency = $Click; Clicks = 34
                    Signature = 'ejemplo'; Power = 'AC'; Throttled = $false; Interrupted = $false; Generated = 0; GpuDriver = '32.0.15.7216'; Date = (Get-Date).AddHours(-2).ToString('s')
                }
            }
            $page.Proof = Get-JuicerPacerProof @((& $side 0 214 26 27.4), (& $side 0 213 28 27.1), (& $side 171 170.4 5 21.9), (& $side 171 170.2 4 21.6)) 'cs2.exe'
            $page.Last.ClickLatency = 21.6
            $page.Last.Clicks = 34
            $page.Verify = @{ Exe = 'cs2.exe'; Old = 175; New = 171 }
            $page.Raw = @{ Path = 'C:\ProgramData\WinJuicer\ultima-medida.csv'; Application = 'cs2.exe' }
            Show-JuicerGuiGamePage $page
            $c.GameMeasurePanel.BringIntoView()
            & $shot '10-juego-medir'
            # And further down still, where how it has gone is.
            $c.GameTrendText.BringIntoView()
            & $shot '11-juego-evolucion'
            Close-JuicerGuiGame
            # «Mi red» in a made-up house: a cable that goes to a repeater. First as it opens, with its question; then with a
            # measurement where the line chokes in that repeater, with the words of the program. Nothing is measured, and with
            # Ready off, coming to the tab does not read how the runner is connected.
            $script:Gui.Ready = $false
            $c.Tabs.SelectedItem = $c.TabRed
            $wire = @{ Guid = '{0}'; Name = 'Ethernet'; Wireless = $false; LinkSpeed = 1e9 }
            $route = @{ Guid = '{0}'; Gateway = '192.168.1.1'; Name = 'Ethernet' }
            $state = @{
                Link = $wire; Links = @(); Route = $route; Wlan = $null; Vpn = $false; Metered = $false; Setup = ''; Asked = $false; Key = 'ejemplo'; CanSave = $true; Name = ''
                Line = 'Por cable, a 1 Gb/s'; Note = ''; SetupLine = ''; Question = (Get-JuicerHomeNetQuestion $wire $route '' $null); Hint = $null; History = @(); Good = $false; Findings = @(); Offers = @(); Watch = $null; Watches = $null
            }
            $script:Gui.Net.State = $state
            Show-JuicerGuiNet
            & $shot '12-mi-red-pregunta'
            $state.Setup = 'Repetidor'
            $state.Asked = $true
            $state.Question = Get-JuicerHomeNetQuestion $wire $route 'Repetidor' $null
            $pings = { param([double]$Ms, [double]$Jitter) @{ Sent = 40; Received = 40; Lost = 0; LossPct = 0; Median = $Ms; Jitter = $Jitter; Max = [int]($Ms + 6 * $Jitter) } }
            $busy = {
                param([string]$Kind, [double]$Near, [double]$Far, [double]$Mbps)
                @{ Kind = $Kind; Own = $false; Router = (& $pings $Near 12); Internet = (& $pings $Far 14); Median = $Far; Added = $Far - 16; AddedRouter = $Near - 3; Mbps = $Mbps; Word = (Get-JuicerAddedWord ($Far - 16)); Valid = $true; Source = ''; Error = ''; Cancelled = $false }
            }
            $rest = @{ Router = (& $pings 3 0.6); Internet = (& $pings 16 0.8); Pairs = @{ Both = 0; NearOnly = 0; FarOnly = 0 }; Use = $null }
            $load = @{ Down = (& $busy 'Down' 130 145 92); Up = (& $busy 'Up' 66 80 41) }
            $verdict = Get-JuicerNetVerdict -Rest $rest @load -Setup 'Repetidor' -Link $wire -Route $route
            $script:Gui.Net.At = Get-Date
            $script:Gui.Net.Run = @{
                Rest = $rest; Down = $load.Down; Up = $load.Up; Verdict = $verdict; Findings = @(); Compare = $null; Saved = $true; SavedWhy = ''; Cancelled = $false
                Advice = @(Get-JuicerNetAdvice -Verdict $verdict -Setup 'Repetidor' -Link $wire @load -Offers @() -Route $route); Lines = @(Get-JuicerNetLines $rest $load.Down $load.Up)
                Figures = 'ejemplo'; LoadNote = ''; OfferOwn = $false; Hint = $null; Question = $null; RouterUrl = 'http://192.168.1.1/'; Setup = 'Repetidor'
            }
            Show-JuicerGuiNet
            & $shot '13-mi-red-resultado'
            # A made-up watch that has ended, with what it advises of that house, in the narrowest window and tall enough
            # to see its card whole.
            $seen = @{ HomePauses = 4; OutPauses = 1; UnknownPauses = 0; PcPauses = 0 }
            $script:Gui.Net.Run = $null
            $script:Gui.Net.Watch = @{
                Running = $false; Seconds = 3120; Minutes = 52; Summary = 'En 52 minutos ha habido 5 parones hasta internet: 4 dentro de casa, 1 de tu router hacia fuera.'
                Moments = @(
                    @{ Text = '21:14 · parón de menos de 1 s, también en tu router: es de tu casa (wifi, repetidor o router)' }, @{ Text = '21:31 · parón de 1 s; tu router iba bien: vino de tu router hacia fuera' }
                    @{ Text = '21:52 · parón de 2 s, también en tu router: es de tu casa (wifi, repetidor o router)' }
                )
                Seen = $seen; Saved = $true; Compare = $null; Text = 'ejemplo'; Setup = 'Repetidor'
                Advice = @(Get-JuicerNetAdvice -Verdict @{ Id = 'reposo-casa'; UpOnly = $false; Second = $null } -Setup 'Repetidor' -Link $wire -Offers @() -Route $route -Watched $seen)
            }
            Show-JuicerGuiNet
            $c.NetWatchCard.BringIntoView()
            & $shot '14-mi-red-vigilancia' 960 800
            $script:Gui.Ready = $true
            $c.Tabs.SelectedItem = $c.TabDeshacer
            & $shot '15-deshacer'
            Set-JuicerGuiAdvanced $true
            $c.Tabs.SelectedItem = $c.TabHome
            # The content protection, as it looks once on (drawn only: the runner keeps its DNS), with a site typed before
            # the browsers closed them whole, and an administrator at the screen.
            $script:Gui.ShieldAccounts = @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador: con ella se puede desmontar todo.' }
            Show-JuicerGuiShield @{ Active = $true; Since = (Get-Date).AddDays(-38).ToString('s'); Days = 38; Level = 1; LevelTitle = 'Equilibrada'; Provider = 'CleanBrowsing'; ProviderTitle = 'CleanBrowsing, filtro de adultos'; Phone = 'adult-filter-dns.cleanbrowsing.org'; Firewall = ''; Blocked = @{ Presets = @('Reddit'); Sites = @('ejemplo.com'); WithLevel = @(); Count = 27 }; Narrow = @('ejemplo.com') }
            & $shot '16-empezar-avanzado'
            $c.Tabs.SelectedItem = $c.TabAjustes
            Show-JuicerGuiTweakDetail 'ui.carpetas' -Focus
            & $shot '17-ajustes-detalles'
            $c.SideTabs.SelectedItem = $c.TabSidePrefs
            # With a change that is not seen until the Explorer starts again.
            Update-JuicerGuiExplorer $script:Gui.ExplorerPending @(@{ Id = 'pref.extensiones'; Outcome = 'Aplicado'; Reboot = 'Explorador' })
            Show-JuicerGuiExplorer
            & $shot '18-ajustes-preferencias'
            $script:Gui.ExplorerPending = @{}
            Show-JuicerGuiExplorer
            $c.SideTabs.SelectedItem = $c.TabSideProfiles
            & $shot '19-ajustes-perfiles'
            $c.SideTabs.SelectedItem = $c.TabSideDetail
            & $shot '20-ajustes-pantalla-pequena' 960 620
            # With some ticked: the button says how many would go.
            $tick = $script:Gui.Handlers['BtnDebloatRecommended']
            & $tick
            foreach ($t in @(@('TabInicio', '21-arranque'), @('TabDebloat', '22-debloat'), @('TabInstalar', '23-instalar'), @('TabMantenimiento', '24-mantenimiento'), @('TabAjusteFino', '25-ajuste-fino'))) {
                $c.Tabs.SelectedItem = $c[$t[0]]
                & $shot $t[1]
            }
            # The protection's card when this PC had it and has it no more, as after going back to a restore point.
            $c.Tabs.SelectedItem = $c.TabHome
            $script:Gui.ShieldLost = @{ Level = 2; Since = '2026-02-03T09:00:00'; Blocked = @('ejemplo.com'); Whole = @('ejemplo.com') }
            Show-JuicerGuiShield @{ Active = $false }
            $c.ShieldCard.BringIntoView()
            & $shot '26-proteccion-perdida'
            # A question with more lines than fit, and the one before Win Juicer goes.
            $many = @(Get-JuicerCatalog | Where-Object { [int]$_.Level -in 1, 2 } | Select-Object -First 45)
            $preview = Format-JuicerPreviewLines $many -Max $many.Count
            & $ask '27-aviso-lista-larga' "Se aplicarán $($many.Count) cambios:`n`n$($preview.Lines -join "`n")`n`n$($preview.Note)`n`n¿Seguir?" 'Question' 'Aplicar' 'Cancelar'
            # Assigned first: the journal is handed over whole, and @() around the call would count it as one.
            $entries = Read-JuicerJournalSafe
            $plan = @{ Shield = $true; Entries = @($entries); Tasks = @(@{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' }); Copy = ''; Downloads = 'C:\Program Files\WinJuicer-descarga'; Data = 'C:\ProgramData\WinJuicer'; Own = '' }
            & $ask '28-aviso-quitar' (Format-JuicerUninstallConfirm $plan) 'Warning' 'Quitar Win Juicer' 'Cancelar'
            # The two windows of the protection that are more than a question, as tall as in a screen of 1080 lines.
            $panel = {
                param([string]$Name, [hashtable]$Dialog)
                $root = $Dialog.C.PanelRoot
                $root.Measure((New-Object System.Windows.Size 604, 5000))
                & $draw $Name $root $Dialog.Window.Background 604 ([Math]::Ceiling($root.DesiredSize.Height))
                $Dialog.Window.Close()
            }
            & $panel '29-necesito-ayuda' (New-JuicerGuiShieldHelp $script:Gui.ShieldAccounts -MaxHeight 830)
            & $panel '30-mas-sitios' (New-JuicerGuiShieldMore -MaxHeight 830)
            $script:Gui.Window.Close()
            'ok'
        } $Out
    }).AddArgument($psm).AddArgument($outDir)
try {
    $r = $ps.Invoke()
    foreach ($e in $ps.Streams.Error) { Write-Host "Error: $e" }
    Write-Host "Resultado: $r"
    Get-ChildItem -LiteralPath $outDir -Filter '*.png' | ForEach-Object { Write-Host ('{0}  {1:N0} KB' -f $_.Name, ($_.Length / 1KB)) }
    if ($ps.Streams.Error.Count -gt 0) { exit 1 }
} finally {
    $ps.Dispose()
    $rs.Dispose()
}
