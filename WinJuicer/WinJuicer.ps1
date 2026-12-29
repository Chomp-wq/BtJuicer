<#
.SYNOPSIS
    Win Juicer: exprime Windows 10 y 11 para juegos y cargas rápidas, sin humo y con vuelta atrás.

.DESCRIPTION
    Sin parámetros abre la ventana (con -Consola, el menú de texto). Cada cambio
    queda en un diario (%ProgramData%\WinJuicer\diario.json) con el estado
    anterior, de modo que cualquier ajuste se puede deshacer, uno a uno o todos
    a la vez.

    Código de salida: 0 si todo fue bien, 1 si algo falló, no se pudo leer o
    Windows no lo mantuvo, 2 si la orden no es válida (o dos no van juntas) o
    hacía falta una respuesta y no había nadie para darla.

.PARAMETER Diagnostico
    Revisa el equipo, BIOS y overclock incluidos, y dice qué lo frena. No cambia nada.

.PARAMETER Informe
    Hace el diagnóstico y lo guarda en un archivo de texto en esa ruta, con la
    lista de lo que ha cambiado Win Juicer. No cambia nada.

.PARAMETER Equipo
    Muestra el hardware detectado y, para cada ajuste, si conviene a este equipo y por qué.

.PARAMETER Medir
    Mide el arranque, los procesos, los servicios, la memoria y el espacio libre
    y los compara con la primera medida (la que se toma sola antes de aplicar
    nada por primera vez).

.PARAMETER NuevaMedida
    Descarta la medida inicial y guarda la de ahora como punto de partida.

.PARAMETER ApuntarAjuste
    Apunta el undervolt u overclock que has aplicado (-AjusteCpu, -AjusteGpu,
    -HerramientaGpu) y lo comprueba en cada inicio de sesión: avisa si una
    actualización de BIOS lo borra, si la RAM cambia de velocidad o si hay
    errores WHEA o cuelgues del driver de la gráfica desde entonces.

.PARAMETER AjusteCpu
    Con -ApuntarAjuste, el undervolt u overclock del procesador, con tus palabras
    (por ejemplo «Curve Optimizer -30»).

.PARAMETER AjusteGpu
    Con -ApuntarAjuste, el undervolt u overclock de la gráfica, con tus palabras
    (por ejemplo «curva 900 mV, memoria +500»).

.PARAMETER HerramientaGpu
    Con -ApuntarAjuste, el programa con el que lo aplicaste: Afterburner,
    Adrenalin o Intel.

.PARAMETER OlvidarAjuste
    Borra el ajuste apuntado y deja de comprobarlo.

.PARAMETER MedirJuego
    Mide FPS y frametimes durante esos segundos (de 10 a 600), empezando 10
    segundos después para dar tiempo a volver al juego. Usa PresentMon de Intel.

.PARAMETER Juego
    Con -MedirJuego, el .exe que medir (por ejemplo cs2.exe). Sin él, el que
    tengas delante mientras mide. Con -ModoPrudente, los .exe a los que aplicarlo.

.PARAMETER Juegos
    Lista los juegos instalados que encuentra (Steam, Epic, GOG, Xbox, EA,
    Ubisoft, Battle.net, Riot…) con lo que tiene cada uno.

.PARAMETER OptimizarJuegos
    A todos esos juegos, el frame pacer al ritmo recomendado para tu monitor
    (o -Fps) y, si hay dos gráficas, la dedicada.

.PARAMETER Mantener
    Optimiza los juegos instalados desde la última vez y recalcula el frame
    pacer si ha cambiado el monitor o cómo lo usas. Es lo que hace la tarea de
    inicio de sesión de -MantenerJuegos.

.PARAMETER MantenerJuegos
    Activar: copia Win Juicer a Program Files (sólo administradores pueden
    cambiarlo) y crea una tarea que hace -Mantener al iniciar sesión.
    Desactivar: quita la tarea, y también la copia si la protección contra
    contenido adulto no la necesita.

.PARAMETER LimitarFps
    Juegos (.exe, separados por comas) a los que poner el frame pacer: un
    ritmo de fotogramas que se aplica solo cada vez que se abren, con NVIDIA
    en el driver y si no con RivaTuner Statistics Server, que tiene que estar
    abierto. Sin -Fps, el recomendado para tu monitor.

