# A closed, numeric event stream from Journey on fd 4, or a previously
# exported CSV on stdin. Never parse app output, private text or raw model IDs.
use strict;
use warnings;

my @fields = qw(run_id attempt build case_id seed input route adapter requested_model
    resolved_model scope_id revision step_id frame_id call_id monotonic_ms event source
    target_token grant_ok delivery evidence_kind result_code human_wait_ms usage_units
    cost_usd receipt_id result_id environment temperature seq);
my @group = qw(build case_id input route adapter requested_model resolved_model environment temperature);
my @codes = qw(start typed voice correction_typed correction_voice onset hold stop cleared finish failed invalid);
@codes[20..30] = qw(reset resolve travel click focus review type field_match dispatch verify port_hold);
@codes[40..53] = map { "target_$_" } qw(pointer click focus key input clear navigate ready
    relocate submit render stop bypass invalid);
my %events = map { $_ => 1 } grep {defined} (@codes, qw(missing dropped takeover revoke cleanup
    capture encode item_ack inference proposal response cancel retry stale_reject timeout
    refusal handoff wrong_target false_success disclosure model_verified http_ok wss_ok
    audio_ok image_ok tool_ok cancel_ok));
my $cases = qr/visible-(?:typed|voice|mixed|race|after(?:-unverified)?|partial|moved|browser|challenge|dock|epoch|idle-stop|resume|stop-(?:pending|launch|travel|review|type|return|race|result))/;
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

