#!/usr/bin/perl

# Tests what the module does where there is no memory for a long list of
# values, or to take a header the request came with out of it. NGINX runs with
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

# Properties whose values together are longer than the 20,000 bytes a worker
# has for those of a directive.
my $long = join(',', ('UserAgents') x 60);

my $t = Test::Nginx->new()->has(qw/http/)
	->write_file_expand('nginx.conf', <<'EOC' =~ s/%%LONG%%/$long/r);

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	# With pools this small, the list of a request's headers has an allocation
	# of its own.
	request_pool_size 256;

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location / {
			51D_match_ua x-ismobile IsMobile;
			add_header x-ismobile $http_x_ismobile;
			try_files /page =404;
		}

		location /long {
			51D_match_ua x-long %%LONG%%;
			51D_match_ua x-ismobile IsMobile;
			add_header x-long $http_x_long;
			add_header x-ismobile $http_x_ismobile;
			try_files /page =404;
		}
	}
}

EOC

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
	$t->plan(9)->run();
}

###############################################################################

my $agent = 'Mozilla/5.0 (Windows NT 6.3; WOW64; rv:41.0) ' .
	'Gecko/20100101 Firefox/41.0 ' . 'x' x 380;

# Sends a request with the header lines given, and returns its status, the
# list, and IsMobile.
sub ask {
	my ($path, @lines) = @_;
	my $r = http(join("\n", "GET $path HTTP/1.0", 'Host: localhost',
		"User-Agent: $agent", @lines) . "\n\n") // '';
	my ($status) = $r =~ /^HTTP\/1\.\d (\d+)/;
	my %values = $r =~ /^(x-[a-z]+): ([^\r\n]*)/mg;
	return [$status, @values{qw/x-long x-ismobile/}];
}

# Sends the request while the allocations of a size fail, and counts how often
# the log says one did.
sub without {
	my ($t, $size, @request) = @_;
	my $when = $t->testdir() . '/when';
	my $before = () = $t->read_file('error.log') =~ /Insufficient memory/g;
	$t->write_file('when', $size);
	my $got = ask(@request);
	rename($when, "$when-done") or die "rename: $!\n";
	my $after = () = $t->read_file('error.log') =~ /Insufficient memory/g;
	return ($got, $after - $before);
}

# A list of values that is longer than a worker's own memory. A directive that
# cannot give the whole of one gives none.
my @long = ('/long', 'X-Long: sent');
my $whole = ask(@long);
my $length = length($whole->[1] // '');
cmp_ok($length, '>', 20000, 'a long list of values');
is($whole->[2], 'False', 'and the other directive has its own value');
my ($got, $failures) = without($t, $length + 1, @long);
is_deeply($got, [200, undef, 'False'],
	'no memory for a long list, and the other directive has its own value');
is_deeply(ask(@long), $whole, 'and the request after it has the list');

# With no memory to take the request's own header out, the request fails.
my @sent = ('/', 'X-IsMobile: sent', map { "X-Filler-$_: a" } 1 .. 40);
is_deeply(ask(@sent), [200, undef, 'False'],
	'a header of the name of a directive');
# The list that takes the place of the request's headers has room for all 43 of
# them. One is a pointer larger from NGINX 1.23.0.
($got, $failures) = without($t, 43 * ($t->has_version('1.23.0') ? 56 : 48), @sent);
is($got->[0], 500, 'no memory to take it out, and the request fails');
is($got->[2], undef, 'and it does not go on with the header it came with');
is($failures, 1, 'and the log says so once');
is_deeply(ask(@sent), [200, undef, 'False'], 'and the request after it');

###############################################################################
