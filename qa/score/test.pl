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

# Q05. The shop flushes after the host. Receipt 1 must have arrived before
# the corrected instruction. The first receipt must be observed before review
# of the replacement. Only the second render can earn completion.
my $trace = '';
my $seq = 0;
sub row {
    my ($ms,$kind,$rev,$step,$target,$status,$receipt,$result) = @_;
    $trace .= join(' ', 1, ++$seq, $ms, $kind, $rev || 0, $step || 0, $target || 0,
                   $status || 0, $receipt || 0, $result || 0) . "\n";
}
row(0,0,0,0,0,40,17);
row(40,1);
row(400,25,1,1,3,1);
row(440,25,1,2,3,2);
row(480,27,1,3,3,2);
row(520,28,1,4,3,2);
row(560,3);
row(560,6);
row(580,29,1,5,3,2);
row(600,25,2,6,3,2);
row(640,27,2,7,3,2);
row(680,28,2,8,3,2);
row(800,29,2,9,3,2);
my $t = 80;
for my $event (40,41,42,43,44,46,47,40,41,42,43,44) {
    row($t,$event,0,0,$t < 320 ? 1 : 2);
    $t += 40;
}
row(520,49,0,0,2,0,1);
row(570,50,0,0,2,0,1,18);
row(620,43,0,0,2,0,1);
row(620,44,0,0,2,0,1);
row(680,49,0,0,2,0,2);
row(760,50,0,0,2,0,2,19);
row(900,9);
my @good;
{
    local *STDIN;
    open STDIN, '<', \$trace or die;
    @good = collect('abcdef123456','visible-after');
}
my $m = measure(\@good);
check($m->{verified} && $m->{submissions} == 2, 'two distinct receipts');
check($m->{wall} == 760 && $m->{visible} == 720 && $m->{correction} == 240, 'unmixed clocks');
check($m->{review_ms} == 40 && $m->{human_wait_ms} == 0, 'simulated review separated');
check(percentile(95,reverse 1..30) == 29, 'nearest rank');
sub changed {
    my ($event,%mods) = @_;
    return [map { $_->{event} eq $event ? { %$_,%mods } : $_ } @good];
}
my $missing = [grep { $_->{event} ne 'target_render' } @good];
check(!measure($missing)->{passes} && measure($missing)->{missing_events}, 'missing render');
check(!measure(changed('target_submit',receipt_id => 1))->{verified}, 'receipt collision');
check(!measure(changed('target_render',receipt_id => 1))->{verified}, 'obsolete receipt');
check(!measure(changed('verify',revision => 1))->{verified}, 'stale verification');
for my $event ('verify','target_render') {
    my @lost = map { $_->{event} eq $event && $_->{monotonic_ms} < 600 ? { %$_,event => 'hold' } : $_ } @good;
    check(!measure(\@lost)->{verified}, "missing original $event");
}
check(!measure(changed('review',grant_ok => 0))->{verified}, 'unapproved search');
check(!measure(changed('target_input',source => 'loop'))->{verified}, 'no independent input');
check(!measure(changed('target_key',event => 'target_bypass'))->{verified}, 'hidden route');
check(measure(changed('target_click',event => 'stop'))->{post_stop_effects}, 'post-fence effect');
check(measure(changed('verify',event => 'dropped',result_code => 3))->{dropped} == 6, 'two lost observation batches');
check(measure(changed('verify',monotonic_ms => 100))->{collisions}, 'clock regression');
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
print "PASS  Journey scoring • $checks synthetic receipt, timing, privacy and failure checks\n";