.PARAMETER CalibrarJuego
    Mide ese juego (.exe) con su frame pacer durante 60 segundos (o los de
    -MedirJuego), empezando a los 10, y propone el ritmo que sostiene de
    verdad: más bajo si no llega, más alto si le sobra margen. Lo aplica si
    dices que sí, o con -Si sin preguntar. Si el ritmo de ahora lo elegiste tú,
    -Si no lo cambia: lo dice, con la orden para poner el propuesto.

.PARAMETER Prioridad
    Con -LimitarFps o -CalibrarJuego, qué pone primero el frame pacer en esos
    juegos: Fluidez (el ritmo más estable dentro de lo que el monitor enseña
    entero) o Latencia (al calibrar, si el juego da para el doble de los Hz o
    más, sube ahí sin sincronización vertical: menos latencia, con cortes de
    imagen; para juegos competitivos).

.PARAMETER MotorPacer
    Con qué marca el ritmo el frame pacer: Auto (el driver si hay NVIDIA),
    nvidia o rtss (RivaTuner, que admite décimas: con estrobo, el ritmo va
    justo por debajo del refresco real). Los juegos que ya lo tienen pasan al
    nuevo motor.

.PARAMETER ModoPrudente
    Activar o Desactivar el modo prudente de los juegos de -Juego (separados
    por comas): el frame pacer pone sólo el límite de FPS y deja la
    sincronización vertical y la cola de fotogramas como las ponga el juego.
    Para un juego que se congela o se cierra con la receta completa.

.PARAMETER RestaurarPerfilesNvidia
    Pone de nuevo la copia de los perfiles del driver de NVIDIA (nvdrsdb*.bin)
    que Win Juicer hizo antes de su primer cambio en ellos. Sustituye TODOS los
    ajustes de perfiles de NVIDIA (los de cada juego y los globales) por los de
    la copia: pregunta antes (con -Si, no). Después hay que reiniciar el
    servicio del driver de NVIDIA o, mejor, el equipo.

.PARAMETER Fps
    Con -LimitarFps, el ritmo (de 20 a 1000).

.PARAMETER ModoMonitor
    Cómo usas tu monitor, que su EDID no dice y decide el ritmo del frame pacer:
    Automatico, VRR, Estrobo (ELMB, DyAc… sin VRR), EstroboSync (ELMB Sync…)
    o Fijo. Se guarda para ese monitor; con -LimitarFps, se usa ya.

.PARAMETER PantallaOled
    Si tu monitor es OLED, cuando su nombre no lo delata: Si, No, o Auto para
    volver a decidirlo por el nombre. Se guarda para ese monitor y manda sobre
    el nombre.

.PARAMETER Lista
    Muestra todos los ajustes, con su nombre corto y su estado.

.PARAMETER Revisar
    Lista lo que Win Juicer aplicó y ya no está puesto, porque lo ha cambiado
    Windows, otro programa o tú. No cambia nada. Con -Si lo vuelve a aplicar, con las
    mismas confirmaciones de siempre (los ajustes Extremo, con -AceptoRiesgos);
    con -Simular, dice qué cambiaría.

.PARAMETER RestaurarDiario
    Si el diario de cambios está dañado, lo aparta como diario.dañado.json y
    restaura diario.1.json, la copia del diario anterior que deja cada guardado.
    Si el diario actual se lee bien, pregunta antes (con -Si, no).

.PARAMETER Estado
    «Listo para jugar»: Modo juego, programación de GPU (HAGS), optimizaciones
    para juegos en ventana, Resizable BAR, plan de energía, batería y frecuencia
    del monitor, con una marca y el motivo en cada línea. No cambia nada.

.PARAMETER Conexion
    Prueba tu conexión en unos 10 segundos: latencia, variación y paquetes
    perdidos hasta tu router y hasta internet, y qué significa. Antes dice a qué
    dos direcciones contacta. No cambia ni guarda nada.

