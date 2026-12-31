#!/usr/bin/perl
# Gives NGINX longer to start in NGINX's test library.
#
# The library waits 5 seconds for NGINX to write its pid file. NGINX writes it
# after it has loaded the data file, which the sanitizer build does slowly, and
# a slow GitHub runner has taken about 8 seconds over it. The wait is made
# 90 seconds, as long as the library waits for NGINX to stop. It still ends as
# soon as NGINX has started or has exited, so only a start that hangs takes
# longer to fail. The library's waits for other files keep their 5 seconds.
#
# Running this again changes nothing.

use strict;
use warnings;

my $file = shift or die "Usage: $0 <path to lib/Test/Nginx.pm>\n";

open my $in, '<', $file or die "Can't open $file: $!\n";
my $text = do { local $/; <$in> };
close $in;

my $new = 'for (1 .. ($pid ? 900 : 50)) {';

exit 0 if index($text, $new) >= 0;

if ($text !~ s/(sub waitforfile\(\$;\$\) \{(?:(?!\n\}).)*?)for \(1 \.\. 50\) \{/$1$new/s) {
	print "WARNING: the wait for NGINX's start in $file has changed, so it is left as it is\n";
	exit 0;
}

open my $out, '>', $file or die "Can't write $file: $!\n";
print $out $text;
close $out;
print "The wait for NGINX's start in $file is up to 90 seconds\n";
