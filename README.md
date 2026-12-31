# vsa-config-backup

Configure the Veeam Software Appliance (VSA) configuration backup without a Windows console.

In Veeam Backup & Replication 13.2, the appliance's web UI has no Configuration Backup settings. Left alone, the job runs daily to the Default Backup Repository on the appliance's own disk, unencrypted, and every report warns that credentials and the server certificate were skipped. Creating an encryption password in the web UI then disables the job until encryption is turned on, in settings the web UI doesn't have.

The appliance's REST API, on port 443 like the web UI, can edit the job. This script uses it to point configuration backups at a standalone repository off the appliance, turn on encryption, re-enable the job, and run it once.

The full write-up, including why the appliance can't back itself up and how it fits a 3-2-1 design on Proxmox, is in [Veeam Software Appliance on Proxmox: A Backup Design for Small and Midsize Companies](https://www.zadrosolutions.com/insights/veeam-software-appliance-proxmox).

## Requirements

- Veeam Software Appliance 13.2 (tested on build 13.2.0.193)
- `bash`, `curl`, and `jq` on the machine running the script (macOS ships bash 3.2, which works)
- The `veeamadmin` account password
- An encryption password created in the web UI under Credentials & Passwords. Store it outside the appliance, because a configuration restore needs it.
- A standalone repository for configuration backups, such as an Azure Blob or S3 repository in its own folder. It can't be a scale-out backup repository or one of its extents.

## Usage

Edit the variables at the top of the script.

```bash
VSA="https://vsa.example.com"        # your appliance
REPO_NAME="Azure Storage (Config)"   # name of the standalone repository
PASS_HINT="Config backup"            # hint of the encryption password
```

Then run it.

```bash
bash vsa-config-backup.sh
```

It prompts for the `veeamadmin` password, finds the repository and password by name, confirms the repository isn't part of a scale-out repository, saves the current settings to `configbackup-original.json`, applies the change, and starts one configuration backup. A successful run ends with `"state": "Stopped"` and `"result": "Success"`, and the next report shows the new target with no warnings.

## What the API requires

- `lastSuccessfulBackup` must be sent back exactly as read. Removing it returns a 400.
- SNMP notifications must be off unless SNMP is configured in General Options, or the update returns a 400. The script turns them off.
- The schedule's `localTime` is UTC on the appliance, so `10:00` runs at 10:00 UTC.
- The login token expires after a few minutes, so run the script in one go.

## Undo

Send the saved settings back with the same call, using a fresh token.

```bash
curl -sk -X PUT -H "Authorization: Bearer $TOKEN" -H "x-api-version: 1.3-rev3" \
  -H "Content-Type: application/json" --data @configbackup-original.json \
  "$VSA/api/v1/configBackup"
```

## Notes

- `curl -k` skips certificate checks for the appliance's self-signed certificate. Drop it once a trusted certificate is installed.
- This is not an official Veeam tool. Test it against your own appliance first.

## License

MIT
