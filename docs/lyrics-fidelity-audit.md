# Letras: revisión contra la referencia de Apple Music

## Referencia y límite de la validación

La referencia vigente es la **segunda** imagen adjunta («six thirty», Apple Music). La primera es el estado anterior de la app: portada menor, metadatos 17/12 sustituidos en su momento por 14,5/12, botones dentro de círculos translúcidos y letras a 31 pt bold.

Los valores de la solicitud se han tomado como objetivos de calibración. **No se midió la imagen con un analizador de píxeles** ni se extrajeron del artwork los colores hex citados: son muestras visuales.

Los cambios están aplicados en el reproductor real y el proyecto compila. Se ejecutaron lint, la comprobación aritmética del layout y las pruebas unitarias del paquete. **No hay captura nueva del build ni acceso visual al simulador desde estas herramientas**, así que no se ha hecho la comparación lado a lado ni se certifica la tolerancia de ±2 pt, el contraste efectivo de cada frase ni los 60 FPS.

## Cambios respecto al estado anterior

| Elemento | Antes | Ahora |
|---|---|---|
| Tirador | 54 × 5 pt, blanco al 50 %, con caja de 44 pt en el layout | 60 × 4 pt, blanco al 45 %, solo 4 pt de alto en el layout |
| Portada | 66 pt, radio 7,5 | 72 pt, radio 9,5 continuo, `ArtworkImage` sin sombra |
| Título | 14,5 semibold | 17 bold, tracking −0,2 |
| Artista | 12 regular al 60 % | 15 medium al 76 % |
| Botones | Círculos de 30 pt translúcidos, centros a 44 pt | Símbolos sin fondo, centros a 48 pt |
| Letras | 31 bold, `lineSpacing` 0,5 | 34 heavy, tracking −0,4, interlineado calculado |
| Frases | Separación 21 pt | 28 pt |
| Frase activa | 68 pt bajo el viewport | Compensada por la métrica de la fuente: tinta a 241 pt |
| Blur y opacidad | Tabla anterior más generosa | Tabla de la referencia, con asimetría anterior/posterior |
| Fondo | Sin capa de profundidad | Mismo muestreo del artwork más oscurecimiento progresivo |

## Valores implementados

Todos son puntos lógicos para 393 × 852. La escala es `clamp(width / 393, 0.85, 1.12)`; el margen y la portada escalan con ella, y el texto con Dynamic Type.

### Tirador y encabezado

| Parámetro | Valor |
|---|---:|
| Margen horizontal | 32 pt |
| Tirador | 60 × 4 pt, radio 2, blanco al 45 % |
| Inicio visible del tirador | Y = 66 pt (área segura + 7 pt) |
| Hueco tirador–portada | 22 pt |
| Portada | 72 × 72 pt, esquinas continuas de 9,5 pt |
| Y de la portada | 92 pt |
| Portada → metadatos | 12 pt |
| Inicio de metadatos | X = 116 pt |
| Título | 17 pt bold, tracking −0,2, blanco |
| Artista | 15 pt medium, blanco al 76 % |
| Separación título/artista | 1,5 pt |
| Estrella | `star`/`star.fill`, 24 pt semibold, blanca |
| Opciones | `ellipsis`, 22 pt bold, blanca |
| Centros de los botones | 297 y 345 pt, 48 pt entre ellos |
| Target táctil | 44 × 44 pt, invisible |
| Encabezado → viewport | 1 pt |

El tirador conserva su botón de cierre: la cápsula mide 4 pt de alto, pero el área táctil sigue teniendo 44 pt alrededor. Los botones no llevan `.background`, ni círculo, ni `.glassEffect`; los targets invisibles amplían el área táctil.

El bloque de metadatos y los dos símbolos quedan centrados con la portada por el `HStack`; no hay centrados independientes.

### Geometría calculada (no captura)

393 × 852 pt, área segura superior de 59 pt:

