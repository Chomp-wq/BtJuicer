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

# Frame times (ms) whose frames over them are counted and saved. Fixed, because a stutter is told by
# each run's own median: a 13 ms hitch counts as one at 250 FPS and not at 171. Two measurements
# at different rates can only be judged with the same ruler (Get-JuicerPacerProof).
$script:SlowFrameMarks = 12, 16, 20, 25, 33, 50, 100

function Get-JuicerPercentile {
    param([double[]]$Sorted, [double]$Q)
    if ($Sorted.Count -eq 0) { return 0 }
    $Sorted[[Math]::Max(0, [Math]::Min($Sorted.Count - 1, [int][Math]::Ceiling($Q * $Sorted.Count) - 1))]
}

# The stutters of a run (frames of twice the median or more, and at least 8 ms more) as events: those with
# less than half a second between them are one hitch. Each is @{ At (when it starts, in seconds); Ms (its
# slowest frame); Kind }. Kind is GPU when the card was busy at least half of the extra time that frame
# took, looking also at the one before and the one after (with Reflex a slow card shows up as the next
# frame's processor time); CPU when it was not; '' when the card's time is not known (NaN, or no list).
function Get-JuicerStutterEvents {
    param([double[]]$Times, [double[]]$GpuMs = @(), [double]$Median)
    $found = New-Object System.Collections.ArrayList
    $at = 0.0
    $end = 0.0
    $hit = $null
    for ($i = 0; $i -lt $Times.Count; $i++) {
        $t = $Times[$i]
        if ($t -ge 2 * $Median -and $t -ge $Median + 8) {
            if ($null -ne $hit -and $at - $end -lt 500) {
                if ($t -gt $hit.Ms) { $hit.Ms = $t; $hit.Worst = $i }
            } else {
                $hit = @{ At = $at / 1000; Ms = $t; Worst = $i }
                [void]$found.Add($hit)
            }
            $end = $at + $t
        }
        $at += $t
    }
    if ($found.Count -eq 0) { return }
    $known = [double[]]@($GpuMs | Where-Object { -not [double]::IsNaN($_) } | Sort-Object)
    $usual = Get-JuicerPercentile $known 0.5
    foreach ($h in $found) {
        $busy = -1.0
        for ($j = [Math]::Max(0, $h.Worst - 1); $j -le $h.Worst + 1 -and $j -lt $GpuMs.Count; $j++) { if ($GpuMs[$j] -gt $busy) { $busy = $GpuMs[$j] } }
        $kind = ''
        if ($known.Count -gt 0 -and $busy -ge 0) { $kind = if ($busy - $usual -ge 0.5 * ($h.Ms - $Median)) { 'GPU' } else { 'CPU' } }
        @{ At = [Math]::Round($h.At, 2); Ms = [Math]::Round($h.Ms, 2); Kind = $kind }
    }
}

