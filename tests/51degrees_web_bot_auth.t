#!/usr/bin/perl

# Tests that a request carrying a Web Bot Auth signature reads IsCrawler as
# True in every match directive, and that any other request reads it as
# device detection gave it.
#
# A request carries a Web Bot Auth signature when it has both a Signature
# and a Signature-Input header, and a Signature-Input member that is an
# Inner List with the parameter tag="web-bot-auth", written as a String, has
# a label that is also a Signature member whose value is a Byte Sequence.
# That follows section 5.2 of draft-ietf-webbotauth-httpsig-protocol-01 and
# sections 2.3, 4.1, and 4.2 of RFC 9421. The module does
# not verify the signature and makes no network call, so whether the
# signature checks out does not matter.
#
# The cases are in web-bot-auth/corpus.json. Each case gives the headers a
# request sends and whether the Agent Signature Element of the .NET
# pipeline set IsCrawler for them, with the outcome it gave. So these tests
# also check that the module agrees with the .NET element case by case. A
# case where the specification gives another answer than the .NET element
# holds that answer as ruleIsCrawler, with the reason as rule.

###############################################################################

use warnings;
use strict;
use Test::More;
use JSON::PP;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

# The free Lite data file has no IsCrawler property, so device detection
# gives NoMatch for it there, and False for a desktop browser with any other
# data file. A signature that counts makes it True with either, as the .NET
# Agent Signature Element does.
my $t_lite = scalar(@ARGV) == 0 || index($ARGV[0], "51Degrees-Lite") != -1;
my $signed = 'True';

my $corpus = do {
	open(my $fh, '<:raw', 'web-bot-auth/corpus.json')
		or die "Cannot read web-bot-auth/corpus.json: $!";
	local $/;
	decode_json(<$fh>);
};

# Five checks for each case, and six more.
my $n = 5 * scalar(@$corpus) + 6;

my $t = Test::Nginx->new()->has(qw/http/)->plan($n)
	->write_file_expand('nginx.conf', <<'EOF');

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	51D_performance_profile IN_MEMORY;

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location /wba {
			51D_match_ua x-ua IsCrawler;
			51D_match_ua_client_hints x-uach IsCrawler;
			51D_match_all x-all IsCrawler,IsMobile;
			51D_match_ua x-var IsCrawler $arg_ua;
			51D_match_all x-other IsMobile,BrowserName;
			add_header x-ua $http_x_ua;
			add_header x-uach $http_x_uach;
			add_header x-all $http_x_all;
			add_header x-var $http_x_var;
			add_header x-other $http_x_other;
		}
	}
}

EOF

$t->write_file('wba', '');
$t->run();

###############################################################################

my $desktopChrome = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';
my $crawler = 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)';

sub escape {
	my ($value) = @_;
	$value =~ s/([^A-Za-z0-9\-._~])/sprintf("%%%02X", ord($1))/ge;
	return $value;
}

