package com.secretsavior.guard

import android.view.accessibility.AccessibilityEvent

/** Cuánto mira el guardián en cada momento. De menos a más coste para el teléfono. */
enum class WatchMode {
    /** Antes de bloquear: sólo si se abre la app de seguridad del fabricante (autoencendido). */
    SETUP,

    /** Antes de bloquear y con su lista de autoencendido delante: también desplazamientos. */
    SETUP_AUTOSTART,

    /** Propietaria: Ajustes no se vigila; sólo navegadores, buscadores, feeds y X. */
    LIGHT,

    /** Protección básica, sin ninguna pantalla del sistema delante. */
    CALM,

    /** Protección básica con Ajustes, el instalador o la app de seguridad en pantalla. */
    SURFACE,
}

/**
 * Qué eventos se piden y a qué apps. Sólo usa constantes de Android, así que se prueba con JUnit.
 *
 * Pedir pocos tipos de evento no basta: en cuanto el servicio consulta un nodo, Android obliga a
 * todas las apps a mandar además los cambios de contenido y desplazamientos (para mantener una
 * caché). Lo único que lo corta es la lista de paquetes: una app que no está en ella no manda nada.
 */
object Watch {

    class Config(
        /** null = todas las apps. */
        val packages: Set<String>?,
        val events: Int,
        /** Que Android siga la lista de ventanas: tiene un coste en cada transición. */
        val windows: Boolean,
        /** Caché de nodos (Android 13+): sólo compensa al recorrer pantallas enteras. */
        val cache: Boolean,
    )

    private const val OPEN = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
    private const val TYPED = AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED
    private const val MOVES = AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED or AccessibilityEvent.TYPE_VIEW_SCROLLED

    /** El modo de reposo de cada nivel. */
    fun restingMode(tier: Tier): WatchMode = when (tier) {
        Tier.NONE -> WatchMode.SETUP
        Tier.BASIC -> WatchMode.CALM
        Tier.OWNER -> WatchMode.LIGHT
    }

    /**
     * [own] va siempre: volver a nuestra app es la señal de que se bloqueó o de que pasó a propietaria.
     * [installed]: pantallas del sistema encontradas en el teléfono, además de las conocidas.
     */
    fun config(mode: WatchMode, own: String, browsers: Set<String>, installed: Set<String>): Config {
        val content = browsers + SEARCH_APPS + FEED_APPS + BLOCKED_APPS + own
        val surfaces = KNOWN_SURFACES + installed
        return when (mode) {
            WatchMode.SETUP -> Config(surfaces.filterTo(HashSet(), ::isVendorSurface) + own, OPEN, windows = true, cache = true)
            WatchMode.SETUP_AUTOSTART ->
                Config(surfaces.filterTo(HashSet(), ::isVendorSurface) + own, OPEN or MOVES, windows = true, cache = true)
            WatchMode.LIGHT -> Config(content, OPEN or TYPED, windows = false, cache = false)
            WatchMode.CALM -> Config(content + surfaces, OPEN or TYPED, windows = true, cache = false)
            // Con una pantalla del sistema delante no hay lista de paquetes: el aviso de que cambiaron
            // las ventanas llega sin paquete (Android lo descartaría) y es el que retira las capas al
            // salir a cualquier app. Dura lo que dure esa pantalla; las demás apps están detrás.
            WatchMode.SURFACE ->
                Config(null, OPEN or TYPED or MOVES or AccessibilityEvent.TYPE_WINDOWS_CHANGED, windows = true, cache = true)
        }
    }

    const val SYSTEMUI = "com.android.systemui"

    /** Ajustes, instalador, permisos y VPN. */
    private val SYSTEM_HINTS = listOf("settings", "packageinstaller", "permissioncontroller", "vpndialogs")

    /**
     * Seguridad y optimización de cada fabricante. powerkeeper = batería por app de Xiaomi;
     * securitycore = Segundo espacio de Xiaomi.
     */
    private val VENDOR_HINTS = listOf(
        "securitycenter", "safecenter", "systemmanager", "devicecare", "lool", "powerkeeper", "securitycore",
    )

    /** Los nombres exactos que hay que dar a Android; lo demás que encaje se busca en el teléfono. */
    val KNOWN_SURFACES = setOf(
        "com.android.settings", "com.android.settings.intelligence", "com.google.android.settings.intelligence",
        "com.xiaomi.misettings",
        "com.android.packageinstaller", "com.google.android.packageinstaller",
        "com.miui.packageinstaller", "com.samsung.android.packageinstaller",
        "com.android.permissioncontroller", "com.google.android.permissioncontroller",
        "com.android.vpndialogs",
        "com.miui.securitycenter", "com.miui.securitycore", "com.miui.powerkeeper",
        "com.samsung.android.lool", "com.huawei.systemmanager", "com.hihonor.systemmanager",
        "com.coloros.safecenter", "com.oplus.safecenter", "com.oppo.safecenter",
    )

    fun isVendorSurface(pkg: String): Boolean =
        VENDOR_HINTS.any { pkg.contains(it) } && SYSTEM_HINTS.none { pkg.contains(it) }

    fun isSurface(pkg: String): Boolean = SYSTEM_HINTS.any { pkg.contains(it) } || VENDOR_HINTS.any { pkg.contains(it) }

    /**
     * Ajustes y la app de Seguridad del fabricante: las dos se vigilan igual, con capas. En Xiaomi la
     * ficha de cada app es de Seguridad, y se abre a menudo sin ventana nueva.
     */
    fun isSettings(pkg: String): Boolean = pkg.contains("settings") || isVendorSurface(pkg)

