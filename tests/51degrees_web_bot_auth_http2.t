#!/usr/bin/perl

# Tests that a request's Web Bot Auth headers give the same answers over
# HTTP/2 as over HTTP/1.1. NGINX has no request line and no Host header from
# an HTTP/2 request, and makes both from its pseudo-header fields. The cases
# are those of 51degrees_web_bot_auth.t, which describes them.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;
use Test::Nginx::HTTP2;
use lib 'lib';
use FiftyOneTls qw(signed_request $limit);
use FiftyOneWebBotAuth qw(corpus header_lines header_text);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

my $desktopChrome =
	'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' .
	'(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

# The most a frame holds, which HTTP/2 sets unless the server allows more.
my $frame = 16384;

my $corpus = corpus();

# Two checks for each case, and those after the cases.
my $t = Test::Nginx->new()->has(qw/http http_v2/)
	->plan(2 * scalar(@$corpus) + 9);

my $conf = <<'EOF';

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	51D_performance_profile IN_MEMORY;

	# Room for the longest header of the corpus.
	large_client_header_buffers 4 72k;

	server {
		LISTEN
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

# NGINX has the http2 directive from 1.25.1 on.
my $listen = $t->has_version('1.25.1') ?
	"listen 127.0.0.1:8080;\n\t\thttp2 on;" : 'listen 127.0.0.1:8080 http2;';
$conf =~ s/LISTEN/$listen/;
$t->write_file_expand('nginx.conf', $conf);
$t->write_file('wba', '');

$t->run();

###############################################################################

# Sends a request over HTTP/2 with the header lines of the case, and returns
# the headers of the response.
sub request {
	my ($case, @fields) = @_;
	@fields = (
		[':method', $case->{method} // 'GET'],
		[':scheme', 'http'],
		[':path', $case->{target} // '/wba?a=b'],
		[':authority', 'localhost']) if !@fields;
	push @fields, ['user-agent', $desktopChrome],
		map { [lc $_->[0], $_->[1]] } header_lines($case);
	# A header block longer than a frame goes on in more frames.
	my $length = 0;
	$length += length($_->[0]) + length($_->[1]) foreach @fields;
	my @split = ($frame) x int($length / $frame);
	my $s = Test::Nginx::HTTP2->new();
	my $sid = $s->new_stream({
		headers => [map {
			{ name => $_->[0], value => $_->[1], mode => 4 }
		} @fields],
		@split ? (continuation => \@split) : () });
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

# The host is the one the request names, in :authority or in Host.
my @start = ([':method', 'GET'], [':scheme', 'http'], [':path', '/wba']);
is(request($every, @start, ['host', 'localhost'])->{'x-outcome'},
	'Unverified,DirectoryUnavailable', 'a request with Host in its place');

# A port is part of the host in both. A signature base at the limit with it is
# under the limit without it.
foreach my $field (qw/:authority host/) {
	foreach my $more (0, 1) {
		my $case = signed_request('http', 'localhost:8480', $limit + $more);
		is(request($case, [':method', 'GET'], [':scheme', 'http'],
				[':path', $case->{target}], [$field, 'localhost:8480'])
				->{'x-outcome'},
			'Unverified,' . ($more ? 'BaseTooLarge' : 'DirectoryUnavailable'),
			"a base of $more bytes over the limit with a port in $field");
	}
}

# The path and the query are counted as the request has them. The path has
# 22,000 escaped letters, so it is longer than the largest signature base only
# where the escapes are left in.
my $escaped = '%61' x 22000;
foreach my $target ("/$escaped", "/wba?$escaped") {
	is(request({ %$every, target => $target })->{'x-outcome'},
		'Unverified,BaseTooLarge', substr($target, 0, 8) .
			'... is the text as it arrived');
}

###############################################################################
