# Debloat: removing the apps that come with Windows, one by one and saying
# what each one is. An app nobody opens costs no frames, but it takes disk,
# updates itself in the background and clutters Start; the promoted ones
# install more of the same. Each removal is a tweak like any other: it goes
# into the journal, and undoing it reinstalls the app from Microsoft Store:
# empty, because what it kept inside goes with it, and for this account only.
# Data says what is lost when that is more than settings anybody can redo.
#
# StoreId was checked against the Store's own page of each app (December 2026): it names the
# package beside it. Retired is what that page no longer lets anyone install: those may be gone
# for good, so they are never in the one-click batch and the text says it.
#
# Class: Seguro      nobody misses it (discontinued, ads, promoted installs).
#        Opcional    some people use it; read what it is.
#        Cuidado     something else depends on it; asked one by one.

$script:DebloatApps = @(
    # --- Seguro ---
    @{ Name = 'Microsoft.BingNews'; StoreId = '9WZDNCRFHVFW'; Title = 'Noticias'; Class = 'Seguro'; What = 'Noticias de MSN. Las mismas que en el panel de Widgets.' }
    @{ Name = 'Microsoft.BingWeather'; StoreId = '9WZDNCRFJ3Q2'; Title = 'El Tiempo'; Class = 'Seguro'; What = 'El tiempo de MSN, con anuncios.' }
    @{ Name = 'Microsoft.BingSearch'; StoreId = '9NZBF4GT040C'; Title = 'Búsqueda de Bing'; Class = 'Seguro'; What = 'La app de Bing que se integra en la búsqueda. La búsqueda de archivos de Windows sigue funcionando.' }
    @{ Name = 'Microsoft.WindowsFeedbackHub'; StoreId = '9NBLGGH4R32N'; Title = 'Centro de opiniones'; Class = 'Seguro'; What = 'Para enviar comentarios a Microsoft. Windows Insider lo necesita.' }
    @{ Name = 'Microsoft.MicrosoftOfficeHub'; StoreId = '9WZDNCRD29V9'; Title = 'Microsoft 365 Copilot (antes Office)'; Class = 'Seguro'; What = 'Acceso a Office en la web y a Copilot, con publicidad de la suscripción. No es Word ni Excel instalados: esos no se tocan.' }
    @{ Name = 'Microsoft.MicrosoftSolitaireCollection'; StoreId = '9WZDNCRFHWD2'; Title = 'Microsoft Solitaire Collection'; Class = 'Seguro'; What = 'Solitarios con anuncios y suscripción.' }
    @{ Name = 'Clipchamp.Clipchamp'; StoreId = '9P1J8S7CCWWT'; Title = 'Clipchamp'; Class = 'Seguro'; What = 'Editor de vídeo en la web de Microsoft. Si editas vídeo con él, déjalo.' }
    @{ Name = 'Microsoft.PowerAutomateDesktop'; StoreId = '9NFTCH6J7FHV'; Title = 'Power Automate'; Class = 'Seguro'; What = 'Automatización de tareas para empresas.' }
    @{ Name = 'Microsoft.ZuneVideo'; StoreId = '9WZDNCRFJ3P2'; Title = 'Películas y TV'; Class = 'Seguro'; What = 'La tienda de vídeo de Microsoft, cerrada. Para reproducir vídeos está el Reproductor multimedia. Si compraste películas o series a Microsoft, se ven con esta app: déjala.' }
    @{ Name = 'Microsoft.WindowsMaps'; StoreId = '9WZDNCRDTBVB'; Title = 'Mapas'; Class = 'Seguro'; What = 'Mapas de Windows, retirados por Microsoft.'; Retired = 'Microsoft la retiró en 2025 y ya no la ofrece en la Tienda' }
    @{ Name = 'Microsoft.549981C3F5F10'; StoreId = '9NFFX4SZZ23L'; Title = 'Cortana'; Class = 'Seguro'; What = 'El asistente de Microsoft, retirado.'; Retired = 'Microsoft la retiró y ya no la ofrece en la Tienda' }
    @{ Name = 'SpotifyAB.SpotifyMusic'; StoreId = '9NCBCSZSJRSB'; Title = 'Spotify (preinstalado)'; Class = 'Seguro'; What = 'Promoción preinstalada. Si usas Spotify, déjalo.' }
    @{ Name = '4DF9E0F8.Netflix'; StoreId = '9WZDNCRFJ3TJ'; Title = 'Netflix (preinstalado)'; Class = 'Seguro'; What = 'Promoción preinstalada.' }
    @{ Name = 'Disney.37853FC22B2CE'; StoreId = '9NXQXXLFST89'; Title = 'Disney+ (preinstalado)'; Class = 'Seguro'; What = 'Promoción preinstalada.' }
    @{ Name = 'AmazonVideo.PrimeVideo'; StoreId = '9P6RC76MSMMJ'; Title = 'Prime Video (preinstalado)'; Class = 'Seguro'; What = 'Promoción preinstalada.' }
    @{ Name = 'BytedancePte.Ltd.TikTok'; StoreId = '9NH2GPH4JZS4'; Title = 'TikTok (preinstalado)'; Class = 'Seguro'; What = 'Promoción preinstalada.' }
    @{ Name = 'king.com.CandyCrushSaga'; StoreId = '9NBLGGH18846'; Title = 'Candy Crush Saga'; Class = 'Seguro'; What = 'Promoción preinstalada.' }
    # Windows 10 inbox apps (they are not there on a clean Windows 11, and only installed ones are listed).
    @{ Name = 'Microsoft.Getstarted'; StoreId = '9WZDNCRDTBJJ'; Title = 'Consejos'; Class = 'Seguro'; What = 'Consejos y trucos de Windows 10 que a veces saltan como aviso. Lo mismo está en la web de soporte de Microsoft.'; Retired = 'Microsoft ya no la ofrece en la Tienda' }
    @{ Name = 'Microsoft.People'; StoreId = '9NBLGGH10PG8'; Title = 'Contactos'; Class = 'Seguro'; What = 'La libreta de contactos de Windows 10, que casi nadie abre. Tus contactos siguen en tu cuenta de correo.'; Retired = 'Microsoft dejó de darle soporte el 31 de diciembre de 2024, junto con Correo y Calendario' }
    @{ Name = 'Microsoft.MixedReality.Portal'; StoreId = '9NG1H8B3ZC7M'; Title = 'Portal de realidad mixta'; Class = 'Seguro'; What = 'Sólo sirve con unas gafas de realidad mixta de Windows. Sin ellas, no hace nada.' }
    @{ Name = 'Microsoft.3DBuilder'; StoreId = '9WZDNCRFJ3T6'; Title = '3D Builder'; Class = 'Seguro'; What = 'Un modelador 3D sencillo para imprimir, que Microsoft dejó de mantener.'; Retired = 'Microsoft la abandonó y puede que la Tienda ya no la ofrezca' }
    @{ Name = 'Microsoft.Microsoft3DViewer'; StoreId = '9NBLGGH42THS'; Title = 'Visor 3D'; Class = 'Seguro'; What = 'Abre modelos 3D (.glb, .obj, .fbx). Si no trabajas con ellos, sobra.'; Retired = 'Microsoft la quitó de la Tienda el 1 de julio de 2026' }
    @{ Name = 'Microsoft.Print3D'; StoreId = '9PBPCH085S3S'; Title = 'Print 3D'; Class = 'Seguro'; What = 'Prepara modelos para una impresora 3D. Sin impresora 3D, no hace nada.'; Retired = 'Microsoft ya no la ofrece en la Tienda' }
    @{ Name = 'Microsoft.OneConnect'; StoreId = '9NBLGGH5PNB1'; Title = 'Planes móviles'; Class = 'Seguro'; What = 'Para contratar datos móviles con eSIM. Sin módem móvil en el equipo, no sirve de nada.'; Retired = 'Microsoft retiró la app en febrero de 2026' }
    # --- Opcional ---
    @{ Name = 'Microsoft.GetHelp'; StoreId = '9PKDZBMV1H3T'; Title = 'Obtener ayuda'; Class = 'Opcional'; What = 'El chat de soporte de Microsoft y, en Windows 11, los solucionadores de problemas de Configuración: sin ella pueden no abrirse.' }
    @{ Name = 'Microsoft.Windows.DevHome'; StoreId = '9N8MHTPHNGVV'; Title = 'Configuración avanzada de Windows (antes Dev Home)'; Class = 'Opcional'; What = 'Añade opciones a Configuración > Sistema > Avanzado, como ver los cambios de Git en el Explorador. En versiones antiguas es el panel Dev Home, ya abandonado.' }
    @{ Name = 'Microsoft.StartExperiencesApp'; StoreId = '9PC1H9VN18CM'; Title = 'Experiencias de Inicio'; Class = 'Opcional'; What = 'Según la Tienda, es la que alimenta los Widgets: noticias, tiempo, deportes y finanzas. Si los usas, déjala.' }
    @{ Name = 'Microsoft.Copilot'; StoreId = '9NHT9RB2F4HD'; Title = 'Copilot'; Class = 'Opcional'; What = 'El asistente de IA de Microsoft. Sigue disponible en la web.' }
    @{ Name = 'Microsoft.OutlookForWindows'; StoreId = '9NRX63209R7B'; Title = 'Outlook (nuevo)'; Class = 'Opcional'; What = 'El correo nuevo de Windows. Si lees el correo aquí, déjalo.' }
    @{ Name = 'MSTeams'; StoreId = 'XP8BT8DW290MPQ'; Title = 'Microsoft Teams'; Class = 'Opcional'; What = 'Videollamadas y chat. Si lo usas para el trabajo o los estudios, déjalo.' }
    @{ Name = 'Microsoft.Todos'; StoreId = '9NBLGGH5R558'; Title = 'Microsoft To Do'; Class = 'Opcional'; What = 'Listas de tareas sincronizadas con tu cuenta.' }
    @{ Name = 'Microsoft.YourPhone'; StoreId = '9NMPJ99VJBWV'; Title = 'Enlace Móvil'; Class = 'Opcional'; What = 'Mensajes, llamadas y fotos del móvil en el PC.' }
    @{ Name = 'MicrosoftWindows.CrossDevice'; StoreId = '9NTXGKQ8P7N0'; Title = 'Dispositivos móviles'; Class = 'Opcional'; What = 'Usar la cámara o el portapapeles del móvil desde el PC.' }
    @{ Name = 'MicrosoftCorporationII.QuickAssist'; StoreId = '9P7BP5VNWKX5'; Title = 'Asistencia rápida'; Class = 'Opcional'; What = 'Para que alguien te ayude conectándose a tu pantalla, o tú a la suya.' }
    @{ Name = 'Microsoft.MicrosoftStickyNotes'; StoreId = '9NBLGGH4QGHW'; Title = 'Notas rápidas'; Class = 'Opcional'; What = 'Notas adhesivas en el escritorio.'; Data = 'Si quitas Notas rápidas sin haber iniciado sesión en ella, tus notas se pierden para siempre.' }
    @{ Name = 'Microsoft.WindowsSoundRecorder'; StoreId = '9WZDNCRFHWKN'; Title = 'Grabadora de sonido'; Class = 'Opcional'; What = 'Grabar audio del micrófono.' }
    @{ Name = 'Microsoft.WindowsAlarms'; StoreId = '9WZDNCRFJ3PR'; Title = 'Reloj y alarmas'; Class = 'Opcional'; What = 'Alarmas, temporizador y sesiones de concentración.' }
    @{ Name = 'Microsoft.WindowsCamera'; StoreId = '9WZDNCRFJBBG'; Title = 'Cámara'; Class = 'Opcional'; What = 'Para probar la webcam o hacer fotos con ella. Las videollamadas no la necesitan.' }
    @{ Name = 'Microsoft.ZuneMusic'; StoreId = '9WZDNCRFJ3PT'; Title = 'Reproductor multimedia'; Class = 'Opcional'; What = 'El reproductor de música y vídeo por defecto. Quítalo sólo si usas otro, como VLC.' }
    @{ Name = '5319275A.WhatsAppDesktop'; StoreId = '9NKSQGP7F2NH'; Title = 'WhatsApp'; Class = 'Opcional'; What = 'Si lo usas en el PC, déjalo.' }
    @{ Name = 'Microsoft.SkypeApp'; StoreId = '9WZDNCRFJ364'; Title = 'Skype (app de la Tienda)'; Class = 'Opcional'; What = 'El Skype que viene con Windows 10. Microsoft lo cerró en mayo de 2025: ya no sirve para llamar.'; Retired = 'Microsoft cerró Skype en mayo de 2025' }
    # --- Cuidado ---
    @{ Name = 'Microsoft.GamingApp'; StoreId = '9MV0B5HZVK9Z'; Title = 'App Xbox'; Class = 'Cuidado'; What = 'Game Pass para PC y la tienda de juegos de Xbox. Sin ella no puedes instalar ni actualizar esos juegos.' }
    @{ Name = 'Microsoft.XboxGamingOverlay'; StoreId = '9NZKPSTSNW4P'; Title = 'Xbox Game Bar'; Class = 'Cuidado'; What = 'La barra de Win+G. Además, es quien detecta qué es un juego para el modo juego y para repartir núcleos en los Ryzen X3D de dos CCD. Sin ella puede salir un aviso de Windows («ms-gamingoverlay») al abrir un juego o pulsar el botón Xbox del mando.' }
    @{ Name = 'Microsoft.MSPaint'; StoreId = '9NBLGGH5FV99'; Title = 'Paint 3D'; Class = 'Cuidado'; What = 'Es Paint 3D, no el Paint de siempre: el Paint clásico (mspaint.exe) es otro programa y se queda. Pero «Editar con Paint 3D», en el Explorador y en Fotos, abre esta app: sin ella ese acceso deja de funcionar.'; Retired = 'Microsoft la quitó de la Tienda en noviembre de 2024' }
    @{ Name = 'microsoft.windowscommunicationsapps'; StoreId = '9WZDNCRFHVQM'; Title = 'Correo y Calendario'; Class = 'Cuidado'; What = 'El correo y el calendario de Windows 10. Desde el 1 de enero de 2025 ya no envían ni reciben correo ni sincronizan citas: Microsoft los sustituyó por Outlook (nuevo). Tus correos y citas siguen en tu cuenta; lo que se pierde es lo que sólo estuviera guardado en este equipo.'; Retired = 'Microsoft dejó de darle soporte el 31 de diciembre de 2024' }
    @{ Name = 'Microsoft.XboxIdentityProvider'; StoreId = '9WZDNCRD1HKW'; Title = 'Proveedor de identidad de Xbox'; Class = 'Cuidado'; What = 'El inicio de sesión de Xbox dentro de juegos de PC (Forza, Halo, Minecraft, Sea of Thieves). Sin él, esos juegos no conectan.' }
)

