cmake_minimum_required(VERSION 3.20)

# Set before project(): CUDA 13 dropped sm_52, which CMake's compiler-detection
# probe defaults to. Pin to our GPUs (sm_75, sm_89) so detection and build agree.
set(CMAKE_CUDA_ARCHITECTURES 75 89)

project(hw7_ppd_cuda LANGUAGES CXX CUDA)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CUDA_STANDARD 20)

add_executable(hw7_ppd_cuda
        main.cpp
        model/Matrix.cpp
        model/Matrix.h
        model/DynamicMatrix.h
        model/DynamicMatrix.cpp
        executors/ConvolutionExecutor.h
        executors/GeneralSequentialExecutor.h
        executors/CudaExecutor.h
        tasks/GeneralSequentialTask.h
        cuda/convolution.cu
        cuda/convolution.cuh)
