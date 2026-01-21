#!/bin/bash

# Photo Import Script for NAS
# Detects SD cards, organizes photos by date into RAW/YYYY/MM-DD structure

# Configuration
NAS_IP="192.168.1.32"
NAS_SHARE="home"
DEST_FOLDER="RAW"

# Supported image extensions (add more as needed)
EXTENSIONS="*.jpg *.JPG *.jpeg *.JPEG *.cr2 *.CR2 *.nef *.NEF *.arw *.ARW *.raw *.RAW *.dng *.DNG *.raf *.RAF"

# Colors for output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# Detect NAS mount point
detect_nas() {
    NAS_MOUNT=$(mount | grep "$NAS_IP/$NAS_SHARE" | awk -F' on ' '{print $2}' | awk '{print $1}')

    if [ -z "$NAS_MOUNT" ]; then
        echo -e "${RED}NAS not found. Please connect to smb://$NAS_IP/$NAS_SHARE first.${NC}"
        exit 1
    fi

    NAS_RAW_PATH="$NAS_MOUNT/$DEST_FOLDER"
    echo -e "${GREEN}Found NAS at: $NAS_MOUNT${NC}"
}

echo -e "${BLUE}Photo Import Script${NC}"
echo "=============================="

# Function to detect SD cards/removable media
detect_sd_cards() {
    echo "Detecting SD cards/removable media..."
    
    # macOS detection
    if [[ "$OSTYPE" == "darwin"* ]]; then
        CARDS=()
        while IFS= read -r -d '' volume; do
            CARDS+=("$(basename "$volume")")
        done < <(find /Volumes -mindepth 1 -maxdepth 1 -type d ! -name "Macintosh HD" ! -name "Preboot" ! -name "Recovery" -print0 2>/dev/null)
    # Linux detection
    elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
        CARDS=($(ls /media/$USER/ 2>/dev/null))
        if [ ${#CARDS[@]} -eq 0 ]; then
            CARDS=($(ls /mnt/ 2>/dev/null | grep -v "nas"))
        fi
    else
        echo -e "${RED}Unsupported OS. Please modify the script for your system.${NC}"
        exit 1
    fi
    
    if [ ${#CARDS[@]} -eq 0 ]; then
        echo -e "${YELLOW}No removable media detected.${NC}"
        echo "Please insert your SD card and try again."
        exit 1
    fi
    
    echo -e "${GREEN}Found removable media:${NC}"
    local i=1
    for card in "${CARDS[@]}"; do
        echo "  $i) $card"
        ((i++))
    done
    
    echo
    read -p "Select card number (or 'q' to quit): " selection
    
    if [[ "$selection" == "q" ]]; then
        exit 0
    fi
    
    # Validate selection is a number and within range
    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#CARDS[@]} ]; then
        echo -e "${RED}Invalid selection. Please enter a number between 1 and ${#CARDS[@]}.${NC}"
        exit 1
    fi
    
    # Get selected card (arrays are 0-indexed, but display is 1-indexed)
    SELECTED_CARD="${CARDS[$((selection-1))]}"
    
    if [[ "$OSTYPE" == "darwin"* ]]; then
        CARD_PATH="/Volumes/$SELECTED_CARD"
    else
        CARD_PATH="/media/$USER/$SELECTED_CARD"
        if [ ! -d "$CARD_PATH" ]; then
            CARD_PATH="/mnt/$SELECTED_CARD"
        fi
    fi
    
    if [ ! -d "$CARD_PATH" ]; then
        echo -e "${RED}Selected card not found: $CARD_PATH${NC}"
        exit 1
    fi
    
    echo -e "${GREEN}Selected: $SELECTED_CARD${NC}"
    echo "Path: $CARD_PATH"
}

# Function to find photos and get date info
find_photos() {
    echo
    echo "Scanning for photos..."
    
    # Find all image files
    PHOTO_COUNT=0
    for ext in $EXTENSIONS; do
        COUNT=$(find "$CARD_PATH" -name "$ext" 2>/dev/null | wc -l)
        PHOTO_COUNT=$((PHOTO_COUNT + COUNT))
    done
    
    if [ $PHOTO_COUNT -eq 0 ]; then
        echo -e "${YELLOW}No photos found on the selected card.${NC}"
        exit 1
    fi
    
    echo -e "${GREEN}Found $PHOTO_COUNT photos${NC}"
    
    # Get date range of photos
    OLDEST_DATE=""
    NEWEST_DATE=""
    
    for ext in $EXTENSIONS; do
        find "$CARD_PATH" -name "$ext" 2>/dev/null | while read file; do
            # Get file modification date as fallback
            FILE_DATE=$(stat -f "%Sm" -t "%Y-%m-%d" "$file" 2>/dev/null || stat -c "%y" "$file" 2>/dev/null | cut -d' ' -f1)
            echo "$FILE_DATE"
        done
    done | sort -u | head -1 > /tmp/oldest_date
    
    for ext in $EXTENSIONS; do
        find "$CARD_PATH" -name "$ext" 2>/dev/null | while read file; do
            FILE_DATE=$(stat -f "%Sm" -t "%Y-%m-%d" "$file" 2>/dev/null || stat -c "%y" "$file" 2>/dev/null | cut -d' ' -f1)
            echo "$FILE_DATE"
        done
    done | sort -u | tail -1 > /tmp/newest_date
    
    OLDEST_DATE=$(cat /tmp/oldest_date)
    NEWEST_DATE=$(cat /tmp/newest_date)
    
    echo "Date range: $OLDEST_DATE to $NEWEST_DATE"
}

# Function to copy photos with date-based organization
copy_photos() {
    echo
    echo "Copying photos to NAS..."
    echo "Destination: $NAS_RAW_PATH"
    
    # Check if NAS path exists
    if [ ! -d "$NAS_RAW_PATH" ]; then
        echo -e "${RED}NAS RAW path not found: $NAS_RAW_PATH${NC}"
        echo "Please check your NAS connection and path."
        exit 1
    fi
    
    COPIED_COUNT=0
    SKIPPED_COUNT=0
    
    for ext in $EXTENSIONS; do
        find "$CARD_PATH" -name "$ext" 2>/dev/null | while read file; do
            # Get file date (modification date as fallback)
            if [[ "$OSTYPE" == "darwin"* ]]; then
                FILE_DATE=$(stat -f "%Sm" -t "%Y-%m-%d" "$file")
            else
                FILE_DATE=$(stat -c "%y" "$file" | cut -d' ' -f1)
            fi
            
            YEAR=$(echo $FILE_DATE | cut -d'-' -f1)
            MONTH_DAY=$(echo $FILE_DATE | cut -d'-' -f2-3)
            
            # Create destination directory
            DEST_DIR="$NAS_RAW_PATH/$YEAR/$MONTH_DAY"
            mkdir -p "$DEST_DIR"
            
            # Get filename
            FILENAME=$(basename "$file")
            DEST_FILE="$DEST_DIR/$FILENAME"
            
            # Check if file already exists
            if [ -f "$DEST_FILE" ]; then
                echo -e "${YELLOW}Skipping (exists): $FILENAME${NC}"
                echo $((SKIPPED_COUNT + 1)) > /tmp/skipped_count
            else
                echo "Copying: $FILENAME -> $YEAR/$MONTH_DAY/"
                cp "$file" "$DEST_FILE"
                if [ $? -eq 0 ]; then
                    echo $((COPIED_COUNT + 1)) > /tmp/copied_count
                else
                    echo -e "${RED}Error copying: $FILENAME${NC}"
                fi
            fi
        done
    done
    
    # Get final counts
    COPIED_COUNT=$(cat /tmp/copied_count 2>/dev/null || echo "0")
    SKIPPED_COUNT=$(cat /tmp/skipped_count 2>/dev/null || echo "0")
    
    echo
    echo -e "${GREEN}Import complete!${NC}"
    echo "Files copied: $COPIED_COUNT"
    echo "Files skipped: $SKIPPED_COUNT"
    
    # Cleanup temp files
    rm -f /tmp/oldest_date /tmp/newest_date /tmp/copied_count /tmp/skipped_count
}

# Main execution
main() {
    detect_nas
    detect_sd_cards
    find_photos
    
    echo
    echo -e "${YELLOW}Ready to import $PHOTO_COUNT photos from $SELECTED_CARD${NC}"
    echo "Photos will be organized into: $NAS_RAW_PATH/YYYY/MM-DD/"
    echo
    read -p "Continue with import? (y/N): " confirm
    
    if [[ "$confirm" =~ ^[Yy]$ ]]; then
        copy_photos
        
        echo
        read -p "Eject SD card? (y/N): " eject_confirm
        if [[ "$eject_confirm" =~ ^[Yy]$ ]]; then
            if [[ "$OSTYPE" == "darwin"* ]]; then
                diskutil eject "$CARD_PATH"
                echo -e "${GREEN}SD card ejected safely${NC}"
            else
                umount "$CARD_PATH" 2>/dev/null
                echo -e "${GREEN}SD card unmounted${NC}"
            fi
        fi
    else
        echo "Import cancelled."
    fi
}

# Run the script
main
