package com.secretsavior.backend

import com.secretsavior.guard.A11yList
import com.secretsavior.guard.ContentRules
import com.secretsavior.guard.LoopBrake
import com.secretsavior.guard.OwnerPolicy
import com.secretsavior.guard.Throttle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BackendLogicTest {

    private val me = "com.secretsavior/com.secretsavior.guard.GuardService"

    // --- accesibilidad ---

    @Test fun mergeIntoEmptyAndNull() {
        assertEquals(me, A11yList.merge(null, me))
        assertEquals(me, A11yList.merge("", me))
        assertEquals(me, A11yList.merge(":", me))
    }

    @Test fun mergeKeepsOthersAndAppends() {
        assertEquals("a/b.C:$me", A11yList.merge("a/b.C", me))
        assertEquals("a/b.C:x/y.Z:$me", A11yList.merge("a/b.C:x/y.Z:", me))
    }

    @Test fun mergeDoesNotDuplicate() {
        val cur = "a/b.C:$me"
        assertEquals(cur, A11yList.merge(cur, me))
        assertEquals(cur.uppercase(), A11yList.merge(cur.uppercase(), me))
    }

    @Test fun shortClassFormIsRecognised() {
        val cur = "com.secretsavior/.guard.GuardService"
        assertTrue(A11yList.contains(cur, me))
        assertEquals(cur, A11yList.merge(cur, me))
    }

    @Test fun isGuardEnabledStyleCheckAcceptsPersistedShortForm() {
        // Lo que guarda AccessibilityManagerService: Status.isGuardEnabled debe verlo como activo.
        assertTrue(A11yList.contains("x/y.Z:com.secretsavior/.guard.GuardService:", me))
        assertFalse(A11yList.contains("x/y.Z", me))
    }

    @Test fun similarServiceIsNotOurs() {
        assertFalse(A11yList.contains("com.secretsavior/com.secretsavior.guard.GuardService2", me))
        assertFalse(A11yList.contains("other.com.secretsavior/com.secretsavior.guard.GuardService", me))
    }

    // --- restricciones ---

    @Test fun restrictionsByApiLevel() {
        val always = setOf("no_safe_boot", "no_add_user", "no_add_managed_profile", "no_network_reset")
        assertEquals(always, OwnerPolicy.restrictions(26, adbBlocked = false, filterWorks = false).toSet())
        assertEquals(always + "no_user_switch", OwnerPolicy.restrictions(28, false, false).toSet())
        assertEquals(always + "no_user_switch", OwnerPolicy.restrictions(34, false, false).toSet())
        assertEquals(always + "no_user_switch" + "no_add_private_profile", OwnerPolicy.restrictions(35, false, false).toSet())
    }

    @Test fun dnsAndVpnAreClosedOnlyOnceTheFilterWorks() {
        // Los nombres exactos importan: uno mal escrito Android lo ignora en silencio (pasó en la 4.0.1).
        val off = OwnerPolicy.restrictions(35, false, filterWorks = false)
        assertFalse("disallow_config_private_dns" in off || "no_config_vpn" in off)
        val on = OwnerPolicy.restrictions(35, false, filterWorks = true)
        assertTrue("disallow_config_private_dns" in on && "no_config_vpn" in on)
        val old = OwnerPolicy.restrictions(28, false, filterWorks = true)
        assertTrue("no_config_vpn" in old)
        assertFalse("disallow_config_private_dns" in old) // existe desde Android 10
    }

    @Test fun adbOnlyWhenTheUserAskedForIt() {
        assertFalse("no_debugging_features" in OwnerPolicy.restrictions(35, false, true))
        assertTrue("no_debugging_features" in OwnerPolicy.restrictions(35, true, true))
    }

    @Test fun factoryResetStaysPossibleAndTheOldBanIsLifted() {
        assertFalse("no_factory_reset" in OwnerPolicy.restrictions(35, true, true))
        assertTrue("no_factory_reset" in OwnerPolicy.OBSOLETE)
        // Quitar y poner la misma en cada ronda sería un vaivén sin fin.
        assertTrue(OwnerPolicy.OBSOLETE.none { it in OwnerPolicy.restrictions(35, true, true) })
    }

    @Test fun neverLocksEveryApp() {
        val all = OwnerPolicy.restrictions(35, true, true)
        assertFalse("no_control_apps" in all)
        assertFalse("no_install_unknown_sources" in all)
    }

    // --- navegadores ---

    @Test fun takingOursOutLeavesTheOthersAlone() {
        assertEquals("a/b.C", A11yList.without("a/b.C:com.secretsavior/.guard.GuardService", me))
        assertEquals("", A11yList.without(me, me))
        for (none in listOf(null, "", "a/b.C")) assertEquals(null, A11yList.without(none, me)) // no se escribe de más
    }

    @Test fun blocklistIsAJsonListWithXAndTheUsersDomains() {
        val l = OwnerPolicy.blocklist(setOf("zeta.com", "alfa.mx", "x.com"))
        for (d in listOf("x.com", "twitter.com", "nitter.net", "croxyproxy.com", "startpage.com", "pornhub.com", "search.brave.com/images")) assertTrue(d, "\"$d\"" in l)
        assertTrue(l.endsWith(",\"alfa.mx\",\"zeta.com\"]"))
        assertEquals("sin repetidos", 1, Regex("\"x\\.com\"").findAll(l).count())
        // Orden estable: se compara con lo ya puesto para no reescribirlo en cada ronda.
        assertEquals(l, OwnerPolicy.blocklist(linkedSetOf("x.com", "alfa.mx", "zeta.com")))
    }

    @Test fun blocklistMatchesWhatTheFilterCallsX() {
        for (d in Regex("\"([^\"]+)\"").findAll(OwnerPolicy.blocklist(emptySet())).map { it.groupValues[1] }) {
            assertTrue(d, ContentRules.urlLooksBlocked(d)) // lo mismo que cierra el guardián en los demás navegadores
            assertTrue(d, d.matches(Regex("[a-z0-9.-]+(/[a-z]+)?")))
        }
    }

    @Test fun thereIsRoomLeftForTheUsersOwnSites() {
        assertTrue(OwnerPolicy.blocklist(emptySet()).count { it == ',' } < 400)
    }

    @Test fun blocklistStaysWithinChromesLimit() {
        val l = OwnerPolicy.blocklist((1..3000).map { "sitio$it.com" }.toSet())
        assertEquals(1000, l.count { it == ',' } + 1)
        assertTrue("\"x.com\"" in l)
    }

    @Test fun ordinaryBrowsersAreNeverHidden() {
        val ordinary = OwnerPolicy.CHROME + OwnerPolicy.CHROME_LIKE + listOf(
            "org.mozilla.firefox", "com.sec.android.app.sbrowser", "com.opera.browser", "com.mi.globalbrowser",
            "com.android.browser", "com.duckduckgo.mobile.android",
        )
        assertTrue(ordinary.none { it in OwnerPolicy.HIDDEN_APPS })
        assertTrue("com.twitter.android" in OwnerPolicy.HIDDEN_APPS && "org.torproject.torbrowser" in OwnerPolicy.HIDDEN_APPS)
    }

    // --- freno contra bucles ---

    @Test fun brakeStopsWhenTheSystemUndoesEveryWrite() {
        val b = LoopBrake()
        var t = 0L
        var writes = 0
        while (t < LoopBrake.PAUSE_MS) { // el sistema lo deshace cada 50 ms
            if (b.mayWrite(t)) writes++
            t += 50
        }
        assertEquals(LoopBrake.MAX_STRIKES, writes)
        assertTrue("pasada la pausa se vuelve a intentar", b.mayWrite(t + 200))
    }

    @Test fun brakeNeverStopsAPersonTogglingItByHand() {
        val b = LoopBrake()
        for (i in 0 until 100) assertTrue(b.mayWrite(i * 600L))
    }

    @Test fun aSingleUndoIsRepairedAtOnce() {
        val b = LoopBrake()
        assertTrue(b.mayWrite(10_000))
        assertTrue(b.mayWrite(10_100))
    }

    // --- aviso con límite ---

    @Test fun throttleSpacesCalls() {
        val t = Throttle(1_000)
        assertTrue(t.tryPass(0))
        assertFalse(t.tryPass(999))
        assertTrue(t.tryPass(1_000))
        assertFalse(t.tryPass(1_500))
    }
}
