#!/usr/bin/perl

# Tests what a request's Web Bot Auth headers alone decide, in every
# directive that gives a property. A request that carries a signature reads
# IsCrawler as True, and any other request reads it as device detection gave
# it. The AgentSignature properties say what the headers hold.
#
# A request carries a Web Bot Auth signature when it has both a Signature
# and a Signature-Input header, and a Signature-Input member that is an
# Inner List with the parameter tag="web-bot-auth", written as a String, has
# a label that is also a Signature member whose value is a Byte Sequence.
# That follows section 5.2 of draft-ietf-webbotauth-httpsig-protocol-01 and
# sections 2.3, 4.1, and 4.2 of RFC 9421. The module reads the headers. It
# does not verify the signature, and fetches no key directory.
#
# The cases are in web-bot-auth/corpus.json. Each gives the headers a request
# sends, with its method and target where the case needs its own. isCrawler
# says whether the request carries a signature, and headersAlone gives the
# AgentSignature properties, where null is a property with no value.
# Where a case has agentSignature, that is the outcome where the key directory
# is fetched and the signature is verified. directory says what that directory
# did, being to answer, to give an error, or to be held until the wait for it
# ended.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;
use lib 'lib';
use FiftyOneWebBotAuth qw(corpus header_lines header_text);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

# The free Lite data file has no IsCrawler property, so device detection
# gives NoMatch for it there, and False for a desktop browser with any other
# data file. A signature that counts makes it True with either, as the .NET
# Agent Signature Element does.
my $t_lite = scalar(@ARGV) == 0 || index($ARGV[0], "51Degrees-Lite") != -1;
my $signed = 'True';

my $corpus = corpus();

# The AgentSignature properties that a header can hold a value for.
my @properties = map { "AgentSignature$_" }
	('', qw/Reason Agent KeyId Algorithm Created Expires Nonce/);

# Every AgentSignature property, those above and those with no value here.
my @every = (@properties,
	map { "AgentSignature$_" } qw/Purpose Name ProductToken CardUrl/);

# Ten checks for each case, and those after the cases.
my $n = 10 * scalar(@$corpus) + 112;

