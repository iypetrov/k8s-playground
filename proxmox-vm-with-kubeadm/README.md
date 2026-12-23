This setup creates a single node Kubernetes cluster via `kubeadm` on a Proxmox VM.
The VM doesn't use DHCP, but its private IP is hardcoded on `192.168.1.19`. The
reason for this is that the goal of the whole setup is to reproduce an issue
in `opentelemetry-operator` (https://github.com/open-telemetry/opentelemetry-operator/issues/5654).

The issue is that `NetworkPolicies` created by the operator don't react on a change
of the `kube-apiserver` IP addresses (operator gets the IP only at startup).

Before changing the IP address we should create the Kubernetes cluster and add
`opentelemtry-operator` on it:

```bash
# Create the Proxmox VM, which will automtiacally create the cluster via `kubeadm`.
terraform apply -auto-approve # You will be prompted to provide some credntials regarding your Proxmox setup.

# SSH to the VM and switch to the root user.
ssh debian@192.168.1.19 # Password is debian.

# Switch to the root user (it is configured to interact with the cluster).
sudo su

# Install `opentelemetry-operator` + `cert-manager` (dependency).
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.22.0/cert-manager.yaml
kubectl apply -f https://github.com/open-telemetry/opentelemetry-operator/releases/download/v0.165.0/opentelemetry-operator.yaml

# Create a Collector with enabled network policies.
kubectl apply -f - <<'EOF'
apiVersion: opentelemetry.io/v1beta1
kind: OpenTelemetryCollector
metadata:
  name: otel
spec:
  networkPolicy:
    enabled: true
  config:
    receivers:
      otlp:
        protocols:
          grpc: {}
          http: {}
    exporters:
      debug: {}
    service:
      pipelines:
        traces:
          receivers: [otlp]
          exporters: [debug]
EOF
```

To reproduce this issue you can follow the instructions below to change the IP address
of the VM and the `kube-apiserver` and the whole `kubeadm` setup in general from `192.168.1.19`
to `192.168.1.20`.

> Note: Notice that the procedure below doesn't rotate the leaf certificates. The
> reason for this is that during the `kubeadm init` phase we know the target
> private IP we will migrate to so  we add the `192.168.1.20` directly to the
> extra SANs.

```bash
# Declare both IP addresses.
export OLD=192.168.1.19
export NEW=192.168.1.20

# Adapt both ConfigMaps to the new IP.
kubectl -n kube-system edit cm kubeadm-config
kubectl -n kube-system edit cm kube-proxy

# Replace all occurnces occurrences of the old IP to the new one for all
# Kubernetes components.
find /etc/kubernetes -type f | xargs sed -i "s/$OLD/$NEW/"

# Update the kubeconfig file to point to the new IP of the kube-apiserver.
sed -i "s#${OLD}/24#${NEW}/24#" /root/.kube/config

# Change the VM's private IP address (a reboot should erase our changes).
sed -i "s#${OLD}/24#${NEW}/24#" /etc/netplan/50-cloud-init.yaml
netplan apply

# Here the SSH connection will drop, so have to ssh again to the VM, but this
# time point to the new IP address.

# Finally restart the kubelet and kube-proxy and you should be done.
systemctl restart kubelet
kubectl -n kube-system rollout restart ds/kube-proxy
```
