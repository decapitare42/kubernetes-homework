# Többkomponensű felhőnatív alkalmazás – Kubernetes házi feladat (DWP2KZ)

Kétrétegű webalkalmazás: az Nginx kiszolgálja a weboldalt, és a kéréseket továbbítja a Python-backendnek. Mellette fut egy terhelésgenerátor, amellyel a HPA (automatikus vízszintes skálázás) működése kipróbálható. Az egészet egy Helm-chart telepíti, egyetlen paranccsal.

| Beállítás | Érték |
|---|---|
| Névtér | `dwp2kz` |
| Helm-chart / release | `DWP2KZHW` / `webapp` |
| Python-image | `docker.io/decapitare42/python-homework` (`1.0` és `2.0` címke) |
| RandomPort-1 (a `python-backend` ClusterIP-portja) | `24281` |
| RandomPort-2 (az `nginx-frontend` NodePortja) | `30410` |
| Klaszter | a tárgy klasztere: 1 vezérlő- és 4 munkacsomópont, Kubernetes v1.30.14 |

Minden mérés 2026. december 12-én készült a tárgy klaszterén. A nyers terminálkimenetek a [`docs/outputs/`](docs/outputs/), a képernyőképek a [`docs/screenshots/`](docs/screenshots/) mappában vannak.

---

## 1. Az alkalmazás áttekintése

| Komponens | Típus | Feladat |
|---|---|---|
| `nginx-frontend` | Deployment (1 replika) + NodePort Service | Kiszolgálja a HTML-oldalt, az `/api/*` és a `/health` kéréseket továbbítja a backendnek |
| `python-backend` | Deployment (2–5 replika) + ClusterIP Service | Flask API, saját image-ből, `APP_MODE=server` módban |
| `python-load-generator` | Deployment (1 replika) | Ugyanabból az image-ből, `APP_MODE=load-generator` módban: számítási kéréseket küld a backendnek |
| `nginx-config` | ConfigMap | Az `nginx.conf` és az `index.html` |
| `load-generator-config` | ConfigMap | A terhelésgenerátor négy paramétere |
| `python-hpa` | HorizontalPodAutoscaler | 2 és 5 replika között skálázza a backendet, 50%-os CPU-célértékkel |

A backend végpontjai:

- `/api/message` – egyszerű JSON-üzenet
- `/api/info` – a kérést kiszolgáló pod neve és az alkalmazás verziója
- `/api/compute?seconds=N` – N másodpercig prímszámokat számol (legfeljebb 15 másodpercig)
- `/health` – HTTP 200-as válasz, ezt figyelik a readiness- és a liveness-próbák

A backend gunicornnal, több szálon fut, így a `/health` akkor is azonnal válaszol, amikor a podok éppen számolnak. Emiatt a próbák terhelés alatt sem indították újra egyetlen podot sem.

## 2. Architektúra

```
            Böngésző / curl
                  │  http://<NODE-IP>:30410   (NodePort, RandomPort-2)
                  ▼
   ┌──────────────────────────────┐      ┌──────────────────┐
   │ nginx-frontend  (1 replika)  │◄─────│ ConfigMap        │
   │ Service: NodePort 80→80      │      │ nginx-config     │
   └──────────────┬───────────────┘      └──────────────────┘
                  │ http://python-backend:24281   (Service DNS-név)
                  ▼
   ┌──────────────────────────────┐      ┌──────────────────┐
   │ python-backend (2–5 replika) │◄─────│ HPA python-hpa   │
   │ Service: ClusterIP 24281→5000│      │ CPU-cél: 50%     │
   └──────────────▲───────────────┘      └──────────────────┘
                  │ http://python-backend:24281/api/compute
   ┌──────────────┴───────────────┐      ┌──────────────────────┐
   │ python-load-generator (1)    │◄─────│ ConfigMap            │
   │ ugyanaz az image             │      │ load-generator-config│
   └──────────────────────────────┘      └──────────────────────┘
          minden objektum a dwp2kz névtérben van
```

