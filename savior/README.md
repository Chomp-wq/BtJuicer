# Secret Savior

Bloqueo de pornografía para Android, para quien quiere dejarla. **La decisión se toma una vez, con
calma, y después no hay botón para apagarlo.**

Módulo `:savior` de este repositorio (`com.secretsavior`). Sin servidores propios, sin cuentas, sin
anuncios, sin telemetría.

## Dos niveles

| | Básico | Blindaje |
|---|---|---|
| Quién impide quitarla | La app: un servicio de accesibilidad (el guardián) cierra las pantallas peligrosas | **Android**: la app es la «propietaria del dispositivo» |
| Forzar detención, desinstalar, borrar datos | El guardián intenta que no se llegue. Es una carrera, y con tiempo se gana | Android lo rechaza (forzar detención, desde Android 11) |
| Modo seguro, otros usuarios, cambiar el filtro | Abiertos o a medias | Prohibidos por Android |
| Ajustes y la app de Seguridad | Vigilados: algunas pantallas se cierran | Libres |
| Cómo se activa | Permisos a mano | Una vinculación, desde el propio teléfono |
| Salida | Alguien con conocimientos puede quitarla | Restablecer de fábrica |

El Blindaje es lo recomendado. De Básico se puede subir a Blindaje; nunca al revés.

## Cómo filtra

**En Wi‑Fi**, el filtro es el **DNS privado de Android** (Ajustes → DNS privado) puesto en un proveedor
familiar. Lo hace el sistema: la app no toca el tráfico, no hay VPN y no hay ningún proceso trabajando en
cada conexión.

**Con datos móviles**, el filtro es la **VPN local de la app**, que sólo lleva las consultas de nombres:
el resto del tráfico sale como siempre. El DNS privado va por una única conexión cifrada y la cobertura
las corta sin avisar. Medido en un Android 13 emulado con 80 ms de retraso:

| Con datos móviles | DNS privado de Android | VPN de la app |
|---|---|---|
| La conexión con el servidor muere en silencio | 55 s sin abrir nada | 1,4 s (6 s hasta la 5.1) |
| La red no deja pasar el puerto 853 | 17 s hasta que la 5.0 cambiaba | nada |

La VPN repite cada segundo lo que nadie contesta y, si no contesta nadie a nada, sigue por un puerto nuevo
sin dejar de oír el viejo (`DnsForwarder.freshPath`).

- **Sin esperar a la red por lo que acaba de caducar.** Las direcciones duran uno o dos minutos, y Android
  guarda las suyas ese mismo tiempo. La VPN contesta al momento con la recién caducada (entre uno y cinco
  minutos) y pide la nueva por detrás. Vale también para «este sitio no tiene IPv6»: Android espera a las
  dos respuestas. Un «no existe» no se reutiliza.
- **Redes que contestan ellas.** Algunas se quedan con las consultas (puerto 53) y las contestan sin filtrar,
  vayan a quien vayan. Ahí sólo bloqueaba la lista propia. Al entrar en cada red, la app pregunta por un
  nombre que Cloudflare Familia bloquea siempre; si llega con una dirección, en esa red lo pide todo cifrado
  (`DnsForwarder.checkPath`). Si además la red no deja cifrar por el puerto 853, sigue con la lista propia y
  **Detalles** lo dice. Por el 443 (DNS sobre HTTPS) no se intenta todavía.
- **El filtro elegido vale también para la VPN**, y cambiarlo no corta las conexiones.

**Más → Internet va lento** mide cuánto tarda en abrirse un sitio con cada filtro y sin ninguno, y dice si lo
lento es el filtro o la red (`filter/SpeedTest.kt`). Sólo al tocar el botón: pregunta por siete sitios
conocidos a cada filtro y al DNS de la red.

Además, si al DNS privado le falla la primera conexión, Android no vuelve a intentarlo hasta pasado un
minuto, luego dos, cuatro... y enseña «La red móvil no tiene acceso a Internet». Sin permiso para usar la
VPN (en Básico puede faltar) los datos siguen con el DNS privado.

