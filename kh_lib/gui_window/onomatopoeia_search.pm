package gui_window::onomatopoeia_search;
use base qw(gui_window);

use strict;
use utf8;
use Tk;
use kh_onomatopoeia;
use gui_widget::optmenu;

sub _new {
	my $self = shift;
	my $win  = $self->{win_obj};
	$win->title($self->gui_jt('類似形式の語を検索（オノマトペ派生探索）'));

	$self->{approved} = {};
	$self->{rejected} = {};
	$self->{results}  = [];
	$self->{max_dist} = 2;

	# Top: seed input and options
	my $top = $win->Frame(-borderwidth => 4)->pack(-fill => 'x');

	$top->Label(
		-text => $self->gui_jt('基準オノマトペ（例: トキトキ）:'),
		-font => 'TKFN',
	)->pack(-side => 'left');

	$self->{seed_entry} = $top->Entry(
		-font  => 'TKFN',
		-width => 20,
	)->pack(-side => 'left', -padx => 4);
	$self->{seed_entry}->bind('<Key-Return>', sub { $self->run_search(0); });

	$top->Label(
		-text => $self->gui_jt('最大編集距離:'),
		-font => 'TKFN',
	)->pack(-side => 'left', -padx => 4);

	$self->{dist_opt} = gui_widget::optmenu->open(
		parent   => $top,
		pack     => { -side => 'left', -padx => 2 },
		options  => [ ['1', 1], ['2', 2], ['3', 3] ],
		variable => \$self->{max_dist},
	);

	$top->Button(
		-text    => $self->gui_jt('検索'),
		-font    => 'TKFN',
		-command => sub { $self->run_search(0); },
	)->pack(-side => 'left', -padx => 4);

	$top->Button(
		-text    => $self->gui_jt('承認語から再探索'),
		-font    => 'TKFN',
		-command => sub { $self->run_search(1); },
	)->pack(-side => 'left', -padx => 4);

	# Middle: candidate HList + KWIC context Text
	my $mid = $win->Frame(-borderwidth => 4)->pack(-fill => 'both', -expand => 1);

	my $left = $mid->Frame()->pack(-side => 'left', -fill => 'both', -expand => 1);
	$left->Label(
		-text => $self->gui_jt('候補一覧（ダブルクリック/選択で文脈表示）'),
		-font => 'TKFN',
	)->pack(-anchor => 'w');

	$self->{hlist} = $left->Scrolled(
		'HList',
		-scrollbars => 'osoe',
		-header     => 1,
		-columns    => 5,
		-font       => 'TKFN',
		-width      => 48,
		-height     => 16,
		-background => 'white',
		-selectmode => 'single',
		-browsecmd  => sub { $self->show_context; },
	)->pack(-fill => 'both', -expand => 1);

	$self->{hlist}->headerCreate(0, -text => $self->gui_jt('語'));
	$self->{hlist}->headerCreate(1, -text => $self->gui_jt('距離'));
	$self->{hlist}->headerCreate(2, -text => $self->gui_jt('頻度'));
	$self->{hlist}->headerCreate(3, -text => $self->gui_jt('元シード'));
	$self->{hlist}->headerCreate(4, -text => $self->gui_jt('判定'));

	my $right = $mid->Frame()->pack(-side => 'right', -fill => 'both', -expand => 1, -padx => 6);
	$right->Label(
		-text => $self->gui_jt('前後文脈（KWIC）'),
		-font => 'TKFN',
	)->pack(-anchor => 'w');

	$self->{ctx_text} = $right->Scrolled(
		'Text',
		-scrollbars => 'osoe',
		-font       => 'TKFN',
		-width      => 44,
		-height     => 16,
		-wrap       => 'word',
	)->pack(-fill => 'both', -expand => 1);

	# Action bar
	my $bar = $win->Frame(-borderwidth => 4)->pack(-fill => 'x');

	$bar->Button(
		-text    => $self->gui_jt('承認（派生形として追加）'),
		-font    => 'TKFN',
		-command => sub { $self->mark_selected('approved'); },
	)->pack(-side => 'left', -padx => 4);

	$bar->Button(
		-text    => $self->gui_jt('非承認（除外）'),
		-font    => 'TKFN',
		-command => sub { $self->mark_selected('rejected'); },
	)->pack(-side => 'left', -padx => 4);

	$bar->Button(
		-text    => $self->gui_jt('承認語を辞書へ反映'),
		-font    => 'TKFN',
		-command => sub { $self->save_to_dictionary; },
	)->pack(-side => 'right', -padx => 4);

	$self->{status_lbl} = $win->Label(
		-text => $self->gui_jt('基準オノマトペを入力して「検索」を押してください。'),
		-font => 'TKFN',
	)->pack(-anchor => 'w', -padx => 6, -pady => 2);

	return $self;
}

