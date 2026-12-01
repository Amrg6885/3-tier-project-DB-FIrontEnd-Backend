#!/bin/bash

set -euo pipefail

echo "========== Docker + Kubernetes + Helm Installation =========="

# Must run as root
if [[ $EUID -ne 0 ]]; then
    echo "Please run this script as root or using sudo."
    exit 1
fi

# --------------------------------------------------
# 1. Basic requirements
# --------------------------------------------------

apt-get update

apt-get install -y \
    ca-certificates \
    curl \
    gnupg \
    apt-transport-https \
    software-properties-common

# Disable swap
swapoff -a

sed -i '/ swap / s/^/#/' /etc/fstab

# Kernel modules
cat <<EOF | tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

# Kubernetes networking kernel settings
cat <<EOF | tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system

# --------------------------------------------------
# 2. Install Docker
# --------------------------------------------------

echo "========== Installing Docker =========="

install -m 0755 -d /etc/apt/keyrings

curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    -o /etc/apt/keyrings/docker.asc

chmod a+r /etc/apt/keyrings/docker.asc

echo \
"deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
$(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list

apt-get update

apt-get install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin

systemctl enable --now docker

# --------------------------------------------------
# 3. Configure containerd for Kubernetes
# --------------------------------------------------

echo "========== Configuring containerd =========="

mkdir -p /etc/containerd

containerd config default > /etc/containerd/config.toml

sed -i \
    's/SystemdCgroup = false/SystemdCgroup = true/' \
    /etc/containerd/config.toml

systemctl restart containerd

systemctl enable containerd

# --------------------------------------------------
# 4. Install Kubernetes
# --------------------------------------------------

echo "========== Installing Kubernetes =========="

K8S_MINOR="v1.37"

mkdir -p /etc/apt/keyrings

curl -fsSL \
    "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" \
    | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo \
"deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
    > /etc/apt/sources.list.d/kubernetes.list

apt-get update

apt-get install -y kubelet kubeadm kubectl

apt-mark hold kubelet kubeadm kubectl

systemctl enable kubelet

# --------------------------------------------------
# 5. Initialize Kubernetes cluster
# --------------------------------------------------

echo "========== Initializing Kubernetes =========="

kubeadm init \
    --pod-network-cidr=10.244.0.0/16 \
    --cri-socket=unix:///run/containerd/containerd.sock \
    --skip-token-print

# --------------------------------------------------
# 6. Configure kubectl
# --------------------------------------------------

echo "========== Configuring kubectl =========="

mkdir -p /root/.kube

cp /etc/kubernetes/admin.conf /root/.kube/config

chmod 600 /root/.kube/config

export KUBECONFIG=/root/.kube/config

# --------------------------------------------------
# 7. Install Flannel CNI
# --------------------------------------------------

echo "========== Installing Flannel CNI =========="

kubectl apply -f \
https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml

echo "Waiting for Flannel..."

kubectl rollout status daemonset/kube-flannel-ds \
    -n kube-flannel \
    --timeout=180s

# --------------------------------------------------
# 8. Allow workloads on single-node cluster
# --------------------------------------------------

echo "========== Removing control-plane taint =========="

NODE=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')

kubectl taint nodes "$NODE" node-role.kubernetes.io/control-plane- || true

# --------------------------------------------------
# 9. Install Helm
# --------------------------------------------------

echo "========== Installing Helm =========="

curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 \
    | bash

# --------------------------------------------------
# 10. Verification
# --------------------------------------------------

echo "========== Installation Completed =========="

docker --version

containerd --version

kubeadm version

kubectl version --client

helm version

kubectl get nodes -o wide

kubectl get pods -A

echo "=================================================="
echo "Docker, Kubernetes, and Helm installed successfully"
echo "=================================================="
