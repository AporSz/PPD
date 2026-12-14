#ifndef HW7_PPD_CUDA_CUDAEXECUTOR_H
#define HW7_PPD_CUDA_CUDAEXECUTOR_H

#include "ConvolutionExecutor.h"
#include "../model/DynamicMatrix.h"
#include "../cuda/convolution.cuh"

#include <vector>

using namespace std;

// GPU executor. Host-side orchestration (flatten C, hand F's own buffer and C
// to the CUDA layer, read timings back) lives here; the alloc/copy/launch/free
// mechanics live behind runCudaConvolution in cuda/convolution.cu.
//
// F is a DynamicMatrix because we need its flat row-major buffer via data();
// the result overwrites that same buffer in place.
class CudaExecutor : public ConvolutionExecutor {
private:
    DynamicMatrix* F;
    Matrix* C;
    int block;
    float kernelMs;
    double totalMs;

public:
    CudaExecutor(DynamicMatrix* F, Matrix* C, int block)
        : F(F), C(C), block(block), kernelMs(0.0f), totalMs(0.0) {}

    void executeTask(int p) override {
        int n = this->F->getN();
        int m = this->F->getM();
        int k = this->C->getN();

        // Flatten C into a contiguous row-major buffer for constant memory.
        vector<int> c_flat(static_cast<size_t>(k) * k);
        for (int i = 0; i < k; i++) {
            for (int j = 0; j < k; j++) {
                c_flat[i * k + j] = this->C->get(i, j);
            }
        }

        runCudaConvolution(this->F->data(), n, m, c_flat.data(), k,
                           this->block, this->kernelMs, this->totalMs);
    }

    float getKernelMs() const { return this->kernelMs; }
    double getTotalMs() const { return this->totalMs; }
};

#endif //HW7_PPD_CUDA_CUDAEXECUTOR_H