.PARAMETER MiRed
    Cómo está conectado este PC, qué falla en tu red y qué hacer primero. Mide
    en calma y con la línea ocupada, que es cuando se estropean las partidas:
    antes dice cuántos datos gasta y pregunta (con -Si, no; si Windows la tiene
    como de uso medido o sales a internet por un móvil, -Si no basta y sólo mide
    en calma). Guarda la medida
    para compararla con la siguiente. No cambia ningún ajuste: enseña los que
    podrías probar desde «Mi red», en la ventana o en el menú de texto.
    Código de salida: 0 si ha medido, 1 si no ha podido, 2 si no había nadie
    para contestar.

.PARAMETER SinCarga
    Con -MiRed, mide sólo en calma, sin ocupar la línea ni preguntar.

.PARAMETER ConectadoPor
    Con -MiRed, a qué aparato llega tu cable o te conectas por wifi: Router,
    Repetidor, Mesh, Plc (un enchufe con internet), Movil o NoSe. Se recuerda
    para esa red, y los consejos dependen de ello.

.PARAMETER Novedades
    Qué trae de nuevo cada versión de Win Juicer. No cambia nada.

.PARAMETER Recomendado
    Aplica lo recomendado para este equipo según su hardware.

.PARAMETER Perfil
    Seguro, Rendimiento o Extremo. Cada nivel incluye los anteriores. Se aplica
    entero, y avisa de lo que no conviene en este equipo.

.PARAMETER Aplicar
    Nombres cortos de ajustes concretos, separados por comas (ver -Lista).

.PARAMETER QuitarApps
    Apps que quitar (debloat), por nombre de paquete: Microsoft.BingNews,Clipchamp.Clipchamp.
    Se borra también lo que cada una guarda dentro.

.PARAMETER Dns
    Servidor DNS para los adaptadores conectados: Automatico, Cloudflare,
    CloudflareMalware, CloudflareFamilia, Google, Quad9, AdGuard, AdGuardFamilia, OpenDNS.

.PARAMETER Instalar
    Programas que instalar con winget, por identificador: Valve.Steam,Discord.Discord.

.PARAMETER Deshacer
    Nombres de ajustes a devolver a su estado anterior.

.PARAMETER ProteccionAdultos
    Activar: bloquea el contenido para adultos en todo el equipo y cierra los
    atajos para saltárselo (DNS filtrado de CleanBrowsing, cortafuegos de
    Windows, navegadores y archivo hosts). Es para siempre: una vez activada,
    Win Juicer no la desactiva ni la baja de nivel, «Deshacer todo» no la toca
    y una tarea la repone si algo la cambia. Pide escribir ACTIVAR (o -Si).
    Subir: de equilibrada a estricta. Bloquear: las webs de -BloquearWeb, para
    siempre. Estado: dice si está activa, o si la tenías y ya no está (suele
    pasar al restaurar Windows a un punto anterior); entonces, Activar la vuelve
    a poner como estaba, nunca más baja. Comprobar: prueba de verdad si este
    PC está filtrado y dice por qué no, si no lo está (una VPN, un navegador
    abierto desde antes…) y qué hay en él que pueda saltárselo. Ayuda: qué hacer
    en un mal momento, con quién hablar y cómo proteger el móvil; también con la
    protección sin activar, y sin pedir permisos de administrador. Mantener: lo
    que ejecuta su tarea.
    Antes de activarla o subirla mira si esta red deja usar el filtro; si no,
    no lo hace, tampoco con -Si.

.PARAMETER NivelProteccion
    Con -ProteccionAdultos Activar. Estricto (por defecto, el recomendado si es
    para dejar el porno): también proxies, VPN y Reddit, sin ventanas privadas
    y el DNS sólo al filtro. Equilibrado: las webs para adultos y los atajos
    más comunes.

.PARAMETER BloquearWeb
    Webs que bloquear para siempre con la protección activa, separadas por
    comas: X, Reddit, Tumblr, Telegram, Discord (también su app y su chat de
    voz), Bluesky, IA (Grok y Character.AI), Buscadores (Qwant, Mojeek y
    Startpage) o cualquier dominio: ejemplo.com bloquea ese nombre y su www, y
    en Chrome, Edge, Brave y Firefox el sitio entero.

.PARAMETER DeshacerTodo
    Deshace todos los cambios de Win Juicer. Antes los enseña y pregunta (con
    -Si, no pregunta). Lo mismo con -Deshacer si son varios.

