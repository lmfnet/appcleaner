#!/usr/bin/env bash
#
# cleaner.sh - Application Cleaner for Arch Linux
# Removes leftover files, caches, configs, and logs for specified applications
#

set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
# Configuration & Defaults
# ─────────────────────────────────────────────────────────────────────────────

readonly SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_VERSION="1.0.0"

# XDG Base Directory defaults
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

# Script options (defaults)
APP_NAME=""
CLEANUP_TYPE="all"
DRY_RUN=false
VERBOSE=false
FORCE=false
BACKUP=false
INTERACTIVE=false

# Backup directory base
BACKUP_BASE="$HOME/.app_cleaner_backups"

# Color codes
declare -A COLORS=(
    [INFO]="\033[0;36m"      # Cyan
    [WARN]="\033[0;33m"      # Yellow
    [ERROR]="\033[0;31m"     # Red
    [SUCCESS]="\033[0;32m"   # Green
    [DEBUG]="\033[0;90m"     # Gray
    [RESET]="\033[0m"
)

# ─────────────────────────────────────────────────────────────────────────────
# Logging Functions
# ─────────────────────────────────────────────────────────────────────────────

log() {
    local level="$1"
    local message="$2"
    
    [[ "$level" == "DEBUG" && "$VERBOSE" == false ]] && return 0
    
    local color="${COLORS[$level]:-${COLORS[INFO]}}"
    echo -e "${color}[$level]${COLORS[RESET]} $message"
}

die() {
    log "ERROR" "$1"
    exit "${2:-1}"
}

# ─────────────────────────────────────────────────────────────────────────────
# Utility Functions
# ─────────────────────────────────────────────────────────────────────────────

confirm() {
    local message="$1"
    
    [[ "$FORCE" == true ]] && return 0
    
    read -r -p "$message [y/N] " response
    [[ "$response" =~ ^[Yy]$ ]]
}

check_dependencies() {
    local deps=("find" "rm" "cp" "mkdir")
    for dep in "${deps[@]}"; do
        command -v "$dep" &>/dev/null || die "Required command not found: $dep"
    done
}

usage() {
    cat <<EOF
$SCRIPT_NAME v$SCRIPT_VERSION - Application Cleaner for Arch Linux

USAGE:
    $SCRIPT_NAME [OPTIONS] <app_name>
    $SCRIPT_NAME -i

OPTIONS:
    -t, --type TYPE     Cleanup type: all, logs, cache, config (default: all)
    -d, --dry-run       Show what would be deleted without actually deleting
    -v, --verbose       Enable verbose output
    -f, --force         Skip confirmation prompts
    -b, --backup        Backup files before deletion
    -i, --interactive   Run in interactive mode
    -h, --help          Show this help message
    --version           Show version information

EXAMPLES:
    $SCRIPT_NAME firefox                    # Clean all firefox-related files
    $SCRIPT_NAME -t cache -d chromium       # Dry run: show chromium cache files
    $SCRIPT_NAME -b -f spotify              # Force clean spotify with backup
    $SCRIPT_NAME -i                         # Interactive mode

CLEANUP TYPES:
    all     - Search all locations (user and system)
    logs    - Clean log files only
    cache   - Clean cache files only
    config  - Clean configuration files only

EOF
    exit 0
}

version() {
    echo "$SCRIPT_NAME v$SCRIPT_VERSION"
    exit 0
}

# ─────────────────────────────────────────────────────────────────────────────
# Core Functions
# ─────────────────────────────────────────────────────────────────────────────

