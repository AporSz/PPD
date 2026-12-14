# HW7 — technical documentation

In-place 2D matrix convolution in CUDA. This document explains the problem, the
data model, every source component, and the GPU algorithm in enough depth to
defend each line under questioning. For build/run quick-start see `README.md`.

---

## 1. Problem

Given:
- `F` — an `N×M` integer matrix (input `files/date.txt`).
- `C` — an odd `k×k` convolution kernel (input `files/ConvolutionM.txt`), with
  `r = k/2` (integer division).

Compute the 2D convolution **in place** — the result overwrites `F`'s own
buffer:

```
F'[i][j] = Σ_{a=0..k-1} Σ_{b=0..k-1} F_clamped(i + a - r, j + b - r) * C[a][b]
```

Equivalently, with offsets `da = a - r`, `db = b - r` running `-r..r`:

```
F'[i][j] = Σ_{da=-r..r} Σ_{db=-r..r} F_clamped(i+da, j+db) * C[da+r][db+r]
```

**Border rule — clamped / replicated edges.** An out-of-range neighbour index
snaps to the nearest valid cell: `clamp(idx, 0, dim-1)`. This matches
`DynamicMatrix::get` and `Matrix::convolveAt` in the hw3 solution.

**Hard constraint.** No second full `N×M` matrix may be allocated, on host or
device. Only auxiliary buffers of `O(k·M + k·N)` order are allowed. The result
must land back in `F`'s own storage.

Input file format (same as hw3): line 1 = row count, line 2 = column count, then
the rows of values. `Matrix::fromFile` reads with `>>`, so single- or multi-line
spacing both parse.

---

## 2. Data model (reused from hw3, do not rewrite)

- `model/Matrix.h` — abstract matrix: `get/set`, `getN/getM`, `getRow/getColumn`,
  `toFile/toString/equals`, and the statics `convolveAt` and `fromFile`.
- `model/DynamicMatrix.{h,cpp}` — concrete matrix backed by a **single flat
  row-major `int*`** of size `n*m`. Cell `(i,j)` is at `a[i*m + j]`. It exposes
  `int* data()` / `const int* data() const` — the pointer handed to
  `cudaMemcpy`. `get` applies the clamped border; `set` and the row/column
  accessors bounds-check and throw `std::out_of_range`.

The flat layout is what makes the GPU path cheap: `data()` is already a
contiguous buffer, copied to the device in one `cudaMemcpy` and indexed
identically on both sides (`row*m + col`).

---

## 3. Component overview

```
main.cpp                         CLI, path resolution, timing, verify()
model/Matrix.{h,cpp}             abstract matrix + fromFile/toFile/convolveAt
model/DynamicMatrix.{h,cpp}      flat row-major storage, data()
executors/ConvolutionExecutor.h  abstract executor interface (from hw3)
executors/GeneralSequentialExecutor.h   CPU baseline executor (any odd k)
executors/CudaExecutor.h         GPU executor: flattens C, calls the CUDA layer
tasks/GeneralSequentialTask.h    the actual in-place CPU convolution
cuda/convolution.cuh             host entry point declaration
cuda/convolution.cu              kernels (phase 1 + phase 2) + host wrapper
```

The design mirrors the hw3 OOP shape: an abstract `ConvolutionExecutor` with
concrete implementations chosen once in `main`, then driven through the base
interface.

### 3.1 `main.cpp`

- CLI: `hw7_ppd_cuda <mode> [block]`.
  - `s` — sequential baseline; writes `files/sequential.txt` (the reference).
  - `c` — CUDA; verifies its `files/output.txt` against `files/sequential.txt`.
  - `block` — tile side `B` (default 16); required but ignored by `s`.
- Validation: kernel must be **square and odd** (even `k` rejected with a clear
  `Error:` message); block size must be positive. Bad CLI prints `Error: ...`
  and the usage string to `cerr` and returns non-zero.
- Path resolution: `resolvePath` tries `../files/<name>` then strips the `../`
  as a fallback, so the program works whether it is run from the project root or
  from `build/`. The benchmark scripts run it from `build/`.
- `verify(sequentialPath, outputPath)` compares line by line, trimming trailing
  `\r` and spaces, so it tolerates both `\n` and `\r\n` endings (portable across
  Windows/Linux outputs).
- Timing is reported after the compute call and **excludes file I/O**:
  - `s` prints one wall-clock millisecond value (`high_resolution_clock`).
  - `c` prints `total_gpu_ms <x>  kernel_ms <y>` (see §6).

### 3.2 `GeneralSequentialTask` (the correctness oracle)

