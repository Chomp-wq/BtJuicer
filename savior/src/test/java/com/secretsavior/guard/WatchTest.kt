package com.secretsavior.guard

import android.view.accessibility.AccessibilityEvent
import com.secretsavior.guard.FilterGap.Look
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Que el guardián cueste casi nada, no moleste y no se quede ciego. */
class WatchTest {

    @Test
    fun onlyWhatATouchMayHaveCausedIsCovered() {
        val t = Touches()
        assertTrue("sin leer aún la pantalla", t.mayExplain(0))
        t.touched(10_000)
        assertTrue(t.mayExplain(60_000)) // nadie la ha leído desde ese toque
        t.read(10_200)
        assertTrue("lo que abre un toque puede tardar", t.mayExplain(11_400))
        assertFalse("la lista de Wi-Fi cambia sola", t.mayExplain(12_000))
        t.touched(20_000)
        assertTrue(t.mayExplain(20_100))
        t.read(19_900) // esta lectura empezó antes del toque: no lo vio
        assertTrue(t.mayExplain(25_000))
    }

    private val own = "com.secretsavior.app"
    private val browsers = setOf("com.android.chrome", "org.mozilla.firefox")
    private val whatsapp = "com.whatsapp"
    private val vendorOfThisPhone = "com.vivo.safecenter"

    private fun config(m: WatchMode) = Watch.config(m, own, browsers, setOf(vendorOfThisPhone))
    private fun Watch.Config.wants(type: Int) = events and type != 0

    // --- Qué se pide --------------------------------------------------------------------------

    @Test
    fun ownerNeverLooksAtTheSystem() {
        val c = config(Watch.restingMode(Tier.OWNER))
        assertTrue(c.packages!!.none { Watch.isSurface(it) || it == Watch.SYSTEMUI })
        assertTrue(c.packages!!.containsAll(browsers + Watch.X_APPS + Watch.SEARCH_APPS + Watch.FEED_APPS + own))
        assertFalse(c.windows)
        assertFalse(c.cache)
        assertEquals(AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED, c.events)
    }

    @Test
    fun atRestNoAppSendsItsContentAndChatsSendNothing() {
        for (tier in Tier.values()) {
            val c = config(Watch.restingMode(tier))
            assertFalse("$tier", c.wants(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED))
            assertFalse("$tier", c.wants(AccessibilityEvent.TYPE_VIEW_SCROLLED))
            assertFalse("$tier", whatsapp in c.packages!!)
        }
    }

    @Test
    fun beforeLockingOnlyTheVendorSecurityAppIsWatched() {
        val c = config(Watch.restingMode(Tier.NONE))
        assertTrue("com.miui.securitycenter" in c.packages!!)
        assertTrue(vendorOfThisPhone in c.packages!!)
        assertTrue(c.packages!!.none { it in browsers || it == "com.android.settings" })
        // La lista de autoencendido se desplaza sin abrir ventana.
        assertTrue(config(WatchMode.SETUP_AUTOSTART).wants(AccessibilityEvent.TYPE_VIEW_SCROLLED))
    }

    @Test
    fun basicHearsOfEverySystemScreenOpening() {
        val p = config(Watch.restingMode(Tier.BASIC)).packages!!
        for (pkg in listOf(
            "com.android.settings", "com.google.android.packageinstaller", "com.miui.packageinstaller",
            "com.google.android.permissioncontroller", "com.android.vpndialogs", "com.miui.securitycenter", vendorOfThisPhone,
        )) assertTrue(pkg, pkg in p)
    }

    @Test
    fun withASystemScreenInFrontLeavingToAnyAppIsNoticed() {
        val c = config(WatchMode.SURFACE)
        // Ese aviso no lleva paquete: con una lista puesta Android no lo entrega.
        assertNull(c.packages)
        assertTrue(c.wants(AccessibilityEvent.TYPE_WINDOWS_CHANGED))
        assertTrue(c.windows)
    }

    @Test
    fun surfacesAreToldApart() {
        assertEquals(Policy.Surface.VENDOR, Watch.surfaceOf("com.miui.securitycenter"))
        assertEquals(Policy.Surface.INSTALLER, Watch.surfaceOf("com.miui.packageinstaller"))
        assertEquals(Policy.Surface.VPN_DIALOGS, Watch.surfaceOf("com.android.vpndialogs"))
        assertEquals(Policy.Surface.PERMISSIONS, Watch.surfaceOf("com.google.android.permissioncontroller"))
        assertEquals(Policy.Surface.SETTINGS, Watch.surfaceOf("com.android.settings"))
        assertTrue(Watch.KNOWN_SURFACES.all(Watch::isSurface))
        assertFalse(Watch.isSettings("com.android.packageinstaller"))
    }

