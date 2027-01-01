#!/bin/bash
# Exercise the built app over MCP stdio. The default opens no windows.
#   bash qa/mcp.sh          # --mcp-headless
#   bash qa/mcp.sh --live   # --mcp, with a short pause between visual cues
# Set BLOODDRIVE_BIN for an alternative build. No key or capture is needed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
bin="${BLOODDRIVE_BIN:-$root/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive}"
case "${1:-}" in
    "") mode=--mcp-headless ;;
    --live) mode=--mcp ;;
    *) echo "usage: bash qa/mcp.sh [--live]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "usage: bash qa/mcp.sh [--live]" >&2; exit 2; }
[[ -f "$bin" && -x "$bin" ]] || { echo "Build the app first with Build.command." >&2; exit 1; }

# macOS includes Perl and the core modules below. Keep diagnostics on stderr
# so that any text on server stdout must be a valid JSON-RPC message.
exec /usr/bin/perl - "$bin" "$mode" <<'PERL'
use strict;
use warnings;
use utf8;
use IPC::Open3;
use JSON::PP qw(encode_json decode_json);
use POSIX qw(WNOHANG);
use Time::HiRes qw(sleep);

my ($bin, $mode) = @ARGV;
my $live = $mode eq '--mcp';
my $stage = 'launch';
my $pid;
$| = 1;
sub fail { die "FAIL  $stage: $_[0]\n" }
$SIG{ALRM} = sub { fail('timeout') };
$SIG{PIPE} = 'IGNORE';
$SIG{INT} = $SIG{TERM} = sub { fail('interrupted') };
END {
    # Also reap the one test process on protocol failure or timeout.
    local $?;
    alarm 0;
    if ($pid && waitpid($pid, WNOHANG) == 0) {
        kill 'TERM', $pid;
        sleep .15;
        if (waitpid($pid, WNOHANG) == 0) {
            kill 'KILL', $pid;
            waitpid($pid, 0);
        }
    }
}

alarm 20;
$pid = open3(my $in, my $out, '>&STDERR', $bin, $mode);
binmode $in;
binmode $out;
my $serial = 0;
sub exchange {
    my ($wire, $id, $error) = @_;
    alarm($stage eq 'initialize' ? 20 : 6);
    print $in "$wire\n" or fail('could not send request');
    my $line = <$out>;
    defined $line or fail('unexpected EOF');
    my $r = eval { decode_json($line) };
    ref($r) eq 'HASH' && ($r->{jsonrpc} // '') eq '2.0' or fail('invalid JSON-RPC frame');
    exists $r->{id} && encode_json($r->{id}) eq encode_json($id) or fail('incorrect response ID');
    alarm 0;
    if (defined $error) {
        ref($r->{error}) eq 'HASH' && ($r->{error}{code} // '') eq $error
            && !exists $r->{result} or fail("expected JSON-RPC error $error");
        return;
    }
    !exists $r->{error} && ref($r->{result}) eq 'HASH' or fail('expected a result object');
    return $r->{result};
}

sub request {
    my ($method, $params, $error) = @_;
    $stage = $method eq 'tools/call' ? $params->{name} : $method;
    my $id = $method eq 'initialize' ? 'startup' : ++$serial;
    my $wire = encode_json({jsonrpc=>'2.0', id=>$id, method=>$method, params=>$params});
    return exchange($wire, $id, $error);
}

sub tool {
    my ($name, $args, $invalid) = @_;
    my $r = request('tools/call', {name=>$name, arguments=>$args});
    JSON::PP::is_bool($r->{isError}) && ($r->{isError} ? 1 : 0) == ($invalid // 0)
        or fail($invalid ? 'accepted invalid arguments' : 'tool failed');
    ref($r->{content}) eq 'ARRAY' or fail('missing result content');
    my $part = $r->{content}[0];
    ref($part) eq 'HASH' && ($part->{type} // '') eq 'text' && length($part->{text} // '')
        or fail('missing text result');
    return $part->{text};
}

my $version = '2025-11-25';
my $hello = request('initialize', {
    protocolVersion=>$version, capabilities=>{},
    clientInfo=>{name=>'blooddrive-qa', version=>'1.0'}
});
($hello->{protocolVersion} // '') eq $version && ref($hello->{capabilities}{tools}) eq 'HASH'
    && length($hello->{serverInfo}{name} // '') or fail('incomplete handshake');
# A notification must not produce a response. The next ID must belong to ping.
print $in encode_json({jsonrpc=>'2.0', method=>'notifications/initialized'}), "\n" or fail('notify');
request('ping', {});
print "PASS  $mode initialize, initialized notification and ping\n";

my $list = request('tools/list', {})->{tools};
ref($list) eq 'ARRAY' or fail('missing tools');
my %seen;
for my $spec (@$list) {
    my $name = $spec->{name} // '';
    length($name) && !$seen{$name}++ or fail('empty or duplicate tool name');
    ($spec->{inputSchema}{type} // '') eq 'object' or fail('invalid tool schema');
}
for (qw(screen_info screen_capture cursor_move draw_label draw_arrow draw_box
        draw_highlight draw_ring overlay_caption overlay_clear)) {
    $seen{$_} or fail("missing $_");
}
# screen_capture is checked by name only. Never call it, even in live mode.
my $info = tool('screen_info', {});
$info =~ /[1-9]\d*\D+[1-9]\d*/ or fail('missing display dimensions');
print "PASS  Tool discovery and display metadata\n";

my %point = (x=>0.2, y=>0.6);
for my $cue (
    ['cursor_move', {%point}],
    ['draw_label', {%point, text=>'Export → café'}],
    ['draw_arrow', {x=>0.5,y=>0.4}],
    ['draw_ring', {x=>0.5,y=>0.4}],
    ['draw_box', {x=>0.5,y=>0.4,w=>0.24,h=>0.17}],
    ['draw_highlight', {x=>0.5,y=>0.4,w=>0.18,h=>0.05}],
    ['overlay_caption', {text=>'Look for “Export”'}]
) {
    tool(@$cue);
    if ($live) {
        print "SHOW  $cue->[0]\n";
        sleep 1.2;
    }
}
print "PASS  All seven visual commands acknowledged\n";

tool('cursor_move', {x=>-0.01,y=>0.6}, 1);
tool('cursor_move', {x=>'0.2',y=>0.6}, 1);
tool('draw_label', {%point}, 1);
tool('draw_box', {%point,w=>1.1}, 1);
tool('overlay_caption', {text=>"a\nb"}, 1);
request('tools/call', {name=>'nonexistent_tool', arguments=>{}}, -32602);
request('nonexistent_method', {}, -32601);
$stage = 'malformed JSON';
exchange('{"bad":', undef, -32700);
request('ping', {});
tool('overlay_clear', {});
print "PASS  Invalid input rejection, parse recovery and clear\n";

$stage = 'EOF';
alarm 6;
close $in or fail('closing stdin');
defined(<$out>) and fail('unexpected extra response');
waitpid($pid, 0) == $pid or fail('could not reap child');
my $status = $?;
$pid = undef;
alarm 0;
($status & 127) and fail('server stopped by signal ' . ($status & 127));
$status == 0 or fail('server exited with code ' . ($status >> 8));
print "PASS  Clean shutdown on stdin EOF\n";
PERL
