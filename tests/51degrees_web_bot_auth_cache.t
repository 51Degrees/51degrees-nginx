#!/usr/bin/perl

# Tests the ways to cache a response that the README's Caching section gives.
# The configuration comes from the README, so what it says is what is tested.
# A request with no signature headers has to read its own answer, whatever was
# stored before it, and each address has to keep its own page.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

# The examples of the section, each split into its map block, which goes in
# the http block, and the rest, which goes in the location.
open(my $file, '<:crlf', '../README.md') or die "Can't read the README: $!\n";
my $readme = do { local $/; <$file> };
close $file;
my ($section) = $readme =~ /^### Caching\n(.*?)^## /ms;
my (@maps, @rest);
foreach my $example ($section =~ /^```\n(.*?)^```$/msg) {
	my $map = $example =~ s/^(map .*?^\}\n)//ms ? $1 : '';
	push @maps, $map;
	push @rest, $example;
}

my @names = ('unsigned requests only', 'a key for each');

my $t = Test::Nginx->new()->has(qw/http proxy cache map/)
	->plan(9 + 12 * @names);

# One server for each example, in front of one that answers with the module's
# values for the request and with the page for its address.
my $servers = '';
foreach my $i (0 .. $#names) {
	$servers .= "	server {
		listen       127.0.0.1:8080;
		server_name  way$i;

		location / {
			proxy_pass  http://127.0.0.1:8081;
			add_header  x-cache \$upstream_cache_status;
			add_header  x-answer \$upstream_http_x_answer;
" . ($rest[$i] // '') . "		}
	}
";
}
# The first example again, in a location that a request comes to from another.
$servers .= "	server {
		listen       127.0.0.1:8080;
		server_name  sent-on;

		location / {
			try_files /none /index.php?\$args;
		}
		location = /index.php {
			proxy_pass  http://127.0.0.1:8081;
			add_header  x-cache \$upstream_cache_status;
			51D_match_ua x-crawler IsCrawler;
" . ($rest[0] // '') . "		}
	}
";

# And with the directives in the server block, for the first location.
my ($directives, $others) = ('', '');
foreach my $line (split(/^/, $rest[0] // '')) {
	if ($line =~ /^51D_/) {
		$directives .= $line;
	} else {
		$others .= $line;
	}
}
$servers .= "	server {
		listen       127.0.0.1:8080;
		server_name  sent-on-server;

		51D_match_ua x-crawler IsCrawler;
$directives
		location / {
			try_files /none /server.php?\$args;
		}
		location = /server.php {
			proxy_pass  http://127.0.0.1:8081;
			add_header  x-cache \$upstream_cache_status;
			add_header  x-here \$http_x_signed;
$others		}
	}
";
my $conf = <<'EOF';

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	proxy_cache_path   %%TESTDIR%%/cache keys_zone=one:1m;
	proxy_cache        one;
	proxy_cache_valid  200 1h;

MAPS
SERVERS
	server {
		listen       127.0.0.1:8081;
		server_name  localhost;

		location / {
			51D_match_all x-answer AgentSignature,AgentSignatureReason;
			add_header x-answer $http_x_answer;
			add_header x-crawler "[$http_x_crawler]";
		}
	}
}

EOF
my $maps = join('', @maps);
$conf =~ s/MAPS\n/$maps/;
$conf =~ s/SERVERS\n/$servers/;
$t->write_file_expand('nginx.conf', $conf);
$t->write_file($_, "page $_") foreach qw/a ab b c d e f index.php server.php/;
$t->run();

###############################################################################

