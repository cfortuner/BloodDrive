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
    my ($rows) = @_;
    my $resume = $case =~ /-(?:typed|voice|same)$/;
    my $voice = $case eq 'session-settings-voice';
    my @expected = ($voice ? (2,2) : (1,1), 31,15,32);
    push @expected, $case eq 'session-settings-cancel' ? 39 : $case eq 'session-settings-decline' ? 34 : 33;
    push @expected, 35 if $case eq 'session-settings-drift';
    push @expected, 7,8 if $case eq 'session-settings-stop';
    push @expected, 37,1 if $case eq 'session-settings-same';
    push @expected, 38 if $case eq 'session-settings-expire';
    push @expected, 16,1; # Late callback followed by explicit typed Continue.
    push @expected, 36,21,23,24 if $resume;
    my @events;
    my %at;
    for my $r (@$rows) {
        my (undef, undef, $ms, $event, undef, undef, $target, $status) = @$r;
        next if $event == 0 || $event == 9 || $event == 20 || $event == 51;
        if ($event >= 21 && $event <= 29) {
            $resume && $at{36} && $ms > $at{36} && $target == 1
                or fail('desktop work before the new plan or after revocation');
            next if $event == 22 || ($event == 24 && $status == 1);
            $status == 2 or fail('unconfirmed launch');
        }
        push @events, $event;
        $at{$event} = $ms;
    }
    "@events" eq "@expected" or fail('wrong Settings decision or request order');
    $at{31} < $at{15} && $at{15} == $at{32} && $at{32} < $at{16} && $at{16} < $at{1} &&
        (!$resume || ($at{36} >= $at{1} && $at{21} < $at{23} && $at{23} < $at{24}))
        or fail('stale or premature planner handoff');
}

