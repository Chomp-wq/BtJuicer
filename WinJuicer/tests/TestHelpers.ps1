# Shared by the test files: a fresh module, a throwaway journal, and an
# in-memory machine with a fake powercfg and bcdedit behind it.

function Initialize-JuicerTest {
    $env:WINJUICER_HOME = Join-Path ([IO.Path]::GetTempPath()) ('wjtest-' + [guid]::NewGuid().ToString('N'))
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1') -Force
}

# A tiny model of the machine powercfg and bcdedit talk to. Returned so tests
# can look at it; the responder closes over it.
# KeepShield: with the file that says how the protection was, which another test may have left.
function New-FakeMachine {
    param([switch]$KeepShield)
    if (-not $KeepShield -and $env:WINJUICER_HOME) { Remove-Item -LiteralPath (Join-Path $env:WINJUICER_HOME 'proteccion.json') -ErrorAction SilentlyContinue }
    $fake = @{
        Active = '381b4222-f694-41f0-9685-ff5bb260df2e'
        Plans  = [System.Collections.ArrayList]@('381b4222-f694-41f0-9685-ff5bb260df2e', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')
        Bcd    = @{}
        Hibernate = $false
        HibernateType = 'full'
        # What powercfg was told: '<plan>|<setting guid>' -> value, for the plugged-in and battery sides.
        Ac = @{}
        Dc = @{}
        # powercfg /q answers by setting alias (the fourth argument), as the text powercfg would print.
        Query = @{}
    }
    $run = {
        param($File, $Arguments)
        $a = @($Arguments)
        $out = ''
        $code = 0
        if ($File -eq 'powercfg.exe') {
            switch ($a[0]) {
                '/getactivescheme' { $out = "GUID del plan de energía: $($fake.Active)  (Equilibrado)" }
                '/list' { $out = (@($fake.Plans) | ForEach-Object { "GUID del plan de energía: $_  (Plan)" }) -join "`n" }
                '/duplicatescheme' {
                    if ($fake.Plans -contains $a[1]) { [void]$fake.Plans.Add($a[2]); $out = "GUID del plan de energía: $($a[2])" } else { $code = 1 }
                }
                '/setactive' { if ($fake.Plans -contains $a[1]) { $fake.Active = $a[1] } else { $code = 1; $out = 'No existe' } }
                '/delete' {
                    if ($fake.Active -eq $a[1]) { $code = 1 } else {
                        $fake.Plans.Remove($a[1])
                        foreach ($side in $fake.Ac, $fake.Dc) { foreach ($k in @($side.Keys)) { if ($k.StartsWith("$($a[1])|")) { $side.Remove($k) } } }
                    }
                }
                '/setacvalueindex' {
                    $fake.Ac["$($a[1])|$($a[3])"] = $a[4]
                    # The wifi's power saving, which is read back from powrprof.dll and not from powercfg.
                    if ($a[3] -eq '12bbebe6-58d6-4636-95bb-3217ef867c1a') { $fake.State.WifiPower["$($a[1])|AC"] = [int]$a[4] }
                }
                '/setdcvalueindex' {
                    $fake.Dc["$($a[1])|$($a[3])"] = $a[4]
                    if ($a[3] -eq '12bbebe6-58d6-4636-95bb-3217ef867c1a') { $fake.State.WifiPower["$($a[1])|DC"] = [int]$a[4] }
                    # «Hibernar después de»: what /qh answers follows what was written, for the active plan.
                    if ($a[3] -eq '9d7815a6-7ee4-497e-8888-515a05f02364' -and $a[1] -eq $fake.Active) {
                        $fake.Query['HIBERNATEIDLE'] = ('  Current AC Power Setting Index: 0x{0:x8}' -f 0) + "`n" + ('  Current DC Power Setting Index: 0x{0:x8}' -f [int]$a[4])
                    }
                }
                { $_ -in '/q', '/qh' } { if ($a.Count -gt 3 -and $fake.Query.ContainsKey($a[3])) { $out = $fake.Query[$a[3]] } }
                '/hibernate' {
                    if ($a[1] -eq 'on') { $fake.Hibernate = $true }
                    elseif ($a[1] -eq 'off') { $fake.Hibernate = $false }
                    elseif ($a[1] -eq '/type') {
                        $fake.HibernateType = $a[2]
                        # The file grows or shrinks with it, unless the test says it cannot be read.
                        if ($fake.State.Hiberfile) { $fake.State.Hiberfile.Size = [int64]($fake.State.Hiberfile.Ram * $(if ($a[2] -eq 'reduced') { 0.2 } else { 0.4 })) }
                    }
                    $key = $fake.State.Keys['hklm\system\currentcontrolset\control\power']
                    $key.Values['hibernateenabled'] = @{ Name = 'HibernateEnabled'; Kind = 'DWord'; Value = [uint32]([int]$fake.Hibernate) }
                }
            }
        } elseif ($File -eq 'bcdedit.exe') {
            switch ($a[0]) {
                '/enum' {
                    $lines = @('Cargador de arranque de Windows', '-------------------------------', 'identificador           {current}', 'path                    \Windows\system32\winload.efi')
                    foreach ($k in $fake.Bcd.Keys) { $lines += ('{0,-24}{1}' -f $k, $fake.Bcd[$k]) }
                    $out = $lines -join "`r`n"
                }
                '/set' { $fake.Bcd[$a[2]] = $a[3] }
                '/deletevalue' { $fake.Bcd.Remove($a[2]) }
            }
        } else {
            $code = 1
        }
        [pscustomobject]@{ Code = $code; Output = $out }
    }.GetNewClosure()

    $backend = New-JuicerMemoryBackend -Run $run
    $fake.State = $backend.State
    Use-JuicerBackend $backend
    Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber' 'String' '26100'
    Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' 'DWord' 0
    @{ Backend = $backend; Fake = $fake }
}

# Two accounts of the fake PC: whose HKCU this is (Me: who Win Juicer runs as) and whose session. A is the
# one the machine starts with. The registry of each goes with it, as in Windows: HKCU for Me, HKU\<sid> (and
# HKU\<sid>_Classes) for the one with the session open, and out of reach for anybody else. SystemParametersInfo
# too: each account has its own. Session '' = not known.
$script:FakeSids = @{ A = 'S-1-5-21-1000-2000-3000-1001'; B = 'S-1-5-21-1000-2000-3000-1002' }
$script:FakeNames = @{ A = 'PC\Ana'; B = 'PC\Jefe' }
function Set-FakeAccount {
    param([Parameter(Mandatory)][hashtable]$Machine, [Parameter(Mandatory)][string]$Me, [string]$Session)
    $s = $Machine.Backend.State
    if (-not $s.ContainsKey('Hives')) { $s.Hives = @{ Owner = 'A'; A = @{}; B = @{}; SpiA = @{}; SpiB = @{ [uint32]0x1042 = $true } } }
    $h = $s.Hives
    $reg = $s['Keys']
    # Each one's keys, from wherever they are to a place of their own.
    foreach ($k in @($reg.Keys)) {
        $path = [string]$reg[$k].Path
        $who = ''
        $rest = ''
        if ($k.StartsWith('hkcu\')) {
            $who = $h.Owner
            $rest = $path.Substring(5)
        } else {
            foreach ($n in 'A', 'B') {
                $root = "hku\$($script:FakeSids[$n])".ToLowerInvariant()
                if ($k -eq "${root}_classes" -or $k.StartsWith("${root}_classes\")) { $who = $n; $rest = ('Software\Classes' + $path.Substring($root.Length + 8)) }
                elseif ($k -eq $root -or $k.StartsWith("$root\")) { $who = $n; $rest = $path.Substring($root.Length).TrimStart('\') }
            }
        }
        if (-not $who) { continue }
        if ($rest) { $h[$who][$rest.ToLowerInvariant()] = @{ Rest = $rest; Values = $reg[$k].Values } }
        $reg.Remove($k)
    }
    $h["Spi$($h.Owner)"] = $s.Spi
    # And back, where this account and this session see them.
    foreach ($n in 'A', 'B') {
        if ($n -ne $Me -and $n -ne $Session) { continue }
        $sid = $script:FakeSids[$n]
        if ($n -ne $Me) { foreach ($root in "HKU\$sid", "HKU\${sid}_Classes") { $reg[$root.ToLowerInvariant()] = @{ Path = $root; Values = @{} } } }
        foreach ($k in @($h[$n].Keys)) {
            $rest = [string]$h[$n][$k].Rest
            $path = "HKCU\$rest"
            if ($n -ne $Me) { $path = if ($k -eq 'software\classes' -or $k.StartsWith('software\classes\')) { "HKU\${sid}_Classes" + $rest.Substring(16) } else { "HKU\$sid\$rest" } }
            $reg[$path.ToLowerInvariant()] = @{ Path = $path; Values = $h[$n][$k].Values }
        }
        $h[$n] = @{}
    }
    $h.Owner = $Me
    $s.Spi = $h["Spi$Me"]
    foreach ($n in 'A', 'B') {
        $s.SidNames[$script:FakeSids[$n]] = $script:FakeNames[$n]
        Write-JuicerReg "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($script:FakeSids[$n])" 'ProfileImagePath' 'ExpandString' ('C:\Users\' + ($script:FakeNames[$n] -split '\\')[-1])
    }
    $s.Account = @{ Me = $script:FakeNames[$Me]; MySid = $script:FakeSids[$Me]; Session = ''; SessionSid = '' }
    if ($Session) { $s.Account.Session = $script:FakeNames[$Session]; $s.Account.SessionSid = $script:FakeSids[$Session] }
}

# Everything the in-memory machine holds, in a stable order, so two states can
# be compared as strings.
function Get-MachineSnapshot {
    param([hashtable]$Machine)
    $s = $Machine.Backend.State
    $lines = New-Object System.Collections.ArrayList
    foreach ($k in ($s.Keys.Keys | Sort-Object)) {
        [void]$lines.Add("K $k")
        $vals = $s.Keys[$k].Values
        foreach ($n in ($vals.Keys | Sort-Object)) {
            $v = $vals[$n]
            [void]$lines.Add(('V {0}|{1}|{2}|{3}' -f $k, $v.Name, $v.Kind, (@($v.Value) -join ',')))
        }
    }
    foreach ($n in ($s.Services.Keys | Sort-Object)) { [void]$lines.Add(('S {0}|{1}|{2}' -f $n, $s.Services[$n].Start, $s.Services[$n].Running)) }
    foreach ($n in ($s.Spi.Keys | Sort-Object)) { [void]$lines.Add(('P {0}|{1}' -f $n, $s.Spi[$n])) }
    foreach ($n in ($s.Defender | Sort-Object)) { [void]$lines.Add("D $n") }
    foreach ($n in ($s.Tasks.Keys | Sort-Object)) { [void]$lines.Add(('T {0}|{1}' -f $n, $s.Tasks[$n].Enabled)) }
    [void]$lines.Add(('A {0}|{1}' -f $s.AudioHelper.Installed, $s.AudioHelper.Running))
    [void]$lines.Add(('W {0}|{1}' -f $s.WifiHelper.Installed, $s.WifiHelper.Running))
    foreach ($n in ($s.WifiPower.Keys | Sort-Object)) { [void]$lines.Add(('W {0}={1}' -f $n, $s.WifiPower[$n])) }
    foreach ($n in $s.Nics) { foreach ($p in ($n.Props.Keys | Sort-Object)) { [void]$lines.Add(('N {0}|{1}={2}' -f $n.Guid, $p, $n.Props[$p].Value)) } }
    foreach ($n in $s.Links) { foreach ($p in 'V4', 'V6') { if ($n[$p]) { [void]$lines.Add(('N {0}|{1}={2}/{3}' -f $n.Guid, $p, $n[$p].Interface, $n[$p].Auto)) } } }
    [void]$lines.Add("C compression=$($s.Compression)")
    $f = $Machine.Fake
    [void]$lines.Add("F active=$($f.Active) plans=$((@($f.Plans) | Sort-Object) -join ',') hib=$($f.Hibernate)/$($f.HibernateType)")
    foreach ($k in ($f.Bcd.Keys | Sort-Object)) { [void]$lines.Add("B $k=$($f.Bcd[$k])") }
    $lines -join "`n"
}

# What the audio probe reports for a default output (a hashtable of raw fields, with -Over
# replacing some), as the hashtable the rest of Win Juicer uses. Defaults: wired speakers on
# the Windows HD Audio driver, enhancements off, 48 kHz, 10 ms engine that can go down to 2.7 ms.
function New-FakeAudioRaw {
    param([hashtable]$Over = @{})
    $r = @{
        Name = 'Altavoces (Realtek(R) Audio)'; Enumerator = 'HDAUDIO'; AdapterId = ''; FormFactor = 1; DisableSysFx = 1
        SampleRate = 48000; Bits = 32; Channels = 2
        DefaultFrames = 480; FundamentalFrames = 48; MinFrames = 128; MaxFrames = 480; CurrentFrames = 480
    }
    foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }
    $r
}

function New-FakeAudioInfo {
    param([hashtable]$Over = @{})
    ConvertTo-JuicerAudioInfo (New-FakeAudioRaw $Over)
}

# One adapter as NetLinks gives it: by cable at 1 Gb/s unless -Wireless. -Over replaces fields.
function New-FakeLink {
    param([switch]$Wireless, [hashtable]$Over = @{})
    $l = if ($Wireless) {
        @{
            Guid = '{66666666-2222-3333-4444-555555555555}'; Name = 'Wi-Fi'; Description = 'Intel(R) Wi-Fi 6 AX201 160MHz'; IfIndex = 12; Wireless = $true; Usb = $false; Mobile = $false
            LinkSpeed = 866000000; MaxLinkMbps = $null; FullDuplex = $null; SpeedForced = $null; V4 = @{ Gateway = '192.168.1.1'; Interface = 30; Auto = $true; Route = 0 }; V6 = $null
        }
    } else {
        @{
            Guid = '{11111111-2222-3333-4444-555555555555}'; Name = 'Ethernet'; Description = 'Realtek PCIe GbE Family Controller'; IfIndex = 7; Wireless = $false; Usb = $false; Mobile = $false
            LinkSpeed = 1000000000; MaxLinkMbps = 1000; FullDuplex = $true; SpeedForced = 0; V4 = @{ Gateway = '192.168.1.1'; Interface = 25; Auto = $true; Route = 0 }; V6 = $null
        }
    }
    foreach ($k in $Over.Keys) { $l[$k] = $Over[$k] }
    $l
}

# The machine connected by these links, with the traffic leaving by the first one.
function Set-FakeNetwork {
    param([hashtable]$Machine, [object[]]$Links)
    $s = $Machine.Backend.State
    $s.Links.Clear()
    foreach ($l in $Links) { [void]$s.Links.Add($l) }
    $l = $Links[0]
    $s.Route = @{ Guid = $l.Guid; Name = $l.Name; Description = $l.Description; Virtual = $false; Gateway = $(if ($l.V4) { $l.V4.Gateway } else { '' }); Servers = @('192.168.1.1') }
}

# PresentMon rows of a game whose limiter waits at the start of the frame (NVIDIA Reflex, the game's own). That wait
# counts as processor time, so the processor fills each frame; and the times go around the cap's, one
# Spread ms over and the next as much under, so the average is exactly Fps. Gpu, the card's ms on each.
# With a game that is really held by the processor it is the same picture away from the cap.
# GpuPeak, the card's ms on one frame of every PeakEvery (a scene that fills it now and then).
function New-FrontWaitRows {
    param([double]$Fps = 171, [double]$Gpu = 3.0, [double]$Spread = 0.5, [int]$Count = 400, [string]$App = 'marvel-win64-shipping.exe', [int]$ProcessId = 100, [double]$GpuPeak = 0, [int]$PeakEvery = 5)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    for ($i = 0; $i -lt $Count; $i++) {
        $ms = 1000 / $Fps + $(if ($i % 2 -eq 0) { $Spread } else { -$Spread })
        $card = if ($GpuPeak -gt 0 -and $i % $PeakEvery -eq 0) { $GpuPeak } else { $Gpu }
        [pscustomobject][ordered]@{
            Application = $App; ProcessID = [string]$ProcessId; SyncInterval = '0'; AllowsTearing = '1'; PresentMode = 'Hardware: Independent Flip'
            FrameTime = $ms.ToString('F4', $inv); CPUBusy = ($ms - 0.25).ToString('F4', $inv); GPUBusy = $card.ToString('F4', $inv)
            GPULatency = ($ms + 1).ToString('F4', $inv); DisplayLatency = ($ms + $card + 2).ToString('F4', $inv)
        }
    }
}
