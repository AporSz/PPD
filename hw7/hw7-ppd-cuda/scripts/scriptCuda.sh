#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: scriptCuda.sh <s|c> <block> [csv-file]

  s        sequential CPU baseline (writes files/sequential.txt)
  c        CUDA run (verified against files/sequential.txt)
  block    tile side B for the CUDA kernel; ignored but required for 's'

Examples:
  ./scripts/scriptCuda.sh s 16
  ./scripts/scriptCuda.sh c 16 results.csv

Run generateMatrixCuda.py first to create files/date.txt and
files/ConvolutionM.txt with an odd k x k convolution matrix. The same inputs
are used for every repetition. The CUDA input uses dynamic (flat row-major)
matrix allocation.
EOF
    exit 2
}

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
FILES_DIR="$PROJECT_DIR/files"
BUILD_DIR="$PROJECT_DIR/build"

[[ $# -ge 2 && $# -le 3 ]] || usage

TYPE=${1,,}
BLOCK=$2
RUNS=10
CSV_FILE=${3:-"$SCRIPT_DIR/results.csv"}

case "$TYPE" in
    s|c) ;;
    *) echo "Error: type must be 's' (sequential) or 'c' (CUDA)." >&2; exit 2 ;;
esac

[[ "$BLOCK" =~ ^[1-9][0-9]*$ ]] || { echo "Error: block must be a positive integer." >&2; exit 2; }
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || { echo "Error: runs must be a positive integer." >&2; exit 2; }

if [[ "$TYPE" == c ]]; then
    ALLOCATION=dynamic
else
    ALLOCATION=dynamic
fi

if [[ ! -f "$FILES_DIR/date.txt" || ! -f "$FILES_DIR/ConvolutionM.txt" ]]; then
    echo "Error: input matrices are missing. Run scripts/generateMatrixCuda.py first." >&2
    exit 1
fi

read -r N < "$FILES_DIR/date.txt"
read -r M < <(sed -n '2p' "$FILES_DIR/date.txt")
read -r K_ROWS < "$FILES_DIR/ConvolutionM.txt"
read -r K_COLS < <(sed -n '2p' "$FILES_DIR/ConvolutionM.txt")
for dimension in "$N" "$M" "$K_ROWS" "$K_COLS"; do
    [[ "$dimension" =~ ^[1-9][0-9]*$ ]] || {
        echo "Error: invalid matrix dimensions in input files." >&2
        exit 1
    }
done
[[ "$K_ROWS" == "$K_COLS" ]] || {
    echo "Error: HW7 requires a square k x k convolution matrix." >&2
    exit 1
}
(( K_ROWS % 2 == 1 )) || {
    echo "Error: HW7 requires an odd convolution size k." >&2
    exit 1
}

# Put nvcc on PATH if it is not already (Arch default install location).
if ! command -v nvcc >/dev/null 2>&1 && [[ -x /opt/cuda/bin/nvcc ]]; then
    export PATH="/opt/cuda/bin:$PATH"
fi

cmake -S "$PROJECT_DIR" -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release
cmake --build "$BUILD_DIR" --parallel
PROGRAM_PATH="$BUILD_DIR/hw7_ppd_cuda"

if [[ "$CSV_FILE" != /* ]]; then
    CSV_FILE="$PWD/$CSV_FILE"
fi
mkdir -p "$(dirname -- "$CSV_FILE")"
if [[ ! -s "$CSV_FILE" ]]; then
    echo "timestamp,type,allocation,n,m,k,block,run,time_ms,kernel_ms" > "$CSV_FILE"
fi

if [[ "$TYPE" == s ]]; then
    rm -f "$FILES_DIR/sequential.txt" "$FILES_DIR/output.txt"
else
    rm -f "$FILES_DIR/output.txt"
fi

# Run from the build directory (one level under the project) so the program's
# ../files/ path resolution points at the project-level files/ directory, the
# same relative layout the hw3 runner relied on.
WORK_DIR=$BUILD_DIR

# The program prints one numeric value for sequential, and
# "total_gpu_ms <x>  kernel_ms <y>" for CUDA. Extract the headline time (total
# GPU time for CUDA, wall time for sequential) and the kernel-only time.
extract_time() {
    local line=$1
    if [[ "$line" == total_gpu_ms* ]]; then
        awk '{ print $2 }' <<< "$line"
    else
        printf '%s' "$line"
    fi
}
extract_kernel() {
    local line=$1
    if [[ "$line" == total_gpu_ms* ]]; then
        awk '{ print $4 }' <<< "$line"
    else
        printf '%s' "$line"
    fi
}

is_number() {
    [[ "$1" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$ ]]
}

PROGRAM=("$PROGRAM_PATH" "$TYPE" "$BLOCK")
BASELINE_PROGRAM=("$PROGRAM_PATH" s)

if [[ "$TYPE" != s && ! -s "$FILES_DIR/sequential.txt" ]]; then
    echo "Generating sequential reference before timing CUDA runs."
    baseline_line=$(cd "$WORK_DIR" && "${BASELINE_PROGRAM[@]}")
    baseline_result=$(extract_time "$baseline_line")
    if ! is_number "$baseline_result" ||
       [[ ! -s "$FILES_DIR/sequential.txt" || ! -s "$FILES_DIR/output.txt" ]] ||
       ! cmp -s "$FILES_DIR/sequential.txt" "$FILES_DIR/output.txt"; then
        echo "Error: could not generate a valid sequential reference." >&2
        exit 1
    fi
fi

TIMES=()
KERNEL_TIMES=()
for ((run = 1; run <= RUNS; run++)); do
    echo "Run $run/$RUNS: type=$TYPE block=$BLOCK allocation=$ALLOCATION"
    line=$(cd "$WORK_DIR" && "${PROGRAM[@]}")
    result=$(extract_time "$line")
    kernel=$(extract_kernel "$line")
    if ! is_number "$result"; then
        echo "Error: program did not return a valid execution-time value: $line" >&2
        exit 1
    fi
    if [[ "$TYPE" == s ]]; then
        if [[ ! -s "$FILES_DIR/sequential.txt" ]]; then
            echo "Error: sequential execution did not produce a reference on run $run." >&2
            exit 1
        fi
    else
        [[ -s "$FILES_DIR/sequential.txt" && -s "$FILES_DIR/output.txt" ]] || {
            echo "Error: missing output or sequential reference on run $run." >&2
            exit 1
        }
    fi
    if ! cmp -s "$FILES_DIR/sequential.txt" "$FILES_DIR/output.txt"; then
        echo "Error: output differs from the sequential reference on run $run." >&2
        exit 1
    fi

    TIMES+=("$result")
    KERNEL_TIMES+=("$kernel")
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$(date --iso-8601=seconds)" "$TYPE" "$ALLOCATION" \
        "$N" "$M" "$K_ROWS" "$BLOCK" "$run" "$result" "$kernel" >> "$CSV_FILE"
done

AVERAGE=$(printf '%s\n' "${TIMES[@]}" | awk '{ total += $1 } END { printf "%.6f", total / NR }')
KERNEL_AVERAGE=$(printf '%s\n' "${KERNEL_TIMES[@]}" | awk '{ total += $1 } END { printf "%.6f", total / NR }')
printf '%s,%s,%s,%s,%s,%s,%s,average,%s,%s\n' \
    "$(date --iso-8601=seconds)" "$TYPE" "$ALLOCATION" \
    "$N" "$M" "$K_ROWS" "$BLOCK" "$AVERAGE" "$KERNEL_AVERAGE" >> "$CSV_FILE"
echo "Average execution time: $AVERAGE ms"
echo "Results appended to $CSV_FILE"