.PARAMETER Desinstalar
    Quita Win Juicer de este PC: enseña qué se va y qué se queda, pregunta (con
    -Si, no), deshace sus cambios y borra sus tareas y sus carpetas. Si algo no
    se puede deshacer, no se quita y termina con 1; si es una app que Microsoft
    ya no ofrece, sin -Si pregunta si la quitas de la lista. La
    protección contra contenido adulto, si está activada, sigue funcionando.
    Con -Simular, sólo enseña la lista.

.PARAMETER Exportar
    Guarda en un archivo JSON lo que Win Juicer ha cambiado en este equipo.

.PARAMETER Importar
    Aplica la configuración de un archivo exportado en otro equipo.

.PARAMETER Simular
    Muestra qué cambiaría, sin cambiar nada. Vale con -Recomendado, -Perfil,
    -Aplicar, -QuitarApps, -Dns, -Importar, -Revisar, -Deshacer, -DeshacerTodo,
    -Desinstalar, -Conexion y -MiRed (dicen qué harían, sin mandar nada); con
    cualquier otra acción que cambie algo, se niega antes de hacer nada (código
    de salida 2).

.PARAMETER Si
    No pregunta, tampoco antes de activar WSL, Sandbox o Hyper-V. Los ajustes
    Extremo siguen necesitando -AceptoRiesgos.

.PARAMETER AceptoRiesgos
    Aplica los ajustes Extremo sin confirmarlos uno a uno.

.PARAMETER SinPuntoDeRestauracion
    No intenta crear un punto de restauración antes de aplicar.

.PARAMETER Consola
    Sin otros parámetros: el menú de texto en lugar de la ventana.

.EXAMPLE
    .\WinJuicer.ps1 -Diagnostico

.EXAMPLE
    .\WinJuicer.ps1 -Perfil Rendimiento -Simular

.EXAMPLE
    .\WinJuicer.ps1 -Recomendado -Simular

.EXAMPLE
    .\WinJuicer.ps1 -Revisar -Si

.EXAMPLE
    .\WinJuicer.ps1 -Aplicar juegos.ventana,ui.menu -Si

.EXAMPLE
    .\WinJuicer.ps1 -MiRed -SinCarga -ConectadoPor Repetidor

.EXAMPLE
    .\WinJuicer.ps1 -ProteccionAdultos Bloquear -BloquearWeb Reddit,ejemplo.com
#>
[CmdletBinding()]
param(
    [switch]$Diagnostico,
    [string]$Informe,
    [switch]$Equipo,
    [switch]$Medir,
    [switch]$NuevaMedida,
    [switch]$ApuntarAjuste,
    [string]$AjusteCpu,
    [string]$AjusteGpu,
    [ValidateSet('', 'Afterburner', 'Adrenalin', 'Intel')][string]$HerramientaGpu = '',
    [switch]$OlvidarAjuste,
    [int]$MedirJuego,
    [string]$Juego,
    [string[]]$LimitarFps = @(),
    [string]$CalibrarJuego,
    [ValidateSet('Fluidez', 'Latencia')][string]$Prioridad,
    [ValidateSet('Auto', 'nvidia', 'rtss')][string]$MotorPacer,
    [ValidateSet('', 'Activar', 'Desactivar')][string]$ModoPrudente = '',
    [switch]$RestaurarPerfilesNvidia,
    [switch]$Juegos,
    [switch]$OptimizarJuegos,
    [switch]$Mantener,
    [ValidateSet('', 'Activar', 'Desactivar')][string]$MantenerJuegos = '',
    [ValidateSet('Activar', 'Subir', 'Bloquear', 'Mantener', 'Estado', 'Comprobar', 'Ayuda')][string]$ProteccionAdultos,
    [ValidateSet('Equilibrado', 'Estricto')][string]$NivelProteccion,
    [string[]]$BloquearWeb = @(),
    [int]$Fps,
    [ValidateSet('Automatico', 'VRR', 'Estrobo', 'EstroboSync', 'Fijo')][string]$ModoMonitor,
    [ValidateSet('Auto', 'Si', 'No')][string]$PantallaOled,
    [switch]$Lista,
    [switch]$Revisar,
    [switch]$RestaurarDiario,
    [switch]$Estado,
    [switch]$Conexion,
    [switch]$MiRed,
    [switch]$SinCarga,
    [ValidateSet('Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe')][string]$ConectadoPor,
    [switch]$Novedades,
    [switch]$Recomendado,
    [ValidateSet('Seguro', 'Rendimiento', 'Extremo')][string]$Perfil,
    [string[]]$Aplicar = @(),
    [string[]]$QuitarApps = @(),
    [string]$Dns,
    [string[]]$Instalar = @(),
    [string[]]$Deshacer = @(),
    [switch]$DeshacerTodo,
    [switch]$Desinstalar,
    [string]$Exportar,
    [string]$Importar,
    [switch]$Simular,
    [switch]$Si,
    [switch]$AceptoRiesgos,
    [switch]$SinPuntoDeRestauracion,
    [switch]$Consola
)

