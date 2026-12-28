#!/usr/bin/perl

# Tests the Web Bot Auth settings, and the configurations that name only
# properties the signature headers can give. Each setting is for the whole
# http block, so each group of tests starts NGINX with its own configuration.

###############################################################################

use warnings;
use strict;
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib 'nginx-tests/lib';
use Test::Nginx;
use POSIX qw/ WNOHANG /;

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

# The start that names only AgentSignature loads every property of the data
# file. In a build with the sanitizers that can take longer than the five
# seconds Test::Nginx waits for the pid file.
{
	no warnings 'redefine';
	*Test::Nginx::waitforfile = sub ($;$) {
		my ($self, $file, $pid) = @_;
		my $exited;

		for (1 .. 1200) {
			return 1 if -e $file;
			return 0 if $exited;
			$exited = waitpid($pid, WNOHANG) != 0 if $pid;
			select undef, undef, undef, 0.1;
		}

		return undef;
	};
}

my $periodMessage = 'must be no longer than 365 days';

# Settings NGINX refuses, and what it says.
my @refused = (
	['51D_web_bot_auth_clock_skew 366d;',
		qr/"51D_web_bot_auth_clock_skew" directive $periodMessage/],
	['51D_web_bot_auth_max_lifetime 8761h;',
		qr/"51D_web_bot_auth_max_lifetime" directive $periodMessage/],
	['51D_web_bot_auth_clock_skew -1;',
		qr/"51D_web_bot_auth_clock_skew" directive invalid value/],
	['51D_web_bot_auth_max_lifetime soon;',
		qr/"51D_web_bot_auth_max_lifetime" directive invalid value/],
	['51D_web_bot_auth_older_signature_agent maybe;',
		qr/invalid value "maybe" in "51D_web_bot_auth_older_signature_agent" directive, it must be "on" or "off"/],
	['51D_web_bot_auth_clock_skew 1m; 51D_web_bot_auth_clock_skew 2m;',
		qr/"51D_web_bot_auth_clock_skew" directive is duplicate/],
	['51D_web_bot_auth_max_lifetime;',
		qr/invalid number of arguments in "51D_web_bot_auth_max_lifetime"/],
	['server { 51D_web_bot_auth_clock_skew 1m; }',
		qr/"51D_web_bot_auth_clock_skew" directive is not allowed here/],
	['server { location / { 51D_web_bot_auth_max_lifetime 1h; } }',
		qr/"51D_web_bot_auth_max_lifetime" directive is not allowed here/],
);

my $PASSES = 'Unverified,DirectoryUnavailable';
my $older = '"https://signature-agent.example"';

# The time is relative to the test's own, with room for a slow machine.
# Each has its settings, then what each request gives, as the seconds from
# now to created and to expires, and a Signature-Agent header if not the
# default.
my @used = (
	['', [
		[-300, 300, $PASSES],
		[-300, -30, $PASSES],
		[-300, -90, 'Invalid,Expired'],
		[30, 300, $PASSES],
		[120, 300, 'Invalid,NotYetValid'],
		[-40000000, 40000000, $PASSES],
		[-300, 300, $PASSES, $older],
	]],
	['51D_web_bot_auth_clock_skew 0;', [
		[-300, -10, 'Invalid,Expired'],
		[60, 300, 'Invalid,NotYetValid'],
		[-10, 300, $PASSES],
	]],
	['51D_web_bot_auth_clock_skew 365d; 51D_web_bot_auth_max_lifetime 1h;', [
		[-31000000, -30999000, $PASSES],
		[-1800, 1800, $PASSES],
		[-1800, 1801, 'Invalid,Expired'],
	]],
	['51D_web_bot_auth_max_lifetime 365d;', [
		[-10, 31535990, $PASSES],
		[-10, 31535991, 'Invalid,Expired'],
	]],
	['51D_web_bot_auth_older_signature_agent off;', [
		[-300, 300, 'Invalid,Malformed', $older],
		[-300, 300, $PASSES],
	]],
	['51D_web_bot_auth_older_signature_agent on;', [
		[-300, 300, $PASSES, $older],
	]],
);

# Configurations whose directives name only these properties. A data file with
# no IsCrawler starts with each of them. DeviceId describes the match, and is
# not a property of the data file.
my @only = (
	['IsCrawler', 'True'],
	['AgentSignature', 'Unverified'],
	['AgentSignatureReason,IsCrawler', 'DirectoryUnavailable,True'],
	['AgentSignature,DeviceId', qr/Unverified,[0-9-]+/],
	['IsCrawler,DeviceId', qr/True,[0-9-]+/],
);

# The properties the javascript directives refuse, in both directives.
my @text = map { "AgentSignature$_" } qw/Agent KeyId Algorithm Nonce/;
my @scripts = map {
	("51D_get_javascript_single $_", "51D_get_javascript_all $_")
} @text, lc $text[0];

