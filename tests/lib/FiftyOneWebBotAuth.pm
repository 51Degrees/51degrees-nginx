package FiftyOneWebBotAuth;

# The Web Bot Auth cases of web-bot-auth/corpus.json, and what a header holds
# for the values each one gives.
#
# A header value in the corpus can hold {now+N} or {now-N}, which is the
# current time in seconds since the start of 1970 with N added or taken away,
# and {c*N}, which is the character c repeated N times. So a case about the
# time gives the same answer whenever it runs.

use warnings;
use strict;

use Exporter qw(import);
use FindBin;
use JSON::PP;

our @EXPORT_OK = qw(corpus header_lines header_text);

# Returns the cases, each a hash.
sub corpus {
	my $path = "$FindBin::Bin/web-bot-auth/corpus.json";
	open(my $fh, '<:raw', $path) or die "Cannot read $path: $!";
	local $/;
	return decode_json(<$fh>);
}

# Returns the header lines of a case, in order of name, each a reference to
# its name and value.
sub header_lines {
	my ($case) = @_;
	my $now = time();
	my @lines;
	foreach my $name (sort keys %{$case->{headers}}) {
		my $value = $case->{headers}->{$name};
		foreach my $line (ref($value) eq 'ARRAY' ? @$value : ($value)) {
			my $text = $line;
			$text =~ s/\{now([+-]\d+)\}/$now + $1/ge;
			$text =~ s/\{(.)\*(\d+)\}/$1 x $2/ge;
			push @lines, [$name, $text];
		}
	}
	return @lines;
}

# Returns the text a match directive sets a header to for a value, which has a
# backslash before each quote and backslash, and is NoMatch for no value.
sub header_text {
	my ($value) = @_;
	return 'NoMatch' if !defined $value;
	$value =~ s/(["\\])/\\$1/g;
	return $value;
}

1;