$script:DebloatLevels = @{ Seguro = 1; Opcional = 2; Cuidado = 3 }

function Get-JuicerDebloatApps { $script:DebloatApps }

function Find-JuicerDebloatApp {
    param([string]$Name)
    foreach ($a in $script:DebloatApps) { if ($a.Name -eq $Name) { return $a } }
    $null
}

# What the app is, and what goes with it when that matters: the same words in every screen.
function Get-JuicerAppText {
    param([Parameter(Mandatory)][hashtable]$App)
    "$($App.What) $($App.Data)".Trim()
}

# What removing these apps takes with it, for the question of every screen that does it (the window,
# the console, -QuitarApps and an imported file). Names: packages, or journal ids («app:…»). Empty
# when none of them is an app of the list (OneDrive says its own).
function Get-JuicerAppRemovalWarning {
    param([string[]]$Names)
    $apps = @($Names | Where-Object { $_ } | ForEach-Object { Find-JuicerDebloatApp ($_ -replace '^app:', '') } | Where-Object { $_ })
    if ($apps.Count -eq 0) { return '' }
    $text = if ($apps.Count -eq 1) { 'Se borra también lo que guarda dentro. Deshacer la reinstala vacía, y sólo en tu cuenta.' }
    else { 'Se borra también lo que cada una guarda dentro. Deshacer las reinstala vacías, y sólo en tu cuenta.' }
    (@($text) + @($apps | ForEach-Object { $_.Data } | Where-Object { $_ })) -join ' '
}

