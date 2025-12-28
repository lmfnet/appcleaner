#!/bin/bash

# File: cleaner.sh
# App Cleaner for Arch Linux

set -euo pipefail

# Globals
APP_NAME=""
TYPE="all"
DRY_RUN=false
VERBOSE=false
FORCE=false
BACKUP=false
INTERACTIVE=false

BACKUP_DIR=""
USER_PATHS=(
    "$HOME/.config"
    "$HOME/.local/share"
    "$HOME/.cache"
    "$HOME/Documents"
    "$HOME/Downloads"
    "$HOME/Desktop"
)
SYSTEM_PATHS=(
    "/usr/share"
    "/usr/local/share"
    "/opt"
    "/var/lib"
    "/var/cache"
)

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
NC='\033[0m' # No Color

# Function: Write log message
write_log() {
    local level="$1"
    local message="$2"
    local color=""

    case "$level" in
        INFO)    color="$CYAN" ;;
        WARN)    color="$YELLOW" ;;
        ERROR)   color="$RED" ;;
        SUCCESS) color="$GREEN" ;;
        DEBUG)   color="$GRAY" ;;
    esac

    if [[ "$level" == "DEBUG" && "$VERBOSE" == false ]]; then
        return
    fi

    echo -e "${color}[$level]${NC} $message"
}

# Function: Confirm action
confirm_action() {
    local message="$1"
    
    if [[ "$FORCE" == true ]]; then
        return 0
    fi

    read -r -p "$message [y/N]: " response
    [[ "$response" =~ ^[Yy]$ ]]
}

# Function: Find app files
find_app_files() {
    local app="$1"
    shift
    local locations=("$@")
    local results=()

    for loc in "${locations[@]}"; do
        if [[ ! -d "$loc" ]]; then
            continue
        fi

        # Find files/dirs matching the app name (case-insensitive)
        while IFS= read -r -d '' file; do
            results+=("$file")
        done < <(find "$loc" -iname "*$app*" -print0 2>/dev/null || true)
    done

    # Remove duplicates and sort
    printf '%s\n' "${results[@]}" | sort -u
}

# Function: Backup files
backup_files() {
    local files=("$@")
    
    if [[ ! -d "$BACKUP_DIR" ]]; then
        mkdir -p "$BACKUP_DIR"
    fi

    for file in "${files[@]}"; do
        if [[ -e "$file" ]]; then
            # Create relative path structure in backup
            local rel_path="${file#/}"
            local target="$BACKUP_DIR/${rel_path//\//_}"
            
            if cp -r "$file" "$target" 2>/dev/null; then
                write_log "DEBUG" "Backed up: $file"
            else
                write_log "WARN" "Backup failed for: $file"
            fi
        fi
    done

    write_log "SUCCESS" "Backup complete: $BACKUP_DIR"
}

# Function: Remove files
remove_files() {
    local files=("$@")
    
    for file in "${files[@]}"; do
        if [[ "$DRY_RUN" == true ]]; then
            write_log "INFO" "[DryRun] Would remove: $file"
        else
            if rm -rf "$file" 2>/dev/null; then
                write_log "SUCCESS" "Removed: $file"
            else
                write_log "ERROR" "Failed to remove: $file"
            fi
        fi
    done
}

# Function: Clean systemd user services
clean_systemd_user() {
    local app="$1"
    local service_dir="$HOME/.config/systemd/user"
    
    if [[ ! -d "$service_dir" ]]; then
        return
    fi

    local services=()
    while IFS= read -r -d '' service; do
        services+=("$service")
    done < <(find "$service_dir" -iname "*$app*" -print0 2>/dev/null || true)

    for service in "${services[@]}"; do
        if [[ "$DRY_RUN" == true ]]; then
            write_log "INFO" "[DryRun] Would remove systemd service: $service"
        elif [[ "$FORCE" == true ]] || confirm_action "Delete systemd service: $service?"; then
            if rm -f "$service" 2>/dev/null; then
                write_log "SUCCESS" "Deleted systemd service: $service"
                systemctl --user daemon-reload 2>/dev/null || true
            else
                write_log "ERROR" "Failed to delete systemd service: $service"
            fi
        fi
    done
}

