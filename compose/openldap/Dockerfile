# OpenLDAP from Debian's own packages, on the official Debian image.
# Debian 13 (trixie), pinned to the image built on 2026-11-04.
FROM debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2

# slapd is the OpenLDAP server; ldap-utils gives ldapsearch, ldapadd and friends.
# The package's own setup runs again on first start, with our domain and passwords.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends slapd ldap-utils \
 && rm -rf /var/lib/apt/lists/* \
 && dpkg-query -W slapd ldap-utils > /etc/openldap-versions.txt

EXPOSE 389