    // --- Varias ventanas a la vista ----------------------------------------------------------------

    private val names = HashMap<Int, String>()

    private fun win(pkg: String, app: Boolean = true, pip: Boolean = false, focused: Boolean = false, tall: Boolean = true): Win {
        val id = names.size + 1
        names[id] = pkg
        return Win(id, app, pip, focused, tall)
    }

    private fun seen(vararg ws: Win) = Screen.surfaces(ws.toList()) { names[it.id] }.map { names[it.id] }
    private fun shade(vararg ws: Win) = Screen.shadeOnTop(ws.toList()) { names[it.id] }

    private val settings = "com.android.settings"
    private val security = "com.miui.securitycenter"

    @Test
    fun floatingVideoOrBubbleDoesNotBlindIt() {
        assertEquals(listOf(settings), seen(win("com.google.android.youtube", pip = true, tall = false), win(settings, focused = true)))
        assertEquals(listOf(settings), seen(win("com.facebook.orca", app = false, tall = false), win(settings, focused = true)))
        // Una app en ventana flotante normal encima, tenga o no el foco.
        assertEquals(listOf(settings), seen(win(whatsapp, focused = true), win(settings)))
    }

    @Test
    fun splitScreenLooksAtBothAndTheFocusedOneFirst() {
        assertEquals(listOf(settings, security), seen(win(security), win(settings, focused = true)))
    }

    @Test
    fun vendorSidebarIsNotTheSecurityApp() {
        assertEquals(emptyList<String>(), seen(win(security, app = false, tall = false), win(whatsapp, focused = true)))
        assertEquals(listOf(security), seen(win(security, app = false, focused = true, tall = false)))
    }

    @Test
    fun shadeCountsOnlyWhenItIsAboveTheSettings() {
        assertTrue(shade(win(Watch.SYSTEMUI, app = false), win(settings)))
        assertFalse("la barra de estado", shade(win(Watch.SYSTEMUI, app = false, tall = false), win(settings)))
        assertFalse("por debajo", shade(win(settings), win(Watch.SYSTEMUI, app = false)))
        assertTrue("tapada por un vídeo en miniatura", shade(win("a", pip = true), win(Watch.SYSTEMUI, app = false), win(settings)))
        assertFalse(shade())
    }

    // --- Navegar sin filtro -------------------------------------------------------------------------

    /** Mira cada 1,5 s, como el guardián, desde [from] hasta [to]. */
    private fun FilterGap.run(from: Long, to: Long, filtering: Boolean = false): List<Look> =
        (from..to step 1_500L).map { look(filtering, it) }

    @Test
    fun aPassingCutNeverClosesTheBrowser() {
        val g = FilterGap()
        assertEquals(listOf(Look.FINE), g.run(0, 0, filtering = true))
        val first = g.run(1_500, 18_000)
        assertEquals(Look.STARTED, first.first())
        assertTrue(first.drop(1).all { it == Look.WAITING })
        assertEquals(Look.FINE, g.look(true, 19_500))
        // Otro corte empieza a contar de cero.
        assertTrue(g.run(21_000, 39_000).none { it == Look.CLOSE })
    }

    @Test
    fun twentySecondsWithoutFilterCloseIt() {
        val looks = FilterGap().run(0, 21_000)
        assertEquals(Look.CLOSE, looks.last())
        assertEquals(1, looks.count { it == Look.CLOSE })
    }

    @Test
    fun timeWithTheBrowserOutOfSightDoesNotCount() {
        val g = FilterGap()
        g.run(0, 9_000)
        assertEquals(Look.STARTED, g.look(false, 60_000))
    }

    @Test
    fun reopeningStillWithoutFilterDoesNotGiveAnotherTwentySeconds() {
        val g = FilterGap()
        g.run(0, 21_000)
        assertEquals(Look.CLOSE, g.look(false, 40_000))
        assertEquals(Look.FINE, g.look(true, 41_000))
        assertEquals(Look.STARTED, g.look(false, 42_000))
    }
}