# How many hitches went over each of the marks (ms, the smallest first), one count per mark: the frames longer than
# it, with those less than half a second apart as one, as in Get-JuicerStutterEvents. A loading stop of six long
# frames is one hitch and not six. One that goes on is counted again every second: a game that stutters without
# a break would otherwise come out as a single hitch, better than one with ten.
function Get-JuicerSlowEvents {
    param([double[]]$Times, [int[]]$Marks)
    $count = New-Object 'int[]' $Marks.Count
    $from = New-Object 'double[]' $Marks.Count
    $end = New-Object 'double[]' $Marks.Count
    $at = 0.0
    foreach ($t in $Times) {
        for ($m = 0; $m -lt $Marks.Count -and $t -gt $Marks[$m]; $m++) {
            if ($count[$m] -eq 0 -or $at - $end[$m] -ge 500 -or $at - $from[$m] -ge 1000) {
                $count[$m]++
                $from[$m] = $at
            }
            $end[$m] = $at + $t
        }
        $at += $t
    }
    $count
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
# ClickLatency is the median from a click to the screen showing it, with ten clicks
# or more, and Clicks how many there were (no 5 % worst: of 20 clicks that is one).
#
# P05Ms is the fast end of the frame times: how a limiter that waits at the start of the
# frame is told from one that misses (Test-JuicerPaceKept). SlowFrames, how many frames went
# over each of $script:SlowFrameMarks, and SlowEvents, how many hitches those were (Get-JuicerSlowEvents).
# And the stutters gathered into events (Get-JuicerStutterEvents): EventCount, how many came from the card (EventGpu) or the processor's side (EventCpu), and
# EventEarly, how many in the first third. Events, one by one, is for whoever has just measured:
# like Series, it is not saved.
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
    $clickCol = Get-JuicerFrameColumn $cols 'ClickToPhotonLatency', 'MsClickToPhotonLatency'
    $gpuLatCol = Get-JuicerFrameColumn $cols 'GPULatency', 'MsGPULatency'
    $typeCol = Get-JuicerFrameColumn $cols 'FrameType'
    $work = New-Object System.Collections.Generic.List[double]
    $anim = New-Object System.Collections.Generic.List[double]
    $gpuMs = New-Object System.Collections.Generic.List[double]
    $inputLat = New-Object System.Collections.Generic.List[double]
    $queue = New-Object System.Collections.Generic.List[double]
    $cpuMs = New-Object System.Collections.Generic.List[double]
    $clicks = New-Object System.Collections.Generic.List[double]
    # The card's time of every frame, in step with $ft (NaN when unknown): a long frame is looked at with its neighbours.
    $gpuAt = New-Object System.Collections.Generic.List[double]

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
        $gpuAt.Add($(if ($null -ne $g) { $g } else { [double]::NaN }))
        $c = if ($cpuCol) { ConvertTo-JuicerNumber $r.$cpuCol }
        if ($null -ne $c) { $cpuMs.Add($c) }
        if ($null -ne $c -and $null -ne $g) { $work.Add([Math]::Max($c, $g)) }
        if ($gpuLatCol -and $null -ne $c) {
            $gl = ConvertTo-JuicerNumber $r.$gpuLatCol
            if ($null -ne $gl) { $queue.Add([Math]::Max(0, $gl - $c)) }
        }
        # NA on frames without input, which are most.
        if ($inputCol) { $il = ConvertTo-JuicerNumber $r.$inputCol; if ($null -ne $il -and $il -gt 0) { $inputLat.Add($il) } }
        if ($clickCol) { $k = ConvertTo-JuicerNumber $r.$clickCol; if ($null -ne $k -and $k -gt 0) { $clicks.Add($k) } }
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
    $events = @(Get-JuicerStutterEvents $ft.ToArray() $gpuAt.ToArray() $median)
    # Counted from the slow end, one mark after the other.
    $slow = New-Object 'int[]' $script:SlowFrameMarks.Count
    $below = $n
    for ($i = $slow.Count - 1; $i -ge 0; $i--) {
        while ($below -gt 0 -and $sorted[$below - 1] -gt $script:SlowFrameMarks[$i]) { $below-- }
        $slow[$i] = $n - $below
    }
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
        Events = $events
        EventCount = $events.Count
        EventGpu = @($events | Where-Object { $_.Kind -eq 'GPU' }).Count
        EventCpu = @($events | Where-Object { $_.Kind -eq 'CPU' }).Count
        EventEarly = @($events | Where-Object { $_.At -le $total / 3000 }).Count
        SlowFrames = $slow
        SlowEvents = [int[]]@(Get-JuicerSlowEvents $ft.ToArray() $script:SlowFrameMarks)
        Application = [string]$rows[0].Application; Frames = $n; Seconds = [Math]::Round($total / 1000, 1)
        AvgFps = [Math]::Round(1000 * $n / $total, 1); Low1 = [Math]::Round(1000 / $p99, 1); Low01 = [Math]::Round(1000 / $p999, 1); Fps90 = [Math]::Round(1000 / $p90, 1)
        MedianMs = [Math]::Round($median, 2); P05Ms = [Math]::Round((Get-JuicerPercentile $sorted 0.05), 2); P95Ms = [Math]::Round($p95, 2); P99Ms = [Math]::Round($p99, 2); Stutters = $stutters
        Fps95 = [Math]::Round(1000 / $p95, 1); Steady = [Math]::Round(100 * $steady / $n); JitterMs = [Math]::Round($jitter / ($n - 1), 2)
        WorkMs95 = $(if ($null -ne $workP95) { [Math]::Round($workP95, 2) } else { $null })
        GpuMs95 = (& $pick $gpuMs 0.95); QueueMs = (& $pick $queue 0.5); InputLatency = (& $pick $inputLat 0.5 10); LatencyP95 = (& $pick $latency 0.95)
        ClickLatency = (& $pick $clicks 0.5 10); Clicks = $clicks.Count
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
# And when the limiter waits at the start of the frame (LimiterWait), that wait counts as processor
# time and fills the frame: it is the cap all the same.
function Get-JuicerFrameLimit {
    param([hashtable]$Result)
    if (-not $Result) { return '' }
    if ($Result.LimiterWait) { return 'Ritmo' }
    $ft = if ($Result.MedianMs -gt 0) { [double]$Result.MedianMs } elseif ($Result.AvgFps -gt 0) { 1000 / [double]$Result.AvgFps } else { 0 }
    if ($ft -gt 0 -and $null -ne $Result.WorkMs95 -and $Result.WorkMs95 -gt 0 -and $Result.Generated -lt 30 -and $Result.WorkMs95 -lt 0.85 * $ft) { return 'Ritmo' }
    if ($null -eq $Result.GpuBound) { return '' }
    if ($Result.GpuBound -ge 80) { return 'GPU' }
    if ($Result.GpuBound -lt 50 -and -not ([double]$Result.Cap -gt 0 -and $Result.AvgFps -ge 0.97 * $Result.Cap)) { return 'CPU' }
    ''
}

# Whether a run held a rate. Either 95 % of its frames came in its time (3 % more at most), which is how a
# limiter that waits when the frame is presented looks (the driver's, RivaTuner's); or it averaged
# that rate with the slow frames given back by fast ones, which is how one that waits at the start of the
# frame does (Reflex, the game's own): there the processor's part of each frame moves the next one,
# and the times vary around the cap by design. A limiter of the first kind never lets a frame be
# faster than the cap, so its misses have nothing to make up for them and fail the second rule.
# «Around» is measured from the average frame time and not from the median: with frames that
# alternate short and long, the median is one of the two.
function Test-JuicerPaceKept {
    param([hashtable]$Result, [double]$Target)
    if (-not $Result -or $Target -le 0) { return $false }
    $slow = [double]$Result.P95Ms
    if ($slow -le 0) { return $false }
    if ($slow -le 1.03 * 1000 / $Target) { return $true }
    $avg = [double]$Result.AvgFps
    if ($null -eq $Result.P05Ms -or $avg -lt 0.985 * $Target -or $avg -gt 1.04 * $Target) { return $false }
    $mid = 1000 / $avg
    ($mid - [double]$Result.P05Ms) -ge 0.5 * ($slow - $mid)
}

# Which limiter held a run by waiting at the start of the frame: @{ Kind; Fps; Tight }, or null. Caps are the known
# ones, in the order to try them, @{ Kind; Fps } each: 'Ritmo' (Win Juicer's), 'Reflex' and 'Juego' (the game's own).
# PresentMon counts any wait outside of Present() as processor time, so there the processor
# seems to fill the frame. It takes the three things together: that, a card with time to spare, and
# the average within 1 % of a cap that was held.
# Tight, a card that is busy on some of the frames (its slowest 5 % fills 85 % of the frame) and still holds the rate.
# With Reflex or the game's own limit it is still them that hold it, unless the card is the limit on four
# frames in five (the 80 % of Get-JuicerFrameLimit); only that there is no room to speak of. With Win Juicer's own cap
# it stays without a verdict: there, less rate does give the card room. And so it does when that cap is not over
# the game's: it is the one that holds the run.
function Get-JuicerLimiterWait {
    param([hashtable]$Result, [object[]]$Caps = @())
    if (-not $Result -or $Result.Generated -ge 30 -or $null -eq $Result.CpuMs95 -or $null -eq $Result.GpuMs95) { return $null }
    $ft = [double]$Result.MedianMs
    if ($ft -le 0 -or $Result.CpuMs95 -lt 0.85 * $ft) { return $null }
    $tight = $Result.GpuMs95 -ge 0.85 * $ft
    $known = @($Caps | Where-Object { $_ -and [double]$_.Fps -gt 0 })
    foreach ($c in $known) {
        if ($tight -and @($known | Where-Object { [string]$_.Kind -eq 'Ritmo' -and [double]$_.Fps -le [double]$c.Fps }).Count -gt 0) { continue }
        if ($tight -and ([string]$c.Kind -notin 'Reflex', 'Juego' -or $null -eq $Result.GpuBound -or $Result.GpuBound -ge 80)) { continue }
        $fps = [double]$c.Fps
        if ([Math]::Abs($Result.AvgFps - $fps) -le 0.01 * $fps -and (Test-JuicerPaceKept $Result $fps)) { return @{ Kind = [string]$c.Kind; Fps = $fps; Tight = $tight } }
    }
    $null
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
    public class FrontWindow { public int Pid; public string Device = ""; }

    public static class FrameTools {
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "GetMonitorInfoW")]
        [return: MarshalAs(UnmanagedType.Bool)] static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
        [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IDXGIFactory1 factory);

        [StructLayout(LayoutKind.Sequential)]
        struct Box { public int Left, Top, Right, Bottom; }

        // MONITORINFOEXW.
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct MonitorInfo {
            public uint Size;
            public Box Monitor, Work;
            public uint Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
        }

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

        // The same and the screen it is on, by the name Windows gives it (\\.\DISPLAY1); '' when it cannot be told.
        public static FrontWindow ForegroundWindow() {
            var front = new FrontWindow();
            IntPtr window = GetForegroundWindow();
            if (window == IntPtr.Zero) return front;
            uint id;
            GetWindowThreadProcessId(window, out id);
            front.Pid = (int)id;
            // 2: the nearest one, for a window that is on none.
            IntPtr monitor = MonitorFromWindow(window, 2);
            var info = new MonitorInfo();
            info.Size = (uint)Marshal.SizeOf(typeof(MonitorInfo));
            if (monitor != IntPtr.Zero && GetMonitorInfo(monitor, ref info)) front.Device = info.Device;
            return front;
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

# @{ Pid; Device }: whose window is in front and on which screen, by the name in Get-JuicerDisplays' Device.
function Get-WinForegroundWindow {
    Initialize-JuicerFrameTools
    $w = [WinJuicer.FrameTools]::ForegroundWindow()
    # With the session disconnected Windows answers with a screen that does not exist («WinDisc»).
    @{ Pid = [int]$w.Pid; Device = $(if ([string]$w.Device -like '\\.\DISPLAY*') { [string]$w.Device } else { '' }) }
}

# --- The key that starts a measurement, and the beep ----------------------------------------

# Playing full screen there is nothing to click: a key that works from inside the game starts the
# measurement, and the sound says it has. Registered only while waiting or measuring.
$script:HotKeyName = 'Ctrl+Mayús+F10'

# How many times the key is looked at, five a second, before giving up: five minutes.
$script:HotKeyPolls = 1500

# Windows tells the thread that asked for the key when it is pressed, so it needs one of its own with
# its message loop. In C#: PowerShell cannot run a script block on it.
function Initialize-JuicerHotKey {
    if ('WinJuicer.HotKey' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
#pragma warning disable 169, 649
namespace WinJuicer {
    public static class HotKey {
        [StructLayout(LayoutKind.Sequential)]
        struct Message { public IntPtr Window; public uint Id; public UIntPtr W; public IntPtr L; public uint Time; public int X; public int Y; }

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)] static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)] static extern bool UnregisterHotKey(IntPtr window, int id);
        [DllImport("user32.dll", EntryPoint = "GetMessageW")]
        static extern int GetMessage(out Message message, IntPtr window, uint first, uint last);
        [DllImport("user32.dll", EntryPoint = "PeekMessageW")]
        [return: MarshalAs(UnmanagedType.Bool)] static extern bool PeekMessage(out Message message, IntPtr window, uint first, uint last, uint remove);
        [DllImport("user32.dll", EntryPoint = "PostThreadMessageW")]
        [return: MarshalAs(UnmanagedType.Bool)] static extern bool PostThreadMessage(uint thread, uint message, UIntPtr w, IntPtr l);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();

        const uint WM_QUIT = 0x0012;
        const uint WM_HOTKEY = 0x0312;
        static readonly object Gate = new object();
        static Thread worker;
        static uint workerId;
        static bool taken;
        static volatile int presses;

        public static int Presses { get { return presses; } }

        // False when another program has that key.
        public static bool Start(uint modifiers, uint key) {
            lock (Gate) {
                Quit();
                presses = 0;
                taken = false;
                var ready = new ManualResetEvent(false);
                var thread = new Thread(delegate() { Listen(modifiers, key, ready); });
                thread.IsBackground = true;
                thread.Start();
                ready.WaitOne();
                if (taken) worker = thread;
                return taken;
            }
        }

        public static void Stop() { lock (Gate) { Quit(); } }

        static void Quit() {
            if (worker == null) return;
            PostThreadMessage(workerId, WM_QUIT, UIntPtr.Zero, IntPtr.Zero);
            worker.Join(2000);
            worker = null;
        }

        static void Listen(uint modifiers, uint key, ManualResetEvent ready) {
            Message m;
            try {
                // Looking once gives the thread its queue: without it, a Stop right after would be lost.
                PeekMessage(out m, IntPtr.Zero, 0, 0, 0);
                workerId = GetCurrentThreadId();
                taken = RegisterHotKey(IntPtr.Zero, 1, modifiers, key);
            } catch (Exception) {
                // An error here would close the whole program.
                taken = false;
            } finally {
                ready.Set();
            }
            if (!taken) return;
            try {
                while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { if (m.Id == WM_HOTKEY) presses++; }
            } finally {
                UnregisterHotKey(IntPtr.Zero, 1);
            }
        }
    }
}
'@
}

# Ctrl+Shift+F10, once per press however long it is held (MOD_CONTROL, MOD_SHIFT, MOD_NOREPEAT; VK_F10).
# Without Alt: the NVIDIA overlay uses it with the function keys.
function Start-WinHotKey {
    Initialize-JuicerHotKey
    [WinJuicer.HotKey]::Start([uint32]0x4006, [uint32]0x79)
}

function Get-WinHotKeyPresses { if ('WinJuicer.HotKey' -as [type]) { [WinJuicer.HotKey]::Presses } else { 0 } }

function Stop-WinHotKey { if ('WinJuicer.HotKey' -as [type]) { [WinJuicer.HotKey]::Stop() } }

# Count beeps (880 Hz, 150 ms, a tenth of a second between them) as the bytes of a WAV: mono, 16 bits, 22050 a second.
function New-JuicerBeepWave {
    param([int]$Count = 1)
    $rate = 22050
    $on = [int](0.15 * $rate)
    $off = [int](0.1 * $rate)
    $size = 2 * ($Count * $on + ($Count - 1) * $off)
    $s = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter $s
    $ascii = [Text.Encoding]::ASCII
    $w.Write($ascii.GetBytes('RIFF')); $w.Write([int](36 + $size)); $w.Write($ascii.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$rate); $w.Write([int](2 * $rate)); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write($ascii.GetBytes('data')); $w.Write([int]$size)
    $tone = New-Object 'byte[]' (2 * $on)
    for ($i = 0; $i -lt $on; $i++) {
        # Five milliseconds to come in and to go out: cut short it clicks.
        $fade = [Math]::Min(1.0, [Math]::Min($i, $on - $i) / (0.005 * $rate))
        $v = [BitConverter]::GetBytes([int16](9000 * $fade * [Math]::Sin(2 * [Math]::PI * 880 * $i / $rate)))
        $tone[2 * $i] = $v[0]
        $tone[2 * $i + 1] = $v[1]
    }
    $gap = New-Object 'byte[]' (2 * $off)
    for ($n = 0; $n -lt $Count; $n++) {
        if ($n -gt 0) { $w.Write($gap) }
        $w.Write($tone)
    }
    $w.Flush()
    , $s.ToArray()
}

