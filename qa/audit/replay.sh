#!/bin/bash
# Full default matrices. Compare numeric receipts and normalized summaries.
# Never print a fixture transcript, client output, field literal or raw trace.
set -euo pipefail
cd "$(dirname "$0")/../.."
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/bd-replay.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ -n "${JOURNEY_SEED:-}" && ! "$JOURNEY_SEED" =~ ^[0-9]{1,9}$ ]]; then
    echo "Expected a numeric seed" >&2
    exit 2
fi
failed=0
for run in 1 2 3; do
    echo "Offline replay $run/3, seed=${JOURNEY_SEED:-default}"
    if ! JOURNEY_SCORE=1 bash qa/journey.sh --metrics 4>"$work/$run.events" \
             >"$work/$run.tsv" 2>"$work/$run.log"; then
        failed=1
        echo "FAIL  Journey build or trial" >&2
        awk '/^journey [a-z0-9-]+, tick [0-9]+,/ { print $2, $3, $4 }' "$work/$run.log" >&2
    fi
    if ! bash qa/control-loop.sh >"$work/$run.control" 2>"$work/$run.log"; then
        failed=1
        echo "FAIL  Control build or trial" >&2
        awk '/^control \[[a-z0-9-]+, tick [0-9]+,/ { print $2, $3, $4 }' "$work/$run.log" >&2
    fi
    /usr/bin/perl qa/audit/judge.pl "$work/$run" | tee "$work/$run.judge" || failed=1
    if ! awk '
        function requireCases(names, group, n, i) {
            n=split(names, group, " ")
            for (i=1; i<=n; ++i) if (!seen[group[i]]) bad=1
        }
        /^PASS  Control / {
            if (++seen[$3] > 1 || $0 !~ / tick=[0-9]+ captures=[0-9]+ posts=[0-9]+ reviews=[0-9]+ applied=[0-9]+$/) bad=1
            if ($3 ~ /^proof-/ && $0 !~ /captures=2 posts=1 reviews=1 applied=1$/) bad=1
            if ($3 ~ /^drag-/ && $3 != "drag-success" && $0 !~ /applied=0$/) bad=1
            total++
        }
        END {
            requireCases("cross-epoch-http cross-epoch-pin fresh-thumbnail-once fresh-thumbnail-twice")
            requireCases("fresh-measuring fresh-measure-timeout fresh-measure-lost fresh-screen-guide fresh-screen-answer")
            requireCases("bedrock-success bedrock-fresh-screen-guide bedrock-fresh-screen-answer")
            requireCases("bedrock-deny-capture bedrock-stop-http bedrock-cross-epoch-http")
            requireCases("drag-success drag-stop drag-swap drag-decline drag-unsolicited drag-reversed")
            requireCases("proof-type proof-check proof-uncheck proof-unavailable proof-mismatch proof-swap")
            requireCases("return-proof-match return-proof-unavailable return-proof-mismatch")
            if (bad || total < 132) exit 1
            print "PASS  Control=" total " (synthetic)"
        }
    ' "$work/$run.control"; then
        echo "FAIL  Missing or duplicate control counts" >&2
        failed=1
    fi
    if [[ "$run" != 1 ]]; then
        for report in tsv control events judge; do
            if ! cmp -s "$work/1.$report" "$work/$run.$report"; then
                echo "FAIL  $report differs on run $run" >&2
                failed=1
            fi
        done
    fi
done
exit "$failed"
