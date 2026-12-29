# «Mi red»: what a person sees. How this PC is connected and to what, a measurement in calm and with the line
# busy, where it fails, what to do first, whether it helped, the ping to other cities and the watch while playing.
# The readings, the network tweaks and their trials are in NetTool.ps1; the quick test, in Tuning.ps1.
#
# Nothing here changes Windows. It keeps one file, conexion.json: figures only, with no name of the wifi and no
# address of the router, of its owner or of the house.

# What this PC may be connected to. By cable or by wifi is read and not asked.
$script:NetSetups = @{
    Router    = @{ Cable = 'Al router'; Wifi = 'Al router'; To = 'al router'; In = 'en el router' }
    Repetidor = @{ Cable = 'A un repetidor o amplificador'; Wifi = 'A un repetidor'; To = 'a un repetidor'; In = 'en el repetidor' }
    Mesh      = @{ Cable = 'A un aparato mesh'; Wifi = 'A un aparato mesh'; To = 'a un aparato mesh'; In = 'en el mesh' }
    Plc       = @{ Cable = 'A un enchufe con internet (PLC)'; Wifi = 'A un PLC con wifi'; To = 'a un PLC'; In = 'en el PLC' }
    Movil     = @{ Cable = 'A un móvil'; Wifi = 'A un móvil'; To = 'a un móvil'; In = 'en el móvil' }
    NoSe      = @{ Cable = 'No lo sé'; Wifi = 'No lo sé'; To = ''; In = '' }
}

# The limits, all of them our own choice. 30, 60 and 200 are the usual steps of the tests of a busy line.
$script:NetMinAnswers = 15           # fewer than this is too short a sample to say anything
$script:NetAddedSome = 30            # ms a busy line adds: from here on something is said...
$script:NetAddedPlay = 60            # ...from here on it is felt while playing...
$script:NetAddedBroken = 200         # ...and from here on there is no playing
$script:NetHomeShare = 0.5           # this much of what is added is already there at the router: it is at home
$script:NetFullCable = 0.85          # a cable carrying this much of its speed is full
$script:NetLostMs = 1000             # what an answer that never came counts as with the line busy: what was waited for it
$script:NetHopAnswers = 30           # answers of the router before a clue is drawn from them
$script:NetHopNear = 1.0             # by cable, a router that answers in this or less is at the other end of it...
$script:NetHopFar = 2.0              # ...and one that takes this or more, and varies by NetHopNear, may not be
$script:NetFairDbm = -67             # under this signal, coming closer goes first
# The load: up to this much data and this long each way. The time only counts if something here goes wrong. With what the
# network adds to each packet, both ways together stay under the 1 GB that the notice promises.
$script:NetLoadBytes = 480000000
$script:NetLoadMs = 12000
$script:NetLoadWarmMs = 1500         # the first moments, while the speed is still going up
$script:NetOwnDownMbps = 2           # with the person's own download, less than this is not one...
$script:NetOwnUpMbps = 0.8           # ...nor less than this an upload: there are lines that give no more than one
$script:NetKeptRuns = 9              # measurements kept of each network, besides the first
$script:NetKeptWatches = 5
$script:NetWatchMaxMinutes = 180

# --- What is kept: conexion.json ----------------------------------------------------------

function Get-JuicerHomeNetPath { Join-Path (Get-JuicerHome) 'conexion.json' }

# The text of the file as data. Throws when it is not that.
function ConvertFrom-JuicerHomeNet {
    param([AllowEmptyString()][string]$Text)
    if (-not $Text.Trim()) { return @{ Version = 1; Salt = ''; Networks = @{} } }
    $data = ConvertTo-JuicerHashtable ($Text | ConvertFrom-Json)
    if ($data -isnot [hashtable] -or $data.Networks -isnot [hashtable] -or -not $data.Salt) { throw 'No tiene la forma de conexion.json.' }
    $data
}

function Read-JuicerHomeNet {
    $none = @{ Version = 1; Salt = ''; Networks = @{} }
    $path = Get-JuicerHomeNetPath
    if (-not (Test-Path -LiteralPath $path)) { return $none }
    try {
        $text = Read-JuicerText $path
    } catch {
        # Not damaged, only busy: another program has it open.
        Write-JuicerLog "conexion.json no se puede leer ahora: $_"
        return $none
    }
    try {
        ConvertFrom-JuicerHomeNet $text
    } catch {
        Write-JuicerLog "conexion.json dañado, se ignora: $_"
        $none
    }
}

# Changes the file. Change gets what is kept, and With, and leaves it as it has to be. A file that cannot be read now
# throws, so that it is never written from less than what it holds; a damaged one is set aside first.
function Update-JuicerHomeNet {
    param([Parameter(Mandatory)][scriptblock]$Change, [hashtable]$With = @{})
    $path = Get-JuicerHomeNetPath
    $lock = Enter-JuicerLock 'conexion'
    try {
        $data = ConvertFrom-JuicerHomeNet ''
        if (Test-Path -LiteralPath $path) {
            $text = Read-JuicerText $path
            try {
                $data = ConvertFrom-JuicerHomeNet $text
            } catch {
                Write-JuicerLog "conexion.json dañado: se aparta y se empieza de nuevo: $_"
                Move-JuicerDamagedFile $path $text
            }
        }
        if (-not $data.Salt) { $data.Salt = [guid]::NewGuid().ToString('N') }
        [void](& $Change $data $With)
        if ($data.Networks.Count -gt 0) {
            Write-JuicerTextAtomic $path (ConvertTo-JuicerJson $data)
        } elseif (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force -ErrorAction Stop
        }
    } finally {
        Exit-JuicerLock $lock
    }
}

# What tells one router from another without writing its address. It is no anonymity (whoever has the file could try
# every address): it is only not to keep it, and that the same router is not the same in the files of two people.
function Get-JuicerNetworkKey {
    param([string]$Salt, [string]$Mac)
    $clean = ($Mac -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if (-not $Salt -or $clean -notmatch '[1-9A-F]') { return '' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Salt + $clean)) | ForEach-Object { $_.ToString('x2') }) } finally { $sha.Dispose() }
}

# The address of the router's card, only to make its key: '' through a VPN or when Windows does not know it. It
# never leaves this file.
function Get-JuicerRouterMac {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    $ip = Get-JuicerRouterAddress $Route
    if (-not $ip) { return '' }
    $link = Get-JuicerRouteLink $Route $Links
    try { [string](& (Get-JuicerBackend).GatewayMac $ip ([int]$(if ($link) { $link.IfIndex }))) } catch { Write-Verbose "Sin la tarjeta del router: $_"; '' }
}

# 'Wifi', 'Cable' or '' (not known).
function Get-JuicerLinkMedium {
    param([AllowNull()][hashtable]$Link)
    if (-not $Link) { return '' }
    if ($Link.Wireless) { 'Wifi' } else { 'Cable' }
}

# What this PC is connected to, as the person said for this network and this medium: the cable may go to the router
# where the wifi goes to the repeater. '' when it was never asked and it is not seen to be a phone. Without a file
# there is nothing to look up.
function Get-JuicerSavedSetup {
    param([AllowNull()][hashtable]$Route, [AllowNull()][object[]]$Links)
    $link = Get-JuicerRouteLink $Route $Links
    $setup = ''
    if ($link -and (Test-Path -LiteralPath (Get-JuicerHomeNetPath))) {
        $data = Read-JuicerHomeNet
        $key = Get-JuicerNetworkKey $data.Salt (Get-JuicerRouterMac $Route $Links)
        if ($key) { $setup = Get-JuicerEntrySetup $data.Networks[$key] (Get-JuicerLinkMedium $link) }
    }
    if (-not $setup -and (Test-JuicerPhoneLink $link $Route)) { $setup = 'Movil' }
    $setup
}

function Get-JuicerEntrySetup {
    param([AllowNull()]$Entry, [string]$Medium)
    if ($Entry -isnot [hashtable] -or $Entry.Setups -isnot [hashtable] -or -not $Medium) { return '' }
    $s = [string]$Entry.Setups[$Medium]
    if ($script:NetSetups.ContainsKey($s)) { $s } else { '' }
}

# The measurements kept of a network, the oldest first.
function Get-JuicerNetRuns {
    param([AllowNull()]$Entry)
    if ($Entry -isnot [hashtable]) { return }
    @(@($Entry.First) + @($Entry.Last) | Where-Object { $_ -is [hashtable] })
}

# The entry of a network, made when it is new. To be used inside Update-JuicerHomeNet.
function Get-JuicerNetSlot {
    param([hashtable]$Data, [string]$Mac)
    $key = Get-JuicerNetworkKey $Data.Salt $Mac
    if (-not $key) { throw 'Windows no dice cuál es tu router, así que no se puede recordar esta red.' }
    if ($Data.Networks[$key] -isnot [hashtable]) { $Data.Networks[$key] = @{ Name = ''; Setup = ''; Setups = @{}; First = $null; Last = @(); Watches = @() } }
    $e = $Data.Networks[$key]
    if ($e.Setups -isnot [hashtable]) { $e.Setups = @{} }
    $e
}

# --- How this PC is connected -------------------------------------------------------------

# What the rest starts from, read once: @{ Route; Links; Link; Medium; Wlan; Vpn; Metered; Mac; Key; Entry; Setup; Asked }.
# Mac is only for this file: Get-JuicerHomeNetState does not give it.
function Get-JuicerNetPlace {
    $b = Get-JuicerBackend
    $p = @{ Route = $null; Links = @(); Link = $null; Medium = ''; Wlan = $null; Vpn = $false; Metered = $null; Mac = ''; Key = ''; Entry = $null; Setup = ''; Asked = $false }
    try { $p.Route = & $b.DnsRoute } catch { Write-JuicerLog "Mi red: sin la ruta de salida: $_" }
    try { $links = & $b.NetLinks; $p.Links = @($links | Where-Object { $_ }) } catch { Write-JuicerLog "Mi red: sin los adaptadores: $_" }
    try { $p.Metered = (& $b.LineCost).Metered } catch { Write-Verbose "Sin saber si la conexión es de uso medido: $_" }
    $p.Vpn = [bool]($p.Route -and $p.Route.Virtual)
    $p.Link = Get-JuicerRouteLink $p.Route $p.Links
    $p.Medium = Get-JuicerLinkMedium $p.Link
    if ($p.Medium -eq 'Wifi') { try { $p.Wlan = & $b.WlanInfo ([string]$p.Link.Guid) } catch { Write-Verbose "Sin datos del wifi: $_" } }
    $p.Mac = Get-JuicerRouterMac $p.Route $p.Links
    $data = Read-JuicerHomeNet
    $p.Key = Get-JuicerNetworkKey $data.Salt $p.Mac
    if ($p.Key) { $p.Entry = $data.Networks[$p.Key] }
    $p.Setup = Get-JuicerEntrySetup $p.Entry $p.Medium
    $p.Asked = [bool]$p.Setup
    if (-not $p.Setup -and (Test-JuicerPhoneLink $p.Link $p.Route)) { $p.Setup = 'Movil' }
    $p
}

