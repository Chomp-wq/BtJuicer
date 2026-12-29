# Win Juicer

Pone a punto Windows 10 y 11 para jugar y para que cargue rápido: te dice qué
frena a tu PC, cambia sólo lo que tú aceptas y **sus ajustes se pueden deshacer**. Lo
poco que no tiene vuelta atrás, como la limpieza de archivos temporales, te lo dice antes.

Es gratis. No hace falta instalarlo ni saber de informática.

## Empieza en 3 pasos

1. **Abre PowerShell.** Pulsa la tecla de Windows, escribe `powershell` y pulsa
   Intro. Sale una ventana de texto; no hace falta abrirla como administrador.
2. **Pega esta orden y pulsa Intro** (en esa ventana se pega con el botón derecho
   del ratón o con Ctrl+V). Cuando Windows pregunte si quieres permitir los
   cambios, pulsa **Sí**.

   ```powershell
   irm https://github.com/Chomp-wq/BtJuicer/releases/download/winjuicer/winjuicer.ps1 | iex
   ```

3. **Pulsa «Optimizar ahora»**, en la pestaña Empezar. Te enseña la lista de lo que
   conviene a tu equipo y no cambia nada hasta que aceptas. Al terminar, reinicia
   si te lo pide.

Para volver a abrirlo otro día, pega la misma orden: siempre trae la última
versión. Si prefieres un archivo, o no tener que pegar nada, mira
[Abrirlo desde un zip](#abrirlo-desde-un-zip).

**¿Algo no te convence?** Abre Win Juicer y ve a **Deshacer**: puedes devolver un
cambio o todos, y cada ajuste vuelve a como estaba antes de que Win Juicer lo tocara
por primera vez. Las apps que quites vuelven vacías.

**¿Sólo quieres mirar?** En la pestaña **Equipo** está el diagnóstico: dice qué
conviene arreglar y no cambia nada.

## Índice

Para empezar:
- [Problemas frecuentes](#problemas-frecuentes)
- [Deshacer los cambios](#deshacer-los-cambios)
- [Cómo quitar Win Juicer](#cómo-quitar-win-juicer)
- [Volver a una versión anterior](#volver-a-una-versión-anterior)

Para saber más:
- [Qué es y qué no es](#qué-es-y-qué-no-es)
- [Lo primero: lo que ningún programa puede arreglar](#lo-primero-lo-que-ningún-programa-puede-arreglar)
- [Cómo se usa](#cómo-se-usa): [con el zip](#abrirlo-desde-un-zip), [las pestañas](#las-pestañas),
  [el modo avanzado](#el-modo-avanzado), [el menú de texto](#el-menú-de-texto),
  [qué se conecta a internet](#qué-se-conecta-a-internet) y
  [la línea de órdenes](#desde-la-línea-de-órdenes)
- [Recomendado para este equipo](#recomendado-para-este-equipo)
- [Revisión de hardware, overclock y BIOS](#revisión-de-hardware-overclock-y-bios)
- [Los tres perfiles](#los-tres-perfiles)

[Qué hace](#qué-hace), con detalle:
- Ajustes: [reparación](#reparación--deshacer-lo-que-otros-optimizadores-rompieron),
  [energía](#energía), [juegos](#juegos), [audio](#audio), [interfaz](#interfaz),
  [privacidad](#privacidad),
  [segundo plano, disco y red](#segundo-plano-disco-y-red),
  [actualizaciones](#actualizaciones),
  [seguridad](#seguridad-ganancias-reales-costes-reales) y
  [preferencias y componentes](#preferencias-y-componentes-a-la-carta)
- Juegos: [tus juegos](#tus-juegos),
  [medir FPS](#medir-fps-y-frametimes), [frame pacer](#frame-pacer),
  [el monitor](#el-monitor), [listo para jugar](#listo-para-jugar) y
  [ajuste fino](#ajuste-fino-undervolt-y-overclock)
- Programas: [debloat](#debloat), [instalar](#instalar-programas) y
  [programas de inicio](#programas-de-inicio)
- [Mi red](#mi-red): medir y mejorar la conexión, y [DNS](#dns)
- [Protección contra contenido adulto](#protección-contra-contenido-adulto-opcional-y-para-siempre),
  y [ayuda para un mal momento](#necesito-ayuda-ahora)
- [Qué ha cambiado](#qué-ha-cambiado-lo-que-windows-deshace),
  [antes y después](#antes-y-después), [portátiles](#portátiles),
  [exportar e importar](#exportar-e-importar) y [mantenimiento](#mantenimiento)
- [Lo que no hace, y por qué](#lo-que-no-hace-y-por-qué)
- [Cómo deshace](#cómo-deshace)
- [Un detalle si tu cuenta no es de administrador](#un-detalle-si-tu-cuenta-no-es-de-administrador)

Para quien programa: [estructura](#estructura), [estado](#estado) y [pruebas](#pruebas).

## Problemas frecuentes

**No se abre la ventana.** Espera un minuto, o hasta tres en un PC lento si dice «Sigue
abriéndose…»: si no puede salir, Win Juicer lo intenta de otra manera y, si tampoco, sigue en
un menú de texto con el que puedes hacer casi todo. También puedes pedir ese menú desde el
principio: extrae el zip, haz clic derecho dentro de la carpeta (en Windows 10, con la tecla
Mayús pulsada), elige «Abrir en Terminal» o «Abrir la ventana de PowerShell aquí» y escribe
`.\WinJuicer.cmd -Consola`.

**He pulsado «No» cuando pedía permiso.** No ha pasado nada: sin permiso de
administrador, Win Juicer no se abre. Vuelve a pegar la orden y pulsa **Sí**.

**«Falta el resto de Win Juicer».** Has abierto `WinJuicer.cmd` desde dentro del zip.
Haz clic derecho en `WinJuicer.zip`, elige **Extraer todo** y ábrelo desde la carpeta
nueva.

**Windows o el antivirus avisan al abrir el archivo descargado.** Puede salir
«Windows protegió su PC»: es el aviso para los archivos de internet que Windows no
conoce. Si lo has bajado de la página de este proyecto, pulsa «Más información» y
«Ejecutar de todas formas»; si no estás seguro de dónde salió, bórralo y usa la orden
de una línea, que comprueba que la descarga es exactamente la publicada. No
apagues el antivirus para usar Win Juicer.

**«No se pudo descargar» o «La descarga no coincide con la publicada».** Comprueba
tu conexión y repite la orden en unos minutos. Si no coincide, no se ejecuta nada.

**«Este PC limita los scripts de PowerShell».** Pasa en ordenadores de empresa o de
clase. Es una norma de quien lo administra: Win Juicer no puede funcionar ahí.

**Instalar dice que falta winget.** Es la herramienta de Windows que descarga los
programas. Abre Microsoft Store, busca **Instalador de aplicación** e instálalo o
actualízalo.

**Un juego falla o va peor desde que lo optimicé.** En la pestaña **Juegos**, pulsa el
juego y activa el **modo prudente** (sólo el límite de FPS, nada más) o pulsa
**Quitar lo de Win Juicer**. Si el juego está abierto, el ritmo de FPS se cambia al
cerrarlo: deja abierto Win Juicer.

**Algo de Windows ha dejado de funcionar como antes.** Ve a **Deshacer** y devuelve ese
cambio, o todos. Algunos necesitan que reinicies, y te lo dice.

**«El diario de cambios está dañado».** Es el archivo donde Win Juicer apunta cómo
estaba todo. No lo borres: al abrirse ofrece recuperar la copia anterior. También
puedes hacerlo desde el menú de texto (opción 11) o con `-RestaurarDiario`.

**Me he quedado sin internet después de restablecer la red.** Si tu PC tenía una IP o
un DNS puestos a mano, se han borrado. Win Juicer guardó antes una copia: mira
[Mantenimiento](#mantenimiento).

**En un hotel o en el trabajo no se abre ninguna web** (con la protección contra contenido
adulto puesta). Esa red no deja salir al DNS del filtro. No es una avería: en otra red
vuelve a funcionar solo. Usa los datos del móvil, o pregunta en recepción si pueden permitir
185.228.168.168 y 185.228.169.168 (nivel estricto) o 185.228.168.10 y 185.228.169.11
(equilibrado).

**Las webs para adultos se abren con la protección puesta.** Pulsa **Comprobar que
funciona**: te dice qué falla. Si parece que en tu red contesta otro en lugar del filtro, puede
que sea tu router o tu operador. Mira si el router tiene una opción de DNS, «DNS seguro» o
control parental que ponga el suyo, o pregunta a tu operador cómo quitarlo.

**Quiero pedir ayuda.** En **Equipo**, **Guardar informe** deja un archivo de texto en
el escritorio con el diagnóstico y lo que ha cambiado Win Juicer, y le quita tu nombre de
usuario y el de tu PC. Revísalo antes de publicarlo.

## Deshacer los cambios

En **Deshacer** está todo lo que ha cambiado Win Juicer. Marca lo que quieras devolver,
o pulsa **Deshacer todo**: antes te enseña qué va a volver y qué no.

- Si deshaces con un juego abierto, su ritmo de FPS se quita al cerrarlo, si Win Juicer
  sigue abierto, o la próxima vez que lo abras; lo demás se deshace al momento.
- Las apps de Windows que quitaste se vuelven a instalar desde Microsoft Store, con
  internet: vacías, y sólo en tu cuenta. Las que Microsoft ya no ofrece puede que no se
  puedan recuperar: Win Juicer lo dice antes de quitarlas y no las incluye en
  «Seleccionar las seguras».
- **No se puede deshacer** lo que borra o repara cosas en el momento: la limpieza y el
  resto de [Mantenimiento](#mantenimiento). Los programas que instalaste desde Win
  Juicer se desinstalan aparte.
- La [protección contra contenido adulto](#protección-contra-contenido-adulto-opcional-y-para-siempre)
  no se quita: es para siempre a propósito, y se avisa antes de activarla.

Antes de aplicar ajustes o quitar apps, Win Juicer intenta crear además un punto de
restauración de Windows, y te dice si se ha podido. Los detalles, en
[Cómo deshace](#cómo-deshace).

## Cómo quitar Win Juicer

Win Juicer no se instala como un programa normal, así que no sale en la lista de
aplicaciones de Windows. Para quitarlo del todo, en la pestaña **Deshacer** pulsa
**Quitar Win Juicer de este PC**. También está en el menú de texto (opción 19) y en
la línea de órdenes (`-Desinstalar`).

Primero te enseña qué se va y qué se queda, y pregunta. Si aceptas:

1. **Deshace todos tus cambios.** Si alguno no se puede deshacer, o hay un juego
   abierto que tiene que esperar, se para ahí, no borra nada y te dice por qué. Si lo que
   falla es una app que Microsoft ya no ofrece, te propone quitarla de la lista y seguir.
2. **Quita lo suyo**: sus tareas de inicio de sesión, su copia en
   `Archivos de programa`, lo que descargó la orden de una línea y sus datos
   (ajustes de tus juegos, medidas, también las de tu red, portadas, el diario y el registro).
   Las carpetas se borran al cerrarse. Con **Conservar el diario y el registro** marcado, esos dos se quedan.

Se queda:
- Lo que instalaste con winget, lo que ya se limpió y los puntos de restauración.
- La carpeta donde descomprimiste el zip, si lo usaste así: ésa bórrala tú.
- **La protección contra contenido adulto, si la activaste.** Es para siempre: sigue
  funcionando igual, con la tarea, la copia de Win Juicer, sus datos (nivel, día y sitios
  bloqueados) y el registro que necesita.

## Volver a una versión anterior

Si una versión nueva te da problemas, puedes abrir otra: se guardan las 10 últimas,
empezando por la del 28 de diciembre de 2026 (las de antes no se guardaban). En la
[página de descargas](https://github.com/Chomp-wq/BtJuicer/releases/tag/winjuicer)
busca la que quieras (el número empieza por el año, el mes y el día) y pega la
orden con ese número en lugar de `<versión>`:

```powershell
irm https://github.com/Chomp-wq/BtJuicer/releases/download/winjuicer/winjuicer-<versión>.ps1 | iex
```

Tus cambios no se pierden: todas usan el mismo diario. Si tienes activada la
optimización automática de juegos o la protección contra contenido adulto, la copia
que las mantiene no baja de versión, aunque abras una más antigua.

Qué trae de nuevo cada versión está en [NOVEDADES.md](NOVEDADES.md) y dentro del
programa: en una tarjeta la primera vez que abres una versión (si ya usabas Win Juicer) y
en el menú de texto (opción 18).

---

## Qué es y qué no es

Funciona en **Windows 10 (22H2, compilación 19045) y en Windows 11**. Algunos
ajustes sólo existen en Windows 11 (el menú contextual clásico, la barra de
tareas a la izquierda, Recall, la galería del Explorador…): en Windows 10
salen como **no aplica**, con el motivo, y no se escribe nada. Otros se explican
distinto según la versión («Noticias e intereses» en Windows 10, Widgets en
Windows 11).

La mayoría de «optimizadores» son una lista de claves de registro copiadas de
foros: la mitad no hace nada y la otra mitad rompe algo. Win Juicer hace lo
contrario. Cada ajuste dice **qué hace, qué ganas y qué te cuesta**, en ese
orden y sin adornos; ninguno se aplica sin que lo veas; y **todos se pueden
deshacer**, uno a uno o de golpe, porque antes de tocar nada guarda cómo
estaba.

La ventana se inspira en la [WinUtil de Chris Titus](https://github.com/ChrisTitusTech/winutil):
pestañas, casillas, botones de selección, interruptores de
preferencias, plan de máximo rendimiento, DNS, debloat e instalación con
winget. La diferencia está en lo que hay detrás: **lo recomendado lo decide el
hardware de tu equipo**, no un perfil genérico de «sobremesa» o «portátil», y
cada cambio va a un diario que lo puede deshacer.

## Lo primero: lo que ningún programa puede arreglar

Las mayores pérdidas de rendimiento de un PC para juegos casi nunca están en el
registro de Windows. Están aquí:

- **La RAM sin su perfil XMP/EXPO.** Un kit DDR4-3600 funcionando a 2133, o un
  DDR5-6000 a 4800. Se activa en la BIOS.
- **Un solo módulo de RAM, o dos en el mismo canal.** La mitad de ancho de banda.
- **Un monitor de 144 Hz funcionando a 60.** Pasa muchísimo, y se arregla en
  Configuración en diez segundos. O por debajo de su resolución nativa.
- **Auriculares Bluetooth para jugar**: el audio llega entre 100 y 300 ms tarde.
  Cable, USB o receptor de 2,4 GHz (ver **Audio**).
- **El monitor enchufado a la placa base** en vez de a la tarjeta gráfica.
- **Windows o la biblioteca de juegos en un disco duro mecánico.** Ningún ajuste
  compensa eso.
- **Un portátil jugando con batería**, o sin la gráfica dedicada.
- **Resizable BAR apagado** en la BIOS.
- **Una BIOS con un fallo conocido**, o un overclock que ya está dando errores.

Por eso lo primero que hace Win Juicer es un **diagnóstico** que no cambia nada,
busca todo eso (lo de la batería lo dice «[Listo para jugar](#listo-para-jugar)») y te
dice por orden qué merece la pena arreglar.

## Cómo se usa

### Con una orden

La orden de [Empieza en 3 pasos](#empieza-en-3-pasos), como WinUtil. Descarga la
última versión, comprueba que el zip es exactamente el publicado (SHA256) y la abre
como administrador. Se descarga y comprueba en cada arranque, así que no queda nada
guardado que alguien pudiera cambiar para que se ejecute como administrador la
próxima vez.

Lo que se ejecuta como administrador nunca sale de una carpeta que un usuario
normal pueda escribir: el zip baja a `%TEMP%`, pero el proceso ya elevado lo copia a
una carpeta de `Archivos de programa` (`WinJuicer-descarga`), vuelve a calcular su
SHA256 sobre esa copia y sólo entonces lo descomprime y lo ejecuta; si alguien
cambia el zip entre medias, no coincide y no se ejecuta nada. Cada versión lleva su
propio arrancador, que descarga el zip con su mismo número: publicar una versión
nueva no estropea la descarga de quien está usando la anterior. Si cancelas la
ventana de permisos (UAC) lo dice y borra lo descargado, y la descarga tiene tiempo
máximo. Las carpetas de versiones anteriores sólo se borran pasados 7 días.

Las versiones las publica GitHub Actions desde la rama principal, y sólo si han
salido bien el análisis del código, las pruebas en Windows (con Windows PowerShell
5.1 y con PowerShell 7) y la prueba de la protección en Brave, Chrome y Edge de verdad.
Después descarga lo que acaba de publicar y comprueba que es lo que debe ser. Las
versiones se numeran `año.mes.día.número`, y Win Juicer las enseña por su fecha.

### Abrirlo desde un zip

Descarga `WinJuicer.zip` de la
[página de descargas](https://github.com/Chomp-wq/BtJuicer/releases/tag/winjuicer),
extráelo entero (clic derecho, «Extraer todo») y haz doble clic en
**`WinJuicer.cmd`**. Pide permisos de administrador y abre la ventana.

Una copia descargada así sabe qué versión es: al abrirse mira si hay otra más nueva
(lee la versión del arrancador publicado, un archivo pequeño, nada más) y, si la hay,
lo dice arriba con dos botones: **Actualizar ahora** y «Copiar la orden». Actualizar
ahora **pregunta antes**, enseña la orden y, si dices que sí, abre una PowerShell
nueva que ejecuta exactamente esa orden publicada, la que comprueba el SHA256 (ver
arriba), y cierra Win Juicer. La carpeta del zip no cambia: para abrir siempre la última,
usa la orden o descarga el zip nuevo. En el menú de texto es la opción **A**, con la misma
pregunta. La primera vez que abres una versión, una tarjeta en **Empezar** te cuenta sus
novedades; si acabas de conocer Win Juicer no sale, porque para ti todo es nuevo.

### La ventana sencilla

La ventana empieza **sencilla**, para que cualquiera pueda usarla: la pestaña
**Empezar** tiene cuatro botones grandes, en palabras normales:
- **Optimizar Windows**: aplica sólo lo que conviene a tu equipo (nada del
  nivel Extremo). Antes intenta crear un punto de restauración. Una pregunta y listo:
  enseña todos los ajustes y marca los que necesitan reiniciar o volver a entrar.
- **Mis juegos**: la galería de tus juegos (abajo).
- **Revisar mi PC**: el diagnóstico, con cuántas cosas conviene arreglar.
- **Deshacer**: todo lo que ha hecho Win Juicer, de golpe. Antes enseña qué
  se va a revertir (los ocho primeros y «y N más») y lo que no puede deshacer
  y se queda: la protección contra contenido adulto, la limpieza y el resto de
  Mantenimiento, los programas instalados con winget y los puntos de
  restauración. Si siguen activas las tareas que optimizan los juegos nuevos o vigilan
  tu ajuste fino, lo dice y pregunta si las quita también.

Mientras optimiza, la tarjeta enseña cuánto falta. Al acabar, otra dice qué se ha hecho y
qué ha fallado, y si algo no se completa hasta reiniciar o volver a entrar, abajo sale
**Reiniciar…** o **Cerrar sesión…**, que pregunta antes. Tiene que ser Reiniciar, no Apagar:
con el inicio rápido de Windows, apagar no completa esos cambios.

Con eso, más **Equipo**, **Juegos**, **Mi red** y **Deshacer**, no hace falta nada más.

Al lado de las tarjetas (debajo, si la ventana es estrecha) están «[Listo para
jugar](#listo-para-jugar)» y **Protección contra contenido adulto**, opcional y para
siempre (ver más abajo).

### El modo avanzado

**Modo avanzado**, la casilla de arriba a la derecha, es para quien sabe lo que
toca: añade el resto de pestañas y abre **Ajustes**, donde eliges una a una las
optimizaciones. Se recuerda para la próxima vez.
- Cada ajuste dice de un vistazo su nivel (seguro, rendimiento, extremo), si
  pide reiniciar o volver a entrar, si está aplicado y si conviene a tu equipo (★).
- **Buscar** por nombre, por lo que hace o por su identificador; filtrar por
  **nivel** y por **estado** (sin aplicar, aplicados, recomendados para tu
  equipo, sólo los seleccionados). Los filtros cambian lo que ves, no lo que has
  elegido: «Aplicar» aplica todo lo seleccionado, se vea o no. Al abrirse enseña lo
  que queda **sin aplicar**, con lo recomendado primero.
- **todos / ninguno** en cada categoría, y la cuenta de seleccionados en el
  botón de aplicar. Aplicar, simular y deshacer van debajo de la lista,
  siempre a la vista.
- **Detalles**, a la derecha, del ajuste que tengas bajo el ratón; si pulsas uno, se
  quedan en ése. Qué hace, qué ganas, qué cuesta, su estado, si conviene a tu equipo y por qué, y **qué
  cambia exactamente**: cada valor del registro, servicio o tarea, tal como lo
  escribirá. Y su identificador, para `-Aplicar` y `-Deshacer`.
- **Simular** dice qué cambiaría todo lo seleccionado, sin cambiar nada.
- En **Perfiles**, a la derecha: **Guardar selección…** guarda lo que has
  marcado como perfil propio; **Cargar selección…** lo vuelve a marcar (aquí o
  en otro PC) sin aplicar nada, para revisarlo antes. **Importar…** te enseña
  lo que va a aplicar (de las preferencias, las que cambiarían algo) y lo aplica si dices
  que sí. Cada ajuste Extremo y cada app «con cuidado» se confirman por separado, y las
  apps que tu equipo usa (Xbox con Game Pass, la Game Bar en un Ryzen X3D de dos CCD…)
  se saltan y lo dice.

### Las pestañas

Las cinco primeras están siempre; el resto aparece con el **modo avanzado**.

| Pestaña | Para qué es |
|---|---|
| **Empezar** | Los cuatro botones de arriba, con el estado de cada cosa; «Listo para jugar», las novedades cuando estrenas versión y, sólo si algo que aplicaste ya no está puesto, «Qué ha cambiado». |
| **Equipo** | El hardware detectado y el diagnóstico completo, BIOS y overclock incluidos. «Aplicar lo recomendado para este equipo», «Guardar informe» (un .txt en el escritorio, para guardarlo o pedir ayuda en un foro), «Medir antes y después» y «Probar mi conexión». Lo que se arregla en Configuración lleva un botón que abre esa página. |
| **Juegos** | La galería de tus juegos, con sus portadas, que encuentra solo. «Optimizar todos» en un clic, o pulsa un juego para su página: frame pacer (fluidez o latencia, ritmo automático o el tuyo, calibrar), gráfica potente, prioridad por encima de lo normal, modo prudente, medir FPS y frametimes, cómo ha ido el juego con el tiempo, y qué poner dentro del juego. En «Mi pantalla y el frame pacer…», cómo usas el monitor y si es OLED, el motor y, con todas las opciones, medir cualquier juego y las exclusiones de Defender. |
| **Mi red** | Cómo está conectado tu PC, qué tal va la conexión en calma y con la línea ocupada, dónde falla y qué hacer primero. También «Ping a otras ciudades» y «Vigilar mientras juego» ([abajo](#mi-red)). |
| **Deshacer** | Todo lo que ha cambiado Win Juicer, para devolverlo a como estaba: agrupado por cuándo se hizo, lo último arriba, con «todos» en cada grupo y una pregunta antes de deshacer. Una app que la Tienda ya no tiene se puede quitar de la lista, y lo que hizo otra cuenta de este PC dice de quién es. Abajo del todo, «Quitar Win Juicer de este PC». |
| **Ajustes** | Todos los ajustes en una lista, para elegirlos uno a uno (arriba). Selección rápida: *Para este equipo* · *Seguro* · *Rendimiento* · *Extremo*. A la derecha, los detalles del ajuste; las preferencias (tema oscuro, extensiones…), el plan de máximo rendimiento y el DNS; y los perfiles: guardar y cargar tu selección, y *Exportar lo aplicado…* e *Importar…* para llevar tu configuración a otro PC. |
| **Arranque** | Lo que arranca solo con Windows, para apagarlo o encenderlo, y qué es cada cosa: prescindible, opcional o necesaria. Botón para desactivar de golpe los prescindibles. Junto a cada uno, los segundos de más que tardó en un arranque lento, si Windows los midió (abajo). Las apps de la Tienda se cambian en Configuración, y un botón te lleva allí. |
| **Debloat** | Las apps que vienen con Windows y siguen instaladas, una a una, con lo que es cada una. |
| **Instalar** | Programas habituales con winget: lanzadores de juegos, navegadores, herramientas de hardware. |
| **Mantenimiento** | Limpieza, TRIM, DISM y SFC, restablecer la red y Windows Update, un punto de restauración, componentes de Windows y el registro de lo que ha hecho Win Juicer. |
| **Ajuste fino** | Undervolt del procesador y overclock de la gráfica: por dónde empezar con tus componentes, apuntar lo que has puesto y que te avise si se pierde. |
| **No hacemos** | Los «trucos» que circulan, y por qué no. |

Lo lento (leer el hardware, el diagnóstico, aplicar) va en segundo plano, y la
barra de estado dice qué está haciendo. Una medida de FPS se puede parar con
**Cancelar**. La ventana no se deja cerrar mientras
está aplicando un cambio, para que nada quede a medias. Lo muy largo (winget, DISM, SFC) se abre
en su propia ventana para que veas su progreso.

La ventana recuerda su tamaño y dónde estaba, y cabe en pantallas pequeñas.
Atajos: **Esc** borra lo escrito en un buscador y vuelve de la página de un
juego a la galería, **Ctrl+F** lleva al buscador de la pestaña (juegos, ajustes
o programas) y **F5** vuelve a leer la pestaña.

Se abre sin ninguna ventana negra detrás. Si en 40 segundos no da señales, se abre a la
manera de antes, con ella; si está cargando en un PC lento, espera más (tres minutos como
mucho) y dice «Sigue abriéndose…». Si quieres verla siempre (para ver un error, por
ejemplo), pon la variable de entorno `WINJUICER_CONSOLA_VISIBLE=1`.

### El menú de texto

Si prefieres la consola, `WinJuicer.cmd -Consola` abre el menú de texto. Es también lo
que sale cuando la ventana no puede abrirse:

```
   1  Diagnóstico                         hardware, overclock y BIOS: qué frena a este equipo
   2  Recomendado                         lo que conviene a este equipo, según su hardware
   3  Perfiles                            Seguro · Rendimiento · Extremo
   4  Ajustes uno a uno                   estado, ganancia y coste; preferencias y componentes
   5  Debloat                             las apps que vienen con Windows, una a una
   6  Programas de inicio                 lo que arranca solo con Windows
   7  Juegos                              tus juegos, frame pacer, medir FPS, gráfica y Defender
   8  Red y DNS                           elegir servidor DNS
   9  Instalar programas                  con winget: lanzadores, navegadores, herramientas
  10  Mantenimiento                       limpieza, TRIM, reparar Windows, la red y Windows Update
  11  Deshacer                            todo, o cambio a cambio
  12  Lo que no hacemos                   los «trucos» que circulan, y por qué no
  13  Antes y después                     arranque, procesos y memoria: qué han cambiado los ajustes
  14  Ajuste fino                         undervolt de CPU y overclock de GPU para tus componentes, y vigilarlos
  15  Protección contra contenido adulto  opcional y para siempre: bloquea el porno y sus atajos
  16  Listo para jugar                    Modo juego, HAGS, Resizable BAR, energía, monitor: de un vistazo
  17  Mi red                              medir y mejorar la conexión: en calma, con la línea ocupada y mientras juegas
  18  Novedades                           qué trae de nuevo cada versión
  19  Quitar Win Juicer de este PC        deshace tus cambios y se borra; antes enseña qué se va y qué se queda
   0  Salir
```

Hace casi todo lo que la ventana, no todo: la galería con portadas, elegir otro `.exe`
para un juego y guardar o cargar una selección propia, por ejemplo, son sólo de ella.
En los submenús, **0** vuelve atrás y, además de los números:

- **Diagnóstico**: **G** guarda el informe.
- **Perfiles**: **V** (o **V 2**, para el segundo) enseña qué cambiaría sin cambiar
  nada, **E** exporta tu configuración e **I** importa una. Antes de aplicar uno dice qué no
  conviene en tu equipo y por qué, y pregunta si lo deja fuera (Intro = sí).
- **Ajustes uno a uno**: vale el número o el identificador (`juegos.hags`).
- **Juegos**: 1 tus juegos, 2 frame pacer, 3 medir FPS, 4 configurar un juego, 5 los ya
  configurados, 6 exclusiones de Defender y 7 optimizar solos los juegos nuevos. En el
  frame pacer, **V** verifica un juego calibrado, si queda alguno por verificar.
- **Mi red**: 1 prueba rápida, 2 medir también con la línea ocupada, 3 sin ocuparla, 4 con
  una descarga tuya, 5 ping a otras ciudades, 6 vigilar mientras juegas, 7 cambiar cómo
  estás conectado, 8 ajustes que puedes probar, 9 la página de tu router y 10 olvidar esta red.
- **Protección**: con ella puesta, 6 deja en el escritorio un acceso directo de la ayuda.
- **Mantenimiento**: 7 crea un punto de restauración.
- **Deshacer**: **T** para todo y, si algo tuyo ya no está puesto, **V** para volver
  a aplicarlo. Lo que hizo otra cuenta de este PC lleva «(de la cuenta X)».

Si algún cambio espera a que reinicies, el menú principal lo dice en una línea.

Una opción o un número que no existe se dice y vuelve a pedir; si la
entrada se cierra (una tubería que acaba), los menús salen en vez de repetirse.

### Qué se conecta a internet

Win Juicer no envía estadísticas de uso, ni tu diagnóstico, a ningún sitio. Sólo usa
internet para:
- descargar Win Juicer con la orden de una línea y, al abrirse, mirar si hay una
  versión nueva (GitHub);
- instalar y desinstalar programas con winget, y reinstalar apps de Microsoft Store;
- descargar de Windows Update los componentes de Windows que pidas activar y, si pides
  reparar Windows (DISM), los archivos dañados que haya;
- las portadas de tus juegos que no estén ya en tu PC (Steam, Epic o GOG);
- PresentMon, la primera vez que mides un juego (GitHub);
- medir tu conexión, sólo cuando lo pides (abrir «Mi red» no contacta con nadie):
  - «Probar mi conexión», medir en calma, «Vigilar mientras juego» y probar un ajuste de red:
    tu router y 1.1.1.1 (Cloudflare). Al vigilar, dos veces por segundo, 3 horas como mucho;
  - con la línea ocupada, además, la prueba de velocidad de Cloudflare y, si no puede,
    una descarga de OVHcloud: unos 75 MB de bajada por cada 100 Mb/s de tu línea y otro
    tanto de subida según lo que suba, nunca más de 1 GB en total. Si sales a internet por
    un móvil o por una conexión de uso medido, avisa antes de lo que gasta;
  - «Ping a otras ciudades»: 12 centros de datos de Amazon. Abre y cierra cinco conexiones
    con cada uno, sólo para ver cuánto tardan;
- y la protección contra contenido adulto, si la activas: todo el equipo pregunta al DNS
  filtrado de CleanBrowsing o, si falla, al de Cloudflare, y su tarea pregunta por el nombre
  de la búsqueda segura de Brave. No se abre ninguna web. Además:
  - antes de activarla o subirla, mira si el filtro contesta y si bloquea una web de adultos
    conocida; si no contesta, si Windows encuentra `www.msftconnecttest.com`;
  - «Comprobar» pregunta por esa misma web a tu DNS, al del filtro y al de Google (8.8.8.8,
    sólo para ver que el cortafuegos lo corta), y a tu DNS, por los nombres de Google y su búsqueda
    segura. Si nadie contesta, prueba a conectar con el puerto 443 de CleanBrowsing y Cloudflare y
    hace ping a tu router;
  - en los dos casos, si el filtro deja pasar esa web, pregunta quién contesta de verdad con uno
    o dos nombres de CleanBrowsing (`iptest.whois.dnscontest.cleanbrowsing.org` y
    `mylocation.whois.dnscontest.cleanbrowsing.org`).

Ni las medidas de red ni las comprobaciones de la protección llevan datos tuyos; quien contesta
ve la dirección IP de tu conexión, como cualquier web. El DNS filtrado ve, como cualquier otro, los
nombres de las webs que abres.

Tampoco se queda abierto al cerrarlo. Lo único que sigue después son tareas de
Windows, y sólo si activas lo que las necesita: optimizar los juegos nuevos y vigilar
tu ajuste fino (un momento al iniciar sesión), el audio de baja latencia y «Menos parones
del wifi mientras juegas» (abiertos mientras los tengas puestos) y la protección contra
contenido adulto.

Funciona con Windows PowerShell 5.1, la que ya trae Windows 10 y 11, y también con
PowerShell 7.

### Desde la línea de órdenes

```powershell
.\WinJuicer.ps1 -Diagnostico
.\WinJuicer.ps1 -Informe C:\diagnostico.txt            # el diagnóstico, guardado en un archivo
.\WinJuicer.ps1 -Equipo                                 # hardware y qué conviene aquí, ajuste a ajuste
.\WinJuicer.ps1 -Recomendado -Simular                   # lo recomendado para este equipo, sin cambiar nada
.\WinJuicer.ps1 -Recomendado
.\WinJuicer.ps1 -Lista                                  # todos los ajustes y su estado
.\WinJuicer.ps1 -Revisar                               # lo que aplicaste y ya no está puesto (no cambia nada)
.\WinJuicer.ps1 -Revisar -Si                           # y volver a aplicarlo (los Extremo, con -AceptoRiesgos)
.\WinJuicer.ps1 -Estado                                # «Listo para jugar»: Modo juego, HAGS, Resizable BAR, energía, monitor
.\WinJuicer.ps1 -Conexion                              # latencia, variación y cortes hasta tu router y hasta internet (unos 10 s)
.\WinJuicer.ps1 -MiRed                                  # qué falla en tu red y qué hacer: en calma y con la línea ocupada (pregunta antes)
.\WinJuicer.ps1 -MiRed -SinCarga                        # sólo en calma, sin ocupar la línea ni preguntar
.\WinJuicer.ps1 -MiRed -ConectadoPor Repetidor          # y a qué llega tu cable o tu wifi: Router, Repetidor, Mesh, Plc, Movil o NoSe
.\WinJuicer.ps1 -Novedades                             # qué trae de nuevo cada versión
.\WinJuicer.ps1 -RestaurarDiario                       # diario dañado: restaura la copia anterior (diario.1.json)
.\WinJuicer.ps1 -Medir                                  # antes y después: comparado con la medida inicial
.\WinJuicer.ps1 -MedirJuego 60                          # FPS y frametimes de lo que juegues (empieza en 10 s)
.\WinJuicer.ps1 -MedirJuego 60 -Juego cs2.exe           # sólo ese juego
.\WinJuicer.ps1 -Juegos                                 # los juegos instalados y lo que tiene cada uno
.\WinJuicer.ps1 -OptimizarJuegos                        # frame pacer para tu monitor (y GPU dedicada) a todos
.\WinJuicer.ps1 -MantenerJuegos Activar                 # optimizar solos los juegos nuevos al iniciar sesión
.\WinJuicer.ps1 -Mantener                              # lo que hace esa tarea: optimizar los juegos nuevos y recalcular el frame pacer
.\WinJuicer.ps1 -LimitarFps cs2.exe,eldenring.exe       # frame pacer al ritmo recomendado, solo cada vez que los abras
.\WinJuicer.ps1 -LimitarFps cs2.exe -Fps 237            # o al tuyo
.\WinJuicer.ps1 -CalibrarJuego cs2.exe                  # lo mide con su ritmo y propone el que sostiene; lo aplica si dices que sí
.\WinJuicer.ps1 -CalibrarJuego cs2.exe -Si              # y aplica la propuesta sin preguntar (salvo si el ritmo lo elegiste tú)
.\WinJuicer.ps1 -CalibrarJuego cs2.exe -Prioridad Latencia  # para competitivos: por encima de los Hz si da para ello
.\WinJuicer.ps1 -MotorPacer rtss                        # RivaTuner en vez del driver (admite décimas)
.\WinJuicer.ps1 -ModoPrudente Activar -Juego cs2.exe    # sólo el límite de FPS en ese juego (Desactivar para volver)
.\WinJuicer.ps1 -RestaurarPerfilesNvidia                # vuelve a la copia de los perfiles del driver (pregunta antes)
.\WinJuicer.ps1 -ApuntarAjuste -AjusteCpu 'Curve Optimizer -30' -AjusteGpu 'curva 900 mV, memoria +500' -HerramientaGpu Afterburner
.\WinJuicer.ps1 -OlvidarAjuste
.\WinJuicer.ps1 -ModoMonitor Estrobo                     # usas ELMB/DyAc sin VRR: el ritmo va exacto a los Hz
.\WinJuicer.ps1 -PantallaOled Si                         # tu monitor es OLED aunque su nombre no lo diga (No; Auto: por el nombre)
.\WinJuicer.ps1 -NuevaMedida                            # empezar a comparar desde ahora
.\WinJuicer.ps1 -Perfil Rendimiento
.\WinJuicer.ps1 -Aplicar juegos.ventana,pref.oscuro -Si # sin preguntar
.\WinJuicer.ps1 -Aplicar juegos.ventana -SinPuntoDeRestauracion -Si  # sin intentar crear el punto de restauración
.\WinJuicer.ps1 -QuitarApps Microsoft.BingNews,Clipchamp.Clipchamp
.\WinJuicer.ps1 -Dns Cloudflare
.\WinJuicer.ps1 -ProteccionAdultos Activar               # para siempre: estricta (o -NivelProteccion Equilibrado)
.\WinJuicer.ps1 -ProteccionAdultos Subir                 # de equilibrada a estricta, para siempre
.\WinJuicer.ps1 -BloquearWeb Reddit,ejemplo.com          # con la protección activa: bloqueadas para siempre
.\WinJuicer.ps1 -ProteccionAdultos Estado
.\WinJuicer.ps1 -ProteccionAdultos Comprobar            # ¿filtra de verdad en este PC? Y si no, por qué
.\WinJuicer.ps1 -ProteccionAdultos Ayuda                # «Necesito ayuda ahora», también sin tenerla activada y sin permisos de administrador
.\WinJuicer.ps1 -Instalar Valve.Steam,Discord.Discord
.\WinJuicer.ps1 -Exportar C:\mi-config.json             # lo que Win Juicer cambió aquí
.\WinJuicer.ps1 -Importar C:\mi-config.json -Simular    # en otro PC: qué haría
.\WinJuicer.ps1 -Deshacer ui.menu
.\WinJuicer.ps1 -Deshacer ui.menu -Simular            # qué volvería, sin deshacer nada
.\WinJuicer.ps1 -DeshacerTodo                           # enseña qué se deshará y pregunta antes
.\WinJuicer.ps1 -DeshacerTodo -Si                       # sin preguntar (en un script, hace falta)
.\WinJuicer.ps1 -DeshacerTodo -Simular                  # lo que se deshará, sin tocar nada
.\WinJuicer.ps1 -Desinstalar                            # quita Win Juicer: enseña qué se va y qué se queda, y pregunta
.\WinJuicer.ps1 -Desinstalar -Simular                   # sólo esa lista
.\WinJuicer.ps1 -Consola                                # el menú de texto en lugar de la ventana
```

`-Simular` enseña qué cambiaría sin cambiar nada con `-Recomendado`, `-Perfil`,
`-Aplicar`, `-QuitarApps`, `-Dns`, `-Importar`, `-Revisar`, `-Deshacer`,
`-DeshacerTodo` y `-Desinstalar` (y con `-Conexion` y `-MiRed` dice a quién contactaría,
sin probar nada). Con cualquier otra acción que cambie algo o escriba un archivo
(`-LimitarFps`, `-OptimizarJuegos`, `-Instalar`, `-ProteccionAdultos`, `-Exportar`…)
se niega antes de hacer nada («-Simular no vale con -X: no puede enseñarse sin
hacerlo») y sale con 2.

Los cambios se pueden pedir juntos (`-Perfil Seguro -Dns Cloudflare -QuitarApps …`),
y `-ModoMonitor`, `-PantallaOled` y `-MotorPacer` van con `-LimitarFps`,
`-CalibrarJuego` u `-OptimizarJuegos`. Cualquier otra pareja de acciones se rechaza
antes de tocar nada, en vez de hacer sólo una: ejecútalas una detrás de otra.

`-BloquearWeb` admite `X`, `Reddit`, `Tumblr`, `Telegram`, `Discord`, `Bluesky`, `IA` (Grok y
Character.AI), `Buscadores` (Qwant, Mojeek y Startpage) y cualquier dominio.

Con `-Si` no se pregunta. Aun así:
- `-MiRed` sólo mide en calma si la conexión es de uso medido o sales a internet por un móvil:
  gastar esos datos hay que aceptarlo a mano.
- `-CalibrarJuego` no cambia un ritmo que elegiste tú: enseña la propuesta y la orden para ponerla.
- `-ProteccionAdultos` no la activa ni la sube si tu red no deja usar el filtro.
- `-Desinstalar` no olvida nada: si algo no se puede deshacer, no se quita.

`-Perfil` aplica el perfil entero y avisa de lo que no conviene en tu equipo. Los dos ajustes que
cortan internet unos segundos (`reparar.tarjetared` y `red.eee`) lo preguntan antes; con `-Si`, siguen.

Los ajustes del nivel Extremo y las apps marcadas «con cuidado» se confirman
siempre uno a uno; sin preguntas, sólo con `-AceptoRiesgos`. Código de salida:
0 si todo fue bien, 1 si algo falló, no se pudo leer o Windows no lo mantuvo, 2 si la
orden no es válida o hacía falta una respuesta y no había nadie para darla. Deshacer
lo que es de otra cuenta y no se puede desde aquí cuenta como fallo, y `-ProteccionAdultos
Comprobar` sale con 1 si algo no está bien o no se ha podido comprobar.
Estos códigos valen desde una consola de administrador: desde una que no lo es,
Win Juicer se vuelve a abrir con permisos elevados en otra ventana y la
original sale con 0 sin esperar el resultado (menos `-ProteccionAdultos Ayuda`, que no
los pide).

## Recomendado para este equipo

Win Juicer lee de qué está hecho el equipo —procesador (y si es híbrido o un
Ryzen X3D), gráficas, RAM y su referencia comercial, disco de Windows, si es
portátil, si usa Modern Standby, impresoras, red, OneDrive, edición de Windows—
y decide para cada ajuste si es **recomendado**, **opcional** o **no
recomendado** aquí, y por qué. Algunos ejemplos de cómo cambia:

| Si tu equipo… | Win Juicer… |
|---|---|
| es un sobremesa | recomienda el plan de máximo rendimiento |
| es un portátil | no recomienda el plan de máximo rendimiento (batería y calor); recomienda el «Modo de energía» (en Windows 10 y con Modern Standby; en Windows 11, opcional) para jugar enchufado |
| tiene Windows 10 | recomienda quitar «Noticias e intereses» de la barra de tareas (se refresca desde internet en segundo plano) |
| tiene un Ryzen 9 X3D de dos CCD (7900X3D, 7950X3D, 9900X3D, 9950X3D) | **no aplica** el plan sin aparcar núcleos: rompería el reparto de juegos al CCD con 3D V-Cache; y marca Game Bar como necesaria |
| es un sobremesa con un Intel híbrido (núcleos P y E) | recomienda quitar la limitación de energía, para que OBS o Discord no acaben en núcleos lentos |
| tiene una RTX 40 o posterior | recomienda la programación de GPU por hardware: la necesita la generación de fotogramas de DLSS |
| tiene una gráfica que no la admite | no la recomienda: Windows la ignoraría; si no se sabe, la deja en opcional |
| graba en segundo plano con Game Bar | recomienda apagarlo; si no graba, lo deja en opcional |
| no tiene gráfica dedicada | recomienda quitar transparencias y animaciones |
| tiene 16 GB de RAM o menos | recomienda quitar Widgets y Edge en segundo plano |
| tiene Windows en un disco duro | recomienda apagar el indexado; con SSD, lo desaconseja |
| no tiene impresoras | recomienda desactivar la cola de impresión |
| tiene gráfica dedicada | recomienda que Windows Update no le cambie el driver |
| usa WSL o Docker, o es Windows Insider, o Home | desaconseja lo que los rompería o lo que Home ignora |

Lo que depende del equipo lleva el motivo concreto para el tuyo, también cuando la
respuesta es «opcional»; lo demás dice que conviene en cualquiera o que va a tu gusto.

«Para este equipo» nunca incluye preferencias ni componentes, y lo de nivel
Extremo sólo cuando el hardware lo pide (el indexado con disco duro), y aun así
se confirma.

## Revisión de hardware, overclock y BIOS

Parte del diagnóstico. Casi nada de esto lo arregla un ajuste de Windows, pero
Windows guarda las pruebas, y Win Juicer las lee. Si no puede revisar una parte, lo
dice, y deja el motivo en `registro.log`:

- **XMP/EXPO, con certeza.** Lee la referencia de cada módulo (G.Skill,
  Corsair, Kingston FURY, Crucial, TeamGroup, ADATA, Patriot) y sabe a qué
  velocidad se vende el kit: «tu kit está certificado a 3600 y va a 2133». Avisa
  también de kits mezclados y de cuatro módulos DDR5.
- **Estabilidad del overclock** en los últimos 30 días: errores de hardware
  WHEA (procesador, memoria, PCIe), pantallazos azules con su código y la causa
  habitual (`WHEA_UNCORRECTABLE_ERROR`, `CLOCK_WATCHDOG_TIMEOUT`,
  `MEMORY_MANAGEMENT`…), apagados inesperados, reinicios de la gráfica (los que
  apunta Windows, los que apunta el driver de NVIDIA y los del informe de errores de
  Windows). Si no ha podido leer todo el registro, no dice «sin errores». Que el firmware
  haya frenado el procesador por temperatura o potencia sale sólo como dato: suele ser
  normal, sobre todo en un portátil.
- **La edad del driver de la gráfica**: avisa a los seis meses en una NVIDIA, una
  AMD dedicada o una Intel Arc (sacan drivers para los juegos nuevos cada pocas
  semanas) y al año en una integrada; para tarjetas que el fabricante ya sólo
  mantiene (NVIDIA GTX 10 y anteriores, AMD Polaris y Vega) no lo da por aviso, sólo
  como dato: su último driver puede ser el actual. Con la web de descarga del fabricante
  (nvidia.com/drivers, amd.com/support, intel.com/content/www/us/en/support/detect.html).
- **El plan de energía**: si limita el procesador por debajo del 100 % o tiene
  el turbo desactivado, cosa que algunas guías recomiendan y cuesta mucho. Lo
  arregla el ajuste «Quitar el límite del procesador enchufado», de Reparación.
- **BIOS y microcódigo**: Core de 13.ª/14.ª generación sin el microcódigo 0x12B
  que corrige su degradación; BIOS de AM5 anteriores a la corrección del voltaje
  SoC con EXPO; el fTPM de AMD que da tirones con BIOS antiguas; BIOS de hace
  años.
- **Ryzen X3D de dos CCD**: que estén el driver «3D V-Cache Performance
  Optimizer», Game Bar, el modo juego y el plan Equilibrado.
- **La gráfica**: límite de potencia bajado o subido (Afterburner), funcionando
  con menos líneas PCIe de las que tiene, Resizable BAR en NVIDIA RTX 30 o
  posterior, AMD RX 6000 o posterior e Intel Arc, que es donde más se nota (en las demás
  no se juzga), y qué ajustes del panel de NVIDIA o AMD sí merecen la pena. El límite de
  FPS que aconseja es el mismo que pone el [frame pacer](#frame-pacer) en tu pantalla.
- **Red**: sólo por wifi, el cable enchufado mientras Windows usa el wifi, una velocidad
  baja fijada a mano, un cable a medias (semidúplex) o a 100 Mb/s (si va a un repetidor, un
  mesh o un PLC, sólo como dato: muchos no dan más) y una red por cable que se ha cortado
  tres veces o más en dos semanas. Los cortes son los que apuntan Windows y los drivers de
  algunas tarjetas Intel y Realtek: no todas lo hacen, así que no ver ninguno no prueba que
  no los haya, y reiniciar el router o desenchufar el cable también cuenta. Lo demás, en
  [Mi red](#mi-red).
- **Programas**: software de overclock (Afterburner, Ryzen Master, XTU, o
  ThrottleStop si está abierto), de RGB pesado (Armoury Crate, iCUE…) y antivirus de terceros
  preinstalados.
- **BitLocker** por software y la **seguridad basada en virtualización**, como información:
  protegen, cuestan algo de rendimiento, y si los quitas es decisión tuya.
- **Arranque seguro y TPM 2.0.** Sólo los mira. Avisa si tienes un juego que los exige
  (Battlefield 6, Call of Duty: Black Ops 7 y Warzone) y te dice qué comprobar antes de
  tocar la BIOS. Win Juicer no los activa.
- **Pantallas**: la frecuencia por debajo de la que admite el monitor, la
  resolución por debajo de la nativa (la lee del EDID del propio monitor) y, en
  un sobremesa con gráfica dedicada, un monitor conectado a la salida de la
  placa base.
- **Discos**: además del espacio libre, cuánta vida útil ha gastado cada SSD,
  si un NVMe pasa de 70 °C (y baja velocidad para protegerse) y lecturas que el
  disco no pudo recuperar.
- **Soporte de Windows**: hasta cuándo recibe parches de seguridad tu versión
  y edición. En Windows 11 Home y Pro, 24H2 dejó de recibirlos el 13 de octubre de
  2026; 25H2 los recibe hasta el 12 de octubre de 2027; 26H2, hasta el 10 de octubre
  de 2028; y 26H1, que sólo viene en equipos nuevos, hasta el 14 de marzo de 2028. Windows
  10 dejó de recibirlos el 14 de octubre de 2025, salvo los equipos con la versión 22H2
  inscritos en las actualizaciones de seguridad extendidas (**ESU**), que siguen hasta el 12
  de octubre de 2027. Si el tuyo está inscrito no se puede saber, pero sí si esos parches le
  están llegando, van con retraso o no ha recibido ninguno: lo dicen la compilación y la fecha
  del último. Y te dice qué le falta a tu equipo para Windows 11, menos si vale el procesador:
  eso lo mira la app «Comprobación de estado del PC» de Microsoft. Si una directiva
  `TargetReleaseVersion` te ata a una versión antigua (algunas herramientas de «debloat» la
  ponen) o tienes las versiones nuevas retrasadas, lo dice, y entonces no recomienda retrasarlas.
- **Combinaciones**: lo que sólo se ve mirando las piezas juntas.
  - La **RAM según el procesador**: en un Ryzen 5000 lo que rinde es 3600-3800
    en 1:1 con el Infinity Fabric, así que un kit de 4000 a 3600 está bien
    elegido y a 4000 pierde; en AM5, 6000-6400; en Zen 2 y anteriores, menos;
    las APU aguantan más. Ya no pide el XMP de un kit por encima de eso.
  - Qué **ajuste fino** admite tu Ryzen: Curve Optimizer en los X3D (los
    5000X3D y 7000X3D no se pueden subir de frecuencia), PBO completo en los
    9000X3D.
  - **Gráficas de 8 o 4 líneas PCIe** (RTX 4060/5060, RX 6600/7600, RX 6500
    XT, Arc B580…) en un procesador o una placa de PCIe 3.0 (APU de AM4,
    Ryzen 5500/5700, B450/A520, Intel de 10.ª o anterior).
  - La **VRAM frente a la resolución** de tu monitor (8 GB a 1440p o 4K).
  - Una **APU sin gráfica dedicada**: la memoria que la BIOS le reserva (UMA
    Frame Buffer Size).
  - **Procesador y gráfica desequilibrados**: qué ajustes dan FPS y cuáles no
    según cuál de los dos manda.
  - **Portátil en modo híbrido**: la pantalla la dibuja la integrada; dónde
    se cambia a sólo la dedicada (MUX) según la marca.
  - Un **procesador híbrido de Intel en Windows 10**, sin Thread Director.

**Guardar informe** lo deja en el escritorio como
`WinJuicer-diagnostico-<fecha>.txt`, con la versión de Win Juicer y lo que ha cambiado aquí:
los ajustes aplicados, con su fecha, y los juegos con frame pacer. No dice qué DNS elegiste ni
nada de la protección contra contenido adulto. Le quita tu nombre de
usuario y el del PC; si alguno es muy corto o una palabra corriente, avisa de que puede
seguir ahí. Revísalo antes de publicarlo.

Win Juicer recuerda además qué salió en las 20 últimas revisiones que has pedido y con qué
versiones de Windows, driver de la gráfica y BIOS y qué velocidad de RAM. Al repetir la
revisión te dice qué ha cambiado y cuántas cosas quedan por arreglar. Se guarda en tu PC
(`revisiones.json`).

## Los tres perfiles

Cada nivel incluye los anteriores. Lo «a la carta» (preferencias, componentes,
OneDrive y los ajustes que lo dicen en las tablas de abajo) no está en ningún perfil:
sólo se aplica si lo eliges. Antes de aplicar un perfil entero, Win Juicer dice qué
ajustes suyos no convienen en tu equipo y por qué.

| Perfil | Qué cuesta |
|---|---|
| **Seguro** | Nada que nadie vaya a echar de menos. Incluye las reparaciones. |
| **Rendimiento** | Batería, estética o funciones que no todo el mundo usa: grabación de Game Bar, Widgets, animaciones, ubicación. |
| **Extremo** | Seguridad o funciones importantes. Cada ajuste se confirma por separado. |

## Qué hace

**Impacto** mide sólo rendimiento y peca de prudente: «bajo» quiere decir
pequeño, no cero. Un ajuste que sólo hace que Windows *se sienta* más rápido sin dar FPS ni acelerar
nada de verdad (las animaciones) es «bajo», no «medio».

### Reparación — deshacer lo que otros «optimizadores» rompieron

Sólo actúan si encuentran el problema; si todo está bien, no escriben nada. Todas son
del nivel Seguro menos las dos últimas, que son a la carta.

| Ajuste | Impacto |
|---|---|
| Reactivar SysMain (Superfetch) | Medio |
| Restaurar el archivo de paginación, si no hay ninguno | Alto |
| Activar TRIM en los SSD | Alto |
| Quitar los ajustes de reloj de arranque que ponen las guías (`useplatformclock`, `useplatformtick`, `disabledynamictick`, `tscsyncpolicy`) | Medio |
| Desactivar `LargeSystemCache` | Medio |
| No vaciar la paginación en cada apagado | Medio |
| Reactivar el ajuste automático de TCP (descargas lentas) | Alto |
| Reactivar IPv6 (también en los adaptadores de red, si está quitado en todos) | Bajo |
| Reactivar Windows Update (servicios y directivas que lo apagan; las de una empresa no se tocan) | Bajo |
| Reactivar la precarga de programas (Prefetch) | Medio |
| Reactivar la compresión de memoria (no en Windows Server, donde viene apagada) | Medio |
| Reactivar BITS y Optimización de distribución (descargas de la Tienda, Game Pass y Windows Update) | Bajo |
| Reactivar los servicios de Xbox (inicio de sesión de Game Pass, partidas en la nube, mandos) | Bajo |
| Reactivar la caché de fuentes (FontCache) | Bajo |
| Reactivar la optimización semanal de unidades (TRIM del espacio libre en SSD) y el mantenimiento automático | Medio |
| Quitar `TdrLevel = 0`: que la gráfica se recupere de un cuelgue en vez de congelar el PC | Bajo |
| Quitar el límite del procesador enchufado, si el plan de energía que usas lo limita o tiene el turbo apagado (a la carta: puede que lo bajaras tú a propósito) | Alto |
| Devolver la tarjeta de red a la velocidad automática, si alguien la dejó fijada a mano a 10 o 100 Mb/s (a la carta: internet se corta unos segundos; si no vuelve en 20, se deja como estaba) | Bajo |

### Energía

| Ajuste | Nivel | Impacto |
|---|---|---|
| Plan «Win Juicer»: Máximo rendimiento, sin aparcar núcleos ni ahorro en PCIe/USB/disco | Rendimiento | Medio |
| Modo de energía «Mejor rendimiento» (cualquier equipo con el plan Equilibrado) | Rendimiento | Medio |
| Sin limitación de energía para programas en segundo plano | Rendimiento | Bajo |
| Inicio rápido | Seguro | Medio |
| Hibernar tras 3 horas de suspensión con batería (sólo portátiles con hibernación; a la carta) | A la carta | Bajo |

**Lo que ocupa el Inicio rápido.** Necesita el archivo de hibernación. Si no lo había,
Win Juicer crea el completo en los portátiles (alrededor del 40 % de tu RAM, en disco) y el
reducido en los sobremesas (alrededor del 20 %), que basta para arrancar rápido pero no para
hibernar. «Hibernar tras 3 horas» amplía el reducido al completo si hace falta, mirando
antes que quepa.

El plan propio parte del «Máximo rendimiento» (Ultimate Performance) de
Windows y tiene un GUID fijo: ejecutar la herramienta dos veces no crea dos
planes, y deshacer lo borra. En la ventana son los botones «Añadir y activar» y
«Quitar». En un Ryzen X3D de dos CCD no se ofrece. Deshacer vuelve al plan que tenías; si
ya no existe, pone el Equilibrado de Windows y lo dice.

**En un portátil**, el plan también escribe valores para la batería (si no,
heredaría los de «Máximo rendimiento»: procesador clavado al 100 % y nada
durmiendo): procesador al 5 % como mínimo, aparcado de núcleos por defecto,
ahorro moderado en PCIe, suspensión selectiva de USB activada y disco que se
apaga a los 10 minutos. Enchufado sigue siendo el máximo. Deshacer borra el plan
entero, valores de batería incluidos.

**Modo de energía** es el control que Windows 10 pone en el icono de la batería
(y Windows 11 en Configuración > Energía). Sólo actúa con el plan **Equilibrado**:
con otro, el ajuste sale como no aplica («el control de modo de energía solo
actúa con el plan Equilibrado»). Windows guarda un modo **por fuente**, uno
enchufado y otro con batería: el ajuste cambia el de la fuente que uses al
aplicarlo, así que **aplícalo con el cargador conectado** para tener «Mejor
rendimiento» enchufado sin gastar batería. En un portátil con Windows 10 es el
ajuste de energía recomendado, en lugar del plan. Win Juicer no da por
cambiado el modo de enchufado cuando estás con batería, y para deshacerlo te pide la misma
fuente con la que lo aplicaste.

### Juegos

| Ajuste | Nivel | Impacto |
|---|---|---|
| Modo juego | Seguro | Bajo |
| Programación de GPU acelerada por hardware (desde Windows 10 2004) | Seguro | Bajo |
| Optimizaciones para juegos en ventana (modelo flip en DX10/11, desde Windows 11 22H2) | Seguro | Medio |
| Frecuencia variable (VRR) también en juegos que no la piden (DirectX 11 a pantalla completa) | Rendimiento | Bajo |
| Sin grabación en segundo plano de Xbox Game Bar (Windows la trae apagada) | Rendimiento | Medio |
| Sin aceleración del ratón | Rendimiento | Bajo |
| Sin el atajo de las teclas especiales (Mayús ×5); la accesibilidad sigue como la tengas | Rendimiento | Bajo |
| Reserva multimedia para segundo plano al 10 % (casi nunca se nota, y puede dar chasquidos en el audio) | A la carta | Bajo |

Y por juego, desde la pestaña **Juegos** (o el menú Juegos de la consola): GPU
de alto rendimiento y prioridad por encima de lo normal para un `.exe`, y exclusiones de Microsoft
Defender para las bibliotecas de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net y Riot
(Extremo; nunca una unidad entera ni una carpeta del sistema).

### Audio

Lo que de verdad cuenta en la latencia del sonido de un juego, por orden de
tamaño, y lo que Win Juicer hace con cada cosa:

- **Bluetooth: 100 a 300 ms.** El sonido por Bluetooth tarda entre 100 y 300 ms
  según el códec (más con el micrófono activo, en modo manos libres): cien veces
  más que cualquier ajuste de Windows. Para jugar, auriculares con cable, USB o
  con receptor propio de 2,4 GHz. El diagnóstico lo detecta (por el bus del
  adaptador, `BTHENUM` o `BTHLEDevice`) y lo marca con ⚠. Ningún programa puede
  arreglarlo.
- **Mejoras de audio.** Refuerzo de graves, sonido envolvente virtual,
  igualación de sonoridad y ecualizadores procesan el sonido antes de sacarlo, y
  algunos suman latencia y CPU. Si están activadas, el diagnóstico sugiere
  desactivarlas en Configuración > Sistema > Sonido > tu dispositivo > Mejoras de
  audio. Win Juicer no las toca: las gestiona el driver de cada fabricante y no
  hay una forma segura de apagarlas desde fuera. Si Windows no dice cómo están,
  no aparece nada.
- **48000 Hz.** Casi todos los juegos, Discord y los navegadores trabajan a
  48000 Hz; con otra frecuencia (44100 Hz, o 96000 Hz de «alta resolución»)
  Windows reconvierte el sonido de cada programa, con algo de CPU y de latencia.
  Sólo informa: si escuchas música en alta resolución, es una razón para dejarlo.
- **El período del motor de audio.** Windows mezcla el audio de todos los
  programas en períodos de 10 ms, y la partida entera, de que el juego emite el
  sonido a que sale por el altavoz, suma unos 20-30 ms. Desde Windows 10 un
  programa puede pedir un período más corto (128 muestras son 2,7 ms a 48 kHz) si
  el driver lo admite, y mientras alguno lo mantenga abierto el motor trabaja a
  ese período **para todos los programas** de esa salida, que siguen mezclados.
  El diagnóstico lo dice con las cifras de tu equipo («10 ms ahora; tu driver
  permite 2,7 ms», o «tu driver de audio no admite baja latencia»): el driver
  genérico de Windows («Dispositivo de audio de alta definición») suele admitirlo;
  muchos de fabricante informan un mínimo igual al período por defecto.

El ajuste **Audio de baja latencia** (`audio.latencia`) es esa petición, hecha
una vez por todos: un script pequeño que se queda abierto con un flujo
compartido y **silencioso** (no reproduce nada y no toma el dispositivo en
exclusiva) en la salida predeterminada, con el período mínimo del driver, y que
cambia de flujo si cambias de salida (auriculares que se enchufan, un driver que
se reinicia). Se ejecuta con tu usuario (las sesiones de audio son de cada
usuario; con los permisos de otra cuenta no se ofrece, ver «[Un detalle si tu cuenta no es de
administrador](#un-detalle-si-tu-cuenta-no-es-de-administrador)»), sin ventana (la tarea usa `conhost --headless`, porque Windows Terminal ignora «oculta»; las tareas de versiones anteriores se corrigen solas), con prioridad baja y de uno en uno, como tarea programada
al iniciar sesión, y se pone en marcha en cuanto lo aplicas. Deshacer, o
«Deshacer todo», quita la tarea y el script y cierra el flujo: el audio vuelve a
10 ms.

- **Qué ahorra:** unos 5-7 ms de los 20-30 ms de latencia de salida. Se nota en
  juegos de ritmo o con sonido de pasos y disparos, no en los FPS. Medirlo en tu
  equipo es difícil sin instrumentos; la cifra viene de la diferencia entre los
  períodos, no de una medición.
- **Qué cuesta:** un proceso de PowerShell oculto siempre abierto (unas decenas
  de MB) y unos cientos de despertares de CPU por segundo: poca CPU, pero en un
  portátil, algo de batería. Es un ajuste **a la carta** (nivel 0, en ningún
  perfil) y no «Rendimiento» porque deja un proceso residente, depende de que el
  driver lo haga bien (con alguno, un período muy corto da chasquidos si el
  equipo va cargado) y sólo se nota en cierto tipo de juegos: lo elige quien lo
  quiere. Pruébalo con lo que juegas: si oyes chasquidos, deshaz.
- **Cuándo no se ofrece:** sin salida de audio activa, o si el driver informa un
  mínimo igual al período por defecto (no hay nada que ganar), con el motivo. Una
  vez aplicado, nunca se salta, para que siempre se pueda deshacer. En la ventana
  sale en la pestaña Ajustes (categoría Audio) y como botón «Aplicar» en el
  diagnóstico y en «Listo para jugar»; en consola,
  `-Aplicar audio.latencia`.

Lo que **no** hay, y por qué: ni **modo exclusivo** ni **ASIO** para juegos. El
modo exclusivo (y ASIO, que es lo mismo con otro driver) da la latencia más baja
que existe, pero sólo funciona si el *propio programa* lo pide, y los juegos no
lo hacen: hablan con el mezclador de Windows, y Discord, el navegador y el resto
de sonidos del sistema también. Un programa externo no puede «activarlo» en su
nombre, y quitar la casilla de exclusivo del dispositivo no gana nada. Es cosa
de estudios de música y de reproductores para audiófilos. Tampoco tocamos la
prioridad ni la afinidad de `audiodg.exe` ni desactivamos el HPET: no mueven el
período de mezcla, que es lo que manda (ver «Lo que no hace»).

### Tus juegos

La pestaña **Juegos** empieza por la lista de los juegos instalados, que Win
Juicer encuentra solo:
- Steam, por sus manifiestos.
- Epic, por los suyos (una instalación a medias no cuenta).
- GOG, por el registro.
- Xbox/Game Pass, por su `MicrosoftGame.config` (el ejecutable `Game`, no un
  ayudante de arranque), también si elegiste otra carpeta para instalarlos.
- EA, Ubisoft, Battle.net, Riot, Rockstar, HoYoverse, Bethesda, Wargaming y otros
  editores (Gaijin, Grinding Gear Games, Battlestate Games, Square Enix…),
  por sus desinstaladores. Los lanzadores no cuentan como juegos, ni tampoco los
  anti-trampas (Vanguard, Easy Anti-Cheat, BattlEye) ni los agentes de
  actualización o de informe de errores.
- Roblox y Minecraft (Java), por sus carpetas. Minecraft usa el programa de Java, que es
  de muchos otros: se puede medir y darle la gráfica potente, pero no el frame pacer
  ni la prioridad, que les tocarían a todos.

Para cada uno busca el `.exe` que se ejecuta de verdad: el que declara la
tienda o, si no lo dice, el `*-Win64-Shipping.exe` de los juegos Unreal o el
ejecutable principal con su nombre, nunca un desinstalador, un lanzador o un
informe de errores. En algunos (World of Warcraft, Call of Duty…) sabe además dónde
mirar. Lo recuerda, y con «Cambiar .exe…» eliges otro. Si el `.exe` de un juego cambia, lo
que tenía puesto pasa al nuevo.

Un mismo juego sale **una sola vez**: si su tienda (Steam, Epic, GOG, Xbox) y el
registro de desinstalación (EA, Ubisoft, Battle.net, Riot…, o el lanzador del
propio juego) lo listan con la misma carpeta o una dentro de la otra, se junta
todo en una entrada, la de la tienda, con el mismo identificador de siempre y
con el `.exe` que habías elegido. El `.exe` que se elige es el del juego
(`*-Win64-Shipping.exe` en Unreal, hasta cinco niveles de carpetas), nunca un
lanzador (`MarvelRivals_Launcher.exe`).

Los muestra como una **galería**, agrupados por tienda (Steam, Epic, GOG,
Xbox…), con un buscador. Cada juego lleva su portada:
- **Steam**: la de la caché de su biblioteca, ya en tu PC. Steam guarda ahora
  cada juego en su carpeta con nombres que cambian, así que Win Juicer elige la
  vertical por su tamaño, leyendo sólo la cabecera de cada imagen. Si Steam no
  tiene vertical, se descarga la apaisada como recurso (`*.wide.jpg`), y en
  cuanto aparezca una vertical en tu PC la sustituye.
- **Xbox**: el logo que trae el propio juego en su carpeta.
- Si no está en tu PC, se descarga una vez de la tienda: Steam, Epic (la URL
  sale de la caché del catálogo de su lanzador) o GOG (su API pública). Sólo
  por HTTPS, sólo de sus servidores (también cada redirección, hasta tres), y
  sólo si lo que llega empieza como un JPEG
  o un PNG de tamaño normal. Lo que no existe (404) no se vuelve a buscar en
  una semana; si no hay conexión, o Epic todavía no tiene su catálogo o no lista
  el juego, no se apunta nada y se reintenta. Sin internet, la galería no espera por
  cada portada: las busca cuando vuelve la conexión.
- Si no hay portada, el icono del propio `.exe` sobre un color, o la inicial del juego.

Todo queda en `ProgramData\WinJuicer\portadas`. Los juegos ya optimizados
llevan su ritmo en la esquina, y los nuevos, «NUEVO».

**Optimizar todos**: a cada juego, el frame pacer al ritmo recomendado para tu
monitor y su modo, con la receta de baja latencia en NVIDIA, y la gráfica potente
si tienes dos. Se aplica solo cada vez que abras el juego (con RivaTuner, si está
abierto).

**La página de cada juego** (pulsa su portada):
- **Optimizar este juego**, o **Quitar lo de Win Juicer**.
- **Frame pacer**: activado o no y, en palabras normales, **¿qué prefieres?**:
  *Fluidez* (el ritmo más estable, para la mayoría) o *Latencia mínima* (para
  competitivos, y lo dice en los que lo son: CS2, VALORANT, Fortnite, Apex…).
  **Ritmo**: *automático* (el recomendado o el calibrado para tu PC) o *elegido
  por ti*, que se respeta aunque cambies de monitor o de modo. **Calibrar**,
  con los pasos explicados antes de empezar: propone un ritmo (de tal a cual y por
  qué) y hasta que aceptas no cambia nada, salvo en un juego sin frame pacer: a ése se
  lo pone antes de medir, y la pregunta lo dice. Después, **Verificar (45 s)**, ese día u
  otro. Sin NVIDIA ni RivaTuner, un botón
  para instalar RivaTuner. **Modo prudente**: sólo el límite de FPS, sin tocar
  la sincronización vertical ni la cola de fotogramas, para un juego que se
  porta mal con lo demás.
- **¿Por qué este número?**: el cálculo del ritmo automático, a un clic bajo el
  ritmo (en la consola, debajo del ritmo en la información del juego). **Pides
  178 · efectivo ~171 (limita: Reflex con G-SYNC)**: lo que de verdad llega al
  juego, mirando lo que Win Juicer sabe leer: el perfil del propio NVIDIA para
  el juego, un límite en el perfil de NVIDIA o de RivaTuner (abierto), el
  global de RivaTuner o del panel, el límite propio del juego (Unreal), Reflex
  con G-SYNC (sólo con la V-Sync forzada, no en modo prudente) y el tope del
  VRR (que avisa, no recorta). Lo que no puede leer, no lo adivina.
- **Qué se ha puesto**, en palabras normales, después de aplicar: el límite y
  con qué motor, fotogramas pre-renderizados, V-Sync, lo que se deja porque
  NVIDIA ya lo fija, el modo prudente, lo que espera a que cierres el juego y
  cómo se deshace. En la ventana, en el mensaje y en la página; en la consola,
  tras `-LimitarFps` y en la información del juego.
- **Primera visita**: una explicación corta y descartable (qué es VRR y qué hace
  el frame pacer); se recuerda en `interfaz.json`.
- **Más rendimiento**: la gráfica potente (con dos gráficas) y prioridad por
  encima de lo normal (no «alta»: con prioridad alta, un juego que ocupa un
  núcleo entero deja sin turno al sonido, al ratón y a sus propios hilos, y el
  equipo se puede congelar).
- **Medir y calibrar**: tu última medida con su gráfica de frametimes, y los botones
  para medir este juego en concreto y calibrarlo, con la misma duración a elegir (60, 90
  o 120 segundos) y cómo empezar: con una tecla dentro del juego o con una cuenta atrás.
  **Guardar los datos de esta medida…** copia los tiempos de cada fotograma en un CSV, para
  una hoja de cálculo o para quien te ayude.
- **Cómo ha ido este juego**: con dos medidas o más, una gráfica de los FPS de media y
  del 1 % bajo, con una marca donde cambió el driver de la gráfica y, huecas, las medidas
  que no se pueden comparar (otro ritmo, otra pantalla, con batería…). Debajo, lo mismo
  por escrito. Sólo dice que los FPS han
  cambiado desde un driver con tres medidas comparables o más a cada lado y si no se
  pisan; y dice «desde», no «por»: también puede haber cambiado el propio juego.
- **Calibración**: cuántos días hace y a cuántos FPS («calibrado hace 12 días a
  141 FPS»); pasados 30 días, o si ha cambiado el driver de la gráfica, la
  gráfica, la versión del juego o la de Windows desde que se calibró, una pista
  apagada: «ha cambiado el driver de la gráfica desde que se calibró: juega una partida y
  vuelve a calibrar» (o «puede haber cambiado (parche, ajustes)»). Al lado, «Sin verificar»
  o la fecha en que se verificó. También en la lista
  de juegos y en el menú del frame pacer de la consola.
- **No es un juego: ocultar**, para una herramienta o un benchmark que Win Juicer
  ha tomado por juego. Lo saca de la galería y de «Optimizar todos» (y de la
  optimización automática); no borra nada ni toca lo que ya tuviera puesto. En
  la galería, «Mostrar ocultos (N)» los vuelve a enseñar y, en su página,
  «Volver a mostrar». Se recuerda en `juegos.json`. En la consola, **H** (ocultar),
  **M** (mostrar) y **O** (ver los ocultos) en la lista de juegos.
- **Dentro del juego**: los consejos de abajo.

Cada cambio en la página se aplica al momento y se deshace como todo lo demás.

**Que un juego no se congele ni se cierre por optimizarlo.**
- **Nunca con el juego abierto.** El driver le pasa los valores nuevos a un
  juego en marcha al momento, y cambiarle la sincronización vertical o la
  cola de fotogramas en plena partida puede congelarlo o cerrarlo. Si el juego
  está abierto (también al calibrar, que se hace jugando), el cambio espera:
  la galería lo marca «→ al cerrarlo» y se aplica al cerrarlo, si la ventana de Win
  Juicer sigue abierta. Si no, la próxima vez que la abras, o al iniciar sesión si tienes
  marcado «Optimizar automáticamente los juegos que instale».
- **Lo que NVIDIA pone para cada juego, se queda.** Si el perfil del driver de
  un juego trae su propio valor de sincronización vertical o de cola de
  fotogramas, es porque ese juego lo necesita: Win Juicer no lo sobrescribe.
  Y si NVIDIA limita un juego a ciertos FPS porque por encima falla (física,
  temporizadores), el frame pacer no pasa de ahí.
- **Una receta más prudente.** Ya no pone «Preferir rendimiento máximo»: tenía
  la gráfica a tope incluso en menús y pantallas de carga, justo donde cede un
  overclock o un undervolt al límite o la refrigeración de un portátil. Lo que
  ya estaba aplicado de versiones anteriores se pone al día solo, una vez.
- **Si un juego empieza a fallar después de optimizarlo**, Win Juicer lo ve en
  el registro de Windows (un cierre con error o un cuelgue que Windows tuvo
  que cerrar). Mira también los 30 días de antes de optimizarlo: si falla en las dos
  primeras semanas y antes no le pasaba, le quita sus cambios por si eran la
  causa, lo marca «⚠ protegido» y te lo explica. «Optimizar todos» y el
  mantenimiento automático lo dejan en paz; si lo vuelves a optimizar desde su
  página, es en modo prudente. Si ya fallaba antes, o llevaba semanas bien, sólo te
  avisa: entonces no parece cosa de Win Juicer (y si ahora falla más a menudo, te
  propone el modo prudente). Y sólo dice que antes no fallaba si el
  registro de Windows llega tan atrás.
- **Con RivaTuner** el ritmo se marca a través de su enganche al juego (el
  mismo de su contador de FPS), y un antitrampas puede tomarlo por un truco.
  Win Juicer lo busca en la carpeta del juego, en la de su `.exe` y por el nombre:
  Easy Anti-Cheat, BattlEye, EA Javelin, nProtect GameGuard, XIGNCODE3, Tencent ACE,
  NetEase, mhyprot (HoYoverse), Ricochet (Call of Duty), Hyperion (Roblox), Riot
  Vanguard y FACEIT (con CS2). Alguno se le puede escapar. Con un antitrampas y
  RivaTuner como motor, **no pone el frame pacer**, tampoco a mano, al calibrar ni al
  cambiar de motor, y dice por qué. Si ya estaba puesto, avisa y no lo quita. El driver
  de NVIDIA, que no se inyecta, sigue como siempre. Quien quiera RivaTuner igualmente
  puede pedirlo con `-LimitarFps`.
- Si sospechas de las «Optimizaciones para juegos en ventana» (de Ajustes),
  Windows deja quitarlas para un solo juego: Configuración > Sistema >
  Pantalla > Gráficos, el juego, Opciones.

**Dentro del juego**, en su página: lo que hay que poner en las opciones del
juego, que Win Juicer no puede cambiar desde fuera, para tu gráfica, tu
monitor y cómo lo usas:
- **Latencia:** NVIDIA Reflex («Activado + Boost» si tu medida dice que limita
  el procesador; también lo ofrece si la carpeta del juego trae sus archivos),
  AMD Anti-Lag 2 en los juegos que lo traen (CS2, Dota 2, VALORANT y Ghost of
  Tsushima, entre otros) o Radeon Anti-Lag del panel en los demás.
- **Sincronización vertical y limitador del juego:** qué hacer según uses VRR,
  ELMB u otro estroboscopio, o frecuencia fija, para no sumar dos colas ni dos
  limitadores.
- **Si lo mediste**, qué bajar: lo que carga el procesador (distancia de
  visión, multitudes, físicas) o la gráfica (DLSS/FSR/XeSS, sombras, reflejos).
- **Juegos conocidos:** sabe cuáles de los más jugados tienen Reflex o Anti-Lag
  2 (CS2, VALORANT, Fortnite, Apex, Overwatch 2, Call of Duty, Rainbow Six
  Siege, Marvel Rivals, THE FINALS, Cyberpunk 2077…) y lo particular de
  algunos, como que Elden Ring no pasa de 60 FPS. A los demás les da lo general.

**Optimizar automáticamente los juegos que instale** (casilla en la pestaña, o
`-MantenerJuegos Activar`): al iniciar sesión, sin abrir Win Juicer, optimiza
los juegos que hayas instalado desde la última vez y recalcula el frame pacer si
ha cambiado el monitor, sus Hz o cómo lo usas, y te avisa con una
notificación. Escribir los perfiles del driver de NVIDIA requiere permisos de
administrador. Por eso Win Juicer se copia a `Program Files`, donde sólo un
administrador puede cambiarlo, y la tarea ejecuta esa copia, que se actualiza
cada vez que abres una versión nueva (abrir por error una más antigua no la cambia). La tarea corre sin ventana (`conhost --headless`; la de versiones anteriores se corrige sola). Al desmarcarlo se quitan la tarea y la
copia; si está activada la protección contra contenido adulto, la copia se queda, porque
también es la suya.

En el menú de texto, Juegos (7): «Tus juegos» es la opción 1 y «Optimizar solos los
juegos nuevos», la 7. Desde la línea de órdenes,
`-Juegos` para listarlos y `-OptimizarJuegos` para optimizarlos todos.

### Medir FPS y frametimes

La única forma de saber si un ajuste da FPS es medir la misma escena antes y
después. Win Juicer lo hace con [PresentMon](https://github.com/GameTechDev/PresentMon),
la herramienta de Intel que usan las reviews y CapFrameX: se descarga de su
release de GitHub la primera vez y, cada vez antes de ejecutarlo, se comprueba
que lleva la firma de Intel.

Eliges tu escena más exigente y habitual (no un menú), sin Alt-Tab durante toda la medida.
Pulsas «Medir», vuelves al juego sin prisa y, en tu escena, pulsas **Ctrl+Mayús+F10**: un
pitido al empezar y dos al terminar, con una notificación. Dura lo que elijas, de 30 a 120
segundos. Pulsarla otra vez mientras mide la cancela sin guardar nada, igual que **Cancelar**.
Si algo no sale como pediste suenan tres pitidos, y una notificación dice por qué: no la has
pulsado en 5 minutos, o el juego no estaba abierto o se ha cerrado, y entonces no se mide; o la
usa otro programa, y se mide con una cuenta atrás de 20 segundos. Esa cuenta, con los mismos
pitidos al empezar y al acabar, sirve también si el juego no deja pasar la tecla, y la puedes
elegir tú (en la línea de órdenes, siempre una de 10). La tecla sólo está ocupada mientras espera
o mide.

Antes de medir avisa si han cambiado el juego o el driver desde la última vez: las primeras
partidas pueden dar tirones mientras el juego prepara otra vez sus sombreadores. Y si el juego
trae su propia prueba de rendimiento (hoy sabe de las de Marvel Rivals y Cyberpunk 2077), te
propone usarla: repite siempre la misma escena.

Al acabar dice:

- **Media, 1 % bajo y 0,1 % bajo** (los FPS del 1 % y el 0,1 % de fotogramas
  más lentos: lo que se siente como tirón), el frametime mediano y los
  **tirones por minuto**. Si no hay tirones pero el ritmo varía, lo dice así. Con cuatro
  tirones o más, también si vinieron de la gráfica o del lado del procesador, y qué probar.
- **La latencia**: del inicio de cada fotograma a la pantalla y, cuando
  tocas el ratón o el teclado, de ahí a la pantalla (la mediana; PresentMon la
  mide por software, sin hardware aparte). Con diez clics o más, cuánto tarda un clic en
  verse. Es lo que tarda el PC: no cuenta el ratón ni el monitor. En los juegos en los que el
  límite espera al principio del fotograma (Reflex o el del propio juego) no da la latencia
  desde el inicio del fotograma, porque incluiría esa espera.
- **Qué limita**: si la gráfica va al máximo (para más FPS, calidad o
  DLSS/FSR/XeSS: ningún ajuste de Windows sube eso) o si **el procesador es el
  límite** y la gráfica espera (bajar gráficos no sirve; sí cerrar lo que gaste
  CPU, la RAM con XMP, el plan de energía y el frame pacer). Con un límite de
  FPS puesto la gráfica descansa parte de cada fotograma, y eso no es culpa del
  procesador: si el más ocupado de los dos no llega al 85 % del tiempo de un fotograma
  en más de uno de cada veinte, sale «limitado por el ritmo, hay margen», y los consejos
  del juego no recomiendan «Boost» de Reflex ni bajar nada. Tampoco se culpa al
  procesador si el juego llega a su límite. Con Reflex o con el límite del propio juego, la
  espera cuenta como trabajo del procesador: si tu media está clavada en un límite conocido y
  la gráfica va sobrada, dice que te limita el ritmo, Reflex o el juego, no el procesador.
  Cuánto margen le queda a él no se puede saber en ese caso, y así lo dice.
- **Qué gastaba CPU en segundo plano** mientras jugabas: navegador, lanzadores,
  Defender o Windows Update trabajando justo entonces. Suma todos los procesos de un
  mismo programa («chrome (20 procesos)»). Se guarda con la medida.
- **Cómo llega la imagen a la pantalla**: directa (Independent Flip), compuesta
  por el escritorio (un fotograma más de latencia) o copiada con el modelo
  antiguo (lo arregla la pantalla completa o, en Windows 11 y con DirectX 10 y 11,
  «Optimizaciones para juegos en ventana»).
- **Si el juego está usando la gráfica integrada** teniendo otra más potente, y si
  mediste **con la batería**: esa medida no dice de lo que es capaz tu portátil, y no se
  usa para recomendar un ritmo.
- **La generación de fotogramas**: la de AMD (AFMF) y la de Intel (XeSS) las detecta, y
  distingue los FPS que calcula el juego de los que se ven en pantalla. Las de DLSS y
  FSR no se distinguen de un fotograma normal: si el juego trae sus archivos, lo avisa.
- Si pasas de los Hz de tu pantalla, la sincronización vertical y, con NVIDIA, la
  temperatura, si la gráfica bajó de frecuencia
  (se pregunta cada segundo a `nvidia-smi` por la temperatura, el uso, el reloj,
  la memoria usada, la potencia y por qué se frenan los relojes; los campos que
  la tarjeta no da, «[N/A]», se ignoran). También la **VRAM llena** (95 % o más: las
  texturas pasan a la RAM y vienen los tirones), con cualquier tarjeta que lo diga. Con
  VRR en uso, avisa si el juego pasa por el escritorio (puede que el VRR no actúe: ponlo
  en pantalla completa exclusiva o activa G-SYNC también para ventanas) o si la V-Sync del
  propio juego está activa por debajo de los Hz (desactívala).
- **Qué juego ha medido.** Mide el juego que tiene la ventana delante, aunque haya un
  vídeo en la otra pantalla; si no está claro, el que ya conoce de tu lista de juegos. Si
  no es ninguno de los dos, te enseña lo que ha visto, te pregunta si es tu juego y **no
  guarda** la medida. Si un programa presenta fotogramas por más de un sitio (un
  overlay, un vídeo de carga), cuenta el que más fotogramas presentó, no la suma. Si saliste
  del juego más de un 10 % de la medida, o jugaste en una pantalla que no es la principal (usa
  los Hz de ésa), lo dice, y esa medida no sirve para recomendar un ritmo ni para calibrar.
- **Comparado con la medida anterior del mismo juego**: así ves si el último
  cambio dio FPS o sólo lo parecía. Sólo dice si vas mejor o peor cuando las dos se
  hicieron igual: el mismo límite de FPS, la misma pantalla y los mismos Hz, enchufado
  y sin la gráfica frenada. Si no, enseña los números y explica qué ha cambiado. También
  compara el ritmo (qué parte de los fotogramas cae en su sitio y cuánto cambia uno del
  siguiente), la latencia y la cola delante de la gráfica. Una sola medida puede variar por
  casualidad: repite la misma escena dos o tres veces.
- **Si el frame pacer te ayuda en ese juego**: mide la misma escena dos veces con él y dos sin
  él, y te dirá si va mejor, igual o peor. Con menos medidas te enseña las cifras y dice cuáles
  faltan: una sola puede ser casualidad. Compara los tirones por minuto (varios fotogramas largos
  seguidos cuentan como uno) y lo que tarda en verse un clic, si hay 30 clics o más en cada
  medida. Los límites para decir mejor o peor los hemos elegido nosotros.
- **Con qué se midió**, guardado en cada medida (las últimas 20 de cada juego):
  el límite que tenía, el motor, los Hz y el modo del monitor, la prioridad, el
  driver de la gráfica, la versión de PresentMon, si la gráfica se frenó o
  llegó a 85 °C, la VRAM y qué gastaba procesador. El ritmo recomendado sólo
  usa medidas de esta misma pantalla y modo, de menos de 60 días, enchufado y sin la
  gráfica frenada.
- **La gráfica de frametimes** de toda la medida, con el objetivo del frame
  pacer como línea discontinua (en la consola, una línea de barras). Cada
  punto es el fotograma más lento de su tramo, para que ningún pico se pierda.
- **Si el juego tiene frame pacer, cómo de bien lo cumple** (ver abajo); si
  no, el ritmo que le conviene.

### Frame pacer

Un ritmo de fotogramas por juego, por frametime, pensado para frametimes
planos **sin sumar latencia**, que se aplica solo cada vez que abres el juego,
con Win Juicer cerrado:

- **Dónde**: con NVIDIA, en el limitador del propio driver («Velocidad máxima
  de fotogramas»), en el perfil de ese `.exe`, por NVAPI, la API oficial de
  NVIDIA (identificadores y estructuras de su `nvapi.h`). No se inyecta nada en
  el juego: los anti-trampas no tienen nada que objetar. Sin NVIDIA, en el
  perfil de ese juego de RivaTuner Statistics Server, que sólo actúa mientras está
  abierto.
- **Según tu monitor y cómo lo usas.** El monitor no dice si tienes ELMB,
  DyAc o similar encendido, así que lo eliges una vez por monitor en «Cómo usas
  tu monitor» (o con `-ModoMonitor`): Automático, Frecuencia variable,
  Estroboscopio sin VRR, Estroboscopio con VRR (ELMB Sync, Aim Stabilizer
  Sync) o Frecuencia fija. «Recalcular los ritmos» los vuelve a poner con el
  modo nuevo. Si tu monitor es OLED y su nombre no lo delata (se reconocen
  muchas familias: PG32UCDM, AW3225QF, 27GR95QE, G80SD, MAG 271QPX…), dilo en
  «Tu monitor es OLED», debajo de «Cómo usas tu monitor», con `-PantallaOled Si|No|Auto` o en
  el menú del frame pacer de la consola: se guarda en `monitores.json` y manda sobre
  el nombre. Cambia los consejos sobre el monitor, no el ritmo.
- **Cuánto**, como objetivo de frametime:
  - con frecuencia variable (con o sin estroboscopio), **Hz − Hz²/3600**, la
    cifra que usa NVIDIA Reflex (138 a 144 Hz, 157 a 165 Hz, 171 a 180 Hz, 224
    a 240 Hz): siempre dentro del rango VRR;
  - **con estroboscopio sin VRR** (por ejemplo ELMB a 180 Hz), **exactamente
    los Hz**, con la sincronización vertical (con NVIDIA la fuerza Win Juicer; con otra
    gráfica la activas tú en su panel): cada destello necesita un
    fotograma nuevo, los cortes con estrobo se ven el doble, y como el juego no
    produce más fotogramas de los que la pantalla enseña no se forma cola. Nunca
    por debajo: repetiría fotogramas, y el estrobo los convierte en saltos. Si
    tus medidas dicen que un juego no llega a los Hz, te propone la frecuencia
    más alta de tu monitor que sí sostiene (para usar el estrobo ahí) o VRR
    para ese juego;
  - a frecuencia fija, los Hz;
  - y fuera del estroboscopio sin VRR, si mediste el juego y sus frametimes
    oscilan, **lo que sostiene el 90 % del tiempo**: un ritmo constante se nota
    más fluido que una media más alta con tirones.
- **El tope de Reflex.** En un juego con NVIDIA Reflex activado y G-SYNC con
  la sincronización vertical (la que Win Juicer fuerza en el driver con VRR),
  el propio juego se limita a Hz − Hz²/3600 (180 Hz a 171, 144 a 138, 240 a
  224) y manda el límite más bajo, así que un ritmo escrito a mano por encima
  de esa cifra y sin pasar de los Hz (por ejemplo 178 FPS a 180 Hz) no se
  alcanza nunca (Marvel Rivals con 178 a 180 Hz se queda en 171). Win Juicer
  lo aplica igualmente, y lo dice al aplicarlo (ventana y consola), en la
  página del juego y en los consejos de la consola. Para pasar de ahí habría
  que apagar Reflex en el juego, y se pierde latencia. Cómo sabe que un juego
  tiene Reflex, por tres caminos que se suman:
  - **La tabla** de juegos conocidos (CS2, VALORANT, Fortnite, Apex, Marvel
    Rivals…).
  - **Los archivos de su carpeta.** Mira, sólo por nombre y sin abrir nada
    (hasta tres niveles de la carpeta del juego, la del `.exe` y un máximo de
    archivos), si están `sl.reflex.dll` o `NvLowLatencyVk.dll` (Reflex),
    `nvngx_dlssg.dll` o `sl.dlss_g.dll` (DLSS Frame Generation, que fuerza
    Reflex) y `ffx_frameinterpolation*` (FSR 3). Lo recuerda por juego en
    `juegos.json` junto con la fecha de la carpeta, y lo vuelve a mirar si
    cambia (o pasados 30 días). Que estén los archivos dice que el juego
    **puede**; que lo tengas activado lo decides tú en sus opciones. Y que no
    estén no prueba nada: hay juegos que lo traen integrado.
  - **La medida.** Si mides un juego y su media cae justo en esa cifra (con
    margen de 1,5 FPS), con fotogramas parejos, la gráfica y el procesador
    sobrados y un ritmo mayor puesto, dice que lo limita Reflex o el modo de
    baja latencia «Ultra» con G-SYNC, no tu PC, y propone poner el ritmo en
    esa cifra. **Calibrar** no baja el ritmo en ese caso ni borra el que
    elegiste. Si en cambio la media queda por debajo del ritmo, pareja y con
    margen, pero no coincide con esa cifra, dice que algo externo limita y
    nombra los sospechosos habituales según tu gráfica: el límite del propio
    juego, Radeon Chill o Frame Rate Target Control en AMD, un límite del
    panel de NVIDIA o de RivaTuner, la V-Sync contra otra pantalla. Es lo que
    muestra la medida; Win Juicer no puede saber cuál de ellos es.
- **El límite del propio juego (Unreal).** En los juegos de Unreal Engine
  (`*-Win64-Shipping.exe`, como Marvel Rivals) lee, sin cambiar nada, su
  `GameUserSettings.ini` en `%LOCALAPPDATA%\<proyecto>\Saved\Config\Windows`
  (también `WindowsNoEditor` y `WinGDK`): `FrameRateLimit` y `bUseVSync`. Si el
  juego tiene su propio límite, la página del juego avisa («el juego tiene su
  propio límite a 144 FPS: con el de Win Juicer a 171 manda el menor») y
  sugiere dejarlo en ilimitado; si ya lo está, lo confirma. Si no encuentra el
  archivo, no dice nada.
- **La latencia**: un límite que el juego alcanza deja la gráfica por debajo
  del 100 %, así que no se forma cola de fotogramas, que es de donde sale la
  latencia. Con NVIDIA el perfil del juego recibe además la receta de baja
  latencia: fotogramas pre-renderizados a 1 («Modo de baja latencia:
  activado», para DirectX 9 y 11; en juegos con **Reflex** manda Reflex, y el límite se
  aplica a través de él) y, con G-SYNC, la sincronización vertical forzada, que con el
  límite por debajo de los Hz no llega a actuar más que para tapar un corte en
  un pico (con estroboscopio sin VRR, para que cada destello tenga su
  fotograma). Lo que el perfil de NVIDIA de ese juego ya trae se respeta, y no
  se fuerza «Preferir rendimiento máximo». Win Juicer no lee ni cambia el modo
  «Ultra»: su identificador no es público. Lo que sí hace es detectar su tope
  al medir (ver «El tope de Reflex»), porque con G-SYNC y V-Sync se comporta
  como Reflex. La sincronización vertical del perfil siempre queda en uno de tres
  estados (forzada, desactivada o la del juego), así que cambiar de modo o de
  prioridad nunca deja puesta la del anterior. Un ritmo por encima de los Hz
  (escrito a mano o calibrado) nunca la fuerza: haría esperar cada fotograma
  al siguiente refresco. Si tienes G-SYNC apagado sólo para un juego, en él la
  sincronización vertical se queda como la tenga el juego, porque forzarla a frecuencia fija
  repetiría fotogramas; Win Juicer lee ese ajuste y nunca lo cambia.
- **¿Está actuando G-SYNC?** NVIDIA trae un indicador en pantalla, y los consejos de cada
  juego dicen dónde encenderlo. En otras marcas, muchos monitores enseñan los Hz del momento
  en su menú: si suben y bajan con los FPS, la frecuencia variable funciona.
- **Cómo de bien lo cumple.** Al medir un juego con frame pacer, la medida dice
  qué parte de los fotogramas cae en su sitio (a ±4 % del frametime mediano), cuánto
  cambia el frametime de un fotograma al siguiente, el error de animación de
  PresentMon (lo que el movimiento se desvía del tiempo real) y cuánto
  trabajaron de verdad el procesador y la gráfica en cada fotograma, que es el
  margen que queda. Si va por encima del objetivo, avisa de que el frame pacer
  no está actuando (RivaTuner cerrado, otro `.exe`).
- **La latencia, primero.** Un ritmo sólo baja la latencia si la gráfica no
  va al límite: si va, los fotogramas esperan en cola delante de ella, y esa
  cola es latencia pura. La medida lo ve directamente: cuánto espera cada
  fotograma entre que el procesador lo termina y la gráfica empieza con él
  (`GPULatency` − `CPUBusy` de PresentMon), y cuánto trabaja la gráfica de
  cada frametime. Si hay cola, lo dice, con la latencia de entrada a pantalla,
  y propone Reflex o Anti-Lag 2 si el juego los tiene (vacían la cola sin
  bajar el ritmo) o el «Modo de baja latencia: Ultra» del panel de NVIDIA
  para ese juego. Win Juicer no lo pone solo: ese ajuste no tiene un
  identificador público.
- **Calibrar** (un juego de la lista, o `-CalibrarJuego`): lo mide 60, 90 o 120
  segundos (a elegir) con su ritmo y **te propone** el que sostiene de verdad: de
  tal a cual, y por qué. No cambia nada hasta que aceptas (en la ventana, un
  cuadro con Aplicar o Descartar; en la consola, S/N; con `-CalibrarJuego`,
  sólo con `-Si`, y si no, pregunta, y sin respuesta no cambia nada). Un ritmo que elegiste
  tú no se cambia sin decírtelo antes, y con `-Si` no se cambia. Antes de
  empezar dice cómo hacerlo: tu escena más exigente y habitual (no un menú), sin
  Alt-Tab, durante toda la medida. Si el 5 % más lento de
  los fotogramas no llega, lo baja a ese ritmo menos un 3 % de margen, sin salir
  nunca del rango VRR. Si no sostiene ni el más bajo que propone (30 FPS, o 3 por encima del
  mínimo de tu VRR), lo dice y te aconseja bajar la calidad gráfica, en vez de darlo por bueno.
  Si lo sostiene pero con cola delante de la gráfica, lo baja **por latencia**
  hasta dejarle a la gráfica un 12 % de cada fotograma: menos fotogramas,
  pero cada uno llega antes a la pantalla. A frecuencia fija sin VRR ni
  sincronización vertical, cada fotograma de más es menos latencia, así que
  si sobra margen lo sube a un múltiplo de los Hz (2, 3 o 4 veces, para que
  los cortes de imagen se queden quietos).
  Si sobra trabajo de procesador y gráfica para bastante más, lo sube (hasta
  el máximo de tu monitor, dejando un 15 % de margen para los picos). Con
  estroboscopio sin VRR no baja nunca: te dice a qué frecuencia bajar el
  monitor.
  Si lo que deja al juego por debajo de su ritmo es NVIDIA Reflex o el límite del propio
  juego, lo dice y el ritmo no se toca: no es tu PC. Un límite así espera al principio de cada
  fotograma: los fotogramas varían un poco entre sí y la media se cumple, y eso se da por
  bueno, también si la gráfica va justa en algunos. En esos juegos el trabajo del procesador no se
  puede medir: si propone subir, es una prueba que hay que verificar.
  Si el juego ya estaba abierto y sin su ritmo, esa medida sin límite también sirve: o te dice
  que tu PC da para él, y se pone al cerrar el juego (o la próxima vez que abras Win Juicer), o te
  propone uno más bajo, dicho como cálculo, para verificarlo después.
  La calibración se recuerda por juego mientras el monitor, sus Hz y cómo lo usas
  sigan iguales; «Olvidar calibraciones» vuelve al ritmo recomendado. «Calibrado
  hace N días» sólo sale cuando esa calibración es la que manda ahora (mismo
  monitor y modo, y sin un ritmo tuyo por encima); si es de otro monitor o
  modo, lo dice así. Cada monitor (su firma: Hz, modo y monitor) tiene su
  calibración, y volver a uno encuentra la suya (se guardan las cuatro más
  recientes por juego); cambiar la prioridad del juego las borra. Con cada una se
  guarda con qué PC se hizo (la gráfica, su driver, la versión del juego, que sale
  del `buildid` de Steam o, si no, de la versión del `.exe`, y la de Windows): si
  alguna cambia, o pasan 30 días, sugiere repetirla.
- **Calibrar no se fía de cualquier medida.** No cambia nada, y dice «parece un
  menú o una pantalla de carga: repite en partida», si el procesador y la
  gráfica trabajaron menos del 25 % del fotograma y menos de 2 ms, o si la media
  fue menos del 55 % de la medida anterior de ese juego (que no estuviera por
  encima del límite). Un múltiplo de los Hz de la prioridad *Latencia* nunca pasa
  de 1,1 veces lo mejor que se vio de ese juego sin límite. Y no baja el ritmo,
  sino que dice «repite la medida: …», si la gráfica se frenó, llegó a 85 °C o
  algo (Defender, un navegador) gastaba el 12 % del procesador o más: bajarlo
  por eso sería bajarlo sin motivo. Tampoco si saliste del juego durante la medida o jugaste
  en una pantalla que no es la principal. Y si desde la última medida han cambiado el driver o
  el juego, una propuesta de bajar te avisa de que repitas antes de aceptar: puede ser por los
  sombreadores.
- **Verificar (45 s).** Después de aplicar una propuesta, mide el juego otros 45
  segundos con el ritmo ya puesto (el juego tiene que haber arrancado con él: si
  estaba abierto, ciérralo y ábrelo; con la consola, la letra V; en la ventana, el
  botón que aparece junto a Calibrar). Puedes hacerlo otro día: se recuerda dos semanas,
  aunque cierres Win Juicer. Si te quedas en una subida sin verificar, lo dice. Si una bajada
  aún no llega, propone bajar otro poco, y se acepta igual. Una subida sólo se queda si la media coincide con
  el ritmo nuevo en un 3 % y se sostiene: si no, se vuelve al ritmo de antes (o
  baja a medias, si hasta ahí llegaba). Si es Reflex quien lo deja por debajo, se da por
  verificada: volver atrás no cambiaría nada.
- **Un VRR que no llega a los Hz.** Si el monitor va a 165 Hz pero su rango VRR
  termina en 144, por encima de 144 el VRR se apaga: el ritmo se calcula con los
  144 (138 FPS) y lo dice («tu pantalla va a 165 Hz pero su VRR llega a 144»),
  también en la página del monitor. Calibrar nunca sube por encima.
- **Prioridad por juego: fluidez o latencia mínima.** Con fluidez (la de
  siempre), el ritmo más estable dentro de lo que el monitor enseña entero.
  Con **latencia**, pensada para competitivos: igual hasta que lo calibras;
  entonces, si el juego da para el doble de los Hz o más, sube a ese múltiplo
  (hasta 1000 FPS) con la sincronización vertical desactivada en su perfil:
  cada fotograma llega antes a la pantalla, a cambio de cortes de imagen, que
  a esos FPS apenas se ven. También con estroboscopio. Se elige en Juegos >
  Frame pacer junto al juego, en la consola (opción P) o con `-Prioridad`.
- **Generación de fotogramas**: si la medida la detecta (la de AMD, AFMF, y la de
  Intel, XeSS), calibrar no sube ni baja el ritmo por la cola o el margen, que con
  fotogramas generados no se pueden leer bien; sólo lo baja si no se cumple. Con
  RivaTuner como motor avisa: se pelea con la generación y da tirones. Si la
  carpeta del juego trae sus archivos (ver «El tope de Reflex»), lo avisa
  **antes** de medir (en la confirmación de la ventana, en la página del juego
  y en la consola), y los consejos del juego recuerdan que el límite cuenta
  también los fotogramas generados: 171 FPS son unos 85 reales, y la
  generación de DLSS fuerza Reflex.
- **Un ritmo a menos de 3 FPS de los Hz.** Con VRR y la sincronización
  vertical forzada, un ritmo como 178 a 180 Hz puede hacer esperar fotogramas:
  al aplicarlo lo dice y propone el de Reflex (171) o menos.
- **Ritmos que se quedan atrás.** Si cambias de monitor, de modo o de Hz, o
  Win Juicer calcula el ritmo de otra manera, los juegos con ritmo automático
  pueden quedarse con el viejo (el mantenimiento al iniciar sesión sólo
  recalcula si está activado): el frame pacer lo avisa («tus juegos tienen 57
  FPS y para tus 180 Hz serían 171») y «Recalcular los ritmos» lo arregla. Los
  que elegiste tú no se tocan.
- **Límites que borra el driver.** Una instalación limpia del driver de
  NVIDIA, o reiniciar sus perfiles, se lleva los límites. El mantenimiento al iniciar
  sesión, si lo tienes activado, los vuelve a poner y lo apunta en el registro; en la
  ventana (tarjeta «Qué ha cambiado») y en `-Revisar` salen como «el
  driver borró el límite de N juegos», y `-Revisar -Si` o «Volver a
  aplicarlos» los restablece.
- **Otras pantallas, AMD y G-SYNC con módulo.** Con varias pantallas de
  distintos Hz o VRR, avisa de que el ritmo está calculado para la principal.
  Con AMD, recuerda que Radeon Chill y Frame Rate Target Control mandan si son
  más bajos. Con NVIDIA y un monitor que Windows ve como fijo (los G-SYNC con
  módulo no anuncian VRR), sugiere elegir «Frecuencia variable» en su modo.
- **Los Hz de verdad.** Windows dice 180 Hz, pero la pantalla suele ir a
  179,96. Win Juicer lee la fracción exacta (`QueryDisplayConfig`). Con
  estroboscopio y sincronización vertical eso importa: un ritmo de 180 es un
  pelo más rápido que la pantalla, la cola de la sincronización vertical se
  llena y vuelve un fotograma de latencia. RivaTuner admite décimas
  (`LimitDenominator`), así que con él el ritmo va 0,01 por debajo del
  refresco real («low-lag VSync»). El driver de NVIDIA sólo admite enteros, y
  Win Juicer te lo avisa.
- **Motor**: Automático (el driver si hay NVIDIA, si no RivaTuner), Driver de
  NVIDIA o RivaTuner (o `-MotorPacer`). Al cambiarlo, cada juego pasa al nuevo
  motor y se quita del anterior, y la receta de baja latencia sigue en su
  perfil de NVIDIA.
- **Un cambio en espera que falla** (el driver no contesta al cerrar el juego)
  no se pierde: vuelve a la lista con un contador de intentos, se avisa, y tras
  3 intentos se deja con un error visible y una línea en el registro.
- **Copia de los perfiles de NVIDIA.** Antes de la primera escritura de Win
  Juicer en el driver, copia `nvdrsdb*.bin` de `ProgramData\NVIDIA Corporation\Drs`
  a `respaldo-nvidia\<fecha>` (una sola vez; queda anotado en `frame-pacer.json`).
  Para volver: `-RestaurarPerfilesNvidia`, «N» en el menú del frame pacer de la
  consola o «Restaurar perfiles de NVIDIA…» en la ventana. Sustituye **todos** los
  ajustes de perfiles de NVIDIA por los de la copia, pide confirmación (con
  `-Si`, no) y hay que reiniciar el servicio del driver o, mejor, el equipo.
  `-Simular` lo rechaza.
- **Si NVAPI falla**, el mensaje sale en español («el driver de NVIDIA no
  responde: reinicia el equipo o actualiza el driver», «hace falta ejecutar Win
  Juicer como administrador…») con el código al final y el original en el
  registro. Un fallo de NVAPI se recuerda 30 segundos, no hasta cerrar Win
  Juicer.
- **Modo prudente por consola**: «T» en el menú del frame pacer o
  `-ModoPrudente Activar|Desactivar -Juego cs2.exe` (varios con comas). Ese menú
  también tiene «G» (ver un juego, y ofrece medirlo si nunca se midió).
- **Dos limitadores a la vez**: avisa si RivaTuner tiene un límite en su perfil
  Global o en el de un juego que ya tiene el ritmo del driver, si el panel de
  NVIDIA tiene un límite global, o si el motor es RivaTuner y no está abierto.
- **Lo que el panel de NVIDIA estropea**: si usas VRR y G-SYNC está
  desactivado, o activado sólo para pantalla completa (los juegos en ventana
  sin bordes se quedan sin él); y si la caché de sombreadores está
  desactivada o es muy pequeña, que da tirones que ningún ritmo arregla
  (identificadores del `NvApiDriverSettings.h` de NVIDIA).
- **RivaTuner abierto**: después de escribir un perfil, Win Juicer le pide que
  relea sus perfiles (`UpdateProfiles` de su propia `RTSSHooks64.dll`, desde
  RTSS 7.3.7), así el ritmo se aplica ya, sin reiniciarlo.
- Con RivaTuner, en su Setup: «Front edge sync» da la menor latencia y «Back
  edge sync» los frametimes más planos.
- Se deshace como todo lo demás, devolviendo el límite que tuviera el juego.
  Mide antes y después: la medida compara FPS, 1 % bajo y latencia.

### Ajuste fino: undervolt y overclock

Pestaña **Ajuste fino** (opción 14 de la consola). Para tu procesador y tu
gráfica concretos, dónde se hace, con qué valores empezar y cómo probarlo:

- **Procesador, en la BIOS.**
  - Ryzen 5000X3D (5700X3D, 5800X3D…): Curve Optimizer de -15 a -30, o un
    offset de -0,03 a -0,05 V.
  - 7000X3D: Curve Optimizer.
  - 9000X3D: Curve Optimizer más PBO y Boost Override.
  - Ryzen 5000/7000/9000: Curve Optimizer por núcleo y PBO.
  - Intel K de 12.ª a 14.ª: AC Load Line u offset, tras el microcódigo 0x12B
    en 13.ª y 14.ª.
  - Intel Core Ultra 200 K (Arrow Lake): guía prudente, con la BIOS al día y
    pasos pequeños de AC/DC Load Line u offset (10 mV) y prueba de estabilidad
    en cada uno.
  - La placa lo guarda y lo aplica en cada arranque, antes de Windows, sin
    ningún programa. Win Juicer no lo aplica desde Windows: las herramientas que
    lo hacen necesitan un driver de núcleo (WinRing0 y similares) que Microsoft
    Defender marca como vulnerable desde 2025 y que los anti-trampas vigilan.
- **Gráfica, en su herramienta**, con la receta de cada arquitectura:
  - RTX 50: frecuencia +200-300 y GDDR7.
  - RTX 40: curva a 0,95-1,00 V.
  - RTX 30: curva a 850-900 mV; la GDDR6X rinde menos, sin colgarse, si te
    pasas de memoria.
  - RTX 20/GTX 16, GTX 10, RX 9000/7000/6000/5000 e Intel Arc: cada una con
    su receta. Las tarjetas de estación de trabajo (RTX A, RTX Ada, RTX PRO,
    Quadro, Tesla) no tienen receta.
  - En un portátil (o una gráfica «Laptop», «Max-Q» o «Mobile») no se da la
    receta de sobremesa, sino una nota: sin tocar los límites de potencia,
    curva pequeña, que decida la temperatura y con la herramienta del fabricante.
  - Cómo hacer que se aplique en cada inicio: el perfil de Afterburner con
    «Aplicar overclock al iniciar el sistema», o AMD Software, que lo conserva
    salvo tras un cuelgue. La API pública de NVIDIA no permite fijar la curva de
    voltaje, así que Win Juicer no escribe un undervolt ni un overclock a ciegas.
- **Lo apuntas y lo vigila.** Escribes lo que aplicaste («Curve Optimizer
  -30», «curva 900 mV a 1900 MHz»). Win Juicer guarda también la versión de la
  BIOS y la velocidad de la RAM, y en cada inicio de sesión (una tarea como tu
  usuario, sin administrador) avisa con una notificación si:
  - una actualización de BIOS lo ha borrado;
  - la RAM ha vuelto a otra velocidad;
  - hay errores WHEA graves o corregidos (18, 19 y 47: los que delatan un
    undervolt o una RAM inestables; el resto de eventos de WHEA no cuentan) o
    cuelgues del driver de la gráfica desde entonces;
  - Afterburner ya no arranca con Windows.

Los valores son puntos de partida: cada chip es distinto. Pruébalos como dice
cada receta y mide los FPS antes y después con Juegos > Medir.
Las cifras de ganancia de las recetas («un 5-10 %») salen de reseñas y foros,
no de tu equipo, y así se dice («según reseñas»): lo que cuenta es lo que midas.
El «-0,04 V» de los Ryzen 5000X3D es un punto de partida típico, no tu valor.

### El monitor

El diagnóstico lee el EDID de cada monitor: marca y modelo, **FreeSync** (y su
rango, y si tiene LFC), **VRR de HDMI 2.1** y **HDR** con su brillo. Con eso:

- Los pasos exactos para tu gráfica: G-SYNC en el panel de NVIDIA con la
  sincronización vertical como se debe y Reflex en los juegos; FreeSync en AMD
  Software; Adaptive Sync en Intel. Y que lo actives también en el menú del
  monitor, que a menudo viene apagado.
- Si su rango no tiene LFC, por debajo de qué FPS vuelven los tirones.
- La tecnología anti-desenfoque de tu marca (**ELMB** en ASUS, **DyAc** en
  BenQ, **VRB** en Acer, **Aim Stabilizer** en Gigabyte…) y si te serviría:
  sólo si el juego no baja nunca de los Hz, según tus medidas. Esto no viaja en
  el EDID: Win Juicer no puede saber si tu modelo la tiene ni si está
  encendida, por eso le dices cómo usas el monitor. Si usas el estroboscopio,
  los consejos cambian: el ritmo exacto a los Hz, que suele funcionar sólo a
  ciertas frecuencias, el overdrive que va con él, y qué juegos de tus medidas
  no llegan a los Hz y a qué frecuencia bajar para ellos.
- El overdrive en su nivel intermedio, y si su HDR merece la pena o es de
  entrada.
- G-Sync con módulo no se distingue desde Windows; en NVIDIA un monitor
  FreeSync funciona como «G-Sync Compatible» y los pasos son los mismos.
- En la pantalla de un portátil no manda buscar opciones en un menú de monitor que no
  existe.

### Interfaz

| Ajuste | Nivel | Impacto |
|---|---|---|
| Sin apps promocionadas que Windows instala solo | Seguro | Bajo |
| Sin animaciones | Rendimiento | Bajo |
| Sin transparencias | Rendimiento | Bajo |
| Menú contextual clásico (sólo Windows 11; Windows 10 ya lo tiene) | Rendimiento | Bajo |
| Carpetas grandes al instante: sin detectar el tipo de cada carpeta | Rendimiento | Medio |
| Búsqueda de Inicio sin resultados de Bing ni «destacados de búsqueda» (en Windows 10 también `BingSearchEnabled` y `CortanaConsent`, los que usaban las versiones anteriores a 2004) | Rendimiento | Bajo |
| Sin Widgets (en Windows 10, sin «Noticias e intereses»: se refresca desde internet y gasta CPU, RAM y batería) | Rendimiento | Bajo |

### Privacidad

Poco rendimiento aquí, y se dice. Lo que compran es menos cosas ejecutándose y
llamando a casa por su cuenta.

| Ajuste | Nivel | Impacto |
|---|---|---|
| Sin historial de actividad (en Windows 10 se pierde la Línea de tiempo de Win+Tab) | Seguro | Bajo |
| Sin identificador de publicidad ni encuestas | Seguro | Bajo |
| Telemetría al mínimo y sin sus tareas (las de los picos de CompatTelRunner) | Rendimiento | Bajo |
| Sin apps sugeridas ni fichas de dispositivos (sobre todo para Windows Enterprise y Education; en Home y Pro lo hace «Sin apps promocionadas ni sugerencias») | Rendimiento | Bajo |
| Ubicación desactivada (en Windows 11, algunos programas dejan de ver la lista de redes wifi) | Rendimiento | Bajo |
| Copilot antiguo desactivado (Windows 11 22H2 y 23H2; en los demás es una app, y se quita en Debloat) | Rendimiento | Bajo |

### Segundo plano, disco y red

| Ajuste | Nivel | Impacto |
|---|---|---|
| Servicio de telemetría (DiagTrack) deshabilitado | Seguro; a la carta en Windows 10, porque puede impedir inscribirse en las actualizaciones extendidas (ESU) | Bajo |
| Apps de la Tienda sin segundo plano (no cambia los programas de escritorio) | Rendimiento | Bajo |
| Sin instantáneas de Recall (PC Copilot+); Windows borra para siempre las que hubiera | Rendimiento | Bajo |
| Uno o dos servicios que casi nadie usa, a manual | Rendimiento | Bajo |
| Cola de impresión desactivada, sólo si no hay impresoras | Rendimiento | Bajo |
| Edge sin procesos de fondo ni promociones (con una cuenta Microsoft en Edge, alguna puede seguir) | Rendimiento | Bajo |
| Chrome y Brave: cerrarlos del todo al cerrar la ventana | A la carta | Bajo |
| Sin nombres cortos 8.3 en NTFS | Rendimiento | Bajo |
| No registrar la fecha de último acceso en NTFS (Windows puede tenerlo ya: entonces no cambia nada) | Rendimiento | Bajo |
| Confirmar cada paquete TCP sin esperar, lo que llaman «desactivar Nagle» (sólo juegos TCP, como algunos MMO; sólo los adaptadores que hay al aplicarlo) | Rendimiento | Bajo |
| Sin indexado de búsqueda | Extremo | Bajo |
| Activar el Sensor de almacenamiento (sólo el interruptor general; a la carta) | A la carta | Bajo |

Los cuatro ajustes del wifi y del cable, también a la carta y de impacto bajo, están en
[Mi red](#ajustes-que-se-prueban).

### Actualizaciones

Siguen activas: lo que cambia es qué llega por ellas y cuándo.

| Ajuste | Nivel |
|---|---|
| No compartir actualizaciones con otros equipos | Seguro |
| Windows Update no instala drivers (no te cambia el de la gráfica; en Home puede no respetarse) | Rendimiento |
| Windows no reinicia solo entre las 8:00 y las 2:00 (no en Home: ahí se ponen a mano las horas activas) | Rendimiento |
| Versiones nuevas de Windows con un año de retraso (el «sólo seguridad» de WinUtil; no en Home) | Rendimiento |

### Seguridad: ganancias reales, costes reales

| Ajuste | Impacto |
|---|---|
| Desactivar la integridad de memoria (HVCI) | Alto |
| No arrancar el hipervisor (apaga VBS; rompe WSL 2, Hyper-V, Sandbox, Docker) | Medio |

Microsoft reconoce el coste de la integridad de memoria en juegos y propone
desactivarla a quien priorice jugar. Win Juicer lo ofrece, explica qué pierdes,
y no lo aplica sin que lo confirmes. Si BitLocker está activo, lo suspende
durante un reinicio antes de tocar la configuración de arranque, para que no te
pida la clave de recuperación.

### Preferencias y componentes (a la carta)

Interruptores en los dos sentidos: marcados, encendidos; desmarcados, lo
contrario, aunque ya estuviera así antes de Win Juicer. Casi todos actúan al momento; Bloq
Num, al volver a entrar, y las rutas largas, WSL, Sandbox y Hyper-V, al reiniciar. Lo que
no se ve hasta reiniciar el Explorador se reinicia de una vez, con un botón que sale abajo.
WSL, Sandbox y Hyper-V dicen lo que cuestan y preguntan antes de activarse, también en el
menú de texto, con `-Aplicar` y al importar una configuración (con `-Si`, no).

- **Preferencias:** tema oscuro, mostrar extensiones de archivo, mostrar
  archivos ocultos, Bloq Num al iniciar, «Finalizar tarea» en la barra de tareas,
  barra de tareas a la izquierda, pantallazo azul con detalles (útil con
  overclock), mensajes detallados al arrancar, rutas largas, el Explorador
  abriendo en «Este equipo», Alt+Tab sólo con ventanas (sin las pestañas de
  Edge) y sin «Galería» en el panel del Explorador.
- **Componentes de Windows:** .NET Framework 3.5 y DirectPlay (juegos antiguos),
  WSL, Sandbox y Hyper-V.

### Debloat

Las apps que vienen con Windows, sólo las que estén instaladas, en tres grupos:

- **Seguras de quitar:** Noticias, El Tiempo, Búsqueda de Bing, Centro
  de opiniones, Microsoft 365 Copilot (antes Office), Solitaire, Clipchamp, Power
  Automate, Películas y TV, Portal de realidad mixta y las promociones preinstaladas
  (Spotify, Netflix, Disney+, Prime Video, TikTok, Candy Crush). Son las que marca
  «Seleccionar las seguras».
- **Seguras, pero puede que para siempre:** Mapas, Cortana, Consejos, Contactos, 3D
  Builder, Visor 3D, Print 3D y Planes móviles. Microsoft las ha retirado o ya no las
  ofrece en la Tienda, así que puede que no se puedan reinstalar: no se marcan solas, y
  se avisa antes de quitarlas.
- **Opcionales:** Copilot, Outlook (nuevo), Teams, To Do, Enlace Móvil, Dispositivos
  móviles, Asistencia rápida, Notas rápidas, Grabadora, Reloj, Cámara, Reproductor
  multimedia, WhatsApp, Skype (Microsoft lo cerró), Obtener ayuda (en Windows 11 abre los
  solucionadores de problemas), Experiencias de Inicio (es lo que
  llena los Widgets) y Configuración avanzada de Windows (antes Dev Home).
- **Con cuidado:** la app Xbox, Xbox Game Bar y el proveedor de identidad de
  Xbox; y, si siguen en tu PC, **Paint 3D** (no es el Paint de siempre, que se
  queda, pero «Editar con Paint 3D» lo abre) y **Correo y Calendario**, que Microsoft
  también ha retirado. Antes de quitarlas explica cada una.

Si tu equipo usa una, sale marcada como **necesaria aquí**: Game Bar en un X3D
de dos CCD, la pila de Xbox si tienes juegos de Game Pass. La Tienda, la
Calculadora, Fotos o el Bloc de notas no se ofrecen.

Quitar una app la desinstala para todos los usuarios y **borra lo que guarda dentro**
(las notas de Notas rápidas, si no habías iniciado sesión en ella). **Deshacer la
reinstala desde Microsoft Store**, vacía y sólo en tu cuenta. Si la Tienda ya no la tiene,
lo dice y puedes sacarla de la lista de cosas por deshacer. OneDrive también se puede
desinstalar (lo que sólo está en la nube deja de verse en el PC), salvo que tus carpetas
vivan dentro de él: entonces Win Juicer se niega y dice por qué.

### Protección contra contenido adulto (opcional, y para siempre)

En **Empezar**, o en la consola (opción 15, o `-ProteccionAdultos Activar`).
Pensada también para quien quiere **dejar el porno**: bloquea ese contenido
**en todo el equipo**, en cualquier navegador, app o juego, y cierra los
atajos con los que se suele saltar un filtro en un mal momento. Nada filtra
dentro del PC: sólo la primera visita a cada web puede tardar un poco más.

Dos niveles; se puede subir de equilibrada a estricta, nunca bajar:

| | Equilibrada | Estricta (la recomendada si es para dejar el porno) |
|---|---|---|
| Filtro DNS | [CleanBrowsing](https://cleanbrowsing.org/filters/), filtro de adultos | CleanBrowsing, filtro familiar: además proxies, VPN y webs con contenido mixto, como Reddit |
| El DNS puede ir a | cualquiera menos los públicos sin filtro (Google, Cloudflare, Quad9, OpenDNS, AdGuard, NextDNS…) | sólo al filtro |
| YouTube | modo restringido moderado | estricto |
| Ventanas privadas y de invitado | siguen | no hay (Chrome, Edge, Brave y Firefox) |
| Proxy en el navegador y VPN de Brave y de Firefox | siguen | no |
| Buscadores sin búsqueda segura fija (Qwant y Mojeek) | siguen | no |
| Ventanas de Tor de Brave | no | no |

Si ya tenías la estricta de antes, Qwant y Mojeek se bloquean desde «Más sitios…».

**Antes de activarla** (o de subirla) mira si esta red deja usar el filtro, si sales a
internet por una VPN u otra conexión virtual, si parece que otro contesta en lugar del filtro y
si el PC parece de una empresa, y te lo dice. Si la red no deja usar el filtro, activarla ahí
podría dejarte sin webs: la consola y la línea de órdenes no siguen, y la ventana te lo advierte
y deja elegido «Ahora no».

En los dos niveles:

- **DNS filtrado** en cada adaptador físico, conectado o no, IPv4 e IPv6, con
  millones de dominios en listas que ellos mantienen al día. Si CleanBrowsing no
  responde, en unos 15 minutos como mucho pasa a Cloudflare para familias
  (1.1.1.3) hasta que vuelva: nunca un DNS sin filtro.
- **Cortafuegos de Windows**, para que cambiar el DNS no sirva de nada: seis
  reglas que bloquean el DNS que no debe salir (ver la tabla), el DNS cifrado
  por TLS y QUIC (puerto 853) y el DNS cifrado por HTTPS de los servidores
  públicos. Si el cortafuegos se apaga, vuelve a encenderse; si lo lleva otro
  programa (un antivirus con cortafuegos propio), se le deja: entonces sólo
  queda el filtro.
- **Navegadores**, por política: sin su DNS cifrado propio (preguntan al
  filtrado), con la búsqueda segura de Google y el modo restringido de
  YouTube, y en Edge la búsqueda segura estricta de Bing. En Firefox, su DNS
  cifrado queda apagado y bloqueado, y la búsqueda segura de Google y Bing la pone el filtro
  de CleanBrowsing, no una regla del navegador; en la equilibrada, el modo restringido de
  YouTube no se obliga ahí. Chrome, Edge y Brave no dejan apps en segundo plano al
  cerrarlos. En **Brave**, su buscador, Brave Search, funciona con su
  búsqueda segura obligatoria: el archivo hosts manda `search.brave.com` a las
  direcciones de `forcesafe.search.brave.com`, el mecanismo que Brave documenta
  para las redes, y la tarea las vuelve a consultar en cada revisión. Si nadie contesta,
  usa las últimas que supo o, si aún no supo ninguna, las que trae esta versión, que son
  también las de su búsqueda segura. Sus ventanas de Tor tampoco están. La búsqueda de Windows, en búsqueda segura
  estricta. Chrome y Edge dirán que los «administra tu organización»: son
  estas reglas. Los demás navegadores (Opera, Vivaldi…) no tienen reglas propias, aunque el DNS
  filtrado y el cortafuegos también les afectan: si tienes alguno, lo nombra.
- **Archivo hosts:** un bloque propio deja sin conexión la VPN que trae Opera y los
  servidores de DNS cifrado sin filtro más conocidos,
  y las líneas que se añadan después enviando un nombre a una dirección de
  internet (la forma de saltarse un filtro DNS) se convierten en comentario.
  Lo que ya había antes de activarla, y lo que apunta al propio PC o a la red
  local, se queda como estaba.
- **Webs bloqueadas para siempre:** X, Reddit o Tumblr con un botón (con los
  nombres de sus imágenes y vídeos), otras en «Más sitios…» y cualquiera escribiéndola o
  pegando su enlace. Si el enlace es de un resultado de Google, se bloquea la web a la que lleva.
  Chrome, Edge, Brave y Firefox cierran el sitio entero, con todas las direcciones que cuelgan
  de él, como los blogs de Tumblr; en los demás programas se bloquean el nombre y su `www`,
  en el archivo hosts. De direcciones que comparten muchos, como `google.com` o `com.es`, sólo
  el nombre y su `www`. No se pueden quitar, y antes te dice qué pierdes con cada una, también
  si es una web de la que dependen otras cosas (Google, Microsoft, Steam…):
  - Telegram: la versión web y los enlaces `t.me`;
  - Discord: también su app y **el chat de voz con tus amigos**;
  - Bluesky; Grok y Character.AI; y los buscadores Qwant, Mojeek y Startpage.

  Las que escribiste con una versión anterior siguen como estaban hasta que pulses «Bloquear
  también el resto de direcciones de estos sitios», que sólo sale si tienes alguna.
- **Los días que lleva puesta:** «Activa desde el 3 de mayo de 2026: lleva 239 días puesta.»
  Esa cuenta no se pone a cero: un tropiezo no borra nada.
- **Aunque quites Win Juicer:** al quitarlo de tu PC, la protección se queda puesta y
  sigue funcionando igual.
- **Para siempre:** se activa tras dos confirmaciones (en la consola,
  escribiendo ACTIVAR) y después Win Juicer no la desactiva ni la baja de
  nivel: no hay botón ni orden para quitarla, «Deshacer todo» no la toca y el
  DNS queda fijo. Una tarea de Windows (como SYSTEM, desde la copia protegida
  de `Program Files`) la repone sola al arrancar, al iniciar sesión, al
  conectar una red, en cuanto cambia algo del cortafuegos y cada 15 minutos,
  con prioridad por debajo de lo normal; si nada ha cambiado, no hace nada. Si conectas dos
  redes a la vez, la pone en las dos sin esperar a la siguiente revisión. Si otro
  programa deshace lo mismo una y otra vez, no se pelea con él: lo repone en
  la siguiente revisión. Con «mantener juegos» activado, su tarea también la
  revisa al iniciar sesión, y vuelve a crear la de la protección si alguien
  la borró. No se apaga desde «Programas de inicio», y si alguien la apaga o la borra,
  vuelve al abrir Win Juicer.
- **Si restauras Windows.** Si vuelves a un punto de restauración de antes de activarla, se
  quita: abre Win Juicer y te ofrecerá volver a ponerla si puede, con su nivel, sus sitios
  bloqueados y el día en que empezó. En la línea de órdenes, `-ProteccionAdultos Estado` lo dice
  y `Activar` la repone; con `-NivelProteccion Estricto`, en la estricta. Antes mira la red y pide
  confirmación, como la primera vez.
- **Comprobar que funciona:** un botón (y `-ProteccionAdultos Comprobar`) que
  lo prueba de verdad: mira por qué adaptador sale tu conexión y si usa el
  DNS filtrado, pregunta por una web para adultos para ver si la bloquea, si la
  búsqueda segura de Google llega a todos los navegadores, y si cada pieza está en su sitio (DNS,
  cortafuegos, navegadores, archivo hosts y su tarea). También
  avisa de los navegadores abiertos desde antes de activarla. Si algo falla, o no se ha
  podido comprobar, dice qué y cómo arreglarlo; lo más habitual es una VPN que se lleva el
  tráfico, un navegador que seguía abierto en segundo plano o una red, como la de algunos
  hoteles, que no deja salir al filtro. Debajo, «Lo que hemos
  encontrado abierto en este PC» dice qué conviene cerrar y cómo, para hacerlo en un momento
  tranquilo. No cambia el resultado ni se apunta en ningún sitio.
- **Lo que no puede:** ver dentro de redes sociales o apps que sirven ese
  contenido desde sus propios dominios, ni frenar una VPN o Tor instalados
  como programa. En la estricta, una VPN que traiga su propio DNS
  (también la del trabajo) no resuelve nombres, y alguna Wi-Fi de hotel cuya
  página de acceso sólo responde a su DNS puede no abrirse. Con Hyper-V y un conmutador
  externo, el filtro puede no llegar a tu conexión y, en la estricta, dejarte sin webs. Y quien
  administra el equipo siempre puede desmontarla a mano: ningún programa
  puede impedirlo, y Win Juicer no se esconde ni lucha contra Windows para
  intentarlo. Lo que hace es no ponerlo fácil, y volver a ponerla en cuanto
  se toca.

#### «Necesito ayuda ahora»

En la tarjeta de la protección, en el menú de texto y con `-ProteccionAdultos Ayuda`. Funciona
sin internet y también sin tener la protección activada, y no guarda nada. En la ventana, un
botón bloquea el PC para que te levantes, sin cerrar nada. Con la protección activada puedes
poner en el escritorio un acceso directo, «Un momento», que la abre sin pedir la contraseña de
administrador; se borra como cualquier otro. Está aquí entera para que puedas leerla en el móvil.

**Ahora mismo**

Las ganas suben, llegan arriba y bajan. No tienes que pelear con ellas ni hacerles caso:
puedes notarlas y dejarlas pasar.

1. Aplázalo. Decide sólo los próximos 10 minutos.
2. Cambia de sitio. Levántate, sal de la habitación y deja el móvil lejos.
3. Respira despacio y fíjate en qué parte del cuerpo lo notas.
4. Escribe o llama a alguien, aunque sea para hablar de otra cosa.

Si has tenido un tropiezo, no borra lo que llevas hecho. La protección sigue puesta.
Si pasa a menudo y te hace daño, un médico o un psicólogo puede ayudarte.

**Con quién hablar**

- Tu médico o un psicólogo.
- En España, el [024](https://www.sanidad.gob.es/linea024/home.htm) atiende gratis las 24 horas
  si tienes pensamientos de suicidio, y el 112 las emergencias.
- En México, la [Línea de la Vida](https://www.gob.mx/conasama/articulos/linea-de-la-vida-800-911-2000),
  800 911 2000, atiende gratis las 24 horas con profesionales de salud mental, y el 911 las
  emergencias.
- [Dale Una Vuelta](https://www.daleunavuelta.org/) (daleunavuelta.org) responde consultas. Es
  una asociación con su propia postura sobre la pornografía: una opción, no la única.
- En otro país, pregunta en su servicio de salud.

**Que alguien de confianza guarde la contraseña**

Con una cuenta de administrador se puede desmontar la protección a mano. Si esa contraseña la
guarda otra persona, en un mal momento no depende sólo de ti. Antes de hacerlo:

- Si se pierde esa contraseña, puede que haya que reinstalar Windows.
- Los instaladores, algunos juegos con antitrampas y Win Juicer la pedirán. Los programas que
  no necesitan instalarse se abrirán igual.
- Si se abre Win Juicer con esa contraseña, los ajustes de usuario van a esa cuenta, no a la tuya.
  Por eso no los aplica desde ahí.
- Hazlo sólo si lo decides tú, con alguien que te trate bien.

Con la protección activada, la ayuda recuerda además que «Necesito ayuda ahora» no la pedirá si se
abre con su propio acceso directo: ponlo antes en el escritorio.

Los pasos (Win Juicer no enseña los dos últimos hasta que ve que hay otra cuenta de administrador):

1. Guarda tu clave de BitLocker, si lo usas, y una copia de tus archivos.
2. En Configuración > Cuentas > Otros usuarios (en Windows 10, Familia y otros usuarios) agrega
   una cuenta, cambia su tipo a Administrador y deja que la otra persona escriba la contraseña.
3. Entrad una vez con esa cuenta, para ver que funciona.
4. Desde esa cuenta, cambia la tuya a Usuario estándar.
5. Acordad cómo localizar a esa persona.

Win Juicer no cambia ninguna cuenta ni ve ninguna contraseña.

**El móvil y los demás aparatos**

La protección es de este PC. Lo que bloqueas aquí no se bloquea en el móvil.

- Android: Ajustes > Redes e Internet > DNS privado > nombre del proveedor:
  `family-filter-dns.cleanbrowsing.org`. En algunos móviles está en Conexiones o en Más ajustes.
- iPhone y iPad: en Ajustes busca Tiempo de uso (en Latinoamérica, Tiempo en pantalla) y, dentro,
  las restricciones de contenido web para adultos. Que el código lo ponga y lo guarde alguien de
  confianza.
- En los dos se puede quitar igual que se puso: ayuda más si el código lo tiene otra persona.
- Router: cambia su DNS por 185.228.168.168 y 185.228.169.168. Cubre los aparatos de casa que
  usan el DNS del router, no los datos del móvil. Avisa antes a quien viva contigo: cambia
  internet para todos.
- Steam: en el menú de tu nombre, Preferencias > Preferencias de contenido de la tienda, y quita
  las casillas de contenido para adultos.

Comprobado en diciembre de 2026; los menús pueden cambiar. Son los filtros de la estricta; con la
equilibrada, la ayuda te da los suyos (`adult-filter-dns.cleanbrowsing.org`).

Estas ideas vienen sobre todo de estudios sobre dejar de fumar; para la pornografía hay menos
pruebas.

### DNS

Cloudflare (normal, contra malware, familiar), Google, Quad9, AdGuard (normal y
familiar), OpenDNS o automático. Se cambia en los adaptadores físicos
conectados y deshacer devuelve a cada uno lo que tenía. **No baja el ping**: el
DNS sólo se consulta al conectar. Sirve para filtrar malware, anuncios o webs para
adultos, o para cuando falla el de tu operador. No da privacidad: las consultas viajan sin
cifrar y tu operador puede seguir viéndolas. Con la protección contra contenido adulto
activada, el DNS es el suyo y no se puede cambiar.

### Mi red

Dice cómo está conectado tu PC, qué tal va la conexión, dónde falla y qué hacer primero. Tiene su
pestaña en la ventana; en el menú de texto es la opción 17 y en la línea de órdenes, `-MiRed`.
Medir no cambia nada en Windows.

- **A qué aparato te conectas.** Te lo pregunta una vez por cada red, y otra si en ella pasas del
  cable al wifi: router, repetidor, mesh, PLC (un enchufe con internet) o móvil. Windows no lo sabe,
  y los consejos dependen de ello. Un PC unido por cable a un repetidor, por ejemplo, normalmente
  sigue yendo por wifi: el cable sólo llega hasta ese aparato, y de ahí al router se va por el aire,
  que es donde suelen estar los tirones. Por eso no suele ir mejor que un buen wifi, y cambiar ese
  cable no lo arregla.
- **Medir.** Unos 10 segundos en calma, preguntando a la vez a tu router y a internet: lo que
  falla en los dos en el mismo instante está en casa; si tu router iba bien, está de ahí hacia
  fuera. Después, una descarga y una subida, porque con la línea ocupada es cuando se estropean
  las partidas. Antes te dice [cuántos datos gasta](#qué-se-conecta-a-internet) y que internet irá
  lento en casa unos 15 segundos. No mide con un juego abierto, y si tu conexión es de uso medido
  o sales a internet por un móvil, sólo ocupa la línea si lo confirmas. También puedes medir sólo en
  calma o poner tú la descarga: vale desde 2 Mb/s de bajada o 0,8 de subida, espera a que coja
  velocidad y te avisa si no llegó a la mitad de lo que dio la última prueba.
- **Cuánto sube el ping con la línea ocupada:** menos de 30 ms, «Aguanta bien»; desde 30, «Sube
  algo»; desde 60, «Se nota al jugar»; desde 200, «Se estropea». No es ninguna norma: son los
  límites que hemos elegido nosotros.
- **Qué hacer, por orden:** empieza por lo gratis; si un cable ayuda en tu caso, sale entre los tres
  primeros, y lo que hay que comprar va siempre al final. Si el atasco se forma en la salida de tu
  router, el remedio de verdad es buscar en él «SQM», «cake» o «fq_codel»: reparte la línea para que
  nadie haga cola.
- **Antes y ahora.** Recuerda tus medidas de cada red y compara la última con la anterior y con la
  primera: el ping, cuánto varía y lo que se pierde, en calma y con la línea ocupada. Lo que cambia
  menos de lo que varía sola una conexión cuenta como igual (los límites, otra vez, son nuestros), y
  una mejora no se da por buena hasta que otra medida la confirma.
- **Vigilar mientras juego.** Pregunta dos veces por segundo mientras juegas y, al pararla, dice a
  qué hora hubo parones y si vinieron de tu casa, de fuera o de este PC, que sólo cuenta si de
  verdad estaba llenando la línea (un vídeo no lo hace). Te dice qué hacer primero, y compara con la
  partida anterior si las dos duraron al menos 10 minutos. Si has cambiado de aparato, dice por cuál
  fue cada una, y si la diferencia es poca, dice que no está clara. Un tirón muy corto puede no
  verse. Para sola a las 3 horas o al cerrar Win Juicer.
- **Ping a otras ciudades.** Cuánto tardan en contestar 12 centros de datos de Europa, América,
  Asia y Oceanía, para elegir la región de un juego. Son de Amazon, no los servidores de tu juego.
- **Probar mi conexión** (en **Equipo**, la opción 1 de «Mi red» en el menú de texto, o
  `-Conexion`) es la versión corta: sólo en calma, unos 10 segundos, y sin guardar nada.

**Lo que no ve:** lo que hacen los demás aparatos de casa ni los servidores de tu juego. Mide con
ping y por IPv4, y los juegos usan otros paquetes: sirve para encontrar dónde falla, no para saber
el ping que te marcará una partida. Con una VPN puesta no ve ni tu router ni tu línea. Y si tu
router no contesta a estas preguntas (muchos las ignoran, y no es un fallo), no se puede separar
lo de casa de lo de fuera.

#### Ajustes que se prueban

«Mi red» sólo ofrece los que pueden hacer falta en tu PC, y te dice por qué. Todos se pueden
deshacer.

| Ajuste | Cuándo | Cómo se decide |
|---|---|---|
| Usar el cable antes que el wifi | Tienes los dos conectados y Windows usa el wifi | Mide por los dos en menos de un minuto; se queda sólo si por el cable va igual o mejor |
| Wifi sin ahorro de energía | Vas por wifi, tu plan de energía lo tiene puesto y tu última medida no dice que en casa vaya bien | Mide con y sin él, por tramos, unos dos minutos; se queda sólo si se nota. Con batería, dura menos |
| Menos parones del wifi mientras juegas | Al vigilar el wifi hubo dos parones o más dentro de casa | Con un juego a pantalla completa, pide al driver que no salga a buscar otras redes. Se queda sólo si tu wifi lo admite; después repites la vigilancia, al menos 10 minutos y por el mismo aparato, y se compara. Con pocos parones no se puede saber si ayuda: suma las partidas seguidas y te pide otra. Usa una tarea, «Win Juicer - wifi sin parones» |
| Apagar el ahorro de energía del cable de red | El cable se ha cortado tres veces o más en dos semanas y la tarjeta es una Intel I225 o I226, o una Killer E3100 | A unos les sirve y a otros no: actualiza antes el driver, que es lo que más arregla. Una semana después compara los cortes. Internet se corta unos segundos al ponerlo y al quitarlo. No baja el ping |

También ofrece ahí la [velocidad automática de la tarjeta](#reparación--deshacer-lo-que-otros-optimizadores-rompieron),
si alguien la dejó fijada a mano a 10 o 100 Mb/s.

### Instalar programas

Una lista corta, con winget: lanzadores (Steam, Epic, GOG, EA, Ubisoft,
Battle.net, Playnite…), navegadores, Discord y compañía, OBS, utilidades,
runtimes que piden los juegos (Visual C++, .NET), y las herramientas que menciona
la revisión de hardware (HWiNFO, CPU-Z, GPU-Z, CrystalDiskInfo, DDU,
NVCleanstall). Las sugeridas para tu equipo salen señaladas.

Hay un grupo aparte, **Juegos antiguos (sólo si te lo piden)**, para errores como «falta
d3dx9_43.dll» o «falta MSVCR100.dll». No da rendimiento y nunca se sugiere solo.

### Listo para jugar

Una tarjeta en **Empezar** (y `-Estado`, o la opción 16 de la consola) que dice
de un vistazo, con ✓ o ⚠ y el motivo, si lo que importa para un juego está bien.
No cambia nada por su cuenta. En la ventana, lo que un ajuste arregla lleva un botón
que lo aplica (pregunta antes, y se deshace como todo), y la frecuencia del monitor, uno
que abre Configuración:

- **Modo juego** (en Windows 11 está activado mientras nadie lo apague).
- **Programación de GPU acelerada por hardware (HAGS)**: configurada y activa.
  Windows no la usa hasta reiniciar, así que si Win Juicer la puso después del
  último arranque (la última vez que la aplicó) lo dice («configurada, pero aún no activa»). Si el driver
  decide solo, o no se sabe que la gráfica la admita, no aparece.
- **Optimizaciones para juegos en ventana** (el modelo de presentación moderno;
  con él la VRR también funciona en ventana o sin bordes). Si Windows no tiene
  escrita la opción, usa la suya por defecto y no se puede ver: no aparece.
- **Frecuencia variable en juegos que no la piden**, sólo si tu monitor es VRR y
  Windows dice si está puesta.
- **Resizable BAR**, si se puede ver y la tarjeta lo admite (NVIDIA RTX 30 o
  posterior, AMD RX 6000 o posterior, Intel Arc): NVIDIA por `nvidia-smi`; el
  resto, por los rangos de memoria que Windows dio a la tarjeta, así que dice «parece
  desactivado» y dónde confirmarlo.
- **Plan de energía** (y si limita el procesador por debajo del 100 %: apunta al ajuste
  «Quitar el límite del procesador enchufado»), y si un
  portátil está **con batería** o enchufado. La fuente se lee una sola vez, con
  `GetSystemPowerStatus` de Windows (con WMI sólo si esa llamada falla).
- **Ahorro de batería** (en Windows 11 24H2, «Ahorro de energía»), sólo en
  portátiles y de sólo lectura: ⚠ «activo: Windows limita apps en segundo plano y
  brillo» si lo está ahora, o ℹ «se activa al 20 %» con la carga a la que el plan
  activo lo pone solo (`ESBATTTHRESHOLD`, lado batería; «no se activa solo» con 0).
  Win Juicer no lo enciende ni lo apaga.
- **El monitor**, a su frecuencia máxima o por debajo.
- **Grabación de Game Bar en segundo plano**, con los mismos valores del registro
  que cambia el ajuste «juegos.grabacion»: si está activa, ⚠ «graba en segundo
  plano: cuesta FPS» y apunta a ese ajuste. Sin forma de leerlo, no aparece.
- **Audio**, de la salida predeterminada: ⚠ si es **Bluetooth** (100-300 ms de
  retardo) o si las **mejoras de audio** están activadas (con la ruta de
  Configuración); ℹ si la frecuencia no es 48000 Hz, y una línea con el período
  del motor («10 ms ahora; tu driver permite 2,7 ms», «baja latencia en marcha» o
  «tu driver no la admite») que apunta al ajuste `audio.latencia`. Lo que Windows
  no dice, no aparece. Ver **Audio**, arriba.
- **Seguridad basada en virtualización (VBS / integridad de memoria)**, si está
  en marcha: sólo **informativa** (marca ℹ), aquí y en el diagnóstico. Dice qué protege y qué
  cuesta, sin botón: no es un fallo, y quitarla es del nivel Extremo y decides tú.

Lo que no se puede leer **no aparece**: no se da por bueno ni por malo. Se calcula
en segundo plano al abrir la ventana, y de nuevo al aplicar algo o con **Volver a mirar**.

Al abrir la ventana, Empezar se dibuja en cuanto se lee el hardware y el estado de los
ajustes; la comprobación de versiones, la protección, lo pendiente de los juegos, esta
tarjeta y el diagnóstico completo siguen después en segundo plano, sin bloquear los
botones (lo que pulses entre medias espera su turno y la ventana lo indica). Cada
programa externo que Win Juicer lanza (`powercfg`, `nvidia-smi`…) tiene un tiempo máximo,
salvo los que tardan de verdad (`dism`, `winget`). Si Win Juicer corre como otra
cuenta de administrador que la de la sesión, Empezar y la consola avisan: los
ajustes de usuario [no se aplican desde ahí](#un-detalle-si-tu-cuenta-no-es-de-administrador).

### Qué ha cambiado: lo que Windows deshace

Una actualización de Windows, un instalador de drivers u otro programa pueden cambiar lo
que aplicaste sin avisar, y tú también, desde Configuración. Win Juicer
compara el diario con el estado real: los ajustes que aplicó y que **ya no
están en su sitio**. En Empezar sale una tarjeta, **sólo si hay algo**: «N cambios
tuyos ya no están puestos», con la lista y el botón **Volver a aplicarlos**.

- Vuelve a aplicarlos por el camino de siempre: los ajustes Extremo se confirman
  uno a uno, hay una pregunta antes y todo sigue en el diario, así que deshacer sigue devolviendo cada ajuste a como
  estaba antes de que Win Juicer lo tocara por primera vez.
- Si un ajuste que ya tenías puede cambiar algo más (porque la versión nueva lo amplía o
  porque tienes otro adaptador de red), lo dice aparte: no es que se haya
  deshecho nada.
- No cuenta lo que el motor se salta a propósito: lo que ya no aplica a este
  equipo, ni el perfil de un juego que está abierto (no se toca en marcha).
- En la consola: **Deshacer** lo lista y ofrece V para volver a aplicarlos, y
  `-Revisar` lo lista sin cambiar nada (código de salida 0, o 1 si hay algo que no se ha
  podido leer, y lo nombra); con `-Si` los aplica
  de nuevo (con `-AceptoRiesgos` para los Extremo, `-Simular` para ver qué haría).
- El mantenimiento de al iniciar sesión lo **apunta en el registro**
  (`registro.log`), pero no lo vuelve a aplicar por su cuenta, salvo los límites de FPS
  que borre el driver de NVIDIA.

### Programas de inicio

Lista lo que arranca con Windows —registro, carpetas de Inicio, tareas
programadas de terceros y servicios de terceros conocidos— y lo activa o
desactiva sin borrar nada: los programas, con el mismo interruptor que el Administrador de
tareas; las tareas, como en el Programador de tareas. También enseña las apps de la Tienda
que arrancan solas (Teams, WhatsApp, Copilot…), pero ésas sólo se pueden mirar aquí: se
apagan en Configuración > Aplicaciones > Inicio.

Los servicios se pasan a **manual**, no se deshabilitan: el programa todavía
puede arrancarlos cuando los necesita. Sólo aparecen los que Win Juicer conoce
(actualizadores y comprobación de licencia de Adobe, telemetría de Intel y HP,
la analítica de Killer, Nahimic, Armoury Crate, Razer, Corsair, TeamViewer,
AnyDesk, Bonjour…); el resto de servicios de terceros suelen ser drivers, audio
o antivirus, y una lista de «cosas que arrancan» sólo invitaría a apagarlos.

Reconoce los habituales y dice qué son: **prescindibles** (lanzadores de
juegos, Spotify, actualizadores de Adobe y Java, navegadores precargados…:
funcionan igual abriéndolos cuando hacen falta), **opcionales** (Discord,
OneDrive, el software de periféricos y RGB, Afterburner: según para qué los
uses) o **necesarios** (Seguridad de Windows, el panel de audio, el touchpad).
Los actualizadores de navegadores y antivirus no se tocan: son por donde llegan
los parches. El diagnóstico cuenta cuántos prescindibles arrancan.

**Cuánto tardó de más cada uno**, medido por Windows y no estimado: junto
a cada entrada, «+12 s» son los segundos de más que tardó en un arranque lento de los
últimos 30 días (Diagnostics-Performance, eventos 101 de aplicaciones, 102 de drivers y 103 de
servicios; se queda con el más reciente de cada uno). Se enlaza por el nombre del
archivo (o del servicio). Windows sólo anota lo que va lento: **sin cifra** quiere
decir que no hay dato, no que valga cero. Los de 2 s o más salen resaltados, y
dentro de lo activado, los más lentos van primero.

### Antes y después

Justo antes de aplicar el primer cambio, Win Juicer toma una **medida
inicial**: lo que tardaron los últimos arranques (los cronometra Windows), programas,
tareas y servicios de inicio, procesos y servicios en marcha, memoria en uso y
espacio libre (y, en un portátil, la salud de la batería y la última
reanudación; ver **Portátiles**). «Medir antes y después» (o `-Medir`) mide otra vez y lo
compara, en verde lo que ha mejorado. «Nueva medida inicial» empieza la comparación desde
ahora.

**Por qué una línea sale en gris.** Quiere decir que no hay bastante para saberlo, y
debajo pone por qué:
- **El arranque** varía unos segundos de una vez a otra sin que cambie nada. Sólo se dice
  que ha mejorado o empeorado con tres arranques del mismo tipo antes y otros tres
  después de los cambios, y si no se pisan. Mientras falten, te dice cuántos.
- **El tipo de arranque** cuenta: reiniciar hace siempre un arranque completo, y apagar
  y encender con el Inicio rápido, uno mucho más corto. No se comparan entre sí. Si has
  apagado el Inicio rápido y la medida inicial sólo tiene de los cortos, te pide una nueva.
- **La memoria y los procesos** dependen de lo que tengas abierto y del rato que lleve
  encendido: si una medida se tomó recién encendido y la otra no, no se comparan. Lo
  justo es medir las dos veces recién reiniciado y con todo cerrado.
- **Las diferencias pequeñas**, que caben en lo que cambia solo.

### Portátiles

En un portátil (lo decide el chasis, no la batería: un sobremesa con SAI no lo
es) el diagnóstico añade una parte **Portátil**. Todo es lectura y está en
español. Si una parte no se puede leer, lo dice; si no se entiende (Windows imprime sus
herramientas en el idioma del sistema), no sale:

- **Batería:** `powercfg /batteryreport` en XML, en un archivo temporal dentro
  de la carpeta de Win Juicer que se borra al leerlo. Con la capacidad de diseño,
  la de carga completa y los ciclos: «Tu batería conserva el 71 % de su
  capacidad original (412 ciclos)», Info; **Medio por debajo del 60 %**. Si
  casi siempre está enchufado (o no se sabe), recuerda que muchos fabricantes
  limitan la carga al 80 % desde su propio programa; Win Juicer **no escribe
  nunca** en esos ajustes. Ese porcentaje se guarda en cada medida de
  **Antes y después**, para ver cómo baja con los meses.
- **Reanudación:** el registro de rendimiento de Windows (evento 300) dice
  cuánto tardó la última salida de la suspensión: «La última reanudación tardó
  3,2 s», Info; **Medio a partir de 10 s**. Windows no documenta bien los campos
  de ese evento, así que se leen con cuidado y, si ninguno parece un tiempo
  creíble, no sale nada. También se compara en Antes y después.
- **Qué lo despierta y qué lo mantiene despierto:** `powercfg /lastwake`,
  `/waketimers` y `/requests`: lo último que despertó al portátil (un adaptador
  de red, un temporizador) y las tareas con permiso para despertarlo, que es lo que
  explica un portátil que se descarga solo en la mochila; y los procesos que impiden que
  se suspenda solo por inactividad.
- **Estados de suspensión:** `powercfg /a`, en llano: si usa la suspensión
  clásica (S3) o **Modern Standby** (S0), y si tiene hibernación e Inicio rápido.
- **Drivers:** el Wi-Fi con más de tres años (Bajo) y el del chipset si hasta el
  más reciente tiene más de tres. Los que vienen con Windows no cuentan: llevan
  la fecha del propio sistema. La gráfica ya tiene su aviso en Gráfica (sin
  driver, «el escritorio va a tirones»; la integrada desde un año).
- **8 GB de RAM:** consejos concretos (Edge «Pestañas en suspensión», Chrome
  «Ahorro de memoria», revisar la pestaña Arranque), y **Medio si la memoria
  comprometida pasa del 85 %**. La compresión de memoria se respeta: si estaba
  apagada, lo dice y cómo volver a encenderla; Win Juicer nunca la apaga.

Dos ajustes **a la carta**, deshacibles desde el diario:

- **Hibernar tras 3 horas de suspensión con batería** (sólo portátiles con la
  hibernación activada; si no, sale «no aplica» con el motivo). Cambia «Hibernar
  después de», lado batería, del plan activo y, si el archivo de hibernación es el
  reducido, con el que Windows no puede hibernar, lo amplía al completo tras mirar que
  quepa: no gasta batería en la mochila y
  al abrirlo vuelves a donde estabas. No es lo mismo que apagar la hibernación,
  que no hacemos: ésta la necesita encendida.
- **Activar el Sensor de almacenamiento:** sólo el interruptor general (valor
  `01` de `StoragePolicy`); la frecuencia (`2048`, por defecto «cuando quede poco
  espacio») y lo demás se quedan como estén. El diagnóstico lo sugiere cuando el
  disco va justo de sitio y Windows lo tiene apagado. Si además usas la limpieza
  de Descargas del Sensor, éste decide por la fecha de último acceso: con «No
  registrar la fecha de último acceso» aplicado, dejará de acertar.

**Fluidez del escritorio.** Cada medida de «Medir antes y después» incluye una
prueba pequeña y repetible: abre una ventana nueva del Explorador sobre una
carpeta temporal y mide hasta que aparece, y arranca el Bloc de notas hasta que
tiene ventana; cada una tres veces, y se guarda la mediana. Se ven unas
ventanas abrirse y cerrarse durante unos segundos. Se guarda con la **fuente de
energía** (enchufado o con batería), y sólo se compara con otra medida de la
misma: un portátil con batería rinde menos a propósito, y compararlo con uno
enchufado no es justo (lo dice). La medida que se hace sola antes del primer
cambio no incluye la prueba, para no abrir ventanas sin que lo pidas: para
tener el «antes» de fluidez, pulsa «Nueva medida inicial» antes de aplicar. Con un Bloc de
notas ya abierto, el suyo no se mide, y lo dice.

### Exportar e importar

Como en WinUtil: *Exportar* guarda en un JSON lo que Win Juicer ha cambiado en
este equipo —ajustes, preferencias, apps quitadas y DNS— y en otro PC
*Importar* lo aplica, con el mismo motor y el mismo diario, así que también se
deshace. Lo que sólo tiene sentido aquí (programas de inicio, ajustes de un
`.exe`) no se exporta. Antes de aplicar nada enseña la lista, preferencias incluidas, y
lo que se queda fuera en ese equipo, con el motivo; si dices que no, no se cambia nada.

### Mantenimiento

Todo esto es para cuando hace falta, no para hacerlo cada semana, y **no se puede
deshacer**.

- **Limpieza:** los temporales de tu usuario y de Windows, los informes de errores, los
  volcados de programas que se cerraron (si estás averiguando por qué se cierra uno,
  espera), las descargas de Windows Update y la caché de
  Optimización de distribución. Antes calcula, sin borrar, cuánto libera cada carpeta y el
  total, y lo enseña en la pregunta. De los temporales sólo quita lo que llegó o cambió por
  última vez hace más de 24 horas, así que lo que un instalador acaba de sacar se queda.
  La carpeta de descargas de Windows Update se deja si Windows espera un
  reinicio para terminar de instalar, y lo dice.
- **Optimizar unidades:** TRIM o desfragmentado según la unidad (en un disco duro puede
  tardar horas, y lo avisa antes).
- **Limpiar componentes** (WinSxS) y **reparar Windows** (DISM y SFC).
- **Restablecer la red** (Winsock y TCP/IP). Borra la dirección IP, la puerta de enlace y
  el DNS que hubieras puesto a mano. Antes guarda una copia de cómo estaba,
  `red-antes-<fecha>.txt`, en la carpeta de datos (`C:\ProgramData\WinJuicer`), y te da
  la orden para recuperarlo todo, que se ejecuta como administrador: `netsh -f "<ruta>"`.
  Si no puede guardarla, no cambia nada, salvo que aceptes seguir sin ella. Con la protección
  contra contenido adulto activada, al terminar vuelve a poner su DNS.
- **Restablecer Windows Update:** su caché se renombra, no se borra, y sólo se guarda la
  última copia. El historial de actualizaciones empieza de cero. Vuelve a arrancar sólo los
  servicios que estaban en marcha.
- **Crear punto de restauración**, el de Windows, antes de cambiar algo por tu cuenta. Volver a uno
  de antes de activar la protección contra contenido adulto la quita ([qué
  hacer](#protección-contra-contenido-adulto-opcional-y-para-siempre)).
- **Abrir el registro de Win Juicer:** todo lo que ha hecho, con fecha.

**La caché de shaders y Prefetch no se tocan**: vaciarlas hace que la
siguiente partida tenga tirones.

## Lo que no hace, y por qué

No desactiva SysMain ni Prefetch, ni el archivo de paginación, ni la compresión de memoria,
ni Defender, ni Windows Update, ni las mitigaciones de Spectre. No desactiva los
servicios de Xbox, BITS ni Optimización de distribución, ni la detección de cuelgues
de la gráfica (`TdrLevel`). No «libera RAM» ni apaga la hibernación «para ganar espacio».
No borra la caché de shaders. No fuerza el HPET. No toca las claves «Games» de
MMCSS ni `Win32PrioritySeparation`. No cambia la prioridad ni la afinidad de `audiodg.exe`, ni desactiva el HPET,
«para bajar la latencia del audio». No limpia el registro. No quita todas las
apps de la Tienda de golpe ni desactiva servicios en masa. No desinstala Edge a
la fuerza. No desactiva IPv6 ni Teredo. No cambia el DNS «para bajar el ping», ni toca para eso
la moderación de interrupciones o el ahorro de energía del cable de red, los paquetes gigantes
(jumbo) y el MTU, los ajustes de TCP (autotuning, congestión, ECN, RSC) o la prioridad QoS o
DSCP. No para el servicio de wifi para que no busque redes. No desactiva Cortana por directiva en
Windows 10 22H2: ya no está en la búsqueda y no ahorra nada. No pone el procesador al 100 % mínimo con batería ni fuerza el
máximo rendimiento permanente en un portátil: con batería gasta la carga en
horas y calienta sin que el juego lo pida; el máximo es para enchufado. No cambia nada en la
BIOS: ni el arranque seguro ni el TPM.

Cada una de estas cosas tiene su explicación en **No hacemos**. Resumen: o no
hacen nada medible, o rompen algo, o las dos cosas. Varias, de hecho, las
**deshace** Win Juicer si otro programa las dejó puestas.

## Cómo deshace

Antes de cambiar nada, cada ajuste guarda en
`%ProgramData%\WinJuicer\diario.json` el valor exacto que había: si una clave no
existía, si un servicio estaba en automático retrasado, qué plan de energía
estaba activo, qué DNS tenía cada adaptador, qué apps estaban instaladas. El
diario se escribe *antes* de aplicar, para que ni un corte de luz a medias deje
el equipo sin vuelta atrás.

- **Deshacer** devuelve cada ajuste a como estaba antes de que Win Juicer lo
  tocara **por primera vez**, aunque lo hayas aplicado varias veces o hayas
  cambiado de DNS tres veces.
- Las claves que Win Juicer creó se borran al deshacer, salvo que otro programa
  haya escrito en ellas después.
- Cada ajuste se aplica entero o no se aplica: si una parte falla, lo ya hecho
  se revierte en el momento.
- Si al aplicar Windows no conserva un cambio, se dice en lugar de darlo por bueno.
- La **protección contra contenido adulto**, a propósito, no pasa por el
  diario, y ni «Deshacer» ni «Deshacer todo» la
  quitan (ver arriba). Deshacer un DNS que pusiste antes de activarla deja el
  filtrado como está.
- Tampoco pasa por el diario el [Mantenimiento](#mantenimiento), que no se puede
  deshacer. Los programas instalados con winget se desinstalan, y
  las tareas de los juegos nuevos y del ajuste fino se apagan donde se encendieron
  («Deshacer todo» pregunta si las quita también).
- Antes de aplicar ajustes o quitar apps intenta crear un **punto de restauración**, y dice
  si Windows lo creó o no (sólo permite uno cada 24 horas, y ninguno si Restaurar sistema
  está apagado). Si no se ha podido y lo siguiente es del nivel Extremo, pregunta antes
  de seguir. En la ventana, el DNS, las preferencias, los programas de inicio y los juegos
  no lo crean: van sólo al diario.
- Si un cambio falla a medias y no se puede devolver en el momento, se queda en
  **Deshacer** para volver a intentarlo.
- Puedes tener Win Juicer abierto dos veces, o que salte su tarea de inicio de sesión:
  cada una espera su turno para guardar el diario.
- Cada vez que se guarda, el diario anterior (si se lee bien) queda como
  `diario.1.json`, escrito de golpe como el resto: un corte de luz no deja medio
  fichero. Si `diario.json` se daña, el error lo dice y se restaura con
  `-RestaurarDiario` (o desde **Deshacer** en la consola): aparta el dañado como
  `diario.dañado.json`, sin borrarlo, y pone la copia. La copia es un paso más
  antigua: si el diario actual se lee bien, pregunta antes (con `-Si`, no). La ventana,
  al abrirla con el diario dañado, lo explica y ofrece restaurar la copia (si la hay);
  si no, sigue con «Deshacer» vacío y no aplica cambios nuevos hasta recuperarlo.
- Lo que recuerda de tus juegos (`juegos.json` y `frame-pacer.json`) también se aparta como
  `.dañado` si se estropea, sin borrarlo. Un archivo que otro programa tiene ocupado no se
  toma por dañado ni se toca.
- Si la carpeta de datos la había creado otra cuenta, no se usa: se aparta como
  `WinJuicer.ajeno-<fecha>`, sin borrar nada, y se crea una nueva.

La ventana y la consola usan el mismo diario: lo que hagas en una se deshace en
la otra. Todo está en `%ProgramData%\WinJuicer`:

| Archivo | Qué guarda |
|---|---|
| `diario.json` y `diario.1.json` | Cómo estaba cada ajuste, para deshacerlo, y la copia anterior. |
| `registro.log` | Lo que se ha hecho, con fecha. |
| `proteccion.json` | Si activas la protección contra contenido adulto: su nivel, el día y los sitios bloqueados. Sólo está en tu PC, y se queda aunque quites Win Juicer. |
| `negado.json` | Lo que esta versión de Windows no deja cambiar, para no dar esos ajustes por incompletos. |
| `juegos.json` | Tus juegos: el `.exe` de cada uno, los ocultos y los que añadiste. |
| `frame-pacer.json` y `monitores.json` | Calibraciones, motor y prioridad de cada juego, y cómo usas cada monitor. |
| `juegos-fps.json` y `graficas.json` | Las medidas de FPS y la última gráfica de cada juego. |
| `ultima-medida.csv` | Los tiempos de cada fotograma de la última medida, sólo los del juego (20 MB como mucho). Cada medida sustituye a la anterior. |
| `conexion.json` | Las medidas de tu red, a qué aparato te conectas y lo que se vio al vigilar: sólo cifras (abajo). |
| `medidas.json` | Las medidas de Antes y después. |
| `revisiones.json` | Qué salió en los últimos diagnósticos, y con qué Windows, driver de la gráfica, BIOS y velocidad de RAM. |
| `ajuste-fino.json` | Lo que apuntaste en Ajuste fino. |
| `mantener.json` | Qué juegos ha visto ya la optimización automática. |
| `interfaz.json` | Cómo dejaste la ventana y qué novedades has visto. |
| `portadas` y `respaldo-nvidia` | Las portadas de tus juegos y la copia de los perfiles de NVIDIA. |
| `red-antes-<fecha>.txt` | Cómo estaba la red antes de restablecerla. |
| `herramientas` | PresentMon, el programa de Intel con el que se miden los FPS. |
| `componentes-pendientes.json` | Qué componentes de Windows esperan a que reinicies. |

Las medidas de tu red no salen del PC. En `conexion.json` no están ni el nombre de tu wifi ni
ninguna dirección, pero sí un código calculado con la de tu router, para distinguir una red de
otra. Eso no es anonimato: quien tenga el archivo podría probar direcciones hasta dar con la tuya.
Guarda la primera medida de cada red y las nueve últimas, y las cinco últimas vigilancias.
**Olvidar esta red** borra todo lo de la red en la que estás.

Los scripts del audio de baja latencia y de «Menos parones del wifi mientras juegas» están,
mientras los uses, en `%LOCALAPPDATA%\WinJuicer`.

## Un detalle si tu cuenta no es de administrador

Si das permisos con la contraseña de *otra* cuenta (o Windows 11 tiene activada la
protección de administrador), Win Juicer no aplica los ajustes de usuario (ratón, animaciones,
Game Bar…): irían a esa otra cuenta. Salen con el motivo, y el diagnóstico también lo dice.

- Lo de todo el PC funciona igual. Un ajuste que mezcla las dos cosas no se aplica.
- En los juegos sólo se queda fuera la gráfica potente; el frame pacer y la prioridad se ponen
  como siempre.
- Lo que ya tenías aplicado en tu cuenta se ve y se deshace en la tuya, salvo las animaciones de
  Windows y OneDrive: ésos los cambias tú desde tu cuenta, y Win Juicer te dice dónde.
- Si el cambio es de alguien que no tiene la sesión abierta, se queda en **Deshacer** hasta que entre.

## Estructura

```
WinJuicer/
  WinJuicer.cmd           doble clic: arranca PowerShell sin que la política lo bloquee
  WinJuicer.ps1           pide administrador, parámetros de línea de órdenes
  WinJuicer.psm1          el módulo, que reúne src/
  src/Backend.ps1         único punto que toca registro, servicios, apps, DNS y características
  src/Engine.ps1          estado, aplicar, verificar, deshacer, interruptores y el diario
  src/Catalog.ps1         los ajustes, con su texto, y los mitos
  src/Native.ps1          SystemParametersInfo, modos de pantalla, Modern Standby, estado de la batería, núcleos híbridos
  src/Audio.ps1           la salida de audio (COM: IAudioClient3), su diagnóstico y el audio de baja latencia
  src/Hardware.ps1        de qué está hecho el equipo
  src/Advisor.ps1         qué conviene a este equipo, y por qué
  src/Audit.ps1           el diagnóstico, su informe y «Listo para jugar»
  src/Tuning.ps1          la revisión de hardware: BIOS, overclock, estabilidad; la prueba de conexión
  src/Debloat.ps1         las apps que vienen con Windows, y OneDrive
  src/Network.ps1         DNS, restablecer la red y Windows Update
  src/NetTool.ps1         motor de «Mi red»: medir, cómo está conectado el PC, los ajustes de red y la vigilancia
  src/HomeNet.ps1         lo que se ve de «Mi red»: la pregunta, la medida, dónde falla, qué hacer y si ha servido
  src/Apps.ps1            instalar con winget
  src/Config.ps1          exportar e importar la configuración
  src/Measure.ps1         antes y después: medir y comparar
  src/Laptop.ps1          portátiles: batería, reanudación, qué despierta al equipo, suspensión, drivers
  src/Library.ps1         los juegos instalados y su .exe, y configurarlos en un paso
  src/Covers.ps1          portadas de la galería: caché de Steam, logos de Xbox, tiendas, icono
  src/Upkeep.ps1          mantener los juegos optimizados al iniciar sesión, y la copia de Archivos de programa
  src/Safety.ps1          juegos que fallan tras optimizarlos, y sus antitrampas
  src/GameTips.ps1        qué poner dentro de cada juego según tu gráfica y tu monitor
  src/Frames.ps1          FPS y frametimes con PresentMon
  src/Monitor.ps1         el monitor: EDID, FreeSync, VRR, HDR y consejos
  src/Limiter.ps1         frame pacer por juego: ritmo, calibración, conflictos
  src/FineTune.ps1        undervolt de CPU y overclock de GPU: recetas, registro y vigilancia
  src/Shield.ps1          la protección contra contenido adulto
  src/Version.ps1         aviso de versión nueva y novedades
  src/Uninstall.ps1       quitar Win Juicer
  src/Startup.ps1         programas de inicio
  src/Games.ps1           bibliotecas de juegos y ajustes por ejecutable
  src/Maintenance.ps1     limpieza y mantenimiento
  src/Console.ps1         menús de texto y línea de órdenes
  src/Gui.ps1             la ventana
  NOVEDADES.md            qué trae de nuevo cada versión
  build/                  el zip, el arrancador de «irm … | iex», y publicar y comprobar una versión
  tests/                  Pester
```

Todo lo que toca la máquina pasa por `Backend.ps1`, que tiene una versión en
memoria. Así el motor y **cada uno de los ajustes del catálogo** se prueban sin
Windows: se aplican sobre una máquina simulada —con los destrozos típicos de
otros optimizadores ya hechos— y se comprueba que deshacer la deja idéntica,
byte a byte. Lo mismo para quitar y reinstalar apps, cambiar el DNS de varios
adaptadores y los interruptores en los dos sentidos. Lo que interpreta el
hardware (referencias de RAM, microcódigo, nombres de procesadores y gráficas,
salida de powercfg y nvidia-smi, códigos de pantallazo) son funciones puras
probadas con las cadenas que dan equipos reales.

## Estado

El motor, el diario, el catálogo entero en ida y vuelta, los interruptores, el
debloat, el DNS, el consejero con perfiles de hardware de ejemplo, la revisión de
hardware, los menús y la línea de órdenes se prueban con Pester sobre una máquina
simulada. El análisis estático comprueba que el código es válido en Windows PowerShell 5.1.

En GitHub Actions corre además sobre Windows Server 2025 (compilación 26100, la
misma base que Windows 11 24H2), en 5.1 y en 7, contra el registro, los
servicios, powercfg y bcdedit de verdad: aplica los tres niveles completos en la
máquina del runner, lo deshace todo y comprueba que no queda rastro; hace la
revisión de hardware y estabilidad con los registros de eventos reales; lista
las apps y las características; construye la ventana y dibuja cada pestaña; activa
la protección con Brave, Chrome y Edge de verdad para ver que filtra; y mide una red de verdad,
la del runner.

Lo que una máquina virtual no tiene no se ha podido probar en ningún sitio: una
pantalla y una gráfica reales (nvidia-smi, Resizable BAR), batería y Modern
Standby, un wifi y un router de casa, un juego con Reflex, BitLocker, la hibernación, quitar y
reinstalar apps de la Tienda de verdad, winget, y la ventana vista por una persona. Es lo
primero que conviene mirar en un PC de verdad, empezando por la pestaña Equipo, que no cambia nada.

## Pruebas

```powershell
Invoke-Pester ./WinJuicer/tests
```

Cada archivo de `tests` cubre un área: el motor y el catálogo (`Engine`, `Catalog`,
`Ajustes`, `Windows10`), el diario y los archivos (`Datos`, `Files`), los juegos (`Pacer`,
`Partidas`, `Seguridad`), la red (`Red`, el motor, y `MiRed`, lo que se ve), el diagnóstico
(`Diagnostico`, `Hardware`, `Laptop`, `Audio`),
las apps, la limpieza y el inicio (`Programas`), la protección (`Proteccion`) y lo demás
(`Modules`, `Features`, `Mejoras`), la ventana (`Ventana`), los menús (`Consola`), la línea de órdenes y
que el código, su ayuda y este archivo no se separen (`Cli`, `Ordenes`), y publicar,
actualizar y quitar Win Juicer (`Distribucion`). Trabajan sobre la máquina en memoria y carpetas
temporales (`TestHelpers.ps1` las prepara). `Invoke-Tests.ps1` las lanza.

Sólo en CI, `tests/Brave` prueba la protección en un navegador Brave de verdad y
`tests/Navegadores` mira que Chrome y Edge aceptan sus reglas y cierran un sitio entero (Firefox,
por ahora, sólo avisa). `tests/Red` mide contra servidores de verdad y `Save-Screenshots.ps1` dibuja
las pestañas. Una vez por semana se repite todo aunque no haya cambios.

Las pruebas de `Windows.Tests.ps1` cambian de verdad la configuración del equipo,
nivel Extremo incluido, y luego la devuelven. Están pensadas para una máquina
desechable como la de CI, así que sólo se ejecutan en Windows, como
administrador **y** con `WINJUICER_PRUEBAS_REALES=1`. Sin esa variable se saltan.
