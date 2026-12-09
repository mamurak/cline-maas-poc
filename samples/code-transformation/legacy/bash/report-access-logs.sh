#!/bin/bash
# report-access-logs.sh - daily summary of web server access logs
# Usage: report-access-logs.sh [logdir] [date YYYY-MM-DD]
# Log format: combined log format plus response time in ms as last field.
# Mails the report if the 5xx rate is above the threshold.
# SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.

LOGDIR=${1:-/var/log/nginx}
DAY=${2:-$(date -d yesterday +%Y-%m-%d)}
OUT=/var/tmp/access-report-$DAY
THRESHOLD=2      # percent 5xx
MAILTO=webteam@corp.example.com
TMP=/tmp/report.$$

mkdir -p $OUT

# day in log format, e.g. 08/Dec/2026
LOGDAY=$(date -d "$DAY" +%d/%b/%Y)

# collect all lines of that day from current and rotated (gz) logs
( cat $LOGDIR/access.log* 2>/dev/null; zcat $LOGDIR/access.log*.gz 2>/dev/null ) | grep "\[$LOGDAY" > $TMP

TOTAL=$(wc -l < $TMP)
if [ "$TOTAL" -eq 0 ]; then
  echo "no requests for $DAY"; rm -f $TMP; exit 0
fi

# requests per status class
awk '{print substr($9,1,1)"xx"}' $TMP | sort | uniq -c | sort -k2 > $OUT/status.txt
ERR5=$(awk '$9 ~ /^5/ {n++} END {print n+0}' $TMP)
RATE=$(echo "scale=2; $ERR5*100/$TOTAL" | bc)

# top 10 URLs (without query string) and top 10 clients
awk '{split($7,a,"?"); print a[1]}' $TMP | sort | uniq -c | sort -rn | head -10 > $OUT/top-urls.txt
awk '{print $1}' $TMP | sort | uniq -c | sort -rn | head -10 > $OUT/top-clients.txt

# response time: average and 95th percentile (last field)
awk '{print $NF}' $TMP | sort -n > $TMP.rt
AVG=$(awk '{s+=$1} END {printf "%.1f", s/NR}' $TMP.rt)
P95=$(awk -v n=$TOTAL 'NR==int(n*0.95+0.5) {print; exit}' $TMP.rt)

# requests and 5xx per hour as CSV
echo "hour,requests,errors_5xx" > $OUT/hourly.csv
awk -F: '{split($0,s," "); h=$2; r[h]++; if (s[9] ~ /^5/) e[h]++} END {for (h in r) print h","r[h]","e[h]+0}' $TMP | sort >> $OUT/hourly.csv

# summary
{
  echo "Access log report for $DAY"
  echo "=============================="
  echo "Total requests : $TOTAL"
  echo "5xx errors     : $ERR5 ($RATE %)"
  echo "Avg resp time  : $AVG ms"
  echo "P95 resp time  : $P95 ms"
  echo
  echo "Status classes:";  cat $OUT/status.txt
  echo; echo "Top URLs:";    cat $OUT/top-urls.txt
  echo; echo "Top clients:"; cat $OUT/top-clients.txt
} > $OUT/summary.txt

cat $OUT/summary.txt

if [ $(echo "$RATE > $THRESHOLD" | bc) -eq 1 ]; then
  mail -s "[WARN] 5xx rate $RATE% on $(hostname) for $DAY" -a $OUT/hourly.csv $MAILTO < $OUT/summary.txt
fi

rm -f $TMP $TMP.rt
