package kh_onomatopoeia;

use strict;
use warnings;
use utf8;
use Encode qw(decode encode);
use File::Basename qw(dirname);
use File::Spec;

my %CACHED_SET;
my $CACHED_MTIME = -1;
my $CACHED_PATH  = '';

sub to_katakana {
	my ($str) = @_;
	return '' unless defined $str;
	$str =~ tr/ぁ-ん/ァ-ン/;
	return $str;
}

sub to_hiragana {
	my ($str) = @_;
	return '' unless defined $str;
	$str =~ tr/ァ-ン/ぁ-ん/;
	return $str;
}

sub _mecab_base_dir {
	return '' unless $::config_obj;
	my $mecab_path = $::config_obj->mecab_path || '';
	return '' unless length $mecab_path;
	$mecab_path =~ s/\\/\//g;
	my $pos = rindex($mecab_path, '/bin/');
	return $pos > 0 ? substr($mecab_path, 0, $pos) : dirname(dirname($mecab_path));
}

sub find_mecabrc {
	my $base = _mecab_base_dir();
	return '' unless length $base;
	my $rc = "$base/etc/mecabrc";
	return -e $rc ? $rc : '';
}

sub make_standard_mecabrc {
	my ($src_rc, $dst_rc) = @_;
	return '' unless defined $src_rc && length $src_rc && -e $src_rc;
	return '' unless defined $dst_rc && length $dst_rc;

	open(my $in, '<:raw', $src_rc) or return '';
	my @lines;
	my $removed = 0;
	while (my $line = <$in>) {
		if ($line =~ /^\s*userdic\s*=/i) {
			$removed = 1;
			next;
		}
		push @lines, $line;
	}
	close $in;
	return '' unless $removed;

	open(my $out, '>:raw', $dst_rc) or return '';
	print $out @lines;
	close $out;
	return $dst_rc;
}

sub find_userdic_path {
	my $rc = find_mecabrc();
	if ($rc && open(my $fh, '<:encoding(utf8)', $rc)) {
		while (my $line = <$fh>) {
			if ($line =~ /^\s*userdic\s*=\s*(.+?)\s*$/) {
				my $p = $1;
				$p =~ s/\\/\//g;
				close $fh;
				return $p;
			}
		}
		close $fh;
	}
	my $base = _mecab_base_dir();
	return length($base) ? "$base/onomatopoeia.dic" : '';
}

sub find_sysdic_dir {
	my $rc = find_mecabrc();
	if ($rc && open(my $fh, '<:encoding(utf8)', $rc)) {
		while (my $line = <$fh>) {
			if ($line =~ /^\s*dicdir\s*=\s*(.+?)\s*$/) {
				my $p = $1;
				$p =~ s/\\/\//g;
				close $fh;
				return $p if -d $p;
			}
		}
		close $fh;
	}
	my $base = _mecab_base_dir();
	for my $cand ("$base/dic/ipadic-utf8", "$base/dic/ipadic") {
		return $cand if length($base) && -d $cand;
	}
	return '';
}

sub find_userdic_csv {
	my $base = _mecab_base_dir();
	my @candidates = (
		'./config/onomatopoeia_userdic.csv',
		'../build/onomatopoeia_userdic.csv',
		'../../presets/onomatopoeia_userdic.csv',
	);
	if (length $base) {
		push @candidates, "$base/../../presets/onomatopoeia_userdic.csv";
		push @candidates, "$base/onomatopoeia_userdic.csv";
	}
	for my $p (@candidates) {
		return $p if -e $p;
	}
	return './config/onomatopoeia_userdic.csv';
}

