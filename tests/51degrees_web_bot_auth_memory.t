#!/usr/bin/perl

# Tests what the module gives where there is no memory. NGINX runs with
# lib/no_memory.c, whose malloc fails for the allocation a test names. That
# needs a C compiler and LD_PRELOAD, and a build without the address
# sanitizer, which has a malloc of its own.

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

my $t = Test::Nginx->new()->has(qw/http/)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	large_client_header_buffers 4 72k;

	# With pools this small, what the module holds for a request has an
	# allocation of its own.
	request_pool_size 256;

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location / {
			51D_match_ua x-answer AgentSignature,AgentSignatureReason,AgentSignatureKeyId;
			51D_match_ua x-crawler IsCrawler;
			51D_match_ua x-ismobile IsMobile;
			add_header x-answer $http_x_answer;
			add_header x-crawler $http_x_crawler;
			add_header x-ismobile $http_x_ismobile;
			try_files /page =404;
		}

		# This one has no file. NGINX makes an allocation for the file it
		# sends, which has the size of the module's own in some builds.
		location /none {
			51D_match_ua x-answer AgentSignature,AgentSignatureReason,AgentSignatureKeyId;
			51D_match_ua x-crawler IsCrawler;
			add_header x-answer $http_x_answer always;
			add_header x-crawler $http_x_crawler always;
			log_not_found off;
		}

		location /long {
			51D_match_ua x-answer AgentSignatureNonce,AgentSignature;
			51D_match_ua x-crawler AgentSignatureReason;
			add_header x-answer $http_x_answer;
			add_header x-crawler $http_x_crawler;
			try_files /page =404;
		}
	}
}

EOF

my $directory = $t->testdir();
my $library = "$directory/no_memory.so";
my $built = system('cc -shared -fPIC -o "' . $library .
	'" lib/no_memory.c -ldl >"' . "$directory/cc.log" . '" 2>&1') == 0;
plan(skip_all => 'no C compiler') if !$built;
{
	local $ENV{LD_PRELOAD} = $library;
	plan(skip_all => 'NGINX does not start with another malloc')
		if `"$ENV{TEST_NGINX_BINARY}" -v 2>&1` !~ /^nginx version/;
}

$t->write_file('page', '');
{
	local $ENV{LD_PRELOAD} = $library;
	$t->plan(18)->run();
}

###############################################################################

my $first = 'sig1=("@authority" "signature-agent";key="agent1");' .
	'created=1735689600;expires=4889289600;keyid="abc";tag="web-bot-auth"';

# The status line of the last response.
my $status;

# Sends a signed request with more Signature-Input lines, and returns the
# answer and IsCrawler.
sub ask {
	my ($path, @lines) = @_;
	my $r = http(join("\n", "GET $path HTTP/1.0", 'Host: localhost',
		'Signature: sig1=:AAAA:', @lines,
		'Signature-Agent: agent1="https://signature-agent.example"') .
		"\n\n") // '';
	($status) = $r =~ /^([^\r\n]*)/;
	my %values = $r =~ /^(x-[a-z]+): ([^\r\n]*)/mg;
	return [@values{qw/x-answer x-crawler/}];
}

# Sends the request while an allocation fails, and says how often one did.
sub without {
	my ($t, $what, @request) = @_;
	my $when = $t->testdir() . '/when';
	my $before = () = $t->read_file('error.log') =~ /Insufficient memory/g;
	$t->write_file('when', $what);
	my $got = ask(@request);
	rename($when, "$when-done") or die "rename: $!\n";
	my $after = () = $t->read_file('error.log') =~ /Insufficient memory/g;
	return ($got, $after - $before);
}

my $plain = http("GET / HTTP/1.0\nHost: localhost\n\n");
my ($crawler) = $plain =~ /^x-crawler: ([^\r\n]*)/m;
my $NONE = ['Unverified,DirectoryUnavailable,NoMatch', $crawler];
my $WHOLE = ['Unverified,DirectoryUnavailable,abc', 'True'];
my @one = ('/', "Signature-Input: $first");
is_deeply(ask(@one), $WHOLE, 'a request with memory');

# What the module holds for a request is its last allocation before it says in
# the debug log that it read the headers, where no header has two lines.
my ($got, $failures);
SKIP: {
	skip 'NGINX has no debug log, as it is built without --with-debug', 2
		if !$t->has_module('--with-debug');
	my ($size) = $t->read_file('error.log') =~
		/.*malloc: [0-9A-F]+:(\d+)\n(?:(?!malloc: ).)*?read the signature headers/s;
	($got, $failures) = without($t, $size, '/none', $one[1]);
	is_deeply($got, $NONE, 'no memory to hold an answer');
	cmp_ok($failures, '>', 0, 'and the log says so');
}
is_deeply(ask(@one), $WHOLE, 'and the request after it');

# A header on two lines is joined in memory of its own.
my $second = 'other=("@authority");nonce="' . 'n' x 9000 . '"';
my @two = ('/', 'Signature: other=:AAAA:', "Signature-Input: $first",
	"Signature-Input: $second");
is_deeply(ask(@two), $WHOLE, 'a header on two lines');
($got, $failures) = without($t, length($first) + 2 + length($second), @two);
is_deeply($got, $NONE, 'no memory to join the lines of a header');
is($failures, 1, 'and the log says so once');
is_deeply(ask(@two), $WHOLE, 'and the request after it');

# The C library needs memory for a header with many members.
my $many = join(', ', map { "other$_=(\"\@authority\")" } 1 .. 200);
my @members = ('/', "Signature-Input: $first, $many",
	'Signature: ' . join(', ', map { "other$_=:AAAA:" } 1 .. 200));
is_deeply(ask(@members), $WHOLE, 'a header with many members');
SKIP: {
	skip 'the module is part of NGINX', 3
		if ($ENV{TEST_NGINX_GLOBALS} // '') !~ /ngx_http_51D_module/;
	($got, $failures) = without($t, 'module 8192', @members);
	is($got->[0], $NONE->[0], 'no memory for the C library');
	is($failures, 1, 'and the log says so once');
	is_deeply(ask(@members), $WHOLE, 'and the request after it');
}

# A list of values that is longer than a worker's own memory. A directive that
# cannot give the whole of one gives none.
my $nonce = 'n' x 21000;
my @long = ('/long', 'X-Answer: sent', "Signature-Input: $first;nonce=\"$nonce\"");
is_deeply(ask(@long), ["$nonce,Unverified", 'DirectoryUnavailable'],
	'a long value');
($got, $failures) = without($t, length($nonce) + 1, @long);
is_deeply($got, [undef, 'DirectoryUnavailable'],
	'no memory for a long value, and the other directive has its own');

# With no memory to take the request's own header out, the request fails.
my @sent = ('/', 'X-Answer: sent', (map { "X-Filler-$_: a" } 1 .. 40),
	"Signature-Input: $first");
is_deeply(ask(@sent), $WHOLE, 'a header of the name of a directive');
# The list that takes the place of the request's headers has room for all 45 of
# them. One is a pointer larger from NGINX 1.23.0.
($got, $failures) = without($t, 45 * ($t->has_version('1.23.0') ? 56 : 48), @sent);
is_deeply($got, [undef, undef], 'no memory to take it out');
like($status, qr/^HTTP\/1\.\d 500 /, 'and the request fails');
is($failures, 1, 'and the log says so once');

###############################################################################