- Proveedores: **Cloudflare Familia** (por defecto, con servidores en México), CleanBrowsing y AdGuard
  Familia. Se puede cambiar entre ellos una vez al día, por si uno bloquea una página normal.
- **En Wi‑Fi la VPN es sólo la reserva.** Entra si el teléfono no tiene DNS privado (Android 8), si la app
  no puede ponerlo, o si está comprobado que esta red no deja pasar el puerto 853. En cuanto se puede,
  se vuelve al DNS del sistema. Nunca corren los dos a la vez: juntos dejan el teléfono sin DNS.
- **Cada cambio corta las conexiones abiertas.** Al salir de la Wi‑Fi da igual, porque se cortan solas. Al
  llegar a ella no: seguirían vivas, y un vídeo se para (medido: 1,4 s sin recibir nada, más lo que tarde
  la app en recargar). Por eso la VPN se queda, que filtra lo mismo, hasta que se apaga la pantalla sin
  que suene nada o se abre Secret Savior. Si se va y se viene de la Wi‑Fi, se espera además a llevar diez
  minutos en ella.
- **Detalles → Últimos cambios del filtro** dice a qué hora hubo cada cambio: si un vídeo se traba y a esa
  hora no hay ninguno, el corte no lo hizo la app.
- La decisión está en `filter/FilterLogic.kt`, sin Android, y se prueba contra redes simuladas durante
  días de reloj virtual (`FilterMachineTest`).
- **Una Wi‑Fi que bloquea el filtro con los datos encendidos** no se nota: Android se queda en los datos
  sin decir nada. La app la prueba aparte y, si ahí sirve la reserva, la usa.

Lo que bloquean Cloudflare y los demás son nombres de sitios. **X no es uno de ellos.** Por eso X se
cierra de otra forma: su app no se abre (en Blindaje, ni aparece) y su web se cierra en los navegadores,
igual que las webs que la copian (nitter, xcancel...). Dentro de otras apps (Instagram, Telegram, la app de
Google) la cierra la VPN con datos móviles y, en Wi‑Fi, el Blindaje: WebView obedece una lista de sitios
prohibidos por app (`OwnerPolicy.KEY_WEBVIEW_BLOCKLIST`). En Básico con Wi‑Fi ahí puede abrirse.

**Buscadores.** Los tres proveedores fuerzan la búsqueda segura en Google, Bing, DuckDuckGo y Yandex. Cloudflare
no lo hace con Brave ni Ecosia: la VPN sí, y en los navegadores se cierran sus páginas de imágenes y vídeos.
Startpage, Qwant y las imágenes de Yahoo no dejan forzarla a nadie, así que se bloquean.

## El guardián

Un `AccessibilityService`. Sólo pide avisos de las apps que le importan: navegadores, Google, YouTube,
Telegram, Reddit y X. **Las demás no le mandan nada**, así que no se frenan ni sabe lo que se hace en
ellas. En Básico, además, Ajustes, el instalador y la app de seguridad del fabricante.

- Cierra el navegador si la dirección es de un sitio bloqueado o si lo escrito busca pornografía. Buscar
  ayuda («cómo dejar el porno») no cierra nada.
- Cierra el «DNS seguro» propio de los navegadores, que se saltaría el filtro.
- Con un proxy en la Wi‑Fi los navegadores se cierran hasta que se quite: con él, los nombres se
  resuelven fuera del teléfono. La app lo avisa y deja llegar a quitarlo.
- Los navegadores que cargan las páginas desde sus servidores (Tor, Opera Mini, UC, Puffin) se cierran al
  abrirse; en Blindaje se ocultan.
- En WhatsApp, SMS, correo y demás no mira nada.

## Blindaje

