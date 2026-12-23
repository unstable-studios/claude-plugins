#!/bin/bash
# PreToolUse hook (Bash): ask before a command writes to main/master.
# Auto mode's own rules cover destructive commands (force push, reset --hard, rm -rf of
# things you didn't ask for); this covers the house rule they don't: no work on main.
#
# Two readings of the command, and either one can ask:
# 1. first_reading splits it with regexes and judges `git commit` and `git push`. It's kept
#    as it was, so nothing it asks about goes silent. Some of its asks are false.
# 2. The Perl reader parses it as the shell would (quotes, $( ), here-documents, sh -c strings)
#    and follows it in order, tracking which directories, branches and variable values are
#    possible. It judges every command that commits or pushes, where it runs. A branch or a
#    push's destination that can't be known (a switch that may not have run, a config change)
#    is its own value, $ANY, and asks.
# README.md, "guard-main-branch", lists what asks and what isn't covered.
#
# Needs jq and perl (core modules only). bash 3.2 (macOS): no associative arrays, and no
# `set -u` (an empty "${a[@]}" is unbound). Bad input or a missing tool exits 0 with no output.
# A reader that breaks off asks, and so does one that isn't done in 3 s: the hook's 5 s timeout
# would let the command through.
set -o pipefail

input=$(cat 2>/dev/null) || exit 0

