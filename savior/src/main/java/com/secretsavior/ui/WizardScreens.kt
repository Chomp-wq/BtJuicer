package com.secretsavior.ui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterState
import com.secretsavior.provision.ProvisionState
import com.secretsavior.provision.Provisioner
import com.secretsavior.provision.ShellVerdict
import com.secretsavior.provision.ShellVerdict.Goal
import kotlinx.coroutines.delay

private const val LEVEL = "NIVEL"
private const val PHRASE = "ME COMPROMETO"
private const val CLOSES_X = "También se cierran la app de X (Twitter) y su web en los navegadores."

/** Impedir que se fuerce el cierre existe desde Android 11, el mismo desde el que el teléfono se vincula solo. */
private val REFUSES =
    if (canPairItself) "Android rechaza forzar su cierre, desinstalarla o borrar sus datos." else "Android rechaza desinstalarla."

/** Lo que hay que tener a mano para que el teléfono se vincule solo. */
val NEEDS: String = when {
    !canPairItself -> "Tu Android es anterior al 11: necesitas una computadora."
    isXiaomi -> "Necesitas Wi‑Fi, tu cuenta Xiaomi y una SIM."
    else -> "Necesitas Wi‑Fi."
} + if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) " Antes hay que quitar las cuentas del celular." else ""

/** [saved] es lo que guarda Store.wizardStep: vacío, el nivel, o un paso de [Wizard]. */
@Composable
fun WizardScreen(saved: String, f: Facts, a: Actions, open: (Route) -> Unit, go: (String) -> Unit) {
    val w = Wizard.load(saved)
    when {
        w != null -> StepScreen(w, f, a, open, go)
        saved == LEVEL -> LevelScreen(go)
        else -> Screen("Secret Savior") {
            Text("Bloquea la pornografía en todo el celular.")
            Text("Decides hoy, con calma. Después no habrá botón para apagarlo.")
            Text("Ningún bloqueo es perfecto. Éste te da tiempo, y el tiempo ayuda.")
            Small("Para filtrar, una empresa externa recibe el nombre de las páginas que abres. No recibe lo que haces en ellas. Lo que escribes no sale del celular.")
            Big("Empezar") { go(LEVEL) }
        }
    }
}

