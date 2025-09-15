CLUSTER1 ?= "cluster1"
CLUSTER2 ?= "cluster2"
CTX_CLUSTER1 ?= "kind-cluster1"
CTX_CLUSTER2 ?= "kind-cluster2"

# ---------------------------------------------------------------------------
# Azure VM performance test configuration
# NOTE: Using 8 core D-series v5/v6. D8 sizes provide 8 vCPUs and 32GB RAM.
# ---------------------------------------------------------------------------
AZ_RG             ?= perf-bench-rg3
AZ_LOCATION       ?= westus2
AZ_ADMIN          ?= sj
AZ_SSH_KEY        ?= ~/.ssh/id_rsa.pub
AZ_OS_DISK_GB     ?= 32
KNOWN_HOSTS_FILE  ?= ~/.ssh/known_hosts
AZ_SSH_RULE_NAME  ?= AllowSSHInternet
AZ_SSH_RULE_PRIORITY ?= 100
AZ_SSH_PORT       ?= 22
CREATE_SUBNET_NSG ?= 1

# Network Security Group rule to remove (restores previously removed cleanup rule)
NRMS_RULE_NAME    ?= NRMS-Rule-106

# Auto-create a subnet-level NSG (and attach) if none exists (1=yes,0=no)
CREATE_SUBNET_NSG_IF_MISSING ?= 1
# Suffix appended to the subnet name for newly created NSGs
SUBNET_NSG_SUFFIX ?= -nsg

# Verbosity always enabled (commands will be echoed). Override if needed.
VERBOSE ?= 1
Q :=

# Explicit Linux images to avoid accidental Windows selection (which breaks SSH auth)
# x64 image (short alias or URN) and Arm64 image (must be an Arm-capable URN)
AZ_X64_IMAGE ?= Ubuntu2204
AZ_ARM_IMAGE ?= Canonical:0001-com-ubuntu-server-jammy:22_04-lts-arm64:latest

# Directory sync (scp) configuration
SYNC_SRC ?= .
SYNC_DEST ?= ~/mikhail
SYNC_SCP_OPTS ?= -C -q
SYNC_EXCLUDES ?= istio png data

# Helper macro to create a VM idempotently.
# Usage: $(call create_vm,<vm-name>,<image>,<size>)
# Skips if VM exists, creates with SSH auth, ignores transient non-zero exit.
define create_vm
	@echo "Provisioning $(1) ($(3))"
	@if az vm show -g $(AZ_RG) -n $(1) >/dev/null 2>&1; then \
	  echo "Skipping: $(1) already exists"; \
	else \
	  ( az vm create --resource-group $(AZ_RG) --name $(1) --image $(2) --size $(3) \
	      --os-disk-size-gb $(AZ_OS_DISK_GB) --admin-username $(AZ_ADMIN) \
	      --authentication-type ssh --ssh-key-values $(AZ_SSH_KEY) \
	      --public-ip-sku Standard -o table || echo "Ignoring error: az vm create $(1) returned non-zero" ); \
	fi
endef

# ------------------------------ v5 series ----------------------------------
# Intel, AMD, ARM (Ampere) available (8 vCPU, 32GB)
INTEL_V5_VM       ?= perf-intel-d8s-v5
AMD_V5_VM         ?= perf-amd-d8as-v5
ARM_V5_VM         ?= perf-arm-d8ps-v5
INTEL_V5_SIZE     ?= Standard_D8s_v5    # 8 vCPU, 32GB
AMD_V5_SIZE       ?= Standard_D8as_v5   # 8 vCPU, 32GB
ARM_V5_SIZE       ?= Standard_D8ps_v5   # 8 vCPU, 32GB (ARM Ampere)

# ------------------------------ v6 series ----------------------------------
# Intel, AMD, ARM (Ampere) available (8 vCPU, 32GB) – mirror v5 naming
INTEL_V6_VM       ?= perf-intel-d8s-v6
AMD_V6_VM         ?= perf-amd-d8as-v6
ARM_V6_VM         ?= perf-arm-d8ps-v6
INTEL_V6_SIZE     ?= Standard_D8s_v6    # 8 vCPU, 32GB
AMD_V6_SIZE       ?= Standard_D8as_v6   # 8 vCPU, 32GB
ARM_V6_SIZE       ?= Standard_D8ps_v6   # 8 vCPU, 32GB (ARM Ampere)

