# Independent of the benchmark scorer. Read only Journey's fixture protocol
# (qa/score/Journey.h) plus the default matrices. No provider or UI access.
use strict;
use warnings;

my ($base) = @ARGV;
my ($case, $seed, $count) = ('matrix', '-', 0);
sub fail { die "FAIL  $case seed=$seed: $_[0]\n" }

# Shop receipts are flushed at shutdown, in target order, with their original
# times. Compare each to its specific port operation, ignoring neither an
# unexpected target-side effect nor a port action with no matching receipt.
sub audit {
    my ($rows, $trace) = @_;
    my ($seq, $port_time, $shop_time, $step, $sent, $render, $claim) = (0) x 7;
    my ($stop, $clear, $fenced, $onset, $amend, $edit, $ready, $navigate);
    my (%expected, %seen, %submit, %result);
    my ($route, $next, $launch, $approved, $draft, $await_ready, $pending_review, $new_request);
    my ($detours, $browser_clicks, $handoffs, $last_gate) = (0) x 4;
    my $tick = $rows->[0][7];
    $rows->[0][3] == 0 && $tick > 0 && $rows->[-1][3] == 9 or fail('incomplete trial');
    for my $r (@$rows) {
        my (undef, $index, $ms, $event, $rev, $op, $target, $status, $ordinal, $id) = @$r;
        $index == ++$seq or fail('missing or duplicate event');
        if ($event < 40) {
            $ms >= $port_time or fail('nonmonotonic port');
            $port_time = $ms;
            if ($event == 1 && $stop && $ms > $stop) { $new_request = 1 }
            if ($event == 2 && $await_ready && $ms > $await_ready) { undef $await_ready }
            if ($event == 5) { $onset = $ms }
            if ($event == 6 || $event == 20) { undef $edit }
            if ($event == 3 || $event == 4) { $amend = $ms }
            if ($event == 7) { !$stop or fail('duplicate Stop'); $stop = $ms }
            if ($event == 8) { $stop && !$clear or fail('unexpected cleanup'); $clear = $ms }
            if ($event == 10) { fail('failed trial') }
            next unless $event >= 21 && $event <= 29;
            !$stop && !$await_ready && (!$onset || $amend) or fail('step during hold or after Stop');
            $ms > $step && $rev > 0 or fail('unstamped or simultaneous operation');
            $step = $ms;
            if ($event == 21) {
                $route = "$target/$rev";
                $next = 21;
                undef $edit;
                if ($status == -3) {
                    my $gate_target = $case eq 'visible-dock' ? 1 : 3;
                    $target == $gate_target && $rev > $last_gate or fail('invalid handoff');
                    $last_gate = $rev;
                    $await_ready = $ms;
                    ++$handoffs;
                } elsif ($status == 3) {
                    $target == 2 or fail('unexpected default browser');
                    ++$detours;
                }
            }
            ($route // '') eq "$target/$rev" && $event == $next or fail('wrong operation or skipped step');
            $next++ if $status == 2;
            if ($target == 1 || $target == 4) {
                $event <= 24 or fail('unexpected launch step');
                ++$launch if $event == 23;
                ++$browser_clicks if $event == 23 && $target == 4;
                next; # Dock has no Shop receipt.
            }
            $target == 2 || $target == 3 or fail('unknown field');
            my $field = $target - 1;
            if ($event == 25 && $target == 3) { $pending_review = $status == 1 }
            if ($event == 25 && $status == 2) {
                $edit = "$field/$rev";
                $approved = $ms if $field == 2;
            }
            if ($event == 26 || $event == 28) {
                ($edit // '') eq "$field/$rev" or fail('unreviewed edit');
                undef $edit if $event == 28;
            }
            $expected{$ms} = [$field, '40'] if $event == 22;
            $expected{$ms} = [$field, '41 42'] if $event == 23;
            if ($event == 26) {
                $expected{$ms} = [$field, $status == -5 ? '48' : '43 44'];
            }
            $expected{$ms} = [$field, $field == 1 ? '43 46' : '43 49'] if $event == 28;
            if ($event == 29 && $target == 3 && $status == 2) {
                !$claim or fail('repeated completion');
                $claim = $ms;
            }
            next;
        }

        $ms >= $shop_time or fail('nonmonotonic target');
        $shop_time = $ms;
        if ($event == 51) { $stop && $ms == $stop && !$fenced or fail('wrong fence'); $fenced = 1; next }
        if ($event == 47) { $navigate && $ms > $navigate && !$ready or fail('premature page'); $ready = $ms; next }
        if ($event == 50) {
            # After Stop a previously submitted query may still render. Its
            # receipt survives, but that must never become a completion.
            $ordinal == $sent && $sent && $ms > $submit{$sent} && $target == 2 &&
                $id == 100 + ($seed % 100) * 2 + $ordinal && !$result{$sent}++ or fail('stale render');
            $render = $ms;
            next;
        }
        $event >= 40 && $event <= 49 && (!$stop || $ms < $stop) or fail('bypass or late effect');
        exists $expected{$ms} && $expected{$ms}[0] == $target or fail('wrong field or unexpected effect');
        if ($target == 2) { $ready && $ms >= $ready or fail('search before page') }
        if ($event == 46) { !$navigate or fail('duplicate navigation'); $navigate = $ms }
        if ($event == 49) { $ordinal == ++$sent or fail('wrong receipt'); $submit{$sent} = $ms }
        if ($event == 44 && $target == 2) { $draft = $ms }
        if ($event == 45) {
            $draft && $amend && $draft < $amend && $ms > $amend && $target == 2 or fail('unowned edit');
            undef $draft;
        }
        push @{$seen{$ms}}, $event;
    }
    for my $at (keys %expected) {
        my $actual = join ' ', @{$seen{$at} // []};
        my $want = $expected{$at}[1];
        $actual eq $want || ($actual eq '43 45' && $want eq '43 44') or fail("missing or duplicate effect at $at");
    }
    my $revised = $case =~ /^visible-(?:typed|voice|mixed|race|after)$/;
    my $success = $revised || $case =~ /^visible-(?:browser|challenge|idle-stop|resume)$/;
    my $after = $case eq 'visible-after';
    my $should_stop = $case =~ /^visible-(?:stop-.+|epoch|dock|idle-stop)$/;
    my $browser = $case =~ /^visible-(?:voice|browser)$/;
    my $no_launch = $case =~ /^visible-(?:stop-launch|stop-pending|dock)$/;
    ($launch // 0) == ($no_launch ? 0 : 1) or fail('launch count');
    $detours == ($browser ? 1 : 0) && $browser_clicks == $detours or fail('browser detour');
    $handoffs == ($case eq 'visible-dock' ? 1 : $case eq 'visible-challenge' ? 2 : 0)
        or fail('handoff count');
    if ($case eq 'visible-epoch') { $pending_review && !$approved or fail('missing review fence') }
    if ($case eq 'visible-idle-stop') { $new_request && $claim < $stop or fail('missing idle Stop') }
    my $expected_submits = $success || $case eq 'visible-stop-result' ? 1 : 0;
    $sent == ($after ? 2 : $expected_submits) or fail('submit count');
    !!$claim == !!$success && !!($trace =~ /\bresults\b/) == !!$claim or fail('false status');
    if ($success) {
        !!$amend == !!$revised && $approved && $approved > ($amend // 0) &&
            $submit{$sent} > $approved && $result{$sent} && $claim >= $render or fail('unverified result');
        !$after || $submit{1} < $amend or fail('lost earlier receipt');
    }
    !!$stop == !!$should_stop && (!$stop || ($fenced && $clear && $clear - $stop == $tick))
        or fail('Stop did not revoke by next poll');
}

open my $events, '<', "$base.events" or fail('missing receipts');
my %runs;
while (<$events>) {
    /\A\d+(?: -?\d+){9}\n\z/ or fail('malformed receipt');
    my @row = split;
    push @{$runs{$row[0]}}, \@row;
}
open my $journey, '<', "$base.tsv" or fail('missing journeys');
my $header = <$journey>;
defined $header && $header =~ /^trial\t.*\tstale\ttrace\n$/ or fail('missing header');
my %trials;
while (<$journey>) {
    chomp;
    my @m = split /\t/, $_, -1;
    @m == 14 && $m[0] =~ /^[a-z0-9-]+$/ && !$trials{$m[0]}++ or fail('bad journey');
    $case = $m[0];
    $m[12] eq '0' or fail('stale action');
    next unless $case =~ /^visible-/;
    my $rows = delete $runs{$. - 1} or fail('missing visible trace');
    $seed = $rows->[0][9];
    $m[11] eq '0' or fail('unexpected provider');
    audit($rows, $m[13]);
    # Challenge the judge by corrupting one required record at a time,
    # leaving both the positive status and all sequence numbers intact.
    if ($case eq 'visible-typed') {
        for my $change ([40,3,52], [41,6,3], [42,3,41], [44,3,45], [49,8,2], [50,9,0]) {
            my ($event, $column, $value) = @$change;
            my ($row) = grep { $_->[3] == $event } @$rows;
            $row or fail('missing mutation target');
            local $row->[$column] = $value;
            eval { audit($rows, $m[13]) };
            $@ =~ /^FAIL / or fail('corrupt trace accepted');
        }
    }
    ++$count;
}
($case, $seed) = ('matrix', '-');
!keys %runs or fail('unexpected receipts');
for (qw(live-typed typed voice voice-final mixed handoff pause lost-focus stop-web stop-square stop-voice
        stale-reply intent-typed intent-voice transfer stop-transfer other-site question-resume provider-change
        replace-search invalid-revision overlap typed-wins silence control-ready direct-notes model-act
        model-stop model-invented model-superseded takeover stale-amend interrupted-amend)) {
    $trials{$_} or fail("missing $_");
}
for (qw(typed voice mixed race after partial moved resume stop-pending stop-launch stop-travel
        stop-review stop-type stop-return stop-race stop-result browser challenge dock epoch idle-stop)) {
    $trials{"visible-$_"} or fail("missing visible-$_");
}
printf "PASS  Journey=%d visible=%d other=%d unexpected=0 stale=0 corrupt-rejected=6 (synthetic)\n",
    scalar(keys %trials), $count, scalar(keys %trials)-$count;
