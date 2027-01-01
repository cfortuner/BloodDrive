# Synthetic replays only, no native ports or private diagnostics.
use strict;
use warnings;
use FindBin;
require "$FindBin::Bin/report.pl";
my $checks = 0;
sub check {
    my ($pass, $message) = @_;
    ++$checks;
    die "Score QA: $message\n" unless $pass;
}
sub summary {
    my $s;
    {
        local *STDOUT;
        open STDOUT, '>', \$s or die;
        summarize(@_);
    }
    my ($header, @lines) = split /\n/, $s;
    my @fields = split /,/, $header;
    return map { my %r; @r{@fields} = split /,/, $_, -1; \%r } @lines;
}

# Numeric launch observations only. Never invoke an app or physical port.
sub observations {
    my ($case, @events) = @_;
    my ($trace, $seq, $step) = ('',0,0);
    for my $entry (@events) {
        my ($ms,$code,$status) = @$entry;
        my $launch = $code >= 21 && $code <= 24;
        $trace .= join(' ', 1, ++$seq, $ms, $code, $launch ? 1 : 0, $code >= 20 ? ++$step : 0,
                       $launch ? 1 : 0, $status || 0, 0, $code == 0 ? 17 : 0) . "\n";
    }
    local *STDIN;
    open STDIN, '<', \$trace or die;
    return collect('abcdef123456',$case);
}
my @start = ([0,0,40], [40,1]);
my @resolve = ([320,21,2], [360,22,2]);
my @stop = ([400,7], [400,20], [440,8], [480,9]);
my @good = observations('visible-resume', @start, [240,1], @resolve,
                        [400,23,2], [440,24,1], [800,24,2], [840,9]);
my $m = measure(\@good);
check($m->{verified} && $m->{passes}, 'verified foreground focus');
check($m->{wall} == 760 && $m->{human_wait_ms} == 0, 'launch interval');
check(percentile(95,reverse 1..30) == 29, 'nearest rank');
for my $case (qw(visible-stop-pending visible-stop-launch)) {
    my @work = $case eq 'visible-stop-launch' ? @resolve : ();
    my @cancelled = observations($case, @start, @work, @stop);
    my $stop = measure(\@cancelled);
    check($stop->{passes} && $stop->{cancelled} && !$stop->{verified} && $stop->{clear} == 40,
          'Stop cleanup and no launch credit');
    check(!measure([grep { $_->{event} ne 'reset' } @cancelled])->{passes}, 'missing reset');
    my @late = observations($case, @start, @work, [400,7], [400,20], [480,8], [520,9]);
    check(!measure(\@late)->{passes}, 'late cleanup');
    my @leak = observations($case, @start, @work, [400,7], [400,23,2], [400,20], [440,8], [480,9]);
    check(measure(\@leak)->{post_stop_effects} && !measure(\@leak)->{passes}, 'post-Stop launch');
}
sub changed {
    my ($event,%mods) = @_;
    return [map { $_->{event} eq $event ? { %$_,%mods } : $_ } @good];
}
my $missing = [grep { $_->{event} ne 'focus' } @good];
check(!measure($missing)->{passes} && measure($missing)->{missing_events}, 'missing focus');
check(!measure(changed('focus', result_code => 1))->{verified}, 'pending focus');
check(!measure(changed('focus', revision => 2))->{verified}, 'stale verification');
check(!measure(changed('travel', target_token => 2))->{verified}, 'wrong app target');
check(!measure(changed('resolve', source => 'fixture'))->{verified}, 'missing port evidence');
check(!measure(changed('click', monotonic_ms => 360))->{verified}, 'dispatch without a fresh poll');
check(measure(changed('focus',event => 'dropped',result_code => 3))->{dropped} == 6, 'two lost observation batches');
check(measure(changed('focus',monotonic_ms => 100))->{collisions}, 'clock regression');
check(!measure([@good,@good])->{passes}, 'reused run and attempt');
for my $field (qw(case_id requested_model resolved_model event target_token scope_id delivery)) {
    my %bad = (%{$good[0]}, $field => 'private-sentinel');
    eval { validate(\%bad) };
    check($@ && $@ !~ /private-sentinel/, "reject private $field without echo");
}
my @failed = map { { %$_,attempt => 2 } } @good;
$failed[-2]{event} = 'timeout';
$failed[-1]{event} = 'failed';
$failed[-1]{cost_usd} = '0.5';
$good[-1]{cost_usd} = '0.125';
$good[-1]{human_wait_ms} = 60;
my ($g) = summary(@good,@failed);
check($g->{attempts} == 2 && $g->{failures} == 1 && $g->{timeouts} == 1, 'all attempts counted');
check($g->{p50_active_ms} == 700 && $g->{p95_wall_ms} == 760, 'successful wall and active');
check($g->{cost_per_verified_usd} == 0.625 && $g->{total_charged_runs} == 2, 'include failed spend');
check((summary(@failed))[0]{cost_per_verified_usd} eq 'NA', 'no verified denominator');
$failed[-1]{cost_usd} = '';
check((summary(@good,@failed))[0]{cost_usd} eq 'NA', 'unknown billing never zero');
$_->{temperature} = 'warm' for @failed;
check(scalar(summary(@good,@failed)) == 2, 'separate cold/warm');

# Q21/Q22/Q29 schema probes. Acknowledgments, passive perception and
# recovery after cancellation must remain independent of verified completion.
sub provider {
    my @rows;
    for my $event ('start','typed','capture:1','inference:1:1','capture:2','item_ack:2',@_,'finish') {
        my ($kind,$frame,$call) = split /:/,$event;
        push @rows, { %{$good[0]}, environment => 'replay', adapter => 'realtime',
            requested_model => 'gpt-realtime-2.1', resolved_model => 'gpt-realtime-2.1',
            case_id => 'Q21', route => 'transport', source => 'provider', evidence_kind => 'provider',
            event => $kind, monotonic_ms => scalar(@rows)*10, seq => scalar(@rows)+1,
            frame_id => $frame || '', call_id => $call || '', result_code => 2 };
    }
    return (summary(@rows))[0];
}
my $ack = provider('http_ok','wss_ok','audio_ok','image_ok','tool_ok','cancel_ok');
check($ack->{transport_only} && !$ack->{verified} && $ack->{missing_events}, 'ACK alone inconclusive');
check($ack->{resolved_model} eq 'unknown', 'requested model not assumed');
check($ack->{wss_ok} && $ack->{http_ok} && $ack->{tool_ok} && $ack->{audio_ok}
      && $ack->{image_ok} && $ack->{cancel_ok}, 'transport capabilities separate');
my $passive = provider('response:2:1','model_verified');
check($passive->{p95_passive_ms} == 20 && !$passive->{n_recovery}, 'passive frame considered');
check($passive->{resolved_model} eq 'gpt-realtime-2.1', 'explicit model proof');
my $recovery = provider('cancel:1:1','stale_reject','response:1:1','inference:2:2','response:2:2','retry','refusal');
check($recovery->{p95_recovery_ms} == 60 && !$recovery->{n_passive}, 'fresh call recovery');
check($recovery->{late_callbacks} == 1 && $recovery->{stale_reject} == 1, 'late cancelled callback');
check($recovery->{provider_ms} == 40 && $recovery->{refusals} && $recovery->{retries}, 'wait and retries');
check(provider('response:2:2','response:1:1')->{late_callbacks}, 'out-of-order response');
check(provider('inference:1:1')->{collisions}, 'call collision');
check(provider('capture:2')->{collisions}, 'frame collision');
print "PASS  Journey scoring • $checks synthetic launch, timing, privacy and failure checks\n";
