package com.secretsavior.guard

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.PixelFormat
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Toast
import androidx.core.content.ContextCompat
import com.secretsavior.data.Store
import com.secretsavior.filter.SystemDns
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.abs

/**
 * El guardián. Todo local; nada de lo que ve se guarda ni se envía. "Cerrar" es mandar al inicio.
 *
 *  - Siempre que hay bloqueo: cierra X, el texto pornográfico que se escribe donde se busca, y el
 *    navegador si su barra de direcciones apunta a un sitio bloqueado o si lleva un rato sin filtro.
 *  - Sólo con protección básica: cierra las pantallas del sistema desde las que se apagaría la
 *    protección (ficha de la app, desinstalar, administradores, accesibilidad, VPN, DNS privado).
 *    Con la app propietaria del dispositivo es Android quien se niega, y Ajustes ni se mira.
 *
 * Qué eventos se piden y a qué apps lo decide [Watch]; qué se hace con una pantalla del sistema,
 * [Policy]. Ninguno de los dos usa Android y se prueban aparte. Reconocer una pantalla no depende
 * del idioma: ver [Labels], [WinKind] y los ids de las vistas.
 */
class GuardService : AccessibilityService() {

    private val handler = Handler(Looper.getMainLooper())

    /**
     * Todo lo que entra al guardián (eventos, Runnables, receptores, toques) pasa por aquí: una
     * excepción no puede llegar al sistema porque mataría el proceso. Si hay una capa grande puesta
     * se vuelve a armar su tope, que es lo único que no puede quedar sin programar: atascada,
     * dejaría el teléfono sin poder tocarse.
     */
    private inline fun guarded(where: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            if (t is java.util.concurrent.CancellationException) throw t
            Safe.failed(where, t)
            safely("rearmar tope") { rearmCoverTimeout() }
        }
    }

    private fun rearmCoverTimeout() {
        if (cover == null) return
        handler.removeCallbacks(coverTimeout)
        handler.postDelayed(coverTimeout, maxOf(0L, coverDeadline - SystemClock.elapsedRealtime()))
    }

    /** Hilo para lo que no debe ir en el principal: buscar apps, leer recursos. */
    private val bg: ExecutorService by lazy { Executors.newSingleThreadExecutor(NamedThreads("savior-guard-bg")) }

    private fun inBackground(where: String, block: () -> Unit) {
        try {
            bg.execute { safely(where, block) }
        } catch (e: Throwable) {
            // servicio ya parado
        }
    }

    // --- Qué se vigila ---------------------------------------------------------------------

    /** El nivel con el que se está trabajando; se vuelve a preguntar en [applyTier]. */
    private var tier = Tier.NONE

    /** Lo que se le pidió a Android, o null si hay que pedirlo. */
    private var mode: WatchMode? = null
    private var packages: Set<String>? = null

    /** Pantallas del sistema de este teléfono, además de las que [Watch] conoce por su nombre. */
    private var surfaces: Set<String> = emptySet()

    /** Se llama al conectar, al volver a nuestra app, al encender la pantalla y desde [refresh]. */
    private fun applyTier() {
        val now = Protection.tier(this)
        if (now == tier && mode != null) return
        tier = now
        mode = null // si pedirlo falla, se vuelve a intentar con el próximo aviso
        clearSurface()
        if (now == Tier.OWNER) labels = null else refreshLabels() // siendo propietaria no se lee ninguna pantalla
        if (now == Tier.BASIC) {
            // Puede haber una pantalla del sistema abierta desde antes: se mira una vez y se afloja.
            setMode(WatchMode.SURFACE)
            queuePass()
        } else {
            setMode(Watch.restingMode(now))
        }
    }

    /** Cada cambio lo tiene que repartir Android a todas las apps: sólo si de verdad cambia algo. */
    private fun setMode(new: WatchMode) {
        val c = Watch.config(new, packageName, Browsers.all(), surfaces)
        if (new == mode && c.packages == packages) return
        val info = serviceInfo ?: return
        // Va antes que lo demás, y cada vez (consultar un nodo la vuelve a encender): con la caché,
        // Android pide por su cuenta los cambios de contenido a cada app de la lista. Antes de
        // Android 13 no se puede apagar.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) setCacheEnabled(c.cache)
        info.eventTypes = c.events
        info.packageNames = c.packages?.toTypedArray()
        info.notificationTimeout = 0
        info.flags = AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS or
            (if (c.windows) AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS else 0)
        serviceInfo = info
        mode = new
        packages = c.packages
    }

    /** Navegadores y pantallas del sistema instalados. Al terminar se vuelve a dar la lista a Android. */
    private fun refreshPackages() = inBackground("apps vigiladas") {
        Browsers.refresh(applicationContext)
        val found = packageManager.getInstalledApplications(0)
            .filter { it.flags and ApplicationInfo.FLAG_SYSTEM != 0 && Watch.isSurface(it.packageName) }
            .mapTo(HashSet()) { it.packageName }
        handler.post {
            guarded("apps vigiladas") {
                surfaces = surfaces + found
                mode?.let(::setMode)
            }
        }
    }

    override fun onServiceConnected() {
        // Cada paso va aparte: que uno falle no impide los demás.
        safely("modo inicial") {
            mode = null
            applyTier()
        }
        live = this
        safely("apps vigiladas") { refreshPackages() }
        safely("receptor de paquetes") { registerPackageReceiver() }
        safely("receptor de pantalla") { registerScreenReceiver() }
        safely("ronda") { patrol() }
    }

    override fun onDestroy() {
        live = null
        safely("callbacks") { handler.removeCallbacksAndMessages(null) }
        safely("capas") { clearSurface() }
        safely("receptor de pantalla") {
            screenReceiver?.let { unregisterReceiver(it) } // IllegalArgumentException si ya no estaba
        }
        screenReceiver = null
        safely("receptor de paquetes") {
            pkgReceiver?.let { unregisterReceiver(it) }
        }
        pkgReceiver = null
        safely("hilo auxiliar") { bg.shutdown() }
        safely("super.onDestroy") { super.onDestroy() }
    }

    override fun onInterrupt() = Unit

    /** Cambió el idioma (u otra configuración): las palabras de pantalla son otras. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        safely("configuración") { super.onConfigurationChanged(newConfig) }
        guarded("idioma") { if (tier != Tier.OWNER) lab() }
    }

    // --- Idioma ----------------------------------------------------------------------------

    /**
     * Las palabras del idioma actual. Se construye al momento con la tabla incorporada (es poco
     * trabajo) y luego, en un hilo aparte, con lo que se lee de los recursos de Ajustes y de las
     * apps del fabricante; un fallo ahí no importa. Mientras tanto vale la primera.
     */
    @Volatile
    private var labels: Labels? = null
    private var labelsLocale: Locale? = null
    private var ownLabel: String = "Secret Savior"

    private fun lab(): Labels {
        if (resources.configuration.locales.get(0) == labelsLocale) labels?.let { return it }
        return refreshLabels()
    }

    private fun refreshLabels(): Labels {
        val loc = resources.configuration.locales.get(0)
        labelsLocale = loc
        ownLabel = try {
            applicationInfo.loadLabel(packageManager).toString()
        } catch (e: Throwable) {
            "Secret Savior"
        }
        val first = Labels.build(loc.language, loc.script, loc.country, null, ownLabel)
        labels = first
        val own = ownLabel
        inBackground("etiquetas del sistema") {
            val l = Labels.build(loc.language, loc.script, loc.country, systemStrings(), own)
            handler.post { if (labels === first) labels = l }
        }
        return first
    }

    /**
     * Lee un texto de los recursos de otra app. En Android 11+ hace falta que el manifiesto
     * declare el paquete en `<queries>`; sin eso devuelve null y se usa sólo la tabla.
     */
    private fun systemStrings(): ResLookup {
        val cache = HashMap<String, Resources?>()
        return ResLookup { pkg, name ->
            val res = cache.getOrPut(pkg) {
                try {
                    packageManager.getResourcesForApplication(pkg)
                } catch (e: Throwable) {
                    null
                }
            }
            val id = res?.getIdentifier(name, "string", pkg) ?: 0
            if (id != 0) res?.getString(id) else null
        }
    }

    // --- Avisos del sistema ------------------------------------------------------------------

    private var pkgReceiver: BroadcastReceiver? = null

    /** Un navegador recién instalado o actualizado tiene que entrar en la lista sin esperar. */
    private fun registerPackageReceiver() {
        if (pkgReceiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                safely("receptor de paquetes") { refreshPackages() }
            }
        }
        val filter = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply {
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addDataScheme("package")
        }
        try {
            ContextCompat.registerReceiver(this, r, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
            pkgReceiver = r
        } catch (e: Throwable) {
            // sin receptor: la lista se refresca al reconectar el servicio
        }
    }

    private var screenReceiver: BroadcastReceiver? = null

    /**
     * Las capas de accesibilidad se dibujan por encima de la pantalla de bloqueo y de la barra de
     * notificaciones: dejarlas puestas tapaba los dígitos del PIN y el botón de emergencia. Al apagar
     * la pantalla se quitan todas y se para el sondeo del navegador; al volver se retoma lo que hubiera.
     */
    private fun registerScreenReceiver() {
        if (screenReceiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                guarded("receptor de pantalla") {
                    when (intent?.action) {
                        Intent.ACTION_SCREEN_OFF -> {
                            handler.removeCallbacks(browserPoll)
                            clearSurface()
                            if (mode == WatchMode.SURFACE) setMode(WatchMode.CALM)
                        }
                        Intent.ACTION_SCREEN_ON -> if (!keyguardLocked()) resume()
                        Intent.ACTION_USER_PRESENT -> resume()
                    }
                }
            }
        }
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        try {
            ContextCompat.registerReceiver(this, r, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
            screenReceiver = r
        } catch (e: Throwable) {
            // sin receptor: quedan la comprobación de pantalla de bloqueo y la de SystemUI
        }
    }

    private fun resume() {
        applyTier()
        if (browserPkg != null) scheduleBrowser(BROWSER_FIRST_MS)
        // Sólo ventanas ya conocidas: desbloquear el teléfono no debe preguntar nada a ninguna app.
        if (tier == Tier.BASIC && Screen.surfaces(windowList().map(::win)) { winPkgs[it.id] }.any(::isSettingsWindow)) {
            enterSurface()
            showCover(COVER_MAX_MS, fresh = true)
            queuePass()
        }
        patrol()
    }

    private fun isSettingsWindow(w: Win) = winPkgs[w.id]?.let(Watch::isSettings) == true

    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }

    /** Pantalla de bloqueo (o PIN) delante: ahí no se pone ninguna capa. */
    private fun keyguardLocked(): Boolean = try {
        keyguard?.isKeyguardLocked == true
    } catch (e: Throwable) {
        false
    }

    private val patrolGate = Throttle(PATROL_GAP_MS)
    private var lastNag = Long.MIN_VALUE / 2
    private var nags = 0

    /**
     * Pasa lista en los momentos en que algo pudo cambiar (al encender la pantalla, al salir de
     * Ajustes) y no cada tantos segundos: la ronda periódica ya la lleva la alarma de [Watchdog].
     */
    private fun patrol() {
        if (tier == Tier.NONE) return
        val now = SystemClock.elapsedRealtime()
        if (!patrolGate.tryPass(now)) return
        if (Watchdog.ensure(this) && adminActive()) {
            nags = 0
            return
        }
        // Abrir la app encima de lo que se esté haciendo es insufrible: el primer aviso es inmediato
        // y los siguientes se van espaciando.
        if (now - lastNag > NAG_STEPS_MS[minOf(nags, NAG_STEPS_MS.lastIndex)]) {
            lastNag = now
            nags++
            Watchdog.nag(this)
        }
    }

    // --- Pequeñas cachés ------------------------------------------------------------------

    private var adminAt = Long.MIN_VALUE / 2
    private var adminVal = false

    /** Preguntar al DevicePolicyManager es una llamada entre procesos: no en cada evento. */
    private fun adminActive(): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (now - adminAt > ADMIN_CACHE_MS) {
            adminVal = Status.isAdminActive(this)
            adminAt = now
        }
        return adminVal
    }

    private var devBlockedVal = false

    /** De ida: una vez cerradas las opciones de desarrollador, ya no se miran las preferencias. */
    private fun devBlocked(): Boolean {
        if (!devBlockedVal) devBlockedVal = Store.devOptionsBlocked(this)
        return devBlockedVal
    }

    private fun graceKind(): Policy.Grace? = when (Store.grace()) {
        Store.Grace.BATTERY -> Policy.Grace.BATTERY
        Store.Grace.PRIVATE_DNS -> Policy.Grace.PRIVATE_DNS
        Store.Grace.DEV_OPTIONS -> Policy.Grace.DEV_OPTIONS
        Store.Grace.AUTOSTART -> Policy.Grace.AUTOSTART
        Store.Grace.NOTIFICATION_ACCESS -> Policy.Grace.NOTIFICATION_ACCESS
        Store.Grace.ALWAYS_ON_VPN -> Policy.Grace.ALWAYS_ON_VPN
        Store.Grace.AUTO_REVOKE -> Policy.Grace.AUTO_REVOKE
        null -> null
    }

    // --- Eventos ----------------------------------------------------------------------------

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        guarded("evento") { onEvent(event) }
    }

    private fun onEvent(event: AccessibilityEvent) {
        val type = event.eventType
        if (type == AccessibilityEvent.TYPE_WINDOWS_CHANGED) {
            // Sin paquete: sólo dice que algo entró, salió o se movió.
            if (mode == WatchMode.SURFACE) recheckIn(WINDOWS_DEBOUNCE_MS)
            return
        }
        val pkg = event.packageName?.toString() ?: return
        val opened = type == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
        if (pkg == packageName) {
            if (opened) applyTier() // acaba de bloquear, o de pasar a propietaria
            return
        }
        if (mode == null) applyTier()
        if (tier == Tier.NONE) {
            onSetupEvent(event, pkg, opened)
            return
        }
        if (opened && tier == Tier.BASIC) rememberWindow(event.windowId, pkg)
        if (tier == Tier.BASIC && Watch.isSurface(pkg)) {
            if (type != AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED) onSurfaceEvent(event, pkg, opened)
            return
        }
        when {
            opened -> {
                // Aunque la red falle o la app traiga contenido en caché, no se queda abierta.
                if (pkg in Watch.BLOCKED_APPS) block(if (pkg in Watch.X_APPS) Why.X else Why.APP)
                else if (isBrowser(pkg)) onBrowser(pkg)
                // Otra app encima no significa haber salido: puede ser una burbuja o un vídeo en miniatura.
                if (mode == WatchMode.SURFACE) recheck()
            }
            type == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> onTyped(event, pkg)
        }
    }

    private fun isBrowser(pkg: String) = pkg in Browsers.all() && pkg !in Watch.SEARCH_APPS

    private fun onTyped(event: AccessibilityEvent, pkg: String) {
        // Sólo donde se busca contenido. WhatsApp, SMS y el resto de chats quedan fuera: esto
        // protege de lo que se busca, no limita con quién se habla.
        val wide = isBrowser(pkg) || pkg in Watch.SEARCH_APPS
        if (!wide && pkg !in Watch.FEED_APPS || event.isPassword) return
        val text = event.text.joinToString(" ")
        // En la app de Google la dirección de lo que se abre no se ve: se corta al escribirla.
        if (ContentRules.isExplicit(text, inBrowser = wide) || pkg in Watch.SEARCH_APPS && ContentRules.isBlockedSite(text)) {
            block(Why.PAGE)
        }
    }

    // --- Navegadores --------------------------------------------------------------------------

    /** El navegador que se está mirando; null si ninguno está delante. */
    private var browserPkg: String? = null
    private var browserSince = 0L
    private var browserFails = 0

    /** El nodo de su barra de direcciones: refrescarlo es la consulta más barata que hay. */
    private var urlNode: AccessibilityNodeInfo? = null

    /** La última dirección por la que se cerró: al volver sigue ahí, y hay que poder cambiar de pestaña. */
    private var closedUrl: String? = null

    /** Qué id tiene la barra de direcciones de cada navegador, una vez averiguado. */
    private val urlBarIds = HashMap<String, String>()
    private val urlBarMisses = HashMap<String, Long>()

    private val filterGap = FilterGap()

    /**
     * La web cambia de dirección sin abrir ventana, y suscribirse a los cambios de contenido haría
     * trabajar al navegador sin parar. Se relee la barra cada [BROWSER_POLL_MS], sólo con el
     * navegador delante y la pantalla encendida; en cuanto deja de estarlo, no queda temporizador.
     */
    private val browserPoll = Runnable {
        var again = false
        try {
            again = browserTick()
            browserFails = 0
        } catch (t: Throwable) {
            Safe.failed("navegador", t)
            again = ++browserFails < BROWSER_MAX_FAILS // un fallo suelto no corta la vigilancia; uno fijo, sí
        }
        if (again) scheduleBrowser(BROWSER_POLL_MS) else if (power?.isInteractive != false) leaveBrowser()
    }

    private fun scheduleBrowser(delay: Long) {
        handler.removeCallbacks(browserPoll)
        handler.postDelayed(browserPoll, delay)
    }

    private fun onBrowser(pkg: String) {
        if (pkg != browserPkg) {
            leaveBrowser()
            browserPkg = pkg
            browserSince = SystemClock.elapsedRealtime()
        }
        scheduleBrowser(BROWSER_FIRST_MS)
    }

    private fun leaveBrowser() {
        handler.removeCallbacks(browserPoll)
        // Leer un nodo vuelve a encender la caché, y con ella las apps vigiladas mandan cada cambio.
        if (browserPkg != null && mode != WatchMode.SURFACE && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            safely("caché") { setCacheEnabled(false) }
        }
        browserPkg = null
        urlNode = null
    }

    /** Devuelve si hay que volver a mirar. */
    private fun browserTick(): Boolean {
        val pkg = browserPkg ?: return false
        if (power?.isInteractive == false) return false
        // En los navegadores que obedecen las políticas de la propietaria, los sitios los cierra el
        // propio navegador: basta con lo que se escribe.
        val readBar = tier != Tier.OWNER || !Owner.managesBrowser(pkg)
        // Con un proxy, el navegador le manda los nombres a él y el filtro no los ve. Los que
        // obedecen a la propietaria tienen orden de no usarlo.
        val filtering = Status.isFiltering(this) && !(readBar && Status.proxySkipsFilter(this))
        if (filtering && !readBar) {
            filterGap.look(true, 0L)
            return false
        }
        // Se pudo pasar a una app que no se vigila, y de ésa no llega aviso: hay que ver si sigue ahí.
        var node = urlNode?.takeIf { it.refresh() }
        // Refrescar la raíz también: antes de Android 13 puede salir de la caché, y con ella el
        // navegador seguiría pareciendo estar delante después de irse.
        val root = if (node != null) null else activeRoot(prefetch = false)?.takeIf { it.refresh() }
        if (node == null && root?.packageName?.toString() != pkg) return false

        val now = SystemClock.elapsedRealtime()
        when (filterGap.look(filtering, now)) {
            FilterGap.Look.STARTED -> Watchdog.ensure(this) // que se intente arreglar solo
            FilterGap.Look.CLOSE -> {
                block(Why.NO_FILTER)
                Watchdog.nag(this)
                return false
            }
            else -> Unit
        }
        if (!readBar) return true
        if (node == null && root != null) node = findUrlBar(pkg, root)
        urlNode = node
        if (node == null && root != null && secureDnsScreen(root)) {
            block(Why.SCREEN)
            return false
        }
        val text = node?.text?.toString() ?: return true
        if (text == closedUrl && now - browserSince < REOPEN_MS || !ContentRules.urlLooksBlocked(text)) return true
        closedUrl = text
        block(Why.PAGE)
        return false
    }

    /**
     * La barra de direcciones se pide por su id: una sola consulta que resuelve la propia
     * app, en vez de recorrer cientos de nodos. El id de cada navegador se averigua una vez.
     * Para uno desconocido, cuyo id no está en la lista, se hace una búsqueda acotada
     * (≤ [GENERIC_URL_NODES] nodos, como mucho una vez cada [RETRY_ID_MS]).
     */
    private fun findUrlBar(pkg: String, root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        urlBarIds[pkg]?.let { return byId(root, it) }
        val now = SystemClock.elapsedRealtime()
        if (now - (urlBarMisses[pkg] ?: (Long.MIN_VALUE / 2)) < RETRY_ID_MS) return null
        for (suffix in URL_BAR_IDS) {
            val id = "$pkg:id/$suffix"
            byId(root, id)?.let {
                urlBarIds[pkg] = id
                return it
            }
        }
        genericUrlBar(root)?.let {
            urlBarIds[pkg] = it.viewIdResourceName
            return it
        }
        urlBarMisses[pkg] = now
        return null
    }

    /**
     * La pantalla «DNS seguro» del propio navegador: con otro proveedor elegido ahí deja de usar el
     * filtro del teléfono. Sólo se busca cuando no se ve la barra de direcciones, y sin entrar en la
     * página web: quedan unos pocos nodos.
     */
    private fun secureDnsScreen(root: AccessibilityNodeInfo): Boolean {
        var budget = SETTINGS_NODES
        var named = 0
        var choice = false
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty() && budget-- > 0) {
            val n = stack.removeLast()
            if (n.className?.contains("WebView") == true) continue
            if (n.viewIdResourceName?.endsWith(SECURE_DNS_ID) == true) return true
            // Una vez es la fila que lleva a esa pantalla; dentro se repite en el título y la explicación,
            // junto a opciones que marcar. Sin ellas es el historial o las pestañas, con dos páginas del tema.
            if (n.isCheckable) choice = true
            if (ContentRules.namesSecureDns(n.text)) named++
            if (choice && named >= 2) return true
            for (i in n.childCount - 1 downTo 0) n.getChild(i)?.let(stack::add)
        }
        return false
    }

    private fun byId(root: AccessibilityNodeInfo, id: String): AccessibilityNodeInfo? {
        val found = root.findAccessibilityNodeInfosByViewId(id) ?: return null
        return found.firstOrNull { it.text != null } ?: found.firstOrNull()
    }

    /** El primer nodo con texto (o editable) cuyo id parece de barra de direcciones. */
    private fun genericUrlBar(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        var budget = GENERIC_URL_NODES
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty() && budget-- > 0) {
            val n = stack.removeLast()
            if (UrlBar.isUrlBarId(n.viewIdResourceName) && (n.isEditable || !n.text.isNullOrEmpty())) return n
            for (i in n.childCount - 1 downTo 0) n.getChild(i)?.let(stack::add)
        }
        return null
    }

    // --- Ventanas -----------------------------------------------------------------------------

    /**
     * De qué app es cada ventana. Android no lo dice en la lista: hay que preguntar a la app dueña
     * por su raíz, y una ventana no cambia de dueña. Los eventos lo traen gratis.
     */
    private val winPkgs = HashMap<Int, String>()

    private fun rememberWindow(id: Int, pkg: String) {
        if (id < 0) return
        if (winPkgs.size >= MAX_WINDOWS) winPkgs.clear()
        winPkgs[id] = pkg
    }

    private fun packageOf(w: AccessibilityWindowInfo): String? = winPkgs[w.id]
        ?: rootOf(w, prefetch = false)?.packageName?.toString()?.also { rememberWindow(w.id, it) }

    /** De arriba abajo; vacía si Android no la da. */
    private fun windowList(): List<AccessibilityWindowInfo> = try {
        windows.filter {
            it.type == AccessibilityWindowInfo.TYPE_APPLICATION || it.type == AccessibilityWindowInfo.TYPE_SYSTEM
        }
    } catch (e: Throwable) {
        emptyList()
    }

    private fun win(w: AccessibilityWindowInfo): Win {
        val b = Rect().also { w.getBoundsInScreen(it) }
        val screen = Resources.getSystem().displayMetrics
        return Win(
            id = w.id,
            app = w.type == AccessibilityWindowInfo.TYPE_APPLICATION,
            pip = w.isInPictureInPictureMode,
            focused = w.isFocused,
            // El ancho también: con el teléfono tumbado, la barra de navegación ocupa todo el alto.
            tall = b.height() >= screen.heightPixels / 3 && b.width() >= screen.widthPixels / 2,
        )
    }

    /**
     * Las raíces de todas las pantallas del sistema a la vista. No vale quedarse con la ventana de
     * más arriba (un vídeo en miniatura o una burbuja lo están siempre) ni con la «activa»: en
     * cuanto se toca una de nuestras capas, Android pasa a considerar activa a la capa.
     */
    private fun surfaceRoots(): List<Pair<String, AccessibilityNodeInfo>> {
        val infos = windowList()
        val byId = infos.associateBy { it.id }
        val out = ArrayList<Pair<String, AccessibilityNodeInfo>>()
        for (w in Screen.surfaces(infos.map(::win)) { byId[it.id]?.let(::packageOf) }) {
            val root = rootOf(byId.getValue(w.id), prefetch = true) ?: continue
            val pkg = root.packageName?.toString() ?: continue
            if (Watch.isSurface(pkg)) out += pkg to root
        }
        if (infos.isEmpty()) {
            val root = activeRoot(prefetch = true)
            root?.packageName?.toString()?.takeIf(Watch::isSurface)?.let { out += it to root }
        }
        return out
    }

    /**
     * Por defecto Android trae con la raíz hasta 50 nodos más, por si se piden luego. Desde
     * Android 13 se elige: sólo la raíz (para saber de qué app es, o pedir una barra de direcciones)
     * o el árbol por adelantado (para recorrer una pantalla, donde cada nodo suelto es un viaje).
     */
    private fun rootOf(w: AccessibilityWindowInfo, prefetch: Boolean): AccessibilityNodeInfo? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) w.getRoot(if (prefetch) PREFETCH else 0) else w.root

    private fun activeRoot(prefetch: Boolean): AccessibilityNodeInfo? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            getRootInActiveWindow(if (prefetch) PREFETCH else 0)
        } else {
            rootInActiveWindow
        }

    // --- Pantallas del sistema (sólo protección básica) -----------------------------------------

    private var surfaceOpenedAt = Long.MIN_VALUE / 2

    /** Hasta Android 11 no se puede vaciar la lista de paquetes, y no llega el aviso de que se salió de Ajustes. */
    private val blindToWindows = Build.VERSION.SDK_INT < Build.VERSION_CODES.S

    private fun onSurfaceEvent(event: AccessibilityEvent, pkg: String, opened: Boolean) {
        val settings = Watch.isSettings(pkg)
        // La app de seguridad del fabricante manda avisos desde su barra lateral y sus burbujas con
        // otra app delante: eso no es abrirla.
        val now = SystemClock.elapsedRealtime()
        if (Watch.isVendorSurface(pkg) && !onScreen(event.windowId)) {
            // Recién abierta puede no estar aún en la lista: se mira en un instante, sin tapar nada.
            if (opened && windowList().none { it.id == event.windowId }) {
                surfaceOpenedAt = now
                noteWindowClass(pkg, event)
                enterSurface()
                queuePass()
            }
            return
        }
        // Tras un intento, Ajustes se cierra nada más asomar. También lo que abre la propia app: sus
        // botones se pueden pulsar cuantas veces se quiera, y quitarían el freno a los toques seguidos.
        if (settings && now < lockoutUntil) {
            // Una pantalla que se está yendo aún manda cambios: sólo cuenta si sigue a la vista.
            if (opened || now - lastClose > LOCKOUT_REPEAT_MS && onScreen(event.windowId)) block(Why.SCREEN)
            return
        }
        var closed = false
        if (opened) {
            surfaceOpenedAt = now
            touches.touched(now)
            noteWindowClass(pkg, event)
            // La lista de Accesibilidad apaga el interruptor ahí mismo, sin pantalla aparte, y
            // en cuanto se apaga este servicio deja de existir: ya no puede cerrar nada después.
            // Android anuncia el título y la clase de la ventana en el propio evento (lo necesitan
            // los lectores de pantalla) antes de que la lista llegue a dibujar sus filas, así que
            // es la única señal que llega a tiempo de cerrarla antes de poder tocar nada dentro.
            // Lo mismo con la ficha de la app (la de «Forzar detención» y «Desinstalar») si el
            // aviso ya la nombra, y con usuarios/segundo espacio y opciones de desarrollador.
            closed = guardWindowEvent(pkg, event)
        }
        if (shadeAbove) recheck() // se perdió el aviso de que la cortina se fue
        enterSurface()
        val byHand = touchesBlind || accessibility?.isTouchExplorationEnabled == true || touches.mayExplain(now)
        val moves = movesRows(event)
        if (moves) rowsMoved = true
        if (!closed && byHand) coverFor(settings, opened, moves)
        // Al instalador y a los permisos les basta con mirarlos al abrirse: después, una barra de
        // progreso cambia sin parar y no dice nada nuevo.
        if (closed || !settings && now - surfaceOpenedAt >= SCAN_WINDOW_MS) return
        // Al desplazar, las capas de las filas tienen que seguirlas aunque ya no se tape todo.
        if (byHand || event.eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED) queuePass() else queueIdlePass()
    }

    /** Tapa antes de pedir ni leer nada: es lo que gana la carrera contra un toque rápido. */
    private fun coverFor(settings: Boolean, opened: Boolean, moves: Boolean) {
        if (!settings) {
            // El diálogo de desinstalar puede asomar sin decir aún de qué app es.
            if (opened && winKind and WinKind.UNINSTALL != 0) showCover(COVER_MAX_MS, fresh = true)
            return
        }
        // La app acaba de mandar a preparar el Blindaje: son muchos toques seguidos en pantallas que
        // cambian cada segundo (el aviso de Xiaomi con cuenta atrás), y taparlas se los traga. Pero a
        // la ficha de esta app sólo se llega desde una pantalla que la nombra: ésas se tapan igual.
        if (
            graceKind() == Policy.Grace.DEV_OPTIONS && !opened && !namedUs &&
            winKind and (WinKind.APP_DETAILS or WinKind.ADMIN) == 0
        ) return
        // Tapar todo hasta saber dónde quedan las filas.
        if (moves) showCover(if (winKind and WinKind.APP_DETAILS != 0) COVER_APP_DETAILS_MS else COVER_MAX_MS, fresh = opened)
    }

    /**
     * ¿Pudo mover las filas? Una pantalla nueva, un desplazamiento o, en Xiaomi, entrar en otra
     * sección sin abrir ventana. Un texto que cambia (un porcentaje, un contador) no mueve nada.
     */
    private fun movesRows(event: AccessibilityEvent): Boolean {
        val changes = event.contentChangeTypes
        return event.eventType != AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED ||
            changes == AccessibilityEvent.CONTENT_CHANGE_TYPE_UNDEFINED ||
            changes and AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE != 0
    }

    /** Las filas se movieron y sus capas aún no: tocarlas se traga el toque, pero no dice qué se quiso tocar. */
    private var rowsMoved = false

    /** El último recorrido vio el nombre de esta app en pantalla. */
    private var namedUs = false

    private fun onScreen(windowId: Int): Boolean {
        val infos = windowList()
        return infos.isEmpty() || infos.any { it.id == windowId && Screen.counts(win(it)) }
    }

    private var calmQueued = false
    private val calm = Runnable {
        calmQueued = false
        guarded("reposo") {
            if (mode != WatchMode.SURFACE || tier != Tier.BASIC) return@guarded
            clearSurface()
            setMode(WatchMode.CALM)
            patrol() // si se tocó algo en Ajustes, es ahora cuando se nota
        }
    }

    private fun enterSurface() {
        handler.removeCallbacks(calm)
        calmQueued = false
        setMode(WatchMode.SURFACE)
        watchTouches()
    }

    private val touches = Touches()
    private var touchWatch: View? = null
    private var touchThread: HandlerThread? = null

    /** Android no dejó poner esa ventana: sin avisos de toque, cualquier cambio cuenta. */
    @Volatile
    private var touchesBlind = false
    private val accessibility by lazy { getSystemService(AccessibilityManager::class.java) }

    /**
     * Una ventana de un píxel a la que Android avisa de que se tocó otra. No dice dónde ni recibe el
     * toque. Con TalkBack no llega ([AccessibilityManager.isTouchExplorationEnabled]): ahí, como si
     * no hubiera ventana, cualquier cambio cuenta.
     *
     * Va en su propio hilo: Android da por colgada a la app que tarda 5 s en contestar a un toque, y
     * el principal puede estar leyendo una pantalla lenta justo entonces.
     */
    private fun watchTouches() {
        if (touchWatch != null) return
        val t = HandlerThread("toques").apply { start() }
        val v = View(this)
        touchThread = t
        touchWatch = v
        v.setOnTouchListener { _, e ->
            if (e.actionMasked == MotionEvent.ACTION_OUTSIDE) touches.touched(SystemClock.elapsedRealtime())
            false
        }
        Handler(t.looper).post {
            try {
                wm.addView(v, shieldParams(Rect(0, 0, 1, 1)).apply {
                    flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
                })
            } catch (e: Throwable) {
                Safe.failed("aviso de toques", e)
                touchesBlind = true
            }
        }
    }

    private fun unwatchTouches() {
        val v = touchWatch ?: return
        val t = touchThread
        touchWatch = null
        touchThread = null
        touchesBlind = false
        if (t != null) Handler(t.looper).post { safely("quitar aviso de toques") { wm.removeViewImmediate(v) } }
        t?.quitSafely()
    }

    /** Ya no hay ninguna a la vista. La espera evita pedir y soltar al saltar de una a otra. */
    private fun leaveSurface() {
        hideShields()
        if (calmQueued || mode != WatchMode.SURFACE) return
        calmQueued = true
        handler.postDelayed(calm, CALM_MS)
    }

    /** Quita todo lo que haya puesto sobre una pantalla del sistema, y lo que lo mantenía. */
    private fun clearSurface() {
        handler.removeCallbacks(calm)
        calmQueued = false
        handler.removeCallbacks(recheckLater)
        recheckAt = Long.MAX_VALUE
        shadeAbove = false
        hideShields()
        unwatchTouches()
    }

    /** Cortina de notificaciones o pantalla de bloqueo por encima de la pantalla del sistema. */
    private var shadeAbove = false
    private var shadeSince = 0L
    private var recheckAt = Long.MAX_VALUE
    private val recheckLater = Runnable {
        recheckAt = Long.MAX_VALUE
        try {
            recheck()
        } catch (t: Throwable) {
            Safe.failed("ventanas", t)
            safely("quitar capas") { hideShields() } // sin saber qué hay delante, nada encima
        }
    }

    private fun recheckIn(delay: Long) {
        val at = SystemClock.elapsedRealtime() + delay
        if (recheckAt <= at) return
        recheckAt = at
        handler.removeCallbacks(recheckLater)
        handler.postDelayed(recheckLater, delay)
    }

    /**
     * ¿Sigue la pantalla del sistema a la vista, y sin la cortina de notificaciones encima? Las capas
     * se tragarían los toques de lo que haya debajo del dedo, así que se quitan en cuanto no. Se
     * mira con cada cambio de ventanas y, por si se pierde un aviso, cada poco mientras haya capas.
     */
    private fun recheck() {
        if (mode != WatchMode.SURFACE) return
        val infos = windowList()
        val byId = infos.associateBy { it.id }
        val pkgOf = { w: Win -> byId[w.id]?.let(::packageOf) }
        val wins = infos.map(::win)
        val now = SystemClock.elapsedRealtime()
        if (keyguardLocked() || Screen.shadeOnTop(wins, pkgOf)) {
            if (!shadeAbove) {
                shadeAbove = true
                shadeSince = now
                hideShields()
            }
            if (now - shadeSince < SHADE_MAX_MS) recheckIn(SHADE_POLL_MS) else leaveSurface()
            return
        }
        val here = if (infos.isEmpty()) surfaceRoots().isNotEmpty() else Screen.surfaces(wins, pkgOf).isNotEmpty()
        if (!here) {
            // Recién abierta puede no estar aún en la lista: la capa espera (tiene su propio tope).
            if (now - surfaceOpenedAt < OPENING_MS) {
                recheckIn(PASS_MS)
                return
            }
            shadeAbove = false
            leaveSurface()
            return
        }
        enterSurface() // si se había dado por cerrada, no lo estaba
        if (shadeAbove) {
            shadeAbove = false
            showCover(COVER_MAX_MS, fresh = true)
            queuePass()
        }
        if (shields.isNotEmpty() || blindToWindows) recheckIn(SHIELD_CHECK_MS)
    }

    /** Lo que anuncia el evento de una ventana (su título, su descripción), mirado con el autómata. */
    private fun windowTextMask(l: Labels, event: AccessibilityEvent): Int {
        var m = l.mask(event.contentDescription)
        for (t in event.text) m = m or l.mask(t)
        return m
    }

    /** Clase de la ventana de Ajustes/fabricante que hay delante, y de qué paquete es. */
    private var winKind = 0
    private var winPkg: String? = null

    /** El título anunciado de esa ventana es «autoinicio» (ver [Policy.autostartList]). */
    private var winAutoTitle = false

    /**
     * Se recuerda por ventana: el nombre de la clase no depende del idioma. Un diálogo encima (la
     * confirmación de «Forzar detención») no borra lo recordado de la pantalla de debajo.
     */
    private fun noteWindowClass(pkg: String, event: AccessibilityEvent) {
        if (pkg != winPkg) {
            winPkg = pkg
            winKind = 0
            winAutoTitle = false
        }
        val cls = event.className ?: return
        val k = WinKind.of(cls)
        if (k != 0 || !WinKind.isTransient(cls)) {
            winKind = k
            winAutoTitle = windowTextMask(lab(), event) and Concept.AUTOSTART != 0
        }
    }

    /** Devuelve true si la pantalla se cerró. */
    private fun guardWindowEvent(pkg: String, event: AccessibilityEvent): Boolean {
        val l = lab()
        val settingsLike = Watch.isSettings(pkg)
        val close = Policy.eventClose(
            settingsLike = settingsLike,
            titleMask = windowTextMask(l, event),
            kind = winKind,
            usersTitle = settingsLike && event.text.any(l::isUsersTitle),
            adminActive = adminActive(),
            grace = graceKind(),
            strict = !l.known,
            devBlocked = devBlocked(),
        )
        if (close) closeSystemScreen()
        return close
    }

    // --- Capas que se tragan los toques ----------------------------------------------------------

    /**
     * Cerrar una pantalla peligrosa al verla llega tarde por definición: entre que se toca una fila
     * y que el guardián se entera pasa tiempo, y si ese toque apaga la accesibilidad, el guardián
     * muere antes de poder cerrar nada. Por eso en Ajustes no se espera a ver: las filas que
     * llevan a Accesibilidad o nombran a esta app quedan tapadas por una capa transparente que se
     * traga el toque, y la fila de abajo nunca se entera.
     *
     * Las filas se mueven (al abrir otra pantalla, al desplazar, al buscar). Si fue por un toque
     * ([Touches]), una capa tapa la pantalla entera, sin consultar nada, y en cuanto se asienta se recolocan
     * las capas sobre las filas y se quita la grande. Desplazar con el dedo sigue funcionando: un
     * gesto ya empezado no lo interrumpe una ventana que aparece encima.
     *
     * La capa grande no se quita hasta que un recorrido vea la pantalla cargada (el de una pantalla
     * a medio cargar ve tan poco que no distingue la ficha de la app de cualquier otra): si ve
     * demasiado poco se vuelve a mirar cada [PASS_MS], y tope [COVER_MAX_MS] (más para fichas de
     * app) tras el cual la capa se va siempre.
     */
    private val shields = ArrayList<View>()
    private var cover: View? = null
    private var coverStartAt = 0L
    private var coverDeadline = 0L
    private var coverCooldownUntil = 0L
    private var passQueued = false
    private var passFirstAt = 0L
    private val wm by lazy { getSystemService(WINDOW_SERVICE) as WindowManager }

    /** La capa grande nunca se queda puesta: atascada, dejaría el teléfono sin poder tocarse. */
    private val coverTimeout = Runnable {
        safely("tope de la capa") {
            coverCooldownUntil = SystemClock.elapsedRealtime() + COVER_COOLDOWN_MS
            hideCover()
        }
    }

    /** Tras cerrar la pantalla, la capa se queda un instante para tapar el cierre y luego se va. */
    private val hideCoverSoon = Runnable { safely("quitar capa") { hideCover() } }

    /** Pide un recorrido en cuanto la pantalla se asiente (como tras un cambio de pantalla). */
    private fun queuePass() {
        val now = SystemClock.elapsedRealtime()
        if (!passQueued) {
            passQueued = true
            passFirstAt = now
        }
        // Se espera a que deje de moverse, pero nunca más de PASS_MAX_WAIT_MS: con una animación que
        // no para, la pantalla no se puede quedar tapada para siempre.
        val delay = minOf(PASS_MS, maxOf(0L, passFirstAt + PASS_MAX_WAIT_MS - now))
        handler.removeCallbacks(pass)
        handler.postDelayed(pass, delay)
    }

    /** Cambió algo sin que nadie tocara: se relee, pero sin prisa. */
    private fun queueIdlePass() {
        if (passQueued) return
        passQueued = true
        passFirstAt = SystemClock.elapsedRealtime()
        handler.postDelayed(pass, PASS_MAX_WAIT_MS)
    }

    private val pass: Runnable = Runnable {
        passQueued = false
        try {
            passBody()
        } catch (t: Throwable) {
            // Estado seguro: sin capas puestas, ni de filas ni la grande (y sin su tope pendiente).
            Safe.failed("recorrido de pantalla", t)
            safely("quitar capas") { hideShields() }
        }
    }

    private fun passBody() {
        // Con la pantalla de bloqueo o la cortina delante no se pone nada: ahí se teclea el PIN.
        if (tier != Tier.BASIC || shadeAbove || keyguardLocked()) {
            hideShields()
            return
        }
        val started = SystemClock.elapsedRealtime()
        val roots = surfaceRoots()
        val now = SystemClock.elapsedRealtime()
        if (roots.isEmpty()) {
            // O ya no está, o está y su app no contesta aún: en ese caso se insiste mientras dure la capa.
            recheck()
            if (now - surfaceOpenedAt < OPENING_MS || cover != null && now < coverDeadline) queuePass()
            return
        }
        // Un solo recorrido por pantalla lo mira todo: qué conceptos hay (para decidir) y qué nodos
        // son candidatos a taparse. Primero se tapan las filas peligrosas y después, si la pantalla
        // ya es peligrosa, se cierra: si el cierre tarda, el toque ya cae sobre la capa.
        val rects = ArrayList<Rect>()
        var close = false
        var keepCover = false
        var named = false
        for ((pkg, root) in roots) {
            val settings = Watch.isSettings(pkg)
            val s = analyze(root, collect = settings)
            if (s.stuck) {
                // Esa app no contesta: con la capa puesta el teléfono quedaría sin poder tocarse.
                hideCover()
                passQueued = true
                handler.postDelayed(pass, STUCK_MS)
                return
            }
            if (s.mask and Concept.OURS != 0) named = true
            val v = Policy.decide(policyInput(pkg, s))
            // Una lista del fabricante que nos nombra de pasada no cuenta: el siguiente «¿Forzar
            // detención?» sería el de otra app.
            if (s.mask and Concept.OURS != 0 && (!Watch.isVendorSurface(pkg) || v.close || v.keepCover)) oursSeenAt = now
            close = close || v.close
            keepCover = keepCover || v.keepCover
            // Si calcular las capas falla se queda sin ellas, pero el cierre sigue su curso.
            if (settings) safely("filas a tapar") { rects += shieldRects(root, s, v) }
        }
        namedUs = named
        placeShields(rects)
        if (shields.isNotEmpty() || blindToWindows) recheckIn(SHIELD_CHECK_MS)
        if (close) {
            closeSystemScreen()
            return
        }
        if (keepCover && cover != null && now < coverDeadline) {
            passQueued = true
            handler.postDelayed(pass, PASS_MS)
            return
        }
        touches.read(started)
        hideCover()
    }

    private fun policyInput(pkg: String, p: Scan): Policy.Input {
        val surface = Watch.surfaceOf(pkg)
        val kind = if (pkg == winPkg) winKind else 0
        return Policy.Input(
            surface = surface,
            mask = p.mask,
            kind = kind,
            dangerId = p.dangerId,
            texts = p.texts,
            // Sólo por la clase o el título de la ventana: la ficha de cualquier app en MIUI también
            // tiene una fila «Inicio automático» con interruptor y no es la lista.
            autostartList = Policy.autostartList(kind, if (pkg == winPkg && winAutoTitle) Concept.AUTOSTART else 0),
            strict = !lab().known,
            grace = graceKind(),
            adminActive = adminActive(),
            filterOn = p.mask and Concept.PRIVATE_DNS_EDITOR != 0 && Status.isFiltering(this),
            // Preguntarlo echa a la VPN de otra app: sólo si el diálogo es de la nuestra.
            vpnPermitted = surface == Policy.Surface.VPN_DIALOGS && p.mask and Concept.OURS != 0 && Status.isVpnPermitted(this),
            autostartSeen = Store.autostartSeen(this),
            proxyOn = p.mask and Concept.PROXY_EDITOR != 0 && Status.hasProxy(this),
            devBlocked = devBlocked(),
            recentOurs = SystemClock.elapsedRealtime() - oursSeenAt < CONFIRM_WINDOW_MS,
            secondSpaceSurface = pkg.contains("securitycore"),
        )
    }

    /**
     * Cuándo se vio por última vez una pantalla que nombra a esta app (su ficha, su fila). El
     * diálogo de confirmación de «Forzar detención» (o desinstalar, o borrar datos) no nombra a la
     * app: sólo pregunta. Si aparece poco después de una pantalla que sí la nombraba, es el de
     * esta app, y se cierra. Forzar la detención es irreversible para la protección: Android saca
     * la app de Accesibilidad, cancela sus alarmas y no le deja volver a arrancar sola.
     */
    private var oursSeenAt = Long.MIN_VALUE / 2

    /** Dónde están, en pantalla, las filas que hay que tapar. */
    private fun shieldRects(root: AccessibilityNodeInfo, p: Scan, v: Policy.Verdict): List<Rect> {
        if (p.cands.isEmpty()) return emptyList()
        val screen = Rect().also { root.getBoundsInScreen(it) }
        val maxRow = maxOf(screen.height() / 4, dp(48))
        val out = ArrayList<Rect>()
        for (c in p.cands) {
            val hit = c.mask and v.shield != 0 ||
                (v.shieldOurs && c.mask and Concept.OURS != 0) ||
                (v.shieldIds && c.mask and Concept.DANGER_ID != 0)
            if (!hit) continue
            val n = c.node
            // Se tapa la fila entera: el primer antepasado pulsable que no sea media pantalla.
            var row: AccessibilityNodeInfo = n
            var anc: AccessibilityNodeInfo? = n
            repeat(6) {
                val cur = anc ?: return@repeat
                if (cur.isClickable) {
                    row = cur
                    return@repeat
                }
                anc = cur.parent
            }
            val r = Rect().also { row.getBoundsInScreen(it) }
            if (r.height() > maxRow) n.getBoundsInScreen(r)
            if (r.isEmpty) continue
            r.inset(-dp(6), -dp(6))
            if (out.none { it == r }) out += r
            // La casilla de esta app (en Accesibilidad, en autoinicio...): aunque el interruptor
            // no esté dentro de la misma fila pulsable que el nombre, se tapa también el bloque
            // que contiene a los dos.
            if (v.shieldOurs && c.mask and Concept.OURS != 0) {
                rowOf(n)?.let { (block, sw) ->
                    val b = Rect().also { block.getBoundsInScreen(it) }
                    if (b.isEmpty || b.height() > maxRow) b.set(Rect().also { sw.getBoundsInScreen(it) })
                    if (!b.isEmpty) {
                        b.inset(-dp(8), -dp(8))
                        if (out.none { it == b }) out += b
                    }
                }
            }
            if (out.size >= MAX_SHIELDS) break
        }
        return out
    }

    private fun shieldParams(r: Rect?) = WindowManager.LayoutParams(
        r?.width() ?: WindowManager.LayoutParams.MATCH_PARENT,
        r?.height() ?: WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        x = r?.left ?: 0
        y = r?.top ?: 0
        // ALWAYS es de Android 11; en 9 y 10 ese valor no existe y puede rechazarse (la capa no se
        // pondría): ahí SHORT_EDGES, que también cubre la muesca en vertical.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    /**
     * Una vista transparente que se queda con el toque. Si tapa una fila ([closes]), tocarla ya es la
     * intención y se cierra la pantalla entera; apoyar el dedo en ella para desplazar, no.
     */
    private fun newShield(closes: Boolean) = View(this).apply {
        val slop = ViewConfiguration.get(context).scaledTouchSlop
        var x = 0f
        var y = 0f
        setOnTouchListener { _, e ->
            if (closes) when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    x = e.rawX
                    y = e.rawY
                }
                MotionEvent.ACTION_UP -> if (!rowsMoved && abs(e.rawX - x) <= slop && abs(e.rawY - y) <= slop) {
                    handler.post { guarded("cierre por toque") { closeSystemScreen() } }
                }
            }
            true
        }
    }

    private fun placeShields(rects: List<Rect>) {
        rowsMoved = false
        try {
            while (shields.size > rects.size) removeOverlay(shields.removeAt(shields.size - 1))
            rects.forEachIndexed { i, r ->
                if (i < shields.size) {
                    wm.updateViewLayout(shields[i], shieldParams(r))
                } else {
                    val v = newShield(closes = true)
                    wm.addView(v, shieldParams(r))
                    shields += v
                }
            }
        } catch (t: Throwable) {
            // Estado seguro: ninguna capa a medias. Se reintenta en el próximo cambio de pantalla.
            Safe.failed("colocar capas", t)
            safely("quitar capas de filas") { removeRowShields() }
        }
    }

    /** Quitar una vista que ya no esté (o que la ROM no deje quitar) no puede lanzar. */
    private fun removeOverlay(v: View) {
        // Immediate: removeView espera a que este hilo acabe, y puede estar leyendo una pantalla lenta.
        safely("quitar capa") { wm.removeViewImmediate(v) }
    }

    private fun removeRowShields() {
        val all = ArrayList(shields)
        shields.clear()
        for (v in all) removeOverlay(v)
    }

    /**
     * [fresh]: una ventana nueva. Pasado el tope de la capa, los cambios de contenido de la misma
     * pantalla no la vuelven a poner enseguida (una animación sin fin la dejaría puesta siempre).
     */
    private fun showCover(maxMs: Long, fresh: Boolean) {
        if (shadeAbove || keyguardLocked()) return
        val now = SystemClock.elapsedRealtime()
        if (cover != null) {
            // Sólo se alarga el tope hasta el que corresponde a la clase de pantalla, contado
            // desde que se puso la capa: nunca se renueva con cada evento.
            if (coverStartAt + maxMs > coverDeadline) {
                coverDeadline = coverStartAt + maxMs
                handler.removeCallbacks(coverTimeout)
                handler.postDelayed(coverTimeout, maxOf(0L, coverDeadline - now))
            }
            return
        }
        if (!fresh && now < coverCooldownUntil) return
        var v: View? = null
        try {
            v = newShield(closes = false)
            wm.addView(v, shieldParams(null))
            // El tope se programa antes que nada más: lo que venga después no puede dejarla sin él.
            cover = v
            coverStartAt = now
            coverDeadline = now + maxMs
            handler.removeCallbacks(coverTimeout)
            handler.postDelayed(coverTimeout, maxMs)
        } catch (t: Throwable) {
            // sin capa grande: quedan las de las filas y el cierre de siempre
            Safe.failed("capa grande", t)
            safely("quitar capa grande") { hideCover() }
            v?.let { if (it !== cover) removeOverlay(it) }
        }
    }

    private fun hideCover() {
        handler.removeCallbacks(coverTimeout)
        val v = cover ?: return
        cover = null
        removeOverlay(v) // si ya no estaba, no importa
    }

    private fun hideShields() {
        handler.removeCallbacks(pass)
        passQueued = false
        safely("quitar capa grande") { hideCover() }
        removeRowShields()
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    // --- Leer una pantalla ------------------------------------------------------------------------

    /** Un nodo que puede tener que taparse, con sus conceptos. */
    private class Cand(val node: AccessibilityNodeInfo, val mask: Int)

    /** Lo que se vio en una pantalla de una sola pasada. Se reutiliza: no reserva por recorrido. */
    private class Scan {
        var mask = 0
        var dangerId = false
        var toggle = false

        /** Se dejó a medias: la app no contesta. */
        var stuck = false

        /** Cuántos nodos con texto tiene: pocos = la pantalla aún carga, o es un diálogo. */
        var texts = 0
        val cands = ArrayList<Cand>()

        fun reset() {
            mask = 0
            dangerId = false
            toggle = false
            stuck = false
            texts = 0
            cands.clear()
        }
    }

    private val scan = Scan()
    private val walk = ArrayDeque<AccessibilityNodeInfo>()

    /**
     * Un solo recorrido de la ventana, con tope de nodos. Antes eran dos (uno para decidir y otro
     * para colocar las capas) y cada `getChild` es un viaje a Ajustes. El autómata mira el texto y
     * la descripción por separado: no se junta ni se pasa a minúsculas ninguna cadena por nodo.
     * La búsqueda por texto del sistema sería más barata, pero las pantallas de Ajustes hechas con
     * Compose (la ficha de la app en Android 14+) no la contestan. Sólo corre en apps de sistema.
     */
    private fun analyze(root: AccessibilityNodeInfo, collect: Boolean): Scan {
        val p = scan
        p.reset()
        val l = lab()
        var budget = if (collect) MAX_PASS_NODES else MAX_NODES
        val stack = walk
        stack.clear()
        stack.add(root)
        while (stack.isNotEmpty() && budget-- > 0) {
            val n = stack.removeLast()
            if (!p.toggle && isSwitch(n)) p.toggle = true
            val dangerId = Labels.isDangerId(n.viewIdResourceName)
            if (dangerId) p.dangerId = true
            val text = n.text
            val desc = n.contentDescription
            var m = 0
            if (text != null || desc != null) {
                p.texts++
                m = l.mask(text) or l.mask(desc)
                p.mask = p.mask or m
            }
            if (collect && p.cands.size < MAX_CANDS) {
                // El cuadro de búsqueda no se tapa: tapado no se podría ni corregir.
                val cm = if (dangerId) m or Concept.DANGER_ID else m
                if (cm and SHIELDABLE != 0 && !n.isEditable) p.cands += Cand(n, cm)
            }
            // El tope de la capa corre en este mismo hilo: mientras se lee, lo vigila la lectura.
            if (cover != null && SystemClock.elapsedRealtime() >= coverDeadline) coverTimeout.run()
            for (i in 0 until n.childCount) {
                val asked = SystemClock.uptimeMillis()
                val child = n.getChild(i)
                if (child != null) {
                    stack.add(child)
                } else if (SystemClock.uptimeMillis() - asked > STUCK_MS) {
                    // Una app lenta acaba contestando; una colgada agota 5 s en cada pregunta y no da nada.
                    p.stuck = true
                    stack.clear()
                    return p
                }
            }
        }
        stack.clear()
        return p
    }

    // --- Autoencendido (apps de seguridad del fabricante) -----------------------------

    /**
     * Sin bloqueo sólo se vigila la pantalla de autoencendido del fabricante. Su lista es un
     * RecyclerView: la fila de esta app puede estar fuera de la vista y sólo aparece al desplazar,
     * y desplazar no genera cambio de ventana. Por eso, mientras esa pantalla está delante (y sólo
     * entonces) se piden también cambios de contenido y desplazamientos, y se repite la
     * comprobación con un mínimo de [VENDOR_CONTENT_MS] entre una y otra.
     */
    private fun onSetupEvent(event: AccessibilityEvent, pkg: String, opened: Boolean) {
        if (!Watch.isVendorSurface(pkg)) return
        if (!opened) {
            if (mode == WatchMode.SETUP_AUTOSTART) scheduleVendorContentCheck()
            return
        }
        noteWindowClass(pkg, event)
        val autostart = !Store.autostartSeen(this) && (winKind and WinKind.AUTOSTART != 0 || winAutoTitle)
        setMode(if (autostart) WatchMode.SETUP_AUTOSTART else WatchMode.SETUP)
        if (!autostart) handler.removeCallbacks(vendorContentCheck)
        watchVendorScreen()
    }

    private var vendorContentQueued = false
    private val vendorContentCheck: Runnable = Runnable {
        vendorContentQueued = false
        guarded("autoencendido (contenido)") {
            if (mode == WatchMode.SETUP_AUTOSTART && vendorCheck()) setMode(WatchMode.SETUP)
        }
    }

    private fun scheduleVendorContentCheck() {
        if (vendorContentQueued) return
        vendorContentQueued = true
        handler.postDelayed(vendorContentCheck, VENDOR_CONTENT_MS)
    }

    /**
     * En Xiaomi apagar el autoencendido de una app la detiene a la fuerza y Android desactiva
     * entonces su accesibilidad: no hay forma de reencenderlo después, y tapar el interruptor
     * pierde la carrera contra quien toca rápido (la lista se reordena con una animación). Por
     * eso, con el bloqueo activo, la pantalla de autoencendido se cierra entera (lo decide
     * [Policy]), y se habilita antes, en la configuración inicial. Aquí, sin bloqueo, sólo se
     * observa si el usuario la abre y Secret Savior está activado: es lo que exige la
     * configuración inicial. Se mira al abrir una pantalla nueva y unas veces más mientras carga.
     */
    private var vendorAttempts = 0
    private var vendorQueued = false
    private val vendorRecheck: Runnable = Runnable {
        vendorQueued = false
        guarded("autoencendido") {
            if (!vendorCheck() && vendorAttempts > 0) {
                vendorAttempts--
                vendorQueued = true
                handler.postDelayed(vendorRecheck, VENDOR_RETRY_MS)
            }
        }
    }

    private fun watchVendorScreen() {
        vendorAttempts = VENDOR_ATTEMPTS
        if (vendorCheck() || vendorQueued) return
        vendorQueued = true
        handler.postDelayed(vendorRecheck, VENDOR_RETRY_MS)
    }

    /** Devuelve true si no hace falta seguir mirando esta pantalla. */
    private fun vendorCheck(): Boolean {
        if (tier != Tier.NONE || Store.autostartSeen(this)) return true
        val root = activeRoot(prefetch = true) ?: return false
        val pkg = root.packageName?.toString() ?: return false
        if (!Watch.isVendorSurface(pkg)) return true
        val p = analyze(root, collect = false)
        val kind = if (pkg == winPkg) winKind else 0
        val autostartList = (p.mask and Concept.AUTOSTART != 0 && p.toggle) || kind and WinKind.AUTOSTART != 0
        if (autostartList && autostartOn(root)) {
            Store.setAutostartSeen(this)
            return true
        }
        return false
    }

    /** La fila se busca por la etiqueta de la app y, si la lista muestra el paquete, por éste. */
    private fun autostartOn(root: AccessibilityNodeInfo): Boolean {
        for (key in arrayOf(ownLabel, packageName)) {
            val found = try { root.findAccessibilityNodeInfosByText(key) } catch (e: Throwable) { null } ?: continue
            if (found.any { rowOf(it)?.second?.let(::switchIsOn) == true }) return true
        }
        return false
    }

    /** `isChecked`, o lo que diga el estado/descripción/texto (el SlidingButton de MIUI no siempre marca). */
    private fun switchIsOn(sw: AccessibilityNodeInfo): Boolean {
        val state = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) sw.stateDescription else null
        return SwitchText.isOn(sw.isChecked, state, sw.contentDescription, sw.text)
    }

    /**
     * La fila (el ancestro más bajo con algún interruptor) y su interruptor. No se sube por una
     * lista: ahí «el primer interruptor» sería el de otra app.
     */
    private fun rowOf(label: AccessibilityNodeInfo): Pair<AccessibilityNodeInfo, AccessibilityNodeInfo>? {
        var n: AccessibilityNodeInfo? = label
        repeat(6) {
            val parent = n?.parent ?: return null
            n = parent
            if (isListLike(parent)) return null
            firstCheckable(parent)?.let { return parent to it }
        }
        return null
    }

    private fun isListLike(n: AccessibilityNodeInfo): Boolean {
        val cls = n.className ?: return false
        return Labels.containsIc(cls, "recyclerview") || Labels.containsIc(cls, "listview") ||
            Labels.containsIc(cls, "scrollview")
    }

    private fun isSwitch(n: AccessibilityNodeInfo): Boolean {
        if (n.isCheckable) return true
        val cls = n.className ?: return false
        for (s in SWITCH_CLASSES) if (Labels.containsIc(cls, s)) return true
        return false
    }

    private fun firstCheckable(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        var budget = 80
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty() && budget-- > 0) {
            val n = stack.removeLast()
            if (isSwitch(n)) return n
            for (i in 0 until n.childCount) n.getChild(i)?.let(stack::add)
        }
        return null
    }

    // --- Cerrar -------------------------------------------------------------------------------

    /** Por qué se cierra algo, y lo que se le dice al usuario. */
    private enum class Why(val toast: String) {
        PAGE("Página bloqueada. Respira."),
        X("X está bloqueado."),
        APP("Esta app está bloqueada."),
        SCREEN("Esta pantalla está cerrada."),
        NO_FILTER("Sin filtro no se puede navegar: hay que repararlo."),
    }

    private val toastGate = Throttle(TOAST_MS)

    private fun block(why: Why) {
        leaveBrowser()
        // Atrás primero: cierra un diálogo de confirmación que esté abierto; luego al inicio.
        // Cada paso va aparte: que falle el aviso no impide mandar al inicio, que es lo que importa.
        safely("atrás") { performGlobalAction(GLOBAL_ACTION_BACK) }
        safely("inicio") { performGlobalAction(GLOBAL_ACTION_HOME) }
        val now = SystemClock.elapsedRealtime()
        lastClose = now
        if (!toastGate.tryPass(now)) return
        safely("aviso de bloqueo") { Toast.makeText(this, why.toast, Toast.LENGTH_SHORT).show() }
    }

    /** Hasta cuándo Ajustes y la app de Seguridad se cierran nada más abrirse. */
    private var lockoutUntil = Long.MIN_VALUE / 2
    private var lastClose = Long.MIN_VALUE / 2

    /**
     * Cierra una pantalla del sistema por ser peligrosa, y lo toma como un intento: durante
     * [LOCKOUT_MS] Ajustes y la app de Seguridad del fabricante se cierran en cuanto se abren, sin
     * esperar a leerlos. Leer una pantalla tarda, y tocando muchas veces seguidas alguna vez se
     * llegaba al botón antes que el guardián. Sólo lo renueva otro intento, no cualquier evento.
     */
    private fun closeSystemScreen() {
        lockoutUntil = SystemClock.elapsedRealtime() + LOCKOUT_MS
        block(Why.SCREEN)
        // La capa se queda un instante para tapar el cierre, y pase lo que pase con él se va.
        handler.removeCallbacks(hideCoverSoon)
        handler.postDelayed(hideCoverSoon, COVER_AFTER_CLOSE_MS)
    }

    companion object {
        @Volatile
        private var live: GuardService? = null

        /** Al bloquear o al pasar a propietaria: vuelve a decidir qué se vigila. Desde cualquier hilo. */
        fun refresh() {
            val g = live ?: return
            g.handler.post { g.guarded("nivel") { g.applyTier() } }
        }

        private const val PATROL_GAP_MS = 60_000L
        private val NAG_STEPS_MS = longArrayOf(60_000L, 180_000L, 600_000L, 1_800_000L)
        private const val TOAST_MS = 4_000L

        /** Cuánto vale la respuesta de «¿es administradora?» (una llamada entre procesos). */
        private const val ADMIN_CACHE_MS = 2_000L

        private const val BROWSER_FIRST_MS = 400L
        private const val BROWSER_POLL_MS = 1_500L
        private const val BROWSER_MAX_FAILS = 5

        /** Al reabrir el navegador en la misma página por la que se cerró, lo que hay para dejarla. */
        private const val REOPEN_MS = 3_000L
        private const val STUCK_MS = 1_000L
        private const val GENERIC_URL_NODES = 150
        private const val SETTINGS_NODES = 120

        /** El grupo de opciones de «Usar DNS seguro» en Chromium (secure_dns_provider_preference.xml). */
        private const val SECURE_DNS_ID = ":id/mode_group"
        private const val RETRY_ID_MS = 15_000L

        /** Ids exactos (sin el paquete) de la barra de direcciones de los navegadores comunes. */
        private val URL_BAR_IDS = listOf(
            "url_bar", "mozac_browser_toolbar_url_view", "location_bar_edit_text",
            "omnibarTextInput", "url_field", "search_box_text",
        )

        private const val MAX_WINDOWS = 64

        /** Tras un intento de abrir algo peligroso, cuánto tiempo se cierran Ajustes y Seguridad. */
        private const val LOCKOUT_MS = 30_000L
        private const val LOCKOUT_REPEAT_MS = 400L

        /** Lo que tarda como mucho una ventana recién abierta en aparecer en la lista de Android. */
        private const val OPENING_MS = 500L
        private const val WINDOWS_DEBOUNCE_MS = 60L
        private const val SHIELD_CHECK_MS = 1_000L
        private const val CALM_MS = 1_000L

        /** Con la cortina o la pantalla de bloqueo encima: cada cuánto se mira si ya se fue, y hasta cuándo. */
        private const val SHADE_POLL_MS = 250L
        private const val SHADE_MAX_MS = 120_000L

        /** Lo que se espera, tras ver la ficha de la app, a su diálogo de confirmación. */
        private const val CONFIRM_WINDOW_MS = 15_000L

        /** Instalador, permisos y VPN: sólo se miran mientras terminan de abrirse. */
        private const val SCAN_WINDOW_MS = 4_000L

        private const val VENDOR_CONTENT_MS = 300L
        private const val VENDOR_RETRY_MS = 150L
        private const val VENDOR_ATTEMPTS = 10

        /** Las clases de interruptor propias de cada fabricante (Xiaomi usa SlidingButton). */
        private val SWITCH_CLASSES = listOf("switch", "slidingbutton", "toggle", "checkbox")

        private const val MAX_NODES = 250

        /** Con capas, el recorrido es uno solo y cubre lo que antes cubrían dos (250 + 500). */
        private const val MAX_PASS_NODES = 500
        private const val MAX_CANDS = 80
        private const val MAX_SHIELDS = 40

        /** Android 13+: traer el árbol entero por adelantado (menos viajes que nodo a nodo). */
        private val PREFETCH = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            AccessibilityNodeInfo.FLAG_PREFETCH_DESCENDANTS_HYBRID
        } else {
            0
        }

        /** Tras el último cambio de Ajustes, cuánto esperar a que la pantalla se asiente. */
        private const val PASS_MS = 70L

        /** Con la pantalla cambiando sin parar, recolocar las capas al menos con esta frecuencia. */
        private const val PASS_MAX_WAIT_MS = 600L

        /** Lo más que puede durar la capa grande, pase lo que pase (más en la ficha de una app). */
        private const val COVER_MAX_MS = 1_500L
        private const val COVER_APP_DETAILS_MS = 2_500L

        /** Tras agotar el tope, los cambios de contenido de la misma pantalla no la vuelven a poner. */
        private const val COVER_COOLDOWN_MS = 1_500L

        /** Tras cerrar una pantalla, cuánto sigue la capa tapando el cierre. */
        private const val COVER_AFTER_CLOSE_MS = 400L

        /** Los conceptos cuyas filas pueden llegar a taparse: lo demás no se guarda como candidato. */
        private const val SHIELDABLE = Concept.ACCESSIBILITY or Concept.USERS_SECOND_SPACE or Concept.DEVELOPER_OPTIONS or
            Concept.BUILD_NUMBER or Concept.OURS or Concept.STRONG or Concept.WEAK or
            Concept.DEACTIVATE_ADMIN or Concept.DEACTIVATE_ADMIN_WEAK or Concept.VPN_DISCONNECT_FORGET or
            Concept.LOCKDOWN_TOGGLE or Concept.DANGER_ID
    }
}