# Function: Clean desktop entries
clean_desktop_entries() {
    local app="$1"
    local desktop_dirs=("$HOME/.local/share/applications" "/usr/share/applications")
    
    for dir in "${desktop_dirs[@]}"; do
        if [[ ! -d "$dir" ]]; then
            continue
        fi

        local entries=()
        while IFS= read -r -d '' entry; do
            entries+=("$entry")
        done < <(find "$dir" -iname "*$app*.desktop" -print0 2>/dev/null || true)

        for entry in "${entries[@]}"; do
            if [[ "$DRY_RUN" == true ]]; then
                write_log "INFO" "[DryRun] Would remove desktop entry: $entry"
            elif [[ "$FORCE" == true ]] || confirm_action "Delete desktop entry: $entry?"; then
                if rm -f "$entry" 2>/dev/null; then
                    write_log "SUCCESS" "Deleted desktop entry: $entry"
                else
                    write_log "ERROR" "Failed to delete desktop entry: $entry"
                fi
            fi
        done
    done
}

# Function: Main cleanup
clean_app() {
    local app="$1"
    local type="$2"
    local locations=()

    case "$type" in
        all)
            locations=("${USER_PATHS[@]}" "${SYSTEM_PATHS[@]}")
            ;;
        logs)
            locations=("$HOME/.cache" "/var/log")
            ;;
        cache)
            locations=("$HOME/.cache" "/var/cache")
            ;;
        config)
            locations=("$HOME/.config" "$HOME/.local/share")
            ;;
    esac

    write_log "INFO" "=== AppCleaner started ==="
    
    # Find files
    local files=()
    while IFS= read -r file; do
        files+=("$file")
    done < <(find_app_files "$app" "${locations[@]}")

    write_log "INFO" "Found ${#files[@]} files for '$app'"

    if [[ ${#files[@]} -eq 0 ]]; then
        write_log "WARN" "No files found for: $app"
        return
    fi

    if [[ "$VERBOSE" == true ]]; then
        for file in "${files[@]}"; do
            write_log "DEBUG" "$file"
        done
    fi

    # Backup if requested
    if [[ "$BACKUP" == true ]]; then
        write_log "INFO" "Backing up files..."
        backup_files "${files[@]}"
    fi

    # Remove files
    if [[ "$FORCE" == true ]] || confirm_action "Delete ${#files[@]} files for '$app'?"; then
        remove_files "${files[@]}"
        clean_systemd_user "$app"
        clean_desktop_entries "$app"
        write_log "SUCCESS" "Cleanup completed for: $app"
    else
        write_log "INFO" "Cancelled by user"
    fi
}

# Function: Interactive mode
interactive_mode() {
    write_log "INFO" "=== Interactive Mode ==="
    
    read -r -p "Enter the name of the app to clean: " app
    
    echo "Cleanup type: (0) all, (1) logs, (2) cache, (3) config"
    read -r -p "Select [0-3]: " index
    
    local types=("all" "logs" "cache" "config")
    if [[ ! "$index" =~ ^[0-3]$ ]]; then
        index=0
    fi
    local type="${types[$index]}"
    
    if confirm_action "Backup before cleaning?"; then
        BACKUP=true
    fi
    
    clean_app "$app" "$type"
}

# Function: Show usage
usage() {
    cat << EOF
Usage: $0 [OPTIONS] <app_name>

Options:
    -t, --type TYPE       Cleanup type: all, logs, cache, config (default: all)
    -d, --dry-run         Show what would be removed without deleting
    -v, --verbose         Show detailed output
    -f, --force           Skip confirmation prompts
    -b, --backup          Backup files before deletion
    -i, --interactive     Run in interactive mode
    -h, --help            Show this help message

Examples:
    $0 firefox
    $0 -t cache -v discord
    $0 --dry-run --backup vscode
    $0 --interactive

EOF
    exit 0
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        -t|--type)
            TYPE="$2"
            shift 2
            ;;
        -d|--dry-run)
            DRY_RUN=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -f|--force)
            FORCE=true
            shift
            ;;
        -b|--backup)
            BACKUP=true
            shift
            ;;
        -i|--interactive)
            INTERACTIVE=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            write_log "ERROR" "Unknown option: $1"
            usage
            ;;
        *)
            APP_NAME="$1"
            shift
            ;;
    esac
done

# Validate type
if [[ ! "$TYPE" =~ ^(all|logs|cache|config)$ ]]; then
    write_log "ERROR" "Invalid type: $TYPE (must be: all, logs, cache, config)"
    exit 1
fi

# Set backup directory if needed
if [[ "$BACKUP" == true ]]; then
    BACKUP_DIR="$HOME/AppCleanerBackups/${APP_NAME:-unknown}-$(date +%Y%m%d_%H%M%S)"
fi

# Main execution
{
    if [[ "$INTERACTIVE" == true ]]; then
        interactive_mode
    elif [[ -z "$APP_NAME" ]]; then
        write_log "ERROR" "App name required"
        usage
    else
        clean_app "$APP_NAME" "$TYPE"
    fi
} || {
    write_log "ERROR" "Script failed with exit code $?"
    exit 1
}
