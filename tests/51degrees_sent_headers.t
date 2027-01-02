#!/usr/bin/perl

# Tests that a header a match directive sets holds the module's value alone
# where the request came with a header of that name too, here and in a request
# NGINX passes on. That goes for every location of the directive's server block,
# however the request comes to it, and for no other server block. The request's
# other headers are left as they were.

###############################################################################

use warnings;
use strict;
use Test::More;
use IO::Socket::INET;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx qw(:DEFAULT http_start http_end);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

my @names = ('main', 'server', 'location', 'every');

# A desktop browser. IsMobile is False for it in the TAC, Enterprise, and Lite
# data files.
my $userAgent = 'Mozilla/5.0 (Windows NT 6.3; WOW64; rv:41.0) ' .
	'Gecko/20100101 Firefox/41.0';
my @sent = (
	['the same name', map { "X-In-$_: sent" } @names],
	['the name in capitals', map { "X-IN-\U$_: sent" } @names],
	['two of the name', map { ("X-In-$_: sent", "X-In-$_: again") } @names],
	['the name with underscores', map { "X_In_$_: sent" } @names],
	['an empty one', map { "X-In-$_:" } @names],
	['others before it', (map { "X-Filler-$_: a" } 1 .. 45),
		map { "X-In-$_: sent" } @names],
);

# How a request comes to a location that sets x-in-way, from none that does.
my @ways = (
	['try_files', 'ways', '/try'],
	['index', 'ways', '/index/'],
	['rewrite', 'ways', '/rewrite'],
	['error_page', 'ways', '/error'],
	['a named location', 'ways', '/named'],
	['a subrequest', 'ways', '/include'],
	['rewrite in the server block', 'ways', '/server'],
	['error_page before the locations', 'ways', '/', 'Content-Length: x'],
	['the same to a named location', 'bad', '/', 'Content-Length: x'],
	['error_page for a long header', 'ways', '/', 'X-Long: ' . 'a' x 9000],
	# NGINX has read no headers here, so this shows only what the page has.
	['error_page for a long request line', 'ways', '/' . 'a' x 9000],
	['return in the server block', 'returns', '/'],
	['X-Accel-Redirect', 'ways', '/accel'],
);

