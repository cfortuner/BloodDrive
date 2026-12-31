#!/bin/bash
# Offline overlay integration with real child pipes. No client installation,
# account, desktop access, network request or permission prompt is required.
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
xcrun --sdk macosx clang "${opts[@]}" -DBD_CLIENTS_MOCK -c "$root/qa/Offline.m" -o Offline.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Clients.o Offline.o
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
    check($line !~ /what season|where is export|base64,/i || ($message->{method} // '') eq 'turn/start'
        || ($message->{type} // '') eq 'user', 'payload leaked to an earlier request');
    return $message;
}
my $codex = $0 =~ m{/codex$};
my $here = getcwd();
my ($mode) = $here =~ /-(\w+)$/;
check($here eq $ENV{HOME} && !exists $ENV{CASE}, 'child working directory or environment');
check(!grep(/what season|where is export|base64,/i,@ARGV), 'prompt or JPEG in argv');
mark('started');
my ($text,$attachment);
if ($codex) {
    check("@ARGV" eq 'app-server --stdio --forced-login-method chatgpt','sign-in policy');
    check(receive()->{method} eq 'initialize','initialize');
    send_line({id=>1, result=>{}});
    check(receive()->{method} eq 'initialized','initialized');
    check(receive()->{method} eq 'account/gatewayOAuth/read','gateway check');
    send_line({id=>6,result=>{providerId=>'openai',providerName=>'OpenAI',required=>JSON::PP::false}});
    check(receive()->{method} eq 'account/read','account check');
    my $type = $mode eq 'wrong' ? 'apiKey' : 'chatgpt';
    send_line({id=>2, result=>{account=>{type=>$type, email=>'fixture-secret'}}});
    if ($mode eq 'wrong') {
        check(!defined(<STDIN>),'sent request despite invalid account');
        exit;
    }
    my $thread = receive();
    my $p = $thread->{params};
    check($thread->{method} eq 'thread/start' && $p->{ephemeral} && $p->{isolatedDynamicTools}
        && $p->{approvalPolicy} eq 'never' && $p->{sandbox} eq 'read-only'
        && exists $p->{allowProviderModelFallback} && !$p->{allowProviderModelFallback}
        && ref $p->{dynamicTools} eq 'ARRAY' && !@{$p->{dynamicTools}}
        && ref $p->{environments} eq 'ARRAY' && !@{$p->{environments}}, 'thread isolation');
    send_line({id=>3,result=>{thread=>{id=>'a',ephemeral=>JSON::PP::true},
        modelProvider=>'openai',approvalPolicy=>'never',isolatedDynamicTools=>JSON::PP::true,
        sandbox=>{type=>'readOnly',networkAccess=>JSON::PP::false}}});
    my $turn = receive();
    check($turn->{method} eq 'turn/start' && $turn->{params}{threadId} eq 'a', 'turn identity');
    ($text,$attachment) = @{$turn->{params}{input}};
    send_line({id=>4,result=>{turn=>{id=>'b'}}});
} else {
    my %args;
    for my $i (0..$#ARGV) { $args{$ARGV[$i]} = $ARGV[$i+1]; }
    check(exists $args{'--strict-mcp-config'} && $args{'--setting-sources'} eq ''
        && exists $args{'--disable-slash-commands'} && decode_json($args{'--settings'})->{disableAllHooks},
        'client isolation');
    if ($ARGV[-1] eq '--json') {
        check(!defined(<STDIN>), 'prompt reached auth process');
        my $auth = {loggedIn=>JSON::PP::true, authMethod=>'claude.ai', subscriptionType=>'pro',
            apiProvider=>$mode eq 'wrong' ? 'other' : 'firstParty', email=>'fixture-secret'};
        print JSON::PP->new->pretty->encode($auth);
        exit;
    }
    check($mode ne 'wrong' && exists $args{'--no-session-persistence'} && exists $args{'--tools'} && $args{'--tools'} eq ''
        && $args{'--permission-mode'} eq 'dontAsk', 'turn permissions');
    ($text,$attachment) = @{receive()->{message}{content}};
    check(!defined(<STDIN>),'expected EOF after one message');
}
my $image = $mode eq 'image';
my $question = $image ? 'Where is Export?' : 'What season is it?';
check($text->{type} eq 'text' && index($text->{text},$question) >= 0, 'wrong question');
check($mode ne 'retry' || $text->{text} !~ /where is export/i, 'declined question leaked to text retry');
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
if (!$image) {
    # A completed answer alone cannot satisfy the streaming assertion.
    mark('stream');
    send_line($codex
        ? {method=>'item/agentMessage/delta',params=>{threadId=>'a',turnId=>'b',itemId=>'c',delta=>'Winter'}}
        : {type=>'stream_event',event=>{type=>'content_block_delta',delta=>{type=>'text_delta',text=>'Winter'}}});
    for (1..1250) { last if -e 'painted'; usleep(2000); }
    check(-e 'painted','no partial answer drawn before final response');
}
if ($codex) {
    send_line({method=>'item/completed',params=>{threadId=>'a',turnId=>'b',
        item=>{type=>'agentMessage',id=>'c',text=>$reply}}});
    send_line({method=>'turn/completed',params=>{threadId=>'a',turn=>{id=>'b',status=>'completed'}}});
} else {
    send_line({type=>'result',subtype=>'success',is_error=>JSON::PP::false,result=>$reply});
}
PERL
/usr/bin/perl -c "$stage/mock"
for name in codex claude; do
    for mode in deny retry wrong default text image stop; do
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