| Elemento | Referencia | Aritmética del layout |
|---|---:|---:|
| Tirador | Y = 66 | 66 |
| Portada | (32; 92), 72 pt | (32; 92), 72 pt |
| Inicio metadatos | X = 116 | 116 |
| Ancho de composición | 329 pt | 329 pt |
| Inicio del viewport | 165 pt | 165 pt |
| Tinta de la frase activa | Y = 241 (28,3 %) | viewport + 76 |
| Final de la frase anterior | 178–203 | ≈ 204 |
| Centros de los botones | 297 / 345 | 297 / 345 |

La compensación de la tinta usa `ascender − capHeight` de la misma fuente escalada usada para dibujar el texto, de modo que el frame se coloca por encima y la primera mayúscula cae a 76 pt del viewport. Si el lector cambia el tamaño de texto, la compensación se recalcula.

## Tipografía de las letras

- SF Pro del sistema, diseño `default`, 34 pt heavy, tracking −0,4, alineación izquierda.
- Interlineado: se calcula para que el paso entre líneas base sea 41 pt, restando la altura de línea real de la fuente. Con 34 pt ronda 0,4 pt adicionales, no 41.
- Separación entre frases: 28 pt entre frames.
- Paso entre dos bloques de dos renglones: ≈ 107–110 pt, como la referencia.
- Anchura de texto: 329 pt. Los saltos de línea son naturales; ninguna frase se escala para encajar (`minimumScaleFactor` no se usa).
- La altura de cada bloque procede de su contenido y su wrapping; no hay alturas fijas ni saltos manuales.

## Frente de relleno palabra por palabra

Se conserva la arquitectura de dos capas idénticas: la frase pendiente al 45 % y la misma copia en blanco. Lo que
revela la copia blanca ya no es un corte recto ni bandas: es una máscara alfa horizontal con degradado.

- `fillFeatherWidth` = 12 pt del tamaño renderizado (proporcional a la fuente, no al ancho de la palabra).
- La rampa se centra en el frente y solo se acorta en el final de cada fragmento: `end = min(ancho, frente + pluma/2)`,
  `start = end − pluma`. Al empezar una palabra la rampa se recorta en su primer punto, así que entra oscura y se
  ilumina progresivamente; al llegar al final del fragmento el renderizador dibuja sin máscara, sin residuo semitransparente.
- Curva smoothstep: 100 % / 84 % / 50 % / 16 % / 0 % en 0 / 25 / 50 / 75 / 100 % de la rampa.
- La máscara se crea con `GraphicsContext.clipToLayer` y un `Shading.linearGradient`, por lo que solo cambia la
  opacidad de la copia blanca: los bordes de las letras siguen nítidos y no se aplica blur, glow ni escalado.
- Sigue el mismo reloj (`Playhead` a 30 Hz y los timestamps existentes), sin animación acumulativa ni spring; al
  pausar, el frente queda exactamente donde está. Las palabras completadas o sin empezar se dibujan sin máscara.

## Desenfoque y opacidad

El blur no crece con el índice: se calcula con la geometría real de cada bloque, medida después del wrapping. La
distancia es el hueco entre el borde inferior de la frase activa y el borde superior de la inactiva (y el equivalente
hacia arriba), siempre en el mismo espacio de coordenadas del contenido.

| Parámetro | Valor |
|---|---:|
| Frase activa | 0 pt, opacidad 1,00 |
| Blur mínimo / máximo de las inactivas | 1,5 / 4,5 pt |
| Inicio / final de la progresión | 4 % / 55 % de la altura del viewport |
| Curva | smoothstep, con clamp a ambos límites |
| Opacidad cercana / lejana | 0,46 / 0,33 |

Todas las líneas visuales de una misma frase comparten la intensidad, de modo que el wrapping nunca añade blur, y
ninguna cantidad de frases cortas en pantalla lo acumula: dos frases en la misma posición visual se ven igual. En
lectura manual, VoiceOver o Aumentar contraste el blur se retira y las inactivas quedan al 70 %.

## Máscaras

