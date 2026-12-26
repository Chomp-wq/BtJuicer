package com.secretsavior.ui

import android.app.Activity
import android.content.Context
import android.os.SystemClock
import android.telephony.TelephonyManager
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.secretsavior.data.Store
import com.secretsavior.guard.safelyOr
import kotlinx.coroutines.delay

/** Suave a propósito: aguantar el aire siete segundos, como antes, cuesta más de lo que ayuda. */
enum class Breath(val word: String, val seconds: Int) {
    IN("Inhala", 4), HOLD("Espera", 2), OUT("Exhala", 6);

    companion object {
        private val CYCLE = entries.sumOf { it.seconds }

        fun at(second: Long): Breath {
            var left = Math.floorMod(second, CYCLE.toLong())
            for (b in entries) {
                if (left < b.seconds) return b
                left -= b.seconds
            }
            return OUT
        }
    }
}

private const val URGE_SECONDS = 10 * 60L

private val IDEAS = listOf(
    "Levántate y sal del cuarto.",
    "Toma un vaso de agua, de pie.",
    "Haz 20 lagartijas.",
    "Lávate la cara con agua fría.",
    "Deja el celular en otro cuarto y vuelve en 10 minutos.",
)

/** Siempre oscura y con la pantalla encendida. No guarda cuántas veces se abrió: aquí no se lleva la cuenta de nada. */
@Composable
fun UrgeScreen(a: Actions, close: () -> Unit) = SaviorTheme(dark = true) {
    val c = LocalContext.current
    val view = LocalView.current
    DisposableEffect(view) {
        view.keepScreenOn = true
        // Los iconos de la barra de estado siguen al tema del teléfono; aquí el fondo es oscuro siempre.
        val bar = (view.context as? Activity)?.window?.let { WindowCompat.getInsetsController(it, view) }
        val light = bar?.isAppearanceLightStatusBars
        bar?.isAppearanceLightStatusBars = false
        onDispose {
            view.keepScreenOn = false
            if (light != null) bar.isAppearanceLightStatusBars = light
        }
    }
    // Reloj de arranque: sobrevive a girar la pantalla y no depende de la hora del teléfono.
    var start by rememberSaveable { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    var second by remember { mutableLongStateOf(0L) }
    var passed by rememberSaveable { mutableStateOf(false) }
    var idea by rememberSaveable { mutableIntStateOf(-1) }
    // Sólo con la pantalla delante: si no, seguiría redibujándose cada segundo con la app en segundo plano.
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(start, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                second = ((SystemClock.elapsedRealtime() - start) / 1000).coerceAtLeast(0)
                delay(1_010 - (SystemClock.elapsedRealtime() - start) % 1000) // 10 ms de más: despertar antes de tiempo repite la vuelta
            }
        }
    }
    val left = (URGE_SECONDS - second).coerceAtLeast(0)

    if (passed) {
        Screen("Bien hecho") {
            Text("Ahora deja el celular un rato.")
            Big("Cerrar", onClick = close)
        }
        return@SaviorTheme
    }
    Screen("Esto pasa solo", above = { TextButton(close, Modifier.heightIn(min = 48.dp)) { Text("Salir") } }) {
        if (left > 0) {
            Text("Aguanta 10 minutos. Nada más.")
            Breathing(second)
            // Sin región viva: TalkBack no debe leer un número cada segundo.
            Text("%d:%02d".format(left / 60, left % 60), Modifier.fillMaxWidth(), style = MaterialTheme.typography.displaySmall, textAlign = TextAlign.Center)
        } else {
            Text("Pasaron 10 minutos. ¿Cómo vas?")
            Big("Ya pasó") { passed = true }
            Soft("Otros 10 minutos") { start = SystemClock.elapsedRealtime() }
        }
        Panel {
            Text("Tu razón", fontWeight = FontWeight.Bold)
            Text(Store.reason(c).ifBlank { "Recuerda por qué empezaste." })
        }
        val phone = Store.contactPhone(c)
        if (phone.isNotBlank()) Big("Llamar a ${Store.contactName(c).ifBlank { phone }}") { a.dial(phone) }
        if (idea >= 0) Callout(IDEAS[idea % IDEAS.size], Tone.OK)
        Soft(if (idea < 0) "Dame algo que hacer" else "Otra cosa") { idea++ }
        if (left > 0) Link("Ya pasó") { passed = true }
        if (remember { inMexico(c) }) {
            Small("¿Necesitas hablar con alguien? Línea de la Vida: gratis, 24 horas.")
            Link("Llamar al 800 911 2000") { a.dial("8009112000") }
        }
    }
}

/** La palabra va fuera del círculo y cambia aunque el teléfono tenga las animaciones apagadas. */
@Composable
private fun Breathing(second: Long) = Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
    val breath = Breath.at(second)
    val size by animateFloatAsState(
        if (breath == Breath.OUT) 0.5f else 1f, tween(breath.seconds * 1000, easing = LinearEasing), label = "respiración",
    )
    Box(Modifier.padding(12.dp).size(150.dp).scale(size).background(MaterialTheme.colorScheme.secondaryContainer, CircleShape).clearAndSetSemantics {})
    Text(breath.word, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.headlineMedium)
}

private fun inMexico(c: Context): Boolean = safelyOr("país", false) {
    val tm = c.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
    tm.simCountryIso.equals("mx", ignoreCase = true)
}
