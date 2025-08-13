CLUSTER1 ?= "cluster1"
CLUSTER2 ?= "cluster2"
CTX_CLUSTER1 ?= "kind-cluster1"
CTX_CLUSTER2 ?= "kind-cluster2"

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
	# kind create cluster --name $(CLUSTER1) 
	kubectl config use-context $(CTX_CLUSTER1)
	kubectl create namespace istio-system
	kubectl create secret generic cacerts -n istio-system \
		--from-file certs/cluster1/ca-cert.pem \
		--from-file certs/cluster1/ca-key.pem \
		--from-file certs/cluster1/root-cert.pem \
		--from-file certs/cluster1/cert-chain.pem

cluster2: .cluster2-cacerts.done .kind-cloud-provider.done
	# kind create cluster --name $(CLUSTER2) 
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

setup: .prepare.done cluster1 cluster2 install-istio1 install-istio2 install-ew1 install-ew2 connect-clusters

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
