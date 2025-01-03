
# Backup Verification Script - v1.1

This script verifies that backup files are correctly copied and intact by comparing a randomly selected set of files between local directories and remote storage locations using *rclone*.
In case of failure, it will retry 3 times, just to be sure.  
At the end of the run, a report is generated.  

## Requirements

- **rclone**: The script uses `rclone` to interact with remote storage.
- **bash**: The script is written in bash, and requires a bash-compatible shell to run.

## Installation and Setup

### 1. Install rclone

Follow the installation instructions from the official rclone website: https://rclone.org/install/

### 2. Configure rclone

Before running the script, ensure that rclone is configured with the correct remote storage locations. You can configure rclone by running:
```
rclone config
```

### 3. Download and Prepare the Script

Clone or download the repository, and save the script to your preferred directory. Then, navigate to that directory and ensure the script is executable:
```bash
chmod +x backup_verify.sh
```

### 4. Configure the Script

#### 4.1 Set the Configuration File

**THIS IS A MUST REQUIREMENT**  
Rename the `backup_verify_config.sh_template` to `backup_verify_config.sh` and edit the configuration values.  
We do recommend to set `chmod 600 backup_verify_config.sh` to protect the information inside.  

### 5. Set Up Scheduled Runs

To run the script periodically (e.g., once a month or weekly), you can use cron jobs. The following example sets up cron jobs via `/etc/cron.d` to run the verification checks:

#### Example: `/etc/cron.d/backup_verify`

```bash
# Run backup verification every Monday at 1 AM
1 1 * * 1 user1 /path/to/backup_verify.sh --quiet --files=1

# Run backup verification on the 3rd of every month at 4 AM (10 files)
0 4 3 * * user1 /path/to/backup_verify.sh --quiet --files=10
```

### 6. Run the Script Manually

To run the script manually, you can simply execute it in your terminal:
```bash
./backup_verify.sh
```
You can always see all the options available using the flag `-h`.  

### 7. Email Notifications

The script sends email notifications with the verification results, if enabled. Ensure that the system has a working mail setup, and that the email address in the configuration file is correct.

### 8. Log Files

The script generates logs of each backup verification, which are stored in the log file set in `LOG_FILE`. This can be useful for troubleshooting and auditing.

## License

This script is distributed under the MIT License.

