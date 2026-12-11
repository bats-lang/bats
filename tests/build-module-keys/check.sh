#!/bin/sh
# A build restored from an earlier commit's build/ makes again only the
# modules whose closure holds what changed (bats-lang/bats#716, keyword:
# build-module-keys): a module's C is stale when a .sats, .hats or .dats
# patsopt read for it changed, not when any .sats of the project did. The
# project is quire's shape: modules m, n, u and x (u staloads m.sats, x staloads
# u.sats, n staloads nothing), a bin that staloads n.sats, and dependencies whose
# templates are instantiated in the bin's C.
#  * a changed #pub line of m makes the C of m, of u and of x (which reads m.sats
#    through u.sats) again, and not the
#    C of n or of the bin, though a .sats changed (the restored build/ of an
#    earlier commit; the project is copied to another place, with the
#    build/ as it was);
#  * the build after it makes nothing again;
#  * a body-only change to a dependency's template, with an unrelated .sats
#    changed in the same build, makes the C of the bin that instantiates it
#    again (the dependency's .dats are in its closure, bats#323), and a
#    template that calls a template of another module of the dependency
#    does too (that module's .dats is in the closure);
#  * a C made by a build is what a cold build of the same sources makes.
# usage: tests/build-module-keys/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
export BATS_CACHE_DIR=
A=$TMP/a
mkdir -p "$A/src/bin" "$TMP/plain/src" "$TMP/deep/src"
printf '[package]\nname = "mk"\nkind = "bin"\n\n[dependencies]\n"plain" = { path = "../plain" }\n"deep" = { path = "../deep" }\n' > "$A/bats.toml"
printf '[package]\nname = "plain"\nkind = "lib"\n\n[dependencies]\n"deep" = { path = "../deep" }\n' > "$TMP/plain/bats.toml"
printf '[package]\nname = "deep"\nkind = "lib"\n' > "$TMP/deep/bats.toml"
printf '#include "share/atspre_staload.hats"\n\n#pub fun f (): int\n\nimplement f () = 1\n' > "$A/src/m.bats"
printf '#include "share/atspre_staload.hats"\n\n#pub fun g (): int\n\nimplement g () = 2\n' > "$A/src/n.bats"
printf '#include "share/atspre_staload.hats"\nstaload "u.sats"\n\n#pub fun w (): int\n\nimplement w () = v () + 4\n' > "$A/src/x.bats"
printf '#include "share/atspre_staload.hats"\nstaload "m.sats"\n\n#pub fun v (): int\n\nimplement v () = f () + 3\n' > "$A/src/u.bats"
printf '#include "share/atspre_staload.hats"\n#use plain as PL\n#use deep as DP\nstaload "n.sats"\n\nimplement main0 () = println! (g () + $PL.tmpl_outer<int> (4) + $PL.tmpl_id<int> (1))\n' > "$A/src/bin/mk.bats"
# templates: the dependency plain has tmpl_outer, which calls tmpl_inner of its
# own dependency deep, and tmpl_id; the bin instantiates both
inner() { # <body>
  printf '#include "share/atspre_staload.hats"\n\n#pub fun {a:t@ype} tmpl_inner (x: a): a\n\nimplement {a} tmpl_inner (x) = %s\n' "$1" > "$TMP/deep/src/lib.bats"
}
dep() { # <body>
  printf '#include "share/atspre_staload.hats"\n#use deep as DP\n\n#pub fun {a:t@ype} tmpl_id (x: a): a\n#pub fun {a:t@ype} tmpl_outer (x: a): a\n\nimplement {a} tmpl_id (x) = %s\nimplement {a} tmpl_outer (x) = $DP.tmpl_inner<a> (x)\n' "$1" > "$TMP/plain/src/lib.bats"
}
inner 'x'
dep 'x'
# A stand-in patsopt that logs each of its own runs (the --depgen listings
# are not runs on a module) and runs the real one: the count of patsopt calls
# is the log's, not bats's -v lines. The toolchain is the same for every run.
REAL=$HOME/.bats/ats2
H=$TMP/home
CALLS=$TMP/patsopt-calls
mkdir -p "$H/.bats/ats2/bin"
for d in prelude libats share ccomp; do ln -s "$REAL/$d" "$H/.bats/ats2/$d"; done
printf '#!/bin/sh\ncase "$*" in *--depgen*) ;; *) echo "$*" >> "%s";; esac\nexec "%s" "$@"\n' "$CALLS" "$REAL/bin/patsopt" > "$H/.bats/ats2/bin/patsopt"
chmod +x "$H/.bats/ats2/bin/patsopt"
"$BATS" ats2 marker > "$H/.bats/ats2/.bats-ats2"
cd "$A"
N=0
run() { # <log> <command...>: bats -v <command>; the stand-in's calls of the run are kept in <log>.calls
  l=$1; shift
  N=$((N + 1))
  : > "$CALLS"
  HOME="$H" "$BATS" -v "$@" > "$l" 2>&1 || { echo "FAIL: $*"; cat "$l"; exit 1; }
  cp "$CALLS" "$l.calls"
}
build() { run "$1" build --only debug --only native; }
count() { # <log> <tool>: runs of patsopt (the stand-in's log) or of another tool (-v lines)
  if [ "$2" = patsopt ]; then wc -l < "$1.calls"; else grep -a -- "+ $2" "$1" | grep -avc '(cached)' || true; fi
}
ran_on() { grep -ac -- "$2" "$1.calls" || true; }
quiet() { # <log> <what>: no patsopt and no cc
  [ "$(count "$1" patsopt)" = 0 ] || { echo "FAIL: $2 ran patsopt"; cat "$1"; exit 1; }
  [ "$(count "$1" cc)" = 0 ] || { echo "FAIL: $2 ran cc"; cat "$1"; exit 1; }
}
made() { # <log> <module C path part> <times> <message>
  [ "$(ran_on "$1" "$2")" = "$3" ] || { echo "FAIL: $4 (patsopt on $2: $(ran_on "$1" "$2"), expected $3)"; cat "$1"; exit 1; }
}
build c0.log
[ "$(count c0.log patsopt)" -ge 7 ] || { echo "FAIL: a cold build ran patsopt $(count c0.log patsopt) times"; cat c0.log; exit 1; }
# bats's -v says every patsopt run it makes (one line each), so the two counts agree
[ "$(grep -ac -- '+ patsopt' c0.log)" = "$(wc -l < c0.log.calls)" ] || { echo "FAIL: -v said $(grep -ac -- '+ patsopt' c0.log) patsopt runs, the stand-in logged $(wc -l < c0.log.calls)"; cat c0.log; exit 1; }
[ "$(dist/debug/mk)" = 7 ] || { echo "FAIL: the binary printed $(dist/debug/mk)"; exit 1; }
build c1.log
quiet c1.log "the first no-change build"
# The next commit, on a copy that has only the earlier commit's build/: one
# #pub line of m is new
B=$TMP/b
mkdir -p "$B"
cp -R "$A/bats.toml" "$A/src" "$A/build" "$A/dist" "$B/"
cd "$B"
printf '#include "share/atspre_staload.hats"\n\n#pub fun f (): int\n#pub fun f2 (): int\n\nimplement f () = 1\nimplement f2 () = 9\n' > "$B/src/m.bats"
build d0.log
made d0.log 'src/m_dats.c' 1 "the module with the new #pub line was not made again"
made d0.log 'src/u_dats.c' 1 "the module that staloads its .sats was not made again"
made d0.log 'src/x_dats.c' 1 "the module that staloads a .sats that staloads it was not made again"
made d0.log 'src/n_dats.c' 0 "a module that does not read m.sats was made again"
made d0.log 'src/bin/mk_dats.c' 0 "the bin, which does not read m.sats, was made again"
made d0.log 'plain/src' 0 "the dependency was made again"
[ "$(count d0.log patsopt)" = 3 ] || { echo "FAIL: the build ran patsopt $(count d0.log patsopt) times, not 3"; cat d0.log; exit 1; }
[ "$(dist/debug/mk)" = 7 ] || { echo "FAIL: the binary printed $(dist/debug/mk)"; exit 1; }
build d1.log
quiet d1.log "the build after it"
# a body-only change of the template of inner (its .sats is the same), with an
# unrelated .sats (n's) changed in the same build: the bin instantiates what
# calls the template, so its C is made again, as is n's; m and u are not
printf '#include "share/atspre_staload.hats"\n\n#pub fun g (): int\n#pub fun g2 (): int\n\nimplement g () = 2\nimplement g2 () = 3\n' > "$B/src/n.bats"
inner 'let val _ = 1 in x end'
build e0.log
made e0.log 'src/bin/mk_dats.c' 1 "a changed template body in a module called by a template did not make the bin's C again"
made e0.log 'src/n_dats.c' 1 "the module with a new #pub line was not made again"
made e0.log 'src/m_dats.c' 0 "a module that does not read the changed files was made again"
made e0.log 'src/u_dats.c' 0 "a module that does not read the changed files was made again"
build e1.log
quiet e1.log "the build after it"
# a body-only change of the dependency's template, with another .sats changed
# in the same build: the bin's C is made again, and not u's
printf '#include "share/atspre_staload.hats"\n\n#pub fun f (): int\n#pub fun f3 (): int\n\nimplement f () = 1\nimplement f3 () = 8\n' > "$B/src/m.bats"
dep 'let val _ = 2 in x end'
build g0.log
made g0.log 'src/bin/mk_dats.c' 1 "a changed template body in a dependency did not make the bin's C again"
made g0.log 'plain/src/lib_dats.c' 1 "the dependency's changed module was not made again"
made g0.log 'src/u_dats.c' 1 "the module that staloads the changed .sats was not made again"
made g0.log 'src/n_dats.c' 0 "a module that does not read the changed files was made again"
build g1.log
quiet g1.log "the build after it"
# what a cold build of the same sources makes
cp build/src/bin/mk_dats.c "$TMP/mk.incremental.c"
rm -rf build
build f0.log
cmp -s "$TMP/mk.incremental.c" build/src/bin/mk_dats.c || { echo "FAIL: the incremental C of the bin is not a cold build's"; diff "$TMP/mk.incremental.c" build/src/bin/mk_dats.c | head -40; exit 1; }
echo "build-module-keys: ok"
