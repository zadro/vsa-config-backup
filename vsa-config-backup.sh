#!/usr/bin/env bash
# vsa-config-backup.sh
# Retarget and encrypt the Veeam Software Appliance configuration backup through the REST API,
# without the Windows console. Built against Veeam Backup & Replication 13.2 (build 13.2.0.193).
# Article: https://www.zadrosolutions.com/insights/veeam-software-appliance-proxmox
# Requires curl and jq. Run from any machine that reaches the appliance on port 443.
set -euo pipefail

VSA="https://vsa.example.com"
API="1.3-rev3"
REPO_NAME="Azure Storage (Config)"   # standalone repository, not part of a scale-out repository
PASS_HINT="Config backup"            # hint of the encryption password created in the web UI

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

REPO_ID=$(curl -sk "${H[@]}" "$VSA/api/v1/backupInfrastructure/repositories" \
  | jq -r --arg n "$REPO_NAME" '.data[] | select(.name==$n) | .id')
PASS_ID=$(curl -sk "${H[@]}" "$VSA/api/v1/encryptionPasswords" \
  | jq -r --arg h "$PASS_HINT" '.data[] | select(.hint==$h) | .id')
[ -n "$REPO_ID" ] && [ -n "$PASS_ID" ] || { echo "Repository or password not found"; exit 1; }

if curl -sk "${H[@]}" "$VSA/api/v1/backupInfrastructure/scaleOutRepositories" | grep -q "$REPO_ID"; then
  echo "That repository is part of a scale-out repository and can't hold configuration backups"
  exit 1
fi

# Save the current settings, which also serve as the undo file
curl -sk "${H[@]}" "$VSA/api/v1/configBackup" > configbackup-original.json

# Enable the job, set the target and encryption, and turn off SNMP unless it's configured in General Options
jq --arg r "$REPO_ID" --arg p "$PASS_ID" \
  '.isEnabled=true | .backupRepositoryId=$r | .encryption.isEnabled=true
   | .encryption.passwordId=$p | .notifications.SNMPEnabled=false' \
  configbackup-original.json > configbackup-new.json

curl -sk -X PUT "${H[@]}" -H "Content-Type: application/json" \
  --data @configbackup-new.json "$VSA/api/v1/configBackup" \
  | jq '{isEnabled, backupRepositoryId, encryption}'

# Run it once and check the result
SESSION=$(curl -sk -X POST "${H[@]}" "$VSA/api/v1/configBackup/backup" | jq -r .id)
sleep 30
curl -sk "${H[@]}" "$VSA/api/v1/sessions/$SESSION" | jq '{state, result: .result.result}'
