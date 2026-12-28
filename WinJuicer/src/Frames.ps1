# Measuring a game: FPS, 1 % and 0.1 % lows, stutters, and what limits it
# (the processor or the graphics card), with PresentMon, Intel's open source
# tool that reviewers and CapFrameX use. The only way to know whether a change
# gave frames is to measure the same scene before and after; this is that
# measurement, kept per game so the next one is compared with it.
#
# PresentMon is downloaded the first time from its GitHub release and its
# Intel signature is checked every time before it runs: the folder it lives
# in is under ProgramData, and it runs as administrator.

$script:PresentMonVersion = '2.3.1'
$script:PresentMonUrl = "https://github.com/GameTechDev/PresentMon/releases/download/v$script:PresentMonVersion/PresentMon-$script:PresentMonVersion-x64.exe"

# What presents frames without being the game: the desktop, the shell,
# launchers, overlays, and what people keep on the second monitor (a video in the
# browser, OBS, an animated wallpaper), which can present more than a demanding game.
$script:NotGames = @(
    'dwm.exe', 'explorer.exe', 'ShellExperienceHost.exe', 'StartMenuExperienceHost.exe', 'SearchHost.exe', 'TextInputHost.exe',
    'ApplicationFrameHost.exe', 'msedgewebview2.exe', 'steamwebhelper.exe', 'EpicWebHelper.exe', 'Overwolf.exe', 'GameBar.exe',
    'XboxGameBarWidgets.exe', 'NVIDIA Overlay.exe', 'RadeonSoftware.exe', 'Discord.exe', 'powershell.exe', 'pwsh.exe', 'WindowsTerminal.exe',
    'chrome.exe', 'msedge.exe', 'firefox.exe', 'opera.exe', 'brave.exe', 'vivaldi.exe',
    'steam.exe', 'EpicGamesLauncher.exe', 'Battle.net.exe', 'EADesktop.exe', 'GalaxyClient.exe', 'UbisoftConnect.exe', 'upc.exe',
    'obs64.exe', 'obs32.exe', 'wallpaper32.exe', 'wallpaper64.exe', 'webwallpaper32.exe', 'Lively.exe', 'vlc.exe', 'mpc-hc64.exe', 'Spotify.exe',
    'LosslessScaling.exe', 'NVIDIA App.exe', 'AMDRSServ.exe', 'Widgets.exe', 'WidgetBoard.exe', 'ms-teams.exe', 'WhatsApp.exe', 'Telegram.exe'
)

function Get-JuicerPresentMonPath { Join-Path (Join-Path (Get-JuicerHome) 'herramientas') "PresentMon-$script:PresentMonVersion-x64.exe" }

function Test-JuicerIntelSignature {
    param([string]$Path)
    $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction SilentlyContinue
    $s -and $s.Status -eq 'Valid' -and $s.SignerCertificate -and $s.SignerCertificate.Subject -match 'O="?Intel Corporation'
}

# The path to a PresentMon whose signature has just been checked.
function Get-JuicerPresentMon {
    $path = Get-JuicerPresentMonPath
    if ((Test-Path -LiteralPath $path) -and (Test-JuicerIntelSignature $path)) { return $path }
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$path.descarga"
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $progress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $script:PresentMonUrl -OutFile $tmp -UseBasicParsing -ErrorAction Stop
    } catch {
        throw "No se pudo descargar PresentMon de GitHub: $_"
    } finally {
        $ProgressPreference = $progress
    }
    if (-not (Test-JuicerIntelSignature $tmp)) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw 'El PresentMon descargado no lleva una firma válida de Intel. No se ejecuta.'
    }
    Move-Item -LiteralPath $tmp -Destination $path -Force
    Write-JuicerLog "PresentMon $script:PresentMonVersion descargado en $path"
    $path
}

# --- Reading the frames ------------------------------------------------------