# Sends a request with the User-Agent, also given as the ua argument, each
# header line of the case, and any more query arguments, and returns the
# values of the headers the location sets.
sub request {
	my ($ua, $headers, $arguments) = @_;
	my $lines = '';
	foreach my $name (sort keys %$headers) {
		my $value = $headers->{$name};
		foreach my $line (ref($value) eq 'ARRAY' ? @$value : ($value)) {
			$lines .= "$name: $line\n";
		}
	}
	my $uri = '/wba?ua=' . escape($ua) . ($arguments // '');
	my $r = http(<<EOF);
HEAD $uri HTTP/1.1
Host: localhost
Connection: close
User-Agent: $ua
$lines
EOF
	my %values;
	foreach my $name (qw/x-ua x-uach x-all x-var x-other/) {
		$values{$name} = $r =~ /^$name: ([^\r\n]*)\r?$/mi ? $1 : undef;
	}
	return \%values;
}

###############################################################################

# Device detection's own values, with no signature.
my $plain = request($desktopChrome, {});
is($plain->{'x-ua'}, $t_lite ? 'NoMatch' : 'False',
	'desktop Chrome with no signature reads IsCrawler as device detection gives it');
my $ismobile = (split(/,/, $plain->{'x-all'}))[1];

foreach my $case (@$corpus) {
	my $name = $case->{name};
	my $got = request($desktopChrome, $case->{headers});
	# Where the specification gives another answer than the .NET element,
	# the case says so, and the module follows the specification.
	my $expected = exists $case->{ruleIsCrawler} ?
		$case->{ruleIsCrawler} : $case->{isCrawler};
	if ($expected) {
		is($got->{'x-ua'}, $signed, "$name: 51D_match_ua gives $signed");
		is($got->{'x-uach'}, $signed,
			"$name: 51D_match_ua_client_hints gives $signed");
		is($got->{'x-all'}, "$signed,$ismobile",
			"$name: 51D_match_all gives $signed and leaves IsMobile alone");
		is($got->{'x-var'}, $signed,
			"$name: 51D_match_ua with a User-Agent from a variable gives $signed");
	}
	else {
		is($got->{'x-ua'}, $plain->{'x-ua'}, "$name: 51D_match_ua is unchanged");
		is($got->{'x-uach'}, $plain->{'x-uach'},
			"$name: 51D_match_ua_client_hints is unchanged");
		is($got->{'x-all'}, $plain->{'x-all'}, "$name: 51D_match_all is unchanged");
		is($got->{'x-var'}, $plain->{'x-var'},
			"$name: 51D_match_ua with a User-Agent from a variable is unchanged");
	}
	is($got->{'x-other'}, $plain->{'x-other'},
		"$name: properties other than IsCrawler are unchanged");
}

# A User-Agent that device detection finds to be a crawler's keeps its value
# when the request carries a signature that does not count.
my ($another) = grep { $_->{name} eq 'another-tag' } @$corpus;
my $crawlerPlain = request($crawler, {});
is($crawlerPlain->{'x-ua'}, $t_lite ? 'NoMatch' : 'True',
	'a crawler\'s User-Agent with no signature reads IsCrawler as device detection gives it');
my $crawlerOther = request($crawler, $another->{headers});
is($crawlerOther->{'x-ua'}, $crawlerPlain->{'x-ua'},
	'a crawler\'s User-Agent with a signature tagged other is unchanged');

# A request after a signed one, on the same connection's worker, is not
# changed by it.
my ($verified) = grep { $_->{name} eq 'outcome-verified' } @$corpus;
request($desktopChrome, $verified->{headers});
my $after = request($desktopChrome, {});
is($after->{'x-ua'}, $plain->{'x-ua'},
	'a request after a signed one reads IsCrawler as device detection gives it');

# The signature is the request's, so it counts in a match of a User-Agent
# from a variable even where that User-Agent is not the header's.
my $iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 7_1 like Mac OS X) AppleWebKit/537.51.2 (KHTML, like Gecko) Version/7.0 Mobile/11D167 Safari/9537.53';
my $otherUa = http(<<EOF);
HEAD /wba?ua=@{[escape($iphone)]} HTTP/1.1
Host: localhost
Connection: close
User-Agent: $desktopChrome
Signature: $verified->{headers}->{'Signature'}
Signature-Input: $verified->{headers}->{'Signature-Input'}

EOF
my ($otherVar) = $otherUa =~ /^x-var: ([^\r\n]*)\r?$/mi;
is($otherVar, $signed,
	"a signed request matched on another User-Agent from a variable gives $signed");

# Only the request's own headers are read, so a signature given as query
# arguments does not count.
my $fromQuery = request($desktopChrome, {},
	'&signature=' . escape($verified->{headers}->{'Signature'}) .
	'&signature-input=' . escape($verified->{headers}->{'Signature-Input'}));
is($fromQuery->{'x-ua'}, $plain->{'x-ua'},
	'a signature in query arguments leaves IsCrawler unchanged');

###############################################################################