# Backwards compatibility (legacy single-generation variables -> v5)
INTEL_VM          ?= $(INTEL_V5_VM)
AMD_VM            ?= $(AMD_V5_VM)
ARM_VM            ?= $(ARM_V5_VM)
INTEL_SIZE        ?= $(INTEL_V5_SIZE)
AMD_SIZE          ?= $(AMD_V5_SIZE)
ARM_SIZE          ?= $(ARM_V5_SIZE)

# Convenience groups
AZ_VMS_V5         ?= $(INTEL_V5_VM) $(AMD_V5_VM) $(ARM_V5_VM)
AZ_VMS_V6         ?= $(INTEL_V6_VM) $(AMD_V6_VM) $(ARM_V6_VM)
AZ_VMS            ?= $(AZ_VMS_V6) $(AZ_VMS_V5)

# Internal helper to run a command for each VM (usage: $(call for_each_vm,<command with $(vm)>) )
for_each_vm = $(foreach vm,$(AZ_VMS),$(1);)

.PHONY: azure-rg azure-provision azure-provision-v6 azure-provision-v5 azure-provision-all \
        azure-ips azure-list azure-scp azure-remove-nrms-rule

# Create resource group
azure-rg:
	az group create -n $(AZ_RG) -l $(AZ_LOCATION) -o table

# Provision v5 VMs (Intel, AMD, ARM) via macro
azure-provision-v5: azure-rg
	$(call create_vm,$(INTEL_V5_VM),$(AZ_X64_IMAGE),$(INTEL_V5_SIZE))
	$(call create_vm,$(AMD_V5_VM),$(AZ_X64_IMAGE),$(AMD_V5_SIZE))
	$(call create_vm,$(ARM_V5_VM),$(AZ_ARM_IMAGE),$(ARM_V5_SIZE))

# Provision v6 VMs (Intel, AMD, ARM) via macro
azure-provision-v6: azure-rg
	$(call create_vm,$(INTEL_V6_VM),$(AZ_X64_IMAGE),$(INTEL_V6_SIZE))
	$(call create_vm,$(AMD_V6_VM),$(AZ_X64_IMAGE),$(AMD_V6_SIZE))
	$(call create_vm,$(ARM_V6_VM),$(AZ_ARM_IMAGE),$(ARM_V6_SIZE))

# Provision all (v6 + v5)
azure-provision-all: azure-provision-v6 azure-provision-v5

# Backwards-compatible aggregate target name (now means all generations)
azure-provision: azure-provision-all

# Get public IPs for all VMs
azure-ips:
	@for VM in $(AZ_VMS); do \
	  ip=$$(az vm list-ip-addresses -g $(AZ_RG) -n $$VM --query "[0].virtualMachine.network.publicIpAddresses[0].ipAddress" -o tsv); \
	  echo $$VM $$ip; \
	done

# List all VMs in the resource group with size, power state, and IPs
azure-list:
	az vm list -g $(AZ_RG) -d --query "[].{name:name,size:hardwareProfile.vmSize,state:powerState,public:publicIps,private:privateIps,tags:tags}" -o table

