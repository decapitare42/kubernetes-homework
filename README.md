# Multi-component cloud native application – Kubernetes homework (DWP2KZ)

Two-tier web application: **Nginx frontend → Python (Flask) backend**, a **load generator** built from the same image, **Horizontal Pod Autoscaling**, and a **Helm chart** with a one-command deployment script.

| Setting | Value |
|---|---|
| Namespace | `dwp2kz` |
| Helm chart / release | `DWP2KZHW` / `webapp` |
| Python image | `docker.io/decapitare42/python-homework` (tags `1.0`, `2.0`) |
| RandomPort-1 (python-backend ClusterIP port) | `24281` |
| RandomPort-2 (nginx-frontend NodePort) | `30410` |
| Cluster | course cluster, 1 control-plane + 4 workers, Kubernetes v1.30.14, metrics-server installed |

All results below were produced on the course cluster on 2026-12-12. Raw terminal outputs are in [`docs/outputs/`](docs/outputs/), screenshots in [`docs/screenshots/`](docs/screenshots/).

---

## 1. Application overview

| Component | Kind | Image | Purpose |
|---|---|---|---|
| `nginx-frontend` | Deployment (1 replica) + NodePort Service | official `nginx:1.27-alpine` | Serves the HTML page, reverse-proxies `/api/*` and `/health` to the backend |
| `python-backend` | Deployment (2–5 replicas, HPA) + ClusterIP Service | `python-homework` (`APP_MODE=server`) | Flask API: `/api/message`, `/api/info`, `/api/compute`, `/health` |
| `python-load-generator` | Deployment (1 replica) | **same** `python-homework` image (`APP_MODE=load-generator`) | Sends batches of `/api/compute` requests to the backend Service |
| `nginx-config` | ConfigMap | – | `nginx.conf` + `index.html` (no image rebuild needed to change them) |
| `load-generator-config` | ConfigMap | – | `BACKEND_URL`, `REQUEST_INTERVAL`, `COMPUTE_DURATION`, `CONCURRENT_REQUESTS` |
| `python-hpa` | HorizontalPodAutoscaler (`autoscaling/v2`) | – | Scales `python-backend` between 2 and 5 at 50 % average CPU |

Backend endpoints:

| Endpoint | Response |
|---|---|
| `/api/message` | `{"message": "Hello from Python!", "application": "Kubernetes homework"}` |
| `/api/info` | `{"hostname": "<pod name>", "version": "1.0"}`; the hostname is read from the container at runtime |
| `/api/compute?seconds=N` | Counts prime numbers for N seconds (default 5, **capped at 15**); returns `hostname`, `execution_time`, `calculation`, `result` |
| `/health` | HTTP 200 `{"status": "ok"}`; used by the readiness and liveness probes |

The server runs under **gunicorn** (2 workers × 4 threads), so `/health` keeps answering while long `/api/compute` calls are running. Otherwise the liveness probe could restart busy Pods during the load test. No backend Pod restarted during any experiment (`RESTARTS 0` in all outputs).

## 2. Architecture

```
            Browser / curl
                  │  http://<NODE-IP>:30410   (NodePort, RandomPort-2)
                  ▼
   ┌──────────────────────────────┐      ┌──────────────────┐
   │ nginx-frontend  (1 replica)  │◄─────│ ConfigMap        │
   │ Service: NodePort 80→80      │      │ nginx-config     │
   └──────────────┬───────────────┘      │ nginx.conf, html │
                  │ http://python-backend:24281   (Service DNS)
                  ▼
   ┌──────────────────────────────┐      ┌──────────────────┐
   │ python-backend (2–5 replicas)│◄─────│ HPA python-hpa   │
   │ Service: ClusterIP 24281→5000│      │ CPU target 50 %  │
   └──────────────▲───────────────┘      └──────────────────┘
                  │ http://python-backend:24281/api/compute
   ┌──────────────┴───────────────┐      ┌──────────────────────┐
   │ python-load-generator (1)    │◄─────│ ConfigMap            │
   │ same image, APP_MODE=load-gen│      │ load-generator-config│
   └──────────────────────────────┘      └──────────────────────┘
          all objects in namespace  dwp2kz
```

