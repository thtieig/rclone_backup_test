#!/bin/bash -x

# Get the absolute path of the directory where the script is located
SCRIPT_DIR=$(dirname "$(realpath "$0")")

# Path to the configuration file
CONFIG_FILE="$SCRIPT_DIR/backup_verify_config.sh"

# Load config
source "$CONFIG_FILE"

# Ensure BASE_DIR exists, but only TEMP_DIR is cleared after execution
mkdir -p "$BASE_DIR"
mkdir -p "$TEMP_DIR"

# Report vars
SUMMARY_FILE="$TEMP_DIR/summary.log"
SUCCESS_COUNT=0
FAIL_COUNT=0
RETRIES_COUNT=0

# Show help and exit
show_help() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --help, -h            Show this help message and exit
  --quiet               Suppress all output to the console
  --number-of-files=N   Set the number of files to check per backup set (default: 2)
  --notify-always       Always send an email notification, regardless of the result
  --email=EMAIL         Override the default email address for notifications
  --file=FILE           Specify a specific file to verify
EOF
    exit 0
}

# Parse arguments
for arg in "$@"; do
    case $arg in
        --help|-h)
            show_help
            ;;
        --quiet)
            QUIET=true
            shift
            ;;
        --number-of-files=*|--files=* )
            TEST_FILE_COUNT="${arg#*=}"
            shift
            ;;
        --notify-always)
            NOTIFY_ALWAYS=true
            shift
            ;;
        --email=* )
            EMAIL="${arg#*=}"
            shift
            ;;
        --file=* )
            SPECIFIED_FILE="${arg#*=}"
            shift
            ;;
    esac
done

# Log and optionally print messages
log() {
    echo "$1" >> "$LOG_FILE"
    if ! $QUIET; then
        echo "$1"
    fi
}

# Function to verify a single file with retry logic
verify_file_with_retry() {
    local file=$1
    local relative_path=$2
    local label=$3
    local source_file=$4
    local remote_backupset=$5
    local retry_count=0
    local max_retries=3
    local success=false
    local retried=0
    local fail_after_retries=false

    while [ $retry_count -lt $max_retries ]; do
        # Download the file from backup for each retry
        log "Attempting to download file from remote: rclone copy \"$remote_backupset:/$relative_path\" \"$TEMP_DIR/$label/\""
        file_name=$(basename "$source_file")
        log "Filename: $file_name"
        echo "wait"
        read void
        rclone copy "$remote_backupset:/$relative_path" "$TEMP_DIR/$label/"
        echo "wait"
        read void
        # Perform the comparison
        if cmp -s "$source_file" "$TEMP_DIR/$label/$file_name"; then
            log "File $relative_path verified successfully on attempt $((retry_count + 1))."
            SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
            success=true
            retried=$retry_count
            break
        else
            log "File $relative_path failed verification on attempt $((retry_count + 1))! Source and backup files differ or backup file is missing."
            fail_after_retries=true

            # If retries remain, sleep before retrying
            if [ $retry_count -lt $((max_retries - 1)) ]; then
                echo "Retrying verification in 5 seconds... (Attempt $((retry_count + 2))/$max_retries)"
                sleep 5
            fi
        fi
        retry_count=$((retry_count + 1))
    done
    
    # Clean up the temporary local file after verification
    rm -f "$TEMP_DIR/$label/$file_name"

    if [ "$success" = true ]; then
        # Add success result to the summary
        if [ $retried -gt 0 ]; then
            echo "  ✓ $relative_path - Success (retried $retried times)" >> "$SUMMARY_FILE"
            RETRIES_COUNT=$((RETRIES_COUNT + 1))
        else
            echo "  ✓ $relative_path - Success" >> "$SUMMARY_FILE"
        fi
    else
        # File failed all retries, increment fail count and provide the rclone command
        if [ "$fail_after_retries" = true ]; then
            echo "  ✗ $relative_path - Failed" >> "$SUMMARY_FILE"
            FAIL_COUNT=$((FAIL_COUNT + 1))

            # Generate the rclone compare command to manually verify the file
            echo "  [Manual Check] To verify, run the following command:" >> "$SUMMARY_FILE"
            echo "  rclone copy \"$remote_backupset\" \"$TEMP_DIR/$label/\" " >> "$SUMMARY_FILE"
            echo "  Manually compare \"$source_file\" with \"$TEMP_DIR/$label/$file_name\" " >> "$SUMMARY_FILE"
            echo "  Do NOT forget to cleanup \"$TEMP_DIR\" after checking." >> "$SUMMARY_FILE"
            echo "" >> "$SUMMARY_FILE"
        fi
    fi
}