function ConvertTo-JuicerNumber {
    param($Value)
    $d = 0.0
    if ([double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    $null
}

# The first column of these that the CSV has: PresentMon 2.3 names them
# FrameTime, GPUBusy…; later versions MsBetweenAppStart, MsGPUBusy…
function Get-JuicerFrameColumn {
    param([string[]]$Columns, [string[]]$Names)
    foreach ($n in $Names) { if ($Columns -contains $n) { return $n } }
    $null
}

# Which application the capture is about, and how it was told: @{ Rows; How }.
# How is Pedido (the one asked for), Delante (its window was the one in front),
# Biblioteca (one of the games found on this PC), Mayor (only the one that
# presented the most of what is left: it may well not be the game) or ''.
# Foreground counts, per process number, how often its window was in front while
# measuring; Library is the .exe names of the games known on this PC.
# Counted per swap chain (ProcessID + SwapChainAddress, when the CSV has them): a
# game often presents on more than one chain (an overlay, a launcher's web view, a
# loading video), and mixing them would blend two frame rates into one.
function Find-JuicerGameRows {
    param([object[]]$Rows, [string]$Process, [hashtable]$Foreground = @{}, [string[]]$Library = @())
    if (@($Rows).Count -eq 0) { return @{ Rows = @(); How = '' } }
    # A column the CSV lacks reads as empty, so without them this is the application alone.
    $groups = @($Rows | Group-Object { '{0}|{1}|{2}' -f $_.Application, $_.ProcessID, $_.SwapChainAddress } | Sort-Object Count -Descending)
    $app = { param($g) [string]$g.Group[0].Application }
    if ($Process) {
        $asked = @($groups | Where-Object { $a = & $app $_; $a -eq $Process -or $a -eq "$Process.exe" })
        if ($asked.Count -eq 0) { return @{ Rows = @(); How = '' } }
        return @{ Rows = @($asked[0].Group); How = 'Pedido' }
    }
    $games = @($groups | Where-Object { $script:NotGames -notcontains (& $app $_) })
    if ($games.Count -eq 0) { return @{ Rows = @(); How = '' } }
    # In front more than half of the time. A Store game's window belongs to
    # ApplicationFrameHost, which is not in the list of games: then it says nothing.
    $seen = 0
    foreach ($n in $Foreground.Values) { $seen += [int]$n }
    foreach ($id in $Foreground.Keys) {
        if (2 * [int]$Foreground[$id] -le $seen) { continue }
        $front = @($games | Where-Object { [string]$_.Group[0].ProcessID -eq [string]$id })
        if ($front.Count -gt 0) { return @{ Rows = @($front[0].Group); How = 'Delante' } }
    }
    $known = @($games | Where-Object { $Library -contains (& $app $_) })
    if ($known.Count -gt 0) { return @{ Rows = @($known[0].Group); How = 'Biblioteca' } }
    @{ Rows = @($games[0].Group); How = 'Mayor' }
}

function Select-JuicerGameRows {
    param([object[]]$Rows, [string]$Process, [hashtable]$Foreground = @{}, [string[]]$Library = @())
    (Find-JuicerGameRows $Rows $Process $Foreground $Library).Rows
}

function Get-JuicerPercentile {
    param([double[]]$Sorted, [double]$Q)
    if ($Sorted.Count -eq 0) { return 0 }
    $Sorted[[Math]::Max(0, [Math]::Min($Sorted.Count - 1, [int][Math]::Ceiling($Q * $Sorted.Count) - 1))]
}

# Numbers for one game's frames. Lows are the FPS at the 99th and 99.9th
# percentile frame time: the slowest 1 % and 0.1 % of frames, which is what
# a stutter feels like. A stutter is a frame that takes twice the median and
# at least 8 ms more.
#
# And how even the pace is, which is what the frame pacer is judged by:
# Steady, the share of frames within 4 % (at least 0.3 ms) of the median;
# JitterMs, how much one frame time differs from the next, on average;
# WorkMs95, the 95th percentile of the time the processor or the graphics
# card was actually busy on a frame (the rest of the frame time is the cap
# waiting), so under a cap it tells how much faster the game could go; and
# AnimErrorMs, how far the motion shown strays from the time it took.
#
# And latency, which a cap can lower or raise: InputLatency, the median time
# from a keyboard or mouse event to the frame that shows it reaching the
# screen (PresentMon's AllInputToPhotonLatency, measured in software);
# LatencyP95, the slow end of start-of-frame-to-display; GpuMs95, the 95th
# percentile of GPU busy time; and QueueMs, how long a frame waited after the
# processor was done with it before the graphics card started on it, the
# median of GPULatency − CPUBusy: the render queue, which is pure latency.
#
# A frame made by frame generation has no frame time of its own (0), so every number
# here is of the frames the game computes, and Generated is the share of all the frames
# shown that were made in between. PresentMon can only tell XeSS's and AMD's (AFMF):
# those of DLSS and FSR look like any other frame.
function Measure-JuicerFrames {
    param([object[]]$Rows)
    $rows = @($Rows)
    if ($rows.Count -lt 20) { return $null }
    $cols = @($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
    $ftCol = Get-JuicerFrameColumn $cols 'FrameTime', 'MsBetweenAppStart', 'MsBetweenPresents'
    if (-not $ftCol) { return $null }
    $gpuCol = Get-JuicerFrameColumn $cols 'GPUBusy', 'MsGPUBusy'
    $latCol = Get-JuicerFrameColumn $cols 'DisplayLatency', 'MsDisplayLatency', 'MsUntilDisplayed'
    $cpuCol = Get-JuicerFrameColumn $cols 'CPUBusy', 'MsCPUBusy'
    $animCol = Get-JuicerFrameColumn $cols 'AnimationError', 'MsAnimationError'
    $inputCol = Get-JuicerFrameColumn $cols 'AllInputToPhotonLatency', 'MsAllInputToPhotonLatency'
    $gpuLatCol = Get-JuicerFrameColumn $cols 'GPULatency', 'MsGPULatency'
    $typeCol = Get-JuicerFrameColumn $cols 'FrameType'
    $work = New-Object System.Collections.Generic.List[double]
    $anim = New-Object System.Collections.Generic.List[double]
    $gpuMs = New-Object System.Collections.Generic.List[double]
    $inputLat = New-Object System.Collections.Generic.List[double]
    $queue = New-Object System.Collections.Generic.List[double]
    $cpuMs = New-Object System.Collections.Generic.List[double]

    $ft = New-Object System.Collections.Generic.List[double]
    $gpuBound = 0; $gpuKnown = 0; $tearing = 0; $vsync = 0; $generated = 0; $typed = 0; $composed = 0; $direct = 0; $modeKnown = 0
    $latency = New-Object System.Collections.Generic.List[double]
    $modes = @{}
    foreach ($r in $rows) {
        # Before leaving out the rows without a time: those are precisely the generated ones.
        if ($typeCol) {
            $kind = [string]$r.$typeCol
            if ($kind) { $typed++; if ($kind -notin 'Application', 'NotSet', 'Repeated', 'NA') { $generated++ } }
        }
        $t = ConvertTo-JuicerNumber $r.$ftCol
        if ($null -eq $t -or $t -le 0) { continue }
        $ft.Add($t)
        $g = $null
        if ($gpuCol) {
            $g = ConvertTo-JuicerNumber $r.$gpuCol
            if ($null -ne $g) { $gpuKnown++; $gpuMs.Add($g); if ($g -ge 0.85 * $t) { $gpuBound++ } }
        }
        $c = if ($cpuCol) { ConvertTo-JuicerNumber $r.$cpuCol }
        if ($null -ne $c) { $cpuMs.Add($c) }
        if ($null -ne $c -and $null -ne $g) { $work.Add([Math]::Max($c, $g)) }
        if ($gpuLatCol -and $null -ne $c) {
            $gl = ConvertTo-JuicerNumber $r.$gpuLatCol
            if ($null -ne $gl) { $queue.Add([Math]::Max(0, $gl - $c)) }
        }
        # NA on frames without input, which are most.
        if ($inputCol) { $il = ConvertTo-JuicerNumber $r.$inputCol; if ($null -ne $il -and $il -gt 0) { $inputLat.Add($il) } }
        if ($animCol) { $a = ConvertTo-JuicerNumber $r.$animCol; if ($null -ne $a) { $anim.Add([Math]::Abs($a)) } }
        if ($latCol) {
            $l = ConvertTo-JuicerNumber $r.$latCol
            # PresentMon's default columns only time from Present() to the screen; the start of
            # the frame is CPUBusy earlier (what --v2_metrics calls DisplayLatency).
            if ($null -ne $l -and $l -gt 0 -and $latCol -eq 'MsUntilDisplayed' -and $null -ne $c) { $l += $c }
            if ($null -ne $l -and $l -gt 0) { $latency.Add($l) }
        }

        if ([string]$r.AllowsTearing -eq '1') { $tearing++ }
        if ((ConvertTo-JuicerNumber $r.SyncInterval) -ge 1) { $vsync++ }
        $m = [string]$r.PresentMode
        if ($m) {
            $modes[$m] = 1 + [int]$modes[$m]
            $modeKnown++
            # Composed: the desktop puts the frame on screen itself, which is where VRR does not act.
            if ($m -like 'Composed*') { $composed++ } elseif ($m -like 'Hardware*') { $direct++ }
        }
    }
    $n = $ft.Count
    if ($n -lt 20) { return $null }
    $sorted = [double[]]($ft.ToArray() | Sort-Object)
    $total = 0.0; foreach ($t in $ft) { $total += $t }
    $median = Get-JuicerPercentile $sorted 0.5
    $stutters = 0
    foreach ($t in $ft) { if ($t -ge 2 * $median -and $t -ge $median + 8) { $stutters++ } }
    $p90 = Get-JuicerPercentile $sorted 0.9
    $p95 = Get-JuicerPercentile $sorted 0.95
    $tol = [Math]::Max(0.3, 0.04 * $median)
    $steady = 0; $jitter = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        if ([Math]::Abs($ft[$i] - $median) -le $tol) { $steady++ }
        if ($i -gt 0) { $jitter += [Math]::Abs($ft[$i] - $ft[$i - 1]) }
    }
    $workP95 = if ($work.Count -ge 20) { Get-JuicerPercentile ([double[]]($work.ToArray() | Sort-Object)) 0.95 } else { $null }
    $pick = {
        param($List, [double]$Q, [int]$Min = 20)
        if ($List.Count -lt $Min) { return $null }
        [Math]::Round((Get-JuicerPercentile ([double[]]($List.ToArray() | Sort-Object)) $Q), 2)
    }
    $p99 = Get-JuicerPercentile $sorted 0.99
    $p999 = Get-JuicerPercentile $sorted 0.999
    $mode = if ($modes.Count -gt 0) { @($modes.GetEnumerator() | Sort-Object Value -Descending)[0].Key } else { '' }
    # For the chart: at most 240 points, each the slowest frame of its
    # stretch, so that no spike is averaged away.
    $buckets = [Math]::Min(240, $n)
    $series = New-Object 'double[]' $buckets
    for ($b = 0; $b -lt $buckets; $b++) {
        $from = [int][Math]::Floor($b * $n / $buckets); $to = [int][Math]::Floor(($b + 1) * $n / $buckets)
        $top = 0.0
        for ($i = $from; $i -lt [Math]::Max($to, $from + 1); $i++) { if ($ft[$i] -gt $top) { $top = $ft[$i] } }
        $series[$b] = [Math]::Round($top, 2)
    }
    $res = @{
        Series = $series
        Application = [string]$rows[0].Application; Frames = $n; Seconds = [Math]::Round($total / 1000, 1)
        AvgFps = [Math]::Round(1000 * $n / $total, 1); Low1 = [Math]::Round(1000 / $p99, 1); Low01 = [Math]::Round(1000 / $p999, 1); Fps90 = [Math]::Round(1000 / $p90, 1)
        MedianMs = [Math]::Round($median, 2); P95Ms = [Math]::Round($p95, 2); P99Ms = [Math]::Round($p99, 2); Stutters = $stutters
        Fps95 = [Math]::Round(1000 / $p95, 1); Steady = [Math]::Round(100 * $steady / $n); JitterMs = [Math]::Round($jitter / ($n - 1), 2)
        WorkMs95 = $(if ($null -ne $workP95) { [Math]::Round($workP95, 2) } else { $null })
        GpuMs95 = (& $pick $gpuMs 0.95); QueueMs = (& $pick $queue 0.5); InputLatency = (& $pick $inputLat 0.5 10); LatencyP95 = (& $pick $latency 0.95)
        AnimErrorMs = $(if ($anim.Count -gt 0) { $s = 0.0; foreach ($a in $anim) { $s += $a }; [Math]::Round($s / $anim.Count, 2) } else { $null })
        CpuMs95 = (& $pick $cpuMs 0.95)
        GpuBound = $(if ($gpuKnown -gt 0) { [Math]::Round(100 * $gpuBound / $gpuKnown) } else { $null })
        Latency = $(if ($latency.Count -gt 0) { $s = 0.0; foreach ($l in $latency) { $s += $l }; [Math]::Round($s / $latency.Count, 1) } else { $null })
        Tearing = [Math]::Round(100 * $tearing / $n); VSync = [Math]::Round(100 * $vsync / $n); Generated = $(if ($typed -gt 0) { [Math]::Round(100 * $generated / $typed) } else { 0 })
        PresentMode = $mode
        ComposedPct = $(if ($modeKnown -gt 0) { [Math]::Round(100 * $composed / $modeKnown) } else { $null })
        DirectPct = $(if ($modeKnown -gt 0) { [Math]::Round(100 * $direct / $modeKnown) } else { $null })
    }
    $res.Limit = Get-JuicerFrameLimit $res
    $res
}

# What sets the frame rate, from a measurement: CPU, GPU, Ritmo (the cap, or
# the game's own limiter, is what holds the frames and the PC has room to
# spare) or '' (mixed, or not enough data). A cap makes the card idle part of
# every frame, so «the GPU is not at its limit» says nothing about the
# processor: the busier of the two has to fill most of the frame time (85 %,
# the 95th percentile of frames) before either is called the limit.
# Without that figure (an old measurement, a CSV without both busy columns) it
# goes by the share of frames with the card busy, as before. A few heavy frames are
# enough to reach that 85 %: with the game holding its cap, they do not make the processor the limit.
function Get-JuicerFrameLimit {
    param([hashtable]$Result)
    if (-not $Result) { return '' }
    $ft = if ($Result.MedianMs -gt 0) { [double]$Result.MedianMs } elseif ($Result.AvgFps -gt 0) { 1000 / [double]$Result.AvgFps } else { 0 }
    if ($ft -gt 0 -and $null -ne $Result.WorkMs95 -and $Result.WorkMs95 -gt 0 -and $Result.Generated -lt 30 -and $Result.WorkMs95 -lt 0.85 * $ft) { return 'Ritmo' }
    if ($null -eq $Result.GpuBound) { return '' }
    if ($Result.GpuBound -ge 80) { return 'GPU' }
    if ($Result.GpuBound -lt 50 -and -not ([double]$Result.Cap -gt 0 -and $Result.AvgFps -ge 0.97 * $Result.Cap)) { return 'CPU' }
    ''
}

# Processes, other than the game, that used CPU while it ran: two snapshots
# of total processor time, as a share of the whole processor. With Paths, also
# where each program is (slower: it opens every process).
function Get-JuicerProcessCpu {
    param([switch]$Paths)
    @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
            $cpu = $null
            try { $cpu = $_.TotalProcessorTime.TotalSeconds } catch { Write-Verbose "Sin tiempo de CPU de $($_.Name)" }
            if ($null -ne $cpu) {
                $o = @{ Id = $_.Id; Name = $_.Name; Cpu = $cpu }
                if ($Paths) { try { $o.Path = [string]$_.Path } catch { $o.Path = '' } }
                $o
            }
        })
}

