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

	$self->{approved}       = {};
	$self->{approved_order} = [];
	$self->{approved_meta}  = {};
	$self->{rejected}       = {};
	$self->{results}        = [];
	$self->{max_dist}       = 2;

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

	$top->Button(
		-text    => $self->gui_jt('承認語一覧'),
		-font    => 'TKFN',
		-command => sub { $self->open_approved_list; },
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

	$bar->Button(
		-text    => $self->gui_jt('辞書を初期状態に戻す'),
		-font    => 'TKFN',
		-command => sub { $self->reset_dictionary; },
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
		if (!$self->{approved}{$w}) {
			push @{ $self->{approved_order} }, $w;
		}
		$self->{approved}{$w} = 1;
		$self->{approved_meta}{$w} = {
			nearest_seed => $r->{nearest_seed} // '',
			distance     => $r->{distance} // '',
			frequency    => $r->{frequency} // '',
		};
		delete $self->{rejected}{$w};
	} else {
		$self->{rejected}{$w} = 1;
		if ($self->{approved}{$w}) {
			delete $self->{approved}{$w};
			delete $self->{approved_meta}{$w};
			@{ $self->{approved_order} } = grep { $_ ne $w } @{ $self->{approved_order} };
		}
	}
	$self->_refresh_hlist();
	$self->_refresh_approved_list() if $self->{approved_win} && Tk::Exists($self->{approved_win});
	$self->{hlist}->selectionSet($idx) if $idx < scalar(@{ $self->{results} });
}

sub open_approved_list {
	my $self = shift;

	if ($self->{approved_win} && Tk::Exists($self->{approved_win})) {
		$self->{approved_win}->deiconify;
		$self->{approved_win}->raise;
		$self->_refresh_approved_list();
		return;
	}

	my $awin = $self->win_obj->Toplevel();
	$awin->title($self->gui_jt('承認語一覧（承認順）'));
	$self->{approved_win} = $awin;

	$awin->Label(
		-text => $self->gui_jt('承認された語（承認した順番に表示）'),
		-font => 'TKFN',
	)->pack(-anchor => 'w', -padx => 6, -pady => 4);

	$self->{approved_hlist} = $awin->Scrolled(
		'HList',
		-scrollbars => 'osoe',
		-header     => 1,
		-columns    => 5,
		-font       => 'TKFN',
		-width      => 58,
		-height     => 16,
		-background => 'white',
		-selectmode => 'extended',
	)->pack(-fill => 'both', -expand => 1, -padx => 6);

	$self->{approved_hlist}->headerCreate(0, -text => $self->gui_jt('順番'));
	$self->{approved_hlist}->headerCreate(1, -text => $self->gui_jt('語'));
	$self->{approved_hlist}->headerCreate(2, -text => $self->gui_jt('元シード'));
	$self->{approved_hlist}->headerCreate(3, -text => $self->gui_jt('距離'));
	$self->{approved_hlist}->headerCreate(4, -text => $self->gui_jt('頻度'));

	my $abar = $awin->Frame(-borderwidth => 4)->pack(-fill => 'x', -padx => 4, -pady => 4);

	$abar->Button(
		-text    => $self->gui_jt('選択した語の承認を取り消す'),
		-font    => 'TKFN',
		-command => sub { $self->cancel_selected_approved; },
	)->pack(-side => 'left', -padx => 4);

	$abar->Button(
		-text    => $self->gui_jt('一括で承認を取り消す'),
		-font    => 'TKFN',
		-command => sub { $self->cancel_all_approved; },
	)->pack(-side => 'left', -padx => 4);

	$abar->Button(
		-text    => $self->gui_jt('閉じる'),
		-font    => 'TKFN',
		-command => sub { $awin->destroy if Tk::Exists($awin); },
	)->pack(-side => 'right', -padx => 4);

	$abar->Button(
		-text    => $self->gui_jt('Excelファイルで出力'),
		-font    => 'TKFN',
		-command => sub { $self->export_approved_excel; },
	)->pack(-side => 'right', -padx => 4);

	$self->_refresh_approved_list();
}

