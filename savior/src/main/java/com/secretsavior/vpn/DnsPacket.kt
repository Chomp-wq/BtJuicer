package com.secretsavior.vpn

/** Lo mínimo de DNS (RFC 1035) para leer la pregunta y fabricar respuestas. */
object DnsPacket {

    const val TYPE_A = 1
    const val TYPE_AAAA = 28

    private const val RCODE_SERVFAIL = 2

    class Question(val name: String, val type: Int, val end: Int)

    /** Lee la primera pregunta de una consulta, o null si el paquete no es una consulta válida. */
    fun parseQuestion(msg: ByteArray, len: Int = msg.size): Question? {
        if (len < 17) return null
        val flags = u16(msg, 2)
        if (flags and 0x8000 != 0) return null // una respuesta, no una consulta
        if (u16(msg, 4) < 1) return null
        var pos = 12
        val name = StringBuilder()
        while (true) {
            if (pos >= len) return null
            val l = msg[pos].toInt() and 0xFF
            if (l == 0) {
                pos++
                break
            }
            if (l and 0xC0 != 0) return null // las preguntas no llevan compresión
            if (pos + 1 + l > len) return null
            if (name.isNotEmpty()) name.append('.')
            for (i in 0 until l) name.append((msg[pos + 1 + i].toInt() and 0xFF).toChar())
            pos += 1 + l
        }
        if (pos + 4 > len) return null
        return Question(name.toString(), u16(msg, pos), pos + 4)
    }

    /**
     * Respuesta de bloqueo: 0.0.0.0 para A, :: para AAAA y "no hay registros"
     * para el resto. Un NXDOMAIN empujaría a algunos navegadores a probar otro
     * resolutor; una dirección que no lleva a ninguna parte, no.
     */
    fun blocked(query: ByteArray, q: Question): ByteArray {
        val answer = q.type == TYPE_A || q.type == TYPE_AAAA
        val rdata = if (q.type == TYPE_A) 4 else 16
        val out = ByteArray(q.end + if (answer) 12 + rdata else 0)
        System.arraycopy(query, 0, out, 0, q.end)
        out[2] = 0x81.toByte() // QR, RD
        out[3] = 0x80.toByte() // RA, RCODE 0
        out[6] = 0
        out[7] = if (answer) 1 else 0
        out[8] = 0; out[9] = 0; out[10] = 0; out[11] = 0
        if (answer) {
            var p = q.end
            out[p++] = 0xC0.toByte(); out[p++] = 0x0C // puntero al nombre de la pregunta
            out[p++] = 0; out[p++] = q.type.toByte()
            out[p++] = 0; out[p++] = 1                // clase IN
            out[p++] = 0; out[p++] = 0; out[p++] = 0x01; out[p++] = 0x2C // TTL 300 s: menos consultas repetidas
            out[p++] = 0; out[p] = rdata.toByte()     // RDATA a ceros
        }
        return out
    }

    /** Para cuando ningún resolutor contesta: un error claro es mejor que un silencio de 30 s. */
    fun servfail(query: ByteArray, q: Question): ByteArray {
        val out = query.copyOf(q.end)
        out[2] = 0x81.toByte()
        out[3] = (0x80 or RCODE_SERVFAIL).toByte()
        for (i in 6..11) out[i] = 0
        return out
    }

    /**
     * La pregunta de un mensaje (consulta o respuesta) como "nombre/tipo/clase", con el nombre en
     * minúsculas. Sirve para comprobar que una respuesta es de la consulta que se hizo: el
     * identificador, de sólo 16 bits, no basta (RFC 5452).
     */
    fun questionKey(msg: ByteArray, len: Int = msg.size): String? {
        if (len < 17 || u16(msg, 4) < 1) return null
        var pos = 12
        val name = StringBuilder()
        while (true) {
            if (pos >= len) return null
            val l = msg[pos].toInt() and 0xFF
            if (l == 0) {
                pos++
                break
            }
            if (l and 0xC0 != 0) return null
            if (pos + 1 + l > len) return null
            if (name.isNotEmpty()) name.append('.')
            for (i in 0 until l) name.append((msg[pos + 1 + i].toInt() and 0xFF).toChar().lowercaseChar())
            pos += 1 + l
        }
        if (pos + 4 > len) return null
        return "$name/${u16(msg, pos)}/${u16(msg, pos + 2)}"
    }

    /** "No existe": lo que esperan los dominios canario (ver [DnsFilter.isCanary]). */
    fun nxdomain(query: ByteArray, q: Question): ByteArray {
        val out = query.copyOf(q.end)
        out[2] = 0x81.toByte()
        out[3] = 0x83.toByte() // RA, RCODE 3
        out[4] = 0; out[5] = 1
        for (i in 6..11) out[i] = 0
        return out
    }

