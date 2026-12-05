# TAK Server cluster on Kubernetes (minikube)

Runs the TAK Server from [`compose/takserver`](../../compose/takserver) in TAK Server's cluster mode on a local Kubernetes cluster, with plain manifests: two messaging nodes behind a Service, so clients move to the other node if one stops. Same settings and certificates as the single server; the cluster has its own database.

It's the cluster from [`compose/takserver-cluster`](../../compose/takserver-cluster), moved onto Kubernetes object by object: the same images and start script, with Kubernetes doing what nginx, `depends_on` and `restart: unless-stopped` did there. It's for learning and testing on one computer, not a production layout. Read [Known limits](#known-limits) first.

Tested with TAK Server 5.8-RELEASE-92, minikube 1.39.0 (Kubernetes 1.37.0, Docker driver) and kubectl 1.37.3, with Docker Desktop on an ARM Mac. Not tested on Linux, where minikube reaches the computer it runs on differently.

## What runs

| File | Objects | What it does |
|---|---|---|
| `namespace.yaml` | Namespace `tak` | Holds everything else |
| `access.yaml` | ServiceAccount, Role, RoleBinding | Lets the pods read the endpoints of the Ignite Service, in this namespace only |
| `database.yaml` | StatefulSet, Service | PostgreSQL from the release's database image, with its data on a PersistentVolumeClaim |
| `ignite.yaml` | Deployment (2), headless Service `takserver-ignite` | Shared state. Servers and nodes find each other through the Kubernetes API |
| `nats.yaml` | Deployment, Service | Passes messages between messaging nodes |
| `config.yaml` | Deployment | TAK Server's config node |
| `messaging.yaml` | Deployment (2), NodePort Service `takserver` | Client connections on 8089 |
| `api.yaml` | Deployment, NodePort Service `takserver-web` | Web admin, the API and enrollment on 8443 and 8446 |
| `outside.yaml` | ExternalName Services `openldap`, `keycloak` | The directory and Keycloak, still in Docker Compose on this computer |

`setup.sh` creates the rest from your `compose/takserver` folder: the ConfigMaps (settings, start scripts, Ignite's configuration) and Secrets (passwords, certificates). The certificates Secret holds only what the server needs: its keystore and truststores, the intermediate CA that signs enrollments, the revocation lists and the admin certificate. Not the root CA's key.

## Before you start

- `compose/takserver` set up and started at least once, and a directory for users, as for [`compose/takserver-cluster`](../../compose/takserver-cluster#before-you-start).
- [`compose/openldap`](../../compose/openldap) running. It publishes port 389 on 127.0.0.1, which pods reach through the host.
- minikube and kubectl.
- About 16 GB of memory for Docker: 10 GB for minikube, plus the directory, Keycloak and anything else you run. The pods' memory limits add up to about 8.4 GB.

## Start

Server A's ports (8089, 8443, 8446) go to the cluster, so stop the single server first. minikube publishes the ports when it creates its container, and they stay with it.

```sh
(cd ../../compose/takserver && docker compose stop takserver tak-database)
minikube start --driver=docker --cpus=6 --memory=10g --ports=8089:30089,8443:30443,8446:30446
./setup.sh
kubectl apply -f .
kubectl -n tak get pods --watch
```

The first `setup.sh` copies the three images into minikube, which takes about a minute. From an empty namespace, all pods were ready 54 seconds after `kubectl apply`. Devices connect to the same address and port as before.

Feeds from [`integrations/feeds`](../../integrations/feeds) connect to `takserver` on the single server's Docker network. Send them through the host instead:

```sh
(cd ../../integrations/feeds && docker compose -f compose.yaml -f compose.host.yaml up -d)
```

After changing settings in `compose/takserver/config`, run `./setup.sh` again and restart the nodes: `kubectl -n tak rollout restart deploy/config deploy/messaging deploy/api`.

## Stop, and go back to the single server

```sh
minikube stop
(cd ../../compose/takserver && docker compose up -d)
(cd ../../integrations/feeds && docker compose up -d)
```

`minikube start` brings the cluster back as it was. The pods start in any order; in testing, all were ready 94 seconds after starting minikube. `kubectl delete namespace tak` removes everything, including the cluster's database.

## Recovering after Ignite is lost

If every Ignite server stops at once (a crash, or a node failure), TAK Server's shared state is gone. The pods keep running and show ready, but new connections fail and the API stops answering. Restarting the TAK Server nodes alone doesn't fix it. Restart in order:

```sh
./restart-in-order.sh
```

It stops the TAK Server nodes, restarts Ignite, then starts the nodes. It took 85 to 105 seconds in testing, and clients were back within three minutes.

Deleting the Ignite pods normally (`kubectl delete pod`) is different: each one keeps running for its 30-second grace period, so the replacements join while it's still there and take over the state.

## What's different from the Compose cluster

| Compose cluster | Here | Why |
|---|---|---|
| nginx spreads connections | The `takserver` Service | kube-proxy spreads new connections over ready messaging pods |
| Nodes find Ignite by the name `ignite` | Through the Kubernetes API (`clusterKubernetes="true"`, Service `takserver-ignite`) | A name looked up once can point at pods that no longer exist. After a restart of minikube, nodes and Ignite servers kept retrying old addresses and never started. The API returns the current pods each time |
| Ignite heap 384 MB | 512 MB, and exit on out of memory | With 384 MB, an Ignite server taking over another's state ran out of heap and stopped working while its pod stayed ready |
| The single server's database | Its own database, as a StatefulSet | Pods can't share a Docker volume. A StatefulSet never starts a replacement database pod before the old one has stopped |
| Federation follows `FEDERATION` | Off | Federation needs port 9001 and outside names; not set up here |
| `depends_on` | Nothing | Pods start in any order and wait for, or retry, what they need |

## Known limits

- **Everything runs on one node**, so the node, and minikube, are a single point of failure.
- **Losing every Ignite server needs a manual restart** (above). Kubernetes can't see it: every pod stays ready.
- **The certificates Secret includes the intermediate CA's private key**, which signs client certificates. Kubernetes stores Secrets unencrypted by default, so whoever can read Secrets in the namespace can sign certificates your TAK Server trusts.
- **The certificates are read-only.** Revoking a certificate in the admin console works, because the nodes check the database. The revocation list files come from the Secret and aren't updated; certificates revoked on the single server before you ran `setup.sh` are in them.
- **The cluster's database starts empty.** Devices and feeds connect with their existing certificates, but certificates enrolled on the single server don't show in the cluster's admin console.
- **Kubernetes sees more than minikube has.** With the Docker driver, the node reports all of Docker's memory and CPUs as available, not the 10 GB and 6 CPUs minikube's container is limited to. The scheduler will place pods that don't fit.
- **The client list loses entries** when an Ignite server stops, as in the Compose cluster. The connections are fine.
- Not tested: plugins, federation, OAuth sign-in through a browser, more than one node.