# First of all, and with nothing but cmdlets: with an application control policy, PowerShell refuses
# almost everything below with errors that explain nothing.
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host 'Este PC limita los scripts de PowerShell con una directiva de seguridad (Control de aplicaciones o AppLocker), así que Win Juicer no puede funcionar aquí. No es un fallo de tu copia. Si el PC es de tu empresa o de tu centro de estudios, pregunta a quien lo administra.' -ForegroundColor Yellow
    exit 1
}

$ErrorActionPreference = 'Stop'

# One value as the Windows command line (CommandLineToArgvW, what powershell.exe -File parses)
# will read it back: in double quotes, a run of backslashes before a quote is doubled and the
# quote escaped, and a run before the closing quote is doubled too. Without that, a path ending
# in a backslash swallows the closing quote and a value with a quote splits in two.
function ConvertTo-JuicerCommandLineArgument {
    param([AllowEmptyString()][string]$Value)
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)\z', '$1$1')
    '"' + $escaped + '"'
}

# The arguments that open this script again, as administrator or in the kind of thread the window needs.
function Get-JuicerRelaunchArguments {
    param([Parameter(Mandatory)][string]$Script, [System.Collections.IDictionary]$Bound = @{})
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA'
    # What an action (-Lista, -Diagnostico) writes would close with its console before anybody could
    # read it. The window and the text menu (-Consola on its own) have their own way out: with
    # -NoExit, «0 Salir» would leave an administrator PowerShell open.
    if (@($Bound.Keys | Where-Object { $_ -notin 'Consola', 'Verbose', 'Debug' }).Count -gt 0) { '-NoExit' }
    '-File'
    ConvertTo-JuicerCommandLineArgument $Script
    foreach ($kv in $Bound.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($kv.Value) { "-$($kv.Key)" }
        } else {
            "-$($kv.Key)"
            ConvertTo-JuicerCommandLineArgument (@($kv.Value) -join ',')
        }
    }
}

