# Measurements

How the numbers in the README were taken, and what they do and do not prove.

## Machine

| | |
|---|---|
| CPU/GPU | Apple M1, 8 GB unified memory |
| OS | macOS 27.2.1 (Darwin 27.2.0) |
| Rosetta | 2, as shipped |
| Wine | wine-11.6 (Staging), aitorciki build |
| x87 JIT | rosettax87_jit, release `latest` (2026-03-23) |
| DXVK | 1.10.3-20250511 async (d9vk) |
| MoltenVK | 1.4.1, Vulkan 1.4.334, Metal 3 |

Single machine, single configuration. Ratios are the transferable part; absolute FPS will
differ on other hardware.

## x87 microbenchmark

A loop of x87 operations compiled for 32-bit Windows:

```
i686-w64-mingw32-gcc -O2 x87bench.c -o x87bench32.exe
```

Run three ways in the **same prefix**, same Wine:

| condition | time |
|---|---|
| plain `wine x87bench32.exe` | 4.188 s |
| `wine cmd /c x87bench32.exe` (child process), `ROSETTA_X87_PATH` set | **0.203 s** |
| through the Steam compatibility tool's `run waitforexitandrun` | **0.169 s** |

The middle row is the one that matters for Steam: it proves the JIT reaches a **child**
process, which is how Steam launches games.

An earlier run of the same loop on a different prefix gave 3.511 s -> 0.181 s (19.4x),
consistent with the above.

### x86_64 control

`rosettax87_jit`'s own `bench_div`, built for x86_64 and run with and without the loader:

| operation | stock | hooked | speedup |
|---|---|---|---|
| `fdiv_m64` | 131.8 ms | 0.66 ms | 199x |
| `fdivr_m64` | 134.2 ms | 0.64 ms | 209x |
| `fdivp` | 283.1 ms | 0.96 ms | 294x |
| `fdivrp` | 359.8 ms | 1.07 ms | 338x |
| `fidiv_m32` | 130.3 ms | 0.85 ms | 153x |
| `fidivr_m32` | 242.1 ms | 1.07 ms | 269x |

This is the control that shows the JIT itself works; the 32-bit numbers show it reaching
WoW64 processes.

## Game measurement

Grand Theft Auto: San Andreas, classic PC 1.00, a 100% save, a fixed camera over a dense
traffic junction in Las Venturas, 45 s capture after a warmup.

Frames are timestamped by an ASI plugin that hooks `IDirect3DDevice9::Present` on the main
device, so the numbers are present rate, not a counter read from the game.

| | FPS | p50 | p99 |
|---|---|---|---|
| Wine 11.0 + CrossOver WoW64 (reference) | 8.8 | - | - |
| **Wine 11.6 + x87 JIT + DXVK** | **57.5 - 59.9** | **16.66 ms** | 17.9 - 36.5 ms |

Passing runs: 6 of 17 attempts, median 59.66 FPS. p50 of 16.66 ms is a 60 Hz present
interval, i.e. the frame limiter or vsync, not a ceiling of the stack.

### Caveats on the game numbers

- **The pass rate is low and the failures are fixture-side.** The harness teleports the
  player to a fixed anchor and rejects any sample where the player is more than 12 m from
  it. On this stack the player does not always settle inside that radius, so 11 of 17
  attempts aborted before producing a sample. The passing runs are a biased subset; treat
  the median as indicative.
- **The reference row used different settings.** Its settings file had the in-game frame
  limiter on, which caps at 30 FPS. That does not affect its 8.8 FPS, but it means the two
  rows are not a fully controlled comparison.
- **Memory pressure matters.** On this 8 GB machine, with a browser and a terminal open,
  free memory was frequently under 100 MB with ~5 GB of swap in use. Under that pressure
  even a `grep` over a log can stall for minutes, and game runs are unreliable. All numbers
  above were taken with the machine otherwise idle enough to complete a run.
- **Absolute FPS is not a GPU benchmark.** The scene is CPU-bound on this stack, which is
  the point: the JIT is what moves it from 9 to 60.

## Reproducing

```bash
# 32-bit x87 loop, before and after
wine x87bench32.exe
ROSETTA_X87_PATH=~/Applications/Wine-RosettaX87/rx87/runtime_loader \
  wine x87bench32.exe

# confirm the loader is wrapping the process during a game
pgrep -fl runtime_loader

# present rate, straight from the compositor
MTL_HUD_ENABLED=1 winex87 game.exe
```

## What these numbers do not claim

- That every DX9 game runs at 60 FPS. A game that is GPU-bound, badly threaded, or capped
  in its own options will not.
- That the stack is stable for long sessions. Nothing here was soaked.
- That the ratio holds on other Apple Silicon. An M3 or M4 has different Rosetta behaviour
  and the JIT's benefit will differ.
