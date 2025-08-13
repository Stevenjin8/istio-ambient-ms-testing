sudo apt-get update
sudo apt install build-essential jq python-is-python3 -y
sudo apt-get install ca-certificates curl git
curl https://get.docker.com/?_gl=1*fhhd4l*_ga*NDU2OTYyOTQ4LjE3MzM3NTQ2NTQ.*_ga_XJWPQMJYHQ*czE3NTUxMjA3NDQkbzQ2JGcxJHQxNzU1MTIwNzQ2JGo1OCRsMCRoMA.. | sudo sh
sudo systemctl enable docker
sudo groupadd docker
sudo usermod -aG docker $USER
newgrp docker

sudo apt update
sudo apt install -y apt-transport-https ca-certificates curl
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key | sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /' | sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo apt update
sudo apt install -y kubectl

# For AMD64 / x86_64
[ $(uname -m) = x86_64 ] && curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.29.0/kind-linux-amd64
# For ARM64
[ $(uname -m) = aarch64 ] && curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.29.0/kind-linux-arm64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/kind

sudo sh -c 'echo "fs.inotify.max_user_watches = 524288" >> /etc/sysctl.conf'
sudo sh -c 'echo "fs.inotify.max_user_instances = 512"  >> /etc/sysctl.conf'
sudo sysctl -p

git clone https://github.com/istio/istio.git
git clone https://github.com/Stevenjin8/istio-ambient-ms-testing.git

./istio/samples/kind-lb/setupkind.sh -s 100 -n cluster1 -m ambient
./istio/samples/kind-lb/setupkind.sh -s 101 -n cluster2 -m ambient
