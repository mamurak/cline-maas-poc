#!/bin/bash
# backup-network-configs.sh - nightly backup of switch and router configurations
# Reads devices.txt (hostname type), pulls the running config over SSH,
# keeps 14 days, reports changes since the last backup and commits to git.
# Cron: 30 1 * * * /opt/netbackup/backup-network-configs.sh
# SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.

BASE=/opt/netbackup
DEVICES=$BASE/devices.txt
REPO=$BASE/configs
USER=netbackup
PASS='CHANGE-ME-device-password'     # legacy: password in the script
KEEP_DAYS=14
TODAY=$(date +%Y%m%d)
FAILED=""
CHANGED=""

cd $REPO || exit 1

while read HOST TYPE; do
  [ -z "$HOST" ] && continue
  [[ "$HOST" == \#* ]] && continue

  case $TYPE in
    ios)   CMD="show running-config" ;;
    nxos)  CMD="show running-config" ;;
    junos) CMD="show configuration | display set" ;;
    *)     echo "unknown type $TYPE for $HOST"; continue ;;
  esac

  FILE=$HOST/$HOST-$TODAY.cfg
  mkdir -p $HOST
  sshpass -p "$PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 $USER@$HOST "$CMD" > $FILE 2>/dev/null
  if [ $? -ne 0 ] || [ ! -s $FILE ]; then
    FAILED="$FAILED $HOST"
    rm -f $FILE
    continue
  fi

  # strip lines that change on every run
  sed -i '/^! Last configuration change/d; /^! NVRAM config last updated/d; /^ntp clock-period/d' $FILE

  LAST=$(ls -1 $HOST/$HOST-*.cfg | grep -v $TODAY | sort | tail -1)
  if [ -n "$LAST" ] && ! diff -q $LAST $FILE >/dev/null; then
    CHANGED="$CHANGED $HOST"
    diff -u $LAST $FILE > $HOST/$HOST-$TODAY.diff
  fi
  cp $FILE $HOST/$HOST-latest.cfg
done < $DEVICES

# rotation
find $REPO -name "*.cfg" -not -name "*-latest.cfg" -mtime +$KEEP_DAYS -delete
find $REPO -name "*.diff" -mtime +$KEEP_DAYS -delete

# git
git add -A
git commit -q -m "backup $TODAY changed:${CHANGED:- none} failed:${FAILED:- none}"

# report
if [ -n "$FAILED" ] || [ -n "$CHANGED" ]; then
  {
    echo "Network config backup $TODAY"
    echo "Failed :${FAILED:- none}"
    echo "Changed:${CHANGED:- none}"
    for h in $CHANGED; do echo; echo "==== $h"; cat $h/$h-$TODAY.diff; done
  } | mail -s "netbackup $TODAY" netops@corp.example.com
fi