# The window in a process whose console nobody sees: conhost.exe --headless, which exists since
# Windows 10 2004 (build 19041; null before that, and from the PowerShell ISE, which has no console to
# hide). Hiding the console from inside does not work when Windows Terminal is the one showing it. Pure.
function Get-JuicerHeadlessWindowCommand {
    param([Parameter(Mandatory)][string]$Script, [Parameter(Mandatory)][string]$PowerShell, [int]$Build, [string]$SystemRoot = $env:SystemRoot)
    if ($Build -lt 19041 -or $PowerShell -notmatch '[\\/](powershell|pwsh)\.exe$') { return $null }
    @{
        Execute = $SystemRoot.TrimEnd('\') + '\System32\conhost.exe'
        Argument = '--headless ' + (ConvertTo-JuicerCommandLineArgument $PowerShell) + ' -NoProfile -ExecutionPolicy Bypass -STA -File ' + (ConvertTo-JuicerCommandLineArgument $Script)
    }
}

# How long to go on waiting for the window and what to say meanwhile. Pure. Quiet: seconds since its last
# sign of life. Signs: how many it has given; the first, when it starts reading; the second, with all its
# files read. Without any, TimeoutSec; a PC that is only slow gets more time, but not for ever.
function Get-JuicerWindowWait {
    param([double]$Elapsed, [double]$Quiet, [int]$Signs, [int]$TimeoutSec = 40, [int]$AfterSignSec = 90, [int]$MaxSec = 180)
    $text = ''
    if ($Elapsed -ge 8) { $text = '  Sigue abriéndose. La primera vez, o en un equipo lento, puede tardar un minuto.' }
    if ($Elapsed -ge 25 -and $Signs -ge 2) { $text = '  Ya falta poco.' }
    $limit = if ($Signs -gt 0) { $AfterSignSec } else { $TimeoutSec }
    @{ Stop = ($Quiet -ge $limit -or $Elapsed -ge $MaxSec); Text = $text }
}

# Runs that command and waits for it to say that the window is on screen. $true when it is. If it
# ends without saying so, or it stops giving signs of life, it is stopped and the answer is $false: whoever
# calls opens the window itself. It must never leave anybody without a window.
function Open-JuicerHeadlessWindow {
    param([Parameter(Mandatory)][hashtable]$Command, [int]$TimeoutSec = 40, [int]$AfterSignSec = 90, [int]$MaxSec = 180)
    $token = [guid]::NewGuid().ToString('N')
    $shown = $false
    $ready = $null
    $loading = $null
    $child = $null
    try {
        # The one that says «still loading». Without it, the wait is the one there always was.
        try {
            $loading = New-Object Threading.EventWaitHandle ($false, [Threading.EventResetMode]::AutoReset, "Local\WinJuicer-cargando-$token")
        } catch {
            Write-Verbose "Sin señal de que se está cargando: $_"
        }
        $ready = New-Object Threading.EventWaitHandle ($false, [Threading.EventResetMode]::ManualReset, "Local\WinJuicer-ventana-$token")
        # A variable the new process inherits, and not one more parameter: it is nobody else's business.
        $env:WINJUICER_SINCONSOLA = $token
        $child = Start-Process -FilePath $Command.Execute -ArgumentList $Command.Argument -PassThru
        Remove-Item Env:WINJUICER_SINCONSOLA -ErrorAction SilentlyContinue
        $watch = [Diagnostics.Stopwatch]::StartNew()
        [Threading.WaitHandle[]]$handles = @($ready, $loading | Where-Object { $_ })
        $signs = 0
        $lastSign = 0
        $said = ''
        while (-not $shown) {
            # The first that is on: with both, the window's.
            $which = [Threading.WaitHandle]::WaitAny($handles, 250)
            $shown = $which -eq 0
            if ($which -eq 1) { $signs++; $lastSign = $watch.Elapsed.TotalSeconds }
            $wait = Get-JuicerWindowWait -Elapsed $watch.Elapsed.TotalSeconds -Quiet ($watch.Elapsed.TotalSeconds - $lastSign) -Signs $signs -TimeoutSec $TimeoutSec -AfterSignSec $AfterSignSec -MaxSec $MaxSec
            if (-not $shown -and $wait.Text -and $wait.Text -ne $said) { $said = $wait.Text; Write-Host $said }
            if (-not $shown -and $wait.Stop) {
                # One last look: a window that has just come out is not closed.
                $shown = $ready.WaitOne(0)
                break
            }
            if (-not $shown -and $child.HasExited) {
                # It may have opened and closed between one look and the next.
                $shown = $ready.WaitOne(0)
                break
            }
        }
    } catch {
        Write-Verbose "La ventana sin consola no se pudo abrir: $_"
    } finally {
        Remove-Item Env:WINJUICER_SINCONSOLA -ErrorAction SilentlyContinue
        if ($ready) { $ready.Dispose() }
        if ($loading) { $loading.Dispose() }
    }
    if (-not $shown -and $child) {
        # Nothing has been changed yet: it was only opening. /T, because PowerShell hangs from conhost.
        $ErrorActionPreference = 'SilentlyContinue'
        & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $child.Id /T /F 2>$null | Out-Null
        [void]$child.WaitForExit(5000)
    }
    $shown
}

# Whether all that was asked for is «Necesito ayuda ahora», which only reads: with anything else beside
# it, it goes the way of everything else.
function Test-JuicerPlainRun {
    param([System.Collections.IDictionary]$Bound)
    $asked = @($Bound.Keys | Where-Object { $_ -notin 'Verbose', 'Debug' })
    $asked.Count -eq 1 -and $asked[0] -eq 'ProteccionAdultos' -and $Bound['ProteccionAdultos'] -eq 'Ayuda'
}

# What there is instead of the guide when it cannot be opened (its files are being changed, or are not
# whole and only an administrator can put them back): the least somebody needs then, and not an error.
function Write-JuicerPlainFailure {
    Write-Host ''
    Write-Host '  Ahora mismo no se puede abrir la guía. Vuelve a probar en un minuto.' -ForegroundColor Yellow
    Write-Host '  Mientras tanto: levántate, sal de la habitación y deja lejos el móvil. Son 10 minutos.'
    Write-Host '  Escribe o llama a alguien, aunque sea para hablar de otra cosa.'
    Write-Host '  En España, el 024 atiende gratis las 24 horas si tienes pensamientos de suicidio, y el 112 las emergencias.'
    Write-Host '  En México, la Línea de la Vida, 800 911 2000, y el 911. En otro país, su servicio de salud.'
    Write-Host ''
}

# The copy in Program Files changes its src folder for a new one when a newer Win Juicer opens, and a
# task may start at that very instant, or after a power cut in the middle of it. It gives it a moment
# and, if src is still not whole, puts back the previous one, which stays next to it until the end
# (see Install-JuicerCopy). Without this, the protection's task would run without the protection.
function Repair-JuicerSourceFolder {
    param([Parameter(Mandatory)][string]$Root, [int]$WaitSec = 3)
    $live = Join-Path $Root 'src'
    $old = Join-Path $Root 'src.viejo'
    $probe = Join-Path $live 'Shield.ps1'
    if ((Test-Path -LiteralPath $probe) -or -not ((Test-Path -LiteralPath $old) -or (Test-Path -LiteralPath (Join-Path $Root 'src.nuevo')))) { return }
    Start-Sleep -Seconds $WaitSec
    if ((Test-Path -LiteralPath $probe) -or -not (Test-Path -LiteralPath (Join-Path $old 'Shield.ps1'))) { return }
    try {
        if (Test-Path -LiteralPath $live) { Remove-Item -LiteralPath $live -Recurse -Force -ErrorAction Stop }
        [IO.Directory]::Move($old, $live)
    } catch {
        Write-Warning "No se pudo recuperar la carpeta src de ${Root}: $_"
    }
}

if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
    Write-Host 'Win Juicer sólo funciona en Windows.' -ForegroundColor Red
    exit 1
}

