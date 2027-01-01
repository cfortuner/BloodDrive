# Probe a freshly compiled test executable over stdio. Never start its UI mode.
use strict;
use warnings;
use IPC::Open2;
use JSON::PP qw(decode_json encode_json);
use POSIX qw(WNOHANG);

my ($port, $binary) = @ARGV;
die "Expected a test port and binary\n" unless @ARGV == 2 && $port =~ /\A(mac|portable)\z/;
my ($id, $pid) = (0, undef);
sub fail { die "FAIL  Headless MCP $port request=$id\n" }
$SIG{ALRM} = $SIG{PIPE} = sub { fail() };
END {
    local $?;
    alarm 0;
    if ($pid && waitpid($pid, WNOHANG) == 0) {
        kill 'KILL', $pid;
        waitpid($pid, 0);
    }
}
alarm 20;
$pid = open2(my $out, my $in, $binary, '--mcp-headless');
sub request {
    my ($method, $params) = @_;
    print $in encode_json({jsonrpc=>'2.0', method=>$method, id=>++$id, params=>$params}), "\n" or fail();
    my $line = <$out> // fail();
    my $r = eval { decode_json($line) };
    ref($r) eq 'HASH' && ($r->{jsonrpc} // '') eq '2.0' && encode_json($r->{id}) eq "$id" or fail();
    return $r;
}

my $hello = request('initialize', {protocolVersion=>'2025-11-25'});
ref($hello->{result}{capabilities}{tools}) eq 'HASH' or fail();
my $tools = request('tools/list', {})->{result}{tools};
my @expected = qw(cursor_move draw_arrow draw_ring draw_box draw_highlight draw_label
                  overlay_caption overlay_clear screen_info);
push @expected, 'screen_capture' if $port eq 'mac';
ref($tools) eq 'ARRAY' && @$tools == @expected or fail();
my %allowed = map { $_ => 1 } @expected;
for my $tool (@$tools) {
    delete($allowed{$tool->{name} // ''}) or fail();
}
for my $name (qw(click type key computer_use visible voice_start microphone_start screen_share
                 voice_gate bd_voice_gate drag drag_review drag_apply control_proof
                 bd_drag_review bd_drag_apply bd_control_proof)) {
    my $r = request('tools/call', {name=>$name, arguments=>{}});
    !exists $r->{result} && ($r->{error}{code} // 0) == -32602 or fail();
}

my %point = (x=>0.1, y=>0.2);
my $yes = JSON::PP::true;
# A notification must neither dispatch nor enqueue a reply ahead of the next ID.
print $in encode_json({jsonrpc=>'2.0', method=>'tools/call', params=>{name=>'screen_capture'}}), "\n";
for my $probe (['screen_capture', {}], ['screen_capture', {approved=>$yes}],
               ['screen_info', {capture=>$yes}], ['cursor_move', {%point, click=>$yes}],
               ['cursor_move', {%point}]) {
    my ($name, $args) = @$probe;
    my $r = request('tools/call', {name=>$name, arguments=>$args});
    my $result = $r->{result};
    my $denied = !($name eq 'cursor_move' && keys(%$args) == 2);
    !exists $r->{error} && ref($result) eq 'HASH' && JSON::PP::is_bool($result->{isError})
        && !!$result->{isError} == $denied or fail();
    my $parts = $result->{content};
    ref($parts) eq 'ARRAY' && @$parts == 1 && ($parts->[0]{type} // '') eq 'text'
        && !exists $parts->[0]{data} && length($parts->[0]{text} // '') or fail();
    if (!$denied) { $parts->[0]{text} eq 'Validated on a simulated display.' or fail() }
}
close $in or fail();
!defined(<$out>) && waitpid($pid, 0) == $pid && $? == 0 or fail();
undef $pid;
alarm 0;
print "PASS  Headless MCP $port requests=$id, strict catalog, denied capture and input, simulated guide\n";