The load generator talks to the backend **Service** directly (not through Nginx and not to Pod IPs), so kube-proxy spreads its requests across all backend replicas. The load-generator log confirms this: one batch was served by four different Pods (`backends={'…mkjtk': 4, '…65drl': 3, '…znrxr': 2, '…qpdks': 1}`, see [`14-configmap-change.txt`](docs/outputs/14-configmap-change.txt)).

**Access in this environment:** the cluster is reached through a jump host (`ssh kube@130.127.132.222`). The NodePort is open on the cluster nodes (e.g. `http://10.254.0.88:30410`). From a laptop the page was opened through an SSH tunnel: `ssh -N -L 8080:10.254.0.88:30410 kube@130.127.132.222`, then `http://localhost:8080`.

## Repository layout

```
kubernetes-homework/
├── python-app/          app.py, Dockerfile, requirements.txt  (one image, two modes)
├── nginx/               nginx.conf, index.html                (source of the nginx ConfigMap)
├── k8s/                 plain Kubernetes manifests (incl. python-hpa.yaml)
│   └── experiments/     load-low / load-medium / load-high ConfigMaps
├── helm/webapp/         Helm chart DWP2KZHW (Chart.yaml, values*.yaml, templates/, files/, README.md)
├── deploy.sh            install-or-upgrade with Helm
├── configure.sh         sets Neptun code, ports and image name in all files
├── README.txt           answers to the theory questions
└── docs/
    ├── outputs/         terminal outputs of every experiment
    └── screenshots/     screenshots
```

## 3. Docker image creation

```bash
cd python-app
docker build -t docker.io/decapitare42/python-homework:1.0 --build-arg APP_VERSION=1.0 .
docker push docker.io/decapitare42/python-homework:1.0

# local test
docker run --rm -d -p 5000:5000 --name pytest docker.io/decapitare42/python-homework:1.0
sleep 4; curl localhost:5000/api/info; docker stop pytest
```

The Dockerfile uses the official `python:3.12-slim` image, installs `requirements.txt` (Flask, gunicorn, requests), copies `app.py`, exposes port 5000 and runs as a non-root user. `APP_MODE` (default `server`) selects the mode; there is only **one** image. The `2.0` tag was built the same way after changing the message in `app.py` (section 8).

## 4. Kubernetes deployment (plain manifests)

Prerequisite: metrics-server (`kubectl top nodes` must work).

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/
kubectl get all,hpa,cm -n dwp2kz

# after editing nginx/index.html or nginx/nginx.conf, regenerate the ConfigMap:
kubectl create configmap nginx-config -n dwp2kz --from-file=nginx/ \
  --dry-run=client -o yaml | kubectl apply -f -
```

**Result** ([`00-plain-manifests-apply.txt`](docs/outputs/00-plain-manifests-apply.txt)): all objects were created, every Pod became `1/1 Running`, and `/api/info` answered from three different backend Pods. With the initial load-generator settings the HPA had already scaled the backend to 5 replicas (`cpu: 224%/50%`).

Before switching to Helm the namespace was deleted (`kubectl delete namespace dwp2kz`), because Helm does not adopt objects it did not create.

## 5. Load generation

`APP_MODE=load-generator` runs an endless loop:
1. Submit `CONCURRENT_REQUESTS` parallel requests (`ThreadPoolExecutor` + `requests`) to `BACKEND_URL/api/compute?seconds=COMPUTE_DURATION`.
2. Wait for the whole batch and log every result (backend hostname, execution time) and every error.
3. Sleep `REQUEST_INTERVAL` seconds, then repeat.

Connection errors are logged and the loop continues, so the Pod never needs manual intervention.

| Variable (ConfigMap key) | Helm value | Initial | Meaning |
|---|---|---|---|
| `BACKEND_URL` | `loadGenerator.config.backendUrl` | `http://python-backend:24281` | Service URL (built from the Service name and port if empty) |
| `REQUEST_INTERVAL` | `loadGenerator.config.requestInterval` | `1` | Seconds between batches |
| `COMPUTE_DURATION` | `loadGenerator.config.computeDuration` | `5` | Seconds of CPU work per request (max 15) |
| `CONCURRENT_REQUESTS` | `loadGenerator.config.concurrentRequests` | `3` | Parallel requests per batch |

Experiments (Helm override files `helm/webapp/values-*-load.yaml`, plain equivalents in `k8s/experiments/`):