# Session markers 12..19 are observed in the microphone, intervention and
# transport fixtures. Compare their order to actual steps and target receipts.
# Neither a caption nor a positive status from the scheduler earns credit.
sub session {
    my ($rows) = @_;
    return settings($rows) if $case =~ /^session-settings-/;
    my ($partial, $gate, $takeover, $final, $resume, $click, $focus, $first_pin, $fresh_pin, $lookup, $miss);
    my ($cancel, $late, $lost, $old_field, $amend, $new_field, $submission, $clears, $stop);
    my ($address, $page, $ready, $screen);
    my @plans;
    my $inputs = '';
    for my $r (@$rows) {
        my (undef, undef, $ms, $event, $rev, undef, $target, $status) = @$r;
        $inputs .= $event if $event >= 1 && $event <= 4;
        if ($event == 12) { $partial //= $ms; undef $gate }
        if ($event == 13) { !$takeover or fail('duplicate takeover'); $takeover = $ms }
        if ($event == 14) { !$takeover && !$lost or fail('stale grant'); $gate = $ms }
        if ($event == 15) { !$cancel or fail('duplicate planner cancellation'); $cancel = $ms }
        if ($event == 16) { !$late or fail('duplicate callback'); $late = $ms }
        if ($event == 17) { $lost = $ms }
        if ($event == 18) { push @plans, $ms }
        if ($event == 19) { !$screen or fail('extra frame'); $screen = $ms }
        if ($event == 1 && $takeover) { $resume = $ms }
        if ($event == 2) { $final = $ms }
        if ($event == 3 || $event == 4) { $amend = $ms }
        if ($event == 7) { $stop = $ms }
        if ($event == 45) { ++$clears }
        if ($event == 47) { $ready = $ms }
        next unless $event >= 21 && $event <= 29;
        !$lost && (!$takeover || ($resume && $ms > $resume)) or fail('interrupted instruction ran');
        if ($partial && !$final) {
            $gate && $ms-$gate <= 250 && $ms-$partial >= 180 && $target == 1
                or fail('unauthorized partial effect');
        }
        if ($target == 1) {
            if ($event == 21) {
                $first_pin //= $rev;
                $fresh_pin = $rev if $resume;
                $lookup //= $ms;
                $miss //= $ms if $status == -1;
            }
            $click = $ms if $event == 23;
            $focus = $ms if $event == 24 && $status == 2;
        } elsif ($target == 4) {
            $click = $ms if $event == 23;
            $focus = $ms if $event == 24 && $status == 2;
        } elsif ($target == 2) {
            $address = $ms if $event == 28;
            $page = $ms if $event == 29 && $status == 2;
        } elsif ($target == 3) {
            $old_field //= $ms if $event == 27 && $status == 2;
            $new_field = $ms if $event == 27 && $status == 2;
            $submission = $ms if $event == 28;
        }
    }
    if ($case =~ /^session-(?:voice-typed|typed-voice|fast-final)$/) {
        my $voice = $case ne 'session-typed-voice';
        $inputs eq ($voice ? '23' : '14') && $click && $focus && $click < $focus &&
            $old_field && $amend && $new_field && $submission && $old_field < $amend &&
            $amend < $new_field && $new_field < $submission && ($clears // 0) == 1
            or fail('missing opposite-source correction before Return');
        !$voice || ($partial && $click < $final) or fail('missing early launch');
        $case ne 'session-fast-final' || $final < $focus or fail('final missed pending focus');
    } elsif ($case =~ /^session-continuation-(before|after)$/) {
        $inputs eq '2' && $partial && $click && $focus && $click < $final &&
            ($1 eq 'before' ? $final < $focus : $final > $focus) &&
            @plans == 2 && $plans[0] > $final && $plans[0] > $focus &&
            $address > $plans[0] && $ready && $page >= $ready && $plans[1] > $page &&
            $screen && $screen > $plans[1] && $stop && $stop > $screen && !$submission
            or fail('continuation skipped verified progress or changed scope');
    } elsif ($case =~ /^session-miss-(?:before|after)$/) {
        $inputs eq '2' && $partial && $lookup && $miss && $lookup < $final &&
            ($case eq 'session-miss-before' ? $miss < $final : $miss > $final) &&
            $click > $final && $focus > $click && $submission > $focus
            or fail('missing app bypassed final or browser verification');
    } elsif ($case eq 'session-takeover') {
        $inputs eq '21' && $partial && $takeover && $takeover < $final && $final < $resume &&
            $fresh_pin && $fresh_pin != $first_pin && $click > $resume && $focus > $click
            or fail('takeover did not require a fresh Continue');
    } elsif ($case =~ /^session-(?:stale|model-)/) {
        $cancel && $late && $late > $cancel && ($case eq 'session-stale'
            ? $inputs eq '12' && $cancel == $final && $click > $final && $focus > $click
            : $inputs eq '1' && $cancel == $stop && !$click) or fail('late planner was not fenced');
    } else {
        $partial && $gate && $first_pin && !$final && !$click && $stop &&
            ($case ne 'session-gate' || ($lost && $lost < $stop))
            or fail('interruption missed the gated launch');
    }
}

# Shop receipts are flushed at shutdown, in target order, with their original
# times. Compare each to its specific port operation, ignoring neither an
# unexpected target-side effect nor a port action with no matching receipt.
sub audit {
    my ($rows, $trace) = @_;
    my ($seq, $port_time, $shop_time, $step, $sent, $render, $claim) = (0) x 7;
    my $after = $case eq 'visible-after';
    my $uncertain = $case eq 'visible-after-unverified';
    my ($prior, $first_render);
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
                if ($target == 3 && $amend && ($after || $uncertain)) {
                    $after && $prior && $ms > $prior or fail('premature or unverified replacement');
                }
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
            if ($event == 29 && $target == 3 && $status != 1 && ($after || $uncertain) && !$prior) {
                $amend && $ms > $amend && $status == ($after ? 2 : -6)
                    or fail('wrong prior observation');
                $prior = $ms;
            } elsif ($event == 29 && $target == 3 && $status == 2) {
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
            $first_render = $ms if $ordinal == 1;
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
    session($rows) if $case =~ /^session-/;
    my $revised = $case =~ /^visible-(?:typed|voice|mixed|race|after)$/ ||
                  $case =~ /^session-(?:voice-typed|typed-voice|fast-final)$/;
    my $fallback = $case =~ /^session-miss-(?:before|after)$/;
    my $success = $revised || $fallback || $case =~ /^visible-(?:browser|challenge|idle-stop|resume)$/;
    my $session_stop = $case =~ /^session-(?:(?:model-)?(?:stop|epoch)|gate|settings-stop)$/;
    my $should_stop = $session_stop || $case =~ /^session-continuation-/ ||
                      $case =~ /^visible-(?:stop-.+|epoch|dock|idle-stop)$/;
    my $browser = $fallback || $case =~ /^visible-(?:voice|browser)$/;
    my $no_launch = $session_stop || $case =~ /^session-settings-(?:decline|drift|cancel|expire)$/ ||
                    $case =~ /^visible-(?:stop-launch|stop-pending|dock)$/;
    ($launch // 0) == ($no_launch ? 0 : 1) or fail('launch count');
    $detours == ($browser ? 1 : 0) && $browser_clicks == $detours or fail('browser detour');
    $handoffs == ($case eq 'visible-dock' ? 1 : $case eq 'visible-challenge' ? 2 : 0)
        or fail('handoff count');
    if ($case eq 'visible-epoch') { $pending_review && !$approved or fail('missing review fence') }
    if ($case eq 'visible-idle-stop') { $new_request && $claim < $stop or fail('missing idle Stop') }
    if ($after || $uncertain) {
        $prior && $first_render && $first_render <= $prior && $submit{1} && $submit{1} < $amend &&
            ($after ? $approved > $prior : $approved < $amend)
            or fail('missing observation of the original search');
    }
    my $expected_submits = $success || $uncertain || $case eq 'visible-stop-result' ? 1 : 0;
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
    next unless $case =~ /^(?:visible|session)-/;
    my $rows = delete $runs{$. - 1} or fail('missing visible trace');
    $seed = $rows->[0][9];
    my $posts = $case =~ /^session-continuation-/ ? 3 : $case =~ /^session-(?:stale|model-)/ ? 1 : 0;
    $posts = $case =~ /-(?:typed|voice|same)$/ ? 3 : 2 if $case =~ /^session-settings-/;
    $m[11] eq $posts or fail('unexpected provider');
    audit($rows, $m[13]);
    # Challenge the judge by corrupting one required record at a time,
    # leaving both the positive status and all sequence numbers intact.
    my %corrupt = (
        'visible-typed' => [[40,3,52], [41,6,3], [42,3,41], [44,3,45], [49,8,2], [50,9,0]],
        'visible-after' => [[50,9,0]],
        'session-voice-typed' => [[3,3,4]],
        'session-takeover' => [[13,3,11], [1,3,2]],
        'session-gate' => [[17,3,11]],
        'session-stale' => [[15,3,11], [16,3,11]],
        'session-continuation-before' => [[18,3,11],[19,3,11]],
        'session-settings-typed' => [[15,3,11], [33,3,34], [36,3,11]],
        'session-settings-voice' => [[1,3,11]],
        'session-settings-drift' => [[35,3,11]],
        'session-settings-same' => [[37,3,11]],
        'session-settings-expire' => [[38,3,11]],
    );
    if (exists $corrupt{$case}) {
        for my $change (@{$corrupt{$case}}) {
            my ($event, $column, $value) = @$change;
            my ($row) = grep { $_->[3] == $event } @$rows;
            $row or fail('missing mutation target');
            local $row->[$column] = $value;
            eval { audit($rows, $m[13]) };
            $@ =~ /^FAIL / or fail('corrupt trace accepted');
            ++$mutations;
        }
    }
    if ($case =~ /^session-/) { ++$sessions } else { ++$count }
}
($case, $seed) = ('matrix', '-');
!keys %runs or fail('unexpected receipts');
for (qw(live-typed typed voice voice-final mixed handoff pause lost-focus stop-web stop-square stop-voice
        stale-reply intent-typed intent-voice transfer stop-transfer other-site question-resume provider-change
        replace-search invalid-revision overlap typed-wins silence control-ready direct-notes model-act
        model-stop model-invented model-superseded takeover stale-amend interrupted-amend
        model-progress model-control model-replay model-unverified model-stop-followup
        model-takeover-first model-takeover-between model-takeover-pending model-takeover-reply
        paused-correction replace-takeover replace-wait
        bedrock-model-act bedrock-model-stop bedrock-model-invented bedrock-model-superseded
        bedrock-model-progress bedrock-model-control bedrock-model-stop-followup bedrock-intent-voice
        bedrock-stop-square bedrock-control-ready bedrock-auth bedrock-mismatch)) {
    $trials{$_} or fail("missing $_");
}
for (qw(typed voice mixed race after after-unverified partial moved resume stop-pending stop-launch stop-travel
        stop-review stop-type stop-return stop-race stop-result browser challenge dock epoch idle-stop)) {
    $trials{"visible-$_"} or fail("missing visible-$_");
}
for (qw(voice-typed typed-voice takeover stop epoch gate stale model-stop model-epoch fast-final miss-before miss-after
        continuation-before continuation-after settings-typed settings-voice settings-same settings-cancel
        settings-decline settings-stop settings-drift settings-expire)) {
    $trials{"session-$_"} or fail("missing session-$_");
}
printf "PASS  Journey=%d visible=%d session=%d other=%d unexpected=0 stale=0 corrupt-rejected=%d (synthetic)\n",
    scalar(keys %trials), $count, $sessions, scalar(keys %trials)-$count-$sessions, $mutations;