# Heard while playing, whatever is on the screen. Without a sound card it is only written down.
function Invoke-WinBeep {
    param([int]$Count = 1)
    try {
        # PowerShell 7 has it in an assembly of its own.
        if (-not ('System.Media.SoundPlayer' -as [type])) { Add-Type -AssemblyName System.Windows.Extensions -ErrorAction Stop }
        $wave = New-JuicerBeepWave $Count
        $stream = New-Object IO.MemoryStream (, $wave)
        $player = New-Object System.Media.SoundPlayer $stream
        $player.PlaySync()
        $player.Dispose()
    } catch {
        Write-JuicerLog "Sin el pitido de la medida: $($_.Exception.GetBaseException().Message)"
    }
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
    if ($Old.Interrupted -or $New.Interrupted) { return 'en una de las dos saliste del juego' }
    ''
}

# --- What a measurement says of itself ------------------------------------------------------

# How long what the hand does takes to be seen: the click when there were enough of them (it is what is
# felt when shooting), else any mouse or keyboard event. '' without either.
function Format-JuicerInputLatency {
    param([hashtable]$Result)
    if ($null -ne $Result.ClickLatency) { return ('Del clic a la pantalla: {0:N1} ms (mediana de {1} clics).' -f $Result.ClickLatency, $Result.Clicks) }
    if ($null -ne $Result.InputLatency) { return ('De ratón o teclado a pantalla: {0:N1} ms (mediana).' -f $Result.InputLatency) }
    ''
}

# Said once wherever that figure is: it is not the whole way from the hand to the eye.
$script:InputLatencyNote = 'Es lo que tarda el PC: no cuenta el ratón ni lo que tarda el monitor en encender la imagen.'

# What holds a game whose limiter waits at the start of the frame (LimiterWait): @{ Title; Detail }, or null.
function Get-JuicerLimiterWaitNote {
    param([hashtable]$Result)
    if (-not $Result -or -not $Result.LimiterWait) { return $null }
    $fps = if ($Result.LimiterFps -gt 0) { [double]$Result.LimiterFps } else { [double]$Result.AvgFps }
    $who = 'el ritmo'
    $what = ''
    if ([string]$Result.LimiterWait -eq 'Reflex') {
        $who = 'Reflex a {0:N0} FPS' -f $fps
        # Without a pace yet (the game was open before it had one), there is only Reflex's.
        $yours = if ([int]$Result.Cap -gt 0) { ", y manda el más bajo: tu ritmo de $([int]$Result.Cap) FPS no llega a actuar" } else { '' }
        $what = "Es el tope que NVIDIA Reflex pone con G-SYNC y la sincronización vertical en una pantalla de $([int]$Result.Hz) Hz$yours. No es tu PC. "
    } elseif ([string]$Result.LimiterWait -eq 'Juego') {
        $who = 'el propio juego, a {0:N0} FPS' -f $fps
        $what = 'Es la cifra que tiene puesta en sus ajustes. '
    }
    # A run saved before LimiterTight was kept had a card with room, or it would not have a LimiterWait.
    $room = if ($Result.LimiterTight) { 'la gráfica va justa en parte de los fotogramas' } else { 'la gráfica tiene margen' }
    $tight = if ($Result.LimiterTight) { ' A tu gráfica le queda poco margen: en una escena más cargada puede bajar de ahí. Para darle aire, baja algo la calidad gráfica.' } else { '' }
    @{
        Title = "Limitado por ${who}: $room"
        Detail = "${what}En este juego la espera del límite cae al principio del fotograma y no se separa del trabajo del procesador, así que no se dice cuánto margen le queda a él.$tight"
    }
}

# The run in which the person left the game: @{ Title; Detail }, or null.
function Get-JuicerInterruptedNote {
    param([hashtable]$Result)
    if (-not $Result -or -not $Result.Interrupted) { return $null }
    @{
        Title = 'El juego no estuvo delante el {0:N0} % de la medida' -f (100 - [double]$Result.FrontPct)
        Detail = 'Al salir del juego muchos bajan sus FPS solos, así que esta medida no se usa para recomendar ni calibrar. Repítela sin salir del juego.'
    }
}

# The run played on another screen than the main one (MainHz, only saved then): @{ Title; Detail }, or null.
function Get-JuicerOtherScreenNote {
    param([hashtable]$Result)
    if (-not $Result -or [int]$Result.MainHz -le 0) { return $null }
    $title = if ([int]$Result.Hz -eq [int]$Result.MainHz) { "Has jugado en otra pantalla, no en la principal (las dos a $([int]$Result.Hz) Hz)" } else { "Has jugado en tu pantalla de $([int]$Result.Hz) Hz, no en la principal ($([int]$Result.MainHz) Hz)" }
    @{ Title = $title; Detail = 'El ritmo de los juegos se calcula para la principal, y esta medida no se usa para él. Si siempre juegas en ésta, ponla como principal en Configuración > Sistema > Pantalla.' }
}

# Where the stutters of a run came from, in one or two sentences to act on; '' with fewer than
# four or when it cannot be told. Previous is a measurement made like this one: with less than
# half the stutters since then, that is said too, whatever is left of them.
function Get-JuicerStutterHint {
    param([hashtable]$Result, [hashtable]$Previous, [object[]]$Hogs = @())
    if (-not $Result) { return '' }
    $t = [int]$Result.EventCount
    $fell = ''
    if ($Previous -and [int]$Previous.EventCount -ge 4 -and $null -ne $Result.EventCount -and $Previous.Seconds -gt 0 -and $Result.Seconds -gt 0) {
        # Fewer because it was measured for less time is not fewer.
        if (2 * $t -lt [int]$Previous.EventCount -and 2 * $t / $Result.Seconds -lt $Previous.EventCount / $Previous.Seconds -and -not (Get-JuicerCompareBlocker $Previous $Result)) {
            $fell = 'Han bajado de {0} a {1} respecto a la medida anterior: apunta a sombreadores o cargas, que sólo pasan la primera vez.' -f [int]$Previous.EventCount, $t
        }
    }
    if ($t -lt 4) { return $fell }
    $g = [int]$Result.EventGpu
    $c = [int]$Result.EventCpu
    $text = ''
    if ($null -ne $Result.VramUsedPct -and $Result.VramUsedPct -ge 95) {
        # First: it is measured, and it alone explains them.
        $text = 'La memoria de la gráfica estaba llena: baja la calidad de texturas.'
    } elseif ($g + $c -gt 0) {
        $text = if ($g -ge 0.7 * $t) {
            "$g de $t tirones vinieron de la gráfica: baja sombras, reflejos o la resolución."
        } elseif ($c -ge 0.7 * $t -and [int]$Result.EventEarly -ge 0.6 * $t) {
            "$c de $t tirones, por el lado del procesador y casi todos al principio: suele ser el juego preparando sombreadores o cargando la zona. Repite la misma escena: si bajan, era eso."
        } elseif ($c -ge 0.7 * $t) {
            $hog = @(@($Hogs) + @($Result.Hogs) | Where-Object { $_ }) | Select-Object -First 1
            "$c de $t tirones vinieron del lado del procesador: el propio juego, la carga de zonas u otro programa." + $(if ($hog) { " En segundo plano estaba $(Format-JuicerCpuHog $hog)." } else { '' })
        } else {
            "No hay un patrón: $c por el procesador y $g por la gráfica."
        }
        # The other count of the screen is of frames.
        if ([int]$Result.Stutters -gt $t) { $text += ' Los que van seguidos cuentan como uno.' }
    }
    "$text $fell".Trim()
}

# --- With and without the frame pacer --------------------------------------------------------

# Whether a run can be a side of that comparison: plugged in, with the card not throttled, without
# leaving the game, without generated frames, from the last 30 days and with the fixed counts
# (SlowFrames). With one to compare with (Like), also the same screen, driver and version of the game.
function Test-JuicerProofRun {
    param($Run, [hashtable]$Like, [datetime]$Now = (Get-Date))
    if ($Run -isnot [hashtable] -or $null -eq $Run.Cap -or -not $Run.Signature -or [double]$Run.Seconds -le 0) { return $false }
    if (@($Run.SlowFrames | Where-Object { $null -ne $_ }).Count -ne $script:SlowFrameMarks.Count) { return $false }
    if ([string]$Run.Power -ne 'AC' -or $Run.Throttled -or $Run.Interrupted -or $Run.Generated -ge 30) { return $false }
    # The pacer was set and did not act: it is neither with it nor without it.
    if ([int]$Run.Cap -gt 0 -and [double]$Run.AvgFps -gt 1.04 * [int]$Run.Cap) { return $false }
    if (-not (Test-JuicerFrameResultUsable $Run -Now $Now -MaxDays 30)) { return $false }
    if (-not $Like) { return $true }
    if ([string]$Run.Signature -ne [string]$Like.Signature -or [string]$Run.GpuDriver -ne [string]$Like.GpuDriver) { return $false }
    -not ($Run.GameBuild -and $Like.GameBuild -and [string]$Run.GameBuild -ne [string]$Like.GameBuild)
}

# When two groups of runs say something and when it may be chance. All of it is our own choice, not a standard: runs on
# each side, the least difference (hitches a minute), as a share of the larger one, how many times what
# chance alone moves those counts, and the clicks a run needs for their median to say something.
$script:ProofRuns = 2
$script:ProofLeast = 3
$script:ProofShare = 0.3
$script:ProofSigma = 2.5
$script:ProofClicks = 30

# How the values of two groups of runs differ: 1 when With is higher, -1 when it is lower, 0 when it
# cannot be said. It has to be Least or more and Share of the larger one, with two runs or more
# on both sides, and the two ranges must not touch.
function Compare-JuicerProofSide {
    param([double[]]$With, [double[]]$Without, [double]$Least, [double]$Share)
    if ($With.Count -lt $script:ProofRuns -or $Without.Count -lt $script:ProofRuns) { return 0 }
    $a = @($With | Measure-Object -Average -Minimum -Maximum)[0]
    $b = @($Without | Measure-Object -Average -Minimum -Maximum)[0]
    $gap = [Math]::Abs($a.Average - $b.Average)
    if ($gap -lt $Least -or $gap -lt $Share * [Math]::Max($a.Average, $b.Average)) { return 0 }
    if ($a.Minimum -le $b.Maximum -and $b.Minimum -le $a.Maximum) { return 0 }
    if ($a.Average -gt $b.Average) { 1 } else { -1 }
}

