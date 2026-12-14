#ifndef HW7_PPD_CUDA_CONVOLUTION_CUH
#define HW7_PPD_CUDA_CONVOLUTION_CUH

// Host-side entry point for the in-place 2D convolution on the GPU.
//
// Contract:
//   h_F   : row-major N*M buffer, modified in place (result overwrites input).
//   h_C   : row-major k*k convolution kernel, k odd.
//   block : block side B (blockDim = B x B).
//   kernelMs / totalMs : out-params filled with kernel-only and
//                        H2D+kernels+D2H timings in milliseconds.
//
// The implementation allocates d_F (one N*M device buffer) plus an O(k*M)
// seam buffer. It never allocates a second full N*M matrix on host or device.
void runCudaConvolution(int* h_F, int n, int m,
                        const int* h_C, int k,
                        int block,
                        float& kernelMs, double& totalMs);

#endif //HW7_PPD_CUDA_CONVOLUTION_CUH
