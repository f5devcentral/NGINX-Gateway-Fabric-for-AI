# 01 — Ubuntu 26.04 LTS Test Client VM & Kubernetes 1.35 Prerequisites

Everything in this repository is executed from an **Ubuntu 26.04 LTS Test Client VM** (`client-vm`) that has network connectivity to an already-running **Kubernetes `1.35`** cluster (`1` control plane node + `3` worker nodes running Ubuntu 26.04 LTS).

---

## 1. Install `kubectl` 1.35, `helm`, and CLI Tools on `client-vm`

Ubuntu 26.04 LTS ships with **APT 3.1** (native OpenSSL HTTPS support — legacy `apt-transport-https` and `apt-key` are obsolete) and **Python 3.14** (PEP 668 externally-managed environment; all Python scripts in this repo use the standard library exclusively, so no `pip` packages are needed).

Run the following on `client-vm` to install the required packages, **`kubectl` `1.35`** from the official Kubernetes `v1.35` APT repository, and **Helm**:

```bash
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update
sudo apt-get install -y curl jq git python3 gettext-base ca-certificates gnupg

# Install kubectl 1.35 via the official pkgs.k8s.io signed keyring
sudo mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.35/deb/Release.key \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
sudo chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.35/deb/ /" \
  | sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo chmod 644 /etc/apt/sources.list.d/kubernetes.list

sudo apt-get update
sudo apt-get install -y kubectl

# Install Helm 3 into /usr/local/bin (bypasses any broken /snap/bin/helm stub)
sudo snap remove helm 2>/dev/null || true
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 \
  | env PATH="/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" USE_SUDO=true HELM_INSTALL_DIR=/usr/local/bin bash
hash -r
helm version --short
```

---

## 2. Configure `kubectl` Access on the Client VM

Copy the cluster admin `kubeconfig` from your Kubernetes `1.35` control-plane node (`k8s-cp-1`) onto `client-vm`:

```bash
mkdir -p ~/.kube
scp ubuntu@<CONTROL_PLANE_IP>:/etc/kubernetes/admin.conf ~/.kube/config
chmod 600 ~/.kube/config

# Verify all 4 Ubuntu 26.04 LTS nodes (1 control-plane + 3 workers) report Ready on v1.35
kubectl get nodes -o wide
```

Expected output:

```text
NAME           STATUS   ROLES           AGE   VERSION   INTERNAL-IP   OS-IMAGE           CONTAINER-RUNTIME
k8s-cp-1       Ready    control-plane   1d    v1.35.0   10.1.1.10     Ubuntu 26.04 LTS   containerd://2.0.4
k8s-worker-1   Ready    <none>          1d    v1.35.0   10.1.1.11     Ubuntu 26.04 LTS   containerd://2.0.4
k8s-worker-2   Ready    <none>          1d    v1.35.0   10.1.1.12     Ubuntu 26.04 LTS   containerd://2.0.4
k8s-worker-3   Ready    <none>          1d    v1.35.0   10.1.1.13     Ubuntu 26.04 LTS   containerd://2.0.4
```

---

## 3. Kubernetes 1.35 & Ubuntu 26.04 LTS Node Alignment Notes

1. **Pure `cgroup v2` Enforcement (KEP-5573) & `containerd 2.x`:**
   - Both **Kubernetes 1.35** (where `kubelet` refuses to start on `cgroup v1`) and **Ubuntu 26.04 LTS** (`systemd 259` with `cgroup v1` removed) natively standardize on **`cgroup v2`** and **`containerd 2.x`** (`version = 3` in `/etc/containerd/config.toml`, which uses systemd cgroups by default).
   - If using `kube-proxy`, prefer `iptables` or `nftables` mode (as `ipvs` mode is deprecated in Kubernetes 1.35).
2. **Explicit ServiceAccount Token Mounting:**
   - All in-cluster watchers in this repo (such as Filebeat and GAIE EPP) explicitly declare `automountServiceAccountToken: true` on their `ServiceAccount` and Pod specs to align with Kubernetes 1.35's hardened token mounting defaults.
3. **Elasticsearch `vm.max_map_count`:**
   - [`manifests/04-elk-observability/elasticsearch.yaml`](../manifests/04-elk-observability/elasticsearch.yaml) includes an automatic `initContainer` that sets `vm.max_map_count=262144` on the scheduled worker node. To also persist this setting across node reboots on Ubuntu 26.04 LTS:
     ```bash
     for node in 10.1.1.11 10.1.1.12 10.1.1.13; do
       ssh ubuntu@${node} "echo 'vm.max_map_count=262144' | sudo tee /etc/sysctl.d/99-elasticsearch.conf && sudo sysctl --system"
     done
     ```

---

## 4. Prepare `.env` and Optional `/etc/hosts` Entry

1. Clone the repository and initialize `.env`:
   ```bash
   git clone https://github.com/F5DevCentral/NGINX-Gateway-Fabric-for-AI.git
   cd NGINX-Gateway-Fabric-for-AI
   chmod +x scripts/*.sh scripts/test/*.sh
   cp .env.example .env
   ```
2. Save your **NGINX Plus JWT** at `./license.jwt`:
   ```bash
   nano ./license.jwt
   chmod 600 ./license.jwt
   ```
3. Edit `.env` to configure your live **F5 AI Guardrails SaaS** hostname and API token:
   ```ini
   NGINX_PLUS_JWT_FILE="./license.jwt"
   F5_GUARDRAILS_HOST="us1.calypsoai.app"
   F5_GUARDRAILS_TOKEN="<YOUR_F5_AI_GUARDRAILS_API_TOKEN>"
   ```
4. *(Optional convenience)* Map `ai.ngf.local` to one of your worker node IPs in `/etc/hosts` on `client-vm`:
   ```bash
   WORKER_IP=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
   echo "${WORKER_IP} ai.ngf.local" | sudo tee -a /etc/hosts
   ```
5. Run the pre-flight check script:
   ```bash
   ./scripts/00-check-prereqs.sh
   ```

Next step: **[02 — NGINX Gateway Fabric 2.9+ Installation](./02-ngf-installation.md)**.
