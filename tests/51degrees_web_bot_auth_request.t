#!/usr/bin/perl

# Tests which parts of a request the AgentSignature properties are read from.
#
# The module says that a signature is too large where the text it covers, the
# signature base of RFC 9421 section 2.5, is longer than 65,536 bytes. So a
# request whose base is that long exactly, and the same request with one byte
# more, show the length of every value in the base. These tests work out the
# base from the values it should have, and fill it with a nonce.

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

my $t = Test::Nginx->new()->has(qw/http/)->plan(27)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	# Room for the longest header here.
	large_client_header_buffers 4 72k;

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location / {
			51D_match_ua x-answer AgentSignature,AgentSignatureReason;
			51D_match_ua x-ismobile IsMobile;
			51D_match_ua x-crawler iscrawler;
			add_header x-answer $http_x_answer always;
			add_header x-crawler $http_x_crawler;
			try_files /page =404;
		}
	}
}

EOF

$t->write_file('page', '');
$t->run();

###############################################################################

my $PASSES = 'Unverified,DirectoryUnavailable';
my $LARGE = 'Unverified,BaseTooLarge';
my $LIMIT = 65536;
my $address = '"https://signature-agent.example"';
my $agentLine = "Signature-Agent: agent1=$address";
my @agent = ('"signature-agent";key="agent1"', $address);

# Sends a request line and header lines, and returns the answer, or the status
# of the response where there is none.
sub answer {
	my $r = http(join("\n", @_, 'Connection: close') . "\n\n") // '';
	return $1 if $r =~ /^x-answer: ([^\r\n]*)/m;
	return $r =~ m!^HTTP/1\.\d (\d+)! ? $1 : undef;
}

# The Signature-Input value that covers the components given.
sub input {
	my ($nonce, @components) = @_;
	return '(' . join(' ', @components) . ');created=1735689600;' .
		"expires=4889289600;keyid=\"abc\";nonce=\"$nonce\";tag=\"web-bot-auth\"";
}

# Checks the values of the components a signature covers, each given as the
# component and its value.
sub covers {
	my ($name, $lines, @covered) = @_;
	my (@components, $base);
	while (my ($component, $value) = splice(@covered, 0, 2)) {
		push @components, $component;
		$base .= "$component: $value\n";
	}
	$base .= '"@signature-params": ' . input('', @components);
	my @got = map {
		answer(@$lines, 'Signature: sig1=:AAAA:', 'Signature-Input: sig1=' .
			input('n' x ($LIMIT - length($base) + $_), @components))
	} (0, 1);
	is_deeply(\@got, [$PASSES, $LARGE], $name);
}

###############################################################################

# The Host header, which is not the name of the server.
my $get = 'GET /page HTTP/1.1';
covers('@authority is the Host header',
	[$get, 'Host: another.example', $agentLine],
	'"@authority"', 'another.example', @agent);
covers('@authority has the port of the Host header',
	[$get, 'Host: another.example:8080', $agentLine],
	'"@authority"', 'another.example:8080', @agent);
covers('@authority leaves out the default port',
	[$get, 'Host: another.example:80', $agentLine],
	'"@authority"', 'another.example', @agent);

# The scheme of a connection without TLS, whatever a header says.
covers('@scheme is that of the connection',
	[$get, 'Host: localhost', 'X-Forwarded-Proto: https', $agentLine],
	'"@authority"', 'localhost', '"@scheme"', 'http', @agent);

covers('@path has no query, and @query starts with its question mark',
	['GET /page?a=b HTTP/1.1', 'Host: localhost', $agentLine],
	'"@authority"', 'localhost', '"@path"', '/page', '"@query"', '?a=b', @agent);
covers('@target-uri has every part',
	['GET /page?a=b HTTP/1.1', 'Host: localhost:8080', $agentLine],
	'"@target-uri"', 'http://localhost:8080/page?a=b', @agent);