function New-JuicerAppxTweak {
    param([Parameter(Mandatory)][hashtable]$App)
    # A retired app may no longer be in the Store: removing it can be for good, and that is said.
    $restore = if ($App.Retired) { "$($App.Retired): puede que no haya de dónde volver a instalarla, y entonces quitarla es para siempre. Deshacer lo intenta desde Microsoft Store." }
    elseif ($App.StoreId) { 'Deshacer la reinstala vacía desde Microsoft Store (necesita internet), y sólo en tu cuenta.' } else { 'Para recuperarla, búscala en Microsoft Store.' }
    @{
        Id = "app:$($App.Name)"; Category = 'Apps'; Level = $script:DebloatLevels[$App.Class]; Impact = 'Bajo'; Reboot = 'No'
        Title = "Quitar $($App.Title)"
        What = Get-JuicerAppText $App
        Gain = 'Menos espacio ocupado, menos actualizaciones en segundo plano y un menú Inicio más limpio. No da FPS: una app cerrada no consume.'
        Cost = "Desaparece para todos los usuarios del equipo y se borra lo que guarda dentro. $restore"
        Actions = @(@{ Type = 'Appx'; Name = $App.Name; StoreId = $App.StoreId })
    }
}

# Apps this machine relies on, whatever their class says.
function Get-JuicerAppxNeed {
    param([hashtable]$App, [hashtable]$Hw)
    if (-not $Hw) { return $null }
    switch ($App.Name) {
        'Microsoft.XboxGamingOverlay' {
            if ($Hw.Cpu.DualCcdX3D) { return "Tu $($Hw.Cpu.Name) la necesita para llevar los juegos al CCD con 3D V-Cache." }
            if ($Hw.GamePass) { return 'Usas juegos de Xbox o Game Pass.' }
        }
        'Microsoft.GamingApp' { if ($Hw.GamePass) { return 'Tienes juegos de Xbox o Game Pass instalados.' } }
        'Microsoft.XboxIdentityProvider' { if ($Hw.GamePass) { return 'Tus juegos de Xbox la usan para iniciar sesión.' } }
        'Microsoft.WindowsFeedbackHub' { if ($Hw.Insider) { return 'Windows Insider la necesita.' } }
    }
    $null
}