# The same for things that are counted (hitches): each side is the count and the minutes of each of its runs. The
# hitches of a scene come by chance, and the count of one minute differs from the next with nothing changed (by
# about its square root), so on top of that the difference has to be well over what chance gives.
function Compare-JuicerProofCount {
    param([double[]]$With, [double[]]$WithMinutes, [double[]]$Without, [double[]]$WithoutMinutes)
    if ($With.Count -lt $script:ProofRuns -or $Without.Count -lt $script:ProofRuns) { return 0 }
    $side = {
        param([double[]]$Counts, [double[]]$Minutes)
        $n = ($Counts | Measure-Object -Sum).Sum
        $t = ($Minutes | Measure-Object -Sum).Sum
        if ($t -le 0) { return @{ Rate = 0.0; Spread = 0.0; Rates = [double[]]@(0) } }
        @{ Rate = $n / $t; Spread = $n / ($t * $t); Rates = [double[]]@(for ($i = 0; $i -lt $Counts.Count; $i++) { $Counts[$i] / [Math]::Max(0.01, $Minutes[$i]) }) }
    }
    $a = & $side $With $WithMinutes
    $b = & $side $Without $WithoutMinutes
    if ([Math]::Abs($a.Rate - $b.Rate) -lt $script:ProofSigma * [Math]::Sqrt($a.Spread + $b.Spread)) { return 0 }
    Compare-JuicerProofSide $a.Rates $b.Rates $script:ProofLeast $script:ProofShare
}

