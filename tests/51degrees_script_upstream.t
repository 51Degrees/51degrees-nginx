#!/usr/bin/perl

# Tests what 51D_get_javascript_all serves in a location whose content comes
# from an upstream that sends its body later, in two parts. The request gets
# its own value once, with its length, as from a location that serves a file,
# and none of the headers that describe the upstream's or the file's body. A
# conditional request gets the value too, as the value has no validators, and
# a replaced answer other than 200, such as a 404, 412 or 304, gives it the
# Content-Type the location gives it. A 200 keeps its own Content-Type. An
# upstream's Cache-Control is not sent, and the location's own expires is.

###############################################################################

use warnings;
use strict;
use Test::More;
use IO::Socket::INET;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

# PlatformName is in every data file, so the directive serves its value where
# a script would be.
my $t = Test::Nginx->new()->has(qw/http proxy/)->plan(32)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location /script-upstream {
			51D_get_javascript_all PlatformName;
			proxy_pass http://127.0.0.1:8082/;
		}

		location /script-static {
			51D_get_javascript_all PlatformName;
			default_type application/javascript;
		}

		location /script-412 {
			51D_get_javascript_all PlatformName;
			default_type application/javascript;
			proxy_pass http://127.0.0.1:8083/412;
		}

		location /script-304 {
			51D_get_javascript_all PlatformName;
			default_type application/javascript;
			proxy_pass http://127.0.0.1:8083/304;
		}

		location /script-none {
			51D_get_javascript_all PlatformName;
			default_type application/javascript;
			log_not_found off;
		}

		location /script-expires {
			51D_get_javascript_all PlatformName;
			proxy_pass http://127.0.0.1:8083/cache;
			expires 1h;
		}

		location /match {
			51D_match_all x-platform PlatformName;
			add_header x-platform $http_x_platform;
		}
	}
}

EOF

$t->write_file('script-static', '');
$t->write_file('match', '');

$t->run_daemon(\&upstream_daemon);
$t->run_daemon(\&status_daemon);
$t->run();
$t->waitforsocket('127.0.0.1:8082');
$t->waitforsocket('127.0.0.1:8083');

###############################################################################

my $iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 7_1 like Mac OS X) AppleWebKit/537.51.2 (KHTML, like Gecko) Version/7.0 Mobile/11D167 Safari/9537.53';
my $firefox = 'Mozilla/5.0 (Windows NT 6.3; WOW64; rv:41.0) Gecko/20100101 Firefox/41.0';

sub request {
	my ($uri, $ua, %extra) = @_;
	return http("GET $uri HTTP/1.1\nHost: localhost\nConnection: close\n"
		. "User-Agent: $ua\n\n", %extra);
}

sub body {
	my ($r) = @_;
	my ($body) = $r =~ /\r\n\r\n(.*)$/s;
	return $body;
}

# From a file the value is the request's own.
my $r = request('/script-static', $iphone);
is(body($r), 'iOS', 'The value from a file is for the request');

# A conditional request is not checked against the file, so the value is sent,
# with the location's Content-Type. In a static build NGINX checks the
# condition before the module sees the response.
foreach my $condition (
	'If-Unmodified-Since: Fri, 01 Jan 2100 00:00:00 GMT',
	'If-Unmodified-Since: Thu, 01 Jan 1970 00:00:00 GMT',
	'If-Match: "nomatch"',
	'If-None-Match: *'
) {
	$r = http("GET /script-static HTTP/1.1\nHost: localhost\n"
		. "Connection: close\nUser-Agent: $iphone\n$condition\n\n");
	is(body($r), 'iOS', "$condition gives the value");
	like($r, qr/^Content-Type: application\/javascript\r$/mi,
		"$condition gives the location's Content-Type");
}

# An upstream that answers 412 or 304 gives the value, with the location's
# Content-Type rather than the upstream's or none.
foreach my $status (412, 304) {
	$r = request("/script-$status", $iphone);
	like($r, qr/^HTTP\/1\.1 200 /, "$status from an upstream gives 200");
	is(body($r), 'iOS', "$status from an upstream gives the value");
	like($r, qr/^Content-Type: application\/javascript\r$/mi,
		"$status from an upstream gives the location's Content-Type");
}

# A location with no file behind it answers with NGINX's 404 page. The value
# replaces it and takes the location's Content-Type in place of the 404
# page's text/html.
$r = request('/script-none', $iphone);
like($r, qr/^HTTP\/1\.1 200 /, 'A location with no file gives 200');
is(body($r), 'iOS', 'A location with no file gives the value');
like($r, qr/^Content-Type: application\/javascript\r$/mi,
	'A location with no file gives the location\'s Content-Type');

# The location's expires sets Cache-Control in place of the upstream's, and
# the upstream's 200 keeps its Content-Type.
$r = request('/script-expires', $iphone);
my @cacheControl = $r =~ /^Cache-Control: ([^\r]*)\r$/mgi;
is_deeply(\@cacheControl, ['max-age=3600'],
	'The location\'s expires gives the only Cache-Control behind an upstream');
