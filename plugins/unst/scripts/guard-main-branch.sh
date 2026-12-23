#!/bin/bash
# PreToolUse hook (Bash): ask before a command writes to main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
#
# It reads the command as the shell would (quotes, $( ), here-documents, sh -c strings) and
# follows it in order, tracking which directories, branches and variable values are possible.
# Each git command that makes a commit or pushes is judged where it runs. Commands are taken
# to succeed; one that may not run (after `||`, in an `if`, in a subshell) adds a possibility
# instead of replacing one. README.md, "guard-main-branch", lists what asks and what isn't
# covered. A directory in a variable the command doesn't set is left to auto mode, as is a repo
# with no commits yet.
#
# Needs jq and perl (core modules only). Never blocks on its own failure: any error exits 0
# with no output.
set -o pipefail

input=$(cat 2>/dev/null) || exit 0
# Cheap exit for the common case (a quoted or continued `g""it` still has both letters runs).
case "$input" in *g*i*t*) ;; *) exit 0 ;; esac

IFS= read -r -d '' guard <<'PERL'
use strict;
use Cwd ();
use File::Glob ();
no warnings;

# ANY stands for text only the shell could work out.
my $ANY = "\1";
my $GIT = qr{(?:^|/)git$};
my $SHELL = qr{(?:^|/)(?:ba|z|da|k)?sh$|(?:^|/)su$};
my $WRITES = qr/^(?:commit|push|merge|cherry-pick|revert|am|pull|subtree)$/;
open STDERR, '>', '/dev/null';
$ENV{GIT_OPTIONAL_LOCKS} = 0;

my ($base, $command) = split /\0/, do { local $/; <STDIN> }, 2;
$command =~ tr/\0\1//d;
{
  (my $t = $command) =~ s/\\\n//g;
  $t =~ tr/'"\\//d;
  exit unless $t =~ /git/ && $t =~ /commit|push|merge|cherry-pick|revert|am|pull|subtree/;
}
$base = Cwd::getcwd() unless length $base && -d $base;