# What is installed now, with the verdict for this machine. Only installed
# or provisioned apps are listed: there is nothing to remove otherwise.
function Get-JuicerDebloatState {
    param([hashtable]$Hw)
    $b = Get-JuicerBackend
    foreach ($app in $script:DebloatApps) {
        $cur = & $b.AppxRead $app.Name
        if ($null -eq $cur) { continue }
        $need = Get-JuicerAppxNeed $app $Hw
        @{
            Name = $app.Name; Title = $app.Title; Class = $app.Class; What = (Get-JuicerAppText $app); StoreId = $app.StoreId
            Installed = [bool]$cur.Installed; Provisioned = [bool]$cur.Provisioned
            # What may not come back is never in the recommended batch: picked one by one, cost read.
            Need = $need; Retired = [string]$app.Retired; Recommended = ($app.Class -eq 'Seguro' -and -not $need -and -not $app.Retired)
        }
    }
}

function Get-JuicerRemovedApps {
    $journal = Read-JuicerJournal
    @($journal | Where-Object { $_.Id -like 'app:*' })
}

# Whether a removed app (its journal id) is one Microsoft no longer offers, so that its undo can
# only fail: the screens offer to take it off the list instead.
function Test-JuicerAppGone {
    param([string]$Id)
    if ($Id -notlike 'app:*') { return $false }
    $app = Find-JuicerDebloatApp $Id.Substring(4)
    [bool]($app -and $app.Retired)
}

