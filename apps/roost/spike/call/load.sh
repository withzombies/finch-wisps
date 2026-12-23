#!/bin/sh
# Processor time of the Finch server while it forwards one camera to many.
for n in "$@"; do
  target/release/call > /dev/null 2>&1 & server=$!
  sleep 0.5
  rtc/target/release/load "$n" 8 & load=$!
  sleep 5; a=$(ps -o time= -p $server); sleep 5; b=$(ps -o time= -p $server); m=$(ps -o rss= -p $server)
  wait $load
  echo "$a $b $m" | awk '{split($1,x,":");split($2,y,":"); printf "  server: %.2f cores, %d MB\n", ((y[1]*60+y[2])-(x[1]*60+x[2]))/5, $3/1024}'
  kill $server; wait $server 2>/dev/null
done
