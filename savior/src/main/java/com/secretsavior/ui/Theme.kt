package com.secretsavior.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.sp

/*
 * Colores fijos, no los del fondo de pantalla: con el color dinámico «todo bien» podía salir
 * naranja. Todos los pares de texto y fondo pasan de 6:1 de contraste.
 */
private val Light = lightColorScheme(
    primary = Color(0xFF1B6B4A), onPrimary = Color.White,
    background = Color(0xFFF7F8F6), onBackground = Color(0xFF17201C),
    surface = Color(0xFFF7F8F6), onSurface = Color(0xFF17201C), onSurfaceVariant = Color(0xFF4A5650),
    surfaceContainerHighest = Color.White, surfaceContainerHigh = Color.White, surfaceVariant = Color(0xFFE3E8E4),
    secondaryContainer = Color(0xFFD9F0E3), onSecondaryContainer = Color(0xFF0C3B28),
    outline = Color(0xFF4A5650), error = Color(0xFFA3261B),
)

private val Dark = darkColorScheme(
    primary = Color(0xFF7FD6AB), onPrimary = Color(0xFF06281A),
    background = Color(0xFF111613), onBackground = Color(0xFFE6EBE7),
    surface = Color(0xFF111613), onSurface = Color(0xFFE6EBE7), onSurfaceVariant = Color(0xFFB4BFB8),
    surfaceContainerHighest = Color(0xFF1B221E), surfaceContainerHigh = Color(0xFF1B221E), surfaceVariant = Color(0xFF2A332E),
    secondaryContainer = Color(0xFF17402F), onSecondaryContainer = Color(0xFFD3F5E3),
    outline = Color(0xFFB4BFB8), error = Color(0xFFFFB0A6),
)

private val LocalDark = staticCompositionLocalOf { false }

/** Fondo y texto de la tarjeta de estado. */
@Composable
fun toneColors(tone: Tone): Pair<Color, Color> = if (LocalDark.current) {
    when (tone) {
        Tone.OK -> Color(0xFF17402F) to Color(0xFFD3F5E3)
        Tone.WARN -> Color(0xFF4A2F0E) to Color(0xFFFFE6C9)
        Tone.BAD -> Color(0xFF5A1B15) to Color(0xFFFFE0DC)
        Tone.CHECKING -> Color(0xFF2A332E) to Color(0xFFE6EBE7)
    }
} else {
    when (tone) {
        Tone.OK -> Color(0xFFD9F0E3) to Color(0xFF0C3B28)
        Tone.WARN -> Color(0xFFFFE8CC) to Color(0xFF4A2800)
        Tone.BAD -> Color(0xFFFBDEDA) to Color(0xFF5C120B)
        Tone.CHECKING -> Color(0xFFE3E8E4) to Color(0xFF17201C)
    }
}

/** Nada por debajo de 14 sp: los estilos pequeños de Material bajan a 11 y 12. */
private val Letters = Typography().run {
    copy(
        bodyMedium = bodyMedium.copy(fontSize = 16.sp, lineHeight = 24.sp),
        bodySmall = bodySmall.copy(fontSize = 14.sp, lineHeight = 20.sp),
        labelLarge = labelLarge.copy(fontSize = 16.sp, lineHeight = 22.sp),
        labelSmall = labelSmall.copy(fontSize = 14.sp, lineHeight = 18.sp),
    )
}

@Composable
fun SaviorTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalDark provides dark) {
        MaterialTheme(colorScheme = if (dark) Dark else Light, typography = Letters) { Surface(Modifier.fillMaxSize(), content = content) }
    }
}
