# An Active Directory domain controller, from Samba, using Debian's own
# packages on the official Debian image. Debian 13 (trixie), pinned to the
# image built on 2026-11-04.
FROM debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2

# samba-ad-dc makes Samba a domain controller; ldb-tools and ldap-utils are for
# looking inside it.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      samba-ad-dc samba-ad-provision ldb-tools ldap-utils \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /etc/samba/smb.conf \
 && dpkg-query -W samba samba-ad-dc > /etc/samba-versions.txt

EXPOSE 389 636