A terhelésgenerátor közvetlenül a backend Service-ét hívja (nem az Nginxet, és nem az egyes podokat), így a kérések eloszlanak a replikák között. A naplóban látszik, hogy egyetlen kérésköteget négy különböző pod szolgált ki ([`14-configmap-change.txt`](docs/outputs/14-configmap-change.txt)).

A klaszter egy átjárógépen keresztül érhető el (`ssh kube@130.127.132.222`). A weboldalt SSH-alagúton át nyitottam meg a saját gépemen: `ssh -N -L 8080:10.254.0.88:30410 kube@130.127.132.222`, majd `http://localhost:8080`.

```
kubernetes-homework/
├── python-app/        app.py, Dockerfile, requirements.txt (egy image, két üzemmód)
├── nginx/             nginx.conf, index.html
├── k8s/               a Kubernetes-manifestek (köztük a python-hpa.yaml)
│   └── experiments/   ConfigMapek a terheléses kísérletekhez
├── helm/webapp/       a Helm-chart
├── deploy.sh          telepítés vagy frissítés Helmmel
├── configure.sh       beírja a Neptun-kódot, a portokat és az image nevét
├── README.txt         válaszok az elméleti kérdésekre
└── docs/              terminálkimenetek és képernyőképek
```

## 3. A Docker-image elkészítése

```bash
cd python-app
docker build -t docker.io/decapitare42/python-homework:1.0 --build-arg APP_VERSION=1.0 .
docker push docker.io/decapitare42/python-homework:1.0
```

A Dockerfile a hivatalos `python:3.12-slim` image-re épül. Egyetlen image készül: az `APP_MODE` környezeti változó dönti el, hogy szerverként vagy terhelésgenerátorként indul. A `2.0` címkéjű változat ugyanígy készült, miután átírtam az `app.py`-ban az üzenetet (lásd a 8. fejezetet).

## 4. Telepítés Kubernetes-manifestekkel

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/
kubectl get all,hpa,cm -n dwp2kz
```

Minden pod elindult, és az `/api/info` három különböző podtól válaszolt ([`00-plain-manifests-apply.txt`](docs/outputs/00-plain-manifests-apply.txt)). A Helmre váltás előtt töröltem a névteret, mert a Helm nem veszi át a kézzel létrehozott objektumokat.

## 5. Terhelésgenerálás

A terhelésgenerátor egy végtelen ciklus: egyszerre elküld `CONCURRENT_REQUESTS` darab kérést a `/api/compute` végpontra, megvárja mindegyiket, naplózza az eredményt (és a hibákat), majd `REQUEST_INTERVAL` másodpercig vár. A paraméterek a `load-generator-config` ConfigMapből érkeznek, környezeti változóként.

| Paraméter | Helm-érték | Kezdőérték | Jelentés |
|---|---|---|---|
| `BACKEND_URL` | `loadGenerator.config.backendUrl` | `http://python-backend:24281` | A backend Service címe |
| `REQUEST_INTERVAL` | `loadGenerator.config.requestInterval` | `1` | Szünet két köteg között (másodperc) |
| `COMPUTE_DURATION` | `loadGenerator.config.computeDuration` | `5` | Egy kérés számítási ideje (másodperc) |
| `CONCURRENT_REQUESTS` | `loadGenerator.config.concurrentRequests` | `3` | Párhuzamos kérések száma kötegenként |

| Kísérlet | Szünet | Számítás | Párhuzamos kérés | Eredmény |
|---|---|---|---|---|
| Alacsony (`values-low-load.yaml`) | 10 s | 1 s | 1 | 10–34% CPU, **2 replika** |
| Kezdőértékek (`values.yaml`) | 1 s | 5 s | 3 | kb. 220% CPU, 5 replika |
| Magas (`values-high-load.yaml`) | 1 s | 10 s | 10 | 335–468% CPU, **5 replika** |
| Leállítás (`values-no-load.yaml`) | – | – | – | a terhelésgenerátor 0 replikán |