# Remove the NRMS rule from every VM's associated Network Security Group (if present)
azure-remove-nrms-rule:
	@echo "Processing NSGs: remove $(NRMS_RULE_NAME), ensure SSH allow rule, optionally create subnet NSG"; \
	for VM in $(AZ_VMS); do \
	  echo "[VM $$VM] Discovering NIC"; \
	  nic_id=$$(az vm show -g $(AZ_RG) -n $$VM --query 'networkProfile.networkInterfaces[0].id' -o tsv 2>/dev/null); \
	  if [ -z "$$nic_id" ]; then echo "[VM $$VM] No NIC (skip)"; continue; fi; \
	  nic_json=$$(az network nic show --ids $$nic_id -o json 2>/dev/null); \
	  nic_nsg_id=$$(echo "$$nic_json" | jq -r '.networkSecurityGroup.id // empty'); \
	  subnet_id=$$(echo "$$nic_json" | jq -r '.ipConfigurations[0].subnet.id // empty'); \
	  subnet_nsg_id=$$( [ -n "$$subnet_id" ] && az network vnet subnet show --ids $$subnet_id --query 'networkSecurityGroup.id' -o tsv 2>/dev/null || echo "" ); \
	  if [ -n "$$subnet_id" ] && [ -z "$$subnet_nsg_id" ] && [ "$(CREATE_SUBNET_NSG_IF_MISSING)" = "1" ]; then \
	    subnet_rg=$$(echo $$subnet_id | awk -F'/resourceGroups/' '{print $$2}' | awk -F'/providers' '{print $$1}'); \
	    subnet_name=$$(echo $$subnet_id | awk -F'/subnets/' '{print $$2}'); \
	    new_subnet_nsg_name="$$subnet_name$(SUBNET_NSG_SUFFIX)"; \
	    echo "[VM $$VM] Creating subnet NSG $$new_subnet_nsg_name in RG $$subnet_rg"; \
	    az network nsg create -g $$subnet_rg -n $$new_subnet_nsg_name >/dev/null 2>&1 || true; \
	    echo "[VM $$VM] Attaching NSG $$new_subnet_nsg_name to subnet $$subnet_name"; \
	    az network vnet subnet update --ids $$subnet_id --network-security-group $$new_subnet_nsg_name >/dev/null 2>&1 || true; \
	    subnet_nsg_id=$$(az network nsg show -g $$subnet_rg -n $$new_subnet_nsg_name --query id -o tsv 2>/dev/null); \
	  fi; \
	  for nsg_id in $$nic_nsg_id $$subnet_nsg_id; do \
	    [ -z "$$nsg_id" ] && continue; \
	    nsg_name=$$(basename $$nsg_id); \
	    nsg_rg=$$(echo $$nsg_id | awk -F'/resourceGroups/' '{print $$2}' | awk -F'/providers' '{print $$1}'); \
	    [ -z "$$nsg_rg" ] && echo "[VM $$VM] Could not parse RG for NSG $$nsg_name" && continue; \
	    echo "[VM $$VM] NSG $$nsg_name (RG=$$nsg_rg) delete rule $(NRMS_RULE_NAME) if present"; \
	    az network nsg rule delete -g $$nsg_rg --nsg-name $$nsg_name -n $(NRMS_RULE_NAME) >/dev/null 2>&1 || true; \
	    if az network nsg rule show -g $$nsg_rg --nsg-name $$nsg_name -n $(NRMS_RULE_NAME) >/dev/null 2>&1; then \
	      echo "[VM $$VM] [FAIL] Rule still present in $$nsg_name"; \
	    else \
	      echo "[VM $$VM] [OK/GONE] Rule absent in $$nsg_name"; \
	    fi; \
	    if az network nsg rule show -g $$nsg_rg --nsg-name $$nsg_name -n $(AZ_SSH_RULE_NAME) >/dev/null 2>&1; then \
	      echo "[VM $$VM] SSH rule $(AZ_SSH_RULE_NAME) already exists in $$nsg_name"; \
	    else \
	      echo "[VM $$VM] Creating SSH allow rule $(AZ_SSH_RULE_NAME) priority $(AZ_SSH_RULE_PRIORITY) port $(AZ_SSH_PORT)"; \
	      az network nsg rule create -g $$nsg_rg --nsg-name $$nsg_name -n $(AZ_SSH_RULE_NAME) --priority $(AZ_SSH_RULE_PRIORITY) --access Allow --protocol Tcp --direction Inbound --source-address-prefixes '*' --source-port-ranges '*' --destination-address-prefixes '*' --destination-port-ranges $(AZ_SSH_PORT) --description "Allow inbound SSH" >/dev/null 2>&1 || echo "[VM $$VM] [WARN] Failed creating SSH rule in $$nsg_name"; \
	    fi; \
	  done; \
	done

.PHONY: azure-list-subnet-nsgs
azure-list-subnet-nsgs:
	@echo "Listing NIC + Subnet NSGs for VMs: $(AZ_VMS)"; \
	for VM in $(AZ_VMS); do \
	  nic_id=$$(az vm show -g $(AZ_RG) -n $$VM --query 'networkProfile.networkInterfaces[0].id' -o tsv 2>/dev/null); \
	  if [ -z "$$nic_id" ]; then echo "[VM $$VM] No NIC"; continue; fi; \
	  nic_json=$$(az network nic show --ids $$nic_id -o json 2>/dev/null); \
	  nic_nsg_id=$$(echo "$$nic_json" | jq -r '.networkSecurityGroup.id // empty'); \
	  subnet_id=$$(echo "$$nic_json" | jq -r '.ipConfigurations[0].subnet.id // empty'); \
	  subnet_nsg_id=$$( [ -n "$$subnet_id" ] && az network vnet subnet show --ids $$subnet_id --query 'networkSecurityGroup.id' -o tsv 2>/dev/null || echo "" ); \
	  echo "[VM $$VM] NIC NSG: $$nic_nsg_id"; \
	  echo "[VM $$VM] Subnet: $$subnet_id"; \
	  echo "[VM $$VM] Subnet NSG: $$subnet_nsg_id"; \
	done

