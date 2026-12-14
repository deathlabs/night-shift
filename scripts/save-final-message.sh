#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
  printf 'Usage: %s OUTPUT_FILE < MESSAGE_FILE\n' "${0##*/}" >&2
  exit 2
fi

output_file=$1
case $output_file in
  /*) ;;
  *) output_file=./$output_file ;;
esac

staged_message=$(mktemp "${output_file}.XXX")
trap 'rm -f "$staged_message"' EXIT
trap 'exit 1' HUP INT TERM

cat > "$staged_message"
if [ ! -s "$staged_message" ]; then
  printf 'No final message received\n' >&2
  exit 1
fi

# GNU mv treats the destination as a file even if it names a directory.
mv -fT "$staged_message" "$output_file"
