# Helm chart – DWP2KZHW

Deploys the complete homework application into the release namespace:

| Template | Resource |
|---|---|
| `python-deployment.yaml` | Deployment `python-backend` (`APP_MODE=server`) |
| `python-service.yaml` | ClusterIP Service `python-backend` (`python.service.port` → 5000) |
| `python-hpa.yaml` | HPA `python-hpa` (`autoscaling/v2`, CPU) |
| `nginx-configmap.yaml` | ConfigMap `nginx-config` (from `files/nginx.conf` – templated backend address – and `files/index.html`) |
| `nginx-deployment.yaml` | Deployment `nginx-frontend` |
| `nginx-service.yaml` | NodePort Service `nginx-frontend` |
| `load-generator-configmap.yaml` | ConfigMap `load-generator-config` |
| `load-generator-deployment.yaml` | Deployment `python-load-generator` (same image, `APP_MODE=load-generator`, `envFrom`) |

Both Deployments that read ConfigMaps carry a `checksum/config` annotation, so `helm upgrade` restarts them automatically when their configuration changes.

## Usage

```bash
helm lint .
helm template webapp . --namespace dwp2kz
helm upgrade --install webapp . --namespace dwp2kz --create-namespace   # or ../../deploy.sh
helm uninstall webapp -n dwp2kz
```

## Values

| Key | Default |
|---|---|
| `python.image.repository` / `.tag` / `.pullPolicy` | `python-homework` / `"1.0"` / `IfNotPresent` |
| `python.replicas` | `2` |
| `python.service.name` / `.type` / `.port` | `python-backend` / `ClusterIP` / `24281` |
| `python.resources` | requests 100m / 128Mi, limits 500m / 256Mi |
| `hpa.enabled` / `.minReplicas` / `.maxReplicas` / `.targetCPUUtilizationPercentage` | `true` / `2` / `5` / `50` |
| `nginx.image.repository` / `.tag` | `nginx` / `1.27-alpine` |
| `nginx.replicas` | `1` |
| `nginx.service.type` / `.port` / `.nodePort` | `NodePort` / `80` / `30410` |
| `nginx.resources` | requests 50m / 64Mi, limits 250m / 128Mi |
| `loadGenerator.enabled` / `.replicas` | `true` / `1` |
| `loadGenerator.resources` | requests 50m / 64Mi, limits 200m / 128Mi |
| `loadGenerator.config.backendUrl` | `""` → `http://<python.service.name>:<python.service.port>` |
| `loadGenerator.config.requestInterval` / `.computeDuration` / `.concurrentRequests` | `1` / `5` / `3` |

Experiment overrides: `values-low-load.yaml`, `values-medium-load.yaml`, `values-high-load.yaml`, `values-no-load.yaml` (`-f <file>`).

`files/index.html` and `files/nginx.conf` are the chart's copies of `../../nginx/` (Helm cannot read files outside the chart directory). When you change the page, update both: `cp ../../nginx/index.html files/`.
