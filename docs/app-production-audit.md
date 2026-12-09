# Auditoría técnica y de producción: Lily (Still Music) para iPhone físico

Fecha: 1 de diciembre de 2026. Alcance: todo el repositorio, con especial atención a la
compilación Release para dispositivo físico, al empaquetado `.ipa` sin firmar y al workflow de
GitHub Actions que lo produce.

Este documento distingue en todo momento **lo ejecutado de lo inferido**. La tabla siguiente fija
el vocabulario:

| Estado | Significado |
|---|---|
| **Ejecutado** | Un comando real, en esta sesión, sobre este código, y su salida consta en la sección J. |
| **Inspección** | Leído en el código o en la configuración; no ejecutado. |
| **Inferido** | Consecuencia razonada de lo anterior, sin prueba directa. |
| **No verificado** | Requiere un iPhone, una cuenta de firma o acceso a GitHub; no se ha hecho. |

Nada de este documento afirma haber visto la app funcionar en un iPhone, ni haber ejecutado el
workflow en GitHub. Lo que sí se ha hecho es compilar de verdad la app para iPhoneOS, empaquetarla
y validar el paquete resultante.

---

## A. Resumen ejecutivo

**Estado general.** Lily es una app SwiftUI de una sola diana, sin dependencias externas de terceros
y con un motor de audio propio. Compila en Release para `iphoneos`, produce un `.app` arm64 con
plataforma Mach-O `IOS` y se empaqueta como `.ipa` con estructura `Payload/Lily.app` correcta, **sin
firma**. El paquete no contiene frameworks dinámicos, extensiones, perfiles de aprovisionamiento ni
firma residual: es exactamente lo que un firmador externo necesita.

**Preparación para iPhone físico.** Alta. Los tres riesgos reales no son de compilación, sino de
firma: (1) iOS 26.0 es el mínimo, así que el iPhone debe llevar iOS 26 o posterior; (2) el paquete no
declara ningún entitlement, de modo que nada depende de un perfil especial, pero el llavero sí está
atado a la identidad de firma, así que cada re-firma con otro certificado pierde la sesión de Google
guardada; (3) si el bundle identifier cambia, el contenedor de datos es nuevo y la app arranca vacía.

**Lo más sólido.** La reproducibilidad del build: sin dependencias remotas, sin `Package.resolved`
que resolver, sin secretos necesarios; un checkout limpio compila. La separación `YTMCore` /
`YTMAudio` / `YTMPlayback`, con una única fuente de verdad observable (`PlayerController`) y contadores
de generación que descartan respuestas viejas. Y que el `.ipa` no arrastre nada que estorbe a Feather.

**Problema principal encontrado y corregido.** El paso *Write the run's summary* del workflow estaba
roto de forma silenciosa: duplicaba el directorio (`dist/dist/Lily-unsigned.ipa.sha256`) y, al leer el
checksum dentro de una sustitución de comandos dentro de un `echo`, `set -e` no lo detectaba. La
ejecución habría terminado **en verde con la celda del SHA-256 vacía**. Ver `WEB-01`.

**Riesgo pendiente mayor.** Ninguna de las comprobaciones de esta auditoría sustituye a instalar la
app en el iPhone: reproducción en segundo plano, pantalla bloqueada, AirPods, interrupciones de
llamada y rendimiento real siguen **sin verificar** en hardware.

---

## B. Inventario del proyecto

Recuento sobre el árbol real del repositorio (archivos `.swift`, contados uno a uno):

| Parte | Archivos | Contenido |
|---|---|---|
| `App/Sources` | 118 | La app: modelo, pantallas, componentes, tema. |
| `Packages/YTMKit/Sources/YTMCore` | 75 | InnerTube, modelos, imágenes, lyrics, motion, persistencia, scrobbling, streams. |
| `Packages/YTMKit/Sources/YTMAudio` | 28 | Motor de audio: demuxers, decodificación, EQ, limitador, automix, crossfade. |
| `Packages/YTMKit/Sources/YTMPlayback` | 32 | `PlayerController`, cola, descargas, historial, sistema (Now Playing, sesión de audio). |
| `Packages/YTMKit/Sources/ytmcheck` | 16 | Comprobador de línea de comandos contra YouTube real. |
| `Packages/YTMKit/Tests` | 77 | Pruebas unitarias de los tres módulos. |
| **Total Swift** | **≈346** | |

Configuración y recursos:

- `Lily.xcodeproj/project.pbxproj` (293 líneas), `objectVersion = 77`, creado con herramientas 27.2.
- **Una sola diana**: `Lily`, `com.apple.product-type.application`. Sin dianas de test en el proyecto
  (las pruebas viven en SwiftPM), sin extensiones, sin widgets.
- **Un solo scheme de app**, `Lily`, generado automáticamente por Xcode: el proyecto no comparte
  ningún `.xcscheme` en `xcshareddata`. Es visible desde un checkout limpio (verificado) y el
  workflow lo comprueba antes de compilar.
- `Config/Lily.xcconfig`: `#include? "Secrets.xcconfig"` (opcional) y `PRODUCT_BUNDLE_IDENTIFIER =
  local.lily.ios`.
- `App/Info.plist` físico, con `GENERATE_INFOPLIST_FILE = YES` e `INFOPLIST_FILE = App/Info.plist`:
  Xcode combina el archivo con las claves `INFOPLIST_KEY_*`.
- `App/Resources/Assets.xcassets` (icono `AppIcon` generado por Icon Composer en
  `App/Resources/AppIcon.icon`, y `AccentColor`) — sin ficheros sueltos de icono por talla.
- **Dependencia SwiftPM**: una sola, **local** (`XCLocalSwiftPackageReference "Packages/YTMKit"`).
  No hay paquetes remotos, y por eso **no existe `Package.resolved`**: no hay nada que fijar ni caché
  que invalidar.
- `scripts/`: 15 ficheros (compilación, validación, lint, notas de release y comprobaciones
  geométricas de lyrics, marquesina, playlist, álbum y reproductor).