Az első „alacsony” beállítás (5 s / 1 s / 2) ezen a klaszteren még túl erősnek bizonyult: öt podon átlagosan 33%-os CPU-terhelést okozott, amiből a HPA legfeljebb 4 replikáig skálázott volna le. Ezért vettem lejjebb.

Kísérletet így lehet váltani: `./deploy.sh -f helm/webapp/values-high-load.yaml`. A Helm a ConfigMap változásakor magától újraindítja a terhelésgenerátort.

## 6. Erőforrás-kezelés

| Komponens | CPU-kérés | CPU-korlát | Memóriakérés | Memóriakorlát |
|---|---|---|---|---|
| Python-backend | 100m | 500m | 128Mi | 256Mi |
| Nginx-frontend | 50m | 250m | 64Mi | 128Mi |
| Terhelésgenerátor | 50m | 200m | 64Mi | 128Mi |

Mért értékek magas terhelésnél (`kubectl top pods`, [`09-high-load-5-replicas.txt`](docs/outputs/09-high-load-5-replicas.txt)):

| Pod | CPU | Memória |
|---|---|---|
| 5 × python-backend | egyenként 430–464m | 58Mi |
| nginx-frontend | 1m | 4Mi |
| python-load-generator | 4m | 33Mi |

- A **kérés** (request) a podnak garantált, lefoglalt mennyiség, a **korlát** (limit) a felső határ.
- A CPU-korlát fölé nem tud menni a konténer: a rendszer **lelassítja** (throttling), de nem állítja le. A backend podok ezért álltak meg 500m alatt.
- A memóriakorlát túllépésekor a konténert **leállítják** (OOMKilled), majd újraindul.
- A HPA a CPU-használatot a **kéréshez** viszonyítja: 100m-es kérésnél a 450m-es használat 450%-ot jelent.
- Nagy terhelésnél a CPU-t szinte teljes egészében a **backend** használja.

Részletesebben: [`README.txt`](README.txt).

## 7. HPA

A HPA a `k8s/python-hpa.yaml` (illetve a Helm-sablon) alapján jön létre: `autoscaling/v2`, 2–5 replika, 50%-os átlagos CPU-célérték.

A kívánt replikaszám: `felfelé kerekítve(jelenlegi replikák × CPU-kihasználtság / 50%)`, 2 és 5 közé szorítva. Felfelé azonnal skáláz, lefelé csak egy ötperces stabilizációs időablak után.

**Felskálázás (B kísérlet)** – a magas terhelés bekapcsolása után:

| A HPA kora | CPU | Replikák |
|---|---|---|
| 20 perc | 27% → 99% | 2 |
| 20 perc | 289% | **4** |
| 21 perc | 455% | **5** |
| 21–23 perc | 360–463% | 5 – a képlet kb. 45-öt adna, de a felső határ 5 |

**Leskálázás (A és C kísérlet)** – az alacsony terhelés bekapcsolása után:

| A HPA kora | CPU | Replikák |
|---|---|---|
| 12–16 perc | 6–18% | 5 (a stabilizációs időablak alatt) |
| 17 perc | 15% | **3** |
| 17–18 perc | 20–33% | **2**, és ennyi is marad |

A HPA eseménynaplója (`kubectl describe hpa`):
```
New size: 4; reason: cpu resource utilization (percentage of request) above target
New size: 5; reason: cpu resource utilization (percentage of request) above target
New size: 3; reason: All metrics below target
New size: 2; reason: All metrics below target
```

Ugyanebben a naplóban a `FailedGetResourceMetric` figyelmeztetések a telepítés utáni első percből valók, amikor még nem volt mérési adat.

Egy megfigyelés: minden `helm upgrade` egy pillanatra 2-re állítja vissza a replikák számát (ez a `values.yaml`-ban megadott érték), de a HPA kb. 15 másodpercen belül visszaállítja a sajátját.