# Each line of a header is taken without the spaces and tabs around it.
covers('a header on two lines has no space or tab around either',
	[$get, 'Host: localhost', "Signature: \tother=:AAAA:\t ",
		'Signature-Input: other=("@authority")', $agentLine],
	'"@authority"', 'localhost', '"signature"', 'other=:AAAA:, sig1=:AAAA:',
	@agent);

###############################################################################

# A request target that has a host, which is used in place of the Host header.
foreach my $case (
	['the name of the server', 'localhost', 'Host: localhost'],
	['a host name', 'target.example', 'Host: a.longer.name.example'],
	['a host name and a port', 'target.example:8080', 'Host: localhost'],
	['the name of the server and a port', 'localhost:8080', 'Host: localhost:81'],
	['an IPv6 address', '[2001:db8::1]', 'Host: localhost'],
	['an IPv6 address and a port', '[2001:db8::1]:8080', 'Host: localhost'],
) {
	my ($name, $host, $line) = @$case;
	covers("an absolute request target with $name",
		["GET http://$host/page?a=b HTTP/1.1", $line, $agentLine],
		'"@authority"', $host, '"@path"', '/page', @agent);
}
covers('an absolute request target with the default port',
	['GET http://target.example:80/page HTTP/1.1', 'Host: a.b', $agentLine],
	'"@authority"', 'target.example', @agent);
covers('an absolute request target with no Host header',
	['GET http://target.example/page HTTP/1.0', $agentLine],
	'"@authority"', 'target.example', @agent);
covers('an absolute request target with a query and no path',
	['GET http://target.example?a=b HTTP/1.1', 'Host: a.b', $agentLine],
	'"@authority"', 'target.example', @agent);
covers('@target-uri of an absolute request target',
	['GET http://target.example:8080/page?a=b HTTP/1.1', 'Host: a.b', $agentLine],
	'"@target-uri"', 'http://target.example:8080/page?a=b', @agent);

my @signed = ('Signature: sig1=:AAAA:',
	'Signature-Input: sig1=' . input('', '"@authority"', $agent[0]), $agentLine);
covers('an absolute request target with an empty port',
	['GET http://target.example:/page HTTP/1.1', 'Host: a.b', $agentLine],
	'"@authority"', 'target.example:', @agent);
covers('an absolute request target with a host in capitals',
	['GET http://TARGET.example/page HTTP/1.1', 'Host: a.b', $agentLine],
	'"@authority"', 'target.example', @agent);
covers('a request target with a fragment, which stays as it arrived',
	['GET /page?a=b#c HTTP/1.1', 'Host: localhost', $agentLine],
	'"@authority"', 'localhost', '"@path"', '/page', '"@query"', '?a=b#c', @agent);
is(answer('OPTIONS * HTTP/1.1', 'Host: localhost', @signed), 400,
	'NGINX refuses an asterisk as the request target');
is(answer('GET http://user@target.example/page HTTP/1.1', 'Host: a.b', @signed),
	400, 'NGINX refuses user information in the request target');

###############################################################################

# NGINX holds the headers of a request in lists of 20.
is(answer($get, 'Host: localhost', (map { "X-Filler-$_: a" } 1 .. 45), @signed),
	$PASSES, 'signature headers after 45 others');

my @other = ('Signature: other=:AAAA:', 'Signature-Input: other=("@authority")');
is(answer($get, 'Host: localhost', @other, 'X-Filler: a', @signed), $PASSES,
	'the lines of a header with others between them');

is(answer($get, 'Host: localhost', "Signature-Input: \t \t", @signed),
	'Invalid,Malformed', 'a line with only spaces and tabs is an empty one');
is(answer($get, 'Host: localhost', $agentLine), 'Absent,NoSignature',
	'an agent with no signature');

# The names of properties are the same in any case.
like(http(join("\n", 'GET /page HTTP/1.0', 'Host: localhost', @signed) . "\n\n"),
	qr/^x-crawler: True\r$/m, 'IsCrawler named in lower case');

###############################################################################
