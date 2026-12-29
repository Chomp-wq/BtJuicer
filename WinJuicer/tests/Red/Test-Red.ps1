# «Mi red» against a real Windows with internet (CI, after Pester, in both PowerShells): what the tests cannot
# see because their machine is a made up one. It compiles everything, moves a little data with each
# server (10 MB at most each time) and asks for every reading, and prints what each one gives.
#
# It ends in error only when something does not compile or throws: a runner has no wifi, often gets no answer to its
# pings, and a server can be down that day. That is a warning, to be read. It changes nothing on the PC.

$ErrorActionPreference = 'Stop'
$env:WINJUICER_HOME = Join-Path ([IO.Path]::GetTempPath()) ('wjred-' + [guid]::NewGuid().ToString('N'))
Import-Module (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'WinJuicer.psm1') -Force
$wj = Get-Module WinJuicer
$b = Get-JuicerBackend
$rows = New-Object System.Collections.ArrayList
$failed = New-Object System.Collections.ArrayList

# One thing: what it gives goes to the table, and a failure does not stop the others.
function Add-RedRow([string]$What, [scriptblock]$Do) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        $said = (@(& $Do) | Where-Object { $null -ne $_ }) -join '; '
        if (-not $said) { $said = '(nada)' }
    } catch {
        $e = $_.Exception.GetBaseException()
        $said = "ERROR $($e.GetType().Name): $($e.Message) (línea $($_.InvocationInfo.ScriptLineNumber) de $($_.InvocationInfo.ScriptName))"
        [void]$failed.Add($What)
        Write-Host "::error::Mi red, ${What}: $said"
    }
    [void]$rows.Add([pscustomobject]@{ Lectura = $What; Resultado = $said; Ms = $clock.ElapsedMilliseconds })
}

function Write-RedWarning([string]$Text) { Write-Host "::warning::Mi red: $Text" }

# «Campo=valor» of a hashtable, for the table.
function Format-RedFields($Table) {
    if ($null -eq $Table) { return 'nada ($null)' }
    (@($Table.Keys | Sort-Object) | ForEach-Object {
            $v = $Table[$_]
            if ($v -is [hashtable]) { $v = '{' + (Format-RedFields $v) + '}' } elseif ($null -eq $v) { $v = '-' } else { $v = @($v) -join ',' }
            "$_=$v"
        }) -join ' '
}

Write-Host "PowerShell $($PSVersionTable.PSVersion)"

# --- Compiling

foreach ($name in 'Initialize-JuicerNative', 'Initialize-JuicerNetProbe', 'Initialize-JuicerLineLoad', 'Initialize-JuicerWlan', 'Initialize-JuicerNetCost') {
    Add-RedRow "Compilar: $name" { & $wj { param($n) & $n } $name; 'compilado' }
}
Add-RedRow 'Compilar: el script de la tarea del wifi' {
    $code = & $wj { $script:WifiHoldCSharp }
    Add-Type -TypeDefinition $code
    "compilado; a pantalla completa: $([WinJuicer.WifiHold]::Wanted(3))"
}

# --- This PC

Add-RedRow 'DnsRoute' { Format-RedFields (& $b.DnsRoute) }
Add-RedRow 'NetLinks' {
    $links = & $b.NetLinks
    foreach ($l in $links) { Format-RedFields $l }
    if ($links.Count -eq 0) { Write-RedWarning 'NetLinks no ha dado ningún adaptador.' }
}
Add-RedRow 'La línea de cómo está conectado' {
    $links = & $b.NetLinks
    $link = Get-JuicerRouteLink (& $b.DnsRoute) $links
    if ($null -eq $link) { Write-RedWarning 'El adaptador por el que sale el tráfico no está entre los de NetLinks.' }
    Format-JuicerLinkLine $link (& $b.WlanInfo '')
}
Add-RedRow 'WlanInfo' { Format-RedFields (& $b.WlanInfo '') }
Add-RedRow 'WifiLinks' { $w = & $b.WifiLinks; "$(@($w).Count) conectados" }
Add-RedRow 'LineCost' { Format-RedFields (& $b.LineCost) }
Add-RedRow 'NetBytes' { Format-RedFields (& $b.NetBytes ([string](& $b.DnsRoute).Guid)) }
Add-RedRow 'LinkUp' { "$(& $b.LinkUp ([string](& $b.DnsRoute).Guid))" }
foreach ($keyword in '*SpeedDuplex', '*EEE') {
    Add-RedRow "NicPropList $keyword" { $cards = & $b.NicPropList $keyword; foreach ($c in $cards) { Format-RedFields $c } }
}
# Whether it is found, and never which one it is.
Add-RedRow 'GatewayMac' { if (& $b.GatewayMac ([string](& $b.DnsRoute).Gateway) 0) { 'encontrada' } else { 'no se sabe' } }
Add-RedRow 'RemoteSession' { "$(& $b.RemoteSession)" }
Add-RedRow 'WifiPowerIndex' {
    $plan = Get-JuicerActivePlan
    "enchufado: $(& $b.WifiPowerIndex $plan 'AC'); batería: $(& $b.WifiPowerIndex $plan 'DC'); máximo rendimiento: $(Get-JuicerWifiMaxIndex)"
    # That a deleted plan gives nothing is what tells that there is nothing to put back.
    $gone = & $b.WifiPowerIndex '00000000-0000-0000-0000-000000000001' 'AC'
    if ($null -ne $gone) { Write-RedWarning "Un plan de energía que no existe da $gone en vez de nada." }
}
Add-RedRow 'Downloading' { $d = & $b.Downloading; if ($null -eq $d) { 'no se sabe' } else { "$d" } }
Add-RedRow 'Cortes del cable' {
    $drops = Read-JuicerLinkDrops
    if ($null -eq $drops) { Write-RedWarning 'El registro de Windows no se ha podido leer.'; return 'no se ha podido leer' }
    "$(@($drops).Count) en dos semanas"
}
Add-RedRow 'WifiHelperState' { Format-RedFields (& $b.WifiHelperState) }