- Superior: alfa 0 en el borde del viewport, 0,65 a la mitad de una rampa de 50 pt y 1 al terminarla; acaba antes de la tinta activa (215 frente a 241).
- Inferior: opacidad 1 hasta el 84 % del viewport, luego 0,5, 0,08 y 0 antes del final; si el bloque activo es muy alto la rampa se retrasa hasta el 96 %.
- Ninguna máscara toca la cabecera ni la portada, y no se superpone ningún rectángulo.

## Movimiento

- **Un solo motor.** El contenido se desplaza únicamente con `proxy.scrollTo` y el spring del panel (respuesta 0,6 s,
  amortiguación 1, `blendDuration` 0,12 s). La primera colocación no se anima. No hay ningún `CADisplayLink` que
  escriba `contentOffset`, ni temporizadores por frase.
- **Anticipación**, solo con sincronización real por palabra: la ventana va de 260 a 520 ms (420 ms de referencia),
  escala con la raíz de la distancia real y se limita al 45 % del intervalo entre frases. Al empezar la ventana, en la
  misma transacción, el campo toma la frase entrante y el contenido hace su spring, dimensionado para estar al 99,5 %
  cuando se enciende la primera palabra de esa frase. El relleno no se adelanta nunca: sigue al timestamp.
- **Bloques escalonados.** La frase que llega se coloca con el spring del panel y sin retraso, así que está en su sitio
  al encenderse su primera palabra. Las frases cercanas al viewport se dibujan además con el retraso que tendría su propia
  trayectoria: 50 ms base, rango 22–66 ms, incremento que se reduce ÷1,07 debajo de la llegada y ÷1,15 por encima, con
  topes de 195 ms, del 42 % de la ventana y de la sala que deje el movimiento siguiente. La trayectoria de cada bloque es
  el 49 % de la distancia del movimiento según sus dos springs, limitada suavemente (`tanh`) al 82 % del hueco entre
  bloques: la onda se ve, se gradúa con la distancia y nunca cierra el hueco. Medido con los tokens reales: 0 / 10 / 16 /
  18 pt para las filas 0–3 (antes 0 / 9 / 14 / 16, un 11–14 % más), todas volviendo a 0. La duración del desplazamiento
  no cambia: el reloj de los bloques se dimensiona con el retraso y el spring del panel, y la ventana musical sigue siendo
  la misma.
- **Por qué antes no se veía**, comprobado en esta máquina y en el código ejecutado:
  1. Dos cambios de estado animados sobre la misma vista —o encadenados con `onChange`— SwiftUI los ejecuta como **una**
     animación: la diferencia se cancela y el bloque no se mueve (medido: 0 pt). Por eso el primer escalonado, basado en
     dos canales, era invisible.
  2. Una curva construida dentro del cierre de `keyframeAnimator` no es necesariamente la de cada movimiento; el bloque
     usaba la del primero.
  3. El movimiento entero colgaba de `LyricsPrediction.plans`, que exigía que las palabras de una frase unidas carácter a
     carácter fuesen **idénticas** a su línea y que la frase anterior tuviera timing por palabra. Cuando eso fallaba no
     había plan, y sin plan no había ni anticipación ni escalonado: el panel hacía el scroll normal. Ahora el timing
     compara solo letras (el espaciado del proveedor no cuenta), cada frase se mide por sí misma y la onda tiene su
     propio movimiento de reserva aunque no haya plan.
  4. El desplazamiento por bloque era un **único valor compartido** en la versión de carry (±6 pt alternos): todas las
     frases se movían igual, así que no había ninguna diferencia relativa que ver.
- **Un solo canal animado.** Un reloj lineal por movimiento (`journey`) y una vista `Animatable` por bloque que lee su
  retraso, su distancia y el spring del panel **mientras corre**: nada se captura al aparecer la fila. Medido con los
  tokens reales en un `ScrollView` que se desplaza animado: 0 / 9 / 14 / 16 pt para las filas 0–3, todas terminando
  en 0, y siguiendo los valores nuevos en el segundo movimiento (18 → 7 pt).
