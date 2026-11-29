#!/usr/bin/env bash
# magnet-dl — submit a btih info-hash (or a pasted magnet) and download it with aria2c.
#
# usage: magnet-dl [-n] [-o DIR] [-t TRACKER] [HASH | MAGNET] ...
#   HASH    40-char hex or 32-char base32 info-hash (whitespace ignored)
#   MAGNET  a full magnet: URI is passed through unchanged
#   -n      print the magnet(s) only, don't download
#   -o DIR  download directory (default: $PWD, or $MAGNET_DL_DIR)
#   -t URL  tracker announce URL (default: udp://open.tracker.cl:1337/announce)
#
# examples:
#   magnet-dl 08ada5a7a6183aae1e09d831df6748d566095a10
#   magnet-dl -o ~/downloads <hash>
#   magnet-dl -n <hash>          # just show the magnet it would use
#   magnet-dl <hash1> <hash2>    # multiple at once

set -euo pipefail

default_tracker='udp://open.tracker.cl:1337/announce'
tracker=$default_tracker
outdir=${MAGNET_DL_DIR:-$PWD}
print_only=false

while getopts ':no:t:' opt; do
  case $opt in
    n) print_only=true ;;
    o) outdir=$OPTARG ;;
    t) tracker=$OPTARG ;;
    *) echo "usage: magnet-dl [-n] [-o DIR] [-t TRACKER] [HASH | MAGNET] ..." >&2; exit 64 ;;
  esac
done
shift $((OPTIND - 1))

if (( $# == 0 )); then
  IFS= read -r -p 'paste hash or magnet: ' input
  set -- "$input"
fi

magnets=()
for arg in "$@"; do
  input=${arg//[[:space:]]/}

  if [[ $input == magnet:* ]]; then      # already a magnet — use as-is
    magnets+=("$input")
    continue
  fi

  input=${input#urn:btih:}               # tolerate pasted fragments
  hash=$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')

  case ${#hash} in
    40) ;;                               # base16 (hex) info-hash
    32)                                  # base32 info-hash -> hex
      hash=$(printf '%s' "${input^^}" | base32 -d | od -An -tx1 | tr -d ' \n')
      ;;
    *)
      printf 'error: %q is not a 40-char hex or 32-char base32 btih hash (%d chars)\n' \
        "$arg" "${#hash}" >&2
      exit 65
      ;;
  esac

  magnets+=("magnet:?xt=urn:btih:${hash}&tr=${tracker}")
done

(( ${#magnets[@]} > 0 )) || { echo 'error: nothing to download' >&2; exit 65; }

printf '%s\n' "${magnets[@]}"
$print_only && exit 0

command -v aria2c >/dev/null 2>&1 || {
  echo 'error: aria2c not on PATH — run: nix shell nixpkgs#aria2' >&2
  exit 69
}

mkdir -p "$outdir"
exec aria2c \
  --dir="$outdir" \
  --enable-dht=true \
  --seed-time=0 \
  --summary-interval=10 \
  "${magnets[@]}"