# --- The internet

Add-RedRow 'PingPair' {
    $router = [string](& $b.DnsRoute).Gateway
    $p = & $b.PingPair @($router, '1.1.1.1') 20 100 5000
    foreach ($a in $p.Keys) {
        $s = Get-JuicerPingStats $p[$a]
        "${a}: $($s.Received) de $($s.Sent), mediana $($s.Median) ms"
        if ($s.Received -eq 0) { Write-RedWarning "$a no contesta a los pings (en un runner es lo normal)." }
    }
}
foreach ($server in 'speed.cloudflare.com', 'proof.ovh.net') {
    Add-RedRow "TcpConnectTime $server" {
        $ms = & $b.TcpConnectTime $server 443 3000
        if ($null -eq $ms) { Write-RedWarning "$server no acepta la conexión."; return 'sin respuesta' }
        "$ms ms"
    }
}

# Each server alone, or the second one would only be tried the day the first one fails.
$sources = & $wj { $script:LoadSources }
foreach ($kind in 'Down', 'Up') {
    foreach ($one in $sources[$kind]) {
        Add-RedRow "LineLoad $kind $($one.Name)" {
            & $wj { param($k, $s) $script:LoadSources = @{ $k = @($s) } } $kind $one
            $clock = [Diagnostics.Stopwatch]::StartNew()
            & $b.LineLoadStart $kind 10000000 4000
            $s = & $b.LineLoadStatus
            while ($s.Running -and $clock.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 50; $s = & $b.LineLoadStatus }
            $seconds = $clock.Elapsed.TotalSeconds
            if ($s.Running) { & $b.LineLoadStop; throw 'La carga no ha parado sola.' }
            # What is uploaded is counted before the server says no.
            if ($s.Bytes -eq 0 -or $s.Error) { Write-RedWarning "$($one.Name) no ha servido para la carga ($kind): $($s.Error)" }
            # Its connections finish what they have in hand.
            if ($s.Bytes -gt 12000000) { throw "La carga ha pasado de su tope: $($s.Bytes) bytes." }
            "$($s.Bytes) bytes en $([Math]::Round($seconds, 1)) s ($([Math]::Round($s.Bytes * 8 / $seconds / 1e6)) Mb/s) de «$($s.Source)»$(if ($s.Error) { ", error: $($s.Error)" })"
        }
    }
}
& $wj { param($s) $script:LoadSources = $s } $sources

# An address that nobody has (it is kept for examples): the two sources have to give up by themselves, and in time.
Add-RedRow 'LineLoad con servidores que no contestan' {
    & $wj { $script:LoadSources = @{ Down = @(@{ Name = 'Nadie'; Urls = 'https://192.0.2.1/a' }, @{ Name = 'Nadie 2'; Urls = 'https://192.0.2.1/b' }) } }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    & $b.LineLoadStart 'Down' 1000000 4000
    $s = & $b.LineLoadStatus
    while ($s.Running -and $clock.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 100; $s = & $b.LineLoadStatus }
    if ($s.Running) { & $b.LineLoadStop; throw 'La carga no se ha rendido sola.' }
    "$($s.Bytes) bytes en $([Math]::Round($clock.Elapsed.TotalSeconds, 1)) s, error: $($s.Error)"
}
& $wj { param($s) $script:LoadSources = $s } $sources

Add-RedRow 'La vigilancia' {
    $route = & $b.DnsRoute
    & $b.WatchStart @([string]$route.Gateway, '1.1.1.1') 200 60000 ([string]$route.Guid)
    Start-Sleep -Seconds 4
    & $b.WatchStop
    $w = & $b.WatchRead
    "$(@($w.Addresses | ForEach-Object { "$_ $($w.Series[$_].Length) intentos" }) -join ', '); contadores: $($w.Bytes.Ms.Length); avisos del wifi: $($w.ScansHeard)"
    (Get-JuicerWatchMoments $w).Summary
}

$rows | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host
Remove-Item -LiteralPath $env:WINJUICER_HOME -Recurse -Force -ErrorAction SilentlyContinue
if ($failed.Count -gt 0) {
    Write-Host "Falla: $($failed -join ', ')"
    exit 1
}
exit 0
