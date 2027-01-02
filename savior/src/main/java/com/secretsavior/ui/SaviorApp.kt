package com.secretsavior.ui

import androidx.activity.compose.BackHandler
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterState
import com.secretsavior.provision.ProvisionState
import com.secretsavior.provision.Provisioner
import com.secretsavior.provision.ShellVerdict.Goal

/** HOME es la portada con la app cerrada, y el asistente antes. */
enum class Route { HOME, URGE, MORE, REASON, PROVIDER, SPEED, SITE, DETAILS, UPDATE, FILTER, GUARD, AWAKE, NETWORK, IMPROVE }

/** [urge]: se abrió desde el acceso directo «Respirar»; [seen] avisa de que ya se atendió. */
@Composable
fun SaviorApp(a: Actions, urge: Boolean, seen: () -> Unit) {
    val c = LocalContext.current
    val f by remember { watchFacts(c) }
        .collectAsStateWithLifecycle(remember { readFacts(c) }, minActiveState = Lifecycle.State.RESUMED)
    val linking by Provisioner.state.collectAsStateWithLifecycle()
    var route by rememberSaveable { mutableStateOf(Route.HOME) }
    // Con la app ya cerrada se empieza por la portada: «Tengo ganas» tiene que estar a un toque.
    var wizard by rememberSaveable { mutableStateOf(if (f.locked) "" else Store.wizardStep(c)) }
    LaunchedEffect(urge) {
        if (urge) {
            route = Route.URGE
            seen()
        }
    }

    val go = { step: String ->
        wizard = step
        if (!f.locked) Store.setWizardStep(c, step)
    }
    val open = { r: Route -> route = r }
    val home = { route = Route.HOME }
    val back = { route = if (f.locked && route in FROM_MORE) Route.MORE else Route.HOME }
    val upgrade = {
        val pc = !canPairItself
        go(Wizard(Plan.SUBIR, Wizard.next(Wizard.steps(Plan.SUBIR, pc, isXiaomi), null, f), pc).save())
        home()
    }
    val fix = { what: Fix ->
        val screen = what.route
        if (screen != null) open(screen) else when (what) {
            Fix.ADMIN -> a.askAdmin()
            Fix.PROXY -> a.openWifi()
            else -> a.openVpn()
        }
    }
    val plan = Wizard.load(wizard)?.plan

    if (route != Route.HOME) BackHandler(onBack = back)
    val sealing = when (val s = linking) {
        is ProvisionState.Working -> s.goal == Goal.OWNER
        is ProvisionState.Done -> s.goal == Goal.OWNER
        else -> false
    }
    when {
        sealing -> SealScreen(
            linking, f, a,
            finish = { Provisioner.reset(c); go(""); home() },
            basic = {
                Provisioner.reset(c)
                // Las apps ya las probó: sólo lo que falte y cerrar.
                val steps = Wizard.steps(Plan.BASICO, false, isXiaomi) - Step.TRY
                go(if (f.locked) "" else Wizard(Plan.BASICO, Wizard.next(steps, Step.REASON, f)).save())
                home()
            },
            pair = {
                Provisioner.reset(c)
                go(Wizard(if (f.locked || plan == null) Plan.SUBIR else plan, Step.PAIR).save())
                home()
            },
            usePc = {
                Provisioner.reset(c)
                go(Wizard(if (f.locked || plan == null) Plan.SUBIR else plan, Step.CLOSE, pc = true).save())
                home()
            },
        )
        route == Route.URGE -> UrgeScreen(a, home)
        route == Route.MORE -> MoreScreen(f, home, open, upgrade)
        route == Route.REASON -> Screen("Mi razón y mi contacto", back) { ReasonFields() }
        route == Route.PROVIDER -> ProviderScreen(f, a, back, { open(if (f.locked) Route.IMPROVE else Route.FILTER) }) { open(Route.FILTER) }
        route == Route.SITE -> SiteScreen(f, a, back)
        route == Route.SPEED -> SpeedScreen(f, a, back) { open(Route.PROVIDER) }
        route == Route.DETAILS -> DetailsScreen(f, a, back)
        route == Route.UPDATE -> UpdateScreen(f, a, back)
        route == Route.FILTER -> {
            // Quien entra filtrando por VPN viene a cambiarla: seguir en ella no cuenta como hecho. Y
            // puesto a mano tiene que ser el que se eligió; si lo pone la app, ya sabe cuál va aquí.
            val fromVpn = rememberSaveable { f.filter is FilterState.OnVpn }
            val done = when (val s = f.filter) {
                is FilterState.On -> f.setsDns || s.provider == f.preferred
                is FilterState.OnVpn -> !fromVpn || s.mobile
                else -> false
            }
            FixScreen("Enciende el filtro", done, home) { FilterHelp(f, a) }
        }
        route == Route.GUARD -> FixScreen("Enciende el guardián", f.guard, home) { GuardHelp(f, a) }
        route == Route.AWAKE -> FixScreen("Que no se apague solo", if (f.locked) f.autostart else f.awake, home) { AwakeHelp(f, a) }
        route == Route.NETWORK -> FixScreen("Sin internet en esta red", f.filtering, home) { NetworkHelp(f, a) }
        route == Route.IMPROVE -> Screen("La app cambió para mejor", home) {
            Text("Ahora el filtro lo lleva el propio Android. Gasta menos y ya no usa VPN. Falta un paso.")
            Big("Subir a Blindaje", onClick = upgrade)
            Small("Android ya no deja quitar la app. Te guiamos paso a paso. $NEEDS")
            Soft("Seguir en Básico y ponerlo a mano") { open(Route.FILTER) }
            Small("Copias una dirección y la pegas en Ajustes. Mientras tanto sigue el filtro de ahora.")
        }
        f.locked && (plan != Plan.SUBIR || f.owner) -> HomeScreen(f, a, fix, open, upgrade)
        else -> WizardScreen(wizard, f, a, open, go)
    }
}

private val FROM_MORE = setOf(Route.REASON, Route.PROVIDER, Route.SPEED, Route.SITE, Route.DETAILS, Route.UPDATE)