- `.github/workflows/`: `ci.yml`, `build.yml`, `codeql.yml`, `live.yml`, `release.yml`.

---

## C. Arquitectura

### C.1 Punto de entrada y ciclo de vida

`App/Sources/LilyApp.swift` (37 líneas). `@main struct LilyApp: App` construye un único `AppModel` en
`init()` —**no** cuando aparece la ventana— para que la petición de Home salga mientras se dibuja la
primera escena, y lanza `Task { await app.start() }`. `RootView` recibe el modelo por
`.environment(app)` y `.cappedTypeSize()`.

`scenePhase` es el único punto de persistencia al salir: `player.persistSession()`, `hideArtwork()`
(encoge la caché de artwork) y `keepDownloading(...)`. Al volver a `.active`, `downloads.resume()`.

### C.2 Gestión del estado

Una sola fuente de verdad por dominio, todas `@MainActor`:

- **`AppModel`** (`App/Sources/AppModel.swift`, 392 líneas): sesión, tema, pestaña, hojas, caché de
  páginas, pines/bloqueos espejo de los ajustes, toasts, actualización disponible.
- **`PlayerController`** (351 líneas): canción actual, cola, estado de reproducción, lyrics, rating,
  stream resuelto, Premium. Es la única fuente de "qué suena".
- **`SettingsStore`**: valor `Settings` observado, guardado en `settings.json` dos segundos después
  del último cambio.
- **`LocalHistory`**, **`Downloads`**: historial y descargas.

**Decisión deliberada y acertada:** la posición de reproducción **no** se publica como estado
observable. `PlayerController.currentTime` es una propiedad barata que las vistas leen desde un
`TimelineView`, de modo que el tick de 250 ms no invalida el árbol de vistas. Es el patrón correcto y
está documentado en el propio código.

**Estados duplicados que podrían desincronizarse: no se han encontrado.** Lo que sí hay son
mecanismos explícitos para descartar respuestas viejas, que es el problema real de una app con red
lenta:

| Mecanismo | Dónde | Qué evita |
|---|---|---|
| `accountGeneration` | `AppModel` | Que una página pedida por la cuenta anterior entre en caché tras cerrar sesión. |
| `pageEdits[route]`, `libraryRevisions[route]` | `AppModel` | Que una recarga pedida antes de una edición reponga lo que la edición cambió. |
| `itemSerial` por `AudioItem` | `PlayerController` | Que la misma canción encolada dos veces se confunda. |
| `trackID` en `NowPlayingCenter` | `NowPlayingCenter` | Que llegue artwork de una canción anterior a la pantalla de bloqueo. |
| `ratingGeneration` | `PlayerController` | Que se pinte un rating de otra canción. |
| `motionRun` | `NowPlayingCenter` | Que un lapso de una pasada anterior borre el clip actual. |

Todo lo anterior es **inspección**, no prueba bajo carga.

### C.3 Navegación

`RootView` (127 líneas): `TabView` con tres pestañas —Home, Library, Search (`role: .search`)—, cada
una con su propia pila (`TabNavigation`). Ahora Playing es un `fullScreenCover` (no una hoja) para
que el gesto de bajar sea el del zoom y no un deslizamiento; Ajustes, inicio de sesión, Spotify y el
selector de playlist son hojas.

### C.4 Motor de reproducción

Cadena real, de arriba abajo:

```mermaid
flowchart TD
    page["Page / Card (AppModel.open, perform)"] --> pc["PlayerController"]
    pc --> chooser["StreamChooser<br/>premium / free / descarga"]
    chooser --> res["StreamResolver (YTMCore)<br/>clientes con URL plana"]
    chooser --> prem["PremiumResolver (YTMCore)<br/>JavaScriptCore desechable"]
    chooser --> local["Downloads (fichero en disco)"]
    res --> dl["AudioDownloader<br/>rangos de 1 MB"]
    prem --> dl
    dl --> demux["Demuxer WebM / MP4"]
    demux --> dec["PacketDecoder → AudioToolbox"]
    dec --> graph["AudioGraph (AVAudioEngine)<br/>EQ · limitador · estéreo"]
    graph --> out(["Altavoz, AirPods, AirPlay"])
    pc --> np["NowPlayingCenter<br/>bloqueo y Centro de control"]
    pc --> sess["AudioSessionController"]
```

- **Vía gratuita**: `StreamResolver` pide el endpoint `player` a los clientes a los que YouTube da
  URLs sin cifrar, en orden, con degradación por cliente (`cutOffClients`, `failedClients`) y un
  `visitorData` nuevo si todos fallan.
- **Vía Premium**: `Premium/PremiumResolver` ejecuta el script del reproductor web recortado en un
  contexto JavaScriptCore de vida corta. Documentado en README; **no reauditado** aquí (es un sistema
  estable y protegido por la instrucción de no reescribirlo).
- **Allowlists**: `HostAllowlist.allows(stream.url)` y `HTTP.isAllowed` filtran cada URL antes de que
  el motor la toque; el fichero local descargado es la única excepción, explícita.

### C.5 Persistencia

`FileStore` (92 líneas): **ficheros JSON** en `Application Support/Lily/`, escrituras atómicas en una
cola serie con tickets por fichero, de modo que un guardado adelantado por otro más nuevo se descarta.
Ficheros: `settings`, `session`, `history`, `searches`, `home`, `visitor`, `scrobbles`, `listens`,
`player`, `downloads`, `library`. Las canciones descargadas van aparte, en
`Application Support/Lily/Downloads/`.

