#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>

#include "model/Matrix.h"
#include "model/DynamicMatrix.h"
#include "executors/ConvolutionExecutor.h"
#include "executors/GeneralSequentialExecutor.h"
#include "executors/CudaExecutor.h"

using namespace std;
using namespace std::chrono;

bool verify(const string& sequentialPath, const string& outputPath) {
    ifstream fSeq(sequentialPath);
    ifstream fOut(outputPath);
    if (!fSeq.is_open() || !fOut.is_open()) return false;

    string lineSeq, lineOut;
    while (getline(fSeq, lineSeq)) {
        if (!getline(fOut, lineOut)) return false;
        while (!lineSeq.empty() && (lineSeq.back() == '\r' || lineSeq.back() == ' ')) lineSeq.pop_back();
        while (!lineOut.empty() && (lineOut.back() == '\r' || lineOut.back() == ' ')) lineOut.pop_back();
        if (lineSeq != lineOut) return false;
    }
    return !getline(fOut, lineOut);
}

string resolvePath(const string& relPath) {
    if (filesystem::exists(relPath)) return relPath;
    if (relPath.rfind("../", 0) == 0 && filesystem::exists(relPath.substr(3))) {
        return relPath.substr(3);
    }
    return relPath;
}

void printUsage(const char* prog) {
    cerr << "Usage: " << prog << " <mode> [block]\n"
         << "  mode  s  sequential baseline (writes sequential.txt)\n"
         << "  mode  c  CUDA (verifies against sequential.txt); block = tile side B, default 16\n"
         << "Examples: " << prog << " s   |   " << prog << " c 16\n";
}

int main(int argc, char* argv[]) {
    if (argc < 2 || argc > 3) {
        printUsage(argv[0]);
        return 1;
    }

    string mode = argv[1];
    transform(mode.begin(), mode.end(), mode.begin(), [](unsigned char c) {
        return static_cast<char>(tolower(c));
    });

    int block = 16;
    try {
        if (mode != "s" && mode != "c") {
            throw invalid_argument("Mode must be 's' (sequential) or 'c' (CUDA)");
        }
        if (argc == 3) {
            block = stoi(argv[2]);
            if (block <= 0) throw invalid_argument("Block size must be positive");
        }
    } catch (const exception& e) {
        cerr << "Error: " << e.what() << "\n";
        printUsage(argv[0]);
        return 1;
    }

    const string inputPath = resolvePath("../files/date.txt");
    const string convolutionPath = resolvePath("../files/ConvolutionM.txt");
    const string sequentialPath = resolvePath("../files/sequential.txt");
    const string outputPath = resolvePath("../files/output.txt");

    try {
        unique_ptr<Matrix> F(Matrix::fromFile(inputPath));
        unique_ptr<Matrix> C(Matrix::fromFile(convolutionPath));

        int k = C->getN();
        if (C->getM() != k) {
            throw invalid_argument("Convolution matrix must be square (k x k).");
        }
        if (k % 2 == 0) {
            throw invalid_argument("Convolution size k must be odd.");
        }

        unique_ptr<ConvolutionExecutor> executor;
        CudaExecutor* cudaExec = nullptr;
        if (mode == "s") {
            executor = make_unique<GeneralSequentialExecutor>(F.get(), C.get());
        } else {
            // CUDA needs the flat buffer owned by DynamicMatrix.
            auto* dynF = dynamic_cast<DynamicMatrix*>(F.get());
            if (dynF == nullptr) {
                throw runtime_error("CUDA path requires a DynamicMatrix input.");
            }
            auto owned = make_unique<CudaExecutor>(dynF, C.get(), block);
            cudaExec = owned.get();
            executor = std::move(owned);
        }

        const auto t0 = high_resolution_clock::now();
        executor->executeTask(1);
        const auto t1 = high_resolution_clock::now();

        F->toFile(outputPath);
        if (mode == "s") {
            F->toFile(sequentialPath);
        } else if (!verify(sequentialPath, outputPath)) {
            throw runtime_error("Incorrect solution or missing sequential reference.");
        }

        // Timing: sequential reports wall ms; CUDA reports its own total GPU time
        // (H2D + kernels + D2H) measured with chrono inside the executor, plus
        // kernel-only time from cudaEvent. File I/O is outside all of these.
        if (mode == "c" && cudaExec != nullptr) {
            cout << "total_gpu_ms " << cudaExec->getTotalMs()
                 << "  kernel_ms " << cudaExec->getKernelMs() << "\n";
        } else {
            duration<double, milli> ms = t1 - t0;
            cout << ms.count() << "\n";
        }
    } catch (const exception& e) {
        cerr << "Error: " << e.what() << "\n";
        return 1;
    }

    return 0;
}
