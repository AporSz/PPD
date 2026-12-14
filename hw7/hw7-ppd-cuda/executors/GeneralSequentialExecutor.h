#ifndef HW7_PPD_CUDA_GENERALSEQUENTIALEXECUTOR_H
#define HW7_PPD_CUDA_GENERALSEQUENTIALEXECUTOR_H

#include "ConvolutionExecutor.h"
#include "../tasks/GeneralSequentialTask.h"

// Sequential baseline for any odd k. Produces the reference output that the
// CUDA run is verified against.
class GeneralSequentialExecutor : public ConvolutionExecutor {
private:
    Matrix* F;
    Matrix* C;

public:
    GeneralSequentialExecutor(Matrix* F, Matrix* C) : F(F), C(C) {}

    void executeTask(int p) override {
        GeneralSequentialTask task(this->F, this->C);
        task.run();
    }
};

#endif //HW7_PPD_CUDA_GENERALSEQUENTIALEXECUTOR_H