`Keychain` (42 líneas): contraseñas genéricas con `kSecAttrService = "Lily"` y
`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. Guarda cookies de sesión, sesiones de scrobbling y
el proxy del usuario.

**No se usa SwiftData, Core Data, SQLite ni `UserDefaults`.** No hay migraciones que ejecutar ni base
de datos que se pueda corromper por una migración fallida.

### C.6 Red

`InnerTube` sobre `URLSession`, con `ClientProfile` por cliente, reintentos y *backoff* en
`HTTP`/`Refusals`, `Proxy` (HTTP o SOCKS5 configurable), y **sin excepciones de ATS**: el `Info.plist`
no declara `NSAppTransportSecurity`, así que todo va por HTTPS y solo por HTTPS.

---

## D. Auditoría por funcionalidad

Estados: **E** = ejecutado, **I** = inspección, **NV** = no verificado en hardware.

| Sistema | Archivos responsables | Estado | Notas y riesgos |
|---|---|---|---|
| Arranque | `LilyApp.swift`, `AppModel.swift` | I | Home se pide en `init()` en `Task.detached`; el resto espera 2 s como mucho. Sin crash conocido en arranque, pero **NV** en dispositivo. |
| Home | `Pages/PageScreen.swift`, `PageContent.swift`, `PageHeaderView.swift`, `PageModel.swift` | I | Página renderizada desde tokens de InnerTube. Caché por `Route` con refresco compartido. |
| Búsqueda | `Search/SearchScreen.swift`, `SearchBrowse.swift`, `SearchResults.swift` | I | Campo vacío = categorías de Explore (`.moodsAndGenres`) + búsquedas recientes. Con texto, resultados normales. |
| Biblioteca | `Library/LibraryScreen.swift` | I | Título grande, tarjetas de filas con chevron (Playlists/Artists/Albums/Songs; History/Downloads). Firmado fuera: tarjeta de invitación. |
| Álbum | `Pages/Album/` (9 ficheros) | I | Renderizador de artwork propio (`AlbumArtworkRenderer`), paleta (`AlbumPalette`), feather (`ArtworkEdge`). Sistema protegido: no se ha tocado. |
| Artista | `Pages/Artist/` (4 ficheros) | I | Secciones condicionales; los carruseles horizontales viven dentro del scroll vertical. |
| Playlist | `Pages/Playlist/` (8 ficheros) + `Library/TrackCollectionScreen.swift` | I | Collage de las cuatro primeras portadas, caché `PlaylistArtworkStore`, métricas únicas (`PlaylistMetrics`). History y Downloads reutilizan la misma composición. |
| Descargas | `Downloads.swift` (397), `DownloadIndex`, `Downloads+Library` | I | Índice propio; streaming desde fichero local cuando existe. |
| Historial | `LocalHistory`, `PlayRecorder`, `WatchReport` | I | Local y de la cuenta; la página de YouTube se muestra con la composición de playlist. |
| Ajustes | `Settings/` (16 ficheros) | I | SF Symbols, tarjetas con radio 26, filas de 52 pt, cabeceras 13 semibold. |
| Now Playing | `NowPlaying/` (32 ficheros) | I | Artwork grande (estático y en movimiento), fondo dinámico, morph al encabezado compacto, controles compartidos entre Artwork/Lyrics/Queue. |
| Lyrics | `LyricsPanel.swift` (1041), `LyricsLayout`, `LyricsPrediction`, `LyricsWordState`, `LyricsSweep` | I | Word-by-word con springs escalonados, line-by-line con el mismo motor espacial y política temporal distinta, auto-hide y feather inmersivo. **Protegido**: no se ha modificado nada. |
| Cola | `Queue/` (5 ficheros) + `Queue.swift` (479) | I | Orígenes separados (`context`, `manual`, `recommended`, `autoplay`); Shuffle reordena solo lo que queda por sonar y guarda `rank` para restaurar el orden; Repeat y Repeat-one no destruyen la cola manual (`unshuffle`, `appendExplicit`, `clearExplicit`). |
| Mini reproductor | `MiniPlayer.swift`, `PlayerBar.swift` | I | Se aparta cuando el teclado está arriba (`app.isSearching`). |
| Sesión de audio | `AudioSessionController.swift` (127) | I | `.playback` + `policy: .longFormAudio`; interrupciones (API tipada en iOS 27, notificación en iOS 26), `mediaServicesWereReset`, y `oldDeviceUnavailable` con ajuste `pauseOnUnplug`. |
| Pantalla de bloqueo | `NowPlayingCenter.swift` (286) | I | Metadatos, artwork, artwork animado (3:4 y 1:1), comandos remotos (play/pause/toggle/next/prev/seek/like) y deriva de posición corregida cada tick. |

### D.1 Sobre la afirmación "audio en segundo plano"

`Info.plist` declara `UIBackgroundModes = ["audio"]` y la sesión usa `.playback`. Esa combinación es
la correcta para que la música siga con la pantalla bloqueada, **pero eso no se ha comprobado en
hardware**. Lo que sí es cierto por inspección: no se declara ningún otro modo (`fetch`, `processing`,
`location`), lo que es lo correcto.

**Limitación real, documentada:** las descargas en segundo plano se sostienen con un
`beginBackgroundTask` mientras hay reproducción (`AppModel.keepDownloading`) y con el modo `audio`; no
hay `URLSession` en segundo plano. Si se paran la música y la descarga a la vez, iOS suspende la app y
la descarga se reanuda al volver. `"BG-01"`.

---

## E. Auditoría visual

Sin cambios en esta tarea, por instrucción expresa. Lo que se documenta es la coherencia observada en
el código:

- **Tipografía**: SwiftUI con Dynamic Type acotado por `.cappedTypeSize()` y
  `.dynamicTypeSize(...DynamicTypeSize.xxxLarge)` en las páginas de colección.
- **Símbolos**: SF Symbols en barras, ajustes y biblioteca; glifos Material propios (`Theme/Icons.swift`,
  `SVGPath.swift`) donde el diseño lo pide.
- **Radios y espaciados**: un único `Metrics.cardRadius = 26` para ajustes y biblioteca; separadores de
  1 px efectivo (`1 / scale`) sobre `theme.divider`.
- **Liquid Glass**: componentes nativos de iOS 26 (barra de pestañas, mini reproductor); no se
  simula con materiales propios.
- **Accesibilidad**: `accessibilityReduceMotion` respetado en la marquesina y en los crossfades de
  artwork; los elementos decorativos se ocultan a VoiceOver (`Chevron`, glifos).
- **Inconsistencias conocidas**: las de la auditoría visual anterior (History/Downloads, Ajustes,
  Biblioteca) se resolvieron reutilizando la composición de playlist; no se ha detectado ninguna nueva
  por inspección. **Ninguna de estas afirmaciones es una medición de pantalla**: no hay captura nueva.

---

## F. Auditoría de rendimiento

**Riesgos confirmados por inspección:**

1. `LyricsPanel.swift` tiene 1041 líneas y concentra medición de texto, máscaras, springs y scroll.
   Es el punto más caliente de la app. **Se conserva tal cual**; sus pruebas geométricas
   (`scripts/check-lyrics-*.swift`) son la red de seguridad.
2. `Assets.car` ocupa 2,9 MB de los 8,8 MB del `.app`: es el mayor recurso individual. Es icono y
   color de acento; no hay imágenes de mapa de bits grandes empaquetadas.
3. El tick de 250 ms hace trabajo real (Premium, scrobbling, gapless, Now Playing). Está acotado por
   `tolerance: .milliseconds(50)` y no publica estado observable, lo que es correcto.

**Riesgos potenciales:** ninguno medido. **No se ha usado Instruments**, no se ha medido memoria, ni
FPS, ni tiempo de arranque en dispositivo. Cualquier cifra de rendimiento de este documento sería
inventada, así que no la hay.

---

## G. Auditoría de seguridad y privacidad

| Aspecto | Estado | Evidencia |
|---|---|---|
| Credenciales en el repositorio | Limpio | `Config/Secrets.xcconfig` está en `.gitignore` y **no existe** en el árbol; `#include?` es opcional. |
| Secretos en el `.ipa` | Limpio | `LastFMAPIKey` y `LastFMAPISecret` salen como cadena vacía en el build sin `Secrets.xcconfig` (comprobado en el `Info.plist` del producto). |
| Red | HTTPS en todo | Sin `NSAppTransportSecurity` en el `Info.plist`; allowlists de host en `HTTP` y en el motor. |
| Almacenamiento de secretos | Keychain | `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: no sale del dispositivo ni por copia de seguridad. |
| Permisos | Mínimos | Ningún entitlement, ninguna descripción de uso (`NS*UsageDescription`), ninguna capacidad. |
| SDK de analítica o publicidad | Ninguno | Sin paquetes externos. |
| Depuración en Release | Correcta | `ENABLE_NS_ASSERTIONS = NO`, `ENABLE_TESTABILITY = NO`, `SWIFT_COMPILATION_MODE = wholemodule`, `-O`. |

**Riesgo de distribución**: el proyecto es GPL-3.0 (`LICENSE`). Publicar binarios por GitHub Actions
desde el propio repositorio mantiene disponible el código fuente correspondiente, que es lo que la
licencia exige. No se ha eliminado ninguna atribución: el README conserva la de Better Lyrics y la
nota de no afiliación con YouTube.

---

## H. Preparación para sideloading

### H.1 Plataforma, arquitectura y versiones (ejecutado)

| Dato | Valor real comprobado |
|---|---|
| SDK de compilación | `iphoneos` (iPhoneOS 27.1 en el Mac de prueba; 27.2 en el runner de GitHub) |
| Destino | `generic/platform=iOS` |
| Arquitectura | `arm64`, única (`ARCHS = arm64`, `ONLY_ACTIVE_ARCH = NO`) |
| Plataforma Mach-O | `IOS` (`LC_BUILD_VERSION`, no `IOSSIMULATOR`) |
| `minos` | `26.0` |
| Configuración | `Release` |
| Firma | desactivada en la invocación; paquete sin `_CodeSignature` |

### H.2 `Info.plist` del producto (ejecutado)

```
CFBundleIdentifier          local.lily.ios
CFBundleExecutable          Lily
CFBundleName                Lily
CFBundleDisplayName         Still Music
CFBundlePackageType         APPL
CFBundleShortVersionString  1.0.4
CFBundleVersion             1
MinimumOSVersion            26.0
CFBundleSupportedPlatforms  [iPhoneOS]
UIDeviceFamily              [1]           (solo iPhone)
UIRequiredDeviceCapabilities[arm64]
UIBackgroundModes           [audio]
UISupportedInterfaceOrientations [UIInterfaceOrientationPortrait]
LSApplicationQueriesSchemes [sidestore, altstore, feather]
LastFMAPIKey / APISecret    ""            (build sin secretos)
DTPlatformName              iphoneos
```

`CFBundleDisplayName` es **"Still Music"**; el ejecutable, el `.app` y el `.ipa` siguen llamándose
`Lily` porque `PRODUCT_NAME` no ha cambiado. Esto es deliberado y no es un defecto: el nombre del
paquete es un detalle interno, el nombre visible es el del icono en la pantalla de inicio.

### H.3 Entitlements y capacidades

**No existe ningún archivo `.entitlements`**, y el proyecto no define `CODE_SIGN_ENTITLEMENTS`. Por
tanto:

- **Nada depende de un perfil de aprovisionamiento especial.** No hay App Groups, iCloud, Push,
  Sign in with Apple, MusicKit, Associated Domains, Keychain Sharing ni extensiones.
- La firma con un certificado y perfil personales no necesita ninguna capability extra.
- Del lado de `Info.plist`: `UIBackgroundModes = audio` y `AVInitialRouteSharingPolicy = LongFormAudio`
  no son entitlements y viajan en el paquete tal cual.

### H.4 Qué conserva y qué pierde una re-firma (`SIGN-01`, `SIGN-02`)

- **Se conserva**: todo el código, los recursos, los iconos, `Assets.car`, `Info.plist` y los esquemas
  de URL consultados.
- **Se pierde al firmar con otro equipo o certificado**: los elementos de llavero. `Keychain` usa
  servicio `"Lily"` sin grupo de acceso, y el llavero de iOS está ligado a la identidad de firma; tras
  cada re-firma con una identidad distinta la app no ve las cookies guardadas y hay que **volver a
  iniciar sesión en Google**, Last.fm y ListenBrainz.
- **Se pierde si cambia el `bundle identifier`**: el contenedor de datos. Ajustes, historial,
  búsquedas y **descargas** empiezan de cero (el `FileStore` cuelga de
  `Application Support/Lily/`, dentro del contenedor de la app). Conservar `local.lily.ios` evita
  esto; la herramienta de firma puede cambiarlo si hace falta, a ese precio.
- **No hay nada más que re-firmar dentro del paquete**: no hay `Frameworks/`, ni `PlugIns/`, ni
  `.appex`, ni `.dylib`. Verificado: la raíz del `.app` contiene solo `AppIcon60x60@2x.png`,
  `AppIcon76x76@2x~ipad.png`, `Assets.car`, `Info.plist`, `Lily` y `PkgInfo`.

### H.5 Limitaciones expresas

- El `.ipa` está **sin firmar**: un iPhone lo rechaza hasta que una herramienta lo firme con un
  certificado y un perfil que permitan el dispositivo.
- **No se ha probado ninguna herramienta de firma.** Ni Feather, ni SideStore, ni AltStore, ni
  Sideloadly. Lo que se afirma es que la estructura del paquete es la que esas herramientas esperan
  (ZIP válido, `Payload/` en la raíz, un único `.app`, ejecutable arm64 de plataforma iOS con permiso
  de ejecución, sin firma previa ni perfil residual), no que funcionen.
- Compatibilidad con una versión concreta de cada herramienta: sin verificar.

---

## I. GitHub Actions

### I.1 Archivo y activación

`.github/workflows/build.yml`, nombre **Build iOS Unsigned IPA**. Se activa con
`workflow_dispatch` (manual) y con **nada más**: no reacciona a `push`, a propósito —CI ya compila
cada push y Release compila el mismo `.ipa` al cambiar la versión, ambos en minutos de macOS que se
facturan. El botón **Run workflow** solo aparece en la rama por defecto del repositorio; la rama real
es **`main`**.

### I.2 Runner y Xcode (verificado contra la documentación oficial del runner)

`runs-on: xcode-27`, imagen documentada en
`actions/runner-images/images/macos/xcode-27-arm64-Readme.md`: macOS 27.0.1, arm64, con

| Xcode | Build | Ruta |
|---|---|---|
| **27.2** | 27B52 | `/Applications/Xcode_27.2.app` |
| 27.1 (por defecto) | 27A9275 | `/Applications/Xcode_27.1.app` |

SDK iOS 27.2 incluido, `jq 1.8.2`, Bash 3.2.57, Ruby y Python. Por eso el workflow fija
`DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer` (no es el Xcode por defecto de la
imagen) y `XCODE_VERSION: '27.2'`, y el primer paso **falla con un mensaje claro** si esa ruta no
existe o si `xcodebuild -version` no dice `Xcode 27.2`.

No se ha usado `macos-26`: se queda en Xcode 26 y este proyecto necesita las herramientas 27.x
(`swift-tools-version: 6.4`, APIs de iOS 26/27).

### I.3 Dependencias

Ninguna que resolver. No hay paquetes remotos, no hay `Package.resolved`, no hay CocoaPods ni
Carthage ni XcodeGen ni Tuist. El paquete es local (`Packages/YTMKit`) y se compila dentro del mismo
`xcodebuild`. Por eso el workflow no cachea nada: no hay nada que cachear, y una caché de
`DerivedData` solo restaría reproducibilidad.

### I.4 Comando real de compilación

Es el mismo que usa Release y que se puede ejecutar a mano, para que no puedan divergir:
`scripts/build-ipa.sh`, que ejecuta

```sh
xcodebuild -project "$root/Lily.xcodeproj" -scheme Lily -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  DEPLOYMENT_POSTPROCESSING=YES \
  build -quiet
