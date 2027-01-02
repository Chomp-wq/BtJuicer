package com.secretsavior.ui

import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterState
import com.secretsavior.filter.Provider
import com.secretsavior.filter.Speed
import com.secretsavior.filter.SpeedMeter
import com.secretsavior.filter.SpeedVerdict
import com.secretsavior.guard.Tier
import com.secretsavior.guard.safelyOr
import com.secretsavior.update.UpdateState
import com.secretsavior.update.Updater
import com.secretsavior.vpn.SaviorVpnService
import java.text.DateFormat

@Composable
fun MoreScreen(f: Facts, back: () -> Unit, open: (Route) -> Unit, upgrade: () -> Unit) = Screen("Más", back) {
    Soft("Mi razón y mi contacto") { open(Route.REASON) }
    Soft("Una página normal no abre") { open(Route.PROVIDER) }
    Soft("Internet va lento") { open(Route.SPEED) }
    Soft("Bloquear otro sitio") { open(Route.SITE) }
    if (!f.owner) Soft("Subir a Blindaje", onClick = upgrade)
    Soft("Actualizar la app") { open(Route.UPDATE) }
    Soft("Detalles") { open(Route.DETAILS) }
    Small("No hay botón para apagarlo. Es a propósito.")
}

/** Se guarda al escribir: si la app se cierra a medias no se pierde nada. */
@Composable
fun ReasonFields(onReason: (String) -> Unit = {}) {
    val c = LocalContext.current
    var reason by remember { mutableStateOf(Store.reason(c)) }
    var name by remember { mutableStateOf(Store.contactName(c)) }
    var phone by remember { mutableStateOf(Store.contactPhone(c)) }
    Text("¿Por qué lo haces? Escríbelo con tus palabras. Lo verás cuando tengas ganas.")
    OutlinedTextField(
        reason, { reason = it.take(600); Store.setReason(c, reason); onReason(reason) },
        Modifier.fillMaxWidth(), label = { Text("Tu razón") }, minLines = 3,
    )
    Text("Si quieres: ¿a quién puedes llamar?")
    OutlinedTextField(name, { name = it; Store.setContact(c, name, phone) }, Modifier.fillMaxWidth(), label = { Text("Nombre") }, singleLine = true)
    OutlinedTextField(
        phone, { phone = it; Store.setContact(c, name, phone) }, Modifier.fillMaxWidth(), label = { Text("Teléfono") }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
    )
}

@Composable
fun ProviderScreen(f: Facts, a: Actions, back: () -> Unit, improve: () -> Unit, byHand: () -> Unit) = Screen("Una página normal no abre", back) {
    if (f.locked && !f.setsDns && (f.filter as? FilterState.On)?.verified == true) {
        // Habría que abrirle «DNS privado» con el filtro andando, y ahí se puede poner cualquier cosa.
        Text("El filtro funciona y la app ya está cerrada: a mano no se cambia. Con Blindaje, la app lo cambia sola.")
        return@Screen
    }
    val c = LocalContext.current
    val current = (f.filter as? FilterState.On)?.provider ?: f.preferred
    var choice by rememberSaveable { mutableStateOf(current) }
    val can = remember(f) { canSwitch(System.currentTimeMillis(), Store.providerChangedAt(c), f) }
    Text("El filtro a veces se equivoca. Prueba con otro: todos bloquean porno.")
    Column {
        Provider.entries.forEachIndexed { i, p ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = 56.dp).selectable(choice == p, role = Role.RadioButton) { choice = p },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                RadioButton(choice == p, null)
                Text("Filtro ${'A' + i} (${p.label})" + if (p == current) " · el de ahora" else "")
            }
        }
    }
    Big("Cambiar", can && choice != current) {
        a.switchFilter(choice)
        refreshFacts()
        // Sin permiso para escribir el ajuste sólo queda recordado: falta pegarlo a mano. A la VPN le vale.
        if (f.setsDns || f.filter is FilterState.OnVpn) back() else byHand()
    }
    Small(if (can) "Puedes cambiarlo una vez al día." else "Ya lo cambiaste hoy. Mañana puedes probar otro.")
    if (f.filter is FilterState.OnVpn && f.dnsSupported && !f.setsDns) Soft("Cambiar al filtro nuevo", onClick = improve)
}

