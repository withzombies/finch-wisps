#!/usr/bin/env bash
# Runs three folio servers on this machine that share everything. Open a
# document on two of them, stop one with `kill`, or start it again by running
# this script anew. Data stays in apps/folio/.cluster unless another folder is
# given. Ctrl-C stops all three. Build the client first, with client/build.sh.
#
#   apps/folio/cluster.sh [folder]
#
# FIRST_PORT (8081) is for the first server's users. The other two follow it,
# and servers talk to each other on ports 100 above these.
set -euo pipefail
cd "$(dirname "$0")/../.."

data="${1:-apps/folio/.cluster}"
first="${FIRST_PORT:-8081}"
mkdir -p "$data"
if [ ! -f "$data/secret" ]; then
  (umask 077 && openssl rand -hex 32 > "$data/secret")
fi

finch build -p folio --bin folio

pids=()
stop() {
  trap - EXIT INT TERM
  if [ ${#pids[@]} -gt 0 ]; then
    kill "${pids[@]}" 2>/dev/null || true
    wait "${pids[@]}" 2>/dev/null || true
  fi
}
trap stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for n in 0 1 2; do
  peers=()
  for other in 0 1 2; do
    if [ "$other" != "$n" ]; then peers+=(--peer "127.0.0.1:$((first + 100 + other))"); fi
  done
  target/debug/folio --listen "127.0.0.1:$((first + n))" --node-address "127.0.0.1:$((first + 100 + n))" \
    --database "$data/$n.sqlite" --cluster-secret-file "$data/secret" "${peers[@]}" > "$data/$n.log" 2>&1 &
  pids+=($!)
  echo "server $((n + 1)): http://127.0.0.1:$((first + n))/  process $!  log $data/$n.log"
done
echo "health and peers: http://127.0.0.1:$((first + 100))/readyz and /peers"
wait