# What used at least Min % of the processor, the most first: @{ Name; Pct; Count; Id }.
# Added up by program before looking at Min: a browser is twenty processes of 1 % each.
# svchost goes one by one instead, because each is a different part of Windows (Id says
# which). A process that started while measuring counts from zero. GameDir, the game's own
# folder: its helpers (crash reporter, anti-cheat) are the game, not something to close.
function Get-JuicerCpuHogs {
    param([object[]]$Before, [object[]]$After, [double]$Seconds, [int]$Threads, [string]$Game = '', [double]$Min = 3, [string]$GameDir = '')
    if ($Seconds -le 0 -or $Threads -le 0 -or @($Before).Count -eq 0) { return @() }
    $was = @{}
    foreach ($p in $Before) { $was[[int]$p.Id] = $p }
    $skip = @('Idle', 'System', 'Registry', 'Memory Compression', 'dwm', 'audiodg', 'PresentMon', ($Game -replace '\.exe$', ''))
    $sum = @{}
    foreach ($p in $After) {
        if ($skip -contains $p.Name -or $p.Name -like 'PresentMon*') { continue }
        if ($GameDir -and $p.Path -and ([string]$p.Path).StartsWith($GameDir.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
        $b = $was[[int]$p.Id]
        # Another program with a number that was reused, or the same one started again (less time than
        # before): not the process of the first snapshot either.
        $from = if ($b -and $b.Name -eq $p.Name -and $p.Cpu -ge $b.Cpu) { [double]$b.Cpu } else { 0.0 }
        $key = if ($p.Name -eq 'svchost') { "svchost|$($p.Id)" } else { [string]$p.Name }
        if (-not $sum.ContainsKey($key)) { $sum[$key] = @{ Name = [string]$p.Name; Cpu = 0.0; Count = 0; Id = [int]$p.Id } }
        $sum[$key].Cpu += [double]$p.Cpu - $from
        $sum[$key].Count++
    }
    $out = foreach ($s in $sum.Values) {
        $pct = 100 * $s.Cpu / ($Seconds * $Threads)
        if ($pct -ge $Min) { @{ Name = $s.Name; Pct = [Math]::Round($pct, 1); Count = $s.Count; Id = $s.Id } }
    }
    @($out | Sort-Object { $_.Pct } -Descending)
}

# Gives each svchost in the list the services it runs («Windows Update»): on its own the
# name says nothing. Only asked when there is one; without an answer it stays as it is.
function Add-JuicerHogServices {
    param([object[]]$Hogs)
    foreach ($h in @($Hogs | Where-Object { $_ -and $_.Name -eq 'svchost' -and $_.Id })) {
        try {
            $names = @(Get-CimInstance Win32_Service -Filter "ProcessId=$([int]$h.Id)" -ErrorAction Stop | ForEach-Object { [string]$_.DisplayName } | Where-Object { $_ })
            if ($names.Count -gt 0) { $h.Services = (@($names | Select-Object -First 2) -join ', ') + $(if ($names.Count -gt 2) { '…' } else { '' }) }
        } catch {
            Write-Verbose "Sin los servicios de svchost $($h.Id): $_"
        }
    }
}

# «chrome (20 procesos)», «Windows Update (svchost)»: what to call one of Get-JuicerCpuHogs' entries.
# A measurement saved before Count was kept has only its name.
function Format-JuicerCpuHog {
    param($Hog)
    if ($Hog.Services) { return "$($Hog.Services) ($($Hog.Name))" }
    # By its key: «.Count» of a table without one is how many keys it has.
    $n = if ($Hog -is [System.Collections.IDictionary]) { [int]$Hog['Count'] } else { [int]$Hog.Count }
    if ($n -gt 1) { return "$($Hog.Name) ($n procesos)" }
    [string]$Hog.Name
}

# The folder that holds a game, from its .exe: the one above «Binaries\Win64» and the like.
# '' when that is no folder of its own (Program Files, the root of a drive).
function Get-JuicerGameFolder {
    param([string]$Path)
    if (-not $Path -or $Path -notmatch '\\') { return '' }
    $dir = (Split-Path -Parent $Path) -replace '(?i)\\(?:Binaries|bin)(?:\\[^\\]+)?$', '' -replace '(?i)\\(?:x64|Win64)$', ''
    if (Test-JuicerBroadFolder $dir) { return '' }
    $dir
}

# --- Which window is in front, and which graphics card the game uses ----------

# What only Windows' own functions tell: the process whose window is in front, and the
# graphics cards by the number (LUID) the performance counters call them. Compiled the
# first time it is needed.
function Initialize-JuicerFrameTools {
    if ('WinJuicer.FrameTools' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
// Fields that only Windows fills in: Windows PowerShell takes that warning for an error.
#pragma warning disable 169, 649
namespace WinJuicer {
    public class GpuAdapter { public string Name; public string Luid; public double Memory; }

    public static class FrameTools {
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
        [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IDXGIFactory1 factory);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct AdapterDesc {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
            public uint VendorId, DeviceId, SubSysId, Revision;
            public UIntPtr DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
            public uint LuidLow;
            public int LuidHigh;
            public uint Flags;
        }

        // Only the order of the methods matters: the ones that are never called keep their place.
        [ComImport, Guid("29038f61-3839-4626-91fd-086879011a05"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IDXGIAdapter1 {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent();
            void EnumOutputs(); void GetDesc(); void CheckInterfaceSupport();
            [PreserveSig] int GetDesc1(out AdapterDesc desc);
        }

        [ComImport, Guid("770aae78-f26f-4dba-a829-253c83d1b387"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IDXGIFactory1 {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent();
            void EnumAdapters(); void MakeWindowAssociation(); void GetWindowAssociation(); void CreateSwapChain(); void CreateSoftwareAdapter();
            [PreserveSig] int EnumAdapters1(uint index, out IDXGIAdapter1 adapter);
        }

        public static int ForegroundPid() {
            IntPtr window = GetForegroundWindow();
            if (window == IntPtr.Zero) return 0;
            uint id;
            GetWindowThreadProcessId(window, out id);
            return (int)id;
        }

        public static GpuAdapter[] Adapters() {
            var list = new List<GpuAdapter>();
            var iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
            IDXGIFactory1 factory;
            if (CreateDXGIFactory1(ref iid, out factory) < 0) return list.ToArray();
            try {
                for (uint i = 0; i < 16; i++) {
                    IDXGIAdapter1 adapter;
                    if (factory.EnumAdapters1(i, out adapter) != 0) break;
                    try {
                        AdapterDesc d;
                        // 2: drawn by the processor («Microsoft Basic Render Driver»).
                        if (adapter.GetDesc1(out d) < 0 || (d.Flags & 2) != 0) continue;
                        var a = new GpuAdapter();
                        a.Name = d.Description;
                        a.Luid = String.Format("0x{0:X8}_0x{1:X8}", d.LuidHigh, d.LuidLow);
                        a.Memory = (double)d.DedicatedVideoMemory.ToUInt64();
                        list.Add(a);
                    } finally { Marshal.ReleaseComObject(adapter); }
                }
            } finally { Marshal.ReleaseComObject(factory); }
            return list.ToArray();
        }
    }
}
'@
}

function Get-WinForegroundPid {
    Initialize-JuicerFrameTools
    [WinJuicer.FrameTools]::ForegroundPid()
}

# @{ Name; Luid; Memory } of each graphics card, Memory being its own, in bytes.
function Get-WinGpuAdapters {
    Initialize-JuicerFrameTools
    @([WinJuicer.FrameTools]::Adapters() | ForEach-Object { @{ Name = ([string]$_.Name).Trim(); Luid = $_.Luid; Memory = $_.Memory } })
}

# What each process uses of the 3D part of each card right now, @{ Name; Pct }: what Task
# Manager shows. Slow to ask, so only a few times.
function Get-WinGpuEngines {
    @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -Filter "Name LIKE '%engtype[_]3D'" -ErrorAction Stop |
            ForEach-Object { @{ Name = [string]$_.Name; Pct = [double]$_.UtilizationPercentage } })
}

# The dedicated memory in use on each card, @{ Name; Bytes }.
function Get-WinGpuMemory {
    @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction Stop |
            ForEach-Object { @{ Name = [string]$_.Name; Bytes = [double]$_.DedicatedUsage } })
}

# «pid_1234_luid_0x00000000_0x0000D1A2_phys_0_eng_0_engtype_3D»: whose it is, on which card and
# which part of it. Null for anything else.
function ConvertFrom-JuicerGpuEngineName {
    param([string]$Name)
    if ($Name -notmatch '^pid_(\d+)_luid_(0x[0-9a-f]+_0x[0-9a-f]+)_phys_\d+_eng_\d+_engtype_(.+)$') { return $null }
    @{ Pid = [int]$Matches[1]; Luid = $Matches[2]; Type = $Matches[3] }
}

# The card (LUID) a process draws on, from the samples of all of them; '' without a clear answer.
# Only its own 3D use counts: with two cards, the integrated one always shows some from the
# desktop, and copies the finished frames. The use has to be real, and 80 % on one card.
function Select-JuicerGameLuid {
    param([object[]]$Samples, [int]$ProcessId)
    $use = @{}
    $total = 0.0
    foreach ($s in $Samples) {
        $n = ConvertFrom-JuicerGpuEngineName ([string]$s.Name)
        if (-not $n -or $n.Pid -ne $ProcessId -or $n.Type -ne '3D') { continue }
        $use[$n.Luid] = [double]$s.Pct + $(if ($use.ContainsKey($n.Luid)) { $use[$n.Luid] } else { 0.0 })
        $total += [double]$s.Pct
    }
    if ($total -lt 10) { return '' }
    foreach ($luid in $use.Keys) { if ($use[$luid] -ge 0.8 * $total) { return [string]$luid } }
    ''
}

# Whether the counters have anything to tell on this PC, to ask no more than needed:
# Engines, with two cards and one of them dedicated (which one does the game use?), and
# Memory, when there is no nvidia-smi to say how full the card's is.
function Get-JuicerGpuWatch {
    param([object[]]$Adapters, [bool]$HasSmi)
    $real = @($Adapters | Where-Object { $_ -and $_.Name -notmatch $script:VirtualGpuPattern })
    $dedicated = @($real | Where-Object { (Get-JuicerGpuTraits $_.Name).Discrete })
    @{ Engines = ($real.Count -ge 2 -and $dedicated.Count -ge 1); Memory = (-not $HasSmi -and $dedicated.Count -ge 1) }
}

# What the samples say about the card the game used: @{ Used; Better; VramUsedPct }. Better is the
# dedicated card when the game was on the integrated one, else ''. An integrated card has no
# memory of its own to fill. Everything empty when it cannot be told.
function Get-JuicerGameGpu {
    param([object[]]$Adapters, [object[]]$Engines, [object[]]$Memory, [int]$ProcessId)
    $out = @{ Used = ''; Better = ''; VramUsedPct = $null }
    $real = @($Adapters | Where-Object { $_ -and $_.Name -notmatch $script:VirtualGpuPattern })
    $luid = if ($real.Count -eq 1) { [string]$real[0].Luid } else { Select-JuicerGameLuid $Engines $ProcessId }
    $card = @($real | Where-Object { $luid -and $_.Luid -eq $luid }) | Select-Object -First 1
    if (-not $card) { return $out }
    $out.Used = [string]$card.Name
    if (-not (Get-JuicerGpuTraits $card.Name).Discrete) {
        $dedicated = @($real | Where-Object { (Get-JuicerGpuTraits $_.Name).Discrete } | Sort-Object { [double]$_.Memory } -Descending)
        if ($dedicated.Count -gt 0) { $out.Better = [string]$dedicated[0].Name }
        return $out
    }
    $used = @($Memory | Where-Object { $_ -and [string]$_.Name -like "luid_${luid}_*" } | ForEach-Object { [double]$_.Bytes })
    if ($used.Count -gt 0 -and [double]$card.Memory -gt 0) {
        $out.VramUsedPct = [Math]::Round(100 * ($used | Measure-Object -Maximum).Maximum / [double]$card.Memory, 1)
    }
    $out
}

# What nvidia-smi is asked each second while the game runs: temperature,
# utilization, graphics clock, then memory used and total (MiB), power draw (W)
# and the bitmask of why the clocks are held down. The last four are newer
# columns; a line with only the first three still reads.
$script:GpuQuery = 'temperature.gpu,utilization.gpu,clocks.gr,memory.used,memory.total,power.draw,clocks_throttle_reasons.active'

# The bits of «clocks_throttle_reasons.active» that are a real slowdown, with
# what to call each (a list of pairs: an ordered table would take the number
# as a position). Idle (0x1), application clocks (0x2) and display clocks
# (0x100) are the card resting or set that way on purpose, not a limit; the
# software power cap (0x4) is a card at its power limit, which at full load is
# normal, so it is reported apart (PowerLimited) and does not count as throttled.
$script:ThrottleBits = @(@(0x8, 'freno por hardware'), @(0x20, 'límite de temperatura'), @(0x40, 'límite de temperatura del hardware'), @(0x80, 'freno de energía'))

# A number from nvidia-smi, which writes «[N/A]» or «[Not Supported]» for what the card does not report.
function ConvertFrom-JuicerSmiNumber {
    param([string]$Text)
    if ($null -eq $Text -or $Text -match '\[|N/A|Not') { return $null }
    $t = $Text.Trim()
    if ($t -match '^0x[0-9a-fA-F]+$') { try { return [double][Convert]::ToInt64($t.Substring(2), 16) } catch { return $null } }
    ConvertTo-JuicerNumber $t
}

# NVIDIA only: temperature, clocks, memory and throttling each second while the game runs.
# Throttled: a real slowdown reason (see ThrottleBits) in at least a fifth of the samples.
function ConvertFrom-JuicerGpuSamples {
    param([string[]]$Lines)
    $s = @(foreach ($l in $Lines) {
            $f = @($l -split ',' | ForEach-Object { $_.Trim() })
            if ($f.Count -lt 3) { continue }
            $t = ConvertFrom-JuicerSmiNumber $f[0]; $u = ConvertFrom-JuicerSmiNumber $f[1]; $c = ConvertFrom-JuicerSmiNumber $f[2]
            if ($null -eq $t -or $null -eq $c) { continue }
            $o = @{ Temp = $t; Util = $u; Clock = $c; VramPct = $null; Power = $null; Reasons = 0 }
            if ($f.Count -ge 5) {
                $used = ConvertFrom-JuicerSmiNumber $f[3]; $total = ConvertFrom-JuicerSmiNumber $f[4]
                if ($null -ne $used -and $null -ne $total -and $total -gt 0) { $o.VramPct = 100 * $used / $total }
            }
            if ($f.Count -ge 6) { $o.Power = ConvertFrom-JuicerSmiNumber $f[5] }
            if ($f.Count -ge 7) { $r = ConvertFrom-JuicerSmiNumber $f[6]; if ($null -ne $r) { $o.Reasons = [int64]$r } }
            $o
        })
    if ($s.Count -lt 3) { return $null }
    $busy = @($s | Where-Object { $_.Util -ge 90 } | ForEach-Object { $_.Clock })
    $vram = @($s | Where-Object { $null -ne $_.VramPct } | ForEach-Object { $_.VramPct })
    $power = @($s | Where-Object { $null -ne $_.Power } | ForEach-Object { $_.Power })
    $why = @()
    $fifth = [Math]::Max(1, [Math]::Ceiling(0.2 * $s.Count))
    foreach ($bit in $script:ThrottleBits) {
        $n = @($s | Where-Object { ($_.Reasons -band [int]$bit[0]) -ne 0 }).Count
        if ($n -ge $fifth) { $why += [string]$bit[1] }
    }
    @{
        MaxTemp = ($s | ForEach-Object { $_.Temp } | Measure-Object -Maximum).Maximum
        # Clocks while the card was flat out: a fall from its peak is a
        # thermal or power limit.
        PeakClock = $(if ($busy.Count -gt 0) { ($busy | Measure-Object -Maximum).Maximum } else { $null })
        LowBusyClock = $(if ($busy.Count -gt 0) { ($busy | Measure-Object -Minimum).Minimum } else { $null })
        VramUsedPct = $(if ($vram.Count -gt 0) { [Math]::Round(($vram | Measure-Object -Maximum).Maximum, 1) } else { $null })
        MaxPowerW = $(if ($power.Count -gt 0) { [Math]::Round(($power | Measure-Object -Maximum).Maximum, 1) } else { $null })
        Throttled = ($why.Count -gt 0)
        PowerLimited = (@($s | Where-Object { ($_.Reasons -band 4) -ne 0 }).Count -ge $fifth)
        ThrottleReason = ($why -join ', ')
    }
}

# --- What it means -----------------------------------------------------------

# «con frame pacer a 171 FPS» or «sin frame pacer» for a saved measurement: a
# comparison between a paced and an unpaced run is not a comparison of the PC.
# Measurements from before the cap was saved say so instead of guessing.
function Format-JuicerPacerState {
    param($Result)
    if ($Result -isnot [hashtable] -or $null -eq $Result.Cap) { return 'sin saber si había frame pacer' }
    if ([int]$Result.Cap -gt 0) { return "con frame pacer a $([int]$Result.Cap) FPS" }
    'sin frame pacer'
}

# Why two measurements of a game do not say whether the PC goes better or worse now ('' when they
# do): another cap, another screen or refresh rate, on battery, or the graphics card throttled. What
# an old measurement did not save cannot be taken as equal.
function Get-JuicerCompareBlocker {
    param($Old, $New)
    $missing = 'la medida anterior no guardó con qué se hizo'
    if ($null -eq $Old.Cap) { return $missing }
    if ([int]$Old.Cap -ne [int]$New.Cap) {
        $cap = { param($r) if ([int]$r.Cap -gt 0) { "a $([int]$r.Cap) FPS" } else { 'sin límite' } }
        return ('antes {0}, ahora {1}' -f (& $cap $Old), (& $cap $New))
    }
    if (-not $Old.Signature) { return $missing }
    if (-not $New.Signature) { return 'esta vez no se pudo leer el monitor' }
    if ([string]$Old.Signature -ne [string]$New.Signature) { return 'ha cambiado el monitor, sus Hz o cómo lo usas' }
    if (-not $Old.Power) { return $missing }
    if ([string]$Old.Power -ne [string]$New.Power) {
        $power = { param($r) if ([string]$r.Power -eq 'DC') { 'con batería' } else { 'enchufado' } }
        return ('antes {0}, ahora {1}' -f (& $power $Old), (& $power $New))
    }
    if ($Old.Throttled) { return 'en la medida anterior la gráfica se frenó' }
    if ($New.Throttled) { return 'en esta medida la gráfica se frenó' }
    ''
}

# The newest earlier measurement of the same game made like this one, or null. History is
# oldest first, without the new one in it.
function Get-JuicerComparableFrameResult {
    param([object[]]$History, [hashtable]$Result)
    $all = @($History | Where-Object { $_ -is [hashtable] -and $_.Application -eq $Result.Application })
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        if (-not (Get-JuicerCompareBlocker $all[$i] $Result)) { return $all[$i] }
    }
    $null
}

# VSyncForced: Win Juicer forces the driver's vertical sync in this game now. NvVrrMode, NVIDIA's G-SYNC
# setting (2, windows too; -1, not known); Build, Windows' (0, not known).
function Get-JuicerFrameFindings {
    param([Parameter(Mandatory)][hashtable]$Result, [hashtable]$Previous, [int]$RefreshHz, [object[]]$Hogs = @(), [hashtable]$Gpu, [string]$Use = '', [switch]$VSyncForced, [int]$NvVrrMode = -1, [int]$Build = 0)
    $area = "Juego: $($Result.Application)"
    # What was measured under a cap says nothing about the PC's limit, and it was saved with the measurement.
    $limit = Get-JuicerFrameLimit $Result
    # An empty list that went through an «if» arrives as null, which would be one program without a name.
    $Hogs = @($Hogs | Where-Object { $_ })
    if ($Hogs.Count -eq 0) { $Hogs = @($Result.Hogs | Where-Object { $_ }) }
    $out = @()
    $out += New-JuicerFinding $area 'Info' ('Media {0:N0} FPS · 1 % bajo {1:N0} · 0,1 % bajo {2:N0}' -f $Result.AvgFps, $Result.Low1, $Result.Low01) ('{0:N0} fotogramas en {1:N0} s. Frametime mediano {2:N1} ms; el 1 % más lento, {3:N1} ms o más.{4}' -f $Result.Frames, $Result.Seconds, $Result.MedianMs, $Result.P99Ms, ($(if ($null -ne $Result.Latency) { " Latencia hasta pantalla: $($Result.Latency) ms de media." } else { '' }) + $(if ($null -ne $Result.InputLatency) { " De ratón o teclado a pantalla: $($Result.InputLatency) ms (mediana)." } else { '' })))

    if ($Previous) {
        $d = if ($Previous.AvgFps -gt 0) { 100 * ($Result.AvgFps - $Previous.AvgFps) / $Previous.AvgFps } else { 0 }
        $dl = if ($Previous.Low1 -gt 0) { 100 * ($Result.Low1 - $Previous.Low1) / $Previous.Low1 } else { 0 }
        $blocker = Get-JuicerCompareBlocker $Previous $Result
        $capChanged = $null -ne $Previous.Cap -and $null -ne $Result.Cap -and [int]$Previous.Cap -ne [int]$Result.Cap
        # Better or worse only between like and like, and beyond what one run differs from the next by
        # chance: the 1 % low moves much more than the average. One up and the other down is neither.
        $sev = 'Info'
        if (-not $blocker) {
            $up = $d -ge 3 -or $dl -ge 10
            $down = $d -le -3 -or $dl -le -10
            if ($up -and -not $down) { $sev = 'Ok' } elseif ($down -and -not $up) { $sev = 'Bajo' }
        }
        $numbers = 'media {0:N0} → {1:N0} FPS ({2:+0;-0} %), 1 % bajo {3:N0} → {4:N0} ({5:+0;-0} %)' -f $Previous.AvgFps, $Result.AvgFps, $d, $Previous.Low1, $Result.Low1, $dl
        # With the time: two measurements on the same day would read the same.
        $when = ([datetime]$Previous.Date).ToString('g')
        $title = if ($capChanged) { "Respecto al ${when}: no es comparable ($blocker)" } elseif ($blocker) { "Respecto al ${when}: $numbers. No es comparable: $blocker" } else { "Respecto al ${when}: $numbers" }
        $detail = ''
        if ($capChanged) { $detail += "Un límite no está para subir la media, sino para que todos los fotogramas duren lo mismo: mira el ritmo. En números: $numbers. " }
        if ($Previous.Latency -and $Result.Latency) { $detail += 'Latencia hasta pantalla: {0} → {1} ms. ' -f $Previous.Latency, $Result.Latency }
        if ($Previous.InputLatency -and $Result.InputLatency) { $detail += 'De ratón o teclado a pantalla: {0} → {1} ms. ' -f $Previous.InputLatency, $Result.InputLatency }
        if ($null -ne $Previous.Steady -and $null -ne $Result.Steady) { $detail += 'Ritmo: {0} → {1} % de los fotogramas en su sitio; de un fotograma al siguiente, {2:N2} → {3:N2} ms. ' -f $Previous.Steady, $Result.Steady, $Previous.JitterMs, $Result.JitterMs }
        if ($null -ne $Previous.QueueMs -and $null -ne $Result.QueueMs) { $detail += 'Cola delante de la gráfica: {0:N1} → {1:N1} ms. ' -f $Previous.QueueMs, $Result.QueueMs }
        $detail += 'Antes, {0}; ahora, {1}. ' -f (Format-JuicerPacerState $Previous), (Format-JuicerPacerState $Result)
        $detail += 'Sólo vale si mediste la misma escena con los mismos ajustes del juego. Para fiarte, repite la misma escena dos o tres veces: menos de un 3 % en la media, o de un 10 % en el 1 % bajo, puede ser casualidad.'
        $out += New-JuicerFinding $area $sev $title $detail
    }

    # Pacing: how far the slow frames are from the average.
    $ratio = if ($Result.AvgFps -gt 0) { $Result.Low1 / $Result.AvgFps } else { 1 }
    $perMin = if ($Result.Seconds -gt 0) { 60 * $Result.Stutters / $Result.Seconds } else { 0 }
    $why = 'Lo habitual: shaders que se compilan la primera vez que ves algo (repite la medida: si mejora, era eso), la VRAM llena (baja la calidad de texturas), el juego en un disco duro, o algo en segundo plano. La RAM sin XMP y un solo módulo también se notan aquí: míralo en el diagnóstico.'
    if ($ratio -lt 0.5 -or $perMin -gt 20) {
        $out += New-JuicerFinding $area 'Alto' ('Frametimes irregulares: {0:N0} tirones por minuto, y el 1 % bajo es el {1:N0} % de la media' -f $perMin, (100 * $ratio)) $why
    } elseif ($ratio -lt 0.65 -or $perMin -gt 5) {
        $out += New-JuicerFinding $area 'Medio' ('Algún tirón: {0:N0} por minuto; el 1 % bajo es el {1:N0} % de la media' -f $perMin, (100 * $ratio)) $why
    } else {
        $out += New-JuicerFinding $area 'Ok' ('Frametimes estables: el 1 % bajo es el {0:N0} % de la media' -f (100 * $ratio))
    }

    # What sets the frame rate.
    $capped = $RefreshHz -gt 0 -and $Result.VSync -ge 50 -and [Math]::Abs($Result.AvgFps - $RefreshHz) -le 0.03 * $RefreshHz
    if ($capped) {
        $out += New-JuicerFinding $area 'Info' "Limitado por la sincronización vertical a $RefreshHz Hz" "Imagen sin cortes, con algo más de latencia. Con G-Sync o FreeSync, mejor VSync en el panel de la gráfica y un límite a $(Get-JuicerVrrPacerCap $RefreshHz) FPS."
    } elseif ($limit -eq 'Ritmo') {
        $out += New-JuicerFinding $area 'Info' 'Limitado por el ritmo, hay margen: ni el procesador ni la gráfica van al límite' ('Lo que marca los fotogramas es el límite de FPS (el frame pacer o el del propio juego), no tu PC: en el 95 % de los fotogramas el trabajo más pesado llega a {0:N2} ms de los {1:N2} ms que dura cada uno. Con un límite puesto la gráfica descansa parte de cada fotograma, y eso no quiere decir que limite el procesador. Para más FPS, sube el límite o quítalo; calibrar el frame pacer lo ajusta a lo que tu PC da.' -f $Result.WorkMs95, $Result.MedianMs)
    } elseif ($limit -eq 'GPU') {
        $out += New-JuicerFinding $area 'Info' "La gráfica es el límite: va al máximo en el $($Result.GpuBound) % de los fotogramas" 'Para más FPS, la calidad gráfica o la resolución: DLSS, FSR o XeSS en modo calidad suelen dar un 30-50 % más. Ningún ajuste de Windows sube eso.'
    } elseif ($limit -eq 'CPU') {
        $names = if (@($Hogs).Count -gt 0) { ' Mientras jugabas, en segundo plano: ' + ((@($Hogs) | Select-Object -First 4 | ForEach-Object { '{0} {1} %' -f (Format-JuicerCpuHog $_), $_.Pct }) -join ', ') + '.' } else { '' }
        $out += New-JuicerFinding $area 'Medio' "El procesador es el límite: la gráfica espera en el $(100 - $Result.GpuBound) % de los fotogramas" ("Bajar gráficos no dará más FPS (subirlos sale gratis). Lo que ayuda: cerrar lo que gaste CPU, la RAM con su XMP/EXPO, el plan de energía y, si el juego lo tiene, un límite de FPS por debajo de lo que alcanza para que los frametimes no oscilen.$names")
    }

    switch -Wildcard ($Result.PresentMode) {
        'Composed: Copy*' {
            $out += New-JuicerFinding $area 'Medio' "El juego se muestra copiando a través del escritorio ($($Result.PresentMode))" $(if ($Build -gt 0 -and $Build -lt 22621) { 'Es el modo más lento y con más latencia. Pon el juego en pantalla completa.' } else { 'Es el modo más lento y con más latencia. Activa «Optimizaciones para juegos en ventana» (Ajustes > Juegos; vale con DirectX 10 y 11) o pon el juego en pantalla completa.' })
        }
        'Composed: Flip' {
            $out += New-JuicerFinding $area 'Bajo' 'El escritorio compone cada fotograma del juego' 'Suele ser una ventana normal o algo encima del juego (un overlay, otra ventana). En pantalla completa o ventana sin bordes a pantalla completa, sin superposiciones, pasa a «Independent Flip», con menos latencia.'
        }
        'Hardware*' {
            $out += New-JuicerFinding $area 'Ok' 'Presentación directa a la pantalla (sin pasar por el compositor)'
        }
    }

    if ($RefreshHz -gt 0 -and -not $capped -and $Result.AvgFps -gt 1.05 * $RefreshHz -and $Result.Tearing -ge 50) {
        $out += New-JuicerFinding $area 'Info' ('Pasa de los {0} Hz de tu pantalla ({1:N0} FPS)' -f $RefreshHz, $Result.AvgFps) ('Con G-Sync o FreeSync, un límite a {0} FPS (en el juego, en el panel de NVIDIA o AMD, o con RTSS) da frametimes más planos y menos latencia que dejarlo libre. Sin VRR, más FPS sí reduce la latencia, a costa de cortes en la imagen.' -f (Get-JuicerVrrPacerCap $RefreshHz))
    }
    # Variable refresh acts on the frames that reach the screen without the desktop in between, or, with
    # G-SYNC set to windows as well, on those too: how the frames arrive cannot tell for sure. And a
    # sync interval of 1 or more (the game's own V-Sync) holds each frame for the next refresh.
    if ($Use -in 'VRR', 'EstroboSync' -and $NvVrrMode -ne 2 -and $null -ne $Result.DirectPct -and $Result.DirectPct -lt 50) {
        $out += New-JuicerFinding $area 'Medio' ('Puede que el VRR no esté actuando en este juego: el {0} % de los fotogramas pasa por el escritorio ({1})' -f (100 - $Result.DirectPct), $Result.PresentMode) 'Lo seguro es que el juego presente directo a la pantalla: pon pantalla completa exclusiva en sus opciones. Con NVIDIA también vale el panel: «Configurar G-SYNC» > «Activar para el modo ventana y pantalla completa». Si ves cortes o tirones, puede ser por esto.'
    }
    if ($Use -in 'VRR', 'EstroboSync' -and $RefreshHz -gt 0 -and -not $capped -and $Result.VSync -ge 50 -and $Result.AvgFps -lt $RefreshHz) {
        $out += New-JuicerFinding $area 'Medio' ('La V-Sync del propio juego está activa con VRR (el {0} % de los fotogramas) y vas por debajo de los {1} Hz' -f $Result.VSync, $RefreshHz) ('Desactiva la V-Sync del propio juego: con G-SYNC o FreeSync cada fotograma que no llega a tiempo se queda esperando al siguiente refresco, que es latencia y tirones. ' + $(if ($VSyncForced) { 'La del driver, que Win Juicer fuerza en el perfil del juego, ya tapa los cortes sin esa espera.' } else { 'Para tapar los cortes sin esa espera, activa la del panel de tu gráfica y pon un límite de FPS por debajo de los Hz.' }))
    }
    if ($Result.Generated -ge 30) {
        # All of them generated cannot be: the game computes at least one of each few.
        $seen = $Result.AvgFps / (1 - [Math]::Min(95, $Result.Generated) / 100)
        $out += New-JuicerFinding $area 'Info' "Generación de fotogramas activa ($($Result.Generated) % de los que se ven son generados)" ('El juego calcula {0:N0} FPS; en pantalla se ven unos {1:N0} contando los generados. El ratón responde al ritmo de los que calcula el juego, y las cifras de esta medida son de esos.' -f $Result.AvgFps, $seen)
    } elseif ($Result.FgPossible) {
        # DLSS and FSR frame generation look like any other frame to PresentMon.
        $out += New-JuicerFinding $area 'Info' "Este juego puede usar generación de fotogramas ($($Result.FgPossible))" 'Si la tienes activada, estas cifras la incluyen: PresentMon no la distingue. Para comparar, mide siempre con ella igual.'
    }

    if ($Result.GpuBetter) {
        $out += New-JuicerFinding $area 'Medio' "Este juego está usando la gráfica integrada ($($Result.GpuUsed)), no la $($Result.GpuBetter)" 'La integrada suele dar varias veces menos FPS. En la página del juego activa «Usar siempre la gráfica potente», cierra el juego y vuelve a abrirlo. Si ya lo estaba, puede que el juego la elija en sus propias opciones, o que el monitor esté conectado a la salida de la placa base en vez de a la de la gráfica.'
    }
    if ([string]$Result.Power -eq 'DC') {
        $out += New-JuicerFinding $area 'Info' 'Medido con la batería' 'Sin enchufar, un portátil suele recortar el procesador y la gráfica: esta medida no dice de lo que es capaz, y no se usa para recomendar un ritmo. Repítela con el cargador puesto.'
    }

    if ($Gpu) {
        if ($Gpu.MaxTemp -ge 85) {
            $out += New-JuicerFinding $area 'Medio' "La gráfica llegó a $($Gpu.MaxTemp) °C" 'A esas temperaturas baja frecuencia para protegerse. Limpia el polvo, revisa la curva de ventiladores o sube el flujo de aire de la caja.'
        }
        if ($Gpu.LowBusyClock -and $Gpu.PeakClock -gt 0 -and $Gpu.LowBusyClock -lt 0.8 * $Gpu.PeakClock) {
            $out += New-JuicerFinding $area 'Bajo' ('La gráfica bajó a {0:N0} MHz estando al máximo (llegó a {1:N0} MHz)' -f $Gpu.LowBusyClock, $Gpu.PeakClock) 'Es su límite de temperatura o de potencia. Si coincide con tirones, es por eso.'
        }
    }
    $throttled = if ($Gpu -and $null -ne $Gpu.Throttled) { [bool]$Gpu.Throttled } else { [bool]$Result.Throttled }
    $throttleWhy = if ($Gpu -and $Gpu.ThrottleReason) { [string]$Gpu.ThrottleReason } else { [string]$Result.ThrottleReason }
    if ($throttled) {
        $out += New-JuicerFinding $area 'Medio' ('La gráfica se frenó durante la medida{0}' -f $(if ($throttleWhy) { ": $throttleWhy" } else { '' })) 'Mientras jugabas la gráfica bajó sus frecuencias para protegerse (temperatura o potencia). Esta medida no es de lo que tu PC da en frío: repítela con el equipo en régimen, y si vuelve a salir, limpia el polvo, mejora el flujo de aire o la curva de ventiladores. Mientras sea así, Win Juicer no guarda una calibración a la baja.'
    }
    $vram = if ($Gpu -and $null -ne $Gpu.VramUsedPct) { $Gpu.VramUsedPct } else { $Result.VramUsedPct }
    if ($null -ne $vram -and $vram -ge 95) {
        $out += New-JuicerFinding $area 'Medio' ('VRAM llena: la gráfica usó el {0:N0} % de su memoria' -f $vram) 'Con la memoria de vídeo al límite, Windows pasa texturas a la RAM del sistema y aparecen tirones y caídas de FPS que ningún límite arregla. Baja la calidad de texturas (o la resolución, o el modo de DLSS/FSR hacia más agresivo) hasta dejarle un 10 % libre.'
    }
    if (@($Hogs).Count -gt 0 -and $limit -ne 'CPU') {
        $out += New-JuicerFinding $area 'Bajo' ('En segundo plano mientras jugabas: ' + ((@($Hogs) | Select-Object -First 4 | ForEach-Object { '{0} {1} %' -f (Format-JuicerCpuHog $_), $_.Pct }) -join ', ')) 'Porcentaje de todo el procesador. Si es un navegador o un lanzador, ciérralo antes de jugar; si es MsMpEng (Defender) o TiWorker (Windows Update), estaban trabajando justo entonces.'
    }
    $out
}

# The frame times of a measurement as a chart: the GUI draws it, the console
# prints it as a line of blocks. TargetMs, the frame pacer's, if it has one.
function New-JuicerFrameChartFinding {
    param([hashtable]$Result, [double[]]$Series, [double]$TargetMs = 0)
    if (@($Series).Count -lt 2) { return }
    $max = ($Series | Measure-Object -Maximum).Maximum
    $what = if ($TargetMs -gt 0) { 'la línea discontinua es el objetivo del frame pacer ({0:N2} ms)' -f $TargetMs } else { 'la línea discontinua es el frametime mediano ({0:N2} ms)' -f $Result.MedianMs }
    $f = New-JuicerFinding "Juego: $($Result.Application)" 'Info' 'Frametimes de la medida' ('De izquierda a derecha, toda la medida; cada punto es el fotograma más lento de su tramo, para que ningún pico se pierda. Arriba, {0:N1} ms; {1}. Una línea plana pegada a ella es un ritmo clavado.' -f $max, $what)
    $f.Chart = @{ Series = [double[]]$Series; TargetMs = $(if ($TargetMs -gt 0) { [Math]::Round($TargetMs, 3) } else { [double]$Result.MedianMs }); MaxMs = $max }
    $f
}

# A line of block characters for the console: Width points, scaled from 0
# to the highest frame time (or 1.5 times the target, whichever is more).
function Format-JuicerSparkline {
    param([double[]]$Series, [double]$TargetMs = 0, [int]$Width = 60)
    $s = @($Series)
    if ($s.Count -eq 0) { return '' }
    $top = [Math]::Max(($s | Measure-Object -Maximum).Maximum, 1.5 * $TargetMs)
    if ($top -le 0) { return '' }
    $blocks = [char[]]@(0x2581, 0x2582, 0x2583, 0x2584, 0x2585, 0x2586, 0x2587, 0x2588)
    $w = [Math]::Min($Width, $s.Count)
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $w; $i++) {
        $from = [int][Math]::Floor($i * $s.Count / $w); $to = [Math]::Max($from + 1, [int][Math]::Floor(($i + 1) * $s.Count / $w))
        $v = 0.0
        for ($j = $from; $j -lt $to; $j++) { if ($s[$j] -gt $v) { $v = $s[$j] } }
        [void]$sb.Append($blocks[[Math]::Min(7, [int][Math]::Floor(8 * $v / $top - 0.0001))])
    }
    $sb.ToString()
}

# --- History -----------------------------------------------------------------

function Get-JuicerFrameHistoryPath { Join-Path (Get-JuicerHome) 'juegos-fps.json' }

# The text of the file as measurements. Throws when it is not one.
function ConvertFrom-JuicerFrameHistory {
    param([AllowEmptyString()][string]$Text)
    if (-not $Text.Trim()) { return }
    # Assigned first: with several entries it comes back as one list.
    $data = ConvertTo-JuicerHashtable ($Text | ConvertFrom-Json)
    @($data | Where-Object { $_ -is [hashtable] })
}

function Read-JuicerFrameHistory {
    $path = Get-JuicerFrameHistoryPath
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $text = Read-JuicerText $path
    } catch {
        # Not damaged, only busy: another program has it open.
        Write-JuicerLog "juegos-fps.json no se puede leer ahora: $_"
        return
    }
    try {
        ConvertFrom-JuicerFrameHistory $text
    } catch {
        Write-JuicerLog "juegos-fps.json dañado, se ignora: $_"
    }
}

# The last 20 measurements of each game (a busy game no longer pushes the
# others out of a shared list of 50), and at most 400 in all. Old files, which
# hold the last 50 overall and none of the newer fields, are trimmed the same
# way on the next save and read as they are.
function Limit-JuicerFrameHistory {
    param([object[]]$List, [int]$PerGame = 20, [int]$Total = 400)
    $items = @($List)
    $count = @{}
    $keep = New-Object System.Collections.ArrayList
    for ($i = $items.Count - 1; $i -ge 0; $i--) {
        $k = ([string]$items[$i].Application).ToLowerInvariant()
        $count[$k] = 1 + [int]$count[$k]
        if ($count[$k] -le $PerGame) { [void]$keep.Add($items[$i]) }
    }
    # Collected newest first: back to the order they were taken in.
    $keep.Reverse()
    if ($keep.Count -gt $Total) { return $keep.GetRange($keep.Count - $Total, $Total).ToArray() }
    $keep.ToArray()
}

# Adds one. The history is what the calibration and the trend of each game are based on, so it is
# never written again from less than what it holds: a file that cannot be read now throws (the caller
# says that this measurement was not kept) and a damaged one is set aside first.
function Save-JuicerFrameResult {
    param([Parameter(Mandatory)][hashtable]$Result)
    $path = Get-JuicerFrameHistoryPath
    $lock = Enter-JuicerLock 'juegos-fps'
    try {
        $old = @()
        if (Test-Path -LiteralPath $path) {
            $text = Read-JuicerText $path
            try {
                $old = @(ConvertFrom-JuicerFrameHistory $text)
            } catch {
                Write-JuicerLog "juegos-fps.json dañado: se aparta y se empieza de nuevo: $_"
                Move-JuicerDamagedFile $path $text
            }
        }
        $list = @(Limit-JuicerFrameHistory (@($old) + $Result))
        Write-JuicerTextAtomic $path (ConvertTo-JuicerJson $list)
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# Whether an old measurement still says something about this PC as it is
# now: made on the same monitor and refresh rate (Signature, or at least the
# Hz when it predates signatures), not more than 60 days ago, plugged in, and with
# the graphics card not throttled. What cannot be told (no date, no signature, no
# power source) is taken as usable: it is only discarded for what is known against it.
function Test-JuicerFrameResultUsable {
    param($Result, [string]$Signature = '', [int]$Hz = 0, [datetime]$Now = (Get-Date), [int]$MaxDays = 60)
    if ($Result -isnot [hashtable]) { return $false }
    if ($Result.Throttled -or [string]$Result.Power -eq 'DC') { return $false }
    if ($Signature -and $Result.Signature -and [string]$Result.Signature -ne $Signature) { return $false }
    if (-not $Result.Signature -and $Hz -gt 0 -and [int]$Result.Hz -gt 0 -and [int]$Result.Hz -ne $Hz) { return $false }
    if ($Result.Date) {
        $when = [datetime]::MinValue
        if ([datetime]::TryParse([string]$Result.Date, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when) -and ($Now - $when).TotalDays -gt $MaxDays) { return $false }
    }
    $true
}

# The most recent measurement of a game that is still usable (Test-JuicerFrameResultUsable).
function Get-JuicerUsableFrameResult {
    param([string]$Application, [string]$Signature = '', [int]$Hz = 0, [datetime]$Now = (Get-Date))
    $all = @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application })
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        if (Test-JuicerFrameResultUsable $all[$i] $Signature $Hz $Now) { return $all[$i] }
    }
    $null
}

# What the measurements say about the pace this PC holds, for the recommended rate:
# @{ Result; Proven; Held }. One that held the cap it was taken under (90 % of its frames
# at 97 % of it or more) only says «at least this much»: reading its slowest frames as the
# PC's limit would lower the rate a little with every measurement. So Result is the
# newest of the rest (without a cap, or with one it did not hold), Proven the highest cap held
# since then, and Held the same with only the caps Win Juicer worked out for this priority:
# one chosen by hand is no reason to lower the automatic rate. With generated frames the
# room the game has cannot be read.
function Get-JuicerPaceEvidence {
    param([string]$Application, [string]$Signature = '', [int]$Hz = 0, [string]$Priority = 'Fluidez', [datetime]$Now = (Get-Date))
    $e = @{ Result = $null; Proven = 0; Held = 0 }
    $all = @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application })
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        $r = $all[$i]
        if ($r.Generated -ge 30 -or -not (Test-JuicerFrameResultUsable $r $Signature $Hz $Now)) { continue }
        $cap = [int]$r.Cap
        if ($cap -le 0 -or [double]$r.Fps90 -lt 0.97 * $cap) { $e.Result = $r; break }
        if ($cap -gt $e.Proven) { $e.Proven = $cap }
        # An old measurement does not say who chose its cap.
        if ($r.ManualCap -eq $false -and [string]$r.Priority -eq $Priority -and $cap -gt $e.Held) { $e.Held = $cap }
    }
    $e
}