my $t = Test::Nginx->new()->has(qw/http/)->plan($n)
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

	51D_match_ua x-main IsCrawler,AgentSignature;

	# The connection each request came on, which the debug log names too.
	log_format connection '$connection $request_uri';

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;
		access_log   %%TESTDIR%%/connection.log connection;

		51D_match_all x-server AgentSignatureReason,IsCrawler;

		location /wba {
			51D_match_ua x-ua IsCrawler;
			51D_match_ua_client_hints x-uach IsCrawler;
			51D_match_all x-all IsCrawler,IsMobile;
			51D_match_ua x-var IsCrawler $arg_ua;
			51D_match_all x-other IsMobile,BrowserName;
			51D_match_ua x-ua-wba AgentSignature,AgentSignatureReason;
			51D_match_ua_client_hints x-uach-wba AgentSignature,AgentSignatureReason;
			51D_match_all x-all-wba AgentSignature,AgentSignatureReason;
			51D_match_ua x-var-wba AgentSignature,AgentSignatureReason $arg_ua;
			51D_match_all x-agentsignature AgentSignature;
			51D_match_all x-agentsignaturereason AgentSignatureReason;
			51D_match_all x-agentsignatureagent AgentSignatureAgent;
			51D_match_all x-agentsignaturekeyid AgentSignatureKeyId;
			51D_match_all x-agentsignaturealgorithm AgentSignatureAlgorithm;
			51D_match_all x-agentsignaturecreated AgentSignatureCreated;
			51D_match_all x-agentsignatureexpires AgentSignatureExpires;
			51D_match_all x-agentsignaturenonce AgentSignatureNonce;
			51D_match_all x-never AgentSignaturePurpose,AgentSignatureName,AgentSignatureProductToken,AgentSignatureCardUrl;
			51D_match_all x-case agentsignature,AGENTSIGNATUREREASON;
			51D_match_all x-mixed AgentSignature,IsMobile,AgentSignatureNonce,AgentSignatureReason;
			add_header x-main $http_x_main;
			add_header x-server $http_x_server;
			add_header x-ua-wba $http_x_ua_wba;
			add_header x-uach-wba $http_x_uach_wba;
			add_header x-all-wba $http_x_all_wba;
			add_header x-var-wba $http_x_var_wba;
			add_header x-agentsignature $http_x_agentsignature;
			add_header x-agentsignaturereason $http_x_agentsignaturereason;
			add_header x-agentsignatureagent $http_x_agentsignatureagent;
			add_header x-agentsignaturekeyid $http_x_agentsignaturekeyid;
			add_header x-agentsignaturealgorithm $http_x_agentsignaturealgorithm;
			add_header x-agentsignaturecreated $http_x_agentsignaturecreated;
			add_header x-agentsignatureexpires $http_x_agentsignatureexpires;
			add_header x-agentsignaturenonce $http_x_agentsignaturenonce;
			add_header x-never $http_x_never;
			add_header x-case $http_x_case;
			add_header x-mixed $http_x_mixed;
			add_header x-ua $http_x_ua;
			add_header x-uach $http_x_uach;
			add_header x-all $http_x_all;
			add_header x-var $http_x_var;
			add_header x-other $http_x_other;
		}

		location /every {
			51D_match_ua x-every AgentSignature,AgentSignatureReason,AgentSignatureAgent,AgentSignatureKeyId,AgentSignatureAlgorithm,AgentSignatureCreated,AgentSignatureExpires,AgentSignatureNonce,AgentSignaturePurpose,AgentSignatureName,AgentSignatureProductToken,AgentSignatureCardUrl;
			add_header x-every $http_x_every;
		}

		location /room {
			51D_match_all x-first AgentSignatureNonce,AgentSignature,IsMobile,AgentSignatureReason;
			51D_match_all x-middle AgentSignature,AgentSignatureNonce,AgentSignatureReason,IsMobile;
			51D_match_all x-last IsMobile,AgentSignature,AgentSignatureReason,AgentSignatureNonce;
			51D_match_all x-twice AgentSignatureNonce,AgentSignatureNonce,AgentSignatureReason;
			add_header x-first $http_x_first;
			add_header x-middle $http_x_middle;
			add_header x-last $http_x_last;
			add_header x-twice $http_x_twice;
		}

		# A match and a javascript directive in one location read the
		# headers once.
		location /both {
			51D_match_ua x-both AgentSignature;
			51D_get_javascript_single AgentSignatureReason;
			add_header x-both $http_x_both;
		}

		# Every property that a query argument can give the value of. Each needs
		# the property that finds the value in the browser, which is why those
		# are named too.
		location /overrides {
			51D_match_all x-scripts ScreenPixelsWidthJavaScript,ScreenPixelsHeightJavaScript,PixelRatioJavascript,HasWebDriverJavaScript,IsVerifiediPhoneJavaScript,IsVisibleJavaScript,ThirdPartyCookiesEnabledJavaScript;
			51D_match_all x-overrides ScreenPixelsWidth,ScreenPixelsHeight,PixelRatio,HasWebDriver,IsVerifiediPhone,IsVisible,ThirdPartyCookiesEnabled,IsCrawler;
			add_header x-overrides $http_x_overrides;
		}

		# Any path under this one gives the same file, so NGINX changes the
		# path of the request after it arrives.
		location /long {
			51D_match_ua x-ua-wba AgentSignature,AgentSignatureReason;
			add_header x-ua-wba $http_x_ua_wba;
			try_files /wba =404;
		}

		# NGINX replaces the path and drops the query before the match in
		# /moved-to. The error page also makes the method GET. A match
		# directive has no such case, because it matches in the first location
		# a request reaches.
		location /moved {
			rewrite ^ /moved-to? last;
		}
		location /refused {
			error_page 403 =200 /moved-to?;
			return 403;
		}
		location = /moved-to {
			51D_get_javascript_single AgentSignatureReason;
		}

		# The match is made for a subrequest, which has its own path and query.
		location /page {
			ssi on;
			ssi_types *;
			try_files /page =404;
		}
		location = /included {
			51D_get_javascript_single AgentSignatureReason;
		}

		# The match is made for the body, after NGINX has replaced the path,
		# and the method where it is not GET or HEAD.
		location /js-single {
			51D_get_javascript_single AgentSignatureReason;
		}
		location /js-all {
			51D_get_javascript_all AgentSignatureReason;
		}
		location /js-purpose {
			51D_get_javascript_all AgentSignaturePurpose;
		}
	}
}

EOF

