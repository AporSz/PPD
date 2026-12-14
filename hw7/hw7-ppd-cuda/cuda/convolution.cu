#include "convolution.cuh"

#include <cuda_runtime.h>

#include <chrono>
#include <stdexcept>
#include <string>

using namespace std;

// ---------------------------------------------------------------------------
// Error checking. Every cuda* call is wrapped so a failure throws immediately
// with the driver's human-readable message instead of silently corrupting a run.
// ---------------------------------------------------------------------------
static void checkCuda(cudaError_t status, const char* what) {
    if (status != cudaSuccess) {
        throw runtime_error(string("CUDA error (") + what + "): " + cudaGetErrorString(status));
    }
}

// Convolution kernel C lives in constant memory: every thread reads the same
// C[a][b], so constant memory's broadcast is ideal. Capped at 11x11 (k <= 11),
// which comfortably covers the required k=3 and k=5.
#define MAX_K 11
__constant__ int d_C[MAX_K * MAX_K];

// Branch-free clamp to [0, hi]. Used for halo indices so threads in a warp
// never diverge on edge handling (replicated/clamped border).
__device__ __forceinline__ int clampIdx(int v, int hi) {
    int lo_clamped = v < 0 ? 0 : v;
    return lo_clamped > hi ? hi : lo_clamped;
}


__device__ __forceinline__ int leftBoundary(int idx, int B, int r) {
    int off = idx % B;
    int blockStart = idx - off;
    if (off < r && blockStart > 0) return blockStart / B;   // boundary c = blockStart/B
    return 0;
}

// Within r of an internal boundary on the RIGHT side of its block?
// Returns boundary index c (>=1) or 0 if none.
__device__ __forceinline__ int rightBoundary(int idx, int dim, int B, int r) {
    int off = idx % B;
    int blockStart = idx - off;
    if (off >= B - r && blockStart + B < dim) return (blockStart + B) / B; // c = next line
    return 0;
}


__device__ __forceinline__ int seamBoundary(int idx, int dim, int B, int r) {
    int lb = leftBoundary(idx, B, r);
    if (lb) return lb;
    return rightBoundary(idx, dim, B, r);
}


__global__ void convolvePhase1(int* __restrict__ d_F,
                               int* __restrict__ d_hseam, int* __restrict__ d_vseam,
                               int n, int m, int k, int B, int gridX, int gridY) {
    extern __shared__ int tile[];
    const int r = k / 2;
    const int tileW = B + 2 * r;

    const int col = blockIdx.x * B + threadIdx.x;
    const int row = blockIdx.y * B + threadIdx.y;

    // Cooperative halo load. The tile (B+2r wide) is wider than the block (B),
    // so each thread strides over the tile filling possibly several cells; this
    // also covers the case B < 2r. Global indices clamped to the matrix edge.
    for (int ty = threadIdx.y; ty < tileW; ty += blockDim.y) {
        int gRow = clampIdx(blockIdx.y * B + ty - r, n - 1);
        for (int tx = threadIdx.x; tx < tileW; tx += blockDim.x) {
            int gCol = clampIdx(blockIdx.x * B + tx - r, m - 1);
            tile[ty * tileW + tx] = d_F[gRow * m + gCol];
        }
    }
    __syncthreads();

    // After the barrier every original this block needs is in shared memory, so
    // writing results can no longer corrupt a read within this block.
    if (row >= n || col >= m) return;

    // This thread's own cell is at shared (threadIdx.y + r, threadIdx.x + r).
    int sum = 0;
    for (int a = 0; a < k; a++) {
        for (int b = 0; b < k; b++) {
            int sRow = threadIdx.y + a;   // (threadIdx.y + r) + (a - r)
            int sCol = threadIdx.x + b;   // (threadIdx.x + r) + (b - r)
            sum += tile[sRow * tileW + sCol] * d_C[a * k + b];
        }
    }

    int hBoundary = seamBoundary(row, n, B, r);   // internal horizontal line, or 0
    int vBoundary = seamBoundary(col, m, B, r);   // internal vertical line, or 0

    if (hBoundary == 0 && vBoundary == 0) {
        d_F[row * m + col] = sum;                 // interior: safe to write now
        return;
    }

    // Park in strips. Store in every strip the cell belongs to; both hold the
    // same `sum`, so corners are consistent.
    if (hBoundary != 0) {
        int stripTop = hBoundary * B - r;         // first global row of this strip
        int localRow = row - stripTop;            // 0 .. 2r-1
        int base = (hBoundary - 1) * (2 * r) * m;
        d_hseam[base + localRow * m + col] = sum;
    }
    if (vBoundary != 0) {
        int stripLeft = vBoundary * B - r;         // first global col of this strip
        int localCol = col - stripLeft;            // 0 .. 2r-1
        int base = (vBoundary - 1) * (2 * r) * n;
        d_vseam[base + localCol * n + row] = sum;
    }// Phase 2 runs after phase 1's grid-wide completion (separate launch = implicit
// barrier). All originals have been read, so overwriting seam cells is safe.
// Each seam cell copies its parked value back; interior cells do nothing. A
// corner reads from the horizontal strip (either strip holds the same value).
}


