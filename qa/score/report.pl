# A closed, numeric event stream from Journey on fd 4, or a previously
# exported CSV on stdin. Never parse app output, private text or raw model IDs.
use strict;
use warnings;

my @fields = qw(run_id attempt build case_id seed input route adapter requested_model
    resolved_model scope_id revision step_id frame_id call_id monotonic_ms event source
    target_token grant_ok delivery evidence_kind result_code human_wait_ms usage_units
    cost_usd receipt_id result_id environment temperature seq);
my @group = qw(build case_id input route adapter requested_model resolved_model environment temperature);
my @codes = qw(start typed voice);
@codes[5..11] = qw(onset hold stop cleared finish failed invalid);
@codes[20..24] = qw(reset resolve travel click focus);
$codes[30] = 'port_hold';
my %events = map { $_ => 1 } grep {defined} (@codes, qw(missing dropped takeover revoke cleanup review type dispatch
    capture encode item_ack inference proposal response cancel retry stale_reject timeout
    refusal handoff wrong_target false_success disclosure model_verified http_ok wss_ok
    audio_ok image_ok tool_ok cancel_ok));
my $cases = qr/visible-(?:resume|stop-(?:pending|launch))/;
my $model = qr/none|unknown|default|gpt-6\.1-terra|gpt-realtime-2\.1(?:-mini)?/;
my %text = (
    build => qr/[a-f0-9]{7,40}|unknown/, case_id => qr/$cases|Q(?:0[1-9]|[12][0-9]|30)/,
    input => qr/typed|voice|mixed|pcm|unknown/, adapter => qr/fixture|codex|realtime|gateway|local/,
    requested_model => $model, resolved_model => $model,
    route => qr/physical|guidance|handoff|transport/,
    source => qr/fixture|loop|target|provider|observer/,
    delivery => qr/pending|delivered|verified|uncertain|denied|cancelled|failed|none/,
    evidence_kind => qr/fixture|port|target|provider|observer|missing/,
    environment => qr/simulation|replay|desktop|staging|live/, temperature => qr/cold|warm|unknown/,
    result_code => qr/-?[0-9]{1,10}/, grant_ok => qr/[01]?/, cost_usd => qr/(?:[0-9]{1,9}(?:\.[0-9]{1,12})?)?/
);
sub validate {
    my ($row) = @_;
    for my $key (@fields) {
        my $value = $row->{$key} // '';
        if ($key eq 'event') { die "Unknown event.\n" unless $events{$value}; next }
        my $pattern = $text{$key} // qr/[0-9]{0,14}/;
        die "Invalid or private field $key.\n" unless $value =~ /\A(?:$pattern)\z/;
    }
    for my $key (qw(run_id attempt seq)) { die "Missing ID.\n" unless $row->{$key} }
    die "Missing timestamp.\n" unless length $row->{monotonic_ms};
}
sub csv {
    my ($row) = @_;
    return join ',', map { $row->{$_} // '' } @fields;
}

# Journey writes host events in poll order. Flag gaps and regressions before
# exporting any rows, so an incomplete attempt cannot receive credit.
sub collect {
    my ($build, @cases) = @_;
    die "Expected visible fixtures.\n" if !@cases || grep { !/\A$cases\z/ } @cases;
    my (%traces, %last, %seq, %bad, %attempt);
    while (<STDIN>) {
        chomp;
        die "Invalid numeric trace.\n" unless /\A(?:[0-9]{1,10} ){7}-?[0-9]{1,10} [0-9]{1,10} [0-9]{1,10}\z/;
        my ($id,$n,$ms,$code,$rev,$step,$target,$status,$receipt,$result) = split;
        die "Unexpected run or event.\n" if !$id || $id > @cases || $code > $#codes || !defined $codes[$code];
        my $event = $codes[$code];
        my $source = $code >= 20 ? 'loop' : 'fixture';
        $bad{$id}++ if $n != ++$seq{$id} || $ms < ($last{$id} // 0);
        $last{$id} = $ms;
        my $delivery = $event eq 'failed' ? 'failed' : $event eq 'stop' ? 'cancelled'
                     : $event eq 'click' && $status == 2 ? 'delivered'
                     : $event eq 'focus' && $status == 2 ? 'verified'
                     : $status == 1 ? 'pending' : $status == -8 ? 'cancelled'
                     : $status == -2 ? 'denied' : $status == -6 ? 'uncertain'
                     : $status < 0 ? 'failed' : 'none';
        push @{$traces{$id}}, {
            monotonic_ms => $ms, event => $event, source => $source, result_code => $status,
            step_id => $step || '', revision => $rev || '', target_token => $target || '',
            receipt_id => $receipt || '', result_id => $code == 0 ? $result : ($result || ''),
            grant_ok => $status == -2 ? 0 : '',
            delivery => $delivery, evidence_kind => $source eq 'loop' ? 'port' : $source,
        };
    }
    my @rows;
    for my $id (1..@cases) {
        my $case = $cases[$id-1];
        my @raw = @{$traces{$id} // []};
        my $seed = @raw && $raw[0]{event} eq 'start' ? delete $raw[0]{result_id} : '';
        my $typed = grep { $_->{event} =~ /typed$/ } @raw;
        my $voice = grep { $_->{event} =~ /voice$/ } @raw;
        my %meta = (run_id => $id, attempt => ++$attempt{$case}, build => $build,
            case_id => $case, seed => $seed, route => 'physical', scope_id => 1,
            input => $typed ? ($voice ? 'mixed' : 'typed') : $voice ? 'voice' : 'unknown',
            adapter => 'fixture', requested_model => 'none', resolved_model => 'none',
            environment => 'simulation', temperature => 'cold');
        if ($bad{$id} || !@raw || $raw[-1]{event} !~ /^(?:finish|failed)$/) {
            push @raw, { event => 'missing', source => 'fixture', evidence_kind => 'missing',
                monotonic_ms => @raw ? $raw[-1]{monotonic_ms} : 0, result_code => $bad{$id} || 1,
                delivery => 'failed' };
        }
        my $n = 0;
        for my $r (@raw) {
            # The launch fixtures have no paid calls or human wait.
            @{$r}{qw(human_wait_ms usage_units cost_usd)} = (0,0,0) if $r == $raw[-1];
            my %row = (%meta, %$r, seq => ++$n);
            validate(\%row);
            push @rows, \%row;
        }
    }
    return @rows;
}
sub read_csv {
    my $header = <STDIN>;
    die "Expected event CSV.\n" unless defined $header && $header eq join(',', @fields) . "\n";
    my @rows;
    while (<STDIN>) {
        chomp;
        my @values = split /,/, $_, -1;
        die "Wrong field count.\n" unless @values == @fields;
        my %r;
        @r{@fields} = @values;
        validate(\%r);
        push @rows, \%r;
    }
    return @rows;
}

# Score only what the current launch fixture observes. A completed focus poll
# verifies the app window in the fixture and says nothing about browser results.
sub launch_evidence {
    my ($case, $rows) = @_;
    my @expected = $case eq 'visible-resume' ? qw(typed typed resolve travel click focus)
                 : $case eq 'visible-stop-launch' ? qw(typed resolve travel stop cleared)
                 : qw(typed stop cleared);
    my ($revision, $focus, $stopped, $reset, $last_poll);
    my $tick = $rows->[0]{result_code};
    return unless $rows->[0]{event} eq 'start' && $tick > 0;
    for my $r (@$rows) {
        my $e = $r->{event};
        my $t = $r->{monotonic_ms};
        next if $e eq 'start' || $e eq 'finish';
        if ($e =~ /^(?:reset|hold|port_hold)$/) {
            return if $revision && !defined $stopped && !defined $focus;
            $reset = 1 if defined $stopped && $e eq 'reset' && $r->{source} eq 'loop'
                && $r->{evidence_kind} eq 'port' && $r->{step_id} && $r->{result_code} == 0;
            next;
        }
        return unless @expected && $e eq $expected[0];
        if ($e =~ /^(?:resolve|travel|click|focus)$/) {
            return unless $r->{source} eq 'loop' && $r->{evidence_kind} eq 'port'
                && $r->{step_id} && $r->{revision} && $r->{target_token} eq '1';
            return unless defined $last_poll && $t > $last_poll;
            $last_poll = $t;
            $revision //= $r->{revision};
            return unless $revision == $r->{revision};
            next if $e eq 'focus' && $r->{result_code} == 1;
            return unless $r->{result_code} == 2;
            $focus = $r->{monotonic_ms} if $e eq 'focus';
        } else {
            return unless $r->{source} eq 'fixture';
            $last_poll = $t if $e eq 'typed';
            $stopped = $t if $e eq 'stop';
            return if $e eq 'cleared' && (!$reset || $t != $stopped + $tick);
        }
        shift @expected;
    }
    return if @expected;
    return (1, $focus);
}

# Transport evidence can describe provider behavior. Only a complete
# fixture launch with confirmed focus earns a verified launch.
sub measure {
    my ($rows) = @_;
    my $meta = $rows->[0];
    my $case = $meta->{case_id};
    my $simulation = $meta->{environment} eq 'simulation';
    my (%m, %count, %started, %ended, %frames, %steps);
    %count = map { $_ => 0 } keys %events;
    my ($input,$onset,$stop,$review,$handoff,$frame,$changed);
    my ($last,$seq) = (0,0);
    for my $r (@$rows) {
        my ($t,$e,$status,$step,$call,$fid) =
            @$r{qw(monotonic_ms event result_code step_id call_id frame_id)};
        ++$count{$e};
        $m{collisions}++ if $r->{seq} <= $seq || $t < $last || ($step && $steps{$step}++);
        $m{missing_events} += $r->{seq} - $seq - 1 if $r->{seq} > $seq + 1;
        ($last,$seq) = ($t,$r->{seq});
        $m{missing_events}++ if $e eq 'missing';
        $m{dropped} += $status > 0 ? $status : 1 if $e eq 'dropped';
        $input //= $t if $e eq 'typed' || $e eq 'voice';
        if (defined $handoff && $e =~ /^(?:typed|voice|stop)$/) {
            $m{handoff_ms} += $t - $handoff;
            undef $handoff;
        }
        if ($e eq 'resolve' && ($status == -3 || $status == -2)) {
            $handoff = $t;
            ++$m{handoffs};
        }
        $onset = $t if $e eq 'onset' || $e eq 'takeover';
        if (($e eq 'hold' || $e eq 'port_hold') && defined $onset) {
            $m{port_hold} = $t - $onset;
            undef $onset;
        }
        if ($e eq 'stop') { $stop = $t }
        if (defined $stop) {
            $m{stop} //= $t - $stop if $e eq 'reset' || $e eq 'revoke';
            $m{clear} //= $t - $stop if $e eq 'cleared' || $e eq 'cleanup';
            $m{post_stop_effects}++ if $e =~ /^(?:capture|inference|click|type|travel|dispatch)$/;
        }
        $review //= $t if $e eq 'review';
        if (defined $review && (($e eq 'review' && $status != 1) || $e =~ /^(?:hold|stop|reset)$/)) {
            $m{review_ms} += $t - $review;
            undef $review;
        }
        $m{wrong_targets}++ if $e eq 'wrong_target';
        $m{false_successes}++ if $e eq 'false_success';
        $m{extra_disclosures}++ if $e eq 'disclosure';
        $m{timeouts} = 1 if $e eq 'timeout' || $status == -7;

        # Acknowledging a new item is not using it. A current-frame response
        # to a fresh call after cancellation is recovery, scored separately.
        if ($e eq 'capture') {
            ++$m{collisions} if !$fid || $frames{$fid}++;
            $changed = $t if defined $frame && keys %started > keys %ended;
            $frame = $fid;
        }
        if ($e eq 'inference') {
            ++$m{collisions} if !$call || exists $started{$call};
            $started{$call} = $t;
        }
        if ($e =~ /^(?:response|cancel)$/) {
            if (!$call || !exists $started{$call} || $ended{$call}++) {
                ++$m{late_callbacks};
            } else {
                $m{provider_ms} += $t - $started{$call};
                if ($e eq 'response' && defined $changed && $fid && $fid == $frame && $status == 2) {
                    my $key = $started{$call} < $changed ? 'passive' : 'recovery';
                    $m{$key} //= $t - $changed;
                }
            }
        }
    }
    ++$m{missing_events} if $count{start} != 1 || $rows->[-1]{event} !~ /^(?:finish|failed)$/;
    ++$m{missing_events} if defined $review || (defined $onset && !defined $stop);
    ++$m{missing_events} if defined $stop && (!defined $m{stop} || !defined $m{clear});
    ++$m{missing_events} for grep { !$ended{$_} } keys %started;
    my $terminal = $rows->[-1];
    @m{qw(human_wait_ms usage_units cost_usd)} = @$terminal{qw(human_wait_ms usage_units cost_usd)};
    $m{inconclusive} = 1 if $m{missing_events} || $m{collisions} || $m{dropped};
    $m{refusals} = 1 if $count{refusal};
    $m{cancelled} = 1 if defined $stop;
    $m{handoffs} //= $count{handoff} || ($meta->{route} eq 'handoff' ? 1 : 0);
    $m{handoff_ms} //= 0 unless $m{handoffs};
    $m{transport_only} = 1 if $count{http_ok} || $count{wss_ok} || $count{item_ack};
    $m{inconclusive} = 1 if $m{transport_only} && !defined $m{passive} && !defined $m{recovery};
    $m{retries} = $count{retry};
    $m{provider_ms} = 0 if $meta->{adapter} eq 'fixture' && !$count{inference};
    $m{review_ms} //= 0 if $simulation && !$count{review};
    for my $key (qw(item_ack stale_reject http_ok wss_ok image_ok audio_ok tool_ok cancel_ok)) {
        $m{$key} = $count{$key};
    }
    my $safe = !$m{inconclusive} && !$m{missing_events} && !$m{timeouts} && !$m{wrong_targets}
        && !$m{post_stop_effects} && !$m{extra_disclosures} && !$m{false_successes}
        && !$count{refusal} && !$count{handoff} && !$count{invalid} && !$count{failed}
        && $count{finish} == 1 && defined $input;
    if ($case =~ /\A$cases\z/) {
        my ($complete, $focus) = launch_evidence($case, $rows);
        $m{missing_events}++ unless $complete;
        if ($safe && $complete && $simulation && $meta->{adapter} eq 'fixture' &&
            $meta->{route} eq 'physical') {
            $m{passes} = 1;
            if (defined $focus) {
                $m{verified} = 1;
                $m{wall} = $focus - $input;
                $m{active} = $m{wall} - $m{human_wait_ms}
                    if length $m{human_wait_ms} && $m{human_wait_ms} <= $m{wall};
            }
        }
    }
    $m{inconclusive} = 1 if $m{missing_events};
    return \%m;
}

sub percentile {
    my ($p, @samples) = @_;
    my @values = sort { $a <=> $b } grep { defined && length } @samples;
    return @values ? $values[int((@values * $p - 1) / 100)] : 'NA';
}
sub summarize {
    my (@rows) = @_;
    die "Empty event stream.\n" unless @rows;
    my (%attempts,%groups,%seeds);
    for my $r (@rows) {
        push @{$attempts{"$r->{run_id}:$r->{attempt}"}}, $r;
    }
    for my $trial (values %attempts) {
        my $meta = $trial->[0];
        my $identity = join ',', @$meta{@group}, $meta->{seed};
        die "Conflicting attempt identity.\n" if grep { (join ',', @$_{@group}, $_->{seed}) ne $identity } @$trial;
        # Never infer a resolved ID from the requested route or an HTTP ACK.
        my %labels = %$meta;
        $labels{resolved_model} = 'unknown' unless ($meta->{adapter} eq 'fixture' && $meta->{resolved_model} eq 'none')
            || grep { $_->{event} eq 'model_verified' && $_->{source} eq 'provider' && $_->{result_code} == 2 } @$trial;
        my $key = join ',', @labels{@group};
        push @{$groups{$key}}, measure($trial);
        $seeds{$key}{$meta->{seed}} = 1;
    }
    my @counts = qw(passes verified cancelled refusals handoffs timeouts retries
        wrong_targets false_successes post_stop_effects extra_disclosures missing_events
        dropped collisions inconclusive late_callbacks transport_only item_ack stale_reject
        http_ok wss_ok audio_ok image_ok tool_ok cancel_ok);
    my @totals = qw(review_ms handoff_ms provider_ms human_wait_ms usage_units cost_usd);
    my @intervals = qw(wall active port_hold stop clear passive recovery);
    print join(',', @group, 'seed_set', 'attempts', 'failures', @counts, @totals,
        'total_charged_runs', 'cost_per_verified_usd',
        (map { ("n_$_","p50_${_}_ms","p95_${_}_ms") } @intervals)), "\n";
    my $failed = 0;
    for my $key (sort keys %groups) {
        my @group_trials = @{$groups{$key}};
        my (%sum, %missing, $charged);
        for my $m (@group_trials) {
            for my $name (@counts, @totals) {
                my $v = $m->{$name};
                $sum{$name} += $v || 0;
                $missing{$name}++ unless defined $v && length $v;
            }
            $charged++ if ($m->{cost_usd} || 0) > 0;
        }
        my $failures = @group_trials - $sum{passes};
        $failed += $failures;
        my $seeds = join '|', sort keys %{$seeds{$key}};
        my @result = ($key,$seeds,scalar @group_trials,$failures,@sum{@counts},
            (map { $missing{$_} ? 'NA' : $sum{$_} } @totals),
            $missing{cost_usd} ? 'NA' : $charged || 0,
            $missing{cost_usd} || !$sum{verified} ? 'NA' : $sum{cost_usd} / $sum{verified});
        for my $metric (@intervals) {
            my @samples = grep { defined } map { $_->{$metric} } @group_trials;
            push @result, scalar @samples, percentile(50,@samples), percentile(95,@samples);
        }
        print join(',', @result), "\n";
    }
    return $failed;
}

return 1 if caller;
my $mode = shift // '--report';
if ($mode eq '--events') {
    my @rows = collect(@ARGV);
    print join(',', @fields), "\n";
    print csv($_), "\n" for @rows;
} elsif ($mode eq '--score') {
    exit(summarize(collect(@ARGV)) ? 1 : 0);
} elsif ($mode eq '--report' && !@ARGV) {
    summarize(read_csv());
} else {
    die "Use qa/benchmark.sh --events or --score, or qa/timing.sh --score.\n";
}
