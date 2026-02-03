#!/bin/bash
set -Eeuo pipefail

# ===============================
# Unified Kubernetes Installation Script
# ===============================
# Features:
#   - Auto-detects cgroup compatibility
#   - Configures cgroups only if needed
#   - Installs container runtime (containerd)
#   - Installs Kubernetes components
#   - Initializes cluster
#   - Installs CNI plugin
# ===============================

# Configuration
K8S_VERSION="${K8S_VERSION:-v1.31}"
CNI_PLUGIN="${CNI_PLUGIN:-flannel}"
INSTALL_METRICS_SERVER="${INSTALL_METRICS_SERVER:-true}"
POD_NETWORK_CIDR="10.244.0.0/16"
SERVICE_CIDR="10.96.0.0/12"
CRI_SOCKET="unix:///run/containerd/containerd.sock"
CRICTL_VERSION="v1.29.0"
AUTO_FIX_CGROUPS="${AUTO_FIX_CGROUPS:-false}"

# Script paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CGROUP_CHECKER="$SCRIPT_DIR/check-and-configure-cgroups.sh"
CGROUP_CONFIG="$SCRIPT_DIR/k8s-configure-cgroups.sh"

# Logging
LOG_FILE="/var/log/k8s-install-auto.log"
mkdir -p /var/log
exec > >(tee -a "$LOG_FILE") 2>&1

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

trap 'error_exit "Script failed at line $LINENO"' ERR

# ===============================
# Verify Prerequisites
# ===============================
if [[ $EUID -ne 0 ]]; then
  error_exit "This script must be run as root (use sudo)"
fi

CURRENT_USER="${SUDO_USER:-root}"
USER_HOME="$(getent passwd "$CURRENT_USER" | cut -d: -f6)"

# ===============================
# Step 1: Check and Configure Cgroups (if needed)
# ===============================
check_and_configure_cgroups() {
  info "Step 1: Checking cgroup compatibility..."
  echo ""
  
  if [[ ! -f "$CGROUP_CHECKER" ]]; then
    warn "Cgroup checker script not found at: $CGROUP_CHECKER"
    warn "Skipping cgroup compatibility check"
    return 0
  fi
  
  # Make scripts executable
  chmod +x "$CGROUP_CHECKER" "$CGROUP_CONFIG" 2>/dev/null || true
  
  # Export variables
  export K8S_VERSION="$K8S_VERSION"
  export CGROUPS_CONFIG_SCRIPT="$CGROUP_CONFIG"
  
  # Run the checker in non-interactive mode if AUTO_FIX_CGROUPS is true
  if [[ "$AUTO_FIX_CGROUPS" == "true" ]]; then
    # Automatic mode - let the script decide
    bash "$CGROUP_CHECKER"
  else
    # Interactive mode - user chooses
    bash "$CGROUP_CHECKER"
  fi
  
  echo ""
}

# ===============================
# Step 2: Detect Environment
# ===============================
detect_environment() {
  info "Detecting environment..."
  
  if grep -qi "microsoft" /proc/version 2>/dev/null; then
    export IS_WSL="true"
    warn "WSL detected - some features may have limitations"
  else
    export IS_WSL="false"
  fi
  
  info "Environment detection complete ✓"
}

# ===============================
# Step 3: System Requirements Check
# ===============================
check_system_requirements() {
  info "Checking system requirements..."
  
  local min_cpu=2
  local min_memory_gb=2
  local min_disk_gb=20
  
  # Check CPU
  local cpu_count=$(grep -c ^processor /proc/cpuinfo || echo 1)
  if [[ $cpu_count -lt $min_cpu ]]; then
    warn "System has $cpu_count CPU(s), minimum recommended is $min_cpu"
  else
    info "CPU cores: $cpu_count ✓"
  fi
  
  # Check Memory
  local memory_kb=$(grep MemTotal /proc/meminfo | awk '{print $2}')
  local memory_gb=$((memory_kb / 1024 / 1024))
  if [[ $memory_gb -lt $min_memory_gb ]]; then
    error_exit "System has ${memory_gb}GB memory, minimum required is ${min_memory_gb}GB"
  else
    info "Memory: ${memory_gb}GB ✓"
  fi
  
  # Check Disk Space
  local disk_available_kb=$(df / | tail -1 | awk '{print $4}')
  local disk_available_gb=$((disk_available_kb / 1024 / 1024))
  if [[ $disk_available_gb -lt $min_disk_gb ]]; then
    error_exit "Available disk space is ${disk_available_gb}GB, minimum required is ${min_disk_gb}GB"
  else
    info "Disk space: ${disk_available_gb}GB available ✓"
  fi
}

