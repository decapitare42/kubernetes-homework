VÁLASZOK AZ ELMÉLETI KÉRDÉSEKRE
================================

ERŐFORRÁS-KEZELÉS
-----------------
1. Mi a különbség a CPU-kérés és a CPU-korlát között?
   A kérés (request) az a mennyiség, amelyet a Kubernetes lefoglal a podnak. Az
   ütemező csak olyan csomópontra teszi a podot, ahol ennyi szabad kapacitás van.
   A korlát (limit) a felső határ: ennél többet a konténer nem kaphat.

2. Mi történik, ha egy konténer több CPU-t használna, mint a korlátja?
   Lelassítják (throttling): nem kap több processzoridőt, de tovább fut. Nagy
   terhelésnél a backend podok is 430–464m körül álltak meg az 500m-es korlát alatt.

3. Mi történik, ha egy konténer túllépi a memóriakorlátját?
   A kernel leállítja (OOMKilled), majd a Kubernetes újraindítja. Ha ez ismétlődik,
   a pod CrashLoopBackOff állapotba kerül.

4. Miért fontos a CPU-kérés a HPA számára?
   Mert a HPA a CPU-használatot a kéréshez viszonyítja:
       kihasználtság = tényleges CPU-használat / CPU-kérés
   100m-es kérésnél a 450m-es használat 450%-ot jelent. Kérés nélkül a HPA nem tud
   százalékot számolni, és nem skáláz. A kívánt replikaszám:
       felfelé kerekítve(jelenlegi replikák × kihasználtság / 50%),
   2 és 5 közé szorítva.

5. Melyik komponens használja a legtöbb CPU-t nagy terhelésnél?
   A python-backend, mert a prímszámokat ő számolja. A terhelésgenerátor
   szinte csak a válaszokra vár (4m), az Nginx pedig nincs is az útjában (1m).

HIBATŰRÉS
---------
* Mire való a Deployment?
  Leírja, hogyan fusson az alkalmazás: melyik image-ből, hány példányban, milyen
  beállításokkal. Frissítéskor új ReplicaSetet hoz létre, és fokozatosan átáll rá.

* Mire való a ReplicaSet?
  Gondoskodik róla, hogy mindig pontosan annyi pod fusson, amennyi elő van írva:
  ha kevesebb van, újat indít, ha több, leállít egyet. A Deployment minden
  verziójához (például 1.0 és 2.0) tartozik egy ReplicaSet.

* Mire való a Service?
  Állandó címet és DNS-nevet ad a podok egy csoportjának (például python-backend),
  és elosztja a kéréseket a működő podok között. Így senkinek sem kell tudnia a
  podok IP-címét, ami minden újraindításkor megváltozik.

* Miért nem okoz tartós hibát egy pod törlése?
  Mert a ReplicaSet észreveszi, hogy eggyel kevesebb pod fut, és azonnal indít
  egy újat. Közben a Service a megmaradt podokhoz irányítja a kéréseket, az új
  pod pedig akkor kap forgalmat, amikor a readiness-próbája sikeres. A kísérletben
  21 másodperc alatt állt helyre, és a szolgáltatás végig működött.

* Mi történik a HPA replikaszámával, ha törlünk egy Python-podot?
  Semmi. A HPA a Deployment kívánt replikaszámát állítja, a pod törlése ezt nem
  változtatja meg. A ReplicaSet ugyanennyire pótolja a podokat (a kísérletben
  végig 5 maradt).

HELM-ELTÁVOLÍTÁS
----------------
A helm uninstall mindent töröl, amit a release létrehozott: a három Deploymentet
a ReplicaSetekkel és podokkal együtt, a két Service-t, a két ConfigMapet és a
HPA-t. A névtér megmarad, mert azt a --create-namespace hozta létre, és nem része
a chartnak. Utána a ./deploy.sh ugyanúgy újra telepíti az alkalmazást.
