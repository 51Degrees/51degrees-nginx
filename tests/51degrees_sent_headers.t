#!/usr/bin/perl

# Tests that a header a match directive sets holds the module's value alone
# where the request came with a header of that name too, here and in a request
# NGINX passes on. The request's other headers are left as they were.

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

my @names = ('main', 'server', 'location', 'every');
my @sent = (
	['the same name', map { "X-In-$_: sent" } @names],
	['the name in capitals', map { "X-IN-\U$_: sent" } @names],
	['two of the name', map { ("X-In-$_: sent", "X-In-$_: again") } @names],
	['the name with underscores', map { "X_In_$_: sent" } @names],
	['an empty one', map { "X-In-$_:" } @names],
	['others before it', (map { "X-Filler-$_: a" } 1 .. 45),
		map { "X-In-$_: sent" } @names],
);

my $t = Test::Nginx->new()->has(qw/http proxy/)->plan(4 + 3 * @sent)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	underscores_in_headers on;

	51D_match_ua x-in-main IsMobile;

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

		# No directive of this location or above it sets this header.
		location /other {
			add_header x-other $http_x_in_location;
			proxy_pass http://127.0.0.1:8081;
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

$t->write_file('page', 'there=' . join(' ', map {
	"<!--#echo var=\"http_x_in_$_\" -->" } @names) . ';');
$t->run();

###############################################################################

sub values_of {
	my ($path, @lines) = @_;
	my $r = http(join("\n", "GET $path HTTP/1.0", 'Host: localhost',
		'User-Agent: agent', 'X-Kept: kept', @lines, 'Accept: text/html') .
		"\n\n");
	my %values = $r =~ /^(x-[a-z]+): ([^\r\n]*)/mg;
	$values{'x-there'} = $1 if $r =~ /there=([^;]*);/;
	return \%values;
}

my $own = values_of('/');
my $value = join(' ', ('False') x @names);
is($own->{'x-here'}, $value, 'the values where the request has none of them');
is($own->{'x-there'}, $value, 'and in the request passed on');
is($own->{'x-kept'}, 'agent kept text/html []', 'and the other headers');

foreach my $case (@sent) {
	my ($name, @lines) = @$case;
	my $got = values_of('/', @lines);
	is($got->{'x-here'}, $value, "$name: the values are the module's");
	is($got->{'x-there'}, $value, "$name: and in the request passed on");
	is($got->{'x-kept'}, 'agent kept text/html [' .
		(grep({ /Filler-45/ } @lines) ? 'a' : '') . ']',
		"$name: and the other headers");
}

is(values_of('/other', 'X-In-Location: sent')->{'x-other'}, 'sent',
	'a header no directive sets there is left alone');

###############################################################################