Képernyőképek: [felskálázás](docs/screenshots/11-hpa-scale-up-high-load.png), [megáll 5-nél](docs/screenshots/12-hpa-high-load-capped-at-5.png), [leskálázás](docs/screenshots/09-hpa-scale-down-to-2.png), [eseménynapló](docs/screenshots/10-hpa-describe-low-load-2-replicas.png).

## 8. Hibatűrés és frissítések

- **Python-pod törlése:** öt futó replika közül töröltem egyet. A ReplicaSet 21 másodpercen belül újat indított, a szolgáltatás közben végig válaszolt, a HPA pedig 5 replikán maradt ([kimenet](docs/outputs/10-delete-python-pod.txt), [kép](docs/screenshots/14-delete-python-pod.png)).
- **Nginx-pod törlése:** a helyette indított pod 4 másodperc múlva már újra kiszolgálta az oldalt ([kimenet](docs/outputs/11-delete-nginx-pod.txt)).
- **A HTML-oldal módosítása:** az `index.html`-ben a „version 1 page” szöveget „version 2 page”-re írtam, és futtattam a `./deploy.sh`-t. Az új oldal image-újraépítés nélkül megjelent ([kép](docs/screenshots/17-html-update-browser-version2.png)).
- **Új Python-image (gördülő frissítés):** átírtam az üzenetet „Hello from Python v2!”-re, elkészítettem a `2.0` image-et, és frissítettem a chartot. A Kubernetes egyenként cserélte le a podokat, a régi ReplicaSet végül 0-ra, az új 5/5-re állt, a szolgáltatás közben sem szakadt meg ([kimenet](docs/outputs/13-rolling-update-2.0.txt), [kép](docs/screenshots/19-rolling-update-2.0.png)).
- **A terhelésgenerátor ConfigMapjének módosítása:** a `kubectl patch` után a futó konténer még a régi értékeket látta, csak a `rollout restart` után vette át az újakat. Ez azért van, mert a környezeti változók csak indításkor töltődnek be ([kimenet](docs/outputs/14-configmap-change.txt), [kép](docs/screenshots/20-configmap-change-part1.png)).

A repóban lévő `values.yaml` a feladatban előírt kezdőértékeket tartalmazza (`tag: "1.0"`, `requestInterval: 1`). A kísérletek alatt ezek ideiglenesen változtak.

## 9. Helm

```bash
helm lint ./helm/webapp                                  # ellenőrzés
helm template webapp ./helm/webapp --namespace dwp2kz    # a manifestek legenerálása
./deploy.sh                                              # telepítés vagy frissítés
helm list -n dwp2kz && helm status webapp -n dwp2kz && helm get values webapp -n dwp2kz
helm uninstall webapp -n dwp2kz                          # eltávolítás
```

A `deploy.sh` ellenőrzi, hogy telepítve van-e a Helm, és hogy a NodePortot nem használja-e már valaki más a közös klaszteren. Ha a release még nem létezik, telepíti (`--create-namespace`), különben frissíti, végül kiírja az állapotát. A frissítés `--reset-values` kapcsolóval fut. Enélkül a Helm megtartaná egy korábbi futtatás `-f` értékeit, és a `values.yaml` módosítása nem érvényesülne. Ezt a tesztelés közben vettem észre és javítottam.

| Lépés | Eredmény | Bizonyíték |
|---|---|---|
| Ellenőrzés | 0 hiba (csak egy javaslat: nincs ikon) | [kimenet](docs/outputs/01-helm-lint.txt) |
| Telepítés | REVISION 1, minden pod fut | [kimenet](docs/outputs/03-helm-install.txt) |
| Lekérdezés | `deployed`, a beállított értékekkel | [kimenet](docs/outputs/04-helm-inspect.txt) |
| Frissítés | a `requestInterval` 1-ről 3-ra, REVISION 7, a futó podban is 3 | [kép](docs/screenshots/22-helm-upgrade-values.png) |
| Eltávolítás | a release eltűnt, a névtér megmaradt | [kimenet](docs/outputs/16-helm-uninstall.txt) |
| Újratelepítés | ugyanazzal a szkripttel, REVISION 1 | [kép](docs/screenshots/24-helm-uninstall-and-reinstall.png) |

