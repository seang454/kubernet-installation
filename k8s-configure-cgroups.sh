#!/bin/bash
set -Eeuo pipefail

# ===============================
# Smart Cgroup Compatibility Checker
# ===============================
# Detects current cgroup version
# Checks if it's compatible with target Kubernetes version
# Only configures cgroups if NECESSARY
# ===============================

# Configuration
K8S_VERSION="${K8S_VERSION:-v1.31}"
DRY_RUN="${DRY_RUN:-false}"
CGROUPS_CONFIG_SCRIPT="${CGROUPS_CONFIG_SCRIPT:-./k8s-configure-cgroups.sh}"

# Colors
RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[1;33m"
BLUE="\033[0;34m"
PURPLE="\033[0;35m"
NC="\033[0m"

# ===============================
# Helper Functions
# ===============================
error_exit() {
  echo -e "${RED}[ERROR]${NC} $1"
  exit 1
}

info() { echo -e "${GREEN}[INFO]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
success() { echo -e "${GREEN}[✓]${NC} $1"; }
debug() { echo -e "${BLUE}[DEBUG]${NC} $1"; }

# ===============================
# Require Root
# ===============================
if [[ $EUID -ne 0 ]]; then
  error_exit "This script must be run as root (use sudo)"
fi

# ===============================
# Kubernetes Version Compatibility Matrix
# ===============================
# Format: K8S_VERSION => (RECOMMENDED_CGROUP, SUPPORTED_CGROUPS)
declare -A K8S_CGROUP_SUPPORT=(
  ["v1.24"]="cgroup1:cgroup1"
  ["v1.25"]="cgroup1:cgroup1"
  ["v1.26"]="cgroup1:cgroup1,cgroup2"
  ["v1.27"]="cgroup1:cgroup1,cgroup2"
  ["v1.28"]="cgroup1:cgroup1,cgroup2"
  ["v1.29"]="cgroup2:cgroup1,cgroup2"
  ["v1.30"]="cgroup2:cgroup1,cgroup2"
  ["v1.31"]="cgroup2:cgroup1,cgroup2"
)

# ===============================
# Detect Current Cgroup Version
# ===============================
detect_current_cgroup() {
  info "Detecting current cgroup version..."
  
  # Check for cgroups v2 (unified)
  if [[ -f /sys/fs/cgroup/cgroup.controllers ]]; then
    export CURRENT_CGROUP="cgroup2"
    info "Detected: Cgroups v2 (unified) ✓"
    return 0
  fi
  
  # Check for cgroups v1 (legacy)
  if [[ -d /sys/fs/cgroup/cpu ]] && [[ ! -f /sys/fs/cgroup/cgroup.controllers ]]; then
    export CURRENT_CGROUP="cgroup1"
    info "Detected: Cgroups v1 (legacy) ✓"
    return 0
  fi
  
  # Check for hybrid (v1 + v2)
  if [[ -d /sys/fs/cgroup/cpu ]] && [[ -f /sys/fs/cgroup/cgroup.controllers ]]; then
    export CURRENT_CGROUP="hybrid"
    warn "Detected: Hybrid cgroups (v1 + v2) - Not ideal for K8s"
    return 0
  fi
  
  error_exit "Unable to detect cgroups version"
}

# ===============================
# Get K8s Version Requirements
# ===============================
get_k8s_requirements() {
  info "Checking Kubernetes version: $K8S_VERSION"
  
  # Extract minor version (e.g., v1.31 from v1.31.0)
  local k8s_minor=$(echo "$K8S_VERSION" | sed 's/v\([0-9]*\.[0-9]*\).*/\1/')
  
  # Look up in compatibility matrix
  if [[ -v K8S_CGROUP_SUPPORT["$k8s_minor"] ]]; then
    local requirements="${K8S_CGROUP_SUPPORT[$k8s_minor]}"
    export K8S_CGROUP_RECOMMENDED="${requirements%:*}"
    export K8S_CGROUP_SUPPORTED="${requirements#*:}"
    info "Kubernetes $K8S_VERSION compatibility found ✓"
  else
    warn "Unknown Kubernetes version: $K8S_VERSION"
    warn "Assuming v1.31 defaults (recommends cgroup v2)"
    export K8S_CGROUP_RECOMMENDED="cgroup2"
    export K8S_CGROUP_SUPPORTED="cgroup1,cgroup2"
  fi
}

# ===============================
# Check Compatibility
# ===============================
check_compatibility() {
  info "Checking cgroup compatibility..."
  echo ""
  
  # Display current status
  echo -e "${BLUE}┌─ Current System Status ──────────────────────┐${NC}"
  echo "│ Current Cgroup:    $CURRENT_CGROUP"
  echo "│ Kubernetes Version: $K8S_VERSION"
  echo "│ Recommended Cgroup: $K8S_CGROUP_RECOMMENDED"
  echo "│ Supported Cgroups:  $K8S_CGROUP_SUPPORTED"
  echo -e "${BLUE}└──────────────────────────────────────────────┘${NC}"
  echo ""
  
  # Check if current cgroup is in supported list
  if [[ "$K8S_CGROUP_SUPPORTED" == *"$CURRENT_CGROUP"* ]]; then
    # Current cgroup is supported
    if [[ "$CURRENT_CGROUP" == "$K8S_CGROUP_RECOMMENDED" ]]; then
      # Perfect match
      echo -e "${GREEN}✓ PERFECT MATCH${NC}"
      echo "  System has the recommended cgroup version for K8s $K8S_VERSION"
      echo "  No configuration needed."
      export CONFIGURATION_NEEDED="false"
      export CONFIGURATION_REASON="perfect_match"
      return 0
    else
      # Supported but not recommended
      echo -e "${YELLOW}⚠ COMPATIBLE BUT NOT OPTIMAL${NC}"
      echo "  System has a supported cgroup version, but not the recommended one."
      echo "  Current: $CURRENT_CGROUP"
      echo "  Recommended: $K8S_CGROUP_RECOMMENDED"
      echo ""
      echo "  You have two options:"
      echo "  1. Continue with $CURRENT_CGROUP (will work with compatibility flags)"
      echo "  2. Upgrade to $K8S_CGROUP_RECOMMENDED (recommended)"
      echo ""
      
      export CONFIGURATION_NEEDED="false"
      export CONFIGURATION_REASON="compatible_not_optimal"
      return 0
    fi
  else
    # Current cgroup is NOT supported
    echo -e "${RED}✗ INCOMPATIBLE${NC}"
    echo "  System cgroup version is NOT supported by K8s $K8S_VERSION"
    echo "  Current: $CURRENT_CGROUP"
    echo "  Supported: $K8S_CGROUP_SUPPORTED"
    echo ""
    echo "  Configuration required to migrate to: $K8S_CGROUP_RECOMMENDED"
    echo ""
    
    export CONFIGURATION_NEEDED="true"
    export CONFIGURATION_REASON="incompatible"
    return 0
  fi
}

# ===============================
# Detect WSL2
# ===============================
detect_wsl2() {
  if grep -qi "microsoft" /proc/version 2>/dev/null; then
    export IS_WSL2="true"
    warn "WSL2 detected - cgroup configuration requires Windows host changes"
  else
    export IS_WSL2="false"
  fi
}

# ===============================
# Display Configuration Summary
# ===============================
display_summary() {
  echo ""
  echo -e "${PURPLE}╔════════════════════════════════════════════════════════╗${NC}"
  echo -e "${PURPLE}║              Cgroup Compatibility Report               ║${NC}"
  echo -e "${PURPLE}╚════════════════════════════════════════════════════════╝${NC}"
  echo ""
  
  echo "Decision: "
  
  if [[ "$CONFIGURATION_NEEDED" == "true" ]]; then
    echo -e "  ${RED}⚠ CONFIGURATION REQUIRED${NC}"
    echo ""
    echo "Reason:"
    echo "  Current cgroup ($CURRENT_CGROUP) is incompatible with K8s $K8S_VERSION"
    echo ""
    echo "Required Action:"
    echo "  Upgrade to: $K8S_CGROUP_RECOMMENDED"
    echo ""
    
    if [[ "$IS_WSL2" == "true" ]]; then
      echo "WSL2 Special Instructions:"
      echo "  1. Edit .wslconfig on Windows host (Admin PowerShell):"
      echo "     notepad \$env:USERPROFILE\.wslconfig"
      echo ""
      echo "  2. Add this [boot] section:"
      echo "     [boot]"
      echo "     kernelCommandLine=cgroup_no_v1=all systemd.unified_cgroup_hierarchy=1"
      echo ""
      echo "  3. Run on Windows: wsl --shutdown"
      echo "  4. Restart WSL2 and re-run this script"
      echo ""
    fi
    
  elif [[ "$CONFIGURATION_REASON" == "perfect_match" ]]; then
    echo -e "  ${GREEN}✓ NO CONFIGURATION NEEDED${NC}"
    echo ""
    echo "Your system has the perfect cgroup setup for K8s $K8S_VERSION"
    echo "You can proceed directly with Kubernetes installation."
    echo ""
    
  elif [[ "$CONFIGURATION_REASON" == "compatible_not_optimal" ]]; then
    echo -e "  ${YELLOW}⚠ OPTIONAL CONFIGURATION${NC}"
    echo ""
    echo "Your system is compatible with K8s $K8S_VERSION, but not optimal."
    echo ""
    echo "Options:"
    echo "  1. Proceed with current setup (Option A - recommended for now)"
    echo "  2. Upgrade cgroups to recommended version (Option B)"
    echo ""
    echo "Choose Option A unless you have specific requirements for $K8S_CGROUP_RECOMMENDED"
    echo ""
  fi
}

# ===============================
# Option A: Skip Configuration
# ===============================
option_skip() {
  echo -e "${GREEN}╔════════════════════════════════════════╗${NC}"
  echo -e "${GREEN}║  Option A: Skip Cgroup Configuration  ║${NC}"
  echo -e "${GREEN}╚════════════════════════════════════════╝${NC}"
  echo ""
  echo "✓ Proceeding with Kubernetes installation"
  echo "  Your current cgroup setup is compatible."
  echo ""
  echo "Next step:"
  echo "  sudo bash k8s-install-improved.sh"
  echo ""
}

# ===============================
# Option B: Configure Cgroups
# ===============================
option_configure() {
  echo -e "${YELLOW}╔════════════════════════════════════════╗${NC}"
  echo -e "${YELLOW}║  Option B: Configure Cgroups          ║${NC}"
  echo -e "${YELLOW}╚════════════════════════════════════════╝${NC}"
  echo ""
  
  if [[ ! -f "$CGROUPS_CONFIG_SCRIPT" ]]; then
    error_exit "Cgroups configuration script not found: $CGROUPS_CONFIG_SCRIPT"
  fi
  
  info "Running cgroups configuration script..."
  
  # Make script executable
  chmod +x "$CGROUPS_CONFIG_SCRIPT"
  
  # Export variables for the script
  export K8S_VERSION="$K8S_VERSION"
  export DRY_RUN="$DRY_RUN"
  
  # Run the configuration script
  bash "$CGROUPS_CONFIG_SCRIPT"
  
  echo ""
  info "Cgroups configuration complete"
  echo ""
  
  if [[ "$IS_WSL2" == "true" ]]; then
    warn "WSL2 requires system restart to apply cgroups changes"
    echo "  Run on Windows host: wsl --shutdown"
    echo "  Then restart WSL2 and re-run Kubernetes installation"
  else
    warn "System reboot may be required to apply cgroups changes"
    echo "  Check the output above for reboot requirement"
  fi
  echo ""
}

# ===============================
# Interactive Menu (if needed)
# ===============================
show_menu() {
  local reason="$1"
  
  if [[ "$reason" == "incompatible" ]]; then
    # Must configure
    echo "Cgroup configuration is REQUIRED for K8s $K8S_VERSION compatibility."
    echo ""
    read -p "Configure cgroups now? (y/N) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
      option_configure
    else
      warn "Skipping configuration. Kubernetes installation may fail."
      echo "You can run this script again later to configure cgroups."
    fi
  elif [[ "$reason" == "compatible_not_optimal" ]]; then
    # Optional configuration
    echo ""
    echo "Choose an option:"
    echo ""
    echo "  A) Skip - Use current cgroup setup (faster, still compatible)"
    echo "  B) Configure - Upgrade to recommended cgroup version"
    echo ""
    read -p "Enter choice (A/B): " -n 1 -r
    echo
    
    case $REPLY in
      A|a)
        option_skip
        ;;
      B|b)
        option_configure
        ;;
      *)
        echo "Invalid choice. Defaulting to Option A (skip)"
        option_skip
        ;;
    esac
  fi
}

# ===============================
# Main Execution
# ===============================
main() {
  echo -e "${BLUE}╔════════════════════════════════════════════════════════╗${NC}"
  echo -e "${BLUE}║    Smart Cgroup Compatibility Checker for Kubernetes   ║${NC}"
  echo -e "${BLUE}╚════════════════════════════════════════════════════════╝${NC}"
  echo ""
  
  # Step 1: Detect current system
  detect_current_cgroup
  detect_wsl2
  echo ""
  
  # Step 2: Get K8s requirements
  get_k8s_requirements
  echo ""
  
  # Step 3: Check compatibility
  check_compatibility
  echo ""
  
  # Step 4: Display summary
  display_summary
  
  # Step 5: Take action based on compatibility
  if [[ "$CONFIGURATION_NEEDED" == "true" ]]; then
    # Configuration is required
    echo ""
    echo "This is a critical issue. Configuration must be performed."
    echo ""
    show_menu "incompatible"
    
  else
    # Configuration is optional or not needed
    echo ""
    show_menu "$CONFIGURATION_REASON"
  fi
  
  echo ""
  echo -e "${BLUE}═══════════════════════════════════════════════════════${NC}"
  echo ""
}

# ===============================
# Run Main Function
# ===============================
main "$@"