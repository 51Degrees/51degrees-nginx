package FiftyOneTls;

# What the tests over TLS, HTTP/2, and HTTP/3 share, being a certificate made
# for the run, and a request whose signature base has a chosen length.
#
# The module reads the headers and verifies no signature, so the scheme and
# the host of a request show in its answer only through the length of the
# signature base. A base of 65,536 bytes is read and one byte more is
# BaseTooLarge. The base below holds the scheme twice and the host once, so a
# request that is just at the limit with the right ones is over or under it
# with any others of another length.

use warnings;
use strict;

use Exporter qw(import);

our @EXPORT_OK = qw(signed_request write_certificate $limit);

# The most bytes a signature base has.
our $limit = 65536;

my $agent = '"https://signature-agent.example"';
my $parameters = '("@scheme" "@target-uri" "signature-agent";key="agent1");' .
	'created=1735689600;expires=4889289600;keyid="abc";tag="web-bot-auth"';

# Returns a case as the corpus has them, whose signature base (RFC 9421
# section 2.5) has the length given where the request has the scheme and
# authority given. The query of its target makes up the length.
sub signed_request {
	my ($scheme, $authority, $length) = @_;
	my $target = '/wba?';
	my $base = "\"\@scheme\": $scheme\n" .
		"\"\@target-uri\": $scheme://$authority$target\n" .
		"\"signature-agent\";key=\"agent1\": $agent\n" .
		"\"\@signature-params\": $parameters";
	return {
		target => $target . 'a' x ($length - length($base)),
		headers => {
			'Signature' => 'sig1=:YWJj:',
			'Signature-Input' => "sig1=$parameters",
			'Signature-Agent' => "agent1=$agent",
		},
	};
}

# Makes a certificate signed with its own key in the folder of the test, which
# is removed when the test ends.
sub write_certificate {
	my ($t) = @_;
	my $d = $t->testdir();
	$t->write_file('openssl.conf', <<EOF);
[ req ]
default_bits = 2048
encrypt_key = no
distinguished_name = req_distinguished_name
[ req_distinguished_name ]
EOF
	system("openssl req -x509 -new -config $d/openssl.conf " .
		"-subj /CN=localhost/ -out $d/localhost.crt " .
		"-keyout $d/localhost.key >>$d/openssl.out 2>&1") == 0
		or die "Can't create a certificate: $!\n";
}

1;
