package com.secretsavior.ui

import com.secretsavior.filter.FilterState
import com.secretsavior.filter.Provider
import com.secretsavior.filter.SpeedVerdict
import com.secretsavior.guard.Tier

/** Lo que la interfaz sabe del teléfono, ya leído (ver Phone.kt). Aquí no hay Android: todo se prueba con JUnit. */
data class Facts(
    val locked: Boolean = false,
    val tier: Tier = Tier.NONE,
    /** Es propietaria del dispositivo. Puede serlo sin llegar a [Tier.OWNER]: Android 10 o menos no impide forzar el cierre. */
    val owner: Boolean = false,
    val xiaomi: Boolean = false,
    val day: Long = 1,
    val filter: FilterState = FilterState.Checking,
    val preferred: Provider = Provider.DEFAULT,
    val guard: Boolean = false,
    val admin: Boolean = false,
    /** Hay una VPN encendida que no es la nuestra. */
    val otherVpn: Boolean = false,
    /** La red lleva un proxy: los nombres los resuelve él, y el filtro no los ve. */
    val proxy: Boolean = false,
    /** Android sigue teniendo esta app como «VPN siempre activa» (la 4.0.1 pedía ponerla) y ya no se usa. */
    val oldAlwaysOn: Boolean = false,
    /** El guardián tiene un acceso directo de accesibilidad y la app no puede quitarlo sola. */
    val shortcut: Boolean = false,
    /** Autoencendido de Xiaomi visto o confirmado. En otras marcas siempre true. */
    val autostart: Boolean = true,
    /** Exenta de ahorro de batería, o confirmado a mano porque el teléfono no lo dice. */
    val battery: Boolean = false,
    /** El teléfono tiene «DNS privado» (Android 9 o más). */
    val dnsSupported: Boolean = true,
    /** La app puede poner el DNS privado sola. */
    val setsDns: Boolean = false,
    /** WRITE_SECURE_SETTINGS: la app puede encender sola el guardián. */
    val secure: Boolean = false,
    val vpnAllowed: Boolean = false,
    val devOptions: Boolean = false,
    val wireless: Boolean = false,
    val paired: Boolean = false,
    /** Hay claves de una vinculación anterior, aunque la última conexión fallara. */
    val keys: Boolean = false,
    /** Hay una vinculación a medias. */
    val working: Boolean = false,
    /** Algo se apagó hace un momento y la app lo está volviendo a encender. */
    val repairing: Boolean = false,
) {
    val filtering get() = filter is FilterState.On || filter is FilterState.OnVpn
    val awake get() = autostart && battery
}

enum class Tone { CHECKING, OK, WARN, BAD }

/** Qué arregla el botón de la portada, y en qué pantalla nuestra; las que no la tienen abren la del sistema. */
enum class Fix(val route: Route? = null) {
    FILTER(Route.FILTER), GUARD(Route.GUARD), NETWORK(Route.NETWORK), AWAKE(Route.AWAKE), IMPROVE(Route.IMPROVE), ADMIN, VPN, PROXY
}

data class HomeState(val tone: Tone, val title: String, val text: String, val button: String? = null, val fix: Fix? = null)

private val CHECKING = HomeState(Tone.CHECKING, "Revisando…", "Un momento.")
private const val TRIED = "Intentamos encenderlo y no se pudo."