```

`DEPLOYMENT_POSTPROCESSING=YES` recorta la tabla de símbolos, que si no nombra cada fichero fuente
por su ruta absoluta en la máquina que compiló; después el script comprueba que **no queda ninguna
ruta bajo `$HOME`** dentro del `.app` y aborta si la hay.

**Por qué `build` y no `archive`:** un `archive` sin firma produce el `.xcarchive` y hay que extraer
`Products/Applications/`, sin ganancia; y `-exportArchive` exige certificado y perfil, justo lo que
aquí no hay. Un `build` Release para `generic/platform=iOS` genera el `.app` completo con sus
recursos, y se empaqueta con `ditto`, que conserva permisos y enlaces simbólicos.

### I.5 Empaquetado

`scripts/build-ipa.sh`: `Payload/` con el `.app` dentro, y `ditto -c -k --norsrc --keepParent Payload
Lily.ipa`. Comprobado en la ejecución: **8 entradas**, `Payload/` en la raíz, un solo `.app`, ningún
`DerivedData`, ningún `.dSYM`, ningún `.DS_Store`.

El workflow renombra el resultado a `Lily-unsigned.ipa` en `dist/`, con su `.sha256` y
`build-info.json`.

### I.6 Validaciones antes de publicar

`scripts/validate-ipa.sh build/Lily.ipa`. No comprueba que exista un fichero con extensión `.ipa`:
abre el ZIP (`unzip -t`), exige `Payload` como único nivel superior y un solo `.app`, y sobre el
paquete ya descomprimido comprueba

1. `Info.plist` que pasa `plutil -lint`, con `CFBundleIdentifier`, `CFBundleExecutable`,
   `CFBundleShortVersionString`, `CFBundleVersion` y `MinimumOSVersion` presentes,
   `CFBundleSupportedPlatforms = iPhoneOS` y `CFBundlePackageType = APPL`.
2. Cada Mach-O del paquete (ejecutable principal, y frameworks, dylibs o extensiones si algún día
   los hubiera): `file` dice Mach-O, `lipo -archs` contiene `arm64`, y `vtool -show-build` dice
   plataforma **`IOS`** —no `IOSSIMULATOR`—.
3. **Nuevo en esta tarea**: el ejecutable tiene permiso de ejecución.
4. **Nuevo**: si el `Info.plist` nombra un icono (`CFBundleIconName`), existe `Assets.car`.
5. Sin `_CodeSignature` en la app **ni en ningún componente anidado**, sin `embedded.mobileprovision`,
   sin `.dSYM` dentro, y `codesign -dv` responde que no está firmada.

Cualquier fallo de los anteriores hace fallar el paso, y por tanto la ejecución.

### I.7 Artefacto

`actions/upload-artifact@v7.0.2`, nombre `Lily-iOS-Unsigned`, con `Lily-unsigned.ipa`,
`Lily-unsigned.ipa.sha256` y `build-info.json`, `if-no-files-found: error`, `retention-days: 14` y
`compression-level: 0` (el `.ipa` ya es un ZIP). Si la compilación falla, un segundo paso
(`if: failure()`) sube los logs (`build.log`, `validate.log`) como `iOS-Build-Logs`; ese artefacto no
puede confundirse con un éxito porque la ejecución queda igualmente en rojo.

### I.8 Cómo se usa

1. GitHub → pestaña **Actions**.
2. **Build iOS Unsigned IPA** → **Run workflow** → rama `main` → confirmar.
3. Esperar la ejecución (unos minutos) y abrirla.
4. Descargar el artefacto **Lily-iOS-Unsigned** y descomprimirlo.
5. Verificar, si se quiere: `shasum -a 256 -c Lily-unsigned.ipa.sha256`.
6. Firmar e instalar con Feather, SideStore, AltStore o Sideloadly, con certificado y perfil válidos.

---

## J. Resultados de pruebas (todo lo ejecutado en esta sesión)

Entorno de ejecución: Mac de compilación remoto, **Xcode 27.1 (27A9275)**, Swift 6.4
(`swiftlang-6.4.0.34.1`), iPhoneOS SDK **27.1**, host `arm64`.

| # | Comando | Resultado |
|---|---|---|
| 1 | `xcodebuild -version`, `swift --version`, `xcrun --sdk iphoneos --show-sdk-version`, `uname -m` | Xcode 27.1 / Swift 6.4 / SDK 27.1 / arm64 |
| 2 | `xcodebuild -list -json -project Lily.xcodeproj` | configuraciones `Debug`, `Release`; schemes `Lily`, `YTMAudio`, `YTMCore`, `YTMPlayback`; target `Lily` |
| 3 | `xcodebuild -showBuildSettings -configuration Release -sdk iphoneos` | `PRODUCT_NAME = Lily`, `FULL_PRODUCT_NAME = Lily.app`, `PRODUCT_BUNDLE_IDENTIFIER = local.lily.ios`, `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, `SWIFT_OPTIMIZATION_LEVEL = -O`, `SWIFT_COMPILATION_MODE = wholemodule`, `ARCHS = arm64`, `MARKETING_VERSION = 1.0.4`, `CURRENT_PROJECT_VERSION = 1` |
| 4 | `zsh scripts/build-ipa.sh` (desde `build/` vacío) | **exit 0**, ~1 min; `build/Lily.ipa (5.3M)` |
| 5 | `zsh scripts/validate-ipa.sh build/Lily.ipa` (versión con las tres comprobaciones nuevas) | **exit 0**: «Payload/Lily.app: local.lily.ios 1.0.4 (1), iOS 26.0 or later, arm64, built for iOS, unsigned.» |
| 6 | `file`, `lipo -archs`, `vtool -show-build` sobre el ejecutable | `Mach-O 64-bit executable arm64`; `arm64`; `platform IOS`, `minos 26.0`, `sdk 27.1` |
| 7 | `plutil -p` del `Info.plist` del producto | Valores de la sección H.2; `LastFMAPIKey` y `LastFMAPISecret` vacíos |
| 8 | `unzip -Z1 build/Lily.ipa` | 8 entradas, `Payload/Lily.app/...`, ninguna ruta ajena |
| 9 | `PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName'` | `AppIcon` (la comprobación nueva lee bien la clave) |
| 10 | `ls -l Lily.app/Lily` | `-rwx------` (permiso de ejecución presente) |
| 11 | `shasum -a 256 build/Lily.ipa` | `e0dfb8ed8d67c3e9a9bb91d6a1ab84d9e07b2ee75a1c195e4b95be85d0e383d2` (de esta compilación concreta) |
| 12 | `zsh scripts/lint.sh` (el mismo del CI) | **Lint passed** |
| 13 | `zsh -n` sobre `build-ipa.sh`, `validate-ipa.sh`, `lint.sh` | los tres OK |
| 14 | Ruby `YAML.load_file('.github/workflows/build.yml')` | Parsea; un solo job, `ipa` |
| 15 | `bash -n` y `zsh -n` sobre **cada** bloque `run:` del workflow | **6 bloques, 0 con errores de sintaxis**, en ambos intérpretes |
| 16 | `grep 'dist/dist\|ipa=$(ls'` sobre el workflow | Sin coincidencias: ni glob ni `dist/` duplicado |

