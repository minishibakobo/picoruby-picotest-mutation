#!/bin/sh
# limited.sh SECONDS COMMAND...: runs it with a time limit, and says so when the time is over: picotest does not keep the exit status.
seconds=$1
shift
timeout -k 1 "$seconds" "$@"
status=$?
[ $status -eq 124 ] && echo "Timed out: ${seconds}s" >&2
exit $status