# The best average FPS this game reached without a frame pacer (Cap saved as 0),
# on this monitor: what the PC can do, to keep a calibration from setting a
# multiple of the refresh rate nobody has seen it reach. 0 when unknown.
function Get-JuicerBestUnpacedFps {
    param([string]$Application, [string]$Signature = '', [int]$Hz = 0, [datetime]$Now = (Get-Date))
    $best = 0.0
    foreach ($r in @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application -and $null -ne $_.Cap -and [int]$_.Cap -eq 0 })) {
        if ($r.Generated -ge 30 -or -not (Test-JuicerFrameResultUsable $r $Signature $Hz $Now)) { continue }
        if ([double]$r.AvgFps -gt $best) { $best = [double]$r.AvgFps }
    }
    $best
}

# The last chart of each game (up to 40 games), for its page in the gallery.
function Get-JuicerFrameChartPath { Join-Path (Get-JuicerHome) 'graficas.json' }

function Read-JuicerFrameCharts {
    $p = Get-JuicerFrameChartPath
    if (-not (Test-Path -LiteralPath $p)) { return @{} }
    try {
        $d = ConvertTo-JuicerHashtable ([IO.File]::ReadAllText($p) | ConvertFrom-Json)
        if ($d -is [hashtable]) { return $d }
    } catch {
        Write-JuicerLog "graficas.json dañado, se ignora: $_"
    }
    @{}
}

