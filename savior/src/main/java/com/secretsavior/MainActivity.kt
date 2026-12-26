package com.secretsavior

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper
import com.secretsavior.guard.Watchdog
import com.secretsavior.guard.safely
import com.secretsavior.ui.Actions
import com.secretsavior.ui.SaviorApp
import com.secretsavior.ui.SaviorTheme

class MainActivity : ComponentActivity() {

    private val actions = Actions(this)
    private var urge by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        safely("filtro") { FilterKeeper.start(this) }
        safely("acceso directo") { offerShortcut() }
        if (savedInstanceState == null) urge = intent?.action == ACTION_URGE
        setContent { SaviorTheme { SaviorApp(actions, urge, seen = { urge = false }) } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_URGE) urge = true
    }

    override fun onResume() {
        super.onResume()
        safely("al volver") {
            if (Store.isLocked(this)) Watchdog.ensure(this)
            if (Store.filterWanted(this)) FilterKeeper.ensure(this)
            FilterKeeper.recheck(this)
        }
    }

    /** Las ganas llegan lejos de la app: manteniendo pulsado el icono, un toque. Con un nombre discreto. */
    private fun offerShortcut() {
        ShortcutManagerCompat.pushDynamicShortcut(
            this,
            ShortcutInfoCompat.Builder(this, "respirar")
                .setShortLabel("Respirar")
                .setIcon(IconCompat.createWithResource(this, R.mipmap.ic_launcher))
                .setIntent(Intent(this, MainActivity::class.java).setAction(ACTION_URGE))
                .build(),
        )
    }

    companion object {
        /** Abre la pantalla «Tengo ganas» directamente. */
        const val ACTION_URGE = "com.secretsavior.URGE"
    }
}
