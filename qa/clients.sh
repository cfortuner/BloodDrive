#!/bin/bash
# Offline overlay integration with real child pipes, sign-in cancellation,
# provider changes and steering while the old reply is already in the pipe.
# No installation, account, desktop access, network or permission required.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.Clients QA.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/app/build"
cd "$stage/app"
cp -R "$root/src" "$root/package.blood" .

# Link just the real painter and our substitute host. Every client path given
# to Blood points at the fixture below, and API/camera/microphone methods abort.
opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/Clients.m" -o Clients.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Clients.o
"$compiler" build --release --offline -o build/Clients

cat > "$stage/mock" <<'PERL'
#!/usr/bin/perl
use strict;
use warnings;
use Cwd qw(getcwd);
use JSON::PP qw(encode_json decode_json);
use Time::HiRes qw(usleep);
$| = 1;
alarm 8;
sub mark {
    open my $h, '>', $_[0] or die;
    print $h $_[1] // '';
    close $h or die;
}
sub check { unless ($_[0]) { mark('failed', "$_[1]\n"); exit 1; } }
sub send_line { print encode_json($_[0]), "\n" or die; }
sub receive {
    my $line = <STDIN>;
    check(defined $line && $line =~ /\n$/, 'missing line delimiter');
    my $message = decode_json($line);
    check($line !~ /what season|where is export|capital of canada|click the menu|base64,/i || ($message->{method} // '') eq 'turn/start'
        || ($message->{type} // '') eq 'user', 'payload leaked to an earlier request');
    return $message;
}
my $codex = $0 =~ m{/codex$};
my $here = getcwd();
my ($mode) = $here =~ /-(\w+)$/;
check($here eq $ENV{HOME} && !exists $ENV{CASE}, 'child working directory or environment');
check(!grep(/what season|where is export|capital of canada|click the menu|base64,/i,@ARGV), 'prompt or JPEG in argv');
mark('started');
my $warm = $mode =~ /^warm/;
my $steer = $mode eq 'steer';
my $revised = $steer && -e 'queued';
my $session = $revised ? 'new' : 'first';
sub pause_auth {
    if ($mode eq 'authstop' || $mode eq 'switch' || ($mode eq 'warmswitch' && -e 'received')) {
        mark('waiting');
        sleep 5;
        check(0,'client still running after cancellation during authentication');
    }
}
sub expect_cancel {
    if ($mode eq 'partial') {
        my $n = read(STDIN,my $prefix,4096);
        check($n && $prefix !~ /\n/ && $prefix =~ /"type":"image"/, 'expected the start of an incomplete JPEG request');
        mark('prefix');
        mark('waiting');
        sleep 5;
        check(0,'Stop left a partial transfer running');
    }
    if ($mode =~ /presend|warmexpire/) {
        if (defined(<STDIN>)) { mark($warm ? 'second' : 'received'); check(0,'prompt reached client after cancellation'); }
        exit;
    }
}

sub codex_frame {
    my ($second) = @_;
    my $base = $second ? 10 : 0;
    my $name = $second ? 'fresh' : 'a';
    my $gateway = receive();
    check($gateway->{method} eq 'account/gatewayOAuth/read' && $gateway->{id} == $base+6, 'gateway check');
    send_line({id=>$base+6,result=>{providerId=>'openai',providerName=>'OpenAI',required=>JSON::PP::false}});
    my $account = receive();
    check($account->{method} eq 'account/read' && $account->{id} == $base+2, 'account check');
    mark('rechecked') if $second;
    pause_auth();
    my $type = $mode eq 'wrong' || ($second && $mode eq 'warmwrong') ? 'apiKey' : 'chatgpt';
    my $changed = $second && $mode eq 'warmswap';
    send_line({id=>$base+2, result=>{account=>{type=>$type, email=>$changed ? 'fixture-secret-2' : 'fixture-secret'}}});
    if ($type eq 'apiKey' || $changed) {
        check(!defined(<STDIN>),'sent request despite invalid account');
        exit;
    }
    my $thread = receive();
    my $p = $thread->{params};
    check($thread->{method} eq 'thread/start' && $thread->{id} == $base+3 && $p->{ephemeral} && $p->{isolatedDynamicTools}
        && $p->{approvalPolicy} eq 'never' && $p->{sandbox} eq 'read-only'
        && exists $p->{allowProviderModelFallback} && !$p->{allowProviderModelFallback}
        && ref $p->{dynamicTools} eq 'ARRAY' && !@{$p->{dynamicTools}}
        && ref $p->{environments} eq 'ARRAY' && !@{$p->{environments}}, 'thread isolation');
    my $pause = $mode eq 'presend' || ($second && $mode =~ /presend|warmexpire/);
    if ($pause) {
        mark('waiting');
        for (1..1250) { last if -e 'allow'; usleep(2000); }
        check(-e 'allow','missing permission to finish the synthetic handshake');
    }
    my $drift = $second && $mode eq 'warmdrift';
    my $thread_result = {id=>$base+3,result=>{thread=>{id=>$name,ephemeral=>JSON::PP::true},
        model=>$drift ? 'fixture-other' : 'fixture-default',
        modelProvider=>'openai',approvalPolicy=>'never',isolatedDynamicTools=>JSON::PP::true,
        sandbox=>{type=>'readOnly',networkAccess=>JSON::PP::false}}};
    if ($second && $mode eq 'warmnotice') {
        my $notice = {method=>'account/updated',params=>{authMode=>'chatgpt'}};
        print encode_json($thread_result)."\n".encode_json($notice)."\n" or die;
        if (defined(<STDIN>)) { mark('second'); check(0,'turn released despite a buffered revocation'); }
        exit;
    }
    send_line($thread_result);
    if ($drift) {
        if (defined(<STDIN>)) { mark('second'); check(0,'model drift leaked a frame'); }
        exit;
    }
    expect_cancel() if $mode eq 'partial';
    if ($pause) { mark('ready'); expect_cancel(); }
    my $turn = receive();
    check($turn->{method} eq 'turn/start' && $turn->{id} == $base+4 && $turn->{params}{threadId} eq $name, 'turn identity');
    send_line({id=>$base+4,result=>{turn=>{id=>'b'}}});
    return @{$turn->{params}{input}};
}

my ($text,$attachment);
if ($codex) {
    check("@ARGV" eq 'app-server --stdio --forced-login-method chatgpt','sign-in policy');
    check(receive()->{method} eq 'initialize','initialize');
    send_line({id=>1, result=>{}});
    check(receive()->{method} eq 'initialized','initialized');
    ($text,$attachment) = codex_frame(0);
} else {
    my %args;
    for my $i (0..$#ARGV) { $args{$ARGV[$i]} = $ARGV[$i+1]; }
    check(exists $args{'--strict-mcp-config'} && $args{'--setting-sources'} eq ''
        && exists $args{'--disable-slash-commands'} && decode_json($args{'--settings'})->{disableAllHooks},
        'client isolation');
    if ($ARGV[-1] eq '--json') {
        check(!defined(<STDIN>), 'prompt reached auth process');
        pause_auth();
        my $auth = {loggedIn=>JSON::PP::true, authMethod=>'claude.ai', subscriptionType=>'pro',
            apiProvider=>$mode eq 'wrong' ? 'other' : 'firstParty', email=>'fixture-secret'};
        print JSON::PP->new->pretty->encode($auth);
        exit;
    }
    check($mode ne 'wrong' && exists $args{'--no-session-persistence'} && exists $args{'--tools'} && $args{'--tools'} eq ''
        && $args{'--permission-mode'} eq 'dontAsk', 'turn permissions');
    expect_cancel();
    ($text,$attachment) = @{receive()->{message}{content}};
    check(!defined(<STDIN>),'expected EOF after one message');
    send_line({type=>'system',subtype=>'init',session_id=>$session,tools=>[],mcp_servers=>[],model=>'claude-fixture'});
}
my $image = $mode eq 'image' || $warm;
my $question = $revised ? 'What is the capital of Canada?' : $warm ? 'Click the menu.' : $image ? 'Where is Export?' : 'What season is it?';
check($text->{type} eq 'text' && index($text->{text},$question) >= 0, 'wrong question');
check($mode ne 'retry' || $text->{text} !~ /where is export/i, 'declined question leaked to text retry');
if ($revised) {
    check($text->{text} !~ /winter|obsolete/i, 'cancelled reply leaked into the new turn');
    mark('updated');
}
if ($image) {
    open my $f, '<', 'expected' or die;
    my $expected = <$f>;
    check($attachment->{type} eq 'image' && ($codex
        ? $attachment->{url} eq "data:image/jpeg;base64,$expected"
        : $attachment->{source}{data} eq $expected && $attachment->{source}{media_type} eq 'image/jpeg'),
        'JPEG bytes differ');
} else { check(!$attachment, 'image on text-only turn'); }
mark('received');
if ($mode eq 'stop') { mark('waiting'); sleep 5; check(0,'Stop left client running'); }
my $reply = $image ? encode_json({name=>'draw_label',arguments=>{text=>'Select Export',x=>0.75,y=>0.375}})
                   : 'Winter is here.';
if (!$image && !$revised) {
    # A completed answer alone cannot satisfy the streaming assertion.
    mark('stream');
    send_line($codex
        ? {method=>'item/agentMessage/delta',params=>{threadId=>'a',turnId=>'b',itemId=>'c',delta=>'Winter'}}
        : {type=>'stream_event',session_id=>$session,event=>{type=>'content_block_delta',delta=>{type=>'text_delta',text=>'Winter'}}});
    for (1..1250) { last if -e 'painted'; usleep(2000); }
    check(-e 'painted','no partial answer drawn before final response');
}
if ($steer && !$revised) {
    mark('waiting');
    for (1..1250) { last if -e 'finish-old'; usleep(2000); }
    check(-e 'finish-old','no steering input');
}
if ($steer) { $reply = $revised ? 'Ottawa.' : 'Obsolete answer.'; }
sub codex_reply {
    my ($name,$answer) = @_;
    send_line({method=>'item/completed',params=>{threadId=>$name,turnId=>'b',
        item=>{type=>'agentMessage',id=>'c',text=>$answer}}});
    if ($mode eq 'duplicate') {
        send_line({method=>'item/completed',params=>{threadId=>$name,turnId=>'b',
            item=>{type=>'agentMessage',id=>'d',text=>'Obsolete answer.'}}});
    }
    send_line({method=>'turn/completed',params=>{threadId=>$name,turn=>{id=>'b',status=>'completed'}}});
}
if ($warm) {
    codex_reply('a',encode_json({action=>'click',x=>0.5,y=>0.5,reason=>'Open menu'}));
    my ($next,$frame) = codex_frame(1);
    mark('second');
    open my $f, '<', 'expected' or die;
    my $expected = <$f>;
    check(index($next->{text},$question) >= 0 && $frame->{url} eq "data:image/jpeg;base64,$expected"
        && $attachment->{url} ne $frame->{url}, 'missing fresh control image');
    # Late events with matching turn and item IDs from the retired thread.
    codex_reply('a',encode_json({action=>'done',text=>'Obsolete answer.'}));
    codex_reply('fresh',encode_json({action=>'done',text=>'Menu is open.'}));
} elsif ($codex) {
    codex_reply('a',$reply);
} else {
    send_line({type=>'result',session_id=>$session,subtype=>'success',is_error=>JSON::PP::false,result=>$reply});
}
if ($steer && !$revised) { mark('queued'); sleep 5; check(0,'obsolete process left running'); }
PERL
/usr/bin/perl -c "$stage/mock"
for name in codex claude; do
    modes=(deny retry wrong default image stop authstop presend partial switch steer)
    if [[ $name == codex ]]; then modes+=(duplicate warm warmwrong warmswap warmdrift warmnotice warmpresend warmexpire warmswitch); fi
    for mode in "${modes[@]}"; do
        trial="$name-$mode"
        mkdir "$stage/$trial"
        cd "$stage/$trial"
        cp "$stage/mock" "$name"
        chmod 700 "$name"
        /usr/bin/env -i HOME="$PWD" CASE="$trial" PATH=/usr/bin:/bin "$stage/app/build/Clients" || {
            if [[ -s failed ]]; then cat failed >&2; fi
            exit 1
        }
    done
done