sub load_onomatopoeia_set {
	my ($force) = @_;
	my $csv = find_userdic_csv();
	unless (-e $csv) {
		%CACHED_SET   = ();
		$CACHED_MTIME = -1;
		$CACHED_PATH  = '';
		return \%CACHED_SET;
	}
	my $mtime = (stat($csv))[9] || 0;
	if (!$force && $CACHED_PATH eq $csv && $CACHED_MTIME == $mtime) {
		return \%CACHED_SET;
	}
	%CACHED_SET = ();
	if (open(my $fh, '<:encoding(utf8)', $csv)) {
		while (my $line = <$fh>) {
			$line =~ s/^\x{FEFF}//;
			$line =~ s/[\r\n]+$//;
			next unless length $line;
			my ($surface) = split(/,/, $line, 2);
			next unless defined $surface && length $surface;
			$CACHED_SET{$surface} = 1;
			$CACHED_SET{to_katakana($surface)} = 1;
			$CACHED_SET{to_hiragana($surface)} = 1;
		}
		close $fh;
	}
	$CACHED_MTIME = $mtime;
	$CACHED_PATH  = $csv;
	return \%CACHED_SET;
}

sub is_onomatopoeia {
	my ($word) = @_;
	return 0 unless defined $word && length $word;
	my $set = load_onomatopoeia_set();
	return 1 if $set->{$word};
	return 1 if $set->{to_katakana($word)};
	return 0;
}

sub levenshtein {
	my ($s1, $s2) = @_;
	my @a = split //, $s1;
	my @b = split //, $s2;
	my $n = scalar @a;
	my $m = scalar @b;
	return $m if $n == 0;
	return $n if $m == 0;

	my @prev = (0 .. $m);
	for my $i (1 .. $n) {
		my @curr = ($i);
		for my $j (1 .. $m) {
			my $cost = ($a[$i - 1] eq $b[$j - 1]) ? 0 : 1;
			my $del  = $prev[$j] + 1;
			my $ins  = $curr[$j - 1] + 1;
			my $sub  = $prev[$j - 1] + $cost;
			my $min  = $del < $ins ? $del : $ins;
			$min     = $sub if $sub < $min;
			$curr[$j] = $min;
		}
		@prev = @curr;
	}
	return $prev[$m];
}

sub expand_phonological_variants {
	my ($seed_kata) = @_;
	$seed_kata = to_katakana($seed_kata);
	my %variants = ($seed_kata => 1);
	my @chars = split //, $seed_kata;
	my $n = scalar @chars;

	# ABAB reduplication
	if ($n == 4 && "$chars[0]$chars[1]" eq "$chars[2]$chars[3]") {
		my ($a, $b) = ($chars[0], $chars[1]);
		$variants{"$a${b}ン$a${b}ン"}     = 1;
		$variants{"${a}ッ$b${a}ッ$b"}     = 1;
		$variants{"${a}ッ${b}ン${a}ッ${b}ン"} = 1;
		$variants{"$a${b}ー$a${b}ー"}     = 1;
		$variants{"${a}ッ$b$a${b}"}       = 1;
	}

	# ABリ (3 chars ending in リ)
	if ($n == 3 && $chars[2] eq 'リ') {
		my ($a, $b) = ($chars[0], $chars[1]);
		$variants{"$a${b}ーリ"} = 1;
		$variants{"${a}ッ${b}リ"} = 1;
		$variants{"$a${b}ッ"}   = 1;
		$variants{"$a${b}ット"} = 1;
	}

	# 4+ chars: also try inserting/removing ッ, ン, ー variants
	if ($n >= 4) {
		(my $no_gem = $seed_kata) =~ s/[ッンー]//g;
		$variants{$no_gem} = 1 if length($no_gem) >= 2;
	}

	return keys %variants;
}

sub max_distance_for_length {
	my ($len) = @_;
	return 1 if $len <= 3;
	return 2 if $len <= 6;
	return 3;
}

sub _compile_userdic {
	my ($csv) = @_;
	my $base   = _mecab_base_dir();
	my $sysdic = find_sysdic_dir();
	my $udic   = find_userdic_path();
	my $idx    = length($base) ? "$base/bin/mecab-dict-index.exe" : '';
	if (!-e $idx && $^O !~ /MSWin32/i) {
		$idx = '/usr/lib/mecab/mecab-dict-index';
	}
	if ($idx && -e $idx && $sysdic && $udic) {
		my $os_idx    = $::config_obj->os_path($idx);
		my $os_sysdic = $::config_obj->os_path($sysdic);
		my $os_udic   = $::config_obj->os_path($udic);
		my $os_csv    = $::config_obj->os_path($csv);
		my $cmd = "\"$os_idx\" -d \"$os_sysdic\" -u \"$os_udic\" -f utf-8 -t utf-8 \"$os_csv\"";
		my $rc = system($cmd);
		return ($rc == 0) ? '' : "mecab-dict-index failed (exit=$rc)";
	}
	return '';
}

