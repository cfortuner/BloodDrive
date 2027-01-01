#!/bin/bash
# No arguments runs synthetic QA. To measure an opted-in, manually operated
# Mac session, pipe stderr directly to the report and quit to see results:
# BLOODDRIVE_TIMINGS=1 "build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive" 2>&1 >/dev/null | bash qa/timing.sh --report
set -euo pipefail
cd "$(dirname "$0")/.."

report() {
    # Ignore all other stderr, including malformed lines and unknown names.
    # Keep only numeric durations in memory. Use nearest-rank percentiles.
    LC_ALL=C /usr/bin/perl -e '
        use strict;
        use warnings;
        my %allowed = map { $_ => 1 } qw(
            submit_to_request submit_to_first_delta submit_to_response
            request_to_first_delta request_to_response submit_to_dispatch
            submit_to_verified dispatch_to_verified correction_to_dispatch
            correction_to_verified stop_to_cleared
            submit_to_partial partial_to_launch partial_to_final launch_before_final
            submit_to_launch_verified submit_to_page_verified submit_to_search_return
            submit_to_search_verified return_to_search_verified
        );
        my %samples;
        my $dropped = 0;
        while (<STDIN>) {
            if (/^bd_timing_dropped ([1-9][0-9]{0,19})$/) { $dropped += $1; next }
            next unless /^bd_timing ([a-z_]+) ([0-9]{1,14}\.[0-9]{3}) ms$/ && $allowed{$1};
            push @{$samples{$1}}, 0 + $2;
        }
        warn "Dropped timing samples: $dropped\n" if $dropped;
        die "No completed timing pairs.\n" unless %samples;
        print "pair\tn\tp50_ms\tp95_ms\tmax_ms\n";
        for my $pair (sort keys %samples) {
            my @v = sort { $a <=> $b } @{$samples{$pair}};
            my $n = @v;
            printf "%s\t%d\t%.3f\t%.3f\t%.3f\n", $pair, $n,
                $v[int(($n * 50 - 1) / 100)], $v[int(($n * 95 - 1) / 100)], $v[-1];
        }
    '
}
if [[ $# == 1 && "$1" == --report ]]; then report; exit; fi
if [[ $# == 1 && "$1" == --score ]]; then LC_ALL=C /usr/bin/perl qa/score/report.pl --report; exit; fi
if [[ $# != 0 ]]; then echo 'Usage: bash qa/timing.sh [--report|--score]' >&2; exit 2; fi

work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-timing.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Timing.m
xcrun --sdk macosx clang "${flags[@]}" qa/TimingQA.m -framework Foundation -o "$work/timing"
"$work/timing"

actual="$({
    printf '%s\n' 'ignored message' 'bd_timing unknown 9.123 ms' \
        'bd_timing submit_to_dispatch 0.001 ms extra' 'bd_timing stop_to_cleared 0.100 ms'
    for ((i=20; i>0; --i)); do printf 'bd_timing submit_to_dispatch %d.123 ms\n' "$i"; done
} | report)"
expected=$'pair\tn\tp50_ms\tp95_ms\tmax_ms\nstop_to_cleared\t1\t0.100\t0.100\t0.100\nsubmit_to_dispatch\t20\t10.123\t19.123\t20.123'
[[ "$actual" == "$expected" ]] || { echo 'Timing report mismatch.' >&2; exit 1; }
echo 'PASS  Timings • report filters unrelated stderr and computes p50, p95 and maximum'

visible=(launch_before_final partial_to_final partial_to_launch return_to_search_verified
         submit_to_launch_verified submit_to_page_verified submit_to_partial
         submit_to_search_return submit_to_search_verified)
actual="$(printf 'bd_timing %s 12.345 ms\n' "${visible[@]}" | report)"
expected="$(printf 'pair\tn\tp50_ms\tp95_ms\tmax_ms\n'
    printf '%s\t1\t12.345\t12.345\t12.345\n' "${visible[@]}")"
[[ "$actual" == "$expected" ]] || { echo 'Missing speech or verification timing.' >&2; exit 1; }
echo 'PASS  Timings • report counts early speech and verified steps'

actual="$(printf '%s\n' 'bd_timing_dropped 2' 'bd_timing_dropped 4' 'bd_timing_dropped 9 bad' \
    'bd_timing stop_to_cleared 0.010 ms' | report 2>&1 >/dev/null)"
[[ "$actual" == 'Dropped timing samples: 6' ]] || { echo 'Missing timing loss count.' >&2; exit 1; }
echo 'PASS  Timings • report counts dropped telemetry'

LC_ALL=C /usr/bin/perl qa/score/test.pl