# Takes a removed app off the undo list without reinstalling it. Without this, one that is no
# longer in the Store would fail in «Deshacer todo» for ever. It changes nothing in Windows, and
# it is only done when the person asks for it: with the entry gone, Win Juicer cannot bring it back.
function Clear-JuicerRemovedApp {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -notlike 'app:*') { throw "«$Id» no es una app quitada: no se puede sacar de la lista de Deshacer sin deshacerlo." }
    $entry = Get-JuicerJournalEntry (Read-JuicerJournal) $Id
    $info = @{ Id = $Id; Title = $(if ($entry) { "Sacar de Deshacer: $($entry.Title)" } else { $Id }); Reboot = 'No' }
    if ($null -eq $entry) { return (New-JuicerResult $info 'NadaQueDeshacer' 'No hay cambios de Win Juicer guardados para esta app.') }
    Remove-JuicerJournalCaptures $Id @($entry.Actions | Where-Object { $_ } | ForEach-Object { [string]$_.Id })
    Write-JuicerLog "Fuera de la lista de Deshacer, sin reinstalar: $Id"
    New-JuicerResult $info 'Aplicado' 'Ya no sale en Deshacer. La app sigue quitada.'
}

# --- OneDrive: not a Store app, but the most asked-for removal ---------------

function Get-JuicerOneDriveSetup {
    $candidates = @(
        (Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe'), (Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe')
    )
    foreach ($base in @((Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive'), (Join-Path $env:ProgramFiles 'Microsoft OneDrive'))) {
        if ($base -and (Test-Path -LiteralPath $base)) {
            $candidates += @(Get-ChildItem -LiteralPath $base -Filter 'OneDriveSetup.exe' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
    }
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $null
}

function New-JuicerOneDriveTweak {
    @{
        Id = 'apps.onedrive'; Category = 'Apps'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Desinstalar OneDrive'
        What = 'Desinstala la aplicación de OneDrive. Los archivos descargados se quedan en el disco. Los que están sólo en la nube (los del icono de una nube) dejan de verse en este PC: descárgalos antes, o ábrelos en onedrive.com.'
        Gain = 'OneDrive arranca con Windows y sincroniza en segundo plano: menos CPU, disco y red al iniciar, y ninguna carpeta que se sube sola sin que lo sepas.'
        Cost = 'Nada se sincroniza ni se copia a la nube hasta que lo reinstales. Deshacer lo reinstala con winget.'
        Skip = {
            $s = Get-JuicerOneDriveState
            if ($s.Kfm) { return "Tus carpetas ($($s.Folders -join ', ')) están dentro de OneDrive: desinstalarlo las dejaría ahí sin copia. Desactiva antes la copia de seguridad de carpetas en la configuración de OneDrive." }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'onedrive'; Label = 'Desinstalar OneDrive'
                Test = { -not (Get-JuicerOneDriveState).Installed }
                Capture = { @{ Installed = (Get-JuicerOneDriveState).Installed } }
                Apply = {
                    Get-Process -Name OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                    $setup = Get-JuicerOneDriveSetup
                    if ($setup) {
                        $r = Invoke-JuicerNative $setup @('/uninstall') -TimeoutSec 0
                    } else {
                        $r = Invoke-JuicerNative 'winget.exe' @('uninstall', '--id', 'Microsoft.OneDrive', '-e', '--silent', '--accept-source-agreements', '--disable-interactivity') -TimeoutSec 0
                    }
                    if ($r.Code -ne 0) { throw "No se pudo desinstalar OneDrive ($($r.Code)): $($r.Output)" }
                }
                Restore = {
                    param($s)
                    if (-not $s.Installed -or (Get-JuicerOneDriveState).Installed) { return }
                    $r = Invoke-JuicerNative 'winget.exe' @('install', '--id', 'Microsoft.OneDrive', '-e', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') -TimeoutSec 0
                    if ($r.Code -ne 0) { throw "No se pudo reinstalar OneDrive ($($r.Code)); descárgalo de onedrive.com. $($r.Output)" }
                }
            }
        )
    }
}