| Experiment | Interval | Duration | Concurrency | Measured result |
|---|---|---|---|---|
| Low (`values-low-load.yaml`) | 10 s | 1 s | 1 | 10–34 % CPU, **2 replicas** |
| Initial (`values.yaml`) | 1 s | 5 s | 3 | ~220 % CPU, 5 replicas |
| High (`values-high-load.yaml`) | 1 s | 10 s | 10 | 335–468 % CPU, **5 replicas**, every backend Pod near its 500m limit |
| Stop (`values-no-load.yaml`) | – | – | load generator scaled to 0 | – |

The first "low" setting (5 s / 1 s / 2) was still too much for this cluster. It produced ~33 % average CPU on 5 Pods, so the HPA could only have gone down to `ceil(5 × 33 / 50) = 4` replicas. It was lowered to 10 s / 1 s / 1 to demonstrate the minimum of 2 replicas.

```bash
# Helm: a checksum of the ConfigMap is on the Pod template, so the load generator restarts automatically
./deploy.sh -f helm/webapp/values-high-load.yaml

# plain manifests: env vars from a ConfigMap are read only at container start
kubectl apply -f k8s/experiments/load-high.yaml
kubectl rollout restart deployment/python-load-generator -n dwp2kz
```

## 6. Resource management

| Component | CPU request | CPU limit | Memory request | Memory limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

Measured with `kubectl top pods -n dwp2kz` during the high-load experiment ([`09-high-load-5-replicas.txt`](docs/outputs/09-high-load-5-replicas.txt)):

| Pod | CPU | Memory |
|---|---|---|
| 5 × python-backend | 430m – 464m each | 58Mi each |
| nginx-frontend | 1m | 4Mi |
| python-load-generator | 4m | 33Mi |

- **Request vs. limit.** The request is the guaranteed, reserved amount: the scheduler places a Pod only on a node with that much unreserved capacity, and it is the basis of HPA utilization. The limit is the hard ceiling.
- **CPU above the limit.** CPU is compressible. The container is **throttled** by the CFS quota, not killed. The backend Pods above sit just under 500m even though the load would use more.
- **Memory above the limit.** Memory is not compressible. The container is **OOMKilled** (exit code 137) and restarted. The backend uses only 58Mi of its 256Mi limit.
- **Why requests matter for HPA.** `utilization = usage / request`. With a 100m request, 450m of usage means 450 %.
- **Most CPU under high load.** The **python-backend** Pods use it, as the table shows. The load generator only waits for HTTP responses.

Detailed answers: [`README.txt`](README.txt).

## 7. HPA

`k8s/python-hpa.yaml` and `helm/webapp/templates/python-hpa.yaml` define the HPA: `autoscaling/v2`, target `python-backend`, min 2, max 5, `Resource cpu Utilization 50`.

`desiredReplicas = ceil(currentReplicas × currentUtilization / 50 %)`, clamped to [2, 5]. Scale-up is immediate; scale-down waits for the default **5-minute stabilization window**.

**Experiment B – scale up (2 → 5, never above 5).** High load was applied with `./deploy.sh -f helm/webapp/values-high-load.yaml`:

| HPA age | TARGETS | REPLICAS |
|---|---|---|
| 20m | 27 % / 50 % | 2 |
| 20m | 99 % / 50 % | 2 |
| 20m | 289 % / 50 % | **4** |
| 21m | 455 % / 50 % | **5** |
| 21m – 23m | 360 – 463 % / 50 % | 5 (the formula would ask for ~45, capped at **maxReplicas 5**) |

Screenshots: [`11-hpa-scale-up-high-load.png`](docs/screenshots/11-hpa-scale-up-high-load.png), [`12-hpa-high-load-capped-at-5.png`](docs/screenshots/12-hpa-high-load-capped-at-5.png), [`13-high-load-top-5-replicas.png`](docs/screenshots/13-high-load-top-5-replicas.png).

**Experiments A + C – low load, scale down to the minimum.** The low-load values were applied while 5 replicas were running:

| HPA age | TARGETS | REPLICAS |
|---|---|---|
| 11m – 12m | 54 % → 10 % | 5 |
| 12m – 16m | 6 – 18 % | 5 (stabilization window) |
| 17m | 15 % | **3** |
| 17m – 18m | 20 – 33 % | **2**, and it stays there |