# Paths as the folder this window is in sees them: the elevated copy starts in System32,
# and .NET file calls never follow Set-Location.
foreach ($k in 'Informe', 'Exportar', 'Importar') {
    if ($PSBoundParameters.ContainsKey($k) -and $PSBoundParameters[$k]) {
        $PSBoundParameters[$k] = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$PSBoundParameters[$k])
    }
}

# Set only by the process that opened this one to have the window without a console: see
# Open-JuicerHeadlessWindow. Read and cleared here, or everything opened from the window would inherit it.
$windowSignal = ''
if ($env:WINJUICER_SINCONSOLA) {
    if ($env:WINJUICER_SINCONSOLA -match '^[0-9a-f]{32}$') { $windowSignal = $env:WINJUICER_SINCONSOLA }
    Remove-Item Env:WINJUICER_SINCONSOLA
}
# The first sign of life: reading all of Win Juicer is the longest silence. The next ones come from the
# module (Send-JuicerLoadingSignal).
if ($windowSignal) {
    try {
        $loadingSign = [Threading.EventWaitHandle]::OpenExisting("Local\WinJuicer-cargando-$windowSignal")
        [void]$loadingSign.Set()
        $loadingSign.Dispose()
    } catch {
        Write-Verbose "Nadie espera señales de la ventana: $_"
    }
}