# Sync directory contents to each VM using tar over SSH (always parallel)
# Exclusions: space-separated glob patterns in SYNC_EXCLUDES (applied via tar --exclude)
azure-scp: azure-list
	@echo "Syncing $(SYNC_SRC) -> $(SYNC_DEST) on all VMs (parallel=always)"
	@pids=""; fail=0; \
	for VM in $(AZ_VMS); do \
	  ip=$$(az vm list-ip-addresses -g $(AZ_RG) -n $$VM --query '[0].virtualMachine.network.publicIpAddresses[0].ipAddress' -o tsv); \
	  if [ -z "$$ip" ]; then echo "[SKIP $$VM] no public IP"; continue; fi; \
	  ( echo "[START $$VM] $$ip"; \
	    TAR_EXCLUDES=""; for pat in $(SYNC_EXCLUDES); do TAR_EXCLUDES="$$TAR_EXCLUDES --exclude=$$pat"; done; \
	    if command -v pigz >/dev/null 2>&1; then COMPRESS_CMD="tar $$TAR_EXCLUDES -I pigz -cf - -C $(SYNC_SRC) ."; else COMPRESS_CMD="tar $$TAR_EXCLUDES -czf - -C $(SYNC_SRC) ."; fi; \
	    eval $$COMPRESS_CMD | ssh -o StrictHostKeyChecking=accept-new $(AZ_ADMIN)@$$ip 'mkdir -p $(SYNC_DEST) && tar -xzf - -C $(SYNC_DEST)' \
	      && echo "[OK $$VM]" || echo "[FAIL $$VM]" \
	  ) 2>&1 | sed -u 's/^/[$$VM] /' & \
	  pids="$$pids $$!"; \
	done; \
	for pid in $$pids; do wait $$pid || fail=1; done; \
	[ $$fail -eq 0 ] || { echo "One or more transfers failed"; exit 1; }

# Fetch data back from each VM into local data/<vm>/ directories (always parallel)
# Configurable variables:
#   REMOTE_DATA_PATH : path on remote host to collect (default: $(SYNC_DEST)/data)
#   LOCAL_DATA_DIR   : base local directory to store results (default: data)
REMOTE_DATA_PATH ?= $(SYNC_DEST)/data
LOCAL_DATA_DIR   ?= data

.PHONY: azure-fetch-data
azure-fetch-data:
	@echo "Fetching remote data ($(REMOTE_DATA_PATH)) from all VMs -> $(LOCAL_DATA_DIR)/<vm> (parallel=always)"
	@pids=""; fail=0; \
	for VM in $(AZ_VMS); do \
	  ip=$$(az vm list-ip-addresses -g $(AZ_RG) -n $$VM --query '[0].virtualMachine.network.publicIpAddresses[0].ipAddress' -o tsv); \
	  if [ -z "$$ip" ]; then echo "[SKIP $$VM] no IP"; continue; fi; \
	  ( echo "[START $$VM] $$ip"; \
	    mkdir -p $(LOCAL_DATA_DIR)/$$VM; \
	    if ssh -o StrictHostKeyChecking=accept-new $(AZ_ADMIN)@$$ip "test -d $(REMOTE_DATA_PATH)"; then \
	      ssh -o StrictHostKeyChecking=accept-new $(AZ_ADMIN)@$$ip "tar -C $(REMOTE_DATA_PATH) -czf - ." | tar -xzf - -C $(LOCAL_DATA_DIR)/$$VM && echo "[OK $$VM]" || echo "[FAIL $$VM]"; \
	    else \
	      echo "[MISS $$VM] remote path $(REMOTE_DATA_PATH) not found"; \
	    fi \
	  ) 2>&1 | sed -u 's/^/[$$VM] /' & \
	  pids="$$pids $$!"; \
	done; \
	for pid in $$pids; do wait $$pid || fail=1; done; \
	[ $$fail -eq 0 ] || { echo "One or more fetch operations failed"; exit 1; }

$(LOCAL_DATA_DIR):
	@mkdir -p $(LOCAL_DATA_DIR)


.fetch.done:
	# git clone https://github.com/istio/istio.git
	touch .fetch.done

