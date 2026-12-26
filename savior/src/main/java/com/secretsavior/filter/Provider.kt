package com.secretsavior.filter

/**
 * Los resolutores con filtro familiar que la app acepta, por orden de preferencia. Los tres
 * bloquean pornografía y fuerzan la búsqueda segura en Google, Bing y DuckDuckGo.
 *
 * [host] es lo que se escribe en «DNS privado» de Android. Las direcciones hacen falta aparte:
 * cuando el DNS del teléfono no va, el nombre no se puede resolver y hay que probarlas a pelo.
 * Sin Android: se prueba con JUnit.
 */
enum class Provider(
    val host: String,
    val label: String,
    val v4: List<String>,
    val v6: List<String>,
) {
    /** El primero: servidores en Ciudad de México, Guadalajara, Querétaro y Monterrey, y dos direcciones por familia. */
    CLOUDFLARE(
        "family.cloudflare-dns.com", "Cloudflare Familia",
        listOf("1.1.1.3", "1.0.0.3"), listOf("2606:4700:4700::1113", "2606:4700:4700::1003"),
    ),
    CLEANBROWSING(
        "adult-filter-dns.cleanbrowsing.org", "CleanBrowsing",
        listOf("185.228.168.10", "185.228.169.11"), listOf("2a0d:2a00:1::1", "2a0d:2a00:2::1"),
    ),
    ADGUARD(
        "family.adguard-dns.com", "AdGuard Familia",
        listOf("94.140.14.15", "94.140.15.16"), listOf("2a10:50c0::bad1:ff", "2a10:50c0::bad2:ff"),
    );

    companion object {
        val DEFAULT = CLOUDFLARE

        /** El proveedor cuyo nombre es [host], o null si no es de los nuestros. */
        fun byHost(host: String?): Provider? {
            val h = host?.trim()?.trimEnd('.')?.lowercase() ?: return null
            return entries.firstOrNull { it.host == h }
        }
    }
}