- **El relleno, aislado.** Ninguna animación implícita abarca la fila: el trazador de palabras se dibuja bajo
  `.transaction { $0.animation = nil }`, que solo alcanza a ese texto (el desplazamiento, el blur y la opacidad se aplican
  fuera), así que el frente y el feather siguen al timestamp fotograma a fotograma.
- **Modo de comprobación.** Ajustes ▸ Reproducción ▸ «Exaggerate the wave» (guardado en `lyricsDiagnostics`): retrasos
  de 150 ms base y 450 ms acumulados, recorrido del 160 % de la distancia, límite del 240 % del hueco y el
  desplazamiento de cada frase escrito encima en puntos. No es un aspecto, es una comprobación, y apagado no cambia nada.
- **Blur y opacidad** van en el mismo spring retrasado de cada bloque, así que el aspecto cambia cuando la frase se mueve.
- **Blur espacial afinado.** El mínimo sigue en 1,5 pt y el máximo baja de 4,5 a 4,0: solo cambian las frases más
  alejadas, que eran las que se leían como manchas; la interpolación sigue siendo smoothstep sobre la distancia geométrica
  real (4 % → 55 % del viewport), y la opacidad no se toca (46 % cerca, 33 % lejos).
- **Entrada de la frase que llega.** Su blur y su opacidad ya no cambian de golpe al tomar el campo: se interpolan con su
  propio recorrido por una curva cúbica monótona, `sharpness(p) = p · (0,3333 + 2,2667 p − 1,6 p²)`, que da 20 % a un
  cuarto del recorrido, 53 % a la mitad, 85 % a tres cuartos y 100 % al final. Empieza en el aspecto que tenía como fila
  inactiva (medido contra la frase anterior, geometría real) y termina sin blur, así que está nítida al encenderse su
  primera palabra. La fila no anima su propio blur en paralelo (`entering`): el bloque es el único dueño de la entrada, y
  la frase que ya se está cantando conserva su tratamiento hasta que cambia la línea musical.
- **La frase que se está cantando** sigue nítida hasta que cambia la línea musical, aunque el campo ya esté en la
  siguiente; la saliente se atenúa después, con su propia curva. Ninguna frase se difumina mientras aún tiene palabras
  rellenándose.
- **Lectura manual:** al arrastrar se suspende la anticipación y el escalonado, el contenido sigue al dedo con su
  inercia nativa y los springs en vuelo terminan solos sin corrección visible. El seguimiento vuelve 4 s después de que
  la lista se detenga, con una sola transición; con VoiceOver no hay retorno temporizado y existe la acción «Follow
  current lyrics».
- **Seek, pausa y cambio de canción:** el seek recoloca con el spring del panel y recalcula el estado desde el nuevo
  tiempo; en pausa no se inicia ninguna anticipación nueva; al cambiar de canción el panel se reconstruye y no queda
  ningún estado de la anterior.
- **Reduce Motion** elimina estas animaciones y detiene la deriva del fondo. Las lyrics estáticas conservan el
  comportamiento anterior. Las sincronizadas solo por línea usan **el mismo** motor escalonado, sin anticipación: ver
  «El mismo movimiento para las lyrics por línea» más abajo.

## Fondo

Se conserva el muestreo del artwork ya existente (9 regiones gaussianas solapadas, `MeshGradient` 3×3) y se añade la capa tonal de profundidad sobre el fondo, nunca sobre la cabecera ni las letras:

| Altura | Negro |
|---|---:|
| 0 % | 0,10 |
| 30 % | 0,12 |
| 55 % | 0,17 |
| 75 % | 0,25 |
| 100 % | 0,32 |

La deriva sigue siendo un ciclo de 16 s y el cruce entre canciones de 0,9 s. Sin artwork: gris neutro, no negro ni la paleta de la canción anterior.

## Pendiente y no verificado

