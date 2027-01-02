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
    if (f.filter is FilterState.OnVpn) {
        Text("Ahora el filtro va por la VPN de la app, y ahí no se puede elegir otro." + if (f.filter.mobile) " Con Wi‑Fi sí." else "")
        if (f.dnsSupported && !f.setsDns) Big("Cambiar al filtro nuevo", onClick = improve)
        return@Screen
    }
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
        // Sin permiso para escribir el ajuste sólo queda recordado: falta pegarlo a mano.
        if (f.setsDns) back() else byHand()
    }
    Small(if (can) "Puedes cambiarlo una vez al día." else "Ya lo cambiaste hoy. Mañana puedes probar otro.")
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
    Panel {
        for ((k, v) in listOfNotNull(
            "Filtro" to filter,
            SaviorVpnService.dnsHealth?.let { "Lo que tarda en contestar" to "${it.averageMs} ms" },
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