    fun surfaceOf(pkg: String): Policy.Surface = when {
        pkg.contains("vpndialogs") -> Policy.Surface.VPN_DIALOGS
        pkg.contains("packageinstaller") -> Policy.Surface.INSTALLER
        isVendorSurface(pkg) -> Policy.Surface.VENDOR
        pkg.contains("settings") -> Policy.Surface.SETTINGS
        else -> Policy.Surface.PERMISSIONS
    }

    val X_APPS = setOf("com.twitter.android", "com.twitter.android.lite")

    /**
     * Apps que se cierran en cuanto se abren. X / Twitter y su versión ligera por su contenido.
     * Las demás esquivan el filtro DNS por diseño: las de [OwnerPolicy.PROXY_BROWSERS], Orbot (la
     * VPN de Tor) y Aloha, que trae una VPN propia. Sólo van paquetes verificados; los que no, fuera.
     */
    val BLOCKED_APPS = X_APPS + OwnerPolicy.PROXY_BROWSERS + setOf("org.torproject.android", "com.aloha.browser")

    /**
     * Telegram y Reddit: canales y comunidades con contenido para adultos. Aquí sólo
     * se vigilan las palabras sin doble sentido, no las frases de búsqueda amplias.
     */
    val FEED_APPS = setOf(
        "org.telegram.messenger", "org.telegram.messenger.web", "org.telegram.plus",
        "org.thunderdog.challegram", "nekox.messenger", "tw.nekomimi.nekogram",
        "com.reddit.frontpage", "com.rubenmayayo.reddit", "free.reddit.news",
        "com.laurencedawson.reddit_sync", "reddit.news",
    )

    /** Apps donde se busca pero que no son navegadores: sólo se vigila lo que se teclea. */
    val SEARCH_APPS = setOf("com.google.android.googlequicksearchbox", "com.google.android.youtube")
}

/** Una ventana de la lista de Android (de arriba abajo), con lo que se sabe sin preguntar a su app. */
class Win(
    val id: Int,
    /** De una app (TYPE_APPLICATION); si no, del sistema o superpuesta (burbujas, barras, avisos). */
    val app: Boolean,
    val pip: Boolean,
    val focused: Boolean,
    /** Ocupa buena parte de la pantalla: no es una barra ni una burbuja. */
    val tall: Boolean,
)

/** Qué ventanas cuentan cuando hay varias en pantalla. */
object Screen {

    /**
     * Un vídeo en miniatura o una burbuja no son la pantalla que se está usando, aunque Android los
     * dé los primeros por estar encima. La barra lateral de la app de Seguridad de Xiaomi, tampoco.
     */
    fun counts(w: Win): Boolean = !w.pip && (w.app || w.focused || w.tall)

    /** Todas las pantallas del sistema a la vista, la que tiene el foco primero. */
    fun surfaces(ws: List<Win>, pkgOf: (Win) -> String?): List<Win> =
        ws.filter { counts(it) && pkgOf(it)?.let(Watch::isSurface) == true }.sortedByDescending { it.focused }

    /** Cortina de notificaciones o pantalla de bloqueo por encima de la pantalla del sistema. */
    fun shadeOnTop(ws: List<Win>, pkgOf: (Win) -> String?): Boolean {
        for (w in ws) {
            if (!w.app && !w.tall || w.pip) continue
            val p = pkgOf(w) ?: continue
            if (!w.app && p == Watch.SYSTEMUI) return true
            if (Watch.isSurface(p)) return false
        }
        return false
    }
}

/**
 * ¿Pudo el usuario causar lo que acaba de cambiar en una pantalla del sistema? A una pantalla
 * peligrosa sólo se llega tocando. Lo que cambia solo (la lista de Wi‑Fi, un análisis en marcha) no
 * lleva a ninguna, y taparla por eso se tragaría los toques normales.
 */
class Touches(private val freshMs: Long = 1_500L) {

    @Volatile // los toques llegan por su propio hilo
    private var touchedAt = Long.MIN_VALUE / 2
    private var readAt = Long.MIN_VALUE / 2

    /** Un toque en la pantalla, o una ventana nueva. */
    fun touched(now: Long) {
        touchedAt = now
    }

    /** Se leyó la pantalla entera y no hay nada que tapar; [startedAt], cuando empezó la lectura. */
    fun read(startedAt: Long) {
        readAt = startedAt
    }

    /** Tras un toque lo que abre puede tardar en salir: aunque ya se haya leído, vale un rato. */
    fun mayExplain(now: Long): Boolean = touchedAt >= readAt || now - touchedAt < freshMs
}

/**
 * Cuánto lleva faltando el filtro mientras se navega. Sin filtro no hay navegador, pero un corte
 * pasajero (cambiar de red, la VPN de reserva arrancando) no puede echar a nadie de lo que lee.
 */
class FilterGap(private val limitMs: Long = 20_000L, private val silenceMs: Long = 5_000L, private val memoryMs: Long = 300_000L) {

    enum class Look { FINE, STARTED, WAITING, CLOSE }

    private var since = NEVER
    private var last = NEVER
    private var closedAt = NEVER

    fun look(filtering: Boolean, now: Long): Look {
        if (filtering) {
            since = NEVER
            closedAt = NEVER
            return Look.FINE
        }
        // Ya se avisó y sigue sin filtro: no se regalan otros veinte segundos por volver a abrirlo.
        if (closedAt != NEVER && now - closedAt < memoryMs) return Look.CLOSE
        // Un rato sin mirar (el navegador no estaba delante) no cuenta como tiempo seguido.
        val starts = since == NEVER || now - last > silenceMs
        if (starts) since = now
        last = now
        if (now - since < limitMs) return if (starts) Look.STARTED else Look.WAITING
        closedAt = now
        return Look.CLOSE
    }

    private companion object {
        const val NEVER = Long.MIN_VALUE
    }
}