sub ask { print $_[0]; exit }
sub uniq { my %s; grep { !$s{$_ // "\0"}++ } @_ }

# ---- reading ----
# lex returns tokens: [w, word], [o, operator], [h, here-document], [H, here-string word],
# [r, redirection target], [c, comment]. A word is a list of parts: [l, text], [v, variable],
# [s, tokens of a substitution, quoted], [u] (unreadable); its first element is a flag: a
# quoted part has a space.
sub lex { my $s = shift; pos($s) = 0; return lex_until(\$s, '') }

sub lex_until {
  my ($s, $end) = @_;
  my (@t, $w, @docs, $redir, $dup, $depth);
  my $add = sub { $w ||= [0]; push @$w, grep { $_ } @_ };
  my $finish = sub { push @t, [$redir || 'w', $w] if $w; $redir = '' if $w; $w = undef };
  while (1) {
    if ($$s =~ /\G\\\n/gc) { next }
    if ($$s =~ /\G[ \t\r]+/gc) { $finish->(); next }
    if ($$s =~ /\G\n/gc) {
      $finish->(); push @t, ['o', "\n"];
      read_doc($s, $_, $end) for splice @docs;
      next;
    }
    if (!$w && $$s =~ /\G#([^\n]*)/gc) { push @t, ['c', $1]; next }
    if ($$s =~ /\G'([^']*)'/gc) { $add->(['l', $1]); $w->[0] ||= $1 =~ /\s/; next }
    if ($$s =~ /\G\$'((?:[^'\\]++|\\.)*+)'?/gcs) {
      my $x = $1; $x =~ s/\\(.)/$1 eq 'n' ? "\n" : $1 eq 't' ? "\t" : $1/ges;
      $add->(['l', $x]); $w->[0] ||= $x =~ /\s/; next;
    }
    if ($$s =~ /\G\$?"/gc) {
      my $from = pos $$s;
      my @p = quoted($s, '"');
      my $in = substr($$s, $from, pos($$s) - $from);
      # A quote that never closes is read as text, so it can't hide the rest.
      if ($in !~ /"$/ && !$end) { pos($$s) = $from; next }
      $add->(['l', ''], @p);
      $w->[0] ||= $in =~ /\s/;
      next;
    }
    if ($$s =~ /\G\\(.)/gcs) { $add->(['l', $1]); next }
    if ($$s =~ /\G[<>]\(/gc) { $add->(['s', lex_until($s, ')')]); next }
    if (my @p = dollar($s, 0)) { $add->(@p); next }
    # (( arithmetic )), unless it holds a git command: then it's two subshells.
    if (!$w && $$s =~ /\G\(\(((?:[^()]++|\((?1)\))*+)\)\)/gc) {
      my $x = $1;
      if ($x !~ /git/) { next }
      pos($$s) -= length($x) + 3; $depth++; push @t, ['o', '(']; next;
    }
    if ($$s =~ /\G(&&|\|\||;;&?|;&|\|&|[;|()]|&(?!>))/gc) {
      my ($op, $glued) = ($1, $w && $redir && !$dup);
      $finish->();
      if ($op eq ')' && !$depth && $end) { return \@t }
      $depth++ if $op eq '(';
      $depth-- if $op eq ')' && $depth;
      push @t, ['o', $op, $glued]; next;
    }
    if ($$s =~ /\G(<<<|<<-?|&>>?|>>|>\||<>|>&|<&|[<>])/gc) {
      my $op = $1;
      $w = undef if $w && @$w == 2 && $w->[1][0] eq 'l' && $w->[1][1] =~ /^\d+$/;   # 2>
      $finish->();
      if ($op =~ /^<<-?$/) {
        $$s =~ /\G[ \t]*((?:[^\s;&|()<>'"\\]|'[^']*'|"[^"]*"|\\.)*)/gc;
        my $delim = $1;
        my $doc = { quoted => scalar($delim =~ /['"\\]/), body => '' };
        ($doc->{delim} = $delim) =~ tr/'"\\//d;
        push @docs, $doc; push @t, ['h', $doc];
      } else { $redir = $op eq '<<<' ? 'H' : 'r'; $dup = $op =~ /^[<>]&$/ }
      next;
    }
    if ($$s =~ /\G([^\s'"\\\$`;|&()<>]+)/gc) { $add->(['l', $1]); next }
    last if $$s !~ /\G(.)/gcs;
    $add->(['l', $1]);
  }
  $finish->();
  return \@t;
}

# dollar: the parts of the $ or backtick expansion at pos, or none.
sub dollar {
  my ($s, $q) = @_;
  if ($$s =~ /\G\$\(\(((?:[^()]++|\((?1)\))*+)\)\)/gc) { return (['u'], subs_in($1)) }
  if ($$s =~ /\G\$\(/gc) { return ['s', lex_until($s, ')'), $q] }
  if ($$s =~ /\G`((?:[^`\\]++|\\.)*+)`?/gcs) {
    my $x = $1; $x =~ s/\\([`\\\$])/$1/g;
    return ['s', lex($x), $q];
  }
  if ($$s =~ /\G\$(?:\{([A-Za-z_]\w*|\d+)\}|([A-Za-z_]\w*|\d))/gc) { return ['v', $1 // $2, $q] }
  if ($$s =~ /\G\$\{((?:[^{}\\]++|\\.|\{(?1)\})*+)\}/gcs) { return (['u'], subs_in($1)) }
  if ($$s =~ /\G\$[\@*#?\$!-]/gc) { return ['u'] }
  return;
}
sub subs_in { my $x = shift; pos($x) = 0; return grep { $_->[0] eq 's' } quoted(\$x, '') }

# quoted: the parts of double-quoted text up to $end, or of a whole here-document body.
sub quoted {
  my ($s, $end) = @_;
  my @p;
  while (1) {
    if ($end && $$s =~ /\G"/gc) { last }
    if ($$s =~ /\G\\\n/gc) { next }
    if ($$s =~ /\G\\([\$`"\\])/gc) { push @p, ['l', $1]; next }
    if (my @d = dollar($s, 1)) { push @p, @d; next }
    if ($$s =~ /\G([^"\\\$`]+)/gc) { push @p, ['l', $1]; next }
    last if $$s !~ /\G(.)/gcs;
    push @p, ['l', $1];
  }
  return @p;
}

sub read_doc {
  my ($s, $doc, $end) = @_;
  while ($$s =~ /\G([^\n]*)(\n|\z)/gc) {
    my ($line, $nl) = ($1, $2);
    last if $line =~ /^\t*\Q$doc->{delim}\E[ \t]*$/;
    # $(cat <<EOF ... EOF) closed on the delimiter's own line.
    if ($end && $line =~ /^\t*\Q$doc->{delim}\E[ \t]*\)/) { pos($$s) -= length($line) + length($nl) - $+[0] + 1; last }
    $doc->{body} .= "$line\n";
    last if $nl eq '';
  }
}

# ---- state ----
# dirs: where the shell can be (undef: unknown). prev, pushed: for cd - and popd. vars: the
# values a variable can have. sw: per directory, the branches a checkout or switch in this
# command can have left there ('' is the one it's on now). last: the directories of the latest,
# as one string.
sub copy { my $s = shift; return { %$s, vars => { %{ $s->{vars} } }, sw => { %{ $s->{sw} } } } }
sub merge {   # merge <state> <other>: everything possible in either, into the first
  my ($a, $b) = @_;
  $a->{$_} = [uniq(@{ $a->{$_} }, @{ $b->{$_} })] for qw(dirs prev pushed);
  for my $k (keys %{ { %{ $a->{vars} }, %{ $b->{vars} } } }) {
    my $none = $k eq 'GIT_DIR' ? '' : $ANY;
    $a->{vars}{$k} = [uniq(map { @{ $_->{vars}{$k} || [$none] } } $a, $b)];
  }
  $a->{sw}{$_} = [uniq(@{ $a->{sw}{$_} || [''] }, @{ $b->{sw}{$_} || [''] })] for keys %{ { %{ $a->{sw} }, %{ $b->{sw} } } };
  $a->{last} = '' if $a->{last} ne $b->{last};
}

# expand <word> <state>: { a => possible values, sub => holds a $( ) or a quoted space }
sub expand {
  my ($w, $st) = @_;
  my ($flag, @parts) = @$w;
  my @a = ('');
  my $split = @parts == 1 && $parts[0][0] eq 'v' && !$parts[0][2];
  for my $p (@parts) {
    my @v = $p->[0] eq 'l' ? ($p->[1]) : $p->[0] eq 'v' ? variable($p->[1], $st) : ($ANY);
    if ($p->[0] eq 's') {
      $flag = 1;
      my $in = copy($st);
      run($p->[1], $in);
      @v = output($p->[1], $st, $in);
      # An unquoted $(cd x) has always counted as a cd; it stays a possibility.
      merge($st, $in) unless $p->[2];
    }
    @a = uniq(map { my $x = $_; map { "$x$_" } @v } @a);
    @a = ($ANY) if @a > 64;
  }
  return map { { a => [$_] } } split ' ', $a[0] if $split && @a == 1 && $a[0] =~ /\s/;
  return { a => \@a, sub => $flag };
}
sub variable {
  my ($name, $st) = @_;
  return @{ $st->{vars}{$name} } if $st->{vars}{$name};
  return $ENV{HOME} if $name eq 'HOME' && length $ENV{HOME};
  return map { $_ // $ANY } @{ $st->{dirs} } if $name eq 'PWD';
  return $ANY;
}
# output <tokens> <state> <state after it ran>: what a $( ) prints, for the few that name a
# directory or branch: pwd (also after a cd), and git's own.
sub output {
  my ($t, $st, $in) = @_;
  my @w = grep { $_->[0] ne 'r' } @$t;
  return map { $_ // $ANY } @{ $in->{dirs} } if @w && literal($w[-1]) eq 'pwd' && (@w == 1 || $w[-2][0] eq 'o');
  return $ANY if grep { $_->[0] ne 'w' || grep { ref && $_->[0] eq 's' } @{ $_->[1] } } @w;
  my @f = map { expand($_->[1], $st) } @w;
  my $line = join ' ', map { $_->{a}[0] } @f;
  return map { $_ // $ANY } @{ $in->{dirs} } if $line =~ /^pwd -[LP]$/;
  return $ANY unless @f && $f[0]{a}[0] =~ $GIT;
  my $g = parse_git($st, {}, @f[1 .. $#f]) or return $ANY;
  my $q = join ' ', $g->{sub}, map { $_->{a}[0] } @{ $g->{args} };
  my @r;
  for my $at (@{ $g->{at} }) {
    my $repo = repo(@$at) or return $ANY;
    if ($q eq 'rev-parse --show-toplevel') { push @r, git($at, 'rev-parse', '--show-toplevel') }
    elsif ($q =~ /^(?:branch --show-current|rev-parse --abbrev-ref HEAD|symbolic-ref (?:-q )?--short (?:-q )?HEAD)$/) { push @r, branches($st, $at, where(@{ $g->{at} })) }
    else { return $ANY }
  }
  return @r ? uniq(@r) : $ANY;
}

# ---- git ----
my %cache;
# git <[dir, git dir]> <args>: the output lines, or none when it fails.
sub git {
  my ($at, @args) = @_;
  my $key = join "\0", @$at, @args;
  return @{ $cache{$key} } if $cache{$key};
  my @out;
  if (open my $fh, '-|', 'git', '-C', $at->[0], (length $at->[1] ? "--git-dir=$at->[1]" : ()), @args) {
    chomp(@out = <$fh>);
    @out = () unless close $fh;
  }
  $cache{$key} = \@out;
  return @out;
}
# repo: { id, branch } of the repo there; nothing outside one or before its first commit.
sub repo {
  my ($dir, $gd) = @_;
  return unless defined $dir && defined $gd;
  my ($id, $head) = git([$dir, $gd], 'rev-parse', '--absolute-git-dir', '--symbolic-full-name', 'HEAD') or return;
  return unless git([$dir, $gd], 'rev-parse', '-q', '--verify', 'HEAD');
  return { id => $id, branch => $head =~ m{^refs/heads/(.*)} ? $1 : '(detached)' };
}
# branches: the ones a commit there could land on. Where the latest switch was (all the
# directories it could have run in: $where), what it left; elsewhere, that or the current one.
sub where { return join "\n", sort map { join "\0", @$_ } @_ }
sub branches {
  my ($st, $at, $where) = @_;
  my $repo = repo(@$at) or return;
  my $key = join "\0", @$at;
  my @keys = grep { /^(.*)\0(.*)$/s && ((repo($1, $2) || {})->{id} eq $repo->{id}) } keys %{ $st->{sw} };
  my @b = $st->{last} eq $where && $st->{sw}{$key} ? @{ $st->{sw}{$key} } : ('', map { @{ $st->{sw}{$_} } } @keys);
  return uniq(map { $_ eq '' ? $repo->{branch} : $_ } @b);
}
# is_main <name>: main or master, or a name with an unreadable part or glob that could be.
sub is_main {
  my $re = join '.*', map { quotemeta } split /[$ANY*]+/, $_[0], -1;
  return grep { /^$re$/s } qw(main master);
}
sub show { my $x = shift; $x =~ s/$ANY/\$…/g; return $x }

# resolve <base> <field>: the directories it can name. One that isn't there yet
# (`mkdir -p x && cd x`) is its nearest existing parent. An unreadable $( ) keeps the base.
sub resolve {
  my ($base, $f, $cd) = @_;
  my @r;
  for (@{ $f->{a} }) {
    my $p = $_;
    $p =~ s{^~(?=/|$)}{$ENV{HOME}};
    if ($p =~ /$ANY/) { push @r, undef, ($f->{sub} ? $base : ()); next }
    if ($p !~ m{^/}) {
      if (!defined $base) { push @r, undef; next }
      $p = length $p ? "$base/$p" : $base;
    }
    if ($cd) {   # cd drops `x/..` by name; git -C follows symlinks first
      my @s;
      for (split m{/}, $p) { if ($_ eq '..') { pop @s } elsif ($_ ne '' && $_ ne '.') { push @s, $_ } }
      $p = '/' . join '/', @s;
    }
    my @m = ($p);
    if ($p =~ /[*?\[]/ && !-d $p) { @m = grep { -d } File::Glob::bsd_glob($p); @m = ($p) unless @m }
    for my $m (@m) {
      1 while !-d $m && $m =~ s{/[^/]*$}{};
      $m = '/' if $m eq '';
      push @r, $cd ? $m : Cwd::realpath($m);
    }
  }
  return uniq(@r);
}

# parse_git <state> <env> <fields after git>: { at => [[dir, git dir], ...], sub, args }
sub parse_git {
  my ($st, $env, @f) = @_;
  my @dirs = map { defined $_ ? Cwd::realpath($_) : undef } @{ $env->{dirs} || $st->{dirs} };
  my $gd = $env->{GIT_DIR} || { a => $st->{vars}{GIT_DIR} || [''] };
  my (@trees, %alias);
  while (@f) {
    my $o = $f[0]{a}[0];
    my $val = sub { $o =~ /=/ ? { %{ $f[0] }, a => [map { s/^[^=]*=//r } @{ $f[0]{a} }] } : (splice(@f, 1, 1) || { a => [''] }) };
    if ($o eq '-C') { my $v = $val->(); @dirs = uniq(map { resolve($_, $v) } @dirs) }
    elsif ($o =~ /^--git-dir(=|$)/) { $gd = $val->() }
    elsif ($o =~ /^--work-tree(=|$)/) { push @trees, $val->() }
    elsif ($o eq '-c') { my $v = $val->(); $alias{$1} = $2 if $v->{a}[0] =~ /^alias\.([^=]*)=(.*)/s }
    elsif ($o =~ /^--(?:namespace|exec-path|super-prefix|config-env|attr-source)$/) { $val->() if $o ne '--exec-path' || @f > 2 }
    elsif ($o !~ /^-/ && $o ne $ANY) { last }
    shift @f;
  }
  return unless @f;
  # git finds the repo from the directory, not the work tree; both count.
  @dirs = uniq(@dirs, map { my $t = $_; map { resolve($_, $t) } @dirs } @trees);
  ask('Too many directories to check for main. Split the command, or confirm.') if @dirs > 200;
  my @at;
  for my $d (@dirs) {
    for my $g (@{ $gd->{a} }) {
      my $p = $g =~ s{^~(?=/|$)}{$ENV{HOME}}r;
      if ($p =~ /$ANY/) { push @at, [$d, undef] }
      elsif ($p eq '') { push @at, [$d, ''] }
      elsif ($p =~ m{^/}) { push @at, [$d // '/', $p] }
      else { push @at, [$d, defined $d ? "$d/$p" : undef] }
    }
  }
  my $sub = shift(@f)->{a}[0];
  return { at => \@at, sub => $sub, args => \@f, alias => $alias{$sub} };
}

sub git_command {
  my ($st, $env, @f) = @_;
  my $g = parse_git($st, $env, @f) or return;
  my ($sub, @args) = ($g->{sub}, @{ $g->{args} });
  if (defined(my $x = $g->{alias})) {   # -c alias.ci=commit
    my $in = copy($st);
    $in->{dirs} = [uniq(map { $_->[0] } @{ $g->{at} })];
    if ($x =~ s/^!//) { return run(lex($x), $in) }
    return git_command($in, {}, (map { { a => [$_] } } split ' ', $x), @args);
  }
  if ($sub eq 'checkout' || $sub eq 'switch') { return switch_branch($st, $g, map { $_->{a} } @args) }
  if ($sub eq 'submodule') {
    shift @args while @args && $args[0]{a}[0] ne 'foreach';
    shift @args;
    shift @args while @args && $args[0]{a}[0] =~ /^-/;
    my $in = copy($st);
    $in->{dirs} = [uniq(map { $_->[0] } @{ $g->{at} })];
    return run(lex(join ' ', map { $_->{a}[0] } @args), $in);
  }
  return unless $sub =~ $WRITES;
  return push_command($st, $g, @args) if $sub eq 'push';
  my %has = map { $_ => 1 } map { @{ $_->{a} } } @args;
  return if $sub ne 'commit' && grep { $has{$_} } qw(--abort --quit);
  return if $sub =~ /^(?:cherry-pick|revert)$/ && ($has{'-n'} || $has{'--no-commit'});
  return if $sub eq 'pull' && $has{'--ff-only'};
  my @names = grep { !/^-/ } map { $_->{a}[0] } @args;
  for my $at (@{ $g->{at} }) {
    for my $b (branches($st, $at, where(@{ $g->{at} }))) {
      next unless is_main($b);
      if ($b =~ /$ANY/) { ask("Can't tell which branch this git $sub is on after the checkout. Name the branch, or confirm it isn't main.") }
      next if $sub eq 'merge' && $has{'--ff-only'} && @names == 1 && $names[0] =~ /^(?:(?:origin|upstream)\/\Q$b\E|\@\{u(?:pstream)?\})$/;
      next if $sub eq 'pull' && !$has{'--no-ff'} && fast_forwards($at, $b, @names);
      if ($sub eq 'commit') { ask("On $b. Commit on a branch instead (<type>/<short-description>), or confirm.") }
      ask("This git $sub writes to $b. Run it on a branch instead (<type>/<short-description>), or confirm.");
    }
  }
}

# fast_forwards <at> <branch> <pull's names>: a pull of the branch's own remote copy, with no
# local commits, can't make one.
sub fast_forwards {
  my ($at, $b, $remote, @refs) = @_;
  return if @refs > 1 || (@refs && $refs[0] ne $b);
  my ($up) = @refs ? "refs/remotes/$remote/$b" : git($at, 'rev-parse', '--symbolic-full-name', "$b\@{upstream}");
  return unless $up =~ m{^refs/remotes/[^/]+/\Q$b\E$};
  my ($ahead) = git($at, 'rev-list', '--count', "$up..refs/heads/$b", '--');
  return $ahead eq '0';
}

sub push_command {
  my ($st, $g, @args) = @_;
  my (@pos, $delete, $all);
  while (my $f = shift @args) {
    my $o = $f->{a}[0];
    if ($o eq '--delete' || $o =~ /^-[a-z]*d[a-z]*$/) { $delete = 1 }
    elsif ($o =~ /^--(?:all|mirror|branches)$/) { $all = 1 }
    elsif ($o =~ /^(?:-o|--push-option|--repo|--receive-pack|--exec)$/) { shift @args }
    elsif ($o !~ /^-/) { push @pos, $f }
  }
  my (undef, @refs) = @pos;
  for my $at (@{ $g->{at} }) {
    # Outside a repo (or before its first commit) nothing is pushed; an unknown one may be.
    next if defined $at->[0] && defined $at->[1] && !repo(@$at);
    my @b = branches($st, $at, where(@{ $g->{at} }));
    ask('This pushes every branch, main included. Name the branch to push, or confirm.') if $all;
    my @dst;
    if (!@refs) { @dst = (@b, map { configured($at, $_) } @b) unless $delete }
    for my $r (map { @{ $_->{a} } } @refs) {
      (my $x = $r) =~ s/^\+//;
      if ($x eq ':') { ask('This pushes every matching branch, main included. Name the branch to push, or confirm.') }
      my $d = $x =~ s/.*://sr;
      my $drop = $delete || $x =~ /^:/;
      if ($d eq 'HEAD' || $d eq '@') { push @dst, @b; next }
      push @dst, configured($at, $d) if $x !~ /:/ && !$drop;
      $d =~ s{^(?:refs/)?heads/}{};
      push @dst, $d unless $drop && $d =~ /$ANY/;   # a loop over old branches
    }
    for my $d (@dst) {
      next unless is_main($d);
      if ($d =~ /$ANY/) { ask("Can't tell which branch this pushes to (" . show($d) . "). Name the branch, or confirm it isn't main.") }
      if ($d =~ /\*/) { ask("This pushes every branch matching $d, main included. Name the branch to push, or confirm.") }
      ask($delete ? "This deletes $d on the remote. Confirm to delete it." : "This pushes to $d. Push a branch instead (<type>/<short-description>), or confirm.");
    }
  }
}
# configured <at> <branch>: where git's config sends it when that isn't its own name
# (push.default=upstream, remote.<name>.push).
sub configured {
  my ($at, $b) = @_;
  return if $b =~ /$ANY|\*/ || !defined $at->[0] || !defined $at->[1];
  my ($ref) = git($at, 'rev-parse', '--symbolic-full-name', "$b\@{push}");
  return $ref =~ m{^refs/remotes/[^/]+/(.*)} ? $1 : ();
}

sub switch_branch {
  my ($st, $g, @args) = @_;
  my (@new, @word, $track, $paths, $detach);
  while (my $a = shift @args) {
    my $o = $a->[0];
    if ($o =~ /^(?:-[bc]|--orphan)$/) { @new = map { $_ eq $ANY ? '(new)' : $_ } @{ shift(@args) || [] } }   # -b can't replace main
    elsif ($o =~ /^-[BC]$/) { @new = @{ shift(@args) || [] } }
    elsif ($o =~ /^(?:-t|--track)/) { $track = 1 }
    elsif ($o eq '-d' || $o eq '--detach') { @new = ('(detached)') }
    elsif ($o eq '--') { $paths = 1; last }
    elsif ($o eq '-') { @word = ('@{-1}') unless @word }
    elsif ($o !~ /^-/) { @word = @$a unless @word }
  }
  my $tried = $st->{tried};
  $st->{tried} = undef;
  my $where = where(@{ $g->{at} });
  my $switched = @new || ($track && @word) || grep { is_main($_) } @word;
  for my $at (@{ $g->{at} }) {
    next unless repo(@$at);
    my $key = join "\0", @$at;
    my @b = @new;
    if (!@b && $track && @word) { @b = map { s{^[^/]*/}{}r } @word }
    if (!@b && !$paths) {
      $st->{tried} = [@word];
      for my $w (@word) {
        if ($w eq '@{-1}') {   # the branch before; earlier switches here may have changed it
          push @b, branches($st, $at, $where), map { m{^refs/heads/(.*)} ? $1 : () } git($at, 'rev-parse', '--symbolic-full-name', '@{-1}');
        } elsif ($w =~ /$ANY|\@\{/) { push @b, branches($st, $at, $where), $ANY if is_main($w =~ s/\@\{.*/$ANY/sr) }
        elsif (is_main($w) || git($at, 'show-ref', '--verify', "refs/heads/$w") || git($at, 'for-each-ref', '--format=x', "refs/remotes/*/$w")) { push @b, $w }
        elsif (@word > 1) { push @b, branches($st, $at, $where) }
      }
    }
    next unless @b;
    # A switch right after `>file;` has never counted; the current branch stays possible.
    push @b, branches($st, $at, $where) if $st->{glued};
    # `git switch x || git switch -c x`: it's on x either way.
    if ($st->{or} && $tried) { push @b, grep { !/$ANY|\@/ } @$tried }
    $st->{switched} = 1 if $st->{or} && $tried;
    $st->{sw}{$key} = [uniq(@b)];
    $switched = 1;
  }
  $st->{last} = $where if $switched;
}

# ---- following the command ----
sub run {
  my ($tokens, $st) = @_;
  my (@seg, @stack, $prev, $test, $func, $glued);
  for my $t (@$tokens, ['o', ';']) {
    if ($t->[0] eq 'c') { comment($t->[1], $st); next }
    if ($t->[0] ne 'o') { push @seg, $t; next }
    my $op = $t->[1];
    if (!@seg && $op eq "\n" && $prev =~ /^(?:&&|\|\||\|&?)$/) { next }
    if (@seg) {
      my $maybe = $prev =~ /^\|/ || $op =~ /^(?:\||\|&|&)$/ || ($prev eq '&&' && $test);
      my $before = $maybe ? copy($st) : undef;
      my $depth = @stack;
      $st->{or} = $prev eq '||';
      $st->{glued} = $glued;
      $st->{switched} = 0;
      $st->{piped} = '' unless $prev =~ /^\|&?$/;
      my $name = simple($st, \@stack, $func, $prev, $op, @seg);
      merge($st, $before) if $maybe && @stack <= $depth && !($st->{switched} && $prev eq '||' && $op !~ /^(?:\||\|&|&)$/);
      $test = $name =~ /^(?:\[\[?|test)$/;
      $func = 0;
    }
    if ($op eq '(') { push @stack, ['(', copy($st)] }
    elsif ($op eq ')') {
      # What a subshell did can't leave it, but it has always counted; it stays a possibility.
      if (@stack && $stack[-1][0] eq '(') { merge($st, pop(@stack)->[1]) }
      $func = 1 if $prev eq '(' && !@seg;
    }
    elsif ($op =~ /^;[;&]/) { merge($st, $stack[-1][1]) if @stack }
    $prev = $op unless $func && $op eq "\n";
    $glued = $t->[2];
    @seg = ();
  }
}

# The part of a comment after a separator has always been read; it still is.
sub comment {
  my ($text, $st) = @_;
  run(lex($text), copy($st)) if $text =~ s/^[^;&|(){}]*[;&|(){}]//;
}

my %OPENS = map { $_ => 1 } qw(if while until for select case);
my %CLOSES = (fi => qr/^if$/, done => qr/^(?:while|until|for|select)$/, esac => qr/^case$/, '}' => qr/^\{/);
sub literal { my $w = shift; return $w && $w->[0] eq 'w' && @{ $w->[1] } == 2 && $w->[1][1][0] eq 'l' ? $w->[1][1][1] : '' }

# simple: one simple command (or the reserved words around it). Returns its name.
sub simple {
  my ($st, $stack, $func, $prev, $op, @seg) = @_;
  my @docs = grep { $_->[0] =~ /^[hH]$/ } @seg;
  expand($_->[1], $st) for grep { $_->[0] eq 'r' } @seg;
  @seg = grep { $_->[0] eq 'w' } @seg;
  while (@seg) {
    my $k = literal($seg[0]);
    if ($OPENS{$k}) {
      push @$stack, [$k, copy($st)];
      if ($k =~ /^(?:for|select)$/) {
        my $v = literal($seg[1]);
        my @vals = map { @{ $_->{a} } } map { expand($_->[1], $st) } @seg[3 .. $#seg];
        $st->{vars}{$v} = [@vals && @vals <= 64 ? uniq(@vals) : $ANY] if length $v;
        return $k;
      }
      if ($k eq 'case') { expand($_->[1], $st) for @seg; return $k }
    }
    elsif ($k eq '{') { push @$stack, [$func || $prev =~ /^\|/ ? '{maybe' : '{', copy($st)] }
    elsif ($CLOSES{$k}) {
      if (@$stack && $stack->[-1][0] =~ $CLOSES{$k}) {
        my $b = pop @$stack;
        merge($st, $b->[1]) unless $b->[0] eq '{' && $op !~ /^(?:\||\|&|&)$/;
      }
    }
    elsif ($k eq 'else' || $k eq 'elif') { merge($st, $stack->[-1][1]) if @$stack }
    elsif ($k eq 'function') { shift @seg; $func = 1 }
    elsif ($k !~ /^(?:then|do|!)$/) { last }
    shift @seg;
  }
  my @f = map { expand($_->[1], $st) } @seg;
  my @text;
  for (@docs) {
    if ($_->[0] eq 'H') { push @text, map { @{ $_->{a} } } expand($_->[1], $st); next }
    my $doc = $_->[1];
    push @text, $doc->{body};
    my $b = $doc->{body}; pos($b) = 0;
    if (!$doc->{quoted}) { expand([0, $_], $st) for grep { $_->[0] eq 's' } quoted(\$b, '') }
    # The body under a delimiter like '---' has always been read; it still is.
    run(lex($b), copy($st)) if $doc->{delim} !~ /^[A-Za-z_]/;
  }
  my $piped = $st->{piped};
  # What `echo ... | sh` would run.
  (my $said = join ' ', map { $_->{a}[0] } @f[1 .. $#f]) =~ s/\\n/\n/g;
  $st->{piped} = join "\n", ($f[0] && $f[0]{a}[0] =~ /^(?:echo|printf)$/ ? $said : ()), @text, ($f[0] && $f[0]{a}[0] =~ /^(?:echo|printf)$/ ? () : $piped);
  return command($st, [@text, length $piped ? $piped : ()], @f);
}

sub assign {
  my ($st, @f) = @_;
  for my $f (@f) {
    my ($n) = $f->{a}[0] =~ /^([A-Za-z_]\w*)\+?=/ or next;
    $st->{vars}{$n} = [uniq(map { /^\w+=(.*)/s ? $1 : $ANY } @{ $f->{a} })];
  }
}

# command <state> <scripts on stdin> <fields>: follow one command through its wrappers.
sub command {
  my ($st, $stdin, @f) = @_;
  my $env = {};
  my $ASSIGN = qr/^[A-Za-z_]\w*\+?=/;
  my $setenv = sub { $env->{GIT_DIR} = { a => [map { s/^GIT_DIR=//r } @{ $_[0]{a} }] } if $_[0]{a}[0] =~ /^GIT_DIR=/ };
  my @set;
  while (@f && $f[0]{a}[0] =~ $ASSIGN) { $setenv->($f[0]); push @set, shift @f }
  if (!@f) { assign($st, @set); return '' }
  my $name = '';
  while (@f) {
    my ($cmd) = grep { $_ =~ $GIT } @{ $f[0]{a} };
    $cmd //= $f[0]{a}[0];
    ($name = $cmd) =~ s{.*/}{}s;
    shift @f;
    if ($cmd =~ $GIT) { git_command($st, $env, @f); return $name }
    if ($cmd =~ $SHELL) { shell($st, $env, $stdin, @f); return $name }
    if ($name =~ /^(?:cd|pushd|popd)$/) { change_dir($st, $name, @f); return $name }
    if ($name =~ /^(?:export|declare|typeset|local|readonly)$/) { assign($st, @f); return $name }
    if ($name eq 'unset') { delete $st->{vars}{ $_->{a}[0] } for @f; return $name }
    if ($name eq 'read' || $name eq 'mapfile') { $st->{vars}{ $_->{a}[0] } = [$ANY] for @f; return $name }
    if ($name eq 'eval') { run(lex(join ' ', map { $_->{a}[0] } @f), $st); return $name }
    if ($name eq 'watch') {
      shift @f while @f && $f[0]{a}[0] =~ /^-/ && ($f[0]{a}[0] !~ /^-n$/ || splice(@f, 1, 1));
      my $in = copy($st);
      run(lex(join ' ', map { $_->{a}[0] } @f), $in); return $name;
    }
    return $name unless $name =~ /^(?:env|sudo|doas|command|builtin|exec|nohup|time|timeout|nice|ionice|stdbuf|setsid|caffeinate|xargs|find)$/;
    # A wrapper: on to the next command it could run, past its options and their values.
    my @start;
    if ($name eq 'find') { for (@f) { last if $_->{a}[0] =~ /^[-(!]/; push @start, $_ } }
    while (@f) {
      my $o = $f[0]{a}[0];
      last if $o =~ $GIT || $o =~ $SHELL || $o =~ m{(?:^|/)(?:cd|pushd|popd|eval|env|sudo|doas|command|builtin|exec|nohup|time|timeout|nice|xargs|find|watch)$};
      my $x = shift @f;
      $setenv->($x);
      my $dir;
      if ($name eq 'env' && $o =~ /^(?:-S|--split-string)$/ && @f) { run(lex(join ' ', map { $_->{a}[0] } @f), copy($st)); return $name }
      if ($o =~ /^--chdir=/) { $dir = { %$x, a => [map { s/^--chdir=//r } @{ $x->{a} }] } }
      elsif ($o eq '--chdir' || ($name eq 'env' && $o eq '-C') || ($name eq 'sudo' && $o eq '-D')) { $dir = shift @f }
      elsif (($name eq 'env' && $o =~ /^-C./) || ($name eq 'sudo' && $o =~ /^-D./)) { $dir = { %$x, a => [map { substr $_, 2 } @{ $x->{a} }] } }
      elsif ($o eq '-execdir') { $env->{dirs} = [uniq(@{ $st->{dirs} }, map { my $s = $_; map { resolve($_, $s) } @{ $st->{dirs} } } @start)] }
      $env->{dirs} = [uniq(map { resolve($_, $dir) } @{ $env->{dirs} || $st->{dirs} })] if $dir;
    }
    if ($name =~ /^(?:xargs|find)$/) { for (@f) { $_ = { %$_, a => [map { s/\{\}/$ANY/gr } @{ $_->{a} }] } if $_->{a}[0] !~ /\s/ } }
  }
  return $name;
}

sub shell {
  my ($st, $env, $stdin, @f) = @_;
  my $in = copy($st);
  $in->{dirs} = $env->{dirs} if $env->{dirs};
  $in->{vars}{GIT_DIR} = $env->{GIT_DIR}{a} if $env->{GIT_DIR};
  my @scripts = @$stdin;
  for my $i (0 .. $#f) {
    my $o = $f[$i]{a}[0];
    if ($o =~ /^--command=(.*)/s) { @scripts = ($1); last }
    next unless $o =~ /^-[a-zA-Z]*c[a-zA-Z]*$/ || $o eq '--command';
    @scripts = $f[$i + 1] ? @{ $f[$i + 1]{a} } : ();
    my $n = 0;
    $in->{vars}{ $n++ } = $_->{a} for @f[$i + 2 .. $#f];
    last;
  }
  run(lex($_), copy($in)) for @scripts;
}

sub change_dir {
  my ($st, $name, @f) = @_;
  my @from = @{ $st->{dirs} };
  my $opts;
  while (@f && $f[0]{a}[0] =~ /^-./) { $opts = 1; shift @f }
  my @to;
  if ($name eq 'popd') { @to = uniq(@{ $st->{prev} }, @{ $st->{pushed} }) }
  elsif (@f && $f[0]{a}[0] eq '-') { @to = uniq(@from, @{ $st->{prev} }) }
  elsif (!@f && $name eq 'pushd') { @to = uniq(@from, @{ $st->{pushed} }) }
  else { my $t = $f[0] || { a => [$ENV{HOME}] }; @to = uniq(map { resolve($_, $t, 1) } @from) }
  push @to, @from if $opts;
  $st->{pushed} = [uniq(@from, @{ $st->{pushed} })] if $name eq 'pushd';
  $st->{prev} = \@from if $name ne 'popd';
  $st->{dirs} = [uniq(@to)];
  ask('Too many directories to check for main. Split the command, or confirm.') if @to > 200;
}

run(lex($command), { dirs => [$base], prev => [$base], pushed => [], vars => {}, sw => {}, last => '', piped => '' });
PERL

reason=$(jq -j '(.cwd // ""), "\u0000", (.tool_input.command // "")' <<<"$input" 2>/dev/null | perl -e "$guard" 2>/dev/null) || exit 0
[[ -n "$reason" ]] || exit 0
jq -cn --arg r "$reason" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}' 2>/dev/null
exit 0