`kubectl describe hpa python-hpa` events ([`07-low-load-2-replicas.txt`](docs/outputs/07-low-load-2-replicas.txt)):
```
New size: 4; reason: cpu resource utilization (percentage of request) above target
New size: 5; reason: cpu resource utilization (percentage of request) above target
New size: 3; reason: All metrics below target
New size: 2; reason: All metrics below target
```
The `FailedGetResourceMetric` warnings in the same output come from the first minute after installation, before metrics-server had sampled the new Pods. This is expected.

Screenshots: [`07-hpa-watch-low-load-part1.png`](docs/screenshots/07-hpa-watch-low-load-part1.png), [`08-hpa-watch-lower-load.png`](docs/screenshots/08-hpa-watch-lower-load.png), [`09-hpa-scale-down-to-2.png`](docs/screenshots/09-hpa-scale-down-to-2.png), [`10-hpa-describe-low-load-2-replicas.png`](docs/screenshots/10-hpa-describe-low-load-2-replicas.png).

**Observation – `helm upgrade` vs. HPA.** Every `helm upgrade` writes `replicas: 2` from `values.yaml` back into the Deployment, so the replica count briefly dropped to 2. The HPA restored its own value within ~15 s (e.g. `REPLICAS 5 → 2 → 4 → 5` in [`07-hpa-watch-low-load-part1.png`](docs/screenshots/07-hpa-watch-low-load-part1.png)). This is Helm's three-way merge, not a scaling decision of the HPA.

## 8. Fault tolerance and updates

**Python Pod deleted** ([`10-delete-python-pod.txt`](docs/outputs/10-delete-python-pod.txt)): `python-backend-…-25hqk` was deleted while 5 replicas were running. The ReplicaSet created `python-backend-…-nbwrn`, which was Running after 21 s. `curl $URL/api/info` answered during the whole time from the remaining Pods, and the HPA stayed at **5** replicas.

**Nginx Pod deleted** ([`11-delete-nginx-pod.txt`](docs/outputs/11-delete-nginx-pod.txt)): `nginx-frontend-…-vgd94` was deleted. The replacement `…-97mgc` was Ready after 4 s and served the HTML page again.

Screenshots: [`14-delete-python-pod.png`](docs/screenshots/14-delete-python-pod.png), [`15-delete-python-and-nginx-pod.png`](docs/screenshots/15-delete-python-and-nginx-pod.png).

**8.1 Nginx HTML update** ([`12-html-update.txt`](docs/outputs/12-html-update.txt)): `version 1 page` was changed to `version 2 page` in `index.html`, and `./deploy.sh` was run. The checksum annotation rolled the Nginx Pod automatically, and the new page was served without rebuilding any image. Screenshot: [`17-html-update-browser-version2.png`](docs/screenshots/17-html-update-browser-version2.png).

**8.2 Python image 2.0 – rolling update** ([`13-rolling-update-2.0.txt`](docs/outputs/13-rolling-update-2.0.txt)): `MESSAGE` was changed to `"Hello from Python v2!"`, the image was built and pushed as `:2.0`, `python.image.tag` was set to `"2.0"`, and `./deploy.sh` was run. The Deployment events show the step-by-step replacement (`maxSurge: 1`, `maxUnavailable: 0`):
```
Scaled up replica set python-backend-6ff8c57cf9 to 1
Scaled up replica set python-backend-6ff8c57cf9 to 2 from 1
Scaled down replica set python-backend-6f4769c756 to 2 from 3
...
Scaled down replica set python-backend-6f4769c756 to 0 from 1
```
Result: the old ReplicaSet is at 0 and the new one at 5/5, and the API returns `"Hello from Python v2!"` with `"version":"2.0"`. Screenshots: [`18-image-2.0-build-push.png`](docs/screenshots/18-image-2.0-build-push.png), [`19-rolling-update-2.0.png`](docs/screenshots/19-rolling-update-2.0.png).

