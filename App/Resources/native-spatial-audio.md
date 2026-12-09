# Spatialize Stereo nativo: integración y diagnóstico de Lily

## Estado de esta entrega

Esta entrega **no certifica que Fijo o Seguimiento de cabeza sean ya audibles en AirPods**. No hay un iPhone con AirPods conectado al entorno de pruebas. Implementa la primera fase segura solicitada: corrección de un error real de activación, validación del contrato PCM de SoundUnit y diagnóstico exportable con comparaciones reversibles del grafo. La causa del síntoma espacial sigue sin estar demostrada.

No se ha migrado la salida ni se ha añadido un efecto espacial. No se ha añadido `setSupportsMultichannelContent(true)`, una distribución multicanal, permisos de movimiento ni entitlements espaciales. No se han publicado commits ni cambiado identificadores o firma.

## 1. Causa y nivel de certeza

| Hallazgo | Evidencia y certeza | Acción |
|---|---|---|
| `activate()` atrapaba el error de AVAudioSession sin comunicarlo al llamador; `load` y `resume` podían continuar | Confirmado en el código leído antes del cambio. Es un defecto de integración, **no una causa demostrada del síntoma espacial** | Ahora devuelve éxito/fallo; no se inicia/reanuda el audio tras un fallo. Se mantiene la canción y posición para un reintento explícito y se informa al usuario |
| El render de SoundUnit presupone dos planos Float32, pero no rechazaba otros formatos al negociar sus buses | Confirmado por inspección. No se ha observado una negociación incorrecta en un iPhone | Validación de formato y estructura antes de procesar. PCM válido conserva exactamente el mismo DSP |
| No había observación ni exportación de las capacidades espaciales | Confirmado | Captura opt-in de notificaciones, sesión, ruta y Audio Unit real |
| Ausencia de `setSupportsMultichannelContent(true)` | **No es un fallo probado ni un interruptor de Spatialize Stereo** | Se conserva la declaración estéreo real |
| La salida concreta del AVAudioEngine no recibe el tratamiento multimedia esperado | Hipótesis pendiente de dispositivo | Identificación pública de su Audio Unit y comparaciones A–D |
| SoundUnit o los efectos voluntarios reducen la diferencia perceptible | Hipótesis. El callback neutro conserva L/R en pruebas | Comparar A/B/C con el mismo pasaje |
| El vídeo silenciado interfiere con la integración del sistema en iOS 26 | Hipótesis, no demostrada | Prueba controlada con Moving art activado/desactivado. No se eliminan ni modifican las portadas |

La auditoría anterior atribuía demasiado peso al soporte multicanal. WWDC21 explica que esa declaración anuncia la disponibilidad de contenido multicanal; WWDC23 explica que AudioQueue/AURemoteIO participan mediante el registro Now Playing. Ninguna de esas afirmaciones prueba por sí sola el tratamiento de la salida concreta de Lily.

## 2. Arquitectura original y resultante

La ruta predeterminada no cambia:

```text
HTTP/caché/descarga local
  → StreamLoader + demultiplexor WebM/MP4
  → PacketDecoder / AVAudioConverter (AAC u Opus → Float32 planar)
  → Track (estéreo; mono de fuente se presenta en ambos lados)
  → scheduler PCM / normalización / Crossfade / Automix / WSOLA
  → AVAudioPlayerNode
  → AVAudioMixerNode
  → AVAudioUnitVarispeed, sólo cuando la velocidad no es 1×
  → SoundUnit: EQ → Stereo → Limiter
  → AVAudioOutputNode
  → sistema / ruta seleccionada por el usuario
  → AirPods, AirPlay, altavoz, etc.
```

La etapa espacial nativa, **si el sistema la aplica**, es posterior a la señal final entregada por Lily. No se espacializan A y B individualmente.

`AudioGraph.connectOutput()` utiliza la frecuencia de la salida, con 48 kHz como respaldo cuando aún no hay una frecuencia válida. Los 48 kHz del constructor de SoundUnit son un formato inicial, no una frecuencia fija durante toda su vida: `allocateRenderResources()` toma la frecuencia de su bus de salida.

No hay dos salidas físicas simultáneas. Al solicitar una comparación, el motor detiene el grafo anterior antes de construir otro; no se usa un tap para capturar una salida silenciosa ni un renderer paralelo.

## 3. APIs públicas y fundamento oficial

Consultadas durante este trabajo:

