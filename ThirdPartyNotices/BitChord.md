# BitChord references

Coda's Tidal motion-art lookup is adapted from the `TidalCanvas` provider in
the user-supplied BitChord source tree
(`app/src/main/java/com/music/bitchord/data/canvas/TidalCanvas.kt`). The
playback backdrop and full-screen artwork presentation also draw on
`ArtworkMeshBackdrop.kt` and `NowPlayingScreen.kt` under
`sharedUi/src/jvmSharedMain/kotlin/com/music/bitchord/ui/player/`. The SwiftUI
backdrop and AVPlayer rendition fallback are native Coda implementations.
The adapted `TidalMotionArtworkProvider.swift` and
`NowPlayingBitChordBackdrop.swift` files carry GPL-3.0-only SPDX headers; the
full license text is in [`COPYING`](../COPYING).

Coda uses its own URLSession, response models, matching, cache, SwiftUI layout,
and AVPlayer implementation. No BitChord playback controls, Android UI code,
or AutoMix engine code is included; Coda's existing macOS AutoMix remains its
separate implementation.