**8.3 Load-generator ConfigMap update** ([`14-configmap-change.txt`](docs/outputs/14-configmap-change.txt)): `kubectl patch configmap load-generator-config` set `CONCURRENT_REQUESTS=6` and `REQUEST_INTERVAL=2`. The running container still showed the old values (`10`, `1`). After `kubectl rollout restart deployment/python-load-generator` it showed the new ones (`6`, `2`). The backend stayed at 420 % CPU and 5 replicas. Screenshots: [`20-configmap-change-part1.png`](docs/screenshots/20-configmap-change-part1.png), [`21-configmap-change-effect.png`](docs/screenshots/21-configmap-change-effect.png).

`values.yaml` in this repository contains the **initial** values required by the assignment (`tag: "1.0"`, `requestInterval: 1`). The experiments changed them temporarily (to `2.0` and `3`).

## 9. Helm

Chart: `helm/webapp` (name `DWP2KZHW`, release `webapp`). All settings are in `values.yaml`; the templates contain no hard-coded values. The namespace is **not** a chart resource; it is created by `--create-namespace`.

```bash
helm lint ./helm/webapp                                  # A. validate
helm template webapp ./helm/webapp --namespace dwp2kz    # B. render
./deploy.sh                                              # C. install (first run) / upgrade (later runs)
helm list -n dwp2kz                                      # D. inspect
helm status webapp -n dwp2kz
helm get values webapp -n dwp2kz --all
#  E. edit values.yaml, then
./deploy.sh
helm uninstall webapp -n dwp2kz                          # F. uninstall
./deploy.sh                                              # install again
```

`deploy.sh` does the following:
- checks for `helm` (and `kubectl`) and lints the chart,
- checks that the NodePort is not used by another namespace (the cluster is shared),
- runs `helm install --create-namespace` if the release does not exist, otherwise `helm upgrade --reset-values`,
- waits for the rollout (`--wait`) and prints `helm status`, `helm list` and `kubectl get all,hpa,configmap`.

Extra arguments are passed to Helm (`-f file.yaml`, `--set key=value`).

`--reset-values` was added during testing. Without it, `helm upgrade` with no new value flags reuses the values of the previous run. A `values.yaml` edit would then be overridden by an earlier `-f values-high-load.yaml`. With it, `values.yaml` plus the flags of the current run are the single source of truth.

| Step | Result | Evidence |
|---|---|---|
| A. lint | `1 chart(s) linted, 0 chart(s) failed` (only `[INFO] icon is recommended`) | [`01-helm-lint.txt`](docs/outputs/01-helm-lint.txt) |
| B. template | 8 resources, 364 lines of YAML | `helm template …` |
| C. install | `not found -> installing`, REVISION 1, all Pods Running | [`03-helm-install.txt`](docs/outputs/03-helm-install.txt) |
| D. inspect | `helm list/status/get values` show `DWP2KZHW-0.1.0`, `deployed`, computed values | [`04-helm-inspect.txt`](docs/outputs/04-helm-inspect.txt) |
| E. upgrade | `requestInterval: 1 → 3` in `values.yaml`, then `./deploy.sh` gave REVISION 7. The running load generator has `REQUEST_INTERVAL=3`; Helm also reverted the manual `kubectl patch` of section 8.3 | [`15-helm-upgrade-values.txt`](docs/outputs/15-helm-upgrade-values.txt), [`22-helm-upgrade-values.png`](docs/screenshots/22-helm-upgrade-values.png) |
| F. uninstall | release removed, `helm list` empty; only `kube-root-ca.crt` remained; namespace still `Active` | [`16-helm-uninstall.txt`](docs/outputs/16-helm-uninstall.txt), [`23-helm-uninstall.png`](docs/screenshots/23-helm-uninstall.png) |
| Reinstall | same `./deploy.sh` gave `not found -> installing`, REVISION 1 | [`17-helm-reinstall.txt`](docs/outputs/17-helm-reinstall.txt), [`24-helm-uninstall-and-reinstall.png`](docs/screenshots/24-helm-uninstall-and-reinstall.png) |

**Uninstall:** it removes every object the release created: the three Deployments (with their ReplicaSets and Pods), both Services, both ConfigMaps, the HPA, and Helm's release secrets. The **namespace is kept**, because `--create-namespace` created it and it is not part of the release. `kube-root-ca.crt` is created by Kubernetes in every namespace. Delete the namespace with `kubectl delete namespace dwp2kz` if needed.

## 10. Test results

