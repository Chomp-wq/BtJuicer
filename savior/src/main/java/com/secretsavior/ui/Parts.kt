package com.secretsavior.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** Toda pantalla es esto: se desplaza siempre, para que con la letra al 200 % no quede ningún botón fuera. */
@Composable
fun Screen(title: String, back: (() -> Unit)? = null, above: @Composable () -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (back != null) {
            TextButton(onClick = back, contentPadding = PaddingValues(end = 12.dp), modifier = Modifier.heightIn(min = 48.dp)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, null)
                Text("Atrás", Modifier.padding(start = 8.dp))
            }
        }
        above()
        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        content()
    }
}

@Composable
fun Big(text: String, enabled: Boolean = true, onClick: () -> Unit) =
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 56.dp), enabled) { Text(text, textAlign = TextAlign.Center) }

@Composable
fun Soft(text: String, enabled: Boolean = true, onClick: () -> Unit) =
    OutlinedButton(onClick, Modifier.fillMaxWidth().heightIn(min = 56.dp), enabled) { Text(text, textAlign = TextAlign.Center) }

@Composable
fun Link(text: String, onClick: () -> Unit) =
    TextButton(onClick, Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(text) }

@Composable
fun Small(text: String) = Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun Numbered(vararg steps: String?) = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    steps.filterNotNull().forEachIndexed { i, s ->
        Row {
            Text("${i + 1}.", Modifier.widthIn(min = 28.dp), fontWeight = FontWeight.Bold)
            Text(s)
        }
    }
}

@Composable
fun Bullets(vararg lines: String) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for (s in lines) Row { Text("•", Modifier.widthIn(min = 20.dp)); Text(s) }
}

@Composable
fun Panel(content: @Composable ColumnScope.() -> Unit) =
    Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp), content = content) }

/** Aviso de estado: siempre icono, palabra y color, nunca sólo el color. */
@Composable
fun StateCard(s: HomeState, more: String = "", onFix: () -> Unit = {}) {
    val (back, front) = toneColors(s.tone)
    Card(
        Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
        colors = CardDefaults.cardColors(containerColor = back, contentColor = front),
    ) {
        Column(Modifier.padding(20.dp), Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val icon = when (s.tone) {
                    Tone.OK -> Icons.Filled.CheckCircle
                    Tone.WARN -> Icons.Filled.Warning
                    Tone.BAD -> Icons.Filled.Error
                    Tone.CHECKING -> Icons.Filled.Refresh
                }
                Icon(icon, null, Modifier.size(32.dp))
                Text(s.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            }
            Text(listOf(s.text, more).filter { it.isNotEmpty() }.joinToString(" "))
            s.button?.let { Big(it, onClick = onFix) }
        }
    }
}

@Composable
fun Callout(text: String, tone: Tone = Tone.WARN) {
    val (back, front) = toneColors(tone)
    Surface(Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }, MaterialTheme.shapes.medium, back, front) {
        Text(text, Modifier.padding(16.dp))
    }
}

/** Una línea de la lista que se va marcando sola; si no se marca, trae su propia salida. */
@Composable
fun Mark(label: String, ok: Boolean, button: String?, onClick: () -> Unit) = Panel {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(
            if (ok) Icons.Filled.CheckCircle else Icons.Outlined.Circle, null,
            tint = if (ok) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,
        )
        Text(label, Modifier.weight(1f))
        Text(if (ok) "Listo" else "Falta", style = MaterialTheme.typography.bodySmall)
    }
    if (!ok && button != null) Soft(button, onClick = onClick)
}

@Composable
fun Tick(text: String, on: Boolean, set: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(on, role = Role.Checkbox, onValueChange = set),
    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
) {
    Checkbox(on, null)
    Text(text)
}

/**
 * Sigue sola cuando lo que faltaba se cumple. Si ya estaba hecho al entrar no se mueve: así se
 * puede volver a un paso anterior sin que la pantalla se escape.
 */
@Composable
fun AutoNext(step: Any, done: Boolean, next: () -> Unit) {
    val atEntry = remember(step) { done }
    val go by rememberUpdatedState(next)
    LaunchedEffect(step, done) {
        if (done && !atEntry) {
            delay(1_000) // que dé tiempo a leer «Listo»
            go()
        }
    }
}

/** Ayuda plegada: un enlace que, al tocarlo (o si [open]), enseña el resto. */
@Composable
fun Help(title: String, open: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    var tapped by rememberSaveable(title) { mutableStateOf(false) }
    if (tapped || open) Panel { Text(title, fontWeight = FontWeight.Bold); content() } else Link(title) { tapped = true }
}

@Composable
fun Copyable(text: String, copy: (String) -> Unit) = Panel {
    SelectionContainer { Text(text, fontFamily = FontFamily.Monospace) }
    Soft("Copiar") { copy(text) }
}

@Composable
fun Ask(title: String, text: String, yes: String, onNo: () -> Unit, onYes: () -> Unit) = AlertDialog(
    onDismissRequest = onNo,
    title = { Text(title) },
    text = { Text(text, Modifier.verticalScroll(rememberScrollState())) },
    confirmButton = { Button({ onNo(); onYes() }, Modifier.heightIn(min = 48.dp)) { Text(yes) } },
    dismissButton = { TextButton(onNo, Modifier.heightIn(min = 48.dp)) { Text("Todavía no") } },
)