my $n = 2 * @refused + 2 * @scripts + @only + 4;
$n += @{$_->[1]} foreach @used;

my $t = Test::Nginx->new()->has(qw/http/)->plan($n);
$t->write_file('wba', '');

###############################################################################

# Writes a configuration for the test object, with the settings, one directive
# for the properties, and any other directives for the same location.
sub configure {
	my ($t, $settings, $properties, $others) = @_;
	$others //= '';
	my $conf = <<'EOF';

daemon off;

%%TEST_GLOBALS%%
events {
}

http {
	%%TEST_GLOBALS_HTTP%%

	SETTINGS

	server {
		listen       127.0.0.1:8080;
		server_name  localhost;

		location /wba {
			51D_match_ua x-answer PROPERTIES;
			add_header x-answer $http_x_answer;
			OTHERS
		}
	}
}

EOF
	$conf =~ s/SETTINGS/$settings/;
	$conf =~ s/PROPERTIES/$properties/;
	$conf =~ s/OTHERS/$others/;
	$t->write_file_expand('nginx.conf', $conf);
}

# Sends a signed request, and returns the answer.
sub answer {
	my ($created, $expires, $agent) = @_;
	my $now = time();
	$created += $now;
	$expires += $now;
	my $covered = '"signature-agent"' . (defined $agent ? '' : ';key="agent1"');
	$agent //= 'agent1="https://signature-agent.example"';
	my $r = http(<<EOF);
HEAD /wba HTTP/1.1
Host: localhost
Connection: close
Signature: sig1=:AAAA:
Signature-Input: sig1=("\@authority" $covered);created=$created;expires=$expires;keyid="abc";tag="web-bot-auth"
Signature-Agent: $agent

EOF
	return $r =~ /^x-answer: ([^\r\n]*)/m ? $1 : undef;
}

# Checks that NGINX refuses the configuration just written, and why.
sub refused {
	my ($t, $directive, $message) = @_;
	my $directory = $t->testdir();
	# NGINX has -e from 1.19.5 on.
	my $log = $t->has_version('1.19.5') ? '-e error.log' : '';
	my $output = `"$ENV{TEST_NGINX_BINARY}" -t -p "$directory/" -c nginx.conf $log 2>&1`;
	isnt($? >> 8, 0, "$directive stops the configuration");
	like($output, $message, "$directive has a message");
	# NGINX leaves an empty pid file when it takes the configuration, and the
	# next start would read it.
	unlink("$directory/nginx.pid");
}

foreach my $case (@refused) {
	my ($settings, $message) = @$case;
	configure($t, $settings, 'AgentSignature');
	refused($t, $settings, $message);
}

# A name the data file doesn't have stops NGINX beside an AgentSignature
# property too, where no other property named is one of the data file's.
configure($t, '', 'AgentSignature,IsMobil');
refused($t, 'AgentSignature,IsMobil', qr/51Degrees .*propert/i);

# The javascript directives take no property whose value is free text.
foreach my $script (@scripts) {
	my ($directive, $property) = split(/ /, $script);
	configure($t, '', 'IsMobile', "$script;");
	refused($t, $script, qr/"$directive" directive does not take "$property", because its value is free text/);
}

# NGINX loads every property of the data file when the directives name none of
# them, and that takes seconds in a build with the sanitizers. These tests don't
# need them, so they also name one property of the data file.
foreach my $case (@used) {
	my ($settings, $requests) = @$case;
	configure($t, $settings, 'AgentSignature,AgentSignatureReason',
		'51D_match_ua x-ismobile IsMobile;');
	$t->run();
	foreach my $request (@$requests) {
		my ($created, $expires, $expected, $agent) = @$request;
		is(answer($created, $expires, $agent), $expected,
			($settings || 'no setting') . " created $created, expires " .
				$expires . (defined $agent ? ', older form' : ''));
	}
	$t->stop();
}

foreach my $case (@only) {
	my ($properties, $expected) = @$case;
	configure($t, '', $properties);
	$t->run();
	like(answer(-300, 300), qr/^$expected$/, "only $properties is named");
	$t->stop();
}

# A reload with another setting. The old worker answers until the new one does.
configure($t, '51D_web_bot_auth_clock_skew 1m;',
	'AgentSignature,AgentSignatureReason', '51D_match_ua x-ismobile IsMobile;');
$t->run();
is(answer(-300, -90), 'Invalid,Expired', 'the setting before a reload');
configure($t, '51D_web_bot_auth_clock_skew 5m;',
	'AgentSignature,AgentSignatureReason', '51D_match_ua x-ismobile IsMobile;');
kill 'HUP', $t->read_file('nginx.pid');
my $reloaded;
for (1 .. 600) {
	$reloaded = answer(-300, -90);
	last if defined $reloaded && $reloaded eq $PASSES;
	select undef, undef, undef, 0.1;
}
is($reloaded, $PASSES, 'the setting after a reload');

###############################################################################
