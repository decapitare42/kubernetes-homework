# Helm-chart – DWP2KZHW

Ez a chart a házi feladat teljes alkalmazását telepíti a release névterébe.

| Sablon | Erőforrás |
|---|---|
| `python-deployment.yaml` | `python-backend` Deployment |
| `python-service.yaml` | `python-backend` ClusterIP Service |
| `python-hpa.yaml` | `python-hpa` HPA |
| `nginx-configmap.yaml` | `nginx-config` ConfigMap (a `files/` mappából) |
| `nginx-deployment.yaml` | `nginx-frontend` Deployment |
| `nginx-service.yaml` | `nginx-frontend` NodePort Service |
| `load-generator-configmap.yaml` | `load-generator-config` ConfigMap |
| `load-generator-deployment.yaml` | `python-load-generator` Deployment |

Minden beállítás a `values.yaml`-ban van, a sablonokban nincs beégetett érték. Ha egy ConfigMap tartalma megváltozik, a hozzá tartozó Deployment a frissítéskor magától újraindul.

## Használat

```bash
helm lint .
helm template webapp . --namespace dwp2kz
helm upgrade --install webapp . --namespace dwp2kz --create-namespace   # vagy: ../../deploy.sh
helm uninstall webapp -n dwp2kz
```

## Fontosabb értékek

| Kulcs | Alapérték |
|---|---|
| `python.image.repository` / `tag` | `docker.io/decapitare42/python-homework` / `"1.0"` |
| `python.replicas` | `2` |
| `python.service.port` | `24281` |
| `python.resources` | kérés: 100m / 128Mi, korlát: 500m / 256Mi |
| `hpa.minReplicas` / `maxReplicas` / `targetCPUUtilizationPercentage` | `2` / `5` / `50` |
| `nginx.replicas` | `1` |
| `nginx.service.nodePort` | `30410` |
| `nginx.resources` | kérés: 50m / 64Mi, korlát: 250m / 128Mi |
| `loadGenerator.replicas` | `1` |
| `loadGenerator.resources` | kérés: 50m / 64Mi, korlát: 200m / 128Mi |
| `loadGenerator.config.requestInterval` / `computeDuration` / `concurrentRequests` | `1` / `5` / `3` |

A kísérletekhez külön értékfájlok tartoznak: `values-low-load.yaml`, `values-medium-load.yaml`, `values-high-load.yaml`, `values-no-load.yaml` (használat: `-f <fájl>`).

A `files/` mappában lévő `index.html` és `nginx.conf` a `../../nginx/` mappa másolata, mert a Helm a chart mappáján kívüli fájlokat nem tudja beolvasni. Ha az oldalt módosítod, mindkét helyen frissíteni kell.
