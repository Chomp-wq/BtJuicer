package com.secretsavior.guard

import com.secretsavior.vpn.DnsFilter
import com.secretsavior.vpn.SafeSearch

/**
 * Lógica pura del backend (sin Android) para poder probarla con JUnit a secas.
 * Las usan [SelfHeal], [Owner] y [Notice].
 */

/** Mezcla de `enabled_accessibility_services`: añade la nuestra sin tocar las del usuario. */
object A11yList {

    /**
     * Android guarda los componentes a veces como `pkg/pkg.Clase` y a veces como `pkg/.Clase`;
     * se comparan en forma larga y sin mayúsculas para no duplicar la nuestra.
     */
    fun canon(item: String): String {
        val s = item.trim()
        val slash = s.indexOf('/')
        if (slash <= 0) return s.lowercase()
        val pkg = s.substring(0, slash)
        val cls = s.substring(slash + 1)
        val full = if (cls.startsWith(".")) pkg + cls else cls
        return "$pkg/$full".lowercase()
    }

    fun contains(current: String?, me: String): Boolean {
        val m = canon(me)
        return current.orEmpty().split(':').any { it.isNotBlank() && canon(it) == m }
    }

    /** La lista sin [me], o null si no estaba: así no se escribe de más. */
    fun without(current: String?, me: String): String? {
        if (!contains(current, me)) return null
        val m = canon(me)
        return current.orEmpty().split(':').map { it.trim() }.filter { it.isNotEmpty() && canon(it) != m }.joinToString(":")
    }

    /** Devuelve [current] intacta si ya está (así no se escribe de más); si no, la lista + [me]. */
    fun merge(current: String?, me: String): String {
        val cur = current.orEmpty()
        if (contains(cur, me)) return cur
        val parts = cur.split(':').map { it.trim() }.filter { it.isNotEmpty() }
        return (parts + me).joinToString(":")
    }
}

/** Qué pone y qué quita la propietaria del dispositivo. Sólo datos: así se prueba sin teléfono. */
object OwnerPolicy {

    // Literales de UserManager.DISALLOW_*: así esto no depende de Android.
    const val SAFE_BOOT = "no_safe_boot"
    const val FACTORY_RESET = "no_factory_reset"
    const val ADD_USER = "no_add_user"
    const val ADD_MANAGED_PROFILE = "no_add_managed_profile"
    const val ADD_PRIVATE_PROFILE = "no_add_private_profile"
    const val USER_SWITCH = "no_user_switch"
    const val NETWORK_RESET = "no_network_reset"
    const val CONFIG_VPN = "no_config_vpn"

    /** Ojo: ésta no sigue el patrón «no_config_…». Con otro nombre Android la ignora sin decir nada. */
    const val CONFIG_PRIVATE_DNS = "disallow_config_private_dns"
    const val DEBUGGING = "no_debugging_features"

    /**
     * [filterWorks]: el DNS privado o la VPN sólo se cierran al usuario cuando ya hay filtro; antes
     * se quedaría sin forma de arreglar a mano un teléfono sin internet. No van
     * `DISALLOW_APPS_CONTROL` (bloquearía todas las apps) ni `DISALLOW_INSTALL_UNKNOWN_SOURCES`
     * (las actualizaciones se instalan a mano).
     */
    fun restrictions(sdk: Int, adbBlocked: Boolean, filterWorks: Boolean): List<String> = buildList {
        add(SAFE_BOOT)
        add(ADD_USER)
        add(ADD_MANAGED_PROFILE)
        add(NETWORK_RESET)
        if (sdk >= 28) add(USER_SWITCH)
        if (sdk >= 35) add(ADD_PRIVATE_PROFILE)
        if (filterWorks) {
            add(CONFIG_VPN)
            if (sdk >= 29) add(CONFIG_PRIVATE_DNS)
        }
        if (adbBlocked) add(DEBUGGING)
    }

    /** Las puso la 4.0.1. Restablecer de fábrica es la salida honesta: no se impide. */
    val OBSOLETE = listOf(FACTORY_RESET)

    /** Apps de X: se ocultan (además de cerrarse al abrir, ver Watch.BLOCKED_APPS). */
    private val X_APPS = listOf("com.twitter.android", "com.twitter.android.lite")

