# TAK Server cluster, without Kubernetes

Runs the TAK Server from [`compose/takserver`](../takserver) in TAK Server's cluster mode, on one Docker host: two messaging nodes behind a load balancer, so clients move to the other node if one stops. Same settings, certificates and database as the single server.

Upstream's cluster runs on Kubernetes. TAK Server also has a cluster mode without it (`<cluster kubernetes="false">`), where nodes find the Ignite servers by address. This folder uses that mode and patches the gaps at build and start time, using only the files in your TAK Server release plus Apache Ignite, NATS and nginx.

Tested with TAK Server 5.8-RELEASE-92. It's a way to learn and test the cluster on one computer, not a production layout: everything runs on one host, so the host and the database are still single points of failure. Read [Known limits](#known-limits) before you rely on it.

## What runs

| Service | What it does |
|---|---|
| `config` | Shares CoreConfig.xml with the other nodes |
| `messaging-1`, `messaging-2` | Hold client connections on 8089, route messages, and accept federation on 9001 |
| `api` | Web admin, the API, WebTAK and enrollment on 8443 and 8446 |
| `ignite-1`, `ignite-2` | Shared state: subscriptions, groups, configuration. Two, so one can stop |
| `nats` | Passes each message from one messaging node to the other |
| `load-balancer` | nginx, spreading 8089 and 9001 connections over the messaging nodes. TLS passes through, so each node still checks client certificates |
| `tak-database` | The single server's database |
| `plugins` | Optional: the plugin manager, for the plugins in [`plugins/`](plugins/README.md) |

Each TAK Server node is the standard `tak-stack/takserver` image, started in one role with the release's own `*-cluster.sh` scripts.

## Before you start

- `compose/takserver` set up and started at least once, so its image, certificates and database exist.
- A directory for users: set `LDAP_URL` and the other `LDAP_*` settings in `compose/takserver/config/local.env` (see [`compose/openldap`](../openldap)). Each cluster node keeps its own copy of the file users, and changes made on one node don't reliably reach the others, so people sign in through the directory. Upstream recommends the same.
- About 8 GB of memory for Docker. The containers' limits add up to 8.1 GB; idle, they use about 4.4 GB.

## Start

```sh
./setup.sh
(cd ../takserver && docker compose stop takserver tak-database)
docker compose up -d --build
```

The first build downloads Apache Ignite (about 150 MB). Devices and feeds connect to the same ports as before, so nothing changes on their side.

With plugins: `docker compose --profile plugins up -d`.

To go back to the single server:

```sh
docker compose --profile plugins stop
(cd ../takserver && docker compose up -d)
```

## What's patched, and why

