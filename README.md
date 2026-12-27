# patches

Keeps each friend's World of Warcraft 3.3.5a client current without manual patching.

<!-- screenshot: The Windows launcher updating a client before starting the game (docs/patches.png) -->

- Each launch reads `manifest.txt` from the latest GitHub Release, which lists every file with its SHA-256 and URL, and stops unless the release key signed it.
- Downloads only changed files and checks each checksum before replacing anything.
- Replaces only the add-on folders it manages.
- Patches `Wow.exe` to allow digits in character names, low-level raids, 4 GB of memory, and inspecting enemies, keeping the original.

## Use

`client/` mirrors the game folder. Its launchers run `Tofu/tofu-patcher.ps1` on Windows or `Tofu/tofu-patcher.sh` on macOS under Wine or CrossOver. Private build scripts publish the releases; `manifest.txt` here copies the latest.

Requires the 3.3.5a client, build 12340. Release patch files hold Blizzard-derived data the license does not cover.

MIT License. Part of [Tofu Worldview](https://github.com/Tofu-Worldview-AzerothCore).