    /**
     * Navegadores que cargan las páginas por servidores suyos: el teléfono sólo ve el nombre del
     * intermediario, así que ningún filtro de DNS les afecta. Se ocultan. Los demás navegadores no
     * se tocan nunca.
     */
    val PROXY_BROWSERS = listOf(
        "org.torproject.torbrowser", "org.torproject.torbrowser_alpha", // red Tor
        "com.opera.mini.native", "com.opera.mini.native.beta", // comprime en los servidores de Opera
        "com.UCMobile.intl", "com.uc.browser.en", // UC Browser y UC Mini: «modo nube»
        "com.cloudmosa.puffin", "com.cloudmosa.puffinFree", // Puffin: el navegador entero corre en su nube
    )

    val HIDDEN_APPS = X_APPS + PROXY_BROWSERS

    /** Chrome y sus canales: Google documenta que obedecen estas políticas. */
    val CHROME = listOf("com.android.chrome", "com.chrome.beta", "com.chrome.dev", "com.chrome.canary")

    /**
     * De la misma familia: se les mandan las mismas políticas, que no estorban si no las leen, pero
     * no se da por hecho que las cumplan y el guardián los sigue mirando.
     */
    val CHROME_LIKE = listOf("com.microsoft.emmx", "com.brave.browser", "com.vivaldi.browser", "com.kiwibrowser.browser")

    const val KEY_BLOCKLIST = "URLBlocklist"
    const val KEY_DOH = "DnsOverHttpsMode"
    const val KEY_SAFE_SEARCH = "ForceGoogleSafeSearch"

    /** Sin proxy: el de la Wi-Fi resolvería los nombres fuera del teléfono. */
    const val KEY_PROXY = "ProxyMode"
    const val PROXY_NONE = "direct"

    /**
     * La misma lista para las páginas que otras apps abren por dentro (WebView la lee de las
     * restricciones de la app que lo usa, con este prefijo). Con Wi-Fi no hay otra cosa que cierre X ahí.
     */
    const val KEY_WEBVIEW_BLOCKLIST = "com.android.browser:URLBlocklist"

    /** Apps que abren los enlaces sin salir de ellas. Sólo cuenta para esas páginas: el resto de la app, ni se entera. */
    val IN_APP_WEB = setOf(
        "com.instagram.android", "com.instagram.lite", "com.instagram.barcelona",
        "com.facebook.katana", "com.facebook.lite", "com.facebook.orca",
        "com.zhiliaoapp.musically", "com.zhiliaoapp.musically.go", "com.ss.android.ugc.trill",
        "com.snapchat.android", "com.pinterest", "com.discord", "com.linkedin.android",
        "com.google.android.googlequicksearchbox",
    ) + Watch.FEED_APPS

    /** Chrome admite como mucho mil. */
    private const val MAX_BLOCKED = 1000

    /**
     * Chrome recibe las listas como un texto JSON (Chromium, policy_converter.cc) y «x.com» cubre
     * también sus subdominios. Orden fijo: se compara con lo ya puesto para no reescribirlo.
     * Los dominios vienen de DnsFilter.normalize: letras, números, puntos y guiones, sin comillas.
     */
    fun blocklist(extra: Set<String>): String {
        val ours = DnsFilter.listed + SafeSearch.unsafePages
        return (ours + (extra - ours.toSet()).sorted()).take(MAX_BLOCKED).joinToString(",", "[", "]") { "\"$it\"" }
    }
}

/**
 * Freno para cuando el sistema deshace lo que escribe la app (ajustes restringidos en Android 14)
 * y la app lo vuelve a escribir: sin él serían miles de vueltas por minuto. El sistema lo
 * deshace al instante; una persona tarda más que [UNDONE_MS], así que con ella no salta.
 */
class LoopBrake {
    private var lastWrite: Long? = null
    private var strikes = 0
    private var pausedUntil: Long? = null

    /** Se pregunta justo antes de escribir, y sólo si el valor no es el bueno. */
    @Synchronized
    fun mayWrite(now: Long): Boolean {
        pausedUntil?.let { if (now < it) return false }
        pausedUntil = null
        val last = lastWrite
        strikes = if (last != null && now - last < UNDONE_MS) strikes + 1 else 0
        if (strikes >= MAX_STRIKES) {
            strikes = 0
            lastWrite = null
            pausedUntil = now + PAUSE_MS
            return false
        }
        lastWrite = now
        return true
    }

    companion object {
        const val UNDONE_MS = 500L
        const val MAX_STRIKES = 3
        const val PAUSE_MS = 60_000L
    }
}

/** Deja pasar una vez cada [gapMs]. El reloj lo pone quien llama. */
class Throttle(private val gapMs: Long) {
    private var last = 0L
    private var any = false

    @Synchronized
    fun tryPass(now: Long): Boolean {
        if (any && now - last in 0 until gapMs) return false
        any = true
        last = now
        return true
    }
}
