#!/bin/bash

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
  --files=N             Set the number of files to check per backup set (default: 2)
  --notify-always       Always send an email notification, regardless of the result
  --email=EMAIL         Override the default email address for notifications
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
        --files=*)
            TEST_FILE_COUNT="${arg#*=}"
            shift
            ;;
        --notify-always)
            NOTIFY_ALWAYS=true
            shift
            ;;
        --email=*)
            EMAIL="${arg#*=}"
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
    local remote_file=$5
    local retry_count=0
    local max_retries=3
    local success=false
    local retried=0
    local fail_after_retries=false

    while [ $retry_count -lt $max_retries ]; do
        # Download the file from backup for each retry
        log "Attempting to download file from remote: rclone copy \"$remote_file\" \"$TEMP_DIR/$label/\" --include \"$relative_path\" --quiet"
        rclone copy "$remote_file" "$TEMP_DIR/$label/" --include "$relative_path" --quiet

        # Perform the comparison
        if cmp -s "$source_file" "$TEMP_DIR/$label/$relative_path"; then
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
    
    # Clean up the file after verification
    rm -f "$TEMP_DIR/$label/$relative_path"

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
            echo "  rclone check \"$source_file\" $remote_file --include \"$relative_path\"" >> "$SUMMARY_FILE"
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
        mkdir -p "$TEMP_DIR/$label/$(dirname "$relative_path")"

        # Perform the file verification with retry
        verify_file_with_retry "$file" "$relative_path" "$label" "$file" "$remote"
    done
}

# Start verification process
echo "Backup verification started at $(date)" > "$LOG_FILE"
echo "Summary of Backup Verification" > "$SUMMARY_FILE"

# Iterate over the BACKUP_SETS and process them
for backup in "${!BACKUP_SETS[@]}"; do
    if [[ "$backup" == *"_local" ]]; then
        local_dir=${BACKUP_SETS[$backup]}
        remote_dir=${BACKUP_SETS["${backup/_local/_remote}"]}
        verify_files "$backup" "$local_dir" "$remote_dir"
        rm -rf "$TEMP_DIR/$backup"  # Only delete the temporary files after processing each backup set
    fi
done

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

