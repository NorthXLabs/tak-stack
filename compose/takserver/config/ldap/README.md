# Directory CA certificates

For a directory over LDAPS, put its CA certificate here as a `.pem` file. `share-ca.sh` in `compose/samba-ad` does this for you. TAK Server builds its LDAP truststore from these on every start.
