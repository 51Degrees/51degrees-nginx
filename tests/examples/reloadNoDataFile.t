#!/usr/bin/perl

# Tests a reload of the device detection module onto a configuration with no
# data file. The master keeps running and its new workers answer without
# device detection. A reload back onto a configuration with the data file
# gives device detection again. A reload NGINX rejects leaves the master and
# the data set in use as they were, and the master then quits cleanly.

###############################################################################

use warnings;
use strict;
use File::Temp qw/ tempdir /;
use IO::Socket::INET;
use POSIX qw(WNOHANG);
use Test::More;

BEGIN { use FindBin; chdir($FindBin::Bin); }

use lib '../lib';
use FiftyOneBuild qw(build_path static_build);
use FiftyOneDataFiles qw(hash_file_path);

###############################################################################

select STDERR; $| = 1;
select STDOUT; $| = 1;

my $nginx = $ENV{TEST_NGINX_BINARY};
if (static_build() && `"$nginx" -V 2>&1` !~ /51Degrees_hash_module/) {
	plan(skip_all => 'The device detection module is not linked.');
}
if (!-d '/proc/self') {
	plan(skip_all => 'The state of the master is read from /proc.');
}

my $file = hash_file_path();
my $loadModule = static_build() ? '' :
	'load_module ' . build_path() . 'modules/ngx_http_51D_module.so;';
my $dir = tempdir('nginx-reload-XXXXXXXXXX', TMPDIR => 1, CLEANUP => 1);
my $port = 8100;
my $startSeconds = 300;
my $userAgent = 'Mozilla/5.0 (iPhone; CPU iPhone OS 7_1 like Mac OS X) ' .
	'AppleWebKit/537.51.2 (KHTML, like Gecko) Version/7.0 Mobile/11D167 ' .
	'Safari/9537.53';

mkdir "$dir/html" or die "Can't create $dir/html: $!";
open my $page, '>', "$dir/html/device" or die "Can't create the page: $!";
close $page;

sub read_text {
	my ($path) = @_;
	open my $fh, '<', $path or return '';
	local $/;
	return scalar <$fh>;
}

# Writes the configuration. With $noFile set it has no data file and no
# match. With $extraPort set a second server listens on that port.
sub write_conf {
	my ($noFile, $extraPort) = @_;
	my $fileLine = $noFile ? '' : "51D_file_path $file;";
	my $matchLine = $noFile ? '' : '51D_match_ua x-mobile IsMobile;';
	my $extraServer = $extraPort ?
		"server { listen 127.0.0.1:$extraPort; }" : '';
	open my $conf, '>', "$dir/nginx.conf" or die "Can't open nginx.conf: $!";
	print $conf <<EOF;
$loadModule
daemon off;
master_process on;
worker_processes 1;
pid $dir/nginx.pid;
error_log $dir/nginx.log notice;
events {
}
http {
	access_log off;
	$fileLine
	server {
		listen 127.0.0.1:$port;
		root $dir/html;
		location /device {
			$matchLine
			add_header x-mobile \$http_x_mobile;
		}
	}
	$extraServer
}
EOF
	close $conf or die "Can't close nginx.conf: $!";
}

# Runs NGINX with the arguments given, and returns its exit code and output.
sub control {
	my (@args) = @_;
	my $output = `timeout $startSeconds "$nginx" -p "$dir/" -c "$dir/nginx.conf" -e "$dir/nginx.log" @args 2>&1`;
	return ($? >> 8, $output);
}

# Runs the check once a second until it gives a true value or the seconds
# pass, and returns what it gave last.
sub wait_for {
	my ($seconds, $check) = @_;
	my $result = '';
	for (1 .. $seconds) {
		$result = $check->();
		last if $result;
		sleep 1;
	}
	return $result;
}

# Returns the response, or an empty string when there is none.
sub fetch {
	my $socket = IO::Socket::INET->new(
		PeerAddr => "127.0.0.1:$port", Timeout => 10) or return '';
	print $socket "GET /device HTTP/1.0\r\nHost: localhost\r\n" .
		"User-Agent: $userAgent\r\n\r\n";
	local $/;
	my $response = <$socket> // '';
	close $socket;
	return $response;
}

