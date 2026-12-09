# Album and EP appearance — implementation and validation

## Status

The real album route has been replaced, and the current iOS simulator build succeeds. Visual acceptance is **not certified**: this environment cannot capture or interact with the running iOS screen, and its build Mac has no Core Image rendering device. No claim of pixel-perfect fidelity, measured frame rate, successful device interaction, or visually invisible seams is made.

## Reference analysis before implementation

The supplied screenshots, not the older project screenshots in `docs/`, define the composition. The iOS 26.3 half of the comparison image is explicitly excluded.

Normalizing the two principal references by width (rather than comparing differently sized screenshots directly):

| Feature | emails i can't send | Harry's House | Implementation at standard text size |
| --- | --- | --- | --- |
| Artwork | Edge-to-edge, behind status/navigation | Same; no independent cover card | Full available width, original aspect ratio |
| Title top | Approximately 1.02 W | Approximately 1.05 W | Original artwork height + 0.04 W |
| Back | Roughly 44-point circle, 16-point outer margin | Same native floating control | Native iOS navigation Back, editor toolbar role; retains swipe-back |
| Share and More | One capsule | One capsule | 102 × 44, two 50-point targets, Regular glass |
| Playback | Circular shuffle, dark capsule, circular add | Same with saved checkmark | 48 / 160 / 48 wide, 48 high, 14-point gaps |
| Typography | Bold title, regular artist, small secondary metadata | Same | 22 / 20 / 11.5 points, SF system font |
| Description | Two left-aligned lines | Truncated text with More | 15 points, two lines initially, expansion when truncated |
| Tracks | Compact single-line rows, no repeated artwork | Same | Minimum 52 points; title at x=50; menu centre 26 points from trailing edge |
| Separators | Low-contrast; title-aligned inset | Same | One physical pixel; adaptive colour; initial rule inset 20 |

These are estimates from the supplied images, not measurements of the running implementation. Glyph bounds differ from SwiftUI line boxes. Insets around native navigation controls remain system-managed.