Aviso conocido que aparece en la compilación, y que **no** afecta al producto:
`IDERunDestination: Supported platforms for the buildables in the current scheme is empty.` Proviene
del scheme autogenerado, que no declara plataformas de *build action*; el SDK y el destino van fijados
en la invocación y el binario resultante declara plataforma `IOS` (fila 6). `"PROJ-02"`.

**Lo que estas pruebas no dicen.** No dicen que la app arranque: nadie la ha ejecutado. No dicen que
el audio suene, ni que las letras se sincronicen en un iPhone, ni que el workflow de GitHub Actions
funcione —no se ha lanzado ninguna ejecución en GitHub desde aquí—. Un build verde, una validación
estructural correcta, una firma correcta y una instalación correcta son cuatro estados distintos:
aquí se han alcanzado los dos primeros.

---

## K. Archivos modificados

| Ruta | Motivo | Cambio | Riesgo de regresión | Prueba |
|---|---|---|---|---|
| `.github/workflows/build.yml` | `WEB-01`, `WEB-02`, `WEB-03`, `WEB-04` | Paso *Write the run's summary* reescrito: ruta determinista `dist/<producto>-unsigned.ipa`, comprobaciones de existencia y longitud del checksum, y contraste con `build-info.json`. Expresiones `${{ }}` movidas a `env:` en tres pasos. Guardas `-s` y `-f` al copiar y nombrar. | Bajo: solo CI; ninguna ruta de compilación cambia. | Filas 14–16 de la tabla J. |
| `scripts/validate-ipa.sh` | `VAL-01`, `VAL-02`, `VAL-03` | Tres comprobaciones nuevas: permiso de ejecución del binario, presencia de `Assets.car` cuando hay icono, y ausencia de firma en componentes anidados. | Bajo: solo añade fallos posibles, no los quita. Un paquete válido sigue pasando. | Fila 5. |
| `docs/app-production-audit.md` | `AUD-01` | Este documento. | Ninguno: no es código. | — |