function Save-JuicerFrameChart {
    param([Parameter(Mandatory)][string]$Application, [Parameter(Mandatory)][hashtable]$Chart)
    $all = Read-JuicerFrameCharts
    $c = @{ Series = @($Chart.Series); TargetMs = $Chart.TargetMs; MaxMs = $Chart.MaxMs; Date = (Get-Date).ToString('s') }
    $all[$Application.ToLowerInvariant()] = $c
    if ($all.Count -gt 40) {
        foreach ($k in @($all.Keys | Sort-Object { ConvertTo-JuicerSortDate $all[$_].Date } | Select-Object -First ($all.Count - 40))) { $all.Remove($k) }
    }
    Write-JuicerTextAtomic (Get-JuicerFrameChartPath) (ConvertTo-JuicerJson $all)
}

function Get-JuicerFrameChart {
    param([string]$Application)
    $c = (Read-JuicerFrameCharts)[$Application.ToLowerInvariant()]
    if ($c -is [hashtable] -and @($c.Series).Count -ge 2) { $c.Series = [double[]]@($c.Series); return $c }
    $null
}

function Get-JuicerPreviousFrameResult {
    param([string]$Application)
    @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application }) | Select-Object -Last 1
}

# The number people know a driver by: NVIDIA's (591.44) is the last five digits of the one
# Windows gives (32.0.15.9144). Everybody else's is left as it is.
function Format-JuicerGpuDriver {
    param([string]$Version)
    if ($Version -match '^\d+\.\d+\.1(\d)\.(\d{2})(\d{2})$') { return ('{0}{1}.{2}' -f $Matches[1], $Matches[2], $Matches[3]) }
    $Version
}

