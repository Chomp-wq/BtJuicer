# Protección contra contenido adulto. A filter that, once its owner turns it
# on, Win Juicer does not turn off: a choice made once, on purpose and after
# two confirmations, to stay away from that content (an addiction, or a
# child's PC). There is no button and no function that undoes it or lowers its
# level, «Deshacer todo» leaves it alone, the DNS chooser is locked while it is
# on, and a task puts back whatever gets changed. It hides nothing: Win Juicer
# says it is on, at which level and since when. Whoever administers the PC can
# still take it apart by hand; no program can stop that, and Win Juicer does
# not try (no hiding, no fighting other software).
#
# Two levels, and it only goes up:
#   Equilibrada  CleanBrowsing's Adult Filter, and the usual ways around it
#                closed. Reddit, VPNs and private windows keep working.
#   Estricta     CleanBrowsing's Family Filter, which also blocks proxies,
#                VPNs and mixed sites such as Reddit; YouTube strict; no
#                private or guest windows and no browser proxy; and the DNS
#                can only go to the filter. The one for an addiction.
#
# Nothing filters on the PC itself: only the first visit to each site may take a
# little longer, if the filter's server is further away than the operator's:
#   DNS        The filter on every physical adapter, IPv4 and IPv6: adult
#              domains go nowhere, for every browser, app and game. If
#              CleanBrowsing does not answer, Cloudflare for Families until it
#              does: never an unfiltered one. If neither answers (a network that
#              only lets its own DNS out), no site opens.
#   Firewall   Windows' own, so that changing the DNS is no way around it: DNS
#              to the public resolvers (at the strict level, to anything but
#              the filter), DNS over TLS and QUIC, and DNS over HTTPS to the
#              public resolvers, blocked. Six rules: free.
#   Browsers   Chrome, Edge, Brave and Firefox: their own DNS over HTTPS off
#              by policy, SafeSearch and YouTube's Restricted Mode forced, and
#              at the strict level no private or guest windows, no proxy, and
#              no Tor or VPN of their own; and the sites the owner blocks for
#              good, whole. Windows' search: SafeSearch strict.
#   hosts      A block of lines: Opera's built-in VPN, and the names of the
#              sites the owner blocks for good (X, Reddit, Tumblr or any
#              other), for every program that is not one of those four. A line added
#              later that points a name at a public address, the quickest way
#              around a DNS filter, is turned into a comment.
#   The task   As SYSTEM, at startup, at sign-in, when a network connects,
#              when the firewall changes and every 15 minutes, at below normal
#              priority.
#              What is already in place is left as it is.

$script:ShieldKey = 'HKLM\SOFTWARE\WinJuicer\Proteccion'
$script:ShieldTask = 'Win Juicer - Protección contra contenido adulto'
# Raised when the task changes: an older one is registered again.
$script:ShieldTaskVersion = 2
$script:ShieldFwGroup = 'Win Juicer - Protección contra contenido adulto'
$script:ShieldFirefox = 'HKLM\SOFTWARE\Policies\Mozilla\Firefox'

$script:ShieldDns = [ordered]@{
    CleanBrowsingFamilia = @{ Title = 'CleanBrowsing, filtro familiar'; V4 = @('185.228.168.168', '185.228.169.168'); V6 = @('2a0d:2a00:1::', '2a0d:2a00:2::'); Phone = 'family-filter-dns.cleanbrowsing.org' }
    CleanBrowsing        = @{ Title = 'CleanBrowsing, filtro de adultos'; V4 = @('185.228.168.10', '185.228.169.11'); V6 = @('2a0d:2a00:1::1', '2a0d:2a00:2::1'); Phone = 'adult-filter-dns.cleanbrowsing.org' }
    Cloudflare           = @{ Title = 'Cloudflare para familias'; V4 = @('1.1.1.3', '1.0.0.3'); V6 = @('2606:4700:4700::1113', '2606:4700:4700::1003'); Phone = 'family.cloudflare-dns.com' }
}

$script:ShieldLevels = @{
    1 = @{ Title = 'Equilibrada'; Dns = @('CleanBrowsing', 'Cloudflare') }
    2 = @{ Title = 'Estricta'; Dns = @('CleanBrowsingFamilia', 'Cloudflare') }
}

# Public resolvers that answer anything: setting one as the DNS, or asking one
# over HTTPS, is the quickest way around the filter. Only addresses that serve
# nothing but DNS, so closing them takes nothing else away. None of them
# filters adult content (the family ones are not here).
$script:ShieldOpenResolvers = @(
    # Google
    '8.8.8.8', '8.8.4.4', '2001:4860:4860::8888', '2001:4860:4860::8844'
    # Cloudflare, without a filter and malware only. Not the addresses its
    # DNS over HTTPS has had for browsers: they move, and may be serving
    # websites by now (the browsers' own is off by policy anyway).
    '1.1.1.1', '1.0.0.1', '1.1.1.2', '1.0.0.2'
    '2606:4700:4700::1111', '2606:4700:4700::1001', '2606:4700:4700::1112', '2606:4700:4700::1002'
    # Quad9
    '9.9.9.9', '149.112.112.112', '9.9.9.10', '149.112.112.10', '9.9.9.11', '149.112.112.11'
    '2620:fe::fe', '2620:fe::9', '2620:fe::10', '2620:fe::fe:10', '2620:fe::11', '2620:fe::fe:11'
    # OpenDNS, and its DNS over HTTPS
    '208.67.222.222', '208.67.220.220', '208.67.222.220', '208.67.220.222', '146.112.41.2'
    '2620:119:35::35', '2620:119:53::53', '2620:119:fc::2'
    # AdGuard, the default and the unfiltered one
    '94.140.14.14', '94.140.15.15', '94.140.14.140', '94.140.14.141'
    '2a10:50c0::ad1:ff', '2a10:50c0::ad2:ff', '2a10:50c0::1:ff', '2a10:50c0::2:ff'
    # NextDNS, Control D and Mullvad: any of their filters, none too
    '45.90.28.0/24', '45.90.30.0/24', '76.76.2.0/24', '76.76.10.0/24', '194.242.2.0/24'
    # Level 3, DNS.SB, Comodo, Yandex, UltraDNS, Hurricane Electric, AliDNS,
    # DNSPod, TWNIC and CIRA
    '4.2.2.1', '4.2.2.2', '4.2.2.3', '4.2.2.4', '4.2.2.5', '4.2.2.6'
    '185.222.222.222', '45.11.45.11', '8.26.56.26', '8.20.247.20', '77.88.8.8', '77.88.8.1'
    '64.6.64.6', '64.6.65.6', '74.82.42.42', '223.5.5.5', '223.6.6.6', '1.12.12.12', '120.53.53.53'
    '101.101.101.101', '149.112.121.10', '149.112.122.10'
)

# Opera's built-in VPN, one click away in its settings: without these names
# it does not connect.
$script:ShieldBypassHosts = @(
    'api.sec-tunnel.com', 'api2.sec-tunnel.com', 'api.surfeasy.com'
    'opera-proxy.net', 'de0.opera-proxy.net', 'eu0.opera-proxy.net', 'am0.opera-proxy.net', 'as0.opera-proxy.net'
)

# The names browsers and programs use to reach DNS over HTTPS that filters
# nothing: a second lock for when an address of theirs is not among the ones the
# firewall blocks. A hosts file matches whole names, so nobody's websites are
# touched, nor the filters' own (family.cloudflare-dns.com, CleanBrowsing's),
# which must never be added here.
$script:ShieldDohHosts = @(
    'cloudflare-dns.com', 'chrome.cloudflare-dns.com', 'mozilla.cloudflare-dns.com', 'one.one.one.one'
    'dns.google', 'dns.quad9.net', 'dns.nextdns.io', 'doh.opendns.com', 'dns.adguard-dns.com', 'unfiltered.adguard-dns.com'
)

# Brave Search, Brave's own default engine, serves result pictures from its
# own servers, where a DNS filter cannot see them; and Brave refuses any
# policy that changes its engine, so blocking it leaves Brave unable to search
# at all. Brave documents how a network forces its SafeSearch instead:
# search.brave.com answered as forcesafe.search.brave.com, leaving its other
# names (imgs., cdn.) alone. A hosts file cannot hold an alias, so it holds
# forcesafe's addresses, looked up again on every run.
$script:ShieldBraveSearchHost = 'search.brave.com'
$script:ShieldBraveSafeHost = 'forcesafe.search.brave.com'
# Its addresses as of 28 December 2026, for when they have never been looked up
# with success: one lost question used to leave Brave without its search engine
# until the next round. Every one of them is the forced SafeSearch, never the
# normal one, and the next answer takes their place. tests/Brave compares them
# with the live ones. In the order Sort-Object gives, so that the same addresses
# found later do not rewrite the hosts file.
$script:ShieldBraveSafeSeed = @('15.197.160.66', '3.33.205.124')

# What an earlier version set to change Brave's engine. Brave blocks those
# policies and lists them as errors, so they go: nothing is lost by it.
$script:ShieldBraveIgnored = @('DefaultSearchProviderEnabled', 'DefaultSearchProviderName', 'DefaultSearchProviderKeyword', 'DefaultSearchProviderSearchURL', 'DefaultSearchProviderSuggestURL')

# A name every adult filter blocks, to see whether this PC is filtered.
$script:ShieldProbeName = 'pornhub.com'

# Sites that are not adult sites but carry a lot of it, blocked for good when
# the owner asks. Hosts: the names its pages, pictures and videos use, for the
# hosts file, which takes them one by one. Domains: what the browsers close
# whole, with everything that hangs from it. Only names of that site: nothing
# shared with another service. Cost: what else is lost, said before the
# question; Strong, the ones that take away more than their web. Tumblr's
# domain matters most: each blog is a name of its own (nombre.tumblr.com).
$script:ShieldPresets = [ordered]@{
    X      = @{
        Title = 'X (Twitter)'; Domains = @('x.com', 'twitter.com')
        Hosts = @('x.com', 'www.x.com', 'mobile.x.com', 'api.x.com', 'pro.x.com', 'twitter.com', 'www.twitter.com', 'mobile.twitter.com', 'api.twitter.com', 'tweetdeck.twitter.com', 'pbs.twimg.com', 'video.twimg.com', 'abs.twimg.com')
    }
    Reddit = @{
        Title = 'Reddit'; Domains = @('reddit.com', 'redd.it', 'redditmedia.com')
        Hosts = @('reddit.com', 'www.reddit.com', 'old.reddit.com', 'new.reddit.com', 'np.reddit.com', 'm.reddit.com', 'i.reddit.com', 'sh.reddit.com', 'oauth.reddit.com', 'gateway.reddit.com', 'gql.reddit.com', 'gql-fed.reddit.com', 'redd.it', 'i.redd.it', 'v.redd.it', 'preview.redd.it', 'external-preview.redd.it', 'redditmedia.com', 'www.redditmedia.com', 'a.thumbs.redditmedia.com', 'b.thumbs.redditmedia.com', 'styles.redditmedia.com', 'emoji.redditmedia.com', 'redditstatic.com', 'www.redditstatic.com')
    }
    Tumblr = @{
        Title = 'Tumblr'; Domains = @('tumblr.com')
        Hosts = @('tumblr.com', 'www.tumblr.com', 'api.tumblr.com', 'assets.tumblr.com', 'static.tumblr.com', 'media.tumblr.com', '64.media.tumblr.com', 'va.media.tumblr.com', 'tumblr.co')
    }
    Telegram = @{
        Title = 'Telegram (versión web)'; Domains = @('web.telegram.org', 'webk.telegram.org', 'webz.telegram.org', 't.me', 'telegram.me')
        Hosts = @('web.telegram.org', 'webk.telegram.org', 'webz.telegram.org', 't.me', 'telegram.me')
        Cost = 'Se bloquean la versión web de Telegram y los enlaces t.me. La app de escritorio puede seguir conectando.'
    }
    Discord = @{
        Title = 'Discord'; Domains = @('discord.com', 'discord.gg', 'discordapp.com', 'discordapp.net'); Strong = $true
        Hosts = @('discord.com', 'www.discord.com', 'ptb.discord.com', 'canary.discord.com', 'updates.discord.com', 'discord.gg', 'www.discord.gg', 'gateway.discord.gg', 'remote-auth-gateway.discord.gg', 'discordapp.com', 'www.discordapp.com', 'cdn.discordapp.com', 'discordapp.net', 'media.discordapp.net', 'images-ext-1.discordapp.net', 'images-ext-2.discordapp.net', 'dl.discordapp.net')
        Cost = 'ATENCIÓN: también te quita la app de Discord y el chat de voz con tus amigos. No se puede deshacer desde Win Juicer.'
    }
    Bluesky = @{
        Title = 'Bluesky'; Domains = @('bsky.app', 'bsky.social')
        Hosts = @('bsky.app', 'www.bsky.app', 'go.bsky.app', 'embed.bsky.app', 'api.bsky.app', 'public.api.bsky.app', 'cdn.bsky.app', 'video.bsky.app', 'video.cdn.bsky.app', 'bsky.social', 'www.bsky.social')
        Cost = 'Se bloquea la web de Bluesky. Otras webs que enseñan sus publicaciones pueden seguir abiertas.'
    }
    IA = @{
        Title = 'Grok y Character.AI'; Domains = @('grok.com', 'character.ai')
        Hosts = @('grok.com', 'www.grok.com', 'assets.grok.com', 'character.ai', 'www.character.ai', 'beta.character.ai', 'old.character.ai', 'plus.character.ai', 'neo.character.ai')
        Cost = 'Son chats e imágenes con IA. Dentro de X, Grok sigue abierto si no bloqueas también X.'
    }
    # Their safe search is each visitor's choice, and nothing of ours fixes it. Mojeek calls its own a
    # beta that is not to be relied on (https://blog.mojeek.com/2023/11/mojeek-updates.html); NextDNS
    # blocks Qwant for the same reason. AtStrict: the ones that come with the strict level, for whoever
    # turns it on or goes up to it from this version on, and are named in its explanation. Not
    # Startpage: the strict filter already closed it when we looked.
    Buscadores = @{
        Title = 'Qwant, Mojeek y Startpage (buscadores)'; Domains = @('qwant.com', 'mojeek.com', 'startpage.com'); AtStrict = @('qwant.com', 'mojeek.com')
        Hosts = @('qwant.com', 'www.qwant.com', 'lite.qwant.com', 'api.qwant.com', 'mojeek.com', 'www.mojeek.com', 'startpage.com', 'www.startpage.com')
        Cost = 'Son buscadores a los que Win Juicer no puede fijarles la búsqueda segura. Google, Bing y Brave siguen funcionando.'
    }
}