@Composable
private fun LevelScreen(go: (String) -> Unit) {
    BackHandler { go("") }
    Screen("¿Qué tan fuerte lo quieres?", { go("") }) {
        Panel {
            Text(if (canPairItself) "Blindaje · Recomendado" else "Blindaje", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Bullets(
                REFUSES,
                "La salida es restablecer el celular de fábrica.",
                NEEDS,
            )
            Big("Quiero Blindaje") { go(Wizard(Plan.BLINDAJE, Step.REASON, pc = !canPairItself).save()) }
        }
        Panel {
            Text("Básico", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Bullets("Frena los impulsos.", "Alguien con tiempo y conocimientos puede quitarlo.", "Necesitas dar unos permisos en Ajustes.")
            Soft("Empezar con Básico") { go(Wizard(Plan.BASICO, Step.REASON).save()) }
        }
        Small("Puedes pasar de Básico a Blindaje después.")
    }
}

@Composable
private fun StepScreen(w: Wizard, f: Facts, a: Actions, open: (Route) -> Unit, go: (String) -> Unit) {
    val c = LocalContext.current
    val steps = Wizard.steps(w.plan, w.pc, isXiaomi)
    val to = { s: Step, pc: Boolean -> go(Wizard(w.plan, s, pc).save()) }
    val next = { to(Wizard.next(steps, w.step, f), w.pc) }
    val back = {
        if (w.step == Step.PAIR) Provisioner.reset(c) // retira el aviso que pide los 6 números
        val before = Wizard.previous(steps, w.step)
        if (before != null) to(before, w.pc) else go(if (w.plan == Plan.SUBIR) "" else LEVEL)
    }
    BackHandler(onBack = back)
    val done = Wizard.done(w.step, f)
    AutoNext(w.step, done, next)

    val n = steps.indexOf(w.step) + 1
    val progress: @Composable () -> Unit = {
        Small("Paso $n de ${steps.size}")
        LinearProgressIndicator({ n / steps.size.toFloat() }, Modifier.fillMaxWidth())
    }
    key(w.step) {
        Screen(w.step.title, back, progress) {
            if (done) Callout("Listo", Tone.OK)
            when (w.step) {
                Step.REASON -> {
                    var reason by remember { mutableStateOf(Store.reason(c)) }
                    ReasonFields { reason = it }
                    Big("Seguir", reason.trim().length >= 10, next)
                }
                Step.CONNECT -> ConnectStep(f, a, next) { to(Step.COMPUTER, true) }
                Step.PAIR -> PairStep(f, a) { to(Step.COMPUTER, true) }
                Step.COMPUTER -> {
                    if (!done) PcSteps(Goal.PREPARE, a)
                    if (canPairItself) Link("Hacerlo sin computadora") { to(Step.CONNECT, false) }
                }
                Step.FILTER -> if (!done) FilterHelp(f, a)
                Step.GUARD -> if (!done) GuardHelp(f, a)
                Step.AWAKE -> AwakeHelp(f, a)
                Step.CHECK -> CheckStep(f, a, open)
                Step.TRY -> TryStep(f, a, open, next)
                Step.CLOSE -> CloseStep(w, f, a, Wizard.missing(steps, f)) { to(it, w.pc) }
            }
            // En la lista, lo último (que no se duerma) ayuda pero no impide seguir.
            if (done || (w.step == Step.CHECK && f.filtering && f.guard)) Big("Seguir", onClick = next)
        }
    }
}

// --- Vincular ------------------------------------------------------------------------------

@Composable
private fun ConnectStep(f: Facts, a: Actions, next: () -> Unit, usePc: () -> Unit) {
    val dev = devOptions()
    Text("Así la app se da los permisos sola. Necesitas Wi‑Fi.")
    Numbered(
        "En Ajustes > Acerca del teléfono, toca 7 veces «Versión del SO» o «Número de compilación».".takeIf { !f.devOptions },
        "Entra en «$dev».",
        "Enciende «Depuración USB (ajustes de seguridad)». Pide tu cuenta Xiaomi y tu SIM.".takeIf { isXiaomi },
        "Enciende «${settingsText("enable_adb_wireless", "Depuración inalámbrica")}» y acepta. Luego vuelve aquí.",
    )
    if (f.xiaomi && f.wireless) {
        Callout("«Depuración inalámbrica» ya está encendida. ¿También «Depuración USB (ajustes de seguridad)»?")
        Big("Sí, las dos", onClick = next)
        Soft("Abrir $dev", onClick = a::openDevOptions)
    } else if (f.devOptions) {
        Big("Abrir $dev", onClick = a::openDevOptions)
    } else {
        Big("Abrir Acerca del teléfono", onClick = a::openAboutPhone)
        Soft("Abrir $dev", onClick = a::openDevOptions)
    }
    Link("Usar una computadora", usePc)
}

@Composable
private fun PairStep(f: Facts, a: Actions, usePc: () -> Unit) {
    val state by Provisioner.state.collectAsStateWithLifecycle()
    (state as? ProvisionState.Working)?.let {
        Callout(it.step, Tone.CHECKING)
        LinearProgressIndicator(Modifier.fillMaxWidth())
        Text("No cierres la app ni apagues el Wi‑Fi.")
        return
    }
    val failed = (state as? ProvisionState.Done)?.takeIf { !it.ok }
    val waiting = state is ProvisionState.WaitingCode
    if (failed != null) {
        Callout(failed.message)
        Soft("Abrir ${devOptions()}", onClick = a::openDevOptions)
    }
    Numbered(
        "Toca «Preparar». Se abre Ajustes.",
        "Entra en «${settingsText("enable_adb_wireless", "Depuración inalámbrica")}», enciéndela si está apagada y toca «${
            settingsText("adb_pair_method_code_title", "Vincular dispositivo con un código de vinculación")
        }».",
        "Verás 6 números. No cierres esa ventana.",
        "Baja las notificaciones, toca «Escribir código» y pon los 6 números.",
    )
    if (waiting) Callout("Esperando los 6 números…", Tone.CHECKING)
    Big(if (waiting) "Preparar otra vez" else "Preparar", onClick = a::prepareCode)
    if (f.keys) Link("Intentar sin los números", a::reconnect) // vale si ya se vinculó una vez
    Help("¿No te deja escribir el código?", open = failed != null) { TypeHere(waiting) }
    Link("Usar una computadora", usePc)
}

/** La ventana del código se cierra al salir de Ajustes, salvo en pantalla dividida: es la salida si el aviso no deja escribir. */
@Composable
private fun TypeHere(waiting: Boolean) {
    val c = LocalContext.current
    var code by rememberSaveable { mutableStateOf("") }
    if (isXiaomi) Text("En Ajustes > Notificaciones, cambia el estilo a «Android» y prueba otra vez.")
    Text("O pon Ajustes y esta app en pantalla dividida, toca «Preparar» y escribe aquí los números:")
    OutlinedTextField(
        code, { code = it.filter(Char::isDigit).take(6) }, Modifier.fillMaxWidth(), label = { Text("6 números") }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
    )
    Soft("Enviar", waiting && code.length == 6) { Provisioner.onCode(c, code) {}; code = "" }
}

@Composable
private fun devOptions() = settingsText("development_settings_title", "Opciones para desarrolladores")

@Composable
private fun PcSteps(goal: Goal, a: Actions) {
    val dev = devOptions()
    Numbered(
        "En el celular, abre «$dev» y enciende «Depuración USB»" + if (isXiaomi) " y «Depuración USB (ajustes de seguridad)»." else ".",
        "Conéctalo con el cable a una computadora que tenga ADB.",
        "Escribe esto en la computadora:",
    )
    Copyable(ShellVerdict.pcCommand(goal), a::copy)
    Soft("Abrir $dev", onClick = a::openDevOptions)
    Small("En cuanto termine, esta pantalla cambia sola.")
}

// --- Encender, probar y cerrar ---------------------------------------------------------------

@Composable
private fun CheckStep(f: Facts, a: Actions, open: (Route) -> Unit) {
    var slow by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        a.turnOn()
        delay(8_000) // antes de eso lo normal es que se esté encendiendo solo
        slow = true
    }
    Text("Esto se enciende solo. Espera un momento.")
    val fix = if (slow) "Arreglarlo" else null
    Mark("El filtro", f.filtering, fix) { a.turnOn(); open(Route.FILTER) }
    Mark("El guardián", f.guard, fix) { open(Route.GUARD) }
    Mark("Que no se duerma", f.awake, fix) { open(Route.AWAKE) }
}

