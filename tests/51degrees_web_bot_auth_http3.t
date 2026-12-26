#!/usr/bin/perl

# Tests that a request's Web Bot Auth headers give the same answers over
# HTTP/3 as over HTTP/1.1. NGINX makes a request line from the pseudo-header
# fields of an HTTP/3 request, and no Host header from its :authority. The
# cases are those of 51degrees_web_bot_auth.t, which describes them.
#
# Needs NGINX built with http_v3_module and the Perl module CryptX, and is
# skipped without them.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;
use Test::Nginx::HTTP3;
use lib 'lib';
use FiftyOneTls qw(signed_request write_certificate $limit);
use FiftyOneWebBotAuth qw(corpus header_lines header_text);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

my $desktopChrome =
	'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' .
	'(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

# The most bytes of a request sent in one packet.
my $packet = 16384;

my $corpus = corpus();

my $t = Test::Nginx->new()->has(qw/http/)->has_daemon('openssl');
plan(skip_all => 'needs NGINX built with --with-http_v3_module')
	if !$t->has_module('http_v3');
plan(skip_all => 'needs the Perl module CryptX, 0.067 or later')
	if !$t->has_feature('cryptx');

# Two checks for each case, and those around the cases.
$t->plan(2 * scalar(@$corpus) + 6)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	51D_performance_profile IN_MEMORY;

	# Room for the longest header of the corpus, which is sent without waiting
	# for NGINX to ask for more.
	large_client_header_buffers 4 72k;
	http3_stream_buffer_size 128k;

	ssl_certificate      localhost.crt;
	ssl_certificate_key  localhost.key;

	server {
		listen       127.0.0.1:%%PORT_8482_UDP%% quic;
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

# Sends a request over HTTP/3 with the header lines of the case, and returns
# the headers of the response. The host is given by the field named, being
# :authority or host.
sub request {
	my ($case, $host, $field) = @_;
	my @fields = (
		[':method', $case->{method} // 'GET'],
		[':scheme', 'https'],
		[':path', $case->{target} // '/wba?a=b'],
		[$field // ':authority', $host // 'localhost'],
		['user-agent', $desktopChrome],
		map { [lc $_->[0], $_->[1]] } header_lines($case));
	my $s = Test::Nginx::HTTP3->new(8482) or return {};
	# HTTP3.pm puts a request in one packet, and the longest are longer than a
	# packet can be, so the frame it makes is sent in parts.
	my $frame = $s->build_new_stream({ headers => [map {
		{ name => $_->[0], value => $_->[1], mode => 4 }
	} @fields] });
	utf8::downgrade($frame);
	my $sid = $s->{last_stream};
	my $start = 1;
	foreach (1 .. 3) {
		my ($length) = Test::Nginx::HTTP3::parse_int(substr($frame, $start));
		$start += $length;
	}
	my $data = substr($frame, $start);
	for (my $offset = 0; $offset < length($data); $offset += $packet) {
		$s->raw_write($s->build_stream(substr($data, $offset, $packet),
			sid => $sid, offset => $offset,
			start => $offset + $packet < length($data)));
	}
	my $frames = $s->read(all => [{ sid => $sid, fin => 1 }]);
	my ($headers) = grep { $_->{type} eq 'HEADERS' } @$frames;
	return $headers->{headers} // {};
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

# The host is the one the request names with its port, in :authority or in
# Host, and the scheme is https. A signature base at the limit with those is
# over or under it with others of another length.
my $authority = 'localhost:8482';
foreach my $field (qw/:authority host/) {
	is(request(signed_request('https', $authority, $limit),
			$authority, $field)->{'x-outcome'},
		'Unverified,DirectoryUnavailable',
		"a signature base of the most bytes with the host in $field");
	is(request(signed_request('https', $authority, $limit + 1),
			$authority, $field)->{'x-outcome'},
		'Unverified,BaseTooLarge',
		"a signature base of a byte more with the host in $field");
}

###############################################################################