# The window is WPF, which only runs on a single-threaded apartment.
$window = -not $Consola -and @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Consola', 'Verbose', 'Debug' }).Count -eq 0
$sta = [Threading.Thread]::CurrentThread.GetApartmentState() -eq [Threading.ApartmentState]::STA
$principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
$admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# «Necesito ayuda ahora» on its own changes nothing, so it asks for no permission: whoever left the
# administrator's password with somebody else can still open it. Written either way: only this decides it.
$plain = Test-JuicerPlainRun $PSBoundParameters
$env:WINJUICER_SOLOLECTURA = $(if ($plain) { '1' } else { $null })
if (-not $plain -and (-not $admin -or ($window -and -not $sta))) {
    # Relaunch elevated with the same arguments and the same PowerShell.
    $arguments = @(Get-JuicerRelaunchArguments $PSCommandPath $PSBoundParameters)
    try {
        if ($admin) {
            Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $arguments | Out-Null
        } else {
            Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $arguments -Verb RunAs | Out-Null
        }
        exit 0
    } catch {
        Write-Host 'Win Juicer necesita permisos de administrador para cambiar la configuración del sistema.' -ForegroundColor Red
        exit 1
    }
}

# Downloaded as a zip, every file carries the mark of the web; clearing it
# once saves a security prompt next time. (With a signal, the process that opened this one has just done it.)
if (-not $windowSignal -and -not $plain) {
    $marked = $false
    # Outside Windows, or on a disk that is not NTFS, there are no marks to look at.
    $mark = @{ LiteralPath = (Join-Path $PSScriptRoot 'WinJuicer.psm1'); Stream = 'Zone.Identifier'; ErrorAction = 'SilentlyContinue' }
    try { $marked = $null -ne (Get-Item @mark) } catch { Write-Verbose 'Sin marca de internet' }
    if ($marked) { Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue }
}

try { $Host.UI.RawUI.WindowTitle = $(if ($plain) { 'Un momento' } else { 'Win Juicer' }) } catch { Write-Verbose 'Sin título de ventana' }

# The window without a console behind it: an empty console next to it confuses, and closing it ends
# Win Juicer in the middle of whatever it is doing. WINJUICER_CONSOLA_VISIBLE=1 leaves it as it was.
$tried = 0
if ($window -and -not $windowSignal) {
    if ($env:WINJUICER_CONSOLA_VISIBLE -ne '1') {
        $headless = Get-JuicerHeadlessWindowCommand -Script $PSCommandPath -PowerShell (Get-Process -Id $PID).Path -Build ([Environment]::OSVersion.Version.Build)
        if ($headless) {
            Write-Host '  Abriendo Win Juicer… Esta ventana se cierra sola.'
            $opening = [Diagnostics.Stopwatch]::StartNew()
            if (Open-JuicerHeadlessWindow $headless) { exit 0 }
            $tried = [Math]::Max(1, [int]$opening.Elapsed.TotalSeconds)
        }
    }
    Write-Host '  No cierres esta ventana: es Win Juicer trabajando. Se cierra sola cuando cierres Win Juicer.' -ForegroundColor Yellow
}

Repair-JuicerSourceFolder $PSScriptRoot -WarningAction $(if ($plain) { 'SilentlyContinue' } else { 'Continue' })
# The text menu on its own: its console closes with it, so an error waits to be read.
$menu = $Consola -and @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Consola', 'Verbose', 'Debug' }).Count -eq 0
$code = 1
try {
    Import-Module (Join-Path $PSScriptRoot 'WinJuicer.psm1') -Force
    if ($windowSignal) { Set-JuicerWindowSignal $windowSignal }
    if ($tried -gt 0) { Write-JuicerLog "La ventana sin consola no salió en $tried s: se abre desde la consola (segundo intento)" }
    $code = [int]@(Start-Juicer @PSBoundParameters)[-1]
    if ($plain) { Wait-JuicerShieldHelpEnd }
} catch {
    if (-not $menu -and -not $plain) { throw }
    if ($plain) {
        Write-Verbose "Sin la guía: $_"
        Write-JuicerPlainFailure
        if (-not [Console]::IsInputRedirected) { [void](Read-Host '  Pulsa Intro para cerrar') }
    } else {
        Write-Host "  Win Juicer se ha cerrado por un error: $_" -ForegroundColor Red
    }
} finally {
    $env:WINJUICER_SOLOLECTURA = $null
}
if ($menu -and $code -ne 0) { [void](Read-Host '  Pulsa Intro para cerrar') }
exit $code
