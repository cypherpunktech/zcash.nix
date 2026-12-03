#!/usr/bin/env bash
# Deterministic checks for the snapshot restore selection, without a network.
#
#   check-snapshot-selection.sh <zebra-restore-snapshot> <zakura-restore-snapshot>
#
# The two arguments are the built restore scripts the modules embed; on a Nix
# host they are the outputs of the `*-restore-snapshot` derivations. Everything
# else is generated here: a tiny .tar.zst with a `state/v29/<network>` tree, the
# manifests, and the major files. That keeps the real selection rule under test
# without downloading the 258 GiB archive.
set -euo pipefail

zebra=${1:?usage: $0 <zebra-restore> <zakura-restore>}
zakura=${2:?usage: $0 <zebra-restore> <zakura-restore>}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cache=$tmp/cache

mkdir -p "$tmp/tree/state/v29/mainnet"
printf 'hello\n' >"$tmp/tree/state/v29/mainnet/marker"
tar --zstd -cf "$tmp/good.tar.zst" -C "$tmp/tree" state
sum=$(sha256sum "$tmp/good.tar.zst" | cut -d' ' -f1)
size=$(stat -c %s "$tmp/good.tar.zst")
url="file://$tmp/good.tar.zst"

cat >"$tmp/zebra.json" <<EOF
[
 {"db_major": 30, "zebrad_version": "8.0.0", "roles": ["latest"], "filename": "zebrad-state-mainnet-v30-20270101.tar.zst", "url": "$url", "sha256": "$sum", "size_bytes": $size, "height": 1},
 {"db_major": 29, "zebrad_version": "7.2.0", "roles": ["latest"], "filename": "zebrad-state-mainnet-v29-20261202.tar.zst", "url": "$url", "sha256": "$sum", "size_bytes": $size, "height": 3632177}
]
EOF
cat >"$tmp/zakura.json" <<EOF
[
 {"zakura_version": "1.8.0", "roles": [], "filename": "zakura-1.8.0.tar.zst", "url": "$url", "sha256": "$sum", "size_bytes": $size, "height": 10},
 {"zakura_version": "1.9.0", "roles": [], "filename": "zakura-1.9.0.tar.zst", "url": "$url", "sha256": "$sum", "size_bytes": $size, "height": 20}
]
EOF
cat >"$tmp/zakura-latest.json" <<EOF
[
 {"zakura_version": "1.8.0", "roles": ["latest"], "filename": "zakura-1.8.0.tar.zst", "url": "$url", "sha256": "$sum", "size_bytes": $size, "height": 10}
]
EOF
printf 29 >"$tmp/major-29"
printf 31 >"$tmp/major-31"
: >"$tmp/major-empty"
printf abc >"$tmp/major-text"

pass=0
fail=0

# expect ok|fail, then the command; stderr is kept for the message assertions.
run() {
	local desc=$1 expected=$2
	shift 2
	rm -rf "$cache"
	if "$@" >"$tmp/out" 2>"$tmp/err"; then rc=0; else rc=$?; fi
	if { [ "$expected" = ok ] && [ "$rc" -eq 0 ]; } || { [ "$expected" = fail ] && [ "$rc" -ne 0 ]; }; then
		printf 'PASS %s\n' "$desc"
		pass=$((pass + 1))
	else
		printf 'FAIL %s (exit %s)\n' "$desc" "$rc" >&2
		cat "$tmp/err" >&2
		fail=$((fail + 1))
	fi
}

grep_err() { grep -q -- "$1" "$tmp/err"; }

run "zebra: matching major selects and unpacks" ok \
	"$zebra" "file://$tmp/zebra.json" 7.2.0 "$cache" "$tmp/major-29"
test -f "$cache/state/v29/mainnet/marker" || {
	echo "FAIL zebra: state/v29/mainnet was not unpacked" >&2
	fail=$((fail + 1))
}

run "zebra: mismatched major refuses before download" fail \
	"$zebra" "file://$tmp/zebra.json" 7.2.0 "$cache" "$tmp/major-31"
grep_err "db_major 31" || {
	echo "FAIL zebra: expected major not named" >&2
	fail=$((fail + 1))
}
grep_err "lists db_major: 29, 30" || {
	echo "FAIL zebra: seen majors not listed" >&2
	fail=$((fail + 1))
}
test ! -e "$cache" || {
	echo "FAIL zebra: downloaded despite mismatch" >&2
	fail=$((fail + 1))
}

run "zebra: missing major file refuses" fail \
	"$zebra" "file://$tmp/zebra.json" 7.2.0 "$cache" "$tmp/does-not-exist"
grep_err "not readable" || {
	echo "FAIL zebra: missing file message" >&2
	fail=$((fail + 1))
}

run "zebra: empty major file refuses" fail \
	"$zebra" "file://$tmp/zebra.json" 7.2.0 "$cache" "$tmp/major-empty"
grep_err "not a numeric major" || {
	echo "FAIL zebra: empty file message" >&2
	fail=$((fail + 1))
}

run "zebra: non-numeric major refuses" fail \
	"$zebra" "file://$tmp/zebra.json" 7.2.0 "$cache" "$tmp/major-text"
grep_err "contains 'abc'" || {
	echo "FAIL zebra: non-numeric message" >&2
	fail=$((fail + 1))
}

run "zakura: exact version" ok \
	"$zakura" "file://$tmp/zakura.json" 1.9.0 "$cache"

run "zakura: latest role fallback" ok \
	"$zakura" "file://$tmp/zakura-latest.json" 2.0.0 "$cache"

run "zakura: neither version nor latest fails" fail \
	"$zakura" "file://$tmp/zakura.json" 2.0.0 "$cache"
grep_err "matches zakura 2.0.0 and none carries the 'latest' role" ||
	{
		echo "FAIL zakura: no-match message" >&2
		fail=$((fail + 1))
	}

printf 'snapshot selection: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
