#!/bin/bash
# QA the normal --mcp loop with synthetic screen data, no UI and no provider.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" ]]; then
    echo "Use Blood 0.0.28. Set BLOOD to its executable or see Build.command." >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"
out="${OUTPUT_DIR:-$root/build/agent}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
stage="$(mktemp -d "$out/.agent.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules"
export XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

# Never take a path to an installed app here. Only the painter and mock host
# implement the native port of this disposable executable.
opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/Agent.m" -o Agent.o
xcrun --sdk macosx clang "${opts[@]}" -DBD_AGENT_MOCK -c "$root/qa/Offline.m" -o Offline.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Agent.o Offline.o
"$compiler" build --release --offline -o build/Agent

/usr/bin/perl - <<'PERL'
use strict;
use warnings;
use IPC::Open2;
use JSON::PP qw(encode_json decode_json);
use MIME::Base64 qw(encode_base64);
use POSIX qw(WNOHANG);
use Time::HiRes qw(usleep);

my $pid;
$SIG{ALRM} = sub { die "agent timeout\n" };
$SIG{PIPE} = 'IGNORE';
END {
    local $?;
    alarm 0;
    if ($pid && waitpid($pid, WNOHANG) == 0) {
        kill 'KILL', $pid;
        waitpid($pid, 0);
    }
}
alarm 20;
delete $ENV{BD_QA_STOP_OUTPUT};
$pid = open2(my $out, my $in, './build/Agent', '--mcp');
sub send_frame {
    my ($id, $method, $params) = @_;
    my $r = {jsonrpc=>'2.0', method=>$method, params=>$params};
    $r->{id} = $id if defined $id;
    print $in encode_json($r), "\n" or die "send $method: $!\n";
}
sub result {
    my ($id) = @_;
    my $line = <$out> // die "EOF waiting for $id\n";
    my $r = decode_json($line);
    ($r->{jsonrpc} // '') eq '2.0' && encode_json($r->{id}) eq encode_json($id)
        && !exists $r->{error} && ref($r->{result}) eq 'HASH'
        or die "wrong or unexpected response waiting for $id\n";
    return $r->{result};
}
sub capture {
    my ($id, $args) = @_;
    send_frame($id, 'tools/call', {name=>'screen_capture', arguments=>$args // {}});
}
sub rejected {
    my ($id, $reason) = @_;
    my $r = result($id);
    my $parts = $r->{content};
    JSON::PP::is_bool($r->{isError}) && $r->{isError} && @$parts == 1 &&
        $parts->[0]{type} eq 'text' && $parts->[0]{text} =~ $reason
        or die "$id expected a text-only error\n";
}

sub initialize {
    send_frame(1, 'initialize', {protocolVersion=>'2025-11-25', capabilities=>{},
        clientInfo=>{name=>'blooddrive-agent-test', version=>'1'}});
    result(1);
    send_frame(undef, 'notifications/initialized', {});
}
initialize();
capture('override', {approved=>JSON::PP::true});
rejected('override', qr/./);
capture('deny');
rejected('deny', qr/declined/i);
capture('grant');
my $r = result('grant');
my ($img, $text) = @{$r->{content}};
JSON::PP::is_bool($r->{isError}) && !$r->{isError} && @{$r->{content}} == 2 &&
    $img->{type} eq 'image' && $img->{mimeType} eq 'image/jpeg' && $text->{type} eq 'text'
    or die "missing image or metadata\n";
my $meta = decode_json($text->{text});
$meta->{width} == 1024 && $meta->{height} == 640 && $meta->{units} eq 'points' &&
    $meta->{origin} eq 'top-left' && $meta->{targets} eq 'normalized 0..1'
    or die "incorrect display metadata\n";
capture('repeat');
rejected('repeat', qr/declined/i);

# The second job stays pending. A mismatched ID must leave it busy. Cancelling
# the correct ID frees the next capture without emitting an unsolicited reply.
capture('cancel-me');
send_frame(undef, 'notifications/cancelled', {requestId=>'another-id'});
capture('busy');
rejected('busy', qr/busy/i);
send_frame(undef, 'notifications/cancelled', {requestId=>'cancel-me'});
capture('display-change');
rejected('display-change', qr/cancel/i);

# Synchronize on a reply instead of racing the child with a fixed sleep.
capture('disconnect');
send_frame('barrier', 'ping', {});
result('barrier');
close $in or die "close stdin: $!\n";
!defined(<$out>) or die "unexpected reply after EOF\n";
waitpid($pid, 0) == $pid && $? == 0 or die "agent exited with status $?\n";
undef $pid;
alarm 0;
open my $fixture, '<:raw', 'fixture.jpg' or die "mock shutdown failed: $!\n";
my $jpeg = do { local $/; <$fixture> };
$img->{data} eq encode_base64($jpeg, '') or die "wrong raw base64 JPEG\n";
print "PASS  --mcp mock decline, single-use approval, exact JPEG and display metadata\n";
print "PASS  --mcp mock busy, targeted cancellation, display change and pending EOF\n";

# A second client leaves its read end open without draining it. After this
# request the server receives no more input, including EOF, until it exits.
close $out;
undef $out;
undef $in;
$ENV{BD_QA_STOP_OUTPUT} = 1;
alarm 15;
$pid = open2($out, $in, './build/Agent', '--mcp');
initialize();
capture('partial');
while (waitpid($pid, WNOHANG) == 0) { usleep(10000); }
$? == 0 or die "blocked agent exited with status $?\n";
undef $pid;
close $in;
my $prefix = do { local $/; <$out> };
alarm 0;
open my $stopped, '<:raw', 'stopped.jpg' or die "missing Stop shutdown: $!\n";
my $expected = encode_base64(do { local $/; <$stopped> }, '');
my ($data) = $prefix =~ /"data":"([A-Za-z0-9+\/]+)\z/;
defined($data) && length($data) < length($expected) &&
    substr($expected, 0, length($data)) eq $data
    or die "expected an interrupted JPEG response with no following frame\n";
print "PASS  --mcp Stop exited while stdout was blocked after ", length($data),
    " of ", length($expected), " base64 bytes\n";
PERL
