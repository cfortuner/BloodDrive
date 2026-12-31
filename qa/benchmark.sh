#!/bin/bash
# One release build. Each trial gets a fresh process and the same fake clock.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
runs=1
format=table
usage() {
    echo 'Usage: bash qa/benchmark.sh [--runs N] [--tsv] [journey ...]'
    echo 'Example: bash qa/benchmark.sh --runs 3 typed voice-final mixed stop-voice'
}
while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs)
            [[ ${2:-} =~ ^([1-9][0-9]?|100)$ ]] || { echo 'Expected 1–100 runs.' >&2; exit 2; }
            runs="$2"
            shift 2 ;;
        --tsv) format=tsv; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [[ $# == 0 ]]; then
    set -- typed voice-final mixed voice overlap replace-search \
           stop-web stop-transfer stop-square stop-voice stale-reply
fi
trials=()
for ((i=0; i<runs; ++i)); do trials+=("$@"); done

if [[ $format == table ]]; then
    cat <<'EOF'
Synthetic Blood event loop. Time advances one fixed tick per poll, ignoring requested sleep.
0 ms means same poll. A dash means no such event. No real device, provider or network time.
Compare typed, voice-final and mixed using identical requests at ticks 6, 18, 38 and 48.
The other cases test interruptions with different schedules. T = Return, V = voice final.
action_ms and verified_ms run from the first input to first native dispatch and verification.
revise_at_ms is elapsed since first input. steer_ms and results_ms start at the correction
and end at the revised search queue and verified result. Queuing does not prove submission.
stop_check_ms runs from Stop (including a partial recognition) to the next poll confirming
all work and capture cleared. This bounds cancellation to one simulated tick.
Counts cover native dispatches, successful verifications, mock model requests and stale
dispatches after correction, during a hold or after Stop. Any stale dispatch fails the run.
EOF
    echo "Runs per trial: $runs. Repeats must be identical."
fi

# Deterministic replay should be byte-identical. Percentiles would only
# describe our programmed fixture delays. Keep one row per trial instead.
bash "$root/qa/journey.sh" --metrics "${trials[@]}" |
    awk -F '\t' -v total="${#trials[@]}" '
        NR == 1 { print; next }
        NF != 14 || $13 != 0 || ($1 in prior && prior[$1] != $0) {
            print "Unexpected or inconsistent benchmark result: " $0 > "/dev/stderr"
            failed = 1
        }
        !($1 in prior) { prior[$1] = $0; print }
        END { if (failed || NR != total + 1) exit 1 }
    ' | if [[ $format == tsv ]]; then cat; else column -t -s $'\t'; fi