- **Indicador de contenido explícito:** `Track`, `AlbumRef` y el resto del modelo no llevan ningún dato de contenido explícito, y la API actual no lo expone. No se ha añadido la «E» porque exigiría inventar metadatos. Si se añade el campo al modelo, el indicador va junto al título con 12–13 pt, fondo blanco grisáceo y 5 pt de separación.
- No se ha podido comparar una captura nueva con la referencia, así que no se afirma coincidencia pixel-perfect. Tampoco se han medido el contraste efectivo por frase, el aspecto real del blur ni los FPS.
- La comprobación del contraste de la paleta y de la aritmética es estática; la interacción (scroll manual, tap, cierre por arrastre, seek) no se ha probado en pantalla.

## Pruebas ejecutadas

- Compilación Debug para el simulador: correcta.
- `scripts/lint.sh`: correcto.
- `scripts/check-lyrics-layout.swift`, compilado con los tokens reales: tirador a 66, portada en (32; 92) de 72 pt, viewport a 165, metadatos a 116, botones a 297/345 con targets de 44, tinta activa a 241 (28,3 %), frase anterior ≈ 204, tabla de énfasis, máscara y paso de bloques ≈ 107.
- `scripts/check-lyrics-prediction.swift`: ventana y fecha límite, asentamiento del spring, un solo movimiento por frase, cola del relleno y respaldo por línea. Añade el escalonado con los tokens reales: la frase entrante no espera, el retraso crece con la distancia sin acumularse, está acotado por la sala y por el 42 % de la ventana, el bloque solo va por detrás, el límite suave nunca se supera, vuelve a su sitio y la onda se gradúa. Añade la tolerancia del timing y la curva de entrada: 0 / 20 / 53 / 85 / 100 % en 0 / 25 / 50 / 75 / 100 % del recorrido, monótona y sin pasos, con los extremos exactos (blur 0 y opacidad 1 al final, el aspecto inactivo al principio).
- `scripts/check-lyrics-carry.swift`: monta SwiftUI real en un `NSHostingView` y lee los frames publicados. Demuestra que el desplazamiento de un bloque es solo visual (el lector y el marcador de `scrollTo` conservan la posición del layout: 50 en vez de 74), que dos canales animados sobre una vista no mueven el bloque (0 pt), y que la vista `Animatable` de producción sí (0 / 9 / 14 / 16 pt, siguiendo valores nuevos tras aparecer).
- `scripts/check-lyrics-scroll.swift`: monta un `ScrollView` real que se desplaza con `scrollTo` animado mientras las filas llevan su propia trayectoria, y lee la separación entre dos filas consecutivas fotograma a fotograma: sin trayectoria no cambia (50 pt), con ella se abre y se cierra. Es la condición de un iPhone, medida en esta máquina; no sustituye a grabar la pantalla del teléfono.
- `swift test --package-path Packages/YTMKit --filter 'ArtworkPaletteTests|LyricsTests|PlayerControllerTests'`: ya ejecutado sobre esta misma base de código de letras.

```sh
xcrun swiftc App/Sources/NowPlaying/LyricsLayout.swift App/Sources/NowPlaying/LyricsSweep.swift \
  scripts/check-lyrics-layout.swift -o /tmp/check-lyrics && /tmp/check-lyrics
xcrun swiftc App/Sources/NowPlaying/LyricsPrediction.swift App/Sources/NowPlaying/LyricsLayout.swift \
  App/Sources/NowPlaying/LyricsSweep.swift scripts/check-lyrics-prediction.swift -o /tmp/check-prediction && /tmp/check-prediction
xcrun swiftc -parse-as-library scripts/check-lyrics-carry.swift App/Sources/NowPlaying/LyricsLayout.swift -o /tmp/check-carry && /tmp/check-carry
xcrun swiftc -parse-as-library scripts/check-lyrics-scroll.swift -o /tmp/check-scroll && /tmp/check-scroll
```

## Archivos modificados en esta intervención