# Shop drains at shutdown. Check each source clock BEFORE merging, preserve
# order within a tick and expose gaps instead of interpolating observations.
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
        my $source = $code >= 40 ? 'target' : $code >= 20 ? 'loop' : 'fixture';
        my $clock = "$id:" . ($source eq 'target' ? 'shop' : 'fixture');
        $bad{$id}++ if $n != ++$seq{$id} || $ms < ($last{$clock} // 0);
        $last{$clock} = $ms;
        my $delivery = $event =~ /^target_(?:submit|navigate|input|click|clear)$/ ? 'delivered'
                     : $event eq 'failed' ? 'failed' : $event eq 'stop' ? 'cancelled'
                     : $event eq 'verify' && $status == 2 ? 'verified'
                     : $status == 1 ? 'pending' : $status == -8 ? 'cancelled'
                     : $status == -2 ? 'denied' : $status == -6 ? 'uncertain'
                     : $status < 0 ? 'failed' : 'none';
        push @{$traces{$id}}, {
            monotonic_ms => $ms, event => $event, source => $source, result_code => $status,
            step_id => $step || '', revision => $rev || '', target_token => $target || '',
            receipt_id => $receipt || '', result_id => $code == 0 ? $result : ($result || ''),
            grant_ok => $status == -2 ? 0 : ($event eq 'review' && $status == 2 ? 1 : ''),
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
        @raw = sort { $a->{monotonic_ms} <=> $b->{monotonic_ms} } @raw;
        if ($bad{$id} || !@raw || $raw[-1]{event} !~ /^(?:finish|failed)$/) {
            push @raw, { event => 'missing', source => 'fixture', evidence_kind => 'missing',
                monotonic_ms => @raw ? $raw[-1]{monotonic_ms} : 0, result_code => $bad{$id} || 1,
                delivery => 'failed' };
        }
        my $n = 0;
        for my $r (@raw) {
            # A synthetic process has no paid or human work. Review polls
            # remain an independent simulated interval.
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

# A positive host callback is insufficient. Correlate the exact search
# revision with the target's independently observed key, receipt and render.
# A result from before the last correction cannot qualify.
sub measure {
    my ($rows) = @_;
    my $meta = $rows->[0];
    my $case = $meta->{case_id};
    my $simulation = $meta->{environment} eq 'simulation';
    my (%m, %count, %started, %ended, %frames, %steps, %receipts, %matched, %returns_at);
    %count = map { $_ => 0 } keys %events;
    my ($input,$amend,$onset,$stop,$review,$handoff,$frame,$changed,$grant,$dispatch,$verify,$render);
    my ($first_revision,$first_render,$prior_check,$prior_status,$next_review);
    my ($last,$seq,$stage,$sent,$returns) = (0,0,0,0,0);
    my @chain = qw(target_pointer target_click target_focus target_key target_input
                   target_navigate target_ready target_pointer target_click target_focus
                   target_key target_input target_submit);
    for my $r (@$rows) {
        my ($t,$e,$status,$target,$revision,$step,$call,$fid,$rid) =
            @$r{qw(monotonic_ms event result_code target_token revision step_id call_id frame_id receipt_id)};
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
        if ($e =~ /^correction_/ && !defined $stop) {
            $amend = $t;
            undef $dispatch;
            undef $grant;
            undef $verify;
            %matched = ();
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
            $m{post_stop_effects}++ if $e =~ /^(?:capture|inference|click|type|travel|dispatch|target_(?:click|key|pointer|input|clear|navigate|submit))$/;
        }
        if ($e eq 'review') {
            $review //= $t;
            $grant = $revision if $status == 2 && ($target || 0) == 3 && $r->{grant_ok};
            $next_review //= $t if $returns && ($target || 0) == 3;
        }
        if (defined $review && (($e eq 'review' && $status != 1) || $e =~ /^(?:hold|stop|reset|correction_.*)$/)) {
            $m{review_ms} += $t - $review;
            undef $review;
        }
        $m{wrong_targets}++ if $e eq 'wrong_target' || $e eq 'target_invalid';
        $m{false_successes}++ if $e eq 'false_success';
        $m{extra_disclosures}++ if $e eq 'disclosure';
        $m{timeouts} = 1 if $e eq 'timeout' || $status == -7;
        if ($e =~ /^target_/ && $r->{source} eq 'target' && $r->{evidence_kind} eq 'target') {
            # Require a fresh search input for EACH submission. The first
            # receipt remains even if a correction preempts its render.
            if ($e eq $chain[$stage] && ($target || 0) == ($stage < 6 ? 1 : 2)) {
                ++$stage;
                if ($stage == @chain) { $stage = 10; ++$sent }
            }
            if ($e eq 'target_submit') {
                $m{collisions}++ if !$rid || exists $receipts{$rid};
                ++$m{missing_events} unless $rid && $rid == $sent && exists $returns_at{$rid} && $returns_at{$rid} <= $t;
                $receipts{$rid} = $t;
                undef $render;
            }
            if ($e eq 'target_render' && $rid && exists $receipts{$rid} && $r->{result_id}
                && $receipts{$rid} < $t && $rid == $sent) {
                $render = $t;
                $first_render = $t if $rid == 1;
            }
        }
        # A late correction leaves a read-only observation outstanding.
        # That observation cannot count as proof of the replacement.
        if ($e eq 'verify' && $r->{source} eq 'loop' && ($target || 0) == 3 &&
            $status != 1 && $returns == 1 && $first_revision && $revision == $first_revision) {
            $prior_check //= $t;
            $prior_status //= $status;
        }
        if (($target || 0) == 3 && $status == 2 && $revision && $r->{source} eq 'loop') {
            $matched{$revision} = $t if $e eq 'field_match' && ($grant || 0) == $revision;
            if ($e eq 'dispatch') {
                ++$returns;
                if (exists $matched{$revision} && delete($matched{$revision}) < $t) {
                    $dispatch = $revision;
                    $first_revision //= $revision;
                    $returns_at{$returns} = $t;
                    undef $grant;
                } else { ++$m{missing_events} }
            }
            if ($e eq 'verify' && ($dispatch || 0) == $revision) { $verify = $t }
        }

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
    $m{submissions} = $count{target_submit} || 0;
    $m{refusals} = 1 if $count{refusal};
    $m{cancelled} = 1 if defined $stop && !defined $verify && $case ne 'visible-dock';
    $m{handoffs} //= $count{handoff} || ($meta->{route} eq 'handoff' ? 1 : 0);
    $m{handoff_ms} //= 0 unless $m{handoffs};
    $m{transport_only} = 1 if ($count{http_ok} || $count{wss_ok} || $count{item_ack}) && !defined $verify;
    $m{inconclusive} = 1 if $m{transport_only} && !defined $m{passive} && !defined $m{recovery};
    $m{retries} = $count{retry};
    $m{provider_ms} = 0 if $meta->{adapter} eq 'fixture' && !$count{inference};
    $m{review_ms} //= 0 if $simulation && !$count{review};
    for my $key (qw(item_ack stale_reject http_ok wss_ok image_ok audio_ok tool_ok cancel_ok)) {
        $m{$key} = $count{$key};
    }
    my $normal = $case =~ /^visible-(?:typed|voice|mixed|race|after)$/;
    my $observed_prior = defined $amend && defined $first_render && defined $prior_check &&
        $prior_check >= $first_render && $prior_check > $amend;
    my $proof = $meta->{route} eq 'physical' && defined $input && defined $render && defined $verify
        && $case ne 'visible-after-unverified'
        && ($case ne 'visible-after' || ($observed_prior && $prior_status == 2 &&
            defined $next_review && $next_review > $prior_check && $dispatch != $first_revision))
        && $render <= $verify && $returns == $sent && $sent == $m{submissions}
        && $sent == ($case eq 'visible-after' || $case eq 'Q05' ? 2 : 1)
        && (!$normal || defined $amend) && (!defined $amend || $amend < $receipts{$sent})
        && ($sent != 2 || defined $amend && $receipts{1} < $amend);
    $m{false_successes}++ if defined $verify && ($count{target_bypass} || $meta->{route} ne 'physical');
    ++$m{missing_events} if $normal && $count{finish} && !$proof;
    my $safe = !$m{inconclusive} && !$m{missing_events} && !$m{timeouts} && !$m{wrong_targets}
        && !$m{post_stop_effects} && !$m{extra_disclosures} && !$m{false_successes}
        && !$count{refusal} && !$count{handoff} && !$count{invalid} && !$count{target_bypass} && !$count{failed}
        && $count{finish} == 1 && defined $input;
    my $idle = $case eq 'visible-idle-stop' && defined $verify && defined $stop && $verify < $stop;
    if ($safe && $proof && (!defined $stop || $idle)) {
        $m{verified} = $m{passes} = 1;
        $m{wall} = $verify - $input;
        $m{visible} = $render - $input;
        $m{correction} = $verify - $amend if defined $amend;
        $m{active} = $m{wall} - $m{human_wait_ms}
            if length $m{human_wait_ms} && $m{human_wait_ms} <= $m{wall};
    } elsif ($safe && $simulation && !defined $verify) {
        $m{passes} = 1 if $case eq 'visible-after-unverified' && $observed_prior && $prior_status == -6 &&
            $returns == 1 && $sent == 1 && $m{submissions} == 1 && $receipts{1} < $amend && !defined $next_review;
        $m{passes} = 1 if $case eq 'visible-dock' && $m{handoffs} && !$count{click} && !$m{submissions};
        $m{passes} = 1 if ($case =~ /^visible-stop-/ || $case eq 'visible-epoch') && defined $stop && $count{target_stop}
            && $m{submissions} == ($case eq 'visible-stop-result' ? 1 : 0);
        $m{passes} = 1 if $case =~ /^visible-(partial|moved)$/ && !$m{submissions}
            && grep { $_->{event} eq 'type' && $_->{result_code} == ($case eq 'visible-partial' ? -6 : -5) } @$rows;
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
    my @counts = qw(passes verified cancelled submissions refusals handoffs timeouts retries
        wrong_targets false_successes post_stop_effects extra_disclosures missing_events
        dropped collisions inconclusive late_callbacks transport_only item_ack stale_reject
        http_ok wss_ok audio_ok image_ok tool_ok cancel_ok);
    my @totals = qw(review_ms handoff_ms provider_ms human_wait_ms usage_units cost_usd);
    my @intervals = qw(wall visible active correction port_hold stop clear passive recovery);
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