$t->write_file('wba', '');
$t->write_file('every', '');
$t->write_file('js-single', '');
$t->write_file('js-all', '');
$t->write_file('js-purpose', '');
$t->write_file('room', '');
$t->write_file('both', '');
$t->write_file('overrides', '');
$t->write_file('moved-to', '');
$t->write_file('page', 'reason=<!--# include virtual="/included?a=b" -->;');
$t->write_file('included', '');
$t->run();

###############################################################################

my $desktopChrome = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';
my $crawler = 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)';

sub escape {
	my ($value) = @_;
	$value =~ s/([^A-Za-z0-9\-._~])/sprintf("%%%02X", ord($1))/ge;
	return $value;
}

# Sends a request with the User-Agent, also given as the ua argument, the
# header lines of the case, and any more query arguments, and returns the
# values of the headers the location sets. A case can give the method and the
# target of the request. There is no User-Agent header where it is undefined.
sub request {
	my ($ua, $case, $arguments) = @_;
	my $lines = join('', map { "$_->[0]: $_->[1]\n" } header_lines($case));
	$lines .= "User-Agent: $ua\n" if defined $ua;
	my $method = $case->{method} // 'HEAD';
	my $uri = $case->{target} //
		'/wba?ua=' . escape($ua // '') . ($arguments // '');
	return values_of(http(<<EOF));
$method $uri HTTP/1.1
Host: localhost
Connection: close
$lines
EOF
}

# The values of the headers a response has whose names start with x-.
sub values_of {
	my ($r) = @_;
	my %values;
	$values{lc $1} = $2 while $r =~ /^(x-[^:\r\n]*): ([^\r\n]*)\r?$/mgi;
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
	my $got = request($desktopChrome, $case);
	if ($case->{isCrawler}) {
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

	my $outcome = join(',', @{$case->{headersAlone}}{@properties[0, 1]});
	is($got->{'x-ua-wba'}, $outcome, "$name: 51D_match_ua gives $outcome");
	is($got->{'x-uach-wba'}, $outcome,
		"$name: 51D_match_ua_client_hints gives $outcome");
	is($got->{'x-all-wba'}, $outcome, "$name: 51D_match_all gives $outcome");
	is($got->{'x-var-wba'}, $outcome,
		"$name: 51D_match_ua with a User-Agent from a variable gives $outcome");
	my @named = grep { exists $case->{headersAlone}->{$_} } @properties;
	is_deeply(
		{ map { $_ => $got->{lc "x-$_"} } @named },
		{ map { $_ => header_text($case->{headersAlone}->{$_}) } @named },
		"$name: each AgentSignature property on its own");
}

# A User-Agent that device detection finds to be a crawler's keeps its value
# when the request carries a signature that does not count.
my ($another) = grep { $_->{name} eq 'another-tag' } @$corpus;
my $crawlerPlain = request($crawler, {});
is($crawlerPlain->{'x-ua'}, $t_lite ? 'NoMatch' : 'True',
	'a crawler\'s User-Agent with no signature reads IsCrawler as device detection gives it');
my $crawlerOther = request($crawler, $another);
is($crawlerOther->{'x-ua'}, $crawlerPlain->{'x-ua'},
	'a crawler\'s User-Agent with a signature tagged other is unchanged');

# A request after a signed one, on the same connection's worker, is not
# changed by it.
my ($verified) = grep { $_->{name} eq 'outcome-verified' } @$corpus;
my $signedValues = request($desktopChrome, $verified);
my $after = request($desktopChrome, {});
is($after->{'x-ua'}, $plain->{'x-ua'},
	'a request after a signed one reads IsCrawler as device detection gives it');
is($after->{'x-ua-wba'}, 'Absent,NoSignature',
	'a request after a signed one has no signature of its own');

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

# Directives at http and server level, whose headers a location reads.
is($signedValues->{'x-main'}, "$signed,Unverified",
	'a directive at http level gives both answers for a signed request');
is($signedValues->{'x-server'}, "DirectoryUnavailable,$signed",
	'a directive at server level gives both answers for a signed request');
is($plain->{'x-main'}, "$plain->{'x-ua'},Absent",
	'a directive at http level gives both answers for an unsigned request');
is($plain->{'x-server'}, "NoSignature,$plain->{'x-ua'}",
	'a directive at server level gives both answers for an unsigned request');

is($signedValues->{'x-case'}, 'Unverified,DirectoryUnavailable',
	'an AgentSignature property is found without regard to case');
is($signedValues->{'x-never'}, 'NoMatch,NoMatch,NoMatch,NoMatch',
	'the purpose and the agent card properties have no value');
is($signedValues->{'x-mixed'},
	"Unverified,$ismobile,NoMatch,DirectoryUnavailable",
	'AgentSignature properties keep their place among others');
is($plain->{'x-mixed'}, "Absent,$ismobile,NoMatch,NoSignature",
	'AgentSignature properties keep their place for an unsigned request');

# An unsigned request that asks for every AgentSignature property. This is
# the only request for them all, so what the debug log says below is about it.
is(request($desktopChrome, { target => '/every' })->{'x-every'},
	join(',', 'Absent', 'NoSignature', ('NoMatch') x (@every - 2)),
	'an unsigned request has only an outcome and a reason');

# A request with no User-Agent.
my $noUaPlain = request(undef, {});
my $noUa = request(undef, $verified);
foreach my $name (qw/x-ua x-uach x-var/) {
	is($noUa->{$name}, $signed,
		"a signed request with no User-Agent gives $signed in $name");
}
foreach my $name (qw/x-ua-wba x-uach-wba x-all-wba x-var-wba/) {
	is($noUa->{$name}, 'Unverified,DirectoryUnavailable',
		"a signed request with no User-Agent gives its outcome in $name");
	is($noUaPlain->{$name}, 'Absent,NoSignature',
		"an unsigned request with no User-Agent gives Absent in $name");
}

# A request with no Host, which only HTTP/1.0 allows.
my $signature = join('', map { "$_->[0]: $_->[1]\n" } header_lines($verified));
my $noHost = values_of(http("HEAD /wba HTTP/1.0\n$signature\n"));
is($noHost->{'x-ua-wba'}, 'Unverified,ComponentUnavailable',
	'a signature that covers @authority needs the Host header');

# The path and the query are counted as the request line has them. Each has
# 22,000 escaped letters, so it is longer than the largest signature base only
# where the escapes are left in.
my $input = 'sig1=("@authority" "%s" "signature-agent";key="agent1");' .
	'created=1735689600;expires=4889289600;keyid="abc";tag="web-bot-auth"';
my $escaped = '%61' x 22000;
foreach my $part (['@path', "/long/$escaped"], ['@query', "/long?$escaped"]) {
	my %headers = %{$verified->{headers}};
	$headers{'Signature-Input'} = sprintf($input, $part->[0]);
	is(request(undef, { headers => \%headers, target => $part->[1] })
			->{'x-ua-wba'},
		'Unverified,BaseTooLarge', "$part->[0] is the text as it arrived");
	is(request(undef, { headers => \%headers, target => '/long/%61?%61' })
			->{'x-ua-wba'},
		'Unverified,DirectoryUnavailable', "$part->[0] of ordinary length");
}

# The path is also that of the request line where NGINX replaces it for a
# rewrite, an error page, or a subrequest. A method of 66,000 letters is as
# long as the escaped path and query.
sub reason {
	my ($method, $target, $covered) = @_;
	my %headers = %{$verified->{headers}};
	$headers{'Signature-Input'} = sprintf($input, $covered);
	my $lines = join('',
		map { "$_->[0]: $_->[1]\n" } header_lines({ headers => \%headers }));
	my $r = http("$method $target HTTP/1.0\nHost: localhost\n$lines\n");
	return $r =~ /\r\n\r\n(?:reason=)?(\w+);?$/ ? $1 : undef;
}
foreach my $path (qw/moved refused page/) {
	is(reason('GET', "/$path/$escaped", '@path'), 'BaseTooLarge',
		"\@path is the text as it arrived in /$path");
	is(reason('GET', "/$path?a=b", '@path" "@query" "@method'),
		'DirectoryUnavailable',
		"the request line of ordinary length in /$path");
}
# The headers are read again after an error page, when NGINX has also replaced
# the query and the method.
is(reason('GET', "/refused?$escaped", '@query'), 'BaseTooLarge',
	'@query is the text as it arrived in /refused');
is(reason('A' x 66000, '/refused', '@method'), 'BaseTooLarge',
	'@method is the text as it arrived in /refused');

# A value is given whole, however long it is, and so is every other value of
# its directive. The lengths are around the 20,000 bytes a worker has for a
# directive's values, and well over them.
my %longNonce = %{$verified->{headers}};
foreach my $length (19940 .. 20001, 45000) {
	my $nonce = 'n' x $length;
	$longNonce{'Signature-Input'} = sprintf($input, '@path') .
		";nonce=\"$nonce\"";
	my $got = request($desktopChrome,
		{ headers => \%longNonce, target => '/room' });
	is_deeply(
		[@$got{qw/x-first x-middle x-last x-twice/}],
		["$nonce,Unverified,$ismobile,DirectoryUnavailable",
			"Unverified,$nonce,DirectoryUnavailable,$ismobile",
			"$ismobile,Unverified,DirectoryUnavailable,$nonce",
			"$nonce,$nonce,DirectoryUnavailable"],
		"a value of $length characters first, in the middle, last, and twice");
}
is(request($desktopChrome, $verified)->{'x-mixed'},
	"Unverified,$ismobile,NoMatch,DirectoryUnavailable",
	'the request after a long value has its own');

my $both = http("GET /both HTTP/1.0\nHost: localhost\n$signature\n");
like($both, qr/^x-both: Unverified(?=\r).*\r\n\r\nDirectoryUnavailable$/ms,
	'a match and a javascript directive in one location');

# IsCrawler has room beside every value the request itself gives.
my $overrides = request(undef, { %$verified, target => '/overrides?' .
	join('&', map { "51D_$_=" . ($_ =~ /Pixel/ ? 7 : 'True') } qw/
		ScreenPixelsWidth ScreenPixelsHeight PixelRatio HasWebDriver
		IsVerifiediPhone IsVisible ThirdPartyCookiesEnabled
		JavascriptGetHighEntropyValues/) });
like($overrides->{'x-overrides'}, qr/,True$/,
	'a signed request that gives other values too');

# The JavaScript directives give an AgentSignature property as they give any
# other, with a comment where it has no value.
foreach my $path (qw/js-single js-all/) {
	like(http("GET /$path HTTP/1.0\nHost: localhost\n$signature\n"),
		qr/\r\n\r\nDirectoryUnavailable$/, "/$path gives the reason");
}
like(http("GET /js-purpose HTTP/1.0\nHost: localhost\n$signature\n"),
	qr!\r\n\r\n/\* 51Degrees Javascript not available\. \*/$!,
	'a property with no value gives a comment as the body');

$t->stop();
SKIP: {
	my $log = $t->read_file('error.log');
	skip 'NGINX was built without its debug log', 3 if $log !~ / \[debug\] /;

	like($log,
		qr/51Degrees AgentSignatureNonce has no value: The signature did not carry this information/,
		'the debug log says why a property has no value');

	# What a connection asked for is taken from the access log, because an NGINX
	# built without --with-debug writes no debug messages of its own and the
	# module still can.
	my %path = $t->read_file('connection.log') =~ m!^(\d+) (/[^?\s]*)!mg;

	# Each property with no value has a message on the connection that asked
	# for every property. There are none to compare unless exactly one did.
	my @asked = grep { $path{$_} eq '/every' } keys %path;
	my $connection = @asked == 1 ? $asked[0] : undef;
	diag(scalar(@asked) . ' connections asked for /every, not 1')
		if !defined $connection;
	my %messages;
	$messages{$1} = $2 while defined $connection && $log =~
		/\*$connection 51Degrees (\w+) has no value: ([^\r\n]+)/g;
	my %expected =
		map { $_ => 'No signature headers were present in the request' }
		@every[2 .. $#every];
	$expected{AgentSignaturePurpose} =
		'The signature was not verified so the directory was not read';
	$expected{"AgentSignature$_"} = 'No agent card available'
		foreach qw/Name ProductToken CardUrl/;
	is_deeply(\%messages, \%expected,
		'the debug log says why an unsigned request has no values');

	# The headers are read once for a request, however many directives and
	# properties need them, and once more after an error page, because NGINX
	# clears the contexts of modules there. Only /refused has an error page.
	# The number after the process is the connection.
	my %reads;
	$reads{$1}++ while
		$log =~ /\*(\d+) 51Degrees read the signature headers/g;
	my @more = grep {
		$reads{$_} > (($path{$_} // '') =~ m!^/refused! ? 2 : 1)
	} keys %reads;
	ok(%reads && !@more, 'the signature headers of a request are read once');
}

###############################################################################
