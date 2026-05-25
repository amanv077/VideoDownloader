#!/bin/bash
# batch_download_mux.sh - Batch download Mux streams from a JSON list

set -e

LIST_FILE="${1:-list.json}"
REFERER="${REFERER:-https://airtribe.live/}"
USER_AGENT="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36"

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
GREY='\033[0;90m'
NC='\033[0m'

# Verify dependencies
for cmd in ffmpeg jq; do
    if ! command -v "$cmd" &> /dev/null; then
        echo -e "${RED}✗ $cmd is not installed${NC}"
        case "$cmd" in
            ffmpeg) echo "  Install: brew install ffmpeg  |  sudo apt install ffmpeg" ;;
            jq)     echo "  Install: brew install jq      |  sudo apt install jq" ;;
        esac
        exit 1
    fi
done

# Verify list file exists
if [ ! -f "$LIST_FILE" ]; then
    echo -e "${RED}✗ List file not found: $LIST_FILE${NC}"
    echo ""
    echo "Usage: $0 [list.json]"
    echo ""
    echo "Expected JSON format:"
    echo '  ['
    echo '    { "url": "https://stream.mux.com/XXX.m3u8", "path": "./chapter1", "name": "intro" },'
    echo '    { "url": "https://stream.mux.com/YYY.m3u8", "path": "./chapter1/lesson1.mp4" },'
    echo '    { "url": "https://stream.mux.com/ZZZ.m3u8", "path": "./chapter2/deep-dive" }'
    echo '  ]'
    echo ""
    echo "Resolution rules:"
    echo "  - name provided → <path>/<name>.mp4 (path is a directory)"
    echo "  - name missing  → path is the full file path (extension normalized to .mp4)"
    exit 1
fi

# Validate JSON
if ! jq empty "$LIST_FILE" 2>/dev/null; then
    echo -e "${RED}✗ Invalid JSON in $LIST_FILE${NC}"
    exit 1
fi

TOTAL=$(jq 'length' "$LIST_FILE")
if [ "$TOTAL" -eq 0 ]; then
    echo -e "${RED}✗ List is empty${NC}"
    exit 1
fi

echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${BLUE}  Batch Mux Downloader${NC}"
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  List:    ${LIST_FILE}"
echo -e "  Items:   ${TOTAL}"
echo -e "  Referer: ${REFERER}"
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""

SUCCESS=0
SKIPPED=0
FAILED=0
FAILED_ITEMS=()

# Sanitize a name for use as a filename — replaces characters that mess with filesystems
sanitize_name() {
    # Replace / \ : * ? " < > | with _, collapse whitespace to single _, trim
    echo "$1" | sed -e 's|[/\\:*?"<>|]|_|g' -e 's/[[:space:]]\+/_/g' -e 's/^_\+//' -e 's/_\+$//'
}

# Resolve the output file path.
#   - if `name` is provided: <path>/<sanitized-name>.mp4 (path treated as directory)
#   - else: use `path` as the file path, normalizing/adding .mp4 extension
resolve_output_path() {
    local raw_path="$1"
    local raw_name="$2"

    # Strip trailing slash
    raw_path="${raw_path%/}"

    if [ -n "$raw_name" ] && [ "$raw_name" != "null" ]; then
        # name provided → path is a directory
        local clean_name
        clean_name=$(sanitize_name "$raw_name")
        # If the provided name already ends with .mp4, strip it so we don't get .mp4.mp4
        clean_name="${clean_name%.mp4}"
        clean_name="${clean_name%.MP4}"
        echo "${raw_path}/${clean_name}.mp4"
    else
        # name missing → treat path as file path
        local filename
        filename=$(basename "$raw_path")
        if [[ "$filename" == *.* ]]; then
            local stem="${filename%.*}"
            local dir
            dir=$(dirname "$raw_path")
            echo "${dir}/${stem}.mp4"
        else
            echo "${raw_path}.mp4"
        fi
    fi
}