# Sends a request with the header lines given, and returns the page, the
# answer it was built from, and what the cache did.
sub ask {
	my ($host, $path, @lines) = @_;
	my $r = http(join("\n", "GET $path HTTP/1.0", "Host: $host", @lines) .
		"\n\n");
	my ($page) = $r =~ /\r\n\r\npage (\w+)$/;
	my ($answer) = $r =~ /^x-answer: ([^\r\n]*)/m;
	my ($cache) = $r =~ /^x-cache: ([^\r\n]*)/m;
	return join(' ', map { $_ // 'none' } $page, $answer, $cache);
}

my $signature = 'Signature: sig1=:AAAA:';
my $input = 'Signature-Input: sig1=("@authority" "signature-agent";' .
	'key="agent1");created=1735689600;expires=4889289600;keyid="abc";' .
	'tag="web-bot-auth"';
my $agent = 'agent1="https://signature-agent.example"';
my $PASSES = 'Unverified,DirectoryUnavailable';
my $UNSIGNED = 'Absent,NoSignature';

is(scalar(@rest), scalar(@names), 'the README has the examples');

foreach my $i (0 .. $#names) {
	my ($way, $name) = ("way$i", $names[$i]);

	# A response is cached, and given to the next request like it.
	is(ask($way, '/e'), "e $UNSIGNED MISS", "$name: a request with no headers");
	is(ask($way, '/e'), "e $UNSIGNED HIT", "$name: the next is from the cache");

	# One address is the start of the other.
	ask($way, '/a', 'Signature: b');
	is(ask($way, '/ab'), "ab $UNSIGNED MISS",
		"$name: another address has its own page");

	# Values that NGINX counts as not set.
	ask($way, '/c', 'Signature: 0');
	is(ask($way, '/c'), "c $UNSIGNED MISS", "$name: after a header of 0");
	is(ask($way, '/d', 'Signature:', 'Signature-Input:'),
		"d $UNSIGNED MISS", "$name: two empty headers are as none");
	is(ask($way, '/d'), "d $UNSIGNED HIT",
		"$name: the next after two empty headers is from the cache");
	ask($way, '/b', 'Signature:', 'Signature:');
	is(ask($way, '/b'), "b $UNSIGNED MISS", "$name: after two empty lines");

	# A signed request reads its own answer too, before and after one is
	# stored, and after a request with the same text split another way.
	my $cached = $rest[$i] =~ /^proxy_cache_key/m ? 'HIT' : 'BYPASS';
	like(ask($way, '/e', $signature, $input, "Signature-Agent: $agent"),
		qr/^e $PASSES (?:MISS|BYPASS)$/, "$name: a signed request");
	is(ask($way, '/e', $signature, $input, "Signature-Agent: $agent"),
		"e $PASSES $cached", "$name: the same signed request again");
	ask($way, '/f', $signature, $input . $agent);
	like(ask($way, '/f', $signature, $input, "Signature-Agent: $agent"),
		qr/^f $PASSES (?:MISS|BYPASS)$/,
		"$name: a signed request after one with the same text");

	# The header the answer goes in holds the module's value alone.
	ask($way, '/f', 'Signature: x', 'X-Signed: Absent');
	is(ask($way, '/f'), "f $UNSIGNED MISS",
		"$name: after a request with the header of the answer");
	is(ask($way, '/f'), "f $UNSIGNED HIT",
		"$name: the next after it is from the cache");
}

# The module sets its headers in the first location alone, so the example has
# no answer here, and neither stores a response nor gives a stored one.
my $sent = http("GET /x HTTP/1.0\nHost: sent-on\nX-Signed: Absent\n" .
	"X-Crawler: SENT\n\n");
like($sent, qr/^x-crawler: \[\]\r$/m, 'a request sent on: the headers');
my $next = http("GET /x HTTP/1.0\nHost: sent-on\n\n");
like($next, qr/^x-crawler: \[\]\r$/m, 'a request sent on: those of the next');
like($next, qr/^x-cache: BYPASS\r$/m, 'a request sent on: not from the cache');
# A request for the address itself comes to the example first.
$next = http("GET /index.php HTTP/1.0\nHost: sent-on\nUser-Agent: agent\n\n");
my ($crawler) = $next =~ /^x-crawler: \[(\w+)\]\r$/m;
like($crawler, qr/^(?:False|NoMatch)$/, 'a request not sent on: its own value');
like($next, qr/^x-cache: MISS\r$/m, 'a request not sent on: the first stored');

# With the directives in the server block the first location has them, and the
# values stay on the request.
sub ask_on {
	my $r = http(join("\n", 'GET /y HTTP/1.0', 'Host: sent-on-server',
		'User-Agent: agent', @_) . "\n\n");
	return join(' ', map { $r =~ /^x-$_: ([^\r\n]*)/m ? $1 : 'none' }
		qw/here crawler cache/);
}
is(ask_on('X-Signed: Absent', 'X-Crawler: SENT'), "Absent [$crawler] MISS",
	'directives in the server block: a response is stored');
is(ask_on(), "Absent [$crawler] HIT",
	'directives in the server block: the next is from the cache');
is(ask_on($signature, $input, "Signature-Agent: $agent", 'X-Signed: Absent'),
	'Unverified [True] BYPASS',
	'directives in the server block: a signed request');

###############################################################################