# ===============================
# Step 4: Disable Swap
# ===============================
disable_swap() {
  info "Configuring swap..."
  
  if swapon --summary | grep -q .; then
    swapoff -a
    sed -i.bak '/ swap / s/^/#/' /etc/fstab
    success "Swap disabled ✓"
  else
    info "Swap already disabled ✓"
  fi
}

# ===============================
# Step 5: Configure Kernel Modules
# ===============================
configure_kernel_modules() {
  info "Configuring kernel modules..."
  
  cat >/etc/modules-load.d/k8s.conf <<EOF
overlay
br_netfilter
EOF

  modprobe overlay || true
  modprobe br_netfilter || true
  
  success "Kernel modules configured ✓"
}

# ===============================
# Step 6: Configure Sysctl
# ===============================
configure_sysctl() {
  info "Applying sysctl settings..."
  
  cat >/etc/sysctl.d/k8s.conf <<EOF
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
net.ipv6.conf.all.forwarding        = 1
EOF

  sysctl --system >/dev/null
  success "Sysctl settings applied ✓"
}

# ===============================
# Step 7: Install containerd
# ===============================
install_containerd() {
  info "Installing containerd..."
  
  if command -v containerd >/dev/null 2>&1; then
    info "containerd already installed ✓"
    return 0
  fi

  apt update
  apt install -y ca-certificates curl gnupg
  
  install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | tee /etc/apt/keyrings/docker.asc >/dev/null
  chmod 644 /etc/apt/keyrings/docker.asc

  cat >/etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(lsb_release -cs)
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF

  apt update
  apt install -y containerd.io
  
  success "containerd installed ✓"
}

# ===============================
# Step 8: Configure containerd
# ===============================
configure_containerd() {
  info "Configuring containerd for Kubernetes..."
  
  mkdir -p /etc/containerd
  
  if ! containerd config default > /etc/containerd/config.toml 2>/dev/null; then
    error_exit "Failed to generate containerd config"
  fi

  # Enable systemd cgroup driver
  sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
  sed -i '/disabled_plugins/d' /etc/containerd/config.toml
  
  systemctl daemon-reload
  systemctl enable containerd
  systemctl restart containerd
  
  success "containerd configured ✓"
}

# ===============================
# Step 9: Install crictl
# ===============================
install_crictl() {
  info "Installing crictl..."
  
  if command -v crictl >/dev/null 2>&1; then
    info "crictl already installed ✓"
    return 0
  fi

  curl -fsSL "https://github.com/kubernetes-sigs/cri-tools/releases/download/${CRICTL_VERSION}/crictl-${CRICTL_VERSION}-linux-amd64.tar.gz" -o /tmp/crictl.tar.gz
  tar -C /usr/local/bin -xzf /tmp/crictl.tar.gz
  rm -f /tmp/crictl.tar.gz
  chmod +x /usr/local/bin/crictl
  
  success "crictl installed ✓"
}

# ===============================
# Step 10: Verify containerd CRI
# ===============================
verify_cri() {
  info "Verifying containerd CRI..."
  
  sleep 2
  local attempts=0
  local max_attempts=10
  
  while [[ $attempts -lt $max_attempts ]]; do
    if crictl info >/dev/null 2>&1; then
      success "containerd CRI is working ✓"
      return 0
    fi
    
    attempts=$((attempts + 1))
    warn "CRI verification attempt $attempts/$max_attempts failed, retrying..."
    sleep 3
  done
  
  error_exit "containerd CRI unavailable after $max_attempts attempts"
}