my $t = Test::Nginx->new()->has(qw/http proxy rewrite ssi/);
my $auth = $t->has_module('auth_request');
my $realip = $t->has_module('realip');
my $config = <<'EOF';

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	underscores_in_headers on;

	51D_match_ua x-in-main IsMobile;

	log_format way "[$http_x_in_way]";

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		51D_match_all x-in-server IsMobile;

		location / {
			51D_match_ua_client_hints x-in-location IsMobile;
			51D_match_ua x-in-every IsMobile $arg_ua;
			add_header x-here "$http_x_in_main $http_x_in_server $http_x_in_location $http_x_in_every";
			proxy_pass http://127.0.0.1:8081;
		}

		# NGINX has not read the Host header where the request line is too long,
		# so this server block has the error page.
		error_page 414 /long;
		location = /long {
			51D_match_ua x-in-way IsMobile;
			proxy_pass http://127.0.0.1:8082;
		}
	}

	server {
		listen       127.0.0.1:8080;
		server_name  returns;

		51D_match_ua x-in-way IsMobile;

		error_page 404 @set;
		return 404;

		location @set {
			51D_match_ua x-in-way IsMobile;
			proxy_pass http://127.0.0.1:8082;
		}
	}

	server {
		listen       127.0.0.1:8080;
		server_name  ways;

		# The main config has a directive for this header too.
		51D_match_ua x-in-main IsMobile;

		error_page 400 494 /set;
		rewrite ^/server$ /set last;
		set $checked "";

		location = /set {
			51D_match_ua x-in-way IsMobile;
			add_header x-here $http_x_in_main;
			proxy_pass http://127.0.0.1:8082;
		}

		location @set {
			51D_match_ua x-in-way IsMobile;
			proxy_pass http://127.0.0.1:8082;
		}

		# No directive of these locations sets x-in-way.
		location = /plain {
			proxy_pass http://127.0.0.1:8082;
		}
		location = /accel {
			proxy_pass http://127.0.0.1:8082;
		}
		location = /try {
			try_files /none /set;
		}
		location = /index/ {
			index /set;
		}
		location = /rewrite {
			rewrite ^ /set last;
		}
		location = /error {
			error_page 404 /set;
			return 404;
		}
		location = /named {
			error_page 404 @set;
			return 404;
		}
		location = /include {
			ssi on;
			ssi_types *;
			try_files /subrequest =404;
		}
		location = /auth {
			%%AUTH%% /set;
			%%AUTH%%_set $checked $upstream_http_x_there;
			add_header x-checked $checked;
			try_files /page =404;
		}

		# These set it, and then the request goes to the location above.
		location = /both {
			51D_match_ua x-in-way IsMobile;
			try_files /none /set;
		}
		location = /both-named {
			51D_match_ua X-In-Way IsMobile;
			error_page 404 @set;
			return 404;
		}
		location = /both-include {
			51D_match_ua x-in-way IsMobile;
			ssi on;
			ssi_types *;
			try_files /subrequest =404;
		}
		location = /both-auth {
			51D_match_ua x-in-way IsMobile;
			%%AUTH%% /set;
			%%AUTH%%_set $checked $upstream_http_x_there;
			add_header x-checked $checked;
			try_files /page =404;
		}
		location /outer {
			51D_match_ua x-in-outer IsMobile;
			location = /outer/inner {
				51D_match_ua X_In_Way IsMobile;
				try_files /none /set;
			}
		}
		location = /wait {
			51D_match_ua x-in-way IsMobile;
			error_page 502 504 /set;
			proxy_pass http://127.0.0.1:8083;
		}
	}

	server {
		listen       127.0.0.1:8080;
		server_name  bad;

		error_page 400 @set;

		location @set {
			51D_match_ua x-in-way IsMobile;
			proxy_pass http://127.0.0.1:8082;
		}
	}

	# The server block reads the header before a location does.
	server {
		listen       127.0.0.1:8080;
		server_name  reads;

		access_log   %%TESTDIR%%/reads.log way;

		set $read $http_x_in_way;

		location / {
			51D_match_ua x-in-way IsMobile;
			add_header x-there "[$read]";
			try_files /empty =404;
		}
		location = /on {
			51D_match_ua x-in-way IsMobile;
			proxy_pass http://127.0.0.1:8082;
		}
	}
	server {
		listen       127.0.0.1:8080;
		server_name  compares;
		access_log   %%TESTDIR%%/compares.log way;

		error_page   400 /page;

		set $read "";
		if ($http_x_in_way = sent) {
			set $read sent;
		}

		location / {
			51D_match_ua x-in-way IsMobile;
			add_header x-there "[$read]" always;
			try_files /empty =404;
		}
	}

	# NGINX's real IP module reads its header in the first phase.
	server {
		listen       127.0.0.1:8080;
		server_name  address;

		%%REALIP%% set_real_ip_from 127.0.0.1;
		%%REALIP%% real_ip_header x-in-way;

		location / {
			51D_match_ua x-in-way IsMobile;
			add_header x-there "[$remote_addr]";
			try_files /empty =404;
		}
	}
	server {
		listen       127.0.0.1:8080;
		server_name  other-address;

		%%REALIP%% set_real_ip_from 127.0.0.1;
		%%REALIP%% real_ip_header x-in-way;

		location / {
			add_header x-there "[$remote_addr]";
			try_files /empty =404;
		}
	}

	# No directive of this server block or the main config sets x-in-way.
	server {
		listen       127.0.0.1:8080;
		server_name  other;

		location / {
			proxy_pass http://127.0.0.1:8082;
		}
	}

	server {
		listen       127.0.0.1:8082;
		server_name  localhost;

		location / {
			add_header x-there "[$http_x_in_way]";
			return 200 "there=[$http_x_in_way];";
		}
		location = /accel {
			add_header X-Accel-Redirect /set;
			return 200;
		}
	}

	server {
		listen       127.0.0.1:8081;
		server_name  localhost;

		location / {
			add_header x-kept "$http_user_agent $http_x_kept $http_accept [$http_x_filler_45]";
			ssi on;
			ssi_types *;
			try_files /page =404;
		}
	}
}

EOF

$config =~ s/%%AUTH%%/$auth ? 'auth_request' : '#'/ge;
$config =~ s/%%REALIP%%/$realip ? '' : '#'/ge;
$t->plan(27 + 3 * @sent + @ways)->write_file_expand('nginx.conf', $config);
$t->write_file('page', 'there=' . join(' ', map {
	"<!--#echo var=\"http_x_in_$_\" -->" } @names) . ';');
$t->write_file('empty', '');
$t->write_file('subrequest', '<!--#include virtual="/set" -->');

# A server that takes a connection and gives no answer.
my $silent = IO::Socket::INET->new(
	Proto => 'tcp',
	LocalAddr => '127.0.0.1:' . port(8083),
	Listen => 5,
	Reuse => 1
)
	or die "Can't listen: $!\n";

$t->run();

###############################################################################

sub request {
	my ($host, $path, @lines) = @_;
	return join("\n", "GET $path HTTP/1.0", "Host: $host",
		"User-Agent: $userAgent", 'X-Kept: kept', @lines, 'Accept: text/html') .
		"\n\n";
}

sub values_in {
	my ($r) = @_;
	my %values = $r =~ /^(x-[a-z]+): ([^\r\n]*)/mg;
	$values{'x-there'} = $1 if $r =~ /there=([^;]*);/;
	return \%values;
}

sub values_of {
	return values_in(http(request('localhost', @_)));
}

