# The advisor: which tweaks suit this machine, from what it is made of. A
# desktop has no battery to save, a laptop does; a dual-CCD X3D needs the
# Balanced plan that everyone else is better off without; with a hard disk
# the indexer competes with everything, with an SSD it does not matter. Each
# verdict comes with its reason, and none of them changes anything: they
# only decide what «Recomendado para este equipo» selects.
#
# Recomendado     worth applying here.
# Opcional        depends on how you use the PC; read the cost.
# NoRecomendado   on this machine it costs more than it gives, or does nothing.

function New-JuicerVerdict {
    param([string]$Verdict, [string]$Reason)
    @{ Verdict = $Verdict; Reason = $Reason }
}

function Test-JuicerAnyGpu {
    param([hashtable]$Hw, [scriptblock]$Where)
    @($Hw.Gpus | Where-Object $Where).Count -gt 0
}

# One rule per tweak that depends on the hardware. Tweaks without a rule
# follow their level: Seguro is recommended, the rest optional.
function Get-JuicerAdviceRule {
    param([string]$Id, [hashtable]$Hw)
    $c = $Hw.Cpu
    $ramGb = [Math]::Round($Hw.RamBytes / 1GB)
    $discrete = Test-JuicerAnyGpu $Hw { $_.Discrete }
    $hdd = $Hw.SystemDisk -and $Hw.SystemDisk.Media -eq 'HDD'
    # Windows 10 (build known and before the first Windows 11): a couple of rules differ there.
    $win10 = [int]$Hw.Build -gt 0 -and [int]$Hw.Build -lt 22000
    $modest = -not $discrete -or ($c.Threads -gt 0 -and $c.Threads -le 4) -or ($ramGb -gt 0 -and $ramGb -le 8)
    switch ($Id) {
        'energia.plan' {
            if ($c.DualCcdX3D) { return New-JuicerVerdict 'NoRecomendado' "Tu $($c.Name) necesita el plan Equilibrado para aparcar el CCD sin 3D V-Cache." }
            if ($Hw.Laptop -and $win10) { return New-JuicerVerdict 'NoRecomendado' 'En un portátil cuesta batería y temperatura; con Windows 10 usa «Modo de energía: mejor rendimiento» (ajuste «energia.modo») enchufado.' }
            if ($Hw.Laptop) { return New-JuicerVerdict 'NoRecomendado' 'En un portátil cuesta batería y temperatura; usa el modo de energía de Windows o el del fabricante.' }
            return New-JuicerVerdict 'Recomendado' 'Sobremesa: no hay batería que cuidar, y puede mejorar los mínimos de FPS. Mídelo antes y después.'
        }
        'energia.modo' {
            if ($Hw.ModernStandby) { return New-JuicerVerdict 'Recomendado' 'Tu equipo usa Modern Standby: es el único control de rendimiento que Windows respeta. Aplícalo enchufado.' }
            if ($Hw.Laptop -and $win10) { return New-JuicerVerdict 'Recomendado' 'Con Windows 10 es la forma de ganar rendimiento en un portátil sin dejar un plan de máximo rendimiento puesto: el deslizador del icono de la batería, en «Mejor rendimiento». Es por fuente de energía: aplícalo enchufado.' }
            if ($Hw.Laptop) { return New-JuicerVerdict 'Opcional' 'Funciona con el plan Equilibrado y es por fuente de energía: aplícalo enchufado, y sólo si juegas con el cargador puesto.' }
            if ($c.DualCcdX3D) { return New-JuicerVerdict 'NoRecomendado' "Tu $($c.Name) reparte los juegos entre sus dos CCD con la energía en Equilibrado: déjala así." }
            return New-JuicerVerdict 'NoRecomendado' 'En un sobremesa manda el plan de energía; este control sólo añade lo que el plan Win Juicer ya hace.'
        }
        'energia.limitacion' {
            if ($Hw.Laptop) { return New-JuicerVerdict 'Opcional' 'En portátil cuesta batería: sólo si juegas enchufado con OBS o Discord a la vista.' }
            if ($c.Hybrid) { return New-JuicerVerdict 'Recomendado' 'Procesador híbrido: evita que OBS, Discord o el navegador acaben en los núcleos de eficiencia mientras juegas.' }
            return New-JuicerVerdict 'Opcional' 'Tu procesador no tiene núcleos de eficiencia: enchufado, apenas se nota.'
        }
        'energia.hibernar' {
            if ($Hw.Laptop -and $Hw.ModernStandby) { return New-JuicerVerdict 'Opcional' 'Tu portátil usa Modern Standby, que gasta más en suspensión: si lo dejas suspendido horas en la mochila, evita encontrarte la batería a cero.' }
            if ($Hw.Laptop) { return New-JuicerVerdict 'Opcional' 'Si sueles dejarlo suspendido horas sin cargador, evita encontrarte la batería a cero. Si lo abres a menudo pasadas esas horas, tarda unos segundos más.' }
            return New-JuicerVerdict 'NoRecomendado' 'Un sobremesa no tiene batería que se vacíe.'
        }
        'disco.sensor' {
            return New-JuicerVerdict 'Opcional' 'Útil si el disco va justo de espacio y no limpias a mano; si tienes de sobra, no hace falta.'
        }
        'juegos.modo' {
            if ($c.DualCcdX3D) { return New-JuicerVerdict 'Recomendado' "Imprescindible en tu $($c.Name): el reparto entre CCD depende de él." }
        }
        'juegos.vrr' {
            if ($Hw.Monitor -and $Hw.Monitor.Vrr) { return New-JuicerVerdict 'Recomendado' "Tu monitor tiene $($Hw.Monitor.Vrr.Kind): así la usan también los juegos DirectX 11 a pantalla completa que no la piden." }
            if ($Hw.RefreshMax -gt 60) { return New-JuicerVerdict 'Recomendado' "Tu pantalla llega a $($Hw.RefreshMax) Hz: a esas frecuencias casi todas tienen G-Sync o FreeSync, y así la usan también los juegos DirectX 11 a pantalla completa que no la piden." }
            if ($Hw.RefreshMax -gt 0) { return New-JuicerVerdict 'NoRecomendado' 'Tu pantalla va a 60 Hz: casi ninguna de 60 Hz tiene frecuencia variable, así que no cambia nada.' }
            return New-JuicerVerdict 'Opcional' 'Sólo si tu pantalla tiene G-Sync o FreeSync.'
        }
        'juegos.hags' {
            if (Test-JuicerAnyGpu $Hw { $_.FrameGen }) { return New-JuicerVerdict 'Recomendado' 'Tu gráfica RTX 40 o posterior lo necesita para la generación de fotogramas de DLSS.' }
            if (Test-JuicerAnyGpu $Hw { $_.Discrete -and $_.Hags -eq $true }) { return New-JuicerVerdict 'Recomendado' 'Tu gráfica lo admite: algo menos de carga en el procesador.' }
            if ($discrete -and -not (Test-JuicerAnyGpu $Hw { $_.Discrete -and $_.Hags -ne $false })) { return New-JuicerVerdict 'NoRecomendado' 'Tu gráfica no lo admite: Windows lo ignoraría.' }
            if (-not $discrete -and @($Hw.Gpus).Count -gt 0) { return New-JuicerVerdict 'Opcional' 'Con gráfica integrada apenas se nota.' }
            return New-JuicerVerdict 'Opcional' 'No se sabe si tu gráfica lo admite; si no, Windows lo ignora.'
        }
        'juegos.grabacion' {
            # Windows ships it off: only where somebody turned it on is there anything to gain.
            $recording = $null
            try { $recording = Get-JuicerGameDvrState } catch { Write-Verbose "Sin datos de la grabación de Game Bar: $_" }
            if (-not $recording) { return New-JuicerVerdict 'Opcional' 'Windows no está grabando en segundo plano: aquí no ganas FPS.' }
            if (-not $Hw.Laptop -or $discrete) { return New-JuicerVerdict 'Recomendado' 'Está grabando en segundo plano: cuesta FPS aunque nunca guardes un clip; NVIDIA, AMD y OBS graban mejor.' }
            return New-JuicerVerdict 'Recomendado' 'Está grabando en segundo plano, y sin gráfica dedicada codificar vídeo todo el rato pesa todavía más.'
        }
        'audio.latencia' {
            $info = Get-JuicerAudioInfo
            if ($info -and $info.Bluetooth) { return New-JuicerVerdict 'NoRecomendado' 'Tu salida de audio es Bluetooth: añade 100-300 ms por su cuenta, y esto sólo quita unos 5-7.' }
            if ($Hw.Laptop) { return New-JuicerVerdict 'Opcional' 'Quita unos 5-7 ms de latencia de audio, pero mantiene el audio despierto: en un portátil cuesta algo de batería.' }
            return New-JuicerVerdict 'Opcional' 'Quita unos 5-7 ms de latencia de audio a todos los programas; se nota en juegos de ritmo o de puntería con sonido, no en los FPS.'
        }
        'juegos.raton' {
            return New-JuicerVerdict 'Opcional' 'Si juegas a shooters o a cualquier cosa de puntería, sí: el mismo gesto, el mismo giro. En el escritorio quizá subas la velocidad del puntero.'
        }
        'juegos.teclas' {
            return New-JuicerVerdict 'Recomendado' 'La accesibilidad sigue como la tengas; sólo desaparece el atajo que saca del juego al pulsar Mayús cinco veces.'
        }
        'ui.animaciones' {
            if ($modest) { return New-JuicerVerdict 'Recomendado' 'Equipo modesto: aquí se nota.' }
            return New-JuicerVerdict 'Opcional' 'Con tu equipo no da FPS: sólo hace que Windows responda antes. Cuestión de gusto.'
        }
        'ui.transparencia' {
            if (-not $discrete -and @($Hw.Gpus).Count -gt 0) { return New-JuicerVerdict 'Recomendado' 'Gráfica integrada: la transparencia le quita trabajo útil.' }
            return New-JuicerVerdict 'Opcional' 'Tu gráfica dedicada ni lo nota: es sólo estética.'
        }
        'ui.menu' {
            return New-JuicerVerdict 'Opcional' 'Cuestión de gusto. Si el clic derecho tarda en abrirse, el clásico es instantáneo.'
        }
        'ui.carpetas' {
            if ($hdd) { return New-JuicerVerdict 'Recomendado' 'Windows está en un disco duro: leer cada carpeta para decidir su vista es lo que más tarda al abrirlas.' }
            return New-JuicerVerdict 'Opcional' 'Se nota en carpetas con miles de archivos (Descargas, mods, fotos); si las tuyas son pequeñas, no cambia nada.'
        }
        'ui.busqueda' {
            return New-JuicerVerdict 'Opcional' 'Si nunca buscas en la web desde Inicio, la búsqueda deja de esperar a internet. A cambio, el Explorador no te sugerirá lo que buscaste antes.'
        }
        'ui.widgets' {
            if ($win10) { return New-JuicerVerdict 'Recomendado' '«Noticias e intereses» de la barra de tareas se actualiza desde internet en segundo plano y gasta CPU, RAM y batería sin que lo mires.' }
            if ($ramGb -gt 0 -and $ramGb -le 16) { return New-JuicerVerdict 'Recomendado' "Con $ramGb GB de RAM, liberar 100-300 MB se nota." }
            return New-JuicerVerdict 'Opcional' "Con $ramGb GB de RAM no te falta memoria: quítalos si no los miras."
        }
        'fondo.apps' {
            if ($ramGb -gt 0 -and $ramGb -le 8) { return New-JuicerVerdict 'Recomendado' "Con $ramGb GB de RAM, cada proceso de fondo cuenta." }
            return New-JuicerVerdict 'Opcional' 'Con RAM de sobra sólo compensa si no usas apps de la Tienda que te avisan con la ventana cerrada (Enlace Móvil, WhatsApp, Correo).'
        }
        'fondo.recall' {
            return New-JuicerVerdict 'Opcional' 'Sólo hace algo en los PC Copilot+ con Recall activado; en el resto no cambia nada.'
        }
        'fondo.servicios' {
            if ($modest) { return New-JuicerVerdict 'Recomendado' 'Equipo modesto: uno o dos procesos menos desde el arranque, sin romper nada habitual.' }
            return New-JuicerVerdict 'Opcional' 'Ganancia pequeña en tu equipo, aunque tampoco rompe nada habitual.'
        }
        'fondo.telemetria' {
            if ($Hw.Insider) { return New-JuicerVerdict 'NoRecomendado' 'Estás en Windows Insider, que lo necesita.' }
            if ($win10) { return New-JuicerVerdict 'NoRecomendado' 'En Windows 10 puede impedir inscribirse en las actualizaciones de seguridad extendidas (ESU).' }
        }
        'fondo.indexado' {
            if ($hdd) { return New-JuicerVerdict 'Recomendado' 'Tu Windows está en un disco duro mecánico: el indexador compite con todo lo demás por el disco.' }
            return New-JuicerVerdict 'NoRecomendado' 'Con SSD el indexador apenas consume, y la búsqueda se volvería lenta.'
        }
        'fondo.impresion' {
            if (@($Hw.Printers).Count -eq 0) { return New-JuicerVerdict 'Recomendado' 'No tienes impresoras instaladas.' }
            return New-JuicerVerdict 'NoRecomendado' "Tienes impresora: $(@($Hw.Printers) -join ', ')."
        }
        'fondo.edge' {
            if ($Hw.Edge -and $ramGb -gt 0 -and $ramGb -le 16) { return New-JuicerVerdict 'Recomendado' "Con $ramGb GB de RAM, que Edge no esté cargado sin usarlo se nota." }
            return New-JuicerVerdict 'Opcional' 'Si no usas Edge, ganas memoria sin perder nada; si es tu navegador, abrirá un poco más despacio.'
        }
        'disco.ultimoacceso' {
            if ($hdd) { return New-JuicerVerdict 'Recomendado' 'Con disco duro mecánico, cada escritura de menos cuenta; en discos grandes Windows puede tenerlo ya desactivado.' }
            return New-JuicerVerdict 'Opcional' 'Con SSD la diferencia es mínima.'
        }
        'disco.nombres83' {
            if ($hdd) { return New-JuicerVerdict 'Recomendado' 'Con disco duro mecánico, crear archivos sale más caro.' }
            return New-JuicerVerdict 'Opcional' 'Con SSD la diferencia es mínima; ayuda algo con juegos de miles de archivos pequeños.'
        }
        'red.nagle' {
            return New-JuicerVerdict 'Opcional' 'Sólo cambia algo en juegos que usan TCP, como algunos MMO (Final Fantasy XIV). Los shooters usan UDP.'
        }
        'privacidad.consumidor' {
            return New-JuicerVerdict 'Opcional' 'Si no te interesan las apps que Windows propone por su cuenta, no pierdes nada.'
        }
        'privacidad.copilot' {
            return New-JuicerVerdict 'Opcional' 'Sólo quita el panel antiguo y su botón. La app, si la tienes, se quita en Debloat.'
        }
        'update.reinicio' {
            if ($Hw.Home) { return New-JuicerVerdict 'NoRecomendado' 'Windows Home no lo admite: elige tú las horas activas en Configuración > Windows Update.' }
            if (-not $Hw.Laptop) { return New-JuicerVerdict 'Recomendado' 'En un sobremesa que se queda encendido, los reinicios de Windows Update quedan para la madrugada.' }
            return New-JuicerVerdict 'Opcional' 'Si lo usas de 8:00 a 2:00, Windows Update no lo reiniciará en esas horas. Fuera de ellas, sí puede.'
        }
        'privacidad.ubicacion' {
            if ($Hw.Laptop) { return New-JuicerVerdict 'Opcional' 'En un portátil, «Buscar mi dispositivo» y la hora automática por ubicación pueden venirte bien.' }
            return New-JuicerVerdict 'Recomendado' 'Un sobremesa no se mueve: la ubicación no le sirve de nada.'
        }
        'privacidad.telemetria' {
            if ($Hw.Insider) { return New-JuicerVerdict 'NoRecomendado' 'Estás en Windows Insider, que necesita los datos de diagnóstico.' }
            return New-JuicerVerdict 'Recomendado' 'Desactiva las tareas de CompatTelRunner: lo normal es que sus picos de disco y CPU desaparezcan.'
        }
        'update.drivers' {
            if ($discrete) { return New-JuicerVerdict 'Recomendado' "Tienes gráfica dedicada: que Windows Update no sustituya el driver que instalaste del fabricante.$(if ($Hw.Home) { ' En Windows Home puede no respetarse.' })" }
            return New-JuicerVerdict 'Opcional' 'Con gráfica integrada, Windows Update suele traer el driver correcto: mejor dejarlo.'
        }
        'update.diferir' {
            if ($Hw.Home) { return New-JuicerVerdict 'NoRecomendado' 'Windows Home lo ignora.' }
            $s = $Hw.Support
            if ($s -and ($s.Windows10 -or ($s.End - (Get-Date)).TotalDays -lt 180)) {
                return New-JuicerVerdict 'NoRecomendado' ('Tu versión ({0}) deja de recibir parches el {1}: lo que toca es instalar la siguiente, no retrasarla.' -f $s.Version, $s.End.ToString('d'))
            }
            if ($s -and -not $s.Business) { return New-JuicerVerdict 'Opcional' 'Estabilidad a cambio de recibir las novedades un año más tarde. En Pro cada versión tiene dos años de parches, así que con el retraso llegas justo al final: la revisión avisa cuando queden menos de 90 días.' }
            return New-JuicerVerdict 'Opcional' 'Estabilidad a cambio de recibir las novedades de Windows un año más tarde. Los parches de seguridad siguen llegando.'
        }
        'seguridad.integridad' {
            if (-not $Hw.Laptop -and $discrete) { return New-JuicerVerdict 'Opcional' 'Equipo de juego: ganas rendimiento, pierdes una protección del núcleo. Decide tú.' }
            return New-JuicerVerdict 'NoRecomendado' 'En este equipo la seguridad pesa más que la ganancia.'
        }
        'seguridad.hipervisor' {
            if ($Hw.Wsl -or $Hw.Docker) { return New-JuicerVerdict 'NoRecomendado' 'Usas WSL o Docker, que lo necesitan.' }
            return New-JuicerVerdict 'Opcional' 'Sólo si no usas WSL 2, Hyper-V, Sandbox ni Docker.'
        }
        'apps.onedrive' {
            if ($Hw.OneDrive.Kfm) { return New-JuicerVerdict 'NoRecomendado' 'Tus carpetas están dentro de OneDrive.' }
            if ($Hw.OneDrive.SignedIn) { return New-JuicerVerdict 'Opcional' 'Tienes la sesión iniciada: si lo usas para copias, déjalo.' }
            if ($Hw.OneDrive.Installed) { return New-JuicerVerdict 'Recomendado' 'Está instalado pero sin cuenta: arranca con Windows para nada.' }
        }
    }
    $null
}