sub _refresh_approved_list {
	my $self = shift;
	return unless $self->{approved_hlist} && Tk::Exists($self->{approved_hlist});

	my $hl = $self->{approved_hlist};
	$hl->delete('all');

	my $idx = 0;
	for my $w (@{ $self->{approved_order} }) {
		my $meta = $self->{approved_meta}{$w} || {};
		$hl->add($idx);
		$hl->itemCreate($idx, 0, -text => $idx + 1);
		$hl->itemCreate($idx, 1, -text => $self->gui_jt($w));
		$hl->itemCreate($idx, 2, -text => $self->gui_jt($meta->{nearest_seed} // ''));
		$hl->itemCreate($idx, 3, -text => $meta->{distance} // '');
		$hl->itemCreate($idx, 4, -text => $meta->{frequency} // '');
		$idx++;
	}
}

sub cancel_selected_approved {
	my $self = shift;
	return unless $self->{approved_hlist} && Tk::Exists($self->{approved_hlist});

	my @sel = $self->{approved_hlist}->infoSelection;
	unless (@sel) {
		$self->{status_lbl}->configure(-text => $self->gui_jt('取り消す語を選択してください。'));
		return;
	}

	my %to_remove;
	for my $idx (@sel) {
		my $w = $self->{approved_order}[$idx];
		next unless defined $w;
		$to_remove{$w} = 1;
		delete $self->{approved}{$w};
		delete $self->{approved_meta}{$w};
	}
	@{ $self->{approved_order} } = grep { !$to_remove{$_} } @{ $self->{approved_order} };

	$self->_refresh_approved_list();
	$self->_refresh_hlist();

	my $cnt = scalar keys %to_remove;
	$self->{status_lbl}->configure(
		-text => $self->gui_jt("${cnt} 語の承認を取り消しました。")
	);
}

sub cancel_all_approved {
	my $self = shift;
	my $cnt = scalar @{ $self->{approved_order} };
	unless ($cnt) {
		$self->{status_lbl}->configure(-text => $self->gui_jt('承認された語がありません。'));
		return;
	}

	my $parent = ($self->{approved_win} && Tk::Exists($self->{approved_win}))
		? $self->{approved_win}
		: $self->win_obj;
	my $confirm = $parent->messageBox(
		-title   => 'KH Coder',
		-type    => 'OKCancel',
		-icon    => 'question',
		-message => $self->gui_jt("承認された語（${cnt} 語）を一括で取り消しますか？"),
	);
	return unless $confirm =~ /^OK$/i;

	$self->{approved}       = {};
	$self->{approved_order} = [];
	$self->{approved_meta}  = {};

	$self->_refresh_approved_list();
	$self->_refresh_hlist();

	$self->{status_lbl}->configure(
		-text => $self->gui_jt("承認された語（${cnt} 語）を一括で取り消しました。")
	);
}

sub export_approved_excel {
	my $self = shift;
	my $parent = ($self->{approved_win} && Tk::Exists($self->{approved_win}))
		? $self->{approved_win}
		: $self->win_obj;

	unless (@{ $self->{approved_order} }) {
		$parent->messageBox(
			-title   => 'KH Coder',
			-type    => 'OK',
			-icon    => 'info',
			-message => $self->gui_jt('承認された語がありません。'),
		);
		return;
	}

	my @types = (
		[ 'Excel Files', [qw/.xlsx/] ],
		[ 'All files',   '*' ],
	);
	my $path = $parent->getSaveFile(
		-defaultextension => '.xlsx',
		-filetypes        => \@types,
		-title            => $self->gui_jt('承認語一覧をExcelファイルで保存'),
		-initialfile      => 'approved_onomatopoeia.xlsx',
		-initialdir       => $self->gui_jchar($::config_obj->cwd),
	);
	return unless $path;

	$path = gui_window->gui_jg_filename_win98($path);
	$path = gui_window->gui_jg($path);
	$path = $::config_obj->os_path($path);

	eval {
		require Excel::Writer::XLSX;
		my $workbook  = Excel::Writer::XLSX->new($path);
		die "ファイルを作成できませんでした: $!" unless $workbook;
		my $worksheet = $workbook->add_worksheet('承認語一覧');

		my $header_fmt = $workbook->add_format(bold => 1, align => 'center');
		my $text_fmt   = $workbook->add_format(align => 'left', num_format => '@');
		my $num_fmt    = $workbook->add_format(align => 'right', num_format => '0');

		my @headers = ('順番', '語', '元シード', '距離', '頻度');
		for my $col (0 .. $#headers) {
			$worksheet->write(0, $col, $headers[$col], $header_fmt);
		}

		my $row = 1;
		for my $w (@{ $self->{approved_order} }) {
			my $meta = $self->{approved_meta}{$w} || {};
			$worksheet->write($row, 0, $row, $num_fmt);
			$worksheet->write_string($row, 1, $w, $text_fmt);
			$worksheet->write_string($row, 2, ($meta->{nearest_seed} // ''), $text_fmt);
			if (defined $meta->{distance} && $meta->{distance} ne '') {
				$worksheet->write($row, 3, $meta->{distance}, $num_fmt);
			} else {
				$worksheet->write_string($row, 3, '', $text_fmt);
			}
			if (defined $meta->{frequency} && $meta->{frequency} ne '') {
				$worksheet->write($row, 4, $meta->{frequency}, $num_fmt);
			} else {
				$worksheet->write_string($row, 4, '', $text_fmt);
			}
			$row++;
		}
		$workbook->close() or die "ファイルの保存に失敗しました: $!";
	};
	if ($@) {
		$parent->messageBox(
			-title   => 'KH Coder',
			-type    => 'OK',
			-icon    => 'error',
			-message => $self->gui_jt("Excel出力エラー: $@"),
		);
		return;
	}

	$self->{status_lbl}->configure(-text => $self->gui_jt('承認語一覧をExcelファイルに出力しました。'));
	$parent->messageBox(
		-title   => 'KH Coder',
		-type    => 'OK',
		-icon    => 'info',
		-message => $self->gui_jt('承認語一覧をExcelファイルに出力しました。'),
	);
}

sub reset_dictionary {
	my $self = shift;
	my $confirm = $self->win_obj->messageBox(
		-title   => 'KH Coder',
		-type    => 'OKCancel',
		-icon    => 'question',
		-message => $self->gui_jt("オノマトペ辞書を配布時の初期状態に戻しますか？\n（これまで辞書に追加した語はリセットされます）"),
	);
	return unless $confirm =~ /^OK$/i;

	my ($ok, $err) = kh_onomatopoeia::reset_dictionary_to_default();
	if ($ok) {
		$self->{status_lbl}->configure(
			-text => $self->gui_jt('オノマトペ辞書を配布時の初期状態に戻しました。')
		);
		$self->win_obj->messageBox(
			-title   => 'KH Coder',
			-type    => 'OK',
			-icon    => 'info',
			-message => $self->gui_jt('オノマトペ辞書を配布時の初期状態に戻しました。'),
		);
	} else {
		$self->{status_lbl}->configure(
			-text => $self->gui_jt("辞書初期化エラー: $err")
		);
		$self->win_obj->messageBox(
			-title   => 'KH Coder',
			-type    => 'OK',
			-icon    => 'error',
			-message => $self->gui_jt("辞書初期化エラー: $err"),
		);
	}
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
