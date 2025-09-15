#!/usr/bin/env bash
set -euo pipefail
set -x

# Ensure non-interactive apt operations
export DEBIAN_FRONTEND=noninteractive

# Versions (override via env)
KUBERNETES_APT_VERSION_LINE="https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /"
KIND_VERSION="v0.29.0"
ISTIO_VERSION="1.27.0"

sudo apt-get update -y
sudo apt-get install -y --no-install-recommends \
  build-essential jq python-is-python3 ca-certificates curl git \
  python3-matplotlib python3-pip python3.10-venv apt-transport-https gnupg lsb-release

# Install Docker (official convenience script is non-interactive)
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sudo sh
  sudo systemctl enable docker
fi

# Manage docker group membership (idempotent)
if ! getent group docker >/dev/null; then
  sudo groupadd docker
fi
if ! id -nG "$USER" | grep -q '\bdocker\b'; then
  sudo usermod -aG docker "$USER" || true
  echo "[INFO] Added $USER to docker group (will take effect next login)"
fi

# Python packages (use --user to avoid system site-packages pollution)
pip install --user --upgrade pip seaborn

# Kubernetes apt repo keyring
sudo install -m 0755 -d /etc/apt/keyrings
echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.34/deb/ /' | sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo chmod 644 /etc/apt/sources.list.d/kubernetes.list   # helps tools such as command-not-found to work correctly
if [ ! -f /etc/apt/keyrings/kubernetes-apt-keyring.gpg ]; then
  curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key | \
    sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  sudo chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg
fi
if [ ! -f /etc/apt/sources.list.d/kubernetes.list ]; then
  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] ${KUBERNETES_APT_VERSION_LINE}" | \
    sudo tee /etc/apt/sources.list.d/kubernetes.list >/dev/null
fi
sudo apt-get update -y
sudo apt-get install -y kubectl

# kind installation (idempotent)
if ! command -v kind >/dev/null 2>&1; then
  ARCH=$(uname -m)
  case "$ARCH" in
    x86_64)  KIND_URL="https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-amd64" ;;
    aarch64) KIND_URL="https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-arm64" ;;
    *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;;
  esac
  curl -fsSL -o kind "$KIND_URL"
  chmod +x kind
  sudo mv kind /usr/local/bin/kind
fi

# istioctl installation (pin version, idempotent)
if ! command -v istioctl >/dev/null 2>&1 || ! istioctl version --remote=false 2>/dev/null | grep -q "${ISTIO_VERSION}"; then
  curl -fsSL https://istio.io/downloadIstio | ISTIO_VERSION=${ISTIO_VERSION} sh -
  sudo mv ./istio-${ISTIO_VERSION}/bin/istioctl /usr/local/bin/istioctl
  rm -rf istio-${ISTIO_VERSION}
fi

# sysctl tuning (append only if not already present)
if ! grep -q '^fs.inotify.max_user_watches' /etc/sysctl.conf 2>/dev/null; then
  sudo sh -c 'echo "fs.inotify.max_user_watches = 524288" >> /etc/sysctl.conf'
fi
if ! grep -q '^fs.inotify.max_user_instances' /etc/sysctl.conf 2>/dev/null; then
  sudo sh -c 'echo "fs.inotify.max_user_instances = 512" >> /etc/sysctl.conf'
fi
sudo sysctl -p || true

# Clone Istio repo (skip if exists)
if [ -d istio/.git ]; then
  echo "[INFO] Istio repository already present"
elif [ -e istio ]; then
  echo "[WARN] Path 'istio' exists but is not a git repository. Remove or rename it to clone Istio. Skipping clone."
else
  git clone https://github.com/istio/istio.git
fi

echo "[INFO] Base tooling installed. Kind cluster setup is handled separately by Makefile targets."

echo "[NOTE] Re-login (or run: exec newgrp docker) to use docker without sudo."
