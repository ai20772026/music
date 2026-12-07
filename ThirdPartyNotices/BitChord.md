# BitChord references

Coda's Tidal motion-art lookup is adapted from the `TidalCanvas` provider in
the user-supplied BitChord source tree
(`app/src/main/java/com/music/bitchord/data/canvas/TidalCanvas.kt`). The
playback backdrop and full-screen artwork presentation also draw on
`ArtworkMeshBackdrop.kt` and `NowPlayingScreen.kt` under
`sharedUi/src/jvmSharedMain/kotlin/com/music/bitchord/ui/player/`.

The player backdrop ports the image-derived mesh from `ArtworkMeshBackdrop.kt`:
it averages the cover into a 6x6 grid, anchors the original bottom edge at the
artwork seam, rotates the rows below it, resamples to a softened 32x32 texture,
and crossfades changes. Motion-cover frames use the three-second capture cadence
and near-black-frame rejection from `NowPlayingScreen.kt`,
`PlayerHost.kt` and `FrameHeuristics.kt`.

The iOS portrait player also adapts BitChord's visible grabber and bottom action
row layout from `NowPlayingScreen.kt` and `PlayerControls.kt`. The SwiftUI
renderer, AVPlayer decoder, playback state, lyrics, queue, and device picker
remain Coda implementations. No BitChord playback-control implementation or
AutoMix engine code is copied. `TidalMotionArtworkProvider.swift`,
`NowPlayingArtworkMeshBackdrop.swift`, `AnimatedArtworkVideo.swift`, and the
BitChord-adapted player presentation carry GPL-3.0-only attribution; the full
license text is in [`COPYING`](../COPYING).

Coda uses its own URLSession, response models, matching, cache, SwiftUI
rendering, and AVPlayer integration. No BitChord playback controls, Android UI
code, or AutoMix engine code is included; Coda's existing AutoMix remains its
separate implementation.
