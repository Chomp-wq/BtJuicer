package com.secretsavior.ui

import android.os.Build
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterState
import com.secretsavior.guard.Tier

/*
 * Cómo se enciende cada cosa a mano. Lo usan el asistente y los botones de la portada: son los
 * mismos pasos antes y después de cerrar.
 */

/** Una pantalla de arreglo: en cuanto queda bien, vuelve sola. */
@Composable
fun FixScreen(title: String, done: Boolean, back: () -> Unit, body: @Composable () -> Unit) = Screen(title, back) {
    AutoNext(title, done, back)
    if (done) {
        Callout("Listo", Tone.OK)
        Big("Volver", onClick = back)
    } else {
        body()
    }
}

/** Si la app puede encenderlo sola, lo intenta al entrar; las instrucciones quedan por si no sale. */
@Composable
private fun TryAlone(can: Boolean, a: Actions) = LaunchedEffect(can) { if (can) a.turnOn() }

@Composable
fun FilterHelp(f: Facts, a: Actions) {
    TryAlone(f.setsDns, a)
    if (f.filter is FilterState.NetworkBlocks) {
        NetworkHelp(f, a)
        return
    }
    if (!f.dnsSupported) {
        Text("En tu Android el filtro es una VPN de la app. Toca el botón y acepta el aviso.")
        Big("Encender el filtro", onClick = a::useVpn)
        return
    }
    if (f.setsDns) {
        Text("La app lo enciende sola. Si tarda, inténtalo otra vez.")
        Big("Intentar otra vez") { a.turnOn(); a.recheck() }
        Soft("Usar la VPN", onClick = a::useVpn)
        // En Blindaje esa fila de Ajustes está cerrada: mandar allí al usuario sería dejarlo atascado.
        if (f.tier != Tier.OWNER) Help("Ponerlo a mano") { FilterByHand(f, a) }
    } else {
        FilterByHand(f, a)
    }
}

@Composable
private fun FilterByHand(f: Facts, a: Actions) {
    val dns = settingsText("select_private_dns_configuration_title", "DNS privado")
    val otherHost = (f.filter as? FilterState.Off)?.otherHost == true
    if (otherHost) Callout("La dirección que hay no es la del filtro. Vuelve a pegarla.")
    Numbered(
        "Toca el botón. Copiamos la dirección del filtro.",
        "En Ajustes, busca «$dns».",
        "Elige «${settingsText("private_dns_mode_provider", "Nombre de host del proveedor de DNS privado")}».",
        "Borra lo que haya, pega la dirección y guarda.",
    )
    Big("Copiar y abrir Ajustes") { a.openPrivateDns(f.preferred.host) }
    Copyable(f.preferred.host, a::copy)
    Help("No encuentro «$dns»") { Text("En Ajustes, usa la lupa y escribe DNS.") }
    if (f.setsDns || f.filter is FilterState.OnVpn) return // la VPN ya se ofreció arriba, o ya está en uso
    Help("Usar la VPN") {
        Text("Si no puedes con «$dns», la app filtra con su propia VPN. Gasta un poco más.")
        if (otherHost) {
            Text("Primero pon «$dns» en «Automático». Si no, te quedas sin internet.")
            Soft("Abrir Ajustes") { a.openPrivateDns(null) }
        }
        Soft("Usar la VPN", !otherHost, a::useVpn)
    }
}

@Composable
fun NetworkHelp(f: Facts, a: Actions) {
    val dns = settingsText("select_private_dns_configuration_title", "DNS privado")
    Text("Esta red no deja pasar el filtro, y por eso no hay internet aquí. Usa tus datos o cambia de Wi‑Fi.")
    Big("Cambiar de red", onClick = a::openNetworks)
    if (f.setsDns && f.vpnAllowed) return // la app ya cambia sola a su VPN en cuanto puede
    Help("Siempre uso esta red", open = true) {
        Text("Aquí la app puede filtrar con su propia VPN.")
        if (!f.vpnAllowed) Soft("Permitir la VPN", onClick = a::useVpn)
        if (!f.setsDns) {
            Text("Después, en «$dns», elige «Automático».")
            Soft("Abrir Ajustes", f.vpnAllowed) { a.openPrivateDns(null) }
        }
    }
}

@Composable
fun GuardHelp(f: Facts, a: Actions) {
    TryAlone(f.secure, a)
    var opened by rememberSaveable { mutableStateOf(false) }
    var cameBack by rememberSaveable { mutableStateOf(false) }
    LifecycleResumeEffect(Unit) {
        if (opened) cameBack = true
        onPauseOrDispose {}
    }
    val allow = settingsText("app_restricted_settings_lockscreen_title", "Permitir configuración restringida")
    Text("El guardián cuida que nadie apague el filtro.")
    Numbered(
        "Toca el botón.",
        "Entra en «${settingsText("user_installed_services_category_title", "Apps descargadas")}» y toca Secret Savior.",
        "Enciéndelo y acepta.",
    )
    Big("Abrir Accesibilidad") { opened = true; a.openAccessibility() }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        // Android sólo enseña esa opción del menú después de haber tocado el servicio en gris.
        Help("Sale gris o dice que está restringido", open = cameBack) {
            Numbered(
                "Primero toca Secret Savior aunque esté gris. Cierra el aviso.",
                "Toca «Abrir la ficha de la app».",
                "Arriba a la derecha, toca ⋮ y elige «$allow».",
                "Vuelve a este paso.",
            )
            Soft("Abrir la ficha de la app", onClick = a::openAppInfo)
        }
    }
}

@Composable
fun AwakeHelp(f: Facts, a: Actions) {
    val c = LocalContext.current
    Text((if (isXiaomi) "Tu Xiaomi" else "Tu celular") + " apaga las apps para ahorrar batería. Hay que decirle que ésta no.")
    if (isXiaomi) {
        AskRow("Autoencendido", "Busca Secret Savior en la lista y enciéndelo.", f.autostart, a::openAutostart) { Store.confirmAutostart(c) }
    }
    AskRow(
        "Batería sin restricciones", "Toca «Permitir» en el aviso.", f.battery, a::openBattery,
        // Ya cerrada, la batería no se da por buena de palabra; y no hace falta: no impide nada.
        if (f.locked) null else ({ Store.setBatteryContinue(c) }),
    )
}

/** Un ajuste que el teléfono a veces no deja comprobar: tras abrirlo, vale la palabra del usuario. */
@Composable
private fun AskRow(label: String, how: String, ok: Boolean, go: () -> Unit, said: (() -> Unit)?) {
    var opened by rememberSaveable(label) { mutableStateOf(false) }
    Mark(label, ok, "Abrir") { opened = true; go() }
    if (ok) return
    Small(how)
    if (opened && said != null) Soft("Ya lo hice") { said(); refreshFacts() }
}

@Composable
fun settingsText(id: String, fallback: String): String {
    val c = LocalContext.current
    return remember(id) { settingsLabel(c, id, fallback) }
}