| Gap | Patch |
|---|---|
| The cluster images and Helm chart come from tak.gov's cluster package and expect Kubernetes | Every node runs the standard TAK Server image. `init/start-node.sh` lays out the files like upstream's cluster images: the release's `setenv-cluster.sh` as `setenv.sh`, `UserManager.jar` next to `takserver.war`, then the role's `*-cluster.sh` script |
| Nodes find Ignite through the Kubernetes API | `TAKIgniteConfig.xml` sets `clusterKubernetes="false"` and `igniteHost="ignite"`, a name both Ignite servers answer to. With `IGNITE_NAMESPACE` set, as [`kubernetes/takserver-cluster`](../../kubernetes/takserver-cluster) does, nodes use the Kubernetes API as upstream intends |
| Apache's Ignite images run Java 11; TAK Server's `ignite-extensions` jar needs Java 17 | `ignite/Dockerfile` builds Ignite 2.18.0 (the version inside TAK Server 5.8) on the TAK Server image, from Apache's zip, checked against its SHA-512 |
| TAK Server 5.8 nodes use Ignite's Calcite SQL engine. A plain Ignite server rejects their messages ("Invalid message type: 300") | Calcite on the Ignite servers' classpath, and set as the default engine in `ignite/ignite-config.xml` |
| No CoreConfig.xml for the cluster | The single server's `build-coreconfig.sh`, plus a `<cluster enabled="true" kubernetes="false">` element pointing at NATS |
| File users differ between nodes | The same `UserAuthenticationFile.xml` is written on every node at every start: the admin certificate, and the groups of certificates made in advance (`CLIENT_CERTS`, such as the feeds) |
| The messaging script waits for a log file this setup doesn't write, to register the admin certificate | Replaced with an empty script; the user file already has the admin certificate |
| Kubernetes Services spread connections | nginx's TCP proxy, re-resolving the nodes every 5 seconds. Each client uses two nginx connections, so the default limit of 512 per worker is raised; at the default, new clients were refused at about 250 |
| In cluster mode TAK Server turns off every outgoing federation connection when it loads its configuration, so the first node to start doesn't open them all. Each one has to be turned on in the web admin, which gives it to one messaging node. TAK Server is meant to move it to another node when that node stops, but in testing it didn't | Federation follows `FEDERATION` and `FEDERATE_WITH` in `local.env`. The API node turns each `FEDERATE_WITH` connection on through the API 3 minutes after it starts, and asks again every 30 seconds; TAK Server ignores the request while a running node holds the connection. The load balancer passes 9001 to the messaging nodes for incoming federation. Each node builds its federation truststore from `config/federation/`, so adding a partner's CA needs only a restart |
| Ignite's data region fills with reconnects, and a full region stops Ignite | `pageEvictionMode` in `ignite/ignite-config.xml`: at 90% full, Ignite removes the least recently used entries, as the single server's own Ignite does |
| The plugin manager's cluster profile (`k8cluster`) only finds Ignite through Kubernetes | The `plugins` node runs the release's `localcluster` profile instead, which looks for Ignite on 127.0.0.1, and shares `ignite-1`'s network so that address reaches an Ignite server |

## What we tested

With ATAK devices, the feeds from `integrations/feeds`, and scripted clients, on TAK Server 5.8-RELEASE-92:

