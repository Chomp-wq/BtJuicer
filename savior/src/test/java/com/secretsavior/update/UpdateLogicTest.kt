package com.secretsavior.update

import com.secretsavior.update.UpdateLogic.Found
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException

class UpdateLogicTest {

    private val own = "com.secretsavior"

    @Test
    fun onlyANewerBuildOfThisAppIsInstalled() {
        assertEquals(Found.NEWER, UpdateLogic.judge(own, 29, own, 28))
        assertEquals(Found.LATEST, UpdateLogic.judge(own, 28, own, 28))
        assertEquals(Found.LATEST, UpdateLogic.judge(own, 27, own, 28)) // publicada a medias: la vieja aún está
        assertEquals(Found.WRONG, UpdateLogic.judge("com.btjuicer", 99, own, 28))
        assertEquals(Found.WRONG, UpdateLogic.judge(null, null, own, 28)) // una página de error, no un APK
    }

    @Test
    fun theDownloadIsCopiedWholeAndCounted() {
        val data = ByteArray(200_000) { it.toByte() }
        val out = ByteArrayOutputStream()
        var last = 0L
        assertEquals(200_000L, UpdateLogic.copy(ByteArrayInputStream(data), out, 200_000) { assertTrue(it > last); last = it })
        assertArrayEquals(data, out.toByteArray())
        assertEquals(200_000L, last)
    }

    @Test
    fun aDownloadThatNeverEndsIsCut() {
        val out = ByteArrayOutputStream()
        assertThrows(IOException::class.java) { UpdateLogic.copy(ByteArrayInputStream(ByteArray(300_000)), out, 200_000) {} }
        assertTrue(out.size() <= 200_000)
    }

    @Test
    fun withoutASizeThereIsNoPercentage() {
        assertNull(UpdateLogic.percent(10, -1))
        assertEquals(50, UpdateLogic.percent(1, 2))
        assertEquals(100, UpdateLogic.percent(3, 2))
    }
}
