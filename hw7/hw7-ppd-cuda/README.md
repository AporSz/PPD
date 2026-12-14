# HW7 — CUDA in-place 2D matrix convolution

In-place 2D convolution on the GPU. The input matrix `F` (N×M) is overwritten by
its own convolution with an odd `k×k` kernel `C`, using clamped/replicated
borders (an out-of-range neighbour snaps to the nearest valid cell). This is the
DPP Laboratory 2 topic, built on the CPU solution in `hw3/hw3-ppd-cpp`.

The assignment's core constraint: **no second full N×M matrix** is allocated on
host or device. `F` is convolved in place; only small auxiliary seam strips
(O(k·M + k·N)) are used.

## Layout

```
model/       Matrix (abstract) + DynamicMatrix (flat row-major int*, exposes data())
executors/   ConvolutionExecutor (abstract), GeneralSequentialExecutor, CudaExecutor
tasks/       GeneralSequentialTask (CPU baseline for any odd k)
cuda/        convolution.cu / .cuh  (the kernels + host launch wrapper)
main.cpp     CLI, file I/O, timing, verify()
scripts/     generators + benchmark runners (Linux .sh and Windows .ps1)
CMakeLists.txt
```

## Build

Needs the CUDA Toolkit (nvcc) and a host compiler (gcc on Linux, MSVC on
Windows), plus CMake ≥ 3.20. The architectures are pinned to `75;89`
(GTX 1650/1660 = sm_75, RTX 4060 = sm_89) in `CMakeLists.txt`.

**Linux (nvcc + gcc):**
```bash
# if nvcc isn't on PATH (Arch default install):
export PATH=/opt/cuda/bin:$PATH
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
# binary: build/hw7_ppd_cuda
```

**Windows (nvcc + MSVC, PowerShell):**
```powershell
# run from a "x64 Native Tools" prompt, or with MSVC on PATH; nvcc comes with the CUDA Toolkit
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --parallel
# binary: build\hw7_ppd_cuda.exe  (or build\Release\hw7_ppd_cuda.exe with VS generators)
```

## Run the program directly

The program resolves inputs/outputs under `../files/` with a `../`-strip
fallback, so run it **from the `build/` directory** (one level under the
project), the same relative layout the hw3 runner used.

CLI: `hw7_ppd_cuda <mode> [block]`
- `s` — sequential CPU baseline; writes `files/sequential.txt` (the reference).
- `c` — CUDA run; verifies its `files/output.txt` against `files/sequential.txt`.
- `block` — tile side B for the CUDA kernel (default 16). Required but ignored for `s`.

Input files (format: first line rows, second line cols, then the values):
- `files/date.txt` — matrix F
- `files/ConvolutionM.txt` — kernel C (square, odd k)

```bash
# from the project root, inputs already generated:
(cd build && ./hw7_ppd_cuda s)       # make the reference
(cd build && ./hw7_ppd_cuda c 16)    # CUDA, prints:  total_gpu_ms <x>  kernel_ms <y>
```

`s` prints one number (wall ms). `c` prints `total_gpu_ms <x>  kernel_ms <y>`:
- `total_gpu_ms` — H2D copy + both kernels + D2H copy (chrono).
- `kernel_ms` — kernel-only time (cudaEvent).
File I/O is excluded from both. The first CUDA call also pays one-time context
init, so `kernel_ms` is the number to trust for compute cost.

## Generate inputs

`scripts/generateMatrixCuda.py <n> <m> [k=3]` writes `files/date.txt` and
`files/ConvolutionM.txt` and clears any stale `output.txt`/`sequential.txt`.
`k` must be odd.

```bash
python scripts/generateMatrixCuda.py 1000 1000 5     # 1000x1000 F, 5x5 kernel
```

## Benchmark scripts

Two matched pairs, one per OS. They build the project, run a config 10× while
verifying every CUDA run against the sequential reference, and write CSV rows
with both `time_ms` and `kernel_ms` (per-run plus an `average` row).

Single configuration:
```bash
# Linux
scripts/scriptCuda.sh  s 16                 # sequential reference, 10 runs
scripts/scriptCuda.sh  c 16 results.csv     # CUDA, 10 runs, verified + timed
```
```powershell
# Windows
.\scripts\scriptCuda.ps1 s 16
.\scripts\scriptCuda.ps1 c 16 results.csv
```

Full sweep (tiny/non-square/non-divisible-by-B sizes, k=3 and k=5) → `all_results.csv`:
```bash
# Linux
scripts/run_all_cuda.sh                      # --dry-run to preview, --start-id N to resume
```
```powershell
# Windows
.\scripts\run_all_cuda.ps1                   # -DryRun to preview, -StartId N to resume
```

CSV columns: `timestamp,type,allocation,n,m,k,block,run,time_ms,kernel_ms`.

## How the in-place GPU convolution works (two-phase block-seam)

A 2D grid of `B×B` blocks maps `threadIdx.x → column`, `threadIdx.y → row` so
global reads stay coalesced on the row-major buffer. Each block loads its
`(B+2r)×(B+2r)` tile (own cells + an `r`-wide halo, `r = k/2`, halo clamped to
the matrix edge) into shared memory, then every thread convolves from shared
memory. `C` lives in `__constant__` memory (all threads read the same values).

**The race the two phases avoid.** A block's halo reads the *original* values of
cells owned by neighbouring blocks. If phase 1 wrote a convolved value into a
cell that a neighbour still needs to read as an original, the neighbour could
read the wrong (already-convolved) value — a cross-block read/write race.

**Seam classification.** A cell within `r` of an *internal* block boundary (a
boundary that has another populated block on the other side) is read by that
neighbour. Those are "seam" cells; everything else is "interior". True
matrix-edge boundaries have no neighbour beyond them, so edge cells are not
seams for that direction.

**Phase 1** computes every cell from shared memory, then:
- interior cell → written straight to `d_F` (safe, no neighbour reads it);
- seam cell → its result is *parked* in a compact strip buffer, leaving the
  original in `d_F` intact for neighbours.

**Compact seam storage (not a second N×M matrix).** Two strip buffers:
- horizontal strips: for each internal horizontal grid line, the `2r` rows
  straddling it across all M columns;
- vertical strips: for each internal vertical grid line, the `2r` columns
  straddling it across all N rows.

Total size is proportional to the number of internal grid lines,
`2r·(gridY−1)·M + 2r·(gridX−1)·N` ints — O(k·M + k·N), never N×M. A **corner**
cell (near both a horizontal and a vertical line) is parked in *both* strips;
both hold the same computed value, so committing either is correct and nothing
is dropped or double-counted.

**The barrier.** Phase 1 and phase 2 are separate kernel launches. A kernel
launch boundary is a grid-wide barrier: every phase-1 block has finished all its
original reads before any phase-2 thread runs.

**Phase 2** copies each parked seam value from its strip back into `d_F`. By now
all originals have been consumed, so overwriting seam cells is safe. Interior
cells do nothing.

**Correctness baseline.** `GeneralSequentialTask` computes the same clamped
convolution in place on the CPU for any odd `k`, using a rolling window of the
`k` most recent *original* rows so an in-place write never destroys a value a
later row still needs. Its output is the reference `verify()` checks the GPU
result against, line-by-line (trailing `\r`/spaces trimmed).

Verified correct for k=3 and k=5 across 10×10, 10×10000, 10000×10,
not-divisible-by-B sizes, the single-block grid (no seams), and B<2r.
