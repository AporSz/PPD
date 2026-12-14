#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: run_all_cuda.sh [--start-id ID] [--dry-run]

Runs the sequential baseline and the CUDA convolution for the HW7 matrix
sizes and kernel sizes. Each configuration is repeated exactly 10 times.
Results are written to hw7/hw7-ppd-cuda/all_results.csv. Use --start-id to
resume at a 1-based configuration ID.
EOF
    exit 2
}

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
GENERATOR="$SCRIPT_DIR/generateMatrixCuda.py"
RUNNER="$SCRIPT_DIR/scriptCuda.sh"

START_ID=1
DRY_RUN=false
while (($# > 0)); do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --start-id)
            (($# >= 2)) || usage
            [[ "$2" =~ ^[1-9][0-9]*$ ]] || usage
            START_ID=$2
            shift 2
            ;;
        *) usage ;;
    esac
done

# Each case: "n m k block1 block2 ...". The block list is the set of tile
# sizes B used for the CUDA runs; the sequential baseline uses block=1 (the
# value is ignored by the 's' mode but kept for a uniform CSV).
# Sizes cover: tiny (tiles smaller than halo for k=5), non-square, and
# dimensions not divisible by B.
MATRIX_CASES=(
    "10 10 3 8 16"
    "10 10 5 8 16"
    "10 10000 3 16 32"
    "10000 10 3 16 32"
    "1000 1000 3 16 32"
    "1000 1000 5 16 32"
    "1024 1000 3 16"
)
EXECUTOR_TYPES=(s c)

configuration_count=0
for matrix_case in "${MATRIX_CASES[@]}"; do
    read -r n m k block_values <<< "$matrix_case"
    read -r -a blocks <<< "$block_values"
    for type in "${EXECUTOR_TYPES[@]}"; do
        if [[ "$type" == s ]]; then
            ((configuration_count += 1))
        else
            configuration_count=$((configuration_count + ${#blocks[@]}))
        fi
    done
done

if (( START_ID > configuration_count )); then
    echo "Error: start ID must be between 1 and $configuration_count." >&2
    exit 2
fi

remaining_count=$((configuration_count - START_ID + 1))
if [[ "$DRY_RUN" == true ]]; then
    echo "Dry run: configurations $START_ID-$configuration_count ($remaining_count total), 10 executions each."
    exit 0
fi

RESULTS_FILE="$PROJECT_DIR/all_results.csv"
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT
CSV_HEADER="timestamp,type,allocation,n,m,k,block,run,time_ms,kernel_ms"
if (( START_ID == 1 )); then
    echo "$CSV_HEADER" > "$RESULTS_FILE"
elif [[ -s "$RESULTS_FILE" ]]; then
    IFS= read -r existing_header < "$RESULTS_FILE"
    if [[ "$existing_header" != "$CSV_HEADER" ]]; then
        echo "Error: cannot resume because $RESULTS_FILE has an unexpected CSV header." >&2
        exit 1
    fi
else
    echo "Error: cannot resume because $RESULTS_FILE does not exist or is empty. Run from configuration 1 first." >&2
    exit 1
fi

configuration=0
for matrix_case in "${MATRIX_CASES[@]}"; do
    read -r n m k block_values <<< "$matrix_case"
    read -r -a blocks <<< "$block_values"
    inputs_generated=false

    for type in "${EXECUTOR_TYPES[@]}"; do
        if [[ "$type" == s ]]; then
            block_list=(1)
        else
            block_list=("${blocks[@]}")
        fi

        for block in "${block_list[@]}"; do
            ((configuration += 1))
            if (( configuration < START_ID )); then
                continue
            fi

            if [[ "$inputs_generated" == false ]]; then
                reuse_inputs=false
                if (( START_ID > 1 )) &&
                   [[ -f "$PROJECT_DIR/files/date.txt" && -f "$PROJECT_DIR/files/ConvolutionM.txt" ]]; then
                    read -r input_n < "$PROJECT_DIR/files/date.txt"
                    read -r input_m < <(sed -n '2p' "$PROJECT_DIR/files/date.txt")
                    read -r input_k_rows < "$PROJECT_DIR/files/ConvolutionM.txt"
                    read -r input_k_cols < <(sed -n '2p' "$PROJECT_DIR/files/ConvolutionM.txt")
                    if [[ "$input_n" == "$n" && "$input_m" == "$m" &&
                          "$input_k_rows" == "$k" && "$input_k_cols" == "$k" ]]; then
                        reuse_inputs=true
                    fi
                fi

                if [[ "$reuse_inputs" == true ]]; then
                    echo "Reusing inputs for ${n}x${m}, kernel ${k}x${k}"
                else
                    echo "Generating inputs for ${n}x${m}, kernel ${k}x${k}"
                    "$GENERATOR" "$n" "$m" "$k"
                fi
                inputs_generated=true
            fi

            csv_file="$TEMP_DIR/result-${configuration}.csv"
            log_file="$TEMP_DIR/run.log"

            echo "[$configuration/$configuration_count] type=$type block=$block matrix=${n}x${m} k=$k"
            if ! "$RUNNER" "$type" "$block" "$csv_file" >"$log_file" 2>&1; then
                cat "$log_file" >&2
                echo "Error: benchmark failed for type=$type block=$block, matrix=${n}x${m} k=$k." >&2
                exit 1
            fi

            average_row=$(awk -F, '$8 == "average" { print; count++ } END { if (count != 1) exit 1 }' "$csv_file") || {
                cat "$log_file" >&2
                echo "Error: expected exactly one average row in $csv_file." >&2
                exit 1
            }
            echo "$average_row" >> "$RESULTS_FILE"
            tail -n 2 "$log_file"
        done
    done
done

echo "Completed configurations $START_ID-$configuration_count ($remaining_count total, 10 runs each)."
echo "Average results written to $RESULTS_FILE"
