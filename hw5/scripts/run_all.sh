#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: run_all.sh [--start-id ID] [--dry-run]

Runs sequential mode and all required multi-threaded configurations.
Each configuration is run 10 times by script.sh and checked against the
sequential result. Averages and sequential/parallel ratios are written to
hw5/all_results.csv.

Use --start-id to resume at a 1-based configuration ID.
EOF
    exit 2
}

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
HW5_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
RUNNER="$SCRIPT_DIR/script.sh"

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

CONFIGURATIONS=("1 1 s")
for processes in 4 8 16; do
    for readers in 2 3; do
        CONFIGURATIONS+=("$processes $readers m")
    done
done

CONFIGURATION_COUNT=${#CONFIGURATIONS[@]}
if (( START_ID > CONFIGURATION_COUNT )); then
    echo "Error: start ID must be between 1 and $CONFIGURATION_COUNT." >&2
    exit 2
fi

if [[ "$DRY_RUN" == true ]]; then
    echo "Dry run: configurations $START_ID-$CONFIGURATION_COUNT, 10 executions each."
    for ((index = START_ID - 1; index < CONFIGURATION_COUNT; index++)); do
        read -r processes readers type <<< "${CONFIGURATIONS[index]}"
        echo "[$((index + 1))/$CONFIGURATION_COUNT] p=$processes pr=$readers type=$type"
    done
    exit 0
fi

for project in {1..10}; do
    input_file="$HW5_DIR/files/project${project}.txt"
    if [[ ! -s "$input_file" ]]; then
        echo "Error: missing or empty input file: $input_file" >&2
        exit 1
    fi
done

RESULTS_FILE="$HW5_DIR/all_results.csv"
CSV_HEADER="timestamp,p,pr,type,average_time_seconds,sequential_over_parallel_ratio"
if (( START_ID == 1 )); then
    echo "$CSV_HEADER" > "$RESULTS_FILE"
elif [[ -s "$RESULTS_FILE" ]]; then
    IFS= read -r existing_header < "$RESULTS_FILE"
    if [[ "$existing_header" != "$CSV_HEADER" ]]; then
        echo "Error: cannot resume because $RESULTS_FILE has an unexpected CSV header." >&2
        exit 1
    fi
    SEQUENTIAL_TIME=$(awk -F, '$2 == 1 && $3 == 1 && $4 == "s" { print $5; count++ } END { if (count != 1) exit 1 }' "$RESULTS_FILE") || {
        echo "Error: cannot resume because the sequential baseline is missing or duplicated in $RESULTS_FILE." >&2
        exit 1
    }
else
    echo "Error: cannot resume without an existing results file. Start from configuration 1 first." >&2
    exit 1
fi
if (( START_ID == 1 )); then
    SEQUENTIAL_TIME=""
fi

TEMP_DIR=$(mktemp -d)
BACKUP_DIR="$TEMP_DIR/original"
mkdir -p "$BACKUP_DIR"
for file in Results.txt S_Results.txt; do
    if [[ -e "$HW5_DIR/$file" ]]; then
        cp -p -- "$HW5_DIR/$file" "$BACKUP_DIR/$file"
    fi
done

cleanup() {
    for file in Results.txt S_Results.txt; do
        if [[ -e "$BACKUP_DIR/$file" ]]; then
            cp -p -- "$BACKUP_DIR/$file" "$HW5_DIR/$file"
        else
            rm -f -- "$HW5_DIR/$file"
        fi
    done
    rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT

configuration=0
for entry in "${CONFIGURATIONS[@]}"; do
    ((configuration += 1))
    if (( configuration < START_ID )); then
        continue
    fi

    read -r processes readers type <<< "$entry"
    case_csv="$TEMP_DIR/result-$configuration.csv"
    log_file="$TEMP_DIR/run-$configuration.log"

    echo "[$configuration/$CONFIGURATION_COUNT] p=$processes pr=$readers type=$type"
    if ! "$RUNNER" "$processes" "$readers" "$type" "$case_csv" >"$log_file" 2>&1; then
        cat "$log_file" >&2
        echo "Error: benchmark failed for p=$processes pr=$readers type=$type." >&2
        exit 1
    fi

    average=$(awk -F, '$5 == "average" { print $6; count++ } END { if (count != 1) exit 1 }' "$case_csv") || {
        cat "$log_file" >&2
        echo "Error: expected exactly one average row in $case_csv." >&2
        exit 1
    }

    if [[ "$type" == s ]]; then
        SEQUENTIAL_TIME=$average
        ratio="1.000000000"
    else
        if [[ -z "$SEQUENTIAL_TIME" ]]; then
            echo "Error: sequential baseline must run before parallel configurations." >&2
            exit 1
        fi
        ratio=$(awk -v sequential="$SEQUENTIAL_TIME" -v parallel="$average" \
            'BEGIN { if (parallel <= 0) exit 1; printf "%.9f", sequential / parallel }') || {
            echo "Error: unable to calculate ratio for p=$processes pr=$readers." >&2
            exit 1
        }
        echo "Sequential/parallel ratio: $ratio"
    fi

    printf '%s,%s,%s,%s,%s,%s\n' \
        "$(date --iso-8601=seconds)" "$processes" "$readers" "$type" "$average" "$ratio" \
        >> "$RESULTS_FILE"
    tail -n 3 "$log_file"
done

echo "Completed configurations $START_ID-$CONFIGURATION_COUNT."
echo "Average results written to $RESULTS_FILE"