| Archivo | Cambio |
|---|---|
| App/Sources/NowPlaying/LyricsLayout.swift | Tokens de letras: medidas, tipografía, blur, opacidad, máscaras y fondo |
| App/Sources/NowPlaying/NowPlayingScreen.swift | Altura real del tirador y huecos del encabezado de letras |
| App/Sources/NowPlaying/PlayerBar.swift | Encabezado de letras: portada 72, metadatos 17/15, símbolos sin círculo y tirador 60 × 4 |
| App/Sources/NowPlaying/LyricsPanel.swift | Tipografía 34 heavy, tracking, interlineado calculado, separación 28, tablas de blur y máscara |
| App/Sources/NowPlaying/PlayerBackdrop.swift | Capa de oscurecimiento progresivo en letras |
| scripts/check-lyrics-layout.swift | Comprobación de los nuevos tokens y de la geometría |
| docs/lyrics-fidelity-audit.md | Este informe |

No se han modificado los controles inferiores, el audio, la cola, los proveedores de letras, los timestamps ni la persistencia de favoritos. No se añadió Dolby Atmos y no se han hecho commits.


## Auditoría del motor de palabra por palabra

### Qué ejecuta la app

- **Reloj musical, uno.** `PlaybackClock.position(at:)` se lee con `mach_absolute_time()`, avanza con la velocidad real y se detiene cuando el motor se queda sin sonido programado. `Playhead` (en `MiniPlayer.swift`, `TimelineView(.animation)`) lo muestrea; no hay acumulación por fotograma, así que 120, 60, 30 o 15 Hz dan el mismo instante, y un fotograma perdido muestra el tiempo que le tocaba.
- **Canal espacial, uno.** El contenido se mueve únicamente con `proxy.scrollTo` dentro de `withAnimation`; cada bloque lleva además una vista `Animatable` (`BlockMotion`) que dibuja su propia trayectoria como `distancia · 0,49 · [P(t) − P(t − espera)]`, con `P` la respuesta del spring críticamente amortiguado y un límite suave `tanh` al 82 % del hueco entre bloques. No hay `CADisplayLink`, ni `KeyframeAnimator`, ni escrituras de `contentOffset`, ni temporizadores por frase.
- **Un solo reloj animado** (`journey`), que sólo toma valores enteros entre movimientos: por eso cada movimiento empieza en fracción 0 y ninguna constante cambia a mitad de vuelo.
- **Canal de apariencia.** `LyricsWordState` decide nitidez y opacidad; la frase entrante las recorre con un cúbico monótono y las demás con el mismo spring retrasado de su bloque. La frase que aún se canta está protegida: nunca se difumina.
- **Relleno.** `SungFill` depende sólo del tiempo musical y vive bajo `.transaction { $0.animation = nil }`, así que ninguna animación espacial lo alcanza.

### Defectos confirmados y corregidos

| # | Defecto | Corrección |
|---|---|---|
| 1 | El movimiento se condicionaba a `timings` (anticipación) y no a `wordTimings` (relleno): una frase con palabras válidas pero sin fecha límite inequívoca apagaba **toda** la cascada del panel, en silencio y contra lo que decía su propio comentario | `wave(focus:plans:)` se decide por el timing del relleno; desde la extensión por línea, por `lyrics.isSynced` |
| 2 | Si los timestamps de línea no venían ordenados, `LyricsPrediction` descartaba **todos** los `wordTimings`: una sola marca mala convertía una canción palabra-por-palabra en una de línea | el orden se exige sólo para compartir fechas límite; el relleno ya no depende de él |
| 3 | Al abrir el panel, el `onChange(initial: true)` llamaba a `start()` antes de la primera colocación: la cascada arrancaba en el primer fotograma, con el contenido aún sin colocar | un movimiento exige `placed`; la apertura se dibuja quieta |
| 4 | Tocar la pantalla durante un movimiento lo cortaba en seco (`rest()` y `wave()` devolvía nil en lectura manual): cada bloque visible saltaba a su sitio de golpe, hasta ~20 pt | la onda pertenece al campo, no al modo de lectura; el movimiento en vuelo termina y sólo se suspenden los nuevos (por `following`) |
| 5 | La espera de cada bloque se derivaba del campo (`focus`), que cambia por motivos ajenos al reloj (un dedo, una reanudación): recalcularla a mitad de vuelo desplazaba todos los bloques | se deriva del ancla (`anchored`), que cambia exactamente cuando empieza un movimiento |
| 6 | Un seek lejano hacía volar el contenido por toda la canción sobre el spring de scroll | a más de pantalla y media se coloca sin animación |
| 7 | Sin plan, la ventana era siempre 420 ms: en una canción rápida los bloques seguían viajando cuando empezaba el movimiento siguiente | `startWindow` la acorta a 0,6 del hueco hasta el onset siguiente |
| 8 | `LyricsPrediction.participates` no lo usaba la app | eliminado |