sub answered {
	return fetch() =~ /^x-mobile: True\r?$/mi ? 1 : 0;
}

sub alive {
	my ($pid) = @_;
	return read_text("/proc/$pid/stat") =~ /^\d+ \(.*\) [^Z]/ ? 1 : 0;
}

# The pids of the workers the master has started, from its log.
sub worker_pids {
	return read_text("$dir/nginx.log") =~ /start worker process (\d+)/g;
}

# Sends a reload, then waits until the master has started new workers and
# every worker it started before has gone, so that only the new
# configuration answers and the master has finished with the signal before
# the next one is sent. Returns whether that happened in time.
sub reload_and_wait {
	my %before = map { $_ => 1 } worker_pids();
	control('-s', 'reload');
	return wait_for($startSeconds, sub {
		my @new = grep { !$before{$_} } worker_pids();
		return @new && !grep { alive($_) } keys %before;
	});
}

plan(tests => 10);

# The master runs in the foreground as this test's child, so its exit status
# can be read when it quits.
write_conf(0);
my $master = fork();
die "Can't fork: $!" unless defined $master;
if ($master == 0) {
	open STDOUT, '>>', "$dir/nginx.out";
	open STDERR, '>&', \*STDOUT;
	exec($nginx, '-p', "$dir/", '-c', "$dir/nginx.conf", '-e',
		"$dir/nginx.log") or exit 127;
}
ok(wait_for($startSeconds, \&answered),
	'With a data file: the device is detected')
	or diag(read_text("$dir/nginx.out") . read_text("$dir/nginx.log"));

write_conf(1);
my $reloaded = reload_and_wait();
my $response = fetch();
ok($reloaded && $response =~ /^HTTP\/1\.\d 200/ &&
	$response !~ /^x-mobile: \S/mi,
	'No data file: the new workers answer without device detection')
	or diag(read_text("$dir/nginx.log"));
ok(alive($master), 'No data file: the master keeps running')
	or diag(read_text("$dir/nginx.log"));
unlike(read_text("$dir/nginx.log"), qr/\[(emerg|alert|crit)\]/,
	'No data file: nothing serious is logged');

write_conf(0);
ok(reload_and_wait() && answered(),
	'With the data file again: the device is detected')
	or diag(read_text("$dir/nginx.log"));
ok(alive($master), 'With the data file again: the same master');

# A port another socket holds makes NGINX reject the configuration after the
# module has read it. NGINX tries the port again for a few seconds, so the
# port is held until NGINX has given up.
my $held = IO::Socket::INET->new(
	LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1)
	or die "Can't hold a port: $!";
my $heldPort = $held->sockport();
write_conf(0, $heldPort);
control('-s', 'reload');
ok(wait_for(60, sub {
	my $log = read_text("$dir/nginx.log");
	return $log =~ /127\.0\.0\.1:$heldPort failed/ &&
		$log =~ /still could not bind\(\)/;
}), 'A rejected reload: NGINX gives the reason')
	or diag(read_text("$dir/nginx.log"));
ok(alive($master) && answered(),
	'A rejected reload: the master and the data set in use carry on')
	or diag(read_text("$dir/nginx.log"));
close $held;

control('-s', 'quit');
my $status = wait_for(60, sub {
	return waitpid($master, WNOHANG) == $master ? [$?] : 0;
});
if (!$status) {
	kill('KILL', $master);
	waitpid($master, 0);
}
ok($status && $status->[0] == 0, 'The master quits cleanly')
	or diag(($status ? "Exit status $status->[0]. " : 'Still running. ') .
		read_text("$dir/nginx.out") . read_text("$dir/nginx.log"));
unlike(read_text("$dir/nginx.log"),
	qr/ERROR: (Address|Leak)Sanitizer|runtime error/,
	'No memory error');
