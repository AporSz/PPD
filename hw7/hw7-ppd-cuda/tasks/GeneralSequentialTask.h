#ifndef HW7_PPD_CUDA_GENERALSEQUENTIALTASK_H
#define HW7_PPD_CUDA_GENERALSEQUENTIALTASK_H

#include "../model/Matrix.h"
#include <algorithm>
#include <vector>

using namespace std;

// In-place sequential convolution for any odd k. This is the correctness
// baseline the CUDA output is checked against, so it must produce exactly the
// clamped-border result of Matrix::convolveAt while writing F in place.
//
// In-place safety: convolving row i reads rows [i-r, i+r] of the ORIGINAL F,
// but we are about to overwrite row i. We keep a rolling window of the k most
// recent original rows (the rows still needed) so a write to row i never
// destroys an original a later row still has to read. Rows beyond the matrix
// edge clamp to the nearest valid row/column (replicated border).
class GeneralSequentialTask {
private:
    Matrix* F;
    Matrix* C;

public:
    GeneralSequentialTask(Matrix* F, Matrix* C) : F(F), C(C) {}

    void run() {
        int n = this->F->getN();
        int m = this->F->getM();
        int k = this->C->getN();
        int r = k / 2;

        // Window holds original rows [i-r .. i+r], clamped. Prime it for i = 0.
        vector<vector<int>> window(k);
        for (int w = 0; w < k; w++) {
            int src = clampRow(w - r, n);
            window[w] = this->F->getRow(src);
        }

        for (int i = 0; i < n; i++) {
            vector<int> computed(m);
            for (int j = 0; j < m; j++) {
                int sum = 0;
                for (int a = 0; a < k; a++) {
                    for (int b = 0; b < k; b++) {
                        int col = clampCol(j + b - r, m);
                        sum += window[a][col] * this->C->get(a, b);
                    }
                }
                computed[j] = sum;
            }
            this->F->setRow(i, computed);

            // Slide the window down one row: drop the top, append original row
            // (i + 1 + r) clamped. window[a] now corresponds to row (i+1)+a-r.
            if (i + 1 < n) {
                for (int w = 0; w < k - 1; w++) {
                    window[w] = window[w + 1];
                }
                int src = clampRow((i + 1) + r, n);
                window[k - 1] = this->F->getRow(src);
            }
        }
    }

    void operator()() {
        run();
    }

private:
    static int clampRow(int i, int n) {
        return std::max(0, std::min(i, n - 1));
    }
    static int clampCol(int j, int m) {
        return std::max(0, std::min(j, m - 1));
    }
};

#endif //HW7_PPD_CUDA_GENERALSEQUENTIALTASK_H
