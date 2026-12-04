# Online module (gpu/online)

Ported from the d3pc port's `runtime/gpu/bbnet20`: shadPS4's network, NP, HTTP/SSL and shadNet
libraries plus Diablo III's private PSN and Demonware hooks. The CPU runtime loads it with
`dlopen` only when `SANCTUARY_ONLINE=1` (the launcher writes the `BB_*` environment); offline
builds never touch it.

The Bloodborne-specific BBSC and The Hunter's Dream backends are not included. `bbsc_stubs.cpp`
keeps the vendored code linkable where it mentions those hooks. `stubs.cpp` forwards the module's
overlay calls to SanctuaryPort: `sanctuarygpu_overlay_banner` draws invitations/notices and
`sanctuarygpu_add_event_filter` lets the invitation dialog and on-screen keyboard receive SDL
events before the game.

Build it with:

```bash
bash tools/build_online.sh       # out/online/libsanctuarynet.so
```

The CPU runtime exports the host ABI the module needs (`runtime_memory_low_info`,
`runtime_memory_vma_info`, `runtime_services_push_event`, `runtime_restarting`, guest threads);
`src/runtime_online.c` configures the game identity and calls the image lifecycle hooks.

The title-auth verifier and UDP bootstrap patch is byte-checked and applies to **CUSA00242 01.46**
only. Other versions run offline through this module until their offsets are added.

Licensing: the vendored shadPS4 and bbport code keeps its SPDX notices and the repository's
[NOTICE](../../online/NOTICE); this module is GPL-2.0-or-later like the rest of SanctuaryPort.

## Supported game builds

The title-auth verifier and UDP bootstrap patch is byte-checked against two shipped builds of
CUSA00242, selected by the bytes found at each site (the version string is not used: merged 1.47
packages keep the base game's `APP_VER 01.00`):

| Build | Verifier | Bootstrap port site |
| --- | --- | --- |
| 01.46 | `0xde4db0` | `0xe75ddc` |
| 01.47 | `0xde5030` | `0xe7605c` |

Both sites moved by `0x280` between the builds, and the RIP-relative operand inside the verifier
(bytes 23-24) moved with them.

## Windows build (MSYS2 CLANG64)

The module is a DLL on Windows and reaches the runtime through the probe's export table, so the
runtime must be built first (its CMake exports every symbol and writes `sanctuary-probe.dll.a`):

```bash
bash build.sh                    # out/gpu/sanctuary-probe.exe + out/gpu/sanctuary-probe.dll.a
bash tools/build_online_win.sh   # out/online/sanctuarynet.dll
```

`build_online_win.sh` needs `protoc` and the CLANG64 packages `protobuf` (static), `openssl`,
`zlib`, `fmt`, `sdl3` and `zydis`. Copy the DLL and its runtime libraries next to the executable,
in `online\` beside `sanctuary-probe.exe`; the runtime loads it from there when
`SANCTUARY_ONLINE=1` (or `BB_ONLINE=1`).
