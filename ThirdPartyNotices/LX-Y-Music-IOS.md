# LX-Y-Music-IOS

`MiguSongLookup.swift` adapts the Migu catalog request signing and search
response mapping from `src/utils/musicSdk/mg/musicSearch.js`.
`KuwoSongLookup.swift` adapts the Kuwo search response and audio-tier mapping
from `src/utils/musicSdk/kw/musicSearch.js`. The source project is licensed
under Apache License 2.0; its license is included in
[`LX-Y-Music-IOS-LICENSE`](./LX-Y-Music-IOS-LICENSE).

LX-Y-Music-IOS has no bundled Migu or Kuwo playback URL adapters in its API
source registry. Coda therefore uses its existing user-configured custom
source runtime to resolve the audio URL.