get_search_paths() {
    local type="$1"
    local -a paths=()
    
    case "$type" in
        all)
            paths=(
                "$XDG_CONFIG_HOME"
                "$XDG_CACHE_HOME"
                "$XDG_DATA_HOME"
                "$XDG_STATE_HOME"
                "$HOME/.local/bin"
                "$HOME/.local/lib"
                "/var/log"
                "/var/cache"
                "/tmp"
                "/etc"
                "/opt"
                "/usr/share"
                "/usr/local/share"
            )
            ;;
        logs)
            paths=(
                "$XDG_STATE_HOME"
                "/var/log"
                "$HOME/.local/log"
            )
            ;;
        cache)
            paths=(
                "$XDG_CACHE_HOME"
                "/var/cache"
                "/tmp"
            )
            ;;
        config)
            paths=(
                "$XDG_CONFIG_HOME"
                "$HOME/.config"
                "/etc"
            )
            ;;
        *)
            die "Invalid cleanup type: $type"
            ;;
    esac
    
    printf '%s\n' "${paths[@]}"
}

find_app_files() {
    local app="$1"
    shift
    local -a locations=("$@")
    local -a results=()
    
    for loc in "${locations[@]}"; do
        [[ ! -d "$loc" ]] && continue
        
        # Use find with case-insensitive matching
        while IFS= read -r -d '' file; do
            results+=("$file")
        done < <(find "$loc" -maxdepth 3 \( -iname "*${app}*" -o -ipath "*/${app}/*" \) -print0 2>/dev/null)
    done
    
    # Remove duplicates and sort
    printf '%s\n' "${results[@]}" | sort -u
}

backup_files() {
    local -a files=("$@")
    local backup_dir="$BACKUP_BASE/${APP_NAME}-$(date +%Y%m%d_%H%M%S)"
    
    if [[ ! -d "$backup_dir" ]]; then
        mkdir -p "$backup_dir" || die "Failed to create backup directory: $backup_dir"
    fi
    
    for file in "${files[@]}"; do
        [[ -z "$file" ]] && continue
        
        # Create a safe filename for the backup
        local safe_name="${file//\//_}"
        safe_name="${safe_name#_}"
        local target="$backup_dir/$safe_name"
        
        if cp -r "$file" "$target" 2>/dev/null; then
            log "DEBUG" "Backed up: $file -> $target"
        else
            log "WARN" "Backup failed for: $file"
        fi
    done
    
    log "SUCCESS" "Backup complete: $backup_dir"
}

check_sudo_needed() {
    local -a files=("$@")
    local needs_sudo=false
    
    for file in "${files[@]}"; do
        if [[ "$file" =~ ^/(etc|opt|usr|var) ]]; then
            needs_sudo=true
            break
        fi
    done
    
    if [[ "$needs_sudo" == true && $EUID -ne 0 ]]; then
        log "WARN" "Some files require sudo privileges to remove"
        if confirm "Re-run with sudo?"; then
            log "INFO" "Please run: sudo $0 $*"
            exit 0
        else
            log "INFO" "Skipping system files that require elevated privileges"
        fi
    fi
}

remove_files() {
    local -a files=("$@")
    local removed=0
    local failed=0
    
    for file in "${files[@]}"; do
        [[ -z "$file" ]] && continue
        
        if [[ "$DRY_RUN" == true ]]; then
            log "INFO" "[DryRun] Would remove: $file"
            ((removed++))
        else
            if rm -rf "$file" 2>/dev/null; then
                log "SUCCESS" "Removed: $file"
                ((removed++))
            else
                log "ERROR" "Failed to remove: $file (check permissions)"
                ((failed++))
            fi
        fi
    done
    
    log "INFO" "Removal summary: $removed succeeded, $failed failed"
}

check_pacman_ownership() {
    local app="$1"
    
    # Check if app is installed via pacman
    if pacman -Qi "$app" &>/dev/null; then
        log "WARN" "'$app' appears to be installed via pacman."
        log "WARN" "Consider using 'pacman -Rns $app' for proper removal."
        
        if ! confirm "Continue with manual cleanup anyway?"; then
            log "INFO" "Aborted by user"
            exit 0
        fi
    fi
}