| # | Test | Result | Evidence |
|---|---|---|---|
| 1 | Access the frontend | HTML page served, buttons work | [`01-frontend-compute.png`](docs/screenshots/01-frontend-compute.png) |
| 2 | `/api/message` | `{"application":"Kubernetes homework","message":"Hello from Python!"}` | [`05-basic-tests.txt`](docs/outputs/05-basic-tests.txt) |
| 3 | `/api/info` repeatedly | 5 different hostnames in 10 calls | [`05-basic-tests-curl.png`](docs/screenshots/05-basic-tests-curl.png) |
| 4 | `/api/compute` | `seconds=10` → `execution_time 10.06`; `seconds=100` → capped at `15.0` | [`05-basic-tests.txt`](docs/outputs/05-basic-tests.txt) |
| 5 | Backend replicas | ≥ 2 Pods, spread over 4 nodes | [`05-basic-tests.txt`](docs/outputs/05-basic-tests.txt) |
| 6 | Resource metrics | `kubectl top pods/nodes` work | [`06-top-and-hpa-default-load.png`](docs/screenshots/06-top-and-hpa-default-load.png) |
| 7 | Increase load | backend CPU 430–464m per Pod (limit 500m) | [`13-high-load-top-5-replicas.png`](docs/screenshots/13-high-load-top-5-replicas.png) |
| 8 | HPA scale up | 2 → 4 → 5, stays at 5 at 450 % | [`11-…`](docs/screenshots/11-hpa-scale-up-high-load.png), [`12-…`](docs/screenshots/12-hpa-high-load-capped-at-5.png) |
| 9 | Reduce load | 5 → 3 → 2 after the stabilization window | [`09-hpa-scale-down-to-2.png`](docs/screenshots/09-hpa-scale-down-to-2.png) |
| 10 | Delete a Python Pod | replacement in 21 s, service uninterrupted, HPA stays at 5 | [`14-delete-python-pod.png`](docs/screenshots/14-delete-python-pod.png) |
| 11 | Delete the Nginx Pod | replacement Ready in 4 s | [`15-delete-python-and-nginx-pod.png`](docs/screenshots/15-delete-python-and-nginx-pod.png) |
| 12 | Change a ConfigMap | HTML v2 served; load-generator env updated after restart | [`17-…`](docs/screenshots/17-html-update-browser-version2.png), [`20-…`](docs/screenshots/20-configmap-change-part1.png) |
| 13 | Upgrade Python image | rolling update 1.0 → 2.0, no downtime | [`19-rolling-update-2.0.png`](docs/screenshots/19-rolling-update-2.0.png) |
| 14 | Deploy using Helm | all 8 resources installed | [`03-helm-install.txt`](docs/outputs/03-helm-install.txt) |
| 15 | Upgrade using Helm | REVISION 7, new value in the running Pod | [`22-helm-upgrade-values.png`](docs/screenshots/22-helm-upgrade-values.png) |
| 16 | Uninstall using Helm | release removed, namespace kept, reinstall works | [`24-helm-uninstall-and-reinstall.png`](docs/screenshots/24-helm-uninstall-and-reinstall.png) |

After testing, the load generator was scaled to 0 (`./deploy.sh -f helm/webapp/values-no-load.yaml`) so that the shared cluster is not loaded ([`25-final-no-load.png`](docs/screenshots/25-final-no-load.png)).

All screenshots:

| | |
|---|---|
| Frontend | ![frontend](docs/screenshots/01-frontend-compute.png) |
| Different backend hostnames | ![hostnames](docs/screenshots/05-basic-tests-curl.png) |
| CPU under high load, 5 replicas | ![top](docs/screenshots/13-high-load-top-5-replicas.png) |
| HPA scale up 2 → 5 | ![scale up](docs/screenshots/11-hpa-scale-up-high-load.png) |
| HPA scale down 5 → 2 | ![scale down](docs/screenshots/09-hpa-scale-down-to-2.png) |
| Rolling update 2.0 | ![rolling](docs/screenshots/19-rolling-update-2.0.png) |
| Helm upgrade | ![helm upgrade](docs/screenshots/22-helm-upgrade-values.png) |
| Helm uninstall + reinstall | ![helm](docs/screenshots/24-helm-uninstall-and-reinstall.png) |
