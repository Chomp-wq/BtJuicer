package com.secretsavior.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.secretsavior.filter.FilterState
import kotlinx.coroutines.delay

private const val SELF_REPAIR_MS = 10_000L

@Composable
fun HomeScreen(f: Facts, a: Actions, fix: (Fix) -> Unit, open: (Route) -> Unit, upgrade: () -> Unit) {
    // Lo que la app arregla sola no se enseña en rojo hasta que ha tenido tiempo de arreglarlo.
    val broken = (f.filter is FilterState.Off && f.setsDns) || (!f.guard && f.secure)
    var waited by remember(broken) { mutableStateOf(false) }
    LaunchedEffect(broken) {
        if (broken) {
            a.turnOn()
            delay(SELF_REPAIR_MS)
            waited = true
        }
    }
    val now = f.copy(repairing = broken && !waited)
    val state = resolve(now)
    val others = if (state.fix == null) 0 else problems(now).size - 1
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        StateCard(state, more = if (others > 0) "(y $others ${if (others == 1) "cosa" else "cosas"} más)" else "") { state.fix?.let(fix) }
        Text(
            "Día ${f.day} · ${if (f.owner) "Blindaje" else "Básico"}",
            Modifier.padding(vertical = 8.dp), style = MaterialTheme.typography.titleLarge,
        )
        Button({ open(Route.URGE) }, Modifier.fillMaxWidth().heightIn(min = 72.dp)) {
            Text("Tengo ganas", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        }
        if (!f.owner) Link("Subir a Blindaje", upgrade)
        Link("Más") { open(Route.MORE) }
    }
}