download_one() {
    local idx="$1"
    local url="$2"
    local raw_path="$3"
    local raw_name="$4"
    local prefix="[$((idx+1))/$TOTAL]"

    local output_file
    output_file=$(resolve_output_path "$raw_path" "$raw_name")
    local output_dir
    output_dir=$(dirname "$output_file")
    local base_name
    base_name=$(basename "$output_file" .mp4)

    # Skip if already downloaded
    if [ -f "$output_file" ]; then
        local size
        size=$(du -h "$output_file" | cut -f1)
        echo -e "${GREY}${prefix} SKIP${NC} ${output_file} ${GREY}(exists, ${size})${NC}"
        return 2
    fi

    mkdir -p "$output_dir"

    echo -e "${YELLOW}${prefix} ↓${NC}    ${output_file}"
    echo -e "${GREY}         from: ${url}${NC}"

    local log_file="${output_dir}/.${base_name}.ffmpeg.log"

    if ffmpeg -hide_banner -loglevel warning -y \
              -headers $'Referer: '"${REFERER}"$'\r\n' \
              -user_agent "${USER_AGENT}" \
              -i "${url}" \
              -map 0:v:0 -map 0:a:0 \
              -c copy \
              -bsf:a aac_adtstoasc \
              -movflags +faststart \
              "${output_file}" 2> "${log_file}"; then
        rm -f "${log_file}"
        local size
        size=$(du -h "$output_file" | cut -f1)
        echo -e "${GREEN}${prefix} ✓${NC}    ${output_file} ${GREY}(${size})${NC}"
        return 0
    else
        echo -e "${RED}${prefix} ✗${NC}    ${output_file}"
        echo -e "${GREY}         log: ${log_file}${NC}"
        rm -f "${output_file}"
        return 1
    fi
}

START_TIME=$(date +%s)

for i in $(seq 0 $((TOTAL-1))); do
    URL=$(jq -r ".[$i].url" "$LIST_FILE")
    RAW_PATH=$(jq -r ".[$i].path" "$LIST_FILE")
    RAW_NAME=$(jq -r ".[$i].name // empty" "$LIST_FILE")

    if [ -z "$URL" ] || [ "$URL" = "null" ] || [ -z "$RAW_PATH" ] || [ "$RAW_PATH" = "null" ]; then
        echo -e "${RED}[$((i+1))/$TOTAL] ✗ Missing url or path${NC}"
        FAILED=$((FAILED+1))
        FAILED_ITEMS+=("item $((i+1)): missing fields")
        continue
    fi

    set +e
    download_one "$i" "$URL" "$RAW_PATH" "$RAW_NAME"
    result=$?
    set -e

    case $result in
        0) SUCCESS=$((SUCCESS+1)) ;;
        1) FAILED=$((FAILED+1));  FAILED_ITEMS+=("$RAW_PATH") ;;
        2) SKIPPED=$((SKIPPED+1)) ;;
    esac
done

END_TIME=$(date +%s)
ELAPSED=$((END_TIME - START_TIME))
MINS=$((ELAPSED / 60))
SECS=$((ELAPSED % 60))

echo ""
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${BLUE}  Summary${NC}"
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  ${GREEN}✓ Downloaded: ${SUCCESS}${NC}"
echo -e "  ${GREY}• Skipped:    ${SKIPPED}${NC}"
echo -e "  ${RED}✗ Failed:     ${FAILED}${NC}"
echo -e "  Elapsed:      ${MINS}m ${SECS}s"
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

if [ ${#FAILED_ITEMS[@]} -gt 0 ]; then
    echo ""
    echo -e "${RED}Failed items:${NC}"
    for item in "${FAILED_ITEMS[@]}"; do
        echo -e "  ${RED}•${NC} $item"
    done
    exit 1
fi

echo -e "${GREEN}All done.${NC}"