### Cifras medidas (no estimadas)

- Filas 0–3 de un movimiento de referencia: **0 / 10 / 16 / 18 pt** de desfase, todas volviendo a 0, medidas en una vista real de SwiftUI alojada.
- La frase entrante no se retrasa: **0,00 pt** en el instante de su primera palabra.
- El reloj de un movimiento termina **siempre** antes de que empiece el siguiente: `span ≤ 1,247 · ventana` y el hueco es `≥ 2,22 · ventana` (la ventana nunca pasa del 45 % del intervalo entre frases), así que el residuo en el reinicio es exactamente 0 y la cascada no deja deudas.
- En el onset, el spring del panel está al **99,57 %** de su recorrido: 0,43 % de la distancia (0,3 pt para una frase de una línea, 0,8 pt para una de cuatro), con velocidad residual del 2,9 % de la media. La nitidez en ese instante es 99,98 % (blur 0,001 pt).

### Pruebas ejecutadas

- `xcode_build`: compilación correcta para el simulador.
- `scripts/lint.sh`: correcto.
- `scripts/check-lyrics-prediction.swift`: ventana y fecha límite, asentamiento, escalonado, tolerancia de timing, curva de entrada, y **nuevas**: secuencia de movimientos a intervalos de 0,12 a 3 s (ningún movimiento se solapa, residuo < 0,5 pt al reiniciar), lectura del reloj a 120/60/30/15 Hz con fotogramas perdidos (el tiempo se recupera exacto, sin acumular), forma de la trayectoria (un solo pico, nunca cierra el hueco, 0 en ambos extremos) y el relleno de un proveedor desordenado.
- `scripts/check-lyrics-word-state.swift`: invariantes de estado, más **nuevo**: la frase sin plan no se prepara (la curva de respaldo del view la anima, no hay corte) y el relleno lee el reloj con independencia del campo, a cualquier frecuencia.
- `scripts/check-lyrics-layout.swift`: tokens, geometría, énfasis espacial, feather y barrido.
- `scripts/check-lyrics-carry.swift`: en SwiftUI real alojado, dos canales animados sobre una vista **no** mueven el bloque (0 pt), un solo canal sí, y el desplazamiento de un bloque es sólo visual (los marcadores de `scrollTo` conservan la posición del layout).
- `scripts/check-lyrics-scroll.swift`: dentro de un `ScrollView` con `scrollTo` animado, la separación entre dos filas se abre y se cierra (50 → 150 → 48 pt): la trayectoria propia **se presenta** dentro del scroll en esta máquina.
- `scripts/check-lyrics-presentation.py`: sonda de píxeles sobre la fila de producción: ningún píxel blanco antes de la primera palabra, relleno monótono, y la onda no oscurece ni un píxel del texto ya rellenado.

### Límites de esta auditoría

