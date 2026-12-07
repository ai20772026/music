# BitChord references

Coda's Tidal motion-art lookup is adapted from the `TidalCanvas` provider in
the user-supplied BitChord source tree (`app/src/main/java/com/music/bitchord/data/canvas/TidalCanvas.kt`).
That source is distributed under GPL-3.0. The Swift provider keeps its own
GPL-3.0-only SPDX header; the full license text is in [`COPYING`](../COPYING).

The adaptation is limited to resolving Tidal `videoCover` metadata for the
now-playing artwork. Coda uses its own URLSession, response models, matching,
cache, and AVPlayer presentation. No BitChord AutoMix engine code is included;
Coda's existing macOS AutoMix remains its separate implementation.