@Composable
private fun TryStep(f: Facts, a: Actions, open: (Route) -> Unit, next: () -> Unit) {
    Text("Antes de cerrar, abre tu banco, WhatsApp y Netflix. Si algo falla, no sigas.")
    // Cerrada la app, el guardián no deja entrar en esa pantalla; a quien sube de nivel ya se lo fija Chrome.
    if (!f.locked) Small("¿Usas Chrome? En Configuración > Privacidad y seguridad > Usar DNS seguro, déjalo en automático o apágalo. Después ya no se podrá.")
    if (f.filtering) {
        Big("Ya los probé y funcionan", onClick = next)
    } else {
        Callout("Ahora mismo el filtro no funciona. Sin él, esta prueba no dice nada.")
        Big("Encender el filtro") { a.turnOn(); open(Route.FILTER) }
    }
    Help("Algo falla") {
        Text("Prueba con otro filtro. Si sigue igual, apágalo: todavía no se ha cerrado nada.")
        Soft("Probar otro filtro") { open(Route.PROVIDER) }
        if (f.filter !is FilterState.Off) Soft("Apagar el filtro por ahora", onClick = a::turnOffForNow)
    }
}

@Composable
private fun CloseStep(w: Wizard, f: Facts, a: Actions, missing: Step?, to: (Step) -> Unit) {
    if (missing != null) {
        Callout("Falta algo por encender. Hasta entonces no se puede cerrar.")
        Big("Ir a ese paso") { to(missing) }
        return
    }
    if (f.shortcut) {
        Callout("El guardián tiene un atajo, como las dos teclas de volumen o un botón flotante. Con él se apaga de un toque.")
        if (canPairItself) Numbered("Abre Accesibilidad y entra en Secret Savior.", "Apaga el atajo o acceso directo. El guardián déjalo encendido.")
        else Numbered("Abre Accesibilidad y entra en el acceso directo de las teclas de volumen.", "Apágalo. El guardián déjalo encendido.")
        Big("Abrir Accesibilidad", onClick = a::openAccessibility)
        return
    }
    val strong = w.plan != Plan.BASICO
    var copied by rememberSaveable { mutableStateOf(false) }
    var phrase by rememberSaveable { mutableStateOf("") }
    var ask by remember { mutableStateOf(false) }
    var byPc by rememberSaveable { mutableStateOf(false) }

    Text(if (strong) "Esto es definitivo:" else "Después de esto:")
    if (strong) {
        Bullets(
            REFUSES,
            "La salida es restablecer el celular de fábrica, y eso borra todo.",
            "Ajustes dirá que tu organización administra el celular. Es esta app.",
            CLOSES_X,
        )
        Tick("Tengo copia de mis fotos y contactos.", copied) { copied = it }
    } else {
        Bullets("No habrá botón para apagarlo.", CLOSES_X, "Alguien con tiempo y conocimientos podría quitarlo.")
    }
    // Quien sube desde Básico ya se comprometió: le basta con confirmar.
    if (!f.locked) {
        OutlinedTextField(
            phrase, { phrase = it }, Modifier.fillMaxWidth(), label = { Text("Escribe $PHRASE") }, singleLine = true,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Characters),
        )
    }
    if (strong && !w.pc && !f.wireless && !f.secure) { // con el permiso la enciende la app
        Callout("«Depuración inalámbrica» está apagada. Enciéndela para poder seguir.")
        Soft("Abrir Ajustes", onClick = a::openDevOptions)
    }
    if (byPc) {
        PcSteps(Goal.OWNER, a)
    } else {
        val ok = (copied || !strong) && (f.locked || phrase.trim().equals(PHRASE, ignoreCase = true))
        Big(if (strong) "Poner Blindaje" else "Cerrar para siempre", ok) { ask = true }
    }
    if (ask) {
        Ask("¿Hoy es buen día para decidir esto?", "Si dudas, espera a mañana.", if (strong) "Sí, ponerlo" else "Sí, cerrar", { ask = false }) {
            when {
                !strong -> a.askAdmin()
                w.pc -> byPc = true
                else -> a.seal()
            }
        }
    }
}