- No hay captura de iPhone ni del simulador desde estas herramientas: nada de lo anterior certifica el aspecto en pantalla, sólo la aritmética, el estado y la presentación en macOS.
- El spring de SwiftUI y el reasentamiento de su scroll no son medibles desde aquí; se validan por su modelo analítico (amortiguación 1, respuesta 2π/ω) y por las cifras anteriores.
- El último fotograma del reloj de un movimiento cae en un valor entero (fracción 0): el bloque vuelve a su sitio exacto con un escalón ≤ 0,4 pt.
- Una frase cuyo onset es ambiguo respecto de su línea conserva el relleno y la onda, pero **no** la anticipación: sin fecha límite inequívoca no se adelanta el desplazamiento, por diseño.


## El mismo movimiento para las lyrics por línea

### Qué lo impedía

El motor espacial nunca fue exclusivo del relleno, pero tres condiciones lo ataban a él:

1. `wave(focus:plans:)` exigía `lyrics.isWordSynced` y `wordTimings[focus] != nil`. Sin palabras, `wave` devolvía
   nil: no había `Move`, ni `BlockMotion`, ni spring retrasado en `appearance()`.
2. `block(index:…)` envolvía la fila en `BlockMotion` **solo** si `wordTiming(index) != nil`, así que una frase
   sincronizada por línea no tenía canal propio de movimiento.
3. `startWindow(to:plans:)` sin plan devolvía la ventana de referencia de 420 ms, que para una canción por línea no
   mira el hueco hasta la frase siguiente y podía solapar dos cascadas.

### Cómo queda separado

| Capacidad | Depende de | Dónde |
|---|---|---|
| Movimiento escalonado | `lyrics.isSynced` — línea o palabra | `wave`, `block`, `appearance` |
| Relleno progresivo | `lyrics.isWordSynced` y `wordTimings[index]` | `wordTiming(index)`, `LyricRow` |
| Scroll anticipado | `plans` no vacío: palabra **y** onset inequívoco | el ticker de `.background` y `advance` |

`advance` es el único sitio que inicia un movimiento antes de tiempo, y sólo lo alcanza el ticker de anticipación, que
sólo se construye `if !plans.isEmpty`. Para lyrics por línea `plans` está vacío en todo viewport y a toda velocidad
(comprobado), así que ahí `advance` es inalcanzable y el único arranque es `onChange(of: current)`: el propio
timestamp de la línea. La anticipación no se ha relajado, se ha quedado donde estaba.

### La ventana reactiva

`LyricsLayout.reactiveWindow(gap:)` es la única política nueva: la ventana de referencia, acortada a seis décimos del
hueco hasta la frase siguiente (`gapToNextPhrase`, que usa el primer word onset cuando la predicción lo tiene y el
timestamp de línea cuando no). Como el reloj propio de un bloque vale como mucho 1,25 ventanas, el movimiento termina
antes de que llegue la frase siguiente: `span ≤ 0,748 · hueco`, con un 25 % de margen, a cualquier intervalo. Es
duración, no anticipación: esa información jamás adelanta un movimiento.

### Lo que comparten ambas modalidades

`journey`, `BlockMotion`, `stagger`, `lag`, `transitionResponse`, `motionAnimation`, `wait(index:window:room:)`
(anclado), `start`, `settle`, `distant`, el blur y la opacidad con el mismo spring retrasado, y el límite `tanh` al
82 % del hueco. No hay una segunda implementación: lo único distinto es qué reloj decide que la frase cambió y cuándo
se llama a `start`.

### Medido

- Movimiento por palabra, sin cambios: filas 0–3 a **0 / 10 / 16 / 18 pt**, todas a 0.
- Movimiento por línea, ventana reactiva de un hueco de 0,6 s (**360 ms**): filas 1 y 3 a **10 y 18 pt**, todas a 0.
- Componente real de producción, fila sin palabras (`timing: nil`), renderizada fotograma a fotograma: la tinta sube
  `137 → 142 → 150 → 152 → 147 → 140 → 137` filas de píxel, es decir **15 pt de recorrido** y vuelta exacta a su sitio.
- Sin anticipación en por línea: `plans` vacío en 3 viewports × 4 velocidades, y `anticipation` nil en cada centésima
  entre 39 y 44 s con el fixture A 40 / B 42 / C 43,5.