# ---- first reading ----
# It judges each `git commit` and `git push` where it runs: a `cd`/`pushd` or `git -C`/
# `--work-tree`/`--git-dir` earlier in the command moves it, a `git checkout`/`git switch` sets
# its branch, and a push that names its branches is judged by those names. Sets hit.
resolve() { # resolve <dir> <path>: absolute path, or empty when it can't be known. A literal
  # path that doesn't exist yet (`mkdir -p x && cd x`) resolves to its nearest existing parent.
  local p="$2"
  p=${p/#\~/$HOME}; p=${p//\$\{HOME\}/$HOME}; p=${p//\$HOME/$HOME}
  [[ "$p" == *'$'* || "$p" == *'`'* || -z "$p" ]] && return 0
  [[ "$p" == /* ]] || p="$1/$p"
  while [[ ! -d "$p" && "$p" == */* ]]; do p=${p%/*}; done
  (cd "${p:-/}" 2>/dev/null && pwd -P) || true
}
is_main() { [[ "$1" == main || "$1" == master ]]; }
# look <git args>: run git in $gdir/$gitdir. Sets OUT and returns its status, asking git once per
# repo: directories of one repo share the answer.
KEYS=() OUTS=() CODES=()
seen() { # seen <key>: OUT and CODE from before
  local i
  for ((i = 0; i < ${#KEYS[@]}; i++)); do
    [[ "${KEYS[i]}" == "$1" ]] && { OUT=${OUTS[i]} CODE=${CODES[i]}; return 0; }
  done
  return 1
}
keep() { KEYS+=("$1") OUTS+=("$OUT") CODES+=("$CODE"); }
look() {
  local key="$gdir|$gitdir|$*" at=$gdir
  seen "$key" && return "$CODE"
  if [[ -z "$gitdir$GIT_DIR" ]]; then
    # Up to the directory with .git (or HEAD, in a bare repo), where git would end up too.
    at=$(cd "$gdir" 2>/dev/null && pwd -P)
    while [[ -n "$at" && ! -e "$at/.git" && ! -f "$at/HEAD" ]]; do at=${at%/*}; done
  fi
  if [[ -z "$at" ]]; then OUT="" CODE=1
  elif ! seen "$at|$gitdir|$*"; then
    OUT=$(git -C "$at" ${gitdir:+--git-dir="$gitdir"} "$@" 2>/dev/null); CODE=$?
    keep "$at|$gitdir|$*"
  fi
  keep "$key"
  return "$CODE"
}

first_reading() {
grep -qE 'git.*(commit|push)' <<<"$command" || return 0
# 1. Join `\` line continuations. 2. Drop heredoc bodies (`<<EOF`, `<<-'EOF'`; not `<<<`
# here-strings or `$((1<<n))`). 3. Quoted spans, which may cross lines: kept without quotes
# when they hold no whitespace, so `cd "$HOME/x"` still resolves, else replaced by Q, so a
# message can't read as a command. 4. Drop redirections (`2>&1`, `>/tmp/x`, `&>log`).
# 5. One simple command per line: split on && || ; | & ( ) { } and newlines.
segments=$(printf '%s\n' "$command" | perl -0777 -pe '
  s/\\\n/ /g;
  my $out = ""; my $skip = "";
  for my $l (split /(?<=\n)/) {
    if ($skip ne "") { $skip = "" if $l =~ /^\t*\Q$skip\E[ \t]*\n?$/; next }
    $out .= $l;
    $skip = $1 if $l =~ /(?:^|[^<])<<-?[ \t]*["\x27]?([A-Za-z_][A-Za-z_0-9]*)/ && $l !~ /\$\(\([^)]*<<\Q$1\E/;
  }
  $_ = $out;
  s/"((?:[^"\\]|\\.)*)"|\x27([^\x27]*)\x27/my $s = defined $1 ? $1 : $2; $s =~ m{\s} ? "Q" : $s/ge;
  s/[0-9]*[<>]&[0-9-]+|&>>?\s*\S+|[0-9]*(?:>>?|<)\s*\S+//g;
  s/&&|\|\||[;|&(){}]/\n/g;
' 2>/dev/null) || return 0

dir=$base prev=$base
sw_dir="" sw_branch=""   # the last checkout/switch earlier in this command (bash 3.2: no maps)
while IFS= read -r seg; do
  ((SECONDS < 4)) || return 0   # already asked
  read -ra w <<<"$seg" || continue
  # Look through keywords, assignments and wrappers to the command itself.
  while ((${#w[@]})); do
    case "${w[0]}" in
      do|then|else|elif|if|while|until|!|time|command|builtin|exec|nohup|sudo|env|nice|xargs) w=("${w[@]:1}") ;;
      timeout) w=("${w[@]:2}") ;;
      -*|[A-Za-z_]*=*) w=("${w[@]:1}") ;;   # options of a wrapper, VAR=x
      *) break ;;
    esac
  done
  ((${#w[@]})) || continue
  case "${w[0]}" in
    cd|pushd) prev=$dir; [[ -n "$dir" ]] && dir=$(resolve "$dir" "${w[1]:-$HOME}"); continue ;;
    popd) dir=$prev; continue ;;
    git|*/git) ;;
    *) continue ;;
  esac
  # git's own options before the subcommand.
  gdir=$dir gitdir="" i=1
  while ((i < ${#w[@]})); do
    case "${w[i]}" in
      -C|--work-tree) [[ -n "$gdir" ]] && gdir=$(resolve "$gdir" "${w[i+1]}"); i=$((i+2)) ;;
      --work-tree=*) [[ -n "$gdir" ]] && gdir=$(resolve "$gdir" "${w[i]#*=}"); i=$((i+1)) ;;
      --git-dir) gitdir=$(resolve "$gdir" "${w[i+1]}"); [[ -n "$gitdir" ]] || gdir=""; i=$((i+2)) ;;
      --git-dir=*) gitdir=$(resolve "$gdir" "${w[i]#*=}"); [[ -n "$gitdir" ]] || gdir=""; i=$((i+1)) ;;
      -c|--namespace|--exec-path|--super-prefix|--config-env) i=$((i+2)) ;;
      -*) i=$((i+1)) ;;
      *) break ;;
    esac
  done
  sub=${w[i]}; args=("${w[@]:i+1}")
  [[ -n "$gdir" ]] || continue
  case "$sub" in
    checkout|switch)
      # A branch only: the value of -b/-B/-c/-C/--orphan, the branch -t makes from a remote
      # one, or a word naming main/master or a local or remote branch, with no `--` paths.
      new="" track="" word="" paths=""
      for ((j = 0; j < ${#args[@]}; j++)); do
        a=${args[j]}
        case "$a" in
          -b|-B|-c|-C|--orphan) new=${args[j+1]}; j=$((j+1)) ;;
          -t|--track) track=1 ;;
          -d|--detach) new="(detached)" ;;
          --) paths=1; break ;;
          -*) ;;
          *) [[ -z "$word" ]] && word=$a ;;
        esac
      done
      if [[ -n "$new" ]]; then sw_dir=$gdir sw_branch=$new
      elif [[ -n "$track" && -n "$word" ]]; then sw_dir=$gdir sw_branch=${word#*/}
      elif [[ -n "$word" && -z "$paths" ]] &&
        { is_main "$word" || look show-ref -q --verify "refs/heads/$word" || { look for-each-ref --format=x "refs/remotes/*/$word" && [[ -n "$OUT" ]]; }; }; then
        sw_dir=$gdir sw_branch=$word
      fi ;;
    commit|push)
      look rev-parse -q --verify HEAD || continue
      if [[ "$sw_dir" == "$gdir" ]]; then current=$sw_branch; else look branch --show-current; current=$OUT; fi
      if [[ "$sub" == commit ]]; then
        is_main "$current" && { hit=$current; break; }
        continue
      fi
      # push: remote, then refspecs; --delete names branches; -o/--repo take a value.
      pos=() delete="" all=""
      for ((j = 0; j < ${#args[@]}; j++)); do
        case "${args[j]}" in
          -d|--delete) delete=1 ;;
          --all|--mirror|--branches) all=1 ;;
          -o|--push-option|--repo|--receive-pack|--exec) j=$((j+1)) ;;
          -*) ;;
          *) pos+=("${args[j]}") ;;
        esac
      done
      if [[ -n "$all" ]]; then hit=main; break; fi
      if ((${#pos[@]} < 2)); then
        [[ -z "$delete" ]] && is_main "$current" && { hit=$current; break; }
        continue
      fi
      for r in "${pos[@]:1}"; do
        r=${r#+}; dst=${r##*:}
        [[ "$dst" == HEAD || "$dst" == @ ]] && dst=$current
        dst=${dst#refs/heads/}
        is_main "$dst" && { hit=$dst; break 2; }
      done ;;
  esac
done <<<"$segments"
}
# ---- the reader ----
IFS= read -r -d '' reader <<'PERL'
use strict;
use Cwd ();
use File::Glob ();
no warnings;

# ANY stands for text only the shell could work out, and for a branch or a push's destination
# that can't be known. As a branch it could be main, so it asks. OTHER is a branch that isn't main.
my ($ANY, $OTHER) = ("\1", '(a branch)');
my $GIT = qr{(?:^|/)git$};
my $SHELL = qr{(?:^|/)(?:ba|z|da|k)?sh$|(?:^|/)su$};
my $WRITES = qr/^(?:commit|push|merge|cherry-pick|revert|am|pull|subtree)$/;
open STDERR, '>', '/dev/null';
alarm 4;   # already asked
$ENV{GIT_OPTIONAL_LOCKS} = 0;

my ($base, $command) = split /\0/, do { local $/; <STDIN> }, 2;
$command =~ tr/\0\1//d;
(my $bare = $command) =~ s/\\\n//g;
$bare =~ tr/'"\\//d;
exit unless $bare =~ /git/ && $bare =~ /commit|push|merge|cherry-pick|revert|am|pull|subtree/;
# The command is followed twice. The first time only looks for changes to git config, a remote or an
# upstream, anywhere in it: with one, where a push goes and what a pull does can't be known.
my ($looking, $changed) = (1, 0);
my $missed;   # resolve had to settle for a parent directory
my $SETTING = qr/^(?:(?:push|core)$|push\.default|core\.worktree|(?:pull|merge|branch|remote|rebase|url|include|includeif)\b)|$ANY/i;
my $CONFIG_ENV = qr/^(?:GIT_CONFIG\w*|HOME|XDG_CONFIG_HOME)$/;
# A path to a git config file or to HEAD, also inside longer text such as a script.
my $CONFIG_FILE = qr{(?<![\w-])(?:\.gitconfig|etc/gitconfig|\.config/git/config|\.git/(?:[\w./-]*/)?(config(?:\.worktree)?|HEAD))(?![\w-]|\.\w)};
$base = Cwd::getcwd() unless length $base && -d $base;

sub ask { return if $looking; print $_[0]; exit }
# setting <key[=value]...>: is one of them a setting that moves a push or changes a pull?
sub setting { return scalar grep { s/=.*//sr =~ $SETTING } @_ }
sub uniq { my %s; grep { !$s{$_ // "\0"}++ } @_ }

# ---- reading ----
# lex returns tokens: [w, word], [o, operator], [h, here-document], [H, here-string word],
# [r, redirection target]. A word is a list of parts: [l, text], [v, variable],
# [s, tokens of a substitution, quoted], [u] (unreadable); its first element is a flag: a
# quoted part has a space.
sub lex { my $s = shift; pos($s) = 0; return lex_until(\$s, '') }

sub lex_until {
  my ($s, $end) = @_;
  my (@t, $w, @docs, $redir, $depth, $case);
  my $add = sub { $w ||= [0]; push @$w, grep { $_ } @_ };
  my $finish = sub {
    return unless $w;
    my $t = [$redir || 'w', $w];
    # In case ... esac, the `)` after a pattern doesn't close a $( ).
    if (!@t || $t[-1][0] eq 'o' || literal($t[-1]) =~ /^(?:then|do|else|elif|if|while|until|!|\{)$/) {
      $case++ if literal($t) eq 'case';
      $case-- if literal($t) eq 'esac' && $case;
    }
    push @t, $t; $redir = ''; $w = undef;
  };
  while (1) {
    if ($$s =~ /\G\\\n/gc) { next }
    if ($$s =~ /\G[ \t\r]+/gc) { $finish->(); next }
    if ($$s =~ /\G\n/gc) {
      $finish->(); push @t, ['o', "\n"];
      read_doc($s, $_, $end) for splice @docs;
      next;
    }
    if (!$w && $$s =~ /\G#[^\n]*/gc) { next }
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
    # (( arithmetic )). One with a git command in it may be two subshells, which run it, or not.
    if (!$w && $$s =~ /\G\(\(((?:[^()]++|\((?1)\))*+)\)\)/gc) {
      my $x = $1;
      if ($x !~ /git/) { next }
      pos($$s) -= length($x) + 3; $depth++; push @t, ['w', [0, ['l', ':']]], ['o', '||'], ['o', '(']; next;
    }
    if ($$s =~ /\G(&&|\|\||;;&?|;&|\|&|[;|()]|&(?!>))/gc) {
      my $op = $1;
      $finish->();
      if ($op eq ')' && !$depth && $end && !$case) { return \@t }
      $depth++ if $op eq '(';
      $depth-- if $op eq ')' && $depth;
      push @t, ['o', $op]; next;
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
      } else { $redir = $op eq '<<<' ? 'H' : $op =~ /^<&?$/ ? 'R' : 'r' }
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
  if ($$s =~ /\G\$(?:[\@*]|\{[\@*]\})/gc) { return ['v', '@', $q] }
  if ($$s =~ /\G\$[#?\$!-]/gc) { return ['u'] }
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
# values a variable can have. on: per repo, where a switch in this command left it:
# { b => the branch, was => the one before, where => the repos that switch was for }.
# pend: the state before an `&&` command that may not have run, until its list ends.
sub copy { my $s = shift; return { %$s, vars => { %{ $s->{vars} } }, on => { %{ $s->{on} } } } }
# either <branch> <branch>: what's known when it's one of the two.
sub either { my ($x, $y) = @_; return $x eq $y ? $x : is_main($x) || is_main($y) ? $ANY : $OTHER }
my %disk;   # repo id => the branch it's on now
sub merge_on {
  my ($a, $b) = @_;
  for my $id (keys %{ { %{ $a->{on} }, %{ $b->{on} } } }) {
    my ($x, $y) = map { $_->{on}{$id} || { b => $disk{$id}, was => $ANY, where => $id } } $a, $b;
    next if $x == $y;
    my ($bx, $by) = map { $_->{where} eq $id ? $_->{b} : either($_->{b}, $disk{$id}) } $x, $y;
    my $same = $x->{where} eq $y->{where} && $x->{b} eq $y->{b};
    $a->{on}{$id} = { b => $same ? $x->{b} : either($bx, $by), where => $same ? $x->{where} : $id, was => $x->{was} eq $y->{was} ? $x->{was} : $ANY };
  }
}
sub merge {   # merge <state> <other>: what's known when it's either, into the first
  my ($a, $b) = @_;
  $a->{$_} = [uniq(@{ $a->{$_} }, @{ $b->{$_} })] for qw(dirs prev pushed);
  merge_vars($a, $b);
  merge_on($a, $b);
}
sub merge_vars {
  my ($a, $b) = @_;
  delete $a->{args} if words($a->{args}) ne words($b->{args});
  for my $k (keys %{ { %{ $a->{vars} }, %{ $b->{vars} } } }) {
    my $none = $k eq 'GIT_DIR' ? '' : $ANY;
    $a->{vars}{$k} = [uniq(map { @{ $_->{vars}{$k} || [$none] } } $a, $b)];
  }
}

sub words { return join "\n", map { join "\t", @{ $_->{a} } } @{ $_[0] || [] } }

# carry <state> <subshell's state>: a directory or variable set in a subshell or child process
# ends with it, but a branch it switched to stays.
sub carry { my ($st, $in) = @_; $st->{on} = $in->{on} }

# expand <word> <state>: { a => possible values, sub => holds a $( ) or a quoted space }
sub expand {
  my ($w, $st) = @_;
  my ($flag, @parts) = @$w;
  if ($st->{args} && grep { $_->[0] eq 'v' && $_->[1] eq '@' } @parts) {   # "$@"
    return @{ $st->{args} } if 1 == grep { $_->[0] ne 'l' || length $_->[1] } @parts;
    @parts = map { $_->[0] eq 'v' && $_->[1] eq '@' ? ['l', join ' ', map { $_->{a}[0] } @{ $st->{args} }] : $_ } @parts;
  }
  my @a = ('');
  my $split = @parts == 1 && $parts[0][0] eq 'v' && !$parts[0][2];
  for my $p (@parts) {
    my @v = $p->[0] eq 'l' ? ($p->[1]) : $p->[0] eq 'v' ? variable($p->[1], $st) : ($ANY);
    if ($p->[0] eq 's') {
      $flag = 1;
      my $in = copy($st);
      run($p->[1], $in);
      @v = output($p->[1], $st, $in);
      carry($st, $in);
    }
    @a = uniq(map { my $x = $_; map { "$x$_" } @v } @a);
    @a = ($ANY) if @a > 64;
  }
  return map { { a => [$_] } } split ' ', $a[0] if $split && @a == 1 && $a[0] =~ /\s/;
  # Unquoted, nothing is no word at all.
  my $none = !grep({ $_->[0] eq 'l' } @parts) && grep { $_ eq '' || /$ANY/ } @a;
  @a = grep { $_ ne '' } @a if $none;
  return if !@a;
  return { a => \@a, sub => $flag, none => $none };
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
  my @w = grep { $_->[0] !~ /^r/i } @$t;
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
    elsif ($q =~ /^(?:branch --show-current|rev-parse --abbrev-ref HEAD|symbolic-ref (?:-q )?--short (?:-q )?HEAD)$/) { push @r, branch($st, $at, where(@{ $g->{at} })) }
    elsif ($q =~ /^rev-parse (--git-dir|--absolute-git-dir|--git-common-dir|--git-path \S+)$/) { push @r, git($at, 'rev-parse', '--path-format=absolute', split ' ', $1) }
    else { return $ANY }
  }
  return @r ? uniq(@r) : $ANY;
}

# ---- git ----
my %cache;
# git <[dir, git dir]> <args>: the output lines, or none when it fails. Asked once per repo:
# directories of one repo share the answer.
sub git {
  my ($at, @args) = @_;
  my $dir = length $at->[1] || $ENV{GIT_DIR} ? $at->[0] : top($at->[0]) // return;
  my $key = join "\0", $dir, $at->[1], @args;
  return @{ $cache{$key} } if $cache{$key};
  my @out;
  if (open my $fh, '-|', 'git', '-C', $dir, (length $at->[1] ? "--git-dir=$at->[1]" : ()), @args) {
    chomp(@out = <$fh>);
    @out = () unless close $fh;
  }
  $cache{$key} = \@out;
  return @out;
}
# top <dir>: up to the directory with .git (or HEAD, in a bare repo), where git would end up too.
my %top;
sub top {
  my $dir = shift;
  return $top{$dir} if exists $top{$dir};
  my $d = Cwd::realpath($dir);
  while (length $d && !-e "$d/.git" && !-f "$d/HEAD") { $d =~ s{/[^/]*$}{} }
  return $top{$dir} = length $d ? $d : undef;
}
# repo: { id, branch } of the repo there; nothing outside one or before its first commit.
sub repo {
  my ($dir, $gd) = @_;
  return unless defined $dir && defined $gd;
  my ($id, $head) = git([$dir, $gd], 'rev-parse', '--absolute-git-dir', '--symbolic-full-name', 'HEAD') or return;
  return unless git([$dir, $gd], 'rev-parse', '-q', '--verify', 'HEAD');
  $disk{$id} = $head =~ m{^refs/heads/(.*)} ? $1 : '(detached)';
  return { id => $id, branch => $disk{$id} };
}
# branch: the one a commit there lands on, or nothing outside a repo. A switch that ran in one of
# several repos is known only to commands that run in the same ones ($where).
sub where { return join "\n", uniq(sort map { (repo(@$_) || {})->{id} // '' } @_) }
sub branch {
  my ($st, $at, $where) = @_;
  my $repo = repo(@$at) or return;
  my $on = $st->{on}{ $repo->{id} } or return $repo->{branch};
  return $on->{where} eq $repo->{id} || $on->{where} eq $where ? $on->{b} : either($on->{b}, $repo->{branch});
}
# set_branch <state> <at> <where> <branch> <the one before, if that isn't certain>
sub set_branch {
  my ($st, $at, $where, $b, $was) = @_;
  my $repo = repo(@$at) or return;
  $st->{on}{ $repo->{id} } = { b => $b, was => $was // branch($st, $at, $where), where => $where };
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
      $missed = 1 if !-d $m;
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
  my (@trees, %alias, $config);
  while (@f) {
    my $o = $f[0]{a}[0];
    my $val = sub { $o =~ /=/ ? { %{ $f[0] }, a => [map { s/^[^=]*=//r } @{ $f[0]{a} }] } : (splice(@f, 1, 1) || { a => [''] }) };
    if ($o eq '-C') { my $v = $val->(); @dirs = uniq(map { resolve($_, $v) } @dirs) }
    elsif ($o =~ /^--git-dir(=|$)/) { $gd = $val->() }
    elsif ($o =~ /^--work-tree(=|$)/) { push @trees, $val->() }
    elsif ($o eq '-c') { my $v = $val->(); $config ||= setting(@{ $v->{a} }); $alias{$1} = $2 if $v->{a}[0] =~ /^alias\.([^=]*)=(.*)/s }
    elsif ($o =~ /^--config-env(=|$)/) { $config ||= setting(@{ $val->()->{a} }) }
    elsif ($o =~ /^--(?:namespace|exec-path|super-prefix|attr-source)$/) { $val->() if $o ne '--exec-path' || @f > 2 }
    elsif ($o =~ /$ANY/) { $config = 1 }
    elsif ($o !~ /^-/) { last }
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
  return { at => \@at, sub => $sub, args => \@f, alias => $alias{$sub}, config => $config };
}

sub git_command {
  my ($st, $env, @f) = @_;
  my $g = parse_git($st, $env, @f) or return;
  my ($sub, @args) = ($g->{sub}, @{ $g->{args} });
  if (defined(my $x = $g->{alias})) {   # -c alias.ci=commit
    my $in = copy($st);
    $in->{dirs} = [uniq(map { $_->[0] } @{ $g->{at} })];
    if ($x =~ s/^!//) { run(lex($x), $in) }
    else { git_command($in, {}, (map { { a => [$_] } } split ' ', $x), @args) }
    return carry($st, $in);
  }
  if ($sub eq 'checkout' || $sub eq 'switch') { return switch_branch($st, $g, @args) }
  if ($sub =~ /^(?:config|remote|branch|symbolic-ref|rebase|stash)$/) { return other_command($st, $g, @args) }
  if ($sub eq 'submodule') {
    shift @args while @args && $args[0]{a}[0] ne 'foreach';
    shift @args;
    shift @args while @args && $args[0]{a}[0] =~ /^-/;
    my $in = copy($st);
    $in->{dirs} = [uniq(map { $_->[0] } @{ $g->{at} })];
    return run(lex(join ' ', map { $_->{a}[0] } @args), $in);
  }
  $changed = 1 if $sub =~ /^(?:fetch|pull)$/ && grep { grep { /^--set-u/ } @{ $_->{a} } } @args;
  return if $looking || $sub !~ $WRITES;
  return push_command($st, $g, @args) if $sub eq 'push';
  my %has = map { $_ => 1 } map { @{ $_->{a} } } @args;
  return if $sub ne 'commit' && grep { $has{$_} } qw(--abort --quit);
  return if $sub =~ /^(?:cherry-pick|revert)$/ && ($has{'-n'} || $has{'--no-commit'});
  my @opts = grep { /^-/ } map { @{ $_->{a} } } @args;
  my @names = grep { !/^-/ } map { $_->{a}[0] } @args;
  for my $at (@{ $g->{at} }) {
    my $b = branch($st, $at, where(@{ $g->{at} })) // next;
    next unless is_main($b);
    if ($sub =~ /^(?:merge|pull)$/ && !$g->{config} && !$changed) {
      # On main or not, a fast-forward to its own remote copy is fine.
      my @as = $b =~ /$ANY/ ? grep { git($at, 'show-ref', '--verify', "refs/heads/$_") } qw(main master) : $b;
      next if @as && @as == grep { fast_forwards($sub, $at, $_, \@opts, @names) } @as;
    }
    ask("Can't tell which branch this git $sub is on: a checkout before it may not have run, or its branch can't be read. Run the checkout on its own first, or confirm it isn't main.") if $b =~ /$ANY/;
    ask("On $b. Commit on a branch instead (<type>/<short-description>), or confirm.") if $sub eq 'commit';
    ask("This git $sub writes to $b. Run it on a branch instead (<type>/<short-description>), or confirm.");
  }
}

# other_command: the ones besides checkout and switch that change config, a remote, an upstream or
# the branch it's on.
sub other_command {
  my ($st, $g, @args) = @_;
  my $sub = $g->{sub};
  my %valued = (config => qr/^(?:-f|--(?:file|blob|type|default|value|comment|url))$/, 'symbolic-ref' => qr/^-m$/,
    rebase => qr/^(?:-[sXxC]|--(?:onto|exec|strategy|strategy-option|whitespace|empty))$/);
  my (@o, @n);
  while (my $f = shift @args) {
    # After its key, git config takes everything as a value (mergeOptions --no-ff).
    my $value = $sub eq 'config' && @n && (@n > 1 || $n[0][0] !~ /^(?:get|list|set|unset|edit|(?:rename|remove)-section)$/);
    if ($value || $f->{a}[0] !~ /^-/) { push @n, $f->{a}; next }
    push @o, @{ $f->{a} };
    shift @args if $valued{$sub} && $f->{a}[0] =~ $valued{$sub};
  }
  my $first = $n[0] ? $n[0][0] : '';
  if ($sub eq 'config') {
    return if grep { /^(?:--get.*|-l|--list)$/ } @o or $first =~ /^(?:get|list)$/ or @n == 1 && !grep { /^(?:-e|--edit|--unset.*|--re.*)$/ } @o;
    my @keys = $first =~ /^(?:set|unset|(?:rename|remove)-section)$/ ? @n[1 .. $#n] : @n;
    @keys = $keys[0] if @keys && $first ne 'rename-section' && !grep { $_ eq '--rename-section' } @o;
    $changed = 1 if !@keys || $first eq 'edit' || setting(map { @$_ } @keys);
    return;
  }
  if ($sub eq 'remote') { $changed = 1 if @n && $first !~ /^(?:show|get-url|prune|update|set-head)$/; return }
  my $new;
  if ($sub eq 'branch') {
    $changed = 1 if grep { /^(?:-u.*|--set-up.*|--unset-up.*|-t|--track.*|$ANY)$/ } @o;
    $new = $n[-1] if @n && grep { /^(?:-[a-zA-Z]*[mM]|--move)$/ } @o;
  }
  elsif ($sub eq 'symbolic-ref') { $new = [map { s{^refs/heads/}{}r } @{ $n[1] }] if @n > 1 && $first eq 'HEAD' }
  elsif ($sub eq 'rebase') {   # git rebase <upstream> <branch>
    $new = $n[grep({ $_ eq '--root' } @o) ? 0 : 1];
  }
  elsif ($sub eq 'stash') { $new = $n[1] if $first eq 'branch' }
  return unless $new;
  my $where = where(@{ $g->{at} });
  for my $at (@{ $g->{at} }) {
    my $b = $new->[0];
    $b = either($b, $_) for @$new[1 .. $#$new];
    # `branch -m old new` renames the current branch only if it's the old one.
    $b = either($b, branch($st, $at, $where) // $b) if $sub eq 'branch' && @n > 1;
    set_branch($st, $at, $where, $b, $ANY);   # `git switch -` doesn't count these as a checkout
  }
}

# fast_forwards <merge or pull> <at> <branch> <options> <names>: can it only fast-forward the
# branch to its own remote copy? --ff-only says so; so does a pull with no local commits, unless
# config or an option asks for something else. Anything unfamiliar is a no.
sub fast_forwards {
  my ($sub, $at, $b, $opts, $remote, @refs) = @_;
  my $only = grep { $_ eq '--ff-only' } @$opts;
  return if grep { !/^(?:--ff-only|-q|--quiet|-v|--verbose|--no-edit)$/ && ($only || !/^(?:--ff|-r|--rebase|--no-rebase|-p|--prune|--autostash)$/) } @$opts;
  my %conf = map { /^(\S+) ?(.*)/ ? ($1 => $2) : () } git($at, 'config', '--get-regexp', '^(pull\.ff|merge\.ff|branch\..*\.mergeoptions)$');
  return if exists $conf{"branch.$b.mergeoptions"};
  if ($sub eq 'merge') { return $only && !@refs && $remote =~ /^(?:(?:origin|upstream)\/\Q$b\E|\@\{u(?:pstream)?\})$/ }
  return if @refs > 1 || (@refs && $refs[0] ne $b);
  my ($up) = git($at, 'rev-parse', '--symbolic-full-name', "$b\@{upstream}");
  if (!defined $up) { return $only && (!defined $remote || @refs) }
  return unless $up =~ m{^refs/remotes/([^/]+)/\Q$b\E$};
  return unless !defined $remote || $remote eq $1 || $only && same_url($remote, git($at, 'config', '--get-all', "remote.$1.url"));
  return 1 if $only;
  return if grep { exists $conf{$_} && $conf{$_} !~ /^(?:true|yes|on|1|only|)$/i } qw(pull.ff merge.ff);
  my ($ahead) = git($at, 'rev-list', '--count', "$up..refs/heads/$b", '--');
  return $ahead eq '0';
}

# same_url <url> <url>: one repo over https or ssh? Only https://host/path, ssh://user@host/path
# and user@host:path count, and the ssh user has to match. `git@` is a host that serves both.
sub same_url {
  my @u;
  for (@_[0, 1]) {
    my ($kind, $user, $host, $path) = m{^(https|ssh)://(?:([^/]*)\@)?([\w.-]+(?::\d+)?)/(.+)$} ? ($1, $2, $3, $4)
      : m{^([\w.-]+)\@([\w.-]+):([^/].*)$} ? ('scp', $1, $2, $3) : return;
    $path =~ s{(?:\.git)?/?$}{};
    return if $path =~ m{(?:^|/)\.{0,2}(?:/|$)|[^\w./~+-]};
    push @u, { kind => $kind, user => $kind eq 'https' ? 'git' : $user // '', at => lc($host) . "/$path" };
  }
  my ($x, $y) = @u;
  return $x->{at} eq $y->{at} && $x->{user} eq $y->{user} && ($x->{user} eq 'git' || $x->{kind} eq $y->{kind});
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
  my $every = 'This pushes every %sbranch, main included. Name the branch to push, or confirm.';
  my $where = where(@{ $g->{at} });
  for my $at (@{ $g->{at} }) {
    # Outside a repo (or before its first commit) nothing is pushed; an unknown one may be.
    next if defined $at->[0] && defined $at->[1] && !repo(@$at);
    my $b = branch($st, $at, $where);   # not known in an unknown repo, which is left to auto mode
    ask(sprintf $every, '') if $all;
    my @dst = @refs || $delete ? () : destinations($g, $at, $b, '');
    push @dst, $ANY if @pos == 1 && grep { /$ANY/ } @{ $pos[0]{a} };   # git push $ARGS
    for my $r (map { @{ $_->{a} } } @refs) {
      (my $x = $r) =~ s/^\+//;
      ask(sprintf $every, 'matching ') if $x eq ':';
      my $d = $x =~ s/.*://sr;
      if ($x !~ /:/ && !$delete) { push @dst, destinations($g, $at, $x =~ /^(?:HEAD|\@)$/ ? ($b, 'HEAD') : ($x, 'name')); next }
      $d = $b if $d eq 'HEAD' || $d eq '@';
      $d =~ s{^(?:refs/)?heads/}{};
      push @dst, $d unless $d =~ /$ANY/ && ($delete || $x =~ /^:/);   # a loop over old branches
    }
    for my $d (@dst) {
      next unless defined $d && is_main($d);
      ask("Can't tell which branch this pushes to. Name it (git push origin HEAD:<branch>), or confirm it isn't main.") if $d =~ /$ANY/;
      ask("This pushes every branch matching $d, main included. Name the branch to push, or confirm.") if $d =~ /\*/;
      ask($delete ? "This deletes $d on the remote. Confirm to delete it." : "This pushes to $d. Push a branch instead (<type>/<short-description>), or confirm.");
    }
  }
}
# destinations <git> <at> <branch> <how>: where a push without `src:dst` goes, by git's config.
# How it names the branch: '' (not at all), HEAD or name. https://git-scm.com/docs/git-push
sub destinations {
  my ($g, $at, $b, $how) = @_;
  return $ANY if $g->{config} || $changed;
  return unless defined $b;
  $b =~ s{^(?:refs/)?heads/}{};
  return $b unless defined $at->[0] && defined $at->[1];
  my ($default, @dst) = ('', $b);
  for (git($at, 'config', '--get-regexp', '^(push\.default|remote\..*\.(push|mirror))$')) {
    my ($key, $v) = split / /, $_, 2;
    if ($key eq 'push.default') { $default = $v }
    elsif ($key =~ /mirror$/) { push @dst, '*' if $v !~ /^(?:false|no|off|0)$/i }
    elsif ($v =~ /^\+?:$/) { push @dst, '*' if !$how }   # every matching branch
    else { $v =~ s/^\+//; $v =~ s/^.*://; $v =~ s{^(?:refs/)?heads/}{}; $v =~ s/\*/$b/ if $how; push @dst, $v =~ /^(?:HEAD|\@|)$/ ? $b : $v }
  }
  push @dst, '*' if $default eq 'matching' && !$how;
  if ($default =~ /^(?:upstream|tracking)$/ && $how ne 'HEAD') {
    # A branch made or left unknown by this command has no upstream to read yet.
    return $ANY unless git($at, 'show-ref', '--verify', "refs/heads/$b");
    push @dst, map { m{^refs/(?:heads|remotes/[^/]+)/(.*)} ? $1 : () } git($at, 'rev-parse', '--symbolic-full-name', "$b\@{upstream}");
  }
  return @dst;
}

sub switch_branch {
  my ($st, $g, @args) = @_;
  my ($new, $track, $paths, @word);
  my $one = sub { my ($b, @more) = @{ ($_[0] || { a => [''] })->{a} }; $b = either($b, $_) for @more; $b };
  while (my $a = shift @args) {
    my $o = $a->{a}[0];
    # -b x, -bx, -qfb x, --create x, --create=x and git's short forms of the long ones
    if ($o =~ /^(?:-[a-zA-Z]*?([bcBC])(?=(.*))|--(cr|or|force-c)[a-z-]*(?:=(?=(.*)))?)/s) {
      my ($o, $with) = ($1 // $3, length($2 // $4));
      my $force = $o =~ /^(?:[BC]|force-c)$/;
      $new = $one->($with ? { a => [map { substr $_, -$with } @{ $a->{a} }] } : shift @args);
      $new = $OTHER if $new =~ /$ANY/ && !$force;   # these can't replace main
    }
    elsif ($o =~ /^(?:-[a-zA-Z]*t|--tr)/) { $track = 1 }
    elsif ($o =~ /^(?:-[a-zA-Z]*d|--det)/) { $new = '(detached)' }
    elsif ($o eq '--') {
      # Ends switch's options. After checkout's come paths, or none: `$F` unquoted may be nothing.
      if ($g->{sub} eq 'switch') { push @word, map { $one->($_) } splice @args }
      elsif (@args) { $paths = grep({ !$_->{none} } @args) ? 1 : 2 }
      last;
    }
    elsif ($o eq '-') { push @word, '@{-1}' }
    elsif ($o !~ /^-/) { push @word, $one->($a) }
  }
  my $file = $g->{sub} eq 'checkout';
  my $w = $word[0];
  my $tried = $st->{or};
  $st->{tried} = $new // $w;
  return if !defined $new && (!@word || $paths == 1);
  $new = $w =~ s{^[^/]*/}{}r if !defined $new && $track;
  my $where = where(@{ $g->{at} });
  my %to;
  for my $at (@{ $g->{at} }) {
    my $repo = repo(@$at) or next;
    my $now = branch($st, $at, $where);
    my ($b, $was) = ($new, undef);
    if (!defined $b) {
      if ($w eq '@{-1}') {
        my $on = $st->{on}{ $repo->{id} };
        my ($ref) = $on ? () : git($at, 'rev-parse', '--symbolic-full-name', '@{-1}');
        $b = $on ? $on->{was} : $ref =~ m{^refs/heads/(.*)} ? $1 : $now;
      }
      elsif ($w =~ /$ANY|\@\{/) { $b = is_main($w =~ s/\@\{.*/$ANY/sr) ? $ANY : $OTHER }
      elsif ($file && @word > 1) {   # checkout <commit> <path>
        next if $word[1] !~ /$ANY/;
        ($b, $was) = (either($now, $w), $ANY);
      }
      elsif (is_main($w) || git($at, 'show-ref', '--verify', "refs/heads/$w") || git($at, 'for-each-ref', '--format=x', "refs/remotes/*/$w")) { $b = $w }
      elsif ($file && -e "$at->[0]/$w") { next }
      elsif (git($at, 'rev-parse', '-q', '--verify', "$w^{commit}")) { $b = '(detached)' }
      else { ($b, $was) = (either($now, $w), $ANY) }   # a branch it can't see yet, or a deleted file
    }
    ($b, $was) = (either($now, $b), $ANY) if $paths;   # `-- $F` with nothing in it
    $to{ $repo->{id} } = [$at, $b, $was];
  }
  # `git switch x || git switch -c x`: it's on x either way.
  my $same = defined $tried && $tried eq ($new // $w) && $tried !~ /$ANY|\@/;
  set_branch($st, $_->[0], $where, $same ? ($tried, $ANY) : @$_[1, 2]) for values %to;
  $st->{settled} = { map { $_ => $st->{on}{$_} } keys %to } if $same;
}

# ---- following the command ----
my %funcs;   # name => the bodies it can have (undef: none)
my (%called, @defined);
our $depth = 0;
# Commands that say yes or no: what follows their && may well not run.
my $TEST = qr/^!?(?:\[\[?|test)$/;
# Commands that don't write to the files they name (sed does with -i), or not to this machine's.
my $READS = qr/^(?:cat|less|more|head|tail|ls|diff|cmp|wc|stat|file|echo|printf|test|\[\[?|\w*grep|rg|ag|gh|ssh|jq|sort|cut|md5|sha\d*sum|shasum|cd|pushd|popd)$/;
my $SURE = qr/^(?:|:|true|echo|printf|pwd|export|set|local|cd|pushd|popd)$/;

# run <tokens> <state>: follow the commands in order.
sub run {
  my ($tokens, $st) = @_;
  ask('Too deeply nested to check for main. Split the command, or confirm.') if $depth > 200;
  local $depth = $depth + 1;
  my @t = (@$tokens, ['o', ';']);
  my $outer = delete $st->{pend};
  my (@seg, @stack, $prev, $name, $sure, $func, $closed, $word, $word_how);
  $sure = 1;
  for (my $i = 0; $i < @t; $i++) {
    if ($t[$i][0] ne 'o') { push @seg, $t[$i]; next }
    my $op = $t[$i][1];
    # function f { ... }, function f ( ... ), and either with the body on the next line
    if (@seg > 1 && literal($seg[-2]) eq 'function' && ($op eq "\n" || $op eq '(' && !($t[$i + 1][0] eq 'o' && $t[$i + 1][1] eq ')'))) {
      $func = { name => literal($seg[-1]), how => { prev => $prev } };
      splice @seg, -2;
      next if $op eq "\n" && !@seg;
    }
    if (!@seg && $op eq "\n" && $prev =~ /^(?:&&|\|\||\|&?)$/) { next }
    my $apart = $op =~ /^(?:\||\|&|&)$/;   # a pipeline's parts and a background job run on their own
    if ($closed) { merge($st, $closed) if $apart; $closed = undef unless @seg }
    my %how = (prev => $prev, test => scalar($name =~ $TEST), sure => $sure);
    ($word, $word_how) = @seg ? (literal($seg[-1]), \%how) : ();   # f, in f() {
    # f() { ... }: the name is only a name here.
    if (@seg && $op eq '(' && $t[$i + 1][0] eq 'o' && $t[$i + 1][1] eq ')') {
      pop @seg;
      pop @seg if @seg && literal($seg[-1]) eq 'function';
    }
    if (@seg) {
      my $before = $prev =~ /^(?:&&|\|)/ || $apart ? copy($st) : undef;
      my $open = @stack;
      $st->{or} = $prev eq '||' ? $st->{tried} : undef;
      delete @$st{qw(settled tried)};
      $st->{piped} = '' unless $prev =~ /^\|&?$/;
      $missed = 0;
      $name = simple($st, \@stack, $func, \%how, $op, \@t, $i, @seg);
      delete $st->{tried} if $prev =~ /^\|/;   # it may not have been tried at all
      $func = undef;
      @seg = ();
      if (defined(my $to = delete $st->{jump})) { $i = $to; $prev = ';'; $sure = 1; next }
      maybe($st, $before, \%how, $apart) if $before && @stack == $open;
      $sure = 0 unless $name =~ $SURE && !$missed;
    }
    list_end($st) if $op !~ /^(?:&&|\|&?|\()$/;
    $sure = 1, $name = '' if $op !~ /^(?:&&|\(|\))$/;
    if ($op eq '(') {
      push @stack, { k => '(', saved => copy($st), how => \%how, word => $word && { name => $word, how => $word_how }, func => $prev eq '(' ? undef : $func, from => $i };
      $func = undef;
      delete $st->{pend};
    }
    elsif ($op eq ')') {
      # A subshell's directory and variables end with it; the branch it left stays.
      $func = $stack[-1]{word} if $prev eq '(' && @stack;
      if (@stack && $stack[-1]{k} eq '(') {
        my $f = pop @stack;
        if ($f->{func}) {   # f() ( ... )
          %$st = %{ $f->{saved} };
          my $next = $t[$i + 1] && $t[$i + 1][0] eq 'o' ? $t[$i + 1][1] : '';
          grep({ $_->{func} } @stack) or define($st, $f->{func}, !@stack && $depth == 1 && $next !~ /^(?:\||\|&|&)$/ && $f->{func}{how}{prev} !~ /^(?:&&|\|)/, @t[$f->{from} .. $i]);
          $sure = 0;
          $prev = $op;
          next;
        }
        my $out = $f->{saved};
        $closed = copy($out);
        carry($out, $st);
        %$st = %$out;
        delete $st->{settled};
        maybe($st, copy($closed), $f->{how}, 0);
        $sure = 0;
      }
    }
    elsif ($op =~ /^;[;&]/ && @stack) { branch_off($st, $stack[-1]) }
    $prev = $op unless $func && $op eq "\n";
  }
  list_end($st);
  $st->{pend} = $outer;
  delete @$st{qw(settled tried)};
}

# maybe <state> <the one before> <how it was reached> <apart>: allow for a command or group that
# may not have run.
sub maybe {
  my ($st, $before, $how, $apart) = @_;
  if ($apart || $how->{prev} =~ /^\|/) {
    my $settled = $apart ? undef : $st->{settled};
    merge($st, $before);
    $st->{on} = { %{ $st->{on} }, %$settled } if $settled;
  }
  elsif ($how->{prev} eq '&&' && !$how->{sure}) {
    # The rest of the && list runs only if this did; what comes after it can't know where it stopped.
    my $p = $st->{pend} || {};
    my $at = copy($p->{st} || $before);
    merge($at, $before) if $p->{st};
    $st->{pend} = { st => $at, test => $p->{test} || $how->{test} };
  }
}
sub list_end {
  my $st = shift;
  my $p = delete $st->{pend} or return;
  # As far as directories go, commands are taken to succeed (`git clone x && cd x`), tests aren't.
  return merge($st, $p->{st}) if $p->{test};
  merge_vars($st, $p->{st});
  merge_on($st, $p->{st});
}
# branch_off <state> <if or case>: put this branch's end aside, and start the next from the top.
sub branch_off {
  my ($st, $f) = @_;
  push @{ $f->{ends} }, copy($st);
  %$st = %{ copy($f->{top} || $f->{saved}) };
  delete $st->{pend};
}

my %OPENS = map { $_ => 1 } qw(if while until for select case);
my %CLOSES = (fi => qr/^if$/, done => qr/^(?:while|until|for|select)$/, esac => qr/^case$/, '}' => qr/^\{/);
sub literal { my $w = shift; return $w && $w->[0] eq 'w' && @{ $w->[1] } == 2 && $w->[1][1][0] eq 'l' ? $w->[1][1][1] : '' }

# simple: one simple command, or the reserved words around it. Returns its name.
sub simple {
  my ($st, $stack, $func, $how, $op, $all, $at, @seg) = @_;
  my $defining = sub { grep { $_->{func} } @$stack };   # in a function's body, only the brackets count
  my @docs = grep { $_->[0] =~ /^[hH]$/ } @seg;
  for ($defining->() ? () : grep { $_->[0] =~ /^r$/i } @seg) { my @to = expand($_->[1], $st); config_file($st, map { @{ $_->{a} } } @to) if $_->[0] eq 'r' }
  @seg = grep { $_->[0] eq 'w' } @seg;
  my $apart = $op =~ /^(?:\||\|&|&)$/;
  my ($not, $plain) = ('', '');
  while (@seg) {
    my $k = literal($seg[0]);
    if ($OPENS{$k} || $k eq '{') {
      push @$stack, { k => $k, saved => copy($st), how => $how, from => $at, func => $func, word => $seg[0], ends => [] };
      delete $st->{pend};
      return $k if $k =~ /^(?:for|select|case)$/ && $defining->();
      if ($k =~ /^(?:for|select)$/) {
        my $v = literal($seg[1]);
        $changed = 1 if $v =~ $CONFIG_ENV;
        my @vals = map { @{ $_->{a} } } map { expand($_->[1], $st) } @seg[3 .. $#seg];
        $st->{vars}{$v} = [@vals && @vals <= 64 ? uniq(@vals) : $ANY] if length $v;
        $stack->[-1]{var} = { $v => $st->{vars}{$v} };
        return $k;
      }
      if ($k eq 'case') { expand($_->[1], $st) for @seg; return $k }
      $how = { prev => '', sure => 1 };
    }
    elsif ($CLOSES{$k}) {
      $plain = $k;
      if (@$stack && $stack->[-1]{k} =~ $CLOSES{$k}) {
        my $f = $stack->[-1];
        if ($k eq 'done' && !$f->{again}++) {   # once more, from what the first round left
          merge($st, $f->{top} || $f->{saved});
          %{ $st->{vars} } = (%{ $st->{vars} }, %{ $f->{var} || {} });
          $st->{jump} = $f->{from};
          return $k;
        }
        pop @$stack;
        list_end($st);
        if (my $fn = $f->{func}) {   # a function: nothing happens until it's called
          my ($i) = grep { $all->[$_] == $f->{word} } 0 .. $at;
          my ($j) = grep { $all->[$_] == $seg[0] } 0 .. $at;
          %$st = %{ $f->{saved} };
          $defining->() or define($st, $fn, !@$stack && $depth == 1 && !$apart && $fn->{how}{prev} !~ /^(?:&&|\|)/, @$all[$i .. $j]);
        } else {
          my $end = copy($st);
          if ($k ne '}') {
            my @ends = (@{ $f->{ends} }, $f->{else} ? () : $f->{top} || $f->{saved});
            merge($st, $_) for @ends;
          }
          $st->{pend} = $f->{saved}{pend};
          maybe($st, copy($f->{saved}), $f->{how}, $apart);
        }
        $how = { prev => '', sure => 1 };
      }
    }
    elsif ($k eq 'else' || $k eq 'elif') { if (@$stack) { list_end($st); branch_off($st, $stack->[-1]); $stack->[-1]{else} = $k eq 'else' } }
    elsif ($k =~ /^(?:then|do)$/) { $stack->[-1]{top} = copy($st) if @$stack && $stack->[-1]{k} =~ /^(?:if|while|until)$/ }   # its condition ran
    elsif ($k eq 'function') { shift @seg; $func = { name => literal($seg[0]), how => $how } }
    elsif ($k ne '!') { last }
    $not = '!' if $k eq '!';
    shift @seg;
  }
  return $plain if $defining->();
  my @f = map { expand($_->[1], $st) } @seg;
  my @text;
  for (@docs) {
    if ($_->[0] eq 'H') { push @text, map { @{ $_->{a} } } expand($_->[1], $st); next }
    my $doc = $_->[1];
    push @text, $doc->{body};
    my $b = $doc->{body}; pos($b) = 0;
    if (!$doc->{quoted}) { expand([0, $_], $st) for grep { $_->[0] eq 's' } quoted(\$b, '') }
  }
  my $piped = $st->{piped};
  # What `echo ... | sh` would run.
  (my $said = join ' ', map { $_->{a}[0] } @f[1 .. $#f]) =~ s/\\n/\n/g;
  $st->{piped} = join "\n", ($f[0] && $f[0]{a}[0] =~ /^(?:echo|printf)$/ ? $said : ()), @text, ($f[0] && $f[0]{a}[0] =~ /^(?:echo|printf)$/ ? () : $piped);
  my $name = command($st, [@text, length $piped ? $piped : ()], @f);
  delete $st->{tried} if $not;
  # An if, loop or group, or an x=$( ), fails when what's in it does.
  $name = $plain || '=' if $name eq '' && ($plain || grep { grep { ref && $_->[0] eq 's' } @{ $_->[1] } } @seg);
  return $not . $name;
}

# config_file <state> <paths or text>: a write to git's config changes what a push does; one to
# HEAD changes the branch.
sub config_file {
  my ($st, @text) = @_;
  for my $x (@text) {
    my $what;
    if ($x =~ $CONFIG_FILE) { $what = $1 || 'config' }
    elsif ($x =~ m{^(?:[\w-]+=)?((?:.*/)?)(config(?:\.worktree)?|HEAD)$}s) {   # config, after cd .git
      my ($d, $file) = ($1, $2);
      for (map { $d =~ m{^/} ? $d : defined $_ ? "$_/$d" : $ANY } @{ $st->{dirs} }) {
        $what = $file if /$ANY/ ? length $d : -f "$_/HEAD" && (-d "$_/objects" || -f "$_/commondir");
      }
    }
    next unless $what;
    if ($what ne 'HEAD') { $changed = 1; next }
    for (@{ $st->{dirs} }) {
      my $repo = repo($_, '') or next;
      $st->{on}{ $repo->{id} } = { b => $ANY, was => $ANY, where => $repo->{id} };
    }
  }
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
  # Another config file, or settings in the environment.
  $changed = 1 if grep { grep { /^(\w+)\+?=/ && $1 =~ $CONFIG_ENV } @{ $_->{a} } } @set, @f && $f[0]{a}[0] =~ /^(?:env|export|declare|typeset|local|readonly|sudo|alias)$/ ? @f : ();
  $changed = 1 if @f && $f[0]{a}[0] =~ /^(?:read|mapfile|readarray|unset|getopts|printf)$/ && grep { grep { $_ =~ $CONFIG_ENV } @{ $_->{a} } } @f;
  if (!@f) {
    my $was = $st->{vars}{GIT_DIR} || [''];
    assign($st, @set);
    # Not exported, it's only a shell variable; git may still use the old one.
    $st->{vars}{GIT_DIR} = [uniq(@{ $st->{vars}{GIT_DIR} }, @$was)] if grep { $_->{a}[0] =~ /^GIT_DIR\+?=/ } @set;
    return '';
  }
  my $name = '';
  while (@f) {
    my ($cmd) = grep { $_ =~ $GIT } @{ $f[0]{a} };
    $cmd //= $f[0]{a}[0];
    ($name = $cmd) =~ s{.*/}{}s;
    shift @f;
    next if $name =~ /^$ANY$/ && @f && $f[0]{a}[0] =~ $GIT;   # $SUDO git
    if ($funcs{$cmd}) { call($st, $cmd, @f); return $name }
    if ($cmd =~ $GIT) { git_command($st, $env, @f); return $name }
    if ($cmd =~ $SHELL) { shell($st, $env, $stdin, @f); return $name }
    if ($name =~ /^(?:cd|pushd|popd)$/) { change_dir($st, $name, @f); return $name }
    if ($name =~ /^(?:export|declare|typeset|local|readonly)$/) { assign($st, @f); return $name }
    if ($name eq 'shift' || $name eq 'set' && @f && $f[0]{a}[0] eq '--') {
      my $n = @f ? $f[0]{a}[0] : 1;
      my $args = $name eq 'set' ? [@f[1 .. $#f]] : $st->{args} && $n =~ /^\d+$/ ? [@{ $st->{args} }[$n .. $#{ $st->{args} }]] : undef;
      positional($st, $args);
      return $name;
    }
    if ($name eq 'alias') {   # bash scripts ignore these, zsh doesn't
      /^([^=]+)=(.*)/s and push @{ $funcs{$1} ||= [undef] }, lex("$2 \"\$\@\"") for map { $_->{a}[0] } @f;
      return $name;
    }
    if ($name eq 'unset') { delete $st->{vars}{ $_->{a}[0] } for @f; return $name }
    if ($name eq 'read' || $name eq 'mapfile') { $st->{vars}{ $_->{a}[0] } = [$ANY] for @f; return $name }
    if ($name eq 'trap') { run(lex($f[0]{a}[0]), copy($st)) if @f > 1; return $name }
    if ($name eq 'eval') { run(lex(join ' ', map { $_->{a}[0] } @f), $st); return $name }
    if ($name eq 'watch') {
      shift @f while @f && $f[0]{a}[0] =~ /^-/ && ($f[0]{a}[0] !~ /^-n$/ || splice(@f, 1, 1));
      my $in = copy($st);
      run(lex(join ' ', map { $_->{a}[0] } @f), $in); carry($st, $in); return $name;
    }
    config_file($st, map { @{ $_->{a} } } @f, $name =~ /^(?:tee|curl)$/ ? () : map { { a => [$_] } } @$stdin) if $name !~ $READS && !($name eq 'sed' && !grep { $_->{a}[0] =~ /^(?:-[a-zA-Z]*i|--in-place)/ } @f);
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
      if ($name eq 'env' && $o =~ /^(?:-S|--split-string)$/ && @f) { my $in = copy($st); run(lex(join ' ', map { $_->{a}[0] } @f), $in); carry($st, $in); return $name }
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

# positional <state> <fields>: set $1 and on, and $@. Unknown without fields.
sub positional {
  my ($st, $args) = @_;
  $st->{args} = $args;
  $st->{vars}{$_} = $args ? ($args->[$_ - 1] || { a => [''] })->{a} : [$ANY] for 1 .. 9;
}

# call <state> <function> <arguments>
my %active;   # function => the calls of it under way: arguments and state
sub call {
  my ($st, $cmd, @f) = @_;
  $called{$cmd} = 1;
  my $sig = join "\0", words(\@f), join("\n", map { $_ // '' } @{ $st->{dirs} }), map { "$_=$st->{on}{$_}{b}" } sort keys %{ $st->{on} };
  my @under = @{ $active{$cmd} || [] };
  # Recursion: the same call again changes nothing more, and neither does one without git in it.
  # Other recursion goes on to the limit in run, which asks.
  return if 3 <= grep { $_ eq $sig } @under or @under > 3 && (text($cmd) . words(\@f)) !~ /git|\b(?:cd|pushd|popd|eval)\b/;
  local $active{$cmd} = [@under, $sig];
  my ($args, %vars) = ($st->{args}, map { $_ => $st->{vars}{$_} } 1 .. 9);
  my @bodies = @{ $funcs{$cmd} };
  my @after = map { my $in = copy($st); positional($in, \@f); run($_, $in) if $_; $in } @bodies;
  merge($after[0], $_) for @after[1 .. $#after];
  %$st = %{ $after[0] };
  $st->{args} = $args;
  $st->{vars}{$_} = $vars{$_} || [$ANY] for 1 .. 9;
}
# text <function>: all the words in it and in the functions it calls.
sub text {
  my ($name, $seen) = ($_[0], $_[1] || {});
  return '' if $seen->{$name}++ || !$funcs{$name};
  my $words; $words = sub {
    join ' ', map {
      my $w = $_->[1];
      ref $w eq 'HASH' ? $w->{body} : ref $w ? join '', map { !ref ? '' : $_->[0] eq 's' ? ' ' . $words->($_->[1]) . ' ' : $_->[0] eq 'l' ? $_->[1] : '' } @$w : ' '
    } @{ $_[0] };
  };
  my $t = join ' ', map { $words->($_) } grep { $_ } @{ $funcs{$name} };
  return join ' ', $t, map { text($_, $seen) } grep { $t =~ /(?<!\S)\Q$_\E(?!\S)/ } keys %funcs;
}
# define <state> <function> <certain> <tokens>: nothing happens until it's called.
sub define {
  my ($st, $fn, $certain, @body) = @_;
  $funcs{ $fn->{name} } = [($certain ? () : @{ $funcs{ $fn->{name} } || [undef] }), \@body];
  push @defined, [$fn->{name}, copy($st)];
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
    positional($in, [@f[$i + 3 .. $#f]]);
    $in->{vars}{0} = $f[$i + 2] ? $f[$i + 2]{a} : ['bash'];
    last;
  }
  my @after = map { my $c = copy($in); run(lex($_), $c); $c } @scripts or return;
  merge($after[0], $_) for @after[1 .. $#after];
  carry($st, $after[0]);
}

sub change_dir {
  my ($st, $name, @f) = @_;
  my @from = @{ $st->{dirs} };
  shift @f while @f && $f[0]{a}[0] =~ /^-./;
  my @to;
  if ($name eq 'popd') { @to = uniq(@{ $st->{prev} }, @{ $st->{pushed} }) }
  elsif (@f && $f[0]{a}[0] eq '-') { @to = @{ $st->{prev} } }
  elsif (!@f && $name eq 'pushd') { @to = uniq(@from, @{ $st->{pushed} }) }
  else { my $t = $f[0] || { a => [$ENV{HOME}] }; @to = uniq(map { resolve($_, $t, 1) } @from) }
  $st->{pushed} = [uniq(@from, @{ $st->{pushed} })] if $name eq 'pushd';
  $st->{prev} = \@from if $name ne 'popd';
  $st->{dirs} = [uniq(@to)];
  ask('Too many directories to check for main. Split the command, or confirm.') if @to > 200;
}

for (1, 0) {
  $looking = $_;
  (%funcs, %called, @defined) = ();
  run(lex($command), { dirs => [$base], prev => [$base], pushed => [], vars => {}, on => {}, piped => '' });
  # A function nothing here calls may still run (trap f, xargs bash -c f): follow it on its own.
  for (my $i = 0; $i < @defined; $i++) { my ($name, $st) = @{ $defined[$i] }; call($st, $name, { a => [$ANY] }) if !$called{$name} }
}
PERL

# judge: one line, the reason to ask or nothing. Runs in a subshell and lets go of the hook's
# stderr, so one that's still waiting on git doesn't keep the hook open.
judge() {
  exec 2>/dev/null
  local command base hit="" reason IFS=$' \t\n'   # bash 3.2 passes the caller's `IFS= read` on
  command=$(jq -r '.tool_input.command // ""' <<<"$input") || return
  # Cheap exit for the common case (`g""it` still has the letters).
  case "$command" in *g*i*t*) ;; *) return ;; esac
  base=$(jq -r '.cwd // ""' <<<"$input") || base=""
  [[ -n "$base" && -d "$base" ]] || base=$PWD
  first_reading
  if [[ -n "$hit" ]]; then
    reason="On $hit. Commit on a branch instead (<type>/<short-description>), or confirm."
  else
    ((SECONDS < 4)) || return
    # A reader that breaks off has checked nothing. Without perl (127) there's no guard at all.
    reason=$(printf '%s\0%s' "$base" "$command" | perl -e "$reader") || {
      [[ $? != 127 ]] || return
      reason="Couldn't check this command for main. Split it, or confirm."
    }
  fi
  printf '%s\n' "${reason//$'\n'/ }"
}
SECONDS=0
if ! IFS= read -r -t 3 reason < <(judge); then
  ((SECONDS >= 2)) || exit 0
  # Written without jq: there may be little time left.
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Too long to check for main. Split the command, or confirm."}}'
  exit 0
fi
[[ -n "$reason" ]] || exit 0
jq -cn --arg r "$reason" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}' 2>/dev/null
exit 0
