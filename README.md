# vsa-config-backup

[![License](https://img.shields.io/github/license/zadro/vsa-config-backup?style=flat-square)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/zadro/vsa-config-backup?style=flat-square)](https://github.com/zadro/vsa-config-backup/commits/main)
![Veeam](https://img.shields.io/badge/Veeam%20Software%20Appliance-13.2-00B336?style=flat-square&logo=veeam&logoColor=white)
![Shell](https://img.shields.io/badge/shell-bash-4EAA25?style=flat-square&logo=gnubash&logoColor=white)
![Requires](https://img.shields.io/badge/requires-curl%20%7C%20jq-blue?style=flat-square)

Configure the Veeam Software Appliance (VSA) configuration backup without a Windows console.

In Veeam Backup & Replication 13.2, the appliance's web UI has no Configuration Backup settings. Left alone, the job runs daily to the Default Backup Repository on the appliance's own disk, unencrypted, and every report warns that credentials and the server certificate were skipped. Creating an encryption password in the web UI then disables the job until encryption is turned on, in settings the web UI doesn't have.

The appliance's REST API, on port 443 like the web UI, can edit the job. This script uses it to point configuration backups at a standalone repository off the appliance, turn on encryption, re-enable the job, and run it once.

The full write-up, including why the appliance can't back itself up and how it fits a 3-2-1 design on Proxmox, is in [Veeam Software Appliance on Proxmox](https://www.zadrosolutions.com/insights/veeam-software-appliance-proxmox).

## Requirements

- Veeam Software Appliance 13.2 (tested on build 13.2.0.193)
- `bash`, `curl`, and `jq` on the machine running the script (macOS ships bash 3.2, which works)
- The `veeamadmin` account password
- An encryption password created in the web UI under Credentials & Passwords. Store it outside the appliance, because a configuration restore needs it.
- A standalone repository for configuration backups, such as an Azure Blob or S3 repository in its own folder. It can't be a scale-out backup repository or one of its extents.

## Usage

Run it from any machine with `bash`, `curl`, and `jq` that can reach the appliance on port 443.

```bash
bash vsa-config-backup.sh
```

Or pass the appliance's FQDN as the first argument.

```bash
bash vsa-config-backup.sh vsa.example.com
```

Nothing in the script needs editing. Without an argument it asks for the appliance's FQDN, then prompts for the `veeamadmin` password, then shows two numbered menus. The first lists the repositories that can hold configuration backups, with scale-out repository extents already left out. Pick one that isn't on the appliance's own disk, which rules out the Default Backup Repository. The second lists your encryption passwords by hint. The third sets the job's email notifications to failures only, warnings and failures, every run, or leaves them as they are, and asks for recipients if you change them.

The script then saves the current settings to `configbackup-original.json`, applies the change, and starts one configuration backup. A successful run ends with `"state": "Stopped"` and `"result": "Success"`, and the next report shows the new target with no warnings.

## What the API requires

- `lastSuccessfulBackup` must be included in the PUT. Leaving it out returns a 400.
- SNMP notifications must be off unless SNMP is configured in General Options, or the update returns a 400. The script turns them off.
- The schedule's `localTime` is treated as UTC, even with the appliance set to a local time zone, so `10:00` runs at 10:00 UTC.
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

## Disclaimer

This script is provided **"as is"**, without any warranties or guarantees. It isn't an official Veeam tool. Review it and test it against your own appliance before relying on it.

## Credits

- Developed by **Dario Zadro**, [www.zadrosolutions.com](https://www.zadrosolutions.com).
- Background and full write-up in [Veeam Software Appliance on Proxmox](https://www.zadrosolutions.com/insights/veeam-software-appliance-proxmox).

## License

Licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
