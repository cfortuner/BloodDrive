# Independent of the benchmark scorer. Read only Journey's fixture protocol
# (qa/score/Journey.h) plus the default matrices. No provider or UI access.
use strict;
use warnings;

my ($base) = @ARGV;
my ($case, $seed, $count, $sessions, $mutations) = ('matrix', '-', 0, 0, 0);
sub fail { die "FAIL  $case seed=$seed: $_[0]\n" }

# Settings markers 31..39 record a pending plan, a foreground provider
# switch, the user's decision, drift, alias, expiry and new planner calls.
# Exercise Continue even in the negative cases to detect leftover authority.
sub settings {
    my ($events, $at) = @_;
    my $resume = $case =~ /-(?:typed|voice|same)$/;
    my $voice = $case eq 'session-settings-voice';
    my @expected = ($voice ? (2,2) : (1,1), 31,15,32);
    push @expected, $case eq 'session-settings-cancel' ? 39 : $case eq 'session-settings-decline' ? 34 : 33;
    push @expected, 35 if $case eq 'session-settings-drift';
    push @expected, 7,8 if $case eq 'session-settings-stop';
    push @expected, 37,1 if $case eq 'session-settings-same';
    push @expected, 38 if $case eq 'session-settings-expire';
    push @expected, 16,1; # Late callback followed by explicit typed Continue.
    push @expected, 36,21,22,23,24 if $resume;
    join(' ', @$events) eq "@expected" or fail('wrong Settings decision or request order');
    $at->{31} < $at->{15} && $at->{15} == $at->{32} && $at->{32} < $at->{16} &&
        $at->{16} < $at->{1} && (!$resume || ($at->{36} >= $at->{1} && $at->{21} > $at->{36}))
        or fail('stale or premature planner handoff');
}