sub run_search {
	my ($self, $use_approved_seeds) = @_;
	my $base_seed = $self->{seed_entry}->get;
	$base_seed =~ s/^\s+|\s+$//g if defined $base_seed;

	my %seed_map;
	$seed_map{$base_seed} = 1 if defined $base_seed && length $base_seed;
	if ($use_approved_seeds) {
		for my $k (keys %{ $self->{approved} }) {
			$seed_map{$k} = 1;
		}
	}
	my @seeds = keys %seed_map;
	unless (@seeds) {
		$self->{status_lbl}->configure(-text => $self->gui_jt('基準オノマトペを入力してください。'));
		return;
	}

	my $res = kh_onomatopoeia::search_similar_forms(\@seeds, $self->{rejected}, $self->{max_dist});
	$self->{results} = $res;
	$self->_refresh_hlist();

	my $cnt = scalar(@$res);
	my $scnt = scalar(@seeds);
	$self->{status_lbl}->configure(
		-text => $self->gui_jt("シード ${scnt} 語から ${cnt} 件の候補を検出しました。")
	);
}

sub _refresh_hlist {
	my $self = shift;
	my $hl   = $self->{hlist};
	$hl->delete('all');

	my $idx = 0;
	for my $r (@{ $self->{results} }) {
		my $w = $r->{surface};
		my $status = '未判定';
		$status = '承認'   if $self->{approved}{$w};
		$status = '非承認' if $self->{rejected}{$w};

		$hl->add($idx);
		$hl->itemCreate($idx, 0, -text => $self->gui_jt($w));
		$hl->itemCreate($idx, 1, -text => $r->{distance});
		$hl->itemCreate($idx, 2, -text => $r->{frequency});
		$hl->itemCreate($idx, 3, -text => $self->gui_jt($r->{nearest_seed}));
		$hl->itemCreate($idx, 4, -text => $self->gui_jt($status));
		$idx++;
	}
}

sub show_context {
	my $self = shift;
	my @sel  = $self->{hlist}->infoSelection;
	return unless @sel;
	my $idx = $sel[0];
	my $r   = $self->{results}[$idx];
	return unless $r;

	$self->{ctx_text}->delete('1.0', 'end');
	my $body = join("\n--------------------\n", @{ $r->{contexts} });
	$self->{ctx_text}->insert('end', $self->gui_jt($body));
}

sub mark_selected {
	my ($self, $kind) = @_;
	my @sel = $self->{hlist}->infoSelection;
	return unless @sel;
	my $idx = $sel[0];
	my $r   = $self->{results}[$idx];
	return unless $r;
	my $w = $r->{surface};

	if ($kind eq 'approved') {
		$self->{approved}{$w} = 1;
		delete $self->{rejected}{$w};
	} else {
		$self->{rejected}{$w} = 1;
		delete $self->{approved}{$w};
	}
	$self->_refresh_hlist();
	$self->{hlist}->selectionSet($idx) if $idx < scalar(@{ $self->{results} });
}

sub save_to_dictionary {
	my $self = shift;
	my @words = sort keys %{ $self->{approved} };
	unless (@words) {
		$self->{status_lbl}->configure(-text => $self->gui_jt('承認された語がありません。'));
		return;
	}
	my ($added, $err) = kh_onomatopoeia::append_words_and_compile(\@words);
	if ($err) {
		$self->{status_lbl}->configure(-text => $self->gui_jt("辞書反映エラー: $err"));
	} else {
		$self->{status_lbl}->configure(
			-text => $self->gui_jt("${added} 語をオノマトペ辞書へ追加・再コンパイルしました。")
		);
	}
}

sub win_name {
	return 'w_onomatopoeia_search';
}

1;