/** Lo que falta de verdad, por orden de gravedad. */
fun problems(f: Facts): List<HomeState> = buildList {
    (f.filter as? FilterState.Off)?.let {
        val why = when {
            f.setsDns -> TRIED
            it.otherHost -> "«DNS privado» tiene otra dirección. Cámbiala por la del filtro."
            else -> "Las páginas porno pueden abrirse ahora."
        }
        add(HomeState(Tone.BAD, "El filtro está apagado", why, "Encender el filtro", Fix.FILTER))
    }
    if (!f.guard) {
        val why = when {
            f.secure -> TRIED
            f.tier == Tier.OWNER -> "El filtro sigue, pero nadie revisa las búsquedas."
            else -> "Alguien podría quitar el filtro."
        }
        add(HomeState(Tone.BAD, "El guardián está apagado", why, "Encender el guardián", Fix.GUARD))
    }
    if (f.filter is FilterState.NetworkBlocks) {
        add(HomeState(Tone.WARN, "Esta red no deja pasar el filtro", "Por eso no hay internet aquí. Usa tus datos o cambia de Wi‑Fi.", "Ver qué hacer", Fix.NETWORK))
    }
    if (!f.admin) add(HomeState(Tone.WARN, "Falta el seguro contra desinstalar", "Sin él, la app se puede borrar.", "Activar", Fix.ADMIN))
    if (f.otherVpn) add(HomeState(Tone.WARN, "Hay una VPN encendida", "Puede saltarse el filtro.", "Ver VPN", Fix.VPN))
    if (f.proxy) add(HomeState(Tone.WARN, "Esta Wi‑Fi tiene un proxy", "Se salta el filtro, y por eso los navegadores se cierran. Entra en la red y quítalo.", "Abrir Wi‑Fi", Fix.PROXY))
    if (f.oldAlwaysOn && f.filter is FilterState.On) {
        add(HomeState(Tone.WARN, "Apaga la «VPN siempre activa»", "Ya no hace falta y puede dejarte sin internet. Toca el engranaje de Secret Savior y apágala.", "Abrir VPN", Fix.VPN))
    }
    if (!f.autostart) add(HomeState(Tone.WARN, "Tu Xiaomi puede apagar la app", "Falta el autoencendido.", "Activarlo", Fix.AWAKE))
}

/**
 * Lo único que enseña la portada: un estado y, como mucho, un botón. Verde sólo con el filtro
 * comprobado; lo que ya se sabe que falla se dice aunque el filtro aún se esté revisando.
 */
fun resolve(f: Facts): HomeState {
    val fixingItself = (f.filter is FilterState.Off && f.setsDns) || (!f.guard && f.secure)
    if (f.repairing && fixingItself) return CHECKING
    problems(f).firstOrNull()?.let { return it }
    return when (val s = f.filter) {
        is FilterState.On ->
            if (s.verified) HomeState(Tone.OK, "Estás protegido", "El filtro y el guardián funcionan.")
            else HomeState(Tone.CHECKING, "El filtro está puesto", "Lo comprobaremos en cuanto haya internet.")

        is FilterState.OnVpn -> when {
            s.mobile -> HomeState(Tone.OK, "Estás protegido", "Con datos móviles el filtro va por la VPN de la app.")
            s.networkBlocks -> HomeState(Tone.OK, "Estás protegido", "En esta red el filtro va por la VPN de la app.")
            f.dnsSupported && !f.setsDns ->
                HomeState(Tone.OK, "Estás protegido", "Pero hay un filtro mejor: gasta menos y no usa VPN.", "Cambiar al filtro nuevo", Fix.IMPROVE)
            else -> HomeState(Tone.OK, "Estás protegido", "El filtro va por la VPN de la app.")
        }

        else -> CHECKING
    }
}

private const val DAY_MS = 24L * 60 * 60 * 1000

/**
 * ¿Se puede cambiar de filtro ahora? Una vez al día, para que no sirva de entretenimiento con ganas;
 * libre antes de cerrar, si el de ahora falla o si el reloj del teléfono se movió hacia atrás.
 */
fun canSwitch(now: Long, changedAt: Long, f: Facts): Boolean {
    val failing = f.filter is FilterState.NetworkBlocks || f.filter is FilterState.Off || (f.filter as? FilterState.On)?.verified == false
    return !f.locked || failing || now - changedAt !in 0 until DAY_MS
}

fun speedText(v: SpeedVerdict): String = when (v) {
    SpeedVerdict.NoNetwork -> "No hay internet ahora mismo, tampoco sin filtro. Es la red."
    is SpeedVerdict.Down -> if (v.better == null) "Esta red no deja pasar los filtros cifrados, así que no se pueden comparar. Si va lento, prueba con otra red."
    else "Tu filtro no contesta en esta red, y ${v.better.label} sí."
    is SpeedVerdict.Switch -> "Aquí ${v.better.label} va mejor: cada sitio abre ${v.gain} ms antes."
    is SpeedVerdict.Keep -> when {
        v.slowNetwork -> "Lo lento es la red: sin filtro tardaría casi lo mismo. Prueba a acercarte al módem o a apagar y encender los datos."
        v.extra == null -> "Tu filtro es el más rápido aquí."
        v.extra < 15 -> "El filtro no te frena: sin él, los sitios abrirían igual de rápido."
        else -> "Tu filtro es el mejor para esta red. Añade ${v.extra} ms, sólo la primera vez que se abre cada sitio."
    }
}