# ===============================
# Step 11: Install Kubernetes Components
# ===============================
install_kubernetes() {
  info "Installing Kubernetes v${K8S_VERSION}..."
  
  if command -v kubeadm >/dev/null 2>&1; then
    info "Kubernetes already installed ✓"
    return 0
  fi

  install -d -m 0755 /etc/apt/keyrings
  
  curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/Release.key" | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg 2>/dev/null || true
  chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/ /" >/etc/apt/sources.list.d/kubernetes.list

  apt update
  apt install -y kubelet kubeadm kubectl
  apt-mark hold kubelet kubeadm kubectl
  
  systemctl enable kubelet
  systemctl start kubelet
  
  success "Kubernetes installed ✓"
}

# ===============================
# Step 12: Initialize Control Plane
# ===============================
init_control_plane() {
  info "Initializing Kubernetes control plane..."
  
  if [[ -f /etc/kubernetes/admin.conf ]]; then
    warn "Control plane already initialized, skipping initialization"
    return 0
  fi

  mkdir -p /etc/kubernetes
  cat > /etc/kubernetes/kubelet-config.yaml <<EOF
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
cgroupDriver: systemd
failSwapOn: false
featureGates:
  RotateKubeletServerCertificate: true
EOF

  kubeadm init \
    --pod-network-cidr="$POD_NETWORK_CIDR" \
    --service-cidr="$SERVICE_CIDR" \
    --cri-socket="$CRI_SOCKET" \
    --skip-phases=addon/coredns \
    --ignore-preflight-errors=SystemVerification,ServiceVerification
  
  success "Control plane initialized ✓"
}

# ===============================
# Step 13: Configure kubeconfig
# ===============================
configure_kubeconfig() {
  info "Configuring kubeconfig for $CURRENT_USER..."
  
  mkdir -p "$USER_HOME/.kube"
  cp /etc/kubernetes/admin.conf "$USER_HOME/.kube/config"
  chown -R "$CURRENT_USER:$CURRENT_USER" "$USER_HOME/.kube"
  chmod 600 "$USER_HOME/.kube/config"
  
  export KUBECONFIG="$USER_HOME/.kube/config"
  
  success "kubeconfig configured ✓"
}

# ===============================
# Step 14: Wait for API Server
# ===============================
wait_for_api_server() {
  info "Waiting for Kubernetes API server (timeout: 120s)..."
  
  local elapsed=0
  while [[ $elapsed -lt 120 ]]; do
    if kubectl cluster-info >/dev/null 2>&1; then
      success "API server is ready ✓"
      return 0
    fi
    
    sleep 5
    elapsed=$((elapsed + 5))
    echo -n "."
  done
  
  error_exit "API server did not become ready within 120s"
}

# ===============================
# Step 15: Install CNI Plugin
# ===============================
install_cni_plugin() {
  info "Installing CNI plugin: $CNI_PLUGIN..."
  
  if [[ "$CNI_PLUGIN" == "flannel" ]]; then
    kubectl apply -f https://raw.githubusercontent.com/flannel-io/flannel/master/Documentation/kube-flannel.yml --validate=false
    
    info "Waiting for Flannel pods..."
    local elapsed=0
    while [[ $elapsed -lt 60 ]]; do
      local ready=$(kubectl get pods -n kube-flannel -l app=flannel -o jsonpath='{.items[*].status.phase}' 2>/dev/null | grep -cw Running || true)
      local desired=$(kubectl get daemonset kube-flannel-ds -n kube-flannel -o jsonpath='{.status.desiredNumberScheduled}' 2>/dev/null || echo 0)
      
      if [[ "$ready" -eq "$desired" ]] && [[ "$desired" -gt 0 ]]; then
        success "Flannel pods running ✓"
        return 0
      fi
      
      sleep 5
      elapsed=$((elapsed + 5))
    done
    
    warn "Flannel pods not ready yet, but continuing..."
  fi
}