sub find_default_userdic_csv {
	my $base = _mecab_base_dir();
	my @candidates = (
		'./config/onomatopoeia_userdic.default.csv',
		'../build/onomatopoeia_userdic.default.csv',
		'../../presets/onomatopoeia_userdic.default.csv',
	);
	if (length $base) {
		push @candidates, "$base/../../presets/onomatopoeia_userdic.default.csv";
		push @candidates, "$base/onomatopoeia_userdic.default.csv";
	}
	for my $p (@candidates) {
		return $p if -e $p;
	}
	return '';
}

sub reset_dictionary_to_default {
	my $default_csv = find_default_userdic_csv();
	return (0, '初期状態の辞書ファイルが見つかりません。') unless $default_csv && -e $default_csv;

	my $active_csv = find_userdic_csv();
	my $dir = dirname($active_csv);
	mkdir $dir unless -d $dir;

	require File::Copy;
	File::Copy::copy($default_csv, $active_csv)
		or return (0, "辞書の復元に失敗しました: $!");

	$CACHED_MTIME = -1;
	load_onomatopoeia_set(1);

	my $err = _compile_userdic($active_csv);
	return (0, $err) if $err;

	return (1, '');
}

sub append_words_and_compile {
	my ($words_ref) = @_;
	return (0, 'No words') unless $words_ref && @$words_ref;

	my $csv = find_userdic_csv();
	my %existing;
	if (-e $csv && open(my $rfh, '<:encoding(utf8)', $csv)) {
		while (my $line = <$rfh>) {
			$line =~ s/^\x{FEFF}//;
			$line =~ s/[\r\n]+$//;
			next unless length $line;
			my ($s) = split(/,/, $line, 2);
			$existing{$s} = 1 if defined $s && length $s;
		}
		close $rfh;
	}

	my @to_add;
	for my $w (@$words_ref) {
		next unless defined $w && length $w;
		next if $existing{$w};
		$existing{$w} = 1;
		push @to_add, $w;
	}
	return (0, '') unless @to_add;

	my $dir = dirname($csv);
	mkdir $dir unless -d $dir;

	open(my $wfh, '>>:encoding(utf8)', $csv) or return (0, "Cannot write $csv: $!");
	for my $w (@to_add) {
		my $kata = to_katakana($w);
		print $wfh "$w,1285,1285,-3000,副詞,一般,*,*,*,*,$w,$kata,$kata\n";
	}
	close $wfh;

	# Invalidate cache
	$CACHED_MTIME = -1;
	load_onomatopoeia_set(1);

	# Compile MeCab userdic if possible
	my $err = _compile_userdic($csv);
	return (0, $err) if $err;

	return (scalar(@to_add), '');
}

sub _build_seed_buckets {
	my $set = load_onomatopoeia_set();
	my %expanded;
	for my $w (keys %$set) {
		next unless length($w) >= 2;
		my $kata = to_katakana($w);
		for my $v (expand_phonological_variants($kata)) {
			$expanded{$v} = 1;
		}
	}
	my %buckets;
	for my $v (keys %expanded) {
		push @{ $buckets{length($v)} }, $v;
	}
	return (\%expanded, \%buckets);
}