| Test | Result |
|---|---|
| Messages between clients on different messaging nodes | Delivered both ways, through NATS |
| Latest SA for a client joining the other node | Both devices' positions within 6 seconds of connecting |
| Revoking an enrolled certificate | Refused on both messaging nodes within 6 seconds |
| Enrolling through the API node with a directory password | Certificate issued; it connected to both nodes |
| LDAPS to OpenLDAP (`LDAP_URL=ldaps://openldap/`, the directory's CA in `config/ldap/`) | Enrollment checked the password over LDAPS, both messaging nodes looked up the user's groups over LDAPS, and the certificate received traffic on both |
| Directory groups, and feed groups from the user file | As on the single server |
| Signing in to the web admin through Keycloak (OAuth) | Worked; the admin-only certificate list, the dashboard pages and their data answered. I didn't check the pages' look in a browser |
| WebTAK's websocket on the API node | Received traffic from clients on both messaging nodes |
| Mission changes and a file added to a mission | Subscribers on both nodes notified; the file downloaded through the API |
| Injectors (with `<injectionfilter enable="true"/>`) | Applied, with sender and receiver on different nodes |
| Adding an input in the API | Both messaging nodes opened it, and a restarted node opened it too |
| A plugin that sends and receives | Its messages reached clients on both nodes, and it received messages from both. It also got its own messages back twice |
| Server B federating in on 9001 | B's connection landed on one node; B received a device on the other node, and both nodes received B's traffic. Group filtering held. When B's node stopped, B was back through the other node in 32 seconds |
| Connecting out to Federation Hub | The API node turned the connection on; it went to one messaging node, and test positions sent through either node reached the hub. When that node was killed, the other one held the connection 50 seconds later |
| Killing the messaging node holding both devices | Both devices back on the other node in 16 to 19 seconds. Clients don't move back when the node returns |
| Killing one of two Ignite servers | No client dropped, messages kept flowing, API answered. One client's entry went missing from the shared subscription list |
| Killing the only Ignite server (with one configured) | API errors, new clients get nothing, half the clients dropped. The nodes didn't recover when Ignite came back, and needed a restart |
| Crashing both Ignite servers at once | Docker restarted them. The TAK Server nodes kept passing health checks but delivered nothing, and most clients dropped. Restarting the nodes alone didn't fix it (see below); restarting Ignite, then the nodes, did |
| 500 and 1,000 scripted clients, each sending a position every 5 seconds | 1,000 clients: every message delivered, 95% within about 220 ms, messaging nodes at about 65% CPU |
| Waves of 1,000 clients connecting and disconnecting | Without eviction, Ignite's data region filled and both Ignite servers stopped. With eviction and a region cut to 160 MB to reach it sooner, Ignite held at 90% through five waves and kept running. The messaging nodes reached their 1.5 GB limit without restarting |

## Known limits

- **Ignite's memory fills with reconnects.** Ignite's used memory grew by about 60 MB with each wave of 1,000 clients connecting and disconnecting, and wasn't given back. Without eviction, a full data region stopped Ignite, and both servers, which hold the same data, stopped within a second of each other. With eviction, Ignite removes the least recently used entries instead, which can include a connected client's entries, so size `maxSize` in `ignite/ignite-config.xml` for your peak clients and watch `usedRam` in the Ignite servers' logs.
- **Rate limiting is unpredictable.** TAK Server's delivery rate limiter slows position reports once 500 clients are connected. In cluster mode it counts clients two ways: every 60 seconds from a cluster-wide total, and at every connect and disconnect from the node's own clients, and the latest count wins. Between waves of 1,000 clients, delivery ranged from 10% to 100% of reports, where the single server held at about 16% and stayed up. Changing the thresholds doesn't fix it: halving them suits the node's own count and throttles the total too early. Give the messaging nodes memory for unthrottled delivery; at 1,000 clients they used 1.5 GB each.
- **Some shared caches have no backup copy.** The subscription lists, latest positions, configuration, file users and federation status are partitioned with no backups, so each Ignite server holds half of each, and losing one loses those entries. Groups, certificates and data feeds are copied to every Ignite server. TAK Server creates these caches in its code, so configuration can't add backups.
- **The client list drifts.** When a messaging node stops, its clients' subscriptions stay in the shared list for a while, so the API and dashboard list clients twice.
- **Metrics come from one node at a time.** The metrics dashboard and input metrics ask whichever messaging node Ignite picks, so numbers change between two sets from one refresh to the next.
- **After every Ignite server restarts, restart everything in order.** Ignite keeps nothing on disk, as in upstream's chart, so the shared state is gone. The TAK Server nodes log `Client node was reconnected after it was already considered failed`, keep running and keep passing health checks, but deliver nothing. Restarting only the nodes fails with `service already exists with different configuration`, because the Ignite servers kept a record from the old nodes; an orchestrator restarting nodes wouldn't fix it either. Stop the TAK Server nodes, restart Ignite, then start the nodes.
- **Web admin changes live in the config node.** Changes made in the web admin, such as a new input, are saved in the config node's `conf/CoreConfig.xml`. They survive a restart and are lost when the container is recreated, for example after a change to `local.env`. Put lasting changes in `local.env`.
- **Outgoing federation waits for the API node.** Connections in `FEDERATE_WITH` open about 3 minutes after the API node starts, and move to another messaging node within about a minute when theirs stops. If the API node is down, nothing moves them.
- **The plugin node depends on `ignite-1`.** If `ignite-1` restarts, the plugin node loses its network and plugins stop sending and receiving. Restart it: `docker compose restart plugins`.
- **Only one config and one API node.** If the API node stops, the web admin, WebTAK and enrollment stop until it's back; connected clients keep working.
- **Not tested:** Active Directory, traffic from a hub back into the cluster through an outgoing connection (server B didn't fit in Docker's memory alongside the cluster and the hub), and more than one host.

## Files

| File | What it is |
|---|---|
| `compose.yaml` | The cluster |
| `setup.sh` | Checks the single server is set up and has a directory, and writes `.env` |
| `init/start-node.sh` | Starts one TAK Server node in a cluster role |
| `ignite/` | The Ignite server image and its configuration |
| `config/nginx.conf` | The load balancer |
| `plugins/` | Plugin jars and settings for the optional plugin manager |