# Domains nobody means to close whole by typing them: they hold up mail, work,
# Windows itself or half of the internet. Only the name and its www, as before.
$script:ShieldBroadSites = @('google.com', 'microsoft.com', 'live.com', 'office.com', 'apple.com', 'icloud.com', 'amazon.com', 'github.com', 'cloudflare.com', 'steampowered.com', 'windows.com')
# «com.es», «co.uk»: the first half of an ending of two, under which sites that
# have nothing to do with one another are registered.
$script:ShieldSuffixLabels = @('com', 'org', 'net', 'edu', 'gob', 'gov', 'gub', 'mil', 'co', 'nom', 'ac')
# What Chrome, Edge, Brave and Firefox take in their list of blocked sites.
$script:ShieldUrlMax = 1000

$script:ShieldHostsBegin = '# >>> Win Juicer: proteccion contra contenido adulto (no editar)'
$script:ShieldHostsEnd = '# <<< Win Juicer: proteccion contra contenido adulto'
$script:ShieldHostsOff = '# Win Juicer (proteccion) la desactivo: '

$script:ShieldBrowsers = @(
    @{ Name = 'Chrome'; Path = 'HKLM\SOFTWARE\Policies\Google\Chrome'; Private = 'IncognitoModeAvailability' }
    @{ Name = 'Edge'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Private = 'InPrivateModeAvailability'; Bing = $true }
    @{ Name = 'Brave'; Path = 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave'; Private = 'IncognitoModeAvailability'; Brave = $true }
)

# --- State -----------------------------------------------------------------

# Whether it is on: a mark in HKLM, which only an administrator can change.
function Test-JuicerShield {
    $v = Read-JuicerReg $script:ShieldKey 'Activada'
    [bool]($v -and [int]$v.Value -eq 1)
}

# 1 equilibrada, 2 estricta. Turned on before there were levels: equilibrada,
# which is what it was.
function Get-JuicerShieldLevel {
    $v = Read-JuicerReg $script:ShieldKey 'Nivel'
    if ($v -and [int]$v.Value -ge 2) { return 2 }
    1
}

# The filter in use: the one the last round chose, or the level's first.
function Get-JuicerShieldProvider {
    param([int]$Level = (Get-JuicerShieldLevel))
    $dns = Read-JuicerReg $script:ShieldKey 'Dns'
    $list = $script:ShieldLevels[$Level].Dns
    if ($dns -and $list -contains [string]$dns.Value) { return [string]$dns.Value }
    $list[0]
}

# When it was turned on, from the text it is saved as, or null.
function ConvertTo-JuicerShieldDate {
    param([string]$Text)
    $when = [datetime]::MinValue
    if ([datetime]::TryParse($Text, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when)) { return $when }
    $null
}

# «Activa desde el 3 de mayo de 2026: lleva 239 días puesta.», the same in the
# window, the console and the command line. It counts the protection's days and
# nothing else: there is no question about the person, no record and no going
# back to zero. Without Days (a date that cannot be read, a clock set back) it
# gives no number.
function Get-JuicerShieldSince {
    param([hashtable]$Info = (Get-JuicerShieldInfo))
    $when = ConvertTo-JuicerShieldDate ([string]$Info.Since)
    if ($null -eq $when) { return 'Activa.' }
    $day = "Activa desde el $(Format-JuicerReleaseDate $when)"
    if ($null -eq $Info.Days) { return "$day." }
    if ([int]$Info.Days -eq 0) { return 'Activa desde hoy.' }
    "${day}: lleva $(Format-JuicerCount ([int]$Info.Days) 'día') puesta."
}

# Days: whole days on the calendar since it was turned on, or null. Narrow: the
# sites blocked by hand before the browsers closed them whole, which stay as
# their owner was told until they ask for the rest.
function Get-JuicerShieldInfo {
    param([datetime]$Now = (Get-Date))
    $level = Get-JuicerShieldLevel
    $active = Test-JuicerShield
    $since = Read-JuicerReg $script:ShieldKey 'Desde'
    $when = if ($since) { ConvertTo-JuicerShieldDate ([string]$since.Value) } else { $null }
    $days = if ($null -ne $when -and $when.Date -le $Now.Date) { [int]($Now.Date - $when.Date).TotalDays } else { $null }
    $key = Get-JuicerShieldProvider $level
    # '' when the firewall does its part; Otro when another program has
    # turned Windows' off; Apagado until the task turns it back on.
    $fw = ''
    $b = Get-JuicerBackend
    if ($active -and $b.FwState) {
        try {
            $s = & $b.FwState
            if (@($s.Off).Count -gt 0) { $fw = $(if ($s.ThirdParty) { 'Otro' } else { 'Apagado' }) }
        } catch {
            Write-JuicerLog "Protección: sin el estado del cortafuegos: $_"
        }
    }
    @{
        Active = $active; Since = $(if ($since) { [string]$since.Value } else { '' }); Days = $days
        Level = $level; LevelTitle = $script:ShieldLevels[$level].Title
        Provider = $key; ProviderTitle = $script:ShieldDns[$key].Title; Phone = $script:ShieldDns[$key].Phone
        Blocked = (Get-JuicerShieldBlockedSummary); Narrow = @(Get-JuicerShieldNarrowSites); Firewall = $fw
    }
}

# The adapters it covers: every physical one, connected or not, so that a
# Wi-Fi that connects later is filtered from the start. Virtual ones (VPNs,
# virtual machines) are left alone: setting their DNS breaks them.
function Get-JuicerShieldAdapters {
    $b = Get-JuicerBackend
    $list = if ($b.NetAdaptersAll) { & $b.NetAdaptersAll } else { & $b.NetAdapters }
    @($list | Where-Object { $_ })
}

# Whether one of a filter's servers answers now.
function Test-JuicerShieldDnsUp {
    param([string]$Key)
    $b = Get-JuicerBackend
    foreach ($ip in $script:ShieldDns[$Key].V4) {
        $up = $false
        try { $up = [bool](& $b.DnsProbe $ip) } catch { Write-JuicerLog "Protección: $ip no responde: $_" }
        if ($up) { return $true }
    }
    $false
}

# The waits between one try and the next go through here, so that the tests do not wait.
function Wait-JuicerShieldPause {
    param([int]$Seconds)
    Start-Sleep -Seconds $Seconds
}

# The filtered DNS for now: the level's first while one of its servers
# answers; if none does and the next one does, that one; with no answer from
# any (no network yet), the first. The second one filters less, and a question
# is lost now and then: before moving to it, the first is asked twice more.
function Select-JuicerShieldDns {
    param([int]$Level = (Get-JuicerShieldLevel))
    $list = $script:ShieldLevels[$Level].Dns
    if (-not (Get-JuicerBackend).DnsProbe) { return $list[0] }
    foreach ($k in $list) {
        if (-not (Test-JuicerShieldDnsUp $k)) { continue }
        if ($k -ne $list[0]) {
            for ($again = 0; $again -lt 2; $again++) {
                Wait-JuicerShieldPause 1
                if (Test-JuicerShieldDnsUp $list[0]) { return $list[0] }
            }
        }
        return $k
    }
    $list[0]
}

# The same addresses in the same order, however each is written (Windows may
# keep an IPv6 one in a form of its own): otherwise the task would set the
# DNS again on every run.
function Test-JuicerIpListEqual {
    param($A, $B)
    $x = @($A | Where-Object { $_ })
    $y = @($B | Where-Object { $_ })
    if ($x.Count -ne $y.Count) { return $false }
    for ($i = 0; $i -lt $x.Count; $i++) {
        $p = $null
        $q = $null
        if (-not [Net.IPAddress]::TryParse([string]$x[$i], [ref]$p) -or -not [Net.IPAddress]::TryParse([string]$y[$i], [ref]$q) -or -not $p.Equals($q)) { return $false }
    }
    $true
}

# --- Browsers and Windows' search ------------------------------------------------

# Edge's own VPN (Secure Network) has no policy of its own: Edge does not
# offer it once any policy manages it, as these do.

$script:ShieldNoProxy = '{"ProxyMode":"direct"}'

function Get-JuicerShieldPolicies {
    param([int]$Level = 2)
    $strict = $Level -ge 2
    foreach ($w in $script:ShieldBrowsers) {
        $n = $w.Name
        @{ Type = 'Registry'; Path = $w.Path; Name = 'DnsOverHttpsMode'; Kind = 'String'; Value = 'off'; Label = "${n}: sin DNS cifrado propio (usa el filtrado)" }
        @{ Type = 'Registry'; Path = $w.Path; Name = 'ForceGoogleSafeSearch'; Kind = 'DWord'; Value = 1; Label = "${n}: búsqueda segura de Google" }
        @{ Type = 'Registry'; Path = $w.Path; Name = 'ForceYouTubeRestrict'; Kind = 'DWord'; Value = $(if ($strict) { 2 } else { 1 }); Label = "${n}: modo restringido de YouTube ($(if ($strict) { 'estricto' } else { 'moderado' }))" }
        # Closing the window must close the browser: one left running in the
        # background keeps old DNS answers and old rules. (Edge may start again
        # on its own after that, with its Startup boost: new, so with none.)
        @{ Type = 'Registry'; Path = $w.Path; Name = 'BackgroundModeEnabled'; Kind = 'DWord'; Value = 0; Label = "${n}: al cerrarlo no deja apps en segundo plano" }
        if ($w.Bing) { @{ Type = 'Registry'; Path = $w.Path; Name = 'ForceBingSafeSearch'; Kind = 'DWord'; Value = 2; Label = "${n}: búsqueda segura estricta de Bing" } }
        if ($w.Brave) {
            # A Tor window goes around any DNS filter, at either level.
            @{ Type = 'Registry'; Path = $w.Path; Name = 'TorDisabled'; Kind = 'DWord'; Value = 1; Label = "${n}: sin ventanas de Tor" }
        }
        if ($strict) {
            @{ Type = 'Registry'; Path = $w.Path; Name = $w.Private; Kind = 'DWord'; Value = 1; Label = "${n}: sin ventanas privadas" }
            @{ Type = 'Registry'; Path = $w.Path; Name = 'BrowserGuestModeEnabled'; Kind = 'DWord'; Value = 0; Label = "${n}: sin ventanas de invitado" }
            # ProxyMode is on its way out and only counts while nobody sets ProxySettings:
            # https://learn.microsoft.com/en-us/deployedge/microsoft-edge-browser-policies/proxymode
            # Somebody else's ProxySettings (a company's) stays as it is, and the check says so.
            @{ Type = 'Registry'; Path = $w.Path; Name = 'ProxyMode'; Kind = 'String'; Value = 'direct'; Label = "${n}: sin proxy" }
            @{ Type = 'Registry'; Path = $w.Path; Name = 'ProxySettings'; Kind = 'String'; Value = $script:ShieldNoProxy; Label = "${n}: sin proxy, con la regla nueva"; Ok = { param($Current) (Get-JuicerRegString $Current).Trim() -ne '' } }
            if ($w.Brave) {
                @{ Type = 'Registry'; Path = $w.Path; Name = 'BraveVPNDisabled'; Kind = 'DWord'; Value = 1; Label = "${n}: sin su VPN" }
            }
        }
    }
    $ff = $script:ShieldFirefox
    @{ Type = 'Registry'; Path = "$ff\DNSOverHTTPS"; Name = 'Enabled'; Kind = 'DWord'; Value = 0; Label = 'Firefox: sin DNS cifrado propio (usa el filtrado)' }
    @{ Type = 'Registry'; Path = "$ff\DNSOverHTTPS"; Name = 'Locked'; Kind = 'DWord'; Value = 1; Label = 'Firefox: esa opción, bloqueada' }
    if ($strict) {
        @{ Type = 'Registry'; Path = $ff; Name = 'DisablePrivateBrowsing'; Kind = 'DWord'; Value = 1; Label = 'Firefox: sin ventanas privadas' }
        @{ Type = 'Registry'; Path = "$ff\Proxy"; Name = 'Mode'; Kind = 'String'; Value = 'none'; Label = 'Firefox: sin proxy' }
        @{ Type = 'Registry'; Path = "$ff\Proxy"; Name = 'Locked'; Kind = 'DWord'; Value = 1; Label = 'Firefox: el proxy, bloqueado' }
        # From Firefox 149; an older one takes no notice:
        # https://firefox-admin-docs.mozilla.org/reference/policies/ipprotectionavailable/
        @{ Type = 'Registry'; Path = $ff; Name = 'IPProtectionAvailable'; Kind = 'DWord'; Value = 0; Label = 'Firefox: sin su VPN' }
    }
}

# Windows' own search (the web results of the Start menu), for each user: the
# profiles loaded now, and the others when they sign in, since the task runs
# then.
function Get-JuicerShieldUserPolicies {
    foreach ($sid in (Get-JuicerRegChildren 'HKU')) {
        if ($sid -notmatch '^S-1-5-21-[\d-]+$') { continue }
        @{ Type = 'Registry'; Path = "HKU\$sid\Software\Microsoft\Windows\CurrentVersion\SearchSettings"; Name = 'SafeSearchMode'; Kind = 'DWord'; Value = 2; Label = 'Windows: búsqueda segura estricta en la búsqueda' }
    }
}

# --- Addresses ---------------------------------------------------------------------
#
# Firewall rules take addresses, ranges and subnets, and hand them back in a
# form of their own (a subnet as address/mask). Both sides become numbers to
# compare them: lists of { F = 4 or 6; S = first; E = last }, sorted and
# merged.

function ConvertTo-JuicerIpNumber {
    param([byte[]]$Bytes)
    # BigInteger wants little-endian, and a zero on top to stay positive.
    $le = New-Object byte[] ($Bytes.Length + 1)
    for ($i = 0; $i -lt $Bytes.Length; $i++) { $le[$i] = $Bytes[$Bytes.Length - 1 - $i] }
    New-Object System.Numerics.BigInteger (, $le)
}

function ConvertFrom-JuicerIpNumber {
    param([System.Numerics.BigInteger]$Number, [int]$Family)
    $size = if ($Family -eq 6) { 16 } else { 4 }
    $le = $Number.ToByteArray()
    $b = New-Object byte[] $size
    for ($i = 0; $i -lt [Math]::Min($size, $le.Length); $i++) { $b[$size - 1 - $i] = $le[$i] }
    if ($size -eq 4) { return (@($b | ForEach-Object { [string]$_ }) -join '.') }
    # RFC 5952, the same from every .NET: the longest run of zero groups (two
    # or more, the first if tied) becomes ::.
    $g = @(for ($i = 0; $i -lt 16; $i += 2) { ([int]$b[$i] * 256) + [int]$b[$i + 1] })
    $best = -1
    $bestLen = 1
    $i = 0
    while ($i -lt 8) {
        if ($g[$i] -ne 0) { $i++; continue }
        $j = $i
        while ($j -lt 8 -and $g[$j] -eq 0) { $j++ }
        if (($j - $i) -gt $bestLen) { $best = $i; $bestLen = $j - $i }
        $i = $j
    }
    $hex = @($g | ForEach-Object { '{0:x}' -f $_ })
    if ($best -lt 0) { return ($hex -join ':') }
    $left = if ($best -gt 0) { $hex[0..($best - 1)] -join ':' } else { '' }
    $end = $best + $bestLen
    $right = if ($end -lt 8) { $hex[$end..7] -join ':' } else { '' }
    "${left}::${right}"
}

# One address, range (a-b) or subnet (a/len or a/mask), or Any. Null for what
# is not one of those (LocalSubnet and the like).
function ConvertTo-JuicerAddressRange {
    param([string]$Text)
    $t = ([string]$Text).Trim()
    if ($t -eq 'Any' -or $t -eq '*') {
        return @(
            @{ F = 4; S = [bigint]0; E = [bigint]::Pow(2, 32) - 1 }
            @{ F = 6; S = [bigint]0; E = [bigint]::Pow(2, 128) - 1 }
        )
    }
    $parse = {
        param($s)
        $ip = $null
        if (-not [Net.IPAddress]::TryParse($s.Trim(), [ref]$ip)) { return $null }
        @{ F = $(if ($ip.AddressFamily -eq 'InterNetworkV6') { 6 } else { 4 }); N = (ConvertTo-JuicerIpNumber $ip.GetAddressBytes()) }
    }
    if ($t.Contains('-')) {
        $p = $t.Split('-')
        if ($p.Count -ne 2) { return $null }
        $a = & $parse $p[0]
        $z = & $parse $p[1]
        if (-not $a -or -not $z -or $a.F -ne $z.F -or $a.N -gt $z.N) { return $null }
        return @(@{ F = $a.F; S = $a.N; E = $z.N })
    }
    if ($t.Contains('/')) {
        $p = $t.Split('/')
        if ($p.Count -ne 2) { return $null }
        $a = & $parse $p[0]
        if (-not $a) { return $null }
        $bits = if ($a.F -eq 6) { 128 } else { 32 }
        $len = 0
        if ($p[1].Contains('.')) {
            $m = & $parse $p[1]
            if (-not $m -or $m.F -ne 4) { return $null }
            $len = @([Convert]::ToString([int64]$m.N, 2).ToCharArray() | Where-Object { $_ -eq '1' }).Count
        } elseif (-not [int]::TryParse($p[1], [ref]$len)) {
            return $null
        }
        if ($len -lt 0 -or $len -gt $bits) { return $null }
        $span = [bigint]::Pow(2, $bits - $len)
        $first = [bigint]::Multiply([bigint]::Divide($a.N, $span), $span)
        return @(@{ F = $a.F; S = $first; E = $first + $span - 1 })
    }
    $a = & $parse $t
    if (-not $a) { return $null }
    @(@{ F = $a.F; S = $a.N; E = $a.N })
}

function ConvertTo-JuicerAddressSet {
    param([string[]]$Addresses)
    $all = @()
    foreach ($x in $Addresses) {
        $r = ConvertTo-JuicerAddressRange $x
        if ($null -eq $r) { return $null }
        $all += $r
    }
    $sorted = @($all | Sort-Object -Property @{ Expression = { $_.F } }, @{ Expression = { $_.S } })
    $out = New-Object System.Collections.ArrayList
    foreach ($r in $sorted) {
        $last = if ($out.Count -gt 0) { $out[$out.Count - 1] } else { $null }
        if ($last -and $last.F -eq $r.F -and $r.S -le ($last.E + 1)) {
            if ($r.E -gt $last.E) { $last.E = $r.E }
            continue
        }
        [void]$out.Add(@{ F = $r.F; S = $r.S; E = $r.E })
    }
    , $out.ToArray()
}

function Test-JuicerAddressSetEqual {
    param($A, $B)
    if (@($A).Count -ne @($B).Count) { return $false }
    for ($i = 0; $i -lt @($A).Count; $i++) {
        if ($A[$i].F -ne $B[$i].F -or $A[$i].S -ne $B[$i].S -or $A[$i].E -ne $B[$i].E) { return $false }
    }
    $true
}

# Everything but a set, family by family, as a set.
function Get-JuicerAddressComplement {
    param($Set)
    $out = @()
    foreach ($f in 4, 6) {
        $next = [bigint]0
        $top = [bigint]::Pow(2, $(if ($f -eq 6) { 128 } else { 32 })) - 1
        foreach ($r in @($Set | Where-Object { $_.F -eq $f })) {
            if ($r.S -gt $next) { $out += @{ F = $f; S = $next; E = $r.S - 1 } }
            if ($r.E + 1 -gt $next) { $next = $r.E + 1 }
        }
        if ($next -le $top) { $out += @{ F = $f; S = $next; E = $top } }
    }
    , $out
}

# A set back into what a firewall rule takes: addresses and ranges.
function ConvertFrom-JuicerAddressSet {
    param($Set)
    @($Set | ForEach-Object {
            $a = ConvertFrom-JuicerIpNumber $_.S $_.F
            if ($_.S -eq $_.E) { $a } else { $a + '-' + (ConvertFrom-JuicerIpNumber $_.E $_.F) }
        })
}

# --- Firewall ---------------------------------------------------------------------

# Where DNS may not go at a level. Equilibrada: the public resolvers, so that
# work VPNs and the network's own names keep working. Estricta: anywhere but
# the filter (both of the level's, for the fallback) and this PC.
function Get-JuicerShieldDnsBlock {
    param([int]$Level)
    if ($Level -lt 2) { return , @(ConvertFrom-JuicerAddressSet (ConvertTo-JuicerAddressSet $script:ShieldOpenResolvers)) }
    $allowed = @('0.0.0.0', '127.0.0.0/8', '::', '::1')
    foreach ($k in $script:ShieldLevels[$Level].Dns) { $allowed += @($script:ShieldDns[$k].V4) + @($script:ShieldDns[$k].V6) }
    , @(ConvertFrom-JuicerAddressSet (Get-JuicerAddressComplement (ConvertTo-JuicerAddressSet $allowed)))
}

function Get-JuicerShieldFwRules {
    param([int]$Level = 2)
    $dns = Get-JuicerShieldDnsBlock $Level
    $open = @(ConvertFrom-JuicerAddressSet (ConvertTo-JuicerAddressSet $script:ShieldOpenResolvers))
    $what = 'Protección contra contenido adulto de Win Juicer: se activa una vez y no se desactiva desde Win Juicer.'
    $dnsTitle = if ($Level -ge 2) { 'el DNS sólo va al filtro' } else { 'sin DNS públicos sin filtro' }
    @(
        @{ Name = 'WinJuicer-Proteccion-DNS-UDP'; Title = "Win Juicer: $dnsTitle (UDP)"; Protocol = 'UDP'; Port = '53'; Remote = $dns; Description = $what }
        @{ Name = 'WinJuicer-Proteccion-DNS-TCP'; Title = "Win Juicer: $dnsTitle (TCP)"; Protocol = 'TCP'; Port = '53'; Remote = $dns; Description = $what }
        @{ Name = 'WinJuicer-Proteccion-DoT'; Title = 'Win Juicer: sin DNS cifrado por TLS'; Protocol = 'TCP'; Port = '853'; Remote = @('Any'); Description = $what }
        @{ Name = 'WinJuicer-Proteccion-DoQ'; Title = 'Win Juicer: sin DNS cifrado por QUIC'; Protocol = 'UDP'; Port = '853'; Remote = @('Any'); Description = $what }
        @{ Name = 'WinJuicer-Proteccion-DoH-TCP'; Title = 'Win Juicer: sin DNS cifrado de servidores públicos (TCP)'; Protocol = 'TCP'; Port = '443'; Remote = $open; Description = $what }
        @{ Name = 'WinJuicer-Proteccion-DoH-UDP'; Title = 'Win Juicer: sin DNS cifrado de servidores públicos (UDP)'; Protocol = 'UDP'; Port = '443'; Remote = $open; Description = $what }
    )
}

# A rule as it should be: on, blocking, outbound, every profile, for every
# program and interface, and to exactly those addresses. Narrowing it to a
# program or an interface is as good as turning it off.
function Test-JuicerShieldFwRule {
    param($Want, $Have)
    if (-not $Have -or -not $Have.Enabled) { return $false }
    if ($Have.Action -ne 'Block' -or $Have.Direction -ne 'Outbound' -or $Have.Protocol -ne $Want.Protocol) { return $false }
    if ((@($Have.RemotePort) -join ',') -ne $Want.Port) { return $false }
    foreach ($k in 'Profile', 'LocalPort', 'LocalAddress', 'Program', 'Service', 'InterfaceType') {
        $v = @($Have[$k]) -join ','
        if ($v -and $v -ne 'Any') { return $false }
    }
    $a = ConvertTo-JuicerAddressSet $Want.Remote
    $h = ConvertTo-JuicerAddressSet $Have.RemoteAddress
    if ($null -eq $h) { return $false }
    Test-JuicerAddressSetEqual $a $h
}

# The rules in place and Windows' firewall on. When something keeps undoing
# them (another firewall, a group policy), they are written again at most
# every couple of minutes, not every time it does: that would be a fight.
# A third-party firewall that turned Windows' off is left in charge.
function Repair-JuicerShieldFirewall {
    param([int]$Level = (Get-JuicerShieldLevel))
    $b = Get-JuicerBackend
    $want = @(Get-JuicerShieldFwRules $Level)
    $have = @{}
    foreach ($r in (& $b.FwRules @($want | ForEach-Object { $_.Name }))) { if ($r) { $have[$r.Name] = $r } }
    $bad = @($want | Where-Object { -not (Test-JuicerShieldFwRule $_ $have[$_.Name]) })
    $state = $null
    try { $state = & $b.FwState } catch { Write-JuicerLog "Protección: sin el estado del cortafuegos: $_" }
    $off = @(if ($state -and -not $state.ThirdParty) { @($state.Off) | Where-Object { $_ } })
    $what = (@($bad | ForEach-Object { $_.Name }) + @($off | ForEach-Object { "perfil $_" })) -join ', '
    if (-not $what) { return }
    $sig = "${Level}: $what"
    $last = Read-JuicerReg $script:ShieldKey 'CortafuegosEscrito'
    if ($last) {
        $p = ([string]$last.Value).Split('|')
        $when = [datetime]::MinValue
        if ($p.Count -eq 2 -and $p[1] -eq $sig -and [datetime]::TryParse($p[0], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when) -and ((Get-Date) - $when).TotalMinutes -lt 2) {
            Write-JuicerLog "Protección: algo vuelve a cambiar el cortafuegos ($what); se repondrá en la próxima revisión"
            return
        }
    }
    Write-JuicerReg $script:ShieldKey 'CortafuegosEscrito' 'String' ((Get-Date).ToString('s', [Globalization.CultureInfo]::InvariantCulture) + '|' + $sig)
    foreach ($r in $bad) {
        try {
            & $b.FwSet $r $script:ShieldFwGroup
            "Cortafuegos: $($r.Title.Replace('Win Juicer: ', ''))"
        } catch {
            Write-JuicerLog "Protección: no se pudo poner la regla $($r.Name): $_"
        }
    }
    if ($off.Count -gt 0) {
        try {
            & $b.FwOn $off
            'Cortafuegos de Windows: encendido (lo necesitan sus bloqueos)'
        } catch {
            Write-JuicerLog "Protección: no se pudo encender el cortafuegos: $_"
        }
    }
}

# --- hosts ----------------------------------------------------------------------------

# Whether an address is out on the internet: not this PC, not the local
# network, not a placeholder such as 0.0.0.0.
function Test-JuicerPublicIp {
    param([string]$Ip)
    $a = $null
    if (-not [Net.IPAddress]::TryParse(([string]$Ip).Trim(), [ref]$a)) { return $false }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    $b = $a.GetAddressBytes()
    if ($b.Length -eq 4) {
        if ($b[0] -in 0, 10, 127 -or $b[0] -ge 224) { return $false }
        if ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) { return $false }
        if ($b[0] -eq 169 -and $b[1] -eq 254) { return $false }
        if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $false }
        if ($b[0] -eq 192 -and $b[1] -eq 168) { return $false }
        return $true
    }
    if (@($b | Where-Object { $_ -ne 0 }).Count -eq 0) { return $false }
    if ($a.Equals([Net.IPAddress]::IPv6Loopback)) { return $false }
    if (($b[0] -band 0xfe) -eq 0xfc -or $b[0] -eq 0xff) { return $false }
    if ($b[0] -eq 0xfe -and ($b[1] -band 0xc0) -eq 0x80) { return $false }
    $true
}

