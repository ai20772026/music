# BitChord references

Coda's Tidal motion-art lookup is adapted from the `TidalCanvas` provider in
the user-supplied BitChord source tree
(`app/src/main/java/com/music/bitchord/data/canvas/TidalCanvas.kt`). The
playback backdrop and full-screen artwork presentation also draw on
`ArtworkMeshBackdrop.kt` and `NowPlayingScreen.kt` under
`sharedUi/src/jvmSharedMain/kotlin/com/music/bitchord/ui/player/`.

The mini-player expansion motion adapts the artwork-to-player transition in
`PlayerDock.kt`. The artist and album detail-page hierarchy and presentation
also draw on `ArtistPage.tsx`, `AlbumPage.tsx`, `DetailHeader.tsx`, and
`TrackList.tsx` in `web/app/src/`. Coda reuses its own UIKit/SwiftUI views,
provider models, and playback actions; no BitChord Kotlin or TypeScript code is
copied for these features.

The player backdrop ports the image-derived mesh from `ArtworkMeshBackdrop.kt`:
it averages the cover into a 6x6 grid, anchors the original bottom edge at the
artwork seam, rotates the rows below it, resamples to a softened 32x32 texture,
and crossfades changes. Motion-cover frames use the three-second capture cadence
and near-black-frame rejection from `NowPlayingScreen.kt`,
`PlayerHost.kt` and `FrameHeuristics.kt`.

The iOS portrait player uses Coda's original cover and transport layout, with a
single-line synchronized lyric preview informed by `NowPlayingScreen.kt`. The
SwiftUI renderer, AVPlayer decoder, playback state, lyrics, queue, and device
picker remain Coda implementations. No BitChord playback-control implementation
or AutoMix engine code is copied. `TidalMotionArtworkProvider.swift`,
`NowPlayingArtworkMeshBackdrop.swift`, `AnimatedArtworkVideo.swift`, and the
BitChord-adapted player presentation carry GPL-3.0-only attribution; the full
license text is in [`COPYING`](../COPYING).

Coda uses its own URLSession, response models, matching, cache, SwiftUI
rendering, and AVPlayer integration. No BitChord playback controls, Android UI
code, or AutoMix engine code is included; Coda's existing AutoMix remains its
separate implementation.