**No se ha modificado una sola línea de Swift.** Ni diseño, ni reproductor, ni letras, ni cola, ni
álbumes, ni artistas, ni playlists.

---

## L. Problemas pendientes y hallazgos

Severidad: **P0** impide compilar/instalar/arrancar o expone datos; **P1** rompe una función
principal; **P2** problema secundario o riesgo relevante; **P3** menor.

| ID | Sev. | Título | Estado | Evidencia | Consecuencia / solución |
|---|---|---|---|---|---|
| `WEB-01` | **P1** | El resumen del run duplicaba `dist/` y ocultaba el fallo | **Corregido** | `ipa=$(ls dist/*.ipa)` era `dist/Lily-unsigned.ipa`, y se leía `"dist/$ipa.sha256"` → `dist/dist/...`. El `cut` fallaba dentro de `$( )` dentro de `echo`, donde `set -e` no lo alcanza. | La ejecución quedaba verde con el SHA-256 vacío en el resumen. Ahora la ruta es determinista y el checksum se lee antes, con verificación de longitud y de coincidencia con `build-info.json`. |
| `WEB-02` | P2 | Expresiones de Actions interpoladas en shell | **Corregido** | 4 usos de `${{ steps... }}` dentro de scripts. | Endurecido pasando los valores por `env:`. |
| `WEB-03` | P2 | Checksum leído de forma que un fallo no se veía | **Corregido** | Igual que `WEB-01`, en el `echo`. | Ahora el paso falla si el checksum no son 64 caracteres hexadecimales. |
| `WEB-04` | P3 | `ls dist/*.ipa` se rompe con más de un `.ipa` | **Corregido** | — | Nombre calculado desde `PRODUCT`. |
| `VAL-01` | P2 | La validación no miraba el permiso de ejecución | **Corregido** | — | `[[ -x ]]` sobre `CFBundleExecutable`. |
| `VAL-02` | P2 | No se comprobaba el catálogo del icono | **Corregido** | — | `Assets.car` exigido si `CFBundleIconName` existe. |
| `VAL-03` | P2 | No se buscaban firmas anidadas | **Corregido** | — | `find -mindepth 2 -name _CodeSignature`. |
| `SIGN-01` | P2 | Re-firmar con otra identidad borra el llavero | **Documentado** | `Keychain.swift`: servicio `"Lily"`, sin grupo de acceso, `...ThisDeviceOnly`. | Tras cada re-firma con otro certificado hay que volver a iniciar sesión en Google, Last.fm y ListenBrainz. No es un defecto: es cómo funciona el llavero de iOS. |
| `SIGN-02` | P2 | Cambiar el bundle id deja contenedor nuevo | **Documentado** | `local.lily.ios` en `Config/Lily.xcconfig`; `FileStore` en `Application Support/Lily/`. | Ajustes, historial y descargas se pierden. Conservar `local.lily.ios`. |
| `SIGN-03` | P3 | El `.ipa` sin firmar no lleva claves de Last.fm | **Documentado** | `LastFMAPIKey = ""` en el `Info.plist` del producto. | Last.fm dirá que no está disponible; el resto de la app no se ve afectado. Las releases con secretos sí las llevan. |
| `IOS-01` | P2 | El mínimo es iOS 26.0 | **Documentado** | `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, `MinimumOSVersion 26.0`. | El iPhone debe llevar iOS 26 o posterior. No se rebaja: la app usa APIs de iOS 26/27. |
| `BG-01` | P2 | Descargas en segundo plano sin `URLSession` de fondo | **Documentado** | `AppModel.keepDownloading`, `Info.plist` solo con `audio`. | Con música sonando siguen; en reposo, iOS suspende y se reanudan al volver. |
| `PROJ-01` | P3 | Iconos de iPad dentro de una app solo-iPhone | **Abierto** | `UIDeviceFamily = [1]` pero el `.app` trae `AppIcon76x76@2x~ipad.png` y `CFBundleIcons~ipad`. | Inocuo; ~22 KB. Se arreglaría quitando las tallas iPad del catálogo, sin tocar código. |
| `PROJ-02` | P3 | Aviso `IDERunDestination ... is empty` en cada build | **Abierto** | Aparece en cada compilación. | Cosmético: el destino va fijado en la invocación y el binario es `IOS`. Se quitaría compartiendo un scheme con plataforma declarada. |
| `PROJ-03` | P2 | El proyecto firma por defecto; el build sin firma depende de overrides | **Documentado** | `CODE_SIGNING_ALLOWED = YES`, `CODE_SIGN_IDENTITY = Apple Development` en los ajustes del proyecto. | Un `Archive` desde Xcode sale firmado y no sirve para re-firmar. La ruta sin firma es `scripts/build-ipa.sh`, y es la única que usa el workflow. Es intencionado: no se rompe la firma normal del proyecto. |
| `CI-01` | — | Workflow nunca ejecutado en GitHub | **No verificado** | — | Sin acceso a ejecuciones de Actions desde aquí. Se ha validado lo que se podía: YAML, sintaxis de los 6 bloques `run`, y el mismo build y la misma validación ejecutados de verdad. |
| `DEV-01` | — | Nada probado en iPhone físico | **No verificado** | — | Reproducción en segundo plano, pantalla bloqueada, AirPods, interrupciones, AirPlay y rendimiento siguen pendientes de una prueba real. |
| `AUD-01` | P3 | No existía informe de producción | **Corregido** | — | Este documento. |

**Descartado / no aplicable:** fugas de memoria (sin Instruments no se puede afirmar ni negar),
condiciones de carrera confirmadas (no se ha encontrado ninguna; hay mecanismos de descarte de
respuestas viejas por inspección, no por prueba de estrés), problemas de ATS (no hay excepciones que
justificar), dependencias vulnerables (no hay dependencias de terceros).

---

## M. Evaluación por categorías

Puntuaciones sobre 10, con el criterio y la evidencia a la vista. No se puntúa 10 nada que no se haya
podido probar en dispositivo.

| Categoría | Nota | Criterio |
|---|---|---|
| Arquitectura | 9 | Tres módulos con responsabilidades claras, una fuente de verdad por dominio, estado de posición fuera del árbol observable. No se propone reescritura. |
| Calidad del código | 9 | Comentarios que explican el *porqué*, `lint.sh` en verde, concurrencia estricta de Swift 6 (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `swiftLanguageModes: [.v6]`). |
| Estabilidad | 7 | Compila y valida; 77 archivos de prueba en SwiftPM. Sin ejecución en dispositivo ni prueba de estrés de red. |
| Diseño | 9 | Coherencia medida en tokens compartidos (`Metrics`, `Theme`, SF Symbols). Sin capturas nuevas que lo confirmen. |
| Reproductor | 8 | Cadena completa y comprensible, con degradación por cliente y refresco de URLs. Sin medir latencia real. |
| Lyrics | 8 | Sistema más complejo del proyecto, con pruebas geométricas propias. Rendimiento sin medir. |
| Cola | 9 | Orígenes separados y `rank` para deshacer el shuffle sin destruir el orden manual; cubierto por 6 archivos de prueba de cola. |
| Red | 8 | Reintentos, *backoff*, allowlists, HTTPS obligatorio. Sin pruebas contra fallos de red reales. |
| Persistencia | 9 | JSON atómico con tickets, sin migraciones, llavero para secretos. |
| Rendimiento | 6 | No medido. Riesgo identificado en `LyricsPanel` y en el consumo de `Assets.car`. |
| Memoria | 5 | No instrumentada; se desconoce. No se afirma nada. |
| Seguridad | 8 | Sin secretos, sin entitlements, HTTPS, llavero *device-only*. Falta revisión de dependencias de sistema, que no existen. |
| Accesibilidad | 7 | Reduce Motion y VoiceOver considerados; sin auditoría con VoiceOver real. |
| Mantenibilidad | 9 | Scripts compartidos entre local, CI y Release; el workflow no duplica la lógica de compilación. |
| Cobertura de pruebas | 7 | Buena en paquetes (cola, motor, parsers, lyrics); nula en la capa SwiftUI. |
| Preparación de Release | 9 | Release optimizado, sin assertions, símbolos recortados, sin rutas del build en el paquete. |
| Preparación para sideloading | 8 | Paquete limpio, sin firmas ni perfiles, sin frameworks anidados. La firma real no se ha probado. |
| Reproducibilidad de Actions | 8 | Runner y Xcode fijados y verificados contra la documentación; sin dependencias que resolver. La ejecución en GitHub no se ha visto. |

---

## N. Documentación consultada

- Apple, *Xcode Build Settings Reference*: `CODE_SIGNING_ALLOWED`, `CODE_SIGNING_REQUIRED`,
  `DEPLOYMENT_POSTPROCESSING`, `GENERATE_INFOPLIST_FILE`, `ASSETCATALOG_COMPILER_APPICON_NAME`.
- Apple, *Placing content in a bundle* y *Diagnosing issues with entitlements*: estructura de
  `Payload/<app>.app` y diferencia entre `Info.plist`, capabilities y entitlements de firma.
- Apple, *Testing a release build*: qué cambia con `-O`, `wholemodule` y `ENABLE_NS_ASSERTIONS = NO`.
- Apple, `AVAudioSession`, *Configuring your app for media playback*, `MPNowPlayingInfoCenter`,
  `MPRemoteCommandCenter`.
- GitHub, *Workflow syntax*, *Hosted runners*, *Manually running a workflow*, *Downloading workflow
  artifacts*.
- `actions/runner-images`, `images/macos/xcode-27-arm64-Readme.md`: sistema, arquitectura, Xcode 27.0
  / 27.1 / 27.2, SDK por versión y herramientas preinstaladas (`jq 1.8.2`). **Consultado y usado**
  para fijar `xcode-27` y `Xcode 27.2`.
- `actions/checkout` v7.0.1 y `actions/upload-artifact` v7.0.2, fijadas por SHA como ya hacían
  `ci.yml`, `live.yml` y `release.yml` de este repositorio. El SHA no se ha podido verificar contra la
  red desde este entorno; se conserva el que usan los workflows ya existentes, para no introducir una
  versión distinta de la que el resto del repositorio usa.
- Documentación pública de Feather y de las herramientas de sideloading para los requisitos de
  estructura del `.ipa`; **no** se ha probado ninguna.