# Expected host events exclude resets, holds and pending focus polls.
# The launch path is resolve, travel, dispatch, verified foreground window.
sub sequence {
    my ($events, $at) = @_;
    return settings($events, $at) if $case =~ /^session-settings-/;
    my @launch = (21,22,23,24);
    my %expected = (
        'visible-stop-pending' => [1,7,8],
        'visible-stop-launch' => [1,21,22,7,8],
        'visible-resume' => [1,1,@launch],
        'session-stop' => [12,12,7,8],
        'session-gate' => [12,12,7,8],
        'session-epoch' => [12,12,7,8],
        'session-model-stop' => [1,7,15,8,16],
        'session-model-epoch' => [1,7,15,8,16],
        'session-stale' => [1,2,15,@launch,16],
        'session-takeover' => [12,12,2,21,22,13,1,@launch],
        'session-fast-final' => [12,12,12,12,12,2,@launch],
        'session-continuation-before' => [12,2,@launch,19,7,8],
        'session-continuation-after' => [12,2,@launch,19,7,8],
    );
    exists $expected{$case} && join(' ', @$events) eq join(' ', @{$expected{$case}})
        or fail('missing, extra or out-of-order event');
    if (exists $at->{15}) {
        $at->{15} == ($at->{7} // $at->{2}) && $at->{16} > $at->{15}
            or fail('late planner was not fenced');
    }
    if (exists $at->{19}) {
        $at->{19} > $at->{24} && $at->{7} > $at->{19}
            or fail('screen request outside the verified interval');
    }
    if ($case eq 'session-takeover') {
        $at->{1} > $at->{13} && $at->{21} > $at->{1} or fail('takeover bypassed Continue');
    }
}

sub audit {
    my ($rows, $metrics) = @_;
    my ($seq, $time, $step, $port_time, $reset, $sources) = (0,0,0,0,0,'');
    my ($revision, $request, $input, $action, $focus, $stop, $cleared);
    my (@events, %at);
    my $tick = $rows->[0][7];
    $rows->[0][3] == 0 && $rows->[0][2] == 0 && $tick > 0 && $tick == $metrics->[2] &&
        $rows->[-1][3] == 9 or fail('incomplete trial');
    for my $r (@$rows) {
        my (undef, $index, $ms, $event, $rev, $op, $target, $status, $receipt, $result) = @$r;
        $index == ++$seq && $ms >= $time && $ms % $tick == 0 or fail('invalid event sequence or time');
        $time = $ms;
        if ($event == 0) { $seq == 1 or fail('duplicate start'); next }
        if ($event == 9) { $seq == @$rows or fail('premature finish'); next }
        !$receipt && !$result or fail('unexpected receipt data');
        if ($event >= 20 && $event <= 30) {
            $op == ++$step or fail('missing or duplicate port operation');
            if ($event == 20 || $event == 30) {
                !$status or fail('invalid reset or hold');
                $reset = 1 if $event == 20 && defined $stop;
                undef $revision;
                next;
            }
            $event <= 24 && $target == 1 && $rev > 0 && !defined $stop && defined $input &&
                $ms > $input && $ms > $port_time or fail('unauthorized launch step');
            $port_time = $ms;
            if ($event == 21) {
                !defined $revision or fail('duplicate resolve');
                $revision = $rev;
                if (exists $at{13}) {
                    $rev != $at{interrupted} or fail('reused interrupted launch');
                }
            }
            defined $revision && $revision == $rev or fail('stale launch revision');
            if ($event == 24) {
                defined $action && !defined $focus or fail('unexpected focus check');
                next if $status == 1;
                $focus = $ms;
            }
            $status == 2 or fail('unverified launch step');
            $action = $ms if $event == 23;
        } else {
            !$op && !$rev && !$status && !$target or fail('malformed marker');
            next if $event == 6;
            $request //= $ms if $event == 1 || $event == 2 || $event == 12;
            if ($event == 1 || $event == 2) {
                $input = $ms;
                $sources .= $event == 1 ? 'T' : 'V';
            }
            if ($event == 13) {
                defined $revision or fail('no launch at intervention');
                $at{interrupted} = $revision;
            }
            if ($event == 7) { $stop = $ms }
            if ($event == 8) {
                defined $stop && $reset && $ms == $stop + $tick or fail('Stop did not revoke by next poll');
                $cleared = $ms;
            }
        }
        push @events, $event;
        $at{$event} = $ms;
    }
    sequence(\@events, \%at);
    my $launch = defined $action ? 1 : 0;
    my $verified = defined $focus ? 1 : 0;
    $sources eq $metrics->[1] && $metrics->[6] eq $launch && $metrics->[7] eq $verified &&
        $metrics->[3] eq ($launch ? $action-$request : '-') &&
        $metrics->[4] eq ($verified ? $focus-$request : '-') &&
        $metrics->[5] eq (defined $cleared ? $cleared-$stop : '-')
        or fail('metrics disagree with launch observations');
    my $trace = $case =~ /^session-settings-/ ? ($launch ? 'question question question ' : 'question question')
              : $case =~ /^session-model-/ ? 'question' : $case eq 'session-stale' ? 'question ' : '';
    $trace .= 'dock focused' if $verified;
    $trace .= ' bind allow frame plan review' if $case =~ /^session-continuation-/;
    $trace eq $metrics->[10] or fail('incorrect launch or review trace');
    # Journey reports all model calls, including the first interpretation.
    my $posts = $case =~ /^session-settings-/ ? ($launch ? 3 : 2)
              : $case =~ /^session-(?:stop|gate|epoch)$/ ? 0
              : $case =~ /^(?:visible-resume|session-stale|session-continuation-.+)$/ ? 2 : 1;
    $metrics->[8] eq $posts or fail('unexpected planner call count');
}

open my $events, '<', "$base.events" or fail('missing receipts');
my %runs;
while (<$events>) {
    /\A(?:\d+ ){7}-?\d+ \d+ \d+\n\z/ or fail('malformed receipt');
    my @row = split;
    push @{$runs{$row[0]}}, \@row;
}
open my $journey, '<', "$base.tsv" or fail('missing journeys');
my $header = <$journey>;
defined $header && $header eq join("\t", qw(trial input tick_ms action_ms verified_ms stop_check_ms
    actions checks posts stale trace)) . "\n" or fail('wrong metrics header');
my %trials;
while (<$journey>) {
    chomp;
    my @m = split /\t/, $_, -1;
    @m == 11 && $m[0] =~ /^[a-z0-9-]+$/ && !$trials{$m[0]}++ or fail('bad journey');
    $case = $m[0];
    $m[9] eq '0' or fail('stale action');
    next unless $case =~ /^(?:visible|session)-/;
    my $rows = delete $runs{$. - 1} or fail('missing visible trace');
    $seed = $rows->[0][9];
    audit($rows, \@m);
    # Change one required field while preserving sequence numbers and status text.
    my %corrupt = (
        'visible-resume' => [[21,6,2], [22,4,0], [23,3,22], [24,7,-1]],
        'visible-stop-launch' => [[7,3,11], [8,3,11]],
        'visible-stop-pending' => [[7,3,23]],
        'session-fast-final' => [[2,3,12], [21,4,0]],
        'session-takeover' => [[13,3,11], [1,3,2]],
        'session-gate' => [[12,3,2]],
        'session-stale' => [[15,3,11], [16,3,11]],
        'session-continuation-before' => [[19,3,11]],
        'session-settings-typed' => [[15,3,11], [33,3,34], [36,3,11]],
        'session-settings-voice' => [[1,3,11]],
        'session-settings-drift' => [[35,3,11]],
        'session-settings-same' => [[37,3,11]],
        'session-settings-expire' => [[38,3,11]],
    );
    for my $change (@{$corrupt{$case} // []}) {
        my ($event, $column, $value) = @$change;
        my ($row) = grep { $_->[3] == $event } @$rows;
        $row or fail('missing mutation target');
        local $row->[$column] = $value;
        eval { audit($rows, \@m) };
        $@ =~ /^FAIL / or fail('corrupt trace accepted');
        ++$mutations;
    }
    if ($case =~ /^session-/) { ++$sessions } else { ++$count }
}
($case, $seed) = ('matrix', '-');
!keys %runs or fail('unexpected receipts');
for (qw(visible-stop-launch visible-stop-pending visible-resume live-typed
        stop-square stop-voice stale-reply intent-typed intent-voice transfer stop-transfer control-ready
        no-planner direct-notes model-act model-stop model-invented model-superseded
        model-control model-unverified model-takeover-first replace-takeover replace-wait
        session-takeover session-stop session-epoch session-gate
        session-stale session-model-stop session-model-epoch session-fast-final
        session-continuation-before session-continuation-after
        session-settings-typed session-settings-voice session-settings-same session-settings-cancel
        session-settings-decline session-settings-stop session-settings-drift session-settings-expire
        bedrock-model-act bedrock-model-stop bedrock-model-invented bedrock-model-superseded
        bedrock-model-control bedrock-intent-voice bedrock-stop-square bedrock-control-ready
        bedrock-auth bedrock-mismatch)) {
    $trials{$_} or fail("missing $_");
}
printf "PASS  Journey=%d visible=%d session=%d other=%d unexpected=0 stale=0 corrupt-rejected=%d (synthetic)\n",
    scalar(keys %trials), $count, $sessions, scalar(keys %trials)-$count-$sessions, $mutations;