function Get-JuicerAdvice {
    param([Parameter(Mandatory)][hashtable]$Hw, [object[]]$Tweaks)
    if (-not $Tweaks) { $Tweaks = @(Get-JuicerCatalog) }
    $advice = @{}
    foreach ($t in $Tweaks) {
        $v = Get-JuicerAdviceRule $t.Id $Hw
        if (-not $v) {
            $v = switch ([int]$t.Level) {
                1 { New-JuicerVerdict 'Recomendado' $(if ([string]$t.Cost -like 'Ninguno*') { 'Conviene en cualquier equipo y no cuesta nada.' } else { 'Conviene en cualquier equipo; mira qué cuesta.' }) }
                3 { New-JuicerVerdict 'Opcional' 'Extremo: lee qué pierdes.' }
                0 { New-JuicerVerdict 'Opcional' 'A tu gusto.' }
                default { New-JuicerVerdict 'Opcional' 'Depende de cómo uses el equipo: lee qué cuesta.' }
            }
        }
        $advice[$t.Id] = $v
    }
    $advice
}

# What «Recomendado para este equipo» selects: catalog tweaks recommended
# here. Nothing à la carte: tastes, parts of Windows and uninstalling
# OneDrive are only done when picked one by one, and never the Extreme level
# (Level 3), which is chosen knowing its cost; same as the home screen.
function Get-JuicerRecommendedTweaks {
    param([Parameter(Mandatory)][hashtable]$Hw)
    $advice = Get-JuicerAdvice $Hw
    @(Get-JuicerCatalog | Where-Object { $_.Level -ge 1 -and $_.Level -lt 3 -and $advice[$_.Id].Verdict -eq 'Recomendado' })
}

# Of a list of tweaks, the ones that are not a good idea on this PC, as @{ Id; Title; Reason }: for whoever
# picks a whole profile by its level, which knows nothing about the PC. Advice is Get-JuicerAdvice's; without
# it there is nothing to say. The Extreme level is left out: each of those is confirmed on its own.
function Get-JuicerAdvisedAgainst {
    param([object[]]$Tweaks = @(), [hashtable]$Advice)
    if (-not $Advice) { return }
    foreach ($t in @($Tweaks | Where-Object { $_ -and [int]$_.Level -in 1, 2 })) {
        $v = $Advice[[string]$t.Id]
        if ($v -and $v.Verdict -eq 'NoRecomendado') { @{ Id = [string]$t.Id; Title = [string]$t.Title; Reason = [string]$v.Reason } }
    }
}