# How a game has gone, measurement by measurement (History: one game's, oldest first, as
# Read-JuicerFrameHistory gives them), for the window to draw:
# @{ Points = @(@{ Date; AvgFps; Low1; Cap; Driver; DriverChanged; Comparable }); Summary }.
# Comparable is with the newest one: the others are not in the same line (another cap,
# another screen, on battery). DriverChanged marks the first measurement with a new driver.
# Summary is one sentence, or '' : only when three comparable measurements or more on each side of
# the last driver change do not overlap at all. It says «desde», never «por»: the game
# itself, or anything else, may have changed as well.
function Get-JuicerFrameTrend {
    param([object[]]$History)
    $all = @($History | Where-Object { $_ -is [hashtable] -and [double]$_.AvgFps -gt 0 })
    if ($all.Count -eq 0) { return @{ Points = @(); Summary = '' } }
    $last = $all[$all.Count - 1]
    $driver = ''
    $points = @(foreach ($r in $all) {
            $now = [string]$r.GpuDriver
            $changed = [bool]($driver -and $now -and $now -ne $driver)
            if ($now) { $driver = $now }
            @{
                Date = $r.Date; AvgFps = [double]$r.AvgFps; Low1 = [double]$r.Low1; Cap = $r.Cap
                Driver = (Format-JuicerGpuDriver $now); DriverChanged = $changed
                Comparable = [bool]([object]::ReferenceEquals($r, $last) -or -not (Get-JuicerCompareBlocker $r $last))
            }
        })
    $cut = -1
    for ($i = $points.Count - 1; $i -ge 0; $i--) { if ($points[$i].DriverChanged) { $cut = $i; break } }
    $summary = ''
    if ($cut -gt 0) {
        # Only the driver right before: with the ones older still, it would not be this change.
        $new = $points[$cut].Driver
        $was = @($points[0..($cut - 1)] | Where-Object { $_.Driver }) | Select-Object -Last 1
        $before = @($points[0..($cut - 1)] | Where-Object { $_.Comparable -and $_.Driver -eq $was.Driver })
        $after = @($points[$cut..($points.Count - 1)] | Where-Object { $_.Comparable -and $_.Driver -eq $new })
        if ($before.Count -ge 3 -and $after.Count -ge 3) {
            foreach ($what in @(@('Low1', 'el 1 % bajo'), @('AvgFps', 'la media'))) {
                $b = @($before | ForEach-Object { $_[$what[0]] } | Measure-Object -Minimum -Maximum -Average)[0]
                $a = @($after | ForEach-Object { $_[$what[0]] } | Measure-Object -Minimum -Maximum -Average)[0]
                if ($b.Average -le 0 -or ($a.Minimum -le $b.Maximum -and $b.Minimum -le $a.Maximum)) { continue }
                # Under a cap the average hardly moves: a tenth of an FPS is no change.
                if ([Math]::Abs($a.Average - $b.Average) -lt 0.03 * $b.Average) { continue }
                $summary = 'Desde el driver {0}, {1} ha pasado de {2:N0} a {3:N0} FPS ({4} medidas antes y {5} después).' -f $new, $what[1], $b.Average, $a.Average, $before.Count, $after.Count
                break
            }
        }
    }
    @{ Points = $points; Summary = $summary }
}