# Function to verify files
verify_files() {
    local label=$1
    local source_dir=$2
    local remote=$3

    log "Verifying backup for $label"
    echo -e "\nBackup Set: $label" >> "$SUMMARY_FILE"

    # Randomly select TEST_FILE_COUNT files safely
    readarray -t files < <(find "$source_dir" -type f -print0 | shuf -z -n "$TEST_FILE_COUNT" | xargs -0 -I{} printf '%s\n' {})

    for file in "${files[@]}"; do
        log "Testing file: $file"

        # Strip the source directory prefix
        relative_path=${file#"$source_dir"}

        # Create a subdirectory in TEMP_DIR for this backup
        mkdir -p "$TEMP_DIR/$label"

        # Perform the file verification with retry
        verify_file_with_retry "$file" "$relative_path" "$label" "$file" "$remote"
    done
}

# Function to verify a specific file
verify_specific_file() {
    local file=$1
    local relative_path
    local label
    local source_file
    local remote_file

    # Find corresponding backup set
    for backup in "${!BACKUP_SETS[@]}"; do
        local_dir=${BACKUP_SETS["${backup/_remote/_local}"]}
        remote_dir=${BACKUP_SETS["${backup/_local/_remote}"]}

        if [[ "$file" == $local_dir* ]]; then
            label="$backup"
            source_file="$file"
            # Strip the local directory part to get the relative file path for remote
            relative_path=${file#"$local_dir"}

            # Ensure the remote path does not have an extra slash
            remote_dir="${remote_dir%/}"

            # Ensure the remote file path is constructed correctly
            remote_file="${remote_dir}${relative_path}"

            log "Remote file path for rclone: $remote_file"  # Debugging log
echo "waiiiit" ; read void
            # Now call the verification function with the correct paths
            verify_file_with_retry "$file" "$relative_path" "$label" "$source_file" "$remote_file"
            return
        fi
    done

    log "No matching backup set found for $file"
}

# Start verification process
echo "Backup verification started at $(date)" > "$LOG_FILE"
echo "Summary of Backup Verification" > "$SUMMARY_FILE"

# Check if --file flag is set
if [ -n "$SPECIFIED_FILE" ]; then
    verify_specific_file "$SPECIFIED_FILE"
else
    # Iterate over the BACKUP_SETS and process them
    for backup in "${!BACKUP_SETS[@]}"; do
        if [[ "$backup" == *"_local" ]]; then
            local_dir=${BACKUP_SETS[$backup]}
            remote_dir=${BACKUP_SETS["${backup/_local/_remote}"]}
            verify_files "$backup" "$local_dir" "$remote_dir"
            rm -rf "$TEMP_DIR/$backup"  # Only delete the temporary files after processing each backup set
        fi
    done
fi

# Final summary
TOTAL_COUNT=$((SUCCESS_COUNT + FAIL_COUNT))
echo -e "\nVerification Completed at $(date)" >> "$SUMMARY_FILE"
echo -e "\nTotal Files Checked: $TOTAL_COUNT" >> "$SUMMARY_FILE"
echo "  ✓ Success: $SUCCESS_COUNT" >> "$SUMMARY_FILE"
echo "  ✗ Failed: $FAIL_COUNT" >> "$SUMMARY_FILE"
if [ $RETRIES_COUNT -gt 0 ]; then
    echo "  (Note: $RETRIES_COUNT files retried)" >> "$SUMMARY_FILE"
fi

log "Backup verification completed at $(date)"
cat "$SUMMARY_FILE" >> "$LOG_FILE"

# Show the summary in the console when running manually
if ! $QUIET; then
    cat "$SUMMARY_FILE"
fi

# Email notifications if there are failures
if $NOTIFY_ALWAYS || [[ $FAIL_COUNT -gt 0 ]]; then
    mail -s "Backup Verification Report" "$EMAIL" < "$LOG_FILE"
fi

# Cleanup TEMP_DIR but preserve BASE_DIR
rm -rf "$TEMP_DIR"