The warm references retain different colours across the bottom of the photograph, then converge under the metadata/list. Their approximate list colours (#D3C4AF and #E3D4C9) are comparison targets only: neither value nor either album name occurs in the production extraction algorithm. The purple comparison, blue/green covers, and dark examples establish that lightness must follow artwork, not the phone's appearance. The Red / Radical Optimism reference demonstrates independent contrast choices, not a single dark overlay applied to every album. Glass is restricted to floating controls, not the artwork or track rows.

## Architecture and routing

- `PageScreen.swift`: `Route.album` always opens `AlbumDetailView` with its existing `PageModel`. Albums, EPs and singles already share this route. Loading no longer briefly displays the old floating-cover skeleton or rising-card transition.
- `AlbumDetailView.swift`: one native vertical scroll, metadata, actual description, actual track sections, footer and all existing related/version sections. No replacement provider or duplicate route.
- `AlbumControls.swift`: existing Play/Shuffle/radio, library mutations, share/copy, downloads, pins and blocking, routed through the existing actions. The standard Back button is retained rather than replacing its navigation gesture.
- `AlbumTrackRow.swift`: compact numbered rows, current-track equalizer, actual download status and known liked state; the existing `TrackMenu` retains queue, next, radio, playlist, library and link actions.
- `AlbumDynamicType.swift`: restores the system's full accessibility sizes locally; other pages retain their existing type cap. Rows and controls grow. Reduce Motion disables the new fades/symbol replacement; native Regular glass handles Reduce Transparency and increased contrast.
- `AlbumAppearance.swift`, `Theme.swift`: album-only role colours. The original theme initializer and player palette remain unchanged.
- `TabRoot.swift`: only an active album destination passes its palette to its tab's existing mini player and tab-bar appearance. The mini player's implementation, transport and full-screen transition are untouched.

Home, search, library, artist discography, downloads, recommendation cards and related versions already resolve album cards through `Card.route` / `Route.album`. `Route.browse` remains a shelf/discography listing, not an alternative album detail page.

## Data fidelity

The existing album header contains title, artist display string, type, year/count/duration in `meta`, optional description, thumbnail, playlist/radio IDs and optional library state. The view displays only these available data. Artist navigation is offered when the linked artist matches the header name.

There are no genre, explicit-content, copyright, exact release-date, disc-number or lossless/Atmos fields exposed by these models. They are not inferred or fabricated. A named numbered track section can retain its supplied section heading; no fake disc boundaries are introduced. Existing Other versions sections remain present; unrelated recommendations are not invented.

The current Apple motion lookup requests only name, artist and editorial video. It does not expose artwork colour metadata to album pages. This implementation therefore uses the app's existing static thumbnail source and its own palette, with no MusicKit dependency and no changes to content or motion providers. It does not start another video player or analyse animation frames.

## Palette extraction

`AlbumPalette.swift`:

1. Decode/sample the actual image into a 96 × 96 sRGB analysis bitmap. This sampling grid is for statistics only; the displayed photo is never stretched.
2. Convert sample colours to OKLab for six deterministic, weighted k-means clusters, eight iterations.
3. Weight every sample by `0.18 + lowerWeight × (2.2 + lateralWeight)`. `lowerWeight` is a fifth-order smoothstep from normalized y=0.45 to 1.0. The side term favours the environment around a central subject. Upper samples still contribute global identity.
4. Choose the strongest spatially weighted cluster, with a small contribution from perceptually adjacent secondary clusters. Opposing high-contrast colours are not globally averaged into an unrelated grey/brown.
5. Sample seven broad horizontal regions in the bottom 22%, preserving lower-left, centre and lower-right differences. Sample 24 horizontal bands independently for navigation/status appearance.
6. Choose black or white primary ink by actual relative-luminance contrast. Derive secondary/tertiary ink with at least 4.5:1 against the stable list colour; derive separate separator and secondary-control fills. Primary capsule uses the inverse high-contrast pair.
7. The diffuse metadata field solves contrast correction analytically in linear light, avoiding discrete colour buckets. It does not darken or lighten the intact photograph.

No album-specific corrections, mandatory darkening, universal pastel conversion or system-mode palette inversion are used.

## Multilayer artwork composition

`AlbumArtworkRenderer.swift` builds one opaque cached composition before scrolling begins:

- A continuous base colour extends behind all content and safe areas.
- Seven broad lower-edge samples generate a low-frequency colour field at 96 pixels wide. Gaussian spatial weights preserve left/right differences initially, then widen from 0.12 W to 0.42 W.
- The original high-resolution image is scaled uniformly to the display width and aligned to the top, without corner radius, margins, outer shadow or crop.
- `CIMaskedVariableBlur` uses a 16-bit grayscale, linear-light spatial mask. Blur starts at 0.82 of the photograph's height and reaches its maximum at 1.12 of it. The maximum is 45 screen points, converted as `45 × renderPixelWidth / viewPointWidth`.
- Alpha, not blur, now carries the dissolve: a monotone-cubic mask holds the photograph at full opacity to 0.73 of its height, then falls smoothly to exactly zero at its lower edge.
- Alpha weighting happens before the blur: the source is filtered as premultiplied `(A·C, A)`, so lower-edge pixels that are disappearing cannot seed bright reflections of white lettering into their neighbours. The blurred image then divides by its own blurred alpha, with an alpha floor of 0.08 to keep the division bounded, restores full alpha inside the photograph and applies the alpha mask once afterwards. The photograph is therefore neither double-faded nor colour-shifted.
- The chromatic extension keeps its unchanged colours, but it is no longer an opaque layer of its own. It is composited over the album's solid page colour with its own monotone opacity: 0.7 of the extension at most, falling smoothly to exactly zero by 1.10 photograph heights on a square cover. That removes the grey cloud that used to outlive the photograph behind the title, while a cover whose lower edge already matches its page colour looks unchanged. Text colours are solved against that solid page colour, so the weaker extension also moves the real backdrop closer to the reference they were derived from.
- The field converges to the page colour from 0.90 W to 1.40 W with fifth-order smoothstep. Its horizontal variation also decreases continuously. Non-square images shift these zones relative to their actual bottom; the photo is not forced into a square.
- Inputs are clamped before blur; finite overscan of three maximum radii prevents unbounded filter work. The final image is cropped to the intended extent. Colour mixing uses linear sRGB; Core Image uses a half-float linear working space and sRGB output.

The upper 0.82 of a square cover has a zero-blur mask and full source opacity. Mask values and processing geometry are not tied to one screenshot resolution. Native bottom `scrollEdgeEffectStyle(.soft, for: .bottom)` is a separate control-legibility effect, not the artwork blend.

## Loading, memory and performance

`AlbumArtworkStore` is an actor separate from the main actor. It reuses one `CIContext`, checks cancellation during sampling/field construction and before publishing, and relies on the existing image pipeline's coalesced cancellable downloads.

- LRU prepared-surface cache: 40 MiB maximum retained cost.
- Palette history: at most 128 URLs, independent of screen size.
- Prepared-image key: URL, view width in points, requested pixel width and the renderer's pipeline revision, so a surface cached by an older composition is never reused; output is capped at 1440 pixels wide.
- An already decoded thumbnail may be prepared first. Its palette is retained for the full-resolution replacement, so text colour does not flip when the larger file arrives.
- Artwork and text become visible with their palette, not as separately arriving gradient/image layers. Full-resolution replacement uses a short opacity transition unless Reduce Motion is enabled.
- Rotation keeps the existing prepared surface while a correctly scaled replacement is produced.
- Memory warnings purge the prepared cache and Core Image intermediate caches. A visible page retains its own result.
- Scroll reports a quantized band only to `AlbumChrome`, observed by the navigation modifier. Playback time is not read by the page or renderer. Track/playback state remains in the affected controls/rows.

## Verification and limits

Successful checks performed:

- iOS simulator compilation through `xcodebuild`; subsequently the app's `xcode_build` also completed successfully.
- Project lint after removing force unwraps from production code.
- `scripts/check-album-artwork.swift`: extraction from eight uniform colour families, colour preservation, primary/secondary/tertiary contrast, top-versus-bottom orientation, contrasting lower corners, spatial variation and analytic field convergence/metadata contrast.

Explicitly **not passed / not observed**:

- The compositor's pixel checks. On this remote Mac `MTLCreateSystemDefaultDevice()` returns nil. Both default and software Core Image contexts return nil even for an 8 × 8 constant-white image. The script detects that independent baseline and marks render-dependent checks SKIPPED, rather than treating them as successes. On a render-capable host it additionally checks four widths (320, 390, 402, 430), alpha/edge halos, original-image boundary continuity, non-square ratios and low-resolution artwork, writing PNGs under `.checks/`.
- Actual iOS screenshots, comparison overlays, enlarged seam inspection, native Liquid Glass appearance, status-bar switching under this hosting/navigation hierarchy, interactive scrolling, VoiceOver interaction, live library/download actions and device frame pacing.
- Harry's House, emails i can't send, Sweetener, Thank U, Next, Positions, Eternal Sunshine, SOS or GUTS in the running app. The supplied references were analysed; those albums were not opened or played here.
- Screenshot validation of long titles, multi-disc releases, large libraries or every Dynamic Type size. The code supports wrapping/growing layout and existing sections, but device evidence is still required.

No files in lyrics, full-screen Now Playing, playback/queue/download services, synchronization or content providers were changed in this redesign. That is source isolation, not a claim that an on-device regression suite was run.

## Documentation consulted

- https://support.apple.com/en-us/123075 — fullscreen album/playlist backgrounds in the iOS 26.4 notes.
- https://9to5mac.com/2026/03/25/apple-music-in-ios-26-4-has-new-design-for-albums-playlists-and-more/ — artwork-complementary track-list backgrounds, not necessarily a literal dominant-pixel match.
- https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views — Regular glass, container grouping and avoiding overlapping glass layers.
- https://developer.apple.com/documentation/coreimage/cimaskedvariableblur — black mask means no blur, white means maximum blur. Filter attributes confirm the green mask channel; a grayscale mask sets all channels consistently.
- https://developer.apple.com/documentation/coreimage/ciblendwithmask — foreground/background interpolation with grayscale mask.
- https://developer.apple.com/documentation/musickit/artwork — optional background and text colours; not exposed by the current album model.
- https://developer.apple.com/design/human-interface-guidelines/materials
- https://developer.apple.com/design/human-interface-guidelines/color
- https://developer.apple.com/videos/play/wwdc2025/219/ — adaptive Regular glass, navigation/content separation, scroll-edge effects and automatic accessibility adaptations.

The developer pages required the browser because plain-text extraction was incomplete; the browser read the API examples. No private APIs, shader downloads, new packages or service credentials were introduced.
