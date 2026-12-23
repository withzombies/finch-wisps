#!/bin/sh
# What the server needs while so many people meet. `load.sh 10 25 50`
cd "$(dirname "$0")"
for n in "$@"; do
  target/release/call 127.0.0.1:8099 127.0.0.1:0 > /dev/null 2>&1 & server=$!
  sleep 0.5
  rtc/target/release/load 127.0.0.1:8099 "$n" 12 6 & load=$!
  sleep 8; a=$(ps -o time= -p $server); sleep 8; b=$(ps -o time= -p $server); m=$(ps -o rss= -p $server)
  wait $load
  echo "$a $b $m" | awk '{split($1,x,":");split($2,y,":"); printf "  server: %.2f cores, %d MB\n", ((y[1]*60+y[2])-(x[1]*60+x[2]))/8, $3/1024}'
  kill $server; wait $server 2>/dev/null
done
