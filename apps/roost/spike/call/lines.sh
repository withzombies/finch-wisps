#!/bin/sh
# Ten people meet, and one of them has a bad line. For Linux, needs no rights:
#   ./lines.sh 'delay 20ms loss 5%' 'delay 20ms loss 5%'      what comes down, what goes up
# The words are those of `tc netem`. The other nine have 20 ms each way.
if [ -z "$INSIDE" ]; then INSIDE=1 exec unshare -Urnm --kill-child --fork "$0" "$@"; fi
cd "$(dirname "$0")"
# `cable 1 down up`: a network of its own behind a cable. Leaves its process in $holder.
cable() {
  unshare -n sleep 100 & holder=$!; sleep 0.3
  ip link add v$1 type veth peer name eth0 netns $holder && ip link set v$1 master br0 up
  nsenter -t $holder -n sh -c "ip link set lo up; ip addr add 10.9.0.1$1/24 dev eth0; ip link set eth0 up; tc qdisc add dev eth0 root netem $3"
  tc qdisc add dev v$1 root netem $2
}
ip link set lo up; ip link add br0 type bridge; ip addr add 10.9.0.1/24 dev br0; ip link set br0 up
cable 1 "delay 20ms" "delay 20ms"; good=$holder
cable 2 "${1:-delay 20ms}" "${2:-delay 20ms}"; bad=$holder
target/release/call 10.9.0.1:8099 10.9.0.1:0 > /tmp/roost-$$ 2>&1 & server=$!
sleep 1; at=$(($(date +%s%3N) + 3000))
# The one with the bad line comes first, so that the server calls it 1.
nsenter -t $bad -n rtc/target/release/load 10.9.0.1:8099 1 24 1 9 10 $at > /tmp/roost-$$-bad & last=$!; sleep 1
nsenter -t $good -n rtc/target/release/load 10.9.0.1:8099 9 24 3 0 10 $at > /tmp/roost-$$-good &
wait $last; sleep 1
echo "=== down: $1 | up: $2"; echo "THE ONE WITH THE BAD LINE"; cat /tmp/roost-$$-bad; tc -s qdisc show dev v2 | sed -n 2p
echo "THE OTHERS"; cat /tmp/roost-$$-good
echo "sizes for the bad line: $(grep "^sizes 1 " /tmp/roost-$$ | cut -d' ' -f3- | head -30 | tr '\n' ';')"
echo "estimate: $(grep "^estimate 1 " /tmp/roost-$$ | cut -d" " -f3 | tr "\n" " ")"
grep -v "^sizes\|^switch\|^ready\|^estimate" /tmp/roost-$$ | sort | uniq -c | head -5
rm -f /tmp/roost-$$*; kill $server $good $bad