clean_app() {
    local app="$1"
    local type="$2"
    
    log "INFO" "═══════════════════════════════════════════════════════════"
    log "INFO" "AppCleaner started for: $app (type: $type)"
    log "INFO" "═══════════════════════════════════════════════════════════"
    
    # Check if the app is managed by pacman
    check_pacman_ownership "$app"
    
    # Get search paths
    mapfile -t locations < <(get_search_paths "$type")
    
    log "DEBUG" "Searching in ${#locations[@]} locations..."
    
    # Find files
    mapfile -t files < <(find_app_files "$app" "${locations[@]}")
    
    log "INFO" "Found ${#files[@]} items for '$app'"
    
    if [[ ${#files[@]} -eq 0 ]]; then
        log "WARN" "No files found for: $app"
        return 0
    fi
    
    # Show files in verbose mode
    if [[ "$VERBOSE" == true ]]; then
        for file in "${files[@]}"; do
            log "DEBUG" "$file"
        done
    fi
    
    # Backup if requested
    if [[ "$BACKUP" == true ]]; then
        log "INFO" "Backing up files..."
        backup_files "${files[@]}"
    fi
    
    # Check if sudo is needed for system files
    check_sudo_needed "${files[@]}"
    
    # Confirm and remove
    if confirm "Delete ${#files[@]} items for '$app'?"; then
        remove_files "${files[@]}"
        log "SUCCESS" "Cleanup completed for: $app"
    else
        log "INFO" "Cancelled by user"
    fi
}

interactive_mode() {
    log "INFO" "═══════════════════════════════════════════════════════════"
    log "INFO" "Interactive Mode"
    log "INFO" "═══════════════════════════════════════════════════════════"
    
    read -r -p "Enter the name of the app to clean: " APP_NAME
    
    if [[ -z "$APP_NAME" ]]; then
        die "App name cannot be empty"
    fi
    
    echo ""
    echo "Cleanup type:"
    echo "  0) all    - All locations"
    echo "  1) logs   - Log files only"
    echo "  2) cache  - Cache files only"
    echo "  3) config - Configuration files only"
    echo ""
    
    read -r -p "Select type [0-3]: " type_index
    
    case "$type_index" in
        0|"") CLEANUP_TYPE="all" ;;
        1) CLEANUP_TYPE="logs" ;;
        2) CLEANUP_TYPE="cache" ;;
        3) CLEANUP_TYPE="config" ;;
        *) CLEANUP_TYPE="all" ;;
    esac
    
    if confirm "Backup before cleaning?"; then
        BACKUP=true
    fi
    
    if confirm "Enable verbose output?"; then
        VERBOSE=true
    fi
    
    echo ""
    clean_app "$APP_NAME" "$CLEANUP_TYPE"
}

# ─────────────────────────────────────────────────────────────────────────────
# Argument Parsing
# ─────────────────────────────────────────────────────────────────────────────

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -t|--type)
                CLEANUP_TYPE="${2:-}"
                if [[ ! "$CLEANUP_TYPE" =~ ^(all|logs|cache|config)$ ]]; then
                    die "Invalid type: $CLEANUP_TYPE. Must be one of: all, logs, cache, config"
                fi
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
            --version)
                version
                ;;
            -*)
                die "Unknown option: $1\nUse -h for help."
                ;;
            *)
                if [[ -z "$APP_NAME" ]]; then
                    APP_NAME="$1"
                else
                    die "Unexpected argument: $1"
                fi
                shift
                ;;
        esac
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# Main Entry Point
# ─────────────────────────────────────────────────────────────────────────────

main() {
    check_dependencies
    parse_args "$@"
    
    if [[ "$INTERACTIVE" == true ]]; then
        interactive_mode
    elif [[ -z "$APP_NAME" ]]; then
        die "App name required. Use -h for help."
    else
        clean_app "$APP_NAME" "$CLEANUP_TYPE"
    fi
}

# Run main with all arguments
main "$@"
