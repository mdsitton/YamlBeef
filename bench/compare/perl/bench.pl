#!/usr/bin/perl
# Perl YAML benchmark: perl bench.pl <mode> <input> <min-samples>   (perl bench.pl <impl>-suite <listfile>)
# A mode is <impl>-<track>:
#   yamlxs          YAML::XS (YAML-LibYAML v0.910.0, over the copy of LibYAML 0.2.5 it bundles):
#                   native = Load (every document) into hashes, arrays and scalars (plain numbers get
#                   numeric flags, true/false Perl's builtin booleans), emit = Dump, roundtrip,
#                   suite = Load (no event API). Takes and returns UTF-8 bytes.
#   yamlpp          YAML::PP v0.41.0 (pure Perl; its default YAML 1.2 Core schema): events =
#                   YAML::PP::Parser with a receiver callback (every event's hash built, nothing kept),
#                   native = load_string, emit = dump_string, roundtrip, suite = the parser's events
#                   (YAML::PP::Common::event_to_test_suite). Takes and returns characters: the input is
#                   decoded from UTF-8 outside the timing.
#   yamlpp-libyaml  YAML::PP::LibYAML 0.005: YAML::PP's constructor and representer over LibYAML's parser
#                   and emitter (YAML::LibYAML::API v0.14.0, bundling LibYAML 0.2.5): native, emit,
#                   roundtrip.
# All built by ../build.sh perl into perl/local. A .batch input is many YAML streams separated by NUL
# bytes, split before timing; one operation processes every stream once. Prints the check line (see
# ../reference.py) first; exits 1 on a parse error, 3 (n/a) for a mode an implementation lacks (no tree
# or typed track in Perl). Timings follow the shared rule (see measure and ../run.sh), timed with
# Time::HiRes's CLOCK_MONOTONIC. MB/s is of the input, except emit: of the emitted text (UTF-8 bytes).
use strict;
use warnings;
no warnings 'recursion';
no warnings 'experimental::builtin';
use B ();
use Encode ();
use FindBin ();
use lib "$FindBin::Bin/local/lib/perl5";
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

sub now_ns { return clock_gettime(CLOCK_MONOTONIC) * 1e9 }

sub measure {
	my ($min_samples, $op) = @_;
	my $warm = now_ns();
	do { $op->() } while (now_ns() - $warm < 1e9);
	my $start = now_ns();
	my @samples;
	while (1) {
		my $t0 = now_ns();
		$op->();
		push @samples, now_ns() - $t0;
		my @sorted = sort { $a <=> $b } @samples;
		my $n = @sorted;
		my $median = $n % 2 ? $sorted[$n >> 1] : ($sorted[$n / 2 - 1] + $sorted[$n / 2]) / 2;
		if ($n >= $min_samples) {
			my $within = grep { $_ >= $median * 0.9 && $_ <= $median * 1.1 } @samples;
			return ($median, $n, 1) if $within >= 0.6 * $n;
		}
		return ($median, $n, 0) if $n >= 1000 || now_ns() - $start >= 10e9;
	}
}

my %NULLS = map { $_ => 1 } ('', '~', 'null', 'Null', 'NULL');

# ---- check-value: docs maps seqs keys strings numbers trues falses nulls others chars, then the numsum
# as two 32-bit halves (summed separately so nothing overflows; combined modulo 2^64 when printed)
my @c = (0) x 13;

sub add_number {
	my $u = unpack('Q<', pack('d<', $_[0] + 0.0));
	$c[11] += $u & 0xFFFFFFFF;
	$c[12] += $u >> 32;
}

sub walk {
	my ($v) = @_;
	if (!defined $v) {
		$c[8]++;
	} elsif (ref $v eq 'HASH') {
		$c[1]++;
		$c[3] += keys %$v;
		walk($_) for values %$v;
	} elsif (ref $v eq 'ARRAY') {
		$c[2]++;
		walk($_) for @$v;
	} elsif (ref $v) { # a boolean object (JSON::PP::Boolean, boolean) or another blessed value
		if (ref($v) =~ /Boolean|^boolean$/) { $v ? $c[6]++ : $c[7]++ } else { $c[9]++ }
	} elsif (builtin::is_bool($v)) {
		$v ? $c[6]++ : $c[7]++;
	} elsif (B::svref_2object(\$v)->FLAGS & (B::SVf_IOK | B::SVf_NOK)) {
		$c[5]++;
		add_number($v);
	} else {
		$c[4]++;
		$c[10] += length $v;
	}
}

sub value_line {
	my ($docs) = @_;
	@c = (0) x 13;
	$c[0] = @$docs;
	walk($_) for @$docs;
	my $lo = $c[11] & 0xFFFFFFFF;
	my $hi = ($c[12] + ($c[11] >> 32)) & 0xFFFFFFFF;
	return sprintf "check-value: %s %08x%08x", join(' ', @c[0 .. 10]), $hi, $lo;
}

# ---- events (YAML::PP::Parser) ----
sub pp_parser {
	my ($receiver) = @_;
	require YAML::PP::Parser;
	return YAML::PP::Parser->new(receiver => $receiver);
}