.kind-cloud-provider.done:
	# # Without cloud-provider-kind running the background the gateways will never get an IP address and will not get programmed in kind
	# docker run -d --rm --network kind -v /var/run/docker.sock:/var/run/docker.sock --name cloud-provider-kind registry.k8s.io/cloud-provider-kind/cloud-controller-manager:v0.7.0 || true
	touch .kind-cloud-provider.done

.certs.done:
	mkdir -p certs
	touch .certs.done

.root-ca.done: .fetch.done .certs.done
	cd certs && \
	make -f ../istio/tools/certs/Makefile.selfsigned.mk root-ca
	touch .root-ca.done

.cluster1-cacerts.done: .root-ca.done
	cd certs && \
	rm -rf cluster1 && \
	make -f ../istio/tools/certs/Makefile.selfsigned.mk cluster1-cacerts
	touch .cluster1-cacerts.done

.cluster2-cacerts.done: .root-ca.done
	cd certs && \
	rm -rf cluster2 && \
	make -f ../istio/tools/certs/Makefile.selfsigned.mk cluster2-cacerts
	touch .cluster2-cacerts.done

cluster1: .cluster1-cacerts.done .kind-cloud-provider.done
	./istio/samples/kind-lb/setupkind.sh -n $(CLUSTER1) -m ambient -s 100
	kubectl config use-context $(CTX_CLUSTER1)
	kubectl create namespace istio-system
	kubectl create secret generic cacerts -n istio-system \
		--from-file certs/cluster1/ca-cert.pem \
		--from-file certs/cluster1/ca-key.pem \
		--from-file certs/cluster1/root-cert.pem \
		--from-file certs/cluster1/cert-chain.pem

cluster2: .cluster2-cacerts.done .kind-cloud-provider.done
	./istio/samples/kind-lb/setupkind.sh -n $(CLUSTER2) -m ambient -s 101
	kubectl config use-context $(CTX_CLUSTER2)
	kubectl create namespace istio-system
	kubectl create secret generic cacerts -n istio-system \
		--from-file certs/cluster2/ca-cert.pem \
		--from-file certs/cluster2/ca-key.pem \
		--from-file certs/cluster2/root-cert.pem \
		--from-file certs/cluster2/cert-chain.pem

install-istio1: yaml/cluster1.yaml
	kubectl config use-context $(CTX_CLUSTER1)
	kubectl label namespace istio-system topology.istio.io/network=network1
	istioctl install -y -f yaml/cluster1.yaml
	istioctl admin log --level krt:debug,kube:debug,controllers:debug

install-ew1: .fetch.done
	kubectl config use-context $(CTX_CLUSTER1)
	kubectl get crd gateways.gateway.networking.k8s.io || { kubectl kustomize "github.com/kubernetes-sigs/gateway-api/config/crd?ref=v1.3.0" | kubectl apply -f -; }
	istio/samples/multicluster/gen-eastwest-gateway.sh --network network1 --ambient | kubectl apply -f -

install-istio2: yaml/cluster2.yaml
	kubectl config use-context $(CTX_CLUSTER2)
	kubectl label namespace istio-system topology.istio.io/network=network2
	istioctl install -y -f yaml/cluster2.yaml
	# istioctl admin log --level krt:debug,kube:debug,controllers:debug

install-ew2: .fetch.done
	kubectl config use-context $(CTX_CLUSTER2)
	kubectl get crd gateways.gateway.networking.k8s.io || { kubectl kustomize "github.com/kubernetes-sigs/gateway-api/config/crd?ref=v1.3.0" | kubectl apply -f -; }
	istio/samples/multicluster/gen-eastwest-gateway.sh --network network2 --ambient | kubectl apply -f -

connect-clusters:
	# istioctl does not correctly figure out the API server address in kind so we have to explicitly provide it
	# We inspec the controlplane node containers and use their IP addresses on the kind network and hardcode port 6443
	# Port can be figured out if you describe k8s API server pod, but given that it's a command line flag it's unlikely
	# to change that often.
	istioctl create-remote-secret --server=https://$(shell docker inspect $(CLUSTER1)-control-plane | jq -r .[].NetworkSettings.Networks.kind.IPAddress):6443 --context=$(CTX_CLUSTER1) --name=$(CLUSTER1) | kubectl apply -f - --context=$(CTX_CLUSTER2)
	istioctl create-remote-secret --server=https://$(shell docker inspect $(CLUSTER2)-control-plane | jq -r .[].NetworkSettings.Networks.kind.IPAddress):6443 --context=$(CTX_CLUSTER2) --name=$(CLUSTER2) | kubectl apply -f - --context=$(CTX_CLUSTER1)