# The same for a game by its .exe name, from the saved measurements.
function Get-JuicerGameTrend {
    param([Parameter(Mandatory)][string]$ExeName)
    Get-JuicerFrameTrend @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $ExeName })
}

# --- Capturing ---------------------------------------------------------------

# The main graphics card (the dedicated one if there are two), as the hardware profile has it, or null.
function Get-JuicerMainGpu {
    try {
        $g = @((Get-JuicerHardwareProfile).Gpus)
        $d = @($g | Where-Object { $_.Discrete })
        if ($d.Count -gt 0) { return $d[0] }
        if ($g.Count -gt 0) { return $g[0] }
    } catch {
        Write-Verbose "Sin gráfica: $_"
    }
    $null
}

# What a measurement was made with, kept in the result so that a later one is only compared with like
# for like: with or without the frame pacer (Cap, 0 = none; ManualCap, chosen by hand), which engine, on which screen
# (Hz, Use, Signature), plugged in or not (Power), the card's driver, PresentMon's version, and whether
# the PC was in a state to be measured (the graphics card throttled or hot, its memory full, what else
# used the processor). FgPossible names the frame generation the game's folder brings, which PresentMon
# may not see. Limits are the game's caps in force (Get-JuicerFpsLimits for it), Gpu what nvidia-smi
# (or the counters) sampled, and Card what Get-JuicerGameGpu found.
function Set-JuicerFrameContext {
    param([hashtable]$Result, [object[]]$Limits = @(), [hashtable]$Monitor, [int]$Hz = 0, [object[]]$Hogs = @(), [hashtable]$Gpu, [hashtable]$Card)
    $Result.Cap = $(if (@($Limits).Count -gt 0) { [int]@($Limits)[0].Fps } else { 0 })
    $Result.Backend = $(if (@($Limits).Count -gt 0) { [string]@($Limits)[0].Backend } else { '' })
    $Result.Hz = $Hz
    $Result.Use = Resolve-JuicerMonitorUse $Monitor
    $Result.Signature = $(if ($Monitor) { Get-JuicerLimitSignature $Monitor } else { '' })
    $Result.Priority = 'Fluidez'
    $Result.ManualCap = $null
    # The file can be in use for a moment: a minute of measuring is not thrown away for that.
    try {
        $Result.Priority = Get-JuicerPacerPriority $Result.Application
        $Result.ManualCap = [bool]($Result.Cap -gt 0 -and (Get-JuicerPacerFps $Result.Application) -gt 0)
    } catch {
        Write-JuicerLog "Medida sin la prioridad del frame pacer: $_"
    }
    $mainGpu = Get-JuicerMainGpu
    $Result.GpuDriver = $(if ($mainGpu) { [string]$mainGpu.DriverVersion } else { '' })
    $Result.PresentMonVersion = $script:PresentMonVersion
    $Result.Hogs = @($Hogs | Where-Object { $_ } | Select-Object -First 4)
    $Result.Throttled = [bool]($Gpu -and $Gpu.Throttled)
    $Result.ThrottleReason = $(if ($Gpu) { [string]$Gpu.ThrottleReason } else { '' })
    $Result.MaxTemp = $(if ($Gpu) { $Gpu.MaxTemp } else { $null })
    $Result.VramUsedPct = $(if ($Gpu) { $Gpu.VramUsedPct } else { $null })
    $Result.Power = ''
    try { $Result.Power = [string](Get-JuicerPowerSource) } catch { Write-JuicerLog "No se sabe si el PC está enchufado: $_" }
    $Result.FgPossible = ''
    try { $Result.FgPossible = [string](Get-JuicerFrameGenName (Get-JuicerGameTech ([string]$Result.Application))) } catch { Write-JuicerLog "Sin mirar la generación de fotogramas: $_" }
    $Result.GpuUsed = $(if ($Card) { [string]$Card.Used } else { '' })
    $Result.GpuBetter = $(if ($Card) { [string]$Card.Better } else { '' })
}