The GPU result is only trusted because it matches this CPU baseline byte/line
for byte/line. The baseline must produce exactly the clamped convolution **and**
be in-place-correct.

In-place hazard: computing row `i` needs original rows `[i-r, i+r]`, but we are
about to overwrite row `i`. Solution — a **rolling window of `k` original
rows**:

- `window[a]` holds original row `i + a - r` (clamped to `[0, n-1]`), for
  `a = 0..k-1`. Primed for `i = 0` before the loop.
- Row `i` is computed from `window` and column indices clamped with `clampCol`,
  exactly matching the convolution formula and `Matrix::convolveAt`.
- After writing row `i` via `setRow`, the window slides down one: shift entries
  up by one and append original row `(i+1)+r` (clamped). Because `(i+1)+r > i`
  always, the appended row has **not** been overwritten yet, so the window only
  ever holds originals.

This is `O(N·M·k²)` time, `O(k·M)` extra memory — a clean sequential reference.

### 3.3 `CudaExecutor`

Holds a `DynamicMatrix*` (needs `data()`), the kernel `Matrix* C`, and the block
size. On `executeTask` it flattens `C` into a contiguous `vector<int>` (row
major) and calls `runCudaConvolution(F->data(), n, m, c_flat.data(), k, block,
kernelMs, totalMs)`. It stores and exposes the two timings.

---

## 4. GPU algorithm: two-phase block-seam in-place convolution

### 4.1 Grid and thread mapping

- `blockDim = (B, B)`, `gridDim = (ceil(M/B), ceil(N/B))`.
- `threadIdx.x → column`, `threadIdx.y → row`:
  `col = blockIdx.x*B + threadIdx.x`, `row = blockIdx.y*B + threadIdx.y`.
- The buffer is row major (`row*m + col`), so adjacent threads in a warp
  (adjacent `threadIdx.x`) touch adjacent addresses → **coalesced** access.
- First statement of the compute section: `if (row >= n || col >= m) return;`
  (handles `N`/`M` not divisible by `B`).

### 4.2 Shared-memory tile with halo

Each block loads a `(B+2r) × (B+2r)` tile into `extern __shared__ int tile[]`:
the block's own `B×B` cells plus an `r`-wide **halo** on every side. Halo global
indices are clamped to the matrix edge (`clampIdx`), implementing the replicated
border directly in shared memory.

The load is **cooperative and strided**: because the tile side `B+2r` can exceed
the block side `B` (and must still be filled even when `B < 2r`), each thread
loops `ty = threadIdx.y, +blockDim.y, ...` and `tx = threadIdx.x, +blockDim.x,
...` across the whole tile. `__syncthreads()` then guarantees the tile is fully
populated before any thread reads it.

After the barrier, each thread convolves from shared memory only. Its own cell
sits at shared `(threadIdx.y + r, threadIdx.x + r)`; the kernel loop reads
`tile[(threadIdx.y + a)*(B+2r) + (threadIdx.x + b)] * d_C[a*k + b]` for
`a,b = 0..k-1`. Reading only from shared memory means intra-block writes can
never corrupt an intra-block read.

### 4.3 The constant-memory kernel

`C` is copied to `__constant__ int d_C[MAX_K*MAX_K]` (`MAX_K = 11`, so `k ≤ 11`;
covers k=3 and k=5). Every thread reads the same `C[a][b]`, which constant
memory broadcasts efficiently.

### 4.4 Why two phases — the cross-block race

A block's halo reads the **original** values of cells owned by neighbouring
blocks. If phase 1 wrote a convolved value into a cell that a neighbouring block
still needs to read as an original, that neighbour could read the already
convolved value instead — a read/write race **across** blocks. CUDA gives no
global barrier inside one kernel launch, so the fix is to split the work:

- **Phase 1** computes every output but only writes cells that no other block
  reads directly into `d_F`; cells that a neighbour reads are *parked*
  elsewhere, leaving their originals in `d_F` intact.
- A **kernel-launch boundary is a grid-wide barrier**: when phase 1's kernel
  returns, every block has finished all of its original reads.
- **Phase 2** copies the parked values into `d_F`, now that overwriting is safe.

### 4.5 Seam classification

A cell is a **seam** cell (must be parked) if it is within `r` of an *internal*
block boundary — a boundary that has another populated block on the other side.
A boundary that coincides with the matrix edge has no neighbour beyond it, so
cells there are not seams for that direction.

Classification per axis (device helpers `leftBoundary` / `rightBoundary` /
`seamBoundary`), using only block geometry (`idx`, `dim`, `B`, `r`):

