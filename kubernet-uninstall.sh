#!/bin/bash
set -Eeuo pipefail

# ===============================
# Require root
# ===============================
./check-exec.sh kubernet-uninstall.sh

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: This script must be run as root (use sudo)"
  exit 1
fi

LOG_FILE="/var/log/k8s-uninstall.log"
mkdir -p /var/log
exec > >(tee -a "$LOG_FILE") 2>&1

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[1;33m"
NC="\033[0m"

CURRENT_USER="${SUDO_USER:-root}"
USER_HOME="$(getent passwd "$CURRENT_USER" | cut -d: -f6)"

error_exit() {
  echo -e "${RED}ERROR: $1${NC}"
  exit 1
}

trap 'error_exit "Script failed at line $LINENO"' ERR

info() { echo -e "${GREEN}[INFO] $1${NC}"; }
warn() { echo -e "${YELLOW}[WARN] $1${NC}"; }

# ===============================
# Confirmation
# ===============================
echo -e "${RED}WARNING: This script will completely remove Kubernetes and containerd!${NC}"
echo "This includes:"
echo "  - All Kubernetes components (kubeadm, kubelet, kubectl)"
echo "  - containerd and container runtime"
echo "  - All Kubernetes configuration files"
echo "  - All kubeconfig files"
echo ""
read -rp "Are you sure you want to continue? Type 'yes' to proceed: " CONFIRM

if [[ "$CONFIRM" != "yes" ]]; then
  info "Uninstall cancelled"
  exit 0
fi

# ===============================
# Drain and reset node
# ===============================
if command -v kubectl >/dev/null 2>/dev/null; then
  if [[ -f "$USER_HOME/.kube/config" ]]; then
    info "Checking if this is a control plane node..."
    if kubectl get nodes >/dev/null 2>&1; then
      info "Draining node..."
      NODE_NAME=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")
      if [[ -n "$NODE_NAME" ]]; then
        kubectl drain "$NODE_NAME" --ignore-daemonsets --delete-emptydir-data --force 2>/dev/null || true
      fi
    fi
  fi
fi

# ===============================
# Reset Kubernetes
# ===============================
if command -v kubeadm >/dev/null 2>/dev/null; then
  info "Resetting Kubernetes cluster with kubeadm"
  kubeadm reset -f --cri-socket=unix:///run/containerd/containerd.sock || true
else
  warn "kubeadm not found, skipping kubeadm reset"
fi

# ===============================
# Stop and disable services
# ===============================
info "Stopping Kubernetes services"
systemctl stop kubelet || true
systemctl disable kubelet || true
systemctl stop containerd || true
systemctl disable containerd || true

# ===============================
# Remove Kubernetes packages
# ===============================
info "Removing Kubernetes packages"
apt-mark unhold kubelet kubeadm kubectl 2>/dev/null || true
apt remove -y kubelet kubeadm kubectl 2>/dev/null || true
apt remove -y containerd.io 2>/dev/null || true
apt autoremove -y

# ===============================
# Remove Kubernetes directories
# ===============================
info "Removing Kubernetes configuration directories"
rm -rf /etc/kubernetes
rm -rf /var/lib/kubelet
rm -rf /var/lib/etcd
rm -rf /etc/crictl.yaml
rm -rf /run/kubelet

# ===============================
# Remove containerd directories
# ===============================
info "Removing containerd data"
rm -rf /etc/containerd
rm -rf /var/lib/containerd
rm -rf /run/containerd

# ===============================
# Remove user kubeconfig
# ===============================
info "Removing kubeconfig for $CURRENT_USER"
rm -rf "$USER_HOME/.kube"

# ===============================
# Remove apt sources and keys
# ===============================
info "Removing Kubernetes apt repositories and keys"
rm -f /etc/apt/sources.list.d/kubernetes.list
rm -f /etc/apt/sources.list.d/docker.sources
rm -f /etc/apt/keyrings/kubernetes-apt-keyring.gpg
rm -f /etc/apt/keyrings/docker.asc

# ===============================
# Remove kernel module configs
# ===============================
info "Removing kernel module configurations"
rm -f /etc/modules-load.d/k8s.conf
rm -f /etc/sysctl.d/k8s.conf

# ===============================
# Unload kernel modules
# ===============================
info "Unloading kernel modules"
modprobe -r br_netfilter || true
modprobe -r overlay || true

# ===============================
# Restore sysctl settings
# ===============================
info "Restoring sysctl settings"
cat >/etc/sysctl.d/99-restore.conf <<EOF
net.bridge.bridge-nf-call-iptables  = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.ipv4.ip_forward                 = 0
EOF
sysctl --system

# ===============================
# Restore swap (if backed up)
# ===============================
if [[ -f /etc/fstab.bak ]]; then
  info "Restoring original /etc/fstab"
  mv /etc/fstab.bak /etc/fstab
  info "Note: Swap is not automatically re-enabled. Run 'swapon -a' to enable if needed"
fi

# ===============================
# Clean up any remaining files
# ===============================
info "Cleaning up remaining Kubernetes files"
rm -rf /opt/cni/bin
rm -rf /etc/cni/net.d
find /usr/local/bin -name "crictl*" -delete 2>/dev/null || true

# ===============================
# Update apt cache
# ===============================
info "Updating apt cache"
apt update

# ===============================
# Final cleanup
# ===============================
info "Removing installation log"
rm -f /var/log/k8s-install.log

info "Uninstallation completed successfully 🎉"
info "Log file: $LOG_FILE"
info ""
info "Additional cleanup steps you may want to run:"
echo "  - swapon -a                          (to re-enable swap)"
echo "  - reboot                             (recommended to apply all changes)"