# One line of the hosts file: @{ Ip; Names }, or null for a comment, a blank
# line or anything Windows would not read as an entry.
function ConvertFrom-JuicerHostsLine {
    param([string]$Line)
    $t = ([string]$Line -replace '#.*$', '').Trim()
    if (-not $t) { return $null }
    $p = @($t -split '\s+')
    $ip = $null
    if ($p.Count -lt 2 -or -not [Net.IPAddress]::TryParse($p[0], [ref]$ip)) { return $null }
    @{ Ip = $p[0].ToLowerInvariant(); Names = @($p[1..($p.Count - 1)] | ForEach-Object { $_.ToLowerInvariant() }) }
}

# «ip name» for every name the file sends to a public address: what was there
# before the protection, kept as it was.
function Get-JuicerHostsPublicEntries {
    param([string]$Text)
    foreach ($line in @(([string]$Text) -split "`r?`n")) {
        $e = ConvertFrom-JuicerHostsLine $line
        if (-not $e -or -not (Test-JuicerPublicIp $e.Ip)) { continue }
        foreach ($n in $e.Names) { "$($e.Ip) $n" }
    }
}

# The hosts file with the protection's part in it, as text: its block of lines
# at the end, rebuilt from the list; any other line that sends a name to a
# public address and was not there before the protection (or sends a blocked
# name anywhere public) turned into a comment. Lines pointing at this PC or
# the local network stay as they are. @{ Text; Disabled }.
function Update-JuicerShieldHosts {
    param([string]$Text, [string[]]$Previous = @(), [string[]]$Block = @(), [string[]]$Map = @())
    $prev = @{}
    foreach ($p in $Previous) { if ($p) { $prev[$p.ToLowerInvariant()] = $true } }
    $names = @($Block | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
    # «ip name» lines of its own, such as Brave Search's safe addresses.
    $maps = @($Map | Where-Object { $_ } | ForEach-Object { ($_.Trim() -replace '\s+', ' ').ToLowerInvariant() } | Select-Object -Unique)
    $mapped = @(@($maps | ForEach-Object { ($_ -split ' ')[1] }) + $script:ShieldBraveSearchHost | Select-Object -Unique)
    # Names that only its block may send anywhere.
    $guarded = @($names) + @($mapped)
    $ours = @{}
    foreach ($n in $names) { $ours["0.0.0.0 $n"] = $true; $ours[":: $n"] = $true }
    foreach ($m in $maps) { $ours[$m] = $true }
    $out = New-Object System.Collections.ArrayList
    $disabled = @()
    $inBlock = $false
    foreach ($line in @(([string]$Text) -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -eq $script:ShieldHostsBegin) { $inBlock = $true; continue }
        if ($t -eq $script:ShieldHostsEnd) { $inBlock = $false; continue }
        $flat = ($t -replace '\s+', ' ').ToLowerInvariant()
        $e = ConvertFrom-JuicerHostsLine $line
        # Its own lines are rebuilt below, a mapped name's old addresses too.
        if ($inBlock -and ($t -eq '' -or $flat -match '^(0\.0\.0\.0|::) \S+$' -or ($e -and @($e.Names).Count -eq 1 -and $mapped -contains $e.Names[0]))) { continue }
        $inBlock = $false
        if ($ours.ContainsKey($flat)) { continue }
        if ($e -and (Test-JuicerPublicIp $e.Ip)) {
            $new = @($e.Names | Where-Object { $guarded -contains $_ -or -not $prev.ContainsKey("$($e.Ip) $_") })
            if ($new.Count -gt 0) {
                [void]$out.Add($script:ShieldHostsOff + $t)
                $disabled += $t
                continue
            }
        }
        [void]$out.Add($line)
    }
    while ($out.Count -gt 0 -and ([string]$out[$out.Count - 1]).Trim() -eq '') { $out.RemoveAt($out.Count - 1) }
    if ($out.Count -gt 0) { [void]$out.Add('') }
    [void]$out.Add($script:ShieldHostsBegin)
    foreach ($n in $names) { [void]$out.Add("0.0.0.0 $n"); [void]$out.Add(":: $n") }
    foreach ($m in $maps) { [void]$out.Add($m) }
    [void]$out.Add($script:ShieldHostsEnd)
    @{ Text = (($out -join "`r`n") + "`r`n"); Disabled = $disabled }
}

# forcesafe.search.brave.com's addresses now, as «ip search.brave.com» lines.
# Windows is asked first; if it has no answer and there was never one before,
# each server of the filter in use, once. Then the last ones found, and at the
# very end the ones this version knows, which are not saved: they are only
# there until somebody answers. No line at all, and then the search engine is
# blocked, only if this version knew none.
function Get-JuicerBraveSafeMap {
    $b = Get-JuicerBackend
    $saved = Read-JuicerReg $script:ShieldKey 'BraveSegura'
    $ips = @()
    if ($b.ResolveName) {
        $ask = @('')
        if (-not $saved) { $ask += @($script:ShieldDns[(Get-JuicerShieldProvider)].V4) }
        foreach ($server in $ask) {
            try {
                $r = & $b.ResolveName $script:ShieldBraveSafeHost $server
                $ips = @($r.Ips | Where-Object { Test-JuicerPublicIp $_ } | Sort-Object -Unique)
            } catch {
                Write-JuicerLog "Protección: no se pudo buscar $($script:ShieldBraveSafeHost): $_"
            }
            if ($ips.Count -gt 0) { break }
        }
    }
    if ($ips.Count -gt 0) {
        if (-not $saved -or (@($saved.Value) -join ',') -ne ($ips -join ',')) { Write-JuicerReg $script:ShieldKey 'BraveSegura' 'MultiString' $ips }
    } else {
        $ips = @(if ($saved) { $saved.Value | Where-Object { $_ } })
        if ($ips.Count -eq 0) { $ips = @($script:ShieldBraveSafeSeed) }
    }
    foreach ($ip in $ips) { "$ip $($script:ShieldBraveSearchHost)" }
}

function Repair-JuicerShieldHosts {
    $b = Get-JuicerBackend
    $text = & $b.HostsRead
    $prev = Read-JuicerReg $script:ShieldKey 'HostsPrevios'
    if ($null -eq $prev) {
        # The first time: what is there now stays.
        $list = @(Get-JuicerHostsPublicEntries $text)
        Write-JuicerReg $script:ShieldKey 'HostsPrevios' 'MultiString' $list
    } else {
        $list = @($prev.Value)
    }
    $map = @(Get-JuicerBraveSafeMap)
    $want = @($script:ShieldBypassHosts) + @($script:ShieldDohHosts) + @(Get-JuicerShieldBlocked)
    if ($map.Count -eq 0) { $want += $script:ShieldBraveSearchHost }
    $r = Update-JuicerShieldHosts $text $list $want $map
    if ($r.Text -ceq [string]$text) { return }
    & $b.HostsWrite $r.Text
    if ($map.Count -gt 0 -and -not (Read-JuicerReg $script:ShieldKey 'BraveSegura')) { Write-JuicerLog 'Protección: dirección de la búsqueda segura de Brave tomada de la versión, no de internet' }
    foreach ($d in $r.Disabled) { "Archivo hosts: desactivada «$d», que saltaba el filtro" }
    # Its own block, when that is what was missing or changed (not just the
    # line endings of the rest).
    $block = (Update-JuicerShieldHosts '' @() $want $map).Text.TrimEnd()
    if (-not (([string]$text) -replace "`r?`n", "`r`n").Contains($block)) {
        if ($map.Count -gt 0) { 'Archivo hosts: Brave Search con su búsqueda segura obligatoria, la VPN de Opera, los DNS cifrados sin filtro y las webs que bloqueas' }
        else { 'Archivo hosts: Brave Search bloqueado hasta poder forzar su búsqueda segura, la VPN de Opera, los DNS cifrados sin filtro y las webs que bloqueas' }
    }
}

# --- Sites blocked for good ---------------------------------------------------------

function Get-JuicerShieldBlocked {
    $v = Read-JuicerReg $script:ShieldKey 'Bloqueadas'
    if ($v) { @($v.Value | Where-Object { $_ }) }
}

# Names as the keys of a table, to look one up without going through a list
# that may have thousands.
function ConvertTo-JuicerShieldSet {
    param([string[]]$Names = @())
    $set = @{}
    foreach ($n in $Names) { if ($n) { $set[$n] = $true } }
    $set
}

# Whether a name is one of these domains (a set) or hangs from one of them.
function Test-JuicerShieldUnder {
    param([string]$Name, [hashtable]$Domains)
    $rest = $Name
    while ($rest) {
        if ($Domains.ContainsKey($rest)) { return $true }
        $dot = $rest.IndexOf('.')
        if ($dot -lt 0) { return $false }
        $rest = $rest.Substring($dot + 1)
    }
    $false
}

# The presets whose names are all in a list.
function Get-JuicerShieldPresetsIn {
    param([string[]]$Names = @())
    $set = ConvertTo-JuicerShieldSet $Names
    foreach ($k in $script:ShieldPresets.Keys) {
        if (@($script:ShieldPresets[$k].Hosts | Where-Object { -not $set.ContainsKey($_) }).Count -eq 0) { $k }
    }
}

# The domains the browsers close whole: the ones saved ('SitiosEnteros', which
# only grows) and the ones of every preset blocked, also by an earlier version:
# whoever pressed «Bloquear Tumblr» was told it was blocked, and its blogs were
# still open.
function Get-JuicerShieldWholeSites {
    $v = Read-JuicerReg $script:ShieldKey 'SitiosEnteros'
    $list = @(if ($v) { $v.Value })
    foreach ($k in @(Get-JuicerShieldPresetsIn @(Get-JuicerShieldBlocked))) { $list += @($script:ShieldPresets[$k].Domains) }
    $list | Where-Object { $_ } | Select-Object -Unique
}

# What the list holds, said briefly: the presets in it whole; the other sites
# without their www, nor the names that hang from one closed whole; and,
# apart, the domains that came with the strict level (WithLevel), which nobody
# typed.
function Get-JuicerShieldBlockedSummary {
    $list = @(Get-JuicerShieldBlocked)
    $set = ConvertTo-JuicerShieldSet $list
    $presets = @(Get-JuicerShieldPresetsIn $list)
    $covered = @{}
    foreach ($k in $presets) { foreach ($x in $script:ShieldPresets[$k].Hosts) { $covered[$x] = $true } }
    $level = @(if ((Get-JuicerShieldLevel) -ge 2) {
            foreach ($k in $script:ShieldPresets.Keys) {
                if ($presets -notcontains $k) { $script:ShieldPresets[$k].AtStrict | Where-Object { $_ -and $set.ContainsKey($_) } }
            }
        })
    $whole = ConvertTo-JuicerShieldSet (@(Get-JuicerShieldWholeSites | Where-Object { $set.ContainsKey($_) }) + $level)
    $came = ConvertTo-JuicerShieldSet $level
    $sites = @($list | Where-Object { -not $covered.ContainsKey($_) } | ForEach-Object { $_ -replace '^www\.', '' } | Select-Object -Unique |
            Where-Object { -not $came.ContainsKey($_) -and ($whole.ContainsKey($_) -or -not (Test-JuicerShieldUnder $_ $whole)) })
    @{ Presets = $presets; Sites = $sites; WithLevel = $level; Count = $list.Count }
}

# The presets for the window's and the console's list: @{ Id; Title; Cost; Strong; More; Done }.
# More: the ones for «Más sitios…», without a button of their own.
function Get-JuicerShieldPresets {
    $done = @((Get-JuicerShieldBlockedSummary).Presets)
    foreach ($k in $script:ShieldPresets.Keys) {
        $p = $script:ShieldPresets[$k]
        @{ Id = $k; Title = $p.Title; Cost = [string]$p.Cost; Strong = [bool]$p.Strong; More = [bool]$p.Cost; Done = ($done -contains $k) }
    }
}

# The domain to close whole for a site as typed: the name itself, with whatever
# hangs from it. Null when only the name and its www are to be blocked: for the
# endings under which others register their sites («com.es») and for the domains
# that hold up too much else, since this is for good.
function Get-JuicerShieldSiteDomain {
    param([string]$Site)
    $name = @(ConvertTo-JuicerBlockHosts $Site)[0]
    if (-not $name -or $script:ShieldBroadSites -contains $name) { return $null }
    $labels = @($name.Split('.'))
    if ($labels.Count -eq 2 -and $labels[1].Length -eq 2 -and $script:ShieldSuffixLabels -contains $labels[0]) { return $null }
    $name
}

# The sites blocked by hand, before the browsers closed them whole, that could
# be closed whole now. They stay as they were until their owner says so: they
# were told that only the name and its www were blocked.
function Get-JuicerShieldNarrowSites {
    $whole = ConvertTo-JuicerShieldSet @(Get-JuicerShieldWholeSites)
    $sum = Get-JuicerShieldBlockedSummary
    foreach ($s in @($sum.WithLevel) + @($sum.Sites)) {
        if ($s -and -not (Test-JuicerShieldUnder $s $whole) -and (Get-JuicerShieldSiteDomain $s)) { $s }
    }
}

# «ejemplo.com», «.uno.com y .dos.com»: a list as it is read aloud.
function Join-JuicerShieldNames {
    param([string[]]$Names)
    $n = @($Names)
    if ($n.Count -lt 2) { return [string]$n[0] }
    (@($n | Select-Object -First ($n.Count - 1)) -join ', ') + " y $($n[-1])"
}

# The question for those: what closing them whole blocks.
function Get-JuicerShieldWholeNotice {
    param([string[]]$Sites = @(Get-JuicerShieldNarrowSites))
    if (@($Sites).Count -eq 0) { return '' }
    "En Chrome, Edge, Brave y Firefox se bloquearán también todas las direcciones que terminan en $(Join-JuicerShieldNames @($Sites | ForEach-Object { ".$_" })). Es para siempre."
}

# What blocking these sites closes, and what is lost with them, for the
# question of the window and the console. The hosts file takes names one by
# one; the four browsers with rules of ours close the whole site. Empty for X,
# Reddit and Tumblr, whose names say it all, and for what is not a site.
function Get-JuicerShieldBlockNotice {
    param([string[]]$Sites)
    $costs = @()
    $names = @()
    $whole = @()
    $other = @()
    foreach ($s in @($Sites | Where-Object { $_ })) {
        $site = $s.Trim()
        $preset = @($script:ShieldPresets.Keys | Where-Object { $_ -eq $site })
        if ($preset.Count -gt 0) {
            $cost = [string]$script:ShieldPresets[$preset[0]].Cost
            if ($cost) { $costs += $cost }
            continue
        }
        $mine = @(ConvertTo-JuicerBlockHosts $site)
        if ($mine.Count -eq 0) { continue }
        $names += $mine
        $domain = Get-JuicerShieldSiteDomain $site
        if ($domain) { $whole += $domain }
        # The mobile address alone leaves the rest of the site open.
        if ($mine[0] -like 'm.*') { $other += $mine[0].Substring(2) } elseif (-not $domain) { $other += "m.$($mine[0])" }
    }
    $names = @($names | Select-Object -Unique)
    $whole = @($whole | Select-Object -Unique)
    $text = @($costs | Select-Object -Unique)
    if ($names.Count -gt 0) {
        $text += "Se bloquean $(Join-JuicerShieldNames $names)."
        if ($whole.Count -gt 0) {
            $what = if ($whole.Count -gt 1) { 'esos sitios enteros' } elseif ($other.Count -gt 0) { "$($whole[0]) entero" } else { 'el sitio entero' }
            $like = if ($whole[0] -like 'm.*') { '' } else { ", como m.$($whole[0])" }
            $text += "En Chrome, Edge, Brave y Firefox se bloquea$(if ($whole.Count -gt 1) { 'n' }) ${what}: también todas las direcciones que terminan en $(Join-JuicerShieldNames @($whole | ForEach-Object { ".$_" }))$like. En otros programas, sólo esos nombres."
        }
        if ($other.Count -gt 0) { $text += "Si la web usa otras direcciones, como $($other[0]), añádelas también." }
        $text += 'Es para siempre.'
    }
    $text -join ' '
}

# A site as typed or pasted (a name, an address, a link) into the names the
# hosts file needs: the site and its www, in ASCII. Nothing for what is not
# the name of a site.
function ConvertTo-JuicerBlockHosts {
    param([string]$Site)
    $s = ([string]$Site).Trim().ToLowerInvariant()
    $s = $s -replace '^[a-z][a-z0-9+.-]*://', ''
    $s = @($s -split '[/?#\\]')[0]
    $s = $s -replace '^[^@]*@', '' -replace ':\d*$', ''
    $s = $s.TrimEnd('.')
    if ($s.StartsWith('*.')) { $s = $s.Substring(2) }
    if (-not $s) { return }
    try { $s = (New-Object Globalization.IdnMapping).GetAscii($s) } catch { return }
    if ($s -notmatch '^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$') { return }
    $base = $s -replace '^www\.', ''
    $base
    "www.$base"
}

# Adds names to the hosts' list and domains to the browsers' one, and says
# which were new: @{ Names; Domains }. It writes the lists; putting them in
# place is Repair-JuicerShield's.
function Add-JuicerShieldNames {
    param([string[]]$Names = @(), [string[]]$Domains = @())
    $have = @(Get-JuicerShieldBlocked)
    $set = ConvertTo-JuicerShieldSet $have
    $new = @($Names | Where-Object { $_ -and -not $set.ContainsKey($_) } | Select-Object -Unique)
    $whole = @(Get-JuicerShieldWholeSites)
    $closed = ConvertTo-JuicerShieldSet $whole
    $wider = @()
    foreach ($d in $Domains) { if ($d -and -not (Test-JuicerShieldUnder $d $closed)) { $wider += $d; $closed[$d] = $true } }
    $all = @(@($have) + @($new) | Sort-Object -Unique)
    if ($all.Count -gt 3000) { throw 'La lista ya es muy larga: el filtro ya bloquea las webs para adultos sin ponerlas aquí.' }
    if ($new.Count -gt 0) {
        Write-JuicerReg $script:ShieldKey 'Bloqueadas' 'MultiString' $all
        Write-JuicerLog ('Protección: bloqueadas para siempre ' + ($new -join ', '))
    }
    if ($wider.Count -gt 0) {
        Write-JuicerReg $script:ShieldKey 'SitiosEnteros' 'MultiString' @(@($whole) + @($wider) | Sort-Object -Unique)
        Write-JuicerLog ('Protección: bloqueadas enteras en los navegadores ' + ($wider -join ', '))
    }
    @{ Names = $new; Domains = $wider }
}

# Adds sites to what the protection blocks, for good: there is no function
# that takes one off. The presets by name bring every name they use. Returns
# the names added; for a site that was already there and is now closed whole
# too, «*.ejemplo.com».
function Add-JuicerShieldBlock {
    param([Parameter(Mandatory)][string[]]$Sites)
    if (-not (Test-JuicerShield)) { throw 'La protección contra contenido adulto no está activada.' }
    $names = @()
    $domains = @()
    $bad = @()
    foreach ($s in @($Sites | Where-Object { $_ -and $_.Trim() })) {
        $preset = @($script:ShieldPresets.Keys | Where-Object { $_ -eq $s.Trim() })
        if ($preset.Count -gt 0) {
            $names += @($script:ShieldPresets[$preset[0]].Hosts)
            $domains += @($script:ShieldPresets[$preset[0]].Domains)
            continue
        }
        $typed = @(ConvertTo-JuicerBlockHosts $s)
        if ($typed.Count -eq 0) { $bad += $s.Trim(); continue }
        $names += $typed
        $domains += @(Get-JuicerShieldSiteDomain $s | Where-Object { $_ })
    }
    if ($bad.Count -gt 0) { throw ('No parece una web: ' + ($bad -join ', ') + '. Escríbela como ejemplo.com.') }
    $added = Add-JuicerShieldNames $names $domains
    if ($added.Names.Count -eq 0 -and $added.Domains.Count -eq 0) { return }
    [void](Repair-JuicerShield)
    if ($added.Names.Count -gt 0) { $added.Names } else { $added.Domains | ForEach-Object { "*.$_" } }
}

# «Bloquear también el resto de direcciones de estos sitios»: the ones blocked
# by hand with an earlier version, whole from now on, for good. Returns the
# domains closed.
function Add-JuicerShieldWholeSites {
    param([string[]]$Sites = @(Get-JuicerShieldNarrowSites))
    if (-not (Test-JuicerShield)) { throw 'La protección contra contenido adulto no está activada.' }
    $added = Add-JuicerShieldNames @() @($Sites | ForEach-Object { Get-JuicerShieldSiteDomain $_ } | Where-Object { $_ })
    if ($added.Domains.Count -eq 0) { return }
    [void](Repair-JuicerShield)
    $added.Domains
}

# --- Whole sites, in the browsers -------------------------------------------------------
#
# The hosts file has no wildcards; these lists do. A bare domain in Chrome,
# Edge and Brave takes in its subdomains
# (https://support.google.com/chrome/a/answer/9942583), and *://*.dominio/* in
# Firefox (https://firefox-admin-docs.mozilla.org/reference/policies/websitefilter/).
# They stop visits, not what another page loads from there: the hosts lines
# stay. The lists may be a company's as well: only what is missing is added, in
# free numbers, and nobody's entry is touched.

# Each browser's list: @{ Name; Path; Want; Have (number -> entry); Missing; Foreign }.
# Foreign: Firefox has its whole WebsiteFilter in one value, somebody else's, which it cannot
# have together with a list.
function Get-JuicerShieldUrlLists {
    $domains = @(Get-JuicerShieldWholeSites)
    $lists = @($script:ShieldBrowsers | ForEach-Object { @{ Name = $_.Name; Path = "$($_.Path)\URLBlocklist"; Want = $domains; Foreign = $false } })
    $lists += @{
        Name = 'Firefox'; Path = "$($script:ShieldFirefox)\WebsiteFilter\Block"; Want = @($domains | ForEach-Object { "*://*.$_/*" })
        Foreign = [bool](Read-JuicerReg $script:ShieldFirefox 'WebsiteFilter')
    }
    foreach ($l in $lists) {
        $l.Have = @{}
        $names = Get-JuicerRegValueNames $l.Path
        foreach ($n in $names) { $l.Have[[string]$n] = Get-JuicerRegString (Read-JuicerReg $l.Path $n) }
        $entries = ConvertTo-JuicerShieldSet @($l.Have.Values)
        $l.Missing = @($l.Want | Where-Object { -not $entries.ContainsKey($_) })
        $l
    }
}

function Repair-JuicerShieldUrlRules {
    # The domains of a preset blocked before there were lists: noted, so that they never depend on
    # which names that preset has in a later version.
    $whole = @(Get-JuicerShieldWholeSites | Sort-Object -Unique)
    $saved = Read-JuicerReg $script:ShieldKey 'SitiosEnteros'
    $noted = ConvertTo-JuicerShieldSet @(if ($saved) { $saved.Value })
    if (@($whole | Where-Object { -not $noted.ContainsKey($_) }).Count -gt 0) { Write-JuicerReg $script:ShieldKey 'SitiosEnteros' 'MultiString' $whole }
    foreach ($l in @(Get-JuicerShieldUrlLists)) {
        if ($l.Foreign -or $l.Missing.Count -eq 0) { continue }
        try {
            $write = @($l.Missing)
            $used = $l.Have
            $room = $script:ShieldUrlMax - $used.Count
            # Full: nothing to do on every round. The check says so, and the hosts file has their names.
            if ($room -le 0) { continue }
            # Firefox seems to take the values for a list only when the first one Windows hands over is
            # «1», and one written again goes last. So when «1» is the one missing and there is nothing
            # there but ours, all of it anew and in order.
            if ($l.Name -eq 'Firefox' -and $used.Count -gt 0 -and -not $used.ContainsKey('1')) {
                $mine = ConvertTo-JuicerShieldSet $l.Want
                if (@($used.Values | Where-Object { -not $mine.ContainsKey($_) }).Count -eq 0) {
                    foreach ($n in @($used.Keys)) { Remove-JuicerReg $l.Path $n }
                    $write = @($l.Want)
                    $used = @{}
                    $room = $script:ShieldUrlMax
                }
            }
            if ($write.Count -gt $room) {
                Write-JuicerLog "Protección: en la lista de sitios de $($l.Name) no caben todos; $($write.Count - $room) se quedan sólo en el archivo hosts"
                $write = @($write | Select-Object -First $room)
            }
            $n = 0
            foreach ($entry in $write) {
                do { $n++ } while ($used.ContainsKey([string]$n))
                Write-JuicerReg $l.Path ([string]$n) 'String' $entry
            }
            "$($l.Name): sitios bloqueados enteros"
        } catch {
            Write-JuicerLog "Protección: no se pudo poner la lista de sitios de $($l.Name): $_"
        }
    }
}

# --- Putting it in place ----------------------------------------------------------------

# The filtered DNS on every adapter, and only where it is not.
function Repair-JuicerShieldDns {
    param([int]$Level = (Get-JuicerShieldLevel))
    $b = Get-JuicerBackend
    $key = Select-JuicerShieldDns $Level
    $dns = $script:ShieldDns[$key]
    $was = Read-JuicerReg $script:ShieldKey 'Dns'
    if (-not $was -or [string]$was.Value -ne $key) { Write-JuicerReg $script:ShieldKey 'Dns' 'String' $key }
    foreach ($a in (Get-JuicerShieldAdapters)) {
        $has = Get-JuicerDnsServers $a.Guid
        $v6 = $a.Ipv6 -ne $false
        if ((Test-JuicerIpListEqual $has.V4 $dns.V4) -and (-not $v6 -or (Test-JuicerIpListEqual $has.V6 $dns.V6))) { continue }
        try {
            & $b.DnsSet $a.Guid $dns.V4 $(if ($v6) { $dns.V6 } else { @() })
        } catch {
            # An adapter that will not take the IPv6 ones gets the IPv4 ones.
            try { & $b.DnsSet $a.Guid $dns.V4 @() } catch { Write-JuicerLog "Protección: no se pudo poner el DNS en $($a.Name): $_"; continue }
        }
        "DNS filtrado ($($dns.Title)) en $($a.Name)"
    }
}

# Every part in place; what already is stays as it is, so the task costs
# nothing when nothing changed. Returns what it had to put back, in words.
# One part that fails does not take the others with it.
function Repair-JuicerShield {
    if (-not (Test-JuicerShield)) { return }
    $b = Get-JuicerBackend
    $level = Get-JuicerShieldLevel
    $fixed = New-Object System.Collections.ArrayList
    try { foreach ($x in @(Repair-JuicerShieldDns $level)) { [void]$fixed.Add($x) } } catch { Write-JuicerLog "Protección: DNS: $_" }
    # After the DNS: closing the old filter's address first would leave a
    # moment with none.
    if ($b.FwRules) {
        try { foreach ($x in @(Repair-JuicerShieldFirewall $level)) { [void]$fixed.Add($x) } } catch { Write-JuicerLog "Protección: cortafuegos: $_" }
    }
    $policies = 0
    foreach ($p in @(Get-JuicerShieldPolicies $level) + @(Get-JuicerShieldUserPolicies)) {
        try {
            if (Test-JuicerAction $p) { continue }
            Invoke-JuicerAction $p @{}
            [void]$fixed.Add($p.Label)
            $policies++
        } catch {
            Write-JuicerLog "Protección: no se pudo poner «$($p.Label)»: $_"
        }
    }
    try { foreach ($x in @(Repair-JuicerShieldUrlRules)) { [void]$fixed.Add($x); $policies++ } } catch { Write-JuicerLog "Protección: listas de sitios: $_" }
    foreach ($k in $script:ShieldBraveIgnored) {
        if (Read-JuicerReg 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' $k) { Remove-JuicerReg 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' $k; $policies++ }
    }
    if ($policies -gt 0) {
        # When the browsers' rules last changed: one open since before has
        # not got them yet.
        Write-JuicerReg $script:ShieldKey 'Navegadores' 'String' ((Get-Date).ToString('s', [Globalization.CultureInfo]::InvariantCulture))
        if ($b.PolicyRefresh) { try { & $b.PolicyRefresh } catch { Write-JuicerLog "Protección: no se pudo avisar a los navegadores: $_" } }
    }
    if ($b.HostsRead) {
        try { foreach ($x in @(Repair-JuicerShieldHosts)) { [void]$fixed.Add($x) } } catch { Write-JuicerLog "Protección: archivo hosts: $_" }
    }
    if ($b.Name -eq 'Windows') {
        try {
            $v = Read-JuicerReg $script:ShieldKey 'Tarea'
            if (-not (Test-JuicerShieldTask) -or -not $v -or [int]$v.Value -lt $script:ShieldTaskVersion) {
                Register-JuicerShieldTask
                Write-JuicerReg $script:ShieldKey 'Tarea' 'DWord' $script:ShieldTaskVersion
                [void]$fixed.Add('La tarea que la mantiene')
            }
        } catch {
            Write-JuicerLog "Protección: no se pudo crear su tarea: $_"
        }
    }
    $list = @($fixed | Select-Object -Unique)
    if ($list.Count -gt 0) {
        # Whatever was looked up before the filter is still in Windows' cache.
        if ($b.DnsFlush) { try { & $b.DnsFlush } catch { Write-JuicerLog "Protección: no se pudo vaciar la caché de DNS: $_" } }
        Write-JuicerLog ('Protección puesta al día: ' + ($list -join '; '))
    }
    $list
}

# What its task runs (-ProteccionAdultos Mantener). Windows drops the notices
# that arrive while it is running (Queue instead of IgnoreNew would never end:
# its own firewall writes are one of them), so a second network that connects
# meanwhile waited for the next round, 15 minutes later. It looks again itself:
# after putting something back, or if the adapters are not the ones there were
# when it began. Three times at most, whatever keeps changing.
function Invoke-JuicerShieldUpkeep {
    if (-not (Test-JuicerShield)) { return }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $adapters = {
        try { @(Get-JuicerShieldAdapters | ForEach-Object { [string]$_.Guid } | Sort-Object) -join ',' } catch { Write-JuicerLog "Protección: sin la lista de adaptadores: $_"; '' }
    }
    $all = @()
    for ($round = 1; $round -le 3; $round++) {
        $before = & $adapters
        $fixed = @(Repair-JuicerShield)
        $all += $fixed
        if ($fixed.Count -eq 0 -and (& $adapters) -eq $before) { break }
        if ($round -lt 3) { Wait-JuicerShieldPause 2 }
    }
    if ($all.Count -gt 0) { Write-JuicerLog ('Protección: la revisión ha tardado {0} s' -f [Math]::Round($watch.Elapsed.TotalSeconds, 1)) }
    $all | Select-Object -Unique
}

# --- Checking that it works ------------------------------------------------------------

# Whether the protection actually filters on this PC, as a list of
# @{ Ok; Title; Detail; Key }: Ok is $true, $false (that is why it fails) or $null
# (could not tell). It looks at the way traffic really leaves, asks Windows for
# a name every filter blocks (Key 'Prueba') and for Google's (Key 'Busqueda'),
# compares the lists of blocked sites, and lists the browsers opened before the
# rules. What the list says as a whole is Get-JuicerShieldVerdict's to tell.
function Get-JuicerShieldCheck {
    $b = Get-JuicerBackend
    $out = New-Object System.Collections.ArrayList
    $add = { param($Ok, $Title, $Detail = '', $Key = '') [void]$out.Add(@{ Ok = $Ok; Title = $Title; Detail = $Detail; Key = $Key }) }
    if (-not (Test-JuicerShield)) {
        & $add $false 'La protección no está activada' 'Actívala primero.'
        return $out.ToArray()
    }
    $filters = @($script:ShieldDns.Values | ForEach-Object { @($_.V4) + @($_.V6) })

    $route = $null
    if ($b.DnsRoute) { try { $route = & $b.DnsRoute } catch { Write-JuicerLog "Protección: sin la ruta de salida: $_" } }
    if (-not $route) {
        & $add $null 'Sin conexión a internet ahora mismo' 'Conéctate y vuelve a comprobarlo.'
    } else {
        # IPv6 can leave by another adapter: a VPN that only takes IPv4, or the other way round.
        $ways = @(@{ Route = $route; By = 'Tu conexión' })
        if ($route.Ipv6) { $ways += @{ Route = $route.Ipv6; By = 'Tu conexión por IPv6' } }
        foreach ($way in $ways) {
            $via = $way.Route
            $servers = @($via.Servers | Where-Object { $_ })
            $other = @($servers | Where-Object { $ip = $_; @($filters | Where-Object { Test-JuicerIpListEqual @($ip) @($_) }).Count -eq 0 })
            if ($servers.Count -gt 0 -and $other.Count -eq 0) {
                & $add $true "$($way.By) ($($via.Name)) usa el DNS filtrado"
            } elseif ($via.Virtual) {
                $dns = if ($other.Count -gt 0) { $other -join ', ' } else { 'su propio DNS' }
                $desc = if ($via.Description) { " ($($via.Description))" } else { '' }
                & $add $false "$($way.By) sale por «$($via.Name)», un adaptador virtual sin el DNS filtrado" "Es una VPN o un adaptador de Hyper-V$desc, y usa $dns. Mientras salgas por ahí, nada se filtra. Desconecta la VPN, o, si es Hyper-V, quita el conmutador virtual externo."
            } else {
                & $add $false "$($way.By) ($($via.Name)) no usa el DNS filtrado" ('Usa ' + $(if ($other.Count -gt 0) { $other -join ', ' } else { 'uno que no se pudo leer' }) + '. La tarea de la protección lo corrige sola; si vuelve a pasar, otro programa está cambiando el DNS.')
            }
        }
    }

    if ($b.ResolveName) {
        $probe = $script:ShieldProbeName
        $filter = $script:ShieldDns[(Select-JuicerShieldDns)].V4[0]
        $viaFilter = & $b.ResolveName $probe $filter
        $viaWindows = & $b.ResolveName $probe ''
        $filterBlocks = @($viaFilter.Ips | Where-Object { Test-JuicerPublicIp $_ }).Count -eq 0
        $leak = @($viaWindows.Ips | Where-Object { (Test-JuicerPublicIp $_) -and @($viaFilter.Ips) -notcontains $_ })
        # «No such name» is how the filter blocks; any other error is no answer, and proves nothing.
        $windowsSilent = $viaWindows.Error -and -not $viaWindows.NxDomain
        $filterSilent = $viaFilter.Error -and -not $viaFilter.NxDomain
        if ($leak.Count -gt 0) {
            & $add $false "Windows todavía abre $probe ($($leak -join ', '))" 'El DNS de esta conexión no es el filtrado (mira el punto anterior), o algo responde por él.' 'Prueba'
        } elseif ($windowsSilent -or $filterSilent) {
            $why = if ($windowsSilent -and $filterSilent) { 'Puede que ahora no haya conexión.' }
            elseif ($filterSilent) { 'El servidor del filtro no ha contestado.' } else { 'Windows no ha tenido respuesta de su DNS.' }
            & $add $null 'No se pudo hacer la prueba con una web para adultos' $why 'Prueba'
        } elseif (-not $filterBlocks) {
            & $add $null "El filtro no bloqueó $probe en esta prueba" 'No se puede saber si filtra: vuelve a comprobarlo en unos minutos.' 'Prueba'
        } else {
            & $add $true "Prueba real: $probe está bloqueada en este PC" '' 'Prueba'
        }

        # Whether Google's SafeSearch comes from the DNS, for every browser, or only from the rules of
        # Chrome, Edge and Brave: https://support.google.com/websearch/answer/186669
        # It is said, not judged: the rules are there either way.
        $web = @((& $b.ResolveName 'www.google.com' '').Ips | Where-Object { Test-JuicerPublicIp $_ })
        $safeWeb = @(if ($web.Count -gt 0) { (& $b.ResolveName 'forcesafesearch.google.com' '').Ips | Where-Object { Test-JuicerPublicIp $_ } })
        if ($web.Count -eq 0 -or $safeWeb.Count -eq 0) {
            & $add $null 'No se ha podido comprobar la búsqueda segura de Google' 'Windows no ha tenido respuesta de su DNS.' 'Busqueda'
        } elseif (@($web | Where-Object { $safeWeb -notcontains $_ }).Count -eq 0) {
            & $add $true 'La búsqueda segura de Google la pone el DNS en todos los navegadores' '' 'Busqueda'
        } else {
            & $add $null 'Google no sale con su búsqueda segura por el DNS' 'En Chrome, Edge y Brave la obliga su regla; en otros navegadores, ahora mismo no.' 'Busqueda'
        }
    }

    if ($b.HostsRead) {
        $hosts = [string](& $b.HostsRead)
        $safe = @(([regex]::Matches($hosts, '(?m)^[ \t]*(\S+)[ \t]+search\.brave\.com[ \t]*\r?$')) | ForEach-Object { $_.Groups[1].Value })
        if (@($safe | Where-Object { Test-JuicerPublicIp $_ }).Count -gt 0) {
            & $add $true 'Brave Search, con su búsqueda segura obligatoria'
        } elseif ($safe.Count -gt 0) {
            & $add $null 'Brave Search está bloqueado por ahora' 'Todavía no se ha podido averiguar la dirección de su búsqueda segura, así que Brave Search está bloqueado. Se vuelve a intentar solo en unos minutos; mientras, en Brave puedes elegir Google como buscador (Configuración, Motor de búsqueda).'
        }
    }

    # What the browsers' rules cannot do because somebody else's are there, and the sites that have gone
    # from their lists.
    if ((Get-JuicerShieldLevel) -ge 2) {
        foreach ($w in $script:ShieldBrowsers) {
            $proxy = Get-JuicerRegString (Read-JuicerReg $w.Path 'ProxySettings')
            if (-not $proxy -or ($proxy -replace '\s', '') -eq $script:ShieldNoProxy) { continue }
            & $add $null "$($w.Name) tiene un proxy puesto por otra directiva" 'Quizá sea de tu empresa. No se ha tocado, y con él la protección puede no aplicarse en ese navegador.'
        }
    }
    $lost = @()
    foreach ($l in @(Get-JuicerShieldUrlLists)) {
        if ($l.Want.Count -eq 0) { continue }
        if ($l.Foreign) {
            & $add $null "$($l.Name) ya tiene una lista de webs puesta por otra directiva" "Quizá sea de tu empresa. No se ha tocado: en $($l.Name) los sitios que has bloqueado se cierran por sus nombres, no enteros."
        } elseif ($l.Missing.Count -gt 0 -and $l.Have.Count -ge $script:ShieldUrlMax) {
            & $add $null "La lista de webs bloqueadas de $($l.Name) está llena" 'No admite más. Los sitios que no caben se cierran por sus nombres, no enteros.'
        } elseif ($l.Missing.Count -gt 0) {
            $lost += $l.Name
        }
    }
    if ($lost.Count -gt 0) { & $add $false "En $(Join-JuicerShieldNames $lost) falta alguno de los sitios que bloqueaste enteros" 'La tarea de la protección lo vuelve a poner sola en unos minutos.' }

    if ($b.Browsers) {
        $mark = Read-JuicerReg $script:ShieldKey 'Navegadores'
        if (-not $mark) { $mark = Read-JuicerReg $script:ShieldKey 'Desde' }
        $since = [datetime]::MinValue
        if ($mark) { [void][datetime]::TryParse([string]$mark.Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$since) }
        $names = @{ brave = 'Brave'; chrome = 'Chrome'; msedge = 'Edge'; firefox = 'Firefox' }
        $stale = @(& $b.Browsers | Where-Object { $_.Started -and $_.Started -lt $since } | ForEach-Object { $names[[string]$_.Name] })
        if ($stale.Count -gt 0) {
            $tip = if (@($stale | Where-Object { $_ -ne 'Firefox' }).Count -gt 0) { ' Cerrar la ventana no basta: siguen abiertos en segundo plano. Usa el icono junto al reloj, «Salir», o reinicia el PC.' } else { '' }
            & $add $false "$($stale -join ', ') está abierto desde antes de la protección" "Todavía usa las respuestas de DNS y las reglas de antes, así que puede seguir cargando webs bloqueadas.$tip"
        } else {
            & $add $true 'Ningún navegador abierto desde antes de la protección'
        }
    }

    # Said, not judged: the rules inside each browser are written for the ones Win Juicer knows.
    $bare = @(Get-JuicerShieldOtherBrowsers)
    if ($bare.Count -gt 0) {
        $list = $bare -join ' y '
        & $add $null "$list, sin las reglas de navegador de Win Juicer" ('Win Juicer no pone reglas propias dentro. El filtro del DNS y el cortafuegos sí ' + $(if ($bare.Count -gt 1) { 'les afectan' } else { 'le afectan' }) + '. No actives en su configuración el «DNS seguro».')
    }
    $out.ToArray()
}

# What the check says as a whole, for the window, the console and the exit code alike:
# @{ Ok; Title; End }. One point wrong is a no. It works only if the real test came back blocked:
# without an answer nothing has been proven, however quiet the rest of the list is.
function Get-JuicerShieldVerdict {
    param([object[]]$Checks)
    # What Get-JuicerShieldGaps found is advice about this PC, not a fault of the protection.
    $list = @($Checks | Where-Object { $_ -and $_.Key -ne 'Abierto' })
    $bad = @($list | Where-Object { $_.Ok -eq $false }).Count
    if ($bad -gt 0) {
        return @{ Ok = $false; Title = "La protección tiene $(Format-JuicerCount $bad 'problema')"; End = 'Corrige lo que sale mal y vuelve a comprobarlo.' }
    }
    if (@($list | Where-Object { $_.Key -eq 'Prueba' -and $_.Ok -eq $true }).Count -gt 0) {
        return @{ Ok = $true; Title = 'La protección funciona'; End = 'Si aun así una web carga, cierra el navegador del todo y vuelve a abrirlo.' }
    }
    @{ Ok = $null; Title = 'No se ha podido comprobar si la protección funciona'; End = 'La protección sigue puesta. Vuelve a comprobarlo en unos minutos.' }
}

# Installed browsers that get no rules of their own: Opera, Opera GX and Vivaldi.
function Get-JuicerShieldOtherBrowsers {
    $found = @(foreach ($n in @(Get-JuicerInstalledPrograms)) {
            if ($n -match '^Opera GX\b') { 'Opera GX' }
            elseif ($n -match '^Opera( Stable| beta| developer)?( \d|$)') { 'Opera' }
            elseif ($n -match '^Vivaldi\b') { 'Vivaldi' }
        })
    $found | Sort-Object -Unique
}

# Consumer VPNs, by the start of the name they install with. Not the ones that
# are usually for work (WireGuard, OpenVPN, Tailscale, FortiClient, Cisco,
# GlobalProtect).
$script:ShieldVpnNames = [ordered]@{
    'Proton VPN' = 'Proton ?VPN'; 'NordVPN' = 'NordVPN'; 'ExpressVPN' = 'ExpressVPN'; 'Surfshark' = 'Surfshark'; 'CyberGhost' = 'CyberGhost'
    'Windscribe' = 'Windscribe'; 'TunnelBear' = 'TunnelBear'; 'Mullvad VPN' = 'Mullvad VPN'; 'Private Internet Access' = 'Private Internet Access'
    'Hotspot Shield' = 'Hotspot Shield'; 'hide.me' = 'hide\.me'; 'Cloudflare WARP' = 'Cloudflare WARP'; 'Urban VPN' = 'Urban VPN'; 'Psiphon' = 'Psiphon3?'
    'Lantern' = 'Lantern'; 'IPVanish' = 'IPVanish'; 'Betternet' = 'Betternet'; 'PrivadoVPN' = 'PrivadoVPN'
}

# What is already on this PC that can go around the protection, each with how
# to close it: items like the check's, with Key 'Abierto' and Ok always null.
# Only when somebody presses «Comprobar», under «Lo que hemos encontrado
# abierto en este PC», and after its points: the verdict takes no notice of
# them. It is written down nowhere, not in the log either. Nothing found,
# nothing returned. Tweak: the entry of the catalogue that turns it off.
# (The browsers without rules of ours are already in the check.)
function Get-JuicerShieldGaps {
    param([hashtable]$Accounts = (Get-JuicerShieldAccounts))
    $out = @()
    $add = { param($Title, $Detail, $Tweak = '') @{ Ok = $null; Title = $Title; Detail = $Detail; Key = 'Abierto'; Tweak = $Tweak } }
    $programs = @(Get-JuicerInstalledPrograms)
    foreach ($title in $script:ShieldVpnNames.Keys) {
        # The whole name, and a version at most: «Lantern Quest» is a game.
        $like = "^$($script:ShieldVpnNames[$title])( VPN)?( for Windows)?( v?\d[\d.]*| \(.*\))*$"
        if (@($programs | Where-Object { $_.Trim() -match $like }).Count -eq 0) { continue }
        $out += & $add "Tienes instalado $title" 'Una VPN puede saltarse el filtro. Si no la necesitas, desinstálala ahora, en un momento tranquilo. Si es la del trabajo, déjala.'
    }
    $b = Get-JuicerBackend
    $inside = @(
        @{ Feature = 'Containers-DisposableClientVM'; Title = 'el espacio aislado de Windows (Sandbox)'; Tweak = 'comp.sandbox' }
        @{ Feature = 'Microsoft-Windows-Subsystem-Linux'; Title = 'el Linux de Windows (WSL)'; Tweak = 'comp.wsl' }
        @{ Feature = 'Microsoft-Hyper-V-All'; Title = 'Hyper-V, las máquinas virtuales de Windows'; Tweak = 'comp.hyperv' }
    )
    foreach ($f in $inside) {
        $on = $null
        try { $on = & $b.FeatRead $f.Feature } catch { Write-Verbose "Sin leer $($f.Feature): $_" }
        if ($on -and $on.Enabled) { $out += & $add "Tienes activado $($f.Title)" 'Lo que se abre dentro puede no pasar por el filtro. Si no lo usas, desactívalo.' $f.Tweak }
    }
    if ($Accounts.IsAdmin) { $out += & $add $Accounts.Note 'En «Necesito ayuda ahora» tienes cómo hacer que alguien de confianza guarde la contraseña.' }
    if ($out.Count -gt 0) { $out += & $add 'Un programa que no se instala no aparece aquí' '' }
    $out
}

# --- Before turning it on -----------------------------------------------------------------
#
# It cannot be undone, and it changes which DNS this PC may use: on a network
# that only lets its own out, no page opens any more. So window, console and
# command line look first, before the question, and only then: never on the
# task's rounds. It reads and asks; it changes nothing.

# @{ Stop; Items }: Items, what to say before the confirmation, each @{ Key; Text }
# (none: nothing to say). Stop: not here; the button that goes on is not the
# default one, and the command line leaves without turning it on, -Si included.
function Get-JuicerShieldPreflight {
    param([ValidateSet(1, 2)][int]$Level = 2)
    $b = Get-JuicerBackend
    $items = @()
    $stop = $false
    try {
        $up = $false
        foreach ($k in $script:ShieldLevels[$Level].Dns) { if (Test-JuicerShieldDnsUp $k) { $up = $true; break } }
        if (-not $up) {
            # The name Windows itself asks for to know whether there is internet.
            $r = & $b.ResolveName 'www.msftconnecttest.com' ''
            if (@($r.Ips | Where-Object { Test-JuicerPublicIp $_ }).Count -gt 0) {
                $stop = $true
                $go = if (Test-JuicerShield) { 'Si pasas a la estricta aquí' } else { 'Si la activas aquí' }
                $items += @{ Key = 'Red'; Text = "Esta red no deja salir al DNS del filtro. $go, en esta red puede que no se abra ninguna web, y no se puede deshacer desde Win Juicer. Prueba en otra red." }
            } else {
                $items += @{ Key = 'SinConexion'; Text = 'No hay conexión: no se puede comprobar si esta red deja usar el filtro.' }
            }
        }
    } catch {
        Write-JuicerLog "Protección: sin la comprobación de antes de activar: $_"
        $items += @{ Key = 'SinComprobar'; Text = 'No se ha podido comprobar si esta red deja usar el filtro.' }
    }
    try {
        $route = & $b.DnsRoute
        if ($route -and $route.Virtual) {
            $what = "Ahora sales a internet por «$($route.Name)», una conexión virtual: una VPN, Hyper-V o la conexión con usuario y contraseña de algunos operadores. El filtro no se pone en ella. "
            $what += if ($Level -ge 2) { 'Con la estricta puede que, mientras salgas por ahí, no se abra ninguna web, y no se puede deshacer desde Win Juicer.' } else { 'Mientras salgas por ahí puede que no se filtre nada.' }
            $items += @{ Key = 'Virtual'; Text = $what }
        }
    } catch {
        Write-JuicerLog "Protección: sin la ruta de salida: $_"
        $items += @{ Key = 'SinRuta'; Text = 'No se ha podido comprobar por dónde sales a internet. Si usas una VPN o Hyper-V, el filtro puede no llegar ahí.' }
    }
    try {
        if (& $b.DomainJoined) { $items += @{ Key = 'Empresa'; Text = 'Este PC parece de una empresa: habla antes con quien lo lleva. La red del trabajo suele necesitar su propio DNS.' } }
    } catch {
        Write-JuicerLog "Protección: sin saber si el PC es de una empresa: $_"
    }
    @{ Stop = $stop; Items = $items }
}

# The search engines that come with the strict level (AtStrict): for whoever
# turns it on or goes up to it from this version on, who has read it in its
# explanation. Whoever was already there was not told: they have the button.
function Add-JuicerShieldStrictSites {
    foreach ($p in @($script:ShieldPresets.Values | Where-Object { $_.AtStrict })) {
        $under = ConvertTo-JuicerShieldSet $p.AtStrict
        try {
            [void](Add-JuicerShieldNames @($p.Hosts | Where-Object { Test-JuicerShieldUnder $_ $under }) $p.AtStrict)
        } catch {
            Write-JuicerLog "Protección: sin los buscadores de la estricta: $_"
        }
    }
}

# Turns it on, at a level (2, estricta, unless asked otherwise), or raises it:
# the marks first, so that even a start cut halfway is finished by the task or
# the next time Win Juicer opens; then every part. There is no function that
# turns it off or lowers it: that is the point of it.
function Enable-JuicerShield {
    param([ValidateSet(1, 2)][int]$Level = 2)
    if (-not (Test-JuicerShield)) {
        if ($Level -ge 2) { Add-JuicerShieldStrictSites }
        Write-JuicerReg $script:ShieldKey 'Nivel' 'DWord' $Level
        Write-JuicerReg $script:ShieldKey 'Activada' 'DWord' 1
        Write-JuicerReg $script:ShieldKey 'Desde' 'String' ((Get-Date).ToString('s', [Globalization.CultureInfo]::InvariantCulture))
        Write-JuicerLog "Protección contra contenido adulto activada ($($script:ShieldLevels[$Level].Title.ToLowerInvariant()))"
    } elseif ($Level -gt (Get-JuicerShieldLevel)) {
        Add-JuicerShieldStrictSites
        Write-JuicerReg $script:ShieldKey 'Nivel' 'DWord' $Level
        Write-JuicerLog "Protección contra contenido adulto: ahora $($script:ShieldLevels[$Level].Title.ToLowerInvariant())"
    }
    @(Repair-JuicerShield)
}

function Test-JuicerShieldTask {
    if (-not (Test-JuicerWindows)) { return $false }
    $null -ne (Get-ScheduledTask -TaskName $script:ShieldTask -ErrorAction SilentlyContinue)
}

# As SYSTEM, from the copy in Program Files that only an administrator can
# change: at startup, at sign-in, when a network connects (a new Wi-Fi, a
# network reset), as soon as the firewall changes (a rule deleted, turned off
# or edited, the firewall itself turned off) and every 15 minutes, at below
# normal priority (7, the one a task has unless it asks for another).
function Register-JuicerShieldTask {
    $dir = Install-JuicerCopy
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $action = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $dir 'WinJuicer.ps1')`" -ProteccionAdultos Mantener"
    $triggers = @(
        (New-ScheduledTaskTrigger -AtStartup)
        (New-ScheduledTaskTrigger -AtLogOn)
        (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(15) -RepetitionInterval (New-TimeSpan -Minutes 15))
    )
    $events = @(
        @{ Log = 'Microsoft-Windows-NetworkProfile/Operational'; Ids = @(10000) }
        @{ Log = 'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall'; Ids = @(2003, 2004, 2005, 2006, 2033, 2052, 2071, 2097, 2099) }
    )
    foreach ($e in $events) {
        try {
            $cls = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace 'Root/Microsoft/Windows/TaskScheduler'
            $t = New-CimInstance -CimClass $cls -ClientOnly
            $t.Enabled = $true
            $ids = (@($e.Ids | ForEach-Object { "EventID=$_" }) -join ' or ')
            $t.Subscription = "<QueryList><Query Id=`"0`" Path=`"$($e.Log)`"><Select Path=`"$($e.Log)`">*[System[($ids)]]</Select></Query></QueryList>"
            $triggers += $t
        } catch {
            Write-JuicerLog "Protección: sin el aviso de $($e.Log) (quedan los 15 minutos): $_"
        }
    }
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -Priority 7 -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    $about = 'Mantiene la protección contra contenido adulto activada en Win Juicer: DNS filtrado, cortafuegos, navegadores y archivo hosts. Se activa una vez y no se desactiva desde Win Juicer.'
    try {
        Register-ScheduledTask -TaskName $script:ShieldTask -Action $action -Trigger $triggers -Principal $principal -Settings $settings -Description $about -Force -ErrorAction Stop | Out-Null
    } catch {
        # A Windows without one of those logs rejects the whole task: then
        # without the notices, and the 15 minutes do.
        Write-JuicerLog "Protección: la tarea no admite los avisos de eventos ($_); va sin ellos"
        Register-ScheduledTask -TaskName $script:ShieldTask -Action $action -Trigger $triggers[0..2] -Principal $principal -Settings $settings -Description $about -Force -ErrorAction Stop | Out-Null
    }
    Write-JuicerLog "Protección: tarea creada ($dir)"
}

# What it does and costs, said before turning it on or raising it, in the
# window and in the console.
function Get-JuicerShieldExplanation {
    param([int]$Level = 2)
    if ($Level -ge 2) {
        @(
            'Estricta, la recomendada si es para dejar el porno. Bloquea las webs para adultos en todo el equipo, en cualquier navegador, app o juego, con el filtro familiar de CleanBrowsing, que además cierra proxies y VPN, y Reddit y otras webs con contenido mixto. Obliga a la búsqueda segura de Google y Bing, pone YouTube en modo restringido estricto y quita las ventanas privadas y de invitado de Chrome, Edge, Brave y Firefox. En Brave también las de Tor, y su buscador, Brave Search, sólo funciona con la búsqueda segura. También se bloquean Qwant y Mojeek, dos buscadores a los que Win Juicer no puede fijarles la búsqueda segura; Google, Bing y Brave siguen funcionando.'
            'Y cierra los atajos: el DNS sólo puede ir al filtro (el cortafuegos de Windows bloquea cualquier otro, también el cifrado de Google, Cloudflare y compañía), los navegadores no usan ni su propio DNS ni un proxy, Firefox no ofrece su VPN, la de Opera no conecta, y lo que se añada al archivo hosts para saltárselo se desactiva. Además puedes bloquear para siempre X, Reddit, Tumblr o la web que quieras, entera en Chrome, Edge, Brave y Firefox. Nada filtra dentro de tu PC: sólo la primera visita a cada web puede tardar un poco más.'
            'Es para siempre: una vez activada, Win Juicer no te deja desactivarla ni bajarla de nivel. No hay botón para quitarla, «Deshacer todo» no la toca y, si algo la cambia, una tarea la vuelve a poner sola, en segundos si es el cortafuegos.'
            'Lo que no puede: una VPN o Tor instalados como programa, ni apps que sirven ese contenido desde sus propios dominios. Una VPN que traiga su propio DNS, también la del trabajo, no resolverá nombres, y alguna Wi-Fi de hotel con página de acceso puede no abrirla. Con Hyper-V y un conmutador externo, el filtro puede no llegar a tu conexión y dejarte sin webs. Chrome y Edge dirán que «los administra tu organización»: son estas reglas. Para el móvil, en Android: Ajustes, Red, DNS privado: family-filter-dns.cleanbrowsing.org.'
        )
    } else {
        @(
            'Equilibrada. Bloquea las webs para adultos en todo el equipo, en cualquier navegador, app o juego, con el filtro de adultos de CleanBrowsing, y obliga a la búsqueda segura de Google y Bing y al modo restringido de YouTube en Chrome, Edge y Brave. En Brave, además, quita las ventanas de Tor y obliga a la búsqueda segura de su buscador, Brave Search. Reddit, las VPN y las ventanas privadas normales siguen funcionando.'
            'Cierra los atajos más comunes: el DNS de Google, Cloudflare, Quad9 y otros públicos no responde (tampoco el cifrado), los navegadores no usan su propio DNS, la VPN de Opera no conecta, y lo que se añada al archivo hosts para saltárselo se desactiva. Puedes bloquear para siempre X, Reddit, Tumblr o la web que quieras, entera en Chrome, Edge, Brave y Firefox. Nada filtra dentro de tu PC: sólo la primera visita a cada web puede tardar un poco más.'
            'Es para siempre: una vez activada, Win Juicer no te deja desactivarla. No hay botón para quitarla, «Deshacer todo» no la toca y, si algo la cambia, una tarea la vuelve a poner sola. Más adelante puedes pasar a la estricta, pero no volver.'
            'Lo que no puede: una VPN, un proxy o Tor, ni apps que sirven ese contenido desde sus propios dominios. En Firefox, la búsqueda segura de Google y Bing la pone el filtro de CleanBrowsing, no una regla del navegador. El modo restringido de YouTube no se obliga ahí. Con Hyper-V y un conmutador externo, el filtro puede no llegar a tu conexión. Chrome y Edge dirán que «los administra tu organización»: son estas reglas. Para el móvil, en Android: Ajustes, Red, DNS privado: adult-filter-dns.cleanbrowsing.org.'
        )
    }
}

# --- «Necesito ayuda ahora» ------------------------------------------------------------
#
# For a bad moment, and for what the PC cannot reach. One text for the window,
# the console and the command line, there with the protection off too. Opening
# it writes nothing anywhere (not in the log either: what fails goes to
# Write-Verbose) and asks the network nothing; the links open only when they
# are pressed. No blame, no records and no figures.

# Who can take the protection apart: whether the account of whoever is at the
# screen (not the one that answered the UAC prompt) is an administrator, and how
# many other accounts of this PC, not disabled, are. A field is null when it
# could not be read. Note: the line for the card, when there is something to say.
function Get-JuicerShieldAccounts {
    $out = @{ IsAdmin = $null; OtherAdmins = $null; Note = '' }
    try {
        $list = & (Get-JuicerBackend).LocalAdmins
        $who = Get-JuicerSessionUser
        if ($null -eq $list -or -not $who) { return $out }
        $mine = @($list | Where-Object { Test-JuicerSameUser $_.Name $who.Domain $who.User })
        $out.OtherAdmins = @($list | Where-Object { $_.Enabled -eq $true -and -not (Test-JuicerSameUser $_.Name $who.Domain $who.User) }).Count
        if ($mine.Count -gt 0) {
            $out.IsAdmin = $true
            $out.Note = 'Tu cuenta es de administrador: con ella se puede desmontar todo.'
        } elseif (@($list | Where-Object { $null -eq $_.Enabled }).Count -eq 0) {
            # With a group, or somebody of a company, in the list it cannot be told.
            $out.IsAdmin = $false
        }
    } catch {
        Write-Verbose "Sin leer las cuentas de administrador: $_"
    }
    $out
}

# Locks the session, as Windows + L does. Nothing is closed.
function Lock-JuicerPc {
    & (Get-JuicerBackend).LockPc
}

# The sections, in the order they are read: @{ Key; Title; Lines }, and with
# some, what its button does: Copy (text for the clipboard), Open (an address of
# Windows' Settings) or Links (@{ Text; Url }).
function Get-JuicerShieldHelp {
    param([hashtable]$Accounts = (Get-JuicerShieldAccounts))
    $on = Test-JuicerShield

    @{
        Key = 'Ahora'; Title = 'Ahora mismo'
        Lines = @(
            'Las ganas suben, llegan arriba y bajan. No tienes que pelear con ellas ni hacerles caso: puedes notarlas y dejarlas pasar.'
            '1. Aplázalo. Decide sólo los próximos 10 minutos.'
            '2. Cambia de sitio. Levántate, sal de la habitación y deja el móvil lejos.'
            '3. Respira despacio y fíjate en qué parte del cuerpo lo notas.'
            '4. Escribe o llama a alguien, aunque sea para hablar de otra cosa.'
            "Si has tenido un tropiezo, no borra lo que llevas hecho.$(if ($on) { ' La protección sigue puesta.' })"
            'Si pasa a menudo y te hace daño, un médico o un psicólogo puede ayudarte.'
        )
    }

    @{
        Key = 'Personas'; Title = 'Con quién hablar'
        Lines = @(
            'Tu médico o un psicólogo.'
            'En España, el 024 atiende gratis las 24 horas si tienes pensamientos de suicidio, y el 112 las emergencias.'
            'En México, la Línea de la Vida, 800 911 2000, atiende gratis las 24 horas con profesionales de salud mental, y el 911 las emergencias.'
            'Dale Una Vuelta (daleunavuelta.org) responde consultas. Es una asociación con su propia postura sobre la pornografía: una opción, no la única.'
            'En otro país, pregunta en su servicio de salud.'
        )
        Links = @(
            @{ Text = 'Línea 024'; Url = 'https://www.sanidad.gob.es/linea024/home.htm' }
            @{ Text = 'Línea de la Vida'; Url = 'https://www.gob.mx/conasama/articulos/linea-de-la-vida-800-911-2000' }
            @{ Text = 'Dale Una Vuelta'; Url = 'https://www.daleunavuelta.org/' }
        )
    }

    $lines = @('Con una cuenta de administrador se puede desmontar la protección a mano. Si esa contraseña la guarda otra persona, en un mal momento no depende sólo de ti.')
    if ($Accounts.IsAdmin -eq $false) {
        $lines += 'Tu cuenta no es de administrador: para desmontarla ya hace falta la contraseña de otra.'
    } else {
        $lines += if ($Accounts.IsAdmin) { $Accounts.Note } else { 'No se ha podido comprobar si tu cuenta es de administrador.' }
        $lines += @(
            'Antes de hacerlo:'
            '- Si se pierde esa contraseña, puede que haya que reinstalar Windows.'
            '- Los instaladores, algunos juegos con antitrampas y Win Juicer la pedirán. Los programas que no necesitan instalarse se abrirán igual.'
            '- Si se abre Win Juicer con esa contraseña, los ajustes de usuario van a esa cuenta, no a la tuya.'
            '- Hazlo sólo si lo decides tú, con alguien que te trate bien.'
            'Los pasos:'
            '1. Guarda tu clave de BitLocker, si lo usas, y una copia de tus archivos.'
            '2. En Configuración > Cuentas > Otros usuarios (en Windows 10, Familia y otros usuarios) agrega una cuenta, cambia su tipo a Administrador y deja que la otra persona escriba la contraseña.'
            '3. Entrad una vez con esa cuenta, para ver que funciona.'
        )
        $lines += if ($Accounts.OtherAdmins -ge 1) {
            '4. Desde esa cuenta, cambia la tuya a Usuario estándar.'
            '5. Acordad cómo localizar a esa persona.'
        } elseif ($null -eq $Accounts.OtherAdmins) {
            'Falta un paso, y no se ha podido comprobar si ya hay otra cuenta de administrador: no cambies la tuya sin haber entrado antes con la otra.'
        } else {
            'Cuando la otra cuenta exista, vuelve aquí y verás el paso que falta.'
        }
        $lines += 'Win Juicer no cambia ninguna cuenta ni ve ninguna contraseña.'
    }
    @{ Key = 'Cuenta'; Title = 'Que alguien de confianza guarde la contraseña'; Lines = $lines; Open = 'ms-settings:otherusers' }

    # The filter of the level in use, or the family one: never typed twice.
    $dns = $script:ShieldDns[@($script:ShieldLevels[$(if ($on) { Get-JuicerShieldLevel } else { 2 })].Dns)[0]]
    @{
        Key = 'Movil'; Title = 'El móvil y los demás aparatos'
        Lines = @(
            'La protección es de este PC. Lo que bloqueas aquí no se bloquea en el móvil.'
            "Android: Ajustes > Redes e Internet > DNS privado > nombre del proveedor: $($dns.Phone). En algunos móviles está en Conexiones o en Más ajustes."
            'iPhone y iPad: en Ajustes busca Tiempo de uso (en Latinoamérica, Tiempo en pantalla) y, dentro, las restricciones de contenido web para adultos. Que el código lo ponga y lo guarde alguien de confianza.'
            'En los dos se puede quitar igual que se puso: ayuda más si el código lo tiene otra persona.'
            "Router: cambia su DNS por $($dns.V4 -join ' y '). Cubre los aparatos de casa que usan el DNS del router, no los datos del móvil. Avisa antes a quien viva contigo: cambia internet para todos."
            'Steam: en el menú de tu nombre, Preferencias > Preferencias de contenido de la tienda, y quita las casillas de contenido para adultos.'
            'Comprobado en diciembre de 2026; los menús pueden cambiar.'
        )
        Copy = $dns.Phone
    }

    if ($on) {
        @{
            Key = 'Dias'; Title = 'Los días que ves'
            Lines = @('Win Juicer cuenta los días que lleva puesta la protección. No se pone a cero: un tropiezo no borra nada.')
        }
    }
}
