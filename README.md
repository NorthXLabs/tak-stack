# tak-stack

Open source tooling and examples for the TAK (Team Awareness Kit) ecosystem, built alongside the article series *TAK: From Two Phones to a Global Platform* from NorthX Labs.

## What's here

| Folder | What it does |
|---|---|
| [`integrations/hello-cot`](integrations/hello-cot) | Listen to a TAK mesh and put a moving vehicle on the map |
| [`integrations/feeds`](integrations/feeds) | Put aircraft, vessels and MQTT trackers on TAK Server's map |
| [`compose/takserver`](compose/takserver) | Run TAK Server in Docker Compose, with certificates created from configuration |
| [`compose/takserver-cluster`](compose/takserver-cluster) | Run that TAK Server in cluster mode without Kubernetes: two messaging nodes behind a load balancer |
| [`kubernetes/takserver-cluster`](kubernetes/takserver-cluster) | Run that cluster on Kubernetes (minikube), with plain manifests |
| [`compose/cloudtak`](compose/cloudtak) | Run CloudTAK, a browser client, beside that TAK Server |
| [`compose/fedhub`](compose/fedhub) | Run Federation Hub, so TAK Servers federate through one place |
| [`compose/openldap`](compose/openldap) | Run OpenLDAP, so TAK Server and Keycloak share one directory of users and groups |
| [`compose/samba-ad`](compose/samba-ad) | Run an Active Directory domain controller from Samba, for testing TAK Server with AD |
| [`compose/keycloak`](compose/keycloak) | Run Keycloak, so users sign in to TAK Server through an identity provider |

## License

Licensed under the GNU Affero General Public License v3.0. See [LICENSE.md](LICENSE.md).

TAK Server, Federation Hub, ATAK, CloudTAK, Keycloak, OpenLDAP and Samba are separate projects with their own licenses and aren't included here.
