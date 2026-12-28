#!/usr/bin/perl

# Tests that a request's Web Bot Auth headers give the same answers over TLS
# as without it, and that the scheme a signature covers is that of the
# connection. The cases are those of 51degrees_web_bot_auth.t, which describes
# them.
#
# Needs NGINX built with http_ssl_module and the Perl module IO::Socket::SSL,
# and is skipped without them.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;
use lib 'lib';
use FiftyOneTls qw(signed_request write_certificate $limit);
use FiftyOneWebBotAuth qw(corpus header_lines header_text);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

my $desktopChrome =
	'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' .
	'(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

my $corpus = corpus();

my $t = Test::Nginx->new()->has(qw/http/)->has_daemon('openssl');
plan(skip_all => 'needs NGINX built with --with-http_ssl_module')
	if !$t->has_module('http_ssl');
plan(skip_all => 'needs the Perl module IO::Socket::SSL')
	if !$t->has_feature('socket_ssl');

# Two checks for each case, and those around the cases.
$t->plan(2 * scalar(@$corpus) + 8)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	51D_performance_profile IN_MEMORY;

	# Room for the longest header of the corpus.
	large_client_header_buffers 4 72k;

	ssl_certificate      localhost.crt;
	ssl_certificate_key  localhost.key;

	server {
		listen       127.0.0.1:8480;
		listen       127.0.0.1:8481 ssl;
		server_name  localhost;

		location / {
			51D_match_ua x-crawler IsCrawler;
			51D_match_ua x-outcome AgentSignature,AgentSignatureReason;
			51D_match_ua x-agent AgentSignatureAgent;
			add_header x-crawler $http_x_crawler always;
			add_header x-outcome $http_x_outcome always;
			add_header x-agent $http_x_agent always;
			try_files /wba =404;
		}
	}
}

EOF

$t->write_file('wba', '');
write_certificate($t);

$t->run();

###############################################################################

# Sends a request with the header lines of the case, over TLS where the scheme
# is https, and returns the headers of the response whose names start with x-.
sub request {
	my ($case, $scheme) = @_;
	my $lines = join('',
		map { "$_->[0]: $_->[1]\n" } header_lines($case));
	my $method = $case->{method} // 'GET';
	my $target = $case->{target} // '/wba?a=b';
	my @connection = ($scheme // 'https') eq 'https'
		? (PeerAddr => '127.0.0.1:' . port(8481), SSL => 1)
		: (PeerAddr => '127.0.0.1:' . port(8480));
	my $r = http(<<EOF, @connection) // '';
$method $target HTTP/1.1
Host: localhost
Connection: close
User-Agent: $desktopChrome
$lines
EOF
	my %values;
	$values{lc $1} = $2 while $r =~ /^(x-[^:\r\n]*): ([^\r\n]*)\r?$/mgi;
	return \%values;
}

my $plain = request({});
is($plain->{'x-outcome'}, 'Absent,NoSignature',
	'a request with no signature headers');

foreach my $case (@$corpus) {
	my $got = request($case);
	my $name = $case->{name};
	my $outcome = join(',',
		@{$case->{headersAlone}}{qw/AgentSignature AgentSignatureReason/});
	is($got->{'x-outcome'}, $outcome, "$name: $outcome");
	is($got->{'x-crawler'},
		$case->{isCrawler} ? 'True' : $plain->{'x-crawler'},
		"$name: IsCrawler");
}

my ($every) = grep { $_->{name} eq 'every-derived-component' } @$corpus;
is(request($every)->{'x-agent'},
	header_text($every->{headersAlone}->{AgentSignatureAgent}),
	'the agent the headers name');

# The scheme is https over TLS and http without it. A signature base at the
# limit with one of them is over or under it with the other.
foreach my $scheme (qw/http https/) {
	is(request(signed_request($scheme, 'localhost', $limit), $scheme)
			->{'x-outcome'},
		'Unverified,DirectoryUnavailable',
		"a signature base of the most bytes with the scheme $scheme");
	is(request(signed_request($scheme, 'localhost', $limit + 1), $scheme)
			->{'x-outcome'},
		'Unverified,BaseTooLarge',
		"a signature base of a byte more with the scheme $scheme");
}

# An absolute request target has a host of its own, which is used in place of
# the Host header.
my $authority = 'target.example:8443';
foreach my $more (0, 1) {
	my $case = signed_request('https', $authority, $limit + $more);
	$case->{target} = "https://$authority$case->{target}";
	is(request($case)->{'x-outcome'},
		'Unverified,' . ($more ? 'BaseTooLarge' : 'DirectoryUnavailable'),
		'a signature base ' . ($more ? 'of a byte more' : 'of the most bytes') .
			' with an absolute request target');
}

###############################################################################