# ===============================
# Step 16: Wait for CoreDNS
# ===============================
wait_for_coredns() {
  info "Waiting for CoreDNS pods..."
  
  local elapsed=0
  while [[ $elapsed -lt 60 ]]; do
    local ready=$(kubectl get pods -n kube-system -l k8s-app=kube-dns -o jsonpath='{.items[*].status.phase}' 2>/dev/null | grep -cw Running || true)
    local desired=$(kubectl get deployment coredns -n kube-system -o jsonpath='{.status.replicas}' 2>/dev/null || echo 0)
    
    if [[ "$ready" -eq "$desired" ]] && [[ "$desired" -gt 0 ]]; then
      success "CoreDNS pods are running ✓"
      return 0
    fi
    
    sleep 5
    elapsed=$((elapsed + 5))
  done
  
  warn "CoreDNS pods not fully ready yet"
}

# ===============================
# Step 17: Final Verification
# ===============================
final_verification() {
  info "Performing final verification..."
  echo ""
  
  echo -e "${BLUE}═══════════════════════════════════════${NC}"
  echo "Kubernetes Cluster Status:"
  echo -e "${BLUE}═══════════════════════════════════════${NC}"
  
  kubectl get nodes
  echo ""
  
  echo "Kube-system pods:"
  kubectl get pods -n kube-system
  echo ""
}

# ===============================
# Display Success Message
# ===============================
display_success() {
  echo ""
  echo -e "${GREEN}╔════════════════════════════════════════╗${NC}"
  echo -e "${GREEN}║  ✓ Kubernetes Installation Complete!  ║${NC}"
  echo -e "${GREEN}╚════════════════════════════════════════╝${NC}"
  echo ""
  
  echo "Next steps:"
  echo "  1. Verify cluster: kubectl get nodes"
  echo "  2. Check pods: kubectl get pods -A"
  echo "  3. Deploy app: kubectl create deployment nginx --image=nginx"
  echo ""
  echo "Documentation: https://kubernetes.io/docs"
  echo ""
  
  if [[ "$IS_WSL" == "true" ]]; then
    echo -e "${YELLOW}WSL Note:${NC}"
    echo "  DNS from Windows host to cluster may not work directly."
    echo "  Access from within WSL works normally."
    echo ""
  fi
}

# ===============================
# Main Execution
# ===============================
main() {
  echo -e "${BLUE}╔════════════════════════════════════════════════════════╗${NC}"
  echo -e "${BLUE}║   Unified Kubernetes Installation Script (Auto)        ║${NC}"
  echo -e "${BLUE}║   - Auto-detects cgroup compatibility                  ║${NC}"
  echo -e "${BLUE}║   - Configures only if needed                          ║${NC}"
  echo -e "${BLUE}║   - Installs and initializes cluster                   ║${NC}"
  echo -e "${BLUE}╚════════════════════════════════════════════════════════╝${NC}"
  echo ""
  
  # Pre-flight checks
  check_system_requirements
  detect_environment
  echo ""
  
  # Cgroup check and configuration
  check_and_configure_cgroups
  echo ""
  
  # System configuration
  info "Step 2: Configuring system..."
  disable_swap
  configure_kernel_modules
  configure_sysctl
  echo ""
  
  # Container runtime
  info "Step 3: Installing container runtime..."
  install_containerd
  configure_containerd
  install_crictl
  verify_cri
  echo ""
  
  # Kubernetes components
  info "Step 4: Installing Kubernetes components..."
  install_kubernetes
  echo ""
  
  # Cluster initialization
  info "Step 5: Initializing Kubernetes cluster..."
  init_control_plane
  configure_kubeconfig
  wait_for_api_server
  echo ""
  
  # Networking
  info "Step 6: Installing networking..."
  install_cni_plugin
  wait_for_coredns
  echo ""
  
  # Verification
  info "Step 7: Final verification..."
  final_verification
  
  # Success
  display_success
  
  info "Log file: $LOG_FILE"
}

# Run Main Function
main "$@"