# Whether the frame pacer helps this game, from its own measurements with and without it (the newest three
# of each made like the last one): @{ Kind; Severity; Title; Detail }, or null when there is nothing to
# say. Kind is Mejor, Igual, Peor, Mixto or Falta (not enough to tell yet: two of each are needed, and with fewer
# the figures are given without a verdict).
# Only two things are compared: hitches longer than one same time on both sides, and the time from the
# click (or any input) to the screen. Not the average FPS, which a cap is there to lower, nor how
# even the frames are, which with Reflex measures where the limiter waits.
# A run saved before SlowEvents was kept counts for the latency only.
# History is oldest first, the new measurement included.
function Get-JuicerPacerProof {
    param([object[]]$History, [Parameter(Mandatory)][string]$Application, [datetime]$Now = (Get-Date))
    $all = @($History | Where-Object { $_ -is [hashtable] -and $_.Application -eq $Application })
    if ($all.Count -eq 0) { return $null }
    $last = $all[$all.Count - 1]
    if (-not (Test-JuicerProofRun $last -Now $Now)) { return $null }
    $runs = @($all | Where-Object { Test-JuicerProofRun $_ $last $Now })
    $with = @($runs | Where-Object { [int]$_.Cap -gt 0 } | Select-Object -Last 3)
    $without = @($runs | Where-Object { [int]$_.Cap -eq 0 } | Select-Object -Last 3)
    $tail = 'Sólo vale si jugaste la misma escena.'
    $bench = Get-JuicerBenchNote $Application -Short
    if ($bench) { $tail = "$bench $tail" }

    # Those whose hitches were counted one by one.
    $counted = { @($_.SlowEvents | Where-Object { $null -ne $_ }).Count -eq $script:SlowFrameMarks.Count }
    $a = @($with | Where-Object $counted)
    $b = @($without | Where-Object $counted)
    # How many more it takes to tell, and that as a title.
    $moreA = [Math]::Max(0, $script:ProofRuns - $a.Count)
    $moreB = [Math]::Max(0, $script:ProofRuns - $b.Count)
    $one = { param([int]$n, [string]$who) if ($n -gt 1) { "faltan $n medidas $who" } else { "falta otra medida $who" } }
    $ask = @($(if ($moreA -gt 0) { & $one $moreA 'con él' }), $(if ($moreB -gt 0) { & $one $moreB 'sin él' })) | Where-Object { $_ }
    $title = 'Para saber si el frame pacer te ayuda ' + (@($ask) -join ' y ')
    if ($a.Count -eq 1 -and $b.Count -eq 1) { $title = 'Ya tienes una medida con el frame pacer y otra sin él: haz una más de cada para saber si te ayuda' }
    if ($without.Count -eq 0) { return @{ Kind = 'Falta'; Severity = 'Info'; Title = $title; Detail = "Quítalo, abre el juego y mide dos veces la misma escena. $tail" } }
    if ($with.Count -eq 0) { return @{ Kind = 'Falta'; Severity = 'Info'; Title = $title; Detail = "Ponlo, abre el juego y mide dos veces la misma escena. $tail" } }

    $facts = @()
    # Over what time a frame is long: a stutter for the slower of the two sides.
    $mid = (@($with) + @($without) | ForEach-Object { [double]$_.MedianMs } | Measure-Object -Maximum).Maximum
    $mark = -1
    for ($i = 0; $i -lt $script:SlowFrameMarks.Count; $i++) { if ($script:SlowFrameMarks[$i] -ge [Math]::Max(2 * $mid, $mid + 8)) { $mark = $i; break } }
    $slow = 0
    $calm = $false
    if ($mark -ge 0) {
        # With one of the sides uncounted there are only the frames to tell, and nothing to judge.
        $rate = {
            param([object[]]$List, [string]$Key)
            $n = 0.0; $t = 0.0
            foreach ($r in $List) { $n += [double]@($r[$Key])[$mark]; $t += [double]$r.Seconds / 60 }
            $n / $t
        }
        if ($a.Count -gt 0 -and $b.Count -gt 0) {
            $avgA = & $rate $a 'SlowEvents'
            $avgB = & $rate $b 'SlowEvents'
            $slow = Compare-JuicerProofCount ([double[]]@($a | ForEach-Object { @($_.SlowEvents)[$mark] })) ([double[]]@($a | ForEach-Object { [double]$_.Seconds / 60 })) ([double[]]@($b | ForEach-Object { @($_.SlowEvents)[$mark] })) ([double[]]@($b | ForEach-Object { [double]$_.Seconds / 60 }))
            $calm = $avgB -lt $script:ProofLeast
            $shown = '{0:N0}' -f $avgA
            $hitches = '{0} {1} por minuto en vez de {2:N0}' -f $shown, $(if ($shown -eq '1') { 'tirón' } else { 'tirones' }), $avgB
            $facts += 'Tirones de más de {0} ms: {1:N1} por minuto con el frame pacer y {2:N1} sin él.' -f $script:SlowFrameMarks[$mark], $avgA, $avgB
        } else {
            $facts += 'Fotogramas de más de {0} ms: {1:N1} por minuto con el frame pacer y {2:N1} sin él.' -f $script:SlowFrameMarks[$mark], (& $rate $with 'SlowFrames'), (& $rate $without 'SlowFrames')
        }
    }
    # The latency: the first of the two that both sides have in two runs or more; if neither has, the first
    # there is, only told. The median of a dozen clicks moves by itself as much as what is looked for here.
    $late = 0
    $pair = $null
    foreach ($k in 'ClickLatency', 'InputLatency') {
        $la = [double[]]@($with | Where-Object { $null -ne $_[$k] } | ForEach-Object { [double]$_[$k] })
        $lb = [double[]]@($without | Where-Object { $null -ne $_[$k] } | ForEach-Object { [double]$_[$k] })
        if ($la.Count -eq 0 -or $lb.Count -eq 0) { continue }
        if (-not $pair) { $pair = @{ Key = $k; With = $la; Without = $lb } }
        if ($k -eq 'ClickLatency') {
            $la = [double[]]@($with | Where-Object { $null -ne $_[$k] -and [int]$_['Clicks'] -ge $script:ProofClicks } | ForEach-Object { [double]$_[$k] })
            $lb = [double[]]@($without | Where-Object { $null -ne $_[$k] -and [int]$_['Clicks'] -ge $script:ProofClicks } | ForEach-Object { [double]$_[$k] })
        }
        if ($la.Count -lt $script:ProofRuns -or $lb.Count -lt $script:ProofRuns) { continue }
        $pair = @{ Key = $k; With = $la; Without = $lb }
        $late = Compare-JuicerProofSide $la $lb 2 0.1
        break
    }
    if ($pair) {
        $msA = ($pair.With | Measure-Object -Average).Average
        $msB = ($pair.Without | Measure-Object -Average).Average
        $way = if ($pair.Key -eq 'ClickLatency') { 'del clic a la pantalla' } else { 'de ratón o teclado a la pantalla' }
        $gap = [Math]::Abs($msA - $msB)
        $facts += '{0}: {1:N1} ms con él y {2:N1} ms sin él.' -f ($way.Substring(0, 1).ToUpperInvariant() + $way.Substring(1)), $msA, $msB
    }
    if ($facts.Count -eq 0) { return $null }
    # Too few to tell the hitches from chance, and the latency says nothing either: the figures, and what is missing.
    if (($moreA -gt 0 -or $moreB -gt 0) -and $late -eq 0) {
        if ($with.Count -lt $script:ProofRuns -or $without.Count -lt $script:ProofRuns) { $facts += 'Con tan pocas, una carga puntual cambia el resultado.' }
        if ($a.Count -lt $with.Count -or $b.Count -lt $without.Count) { $facts += 'Las medidas de versiones anteriores de Win Juicer no contaban los tirones así, y para esto no valen.' }
        return @{ Kind = 'Falta'; Severity = 'Info'; Title = $title; Detail = "$($facts -join ' ') $tail" }
    }

    $out = @{ Kind = 'Igual'; Severity = 'Info'; Title = 'En tus medidas no se nota una diferencia clara con el frame pacer' }
    if ($calm) { $out.Title = 'En tus medidas no se nota diferencia: el juego ya iba parejo sin él' }
    if ($slow -lt 0 -and $late -gt 0) {
        $out.Kind = 'Mixto'
        $out.Title = 'En tus medidas, menos tirones, pero {0:N0} ms más de latencia' -f $gap
    } elseif ($slow -gt 0 -and $late -lt 0) {
        $out.Kind = 'Mixto'
        $out.Title = 'En tus medidas, {0:N0} ms menos de latencia, pero más tirones: {1}' -f $gap, $hitches
    } elseif ($slow -lt 0 -or $late -lt 0) {
        $what = @($(if ($slow -lt 0) { $hitches }), $(if ($late -lt 0) { '{0:N0} ms menos {1}' -f $gap, $way })) | Where-Object { $_ }
        $out.Kind = 'Mejor'
        $out.Severity = 'Ok'
        $out.Title = 'En tus medidas, con el frame pacer va mejor: ' + (@($what) -join ' y ')
    } elseif ($slow -gt 0 -or $late -gt 0) {
        $what = @($(if ($slow -gt 0) { $hitches }), $(if ($late -gt 0) { '{0:N0} ms más {1}' -f $gap, $way })) | Where-Object { $_ }
        $out.Kind = 'Peor'
        $out.Severity = 'Medio'
        $out.Title = 'En tus medidas va peor con el frame pacer: ' + (@($what) -join ' y ') + '. Repite; si se confirma, quítaselo'
    }
    $out.Detail = "$($facts -join ' ') $tail"
    $out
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
# setting (2, windows too; -1, not known); Build, Windows' (0, not known). Proof, what this game's measurements
# with and without the frame pacer say (Get-JuicerPacerProof).
function Get-JuicerFrameFindings {
    param([Parameter(Mandatory)][hashtable]$Result, [hashtable]$Previous, [int]$RefreshHz, [object[]]$Hogs = @(), [hashtable]$Gpu, [string]$Use = '', [switch]$VSyncForced, [int]$NvVrrMode = -1, [int]$Build = 0, [hashtable]$Proof, [string]$GpuVendor = '')
    $area = "Juego: $($Result.Application)"
    # What was measured under a cap says nothing about the PC's limit, and it was saved with the measurement.
    $limit = Get-JuicerFrameLimit $Result
    # An empty list that went through an «if» arrives as null, which would be one program without a name.
    $Hogs = @($Hogs | Where-Object { $_ })
    if ($Hogs.Count -eq 0) { $Hogs = @($Result.Hogs | Where-Object { $_ }) }
    $out = @()
    $latency = ''
    # From the start of the frame, which with a limiter that waits there includes its wait: it says nothing then.
    if ($null -ne $Result.Latency -and -not $Result.LimiterWait) { $latency += " Latencia hasta pantalla: $($Result.Latency) ms de media." }
    $felt = Format-JuicerInputLatency $Result
    if ($felt) { $latency += " $felt $script:InputLatencyNote" }
    $out += New-JuicerFinding $area 'Info' ('Media {0:N0} FPS · 1 % bajo {1:N0} · 0,1 % bajo {2:N0}' -f $Result.AvgFps, $Result.Low1, $Result.Low01) ('{0:N0} fotogramas en {1:N0} s. Frametime mediano {2:N1} ms; el 1 % más lento, {3:N1} ms o más.{4}' -f $Result.Frames, $Result.Seconds, $Result.MedianMs, $Result.P99Ms, $latency)

    $note = Get-JuicerInterruptedNote $Result
    if ($note) { $out += New-JuicerFinding $area 'Medio' $note.Title $note.Detail }
    $note = Get-JuicerOtherScreenNote $Result
    if ($note) { $out += New-JuicerFinding $area 'Info' $note.Title $note.Detail }

    $told = $false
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
        if ($capChanged) { $detail += "Un límite no está para subir la media, sino para que todos los fotogramas duren lo mismo: mira el ritmo. En números, respecto al ${when}: $numbers. " }
        if ($Previous.Latency -and $Result.Latency -and -not $Previous.LimiterWait -and -not $Result.LimiterWait) { $detail += 'Latencia hasta pantalla: {0} → {1} ms. ' -f $Previous.Latency, $Result.Latency }
        if ($Previous.ClickLatency -and $Result.ClickLatency) { $detail += 'Del clic a la pantalla: {0:N1} → {1:N1} ms. ' -f $Previous.ClickLatency, $Result.ClickLatency }
        elseif ($Previous.InputLatency -and $Result.InputLatency) { $detail += 'De ratón o teclado a pantalla: {0} → {1} ms. ' -f $Previous.InputLatency, $Result.InputLatency }
        if ($null -ne $Previous.Steady -and $null -ne $Result.Steady) { $detail += 'Ritmo: {0} → {1} % de los fotogramas en su sitio; de un fotograma al siguiente, {2:N2} → {3:N2} ms. ' -f $Previous.Steady, $Result.Steady, $Previous.JitterMs, $Result.JitterMs }
        if ($null -ne $Previous.QueueMs -and $null -ne $Result.QueueMs) { $detail += 'Cola delante de la gráfica: {0:N1} → {1:N1} ms. ' -f $Previous.QueueMs, $Result.QueueMs }
        $detail += 'Antes, {0}; ahora, {1}. ' -f (Format-JuicerPacerState $Previous), (Format-JuicerPacerState $Result)
        # Another cap does not compare the PC, but it does tell whether the cap is worth it.
        if ($capChanged -and $Proof -and $Proof.Kind -ne 'Falta') {
            $told = $true
            $sev = $Proof.Severity
            $title = $Proof.Title
            $detail += $Proof.Detail
        } else {
            $detail += 'Sólo vale si mediste la misma escena con los mismos ajustes del juego. Para fiarte, repite la misma escena dos o tres veces: menos de un 3 % en la media, o de un 10 % en el 1 % bajo, puede ser casualidad.'
        }
        $out += New-JuicerFinding $area $sev $title $detail
    }
    if ($Proof -and -not $told) { $out += New-JuicerFinding $area $Proof.Severity $Proof.Title $Proof.Detail }

    # Pacing: how far the slow frames are from the average.
    $ratio = if ($Result.AvgFps -gt 0) { $Result.Low1 / $Result.AvgFps } else { 1 }
    $perMin = if ($Result.Seconds -gt 0) { 60 * $Result.Stutters / $Result.Seconds } else { 0 }
    $hint = Get-JuicerStutterHint $Result $Previous $Hogs
    $why = if ($hint) { $hint } else { 'Lo habitual: shaders que se compilan la primera vez que ves algo (repite la medida: si mejora, era eso), la VRAM llena (baja la calidad de texturas), el juego en un disco duro, o algo en segundo plano. La RAM sin XMP y un solo módulo también se notan aquí: míralo en el diagnóstico.' }
    # The two are not the same thing: a stutter is 8 ms over the median, and from some 125 FPS up the slowest 1 % is far from the
    # average with no frame long enough for one. So it is only called stutters where there are, by the very number shown.
    $count = [int][Math]::Round($perMin, [MidpointRounding]::AwayFromZero)
    $many = '{0} {1} por minuto' -f $count, $(if ($count -eq 1) { 'tirón' } else { 'tirones' })
    if ($perMin -gt 20 -or ($ratio -lt 0.5 -and $count -ge 1)) {
        $out += New-JuicerFinding $area 'Alto' ('Frametimes irregulares: {0}, y el 1 % bajo es el {1:N0} % de la media' -f $many, (100 * $ratio)) $why
    } elseif ($perMin -gt 5 -or ($ratio -lt 0.65 -and $count -ge 1)) {
        $out += New-JuicerFinding $area 'Medio' ('Algún tirón: {0} por minuto; el 1 % bajo es el {1:N0} % de la media' -f $count, (100 * $ratio)) $why
    } elseif ($ratio -lt 0.65) {
        $calm = if ([int]$Result.Stutters -gt 0) { 'Casi sin tirones' } else { 'Sin tirones' }
        $title = if ($ratio -lt 0.5) { "$calm, pero el ritmo es irregular: el 1 % bajo es el {0:N0} % de la media" } else { "$calm, pero el ritmo varía: el 1 % bajo es el {0:N0} % de la media" }
        $text = if ([int]$Result.Stutters -gt 0) { 'Casi ningún fotograma' } else { 'Ningún fotograma' }
        $text = "$text se alargó lo bastante para notarse como un parón (el 1 % más lento, {0:N1} ms o más). " -f $Result.P99Ms
        $sev = 'Info'
        if ($Result.LimiterWait) {
            $text += 'En este juego la espera del límite cae al principio del fotograma y los tiempos varían por diseño: no hay nada que arreglar.'
        } else {
            $sev = if ($ratio -lt 0.5) { 'Medio' } else { 'Bajo' }
            $text += $(if ([int]$Result.Cap -gt 0) { 'Si lo notas poco fluido, calibra su frame pacer.' } else { 'Si lo notas poco fluido, prueba con el frame pacer.' })
        }
        $out += New-JuicerFinding $area $sev ($title -f (100 * $ratio)) $text
    } else {
        $out += New-JuicerFinding $area 'Ok' ('Frametimes estables: el 1 % bajo es el {0:N0} % de la media' -f (100 * $ratio)) $hint
    }

    # What sets the frame rate.
    $capped = $RefreshHz -gt 0 -and $Result.VSync -ge 50 -and [Math]::Abs($Result.AvgFps - $RefreshHz) -le 0.03 * $RefreshHz
    if ($capped) {
        $out += New-JuicerFinding $area 'Info' "Limitado por la sincronización vertical a $RefreshHz Hz" "Imagen sin cortes, con algo más de latencia. Con G-Sync o FreeSync, mejor VSync en el panel de la gráfica y un límite a $(Get-JuicerVrrPacerCap $RefreshHz) FPS."
    } elseif ($Result.LimiterWait) {
        $by = Get-JuicerLimiterWaitNote $Result
        $out += New-JuicerFinding $area 'Info' $by.Title $by.Detail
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
        $out += New-JuicerFinding $area 'Medio' ('Puede que el VRR no esté actuando en este juego: el {0} % de los fotogramas pasa por el escritorio ({1})' -f (100 - $Result.DirectPct), $Result.PresentMode) ('Lo seguro es que el juego presente directo a la pantalla: pon pantalla completa exclusiva en sus opciones. Con NVIDIA también vale el panel: «Configurar G-SYNC» > «Activar para el modo ventana y pantalla completa». Si ves cortes o tirones, puede ser por esto. ' + (Get-JuicerVrrCheckText $GpuVendor)).Trim()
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
# the graphics card not throttled and the game in front all along. What cannot be told (no date, no signature, no
# power source) is taken as usable: it is only discarded for what is known against it.
function Test-JuicerFrameResultUsable {
    param($Result, [string]$Signature = '', [int]$Hz = 0, [datetime]$Now = (Get-Date), [int]$MaxDays = 60)
    if ($Result -isnot [hashtable]) { return $false }
    if ($Result.Throttled -or $Result.Interrupted -or [string]$Result.Power -eq 'DC') { return $false }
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
# Held, saved with the measurement, knows better than those 90 %: with a limiter that waits at the start of the
# frame, the frames vary around a cap that is held (Test-JuicerPaceKept). And when it was Reflex or the game's own
# limiter that kept the game under Win Juicer's cap (or with none set yet), the run says as much as they let
# through, and nothing against it.
function Get-JuicerPaceEvidence {
    param([string]$Application, [string]$Signature = '', [int]$Hz = 0, [string]$Priority = 'Fluidez', [datetime]$Now = (Get-Date))
    $e = @{ Result = $null; Proven = 0; Held = 0 }
    $all = @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application })
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        $r = $all[$i]
        if ($r.Generated -ge 30 -or -not (Test-JuicerFrameResultUsable $r $Signature $Hz $Now)) { continue }
        $cap = [int]$r.Cap
        $kept = $r.Held -eq $true -or [double]$r.Fps90 -ge 0.97 * $cap
        if ([string]$r.LimiterWait -in 'Reflex', 'Juego' -and ($cap -le 0 -or -not $kept)) {
            if ([int]$r.LimiterFps -gt $e.Proven) { $e.Proven = [int]$r.LimiterFps }
            continue
        }
        if ($cap -le 0 -or -not $kept) { $e.Result = $r; break }
        if ($cap -gt $e.Proven) { $e.Proven = $cap }
        # An old measurement does not say who chose its cap.
        if ($r.ManualCap -eq $false -and [string]$r.Priority -eq $Priority -and $cap -gt $e.Held) { $e.Held = $cap }
    }
    $e
}