    /** Una consulta nueva y mínima por [name]; el identificador lo pone quien la envía. */
    fun query(name: String, type: Int): ByteArray {
        val labels = name.trimEnd('.').split('.')
        val out = ByteArray(12 + labels.sumOf { it.length + 1 } + 1 + 4)
        out[2] = 0x01 // RD
        out[5] = 1
        var p = 12
        for (l in labels) {
            out[p++] = l.length.toByte()
            for (ch in l) out[p++] = ch.code.toByte()
        }
        p++ // la raíz
        out[p++] = (type shr 8).toByte(); out[p++] = type.toByte()
        out[p++] = 0; out[p] = 1
        return out
    }

    /**
     * Contesta a [query] con las direcciones que trae [response], que es la respuesta a OTRO
     * nombre (el de búsqueda segura). Sólo se copian los registros del tipo pedido (A o AAAA);
     * los CNAME intermedios se dejan fuera. Devuelve null si [response] es un error o no se
     * puede leer: el llamador contesta entonces con fallo, no con el buscador sin filtrar.
     */
    fun retarget(query: ByteArray, q: Question, response: ByteArray): ByteArray? {
        val len = response.size
        if (len < 12 || (response[3].toInt() and 0x0F) != 0) return null
        val rdlen = if (q.type == TYPE_A) 4 else 16
        var pos = 12
        repeat(u16(response, 4)) {
            pos = skipName(response, pos)
            if (pos < 0 || pos + 4 > len) return null
            pos += 4
        }
        val records = ArrayList<Int>() // posición del TTL de cada registro que vale
        repeat(u16(response, 6)) {
            pos = skipName(response, pos)
            if (pos < 0 || pos + 10 > len) return null
            val l = u16(response, pos + 8)
            if (pos + 10 + l > len) return null
            if (u16(response, pos) == q.type && u16(response, pos + 2) == 1 && l == rdlen) records += pos + 4
            pos += 10 + l
        }
        val out = ByteArray(q.end + records.size * (12 + rdlen))
        System.arraycopy(query, 0, out, 0, q.end)
        out[2] = 0x81.toByte()
        out[3] = 0x80.toByte()
        out[4] = 0; out[5] = 1
        out[6] = (records.size shr 8).toByte(); out[7] = records.size.toByte()
        for (i in 8..11) out[i] = 0
        var p = q.end
        for (ttlAt in records) {
            out[p++] = 0xC0.toByte(); out[p++] = 0x0C
            out[p++] = 0; out[p++] = q.type.toByte()
            out[p++] = 0; out[p++] = 1
            System.arraycopy(response, ttlAt, out, p, 4) // TTL
            p += 4
            out[p++] = 0; out[p++] = rdlen.toByte()
            System.arraycopy(response, ttlAt + 6, out, p, rdlen)
            p += rdlen
        }
        return out
    }

    /** ¿[response] da una dirección de verdad para [query]? Un bloqueo contesta 0.0.0.0, «no existe» o vacío. */
    fun givesAddress(query: ByteArray, response: ByteArray): Boolean {
        val q = parseQuestion(query) ?: return false
        val answer = retarget(query, q, response) ?: return false
        return answer.size > q.end && answer.takeLast(4).any { it != 0.toByte() }
    }

    /**
     * La posición siguiente a un nombre (con o sin compresión), o -1 si está mal formado.
     * Interna porque también la usa [DnsCache] para recorrer los registros de una respuesta.
     */
    internal fun skipName(msg: ByteArray, start: Int): Int {
        var pos = start
        while (true) {
            if (pos < 0 || pos >= msg.size) return -1
            val l = msg[pos].toInt() and 0xFF
            when {
                l == 0 -> return pos + 1
                l and 0xC0 == 0xC0 -> return if (pos + 2 <= msg.size) pos + 2 else -1
                l and 0xC0 != 0 -> return -1
                else -> pos += 1 + l
            }
        }
    }

    /** Es una respuesta (QR) y no una consulta que rebota. */
    fun isResponse(msg: ByteArray, len: Int = msg.size): Boolean = len >= 12 && (msg[2].toInt() and 0x80) != 0

    /** El servidor cortó la respuesta (TC): el resto sólo cabe por TCP. */
    fun isTruncated(msg: ByteArray): Boolean = msg.size >= 12 && (msg[2].toInt() and 0x02) != 0

    /** Cuánto acepta el cliente por UDP: el tamaño que anuncia en EDNS0, o 512 si no usa EDNS0. */
    fun ednsSize(query: ByteArray): Int {
        val q = parseQuestion(query) ?: return 512
        if (u16(query, 6) != 0 || u16(query, 8) != 0) return 512 // una consulta no lleva respuestas
        var pos = q.end
        repeat(u16(query, 10)) {
            if (pos >= query.size) return 512
            val l = query[pos].toInt() and 0xFF
            pos += when {
                l == 0 -> 1
                l and 0xC0 == 0xC0 -> 2
                else -> return 512
            }
            if (pos + 10 > query.size) return 512
            if (u16(query, pos) == 41) return maxOf(512, u16(query, pos + 2)) // OPT: la clase es el tamaño
            pos += 10 + u16(query, pos + 8)
        }
        return 512
    }

    private fun u16(b: ByteArray, o: Int) = ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)
}
