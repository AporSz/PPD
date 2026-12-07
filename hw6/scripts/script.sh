#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: script.sh <p> <pr> <type> <max-queue-size> [csv-file]

Types: s (sequential), m (multi-threaded)
Builds in Release mode, runs the selected type 10 times, and compares each
result with the sequential output.

Example:
  ./scripts/script.sh 1 1 s 20
  ./scripts/script.sh 4 2 m 50
EOF
    exit 2
}

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
HW5_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
BUILD_DIR="$HW5_DIR/build-release-hw6"
PROGRAM="$BUILD_DIR/hw5"
RUNS=10

[[ $# -ge 4 && $# -le 5 ]] || usage

PROCESS_COUNT=$1
READER_COUNT=$2
TYPE=$3
MAX_QUEUE_SIZE=$4
CSV_FILE=${5:-"$SCRIPT_DIR/results.csv"}

[[ "$PROCESS_COUNT" =~ ^[1-9][0-9]*$ ]] || {
    echo "Error: p must be a positive integer." >&2
    exit 2
}
[[ "$READER_COUNT" =~ ^[1-9][0-9]*$ ]] || {
    echo "Error: pr must be a positive integer." >&2
    exit 2
}
[[ "$MAX_QUEUE_SIZE" =~ ^[1-9][0-9]*$ ]] || {
    echo "Error: max queue size must be a positive integer." >&2
    exit 2
}

case "$TYPE" in
    s) ;;
    m)
        if [[ ! "$PROCESS_COUNT" =~ ^(4|8|16)$ ||
              ! "$READER_COUNT" =~ ^(2|3)$ ||
              "$READER_COUNT" -ge "$PROCESS_COUNT" ]]; then
            echo "Error: m mode requires p=4, 8, or 16 and pr=2 or 3." >&2
            exit 2
        fi
        ;;
    *) echo "Error: type must be 's' or 'm'." >&2; exit 2 ;;
esac

for project in {1..10}; do
    input_file="$HW5_DIR/files/project${project}.txt"
    if [[ ! -s "$input_file" ]]; then
        echo "Error: missing or empty input file: $input_file" >&2
        exit 1
    fi
done

cmake -S "$HW5_DIR" -B "$BUILD_DIR" \
    -DCMAKE_CXX_COMPILER="${CXX:-c++}" \
    -DCMAKE_BUILD_TYPE=Release
cmake --build "$BUILD_DIR" --config Release --parallel

if [[ "$CSV_FILE" != /* ]]; then
    CSV_FILE="$PWD/$CSV_FILE"
fi
mkdir -p "$(dirname -- "$CSV_FILE")"
CSV_HEADER="timestamp,p,pr,type,max_queue_size,run,time_seconds"
if [[ ! -s "$CSV_FILE" ]]; then
    echo "$CSV_HEADER" > "$CSV_FILE"
else
    IFS= read -r existing_header < "$CSV_FILE"
    if [[ "$existing_header" != "$CSV_HEADER" ]]; then
        echo "Error: $CSV_FILE has an unexpected CSV header." >&2
        exit 1
    fi
fi

TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT
REFERENCE_FILE="$TEMP_DIR/sequential.reference"
LOG_FILE="$TEMP_DIR/run.log"
RESULT_FILE="$HW5_DIR/Results.txt"
if [[ "$TYPE" == s ]]; then
    RESULT_FILE="$HW5_DIR/S_Results.txt"
fi

run_program() {
    local type=$1
    if ! (cd "$BUILD_DIR" && "$PROGRAM" "$PROCESS_COUNT" "$READER_COUNT" "$type" "$MAX_QUEUE_SIZE") \
        >"$LOG_FILE" 2>&1; then
        cat "$LOG_FILE" >&2
        echo "Error: program failed in mode '$type'." >&2
        exit 1
    fi
}

read_time() {
    awk '
        $1 == "Execution" && $2 == "time:" && $NF == "seconds" &&
        $(NF - 1) ~ /^[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$/ {
            print $(NF - 1)
            count++
        }
        END {
            if (count != 1) {
                exit 1
            }
        }
    ' "$LOG_FILE"
}

echo "Generating sequential reference for correctness checks."
run_program s
if [[ ! -s "$HW5_DIR/S_Results.txt" ]]; then
    cat "$LOG_FILE" >&2
    echo "Error: sequential mode did not create S_Results.txt." >&2
    exit 1
fi
cp -- "$HW5_DIR/S_Results.txt" "$REFERENCE_FILE"

TIMES=()
for ((run = 1; run <= RUNS; run++)); do
    echo "Run $run/$RUNS: p=$PROCESS_COUNT pr=$READER_COUNT type=$TYPE max_queue_size=$MAX_QUEUE_SIZE"
    run_program "$TYPE"

    time_value=$(read_time) || {
        cat "$LOG_FILE" >&2
        echo "Error: unable to parse exactly one execution time." >&2
        exit 1
    }

    if [[ ! -s "$RESULT_FILE" ]] || ! cmp -s "$REFERENCE_FILE" "$RESULT_FILE"; then
        echo "Error: result differs from the sequential reference on run $run." >&2
        exit 1
    fi

    TIMES+=("$time_value")
    printf '%s,%s,%s,%s,%s,%s,%s\n' \
        "$(date --iso-8601=seconds)" "$PROCESS_COUNT" "$READER_COUNT" "$TYPE" "$MAX_QUEUE_SIZE" "$run" "$time_value" \
        >> "$CSV_FILE"
    awk -v run="$run" -v total="$RUNS" -v time="$time_value" \
        'BEGIN { printf "  execution time: %s seconds (%d/%d)\n", time, run, total }'
done

AVERAGE=$(printf '%s\n' "${TIMES[@]}" |
    awk '{ total += $1 } END { printf "%.9f", total / NR }')
printf '%s,%s,%s,%s,%s,%s,%s\n' \
    "$(date --iso-8601=seconds)" "$PROCESS_COUNT" "$READER_COUNT" "$TYPE" "$MAX_QUEUE_SIZE" "average" "$AVERAGE" \
    >> "$CSV_FILE"

echo "Average execution time: $AVERAGE seconds"
echo "All $RUNS results match the sequential reference."
echo "Results appended to $CSV_FILE"
