#!/bin/bash

# ===============================
# Fix Hybrid Cgroups for WSL2
# ===============================
# Your system has HYBRID cgroups (v1 + v2)
# This script helps you choose and apply the proper fix
# ===============================

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[1;33m"
BLUE="\033[0;34m"
PURPLE="\033[0;35m"
NC="\033[0m"

echo -e "${BLUE}╔════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║         Hybrid Cgroups Configuration Fix               ║${NC}"
echo -e "${BLUE}║    Your system has BOTH cgroup v1 AND v2 active       ║${NC}"
echo -e "${BLUE}╚════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}⚠ PROBLEM:${NC}"
echo "Your WSL2 has HYBRID cgroups (both v1 and v2 active)"
echo "This causes Kubernetes v1.35 to crash"
echo ""
echo "Current status:"
echo "  ✓ cgroup2 on /sys/fs/cgroup/unified (modern, active)"
echo "  ✗ cgroup v1 on /sys/fs/cgroup/* (legacy, also active)"
echo ""
echo "Kubernetes v1.35 gets confused and fails to start kubelet"
echo ""

echo -e "${PURPLE}════════════════════════════════════════════════════════${NC}"
echo "Choose ONE of these fixes:"
echo -e "${PURPLE}════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${GREEN}OPTION 1: Pure Cgroup v2 (RECOMMENDED)${NC}"
echo "  ✓ Modern standard (Kubernetes official recommendation)"
echo "  ✓ Best performance"
echo "  ✓ Future-proof (K8s v1.36+ will require this)"
echo "  ⏱ Time: 20 minutes (includes WSL2 restart)"
echo "  ➜ Works with: K8s v1.31+ (including v1.35)"
echo ""

echo -e "${GREEN}OPTION 2: Pure Cgroup v1 (Quick Fix)${NC}"
echo "  ✓ Quick setup (10 minutes)"
echo "  ✓ Legacy but stable"
echo "  ✗ Deprecated (will be removed in K8s v1.36+)"
echo "  ⏱ Time: 10 minutes"
echo "  ➜ Works with: K8s v1.31 only"
echo ""

echo -e "${YELLOW}OPTION 3: Show Windows Instructions${NC}"
echo "  Display detailed steps for fixing .wslconfig"
echo ""

read -p "Choose option (1, 2, or 3): " CHOICE

case $CHOICE in
  1)
    echo ""
    echo -e "${GREEN}╔════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║       OPTION 1: Enable Pure Cgroup v2                  ║${NC}"
    echo -e "${GREEN}╚════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo "STEPS (on Windows Host - PowerShell as Admin):"
    echo ""
    echo "1. CLOSE all WSL2 terminals"
    echo "   (Close Windows Terminal, any PowerShell windows, etc.)"
    echo ""
    echo "2. Open PowerShell as Administrator"
    echo "   (Right-click PowerShell > Run as Administrator)"
    echo ""
    echo "3. Edit .wslconfig:"
    echo "   notepad \$env:USERPROFILE\.wslconfig"
    echo ""
    echo "4. REPLACE the entire file with this:"
    echo ""
    cat << 'WSLCONFIG'
[wsl2]
memory=4GB
processors=4
swap=2GB
systemd=true

[interop]
appendWindowsPath=true

[boot]
kernelCommandLine=cgroup_no_v1=all systemd.unified_cgroup_hierarchy=1
WSLCONFIG
    echo ""
    echo "5. Save: Ctrl+S or File > Save"
    echo ""
    echo "6. Close Notepad"
    echo ""
    echo "7. In PowerShell, run:"
    echo "   wsl --shutdown"
    echo ""
    echo "8. Wait 10 seconds, then restart WSL2"
    echo "   (Open Windows Terminal or run: wsl -d Ubuntu)"
    echo ""
    echo "9. VERIFY in WSL2:"
    echo "   mount | grep cgroup"
    echo ""
    echo "   You should see ONLY:"
    echo "   cgroup2 on /sys/fs/cgroup type cgroup2"
    echo ""
    echo "   You should NOT see any:"
    echo "   cgroup on /sys/fs/cgroup/cpu"
    echo "   cgroup on /sys/fs/cgroup/memory"
    echo "   ... etc"
    echo ""
    echo "10. Once verified, run:"
    echo "    sudo bash k8s-install-auto.sh"
    echo ""
    ;;
    
  2)
    echo ""
    echo -e "${GREEN}╔════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║       OPTION 2: Keep Pure Cgroup v1                    ║${NC}"
    echo -e "${GREEN}╚════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo "STEPS (on Windows Host - PowerShell as Admin):"
    echo ""
    echo "1. CLOSE all WSL2 terminals"
    echo ""
    echo "2. Open PowerShell as Administrator"
    echo ""
    echo "3. Edit .wslconfig:"
    echo "   notepad \$env:USERPROFILE\.wslconfig"
    echo ""
    echo "4. REPLACE the entire file with this:"
    echo ""
    cat << 'WSLCONFIG2'