```
off        = idx % B           // position within the block
blockStart = idx - off         // global index of the block's first cell

leftBoundary : off < r      && blockStart > 0        → boundary c = blockStart/B
rightBoundary: off >= B - r && blockStart + B < dim  → boundary c = (blockStart+B)/B
```

- `off < r` with `blockStart > 0`: the cell is in the top/left `r` of its block,
  and a block exists before it → read by that previous block.
- `off >= B - r` with `blockStart + B < dim`: the cell is in the bottom/right
  `r`, and a populated block exists after it → read by that next block.
- Otherwise the nearby boundary is the matrix edge (`blockStart == 0` or
  `blockStart + B >= dim`) → not a seam.

`seamBoundary` returns the governing internal boundary index `c ≥ 1`, or `0` for
interior. The branches depend only on block geometry, not per-thread data, so
threads in a block take the same path (no divergence on real work). A cell is a
seam if `seamBoundary(row, n, ...) != 0` (horizontal) or
`seamBoundary(col, m, ...) != 0` (vertical).

### 4.6 Compact seam buffers (not a second N×M matrix)

Seam results are parked in two strip buffers, sized by the number of internal
grid lines — never `N×M`.

**Horizontal strips (`d_hseam`).** For each internal horizontal boundary `c`
(global row `c*B`, `c = 1 .. gridY-1`), store the `2r` rows
`[c*B - r, c*B + r - 1]` across all `M` columns. For a cell `(row, col)` near
boundary `c`:

```
stripTop = c*B - r              // first global row of this strip
localRow = row - stripTop       // 0 .. 2r-1
base     = (c-1) * (2r) * M
slot     = base + localRow * M + col
```

**Vertical strips (`d_vseam`).** For each internal vertical boundary `c` (global
col `c*B`), store the `2r` columns `[c*B - r, c*B + r - 1]` across all `N` rows:

```
stripLeft = c*B - r
localCol  = col - stripLeft      // 0 .. 2r-1
base      = (c-1) * (2r) * N
slot      = base + localCol * N + row
```

Total storage: `2r·(gridY-1)·M + 2r·(gridX-1)·N` ints = `O(k·M + k·N)`. The host
allocates at least 1 int per buffer so a single-block grid (no internal seams,
sizes 0) never calls `cudaMalloc(0)`.

**Corners.** A cell near both a horizontal and a vertical internal boundary is a
corner. Phase 1 parks it in **both** strips, and both store the *same* computed
`sum`. So nothing is dropped and no value conflicts. Phase 2 commits a corner
from the horizontal strip (the `if hBoundary … else if vBoundary` order means
horizontal wins for corners); the vertical strip holds the identical value, so
the choice is immaterial.

### 4.7 Phase 1 (kernel `convolvePhase1`)

1. Cooperative strided halo load into shared memory, clamped at edges.
2. `__syncthreads()`.
3. `if (row >= n || col >= m) return;`.
4. Convolve from shared memory → `sum`.
5. Compute `hBoundary` and `vBoundary`.
   - Both `0` → interior → `d_F[row*m + col] = sum` (safe now).
   - Else park `sum` into the horizontal strip (if `hBoundary`) and/or the
     vertical strip (if `vBoundary`). `d_F` is left untouched for that cell, so
     its original survives for neighbouring blocks.

### 4.8 Phase 2 (kernel `convolvePhase2`)

Same grid/mapping. For each in-range cell, recompute `hBoundary`/`vBoundary`:
- `hBoundary != 0` → `d_F[row*m+col] = d_hseam[...]`
- else if `vBoundary != 0` → `d_F[row*m+col] = d_vseam[...]`
- else interior → do nothing.

Because phase 1 finished (grid-wide barrier), all originals are already consumed
and overwriting seams is race-free.

### 4.9 Host orchestration (`runCudaConvolution`)

1. Validate `k ≤ MAX_K`.
2. Compute `gridDim`, strip sizes (≥ 1 int each).
3. `cudaMalloc` `d_F` (`N*M`), `d_hseam`, `d_vseam` (compact). **One** `N*M`
   plane only.
4. `cudaMemcpy` H2D for `F`; `cudaMemcpyToSymbol` for `C`.
5. Record `evStart`, launch phase 1 (with `sharedBytes = (B+2r)² * sizeof(int)`),
   launch phase 2, record `evStop`.
6. `cudaEventElapsedTime` → `kernelMs`.
7. `cudaMemcpy` D2H back into `h_F` (same host buffer = in place).
8. Stop the chrono clock → `totalMs`; destroy events, free device buffers.