clean:
	kind delete cluster --name $(CLUSTER1)
	kind delete cluster --name $(CLUSTER2)

setup: cluster1 cluster2 install-istio1 install-istio2 install-ew1 install-ew2 connect-clusters

deploy:
	kubectl config use-context $(CTX_CLUSTER1)
	kubectl label namespace default istio.io/dataplane-mode=ambient
	kubectl apply -f yaml/iperf1.yaml
	kubectl apply -f yaml/fortio1.yaml
	kubectl apply -f yaml/netperf1.yaml
	kubectl config use-context $(CTX_CLUSTER2)
	kubectl label namespace default istio.io/dataplane-mode=ambient
	kubectl apply -f yaml/iperf2.yaml
	kubectl apply -f yaml/fortio2.yaml
	kubectl apply -f yaml/netperf2.yaml


IPERF_CLIENT ?= $(shell kubectl --context $(CTX_CLUSTER1) get pods -l app=iperf-client -o jsonpath='{.items[0].metadata.name}')
IPERF_ARGS ?= --no-delay -P $* -J
FORTIO_CLIENT ?= $(shell kubectl --context $(CTX_CLUSTER1) get pods -l app=fortio-client -o jsonpath='{.items[0].metadata.name}')
FORTIO_ARGS ?= -c 4 -t 10s -uniform -nocatchup -qps 0
NETPERF_CLIENT ?= $(shell kubectl --context $(CTX_CLUSTER1) get pods -l app=netperf-client -o jsonpath='{.items[0].metadata.name}')
NETPERF_ARGS ?= -P 0 -j -p 12865 -t $* -- -D -P ,35000 -k P50_LATENCY,P90_LATENCY,P95_LATENCY,P99_LATENCY

data/iperf-local.%.json:
	kubectl --context $(CTX_CLUSTER1) exec -it $(IPERF_CLIENT)   -- iperf3 -c iperf-local  $(IPERF_ARGS) | jq -r '.end.sum_sent' > $@

data/iperf-global.%.json:
	kubectl --context $(CTX_CLUSTER1) exec -it $(IPERF_CLIENT)   -- iperf3 -c iperf-global $(IPERF_ARGS) | jq -r '.end.sum_sent' > $@

# fortio-local:
# 	kubectl --context $(CTX_CLUSTER1) exec -it $(FORTIO_CLIENT)  -- fortio load $(FORTIO_ARGS) tcp://fortio-local:8078
#
# fortio-global:
# 	kubectl --context $(CTX_CLUSTER1) exec -it $(FORTIO_CLIENT)  -- fortio load $(FORTIO_ARGS) tcp://fortio-global:8078

data/netperf-local.%:
	kubectl --context $(CTX_CLUSTER1) exec -it $(NETPERF_CLIENT) --  netperf -H netperf-local  $(NETPERF_ARGS) | tee $@

data/netperf-global.%:
	kubectl --context $(CTX_CLUSTER1) exec -it $(NETPERF_CLIENT) --  netperf -H netperf-global $(NETPERF_ARGS) | tee $@


run-throughput:
	$(MAKE) data/iperf-local.1.json
	$(MAKE) data/iperf-local.2.json
	$(MAKE) data/iperf-local.4.json
	$(MAKE) data/iperf-local.8.json
	$(MAKE) data/iperf-local.16.json
	$(MAKE) data/iperf-global.1.json
	$(MAKE) data/iperf-global.2.json
	$(MAKE) data/iperf-global.4.json
	$(MAKE) data/iperf-global.8.json
	$(MAKE) data/iperf-global.16.json

run-latency:
	$(MAKE) data/netperf-local.TCP_RR
	$(MAKE) data/netperf-local.TCP_RR
	$(MAKE) data/netperf-local.TCP_CRR
	$(MAKE) data/netperf-global.TCP_RR
	$(MAKE) data/netperf-global.TCP_RR
	$(MAKE) data/netperf-global.TCP_CRR

data: run-throughput run-latency

png/crr_latency_bar.png: scripts/plot_crr.py
	python scripts/plot_crr.py

png/rr_latency_bar.png: scripts/plot_rr.py
	python scripts/plot_rr.py

png/iperf_throughput.png: scripts/plot_benchmarks.py
	python scripts/plot_benchmarks.py

png: png/iperf_throughput.png png/rr_latency_bar.png png/crr_latency_bar.png

