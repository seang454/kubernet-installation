#!/bin/bash
# ==============================
# Check and fix execute permission for a file
# Usage: ./check-exec.sh <filename>
# ==============================

# Exit if no file provided
if [ -z "$1" ]; then
    echo "Usage: $0 <filename>"
    exit 1
fi

FILE="$1"

# Check if file exists
if [ ! -f "$FILE" ]; then
    echo "Error: File '$FILE' does not exist."
    exit 1
fi

# Check if file is executable
if [ -x "$FILE" ]; then
    echo "✅ '$FILE' is already executable."
else
    echo "⚠️ '$FILE' is not executable. Adding execute permission..."
    chmod +x "$FILE"
    if [ -x "$FILE" ]; then
        echo "✅ Execute permission added successfully."
    else
        echo "❌ Failed to add execute permission."
        exit 1
    fi
fi