# Records every application for Seconds after Delay, then works out which one
# was the game. OnStatus is told what is happening each second. Returns the
# findings; callers wrap them in @(). A measurement of something that may not be the game
# (nobody asked for it, it was not in front and it is not a known one) is shown and not saved.
function Invoke-JuicerFrameCapture {
    param([int]$Seconds = 60, [int]$Delay = 10, [string]$Process, [scriptblock]$OnStatus, [switch]$NoFrameGenWarning)
    $say = if ($OnStatus) { $OnStatus } else { { param($t) Write-Verbose $t } }
    # Said before the countdown, not only after the numbers come out odd (a caller
    # that already said it on its own screen passes -NoFrameGenWarning).
    if ($Process -and -not $NoFrameGenWarning) {
        $fgWarn = $null
        try { $fgWarn = Get-JuicerFrameGenMeasureWarning $Process } catch { Write-JuicerLog "Sin aviso de generación de fotogramas: $_" }
        if ($fgWarn) { New-JuicerFinding "Juego: $Process" 'Medio' 'Antes de medir: generación de fotogramas con RivaTuner' $fgWarn }
    }
    & $say 'Preparando PresentMon…'
    $pm = Get-JuicerPresentMon
    $csv = Join-Path ([IO.Path]::GetTempPath()) ('wj-fps-' + [guid]::NewGuid().ToString('N') + '.csv')
    $argList = @('--output_file', "`"$csv`"", '--timed', $Seconds, '--terminate_after_timed', '--stop_existing_session',
        '--session_name', 'WinJuicer', '--no_console_stats', '--exclude', 'dwm.exe', '--track_frame_type')
    if ($Delay -gt 0) { $argList += @('--delay', $Delay) }
    if ($Process) { $argList += @('--process_name', "`"$Process`"") }
    $p = $null
    $smiProc = $null
    $b = Get-JuicerBackend
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    $adapters = @()
    try { $adapters = @(& $b.GpuAdapters) } catch { Write-JuicerLog "Sin la lista de gráficas: $_" }
    $watch = Get-JuicerGpuWatch $adapters (Test-Path -LiteralPath $smi)
    $engines = New-Object System.Collections.ArrayList
    $memory = New-Object System.Collections.ArrayList
    $reads = 0
    $front = @{}
    try {
        $p = Start-Process -FilePath $pm -ArgumentList $argList -WindowStyle Hidden -PassThru

        $smiOut = "$csv.gpu"
        $before = $null
        $beforeAt = $null
        $start = Get-Date
        $limit = $start.AddSeconds($Delay + $Seconds + 30)
        while (-not $p.HasExited -and (Get-Date) -lt $limit) {
            $elapsed = ((Get-Date) - $start).TotalSeconds
            if ($elapsed -lt $Delay) {
                & $say ('Empieza en {0:N0} s: vuelve al juego y juega con normalidad.' -f ($Delay - $elapsed))
            } else {
                if ($null -eq $before) {
                    $before = @(Get-JuicerProcessCpu)
                    $beforeAt = Get-Date
                    if (Test-Path -LiteralPath $smi) {
                        $smiProc = Start-Process -FilePath $smi -ArgumentList @("--query-gpu=$script:GpuQuery", '--format=csv,noheader,nounits', '-l', '1', '-f', "`"$smiOut`"") -WindowStyle Hidden -PassThru
                    }
                }
                & $say ('Midiendo: quedan {0:N0} s.' -f [Math]::Max(0, $Delay + $Seconds - $elapsed))
                # Whose window is in front, which is how the game is told from a video on the other screen.
                # Not during the countdown: that is Win Juicer itself.
                if (-not $Process) {
                    try { $id = [int](& $b.ForegroundPid); if ($id -gt 0) { $front[$id] = 1 + [int]$front[$id] } } catch { Write-Verbose "Sin la ventana en primer plano: $_" }
                }
                # The counters, three times: at a quarter, half and three quarters of the measurement.
                if ($reads -lt 3 -and ($watch.Engines -or $watch.Memory) -and $elapsed - $Delay -ge $Seconds * ($reads + 1) / 4) {
                    $reads++
                    try {
                        if ($watch.Engines) { foreach ($x in @(& $b.GpuEngines)) { [void]$engines.Add($x) } }
                        if ($watch.Memory) { foreach ($x in @(& $b.GpuMemory)) { [void]$memory.Add($x) } }
                    } catch {
                        Write-JuicerLog "Sin los contadores de la gráfica: $_"
                        $reads = 3
                    }
                }
            }
            Start-Sleep -Milliseconds 500
        }
        $exitedByItself = $p.HasExited
        if (-not $exitedByItself) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        # PresentMon gone early with an error (no admin rights, say): no point sampling or waiting more.
        if ($exitedByItself -and $p.ExitCode -ne 0) { throw "PresentMon terminó con el código $($p.ExitCode). ¿Le falta permiso de administrador?" }
        $after = @(Get-JuicerProcessCpu -Paths)
        $sampled = if ($beforeAt) { ((Get-Date) - $beforeAt).TotalSeconds } else { 0 }
        if ($smiProc -and -not $smiProc.HasExited) { Stop-Process -Id $smiProc.Id -Force -ErrorAction SilentlyContinue }
        & $say 'Analizando los fotogramas…'
        [void]$p.WaitForExit(3000)
        if ($p.HasExited -and $p.ExitCode -ne 0) { throw "PresentMon terminó con el código $($p.ExitCode). ¿Le falta permiso de administrador?" }
        $rows = if (Test-Path -LiteralPath $csv) { @(Import-Csv -LiteralPath $csv) } else { @() }
        $library = @()
        if (-not $Process) { try { $library = @(Get-JuicerKnownGameExes) } catch { Write-JuicerLog "Sin la lista de juegos: $_" } }
        $game = Find-JuicerGameRows $rows $Process $front $library
        $result = Measure-JuicerFrames $game.Rows
        if (-not $result) {
            return (New-JuicerFinding 'Juego' 'Medio' 'No se ha detectado ningún juego en marcha' 'Empieza la medida y vuelve al juego antes de que acabe la cuenta atrás. Si el juego está abierto, ponlo en primer plano y que no esté en un menú en pausa.')
        }
        $result.Date = (Get-Date).ToString('s')
        $hw = Get-JuicerHardwareProfile
        $hz = @(Get-JuicerDisplays | Where-Object { $_.Primary } | Select-Object -First 1)
        $refresh = if ($hz.Count -gt 0) { [int]$hz[0].Hz } else { 0 }
        $own = @($after | Where-Object { $_.Path -and $_.Name -eq ($result.Application -replace '\.exe$', '') }) | Select-Object -First 1
        $gameDir = if ($own) { Get-JuicerGameFolder $own.Path } else { '' }
        $hogs = if ($before) { @(Get-JuicerCpuHogs $before $after $sampled ([int]$hw.Cpu.Threads) $result.Application -GameDir $gameDir) } else { @() }
        Add-JuicerHogServices $hogs
        $gpu = if (Test-Path -LiteralPath $smiOut) { ConvertFrom-JuicerGpuSamples ([IO.File]::ReadAllLines($smiOut)) } else { $null }
        $card = Get-JuicerGameGpu $adapters $engines.ToArray() $memory.ToArray() ([int]$game.Rows[0].ProcessID)
        # The game was on the other card: nvidia-smi's figures are of one that was doing nothing.
        if ($card.Better) { $gpu = $null }
        if (-not $gpu -and $null -ne $card.VramUsedPct) { $gpu = @{ VramUsedPct = $card.VramUsedPct } }
        # The chart is shown now, not kept: the history stays small.
        $series = $result.Series
        $result.Remove('Series')
        $now = @()
        try { $now = @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq ([string]$result.Application).ToLowerInvariant() -and $_.Fps }) } catch { Write-JuicerLog "Sin frame pacer: $_" }
        $mon = $null
        try { $mon = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
        Set-JuicerFrameContext $result $now $mon $refresh $hogs $gpu $card
        # Compared with the last one made like this one; without any, with the last one, saying why it is not the same.
        $history = @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $result.Application })
        $previous = Get-JuicerComparableFrameResult $history $result
        if (-not $previous -and $history.Count -gt 0) { $previous = $history[$history.Count - 1] }
        $sure = $game.How -ne 'Mayor'
        if ($sure) {
            try {
                Save-JuicerFrameResult $result
            } catch {
                Write-JuicerLog "Medida de $($result.Application) sin guardar: $_"
                New-JuicerFinding "Juego: $($result.Application)" 'Medio' 'Esta medida no se ha podido guardar' "Lo que se ha medido es bueno y está aquí debajo, pero no contará para comparar ni para calibrar. $_"
            }
        } else {
            New-JuicerFinding "Juego: $($result.Application)" 'Medio' "Se ha medido $($result.Application). ¿No es tu juego?" 'No tenía su ventana delante ni está entre los juegos que Win Juicer ha encontrado: es sólo el programa que más fotogramas mostró, así que esta medida no se guarda ni cuenta para nada. Si no es tu juego, repite y vuelve a él antes de que acabe la cuenta atrás, o elígelo en «Juegos» y mídelo desde su página.'
        }
        Write-JuicerLog ('FPS {0}: media {1}, 1 % {2}, 0,1 % {3}' -f $result.Application, $result.AvgFps, $result.Low1, $result.Low01)
        $told = @{ NvVrrMode = -1; Build = (Get-JuicerWindowsBuild) }
        try { $s = & (Get-JuicerBackend).PacerState; if ($s -and $null -ne $s.NvVrrMode) { $told.NvVrrMode = [int]$s.NvVrrMode } } catch { Write-JuicerLog "Sin el estado de G-SYNC: $_" }
        # Over the refresh rate the pacer turns it off instead, and in prudent mode it leaves it alone.
        $told.VSyncForced = $now.Count -gt 0 -and [int]$now[0].Fps -le $refresh -and (Get-JuicerVsyncSource $result.Application) -eq 'Driver'
        Get-JuicerFrameFindings $result $previous $refresh $hogs $gpu $result.Use @told
        $targetMs = if ($now.Count -gt 0) { 1000 / $(if ($now[0].Exact -gt 0 -and $now[0].Backend -eq 'rtss') { [double]$now[0].Exact } else { [double]$now[0].Fps }) } else { 0 }
        $chart = New-JuicerFrameChartFinding $result $series $targetMs
        if ($chart) {
            $chart
            if ($sure) { try { Save-JuicerFrameChart $result.Application $chart.Chart } catch { Write-JuicerLog "Sin guardar la gráfica: $_" } }
        }
        # Nor is a pace proposed for what does not get one (Minecraft, whose program is Java's).
        if (-not $sure -or (Test-JuicerSharedExe $result.Application)) { return }
        try {
            $cap = Get-JuicerRecommendedFps $result.Application $mon
            if ($cap) {
                if ($now.Count -gt 0) {
                    # Under the frame pacer: how well it holds the pace, and what holds it when it is not the PC.
                    Get-JuicerPacerFindings $result ([int]$now[0].Fps) ([double]$now[0].Exact) ([string]$now[0].Backend) -Hz ([int]$mon.Display.Hz) -Use (Resolve-JuicerMonitorUse $mon) -GpuVendor (Get-JuicerMainGpuVendor)
                } else {
                    New-JuicerFinding "Juego: $($result.Application)" 'Info' "Ritmo recomendado para este juego: $($cap.Fps) FPS" ($cap.Why + ' Añádelo en Juegos > Frame pacer y se aplicará solo cada vez que lo abras.')
                }
            }
        } catch {
            Write-JuicerLog "Sin límite recomendado: $_"
        }
    } finally {
        # Whatever happens (an error, the window closing and stopping the task): no process or temp file is left behind.
        foreach ($proc in $p, $smiProc) {
            if ($proc) {
                try { if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } } catch { Write-Verbose "Sin parar el proceso: $_" }
            }
        }
        Remove-Item -LiteralPath $csv, $smiOut -Force -ErrorAction SilentlyContinue
    }
}