sub _is_similar_to_known {
	my ($cand_kata, $expanded_ref, $buckets_ref) = @_;
	my $len = length($cand_kata);
	return (0, '', 999) if $len < 2 || $len > 12;
	# Exclude single-character repeats like アアア
	return (0, '', 999) if $cand_kata =~ /^(.)\1+$/;
	return (1, $cand_kata, 0) if $expanded_ref->{$cand_kata};

	my $max_d = max_distance_for_length($len);
	my $best_d = 999;
	my $best_s = '';
	for my $blen (($len - $max_d) .. ($len + $max_d)) {
		next unless $buckets_ref->{$blen};
		for my $seed (@{ $buckets_ref->{$blen} }) {
			my $d = levenshtein($cand_kata, $seed);
			if ($d <= $max_d && $d < $best_d) {
				$best_d = $d;
				$best_s = $seed;
				return (1, $best_s, $best_d) if $best_d == 1;
			}
		}
	}
	return $best_d <= $max_d ? (1, $best_s, $best_d) : (0, '', $best_d);
}

sub _extract_from_morpho_file {
	my ($morpho_file, $cands_ref) = @_;
	return unless $morpho_file && -e $morpho_file;
	open(my $fh, '<:encoding(utf8)', $morpho_file) or return;
	my $kana_buf = '';
	while (my $line = <$fh>) {
		$line =~ s/[\r\n]+$//;
		if ($line eq 'EOS' || $line eq '') {
			if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
				$cands_ref->{$kana_buf} = 1;
			}
			$kana_buf = '';
			next;
		}
		my ($hyoso, $yomi, $genkei, $hinshi) = split(/\t/, $line, 5);
		next unless defined $hyoso;
		$hinshi //= '';

		# 1) 未知語（ひらがな・カタカナのみ）
		if ($hinshi =~ /未知語|UNKNOWN/i && $hyoso =~ /^[\p{Hiragana}\p{Katakana}ー]{2,12}$/) {
			$cands_ref->{$hyoso} = 1;
		}

		# 2) 連続するカタカナ形態素・ひらがな形態素をスクリプト種別ごとに結合（誤分割断片の結合）
		if ($hyoso =~ /^[\p{Katakana}ー]+$/ && $hinshi !~ /助詞|助動詞|記号|タグ/) {
			if (length($kana_buf) && $kana_buf !~ /^[\p{Katakana}ー]+$/) {
				if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
					$cands_ref->{$kana_buf} = 1;
				}
				$kana_buf = '';
			}
			$kana_buf .= $hyoso;
			if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
				$cands_ref->{$kana_buf} = 1;
			}
		} elsif ($hyoso =~ /^[\p{Hiragana}ー]+$/ && $hinshi !~ /助詞|助動詞|記号|タグ/) {
			if (length($kana_buf) && $kana_buf !~ /^[\p{Hiragana}ー]+$/) {
				if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
					$cands_ref->{$kana_buf} = 1;
				}
				$kana_buf = '';
			}
			$kana_buf .= $hyoso;
			if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
				$cands_ref->{$kana_buf} = 1;
			}
		} else {
			if (length($kana_buf) >= 3 && length($kana_buf) <= 12) {
				$cands_ref->{$kana_buf} = 1;
			}
			$kana_buf = '';
		}
	}
	close $fh;
}

sub _extract_from_raw_file {
	my ($raw_file, $cands_ref) = @_;
	return unless $raw_file && -e $raw_file;
	my $icode = kh_jchar->check_code2($raw_file);
	open(my $fh, "<:encoding($icode)", $raw_file) or return;
	while (my $line = <$fh>) {
		while ($line =~ /([ァ-ヴー]{3,10})/g) { $cands_ref->{$1} = 1; }
		while ($line =~ /(([ぁ-ん]{2,5})\2)/g) { $cands_ref->{$1} = 1; }
		while ($line =~ /([ぁ-ん]{2}ーり)/g) { $cands_ref->{$1} = 1; }
		while ($line =~ /([ぁ-ん]{1,2}ーっと)/g) { $cands_ref->{$1} = 1; }
		while ($line =~ /([ぁ-ん]っ[ぁ-ん]り)/g) { $cands_ref->{$1} = 1; }
		while ($line =~ /([ぁ-ん]{2}っと)/g) { $cands_ref->{$1} = 1; }
	}
	close $fh;
}

