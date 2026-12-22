#!/bin/bash

set -euo pipefail

apt update -y
apt install -y curl wget unzip make git vim tmux jq gnupg

K8S_MAJOR="1"
K8S_MINOR="37"
K8S_PATCH="4"
CILIUM_VERSION="1.20.6"

# CRI (containerd)

swapoff -a

modprobe overlay
modprobe br_netfilter
cat <<MODULES > /etc/modules-load.d/k8s.conf
overlay
br_netfilter
MODULES

cat <<SYSCTL > /etc/sysctl.d/k8s.conf
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
SYSCTL
sysctl --system

apt update -y
apt install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  tee /etc/apt/sources.list.d/docker.list > /dev/null
apt update -y
apt install -y containerd.io
containerd config default | tee /etc/containerd/config.toml
sed -e 's/SystemdCgroup = false/SystemdCgroup = true/g' -i /etc/containerd/config.toml
systemctl enable containerd
systemctl restart containerd
systemctl status containerd

# Helm

curl -fsSL https://packages.buildkite.com/helm-linux/helm-debian/gpgkey | gpg --dearmor | tee /usr/share/keyrings/helm.gpg > /dev/null
echo "deb [signed-by=/usr/share/keyrings/helm.gpg] https://packages.buildkite.com/helm-linux/helm-debian/any/ any main" | tee /etc/apt/sources.list.d/helm-stable-debian.list
apt update
apt install -y helm

# kubeadm + kubelet + kubectl

curl -fsSL "https://pkgs.k8s.io/core:/stable:/v$K8S_MAJOR.$K8S_MINOR/deb/Release.key" | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v$K8S_MAJOR.$K8S_MINOR/deb/ /" | tee /etc/apt/sources.list.d/kubernetes.list
apt-get update
apt-get install -y kubelet=$K8S_MAJOR.$K8S_MINOR.$K8S_PATCH-1.1 kubeadm=$K8S_MAJOR.$K8S_MINOR.$K8S_PATCH-1.1 kubectl=$K8S_MAJOR.$K8S_MINOR.$K8S_PATCH-1.1
apt-mark hold kubelet kubeadm kubectl

# kubeadm init

echo "$(hostname -i)  k8s-endpoint" >> /etc/hosts
kubeadm init --kubernetes-version $K8S_MAJOR.$K8S_MINOR.$K8S_PATCH --control-plane-endpoint k8s-endpoint --pod-network-cidr=10.244.0.0/16 --skip-phases=addon/kube-proxy
mkdir -p /root/.kube
cp -i /etc/kubernetes/admin.conf /root/.kube/config
chown $(id -u):$(id -g) /root/.kube/config
export KUBECONFIG=/root/.kube/config

until kubectl get --raw /readyz &>/dev/null; do sleep 5; done
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')

# Allow scheduling on control-plane (single-node cluster)
kubectl taint nodes --all node-role.kubernetes.io/control-plane-

# CNI (Cilium)

helm repo add cilium https://helm.cilium.io
helm install cilium cilium/cilium \
    --version $CILIUM_VERSION \
    --namespace kube-system \
    --set kubeProxyReplacement=true \
    --set k8sServiceHost=$NODE_IP \
    --set k8sServicePort=6443 \
    --set operator.replicas=1 \
    --set ipam.mode=kubernetes \
    --set hubble.relay.enabled=true \
    --set hubble.ui.enabled=true

CILIUM_CLI_VERSION=$(curl -s https://raw.githubusercontent.com/cilium/cilium-cli/main/stable.txt)
CILIUM_ARCH=$(dpkg --print-architecture)
curl -L --fail --remote-name-all "https://github.com/cilium/cilium-cli/releases/download/$CILIUM_CLI_VERSION/cilium-linux-$CILIUM_ARCH.tar.gz" "https://github.com/cilium/cilium-cli/releases/download/$CILIUM_CLI_VERSION/cilium-linux-$CILIUM_ARCH.tar.gz.sha256sum"
sha256sum --check "cilium-linux-$CILIUM_ARCH.tar.gz.sha256sum"
tar xzvfC "cilium-linux-$CILIUM_ARCH.tar.gz" /usr/local/bin
rm "cilium-linux-$CILIUM_ARCH.tar.gz" "cilium-linux-$CILIUM_ARCH.tar.gz.sha256sum"

cilium status --wait

# CSI (local-path-provisioner)

LOCAL_PATH_VERSION="v0.0.36"
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/$LOCAL_PATH_VERSION/deploy/local-path-storage.yaml
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
