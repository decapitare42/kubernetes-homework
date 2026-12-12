KUBERNETES HOMEWORK - ANSWERS TO THE THEORY QUESTIONS
=====================================================

RESOURCE MANAGEMENT (section 5)
-------------------------------
1. CPU request vs. CPU limit
   The request is the amount of CPU reserved for the container. The scheduler only
   places the Pod on a node whose unreserved CPU is at least the sum of the requests,
   and the request also sets the container's share (weight) when the node is busy.
   The limit is the maximum the container may use; it is enforced by the CFS quota.

2. Container tries to use more CPU than its limit
   CPU is a compressible resource: the container is throttled (it gets at most
   limit x period CPU time per 100 ms period) and simply runs slower. It is NOT killed.

3. Container exceeds its memory limit
   Memory is not compressible: the kernel OOM killer terminates the process, the
   container status becomes OOMKilled (exit code 137) and the kubelet restarts it
   (repeated kills lead to CrashLoopBackOff).

4. Why CPU requests are important for HPA
   The HPA's "Utilization" target is a percentage of the CPU REQUEST:
       utilization = average CPU usage of the Pods / CPU request
   Without a request it cannot compute the percentage (TARGETS shows <unknown>) and
   does not scale. With request 100m and target 50 %, the HPA aims at ~50m per Pod.
   desiredReplicas = ceil(currentReplicas * currentUtilization / target), clamped
   to [minReplicas, maxReplicas] = [2, 5].

5. Component with the highest CPU in the high-load experiment
   The python-backend Pods (prime-number calculation in /api/compute), each up to its
   500m limit. The load generator mostly waits for HTTP responses; Nginx is not on
   the load generator's path at all.

FAULT TOLERANCE (section 7.3)
-----------------------------
* Role of a Deployment
  Declares the desired state of a stateless application (Pod template, image,
  replica count, update strategy) and manages rollouts and rollbacks by creating
  and scaling ReplicaSets.

* Role of a ReplicaSet
  A controller that keeps exactly N Pods matching its label selector running:
  if there are fewer it creates Pods, if there are more it deletes Pods. Every
  Deployment revision (e.g. image 1.0 and 2.0) has its own ReplicaSet; during a
  rolling update the new one is scaled up while the old one is scaled down.

* Role of a Service
  A stable virtual IP and DNS name (python-backend, nginx-frontend) in front of a
  changing set of Pods selected by labels. It load-balances between the Ready Pods,
  so clients never need Pod IPs, which change whenever a Pod is recreated.

* Why deleting a Pod does not permanently break the application
  Pods are disposable. The ReplicaSet controller sees desired > actual and creates a
  replacement immediately. Meanwhile the Service sends traffic only to the remaining
  Ready Pods (the backend has at least 2 replicas), and the new Pod receives traffic
  once its readiness probe (/health) succeeds. For the single Nginx replica there is
  a short outage until the new Pod becomes Ready.

* What happens to the HPA replica count when a Python Pod is deleted
  Nothing. The HPA sets the desired replica count of the Deployment; deleting a Pod
  does not change that number. The ReplicaSet recreates the Pod to reach the same
  count. (The new Pod briefly has no metrics, which the HPA ignores in its
  calculation.)

HELM UNINSTALL (section 9.5 F)
------------------------------
helm uninstall removes all resources of the release (3 Deployments with their
ReplicaSets and Pods, 2 Services, 2 ConfigMaps, the HPA) and the release history
secrets. The namespace remains, because it was created with --create-namespace and
is not managed by the chart. ./deploy.sh can install the release again afterwards.