sub discover_and_update_from_project {
	return (0, 'Project not open') unless $::project_obj;

	my $existing_set = load_onomatopoeia_set(1);
	my ($expanded_ref, $buckets_ref) = _build_seed_buckets();
	return (0, 'Empty base dictionary') unless keys %$expanded_ref;

	my %cands;
	my $morpho_out = $::config_obj->os_path($::project_obj->file_MorphoOut);
	my $raw_file   = $::config_obj->os_path($::project_obj->file_target);

	_extract_from_morpho_file($morpho_out, \%cands);
	_extract_from_raw_file($raw_file, \%cands);

	my @new_words;
	for my $w (sort keys %cands) {
		next if $existing_set->{$w} || $existing_set->{to_katakana($w)};
		my $kata = to_katakana($w);
		my ($ok) = _is_similar_to_known($kata, $expanded_ref, $buckets_ref);
		push @new_words, $w if $ok;
	}

	return (0, '') unless @new_words;
	return append_words_and_compile(\@new_words);
}

sub search_similar_forms {
	my ($seeds_ref, $rejected_ref, $max_dist_opt) = @_;
	return [] unless $::project_obj && $seeds_ref && @$seeds_ref;
	$rejected_ref ||= {};

	my $raw_file = $::config_obj->os_path($::project_obj->file_target);
	return [] unless $raw_file && -e $raw_file;

	my %seed_kata_map;
	my %buckets;
	for my $s (@$seeds_ref) {
		next unless defined $s && length $s;
		my $sk = to_katakana($s);
		$seed_kata_map{$sk} = $s;
		for my $v (expand_phonological_variants($sk)) {
			$seed_kata_map{$v} //= $s;
			push @{ $buckets{length($v)} }, { variant => $v, seed => $s };
		}
	}

	my %results;
	my $icode = kh_jchar->check_code2($raw_file);
	open(my $fh, "<:encoding($icode)", $raw_file) or return [];
	while (my $line = <$fh>) {
		$line =~ s/[\r\n]+$//;
		next unless length $line;
		while ($line =~ /([\p{Katakana}ー]{2,12}|[\p{Hiragana}ー]{2,12})/g) {
			my $tok = $1;
			my $pos = pos($line);
			my $len = length($tok);
			next if $tok =~ /^(.)\1+$/;
			next if $rejected_ref->{$tok} || $rejected_ref->{to_katakana($tok)};

			my $tok_kata = to_katakana($tok);
			next if exists $seed_kata_map{$tok_kata} && grep { to_katakana($_) eq $tok_kata } @$seeds_ref;

			my $limit = defined($max_dist_opt) ? $max_dist_opt : max_distance_for_length($len);
			my $best_d = 999;
			my $best_s = '';

			if (exists $seed_kata_map{$tok_kata}) {
				$best_d = 0;
				$best_s = $seed_kata_map{$tok_kata};
			} else {
				for my $blen (($len - $limit) .. ($len + $limit)) {
					next unless $buckets{$blen};
					for my $entry (@{ $buckets{$blen} }) {
						my $d = levenshtein($tok_kata, $entry->{variant});
						if ($d <= $limit && $d < $best_d) {
							$best_d = $d;
							$best_s = $entry->{seed};
							last if $best_d == 0;
						}
					}
					last if $best_d == 0;
				}
			}

			if ($best_d <= $limit) {
				my $r = $results{$tok} ||= {
					surface      => $tok,
					nearest_seed => $best_s,
					distance     => $best_d,
					frequency    => 0,
					contexts     => [],
				};
				$r->{frequency}++;
				if (scalar(@{ $r->{contexts} }) < 10) {
					my $start = $pos - $len - 25;
					$start = 0 if $start < 0;
					my $ctx_len = ($pos - $start) + 25;
					my $snippet = substr($line, $start, $ctx_len);
					push @{ $r->{contexts} }, $snippet;
				}
			}
		}
	}
	close $fh;

	my @sorted = sort {
		$a->{distance} <=> $b->{distance}
		|| $b->{frequency} <=> $a->{frequency}
		|| $a->{surface} cmp $b->{surface}
	} values %results;

	return \@sorted;
}

1;