# Internet through a phone, without asking: one by USB, or the address every iPhone gives when it shares its network.
function Test-JuicerPhoneLink {
    param([AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Route)
    [bool](($Link -and $Link.Mobile) -or ($Link -and $Route -and [string]$Route.Gateway -eq '172.20.10.1'))
}

# Whether filling the line costs the person something: 'Medida' (Windows has it as metered), 'Movil' (it goes out through a
# phone, which Windows does not take for metered by itself) or ''. Setup: what is known or has just been said.
function Get-JuicerPaidLine {
    param($Metered, [string]$Setup = '', [AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Route)
    if ($Metered -eq $true) { return 'Medida' }
    if ($Setup -eq 'Movil' -or (Test-JuicerPhoneLink $Link $Route)) { return 'Movil' }
    ''
}

# A clue about what the cable goes to, from how the router answers: @{ Setup; Text } or $null. It never answers for the
# person, and it is no fault of anything: a slow router gives the same picture as a repeater in between.
function Get-JuicerHopHints {
    param([AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$RouterStats, $Metered, [bool]$Vpn)
    if (-not $Link -or $Link.Wireless -or $Link.Mobile -or $Vpn -or $Metered -eq $true) { return $null }
    if (-not $RouterStats -or [int]$RouterStats.Received -lt $script:NetHopAnswers) { return $null }
    $ms = [double]$RouterStats.Median
    $varies = [double]$RouterStats.Jitter
    if ($ms -le $script:NetHopNear -and $varies -lt $script:NetHopNear) { return @{ Setup = 'Router'; Text = "Tu router contesta en $(Format-JuicerMs $ms) ms: todo apunta a un cable directo." } }
    if ($ms -ge $script:NetHopFar -and $varies -ge $script:NetHopNear) {
        return @{ Setup = ''; Text = "Vas por cable, pero tu router tarda $(Format-JuicerMs $ms) ms en contestar y varía. Puede que en medio haya algo que no es cable (un repetidor, un mesh o un PLC), o que el router conteste despacio." }
    }
    $null
}

# The one question: @{ Text; Under; Choices = @(@{ Id; Text }); Preselect }, or $null when there is nothing to ask.
# Saved: what was answered before.
function Get-JuicerHomeNetQuestion {
    param([AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Route, [string]$Saved = '', [AllowNull()][hashtable]$Hint)
    if (-not $Link) { return $null }
    $medium = Get-JuicerLinkMedium $Link
    $order = 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe'
    if ($Hint -and -not $Hint.Setup) { $order = 'Repetidor', 'Mesh', 'Plc', 'Router', 'Movil', 'NoSe' }
    $first = if ($Saved) { $Saved } elseif (Test-JuicerPhoneLink $Link $Route) { 'Movil' } elseif ($Hint) { [string]$Hint.Setup } else { '' }
    @{
        Text = $(if ($medium -eq 'Wifi') { '¿A qué aparato te conectas?' } else { 'El cable de tu PC, ¿a qué aparato llega?' })
        Under = $(if ($medium -eq 'Wifi') { '' } else { 'Si pasa por un switch, mira adónde llega el switch.' })
        Choices = @($order | ForEach-Object { @{ Id = $_; Text = $script:NetSetups[$_][$medium] } })
        Preselect = $first
    }
}

# «Tu PC va por cable a un repetidor.»
function Format-JuicerSetupLine {
    param([string]$Medium, [string]$Setup)
    if (-not $Medium -or -not $Setup) { return '' }
    $by = if ($Medium -eq 'Wifi') { 'por wifi' } else { 'por cable' }
    if ($Setup -eq 'NoSe') { return "Tu PC va $by, y no sabes a qué aparato." }
    "Tu PC va $by $($script:NetSetups[$Setup].To)."
}

# The verdicts that leave what is inside the house in peace.
$script:NetGoodAtHome = 'bien', 'sin-carga', 'linea', 'reposo-fuera'

function Test-JuicerGoodAtHome {
    param([AllowNull()][hashtable]$Run)
    [bool]($Run -and [string]$Run.VerdictId -in $script:NetGoodAtHome -and [string]$Run.Second -in (@('') + $script:NetGoodAtHome))
}

# Everything «Mi red» shows before measuring. It sends nothing to anybody, so it can be asked for on opening:
#   Link, Links, Route, Wlan, Vpn, Metered, Paid (Get-JuicerPaidLine), Setup, Asked, Key ('' while nothing is kept of this network), CanSave
#   Line       «Por cable, a 1 Gb/s»; Note, what stands in the way of measuring (a VPN, no connection) or ''
#   SetupLine  «Tu PC va por cable a un repetidor.», '' while it is not known
#   Question   Get-JuicerHomeNetQuestion: to be shown when Asked is false, or on «Cambiar»
#   Hint       Get-JuicerHopHints of the last measurement by this medium, while the question is not answered
#   History    the measurements kept, the oldest first; Good, whether the last one was fine inside the house
#   Findings   what can be told without measuring; Offers, Get-JuicerNetTweakOffers
#   Watch      Get-JuicerNetWatch; Watches, Get-JuicerWatchVerdict of the ones kept
function Get-JuicerHomeNetState {
    $p = Get-JuicerNetPlace
    $runs = @(Get-JuicerNetRuns $p.Entry)
    $mine = @($runs | Where-Object { [string]$_.Medium -eq $p.Medium }) | Select-Object -Last 1
    $s = @{
        Link = $p.Link; Links = $p.Links; Route = $p.Route; Wlan = $p.Wlan; Vpn = $p.Vpn; Metered = $p.Metered; Paid = (Get-JuicerPaidLine $p.Metered $p.Setup $p.Link $p.Route); Setup = $p.Setup; Asked = $p.Asked
        Key = $p.Key; CanSave = [bool](Get-JuicerNetworkKey 'x' $p.Mac); Name = $(if ($p.Entry) { [string]$p.Entry.Name } else { '' })
        Line = (Format-JuicerLinkLine $p.Link $p.Wlan); Note = ''; SetupLine = (Format-JuicerSetupLine $p.Medium $p.Setup)
        Question = $null; Hint = $null; History = $runs; Good = (Test-JuicerGoodAtHome $mine); Findings = @(); Offers = @(); Watch = $null; Watches = $null
    }
    if ($p.Vpn) {
        $s.Note = "Todo sale por «$($p.Route.Name)», una VPN o un adaptador virtual. Desconéctala para ver cómo va tu red."
    } elseif (-not $p.Route) {
        $s.Note = 'Ahora mismo Windows no tiene por dónde salir a internet: mira que el wifi esté encendido o el cable bien puesto.'
    }
    if (-not $p.Asked -and $mine -and $mine.Rest -is [hashtable]) {
        $s.Hint = Get-JuicerHopHints $p.Link @{ Received = $mine.Rest.RouterReceived; Median = $mine.Rest.RouterMedian; Jitter = $mine.Rest.RouterJitter } $p.Metered $p.Vpn
    }
    $s.Question = Get-JuicerHomeNetQuestion $p.Link $p.Route $(if ($p.Asked) { $p.Setup } else { '' }) $s.Hint

    $f = @(Get-JuicerNetworkFindings -Adapters $p.Links -Route $p.Route -Setup $p.Setup -Metered $p.Metered)
    if ($p.Medium -eq 'Wifi') { $f += @(Get-JuicerWifiFindings $p.Wlan -Usb ([bool]$p.Link.Usb) -Setup $p.Setup) }
    if (@($p.Links | Where-Object { -not $_.Wireless -and -not $_.Mobile }).Count -gt 0) {
        $drops = Read-JuicerLinkDrops
        # What was said while going by the wifi is not what the cable goes to.
        $f += @(Get-JuicerLinkDropFindings $drops $p.Links -Setup $(if ($p.Medium -eq 'Cable') { $p.Setup } else { '' }))
    }
    $f += @(Get-JuicerEeeFollowUp)
    $f += @(Get-JuicerNetworkSuiteFindings (Get-JuicerInstalledPrograms))
    # The first line of the tab already says how it is connected.
    $s.Findings = @($f | Where-Object { $_ -and $_.Severity -ne 'Ok' -and $_.Title -notlike 'Wifi: *' })
    $s.Offers = @(Get-JuicerNetTweakOffers -State $s)
    $s.Watch = Get-JuicerNetWatch -Place $p
    $s.Watches = Get-JuicerWatchVerdict $p.Entry
    $s
}

# Keeps the answer to the question for this network and this medium. Name: what the person calls the network,
# optional, up to 24 characters; leave it out not to change it. Gives @{ Saved; Why }.
function Set-JuicerHomeNetSetup {
    param([Parameter(Mandatory)][ValidateSet('Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe')][string]$Setup, [AllowNull()][object]$Name = $null)
    $p = Get-JuicerNetPlace
    if (-not $p.Link) { return @{ Saved = $false; Why = $(if ($p.Vpn) { 'Con una VPN puesta no se ve tu red: desconéctala primero.' } else { 'Ahora mismo no hay conexión: no se puede recordar.' }) } }
    try {
        Update-JuicerHomeNet -With @{ Mac = $p.Mac; Medium = $p.Medium; Setup = $Setup; Name = $Name } -Change {
            param($Data, $With)
            $e = Get-JuicerNetSlot $Data $With.Mac
            $e.Setup = $With.Setup
            $e.Setups[$With.Medium] = $With.Setup
            if ($null -ne $With.Name) {
                $n = ([string]$With.Name -replace '[\x00-\x1f]', ' ').Trim()
                $e.Name = $n.Substring(0, [Math]::Min(24, $n.Length)).Trim()
            }
        }
        @{ Saved = $true; Why = '' }
    } catch {
        Write-JuicerLog "Mi red: no se guarda cómo está conectado el PC: $_"
        @{ Saved = $false; Why = [string]$_.Exception.GetBaseException().Message }
    }
}

# «Olvidar esta red»: what was kept of the one this PC is on now. $true when there was something. All: of every network.
function Remove-JuicerHomeNet {
    param([switch]$All)
    if (-not (Test-Path -LiteralPath (Get-JuicerHomeNetPath))) { return $false }
    $p = if ($All) { @{ Mac = '' } } else { Get-JuicerNetPlace }
    $with = @{ Mac = $p.Mac; All = [bool]$All; Done = $false }
    Update-JuicerHomeNet -With $with -Change {
        param($Data, $With)
        if ($With.All) { $With.Done = $Data.Networks.Count -gt 0; $Data.Networks = @{}; return }
        $key = Get-JuicerNetworkKey $Data.Salt $With.Mac
        if ($key -and $Data.Networks.ContainsKey($key)) { $Data.Networks.Remove($key); $With.Done = $true }
    }
    $with.Done
}

# The page of the router, only when it is an address of a house: what Windows gives as the way out is opened in the
# browser, and it must not be able to lead anywhere else. '' otherwise.
function Get-JuicerRouterUrl {
    param([AllowNull()][hashtable]$Route)
    $ip = Get-JuicerRouterAddress $Route
    if (-not ($ip -match '^(10|172|192)\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')) { return '' }
    $n = [int[]]@($Matches[1], $Matches[2], $Matches[3], $Matches[4])
    if (@($n | Where-Object { $_ -gt 255 }).Count -gt 0) { return '' }
    if ($n[0] -eq 10 -or ($n[0] -eq 172 -and $n[1] -ge 16 -and $n[1] -le 31) -or ($n[0] -eq 192 -and $n[1] -eq 168)) { return "http://$($n -join '.')/" }
    ''
}

# Through the desktop, so that the browser does not open as administrator.
function Open-JuicerRouterPage {
    $route = $null
    try { $route = & (Get-JuicerBackend).DnsRoute } catch { Write-Verbose "Sin la ruta de salida: $_" }
    $url = Get-JuicerRouterUrl $route
    if (-not $url) { return $false }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList $url
    $true
}

# --- Measuring ----------------------------------------------------------------------------

# What it is going to do and who it talks to, to be shown before it starts. Load: also with the line busy. OwnLoad: with
# the person's own download. Metered: whether Windows counts what this connection uses. Paid: Get-JuicerPaidLine.
function Get-JuicerHomeNetNotice {
    param([switch]$Load, [switch]$OwnLoad, $Metered, [string]$Paid = '')
    $calm = 'Primero mide en calma, unos 10 segundos: hazlo sin descargas ni vídeos en marcha en casa.'
    if ($OwnLoad) {
        return "$calm Después te pide que empieces tú una descarga grande (un juego de Steam, por ejemplo) o la subida de un vídeo, y mide mientras tanto. Sólo contacta con tu router y con $script:ConnectionTarget, un servidor público de Cloudflare. No envía datos tuyos."
    }
    if (-not $Load) {
        return "$calm Sólo contacta con tu router y con $script:ConnectionTarget, un servidor público de Cloudflare. No ocupa la línea ni envía datos tuyos."
    }
    $text = "$calm Para ver qué pasa con la línea ocupada hay que descargar y subir datos de verdad: unos 75 MB de bajada por cada 100 Mb/s de tu línea, y otro tanto de subida según lo que suba. Nunca más de 1 GB. Durante unos 15 segundos, internet irá lento en casa. Contacta con tu router, Cloudflare y, si hace falta, OVHcloud. No envía datos tuyos."
    if ($Metered -eq $true -or $Paid -eq 'Medida') { $text += ' Tu conexión está marcada como de uso medido: esto gasta de tus datos.' }
    elseif ($Paid -eq 'Movil') { $text += ' Sales a internet por un móvil: esto gasta de sus datos, y con buena cobertura pueden ser cientos de MB.' }
    $text
}

# How much a busy line adds, in words.
function Get-JuicerAddedWord {
    param([double]$Added)
    if ($Added -ge $script:NetAddedBroken) { 'Se estropea' } elseif ($Added -ge $script:NetAddedPlay) { 'Se nota al jugar' } elseif ($Added -ge $script:NetAddedSome) { 'Sube algo' } else { 'Aguanta bien' }
}

# A measurement with the line busy: @{ Kind 'Down'/'Up'; Own; Router; Internet; Median; Added; AddedRouter; Mbps; Word; Valid;
# Source; Error; Cancelled }. Router and Internet are Get-JuicerPingStats. Added: ms over the calm. AddedRouter: the same at
# the router, $null when it did not answer enough times. Valid: whether it can be used.
function New-JuicerLoadPhase {
    param([string]$Kind, [bool]$Own)
    @{ Kind = $Kind; Own = $Own; Router = $null; Internet = $null; Median = $null; Added = $null; AddedRouter = $null; Mbps = $null; Word = ''; Valid = $false; Source = ''; Error = ''; Cancelled = $false }
}

function Complete-JuicerLoadPhase {
    param([hashtable]$Phase, [AllowNull()][object[]]$Near, [AllowNull()][object[]]$Far, [double]$Mbps, [hashtable]$Rest)
    $Phase.Mbps = [Math]::Round($Mbps, 1)
    $Phase.Router = Get-JuicerPingStats $Near
    $Phase.Internet = Get-JuicerPingStats $Far
    if ($Phase.Internet.Sent -lt $script:NetMinAnswers -or -not $Rest.Internet -or $Rest.Internet.Received -eq 0) {
        $Phase.Error = 'muestra corta'
        return
    }
    # A line so full that most answers do not arrive in time is the worst case, and not a missing one: those count
    # as what was waited for them.
    $Phase.Median = [Math]::Round((Get-JuicerExactMedian @($Far | ForEach-Object { if ($null -eq $_) { [double]$script:NetLostMs } else { $_ } })), 1)
    $Phase.Added = [Math]::Max(0.0, [Math]::Round($Phase.Median - $Rest.Internet.Median, 1))
    # The router's may be lost only because it is in no hurry to answer, so there only the ones that came count.
    if ($Phase.Router.Received -ge $script:NetMinAnswers -and $Rest.Router -and $Rest.Router.Received -gt 0) {
        $Phase.AddedRouter = [Math]::Max(0.0, [Math]::Round($Phase.Router.Median - $Rest.Router.Median, 1))
    }
    $Phase.Word = Get-JuicerAddedWord $Phase.Added
    $Phase.Valid = $true
}

# One direction, with Win Juicer filling the line. The pings go in blocks of a second, so that the ones taken when the
# load was already over (it stops by itself at its limit of data) can be left out.
function Measure-JuicerLoad {
    param([ValidateSet('Down', 'Up')][string]$Kind, [hashtable]$Rest, [string]$RouterIp, [scriptblock]$ShouldStop)
    $b = Get-JuicerBackend
    $r = New-JuicerLoadPhase $Kind $false
    $ask = @(@($(if ($Rest.Router -and $Rest.Router.Received -gt 0) { $RouterIp }), $script:ConnectionTarget) | Where-Object { $_ })
    $near = New-Object System.Collections.ArrayList
    $far = New-Object System.Collections.ArrayList
    $bytes = 0.0
    $seconds = 0.0
    # Why the load ended, when it was not at its own limit. An upload counts what it sends, so a server that refuses it
    # (or answers with a page of its own) leaves some bytes and an error: that is not a load.
    $broken = ''
    try {
        [void](& $b.LineLoadStart $Kind $script:NetLoadBytes $script:NetLoadMs)
        # Two sources: four seconds to begin for the first and three for the next (LineLoad), and what closing them takes.
        $s = $null
        for ($i = 0; $i -lt 100; $i++) {
            if ($ShouldStop -and (& $ShouldStop)) { $r.Cancelled = $true; return $r }
            Start-Sleep -Milliseconds 100
            $s = & $b.LineLoadStatus
            if ($s.Bytes -gt 0 -or -not $s.Running) { break }
        }
        if ($s.Bytes -le 0 -or (-not $s.Running -and $s.Error)) {
            $r.Error = if ($s.Error) { [string]$s.Error } else { 'sin respuesta' }
            Write-JuicerLog "Mi red: no se ha podido ocupar la línea ($Kind): $($r.Error)"
            return $r
        }
        Start-Sleep -Milliseconds $script:NetLoadWarmMs
        $last = & $b.LineLoadStatus
        $r.Source = [string]$last.Source
        if (-not $last.Running) { $broken = [string]$last.Error }
        for ($i = 0; $i -lt 4 -and $last.Running; $i++) {
            if ($ShouldStop -and (& $ShouldStop)) { $r.Cancelled = $true; return $r }
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $p = & $b.PingPair $ask 10 100 2500
            $took = [Math]::Max(1.0, $clock.Elapsed.TotalSeconds)
            $now = & $b.LineLoadStatus
            if (-not $now.Running) { $broken = [string]$now.Error; break }
            if ($ask.Count -gt 1) { $near.AddRange(@($p[$RouterIp])) }
            $far.AddRange(@($p[$script:ConnectionTarget]))
            $bytes += [double]$now.Bytes - [double]$last.Bytes
            $seconds += $took
            $last = $now
        }
    } finally {
        [void](& $b.LineLoadStop)
    }
    if ($bytes -le 0 -or $seconds -le 0) {
        $r.Error = if ($broken) { $broken } elseif ($far.Count -eq 0) { 'muestra corta' } else { 'la descarga se ha parado' }
        return $r
    }
    Complete-JuicerLoadPhase $r $near.ToArray() $far.ToArray() ($bytes * 8 / $seconds / 1e6) $Rest
    if ($broken -and -not $r.Valid) { $r.Error = $broken }
    $r
}

# The same with a download or an upload of the person's: no server is needed, and it is the way on a metered line. It is not
# measured from the first second it is seen: opening a shop's page moves some megabits too, and a real download takes a
# while to get going. A direction counts from its own limit, and the one that is furthest over it is the one that is busy: a
# download sends answers, and an upload comes with a video call.
function Measure-JuicerOwnLoad {
    param([hashtable]$Rest, [string]$RouterIp, [string]$Guid, [scriptblock]$OnStatus, [scriptblock]$ShouldStop)
    $b = Get-JuicerBackend
    $r = New-JuicerLoadPhase 'Down' $true
    $before = & $b.NetBytes $Guid
    if (-not $before) { $r.Error = 'Windows no dice cuánto usa este PC la línea'; return $r }
    if ($OnStatus) { [void](& $OnStatus 'Empieza ahora una descarga grande (un juego de Steam, por ejemplo) o la subida de un vídeo, y no la pares. Esperando a que empiece…') }
    $least = @{ Down = [double]$script:NetOwnDownMbps; Up = [double]$script:NetOwnUpMbps }
    # Seconds in a row with something over its limit, and how many of the last ones did not go on climbing.
    $seen = 0
    $steady = 0
    $last = 0.0
    for ($i = 0; $i -lt 90 -and $steady -lt 2 -and $seen -le 15; $i++) {
        if ($ShouldStop -and (& $ShouldStop)) { $r.Cancelled = $true; return $r }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        Start-Sleep -Milliseconds 1000
        $after = & $b.NetBytes $Guid
        $use = Get-JuicerLineUse $before $after ([Math]::Max(1.0, $clock.Elapsed.TotalSeconds))
        $before = $after
        $down = if ($use) { $use.DownMbps / $least.Down } else { 0.0 }
        $up = if ($use) { $use.UpMbps / $least.Up } else { 0.0 }
        if ([Math]::Max($down, $up) -lt 1) {
            if ($seen -gt 0 -and $OnStatus) { [void](& $OnStatus 'Eso ha durado muy poco. Sigo esperando a que empiece…') }
            $seen = 0
            $steady = 0
            $last = 0.0
            continue
        }
        $kind = if ($up -gt $down) { 'Up' } else { 'Down' }
        $speed = if ($kind -eq 'Up') { $use.UpMbps } else { $use.DownMbps }
        if ($seen -eq 0 -and $OnStatus) { [void](& $OnStatus 'Ya la veo: esperando a que coja velocidad…') }
        $seen++
        $steady = if ($kind -eq $r.Kind -and $last -gt 0 -and $speed -le 1.2 * $last) { $steady + 1 } else { 0 }
        $r.Kind = $kind
        $last = $speed
    }
    if ($seen -eq 0) {
        $r.Error = "no se ha visto ninguna descarga de $(Format-JuicerNetNumber $least.Down) Mb/s o más, ni subida de $(Format-JuicerNetNumber $least.Up)"
        return $r
    }
    if ($OnStatus) { [void](& $OnStatus 'Midiendo con tu descarga en marcha: no la pares todavía…') }
    $ask = @(@($(if ($Rest.Router -and $Rest.Router.Received -gt 0) { $RouterIp }), $script:ConnectionTarget) | Where-Object { $_ })
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $p = & $b.PingPair $ask 40 100 5500
    $use = Get-JuicerLineUse $before (& $b.NetBytes $Guid) ([Math]::Max(4.0, $clock.Elapsed.TotalSeconds))
    $speed = if (-not $use) { 0.0 } elseif ($r.Kind -eq 'Up') { $use.UpMbps } else { $use.DownMbps }
    if ($speed -lt $least[$r.Kind]) {
        $r.Error = "tu $(if ($r.Kind -eq 'Up') { 'subida' } else { 'descarga' }) ha bajado de $(Format-JuicerNetNumber $least[$r.Kind]) Mb/s mientras se medía"
        return $r
    }
    $near = if ($ask.Count -gt 1) { @($p[$RouterIp]) } else { @() }
    Complete-JuicerLoadPhase $r $near @($p[$script:ConnectionTarget]) $speed $Rest
    $r
}

# --- Where it fails -----------------------------------------------------------------------

# Where the advice of each verdict comes from: the hop inside the house, the way out of the router, and so on.
$script:NetVerdictSides = @{
    'nadie' = @('Nadie'); 'sin-internet' = @('SinInternet'); 'vpn' = @('Vpn'); 'pc-ocupado' = @('Ocupado'); 'tapon-cable' = @('Tapon'); 'linea' = @('Linea'); 'casa' = @('Casa')
    'no-se-sabe' = @('Casa', 'Linea'); 'reposo-casa' = @('Casa'); 'reposo-lento' = @('Casa'); 'reposo-fuera' = @('Fuera'); 'reposo-no-se-sabe' = @('Casa', 'Fuera')
}

# «en el repetidor», «por wifi»: which part of the house. '' when it is not known.
function Get-JuicerHomePart {
    param([AllowNull()][hashtable]$Link, [string]$Setup)
    if ($Setup -in 'Repetidor', 'Mesh', 'Plc') { return ", $($script:NetSetups[$Setup].In)" }
    if ($Link -and $Link.Wireless) { return ', por wifi' }
    ''
}

# A way to the router that is not a cable from end to end, as far as is known: there, pauses come and go.
function Test-JuicerShakyWay {
    param([AllowNull()][hashtable]$Link, [string]$Setup)
    [bool](($Link -and $Link.Wireless) -or $Setup -in 'Repetidor', 'Mesh', 'Plc')
}

# What a calm line says by itself, as a verdict: @{ Id; Severity; Title; Detail }, or $null when it says it is fine.
function Get-JuicerRestVerdict {
    param([hashtable]$Rest, [hashtable]$Calm, [AllowNull()][hashtable]$Link, [string]$Setup)
    $part = Get-JuicerHomePart $Link $Setup
    $who = if ($Setup -eq 'Movil') { 'el móvil' } else { 'el router' }
    switch ($Calm.Id) {
        'Casa' { @{ Id = 'reposo-casa'; Severity = 'Medio'; Title = "Falla ya en calma, entre tu PC y ${who}$part"; Detail = 'Sin nadie ocupando la línea, las respuestas llegan tarde o se pierden antes de salir de casa.' } }
        'Lento' { @{ Id = 'reposo-lento'; Severity = 'Bajo'; Title = "Llegar hasta $who te cuesta $(Format-JuicerMs $Rest.Router.Median) ms, ya en calma"; Detail = 'Por cable directo suele ser menos de 2 y por wifi, unos pocos. No se pierde nada: sólo va más lento.' } }
        'Fuera' { @{ Id = 'reposo-fuera'; Severity = 'Medio'; Title = "Es de tu $(if ($Setup -eq 'Movil') { 'móvil' } else { 'router' }) hacia fuera"; Detail = 'Mide a otra hora; si sigue igual, llama a tu operador con estas cifras.' } }
        'NoSeSabe' { @{ Id = 'reposo-no-se-sabe'; Severity = 'Medio'; Title = 'Tu conexión es irregular ya en calma, y no se puede saber dónde'; Detail = 'Tu router no responde a la prueba, así que puede ser entre tu PC y él, o de él hacia fuera.' } }
        default { $null }
    }
}

# Where it fails, in one main verdict and at most a second one (Second: the calm's, when what counts most is the busy
# line). Rest: Measure-JuicerCalm. Down and Up: Measure-JuicerLoad, or $null. Confirmed: whether the measurement before said
# the same. CityMs: the nearest city of the test of cities, when it has been done.
#   Id, Severity (as in the findings), Title, Detail
#   Why      the figures it comes from: to be always shown
#   Explain  what nobody guesses about a way of being connected, or ''
#   UpOnly   only uploading spoils it; Added, how many ms the worse direction adds
function Get-JuicerNetVerdict {
    param([Parameter(Mandatory)][hashtable]$Rest, [AllowNull()][hashtable]$Down, [AllowNull()][hashtable]$Up, [string]$Setup = '', [AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Route, [bool]$Confirmed, $CityMs)
    $v = @{ Id = ''; Severity = 'Medio'; Title = ''; Detail = ''; Why = ''; Explain = ''; UpOnly = $false; Added = $null; Second = $null }
    $calm = Get-JuicerCalmVerdict $Rest.Router $Rest.Internet $Rest.Pairs
    if ($calm.Id -eq 'Nadie') {
        $v.Id = 'nadie'
        $v.Title = 'No ha respondido nadie a la prueba'
        $v.Detail = 'O no hay conexión, o algo la bloquea (un cortafuegos o una VPN).'
        return $v
    }
    if ($calm.Id -eq 'SinInternet') {
        $v.Id = 'sin-internet'
        $v.Title = 'Tu router responde, pero internet no'
        $v.Detail = 'Si tampoco se abren las páginas web, el corte está de tu router hacia fuera.'
        return $v
    }

    # The direction that spoils it most is the one that counts.
    $worst = $null
    foreach ($phase in $Down, $Up) { if ($phase -and $phase.Valid -and (-not $worst -or $phase.Added -gt $worst.Added)) { $worst = $phase } }
    $router = $Rest.Router -and $Rest.Router.Received -gt 0
    $far = Format-JuicerMs $Rest.Internet.Median
    if ($worst) {
        $v.Added = $worst.Added
        $v.UpOnly = [bool]($Up -and $Up.Valid -and $Up.Added -ge $script:NetAddedSome -and (-not $Down -or -not $Down.Valid -or $Down.Added -lt $script:NetAddedSome))
        $busy = if ($worst.Median -ge $script:NetLostMs) { 'más de 1000' } else { Format-JuicerMs $worst.Median }
        $near = if ($router -and $null -ne $worst.AddedRouter) { "Hasta tu router: $(Format-JuicerMs $Rest.Router.Median) ms en calma, $(Format-JuicerMs $worst.Router.Median) con la línea ocupada." } else { 'Tu router no responde lo bastante a esta prueba.' }
        $v.Why = "$near Hasta internet: $far y $busy."
    } else {
        $near = if ($router) { "Hasta tu router: $(Format-JuicerPingStats $Rest.Router)." } elseif ($Rest.Router) { 'Tu router no responde a esta prueba.' } else { '' }
        $v.Why = "$near Hasta internet: $(Format-JuicerPingStats $Rest.Internet).".Trim()
    }

    if ($Route -and $Route.Virtual) {
        $v.Id = 'vpn'
        $v.Severity = 'Info'
        $v.Title = 'Todo pasa por tu VPN: desconéctala y mide otra vez'
        $v.Detail = "Lo medido incluye el rodeo por «$($Route.Name)», así que no dice cómo va tu línea."
        return $v
    }
    if ($Rest.Use -and $Rest.Use.Busy) {
        $v.Id = 'pc-ocupado'
        $v.Title = "Este PC estaba usando internet mientras se medía ($(Format-JuicerLineUse $Rest.Use))"
        $v.Detail = 'Así no se puede saber cómo va tu línea. Para la descarga, el vídeo o la copia en la nube y mide otra vez.'
        return $v
    }

    $second = Get-JuicerRestVerdict $Rest $calm $Link $Setup
    $wired = $Link -and -not $Link.Wireless
    $part = Get-JuicerHomePart $Link $Setup
    if ($worst -and $worst.Added -ge $script:NetAddedSome) {
        $v.Severity = if ($worst.Added -ge $script:NetAddedPlay) { 'Medio' } else { 'Bajo' }
        $seems = if ($Confirmed) { 'se forma' } else { 'parece formarse' }
        $linkMbps = if ($Link) { [double]$Link.LinkSpeed / 1e6 } else { 0 }
        if ($wired -and $linkMbps -gt 0 -and $linkMbps -le 100 -and $worst.Mbps -ge $script:NetFullCable * $linkMbps) {
            $v.Id = 'tapon-cable'
            $v.Title = "El tapón es el cable: va a $(Format-JuicerLinkSpeed $Link.LinkSpeed) y la prueba lo ha llenado"
            $v.Detail = if ($Setup -in 'Repetidor', 'Mesh', 'Plc') { "Es el tope $(($script:NetSetups[$Setup].In) -replace '^en el', 'del'): no lo arregla otro cable. Para jugar sobra, si las descargas no lo llenan." } elseif ($Link.MaxLinkMbps -gt 0 -and $Link.MaxLinkMbps -le 100) { 'Es lo máximo del puerto de red de tu PC. Para jugar sobra, si las descargas no lo llenan.' } else { 'Para jugar sobra, si las descargas no lo llenan.' }
        } elseif ($wired -and $Setup -eq 'Router') {
            # Between a cable and a router there is nowhere for a queue to form: a router with its hands full answers its own
            # pings late, and that is all a slow answer means here.
            $v.Id = 'linea'
        } elseif ($null -eq $worst.AddedRouter) {
            $v.Id = 'no-se-sabe'
            $v.Title = 'Con la línea ocupada se forma un atasco, y no se puede saber dónde'
            $v.Detail = "Tu router no responde a la prueba: puede ser entre tu PC y él$part, o en la salida a internet. Van los remedios de los dos sitios."
        } elseif ($worst.AddedRouter -ge $script:NetHomeShare * $worst.Added) {
            $v.Id = 'casa'
            $who = if ($Setup -eq 'Movil') { 'el móvil' } else { 'el router' }
            $v.Title = "Cuando la línea se llena, el atasco $seems entre tu PC y ${who}$part"
            $v.Detail = 'La salida a internet aguanta mejor: lo que se llena es ese tramo.'
        } else {
            $v.Id = 'linea'
        }
        if ($v.Id -eq 'linea') {
            if ($Setup -eq 'Movil') {
                $v.Title = 'El atasco se forma en la red del móvil'
                $v.Detail = 'Es lo que pasa cuando alguien descarga o sube algo mientras juegas, y en una red móvil se nota antes.'
            } else {
                $v.Title = 'El atasco se forma en tu router, en la salida a internet'
                $v.Detail = 'Es lo que pasa cuando alguien descarga o sube algo mientras juegas.'
            }
        }
        if ($v.UpOnly) { $v.Detail += ' Sobre todo al subir: vídeos, fotos a la nube o directos.' }
        # The calm's is only worth telling when it sends somewhere else.
        if ($second -and $script:NetVerdictSides[$second.Id][0] -notin $script:NetVerdictSides[$v.Id]) { $v.Second = $second }
    } elseif ($second) {
        foreach ($k in 'Id', 'Severity', 'Title', 'Detail') { $v[$k] = $second[$k] }
    } elseif (-not $worst) {
        $v.Id = 'sin-carga'
        $v.Severity = 'Ok'
        $v.Title = 'En calma va bien. Falta ver qué pasa con la línea ocupada'
        $v.Detail = 'Es cuando se estropean las partidas: al descargar o subir algo alguien de casa.'
    } else {
        $v.Id = 'bien'
        $v.Severity = 'Ok'
        $with = if ($Down -and $Down.Valid -and $Up -and $Up.Valid) { 'ocupada' } elseif ($worst.Kind -eq 'Up') { 'con una subida' } else { 'con una descarga' }
        $v.Title = "Tu conexión va bien, en calma y $with"
        $v.Detail = 'No hace falta tocar nada.'
        if ($null -ne $CityMs -and $CityMs -ge 60) { $v.Detail += ' Lo que te queda es distancia, y eso no lo baja ningún ajuste.' }
    }
    # Where there is air (or the wires of the house) in between, ten good seconds do not prove a good evening.
    if ($v.Id -in 'bien', 'sin-carga' -and (Test-JuicerShakyWay $Link $Setup)) { $v.Detail += ' Si notas tirones al jugar, usa «Vigilar mientras juego»: van y vienen, y en 10 segundos pueden no salir.' }
    if ($wired -and 'Casa' -in $script:NetVerdictSides[$v.Id]) {
        if ($Setup -eq 'Repetidor') { $v.Explain = 'El cable sólo une tu PC con el repetidor. De ahí al router se sigue yendo por wifi, y ahí suelen estar los tirones: por eso no suele ir mejor que un buen wifi.' }
        elseif ($Setup -eq 'Mesh') { $v.Explain = 'El cable sólo une tu PC con ese aparato. De ahí al router se suele ir por wifi, y ahí suelen estar los tirones.' }
        elseif ($Setup -in '', 'NoSe') { $v.Explain = 'Si tu cable llega a un repetidor, a un PLC o a un aparato mesh, el atasco está en el tramo entre ese aparato y el router, y no en tu cable.' }
    }
    $v
}

# The lines under the verdict: «En calma: 14 ms. Con una descarga: 180 ms. Con una subida: 95 ms.» and what they are worth.
function Get-JuicerNetLines {
    param([hashtable]$Rest, [AllowNull()][hashtable]$Down, [AllowNull()][hashtable]$Up)
    if (-not $Rest.Internet -or $Rest.Internet.Received -eq 0) { return }
    $ms = { param($Phase) if ($Phase.Median -ge $script:NetLostMs) { 'más de 1000 ms' } else { "$(Format-JuicerMs $Phase.Median) ms" } }
    $line = "En calma: $(Format-JuicerMs $Rest.Internet.Median) ms."
    if ($Down -and $Down.Valid) { $line += " Con una descarga: $(& $ms $Down) ($($Down.Word.ToLowerInvariant()))." }
    if ($Up -and $Up.Valid) { $line += " Con una subida: $(& $ms $Up) ($($Up.Word.ToLowerInvariant()))." }
    $line
    $speeds = @(
        if ($Down -and $Down.Valid) { "$(Format-JuicerMbps $Down.Mbps) de bajada" }
        if ($Up -and $Up.Valid) { "$(Format-JuicerMbps $Up.Mbps) de subida" }
    )
    if ($speeds.Count -gt 0) { "La prueba ha llegado a $($speeds -join ' y '). Si tienes contratado mucho más, la línea no se ha llenado y este resultado se queda corto." }
    'Se mide con ping. Tu juego usa otro tipo de paquetes y puede notarlo algo distinto.'
}

# For «Copiar las cifras», to show them to the operator: nothing in it tells whose house it is.
function Format-JuicerNetFigures {
    param([hashtable]$Rest, [AllowNull()][hashtable]$Down, [AllowNull()][hashtable]$Up, [hashtable]$Verdict, [string]$Line, [string]$SetupLine, [datetime]$Now)
    $out = @("Mi conexión, $(Format-JuicerLongDate $Now), $($Now.ToString('HH\:mm', [Globalization.CultureInfo]::InvariantCulture))")
    if ($Line) { $out += "$Line. $SetupLine".Trim() }
    if ($Rest.Router -and $Rest.Router.Received -gt 0) { $out += "En calma, hasta el router: $(Format-JuicerPingStats $Rest.Router)" }
    if ($Rest.Internet -and $Rest.Internet.Received -gt 0) { $out += "En calma, hasta internet ($script:ConnectionTarget): $(Format-JuicerPingStats $Rest.Internet)" }
    foreach ($phase in $Down, $Up) {
        if (-not $phase -or -not $phase.Valid) { continue }
        $what = if ($phase.Kind -eq 'Up') { 'Con una subida' } else { 'Con una descarga' }
        $ms = if ($phase.Internet.Received -gt 0) { Format-JuicerPingStats $phase.Internet } else { 'sin respuestas' }
        $out += "$what a $(Format-JuicerMbps $phase.Mbps), hasta internet: $ms"
    }
    $out += $Verdict.Title
    $out -join "`r`n"
}

# --- What to do ---------------------------------------------------------------------------
#
# One row per piece of advice. On: the side of NetVerdictSides it is for. Setup and By: only connected to those, by cable
# or by wifi; without them, any. When: only if it is true. Order: the smaller, the sooner. Cost: 0 nothing, 1 a cable,
# 2 something bigger to buy. Fix: the tweak of NetTool.ps1 that does it, only while it is among the offers. Url: 'router' or
# a page of Settings. NoAgain: measuring at once would not tell anything. OnlyMeasured: it leans on a measurement, so it is
# not given after a watch. Order, Title, Why and How may be code, which gets the case:
# @{ Setup; Link; Wlan; Band; Dbm; Calm; UpOnly; Down; Up; DownTo; UpTo; Offers; Watched }.
#
# Repeater joined by 5 GHz, with its channels: https://community.tp-link.com/en/smart-home/stories/detail/501914
# Plain QoS helps little, and SQM is the remedy: https://www.bufferbloat.net and
# https://openwrt.org/docs/guide-user/network/traffic-shaping/sqm (which starts from 90 % of the measured speed).
$script:HomeNetAdvice = @(
    # Between this PC and the router
    @{ Id = 'usar-cable'; On = 'Casa', 'Fuera'; By = 'Wifi'; Order = 1; Cost = 0; Fix = 'red.cableprimero'
        Title = 'Usa el cable que ya tienes puesto'; Why = 'Tienes un cable conectado, pero Windows está saliendo por el wifi.'
        How = 'Apaga el wifi del PC mientras juegas. O pruébalo desde aquí: Win Juicer mide por los dos y se queda con el cable sólo si va igual o mejor.' }
    @{ Id = 'tarjeta-velocidad'; On = 'Casa', 'Tapon'; Order = 2; Cost = 0; Fix = 'reparar.tarjetared'
        Title = 'Quita la velocidad que tiene fijada tu tarjeta de red'; Why = 'Alguien la dejó fija en una velocidad baja.'; How = 'Se arregla desde aquí. Internet se corta unos segundos.' }
    @{ Id = 'mirar-aparato'; On = 'Casa'; Setup = '', 'NoSe'; By = 'Cable'; Order = 3; Cost = 0; NoAgain = $true
        Title = 'Mira a qué aparato llega tu cable, y dilo aquí'; Why = 'Si llega a un repetidor, a un aparato mesh o a un PLC, el fallo suele estar entre ese aparato y el router, y no en tu cable. Lo que hay que hacer es distinto.'
        How = 'Sigue el cable desde el PC. Si acaba en una caja enchufada a la pared, no es el router: el router es el aparato al que llega la línea de la calle.' }
    @{ Id = 'wifi-del-router'; On = 'Casa'; Setup = 'Repetidor'; By = 'Wifi'; Order = 5; Cost = 0
        Title = 'Prueba a conectarte al wifi del router'; Why = 'Por un repetidor, todo pasa dos veces por el aire. Puede ir mejor aunque veas menos rayas.'
        How = 'Elige en Windows la red del router. Si se llama igual que la del repetidor, desenchúfalo un momento.' }
    @{ Id = 'acercar'; On = 'Casa'; By = 'Wifi'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Cost = 0
        When = { param($c) $null -ne $c.Dbm -and $c.Dbm -lt $script:NetFairDbm }
        Order = { param($c) if ($c.Dbm -le $script:NetWeakDbm) { 4 } else { 9 } }
        Title = { param($c) if ($c.Setup -in 'Repetidor', 'Mesh', 'Plc') { "Acerca el PC $($script:NetSetups[$c.Setup].To -replace '^a un', 'al')" } else { 'Acerca el PC al router, o saca el router del mueble' } }
        Why = { param($c) "La señal te llega $(if ($c.Dbm -le $script:NetWeakDbm) { 'mala' } else { 'justa' }) ($($c.Dbm) dBm), y ningún ajuste de Windows la sube." }
        How = 'Cada pared cuenta, y los muebles, los espejos y los suelos también. Ponlo alto y a la vista.' }
    @{ Id = 'red-5ghz'; On = 'Casa'; By = 'Wifi'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Cost = 0
        When = { param($c) $c.Band -in '2,4 GHz', '' }
        Order = { param($c) if ($c.Band) { 7 } else { 15 } }
        Title = 'Conéctate a la red de 5 GHz'
        Why = { param($c) $w = if ($c.Band) { 'Estás en la de 2,4 GHz, la más llena de vecinos y Bluetooth.' } else { 'La de 2,4 GHz es la más llena de vecinos y Bluetooth.' }; if ($null -ne $c.Dbm -and $c.Dbm -le $script:NetWeakDbm) { "$w Llega menos lejos: acércate primero." } else { $w } }
        How = 'Si sólo ves una red, pon en el router nombres distintos a la de 2,4 y a la de 5 GHz para poder elegir. Si no tiene 5 GHz, ponle en 2,4 el canal 1, 6 u 11 y un ancho de 20 MHz.'; Url = 'router' }
    @{ Id = 'wifi-ahorro'; On = 'Casa'; By = 'Wifi'; Order = 8; Cost = 0; Fix = 'red.wifiahorro'; When = { param($c) $c.Calm }
        Title = 'Prueba tu wifi sin ahorro de energía'; Why = 'Es una de las causas de los tirones en calma.'; How = 'Se prueba desde aquí: mide con y sin él, unos dos minutos, y se queda sólo si se nota.' }
    @{ Id = 'wifi-parones'; On = 'Casa'; By = 'Wifi'; Order = 6; Cost = 0; NoAgain = $true; Fix = 'red.wifiescaneo'; When = { param($c) $c.Calm }
        Title = 'Prueba el ajuste contra los parones del wifi'; Why = 'Al vigilar tu wifi hubo parones dentro de casa.'; How = 'Ponlo desde aquí y vuelve a vigilar mientras juegas: se compara con lo de antes.' }
    @{ Id = 'vigilar'; On = 'Casa'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Cost = 0; NoAgain = $true; OnlyMeasured = $true; When = { param($c) $c.Calm -and (Test-JuicerShakyWay $c.Link $c.Setup) }
        # By cable to a repeater or the like, what there is to do with it goes first.
        Order = { param($c) if ($c.Link -and $c.Link.Wireless) { 10 } else { 13 } }
        Title = 'Vigila tu conexión mientras juegas'; Why = 'Los parones van y vienen, y una prueba de 10 segundos puede no pillarlos. Así se ve a qué hora son, y si vienen de tu casa o de fuera.'; How = 'Usa «Vigilar mientras juego», juega como siempre y párala al acabar.' }

    @{ Id = 'repetidor-5ghz'; On = 'Casa'; Setup = 'Repetidor'; Cost = 0
        Order = { param($c) if ($c.Calm) { 12 } else { 11 } }
        Title = 'Haz que el repetidor se una al router por 5 GHz'; Why = 'Ese tramo lo comparte todo lo que cuelga del repetidor, y por 2,4 GHz cabe mucho menos.'
        How = 'Míralo en la app o en la página del repetidor. Si le cuesta, pon nombres distintos a las redes de 2,4 y 5 GHz del router y fija el canal de 5 GHz entre 36 y 48, o entre 149 y 165.' }
    @{ Id = 'repetidor-aparatos'; On = 'Casa'; Setup = 'Repetidor'; Cost = 0
        Order = { param($c) if ($c.Calm) { 14 } else { 12 } }
        Title = 'Pasa al wifi del router los aparatos que lleguen bien a él'; Why = 'Todo lo que cuelga del repetidor comparte el mismo tramo por wifi: si uno descarga, lo notan los demás.'
        How = 'Empieza por la tele, la consola y los móviles que estén cerca del router.' }
    @{ Id = 'repetidor-sitio'; On = 'Casa'; Setup = 'Repetidor'; Cost = 0
        Order = { param($c) if ($c.Calm) { 11 } else { 13 } }
        Title = 'Pon el repetidor a medio camino, no al lado del PC'; Why = 'Tiene que llegarle bien el router: desde un sitio donde ya llega mal, sólo repite lo malo.'
        How = 'Muévelo hacia el router. Muchos tienen una luz que dice si están demasiado lejos.' }
    @{ Id = 'repetidor-comparar'; On = 'Casa'; Setup = 'Repetidor'; By = 'Cable'; Order = 15; Cost = 0; OnlyMeasured = $true
        Title = 'Compara: conecta el PC al wifi del router y mide'; Why = 'Sólo midiendo se sabe qué va mejor en tu casa, si ese wifi o el repetidor.'; How = 'Si tu PC tiene wifi, quita el cable, únelo a la red del router y mide otra vez: se compara con lo de ahora.' }
    @{ Id = 'mesh-principal'; On = 'Casa'; Setup = 'Mesh'; Order = 5; Cost = 0
        Title = 'Conéctate al aparato que está unido al router'; Why = 'Los demás hablan con él por wifi, y ese tramo es el que falla.'; How = 'Si no te llega, acerca los aparatos entre sí.' }
    @{ Id = 'plc-pared'; On = 'Casa'; Setup = 'Plc'; Order = 5; Cost = 0
        Title = 'Enchufa los PLC a la pared, sin regleta'; Why = 'Van por la instalación eléctrica, y una regleta o un filtro les quita mucho.'; How = 'Los dos aparatos. Si puedes, en el mismo circuito de la casa.' }
    @{ Id = 'plc-comparar'; On = 'Casa'; Setup = 'Plc'; Order = 6; Cost = 0; OnlyMeasured = $true
        Title = 'Compara con el wifi de 5 GHz'; Why = 'Depende de la casa: quédate con el que mida mejor.'; How = 'Desconecta el PLC, únete al wifi de 5 GHz del router y mide otra vez: se compara con lo de ahora.' }
    @{ Id = 'no-descargar'; On = 'Casa'; Setup = 'Router', 'Mesh', 'Plc', 'NoSe', '', 'Repetidor'; Cost = 0; When = { param($c) -not $c.Calm }
        Order = { param($c) if ($c.Setup -eq 'Repetidor') { 16 } else { 11 } }
        Title = 'Mientras juegas, que nadie descargue ni vea vídeo por ese tramo'; Why = 'Lo comparten todos los aparatos que van por él, tu PC también.'; How = 'Pausa Steam, Epic y las copias en la nube, y pon la tele por cable o por otro wifi.' }
    @{ Id = 'otro-puerto'; On = 'Casa'; Setup = 'Router', 'NoSe', ''; By = 'Cable'; Order = 11; Cost = 0; When = { param($c) $c.Calm }
        Title = 'Prueba otro puerto del router'; Why = 'Es lo más rápido de descartar.'; How = 'Cambia el cable a otro agujero del router, y mira que entre hasta hacer clic en los dos lados.' }
    @{ Id = 'medir-solo'; On = 'Casa'; Setup = 'Router'; By = 'Cable'; Order = 12; Cost = 0; OnlyMeasured = $true; When = { param($c) $c.Calm }
        Title = 'Mide otra vez sin nadie usando la línea'; Why = 'Desde aquí no se ve lo que hacen los demás aparatos de casa, y un router muy ocupado contesta mal.'; How = 'Para descargas, vídeos y copias en la nube en toda la casa.' }
    @{ Id = 'reiniciar'; On = 'Casa'; Setup = 'Router', 'NoSe', ''; By = 'Cable'; Order = 13; Cost = 0; When = { param($c) $c.Calm }
        Title = 'Apaga el router medio minuto'; Why = 'A veces se queda atascado.'; How = 'Desenchúfalo, espera y vuelve a enchufarlo. Tarda unos minutos en volver.' }
    @{ Id = 'otro-cable'; On = 'Casa'; Setup = 'Router', 'NoSe', ''; By = 'Cable'; Order = 11; Cost = 1; When = { param($c) $c.Calm }
        Title = 'Cambia el cable por uno Cat 5e o mejor'; Why = 'Un cable doblado o viejo pierde datos.'; How = 'Si tienes otro por casa, prueba primero con ése.' }
    @{ Id = 'cable-al-router'; On = 'Casa'; By = 'Wifi'; Setup = 'Router', 'Repetidor', 'Plc', 'NoSe', ''; Order = 10; Cost = 1
        Title = 'Un cable del PC al router'; Why = 'Es lo que más quita los tirones: por cable no hay señal, ni vecinos, ni paredes.'; How = 'Cat 5e o mejor. Si no puedes dejarlo puesto, tiéndelo para jugar.' }
    @{ Id = 'repetidor-cable'; On = 'Casa'; Setup = 'Repetidor'; Order = 11; Cost = 1
        Title = 'Une el repetidor al router con un cable (modo punto de acceso)'; Why = 'Desaparece el tramo por wifi, que es donde está el fallo.'
        How = 'Muchos repetidores sólo tienen un puerto: si lo ocupa ese cable, tu PC necesita un switch pequeño, o lleva el cable directo al PC, que es aún mejor para jugar.' }
    @{ Id = 'mesh-cable'; On = 'Casa'; Setup = 'Mesh'; Order = 10; Cost = 1
        Title = 'Une los aparatos mesh con un cable'; Why = 'Desaparece el tramo por wifi entre ellos.'; How = 'Casi todos lo admiten y lo detectan solos.' }
    @{ Id = 'plc-cable'; On = 'Casa'; Setup = 'Plc'; By = 'Cable'; Order = 10; Cost = 1
        Title = 'Un cable del PC al router'; Why = 'Es lo único que no depende ni de la instalación eléctrica ni del wifi.'; How = 'Cat 5e o mejor. Si no puedes dejarlo puesto, tiéndelo para jugar.' }
    @{ Id = 'comprar'; On = 'Casa'; Setup = 'Router', 'Repetidor', 'Mesh', 'NoSe', ''; By = 'Wifi'; Order = 20; Cost = 2
        Title = 'Si no puedes pasar un cable: un PLC'; Why = 'Lleva la red por los enchufes. Según la instalación va muy bien o muy mal, y no se sabe hasta probarlo.'; How = 'Cómpralo donde lo puedas devolver, y mide.' }
    @{ Id = 'comprar-repetidor'; On = 'Casa'; Setup = 'Repetidor', 'Mesh'; By = 'Cable'; Order = 20; Cost = 2
        Title = 'Si no puedes pasar un cable: un PLC, o un mesh con una banda sólo para hablar con el router'; Why = 'Así ese tramo no compite con los demás aparatos.'; How = 'Cómpralo donde lo puedas devolver, y mide.' }

    # Internet through a phone: wherever it fails
    @{ Id = 'movil-usb'; On = 'Casa', 'Linea', 'Fuera'; Setup = 'Movil'; By = 'Wifi'; Order = 1; Cost = 0
        Title = 'Une el móvil por USB en vez de por su wifi'; Why = 'Un salto menos por el aire, y el móvil se carga.'; How = 'En el móvil, activa compartir internet por USB.' }
    @{ Id = 'movil-ventana'; On = 'Casa', 'Linea', 'Fuera'; Setup = 'Movil'; Order = 2; Cost = 0
        Title = 'Pon el móvil junto a una ventana'; Why = 'Lo que más cambia es la cobertura.'; How = 'Prueba en dos o tres sitios y mide en cada uno.' }
    @{ Id = 'movil-solo'; On = 'Casa', 'Linea', 'Fuera'; Setup = 'Movil'; Order = 3; Cost = 0
        Title = 'Que el móvil no haga nada más'; Why = 'Sus copias, sus actualizaciones y los demás aparatos que comparten su red van por el mismo sitio que tu juego.'; How = 'Enchúfalo, cierra lo que descargue y desconecta de él los demás aparatos.' }
    @{ Id = 'movil-varia'; On = 'Casa', 'Linea', 'Fuera'; Setup = 'Movil'; Order = 4; Cost = 0; NoAgain = $true
        Title = 'La red móvil varía por sí sola'; Why = 'Cambia con la hora y con la gente que haya en la misma antena: eso no se arregla desde el PC.'; How = 'Si puedes, juega online con otra conexión y deja el móvil para cuando no haya otra.' }

    # The way out of the router
    @{ Id = 'sqm'; On = 'Linea'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 10; Cost = 0; Url = 'router'
        Title = 'Busca en tu router «SQM», «cake» o «fq_codel», y actívalo'; Why = 'Reparte la línea para que nadie haga cola: es el remedio de verdad, y vale para todos los aparatos de casa.'
        How = { param($c)
            # Some old routers ask for them, and nobody has to multiply.
            $kbps = if ($c.UpTo -and $c.UpTo -lt 10) { " Si te los pide en kb/s, son $([int][Math]::Round($c.DownTo * 1000)) y $([int][Math]::Round($c.UpTo * 1000))." } else { '' }
            $n = if ($c.DownTo -and $c.UpTo) { "Ponle $(Format-JuicerNetNumber $c.DownTo) Mb/s de bajada y $(Format-JuicerNetNumber $c.UpTo) Mb/s de subida, un poco menos de lo que da tu línea.$kbps Si el ping aún sube, baja los números; si va bien, súbelos poco a poco." } else { 'Te pedirá la velocidad de tu línea: ponle un 10 % menos de lo que mida, de bajada y de subida.' }
            "$n Tu velocidad máxima baja un poco; a cambio, el ping no se dispara. Apunta antes lo que hay. Si sólo trae «QoS», dar prioridad a tu PC ayuda algo, menos que esto. Muchos routers de operador no traen nada: entonces, lo siguiente." } }
    @{ Id = 'limitar-descargas'; On = 'Linea'; Order = 11; Cost = 0; When = { param($c) -not $c.UpOnly }
        Title = 'Pon un límite a las descargas de este PC'; Why = 'Sirve aunque tu router no deje cambiar nada. Sólo frena este PC: si descarga otro aparato de casa, hay que limitarlo en ese aparato.'
        How = { param($c) $n = if ($c.SteamTo) { " a unos $(Format-JuicerNetNumber $c.SteamTo) Mb/s" } else { ' por debajo de tu velocidad' }; "En los ajustes de Steam, apartado de descargas, limita la velocidad$n (fíjate en la unidad que pide). Epic y otros tienen un límite parecido. O descarga cuando no juegues." } }
    @{ Id = 'copias-nube'; On = 'Linea'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Cost = 0
        Order = { param($c) if ($c.UpOnly) { 9 } else { 12 } }
        Title = 'Pausa las copias en la nube mientras juegas'; Why = 'Suben sin avisar, y la subida es lo primero que se llena.'; How = 'OneDrive y Google Drive: botón derecho en su icono junto al reloj, pausar. Mira también las fotos de los móviles.' }
    @{ Id = 'windows-update'; On = 'Linea'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 13; Cost = 0; Url = 'ms-settings:delivery-optimization'
        When = { param($c) -not $c.UpOnly }
        Title = 'Pon un límite a las actualizaciones de Windows'; Why = 'Descargan cuando quieren.'; How = 'En Optimización de distribución, dentro de Opciones avanzadas, limita el ancho de banda de descarga.' }
    @{ Id = 'router-propio'; On = 'Linea'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 20; Cost = 2
        Title = 'Un router propio que tenga SQM, detrás del de tu operador'; Why = 'Es la salida si el tuyo no lo trae y lo demás no te basta.'; How = 'Mira que ponga «SQM», «cake» o «fq_codel»: que sea caro no quiere decir que lo tenga. Cómpralo donde lo puedas devolver.' }

    # A cable that is the narrowest part
    @{ Id = 'tapon-limitar'; On = 'Tapon'; Order = 5; Cost = 0
        Title = { param($c) "Limita las descargas a unos $([int][Math]::Round($c.Link.LinkSpeed / 1e6 * 0.8)) Mb/s ($([int][Math]::Round($c.Link.LinkSpeed / 8e6 * 0.8)) MB/s) mientras juegas" }
        Why = 'Con el cable sin llenar, no hay cola y el ping no sube.'; How = 'En los ajustes de Steam, apartado de descargas, limita la velocidad (fíjate en la unidad que pide). Epic y otros tienen un límite parecido.' }
    @{ Id = 'tapon-puerto'; On = 'Tapon'; Setup = 'Router', 'NoSe', ''; Order = 6; Cost = 0; When = { param($c) -not ($c.Link.MaxLinkMbps -gt 0 -and $c.Link.MaxLinkMbps -le 100) }
        Title = 'Prueba otro puerto del router'; Why = 'Entre dos aparatos de 1 Gb/s, el enlace tendría que ir a 1 Gb/s.'; How = 'Si al cambiarlo pone «Por cable, a 1 Gb/s», era eso. Algunos routers tienen un puerto lento a propósito.' }
    @{ Id = 'tapon-cable'; On = 'Tapon'; Setup = 'Router', 'NoSe', ''; Order = 6; Cost = 1; When = { param($c) -not ($c.Link.MaxLinkMbps -gt 0 -and $c.Link.MaxLinkMbps -le 100) }
        Title = 'Cambia el cable por uno Cat 5e o mejor'; Why = 'Con un hilo roto, el enlace se queda en 100 Mb/s.'; How = 'Si tienes otro por casa, prueba primero con ése.' }

    # From the router on
    @{ Id = 'otros-aparatos'; On = 'Fuera'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 11; Cost = 0
        Title = 'Mira que nadie esté usando la línea en casa'; Why = { param($c) "Este PC no la $(if ($c.Watched) { 'estaba llenando' } else { 'usaba' }), pero lo que hacen los demás aparatos no se ve desde aquí." }; How = 'Para vídeos, descargas y copias en la nube en toda la casa.' }
    @{ Id = 'otra-hora'; On = 'Fuera'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 12; Cost = 0; NoAgain = $true
        Title = { param($c) if ($c.Watched) { 'Vigila también a otra hora' } else { 'Mide a otra hora' } }; Why = 'Si sólo falla por la noche, la red de tu operador va llena a esa hora.'
        How = { param($c) "Una vez por la mañana y otra a la hora a la que $(if ($c.Watched) { 'sueles jugar, al menos 10 minutos' } else { 'juegas' }): se guardan y se comparan." } }
    @{ Id = 'operador'; On = 'Fuera'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 13; Cost = 0; NoAgain = $true
        Title = 'Copia las cifras y llama a tu operador'; Why = 'Con el router bien y nadie usando la línea, lo que falla es suyo.'; How = 'Díselas tal cual: pérdidas y variación, a qué horas y desde cuándo.' }

    # Nothing to measure
    @{ Id = 'abrir-web'; On = 'Nadie', 'SinInternet'; Order = 1; Cost = 0; NoAgain = $true
        Title = 'Abre una página web'; Why = 'Si se abre, tienes internet y algo bloquea esta prueba (un cortafuegos, una VPN o el operador): no hay nada que arreglar aquí.'; How = 'Prueba también en el móvil, con su wifi puesto y los datos quitados.' }
    @{ Id = 'conexion-puesta'; On = 'Nadie'; Order = 2; Cost = 0
        Title = { param($c) if ($c.Link -and -not $c.Link.Wireless) { 'Mira que el cable esté bien puesto en los dos lados' } else { 'Mira que el wifi esté encendido y unido a tu red' } }
        Why = 'Es lo más corriente cuando no contesta ni el router.'; How = 'Icono de red junto al reloj. En un portátil, mira también el modo avión.' }
    @{ Id = 'reiniciar-router'; On = 'Nadie', 'SinInternet'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 3; Cost = 0
        Title = 'Apaga el router medio minuto y vuelve a encenderlo'; Why = 'Es lo primero que te van a pedir si llamas.'
        How = { param($c) if ($c.Setup -in 'Repetidor', 'Mesh', 'Plc') { "Espera a que vuelva internet, y después haz lo mismo con $(@{ Repetidor = 'el repetidor'; Mesh = 'el aparato mesh'; Plc = 'los PLC' }[$c.Setup])." } else { 'Tarda unos minutos en volver.' } } }
    @{ Id = 'movil-datos'; On = 'Nadie', 'SinInternet'; Setup = 'Movil'; Order = 3; Cost = 0
        Title = 'Mira en el móvil que tenga datos y cobertura'; Why = 'El PC sale por él.'; How = 'Apaga y enciende compartir internet, y mira que no se te hayan acabado los datos.' }
    @{ Id = 'llamar'; On = 'SinInternet'; Setup = 'Router', 'Repetidor', 'Mesh', 'Plc', 'NoSe', ''; Order = 4; Cost = 0; NoAgain = $true
        Title = 'Llama a tu operador'; Why = 'Si las páginas no se abren y el router contesta, el corte está de él hacia fuera.'; How = 'Mira antes las luces del router: suele tener una para internet.' }

    # Measured through something else
    @{ Id = 'sin-vpn'; On = 'Vpn'; Order = 1; Cost = 0
        Title = 'Desconecta la VPN y mide otra vez'; Why = 'Con ella puesta no se ve ni tu router ni tu línea.'; How = 'Desde el propio programa de la VPN.' }
    @{ Id = 'juego-sin-vpn'; On = 'Vpn'; Order = 2; Cost = 0; NoAgain = $true
        Title = 'Si la necesitas puesta, deja el juego fuera de ella'; Why = 'Todo lo que juegas da un rodeo por sus servidores.'; How = 'Muchas VPN dejan elegir qué programas no pasan por ellas. Si la tuya no, elige su servidor más cercano.' }
    @{ Id = 'parar'; On = 'Ocupado'; Order = 1; Cost = 0
        Title = 'Para lo que está usando internet en este PC'; Why = { param($c) if ($c.Watched) { 'Varios parones fueron mientras este PC descargaba o subía algo.' } else { 'Mientras juegas también te daría retraso.' } }; How = { param($c) Get-JuicerLineUseHint $c.Windows } }
)
$script:HomeNetAgain = 'Cuando lo hayas hecho, mide otra vez y te digo si ha servido.'
$script:HomeNetWatchAgain = 'Cuando lo hayas hecho, vuelve a vigilar una partida y compara.'

# A part of a speed, for a limit that has to stay under it: never rounded up, and in tenths where a whole number would be
# too much of it. In decimal, because 5 * 0.9 is a hair under 4.5 in binary.
function Get-JuicerShareMbps {
    param([double]$Mbps, [double]$Share)
    $v = [decimal]$Mbps * [decimal]$Share
    if ($v -ge 10) { return [double][Math]::Floor($v) }
    [Math]::Max(0.1, [double]([Math]::Floor($v * 10) / 10))
}

# What to do about a verdict (Get-JuicerNetVerdict), the first thing first: @{ Id; Cost; Title; Why; How; Fix; Url } each.
# The first three are the ones to show. First what costs nothing; the best cable comes third, because it is usually the
# real remedy and must not be hidden behind «see the rest»; what has to be bought is always last. When it cannot be known
# on which side it fails, or it fails on two, they take turns. Offers: Get-JuicerNetTweakOffers. Down and Up:
# Measure-JuicerLoad. Url: '' or what to open («router»: Open-JuicerRouterPage). Watched: Get-JuicerWatchMoments, when the
# verdict comes from a watch and not from a measurement: what comes next is then another watch, and the tweak against the
# pauses that it saw goes among the ones to show.
function Get-JuicerNetAdvice {
    param([AllowNull()][hashtable]$Verdict, [string]$Setup = '', [AllowNull()][hashtable]$Link, [AllowNull()][hashtable]$Wlan, [AllowNull()][hashtable]$Down, [AllowNull()][hashtable]$Up, [AllowNull()][object[]]$Offers, [AllowNull()][hashtable]$Route, $Windows, [AllowNull()][hashtable]$Watched)
    if (-not $Verdict -or -not $script:NetVerdictSides.ContainsKey([string]$Verdict.Id)) { return }
    $case = @{
        Setup = $Setup; Link = $Link; Wlan = $Wlan; Band = $(if ($Wlan) { [string]$Wlan.Band } else { '' }); Dbm = $(if ($Wlan) { $Wlan.Dbm }); Calm = ([string]$Verdict.Id -like 'reposo-*')
        UpOnly = [bool]$Verdict.UpOnly; Down = $Down; Up = $Up; DownTo = 0; UpTo = 0; SteamTo = 0; Windows = $Windows; Watched = [bool]$Watched
        Offers = @($Offers | Where-Object { $_ -and -not $_.Skip } | ForEach-Object { $_.Id })
    }
    # The numbers for the router: only when what fails is the line, and it was Win Juicer who filled it both ways.
    if ($Verdict.Id -eq 'linea' -and $Down -and $Down.Valid -and -not $Down.Own) {
        $case.SteamTo = Get-JuicerShareMbps $Down.Mbps 0.8
        if ($Up -and $Up.Valid -and -not $Up.Own) {
            $case.DownTo = Get-JuicerShareMbps $Down.Mbps 0.9
            $case.UpTo = Get-JuicerShareMbps $Up.Mbps 0.9
        }
    }
    $say = { param($Value) if ($Value -is [scriptblock]) { & $Value $case } else { $Value } }
    $medium = Get-JuicerLinkMedium $Link
    $page = Get-JuicerRouterUrl $Route
    $sides = @($script:NetVerdictSides[$Verdict.Id])
    if ($Verdict.Second) { $sides += @($script:NetVerdictSides[$Verdict.Second.Id] | Where-Object { $_ -notin $sides }) }

    $given = @{}
    $lists = @(foreach ($side in $sides) {
            $calm = $case.Calm
            # The second verdict is always the calm's.
            if ($Verdict.Second -and $side -notin $script:NetVerdictSides[$Verdict.Id]) { $case.Calm = $true }
            $rows = @(foreach ($a in $script:HomeNetAdvice) {
                    if ($side -notin $a.On -or $given.ContainsKey($a.Id)) { continue }
                    if ($a.ContainsKey('Setup') -and $Setup -notin $a.Setup) { continue }
                    if ($a.By -and $a.By -ne $medium) { continue }
                    if ($a.Fix -and $a.Fix -notin $case.Offers) { continue }
                    if ($a.OnlyMeasured -and $Watched) { continue }
                    if ($a.When -and -not (& $a.When $case)) { continue }
                    $given[$a.Id] = $true
                    $how = [string](& $say $a.How)
                    if (-not $a.NoAgain) { $how = "$how $(if ($Watched) { $script:HomeNetWatchAgain } else { $script:HomeNetAgain })" }
                    $url = if ($a.Url -eq 'router' -and -not $page) { '' } else { [string]$a.Url }
                    @{ Id = $a.Id; Cost = [int]$a.Cost; Order = [int](& $say $a.Order); Title = [string](& $say $a.Title); Why = [string](& $say $a.Why); How = $how; Fix = [string]$a.Fix; Url = $url }
                })
            $case.Calm = $calm
            , @($rows | Sort-Object { $_.Order })
        })
    # In turns when there is more than one side.
    $turns = {
        param([int]$Cost)
        for ($i = 0; $i -lt $script:HomeNetAdvice.Count; $i++) {
            foreach ($l in $lists) {
                $same = @($l | Where-Object { $_.Cost -eq $Cost })
                if ($i -lt $same.Count) { $same[$i] }
            }
        }
    }
    $free = @(& $turns 0)
    # The only advice that the watch itself proves is not left behind «see the rest».
    if ($Watched -and [int]$Watched.HomePauses -ge $script:NetMinPauses) {
        $own = @($free | Where-Object { $_.Id -eq 'wifi-parones' })
        if ($own.Count -gt 0 -and @($free | Select-Object -First 2 | Where-Object { $_.Id -eq 'wifi-parones' }).Count -eq 0) {
            $rest = @($free | Where-Object { $_.Id -ne 'wifi-parones' })
            $free = @($rest | Select-Object -First 1) + $own + @($rest | Select-Object -Skip 1)
        }
    }
    $cable = @(& $turns 1)
    @($free | Select-Object -First 2) + @($cable | Select-Object -First 1) + @($free | Select-Object -Skip 2) + @($cable | Select-Object -Skip 1) + @(& $turns 2)
}

# --- Whether it helped ----------------------------------------------------------------------

# What is kept of a measurement: figures only.
function ConvertTo-JuicerNetRun {
    param([hashtable]$Rest, [AllowNull()][hashtable]$Down, [AllowNull()][hashtable]$Up, [hashtable]$Verdict, [hashtable]$Place, [string]$Setup, [datetime]$At, [string[]]$Changes = @())
    $load = {
        param($Phase)
        if (-not $Phase -or -not $Phase.Valid) { return $null }
        @{ Median = $Phase.Median; Added = $Phase.Added; AddedRouter = $Phase.AddedRouter; Jitter = $Phase.Internet.Jitter; Lost = $Phase.Internet.Lost; Sent = $Phase.Internet.Sent; Mbps = $Phase.Mbps; Own = [bool]$Phase.Own; Valid = $true }
    }
    $near = $Rest.Router
    $far = $Rest.Internet
    @{
        At = $At.ToString('s', [Globalization.CultureInfo]::InvariantCulture); Medium = $Place.Medium; Setup = $Setup
        Band = $(if ($Place.Wlan) { [string]$Place.Wlan.Band } else { '' }); Rssi = $(if ($Place.Wlan) { $Place.Wlan.Dbm } else { $null }); LinkSpeed = $(if ($Place.Link) { [int64]$Place.Link.LinkSpeed } else { 0 })
        Rest = @{
            Median = $far.Median; Jitter = $far.Jitter; Lost = $far.Lost; Sent = $far.Sent; Valid = [bool]($far.Received -ge $script:NetMinAnswers)
            RouterReceived = $(if ($near) { $near.Received } else { 0 }); RouterMedian = $(if ($near) { $near.Median } else { $null }); RouterJitter = $(if ($near) { $near.Jitter } else { $null })
        }
        Down = (& $load $Down); Up = (& $load $Up); VerdictId = $Verdict.Id; Second = $(if ($Verdict.Second) { $Verdict.Second.Id } else { '' }); Changes = @($Changes)
    }
}

# Whether a figure is better, worse or the same: it has to change by Least and by Share of the larger of the two, or it
# is only what a connection varies from one time to the next.
function Compare-JuicerFigure {
    param([double]$Before, [double]$Now, [double]$Least, [double]$Share)
    $change = $Now - $Before
    if ([Math]::Abs($change) -lt $Least -or [Math]::Abs($change) -lt $Share * [Math]::Max($Before, $Now)) { return 'Igual' }
    if ($change -lt 0) { 'Mejor' } else { 'Peor' }
}

# Two kept measurements, part by part, only the parts that both have: @{ Result; Text; Rows = @(@{ Id; Name; Before; Now; Result;
# Text }) }. Result: 'Mejor', 'Peor', 'Igual', 'Mixto' or 'Nada' (nothing to compare). In calm it looks at the ping (5 ms and a
# fifth), at how much the answers vary (3 ms and half) and at the lost ones (3 more or less). With the line busy, at the
# whole ping, which is what a game feels and what the text shows: it has to change by 10 ms and by a quarter of what the
# load added, and only if both filled the line alike (30 %). Our own choice, all of it.
function Compare-JuicerNetRuns {
    param([AllowNull()][hashtable]$Before, [AllowNull()][hashtable]$Now)
    $out = @{ Result = 'Nada'; Text = ''; Rows = @() }
    if (-not $Before -or -not $Now) { return $out }
    $rows = @()
    $a = $Before.Rest
    $b = $Now.Rest
    if ($a -is [hashtable] -and $b -is [hashtable] -and $a.Valid -and $b.Valid) {
        # What matters most, first: with one verdict, that is the one told.
        $marks = @(
            @{ Is = (Compare-JuicerFigure ([double]$a.Lost) ([double]$b.Lost) 3 0.5); Text = "de $([int]$a.Lost) a $([int]$b.Lost) respuestas perdidas" }
            if ($null -ne $a.Median -and $null -ne $b.Median) { @{ Is = (Compare-JuicerFigure ([double]$a.Median) ([double]$b.Median) 5 0.2); Text = "de $(Format-JuicerMs $a.Median) a $(Format-JuicerMs $b.Median) ms" } }
            @{ Is = (Compare-JuicerFigure ([double]$a.Jitter) ([double]$b.Jitter) 3 0.5); Text = "de variar $(Format-JuicerMs $a.Jitter) a $(Format-JuicerMs $b.Jitter) ms" }
        )
        $up = @($marks | Where-Object { $_.Is -eq 'Mejor' })
        $down = @($marks | Where-Object { $_.Is -eq 'Peor' })
        $result = if ($up.Count -gt 0 -and $down.Count -gt 0) { 'Mixto' } elseif ($up.Count -gt 0) { 'Mejor' } elseif ($down.Count -gt 0) { 'Peor' } else { 'Igual' }
        $show = { param($P) "$(Format-JuicerMs $P.Median) ms, varía $(Format-JuicerMs $P.Jitter) ms, $(if ([int]$P.Lost -eq 0) { 'sin pérdidas' } else { "$([int]$P.Lost) de $([int]$P.Sent) perdidos" })" }
        $text = switch ($result) {
            'Igual' { 'En calma, igual.' }
            'Mixto' { "En calma mejora en una cosa (ha pasado $($up[0].Text)) y empeora en otra ($($down[0].Text))." }
            default { "En calma ha pasado $((@($up) + @($down))[0].Text)." }
        }
        $rows += @{ Id = 'Rest'; Name = 'En calma'; Before = (& $show $a); Now = (& $show $b); Result = $result; Text = $text }
    }
    foreach ($part in @(@{ Id = 'Down'; Name = 'Con una descarga' }, @{ Id = 'Up'; Name = 'Con una subida' })) {
        $a = $Before[$part.Id]
        $b = $Now[$part.Id]
        if ($a -isnot [hashtable] -or $b -isnot [hashtable] -or -not $a.Valid -or -not $b.Valid) { continue }
        $row = @{ Id = $part.Id; Name = $part.Name; Before = "$(Format-JuicerMs $a.Median) ms"; Now = "$(Format-JuicerMs $b.Median) ms"; Result = 'Igual'; Text = "$($part.Name), igual." }
        $top = [Math]::Max([double]$a.Mbps, [double]$b.Mbps)
        if ($top -gt 0 -and [Math]::Abs([double]$a.Mbps - [double]$b.Mbps) -gt 0.3 * $top) {
            $row.Result = 'Nada'
            $row.Text = "$($part.Name), las dos medidas no ocuparon la línea igual: no se pueden comparar bien."
        } else {
            $change = [double]$b.Median - [double]$a.Median
            $least = [Math]::Max(10.0, 0.25 * [Math]::Max([double]$a.Added, [double]$b.Added))
            $row.Result = if ([Math]::Abs($change) -lt $least) { 'Igual' } elseif ($change -lt 0) { 'Mejor' } else { 'Peor' }
            if ($row.Result -ne 'Igual') { $row.Text = "$($part.Name) ha pasado de $(Format-JuicerMs $a.Median) a $(Format-JuicerMs $b.Median) ms." }
        }
        $rows += $row
    }
    $out.Rows = $rows
    $seen = @($rows | Where-Object { $_.Result -ne 'Nada' } | ForEach-Object { $_.Result })
    if ($seen.Count -gt 0) {
        $better = $seen -contains 'Mejor'
        $worse = $seen -contains 'Peor'
        $out.Result = if ($seen -contains 'Mixto' -or ($better -and $worse)) { 'Mixto' } elseif ($better) { 'Mejor' } elseif ($worse) { 'Peor' } else { 'Igual' }
    }
    $out.Text = switch ($out.Result) {
        'Mejor' { 'Va mejor.' }
        'Peor' { 'Va peor.' }
        'Mixto' { 'Unas cosas van mejor y otras peor.' }
        'Igual' { 'Igual: la diferencia es menor de lo que varía de una vez a otra.' }
        default { 'Aún no hay con qué comparar.' }
    }
    $changed = @($rows | Where-Object { $_.Result -ne 'Igual' } | ForEach-Object { $_.Text })
    if ($changed.Count -gt 0) { $out.Text = "$($out.Text) $($changed -join ' ')" }
    $out
}

# «Antes (12 de marzo, por wifi, a un repetidor)»
function Format-JuicerRunLabel {
    param([hashtable]$Run)
    $at = ConvertTo-JuicerSortDate $Run.At
    $day = (Format-JuicerLongDate $at) -replace ' de \d{4}$', ''
    $way = Format-JuicerWay ([string]$Run.Medium) ([string]$Run.Setup)
    "$day a las $($at.ToString('HH\:mm', [Globalization.CultureInfo]::InvariantCulture))$(if ($way) { ", $way" })"
}

# «por wifi a un repetidor», «por cable», or ''.
function Format-JuicerWay {
    param([string]$Medium, [string]$Setup)
    $by = if ($Medium -eq 'Wifi') { 'por wifi' } elseif ($Medium) { 'por cable' } else { '' }
    $to = if ($script:NetSetups.ContainsKey($Setup)) { $script:NetSetups[$Setup].To } else { '' }
    "$by $to".Trim()
}

# The one just taken against the kept ones (Runs, the oldest first): $null without any, or
#   Previous, First   @{ Label; Result; Text; Rows } against the last one and against the first one ($null when they are the same)
#   Confirmed         the change was already there the time before: it is no chance
#   Text              what to show: the change, and whether to measure again
#   Undo              @{ Id; Title; Text } of a network tweak that was tried and did not help in two measurements, or $null
function Get-JuicerNetComparison {
    param([AllowNull()][object[]]$Runs, [hashtable]$Now)
    $list = @($Runs | Where-Object { $_ -is [hashtable] })
    if ($list.Count -eq 0) { return $null }
    $with = { param($Run) $c = Compare-JuicerNetRuns $Run $Now; $c.Label = Format-JuicerRunLabel $Run; $c }
    $last = $list[$list.Count - 1]
    $r = @{ Previous = (& $with $last); First = $null; Confirmed = $false; Text = ''; Undo = $null }
    if ($list.Count -gt 1) { $r.First = & $with $list[0] }
    $r.Text = $r.Previous.Text
    if ($r.Previous.Result -in 'Mejor', 'Peor') { $r.Text += ' Mide otra vez para confirmarlo.' }
    if ($list.Count -gt 1) {
        # The same as the last time, and that one already was better or worse than the one before.
        $before = $list[$list.Count - 2]
        $then = Compare-JuicerNetRuns $before $last
        $since = Compare-JuicerNetRuns $before $Now
        if ($r.Previous.Result -eq 'Igual' -and $since.Result -in 'Mejor', 'Peor' -and $then.Result -eq $since.Result) {
            $r.Confirmed = $true
            $r.Text = "Confirmado en dos medidas. $($since.Text)"
        }
        # A tweak put between that one and these two. The wifi's saving has to be of use to stay; the cable first, only not to do harm.
        foreach ($id in 'red.wifiahorro', 'red.cableprimero') {
            if (@($Now.Changes) -notcontains $id -or @($last.Changes) -notcontains $id -or @($before.Changes) -contains $id) { continue }
            $bad = if ($id -eq 'red.wifiahorro') { 'Igual', 'Peor' } else { @('Peor') }
            if ($then.Result -notin $bad -or $since.Result -notin $bad) { continue }
            # The saving is of the wifi: measured first by cable, or joined to something else, what changed was not only that.
            if ($id -eq 'red.wifiahorro' -and @($before, $last, $Now | ForEach-Object { "$($_.Medium) $($_.Setup)" } | Select-Object -Unique).Count -gt 1) { continue }
            $title = [string](Find-JuicerTweak $id).Title
            $r.Undo = @{ Id = $id; Title = $title; Text = "Este ajuste no ha servido aquí: $title. Puedes deshacerlo." }
            break
        }
    }
    $r
}

# Adds a measurement to the ones of its network: the first is always kept, and the last NetKeptRuns.
function Save-JuicerNetRun {
    param([Parameter(Mandatory)][hashtable]$Run, [Parameter(Mandatory)][string]$Mac)
    Update-JuicerHomeNet -With @{ Run = $Run; Mac = $Mac; Keep = $script:NetKeptRuns } -Change {
        param($Data, $With)
        $e = Get-JuicerNetSlot $Data $With.Mac
        if ($e.First -isnot [hashtable]) { $e.First = $With.Run; $e.Last = @(); return }
        $e.Last = @(@($e.Last | Where-Object { $_ -is [hashtable] }) + $With.Run | Select-Object -Last $With.Keep)
    }
}

# Whether the person's own download got near what Win Juicer's test got the last time, connected in the same way: if not,
# the line may not have been full, and a good result is worth less. '' when it did, or there is nothing to compare with.
function Get-JuicerOwnLoadNote {
    param([hashtable]$Phase, [AllowNull()][object[]]$Runs, [string]$Medium, [string]$Setup)
    $test = @($Runs | Where-Object { $_ -is [hashtable] -and [string]$_.Medium -eq $Medium -and [string]$_.Setup -eq $Setup } | ForEach-Object { $_[$Phase.Kind] } | Where-Object { $_ -is [hashtable] -and $_.Valid -and -not $_.Own }) | Select-Object -Last 1
    if (-not $test -or [double]$Phase.Mbps -ge [double]$test.Mbps / 2) { return '' }
    "Tu $(if ($Phase.Kind -eq 'Up') { 'subida' } else { 'descarga' }) sólo ha llegado a $(Format-JuicerMbps $Phase.Mbps), y la última prueba dio $(Format-JuicerMbps $test.Mbps): puede que no haya llenado la línea."
}

# --- «Medir» --------------------------------------------------------------------------------

# A known game that is open now, or ''.
function Get-JuicerOpenGame {
    foreach ($exe in @(Get-JuicerKnownGameExes)) { if ($exe -and (Test-JuicerGameRunning $exe)) { return [string]$exe } }
    ''
}

# Measures in calm and, with Load, with a download and an upload of Win Juicer's own; with OwnLoad, with the person's
# (OnStatus tells them when to start it). On a line that is paid by its use (Get-JuicerPaidLine: metered for Windows, or
# through a phone), Load does nothing without AllowMetered.
# Setup: how this PC is connected when it cannot be kept; without it, what was answered. CityMs: the nearest city of the
# test of cities, if it has been done. ShouldStop is asked between steps and gives $true to leave it. OnWrite, if
# given, is called with $true before writing conexion.json and with $false after.
#   Rest, Down, Up   Measure-JuicerCalm and Measure-JuicerLoad ($null when not measured)
#   Verdict, Advice  Get-JuicerNetVerdict and Get-JuicerNetAdvice; Verdict is $null when it was left half way (Cancelled)
#   Lines            what to show under the verdict; Figures, the text of «Copiar las cifras»
#   LoadNote         why the line could not be filled, or ''; OfferOwn, whether to offer «Ocupar yo la línea»
#   Findings         what else came out: a VPN, a router that does not answer or answers late, a cable that damages data
#   Compare          Get-JuicerNetComparison; Saved, and SavedWhy when it was not
#   Hint, Question   as in Get-JuicerHomeNetState, with the router's answers of now; $null when it was answered already
#   RouterUrl        for «Abrir la página de tu router», or ''
function Invoke-JuicerHomeNet {
    param(
        [switch]$Load, [switch]$OwnLoad, [switch]$AllowMetered, [ValidateSet('', 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe')][string]$Setup = '', $CityMs,
        [scriptblock]$OnStatus, [scriptblock]$ShouldStop, [scriptblock]$OnWrite, [datetime]$Now = (Get-Date)
    )
    if (Get-JuicerOpenGame) { throw 'Tienes un juego abierto: ciérralo y mide después.' }
    $tell = { param($Text) if ($OnStatus) { [void](& $OnStatus $Text) } }
    $stop = { [bool]($ShouldStop -and (& $ShouldStop)) }
    & $tell 'Mirando cómo estás conectado…'
    $p = Get-JuicerNetPlace
    if ($Setup) { $p.Setup = $Setup } else { $Setup = $p.Setup }
    $r = @{
        Rest = $null; Down = $null; Up = $null; Verdict = $null; Findings = @(); Advice = @(); Compare = $null; Saved = $false; SavedWhy = ''; Cancelled = $false
        Lines = @(); Figures = ''; LoadNote = ''; OfferOwn = $false; Hint = $null; Question = $null; RouterUrl = (Get-JuicerRouterUrl $p.Route); Setup = $Setup
    }
    $routerIp = Get-JuicerRouterAddress $p.Route
    $guid = [string]$(if ($p.Route) { $p.Route.Guid })
    & $tell 'Midiendo en calma, unos 10 segundos: no uses internet mientras tanto…'
    $r.Rest = Measure-JuicerCalm $routerIp $guid
    if (& $stop) { $r.Cancelled = $true; return $r }

    $calm = Get-JuicerCalmVerdict $r.Rest.Router $r.Rest.Internet $r.Rest.Pairs
    $busy = [bool]($r.Rest.Use -and $r.Rest.Use.Busy)
    $paid = Get-JuicerPaidLine $p.Metered $Setup $p.Link $p.Route
    if (($Load -or $OwnLoad) -and -not $p.Vpn -and -not $busy -and $calm.Id -notin 'Nadie', 'SinInternet') {
        if ($OwnLoad) {
            $phase = Measure-JuicerOwnLoad $r.Rest $routerIp $guid $OnStatus $ShouldStop
            $r[$phase.Kind] = $phase
        } elseif ($paid -and -not $AllowMetered) {
            $r.LoadNote = if ($paid -eq 'Movil') { 'Sales a internet por un móvil: no se ha ocupado la línea, para no gastar sus datos.' } else { 'Tu conexión está marcada como de uso medido: no se ha ocupado la línea, para no gastar tus datos.' }
            $r.OfferOwn = $true
        } else {
            & $tell 'Ocupando la línea con una descarga, y midiendo a la vez…'
            $r.Down = Measure-JuicerLoad 'Down' $r.Rest $routerIp $ShouldStop
            if (-not $r.Down.Cancelled) {
                # For the queue of the download to empty.
                Start-Sleep -Milliseconds 3000
                & $tell 'Ahora con una subida…'
                $r.Up = Measure-JuicerLoad 'Up' $r.Rest $routerIp $ShouldStop
            }
        }
        $done = @($r.Down, $r.Up | Where-Object { $_ })
        if (@($done | Where-Object { $_.Cancelled }).Count -gt 0 -or (& $stop)) { $r.Cancelled = $true; return $r }
        $failed = @($done | Where-Object { -not $_.Valid })
        if ($failed.Count -gt 0) {
            $r.OfferOwn = $true
            if ($OwnLoad) {
                $r.LoadNote = "No ha valido: $($failed[0].Error). Lo medido en calma sí vale."
            } elseif (@($failed | Where-Object { $_.Error -eq 'muestra corta' }).Count -eq $failed.Count) {
                $r.LoadNote = 'Tu línea ha acabado los datos de la prueba antes de tiempo, y la muestra se queda corta.'
            } else {
                $what = if ($failed.Count -eq $done.Count) { 'No se ha podido ocupar la línea' } elseif ($failed[0].Kind -eq 'Up') { 'No se ha podido medir con una subida' } else { 'No se ha podido medir con una descarga' }
                # Nothing came at all: it may be this PC that is slow to begin, so nobody is blamed before a second time.
                $r.LoadNote = if ($failed[0].Error -eq 'sin respuesta') {
                    "${what}: el servidor de la prueba no ha respondido a tiempo. Lo demás sí vale. Vuelve a medir; si se repite, puede que tu operador o un antivirus lo bloquee. En España pasa en horas de partido."
                } else {
                    "${what}: el servidor de la prueba no responde. Lo demás sí vale. A veces un operador bloquea estas direcciones; en España pasa en horas de partido."
                }
            }
        }
    }

    $runs = @(Get-JuicerNetRuns $p.Entry)
    $own = @($r.Down, $r.Up | Where-Object { $_ -and $_.Own -and $_.Valid }) | Select-Object -First 1
    if ($own) { $r.LoadNote = Get-JuicerOwnLoadNote $own $runs $p.Medium $Setup }
    $give = @{ Rest = $r.Rest; Down = $r.Down; Up = $r.Up; Setup = $Setup; Link = $p.Link; Route = $p.Route; CityMs = $CityMs }
    $r.Verdict = Get-JuicerNetVerdict @give
    $last = if ($runs.Count -gt 0) { $runs[$runs.Count - 1] } else { $null }
    if ($last -and [string]$last.VerdictId -eq $r.Verdict.Id -and [string]$last.Medium -eq $p.Medium -and [string]$last.Setup -eq $Setup) { $r.Verdict = Get-JuicerNetVerdict @give -Confirmed $true }

    $changes = @($script:NetTrialIds | Where-Object { Test-JuicerNetApplied $_ })
    $run = ConvertTo-JuicerNetRun $r.Rest $r.Down $r.Up $r.Verdict $p $Setup $Now $changes
    $offers = @()
    try {
        $offers = @(Get-JuicerNetTweakOffers -State @{ Link = $p.Link; Links = $p.Links; Route = $p.Route; Setup = $Setup; Vpn = $p.Vpn; Good = (Test-JuicerGoodAtHome $run) })
    } catch {
        Write-JuicerLog "Mi red: sin los ajustes que se podrían probar: $_"
    }
    $windows = if ($busy) { & (Get-JuicerBackend).Downloading } else { $null }
    $r.Advice = @(Get-JuicerNetAdvice -Verdict $r.Verdict -Setup $Setup -Link $p.Link -Wlan $p.Wlan -Down $r.Down -Up $r.Up -Offers $offers -Route $p.Route -Windows $windows)
    $r.Lines = @(Get-JuicerNetLines $r.Rest $r.Down $r.Up)
    $r.Figures = Format-JuicerNetFigures $r.Rest $r.Down $r.Up $r.Verdict (Format-JuicerLinkLine $p.Link $p.Wlan) (Format-JuicerSetupLine $p.Medium $Setup) $Now
    $f = @(Get-JuicerRouterNotes $r.Rest.Router $r.Rest.Internet $calm $p.Vpn)
    if ($p.Medium -eq 'Cable') { $f += @(Get-JuicerCableErrorFindings $r.Rest.Before $r.Rest.After) }
    $r.Findings = @($f | Where-Object { $_ })
    if (-not $p.Asked) {
        $r.Hint = Get-JuicerHopHints $p.Link $r.Rest.Router $p.Metered $p.Vpn
        $r.Question = Get-JuicerHomeNetQuestion $p.Link $p.Route '' $r.Hint
    }

    # Only what can be compared another day.
    if ($r.Verdict.Id -in 'nadie', 'sin-internet', 'vpn', 'pc-ocupado') { return $r }
    $r.Compare = Get-JuicerNetComparison $runs $run
    if (-not (Get-JuicerNetworkKey 'x' $p.Mac)) {
        $r.SavedWhy = 'Windows no dice cuál es tu router, así que esta medida no se guarda y no se podrá comparar.'
        return $r
    }
    try {
        if ($OnWrite) { [void](& $OnWrite $true) }
        Save-JuicerNetRun $run $p.Mac
        $r.Saved = $true
    } catch {
        Write-JuicerLog "Mi red: la medida no se ha guardado: $_"
        $r.SavedWhy = 'No se ha podido guardar esta medida: otro programa tiene abierto conexion.json. Lo medido vale igual.'
    } finally {
        if ($OnWrite) { [void](& $OnWrite $false) }
    }
    $r
}

# --- The ping to other cities ---------------------------------------------------------------
#
# Amazon publishes an address for each of its regions, open to anybody:
# https://docs.aws.amazon.com/general/latest/gr/ddb.html
$script:NetCities = @(
    @{ Region = 'eu-south-2'; City = 'España (Aragón)' }
    @{ Region = 'eu-west-3'; City = 'París' }
    @{ Region = 'eu-central-1'; City = 'Fráncfort' }
    @{ Region = 'eu-west-2'; City = 'Londres' }
    @{ Region = 'eu-north-1'; City = 'Estocolmo' }
    @{ Region = 'us-east-1'; City = 'Virginia' }
    @{ Region = 'us-west-2'; City = 'Oregón' }
    @{ Region = 'mx-central-1'; City = 'México' }
    @{ Region = 'sa-east-1'; City = 'São Paulo' }
    @{ Region = 'ap-northeast-1'; City = 'Tokio' }
    @{ Region = 'ap-southeast-1'; City = 'Singapur' }
    @{ Region = 'ap-southeast-2'; City = 'Sídney' }
)

function Get-JuicerCityNotice { "Contacta con $($script:NetCities.Count) centros de datos de Amazon, sólo para ver cuánto tardan en contestar. Dura unos 10 segundos, casi no gasta datos y no envía ninguno tuyo." }

# How long each city takes, five times, by the median: @{ Rows = @(@{ Id; City; Ms; Text }); Nearest; Warning; Note; Game; Cancelled }.
# Rows go from the nearest to the farthest, the ones that could not be measured last (Ms $null). Nearest: its ms, or $null,
# for the CityMs of Invoke-JuicerHomeNet. Warning: what makes the figures worthless, or ''. Game: about choosing a server in
# a game found on this PC, or ''. Nobody is told anything: it only opens a connection and closes it.
function Invoke-JuicerCityTest {
    param([scriptblock]$OnStatus, [scriptblock]$ShouldStop)
    $b = Get-JuicerBackend
    $r = @{ Rows = @(); Nearest = $null; Warning = ''; Note = 'Son centros de datos de Amazon, no los servidores de tu juego: sirve para comparar regiones y elegir la más cercana.'; Game = ''; Cancelled = $false }
    $times = @{}
    foreach ($c in $script:NetCities) { $times[$c.Region] = New-Object System.Collections.ArrayList }
    $rounds = 5
    for ($n = 1; $n -le $rounds; $n++) {
        if ($OnStatus) { [void](& $OnStatus "Preguntando a $($script:NetCities.Count) ciudades, vuelta $n de ${rounds}…") }
        foreach ($c in $script:NetCities) {
            if ($ShouldStop -and (& $ShouldStop)) { $r.Cancelled = $true; return $r }
            $t = $times[$c.Region]
            # One that failed its first two is left alone: each failure takes a second and a half.
            if ($t.Count -ge 2 -and $null -eq $t[0] -and $null -eq $t[1]) { continue }
            [void]$t.Add((& $b.TcpConnectTime "dynamodb.$($c.Region).amazonaws.com" 443 1500))
        }
    }
    $rows = @(foreach ($c in $script:NetCities) {
            $ok = @($times[$c.Region] | Where-Object { $null -ne $_ })
            $ms = if ($ok.Count -ge 3) { [Math]::Round((Get-JuicerExactMedian $ok), 1) } else { $null }
            @{ Id = $c.Region; City = $c.City; Ms = $ms; Text = "$($c.City) · $(if ($null -eq $ms) { 'sin medir' } else { "$(Format-JuicerMs $ms) ms" })" }
        })
    $good = @($rows | Where-Object { $null -ne $_.Ms } | Sort-Object { [double]$_.Ms })
    $r.Rows = $good + @($rows | Where-Object { $null -eq $_.Ms })
    if ($good.Count -gt 0) { $r.Nearest = [double]$good[0].Ms }

    $route = $null
    try { $route = & $b.DnsRoute } catch { Write-Verbose "Sin la ruta de salida: $_" }
    if ($good.Count -eq 0) {
        $r.Warning = 'No ha contestado ninguna. O no hay conexión, o algo bloquea la prueba.'
    } elseif ($good.Count -ge 6 -and ($good[$good.Count - 1].Ms -lt 15 -or $good[$good.Count - 1].Ms - $good[0].Ms -le 3)) {
        # Nobody is that near to all of them at once.
        $r.Nearest = $null
        $r.Warning = 'Algo en tu PC contesta por ellas (una VPN o un antivirus): no se puede medir.'
    } elseif ($route -and $route.Virtual) {
        $r.Warning = "Tu conexión sale por «$($route.Name)», una VPN o un adaptador virtual: lo que ves es la distancia desde su servidor, no desde tu casa."
    }
    # From its own page, read on 28-12-2026: https://www.marvelrivals.com
    if (@(Get-JuicerKnownGameExes) -contains 'marvel-win64-shipping.exe') {
        $r.Game = 'Marvel Rivals deja elegir servidor. Según su web los tiene en Oregón, Dallas y Virginia; Fráncfort y Varsovia; Dammam; São Paulo; y Tokio, Singapur y Sídney. Empieza por el de la ciudad con menos ping y quédate con el que mejor te vaya en el propio juego.'
    }
    $r
}

# --- «Vigilar mientras juego» ---------------------------------------------------------------

# Starts watching the router and internet, twice a second, until Stop-JuicerNetWatch, Minutes or the end of this program:
# it goes on by itself, whoever started it. Gives what Get-JuicerNetWatch does; Why tells what kept it from starting.
function Start-JuicerNetWatch {
    param([ValidateRange(1, 180)][int]$Minutes = $script:NetWatchMaxMinutes)
    $b = Get-JuicerBackend
    $route = $null
    try { $route = & $b.DnsRoute } catch { Write-JuicerLog "Vigilar la red: sin la ruta de salida: $_" }
    if (-not $route) {
        $w = Get-JuicerNetWatch -Quick
        $w.Why = 'Ahora mismo Windows no tiene por dónde salir a internet.'
        return $w
    }
    [void](& $b.WatchStart @(@((Get-JuicerRouterAddress $route), $script:ConnectionTarget) | Where-Object { $_ }) 500 ($Minutes * 60000) ([string]$route.Guid))
    Get-JuicerNetWatch -Quick
}

# How the watch is going, or how it went: @{ Running; Started; Seconds; Minutes; Moments; Summary; Seen; Why }. Seen: all that
# Get-JuicerWatchMoments gives ($null when it was never started). Quick: without looking at what it saw, for a clock on screen.
# Place: Get-JuicerNetPlace, for what is known of the line to tell whether this PC was filling it.
function Get-JuicerNetWatch {
    param([switch]$Quick, [AllowNull()][hashtable]$Place)
    $w = @{ Running = $false; Started = $null; Seconds = 0; Minutes = 0; Moments = @(); Summary = ''; Seen = $null; Why = '' }
    $raw = & (Get-JuicerBackend).WatchRead
    if (-not $raw) { return $w }
    $w.Running = [bool]$raw.Running
    $w.Started = $raw.Started
    $w.Seconds = [int][Math]::Floor([double]$raw.ElapsedMs / 1000)
    $w.Minutes = [int][Math]::Floor([double]$raw.ElapsedMs / 60000)
    if ($Quick) { return $w }
    $limits = $null
    if ($Place -and (Test-JuicerWatchHere $raw $Place)) {
        # By this medium, if it was ever measured: the wifi is full long before the cable is.
        $runs = @(Get-JuicerNetRuns $Place.Entry)
        $mine = @($runs | Where-Object { [string]$_.Medium -eq $Place.Medium })
        $limits = Get-JuicerBusyLimits $(if ($mine.Count -gt 0) { $mine } else { $runs })
    }
    $w.Seen = Get-JuicerWatchMoments $raw -Limits $limits
    if ($w.Seen) {
        $w.Moments = @($w.Seen.Moments)
        $w.Summary = [string]$w.Seen.Summary
    }
    $w
}

# Whether a watch (WatchRead) is of the network this PC is on now. From the cable to the wifi half way, or to another
# network: its pauses are not the ones of the network in use.
function Test-JuicerWatchHere {
    param([hashtable]$Raw, [hashtable]$Place)
    if (-not $Place.Route) { return $false }
    if ($Raw.Guid -and [string]$Place.Route.Guid -ne [string]$Raw.Guid) { return $false }
    $router = Get-JuicerRouterAddress $Place.Route
    -not $router -or @($Raw.Addresses) -contains $router
}

# What a watch says, as the id of a verdict (NetVerdictSides), or '' when there were not enough pauses of any kind to
# advise anything: the kind there were most of. As many at home as outside is not knowing which.
function Get-JuicerWatchVerdictId {
    param([AllowNull()][hashtable]$Seen)
    if (-not $Seen) { return '' }
    $n = @{ Home = [int]$Seen.HomePauses; Out = [int]$Seen.OutPauses; Unknown = [int]$Seen.UnknownPauses; Pc = [int]$Seen.PcPauses }
    $most = [int]($n.Values | Measure-Object -Maximum).Maximum
    if ($most -lt $script:NetMinPauses) { return '' }
    if ($n.Home -eq $most -and $n.Out -eq $most) { return 'reposo-no-se-sabe' }
    if ($n.Home -eq $most) { return 'reposo-casa' }
    if ($n.Out -eq $most) { return 'reposo-fuera' }
    if ($n.Unknown -eq $most) { return 'reposo-no-se-sabe' }
    'pc-ocupado'
}

# What to do about what a watch saw, as in Get-JuicerNetAdvice. Place: Get-JuicerNetPlace. To be asked for once the watch is
# kept: the tweak against the pauses is only offered with one that saw them.
function Get-JuicerWatchAdvice {
    param([AllowNull()][hashtable]$Seen, [hashtable]$Place)
    $id = Get-JuicerWatchVerdictId $Seen
    if (-not $id) { return }
    $offers = @()
    try {
        $offers = @(Get-JuicerNetTweakOffers -State @{ Link = $Place.Link; Links = $Place.Links; Route = $Place.Route; Setup = $Place.Setup; Vpn = $Place.Vpn; Good = $false })
    } catch {
        Write-JuicerLog "Vigilar la red: sin los ajustes que se podrían probar: $_"
    }
    Get-JuicerNetAdvice -Verdict @{ Id = $id; UpOnly = $false; Second = $null } -Setup $Place.Setup -Link $Place.Link -Wlan $Place.Wlan -Offers $offers -Route $Place.Route -Watched $Seen
}

# Ends the watch and keeps its figures with the ones of this network, once for each watch: it can be called again, and
# also when the watch ended by itself. Setup: as in Invoke-JuicerHomeNet, when the answer could not be kept. OnWrite, as
# there too. Adds to Get-JuicerNetWatch
#   Saved, Text   the text is for «Copiar»
#   Compare       Get-JuicerWatchVerdict
#   Advice        what to do, the first thing first, as in Invoke-JuicerHomeNet; empty with fewer than two pauses of a kind
#   Setup         what this PC is connected to, '' when it is not known (and then the advice cannot be the one of this house)
function Stop-JuicerNetWatch {
    param([scriptblock]$OnWrite, [ValidateSet('', 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe')][string]$Setup = '')
    $b = Get-JuicerBackend
    [void](& $b.WatchStop)
    $raw = & $b.WatchRead
    $p = if ($raw) { Get-JuicerNetPlace } else { $null }
    if ($p -and $Setup) { $p.Setup = $Setup }
    $w = Get-JuicerNetWatch -Place $p
    $w.Saved = $false
    $w.Compare = $null
    $w.Advice = @()
    $w.Setup = if ($p) { [string]$p.Setup } else { '' }
    $w.Text = Format-JuicerWatchText $w
    if (-not $w.Seen -or -not $w.Seen.Answered -or $w.Minutes -lt 1 -or $p.Vpn) { return $w }
    if (-not (Test-JuicerWatchHere $raw $p)) {
        Write-JuicerLog 'Vigilar la red: no se guarda, porque al pararla el PC salía por otra red'
        return $w
    }
    if (-not (Get-JuicerNetworkKey 'x' $p.Mac)) {
        $w.Advice = @(Get-JuicerWatchAdvice $w.Seen $p)
        return $w
    }
    $record = ConvertTo-JuicerWatchRecord -Seen $w.Seen -At ([datetime]$w.Started) -Wireless ($p.Medium -eq 'Wifi') -Tweak (Test-JuicerNetApplied 'red.wifiescaneo') -Setup $p.Setup
    $with = @{ Record = $record; Mac = $p.Mac; Keep = $script:NetKeptWatches; Entry = $null }
    try {
        if ($OnWrite) { [void](& $OnWrite $true) }
        Update-JuicerHomeNet -With $with -Change {
            param($Data, $With)
            $e = Get-JuicerNetSlot $Data $With.Mac
            $at = ConvertTo-JuicerSortDate $With.Record.At
            $kept = @($e.Watches | Where-Object { $_ -is [hashtable] -and (ConvertTo-JuicerSortDate $_.At) -ne $at })
            $e.Watches = @($kept + $With.Record | Select-Object -Last $With.Keep)
            $With.Entry = $e
        }
        $w.Saved = $true
    } catch {
        Write-JuicerLog "Vigilar la red: no se ha guardado: $_"
    } finally {
        if ($OnWrite) { [void](& $OnWrite $false) }
    }
    $w.Compare = Get-JuicerWatchVerdict $with.Entry
    $w.Advice = @(Get-JuicerWatchAdvice $w.Seen $p)
    $w
}

# What the watches kept of a network say together: @{ Text; Undo; … } or $null. First with and without «Menos parones del
# wifi» (Compare-JuicerWatches), which is the one that ends in something to undo; without that, one day and another
# (Compare-JuicerWatchDays). Undo: the tweak to take away when it is on and did not help, or ''.
function Get-JuicerWatchVerdict {
    param([AllowNull()]$Entry, [datetime]$Now = (Get-Date))
    if ($Entry -isnot [hashtable]) { return $null }
    $watches = @($Entry.Watches | Where-Object { $_ -is [hashtable] })
    $c = Compare-JuicerWatches $watches
    if ($c) {
        # $null is not knowing: nobody is told to take it away for that.
        $c.Undo = if ($c.Helps -eq $false -and (Test-JuicerNetApplied 'red.wifiescaneo')) { 'red.wifiescaneo' } else { '' }
        return $c
    }
    $c = Compare-JuicerWatchDays $watches $Now
    if ($c) { $c.Undo = '' }
    $c
}

# The last watch against the one before it: @{ Result; Text } or $null. Result: 'Mejor', 'Peor' or 'Igual'. It is what tells
# whether moving the repeater was of use. The pauses at home are compared, unless what there was came from outside or
# could not be told apart. Two watches by wifi with and without the tweak are not of this function.
function Compare-JuicerWatchDays {
    param([AllowNull()][object[]]$Watches, [datetime]$Now = (Get-Date))
    $good = @(Get-JuicerLongWatches $Watches)
    if ($good.Count -lt 2) { return $null }
    $today = $Now.Date
    $after = $good[0]
    $before = @($good | Select-Object -Skip 1 | Where-Object { $_.Wireless -eq $false -or $after.Wireless -eq $false -or [bool]$_.Tweak -eq [bool]$after.Tweak }) | Select-Object -First 1
    if (-not $before) { return $null }

    $count = { param($Of) foreach ($x in $before, $after) { $sum = 0; foreach ($k in $Of) { $sum += [int]$x[$k] }; $sum } }
    $kinds = @('HomePauses')
    $what = 'de casa'
    # The ones kept by an older version only have those of home.
    if ($before.ContainsKey('OutPauses') -and $after.ContainsKey('OutPauses')) {
        if ([int]$before.UnknownPauses + [int]$after.UnknownPauses -gt 0) {
            $kinds = 'HomePauses', 'OutPauses', 'UnknownPauses'
            $what = ''
        } elseif (@(& $count 'HomePauses' | Where-Object { $_ -ge $script:NetMinPauses }).Count -eq 0 -and @(& $count 'OutPauses' | Where-Object { $_ -ge $script:NetMinPauses }).Count -gt 0) {
            $kinds = @('OutPauses')
            $what = 'de tu router hacia fuera'
        }
    }
    $n = @(& $count $kinds)
    $change = Compare-JuicerPauseRate $n[0] ([int]$before.Minutes) $n[1] ([int]$after.Minutes)
    $r = @{ Result = $(if ($change -lt 0) { 'Mejor' } elseif ($change -gt 0) { 'Peor' } else { 'Igual' }); Text = '' }

    # How it was connected, only when it was not the same.
    $medium = { param($W) if ($W.Medium) { [string]$W.Medium } elseif ($W.Wireless -eq $false) { 'Cable' } else { 'Wifi' } }
    $moved = (& $medium $before) -ne (& $medium $after) -or ($before.Setup -and $after.Setup -and [string]$before.Setup -ne [string]$after.Setup)
    $when = {
        param($W)
        $at = ConvertTo-JuicerSortDate $W.At
        $day = (Format-JuicerLongDate $at) -replace ' de \d{4}$', ''
        $day = if ($at.Date -eq $today) { 'hoy' } else { "el $day" }
        "$day a las $($at.ToString('HH\:mm', [Globalization.CultureInfo]::InvariantCulture))$(if ($moved) { " ($(Format-JuicerWay (& $medium $W) ([string]$W.Setup)))" })"
    }
    $first = & $when $before
    $says = switch ($r.Result) {
        'Mejor' { 'Va mejor. Es poca muestra: confírmalo con otra partida.' }
        'Peor' { if ($what -eq 'de tu router hacia fuera') { 'Va peor. Apunta las horas a las que pasa: es lo que le sirve a tu operador.' } else { 'Va peor: si has cambiado algo en casa, vuelve a como estaba y vigila otra vez.' } }
        default { if ([Math]::Max($n[0], $n[1]) -lt $script:NetMinPauses) { 'Las dos veces, casi ninguno.' } else { 'No hay diferencia clara con tan pocas partidas.' } }
    }
    # Fewer at home and clearly more from the router on: «va mejor» alone would hide it.
    if ($what -eq 'de casa' -and $r.Result -eq 'Mejor' -and $before.ContainsKey('OutPauses') -and $after.ContainsKey('OutPauses')) {
        $out = @(& $count 'OutPauses')
        if ((Compare-JuicerPauseRate $out[0] ([int]$before.Minutes) $out[1] ([int]$after.Minutes)) -gt 0) {
            $says = "En casa va mejor, pero de tu router hacia fuera va peor: $($out[0]) antes y $($out[1]) ahora."
        }
    }
    $what = if ($what) { " $what" } else { '' }
    $r.Text = "$($first.Substring(0, 1).ToUpperInvariant())$($first.Substring(1)), $(Format-JuicerCount $n[0] "parón$what" "parones$what") en $([int]$before.Minutes) minutos; $(& $when $after), $($n[1]) en $([int]$after.Minutes). $says"
    $r
}

function Format-JuicerWatchText {
    param([hashtable]$Watch)
    if (-not $Watch.Seen) { return '' }
    $start = [datetime]$Watch.Started
    $out = @("Mi conexión, $(Format-JuicerLongDate $start), desde las $($start.ToString('HH\:mm', [Globalization.CultureInfo]::InvariantCulture))", $Watch.Summary)
    foreach ($m in @($Watch.Moments)) { $out += "$($m.Text)$(if ($null -ne $m.WorstMs) { " (hasta $(Format-JuicerMs $m.WorstMs) ms)" })" }
    $out -join "`r`n"
}