# The best average FPS this game reached without a frame pacer (Cap saved as 0),
# on this monitor: what the PC can do, to keep a calibration from setting a
# multiple of the refresh rate nobody has seen it reach. 0 when unknown.
# One that Reflex or the game's own limit was holding is no free run.
function Get-JuicerBestUnpacedFps {
    param([string]$Application, [string]$Signature = '', [int]$Hz = 0, [datetime]$Now = (Get-Date))
    $best = 0.0
    foreach ($r in @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $Application -and $null -ne $_.Cap -and [int]$_.Cap -eq 0 })) {
        if ($r.LimiterWait -or $r.Generated -ge 30 -or -not (Test-JuicerFrameResultUsable $r $Signature $Hz $Now)) { continue }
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

# The frames of the last measurement, one line each as PresentMon wrote them: what somebody who knows
# needs to look into an odd result, or to open it in another program. One file, the last one's.
function Get-JuicerRawCapturePath { Join-Path (Get-JuicerHome) 'ultima-medida.csv' }

# Keeps the header and the game's own lines (its name and process number) of a PresentMon file: the other
# programs that were open are nobody's business. Never stops a measurement: what fails goes to the log.
function Save-JuicerRawCapture {
    param([Parameter(Mandatory)][string]$Csv, [Parameter(Mandatory)][string]$Application, [Parameter(Mandatory)][string]$ProcessId, [int64]$MaxBytes = 20971520)
    $path = Get-JuicerRawCapturePath
    $new = "$path.nuevo"
    $reader = $null
    $writer = $null
    try {
        $reader = New-Object IO.StreamReader $Csv
        $head = $reader.ReadLine()
        $names = @([string]$head -split ',' | ForEach-Object { $_.Trim().Trim('"') })
        $app = [Array]::IndexOf($names, 'Application')
        $id = [Array]::IndexOf($names, 'ProcessID')
        if ($app -lt 0 -or $id -lt 0) { throw 'el archivo no dice de qué programa es cada línea' }
        $writer = New-Object IO.StreamWriter $new, $false, (New-Object Text.UTF8Encoding $false)
        $writer.WriteLine($head)
        $size = $head.Length + 2
        $comma = [char[]]','
        # Only as many cells as needed: there are thousands of lines of thirty.
        $cells = [Math]::Max($app, $id) + 2
        while ($null -ne ($line = $reader.ReadLine())) {
            $f = $line.Split($comma, $cells)
            if ($f.Count -le [Math]::Max($app, $id)) { continue }
            if ($f[$id].Trim('"') -ne $ProcessId -or $f[$app].Trim('"') -ne $Application) { continue }
            $size += $line.Length + 2
            if ($size -gt $MaxBytes) { break }
            $writer.WriteLine($line)
        }
        $writer.Dispose()
        $writer = $null
        Move-Item -LiteralPath $new -Destination $path -Force -ErrorAction Stop
    } catch {
        Write-JuicerLog "Sin guardar los datos de la medida: $($_.Exception.GetBaseException().Message)"
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($writer) { $writer.Dispose() }
        Remove-Item -LiteralPath $new -Force -ErrorAction SilentlyContinue
    }
}

# Whose is that file: @{ Path; Application; Date }, or null when there is none.
function Get-JuicerRawCapture {
    $path = Get-JuicerRawCapturePath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $first = @(Get-Content -LiteralPath $path -TotalCount 2 -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Csv)
        if ($first.Count -eq 0) { return $null }
        return @{ Path = $path; Application = [string]$first[0].Application; Date = (Get-Item -LiteralPath $path).LastWriteTime }
    } catch {
        Write-JuicerLog "ultima-medida.csv no se puede leer ahora: $_"
    }
    $null
}

# What a game's shaders depend on that is not as it was in its last measurement: @{ Driver; Game; Text }
# (Text, «el driver de la gráfica y el juego»), or null. A game rebuilds them after a change of either, and
# until it is done it stutters. Only what is known now and was known then. Ask before measuring: a
# measurement saves the new values. Path, the game's .exe (without it, the one that is open).
function Get-JuicerShaderChange {
    param([Parameter(Mandatory)][string]$Exe, [string]$Path)
    $name = ConvertTo-JuicerExeName $Exe
    $last = Get-JuicerPreviousFrameResult $name
    if (-not $last) { return $null }
    $gpu = Get-JuicerMainGpu
    $driver = [bool]($gpu -and $gpu.DriverVersion -and $last.GpuDriver -and [string]$gpu.DriverVersion -ne [string]$last.GpuDriver)
    $game = $false
    if ($last.GameBuild) {
        $build = ''
        try { $build = [string](Get-JuicerGameBuild $name $Path) } catch { Write-JuicerLog "Sin la versión de ${name}: $_" }
        # «steam:123» and «exe:1.2» are two ways of naming a version: one does not say anything of the other.
        $game = [bool]($build -and ($build -split ':')[0] -eq ([string]$last.GameBuild -split ':')[0] -and $build -ne [string]$last.GameBuild)
    }
    if (-not $driver -and -not $game) { return $null }
    @{ Driver = $driver; Game = $game; Text = (@($(if ($driver) { 'el driver de la gráfica' }), $(if ($game) { 'el juego' })) | Where-Object { $_ }) -join ' y ' }
}