# What a request that comes with x-in-way has of it where it is passed on.
sub way {
	my ($host, $path, @lines) = @_;
	return values_in(http(request($host, $path, 'x-in-way: sent',
		'X-In-Main: sent', @lines)));
}

my $own = values_of('/');
my $value = join(' ', ('False') x @names);
is($own->{'x-here'}, $value, 'the values where the request has none of them');
is($own->{'x-there'}, $value, 'and in the request passed on');
is($own->{'x-kept'}, "$userAgent kept text/html []", 'and the other headers');

foreach my $case (@sent) {
	my ($name, @lines) = @$case;
	my $got = values_of('/', @lines);
	is($got->{'x-here'}, $value, "$name: the values are the module's");
	is($got->{'x-there'}, $value, "$name: and in the request passed on");
	is($got->{'x-kept'}, "$userAgent kept text/html [" .
		(grep({ /Filler-45/ } @lines) ? 'a' : '') . ']',
		"$name: and the other headers");
}

# A request with no User-Agent matches nothing, so the module has no value and
# sets its word for that. The header the request came with does not stay.
my $unmatched = request('localhost', '/', map { "X-In-$_: sent" } @names);
$unmatched =~ s/^User-Agent: .*\n//m;
my $got = values_in(http($unmatched));
my $none = join(' ', ('NoMatch') x @names);
is($got->{'x-here'}, $none, 'no User-Agent: the module has no value');
is($got->{'x-there'}, $none, 'no User-Agent: and in the request passed on');

# The module sets its headers when the request comes to its first location, so
# there is no value where that has no directive for the header. Where NGINX
# changes the request before that, as for a rewrite in the server block or the
# error page of a return there, there is none whatever the directives are.
foreach my $case (@ways) {
	my ($name, @request) = @$case;
	is(way(@request)->{'x-there'}, '[]', "$name: no value but the module's");
}
is(way('ways', '/plain')->{'x-there'}, '[]', 'a location with no directive');
is(way('reads', '/')->{'x-there'}, '[]', 'set in the server block');
is(way('compares', '/')->{'x-there'}, '[]', 'if in the server block');
is($t->read_file("$_.log"), "[-]\n", "the access log of the one that $_")
	foreach qw/reads compares/;
is(way('compares', '/', 'Content-Length: x')->{'x-there'}, '[]',
	'if in the server block, for an error page');
way('reads', '/', 'Content-Length: x');
is($t->read_file('reads.log'), "[-]\n[sent]\n",
	'and of a request that is refused before the first phase');
is(way('reads', '/on')->{'x-there'}, '[False]',
	'set in the server block: the value in the request passed on');
is(way('other', '/')->{'x-there'}, '[sent]', 'another server block');

# A value the module has set stays as the request goes on.
my $both = way('ways', '/both');
is($both->{'x-there'}, '[False]', 'the value stays after try_files');
is($both->{'x-here'}, 'False, False', 'and those of two levels');
is(way('ways', '/both-named')->{'x-there'}, '[False]',
	'the value stays in a named location');
is(way('ways', '/both-include')->{'x-there'}, '[False]',
	'the value stays in a subrequest');
is(way('ways', '/outer/inner')->{'x-there'}, '[False]',
	'the value stays from a location in another');

SKIP: {
	skip 'no auth_request module', 2 unless $auth;
	is(way('ways', '/auth')->{'x-checked'}, '[]',
		'auth_request: no value but the module\'s');
	is(way('ways', '/both-auth')->{'x-checked'}, '[False]',
		'auth_request: the value stays');
}

SKIP: {
	skip 'no realip module', 2 unless $realip;
	my @lines = ('X-In-Way: 192.0.2.1');
	is(values_in(http(request('address', '/', @lines)))->{'x-there'},
		'[127.0.0.1]', 'realip: the header is taken out before it is read');
	is(values_in(http(request('other-address', '/', @lines)))->{'x-there'},
		'[192.0.2.1]', 'realip: another server block');
}

# A request that waits while NGINX reads its configuration again.
my $client = http_start(request('ways', '/wait', 'x-in-way: sent'));
my $waiting = $silent->accept();
$t->reload();
for (1 .. 100) {
	last if $t->read_file('error.log') =~ /gracefully shutting down/;
	select undef, undef, undef, 0.1;
}
is(way('ways', '/both')->{'x-there'}, '[False]', 'a request after a reload');
close($waiting);
is(values_in(http_end($client))->{'x-there'}, '[False]',
	'and one from before it');

# HTTP/0.9 has no headers.
like(http("GET /page\n"), qr/there=/, 'a request with no headers');

# With no data file the module sets no header.
$t->stop();
$t->write_file('nginx.conf',
	$t->read_file('nginx.conf') =~ s/^.*51D_file_path .*$//mr);
$t->run();
is(way('ways', '/set')->{'x-there'}, '[]', 'no data file');

###############################################################################