/** ¿Es el filtro o es la red? Con números, y con el cambio a mano si otro filtro va mejor aquí. */
@Composable
fun SpeedScreen(f: Facts, a: Actions, back: () -> Unit, change: () -> Unit) = Screen("Internet va lento", back) {
    val c = LocalContext.current
    DisposableEffect(Unit) { onDispose { SpeedMeter.forget() } }
    val s by SpeedMeter.state.collectAsStateWithLifecycle()
    Text("Mide cuánto tarda en abrirse un sitio con cada filtro y sin ninguno, en la red que usas ahora. Tarda unos segundos.")
    Big(if (s.running) "Midiendo…" else "Medir ahora", !s.running) { SpeedMeter.start(c) }
    s.verdict?.let { v ->
        Callout(speedText(v), if (v is SpeedVerdict.Keep && !v.slowNetwork) Tone.OK else Tone.WARN)
        val better = (v as? SpeedVerdict.Switch)?.better ?: (v as? SpeedVerdict.Down)?.better
        if (better != null) {
            // A mano no se cambia desde aquí: la pantalla de elegir filtro explica cómo, y cuándo no se puede.
            val direct = (f.setsDns || f.filter is FilterState.OnVpn) && canSwitch(System.currentTimeMillis(), Store.providerChangedAt(c), f)
            Big("Cambiar a ${better.label}") {
                if (direct) {
                    a.switchFilter(better)
                    refreshFacts()
                    back()
                } else change()
            }
        }
    }
    if (s.filters.isNotEmpty() || s.plain != null) Panel {
        for ((p, v) in s.filters) Column { Small(p.label + if (p == f.preferred) " · el de ahora" else ""); Text(speedLine(v)) }
        s.plain?.let { Column { Small("Sin filtro, con el DNS de esta red"); Text(speedLine(it)) } }
    }
}

private fun speedLine(s: Speed): String = when {
    s.answer == null -> "no contesta en esta red"
    s.reach == null -> "contesta en ${s.answer} ms, pero no se llega a los sitios"
    else -> "${s.answer + s.reach} ms (contesta en ${s.answer} y llega al sitio en ${s.reach})"
}

@Composable
fun SiteScreen(f: Facts, a: Actions, back: () -> Unit) = Screen("Bloquear otro sitio", back) {
    val c = LocalContext.current
    var sites by remember { mutableStateOf(Store.extraDomains(c)) }
    var typed by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    var ask by remember { mutableStateOf<String?>(null) }
    Text(
        if (f.tier == Tier.OWNER) "Chrome no lo abrirá. En los demás navegadores lo cierra el guardián."
        else "El guardián lo cierra cuando se abre en un navegador. Con Blindaje, además, Chrome no lo abre.",
    )
    OutlinedTextField(
        typed, { typed = it; error = "" }, Modifier.fillMaxWidth(), label = { Text("ejemplo.com") }, singleLine = true,
        isError = error.isNotEmpty(), keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
    )
    if (error.isNotEmpty()) Callout(error)
    Big("Bloquear", typed.isNotBlank()) {
        when (val r = SiteCheck.check(typed, sites)) {
            is SiteCheck.Result.Ok -> ask = r.domain
            is SiteCheck.Result.No -> error = r.why
        }
    }
    if (sites.isNotEmpty()) Panel {
        Text("Los que añadiste", fontWeight = FontWeight.Bold)
        for (s in sites.sorted()) Text(s)
    }
    ask?.let { d ->
        Ask("¿Bloquear $d para siempre?", "Se cierra en los navegadores. No se podrá quitar de la lista, ni desde aquí ni desde Ajustes.", "Sí, bloquear", { ask = null }) {
            a.block(d)
            sites = sites + d
            typed = ""
        }
    }
}

private fun version(c: Context): String =
    safelyOr("versión", null) { c.packageManager.getPackageInfo(c.packageName, 0).versionName } ?: "?"