/** Mientras se pone el Blindaje y al acabar, bien o mal. Sale por encima de todo: es el momento que no tiene vuelta. */
@Composable
fun SealScreen(
    state: ProvisionState, f: Facts, a: Actions, finish: () -> Unit, basic: () -> Unit, pair: () -> Unit, usePc: () -> Unit,
) {
    val done = state as? ProvisionState.Done
    when {
        done == null -> Screen("Poniendo el Blindaje") {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            Callout((state as? ProvisionState.Working)?.step ?: "Un momento…", Tone.CHECKING)
            Text("Suele tardar menos de un minuto. No cierres la app ni apagues el Wi‑Fi.")
        }
        done.ok -> Screen("Blindaje puesto") {
            Text("Desde hoy es Android quien no deja quitar esta app. Ajustes dirá que tu organización administra el celular: es ésta.")
            Big("Entendido", onClick = finish)
        }
        else -> Screen("No se pudo poner el Blindaje") {
            Callout(if (f.locked) "Sigues en Básico." else "No se cerró nada.")
            Text(done.message)
            Big("Intentar otra vez", onClick = a::seal)
            if (canPairItself && !f.paired) Soft("Vincular otra vez", onClick = pair)
            Soft("Abrir ${devOptions()}", onClick = a::openDevOptions)
            Soft("Usar una computadora", onClick = usePc)
            Link("Quedarme en Básico", basic)
        }
    }
}