Con `dpm set-device-owner`, Android impide desinstalar la app, forzar su detención, borrar sus datos,
arrancar en modo seguro, crear otros usuarios, restablecer la red y cambiar el DNS privado o la VPN. Chrome
recibe además la lista de sitios bloqueados, la búsqueda segura y la orden de no usar otro DNS ni un proxy.
Las apps que abren páginas por dentro reciben la misma lista; una que no use el WebView de Android no la lee.

Android sólo acepta una propietaria en un teléfono «sin configurar» y sin cuentas. `provision/ShellMain.kt`
corre con la identidad `shell` de ADB, marca el teléfono como sin configurar durante un instante, la nombra
y lo deja como estaba. **Desde Android 12 no hay que quitar las cuentas.** Si algo se corta a medias, la
marca se repone sola (un proceso aparte, la propia app y el siguiente arranque).

- **Desde el teléfono** (Android 11 o más): la app se vincula consigo misma por la depuración inalámbrica.
  Los 6 números se escriben en una notificación.
- **Desde una computadora**: la app enseña la orden para copiar.
- **Xiaomi** pide además «Depuración USB (ajustes de seguridad)», que exige cuenta Xiaomi y SIM.

Lo que **no** se prohíbe, a propósito: restablecer de fábrica (es la salida honesta), instalar apps, la
depuración por USB y las cuentas.

## Límites

Ningún bloqueo en el propio teléfono es imposible de quitar:

- **Restablecer de fábrica** lo quita siempre. Borra todo el teléfono.
- **En Básico**: el modo seguro, ADB y la insistencia pueden con él.
- **Quien controle este repositorio** puede compilar una versión que se quite sola: la clave de firma
  (`debug.keystore`) es pública. Cambiarla obligaría a reinstalar.
- **No se ven las imágenes ni los vídeos** dentro de otras apps. Se bloquean sitios y búsquedas.
- **Una app con su propio DNS cifrado o su propia VPN** se salta el filtro de nombres. En Blindaje las VPN
  están cerradas.
- **Sin comprobar en un Xiaomi real**: que su botón «Forzar detención» respete la prohibición de Android.
  En Android sin modificar (13) sí lo hace.
- **Redes con nombres propios** (`router.lan`, intranets): con el DNS privado, Android no los resuelve.
  Las direcciones IP funcionan.

## Privacidad

- El proveedor del filtro recibe los nombres de los sitios que se abren, como los recibiría el DNS del
  operador. No recibe lo que se hace en ellos.
- El guardián no guarda ni envía lo que ve o se escribe. Ignora las contraseñas.
- «Buscar versión nueva» descarga el APK de GitHub, que ve la dirección IP. Sólo al tocarlo: la app no busca sola.
- La app guarda en el teléfono: la fecha, tu razón, tu contacto, los sitios añadidos y los ajustes.

## Instalar y actualizar

CI publica `Secret-Savior.apk` en la release `latest`. Se instala encima de la anterior, también con el
Blindaje puesto. Con Blindaje también se hace desde la app, en Más → Actualizar la app (`update/Updater.kt`):
descarga, comprueba que es esta app y más nueva, y la instala sin abrir el instalador; que la firma sea la
misma lo exige Android. En Básico ese botón abre la descarga en el navegador.

Viniendo de la 4.0.1 el bloqueo se conserva, y la app ofrece pasar al filtro nuevo.

## Desarrollo

```
./gradlew :savior:testDebugUnitTest
./gradlew :savior:assembleRelease     # la que publica CI
```

| Paquete | Qué hay |
|---|---|
| `filter` | Qué filtro toca y cómo se comprueba cada red |
| `vpn` | La reserva: túnel local que sólo lleva DNS |
| `update` | Actualizarse con un botón |
| `guard` | Guardián, propietaria, autorreparación y vigilante |
| `provision` | Vinculación por ADB desde el propio teléfono y lo que corre como `shell` |
| `ui` | Portada, asistente y ajustes |

Las reglas (`FilterLogic`, `Policy`, `Watch`, `ContentRules`, `BackendLogic`, `ShellSetup`, `HomeState`,
`Wizard`) no usan Android y se prueban con JUnit.