[wsl2]
memory=4GB
processors=4
swap=2GB
systemd=true

[interop]
appendWindowsPath=true
WSLCONFIG2
    echo ""
    echo "5. Save: Ctrl+S or File > Save"
    echo ""
    echo "6. Close Notepad"
    echo ""
    echo "7. In PowerShell, run:"
    echo "   wsl --shutdown"
    echo ""
    echo "8. Wait 10 seconds, then restart WSL2"
    echo ""
    echo "9. VERIFY in WSL2:"
    echo "   mount | grep cgroup"
    echo ""
    echo "   You should see:"
    echo "   cgroup on /sys/fs/cgroup/cpu"
    echo "   cgroup on /sys/fs/cgroup/memory"
    echo "   ... etc"
    echo ""
    echo "   You should NOT see:"
    echo "   cgroup2 on /sys/fs/cgroup/unified"
    echo ""
    echo "10. Once verified, set Kubernetes version to v1.31:"
    echo "    export K8S_VERSION=v1.31"
    echo "    sudo bash k8s-install-auto.sh"
    echo ""
    echo -e "${YELLOW}⚠ IMPORTANT:${NC}"
    echo "  K8s v1.35 may not work properly with pure cgroup v1"
    echo "  K8s v1.31 is tested and works well with cgroup v1"
    echo "  Future K8s versions will drop cgroup v1 support"
    echo ""
    ;;
    
  3)
    echo ""
    echo -e "${BLUE}╔════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║    Detailed .wslconfig Instructions                    ║${NC}"
    echo -e "${BLUE}╚════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo "Your system is in HYBRID mode because .wslconfig doesn't have"
    echo "the proper kernel command line parameters."
    echo ""
    echo "WHAT IS .wslconfig?"
    echo "  It's a Windows configuration file for WSL2"
    echo "  Location: C:\Users\<YourUsername>\.wslconfig"
    echo "  (hidden file - enable 'Show hidden files' if needed)"
    echo ""
    echo "HOW TO EDIT:"
    echo ""
    echo "Method 1 (Recommended): Using Notepad"
    echo "  1. Open PowerShell as Administrator"
    echo "  2. Type: notepad \$env:USERPROFILE\.wslconfig"
    echo "  3. This opens the file in Notepad"
    echo "  4. Edit the content"
    echo "  5. Save: Ctrl+S"
    echo ""
    echo "Method 2: Using File Explorer"
    echo "  1. Open File Explorer"
    echo "  2. In address bar, type: %USERPROFILE%"
    echo "  3. Show hidden files (View > Hidden items)"
    echo "  4. Find .wslconfig file"
    echo "  5. Right-click > Open with > Notepad"
    echo "  6. Edit and save"
    echo ""
    echo "CURRENT FILE LOCATION:"
    if [ -d "$USERPROFILE" ]; then
      echo "  $USERPROFILE\.wslconfig"
    else
      echo "  C:\Users\<YourUsername>\.wslconfig"
    fi
    echo ""
    echo "AFTER EDITING:"
    echo "  1. Save the file (important!)"
    echo "  2. Close all WSL2 windows"
    echo "  3. Run: wsl --shutdown"
    echo "  4. Restart WSL2"
    echo "  5. Verify: mount | grep cgroup"
    echo ""
    ;;
    
  *)
    echo "Invalid choice. Please run the script again and choose 1, 2, or 3."
    exit 1
    ;;
esac

echo ""
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo ""
echo "Need help? Here's a summary:"
echo ""
echo "Choose Option 1 if you want: Modern setup (recommended)"
echo "Choose Option 2 if you want: Quick setup (temporary fix)"
echo "Choose Option 3 if you need: More detailed instructions"
echo ""