__global__ void convolvePhase2(int* __restrict__ d_F,
                               const int* __restrict__ d_hseam, const int* __restrict__ d_vseam,
                               int n, int m, int k, int B) {
    const int r = k / 2;
    const int col = blockIdx.x * B + threadIdx.x;
    const int row = blockIdx.y * B + threadIdx.y;
    if (row >= n || col >= m) return;

    int hBoundary = seamBoundary(row, n, B, r);
    int vBoundary = seamBoundary(col, m, B, r);

    if (hBoundary != 0) {
        int stripTop = hBoundary * B - r;
        int localRow = row - stripTop;
        int base = (hBoundary - 1) * (2 * r) * m;
        d_F[row * m + col] = d_hseam[base + localRow * m + col];
    } else if (vBoundary != 0) {
        int stripLeft = vBoundary * B - r;
        int localCol = col - stripLeft;
        int base = (vBoundary - 1) * (2 * r) * n;
        d_F[row * m + col] = d_vseam[base + localCol * n + row];
    }
}

void runCudaConvolution(int* h_F, int n, int m,
                        const int* h_C, int k,
                        int block,
                        float& kernelMs, double& totalMs) {
    if (k > MAX_K) {
        throw runtime_error("CUDA path supports kernel size up to " + to_string(MAX_K));
    }
    const int r = k / 2;
    const size_t matrixBytes = static_cast<size_t>(n) * m * sizeof(int);

    dim3 blockDim(block, block);
    dim3 gridDim((m + block - 1) / block, (n + block - 1) / block);
    const int gridX = static_cast<int>(gridDim.x);
    const int gridY = static_cast<int>(gridDim.y);

    // Compact seam strips: one per internal grid line, 2r deep. Allocate at
    // least 1 int so cudaMalloc never gets size 0 when the grid is a single
    // block (no internal seams at all).
    const size_t hStripInts = static_cast<size_t>(gridY > 1 ? gridY - 1 : 0) * (2 * r) * m;
    const size_t vStripInts = static_cast<size_t>(gridX > 1 ? gridX - 1 : 0) * (2 * r) * n;
    const size_t hStripBytes = (hStripInts ? hStripInts : 1) * sizeof(int);
    const size_t vStripBytes = (vStripInts ? vStripInts : 1) * sizeof(int);

    int* d_F = nullptr;
    int* d_hseam = nullptr;
    int* d_vseam = nullptr;

    const auto tStart = chrono::high_resolution_clock::now();

    // One N*M device buffer for F (overwritten in place) plus the two strip
    // buffers above. No second N*M plane is ever allocated.
    checkCuda(cudaMalloc(&d_F, matrixBytes), "cudaMalloc d_F");
    checkCuda(cudaMalloc(&d_hseam, hStripBytes), "cudaMalloc d_hseam");
    checkCuda(cudaMalloc(&d_vseam, vStripBytes), "cudaMalloc d_vseam");

    checkCuda(cudaMemcpy(d_F, h_F, matrixBytes, cudaMemcpyHostToDevice), "H2D d_F");
    checkCuda(cudaMemcpyToSymbol(d_C, h_C, static_cast<size_t>(k) * k * sizeof(int)),
              "H2D d_C");

    const size_t tileW = static_cast<size_t>(block) + 2 * r;
    const size_t sharedBytes = tileW * tileW * sizeof(int);

    cudaEvent_t evStart, evStop;
    checkCuda(cudaEventCreate(&evStart), "event create start");
    checkCuda(cudaEventCreate(&evStop), "event create stop");

    checkCuda(cudaEventRecord(evStart), "event record start");
    convolvePhase1<<<gridDim, blockDim, sharedBytes>>>(d_F, d_hseam, d_vseam,
                                                       n, m, k, block, gridX, gridY);
    checkCuda(cudaGetLastError(), "phase1 launch");
    // Separate launch => grid-wide barrier: every phase-1 block has finished
    // (all original reads done) before phase 2's first thread runs.
    convolvePhase2<<<gridDim, blockDim>>>(d_F, d_hseam, d_vseam, n, m, k, block);
    checkCuda(cudaGetLastError(), "phase2 launch");
    checkCuda(cudaEventRecord(evStop), "event record stop");

    checkCuda(cudaEventSynchronize(evStop), "event sync");
    checkCuda(cudaEventElapsedTime(&kernelMs, evStart, evStop), "event elapsed");

    checkCuda(cudaMemcpy(h_F, d_F, matrixBytes, cudaMemcpyDeviceToHost), "D2H d_F");

    const auto tEnd = chrono::high_resolution_clock::now();
    totalMs = chrono::duration<double, milli>(tEnd - tStart).count();

    cudaEventDestroy(evStart);
    cudaEventDestroy(evStop);
    cudaFree(d_F);
    cudaFree(d_hseam);
    cudaFree(d_vseam);
}