Every `cuda*` call is wrapped by `checkCuda`, which throws
`std::runtime_error` with `cudaGetErrorString` on failure. Launch errors are
caught via `cudaGetLastError` after each launch.

---

## 5. Edge cases and why they hold

- **Not divisible by B** — the `row >= n || col >= m` guard drops the
  out-of-range threads in the last row/column of blocks.
- **Single block (grid 1×1)** — no internal boundaries, so `seamBoundary`
  returns 0 everywhere; every cell is interior and written in phase 1. Strip
  buffers are size 0 (allocated as 1 int, never used).
- **Tile smaller than halo / `B < 2r`** — the strided cooperative load still
  fills the whole `(B+2r)²` tile; the seam math uses `off = idx % B` and does
  not assume `B ≥ 2r`. When a cell is near two internal lines on one axis,
  `seamBoundary` deterministically picks the left one, and because strips hold
  the full `sum`, committing from that strip is correct.
- **Non-square (e.g. 10×10000, 10000×10)** — `N` and `M` are independent in both
  the grid and the strip math; nothing assumes `N == M`.
- **Replicated border** — `clampIdx` in the halo load reproduces exactly the
  clamp in `DynamicMatrix::get` and the CPU baseline.

Verified correct (CUDA output == sequential reference via `verify()`) for k=3
and k=5 across 10×10, 10×10000, 10000×10, 1024×1000 (not divisible by B), a
single-block grid, and `B < 2r` (7×7, k=5, B=4).

---

## 6. Timing

Two numbers are reported for the CUDA path, both excluding file I/O:

- `kernel_ms` — kernel-only time, measured with `cudaEvent` around the two
  launches. This is the real compute cost.
- `total_gpu_ms` — `high_resolution_clock` around H2D + both kernels + D2H
  (the whole GPU interaction). The **first** CUDA call also pays one-time
  context initialization, so `total_gpu_ms` on a single run is inflated; prefer
  `kernel_ms`, or warm up before measuring.

The sequential path reports one `high_resolution_clock` wall-time value.

---

## 7. Memory accounting (the hard constraint)

| buffer      | size (ints)                     | note                         |
|-------------|---------------------------------|------------------------------|
| `d_F`       | `N*M`                           | the one plane, in place      |
| `d_hseam`   | `2r*(gridY-1)*M`                | `2r*M` per internal h-line   |
| `d_vseam`   | `2r*(gridX-1)*N`                | `2r*N` per internal v-line   |
| `d_C`       | `k*k` (constant memory)         | `O(k²)`                      |

With `gridY = ceil(N/B)` and `gridX = ceil(M/B)`, the strips scale with the
number of block boundaries, not with `N*M`. (For a fixed `B` they are a constant
fraction of `N*M`; the point of the constraint is that no *second full plane* is
allocated — F is convolved in place and only boundary strips are buffered.)

`F` is overwritten in place (H2D into `d_F`, D2H back into the same host
buffer). No second `N×M` matrix exists on host or device.

---

## 8. Known issue (cosmetic)

In `cuda/convolution.cu`, the descriptive comment block for phase 2 is
accidentally placed **inside** the closing brace of `convolvePhase1` (right
after the last `d_vseam` store). It compiles and runs correctly — it is only a
misplaced comment — but it reads as if it documents phase 1. Moving it above the
`convolvePhase2` definition would be the clean fix. Flagged here rather than
silently edited.

---

## 9. Likely defense questions

- **Why two kernels instead of one?** CUDA has no device-wide barrier inside a
  single launch; the launch boundary is the only cheap grid-wide sync. Phase 1
  must fully finish reading originals before any seam is overwritten (§4.4).
- **Why park seams instead of double-buffering F?** Double-buffering needs a
  second `N×M` matrix — forbidden. Seam strips are `O(k·M + k·N)` (§4.6, §7).
- **How are corners handled without double-writing a wrong value?** A corner is
  parked in both strips with the *same* `sum`; phase 2 commits one. No conflict
  (§4.6).
- **Why clamp with min/max instead of if-cascades?** Branch-free clamping keeps
  a warp convergent on border handling (`clampIdx`, §4.2).
- **Why `threadIdx.x → column`?** Row-major storage: adjacent `x` threads hit
  adjacent addresses → coalesced global access (§4.1).
- **How is correctness proven?** Byte/line comparison against an independent CPU
  baseline that is itself in-place-correct via a rolling window of originals
  (§3.2), over the edge-case matrix (§5).