A `helm uninstall` mindent töröl, amit a release létrehozott: a három Deploymentet a podokkal együtt, a két Service-t, a két ConfigMapet és a HPA-t. A névtér megmarad, mert azt a `--create-namespace` hozta létre, és nem része a chartnak. Benne csak a `kube-root-ca.crt` marad, amelyet a Kubernetes minden névtérbe magától létrehoz.

## 10. Teszteredmények

| # | Teszt | Eredmény | Bizonyíték |
|---|---|---|---|
| 1 | A weboldal elérése | megjelenik, a gombok működnek | [kép](docs/screenshots/01-frontend-compute.png) |
| 2 | `/api/message` | JSON-válasz | [kimenet](docs/outputs/05-basic-tests.txt) |
| 3 | `/api/info` többször | 10 hívásra 5 különböző pod válaszolt | [kép](docs/screenshots/05-basic-tests-curl.png) |
| 4 | `/api/compute` | 10 s-ra 10,06 s; 100 s-ra 15,0 s (felső határ) | [kimenet](docs/outputs/05-basic-tests.txt) |
| 5 | Backend-replikák | legalább 2 pod, 4 csomóponton | [kimenet](docs/outputs/05-basic-tests.txt) |
| 6 | Erőforrás-használat | a `kubectl top` működik | [kép](docs/screenshots/06-top-and-hpa-default-load.png) |
| 7 | Nagyobb terhelés | a backend podonként 430–464m CPU-t használ | [kép](docs/screenshots/13-high-load-top-5-replicas.png) |
| 8 | HPA felskálázás | 2 → 4 → 5, és ott megáll | [kép](docs/screenshots/12-hpa-high-load-capped-at-5.png) |
| 9 | Kisebb terhelés | 5 → 3 → 2 | [kép](docs/screenshots/09-hpa-scale-down-to-2.png) |
| 10 | Python-pod törlése | 21 s alatt új pod, nincs kiesés | [kép](docs/screenshots/14-delete-python-pod.png) |
| 11 | Nginx-pod törlése | 4 s alatt új pod | [kép](docs/screenshots/15-delete-python-and-nginx-pod.png) |
| 12 | ConfigMap módosítása | új oldal, új környezeti változók | [kép](docs/screenshots/17-html-update-browser-version2.png) |
| 13 | Új image | gördülő frissítés 1.0 → 2.0 | [kép](docs/screenshots/19-rolling-update-2.0.png) |
| 14 | Telepítés Helmmel | mind a 8 erőforrás létrejött | [kimenet](docs/outputs/03-helm-install.txt) |
| 15 | Frissítés Helmmel | az új érték a futó podban is megjelent | [kép](docs/screenshots/22-helm-upgrade-values.png) |
| 16 | Eltávolítás Helmmel | a release törlődött, az újratelepítés működik | [kép](docs/screenshots/24-helm-uninstall-and-reinstall.png) |

A tesztek után a terhelésgenerátort 0 replikára állítottam, hogy ne terhelje a közös klasztert.

| | |
|---|---|
| A weboldal | ![weboldal](docs/screenshots/01-frontend-compute.png) |
| Különböző podok válaszolnak | ![hostnevek](docs/screenshots/05-basic-tests-curl.png) |
| CPU-használat magas terhelésnél | ![CPU](docs/screenshots/13-high-load-top-5-replicas.png) |
| Felskálázás 2 → 5 | ![felskálázás](docs/screenshots/11-hpa-scale-up-high-load.png) |
| Leskálázás 5 → 2 | ![leskálázás](docs/screenshots/09-hpa-scale-down-to-2.png) |
| Gördülő frissítés | ![frissítés](docs/screenshots/19-rolling-update-2.0.png) |
| Helm-frissítés | ![Helm-frissítés](docs/screenshots/22-helm-upgrade-values.png) |
| Helm-eltávolítás és újratelepítés | ![Helm](docs/screenshots/24-helm-uninstall-and-reinstall.png) |
