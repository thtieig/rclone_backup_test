#!/bin/bash

# Include configuration
source "$(dirname "$0")/backup_verify_config.sh"

# Configuration values
RETRIES=3
RETRY_DELAY=5

# Function to calculate MD5 hash
calculate_md5() {
    md5sum "$1" | awk '{ print $1 }'
}

# Function to compare MD5 hashes of local and remote files
compare_md5() {
    local local_file="$1"
    local remote_file="$2"
    local backup_set="$3"

    echo "Verifying $local_file with remote path $remote_file..."

    # Calculate local file MD5 hash
    local local_md5
    local_md5=$(calculate_md5 "$local_file")
    echo "Local MD5: $local_md5"

    # Ensure TEMP_DIR exists
    mkdir -p "$TEMP_DIR"

    # Download the remote file to a temporary location (clean up any double slashes)
    temp_file="$TEMP_DIR/$(basename "$local_file")"
    echo "Downloading remote file..."
    rclone copy "$backup_set:$remote_file" "$temp_file" --quiet

    # Check if the file exists after download
    if [[ ! -f "$temp_file" ]]; then
        echo "Error: Failed to download the remote file."
        return 1
    fi

    # Calculate remote file MD5 hash
    local remote_md5
    remote_md5=$(calculate_md5 "$temp_file")
    echo "Remote MD5: $remote_md5"

    # Compare MD5 hashes
    if [[ "$local_md5" == "$remote_md5" ]]; then
        echo "MD5 hashes match. File is verified."
        rm -f "$temp_file"  # Clean up temp file
        return 0
    else
        echo "MD5 hashes do not match. Redownloading..."
        rm -f "$temp_file"  # Clean up temp file
        return 1
    fi
}

# Main loop for backup sets
for backup_set in "${!BACKUP_SETS[@]}"; do
    local_dir="${BACKUP_SETS[$backup_set]}"
    
    echo "Processing backup set: $backup_set (local path: $local_dir)"

    # Select a random file to verify from the local directory, excluding directories
    files=()
    for file in "$local_dir"/*; do
        if [[ -f "$file" ]]; then  # Ensure it's a file, not a directory
            files+=("$file")
        fi
    done

    if [[ ${#files[@]} -gt 0 ]]; then
        file="${files[RANDOM % ${#files[@]}]}"  # Random file selection

        # Start retry loop
        attempt=1
        while [[ $attempt -le $RETRIES ]]; do
            # Get the correct remote path based on backup set
            case "$backup_set" in
                *local) remote_file="${backup_set//_local/}" ;;
                *remote) remote_file="$backup_set" ;;
                *) remote_file="$backup_set" ;;
            esac

            echo "Attempt $attempt of $RETRIES for $file..."

            # Compare the files
            compare_md5 "$file" "$remote_file" "$backup_set"
            result=$?

            if [[ $result -eq 0 ]]; then
                echo "File verification succeeded."
                break
            else
                echo "Download failed. Retrying in $RETRY_DELAY seconds..."
                ((attempt++))
                sleep "$RETRY_DELAY"
            fi

            if [[ $attempt -gt $RETRIES ]]; then
                echo "Verification failed after $RETRIES attempts for $file."
            fi
        done
    else
        echo "No files found in $local_dir. Skipping backup set."
    fi
done