@Composable
fun UpdateScreen(f: Facts, a: Actions, back: () -> Unit) = Screen("Actualizar la app", back) {
    val c = LocalContext.current
    Text("Tienes la versión ${remember { version(c) }}.")
    if (!f.owner) {
        Text("Se descarga con tu navegador. Cuando acabe, ábrela e instálala encima. No hace falta desinstalar nada.")
        Big("Descargar la última versión") { a.openLink(Updater.LINK) }
        Small("Si Play Protect la detiene, toca «Más detalles» y luego «Instalar de todas formas».")
        return@Screen
    }
    DisposableEffect(Unit) { onDispose { Updater.forget() } }
    val s by Updater.state.collectAsStateWithLifecycle()
    when (val now = s) {
        UpdateState.Idle -> Text("La app busca si hay una más nueva y la instala sola.")
        is UpdateState.Downloading -> Callout("Descargando…" + (now.percent?.let { " $it %" } ?: ""), Tone.CHECKING)
        UpdateState.Installing -> Callout("Instalando. La app se va a cerrar: ábrela otra vez en un minuto. La protección vuelve sola.", Tone.CHECKING)
        UpdateState.Latest -> Callout("Ya tienes la última versión.", Tone.OK)
        is UpdateState.Failed -> Callout(now.why)
    }
    Big("Buscar versión nueva", s !is UpdateState.Downloading && s != UpdateState.Installing) { Updater.start(c) }
}

/** El único sitio con palabras técnicas. */
@Composable
fun DetailsScreen(f: Facts, a: Actions, back: () -> Unit) = Screen("Detalles", back) {
    val c = LocalContext.current
    val version = remember { version(c) }
    val filter = when (val s = f.filter) {
        FilterState.Checking -> "revisando"
        is FilterState.On -> "${s.provider.label}, por DNS privado" + if (s.verified) "" else " (sin comprobar en esta red)"
        is FilterState.OnVpn -> "por la VPN de la app" + if (s.mobile) ", por ir con datos móviles" else ""
        is FilterState.Off -> if (s.otherHost) "apagado: DNS privado tiene otra dirección" else "apagado"
        is FilterState.NetworkBlocks -> "${s.provider.label}, pero esta red bloquea el puerto 853"
    }
    fun yes(b: Boolean) = if (b) "sí" else "no"
    val health = SaviorVpnService.dnsHealth
    Panel {
        for ((k, v) in listOfNotNull(
            "Filtro" to filter,
            health?.let { h -> "Lo que tarda en contestar" to "${h.averageMs} ms" + (h.cachePercent?.let { " · $it % al momento" } ?: "") },
            health?.takeIf { it.intercepted || it.tampered }?.let {
                "Esta red" to if (it.intercepted) "contesta ella las consultas de nombres, sin filtrar: la app las pide cifradas"
                else "contesta ella las consultas de nombres y no deja cifrarlas: aquí sólo se bloquea la lista de la app"
            },
            "Guardián encendido" to yes(f.guard),
            "Seguro contra desinstalar" to yes(f.admin),
            "Blindaje" to if (f.tier == Tier.OWNER) "sí" else if (f.owner) "a medias: Android no impide forzar su cierre" else "no",
            "Se repara solo" to yes(f.setsDns && f.secure),
            "Sin ahorro de batería" to if (f.battery) "sí" else "no, o el teléfono no lo dice",
            ("Autoencendido" to if (f.autostart) "sí" else "sin confirmar").takeIf { isXiaomi },
            "Versión" to version,
        )) Column { Small(k); Text(v) }
    }
    Big("Revisar ahora") { a.recheck(); refreshFacts() }
    val history = remember(f) { Store.history(c) }
    if (history.isNotEmpty()) Panel {
        Text("Últimos cambios del filtro")
        Small("Si un vídeo se traba, mira si hay un cambio a esa hora. Si no lo hay, el corte no lo hizo la app.")
        for ((at, what) in history) Column { Small(DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(at)); Text(what) }
    }
}