# The same as a warning for whoever is about to measure or calibrate; '' when there is nothing to say.
function Get-JuicerShaderWarning {
    param([Parameter(Mandatory)][string]$Exe, [string]$Path)
    $c = Get-JuicerShaderChange $Exe $Path
    if (-not $c) { return '' }
    $text = "Desde tu última medida ha cambiado $($c.Text). Las primeras partidas pueden dar tirones mientras el juego prepara otra vez sus sombreadores: juega una antes de medir."
    if ($c.Driver -and [string](Get-JuicerMainGpu).Vendor -eq 'NVIDIA') { $text += ' La NVIDIA app reciente tiene una opción en beta que rehace los sombreadores de DirectX 12 con el PC en reposo.' }
    $text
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
# FrontPct is how much of it the game's window was in front (null, not known): under 90 % the person left
# it, and the run is Interrupted. MainHz, the main screen's Hz when the game was on another one (Monitor
# and Hz are always of the one it was on). GameBuild, the game's version. LimiterWait, which limiter
# held it by waiting at the start of the frame (Ritmo, Reflex, Juego or ''), and LimiterFps at what; LimiterTight, that
# the card was short of room all the same; Held, whether it held Win Juicer's cap. They are worked out once, here: a run
# saved before a rule changed keeps what it said then for as long as it counts (60 days, Test-JuicerFrameResultUsable).
function Set-JuicerFrameContext {
    param([hashtable]$Result, [object[]]$Limits = @(), [hashtable]$Monitor, [int]$Hz = 0, [object[]]$Hogs = @(), [hashtable]$Gpu, [hashtable]$Card, $FrontPct = $null, [int]$MainHz = 0)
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
    $tech = $null
    try {
        $tech = Get-JuicerGameTech ([string]$Result.Application)
        $Result.FgPossible = [string](Get-JuicerFrameGenName $tech)
    } catch { Write-JuicerLog "Sin mirar la generación de fotogramas: $_" }
    $Result.GpuUsed = $(if ($Card) { [string]$Card.Used } else { '' })
    $Result.GpuBetter = $(if ($Card) { [string]$Card.Better } else { '' })
    $Result.GameBuild = ''
    try { $Result.GameBuild = [string](Get-JuicerGameBuild ([string]$Result.Application)) } catch { Write-JuicerLog "Sin la versión del juego: $_" }
    $Result.FrontPct = $FrontPct
    $Result.Interrupted = $null -ne $FrontPct -and [double]$FrontPct -lt 90
    $Result.MainHz = $MainHz
    # With the caps known, what held the frames can be told, and so what the limit was.
    $caps = @(@{ Kind = 'Ritmo'; Fps = $Result.Cap })
    # A game open before it had its pace has no cap over Reflex's, only the refresh. And Reflex caps with G-SYNC, which can be off for one game alone.
    $over = if ($Result.Cap -gt 0) { $Result.Cap } else { $Hz }
    $reflex = Get-JuicerReflexCapSource ([string]$Result.Application) $over $Hz $Result.Use $(if ($mainGpu) { [string]$mainGpu.Vendor } else { '' }) $tech
    if ($reflex -and -not (Get-JuicerGameVrrOff ([string]$Result.Application))) { $caps += @{ Kind = 'Reflex'; Fps = $reflex.Cap } }
    try {
        $own = Get-JuicerUnrealLimit ([string]$Result.Application)
        if ($own) { $caps += @{ Kind = 'Juego'; Fps = [double]$own.Limit } }
    } catch { Write-JuicerLog "Sin el límite del propio juego: $_" }
    $wait = Get-JuicerLimiterWait $Result $caps
    $Result.LimiterWait = $(if ($wait) { $wait.Kind } else { '' })
    $Result.LimiterFps = $(if ($wait) { $wait.Fps } else { $null })
    $Result.LimiterTight = [bool]($wait -and $wait.Tight)
    $Result.Held = $Result.Cap -gt 0 -and (Test-JuicerPaceKept $Result $Result.Cap)
    $Result.Limit = Get-JuicerFrameLimit $Result
}

# --- The key that did not get through ------------------------------------------------------

# Some games keep the keyboard for themselves: Windows says the key is ours and it never arrives. Remembered
# with the game (NoKey, in frame-pacer.json), so that the countdown is offered to it from then on.
function Test-JuicerGameNoKey {
    param([string]$Exe)
    $g = (Read-JuicerPacer).Games[(ConvertTo-JuicerExeName $Exe)]
    [bool]($g -is [hashtable] -and $g.NoKey)
}

# Whether the game is open, for somebody who waits for it to be played: what cannot be told counts as open, so that
# a reading that fails never ends the wait.
function Test-JuicerGameOpen {
    param([Parameter(Mandatory)][string]$Exe)
    $b = Get-JuicerBackend
    if (-not $b.ProcRunning) { return $true }
    try { return [bool](& $b.ProcRunning $Exe) } catch { Write-JuicerLog "No se pudo ver si $Exe está abierto: $_" }
    $true
}

function Set-JuicerGameNoKey {
    param([Parameter(Mandatory)][string]$Exe, [bool]$On)
    if ((Test-JuicerGameNoKey $Exe) -eq $On) { return }
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        Set-JuicerPacerGameField $state (ConvertTo-JuicerExeName $Exe) 'NoKey' $(if ($On) { $true } else { $null })
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# What the notification says when it ends, for somebody who is still in the game.
function Format-JuicerMeasureToast {
    param([hashtable]$Result)
    $tip = Find-JuicerGameTip ([string]$Result.Application)
    $name = if ($tip) { $tip.Name } else { [string]$Result.Application -replace '\.exe$', '' }
    $rate = if ($Result.Seconds -gt 0) { [Math]::Round(60 * $Result.Stutters / $Result.Seconds) } else { 0 }
    '{0}: {1:N0} FPS de media, {2:N0} {3} por minuto. Detalles en Win Juicer.' -f $name, $Result.AvgFps, $rate, $(if ($rate -eq 1) { 'tirón' } else { 'tirones' })
}

# Records every application for Seconds after Delay, then works out which one
# was the game. OnStatus is told what is happening each second. Returns the
# findings; callers wrap them in @(). A measurement of something that may not be the game
# (nobody asked for it, it was not in front and it is not a known one) is shown and not saved.
# With WaitKey it starts when Ctrl+Shift+F10 is pressed inside the game, with no countdown (Delay is not
# used); pressing it again while measuring cancels. If another program has that key, it counts 20
# seconds down instead; after five minutes without it, or when the game closes, nothing is measured. The person is in the
# game and does not see this window, so everything is heard there: one beep is the start (by key or at the end of the
# countdown), two are the end and three that it did not go as asked, these two with a notification.
function Invoke-JuicerFrameCapture {
    param([int]$Seconds = 60, [int]$Delay = 10, [string]$Process, [scriptblock]$OnStatus, [switch]$NoFrameGenWarning, [switch]$WaitKey)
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
    $smiOut = "$csv.gpu"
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
    # Looks at the window in front while measuring; per process number, how many times it was its own, and on which screen.
    $looks = 0
    $front = @{}
    $screens = @{}
    $keyOn = $false
    $cancelled = $false
    $cut = $false
    try {
        if ($WaitKey) {
            $noKey = 'Esa combinación la usa otro programa: se empieza con una cuenta atrás de 20 segundos.'
            $noKeyToast = 'La tecla la usa otro programa: se mide solo dentro de 20 segundos.'
            $noKeyWhat = 'Para empezar con la tecla, cierra ese programa. Si no sabes cuál es, elige la cuenta atrás.'
            try {
                $keyOn = [bool](& $b.HotKeyStart)
            } catch {
                Write-JuicerLog "Sin la tecla para empezar a medir: $_"
                $noKey = 'No se ha podido usar la tecla: se empieza con una cuenta atrás de 20 segundos.'
                $noKeyToast = 'No se ha podido usar la tecla: se mide solo dentro de 20 segundos.'
                $noKeyWhat = ''
            }
            if ($keyOn) {
                $Delay = 0
                $pressed = $false
                # Whether the game was seen open, whether it was at the last look, and how many looks in a row it has been gone.
                $seen = $false
                $open = $false
                $gone = 0
                for ($i = 0; $i -lt $script:HotKeyPolls; $i++) {
                    if ([int](& $b.HotKeyPresses) -gt 0) { $pressed = $true; break }
                    # Every five seconds. Once closed there is nothing to wait for; twice, because some start again by themselves.
                    if ($Process -and $i % 25 -eq 0) {
                        $open = Test-JuicerGameOpen $Process
                        if ($open) { $seen = $true; $gone = 0 } else { $gone++ }
                        if ($seen -and $gone -ge 2) { break }
                    }
                    if ($i % 5 -eq 0) { & $say "Ponte en tu escena y pulsa $script:HotKeyName" }
                    Start-Sleep -Milliseconds 200
                }
                if ($pressed) { & $b.Beep 1 }
                # Without a game named there is nobody to remember it for. And one that was not open did not swallow the key.
                if ($Process -and ($pressed -or $open)) { try { Set-JuicerGameNoKey $Process (-not $pressed) } catch { Write-JuicerLog "Sin guardar si $Process deja pasar la tecla: $_" } }
                if (-not $pressed) {
                    $title = 'No se pulsó la tecla en 5 minutos: no se ha medido nada'
                    $why = 'Si la pulsaste y no sonó, este juego no la deja pasar: la próxima vez, elige la cuenta atrás.'
                    if ($Process -and $open) {
                        $why = 'Si la pulsaste y no sonó, este juego no la deja pasar: la próxima vez se usará la cuenta atrás.'
                    } elseif ($seen) {
                        $title = 'El juego se ha cerrado antes de empezar: no se ha medido nada'
                        $why = 'Ábrelo y vuelve a medir.'
                    } elseif ($Process) {
                        $title = 'El juego no estaba abierto: no se ha medido nada'
                        $why = "En 5 minutos no se ha visto $Process en marcha. Ábrelo y vuelve a medir."
                    }
                    & $b.Beep 3
                    Show-JuicerToast "$title."
                    return (New-JuicerFinding $(if ($Process) { "Juego: $Process" } else { 'Juego' }) 'Medio' $title $why)
                }
            } else {
                $Delay = 20
                & $say $noKey
                & $b.Beep 3
                Show-JuicerToast $noKeyToast
                New-JuicerFinding $(if ($Process) { "Juego: $Process" } else { 'Juego' }) 'Info' $noKey.TrimEnd('.') $noKeyWhat
            }
        }
        $argList = @('--output_file', "`"$csv`"", '--timed', $Seconds, '--terminate_after_timed', '--stop_existing_session',
            '--session_name', 'WinJuicer', '--no_console_stats', '--exclude', 'dwm.exe', '--track_frame_type')
        if ($Delay -gt 0) { $argList += @('--delay', $Delay) }
        if ($Process) { $argList += @('--process_name', "`"$Process`"") }
        $p = Start-Process -FilePath $pm -ArgumentList $argList -WindowStyle Hidden -PassThru

        # From here on: pressed twice in a row to start is not pressed again to cancel.
        $pressesAtStart = if ($keyOn) { [int](& $b.HotKeyPresses) } else { 0 }
        $before = $null
        $beforeAt = $null
        $start = Get-Date
        $limit = $start.AddSeconds($Delay + $Seconds + 30)
        while (-not $p.HasExited -and (Get-Date) -lt $limit) {
            if ($keyOn -and [int](& $b.HotKeyPresses) -gt $pressesAtStart) { $cancelled = $true; break }
            $elapsed = ((Get-Date) - $start).TotalSeconds
            if ($elapsed -lt $Delay) {
                & $say ('Empieza en {0:N0} s: vuelve al juego y juega con normalidad.' -f ($Delay - $elapsed))
            } else {
                if ($null -eq $before) {
                    # The end of a countdown is heard as the key is: without it, nothing in the game says when it starts.
                    if ($Delay -gt 0) { & $b.Beep 1 }
                    $before = @(Get-JuicerProcessCpu)
                    $beforeAt = Get-Date
                    if (Test-Path -LiteralPath $smi) {
                        $smiProc = Start-Process -FilePath $smi -ArgumentList @("--query-gpu=$script:GpuQuery", '--format=csv,noheader,nounits', '-l', '1', '-f', "`"$smiOut`"") -WindowStyle Hidden -PassThru
                    }
                }
                & $say ('Midiendo: quedan {0:N0} s.' -f [Math]::Max(0, $Delay + $Seconds - $elapsed))
                # Whose window is in front, which is how the game is told from a video on the other screen, and
                # whether the person left it. Not during the countdown: that is Win Juicer itself.
                try {
                    $w = & $b.ForegroundWindow
                    $looks++
                    $id = [int]$w.Pid
                    if ($id -gt 0) {
                        $front[$id] = 1 + [int]$front[$id]
                        if (-not $screens.ContainsKey($id)) { $screens[$id] = @{} }
                        if ($w.Device) { $screens[$id][[string]$w.Device] = 1 + [int]$screens[$id][[string]$w.Device] }
                    }
                } catch {
                    Write-Verbose "Sin la ventana en primer plano: $_"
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
        # Only registered while it does something.
        if ($keyOn) { $keyOn = $false; & $b.HotKeyStop }
        if ($cancelled) {
            Show-JuicerToast 'Medida cancelada: no se ha guardado nada.'
            return (New-JuicerFinding $(if ($Process) { "Juego: $Process" } else { 'Juego' }) 'Info' 'Medida cancelada: no se ha guardado nada' "Has vuelto a pulsar $script:HotKeyName mientras se medía.")
        }
        $exitedByItself = $p.HasExited
        if (-not $exitedByItself) { $cut = $true; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        # PresentMon gone early with an error (no admin rights, say): no point sampling or waiting more.
        if ($exitedByItself -and $p.ExitCode -ne 0) { throw "PresentMon terminó con el código $($p.ExitCode). ¿Le falta permiso de administrador?" }
        $after = @(Get-JuicerProcessCpu -Paths)
        $sampled = if ($beforeAt) { ((Get-Date) - $beforeAt).TotalSeconds } else { 0 }
        if ($smiProc -and -not $smiProc.HasExited) { Stop-Process -Id $smiProc.Id -Force -ErrorAction SilentlyContinue }
        # From here the person can stop playing the scene, whatever comes out of it.
        & $b.Beep 2
        & $say 'Analizando los fotogramas…'
        [void]$p.WaitForExit(3000)
        if ($p.HasExited -and $p.ExitCode -ne 0) { throw "PresentMon terminó con el código $($p.ExitCode). ¿Le falta permiso de administrador?" }
        $rows = if (Test-Path -LiteralPath $csv) { @(Import-Csv -LiteralPath $csv) } else { @() }
        $library = @()
        if (-not $Process) { try { $library = @(Get-JuicerKnownGameExes) } catch { Write-JuicerLog "Sin la lista de juegos: $_" } }
        $game = Find-JuicerGameRows $rows $Process $front $library
        $result = Measure-JuicerFrames $game.Rows
        if (-not $result) {
            Show-JuicerToast 'No se ha medido nada: no se ha detectado ningún juego en marcha.'
            return (New-JuicerFinding 'Juego' 'Medio' 'No se ha detectado ningún juego en marcha' 'Empieza la medida y vuelve al juego antes de que acabe la cuenta atrás. Si el juego está abierto, ponlo en primer plano y que no esté en un menú en pausa.')
        }
        $result.Date = (Get-Date).ToString('s')
        $hw = Get-JuicerHardwareProfile
        $gamePid = [int]$game.Rows[0].ProcessID
        $hz = @(Get-JuicerDisplays | Where-Object { $_.Primary } | Select-Object -First 1)
        $refresh = if ($hz.Count -gt 0) { [int]$hz[0].Hz } else { 0 }
        $mainRefresh = $refresh
        $own = @($after | Where-Object { $_.Path -and $_.Name -eq ($result.Application -replace '\.exe$', '') }) | Select-Object -First 1
        $gameDir = if ($own) { Get-JuicerGameFolder $own.Path } else { '' }
        $hogs = if ($before) { @(Get-JuicerCpuHogs $before $after $sampled ([int]$hw.Cpu.Threads) $result.Application -GameDir $gameDir) } else { @() }
        Add-JuicerHogServices $hogs
        $gpu = if (Test-Path -LiteralPath $smiOut) { ConvertFrom-JuicerGpuSamples ([IO.File]::ReadAllLines($smiOut)) } else { $null }
        $card = Get-JuicerGameGpu $adapters $engines.ToArray() $memory.ToArray() $gamePid
        # The game was on the other card: nvidia-smi's figures are of one that was doing nothing.
        if ($card.Better) { $gpu = $null }
        if (-not $gpu -and $null -ne $card.VramUsedPct) { $gpu = @{ VramUsedPct = $card.VramUsedPct } }
        # The chart is shown now, not kept: the history stays small. Of the stutters, only their counts are.
        $series = $result.Series
        $result.Remove('Series')
        $result.Remove('Events')
        $now = @()
        try { $now = @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq ([string]$result.Application).ToLowerInvariant() -and $_.Fps }) } catch { Write-JuicerLog "Sin frame pacer: $_" }
        $mon = $null
        try { $mon = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
        # The screen the game was on, when it was another one: its Hz and how it is used are what this run was made with.
        $mainHz = 0
        $mine = [int]$front[$gamePid]
        if ($mine -ge 10 -and $hz.Count -gt 0) {
            $where = @($screens[$gamePid].GetEnumerator() | Where-Object { 2 * $_.Value -gt $mine }) | Select-Object -First 1
            if ($where -and [string]$where.Key -ne [string]$hz[0].Device) {
                $other = $null
                try { $other = @(Get-JuicerMonitors | Where-Object { [string]$_.Display.Device -eq [string]$where.Key }) | Select-Object -First 1 } catch { Write-JuicerLog "Sin la pantalla del juego: $_" }
                if ($other) {
                    # Two equal ones used the same way are the same for the pace.
                    if ((Get-JuicerLimitSignature $other) -ne (Get-JuicerLimitSignature $mon)) { $mainHz = $refresh }
                    $mon = $other
                    $refresh = [int]$other.Display.Hz
                }
            }
        }
        # Never in front is a Store game (its window belongs to another program): then it says nothing.
        $frontPct = if ($mine -gt 0 -and $looks -gt 0) { [Math]::Round(100 * $mine / $looks) } else { $null }
        Set-JuicerFrameContext $result $now $mon $refresh $hogs $gpu $card -FrontPct $frontPct -MainHz $mainHz
        # Compared with the last one made like this one; without any, with the last one, saying why it is not the same.
        $history = @(Read-JuicerFrameHistory | Where-Object { $_.Application -eq $result.Application })
        $previous = Get-JuicerComparableFrameResult $history $result
        if (-not $previous -and $history.Count -gt 0) { $previous = $history[$history.Count - 1] }
        $sure = $game.How -ne 'Mayor'
        if ($sure) {
            Save-JuicerRawCapture $csv $result.Application ([string]$game.Rows[0].ProcessID)
            try {
                Save-JuicerFrameResult $result
            } catch {
                Write-JuicerLog "Medida de $($result.Application) sin guardar: $_"
                New-JuicerFinding "Juego: $($result.Application)" 'Medio' 'Esta medida no se ha podido guardar' "Lo que se ha medido es bueno y está aquí debajo, pero no contará para comparar ni para calibrar. $_"
            }
        } else {
            New-JuicerFinding "Juego: $($result.Application)" 'Medio' "Se ha medido $($result.Application). ¿No es tu juego?" 'No tenía su ventana delante ni está entre los juegos que Win Juicer ha encontrado: es sólo el programa que más fotogramas mostró, así que esta medida no se guarda ni cuenta para nada. Si no es tu juego, repite y vuelve a él antes de que acabe la cuenta atrás, o elígelo en «Juegos» y mídelo desde su página.'
        }
        Show-JuicerToast (Format-JuicerMeasureToast $result)
        Write-JuicerLog ('FPS {0}: media {1}, 1 % {2}, 0,1 % {3}' -f $result.Application, $result.AvgFps, $result.Low1, $result.Low01)
        $told = @{ NvVrrMode = -1; Build = (Get-JuicerWindowsBuild); GpuVendor = (Get-JuicerMainGpuVendor) }
        try { $s = & (Get-JuicerBackend).PacerState; if ($s -and $null -ne $s.NvVrrMode) { $told.NvVrrMode = [int]$s.NvVrrMode } } catch { Write-JuicerLog "Sin el estado de G-SYNC: $_" }
        # Over the refresh rate the pacer turns it off instead; in prudent mode, or with G-SYNC off for this game, it leaves it alone.
        $told.VSyncForced = $now.Count -gt 0 -and [int]$now[0].Fps -le $mainRefresh -and (Get-JuicerVsyncSource $result.Application $result.Use) -eq 'Driver'
        if ($sure) { try { $told.Proof = Get-JuicerPacerProof (@($history) + $result) $result.Application } catch { Write-JuicerLog "Sin comparar con y sin el frame pacer: $_" } }
        Get-JuicerFrameFindings $result $previous $refresh $hogs $gpu $result.Use @told
        $targetMs = if ($now.Count -gt 0) { 1000 / $(if ($now[0].Exact -gt 0 -and $now[0].Backend -eq 'rtss') { [double]$now[0].Exact } else { [double]$now[0].Fps }) } else { 0 }
        $chart = New-JuicerFrameChartFinding $result $series $targetMs
        if ($chart) {
            $chart
            if ($sure) { try { Save-JuicerFrameChart $result.Application $chart.Chart } catch { Write-JuicerLog "Sin guardar la gráfica: $_" } }
        }
        # Nor is a pace proposed for what does not get one (Minecraft, whose program is Java's), or judged by a run
        # in which the person was out of the game, or that was made on another screen: it is for the main one, and
        # the other's V-Sync would pass for a PC that cannot hold it.
        if (-not $sure -or $result.Interrupted -or $mainHz -gt 0 -or (Test-JuicerSharedExe $result.Application)) { return }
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
        # Whatever happens (an error, the window closing and stopping the task): no key, process or temp file is left behind.
        if ($keyOn) { try { & $b.HotKeyStop } catch { Write-JuicerLog "Sin soltar la tecla: $_" } }
        try { if ($p -and -not $p.HasExited) { $cut = $true } } catch { Write-Verbose "Sin saber si PresentMon sigue: $_" }
        foreach ($proc in $p, $smiProc) {
            if ($proc) {
                try { if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } } catch { Write-Verbose "Sin parar el proceso: $_" }
            }
        }
        # A trace outlives the program that asked for it: cancelled, Windows would go on recording every frame
        # until the next measurement or restart.
        if ($cut) { try { [void](Invoke-JuicerNative 'logman.exe' @('stop', 'WinJuicer', '-ets')) } catch { Write-JuicerLog "Sin cerrar el registro de PresentMon: $_" } }
        Remove-Item -LiteralPath $csv, $smiOut -Force -ErrorAction SilentlyContinue
    }
}
