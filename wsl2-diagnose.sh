#!/bin/bash

# WSL2 Cgroup Diagnostic Script
# Run this to verify your WSL2 cgroup configuration

echo "╔═══════════════════════════════════════════════════════════╗"
echo "║         WSL2 Cgroup Configuration Diagnostic             ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo ""

echo "1. CGROUP VERSION CHECK"
echo "─────────────────────────────────────────────────────────────"

CGROUP2=$(mount | grep "cgroup2 on /sys/fs/cgroup" | wc -l)
CGROUP1=$(mount | grep "^cgroup on /sys/fs/cgroup" | wc -l)

echo "Cgroup v2 mounts: $CGROUP2"
echo "Cgroup v1 mounts: $CGROUP1"
echo ""

if [[ $CGROUP2 -gt 0 ]] && [[ $CGROUP1 -eq 0 ]]; then
    echo "✓ CORRECT: Cgroup v2 only (unified)"
else
    echo "✗ PROBLEM: Cgroup v1 still present or v2 missing"
    echo ""
    echo "Full cgroup mounts:"
    mount | grep cgroup
    echo ""
fi

echo ""
echo "2. SYSTEMD CHECK"
echo "─────────────────────────────────────────────────────────────"

if systemctl is-system-running >/dev/null 2>&1; then
    echo "✓ systemd is running"
    
    DRIVER=$(systemctl show -p ControlGroupProvider --value 2>/dev/null || echo "UNKNOWN")
    echo "  Cgroup driver: $DRIVER"
    
    if [[ "$DRIVER" == "systemd" ]]; then
        echo "✓ CORRECT: systemd cgroup driver"
    else
        echo "✗ PROBLEM: Not using systemd cgroup driver"
    fi
else
    echo "✗ PROBLEM: systemd is not running"
fi

echo ""
echo "3. WSL2 KERNEL CHECK"
echo "─────────────────────────────────────────────────────────────"

if grep -qi "microsoft" /proc/version 2>/dev/null; then
    echo "✓ Running on WSL2"
else
    echo "✗ NOT WSL2: This system appears to be bare metal or different"
fi

echo ""
echo "4. .WSLCONFIG STATUS"
echo "─────────────────────────────────────────────────────────────"

echo "How to verify on Windows host (run in PowerShell as Admin):"
echo ""
echo "  Get-Content \$env:USERPROFILE\.wslconfig"
echo ""
echo "Should show these sections:"
echo ""
echo "  [wsl2]"
echo "  systemd=true"
echo ""
echo "  [boot]"
echo "  kernelCommandLine=cgroup_no_v1=all systemd.unified_cgroup_hierarchy=1"
echo ""

echo ""
echo "5. CONTAINERD CHECK"
echo "─────────────────────────────────────────────────────────────"

if [[ -f /etc/containerd/config.toml ]]; then
    echo "✓ containerd config exists"
    
    if grep -q "SystemdCgroup = true" /etc/containerd/config.toml; then
        echo "✓ CORRECT: SystemdCgroup = true"
    else
        echo "✗ PROBLEM: SystemdCgroup not set to true"
        echo "  Fix: sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml"
        echo "  Then: sudo systemctl restart containerd"
    fi
else
    echo "✗ PROBLEM: containerd config not found"
fi

echo ""
echo "6. KUBELET CHECK"
echo "─────────────────────────────────────────────────────────────"

if command -v kubelet >/dev/null 2>&1; then
    echo "✓ kubelet is installed"
    
    if systemctl is-active --quiet kubelet; then
        echo "✓ kubelet is running"
    else
        echo "✗ PROBLEM: kubelet is not running"
        echo "  Status:"
        sudo systemctl status kubelet --no-pager 2>/dev/null | head -10
    fi
else
    echo "✗ PROBLEM: kubelet not installed"
fi

echo ""
echo "7. KUBERNETES API CHECK"
echo "─────────────────────────────────────────────────────────────"

if command -v kubectl >/dev/null 2>&1; then
    echo "✓ kubectl is installed"
    
    if kubectl cluster-info >/dev/null 2>&1; then
        echo "✓ Kubernetes API is responsive"
        kubectl get nodes 2>/dev/null
    else
        echo "✗ PROBLEM: Kubernetes API not responding"
        echo ""
        echo "Recent kubelet logs:"
        sudo journalctl -u kubelet -n 20 --no-pager 2>/dev/null | tail -15
    fi
else
    echo "✗ PROBLEM: kubectl not installed"
fi

echo ""
echo "╔═══════════════════════════════════════════════════════════╗"
echo "║                    SUMMARY                               ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo ""

if [[ $CGROUP2 -gt 0 ]] && [[ $CGROUP1 -eq 0 ]]; then
    echo "✓ Your WSL2 cgroup v2 configuration is CORRECT"
    echo ""
    echo "Next step: Run the Kubernetes setup script"
    echo "  sudo bash wsl2-k8s-setup.sh"
else
    echo "✗ Your WSL2 still has cgroup v1"
    echo ""
    echo "Fix required on Windows host:"
    echo "  1. Open PowerShell as Administrator"
    echo "  2. notepad \$env:USERPROFILE\.wslconfig"
    echo "  3. Add/modify the [boot] section:"
    echo "     [boot]"
    echo "     kernelCommandLine=cgroup_no_v1=all systemd.unified_cgroup_hierarchy=1"
    echo "  4. Save the file"
    echo "  5. Run: wsl --shutdown"
    echo "  6. Restart WSL2"
    echo "  7. Re-run this script to verify"
fi

echo ""