like($r, qr/^Content-Type: text\/plain\r$/mi,
	'An upstream\'s 200 keeps its Content-Type');
like($r, qr/^Expires: /mi,
	'The location\'s expires gives Expires behind an upstream');

# A range of the file gives the whole value.
$r = http("GET /script-static HTTP/1.1\nHost: localhost\nConnection: close\n"
	. "User-Agent: $iphone\nRange: bytes=0-1\n\n");
like($r, qr/^HTTP\/1\.1 200 /, 'A range of a file gives 200');
is(body($r), 'iOS', 'A range of a file gives the whole value');

# The upstream sends its headers at once and its body later, in two parts.
# A request to another location is answered in the meantime.
my $s = request('/script-upstream', $iphone, start => 1);
select undef, undef, undef, 2;
$r = request('/match', $firefox);
like($r, qr/^x-platform: Windows\r$/m,
	'A request to another location gets its own value');
IO::Socket::INET->new(Proto => 'tcp', PeerAddr => '127.0.0.1:8082')
	or die "Can't let the upstream go: $!\n";
$r = Test::Nginx::http_end($s);
my $body = body($r);
my $values = () = $body =~ /iOS|Windows/g;
is($values, 1, 'The value behind an upstream is served once');
is($body, 'iOS', 'The value behind an upstream is for the request');
like($r, qr/^Content-Length: 3\r$/mi,
	'The length behind an upstream is that of the value');
unlike($r, qr/^Content-Encoding:/mi,
	'The encoding of the upstream\'s body is not given');
unlike($r, qr/^ETag:/mi, 'The ETag of the upstream\'s body is not given');
unlike($r, qr/^Last-Modified:/mi,
	'The date of the upstream\'s body is not given');
unlike($r, qr/^Cache-Control:/mi,
	'How long the upstream\'s body may be cached is not given');
unlike($r, qr/^Expires:/mi,
	'When the upstream\'s body expires is not given');

###############################################################################

# Answers /412 with 412 and an HTML body, /304 with 304 and no Content-Type,
# and /cache with 200 and a Cache-Control header.
sub status_daemon {
	my $server = IO::Socket::INET->new(
		Proto => 'tcp',
		LocalAddr => '127.0.0.1:8083',
		Listen => 5,
		Reuse => 1
	)
		or die "Can't create listening socket: $!\n";

	local $SIG{PIPE} = 'IGNORE';

	while (my $client = $server->accept()) {
		$client->autoflush(1);
		my $request = '';
		while (<$client>) {
			$request .= $_;
			last if (/^\x0d?\x0a?$/);
		}
		if ($request =~ m{^GET /412 }) {
			print $client "HTTP/1.1 412 Precondition Failed\r\n"
				. "Content-Type: text/html; charset=iso-8859-1\r\n"
				. "Content-Length: 5\r\n"
				. "Connection: close\r\n\r\nerror";
		}
		elsif ($request =~ m{^GET /304 }) {
			print $client "HTTP/1.1 304 Not Modified\r\n"
				. "ETag: \"upstream\"\r\nConnection: close\r\n\r\n";
		}
		elsif ($request =~ m{^GET /cache }) {
			print $client "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n"
				. "Cache-Control: public, max-age=3600\r\n"
				. "Content-Length: 8\r\nConnection: close\r\n\r\nupstream";
		}
		close $client;
	}
}

###############################################################################

# Answers each request with its headers at once, and with its body only when
# the next connection arrives, in two parts.
sub upstream_daemon {
	my $server = IO::Socket::INET->new(
		Proto => 'tcp',
		LocalAddr => '127.0.0.1:8082',
		Listen => 5,
		Reuse => 1
	)
		or die "Can't create listening socket: $!\n";

	local $SIG{PIPE} = 'IGNORE';

	while (my $client = $server->accept()) {
		$client->autoflush(1);
		my $request = '';
		while (<$client>) {
			$request .= $_;
			last if (/^\x0d?\x0a?$/);
		}
		# A connection that sends nothing only checks that the port is open.
		if ($request eq '') {
			close $client;
			next;
		}
		print $client "HTTP/1.1 200 OK\r\nContent-Length: 8\r\n"
			. "Content-Encoding: gzip\r\nETag: \"upstream\"\r\n"
			. "Last-Modified: Mon, 01 Dec 2025 00:00:00 GMT\r\n"
			. "Cache-Control: public, max-age=3600\r\n"
			. "Expires: Fri, 01 Jan 2100 00:00:00 GMT\r\n"
			. "Connection: close\r\n\r\n";
		my $release = $server->accept();
		close $release;
		print $client "upst";
		select undef, undef, undef, 0.5;
		print $client "ream";
		close $client;
	}
}

###############################################################################