sub events_line {
	my ($texts) = @_;
	require YAML::PP::Common;
	my @e = (0) x 7; # docs maps seqs scalars aliases nulls chars
	my $parser = pp_parser(sub {
		my (undef, undef, $info) = @_;
		my $name = $info->{name};
		if ($name eq 'document_start_event') { $e[0]++ }
		elsif ($name eq 'mapping_start_event') { $e[1]++ }
		elsif ($name eq 'sequence_start_event') { $e[2]++ }
		elsif ($name eq 'alias_event') { $e[4]++ }
		elsif ($name eq 'scalar_event') {
			$e[3]++;
			if ($info->{style} == YAML::PP::Common::YAML_PLAIN_SCALAR_STYLE() && $NULLS{$info->{value}}) { $e[5]++ }
			else { $e[6] += length $info->{value} }
		}
	});
	$parser->parse_string($_) for @$texts;
	return "check-events: @e";
}

# ---- implementations: load(text) -> list of documents, dump(list of documents) -> text, and whether
# they take UTF-8 bytes (else characters)
my %impls = (
	yamlxs => {
		tracks => [qw(native emit roundtrip suite)],
		bytes => 1,
		init => sub { require YAML::XS },
		load => sub { return YAML::XS::Load($_[0]) },
		dump => sub { return YAML::XS::Dump(@_) },
	},
	yamlpp => {
		tracks => [qw(events native emit roundtrip suite)],
		init => sub { require YAML::PP; our $pp = YAML::PP->new },
		load => sub { our $pp; return $pp->load_string($_[0]) },
		dump => sub { our $pp; return $pp->dump_string(@_) },
	},
	'yamlpp-libyaml' => {
		tracks => [qw(native emit roundtrip)],
		init => sub { require YAML::PP::LibYAML; our $ppl = YAML::PP::LibYAML->new },
		load => sub { our $ppl; return $ppl->load_string($_[0]) },
		dump => sub { our $ppl; return $ppl->dump_string(@_) },
	},
);

sub suite {
	my ($impl, $listfile) = @_;
	open my $lf, '<', $listfile or die "cannot open $listfile\n";
	my @dirs = grep { /\S/ } map { s/\s+$//r } <$lf>;
	close $lf;
	$| = 1;
	$impl->{init}->();
	for my $d (@dirs) {
		print "=== $d\n";
		my $ok = eval {
			open my $fh, '<:raw', "$d/in.yaml" or die;
			my $bytes = do { local $/; <$fh> };
			close $fh;
			if ($impl->{bytes}) {
				my @docs = $impl->{load}->($bytes);
			} else {
				my $text = Encode::decode('UTF-8', $bytes, Encode::FB_CROAK);
				my @lines;
				my $parser = pp_parser(sub {
					my (undef, undef, $info) = @_;
					push @lines, YAML::PP::Common::event_to_test_suite($info, { flow => 1 });
				});
				my $done = eval { $parser->parse_string($text); 1 };
				print "$_\n" for @lines;
				die $@ unless $done;
			}
			1;
		};
		print $ok ? "+++ ok\n" : "+++ error\n";
	}
}

my ($mode, $path, $min) = @ARGV;
my ($name, $track) = ($mode // '') =~ /^(.*)-([a-z]+)$/ ? ($1, $2) : ('', '');
my $impl = $impls{$name};
if (!$impl || !defined $path) {
	print STDERR "usage: bench.pl <yamlxs|yamlpp|yamlpp-libyaml>-<track> <input> <min-samples>\n";
	exit 2;
}
exit 3 unless grep { $_ eq $track } @{ $impl->{tracks} };
if ($track eq 'suite') {
	require YAML::PP::Common;
	suite($impl, $path);
	exit 0;
}
$impl->{init}->();

open my $fh, '<:raw', $path or die "cannot open $path\n";
my $data = do { local $/; <$fh> };
close $fh;
my $total = length $data;
my @streams = $path =~ /\.batch$/ ? grep { /[^\0]/ } split /\0/, $data : ($data);
my @texts = $impl->{bytes} || $track eq 'events' ? @streams : map { Encode::decode('UTF-8', $_) } @streams;
@texts = map { Encode::decode('UTF-8', $_) } @streams if $track eq 'events';
my ($load, $dump) = ($impl->{load}, $impl->{dump});

my ($op, $check);
my $ok = eval {
	if ($track eq 'events') {
		my $parser = pp_parser(sub { });
		$op = sub { $parser->parse_string($_) for @texts };
		$check = events_line(\@texts);
	} elsif ($track eq 'native') {
		$op = sub { my @docs = $load->($_) for @texts };
		$check = value_line([map { $load->($_) } @texts]);
	} else {
		my @parsed = map { [$load->($_)] } @texts;
		my @outputs = map { $dump->(@$_) } @parsed;
		$op = $track eq 'emit' ? sub { my $s = $dump->(@$_) for @parsed } : sub { my $s = $dump->($load->($_)) for @texts };
		$check = value_line([map { $load->($_) } @outputs]);
		if ($track eq 'emit') {
			$total = 0;
			$total += $impl->{bytes} ? length $_ : length Encode::encode('UTF-8', $_) for @outputs;
		}
	}
	1;
};
if (!$ok) {
	print STDERR "parse error: $@";
	exit 1;
}
$| = 1;
print "$check\n";
exit 0 if $ENV{CHECK_ONLY}; # development: the check line only, nothing timed
my ($median, $n, $converged) = measure($min, $op);
my $ms = $median / 1e6;
printf "%.3f ms/op %.1f MB/s (n=%d, %s)\n", $ms, $total / 1048576 / ($ms / 1000), $n, $converged ? 'converged' : 'capped';