- [WWDC23, Enhance your app’s audio experience with AirPods](https://developer.apple.com/videos/play/wwdc2023/10233/), especialmente 12:52–13:33: AVPlayer y AVSampleBufferAudioRenderer; AURemoteIO/AudioQueue en iOS/tvOS mediante Now Playing, sin API espacial propia.
- [WWDC21, Immerse your app in Spatial Audio](https://developer.apple.com/videos/play/wwdc2021/10265/): formatos permitidos, preferencias del usuario y diferencia entre capacidad de ruta y oferta multicanal.
- [AVSampleBufferAudioRenderer](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer).
- [allowedAudioSpatializationFormats](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer/allowedaudiospatializationformats): `.monoAndStereo` admite estéreo válido o dos canales sin layout explícito; binaural es un caso diferente. El valor predeterminado del renderer es multichannel.
- [Playing custom audio with your own player](https://developer.apple.com/documentation/avfaudio/playing-custom-audio-with-your-own-player).
- [Implementing flexible enhanced buffering](https://developer.apple.com/documentation/avfoundation/implementing-flexible-enhanced-buffering-for-your-content).
- [Becoming a now playable app](https://developer.apple.com/documentation/mediaplayer/becoming-a-now-playable-app).
- [isSpatialAudioEnabled](https://developer.apple.com/documentation/avfaudio/avaudiosessionportdescription/isspatialaudioenabled).
- [spatialPlaybackCapabilitiesChangedNotification](https://developer.apple.com/documentation/avfaudio/avaudiosession/spatialplaybackcapabilitieschangednotification).
- [AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine) y [manual rendering](https://developer.apple.com/documentation/avfaudio/avaudioengine/enablemanualrenderingmode(_:format:maximumframecount:)).
- [Renderer auto-flush](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorendererwasflushedautomaticallynotification).
- [AVSampleBufferAudioRenderer.Receiver](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer/receiver).

Se inspeccionaron las cabeceras reales de iPhoneOS27.1.sdk para AVAudioIONode, AVAudioSession, AVPlayer, AVSampleBufferAudioRenderer y AVSampleBufferRenderSynchronizer. `swift-api-digester` confirmó en ese SDK las sobrecargas de `sampleBufferReceiver(adding:)` para audio y vídeo. Receiver es iOS 27+, **no iOS 26**. Una futura salida basada en él necesitaría una ruta disponible en iOS 26; no se ha introducido esa migración sin validación.

El diagnóstico usa `AVAudioIONode.withAudioUnit` donde está disponible y `audioUnit` en iOS 26; dentro del acceso permitido lee `AudioComponentInstanceGetComponent` / `AudioComponentGetDescription`. No modifica propiedades de la Audio Unit. Sus campos tipo/subtipo/fabricante los informa el iPhone: este informe no inventa que sean `auou/rioc/appl`.

## 4. Sesión y registro multimedia

Se conserva:

```swift
try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
try AVAudioSession.sharedInstance().setActive(true)
```

- Sólo se considera activada tras éxito. Un fallo no arranca ni reanuda el audio.
- Se mantiene la invalidación existente de `isActive` ante interrupciones y reinicio de servicios.
- No se desactiva/reactiva la sesión por una preferencia espacial.
- Los observadores espaciales nuevos sólo leen y registran; no buscan, no reconstruyen y no cambian de ruta.
- La recuperación preexistente de `AVAudioEngineConfigurationChange` sigue reconectando y buscando a la posición actual. Si un dispositivo emitiera ese evento al cambiar el tratamiento espacial, aparecerá en el informe; no se ha demostrado ni eliminado ese comportamiento a ciegas.
- El registro sigue siendo `MPNowPlayingInfoCenter.default()` y `MPRemoteCommandCenter.shared()`. No se añade MPNowPlayingSession.
- Now Playing recibe tipo audio, duración, tiempo y velocidad de la infraestructura existente; el diagnóstico exporta sólo esos valores y presencia/estado de comandos, no títulos ni carátulas. Publicar esos datos es necesario, pero el snapshot no permite certificar la arbitrariedad interna del sistema sobre cuál reproductor trata espacialmente.
- No hay cambios en Bluetooth, AirPlay, política de rutas, preferencias de canales o frecuencia.

Las portadas usan AVQueuePlayer silenciado, sin reproducción externa. El checkout ya desconecta ese reproductor del audio del sistema con una API pública en iOS 27. En iOS 26 no se ejecuta esa llamada; no se ha demostrado interferencia en esa versión. `MotionArtworkView.swift` y el artwork de pantalla de bloqueo no se modificaron en esta entrega.

## 5. Cambios por archivo

Rutas relativas a la raíz del proyecto:

| Archivo | Cambio / justificación |
|---|---|
| `Packages/YTMKit/Sources/YTMPlayback/System/AudioSessionController.swift` | Devuelve el resultado de activación, registra fallos y ciclo de sesión; observa preferencias espaciales, ruta, capacidades y vuelta al primer plano sin manipular la reproducción |
| `Packages/YTMKit/Sources/YTMPlayback/System/AudioSessionDiagnostics.swift` (nuevo) | Snapshot de sesión, salida y metadatos multimedia mediante lista explícita de campos no identificativos |
| `Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController.swift` | Comunica al usuario el fallo de activación y devuelve un resultado al transporte |
| `Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+Transport.swift` | Bloquea play/resume tras fallo de sesión; no trata ese fallo como canción dañada ni salta a otra |
| `Packages/YTMKit/Sources/YTMPlayback/Player/PlayerController+AudioDiagnostics.swift` (nuevo) | Reporte exportable y repetición explícita de un pasaje para comparación; conserva selección/estado de pausa y no escribe ajustes |
| `Packages/YTMKit/Sources/YTMAudio/AudioDiagnostics.swift` (nuevo) | Registro opt-in en memoria: máximo 256 eventos, 4096 caracteres por evento, tiempos relativos |
| `Packages/YTMKit/Sources/YTMAudio/AudioPlayer.swift` | Snapshot en la cola del motor; reconstrucción diagnóstica explícita con reaplicación de los ajustes guardados |
| `Packages/YTMKit/Sources/YTMAudio/Engine/AudioGraph.swift` | A–D temporales dentro del mismo grafo, producción por defecto; no crea SoundUnit en C/D; informa errores de arranque |
| `Packages/YTMKit/Sources/YTMAudio/Engine/AudioGraph+Diagnostics.swift` (nuevo) | Inspección pública de la Audio Unit, formatos y latencia; posición musical, generación y frames programados |
| `Packages/YTMKit/Sources/YTMAudio/Engine/PlaybackEngine.swift` | Selección explícita del grafo diagnóstico y eventos de arranque, buffering, handover, fallo y reconstrucción |
| `Packages/YTMKit/Sources/YTMAudio/Sound/SoundUnit.swift` | Rechazo de formatos no soportados; el algoritmo DSP válido no cambia |
| `App/Sources/Settings/AudioDiagnosticsScreen.swift` (nuevo) | Panel oculto, exportación, marcas de escucha introducidas por el usuario y visor del informe |
| `App/Sources/Settings/SettingsScreen.swift` | Entrada por pulsación prolongada de Sound, sin fila o interruptor espacial permanente |
| `App/Resources/native-spatial-audio.md` | Copia idéntica del informe dentro del bundle, para leerlo y compartirlo sin conexión desde el panel |
| `Packages/YTMKit/Tests/YTMAudioTests/Engine/AudioGraphStereoTests.swift` (nuevo) | Comparaciones del grafo real cuando el host dispone de su Audio Unit; tamaño de bloque y límite del log |
| `Packages/YTMKit/Tests/YTMAudioTests/Sound/SoundUnitStereoTests.swift` (nuevo) | Pruebas directas del render de producción y rechazo de layouts incompatibles, sin necesidad de códec |
| `docs/native-spatial-audio.md` | Este informe y protocolo |

Los cambios anteriores de Automix y UI que ya estaban sin commit permanecen intactos. Este trabajo no los descarta ni los atribuye como nuevos.

## 6. Protección de Automix, SoundUnit y relojes

- No se editan `Automix.swift`, `AutomixPlan.swift`, `Crossfade.swift`, `Stretch.swift`, `Track.swift`, `PacketDecoder.swift`, el loader ni `PlaybackEngine+Scheduling.swift` en esta entrega.
- Mismos buffers de 0,5 s, preparación, filtros de transición, curvas, WSOLA y scheduler.
- Mismos contadores, generación contra callbacks antiguos, `PlaybackClock` y mapa de tempo por buffer. No hay reloj de synchronizer adicional ni compensación nueva de latencia Bluetooth.
- No se cambian eventos de handover ni código de letras/Now Playing.
- SoundUnit conserva EQ de diez bandas, crossfeed, width, mono, balance, limitador, orden y memoria de filtros.
- No se duplica normalización, limitador ni volumen digital. No hay nuevos buffers PCM en la ruta normal.
- Los nuevos observadores no corren dentro del callback DSP. El callback sólo añade validaciones constantes de formato/lista; no se añade logging, red, FFT ni asignaciones por bloque.

Las variantes diagnósticas no son backends de producción:

| Variante | Ruta |
|---|---|
| A | Grafo completo y ajustes actuales |
| B | Grafo completo con EQ/estéreo neutros; limitador conservado |
| C | Mismo mixer/varispeed, temporalmente sin SoundUnit |
| D | Player → mainMixer del sistema → OutputNode, a 1× |

Cada selección es una acción explícita que reabre el pasaje y causa una breve interrupción de diagnóstico. No se seleccionan por `isSpatialAudioEnabled`, ni al cambiar Desactivado/Fijo/Seguimiento. Se rechazan comparaciones con `isMixing` activo; no se promete mantener una transición en curso al reconstruir deliberadamente el grafo. Para evaluar Automix se utiliza **A**, sin cambiar de variante. Done restaura A y los ajustes conservados en AudioPlayer; no persiste la variante entre lanzamientos. C/D no tienen limitador: sólo comparar pasajes tranquilos y sin boost, a volumen moderado.

## 7. Pruebas ejecutadas y límites

Entorno: Xcode 27.1 (27A9275), SDK iPhoneOS 27.1, Mac remoto sin simuladores ejecutables ni AirPods. El target sigue siendo iOS 26.0.

### Resultado positivo reproducible

Comando de selección de regresión:

```sh
swift test --package-path Packages/YTMKit --filter 'SoundUnitStereoTests|AudioGraphStereoTests|AutomixTests|AutomixAnalysisTests|AutomixRenderTests|CrossfadeTests|StretchTests|StereoTests|EqualiserTests|EqualiserBandsTests|LimiterTests|PlaybackClockTests|StreamLoaderTests'
```

Salida: **“Test run with 103 tests in 13 suites passed”**, 92,316 s. En esa selección hay **dos funciones de prueba omitidas explícitamente** por falta de la Audio Unit de Apple: `neutralGraphPreservesStereo` y `blockSizeDoesNotChangeTheSignal`. No se cuentan como una validación del grafo completo.

Sí se ejecutó el callback real `SoundUnit.internalRenderBlock`: canal izquierdo solo, derecho solo, dos tonos diferentes, impulsos independientes, canales iguales y señal lateral L=−R; doce ventanas en total entre 44,1 y 48 kHz. Todas respetaron la tolerancia absoluta de muestras **< 1e-6** en configuración neutra y bajo el umbral del limitador. También se ejecutaron los dos casos de rechazo de PCM interleaved y mono.

Se ejecutaron las pruebas existentes de DSP de Automix, render de mezclas, WSOLA, Crossfade, EQ, Stereo, limitador, reloj y loader incluidas en esa selección. Su aprobación es evidencia numérica, **no escucha de espacialización ni de AirPlay**.

### Suite completa: ejecutada, no verde

`swift test --package-path Packages/YTMKit`:

- YTMPlayback: **189 pruebas en 22 suites aprobadas**.
- YTMCore: **298 pruebas en 58 suites, dos fallos** en `ArtworkEdgeTests.carriesTheLowerEdgeAcrossAndDown` y `aVideoFrameIsReadWhereThePlayerShowsIt`. Son áreas sin cambios en esta entrega y ya señaladas en el historial; no se ha hecho una comparación con un checkout limpio para atribuirlas definitivamente.
- YTMAudio: fallos en `Fixtures.swift:62` porque `AVAudioConverter(from:to:)` devuelve nil; además, una prueba existente termina el proceso en la creación de AVAudioPlayerNode con `comp != nullptr`. **La suite de audio completa no termina**, por lo que no hay un total válido de aprobadas ni se afirma que todo el transporte esté validado.

La primera ejecución de las nuevas pruebas del grafo también abortó por esa Audio Unit ausente. Se añadió una comprobación de disponibilidad para omitirlas explícitamente en ese host; siguen ejecutándose donde el componente existe. Como vía alternativa se ejecutó directamente el callback de SoundUnit, sin el player del sistema.

Los fallos iniciales de compilación introducidos durante el trabajo se corrigieron antes de los resultados finales. `scripts/lint.sh`: **Lint passed**.

### No medido / no verificado

- Efecto acústico Fijo/Seguimiento, comparación con Apple Music, cambios en vivo y portadas en iPhone.
- Equivalencia PCM de todo el grafo incluyendo resampling/varispeed: pruebas preparadas parcialmente, pero las nuevas del grafo están omitidas en este host.
- Decodificación→salida de extremo a extremo con fixtures AAC/Opus: bloqueada por capacidades del host.
- Rendimiento CPU, pico de memoria, latencias de arranque/seek, underruns reales y deriva física Bluetooth. Los 92,316 s son duración de pruebas concurrentes, **no una medida de rendimiento de audio**.
- Fallos de activación reales, cambios de ruta, media-services reset y sincronización auditiva de letras en iPhone.
- La instrumentación informa buffering/eventos/frames; no incorpora un contador hardware de underruns, ni un profiler CPU/memoria, ni una sonda acústica.

## 8. Builds e IPA

- `xcode_build`, Debug para simulador: **correcto** después de los cambios finales.
- `zsh scripts/build-ipa.sh`: **Release iPhoneOS arm64 correcto**.
- `zsh scripts/validate-ipa.sh build/Lily.ipa`: **correcto**.
- Resultado: `local.lily.ios`, versión 1.0.4 (1), mínimo iOS 26.0, arm64, unsigned.
- IPA 5,4 MB aproximadamente; aplicación 9,0 MB según el validador.
- `Info.plist` compilado conserva `UIBackgroundModes = [audio]` y `AVInitialRouteSharingPolicy = LongFormAudio`.
- SHA-256 de la primera compilación diagnóstica, anterior a incorporar este documento en la app: `a03918163158a122b8073aad24d97a5ab500f81e54bd12a5fd1bd455e7866540`. Las compilaciones posteriores tienen otro hash; este valor no identifica el IPA que contiene el visor del informe.
- Ruta generada **en el Mac de compilación**: `build/Lily.ipa`. Las herramientas de comandos no descargan ese binario al proyecto del dispositivo ni devuelven un enlace de descarga; no se debe confundir esta ruta remota con un archivo local accesible en Files.
- Se ejecutaron los mismos scripts de build/validación que usa `.github/workflows/build.yml`; **no se lanzó el workflow en GitHub ni se subieron cambios**. Para obtener un artefacto descargable por esa vía hace falta publicar los cambios y ejecutar el workflow. El IPA unsigned requiere la firma por el procedimiento habitual antes de instalarse.
- No se modifican bundle ID, firma, provisioning, workflow o entitlements. El panel está incluido también en Release, accesible sin consola ni conexión a un Mac.

## 9. Protocolo exacto en iPhone

### Preparación y control

1. Instalar una compilación que incluya estos cambios por el procedimiento habitual de firma. Conservar el bundle ID si se quieren mantener los datos existentes.
2. Anotar modelo de iPhone, versión de iOS, modelo/firmware de AirPods, y si hay un perfil espacial personalizado. Estos datos se anotan manualmente; no se recogen identificadores privados.
3. Elegir un pasaje estéreo conocido con voz centrada y elementos laterales; no una grabación binaural ni Dolby Atmos. Usar volumen moderado. Desactivar temporalmente Dolby Atmos en Apple Music para la referencia y mantener las demás preferencias auditivas constantes.
4. Comparar primero Apple Music con Desactivado, Fijo y Seguimiento de cabeza. Dejar el teléfono quieto delante y girar la cabeza suavemente a ambos lados; permitir el recentrado normal del sistema. Anotar lo que realmente se oye.
5. En Lily, comenzar con velocidad 1×, Automix desactivado y ajustes de sonido neutros. Anotar los ajustes previos para devolverlos después; el diagnóstico no los cambia en Settings.

### Captura sin tocar el motor

6. Abrir **Settings** y mantener pulsada la fila **Sound durante dos segundos**. Aparece **Audio diagnostics**. Dentro, **Technical report & iPhone checklist** abre este informe completo sin conexión, con navegación de vuelta y opción de compartir. No es un interruptor espacial ni aparece como fila nueva en la interfaz normal.
7. Conservar **A — Full production graph**. Abrir el Centro de control durante la reproducción y alternar Desactivado → Fijo → Seguimiento → Desactivado. No pausar ni cambiar de canción entre esos modos.
8. Volver al panel después de cada prueba, pulsar la marca correspondiente y **Capture snapshot**. Las marcas son declaraciones del oyente, no lecturas automáticas del modo de iOS.
9. Pulsar **Export report** y compartir/guardar el texto. Añadir por separado: segundo musical, diferencia audible, respuesta al movimiento y cualquier corte. El export no incluye título, URL, nombre personalizado de los AirPods ni cuenta.

### Aislamiento del grafo si A no funciona

10. Escoger un pasaje tranquilo lejos del final y marcar **Bookmark current position**. Comparar A/B/C/D reproduciendo el mismo pasaje. La comparación reabre ese pasaje; puede haber una breve interrupción esperada **al cambiar de grafo**, no al cambiar la opción espacial de iOS.
11. B conserva SoundUnit/limitador y pone sus efectos en neutro; C la omite; D usa el mixer del sistema. Las pruebas se ofrecen a 1× y fuera de buffering/mezcla. No dejar C/D como reproducción habitual ni probarlas con boost o pasajes fuertes.
12. Dentro de cada variante, repetir los tres modos del Centro de control sin reiniciar. Exportar un snapshot cuando el pasaje ya suene, no sólo durante su recarga.
13. Terminar con **Done**: restaura A y los ajustes originales. Si hay una mezcla activa, esperar a que termine antes de cerrar una variante de prueba. Forzar el cierre de la app también elimina la variante temporal, pero no es parte del criterio de funcionamiento.

### Matriz musical y de sistema, siempre con A

14. Repetir con Automix desactivado; activado fuera de una transición; durante una transición real y después. Cambiar sólo el modo del Centro de control, nunca el grafo, durante la transición.
15. Repetir con la misma canción descargada en modo avión y en streaming; verificar pause/resume, seek, siguiente/anterior y controles de AirPods.
16. Repetir bloqueando la pantalla y dejando Lily en segundo plano. Verificar carátula, controles, progreso y letras al volver. El registro sigue en memoria mientras el proceso viva; exportarlo al regresar.
17. Comparar con Moving art activado y desactivado usando su ajuste existente; también con la pantalla del reproductor visible y fuera de ella. Registrar especialmente la versión iOS 26 frente a 27 si hay dos dispositivos disponibles.
18. Desconectar/conectar AirPods, cambiar a altavoz y AirPlay, provocar una interrupción normal y reanudar. Registrar posición, duplicaciones, cortes y los eventos del reporte. No interpretar cualquier cambio de ruta como fallo espacial.
19. Restaurar los ajustes personales y detener la captura con Done.

Criterio acústico: Desactivado conserva el estéreo normal; Fijo cambia la presentación sin seguir la cabeza; Seguimiento reacciona al movimiento según el comportamiento nativo. Deben poder alternarse sin cerrar Lily, desactivar Automix, reconectar AirPods ni cambiar de canción. El estado visual del Centro de control, `isSpatialAudioEnabled` y `renderingMode` **no sustituyen esta escucha**.

## 10. Cómo interpretar el resultado y qué queda pendiente

- A/B/C/D funcionan: no hay evidencia para sustituir la salida. Documentar material, ajustes y versión que reproducían el síntoma original.
- A falla y B funciona: aislar los efectos voluntarios y su impacto perceptivo; no culpar a la Audio Unit completa ni quitarla permanentemente.
- A/B fallan y C funciona: investigar diferencias reales de formato/conexión con SoundUnit a partir de los snapshots.
- C falla y D funciona: investigar el mixer o conexiones del grafo, sin perder el DSP de producción.
- Todas fallan, y Apple Music estéreo sí funciona: el reporte permitirá identificar la salida real y el registro multimedia. Sólo entonces hay evidencia para evaluar una salida de AVSampleBufferAudioRenderer conservando el DSP.

La alternativa AVSampleBufferAudioRenderer **no está implementada**. No se ha fingido que añadir `.monoAndStereo` a un objeto desconectado solucione Lily. Tampoco se ha probado su continuidad temporal, backpressure, flush automático o equivalencia con el grafo actual. Esas obligaciones permanecen si la evidencia del dispositivo hace necesaria la migración.

Para cerrar la tarea hace falta el reporte del iPhone y la comparación acústica A–D. Hasta entonces esta es una compilación diagnóstica con correcciones acotadas, no una declaración de compatibilidad espacial perfecta ni de ausencia total de regresiones.
