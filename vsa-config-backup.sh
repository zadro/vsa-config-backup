#!/usr/bin/env bash
# vsa-config-backup.sh
# Retarget and encrypt the Veeam Software Appliance configuration backup through the REST API,
# without the Windows console. Built against Veeam Backup & Replication 13.2 (build 13.2.0.193).
# Author: Dario Zadro, Zadro Solutions (https://www.zadrosolutions.com)
# Article: https://www.zadrosolutions.com/insights/veeam-software-appliance-proxmox
# Repository: https://github.com/zadro/vsa-config-backup
# License: MIT
# Requires bash, curl and jq. Run from any machine that reaches the appliance on port 443.
set -euo pipefail

API="1.3-rev3"

# Numbered menu. Reads "id<TAB>label" lines on stdin, prints the chosen id.
pick() {
  local i=0 n id label
  local ids=()
  while IFS=$'\t' read -r id label; do
    i=$((i+1)); ids[$i]=$id
    printf '%2d) %s\n' "$i" "$label" >&2
  done
  [ "$i" -gt 0 ] || { echo "Nothing to choose from" >&2; return 1; }
  read -rp "$1 [1-$i]: " n < /dev/tty
  case "$n" in ''|*[!0-9]*) echo "Invalid choice" >&2; return 1 ;; esac
  [ "$n" -ge 1 ] && [ "$n" -le "$i" ] || { echo "Invalid choice" >&2; return 1; }
  echo "${ids[$n]}"
}

# Appliance address from the first argument, or prompt for it
VSA="${1:-}"
[ -n "$VSA" ] || read -rp "Appliance FQDN (for example vsa.example.com): " VSA
VSA="${VSA%/}"
case "$VSA" in https://*) ;; http://*) VSA="https://${VSA#http://}" ;; *) VSA="https://$VSA" ;; esac
[ "$VSA" != "https://" ] || { echo "No appliance address given"; exit 1; }

read -rsp "veeamadmin password: " PW; echo
TOKEN=$(curl -sk -X POST "$VSA/api/oauth2/token" \
  -H "x-api-version: $API" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data-urlencode "grant_type=password" \
  --data-urlencode "username=veeamadmin" \
  --data-urlencode "password=$PW" | jq -r .access_token)
unset PW
[ "$TOKEN" != "null" ] || { echo "Login failed"; exit 1; }
H=(-H "Authorization: Bearer $TOKEN" -H "x-api-version: $API")

# List repositories, leaving out scale-out repository extents, which can't hold configuration backups
SOBR=$(curl -sk "${H[@]}" "$VSA/api/v1/backupInfrastructure/scaleOutRepositories")
REPOS=$(curl -sk "${H[@]}" "$VSA/api/v1/backupInfrastructure/repositories" \
  | jq -r '.data[] | "\(.id)\t\(.name) (\(.type))"' \
  | while IFS=$'\t' read -r id label; do
      printf '%s' "$SOBR" | grep -q "$id" || printf '%s\t%s\n' "$id" "$label"
    done)

echo
echo "Repositories that can hold configuration backups. Choose one that isn't on the appliance's own disk."
REPO_ID=$(printf '%s\n' "$REPOS" | pick "Repository")

echo
echo "Encryption passwords"
PASS_ID=$(curl -sk "${H[@]}" "$VSA/api/v1/encryptionPasswords" \
  | jq -r '.data[] | "\(.id)\t\(.hint)"' | pick "Password")

echo
echo "Email notifications for the configuration backup job"
NOTIFY=$(printf '%b\n' "keep\tLeave as they are" "error\tFailures only" "warning\tWarnings and failures" "all\tEvery run, including successes" | pick "Notifications")
RECIPIENTS=""
if [ "$NOTIFY" != "keep" ]; then
  read -rp "Email recipients, comma separated: " RECIPIENTS < /dev/tty
  [ -n "$RECIPIENTS" ] || { echo "No recipients given"; exit 1; }
fi

# Save the current settings, which also serve as the undo file
curl -sk "${H[@]}" "$VSA/api/v1/configBackup" > configbackup-original.json

# Enable the job, set the target and encryption, and turn off SNMP unless it's configured in General Options
jq --arg r "$REPO_ID" --arg p "$PASS_ID" \
  '.isEnabled=true | .backupRepositoryId=$r | .encryption.isEnabled=true
   | .encryption.passwordId=$p | .notifications.SNMPEnabled=false' \
  configbackup-original.json > configbackup-new.json

# Apply the notification choice to the job's own email settings
if [ "$NOTIFY" != "keep" ]; then
  jq --arg n "$NOTIFY" --arg r "$RECIPIENTS" '
    .notifications.SMTPSettings.settingsType="Custom"
    | .notifications.SMTPSettings.isEnabled=true
    | .notifications.SMTPSettings.recipients=($r | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)))
    | .notifications.SMTPSettings.notifyOnError=true
    | .notifications.SMTPSettings.notifyOnWarning=($n != "error")
    | .notifications.SMTPSettings.notifyOnSuccess=($n == "all")' \
    configbackup-new.json > configbackup-tmp.json && mv configbackup-tmp.json configbackup-new.json
fi

echo
curl -sk -X PUT "${H[@]}" -H "Content-Type: application/json" \
  --data @configbackup-new.json "$VSA/api/v1/configBackup" \
  | jq '{isEnabled, backupRepositoryId, encryption, email: .notifications.SMTPSettings}'

# Run it once and check the result
SESSION=$(curl -sk -X POST "${H[@]}" "$VSA/api/v1/configBackup/backup" | jq -r .id)
printf "Configuration backup running"
for _ in $(seq 1 60); do
  sleep 5
  STATUS=$(curl -sk "${H[@]}" "$VSA/api/v1/sessions/$SESSION")
  [ "$(echo "$STATUS" | jq -r .state)" = "Stopped" ] && break
  printf "."
done
echo
echo "$STATUS" | jq '{state, result: .result.result, message: .result.message}'
