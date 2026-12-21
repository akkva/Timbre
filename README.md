<div align="center">

<h1>
  <picture>
    <img src="https://github.com/user-attachments/assets/f99c120f-c1f7-40e8-90aa-091af7b62e4f" width="40" height="40" align="top">
  </picture>
  Timbre
</h1>

<p>A fast, lightweight native macOS local music player built with Swift.</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://github.com/user-attachments/assets/ac5ff942-265e-4146-bb49-3e597fb2f9b9">
  <source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/e3e69a7d-b9d4-494e-964f-71c0e0606e14">
  <img alt="Preview">
</picture>

</div>

## Features

- **Interface**: Liquid Glass and a classic macOS layout.
- **Performance**: Fast local playback with clean polish and zero bloat.
- **Library**: Multi-folder support and multiple queues with independent playback state.
- **Formats**: MP3, M4A, AAC, FLAC, WAV, AIF, AIFF, CAF, and ALAC.

## Requirements

macOS 15.6 or later

## Build

Requires Xcode:
```bash
cd Timbre
./scripts/build-release.sh
```

## Acknowledgments

- Based on [Musico](https://github.com/SEANPNEX/Musico) (originally MIT-licensed), reimagined with a redesigned UI and interactions.
- [LRCLIB](https://lrclib.net) — open synced-lyrics database.
- [LyricsKit](https://github.com/ddddxxx/LyricsKit) (and [MxIris-LyricsX-Project/LyricsKit](https://github.com/MxIris-LyricsX-Project/LyricsKit)) — referenced for lyrics provider implementations, decryption, and syllable parsing logic (MPL-2.0).

## License

Timbre is licensed under the GNU General Public License v3.0 (see [LICENSE](https://github.com/akkva/Timbre/blob/main/LICENSE)). Any earlier MIT-licensed distributions remain governed by the MIT License; see [THIRD_PARTY_NOTICES](https://github.com/akkva/Timbre/blob/main/THIRD_PARTY_NOTICES.md) for upstream and third-party notices.
